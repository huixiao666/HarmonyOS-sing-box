// 第16轮回归（源码结构断言）：锁定两个 UI 缺陷的修复，防止回退。
// 背景：
//   1) CustomDialogController 的 builder 参数不支持动态更新（SDK custom_dialog_controller.d.ts）。
//      旧实现把 Tailscale 登录二维码的 authURL 固化在 qrDialog 字段初始化里（构造时 endpoints 为空），
//      导致“显示登录二维码”永远编码空串。修复：打开前用当前 AuthURL 重建 controller。
//   2) 出口节点列表用 peer.TailscaleIPs[0] 直取，运行时字段缺失会抛错；改为 ?? [] 兜底。
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');

const root = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');
const tools = fs.readFileSync(path.join(root, 'components/TailscaleTools.ets'), 'utf8');
const tv = fs.readFileSync(path.join(root, 'components/TailscaleTerminalView.ets'), 'utf8');

let checks = 0;
function ok(cond, msg) { assert.ok(cond, msg); checks++; }

// 1) qrDialog 初始化器不得再引用 this.endpoint()（那样会固化空串）
const decl = /private qrDialog: CustomDialogController = new CustomDialogController\(\{([^}]*)\}/.exec(tools);
ok(decl !== null, 'qrDialog field declaration exists');
ok(!/this\.endpoint\(\)/.test(decl[1]), 'qrDialog initializer must not capture this.endpoint() (would freeze empty URL)');
ok(/authURL:\s*''/.test(decl[1]), 'qrDialog initializer should use a placeholder empty authURL');

// 2) 必须存在 showAuthQR()，且在打开前用当前 AuthURL 重建 controller
const show = /private showAuthQR\(\): void \{([\s\S]*?)\n  \}/.exec(tools);
ok(show !== null, 'showAuthQR method exists');
ok(/new CustomDialogController/.test(show[1]), 'showAuthQR recreates the dialog controller before opening');
ok(/this\.endpoint\(\)\?\.AuthURL/.test(show[1]), 'showAuthQR reads the current endpoint AuthURL');
ok(/\.open\(\)/.test(show[1]), 'showAuthQR opens the dialog');
ok(/url\.length === 0/.test(show[1]), 'showAuthQR guards empty URL');

// 3) 点击入口改为 showAuthQR()
ok(/this\.actionRow\('显示登录二维码'[\s\S]*?this\.showAuthQR\(\)/.test(tools), 'QR button calls showAuthQR');

// 4) 出口节点 IP 访问必须兜底
ok(!/peer\.TailscaleIPs\[0\]/.test(tools), 'peer.TailscaleIPs[0] direct access must be guarded');
ok(/\(peer\.TailscaleIPs \?\? \[\]\)\[0\]/.test(tools), 'peer.TailscaleIPs guarded with ?? []');

// 5) 终端复制必须捕获异常（避免未处理 Promise 拒绝）
const copy = /private async copy\(\): Promise<void> \{([\s\S]*?)\n  \}/.exec(tv);
ok(copy !== null, 'copy method exists');
ok(/try \{/.test(copy[1]) && /catch/.test(copy[1]), 'copy() wraps runJavaScript/pasteboard in try/catch');
ok(/复制失败/.test(copy[1]), 'copy() reports failure to the user');

console.log('PASS: round16 UI regression — ' + checks + ' assertions');
