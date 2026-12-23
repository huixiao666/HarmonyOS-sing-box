'use strict';
// 第 22 轮回归：vless 的 reality / uTLS 字段校验。
// 内核（sing-box）在启动出站时严格校验 tls.utls.fingerprint、tls.reality.public_key、tls.reality.short_id：
//   - 未知指纹        → "unknown uTLS fingerprint: xxx"
//   - reality 无 utls → "uTLS is required by reality client"
//   - pbk 非 url-base64/长度不对 → "decode public_key"
//   - sid 非 hex/奇数长度/超长   → "decode short_id" / "invalid short_id"
// 任一命中都会让内核拒绝**整份**配置（整条订阅的所有节点一起失效）。
const fs = require('node:fs');
const path = require('node:path');
const { compiled, loadAsyncControl } = require('./tailscale-test-support.cjs');

const R = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');
const fileIo = {
  OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
  accessSync: p => fs.existsSync(p),
  readTextSync: p => fs.readFileSync(p, 'utf8'),
  openSync: p => ({ fd: fs.openSync(p, 'w') }),
  closeSync: f => fs.closeSync(f.fd),
  writeSync: (fd, data) => require('./tailscale-test-support.cjs').nodeWrite(fd, data),
  renameSync: (a, b) => fs.renameSync(a, b),
  unlinkSync: p => fs.unlinkSync(p),
  mkdirSync: (p, r) => fs.mkdirSync(p, { recursive: !!r })
};
const utf8Util = {
  TextDecoder: { create: () => ({ decodeToString: bytes => Buffer.from(bytes).toString('utf8') }) }
};
const compatBuffer = {
  from: (text, enc) => {
    const b = Buffer.from(String(text), enc || 'utf8');
    return { buffer: b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength), byteOffset: 0, length: b.length };
  }
};
const mod = compiled(fs.readFileSync(path.join(R, 'common/Subscriptions.ets'), 'utf8'), {
  require: name => {
    if (name === '@kit.NetworkKit') { return { http: {} }; }
    if (name === '@kit.CoreFileKit') { return { fileIo }; }
    if (name === '@kit.ArkTS') { return { util: utf8Util, buffer: compatBuffer }; }
    if (name === './AsyncControl') { return loadAsyncControl(fileIo); }
    throw new Error('Unexpected import ' + name);
  }
}, 'Subscriptions');

let failed = 0;
let passed = 0;
function check(label, fn, expected) {
  let got;
  try { got = fn(); } catch (e) { got = { threw: e.message }; }
  const ok = JSON.stringify(got) === JSON.stringify(expected);
  if (ok) { passed++; } else { failed++; }
  console.log((ok ? 'OK   ' : 'FAIL ') + label + ' => ' + JSON.stringify(got));
  if (!ok) { console.log('     expected => ' + JSON.stringify(expected)); }
}
const U = 'vless://11111111-2222-3333-4444-555555555555';
// 32 字节 -> 标准 base64 44 字符（含 + / 与 = 填充）；url 形态 43 字符
const KEY = Buffer.from(Array.from({ length: 32 }, (_, i) => (0xfb - i * 7) & 0xff));
const STD_PBK = KEY.toString('base64');
const URL_PBK = STD_PBK.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const tlsOf = link => {
  const nodes = mod.parseNodeLinks(link);
  if (nodes.length !== 1) { return { count: nodes.length }; }
  const t = nodes[0].tls;
  return t === undefined ? null : JSON.parse(JSON.stringify(t));
};
const REALITY = (q) => U + '@a.example.com:443?security=reality&sni=x.example.com&type=tcp&' + q + '#r';

// ---- 对照组：合法的 reality（fp=chrome + 43 字符 pbk + 4 位 hex sid）原样保留 ----
check('reality 合法字段原样保留', () => tlsOf(REALITY('pbk=' + URL_PBK + '&sid=abcd&fp=chrome')), {
  enabled: true, server_name: 'x.example.com',
  utls: { enabled: true, fingerprint: 'chrome' },
  reality: { enabled: true, public_key: URL_PBK, short_id: 'abcd' }
});
check('普通 tls + 合法 fp=firefox 仍带 utls', () => tlsOf(U + '@a.example.com:443?security=tls&sni=x.example.com&type=tcp&fp=firefox#t'), {
  enabled: true, server_name: 'x.example.com', utls: { enabled: true, fingerprint: 'firefox' }
});

