'use strict';
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { compiled } = require('./tailscale-test-support.cjs');

const R = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');
const VALID_UUID = '11111111-2222-4333-8444-555555555555';

let writeImpl = (fd, data) => require('./tailscale-test-support.cjs').nodeWrite(fd, data);
const fileIo = {
  OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
  accessSync: p => fs.existsSync(p),
  readTextSync: p => fs.readFileSync(p, 'utf8'),
  copyFileSync: fs.copyFileSync,
  statSync: p => fs.statSync(p),
  openSync: p => ({ fd: fs.openSync(p, 'w') }),
  closeSync: f => fs.closeSync(f.fd),
  writeSync: (fd, data) => writeImpl(fd, data),
  renameSync: fs.renameSync,
  unlinkSync: fs.unlinkSync,
  mkdirSync: fs.mkdirSync
};
function loadSubs() {
  return compiled(fs.readFileSync(path.join(R, 'common/Subscriptions.ets'), 'utf8'), {
    require: name => {
      if (name === '@kit.NetworkKit') { return { http: {} }; }
      if (name === '@kit.CoreFileKit') { return { fileIo }; }
      if (name === '@kit.ArkTS') {
        return {
          util: {
            TextDecoder: { create: () => ({ decodeToString: bytes => Buffer.from(bytes).toString('utf8') }) },
            TextEncoder: class { encodeInto(text) { const b = Buffer.from(text, 'utf8'); return { byteLength: b.length }; } }
          },
          buffer: { from: (text, enc) => {
            const b = Buffer.from(text, enc);
            return { buffer: b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) };
          } }
        };
      }
      if (name === './AsyncControl') { return require('./tailscale-test-support.cjs').loadAsyncControl(fileIo); }
      throw new Error('Unexpected import ' + name);
    }
  }, 'Subscriptions');
}
const mod = loadSubs();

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
function withDir(raw, fn) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'round9-'));
  fs.writeFileSync(path.join(dir, 'subscriptions.json'), raw);
  try { return fn(dir); } finally { fs.rmSync(dir, { recursive: true, force: true }); }
}

// 1. sanitizeConfigFile 截断碰撞（不同原名截断到 76 字符 + .json 后相同）
check('configFile 超长名字截断后不应碰撞', () => {
  const base = 'c'.repeat(80);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'round9c-'));
  fs.writeFileSync(path.join(dir, 'subscriptions.json'), JSON.stringify({ items: [
    { name: 'A', url: 'https://a.example.com', tag: 'A', config: base + 'AAAA.json', interval: '24h' },
    { name: 'B', url: 'https://b.example.com', tag: 'B', config: base + 'BBBB.json', interval: '24h' }
  ] }));
  const items = mod.loadSubscriptions(dir);
  fs.rmSync(dir, { recursive: true, force: true });
  return { count: items.length, same: items.length === 2 && items[0].config === items[1].config };
}, { count: 2, same: false });

// 2. isReservedConfigBase 大小写不敏感（Windows/部分文件系统大小写不敏感）
check('configFile 保留名大小写不敏感（SUBSCRIPTIONS.json 应被改名）', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'round9r-'));
  fs.writeFileSync(path.join(dir, 'subscriptions.json'), JSON.stringify({ items: [
    { name: 'A', url: 'https://a.example.com', tag: 'A', config: 'SUBSCRIPTIONS.json', interval: '24h' }
  ] }));
  const items = mod.loadSubscriptions(dir);
  fs.rmSync(dir, { recursive: true, force: true });
  return items[0].config.toLowerCase() === 'subscriptions.json';
}, false);

// 3. 账本里同 config 名重复（脏数据）：加载应保留两条但标记重名
check('loadSubscriptions 不因重复 config 静默丢订阅', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'round9d-'));
  fs.writeFileSync(path.join(dir, 'subscriptions.json'), JSON.stringify({ items: [
    { name: 'A', url: 'https://a.example.com', tag: 'A', config: 'same.json', interval: '24h' },
    { name: 'B', url: 'https://b.example.com', tag: 'B', config: 'same.json', interval: '24h' }
  ] }));
  const items = mod.loadSubscriptions(dir);
  fs.rmSync(dir, { recursive: true, force: true });
  return items.length;
}, 2);

// 4. parseNodeLinks JSON 里的 type 大小写（如 "VLESS"）应该小写归一
check('json(节点 type 大写 VLESS 应归一为小写)', () => {
  const nodes = mod.parseNodeLinks(JSON.stringify({ outbounds: [
    { type: 'VLESS', tag: 'A', server: 'a.example.com', server_port: 443, uuid: VALID_UUID }
  ] }));
  return nodes.map(n => n.type);
}, ['vless']);

