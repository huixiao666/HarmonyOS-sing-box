'use strict';
// 真实行为驱动 KernelConfig：用真实 fs 语义实现 fileIo mock（OpenMode 位标志与 ArkTS 一致）。
const fs = require('node:fs');
const crypto = require('node:crypto');
const os = require('node:os');
const path = require('node:path');
const { compiled } = require('./tailscale-test-support.cjs');

const R = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');

// ArkTS fileIo.OpenMode: READ_ONLY=0, WRITE_ONLY=1, READ_WRITE=2, CREATE=0o100, TRUNC=0o1000
const OpenMode = { READ_ONLY: 0, WRITE_ONLY: 1, READ_WRITE: 2, CREATE: 0o100, TRUNC: 0o1000, APPEND: 0o2000 };

function makeIo() {
  const handles = new Map();
  let nextFd = 1000;
  return {
    OpenMode,
    accessSync: p => { if (!fs.existsSync(p)) { throw new Error('ENOENT'); } return true; },
    statSync: p => { const st = fs.statSync(p); return { size: st.size, isFile: () => st.isFile(), isDirectory: () => st.isDirectory() }; },
    readTextSync: p => fs.readFileSync(p, 'utf8'),
    listFileSync: p => fs.readdirSync(p),
    copyFileSync: (a, b) => fs.copyFileSync(a, b),
    mkdirSync: (p, r) => fs.mkdirSync(p, { recursive: !!r }),
    rmdirSync: p => fs.rmdirSync(p),
    unlinkSync: p => fs.unlinkSync(p),
    renameSync: (a, b) => fs.renameSync(a, b),
    openSync: (p, flags) => {
      const mode = flags ?? 0;
      // WRITE_ONLY=1 与 READ_WRITE=2 是两个独立的位，不能用 & WRITE_ONLY 判可写
      const wantWrite = (mode & (OpenMode.WRITE_ONLY | OpenMode.READ_WRITE)) !== 0;
      const wantRead = (mode & OpenMode.READ_WRITE) !== 0 || mode === OpenMode.READ_ONLY;
      const create = (mode & OpenMode.CREATE) !== 0;
      const trunc = (mode & OpenMode.TRUNC) !== 0;
      const append = (mode & OpenMode.APPEND) !== 0;
      let f;
      if (create && trunc) { f = wantRead ? 'w+' : 'w'; }
      else if (append) { f = 'a'; }
      else if (wantWrite && wantRead) { f = 'r+'; }
      else if (wantWrite) { f = 'r+'; }
      else { f = 'r'; }
      const real = fs.openSync(p, f);
      const id = nextFd++;
      handles.set(id, real);
      return { fd: id };
    },
    closeSync: h => { const real = handles.get(typeof h === 'number' ? h : h.fd); if (real !== undefined) { fs.closeSync(real); handles.delete(typeof h === 'number' ? h : h.fd); } },
    readSync: (fd, buf, opt) => {
      const real = handles.get(fd);
      const view = buf instanceof ArrayBuffer ? Buffer.from(buf) : Buffer.from(buf.buffer ?? buf);
      const offset = opt?.offset ?? 0;
      const length = opt?.length ?? view.length;
      return fs.readSync(real, view, 0, length, offset);
    },
    writeSync: (fd, data) => {
      const real = handles.get(typeof fd === 'number' ? fd : fd.fd);
      const buf = typeof data === 'string' ? Buffer.from(data, 'utf8') : Buffer.from(data instanceof ArrayBuffer ? new Uint8Array(data) : data);
      return fs.writeSync(real, buf);
    },
    // ArkTS 的 fs.writeSync(fd, string) 走的是这个重载；上面的数字 fd 版本也要能识别
    fsyncSync: () => {}
  };
}

