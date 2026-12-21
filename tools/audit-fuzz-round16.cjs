// 第16轮：对“不可信输入”解析器做对抗性回归，验证极端输入不抛异常、不产生越权/非法值。
const assert = require('node:assert/strict');
const { common } = require('./tailscale-test-support.cjs');

// 设备上的 util.TextDecoder 提供 decodeToString（Node 只有 decode）；旧桩直接返回 Node 的 TextDecoder，
// 产品代码调用 decodeToString 时抛 TypeError，被 decodeBase64 的 catch 吞成空串，base64 回归其实从未真正解码过。
// 这里按设备形状包一层：decodeToString 按「只解码字节范围」实现，返回字符串。
const utilStub = {
  TextDecoder: {
    create: (enc, opt) => {
      const impl = new TextDecoder(enc, opt);
      return {
        decodeToString: (input) => {
          if (input instanceof ArrayBuffer) { return impl.decode(new Uint8Array(input)); }
          if (ArrayBuffer.isView(input)) { return impl.decode(new Uint8Array(input.buffer, input.byteOffset, input.byteLength)); }
          return impl.decode(input);
        }
      };
    }
  },
  TextEncoder: class { encodeInto(s) { const b = Buffer.from(String(s), 'utf8'); return { byteLength: b.length }; } },
};
// 与设备一致的 Buffer 形状：带 buffer / byteOffset / length（此前返回的是 Node Buffer 对象，
// 缺少设备 @ohos.buffer.Buffer 的 buffer/byteOffset 字段，调用方读取会得到 undefined）。
const bufferStub = { from: (text, enc) => { const b = Buffer.from(String(text), enc || 'utf8'); return { buffer: b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength), byteOffset: 0, length: b.length }; } };
// 刻意模拟真实共享池：解码结果放在一块带前后垃圾的缓冲中间（byteOffset 非 0）。
// 产品代码若忽略 byteOffset/length 直接 new Uint8Array(b.buffer) 就会把垃圾解进节点。
const slabBuffer = { from(text, enc) {
  const raw = Buffer.from(String(text), enc || 'utf8');
  const prefix = Buffer.from('GARBAGE-PREFIX:');
  const slab = Buffer.concat([prefix, raw, Buffer.from('GARBAGE-TAIL')]);
  return { buffer: slab.buffer.slice(slab.byteOffset, slab.byteOffset + slab.byteLength), byteOffset: prefix.length, length: raw.length };
} };
const fsStub = {
  accessSync: () => false, readTextSync: () => '', listFileSync: () => [],
  copyFileSync: () => {}, renameSync: () => {}, unlinkSync: () => {}, mkdirSync: () => {},
  statSync: () => ({ size: 0, isFile: () => true, isDirectory: () => false }),
  openSync: () => ({ fd: 0 }), closeSync: () => {},
  // 写入桩报告「全部字节已写」，否则短写循环会判定写不动并抛错
  writeSync: (fd, data) => (typeof data === 'string' ? Buffer.byteLength(data, 'utf8') : (data && data.byteLength) || 0),
  OpenMode: { READ_WRITE: 1, CREATE: 2, TRUNC: 4, READ_ONLY: 8, WRITE_ONLY: 16, APPEND: 32 },
};
const sub = common('Subscriptions', fsStub, {
  '@kit.ArkTS': { util: utilStub, buffer: slabBuffer },
  './AsyncControl': require('./tailscale-test-support.cjs').loadAsyncControl(fsStub),
  '@kit.NetworkKit': { http: { createHttp: () => ({ request: async () => ({ responseCode: 200, result: '', header: {} }), destroy: () => {} }), RequestMethod: { GET: 1, PUT: 2 } } },
});
const warp = common('Warp', fsStub, {
  './KernelConfig': { ensureClashSecret: () => 'test-secret' },
  './ConfigFiles': { isValidConfigFileName: () => true },
});

let checks = 0;
function ok(cond, msg) { assert.ok(cond, msg); checks++; }

