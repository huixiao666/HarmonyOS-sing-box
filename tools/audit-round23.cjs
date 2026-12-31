'use strict';
// 第 23 轮回归：对着内核源码（E:\1\src\sing-box-1.15.0-beta.4 与 sing-shadowsocks2）深挖
// 「一颗坏节点拖垮整份配置」在订阅链路上的剩余入口：
//   F23-1 shadowsocks method 白名单 / 空密码 / 2022-blake3 PSK 格式
//   F23-2 ws/http/httpupgrade 传输 path 畸形百分号（内核 parse path）
//   F23-3 JSON 订阅非法出站类型 / 非法 utls / reality / flow / transport / server_port 等字段规整 + SIP008 支持
//   F23-4 VLESS flow xtls-rprx-vision-udp443 别名映射；allowInsecure 值 trim
//   F23-5 reF1nd 模式订阅校验过窄（Clash YAML / SIP008 / vmess·hysteria2·tuic 链接）
//   F23-6 静态配置节点 detour 指向不存在出站（outbound detour not found）
//   F23-7 OvpnImport 2MB 上限按 UTF-8 字节 + 删除死代码 blockOf
const fs = require('node:fs');
const path = require('node:path');
const { compiled, loadAsyncControl, nodeWrite } = require('./tailscale-test-support.cjs');

const R = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');
const fileIo = {
  OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
  accessSync: p => fs.existsSync(p),
  readTextSync: p => fs.readFileSync(p, 'utf8'),
  openSync: p => ({ fd: fs.openSync(p, 'w') }),
  closeSync: f => fs.closeSync(f.fd),
  writeSync: (fd, data) => nodeWrite(fd, data),
  renameSync: (a, b) => fs.renameSync(a, b),
  unlinkSync: p => fs.unlinkSync(p),
  mkdirSync: (p, r) => fs.mkdirSync(p, { recursive: !!r })
};
const utf8Util = { TextDecoder: { create: () => ({ decodeToString: bytes => Buffer.from(bytes).toString('utf8') }) } };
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

let passed = 0;
let failed = 0;
const failures = [];
function check(label, fn, expected) {
  let got;
  try { got = fn(); } catch (e) { got = { threw: e.message }; }
  const ok = JSON.stringify(got) === JSON.stringify(expected);
  if (ok) { passed++; } else { failed++; failures.push(label); }
  console.log((ok ? 'OK   ' : 'FAIL ') + label + ' => ' + JSON.stringify(got));
  if (!ok) { console.log('     expected => ' + JSON.stringify(expected)); }
}
const one = link => {
  const n = mod.parseNodeLinks(link);
  return n.length === 1 ? n[0] : { count: n.length };
};
const ssOne = link => {
  const n = mod.parseNodeLinks(link);
  return n.length === 1 ? { method: n[0].method, password: n[0].password, port: n[0].server_port } : { count: n.length };
};
const U = 'vless://11111111-2222-4333-8444-555555555555@a.example.com:443';
const PBK = Buffer.alloc(32, 0x5a).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

// ---------------- F23-1 shadowsocks method / password ----------------
const okMethods = ['none', 'aes-128-ctr', 'aes-192-ctr', 'aes-256-ctr', 'aes-128-cfb', 'aes-192-cfb', 'aes-256-cfb',
  'rc4-md5', 'chacha20-ietf', 'xchacha20', 'aes-128-gcm', 'aes-192-gcm', 'aes-256-gcm',
  'chacha20-ietf-poly1305', 'xchacha20-ietf-poly1305'];
check('ss(15 个非 2022 内核 method 全部保留)', () => okMethods.map(m => mod.parseNodeLinks('ss://' + m + ':pw@h.example.com:8388#n').length), okMethods.map(() => 1));
check('ss(名单外方法 rc4/aes-256-ccm/拼错名 全部丢弃)', () => ['rc4', 'rc4-md5x', 'aes-256-ccm', 'camellia-128-cfb', 'chacha20', 'aes-256-gcm2']
  .map(m => mod.parseNodeLinks('ss://' + m + ':pw@h.example.com:8388#n').length), [0, 0, 0, 0, 0, 0]);