function load() {
  const io = makeIo();
  const util = {
    TextDecoder: { create: (enc, opt) => { const impl = new TextDecoder(enc, opt); return { decodeToString: i => impl.decode(i) }; } },
    generateRandomUUID: () => crypto.randomUUID()
  };
  return compiled(fs.readFileSync(path.join(R, 'common/KernelConfig.ets'), 'utf8'), {
    require: name => {
      if (name === '@kit.CoreFileKit') { return { fileIo: io }; }
      if (name === '@kit.ArkTS') { return { util, buffer: {} }; }
      if (name === '@kit.NetworkKit') { return { http: {} }; }
      if (name === '@kit.AbilityKit') { return {}; }
      if (name === '@kit.LocalizationKit') { return {}; }
      if (name === './VpnState') { return { VPN_DESIRED_FILE: 'vpn-desired.json', UI_BG_FILE: 'ui-bg' }; }
      if (name === './AsyncControl') {
        const decoder = { create: (enc, opt) => { const impl = new TextDecoder(enc, opt); return { decodeToString: i => impl.decode(i) }; } };
        const mod = compiled(fs.readFileSync(path.join(R, 'common/AsyncControl.ets'), 'utf8'), {
          require: n => n === '@kit.ArkTS' ? { util: { TextDecoder: decoder } } : {}
        });
        return { PollGate: mod.PollGate, utf8LogTail: mod.utf8LogTail };
      }
      throw Error('Unexpected import ' + name);
    }
  }, 'KernelConfig');
}

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'kc2-'));
const kc = load();

function show(label, fn) {
  try { const v = fn(); console.log('OK    ' + label + ' => ' + (typeof v === 'string' ? v.slice(0, 120) : JSON.stringify(v))); }
  catch (e) { console.log('THROW ' + label + ' => ' + e.message); }
}

// ---- 日志裁剪：真实 6MB kernel.log，running=false 应裁到 512KB ----
const d2 = path.join(dir, 'ref1nd');
fs.mkdirSync(d2, { recursive: true });
const line = Buffer.from('2026-01-01 00:00:00 INFO sing-box started ok\n');
const many = Buffer.concat(Array.from({ length: 150000 }, () => line)); // ~7MB
fs.writeFileSync(path.join(d2, 'kernel.log'), many);
fs.writeFileSync(path.join(d2, 'warp-trace.log'), many);
console.log('裁剪前 kernel.log=' + fs.statSync(path.join(d2, 'kernel.log')).size +
  ' warp-trace.log=' + fs.statSync(path.join(d2, 'warp-trace.log')).size);

show('trimLogsByTable(running=true)', () => { kc.trimLogsByTable(d2, true); return [fs.statSync(path.join(d2, 'kernel.log')).size, fs.statSync(path.join(d2, 'warp-trace.log')).size]; });
show('trimLogsByTable(running=false)', () => { kc.trimLogsByTable(d2, false); return [fs.statSync(path.join(d2, 'kernel.log')).size, fs.statSync(path.join(d2, 'warp-trace.log')).size]; });

// 裁剪后内容必须是完整行（不出现半行 / 半个 UTF-8 字符）
const tail = fs.readFileSync(path.join(d2, 'kernel.log'), 'utf8');
console.log('裁剪后首行完整=' + /^2026-01-01 00:00:00 INFO sing-box started ok$/.test(tail.split('\n')[0]));
console.log('裁剪后末行无残字=' + !/\uFFFD/.test(tail));

// ---- 写盘：setKernelLogLevel 白名单 ----
show('setKernelLogLevel(info)', () => { kc.setKernelLogLevel(dir, 'info'); return fs.readFileSync(dir + '/log-level.json', 'utf8'); });
show('setKernelLogLevel(注入)', () => { kc.setKernelLogLevel(dir, 'info"},"x":"y'); return 'no throw'; });
show('setKernelLogLevel(trace)', () => { kc.setKernelLogLevel(dir, 'trace'); return fs.readFileSync(dir + '/log-level.json', 'utf8'); });
show('getKernelLogLevel', () => kc.getKernelLogLevel(dir));

// ---- 内核名注入 ----
show('setActiveKernel(../../etc)', () => { kc.setActiveKernel(dir, '../../etc'); return fs.readFileSync(dir + '/kernel.json', 'utf8'); });
show('kernelDir(../../etc)', () => kc.kernelDir(dir, '../../etc'));
show('getActiveKernel(注入后)', () => kc.getActiveKernel(dir));

// ---- vpnClashController 边界 ----
show('vpnClashController(非法 JSON)', () => kc.vpnClashController('not json'));
show('vpnClashController(null)', () => kc.vpnClashController('null'));
show('vpnClashController([])', () => kc.vpnClashController('[]'));

