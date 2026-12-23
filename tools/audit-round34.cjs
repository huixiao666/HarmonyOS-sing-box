'use strict';
// 第 34 轮回归（风暴测试暴露的「UI 进程也被 LowMemoryKill → VPN 停摆、只能切 App 才恢复」深挖修复）：
// F34-1 WorkScheduler 链式任务 earliestStartTime 语义修复：
//       SDK 定义 earliestStartTime 是相对请求时刻的延迟毫秒数，旧实现传 Date.now()+intervalMs（绝对时间戳，
//       约 1.8e12 ms ≈ 57 年），真机 watchdog.log 只有 seeded/scheduled、从无 workId=4102 的 tick。
//       统一改为相对延迟；注册后调用 obtainAllWorks() 把系统侧登记的任务 ID 落盘，便于区分「没注册上」和「没调度」。
// F34-2 UI 冷却退避缩短：60s→120s→300s 改为 15s→30s→60s，避免 :vpn 被连续回收时 VPN 长时间停摆、
//      且 UI 进程在冷却到期前先被回收导致永久失联。
// F34-3 长时任务生命周期落盘：continuousTask 的 started/cancelled(reason)/renewed/failed/stopped/reconcile
//       同时写 watchdog.log，解决 hilog 短缓冲刷掉后无法判断 UI 为何失去保活的问题。
const fs = require('node:fs');
const path = require('node:path');

const ROOT = path.resolve(__dirname, '..');
const R = path.join(ROOT, 'harmony/Demo/entry/src/main/ets');
const watchdogExt = fs.readFileSync(path.join(R, 'watchdog/WatchdogExtension.ets'), 'utf8');
const watchdogWork = fs.readFileSync(path.join(R, 'common/WatchdogWork.ets'), 'utf8');
const entryAbility = fs.readFileSync(path.join(R, 'entryability/EntryAbility.ets'), 'utf8');
const index = fs.readFileSync(path.join(R, 'pages/Index.ets'), 'utf8');
const appJson = fs.readFileSync(path.join(ROOT, 'harmony/Demo/AppScope/app.json5'), 'utf8');
const profile = fs.readFileSync(path.join(ROOT, 'harmony/Demo/build-profile.json5'), 'utf8');
const signedBak = fs.readFileSync(path.join(ROOT, 'harmony/Demo/build-profile.signed.bak.json5'), 'utf8');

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

// ---------------- 版本号 ----------------
check('V34-1 版本号提升到 1.1.20 / 1000030（三处同步）', () => ({
  appCode: /versionCode:\s*1000030\b/.test(appJson),
  appName: /versionName:\s*"1\.1\.20"/.test(appJson),
  profileCode: /versionCode:\s*1000030\b/.test(profile),
  profileName: /versionName:\s*'1\.1\.20'/.test(profile),
  signedCode: /versionCode:\s*1000030\b/.test(signedBak),
  signedName: /versionName:\s*'1\.1\.20'/.test(signedBak)
}), { appCode: true, appName: true, profileCode: true, profileName: true, signedCode: true, signedName: true });

// ---------------- F34-1 链式看门狗调度修复 ----------------
check('F34-1a earliestStartTime 改为相对延迟：注册播种与 scheduleNext 都不再传 Date.now()+interval', () => {
  const registerBody = methodBody(watchdogWork, 'export function registerWatchdog(dir: string, bundleName: string): boolean {');
  const scheduleBody = methodBody(watchdogExt, '  private scheduleNext(dir: string, category: HealCategory): void {');
  const chainInfoBody = methodBody(watchdogWork, 'export function buildChainWorkInfo(dir: string, bundleName: string, earliestStartTime: number): workScheduler.WorkInfo {');
  return {
    seedRelative: registerBody.indexOf('buildChainWorkInfo(dir, bundleName, WATCHDOG_CHAIN_SEED_MS)') >= 0,
    seedNoAbsolute: registerBody.indexOf('Date.now() + WATCHDOG_CHAIN_SEED_MS') < 0,
    scheduleRelative: scheduleBody.indexOf('buildChainWorkInfo(dir, bundle, intervalMs)') >= 0,
    scheduleNoAbsolute: scheduleBody.indexOf('Date.now() + intervalMs') < 0,
    chainInfoField: /earliestStartTime:\s*earliestStartTime/.test(chainInfoBody),
    docExplainsRelative: watchdogWork.indexOf('相对请求时刻的延迟毫秒数') >= 0
  };
}, {
  seedRelative: true, seedNoAbsolute: true, scheduleRelative: true, scheduleNoAbsolute: true,
  chainInfoField: true, docExplainsRelative: true
});