check('ss(大写方法名规整为小写后保留)', () => ssOne('ss://AES-256-GCM:pw@h.example.com:8388#n'), { method: 'aes-256-gcm', password: 'pw', port: 8388 });
check('ss(非 none 空密码丢弃)', () => ['aes-256-gcm', 'chacha20-ietf-poly1305', 'aes-128-cfb', '2022-blake3-aes-256-gcm']
  .map(m => mod.parseNodeLinks('ss://' + m + ':@h.example.com:8388#n').length), [0, 0, 0, 0]);
check('ss(none 允许空密码)', () => ssOne('ss://none:@h.example.com:8388#n'), { method: 'none', password: '', port: 8388 });
const k16 = Buffer.alloc(16, 1).toString('base64');
const k32 = Buffer.alloc(32, 2).toString('base64');
check('ss(2022 合法单密钥 3 种保留)', () => [
  ssOne('ss://2022-blake3-aes-128-gcm:' + k16 + '@h.example.com:8388#a'),
  ssOne('ss://2022-blake3-aes-256-gcm:' + k32 + '@h.example.com:8388#b'),
  ssOne('ss://2022-blake3-chacha20-poly1305:' + k32 + '@h.example.com:8388#c')
], [
  { method: '2022-blake3-aes-128-gcm', password: k16, port: 8388 },
  { method: '2022-blake3-aes-256-gcm', password: k32, port: 8388 },
  { method: '2022-blake3-chacha20-poly1305', password: k32, port: 8388 }
]);
check('ss(2022 多密钥 aes-256 保留 / chacha 丢弃)', () => [
  mod.parseNodeLinks('ss://2022-blake3-aes-256-gcm:' + k32 + ':' + k32 + '@h.example.com:8388#a').length,
  mod.parseNodeLinks('ss://2022-blake3-chacha20-poly1305:' + k32 + ':' + k32 + '@h.example.com:8388#b').length
], [1, 0]);
check('ss(2022 非法 PSK：长度/字符/未填充/错位填充 全部丢弃)', () => [
  'abc', k16, k32.replace(/=+$/, ''), k32 + '====', k32.replace(/=+$/, '') + 'A=',
  Buffer.alloc(24, 3).toString('base64')
].map(k => mod.parseNodeLinks('ss://2022-blake3-aes-256-gcm:' + k + '@h.example.com:8388#n').length), [0, 0, 0, 0, 0, 0]);
check('ss(SIP002 base64 2022 合法保留)', () => {
  const info = Buffer.from('2022-blake3-aes-128-gcm:' + k16, 'utf8').toString('base64');
  const n = mod.parseNodeLinks('ss://' + info + '@h.example.com:8388#b')[0];
  return n ? { method: n.method, password: n.password } : null;
}, { method: '2022-blake3-aes-128-gcm', password: k16 });

// ---------------- F23-2 transport path 畸形百分号 ----------------
check('vless ws path "/ws%zz" → "/ws%25zz"', () => one(U + '?security=tls&type=ws&path=%2Fws%zz&sni=a.example.com#p').transport.path, '%2Fws%25zz');
check('vless ws path 末尾单独 "/ws%" → "/ws%25"', () => one(U + '?security=tls&type=ws&path=%2Fws%&sni=a.example.com#p').transport.path, '%2Fws%25');
check('vless ws path 截断 "%2" → "%252"', () => one(U + '?security=tls&type=ws&path=%2Fws%2&sni=a.example.com#p').transport.path, '%2Fws%252');
check('vless ws 合法 %XX 原样保留', () => one(U + '?security=tls&type=ws&path=%252Fws%25ok&sni=a.example.com#p').transport.path, '%2Fws%25ok');
check('trojan httpupgrade path 同步清理', () => one('trojan://pw@t.example.com:443?type=httpupgrade&path=%2Fup%zz&host=h.example.com#u').transport.path, '%2Fup%25zz');
check('vless tcp+headerType=http path 同步清理', () => one(U + '?security=tls&type=tcp&headerType=http&path=%2Fh%zz&host=h.example.com#h').transport.path, '%2Fh%25zz');
check('vless kcp 传输仍被跳过', () => mod.parseNodeLinks(U + '?security=tls&type=kcp#k').length, 0);

