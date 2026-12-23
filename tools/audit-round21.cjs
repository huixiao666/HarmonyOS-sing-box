'use strict';
// 第 21 轮回归：shadowsocks 明文 userinfo 被误当 base64 解码 + base64url / CR 分行兼容。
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
// 与设备一致的 @ohos.buffer 桩：buffer 可能是整块内存池的视图，必须带 byteOffset/length。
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
const brief = n => n === null ? null : { method: n.method, password: n.password, server: n.server, server_port: n.server_port, tag: n.tag };
const one = link => {
  const nodes = mod.parseNodeLinks(link);
  return nodes.length === 1 ? brief(nodes[0]) : { count: nodes.length };
};

// ---- F21-1 明文 ss://（method:password@host）不能再被 base64 误解 ----
// 修复前：base64('aes-256-gcm:hfzrY}') 的乱码里恰好含 ':' → method/password 全是乱码。
check('明文 ss(userinfo 含 }，旧实现解码乱码里带冒号)', () => one('ss://aes-256-gcm:hfzrY}@a.example.com:8388#plain'),
  { method: 'aes-256-gcm', password: 'hfzrY}', server: 'a.example.com', server_port: 8388, tag: 'plain' });
check('明文 ss(百分号编码密码)', () => one('ss://chacha20-ietf-poly1305:abc%3F%3E%3E@a.example.com:8388#pct'),
  { method: 'chacha20-ietf-poly1305', password: 'abc?>>', server: 'a.example.com', server_port: 8388, tag: 'pct' });
check('明文 ss(密码里带畸形百分号不整条丢)', () => one('ss://aes-256-gcm:pa%zzss@a.example.com:8388#badpct'),
  { method: 'aes-256-gcm', password: 'pa%zzss', server: 'a.example.com', server_port: 8388, tag: 'badpct' });
check('明文 ss(密码含 @ 时按最后一个 @ 切)', () => one('ss://aes-256-gcm:p@ss@a.example.com:8388#at'),
  { method: 'aes-256-gcm', password: 'p@ss', server: 'a.example.com', server_port: 8388, tag: 'at' });
check('明文 ss(带 plugin 查询串照旧)', () => one('ss://aes-256-gcm:hfzrY}@a.example.com:8388?plugin=obfs-local%3Bobfs%3Dhttp#plug'),
  { method: 'aes-256-gcm', password: 'hfzrY}', server: 'a.example.com', server_port: 8388, tag: 'plug' });

// 穷举一批「明文 userinfo 的 base64 乱码里恰好含冒号」的密码：修复前会被解成乱码方法名
check('明文 ss(批量 400 组：base64 乱码含冒号的密码全部按明文解析)', () => {
  // 说明：字符集不含 '#'/'?'/'%' —— 它们在 URL 里是定界符，原样出现必须由面板先做百分号编码。
  const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789{}!@';
  let seed = 20261223;
  const next = () => { seed = (seed * 1103515245 + 12345) & 0x7fffffff; return seed; };
  let poisoned = 0;
  let wrong = 0;
  for (let k = 0; k < 400; k++) {
    const method = ['aes-256-gcm', 'aes-128-gcm', 'chacha20-ietf-poly1305'][k % 3];
    let pw = '';
    const len = 6 + (next() % 8);
    for (let j = 0; j < len; j++) { pw += chars.charAt(next() % chars.length); }
    const garbage = Buffer.from(method + ':' + pw, 'base64').toString('utf8');
    if (garbage.indexOf(':') > 0) { poisoned++; } // 这些就是旧实现会解错的输入
    const nodes = mod.parseNodeLinks('ss://' + method + ':' + pw + '@h.example.com:8388#n' + k);
    if (nodes.length !== 1 || nodes[0].method !== method || nodes[0].password !== pw) { wrong++; }
  }
  return { poisonedAtLeast: poisoned >= 5, wrong };
}, { poisonedAtLeast: true, wrong: 0 });

// ---- SIP002 各种 base64 变体仍正常 ----
const B64 = Buffer.from('chacha20-ietf-poly1305:abc?>>', 'utf8').toString('base64'); // 含 '/' '=' 
const B64URL = B64.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
check('SIP002 标准 base64', () => one('ss://' + B64 + '@a.example.com:8388#b64'),
  { method: 'chacha20-ietf-poly1305', password: 'abc?>>', server: 'a.example.com', server_port: 8388, tag: 'b64' });
