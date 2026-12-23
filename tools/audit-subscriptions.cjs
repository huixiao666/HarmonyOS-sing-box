'use strict';
const fs = require('node:fs');
const os = require('node:os');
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

function withDir(name, raw, fn) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'singbox-subs-'));
  if (raw !== undefined) { fs.writeFileSync(path.join(dir, 'subscriptions.json'), raw); }
  try { return fn(dir); } finally { fs.rmSync(dir, { recursive: true, force: true }); }
}

check('ledger(坏条目隔离并修复)', () => withDir('null-item', JSON.stringify({ items: [null, 7, {
  name: 'A', tag: 'A', config: 'a.json', mode: 'nodes', usedTotal: 'Infinity', usedUpload: '-3'
}, {
  name: 'B', tag: 'B', config: 'b.json', mode: 'nodes', usageAt: '12'
}] }), dir => {
  const rows = mod.loadSubscriptions(dir);
  const saved = JSON.parse(fs.readFileSync(path.join(dir, 'subscriptions.json'), 'utf8'));
  return {
    names: rows.map(r => r.name),
    total: rows[0].usedTotal, upload: rows[0].usedUpload, usageAt: rows[1].usageAt,
    saved: saved.items.length, corrupt: fs.existsSync(path.join(dir, 'subscriptions.json.corrupt'))
  };
}), { names: ['A', 'B'], total: 0, upload: 0, usageAt: 12, saved: 2, corrupt: false });

check('ledger(顶层数组留档)', () => withDir('array-root', '[]', dir => {
  const rows = mod.loadSubscriptions(dir);
  return {
    rows: rows.length,
    corrupt: fs.existsSync(path.join(dir, 'subscriptions.json.corrupt')),
    original: fs.existsSync(path.join(dir, 'subscriptions.json'))
  };
}), { rows: 0, corrupt: true, original: false });

check('ledger(items 非数组留档)', () => withDir('bad-items', '{"items":{}}', dir => {
  const rows = mod.loadSubscriptions(dir);
  return { rows: rows.length, corrupt: fs.existsSync(path.join(dir, 'subscriptions.json.corrupt')) };
}), { rows: 0, corrupt: true });

check('ledger(正常账本不重写)', () => withDir('valid', '{\n  "items": [{"name":"A","tag":"A","config":"a.json","mode":"nodes"}]\n}\n', dir => {
  const before = fs.readFileSync(path.join(dir, 'subscriptions.json'), 'utf8');
  const rows = mod.loadSubscriptions(dir);
  const after = fs.readFileSync(path.join(dir, 'subscriptions.json'), 'utf8');
  return { names: rows.map(r => r.name), unchanged: before === after,
    corrupt: fs.existsSync(path.join(dir, 'subscriptions.json.corrupt')) };
}), { names: ['A'], unchanged: true, corrupt: false });

check('ledger(空订阅列表合法)', () => withDir('empty', '{"items":[]}', dir => {
  const rows = mod.loadSubscriptions(dir);
  return { rows: rows.length, corrupt: fs.existsSync(path.join(dir, 'subscriptions.json.corrupt')) };
}), { rows: 0, corrupt: false });

check('usage(小写字段)', () => mod.parseSubscriptionUsage(JSON.stringify({ proxies: { tag: {
  subscriptionInfo: { upload: 1, download: 2, total: '1024', expire: 1700 }
} } }), 'tag'), { upload: 1, download: 2, total: 1024, expire: 1700 });

check('usage(providers 首字母大写兜底)', () => mod.parseSubscriptionUsage(JSON.stringify({ providers: {
  tag: { subscriptionInfo: { Upload: '3', Download: '4', Total: 5, Expire: 6 } }
} }), 'tag'), { upload: 3, download: 4, total: 5, expire: 6 });

check('usage(非数字与负数归零)', () => mod.parseSubscriptionUsage(JSON.stringify({ proxies: { tag: {
  subscriptionInfo: { Upload: 'NaN', Download: 'Infinity', Total: -2, Expire: null }
} } }), 'tag'), { upload: 0, download: 0, total: 0, expire: 0 });

check('usage(坏根结构)', () => ['null', '[]', '123', '{"proxies":[]}'].map(raw =>
  mod.parseSubscriptionUsage(raw, 'tag')), [null, null, null, null]);

