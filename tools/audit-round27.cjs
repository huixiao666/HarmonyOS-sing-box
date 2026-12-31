'use strict';
// 第 27 轮回归（真机巡检 + 源码审计）：
// F27-1 内存详情动态行直读 @State；F27-2 MemTopPage 内核内存标签/取值/停止后残留；
// F27-3 日志隐藏测速补 DNS 探测行 + 保存行数一致；F27-4 订阅页/内存详情页顶对齐；
// F27-5 exportFile 分块回退失败清理半截目标文件；F27-6 onAppear 恢复设置先于读节点。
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
check('V27-1 版本号提升到 1.1.14 / 1000032（三处同步）', () => ({
  appCode: /versionCode:\s*1000032\b/.test(appJson),
  appName: /versionName:\s*"1\.1\.22"/.test(appJson),
  profileCode: /versionCode:\s*1000032\b/.test(profile),
  profileName: /versionName:\s*'1\.1\.22'/.test(profile),
  signedCode: /versionCode:\s*1000032\b/.test(signedBak),
  signedName: /versionName:\s*'1\.1\.22'/.test(signedBak)
}), { appCode: true, appName: true, profileCode: true, profileName: true, signedCode: true, signedName: true });

// ---------------- F27-1 内存详情实时刷新 ----------------
const memDetail = methodBody(idx, '  MemoryDetail() {');
const liveDetail = methodBody(idx, 'LiveDetailRow(label: string, kind: string)');
const liveStates = ['this.sysTotalMB', 'this.sysUsedMB', 'this.sysAvailMB', 'this.sysFreeMB', 'this.sysCachedMB',
  'this.swapTotalMB', 'this.swapFreeMB', 'this.memMB', 'this.kernelPssMB', 'this.appRssMB', 'this.appPssMB',
  'this.heapMB', 'this.vpnOn'];
