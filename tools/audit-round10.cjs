'use strict';
// 第十轮探针：只测「真实行为」，修复前应能看到 FAIL，修复后全部 OK。
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { compiled, fileIo, common } = require('./tailscale-test-support.cjs');

const R = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');
const read = rel => fs.readFileSync(path.join(R, rel), 'utf8');

let failed = 0;
function check(label, fn, expected) {
  let got;
  try { got = fn(); } catch (e) { got = { threw: e.message }; }
  const ok = JSON.stringify(got) === JSON.stringify(expected);
  if (!ok) { failed++; }
  console.log((ok ? 'OK   ' : 'FAIL ') + label + ' => ' + JSON.stringify(got));
  if (!ok) { console.log('     expected => ' + JSON.stringify(expected)); }
}
async function checkAsync(label, fn, expected) {
  let got;
  try { got = await fn(); } catch (e) { got = { threw: e.message }; }
  const ok = JSON.stringify(got) === JSON.stringify(expected);
  if (!ok) { failed++; }
  console.log((ok ? 'OK   ' : 'FAIL ') + label + ' => ' + JSON.stringify(got));
  if (!ok) { console.log('     expected => ' + JSON.stringify(expected)); }
}
function temp(prefix) { return fs.mkdtempSync(path.join(os.tmpdir(), prefix)); }

// ---------- 1. VpnState.writeTextAtomic：两次 rename 都失败时旧文件必须保留 ----------
function vpnStateWith(io) {
  return compiled(read('common/VpnState.ets'), {
    require: name => {
      if (name === '@kit.CoreFileKit') { return { fileIo: io }; }
      if (name === './AsyncControl') { return require('./tailscale-test-support.cjs').loadAsyncControl(io); }
      throw new Error('Unexpected import ' + name);
    }
  });
}
check('VpnState.writeTextAtomic 二次 rename 失败不丢旧文件', () => {
  const dir = temp('r10-vpnstate-');
  const file = dir + '/ui-settings.json';
  fs.writeFileSync(file, 'OLD');
  const io = fileIo();
  io.renameSync = () => { throw new Error('rename denied'); };
  const mod = vpnStateWith(io);
  let threw = false;
  try { mod.writeTextAtomic(file, 'NEW'); } catch (e) { threw = true; }
  const content = fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : '<missing>';
  const leftovers = fs.readdirSync(dir).filter(n => n !== 'ui-settings.json');
  fs.rmSync(dir, { recursive: true, force: true });
  return { threw, content, leftovers };
}, { threw: true, content: 'OLD', leftovers: [] });

check('VpnState.writeTextAtomic 正常路径写入并清理临时文件', () => {
  const dir = temp('r10-vpnstate-ok-');
  const file = dir + '/ui-settings.json';
  const mod = vpnStateWith(fileIo());
  mod.writeTextAtomic(file, 'NEW');
  const content = fs.readFileSync(file, 'utf8');
  const leftovers = fs.readdirSync(dir).filter(n => n !== 'ui-settings.json');
  fs.rmSync(dir, { recursive: true, force: true });
  return { content, leftovers };
}, { content: 'NEW', leftovers: [] });

// ---------- 2. TailscaleTerminal.saveTerminalPreferences：rename 失败不丢旧设置 ----------
check('TailscaleTerminal.saveTerminalPreferences 二次 rename 失败保留旧设置', () => {
  const dir = temp('r10-terminal-');
  const file = dir + '/tailscale-terminal.json';
  fs.writeFileSync(file, '{"fontSize":18}');
  const io = fileIo();
  io.renameSync = () => { throw new Error('rename denied'); };
  const mod = common('TailscaleTerminal', io);
  const prefs = new mod.TerminalPreferences();
  let threw = false;
  try { mod.saveTerminalPreferences(dir, prefs); } catch (e) { threw = true; }
  const content = fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : '<missing>';
  const leftovers = fs.readdirSync(dir).filter(n => n !== 'tailscale-terminal.json');
  fs.rmSync(dir, { recursive: true, force: true });
  return { threw, content, leftovers };
}, { threw: true, content: '{"fontSize":18}', leftovers: [] });

