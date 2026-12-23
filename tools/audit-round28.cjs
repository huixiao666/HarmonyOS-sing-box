'use strict';
// 第 28 轮回归（真机巡检 + 源码审计）：
// F28-1 内存不足报告页移除不实承诺、文案如实说明仅保存偏好；
// F28-2 电源报告页移除不实承诺、文案如实说明仅保存偏好；
// F28-3 应用页通知/更新设置如实标注仅保存偏好，禁用未接入的实时网速通知开关；
// F28-4 核心页“禁用弃用警告”如实标注仅保存偏好；
// F28-5 崩溃报告页文案与实际 FaultLogger 查询能力一致；
// F28-6 toggle 未知 key 不再落入 powerReport；F28-7 SubPage 显式 power 分支；
// F28-8 删除不可达且误导的旧 Service 浮层死代码。
const fs = require('node:fs');
const path = require('node:path');

const ROOT = path.resolve(__dirname, '..');
const R = path.join(ROOT, 'harmony/Demo/entry/src/main/ets');
const idx = fs.readFileSync(path.join(R, 'pages/Index.ets'), 'utf8');
const appJson = fs.readFileSync(path.join(ROOT, 'harmony/Demo/AppScope/app.json5'), 'utf8');
const profile = fs.readFileSync(path.join(ROOT, 'harmony/Demo/build-profile.json5'), 'utf8');
const signedBak = fs.readFileSync(path.join(ROOT, 'harmony/Demo/build-profile.signed.bak.json5'), 'utf8');

let passed = 0;
let failed = 0;
const failures = [];
function check(label, fn, expected) {
  let got;
  try { got = fn(); } catch (e) { got = { threw: e.message }; }
  const ok = JSON.stringify(got) === JSON.stringify(expected);
  if (ok) passed++; else { failed++; failures.push(label); }
  console.log((ok ? 'OK   ' : 'FAIL ') + label + ' => ' + JSON.stringify(got));
  if (!ok) console.log('     expected => ' + JSON.stringify(expected));
}
function methodBody(src, signature) {
  const start = src.indexOf(signature);
  if (start < 0) return '';
  let i = src.indexOf('{', start);
  if (i < 0) return '';
  let depth = 0;
  for (let j = i; j < src.length; j++) {
    const c = src[j];
    if (c === '{') depth++;
    else if (c === '}') {
      depth--;
      if (depth === 0) return src.slice(start, j + 1);
    }
  }
  return src.slice(start);
}

// ---------------- 版本号 ----------------
check('V28-1 版本号提升到 1.1.12 / 1000022（三处同步）', () => ({
  appCode: /versionCode:\s*1000022\b/.test(appJson),
  appName: /versionName:\s*"1\.1\.12"/.test(appJson),
  profileCode: /versionCode:\s*1000022\b/.test(profile),
  profileName: /versionName:\s*'1\.1\.12'/.test(profile),
  signedCode: /versionCode:\s*1000022\b/.test(signedBak),
  signedName: /versionName:\s*'1\.1\.12'/.test(signedBak)
}), { appCode: true, appName: true, profileCode: true, profileName: true, signedCode: true, signedName: true });

// ---------------- F28-1/2 报告页文案与实现一致 ----------------
const memReport = methodBody(idx, '  MemReportPage() {');
const powerReport = methodBody(idx, '  PowerReportPage() {');
check('F28-1 内存不足报告页不再承诺手动收集/超限报告，明确标注仅保存偏好', () => ({
  noFalsePromise: memReport.indexOf('手动触发') < 0 && memReport.indexOf('您将会收到报告') < 0,
  honestReport: memReport.indexOf("Text('暂未接入')") >= 0 && memReport.indexOf("Text('空')") < 0,
  honestPref: memReport.indexOf('仅保存偏好：当前版本未向内核下发内存限制参数。') >= 0,
  boundaryNote: memReport.indexOf('不会限制内核内存，也不会生成报告') >= 0
}), { noFalsePromise: true, honestReport: true, honestPref: true, boundaryNote: true });
check('F28-2 电源报告页不再承诺每次运行保存报告，明确标注仅保存偏好', () => ({
  noFalsePromise: powerReport.indexOf('每次运行服务都会保存一份报告') < 0,
  honestReport: powerReport.indexOf("Text('暂未接入')") >= 0 && powerReport.indexOf("Text('空')") < 0,
  honestToggle: powerReport.indexOf('仅保存偏好：当前版本不会在服务运行时生成电源报告') >= 0,
  boundaryNote: powerReport.indexOf('尚未接入电源报告采集') >= 0
}), { noFalsePromise: true, honestReport: true, honestToggle: true, boundaryNote: true });

