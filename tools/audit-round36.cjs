'use strict';
// 第 36 轮回归：本机代理端口/入站规范化、Clash 密钥并发、VPN 配置校验、
// 订阅用量继承/手动启动/竞态守卫、OVPN 端口与内嵌凭据、SS 插件/Trojan REALITY/DNS 出站、
// Tailscale 忙态/分片/并发下载/结束轮询/字体/通知、崩溃恢复写失败 fail-closed、
// 长时任务晚取消、动作回调代次、sleep Promise 清理、watchdog 永久错误精确判定。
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
const entrySrc = fs.readFileSync(path.join(R, 'entryability/EntryAbility.ets'), 'utf8');
const clientSrc = fs.readFileSync(path.join(R, 'common/TailscaleClient.ets'), 'utf8');
const viewSrc = fs.readFileSync(path.join(R, 'components/TailscaleTerminalView.ets'), 'utf8');
const toolsSrc = fs.readFileSync(path.join(R, 'components/TailscaleTools.ets'), 'utf8');
const settingsSrc = fs.readFileSync(path.join(R, 'components/TailscaleTerminalSettings.ets'), 'utf8');
const notifSrc = fs.readFileSync(path.join(R, 'common/TailscaleNotifications.ets'), 'utf8');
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
async function checkAsync(label, fn, expected) {
  let got;
  try { got = await fn(); } catch (e) { got = { threw: e.message }; }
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
  return compiled(kcSrc, {
    require: name => {
      if (name === '@kit.CoreFileKit') return { fileIo: io };
      if (name === '@kit.ArkTS') return { util, buffer: TC.compatBuffer() };
      if (name === '@kit.NetworkKit') return { http: {} };
      if (name === '@kit.AbilityKit') return {};
      if (name === '@kit.LocalizationKit') return {};
      if (name === './VpnState') return { VPN_DESIRED_FILE: 'vpn-desired.json', UI_BG_FILE: 'ui-bg' };
      if (name === './AsyncControl') return TC.loadAsyncControl(io);
      throw new Error('Unexpected import ' + name);
    }
  }, 'KernelConfig');
}

function makeSubs() {
  const io = TC.fileIo();
  const util = {
    TextEncoder: class { encodeInto(t) { const b = Buffer.from(String(t), 'utf8'); return { byteLength: b.length, buffer: b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength), byteOffset: 0, byteLength: b.length }; } },
    TextDecoder: { create: (enc) => { const impl = new TextDecoder(enc || 'utf-8'); return { decodeToString: i => impl.decode(i) }; } },
    generateRandomUUID: () => crypto.randomUUID()
  };
  const bufferStub = { from: (text, enc) => {
    const b = Buffer.from(text, enc);
    return { buffer: b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) };
  } };
  return compiled(subsSrc, {
    require: name => {
      if (name === '@kit.NetworkKit') return { http: {} };
      if (name === '@kit.CoreFileKit') return { fileIo: io };
      if (name === '@kit.ArkTS') return { util, buffer: bufferStub };
      if (name === './AsyncControl') return TC.loadAsyncControl(io);
      throw new Error('Unexpected import ' + name);
    }
  }, 'Subscriptions');
}

const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'round36-'));
const kc = loadKC();