check('SIP002 base64url(URL-safe 字母表、无填充)', () => one('ss://' + B64URL + '@a.example.com:8388#url'),
  { method: 'chacha20-ietf-poly1305', password: 'abc?>>', server: 'a.example.com', server_port: 8388, tag: 'url' });
check('SIP002 百分号转义的 base64(= → %3D)', () => one('ss://' + B64.replace(/=+$/, '') + '%3D@a.example.com:8388#pctb64'),
  { method: 'chacha20-ietf-poly1305', password: 'abc?>>', server: 'a.example.com', server_port: 8388, tag: 'pctb64' });
check('旧版 ss://base64(method:password@host:port)', () => one('ss://' + Buffer.from('aes-128-gcm:pw@a.example.com:8388').toString('base64') + '#legacy'),
  { method: 'aes-128-gcm', password: 'pw', server: 'a.example.com', server_port: 8388, tag: 'legacy' });

// ---- 乱码链接不再产出「毒节点」 ----
check('ss:// 纯乱码 → 丢弃而不是产出乱码 method', () => one('ss://bm90LWEtcmVhbC1saW5r#junk'), { count: 0 });
check('ss:// 非 ASCII 方法名 → 丢弃', () => one('ss://中文方法:密码@a.example.com:8388#cn'), { count: 0 });

// ---- F21-2 base64url 编码的订阅列表也能解 ----
const VLESS = 'vless://11111111-2222-3333-4444-555555555555@v.example.com:443?security=tls&sni=v.example.com&type=ws&path=%2Fws#V1';
const TROJAN = 'trojan://secret@t.example.com:443?sni=t.example.com#T1';
const listB64Url = Buffer.from(VLESS + '\n' + TROJAN, 'utf8').toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
check('base64url 订阅列表(无填充) → 解析出 2 个节点', () => mod.parseNodeLinks(listB64Url).map(n => n.tag), ['V1', 'T1']);
check('标准 base64 订阅列表(折行) → 解析出 2 个节点', () => mod.parseNodeLinks(Buffer.from(VLESS + '\n' + TROJAN, 'utf8').toString('base64')).map(n => n.tag), ['V1', 'T1']);

// ---- F21-3 只用 CR 分行的订阅列表 ----
check('CR 分行(旧 Mac 风格)的链接列表 → 解析出 2 个节点', () => mod.parseNodeLinks(VLESS + '\r' + TROJAN).map(n => n.tag), ['V1', 'T1']);
check('CRLF 分行仍正常', () => mod.parseNodeLinks(VLESS + '\r\n' + TROJAN + '\r\n').map(n => n.tag), ['V1', 'T1']);

// ---- 源码结构断言：确认修复点没有被回退 ----
const src = fs.readFileSync(path.join(R, 'common/Subscriptions.ets'), 'utf8');
const structural = [
  ['isPlausibleSsMethod 存在', /function isPlausibleSsMethod\(method: string\): boolean/],
  ['明文形态(含冒号)不再尝试 base64', /if \(rawInfo\.indexOf\(':'\) >= 0\) \{[\s\S]{0,400}?userinfo = safeDecode\(rawInfo\);/],
  ['base64 候选先做百分号解码', /const plainCandidate: string = safeDecode\(rawInfo\);/],
  ['解码结果必须通过方法名白名单', /isPlausibleSsMethod\(decodedSs\.substring\(0, decColon\)\)/],
  ['旧版解码同样校验方法名', /!isPlausibleSsMethod\(decoded\.substring\(0, sep\)\)/],
  ['decodeUtf8Bytes 归一化 base64url', /text\.split\('-'\)\.join\('\+'\)\.split\('_'\)\.join\('\/'\)/],
  ['parseNodeLinks 兼容 CR 分行', /text\.split\('\\r'\)\.join\('\\n'\)\.split\('\\n'\)/]
];
for (const [label, rx] of structural) {
  check('结构：' + label, () => rx.test(src), true);
}

console.log('passed=' + passed + ' failed=' + failed);
process.exit(failed === 0 ? 0 : 1);