// ---------------- F23-4 VLESS flow 别名 + insecure trim ----------------
check('flow=xtls-rprx-vision-udp443 映射为 xtls-rprx-vision', () => one(U + '?security=tls&flow=xtls-rprx-vision-udp443&sni=a.example.com#f').flow, 'xtls-rprx-vision');
check('flow=xtls-rprx-direct 不写 flow', () => Object.prototype.hasOwnProperty.call(one(U + '?security=tls&flow=xtls-rprx-direct&sni=a.example.com#f'), 'flow'), false);
check('allowInsecure 值带空白仍识别', () => one(U + '?security=tls&allowInsecure=%20true%20&sni=a.example.com#i').tls.insecure, true);
check('legacy chrome 指纹（link）规整成 chrome', () => one(U + '?security=tls&fp=chrome_padding_psk_shuffle&sni=a.example.com#fp').tls.utls.fingerprint, 'chrome');
check('reality 缺 fp 回退 chrome 不变', () => one(U + '?security=reality&pbk=' + PBK + '&sid=ab&sni=a.example.com#r').tls.utls.fingerprint, 'chrome');

// ---------------- F23-3 JSON 订阅出站过滤 / 字段规整 ----------------
const jsonNodes = list => mod.parseNodeLinks(JSON.stringify({ outbounds: list }));
check('JSON 出站类型白名单：ssr/wireguard/naive/dns/pass/loadbalance/unknown 全部跳过',
  () => jsonNodes([
    { type: 'shadowsocksr', tag: 'ssr', server: 'a.example.com', server_port: 443 },
    { type: 'wireguard', tag: 'wg', server: 'a.example.com', server_port: 51820 },
    { type: 'naive', tag: 'naive', server: 'a.example.com', server_port: 443 },
    { type: 'dns', tag: 'dns-out' },
    { type: 'pass', tag: 'pass' },
    { type: 'loadbalance', tag: 'lb', outbounds: ['x'] },
    { type: 'foo', tag: 'foo', server: 'a.example.com', server_port: 1 },
    { type: 'direct', tag: 'DIRECT' },
    { type: 'vless', tag: 'ok1', server: 'b.example.com', server_port: 443, uuid: '11111111-2222-4333-8444-555555555555' }
  ]).map(n => n.tag), ['ok1']);
check('JSON 合法节点类型 vmess/hysteria2/tuic/anytls/ss/socks/http/shadowtls/snell/ssh 保留',
  () => jsonNodes(['vmess', 'hysteria2', 'tuic', 'anytls', 'shadowsocks', 'socks', 'http', 'shadowtls', 'snell', 'ssh']
    .map((t, i) => Object.assign({ type: t, tag: 'n' + i, server: 'a.example.com', server_port: 443 },
      t === 'shadowsocks' ? { method: 'aes-256-gcm', password: 'pw' } : {}))).length, 10);
