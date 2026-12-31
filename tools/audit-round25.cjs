'use strict';
// 第 25 轮回归（真机阶段）：WARP MASQUE 一键启动必须尊重「服务模式」。
// 真机复现：服务模式=本机代理时点 WARP MASQUE 启动，finishWarpMasque 直接 startVpn()，
// 状态栏出现 VPN、VPN 变为已启用，但服务页仍显示「本机代理」，前后矛盾；
// 且 25 秒连通性自检只认 vpnOn，本机代理路径直接跳过。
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

// 版本号会随轮次继续推进；本项只校验三处同步一致，具体版本号由当轮 audit-roundNN 固定。
const versionNameOf = (s) => (s.match(/versionName:\s*["']([^"']+)["']/) || [])[1];
const versionCodeOf = (s) => (s.match(/versionCode:\s*(\d+)/) || [])[1];
check('V25-1 三处版本号同步一致（1.1.9 起保持同步推进）', () => {
  const names = [versionNameOf(appJson), versionNameOf(profile), versionNameOf(signedBak)];
  const codes = [versionCodeOf(appJson), versionCodeOf(profile), versionCodeOf(signedBak)];
  return { sameName: names.every(v => v === names[0] && !!v), sameCode: codes.every(v => v === codes[0] && !!v) };
}, { sameName: true, sameCode: true });

// ---------------- WARP MASQUE 尊重服务模式 ----------------
const startSvc = methodBody(idx, 'private startWarpMasqueService(): void');
check('F25-1 startWarpMasqueService 按 localProxyOnly 分流（本机代理→startLocalKernel，否则→startVpn）', () => {
  const localAt = startSvc.indexOf('this.localProxyOnly');
  const localKernelAt = startSvc.indexOf('this.startLocalKernel()');
  const vpnAt = startSvc.indexOf('this.startVpn()');
  const watchAt = startSvc.indexOf('this.watchMasqueTunnel()');
  // if (localProxyOnly) { startLocalKernel } else { startVpn }
  return {
    hasDisposedGuard: startSvc.indexOf('this.disposed') >= 0,
    localBeforeKernel: localAt >= 0 && localKernelAt > localAt,
    kernelBeforeVpn: localKernelAt >= 0 && vpnAt > localKernelAt,
    watchAfterBranch: watchAt > vpnAt,
    disposesBeforeStart: startSvc.indexOf('this.disposed') < localAt
  };
}, { hasDisposedGuard: true, localBeforeKernel: true, kernelBeforeVpn: true, watchAfterBranch: true, disposesBeforeStart: true });

const finish = methodBody(idx, 'private finishWarpMasque(poll: WarpPoll): boolean');
check('F25-1 finishWarpMasque 两条启动分支都改走 startWarpMasqueService，不再直接 startVpn', () => {
  const starts = (finish.match(/this\.startWarpMasqueService\(\)/g) || []).length;
  const directVpn = /this\.startVpn\(\)/.test(finish);
  const directLocal = /this\.startLocalKernel\(\)/.test(finish);
  const deferBranch = finish.indexOf('this.warpDeferTimer = setTimeout(');
  const timerCall = deferBranch >= 0 ? finish.indexOf('this.startWarpMasqueService()', deferBranch) : -1;
  return { starts, directVpn, directLocal, timerCallAfterTimer: timerCall > deferBranch && deferBranch >= 0 };
}, { starts: 2, directVpn: false, directLocal: false, timerCallAfterTimer: true });

check('F25-1 延迟分支保留 disposed 检查（由 helper 统一承担）且 warpDeferTimer 先复位', () => {
  const deferAt = finish.indexOf('this.warpDeferTimer = setTimeout(');
  const resetAt = finish.indexOf('this.warpDeferTimer = -1;');
  const callAt = finish.indexOf('this.startWarpMasqueService();', resetAt);
  return { resetAfterTimer: resetAt > deferAt, callAfterReset: callAt > resetAt };
}, { resetAfterTimer: true, callAfterReset: true });

// ---------------- 本机代理 MASQUE 25 秒自检 ----------------
const watch = methodBody(idx, 'private watchMasqueTunnel(): void');
const localBranchAt = watch.indexOf('if (this.localProxyOnly) {');
const vpnBranchAt = watch.indexOf("proxies.json");
check('F25-2 watchMasqueTunnel 本机代理模式不再被 !vpnOn 提前 return', () => {
  const guardAt = watch.indexOf('const localActive: boolean = this.localProxyOnly && this.running');
  const earlyAt = watch.indexOf('if (!this.vpnOn && !localActive)');
  return {
    hasLocalActive: guardAt >= 0,
    guardBeforeEarly: guardAt >= 0 && earlyAt > guardAt,
    localBranchInsideTimer: localBranchAt > earlyAt,
    vpnBranchAfterLocal: vpnBranchAt > localBranchAt
  };
}, { hasLocalActive: true, guardBeforeEarly: true, localBranchInsideTimer: true, vpnBranchAfterLocal: true });

