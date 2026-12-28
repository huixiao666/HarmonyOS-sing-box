'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { compiled } = require('./tailscale-test-support.cjs');

const R = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');
const mod = compiled(fs.readFileSync(path.join(R, 'common/ClashApi.ets'), 'utf8'), {
  require: name => {
    if (name === '@kit.NetworkKit') { return { http: {} }; }
    if (name === '@kit.ArkUI') { return { promptAction: { showToast: () => {} } }; }
    throw new Error('Unexpected import ' + name);
  }
}, 'ClashApi');

const cases = [
  ['{"delay":123}', 123],
  ['{"delay":"88"}', 88],
  ['{}', 0],
  ['{"delay":0}', 0],
  ['{"delay":-5}', 0],
  ['{"delay":"abc"}', 0],
  ['not json', 0],
  ['null', 0],
  ['[]', 0],
  ['"123"', 0]
];
let failed = 0;
for (const [raw, expected] of cases) {
  const got = mod.parseDelayResponse(raw);
  const ok = got === expected;
  if (!ok) { failed++; }
  console.log((ok ? 'OK   ' : 'FAIL ') + JSON.stringify(raw) + ' => ' + got + ' (expected ' + expected + ')');
}
console.log('parseDelayResponse: ' + (cases.length - failed) + '/' + cases.length + ' passed');

function check(label, fn, expected) {
  let got;
  try { got = fn(); } catch (e) { got = { threw: e.message }; }
  const ok = JSON.stringify(got) === JSON.stringify(expected);
  if (!ok) { failed++; }
  console.log((ok ? 'OK   ' : 'FAIL ') + label + ' => ' + JSON.stringify(got));
  if (!ok) { console.log('     expected => ' + JSON.stringify(expected)); }
}

check('parseProxies(顶层原始值)', () => {
  const s = mod.parseProxies('123');
  return { connected: s.connected, message: s.message, proxies: s.proxies.length };
}, { connected: false, message: 'proxies 解析失败', proxies: 0 });

check('parseProxies(proxies 为字符串)', () => {
  const s = mod.parseProxies(JSON.stringify({ proxies: 'oops' }));
  return { connected: s.connected, proxies: s.proxies.length };
}, { connected: true, proxies: 0 });

check('parseProxies(坏条目与坏字段)', () => {
  const s = mod.parseProxies(JSON.stringify({ proxies: {
    g: { type: null, now: null, all: [null, 'A', 3], history: [{ delay: 'bad' }] },
    n: { type: 'vless', history: [{ delay: '12' }] },
    neg: { type: 'vless', history: [{ delay: -5 }] },
    scalar: 'x',
    arr: [],
    nil: null
  } }));
  return {
    proxies: s.proxies.length,
    groups: s.groups.length,
    nodes: s.nodes.length,
    g: s.proxies.find(p => p.name === 'g'),
    nDelay: s.proxies.find(p => p.name === 'n').delay,
    negDelay: s.proxies.find(p => p.name === 'neg').delay
  };
}, {
  proxies: 3, groups: 1, nodes: 2,
  g: { name: 'g', type: '', now: '', all: ['A', '3'], delay: 0, udp: false, history: [] },
  nDelay: 12, negDelay: 0
});

check('parseProxies(udp 与测速历史)', () => {
  const s = mod.parseProxies(JSON.stringify({ proxies: {
    n: {
      type: 'Naive',
      udp: false,
      history: [
        { time: '2026-12-28T03:59:00.000Z', delay: 500 },
        { time: '2026-12-28T03:59:25.954Z', delay: 408 }
      ]
    }
  } }));
  const n = s.nodes.find(p => p.name === 'n');
  return { udp: n.udp, delay: n.delay, history: n.history };
}, {
  udp: false,
  delay: 408,
  history: [
    { time: '2026-12-28T03:59:00.000Z', delay: 500 },
    { time: '2026-12-28T03:59:25.954Z', delay: 408 }
  ]
});

process.exitCode = failed > 0 ? 1 : 0;