check('JSON transport type 非法（kcp/xhttp）→ 跳过节点', () => jsonNodes([
  { type: 'vless', tag: 'a', server: 'a.example.com', server_port: 443, transport: { type: 'kcp' } },
  { type: 'vless', tag: 'b', server: 'a.example.com', server_port: 443, transport: { type: 'xhttp' } },
  { type: 'vless', tag: 'c', server: 'a.example.com', server_port: 443, transport: { type: 'ws', path: '/ok' } }
]).map(n => n.tag), ['c']);
check('JSON transport 大写 WS 规整为 ws 且 path 清理', () => {
  const n = jsonNodes([{ type: 'vless', tag: 'a', server: 'a.example.com', server_port: 443, transport: { type: 'WS', path: '/ws%zz' } }])[0];
  return { type: n.transport.type, path: n.transport.path };
}, { type: 'ws', path: '/ws%25zz' });
check('JSON transport quic：未启用 TLS 跳过 / 启用 TLS 保留', () => jsonNodes([
  { type: 'vless', tag: 'q0', server: 'a.example.com', server_port: 443, transport: { type: 'quic' } },
  { type: 'vless', tag: 'q1', server: 'a.example.com', server_port: 443, tls: { enabled: true, server_name: 'a.example.com' }, transport: { type: 'quic' } }
]).map(n => n.tag), ['q1']);
check('JSON utls 指纹：非法→chrome，旧别名→chrome，合法保留', () => jsonNodes([
  { type: 'vless', tag: 'a', server: 'a.example.com', server_port: 443, tls: { enabled: true, utls: { enabled: true, fingerprint: 'bad-fp' } } },
  { type: 'vless', tag: 'b', server: 'a.example.com', server_port: 443, tls: { enabled: true, utls: { enabled: true, fingerprint: 'Chrome_Padding_PSK_Shuffle' } } },
  { type: 'vless', tag: 'c', server: 'a.example.com', server_port: 443, tls: { enabled: true, utls: { enabled: true, fingerprint: 'Firefox' } } }
]).map(n => n.tls.utls.fingerprint), ['chrome', 'chrome', 'firefox']);
check('JSON reality：公钥 +/ 与 = 规整、short_id 转小写', () => {
  const raw = Buffer.alloc(32, 0xfb).toString('base64'); // 含 '+' '/'
  const n = jsonNodes([{ type: 'vless', tag: 'r', server: 'a.example.com', server_port: 443,
    tls: { enabled: true, server_name: 'a.example.com', reality: { enabled: true, public_key: raw, short_id: 'AB' } } }])[0];
  return { pbk: n.tls.reality.public_key, sid: n.tls.reality.short_id, utls: n.tls.utls };
}, { pbk: Buffer.alloc(32, 0xfb).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, ''), sid: 'ab', utls: { enabled: true, fingerprint: 'chrome' } });
check('JSON reality：公钥非法 → 关闭 reality；sid 非法 → 空串', () => jsonNodes([
  { type: 'vless', tag: 'bad', server: 'a.example.com', server_port: 443, tls: { enabled: true, reality: { enabled: true, public_key: 'abc' } } },
  { type: 'vless', tag: 'sid', server: 'a.example.com', server_port: 443, tls: { enabled: true, reality: { enabled: true, public_key: PBK, short_id: 'zz' } } }
]).map(n => ({ tag: n.tag, re: n.tls.reality.enabled, sid: n.tls.reality.short_id === undefined ? null : n.tls.reality.short_id })), [
  { tag: 'bad', re: false, sid: null },
  { tag: 'sid', re: true, sid: '' }
]);
check('JSON reality 已启用但 utls 被禁用 → 强制启用并给 chrome', () => {
  const n = jsonNodes([{ type: 'vless', tag: 'r', server: 'a.example.com', server_port: 443,
    tls: { enabled: true, utls: { enabled: false }, reality: { enabled: true, public_key: PBK } } }])[0];
  return n.tls.utls;
}, { enabled: true, fingerprint: 'chrome' });
check('JSON vless flow 非法清空 / udp443 映射', () => jsonNodes([
  { type: 'vless', tag: 'a', server: 'a.example.com', server_port: 443, flow: 'xtls-rprx-direct' },
  { type: 'vless', tag: 'b', server: 'a.example.com', server_port: 443, flow: 'xtls-rprx-vision-udp443' },
  { type: 'vless', tag: 'c', server: 'a.example.com', server_port: 443, flow: 'xtls-rprx-vision' }
]).map(n => n.flow), ['', 'xtls-rprx-vision', 'xtls-rprx-vision']);
check('JSON server/server_port：非法丢弃、字符串数字转 number、缺失保持兼容', () => jsonNodes([
  { type: 'vless', tag: 'p0', server: 'a.example.com', server_port: 0 },
  { type: 'vless', tag: 'p1', server: 'a.example.com', server_port: 70000 },
  { type: 'vless', tag: 'p2', server: 'a.example.com', server_port: 'abc' },
  { type: 'vless', tag: 'p3', server: 'a.example.com', server_port: '8443' },
  { type: 'vless', tag: 'p4', server: 'a b.com', server_port: 443 },
  { type: 'vless', tag: 'p5', server: 'a.example.com' }
]).map(n => ({ tag: n.tag, port: n.server_port })), [
  { tag: 'p3', port: 8443 }, { tag: 'p5', port: undefined }
]);
check('JSON tls 非对象 → 跳过节点', () => jsonNodes([
  { type: 'vless', tag: 'bad', server: 'a.example.com', server_port: 443, tls: 'yes' },
  { type: 'vless', tag: 'ok', server: 'a.example.com', server_port: 443 }
]).map(n => n.tag), ['ok']);