check('F34-1b 看门狗任务登记可见性：registerWatchdog 调 obtainAllWorks 并把系统侧 workId 落盘', () => {
  const registerBody = methodBody(watchdogWork, 'export function registerWatchdog(dir: string, bundleName: string): boolean {');
  return {
    callsObtain: registerBody.indexOf('workScheduler.obtainAllWorks()') >= 0,
    logsIds: registerBody.indexOf("'watchdog works in system: ['") >= 0,
    logsFailure: registerBody.indexOf("'watchdog obtainAllWorks failed: '") >= 0,
    hasCatch: registerBody.indexOf('watchdog obtainAllWorks exception') >= 0
  };
}, { callsObtain: true, logsIds: true, logsFailure: true, hasCatch: true });

// ---------------- F34-2 UI 冷却退避缩短 ----------------
check('F34-2 冷却退避缩短为 15s→30s→60s（handleVpnLost 与 restoreVpnState 两处一致，旧 120s/300s 不再出现）', () => {
  const lostBody = methodBody(index, '  private handleVpnLost(): void {');
  const restoreBody = methodBody(index, '  private restoreVpnState(): void {');
  const expect = 'this.vpnCooldownStep === 1 ? 15000 : (this.vpnCooldownStep === 2 ? 30000 : 60000)';
  return {
    lostShort: lostBody.indexOf(expect) >= 0,
    restoreShort: restoreBody.indexOf(expect) >= 0,
    lostNoOld: lostBody.indexOf('120000') < 0 && lostBody.indexOf('300000') < 0,
    restoreNoOld: restoreBody.indexOf('120000') < 0 && restoreBody.indexOf('300000') < 0,
    stillCapsStep: lostBody.indexOf('this.vpnCooldownStep < 3 ? this.vpnCooldownStep + 1 : 3') >= 0,
    probeBypassKept: lostBody.indexOf('if (!probeRetry && (this.vpnRestartCount >= 3 || !this.vpnRestartAllowed())) {') >= 0 &&
      restoreBody.indexOf('if (!probeRetry && !this.vpnRestartAllowed()) {') >= 0
  };
}, {
  lostShort: true, restoreShort: true, lostNoOld: true, restoreNoOld: true,
  stillCapsStep: true, probeBypassKept: true
});

// ---------------- F34-3 长时任务生命周期落盘 ----------------
check('F34-3 长时任务生命周期写 watchdog.log：helper + cancel/start/renew/stop/reconcile 全链路留痕', () => {
  const cancelBody = methodBody(entryAbility, '  private registerCancelListener(): void {');
  const startBody = methodBody(entryAbility, '  private async doStartKeepAlive(): Promise<void> {');
  const renewBody = methodBody(entryAbility, '  private async doRenewKeepAlive(): Promise<void> {');
  const stopBody = methodBody(entryAbility, '  private async doStopKeepAlive(): Promise<void> {');
  return {
    helperExists: entryAbility.indexOf('private logKeepAlive(text: string): void {') >= 0 &&
      entryAbility.indexOf("watchdogLog(this.context.filesDir, '[ui] ' + text);") >= 0,
    cancelLogged: cancelBody.indexOf("'continuous task cancelled reason='") >= 0,
    startedLogged: startBody.indexOf("'continuous task started (dataTransfer) id='") >= 0,
    startFailLogged: startBody.indexOf("'continuous task start failed: '") >= 0,
    renewLogged: renewBody.indexOf("'continuous task renewed in place (id='") >= 0,
    renewFailLogged: renewBody.indexOf("'continuous task renew failed, fallback to restart: '") >= 0,
    stopLogged: stopBody.indexOf("'continuous task stopped id='") >= 0,
    reconcileLogged: startBody.indexOf("'continuous task reconcile: existing id='") >= 0
  };
}, {
  helperExists: true, cancelLogged: true, startedLogged: true, startFailLogged: true,
  renewLogged: true, renewFailLogged: true, stopLogged: true, reconcileLogged: true
});

console.log('\nround34 audit: ' + passed + ' passed, ' + failed + ' failed');
if (failed > 0) {
  console.log('FAILED: ' + failures.join(' | '));
  process.exit(1);
}