check('F27-1 内存详情全部动态行改用 LiveDetailRow，数值在 UI 表达式里直读 @State', () => ({
  noFrozenDetailRows: memDetail.indexOf('this.DetailRow(') < 0,
  liveRows: memDetail.indexOf("this.LiveDetailRow('总内存'") >= 0 &&
    memDetail.indexOf("this.LiveDetailRow('已用'") >= 0 &&
    memDetail.indexOf("this.LiveDetailRow('内核'") >= 0 &&
    memDetail.indexOf("this.LiveDetailRow('合计'") >= 0 &&
    memDetail.indexOf("this.LiveDetailRow('协程'") >= 0,
  directStates: liveStates.every(s => liveDetail.indexOf(s) >= 0),
  noByValueParam: liveDetail.indexOf('DetailRow(label, value)') < 0 &&
    /if \(kind === 'memTotal'\) \{\s*Text\(this\.gbText\(this\.sysTotalMB\)\)/.test(liveDetail),
  timerStillDirect: memDetail.indexOf("Text('实时刷新 · ' + (this.memUpdatedAt.length > 0 ? this.memUpdatedAt : '—'))") >= 0
}), {
  noFrozenDetailRows: true, liveRows: true, directStates: true, noByValueParam: true, timerStillDirect: true
});

// ---------------- F27-2 内存详情页（MemTopPage） ----------------
const memTop = methodBody(idx, '  MemTopPage() {');
const tickBody = methodBody(idx, 'private tick(): void');
const stopKernel = methodBody(idx, 'private async stopKernel(): Promise<void>');
const loadMem = methodBody(idx, 'private loadMemoryInfo(): void');
check('F27-2 MemTopPage 内核 PSS/RSS 改为运行态判断 + memMB，停止后无残留，排行文案准确', () => ({
  kernelStopped: (memTop.match(/Text\(!\(this\.running \|\| this\.vpnOn \|\| this\.starting\) \? '未运行'/g) || []).length,
  pssUsesKernel: memTop.indexOf("this.kernelPssMB > 0 ? this.kernelPssMB + ' MB' : '—'") >= 0,
  rssUsesMemMB: memTop.indexOf("this.memMB > 0 ? this.memMB + ' MB' : '—'") >= 0,
  rssNotAppRss: memTop.indexOf('this.appRssMB > 0') < 0,
  rankingLabel: memTop.indexOf('系统进程 RSS 排行（前 25）') >= 0,
  topAlign: memTop.indexOf('.align(Alignment.Top)') >= 0,
  tickClears: tickBody.indexOf('if (this.kernelPssMB !== 0) { this.kernelPssMB = 0; }') >= 0 &&
    tickBody.indexOf('if (this.appPssMB !== 0) { this.appPssMB = 0; }') >= 0 &&
    tickBody.indexOf('if (this.appRssMB !== 0) { this.appRssMB = 0; }') >= 0
}), {
  kernelStopped: 2, pssUsesKernel: true, rssUsesMemMB: true, rssNotAppRss: true,
  rankingLabel: true, topAlign: true, tickClears: true
});
check('F27-2 停止内核/异步回调不再回填内存值，本地同进程仅 running 时复制 app 内存', () => ({
  stopClearsKernel: stopKernel.indexOf('this.kernelPssMB = 0;') >= 0,
  stopClearsApp: stopKernel.indexOf('this.appPssMB = 0;') >= 0 && stopKernel.indexOf('this.appRssMB = 0;') >= 0,
  asyncStoppedGuard: loadMem.indexOf('if (this.disposed || (!this.running && !this.vpnOn))') >= 0,
  localOnlyRunning: loadMem.indexOf('if (!this.vpnOn && this.running)') >= 0,
  oldLocalOverwriteGone: loadMem.indexOf('if (!this.vpnOn) {\n          this.memMB = this.appRssMB;') < 0
}), {
  stopClearsKernel: true, stopClearsApp: true, asyncStoppedGuard: true,
  localOnlyRunning: true, oldLocalOverwriteGone: true
});

// ---------------- F27-3 日志隐藏测速 + 保存行数 ----------------
const probe = methodBody(idx, 'private isProbeLog(line: string): boolean');
const logMenu = methodBody(idx, '  LogMenu() {');
check('F27-3 隐藏测速过滤网络质量/urltest 的 DNS 探测行，保存行数按完整 allLogLines 显示', () => ({
  keepsLegacy: probe.indexOf("line.includes('generate_204')") >= 0 &&
    probe.indexOf("line.includes('urltest[')") >= 0 &&
    probe.indexOf("line.includes('outbound connection to www.gstatic.com')") >= 0,
  dnsProbe: probe.indexOf("line.includes('dns:') && (line.includes('www.gstatic.com') || line.includes('www.google.com'))") >= 0,
  mixedProbe: probe.indexOf("line.includes('mixed[mixed-in]:') && (line.includes('www.gstatic.com') || line.includes('www.google.com'))") >= 0,
  saveCountFull: logMenu.indexOf('Text(this.allLogLines.length + \' 行\')') >= 0,
  saveCountNotVisible: logMenu.indexOf('this.logLines.length + \' 行\'') < 0
}), { keepsLegacy: true, dnsProbe: true, mixedProbe: true, saveCountFull: true, saveCountNotVisible: true });

// ---------------- F27-4 订阅页顶对齐 ----------------
const subsPage = methodBody(idx, '  SubscriptionsPage() {');
check('F27-4 订阅页 Scroll 增加顶对齐，单个订阅不再悬在屏幕中间', () => ({
  subsTopAlign: subsPage.indexOf('.align(Alignment.Top)') >= 0
}), { subsTopAlign: true });

// ---------------- F27-5 导出失败清理半截文件 ----------------
const exportFile = methodBody(idx, 'private async exportFile(rel: string): Promise<void>');
check('F27-5 exportFile 分块回退未写完时抛错进入清理分支，不留下半截目标文件', () => {
  const closeRf = exportFile.indexOf('fs.closeSync(rf);');
  const throwAt = exportFile.indexOf("throw new Error('导出未完成');");
  const catchAt = exportFile.lastIndexOf('} catch (e) {');
  const unlinkAt = exportFile.indexOf('fs.unlinkSync(targetUri);');
  return {
    throwAfterFallback: throwAt > closeRf && closeRf >= 0,
    throwInsideTryBeforeCatch: throwAt < catchAt && catchAt >= 0,
    cleanupStillPresent: unlinkAt > catchAt,
    successToastExact: exportFile.indexOf("toast('已导出：' + parts[parts.length - 1]);") >= 0,
    noOldSilentFail: exportFile.indexOf("toast(wrote ? ('已导出：'") < 0
  };
}, {
  throwAfterFallback: true, throwInsideTryBeforeCatch: true,
  cleanupStillPresent: true, successToastExact: true, noOldSilentFail: true
});

// ---------------- F27-6 onAppear 初始化顺序 ----------------
const appearAt = idx.indexOf('.onAppear(() => {');
const appearEnd = idx.indexOf('})\n  }', appearAt);
const appearBlock = appearAt >= 0 ? idx.slice(appearAt, appearEnd > appearAt ? appearEnd : appearAt + 1800) : '';
check('F27-6 onAppear 先恢复 ui-settings 的 activeConfig 再加载节点表/仪表数据', () => {
  const subsAt = appearBlock.indexOf('this.subs = loadSubscriptions(this.ctxDir());');
  const uiAt = appearBlock.indexOf('this.loadUiSettings();');
  const nodesAt = appearBlock.indexOf('this.loadNodeServers();');
  const dashAt = appearBlock.indexOf('this.loadDash();');
  const configsAt = appearBlock.indexOf('this.refreshConfigs();');
  return {
    settingsBeforeNodes: uiAt >= 0 && nodesAt > uiAt,
    settingsBeforeDash: dashAt > uiAt,
    // 第 37 轮：refreshState 需要先知道 localProxyOnly 才能避免在 VPN 模式加载内核库，
    // 因而 loadUiSettings 提前到 refreshState 之前（也早于 refreshConfigs）。
    settingsBeforeConfigs: uiAt >= 0 && configsAt > uiAt
  };
}, { settingsBeforeNodes: true, settingsBeforeDash: true, settingsBeforeConfigs: true });

console.log('\nround27 audit: ' + passed + ' passed, ' + failed + ' failed');
if (failed > 0) {
  console.log('FAILED: ' + failures.join(' | '));
  process.exit(1);
}