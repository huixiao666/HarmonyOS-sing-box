'use strict';
/*
 * 第十七轮回归：直接加载并执行仓库里的真实 ArkTS 源码（经 TypeScript 转译），不复制待测算法。
 *   F17-1 KernelConfig：唯一 memory_limit 非法时 debug 整段剔除；合法值/同段其它键/0 保留；本地与 VPN 两条路径。
 *   F17-2 Subscriptions：53–60 字符截断必带哈希、仅末字符不同不碰撞、连续点/UTF-16 代理对等边界、清洗幂等与账本重载。
 *   F17-3 EntryAbility：needsBackground 三来源；纯 Tailscale 后台续期不得被杀；前台/无任务/更新失败回退等分支。
 *   F17-4 Index：真实临时目录上的多层递归清理、占用时如实部分清理并可重试、深度上限、目录联接不误删外部目标、大小统计不跟链接。
 *   F17-5 OvpnImport：逐 remote 协议优先于全局 proto，且兼容 proto 写在 remote 之后；多服务器逐项生效。
 */
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const crypto = require('node:crypto');
const assert = require('node:assert/strict');
const { compiled } = require('./tailscale-test-support.cjs');

const R = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');
const TMP = fs.mkdtempSync(path.join(os.tmpdir(), 'singbox-r17-'));
let passed = 0;
let failed = 0;
const failures = [];
function record(label, error) {
  if (error) {
    failed++;
    failures.push(label);
    console.log('FAIL ' + label + ' :: ' + (error && error.message ? error.message : String(error)));
  } else {
    passed++;
    console.log('OK   ' + label);
  }
}
function check(label, fn) {
  let error = null;
  try { fn(); } catch (e) { error = e; }
  record(label, error);
}
async function checkAsync(label, fn) {
  let error = null;
  try { await fn(); } catch (e) { error = e; }
  record(label, error);
}
function hasOwn(obj, key) { return Object.prototype.hasOwnProperty.call(obj, key); }
let tmpSeq = 0;
function tmpDir(prefix) {
  const dir = path.join(TMP, prefix + '-' + (++tmpSeq));
  fs.mkdirSync(dir, { recursive: true });
  return dir;
}

