'use strict';
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { compiled } = require('./tailscale-test-support.cjs');

const R = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');

let renameImpl = (src, dst) => fs.renameSync(src, dst);
let writeImpl = (fd, data) => require('./tailscale-test-support.cjs').nodeWrite(fd, data);
const fileIo = {
  OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
  accessSync: p => fs.existsSync(p),
  readTextSync: p => fs.readFileSync(p, 'utf8'),
  openSync: p => ({ fd: fs.openSync(p, 'w') }),
  closeSync: f => fs.closeSync(f.fd),
  writeSync: (fd, data) => writeImpl(fd, data),
  renameSync: (src, dst) => renameImpl(src, dst),
  unlinkSync: fs.unlinkSync,
  mkdirSync: fs.mkdirSync
};
const mod = compiled(fs.readFileSync(path.join(R, 'common/Subscriptions.ets'), 'utf8'), {
  require: name => {
    if (name === '@kit.NetworkKit') { return { http: {} }; }
    if (name === '@kit.CoreFileKit') { return { fileIo }; }
    if (name === '@kit.ArkTS') {
      return {
        util: { TextDecoder: { create: () => ({ decodeToString: bytes => Buffer.from(bytes).toString('utf8') }) } },
        buffer: { from: (text, enc) => {
          const b = Buffer.from(text, enc);
          return { buffer: b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) };
        } }
      };
    }
    if (name === './AsyncControl') { return require('./tailscale-test-support.cjs').loadAsyncControl(fileIo); }
    throw new Error('Unexpected import ' + name);
  }
}, 'Subscriptions');

let failed = 0;
function check(label, fn, expected) {
  let got;
  try { got = fn(); } catch (e) { got = { threw: e.message }; }
  const ok = JSON.stringify(got) === JSON.stringify(expected);
  if (!ok) { failed++; }
  console.log((ok ? 'OK   ' : 'FAIL ') + label + ' => ' + JSON.stringify(got));
  if (!ok) { console.log('     expected => ' + JSON.stringify(expected)); }
}

const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'harmony-sub-edge-'));
let caseSeq = 0;
function prepareOld(text) {
  caseSeq++;
  const dir = path.join(tmpRoot, 'c' + caseSeq);
  const item = { tag: 'atomic-a' };
  const target = mod.providerFilePath(dir, item);
  fs.mkdirSync(path.dirname(target), { recursive: true });
  fs.writeFileSync(target, text);
  return { dir, item, target };
}
function leftoversOf(target) {
  return fs.readdirSync(path.dirname(target)).filter(n => n !== path.basename(target)).sort();
}

// ---- normalizeInterval ----
check('interval(合法 24h 原样保留)', () => mod.normalizeInterval('24h'), '24h');
check('interval(68h 前导空白可容忍)', () => mod.normalizeInterval(' 68h '), '68h');
check('interval(24hh 尾部垃圾不接受)', () => mod.normalizeInterval('24hh'), '24h');
check('interval(1.5h 小数不接受)', () => mod.normalizeInterval('1.5h'), '24h');
check('interval(0x10h 非十进制不接受)', () => mod.normalizeInterval('0x10h'), '24h');
check('interval(24abc 不含 h 不接受)', () => mod.normalizeInterval('24abc'), '24h');
check('interval(空串回退 24h)', () => mod.normalizeInterval(''), '24h');
check('interval(0h 抬到最小 1h)', () => mod.normalizeInterval('0h'), '1h');
check('interval(99999h 钳到 8760h)', () => mod.normalizeInterval('99999h'), '8760h');
check('interval(24H 大写单位接受)', () => mod.normalizeInterval('24H'), '24h');

