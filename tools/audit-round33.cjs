'use strict';
// 第 33 轮回归：内核 NAPI 模块懒加载（只改 :vpn 扩展进程，降低它的 .so PSS）。
// 背景：VpnExtAbility.ets 顶部静态 import libentry.so（~73MB）+ libkernel_official.so（~70MB），两个内核库在
// :vpn 进程启动时都被 dlopen；真机实测 :vpn 进程 .so PSS 72~76MB（占进程 PSS 六成以上），后台多应用内存
// 紧张时最先被 LowMemoryKill。改为按当前内核异步动态 import，只映射真正使用的那一套。
// F33-1 KernelModules.ets：kernelLibName / cachedKernelApi / loadKernelApi（动态 import，只加载选中的内核并缓存）。
// F33-2 VpnExtAbility：api 可空 + k() 访问器；onCreate 异步加载 → onKernelModuleReady；
//       writeStateNow / onDestroy / fail 对 api=null 做守卫。
// F33-3 TailscaleClient.call 动态 import libentry.so；UI 进程（Index.ets）保持静态 import 未改动；
//       entry 构建配置保持原样（常量动态 import 无需 runtimeOnly）。
const fs = require('node:fs');
const path = require('node:path');
const { compiled } = require('./tailscale-test-support.cjs');

