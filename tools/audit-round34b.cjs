'use strict';
// 第 34 轮补充回归 F34-4：dataTransfer 长时任务「10 分钟未刷新通知进度被系统撤销」根因修复。
// 真机系统日志（1.1.20 第一版，15:50:32）：
//   resource_schedule_service/CONTINUOUS_TASK: CancelNotificationByBgTask: stop continuous task by user ...
//   CancelNotificationByBgTask: more than 10 min not update notification, notification remove.
//   SetReason detailedCancelReason: 12
// 即：系统因 10 分钟未更新通知进度撤销任务（detailedReason=12），但回调 reason 仍报 USER_CANCEL(1)；
// 旧代码只看 reason 就当成用户撤销并停掉续期定时器，界面进程随即冻结 → 后台判活停摆、只能切 App 恢复。
// 官方文档：DATA_TRANSFER 类型必须更新进度通知（实况窗 downloadTemplate，同一 notificationId），
// API 26.0.1+ 才有 updateDataTransferProgress；本机 7.0.0.111（API 26.0.0）实测该函数 undefined，
// 因此 F34-4a 走双路径：有原生接口优先用，没有/失败则 notificationManager.publish 实况窗进度通知。
// F34-4b cancel 回调读取 detailedReason 区分系统未更新撤销(12)与用户移除通知(3)。
// F34-4c 刷新周期 5 分钟 < 系统 10 分钟阈值。
// F34-4d 必须保存并使用 startBackgroundRunning/getAllContinuousTasks 返回的 notificationId。
const fs = require('node:fs');
const path = require('node:path');

const ROOT = path.resolve(__dirname, '..');
const R = path.join(ROOT, 'harmony/Demo/entry/src/main/ets');
const entryAbility = fs.readFileSync(path.join(R, 'entryability/EntryAbility.ets'), 'utf8');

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

// ---------------- F34-4a 通知进度刷新（原生 + 实况窗回退） ----------------
check('F34-4a 续期时刷新进度通知：API 26.0.1+ 走 updateDataTransferProgress，本机缺接口时回退实况窗 publish', () => {
  const refreshBody = methodBody(entryAbility, '  private refreshDataTransferProgress(): void {');
  const liveBody = methodBody(entryAbility, '  private refreshLiveViewNotification(): void {');
  const renewBody = methodBody(entryAbility, '  private async doRenewKeepAlive(): Promise<void> {');
  return {
    helpersExist: refreshBody.length > 0 && liveBody.length > 0,
    requiresTaskId: refreshBody.indexOf('const taskId: number = this.continuousTaskId;') >= 0 &&
      refreshBody.indexOf('if (taskId <= 0) {') >= 0,
    runtimeGuard: refreshBody.indexOf("if (typeof backgroundTaskManager.updateDataTransferProgress === 'function') {") >= 0,
    callsNative: refreshBody.indexOf('backgroundTaskManager.updateDataTransferProgress(this.context, {') >= 0 &&
      refreshBody.indexOf('continuousTaskId: taskId,') >= 0 &&
      refreshBody.indexOf("fileName: 'VPN 后台连接保活',") >= 0 &&
      refreshBody.indexOf('isMute: true') >= 0,
    logsNative: refreshBody.indexOf("'continuous task progress refreshed (id='") >= 0,
    nativeCatchFallsBack: refreshBody.indexOf('fallback live view') >= 0 &&
      refreshBody.indexOf('this.refreshLiveViewNotification();') >= 0,
    liveTemplate: liveBody.indexOf("name: 'downloadTemplate',") >= 0 &&
      liveBody.indexOf('progressValue: progress') >= 0 &&
      liveBody.indexOf('NOTIFICATION_CONTENT_SYSTEM_LIVE_VIEW') >= 0 &&
      liveBody.indexOf('typeCode: 8,') >= 0 &&
      liveBody.indexOf('notificationSlotType: notificationManager.SlotType.LIVE_VIEW,') >= 0 &&
      liveBody.indexOf('id: notifId,') >= 0,
    liveLogsBoth: liveBody.indexOf("'continuous task live view refreshed (notificationId='") >= 0 &&
      liveBody.indexOf("'continuous task live view refresh failed: code='") >= 0,
    renewCallsBeforeUpdate: renewBody.indexOf('this.refreshDataTransferProgress();') >= 0 &&
      renewBody.indexOf('this.refreshDataTransferProgress();') < renewBody.indexOf('await backgroundTaskManager.updateBackgroundRunning(this.context, BG_MODES);')
  };
}, {
  helpersExist: true, requiresTaskId: true, runtimeGuard: true, callsNative: true, logsNative: true,
  nativeCatchFallsBack: true, liveTemplate: true, liveLogsBoth: true, renewCallsBeforeUpdate: true
});

