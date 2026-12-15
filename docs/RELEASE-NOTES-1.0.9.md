# HarmonyOS sing-box 1.0.9 发布说明 — 合并 PR #2：Tailscale 端点工具 / Taildrop / SSH

发布日期：2026-12-15
适用平台：HarmonyOS（arm64-v8a，双内核：reF1nd / official）

本次发布把社区贡献者 **[@aixmoyu](https://github.com/aixmoyu)** 的
[PR #2](https://github.com/huixiao666/HarmonyOS-sing-box/pull/2)（原提交 `c22e6710`）合并进 main：
将 Android 版的 **Tailscale 端点工具** 移植到 HarmonyOS，并附带 **Taildrop 文件互传** 与 **SSH 终端**。
合并保留了原作者的提交记录（merge commit `2124e82` 的父提交之一就是 `c22e6710`）。

> 1.0.8 的 1.0.31 基线（后台保活 + 崩溃自愈、心跳 4s、UI 官方化、真机修复）全部保留，详见
> [RELEASE-NOTES-1.0.31.md](RELEASE-NOTES-1.0.31.md)。

## 1.0.9 的内容

### Tailscale 端点工具（贡献者：@aixmoyu）

- 工具页自动发现运行中内核里的 Tailscale 端点；只有实际存在端点时才显示入口并创建本机控制服务。
- 状态与设备：端点状态、登录（系统浏览器 + 二维码）、重新认证／登出、本设备与 tailnet、按用户分组的设备列表、在线／能力标记、设备详情。
- 出口节点选择／清除；可取消的 Ping（直连 / PeerRelay / DERP，最近 30 点）。
- 入口使用运行中的本机内核，无需填写 sing-box 管理 API 地址或密钥。

### Taildrop（贡献者：@aixmoyu）

- 多文件发送、系统分享进入、发送队列（最多 4 路并发、可取消，离开工具页后仍由内核服务继续执行）。
- 接收进度及取消、已收文件（打开／另存／系统分享／删除）、未读标记与通知回跳。

### SSH 终端（贡献者：@aixmoyu）

- 本地打包的 xterm.js + addon-fit（ArkWeb），不依赖 CDN；多会话、UTF-8／ANSI、PTY resize、退出状态、通知回跳。
- 独立浅深色主题、字体导入、部分 Ghostty 配置兼容（限定指令兼容，不是整个 Ghostty 渲染库）。
- 校验 tailnet 提供的主机公钥，关闭 agent forwarding；用户名／终端类型按目标点记忆。

### 底层（贡献者：@aixmoyu）

- **双内核启用 `with_tailscale` 重新编译**：官方 `1.15.0-beta.1`、reF1nd `1.15.0-beta.1-reF1nd`（Go 1.26 + Go runtime overlay 动态 TLS，替代旧的链接后 TLS 补丁）。
- **OHOS NetManager 网络监视**：`ohosbridge/network_monitor.go`、`network_model.go`、`network_native.go`；不再依赖 netlink。
- **补齐 WARP MASQUE 桥接**：`ohosbridge/warp.go` + `warp_registration.go`（注册、轮询、重置 + 两步设备注册）。
- 其它配套：本机代理（仅代理）模式、VPN/本机代理的 Clash 控制端口动态避让（9090–10090）、
  订阅「节点 / 完整配置」两种模式（`nodes` / `full`，保留 endpoints、DNS、route）、
  恢复出厂只备份配置（不归档 Tailscale 身份文件 / 收到的文件 / 旧备份）、
  `ShareExtensionAbility` 分享入口、`TaildropShare` 页面。

## 验证（2026-12-15，本机）

| 检查 | 结果 |
|---|---|
| 双内核编译（official / reF1nd，均 `with_tailscale`） | 通过；`libsbbridge_official.a` 199,610,634 B，`libsbbridge.a` 208,280,474 B |
| 完整 HAP 构建（1.0.9 未签名，`versionName 1.0.9` / `versionCode 1000009`） | 通过，151,549,536 B |
| `tools/verify-release.ps1 -ExpectKernel auto -AllowUnsigned` | **PASS（0 项警告）** |
| Node 单元测试（frontend / review / boundaries） | 14 项全部通过 |
| Go 宿主测试（official 与 reF1nd 两套源树） | 两套均 `ok` |
| `test-ohos-tls.cjs`（动态 TLS 校验） | PASS |
| `test-gvisor-patch.py` | 逻辑用例通过；Unix FD 用例在 Windows 上按平台跳过（依赖 unix `syscall.Fstat`） |
| 真机基本功能（HUAWEI CAS-AL50 · OpenHarmony 7.0.0.111 · API 26） | 启动、工具页、配置列表、启动 VPN（Running，节点 251 ms，协程 ~31）与停止均正常 |

## 资产

| 文件 | 大小 | SHA256 |
|---|---:|---|
| `HarmonyOS-sing-box-1.0.9-beta1-dual-unsigned.hap` | 151,549,536 B | `25416fb28f5c3a5fb81e4e7be7933e18e55a4e35071deb29b9f34d792a63bd7d` |
| `sing-box-1.0.9-core-libs.zip`（含两套 with_tailscale 内核） | 101,481,923 B | `48b08c11b981c2dce06297594b6b63e1957501034a965efaa07fa4c8e03ee1a2` |

## 已知限制（来自 PR #2 的说明）

- 真机主要验证了 **官方内核**；reF1nd 真机 VPN、实际公网出口、MagicDNS 解析、Wi-Fi／蜂窝切换、
  强制 DERP、长期后台以及审批／密钥过期等条件尚未完整验收。
- 终端使用 ArkWeb + xterm.js；Ghostty 配置为限定指令兼容，未移植整个 Ghostty 库。
- SSH 会话跨页面保留，但进程或内核停止后不恢复远端 shell；系统拖放、中文输入法及旋转仍需设备验证。
- 其它边界见 `docs/TAILSCALE-IMPLEMENTATION-STATUS.md`、`docs/TAILSCALE-TESTING.md`。

## 致谢

感谢 **@aixmoyu** 的这份大 PR（102 文件，+8474/−241）：Tailscale 端点工具、Taildrop 文件互传、
SSH 终端（xterm.js）、`with_tailscale` 双内核、OHOS NetManager 与 WARP MASQUE 桥接等，均由该 PR 提供。
