'use strict';
/*
 * Round 18 regression: execute real ArkTS source through TypeScript transpilation.
 * F18-1 export/share byte semantics and short-write handling
 * F18-2 subscription config filename normalization is bounded and idempotent
 * F18-3 reserved-name parity (tailscale-terminal) and case-insensitive rejection
 * F18-4 URI/log short reads, bounded allocation, import byte limit
 * F18-5 malformed traffic.json does not corrupt connection stats/lists
 * F18-6 cleanLogs reports actually freed bytes and failures
 * F18-7 TailscaleFiles.safeName avoids collisions near the 200-byte limit
 */
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const assert = require('node:assert/strict');
const { compiled } = require('./tailscale-test-support.cjs');

const R = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');
const TMP = fs.mkdtempSync(path.join(os.tmpdir(), 'singbox-r18-'));
const ts = require(process.env.ARKTS_TYPESCRIPT || 'typescript');
let passed = 0;
let failed = 0;
const failures = [];
function record(label, error) {
  if (error) {
    failed++;
    failures.push(label);
    console.log('FAIL ' + label + ' :: ' + (error && error.stack ? error.stack.split('\n').slice(0, 5).join(' | ') : String(error)));
  } else {
    passed++;
    console.log('OK   ' + label);
  }
}
function check(label, fn) {
  let error = null;
  try { fn(); } catch (e) { error = e; }
  record(label, error);
}
async function checkAsync(label, fn) {
  let error = null;
  try { await fn(); } catch (e) { error = e; }
  record(label, error);
}
let tmpSeq = 0;
function tmpDir(prefix) {
  const dir = path.join(TMP, prefix + '-' + (++tmpSeq));
  fs.mkdirSync(dir, { recursive: true });
  return dir;
}
function methods(file, names) {
  const source = fs.readFileSync(path.join(R, file + '.ets'), 'utf8');
  return names.map(name => {
    const match = new RegExp('^  (?:private )?(?:async )?' + name + '\\(', 'm').exec(source);
    assert.ok(match, 'Missing method ' + name);
    const start = match.index;
    const brace = source.indexOf('{', start);
    const scanner = ts.createScanner(ts.ScriptTarget.Latest, true, ts.LanguageVariant.Standard, source.slice(brace));
    let depth = 0;
    let token;
    while ((token = scanner.scan()) !== ts.SyntaxKind.EndOfFileToken) {
      if (token === ts.SyntaxKind.OpenBraceToken) { depth++; }
      if (token === ts.SyntaxKind.CloseBraceToken && --depth === 0) { return source.slice(start, brace + scanner.getTextPos()); }
    }
    throw new Error('Unterminated method ' + name);
  }).join('\n');
}
function functionDecl(file, name) {
  const source = fs.readFileSync(path.join(R, file + '.ets'), 'utf8');
  const match = new RegExp('^(?:export )?function ' + name + '\\(', 'm').exec(source);
  assert.ok(match, 'Missing function ' + name);
  const start = match.index;
  const brace = source.indexOf('{', start);
  const scanner = ts.createScanner(ts.ScriptTarget.Latest, true, ts.LanguageVariant.Standard, source.slice(brace));
  let depth = 0;
  let token;
  while ((token = scanner.scan()) !== ts.SyntaxKind.EndOfFileToken) {
    if (token === ts.SyntaxKind.OpenBraceToken) { depth++; }
    if (token === ts.SyntaxKind.CloseBraceToken && --depth === 0) { return source.slice(start, brace + scanner.getTextPos()); }
  }
  throw new Error('Unterminated function ' + name);
}
function loneSurrogate(text) {
  for (let i = 0; i < text.length; i++) {
    const c = text.charCodeAt(i);
    if (c >= 0xd800 && c <= 0xdbff) {
      const n = i + 1 < text.length ? text.charCodeAt(i + 1) : 0;
      if (n < 0xdc00 || n > 0xdfff) { return true; }
      i++;
    } else if (c >= 0xdc00 && c <= 0xdfff) { return true; }
  }
  return false;
}
const OpenMode = { READ_ONLY: 0, WRITE_ONLY: 1, READ_WRITE: 2, CREATE: 0o100, TRUNC: 0o1000, APPEND: 0o2000 };

// ======================= F18-1 export/share =======================
console.log('--- F18-1 config export/share byte semantics ---');
function loadSubscriptionsModule() {
  const io = {
    OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
    accessSync: p => { if (!fs.existsSync(p)) { throw new Error('ENOENT'); } return true; },
    readTextSync: p => fs.readFileSync(p, 'utf8'),
    openSync: p => ({ fd: fs.openSync(p, 'w') }),
    closeSync: f => fs.closeSync(f.fd),
    writeSync: (fd, data) => require('./tailscale-test-support.cjs').nodeWrite(fd, data),
    renameSync: (a, b) => fs.renameSync(a, b),
    unlinkSync: p => fs.unlinkSync(p)
  };
  return compiled(fs.readFileSync(path.join(R, 'common/Subscriptions.ets'), 'utf8'), {
    require: name => {
      if (name === '@kit.NetworkKit') { return { http: {} }; }
      if (name === '@kit.CoreFileKit') { return { fileIo: io }; }
      if (name === '@kit.ArkTS') {
        return {
          util: {
            TextDecoder: { create: () => ({ decodeToString: bytes => Buffer.from(bytes).toString('utf8') }) },
            // 与 SDK 一致：encodeInto 返回 Uint8Array（真实字节内容），调用方按 byteLength 或按字节写盘都能工作
            TextEncoder: class { encodeInto(text) { return new Uint8Array(Buffer.from(text, 'utf8')); } }
          },
          buffer: { from: (text, enc) => { const b = Buffer.from(text, enc); return { buffer: b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) }; } }
        };
      }
      if (name === './AsyncControl') { return require('./tailscale-test-support.cjs').loadAsyncControl(io); }
      if (name === './ConfigFiles') {
        return {
          RESERVED_CONFIG_BASES: [
            'traffic', 'vpn-config', 'kernel-config', 'dashboard', 'subscriptions', 'vpn-active', 'ui-settings',
            'tailscale-terminal', 'kernel', 'vpn-state', 'vpn-restarts', 'vpn-desired', 'log-level', 'proxies',
            'recovery', 'delay-req', 'delay-res', 'warp-masque-identity', 'providers', 'action-req', 'action-res',
            'clash-config', 'clash-secret', 'restart-budget-ui', 'restart-budget-ext', 'restart-budget-watchdog'
          ]
        };
      }
      throw new Error('Unexpected import ' + name);
    }
  }, 'Subscriptions');
}
const subs = loadSubscriptionsModule();