// ---- F22-1 reality 必须带 uTLS：缺 fp / fp 不认识时回退 chrome ----
check('reality 缺 fp → 自动补 chrome（修复前内核报 uTLS is required by reality client）', () => tlsOf(REALITY('pbk=' + URL_PBK + '&sid=abcd')), {
  enabled: true, server_name: 'x.example.com',
  utls: { enabled: true, fingerprint: 'chrome' },
  reality: { enabled: true, public_key: URL_PBK, short_id: 'abcd' }
});
check('reality fp=hello（未知指纹）→ 回退 chrome（修复前内核报 unknown uTLS fingerprint: hello）', () => tlsOf(REALITY('pbk=' + URL_PBK + '&sid=abcd&fp=hello')), {
  enabled: true, server_name: 'x.example.com',
  utls: { enabled: true, fingerprint: 'chrome' },
  reality: { enabled: true, public_key: URL_PBK, short_id: 'abcd' }
});
check('reality fp=Chrome（大写）→ 规整为小写 chrome', () => tlsOf(REALITY('pbk=' + URL_PBK + '&sid=abcd&fp=Chrome')).utls, { enabled: true, fingerprint: 'chrome' });
check('reality fp=%20randomized%20（带空白）→ 规整为 randomized', () => tlsOf(REALITY('pbk=' + URL_PBK + '&sid=abcd&fp=%20randomized%20')).utls, { enabled: true, fingerprint: 'randomized' });

// ---- F22-2 普通 TLS 的未知 fp 不再写进配置 ----
check('普通 tls fp=hello → 不带 utls（修复前内核报 unknown uTLS fingerprint: hello）', () => tlsOf(U + '@a.example.com:443?security=tls&sni=x.example.com&type=tcp&fp=hello#t'), {
  enabled: true, server_name: 'x.example.com'
});
check('普通 tls 无 fp → 不带 utls', () => tlsOf(U + '@a.example.com:443?security=tls&sni=x.example.com&type=tcp#t'), {
  enabled: true, server_name: 'x.example.com'
});
check('普通 tls fp=360/qq/ios/android/edge/safari/random 全部保留', () => {
  const out = [];
  for (const fp of ['360', 'qq', 'ios', 'android', 'edge', 'safari', 'random', 'randomized']) {
    const t = tlsOf(U + '@a.example.com:443?security=tls&sni=x.example.com&type=tcp&fp=' + fp);
    out.push(t && t.utls ? t.utls.fingerprint : 'none');
  }
  return out;
}, ['360', 'qq', 'ios', 'android', 'edge', 'safari', 'random', 'randomized']);

// ---- F22-3 short_id 非法时省略该字段，而不是原样写进配置 ----
check('reality sid=zzzz（非 hex）→ 省略 short_id', () => tlsOf(REALITY('pbk=' + URL_PBK + '&sid=zzzz&fp=chrome')).reality, { enabled: true, public_key: URL_PBK });
check('reality sid=abc（奇数长度）→ 省略 short_id', () => tlsOf(REALITY('pbk=' + URL_PBK + '&sid=abc&fp=chrome')).reality, { enabled: true, public_key: URL_PBK });
check('reality sid=0123456789abcdef01（超 16 字符）→ 省略 short_id', () => tlsOf(REALITY('pbk=' + URL_PBK + '&sid=0123456789abcdef01&fp=chrome')).reality, { enabled: true, public_key: URL_PBK });
check('reality sid=ABCD（大写 hex）→ 规整为小写 abcd', () => tlsOf(REALITY('pbk=' + URL_PBK + '&sid=ABCD&fp=chrome')).reality, { enabled: true, public_key: URL_PBK, short_id: 'abcd' });
check('reality 无 sid → 不写 short_id 键', () => tlsOf(REALITY('pbk=' + URL_PBK + '&fp=chrome')).reality, { enabled: true, public_key: URL_PBK });
check('reality sid=%20ab%20（带空白）→ 规整为 ab', () => tlsOf(REALITY('pbk=' + URL_PBK + '&sid=%20ab%20&fp=chrome')).reality, { enabled: true, public_key: URL_PBK, short_id: 'ab' });

// ---- F22-4 公钥规整：标准 base64（+/=）换成 url 无填充；非法/长度不对不写 reality ----
check('reality pbk 标准 base64（含 + / =）→ 规整为 43 字符 url 形态', () => tlsOf(REALITY('pbk=' + encodeURIComponent(STD_PBK) + '&sid=abcd&fp=chrome')).reality, { enabled: true, public_key: URL_PBK, short_id: 'abcd' });
check('reality pbk=abc（长度不对）→ 不写 reality，也不写空 utls', () => tlsOf(REALITY('pbk=abc&sid=01')), { enabled: true, server_name: 'x.example.com' });
check('reality pbk=abc 但 fp=chrome → 只保留 utls，不写 reality', () => tlsOf(REALITY('pbk=abc&sid=01&fp=chrome')), { enabled: true, server_name: 'x.example.com', utls: { enabled: true, fingerprint: 'chrome' } });
check('reality 无 pbk → 不写 reality', () => {
  const t = tlsOf(REALITY('sid=abcd'));
  return t.reality === undefined ? 'no-reality' : 'has-reality';
}, 'no-reality');
check('reality pbk 含非法字符 ! → 不写 reality', () => {
  const bad = URL_PBK.substring(0, 42) + '!';
  const t = tlsOf(REALITY('pbk=' + bad + '&sid=abcd&fp=chrome'));
  return t.reality === undefined ? 'no-reality' : 'has-reality';
}, 'no-reality');

