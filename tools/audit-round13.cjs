'use strict';
// 第十三轮探针：复现并验证 provider 默认出站修复、旧配置迁移、引用完整性和订阅清理边界。
const fs = require('node:fs'), os = require('node:os'), path = require('node:path');
const { common, fileIo } = require('./tailscale-test-support.cjs');
const R = path.resolve(__dirname, '../harmony/Demo/entry/src/main');
const read = rel => fs.readFileSync(path.join(R, rel), 'utf8');
let failed = 0;
function check(label, fn, expected) {
  let got;
  try { got = fn(); } catch (e) { got = { threw: e.message }; }
  const ok = JSON.stringify(got) === JSON.stringify(expected);
  if (!ok) failed++;
  console.log((ok ? 'OK   ' : 'FAIL ') + label + ' => ' + JSON.stringify(got));
  if (!ok) console.log('     expected => ' + JSON.stringify(expected));
}
function temp(p) { return fs.mkdtempSync(path.join(os.tmpdir(), p)); }
const io = fileIo();
const sub = common('Subscriptions', io);
const template = read('resources/rawfile/config.json');
const item = { name: '测试订阅', url: 'https://example.invalid/sub', tag: 'sub_probe', config: 'sub_probe.json', interval: '24h' };
function isGroup(o) { return o && (o.type === 'selector' || o.type === 'urltest'); }
function groupByTag(cfg, tag) { return cfg.outbounds.find(o => o.tag === tag); }
function graph(cfg) {
  const tags = new Set(cfg.outbounds.map(o => o.tag));
  const missing = [];
  for (const o of cfg.outbounds) {
    if (!isGroup(o)) continue;
    for (const m of (o.outbounds || [])) if (!tags.has(m)) missing.push('group ' + o.tag + ' -> ' + m);
  }
  const route = cfg.route || {};
  if (route.final && !tags.has(route.final)) missing.push('route.final -> ' + route.final);
  for (let i = 0; i < (route.rules || []).length; i++) {
    const r = route.rules[i];
    if (r.outbound && !tags.has(r.outbound)) missing.push('route.rules[' + i + '].outbound -> ' + r.outbound);
  }
  for (const s of ((cfg.dns || {}).servers || [])) {
    if (s.detour && !tags.has(s.detour)) missing.push('dns.detour -> ' + s.detour);
  }
  for (const c of (cfg.http_clients || [])) {
    if (c.detour && !tags.has(c.detour)) missing.push('http_clients.detour -> ' + c.detour);
  }
  return { missing, final: route.final };
}
function builtDefault(dir) {
  const content = 'proxies: []';
  const text = sub.renderSubscriptionConfig(template, dir, item, content, false);
  return { text, cfg: JSON.parse(text) };
}
let dir = temp('r13-default-');
try {
  check('默认模板生成：主选择器不再保留非法 default，provider 指向本地文件', () => {
    const { cfg } = builtDefault(dir);
    const main = groupByTag(cfg, '📦 sing-box');
    const prov = cfg.providers && cfg.providers[0];
    return {
      mainType: main.type,
      hasDefault: Object.prototype.hasOwnProperty.call(main, 'default'),
      outbounds: main.outbounds,
      providers: main.providers,
      providerType: prov.type,
      providerTag: prov.tag,
      providerPathOk: prov.path === sub.providerFilePath(dir, item),
      peerDefault: groupByTag(cfg, '🚦 FINAL').default,
      directGroupDefault: groupByTag(cfg, '🇨🇳 国内流量').default,
      appleDefault: groupByTag(cfg, '🍎 Apple').default
    };
  }, {
    mainType: 'selector', hasDefault: false, outbounds: [], providers: ['sub_probe'],
    providerType: 'local', providerTag: 'sub_probe', providerPathOk: true,
    peerDefault: '📦 sing-box', directGroupDefault: 'DIRECT', appleDefault: 'DIRECT'
  });
  check('默认模板生成：所有组 default 合法且路由/DNS/HTTP 引用闭合', () => {
    const { cfg, text } = builtDefault(dir);
    const g = graph(cfg);
    return { validator: sub.firstInvalidGroupDefault(text), missing: g.missing, routeRefs: (cfg.route.rules || []).map(r => r.outbound).filter(Boolean).slice(0, 2), final: g.final };
  }, { validator: '', missing: [], routeRefs: ['DIRECT', 'DIRECT'], final: '🚦 FINAL' });
  check('旧的坏主组 default=DIRECT 被校验器准确识别', () => {
    const { cfg } = builtDefault(dir);
    groupByTag(cfg, '📦 sing-box').default = 'DIRECT';
    const problem = sub.firstInvalidGroupDefault(JSON.stringify(cfg));
    return { bad: problem.length > 0, direct: problem.includes('默认出站「DIRECT」'), group: problem.includes('📦 sing-box') };
  }, { bad: true, direct: true, group: true });
  check('旧坏配置迁移流程：缺省重建后合法且再次生成稳定', () => {
    const { cfg } = builtDefault(dir);
    groupByTag(cfg, '📦 sing-box').default = 'DIRECT';
    const badText = JSON.stringify(cfg, null, 2);
    const before = sub.firstInvalidGroupDefault(badText);
    const fixed = sub.renderSubscriptionConfig(template, dir, item, 'proxies: []', false);
    const again = sub.renderSubscriptionConfig(template, dir, item, 'proxies: []', false);
    return { beforeBad: before.length > 0, after: sub.firstInvalidGroupDefault(fixed), stable: fixed === again, defaultRemoved: !(Object.prototype.hasOwnProperty.call(JSON.parse(fixed).outbounds.find(o => o.tag === '📦 sing-box'), 'default')) };
  }, { beforeBad: true, after: '', stable: true, defaultRemoved: true });
  check('完整配置模式不套模板并保留原始内容', () => {
    const { text } = builtDefault(dir);
    const fullItem = { name: item.name, url: item.url, tag: item.tag, config: item.config, interval: item.interval, mode: 'full' };
    const out = sub.renderSubscriptionConfig(template, dir, fullItem, text, false);
    return { same: out === text, hasProviders: out.includes('"providers"') };
  }, { same: true, hasProviders: true });
  const legacyDefault = builtDefault(dir).cfg;
  groupByTag(legacyDefault, '📦 sing-box').default = 'DIRECT';
  const legacyItem = { ...item, mode: 'full' };
  check('完整模式原始坏内容不会被节点模式生成器替换', () => {
    const bad = JSON.stringify(legacyDefault, null, 2);
    const out = sub.renderSubscriptionConfig(template, dir, legacyItem, bad, false);
    return { unchanged: out === bad, badStillPresent: sub.firstInvalidGroupDefault(out).length > 0 };
  }, { unchanged: true, badStillPresent: true });
} finally { fs.rmSync(dir, { recursive: true, force: true }); }

