# Tailscale.5 真机调试记录

> 后续已完成真实登录与身份恢复验证；登录返回过程见[登录返回排查](TAILSCALE-LOGIN-RETURN-DEBUG.md)，最终版本及范围见[交付状态](TAILSCALE-IMPLEMENTATION-STATUS.md)。本文保留 tailscale.5 的启动修复基线。

2026-12-12 · 1.0.7-tailscale.5 / 1000011。

## 设备、工具和配置

USB 连接的 ALN-AL00，OpenHarmony-7.0.0.111 / API 26。真机原有 tailscale.4，本轮覆盖安装 tailscale.5，保留原配置，增加独立的 Chorus-phone-debug 订阅。使用用户之前指定的实际订阅，URL、凭据和认证 URL 不进入源码、示例或交付报告。

构建使用 DevEco `hvigorw`，本地签名使用 SDK `hap-sign-tool.jar`，安装、日志与 UI 调试使用 SDK `hdc` / `uitest`。首次安装未签名包被真机拒绝（9568320）。随后复用现有的、包名匹配的合法调试证书与 profile，通过官方 SDK 签名成功，`hdc install -r` 成功，手机报告版本 tailscale.5。没有生成证书或更改 bundleName。用户明确偏好 DevEco CLI；后续均按此执行。

## 发现并修复的问题

1. **TUN 文件元数据权限**：VPN create 和 protectProcessNet 成功，但 gVisor `IsSocketFD` 的 `unix.Fstat` 被真机拒绝。旧补丁只匹配 `return false, err`，当前依赖已改成 fmt.Errorf 包装，导致补丁静默漏打。现支持两个上游形式，对 EPERM/EACCES 按非 socket 的 TUN I/O 路径处理，其他错误保留；找不到唯一锚点就中止构建。Python 双内核构建与 PowerShell 更新脚本均已修改。
2. **派生配置端口冲突**：订阅的 `services.type=api` 绑定 9090，而原应用给 VPN 配置强行加的 Clash 统计接口也绑定 9090，内核报 address already in use。现从 9090 起避开 services/inbounds 已占用端口，只为运行时统计接口选择回环端口；原订阅的管理服务保留。UI 与 VPN 扩展从同一份派生配置读取实际统计地址，重开应用也恢复一致的地址。本轮实际为管理服务 9090、统计接口 9091。

以上均为运行时适配，不增加 Tailscale 管理 API 连接表单。

## 真机验证

| 检查 | 结果 |
|---|---|
| 官方内核 VPN 正常启动 | 通过；VPN fd 创建、protectProcessNet、内核 running 均有真实日志 |
| 工具端点发现 / 跨进程私有 IPC | 通过；VPN 扩展内核的真实端点在工具页自动出现 |
| 未登录状态 | 真实 NeedsLogin，显示需要登录、打开登录页面、显示登录二维码 |
| 二维码 | 原生 QR 组件实际显示，返回关闭 |
| 登录跳转 | 点击后手机浏览器打开；已请求用户完成账户登录 |
| 统计接口 | 9091 可访问；3 秒内连接数 21→22，上传 112236→122148 字节，下载 190334→206183 字节，无明显连接数暴涨；不能据此认定所有路由均正确 |
| 内存接口 | 未取得可信稳定样本：一次为 0，一次 JSON 解码失败，不记为通过 |
| reF1nd 真机 VPN | 尚未测试，本轮实际运行官方内核 |
| 账户登录后功能 | 等待用户登录后继续；不把 NeedsLogin 计作 tailnet 已连接 |

未替用户点击系统 VPN 授权。本轮启动未出现授权弹窗，使用设备已有授权。没有修改手机熄屏、权限、系统代理或默认网络设置；仅启动用户授权调试的应用 VPN。临时 hdc 统计端口转发已移除。

## 构建与交付

- 双内核构建、ArkTS 与 assembleHap 成功。
- 补丁回归：两种上游返回形式、重复执行、源结构变更失败、真实普通文件／socket／无效 FD，以及模拟 EPERM/EACCES/EBADF 分支均通过。
- 配置回归：9090/9091 监听冲突避让、原配置保持、统计地址恢复、拒绝非回环派生地址，加上完整订阅、代理模式和终端原有回归通过。
- `verify-release.ps1 -ExpectKernel dual` 对最终签名包 PASS、0 项警告；ZIP CRC、私有订阅域名未打包检查通过。
- 签名包只适用于现有调试 profile 所含设备，不是通用发行签名。

签名包：`HarmonyOS-sing-box-1.0.7-tailscale.5-dual-signed.hap`，144,862,350 字节，SHA-256 `0118957aec85a5bba6bf372fb6e5b5b86f33f558a667421a0269e2d74d140b21`。

未签名包：`HarmonyOS-sing-box-1.0.7-tailscale.5-dual-unsigned.hap`，143,703,632 字节，SHA-256 `8c8c2f7d3316ef23cd967f3ff7843833e5561b1f813e9a34125a85f9f53610f0`。
