'use strict';
// 第二十轮回归（结构断言）：
//   F20-3：onBackPress 必须覆盖 build() 里的全部叠层，且关闭顺序严格与叠放顺序互逆。
//   r20 前漏了 OvpnDialog 这一层：.ovpn 导入对话框打开时按返回键不会关它，
//   而是继续命中后面的分支（切页/退出应用），弹层留在屏幕上但页面已被切走。
//   F20-4：runQuality 必须用 try/finally 复位 qualityRunning，异常时按钮不能永久卡在「测试中…」。
//   （F20-1 / F20-2 的行为级断言在 audit-subscriptions.cjs 里。）
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');

const idx = fs.readFileSync(path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets/pages/Index.ets'), 'utf8');
let checks = 0;
function ok(cond, msg) { assert.ok(cond, msg); checks++; }

const lines = idx.split('\n');
const backStart = lines.findIndex(l => /^  onBackPress\(\)/.test(l));
const buildStart = lines.findIndex((l, i) => i > backStart && /^  build\(\) \{/.test(l));
ok(backStart > 0 && buildStart > backStart, 'found onBackPress and build');
const buildEndRel = lines.slice(buildStart).findIndex(l => /^\s+\.onAppear\(/.test(l));
ok(buildEndRel > 0, 'found end of build() overlay chain');
const back = lines.slice(backStart, buildStart).join('\n');
const build = lines.slice(buildStart, buildStart + buildEndRel).join('\n');

const rx = /if \(this\.(show[A-Za-z]+|pendingDelete|logDetail|fileView|subPage)\b/g;
const buildFlags = [...build.matchAll(rx)].map(m => m[1]);
const backFlags = [...back.matchAll(rx)].map(m => m[1]);
ok(buildFlags.length >= 25, 'overlay chain parsed (' + buildFlags.length + ')');
ok(buildFlags.includes('showOvpnDialog'), 'build() renders OvpnDialog');
ok(backFlags.includes('showOvpnDialog'), 'onBackPress handles OvpnDialog (r20 fix)');
ok(JSON.stringify([...backFlags].reverse()) === JSON.stringify(buildFlags),
  'onBackPress closes overlays in exact reverse order of build()');
ok(/if \(this\.showOvpnDialog\) \{\s*\n\s*this\.showOvpnDialog = false;\s*\n\s*return true;/.test(back),
  'OvpnDialog branch closes dialog and consumes back press');

// F20-4：runQuality 必须 try/finally
const rqStart = idx.indexOf('private async runQuality(): Promise<void> {');
ok(rqStart > 0, 'runQuality exists');
const rq = idx.slice(rqStart, idx.indexOf('private async measureDownload', rqStart));
ok(rq.length > 100, 'runQuality body captured');
ok(/try \{/.test(rq) && /finally \{/.test(rq), 'runQuality wraps body in try/finally');
ok(/finally \{[\s\S]*?this\.qualityRunning = false;[\s\S]*?\}/.test(rq), 'qualityRunning reset in finally');
ok((rq.match(/this\.qualityRunning = false;/g) || []).length === 1, 'qualityRunning reset has a single guarded site');

console.log('PASS: round20 structural regression — ' + checks + ' assertions');