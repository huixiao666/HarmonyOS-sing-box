'use strict';
// 第 32 轮回归（真机复现「后台多应用 → :vpn 扩展被系统 LowMemoryKill 连杀 → 界面放弃后 VPN 一直关」）：
// F32-1 连续重连到上限后不再永久放弃（旧：vpnOn=false 停止后台判活），改为冷却退避 60s→120s→300s，
//       期间保持 vpnOn=true 继续后台判活，冷却到期自动再试（仍受 10 分钟 5 次持久化预算约束）。
// F32-2 回到前台 onPageShow 踢一下恢复链路：清冷却 / vpnOn=false 但 desired=true 时走 restoreVpnState。
// F32-3 后台 tick 门禁由 vpnOn 扩为 vpnDesiredOrOn()；vpnOn=false 但 desired=true 时每 ~15 秒尝试 restore；
//       自动重连/启动结果写 watchdog.log（vpn lost / start accepted / start failed）。
const fs = require('node:fs');
const path = require('node:path');
const { compiled } = require('./tailscale-test-support.cjs');

const ROOT = path.resolve(__dirname, '..');
const R = path.join(ROOT, 'harmony/Demo/entry/src/main/ets');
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
  check('V32-1 版本号提升到 1.1.22 / 1000032（三处同步）', () => ({
    appCode: /versionCode:\s*1000032\b/.test(appJson),
    appName: /versionName:\s*"1\.1\.22"/.test(appJson),
    profileCode: /versionCode:\s*1000032\b/.test(profile),
    profileName: /versionName:\s*'1\.1\.22'/.test(profile),
    signedCode: /versionCode:\s*1000032\b/.test(signedBak),
    signedName: /versionName:\s*'1\.1\.22'/.test(signedBak)
  }), { appCode: true, appName: true, profileCode: true, profileName: true, signedCode: true, signedName: true });

  // ---------------- F32-1 冷却退避代替永久放弃 ----------------
  const lostBody = methodBody(index, '  private handleVpnLost(): void {');
  const beginRestartBody = methodBody(index, '  private beginVpnRestartAfterLoss(): void {');
  const showBody = methodBody(index, '  onPageShow(): void {');
  const kickBody = methodBody(index, '  private onPageShowVpnKick(): void {');
  const desiredOnBody = methodBody(index, '  private vpnDesiredOrOn(): boolean {');
  const tickBody = methodBody(index, '  private tick(): void {');
  const applyPhaseBody = methodBody(index, '  private applyVpnPhase(info: VpnStateInfo, now: number): void {');
  const startVpnBody = methodBody(index, '  private startVpn(auto: boolean = false, fallback: boolean = true): void {');
  const hiddenBody = methodBody(index, '  private enterPageHidden(): void {');

  check('F32-1a handleVpnLost 不再永久放弃：冷却字段 + 15s→30s→60s 退避 + 可观测日志', () => {
    // 第 33 轮补充修复后冷却分支入口多了探测重试短路（!probeRetry && ...），定位到同一条 if 的分支体
    const capStart = (() => {
      const withProbe = lostBody.indexOf('if (!probeRetry && (this.vpnRestartCount >= 3 || !this.vpnRestartAllowed())) {');
      return withProbe >= 0 ? withProbe : lostBody.indexOf('if (this.vpnRestartCount >= 3 || !this.vpnRestartAllowed()) {');
    })();
    const capBlock = lostBody.slice(capStart, lostBody.indexOf('this.vpnRestartCount++;'));
    return {
      cooldownFields: /private vpnCooldownUntil:\s*number\s*=\s*0;/.test(index) &&
        /private vpnCooldownStep:\s*number\s*=\s*0;/.test(index),
      cooldownGuard: lostBody.indexOf('if (now < this.vpnCooldownUntil)') >= 0,
      capNoVpnOff: capBlock.indexOf('this.vpnOn = false') < 0,
      capNoGiveUpText: capBlock.indexOf('已暂停自动重连') < 0 && capBlock.indexOf('ui gave up restart') < 0,
      capSteps: capBlock.indexOf('this.vpnCooldownStep < 3 ? this.vpnCooldownStep + 1 : 3') >= 0 &&
        capBlock.indexOf('15000') >= 0 && capBlock.indexOf('30000') >= 0 && capBlock.indexOf('60000') >= 0,
      capKeepsWatching: capBlock.indexOf('this.vpnOn = false') < 0 && capBlock.indexOf('vpnCooldownUntil = now + cooldownMs') >= 0,
      capLogs: capBlock.indexOf("'ui restart cooldown '") >= 0,
      capToastForegroundOnly: capBlock.indexOf('if (this.renderGate.active)') >= 0,
      restartLog: lostBody.indexOf("'vpn lost: restart extension (count='") >= 0,
      startLogs: startVpnBody.indexOf("'vpn extension start accepted (auto='") >= 0 &&
        startVpnBody.indexOf("'vpn extension start failed (auto='") >= 0,
      phaseResetsCooldown: applyPhaseBody.indexOf('this.vpnCooldownStep = 0;') >= 0 &&
        applyPhaseBody.indexOf('this.vpnCooldownUntil = 0;') >= 0,
      manualResetsCooldown: startVpnBody.indexOf('this.vpnCooldownStep = 0;') >= 0 &&
        startVpnBody.indexOf('this.vpnCooldownUntil = 0;') >= 0
    };
  }, {
    cooldownFields: true, cooldownGuard: true, capNoVpnOff: true, capNoGiveUpText: true, capSteps: true,
    capKeepsWatching: true, capLogs: true, capToastForegroundOnly: true, restartLog: true,
    startLogs: true, phaseResetsCooldown: true, manualResetsCooldown: true
  });

  await checkAsync('F32-1b 冷却状态机：到上限→保持 vpnOn=true 进冷却 15s；冷却期内静默；到期后按预算再次重连', async () => {
    const logs = [];
    const toasts = [];
    const timers = [];
    const stops = [];
    const starts = [];
    const { Page } = compiled('export class Page {\n' + lostBody + '\n' + beginRestartBody + '\n}', {
      readVpnState: () => null,
      VPN_PHASE_STARTING: 'starting',
      vpnExtension: { stopVpnExtensionAbility: () => { stops.push(1); return Promise.resolve(); } },
      toast: (m) => { toasts.push(m); },
      setTimeout: (fn, ms) => { timers.push({ fn, ms }); return timers.length; }
    });
    let allowBudget = true;
    const p = Object.assign(new Page(), {
      vpnOn: true, vpnRestarting: false, vpnCooldownUntil: 0, vpnCooldownStep: 0, vpnRestartAt: 0,
      vpnRestartCount: 3, vpnLostCount: 5, starting: true, statusText: '', serviceMsg: '',
      vpnRestartTimer: -1, vpnStartedAt: 0,
      renderGate: { active: false },
      logWatchdog: (t) => { logs.push(t); },
      syncWatchdog: () => {},
      vpnWant: () => ({ bundleName: 'x', abilityName: 'VpnExtAbility' }),
      vpnRestartAllowed: () => allowBudget,
      ctxDir: () => '/x',
      startVpn: (a, f) => { starts.push({ a, f }); }
    });
    p.handleVpnLost();
    const inCooldown = {
      vpnOn: p.vpnOn, step: p.vpnCooldownStep, count: p.vpnRestartCount, lostCount: p.vpnLostCount,
      starting: p.starting, statusText: p.statusText, serviceMsg: p.serviceMsg,
      cooldownIn60s: p.vpnCooldownUntil - Date.now() > 13500 && p.vpnCooldownUntil - Date.now() <= 15000,
      log: logs[0], toasts: toasts.length, stops: stops.length
    };
    // 冷却期内再次触发：静默返回，不再重复扣预算 / 改状态
    const before = JSON.stringify([p.vpnCooldownStep, p.vpnRestartCount, p.statusText, logs.length]);
    p.handleVpnLost();
    const duringCooldownNoop = JSON.stringify([p.vpnCooldownStep, p.vpnRestartCount, p.statusText, logs.length]) === before;
    // 冷却到期：允许预算 → 进入重连（count=1, restarting=true, 400ms 定时器）
    p.vpnCooldownUntil = Date.now() - 1;
    p.vpnRestartAt = 0;
    p.vpnLostCount = 0;
    p.handleVpnLost();
    const afterCooldown = {
      count: p.vpnRestartCount, restarting: p.vpnRestarting, starting: p.starting,
      statusText: p.statusText, timerMs: timers.length ? timers[0].ms : -1,
      log: logs[logs.length - 1]
    };
    // 执行 400ms 定时器回调：走 startVpn(true,false)
    timers[0].fn();
    const afterTimer = { restarting: p.vpnRestarting, vpnOn: p.vpnOn, starting: p.starting, starts: JSON.stringify(starts) };
    return { inCooldown, duringCooldownNoop, afterCooldown, afterTimer };
  }, {
    inCooldown: {
      vpnOn: true, step: 1, count: 0, lostCount: 0, starting: false, statusText: '连接中断，15 秒后自动重试…',
      serviceMsg: 'VPN 扩展被系统反复回收（多为后台内存压力），稍后自动重试',
      cooldownIn60s: true, log: 'ui restart cooldown 15000ms (step=1), keep background watching, will retry',
      toasts: 0, stops: 1
    },
    duringCooldownNoop: true,
    afterCooldown: {
      count: 1, restarting: true, starting: true, statusText: '重连中…', timerMs: 400,
      log: 'vpn lost: restart extension (count=1, lostCount=0)'
    },
    afterTimer: { restarting: false, vpnOn: false, starting: false, starts: '[{"a":true,"f":false}]' }
  });

  await checkAsync('F32-1c 冷却退避分级与预算耗尽：step 1→2→3→3（15s/30s/60s/60s）；预算不允许也只进冷却不重连', async () => {
    const logs = [];
    const timers = [];
    const { Page } = compiled('export class Page {\n' + lostBody + '\n' + beginRestartBody + '\n}', {
      readVpnState: () => null,
      VPN_PHASE_STARTING: 'starting',
      vpnExtension: { stopVpnExtensionAbility: () => Promise.resolve() },
      toast: () => {},
      setTimeout: (fn, ms) => { timers.push({ fn, ms }); return timers.length; }
    });
    let budget = true;
    const p = Object.assign(new Page(), {
      vpnOn: true, vpnRestarting: false, vpnCooldownUntil: 0, vpnCooldownStep: 0, vpnRestartAt: 0,
      vpnRestartCount: 3, vpnLostCount: 0, starting: false, statusText: '', serviceMsg: '',
      vpnRestartTimer: -1, vpnStartedAt: 0,
      renderGate: { active: true },
      logWatchdog: (t) => { logs.push(t); },
      syncWatchdog: () => {},
      vpnWant: () => ({}),
      vpnRestartAllowed: () => budget,
      ctxDir: () => '/x',
      startVpn: () => {}
    });
    const steps = [];
    for (let i = 0; i < 4; i++) {
      p.vpnRestartCount = 3;
      p.vpnCooldownUntil = 0;
      p.vpnRestartAt = 0;
      p.handleVpnLost();
      steps.push({ step: p.vpnCooldownStep, text: p.statusText });
    }
    // 预算耗尽（count=0 但 vpnRestartAllowed=false）：仍进冷却、不置 vpnOn=false、不启动重启
    budget = false;
    p.vpnCooldownStep = 0;
    p.vpnCooldownUntil = 0;
    p.vpnRestartCount = 0;
    p.vpnRestartAt = 0;
    p.vpnCooldownUntil = 0;
    p.vpnRestartAt = 1000;   // 让 now - vpnRestartAt 超过 15s 守卫
    p.handleVpnLost();
    return {
      steps,
      budgetExhausted: {
        step: p.vpnCooldownStep, vpnOn: p.vpnOn, restarting: p.vpnRestarting, timers: timers.length,
        log: logs[logs.length - 1]
      }
    };
  }, {
    steps: [
      { step: 1, text: '连接中断，15 秒后自动重试…' },
      { step: 2, text: '连接中断，30 秒后自动重试…' },
      { step: 3, text: '连接中断，60 秒后自动重试…' },
      { step: 3, text: '连接中断，60 秒后自动重试…' }
    ],
    budgetExhausted: {
      step: 1, vpnOn: true, restarting: false, timers: 0,
      log: 'ui restart cooldown 15000ms (step=1), keep background watching, will retry'
    }
  });

  // ---------------- F32-2 回前台 onPageShow 踢恢复链路 ----------------
  check('F32-2a onPageShow 末尾调用 onPageShowVpnKick；kick：冷却中→清冷却立即重试，desired 且未开→restoreVpnState', () => {
    const logs = [];
    let desired = true;
    const { Page } = compiled('export class Page {\n' + showBody + '\n' + kickBody + '\n}', {
      isVpnDesired: () => desired
    });
    const p = Object.assign(new Page(), {
      disposed: false, vpnCooldownUntil: 0, vpnLostCount: 4, vpnOn: true, running: false, starting: false,
      resumePending: false, gateResumes: 0, resumeCalls: 0, restoreCalls: 0,
      renderGate: { resume() { p.gateResumes++; } },
      resumeUiPolls() { p.resumeCalls++; },
      filesRoot: () => '/x',
      logWatchdog: (t) => { logs.push(t); },
      restoreVpnState() { p.restoreCalls++; }
    });
    // 情形 1：处于冷却期 → 清冷却 + 记日志；不再走 restore
    p.vpnCooldownUntil = Date.now() + 60000;
    p.onPageShow();
    const cool = { cooldown: p.vpnCooldownUntil, lostCount: p.vpnLostCount, restore: p.restoreCalls, log: logs[0] };
    // 情形 2：vpnOn=false、desired=true、无进行中的启动 → restoreVpnState
    p.vpnOn = false; p.running = false; p.starting = false; p.resumePending = false; desired = true;
    p.onPageShow();
    const needRestore = { restore: p.restoreCalls, log: logs[logs.length - 1] };
    // 情形 3：desired=false（用户主动停止）→ 不恢复
    p.vpnOn = false; desired = false;
    const logsBefore = logs.length;
    p.onPageShow();
    const stopped = { restore: p.restoreCalls, extraLogs: logs.length - logsBefore };
    // 情形 4：vpnOn=true 正常前台 → 只恢复渲染门/轮询，不额外动作
    p.vpnOn = true; desired = true;
    const before4 = logs.length;
    p.onPageShow();
    const normal = { gateResumes: p.gateResumes, resumeCalls: p.resumeCalls, extraLogs: logs.length - before4 };
    return { cool, needRestore, stopped, normal };
  }, {
    cool: { cooldown: 0, lostCount: 0, restore: 0, log: 'page show: clear restart cooldown, retry vpn now' },
    needRestore: { restore: 1, log: 'page show: vpn desired but off, restore vpn' },
    stopped: { restore: 1, extraLogs: 0 },
    normal: { gateResumes: 4, resumeCalls: 4, extraLogs: 0 }
  });

  // ---------------- F32-3 后台 tick 门禁与低频恢复 ----------------
  check('F32-3 后台看护门禁扩为 vpnDesiredOrOn；desired 但 vpnOn=false 时每 ~15s 尝试 restore', () => {
    const cbStart = index.indexOf('this.timerId = setInterval(() => {');
    const cb = cbStart >= 0 ? index.slice(cbStart, index.indexOf('}, 500);', cbStart)) : '';
    const bgBlock = tickBody.slice(tickBody.indexOf('if (!this.renderGate.active || this.disposed) {'),
      tickBody.indexOf('if (this.uiBg) {'));
    return {
      cbUsesDesiredOrOn: cb.indexOf('this.renderGate.active || this.vpnDesiredOrOn()') >= 0,
      desiredOnBody: desiredOnBody.indexOf('this.vpnOn || this.vpnStarting || this.starting') >= 0 &&
        desiredOnBody.indexOf('isVpnDesired(this.filesRoot())') >= 0,
      bgElseRestore: bgBlock.indexOf('} else if (!this.starting && !this.vpnStarting && !this.resumePending && isVpnDesired(this.filesRoot())) {') >= 0 &&
        bgBlock.indexOf('this.restoreVpnState();') >= 0,
      bgRecoverEvery30: bgBlock.indexOf('this.bgRecoverSeq = (this.bgRecoverSeq + 1) % 30;') >= 0 &&
        bgBlock.indexOf("'bg watch: vpn desired but off, try restore'") >= 0,
      bgRecoverField: /private bgRecoverSeq:\s*number\s*=\s*0;/.test(index),
      hiddenResetsRecover: hiddenBody.indexOf('this.bgRecoverSeq = 0;') >= 0,
      onVpnResetsRecover: bgBlock.indexOf('this.bgRecoverSeq = 0;') >= 0
    };
  }, {
    cbUsesDesiredOrOn: true, desiredOnBody: true, bgElseRestore: true, bgRecoverEvery30: true,
    bgRecoverField: true, hiddenResetsRecover: true, onVpnResetsRecover: true
  });

  console.log('\nround32 audit: ' + passed + ' passed, ' + failed + ' failed');
  if (failed > 0) {
    console.log('FAILED: ' + failures.join(' | '));
    process.exit(1);
  }
})();