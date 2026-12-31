'use strict';
// 第 38 轮回归：发布门禁/版本、Clash 密钥租约、VPN 自愈代次/时间戳、看门狗停止竞态、
// SIP002 尾部斜杠、provider 形态校验、节点上限与线性去重、OVPN 相对重定向、
// 致命错误精确化、VPN 文件下单串行、SSH busy 重试、通知历史基线/撤回对账、
// Taildrop 暂存下载与界面回归。
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const crypto = require('node:crypto');
const TC = require('./tailscale-test-support.cjs');
const { compiled } = TC;

const ROOT = path.resolve(__dirname, '..');
const R = path.join(ROOT, 'harmony/Demo/entry/src/main/ets');
const indexSrc = fs.readFileSync(path.join(R, 'pages/Index.ets'), 'utf8');
const kcSrc = fs.readFileSync(path.join(R, 'common/KernelConfig.ets'), 'utf8');
const subsSrc = fs.readFileSync(path.join(R, 'common/Subscriptions.ets'), 'utf8');
const ovpnSrc = fs.readFileSync(path.join(R, 'common/OvpnImport.ets'), 'utf8');
const vpnExtSrc = fs.readFileSync(path.join(R, 'vpnextension/VpnExtAbility.ets'), 'utf8');
const watchdogSrc = fs.readFileSync(path.join(R, 'watchdog/WatchdogExtension.ets'), 'utf8');
const viewSrc = fs.readFileSync(path.join(R, 'components/TailscaleTerminalView.ets'), 'utf8');
const toolsSrc = fs.readFileSync(path.join(R, 'components/TailscaleTools.ets'), 'utf8');
const settingsSrc = fs.readFileSync(path.join(R, 'components/TailscaleTerminalSettings.ets'), 'utf8');
const notifSrc = fs.readFileSync(path.join(R, 'common/TailscaleNotifications.ets'), 'utf8');
const shareSrc = fs.readFileSync(path.join(R, 'shareextension/TaildropShareAbility.ets'), 'utf8');
const buildPs = fs.readFileSync(path.join(ROOT, 'harmony/Demo/build.ps1'), 'utf8');
const verifyPs = fs.readFileSync(path.join(ROOT, 'tools/verify-release.ps1'), 'utf8');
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

function loadKC() {
  const io = TC.fileIo();
  const util = {
    TextDecoder: { create: (enc) => { const impl = new TextDecoder(enc || 'utf-8'); return { decodeToString: i => impl.decode(i) }; } },
    TextEncoder: class { encodeInto(t) { const b = Buffer.from(String(t), 'utf8'); return { byteLength: b.length, buffer: b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength), byteOffset: 0, byteLength: b.length }; } },
    generateRandomUUID: () => crypto.randomUUID()
  };
  return compiled(kcSrc, { require: name => {
    if (name === '@kit.CoreFileKit') return { fileIo: io };
    if (name === '@kit.ArkTS') return { util, buffer: TC.compatBuffer() };
    if (name === '@kit.NetworkKit') return { http: {} };
    if (name === '@kit.AbilityKit') return {};
    if (name === '@kit.LocalizationKit') return {};
    if (name === './VpnState') return { VPN_DESIRED_FILE: 'vpn-desired.json', UI_BG_FILE: 'ui-bg' };
    if (name === './AsyncControl') return TC.loadAsyncControl(io);
    throw new Error('Unexpected import ' + name);
  } });
}

function makeSubs() {
  const io = TC.fileIo();
  const util = {
    TextEncoder: class { encodeInto(t) { const b = Buffer.from(String(t), 'utf8'); return { byteLength: b.length, buffer: b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength), byteOffset: 0, byteLength: b.length }; } },
    TextDecoder: { create: (enc) => { const impl = new TextDecoder(enc || 'utf-8'); return { decodeToString: i => impl.decode(i) }; } },
    generateRandomUUID: () => crypto.randomUUID()
  };
  const bufferStub = { from: (text, enc) => { const b = Buffer.from(text, enc); return { buffer: b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) }; } };
  return compiled(subsSrc, { require: name => {
    if (name === '@kit.NetworkKit') return { http: {} };
    if (name === '@kit.CoreFileKit') return { fileIo: io };
    if (name === '@kit.ArkTS') return { util, buffer: bufferStub };
    if (name === './AsyncControl') return TC.loadAsyncControl(io);
    throw new Error('Unexpected import ' + name);
  } });
}

