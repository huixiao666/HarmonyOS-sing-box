# 1.1.11 发布说明（WHATS-NEW · 第 27 轮）

**版本**：`1.1.11`（`versionCode 1000021`） · **包名**：`com.singuedene.singbox` · **真机验证**：HUAWEI nova 16 SE（HarmonyOS 7.0.0.111 / API 26）

本轮在 1.1.10 真机巡检基础上继续「边找边改」：针对日志隐藏测速、内存详情/内存页、订阅页布局、文件导出失败清理、冷启动初始化顺序做了 6 组修复，重新构建后以 1.1.11 覆盖安装并完成真机复验。

## 本次修了什么

### 1. 日志「隐藏测速」真正隐藏探针日志，保存行数口径统一（P2）

- 之前：日志页「隐藏测速」高亮时仍显示 `44 / 46 行`，满屏 `dns: www.gstatic.com IN AAAA/A`；网络质量探测经本地 mixed 入站产生的 `mixed[mixed-in]: → www.gstatic.com:443` 也会刷屏；日志菜单「保存 44 行」但实际导出 46 行。
- 现在：`isProbeLog()` 同时过滤 `dns:` 与 `mixed[mixed-in]:` 中访问 `www.gstatic.com` / `www.google.com` 的探测行（原 `generate_204`、`outbound connection to ...`、`urltest[` 规则保留）；日志菜单保存行数改为完整 `allLogLines` 行数，与导出全文一致。普通域名日志和日志详情/导出原文不受影响。
- 真机：隐藏测速开启 `41 / 49 行`（无 gstatic 行）↔ 关闭 `49 / 49 行`（可见 8 行 `dns: www.gstatic.com. IN A`）；菜单显示「保存 49 行」。

### 2. 内存详情弹层数值列真正实时刷新（P2）

- 之前：弹层顶部「实时刷新 · HH:mm:ss」每秒变，但总内存/已用/内核/应用/合计/Go 堆/协程等数值冻结——动态行经 `DetailRow(label, value)` 按值传参，ArkUI 收集不到 `@State` 依赖。
- 现在：新增 `@Builder LiveDetailRow(label, kind)`，在 UI 表达式里直接读取 `sysTotalMB/sysUsedMB/swap/memMB/kernelPssMB/appRssMB/appPssMB/heapMB/goroutineText()` 等状态，替换 11 行动态行。
- 真机（VPN 运行态）：间隔 4 秒，时间 `17:34:16 → 17:34:20`，内核 RSS `184 → 182 MB`、PSS `117 → 116 MB`，合计 RSS `367 → 365 MB`、PSS `204 → 203 MB`。

### 3. 内存详情页：停止后不再显示内核占用，取值/标题/布局修正（P2）

- 之前：服务停止时仍显示「内核进程 PSS 135 MB / RSS 230 MB」；内核 RSS 误用应用进程 RSS；排行标题写「本应用进程（RSS）」但实际列系统进程；整页垂直居中留出大片空白。
- 现在：内核 PSS/RSS 在 `!(running || vpnOn || starting)` 时显示「未运行」；内核 RSS 改用 `memMB`；排行标题改「系统进程 RSS 排行（前 25）」；Scroll 顶对齐；停止/停止内核/异步回调时清理 `kernelPssMB/appPssMB/appRssMB`，本机同进程仅在运行中复制 app 内存。
- 真机：停止态 PSS/RSS 均「未运行」、顶对齐、标题正确；运行态 PSS `116 MB` / RSS `182 MB`，与弹层同一时刻一致。

### 4. 订阅链接页顶对齐（P3）

- 之前：只有一个订阅时卡片悬在屏幕中部，上方大片空白。
- 现在：`SubscriptionsPage()` Scroll 增加 `.align(Alignment.Top)`，标题下紧贴订阅卡片与「添加订阅」按钮。真机已复验。

### 5. 导出失败清理半截文件（P3）

- 之前：整段复制失败走分块回退，若未完整写完（`!wrote`）仍可能提示成功并留下半截目标文件。
- 现在：未写完抛 `导出未完成` 进入统一 `catch` 删除目标文件并提示「导出失败」；成功 toast 使用最终分片文件名。
- 说明：该项由源码与离线断言锁定，未在真机执行文件导出。

### 6. 冷启动初始化顺序（P3）

