'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { compiled } = require('./tailscale-test-support.cjs');

const R = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');
const fileIo = {
  OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
  accessSync: p => fs.existsSync(p),
  readTextSync: p => fs.readFileSync(p, 'utf8'),
  openSync: p => ({ fd: fs.openSync(p, 'w') }),
  closeSync: f => fs.closeSync(f.fd),
  writeSync: (fd, data) => require('./tailscale-test-support.cjs').nodeWrite(fd, data),
  renameSync: fs.renameSync,
  unlinkSync: fs.unlinkSync,
  mkdirSync: fs.mkdirSync
};
const mod = compiled(fs.readFileSync(path.join(R, 'common/Subscriptions.ets'), 'utf8'), {
  require: name => {
    if (name === '@kit.NetworkKit') { return { http: {} }; }
    if (name === '@kit.CoreFileKit') { return { fileIo }; }
    if (name === '@kit.ArkTS') {
      return {
        util: { TextDecoder: { create: () => ({ decodeToString: bytes => Buffer.from(bytes).toString('utf8') }) } },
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

let failed = 0;
function check(label, fn, expected) {
  let got;
  try { got = fn(); } catch (e) { got = { threw: e.message }; }
  const ok = JSON.stringify(got) === JSON.stringify(expected);
  if (!ok) { failed++; }
  console.log((ok ? 'OK   ' : 'FAIL ') + label + ' => ' + JSON.stringify(got));
  if (!ok) { console.log('     expected => ' + JSON.stringify(expected)); }
}

function nodeSummary(nodes) {
  return nodes.map(n => ({ type: n.type, tag: n.tag, server: n.server, port: n.server_port, uuid: n.uuid }));
}

const VALID_UUID = '11111111-2222-4333-8444-555555555555';

check('json(缺 type 的坏节点应跳过)', () => mod.parseNodeLinks(JSON.stringify({ outbounds: [
  { tag: 'bad' }, { type: 7, tag: 'num' }, { type: '   ', tag: 'blank' },
  { type: 'vless', tag: 'good', server: 'n.example.com', server_port: 443 }
] })).map(n => n.tag), ['good']);

check('json(空白 tag 应跳过)', () => mod.parseNodeLinks(JSON.stringify({ outbounds: [
  { type: 'vless', tag: '   ', server: 'a.example.com' },
  { type: 'vless', tag: ' ok ', server: 'b.example.com' }
] })).map(n => n.tag), ['ok']);

check('vless(合法 UUID 保留)', () => nodeSummary(mod.parseNodeLinks(
  'vless://' + VALID_UUID + '@a.example.com:8443#A')), [{ type: 'vless', tag: 'A', server: 'a.example.com', port: 8443, uuid: VALID_UUID }]);

check('vless(32 位无连字符 UUID 保留)', () => {
  const compact = VALID_UUID.replace(/-/g, '');
  const got = mod.parseNodeLinks('vless://' + compact + '@a.example.com:443#A');
  return got.length === 1 ? got[0].uuid : got.length;
}, VALID_UUID.replace(/-/g, ''));

check('vless(非 UUID 垃圾值应跳过)', () => mod.parseNodeLinks([
  'vless://not-a-uuid@a.example.com:443#A',
  'vless://abc@b.example.com:443#B'
].join('\n')).length, 0);

check('host(未闭合 IPv6 方括号应跳过)', () => mod.parseNodeLinks(
  'vless://' + VALID_UUID + '@[::1#bad').length, 0);

check('host(IPv6 后方括号垃圾应跳过)', () => mod.parseNodeLinks(
  'vless://' + VALID_UUID + '@[::1]junk#bad').length, 0);

check('host(合法 IPv6 带端口保留)', () => nodeSummary(mod.parseNodeLinks(
  'vless://' + VALID_UUID + '@[::1]:8443#v6')), [{ type: 'vless', tag: 'v6', server: '::1', port: 8443, uuid: VALID_UUID }]);

check('host(合法 IPv6 无端口用默认 443)', () => nodeSummary(mod.parseNodeLinks(
  'vless://' + VALID_UUID + '@[::1]#v6')), [{ type: 'vless', tag: 'v6', server: '::1', port: 443, uuid: VALID_UUID }]);

check('port(数字后带垃圾字符不应被部分解析)', () => nodeSummary(mod.parseNodeLinks(
  'vless://' + VALID_UUID + '@a.example.com:8443abc#P')), [{ type: 'vless', tag: 'P', server: 'a.example.com', port: 443, uuid: VALID_UUID }]);

check('server(主机含路径分隔符应跳过)', () => mod.parseNodeLinks(
  'vless://' + VALID_UUID + '@a.example.com/path:443#bad').length, 0);

check('static(节点缺 tag 不崩溃并回退默认名)', () => {
  const template = JSON.stringify({ outbounds: [
    { type: 'selector', tag: '📦 sing-box', outbounds: ['DIRECT'] },
    { type: 'direct', tag: 'DIRECT' }
  ] });
  const out = JSON.parse(mod.buildStaticSubscriptionConfig(template, [
    { type: 'vless', server: 'a.example.com', server_port: 443 },
    { type: 'vless', tag: null, server: 'b.example.com', server_port: 443 }
  ]));
  return out.outbounds.filter(o => o.type === 'vless').map(o => o.tag);
}, ['节点1', '节点2']);

process.exitCode = failed > 0 ? 1 : 0;
