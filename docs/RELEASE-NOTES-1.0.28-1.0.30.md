------officeclaw
Content-Disposition: form-data; name="file"; filename="RELEASE-NOTES-1.0.28-1.0.30.md"
Content-Type: text/markdown

# HarmonyOS sing-box 发布说明：1.0.28 → 1.0.30

发布日期：2026-12-14
适用平台：HarmonyOS（arm64-v8a，双内核：reF1nd / official）

本次连续发布三个版本：1.0.28 完成内核升级与两项功能修复，1.0.29 做全链路稳定性加固，1.0.30 重构默认配置并完成节点凭据脱敏。功能入口、界面与既有配置语义保持不变。

## 版本一览

| 版本 | 类型 | 未签名 HAP | SHA256 |
|---|---|---|---|
| 1.0.28 | beta1 / 双内核 | 116,603,805 B | `5b350da64837bd5976813a4438478ec646fdf15e877471eba8d58668430f3440` |
| 1.0.29 | beta1 / 双内核 | 116,627,981 B | `34aec8dd270490e95f5aa1e17a762fe8334c659a1d0e9418d571bb98668de268` |
| 1.0.30 | beta1 / 双内核 | 116,631,544 B | `9bf75c718cb912a83b36e748c5d6b5fc3ee8353e8664154ad13d322f5cc080ca` |

versionCode 依次为 `1000028` / `1000029` / `1000030`，支持覆盖升级。

---

## 1.0.28 — 内核升级到 sing-box 1.15.0-beta.1

### 内核

- reF1nd：`1.15.0-alpha.17-reF1nd` → `1.15.0-beta.1-reF1nd`（`libsbbridge.a`）
- 官方：`1.15.0-alpha.17` → `1.15.0-beta.1`（`libsbbridge_official.a`）

### 升级适配

1. beta.1 移除 `httpclient.ConfigureHTTP2Transport`。新增 `protocol/warpmasque/http2_config.go`，改用 `httpclient.NewHTTP2Config` + `http2.ConfigureTransports` 重建等价实现，保持 WARP MASQUE 的 HTTP/2 行为不变。
2. beta.1-reF1nd 上游缺少 `protocol/warpmasque`。从官方树同步 `protocol/warpmasque`、`transport/warpmasque`、`option/warp_masque.go`、`include/warp_masque*.go`，并补 `constant.TypeWARPMASQUE` 与注册调用，避免 WARP MASQUE 被静默裁掉。
3. beta.1 依赖新版 `wireguard-go`，模块缓存中的版本未含鸿蒙补丁。执行 `tools/patch-wireguard-cmsg.ps1` 补上 GSO/PKTINFO 处理，避免 WireGuard 握手 `EAFNOSUPPORT`。

### 功能修复

- **内核切换改为弹窗选择**：`设置 → 核心 → 内核` 由“点击直接切换”改为弹窗列出「官方（仅配置文件）/ reF1nd（支持订阅）/ 取消」，当前项高亮，重复选择提示「已是当前内核」；服务运行中仍拦截并提示先停止。
- **节点测速不可用**：旧实现 VPN 开启时直接禁用测速，VPN 关闭时内核未运行，两条路径都不可用。改为文件下单：
  - 主进程写 `<kernel>/delay-req.json`（`{id,names}`）
  - 扩展进程 `delayTick()` 每秒轮询，串行调用 `/proxies/<name>/delay`，逐节点回写 `delay-res.json`（`{id,done,results}`）
  - 主进程按 `id` 认领并增量刷新界面，超时预算为 `节点数 × 13s + 10s`
- **日志无上限**：新增 `KernelConfig.LOG_LIMITS` 与 `trimLogsByTable()`，统一裁剪：
  - `kernel.log` 4 MB / 保留 512 KB
  - `kernel.prev.log` 2 MB / 256 KB
  - `go-stderr.log` 1 MB / 128 KB
  - `vpn-test.log`、`.log.1` 1 MB / 256 KB
  - `warp-trace.log` 512 KB / 128 KB（每次 Open/Close，运行期可安全裁剪）

### 构建注意

- 替换 `entry/libs/arm64-v8a/*.a` 不会触发 CMake 重链，必须先删除 `entry/build` 与 `entry/.cxx`。
- DevEco 的 BiSheng 链接器需在沙箱外执行。

---

## 1.0.29 — 稳定性加固（功能与界面不变）

### 生命周期与定时器

