'use strict';
// 第十二轮探针：行为探针 + C++ 静态边界检查。
const fs = require('node:fs'), os = require('node:os'), path = require('node:path');
const { compiled, fileIo } = require('./tailscale-test-support.cjs');
const R = path.resolve(__dirname, '../harmony/Demo/entry/src/main');
const read = rel => fs.readFileSync(path.join(R, rel), 'utf8');
let failed = 0;
function check(label, fn, expected) {
  let got;
  try { got = fn(); } catch (e) { got = { threw: e.message }; }
  const ok = JSON.stringify(got) === JSON.stringify(expected);
  if (!ok) failed++;
  console.log((ok ? 'OK   ' : 'FAIL ') + label + ' => ' + JSON.stringify(got));
  if (!ok) console.log('     expected => ' + JSON.stringify(expected));
}
function temp(p) { return fs.mkdtempSync(path.join(os.tmpdir(), p)); }
function vpnState(io) {
  return compiled(read('ets/common/VpnState.ets'), { require: name => {
    if (name === '@kit.CoreFileKit') return { fileIo: io };
    if (name === './AsyncControl') return require('./tailscale-test-support.cjs').loadAsyncControl(io);
    throw new Error('Unexpected import ' + name);
  } });
}
check('cleanupStaleTempFiles 同时清理根目录和 providers 过期临时/备份', () => {
  const dir = temp('r12-cleanup-');
  const prov = path.join(dir, 'providers');
  fs.mkdirSync(prov);
  const now = 1000000000000, DAY = 86400000;
  const root = ['ui-settings.json', `ui-settings.json.tmp.${now-DAY-1}.1`, `ui-settings.json.bak.${now-DAY-1}.2`, `ui-settings.json.tmp.${now-1000}.3`, 'note.tmp.json'];
  const nested = ['sub1.json', `sub1.json.tmp.${now-DAY-1}.4`, `sub1.json.bak.${now-DAY-1}.5`, `sub1.json.tmp.${now-1000}.6`, 'odd.tmp.abc'];
  root.forEach(n => fs.writeFileSync(path.join(dir, n), 'x'));
  nested.forEach(n => fs.writeFileSync(path.join(prov, n), 'x'));
  const mod = vpnState(fileIo());
  const removed = mod.cleanupStaleTempFiles(dir, DAY, now);
  const leftRoot = fs.readdirSync(dir).filter(n => n !== 'providers').sort();
  const leftNested = fs.readdirSync(prov).sort();
  fs.rmSync(dir, { recursive: true, force: true });
  return { removed, leftRoot, leftNested };
}, {
  removed: 4,
  leftRoot: ['note.tmp.json', 'ui-settings.json', `ui-settings.json.tmp.${1000000000000-1000}.3`].sort(),
  leftNested: ['odd.tmp.abc', 'sub1.json', `sub1.json.tmp.${1000000000000-1000}.6`].sort()
});
check('cleanupStaleTempFiles 空目录参数返回 0 且不抛', () => vpnState(fileIo()).cleanupStaleTempFiles('', 1000, 1000000000000), 0);
check('cleanupStaleTempFiles 不存在的目录返回 0', () => { const p = path.join(os.tmpdir(), 'r12-missing-' + Date.now()); return vpnState(fileIo()).cleanupStaleTempFiles(p, 1000, 1000000000000); }, 0);
const idx = read('ets/pages/Index.ets');
check('Index.autoUpdateDueSubs 回填 updatedAt 写盘失败记录 sub-error.log', () => {
  const start = idx.indexOf('private autoUpdateDueSubs(');
  const end = idx.indexOf('private usageFromItem(', start);
  const body = idx.substring(start, end);
  return { logged: /ledger-save fail backfill updatedAt/.test(body) && /sub-error\.log/.test(body), ignored: /\/\/ ignore/.test(body) };
}, { logged: true, ignored: false });
const entry = read('ets/entryability/EntryAbility.ets');
check('EntryAbility 导入并在 onCreate 调用 cleanupStaleTempFiles', () => {
  const imp = /import \{[^}]*cleanupStaleTempFiles[^}]*\} from '\.\.\/common\/VpnState'/.test(entry);
  const b = entry.substring(entry.indexOf('onCreate(want: Want'), entry.indexOf('onDestroy(): void'));
  return { imported: imp, called: /cleanupStaleTempFiles\(this\.context\.filesDir\)/.test(b), guarded: /catch \(err\)/.test(b.substring(b.indexOf('cleanupStaleTempFiles('), b.indexOf('cleanupStaleTempFiles(') + 500)) };
}, { imported: true, called: true, guarded: true });
const ext = read('ets/vpnextension/VpnExtAbility.ets');
check('VpnExtAbility 导入并在 onCreate 清理 filesDir/providers 与内核目录', () => {
  const imp = /import \{[^}]*cleanupStaleTempFiles[^}]*\}/.test(ext);
  const b = ext.substring(ext.indexOf('onCreate(want: Want'), ext.indexOf('onDestroy(): void'));
  return { imported: imp, filesDir: /cleanupStaleTempFiles\(ctx\.filesDir\)/.test(b), kernelDir: /cleanupStaleTempFiles\(this\.dirPath\)/.test(b) };
}, { imported: true, filesDir: true, kernelDir: true });
const net = read('cpp/network_info.cpp');
check('network_info.cpp 使用 JsonString 转义且不再使用 std::quoted 输出', () => {
  const calls = (net.match(/JsonString\(/g) || []).length;
  return { helper: /std::string JsonString\(const std::string& value\)/.test(net), callsAtLeast5: calls >= 5, quotedRemoved: !net.includes('std::quoted'), controlHex: net.includes('\\\\u%04x') && net.includes('case \'\\n\''), escapedOutput: net.includes('out << JsonString(value);') && net.includes('out << "{\\"Name\\":" << JsonString(name)') };
}, { helper: true, callsAtLeast5: true, quotedRemoved: true, controlHex: true, escapedOutput: true });
check('network_info.cpp 错误 JSON 也走 JsonString', () => {
  return { getAllNets: net.includes('JsonString("GetAllNets: " + std::to_string(rc))'), noPhys: net.includes('JsonString(error)') };
}, { getAllNets: true, noPhys: true });
const ipc = read('cpp/tailscale_ipc.cpp');
check('tailscale_ipc.cpp ReadString 拒绝内嵌 NUL', () => ({ nulCheck: /out\.find\('\\0'\)\s*!=\s*std::string::npos/.test(ipc) }), { nulCheck: true });
check('tailscale_ipc.cpp connect 使用精确 sun_path 长度并拒绝空路径', () => ({ include: ipc.includes('#include <cstddef>'), empty: ipc.includes('req.path.empty()'), offsetof: ipc.includes('offsetof(sockaddr_un, sun_path) + req.path.size() + 1'), cast: ipc.includes('static_cast<socklen_t>(addressLength)') }), { include: true, empty: true, offsetof: true, cast: true });
check('tailscale_ipc.cpp 响应成功前检查 4MB 上限', () => ({ max: ipc.includes('constexpr size_t kMaxResponse = 4 * 1024 * 1024;'), afterNewline: ipc.includes('newline + 1 > kMaxResponse'), breakCheck: ipc.includes('if (req.response.size() > kMaxResponse) break;') }), { max: true, afterNewline: true, breakCheck: true });
check('tailscale_ipc.cpp 处理 NAPI 分配与编码失败', () => ({ cbInfo: /napi_get_cb_info\([^;]*\) != napi_ok/.test(ipc), promise: /napi_create_promise\([^;]*\) != napi_ok/.test(ipc), encode: ipc.includes('Cannot encode Tailscale response') && ipc.includes('napi_get_undefined(env, &value)') }), { cbInfo: true, promise: true, encode: true });
console.log(failed ? 'FAILED ' + failed : 'ALL OK');
process.exit(failed ? 1 : 0);
