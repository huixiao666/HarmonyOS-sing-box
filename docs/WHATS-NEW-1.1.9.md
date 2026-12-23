# 05 · 发布说明（HarmonyOS sing-box 1.1.9）

发布日期：2026-12-23
适用平台：HarmonyOS API 26（arm64-v8a，默认 + 平板），双内核：reF1nd `1.15.0-beta.2-reF1nd` / 官方 `1.15.0-beta.4`
版本：versionName `1.1.9` / versionCode `1000019`（bundleName `com.singuedene.singbox`）

本版本是第二十五轮深挖审计的成果。本轮首次连接真机（HUAWEI nova 16 SE，HarmonyOS 7.0.0.111 / API 26）实测，发现并修复「WARP MASQUE 在本机代理模式下误起系统 VPN、自检被跳过、工具页状态不实时刷新」三项问题（F25-1 ～ F25-3）。本版本没有新增界面功能，不修改订阅格式、配置格式与内核库。

## 下载说明

| 附件 | 说明 |
| --- | --- |
| `HarmonyOS-sing-box-1.1.9-unsigned.hap` | 未签名安装包（**152,377,245 字节**，release 构建，双内核）。真机安装前需用 DevEco Studio 自动签名或 AGC 证书重签；直接 `hdc install` 会被系统拒绝 |
| `HarmonyOS-sing-box-1.1.9-unsigned.hap.sha256` | 上面 HAP 的 SHA-256（`<大写HEX> *<文件名>`） |
| `HarmonyOS-sing-box-1.1.9-signed.hap`（仅本地归档，见 `E:\1\dist`） | 本机 DevEco 调试证书签名的 release 包（153,599,255 字节，仅对本机/已登记设备有效） |
| `HarmonyOS-sing-box-1.1.9-signed.hap.sha256` | 已签名包的 SHA-256 |

## 修复内容（F25-1 ～ F25-3）

### 一、WARP MASQUE 按当前服务模式启动（F25-1，重要）

- **问题**：设置里服务模式选「本机代理」时，在工具页点「WARP 一键出站 → MASQUE 启动」，1.1.8 的 `finishWarpMasque()` 无视 `localProxyOnly`，直接调用 `startVpn()`。真机表现为：**状态栏出现 VPN 图标**、服务页 VPN 显示「已启用」并提示「VPN 通道已建立，内核运行中（扩展进程）」，但服务模式仍写着「本机代理」——两者自相矛盾，本机代理的「不接管系统流量」承诺被打破，Tailscale 等其它 VPN 也会被顶掉。
- **修复**：新增 `startWarpMasqueService()`，按 `localProxyOnly` 分流：本机代理 → `startLocalKernel()`；VPN → `startVpn()`；启动后统一调用 `watchMasqueTunnel()`。`finishWarpMasque()` 的延迟重启分支（1.5 秒）与立即启动分支都改为调用该 helper。
- **真机结果**：本机代理模式下启动 MASQUE，服务模式保持本机代理、VPN 保持未启用、状态栏无 VPN 图标，服务状态「已启动 / 本机代理运行中」，内核在主进程运行（mixed 127.0.0.1:7890 + warp endpoint）；VPN 模式下启动仍是 VPN 图标 + VPN 已启用，两模式均正常。

### 二、本机代理 MASQUE 25 秒自检（F25-2，重要）

- **问题**：应用在 MASQUE 启动 25 秒后会做一次连通自检。旧实现第一行 `if (!this.vpnOn) return;`，本机代理模式下 `vpnOn` 恒为 false，自检直接跳过，`warpTunnelOk` 永远默认「通」——网络对 UDP/QUIC 限速时没有任何提示，用户只看到「运行中」却上不了网。
- **内核依据**：sing-box 的 Clash API `/proxies` 列表会合并 endpoint（UI 能看到 `warp`），但 `/proxies/{name}` 路由只查 outbound，对 `warp` 调 `/delay` 会 404，不能沿用节点测速的 `api.testDelay('warp')`。
- **修复**：本机代理模式改用 `proxyFetch('https://www.gstatic.com/generate_204', 10000)` 经 `127.0.0.1:7890`（mixed 入站）发真实请求：成功（2xx）则 `warpTunnelOk=true` 并 toast「MASQUE 已连通，耗时 N ms」；失败则 `warpTunnelOk=false`、写入 `warpError` 并 toast「MASQUE 暂未连通，可切回普通节点」。VPN 模式保持读取 `proxies.json`/`traffic.json` 的既有逻辑。
- **真机结果**：本机代理 + MASQUE 启动后等待超过 25 秒仍为「运行中」（自检通过）；同时用 `hdc fport` 把主机端口映射到手机 7890 并用 `curl` 走代理访问 `generate_204`，返回 **HTTP 204**（1.62 s / 2.42 s），确认 mixed → warp 出网真实可用。

