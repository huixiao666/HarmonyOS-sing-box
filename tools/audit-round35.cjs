'use strict';
// 第 35 轮回归：双内核备份/恢复出厂、WARP 防覆盖、日志裁剪保护、节点详情配置源、
// 服务摘要状态、看门狗注册结果/启动超时、VPN 回退配置规范化、JSON 修复字符串感知、
// HTTPS 重定向逐跳校验、订阅内容校验/去重/用量保留、Tailscale 保活与通知修复。
const fs = require('node:fs');
const path = require('node:path');
const TC = require('./tailscale-test-support.cjs');
const { compiled, common, fileIo } = TC;

const ROOT = path.resolve(__dirname, '..');
const R = path.join(ROOT, 'harmony/Demo/entry/src/main/ets');
const indexSrc = fs.readFileSync(path.join(R, 'pages/Index.ets'), 'utf8');
const subsSrc = fs.readFileSync(path.join(R, 'common/Subscriptions.ets'), 'utf8');
const kcSrc = fs.readFileSync(path.join(R, 'common/KernelConfig.ets'), 'utf8');
const ovpnSrc = fs.readFileSync(path.join(R, 'common/OvpnImport.ets'), 'utf8');
const vpnExtSrc = fs.readFileSync(path.join(R, 'vpnextension/VpnExtAbility.ets'), 'utf8');
const watchdogExtSrc = fs.readFileSync(path.join(R, 'watchdog/WatchdogExtension.ets'), 'utf8');
const watchdogWorkSrc = fs.readFileSync(path.join(R, 'common/WatchdogWork.ets'), 'utf8');
const entrySrc = fs.readFileSync(path.join(R, 'entryability/EntryAbility.ets'), 'utf8');
const tailscaleClientSrc = fs.readFileSync(path.join(R, 'common/TailscaleClient.ets'), 'utf8');
const tailscaleNotifSrc = fs.readFileSync(path.join(R, 'common/TailscaleNotifications.ets'), 'utf8');
const tailscaleToolsSrc = fs.readFileSync(path.join(R, 'components/TailscaleTools.ets'), 'utf8');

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
async function checkAsync(label, fn, expected) {
  let got;
  try { got = await fn(); } catch (e) { got = { threw: e.message }; }
  const ok = JSON.stringify(got) === JSON.stringify(expected);
  if (ok) passed++; else { failed++; failures.push(label); }
  console.log((ok ? 'OK   ' : 'FAIL ') + label + ' => ' + JSON.stringify(got));
  if (!ok) console.log('     expected => ' + JSON.stringify(expected));
}

const utilStub = {
  TextEncoder: class {
    encodeInto(t) {
      const b = Buffer.from(String(t), 'utf8');
      return { byteLength: b.length, buffer: b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength), byteOffset: 0, byteLength: b.length };
    }
  },
  TextDecoder: { create: () => ({ decodeToString: b => Buffer.from(b).toString('utf8') }) }
};
const bufferStub = { from: (text, enc) => {
  const b = Buffer.from(text, enc);
  return { buffer: b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) };
} };
function makeSubs(httpObj) {
  return compiled(subsSrc, {
    require: name => {
      if (name === '@kit.NetworkKit') return { http: httpObj || {} };
      if (name === '@kit.CoreFileKit') return { fileIo: fileIo() };
      if (name === '@kit.ArkTS') return { util: utilStub, buffer: bufferStub };
      if (name === './AsyncControl') return TC.loadAsyncControl(fileIo());
      throw new Error('Unexpected import ' + name);
    }
  }, 'Subscriptions');
}