// ======================= F17-1 KernelConfig =======================
function loadKernel() {
  // 与 audit-kernelconfig.cjs 相同的真实 fs 语义 mock（OpenMode 位标志与 ArkTS 一致）
  const OpenMode = { READ_ONLY: 0, WRITE_ONLY: 1, READ_WRITE: 2, CREATE: 0o100, TRUNC: 0o1000, APPEND: 0o2000 };
  const handles = new Map();
  let nextFd = 1000;
  const io = {
    OpenMode,
    accessSync: p => { if (!fs.existsSync(p)) { throw new Error('ENOENT'); } return true; },
    statSync: p => { const st = fs.statSync(p); return { size: st.size, isFile: () => st.isFile(), isDirectory: () => st.isDirectory() }; },
    readTextSync: p => fs.readFileSync(p, 'utf8'),
    listFileSync: p => fs.readdirSync(p),
    copyFileSync: (a, b) => fs.copyFileSync(a, b),
    mkdirSync: (p, r) => fs.mkdirSync(p, { recursive: !!r }),
    rmdirSync: p => fs.rmdirSync(p),
    unlinkSync: p => fs.unlinkSync(p),
    renameSync: (a, b) => fs.renameSync(a, b),
    openSync: (p, flags) => {
      const mode = flags ?? 0;
      const wantWrite = (mode & (OpenMode.WRITE_ONLY | OpenMode.READ_WRITE)) !== 0;
      const wantRead = (mode & OpenMode.READ_WRITE) !== 0 || mode === OpenMode.READ_ONLY;
      const create = (mode & OpenMode.CREATE) !== 0;
      const trunc = (mode & OpenMode.TRUNC) !== 0;
      const append = (mode & OpenMode.APPEND) !== 0;
      let f;
      if (create && trunc) { f = wantRead ? 'w+' : 'w'; }
      else if (append) { f = 'a'; }
      else if (wantWrite) { f = 'r+'; }
      else { f = 'r'; }
      const real = fs.openSync(p, f);
      const id = nextFd++;
      handles.set(id, real);
      return { fd: id };
    },
    closeSync: h => {
      const key = typeof h === 'number' ? h : h.fd;
      const real = handles.get(key);
      if (real !== undefined) { fs.closeSync(real); handles.delete(key); }
    },
    readSync: (fd, buf, opt) => {
      const real = handles.get(fd);
      const view = buf instanceof ArrayBuffer ? Buffer.from(buf) : Buffer.from(buf.buffer ?? buf);
      const offset = opt?.offset ?? 0;
      const length = opt?.length ?? view.length;
      return fs.readSync(real, view, 0, length, offset);
    },
    writeSync: (fd, data) => {
      const real = handles.get(typeof fd === 'number' ? fd : fd.fd);
      const buf = typeof data === 'string' ? Buffer.from(data, 'utf8') : Buffer.from(data instanceof ArrayBuffer ? new Uint8Array(data) : data);
      return fs.writeSync(real, buf);
    },
    fsyncSync: () => {}
  };
  const util = {
    TextDecoder: { create: (enc, opt) => { const impl = new TextDecoder(enc, opt); return { decodeToString: i => impl.decode(i) }; } },
    TextEncoder: class { encodeInto(text) { const b = Buffer.from(String(text), 'utf8'); return new Uint8Array(b); } },
    generateRandomUUID: () => crypto.randomUUID()
  };
  return compiled(fs.readFileSync(path.join(R, 'common/KernelConfig.ets'), 'utf8'), {
    require: name => {
      if (name === '@kit.CoreFileKit') { return { fileIo: io }; }
      if (name === '@kit.ArkTS') { return { util, buffer: require('./tailscale-test-support.cjs').compatBuffer() }; }
      if (name === '@kit.NetworkKit') { return { http: {} }; }
      if (name === '@kit.AbilityKit') { return {}; }
      if (name === '@kit.LocalizationKit') { return {}; }
      if (name === './VpnState') { return { VPN_DESIRED_FILE: 'vpn-desired.json', UI_BG_FILE: 'ui-bg' }; }
      if (name === './AsyncControl') { return require('./tailscale-test-support.cjs').loadAsyncControl(io); }
      throw new Error('Unexpected import ' + name);
    }
  }, 'KernelConfig');
}
function localConfig(k, configObj) {
  const dir = tmpDir('kc-local');
  const mgr = {
    getRawFileListSync: () => [],
    getRawFileContentSync: name => {
      if (name === 'config.json') { return new Uint8Array(Buffer.from(JSON.stringify(configObj))); }
      if (name === 'vpn-config.json') { return new Uint8Array(Buffer.from(JSON.stringify({ inbounds: [{ type: 'tun', tag: 'tun-in' }] }))); }
      throw new Error('unexpected rawfile ' + name);
    }
  };
  return JSON.parse(k.prepareKernelConfig(dir, mgr));
}
function vpnConfig(k, activeObj) {
  const dir = tmpDir('kc-vpn');
  fs.writeFileSync(path.join(dir, 'active.json'), JSON.stringify(activeObj));
  const raw = Buffer.from(JSON.stringify({
    inbounds: [
      { type: 'tun', tag: 'tun-in' },
      { type: 'mixed', tag: 'mixed-in', listen: '127.0.0.1', listen_port: 7890 }
    ]
  }));
  const mgr = { getRawFileContentSync: name => {
    if (name !== 'vpn-config.json') { throw new Error('unexpected rawfile ' + name); }
    return new Uint8Array(raw);
  } };
  return JSON.parse(k.buildVpnConfigFromActive(dir, mgr, 'active.json'));
}

console.log('--- F17-1 KernelConfig experimental.debug.memory_limit ---');
const kc = loadKernel();
for (const [label, bad] of [['非法单位后缀 MiB2', '96MiB2'], ['负数字符串 -1', '-1'], ['负数 -1', -1], ['对象 {}', {}], ['布尔 true', true]]) {
  check('F17-1 本地配置：唯一键 memory_limit=' + label + ' 非法 → 整个 debug 段剔除且仍注入 API/缓存', () => {
    const out = localConfig(kc, { experimental: { debug: { memory_limit: bad } }, outbounds: [] });
    assert.equal(hasOwn(out.experimental, 'debug'), false, 'debug 不应残留：' + JSON.stringify(out.experimental.debug));
    assert.equal(out.experimental.clash_api.external_controller, '127.0.0.1:9090');
    assert.ok(typeof out.experimental.clash_api.secret === 'string' && out.experimental.clash_api.secret.length === 64);
    assert.equal(out.experimental.cache_file.enabled, true);
  });
  check('F17-1 VPN 配置：唯一键 memory_limit=' + label + ' 非法 → 整个 debug 段剔除且合并成功', () => {
    const out = vpnConfig(kc, { experimental: { debug: { memory_limit: bad } }, outbounds: [] });
    assert.equal(hasOwn(out.experimental, 'debug'), false, 'debug 不应残留：' + JSON.stringify(out.experimental.debug));
    assert.equal(out.experimental.clash_api.external_controller, '127.0.0.1:9090');
    assert.equal(out.inbounds.length, 2, '模板入站应保留');
  });
}
check('F17-1 本地配置：debug 同段还有 gc_percent → 仅剔除非法 memory_limit，兄弟键保留', () => {
  const out = localConfig(kc, { experimental: { debug: { memory_limit: '96MiB2', gc_percent: 100 } }, outbounds: [] });
  assert.deepEqual(out.experimental.debug, { gc_percent: 100 });
});
check('F17-1 VPN 配置：debug 同段还有 gc_percent → 仅剔除非法 memory_limit，兄弟键保留', () => {
  const out = vpnConfig(kc, { experimental: { debug: { memory_limit: -1, gc_percent: 100 } }, outbounds: [] });
  assert.deepEqual(out.experimental.debug, { gc_percent: 100 });
});
check('F17-1 memory_limit=IEC 单位 96MiB → 规范为内核认识的 96MB，并保留 gc_percent', () => {
  const out = localConfig(kc, { experimental: { debug: { memory_limit: '96MiB', gc_percent: 100 } }, outbounds: [] });
  assert.deepEqual(out.experimental.debug, { memory_limit: '96MB', gc_percent: 100 });
});
check('F17-1 memory_limit=0（数字）与 1048576（数字）按原值保留', () => {
  const zero = localConfig(kc, { experimental: { debug: { memory_limit: 0 } }, outbounds: [] });
  assert.deepEqual(zero.experimental.debug, { memory_limit: 0 });
  const normal = vpnConfig(kc, { experimental: { debug: { memory_limit: 1048576 } }, outbounds: [] });
  assert.deepEqual(normal.experimental.debug, { memory_limit: 1048576 });
});
check('F17-1 experimental 没有 debug 段时不凭空注入；合法 clash_api 字段被保留并覆盖 controller/secret', () => {
  const out = localConfig(kc, { experimental: { clash_api: { external_ui: 'yacd', default_mode: 'Rule' } }, outbounds: [] });
  assert.equal(hasOwn(out.experimental, 'debug'), false);
  assert.equal(out.experimental.clash_api.external_ui, 'yacd');
  assert.equal(out.experimental.clash_api.external_controller, '127.0.0.1:9090');
});