check('usage(坏 proxies 回退到 providers)', () => mod.parseSubscriptionUsage(JSON.stringify({
  proxies: 'bad', providers: { tag: { subscriptionInfo: { upload: 7 } } }
}), 'tag'), { upload: 7, download: 0, total: 0, expire: 0 });

check('userinfo(正常多字段)', () => mod.parseSubscriptionUserinfo('upload=10; Download=20; total=30; expire=40'),
  { upload: 10, download: 20, total: 30, expire: 40 });

check('userinfo(空值与非有限数忽略)', () => mod.parseSubscriptionUserinfo(
  'upload=bad; download=; total=-5; expire=Infinity'), null);

check('userinfo(部分字段有效)', () => mod.parseSubscriptionUserinfo('upload=1; total=abc'),
  { upload: 1, download: 0, total: 0, expire: 0 });

check('formatBytes(非有限与负数)', () => [mod.formatBytes(NaN), mod.formatBytes(Infinity),
  mod.formatBytes(-1), mod.formatBytes(0)], ['—', '—', '—', '—']);

check('formatBytes(正常单位)', () => [mod.formatBytes(512), mod.formatBytes(1024 * 1024)],
  ['512 B', '1.00 MB']);

check('template(坏 JSON 给可读错误)', () => mod.buildSubscriptionConfig('not json', '', {}),
  { threw: '订阅配置模板不是合法 JSON：Unexpected token \'o\', "not json" is not valid JSON' });

check('template(顶层非对象给可读错误)', () => mod.buildStaticSubscriptionConfig('[]', []),
  { threw: '订阅配置模板顶层必须是 JSON 对象' });

check('static(正常回归：删 providers、去重节点、保留 DIRECT)', () => {
  const template = JSON.stringify({
    outbounds: [
      { type: 'selector', tag: '📦 sing-box', outbounds: ['DIRECT', 'HK'] },
      { type: 'selector', tag: '🚀 自动-测速', outbounds: ['HK', 'SG'] },
      { type: 'direct', tag: 'DIRECT' },
      { type: 'vless', tag: 'old-node' }
    ],
    providers: [{ tag: 'p' }],
    route: { final: '📦 sing-box' }
  });
  const nodes = [
    { type: 'vless', tag: 'HK', server: 'a.example.com' },
    { type: 'vless', tag: 'HK', server: 'b.example.com' },
    { type: 'vless', tag: 'DIRECT', server: 'c.example.com' }
  ];
  const out = JSON.parse(mod.buildStaticSubscriptionConfig(template, nodes));
  const auto = out.outbounds.find(o => o.tag === '🚀 自动-测速');
  const main = out.outbounds.find(o => o.tag === '📦 sing-box');
  return {
    hasProviders: Object.prototype.hasOwnProperty.call(out, 'providers'),
    final: out.route.final,
    autoMembers: auto.outbounds,
    mainMembers: main.outbounds,
    types: out.outbounds.map(o => o.type),
    oldNodeDropped: !out.outbounds.some(o => o.tag === 'old-node')
  };
}, {
  hasProviders: false, final: '📦 sing-box',
  autoMembers: ['HK', 'HK #2', 'DIRECT #2'], mainMembers: ['🚀 自动-测速', 'DIRECT'],
  types: ['selector', 'selector', 'direct', 'vless', 'vless', 'vless'], oldNodeDropped: true
});

function providerSummary(out) {
  const cfg = JSON.parse(out);
  return {
    provider: cfg.providers.map(p => ({ type: p.type, tag: p.tag, path: p.path })),
    outbounds: cfg.outbounds.map(o => ({ type: o.type, tag: o.tag, outbounds: o.outbounds, providers: o.providers })),
    ruleOutbounds: cfg.route.rules.map(r => r.outbound),
    final: cfg.route.final
  };
}