// ---- Trojan allowInsecure ----
check('trojan(allowInsecure=True 大小写不敏感)', () => {
  const nodes = mod.parseNodeLinks('trojan://secret@t.example.com:443?allowInsecure=True&sni=t.example.com#T');
  return nodes.length === 1 ? nodes[0].tls.insecure : nodes.length;
}, true);
check('trojan(allowInsecure=TRUE 大小写不敏感)', () => {
  const nodes = mod.parseNodeLinks('trojan://secret@t.example.com:443?allowInsecure=TRUE#T');
  return nodes.length === 1 ? nodes[0].tls.insecure : nodes.length;
}, true);

// ---- atomic write ----
check('atomic(非覆盖文件系统下正常替换且无残留)', () => {
  const c = prepareOld('old');
  renameImpl = (src, dst) => {
    if (fs.existsSync(dst)) { throw new Error('EEXIST: destination exists'); }
    fs.renameSync(src, dst);
  };
  try {
    mod.writeProviderFile(c.dir, c.item, 'new');
  } finally {
    renameImpl = (src, dst) => fs.renameSync(src, dst);
  }
  return { content: fs.readFileSync(c.target, 'utf8'), leftovers: leftoversOf(c.target) };
}, { content: 'new', leftovers: [] });

check('atomic(替换失败时旧文件保留且清理临时文件)', () => {
  const c = prepareOld('old');
  renameImpl = (src, dst) => {
    if (src.indexOf('.tmp') >= 0 && dst === c.target) { throw new Error('EIO: injected rename failure'); }
    if (fs.existsSync(dst)) { throw new Error('EEXIST: destination exists'); }
    fs.renameSync(src, dst);
  };
  let threw = false;
  try {
    mod.writeProviderFile(c.dir, c.item, 'new');
  } catch (e) {
    threw = true;
  } finally {
    renameImpl = (src, dst) => fs.renameSync(src, dst);
  }
  return {
    threw,
    exists: fs.existsSync(c.target),
    content: fs.existsSync(c.target) ? fs.readFileSync(c.target, 'utf8') : null,
    leftovers: leftoversOf(c.target)
  };
}, { threw: true, exists: true, content: 'old', leftovers: [] });

check('atomic(写临时文件失败时旧文件保留且清理临时文件)', () => {
  const c = prepareOld('old');
  writeImpl = () => { throw new Error('ENOSPC: injected'); };
  let threw = false;
  try {
    mod.writeProviderFile(c.dir, c.item, 'new');
  } catch (e) {
    threw = true;
  } finally {
    writeImpl = (fd, data) => require('./tailscale-test-support.cjs').nodeWrite(fd, data);
  }
  return {
    threw,
    content: fs.readFileSync(c.target, 'utf8'),
    leftovers: leftoversOf(c.target)
  };
}, { threw: true, content: 'old', leftovers: [] });

// ---- Index.ets structural guards (source order, not runtime) ----
const indexSrc = fs.readFileSync(path.join(R, 'pages/Index.ets'), 'utf8');
function methodSlice(startMarker, endMarker) {
  const a = indexSrc.indexOf(startMarker);
  if (a < 0) { return ''; }
  const b = indexSrc.indexOf(endMarker, a + startMarker.length);
  return b < 0 ? indexSrc.substring(a) : indexSrc.substring(a, b);
}
const updateBody = methodSlice('private async updateSubscription', 'private async shareConfigFile');
check('index(providerOnly 判断先于模板渲染)', () => {
  const p = updateBody.indexOf('const providerOnly');
  const r = updateBody.indexOf('renderSubscriptionConfig(');
  return p >= 0 && r >= 0 && p < r;
}, true);
const autoBody = methodSlice('private autoUpdateDueSubs', 'private usageFromItem');
check('index(自动更新间隔统一走 normalizeInterval)', () => {
  return autoBody.indexOf('normalizeInterval(') >= 0 && autoBody.indexOf('Number.parseInt(s.interval') < 0;
}, true);

fs.rmSync(tmpRoot, { recursive: true, force: true });
process.exitCode = failed > 0 ? 1 : 0;
