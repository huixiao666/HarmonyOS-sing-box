'use strict';
// 验证：运行期状态文件是否会被 listConfigs 当成「用户配置」列出来。
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const ts = require(process.env.ARKTS_TYPESCRIPT);

const root = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');
const src = fs.readFileSync(path.join(root, 'common/ConfigFiles.ets'), 'utf8');
const code = ts.transpileModule(src, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } }).outputText;
const out = {};
vm.runInNewContext(code, { exports: out, require: () => ({ fileIo: {} }) }, { filename: 'cfg.cjs' });

const runtime = [
  'traffic.json', 'vpn-config.json', 'kernel-config.json', 'dashboard.json', 'subscriptions.json',
  'vpn-active.json', 'ui-settings.json', 'tailscale-terminal.json', 'kernel.json', 'vpn-state.json',
  'vpn-restarts.json', 'vpn-desired.json', 'log-level.json', 'proxies.json', 'recovery.json',
  'delay-req.json', 'delay-res.json', 'warp-masque-identity.json', 'providers.json',
  'action-req.json', 'action-res.json', 'clash-config.json',
  // 这三个是 Resilience.ets 写的预算文件，INTERNAL_JSON 里没有
  'restart-budget-ui.json', 'restart-budget-ext.json', 'restart-budget-watchdog.json',
  'watchdog.log', 'vpn-selfheal.log', 'ui-crash.log'
];
let leaked = 0;
for (const name of runtime) {
  const listed = out.isKernelConfigFile(name);
  if (listed) { leaked++; console.log('LEAK  ' + name + ' 会被当成用户配置列出'); }
}
console.log('\n泄漏数量: ' + leaked + ' / ' + runtime.length);