(async () => {
  // ---------------- 1. 恢复出厂：双内核备份 + 缓存源清理 + 提示 ----------------
  check('F35-1 恢复出厂备份覆盖 ref1nd/official 两套内核，且缓存 zip 复制/改名后清理', () => {
    const backupBody = methodBody(indexSrc, '  private backupFiles(): Promise<string> {');
    const writeBackupBody = methodBody(indexSrc, '  private writeConfigBackup(dir: string, backup: string): void {');
    const confirmBody = methodBody(indexSrc, '  FactoryConfirm() {');
    const resetBody = methodBody(indexSrc, '  private async doFactoryReset(): Promise<void> {');
    return {
      bothKernels: backupBody.includes('[KERNEL_REF1ND, KERNEL_OFFICIAL]'),
      perKernelConfigs: backupBody.includes('this.listConfigsIn(sourceDir)'),
      perKernelSubs: backupBody.includes('loadSubscriptions(sourceDir)'),
      perKernelProviders: backupBody.includes('providerFilePath(sourceDir, item)'),
      stagesUnderSubdir: backupBody.includes("const subStaging: string = staging + '/' + kernelNames[i]") &&
        !backupBody.includes('fs.mkdirSync(subStaging'),
      renameFirst: writeBackupBody.includes('fs.renameSync(backup, target)'),
      unlinkCache: writeBackupBody.includes('fs.unlinkSync(backup)'),
      dialogMentionsBoth: confirmBody.includes('两套内核') && confirmBody.includes('sing-box-backup'),
      purgeStillBoth: resetBody.includes("root + '/ref1nd'") && resetBody.includes("root + '/official'")
    };
  }, {
    bothKernels: true, perKernelConfigs: true, perKernelSubs: true, perKernelProviders: true,
    stagesUnderSubdir: true, renameFirst: true, unlinkCache: true, dialogMentionsBoth: true, purgeStillBoth: true
  });

  // ---------------- 2. WARP MASQUE 防覆盖 ----------------
  check('F35-2 WARP 生成前/写盘前均检查同名冲突，默认名自动避开已有配置', () => {
    const startBody = methodBody(indexSrc, '  private startWarpMasque(): void {');
    const finishBody = methodBody(indexSrc, '  private finishWarpMasque(poll: WarpPoll): boolean {');
    const openBody = methodBody(indexSrc, '  private openWarp(): void {');
    const { WarpCheck } = compiled('export class WarpCheck {\n' +
      methodBody(indexSrc, '  private warpConfigNameInUse(name: string): boolean {') + '\n' +
      methodBody(indexSrc, '  private uniqueWarpConfigName(): string {') + '\n}', {
      loadSubscriptions: () => [{ config: 'sub-a.json' }]
    });
    const wc = Object.assign(new WarpCheck(), {
      activeConfig: 'active.json', listConfigsIn: () => ['existing.json'],
      ctxDir: () => '/d', warpConfigNameInUse: WarpCheck.prototype.warpConfigNameInUse
    });
    const conflict = {
      active: wc.warpConfigNameInUse('active.json'),
      existing: wc.warpConfigNameInUse('existing.json'),
      subscribed: wc.warpConfigNameInUse('sub-a.json'),
      free: wc.warpConfigNameInUse('new.json')
    };
    // uniqueWarpConfigName 依赖自身冲突函数：替换成模拟占用两个名字
    const uk = Object.assign(new WarpCheck(), {
      warpConfigNameInUse: n => n === 'WARP MASQUE.json' || n === 'WARP MASQUE 2.json'
    });
    return {
      conflict,
      uniqueSkips: uk.uniqueWarpConfigName(),
      startChecksBeforeStop: (() => {
        const c = startBody.indexOf('warpConfigNameInUse(resolveWarpConfigName');
        const s = startBody.indexOf('this.stopTunnelThenStart(');
        return c > 0 && s > c;
      })(),
      finishChecks: finishBody.includes('warpConfigNameInUse(name)'),
      openUsesUnique: openBody.includes('this.uniqueWarpConfigName()')
    };
  }, {
    conflict: { active: true, existing: true, subscribed: true, free: false },
    uniqueSkips: 'WARP MASQUE 3', startChecksBeforeStop: true, finishChecks: true, openUsesUnique: true
  });

  // ---------------- 3. startupTrim 运行中保护 ----------------
  await checkAsync('F35-3 startupTrim 按真实运行状态传 running；运行中的 VPN/本地内核目录不裁日志', async () => {
    const trimBody = methodBody(indexSrc, '  private startupTrim(): void {');
    const runBody = methodBody(indexSrc, '  private kernelDirRunning(dir: string): boolean {');
    let states = {};
    const { Guard } = compiled('export class Guard {\n' + runBody + '\n}', {
      readVpnState: dir => states[dir] || null,
      VPN_PHASE_STOPPED: 'stopped'
    });
    const g = Object.assign(new Guard(), {
      ctxDir: () => '/f/ref1nd', running: false, vpnOn: false, vpnStarting: false, starting: false
    });
    const now = Date.now();
    const result = {
      localRunning: (() => { g.running = true; const r = g.kernelDirRunning('/f/ref1nd'); g.running = false; return r; })(),
      vpnOnCurrent: (() => { g.vpnOn = true; const r = g.kernelDirRunning('/f/ref1nd'); g.vpnOn = false; return r; })(),
      otherIdle: g.kernelDirRunning('/f/official'),
      freshOther: (() => { states['/f/official'] = { ts: now, phase: 'running' }; return g.kernelDirRunning('/f/official'); })(),
      stoppedOther: (() => { states['/f/official'] = { ts: now, phase: 'stopped' }; return g.kernelDirRunning('/f/official'); })(),
      staleOther: (() => { states['/f/official'] = { ts: now - 60000, phase: 'running' }; return g.kernelDirRunning('/f/official'); })()
    };
    const callsTrimWithGuard = trimBody.includes('trimLogsByTable(dirs[i], this.kernelDirRunning(dirs[i]))');
    const passFalseGone = !trimBody.includes('trimLogsByTable(dirs[i], false)');
    // 包装方法体只有调用一行，先解掉 extra 的字段
    return { ...result, callsTrimWithGuard, passFalseGone };
  }, {
    localRunning: true, vpnOnCurrent: true, otherIdle: false, freshOther: true,
    stoppedOther: false, staleOther: false, callsTrimWithGuard: true, passFalseGone: true
  });

  // ---------------- 4. 节点详情：本机模式读 activeConfig，VPN 模式读 vpn-active ----------------
  check('F35-4 节点详情按模式选择配置源：本机代理不读旧 vpn-active.json', () => {
    const body = methodBody(indexSrc, '  private loadNodeConfigDetail(name: string): void {');
    const activeCfg = JSON.stringify({ outbounds: [{ tag: 'n1', type: 'vless', server: 'active.example.com', server_port: 443 }] });
    const vpnCfg = JSON.stringify({ outbounds: [{ tag: 'n1', type: 'vless', server: 'stale.example.com', server_port: 443 }] });
    const files = { '/d/active.json': activeCfg, '/d/vpn-active.json': vpnCfg };
    const { Loader } = compiled('export class Loader {\n' + body + '\n}', {
      fs: { readTextSync: p => { if (!(p in files)) throw new Error('missing'); return files[p]; } }
    });
    const loader = Object.assign(new Loader(), {
      ctxDir: () => '/d', activeConfig: 'active.json', vpnOn: false,
      detailServer: '', detailTls: '', detailTransport: '', detailExtra: '', detailFields: []
    });
    loader.loadNodeConfigDetail('n1');
    const local = loader.detailServer;
    loader.vpnOn = true; loader.detailServer = '';
    loader.loadNodeConfigDetail('n1');
    const vpn = loader.detailServer;
    // 本地配置缺失/损坏时回退 vpn-active；本机启动应先执行旧订阅配置修复
    const localStart = methodBody(indexSrc, '  private async startLocalKernel(): Promise<void> {');
    return {
      local, vpn,
      localStartRepairs: localStart.includes('this.repairLegacySubscriptionConfigs();'),
      localStartOrder: localStart.indexOf('this.repairLegacySubscriptionConfigs();') < localStart.indexOf('prepareKernelConfig(')
    };
  }, {
    local: 'active.example.com:443', vpn: 'stale.example.com:443', localStartRepairs: true, localStartOrder: true
  });

  // ---------------- 5. 设置摘要真实状态 ----------------
  check('F35-5 设置页服务摘要按状态机显示运行中/重连中/启动失败/未启动', () => {
    const body = methodBody(indexSrc, '  private serviceSummaryText(): string {');
    const { S } = compiled('export class S {\n' + body + '\n}', {});
    const make = o => Object.assign(new S(), { statusText: '未启动', vpnOn: false, starting: false }, o);
    const text = {
      vpnRunning: make({ statusText: '已启动', vpnOn: true }).serviceSummaryText(),
      localRunning: make({ statusText: '已启动', vpnOn: false }).serviceSummaryText(),
      starting: make({ statusText: '启动中…', starting: true }).serviceSummaryText(),
      reconnecting: make({ statusText: '重连中…', vpnOn: true, starting: true }).serviceSummaryText(),
      cooldown: make({ statusText: '连接中断，15 秒后自动重试…', vpnOn: true }).serviceSummaryText(),
      failed: make({ statusText: '启动失败', vpnOn: true }).serviceSummaryText(),
      stopped: make({ statusText: '未启动' }).serviceSummaryText()
    };
    return text;
  }, {
    vpnRunning: 'VPN 运行中', localRunning: '运行中', starting: '启动中', reconnecting: '重连中',
    cooldown: '重连中', failed: '启动失败', stopped: '未启动'
  });

  // ---------------- 6. updateNodeDelay 同步 groups ----------------
  check('F35-6 手动测速结果同时写回 nodes 与嵌套 groups', () => {
    const body = methodBody(indexSrc, '  private updateNodeDelay(name: string, delay: number): void {');
    const { U } = compiled('export class U {\n' + body + '\n}', {});
    const u = Object.assign(new U(), {
      nodes: [{ name: 'leaf', type: 'vless', now: '', all: [], delay: 1, udp: true, history: [] }],
      groups: [{ name: 'g', type: 'urltest', now: 'leaf', all: ['leaf'], delay: 2, udp: true, history: [] }]
    });
    u.updateNodeDelay('g', 321);
    const groupDelay = u.groups[0].delay;
    u.updateNodeDelay('leaf', 123);
    return { groupDelay, leafDelay: u.nodes[0].delay, groupKept: u.groups[0].delay };
  }, { groupDelay: 321, leafDelay: 123, groupKept: 321 });

  // ---------------- 7. Hairline 不再溢出 ----------------
  check('F35-7 Hairline 用外层 100% + padding 缩进，不再 width 100% + margin-left 溢出', () => {
    const body = methodBody(indexSrc, '  Hairline() {');
    return {
      noMargin: !body.includes('margin({ left: 49 })'),
      padding: body.includes('padding({ left: 49 })'),
      twoRows: (body.match(/Row\(\)/g) || []).length >= 2,
      width100: body.includes(".width('100%')")
    };
  }, { noMargin: true, padding: true, twoRows: true, width100: true });

  // ---------------- 8. JSON 修复字符串感知 ----------------
  check('F35-8 stripJsonTrailingCommas 只移除字符串外的尾逗号，保留字符串内 ",}" / ",]"', () => {
    const kc = common('KernelConfig', fileIo());
    const raw = '{"a":"x,}y","b":[1,2,],"c":{"d":",]","e":"q\\",}z",},}';
    const repaired = kc.stripJsonTrailingCommas(raw);
    let parsed = null;
    try { parsed = JSON.parse(repaired); } catch (e) { parsed = { error: e.message }; }
    return {
      parsedA: parsed && parsed.a,
      parsedB: parsed && parsed.b,
      parsedD: parsed && parsed.c && parsed.c.d,
      parsedE: parsed && parsed.c && parsed.c.e,
      trailingRemoved: repaired.indexOf('2,]') < 0 && !repaired.endsWith(',}'),
      trailingCall: kcSrc.includes('stripJsonTrailingCommas(baseText)') && !kcSrc.includes("repaired.replace(/,\\s*([\\]}])/g, '$1')")
    };
  }, {
    parsedA: 'x,}y', parsedB: [1, 2], parsedD: ',]', parsedE: 'q",}z',
    trailingRemoved: true, trailingCall: true
  });

  // ---------------- 9. 看门狗注册结果真实 ----------------
  check('F35-9 registerWatchdog 周期任务/链式任务失败返回 false，两个都成功才 true', () => {
    let failMain = false, failChain = false;
    const starts = [];
    const ws = {
      NetworkType: { NETWORK_TYPE_ANY: 0 },
      startWork: w => { starts.push(w.workId); if (w.workId === 4101 && failMain) throw new Error('main fail'); if (w.workId === 4102 && failChain) throw new Error('chain fail'); },
      stopWork: () => {},
      obtainAllWorks: async () => []
    };
    const mod = compiled(watchdogWorkSrc, {
      require: name => {
        if (name === '@kit.BackgroundTasksKit') return { workScheduler: ws };
        if (name === './Resilience') return { watchdogLog: () => {}, WATCHDOG_WORK_ID: 4101, WATCHDOG_CYCLE_MS: 7200000 };
        throw new Error('Unexpected import ' + name);
      }
    });
    const run = () => mod.registerWatchdog('/d', 'b');
    failMain = true; failChain = false; const r1 = run();
    failMain = false; failChain = true; const r2 = run();
    failMain = false; failChain = false; const r3 = run();
    const bodies = {
      mainSetsOk: methodBody(watchdogWorkSrc, 'export function registerWatchdog(dir: string, bundleName: string): boolean {').indexOf('mainOk = true;') > 0,
      chainCatchFalse: methodBody(watchdogWorkSrc, 'export function registerWatchdog(dir: string, bundleName: string): boolean {').includes('return false;')
    };
    return { r1, r2, r3, ...bodies };
  }, { r1: false, r2: false, r3: true, mainSetsOk: true, chainCatchFalse: true });

  // ---------------- 10. VPN 回退配置规范化 / 启动超时 / 回调守卫 / 定时器 ----------------
  check('F35-10 VPN 扩展回退配置走 buildVpnConfigFromActive 规范化，不再裸读 vpn-config.json', () => {
    const startBody = methodBody(vpnExtSrc, '  private startKernelWithTun(fd: number, attempt: number = 0, fresh: boolean = true): void {');
    const createBody = methodBody(vpnExtSrc, '  onCreate(want: Want): void {');
    const guardBody = methodBody(vpnExtSrc, '  private armStartGuard(message: string): void {');
    const failBody = methodBody(vpnExtSrc, '  private fail(msg: string): void {');
    const statsBody = methodBody(vpnExtSrc, '  private statsTick(): void {');
    const delayBody = methodBody(vpnExtSrc, '  private async delayTick(): Promise<void> {');
    return {
      fallbackBuild: startBody.includes("buildVpnConfigFromActive(this.dirPath, ctx.resourceManager, '__vpn_fallback_no_active_config__')"),
      noRawFallbackPath: !startBody.includes('fallbackPath'),
      guardBeforeLoad: createBody.indexOf('this.armStartGuard(') > 0 && createBody.indexOf('this.armStartGuard(') < createBody.indexOf('loadKernelApi('),
      loadThenChecksFailed: createBody.includes("this.destroying || this.phase === VPN_PHASE_FAILED"),
      guardBodyExists: guardBody.includes('this.fail(message)'),
      failClearsGuard: failBody.includes('this.clearHealGuard();'),
      statsDestroyGuard: statsBody.includes('if (this.destroying || gen !== this.connGen) {'),
      delayDestroyGuard: delayBody.split('this.destroying').length - 1 >= 2,
      noRetryArrayGrowth: !vpnExtSrc.includes('addRetryTimer(setTimeout') && vpnExtSrc.includes('private scheduleRetry(delayMs: number, fn: () => void): void {')
    };
  }, {
    fallbackBuild: true, noRawFallbackPath: true, guardBeforeLoad: true, loadThenChecksFailed: true,
    guardBodyExists: true, failClearsGuard: true, statsDestroyGuard: true, delayDestroyGuard: true,
    noRetryArrayGrowth: true
  });

  // ---------------- 11. 看门狗 starting 超时 ----------------
  check('F35-11 看门狗对 starting 使用 since 计算启动年龄，超过 90 秒按掉线处理', () => {
    const body = methodBody(watchdogExtSrc, '  private checkAndHeal(dir: string): HealCategory {');
    return {
      splitRunningStarting: body.includes("info.phase === VPN_PHASE_RUNNING") && body.includes("info.phase === VPN_PHASE_STARTING"),
      usesSince: body.includes('info.since > 0 ? info.since : info.ts'),
      threshold: body.includes('startAge <= 90000'),
      logsStuck: body.includes("starting stuck for ' + startAge + 'ms")
    };
  }, { splitRunningStarting: true, usesSince: true, threshold: true, logsStuck: true });

  // ---------------- 12. 订阅内容校验 / provider 重建 / tag 去重 / 用量字段保留 ----------------
  check('F35-12 更新订阅所有非 full 路径先校验内容；补下载后重建缺失配置；账本 tag 去重', () => {
    const updateBody = methodBody(indexSrc, '  private async updateSubscription(item: SubItem, mode: string = item.mode ?? \'nodes\',');
    const ensureBody = methodBody(indexSrc, '  private async ensureProviderFiles(): Promise<void> {');
    const loadBody = methodBody(subsSrc, 'export function loadSubscriptions(filesDir: string): SubItem[] {');
    const validationPos = updateBody.indexOf('if (mode !== \'full\') {');
    const renderPos = updateBody.indexOf('renderSubscriptionConfig(this.subConfigTemplate(), directory, next, content, this.isOfficialKernel())');
    const ensureValidationPos = ensureBody.indexOf('looksLikeProviderNodes(dl.content)');
    const ensureWritePos = ensureBody.indexOf('writeProviderFile(this.ctxDir(), still, dl.content)');
    return {
      genericValidationBeforeRender: validationPos > 0 && validationPos < renderPos,
      coversOfficial: updateBody.slice(validationPos, renderPos).includes('官方内核只支持可解析的节点订阅'),
      coversRef1nd: updateBody.slice(validationPos, renderPos).includes('looksLikeProviderNodes(content)'),
      ensureValidationBeforeWrite: ensureValidationPos > 0 && ensureValidationPos < ensureWritePos,
      providerRebuild: ensureBody.includes("renderSubscriptionConfig(this.subConfigTemplate(), directory, still, dl.content, this.isOfficialKernel())") &&
        ensureBody.indexOf('provider-rebuild') > ensureWritePos,
      usedTags: loadBody.includes('const usedTags: string[] = []') && loadBody.includes('usedTags.indexOf(tag) >= 0') &&
        loadBody.includes('tag: tag,') && !loadBody.includes('tag: sanitizeTag(rawTag),')
    };
  }, {
    genericValidationBeforeRender: true, coversOfficial: true, coversRef1nd: true,
    ensureValidationBeforeWrite: true, providerRebuild: true, usedTags: true
  });

  // ---------------- 13. HTTPS 重定向逐跳校验 + 用量字段保留 ----------------
  await checkAsync('F35-13 订阅下载拒绝 https→http 重定向，https 重定向逐跳跟随且 maxRedirects=0；部分用量字段保留旧值', async () => {
    const calls = [];
    let queue = [];
    const fakeHttp = {
      RequestMethod: { GET: 'GET' }, HttpDataType: { STRING: 'string' },
      createHttp: () => ({
        request: async (url, opts) => {
          calls.push({ url, opts });
          const r = queue.shift();
          if (!r) throw new Error('no response');
          return r;
        },
        destroy: () => {}
      })
    };
    const mod = makeSubs(fakeHttp);
    // A. 降级到 http 直接拒绝
    queue = [{ responseCode: 302, header: { Location: 'http://insecure.example.com/sub' }, result: '' }];
    let errA = '';
    try { await mod.downloadSubscription('https://a.example.com/start'); } catch (e) { errA = e.message; }
    const maxRedirectsSet = calls[0] && calls[0].opts.maxRedirects === 0;
    // B. https 相对/绝对重定向跟随并记录用量
    calls.length = 0;
    queue = [
      { responseCode: 302, header: { location: '/next' }, result: '' },
      { responseCode: 301, header: { LOCATION: 'https://b.example.com/final' }, result: '' },
      { responseCode: 200, header: { 'Subscription-Userinfo': 'upload=10; download=20' }, result: 'socks://node.example.com:1080' }
    ];
    const dl = await mod.downloadSubscription('https://a.example.com/start');
    const item = { usedUpload: 1, usedDownload: 2, usedTotal: 100, usedExpire: 500, usageAt: 1 };
    mod.applyUsageSnapshot(item, dl.usage, 999);
    const urlHelpers = {
      rel: mod.resolveHttpsRedirectUrl('https://a.example.com/x/y?q=1', 'z?x=2'),
      root: mod.resolveHttpsRedirectUrl('https://a.example.com/x/y?q=1', '/next'),
      proto: mod.resolveHttpsRedirectUrl('https://a.example.com/x/y', '//cdn.example.com/a'),
      abs: mod.resolveHttpsRedirectUrl('https://a.example.com/x', 'https://b.example.com/final'),
      header: mod.httpHeaderValue({ LOCATION: ['/first', '/second'] }, 'location')
    };
    return {
      errorRejectsHttp: errA.includes('不是 https'), maxRedirectsSet,
      finalContent: dl.content, urls: calls.map(c => c.url),
      usagePreserved: [item.usedUpload, item.usedDownload, item.usedTotal, item.usedExpire, item.usageAt],
      urlHelpers
    };
  }, {
    errorRejectsHttp: true, maxRedirectsSet: true,
    finalContent: 'socks://node.example.com:1080',
    urls: ['https://a.example.com/start', 'https://a.example.com/next', 'https://b.example.com/final'],
    usagePreserved: [10, 20, 100, 500, 999],
    urlHelpers: {
      rel: 'https://a.example.com/x/z?x=2', root: 'https://a.example.com/next',
      proto: 'https://cdn.example.com/a', abs: 'https://b.example.com/final', header: '/first'
    }
  });

  // ---------------- 14. lookLikeProviderNodes 漏项修复 ----------------
  check('F35-14 looksLikeProviderNodes 校验 SIP008 端口并拒绝未知类型 endpoint', () => {
    const mod = makeSubs({});
    const sipBadPort = JSON.stringify({ servers: [{ server: 'a.example.com', server_port: 0, method: 'aes-128-gcm', password: 'pw' }] });
    const sipOk = JSON.stringify({ servers: [{ server: 'a.example.com', server_port: 8388, method: 'aes-128-gcm', password: 'pw' }] });
    const unknownEp = JSON.stringify({ endpoints: [{ type: 'totally-unknown', tag: 'x' }] });
    const wg = JSON.stringify({ endpoints: [{ type: 'wireguard', tag: 'wg' }] });
    return [mod.looksLikeProviderNodes(sipBadPort), mod.looksLikeProviderNodes(sipOk),
      mod.looksLikeProviderNodes(unknownEp), mod.looksLikeProviderNodes(wg)];
  }, [false, true, false, true]);

  // ---------------- 15. OVPN 外部证书/密钥文件告警 ----------------
  check('F35-15 .ovpn 引用外部 ca/cert/key/tls-auth 文件时给出可见告警', () => {
    const mod = compiled(ovpnSrc, {
      require: name => {
        if (name === '@kit.NetworkKit') return { http: {}, connection: {} };
        throw new Error('Unexpected import ' + name);
      }
    }, 'OvpnImport');
    const tpl = JSON.stringify({ outbounds: [{ type: 'selector', tag: '📦 sing-box', outbounds: ['DIRECT'] }] });
    const ovpn = ['client', 'proto udp', 'remote vpn.example.com 1194', 'ca ca.crt', 'cert client.crt',
      'key client.key', 'tls-auth ta.key 1'].join('\n');
    const r = mod.convertOvpnToSingBoxConfig(ovpn, '', '', {}, tpl);
    const w = r.warnings.join(' | ');
    return {
      ca: w.includes('外部文件 ca ca.crt'), cert: w.includes('外部文件 cert client.crt'),
      key: w.includes('外部文件 key client.key'), tlsAuth: w.includes('外部文件 tls-auth ta.key')
    };
  }, { ca: true, cert: true, key: true, tlsAuth: true });

  // ---------------- 16. Tailscale ----------------
  await checkAsync('F35-16 Tailscale 下载计入 busy；通知 bundleName 可注入；发布失败回滚 seen；pendingURIs 即时消费', async () => {
    const body = methodBody(tailscaleClientSrc, '  async call(action: string, request: TailscaleRequest = new TailscaleRequest()): Promise<TailscaleSnapshot> {');
    const storage = new Map();
    let response = { Generation: 1, Ready: true, Busy: false, Jobs: [{ ID: 'dl', Kind: 'download', Done: false }], Endpoints: [] };
    const probeStub = { tailscaleRequest: async () => JSON.stringify(response) };
    const { Client } = compiled('export class Client {\n' + body + '\n}', {
      fs: { accessSync: () => true },
      require: name => (name === 'libentry.so' ? { default: probeStub } : {}),
      TailscaleRequest: class { constructor() { this.Action = ''; this.Generation = 0; } },
      AppStorage: { setOrCreate: (k, v) => storage.set(k, v) }
    });
    const client = Object.assign(new Client(), { generation: 1, directory: '/ref1nd' });
    await client.call('status');
    const downloadBusy = storage.get('tailscaleLocalBusy');
    response = { Generation: 1, Ready: true, Busy: true, Jobs: [], Endpoints: [] };
    await client.call('status');
    const fallbackBusy = storage.get('tailscaleLocalBusy');
    response = { Generation: 1, Ready: true, Busy: false, Jobs: [{ ID: 'dl', Kind: 'download', Done: true }], Endpoints: [] };
    await client.call('status');
    const doneBusy = storage.get('tailscaleLocalBusy');
    const publishBody = methodBody(tailscaleNotifSrc, '  private async publish(');
    const tickBody = methodBody(tailscaleNotifSrc, '  async tick(): Promise<void> {');
    const sendBody = methodBody(tailscaleToolsSrc, '  private async sendFiles(uris: string[], peerID: string): Promise<void> {');
    return {
      downloadBusy, fallbackBusy, doneBusy,
      bundleField: tailscaleNotifSrc.includes('private bundleName: string') && tailscaleNotifSrc.includes('setBundleName(name: string)'),
      wantAgentUsesBundle: publishBody.includes('bundleName: this.bundleName') && !publishBody.includes("bundleName: 'com.singuedene.singbox'"),
      injectEntry: entrySrc.includes('this.tailscaleNotifications.setBundleName(bundle)') && entrySrc.includes('remoteTailscaleNotifications.setBundleName(bundle)'),
      injectVpn: vpnExtSrc.includes('this.tailscaleNotifications.setBundleName(info.name)'),
      publishRollback: publishBody.includes('this.seen.delete(key)'),
      tickPreservesBusy: tickBody.includes('!statusLoaded && !this.client.available()'),
      sendConsumesPending: (() => {
        const p = sendBody.indexOf('this.pendingURIs = [];');
        const s = sendBody.indexOf('TailscaleFiles.send(');
        return p > 0 && s > p;
      })()
    };
  }, {
    downloadBusy: true, fallbackBusy: true, doneBusy: false,
    bundleField: true, wantAgentUsesBundle: true, injectEntry: true, injectVpn: true,
    publishRollback: true, tickPreservesBusy: true, sendConsumesPending: true
  });

  // ---------------- 17. 版本与静态完整性 ----------------
  check('F35-17 所有修复文件通过基础静态检查（无残留旧模式）', () => {
    return {
      noHairlineMargin: !methodBody(indexSrc, '  Hairline() {').includes('margin({ left: 49 })'),
      ovpnMaxRedirects: methodBody(ovpnSrc, 'async function httpGetText(url: string): Promise<string> {').includes('maxRedirects: 0'),
      subsMaxRedirects: methodBody(subsSrc, 'export async function downloadSubscription(url: string): Promise<DownloadResult> {').includes('maxRedirects: 0'),
      vpnNoFallbackPath: !methodBody(vpnExtSrc, '  private startKernelWithTun(fd: number, attempt: number = 0, fresh: boolean = true): void {').includes('fallbackPath')
    };
  }, { noHairlineMargin: true, ovpnMaxRedirects: true, subsMaxRedirects: true, vpnNoFallbackPath: true });

  console.log('ROUND35 passed=' + passed + ' failed=' + failed);
  if (failed > 0) {
    console.log('FAILED: ' + failures.join(' | '));
    process.exit(1);
  }
})();
