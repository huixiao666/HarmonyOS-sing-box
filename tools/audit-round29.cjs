'use strict';
// 第 29 轮回归（真机巡检 + 源码审计）：
// F29-1 Taildrop 分享最多保留 100 项（修正 off-by-one，100 项被误截成 99）；
// F29-2 SSH 会话退出通知先判前台可见性再记 seen，避免前台结束时永久吞掉后台退出提醒；
// F29-3 Tailscale 通知在服务不可用 / VPN 扩展销毁时撤回本实例发布过的通知；
// F29-4 TailscaleTools 状态轮询失败不再清空端点/关闭详情，保留真实后端错误并在工具页展示；
// F29-5 收件箱仅在确有未读时 inbox-read，避免每 1.5s 重复 IPC；收件箱读取错误与操作错误分离；
// F29-6 TailscaleTools 仅在服务运行时启动 1.5s 轮询定时器；
// F29-7 日志页「停止日志/启动日志」改为与实际行为一致的「暂停刷新/继续刷新」；
// F29-8 终端自定义配置去 UTF-8 BOM、清理按钮重复样式；终端复制/粘贴空内容提示；
// F29-9 清理未使用 statsRaw 与 ToolRow 死代码。
const fs = require('node:fs');
const path = require('node:path');
const { compiled } = require('./tailscale-test-support.cjs');

const ROOT = path.resolve(__dirname, '..');
const R = path.join(ROOT, 'harmony/Demo/entry/src/main/ets');
const idx = fs.readFileSync(path.join(R, 'pages/Index.ets'), 'utf8');
const tools = fs.readFileSync(path.join(R, 'components/TailscaleTools.ets'), 'utf8');
const notifications = fs.readFileSync(path.join(R, 'common/TailscaleNotifications.ets'), 'utf8');
const shareAbility = fs.readFileSync(path.join(R, 'shareextension/TaildropShareAbility.ets'), 'utf8');
const terminalSettings = fs.readFileSync(path.join(R, 'components/TailscaleTerminalSettings.ets'), 'utf8');
const terminalView = fs.readFileSync(path.join(R, 'components/TailscaleTerminalView.ets'), 'utf8');
const vpnExt = fs.readFileSync(path.join(R, 'vpnextension/VpnExtAbility.ets'), 'utf8');
const entryAbility = fs.readFileSync(path.join(R, 'entryability/EntryAbility.ets'), 'utf8');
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