check('F25-2 本机代理自检走本机 mixed 代理发真实请求，不用必然 404 的 endpoint testDelay', () => {
  const rawSlice = localBranchAt >= 0 ? watch.slice(localBranchAt, watch.indexOf('// VPN 模式下内核跑在扩展进程', localBranchAt)) : '';
  // 注释里会解释为什么不用 testDelay('warp')，断言只看真实代码
  const localSlice = rawSlice.replace(/^\s*\/\/[^\n]*$/gm, '');
  return {
    usesProxyFetch: localSlice.indexOf("this.proxyFetch('https://www.gstatic.com/generate_204', 10000)") >= 0,
    checksLocalModeAgain: localSlice.indexOf('gen !== this.warpTunnelGen || !this.localProxyOnly || !this.running') >= 0,
    marksOk: localSlice.indexOf('this.warpTunnelOk = true') >= 0,
    marksFail: localSlice.indexOf('this.warpTunnelOk = false') >= 0,
    noEndpointDelay: localSlice.indexOf("testDelay('warp')") < 0
  };
}, { usesProxyFetch: true, checksLocalModeAgain: true, marksOk: true, marksFail: true, noEndpointDelay: true });

check('F25-2 proxyOptions 本机模式通过 127.0.0.1:this.localProxyPort 出站（默认 7890，proxyFetch 可达 WARP）', () => {
  const optsStart = idx.indexOf('private proxyOptions(timeoutMs: number): http.HttpRequestOptions');
  const opts = idx.slice(optsStart, idx.indexOf('private http3Options', optsStart));
  return {
    setsProxyWhenNotVpn: /if \(!this\.vpnOn\)\s*\{\s*\/\/[^\n]*\n\s*opts\.usingProxy = \{ host: '127\.0\.0\.1', port: this\.localProxyPort/.test(opts),
    vpnNoProxy: opts.indexOf('this.vpnOn') >= 0
  };
}, { setsProxyWhenNotVpn: true, vpnNoProxy: true });

check('F25-2 WarpToolRow 在 UI 表达式里直接读取状态：本机代理运行显示「MASQUE 443 运行中」且能实时刷新', () => {
  const row = methodBody(idx, 'WarpToolRow() {');
  const runAt = row.indexOf('if (this.vpnOn || (this.localProxyOnly && this.running))');
  const masqueRunAt = row.indexOf("'MASQUE 443 运行中'");
  const wireRunAt = row.indexOf("'WireGuard 运行中'");
  const codeOnly = idx.replace(/\/\*[\s\S]*?\*\//g, '').replace(/^\s*\/\/.*$/gm, '');
  return {
    directLocalActive: runAt >= 0,
    runningText: masqueRunAt > runAt && wireRunAt > runAt,
    startingStillBranch: row.indexOf('} else if (this.starting) {') > runAt,
    stoppedStillFallback: row.indexOf("'MASQUE 443 已停止'") > 0,
    readsTunnelOkDirectly: row.indexOf('this.warpTunnelOk ?') > 0,
    noStaleMethodCall: !/warpToolHint\(\)/.test(codeOnly),
    usedInToolsPage: codeOnly.indexOf('this.WarpToolRow()') >= 0,
    oldToolRowCallRemoved: codeOnly.indexOf("'WARP 一键出站', 7, this.warpToolHint()") < 0
  };
}, {
  directLocalActive: true, runningText: true, startingStillBranch: true, stoppedStillFallback: true,
  readsTunnelOkDirectly: true, noStaleMethodCall: true, usedInToolsPage: true, oldToolRowCallRemoved: true
});

check('F25-2 VPN 分支原有属性/流量自检逻辑保留', () => {
  const vpnSlice = vpnBranchAt >= 0 ? watch.slice(vpnBranchAt) : '';
  return {
    readsProxies: vpnSlice.indexOf("dir + '/proxies.json'") >= 0,
    readsTraffic: vpnSlice.indexOf("dir + '/traffic.json'") >= 0,
    looksWarp: vpnSlice.indexOf("snap.nodes[i].name === 'warp'") >= 0,
    timeoutPreserved: /}, 25000\);/.test(watch)
  };
}, { readsProxies: true, readsTraffic: true, looksWarp: true, timeoutPreserved: true });

// ---------------- 现有模式切换保护回归 ----------------
check('F25-3 运行中禁止切换服务模式（保持既有守卫）', () => {
  const blockAt = idx.indexOf("action === 'serviceMode'");
  const block = idx.slice(blockAt, idx.indexOf("action ===", blockAt + 20));
  return {
    hasModePrompt: block.indexOf("this.LiveValueRow('服务模式'") >= 0 || idx.indexOf("this.LiveValueRow('服务模式'") >= 0,
    guardInServiceMode: block.indexOf('请先停止服务再切换模式') >= 0,
    localBranchGuard: block.indexOf('localProxyOnly') >= 0
  };
}, { hasModePrompt: true, guardInServiceMode: true, localBranchGuard: true });

check('F25-4 startWarpMasque 注册前先停现有隧道（原有行为保留）', () => {
  const start = methodBody(idx, 'private startWarpMasque(): void');
  return {
    checksBusy: start.indexOf('if (this.vpnOn || this.starting || this.running)') >= 0,
    stopsBeforeGenerate: start.indexOf('this.stopTunnelThenStart(() => {') >= 0 && start.indexOf('this.stopTunnelThenStart(() => {') < start.indexOf('this.kb().sbWarpGenerateMasque()'),
    validatesNameEarly: start.indexOf("resolveWarpConfigName(this.warpName, this.warpMasqueName) === ''") >= 0
  };
}, { checksBusy: true, stopsBeforeGenerate: true, validatesNameEarly: true });

console.log('ROUND25 passed=' + passed + ' failed=' + failed);
if (failed > 0) {
  console.log('FAILED: ' + failures.join(' | '));
  process.exit(1);
}