const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'round38-'));
const kc = loadKC();
const subs = makeSubs();

(async () => {
  check('F38-1 发布门禁：1.1.22/1000032 三处同步；构建/校验脚本不再放宽 debug 且校验签名摘要与过期 sidecar', () => ({
    version: /versionCode:\s*1000032\b/.test(appJson) && /versionName:\s*"1\.1\.22"/.test(appJson) &&
      /versionCode:\s*1000032\b/.test(profile) && /versionName:\s*'1\.1\.22'/.test(profile) &&
      /versionCode:\s*1000032\b/.test(signedBak) && /versionName:\s*'1\.1\.22'/.test(signedBak),
    buildArgs: buildPs.includes("$verifyArgs = @{ Hap = ($built") && buildPs.includes("if ($BuildMode -eq 'debug') { $verifyArgs['AllowDebug'] = $true }") &&
      !buildPs.includes('-AllowUnsigned -AllowDebug') && buildPs.includes('$built.Count -eq 0'),
    verifyHardened: verifyPs.includes('ExpectedVersionName') && verifyPs.includes('$RequireSidecar') &&
      verifyPs.includes("verify-app success") && verifyPs.includes("return 'invalid'") &&
      verifyPs.includes('.sha256 指向的文件名过期') && verifyPs.includes('zip 含不安全条目路径') &&
      verifyPs.includes("'invalid'  {")
  }), { version: true, buildArgs: true, verifyHardened: true });

  check('F38-2 Clash 密钥：活锁租约内不被删除，陈旧锁由 reclaim 串行回收', () => {
    const dir = fs.mkdtempSync(path.join(tmpRoot, 'secret-'));
    const lock = dir + '/clash-secret.json.lock';
    fs.mkdirSync(lock);
    const t0 = Date.now();
    const secret = kc.ensureClashSecret(dir);
    const elapsed = Date.now() - t0;
    const body = methodBody(kcSrc, 'export function ensureClashSecret(dir: string): string {');
    return {
      format: /^[0-9a-f]{64}$/.test(secret), elapsedAtLeastLease: elapsed >= 1200,
      lockGone: !fs.existsSync(lock), reclaimGone: !fs.existsSync(lock + '.reclaim'),
      serializedReclaim: body.includes('const reclaim: string') && body.includes('fs.mkdirSync(reclaim)') &&
        body.includes('ageMs > staleLeaseMs') && body.includes('fs.rmdirSync(reclaim)') &&
        !/fs\.mkdirSync\(lock\);\s*\} catch \(e\) \{[\s\S]{0,120}fs\.rmdirSync\(lock\)/.test(body)
    };
  }, { format: true, elapsedAtLeastLease: true, lockGone: true, reclaimGone: true, serializedReclaim: true });

  check('F38-3 VPN 自愈：每轮重建先作废旧连接代次，进入 STARTING 刷新 since，启动前刷新 Clash base', () => {
    const startBody = methodBody(vpnExtSrc, '  private startKernelWithTun(fd: number, attempt: number = 0, fresh: boolean = true): void {');
    const selfBody = methodBody(vpnExtSrc, '  private selfHeal(reason: string, force: boolean = false): void {');
    const rebuild = methodBody(vpnExtSrc, '  private healRebuild(seq: number, round: number): void {');
    const startPos = startBody.indexOf('this.phase = VPN_PHASE_STARTING;');
    const selfPos = selfBody.indexOf('this.phase = VPN_PHASE_STARTING;');
    const genPos = rebuild.indexOf('this.connGen++;');
    return {
      startSince: startPos >= 0 && startBody.indexOf('this.since = Date.now();', startPos) > startPos,
      selfSince: selfPos >= 0 && selfBody.indexOf('this.since = Date.now();', selfPos) > selfPos,
      rebuildToken: genPos >= 0 && genPos < rebuild.indexOf('this.k().sbStop();', genPos),
      clashRefresh: startBody.includes('this.clashApiBase = vpnClashApiBase(this.dirPath);') &&
        startBody.indexOf('this.clashApiBase = vpnClashApiBase') < startBody.indexOf('this.k().sbStart(configText)')
    };
  }, { startSince: true, selfSince: true, rebuildToken: true, clashRefresh: true });

  check('F38-4 看门狗：重启 IPC 前与链式重排前都二次确认 desired，停止后不再拉起/续链', () => {
    const checkBody = methodBody(watchdogSrc, '  private checkAndHeal(dir: string): HealCategory {');
    const startBody = methodBody(watchdogSrc, '  private startVpnExtension(dir: string, stopFirst: boolean = false): boolean {');
    const startNowBody = methodBody(watchdogSrc, '  private startVpnNow(dir: string, want: Want): Promise<void> {');
    const scheduleBody = methodBody(watchdogSrc, '  private scheduleNext(dir: string, category: HealCategory): void {');
    return {
      callerHandlesFalse: checkBody.includes('if (!this.startVpnExtension(dir, freshState))') && checkBody.includes("return 'stop';", checkBody.indexOf('startVpnExtension(dir, freshState)')),
      startDesiredGuard: startBody.includes('if (!isVpnDesired(dir))') && startNowBody.includes('if (!isVpnDesired(dir))') && startNowBody.indexOf('isVpnDesired(dir)') < startNowBody.indexOf('startVpnExtensionAbility(want)') && startBody.includes('return false;'),
      scheduleDesiredGuard: scheduleBody.includes("if (category !== 'stop' && !isVpnDesired(dir))") && scheduleBody.includes("category = 'stop';")
    };
  }, { callerHandlesFalse: true, startDesiredGuard: true, scheduleDesiredGuard: true });

  check('F38-5 SIP002 尾部斜杠/plugin 可解析，旧版 base64 分支不受影响', () => {
    const b64 = Buffer.from('aes-128-gcm:pass', 'utf8').toString('base64');
    const plugin = subs.parseNodeLinks('ss://' + b64 + '@a.example.com:8388/?plugin=obfs-local%3Bobfs%3Dhttp#tag')[0];
    const plainSlash = subs.parseNodeLinks('ss://' + b64 + '@b.example.com:8388/#tag')[0];
    const v6 = subs.parseNodeLinks('ss://' + b64 + '@[::1]:8388/?plugin=obfs-local%3Bobfs%3Dhttp#v6')[0];
    return {
      plugin: plugin ? plugin.plugin : '', pluginPort: plugin ? plugin.server_port : 0,
      plainTag: plainSlash ? plainSlash.tag : '', plainServer: plainSlash ? plainSlash.server : '',
      v6Server: v6 ? v6.server : '', legacyBranchUnchanged: subsSrc.indexOf("if (hostPort.endsWith('/'))") >= 0 && subsSrc.indexOf("if (hostPort.endsWith('/'))") < subsSrc.indexOf('const decoded: string = decodeBase64(rest);')
    };
  }, { plugin: 'obfs-local', pluginPort: 8388, plainTag: 'tag', plainServer: 'b.example.com', v6Server: '::1', legacyBranchUnchanged: true });

  check('F38-6 provider 形态校验不再只看 scheme 前缀', () => {
    const validVmess = 'vmess://' + Buffer.from(JSON.stringify({ v: '2', add: 'a.example.com', port: '443', id: '11111111-2222-4333-8444-555555555555' })).toString('base64');
    const encEmpty = Buffer.from('vless://', 'utf8').toString('base64');
    return [
      subs.looksLikeProviderNodes('vless://'), subs.looksLikeProviderNodes('hy2://'),
      subs.looksLikeProviderNodes(encEmpty), subs.looksLikeProviderNodes(validVmess),
      subs.looksLikeProviderNodes('hy2://pw@a.example.com:443#h'), subs.looksLikeProviderNodes('vless://11111111-2222-4333-8444-555555555555@a.example.com:443')
    ];
  }, [false, false, false, true, true, true]);

  check('F38-7 订阅节点上限 5000，超限拒绝；5000 个同名 tag 线性去重且唯一', () => {
    const template = JSON.stringify({ outbounds: [
      { type: 'urltest', tag: 'auto', outbounds: ['DIRECT'] },
      { type: 'selector', tag: 'S', outbounds: ['DIRECT'] },
      { type: 'direct', tag: 'DIRECT' }
    ] });
    const nodes = Array.from({ length: 5000 }, () => ({ type: 'vless', tag: 'A', server: 'a.example.com' }));
    const t0 = Date.now();
    const out = JSON.parse(subs.buildStaticSubscriptionConfig(template, nodes));
    const elapsed = Date.now() - t0;
    const tags = out.outbounds.filter(o => o.server === 'a.example.com').map(o => o.tag);
    let limitError = '';
    try { subs.buildStaticSubscriptionConfig(template, nodes.concat([{ type: 'vless', tag: 'B', server: 'b.example.com' }])); }
    catch (e) { limitError = e.message; }
    return { count: tags.length, unique: new Set(tags).size, last: tags[tags.length - 1],
      fast: elapsed < 3000, limitRejected: limitError.includes('上限') && limitError.includes('5000') };
  }, { count: 5000, unique: 5000, last: 'A #5000', fast: true, limitRejected: true });

  check('F38-8 OVPN 相对重定向只取 base 的路径，不把 query/fragment 当目录', () => {
    const ov = compiled(ovpnSrc, { require: name => {
      if (name === '@kit.NetworkKit') return { http: { RequestMethod: { GET: 'GET' }, HttpDataType: { STRING: 'string' } }, connection: {} };
      throw new Error('Unexpected import ' + name);
    } }, 'OvpnImport');
    return {
      query: ov.toAbsoluteUrl('https://a.example.com/dir/file.ovpn?next=/x', 'next.ovpn'),
      fragment: ov.toAbsoluteUrl('https://a.example.com/dir/file.ovpn#frag/ment', 'next.ovpn'),
      originOnly: ov.toAbsoluteUrl('https://a.example.com?x=/y', 'next.ovpn'),
      root: ov.toAbsoluteUrl('https://a.example.com/a/b', '/root.ovpn'),
      absolute: ov.toAbsoluteUrl('https://a.example.com/a/b', 'https://b.example.com/f.ovpn')
    };
  }, { query: 'https://a.example.com/dir/next.ovpn', fragment: 'https://a.example.com/dir/next.ovpn',
    originOnly: 'https://a.example.com/next.ovpn', root: 'https://a.example.com/root.ovpn', absolute: 'https://b.example.com/f.ovpn' });

  check('F38-9 泛化「内核启动失败：」不再被判永久，具体 parse config 仍为永久', () => {
    const body = methodBody(indexSrc, '  private isFatalConfigError(msg: string): boolean {');
    const { Checker } = compiled('export class Checker {' + NL + body + NL + '}');
    const c = new Checker();
    const wd = methodBody(watchdogSrc, '  private isPermanentFailure(msg: string): boolean {');
    const wc = compiled('export class C {' + NL + wd + NL + '}').C;
    const w = new wc();
    return {
      uiTransient: c.isFatalConfigError('内核启动失败：bind: address already in use'),
      uiOom: c.isFatalConfigError('内核启动失败：memory allocation failed'),
      uiConfig: c.isFatalConfigError('内核启动失败：parse config: missing inbound'),
      wdTransient: w.isPermanentFailure('内核启动失败：bind: address already in use'),
      wdConfig: w.isPermanentFailure('随包 vpn-config.json 解析失败：bad json')
    };
  }, { uiTransient: false, uiOom: false, uiConfig: true, wdTransient: false, wdConfig: true });

  await checkAsync('F38-10 VPN 文件下单串行：两个并发调用按顺序各写各的 id，均能拿到响应', async () => {
    const wrapper = methodBody(indexSrc, '  private async sendVpnAction(kind: string, group: string, target: string, mode: string): Promise<boolean> {');
    const once = methodBody(indexSrc, '  private async sendVpnActionOnce(kind: string, group: string, target: string, mode: string): Promise<boolean> {');
    const nextId = methodBody(indexSrc, '  private nextActionId(): number {');
    const src = 'export class Sender {' + NL + 'constructor(){this.vpnActionChain=Promise.resolve();this.actionSerial=0;this.lastVpnActionError="";this.disposed=false;}' + NL +
      'ctxDir(){return "/d";}' + NL + 'async sleep(ms){await new Promise(r=>setTimeout(r,0));}' + NL + nextId + NL + wrapper + NL + once + NL + '}';
    const order = []; const ids = []; let last = null;
    const { Sender } = compiled(src, {
      writeTextAtomic: (p, payload) => { if (p.endsWith('/action-req.json')) { last = JSON.parse(payload); order.push(last.kind); ids.push(last.id); } },
      setTimeout, clearTimeout,
      fs: { readTextSync: () => JSON.stringify({ id: last ? last.id : 0, ok: true, error: '' }) }
    });
    const s = new Sender();
    const results = await Promise.all([s.sendVpnAction('select', 'g', 'a', ''), s.sendVpnAction('mode', '', '', 'rule')]);
    return { results, order, uniqueIds: ids.length === 2 && ids[0] !== ids[1], chainIsPromise: typeof s.vpnActionChain.then === 'function' };
  }, { results: [true, true], order: ['select', 'mode'], uniqueIds: true, chainIsPromise: true });

  await checkAsync('F38-11 SSH busy 队列满：同一块有界重试且保序，不丢后续块', async () => {
    const sendBody = methodBody(viewSrc, '  private send(data: string): void {');
    const { Terminal } = compiled('export class Terminal {' + NL + sendBody + NL + '}', {
      TailscaleRequest: class { constructor() { this.Tag = ''; this.JobID = ''; this.Data = ''; } },
      setTimeout, clearTimeout
    });
    const maxChars = Math.floor(64 * 1024 / 3) * 4;
    const calls = []; let busy = true;
    const term = Object.assign(new Terminal(), {
      alive: true, phase: 'running', job: { Tag: 't', ID: 'j' }, writes: Promise.resolve(),
      client: { call: async (action, request) => {
        calls.push(request.Data.length);
        if (request.Data.length === 10 && request.Data[0] === 'A' && busy) { busy = false; throw new Error('Terminal input is busy; retry'); }
      } }
    });
    term.send('A'.repeat(maxChars + 10));
    term.send('B'.repeat(10));
    await new Promise(r => setTimeout(r, 350));
    const callsAtEnd = calls.slice();
    const term2 = Object.assign(new Terminal(), {
      alive: true, phase: 'running', job: { Tag: 't', ID: 'j' }, writes: Promise.resolve(),
      client: { call: async () => { callsAtEnd.push('stop'); term2.phase = 'finished'; throw new Error('Terminal input is busy; retry'); } }
    });
    term2.send('C'.repeat(10));
    await new Promise(r => setTimeout(r, 150));
    return { calls, retriedAndOrdered: calls.join(',') === [maxChars, 10, 10, 10].join(','), stopped: callsAtEnd.filter(x => x === 'stop').length === 1 };
  }, { calls: [87380, 10, 10, 10], retriedAndOrdered: true, stopped: true });

  await checkAsync('F38-12 通知：恢复/首次启用只建历史基线不重播，新完成才通知，移除任务会撤回旧通知', async () => {
    const state = { enabled: true, permission: true, background: true, published: [], cancelled: [], jobs: [] };
    state.jobs = [
      { Kind: 'send', ID: 'old-send', Tag: 't', Phase: 'done', Done: true, Size: 100, Progress: 100, Name: 'f', PeerName: 'p', Error: '' },
      { Kind: 'ssh', ID: 'old-ssh', Tag: 't', NoticeSerial: 0, Done: true, ExitCode: 0, Name: 's', Error: '' }
    ];
    const nm = { SlotType: { SERVICE_INFORMATION: 1 }, ContentType: { NOTIFICATION_CONTENT_BASIC_TEXT: 1 },
      isNotificationEnabled: async () => state.permission,
      publish: async req => { state.published.push(req); }, cancel: async id => { state.cancelled.push(id); },
      getActiveNotifications: async () => [] };
    class FakeClient { constructor(d) { this.directory = d; } available() { return true; } async call() { return { Generation: 1, Jobs: state.jobs.slice(), Endpoints: [] }; } }
    const { TailscaleNotifications } = compiled(notifSrc, {
      require: name => {
        if (name === '@kit.NotificationKit') return { notificationManager: nm };
        if (name === '@kit.AbilityKit') return { common: {}, wantAgent: { OperationType: { START_ABILITY: 1 }, WantAgentFlags: { UPDATE_PRESENT_FLAG: 1 }, getWantAgent: async () => ({}) } };
        if (name === './TailscaleClient') return { TailscaleClient: FakeClient };
        if (name === './KernelConfig') return { getActiveKernel: () => 'ref1nd', kernelDir: (root, k) => root + '/' + k };
        if (name === './VpnState') return { isUiBackground: () => state.background, readVpnState: () => null };
        if (name === './TailscaleNotificationPreferences') return { tailscaleNotificationsEnabled: () => state.enabled };
        throw new Error('placeholder');
        throw new Error('Unexpected import ' + name);
      },
      AppStorage: { setOrCreate: () => {} }
    });
    const n = new TailscaleNotifications();
    Object.assign(n, { directory: '/d/ref1nd', timer: 1, epoch: 0, vpnOwner: true, client: new FakeClient('/d/ref1nd'), seen: new Map() });
    await n.tick(); const afterBaseline = state.published.length;
    state.jobs.push({ Kind: 'send', ID: 'new-1', Tag: 't', Phase: 'done', Done: true, Size: 100, Progress: 100, Name: 'n', PeerName: 'p', Error: '' });
    await n.tick(); const afterNew = state.published.length;
    state.enabled = false; await n.tick(); state.enabled = true; await n.tick(); const afterReenable = state.published.length;
    const beforeReenableCancelled = state.cancelled.length;
    state.jobs = state.jobs.filter(j => j.ID !== 'new-1'); await n.tick();
    state.jobs.push({ Kind: 'send', ID: 'new-2', Tag: 't', Phase: 'done', Done: true, Size: 100, Progress: 100, Name: 'm', PeerName: 'p', Error: '' });
    await n.tick(); const afterAnother = state.published.length;
    return { afterBaseline, afterNew, afterReenable, afterAnother, pruned: state.cancelled.length > beforeReenableCancelled };
  }, { afterBaseline: 0, afterNew: 1, afterReenable: 1, afterAnother: 2, pruned: true });

  check('F38-13 界面与分享卫生：字体先存盘后删文件、ping 归属对端/失败保留、导出失败清理、设置逐字段类型校验、文本总量预算', () => {
    const load = methodBody(indexSrc, '  private loadUiSettings(): void {');
    const share = methodBody(indexSrc, '  private async shareConfigFile(name: string): Promise<void> {');
    const stopPing = methodBody(toolsSrc, '  private stopPing(): void {');
    const ping = methodBody(toolsSrc, '  private ping(): TailscaleJob | undefined {');
    const cancelPos = stopPing.indexOf("client.call('job-cancel', request)");
    return {
      fontSaveBeforeDelete: /if \(this\.save\(\)\) \{\s*try \{ fs\.unlinkSync\(path\); \} catch \(_\) \{\}/.test(settingsSrc),
      settingTypeGuards: load.includes("typeof o['updateSource'] === 'string'") && load.includes("typeof o['remoteJson'] !== 'string'") &&
        load.includes("typeof o['activeConfig'] === 'string'") && load.includes("typeof o['chatTheme'] === 'string'"),
      exportCleanup: share.includes('targetTouched = true;') && share.includes('if (targetTouched && targetUri.length > 0)') && share.includes('fs.unlinkSync(targetUri)'),
      shareBudget: shareSrc.includes('MAX_SHARED_TOTAL_BYTES: number = 16 * 1024 * 1024') && shareSrc.includes('totalTextBytes + enc.length > MAX_SHARED_TOTAL_BYTES') && shareSrc.includes('break;'),
      pingBound: ping.includes('pingPeerID') && ping.includes('PingTag') === false && ping.includes('job.Tag !== this.pingTag'),
      pingStopRetains: cancelPos > 0 && stopPing.indexOf("this.pingJobID = '';") > cancelPos && stopPing.includes('if (this.pingJobID === jobID)') &&
        toolsSrc.includes('this.selectPeer(peer.StableID)') && toolsSrc.includes('this.selectPeer(endpoint.Self!.StableID)'),
      vpnActionQueued: indexSrc.includes('private vpnActionChain: Promise<void> = Promise.resolve();') && indexSrc.includes('return await this.sendVpnActionOnce(')
    };
  }, { fontSaveBeforeDelete: true, settingTypeGuards: true, exportCleanup: true, shareBudget: true, pingBound: true, pingStopRetains: true, vpnActionQueued: true });

  console.log('round38 audit: ' + passed + ' passed, ' + failed + ' failed');
  if (failed > 0) { console.log('FAILED: ' + failures.join(' | ')); process.exitCode = 1; }
})().catch(e => { console.error(e); process.exitCode = 1; });