// ---------------- F34-4b detailedReason 区分系统/用户取消 ----------------
check('F34-4b cancel 回调按 detailedReason 区分系统未更新通知(12)与真正用户移除通知(3)，不再误判为用户撤销', () => {
  const cancelBody = methodBody(entryAbility, '  private registerCancelListener(): void {');
  return {
    readsDetailed: cancelBody.indexOf('info.detailedReason !== undefined') >= 0 &&
      cancelBody.indexOf('const detailedId: number') >= 0,
    comparesNotUpdate: cancelBody.indexOf('SYSTEM_CANCEL_DATA_TRANSFER_NOT_UPDATE') >= 0,
    systemNotUser: cancelBody.indexOf('!systemNotUpdate && info !== undefined') >= 0,
    comparesUserRemoval: cancelBody.indexOf('USER_CANCEL_REMOVE_NOTIFICATION') >= 0,
    legacyFallback: cancelBody.indexOf('detailedId < 0 &&') >= 0,
    logsDetailed: cancelBody.indexOf("' detailed=' + detailed") >= 0 &&
      cancelBody.indexOf("' systemNotUpdate=true'") >= 0,
    userCancelStillStops: cancelBody.indexOf('if (userCancel) {') >= 0 &&
      cancelBody.indexOf('this.userCancelledKeepAlive = true;') >= 0,
    systemCancelRetries: cancelBody.indexOf('if (!userCancel) {') >= 0 &&
      cancelBody.indexOf('this.maybeRetryKeepAlive();') >= 0
  };
}, {
  readsDetailed: true, comparesNotUpdate: true, systemNotUser: true, comparesUserRemoval: true,
  legacyFallback: true, logsDetailed: true, userCancelStillStops: true, systemCancelRetries: true
});

// ---------------- F34-4c 刷新周期与系统阈值 ----------------
check('F34-4c 刷新周期 5 分钟 < 系统 10 分钟阈值；常量与注释说明 10 分钟规则', () => {
  const m = entryAbility.match(/const KEEPALIVE_RENEW_MS: number = ([^;]+);/);
  const renewExpr = m ? m[1].trim() : '';
  const fiveMin = /5\s*\*\s*60\s*\s*\*\s*1000/.test(renewExpr) || /5\s*\*\s*60\s*\*\s*1000/.test(renewExpr);
  return {
    renewFiveMin: fiveMin,
    underTenMin: fiveMin,
    commentTenMin: entryAbility.indexOf('more than 10 min not update notification') >= 0 &&
      entryAbility.indexOf('updateDataTransferProgress') >= 0,
    liveViewDoc: entryAbility.indexOf('downloadTemplate') >= 0 && entryAbility.indexOf('typeCode: 8') >= 0
  };
}, { renewFiveMin: true, underTenMin: true, commentTenMin: true, liveViewDoc: true });

// ---------------- F34-4d notificationId 保存/沿用/复位 ----------------
check('F34-4d notificationId 全链路保存：start 返回、reconcile 读取、续期保留、stop/cancel 复位，进度 1..99 递增', () => {
  const startBody = methodBody(entryAbility, '  private async doStartKeepAlive(): Promise<void> {');
  const stopBody = methodBody(entryAbility, '  private async doStopKeepAlive(): Promise<void> {');
  const cancelBody = methodBody(entryAbility, '  private registerCancelListener(): void {');
  const liveBody = methodBody(entryAbility, '  private refreshLiveViewNotification(): void {');
  return {
    fields: entryAbility.indexOf('private continuousNotificationId: number = -1;') >= 0 &&
      entryAbility.indexOf('private dataTransferProgressTick: number = 0;') >= 0,
    storesFromStart: startBody.indexOf('this.continuousNotificationId = notif.notificationId;') >= 0,
    storesFromReconcile: startBody.indexOf('this.continuousNotificationId = first.notificationId;') >= 0,
    logsNotificationId: startBody.indexOf("' notificationId=' + this.continuousNotificationId") >= 0,
    stopResets: stopBody.indexOf('this.continuousNotificationId = -1;') >= 0,
    cancelResets: cancelBody.indexOf('this.continuousNotificationId = -1;') >= 0,
    progressCycles: liveBody.indexOf('this.dataTransferProgressTick >= 99 ? 1 : this.dataTransferProgressTick + 1') >= 0,
    missingIdSkips: liveBody.indexOf('if (notifId <= 0) {') >= 0 && liveBody.indexOf('no notification id') >= 0,
    importsNotificationKit: /import\s*\{\s*notificationManager\s*\}\s*from\s*'@kit\.NotificationKit';/.test(entryAbility)
  };
}, {
  fields: true, storesFromStart: true, storesFromReconcile: true, logsNotificationId: true,
  stopResets: true, cancelResets: true, progressCycles: true, missingIdSkips: true, importsNotificationKit: true
});

console.log('\nround34b audit: ' + passed + ' passed, ' + failed + ' failed');
if (failed > 0) {
  console.log('FAILED: ' + failures.join(' | '));
  process.exit(1);
}