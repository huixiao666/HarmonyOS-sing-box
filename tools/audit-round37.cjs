'use strict';
// 第 37 轮回归（存活优先）：
// F37-1 UI 进程内核库按需同步加载（loadNativeModule），不再静态映射两套 .so；
// F37-2 本机代理后台保活标记（pid 校验）并接入 EntryAbility 长时任务；
// F37-3 非永久启动失败不再停 VPN/清 desired，转入冷却后无限自动重试；
// F37-4 看门狗首次延迟/链式间隔收紧（restart 1min、grace 2min 等）；
// F37-5 保活与电池优化中心页（状态 + 系统应用详情入口）；
// F37-6 内核版本缓存（UI 不再为显示版本加载内核库）。
const fs = require('node:fs');
const path = require('node:path');
const TC = require('./tailscale-test-support.cjs');
const { compiled } = TC;

const ROOT = path.resolve(__dirname, '..');
const R = path.join(ROOT, 'harmony/Demo/entry/src/main/ets');
const indexSrc = fs.readFileSync(path.join(R, 'pages/Index.ets'), 'utf8');
const kuiSrc = fs.readFileSync(path.join(R, 'common/KernelUiModules.ets'), 'utf8');
const localSrc = fs.readFileSync(path.join(R, 'common/LocalKernelActive.ets'), 'utf8');
const watchdogWorkSrc = fs.readFileSync(path.join(R, 'common/WatchdogWork.ets'), 'utf8');
const watchdogExtSrc = fs.readFileSync(path.join(R, 'watchdog/WatchdogExtension.ets'), 'utf8');
const entrySrc = fs.readFileSync(path.join(R, 'entryability/EntryAbility.ets'), 'utf8');
const vpnExtSrc = fs.readFileSync(path.join(R, 'vpnextension/VpnExtAbility.ets'), 'utf8');
const NL = String.fromCharCode(10);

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

function makeKui(loader) {
  return compiled(kuiSrc, {
    require: name => {
      if (name === './KernelConfig') return { KERNEL_OFFICIAL: 'official' };
      if (name === './KernelModules') return {
        kernelLibName: (k) => k === 'official' ? 'libkernel_official.so' : 'libentry.so'
      };
      throw new Error('Unexpected import ' + name);
    },
    loadNativeModule: loader
  });
}