// 1) parseNodeLinks：畸形链接不得抛异常，且返回数组
const garbage = [
  '', '   ', 'not a link', 'vless://', 'vless://uuid', 'vless://uuid@', 'vless://uuid@:443',
  'vless://uuid@host:999999', 'vless://uuid@host:70000', 'vless://uuid@host:443#%E0%A4%A',
  'trojan://', 'trojan://@host:443', 'trojan://pass@host:0', 'ss://', 'ss://@@@',
  'vless://11111111-1111-1111-1111-111111111111@1.2.3.4:443?type=ws&path=/ws?ed=2048&security=tls&sni=a.com#n',
  'vless://11111111111111111111111111111111@[2606:4700::1]:443?security=reality&pbk=abc&sid=01#v6',
  'trojan://p%40ss@host.example.com:443?sni=x&allowInsecure=TRUE&type=grpc&servicename=g#t',
  'ss://YWVzLTI1Ni1nY206cGFzcw==@1.2.3.4:8388#ss1',
  'ss://YWVzLTI1Ni1nY206cGFzcw@1.2.3.4:8388#ss-nopad',
  '{"outbounds":[null,1,"x",{"type":"vless","tag":"n","server":"1.2.3.4","server_port":443},{"type":"selector","tag":"s","outbounds":["n"]}]}',
  '{"outbounds":"not-array"}', '{"outbounds":null}', '[]', 'null',
];
for (const g of garbage) {
  let r;
  try { r = sub.parseNodeLinks(g); } catch (e) { assert.fail('parseNodeLinks threw on ' + JSON.stringify(g) + ': ' + e.message); }
  ok(Array.isArray(r), 'parseNodeLinks must return array for ' + JSON.stringify(g));
  for (const node of r) {
    ok(node && typeof node === 'object', 'node must be object');
    if (node.server !== undefined) ok(!/[\s/?#@\\[\]]/.test(String(node.server)), 'server must be clean: ' + node.server);
    if (node.server_port !== undefined) ok(Number(node.server_port) > 0 && Number(node.server_port) <= 65535, 'port valid: ' + node.server_port);
  }
}

// 2) normalizeInterval
const iv = [['24h','24h'],['24H','24h'],['','24h'],['abc','24h'],['1.5h','24h'],['0h','1h'],['999999999999h',(24*365)+'h'],['  12h  ','12h'],['-3h','24h']];
for (const [inp, exp] of iv) ok(sub.normalizeInterval(inp) === exp, 'normalizeInterval(' + JSON.stringify(inp) + ') => ' + sub.normalizeInterval(inp) + ' expected ' + exp);

// 3) sanitizeTag：不得含路径分隔符 / '..'
const tags = ['', ' ', '..', '.', 'a/b\\c', 'x:y*z?"<>|', '\n\r\t', '很长的标签'.repeat(30), '../../etc/passwd'];
for (const t of tags) {
  const s = sub.sanitizeTag(t);
  ok(s.length > 0, 'tag non-empty');
  ok(s.indexOf('/') < 0 && s.indexOf('\\') < 0 && s.indexOf('..') < 0, 'tag safe: ' + JSON.stringify(s));
}

// 4) parseSubscriptionUserinfo
ok(sub.parseSubscriptionUserinfo('') === null, 'empty userinfo null');
const u = sub.parseSubscriptionUserinfo('upload=10; download=20; total=100; expire=1700000000');
ok(u && u.upload === 10 && u.download === 20 && u.total === 100 && u.expire === 1700000000, 'userinfo parse');
ok(sub.parseSubscriptionUserinfo('upload=abc; download=-5') === null, 'invalid userinfo null');

// 4b) r19：base64 解码必须只取 Buffer 视图范围（共享内存池下 byteOffset 非 0）
{
  const ssLine = 'ss://' + Buffer.from('aes-256-gcm:pw').toString('base64') + '@a.example.com:8388#slab';
  const ssNodes = sub.parseNodeLinks(ssLine);
  ok(ssNodes.length === 1 && ssNodes[0].method === 'aes-256-gcm' && ssNodes[0].password === 'pw',
    'SIP002 userinfo must survive slab byteOffset (got ' + JSON.stringify(ssNodes[0] || null) + ')');
  // 真实订阅是「整份列表文本 → 整体 base64」；不能把各自带 = 填充的单行 base64 直接拼起来（解码到第一个填充就停）。
  const list = Buffer.from([ssLine, 'trojan://p@b.example.com:443#t2'].join('\n'), 'utf8').toString('base64');
  const listNodes = sub.parseNodeLinks(list);
  ok(listNodes.length === 2 && listNodes[0].tag === 'slab' && listNodes[1].tag === 't2',
    'base64 node list keeps first and last line intact (got ' + listNodes.map(n => n.tag).join(',') + ')');
  // r19：未知传输不再伪装成裸 TCP；已支持传输正确映射
  ok(sub.parseNodeLinks('vless://11111111-1111-1111-1111-111111111111@a.example.com:443?security=tls&type=kcp#u').length === 0, 'kcp transport must be skipped');
  const hu = sub.parseNodeLinks('vless://11111111-1111-1111-1111-111111111111@a.example.com:443?security=tls&type=httpupgrade&host=h.example.com&path=%2Fup#hu')[0];
  ok(hu && hu.transport && hu.transport.type === 'httpupgrade' && hu.transport.host === 'h.example.com' && hu.transport.path === '/up', 'httpupgrade mapped');
  const h2 = sub.parseNodeLinks('trojan://pw@a.example.com:443?type=http&host=h.example.com&path=%2Fh2#h2')[0];
  ok(h2 && h2.transport && h2.transport.type === 'http' && Array.isArray(h2.transport.host) && h2.transport.host[0] === 'h.example.com', 'http transport mapped');
  // r19：空 sni= 不应短路 host 回退
  const sv = sub.parseNodeLinks('vless://11111111-1111-1111-1111-111111111111@a.example.com:443?security=tls&sni=&host=cdn.example.com#e')[0];
  ok(sv && sv.tls && sv.tls.server_name === 'cdn.example.com', 'empty sni falls back to host');
  // r19：normalizeInterval 极大位数钳到一年，而不是退化成 1h
  ok(sub.normalizeInterval('9'.repeat(310) + 'h') === (24 * 365) + 'h', 'huge interval clamped to one year');
}

// 5) splitEndpoint（WARP）
const se = [['[::1]:443', '::1', 443], ['2606:4700::1', '2606:4700::1', 2408], ['162.159.198.2:443', '162.159.198.2', 443], ['h:70000', 'h:70000', 2408]];
for (const [inp, host, port] of se) {
  let p; try { p = warp.splitEndpoint(inp); } catch (e) { assert.fail('splitEndpoint threw: ' + e.message); }
  ok(p.host === host && p.port === port, 'splitEndpoint(' + inp + ') => ' + JSON.stringify(p));
}

// 6) TailscaleFiles.safeName 需要单独加载（依赖 ./TailscaleClient）
const tailFiles = common('TailscaleFiles', fsStub, {
  './TailscaleClient': { TailscaleClient: class {}, TailscaleRequest: class {} },
  '@kit.AbilityKit': { common: {}, Want: class {}, wantConstant: { Flags: { FLAG_AUTH_READ_URI_PERMISSION: 1 } } },
  '@kit.BasicServicesKit': { BusinessError: class extends Error {} },
  '@kit.ArkTS': { util: utilStub },
});
const names = ['..', '.', '', 'a/b', 'a\\b', 'x\u0000y', '很长的名字'.repeat(40) + '.txt', 'nor/../mal.txt'];
for (const n of names) {
  let s; try { s = tailFiles.TailscaleFiles.safeName(n); } catch (e) { assert.fail('safeName threw on ' + JSON.stringify(n) + ': ' + e.message); }
  ok(s.length > 0 && s !== '.' && s !== '..', 'safeName safe: ' + JSON.stringify(s));
  ok(s.indexOf('/') < 0 && s.indexOf('\\') < 0, 'safeName no separators: ' + JSON.stringify(s));
  ok(Buffer.byteLength(s, 'utf8') <= 255, 'safeName <=255 bytes: ' + Buffer.byteLength(s, 'utf8'));
}

console.log('PASS: adversarial parser fuzz — ' + checks + ' assertions');