// 5. parseNodeLinks JSON 中 outbounds 元素缺 type 但 tag 存在的不应保留
check('json(outbounds 中非对象/字符串元素应跳过)', () => {
  const nodes = mod.parseNodeLinks(JSON.stringify({ outbounds: ['str', 7, null, { type: 'vless', tag: 'ok', server: 'a.example.com', server_port: 443, uuid: VALID_UUID }] }));
  return nodes.length === 1 && nodes[0].tag === 'ok';
}, true);

// 6. loadSubscriptions 后 interval 应规范化，updatedAt 保持 0 而不是 NaN
check('loadSubscriptions 数值字段坏值归零', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'round9n-'));
  fs.writeFileSync(path.join(dir, 'subscriptions.json'), JSON.stringify({ items: [
    { name: 'A', url: 'https://a.example.com', tag: 'A', config: 'A.json', interval: '24h', usedTotal: 'abc', updatedAt: -5 }
  ] }));
  const items = mod.loadSubscriptions(dir);
  fs.rmSync(dir, { recursive: true, force: true });
  return { usedTotal: items[0].usedTotal, updatedAt: items[0].updatedAt };
}, { usedTotal: 0, updatedAt: 0 });

// 7. downloadSubscription 应拒绝 HTTP 301/302（非 200）与 http 明文

// 8. queryMap 中参数 key 为空或带空白应忽略，且不整个吞掉后续合法参数
check('vless(query 中空 key 参数不应影响合法参数)', () => {
  const nodes = mod.parseNodeLinks('vless://' + VALID_UUID + '@a.example.com:443?=junk&type=ws&sni=a.example.com#A');
  const n = nodes[0];
  return n.transport ? n.transport.type : null;
}, 'ws');

// 9. 同一 query 参数 key 多次出现：认为最后一个值生效（已有实现），校验 sni 覆盖
check('vless(重复 sni 参数最后一个生效)', () => {
  const n = mod.parseNodeLinks('vless://' + VALID_UUID + '@a.example.com:443?security=tls&sni=first.example.com&sni=last.example.com#A')[0];
  return n.tls ? n.tls.server_name : null;
}, 'last.example.com');

// 10. parseSubscriptionUserinfo 浮点/科学计数法越界应拒绝
check('userinfo(无穷/负/空值忽略，超大 total 不崩)', () => {
  const u = mod.parseSubscriptionUserinfo('upload=1e309; download=NaN; total=1024; expire=-1');
  return u === null ? null : { upload: u.upload, total: u.total, expire: u.expire };
}, { upload: 0, total: 1024, expire: 0 });

// 11. safeDecode 对畸形百分号编码保留原文
check('vless(节点名畸形百分号不崩)', () => {
  const nodes = mod.parseNodeLinks('vless://' + VALID_UUID + '@a.example.com:443#bad%xx');
  return nodes.length === 1;
}, true);

// 12. buildStaticSubscriptionConfig 不修改传入 nodes 数组中的原对象（或至少在重复调用时稳定）
check('static(两次调用输出一致，无节点 tag 污染)', () => {
  const nodes = [
    { type: 'vless', tag: 'HK', server: 'a.example.com', server_port: 443 },
    { type: 'vless', tag: 'HK', server: 'b.example.com', server_port: 443 }
  ];
  const tpl = JSON.stringify({ outbounds: [{ type: 'selector', tag: '📦 sing-box', outbounds: ['DIRECT'] }, { type: 'direct', tag: 'DIRECT' }] });
  const a = mod.buildStaticSubscriptionConfig(tpl, nodes);
  const b = mod.buildStaticSubscriptionConfig(tpl, nodes);
  return a === b;
}, true);