check('dynamic(默认模板无示例节点：主选择器接管 provider)', () => {
  const template = JSON.stringify({
    outbounds: [
      { type: 'selector', tag: '📦 sing-box', outbounds: ['🚀 自动-测速', 'DIRECT'] },
      { type: 'selector', tag: '🧭 分流', outbounds: ['📦 sing-box', 'DIRECT'] },
      { type: 'direct', tag: 'DIRECT' }
    ],
    route: { final: '📦 sing-box', rules: [{ outbound: '📦 sing-box' }] }
  });
  const item = { name: 'Sub', tag: 'subA', config: 'subA.json', url: 'https://example.com/sub', interval: '24h' };
  return providerSummary(mod.buildSubscriptionConfig(template, '/data', item));
}, {
  provider: [{ type: 'local', tag: 'subA', path: '/data/providers/subA.nodes.json' }],
  outbounds: [
    { type: 'selector', tag: '📦 sing-box', outbounds: [], providers: ['subA'] },
    { type: 'selector', tag: '🧭 分流', outbounds: ['📦 sing-box', 'DIRECT'], providers: undefined },
    { type: 'direct', tag: 'DIRECT', outbounds: undefined, providers: undefined }
  ],
  ruleOutbounds: ['📦 sing-box'], final: '📦 sing-box'
});

check('dynamic(含样例节点与自动测速组)', () => {
  const template = JSON.stringify({
    outbounds: [
      { type: 'selector', tag: '📦 sing-box', outbounds: ['🚀 自动-测速', 'DIRECT'] },
      { type: 'urltest', tag: '🚀 自动-测速', outbounds: ['old-node'] },
      { type: 'direct', tag: 'DIRECT' },
      { type: 'vless', tag: 'old-node', server: 'example.com', server_port: 443 }
    ],
    route: { final: '📦 sing-box', rules: [{ outbound: 'old-node' }] }
  });
  const item = { name: 'Sub', tag: 'subA', config: 'subA.json', url: 'https://example.com/sub', interval: '24h' };
  return providerSummary(mod.buildSubscriptionConfig(template, '/data', item));
}, {
  provider: [{ type: 'local', tag: 'subA', path: '/data/providers/subA.nodes.json' }],
  outbounds: [
    { type: 'selector', tag: 'PROXY', outbounds: [], providers: ['subA'] },
    { type: 'selector', tag: '📦 sing-box', outbounds: ['🚀 自动-测速', 'DIRECT'], providers: undefined },
    { type: 'urltest', tag: '🚀 自动-测速', outbounds: [], providers: ['subA'] },
    { type: 'direct', tag: 'DIRECT', outbounds: undefined, providers: undefined }
  ],
  ruleOutbounds: ['PROXY'], final: '📦 sing-box'
});

// ---------- r20：官方内核静态展开接线 / 动态兜底重名 回归 ----------
const DEFAULT_TEMPLATE = fs.readFileSync(path.join(R, '../resources/rawfile/config.json'), 'utf8');

check('static(默认模板：悬空自动组接进主选择器，引用完整)', () => {
  const nodes = [
    { type: 'vless', tag: 'HK', server: 'a.example.com', server_port: 443 },
    { type: 'vless', tag: 'SG', server: 'b.example.com', server_port: 443 }
  ];
  const out = JSON.parse(mod.buildStaticSubscriptionConfig(DEFAULT_TEMPLATE, nodes));
  const main = out.outbounds.find(o => o.tag === '📦 sing-box');
  const auto = out.outbounds.find(o => o.tag === '🟢 自动-测速');
  const tags = new Set(out.outbounds.map(o => o.tag));
  const missing = [];
  for (const o of out.outbounds) {
    if (o.type === 'selector' || o.type === 'urltest') {
      for (const m of (o.outbounds || [])) if (!tags.has(m)) missing.push(o.tag + ' -> ' + m);
      if (o.default && !(o.outbounds || []).includes(o.default)) missing.push(o.tag + ' default -> ' + o.default);
    }
  }
  for (const r of out.route.rules) if (r.outbound && !tags.has(r.outbound)) missing.push('rule -> ' + r.outbound);
  if (out.route.final && !tags.has(out.route.final)) missing.push('final -> ' + out.route.final);
  return {
    mainOutbounds: main.outbounds, mainDefault: main.default, autoMembers: auto.outbounds,
    autoType: auto.type, missing, invalidDefault: mod.firstInvalidGroupDefault(JSON.stringify(out))
  };
}, {
  mainOutbounds: ['🟢 自动-测速', 'DIRECT'], mainDefault: '🟢 自动-测速', autoMembers: ['HK', 'SG'],
  autoType: 'urltest', missing: [], invalidDefault: ''
});

