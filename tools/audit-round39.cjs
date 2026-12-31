'use strict';
// 第 39 轮回归：存活优先（自愈冷却旁路、探针卡死恢复、UI 看护循环抗异常、
// 生命周期初始化兜底、本机代理崩溃后自动恢复、通知初始化不阻断 VPN）。
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const TC = require('./tailscale-test-support.cjs');
const { compiled } = TC;

const ROOT = path.resolve(__dirname, '..');
const R = path.join(ROOT, 'harmony/Demo/entry/src/main/ets');
const indexSrc = fs.readFileSync(path.join(R, 'pages/Index.ets'), 'utf8');
const vpnExtSrc = fs.readFileSync(path.join(R, 'vpnextension/VpnExtAbility.ets'), 'utf8');
const entrySrc = fs.readFileSync(path.join(R, 'entryability/EntryAbility.ets'), 'utf8');
const watchdogSrc = fs.readFileSync(path.join(R, 'watchdog/WatchdogExtension.ets'), 'utf8');
const watchdogWorkSrc = fs.readFileSync(path.join(R, 'common/WatchdogWork.ets'), 'utf8');
const localActiveSrc = fs.readFileSync(path.join(R, 'common/LocalKernelActive.ets'), 'utf8');
const appJson = fs.readFileSync(path.join(ROOT, 'harmony/Demo/AppScope/app.json5'), 'utf8');
const profile = fs.readFileSync(path.join(ROOT, 'harmony/Demo/build-profile.json5'), 'utf8');
const signedBak = fs.readFileSync(path.join(ROOT, 'harmony/Demo/build-profile.signed.bak.json5'), 'utf8');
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
    else if (c === '}') { depth--; if (depth === 0) return src.slice(start, j + 1); }
  }
  return src.slice(start);
}

let passed = 0, failed = 0;
const failures = [];
function check(label, fn, expected) {
  let got; try { got = fn(); } catch (e) { got = { threw: e.message }; }
  const ok = JSON.stringify(got) === JSON.stringify(expected);
  if (ok) passed++; else { failed++; failures.push(label); }
  console.log((ok ? 'OK   ' : 'FAIL ') + label + ' => ' + JSON.stringify(got));
  if (!ok) console.log('     expected => ' + JSON.stringify(expected));
}
async function checkAsync(label, fn, expected) {
  let got; try { got = await fn(); } catch (e) { got = { threw: e.message }; }
  const ok = JSON.stringify(got) === JSON.stringify(expected);
  if (ok) passed++; else { failed++; failures.push(label); }
  console.log((ok ? 'OK   ' : 'FAIL ') + label + ' => ' + JSON.stringify(got));
  if (!ok) console.log('     expected => ' + JSON.stringify(expected));
}

const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'round39-'));

function selfHealHarness() {
  const body = methodBody(vpnExtSrc, '  private selfHeal(reason: string, force: boolean = false): void {');
  const src = 'export class Healer {' + NL +
    'constructor(){ this.destroying=false; this.selfHealing=false; this.lastSelfHealAt=Date.now(); this.selfHealsInWindow=0; this.selfHeals=0; this.healSeq=0; this.healLevel=0; this.probeFail=0; this.filesPath="/d"; this.phase="running"; this.since=0; this.rebuilds=[]; this.fails=[]; this.logs=[]; }' + NL +
    'log(s){ this.logs.push(s); }' + NL +
    'appendSelfHealLog(s){ this.logs.push(s); }' + NL +
    'writeStateNow(){}' + NL +
    'healRebuild(seq, round){ this.rebuilds.push(round); }' + NL +
    'fail(msg){ this.fails.push(msg); }' + NL +
    body + NL + '}';
  return { src, body };
}