// ---------------- F23-3b SIP008 ----------------
check('SIP008 转 shadowsocks 出站（坏条目跳过）', () => mod.parseNodeLinks(JSON.stringify({
  version: 1,
  servers: [
    { id: '1', remarks: 'HK', server: 'hk.example.com', server_port: 8388, method: 'aes-256-gcm', password: 'pw1' },
    { id: '2', remarks: '', server: 'jp.example.com', server_port: '8388', method: '2022-blake3-aes-128-gcm', password: k16 },
    { id: '3', remarks: 'bad', server: 'bad.example.com', server_port: 8388, method: 'foo-method', password: 'pw' },
    { id: '4', remarks: 'badkey', server: 'bad.example.com', server_port: 8388, method: '2022-blake3-aes-256-gcm', password: 'oops' }
  ]
})).map(n => ({ type: n.type, tag: n.tag, method: n.method, port: n.server_port })), [
  { type: 'shadowsocks', tag: 'HK', method: 'aes-256-gcm', port: 8388 },
  { type: 'shadowsocks', tag: '2', method: '2022-blake3-aes-128-gcm', port: 8388 }
]);

// ---------------- F23-5 reF1nd 模式订阅格式识别 ----------------
const clashOk = ['proxies:', '  - {name: HK, type: vless, server: a.example.com, port: 443, uuid: u}', '',
  'proxy-groups:', '  - name: Proxy', '    type: select'].join('\n');
const clashBlock = ['proxies:', '  - name: HK', '    type: tuic', '    server: a.example.com', '    port: 443',
  'proxy-groups:', '  - name: G', '    type: select'].join('\n');
const clashBadType = ['proxies:', '  - name: HK', '    type: something-unknown', '    server: a.example.com'].join('\n');
const html = '<!DOCTYPE html><html><body><h1>502 Bad Gateway</h1><script>var proxies = []</script></body></html>';
check('provider 识别：Clash YAML flow 风格 → true', () => mod.looksLikeProviderNodes(clashOk), true);
check('provider 识别：Clash YAML block 风格 → true', () => mod.looksLikeProviderNodes(clashBlock), true);
check('provider 识别：Clash YAML 只有不支持的 type → false', () => mod.looksLikeProviderNodes(clashBadType), false);
check('provider 识别：HTML 错误页 → false', () => mod.looksLikeProviderNodes(html), false);
check('provider 识别：空内容 / 纯空白 → false', () => [mod.looksLikeProviderNodes(''), mod.looksLikeProviderNodes('  \n\t ')], [false, false]);
check('provider 识别：原始 vmess/hysteria2/tuic/anytls/hy2 链接 → true', () => [
  'vmess://eyJ2IjoiMiIsImFkZCI6ImEuZXhhbXBsZS5jb20iLCJwb3J0IjoiNDQzIiwiaWQiOiIxMTExMTExMS0yMjIyLTQzMzMtODQ0NC01NTU1NTU1NTU1NTUifQ==',
  'hysteria2://pw@a.example.com:443?sni=a.example.com#h',
  'tuic://uuid:pw@a.example.com:443#t',
  'anytls://pw@a.example.com:443#a',
  'hy2://pw@a.example.com:443#h2'
].map(t => mod.looksLikeProviderNodes(t)), [true, true, true, true, true]);
check('provider 识别：base64 包裹 vmess 列表 → true', () => {
  const raw = 'vmess://eyJ2IjoiMiIsImFkZCI6ImEuZXhhbXBsZS5jb20iLCJwb3J0IjoiNDQzIiwiaWQiOiIxMTExMTExMS0yMjIyLTQzMzMtODQ0NC01NTU1NTU1NTU1NTUifQ==\nvmess://eyJ2IjoiMiIsImFkZCI6ImIuZXhhbXBsZS5jb20iLCJwb3J0IjoiNDQzIiwiaWQiOiIxMTExMTExMS0yMjIyLTQzMzMtODQ0NC01NTU1NTU1NTU1NTUifQ==';
  return mod.looksLikeProviderNodes(Buffer.from(raw, 'utf8').toString('base64'));
}, true);
check('provider 识别：sing-box JSON 只有 wireguard/tailscale endpoint → true', () => mod.looksLikeProviderNodes(JSON.stringify({
  endpoints: [{ type: 'wireguard', tag: 'wg', address: ['10.0.0.2/32'] }, { type: 'tailscale', tag: 'ts' }]
})), true);
check('provider 识别：sing-box JSON 只有组/特殊出站 → false', () => mod.looksLikeProviderNodes(JSON.stringify({
  outbounds: [{ type: 'direct', tag: 'DIRECT' }, { type: 'selector', tag: 'S', outbounds: ['DIRECT'] }]
})), false);
check('provider 识别：SIP008 合法 → true / 仅坏 server → false', () => [
  mod.looksLikeProviderNodes(JSON.stringify({ servers: [{ remarks: 'a', server: 'a.example.com', server_port: 8388, method: 'aes-256-gcm', password: 'pw' }] })),
  mod.looksLikeProviderNodes(JSON.stringify({ servers: [{ remarks: 'a', server: 'a.example.com', server_port: 8388, method: 'bad', password: 'pw' }] }))
], [true, false]);
check('provider 识别：vless/trojan/ss 既有链接仍 → true', () => [
  mod.looksLikeProviderNodes('vless://11111111-2222-4333-8444-555555555555@a.example.com:443#v'),
  mod.looksLikeProviderNodes('trojan://pw@a.example.com:443#t'),
  mod.looksLikeProviderNodes('ss://aes-256-gcm:pw@a.example.com:8388#s')
], [true, true, true]);