### 三、工具页 WARP 状态实时刷新（F25-3）

- **问题**：工具页 WARP 行右侧状态文案旧实现只认 `vpnOn`/`starting`，本机代理运行中会显示「已停止」；而且把 `warpToolHint()` 的返回值作为 Builder 参数传入，ArkUI 编译期收集不到方法内部的 `@State` 依赖——真机上启动/停止后同一页不刷新，要切到别的 Tab 再回来才变。
- **修复**：删除 `warpToolHint()`，新增 `@Builder WarpToolRow()`，在 UI 表达式中直接读取 `activeConfig`、`vpnOn`、`localProxyOnly`、`running`、`starting`、`warpTunnelOk`，按模式显示 `MASQUE 443` / `WireGuard` 的「运行中 / 未连通（可能 UDP 限速）/ 启动中 / 已停止」。点击行为与布局不变。
- **真机结果**：本机代理模式下，MASQUE 启动后 5 秒内同页显示「MASQUE 443 运行中」，停止后 4 秒内同页显示「MASQUE 443 已停止」；VPN 模式同样实时显示「运行中」并伴随 VPN 图标。

## 校验（1.1.9）

```text
HAP     HarmonyOS-sing-box-1.1.9-unsigned.hap    152,377,245 字节
SHA-256 B5211EFF380E89D473775B4BE2ACFD94D901BA57B7D4D18FA8DC4A1649F7117F

HAP     HarmonyOS-sing-box-1.1.9-signed.hap      153,599,255 字节
SHA-256 1316FE6E2F8FE169EC67DD850B72C999C17C4B024A3BF224BA69EE93033F5829
```

- `module.json`：`bundleName=com.singuedene.singbox` / `versionName=1.1.9` / `versionCode=1000019` / `debug=false` / `buildMode=release` / `minAPIVersion=targetAPIVersion=260000026`
- `ets/modules.abc`：957,808 字节，SHA-256 `089C1684C0BE4D02672EF13BB87C8372B1980E2A1E6562C5556F12B62B44A3DE`，与本地编译产物一致
- `verify-release.ps1 -ExpectKernel dual`：未签名包（`-AllowUnsigned`）与已签名包均 **PASS（0 项警告）**；`hap-sign-tool verify-app`：`verify-app success`
- 双内核：`libkernel_official.so`（官方 1.15.0-beta.4）+ `libentry.so`（reF1nd 1.15.0-beta.2-reF1nd）
- Node 离线回归：**32/32 套件通过**（新增 `audit-round25.cjs` 11 条断言）；`Index.ets` ArkTS linter `Lint Check: OK`
- 真机：`HarmonyOS-sing-box-1.1.9-signed.hap` 经 `hdc install -r` 安装于华为 nova 16 SE（HarmonyOS 7.0.0.111 / API 26），F25-1/F25-2/F25-3 三条路径实测通过；仪表/日志/工具/设置、网络质量、STUN、核心切换、文件浏览器等既有功能回归正常

## 已知边界

- reF1nd 内核在 VPN 扩展进程启动日志中会打印 `watch provider files ... permission denied` / `watch rule-set files ... permission denied` 两条 ERROR，随后 `sing-box started`，服务正常；这是内核 fswatch 权限边界，非阻塞，本轮未改内核。
- 官方内核与 reF1nd 内核各用独立目录与 `ui-settings.json`，切换内核后需重启 App，WARP 配置与身份缓存也按目录独立。
- 真机未穷举：OpenVPN 真实服务器 TLS-auth 握手、坏 JSON/订阅样本导入、provider 补下载失败路径、Tailscale 终端/通知、崩溃/OOM 报告、长时任务与前后台切换等；详见《03-构建与验证记录》《04-回归测试与功能验收清单》。
- `HarmonyOS-sing-box-1.1.9-signed.hap` 为本机 DevEco 调试证书签名，仅对本机/已登记设备有效；其它设备请用未签名包重签。