// ---------- 3. Resilience.writeAtomic：预算写盘失败不能把旧预算删掉 ----------
function resilienceWith(io) {
  return compiled(read('common/Resilience.ets'), {
    require: name => {
      if (name === '@kit.CoreFileKit') { return { fileIo: io }; }
      if (name === '@kit.PerformanceAnalysisKit') { return { hilog: { warn() {}, info() {} } }; }
      if (name === './AsyncControl') { return require('./tailscale-test-support.cjs').loadAsyncControl(io); }
      throw new Error('Unexpected import ' + name);
    }
  });
}
check('Resilience 预算写盘失败后旧预算文件仍在（限额不被清零）', () => {
  const dir = temp('r10-resilience-');
  const now = Date.now();
  fs.writeFileSync(dir + '/restart-budget-ui.json', JSON.stringify([now, now, now, now, now]));
  const io = fileIo();
  io.renameSync = () => { throw new Error('rename denied'); };
  const mod = resilienceWith(io);
  const allowed = mod.consumeRestartBudget(dir, 'ui', 600000, 5, true);
  const left = mod.restartBudgetLeft(dir, 'ui', 600000, 5);
  const exists = fs.existsSync(dir + '/restart-budget-ui.json');
  fs.rmSync(dir, { recursive: true, force: true });
  return { allowed, left, exists };
}, { allowed: false, left: 0, exists: true });

check('Resilience 预算正常路径：消耗一次后剩 4 次', () => {
  const dir = temp('r10-resilience-ok-');
  const mod = resilienceWith(fileIo());
  const allowed = mod.consumeRestartBudget(dir, 'ui', 600000, 5, true);
  const left = mod.restartBudgetLeft(dir, 'ui', 600000, 5);
  fs.rmSync(dir, { recursive: true, force: true });
  return { allowed, left };
}, { allowed: true, left: 4 });

// ---------- 4. ConfigFiles：clash-secret.json 不能出现在用户配置列表里 ----------
check('ConfigFiles.isKernelConfigFile(clash-secret.json) === false', () => {
  const cfg = common('ConfigFiles', fileIo());
  return { secret: cfg.isKernelConfigFile('clash-secret.json'), normal: cfg.isKernelConfigFile('my.json') };
}, { secret: false, normal: true });

// ---------- 5. Warp：动态字段转义 / 端口范围 / 配置名保留名校验 ----------
function loadWarp() {
  const configFiles = common('ConfigFiles', fileIo());
  return compiled(read('common/Warp.ets'), {
    require: name => {
      if (name === './KernelConfig') { return { ensureClashSecret: () => 'a'.repeat(48) }; }
      if (name === './ConfigFiles') { return configFiles; }
      throw new Error('Unexpected import ' + name);
    }
  });
}
const warp = loadWarp();
check('Warp MASQUE 配置：动态字段含引号/反斜杠/换行时仍是合法 JSON 且值不变', () => {
  const poll = {
    state: 2, kind: 'generate-masque',
    private_key: 'pk"quote\\slash\nnewline', peer_public_key: 'peer"key',
    ipv4: '172.16.0.2', ipv6: '2606:4700::1',
    endpoint: '162.159.198.2:443', sni: 'evil"name'
  };
  const text = warp.buildWarpMasqueConfig(poll, '/data/files/ref1nd');
  const cfg = JSON.parse(text);
  const ep = cfg.endpoints[0];
  return {
    pk: ep.private_key === poll.private_key,
    peer: ep.peer_public_key === poll.peer_public_key,
    sni: ep.tls.server_name === poll.sni,
    port: ep.server_port
  };
}, { pk: true, peer: true, sni: true, port: 443 });

check('Warp splitEndpoint 端口必须在 1..65535 且整段是数字', () => {
  return {
    tooBig: warp.splitEndpoint('162.159.198.2:99999', 443).port,
    v6Big: warp.splitEndpoint('[2606:4700::1]:70000', 443).port,
    junk: warp.splitEndpoint('1.2.3.4:443abc', 443).port,
    ok4: warp.splitEndpoint('1.2.3.4:2408', 443).port,
    ok6: warp.splitEndpoint('[2606:4700::1]:2408', 443).host + '|' + warp.splitEndpoint('[2606:4700::1]:2408', 443).port
  };
}, { tooBig: 443, v6Big: 443, junk: 443, ok4: 2408, ok6: '2606:4700::1|2408' });

check('Warp 配置名：保留名/路径穿越拒绝，空名回退默认名，普通名加 .json', () => {
  return {
    reserved: warp.resolveWarpConfigName('subscriptions', 'WARP MASQUE'),
    reserved2: warp.resolveWarpConfigName('vpn-active.json', 'WARP MASQUE'),
    secret: warp.resolveWarpConfigName('clash-secret', 'WARP MASQUE'),
    dotdot: warp.resolveWarpConfigName('a..b', 'WARP MASQUE'),
    empty: warp.resolveWarpConfigName('   ', 'WARP MASQUE'),
    plain: warp.resolveWarpConfigName('My Warp', 'x'),
    keep: warp.resolveWarpConfigName('my.json', 'x'),
    slash: warp.resolveWarpConfigName('a/b', 'x')
  };
}, { reserved: '', reserved2: '', secret: '', dotdot: '', empty: 'WARP MASQUE.json', plain: 'My Warp.json', keep: 'my.json', slash: 'a_b.json' });