(async () => {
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
  async function checkAsync(label, fn, expected) {
    let got;
    try { got = await fn(); } catch (e) { got = { threw: e.message }; }
    const ok = JSON.stringify(got) === JSON.stringify(expected);
    if (ok) passed++; else { failed++; failures.push(label); }
    console.log((ok ? 'OK   ' : 'FAIL ') + label + ' => ' + JSON.stringify(got));
    if (!ok) console.log('     expected => ' + JSON.stringify(expected));
  }

  // ---------------- 版本号 ----------------
  check('V29-1 版本号提升到 1.1.14 / 1000032（三处同步）', () => ({
    appCode: /versionCode:\s*1000032\b/.test(appJson),
    appName: /versionName:\s*"1\.1\.22"/.test(appJson),
    profileCode: /versionCode:\s*1000032\b/.test(profile),
    profileName: /versionName:\s*'1\.1\.22'/.test(profile),
    signedCode: /versionCode:\s*1000032\b/.test(signedBak),
    signedName: /versionName:\s*'1\.1\.22'/.test(signedBak)
  }), { appCode: true, appName: true, profileCode: true, profileName: true, signedCode: true, signedName: true });

  // ---------------- F29-1 分享记录上限 off-by-one ----------------
  check('F29-1 Taildrop 分享允许完整 100 条记录，不再在 99 条时提前截断', () => ({
    max100: /const SHARED_MAX_RECORDS: number = 100;/.test(shareAbility),
    fixedGuard: shareAbility.indexOf('if (uris.length >= SHARED_MAX_RECORDS) {') >= 0,
    noOffByOne: shareAbility.indexOf('SHARED_MAX_RECORDS - 1') < 0
  }), { max100: true, fixedGuard: true, noOffByOne: true });

  // ---------------- F29-2 SSH 退出通知顺序（行为验证） ----------------
  await checkAsync('F29-2 SSH 退出通知：前台结束不记 seen，切后台后仍能补发退出通知', async () => {
    let background = false;
    const jobBody = methodBody(notifications, '  private async job(job: TailscaleJob): Promise<void> {');
    const { Notifier } = compiled('export class Notifier {\n' + jobBody + '\n}', {
      isUiBackground: () => background,
      notificationManager: {}
    });
    const seen = new Map();
    const published = [];
    const notifier = Object.assign(new Notifier(), {
      directory: '/data/files/kernel/remote-control',
      seen: seen,
      changed(key, value) {
        if (seen.get(key) === value) return false;
        seen.set(key, value);
        return true;
      },
      async publish(...args) { published.push(args); }
    });
    const job = { Kind: 'ssh', ID: 'job-1', Tag: 'ts', Name: 'peer', NoticeSerial: 0, Done: true, ExitCode: 7, Error: '' };
    await notifier.job(job);
    const foregroundPublished = published.length;
    const seenAfterForeground = seen.has('job-1-exit');
    background = true;
    await notifier.job(job);
    return {
      foregroundPublished: foregroundPublished,
      seenAfterForeground: seenAfterForeground,
      backgroundPublished: published.length,
      page: published.length > 0 ? published[0][4] : ''
    };
  }, { foregroundPublished: 0, seenAfterForeground: false, backgroundPublished: 1, page: 'terminals' });

  // ---------------- F29-3 通知撤回 ----------------
  const cancelSeenBody = methodBody(notifications, '  private async cancelSeen(): Promise<void> {');
  const stopBody = methodBody(notifications, '  stop(clearNotifications: boolean = false): void {');
  await checkAsync('F29-3 通知清理：服务不可用撤回已发布通知；VPN 扩展销毁时带 clear 标记撤回', async () => {
    const cancelled = [];
    const { Notifier } = compiled('export class Notifier {\n' + cancelSeenBody + '\n' + stopBody + '\n}', {
      notificationManager: { cancel: async id => { cancelled.push(id); } },
      clearInterval: () => {}
    });
    const n = Object.assign(new Notifier(), {
      epoch: 0,
      timer: 9,
      seen: new Map([['alpha', '1'], ['beta', '2']]),
      id(key) { return key.length; }
    });
    n.stop(true);
    await new Promise(resolve => setImmediate(resolve));
    const stopCancelled = cancelled.slice().sort();
    cancelled.length = 0;
    n.seen = new Map([['gamma', '3']]);
    await n.cancelSeen();
    const cancelSeenCancelled = cancelled.slice();
    const tickBody = methodBody(notifications, '  async tick(): Promise<void> {');
    return {
      stopCancelled: stopCancelled,
      stopSeenCleared: n.seen.size,
      cancelSeenCancelled: cancelSeenCancelled,
      tickCancelsUnavailable: tickBody.indexOf('if (!this.client.available()) {') >= 0 &&
        tickBody.indexOf('await this.cancelSeen();', tickBody.indexOf('if (!this.client.available()) {')) >
          tickBody.indexOf('if (!this.client.available()) {'),
      vpnStopClears: vpnExt.indexOf('this.tailscaleNotifications.stop(true);') >= 0,
      uiStopKeeps: entryAbility.indexOf('this.tailscaleNotifications.stop();') >= 0
    };
  }, {
    stopCancelled: [4, 5],
    stopSeenCleared: 0,
    cancelSeenCancelled: [5],
    tickCancelsUnavailable: true,
    vpnStopClears: true,
    uiStopKeeps: true
  });

  // ---------------- F29-4 refresh 容错 ----------------
  await checkAsync('F29-4 refresh 失败保留已加载端点/详情状态并透出真实错误', async () => {
    const refreshBody = methodBody(tools, '  private async refresh(): Promise<void> {');
    const { Tools } = compiled('export class Tools {\n' + refreshBody + '\n}', {
      TailscaleRequest: class { constructor() { this.Action = ''; } }
    });
    const ui = Object.assign(new Tools(), {
      running: true, polling: false, disposed: false, revision: 1, generation: 5,
      client: { available: () => true, generation: 5, call: async () => { throw new Error('remote unauthorized'); } },
      endpoints: [{ Tag: 'A' }], jobs: [{ ID: 'j' }], showDetails: true, pageMode: 'inbox',
      peerID: '', selectedTag: 'A', choosingExit: false, transferError: '', inboxError: '',
      shareURIs: [], pendingURIs: [], requestedOpen: '', error: '', loadInbox: async () => {}
    });
    await ui.refresh();
    return {
      endpoints: ui.endpoints.length,
      jobs: ui.jobs.length,
      showDetails: ui.showDetails,
      pageMode: ui.pageMode,
      error: ui.error,
      polling: ui.polling
    };
  }, { endpoints: 1, jobs: 1, showDetails: true, pageMode: 'inbox', error: 'remote unauthorized', polling: false });

  // ---------------- F29-5 收件箱轮询与错误分离 ----------------
  const loadInboxBody = methodBody(tools, '  private async loadInbox(): Promise<void> {');
  const openInboxBody = methodBody(tools, '  private openInbox(): void {');
  const fileActionBody = methodBody(tools, '  private async fileAction(file: TaildropFile, action: string, context: EndpointContext): Promise<void> {');
  check('F29-5 收件箱仅在有未读时 inbox-read；inboxError 与 transferError 分离并在打开/操作前清理', () => ({
    unreadGate: loadInboxBody.indexOf('(this.endpoint()?.UnreadFileCount ?? 0) > 0') >= 0,
    loadErrorSeparate: loadInboxBody.indexOf('this.inboxError = (e as Error).message;') >= 0 &&
      loadInboxBody.indexOf('this.transferError = (e as Error).message;') < 0,
    successClearsInboxError: loadInboxBody.indexOf("this.inboxError = '';") >= 0,
    openClearsBoth: openInboxBody.indexOf("this.transferError = '';") >= 0 && openInboxBody.indexOf("this.inboxError = '';") >= 0,
    actionClearsError: fileActionBody.indexOf("this.transferError = '';") >= 0,
    uiShowsBoth: tools.indexOf('this.transferError || this.inboxError') >= 0
  }), {
    unreadGate: true, loadErrorSeparate: true, successClearsInboxError: true,
    openClearsBoth: true, actionClearsError: true, uiShowsBoth: true
  });

  // ---------------- F29-6 轮询定时器仅在运行时 ----------------
  const aboutAppear = methodBody(tools, '  aboutToAppear(): void {');
  const aboutDisappear = methodBody(tools, '  aboutToDisappear(): void {');
  const serviceChanged = methodBody(tools, '  private serviceChanged(): void {');
  check('F29-6 TailscaleTools 仅运行中启动 1.5s 轮询，停止/销毁时清理定时器', () => ({
    hasStartHelper: tools.indexOf('private startTimer(): void {') >= 0 && tools.indexOf('private stopTimer(): void {') >= 0,
    appearGuarded: aboutAppear.indexOf('if (this.running) { this.startTimer(); }') >= 0 && aboutAppear.indexOf('setInterval') < 0,
    disappearStops: aboutDisappear.indexOf('this.stopTimer();') >= 0,
    serviceToggles: serviceChanged.indexOf('if (this.running) { this.startTimer(); } else { this.stopTimer(); }') >= 0
  }), { hasStartHelper: true, appearGuarded: true, disappearStops: true, serviceToggles: true });

  // ---------------- F29-7 日志页按钮文案 ----------------
  const toggleLogPauseBody = methodBody(idx, 'private toggleLogPause(): void');
  check('F29-7 日志页暂停按钮文案与实际刷新行为一致', () => ({
    accurateLabel: idx.indexOf("Text(this.logPaused ? '继续刷新' : '暂停刷新')") >= 0 &&
      idx.indexOf("Text(this.logPaused ? '启动日志' : '停止日志')") < 0,
    accurateToast: toggleLogPauseBody.indexOf("toast('已暂停日志刷新')") >= 0 &&
      toggleLogPauseBody.indexOf("toast('已继续刷新日志')") >= 0
  }), { accurateLabel: true, accurateToast: true });

  // ---------------- F29-8 终端配置与终端工具 ----------------
  check('F29-8 终端配置导入/应用去除 UTF-8 BOM，按钮样式去重；复制/粘贴空内容给明确提示', () => ({
    importBom: terminalSettings.indexOf(".decodeToString(data).replace(/^\\uFEFF/, '')") >= 0,
    applyBom: terminalSettings.indexOf("this.draft.replace(/^\\uFEFF/, '')") >= 0,
    noDuplicateButtonStyle: terminalSettings.indexOf('.fontSize(15).height(36)') < 0,
    copyEmptyGuard: terminalView.indexOf("toast('没有选中内容')") >= 0,
    pasteEmptyGuard: terminalView.indexOf("toast('剪贴板没有文本')") >= 0
  }), {
    importBom: true, applyBom: true, noDuplicateButtonStyle: true,
    copyEmptyGuard: true, pasteEmptyGuard: true
  });

  // ---------------- F29-9 死代码清理 ----------------
  check('F29-9 删除未使用的 statsRaw 状态与零调用的 ToolRow builder', () => ({
    noStatsRaw: idx.indexOf('statsRaw') < 0,
    noToolRow: idx.indexOf('ToolRow(img: Resource, label: string)') < 0,
    toolRowActionKept: idx.indexOf('ToolRowAction(img: Resource, label: string, action: number') >= 0
  }), { noStatsRaw: true, noToolRow: true, toolRowActionKept: true });

  console.log('\nround29 audit: ' + passed + ' passed, ' + failed + ' failed');
  if (failed > 0) {
    console.log('FAILED: ' + failures.join(' | '));
    process.exit(1);
  }
})();