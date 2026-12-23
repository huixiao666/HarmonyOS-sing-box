# HarmonyOS sing-box 1.1.3 发布说明 — 修复已知问题，文档说明

发布日期：2026-12-21
适用平台：HarmonyOS API 26（arm64-v8a，默认 + 平板），双内核：reF1nd `1.15.0-beta.2-reF1nd` / 官方 `1.15.0-beta.4`（2026-12-21 内核更新；初版 1.1.3 包为 beta.1 组合）
版本：versionName `1.1.3` / versionCode `1000013`（bundleName `com.singuedene.singbox`）

本版本没有新增界面功能，集中修复第十九轮深度审计发现的 17 组已知问题，并补充构建与验证文档。

## 下载说明

| 附件 | 说明 |
| --- | --- |
| `HarmonyOS-sing-box-1.1.3-unsigned.hap` | 未签名安装包（**152,354,205 字节**，release 构建，含更新后的双内核及补丁）。真机安装前需用 DevEco Studio 自动签名或 AGC 证书重签；直接 `hdc install` 会被系统拒绝（`9568320 no signature file`） |
| `HarmonyOS-sing-box-1.1.3-unsigned.hap.sha256` | 上面 HAP 的 SHA-256（`<大写HEX> *<文件名>`） |
| `HarmonyOS-sing-box-1.1.3-signed.hap`（仅本地归档，见 `E:\1\dist`） | 本机 DevEco 调试证书签名的 release 包（153,581,341 字节，仅对本机设备有效），已安装到测试机 |
| `sing-box-1.1.3-core-libs.zip` | 两个内核静态库 `libsbbridge.a`（reF1nd）与 `libsbbridge_official.a`（官方），放到 `harmony/Demo/entry/libs/arm64-v8a/` 后即可本地构建 |
| `libsbbridge.h` / `libsbbridge_official.h` | 对应的 cgo 头文件（`SBStart/SBStop/SBStats/SBWarp…/SBTailscaleRemoteStart` 等 C 接口声明） |

## 修复内容（F19-1 ～ F19-17）

### 一、连接与后台稳定性（P1）

- **回到前台后界面停止刷新**：后台期间缓存的"界面在后台"标记挡住轮询定时器自身刷新；现在每次 tick 重新读取标记，回前台后仪表流量、内存、日志、连接自动恢复刷新（真机已验证）。
- **通知栏长时任务被取消后又自动弹回**：取消回调现在区分用户取消（`USER_CANCEL`）与系统取消，用户取消后本后台周期不再自动重建；迟到的旧任务事件不会误伤新任务；停止失败不再假装已停止；启动前用系统任务列表对账；刚点启动就切后台的复查从一次 3 秒改为 15 次有界轮询。
- **小文件写入偶发被截断**：订阅账本、配置文件、运行状态、重连预算、终端偏好、规则集、崩溃记录、分享文本等统一改为"按 UTF-8 字节循环写满"，写不动按失败处理。
- **订阅 base64 解码取错内存范围**：`ss://` 密码/节点列表会带上前后垃圾字节；改为按缓冲视图的偏移与长度精确解码。
- **切换网络后出站绑回 VPN 隧道**：原生网络层在找不到物理网卡时会把 VPN 句柄当作绑定目标，现只接受真正的物理网络；网络快照的"默认网卡"改用系统真实默认网；能力信息查询失败的接口不再被误判为以太网；官方内核补齐 `-Bsymbolic` 链接标志，避免与默认内核符号互相覆盖。

### 二、订阅与节点解析