// 第19轮起 Index 的若干方法改为调用 AsyncControl 的短写安全写入函数。这些方法用括号扫描抽取后
// 单独编译，引入名字需要显式注入；实现直接取自真实的 common/AsyncControl.ets，并用同一份 fsImpl 写盘。
// （r19-window）未找到真实模块时抛错而不是静默忽略，避免把「没注入」误当作行为差异。
function r19AsyncControl(fsImpl) {
  const helpers = require('./tailscale-test-support.cjs').loadAsyncControl(fsImpl);
  return { PollGate: helpers.PollGate, utf8LogTail: helpers.utf8LogTail, writeAllText: helpers.writeAllText, writeAllBytesView: helpers.writeAllBytesView };
}
function makeIndexExporter(fsImpl, pickerImpl, ctx, toasts) {
  const asyncControl = r19AsyncControl(fsImpl);
  return compiled('export class IndexExportOps {\n' + methods('pages/Index', ['shareConfigFile', 'exportFile']) + '\n}', {
    fs: fsImpl,
    picker: pickerImpl,
    getContext: () => ctx,
    util: { TextEncoder: class { encodeInto(text) { return new Uint8Array(Buffer.from(text, 'utf8')); } } },
    PollGate: asyncControl.PollGate, utf8LogTail: asyncControl.utf8LogTail,
    writeAllText: asyncControl.writeAllText, writeAllBytesView: asyncControl.writeAllBytesView,
    toast: msg => toasts.push(msg)
  }).IndexExportOps;
}
function realPickerClass(saveFn) {
  return {
    DocumentSaveOptions: class { constructor() { this.newFileNames = []; } },
    DocumentViewPicker: class { constructor(_ctx) {} async save(opts) { return saveFn(opts); } }
  };
}
function realFileIo(overrides) {
  return Object.assign({
    OpenMode,
    readTextSync: p => fs.readFileSync(p, 'utf8'),
    openSync: (p, mode) => {
      const flags = (mode & OpenMode.TRUNC) ? 'w' : ((mode & OpenMode.CREATE) ? 'w' : 'r');
      return { fd: fs.openSync(p, flags) };
    },
    writeSync: (fd, data) => {
      const value = typeof data === 'string' ? data : Buffer.from(data instanceof ArrayBuffer ? new Uint8Array(data) : data);
      return fs.writeSync(fd, value);
    },
    closeSync: file => fs.closeSync(file.fd),
    statSync: file => fs.fstatSync(file.fd),
    readSync: (fd, buf, opt) => {
      const view = Buffer.from(buf);
      return fs.readSync(fd, view, 0, opt && opt.length !== undefined ? opt.length : view.length, opt && opt.offset !== undefined ? opt.offset : null);
    },
    copyFileSync: (a, b) => fs.copyFileSync(a, b),
    unlinkSync: p => fs.unlinkSync(p),
    accessSync: p => fs.accessSync(p)
  }, overrides || {});
}

function testExportFallback() {
  const created = [];
  const dir = tmpDir('export-src');
  const outDir = tmpDir('export-dst');
  const payload = Buffer.from(JSON.stringify({ pad: 'abcdef0123456789'.repeat(15000), tag: '导出' }), 'utf8');
  fs.writeFileSync(path.join(dir, 'big.json'), payload);
  const dest = path.join(outDir, 'big.json');
  const existing = new Map();
  let nextFd = 500;
  const handles = new Map();
  const io = realFileIo({
    copyFileSync: () => { throw new Error('EACCES: force chunk fallback'); },
    openSync: (p, mode) => {
      const readOnly = (mode & (OpenMode.WRITE_ONLY | OpenMode.READ_WRITE | OpenMode.CREATE | OpenMode.TRUNC)) === 0;
      const real = fs.openSync(p, readOnly ? 'r' : 'w');
      const id = nextFd++;
      handles.set(id, { real, readOnly });
      return { fd: id };
    },
    statSync: file => {
      if (typeof file === 'number') { return fs.fstatSync(handles.get(file).real); }
      return fs.statSync(file);
    },
    readSync: (fd, buf, opt) => {
      const h = handles.get(fd);
      if (!h) { throw new Error('bad fd ' + fd); }
      const view = Buffer.from(buf);
      return fs.readSync(h.real, view, 0, opt && opt.length !== undefined ? opt.length : view.length, opt && opt.offset !== undefined ? opt.offset : 0);
    },
    writeSync: (fd, data) => {
      const h = handles.get(fd);
      if (!h) { throw new Error('bad fd ' + fd); }
      const bytes = typeof data === 'string' ? Buffer.from(data, 'utf8') : Buffer.from(data instanceof ArrayBuffer ? new Uint8Array(data) : data);
      const n = Math.min(bytes.length, 77777); // short write
      if (n > 0) { fs.writeSync(h.real, bytes, 0, n); }
      return n;
    },
    closeSync: file => {
      const key = typeof file === 'number' ? file : file.fd;
      const h = handles.get(key);
      if (h) { fs.closeSync(h.real); handles.delete(key); }
    }
  });
  const toasts = [];
  const picker = realPickerClass(() => [dest]);
  const Ops = makeIndexExporter(io, picker, { cacheDir: tmpDir('export-cache') }, toasts);
  return { Ops, dir, dest, payload, toasts };
}

