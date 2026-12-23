'use strict';
// 第 26 轮回归（真机阶段）：内核目录切换状态同步、动态设置行刷新、VPN 回退/停止竞态、
// 网络质量测试取消并发、恢复出厂/设置加载默认值与健壮性、订阅删除回退。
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
check('V26-1 版本号保持同步（当前 1.1.14 / 1000030，三处一致）', () => ({
  appCode: /versionCode:\s*1000030\b/.test(appJson),
  appName: /versionName:\s*"1\.1\.20"/.test(appJson),
  profileCode: /versionCode:\s*1000030\b/.test(profile),
  profileName: /versionName:\s*'1\.1\.20'/.test(profile),
  signedCode: /versionCode:\s*1000030\b/.test(signedBak),
  signedName: /versionName:\s*'1\.1\.20'/.test(signedBak)
}), { appCode: true, appName: true, profileCode: true, profileName: true, signedCode: true, signedName: true });

// ---------------- F26-1 内核切换目录作用域同步 ----------------
const applyKernel = methodBody(idx, 'private applyKernel(next: string): void');
check('F26-1 applyKernel 切换后重载配置/订阅/用量/节点/面板/日志级别等目录作用域状态', () => {
  const loadAt = applyKernel.indexOf('this.loadUiSettings();');
  const refreshAt = applyKernel.indexOf('this.refreshConfigs();');
  return {
    hasLoadUi: loadAt >= 0,
    refreshAfterSettings: refreshAt > loadAt,
    reloadSubs: applyKernel.indexOf('this.subs = loadSubscriptions(this.ctxDir());') > refreshAt,
    clearsUsage: applyKernel.indexOf('this.subUsage = [];') > refreshAt && applyKernel.indexOf('this.subUsageLoaded = false;') > refreshAt,
    bumpsUsageSeq: applyKernel.indexOf('this.subUsageSeq++;') > refreshAt,
    clearsAutoTried: applyKernel.indexOf('this.subAutoTried = [];') > refreshAt,
    clearsActiveBeforeSub: applyKernel.indexOf("this.activeBeforeSub = '';") > refreshAt,
    loadNodeServers: applyKernel.indexOf('this.loadNodeServers();') > refreshAt,
    loadDash: applyKernel.indexOf('this.loadDash();') > refreshAt,
    kernelLogLevel: applyKernel.indexOf('this.kernelLogLevel = getKernelLogLevel(this.ctxDir());') > refreshAt,
    cancelsQuality: applyKernel.indexOf('this.qRunSeq = (this.qRunSeq ?? 0) + 1;') > refreshAt,
    noStaleRestartTip: applyKernel.indexOf('重启 App 后生效') < 0 && idx.indexOf('切换后需重启 App 生效') < 0,
    deferredCoreDisposedGuard: applyKernel.indexOf('if (!this.disposed)') > applyKernel.indexOf('setTimeout(')
  };
}, {
  hasLoadUi: true, refreshAfterSettings: true, reloadSubs: true, clearsUsage: true, bumpsUsageSeq: true,
  clearsAutoTried: true, clearsActiveBeforeSub: true, loadNodeServers: true, loadDash: true,
  kernelLogLevel: true, cancelsQuality: true, noStaleRestartTip: true, deferredCoreDisposedGuard: true
});

const openConfigList = methodBody(idx, 'private openConfigList(): void');
check('F26-1 openConfigList 始终从当前内核目录重载订阅账本（不再用 subs.length===0 跳过）', () => ({
  reloads: openConfigList.indexOf('this.subs = loadSubscriptions(this.ctxDir());') >= 0,
  noLengthSkip: openConfigList.indexOf('this.subs.length === 0') < 0
}), { reloads: true, noLengthSkip: true });

// ---------------- F26-2 动态值行直读 @State ----------------
const liveRow = methodBody(idx, 'LiveValueRow(label: string, kind: string, action: string)');
check('F26-2 LiveValueRow 在 UI 表达式里直接读取各动态 @State', () => {
  const states = ['this.appVersion', 'this.cacheText', 'this.updateSource', 'this.updateChannel', 'this.ghToken',
    'this.activeKernel', 'this.coreVersion', 'this.dataText', 'this.logSizeText', 'this.localProxyOnly', 'this.statusText', 'this.vpnOn'];
  const direct = states.every(s => new RegExp('Text\\([^\\n]*' + s.replace('.', '\\.')).test(liveRow));
  const delayDirect = liveRow.indexOf('Text(this.delayLabel(this.currentNodeDelay()))') >= 0;
  const calls = ['应用版本', '缓存大小', '更新来源', '更新通道', 'GitHub Token', '内核', '核心版本', '数据大小', '日志大小', '服务模式', '服务状态', '节点延迟']
    .every(label => idx.indexOf("this.LiveValueRow('" + label + "'") >= 0);
  const oldDynamicGone = ['应用版本', '缓存大小', '核心版本', '数据大小', '日志大小', '服务状态'].every(label =>
    idx.indexOf("this.SubValueRow('" + label + "'") < 0) &&
    idx.indexOf("this.SubActionValue('更新来源'") < 0 && idx.indexOf("this.SubActionValue('内核'") < 0 &&
    idx.indexOf("this.SubActionValue('服务模式'") < 0;
  return { direct, delayDirect, calls, oldDynamicGone };
}, { direct: true, delayDirect: true, calls: true, oldDynamicGone: true });