- 支持 `type=httpupgrade`、`type=http/h2`、`tcp + headerType=http` 的 VLESS/Trojan 链接；不支持的传输（kcp、xhttp 等）直接跳过，不再静默伪装成裸 TCP 节点。
- `sni=` 为空时正确回退到 `host`/`peer`；超长更新间隔钳到一年（此前会退化成 1 小时）；订阅返回任何以 `<` 开头的网页/XML 都拒绝并保留旧节点，空白内容同样拒绝。
- 自动更新、手动更新与"打开订阅页"的状态机修正：正在更新时给出提示，被并发挡掉的自动更新不消耗额度；打开订阅页立即显示，缺文件的补下载在后台进行，下载期间被删除的订阅不会被"复活"。
- 本机代理模式下查询订阅用量补上 Clash API 鉴权头（此前恒 401，用量一直空白）。
- 流量采样：后台/息屏超过 5 秒的间隔只重置基线，不再把整段增量除以 500 毫秒制造虚假尖峰；HTTP 200 但不是合法 JSON 时回退读取本地快照；请求失败后的退避以结束时刻计时。

### 三、工具、测速与分享

- 日志导出改为先快照再写文件，保存面板打开期间的日志变化不影响本次内容；清空日志只对已存在的文件操作，失败会如实提示。
- 测速被内核自愈/停止打断或请求过期时明确提示"测速被中断"，不再当作完整完成。
- 流量详情面板随数据自动刷新。
- WARP MASQUE：关闭 PMTUD 后初始包大小改为「隧道 MTU + 46 字节封装开销」（1200 → 1246），避免满包被拒发/静默丢包；IPv6 校验拒绝 `1.2.3.4::…` 这类非法写法。
- Taildrop 分享：只回收超过 1 小时的历史临时文本，不再误删上一会话仍在发送的文件；部分超限/失败改为告警，其余有效记录照常分享，最多 100 条。
- 旧版 Clash API 兼容解析改为复用严格解析器，坏响应不再抛错或产生幽灵节点。

### 四、Tailscale（终端 / 通知 / SSH / 发送）

- 终端切到其他会话再切回时，输出偏移正确推进，不再重复显示同一段输出。
- SSH 终端通知在前台查看后切到后台仍会提醒；通知发布失败不再清空已取得的忙碌状态与角标。
- 终端字号上限统一为 32，修复旧配置字号 33–48 时设置页无法保存的问题。
- 新建 SSH 会话时冻结对端信息，避免把 A 的连接选项记到 B 名下；偏好保存失败不再阻塞进入终端；返回/销毁时立即收掉刚创建的会话。
- 连续点击 ping 不再创建无法取消的重复任务；关闭会话时取消/移除失败即中止且不切换当前会话。
- "停止此批发送"现在也能取消到列表尚未刷新的正在上传文件；关闭文件出错时仍正确清理半截文件并释放服务端任务。

## 内核更新（2026-12-21）