check('static(模板自带自动组但无组引用：主选择器补接线并修 default)', () => {
  const tpl = JSON.stringify({
    outbounds: [
      { type: 'selector', tag: '📦 sing-box', outbounds: ['DIRECT'], default: 'DIRECT' },
      { type: 'urltest', tag: '🚀 自动-测速', outbounds: ['old-node'] },
      { type: 'direct', tag: 'DIRECT' },
      { type: 'vless', tag: 'old-node' }
    ],
    route: { final: '📦 sing-box' }
  });
  const out = JSON.parse(mod.buildStaticSubscriptionConfig(tpl, [
    { type: 'vless', tag: 'HK', server: 'a.example.com', server_port: 443 }
  ]));
  const main = out.outbounds.find(o => o.tag === '📦 sing-box');
  return { mainOutbounds: main.outbounds, mainDefault: main.default };
}, { mainOutbounds: ['🚀 自动-测速', 'DIRECT'], mainDefault: '🚀 自动-测速' });

check('static(路由/DNS 引用被丢弃的旧节点：重映射到自动组)', () => {
  const tpl = JSON.stringify({
    outbounds: [
      { type: 'selector', tag: '📦 sing-box', outbounds: ['DIRECT', 'old-node'], default: 'old-node' },
      { type: 'urltest', tag: '🚀 自动-测速', outbounds: ['old-node'] },
      { type: 'direct', tag: 'DIRECT' },
      { type: 'vless', tag: 'old-node' }
    ],
    route: { final: 'old-node', rules: [{ outbound: 'old-node' }, { outbound: 'DIRECT' }] },
    dns: { servers: [{ tag: 'dns-a', detour: 'old-node' }] }
  });
  const out = JSON.parse(mod.buildStaticSubscriptionConfig(tpl, [
    { type: 'vless', tag: 'HK', server: 'a.example.com', server_port: 443 }
  ]));
  const main = out.outbounds.find(o => o.tag === '📦 sing-box');
  return { final: out.route.final, rules: out.route.rules.map(r => r.outbound), detour: out.dns.servers[0].detour,
    mainDefault: main.default, invalidDefault: mod.firstInvalidGroupDefault(JSON.stringify(out)) };
}, { final: '🚀 自动-测速', rules: ['🚀 自动-测速', 'DIRECT'], detour: '🚀 自动-测速',
  mainDefault: '🚀 自动-测速', invalidDefault: '' });

check('dynamic(模板已有 PROXY 分组：兜底主选择器避开重名)', () => {
  const template = JSON.stringify({
    outbounds: [
      { type: 'selector', tag: '📦 sing-box', outbounds: ['🚀 自动-测速', 'PROXY'] },
      { type: 'selector', tag: 'PROXY', outbounds: ['old-node', 'DIRECT'] },
      { type: 'urltest', tag: '🚀 自动-测速', outbounds: ['old-node'] },
      { type: 'direct', tag: 'DIRECT' },
      { type: 'vless', tag: 'old-node', server: 'example.com', server_port: 443 }
    ],
    route: { final: '📦 sing-box', rules: [{ outbound: 'old-node' }] }
  });
  const item = { name: 'Sub', tag: 'subA', config: 'subA.json', url: 'https://example.com/sub', interval: '24h' };
  const cfg = JSON.parse(mod.buildSubscriptionConfig(template, '/data', item));
  const tagList = cfg.outbounds.map(o => o.tag);
  const created = cfg.outbounds[0];
  return {
    createdTag: created.tag, createdProviders: created.providers,
    duplicates: tagList.filter((t, i) => tagList.indexOf(t) !== i),
    ruleOutbound: cfg.route.rules[0].outbound,
    templateProxy: cfg.outbounds.find(o => o.tag === 'PROXY').outbounds
  };
}, { createdTag: 'PROXY 2', createdProviders: ['subA'], duplicates: [], ruleOutbound: 'PROXY 2', templateProxy: ['DIRECT'] });

process.exitCode = failed > 0 ? 1 : 0;
