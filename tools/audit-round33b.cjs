'use strict';
// 第 33 轮补充修复回归（真机复现「预算满 → 冷却到期重试被预算再次拒绝 → 冷却升级 60→120→300s → VPN 静默关闭 8 分钟」）：
// S33B-1 静态：vpnProbePending 字段；handleVpnLost 探测重连短路 + 到期清冷却；restoreVpnState 冷却退避替代永久拒绝；
//        onPageShowVpnKick 置探测标记并在 vpnOn=false 时走 restore；前台 tick 每 2s 自动 restore；
// B33B-1 handleVpnLost 行为：预算耗尽 + 冷却到期 → 仍放行一次探测重连（不再被预算打回冷却）；
// B33B-2 探测重连是一次性的：失败后再次掉线仍受预算/连试上限约束，进入更长的冷却（step 1→2）；
// B33B-3 restoreVpnState 行为：预算耗尽 → 进冷却（60s）而非永久拒绝；冷却期内静默；到期放行一次恢复（不被预算拦）；
// B33B-4 onPageShowVpnKick：vpnOn=true 冷却中 → 清冷却 + 置探测标记；vpnOn=false 冷却中 → 清冷却 + 置标记 + 调 restore。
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

  const lostBody = methodBody(index, '  private handleVpnLost(): void {');
  const beginRestartBody = methodBody(index, '  private beginVpnRestartAfterLoss(): void {');
  const restoreBody = methodBody(index, '  private restoreVpnState(): void {');
  const kickBody = methodBody(index, '  private onPageShowVpnKick(): void {');
  const tickBody = methodBody(index, '  private tick(): void {');

  // ---------------- 版本号 ----------------
  check('V33B-1 版本号提升到 1.1.22 / 1000032（三处同步）', () => ({
    appCode: /versionCode:\s*1000032\b/.test(appJson),
    appName: /versionName:\s*"1\.1\.22"/.test(appJson),
    profileCode: /versionCode:\s*1000032\b/.test(profile),
    profileName: /versionName:\s*'1\.1\.22'/.test(profile),
    signedCode: /versionCode:\s*1000032\b/.test(signedBak),
    signedName: /versionName:\s*'1\.1\.22'/.test(signedBak)
  }), { appCode: true, appName: true, profileCode: true, profileName: true, signedCode: true, signedName: true });

  // ---------------- 静态 ----------------
  check('S33B-1 静态：探测重连标记 + 冷却到期清冷却 + restore 冷却退避 + 前台 tick 自动恢复', () => {
    const capIf = lostBody.indexOf('if (!probeRetry && (this.vpnRestartCount >= 3 || !this.vpnRestartAllowed())) {');
    const probeCalc = lostBody.indexOf('const cooldownExpired: boolean = this.vpnCooldownUntil > 0;');
    const flagOff = lostBody.indexOf('this.vpnProbePending = false;');
    return {
      field: /private vpnProbePending:\s*boolean\s*=\s*false;/.test(index),
      lostProbeCalc: probeCalc >= 0 && flagOff > probeCalc && capIf > flagOff,
      lostClearCooldown: lostBody.indexOf('this.vpnCooldownUntil = 0;') >= 0 &&
        lostBody.indexOf('this.vpnRestartCount = 0;') >= 0,
      lostProbeRetry: lostBody.indexOf('const probeRetry: boolean = cooldownExpired || this.vpnProbePending;') >= 0,
      kickSetsProbe: kickBody.indexOf('this.vpnProbePending = true;') >= 0,
      kickRestoreWhenOff: kickBody.indexOf('if (!this.vpnOn && !this.running && !this.starting && !this.resumePending && isVpnDesired(this.filesRoot())) {') >= 0 &&
        kickBody.indexOf('this.restoreVpnState();') >= 0,
      restoreProbe: restoreBody.indexOf('let probeRetry: boolean = this.vpnProbePending;') >= 0 &&
        restoreBody.indexOf('this.vpnProbePending = false;') >= 0 &&
        restoreBody.indexOf('if (!probeRetry && !this.vpnRestartAllowed()) {') >= 0,
      restoreCooldown: restoreBody.indexOf('this.vpnCooldownUntil > 0 && now < this.vpnCooldownUntil') >= 0 &&
        restoreBody.indexOf("'restore cooldown ' + cooldownMs + 'ms (step='") >= 0 &&
        restoreBody.indexOf("'连接中断，' + Math.round(cooldownMs / 1000) + ' 秒后自动重试…'") >= 0,
      restoreProbeOnExpiry: restoreBody.indexOf('probeRetry = true;') >= 0 &&
        restoreBody.indexOf('this.vpnCooldownUntil = 0;') >= 0,
      noGiveUp: index.indexOf("serviceMsg = 'VPN 反复退出，已暂停自动恢复，请手动开启'") < 0,
      fgTickRestore: tickBody.indexOf('if (!this.vpnOn && !this.starting && !this.vpnStarting && !this.resumePending &&') >= 0 &&
        tickBody.indexOf('this.tickCount === 0 && isVpnDesired(this.filesRoot())') >= 0 &&
        tickBody.indexOf('this.restoreVpnState();') >= 0
    };
  }, {
    field: true, lostProbeCalc: true, lostClearCooldown: true, lostProbeRetry: true, kickSetsProbe: true,
    kickRestoreWhenOff: true, restoreProbe: true, restoreCooldown: true, restoreProbeOnExpiry: true,
    noGiveUp: true, fgTickRestore: true
  });

  // ---------------- B33B-1 handleVpnLost 行为 ----------------
  function makeLost(budgetFn) {
    const logs = [];
    const timers = [];
    const stops = [];
    const { Page } = compiled('export class Page {\n' + lostBody + '\n' + beginRestartBody + '\n}', {
      readVpnState: () => null,
      VPN_PHASE_STARTING: 'starting',
      vpnExtension: { stopVpnExtensionAbility: () => { stops.push(1); return Promise.resolve(); } },
      toast: () => {},
      setTimeout: (fn, ms) => { timers.push({ fn, ms }); return timers.length; }
    });
    const p = Object.assign(new Page(), {
      vpnOn: true, vpnRestarting: false, vpnCooldownUntil: 0, vpnCooldownStep: 1, vpnRestartAt: 0,
      vpnRestartCount: 0, vpnLostCount: 2, starting: false, statusText: '连接中断，60 秒后自动重试…', serviceMsg: '',
      vpnProbePending: false,
      vpnRestartTimer: -1, vpnStartedAt: 0,
      renderGate: { active: false },
      logWatchdog: (t) => { logs.push(t); },
      syncWatchdog: () => {},
      vpnWant: () => ({ bundleName: 'x', abilityName: 'VpnExtAbility' }),
      vpnRestartAllowed: budgetFn,
      ctxDir: () => '/x',
      startVpn: () => {}
    });
    return { p, logs, timers, stops };
  }

  await checkAsync('B33B-1 预算耗尽 + 冷却到期 → 仍放行一次探测重连，不再被预算打回冷却', async () => {
    let budgetCalls = 0;
    const t = makeLost(() => { budgetCalls++; return false; });
    Object.assign(t.p, { vpnCooldownUntil: Date.now() - 1, vpnCooldownStep: 1, vpnRestartCount: 0, vpnLostCount: 0 });
    t.p.handleVpnLost();
    return {
      count: t.p.vpnRestartCount, restarting: t.p.vpnRestarting, starting: t.p.starting,
      cooldownUntil: t.p.vpnCooldownUntil, step: t.p.vpnCooldownStep, probe: t.p.vpnProbePending,
      statusText: t.p.statusText, timerMs: t.timers.length ? t.timers[0].ms : -1,
      budgetCalls, log: t.logs[t.logs.length - 1], stops: t.stops.length
    };
  }, {
    count: 1, restarting: true, starting: true, cooldownUntil: 0, step: 1, probe: false,
    statusText: '重连中…', timerMs: 400,
    budgetCalls: 0, log: 'vpn lost: restart extension (count=1, lostCount=0)', stops: 1
  });

  await checkAsync('B33B-2 探测重连是一次性的：失败后再次掉线仍受预算约束，进入更长冷却（step 1→2，30s）', async () => {
    let budget = false;
    let budgetCalls = 0;
    const t = makeLost(() => { budgetCalls++; return budget; });
    Object.assign(t.p, { vpnCooldownUntil: Date.now() - 1, vpnCooldownStep: 1, vpnRestartCount: 0, vpnLostCount: 0 });
    t.p.handleVpnLost();                    // 探测重连（放行）
    // 模拟 400ms 定时器跑完、扩展再次被杀：15s 守卫时间已过
    t.p.vpnRestarting = false; t.p.vpnOn = true; t.p.vpnCooldownUntil = 0; t.p.vpnRestartAt = Date.now() - 20000;
    t.p.vpnLostCount = 0;
    t.p.handleVpnLost();                    // 再次掉线：预算仍满，进冷却 step=2
    return {
      step: t.p.vpnCooldownStep, count: t.p.vpnRestartCount, vpnOn: t.p.vpnOn, probe: t.p.vpnProbePending,
      cooldownMin: Math.round((t.p.vpnCooldownUntil - Date.now()) / 1000), statusText: t.p.statusText,
      budgetCalls, lastLog: t.logs[t.logs.length - 1]
    };
  }, {
    step: 2, count: 0, vpnOn: true, probe: false, cooldownMin: 30,
    statusText: '连接中断，30 秒后自动重试…', budgetCalls: 1,
    lastLog: 'ui restart cooldown 30000ms (step=2), keep background watching, will retry'
  });

  // ---------------- B33B-3 restoreVpnState 行为 ----------------
  function makeRestore(budgetFn) {
    const logs = [];
    const resumes = [];
    const stops = [];
    const { Page } = compiled('export class Page {\n' + restoreBody + '\n}', {
      readVpnState: () => null,
      isVpnDesired: () => true,
      vpnClashApiBase: () => '',
      readClashSecret: () => '',
      VPN_PHASE_RUNNING: 'running',
      VPN_PHASE_STARTING: 'starting',
      vpnExtension: { stopVpnExtensionAbility: () => { stops.push(1); return Promise.resolve(); } },
      setTimeout: (fn, ms) => { resumes.push({ fn, ms }); return resumes.length; },
      clearTimeout: () => {}
    });
    const p = Object.assign(new Page(), {
      vpnOn: false, resumePending: false, vpnStarting: false, starting: false,
      vpnCooldownUntil: 0, vpnCooldownStep: 0, vpnRestartCount: 0, vpnProbePending: false,
      vpnResumeTimer: -1, vpnStartedAt: 0, apiBase: '', statusText: '', serviceMsg: '',
      api: { setBase: () => {}, setSecret: () => {} },
      logWatchdog: (t) => { logs.push(t); },
      filesRoot: () => '/x',
      ctxDir: () => '/x',
      vpnRestartAllowed: budgetFn,
      vpnWant: () => ({}),
      startVpn: () => {}
    });
    return { p, logs, resumes, stops };
  }

  await checkAsync('B33B-3 restoreVpnState：预算耗尽 → 进冷却退避（15s）而非永久拒绝；冷却期内静默；到期放行探测恢复', async () => {
    let budgetCalls = 0;
    const t = makeRestore(() => { budgetCalls++; return false; });
    t.p.restoreVpnState();
    const denied = {
      cooldownSec: Math.round((t.p.vpnCooldownUntil - Date.now()) / 1000),
      step: t.p.vpnCooldownStep, starting: t.p.starting, resumePending: t.p.resumePending,
      statusText: t.p.statusText, serviceMsg: t.p.serviceMsg,
      log: t.logs[0], timers: t.resumes.length, budgetCalls
    };
    // 冷却期内再次进入：不改状态、不扣预算、不挂定时器
    const snap = JSON.stringify([t.p.vpnCooldownUntil, t.p.vpnCooldownStep, t.logs.length, budgetCalls, t.resumes.length]);
    t.p.restoreVpnState();
    const duringNoop = JSON.stringify([t.p.vpnCooldownUntil, t.p.vpnCooldownStep, t.logs.length, budgetCalls, t.resumes.length]) === snap;
    // 冷却到期：放行一次探测恢复（即使预算仍不允许）
    t.p.vpnCooldownUntil = Date.now() - 1;
    t.p.restoreVpnState();
    const probe = {
      cooldownUntil: t.p.vpnCooldownUntil, starting: t.p.starting, resumePending: t.p.resumePending,
      timers: t.resumes.length, timerSec: t.resumes.length ? t.resumes[0].ms / 1000 : -1,
      statusText: t.p.statusText, budgetCalls
    };
    return { denied, duringNoop, probe };
  }, {
    denied: {
      cooldownSec: 15, step: 1, starting: false, resumePending: false,
      statusText: '连接中断，15 秒后自动重试…', serviceMsg: 'VPN 反复退出（多为后台内存压力），稍后自动重试',
      log: 'restore cooldown 15000ms (step=1), will retry', timers: 0, budgetCalls: 1
    },
    duringNoop: true,
    probe: { cooldownUntil: 0, starting: true, resumePending: true, timers: 1, timerSec: 1, statusText: '启动中…', budgetCalls: 1 }
  });

  // ---------------- B33B-4 onPageShowVpnKick 行为 ----------------
  await checkAsync('B33B-4 onPageShowVpnKick：冷却中 vpnOn=true → 清冷却+置探测标记；vpnOn=false → 同时走 restore', async () => {
    const logs = [];
    let restores = 0;
    const { Page } = compiled('export class Page {\n' + kickBody + '\n}', {
      isVpnDesired: () => true
    });
    const mk = () => Object.assign(new Page(), {
      disposed: false, vpnCooldownUntil: 0, vpnProbePending: false, vpnLostCount: 3,
      vpnOn: true, running: true, starting: false, resumePending: false,
      filesRoot: () => '/x',
      logWatchdog: (t) => { logs.push(t); },
      restoreVpnState: () => { restores++; }
    });
    const a = mk(); a.vpnCooldownUntil = Date.now() + 50000;
    a.onPageShowVpnKick();
    const onCooling = { cooldownUntil: a.vpnCooldownUntil, probe: a.vpnProbePending, lost: a.vpnLostCount, restores };
    const b = mk(); b.vpnOn = false; b.running = false; b.vpnCooldownUntil = Date.now() + 50000;
    b.onPageShowVpnKick();
    const offCooling = { cooldownUntil: b.vpnCooldownUntil, probe: b.vpnProbePending, lost: b.vpnLostCount, restores };
    const c = mk(); c.vpnOn = false; c.running = false; restores = 0;
    c.onPageShowVpnKick();
    const offNormal = { cooldownUntil: c.vpnCooldownUntil, probe: c.vpnProbePending, restores };
    return { onCooling, offCooling, offNormal };
  }, {
    onCooling: { cooldownUntil: 0, probe: true, lost: 0, restores: 0 },
    offCooling: { cooldownUntil: 0, probe: true, lost: 0, restores: 1 },
    offNormal: { cooldownUntil: 0, probe: false, restores: 1 }
  });

  console.log('\nround33b audit: ' + passed + ' passed, ' + failed + ' failed');
  if (failed > 0) {
    console.log('FAILED: ' + failures.join(' | '));
    process.exit(1);
  }
})();