check('autoTag 分支：urltest/兜底 PROXY 挂 provider，节点引用重映射且全部默认合法', () => {
  const autoTemplate = JSON.stringify({
    outbounds: [
      { type: 'direct', tag: 'DIRECT' },
      { type: 'socks', tag: 'nodeA', server: 'nodea.example.com', server_port: 1080 },
      { type: 'urltest', tag: 'AUTO', outbounds: ['nodeA'], interval: '3m', tolerance: 50 },
      { type: 'selector', tag: 'MAIN', outbounds: ['AUTO', 'nodeA', 'DIRECT'], default: 'nodeA' }
    ],
    route: { final: 'MAIN', rules: [{ inbound: ['mixed-in'], outbound: 'nodeA' }] },
    dns: { servers: [{ type: 'udp', tag: 'dns', server: '1.1.1.1', detour: 'nodeA' }] }
  });
  const t = temp('r13-auto-');
  try {
    const text = sub.buildSubscriptionConfig(autoTemplate, t, item);
    const cfg = JSON.parse(text);
    const auto = groupByTag(cfg, 'AUTO');
    const proxy = groupByTag(cfg, 'PROXY');
    const main = groupByTag(cfg, 'MAIN');
    return {
      valid: sub.firstInvalidGroupDefault(text), missing: graph(cfg).missing,
      autoHasDefault: Object.prototype.hasOwnProperty.call(auto, 'default'),
      autoProviders: auto.providers, proxyProviders: proxy.providers,
      mainHasDefault: Object.prototype.hasOwnProperty.call(main, 'default'),
      mainOutbounds: main.outbounds, rule: cfg.route.rules[0].outbound, dns: cfg.dns.servers[0].detour,
      nodeRemoved: !groupByTag(cfg, 'nodeA')
    };
  } finally { fs.rmSync(t, { recursive: true, force: true }); }
}, {
  valid: '', missing: [], autoHasDefault: false, autoProviders: ['sub_probe'], proxyProviders: ['sub_probe'],
  mainHasDefault: false, mainOutbounds: ['AUTO', 'DIRECT'], rule: 'PROXY', dns: 'PROXY', nodeRemoved: true
});