// ---------------- F26-3 VPN 启动失败回退同步服务模式 ----------------
const startVpn = methodBody(idx, 'private startVpn(auto: boolean = false, fallback: boolean = true): void');
const fallback = methodBody(idx, 'private fallbackToLocalProxy(reason: string): void');
check('F26-3 VPN 自动回退本机代理同时切换并持久化 localProxyOnly', () => {
  const setAt = fallback.indexOf('this.localProxyOnly = true;');
  const saveAt = fallback.indexOf('this.saveUiSettings();');
  const startAt = fallback.indexOf('this.startLocalKernel();');
  return {
    fallbackCalls: (startVpn.match(/this\.fallbackToLocalProxy\(/g) || []).length,
    noOldDirectLocal: startVpn.indexOf('this.startLocalKernel()') < 0,
    setsMode: setAt >= 0,
    savesBeforeStart: saveAt > setAt && startAt > saveAt,
    toastMentionsSwitch: fallback.indexOf('已切换为本机代理') >= 0
  };
}, { fallbackCalls: 2, noOldDirectLocal: true, setsMode: true, savesBeforeStart: true, toastMentionsSwitch: true });

// ---------------- F26-4 stopVpn 迟到回调不覆盖新会话 ----------------
const stopVpn = methodBody(idx, 'private stopVpn(failed: boolean = false): void');
check('F26-4 stopVpn then/catch 都拒绝在新服务运行/启动中回写未启动', () => ({
  guardedCount: (stopVpn.match(/session !== this\.vpnSession \|\| this\.running \|\| this\.starting \|\| this\.vpnStarting \|\| this\.vpnOn/g) || []).length
}), { guardedCount: 2 });

// ---------------- F26-5 网络质量测试并发 ----------------
const runQuality = methodBody(idx, 'private async runQualityPage(): Promise<void>');
const cancelQuality = methodBody(idx, 'private cancelQualityTest(): void');
check('F26-5 质量测试使用世代号 seq：所有 await 后校验，取消递增，finally 只清新一轮', () => ({
  runIncrements: runQuality.indexOf('const seq: number = (this.qRunSeq ?? 0) + 1;') >= 0,
  cancelIncrements: cancelQuality.indexOf('this.qRunSeq = (this.qRunSeq ?? 0) + 1;') >= 0,
  staleGuards: (runQuality.match(/this\.qRunSeq !== seq/g) || []).length >= 6,
  finallyGuarded: runQuality.indexOf('if (this.qRunSeq === seq) { this.qRunning = false; }') >= 0
}), { runIncrements: true, cancelIncrements: true, staleGuards: true, finallyGuarded: true });

// ---------------- F26-6 恢复出厂复位完整 ----------------
const factory = methodBody(idx, 'private async doFactoryReset(): Promise<void>');
const resetDefaults = methodBody(idx, 'private resetUiSettingsDefaults(): void');
check('F26-6 恢复出厂复用默认值复位并重置 localProxyOnly / kernelLogLevel / activeBeforeSub / 质量测试', () => ({
  usesDefaults: factory.indexOf('this.resetUiSettingsDefaults();') >= 0,
  defaultsLocalMode: resetDefaults.indexOf('this.localProxyOnly = false;') >= 0,
  resetsBeforeSub: factory.indexOf("this.activeBeforeSub = '';") >= 0,
  reloadsKernelLogLevel: factory.indexOf('this.kernelLogLevel = getKernelLogLevel(dir);') >= 0,
  cancelsQuality: factory.indexOf('this.qRunSeq = (this.qRunSeq ?? 0) + 1;') >= 0,
  clearsUsage: factory.indexOf('this.subUsage = [];') >= 0 && factory.indexOf('this.subUsageLoaded = false;') >= 0
}), {
  usesDefaults: true, defaultsLocalMode: true, resetsBeforeSub: true, reloadsKernelLogLevel: true,
  cancelsQuality: true, clearsUsage: true
});

// ---------------- F26-7 设置加载健壮性 + 订阅删除回退/表单复位 ----------------
const loadUi = methodBody(idx, 'private loadUiSettings(): void');
const confirmDelete = methodBody(idx, 'private confirmDelete(): void');
const createConfig = methodBody(idx, 'private createConfig(): void');
check('F26-7 loadUiSettings 先复位默认值、校验 remoteJson 数组与元素、activeConfig 回落到真实存在的配置', () => {
  const startAt = loadUi.indexOf('this.resetUiSettingsDefaults();');
  const readAt = loadUi.indexOf("fs.readTextSync(this.ctxDir() + '/ui-settings.json')");
  return {
    resetFirst: startAt >= 0 && readAt > startAt,
    validatesArray: loadUi.indexOf('Array.isArray(remoteRaw)') >= 0 && loadUi.indexOf('Array.isArray(it)') >= 0,
    validatesAddress: loadUi.indexOf('rAddress.length === 0') >= 0,
    realFallback: loadUi.indexOf("configs.includes('config.json')") >= 0 && loadUi.indexOf('this.activeConfig = configs[0];') >= 0
  };
}, { resetFirst: true, validatesArray: true, validatesAddress: true, realFallback: true });

check('F26-7 配置列表删除激活订阅时回退到 activeBeforeSub 原配置，新建配置表单重置残留 subMode', () => {
  const refreshAt = confirmDelete.indexOf('this.refreshConfigs();');
  const backAt = confirmDelete.indexOf('this.activeConfig = back;');
  const saveAt = confirmDelete.indexOf('this.saveUiSettings();', refreshAt);
  return {
    confirmDeleteBack: backAt > refreshAt && saveAt > backAt,
    confirmDeleteClears: confirmDelete.indexOf("this.activeBeforeSub = '';") >= 0,
    createResetsMode: createConfig.indexOf("this.subMode = 'nodes';") >= 0
  };
}, { confirmDeleteBack: true, confirmDeleteClears: true, createResetsMode: true });

console.log('\nround26 audit: ' + passed + ' passed, ' + failed + ' failed');
if (failed > 0) {
  console.log('FAILED: ' + failures.join(' | '));
  process.exit(1);
}