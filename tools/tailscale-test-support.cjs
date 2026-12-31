// No extra test dependency: use DevEco's compiler and Node's assertions/test runner.
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const ts = require(process.env.ARKTS_TYPESCRIPT || '/Applications/DevEco-Studio.app/Contents/tools/arktsdoc/node_modules/typescript');
const root = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');
function compiled(source, globals = {}, moduleName) {
 const code = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } }).outputText;
 // Only complete modules enter the coverage denominator. Extracted ArkUI methods
 // are behavior tests, not evidence of coverage for the whole component.
 let filename = 'extracted-controller.cjs';
 if (moduleName && process.env.TAILSCALE_COVERAGE_DIR) {
  filename = path.resolve(process.env.TAILSCALE_COVERAGE_DIR, moduleName + '.generated.cjs');
  fs.mkdirSync(path.dirname(filename), { recursive: true });
  fs.writeFileSync(filename, code);
 }
 const exports = {};
 vm.runInNewContext(code, { exports, require: () => ({}), ...globals }, { filename });
 return exports;
}
function common(file, fileIo, overrides) {
 const extra = overrides || {};
 return compiled(fs.readFileSync(path.join(root, 'common', file + '.ets'), 'utf8'), { require: name => {
  if (extra[name] !== undefined) { return extra[name]; }
  if (name === '@kit.CoreFileKit') return { fileIo };
  if (name === '@kit.ArkTS') return { util: {}, buffer: {} };
  if (name === '@kit.NetworkKit') return { http: {} };
  if (name === '@kit.AbilityKit') return {};
  if (name === './TailscaleClient') return { TailscaleClient: class {}, TailscaleRequest: class {} };
  if (name === '@kit.LocalizationKit') return {};
  // 1.0.31 KernelConfig 从 VpnState 取两个状态文件名常量（merges PR#2 后的新增 import）
  if (name === './VpnState') return { VPN_DESIRED_FILE: 'vpn-desired.json', UI_BG_FILE: 'ui-bg' };
  // common(name, io) 传入的 fileIo 就是打算给整个模块图（含 AsyncControl）用的同一份设备桩；
  // 若调用方没有传（undefined）则新建一份独立桩。
  if (name === './AsyncControl') return loadAsyncControl(fileIo);
  throw Error('Unexpected import ' + name);
 } }, file);
}
// 与设备一致的 fileIo 桩：OpenMode 位与 @ohos.fileio 相同；openSync 直接返回 Node 的真实数字 fd，
// 因而 fs.statSync(fd) / readSync(fd,…) / writeSync(fd, ArrayBuffer) 都按设备语义工作。
function fileIo() {
 return { OpenMode: { READ_ONLY: 0, WRITE_ONLY: 1, READ_WRITE: 2, CREATE: 0o100, TRUNC: 0o1000, APPEND: 0o2000 },
  // 沿用历史桩的布尔返回（不少老用例不包 try/catch）；设备上不存在会抛错，但产品代码里全部用 try/catch 包住。
  accessSync: p => fs.existsSync(p),
  // 设备 fs.statSync(fd) 接受数字 fd；Node 需要 fstatSync。产品代码用 statSync(file.fd) 取大小，
  // 桩里统一转发，避免真实句柄桩在 statSync(number) 上 ENOENT/类型错误。
  // 设备 @ohos.file.fs Stat.mtime 的单位是秒；Node Stats.mtime 是 Date，
  // 保持原型（isFile 等）同时在自身属性上覆盖成秒，供租约/日志裁剪等产品逻辑复用。
  statSync: p => {
    if (typeof p === 'number') return fs.fstatSync(p);
    const base = fs.statSync(p);
    const st = Object.create(base);
    st.mtime = Math.floor(base.mtimeMs / 1000);
    return st;
  },
  readTextSync: p => fs.readFileSync(p, 'utf8'), listFileSync: p => fs.readdirSync(p), copyFileSync: (a, b) => fs.copyFileSync(a, b),
  mkdirSync: (p, r) => fs.mkdirSync(p, { recursive: !!r }), rmdirSync: p => fs.rmdirSync(p),
  unlinkSync: p => fs.unlinkSync(p), renameSync: (a, b) => fs.renameSync(a, b),
  openSync: (p, flags) => {
   const mode = flags ?? 0;
   // READ_ONLY=0(读)、READ_WRITE=2(读写)、WRITE_ONLY=1(只写)；CREATE=0o100、TRUNC=0o1000、APPEND=0o2000
   const readable = mode === 0 || (mode & 2) !== 0;
   const writable = (mode & 1) !== 0 || (mode & 2) !== 0;
   const create = (mode & 0o100) !== 0;
   const trunc = (mode & 0o1000) !== 0;
   const append = (mode & 0o2000) !== 0;
   const flag = append ? (readable ? 'a+' : 'a') : (trunc || create) ? (writable ? (readable ? 'w+' : 'w') : 'r') : (writable ? 'r+' : 'r');
   // 与设备 fs.openSync 一致：返回 fs.File（带 .fd 的真实数字句柄 + name/path），
   // 因为产品代码既会传 file 对象（fs.closeSync(file)）也会传 file.fd。
   const fd = fs.openSync(p, flag);
   return { fd, name: path.basename(p), path: p };
  },
  closeSync: h => { fs.closeSync(typeof h === 'number' ? h : h.fd); },
  writeSync: (h, data) => nodeWrite(typeof h === 'number' ? h : h.fd, data),
  readSync: (h, buf, opt) => {
   const fd = typeof h === 'number' ? h : h.fd;
   const view = buf instanceof ArrayBuffer ? Buffer.from(buf) : Buffer.from(buf.buffer ?? buf);
   return fs.readSync(fd, view, 0, (opt && opt.length !== undefined) ? opt.length : view.length, (opt && typeof opt.offset === 'number') ? opt.offset : null);
  },
  fsyncSync: () => {} };
}
// 与设备语义一致：@ohos.buffer.from(text, 'utf-8') 返回带 buffer/byteOffset/length 的 Buffer。
// 这里故意让它来自一块更大的共享池（byteOffset 非 0），验证调用方只按视图范围取字节。
const POOL_PREFIX = 13;
function compatBuffer() {
 return { from(text, enc) {
  const raw = Buffer.from(String(text), enc || 'utf8');
  const padded = Buffer.concat([Buffer.from('POOL-SENTINEL!!'), raw, Buffer.from('TAIL-SENTINEL')]);
  return { buffer: padded.buffer.slice(padded.byteOffset, padded.byteOffset + padded.byteLength), byteOffset: POOL_PREFIX, length: raw.length };
 } };
}
// The module imports @kit.ArkTS util.TextDecoder and buffer, and @kit.CoreFileKit fileIo.
// Map onto Node implementations; the fileIo argument lets callers share their own fake device.
function loadAsyncControl(io) {
 const decoder = { create: (enc, opt) => { const impl = new TextDecoder(enc, opt); return { decodeToString: input => impl.decode(input) }; } };
 // 与设备一致：encodeInto 返回 Uint8Array（可能带非零 byteOffset 的视图，见 Node Buffer 池）。
 const encoder = class { encodeInto(text) { return Buffer.from(String(text), 'utf8'); } };
 return compiled(fs.readFileSync(path.join(root, 'common', 'AsyncControl.ets'), 'utf8'), {
  require: n => n === '@kit.ArkTS' ? { util: { TextDecoder: decoder, TextEncoder: encoder }, buffer: compatBuffer() }
   : (n === '@kit.CoreFileKit' ? { fileIo: io || fileIo() } : {})
 });
}
// Node fs.writeSync 只接受 string/TypedArray/DataView；设备侧 fs.writeSync(fd, ArrayBuffer) 接受裸 ArrayBuffer。
// 测试桩里统一转换成 Buffer，fd 仍是 Node 的真实数字 fd。
function nodeWrite(fd, data) {
 const buf = typeof data === 'string' ? Buffer.from(data, 'utf8')
  : data instanceof ArrayBuffer ? Buffer.from(new Uint8Array(data))
  : ArrayBuffer.isView(data) ? Buffer.from(data.buffer, data.byteOffset, data.byteLength)
  : Buffer.from(data);
 return fs.writeSync(fd, buf);
}
module.exports = { compiled, common, fileIo, loadAsyncControl, compatBuffer, nodeWrite };