// ======================= F17-2 Subscriptions =======================
console.log('--- F17-2 Subscriptions sanitizeTag / providerFilePath ---');
const subIO = {
  OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
  accessSync: p => { if (!fs.existsSync(p)) { throw new Error('ENOENT'); } return true; },
  readTextSync: p => fs.readFileSync(p, 'utf8'),
  openSync: p => ({ fd: fs.openSync(p, 'w') }),
  closeSync: f => fs.closeSync(f.fd),
  writeSync: (fd, data) => require('./tailscale-test-support.cjs').nodeWrite(fd, data),
  renameSync: (a, b) => fs.renameSync(a, b),
  unlinkSync: p => fs.unlinkSync(p)
};
const subs = compiled(fs.readFileSync(path.join(R, 'common/Subscriptions.ets'), 'utf8'), {
  require: name => {
    if (name === '@kit.NetworkKit') { return { http: {} }; }
    if (name === '@kit.CoreFileKit') { return { fileIo: subIO }; }
    if (name === '@kit.ArkTS') {
      return {
        util: {
          TextDecoder: { create: () => ({ decodeToString: bytes => Buffer.from(bytes).toString('utf8') }) },
          TextEncoder: class { encodeInto(text) { return { byteLength: Buffer.byteLength(text, 'utf8') }; } }
        },
        buffer: { from: (text, enc) => { const b = Buffer.from(text, enc); return { buffer: b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) }; } }
      };
    }
    if (name === './AsyncControl') { return require('./tailscale-test-support.cjs').loadAsyncControl(subIO); }
    throw new Error('Unexpected import ' + name);
  }
}, 'Subscriptions');