// ---------------- F23-6 静态配置 detour 引用清洗 ----------------
check('静态配置：缺失 detour 清空，有效 detour 保留', () => {
  const tpl = JSON.stringify({
    outbounds: [
      { type: 'selector', tag: '📦 sing-box', outbounds: ['DIRECT'] },
      { type: 'selector', tag: '🚦 FINAL', outbounds: ['📦 sing-box', 'DIRECT'], default: '📦 sing-box' },
      { type: 'direct', tag: 'DIRECT' },
      { type: 'block', tag: '❌ REJECT-DROP' }
    ],
    route: { final: '🚦 FINAL', rules: [] }
  });
  const nodes = [
    { type: 'socks', tag: 'A', server: 'a.example.com', server_port: 1080 },
    { type: 'socks', tag: 'B', server: 'b.example.com', server_port: 1080, detour: 'A' },
    { type: 'socks', tag: 'C', server: 'c.example.com', server_port: 1080, detour: 'gone-node' },
    { type: 'socks', tag: 'D', server: 'd.example.com', server_port: 1080, detour: 'DIRECT' }
  ];
  const out = JSON.parse(mod.buildStaticSubscriptionConfig(tpl, nodes));
  const by = t => out.outbounds.find(o => o.tag === t);
  return { b: by('B').detour, c: by('C').detour, d: by('D').detour };
}, { b: 'A', c: '', d: 'DIRECT' });