(async () => {
  // ---------------- 1. 本机代理端口识别 ----------------
  check('F36-1 localProxyPort 只采信回环/通配监听的 mixed/http 入站', () => {
    const lp = (o) => kc.localProxyPort(JSON.stringify(o));
    return {
      mixedLoopback: lp({ inbounds: [{ type: 'mixed', tag: 'm', listen: '127.0.0.1', listen_port: 7891 }] }),
      socksOnly: lp({ inbounds: [{ type: 'socks', tag: 's', listen: '127.0.0.1', listen_port: 1080 }] }),
      lanMixed: lp({ inbounds: [{ type: 'mixed', tag: 'm', listen: '192.168.1.2', listen_port: 7892 }] }),
      wildcardMixed: lp({ inbounds: [{ type: 'mixed', tag: 'm', listen: '0.0.0.0', listen_port: 7895 }] }),
      httpNoListen: lp({ inbounds: [{ type: 'http', tag: 'h', listen_port: 8080 }] }),
      tunOnly: lp({ inbounds: [{ type: 'tun', tag: 'tun-in' }] }),
      invalid: kc.localProxyPort('not json')
    };
  }, {
    mixedLoopback: 7891, socksOnly: 7890, lanMixed: 7890, wildcardMixed: 7895,
    httpNoListen: 8080, tunOnly: 7890, invalid: 7890
  });

  // ---------------- 2. proxyOnlyConfig 注入本机 mixed ----------------
  check('F36-2 proxyOnlyConfig 保留可用回环 mixed；否则注入避开占用端口/标签的 local-mixed-in', () => {
    const run = (o) => { const t = kc.proxyOnlyConfig(JSON.stringify(o)); const p = JSON.parse(t); return { p, port: kc.localProxyPort(t) }; };
    const kept = run({ inbounds: [
      { type: 'tun', tag: 'tun-in' },
      { type: 'mixed', tag: 'local-mixed-in', listen: '127.0.0.1', listen_port: 7892 }
    ] });
    const socks = run({ inbounds: [{ type: 'socks', tag: 's', listen: '127.0.0.1', listen_port: 1080 }], services: [{ listen_port: 7890 }] });
    const conflict = run({ inbounds: [
      { type: 'socks', tag: 'local-mixed-in', listen: '127.0.0.1', listen_port: 1080 },
      { type: 'mixed', tag: 'lan', listen: '192.168.1.5', listen_port: 7890 }
    ] });
    const many = run({ services: [{ listen_port: 7890 }, { listen_port: 7891 }], inbounds: [{ type: 'socks', listen_port: 7892 }] });
    const socksInjected = socks.p.inbounds.find(i => i.tag === 'local-mixed-in');
    const conflictInjected = conflict.p.inbounds.find(i => i.tag === 'local-mixed-in-2');
    const manyInjected = many.p.inbounds.find(i => i.type === 'mixed');
    return {
      keptCount: kept.p.inbounds.length, keptMixed: kept.p.inbounds.filter(i => i.type === 'mixed').length,
      keptPort: kept.port,
      socksCount: socks.p.inbounds.length, socksPort: socksInjected ? socksInjected.listen_port : 0,
      socksListen: socksInjected ? socksInjected.listen : '', socksDetectedPort: socks.port,
      conflictTag: conflictInjected ? conflictInjected.tag : '', conflictPort: conflictInjected ? conflictInjected.listen_port : 0,
      manyPort: manyInjected ? manyInjected.listen_port : 0
    };
  }, {
    keptCount: 1, keptMixed: 1, keptPort: 7892,
    socksCount: 2, socksPort: 7891, socksListen: '127.0.0.1', socksDetectedPort: 7891,
    conflictTag: 'local-mixed-in-2', conflictPort: 7891,
    manyPort: 7893
  });

  // ---------------- 3. Clash 密钥并发 ----------------
  check('F36-3 ensureClashSecret 原子锁选主/回收崩溃锁/以落盘最终值为准', () => {
    const d1 = path.join(tmpRoot, 'secret1');
    fs.mkdirSync(d1);
    const s1 = kc.ensureClashSecret(d1);
    const s2 = kc.ensureClashSecret(d1);
    const d2 = path.join(tmpRoot, 'secret2');
    fs.mkdirSync(d2);
    const staleLock = d2 + '/clash-secret.json.lock';
    fs.mkdirSync(staleLock);
    const staleAt = new Date(Date.now() - 5000);
    fs.utimesSync(staleLock, staleAt, staleAt);
    const t0 = Date.now();
    const s3 = kc.ensureClashSecret(d2);
    const elapsed = Date.now() - t0;
    const body = methodBody(kcSrc, 'export function ensureClashSecret(dir: string): string {');
    return {
      format: /^[0-9a-f]{64}$/.test(s1) && /^[0-9a-f]{64}$/.test(s3),
      idempotent: s1 === s2,
      lockGone: !fs.existsSync(d1 + '/clash-secret.json.lock'),
      staleRecovered: !fs.existsSync(staleLock) && !fs.existsSync(staleLock + '.reclaim'),
      waited: elapsed >= 250,
      staticLock: body.includes('const lock: string = dir + ' + String.fromCharCode(39) + '/' + String.fromCharCode(39) + ' + CLASH_SECRET_FILE + ' + String.fromCharCode(39) + '.lock' + String.fromCharCode(39) + ';') &&
        body.includes('fs.mkdirSync(lock);') && body.includes('const staleLeaseMs: number = 2500;') &&
        body.includes('fs.statSync(lock).mtime * 1000') && body.includes('fs.rmdirSync(reclaim);'),
      finalDisk: body.includes('const finalSecret: string = readClashSecret(dir);') && body.includes('return finalSecret;')
    };
  }, {
    format: true, idempotent: true, lockGone: true, staleRecovered: true, waited: true,
    staticLock: true, finalDisk: true
  });

  // ---------------- 4. VPN 派生配置校验 ----------------
  check('F36-4 vpnActiveConfigUsable 拒绝缺鉴权/tun/auto_detect/local DNS 的残留配置', () => {
    const vdir = path.join(tmpRoot, 'vpn');
    fs.mkdirSync(vdir);
    const secret = 'a'.repeat(64);
    fs.writeFileSync(vdir + '/clash-secret.json', JSON.stringify({ secret: secret }));
    const make = () => ({
      inbounds: [{ type: 'tun', tag: 'tun-in' }],
      route: { auto_detect_interface: true },
      experimental: { clash_api: { external_controller: '127.0.0.1:9090', secret: secret } },
      dns: { servers: [{ type: 'udp', server: '223.5.5.5' }] }
    });
    const mutate = (fn) => { const c = make(); fn(c); return kc.vpnActiveConfigUsable(JSON.stringify(c), vdir); };
    return [
      kc.vpnActiveConfigUsable(JSON.stringify(make()), vdir),
      mutate(c => { c.experimental.clash_api.secret = 'b'.repeat(64); }),
      mutate(c => { c.experimental.clash_api.external_controller = '0.0.0.0:9090'; }),
      mutate(c => { c.route.auto_detect_interface = false; }),
      mutate(c => { c.inbounds = [{ type: 'mixed', listen: '127.0.0.1', listen_port: 7890 }]; }),
      mutate(c => { c.dns.servers = [{ type: 'local' }]; }),
      mutate(c => { delete c.experimental.clash_api; }),
      kc.vpnActiveConfigUsable('not json', vdir),
      kc.vpnActiveConfigUsable(JSON.stringify(make()), path.join(tmpRoot, 'absent'))
    ];
  }, [true, false, false, false, false, false, false, false, false]);

  // ---------------- 5. Index 行为/守卫静态 ----------------
  check('F36-5 Index 用量继承/手动启动/竞态守卫/订阅重复检查/资源读取上限', () => {
    const update = methodBody(indexSrc, '  private async updateSubscription(');
    const start = methodBody(indexSrc, '  private startKernel(): void {');
    const pick = methodBody(indexSrc, '  private pickKernel(): void {');
    const startVpn = methodBody(indexSrc, '  private startVpn(auto: boolean = false, fallback: boolean = true): void {');
    const restore = methodBody(indexSrc, '  private restoreVpnState(): void {');
    const pageShow = methodBody(indexSrc, '  private onPageShowVpnKick(): void {');
    const factory = methodBody(indexSrc, '  private async factoryReset(): Promise<void> {');
    const doFactory = methodBody(indexSrc, '  private async doFactoryReset(): Promise<void> {');
    const add = methodBody(indexSrc, '  private async doAddSubscription(): Promise<void> {');
    const ovpn = methodBody(indexSrc, '  private async ovpnPickFile(): Promise<void> {');
    const proxy = methodBody(indexSrc, '  private proxyOptions(');
    const localStart = methodBody(indexSrc, '  private async startLocalKernel(): Promise<void> {');
    const stats = methodBody(indexSrc, '  private async loadStats(): Promise<void> {');
    const iface = methodBody(indexSrc, '  private async loadIfaceStats(): Promise<void> {');
    const reset = methodBody(indexSrc, '  private resetIface(): void {');
    const fatal = methodBody(indexSrc, '  private isFatalConfigError(msg: string): boolean {');
    const usageAt = update.indexOf('applyUsageSnapshot(');
    return {
      usageInherited: update.includes('next.usedUpload = current.usedUpload;') && update.includes('next.usedDownload = current.usedDownload;') &&
        update.includes('next.usedTotal = current.usedTotal;') && update.includes('next.usedExpire = current.usedExpire;') &&
        update.includes('next.usageAt = current.usageAt;') && usageAt > 0 &&
        update.indexOf('next.usedUpload = current.usedUpload;') < usageAt,
      manualStartNonAuto: start.includes('this.startVpn(false);') && !start.includes('this.starting = true;'),
      desiredGuards: pick.includes('isVpnDesired(this.filesRoot())') && factory.includes('isVpnDesired(this.filesRoot())') &&
        doFactory.includes('this.writeConfigBackup(dir, backup)') &&
        doFactory.split('this.writeConfigBackup(dir, backup)').length - 1 === 2,
      factoryGuards: pageShow.includes('this.disposed || this.factoryBusy') &&
        startVpn.includes('this.disposed || this.factoryBusy || this.vpnOn') &&
        restore.includes('this.factoryBusy || this.vpnOn') && factory.includes('this.factoryBusy = true;'),
      addConflictTwice: add.split('同名配置或订阅已存在').length - 1 === 2 &&
        add.split('loadSubscriptions(filesDir).some(').length - 1 === 2,
      ovpnPick: ovpn.includes('this.ovpnBusy = true;') && ovpn.includes('this.ovpnBusy = false;') &&
        ovpn.includes('const maxBytes: number = 2 * 1024 * 1024;') && ovpn.includes('this.readUriText(uris[0], maxBytes)') &&
        ovpn.includes('new util.TextEncoder().encodeInto(content).byteLength'),
      localPort: proxy.includes('port: this.localProxyPort') && localStart.includes('this.localProxyPort = localProxyPort(cfg);') &&
        indexSrc.includes('private localProxyPort: number = 7890;'),
      statsGuard: stats.includes('const session: number = this.kernelSession;') &&
        stats.includes('if (this.disposed || session !== this.kernelSession || wasVpn !== this.vpnOn || this.vpnOn)') &&
        stats.split('this.applyConnFile()').length - 1 === 1 && stats.includes('if (!this.disposed && !this.vpnOn)'),
      ifaceGuard: reset.includes('this.ifaceSeq++;') && iface.includes('const seq: number = this.ifaceSeq;') &&
        iface.split('seq !== this.ifaceSeq').length - 1 >= 3 && iface.includes('if (!this.disposed && seq === this.ifaceSeq)'),
      fatalPrecise: fatal.includes(String.fromCharCode(39) + 'parse config' + String.fromCharCode(39)) &&
        fatal.includes(String.fromCharCode(39) + 'outbound not found' + String.fromCharCode(39)) &&
        !fatal.includes(String.fromCharCode(39) + 'invalid' + String.fromCharCode(39)) &&
        !fatal.includes(String.fromCharCode(39) + 'unsupported' + String.fromCharCode(39)) &&
        !fatal.includes(String.fromCharCode(39) + 'duplicate' + String.fromCharCode(39)) &&
        !fatal.includes(String.fromCharCode(39) + '配置' + String.fromCharCode(39))
    };
  }, {
    usageInherited: true, manualStartNonAuto: true, desiredGuards: true, factoryGuards: true,
    addConflictTwice: true, ovpnPick: true, localPort: true, statsGuard: true, ifaceGuard: true,
    fatalPrecise: true
  });

  // ---------------- 6. readUriText 行为 ----------------
  check('F36-6 readUriText stat.size=0 时流式读到 EOF；已知大小短读拼满；超限拒绝且关闭句柄', () => {
    const body = methodBody(indexSrc, '  private readUriText(uri: string, maxBytes: number = 16 * 1024 * 1024): string {');
    const util = { TextDecoder: { create: () => ({ decodeToString: (bytes) => Buffer.from(bytes).toString('utf8') }) } };
    const readerFor = (chunks, declaredSize) => {
      let idx = 0;
      const s = { opened: 0, closed: 0, reads: 0 };
      const fakeFs = {
        OpenMode: { READ_ONLY: 0 },
        openSync: (p, mode) => { s.opened++; return { fd: 7 }; },
        statSync: (fd) => ({ size: declaredSize }),
        readSync: (fd, buf) => {
          s.reads++;
          const c = chunks[idx] || Buffer.alloc(0);
          idx++;
          const n = Math.min(c.length, buf.byteLength);
          new Uint8Array(buf, 0, n).set(c.subarray(0, n));
          return n;
        },
        closeSync: () => { s.closed++; }
      };
      const { Reader } = compiled('export class Reader {' + NL + body + NL + '}', { fs: fakeFs, util });
      return { reader: new Reader(), stats: s };
    };
    const a = readerFor([Buffer.from('héllo'), Buffer.from(' world'), Buffer.alloc(0)], 0);
    const zero = a.reader.readUriText('uri', 1024);
    const b = readerFor([Buffer.from('abc'), Buffer.from('defgh')], 8);
    const short = b.reader.readUriText('uri', 1024);
    const c = readerFor([Buffer.from('abcde')], 0);
    let zeroErr = '';
    try { c.reader.readUriText('uri', 4); } catch (e) { zeroErr = e.message; }
    const d = readerFor([], 10);
    let declaredErr = '';
    try { d.reader.readUriText('uri', 5); } catch (e) { declaredErr = e.message; }
    return {
      zero, zeroClosed: a.stats.closed, zeroOpened: a.stats.opened, zeroReads: a.stats.reads,
      short, shortClosed: b.stats.closed, shortReads: b.stats.reads,
      zeroOverflow: zeroErr.includes('文件过大'), zeroOverflowClosed: c.stats.closed,
      declaredOverflow: declaredErr.includes('文件过大'), declaredReads: d.stats.reads,
      declaredClosed: d.stats.closed
    };
  }, {
    zero: 'héllo world', zeroClosed: 1, zeroOpened: 1, zeroReads: 3,
    short: 'abcdefgh', shortClosed: 1, shortReads: 2,
    zeroOverflow: true, zeroOverflowClosed: 1,
    declaredOverflow: true, declaredReads: 0, declaredClosed: 1
  });

  // ---------------- 7. 订阅 SS 插件/端口/Trojan REALITY/静态 DNS ----------------
  check('F36-7 SS 插件字段、严格端口、Trojan REALITY、静态模板保留 dns 出站', () => {
    const mod = makeSubs();
    const UUID = '11111111-1111-1111-1111-111111111111';
    const b64 = Buffer.from('aes-128-gcm:pass').toString('base64');
    const enc = (s) => encodeURIComponent(s);
    const ssLines = [
      'ss://' + b64 + '@a.example.com:8388?plugin=' + enc('obfs-local;obfs=http;obfs-host=example.com') + '#o1',
      'ss://' + b64 + '@b.example.com:8388?plugin=' + enc('simple-obfs;obfs=http') + '#o2',
      'ss://' + b64 + '@c.example.com:8388?plugin=' + enc('v2ray-plugin;mode=websocket;host=x.example.com') + '#o3',
      'ss://' + b64 + '@d.example.com:8388?plugin=' + enc('kcptun') + '#bad'
    ];
    const ss = mod.parseNodeLinks(ssLines.join(NL));
    const ssSummary = ss.map(o => ({ tag: o.tag, plugin: o.plugin, opts: o.plugin_opts || '', port: o.server_port }));
    const jsonSub = JSON.stringify({ outbounds: [
      { type: 'shadowsocks', tag: 'ok', server: 'a.example.com', server_port: 8388, method: 'aes-128-gcm', password: 'pw', plugin: 'simple-obfs', plugin_opts: 'obfs=http' },
      { type: 'shadowsocks', tag: 'unknown', server: 'a.example.com', server_port: 8388, method: 'aes-128-gcm', password: 'pw', plugin: 'kcptun' },
      { type: 'shadowsocks', tag: 'badopts', server: 'a.example.com', server_port: 8388, method: 'aes-128-gcm', password: 'pw', plugin: 'obfs-local', plugin_opts: 7 }
    ] });
    const js = mod.parseNodeLinks(jsonSub);
    const sip = mod.parseNodeLinks(JSON.stringify({ servers: [
      { server: 'a.example.com', server_port: 8388, method: 'aes-128-gcm', password: 'pw', remarks: 's1', plugin: 'simple-obfs', plugin_opts: 'obfs=http' },
      { server: 'a.example.com', server_port: 8388, method: 'aes-128-gcm', password: 'pw', remarks: 's2', plugin: 'kcptun' },
      { server: 'a.example.com', server_port: 8388, method: 'aes-128-gcm', password: 'pw', remarks: 's3', plugin: 'obfs-local', plugin_opts: 5 }
    ] }));
    const badPorts = [
      mod.parseNodeLinks('vless://' + UUID + '@a.example.com:70000#a').length,
      mod.parseNodeLinks('vless://' + UUID + '@a.example.com:8443abc#a').length,
      mod.parseNodeLinks('vless://' + UUID + '@[::1]:70000#a').length,
      mod.parseNodeLinks('trojan://pass@a.example.com:70000#a').length,
      mod.parseNodeLinks('ss://' + b64 + '@a.example.com:90000#a').length,
      mod.parseNodeLinks('vless://' + UUID + '@a.example.com:65535#a')[0].server_port
    ];
    const v6 = mod.parseNodeLinks('vless://' + UUID + '@[::1]:443#v6')[0];
    const pbk = Buffer.alloc(32, 7).toString('base64url');
    const tr = mod.parseNodeLinks('trojan://pass@a.example.com:443?security=reality&pbk=' + pbk + '&sid=abcd&fp=chrome#T')[0];
    const badTr = [
      mod.parseNodeLinks('trojan://pass@a.example.com:443?security=reality&pbk=abc#T').length,
      mod.parseNodeLinks('trojan://pass@a.example.com:443?security=reality#T').length
    ];
    const tpl = JSON.stringify({
      outbounds: [
        { type: 'dns', tag: 'dns-out' },
        { type: 'selector', tag: '📦 sing-box', outbounds: ['DIRECT'] },
        { type: 'direct', tag: 'DIRECT' }
      ],
      route: { rules: [{ outbound: 'dns-out' }] }
    });
    const out = JSON.parse(mod.buildStaticSubscriptionConfig(tpl, mod.parseNodeLinks('vless://' + UUID + '@a.example.com:443#node1')));
    const dnsOut = out.outbounds.find(o => o.tag === 'dns-out');
    const redirects = {
      query: mod.resolveHttpsRedirectUrl('https://a.example.com/x/y?q=1', '?new=2'),
      fragment: mod.resolveHttpsRedirectUrl('https://a.example.com/x/y?q=1#old', '#new')
    };
    return {
      redirects,
      ssSummary,
      jsonTags: js.map(o => o.tag), jsonPlugin: js[0] ? js[0].plugin : '',
      sipTags: sip.map(o => o.tag), sipPlugin: sip[0] ? sip[0].plugin : '', sipOpts: sip[0] ? sip[0].plugin_opts : '',
      badPorts, v6: { server: v6.server, port: v6.server_port },
      trojan: {
        hasReality: !!(tr.tls && tr.tls.reality), enabled: !!(tr.tls && tr.tls.reality && tr.tls.reality.enabled),
        pbk: tr.tls && tr.tls.reality ? tr.tls.reality.public_key : '',
        sid: tr.tls && tr.tls.reality ? tr.tls.reality.short_id : '',
        fp: tr.tls && tr.tls.utls ? tr.tls.utls.fingerprint : ''
      },
      badTr,
      redirects,
      staticDns: { kept: !!dnsOut, type: dnsOut ? dnsOut.type : '', nodeAdded: out.outbounds.some(o => o.tag === 'node1'),
        ruleKept: out.route.rules.some(r => r.outbound === 'dns-out') }
    };
  }, {
    redirects: {
      query: 'https://a.example.com/x/y?new=2',
      fragment: 'https://a.example.com/x/y?q=1#new'
    },
    ssSummary: [
      { tag: 'o1', plugin: 'obfs-local', opts: 'obfs=http;obfs-host=example.com', port: 8388 },
      { tag: 'o2', plugin: 'obfs-local', opts: 'obfs=http', port: 8388 },
      { tag: 'o3', plugin: 'v2ray-plugin', opts: 'mode=websocket;host=x.example.com', port: 8388 }
    ],
    jsonTags: ['ok'], jsonPlugin: 'obfs-local',
    sipTags: ['s1'], sipPlugin: 'obfs-local', sipOpts: 'obfs=http',
    badPorts: [0, 0, 0, 0, 0, 65535],
    v6: { server: '::1', port: 443 },
    trojan: { hasReality: true, enabled: true, pbk: Buffer.alloc(32, 7).toString('base64url'), sid: 'abcd', fp: 'chrome' },
    badTr: [0, 0],
    staticDns: { kept: true, type: 'dns', nodeAdded: true, ruleKept: true }
  });

  // ---------------- 8. OVPN 端口/内嵌凭据/外部告警/重定向 ----------------
  await checkAsync('F36-8 OVPN 非法端口跳过、内嵌 auth-user-pass、外部文件告警、query/fragment 重定向', async () => {
    const urls = [];
    const queue = [];
    const fakeHttp = {
      RequestMethod: { GET: 'GET' }, HttpDataType: { STRING: 'string' },
      createHttp: () => ({
        request: async (u, opts) => { urls.push(u); return queue.shift(); },
        destroy: () => {}
      })
    };
    const mod = compiled(ovpnSrc, {
      require: name => {
        if (name === '@kit.NetworkKit') return { http: fakeHttp, connection: {} };
        throw new Error('Unexpected import ' + name);
      }
    }, 'OvpnImport');
    const tpl = JSON.stringify({ outbounds: [
      { type: 'selector', tag: '📦 sing-box', outbounds: ['DIRECT'] },
      { type: 'direct', tag: 'DIRECT' }
    ] });
    const base = ['client', 'proto udp'];
    let portErr = '';
    try {
      mod.convertOvpnToSingBoxConfig(base.concat(['remote a.example.com 443abc']).join(NL), '', '', {}, tpl);
    } catch (e) { portErr = e.message; }
    const r = mod.convertOvpnToSingBoxConfig(base.concat([
      'remote good.example.com 1194',
      'remote bad.example.com 99999',
      'remote good2.example.com 443 udp'
    ]).join(NL), '', '', {}, tpl);
    const cfg = JSON.parse(r.config);
    const servers = cfg.endpoints[0].servers.map(s => s.server + ':' + s.server_port + '/' + s.network);
    const w = r.warnings.join(' | ');
    const r2 = mod.convertOvpnToSingBoxConfig(base.concat([
      'remote a.example.com 1194', '<auth-user-pass>', 'alice', 'secretpw', '</auth-user-pass>'
    ]).join(NL), '', '', {}, tpl);
    const ep2 = JSON.parse(r2.config).endpoints[0];
    const rUi = mod.convertOvpnToSingBoxConfig(base.concat([
      'remote a.example.com 1194', '<auth-user-pass>', 'alice', 'secretpw', '</auth-user-pass>'
    ]).join(NL), 'bob', 'uipass', {}, tpl);
    const epUi = JSON.parse(rUi.config).endpoints[0];
    const r3 = mod.convertOvpnToSingBoxConfig(base.concat([
      'remote a.example.com 1194', 'auth-user-pass creds.txt'
    ]).join(NL), '', '', {}, tpl);
    const w3 = r3.warnings.join(' | ');
    queue.push({ responseCode: 302, header: { Location: '?new=1' }, result: '' });
    queue.push({ responseCode: 302, header: { Location: '#frag' }, result: '' });
    queue.push({ responseCode: 200, header: {}, result: ['client', 'proto udp', 'remote a.example.com 1194'].join(NL) });
    const text = await mod.downloadOvpnText('https://a.example.com/dir/file.ovpn?old=1');
    return {
      portErr: portErr.includes('没有找到有效') && portErr.includes('443abc'),
      servers, warnInvalid: w.includes('99999') && w.includes('bad.example.com'),
      embedded: { user: ep2.username, pass: ep2.password, retry: ep2.auth_retry, used: r2.summary.usedAuth },
      uiPriority: { user: epUi.username, pass: epUi.password },
      externalWarn: w3.includes('外部凭据文件') && w3.includes('creds.txt') && w3.includes('auth-user-pass'),
      urls, textOk: text.includes('remote a.example.com 1194')
    };
  }, {
    portErr: true,
    servers: ['good.example.com:1194/udp', 'good2.example.com:443/udp'],
    warnInvalid: true,
    embedded: { user: 'alice', pass: 'secretpw', retry: 'nointeract', used: true },
    uiPriority: { user: 'bob', pass: 'uipass' },
    externalWarn: true,
    urls: ['https://a.example.com/dir/file.ovpn?old=1', 'https://a.example.com/dir/file.ovpn?new=1', 'https://a.example.com/dir/file.ovpn?new=1#frag'],
    textOk: true
  });

  // ---------------- 9. Tailscale 行为 ----------------
  await checkAsync('F36-9 Tailscale 非 status 响应不清 busy；SSH 输入分片且经 writes 链串行', async () => {
    const storage = new Map();
    let response = { Generation: 1, Ready: true, Busy: false, Jobs: [{ ID: 'dl', Kind: 'download', Done: false }], Endpoints: [] };
    const probeStub = { tailscaleRequest: async () => JSON.stringify(response) };
    const callBody = methodBody(clientSrc, '  async call(action: string, request: TailscaleRequest = new TailscaleRequest()): Promise<TailscaleSnapshot> {');
    const { Client } = compiled('export class Client {' + NL + callBody + NL + '}', {
      fs: { accessSync: () => true },
      require: name => (name === 'libentry.so' ? { default: probeStub } : {}),
      TailscaleRequest: class { constructor() { this.Action = ''; this.Generation = 0; } },
      AppStorage: { setOrCreate: (k, v) => storage.set(k, v) }
    });
    const client = Object.assign(new Client(), { generation: 1, directory: '/ref1nd' });
    await client.call('status');
    const afterStatus = storage.get('tailscaleLocalBusy');
    response = { Generation: 1, Ready: true, Busy: false, Jobs: [], Endpoints: [] };
    await client.call('file-read', {});
    const afterFileRead = storage.get('tailscaleLocalBusy');
    await client.call('status');
    const afterStatusClear = storage.get('tailscaleLocalBusy');
    response = { Generation: 1, Ready: true, Busy: true, Jobs: [], Endpoints: [] };
    await client.call('file-chunk', {});
    const afterBusyTrue = storage.get('tailscaleLocalBusy');
    const sendBody = methodBody(viewSrc, '  private send(data: string): void {');
    const { Terminal } = compiled('export class Terminal {' + NL + sendBody + NL + '}', {
      TailscaleRequest: class { constructor() { this.Tag = ''; this.JobID = ''; this.Data = ''; } }
    });
    const maxChars = Math.floor(64 * 1024 / 3) * 4;
    const calls = [];
    let active = 0;
    let maxActive = 0;
    const term = Object.assign(new Terminal(), {
      job: { Tag: 't', ID: 'j' },
      writes: Promise.resolve(),
      client: { call: async (action, request) => {
        active++;
        if (active > maxActive) maxActive = active;
        calls.push(action + ':' + request.Data.length);
        await new Promise(r => setTimeout(r, 2));
        active--;
      } }
    });
    const data1 = 'A'.repeat(maxChars + 10);
    term.send(data1);
    term.send('B'.repeat(10));
    await new Promise(r => setTimeout(r, 40));
    const lengths = calls.map(s => Number(s.split(':')[1]));
    return {
      busy: [afterStatus, afterFileRead, afterStatusClear, afterBusyTrue],
      chunkCount: calls.length, actions: calls.map(s => s.split(':')[0]), lengths,
      maxActive, ordered: lengths.join(',') === [maxChars, 10, 10].join(','),
      totalCharsOk: lengths.reduce((a, b) => a + b, 0) === data1.length + 10
    };
  }, {
    busy: [true, true, false, true],
    chunkCount: 3, actions: ['ssh-input', 'ssh-input', 'ssh-input'], lengths: [87380, 10, 10],
    maxActive: 1, ordered: true, totalCharsOk: true
  });

  // ---------------- 10. Tailscale 静态 ----------------
  check('F36-10 SSH 结束停止轮询；下载并发保护与 nameKey；字体上限/孤儿清理；通知切换目录撤销', () => {
    const send = methodBody(viewSrc, '  private send(data: string): void {');
    const poll = methodBody(viewSrc, '  private async poll(): Promise<void> {');
    const resume = methodBody(viewSrc, '  private resumePolling(): void {');
    const fileAction = methodBody(toolsSrc, '  private async fileAction(file: TaildropFile, action: string, context: EndpointContext): Promise<void> {');
    const importFont = methodBody(settingsSrc, '  private async importFont(): Promise<void> {');
    const tick = methodBody(notifSrc, '  async tick(): Promise<void> {');
    const dirPos = tick.indexOf('this.directory = directory;');
    const cancelBeforeDir = dirPos > 0 ? tick.lastIndexOf('await this.cancelSeen();', dirPos) : -1;
    const availPos = tick.indexOf('if (!this.client.available()) {');
    return {
      sendChunk: send.includes('const maxChars: number = Math.floor(64 * 1024 / 3) * 4;') && send.includes('this.writes = this.writes.then('),
      pollStops: poll.includes(String.fromCharCode(39) + 'finished' + String.fromCharCode(39)) &&
        poll.indexOf('clearInterval(this.timer);') > poll.indexOf('this.phase = ' + String.fromCharCode(39) + 'finished' + String.fromCharCode(39) + ';') &&
        poll.includes('this.timer = -1;'),
      resumeGuard: resume.includes('this.phase === ' + String.fromCharCode(39) + 'finished' + String.fromCharCode(39)),
      downloadGuard: toolsSrc.includes('private activeDownloads: Set<string> = new Set();') &&
        fileAction.includes('const downloadKey: string = context.tag + ' + String.fromCharCode(39) + '|' + String.fromCharCode(39) + ' + file.Name;') &&
        fileAction.includes('if (this.activeDownloads.has(downloadKey)) {') &&
        fileAction.includes('this.activeDownloads.add(downloadKey);') &&
        fileAction.indexOf('if (this.activeDownloads.has(downloadKey)) {') < fileAction.indexOf('await TailscaleFiles.download(') &&
        fileAction.lastIndexOf('this.activeDownloads.delete(downloadKey);') > fileAction.indexOf('finally {') &&
        fileAction.includes('TailscaleFiles.nameKey(file.Name)'),
      fontGuard: settingsSrc.includes('private save(): boolean {') &&
        importFont.includes('this.preferences.fonts.length >= 64') &&
        importFont.indexOf('this.preferences.fonts.length >= 64') < importFont.indexOf('fs.openSync(uris[0]') &&
        importFont.includes('source.name && source.name.length > 0 ? source.name : ' + String.fromCharCode(39) + 'font.bin' + String.fromCharCode(39)) &&
        importFont.includes('if (!this.save())') && importFont.includes('fs.unlinkSync(path);'),
      notifyDirSwitch: cancelBeforeDir > tick.indexOf('if (directory !== this.directory) {') && cancelBeforeDir < dirPos &&
        tick.indexOf('await this.cancelSeen();', availPos) > availPos
    };
  }, {
    sendChunk: true, pollStops: true, resumeGuard: true, downloadGuard: true, fontGuard: true, notifyDirSwitch: true
  });

  // ---------------- 11. EntryAbility / VpnExt / Watchdog ----------------
  check('F36-11 崩溃恢复 fail-closed；长时任务晚取消回收；sleep 清理；动作代次；VPN 配置校验；watchdog 精确永久错误', () => {
    const recovery = methodBody(entrySrc, '  private recoveryAllowed(recovered: boolean): boolean {');
    const keepAlive = methodBody(entrySrc, '  private async doStartKeepAlive(): Promise<void> {');
    const clearTimers = methodBody(vpnExtSrc, '  private clearTimers(): void {');
    const sleep = methodBody(vpnExtSrc, '  private sleep(ms: number): Promise<void> {');
    const protect = methodBody(vpnExtSrc, '  private async protectProcess(conn: vpnExtension.VpnConnection): Promise<boolean> {');
    const action = methodBody(vpnExtSrc, '  private actionTick(');
    const startTun = methodBody(vpnExtSrc, '  private startKernelWithTun(fd: number, attempt: number = 0, fresh: boolean = true): void {');
    const watchdog = methodBody(watchdogSrc, '  private isPermanentFailure(msg: string): boolean {');
    const permanentStart = watchdog.indexOf('const permanent: string[] = [');
    const permanentEnd = watchdog.indexOf('];', permanentStart);
    const permanentArray = permanentStart >= 0 && permanentEnd > permanentStart ? watchdog.slice(permanentStart, permanentEnd) : '';
    const permanentBranch = methodBody(watchdogSrc, '        if (this.isPermanentFailure(info.msg)) {');
    const writeFailedPos = recovery.indexOf('recovery state write failed');
    const startAtPos = keepAlive.indexOf('const startRequestedAt: number = Date.now();');
    const startAwaitPos = keepAlive.indexOf('await backgroundTaskManager.startBackgroundRunning(this.context, BG_MODES, agent);');
    const lateCancelPos = keepAlive.indexOf('this.lastCancelAt >= startRequestedAt');
    const stopLatePos = keepAlive.indexOf('await backgroundTaskManager.stopBackgroundRunning(this.context, notif.continuousTaskId);');
    const keepAliveAfterPos = keepAlive.indexOf('this.keepAliveOn = true;', startAtPos);
    const q = String.fromCharCode(39);
    return {
      recoveryFailClosed: writeFailedPos > 0 && recovery.slice(writeFailedPos).includes('return false;') &&
        recovery.indexOf('recovery state write failed') < recovery.indexOf('return recent.length <= 3'),
      keepAliveLateCancel: keepAlive.includes('const startRequestedAt: number = Date.now();') &&
        startAwaitPos > startAtPos && lateCancelPos > startAwaitPos && stopLatePos > lateCancelPos &&
        keepAliveAfterPos > stopLatePos && keepAlive.includes('this.userCancelledKeepAlive'),
      sleeps: vpnExtSrc.includes('interface PendingSleep {') && vpnExtSrc.includes('private sleeps: PendingSleep[] = [];') &&
        clearTimers.includes('const pending: PendingSleep[] = this.sleeps;') && clearTimers.includes('pending[i].resolve();') &&
        sleep.includes('const entry: PendingSleep = { id: -1, resolve: resolve };') && sleep.includes('this.sleeps.push(entry);') &&
        sleep.includes('const si: number = this.sleeps.indexOf(entry);'),
      protectGuard: protect.indexOf('if (this.destroying)') > 0 && protect.indexOf('if (this.destroying)') < protect.indexOf('await conn.protectProcessNet();'),
      actionGen: action.includes('const actionGen: number = this.connGen;') &&
        action.includes('if (this.destroying || actionGen !== this.connGen || this.phase === VPN_PHASE_RUNNING)') === false &&
        action.includes('this.destroying || actionGen !== this.connGen || this.phase !== VPN_PHASE_RUNNING') &&
        action.includes('if (!this.destroying && actionGen === this.connGen && this.phase === VPN_PHASE_RUNNING)'),
      tunValidate: startTun.includes('configText.length > 0 && !vpnActiveConfigUsable(configText, this.dirPath)') &&
        startTun.includes(q + '__vpn_fallback_no_active_config__' + q),
      watchdogPrecise: permanentArray.length > 0 &&
        permanentArray.includes(q + 'parse config' + q) && permanentArray.includes(q + 'outbound not found' + q) &&
        !permanentArray.includes(q + 'invalid' + q) && !permanentArray.includes(q + 'unsupported' + q) &&
        !permanentArray.includes(q + 'duplicate' + q) && !permanentArray.includes(q + '配置' + q) &&
        permanentBranch.length > 0 && !permanentBranch.includes('clearAllRestartBudget')
    };
  }, {
    recoveryFailClosed: true, keepAliveLateCancel: true, sleeps: true, protectGuard: true,
    actionGen: true, tunValidate: true, watchdogPrecise: true
  });

  console.log('round36 audit: ' + passed + ' passed, ' + failed + ' failed');
  if (failed > 0) {
    console.log('FAILED: ' + failures.join(' ; '));
    process.exitCode = 1;
  }
  try { fs.rmSync(tmpRoot, { recursive: true, force: true }); } catch (e) {}
})();
