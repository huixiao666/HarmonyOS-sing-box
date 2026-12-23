'use strict';
// 第 24 轮回归：对着 sing-openvpn v0.1.1-0.20261217042010-ab47cee6201b 与 sing-box beta.4 源码，
// 验证 OpenVPN 转换算法名/key-direction/verify-x509-name、JSON 订阅字段类型纠偏、
// 自动补下载 provider 的内容校验、KernelConfig 结构校验与日志注入。
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert');
const { compiled, common, fileIo, loadAsyncControl, nodeWrite } = require('./tailscale-test-support.cjs');

const R = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');
const io = {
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
const subMod = compiled(fs.readFileSync(path.join(R, 'common/Subscriptions.ets'), 'utf8'), {
  require: name => {
    if (name === '@kit.NetworkKit') { return { http: {} }; }
    if (name === '@kit.CoreFileKit') { return { fileIo: io }; }
    if (name === '@kit.ArkTS') { return { util: utf8Util, buffer: compatBuffer }; }
    if (name === './AsyncControl') { return loadAsyncControl(io); }
    throw new Error('Unexpected import ' + name);
  }
}, 'Subscriptions');
const ovpnMod = compiled(fs.readFileSync(path.join(R, 'common/OvpnImport.ets'), 'utf8'), {
  require: name => {
    if (name === '@kit.NetworkKit') { return { http: {}, connection: {} }; }
    throw new Error('Unexpected import ' + name);
  }
}, 'OvpnImport');
const kcMod = common('KernelConfig', fileIo());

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

// ---------------- OvpnImport ----------------
const TEMPLATE = JSON.stringify({
  outbounds: [
    { type: 'selector', tag: '📦 sing-box', outbounds: ['DIRECT'] },
    { type: 'direct', tag: 'DIRECT' }
  ],
  log: { level: 'warn', timestamp: true },
  route: { final: '📦 sing-box' }
});
const BASE = [
  'client', 'proto udp', 'remote 203.0.113.10 1194',
  '<ca>', '-----BEGIN CERTIFICATE-----', 'EXAMPLE', '-----END CERTIFICATE-----', '</ca>'
];
function convert(lines, extra) {
  const r = ovpnMod.convertOvpnToSingBoxConfig(BASE.concat(lines || []).join('\n'), '', '', {}, TEMPLATE);
  const cfg = JSON.parse(r.config);
  return Object.assign({ ep: cfg.endpoints[0], warnings: r.warnings }, extra || {});
}
const epOf = lines => convert(lines).ep;
const warnOf = lines => convert(lines).warnings;

check('F24-1 key-direction 1 + 内嵌 <tls-auth> → direction=client', () =>
  epOf(['key-direction 1', '<tls-auth>', 'KEYDATA', '</tls-auth>']).tls.control_wrap.direction, 'client');
check('F24-1 key-direction 0 + 内嵌 <tls-auth> → direction=server', () =>
  epOf(['key-direction 0', '<tls-auth>', 'KEYDATA', '</tls-auth>']).tls.control_wrap.direction, 'server');
check('F24-1 无 key-direction 不写 direction（向后兼容）', () => {
  const cw = epOf(['<tls-auth>', 'KEYDATA', '</tls-auth>']).tls.control_wrap;
  return { type: cw.type, hasDir: Object.prototype.hasOwnProperty.call(cw, 'direction') };
}, { type: 'tls_auth', hasDir: false });
check('F24-1 tls-auth key.txt 1 仍写 client', () =>
  epOf(['tls-auth ta.key 1', '<tls-auth>', 'KEY', '</tls-auth>']).tls.control_wrap.direction, 'client');

check('F24-2 auth sha256 → SHA256', () => epOf(['auth sha256']).auth, 'SHA256');
check('F24-2 auth SHA-1 → SHA1；ripemd-160 → RIPEMD160', () => [
  epOf(['auth SHA-1']).auth, epOf(['auth ripemd-160']).auth, epOf(['auth md5']).auth
], ['SHA1', 'RIPEMD160', 'MD5']);
check('F24-2 非法 auth 不写字段并告警', () => {
  const c = convert(['auth whirlpool']);
  return { hasAuth: Object.prototype.hasOwnProperty.call(c.ep, 'auth'), warn: c.warnings.some(w => w.includes('auth')) };
}, { hasAuth: false, warn: true });
check('F24-2 cipher/data-ciphers/fallback 规整并过滤非法项', () => {
  const ep = epOf(['cipher aes-256-gcm', 'data-ciphers AES-256-GCM:aes-128-gcm:bad-cipher::aes-256-gcm', 'data-ciphers-fallback chacha20-poly1305']);
  return { data: ep.data_ciphers, fb: ep.data_ciphers_fallback };
}, { data: ['AES-256-GCM', 'AES-128-GCM'], fb: 'CHACHA20-POLY1305' });
check('F24-2 仅 cipher 小写 AES-128-CBC → 同步写 data_ciphers 与 fallback', () => {
  const ep = epOf(['cipher aes-128-cbc']);
  return { data: ep.data_ciphers, fb: ep.data_ciphers_fallback };
}, { data: ['AES-128-CBC'], fb: 'AES-128-CBC' });
check('F24-2 CFB/OFB 流密码合法（BF-CFB / aes-256-ofb）', () => {
  const ep = epOf(['data-ciphers BF-CFB:AES-256-OFB']);
  return ep.data_ciphers;
}, ['BF-CFB', 'AES-256-OFB']);
check('F24-2 非法 cipher（rc4）不写任何 cipher 字段且告警', () => {
  const c = convert(['cipher rc4']);
  return { keys: Object.keys(c.ep).filter(k => /cipher/.test(k)), warn: c.warnings.some(w => w.includes('cipher')) };
}, { keys: [], warn: true });
check('F24-2 fallback 非法但 cipher 合法 → fallback 回落 cipher', () => {
  const ep = epOf(['cipher AES-256-GCM', 'data-ciphers-fallback rot13']);
  return { data: ep.data_ciphers, fb: ep.data_ciphers_fallback };
}, { data: ['AES-256-GCM'], fb: 'AES-256-GCM' });
check('F24-2 无 cipher 且 data-ciphers 全非法 → 不写 data_ciphers', () => {
  const c = convert(['data-ciphers nope:also-nope']);
  return { has: Object.prototype.hasOwnProperty.call(c.ep, 'data_ciphers'), hasFb: Object.prototype.hasOwnProperty.call(c.ep, 'data_ciphers_fallback') };
}, { has: false, hasFb: false });

check('F24-3 verify-x509-name 带引号空格 + subject 类型', () => {
  const tls = epOf(['verify-x509-name "My VPN Server" subject']).tls;
  return { name: tls.server_name, type: tls.server_name_type };
}, { name: 'My VPN Server', type: 'subject' });
check('F24-3 verify-x509-name name-prefix 类型', () => {
  const tls = epOf(['verify-x509-name vpn.example.com name-prefix']).tls;
  return { name: tls.server_name, type: tls.server_name_type };
}, { name: 'vpn.example.com', type: 'name-prefix' });
check('F24-3 verify-x509-name 省略类型 → 不写 server_name_type', () => {
  const tls = epOf(['verify-x509-name vpn.example.com']).tls;
  return { name: tls.server_name, hasType: Object.prototype.hasOwnProperty.call(tls, 'server_name_type') };
}, { name: 'vpn.example.com', hasType: false });
check('F24-3 verify-x509-name 非法类型被忽略', () => {
  const tls = epOf(['verify-x509-name vpn.example.com bogus']).tls;
  return { name: tls.server_name, hasType: Object.prototype.hasOwnProperty.call(tls, 'server_name_type') };
}, { name: 'vpn.example.com', hasType: false });
check('F24-3 remote 行内 # 注释不被当作 proto', () => {
  const r = ovpnMod.convertOvpnToSingBoxConfig(
    ['client', 'proto udp', 'remote 203.0.113.10 1194 udp # JP node', '<ca>', 'X', '</ca>'].join('\n'),
    '', '', {}, TEMPLATE);
  const cfg = JSON.parse(r.config);
  return cfg.endpoints[0].servers[0].network;
}, 'udp');

// ---------------- Subscriptions JSON 节点 ----------------
const jsonNodes = list => subMod.parseNodeLinks(JSON.stringify({ outbounds: list }));
const VLESS = extra => Object.assign({ type: 'vless', tag: 'v', server: 'a.example.com', server_port: 443, uuid: '11111111-2222-4333-8444-555555555555' }, extra);

check('F24-4 JSON shadowsocks 非法 method（rc4）跳过', () =>
  jsonNodes([{ type: 'shadowsocks', tag: 'bad', server: 'a.example.com', server_port: 8388, method: 'rc4', password: 'pw' }, VLESS({ tag: 'ok' })]).map(n => n.tag), ['ok']);
check('F24-4 JSON shadowsocks 空密码跳过', () =>
  jsonNodes([{ type: 'shadowsocks', tag: 'bad', server: 'a.example.com', server_port: 8388, method: 'aes-256-gcm', password: '' }]).length, 0);
check('F24-4 JSON shadowsocks 2022-blake3 非法 PSK 跳过', () =>
  jsonNodes([{ type: 'shadowsocks', tag: 'bad', server: 'a.example.com', server_port: 8388, method: '2022-blake3-aes-128-gcm', password: 'short' }]).length, 0);
check('F24-4 JSON shadowsocks 合法 method 规整小写并保留', () => {
  const ns = jsonNodes([{ type: 'shadowsocks', tag: 'ok', server: 'a.example.com', server_port: 8388, method: 'AES-256-GCM', password: 'pw' }]);
  return ns.length === 1 ? { method: ns[0].method, password: ns[0].password } : { count: ns.length };
}, { method: 'aes-256-gcm', password: 'pw' });
check('F24-4 JSON shadowsocks 缺 method/password 跳过', () => jsonNodes([
  { type: 'shadowsocks', tag: 'a', server: 'a.example.com', server_port: 8388 },
  { type: 'shadowsocks', tag: 'b', server: 'a.example.com', server_port: 8388, method: 'aes-256-gcm' }
]).length, 0);

check('F24-5 tls.enabled "true" / insecure "1" / disable_sni 0 规整为 bool', () => {
  const n = jsonNodes([VLESS({ tag: 'ok', tls: { enabled: 'true', insecure: '1', disable_sni: 0 } })])[0];
  return { e: n.tls.enabled, i: n.tls.insecure, d: n.tls.disable_sni };
}, { e: true, i: true, d: false });
check('F24-5 tls.enabled 非法字符串 "yes" → false', () => {
  const n = jsonNodes([VLESS({ tag: 'ok', tls: { enabled: 'yes' } })])[0];
  return n.tls.enabled;
}, false);
check('F24-5 tls.server_name 非字符串（数字）丢节点', () =>
  jsonNodes([VLESS({ tag: 'bad', tls: { enabled: true, server_name: 123 } }), VLESS({ tag: 'ok' })]).map(n => n.tag), ['ok']);
check('F24-5 tls.alpn 混合数组只保留非空字符串', () => {
  const n = jsonNodes([VLESS({ tag: 'ok', tls: { enabled: true, alpn: [123, 'h2', '', 'http/1.1'] } })])[0];
  return n.tls.alpn;
}, ['h2', 'http/1.1']);
check('F24-5 tls.alpn 单字符串保持；数字丢节点', () => ({
  str: jsonNodes([VLESS({ tag: 'a', tls: { enabled: true, alpn: 'h2' } })]).length,
  num: jsonNodes([VLESS({ tag: 'b', tls: { enabled: true, alpn: 123 } })]).length
}), { str: 1, num: 0 });
check('F24-5 transport.path 数字/布尔转字符串并清理', () => {
  const a = jsonNodes([VLESS({ tag: 'a', transport: { type: 'ws', path: 123 } })])[0];
  const b = jsonNodes([VLESS({ tag: 'b', transport: { type: 'ws', path: true } })])[0];
  return [a.transport.path, b.transport.path];
}, ['123', 'true']);
check('F24-5 transport.path 对象/数组丢节点', () => ({
  obj: jsonNodes([VLESS({ tag: 'a', transport: { type: 'ws', path: {} } })]).length,
  arr: jsonNodes([VLESS({ tag: 'b', transport: { type: 'ws', path: [] } })]).length
}), { obj: 0, arr: 0 });
check('F24-5 transport.headers 标量值转字符串、非标量忽略', () => {
  const n = jsonNodes([VLESS({ tag: 'ok', transport: { type: 'ws', headers: { Host: 123, 'X-A': 'b', Empty: null, Obj: {}, Arr: [1] } } })])[0];
  return n.transport.headers;
}, { Host: '123', 'X-A': 'b' });
check('F24-5 transport.headers 数组/字符串丢节点', () => ({
  arr: jsonNodes([VLESS({ tag: 'a', transport: { type: 'ws', headers: ['Host'] } })]).length,
  str: jsonNodes([VLESS({ tag: 'b', transport: { type: 'ws', headers: 'Host:x' } })]).length
}), { arr: 0, str: 0 });
check('F24-5 transport.host 数组过滤非字符串、数字丢节点、字符串保留', () => {
  const a = jsonNodes([VLESS({ tag: 'a', transport: { type: 'http', host: ['a.com', 1, null, 'b.com'] } })])[0];
  const b = jsonNodes([VLESS({ tag: 'b', transport: { type: 'http', host: 123 } })]).length;
  const c = jsonNodes([VLESS({ tag: 'c', transport: { type: 'http', host: 'a.com' } })])[0];
  return { a: a.transport.host, b, c: c.transport.host };
}, { a: ['a.com', 'b.com'], b: 0, c: 'a.com' });
check('F24-5 transport.service_name 数字转字符串、对象丢节点', () => {
  const a = jsonNodes([VLESS({ tag: 'a', transport: { type: 'grpc', service_name: 123 } })])[0];
  const b = jsonNodes([VLESS({ tag: 'b', transport: { type: 'grpc', service_name: {} } })]).length;
  return { a: a.transport.service_name, b };
}, { a: '123', b: 0 });
check('F24-5 multiplex 非对象（字符串/数字/数组）丢节点；enabled "true" 规整', () => ({
  str: jsonNodes([VLESS({ tag: 'a', multiplex: 'x' })]).length,
  num: jsonNodes([VLESS({ tag: 'b', multiplex: 5 })]).length,
  arr: jsonNodes([VLESS({ tag: 'c', multiplex: [] })]).length,
  enabled: jsonNodes([VLESS({ tag: 'd', multiplex: { enabled: 'true', protocol: 'smux' } })])[0].multiplex
}), { str: 0, num: 0, arr: 0, enabled: { enabled: true, protocol: 'smux' } });
check('F24-5 multiplex null 保持可解析', () =>
  jsonNodes([VLESS({ tag: 'a', multiplex: null })]).length, 1);
check('F24-5 quic + tls.enabled "true" 按容错布尔保留', () => {
  const n = jsonNodes([VLESS({ tag: 'q', tls: { enabled: 'true' }, transport: { type: 'quic' } })])[0];
  return { tls: n.tls.enabled, tr: n.transport.type };
}, { tls: true, tr: 'quic' });
check('F24-5 quic 未启用 tls 仍丢节点', () =>
  jsonNodes([VLESS({ tag: 'q', transport: { type: 'quic' } })]).length, 0);
check('F24-5 tls.utls.enabled "true" 规整为 bool，非法指纹回退 chrome', () => {
  const n = jsonNodes([VLESS({ tag: 'u', tls: { enabled: true, utls: { enabled: 'true', fingerprint: 'bogus' } } })])[0];
  return n.tls.utls;
}, { enabled: true, fingerprint: 'chrome' });
check('F24-5 tls.reality.enabled "true" + 合法公钥 → true', () => {
  const pbk = Buffer.alloc(32, 0x5a).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  const n = jsonNodes([VLESS({ tag: 'r', tls: { enabled: true, reality: { enabled: 'true', public_key: pbk, short_id: 'abcdef' } } })])[0];
  return { enabled: n.tls.reality.enabled, pk: n.tls.reality.public_key.length, utls: n.tls.utls.enabled };
}, { enabled: true, pk: 43, utls: true });
check('F24-5 tls.reality.enabled "true" 但公钥非法 → 关掉 reality', () => {
  const n = jsonNodes([VLESS({ tag: 'r', tls: { enabled: true, reality: { enabled: 'true', public_key: 'bad' } } })])[0];
  return n.tls.reality.enabled;
}, false);
check('F23 兼容：缺 server/port 的 JSON 节点仍保留', () =>
  jsonNodes([{ type: 'vless', tag: 'a', uuid: '11111111-2222-4333-8444-555555555555' }]).map(n => n.tag), ['a']);
check('F24-5 outbounds 混入原始值不抛出', () =>
  jsonNodes([1, 'x', true, null, [], VLESS({ tag: 'ok' })]).map(n => n.tag), ['ok']);

// ---------------- Index.ensureProviderFiles 结构 ----------------
const indexSrc = fs.readFileSync(path.join(R, 'pages/Index.ets'), 'utf8');
const ensureStart = indexSrc.indexOf('private async ensureProviderFiles(');
const ensureEnd = indexSrc.indexOf('private rebuildSubscriptionConfigs(', ensureStart);
const ensureBody = indexSrc.slice(ensureStart, ensureEnd);
check('F24-6 ensureProviderFiles 有内容校验且位于写盘之前', () => {
  const full = ensureBody.indexOf('completeSubscriptionConfig(dl.content, true)');
  const off = ensureBody.indexOf('parseNodeLinks(dl.content).length === 0');
  const ref = ensureBody.indexOf('looksLikeProviderNodes(dl.content)');
  const write = ensureBody.indexOf('writeProviderFile(this.ctxDir(), still, dl.content)');
  return { method: ensureStart > 0, fullOk: full > 0 && full < write, officialOk: off > 0 && off < write, refOk: ref > 0 && ref < write, writeAfter: write > 0 };
}, { method: true, fullOk: true, officialOk: true, refOk: true, writeAfter: true });
check('F24-6 full 模式校验失败（空返回）必须抛错', () => /if \(fullText === ''\)/.test(ensureBody), true);
check('F24-9 commitOvpn 在成功提示中展示转换告警', () => {
  const start = indexSrc.indexOf('private async commitOvpn(');
  const body = indexSrc.slice(start, indexSrc.indexOf('private async ovpnDownloadAndImport(', start));
  return /res\.warnings\.length > 0/.test(body) && /res\.warnings\.slice\(0, 2\)\.join/.test(body) && /toast\(okMsg\)/.test(body);
}, true);

// ---------------- KernelConfig ----------------
check('F24-7 validate 拒绝顶层原始值与非法 inbounds/outbounds/experimental 元素', () => {
  const v = kcMod.validateKernelConfig;
  return {
    topNum: v('123'),
    topStr: v('"abc"'),
    topBool: v('true'),
    inPrim: v('{"inbounds":[1]}'),
    inNull: v('{"inbounds":[null]}'),
    inTypeNum: v('{"inbounds":[{"type":123}]}'),
    inTypeObj: v('{"inbounds":[{"type":{}}]}'),
    outPrim: v('{"outbounds":[1]}'),
    expStr: v('{"experimental":"x"}'),
    ok: v('{"inbounds":[{"type":"mixed","listen_port":7890}],"outbounds":[{"type":"direct","tag":"d"}]}')
  };
}, {
  topNum: '配置顶层必须是 JSON 对象（当前是数字/字符串/布尔）',
  topStr: '配置顶层必须是 JSON 对象（当前是数字/字符串/布尔）',
  topBool: '配置顶层必须是 JSON 对象（当前是数字/字符串/布尔）',
  inPrim: 'inbounds[0] 必须是对象',
  inNull: 'inbounds[0] 必须是对象',
  inTypeNum: 'inbounds[0] 缺少 type',
  inTypeObj: 'inbounds[0] 缺少 type',
  outPrim: 'outbounds[0] 必须是对象',
  expStr: 'experimental 必须是对象',
  ok: ''
});
check('F24-7 proxyOnlyConfig 过滤原始入站并保留合法入站', () => {
  const cfg = JSON.parse(kcMod.proxyOnlyConfig(JSON.stringify({
    inbounds: [1, 'x', [], null, { type: 'tun', tag: 't' }, { type: 'mixed', tag: 'm', listen: '127.0.0.1', listen_port: 1080 }],
    outbounds: [{ type: 'direct', tag: 'd' }]
  })));
  return cfg.inbounds.map(i => i.tag);
}, ['m']);
check('F24-7 proxyOnlyConfig 顶层原始值/experimental 字符串不再抛 TypeError', () => {
  const out = [];
  for (const text of ['123', '"abc"', 'true', '{"inbounds":[],"experimental":"bad"}', '{"inbounds":[],"experimental":{"clash_api":"bad"}}']) {
    try {
      const c = JSON.parse(kcMod.proxyOnlyConfig(text));
      out.push(Array.isArray(c.inbounds) && c.inbounds.length === 1 && c.experimental.clash_api.external_controller.length > 0);
    } catch (e) { out.push('threw:' + e.message); }
  }
  return out;
}, [true, true, true, true, true]);
check('F24-7 proxyOnlyConfig 去掉 tun 后回退默认 mixed', () => {
  const cfg = JSON.parse(kcMod.proxyOnlyConfig('{"inbounds":[{"type":"tun","tag":"t"}]}'));
  return { len: cfg.inbounds.length, type: cfg.inbounds[0].type, port: cfg.inbounds[0].listen_port };
}, { len: 1, type: 'mixed', port: 7890 });
check('F24-8 withKernelLog log 为字符串/数字/数组时替换为对象并写入落盘配置', () => {
  const r = [];
  for (const bad of ['warn', 1, ['a']]) {
    const cfg = JSON.parse(kcMod.withKernelLog(JSON.stringify({ log: bad, inbounds: [] }), '/data/files'));
    r.push({ isObj: typeof cfg.log === 'object' && !Array.isArray(cfg.log), disabled: cfg.log.disabled, hasOut: cfg.log.output.endsWith('/kernel.log'), hasLevel: typeof cfg.log.level === 'string' });
  }
  return r;
}, [
  { isObj: true, disabled: false, hasOut: true, hasLevel: true },
  { isObj: true, disabled: false, hasOut: true, hasLevel: true },
  { isObj: true, disabled: false, hasOut: true, hasLevel: true }
]);
check('F24-8 withKernelLog 保留合法 log 对象的 timestamp，并打开 disabled', () => {
  const cfg = JSON.parse(kcMod.withKernelLog(JSON.stringify({ log: { level: 'trace', timestamp: true, disabled: true }, inbounds: [] }), '/data/files'));
  return { ts: cfg.log.timestamp, disabled: cfg.log.disabled, out: cfg.log.output, lv: cfg.log.level };
}, { ts: true, disabled: false, out: '/data/files/kernel.log', lv: 'info' });
check('F24-8 withKernelLog log null / 非对象顶层原样返回不抛', () => ({
  nullLog: (() => { try { return JSON.parse(kcMod.withKernelLog('{"log":null,"inbounds":[]}', '/d')).log.output; } catch (e) { return 'threw'; } })(),
  arr: kcMod.withKernelLog('[1,2]', '/d'),
  prim: kcMod.withKernelLog('123', '/d')
}), { nullLog: '/d/kernel.log', arr: '[1,2]', prim: '123' });

console.log('ROUND24 passed=' + passed + ' failed=' + failed);
if (failed > 0) {
  console.log('FAILED: ' + failures.join(' | '));
  process.exit(1);
}