- `Index.ets` 新增 `disposed` 标记：页面销毁后在 `startLocalKernel` 轮询、`testViaExtension` 循环、`loadGroups` / `openConns` / `loadSubUsage` 的 `await` 之后、`applyConnJson`、`getAppNativeMemInfoAsync` 回调、`scrollLogToEnd` 中统一拦截，避免退出后写状态或重挂定时器。
- `finishWarpMasque` 的 1.5 秒重启 VPN 改为可取消的 `warpDeferTimer`，`aboutToDisappear` 一并清理；同时递增 `warpTunnelGen` 让在途轮询失效。
- `VpnExtAbility.ets` 的 4 处退避 `setTimeout` 统一收进 `retryTimers`，`clearTimers()` 同时清理 interval 与 timeout。

### IO 与数据健壮性

- `exportFile`：不再整文件读入内存。优先 `copyFileSync`，失败则 1 MB 分块复制；两个 fd 均 `try/finally` 关闭，消除大文件导出 OOM 与句柄泄漏。
- `openFile`：按 `readSync` 实际长度解码，去掉尾部 `\u0000`。
- `applyConnJson` / `buildConnList`：`connections` 先做 `Array.isArray`，upload/download 用 `Number.isFinite` 清洗，脏数据不再进入 UI。

### 配置与原生层

- `KernelConfig.syncRules`：单条规则读/写失败只跳过该条，不再中断整轮同步导致内核缺规则集。
- `migrateLegacyLayout`：跳过 `vpn-desired.json`、`ui-bg`、`recovery.json`、`ui-crash.log`，避免把主进程状态搬进内核目录。
- `napi_init.cpp`：`MakeString` 显式长度并检查 `napi_create_string_utf8` 返回值；`SbStart` 检查第二次字符串读取；`SbProbeTun` 增加 `fd < 0` 校验。
- `vpnWant` 兜底包名改用 `ctx.abilityInfo.bundleName`，不再硬编码。

---

## 1.0.30 — 默认配置重构与脱敏

### 默认配置

- `rawfile/config.json`（本地模式）与 `rawfile/vpn-config.json`（VPN 模式）统一换成新的优化模板。
- DNS：新增 `cfq-dns`（DoH `/dns-query`）、`cfo-dns`（DoT 853）、`google-doh`、`google-dot`，六路上游 `evaluate` + `respond(race)` 并发；`final` 改为 `cf-dns`；保留 `optimistic` 与 8192 缓存；hosts 补全 Cloudflare / Google IPv6。
- VPN 模板保留兼容参数（`stack: gvisor`、`file_descriptor: 0`、`mtu: 1200`、`auto_route: false`），新增 `udp_timeout: 5m0s`、`udp_nat_max: 4096`。
- 本地模板只保留 `mixed-in`，不带 `tun-in`，避免本地模式启动内核失败。
- 默认日志级别 `trace` → `info`。

### 凭据脱敏

默认模板不包含个人节点信息：

- 节点 IP → `node1.example.com` ~ `node8.example.com`
- UUID → `00000000-0000-0000-0000-000000000000`
- SNI / WebSocket Host → `example.com`
- 标签 → `节点1` ~ `节点8`
- 删除个人服务器直连规则（`36.156.231.30/32`、`116.205.40.114/32`）
- 数据路径 → `__RULES_DIR__` / `__FILES_DIR__` 占位符

### 升级说明

- 覆盖安装**不会修改**手机上已有的配置。要使用新默认模板，请执行「恢复出厂」（会先自动备份当前文件）或新建配置。
- 默认节点为占位符，恢复出厂后需导入订阅或手动补全节点才能连接。

---

## 验证与已知限制

- 三个版本均完成 `clean` + `assembleHap` 构建，HAP 内 301 个文件；1.0.29 / 1.0.30 已通过 `hdc install -r` 安装到测试设备并核对 `bm dump` 版本号。
- 1.0.30 已扫描包内 `resources/rawfile/config.json`，确认无真实 IP、UUID、SNI 残留。
- 运行期回归尚未覆盖：启动/停止 VPN、后台恢复、内核切换、订阅更新与测速、WARP MASQUE、大文件导出、恢复出厂后重新导入订阅。建议按上述链路逐项验证。
- 1.0.29 / 1.0.30 为 beta1 未签名包，安装需使用对应签名配置重新签名；直接安装未签名包会报 `no signature file`。
------officeclaw--
