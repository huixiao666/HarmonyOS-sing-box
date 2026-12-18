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
  if (name === './AsyncControl') {
    // The module imports @kit.ArkTS; map util.TextDecoder onto Node's implementation.
    const decoder = { create: (enc, opt) => { const impl = new TextDecoder(enc, opt); return { decodeToString: input => impl.decode(input) }; } };
    const mod = compiled(fs.readFileSync(path.join(root, 'common', 'AsyncControl.ets'), 'utf8'), {
      require: n => n === '@kit.ArkTS' ? { util: { TextDecoder: decoder } } : {}
    });
    return { PollGate: mod.PollGate, utf8LogTail: mod.utf8LogTail };
  }
  throw Error('Unexpected import ' + name);
 } }, file);
}
function fileIo() {
 return { OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 }, accessSync: fs.existsSync, statSync: fs.statSync,
  readTextSync: p => fs.readFileSync(p, 'utf8'), listFileSync: fs.readdirSync, copyFileSync: fs.copyFileSync,
  mkdirSync: fs.mkdirSync, rmdirSync: fs.rmdirSync, unlinkSync: fs.unlinkSync, renameSync: fs.renameSync,
  openSync: p => ({ fd: fs.openSync(p, 'w') }), closeSync: f => fs.closeSync(f.fd), writeSync: fs.writeSync };
}
module.exports = { compiled, common, fileIo };