// ======================= F18-2 config filename normalization =======================
console.log('--- F18-2 subscription config filename canonicalization ---');
function testConfigFileNormalization() {
  check('F18-2 long/mutated config filename is <=80 chars, canonical and stable across save/reload', () => {
    const corpus = [
      'c'.repeat(100) + '.json',
      'a/b'.repeat(30) + '.json',
      'x'.repeat(72) + '/?.json',
      'z'.repeat(70) + '...json',
      '😀'.repeat(40) + '.json',
      'n'.repeat(78) + ':x.json',
      ' ... .json'
    ];
    for (const raw of corpus) {
      const dir = tmpDir('cfg-canon');
      fs.writeFileSync(path.join(dir, 'subscriptions.json'), JSON.stringify({
        items: [{ mode: 'nodes', name: 'A', url: 'https://example.com/sub', tag: 'A', config: raw, interval: '24h' }]
      }));
      const first = subs.loadSubscriptions(dir);
      assert.equal(first.length, 1);
      const c1 = first[0].config;
      assert.ok(c1.length > 5 && c1.length <= 80, 'length for ' + JSON.stringify(raw) + ' => ' + c1.length + ' (' + c1 + ')');
      assert.ok(c1.endsWith('.json'));
      assert.equal(/[\/\\:*?"<>|\n\r\t]/.test(c1), false, 'dangerous chars: ' + c1);
      assert.equal(c1.indexOf('..'), -1, 'double dots: ' + c1);
      assert.equal(loneSurrogate(c1), false, 'lone surrogate: ' + c1);
      subs.saveSubscriptions(dir, first);
      const second = subs.loadSubscriptions(dir);
      assert.equal(second[0].config, c1, 'changed after first save/reload for ' + JSON.stringify(raw));
      subs.saveSubscriptions(dir, second);
      const third = subs.loadSubscriptions(dir);
      assert.equal(third[0].config, c1, 'changed after second save/reload for ' + JSON.stringify(raw));
    }
  });
  check('F18-2 duplicate 80-char config names are renamed within 80 chars and stable after save/reload', () => {
    const dir = tmpDir('cfg-dup80');
    const base = 'd'.repeat(75) + '.json';
    assert.equal(base.length, 80);
    fs.writeFileSync(path.join(dir, 'subscriptions.json'), JSON.stringify({
      items: [
        { mode: 'nodes', name: 'A', url: 'https://a.example.com', tag: 'A', config: base, interval: '24h' },
        { mode: 'nodes', name: 'B', url: 'https://b.example.com', tag: 'B', config: base, interval: '24h' }
      ]
    }));
    const first = subs.loadSubscriptions(dir);
    assert.equal(first.length, 2);
    assert.notEqual(first[0].config, first[1].config);
    assert.ok(first[0].config.length <= 80 && first[1].config.length <= 80, 'lengths ' + first[0].config.length + '/' + first[1].config.length);
    assert.ok(first[1].config.startsWith('sub-'));
    subs.saveSubscriptions(dir, first);
    const second = subs.loadSubscriptions(dir);
    assert.equal(second[0].config, first[0].config);
    assert.equal(second[1].config, first[1].config);
  });
  check('F18-2 filename hashing does not split emoji surrogate pair at the 80-char boundary', () => {
    const dir = tmpDir('cfg-emoji');
    // 65 ASCII + 10 emoji (20 code units) + ".json": truncation must not leave a lone high surrogate.
    const raw = 'e'.repeat(65) + '😀'.repeat(10) + '.json';
    fs.writeFileSync(path.join(dir, 'subscriptions.json'), JSON.stringify({
      items: [{ mode: 'nodes', name: 'E', url: 'https://e.example.com', tag: 'E', config: raw, interval: '24h' }]
    }));
    const first = subs.loadSubscriptions(dir);
    assert.equal(loneSurrogate(first[0].config), false, JSON.stringify(first[0].config));
    assert.ok(first[0].config.length <= 80);
    subs.saveSubscriptions(dir, first);
    assert.equal(subs.loadSubscriptions(dir)[0].config, first[0].config);
  });
}

// ======================= F18-3 reserved names =======================
console.log('--- F18-3 reserved config names parity ---');
function loadConfigFilesModule() {
  return compiled(fs.readFileSync(path.join(R, 'common/ConfigFiles.ets'), 'utf8'), {
    require: name => name === '@kit.CoreFileKit' ? { fileIo: {} } : (() => { throw new Error('Unexpected import ' + name); })()
  }, 'ConfigFiles');
}
function makeIndexNameRules() {
  return compiled('export class IndexNameRules {\n' + methods('pages/Index', ['isReservedConfigName', 'isValidConfigName']) + '\n}', {}).IndexNameRules;
}
function testReservedNames() {
  const configFiles = loadConfigFilesModule();
  const bases = configFiles.RESERVED_CONFIG_BASES;
  check('F18-3 shared reserved list includes tailscale-terminal and required runtime files', () => {
    assert.ok(Array.isArray(bases) && bases.length >= 26);
    for (const base of ['tailscale-terminal', 'subscriptions', 'clash-secret', 'vpn-active', 'restart-budget-ext']) {
      assert.ok(bases.includes(base), 'missing ' + base);
    }
    assert.equal(configFiles.isReservedConfigFileName('tailscale-terminal.json'), true);
    assert.equal(configFiles.isReservedConfigFileName('TAILSCALE-TERMINAL.JSON'), true);
  });
  check('F18-3 Index.isValidConfigName rejects every shared reserved base in lower/upper/.json forms', () => {
    const rules = new (makeIndexNameRules())();
    for (const base of bases) {
      for (const name of [base, base + '.json', base.toUpperCase() + '.json', base.toUpperCase(), 'Tailscale-Terminal.json']) {
        assert.equal(rules.isReservedConfigName(name), true, 'isReservedConfigName(' + name + ')');
        assert.equal(rules.isValidConfigName(name), false, 'isValidConfigName(' + name + ')');
      }
    }
    for (const ok of ['config.json', '我的配置.json', 'Profile 1.json', 'a~b.json']) {
      assert.equal(rules.isValidConfigName(ok), true, 'should be valid: ' + ok);
    }
    assert.equal(rules.isValidConfigName('.hidden.json'), false);
    assert.equal(rules.isValidConfigName('../escape.json'), false);
    assert.equal(rules.isValidConfigName('a/b.json'), false);
  });
  check('F18-3 Subscriptions.loadSubscriptions renames every reserved config (incl. tailscale-terminal) and leaves prefs file intact', () => {
    const prefsSentinel = '{"remembered":[{"id":"keep","username":"u","terminalType":"xterm"}]}';
    for (const base of bases) {
      const dir = tmpDir('reserved-sub');
      fs.writeFileSync(path.join(dir, 'tailscale-terminal.json'), prefsSentinel);
      fs.writeFileSync(path.join(dir, 'subscriptions.json'), JSON.stringify({
        items: [{ mode: 'nodes', name: 'A', url: 'https://example.com/sub', tag: 'A', config: base.toUpperCase() + '.json', interval: '24h' }]
      }));
      const first = subs.loadSubscriptions(dir);
      assert.equal(first.length, 1);
      const cfg = first[0].config.toLowerCase();
      assert.notEqual(cfg, base + '.json', 'reserved config was not renamed: ' + base + ' => ' + first[0].config);
      assert.ok(cfg.startsWith('sub-') && cfg.endsWith('.json'), 'renamed config: ' + first[0].config);
      assert.ok(first[0].config.length <= 80, 'renamed length ' + first[0].config.length);
      assert.equal(fs.readFileSync(path.join(dir, 'tailscale-terminal.json'), 'utf8'), prefsSentinel, 'terminal prefs must remain untouched');
      const second = subs.loadSubscriptions(dir);
      assert.equal(second[0].config, first[0].config, 'renamed config drifted for ' + base);
    }
  });
}

// ======================= F18-4 import reads =======================
console.log('--- F18-4 URI/log short reads and bounded import ---');
function makeReadOps(io) {
  const asyncControl = r19AsyncControl(io);
  return compiled('export class IndexReadOps {\n' + methods('pages/Index', ['readUriText', 'readKernelLog']) + '\n}', {
    fs: io,
    util: { TextDecoder: { create: () => ({ decodeToString: bytes => Buffer.from(bytes).toString('utf8') }) } },
    // readKernelLog 只是读取；注入实现一致的新名字，避免抽取编译时 ReferenceError。
    writeAllText: asyncControl.writeAllText, writeAllBytesView: asyncControl.writeAllBytesView
  }).IndexReadOps;
}
function makeImportOps(io, pickerImpl, ctx, toasts, validator) {
  const asyncControl = r19AsyncControl(io);
  return compiled('export class IndexImportOps {\n' + methods('pages/Index', ['importConfig', 'readUriText']) + '\n}', {
    fs: io,
    picker: pickerImpl,
    getContext: () => ctx,
    util: {
      TextDecoder: { create: () => ({ decodeToString: bytes => Buffer.from(bytes).toString('utf8') }) },
      TextEncoder: class { encodeInto(text) { return { byteLength: Buffer.byteLength(text, 'utf8') }; } }
    },
    validateKernelConfig: validator || (() => ''),
    writeAllText: asyncControl.writeAllText, writeAllBytesView: asyncControl.writeAllBytesView,
    toast: msg => toasts.push(msg)
  }).IndexImportOps;
}
function testReads() {
  check('F18-4 readUriText reassembles short reads across UTF-8 multibyte boundaries', () => {
    const text = '{"tag":"📦 香港节点","name":"测试😀","tail":"end"}';
    const source = Buffer.from(text, 'utf8');
    let cursor = 0;
    let closed = 0;
    const io = {
      OpenMode,
      openSync: () => ({ fd: 7 }),
      statSync: fd => { assert.equal(fd, 7); return { size: source.length }; },
      readSync: (fd, buf) => {
        const n = Math.min(5, source.length - cursor);
        Buffer.from(buf).set(source.subarray(cursor, cursor + n), 0);
        cursor += n;
        return n;
      },
      closeSync: () => { closed++; }
    };
    const ops = new (makeReadOps(io))();
    assert.equal(ops.readUriText('file:///picked.json'), text);
    assert.equal(closed, 1);
  });
  check('F18-4 readUriText rejects oversized files before allocating/reading them', () => {
    let reads = 0;
    let closed = 0;
    const io = {
      OpenMode,
      openSync: () => ({ fd: 8 }),
      statSync: () => ({ size: 20 * 1024 * 1024 + 1 }),
      readSync: () => { reads++; return 0; },
      closeSync: () => { closed++; }
    };
    const ops = new (makeReadOps(io))();
    assert.throws(() => ops.readUriText('file:///huge.bin'), /文件过大/);
    assert.equal(reads, 0, 'must not read oversized file');
    assert.equal(closed, 1);
    assert.throws(() => ops.readUriText('file:///huge.bin', 8 * 1024 * 1024), /8 MB/);
    assert.equal(reads, 0);
  });
  check('F18-4 readKernelLog reassembles short reads instead of returning only the first partial chunk', () => {
    const text = '[00:00:01] first line\n[00:00:02] 第二行\n[00:00:03] third line\n';
    const source = Buffer.from(text, 'utf8');
    const io = {
      OpenMode,
      statSync: () => ({ size: source.length }),
      openSync: () => ({ fd: 3 }),
      readSync: (fd, buf, opt) => {
        const off = opt && opt.offset !== undefined ? opt.offset : 0;
        const len = opt && opt.length !== undefined ? opt.length : Buffer.from(buf).length;
        const n = Math.min(7, len, source.length - off);
        source.copy(Buffer.from(buf), 0, off, off + n);
        return n;
      },
      closeSync: () => {}
    };
    const ops = new (makeReadOps(io))();
    ops.ctxDir = () => '/fake/files/ref1nd';
    assert.equal(ops.readKernelLog(), text);
  });
}

// ======================= F18-5 traffic.json robustness =======================
console.log('--- F18-5 traffic.json malformed entries ---');
function newConnOps() {
  const ConnOps = compiled('export class ConnOps {\n' + methods('pages/Index', ['applyConnJson', 'buildConnList', 'makeTunnelRow', 'currentLeaf', 'hms']) + '\n}', {
    fs: { readTextSync: () => '' }
  }).ConnOps;
  return Object.assign(new ConnOps(), {
    disposed: false, vpnOn: false, ifaceStatsReady: true,
    groups: [], nodes: [], nodeServers: [], connList: [], connUpdatedAt: '',
    heapMB: 0, kernelPssMB: 0, memMB: 0, goroutines: 0,
    lastProxyUp: -1, lastProxyDown: -1, lastProxyMs: 0, proxyUp: 0, proxyDown: 0,
    lastSampleMs: 0, lastUp: 0, lastDown: 0, upSpeed: 0, downSpeed: 0, upTotal: 0, downTotal: 0,
    upHistory: [], downHistory: [], inboundCount: 0, outboundCount: 0,
    tunUpTotal: 0, tunDownTotal: 0, lastIfaceRx: -1, lastIfaceTx: -1
  });
}
function testTrafficRobustness() {
  const raw = JSON.stringify({
    uploadTotal: 1234, downloadTotal: 5678,
    connections: [
      null, 7, 'bad', [],
      { chains: 'not-an-array', upload: 1, download: 2, metadata: null },
      { chains: ['A', 'B', null, 9], upload: 3, download: 4, metadata: null },
      { chains: ['C'], metadata: 'bad', sourceIP: null }
    ]
  });
  check('F18-5 applyConnJson ignores malformed connection entries and never throws mid-count', () => {
    const op = newConnOps();
    op.ifaceStatsReady = false;
    op.pushHistory = () => {};
    // r19：applyConnJson 现在返回是否成功解析并应用（loadStats 据此决定回退/退避）；断言其返回值。
    const applied = op.applyConnJson(raw);
    assert.equal(applied, true, 'valid JSON object must report applied');
    assert.equal(op.inboundCount, 3, 'three valid connection objects');
    assert.equal(op.outboundCount, 2, 'only first-hop strings A and C count; non-array chains string must not iterate as characters');
    assert.equal(op.upTotal, 1234);
    assert.equal(op.downTotal, 5678);
  });
  check('r19 applyConnJson reports false for non-JSON / non-object so loadStats can fall back', () => {
    for (const bad of ['', '{', 'null', '[]', '42', '"text"', 'HTTP/1.1 200 OK']) {
      const op = newConnOps();
      op.pushHistory = () => {};
      assert.equal(op.applyConnJson(bad), false, 'input ' + JSON.stringify(bad));
      assert.equal(op.inboundCount, 0, 'no state committed for ' + JSON.stringify(bad));
    }
  });
  check('r19 applyConnJson resets baseline after a >5s gap instead of scaling the whole delta by 500ms', () => {
    // 旧实现：间隔 >5s 时把分母钳成 500ms 但分子仍是整段增量 → 速率被放大。
    // 新实现：只重置基线，速率归零，不产生尖刺。
    // 注意：被抽取的方法运行在 vm 的独立上下文中，劫持宿主 Date.now 无效，这里直接设置基线时间戳。
    const lines = [];
    const op = newConnOps();
    op.ifaceStatsReady = true;
    op.pushHistory = (u, d) => lines.push([u, d]);
    const hostNow = Date.now();
    op.lastProxyUp = 1000; op.lastProxyDown = 2000; op.lastProxyMs = hostNow - 1000;
    op.proxyUp = 0; op.proxyDown = 0;
    assert.equal(op.applyConnJson(JSON.stringify({ uploadTotal: 11000, downloadTotal: 12000, connections: [] })), true);
    assert.ok(op.proxyUp > 0 && op.proxyUp <= 10050, 'normal 1s interval still measured: ' + op.proxyUp);
    const beforeUp = op.proxyUp;
    // 模拟 60 秒停顿（后台回前台）后恢复：累计涨 30MB，速率绝不能变成约 60MB/s 的尖峰
    op.lastProxyUp = 11000; op.lastProxyDown = 12000; op.lastProxyMs = hostNow - 60000;
    assert.equal(op.applyConnJson(JSON.stringify({ uploadTotal: 11000 + 30000000, downloadTotal: 12000 + 30000000, connections: [] })), true);
    assert.equal(op.proxyUp, 0, 'gap resets proxy rate instead of clamping denominator');
    assert.ok(beforeUp > 0);
    // 恢复后的下一帧按真实 1s 间隔从新基线重新计量
    op.lastProxyMs = hostNow - 1000;
    assert.equal(op.applyConnJson(JSON.stringify({ uploadTotal: 11000 + 30000000 + 5000, downloadTotal: 12000 + 30000000 + 5000, connections: [] })), true);
    assert.ok(op.proxyUp > 0 && op.proxyUp <= 5050, 'rate after gap is based on fresh baseline: ' + op.proxyUp);
    // fallback 路径（iface 不可用）：陈旧基线 + 大间隔也只重置
    op.ifaceStatsReady = false;
    op.lastSampleMs = hostNow - 30000;
    op.lastUp = 100; op.lastDown = 100; op.upSpeed = 777; op.downSpeed = 888;
    assert.equal(op.applyConnJson(JSON.stringify({ uploadTotal: 100 + 9000000, downloadTotal: 100 + 9000000, connections: [] })), true);
    assert.equal(op.upSpeed, 0); assert.equal(op.downSpeed, 0);
    assert.equal(op.lastUp, 100 + 9000000);
    // 正常小间隔的 fallback 仍能测出速率
    op.lastSampleMs = hostNow - 1000;
    op.lastUp = 100 + 9000000; op.lastDown = 100 + 9000000;
    assert.equal(op.applyConnJson(JSON.stringify({ uploadTotal: 100 + 9000000 + 2000, downloadTotal: 100 + 9000000 + 4000, connections: [] })), true);
    assert.ok(op.upSpeed > 0 && op.upSpeed <= 2100, 'fallback 1s interval measured: ' + op.upSpeed);
  });
  check('F18-5 buildConnList skips malformed entries, keeps valid rows and arrow chain', () => {
    const op = newConnOps();
    op.buildConnList(raw);
    assert.ok(Array.isArray(op.connList));
    assert.equal(op.connList.length, 4, 'tunnel placeholder + three valid rows');
    assert.equal(op.connList[0].type, 'tunnel');
    assert.equal(op.connList[2].id, '');
    assert.equal(op.connList[2].chain, 'A → B');
    assert.equal(op.connList[2].host, ':');
    assert.equal(op.connList[3].sourceIP, '');
    assert.equal(op.connList[3].chain, 'C');
  });
  check('F18-5 buildConnList resets to tunnel placeholder on invalid JSON or non-object root', () => {
    for (const bad of ['{', 'null', '[]', '42', '"text"']) {
      const op = newConnOps();
      op.connList = [{ id: 'stale' }];
      op.buildConnList(bad);
      assert.equal(op.connList.length, 1, 'input ' + bad);
      assert.equal(op.connList[0].type, 'tunnel');
      assert.ok(op.connUpdatedAt.length > 0);
    }
  });
}

// ======================= F18-6 cleanLogs accounting =======================
console.log('--- F18-6 cleanLogs actual freed bytes ---');
function testCleanLogs() {
  function run(dir, deniedPath) {
    const handles = new Map();
    let nextFd = 900;
    const io = {
      OpenMode,
      statSync: p => fs.statSync(p),
      unlinkSync: p => {
        if (deniedPath && p.replace(/\\/g, '/') === deniedPath.replace(/\\/g, '/')) { throw new Error('EBUSY'); }
        return fs.unlinkSync(p);
      },
      openSync: (p, mode) => {
        if (deniedPath && p.replace(/\\/g, '/') === deniedPath.replace(/\\/g, '/')) { throw new Error('EBUSY'); }
        const real = fs.openSync(p, (mode & OpenMode.TRUNC) ? 'w' : 'r+');
        const id = nextFd++;
        handles.set(id, real);
        return { fd: id };
      },
      closeSync: file => {
        const real = handles.get(file.fd);
        if (real !== undefined) { fs.closeSync(real); handles.delete(file.fd); }
      }
    };
    const toasts = [];
    const LogOps = compiled('export class IndexLogOps {\n' + methods('pages/Index', ['cleanLogs', 'formatSize']) + '\n}', { fs: io, toast: msg => toasts.push(msg) }).IndexLogOps;
    const op = new LogOps();
    op.kernelDirs = () => [dir];
    op.computeDataSize = () => {};
    op.cleanLogs();
    return toasts;
  }
  check('F18-6 cleanLogs counts only actually freed bytes and reports files it could not clean', () => {
    const dir = tmpDir('logs-partial');
    fs.writeFileSync(path.join(dir, 'kernel.log'), Buffer.alloc(100, 1));
    fs.writeFileSync(path.join(dir, 'proxies.json'), Buffer.alloc(50, 2));
    const locked = path.join(dir, 'kernel.prev.log');
    fs.writeFileSync(locked, Buffer.alloc(30, 3));
    const toasts = run(dir, locked);
    assert.equal(fs.statSync(path.join(dir, 'kernel.log')).size, 0);
    assert.equal(fs.existsSync(path.join(dir, 'proxies.json')), false);
    assert.equal(fs.statSync(locked).size, 30);
    assert.deepEqual(toasts, ['已清理部分日志，释放 150 B，1 个文件未能清理']);
  });
  check('F18-6 cleanLogs reports full freed amount and zero failures when all files clean', () => {
    const dir = tmpDir('logs-ok');
    fs.writeFileSync(path.join(dir, 'kernel.log'), Buffer.alloc(100, 1));
    fs.writeFileSync(path.join(dir, 'proxies.json'), Buffer.alloc(50, 2));
    fs.writeFileSync(path.join(dir, 'kernel.prev.log'), Buffer.alloc(30, 3));
    const toasts = run(dir, null);
    assert.equal(fs.statSync(path.join(dir, 'kernel.log')).size, 0);
    assert.equal(fs.existsSync(path.join(dir, 'proxies.json')), false);
    assert.equal(fs.statSync(path.join(dir, 'kernel.prev.log')).size, 0);
    assert.deepEqual(toasts, ['已清理日志 180 B']);
  });
}

// ======================= F18-7 TailscaleFiles.safeName =======================
console.log('--- F18-7 TailscaleFiles.safeName near 200-byte limit ---');
function loadTailscaleFiles() {
  return compiled(fs.readFileSync(path.join(R, 'common/TailscaleFiles.ets'), 'utf8'), {
    require: name => {
      if (name === '@kit.AbilityKit') { return { common: {}, Want: class {}, wantConstant: { Flags: {} } }; }
      if (name === '@kit.CoreFileKit') { return { fileIo: {}, picker: {}, fileUri: {} }; }
      if (name === '@kit.ArkTS') {
        return { util: { generateRandomUUID: () => 'uuid', Base64Helper: class { encodeToStringSync() { return ''; } decodeSync(b) { return new Uint8Array(b || []); } } } };
      }
      if (name === '@kit.BasicServicesKit') { return { BusinessError: class {} }; }
      if (name === './TailscaleClient') { return { TailscaleClient: class {}, TailscaleRequest: class {} }; }
      throw new Error('Unexpected import ' + name);
    }
  });
}
function testSafeName() {
  const tf = loadTailscaleFiles().TailscaleFiles;
  check('F18-7 safeName replaced name near 200-byte cap still gets hash and cannot collide with literal name', () => {
    const bad = 'a'.repeat(198) + '/x';
    const literal = 'a'.repeat(198) + '_x';
    const a = tf.safeName(bad);
    const b = tf.safeName(literal);
    assert.notEqual(a, b, 'replaced name collided with literal name: ' + a);
    assert.ok(a.indexOf('/') < 0 && Buffer.byteLength(a, 'utf8') <= 200, 'bytes=' + Buffer.byteLength(a, 'utf8'));
    assert.equal(b, literal, 'unchanged safe name must stay as-is');
  });
  check('F18-7 safeName keeps extension and hash for replaced name that would exceed 200 bytes with suffix', () => {
    const bad = 'b'.repeat(194) + '/x.txt';
    const literal = 'b'.repeat(194) + '_x.txt';
    const a = tf.safeName(bad);
    const b = tf.safeName(literal);
    assert.notEqual(a, b);
    assert.ok(a.endsWith('.txt'), a);
    assert.ok(Buffer.byteLength(a, 'utf8') <= 200, 'bytes=' + Buffer.byteLength(a, 'utf8'));
    assert.equal(tf.safeName(a), a, 'safeName output must be stable');
  });
}

(async () => {
  const pending = [];
  pending.push(checkAsync('F18-1 shareConfigFile exports non-ASCII config and reports success (bytes != UTF-16 length)', async () => {
    const dir = tmpDir('share-src');
    const outDir = tmpDir('share-dst');
    const name = '中文配置.json';
    const content = JSON.stringify({
      outbounds: [{ type: 'selector', tag: '📦 sing-box', outbounds: ['香港节点'] }, { type: 'vless', tag: '香港节点' }],
      note: '中文与emoji😀'
    }, null, 2);
    assert.ok(Buffer.byteLength(content, 'utf8') > content.length, 'test content must have multibyte characters');
    fs.writeFileSync(path.join(dir, name), content, 'utf8');
    const toasts = [];
    let savedName = '';
    const picker = realPickerClass(opts => { savedName = opts.newFileNames[0]; return [path.join(outDir, savedName)]; });
    const ops = new (makeIndexExporter(realFileIo(), picker, {}, toasts))();
    ops.ctxDir = () => dir;
    await ops.shareConfigFile(name);
    assert.equal(savedName, name, 'savedName=' + JSON.stringify(savedName) + ' toasts=' + JSON.stringify(toasts));
    assert.equal(fs.readFileSync(path.join(outDir, name), 'utf8'), content);
    assert.deepEqual(toasts, ['已导出到所选位置']);
  }));
  pending.push(checkAsync('F18-1 exportFile fallback finishes partial writes and exports byte-identical file', async () => {
    const t = testExportFallback();
    const ops = new t.Ops();
    ops.ctxDir = () => t.dir;
    await ops.exportFile('big.json');
    const got = fs.readFileSync(t.dest);
    assert.equal(got.length, t.payload.length, 'exported length ' + got.length + ' vs ' + t.payload.length);
    assert.ok(got.equals(t.payload), 'exported bytes differ');
    assert.deepEqual(t.toasts, ['已导出：big.json']);
  }));
  pending.push(checkAsync('F18-1 exportFile fallback failure removes partial destination file', async () => {
    const t = testExportFallback();
    let firstWrite = true;
    // Force the second chunk write to return 0 by replacing the picker target after the first chunk.
    let writes = 0;
    const handles = new Map();
    const dir = tmpDir('export-fail-src');
    const outDir = tmpDir('export-fail-dst');
    const src = path.join(dir, 'big.json');
    fs.writeFileSync(src, Buffer.alloc(200000, 65));
    const dest = path.join(outDir, 'big.json');
    let nextFd = 700;
    const io = realFileIo({
      copyFileSync: () => { throw new Error('force fallback'); },
      openSync: (p, mode) => {
        const readOnly = (mode & (OpenMode.WRITE_ONLY | OpenMode.READ_WRITE | OpenMode.CREATE | OpenMode.TRUNC)) === 0;
        const real = fs.openSync(p, readOnly ? 'r' : 'w');
        const id = nextFd++;
        handles.set(id, real);
        return { fd: id };
      },
      statSync: fd => typeof fd === 'number' ? fs.fstatSync(handles.get(fd)) : fs.statSync(fd),
      readSync: (fd, buf, opt) => {
        const view = Buffer.from(buf);
        return fs.readSync(handles.get(fd), view, 0, opt && opt.length !== undefined ? opt.length : view.length, opt && opt.offset !== undefined ? opt.offset : 0);
      },
      writeSync: (fd, data) => {
        writes++;
        if (writes >= 2) { return 0; }
        const bytes = Buffer.from(data instanceof ArrayBuffer ? new Uint8Array(data) : data);
        return fs.writeSync(handles.get(fd), bytes, 0, Math.min(50000, bytes.length));
      },
      closeSync: file => {
        const real = handles.get(file.fd);
        if (real !== undefined) { fs.closeSync(real); handles.delete(file.fd); }
      }
    });
    const toasts = [];
    const Ops = makeIndexExporter(io, realPickerClass(() => [dest]), { cacheDir: tmpDir('export-fail-cache') }, toasts);
    const ops = new Ops();
    ops.ctxDir = () => dir;
    await ops.exportFile('big.json');
    assert.equal(fs.existsSync(dest), false, 'partial export file should be removed on failure');
    assert.equal(toasts[0], '导出失败');
  }));

  pending.push(checkAsync('F18-4 importConfig rejects structurally invalid config before activating it', async () => {
    const text = '{"inbounds":"x","outbounds":[]}';
    const source = Buffer.from(text, 'utf8');
    const io = {
      OpenMode,
      openSync: () => ({ fd: 9 }),
      statSync: () => ({ size: source.length }),
      readSync: (fd, buf) => {
        const view = Buffer.from(buf);
        const n = Math.min(view.length, source.length);
        source.copy(view, 0, 0, n);
        return n;
      },
      closeSync: () => {}
    };
    const toasts = [];
    const picker = {
      DocumentSelectOptions: class { constructor() { this.maxSelectNumber = 1; this.fileSuffixFilters = []; } },
      DocumentViewPicker: class { constructor(_ctx) {} async select() { return ['file:///bad.json']; } }
    };
    const realValidate = compiled(functionDecl('common/KernelConfig', 'validateKernelConfig') + '\nexport { validateKernelConfig };', {}, 'KernelConfig-validate').validateKernelConfig;
    const Ops = makeImportOps(io, picker, {}, toasts, realValidate);
    const ops = new Ops();
    let wrote = 0;
    ops.ctxDir = () => tmpDir('import-invalid');
    ops.writeTo = () => { wrote++; };
    ops.refreshConfigs = () => {};
    ops.saveUiSettings = () => {};
    ops.activeConfig = 'keep.json';
    await ops.importConfig();
    assert.equal(wrote, 0, 'invalid config must not be written/activated');
    assert.equal(ops.activeConfig, 'keep.json');
    assert.equal(toasts.length, 1);
    assert.match(toasts[0], /^导入失败：inbounds 必须是数组$/);
  }));

  pending.push(checkAsync('F18-4 importConfig uses UTF-8 byte limit for import content (not UTF-16 length)', async () => {
    const bigText = '{"outbounds":[],"pad":"' + '中'.repeat(3 * 1024 * 1024) + '"}';
    const source = Buffer.from(bigText, 'utf8');
    assert.ok(source.length > 8 * 1024 * 1024 && bigText.length < 8 * 1024 * 1024);
    let closed = 0;
    const io = {
      OpenMode,
      openSync: () => ({ fd: 9 }),
      statSync: () => ({ size: source.length }),
      readSync: (fd, buf, opt) => {
        const off = opt && opt.offset !== undefined ? opt.offset : 0;
        const len = opt && opt.length !== undefined ? opt.length : Buffer.from(buf).length;
        const n = Math.min(len, source.length - off);
        source.copy(Buffer.from(buf), 0, off, off + n);
        return n;
      },
      closeSync: () => { closed++; }
    };
    const toasts = [];
    const picker = {
      DocumentSelectOptions: class { constructor() { this.maxSelectNumber = 1; this.fileSuffixFilters = []; } },
      DocumentViewPicker: class { constructor(_ctx) {} async select() { return ['file:///huge.json']; } }
    };
    const Ops = makeImportOps(io, picker, {}, toasts, () => '');
    const ops = new Ops();
    ops.ctxDir = () => tmpDir('import-dir');
    await ops.importConfig();
    assert.equal(closed, 1);
    assert.equal(toasts.length, 1);
    assert.match(toasts[0], /过大.*8 MB/);
  }));

  testConfigFileNormalization();
  testReservedNames();
  testReads();
  testTrafficRobustness();
  testCleanLogs();
  testSafeName();
  await Promise.all(pending);
  console.log('\nROUND18 passed=' + passed + ' failed=' + failed);
  if (failed > 0) { console.log('FAILED: ' + failures.join(' | ')); }
  process.exitCode = failed > 0 ? 1 : 0;
})();