check('无任何叶子组：创建带 provider 的 PROXY，旧节点引用指回 PROXY', () => {
  const tpl = JSON.stringify({
    outbounds: [{ type: 'direct', tag: 'DIRECT' }, { type: 'socks', tag: 'n1', server: 'n1.example.com', server_port: 1080 }],
    route: { final: 'n1', rules: [{ outbound: 'n1' }] },
    dns: { servers: [{ type: 'udp', tag: 'dns', server: '1.1.1.1', detour: 'n1' }] }
  });
  const t = temp('r13-proxy-');
  try {
    const text = sub.buildSubscriptionConfig(tpl, t, item);
    const cfg = JSON.parse(text);
    const p = groupByTag(cfg, 'PROXY');
    return { valid: sub.firstInvalidGroupDefault(text), missing: graph(cfg).missing, outbounds: p.outbounds, providers: p.providers, hasDefault: Object.prototype.hasOwnProperty.call(p, 'default'), final: cfg.route.final, rule: cfg.route.rules[0].outbound, dns: cfg.dns.servers[0].detour };
  } finally { fs.rmSync(t, { recursive: true, force: true }); }
}, { valid: '', missing: [], outbounds: [], providers: ['sub_probe'], hasDefault: false, final: 'PROXY', rule: 'PROXY', dns: 'PROXY' });

check('原模板带节点：主组改挂 provider 时清掉节点 default，DIRECT 组保留', () => {
  const tpl = JSON.stringify({
    outbounds: [
      { type: 'direct', tag: 'DIRECT' },
      { type: 'socks', tag: 'n1', server: 'n1.example.com', server_port: 1080 },
      { type: 'selector', tag: 'MAIN', outbounds: ['n1', 'DIRECT'], default: 'n1' },
      { type: 'selector', tag: 'LOCAL', outbounds: ['DIRECT'], default: 'DIRECT' }
    ],
    route: { final: 'MAIN' }
  });
  const t = temp('r13-main-');
  try {
    const text = sub.buildSubscriptionConfig(tpl, t, item);
    const cfg = JSON.parse(text);
    const main = groupByTag(cfg, 'MAIN');
    return { valid: sub.firstInvalidGroupDefault(text), missing: graph(cfg).missing, mainOutbounds: main.outbounds, providers: main.providers, hasDefault: Object.prototype.hasOwnProperty.call(main, 'default'), nodeRemoved: !groupByTag(cfg, 'n1'), localDefault: groupByTag(cfg, 'LOCAL').default };
  } finally { fs.rmSync(t, { recursive: true, force: true }); }
}, { valid: '', missing: [], mainOutbounds: [], providers: ['sub_probe'], hasDefault: false, nodeRemoved: true, localDefault: 'DIRECT' });

check('官方静态展开默认模板仍保留合法分组默认', () => {
  const nodes = [{ type: 'socks', tag: 'node1', server: 'node1.example.com', server_port: 1080 }];
  const text = sub.buildStaticSubscriptionConfig(template, nodes);
  const cfg = JSON.parse(text);
  return { valid: sub.firstInvalidGroupDefault(text), providersAbsent: !Array.isArray(cfg.providers) || cfg.providers.length === 0, nodePresent: !!groupByTag(cfg, 'node1') };
}, { valid: '', providersAbsent: true, nodePresent: true });

check('applyUsageSnapshot 写入并清空用量字段', () => {
  const row = { ...item };
  sub.applyUsageSnapshot(row, { upload: 1, download: 2, total: 3, expire: 4 }, 123);
  const filled = [row.usedUpload, row.usedDownload, row.usedTotal, row.usedExpire, row.usageAt];
  sub.applyUsageSnapshot(row, null, 999);
  const cleared = [row.usedUpload, row.usedDownload, row.usedTotal, row.usedExpire, row.usageAt];
  return { filled, cleared };
}, { filled: [1, 2, 3, 4, 123], cleared: [0, 0, 0, 0, 0] });

check('cleanupSubscriptionFiles 保留 kept 共享文件，删除 removed 专用文件并去重', () => {
  const t = temp('r13-clean-');
  try {
    fs.mkdirSync(path.join(t, 'providers'), { recursive: true });
    for (const n of ['a1.json', 'a2.json', 'c.json']) fs.writeFileSync(path.join(t, n), 'x');
    for (const n of ['a.nodes.json', 'shared.nodes.json']) fs.writeFileSync(path.join(t, 'providers', n), 'x');
    const removed = [
      { ...item, name: 'A1', tag: 'a', config: 'a1.json' }, { ...item, name: 'A2', tag: 'a', config: 'a2.json' },
      { ...item, name: 'Shared', tag: 'shared', config: 'c.json' }, { ...item, name: 'Missing', tag: 'missing', config: 'missing.json' }
    ];
    const kept = [{ ...item, name: 'Keep', tag: 'shared', config: 'c.json' }];
    const err = sub.cleanupSubscriptionFiles(t, removed, kept);
    return { err, root: fs.readdirSync(t).filter(n => n !== 'providers'), providers: fs.readdirSync(path.join(t, 'providers')) };
  } finally { fs.rmSync(t, { recursive: true, force: true }); }
}, { err: '', root: ['c.json'], providers: ['shared.nodes.json'] });

