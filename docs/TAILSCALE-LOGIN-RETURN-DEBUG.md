# Tailscale 登录返回、身份保存与真机通信排查

2026-12-12 · 本文记录版本 1.0.7-tailscale.6 / 1000012 · ALN-AL00 / API 26 · 官方内核。使用 DevEco SDK 的 hdc、uitest、hvigorw 与 hap-sign-tool.jar。

## 已确认的现象与日志

此前持久日志中，多次出现 VPN 扩展 onCreate 和内核 running，随后心跳停止；回到应用时已进入“连接中断”，私有 IPC 端点不可用，因此工具入口消失。保留的历史日志没有足够证据确定那些扩展退出由谁发起。应用 FaultLogger 查询为空，旧 Go stderr 也为空；不能据此宣称没有异常退出或认定是系统回收。

本轮启用 trace 后重新跟踪一整次用户确认连接：

- 16:42 初始化为 NeedsLogin，等待认证；浏览器打开期间 VPN PID 与心跳持续存活，采样心跳年龄 0.2–2.1 秒。
- 16:45:23 后端记录 authRoutine-success、loggedIn=true，随后在 16:45:24 由 NeedsLogin → Starting → Running，UI 显示真实此设备和 peer。
- 在成功响应前出现过 HTTP 410 auth path not found，但同一次会话随即重试成功。它不是本次最终登录结果，也不足以解释此前所有掉线。
- 16:47 正常停止、重新启动后，后端直接从 NoState → Starting → Running，没有打开认证 URL 或要求用户重新登录，证明这次身份已落盘且能恢复。

没有清空或移动 tailscaled.state，没有登出或替用户确认设备授权。

## 实际网络验收

| 检查 | 实测 |
|---|---|
| 真实 peer Ping | 成功，直接连接，58.9 ms |
| tailnet 设备 HTTP | 通过手机实际 mixed 代理端口访问，HTTP 200，读取到 664 字节响应；只读请求，不操作管理设置 |
| 浏览器系统 VPN 路径 | 日志记录路由器把浏览器目标连接转发到 tailscale 端点；网页具体内容未纳入报告 |
| 正常 VPN 停止／重启 | 自动恢复 Running，无再次认证入口 |
| 后台／浏览器返回 | 端点仍可见，Tailscale 仍为 Running；本轮未复现此前消失 |
| 覆盖安装 tailscale.6 后重新启动 | 自动恢复 Running，显示此设备，无登录入口，保留原身份与配置 |

手机没有 curl；因此没有把手机 shell HTTP 测试记为成功。HTTP 200 由临时 hdc 转发实际 mixed 端口后请求得到；该证据与浏览器转发日志分别记录，不混作同一种流量测试。

## 修复与当前边界

修复确定存在的界面状态错误：VPN 重连次数耗尽时，代码只清理 vpnOn/starting，却残留 running=true。此时显示“连接中断”仍没有启动按钮。tailscale.6 在该分支同时清理 running，使正常启动入口恢复。这不是身份文件重置，也不代表已查明旧扩展退出的根因。

本次完整登录后，通信、正常重启、一次后台返回及覆盖安装均成功。历史异常退出尚未完整归因，不能把该间歇问题描述为已根治。后续 Taildrop、SSH 和通知的真机结果见[当前交付状态](TAILSCALE-IMPLEMENTATION-STATUS.md)；reF1nd 真机、长期后台、真实切网和公网出口流量仍未验收。

最终手机保留 VPN 与 Tailscale Running，日志恢复 info。临时 hdc 统计／代理端口转发均已移除。认证 URL、密钥、tailnet 名称、设备列表及地址不放入报告；详细原始日志与登录后截图仅保留在宿主临时私有目录。

## 构建

assembleHap 成功；官方 SDK 本地签名、hdc 覆盖安装成功；最终签名包 verify-release.ps1 为 PASS、0 项警告，ZIP CRC 与未打包私有订阅域名检查通过。

签名包：`HarmonyOS-sing-box-1.0.7-tailscale.6-dual-signed.hap`，144,862,331 字节，SHA-256 `28ac37157deb07fd305ffe2440304d6028d4d4d846873d8a7f9a44214f9f9bb2`。

未签名包：`HarmonyOS-sing-box-1.0.7-tailscale.6-dual-unsigned.hap`，143,703,688 字节，SHA-256 `459ab566d0e898bbacfc2e4cd8f061c901c2d5d72ba55e0372fb36de839c631c`。