(async () => {
  await checkAsync('download 非 https 应拒绝并给出明确错误', async () => {
    try { await mod.downloadSubscription('http://x.example.com/sub'); return 'no-throw'; } catch (e) { return e.message; }
  }, '订阅地址必须是 https://（明文 http 会泄露订阅 token）');

  // 13. KernelConfig 原子写：注入 rename 失败后旧文件保留、无临时残留
  const kernelSrc = fs.readFileSync(path.join(R, 'common/KernelConfig.ets'), 'utf8');
  const handles = new Map();
  let nextFd = 2000;
  let failKernelRename = false;
  const kio = {
    OpenMode: { READ_ONLY: 0, WRITE_ONLY: 1, READ_WRITE: 2, CREATE: 0o100, TRUNC: 0o1000, APPEND: 0o2000 },
    accessSync: p => { if (!fs.existsSync(p)) { throw new Error('ENOENT'); } return true; },
    statSync: p => { const st = fs.statSync(p); return { size: st.size, isFile: () => st.isFile(), isDirectory: () => st.isDirectory() }; },
    readTextSync: p => fs.readFileSync(p, 'utf8'),
    listFileSync: p => fs.readdirSync(p),
    copyFileSync: (a, b) => fs.copyFileSync(a, b),
    mkdirSync: (p, r) => fs.mkdirSync(p, { recursive: !!r }),
    rmdirSync: p => fs.rmdirSync(p),
    unlinkSync: p => fs.unlinkSync(p),
    renameSync: (a, b) => {
      if (failKernelRename && String(a).indexOf('.tmp.') >= 0) { throw new Error('EIO injected kernel rename'); }
      return fs.renameSync(a, b);
    },
    openSync: (p, flags) => {
      const mode = flags ?? 0;
      const wantRead = (mode & 2) !== 0 || mode === 0;
      const create = (mode & 0o100) !== 0;
      const trunc = (mode & 0o1000) !== 0;
      const f = create && trunc ? (wantRead ? 'w+' : 'w') : 'r+';
      const real = fs.openSync(p, f);
      const id = nextFd++;
      handles.set(id, real);
      return { fd: id };
    },
    closeSync: h => { const key = typeof h === 'number' ? h : h.fd; const real = handles.get(key); if (real !== undefined) { fs.closeSync(real); handles.delete(key); } },
    writeSync: (fd, data) => {
      const real = handles.get(typeof fd === 'number' ? fd : fd.fd);
      const buf = typeof data === 'string' ? Buffer.from(data, 'utf8') : Buffer.from(data instanceof ArrayBuffer ? new Uint8Array(data) : data);
      return fs.writeSync(real, buf);
    },
    fsyncSync: () => {}
  };
  const kc = compiled(kernelSrc, {
    require: name => {
      if (name === '@kit.CoreFileKit') { return { fileIo: kio }; }
      if (name === '@kit.ArkTS') {
        return {
          util: { TextDecoder: { create: (enc, opt) => { const impl = new TextDecoder(enc, opt); return { decodeToString: i => impl.decode(i) }; } }, generateRandomUUID: () => '00000000-0000-4000-8000-000000000000' },
          buffer: require('./tailscale-test-support.cjs').compatBuffer()
        };
      }
      if (name === '@kit.NetworkKit') { return { http: {} }; }
      if (name === '@kit.AbilityKit') { return {}; }
      if (name === '@kit.LocalizationKit') { return {}; }
      if (name === './VpnState') { return { VPN_DESIRED_FILE: 'vpn-desired.json', UI_BG_FILE: 'ui-bg' }; }
      if (name === './AsyncControl') {
        // r19：KernelConfig 现在从 AsyncControl 导入 writeAllBytesView 替代裸 writeSync(content.buffer)
        return {
          PollGate: class {}, utf8LogTail: () => '',
          writeAllText: (fd, text) => { kio.writeSync(fd, text); return typeof text === 'string' ? Buffer.byteLength(text, 'utf8') : 0; },
          writeAllBytesView: (fd, view) => { const b = Buffer.from(view.buffer, view.byteOffset, view.byteLength); kio.writeSync(fd, new Uint8Array(b).buffer); return b.length; }
        };
      }
      throw new Error('Unexpected import ' + name);
    }
  }, 'KernelConfig');
  check('KernelConfig 原子写：rename 失败旧文件保留且不残留 tmp', () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'round9k-'));
    fs.writeFileSync(path.join(dir, 'kernel.json'), JSON.stringify({ kernel: 'official' }));
    fs.writeFileSync(path.join(dir, 'log-level.json'), '{"level":"info"}');
    failKernelRename = true;
    let threw = false;
    try {
      kc.setKernelLogLevel(dir, 'trace');
    } catch (e) {
      threw = true;
    }
    failKernelRename = false;
    const files = fs.readdirSync(dir).sort();
    const content = fs.readFileSync(path.join(dir, 'log-level.json'), 'utf8');
    fs.rmSync(dir, { recursive: true, force: true });
    return { threw, content, leftovers: files.filter(n => n !== 'log-level.json' && n !== 'kernel.json') };
  }, { threw: true, content: '{"level":"info"}', leftovers: [] });
  process.exitCode = failed > 0 ? 1 : 0;
})();
