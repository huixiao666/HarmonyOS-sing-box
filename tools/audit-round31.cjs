'use strict';
// 第 31 轮回归（后台多软件运行 → 崩溃/VPN 关闭 → 切回才拉起 的深挖修复）：
// F31-1 看门狗链式快速任务：界面进程被回收后，VPN 扩展再死亡最多约 10 分钟被自动重拉，
//       不再依赖 2 小时循环任务或用户切回 App；重拉后 5 分钟确认、冷却/预算 30 分钟、永久失败 2 小时。
// F31-2 内存压力减载：BACKGROUND_MODERATE/LOW/CRITICAL 时主进程主动裁剪日志行/大文本/弹层缓存，
//       降低被 LowMemoryKill 的概率；LOW/CRITICAL 时刷新后台标记并确保看门狗在位。
// F31-4 页面隐藏后保留后台心跳看护：onPageHide 不再清 500ms 主定时器（只暂停渲染门），
//       后台期间 tick() 走「只读心跳文件判活」分支，扩展被 LowMemoryKill 后秒级发现并重拉，
//       不再等用户切回 App；onPageShow 先恢复渲染门（定时器还在，resumeUiPolls 会早退）。
const fs = require('node:fs');
const path = require('node:path');
const { compiled } = require('./tailscale-test-support.cjs');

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
  check('V31-1 版本号提升到 1.1.22 / 1000032（三处同步）', () => ({
    appCode: /versionCode:\s*1000032\b/.test(appJson),
    appName: /versionName:\s*"1\.1\.22"/.test(appJson),
    profileCode: /versionCode:\s*1000032\b/.test(profile),
    profileName: /versionName:\s*'1\.1\.22'/.test(profile),
    signedCode: /versionCode:\s*1000032\b/.test(signedBak),
    signedName: /versionName:\s*'1\.1\.22'/.test(signedBak)
  }), { appCode: true, appName: true, profileCode: true, profileName: true, signedCode: true, signedName: true });

  // ---------------- F31-1 看门狗链式快速任务 ----------------
  check('F31-1a 链式任务基础设施：专用 workId 4102、一次性任务、earliestStartTime 延迟、注销时一并停止、注册即播种', () => {
    const unregisterBody = methodBody(watchdogWork, 'export function unregisterWatchdog(dir: string, bundleName: string): void {');
    const chainInfoBody = methodBody(watchdogWork, 'export function buildChainWorkInfo(dir: string, bundleName: string, earliestStartTime: number): workScheduler.WorkInfo {');
    const stopChainBody = methodBody(watchdogWork, 'export function stopChainWork(dir: string, bundleName: string): void {');
    const registerBody = methodBody(watchdogWork, 'export function registerWatchdog(dir: string, bundleName: string): boolean {');
    return {
      chainId: /WATCHDOG_CHAIN_WORK_ID:\s*number\s*=\s*4102;/.test(watchdogWork),
      chainOneShot: /isRepeat:\s*false/.test(chainInfoBody),
      chainDelayed: /earliestStartTime:\s*earliestStartTime/.test(chainInfoBody),
      chainPersisted: /isPersisted:\s*true/.test(chainInfoBody),
      chainStopStopWork: /workScheduler\.stopWork\(/.test(stopChainBody),
      unregisterStopsChain: unregisterBody.indexOf('stopChainWork(dir, bundleName);') >= 0,
      seedConst: /WATCHDOG_CHAIN_SEED_MS:\s*number\s*=\s*2 \* 60 \* 1000;/.test(watchdogWork),
      registerSeedsChain: registerBody.indexOf('buildChainWorkInfo(dir, bundleName, WATCHDOG_CHAIN_SEED_MS)') >= 0,
      seedRelative: registerBody.indexOf('Date.now() + WATCHDOG_CHAIN_SEED_MS') < 0,
      registerLogsSeed: registerBody.indexOf("'watchdog chain seeded") >= 0
    };
  }, {
    chainId: true, chainOneShot: true, chainDelayed: true, chainPersisted: true,
    chainStopStopWork: true, unregisterStopsChain: true,
    seedConst: true, registerSeedsChain: true, seedRelative: true, registerLogsSeed: true
  });

  await checkAsync('F31-1b 分类到间隔的映射（第37轮存活优先）：alive=10min / restart=1min / failed-fresh=2min / grace=2min / budget=10min / permanent=2h / stop 只停不排；间隔以相对延迟传入', async () => {
    const scheduleBody = methodBody(watchdogExt, '  private scheduleNext(dir: string, category: HealCategory): void {');
    const started = [];
    const stopped = [];
    const logs = [];
    const { Scheduler } = compiled('export class Scheduler {\n' + scheduleBody + '\n}', {
      stopChainWork: (dir, bundle) => { stopped.push({ dir, bundle }); },
      buildChainWorkInfo: (dir, bundle, earliestStartTime) => ({ dir, bundle, earliestStartTime, isRepeat: false, workId: 4102 }),
      workScheduler: {
        stopWork: (w, cancel) => { stopped.push({ work: w, cancel }); },
        startWork: (w) => { started.push(w); }
      },
      watchdogLog: (dir, text) => { logs.push(text); },
      CHAIN_ALIVE_MS: 10 * 60 * 1000,
      CHAIN_RESTART_MS: 60 * 1000,
      CHAIN_FAILED_FRESH_MS: 2 * 60 * 1000,
      CHAIN_GRACE_MS: 2 * 60 * 1000,
      CHAIN_BUDGET_MS: 10 * 60 * 1000,
      CHAIN_PERMANENT_MS: 120 * 60 * 1000,
      // 第 38 轮：scheduleNext 在非 stop 分类下会二次确认 desired，避免停止竞态重排
      isVpnDesired: () => true
    });
    const s = new Scheduler();
    Object.assign(s, { bundleName: () => 'com.test.app' });
    const cases = [
      ['alive', 10 * 60 * 1000],
      ['restart', 60 * 1000],
      ['failed-fresh', 2 * 60 * 1000],
      ['grace', 2 * 60 * 1000],
      ['budget', 10 * 60 * 1000],
      ['permanent', 120 * 60 * 1000]
    ];
    const results = [];
    for (const [category, interval] of cases) {
      s.scheduleNext('/d', category);
      const last = started[started.length - 1];
      results.push({
        category,
        repeat: last.isRepeat,
        // 第 34 轮：earliestStartTime 是相对请求时刻的延迟，必须恰好等于分类间隔（不能是 Date.now()+interval）
        deltaOk: last.earliestStartTime === interval && last.earliestStartTime < 130 * 60 * 1000,
        workId: last.workId
      });
    }
    const startsBeforeStop = started.length;
    const stopsBeforeStop = stopped.length;
    s.scheduleNext('/d', 'stop');
    return {
      results,
      startsBeforeStop,
      stopsBeforeStop,
      noStartAfterStop: started.length === startsBeforeStop,
      stoppedMore: stopped.length > stopsBeforeStop
    };
  }, {
    results: [
      { category: 'alive', repeat: false, deltaOk: true, workId: 4102 },
      { category: 'restart', repeat: false, deltaOk: true, workId: 4102 },
      { category: 'failed-fresh', repeat: false, deltaOk: true, workId: 4102 },
      { category: 'grace', repeat: false, deltaOk: true, workId: 4102 },
      { category: 'budget', repeat: false, deltaOk: true, workId: 4102 },
      { category: 'permanent', repeat: false, deltaOk: true, workId: 4102 }
    ],
    startsBeforeStop: 6,
    stopsBeforeStop: 6,
    noStartAfterStop: true,
    stoppedMore: true
  });

  check('F31-1c 判定分类与调度接线：onWorkStart 每次都重排链式任务，checkAndHeal 返回分类，异常兜底续链', () => {
    const onWorkStartBody = methodBody(watchdogExt, '  onWorkStart(workInfo: workScheduler.WorkInfo): void {');
    const checkAndHealBody = methodBody(watchdogExt, '  private checkAndHeal(dir: string): HealCategory {');
    return {
      tickSchedules: onWorkStartBody.indexOf('this.scheduleNext(dir, category)') >= 0,
      exceptionKeepsChain: onWorkStartBody.indexOf("category = 'restart';") >= 0,
      stopOnDesiredOff: checkAndHealBody.indexOf("return 'stop';") >= 0,
      graceOnFreshDesired: checkAndHealBody.indexOf("return 'grace';") >= 0,
      aliveOnFreshHeartbeat: checkAndHealBody.indexOf("return 'alive';") >= 0,
      permanentOnPermanentFail: checkAndHealBody.indexOf("return 'permanent';") >= 0,
      failedFresh: checkAndHealBody.indexOf("return 'failed-fresh';") >= 0,
      budget: checkAndHealBody.indexOf("return 'budget';") >= 0,
      restart: checkAndHealBody.indexOf("return 'restart';") >= 0
    };
  }, {
    tickSchedules: true,
    exceptionKeepsChain: true,
    stopOnDesiredOff: true,
    graceOnFreshDesired: true,
    aliveOnFreshHeartbeat: true,
    permanentOnPermanentFail: true,
    failedFresh: true,
    budget: true,
    restart: true
  });

  // ---------------- F31-2 内存压力减载 ----------------
  check('F31-2a EntryAbility 内存压力：广播 AppStorage 事件，后台 LOW/CRITICAL 时刷新后台标记并确保看门狗在位', () => {
    const memBody = methodBody(entryAbility, '  onMemoryLevel(level: AbilityConstant.MemoryLevel): void {');
    return {
      broadcast: memBody.indexOf("AppStorage.setOrCreate('tailscaleMemPressure'") >= 0,
      handlesBackgroundLow: memBody.indexOf('MEMORY_LEVEL_BACKGROUND_LOW') >= 0,
      handlesBackgroundCritical: memBody.indexOf('MEMORY_LEVEL_BACKGROUND_CRITICAL') >= 0,
      keepsCriticalPath: memBody.indexOf('MEMORY_LEVEL_CRITICAL') >= 0,
      syncWatchdogOnCritical: memBody.indexOf('this.syncWatchdog();') >= 0
    };
  }, {
    broadcast: true,
    handlesBackgroundLow: true,
    handlesBackgroundCritical: true,
    keepsCriticalPath: true,
    syncWatchdogOnCritical: true
  });

  check('F31-2b Index 页面接线：@StorageLink + @Watch 绑定处理函数，事件驱动在页面隐藏时也生效', () => {
    return {
      storageLink: index.indexOf("@StorageLink('tailscaleMemPressure') @Watch('handleMemPressure') tailscaleMemPressure: string = '';") >= 0,
      handlerExists: index.indexOf('private handleMemPressure(): void {') >= 0
    };
  }, { storageLink: true, handlerExists: true });

  await checkAsync('F31-2c 后台低内存时裁剪日志行/大文本/弹层，前台级别与低级别不动作', async () => {
    const memBody = methodBody(index, '  private handleMemPressure(): void {');
    const { Page } = compiled('export class Page {\n' + memBody + '\n}', {});
    const ui = Object.assign(new Page(), {
      disposed: false,
      tailscaleMemPressure: Date.now().toString() + '.5',
      allLogLines: [], logDetail: '', fileView: '', fileViewRel: '',
      showDir: false, showLogMenu: false, showConfigList: false, showFactory: false, showDashSettings: false,
      rebuildCalls: 0, logs: [],
      rebuildLogLines() { this.rebuildCalls++; },
      logWatchdog(text) { this.logs.push(text); }
    });
    for (let i = 0; i < 500; i++) ui.allLogLines.push('line ' + i);
    ui.logDetail = 'x'.repeat(100 * 1024);
    ui.fileView = 'y'.repeat(200 * 1024);
    ui.showLogMenu = true;
    ui.showConfigList = true;
    ui.showFactory = true;
    ui.showDashSettings = true;
    ui.handleMemPressure();
    const afterHigh = {
      logLines: ui.allLogLines.length,
      rebuildCalls: ui.rebuildCalls,
      logDetail: ui.logDetail.length,
      fileView: ui.fileView.length,
      showDir: ui.showDir,
      showLogMenu: ui.showLogMenu,
      showConfigList: ui.showConfigList,
      showFactory: ui.showFactory,
      showDashSettings: ui.showDashSettings
    };
    // 低级别（前台 MODERATE=0 / LOW=1 / CRITICAL=2 / UI_HIDDEN=3）不动作
    const ui2 = Object.assign(new Page(), {
      disposed: false,
      tailscaleMemPressure: Date.now().toString() + '.3',
      allLogLines: ['a', 'b', 'c'], logDetail: 'x'.repeat(100 * 1024), fileView: '', fileViewRel: '',
      showDir: false, showLogMenu: true, showConfigList: false, showFactory: false, showDashSettings: false,
      rebuildCalls: 0, logs: [],
      rebuildLogLines() { this.rebuildCalls++; },
      logWatchdog() {}
    });
    ui2.handleMemPressure();
    const afterLow = {
      logLines: ui2.allLogLines.length,
      rebuildCalls: ui2.rebuildCalls,
      logDetail: ui2.logDetail.length,
      showLogMenu: ui2.showLogMenu
    };
    return { afterHigh, afterLow };
  }, {
    afterHigh: {
      logLines: 200, rebuildCalls: 1, logDetail: 0, fileView: 0, showDir: false,
      showLogMenu: false, showConfigList: false, showFactory: false, showDashSettings: false
    },
    afterLow: { logLines: 3, rebuildCalls: 0, logDetail: 102400, showLogMenu: true }
  });

  // ---------------- F31-4 页面隐藏（切后台）后保留后台心跳看护 ----------------
  const clashApi = fs.readFileSync(path.join(R, 'common/ClashApi.ets'), 'utf8');

  check('F31-4a 页面隐藏不再清主定时器：onPageHide 走 enterPageHidden，回前台先恢复渲染门再续轮询', () => {
    const hideBody = methodBody(index, '  onPageHide(): void {');
    const showBody = methodBody(index, '  onPageShow(): void {');
    const hiddenBody = methodBody(index, '  private enterPageHidden(): void {');
    const cbStart = index.indexOf('this.timerId = setInterval(() => {');
    const cb = cbStart >= 0 ? index.slice(cbStart, index.indexOf('}, 500);', cbStart)) : '';
    return {
      hideCallsEnter: hideBody.indexOf('this.enterPageHidden();') >= 0,
      hideNoStopUiPolls: hideBody.indexOf('stopUiPolls') < 0,
      hiddenPausesGate: hiddenBody.indexOf('this.renderGate.pause();') >= 0,
      hiddenKeepsTimer: hiddenBody.indexOf('clearInterval(this.timerId)') < 0,
      hiddenClearsNetCheck: hiddenBody.indexOf('clearTimeout(this.netCheckTimer);') >= 0 &&
        hiddenBody.indexOf('clearTimeout(this.netCheckTimer2);') >= 0,
      hiddenResetsWatchLog: hiddenBody.indexOf('this.bgWatchSeq = 0;') >= 0,
      hiddenLogs: hiddenBody.indexOf("'page hidden: bg watchdog armed") >= 0,
      showResumesGate: showBody.indexOf('this.renderGate.resume();') >= 0 &&
        showBody.indexOf('this.resumeUiPolls();') >= 0,
      showResumeBeforePoll: showBody.indexOf('this.renderGate.resume();') >= 0 &&
        showBody.indexOf('this.resumeUiPolls();') >= 0 &&
        showBody.indexOf('this.renderGate.resume();') < showBody.indexOf('this.resumeUiPolls();'),
      cbAllowsBgTick: cb.indexOf('this.renderGate.active || this.vpnDesiredOrOn()') >= 0,
      cbCallsTick: cb.indexOf('this.tick();') >= 0
    };
  }, {
    hideCallsEnter: true, hideNoStopUiPolls: true, hiddenPausesGate: true, hiddenKeepsTimer: true,
    hiddenClearsNetCheck: true, hiddenResetsWatchLog: true, hiddenLogs: true,
    showResumesGate: true, showResumeBeforePoll: true, cbAllowsBgTick: true, cbCallsTick: true
  });

  await checkAsync('F31-4b 隐藏/恢复状态迁移：隐藏=暂停渲染门但保留定时器并清网络复核计时器；恢复=先恢复渲染门', async () => {
    const hiddenBody = methodBody(index, '  private enterPageHidden(): void {');
    const hideBody = methodBody(index, '  onPageHide(): void {');
    const showBody = methodBody(index, '  onPageShow(): void {');
    const { Page } = compiled('export class Page {\n' + hiddenBody + '\n' + hideBody + '\n' + showBody + '\n}', {
      clearTimeout: (id) => id
    });
    const cleared = [];
    let gatePauses = 0;
    let gateResumes = 0;
    let resumeCalls = 0;
    let kickCalls = 0;
    const logs = [];
    const p = Object.assign(new Page(), {
      disposed: false,
      netCheckTimer: 7,
      netCheckTimer2: 8,
      bgWatchSeq: 41,
      timerId: 3,
      vpnOn: true,
      renderGate: { pause() { gatePauses++; }, resume() { gateResumes++; } },
      logWatchdog(t) { logs.push(t); },
      resumeUiPolls() { resumeCalls++; },
      // 第 32 轮起 onPageShow 末尾还会踢一次 VPN 恢复链路（F32-2，见 audit-round32.cjs）
      onPageShowVpnKick() { kickCalls++; },
      clearTimeout(id) { cleared.push(id); return 1; }
    });
    p.onPageHide();
    const afterHide = {
      gatePauses, gateResumes,
      timerId: p.timerId, netCheckTimer: p.netCheckTimer, netCheckTimer2: p.netCheckTimer2,
      bgWatchSeq: p.bgWatchSeq, log: logs[0]
    };
    p.onPageShow();
    const afterShow = { gateResumes, resumeCalls, timerId: p.timerId, kickCalls };
    // 全局 clearTimeout 不存在于该编译桩：若 enterPageHidden 依赖全局 clearTimeout 会抛错 → threw
    return { afterHide, afterShow };
  }, {
    afterHide: {
      gatePauses: 1, gateResumes: 0, timerId: 3, netCheckTimer: -1, netCheckTimer2: -1, bgWatchSeq: 0,
      log: 'page hidden: bg watchdog armed (timerAlive=true, vpnOn=true)'
    },
    afterShow: { gateResumes: 1, resumeCalls: 1, timerId: 3, kickCalls: 1 }
  });

  check('F31-4c 后台自愈链路上的 toast 加保护：页面隐藏时 showToast 抛错不打断看门狗/重连', () => {
    const toastBody = methodBody(clashApi, 'export function toast(msg: string): void {');
    return {
      tryWrapped: /try\s*{[\s\S]*promptAction\.showToast[\s\S]*}\s*catch/.test(toastBody),
      stillShows: toastBody.indexOf('promptAction.showToast({ message: msg, duration: 2000 });') >= 0
    };
  }, { tryWrapped: true, stillShows: true });

  console.log('\nround31 audit: ' + passed + ' passed, ' + failed + ' failed');
  if (failed > 0) {
    console.log('FAILED: ' + failures.join(' | '));
    process.exit(1);
  }
})();