// ---------------- F28-3 应用页通知/更新设置 ----------------
const appPage = methodBody(idx, '  AppPage() {');
const tokenDialog = methodBody(idx, '  TokenDialog() {');
const handleAction = methodBody(idx, 'private handleAction(action: string): void');
check('F28-3 应用页通知配置如实说明作用范围，未接入的实时网速通知改为禁用说明', () => ({
  tailscaleLabel: appPage.indexOf("this.SubToggle('启用 Tailscale 通知'") >= 0,
  tailscaleDesc: appPage.indexOf('关闭后会撤回已发布的 Tailscale 通知') >= 0,
  speedDisabled: appPage.indexOf("this.SubToggleOff('在通知中显示实时网速'") >= 0 &&
    appPage.indexOf("this.SubToggle('在通知中显示实时网速'") < 0,
  speedReason: appPage.indexOf('HarmonyOS 通知栏不支持自定义实时网速，当前版本未接入') >= 0
}), { tailscaleLabel: true, tailscaleDesc: true, speedDisabled: true, speedReason: true });
check('F28-3 更新设置/Token 对话框/检查更新如实标注未接入在线更新', () => ({
  autocheckPref: appPage.indexOf("this.SubToggle('自动检查更新', '仅保存偏好：当前版本未接入在线更新检查', 'autocheck')") >= 0,
  updateNote: appPage.indexOf('更新来源 / 通道 / Token / 自动检查更新仅保存偏好') >= 0,
  tokenHonest: tokenDialog.indexOf('用于提高 GitHub API 速率限制') < 0 &&
    tokenDialog.indexOf('Token 不会发送到网络') >= 0,
  updateToastHonest: handleAction.indexOf('当前版本未接入在线更新，请安装新版本安装包') >= 0 &&
    handleAction.indexOf('请通过应用市场更新') < 0
}), { autocheckPref: true, updateNote: true, tokenHonest: true, updateToastHonest: true });

// ---------------- F28-4 核心页 Beta 开关 ----------------
const corePage = methodBody(idx, '  CorePage() {');
check('F28-4 核心页禁用弃用警告如实标注仅保存偏好', () => ({
  warnPref: corePage.indexOf("this.SubToggle('禁用弃用警告', '仅保存偏好：当前内核未提供关闭弃用警告的开关', 'warn')") >= 0
}), { warnPref: true });

// ---------------- F28-5 崩溃报告页文案 ----------------
const crashReport = methodBody(idx, '  CrashReportPage() {');
check('F28-5 崩溃报告页文案与 FaultLogger 查询能力一致', () => ({
  noFalsePromise: crashReport.indexOf('您将会收到报告') < 0,
  accurate: crashReport.indexOf('FaultLogger 最近 20 条 JS / C++ 崩溃记录') >= 0
}), { noFalsePromise: true, accurate: true });

// ---------------- F28-6 toggle 未知 key 防御 ----------------
const toggleValueBody = methodBody(idx, 'private toggleValue(key: string): boolean');
const setToggleBody = methodBody(idx, 'private setToggle(key: string, v: boolean): void');
check('F28-6 toggle 未知 key 返回 false/直接忽略，不再兜底改写 powerReport', () => ({
  toggleExplicitPower: toggleValueBody.indexOf("if (key === 'power')") >= 0 &&
    toggleValueBody.indexOf('return this.powerReport;') >= 0,
  toggleDefaultFalse: toggleValueBody.indexOf('return false;') >= 0,
  setUnknownGuard: /} else if \(key === 'power'\) \{\s*this\.powerReport = v;\s*\} else \{\s*return;\s*\}/.test(setToggleBody),
  noSilentFallback: !/\} else \{\s*this\.powerReport = v;/.test(setToggleBody)
}), {
  toggleExplicitPower: true, toggleDefaultFalse: true, setUnknownGuard: true, noSilentFallback: true
});

// ---------------- F28-7 SubPage 显式 power 分支 ----------------
const subPage = methodBody(idx, '  SubPage() {');
check('F28-7 SubPage 为 power 提供显式分支，未知 subPage 不再误显示电源报告页', () => ({
  explicitPower: subPage.indexOf("} else if (this.subPage === 'power') {") >= 0 &&
    subPage.indexOf('this.PowerReportPage()') >= 0,
  noCatchAllPower: subPage.indexOf('} else {\n        this.PowerReportPage()') < 0
}), { explicitPower: true, noCatchAllPower: true });

// ---------------- F28-8 清理不可达 Service 浮层 ----------------
check('F28-8 删除不可达且误导的旧 Service 浮层与 showService 状态', () => ({
  noShowService: idx.indexOf('showService') < 0,
  noServiceBuilder: idx.indexOf('  Service() {') < 0,
  noSwitchKey6: idx.indexOf('this.SwitchDot(6)') < 0,
  noFalseProxyClaim: idx.indexOf('启动服务时会自动开启系统代理') < 0
}), { noShowService: true, noServiceBuilder: true, noSwitchKey6: true, noFalseProxyClaim: true });

console.log('\nround28 audit: ' + passed + ' passed, ' + failed + ' failed');
if (failed > 0) {
  console.log('FAILED: ' + failures.join(' | '));
  process.exit(1);
}