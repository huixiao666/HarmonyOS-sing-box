'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { compiled } = require('./tailscale-test-support.cjs');

const R = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');
const mod = compiled(fs.readFileSync(path.join(R, 'common/OvpnImport.ets'), 'utf8'), {
  require: name => {
    if (name === '@kit.NetworkKit') { return { http: {}, connection: {} }; }
    throw new Error('Unexpected import ' + name);
  }
}, 'OvpnImport');

const OVPN = [
  'client',
  'proto udp',
  'remote vpn.example.com 1194',
  'cipher AES-256-GCM',
  'auth SHA256',
  '<ca>',
  '-----BEGIN CERTIFICATE-----',
  'EXAMPLE',
  '-----END CERTIFICATE-----',
  '</ca>'
].join('\n');

function baseTemplate(extra) {
  return Object.assign({
    outbounds: [
      { type: 'selector', tag: '📦 sing-box', outbounds: ['DIRECT'] },
      { type: 'direct', tag: 'DIRECT' }
    ],
    log: { level: 'warn', timestamp: true },
    route: { final: '📦 sing-box' }
  }, extra || {});
}

let failed = 0;
function check(label, fn, expected) {
  let got;
  try { got = fn(); } catch (e) { got = { threw: e.message }; }
  const ok = JSON.stringify(got) === JSON.stringify(expected);
  if (!ok) { failed++; }
  console.log((ok ? 'OK   ' : 'FAIL ') + label + ' => ' + JSON.stringify(got));
  if (!ok) { console.log('     expected => ' + JSON.stringify(expected)); }
}

function summary(templateText, ovpnText, username, password, ipMap) {
  const r = mod.convertOvpnToSingBoxConfig(ovpnText === undefined ? OVPN : ovpnText,
    username || '', password || '', ipMap || {}, templateText);
  const cfg = JSON.parse(r.config);
  const main = cfg.outbounds.find(o => o.tag === '📦 sing-box');
  return {
    endpointType: cfg.endpoints[0].type,
    endpointTag: cfg.endpoints[0].tag,
    server: r.summary.server,
    port: r.summary.port,
    network: r.summary.network,
    wired: main.outbounds,
    defaultOut: main.default,
    log: cfg.log,
    final: cfg.route.final
  };
}

check('ovpn(正常模板转换)', () => summary(JSON.stringify(baseTemplate())), {
  endpointType: 'openvpn-client', endpointTag: 'ovpn',
  server: 'vpn.example.com', port: 1194, network: 'udp',
  wired: ['ovpn'], defaultOut: 'ovpn',
  log: { level: 'info', timestamp: true }, final: '📦 sing-box'
});

check('ovpn(坏模板 JSON 可读错误)', () => summary('not json'),
  { threw: '配置模板不是合法 JSON：Unexpected token \'o\', "not json" is not valid JSON' });

check('ovpn(模板顶层数组可读错误)', () => summary('[]'),
  { threw: '配置模板顶层必须是 JSON 对象' });

check('ovpn(模板顶层字符串可读错误)', () => summary('"x"'),
  { threw: '配置模板顶层必须是 JSON 对象' });

check('ovpn(log 为字符串时仍写入 info)', () => summary(JSON.stringify(baseTemplate({ log: 'warn' }))),
  { endpointType: 'openvpn-client', endpointTag: 'ovpn',
    server: 'vpn.example.com', port: 1194, network: 'udp',
    wired: ['ovpn'], defaultOut: 'ovpn', log: { level: 'info' }, final: '📦 sing-box' });

check('ovpn(log 为数组时仍写入 info 对象)', () => summary(JSON.stringify(baseTemplate({ log: [] }))),
  { endpointType: 'openvpn-client', endpointTag: 'ovpn',
    server: 'vpn.example.com', port: 1194, network: 'udp',
    wired: ['ovpn'], defaultOut: 'ovpn', log: { level: 'info' }, final: '📦 sing-box' });

check('ovpn(log 为 null 时创建对象)', () => summary(JSON.stringify(baseTemplate({ log: null }))),
  { endpointType: 'openvpn-client', endpointTag: 'ovpn',
    server: 'vpn.example.com', port: 1194, network: 'udp',
    wired: ['ovpn'], defaultOut: 'ovpn', log: { level: 'info' }, final: '📦 sing-box' });

check('ovpn(outbounds 混入 null/标量仍能找到出口)', () => summary(JSON.stringify(baseTemplate({
  outbounds: [null, 7, { type: 'selector', tag: '📦 sing-box', outbounds: ['DIRECT'] }]
}))), {
  endpointType: 'openvpn-client', endpointTag: 'ovpn',
  server: 'vpn.example.com', port: 1194, network: 'udp',
  wired: ['ovpn'], defaultOut: 'ovpn', log: { level: 'info', timestamp: true }, final: '📦 sing-box'
});

check('ovpn(缺出口选择器时明确报错)', () => summary(JSON.stringify(baseTemplate({ outbounds: [] }))),
  { threw: '默认模板里没有「📦 sing-box」选择器，无法把 OpenVPN 接进出口' });

check('ovpn(outbounds 清洗后只保留对象)', () => {
  const r = mod.convertOvpnToSingBoxConfig(OVPN, '', '', {}, JSON.stringify(baseTemplate({
    outbounds: [null, 7, [], { type: 'selector', tag: '📦 sing-box', outbounds: ['DIRECT'] }]
  })));
  const out = JSON.parse(r.config).outbounds;
  return { length: out.length, tags: out.map(o => o.tag) };
}, { length: 1, tags: ['📦 sing-box'] });

check('ovpn(缺 remote 明确报错)', () => summary(JSON.stringify(baseTemplate()), 'client\nproto udp'),
  { threw: '没有找到 remote 服务器（不是有效的 .ovpn）' });

process.exitCode = failed > 0 ? 1 : 0;