- reF1nd 内核：`1.15.0-beta.1-reF1nd` → **`1.15.0-beta.2-reF1nd`**（`v1.15.0-beta.2-reF1nd` 标签；不带 `-reF1nd` 后缀的 beta.2/3/4 标签没有 `provider/` 订阅能力，未采用）
- 官方内核：`1.15.0-beta.1` → **`1.15.0-beta.4`**（上游最新发布）
- 鸿蒙补丁全部复刻：tun `file_descriptor` 透传、`DisableNetworkMonitor`、gVisor `IsSocketFD` fstat 放行（已在模块内）、sing-tun `UDPEgressPool` nil 守卫、wireguard-go 关闭 GSO/PKTINFO、WARP-MASQUE 端点 `warp-masque`、Go 运行时 overlay
- beta.4 适配：`httpclient.ConfigureHTTP2Transport` / `NewHTTP2Config` 已不导出，`protocol/warpmasque/http2_config.go` 改为直接按 `option.HTTP2Options` 构造 `http.HTTP2Config` + `http2.ConfigureTransports`
- `libentry.so` 实测含 `1.15.0-beta.2-reF1nd`，`libkernel_official.so` 含 `1.15.0-beta.4`；两个 `.so` 共 137.3 MB；`verify-release.ps1 -ExpectKernel dual -AllowUnsigned` → **PASS（0 项警告）**
- 内核库哈希与体积见下方“校验”；旧 beta.1 库备份于 `E:\1\dist\kernel-backup-beta1\`

## 构建信息

- 源码：`harmony/Demo`（ArkTS + C++ N-API），release 构建 `BUILD SUCCESSFUL`，`module.json` 为 `debug=false / buildMode=release`
- 内核（2026-12-21 更新，含 TUNGETIFF / wireguard bind 次序修正）：reF1nd `1.15.0-beta.2-reF1nd`（`libsbbridge.a` 216,119,466 B）+ 官方 `1.15.0-beta.4`（`libsbbridge_official.a` 206,375,298 B），均带 `with_tailscale`、`with_openvpn`、WARP-MASQUE 端点（`warp-masque`）及鸿蒙补丁（tun fd 透传、禁用 netlink 监视器、gVisor IsSocketFD fstat 放行、sing-tun UDPEgressPool nil 守卫、wireguard-go 关闭 GSO/PKTINFO）
- 工程根新增 `hvigorw.bat` 转发脚本，便于在非默认盘安装 DevEco Studio 时用命令行构建（遵循 `DEVECO_HOME` / `DEVECO_SDK_HOME`）

## 校验

```text
HAP     HarmonyOS-sing-box-1.1.3-unsigned.hap    152,354,205 字节
SHA-256 AE27FBB1DF9A1D7AD682F84B590D8117DD1A8C08EAAFD3B14DDB813B327E2718
libsbbridge.a          BAA0EA5AD7C6EBD8D11289462F0E40A0D475C9294163AAB167CA17D7DE543F40  (reF1nd 1.15.0-beta.2-reF1nd)
libsbbridge_official.a 96E9B2B0E4813828B8DDACDE043F3D6BF3A08F06D6E0939FBCC8AC7A3E68061D  (official 1.15.0-beta.4)
sing-box-1.1.3-core-libs.zip  105,375,518 字节
SHA-256 4C9D42EEA43DB151E525D97323436165AA5AD3D5B90518D261837CF2FCE067C2
```

> 初版 1.1.3 构建（beta.1 内核组合：HAP 151,474,401 B / SHA-256 `B1D32377…4A6BD`）已被本次内核更新构建取代。

HAP 同名 `.sha256` 文件一行：`<大写HEX> *HarmonyOS-sing-box-1.1.3-unsigned.hap`；核心库压缩包同名 `.sha256` 为 `sha256sum` 格式。

## 验证范围说明

- 已在 HUAWEI CAS-AL50（OpenHarmony 7.0 / API 26）上用 r19 源码的**初版（beta.1 内核）**签名构建完成：覆盖安装、启动无崩溃、VPN 启动（已启动 / 节点 249 ms / 隧道 1）、回桌面 25 秒再回前台后仪表持续刷新、日志页可读内核日志、停止服务恢复正常。**内核更新后的 1.1.3（beta.4 + beta.2-reF1nd）仅完成 release 构建与静态校验，尚未在真机安装运行验证。**
- 仍待真机逐项验证：长时任务取消行为、真实订阅源导入、Wi‑Fi↔蜂窝切网、WARP 首次注册、Taildrop/Tailscale 实网；更新后的新内核的 VPN 启动、订阅 providers、OpenVPN、Tailscale、WARP-MASQUE 实网行为。
- `verify-release.ps1`（`-ExpectKernel dual -AllowUnsigned`）对更新后的 `HarmonyOS-sing-box-1.1.3-unsigned.hap` 实测 **PASS（0 项警告）**，识别为 `1.15.0-beta.2-reF1nd + 1.15.0-beta.4 + 官方(1.15.0-beta.4)`，两个 `.so` 共 137.3 MB。
- Node 离线回归 **25 套全部通过（`TOTAL_SUITES=25 FAILED=0`）**，含本轮新增断言（`audit-round18.cjs` 23 条、`audit-fuzz-round16.cjs` 111 条断言）。

## 文档

- `docs/BUILD.md`：构建步骤（工程已自带 `hvigorw.bat`）
- `docs/SIGNING.md`：签名与安装
- `docs/KERNEL.md`：内核与补丁说明