const ROOT = path.resolve(__dirname, '..');
const R = path.join(ROOT, 'harmony/Demo/entry/src/main/ets');
const index = fs.readFileSync(path.join(R, 'pages/Index.ets'), 'utf8');
const vpnExt = fs.readFileSync(path.join(R, 'vpnextension/VpnExtAbility.ets'), 'utf8');
const tailscale = fs.readFileSync(path.join(R, 'common/TailscaleClient.ets'), 'utf8');
const kernelModules = fs.readFileSync(path.join(R, 'common/KernelModules.ets'), 'utf8');
const entryProfile = fs.readFileSync(path.join(ROOT, 'harmony/Demo/entry/build-profile.json5'), 'utf8');
const entryOhPkg = fs.readFileSync(path.join(ROOT, 'harmony/Demo/entry/oh-package.json5'), 'utf8');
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
  check('V33-1 版本号提升到 1.1.22 / 1000032（三处同步）', () => ({
    appCode: /versionCode:\s*1000032\b/.test(appJson),
    appName: /versionName:\s*"1\.1\.22"/.test(appJson),
    profileCode: /versionCode:\s*1000032\b/.test(profile),
    profileName: /versionName:\s*'1\.1\.22'/.test(profile),
    signedCode: /versionCode:\s*1000032\b/.test(signedBak),
    signedName: /versionName:\s*'1\.1\.22'/.test(signedBak)
  }), { appCode: true, appName: true, profileCode: true, profileName: true, signedCode: true, signedName: true });

  // ---------------- F33-1 :vpn 进程不再静态导入两个内核库 ----------------
  check('F33-1a VpnExtAbility / TailscaleClient 不再静态 import 内核 .so，也不再有 nativeProbe/officialProbe 标识符', () => ({
    vpnStatic: /from\s*'libentry\.so'/.test(vpnExt) || /from\s*'libkernel_official\.so'/.test(vpnExt),
    tailscaleStatic: /from\s*'libentry\.so'/.test(tailscale),
    vpnProbeNames: /nativeProbe|officialProbe/.test(vpnExt),
    tailscaleProbeNames: /nativeProbe/.test(tailscale),
    vpnImportsLoader: /import \{ loadKernelApi \} from '\.\.\/common\/KernelModules';/.test(vpnExt)
  }), { vpnStatic: false, tailscaleStatic: false, vpnProbeNames: false, tailscaleProbeNames: false, vpnImportsLoader: true });

  check('F33-1b KernelModules.ets：按内核名映射模块文件、异步动态 import、按内核缓存', () => ({
    exportsAll: /export function kernelLibName\(/.test(kernelModules) && /export function cachedKernelApi\(/.test(kernelModules) &&
      /export async function loadKernelApi\(/.test(kernelModules),
    libNames: kernelModules.includes("KERNEL_LIB_NATIVE: string = 'libentry.so'") &&
      kernelModules.includes("KERNEL_LIB_OFFICIAL: string = 'libkernel_official.so'"),
    dynImportNative: kernelModules.includes("await import('libentry.so')"),
    dynImportOfficial: kernelModules.includes("await import('libkernel_official.so')"),
    noSyncLoader: kernelModules.indexOf('loadNativeModule(') < 0,
    caches: kernelModules.indexOf('loadedKernelApis.set(kernel, api)') >= 0 && kernelModules.indexOf('loadedKernelApis.get(kernel)') >= 0
  }), {
    exportsAll: true, libNames: true, dynImportNative: true, dynImportOfficial: true,
    noSyncLoader: true, caches: true
  });

  await checkAsync('F33-1c 行为：loadKernelApi 只加载被选中的内核并缓存（第二次不再 require）', async () => {
    const loads = [];
    const nativeApi = { tag: 'native' };
    const officialApi = { tag: 'official' };
    const requireStub = (name) => {
      if (name === './KernelConfig') return { KERNEL_OFFICIAL: 'official' };
      loads.push(name);
      if (name === 'libentry.so') return { default: nativeApi };
      if (name === 'libkernel_official.so') return { default: officialApi };
      throw Error('unexpected require ' + name);
    };
    const km = compiled(kernelModules, { require: requireStub });
    const nameMap = { official: km.kernelLibName('official'), ref1nd: km.kernelLibName('ref1nd'), other: km.kernelLibName('x') };
    const a1 = await km.loadKernelApi('ref1nd');
    const a2 = await km.loadKernelApi('ref1nd');
    const afterNative = { loads: loads.slice(), cachedNative: km.cachedKernelApi('ref1nd') === nativeApi, cachedOfficial: km.cachedKernelApi('official') };
    const b1 = await km.loadKernelApi('official');
    const b2 = await km.loadKernelApi('official');
    return {
      nameMap,
      aSame: a1 === nativeApi && a2 === nativeApi,
      bSame: b1 === officialApi && b2 === officialApi,
      afterNative,
      allLoads: loads,
      cachedBoth: km.cachedKernelApi('ref1nd') === nativeApi && km.cachedKernelApi('official') === officialApi
    };
  }, {
    nameMap: { official: 'libkernel_official.so', ref1nd: 'libentry.so', other: 'libentry.so' },
    aSame: true,
    bSame: true,
    afterNative: { loads: ['libentry.so'], cachedNative: true, cachedOfficial: null },
    allLoads: ['libentry.so', 'libkernel_official.so'],
    cachedBoth: true
  });

  // ---------------- F33-2 VpnExtAbility 懒加载流程 ----------------
  const onCreateBody = methodBody(vpnExt, '  onCreate(want: Want): void {');
  const readyBody = methodBody(vpnExt, '  private onKernelModuleReady(): void {');
  const writeStateBody = methodBody(vpnExt, '  private writeStateNow(): void {');
  const onDestroyBody = methodBody(vpnExt, '  onDestroy(): void {');
  const failBody = methodBody(vpnExt, '  private fail(msg: string): void {');
  check('F33-2a VpnExtAbility：api 可空 + k() 访问器 + 不再在 onCreate 同步选模块', () => ({
    nullableField: /private api:\s*KernelApi \| null = null;/.test(vpnExt),
    accessor: /private k\(\): KernelApi \{\s*return this\.api as KernelApi;\s*\}/.test(vpnExt),
    noStaticPick: onCreateBody.indexOf('nativeProbe') < 0 && onCreateBody.indexOf('officialProbe') < 0,
    usesLoader: onCreateBody.indexOf("loadKernelApi(official ? KERNEL_OFFICIAL : KERNEL_REF1ND)") >= 0,
    setsApiThenReady: onCreateBody.indexOf('this.api = api;') >= 0 && onCreateBody.indexOf('this.onKernelModuleReady();') >= 0,
    logsLoaded: onCreateBody.indexOf("'kernel module loaded lazily (official='") >= 0,
    logsLoadFailed: onCreateBody.indexOf("'kernel module load failed: '") >= 0,
    noDirectApiAccessLeft: !/this\.api\./.test(vpnExt),
    onDestroyGuarded: onDestroyBody.indexOf('if (this.api !== null) {') >= 0,
    failGuarded: failBody.indexOf('if (this.api !== null) {') >= 0,
    writeStateNullSafe: writeStateBody.indexOf('let kernelState: number = 0;') >= 0 && writeStateBody.indexOf('if (this.api !== null) {') >= 0
  }), {
    nullableField: true, accessor: true, noStaticPick: true, usesLoader: true, setsApiThenReady: true,
    logsLoaded: true, logsLoadFailed: true, noDirectApiAccessLeft: true, onDestroyGuarded: true,
    failGuarded: true, writeStateNullSafe: true
  });

  check('F33-2b onKernelModuleReady 承接原 onCreate 后半段（清旧内核 / 抓网卡 / 建连接）', () => ({
    exists: readyBody.length > 0,
    destroyingGuard: readyBody.indexOf('if (this.destroying) {') >= 0,
    staleStop: readyBody.indexOf('this.k().sbIsRunning() === 1') >= 0 && readyBody.indexOf("'stale kernel in process, stopping'") >= 0,
    captureNet: readyBody.indexOf('this.k().sbCaptureNet()') >= 0 && readyBody.indexOf('this.k().sbRecaptureNet()') >= 0,
    opensConnection: readyBody.indexOf('this.openConnectionAfterStaleStop(0);') >= 0,
    onCreateStillCleansTemp: onCreateBody.indexOf('cleanupStaleTempFiles(ctx.filesDir);') >= 0 &&
      onCreateBody.indexOf('cleanupStaleTempFiles(this.dirPath);') >= 0
  }), {
    exists: true, destroyingGuard: true, staleStop: true, captureNet: true, opensConnection: true,
    onCreateStillCleansTemp: true
  });

  await checkAsync('F33-2c 行为：写心跳在 api 未加载时写 kernel=0，不抛异常；加载后写真实 sbState', async () => {
    const states = [];
    const { Page } = compiled('export class Page {\n  private k(): KernelApi { return this.api as KernelApi; }\n' + writeStateBody + '\n}', {
      writeVpnState: (dir, phase, kernel, restarts, since, lastError, session, selfHeals) => {
        states.push(kernel);
      },
      VPN_PHASE_STARTING: 'starting'
    });
    const p = Object.assign(new Page(), { dirPath: '/data', phase: 'starting', restarts: 0, since: 1, lastError: '', session: 1, selfHeals: 0, api: null });
    p.writeStateNow();
    p.api = { sbState: () => 2 };
    p.writeStateNow();
    p.api = { sbState: () => { throw Error('native down'); } };
    p.writeStateNow();
    return states;
  }, [0, 2, 0]);

  // ---------------- F33-3 Tailscale / UI / 构建配置 ----------------
  const kbBody = methodBody(index, '  private kb(): KernelApi {');
  const tsCallBody = methodBody(tailscale, '  async call(action: string, request: TailscaleRequest = new TailscaleRequest()): Promise<TailscaleSnapshot> {');
  check('F33-3a TailscaleClient.call 动态 import libentry.so；UI 进程第37轮改为按需同步加载（不再静态映射两套内核）', () => ({
    indexNoStatic: !/import nativeProbe from 'libentry\.so';/.test(index) && !/import officialProbe from 'libkernel_official\.so';/.test(index),
    kbUsesLazyLoader: kbBody.indexOf('loadUiKernelApi(this.activeKernel)') >= 0,
    uiSyncLoaderFile: fs.readFileSync(path.join(R, 'common/KernelUiModules.ets'), 'utf8').indexOf('loadNativeModule(') >= 0,
    tailscaleDyn: tsCallBody.indexOf("await import('libentry.so')") >= 0 && tsCallBody.indexOf('ns.default') >= 0,
    tailscaleCallsProbe: tsCallBody.indexOf('probe.tailscaleRequest(') >= 0
  }), {
    indexNoStatic: true, kbUsesLazyLoader: true, uiSyncLoaderFile: true, tailscaleDyn: true, tailscaleCallsProbe: true
  });

  check('F33-3b entry 构建配置：oh-package 依赖别名存在；第37轮为 loadNativeModule 补 runtimeOnly 声明', () => ({
    depNative: entryOhPkg.indexOf('"libentry.so": "file:./src/main/cpp/types/libentry"') >= 0,
    depOfficial: entryOhPkg.indexOf('"libkernel_official.so": "file:./src/main/cpp/types/libkernel_official"') >= 0,
    runtimeOnly: entryProfile.indexOf('runtimeOnly') >= 0 &&
      entryProfile.indexOf('"libentry.so"') >= 0 && entryProfile.indexOf('"libkernel_official.so"') >= 0,
    keepsNativeOptions: entryProfile.indexOf('externalNativeOptions') >= 0
  }), { depNative: true, depOfficial: true, runtimeOnly: true, keepsNativeOptions: true });

  console.log('\nround33: ' + passed + ' passed, ' + failed + ' failed');
  if (failed > 0) {
    console.log('failures: ' + failures.join(' | '));
    process.exit(1);
  }
})();