// ---- 批量对抗：任意脏 fp / sid / pbk 都不会产出会让内核拒绝整份配置的字段 ----
check('批量 300 组随机脏字段：输出字段全部通过内核口径', () => {
  const FPS = ['chrome', 'Chrome', 'CHROME', 'hello', 'random', 'randomized', 'firefox', 'edge', 'safari', '360', 'qq', 'ios', 'android', 'chrome120', '5.0', '', '  ', 'chrome padding', '%20ios'];
  const SIDS = ['', 'ab', 'abcd', 'ABCD', 'abc', 'zz', '0123456789abcdef', '0123456789abcdef00', '12 34', '-1', '0x12', 'ffffffffffffffff'];
  const PBKS = ['', 'abc', URL_PBK, STD_PBK, URL_PBK + '=', URL_PBK.substring(0, 42), URL_PBK.substring(1), URL_PBK.replace(/-/g, '+'), URL_PBK.replace(/_/g, '/'), 'x'.repeat(43), 'x'.repeat(44)];
  const ALLOWED_FP = ['chrome', 'firefox', 'edge', 'safari', '360', 'qq', 'ios', 'android', 'random', 'randomized'];
  let seed = 20261224;
  const next = () => { seed = (seed * 1103515245 + 12345) & 0x7fffffff; return seed; };
  let bad = 0;
  let realityCount = 0;
  let utlsCount = 0;
  for (let k = 0; k < 300; k++) {
    const sec = k % 3 === 0 ? 'tls' : 'reality';
    const fp = FPS[next() % FPS.length];
    const sid = SIDS[next() % SIDS.length];
    const pbk = PBKS[next() % PBKS.length];
    const link = U + '@a.example.com:443?security=' + sec + '&sni=x.example.com&type=tcp&fp=' + encodeURIComponent(fp) +
      '&sid=' + encodeURIComponent(sid) + '&pbk=' + encodeURIComponent(pbk) + '#n' + k;
    const nodes = mod.parseNodeLinks(link);
    if (nodes.length !== 1) { bad++; continue; }
    const tls = nodes[0].tls;
    if (!tls || tls.enabled !== true) { bad++; continue; }
    if (tls.utls !== undefined) {
      utlsCount++;
      if (tls.utls.enabled !== true || ALLOWED_FP.indexOf(tls.utls.fingerprint) < 0) { bad++; }
    }
    if (tls.reality !== undefined) {
      realityCount++;
      if (tls.utls === undefined) { bad++; }
      if (!/^[A-Za-z0-9_-]{43}$/.test(tls.reality.public_key)) { bad++; }
      if (tls.reality.short_id !== undefined && !/^[0-9a-f]{2,16}$/.test(tls.reality.short_id)) { bad++; }
    }
  }
  return { bad, realitySeen: realityCount > 20, utlsSeen: utlsCount > 20 };
}, { bad: 0, realitySeen: true, utlsSeen: true });

// ---- 结构断言：修复点未被回退 ----
const src = fs.readFileSync(path.join(R, 'common/Subscriptions.ets'), 'utf8');
const structural = [
  ['UTLS_FINGERPRINTS 白名单含 10 个指纹', /const UTLS_FINGERPRINTS: string\[\] = \['chrome', 'firefox', 'edge', 'safari', '360', 'qq', 'ios', 'android',\s*'random', 'randomized'\];/],
  ['normalizeUtlsFingerprint 存在', /function normalizeUtlsFingerprint\(raw: string\): string/],
  ['normalizeRealityPublicKey 做 +/ → -_ 与去 = 并校验 43 位', /function normalizeRealityPublicKey\(raw: string\): string/],
  ['公钥正则 43 位 base64url', /\^\[A-Za-z0-9_-\]\{43\}\$/],
  ['normalizeRealityShortId 校验偶数长度 ≤16 纯 hex', /function normalizeRealityShortId\(raw: string\): string/],
  ['parseVlessLink 走白名单规整 fp', /const fp: string = normalizeUtlsFingerprint\(params\.get\('fp'\) \?\? ''\);/],
  ['parseVlessLink 走公钥/short_id 规整', /realityPbk = normalizeRealityPublicKey\(params\.get\('pbk'\) \?\? ''\);[\s\S]{0,160}realitySid = normalizeRealityShortId\(params\.get\('sid'\) \?\? ''\);/],
  ['reality 缺 fp 时回退 chrome', /\? fp : \(realityPbk\.length > 0 \? 'chrome' : ''\)/]
];
for (const [label, rx] of structural) {
  check('结构：' + label, () => rx.test(src), true);
}

console.log('passed=' + passed + ' failed=' + failed);
process.exit(failed === 0 ? 0 : 1);