// ---------- 6. TailscaleFiles：safeName 按 UTF-8 字节截断、截断/替换后不碰撞；download 拒绝非法 Size ----------
function loadTailscaleFiles() {
  return compiled(read('common/TailscaleFiles.ets'), {
    require: name => {
      if (name === '@kit.AbilityKit') { return { common: {}, Want: class {}, wantConstant: { Flags: {} } }; }
      if (name === '@kit.CoreFileKit') { return { fileIo: fileIo(), picker: {}, fileUri: {} }; }
      if (name === '@kit.ArkTS') {
        return {
          util: {
            generateRandomUUID: () => 'uuid',
            Base64Helper: class { encodeToStringSync() { return ''; } decodeSync(buf) { return new Uint8Array(buf || []); } }
          }
        };
      }
      if (name === '@kit.BasicServicesKit') { return { BusinessError: class {} }; }
      if (name === './TailscaleClient') { return { TailscaleClient: class {}, TailscaleRequest: class {} }; }
      throw new Error('Unexpected import ' + name);
    }
  });
}
const tfScene = loadTailscaleFiles();

check('TailscaleFiles.safeName 100 个汉字（300 字节）截断到 ≤200 字节', () => {
  const out = tfScene.TailscaleFiles.safeName('中'.repeat(100));
  return { bytes: Buffer.byteLength(out, 'utf8') <= 200, nonEmpty: out.length > 0 };
}, { bytes: true, nonEmpty: true });

check('TailscaleFiles.safeName 两个超长原名截断后不能同名；保留扩展名', () => {
  const a = tfScene.TailscaleFiles.safeName('a'.repeat(210) + '1.txt');
  const b = tfScene.TailscaleFiles.safeName('a'.repeat(210) + '2.txt');
  const cn = tfScene.TailscaleFiles.safeName('长'.repeat(100) + '.txt');
  const plain = tfScene.TailscaleFiles.safeName('photo.jpg');
  return {
    differ: a !== b,
    extA: a.endsWith('.txt'),
    extCn: cn.endsWith('.txt'),
    cnBytes: Buffer.byteLength(cn, 'utf8') <= 200,
    plain: plain === 'photo.jpg'
  };
}, { differ: true, extA: true, extCn: true, cnBytes: true, plain: true });

const pending = [];
pending.push(checkAsync('TailscaleFiles.download 拒绝 NaN Size（不得创建空文件并报成功）', async () => {
  const dir = temp('r10-tf-');
  const dest = dir + '/out.bin';
  const tf = tfScene;
  const client = {
    call: async (action) => {
      if (action === 'file-open') { return { Job: { ID: 'j1', Size: NaN } }; }
      return {};
    }
  };
  let threw = '';
  try { await tf.TailscaleFiles.download(client, 'tag', 'x.bin', dest); } catch (e) { threw = e.message; }
  const exists = fs.existsSync(dest);
  fs.rmSync(dir, { recursive: true, force: true });
  return { threw, exists };
}, { threw: '对端声明了非法文件大小', exists: false }));

// ---------- 7. AsyncControl.finiteDelay / VpnExtAbility.delayOne ----------
function loadAsyncControl() {
  return compiled(read('common/AsyncControl.ets'), {
    require: name => {
      if (name === '@kit.ArkTS') { return { util: { TextDecoder: { create: () => ({ decodeToString: () => '' }) }, TextEncoder: class { encodeInto(text) { return Buffer.from(String(text), 'utf8'); } } }, buffer: require('./tailscale-test-support.cjs').compatBuffer() }; }
      if (name === '@kit.CoreFileKit') { return { fileIo: {} }; }
      throw new Error('Unexpected import ' + name);
    }
  });
}
check('AsyncControl.finiteDelay 把非有限/非正数归零', () => {
  const ac = loadAsyncControl();
  return {
    nan: ac.finiteDelay('abc'),
    neg: ac.finiteDelay(-5),
    inf: ac.finiteDelay('Infinity'),
    ok: ac.finiteDelay(123.5),
    zero: ac.finiteDelay(0),
    undef: ac.finiteDelay(undefined),
    strNum: ac.finiteDelay('88')
  };
}, { nan: 0, neg: 0, inf: 0, ok: 123.5, zero: 0, undef: 0, strNum: 88 });

