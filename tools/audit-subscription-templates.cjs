'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { compiled } = require('./tailscale-test-support.cjs');

const R = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');
const fileIo = {
  OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
  accessSync: p => fs.existsSync(p), readTextSync: p => fs.readFileSync(p, 'utf8'),
  openSync: () => ({ fd: 1 }), closeSync: () => {}, writeSync: () => {},
  renameSync: () => {}, unlinkSync: () => {}, mkdirSync: () => {}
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

const item = { name: 'Sub', tag: 'subA', config: 'subA.json', url: 'https://example.com/sub', interval: '24h' };
const baseOutbounds = [
  { type: 'selector', tag: '📦 sing-box', outbounds: ['old-node', 'DIRECT'] },
  { type: 'direct', tag: 'DIRECT' },
  { type: 'vless', tag: 'old-node', server: 'example.com', server_port: 443 }
];
function dynamic(extra) {
  return mod.buildSubscriptionConfig(JSON.stringify(Object.assign({ outbounds: baseOutbounds }, extra)), '/data', item);
}

check('valid(route/dns/http_clients 旧节点引用均重映射)', () => {
  const c = JSON.parse(dynamic({
    route: { final: '📦 sing-box', rules: [{ outbound: 'old-node' }] },
    dns: { servers: [{ tag: 'dns-a', detour: 'old-node' }] },
    http_clients: [{ tag: 'http-a', detour: 'old-node' }]
  }));
  const main = c.outbounds.find(o => o.tag === '📦 sing-box');
  return { final: c.route.final, rule: c.route.rules[0].outbound, dns: c.dns.servers[0].detour,
    client: c.http_clients[0].detour, mainOutbounds: main.outbounds, mainProviders: main.providers };
}, { final: '📦 sing-box', rule: '📦 sing-box', dns: '📦 sing-box', client: '📦 sing-box',
  mainOutbounds: [], mainProviders: ['subA'] });

for (const raw of [null, 'oops', 7, []]) {
  check('bad(route 非对象: ' + JSON.stringify(raw) + ')', () => {
    dynamic({ route: raw });
  }, { threw: '订阅配置模板的 route 必须是 JSON 对象' });
}
check('bad(route.rules 非数组)', () => { dynamic({ route: { final: '📦 sing-box', rules: {} } }); },
  { threw: '订阅配置模板的 route.rules 必须是数组' });
check('bad(route.rules 成员非对象)', () => { dynamic({ route: { final: '📦 sing-box', rules: [null] } }); },
  { threw: '订阅配置模板的 route.rules[0] 必须是 JSON 对象' });

for (const raw of [null, 'oops', 7, []]) {
  check('bad(dns 非对象: ' + JSON.stringify(raw) + ')', () => {
    dynamic({ dns: raw });
  }, { threw: '订阅配置模板的 dns 必须是 JSON 对象' });
}
check('bad(dns.servers 非数组)', () => { dynamic({ dns: { servers: 'oops' } }); },
  { threw: '订阅配置模板的 dns.servers 必须是数组' });
check('bad(dns.servers 成员非对象)', () => { dynamic({ dns: { servers: [7] } }); },
  { threw: '订阅配置模板的 dns.servers[0] 必须是 JSON 对象' });

for (const raw of [null, 'oops', {}]) {
  check('bad(http_clients 非数组: ' + JSON.stringify(raw) + ')', () => {
    dynamic({ http_clients: raw });
  }, { threw: '订阅配置模板的 http_clients 必须是数组' });
}
check('bad(http_clients 成员非对象)', () => { dynamic({ http_clients: [null] }); },
  { threw: '订阅配置模板的 http_clients[0] 必须是 JSON 对象' });

for (const raw of [null, 'oops', {}]) {
  check('bad(outbounds 非数组: ' + JSON.stringify(raw) + ')', () => {
    dynamic({ outbounds: raw });
  }, { threw: '订阅配置模板的 outbounds 必须是数组' });
}

check('bad(route.final 非字符串)', () => { dynamic({ route: { final: 123, rules: [] } }); },
  { threw: '订阅配置模板的 route.final 必须是字符串' });
check('bad(route.rules[0].outbound 非字符串)', () => {
  dynamic({ route: { final: '📦 sing-box', rules: [{ outbound: 7 }] } });
}, { threw: '订阅配置模板的 route.rules[0].outbound 必须是字符串' });
check('bad(dns.servers[0].detour 非字符串)', () => {
  dynamic({ dns: { servers: [{ tag: 'dns-a', detour: 7 }] } });
}, { threw: '订阅配置模板的 dns.servers[0].detour 必须是字符串' });
check('bad(http_clients[0].detour 非字符串)', () => {
  dynamic({ http_clients: [{ tag: 'http-a', detour: false }] });
}, { threw: '订阅配置模板的 http_clients[0].detour 必须是字符串' });

check('bad(分组 providers 非数组)', () => {
  dynamic({
    outbounds: [
      { type: 'selector', tag: '📦 sing-box', outbounds: ['DIRECT'] },
      { type: 'selector', tag: '🧭 分流', outbounds: ['📦 sing-box'], providers: 'oops' },
      { type: 'direct', tag: 'DIRECT' }
    ],
    route: { final: '📦 sing-box' }
  });
}, { threw: '订阅配置里的分组「🧭 分流」providers 必须是数组' });

const node = [{ type: 'vless', tag: 'HK', server: 'example.com', server_port: 443 }];
check('static(outbounds 成员非对象)', () => mod.buildStaticSubscriptionConfig(
  JSON.stringify({ outbounds: [null], route: { final: 'DIRECT' } }), node),
  { threw: '订阅配置模板的 outbounds[0] 必须是 JSON 对象' });
check('static(outbounds 非数组)', () => mod.buildStaticSubscriptionConfig(
  JSON.stringify({ outbounds: 'oops', route: { final: 'DIRECT' } }), node),
  { threw: '订阅配置模板的 outbounds 必须是数组' });
check('static(组 outbounds 混入 null/标量)', () => {
  const c = JSON.parse(mod.buildStaticSubscriptionConfig(JSON.stringify({
    outbounds: [
      { type: 'selector', tag: '📦 sing-box', outbounds: [null, 'DIRECT', 5] },
      { type: 'direct', tag: 'DIRECT' }
    ],
    route: { final: '📦 sing-box' }
  }), node));
  return c.outbounds.find(o => o.tag === '📦 sing-box');
}, { type: 'selector', tag: '📦 sing-box', outbounds: ['🟢 自动-测速', 'DIRECT'], default: '🟢 自动-测速' });

check('complete(outbounds 成员非对象)', () => mod.completeSubscriptionConfig(
  JSON.stringify({ outbounds: [null] }), true), { threw: '完整配置的 outbounds[0] 必须是 JSON 对象' });
check('complete(endpoints 成员非对象)', () => mod.completeSubscriptionConfig(
  JSON.stringify({ endpoints: [7] }), true), { threw: '完整配置的 endpoints[0] 必须是 JSON 对象' });
check('complete(合法配置保留)', () => {
  const raw = JSON.stringify({ endpoints: [{ type: 'wireguard', tag: 'wg' }], outbounds: [{ type: 'direct', tag: 'DIRECT' }] });
  return JSON.parse(mod.completeSubscriptionConfig(raw, true));
}, { endpoints: [{ type: 'wireguard', tag: 'wg' }], outbounds: [{ type: 'direct', tag: 'DIRECT' }] });

console.log('failed=' + failed);
process.exitCode = failed > 0 ? 1 : 0;