// ---- buildVpnConfigFromActive：坏配置边界 ----
const vpnRaw = Buffer.from(JSON.stringify({
  inbounds: [
    { type: 'tun', tag: 'tun-in' },
    { type: 'mixed', tag: 'mixed-in', listen: '127.0.0.1', listen_port: 7890 }
  ]
}));
const mgr = raw => ({ getRawFileContentSync: name => {
  if (name !== 'vpn-config.json') { throw new Error('unexpected rawfile ' + name); }
  return new Uint8Array(raw);
} });
let vpnCase = 0;
function vpnDir(activeText) {
  const d = path.join(dir, 'vpn-' + (++vpnCase));
  fs.mkdirSync(d, { recursive: true });
  fs.writeFileSync(path.join(d, 'active.json'), activeText);
  return d;
}

show('buildVpnConfigFromActive(顶层 null)', () => {
  const d = vpnDir('null');
  return kc.buildVpnConfigFromActive(d, mgr(vpnRaw), 'active.json');
});
show('buildVpnConfigFromActive(非法 JSON)', () => {
  const d = vpnDir('{"outbounds": [');
  return kc.buildVpnConfigFromActive(d, mgr(vpnRaw), 'active.json');
});
show('buildVpnConfigFromActive(畸形段与坏入站条目)', () => {
  const d = vpnDir(JSON.stringify({
    route: true,
    dns: { servers: [null, { type: 'local', server_port: 53 }] },
    experimental: { clash_api: [], cache_file: null },
    inbounds: [null, 7, { type: 'mixed', tag: 'mixed-in', listen: '127.0.0.1', listen_port: 7890 }]
  }));
  const out = JSON.parse(kc.buildVpnConfigFromActive(d, mgr(vpnRaw), 'active.json'));
  return {
    routeAuto: out.route.auto_detect_interface,
    dnsServers: out.dns.servers,
    controllerIsString: typeof out.experimental.clash_api.external_controller === 'string',
    secretLength: out.experimental.clash_api.secret.length,
    cachePath: out.experimental.cache_file.path === d + '/cache.db',
    inbounds: out.inbounds.map(i => i.type)
  };
});
show('buildVpnConfigFromActive(随包 vpn-config.json 顶层为 null)', () => {
  const d = vpnDir('{"outbounds":[]}');
  return kc.buildVpnConfigFromActive(d, mgr(Buffer.from('null')), 'active.json');
});

// ---- prepareKernelConfig：本地模式的畸形 experimental 仍应归一化，而不是被吞异常后原样返回 ----
function prepMgr(configText) {
  return {
    getRawFileListSync: () => [],
    getRawFileContentSync: name => {
      if (name === 'config.json') { return new Uint8Array(Buffer.from(configText)); }
      if (name === 'vpn-config.json') { return new Uint8Array(vpnRaw); }
      throw new Error('unexpected rawfile ' + name);
    }
  };
}
show('prepareKernelConfig(experimental 为 true)', () => {
  const d = path.join(dir, 'local-1');
  fs.mkdirSync(d, { recursive: true });
  const out = JSON.parse(kc.prepareKernelConfig(d, prepMgr(JSON.stringify({
    experimental: true,
    outbounds: []
  }))));
  return {
    controller: out.experimental.clash_api.external_controller,
    secretLength: out.experimental.clash_api.secret.length,
    cachePath: out.experimental.cache_file.path === d + '/cache.db',
    enabled: out.experimental.cache_file.enabled
  };
});
show('prepareKernelConfig(clash_api 为数组、cache_file 为 null)', () => {
  const d = path.join(dir, 'local-2');
  fs.mkdirSync(d, { recursive: true });
  const out = JSON.parse(kc.prepareKernelConfig(d, prepMgr(JSON.stringify({
    experimental: { clash_api: [], cache_file: null },
    outbounds: []
  }))));
  return {
    controller: out.experimental.clash_api.external_controller,
    secretLength: out.experimental.clash_api.secret.length,
    cachePath: out.experimental.cache_file.path === d + '/cache.db'
  };
});

fs.rmSync(dir, { recursive: true, force: true });