function probeHarness() {
  const body = methodBody(vpnExtSrc, '  private probeKernelAlive(): void {');
  const src = 'export class Probe {' + NL +
    'constructor(){ this.lastStatsOkAt=-100000; this.probeFail=0; this.probeInFlight=false; this.probeSeq=0; this.probeStartedAt=0; this.destroying=false; this.phase="running"; this.clashApiBase="http://127.0.0.1:9090"; this.dirPath="/d"; this.fails=[]; this.logs=[]; }' + NL +
    'log(s){ this.logs.push(s); }' + NL +
    'onProbeFail(r){ this.fails.push(r); }' + NL +
    body + NL + '}';
  return { src, body };
}

(async () => {
  check('F39-1 版本提升 1.1.22/1000032 三处同步', () => ({
    app: /versionCode:\s*1000032\b/.test(appJson) && /versionName:\s*"1\.1\.22"/.test(appJson),
    profile: /versionCode:\s*1000032\b/.test(profile) && /versionName:\s*'1\.1\.22'/.test(profile),
    signed: /versionCode:\s*1000032\b/.test(signedBak) && /versionName:\s*'1\.1\.22'/.test(signedBak)
  }), { app: true, profile: true, signed: true });

  const self = selfHealHarness();
  check('F39-2 自愈冷却：显式内核死亡/持续探针失败可强制自愈，窗口上限与预算仍生效', () => {
    let budgetOk = true;
    let budgetCalls = 0;
    const { Healer } = compiled(self.src, {
      SELF_HEAL_COOLDOWN_MS: 45000,
      SELF_HEAL_MAX: 3,
      VPN_PHASE_STARTING: 'starting',
      consumeRestartBudget: () => { budgetCalls++; return budgetOk; }
    });
    const a = new Healer();
    a.selfHeal('dead', false);
    const skipped = a.rebuilds.length === 0 && a.logs.some(l => l.indexOf('self-heal skipped (cooldown)') >= 0);
    a.selfHeal('dead', true);
    const forced = a.rebuilds.length === 1 && a.selfHeals === 1 && a.phase === 'starting';
    const b = new Healer();
    b.selfHealsInWindow = 3;
    b.lastSelfHealAt = Date.now() - 100000;
    b.selfHeal('dead', true);
    const windowCapped = b.rebuilds.length === 0 && b.fails.some(f => f.indexOf('反复异常') >= 0);
    budgetOk = false;
    const c = new Healer();
    c.lastSelfHealAt = Date.now() - 100000;
    c.selfHeal('dead', true);
    const budgetCapped = c.rebuilds.length === 0 && c.fails.some(f => f.indexOf('重连预算耗尽') >= 0);
    return { skipped, forced, windowCapped, budgetCapped, budgetCallsAtLeast: budgetCalls >= 2 };
  }, { skipped: true, forced: true, windowCapped: true, budgetCapped: true, budgetCallsAtLeast: true });

  await checkAsync('F39-3 探针卡死：超时释放 in-flight 并计失败；新探针启动后旧回调不污染状态', async () => {
    let nowValue = 100000;
    const resolvers = [];
    let requests = 0;
    const http = {
      RequestMethod: { GET: 'GET' },
      HttpDataType: { STRING: 'string' },
      createHttp: () => ({
        request: () => {
          requests++;
          return new Promise((resolve, reject) => { resolvers.push({ resolve, reject }); });
        },
        destroy: () => {}
      })
    };
    const { Probe } = compiled(probeHarness().src, {
      http,
      clashAuthHeader: () => ({}),
      KERNEL_PROBE_TIMEOUT_MS: 2500,
      KERNEL_PROBE_STUCK_MS: 10000,
      VPN_PHASE_RUNNING: 'running',
      Date: { now: () => nowValue }
    });
    const p = new Probe();
    p.probeKernelAlive();
    const afterFirst = { requests, inFlight: p.probeInFlight, seq: p.probeSeq };
    p.probeKernelAlive();
    const whileFresh = requests;
    nowValue = 100000 + 10001;
    p.probeKernelAlive();
    const stuck = { requests, inFlight: p.probeInFlight, seq: p.probeSeq, fails: p.fails.slice() };
    nowValue = 100000 + 10002;
    p.probeKernelAlive();
    const afterSecond = { requests, inFlight: p.probeInFlight, seq: p.probeSeq };
    resolvers[0].resolve({ responseCode: 200 });
    await new Promise(r => setTimeout(r, 0));
    const staleIgnored = p.probeInFlight === true && p.probeSeq === 3;
    resolvers[1].resolve({ responseCode: 200 });
    await new Promise(r => setTimeout(r, 0));
    const success = { inFlight: p.probeInFlight, probeFail: p.probeFail };
    return { afterFirst, whileFresh, stuck, afterSecond, staleIgnored, success };
  }, {
    afterFirst: { requests: 1, inFlight: true, seq: 1 },
    whileFresh: 1,
    stuck: { requests: 1, inFlight: false, seq: 2, fails: ['probe stuck'] },
    afterSecond: { requests: 2, inFlight: true, seq: 3 },
    staleIgnored: true,
    success: { inFlight: false, probeFail: 0 }
  });

  check('F39-4 扩展存活：心跳/自愈路径关键调用已加固', () => {
    const onCreate = methodBody(vpnExtSrc, '  onCreate(want: Want): void {');
    const onDestroy = methodBody(vpnExtSrc, '  onDestroy(): void {');
    const health = methodBody(vpnExtSrc, '  private healthCheck(): void {');
    const onProbeFail = methodBody(vpnExtSrc, '  private onProbeFail(reason: string): void {');
    const selfBody = selfHealHarness().body;
    const probeBody = probeHarness().body;
    return {
      startGuarded: /try\s*\{\s*this\.tailscaleNotifications\.start\(this\.dirPath, true\);\s*\}\s*catch/.test(onCreate),
      stopGuarded: /try\s*\{\s*this\.tailscaleNotifications\.stop\(true\);\s*\}\s*catch/.test(onDestroy),
      explicitDeathForced: health.indexOf("this.selfHeal('内核意外停止 (state=' + st + ')', true)") >= 0,
      probeForceThreshold: onProbeFail.indexOf('KERNEL_PROBE_FORCE_HEAL') >= 0 &&
        vpnExtSrc.indexOf('const KERNEL_PROBE_FORCE_HEAL: number = 10;') >= 0,
      cooldownBypass: selfBody.indexOf('force: boolean = false') >= 0 && selfBody.indexOf('if (!force && now - this.lastSelfHealAt < SELF_HEAL_COOLDOWN_MS)') >= 0,
      stuckRelease: probeBody.indexOf('KERNEL_PROBE_STUCK_MS') >= 0 && probeBody.indexOf('probeSeq++') >= 0 &&
        probeBody.indexOf('seq !== this.probeSeq') >= 0,
      probeSeqResetOnRun: methodBody(vpnExtSrc, '  private onKernelRunning(): void {').indexOf('this.probeInFlight = false;') >= 0,
      probeSeqResetOnFail: methodBody(vpnExtSrc, '  private fail(msg: string): void {').indexOf('this.probeInFlight = false;') >= 0
    };
  }, {
    startGuarded: true, stopGuarded: true, explicitDeathForced: true, probeForceThreshold: true,
    cooldownBypass: true, stuckRelease: true, probeSeqResetOnRun: true, probeSeqResetOnFail: true
  });

  check('F39-5 入口启动安全：startAuto 异常不阻断 EntryAbility.onCreate', () => {
    return /try\s*\{\s*this\.tailscaleNotifications\.startAuto\(this\.context\.filesDir\);\s*\}\s*catch/.test(entrySrc);
  }, true);

  check('F39-6 UI 看护循环抗异常：tick/初始化/ensureLayout 均有兜底', () => {
    const resume = methodBody(indexSrc, '  private resumeUiPolls(): void {');
    const appearAt = indexSrc.indexOf('.onAppear(() => {');
    const appearEnd = indexSrc.indexOf('})\n  }', appearAt);
    const appear = appearAt >= 0 ? indexSrc.slice(appearAt, appearEnd > appearAt ? appearEnd : appearAt + 2400) : '';
    const ensure = methodBody(indexSrc, '  private ensureLayout(): void {');
    return {
      timerGuarded: resume.indexOf('ui tick failed') >= 0 && resume.indexOf('catch (e)') >= 0 &&
        resume.indexOf('this.syncVpnState();', resume.indexOf('ui tick failed')) >= 0,
      initGuarded: appear.indexOf('onAppear init failed') >= 0 && appear.indexOf('catch (e)') >= 0,
      resumeAfterCatch: appear.lastIndexOf('this.resumeUiPolls();') > appear.indexOf('this.restoreLocalProxyState();'),
      ensureGuarded: ensure.indexOf('migrate layout failed') >= 0 && ensure.indexOf('fix legacy paths failed') >= 0 &&
        ensure.indexOf('ensureLayout failed') >= 0 && ensure.indexOf('this.layoutReady = true;') >= 0
    };
  }, { timerGuarded: true, initGuarded: true, resumeAfterCatch: true, ensureGuarded: true });

  check('F39-7 未处理 Promise：自动更新补 catch，订阅用量整体 try/catch', () => {
    const auto = methodBody(indexSrc, '  private autoUpdateDueSubs(): void {');
    const usage = methodBody(indexSrc, '  private async loadSubUsage(): Promise<void> {');
    return {
      autoCatch: auto.indexOf('updateSubscription(s, s.mode ?? \'nodes\', true).then(') >= 0 && auto.indexOf('}).catch((e: Object) => {') >= 0,
      usageGuarded: usage.indexOf('try {') >= 0 && usage.indexOf('} catch (e) {') >= 0 && usage.indexOf('this.subUsageLoaded = true;') >= 0
    };
  }, { autoCatch: true, usageGuarded: true });

  check('F39-8 本机代理 UI 进程被杀后自动恢复：标记读取与页面恢复入口', () => {
    const io = TC.fileIo();
    const mod = compiled(localActiveSrc, { require: name => {
      if (name === '@kit.CoreFileKit') return { fileIo: io };
      if (name === '@kit.ArkTS') return { process: { pid: 123 } };
      if (name === './VpnState') return { writeTextAtomic: (p, text) => fs.writeFileSync(p, text) };
      throw new Error('Unexpected import ' + name);
    } });
    const dir = fs.mkdtempSync(path.join(tmpRoot, 'local-'));
    fs.writeFileSync(dir + '/local-proxy-active.json', JSON.stringify({ on: true, pid: 999, ts: 1 }));
    const deadPid = { was: mod.wasLocalProxyActive(dir), is: mod.isLocalProxyActive(dir) };
    fs.writeFileSync(dir + '/local-proxy-active.json', JSON.stringify({ on: true, pid: 123, ts: 1 }));
    const samePid = { was: mod.wasLocalProxyActive(dir), is: mod.isLocalProxyActive(dir) };
    fs.writeFileSync(dir + '/local-proxy-active.json', JSON.stringify({ on: false }));
    const off = { was: mod.wasLocalProxyActive(dir), is: mod.isLocalProxyActive(dir) };
    fs.unlinkSync(dir + '/local-proxy-active.json');
    const missing = { was: mod.wasLocalProxyActive(dir), is: mod.isLocalProxyActive(dir) };
    const restore = methodBody(indexSrc, '  private restoreLocalProxyState(): void {');
    const appearAt = indexSrc.indexOf('.onAppear(() => {');
    const appearEnd = indexSrc.indexOf('})\n  }', appearAt);
    const appear = indexSrc.slice(appearAt, appearEnd);
    return {
      deadPid, samePid, off, missing,
      imported: indexSrc.indexOf('wasLocalProxyActive') >= 0 && indexSrc.indexOf("from '../common/LocalKernelActive'") >= 0,
      restoreGuards: restore.indexOf('!this.localProxyOnly') >= 0 && restore.indexOf('isVpnDesired(this.filesRoot())') >= 0 &&
        restore.indexOf('wasLocalProxyActive(this.filesRoot())') >= 0 && restore.indexOf('this.startLocalKernel();') >= 0,
      appearCallsRestore: appear.indexOf('this.restoreLocalProxyState();') >= 0
    };
  }, {
    deadPid: { was: true, is: false },
    samePid: { was: true, is: true },
    off: { was: false, is: false },
    missing: { was: false, is: false },
    imported: true, restoreGuards: true, appearCallsRestore: true
  });

  const keepAliveBody = methodBody(entrySrc, '  private async doStartKeepAlive(): Promise<void> {');
  await checkAsync('F39-9 长时任务陈旧标志可对账重建；启动失败会短重试', async () => {
    const calls = [];
    const env = { tasks: [], startFails: false };
    const backgroundTaskManager = {
      getAllContinuousTasks: async () => { calls.push('getAll'); return env.tasks; },
      startBackgroundRunning: async () => {
        calls.push('start');
        if (env.startFails) { throw new Error('start failed'); }
        return { continuousTaskId: 9, notificationId: 222 };
      },
      stopBackgroundRunning: async () => { calls.push('stop'); }
    };
    const src = 'export class Keeper {' + NL +
      'constructor(){ this.destroyed=false; this.userCancelledKeepAlive=false; this.foreground=false; this.lastCancelAt=0; this.keepAliveOn=true; this.continuousTaskId=7; this.continuousNotificationId=111; this.calls=[]; }' + NL +
      'needsBackground(){ return true; }' + NL +
      'logKeepAlive(s){ this.calls.push(s); }' + NL +
      'buildWantAgent(){ return Promise.resolve({}); }' + NL +
      'maybeRetryKeepAlive(){ this.calls.push("retry"); }' + NL +
      keepAliveBody + NL + '}';
    const { Keeper } = compiled(src, {
      backgroundTaskManager, hilog: { info: () => {}, warn: () => {} }, DOMAIN: 0, TAG: 't', BG_MODES: ['dataTransfer']
    });
    const k1 = new Keeper();
    await k1.doStartKeepAlive();
    const rebuilt = { calls: calls.slice(), on: k1.keepAliveOn, id: k1.continuousTaskId };
    calls.length = 0;
    env.tasks = [{ continuousTaskId: 7, notificationId: 111 }];
    const k2 = new Keeper();
    await k2.doStartKeepAlive();
    const adopted = { calls: calls.slice(), on: k2.keepAliveOn, id: k2.continuousTaskId };
    calls.length = 0;
    env.tasks = [];
    env.startFails = true;
    const k3 = new Keeper();
    await k3.doStartKeepAlive();
    const failed = { calls: calls.slice(), on: k3.keepAliveOn, retried: k3.calls.indexOf('retry') >= 0 };
    return { rebuilt, adopted, failed };
  }, {
    rebuilt: { calls: ['getAll', 'start'], on: true, id: 9 },
    adopted: { calls: ['getAll'], on: true, id: 7 },
    failed: { calls: ['getAll', 'start'], on: false, retried: true }
  });

  await checkAsync('F39-10 看门狗对新鲜 FAILED/STARTING 先 stop 再 start，stop 失败仍继续 start', async () => {
    const stopBody = methodBody(watchdogSrc, '  private startVpnExtension(dir: string, stopFirst: boolean = false): boolean {');
    const nowBody = methodBody(watchdogSrc, '  private startVpnNow(dir: string, want: Want): Promise<void> {');
    const env = { desired: true, stopFails: false };
    const calls = [];
    const logs = [];
    const src = 'export class W {' + NL + stopBody + NL + nowBody + NL + '}';
    const { W } = compiled(src, {
      vpnExtension: {
        stopVpnExtensionAbility: () => {
          calls.push('stop');
          return env.stopFails ? Promise.reject(new Error('gone')) : Promise.resolve();
        },
        startVpnExtensionAbility: () => { calls.push('start'); return Promise.resolve(); }
      },
      isVpnDesired: () => env.desired,
      watchdogLog: (d, t) => { logs.push(t); }
    });
    const w = new W();
    w.bundleName = () => 'com.x';
    calls.length = 0;
    w.startVpnExtension('/d', false);
    await new Promise(r => setTimeout(r, 5));
    const startOnly = calls.slice();
    calls.length = 0;
    w.startVpnExtension('/d', true);
    await new Promise(r => setTimeout(r, 5));
    const stopThenStart = calls.slice();
    calls.length = 0;
    env.stopFails = true;
    w.startVpnExtension('/d', true);
    await new Promise(r => setTimeout(r, 5));
    env.stopFails = false;
    const stopReject = calls.slice();
    env.desired = false;
    calls.length = 0;
    const offReturn = w.startVpnExtension('/d', true);
    await new Promise(r => setTimeout(r, 5));
    return { startOnly, stopThenStart, stopReject, offReturn, offCalls: calls.slice() };
  }, {
    startOnly: ['start'], stopThenStart: ['stop', 'start'], stopReject: ['stop', 'start'],
    offReturn: false, offCalls: []
  });

  await checkAsync('F39-11 writeVpnDesired 返回落盘结果；写失败时 stop 可 unlink 兜底', async () => {
    const baseIo = TC.fileIo();
    const dir = fs.mkdtempSync(path.join(tmpRoot, 'desired-'));
    let failWrites = false;
    const unlinked = [];
    const io = Object.assign({}, baseIo, {
      openSync: (p, flags) => {
        if (failWrites) { throw new Error('disk full'); }
        return baseIo.openSync(p, flags);
      },
      unlinkSync: (p) => { unlinked.push(p); return baseIo.unlinkSync(p); }
    });
    const vpnStateSrc = fs.readFileSync(path.join(R, 'common/VpnState.ets'), 'utf8');
    const mod = compiled(vpnStateSrc, { require: name => {
      if (name === '@kit.CoreFileKit') return { fileIo: io };
      if (name === './AsyncControl') return TC.loadAsyncControl(io);
      throw new Error('Unexpected import ' + name);
    } });
    const okOn = mod.writeVpnDesired(dir, true);
    const fileOn = JSON.parse(fs.readFileSync(dir + '/vpn-desired.json', 'utf8')).on;
    failWrites = true;
    const okOff = mod.writeVpnDesired(dir, false);
    const existsOff = fs.existsSync(dir + '/vpn-desired.json');
    const okOnFail = mod.writeVpnDesired(dir, true);
    return { okOn, fileOn, okOff, existsOff, unlinked: unlinked.length > 0, okOnFail };
  }, { okOn: true, fileOn: true, okOff: true, existsOff: false, unlinked: true, okOnFail: false });

  check('F39-12 旧会话在途统计/代理/用量/配置回调按 connGen 作废', () => {
    const stats = methodBody(vpnExtSrc, '  private statsTick(): void {');
    const proxies = methodBody(vpnExtSrc, '  private proxiesTick(): void {');
    const providers = methodBody(vpnExtSrc, '  private providersTick(): void {');
    const config = methodBody(vpnExtSrc, '  private clashConfigTick(): void {');
    return {
      stats: stats.includes('const gen: number = this.connGen;') && stats.includes('if (this.destroying || gen !== this.connGen) {'),
      proxies: proxies.includes('const gen: number = this.connGen;') && proxies.includes('gen !== this.connGen'),
      providers: providers.includes('const gen: number = this.connGen;') && providers.includes('gen !== this.connGen'),
      config: config.includes('const gen: number = this.connGen;') && config.includes('gen !== this.connGen')
    };
  }, { stats: true, proxies: true, providers: true, config: true });

  await checkAsync('F39-13 系统看门狗任务缺失检测：周期/链式都在才算在位', async () => {
    let works = [];
    const mod = compiled(watchdogWorkSrc, { require: name => {
      if (name === '@kit.BackgroundTasksKit') {
        return { workScheduler: { obtainAllWorks: async () => works, startWork: () => {}, stopWork: () => {} } };
      }
      if (name === './Resilience') return { watchdogLog: () => {}, WATCHDOG_WORK_ID: 4101, WATCHDOG_CYCLE_MS: 7200000 };
      throw new Error('Unexpected import ' + name);
    } });
    works = [{ workId: 4101 }, { workId: 4102 }];
    const both = await mod.verifyWatchdogWork();
    works = [];
    const none = await mod.verifyWatchdogWork();
    works = [{ workId: 4101 }];
    const onlyCycle = await mod.verifyWatchdogWork();
    return { both, none, onlyCycle,
      entryCalls: entrySrc.indexOf('verifyWatchdogWork') >= 0 && entrySrc.indexOf('watchdog work missing in system') >= 0 };
  }, { both: true, none: false, onlyCycle: false, entryCalls: true });

  await checkAsync('F39-14 长时任务队列单次操作有超时，挂起 Promise 不堵死后续操作', async () => {
    const queueBody = methodBody(entrySrc, '  private queueKeepAlive(op: () => Promise<void>): void {');
    const timeoutBody = methodBody(entrySrc, '  private withKeepAliveTimeout(op: Promise<void>): Promise<void> {');
    const src = 'export class Q {' + NL +
      'constructor(){ this.keepAliveChain=Promise.resolve(); this.logs=[]; }' + NL +
      'logKeepAlive(s){ this.logs.push(s); }' + NL +
      queueBody + NL + timeoutBody + NL + '}';
    const { Q } = compiled(src, {
      hilog: { info: () => {}, warn: () => {} }, DOMAIN: 0, TAG: 't', KEEPALIVE_OP_TIMEOUT_MS: 30,
      setTimeout, clearTimeout
    });
    const q = new Q();
    let secondRan = false;
    q.queueKeepAlive(() => new Promise(() => {}));
    q.queueKeepAlive(async () => { secondRan = true; });
    await new Promise(r => setTimeout(r, 80));
    const timedOut = q.logs.indexOf('keepalive op timeout') >= 0;
    let normalRan = false;
    q.queueKeepAlive(async () => { normalRan = true; });
    await new Promise(r => setTimeout(r, 20));
    return { timedOut, secondRan, normalRan };
  }, { timedOut: true, secondRan: true, normalRan: true });

  check('F39-15 重连预算损坏/未来时间戳 fail-closed；正常 5 次后耗尽', () => {
    const dir = fs.mkdtempSync(path.join(tmpRoot, 'budget-'));
    const io = TC.fileIo();
    const resSrc = fs.readFileSync(path.join(R, 'common/Resilience.ets'), 'utf8');
    const mod = compiled(resSrc, { require: name => {
      if (name === '@kit.CoreFileKit') return { fileIo: io };
      if (name === '@kit.PerformanceAnalysisKit') return { hilog: { warn: () => {} } };
      if (name === './AsyncControl') return TC.loadAsyncControl(io);
      throw new Error('Unexpected import ' + name);
    } });
    const path0 = dir + '/restart-budget-ui.json';
    fs.writeFileSync(path0, 'not-json');
    const corrupt = mod.consumeRestartBudget(dir, 'ui', 60000, 5, true);
    const corruptKept = fs.readFileSync(path0, 'utf8') === 'not-json';
    fs.unlinkSync(path0);
    const future = [Date.now() + 100000, Date.now() + 100001, Date.now() + 100002, Date.now() + 100003, Date.now() + 100004];
    fs.writeFileSync(path0, '[' + future.join(',') + ']');
    const futureRejected = mod.consumeRestartBudget(dir, 'ui', 60000, 5, true);
    fs.unlinkSync(path0);
    const results = [];
    for (let i = 0; i < 6; i++) {
      results.push(mod.consumeRestartBudget(dir, 'ui', 60000, 5, true));
    }
    return { corrupt, corruptKept, futureRejected, results };
  }, { corrupt: false, corruptKept: true, futureRejected: false, results: [true, true, true, true, true, false] });

  check('F39-16 UI 存活：VPN 模式不为检查/停止加载内核库，后台本机代理判活，陈旧 ui-bg 不冻结', () => {
    const startVpn = methodBody(indexSrc, '  private startVpn(auto: boolean = false, fallback: boolean = true): void {');
    const stopKernel = methodBody(indexSrc, '  private async stopKernel(): Promise<void> {');
    const trim = methodBody(indexSrc, '  private trimLogsAfterStop(): void {');
    const stopTunnel = methodBody(indexSrc, '  private stopTunnelThenStart(next: () => void): void {');
    const resume = methodBody(indexSrc, '  private resumeUiPolls(): void {');
    const ensure = methodBody(indexSrc, '  private ensureLayout(): void {');
    const pageShow = methodBody(indexSrc, '  onPageShow(): void {');
    const showKick = methodBody(indexSrc, '  private onPageShowVpnKick(): void {');
    const restore = methodBody(indexSrc, '  private restoreVpnState(): void {');
    const about = methodBody(indexSrc, '  aboutToAppear(): void {');
    const disappear = methodBody(indexSrc, '  aboutToDisappear(): void {');
    const ctxDir = methodBody(indexSrc, '  private ctxDir(): string {');
    const tick = methodBody(indexSrc, '  private tick(): void {');
    const desiredOrOn = methodBody(indexSrc, '  private vpnDesiredOrOn(): boolean {');
    const loadUsage = methodBody(indexSrc, '  private async loadSubUsage(): Promise<void> {');
    const reconcile = methodBody(entrySrc, '  private reconcileTailscaleBackground(): void {');
    const poll = entrySrc.match(/const BG_DESIRED_POLL_MAX: number = (\d+);/);
    return {
      reconcileGuard: reconcile.includes('if (!this.keepAliveOn)'),
      startVpnGuard: startVpn.includes('if (this.running && this.localProxyOnly) {'),
      stopKernelCached: stopKernel.includes('cachedUiKernelApi(this.activeKernel)'),
      trimCached: trim.includes('cachedUiKernelApi(this.activeKernel)'),
      stopTunnelGuard: stopTunnel.includes('if (this.running && this.localProxyOnly) {'),
      resumeNoLayout: !resume.includes('!this.layoutReady'),
      ensureCatchReady: ensure.lastIndexOf('this.layoutReady = true;') > ensure.indexOf('ensureLayout failed'),
      pageShowClear: pageShow.includes('setUiBackground(this.filesRoot(), false)'),
      uiBgRestore: tick.includes('ui-bg stale'),
      localGate: desiredOrOn.includes('if (this.localProxyOnly && this.running)'),
      localHeal: tick.includes('cachedUiKernelApi(this.activeKernel)') && tick.includes('local kernel died while running'),
      localGuards: showKick.includes('this.localProxyOnly') && restore.includes('this.localProxyOnly'),
      aboutGuard: about.includes('aboutToAppear failed'),
      disappearSession: disappear.includes('this.vpnSession++'),
      ctxGuarded: ctxDir.includes('ctxDir failed'),
      usageDisposed: loadUsage.includes('this.disposed || gen !== this.subUsageSeq'),
      pollWindow: poll !== null && Number(poll[1]) >= 45
    };
  }, {
    reconcileGuard: true, startVpnGuard: true, stopKernelCached: true, trimCached: true, stopTunnelGuard: true,
    resumeNoLayout: true, ensureCatchReady: true, pageShowClear: true, uiBgRestore: true,
    localGate: true, localHeal: true, localGuards: true, aboutGuard: true,
    disappearSession: true, ctxGuarded: true, usageDisposed: true, pollWindow: true
  });

  console.log('round39 audit: ' + passed + ' passed, ' + failed + ' failed');
  if (failed > 0) { console.log('FAILED: ' + failures.join(' | ')); process.exitCode = 1; }
})().catch(e => { console.error(e); process.exitCode = 1; });