check('cleanupSubscriptionFiles 单个删除失败不中断后续，错误精确拼接', () => {
  const t = temp('r13-clean-fail-');
  try {
    fs.mkdirSync(path.join(t, 'providers'), { recursive: true });
    for (const n of ['a1.json', 'a2.json']) fs.writeFileSync(path.join(t, n), 'x');
    fs.writeFileSync(path.join(t, 'providers', 'a.nodes.json'), 'x');
    const broken = fileIo();
    const orig = broken.unlinkSync;
    broken.unlinkSync = p => {
      if (p.endsWith('a1.json')) throw new Error('config locked');
      if (p.endsWith('a.nodes.json')) throw new Error('provider locked');
      return orig(p);
    };
    const mod = common('Subscriptions', broken);
    const removed = [{ ...item, name: 'A1', tag: 'a', config: 'a1.json' }, { ...item, name: 'A2', tag: 'a', config: 'a2.json' }];
    const err = mod.cleanupSubscriptionFiles(t, removed, []);
    return {
      configPartOk: err.startsWith('config a1.json: config locked; '),
      providerPartOk: err.includes('provider locked') && err.indexOf('providers') > 0,
      errors: err.split('; ').length,
      root: fs.readdirSync(t).filter(n => n !== 'providers'), providers: fs.readdirSync(path.join(t, 'providers'))
    };
  } finally { fs.rmSync(t, { recursive: true, force: true }); }
}, { configPartOk: true, providerPartOk: true, errors: 2, root: ['a1.json'], providers: ['a.nodes.json'] });

const idx = read('ets/pages/Index.ets');
check('Index 启动前调用旧配置迁移，且早于 buildVpnConfigFromActive', () => {
  const s = idx.indexOf('private startVpn(');
  const call = idx.indexOf('this.repairLegacySubscriptionConfigs();', s);
  const build = idx.indexOf('buildVpnConfigFromActive(', s);
  const start = idx.indexOf('private repairLegacySubscriptionConfigs(');
  const end = idx.indexOf('private subConfigTemplate(', start);
  const body = idx.substring(start, end);
  return {
    order: call > s && build > call,
    validator: body.includes('firstInvalidGroupDefault('),
    regenerate: body.includes('renderSubscriptionConfig('),
    skipFullOrOfficial: /mode === 'full' \|\| this\.isOfficialKernel\(\)/.test(body),
    log: body.includes('repaired-default '),
    imported: /firstInvalidGroupDefault \} from '\.\.\/common\/Subscriptions'/.test(idx)
  };
}, { order: true, validator: true, regenerate: true, skipFullOrOfficial: true, log: true, imported: true });
check('Index doAddSubscription 的 cfgName 提升到 try 外，catch 可引用', () => {
  const s = idx.indexOf('private async doAddSubscription(');
  const end = idx.indexOf('private ', s + 10);
  const body = idx.substring(s, end > s ? end : s + 6000);
  return { declared: /let cfgName: string = '';\s+try \{/.test(body), assigned: /cfgName = tag \+ '\.json';/.test(body), noInnerConst: !/const cfgName: string = tag \+ '\.json'/.test(body) };
}, { declared: true, assigned: true, noInnerConst: true });
check('Index 确定性配置错误进入黑名单，误归类为可重试已修正', () => {
  const s = idx.indexOf('private isFatalConfigError(');
  const end = idx.indexOf('private handleVpnLost(', s);
  const body = idx.substring(s, end);
  return { lower: body.includes('msg.toLowerCase()'), defaultNotFound: body.includes('default outbound not found'), providerSyntax: body.includes('provider outbounds must be referenced') };
}, { lower: true, defaultNotFound: true, providerSyntax: true });
check('Index onAppear 清理轮询后重置 timerId，可重新建立 500ms 定时器', () => {
  const s = idx.indexOf('.onAppear(() => {');
  const end = idx.indexOf('})', idx.indexOf('this.resumeUiPolls();', s));
  const appear = idx.substring(s, end);
  const r = idx.indexOf('private resumeUiPolls(): void {');
  const resume = idx.substring(r, idx.indexOf('onPageShow(): void {', r));
  return {
    cleared: /if \(this\.timerId >= 0\) \{\s*clearInterval\(this\.timerId\);\s*this\.timerId = -1;\s*\}/.test(appear),
    restarted: appear.lastIndexOf('this.resumeUiPolls();') > appear.indexOf('this.timerId = -1;'),
    guarded: resume.includes('this.timerId >= 0'),
    interval: /setInterval\(\(\) => \{[\s\S]*?this\.tick\(\);[\s\S]*?\}, 500\);/.test(resume)
  };
}, { cleared: true, restarted: true, guarded: true, interval: true });
console.log(failed ? 'FAILED ' + failed : 'ALL OK');
process.exit(failed ? 1 : 0);