// ---------------- F23-7 OvpnImport 字节上限 / 死代码 ----------------
const subSrc = fs.readFileSync(path.join(R, 'common/Subscriptions.ets'), 'utf8');
const ovpnSrc = fs.readFileSync(path.join(R, 'common/OvpnImport.ets'), 'utf8');
const idxSrc = fs.readFileSync(path.join(R, 'pages/Index.ets'), 'utf8');
check('结构：OvpnImport 按 UTF-8 字节判 2MB 且 blockOf 死代码已删', () => ({
  uses: ovpnSrc.indexOf('utf8ByteLength(text) > 2 * 1024 * 1024') >= 0,
  helper: ovpnSrc.indexOf('function utf8ByteLength(text: string): number') >= 0,
  dead: ovpnSrc.indexOf('function blockOf(') < 0
}), { uses: true, helper: true, dead: true });
check('结构：Index 新增订阅/更新订阅都调用 looksLikeProviderNodes', () => {
  const addStart = idxSrc.indexOf('private async doAddSubscription');
  const addEnd = idxSrc.indexOf('private applySubscription', addStart);
  const addBody = idxSrc.substring(addStart, addEnd);
  const updStart = idxSrc.indexOf('private async updateSubscription');
  const updEnd = idxSrc.indexOf('private async shareConfigFile', updStart);
  const updBody = idxSrc.substring(updStart, updEnd);
  return {
    add: addBody.indexOf('looksLikeProviderNodes(content)') >= 0 && addBody.indexOf('parseNodeLinks(content)') >= 0,
    upd: updBody.indexOf('looksLikeProviderNodes(content)') >= 0,
    imp: /looksLikeProviderNodes,[\s\S]{0,120}firstInvalidGroupDefault \} from '\.\.\/common\/Subscriptions'/.test(idxSrc)
  };
}, { add: true, upd: true, imp: true });
check('结构：Subscriptions 关键修复点存在', () => ({
  ss: /const SS_METHODS: string\[\] = \['none',/.test(subSrc) && subSrc.indexOf('2022-blake3-chacha20-poly1305') >= 0,
  path: subSrc.indexOf('function sanitizeTransportPath(raw: string): string') >= 0,
  flow: subSrc.indexOf('function normalizeVlessFlow(raw: string): string') >= 0 && subSrc.indexOf("v === 'xtls-rprx-vision-udp443'") >= 0,
  legacy: subSrc.indexOf("const UTLS_LEGACY_CHROME: string[]") >= 0,
  types: subSrc.indexOf("const KERNEL_NODE_TYPES: string[]") >= 0 && subSrc.indexOf("'shadowsocksr'") < 0,
  sse: subSrc.indexOf('function isValidSs2022Key(password: string, method: string): boolean') >= 0,
  detour: subSrc.indexOf('origTagMap[d]') >= 0,
  provider: subSrc.indexOf('export function looksLikeProviderNodes(raw: string): boolean') >= 0
}), { ss: true, path: true, flow: true, legacy: true, types: true, sse: true, detour: true, provider: true });

// ---------------- OvpnImport 行为：2MB 上限按字节 ----------------
(async () => {
  let bigText = '';
  const lines = ['client', 'proto udp', 'remote vpn.example.com 1194', 'cipher AES-256-GCM', 'auth SHA256'];
  // 700k 个中文字符 = 2.1MB UTF-8，但 text.length 只有 700k（旧实现会放行）
  lines.push('# ' + '中'.repeat(700000));
  bigText = lines.join('\n');
  let smallText = ['client', 'proto udp', 'remote vpn.example.com 1194', 'cipher AES-256-GCM', 'auth SHA256', '# ok'].join('\n');
  let mode = 'big';
  const ovpnMod = compiled(fs.readFileSync(path.join(R, 'common/OvpnImport.ets'), 'utf8'), {
    require: name => {
      if (name === '@kit.NetworkKit') {
        return {
          connection: {},
          http: {
            RequestMethod: { GET: 'GET' },
            HttpDataType: { STRING: 0 },
            createHttp: () => ({
              request: () => Promise.resolve({ responseCode: 200, result: mode === 'big' ? bigText : smallText }),
              destroy: () => {}
            })
          }
        };
      }
      throw new Error('Unexpected import ' + name);
    }
  }, 'OvpnImport');
  let bigErr = '';
  try { await ovpnMod.downloadOvpnText('https://vpn.example.com/a.ovpn'); } catch (e) { bigErr = e.message; }
  const bigOk = bigErr.indexOf('超过 2 MB') >= 0;
  if (bigOk) { passed++; } else { failed++; failures.push('OvpnImport 大中文文本应按字节拒绝'); }
  console.log((bigOk ? 'OK   ' : 'FAIL ') + 'OvpnImport 700k 中文字符(2.1MB) 应被 2MB 字节上限拒绝 => ' + JSON.stringify(bigErr));
  mode = 'small';
  let smallErr = '';
  let smallVal = '';
  try { smallVal = await ovpnMod.downloadOvpnText('https://vpn.example.com/a.ovpn'); } catch (e) { smallErr = e.message; }
  const smallOk = smallErr === '' && smallVal.indexOf('remote vpn.example.com') >= 0;
  if (smallOk) { passed++; } else { failed++; failures.push('OvpnImport 小文本应正常返回'); }
  console.log((smallOk ? 'OK   ' : 'FAIL ') + 'OvpnImport 小配置正常返回 => ' + JSON.stringify({ err: smallErr, len: smallVal.length }));
  // 代理不设全局 process.exitCode 时保持退出码语义
  console.log('passed=' + passed + ' failed=' + failed);
  process.exit(failed === 0 ? 0 : 1);
})();