- 之前：`onAppear` 先 `loadNodeServers()`/`loadDash()` 再 `loadUiSettings()`；冷启动默认 `activeConfig=config.json`，若实际激活的是「订阅」，节点表/仪表可能先按错误配置加载。
- 现在：`refreshConfigs()`、`subs=loadSubscriptions(...)` 之后先 `loadUiSettings()` 再 `loadNodeServers()`/`loadDash()`。真机 1.1.11 冷启动后仪表正确显示当前订阅；顺序由静态断言锁定。

## 包与校验

| 文件 | 大小 | SHA-256 |
| --- | --- | --- |
| `E:\1\dist\HarmonyOS-sing-box-1.1.11-unsigned.hap` | 152,390,639 B | `6416D5B85D67119CDD69DA4AC85B9BD63E05747842BFA46BE090CF7430CCA142` |
| `E:\1\dist\HarmonyOS-sing-box-1.1.11-signed.hap` | 153,618,628 B | `E1232DBC8BD769CBE06256789AD38E81A83928FD101874E74D96BB62DE1E6374` |

- 同目录另有对应的 `.sha256` 文件。
- 双内核：reF1nd `1.15.0-beta.2-reF1nd` + 官方 `1.15.0-beta.4`；`libentry.so` 73,744,104 B + `libkernel_official.so` 70,245,160 B。
- `ets/modules.abc`：971,200 B，SHA-256 `2866C399233C48887953F9749B3A4B0CC80640463C1E3CB4E6523313E8FFF992`（与本地编译产物一致）。
- `verify-release.ps1 -ExpectKernel dual`（unsigned `-AllowUnsigned` / signed）均 **PASS，0 警告**；`hap-sign-tool verify-app` **success**；**34 套** Node 回归全过（含新增 `audit-round27.cjs` 8/8）；ArkTS linter `Lint Check: OK`。

## 真机验证摘要（1.1.11 signed 覆盖安装）

- 安装：`hdc install -r` 成功，覆盖安装保留原配置与订阅；设置 → 应用页显示版本号 **1.1.11**。
- 订阅页：配置列表 → 订阅管理，卡片顶对齐，无大片空白。
- 内存详情页：停止态 PSS/RSS「未运行」、排行标题与顶对齐正确；运行态 PSS 116 MB / RSS 182 MB。
- 内存详情弹层：运行态打开，时间戳与内核/合计数值随刷新变化。
- 日志：网络质量测试后隐藏测速开 `41 / 49`、关 `49 / 49`（8 行 `dns: www.gstatic.com. IN A`）；菜单「保存 49 行」；测试后恢复隐藏测速开启。
- 启停回归：VPN 启动/流量转发/停止正常；验证结束后仪表页服务停止、激活配置「订阅」、无遗留弹层。

## 尚未真机穷举 / 已知边界

- F27-5 导出失败清理未真机执行文件导出；F27-6 冷启动顺序由静态断言锁定（真机仅验证冷启动结果正常）。
- 既有未真机穷举项：OpenVPN 真实握手、真实订阅更新/用量/provider 失败路径、Tailscale 终端/SSH/Taildrop/通知、恢复出厂/删除激活订阅等破坏性路径、崩溃/OOM 报告、长时任务与弱网切换等。
- reF1nd 内核在 VPN 扩展进程仍打印 `fswatch ... permission denied`（provider/rule-set 目录 watch），随后 `tun: started`、`sing-box started` 且 VPN 正常转发；属既有内核 fswatch 权限边界，本轮未改内核/原生库。
- 远程控制协议尚未接入（页面有明示）；内存不足报告/电源报告固定显示「空」，对应开关仅保存本地偏好，内核侧无接口。
- HarmonyOS 对 `/proc` 可见性有限，内存详情页进程排行在真机上只列出本应用自身 1 项。
- 已签名包使用本机 DevEco 调试证书，仅对本机/已登记设备有效；其它设备请用 DevEco 自动签名或 AGC 证书重签。

## 升级建议

- 从 1.1.10（或更早）直接用 `hdc install -r` 覆盖安装 signed 包即可，无需清除数据；升级前建议自行备份重要自定义配置。
- 源码与测试：`E:\1\github`（`tools/audit-round27.cjs`、`tools/audit-round26.cjs`、`tools/audit-round25.cjs` 等）；完整审计/修复/构建/验收细节见同目录《00》～《06》。