function loneSurrogate(text) {
  for (let i = 0; i < text.length; i++) {
    const c = text.charCodeAt(i);
    if (c >= 0xd800 && c <= 0xdbff) {
      const n = i + 1 < text.length ? text.charCodeAt(i + 1) : 0;
      if (n < 0xdc00 || n > 0xdfff) { return true; }
      i++;
    } else if (c >= 0xdc00 && c <= 0xdfff) {
      return true;
    }
  }
  return false;
}
const HASH_TAIL = /^([\s\S]{1,52})~[0-9a-f]{8}$/u;
check('F17-2 普通 ≤52 字符标签原样保留；53–60 字符截断必带哈希且仅末字符不同不再碰撞', () => {
  const plain = 'My Sub 01';
  assert.equal(subs.sanitizeTag(plain), plain);
  const exactly52 = 'P'.repeat(52);
  assert.equal(subs.sanitizeTag(exactly52), exactly52);
  for (const len of [53, 54, 57, 58, 59, 60]) {
    const raw = 'Q'.repeat(len - 1) + 'Z';
    const out = subs.sanitizeTag(raw);
    const m = HASH_TAIL.exec(out);
    assert.ok(m, len + ' 字符输出应带 8 位小写 hex：' + out);
    assert.equal(out.length, 61, len + ' 字符应截成 52 正文+9 后缀');
    assert.equal(out.substring(0, 52), 'Q'.repeat(52));
    assert.equal(subs.sanitizeTag(out), out, len + ' 字符输出第二次清洗必须不变');
  }
  const a = subs.sanitizeTag('A'.repeat(52) + '1');
  const b = subs.sanitizeTag('A'.repeat(52) + '2');
  assert.notEqual(a, b, '仅第 53 个字符不同的订阅必须映射到不同标签/provider 文件');
  assert.match(a, HASH_TAIL);
  assert.match(b, HASH_TAIL);
});
check('F17-2 超长/危险字符/空白/空名/连续点/代理对语料：输出非空≤61、安全、f(f(x))===f(x)、无孤立代理项', () => {
  const corpus = [
    'a/b', 'a:b', 'a\\b', 'a?b*c', 'Tab\tName\n', '..hidden', 'a..b', '...', '....', 'a...b', '......', 'trail   ', '   lead', '', '   ',
    '😀'.repeat(30), 'a' + '😀'.repeat(30), '危险/名称？', 'a'.repeat(80), 'foo~abcdef12', 'x'.repeat(51) + '😀tail',
    'a/b'.repeat(19), 'same/name'.repeat(7) + '甲', 'same/name'.repeat(7) + '乙', 'x'.repeat(52) + '~deadbeef'
  ];
  for (const raw of corpus) {
    const out = subs.sanitizeTag(raw);
    assert.ok(out.length > 0 && out.length <= 61, '长度越界 ' + out.length + ' for ' + JSON.stringify(raw));
    assert.equal(subs.sanitizeTag(out), out, '不幂等 for ' + JSON.stringify(raw) + ' => ' + JSON.stringify(out));
    assert.equal(loneSurrogate(out), false, '出现孤立代理项 for ' + JSON.stringify(raw));
    assert.equal(/[\/\\:*?"<>|\n\r\t]/.test(out), false, '危险字符残留 ' + JSON.stringify(out));
    assert.equal(out.indexOf('..'), -1, '连续点残留 ' + JSON.stringify(out));
    assert.equal(out, out.trim());
  }
});
check('F17-2 52 字符边界恰落在 emoji 高代理项：回退一位截断，正文长度 51，不切坏字符', () => {
  const out = subs.sanitizeTag('a' + '😀'.repeat(30));
  assert.equal(loneSurrogate(out), false);
  assert.match(out, HASH_TAIL);
  assert.equal(out.substring(0, out.length - 9), 'a' + '😀'.repeat(25));
  assert.equal(subs.sanitizeTag(out), out);
});
for (const [label, raw] of [
  ['危险字符', 'danger/name?' + 'x'.repeat(20)],
  ['超长 80 字符', 'L'.repeat(80)],
  ['53 字符静默截断旧问题', 'S'.repeat(52) + '9'],
  ['连续点', 'evil...' + 'v'.repeat(50)]
]) {
  check('F17-2 持久化重载（' + label + '）：保存后的 tag 再次 load/sanitize 不变，providerFilePath 仍指向首次写入的文件', () => {
    const dir = tmpDir('subs');
    fs.writeFileSync(path.join(dir, 'subscriptions.json'), JSON.stringify({
      items: [{ mode: 'nodes', name: raw, tag: raw, url: 'https://example.com/sub', config: 'sub-one.json', interval: '24h' }]
    }));
    const first = subs.loadSubscriptions(dir);
    assert.equal(first.length, 1);
    const p1 = subs.providerFilePath(dir, first[0]);
    assert.equal(subs.sanitizeTag(raw), first[0].tag);
    fs.mkdirSync(path.join(dir, 'providers'), { recursive: true });
    fs.writeFileSync(p1, 'SENTINEL_NODES');
    // 走真实 saveSubscriptions（原子写），模拟重启后从账本读回已规范化的 tag
    subs.saveSubscriptions(dir, first);
    const second = subs.loadSubscriptions(dir);
    assert.equal(second.length, 1);
    assert.equal(second[0].tag, first[0].tag, '重启后 tag 变化会导致 provider 文件对不上');
    assert.equal(subs.providerFilePath(dir, second[0]), p1);
    assert.equal(subs.sanitizeTag(second[0].tag), first[0].tag);
    assert.equal(fs.readFileSync(p1, 'utf8'), 'SENTINEL_NODES');
  });
}

// ======================= F17-3 EntryAbility 后台长时任务 =======================
console.log('--- F17-3 EntryAbility keepalive ---');
const ts = require(process.env.ARKTS_TYPESCRIPT);
function methods(file, names) {
  const source = fs.readFileSync(path.join(R, file + '.ets'), 'utf8');
  return names.map(name => {
    const match = new RegExp('^  (?:private )?(?:async )?' + name + '\\(', 'm').exec(source);
    assert.ok(match, 'Missing method ' + name);
    const start = match.index;
    const brace = source.indexOf('{', start);
    const scanner = ts.createScanner(ts.ScriptTarget.Latest, true, ts.LanguageVariant.Standard, source.slice(brace));
    let depth = 0;
    let token;
    while ((token = scanner.scan()) !== ts.SyntaxKind.EndOfFileToken) {
      if (token === ts.SyntaxKind.OpenBraceToken) { depth++; }
      if (token === ts.SyntaxKind.CloseBraceToken && --depth === 0) { return source.slice(start, brace + scanner.getTextPos()); }
    }
    throw new Error('Unterminated method ' + name);
  }).join('\n');
}
let env;
const keeperGlobals = {
  isVpnDesired: () => env.vpn,
  // 第 37 轮：needsBackground 增加本机代理活跃标记来源
  isLocalProxyActive: () => env.localProxy === true,
  AppStorage: { get: key => key === 'tailscaleLocalBusy' ? env.local : (key === 'tailscaleRemoteBusy' ? env.remote : undefined) },
  setUiBackground: (dir, value) => { env.calls.push('setUiBackground:' + value); },
  hilog: { info: () => {}, warn: () => {} },
  DOMAIN: 0,
  TAG: 'DemoAbility',
  BG_MODES: ['dataTransfer'],
  backgroundTaskManager: {
    // 第 34 轮 F34-4：续期时先刷新 dataTransfer 通知进度（系统 10 分钟未更新会撤销任务）
    updateDataTransferProgress: (context, progress) => {
      env.calls.push('progress:' + progress.continuousTaskId);
    },
    updateBackgroundRunning: async (context, modes) => {
      env.calls.push('update:' + modes.join(','));
      if (env.updateFails) { throw new Error('update denied'); }
    }
  }
};
const { Keeper } = compiled('export class Keeper {\n' + methods('entryability/EntryAbility', ['needsBackground', 'doRenewKeepAlive', 'refreshDataTransferProgress', 'renewKeepAlive']) + '\n}', keeperGlobals);
function keeper(overrides) {
  const k = new Keeper();
  Object.assign(k, { foreground: false, destroyed: false, keepAliveOn: true, continuousTaskId: 7, context: { filesDir: '/fake' }, ops: [], renewTimer: 17 });
  k.stopRenewTimer = () => { env.calls.push('stopRenewTimer'); k.renewTimer = -1; };
  k.stopKeepAlive = () => { env.calls.push('stopKeepAlive'); };
  k.syncWatchdog = () => { env.calls.push('syncWatchdog'); };
  k.verifyWatchdog = () => { env.calls.push('verifyWatchdog'); };
  k.queueKeepAlive = op => { env.calls.push('queue'); k.ops.push(op); };
  k.doStartKeepAlive = async () => { env.calls.push('doStartKeepAlive'); k.keepAliveOn = true; };
  k.doStopKeepAlive = async () => { env.calls.push('doStopKeepAlive'); k.keepAliveOn = false; };
  // 第 34 轮：长时任务生命周期落盘 helper（编译片段里没有类方法，桩掉）
  k.logKeepAlive = () => {};
  return Object.assign(k, overrides || {});
}
function freshEnv(vpn, local, remote, localProxy) {
  env = { vpn: !!vpn, local: !!local, remote: !!remote, localProxy: !!localProxy, calls: [], updateFails: false };
  return env;
}
async function flushKeeper(k) {
  while (k.ops.length > 0) { await k.ops.shift()(); }
}
async function testKeeper() {
  check('F17-3 needsBackground：VPN desired / Tailscale localBusy / remoteBusy / 本机代理活跃 四来源全真值表', () => {
    for (let mask = 0; mask < 16; mask++) {
      const vpn = !!(mask & 1);
      const local = !!(mask & 2);
      const remote = !!(mask & 4);
      const localProxy = !!(mask & 8);
      freshEnv(vpn, local, remote, localProxy);
      assert.equal(keeper().needsBackground(), vpn || local || remote || localProxy, 'mask=' + mask);
    }
  });
  check('F17-3 前台：renewKeepAlive 只停续期定时器，不写后台标记、不入队续期', () => {
    freshEnv(true, true, true);
    const k = keeper({ foreground: true });
    k.renewKeepAlive();
    assert.deepEqual(env.calls, ['stopRenewTimer']);
    assert.equal(k.ops.length, 0);
    assert.equal(k.renewTimer, -1);
  });
  check('F17-3 后台且 VPN 与 Tailscale 均不忙：收掉定时器、长时任务并同步看门狗，不续期', () => {
    freshEnv(false, false, false);
    const k = keeper();
    k.renewKeepAlive();
    assert.deepEqual(env.calls, ['stopRenewTimer', 'stopKeepAlive', 'syncWatchdog']);
    assert.equal(k.ops.length, 0);
  });
  for (const [label, vpn, local, remote] of [
    ['纯 Tailscale 本地传输（VPN desired=false，旧实现首轮续期误杀）', false, true, false],
    ['纯 Tailscale 远程控制（VPN desired=false）', false, false, true],
    ['本地+远程 Tailscale 同时忙', false, true, true],
    ['VPN 开启且无 Tailscale', true, false, false],
    ['VPN + Tailscale 同时忙', true, true, true]
  ]) {
    await checkAsync('F17-3 后台续期保留：' + label, async () => {
      freshEnv(vpn, local, remote);
      const k = keeper();
      k.renewKeepAlive();
      assert.deepEqual(env.calls, ['setUiBackground:true', 'queue', 'verifyWatchdog']);
      assert.equal(k.ops.length, 1);
      await flushKeeper(k);
      assert.deepEqual(env.calls, ['setUiBackground:true', 'queue', 'verifyWatchdog', 'progress:7', 'update:dataTransfer']);
      assert.equal(k.keepAliveOn, true);
    });
  }
  await checkAsync('F17-3 后台 keepAliveOn=false（任务曾被系统取消）：纯 Tailscale 续期走 doStartKeepAlive 重建', async () => {
    freshEnv(false, true, false);
    const k = keeper({ keepAliveOn: false });
    k.renewKeepAlive();
    await flushKeeper(k);
    assert.deepEqual(env.calls, ['setUiBackground:true', 'queue', 'verifyWatchdog', 'doStartKeepAlive']);
    assert.equal(k.keepAliveOn, true);
  });
  await checkAsync('F17-3 doRenewKeepAlive 入口复查：destroyed / foreground / !needsBackground 均不调用系统接口', async () => {
    freshEnv(true, true, true);
    await keeper({ destroyed: true }).doRenewKeepAlive();
    freshEnv(true, true, true);
    await keeper({ foreground: true }).doRenewKeepAlive();
    freshEnv(false, false, false);
    await keeper({ keepAliveOn: false }).doRenewKeepAlive();
    assert.deepEqual(env.calls, []);
  });
  await checkAsync('F17-3 updateBackgroundRunning 失败：按序回退 doStopKeepAlive → doStartKeepAlive，最终仍在保活', async () => {
    freshEnv(false, false, true);
    env.updateFails = true;
    const k = keeper();
    await k.doRenewKeepAlive();
    assert.deepEqual(env.calls, ['progress:7', 'update:dataTransfer', 'doStopKeepAlive', 'doStartKeepAlive']);
    assert.equal(k.keepAliveOn, true);
  });
}

// ======================= F17-4 Index 缓存清理 =======================
console.log('--- F17-4 Index clearAppCache ---');
let cacheRoot = '';
let denyPath = null;
const cacheToasts = [];
const cacheFs = {
  lstatSync: p => fs.lstatSync(p),
  statSync: p => fs.statSync(p),
  listFileSync: p => fs.readdirSync(p),
  // ArkTS 侧用 '/' 拼接子路径，Windows 的 path.join 生成 '\'：比较前统一分隔符
  unlinkSync: p => {
    const normalized = String(p).replace(/\\/g, '/');
    if (denyPath !== null && normalized === denyPath.replace(/\\/g, '/')) { throw new Error('EBUSY locked'); }
    return fs.unlinkSync(p);
  },
  rmdirSync: p => fs.rmdirSync(p)
};
const { CacheOps } = compiled('export class CacheOps {\n' + methods('pages/Index', ['removeCacheEntry', 'clearAppCache', 'dirSize', 'computeCacheSize', 'formatSize']) + '\n}', {
  fs: cacheFs,
  getContext: () => ({ cacheDir: cacheRoot }),
  toast: msg => cacheToasts.push(msg)
});
function newCache(prefix) {
  cacheRoot = tmpDir(prefix);
  cacheToasts.length = 0;
  denyPath = null;
  return Object.assign(new CacheOps(), { cacheText: '—' });
}
function testCache() {
  check('F17-4 多层嵌套目录、空目录、中文文件名：全部真实递归删除，提示释放字节数与 cacheText=0 B 一致', () => {
    const op = newCache('cache-ok');
    fs.writeFileSync(path.join(cacheRoot, 'a.bin'), Buffer.alloc(1000, 1));
    fs.mkdirSync(path.join(cacheRoot, 'webview', 'deep', 'empty'), { recursive: true });
    fs.writeFileSync(path.join(cacheRoot, 'webview', 'deep', 'b.bin'), Buffer.alloc(2048, 2));
    fs.mkdirSync(path.join(cacheRoot, '中文 目录'), { recursive: true });
    fs.writeFileSync(path.join(cacheRoot, '中文 目录', '文件.txt'), 'x'.repeat(50));
    op.cacheText = op.formatSize(op.dirSize(cacheRoot));
    assert.equal(op.cacheText, '3.0 KB', '清理前缓存应为 3098 B ≈ 3.0 KB');
    op.clearAppCache();
    assert.deepEqual(fs.readdirSync(cacheRoot), []);
    assert.equal(op.cacheText, '0 B');
    assert.deepEqual(cacheToasts, ['缓存已清理，释放 3.0 KB']);
  });
  check('F17-4 嵌套目录 1 项被占用：已删的照删、占用项与父目录保留、只提示部分清理；解除占用后重试可清空', () => {
    const op = newCache('cache-locked');
    const lockedTop = path.join(cacheRoot, 'root.lock');
    fs.writeFileSync(lockedTop, 'r'.repeat(10));
    const nested = path.join(cacheRoot, 'nested', 'deeper');
    fs.mkdirSync(nested, { recursive: true });
    const freeNested = path.join(nested, 'free.bin');
    fs.writeFileSync(freeNested, 'f'.repeat(100));
    const lockedNested = path.join(nested, 'child.lock');
    fs.writeFileSync(lockedNested, 'k'.repeat(20));
    fs.writeFileSync(path.join(cacheRoot, 'top-free.bin'), 't'.repeat(30));
    // 只让嵌套里的 child.lock 删除失败（顶层 root.lock 正常删除），验证父目录因失败被保留
    denyPath = lockedNested;
    op.computeCacheSize();
    op.clearAppCache();
    assert.equal(fs.existsSync(lockedTop), false, '未占用的顶层文件应删除');
    assert.equal(fs.existsSync(freeNested), false, '嵌套目录内未占用文件应删除');
    assert.equal(fs.existsSync(lockedNested), true, '占用文件应保留');
    assert.equal(fs.existsSync(nested), true, '有失败子项的父目录必须保留');
    assert.equal(fs.existsSync(path.join(cacheRoot, 'top-free.bin')), false);
    assert.equal(op.cacheText, '20 B', '剩余占用 20 B');
    assert.deepEqual(cacheToasts, ['已清理部分缓存，释放 140 B，1 项被占用']);
    denyPath = null;
    op.clearAppCache();
    assert.deepEqual(fs.readdirSync(cacheRoot), []);
    assert.equal(op.cacheText, '0 B');
    assert.equal(cacheToasts[1], '缓存已清理，释放 20 B');
  });
  check('F17-4 同次两个失败分别计数（顶层 + 深层）：提示失败 2 项，未占用文件照删、父目录保留', () => {
    const op = newCache('cache-two-locks');
    const a = path.join(cacheRoot, 'one.lock');
    fs.mkdirSync(path.join(cacheRoot, 'sub'));
    const b = path.join(cacheRoot, 'sub', 'two.lock');
    fs.writeFileSync(a, 'a');
    fs.writeFileSync(b, 'bb');
    fs.writeFileSync(path.join(cacheRoot, 'sub', 'free.txt'), '12345');
    const originalUnlink = cacheFs.unlinkSync;
    const deniedPaths = new Set([a, b].map(p => p.replace(/\\/g, '/')));
    let denied = 0;
    cacheFs.unlinkSync = p => {
      if (deniedPaths.has(String(p).replace(/\\/g, '/'))) { denied++; throw new Error('EBUSY'); }
      return originalUnlink(p);
    };
    try {
      op.clearAppCache();
      assert.equal(denied, 2);
      assert.equal(fs.existsSync(path.join(cacheRoot, 'sub', 'free.txt')), false);
      assert.equal(fs.existsSync(path.join(cacheRoot, 'sub')), true);
      assert.equal(fs.existsSync(a), true);
      assert.equal(fs.existsSync(b), true);
      assert.deepEqual(cacheToasts, ['已清理部分缓存，释放 5 B，2 项被占用']);
    } finally {
      cacheFs.unlinkSync = originalUnlink;
    }
  });
  check('F17-4 深度上限：depth=32 的文件可删，depth=33 拒绝且文件保留', () => {
    const op = newCache('cache-depth');
    const okPath = path.join(cacheRoot, 'd32.tmp');
    const noPath = path.join(cacheRoot, 'd33.tmp');
    fs.writeFileSync(okPath, 'a');
    fs.writeFileSync(noPath, 'b');
    assert.equal(op.removeCacheEntry(noPath, 33), false);
    assert.equal(fs.existsSync(noPath), true);
    assert.equal(op.removeCacheEntry(okPath, 32), true);
    assert.equal(fs.existsSync(okPath), false);
  });
  check('F17-4 目录联接(junction)：只删链接本身，不进入也不删除外部目标；dirSize 不跟随链接计数', () => {
    const op = newCache('cache-link');
    const outside = tmpDir('outside');
    const sentinel = path.join(outside, 'keep.txt');
    fs.writeFileSync(sentinel, 'KEEP'.repeat(1000));
    fs.writeFileSync(path.join(cacheRoot, 'owned.bin'), Buffer.alloc(77, 3));
    const link = path.join(cacheRoot, 'junction-cache');
    fs.symlinkSync(outside, link, 'junction');
    assert.equal(fs.lstatSync(link).isDirectory(), false, 'junction 的 lstat 不应视为普通目录');
    const before = op.dirSize(cacheRoot);
    assert.ok(before < 4096, 'dirSize 不应把外部 4000 B 目标算入缓存，实际=' + before);
    op.clearAppCache();
    assert.equal(fs.existsSync(link), false, '链接本身应被移除');
    assert.equal(fs.readFileSync(sentinel, 'utf8'), 'KEEP'.repeat(1000), '外部目标必须原样保留');
    assert.deepEqual(fs.readdirSync(cacheRoot), []);
    assert.equal(op.cacheText, '0 B');
    assert.ok(cacheToasts[0].startsWith('缓存已清理，释放 '), cacheToasts[0]);
  });
}

// ======================= F17-5 OvpnImport =======================
console.log('--- F17-5 OvpnImport per-remote proto ---');
const ovpn = compiled(fs.readFileSync(path.join(R, 'common/OvpnImport.ets'), 'utf8'), {
  require: name => {
    if (name === '@kit.NetworkKit') { return { http: {}, connection: {} }; }
    throw new Error('Unexpected import ' + name);
  }
}, 'OvpnImport');
function ovpnBase() {
  return JSON.stringify({
    outbounds: [
      { type: 'selector', tag: '📦 sing-box', outbounds: ['DIRECT'] },
      { type: 'direct', tag: 'DIRECT' }
    ],
    log: { level: 'warn', timestamp: true },
    route: { final: '📦 sing-box' }
  });
}
function convert(lines) {
  const text = ['client', ...lines, '<ca>', '-----BEGIN CERTIFICATE-----', 'EXAMPLE', '-----END CERTIFICATE-----', '</ca>'].join('\n');
  const r = ovpn.convertOvpnToSingBoxConfig(text, '', '', {}, ovpnBase());
  const cfg = JSON.parse(r.config);
  const ep = cfg.endpoints[0];
  const main = cfg.outbounds.find(o => o.tag === '📦 sing-box');
  return { summary: r.summary, servers: ep.servers.map(s => ({ server: s.server, port: s.server_port, network: s.network })), wired: ep.tag, main: main.outbounds, default: main.default };
}
function expectServers(lines, expected, summaryNet) {
  const got = convert(lines);
  assert.deepEqual(got.servers, expected);
  assert.equal(got.summary.server, expected[0].server);
  assert.equal(got.summary.port, expected[0].port);
  assert.equal(got.summary.network, summaryNet === undefined ? expected[0].network : summaryNet);
  assert.deepEqual(got.main, ['ovpn']);
  assert.equal(got.default, 'ovpn');
}
check('F17-5 无全局 proto，仅 remote host 443 tcp → 实际与摘要都是 tcp（旧实现写 udp）', () => {
  expectServers(['remote vpn.example.com 443 tcp'], [{ server: 'vpn.example.com', port: 443, network: 'tcp' }]);
});
check('F17-5 全局 proto udp + remote 第四列 tcp-client → 逐服务器 tcp 覆盖全局，摘要取实际首服务器', () => {
  expectServers(['proto udp', 'remote vpn.example.com 1194 tcp-client'], [{ server: 'vpn.example.com', port: 1194, network: 'tcp' }]);
});
check('F17-5 全局 proto tcp + remote 第四列 udp4 → 逐服务器 udp 覆盖全局', () => {
  expectServers(['proto tcp', 'remote vpn.example.com 1194 udp4'], [{ server: 'vpn.example.com', port: 1194, network: 'udp' }]);
});
check('F17-5 proto 写在 remote 之后（无逐服务器协议）→ remote 采用最终全局 tcp，摘要同为 tcp', () => {
  expectServers(['remote a.example.com 1194', 'proto tcp'], [{ server: 'a.example.com', port: 1194, network: 'tcp' }]);
});
check('F17-5 多服务器混写：显式 tcp / 缺省回落全局 tcp / 显式 udp；proto 出现在 remote 后面仍正确', () => {
  expectServers([
    'remote a.example.com 443 tcp',
    'remote b.example.com 8443',
    'remote c.example.com 9443 udp6',
    'proto tcp6-client'
  ], [
    { server: 'a.example.com', port: 443, network: 'tcp' },
    { server: 'b.example.com', port: 8443, network: 'tcp' },
    { server: 'c.example.com', port: 9443, network: 'udp' }
  ]);
});
check('F17-5 TCP 与 UDP 两个订阅同一服务器：生成配置不同，不再是相同 udp 配置', () => {
  const t = convert(['remote same.example.com 443 tcp']);
  const u = convert(['remote same.example.com 443 udp']);
  assert.equal(t.servers[0].network, 'tcp');
  assert.equal(u.servers[0].network, 'udp');
  assert.equal(t.summary.network, 'tcp');
  assert.equal(u.summary.network, 'udp');
});
check('F17-5 IPv6 remote + 逐服务器 tcp：地址/端口/协议均正确', () => {
  expectServers(['remote 2001:db8::1 443 tcp'], [{ server: '2001:db8::1', port: 443, network: 'tcp' }]);
});

// ======================= 汇总 =======================
(async () => {
  try {
    await testKeeper();
    testCache();
  } catch (e) {
    record('测试运行器未捕获异常', e);
  } finally {
    try { fs.rmSync(TMP, { recursive: true, force: true }); } catch (_) { /* Windows 偶发占用，临时目录留给系统清理 */ }
    console.log('ROUND17 passed=' + passed + ' failed=' + failed + (failed ? ' FAILED_LABELS=' + failures.join(' ; ') : ''));
    process.exitCode = failed > 0 ? 1 : 0;
  }
})();