(async () => {
  // ---------------- 1. UI 内核懒加载 ----------------
  check('F37-1 KernelUiModules 按需同步加载选中的内核并缓存（直接/包装/default 形状都兼容）', () => {
    const directCalls = [];
    const direct = makeKui(name => {
      directCalls.push(name);
      return { sbStart: () => 'ok', kind: 'direct' };
    });
    const a = direct.loadUiKernelApi('official');
    const b = direct.loadUiKernelApi('official');
    const cachedA = direct.cachedUiKernelApi('official');
    const cachedMissing = direct.cachedUiKernelApi('ref1nd');
    const wrappedCalls = [];
    const wrapped = makeKui(name => {
      wrappedCalls.push(name);
      return { default: { sbStart: () => 'ok', kind: 'wrapped' } };
    });
    const c = wrapped.loadUiKernelApi('ref1nd');
    let missing = '';
    const empty = makeKui(() => ({}));
    try {
      empty.loadUiKernelApi('official');
    } catch (e) {
      missing = e.message;
    }
    return {
      calls: directCalls,
      sameObject: a === b && b === cachedA,
      directKind: a.kind,
      cachedMissing,
      wrappedCalls,
      wrappedKind: c.kind,
      missingThrows: missing.indexOf('内核模块加载失败') >= 0
    };
  }, {
    calls: ['libkernel_official.so'],
    sameObject: true,
    directKind: 'direct',
    cachedMissing: null,
    wrappedCalls: ['libentry.so'],
    wrappedKind: 'wrapped',
    missingThrows: true
  });

  // ---------------- 2. 本机代理保活标记 ----------------
  check('F37-2 LocalKernelActive 只在同一 pid 进程中判定本机代理活跃，进程重启后旧标记自动失效', () => {
    const store = new Map();
    const proc = { pid: 111 };
    const io = {
      readTextSync: (p) => {
        if (!store.has(p)) throw new Error('ENOENT');
        return store.get(p);
      }
    };
    const mod = compiled(localSrc, {
      require: name => {
        if (name === '@kit.CoreFileKit') return { fileIo: io };
        if (name === '@kit.ArkTS') return { process: proc };
        if (name === './VpnState') return { writeTextAtomic: (p, t) => { store.set(p, t); } };
        throw new Error('Unexpected import ' + name);
      }
    });
    mod.writeLocalProxyActive('/d', true);
    const activeRaw = store.get('/d/local-proxy-active.json');
    const active = mod.isLocalProxyActive('/d');
    proc.pid = 222;
    const afterRestart = mod.isLocalProxyActive('/d');
    mod.writeLocalProxyActive('/d', false);
    const stopped = mod.isLocalProxyActive('/d');
    store.set('/d/local-proxy-active.json', '{bad');
    const corrupt = mod.isLocalProxyActive('/d');
    return {
      activeRawHasPid: activeRaw.indexOf('"on":true') >= 0 && activeRaw.indexOf('"pid":111') >= 0,
      active,
      afterRestart,
      stopped,
      corrupt
    };
  }, {
    activeRawHasPid: true, active: true, afterRestart: false, stopped: false, corrupt: false
  });

  // ---------------- 3. 瞬态失败无限重试 ----------------
  check('F37-3 非永久失败进入冷却并保持 desired：冷却 15/30/60/60s、不清预算、不停 VPN、不写 desired=false', () => {
    const helperBody = methodBody(indexSrc, '  private enterVpnFailureCooldown(now: number, message: string): void {');
    const applyBody = methodBody(indexSrc, '  private applyVpnPhase(info: VpnStateInfo, now: number): void {');
    const { Page } = compiled('export class Page {' + NL + helperBody + NL + '}', {});
    const p = Object.assign(new Page(), {
      vpnCooldownStep: 0, vpnCooldownUntil: 0, vpnRestartCount: 5, vpnRestarting: true,
      resumePending: true, vpnFailNotified: true, vpnOn: true, starting: true, vpnLostCount: 3,
      statusText: '', serviceMsg: '', logs: [], watchdogSyncs: [],
      logWatchdog(t) { this.logs.push(t); },
      syncWatchdog(v) { this.watchdogSyncs.push(v); }
    });
    const now = 1000000;
    const steps = [];
    p.vpnOn = true;
    p.vpnRestarting = true;
    p.vpnRestartCount = 5;
    p.vpnFailNotified = true;
    p.enterVpnFailureCooldown(now, '内核启动失败，稍后自动重试');
    steps.push({ step: p.vpnCooldownStep, delta: p.vpnCooldownUntil - now });
    const firstState = {
      vpnOn: p.vpnOn, starting: p.starting, vpnRestarting: p.vpnRestarting,
      resumePending: p.resumePending, vpnFailNotified: p.vpnFailNotified,
      count: p.vpnRestartCount, lost: p.vpnLostCount,
      status: p.statusText, msg: p.serviceMsg,
      watchdogSyncs: p.watchdogSyncs.slice(), logs: p.logs.length
    };
    for (let i = 1; i < 4; i++) {
      p.vpnOn = true;
      p.vpnRestarting = true;
      p.vpnRestartCount = 5;
      p.vpnFailNotified = true;
      p.enterVpnFailureCooldown(now, '内核启动失败，稍后自动重试');
      steps.push({ step: p.vpnCooldownStep, delta: p.vpnCooldownUntil - now });
    }
    return {
      steps,
      firstState,
      branchUsesHelper: applyBody.indexOf('this.enterVpnFailureCooldown(now, ' + String.fromCharCode(39) + '内核启动失败，稍后自动重试' + String.fromCharCode(39) + ')') >= 0,
      fatalStillStops: applyBody.indexOf('this.isFatalConfigError(info.msg)') >= 0 &&
        applyBody.indexOf('this.stopVpn(true)') >= 0,
      helperNoStopVpn: helperBody.indexOf('stopVpn(') < 0 && helperBody.indexOf('writeVpnDesired') < 0 &&
        helperBody.indexOf('clearAllRestartBudget') < 0,
      helperKeepsWatchdog: helperBody.indexOf('this.syncWatchdog(true);') >= 0
    };
  }, {
    steps: [
      { step: 1, delta: 15000 }, { step: 2, delta: 30000 },
      { step: 3, delta: 60000 }, { step: 3, delta: 60000 }
    ],
    firstState: {
      vpnOn: false, starting: false, vpnRestarting: false,
      resumePending: false, vpnFailNotified: false,
      count: 0, lost: 0,
      status: '连接中断，15 秒后自动重试…', msg: '内核启动失败，稍后自动重试',
      watchdogSyncs: [true], logs: 1
    },
    branchUsesHelper: true,
    fatalStillStops: true,
    helperNoStopVpn: true,
    helperKeepsWatchdog: true
  });

  // ---------------- 4. 看门狗调度 ----------------
  check('F37-4 看门狗：播种 2min、周期首次延迟 10min、restart 1min/grace 2min/failed-fresh 2min/budget 10min', () => {
    const workInfoBody = methodBody(watchdogWorkSrc, 'function buildWorkInfo(dir: string, bundleName: string): workScheduler.WorkInfo {');
    const hasLine = (name, val) => watchdogExtSrc.indexOf('const ' + name + ': number = ' + val + ';') >= 0;
    return {
      seed: watchdogWorkSrc.indexOf('WATCHDOG_CHAIN_SEED_MS: number = 2 * 60 * 1000;') >= 0,
      firstDelay: watchdogWorkSrc.indexOf('WATCHDOG_BACKUP_FIRST_DELAY_MS: number = 10 * 60 * 1000;') >= 0 &&
        workInfoBody.indexOf('earliestStartTime: WATCHDOG_BACKUP_FIRST_DELAY_MS') >= 0,
      alive: hasLine('CHAIN_ALIVE_MS', '10 * 60 * 1000'),
      restart: hasLine('CHAIN_RESTART_MS', '60 * 1000'),
      failedFresh: hasLine('CHAIN_FAILED_FRESH_MS', '2 * 60 * 1000'),
      grace: hasLine('CHAIN_GRACE_MS', '2 * 60 * 1000'),
      budget: hasLine('CHAIN_BUDGET_MS', '10 * 60 * 1000'),
      permanent: hasLine('CHAIN_PERMANENT_MS', '120 * 60 * 1000')
    };
  }, {
    seed: true, firstDelay: true, alive: true, restart: true, failedFresh: true,
    grace: true, budget: true, permanent: true
  });

  // ---------------- 5. 保活与电池优化中心 ----------------
  check('F37-5 设置页保活中心入口/页面/刷新与系统应用详情入口齐全，并诚实说明系统限制', () => {
    const keepBody = methodBody(indexSrc, '  KeepAlivePage() {');
    const openBody = methodBody(indexSrc, '  private openKeepAliveSettings(): void {');
    const loadBody = methodBody(indexSrc, '  private loadKeepAliveStatus(): void {');
    const stateBody = methodBody(indexSrc, '  private watchdogStateText(): string {');
    const tailBody = methodBody(indexSrc, '  private watchdogLastLine(): string {');
    return {
      row: indexSrc.indexOf('SettingRow($r(' + String.fromCharCode(39) + 'app.media.ic_bolt_a' + String.fromCharCode(39) + '), ' + String.fromCharCode(39) + '保活与电池优化' + String.fromCharCode(39) + ', 8,') >= 0,
      badge: indexSrc.indexOf('Text(' + String.fromCharCode(39) + '存活优先' + String.fromCharCode(39) + ')') >= 0,
      route: indexSrc.indexOf('this.openSubPage(' + String.fromCharCode(39) + 'keepalive' + String.fromCharCode(39) + ')') >= 0 &&
        indexSrc.indexOf('this.KeepAlivePage()') >= 0 &&
        indexSrc.indexOf(String.fromCharCode(39) + '保活与电池优化' + String.fromCharCode(39) + ';') >= 0,
      actions: indexSrc.indexOf('this.SubActionRow(' + String.fromCharCode(39) + '刷新保活状态' + String.fromCharCode(39) + ', ' + String.fromCharCode(39) + 'keepaliveRefresh' + String.fromCharCode(39) + ')') >= 0 &&
        indexSrc.indexOf('this.SubActionRow(' + String.fromCharCode(39) + '打开系统应用详情（电池/后台管理）' + String.fromCharCode(39) + ', ' + String.fromCharCode(39) + 'keepaliveSettings' + String.fromCharCode(39) + ')') >= 0,
      status: loadBody.indexOf('watchdogStateText()') >= 0 && loadBody.indexOf('watchdogLastLine()') >= 0 &&
        loadBody.indexOf('isLocalProxyActive(root)') >= 0 && loadBody.indexOf('readVpnState(this.ctxDir())') >= 0 &&
        stateBody.indexOf('watchdog.log') >= 0 && tailBody.indexOf('watchdog.log') >= 0,
      settingsWant: openBody.indexOf('com.huawei.hmos.settings') >= 0 &&
        openBody.indexOf('application_info_entry') >= 0 && openBody.indexOf('pushParams') >= 0 &&
        openBody.indexOf('settingsParamBundleName') >= 0 &&
        openBody.indexOf('ohos.settings.application.details') >= 0,
      honestLimit: keepBody.indexOf('不能绕过强制停止/极端低内存') >= 0 &&
        keepBody.indexOf('本应用会在进程重启后按 VPN 期望状态自动恢复') >= 0
    };
  }, {
    row: true, badge: true, route: true, actions: true, status: true, settingsWant: true, honestLimit: true
  });

  // ---------------- 6. 版本缓存与 UI 不加载内核 ----------------
  check('F37-6 版本缓存：扩展/本机内核写入 kernel-version.json；UI 设置摘要只读缓存、不加载内核', () => {
    const summaryBody = methodBody(indexSrc, '  private refreshSettingsSummary(): void {');
    const refreshBody = methodBody(indexSrc, '  private refreshState(): void {');
    const coreBody = methodBody(indexSrc, '  private rememberKernelVersion(): void {');
    const readVersionBody = methodBody(indexSrc, '  private readKernelVersion(): string {');
    const vpnHelperBody = methodBody(vpnExtSrc, '  private rememberKernelVersion(): void {');
    return {
      extWrites: vpnHelperBody.indexOf('kernel-version.json') >= 0 && vpnExtSrc.indexOf('this.rememberKernelVersion();') >= 0,
      indexReads: readVersionBody.indexOf('kernel-version.json') >= 0,
      summaryNoKernel: summaryBody.indexOf('this.kb()') < 0 && summaryBody.indexOf('readKernelVersion()') >= 0,
      coreCache: coreBody.indexOf('this.kb().sbVersion()') >= 0 && coreBody.indexOf('kernel-version.json') >= 0,
      defaultEmpty: indexSrc.indexOf('@State coreVersion: string = ' + String.fromCharCode(39) + String.fromCharCode(39) + ';') >= 0,
      refreshNoUnconditionalKb: refreshBody.indexOf('if (this.localProxyOnly && this.running)') >= 0 &&
        refreshBody.indexOf('else if (!this.localProxyOnly)') >= 0 &&
        refreshBody.indexOf('this.running = this.kb().sbIsRunning() === 1;') >= 0 &&
        refreshBody.indexOf('this.localProxyOnly && isLocalProxyActive(this.filesRoot())') >= 0,
      staticImportGone: !/import nativeProbe from 'libentry/.test(indexSrc) && !/import officialProbe from 'libkernel_official/.test(indexSrc),
      usesUiLoader: indexSrc.indexOf('return loadUiKernelApi(this.activeKernel);') >= 0
    };
  }, {
    extWrites: true, indexReads: true, summaryNoKernel: true, coreCache: true, defaultEmpty: true,
    refreshNoUnconditionalKb: true, staticImportGone: true, usesUiLoader: true
  });

  // ---------------- 7. EntryAbility 本机代理保活 ----------------
  check('F37-7 EntryAbility.needsBackground 纳入本机代理活跃标记；Index 启动成功写标记、停止/失败/切 VPN 清除', () => {
    const needsBody = methodBody(entrySrc, '  private needsBackground(): boolean {');
    const localStartBody = methodBody(indexSrc, '  private async startLocalKernel(): Promise<void> {');
    const stopBody = methodBody(indexSrc, '  private async stopKernel(): Promise<void> {');
    const startVpnBody = methodBody(indexSrc, '  private startVpn(auto: boolean = false, fallback: boolean = true): void {');
    const warpStopBody = methodBody(indexSrc, '  private stopTunnelThenStart(next: () => void): void {');
    return {
      needsLocal: needsBody.indexOf('isLocalProxyActive(this.context.filesDir)') >= 0,
      startWritesActive: localStartBody.indexOf('writeLocalProxyActive(this.filesRoot(), true);') >= 0,
      startClearsOnFail: localStartBody.indexOf('writeLocalProxyActive(this.filesRoot(), false);') >= 0,
      stopClears: stopBody.indexOf('writeLocalProxyActive(this.filesRoot(), false);') >= 0,
      vpnClears: startVpnBody.indexOf('writeLocalProxyActive(this.filesRoot(), false);') >= 0,
      warpClears: warpStopBody.indexOf('writeLocalProxyActive(this.filesRoot(), false);') >= 0
    };
  }, {
    needsLocal: true, startWritesActive: true, startClearsOnFail: true, stopClears: true,
    vpnClears: true, warpClears: true
  });


  // ---------------- 8. 扩展已明确停止时不再等 400ms 定时器 ----------------
  check('F37-8 handleVpnLost：心跳已 stopped/过期时直接 startVpn（不等后台易被节流的 400ms 定时器）', () => {
    const lostBody = methodBody(indexSrc, '  private handleVpnLost(): void {');
    const beginBody = methodBody(indexSrc, '  private beginVpnRestartAfterLoss(): void {');
    let stops = 0;
    const timers = [];
    const starts = [];
    const { Page } = compiled('export class Page {' + NL + lostBody + NL + beginBody + NL + '}', {
      readVpnState: () => ({ ts: Date.now() - 10000, since: 0, phase: 'stopped', kernel: 0, restarts: 0, msg: '', session: 1, selfHeals: 0 }),
      VPN_PHASE_STARTING: 'starting', VPN_PHASE_STOPPED: 'stopped', VPN_PHASE_RUNNING: 'running', VPN_PHASE_FAILED: 'failed',
      vpnExtension: { stopVpnExtensionAbility: () => { stops++; return Promise.resolve(); } },
      toast: () => {},
      setTimeout: (fn, ms) => { timers.push(ms); return timers.length; }
    });
    const p = Object.assign(new Page(), {
      vpnOn: true, vpnRestarting: false, vpnCooldownUntil: 0, vpnCooldownStep: 0, vpnRestartAt: 0,
      vpnRestartCount: 0, vpnLostCount: 0, starting: false, statusText: '', serviceMsg: '',
      vpnProbePending: false, vpnRestartTimer: -1, vpnStartedAt: 0, disposed: false,
      renderGate: { active: false },
      logWatchdog: () => {}, syncWatchdog: () => {}, vpnWant: () => ({}),
      vpnRestartAllowed: () => true, ctxDir: () => '/x',
      startVpn: (a, f) => { starts.push({ a: a, f: f }); }
    });
    p.handleVpnLost();
    return {
      starts, timers, stops,
      restarting: p.vpnRestarting, starting: p.starting, vpnOn: p.vpnOn, count: p.vpnRestartCount,
      statusText: p.statusText
    };
  }, {
    starts: [{ a: true, f: false }], timers: [], stops: 0,
    restarting: false, starting: false, vpnOn: false, count: 1, statusText: '重连中…'
  });

  console.log('round37 audit: ' + passed + ' passed, ' + failed + ' failed');
  if (failed > 0) {
    console.log('FAILED: ' + failures.join(' ; '));
    process.exitCode = 1;
  }
})();