check('VpnExtAbility.delayOne 使用 finiteDelay 并导入 AsyncControl', () => {
  const src = read('vpnextension/VpnExtAbility.ets');
  return {
    imported: /import\s*\{[^}]*\bfiniteDelay\b[^}]*\}\s*from\s*'\.\.\/common\/AsyncControl'/.test(src),
    used: /d\s*=\s*finiteDelay\(/.test(src)
  };
}, { imported: true, used: true });

// ---------- 8. Subscriptions：重复 config 改名 / clash-secret 保留名 ----------
function loadSubs() {
  const io = fileIo();
  io.renameSync = fs.renameSync;
  return compiled(read('common/Subscriptions.ets'), {
    require: name => {
      if (name === '@kit.NetworkKit') { return { http: {} }; }
      if (name === '@kit.CoreFileKit') { return { fileIo: io }; }
      if (name === '@kit.ArkTS') {
        return {
          util: {
            TextDecoder: { create: () => ({ decodeToString: bytes => Buffer.from(bytes).toString('utf8') }) },
            TextEncoder: class { encodeInto(text) { const b = Buffer.from(text, 'utf8'); return { byteLength: b.length }; } }
          },
          buffer: { from: (text, enc) => { const b = Buffer.from(text, enc); return { buffer: b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) }; } }
        };
      }
      if (name === './AsyncControl') { return require('./tailscale-test-support.cjs').loadAsyncControl(io); }
      throw new Error('Unexpected import ' + name);
    }
  });
}
const subs = loadSubs();
check('loadSubscriptions 两条订阅共用同一 config 时给后一条改名并写回', () => {
  const dir = temp('r10-subs-');
  fs.writeFileSync(dir + '/subscriptions.json', JSON.stringify({ items: [
    { name: 'A', url: 'https://a.example.com', tag: 'A', config: 'same.json', interval: '24h' },
    { name: 'B', url: 'https://b.example.com', tag: 'B', config: 'same.json', interval: '24h' }
  ] }));
  const items = subs.loadSubscriptions(dir);
  const saved = JSON.parse(fs.readFileSync(dir + '/subscriptions.json', 'utf8'));
  const out = {
    count: items.length, differ: items[0].config !== items[1].config,
    first: items[0].config, secondStartsSub: items[1].config.startsWith('sub-'),
    persisted: saved.items[1].config === items[1].config
  };
  fs.rmSync(dir, { recursive: true, force: true });
  return out;
}, { count: 2, differ: true, first: 'same.json', secondStartsSub: true, persisted: true });

check('loadSubscriptions 把 clash-secret.json 当作保留名改掉', () => {
  const dir = temp('r10-subs2-');
  fs.writeFileSync(dir + '/subscriptions.json', JSON.stringify({ items: [
    { name: 'A', url: 'https://a.example.com', tag: 'A', config: 'clash-secret.json', interval: '24h' }
  ] }));
  const items = subs.loadSubscriptions(dir);
  const cfg = items[0].config;
  fs.rmSync(dir, { recursive: true, force: true });
  return { renamed: cfg.toLowerCase() !== 'clash-secret.json' && cfg.startsWith('sub-') };
}, { renamed: true });

// ---------- 9. 静态检查：Index / EntryAbility 的真实修复点存在 ----------
check('Index.ets：保留名含 clash-secret、WARP 配置名走 resolveWarpConfigName', () => {
  const idx = read('pages/Index.ets');
  const finish = idx.substring(idx.indexOf('private finishWarpMasque('), idx.indexOf('private startWarpPoll('));
  const start = idx.substring(idx.indexOf('private startWarpMasque('), idx.indexOf('private resetWarpMasqueIdentity('));
  return {
    reserved: /'clash-secret'/.test(idx.substring(idx.indexOf('private isReservedConfigName('), idx.indexOf('private isValidConfigName('))),
    imported: /resolveWarpConfigName/.test(idx.substring(0, idx.indexOf('interface StatsJson'))),
    checksInStart: /resolveWarpConfigName\(/.test(start),
    usesInFinish: /const name: string = resolveWarpConfigName\(/.test(finish)
  };
}, { reserved: true, imported: true, checksInStart: true, usesInFinish: true });

check('EntryAbility.recoveryAllowed 对非数组 recovery.json 不抛异常', () => {
  const src = read('entryability/EntryAbility.ets');
  const body = src.substring(src.indexOf('private recoveryAllowed('), src.indexOf('private logCrash('));
  return { arrayChecked: /Array\.isArray\(parsed\)/.test(body) };
}, { arrayChecked: true });

(async () => {
  await Promise.all(pending);
  console.log('\n' + (failed === 0 ? 'ALL OK' : 'FAILED: ' + failed));
  process.exit(failed === 0 ? 0 : 1);
})();