# HarmonyOS sing-box 1.1.20 深挖修复与验证完整结论文档（合并版）

> 合并日期：2026-12-24　｜　目标应用：HarmonyOS sing-box（`com.singuedene.singbox`，1.1.20 / 1000030）
> 专项：后台多应用运行时软件崩溃 / VPN 关闭 / 需要切换软件后才自动拉起；以及后台应用数量阈值试验
> 合并说明：本文由 `E:\1\文档\` 原 00～07 八份分册整理合并为一份完整结论文档，消除了分册重复的抬头与 F34-4 重复补遗；原始分册移入 `E:\1\文档\原始分册\` 备查。

## 文档结构

- **一、总览与一句话结论**：版本脉络、修复摘要、交付物、重要说明
- **二、深挖审计报告**：F33-1、F33B-1～3、F34-1～4、阈值试验、真机复验、已知边界
- **三、修复与优化清单**：逐项根因、修改点、改动统计、版本号元数据
- **四、构建与验证记录**：环境、构建命令、哈希与包体复核、验签、真机全时间线
- **五、回归测试与功能验收清单**：43 套 Node 回归、新增断言、静态检查、验收矩阵
- **六、发布说明**：面向用户的 1.1.20 WHAT'S NEW
- **七、维护与构建指南**：目录、版本号、命令、真机调试、常见坑
- **八、历史勘误**：1.1.3 发布说明校验块修正记录

---

# 一、总览与一句话结论

## 一句话结论

1. **崩溃/断线的本质不是 JS 崩溃，而是系统 LowMemoryKill 在回收进程**：后台多开重型应用时，系统先杀 `com.singuedene.singbox:vpn`（扩展进程），压力持续时**连 UI 进程 `com.singuedene.singbox` 也会一起杀**。1.1.19 风暴测试铁证：14:48:17 `:vpn` 被杀 → 14:48:22 进入 `ui restart cooldown 300000ms (step=3)` → **14:51:15 UI 进程也被杀**，之后设备上不再有任何 sing-box 进程，`vpn-state.json` 停在 14:48:17，`vpn-desired.json` 仍 `on:true`。此时没有 JS 看门狗存活，只剩 workScheduler 兜底或用户切回 App（`onPageShow → restoreVpnState`）——正是「VPN 关闭，需要切换软件后才自动拉起」。外层再叠加一个致命 bug：**链式看门狗任务把 `earliestStartTime` 当成绝对时间戳传（约 1.8e12 ms ≈ 57 年后触发）**，所以「UI 进程被杀」后唯一的系统级兜底从来没触发过。
2. **1.1.20 四组修复（含最终实证的 F34-4）**：
   - **F34-1（核心）**：`workScheduler.WorkInfo.earliestStartTime` 按 SDK 定义是**相对请求时刻的延迟毫秒数**，不是绝对时间戳。`WatchdogWork.registerWatchdog()` 与 `WatchdogExtension.scheduleNext()` 统一改传相对延迟（`WATCHDOG_CHAIN_SEED_MS` / `intervalMs`）；注册后调用 `workScheduler.obtainAllWorks()` 把系统侧登记的任务 ID 落盘为 `watchdog works in system: [4101,4102]`，便于区分「没注册上」与「注册上但未调度」。真机 1.1.20 已实测系统侧同时存在 4101（循环 2h）与 4102（链式 10min）。
   - **F34-2**：冷却退避由 60s→120s→300s 缩短为 **15s→30s→60s**（`handleVpnLost` 与 `restoreVpnState` 两处一致）。旧步进下 `:vpn` 重启十几秒又会被系统回收，两步就升到 300s；UI 若在 300s 冷却期间被系统一起回收，VPN 永久停摆。缩短后即使连续被杀，VPN 最长只停 60s，UI 存活窗口内来得及探测重连；1.1.19 的探测重连（预算满也放行一次、不扣预算）完整保留。
   - **F34-3**：`EntryAbility` 的长时任务生命周期（start / renew / cancel / stop / reconcile / 失败）落盘 `watchdog.log`（`[ui] continuous task …`），解决 hilog 缓冲 1～2 分钟即被刷掉、事后无法判断 UI 为何失去保活的问题。真机 1.1.20 已观测到 `[ui] continuous task started (dataTransfer) id=551` 与每 5 分钟 `renewed in place`（详见《四》第 7 节）。
   - **F34-4（P0，最终实证根因：为什么「后台 10 分钟 VPN 就关、必须切软件才拉起」）**：真机 `hilog` 系统服务日志实证 `CancelNotificationByBgTask: more than 10 min not update notification, notification remove`、`detailedCancelReason: 12`（`SYSTEM_CANCEL_DATA_TRANSFER_NOT_UPDATE`）。dataTransfer 长时任务若 10 分钟内未刷新进度通知，系统会撤销任务，但 App 的 `continuousTaskCancel` 回调 `reason` 仍报 `USER_CANCEL(1)`；旧代码只看 `reason` 就判成用户撤销，设 `userCancelledKeepAlive=true` 停掉续期定时器 → 3 秒后 UI 进程被冻结、后台判活停摆，只能切回 App 才恢复。**修复**：① 每 5 分钟续期时刷新进度通知：API 26.0.1+ 走 `updateDataTransferProgress`；本机 HarmonyOS 7.0.0.111（API 26.0.0）运行时实测该函数 `undefined`，按官方示例用 `notificationManager.publish` + 实况窗 `downloadTemplate`（`typeCode=8`、`SlotType.LIVE_VIEW`、同一 `notificationId`、进度 1..99 递增）刷新；② cancel 回调读取 `detailedReason`，只有 `USER_CANCEL_REMOVE_NOTIFICATION(3)` 才算用户撤销，`12` 按系统撤销重新拉起；③ 保存 start/reconcile 返回的 `notificationId` 并全链路留痕。真机最终版：`16:10:03.609Z continuous task started (dataTransfer) id=556 notificationId=485` → `16:15:03.567Z renewed in place (id=556)` → `16:15:03.611Z continuous task live view refreshed (notificationId=485, progress=1)`；按用户要求未再等待到 16:20:03 边界，10 分钟边界后存活未实测（旧版无刷新时在同一位置 10m03s 被系统撤销已实证）。
3. **阈值结论（真机，用户重点要求）**：
   - **轻量应用**：后台同时/顺序运行 **15 个轻量应用**，VPN 全程在线，最多出现 1 次 `:vpn` 瞬时重启（秒级自动恢复），**不进入冷却、不关闭 VPN**。
   - **重型应用（顺序冷启动）**：1.1.17 在第 19～20 个进入 60s 冷却（被杀点在 3/8/13）；1.1.18 与 1.1.19 各两次复测一致：第 3（拼多多）、6（QQ）、10（知乎）个各被系统回收一次并自动拉起，**第 14 个（相机）进入 60s 冷却**（1.1.18 H2 因安装后计数未清初值 count=1，在第 10 个提前进冷却）。即：**≤10 个重型应用：VPN 会短暂重启但不进冷却；第 14 个开始进入冷却；持续风暴（20+ 个反复冷启动、预算 5 条耗尽）时会出现 UI 进程也被回收的最坏情况**。
   - **1.1.19 修复后**：预算满 5 条时，120s 冷却到期仍能探测重连成功（14:48:02.335 → accepted 14:48:02.937，预算未变），证明「预算满不再永久拒绝」在真机生效。
   - **1.1.20 修复后**：即使 UI 进程被杀也有链式 watchdog（4102，相对延迟已修复）兜底，冷却最长 60s；且 F34-4 让长时任务通知每 5 分钟刷新一次，不再在第 10 分钟因「未更新通知」被系统撤销，UI 进程不再因此被冻结。链式 4102 单次 tick 在真机 10 分钟窗口内未观测到（系统 WorkScheduler 批处理/抑制，见《四》7.3），因此 F34-4 是维持后台判活的主力，4102 是 UI 被回收后的兜底。
4. **1.1.18 内存优化**：内核 NAPI 模块改为按需懒加载（`common/KernelModules.ets`），`:vpn` 进程 PSS 由 1.1.17 的 **115,593～121,443 kB** 降至 **61,784 kB（初始）/ 86,866 kB（稳定）**，`.so` PSS 由 72,858～75,837 kB 降至 46,923 kB；日志出现 `kernel module loaded lazily (official=false)`。

## 版本脉络（1.1.18 → 1.1.19 → 1.1.20）

| 版本 | 轮次 | 核心改动 | 真机结论 |
| --- | --- | --- | --- |
| 1.1.18 / 1000028 | 第 33 轮 | 内核 NAPI 模块懒加载（`KernelModules.ets`、`VpnExtAbility.ets`、`TailscaleClient.ets`） | 懒加载日志命中；`:vpn` PSS 约 62–87 MB（旧 ~116 MB） |
| 1.1.19 / 1000029 | 第 33 轮补充 | 预算满时冷却到期/回前台 `probeRetry` 放行一次（`vpnProbePending`）；`restoreVpnState` 预算满改为冷却退避；前台 tick 每 2s 自动 restore；`onPageShowVpnKick` 直接恢复 | H6：第 14 个进 60s 冷却、到期自动恢复；风暴：预算 5 条时 120s 冷却到期探测重连成功；发现 UI 进程也会被杀（14:51:15） |
| **1.1.20 / 1000030** | **第 34 轮** | **F34-1 链式看门狗 `earliestStartTime` 改为相对延迟 + `obtainAllWorks` 留痕；F34-2 冷却 15/30/60s；F34-3 长时任务生命周期落盘；F34-4 每 5 分钟刷新实况窗进度通知 + detailedReason 区分系统撤销** | 见《四》7.3：已安装、看门狗 [4101,4102] 登记、4101 实际 tick 并成功 scheduleNext、F34-4 实况窗刷新成功（progress=1）；4102 单次 tick 未观测到 |

## 本轮修复（1.1.20）

1. **F34-1 链式看门狗调度修复（P0，核心）**：`common/WatchdogWork.ets` 的 `buildChainWorkInfo(dir, bundleName, delayMs)` 调用点全部改为相对延迟：`registerWatchdog` 传 `WATCHDOG_CHAIN_SEED_MS`（600000），`WatchdogExtension.scheduleNext()` 传 `intervalMs`；旧实现 `Date.now() + 600000` 被系统当作 57 年后的延迟（真机 `watchdog.log` 在 1.1.17/1.1.18/1.1.19 只有 `watchdog chain seeded/scheduled`，从未出现 `workId=4102` 的 tick）。同时在注册后调 `workScheduler.obtainAllWorks()` 记录 `watchdog works in system: [4101,4102]`，并捕获异常记录 `watchdog obtainAllWorks failed/exception`。
2. **F34-2 冷却退避缩短（P0）**：`pages/Index.ets` 中 `handleVpnLost()` 与 `restoreVpnState()` 的 `cooldownMs` 由 `60000 / 120000 / 300000` 改为 **`15000 / 30000 / 60000`**（step 仍 1→2→3 并封顶 3）。配合 1.1.19 的 `probeRetry`/`vpnProbePending`：冷却到期放行一次探测重连（不扣预算），失败再次掉线仍进入下一档冷却，不会无限重连。
3. **F34-3 长时任务生命周期留痕（P1）**：`entryability/EntryAbility.ets` 新增 `logKeepAlive(text)`，把 `continuous task started (dataTransfer) id=N`、`continuous task renewed in place (id=N)`、`continuous task cancelled reason=R id=N user=…`、`continuous task start failed: …`、`continuous task stop failed: …`、`continuous task stopped id=N`、`continuous task reconcile: existing id=N count=M` 写入 `watchdog.log`。
4. **F34-4 长时任务 10 分钟撤销根因修复（P0）**：`EntryAbility` 每 5 分钟续期时刷新 dataTransfer 进度通知（API 26.0.1+ `updateDataTransferProgress`，本机 26.0.0 回退 `notificationManager.publish` 实况窗 `downloadTemplate`，同一 `notificationId`，进度 1..99 递增）；cancel 回调按 `detailedReason=12` 识别系统撤销（不再误判用户撤销），`detailedReason=3` 才尊重用户取消；保存/复用/复位 `notificationId`。详见《二》F34-4、《四》7.3（4）。
5. **测试适配**：新增 `tools/audit-round34.cjs`（5 条）与 `audit-round34b.cjs`（4 条：F34-4a/b/c/d）；`audit-round31.cjs` 链式任务期望改为相对延迟并加 `seedRelative` 反断言；`audit-round32.cjs`、`audit-round33b.cjs` 冷却期望改为 15/30/60s；`audit-round17.cjs` 测试桩补 `logKeepAlive()`。版本断言同步至 1.1.20 / 1000030。

## 交付物（1.1.20）

| 交付物 | 路径 | 大小 / SHA-256 |
| --- | --- | --- |
| 新版本未签名 release HAP | `E:\1\dist\HarmonyOS-sing-box-1.1.20-unsigned.hap` | 152,405,099 字节；`BA0A9A94507ED6C16E3CD9B28AA3375FED19701253B3EB68BAFC7A9B80E28786` |
| 新版本已签名 release HAP（已真机安装验证） | `E:\1\dist\HarmonyOS-sing-box-1.1.20-signed.hap` | 153,628,744 字节；`5F2307290939A6F3D88151A522773CEFB143E7FBA6D766C8B3ECB6E2363D6834` |
| 哈希伴随文件 | `E:\1\dist\HarmonyOS-sing-box-1.1.20-*.hap.sha256` | `<大写HEX>  <文件名>`（ASCII，两空格分隔，无 `*`） |
| 源码（已改） | `harmony/Demo/entry/src/main/ets/pages/Index.ets`、`entryability/EntryAbility.ets`、`common/WatchdogWork.ets`、`watchdog/WatchdogExtension.ets`；1.1.18/1.1.19 的 `common/KernelModules.ets`（新增）、`vpnextension/VpnExtAbility.ets`、`common/TailscaleClient.ets`；版本号 3 处；`tools/audit-round17/26~34*.cjs`、`tools/test-tailscale-review.cjs` | 见《三》 |
| 文档目录 | `E:\1\文档\` | 00～07（本目录，1.1.20 版） |
| 归档 | `E:\1\dist\release-1.1.20\` | 00～07 + `WHATS-NEW-1.1.20.md` |
| 仓库发布说明 | `E:\1\github\docs\WHATS-NEW-1.1.20.md` | 同 05 文档 |

> 1.1.17 及更早的 HAP 与 `dist\release-1.1.3` ～ `release-1.1.17` 归档未改动；1.1.18 / 1.1.19 两包保留在 `E:\1\dist\`。

## 重要说明（如实告知）

- 1.1.20（最终包）已安装到真机并完成后台空闲保活复验（长时任务 started/renewed、实况窗进度刷新成功、`watchdog works in system: [4101,4102]`、4101 tick 并重新调度 4102）；**不代表全部功能已在真机穷举**：
  - **F34-4 的 10 分钟边界**：最终包在 16:15:03 已成功刷新实况窗进度（第 1 次续期点），按用户要求未继续等到 16:20:03 边界；旧版（仅 `updateBackgroundRunning`、无进度刷新）在 15:18:24、15:50:32 两次于启动后约 10m03s 被系统以「more than 10 min not update notification」撤销（`detailedCancelReason: 12`）、UI 3 秒后冻结，已实证。最终包越过 10 分钟边界的存活情况待下一次长时后台运行复核。
  - **UI 进程被系统回收后链式 watchdog 自动拉起 VPN**：已实证 4101 在 15:15:00 实际 tick 并 `watchdog chain scheduled, category=alive next=600000ms`；但 4102 单次 tick 在多个 10 分钟窗口（含熄屏空闲）内未观测到，可能受系统 WorkScheduler 批处理/前台冻结抑制；该端到端场景由代码路径 + `audit-round34.cjs` 覆盖，F34-4 修复后 UI 进程不再因长时任务被系统撤销而冻结，4102 仅作 UI 被 LowMemoryKill 后的二线兜底。
  - **冷却 15/30/60s 真实连续被杀**：真机空闲保活期间未触发 LowMemoryKill；步进与文案由 `audit-round32.cjs` F32-1b/1c、`audit-round33b.cjs` B33B-2/3 与 `audit-round34.cjs` F34-2 行为测试覆盖。
  - **长时任务 cancelled 回调**：已在真机观测到 `continuous task cancelled reason=1 id=551 user=true`（15:18:24）与 `reason=1 id=553 user=true`（15:50:32），结合系统 hilog `detailedCancelReason: 12` 证明是系统「未更新通知」撤销而被旧代码误判为用户撤销；最终版已按 `detailedReason` 区分。
  - **官方内核（official=true）懒加载**：1.1.18 仅真机验证 reF1nd 内核（`official=false`）；官方内核路径需在 UI 切换内核后另行验证。
  - **Tailscale 生命周期修复（F30-1～F30-6）**：仅源码断言与 Node 行为测试覆盖；真实 Tailscale 端点未穷举。
  - **内存不足报告 / 电源报告 / 在线更新 / 远程控制 / Tailscale 实时网速通知**：未接入，沿用页面原说明；`WarpField` 未实际渲染；`/proc` 受限导致内存排行仅 1 项；reF1nd 内核 `fswatch … permission denied` 为非阻塞日志边界。
  - **未真机穷举项**：OpenVPN 真实握手、真实机场订阅更新/用量、Tailscale 真实链路、恢复出厂/删除激活订阅等破坏性路径、文件导出成功/失败注入、弱网/后台切换等，见《五》第 4 节。
- 真机既有非阻塞日志：reF1nd 内核在扩展进程启动时打印 `ERROR provider: watch provider files: fswatch … permission denied` 与 `ERROR router: watch rule-set files … permission denied`，随后仍 `sing-box started …`；本轮未改 native/内核 `.so`。
- 1.1.20 两个 HAP 的 `ets/modules.abc` 与本地编译产物一致（`410EB07E…083B62`）；双内核仍为 reF1nd `1.15.0-beta.2-reF1nd` + 官方 `1.15.0-beta.4`（`libentry.so` 73,744,104 B、`libkernel_official.so` 70,245,160 B、`libc++_shared.so` 1,262,504 B，与 1.1.17 一致）。

---

# 二、深挖审计报告

## 1. 审计对象与方法

| 对象 | 路径 / 版本 |
| --- | --- |
| 应用源码（本轮累计改动） | `harmony/Demo/entry/src/main/ets/pages/Index.ets`（1.1.19/1.1.20 后台自愈与冷却）；`common/KernelModules.ets`（1.1.18 新增）、`vpnextension/VpnExtAbility.ets`、`common/TailscaleClient.ets`（1.1.18 懒加载）；`common/WatchdogWork.ets`、`watchdog/WatchdogExtension.ets`（1.1.20 链式任务）；`entryability/EntryAbility.ets`（1.1.20 长时任务留痕） |
| 基线源码 | 1.1.17 / `1000027`，git commit `685d636`（第 32 轮）；本轮后版本 1.1.20 / `1000030` |
| 中间交付 | `E:\1\dist\HarmonyOS-sing-box-1.1.18-signed.hap`（1.1.18 / 1000028）、`HarmonyOS-sing-box-1.1.19-signed.hap`（1.1.19 / 1000029） |
| 本轮交付（复验用） | `E:\1\dist\HarmonyOS-sing-box-1.1.20-signed.hap`（1.1.20 / 1000030，已 `hdc install -r` 覆盖安装并验证） |
| 真机 | **HUAWEI nova 16 SE（型号 CAS-AL50）**，HarmonyOS `7.0.0.111(SP10C10)` / OpenHarmony `7.0.0.111`，API 26，屏幕 1080×2340，深色模式，MemTotal 7,797,500 kB；`hdc list targets` 在线 1 台；包名 `com.singuedene.singbox` |
| 真机交互工具 | `hdc install -r`、`bm install -p … -r -d`（降级）、`aa start -b <bundle> -a <ability>`（批量启动其它应用/后台切换）、`aa force-stop`、`ps -ef`、`hidumper --mem <pid>`、`hidumper -e --list com.singuedene.singbox`、`hdc shell` 读写应用 `files/` 下的 `watchdog.log`、`ref1nd/vpn-state.json`、`restart-budget-ui.json`、`vpn-desired.json` |
| 构建/检查 | DevEco Studio `E:\Program Files\Huawei\DevEco Studio`（SDK 26.0.1.130），hvigor release 构建；`verify-release.ps1`、`hap-sign-tool`、ArkTS `linter-cli`、Node 回归（DevEco 自带 node + `tools/arktsdoc/node_modules/typescript`） |

**方法**：承接用户核心诉求「后台多个软件运行，软件容易崩溃，VPN 关闭；需要切换软件后才自动拉起」与「测出多少个软件后台运行是稳定的、多少个是崩溃的」。1.1.17 已修复「连试到上限永久放弃」和「回前台不恢复」；本轮继续沿着「内存占用 → 被系统回收阈值 → 预算满后恢复 → 风暴下 UI 进程也被回收 → 系统级看门狗是否可靠」逐层加压。每个修复均在真机复现/复验，并用 Node 离线回归锁定。

## 2. 本轮发现（5 组）

### F33-1（P1，1.1.18）`:vpn` 进程一启动就加载完整 NAPI/内核模块，内存偏高

- **源码定位**：`vpnextension/VpnExtAbility.ets`、`common/TailscaleClient.ets` 模块顶层 `import libentry from 'libentry.so'`。
- **问题**：`:vpn` 进程一创建就加载 `libentry.so`（73.7 MB）及 Go 运行时/内核，即使 VPN 尚未真正启动也常驻高内存。1.1.17 真机 `hidumper --mem <vpn-pid>`：PSS 115,593–121,443 kB，`.so` PSS 72,858–75,837 kB；后台多开时是最先被 LowMemoryKill 的对象。
- **修复**：新增 `common/KernelModules.ets`，通过 `loadNativeModule('libentry.so')` 按需懒加载并缓存；`VpnExtAbility` 与 `TailscaleClient` 统一改走 `loadKernelModule()`；不改 native/内核。
- **验证**：真机日志 `kernel module loaded lazily (official=false)`、`sbStart => ok`、`kernel state: running`；`:vpn` PSS 61,784 kB（初始）/86,866 kB（稳定），`.so` PSS 46,923 kB；`audit-round33.cjs` 9 条通过。

### F33B-1～3（P0/P1，1.1.19）预算满后冷却到期重试仍被拒、restore 永久拒绝、前台 tick 不恢复

- **源码定位**：`pages/Index.ets` · `handleVpnLost()`、`restoreVpnState()`、`tick()` 前台分支、`onPageShowVpnKick()`。
- **问题**：`restart-budget-ui.json` 10 分钟 5 条预算满后：
  1. `handleVpnLost()` 冷却到期重试被 `!vpnRestartAllowed()` 再次拒绝，并把 `vpnCooldownStep` 60s→120s→300s 升级，始终没真正重试；
  2. `restoreVpnState()` 预算满直接永久拒绝（「已暂停自动恢复，请手动开启」），不再自动恢复；
  3. 前台 `tick()` 只在 `vpnOn=true` 时 `syncVpnState()`，`vpnOn=false` 且 desired 时不会重试 restore。
  - **1.1.17 降级真机复现（H5）**：预算 5 条时首次丢失 14:30:10 进入 `ui restart cooldown 60000ms (step=1)`，60s 后变 120000、再变 300000（未发起重连），VPN 静默关闭到 14:38:11.365 预算窗口过期才恢复 —— 约 8 分钟。
- **修复**：
  - 新增字段 `vpnProbePending`；`handleVpnLost()` 在冷却到期（`vpnCooldownUntil > 0`）或 `vpnProbePending` 时置 `probeRetry=true`，放行一次重连且不调用 `consumeRestartBudget`；失败再次掉线仍受 `vpnRestartCount>=3 || !vpnRestartAllowed()` 约束进入更长冷却；
  - `restoreVpnState()` 入口消费 `vpnProbePending`；冷却期内更新 `statusText='连接中断，N 秒后自动重试…'` 静默返回；冷却到期 `probeRetry=true`、清冷却与 `vpnRestartCount`；预算拒绝时不再永久拒绝，改为 `vpnCooldownStep` 递增、设置 `vpnCooldownUntil`、状态文案倒计时、记 `restore cooldown …ms (step=N), will retry`；
  - `tick()` 前台每 2 秒（`tickCount === 0`）在 `!vpnOn && !starting && !vpnStarting && !resumePending && isVpnDesired(filesRoot())` 时调用 `restoreVpnState()`；
  - `onPageShowVpnKick()` 清冷却后置 `vpnProbePending=true`，并在 `!vpnOn && !running && !starting && !resumePending && isVpnDesired` 时直接 `restoreVpnState()`。
- **验证**：1.1.19 H6（预算 `[]`）：第 3 拼多多 14:41:49.552（count=1 → accepted 14:41:50.246 pid 49528）、6 QQ 14:42:13.379（count=2 → accepted 14:42:14.093 pid 50659）、10 知乎 14:42:33.477（`memory pressure level=5`，count=3 → accepted 14:42:34.243 pid 51793）；第 14 相机 14:42:59.441 进入 60s 冷却；14:43:59.377 到期 `vpn lost: restart extension (count=1, lostCount=118)` → accepted 14:43:59.952（pid 54421，running since 14:44:03.027，预算仍 3 条）。风暴 S1 预算满 5 条时，14:46:02.516 进入 120s 冷却，14:48:02.335 到期探测重连 `count=1, lostCount=235` → accepted 14:48:02.937，预算未扣减 —— 证明 probe 放行真机生效。`audit-round33b.cjs` 6 条通过。

### F34-1（P0，1.1.20 核心）链式看门狗 `earliestStartTime` 传了绝对时间戳，系统排到约 57 年后

- **源码定位**：`common/WatchdogWork.ets` · `buildChainWorkInfo` / `registerWatchdog`；`watchdog/WatchdogExtension.ets` · `scheduleNext`。
- **问题**：SDK 定义 `earliestStartTime` 为「Interval between the initial execution time and the request time for a task, in milliseconds」——**相对请求时刻的延迟毫秒数**。旧代码传 `Date.now() + WATCHDOG_CHAIN_SEED_MS` / `Date.now() + intervalMs`（约 1.8e12 ms），系统当成约 57 年后的首次执行。
  - 真机日志：1.1.17/1.1.18/1.1.19 每次启动都有 `watchdog chain seeded, next=600000ms`；全程仅 12:29:00.303Z 出现一次循环任务 `watchdog tick (workId=4101)`，其后 12:29:00.311Z `watchdog chain scheduled, category=alive next=600000ms`；`workId=4102` 的 tick 一条都没有；14:14 以后连 4101 也不再触发。
  - 后果：1.1.19 风暴 14:51:15 UI 进程也被系统回收后，设备无任何 sing-box 进程，`vpn-desired.json` 仍 `on:true`；唯一能自动恢复的 workScheduler 从未工作，只能等用户切回 App。
- **修复**：`registerWatchdog` 改 `buildChainWorkInfo(dir, bundleName, WATCHDOG_CHAIN_SEED_MS)`；`scheduleNext` 改 `buildChainWorkInfo(dir, bundle, intervalMs)`；`buildChainWorkInfo` 注释写明相对延迟语义；注册后调 `workScheduler.obtainAllWorks()` 把系统侧登记的 workId 写入 `watchdog.log`（`watchdog works in system: [4101,4102]`，失败/异常也留痕）。
- **验证**：`audit-round31.cjs` F31-1a/1b 改为相对延迟期望（`earliestStartTime === interval` 且不出现 `Date.now() + …`）；`audit-round34.cjs` F34-1a/1b 通过；真机 1.1.20 首次启动输出 `watchdog works in system: [4101,4102]`，链式 tick 见 4.3。

### F34-2（P0，1.1.20）冷却 60/120/300 秒过长，UI 进程在冷却窗口内也被系统回收

- **源码定位**：`pages/Index.ets` · `handleVpnLost()`、`restoreVpnState()` 的 `cooldownMs`。
- **问题与现场**：1.1.19 风暴 S1 中，`:vpn` 14:48:02.937 探测重连成功后只活了约 19 秒（`vpn-state.json` 最后心跳 14:48:17.213），14:48:22.026 进入 `ui restart cooldown 300000ms (step=3)`；UI 进程在 14:51:15.469 写下最后一条 `bg watch alive` 后也被 LowMemoryKill。此时距 300s 冷却到期（14:53:22）还差约 2 分钟，但进程已全灭、链式看门狗又因 F34-1 不触发 → VPN 一直关着直到用户打开 App。
- **修复**：两处冷却步进统一缩短为 **`this.vpnCooldownStep === 1 ? 15000 : (this.vpnCooldownStep === 2 ? 30000 : 60000)`**，step 仍 `cap 3`；保留 `probeRetry` 一次放行、稳定 RUNNING 2 分钟复位、手动启动清冷却。
- **验证**：`audit-round32.cjs` F32-1b/1c 与 `audit-round33b.cjs` B33B-2/3 的冷却期望改为 15/30/60s 后通过；`audit-round34.cjs` F34-2 静态确认两处一致且旧 120000/300000 不再出现。真机 1.1.20 空闲复验期间未触发 LowMemoryKill（如实说明）。

### F34-3（P1，1.1.20）长时任务生命周期只写 hilog，事后无法诊断 UI 为何失去保活

- **源码定位**：`entryability/EntryAbility.ets` · `registerCancelListener`、`doStartKeepAlive`、`doRenewKeepAlive`、`doStopKeepAlive`、`syncWatchdog`。
- **问题**：`dataTransfer` 型长时任务会被系统因「数据传输速率低」或「未更新进度」取消；旧代码只在 cancel 回调写 `hilog.warn`，hilog 缓冲约 1～2 分钟即被刷掉（`hilog -x` 全量约 7800 行，无 sing-box 记录），UI 进程被杀后无法判断它是否曾失去保活。另外工具限制下无法在 `/proc`/系统侧读到长时任务状态。
- **修复**：新增 `logKeepAlive(text)`（`watchdogLog(this.context.filesDir, '[ui] ' + text)`，try/catch 吞异常）；在 cancel 回调、start 成功/失败、renew 成功/失败、stop 成功/失败、reconcile 发现已有任务/失败处写入 `watchdog.log`。
- **验证**：`audit-round34.cjs` F34-3 通过；真机 1.1.20 实测 `15:08:21.116Z [ui] continuous task started (dataTransfer) id=551`、`15:13:21.049Z [ui] continuous task renewed in place (id=551)`；10 分钟空闲窗口内未出现 cancelled（见 4.3）。

### F34-4（P0，1.1.20 最终实证根因）dataTransfer 长时任务 10 分钟未刷新通知被系统撤销，且回调误报 USER_CANCEL 被当成用户撤销

- **源码定位**：`entryability/EntryAbility.ets` · `registerCancelListener`、`doRenewKeepAlive`、`refreshDataTransferProgress`、`refreshLiveViewNotification`、`doStartKeepAlive`、`doStopKeepAlive`。
- **现场（真机系统日志，1.1.20 首版）**：`hilog` 出现 `resource_schedule_service/CONTINUOUS_TASK: CancelNotificationByBgTask: more than 10 min not update notification, notification remove`、`SetReason detailedCancelReason: 12`、`OnContinuousTaskStop ... cancelReason 1 detailedCancelReason 12`。应用侧 `watchdog.log` 对应 `15:18:24.xxxZ [ui] continuous task cancelled reason=1 id=551 user=true`（启动于 15:08:21，约 10m03s）与 `15:50:32.xxxZ ... reason=1 id=553 user=true`（启动于 15:40:29，约 10m03s），且取消后 1–3 秒内 `bg watch alive` 停止（UI 进程被冻结），VPN 扩展仍活着但失去 UI 判活，只能切回 App（`aa start`）后才重新启动长时任务。
- **根因**：官方约束 DATA_TRANSFER 型长时任务必须持续更新进度通知（首次超过 10 分钟未更新即撤销）；旧代码每 5 分钟只调 `updateBackgroundRunning(context, BG_MODES)`，它只续期任务不刷新通知时间戳（真机 5 分钟续期仍在第 10 分钟被撤销）。且 API 26 的 `ContinuousTaskCancelInfo.detailedReason` 才能区分「系统未更新撤销=12」与「用户移除通知=3」，旧代码只看 `reason=USER_CANCEL(1)`，置 `userCancelledKeepAlive=true` 并停止续期，不会自动重建。
- **修复**：① `doRenewKeepAlive` 每 5 分钟调用 `refreshDataTransferProgress()`：若运行时存在 `backgroundTaskManager.updateDataTransferProgress`（API 26.0.1+）则调用；本机 HarmonyOS 7.0.0.111（API 26.0.0）实测该函数 `undefined`（日志 `updateDataTransferProgress is not callable, updateDataTransferProgress is undefined`），按官方 `startBackgroundRunning()` 示例回退 `notificationManager.publish` + 实况窗 `downloadTemplate`（`NOTIFICATION_CONTENT_SYSTEM_LIVE_VIEW`、`systemLiveView.typeCode=8`、`SlotType.LIVE_VIEW`、同一 `notificationId`、`progressValue` 1..99 递增）。② `doStartKeepAlive` 保存 `notif.notificationId`、`getAllContinuousTasks` 对账读取 `first.notificationId`、`stop/cancel` 复位。③ cancel 回调读取 `detailedReason`：`SYSTEM_CANCEL_DATA_TRANSFER_NOT_UPDATE(12)` 视为系统撤销并重试，`USER_CANCEL_REMOVE_NOTIFICATION(3)`（或旧版无 detailedReason 且 reason=USER_CANCEL）才视为用户撤销。④ 日志格式增加 `detailed=` 与 `systemNotUpdate=true`，续期日志打印 `notificationId`。
- **验证**：`audit-round34b.cjs` 4 条（F34-4a 双路径刷新、F34-4b detailedReason 判定、F34-4c 5min<10min、F34-4d notificationId 全链路）通过；43 套回归全部通过。真机最终包：`16:10:03.609Z continuous task started (dataTransfer) id=556 notificationId=485`；`16:15:03.567Z renewed in place (id=556)`；`16:15:03.611Z continuous task live view refreshed (notificationId=485, progress=1)` 成功。按用户要求未等待到 16:20:03 的 10 分钟边界，边界后存活未实测（旧版无刷新同一位置 10m03s 被撤销已实证）。
## 3. 后台应用数量阈值试验（真机）

> 方法：所有试验均为真机实际操作，脚本/数据在 `E:\1\tmp\r33-*.csv|log`、`r33b-*`；轻量应用与重型应用分开测；重型应用顺序冷启动（每轮 `aa force-stop` + `aa start`）以模拟用户「后台同时运行」的内存压力。

| 试验 | 版本 | 类型 / 规模 | 结果 |
| --- | --- | --- | --- |
| 轻量 T1/T2 | 1.1.17～1.1.18 | 后台 15 个轻量应用 | **稳定**：VPN 全程在线；最多 1 次 `:vpn` 瞬时重启（约 0.6–0.8s 自动拉起）；不进入冷却、VPN 不关闭 |
| 重型 H1 | 1.1.17 | 顺序打开重型应用 | 第 3、8、13 个各被杀一次并自动拉起；第 19～20 个进入 60s 冷却 |
| 重型 H2/H3/H4 | 1.1.18 | 顺序打开重型应用（3 次复测） | 均为**第 14 个（相机）进入 60s 冷却**（H2 因安装后残留 count=1 在第 10 个提前冷却）；冷却到期均自动恢复并稳定运行；稳定 2 分钟后预算 `[]` |
| 重型 H6 | 1.1.19 | 顺序打开重型应用（干净预算） | 第 3（拼多多）、6（QQ）、10（知乎）各被回收一次并自动拉起；第 14（相机）14:42:59 进入 60s 冷却；14:43:59 到期自动恢复（预算仍 3 条） |
| 风暴 S1 | 1.1.19 | 22+ 个重型应用轮转 force-stop + 冷启动，持续 7 分钟 | 预算 5 条满；14:46:02 进入 120s 冷却；14:48:02 到期探测重连成功；14:48:17 再被杀 → 14:48:22 进入 300s 冷却；**14:51:15 UI 进程也被系统回收**，之后无 sing-box 进程（旧代码永久停摆，只能切 App 恢复） |

**阈值结论（直白版）**：

- **15 个轻量后台应用：稳定，不关 VPN。**
- **重型应用约每 3～6 个被系统回收一次 `:vpn`**，前 10 个都能秒级自动拉起；**第 14 个重型应用开始进入冷却**（旧版 60s→最长 300s；1.1.20 改为最长 60s）。
- **持续 20+ 个重型应用反复冷启动（风暴）会耗尽 5 条预算并可能连 UI 进程一起被回收**——这是系统内存管理的硬边界，不是应用 JS 崩溃；1.1.20 通过修复链式看门狗（F34-1）与缩短冷却（F34-2）让这种最坏情况下仍能自动恢复（链式 tick 事实见 4.3）。
- 注：进入冷却时 MemAvailable 仍有约 1.2～1.6 GB（H2/H3/H4），说明系统回收并不只由「剩余内存绝对值」决定，还与进程优先级/长时任务状态/后台时长有关。

## 4. 真机巡检与复验

### 4.1 1.1.18（第 33 轮）懒加载与阈值试验

- 安装 1.1.18 signed → `aa start` → 日志 `kernel module loaded lazily (official=false)`、`sbStart => ok`、`kernel state: running`；`:vpn` PSS 61,784 kB（初始）/ 86,866 kB（稳定），`.so` PSS 46,923 kB；对比 1.1.17 基线 PSS 115,593–121,443 kB、`.so` PSS 72,858–75,837 kB。UI 截图 `E:\1\tmp\r33-home.jpeg` 显示仪表页正常（已启动、上下行速率、隧道 1）。
- H2/H3/H4 阈值试验：见第 3 节；H3 冷却到期 14:23:07.143 → accepted 14:23:07.688（pid 27125）；H2 14:17:53.083 → accepted 14:17:53.609（pid 17365）。

### 4.2 1.1.19（第 33 轮补充）H5 降级复现 + H6 + 风暴 S1

- **H5 降级复现**：`hdc install -r` 报 `install version downgrade` code 9568263；改用 `hdc file send` + `bm install -p /data/local/tmp/singbox-1.1.17.hap -r -d` 成功（备份 files 目录 94 文件 2.8 MB 到 `E:\1\tmp\r33-appdata-1.18-backup`）。预算满 5 条时：14:30:10 进入 `ui restart cooldown 60000ms (step=1)` → 60s 后 `120000ms (step=2)`（未重连）→ `300000ms (step=3)` → 直到 14:38:11.365 `count=1, lostCount=595` → accepted 14:38:11.941；VPN 静默关闭约 8 分钟。
- **H6（1.1.19）**：见 2 节 F33B 描述；`restart-budget-ui.json` 保持 3 条，`:vpn` 每次自动拉起。
- **风暴 S1**：见 2 节 F34-2 描述；`watchdog.log` 最后一条 14:51:15.469，22:57:15 `ps -ef | grep singuedene` 无输出；`vpn-desired.json` 仍 `{"on":true,"ts":1798037282937}`、`vpn-state.json` 停在 `{"ts":1798037297213,"since":1798037284856,…}`；`restart-budget-ui.json` 仍 `[1798036909537,1798036933270,1798036953462,1798037103022,1798037124191]`。`r33b-S1.log` 有两次 `=== storm S1 start`（22:44:48 / 22:49:55），CSV 77 行（第二次重写）。

### 4.3 1.1.20（第 34 轮）真机复验（signed，最终包）

- **安装与启动（23:07:38 前后）**：`hdc install -r` 成功；`aa start` 后 `watchdog.log`：
  - 15:07:41.515Z `watchdog registered, cycle=7200000ms`；15:07:41.527Z `watchdog chain seeded, next=600000ms`；**15:07:41.578Z `watchdog works in system: [4101,4102]`**；
  - 15:07:41.906Z `[ui] page show: vpn desired but off, restore vpn` → 15:07:42.964Z `[ui] vpn extension start accepted (auto=true)`；随后再次注册看门狗并输出 `watchdog works in system: [4101,4102]`；
  - `ps`：UI pid 54833、`:vpn` pid 55062；`vpn-state.json` `phase=running`；`restart-budget-ui.json` `[1798038461906]`；`vpn-desired.json` `{"on":true,"ts":1798038462964}`。
- **后台空闲保活（23:08:21 起）**：`aa start -b com.huawei.hmos.filemanager -a MainAbility` 切后台 →
  - 15:08:21.041Z `[ui] page hidden: bg watchdog armed (timerAlive=true, vpnOn=true)`；
  - 15:08:21.116Z `[ui] continuous task started (dataTransfer) id=551`；
  - 每 30 秒 `[ui] bg watch alive, vpnOn=true selfHeals=0` 持续；
  - 15:13:21.049Z `[ui] continuous task renewed in place (id=551)`（5 分钟原地续期落盘成功）；
  - 两进程持续存活、`vpn-state.json` 心跳 ts 持续刷新（`phase=running`）。
- **链式 watchdog 实际触发**：15:15:00.297Z 观测到 `watchdog tick (workId=4101)` → `alive: phase=running age=607ms, skip` → `watchdog chain scheduled, category=alive next=600000ms`，证明修复后的相对延迟调度可执行并成功续排；`workId=4102` 单次 tick 在 15:07→15:18、15:40→15:50 及后续空闲窗口中均未观测到（旧版在 15:18/15:50 被系统按 F34-4 撤销长时任务并冻结 UI，可能是抑制因素），如实记录为「未观测到」，不宣称已端到端验证。

## 5. 已知边界（如实告知）

1. **后台看护窗口**：UI 进程存活（含后台）→ 每 500ms 心跳判活，扩展死后约 5 秒判死并重拉（F31-4）；连续被杀到连试上限或 10 分钟 5 次预算耗尽 → 进冷却（1.1.20 为 15s/30s/60s，期间 VPN 断开、状态文案倒计时），到期探测重试一次（F33B）；冷却期间切回 App 立即清冷却重试；稳定运行 2 分钟预算与冷却等级归零。UI 进程也被系统回收 → 链式 watchdog 4102（1.1.20 修复相对延迟后由系统调度，tick 可能被系统延后）或用户切回 App 恢复；用户强停（`aa force-stop`）→ 系统取消所有延迟任务，需手动打开应用（系统语义）。
2. **冷却期仍会断网**：节流是必要的（防配置坏了无限重拉）；后台持续被杀时仍有冷却断网窗口（1.1.20 最长 60 秒，之前最长 300 秒）。
3. **1.1.20 真机未直接命中项**：冷却 15/30/60 步进连续真实 LowMemoryKill、UI 进程被杀后仅靠 4102 tick 拉起、最终包越过 10 分钟通知刷新边界后的存活（仅验证到 5 分钟续期刷新成功）、官方内核懒加载（`official=true`）—— 冷却/4102 由 Node 断言/代码路径 + 4101 tick 证据覆盖；`continuous task cancelled` 已被真机观测并定位为 F34-4；官方内核需切内核后另行验证。
4. **1.1.19 风暴测试脚本异常**：首次调用 600s 超时后疑似重跑导致日志重叠/CSV 重写，已在 4.2 如实记录。
5. **Tailscale 修复范围（前轮）**：F30-1～F30-6 仅源码断言与 Node 行为测试，真实控制端未穷举。
6. **内存不足 / 电源报告采集未接入**：页面与开关仅保存偏好（1.1.12 起如实标注）。
7. **通知范围**：「启用 Tailscale 通知」只控制 Tailscale 扩展通知；「在通知中显示实时网速」未接入，已禁用展示。
8. **在线更新未接入**：更新来源 / 通道 / GitHub Token / 自动检查更新仅保存偏好；请通过安装新版本包更新。
9. **远程控制协议未接入**：服务器地址/Token 仅本地保存。
10. **reF1nd 内核 fswatch 权限日志**：VPN 扩展进程启动仍出现 `fswatch ... permission denied`，随后仍 `sing-box started` 且 VPN 正常；本轮未改 native/内核。
11. **`WarpField` 按值传参**：当前路径在 `warpReady=true` 后立即 `showWarp=false`，实际不渲染，暂未改。
12. **内存详情页进程排行**：HarmonyOS `/proc` 可见性有限，真机排行仅本应用 1 项。
13. **未真机穷举**：OpenVPN 真实握手、真实机场订阅更新/用量、Tailscale 真实链路、文件导出注入、恢复出厂/删除激活订阅等破坏性路径、弱网等，详见《五》第 4 节。

## 6. 前轮修复摘要（1.1.14 ～ 1.1.17，保持有效）

- **F32-1～3（1.1.17）**：连试到上限改冷却退避不再 `vpnOn=false` 永久放弃；`onPageShow` 踢恢复（清冷却 / desired 却未开则 restore）；后台门禁扩为 `vpnDesiredOrOn()` + 每约 15 秒低频恢复。
- **F31-1～4（1.1.15/1.1.16）**：链式看门狗任务框架（本轮的 F34-1 修复了其时间戳 bug）；内存压力减载；注册即播种；切后台保留 500ms 主定时器、`renderGate.pause()` 幂等、`toast()` 吞异常。
- **F30-1～6（1.1.14）**：终端轮询定时器就绪后启动/去重追加/补偿取消固定 client/深拷贝偏好/保存失败回滚/会话失效回退。

> 更早 1.1.3 ～ 1.1.17 的审计与修复见 `E:\1\dist\release-1.1.17\`、`release-1.1.16\` 等归档及各版 WHATS-NEW。本轮未改 native/内核 `.so`、配置/订阅格式与权限。

---

# 三、修复与优化清单

## 汇总表

| 编号 | 版本 | 级别 | 类别 | 文件 · 函数 | 问题 | 修复 | 回归锁定 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| F33-1 | 1.1.18 | P1 | 内存优化 | 新增 `common/KernelModules.ets`；`vpnextension/VpnExtAbility.ets`；`common/TailscaleClient.ets` | 扩展进程在模块顶层静态 import `libentry.so`，一启动就加载 Go 桥接与内核，`:vpn` PSS ≈116 MB（115,593–121,443 kB），更容易被系统 LowMemoryKill | 改用 `loadNativeModule('libentry.so')` 懒加载，`loadKernelModule()` 统一入口；仅在真正启动内核/ Tailscale 客户端时加载并缓存；失败记 `kernel module load failed: …` | `audit-round33.cjs`（9 条）；真机日志 `kernel module loaded lazily (official=false)`；PSS 降至 62–87 MB |
| F33B-1 | 1.1.19 | P0 | 预算满后永久拒绝 | `pages/Index.ets` · `handleVpnLost` / 新 `vpnProbePending` | 10 分钟 5 条预算满后，冷却到期重试又被 `!vpnRestartAllowed()` 拒绝，冷却 60→120→300 升级；`restoreVpnState` 预算满永久拒绝「已暂停自动恢复，请手动开启」；1.1.17 降级真机实测 VPN 静默关闭 8 分钟（14:30:10 → 14:38:11） | 新增 `vpnProbePending`；`handleVpnLost` 冷却到期或回前台标记时 `probeRetry` 放行一次、不扣预算；失败再次掉线仍受连试上限/预算约束进入下一档冷却 | `audit-round33b.cjs` B33B-1/B33B-2；1.1.19 真机风暴 14:48:02 预算 5 条时探测重连成功 |
| F33B-2 | 1.1.19 | P1 | restore 恢复链路 | `pages/Index.ets` · `restoreVpnState` | 预算满时永久拒绝恢复；冷却期间调用会重复探索/刷状态 | 入口消费 `vpnProbePending`；冷却期内更新 `statusText='连接中断，N 秒后自动重试…'` 并返回；冷却到期置 `probeRetry=true`、清冷却与 `vpnRestartCount`；预算拒绝改为进冷却退避（`restore cooldown …ms (step=N), will retry`），删除「已暂停自动恢复，请手动开启」 | `audit-round33b.cjs` B33B-3；1.1.19 真机日志 `restore cooldown` 无永久拒绝 |
| F33B-3 | 1.1.19 | P1 | 前台自动恢复 | `pages/Index.ets` · `tick` 前台分支 / `onPageShowVpnKick` | 前台 tick 在 `vpnOn=false` 时不重试 restore；回前台 `onPageShowVpnKick` 在 `vpnOn=false` 时只清冷却不恢复 | `tick()` 前台每 2 秒（`tickCount === 0`）在 `!vpnOn && !starting && !vpnStarting && !resumePending && isVpnDesired` 时 `restoreVpnState()`；`onPageShowVpnKick` 置 `vpnProbePending=true`，`vpnOn=false && desired` 直接 `restoreVpnState()` | `audit-round33b.cjs` B33B-4 / S33B-1 |
| **F34-1** | **1.1.20** | **P0** | **链式看门狗失效** | `common/WatchdogWork.ets` · `registerWatchdog` / `buildChainWorkInfo`；`watchdog/WatchdogExtension.ets` · `scheduleNext` | `earliestStartTime` 语义是**相对请求时刻的延迟毫秒数**，旧实现传 `Date.now() + intervalMs`（约 1.8e12 ms ≈ 57 年），链式任务注册成功却永不触发；`watchdog.log` 只有 seeded/scheduled，从无 `workId=4102` 的 tick | 所有调用点改为相对延迟（播种 `WATCHDOG_CHAIN_SEED_MS`，自调度 `intervalMs`）；`buildChainWorkInfo` 文档写明语义；注册后 `workScheduler.obtainAllWorks()` 把系统侧 workId 落盘 `watchdog works in system: [4101,4102]` | `audit-round31.cjs` F31-1a/1b（相对延迟期望 + `seedRelative` 反断言）；`audit-round34.cjs` F34-1a/1b；真机确认系统登记 [4101,4102] |
| **F34-2** | **1.1.20** | **P0** | **冷却过长 + UI 进程也被杀** | `pages/Index.ets` · `handleVpnLost` / `restoreVpnState` | 冷却 60s→120s→300s：`:vpn` 风暴中重启十几秒又被回收，很快升到 300s；1.1.19 真机 14:48:22 进入 300s 冷却、14:51:15 UI 进程也被 LowMemoryKill → 无任何进程能恢复 VPN，只能切 App | 两处冷却步进一致缩短为 **15s→30s→60s**（step cap 3）；保留 `probeRetry` 放行一次与稳定 2 分钟/手动启动复位 | `audit-round32.cjs` F32-1b/1c、`audit-round33b.cjs` B33B-2/3（期望同步新常量）、`audit-round34.cjs` F34-2 |
| **F34-3** | **1.1.20** | **P1** | **长时任务不可观测** | `entryability/EntryAbility.ets` · 新 `logKeepAlive`；cancel 监听 / `doStartKeepAlive` / `doRenewKeepAlive` / `doStopKeepAlive` | 长时任务 started/renewed/cancelled/reconcile 只写 hilog（缓冲 1～2 分钟刷掉），UI 进程被杀后无法判断是否曾失去 dataTransfer 保活（低速率/未更新进度取消） | 新增 `logKeepAlive()` 把全生命周期写入 `watchdog.log`（`[ui] continuous task …`），包含 cancel reason/id/user、start/renew/stop 失败详情 | `audit-round34.cjs` F34-3；真机 1.1.20 观测 `started (dataTransfer) id=551`、`renewed in place (id=551)` |
| **F34-4** | **1.1.20** | **P0** | **长时任务被系统 10 分钟撤销** | `entryability/EntryAbility.ets` · `refreshDataTransferProgress` / `refreshLiveViewNotification` / `registerCancelListener` | `dataTransfer` 长时任务超过 10 分钟未刷新通知被系统以 `detailedCancelReason=12` 撤销，但回调 `reason=USER_CANCEL(1)` 被旧代码误判为用户撤销，停掉续期定时器 → UI 进程冻结（只能切 App 恢复）；本机 API 26.0.0 无 `updateDataTransferProgress` | 每 5 分钟续期时：有原生 `updateDataTransferProgress` 则调用，否则 `notificationManager.publish` 实况窗 `downloadTemplate`（同一 `notificationId`、`typeCode=8`、`SlotType.LIVE_VIEW`、progress 1..99）；cancel 按 `detailedReason` 区分 12 系统撤销/3 用户移除；`notificationId` 保存/复用/复位 | `audit-round34b.cjs` 4 条；真机 16:15:03 `live view refreshed (notificationId=485, progress=1)` |

## 改动统计（相对 1.1.17 提交 `685d636`）

```
harmony/Demo/AppScope/app.json5                              4 +/ 4 -     （版本号 1.1.17 → 1.1.20）
harmony/Demo/build-profile.json5                             4 +/ 4 -     （版本号；签名构建后已还原仓库态）
harmony/Demo/entry/src/main/ets/common/KernelModules.ets    新增          （F33-1 懒加载封装）
harmony/Demo/entry/src/main/ets/common/TailscaleClient.ets   8 +/ 8 -     （F33-1 改走懒加载）
harmony/Demo/entry/src/main/ets/common/WatchdogWork.ets      27 +/ …      （F34-1 相对延迟 + obtainAllWorks 留痕）
harmony/Demo/entry/src/main/ets/entryability/EntryAbility.ets 21 +       （F34-3 长时任务生命周期落盘）
harmony/Demo/entry/src/main/ets/pages/Index.ets              80 +/ 20 -   （F33B 探测重连/restore/前台 tick + F34-2 冷却缩短）
harmony/Demo/entry/src/main/ets/vpnextension/VpnExtAbility.ets 136 +/ …  （F33-1 懒加载改造）
harmony/Demo/entry/src/main/ets/watchdog/WatchdogExtension.ets 3 +/ 2 -   （F34-1 scheduleNext 相对延迟）
tools/audit-round17.cjs                                      2 +          （测试桩补 logKeepAlive）
tools/audit-round26~30.cjs                                   各 7 +/ 7 -  （版本断言适配 1.1.20）
tools/audit-round31.cjs                                      版本 + 链式相对延迟断言
tools/audit-round32.cjs                                      版本 + 冷却 15/30/60s 断言
tools/test-tailscale-review.cjs                              require 桩改 libentry.so
tools/audit-round33.cjs                                      新增          （1.1.18 懒加载 9 条）
tools/audit-round33b.cjs                                     新增          （1.1.19 探测恢复 6 条）
tools/audit-round34.cjs                                      新增          （1.1.20 三修复 5 条）
tools/audit-round34b.cjs                                     新增          （1.1.20 F34-4 4 条）
```

> 本地 `harmony/Demo/build-profile.signed.bak.json5` 同步版本号（不入 git）；native `.so`、配置/订阅格式、权限未改。1.1.17 的 F32-1～F32-3、1.1.16 的 F31-1～F31-4、1.1.14 的 F30-1～F30-6 修复完整保留在基线中，详见 `E:\1\dist\release-1.1.17\`、`release-1.1.16\` 等归档。

---

## F33-1 内核 NAPI 模块懒加载（1.1.18）

### 背景

旧版 `VpnExtAbility.ets` / `TailscaleClient.ets` 在模块顶层直接 `import libentry from 'libentry.so'`。`:vpn` 扩展进程一创建就加载 `libentry.so`（73.7 MB，Go 桥接 + 内核编译产物），即使 VPN 尚未真正启动也要承担完整内存：真机 `hidumper --mem <vpn-pid>` 记录 1.1.17 基线 PSS 115,593–121,443 kB、`.so` PSS 72,858–75,837 kB，后台多开时是最先被 LowMemoryKill 的进程之一。

### 修改

- 新增 `common/KernelModules.ets`：导出 `loadKernelModule()`，内部 `loadNativeModule('libentry.so')` 并按需缓存；加载失败记录 `kernel module load failed: …`。
- `VpnExtAbility.ets` 的启动/探测/内核控制路径先调用 `loadKernelModule()`，成功后才执行 `sbStart` 等；日志 `kernel module loaded lazily (official=false|true)`。
- `TailscaleClient.ets` 同样去掉顶层静态 import，改用懒加载。
- 未改 native 代码与 `.so` 本体。

| 指标 | 1.1.17 | 1.1.18 / 1.1.20 |
| --- | --- | --- |
| `:vpn` PSS（初始） | ~115,593–121,443 kB | 61,784 kB |
| `:vpn` PSS（稳定） | ~116 MB | 86,866 kB（1.1.18 实测）；1.1.20 约 60.8 MB 新会话 |
| `.so` PSS | 72,858–75,837 kB | 46,923 kB |

---

## F33B-1～3 预算满时冷却到期/回前台的探测重连（1.1.19）

### 修改前（1.1.17 及更早）

- `handleVpnLost()` 在冷却到期后再次进入，若 `vpnRestartAllowed()` 因 10 分钟 5 条预算已满返回 false → 再次进入冷却分支并把 `vpnCooldownStep` 加一：60s → 120s → 300s，永远没有真正重试；直到预算窗口过期才恢复。
- `restoreVpnState()` 在预算满时直接 `statusText='已暂停自动恢复，请手动开启'` 并 `return`，不设冷却也不再自动恢复。
- 前台 `tick()` 只在 `vpnOn=true` 时 `syncVpnState()`；`vpnOn=false` 且 desired 时只能等 `onPageShowVpnKick`（而旧 kick 只在冷却中清冷却，不直接 restore）。

真机证据（1.1.17 降级复现 H5）：`restart-budget-ui.json` 已满 5 条，14:48 之前首次丢失立即进入 `ui restart cooldown 60000ms (step=1)`；60s 后变 `120000ms (step=2)`、再变 `300000ms (step=3)`，没有发起一次重连；VPN 从 14:30:10 静默关闭至 14:38:11 才因预算窗口过期恢复（约 8 分钟）。

### 修改后（1.1.19，1.1.20 保留并配合短冷却）

```ts
// 字段
private vpnProbePending: boolean = false;

// handleVpnLost()
const cooldownExpired: boolean = this.vpnCooldownUntil > 0;
if (cooldownExpired) { this.vpnCooldownUntil = 0; this.vpnRestartCount = 0; }
const probeRetry: boolean = cooldownExpired || this.vpnProbePending;
this.vpnProbePending = false;
if (!probeRetry && (this.vpnRestartCount >= 3 || !this.vpnRestartAllowed())) { ...冷却分支... }

// restoreVpnState() 入口
let probeRetry: boolean = this.vpnProbePending;
this.vpnProbePending = false;
if (vpnCooldownUntil > 0 && now < vpnCooldownUntil) { statusText='连接中断，N 秒后自动重试…'; return; }
if (vpnCooldownUntil > 0) { probeRetry = true; vpnCooldownUntil = 0; vpnRestartCount = 0; }
if (!probeRetry && !this.vpnRestartAllowed()) { 冷却退避（不再永久拒绝）; return; }

// tick() 前台分支（每 2s 一次）
if (!this.vpnOn && !this.starting && !this.vpnStarting && !this.resumePending &&
  this.tickCount === 0 && isVpnDesired(this.filesRoot())) {
  this.restoreVpnState();
}

// onPageShowVpnKick()
this.vpnProbePending = true;
if (!this.vpnOn && !this.running && !this.starting && !this.resumePending && isVpnDesired(this.filesRoot())) {
  this.restoreVpnState();
}
```

1.1.19 真机验证（H6）：14:41:49 拼多多（count=1）、14:42:13 QQ（count=2）、14:42:33 知乎（count=3）各被杀并自动拉起；14:42:59 相机后进入 `ui restart cooldown 60000ms (step=1)`；60s 到期 14:43:59.377 `vpn lost: restart extension (count=1, lostCount=118)` → accepted 14:43:59.952，预算仍 3 条。风暴 S1：预算满 5 条时 14:46:02 进入 120s 冷却，14:48:02.335 到期探测重连成功（`count=1, lostCount=235` → accepted 14:48:02.937，预算仍 5 条）——直接证明 1.1.19 修复在真机生效。

---

## F34-1 链式看门狗 `earliestStartTime` 相对延迟修复（1.1.20 · P0 核心）

### 根因

`@ohos.resourceschedule.workScheduler.d.ts` 对 `WorkInfo.earliestStartTime` 的定义：

> Interval between the initial execution time and the request time for a task, in milliseconds.

即**相对请求时刻的延迟毫秒数**。旧实现：

```ts
// WatchdogWork.registerWatchdog（旧）
workScheduler.startWork(buildChainWorkInfo(dir, bundleName, Date.now() + WATCHDOG_CHAIN_SEED_MS));
// WatchdogExtension.scheduleNext（旧）
workScheduler.startWork(buildChainWorkInfo(dir, bundle, Date.now() + intervalMs));
```

传入绝对 Unix 时间戳 ≈ 1.798e12 ms，系统把它当成「约 57 年后首次执行」。真机日志证据（1.1.17/1.1.18/1.1.19 全程）：

- 每次都打印 `watchdog chain seeded, next=600000ms`；
- 全程只出现过一次循环任务 tick：`watchdog tick (workId=4101)`（12:29:00.303Z，注册后约 40 分钟）；其后紧随 `watchdog chain scheduled, category=alive next=600000ms`（12:29:00.311Z）；
- `grep 'workId=4102' watchdog.log` 从未命中；从 14:14 起再没有任何 `watchdog tick` —— 意味着 UI 进程被杀后没有任何系统级兜底。

### 修改

```ts
// WatchdogWork.ts
export function buildChainWorkInfo(dir: string, bundleName: string, earliestStartTime: number): workScheduler.WorkInfo {
  return { ... isRepeat: false, earliestStartTime: earliestStartTime, parameters: { filesDir: dir } };
}
// registerWatchdog：只传相对延迟
workScheduler.startWork(buildChainWorkInfo(dir, bundleName, WATCHDOG_CHAIN_SEED_MS));
watchdogLog(dir, 'watchdog chain seeded, next=' + WATCHDOG_CHAIN_SEED_MS + 'ms');
// 注册后查询系统侧任务并留痕
workScheduler.obtainAllWorks().then((works) => {
  watchdogLog(dir, 'watchdog works in system: [' + ids.join(',') + ']');
}).catch((e) => watchdogLog(dir, 'watchdog obtainAllWorks failed: ' + JSON.stringify(e)));

// WatchdogExtension.scheduleNext
workScheduler.startWork(buildChainWorkInfo(dir, bundle, intervalMs));
watchdogLog(dir, 'watchdog chain scheduled, category=' + category + ' next=' + intervalMs + 'ms');
```

真机 1.1.20 首次启动即输出 `watchdog works in system: [4101,4102]`，说明循环任务与链式一次性任务均已登记；链式 tick 实测结果见《四》7.3。

---

## F34-2 冷却退避缩短为 15s→30s→60s（1.1.20 · P0）

### 根因与现场

1.1.19 风暴测试（`E:\1\tmp\r33b-storm.ps1`，反复 force-stop 重型应用并冷启动）：

- 14:45:24 预算达到 5 条 `[1798036909537,1798036933270,1798036953462,1798037103022,1798037124191]`；
- 14:46:02.516 进入 `ui restart cooldown 120000ms (step=2)`；
- 14:48:02.335 到期探测重连 → accepted 14:48:02.937；
- 14:48:17 `:vpn` 再次被系统回收（`vpn-state.json` 最后心跳 ts 14:48:17.213）；
- 14:48:22.026 进入 `ui restart cooldown 300000ms (step=3)`；
- 14:51:15.469 最后一条 `[ui] bg watch alive, vpnOn=true selfHeals=0`，之后 UI 进程也被 LowMemoryKill（22:57 `ps -ef | grep singuedene` 无输出）；`vpn-desired.json` 仍 `{"on":true,…}`、`restart-budget-ui.json` 仍 5 条。此时距 300s 冷却到期（14:53:22）还有约 2 分钟，但进程已全灭，且链式看门狗因 F34-1 从不触发 → VPN 永久停摆直到用户切回 App。

### 修改

```ts
// handleVpnLost 与 restoreVpnState 两处一致
this.vpnCooldownStep = this.vpnCooldownStep < 3 ? this.vpnCooldownStep + 1 : 3;
const cooldownMs: number = this.vpnCooldownStep === 1 ? 15000 : (this.vpnCooldownStep === 2 ? 30000 : 60000);
this.vpnCooldownUntil = now + cooldownMs;
```

- step 1→2→3 对应 15s / 30s / 60s，之后维持 60s；
- 每次冷却到期仍按 1.1.19 的 `probeRetry` 放行一次重连（不扣预算）；失败再次掉线进入下一档冷却，不会无限每 5 秒重拉；
- 稳定 RUNNING 满 2 分钟、用户手动启动仍会把 `vpnCooldownStep / vpnCooldownUntil / vpnRestartCount` 清零。

---

## F34-3 长时任务生命周期落盘 `watchdog.log`（1.1.20 · P1）

- `EntryAbility.ets` 新增 `private logKeepAlive(text: string): void`：`watchdogLog(this.context.filesDir, '[ui] ' + text)`（try/catch 吞异常，日志失败不影响保活）。
- 埋点位置：
  - `registerCancelListener()` 取消回调：`continuous task cancelled reason=R id=N user=bool`；
  - `doStartKeepAlive()`：成功 `continuous task started (dataTransfer) id=N`；失败 `continuous task start failed: …`；对账发现已有任务 `continuous task reconcile: existing id=N count=M`、对账失败 `continuous task reconcile failed: …`；
  - `doRenewKeepAlive()`：成功 `continuous task renewed in place (id=N)`；失败 `continuous task renew failed, fallback to restart: …`；
  - `doStopKeepAlive()`：成功 `continuous task stopped id=N`；失败 `continuous task stop failed: …`。
- 真机 1.1.20 观测：`15:08:21.116Z [ui] continuous task started (dataTransfer) id=551`，之后每 5 分钟 `continuous task renewed in place (id=551)`（完整时间线见《四》7.3）。

---

## F34-4 长时任务 10 分钟未更新通知被系统撤销修复（1.1.20 · P0 · 最终实证）

- **问题**：真机 `hilog` 实证 `CancelNotificationByBgTask: more than 10 min not update notification, notification remove`、`detailedCancelReason: 12`；`watchdog.log` 在长时任务启动约 10m03s 出现 `continuous task cancelled reason=1 id=551/553 user=true`，随后 UI 进程冻结、后台 `bg watch alive` 停止，直到切回 App 才重新启动长时任务。旧代码把 `reason=1` 一律当用户撤销，停掉续期定时器且不重建；`updateBackgroundRunning` 每 5 分钟续期不刷新通知时间戳。
- **修复**：`EntryAbility` 每 5 分钟续期时 `refreshDataTransferProgress()`：API 26.0.1+ 用 `backgroundTaskManager.updateDataTransferProgress`；本机 7.0.0.111（API 26.0.0）该函数 `undefined`，回退 `notificationManager.publish` 实况窗 `downloadTemplate`（同一 `notificationId`、`typeCode=8`、`SlotType.LIVE_VIEW`、progress 1..99 递增）。cancel 回调读取 `detailedReason`：`12`（系统未更新撤销）自动重启，`3`（用户移除通知）才停用；`notificationId` 从 start/getAllContinuousTasks 保存，stop/cancel 复位。
- **验证**：新增 `audit-round34b.cjs` 4 条（F34-4a/b/c/d）通过；最终 43 套 Node 回归全部通过；最终包真机 16:10:03 启动 `id=556 notificationId=485`，16:15:03 续期并输出 `continuous task live view refreshed (notificationId=485, progress=1)`。未等待到 16:20:03 的 10 分钟边界（用户要求提前交付），边界后存活待下次后台长跑复核。
- **最终产物**：`E:\1\dist\HarmonyOS-sing-box-1.1.20-signed.hap`（153,628,744 B，SHA-256 `5F2307290939A6F3D88151A522773CEFB143E7FBA6D766C8B3ECB6E2363D6834`）、unsigned 152,405,099 B，SHA-256 `BA0A9A94507ED6C16E3CD9B28AA3375FED19701253B3EB68BAFC7A9B80E28786`。

---

## 版本号与发布元数据

- 三处同步：`AppScope/app.json5`、`build-profile.json5`、本地 `build-profile.signed.bak.json5`：`1.1.20` / `1000030`。
- 新增审计：`tools/audit-round33.cjs`（9 条：懒加载静态 + 行为）、`tools/audit-round33b.cjs`（6 条：探测重连/restore/前台 tick）、`tools/audit-round34.cjs`（5 条：版本、相对延迟、obtainAllWorks、冷却缩短、长时任务落盘）、`tools/audit-round34b.cjs`（4 条：F34-4 双路径刷新、detailedReason、刷新周期、notificationId 全链路）。
- 历史审计适配：`audit-round26`～`30` 版本断言改为 `1.1.20 / 1000030`；`audit-round31` 改相对延迟期望；`audit-round32` / `audit-round33b` 冷却期望改为 15/30/60s；`audit-round17` 桩补 `logKeepAlive`；`test-tailscale-review.cjs` 桩改 `require('libentry.so')`。
- 内核 / native 库未改：signed HAP 中 `libentry.so`（73,744,104 B）、`libkernel_official.so`（70,245,160 B）、`libc++_shared.so`（1,262,504 B）与 1.1.17 一致；仅 `ets/modules.abc` 因 ArkTS 改动变化（1.1.20 最终包 SHA-256 `410EB07E…083B62`，985,660 B）。

---

# 四、构建与验证记录

## 1. 环境与真机

| 项 | 值 |
| --- | --- |
| 主机 | Windows（本地 PC，完全访问模式），工作区 `E:\1` |
| DevEco Studio | `E:\Program Files\Huawei\DevEco Studio`（SDK 26.0.1.130） |
| HarmonyOS SDK | `DEVECO_SDK_HOME=$DevEco\sdk`；`JAVA_HOME=$DevEco\jbr` |
| node / hvigor | DevEco 自带 `tools\node\node.exe`、`tools\hvigor\bin\hvigorw.js` |
| 真机 | **HUAWEI nova 16 SE（CAS-AL50）**，HarmonyOS `7.0.0.111(SP10C10)`，OpenHarmony `7.0.0.111`，API 26，1080×2340 深色模式，MemTotal 7,797,500 kB；`hdc` 位于 `DevEco\sdk\default\openharmony\toolchains\hdc.exe`；bundle `com.singuedene.singbox` |
| 中间版本（本轮累计） | 1.1.18 / 1000028（第 33 轮懒加载）；1.1.19 / 1000029（第 33 轮补充：探测重连） |
| 本轮最终安装包 | `HarmonyOS-sing-box-1.1.20-signed.hap`（`hdc install -r` 成功，已真机复验） |
| 内核源码对照 | `E:\1\src\sing-box-1.15.0-beta.4`、`E:\1\src\sing-box-1.15.0-beta.2-reF1nd`（本轮未改 native/内核） |

## 2. 版本与源改动

- `harmony/Demo/AppScope/app.json5`：`versionCode: 1000030`、`versionName: "1.1.20"`、`bundleName: "com.singuedene.singbox"`。
- `harmony/Demo/build-profile.json5`：`1000030` / `'1.1.20'`，仓库态 `signingConfigs: []`（签名构建后已从备份还原并核对）。
- 本地 `harmony/Demo/build-profile.signed.bak.json5`：同步为 `1000030` / `'1.1.20'`。
- 源码改动（相对 1.1.17 提交 `685d636`，`git diff --stat` 汇总：17 files changed, 300 insertions(+), 132 deletions(-)，另新增 4 个文件）：
  - `common/KernelModules.ets`（新增）：1.1.18 懒加载封装；
  - `vpnextension/VpnExtAbility.ets`（+136 行级别改动，含删改）：1.1.18 改走 `loadKernelModule()`；
  - `common/TailscaleClient.ets`（8 行）：1.1.18 懒加载；
  - `pages/Index.ets`（+80 / -20）：1.1.19 `vpnProbePending` / `probeRetry` / restore 冷却退避 / 前台 tick 2s restore / `onPageShowVpnKick`；1.1.20 冷却步进改为 15s/30s/60s；
  - `common/WatchdogWork.ets`（27 行）：1.1.20 `earliestStartTime` 相对延迟 + `obtainAllWorks()` 留痕；
  - `watchdog/WatchdogExtension.ets`（3 行）：1.1.20 `scheduleNext` 相对延迟；
  - `entryability/EntryAbility.ets`（+21）：1.1.20 `logKeepAlive()` 长时任务生命周期落盘；
  - `tools/audit-round33.cjs`、`audit-round33b.cjs`、`audit-round34.cjs`（新增）；`audit-round17/26～32.cjs`、`test-tailscale-review.cjs` 适配。
- 其余 `.ets`、native `.so`、配置/订阅格式、权限未改；三处版本号同步。

## 3. 构建命令与结果

在 `E:\1\github\harmony\Demo` 下：

```powershell
$DevEco = 'E:\Program Files\Huawei\DevEco Studio'
$env:DEVECO_SDK_HOME = "$DevEco\sdk"; $env:JAVA_HOME = "$DevEco\jbr"
$env:PATH = "$DevEco\jbr\bin;$DevEco\tools\node;$env:PATH"
$node = "$DevEco\tools\node\node.exe"; $hvigor = "$DevEco\tools\hvigor\bin\hvigorw.js"
& $node $hvigor --mode module -p product=default -p buildMode=release --no-daemon assembleHap
```

| 包 | 过程 | 结果 |
| --- | --- | --- |
| 未签名 release（1.1.20） | 仓库态（`signingConfigs: []`）构建；日志 `E:\1\tmp\build-r34-unsigned.log` | `BUILD SUCCESSFUL in 24 s 973 ms` |
| 已签名 release（1.1.20） | 备份仓库 `build-profile.json5` 到 `E:\1\tmp\profile-1.1.20-repo.json5` → 临时拷入 `build-profile.signed.bak.json5` → 构建 → `finally` 从备份还原并确认 `signingConfigs: []`；日志 `E:\1\tmp\build-r34-signed.log` | `BUILD SUCCESSFUL in 26 s 607 ms` |

> 1.1.18 / 1.1.19 的构建日志为 `E:\1\tmp\build-r33-unsigned.log`、`build-r33-signed.log`、`build-r33b-unsigned.log`、`build-r33b-signed.log`（1.1.18 unsigned/signed 152,398,735 / 153,626,916 B；1.1.19 unsigned/signed 152,399,767 / 153,625,885 B）。

## 4. 交付产物与哈希（最终 1.1.20）

```text
HAP     E:\1\dist\HarmonyOS-sing-box-1.1.20-unsigned.hap
SIZE    152,405,099 bytes
SHA-256 BA0A9A94507ED6C16E3CD9B28AA3375FED19701253B3EB68BAFC7A9B80E28786

HAP     E:\1\dist\HarmonyOS-sing-box-1.1.20-signed.hap
SIZE    153,628,744 bytes
SHA-256 5F2307290939A6F3D88151A522773CEFB143E7FBA6D766C8B3ECB6E2363D6834
```

- 伴随文件 `HarmonyOS-sing-box-1.1.20-unsigned.hap.sha256`、`HarmonyOS-sing-box-1.1.20-signed.hap.sha256` 已生成，格式 `<大写HEX>  <文件名>`（ASCII，两空格分隔，无 `*`）；与 `Get-FileHash` 结果一致。
- 解包 signed HAP 得到的 `ets/modules.abc` 与本地 `entry\build\default\intermediates\loader_out\default\ets\modules.abc` SHA-256 一致（`410EB07E44403556394D3E25579518121D9B0CA0B3773F9B970DA9859F083B62`）。
- 中间版本 HAP 保留在 `E:\1\dist\`：1.1.18 signed `88293FA5F73DF0714D9AE33BBCF6E417AC48DAB478A92CCEA5351D71D87AA9A1`；1.1.19 signed `68837DE0C34EA38D992B724252EA40F96C1F309AE010729DF5505890F757BB46`；1.1.17 signed `6AB33251B09E4CAC3C075D7C8BB87120909F65C0D305B73B0DAFFC0794515C3C`。

## 5. 包体复核（解包 signed 1.1.20）

解包目录：`E:\1\tmp\unpack-1.1.20-signed\`。

| 核对项 | 值 |
| --- | --- |
| `module.json` bundleName | `com.singuedene.singbox` |
| `versionName` / `versionCode` | `1.1.20` / `1000030` |
| `debug` | `false` |
| `minAPIVersion` / `targetAPIVersion` | `260000026` / `260000026` |
| `ets/modules.abc` | 985,660 B，`410EB07E44403556394D3E25579518121D9B0CA0B3773F9B970DA9859F083B62`，与本地编译产物一致 |
| `libs/arm64-v8a/libentry.so` | 73,744,104 B，`BDB1401A458BFB7099463912E253C7CDBDAF54013342A1B4483AC709D8C84EBF`（与 1.1.17 一致） |
| `libs/arm64-v8a/libkernel_official.so` | 70,245,160 B，`A2B1001273A0B1FA15B645360756FE5FE8480608EC2F903D07608AC2D0F4E353`（与 1.1.17 一致） |
| `libs/arm64-v8a/libc++_shared.so` | 1,262,504 B，`F9E10EB9B8B560BD82D72A46882A2810AE2BD9D884E39D6DB248F343D23649F6`（与 1.1.17 一致） |

## 6. 发布自检与验签

| 检查 | 命令 / 输出 | 结果 |
| --- | --- | --- |
| 未签名包自检 | `verify-release.ps1 -Hap …1.1.20-unsigned.hap -ExpectKernel dual -AllowUnsigned` | **PASS（0 项警告）**：必需条目齐全、双内核 `1.15.0-beta.2-reF1nd + 1.15.0-beta.4 + 官方(1.15.0-beta.4)`、无探针/备份/sourcemap、`debug=false`、config 已净化、敏感串 0 命中、仅回环明文、未签名（允许） |
| 已签名包自检 | `verify-release.ps1 -Hap …1.1.20-signed.hap -ExpectKernel dual` | **PASS（0 项警告）**：同上且 `已签名` |
| 手工验签 | `hap-sign-tool.jar verify-app -inFile …1.1.20-signed.hap -outCertChain E:\1\tmp\1.1.20-certchain.cer -outProfile E:\1\tmp\1.1.20-profile.p7b` | `Digest verify result: true`、`verify: Verify success`、`verify-app success` |
| Node 回归 | 43 套（最终 `E:\1\tmp\regress-r34b.log`） | 43/43 exit=0；`round34 audit: 5 passed, 0 failed`、`round34b audit: 4 passed, 0 failed`、`round33: 9 passed, 0 failed`、`round33b audit: 6 passed, 0 failed` |
| ArkTS lint | 4 个改动文件（`E:\1\tmp\linter-r34.log`，缓存 `E:\1\tmp\linter-cache-r34`） | 全部 `Lint Check: OK`（仅既有 WARN） |

## 7. 真机安装与复验

真机：HUAWEI nova 16 SE（CAS-AL50），HarmonyOS 7.0.0.111 / API 26。包名 `com.singuedene.singbox`。

### 7.1 1.1.18（第 33 轮）：内核懒加载与阈值试验

- **安装与启动**：1.1.18 signed `hdc install -r` 成功 → `aa start`；日志 `kernel module loaded lazily (official=false)`、`sbStart => ok`、`kernel state: running`。
- **内存对比**（`hidumper --mem <vpn-pid>`）：
  - 1.1.17 基线：`:vpn` PSS 115,593–121,443 kB，`.so` PSS 72,858–75,837 kB；
  - 1.1.18：`:vpn` PSS 61,784 kB（初始）/ 86,866 kB（稳定后），`.so` PSS 46,923 kB。
- **阈值试验（轻量）**：后台 15 个轻量应用，VPN 全程在线，最多 1 次 `:vpn` 瞬时重启（秒级自动恢复），不进冷却、不关闭 VPN。
- **阈值试验（重型，顺序冷启动）**：
  - 1.1.17 H1：第 3 / 8 / 13 个各被系统回收一次并自动拉起，第 19～20 个进入 60s 冷却；
  - 1.1.18 H2：因安装后冷却计数残留 `count=1`，第 10 个提前进入冷却（14:17:53.083 冷却到期 → 14:17:53.609 accepted，pid 17365）；H3：第 3（拼多多）、6（QQ）、10（知乎）各被回收并自动拉起，第 14（相机）14:22:07 进入 `ui restart cooldown 60000ms (step=1)`，14:23:07.143 到期自动恢复 → accepted 14:23:07.688，pid 27125；H4 同样第 14 个进冷却；H2/H3/H4 冷却到期后稳定 2 分钟 `restart-budget-ui.json` 自动清空为 `[]`。
  - 被杀节奏：约每 3～6 个重型应用一次 LowMemoryKill `:vpn`；进入冷却时 MemAvailable 约 1.2～1.6 GB（说明不单由可用内存绝对值决定）。

### 7.2 1.1.19（第 33 轮补充）：预算满探测重连、restore 冷却、风暴暴露 UI 进程被杀

- **1.1.17 降级复现（H5）**：`hdc install -r` 拒绝降级（`install version downgrade` code 9568263），改用 `hdc file send` + `bm install -p /data/local/tmp/singbox-1.1.17.hap -r -d` 成功（降级前备份 `files` 目录 94 个文件 2.8 MB 到 `E:\1\tmp\r33-appdata-1.18-backup`）。H5 时 `restart-budget-ui.json` 已满 5 条：首次丢失立即 `ui restart cooldown 60000ms (step=1)`；60s 后变 `120000ms (step=2)`（未重连）；再变 `300000ms (step=3)`；直到 14:38:11.365 才 `vpn lost: restart extension (count=1, lostCount=595)` → accepted 14:38:11.941 —— VPN 从 14:30:10 静默关闭约 8 分钟。
- **1.1.19 修复与 H6（干净基线）**：预算 `[]` 起测；第 3 拼多多（14:41:49.552 count=1 → accepted 14:41:50.246 pid 49528）、6 QQ（14:42:13.379 count=2 → accepted 14:42:14.093 pid 50659）、10 知乎（`memory pressure level=5` → 14:42:33.477 count=3 → accepted 14:42:34.243 pid 51793）各被回收一次并拉起；第 14 相机 14:42:59.441 进入 `ui restart cooldown 60000ms (step=1)`；60s 到期 14:43:59.377 `vpn lost: restart extension (count=1, lostCount=118)` → accepted 14:43:59.952（pid 54421，running since 14:44:03.027，预算仍 3 条 `[1798036909537,1798036933270,1798036953462]`）。
- **风暴测试 S1**（`E:\1\tmp\r33b-storm.ps1`，`-Trial S1 -DurationSec 420 -GapMs 4500`，反复 force-stop 重型应用再冷启动）：
  - 14:45:03.438 快手（count=2 → accepted 14:45:05.206，预算加 1798037103022）、14:45:24.291 美团（count=3 → accepted 14:45:25.134，预算加 1798037124191）→ 预算 5 条满；
  - 14:45:53 `memory pressure level=6` → trim；14:46:02.516 `ui restart cooldown 120000ms (step=2)`；
  - **14:48:02.335 到期探测重连** `vpn lost: restart extension (count=1, lostCount=235)` → accepted 14:48:02.937，预算仍 5 条 → 证明预算满时 `probeRetry` 放行在真机生效；
  - 14:48:17 `:vpn` 再次被回收（`vpn-state.json` 最后心跳 ts 1798037297213 = 14:48:17.213）；14:48:22.026 进入 `ui restart cooldown 300000ms (step=3)`；
  - `watchdog.log` 最后一条 14:51:15.469 `[ui] bg watch alive, vpnOn=true selfHeals=0`；之后 UI 进程也被系统 LowMemoryKill（22:57:15 设备上查无任何 `singuedene` 进程；`vpn-desired.json` 仍 `{"on":true,"ts":1798037282937}`、`restart-budget-ui.json` 仍 5 条、`vpn-state.json` 停在 14:48:17.213）；
  - 说明：脚本首次调用超时后疑似重跑，`r33b-S1.log` 有两次 `=== storm S1 start`（22:44:48 与 22:49:55），CSV 被第二次重写为 77 行；最终结论以本次日志/进程/状态文件为准。

### 7.3 1.1.20（第 34 轮）最终包真机复验

**（1）安装与首次启动（本地 23:07:38 前后）**

`hdc install -r E:\1\dist\HarmonyOS-sing-box-1.1.20-signed.hap` → `install bundle successfully.` → `aa start -b com.singuedene.singbox -a EntryAbility`：

```text
[2026-12-23T15:07:41.515Z] watchdog registered, cycle=7200000ms
[2026-12-23T15:07:41.527Z] watchdog chain seeded, next=600000ms
[2026-12-23T15:07:41.578Z] watchdog works in system: [4101,4102]           ← F34-1：系统侧两个看门狗任务均登记
[2026-12-23T15:07:41.906Z] [ui] page show: vpn desired but off, restore vpn ← 旧 desired=true 残留，回前台自动恢复
[2026-12-23T15:07:42.964Z] [ui] vpn extension start accepted (auto=true)
[2026-12-23T15:07:42.975Z] watchdog registered, cycle=7200000ms
[2026-12-23T15:07:42.985Z] watchdog chain seeded, next=600000ms
[2026-12-23T15:07:42.986Z] watchdog works in system: [4101,4102]
```

23:08:09 检查：`ps` 有 `com.singuedene.singbox` pid 54833 与 `com.singuedene.singbox:vpn` pid 55062；`restart-budget-ui.json` 为 `[1798038461906]`（本次恢复扣 1 条，旧 5 条已过 10 分钟窗口）；`vpn-desired.json` 为 `{"on":true,"ts":1798038462964}`。

**（2）F34-3 长时任务生命周期落盘（切后台空闲）**

23:08:21 `aa start -b com.huawei.hmos.filemanager -a MainAbility` 切到后台：

```text
[2026-12-23T15:08:21.041Z] [ui] page hidden: bg watchdog armed (timerAlive=true, vpnOn=true)
[2026-12-23T15:08:21.116Z] [ui] continuous task started (dataTransfer) id=551
[2026-12-23T15:08:21.239Z] [ui] memory pressure level=3
[2026-12-23T15:08:50.799Z] [ui] bg watch alive, vpnOn=true selfHeals=0    （之后每 30 秒一条，持续至 15:13:22.880Z 及以后）
[2026-12-23T15:13:21.049Z] [ui] continuous task renewed in place (id=551)  ← 5 分钟原地续期，落盘生效
```

期间 `ps` 两进程持续存活；`vpn-state.json` `phase=running`，心跳 ts 持续刷新。

**（3）F34-1 链式 watchdog 实际触发（10 分钟窗口）**

**实测结果（如实记录）**：

- 15:15:00.297Z 出现 `watchdog tick (workId=4101)`（循环任务第一次在本版本实际执行）→ `alive: phase=running age=607ms, skip` → `watchdog chain scheduled, category=alive next=600000ms`；证明 F34-1 修复后的相对延迟调度可执行并成功续排下一次链式任务。
- `workId=4102` 单次 tick 在 15:07:41 播种（应 15:17:42）→ 15:15:00 被 4101 tick 重排（应 15:25:00）→ 旧版 15:18:24 长时任务被系统撤销、UI 冻结（见（4））→ 15:40:14 重装重新播种（应 15:50:14）→ 15:50:32 再次被系统撤销的多个 10 分钟窗口内均未出现。期间尝试熄屏空闲、解冻前后台切换，仍未观测到 4102 tick；判断系统 WorkScheduler 在充电/前台/冻结状态之外还会批处理延后一次性任务，无法宣称端到端触发，仅以 4101 tick + `scheduleNext` 日志作为相对延迟修复证据。

**（4）F34-4 长时任务 10 分钟撤销根因与最终修复（真机）**

- **现象**：15:18:24 与 15:50:32 两次在 `continuous task started` 后约 10m03s 出现 `[ui] continuous task cancelled reason=1 id=551/553 user=true`，随后 `bg watch alive` 立即停止（UI 进程冻结）；`hilog` 系统服务日志为 `CancelNotificationByBgTask: stop continuous task by user ...` / `CancelNotificationByBgTask: more than 10 min not update notification, notification remove.` / `SetReason detailedCancelReason: 12` → 实际是系统撤销，却上报 `reason=1(USER_CANCEL)`，旧代码误判为用户撤销并停止续期。
- **修复迭代 1**：仅调用 `updateDataTransferProgress` → 真机 15:59:24.405Z 日志 `continuous task progress refresh failed: {}`；补错误码后 16:06:29.757Z 日志 `continuous task progress refresh failed: code=undefined msg=updateDataTransferProgress is not callable, updateDataTransferProgress is undefined`（本机 API 26.0.0 运行时无该 API 26.0.1 函数）。
- **最终修复**：运行时特性检测；无原生接口时按官方示例 `notificationManager.publish` 发实况窗 `downloadTemplate` 进度通知（同一 `notificationId`、`typeCode=8`、`SlotType.LIVE_VIEW`、`progressValue` 1..99 递增）；cancel 按 `detailedReason` 区分系统撤销(12)/用户移除(3)。
- **最终包真机日志**（16:10 安装重启后切后台熄屏）：
  - `16:10:03.609Z [ui] continuous task started (dataTransfer) id=556 notificationId=485`
  - `16:15:03.567Z [ui] continuous task renewed in place (id=556)`
  - `16:15:03.611Z [ui] continuous task live view refreshed (notificationId=485, progress=1)` ← 5 分钟续期点实况窗通知刷新成功
  - 按用户要求未继续等到 `16:20:03` 的 10 分钟边界；边界后是否仍被系统撤销未实测（旧版无刷新在 10m03s 被撤销已实证）。**结论：5 分钟刷新链路已在真机打通；还需一次至少 10 分钟的后台复验确认系统认定刷新有效。**

### 7.4 真机未直接命中的分支（如实说明）

- **1.1.20 冷却 15/30/60s 的真实连续 LowMemoryKill**：本轮复验保持后台空闲，未触发系统回收，因此真机未出现新的 `ui restart cooldown 15000/30000/60000ms` 日志；步进/文案/预算关系由 `audit-round32.cjs` F32-1b/1c、`audit-round33b.cjs` B33B-2/3、`audit-round34.cjs` F34-2 行为断言覆盖。1.1.19 的冷却到期探测重连已真机验证（7.2）。
- **UI 进程被杀后仅靠 4102 tick 拉起 VPN**：真机无法用 shell 杀 UI 进程；已观测 4101 tick 并续排 4102，但 4102 单次 tick 未观测到（见 7.3（3））；由 `WatchdogExtension.checkAndHeal()` 代码路径与 `audit-round31.cjs` F31-1 覆盖。
- **`continuous task cancelled` 回调**：已真机观测到两次（15:18:24 id=551、15:50:32 id=553），系统 `detailedCancelReason=12`（未更新通知）被旧代码误判 user=true，见 7.3（4）；最终版按 `detailedReason` 区分。
- **官方内核懒加载**：仅验证 reF1nd（`official=false`），官方内核路径待切内核后验证。

## 8. 测试日志位置

- 全量 Node 回归：最终 `E:\1\tmp\regress-r34b.log`（43 套件全部 exit=0，含新增 `audit-round34b.cjs` 4 条）；历史 `regress-r34.log` 保留。
- ArkTS lint：`E:\1\tmp\linter-r34b.log`（最终 EntryAbility.ets `Lint Check: OK`；缓存 `E:\1\tmp\linter-cache-r34b`）；前序 4 文件 `linter-r34.log`。
- 构建：`E:\1\tmp\build-r34d-unsigned.log`（24 s 973 ms）、`build-r34d-signed.log`（26 s 607 ms）为最终包；`build-r34-*` 为中间版。`profile-1.1.20-repo.json5`（仓库 profile 备份，已还原）。
- 验签伴随：最终 `E:\1\tmp\final-certchain.cer`、`final-profile.p7b`、`verify-final-signed.log`、`verify-final-unsigned.log`；中间版 `1.1.20-certchain.cer` 等保留。最终包内 `ets/modules.abc` 985,660 B，SHA-256 `410EB07E44403556394D3E25579518121D9B0CA0B3773F9B970DA9859F083B62`（直接读取 zip 条目计算）。
- 阈值与风暴数据：`E:\1\tmp\r33-T1.csv/.log`、`r33-T2.csv/.log`、`r33-F1.csv/.log`、`r33-B1.csv/.log`、`r33-H1.csv/.log`（1.1.17 重度）、`r33-H2/H3/H4.csv/.log`（1.1.18）、`r33-H5.csv/.log`（1.1.17 降级）、`r33-H6.csv/.log`（1.1.19）、`r33b-S1.csv/.log`（1.1.19 风暴）、`r33b-storm.ps1`（脚本）；1.1.20 后台空闲监测 `E:\1\tmp\r34-idle-monitor.ps1`、`r34-idle-monitor.log`。
- 真机日志位于 `/data/app/el2/100/base/com.singuedene.singbox/haps/entry/files/watchdog.log`（上文 7.1～7.3 已摘录关键行）；相关状态文件 `ref1nd/vpn-state.json`、`restart-budget-ui.json`、`vpn-desired.json` 亦在 `.../files/` 下。本轮无新增真机截图（沿用 `E:\1\tmp\r33-home.jpeg` 等旧截图，不重复交付）。

---

# 五、回归测试与功能验收清单

## 1. Node 离线回归（43 套，全部通过）

运行方式：

```powershell
$env:ARKTS_TYPESCRIPT = 'E:\Program Files\Huawei\DevEco Studio\tools\arktsdoc\node_modules\typescript'
$node = 'E:\Program Files\Huawei\DevEco Studio\tools\node\node.exe'
$tests = Get-ChildItem 'E:\1\github\tools\*.cjs' | Where-Object {
  $_.Name -notin @('tailscale-test-support.cjs','check-tailscale-coverage.cjs')
}
foreach ($t in $tests) { & $node $t.FullName; if ($LASTEXITCODE -ne 0) { throw "FAIL: $($t.Name)" } }
```

结果：**43/43 套件 exit=0，0 失败**（最终日志 `E:\1\tmp\regress-r34b.log`；`audit-round34.cjs` **5/5**、`audit-round34b.cjs` **4/4**、`audit-round33.cjs` **9/9**、`audit-round33b.cjs` **6/6**、`audit-round32.cjs` **6/6**、`audit-round31.cjs` **10/10**；`audit-round26`～`audit-round30` 版本断言适配 1.1.20 / 1000030 后全部通过）。

| # | 套件 | 结果 | 覆盖重点 |
| --- | --- | --- | --- |
| 1 | `audit-async.cjs` | PASS | 异步/并发/状态复位等 |
| 2 | `audit-clashapi.cjs` | PASS | Clash API 解析 |
| 3 | `audit-config-leak.cjs` | PASS | 配置/敏感串泄漏 |
| 4 | `audit-config-nodes.cjs` | PASS | 节点加载容错 |
| 5 | `audit-fuzz-round16.cjs` | PASS | 解析器对抗 fuzz |
| 6 | `audit-kernelconfig.cjs` | PASS | 内核配置准备/端口/secret/日志裁剪/内核目录防穿越 |
| 7 | `audit-ovpn-import.cjs` | PASS | `.ovpn` 导入与坏模板错误 |
| 8 | `audit-round10.cjs` | PASS | 原子写/预算/配置名/WARP 配置名等 |
| 9 | `audit-round11.cjs` | PASS | WARP 地址校验/过期临时文件/Tailscale 字体偏好 |
| 10 | `audit-round12.cjs` | PASS | 临时文件清理/原生 IPC JSON 转义 |
| 11 | `audit-round13.cjs` | PASS | provider 默认出站/迁移/引用完整性/订阅清理 |
| 12 | `audit-round16-ui.cjs` | PASS | UI 结构断言 |
| 13 | `audit-round17.cjs` | PASS（45/45） | 内存限值清理/节点标签/后台保活/缓存清理；测试桩补 `logKeepAlive()` |
| 14 | `audit-round18.cjs` | PASS | 配置名校验/保留名/UTF-8 读完/连接统计/日志清理等 |
| 15 | `audit-round20.cjs` | PASS | onBackPress 叠层逆序、runQuality try/finally 等 |
| 16 | `audit-round21.cjs` | PASS | ss 明文 userinfo、`%3D`、base64url 列表、CR 分行等 |
| 17 | `audit-round22.cjs` | PASS | VLESS reality / uTLS 指纹、公钥、short_id |
| 18 | `audit-round23.cjs` | PASS | ss 方法/密码/2022 PSK、传输 path、JSON 节点白名单与字段清理 |
| 19 | `audit-round24.cjs` | PASS | OpenVPN key-direction/算法名/verify-x509-name、JSON shadowsocks 校验、KernelConfig 校验等 |
| 20 | `audit-round25.cjs` | PASS | F25-1 启动分流、F25-2 本机自检、F25-3 工具页状态、版本号同步 |
| 21 | `audit-round26.cjs`（适配） | PASS | F26-1～F26-7 回归；V26-1 版本断言改为 1.1.20 / 1000030 |
| 22 | `audit-round27.cjs`（适配） | PASS | F27-1～F27-6 回归；V27-1 版本断言改为 1.1.20 / 1000030 |
| 23 | `audit-round28.cjs`（适配） | PASS | F28-1～F28-8 回归；V28-1 版本断言改为 1.1.20 / 1000030 |
| 24 | `audit-round29.cjs`（适配） | PASS | F29-1～F29-9 回归；V29-1 版本断言改为 1.1.20 / 1000030 |
| 25 | `audit-round30.cjs`（适配） | PASS | F30-1～F30-6 回归；V30-1 版本断言改为 1.1.20 / 1000030 |
| 26 | `audit-round31.cjs`（适配） | PASS（10/10） | F31-1～F31-4 回归；V31-1 改 1.1.20 / 1000030；F31-1a/1b 链式任务期望改为相对延迟（`earliestStartTime === interval`，`seedRelative` 反断言） |
| 27 | `audit-round32.cjs`（适配） | PASS（6/6） | V32-1 改 1.1.20；F32-1 组冷却期望改为 15s/30s/60s/60s 与文案；F32-2/3 保持 |
| 28 | `audit-round33.cjs`（新增） | PASS（9/9） | 1.1.18 懒加载：KernelModules 无静态 import libentry、VpnExtAbility/TailscaleClient 走 `loadKernelModule()`、无同步 loader、版本 1.1.20 等 |
| 29 | `audit-round33b.cjs`（新增） | PASS（6/6） | 1.1.19 探测重连：V33B-1 版本；S33B-1 静态；B33B-1 冷却到期 probe 放行一次不扣预算；B33B-2 失败再掉线进 30s 冷却；B33B-3 restore 冷却 15s 退避不再永久拒绝；B33B-4 前台 tick/onPageShow 恢复 |
| 30 | `audit-round34.cjs`（新增） | PASS（5/5） | 见 1.1 表：V34-1、F34-1a/1b、F34-2、F34-3 |
| 31 | `audit-scan.cjs` | PASS | 扫描类 |
| 32 | `audit-subscription-edge.cjs` | PASS | 订阅边界/自动更新间隔 |
| 33 | `audit-subscription-nodes.cjs` | PASS | 节点解析/静态缺 tag |
| 34 | `audit-subscription-round8.cjs` | PASS | 订阅存储/规范化 |
| 35 | `audit-subscription-round9.cjs` | PASS | 原子写/失败回滚 |
| 36 | `audit-subscription-templates.cjs` | PASS | 模板解析/完整配置 |
| 37 | `audit-subscriptions.cjs` | PASS | 订阅渲染（动态/静态）、默认模板 |
| 38 | `test-harmony-audit.cjs` | PASS（18/18） | 综合 + 异步并发回归 |
| 39 | `test-ohos-tls.cjs` | PASS | ELF/TLS 兼容性 |
| 40 | `test-tailscale-boundaries.cjs` | PASS | Tailscale 边界 |
| 41 | `test-tailscale-frontend.cjs` | PASS | Tailscale 前端逻辑 |
| 42 | 	est-tailscale-review.cjs | PASS | Tailscale 复核（桩已适配 libentry.so 懒加载） |
| 43 | udit-round34b.cjs（新增） | PASS（4/4） | F34-4：双路径进度刷新、detailedReason 区分系统/用户撤销、5 分钟周期、notificationId 全链路 |

### 1.1 新增断言（`tools/audit-round34.cjs`，5 条顶层断言，实际输出）

| # | 断言组 | 覆盖内容 | 结果 |
| --- | --- | --- | --- |
| 1 | V34-1 版本号 | `app.json5`、`build-profile.json5`、`build-profile.signed.bak.json5` 三处均含 `1000030` 与 `1.1.20` | OK |
| 2 | F34-1a 链式任务相对延迟 | `registerWatchdog` 使用 `buildChainWorkInfo(dir, bundleName, WATCHDOG_CHAIN_SEED_MS)` 且不出现 `Date.now() + WATCHDOG_CHAIN_SEED_MS`；`scheduleNext` 使用 `buildChainWorkInfo(dir, bundle, intervalMs)` 且不出现 `Date.now() + intervalMs`；`buildChainWorkInfo` 写 `earliestStartTime: earliestStartTime`；文档注释说明相对延迟语义 | OK |
| 3 | F34-1b 任务登记可见性 | `registerWatchdog` 调用 `workScheduler.obtainAllWorks()`；日志串 `watchdog works in system: [`、失败日志 `watchdog obtainAllWorks failed: ` 与异常分支均存在 | OK |
| 4 | F34-2 冷却缩短 | `handleVpnLost` 与 `restoreVpnState` 两处都含 `this.vpnCooldownStep === 1 ? 15000 : (this.vpnCooldownStep === 2 ? 30000 : 60000)`；旧 `120000`/`300000` 不再出现；step cap 3 与 `probeRetry` 短路条件保留 | OK |
| 5 | F34-3 长时任务落盘 | `logKeepAlive` 定义与 `watchdogLog(this.context.filesDir, '[ui] ' + text)`；cancel/start/start-fail/renew/renew-fail/stop/reconcile 七类日志串齐全 | OK |

### 1.2 `audit-round33.cjs` / `audit-round33b.cjs`（1.1.18 / 1.1.19 新增，摘要）

- `audit-round33.cjs`（9 条，1.1.18）：`KernelModules.ets` 存在且不含顶层 `import … from 'libentry.so'`、使用 `loadNativeModule('libentry.so')`；`VpnExtAbility.ets` / `TailscaleClient.ets` 无静态 import、改走 `loadKernelModule()`；`noSyncLoader` 判据为 `kernelModules.indexOf('loadNativeModule(') < 0`；版本断言至 1.1.20。
- `audit-round33b.cjs`（6 条，1.1.19）：V33B-1 版本；S33B-1 静态（`vpnProbePending` 字段、两处消费、`probeRetry` 条件、前台 tick 2s restore、onPageShowVpnKick 置 probe 与直接 restore、旧「已暂停自动恢复」文案已删除）；B33B-1 冷却到期探针（预算满也放行、预算调用次数不增、成功后 count=1）；B33B-2 探针失败再掉线进 30s 冷却（step=2）；B33B-3 restore 预算满冷却 15s 退避、冷却期内静默、到期放行探测恢复；B33B-4 前台 tick 仅在 `!vpnOn && desired` 时每 2 秒 restore 一次。

## 2. 静态检查与发布自检

| 检查 | 结果 |
| --- | --- |
| `linter-cli`（SDK 26.0.1）4 个改动文件（`WatchdogWork.ets`、`WatchdogExtension.ets`、`EntryAbility.ets`、`Index.ets`） | 全部 `Lint Check: OK`（0 ERROR；日志 `E:\1\tmp\linter-r34.log`，缓存 `E:\1\tmp\linter-cache-r34`） |
| hvigor release 编译（1.1.20 unsigned / signed） | `BUILD SUCCESSFUL`（24 s 973 ms / 26 s 607 ms） |
| `verify-release.ps1 -ExpectKernel dual -AllowUnsigned`（1.1.20 unsigned） | **PASS（0 项警告）** |
| `verify-release.ps1 -ExpectKernel dual`（1.1.20 signed） | **PASS（0 项警告）** |
| `hap-sign-tool verify-app`（1.1.20 signed） | `verify: Verify success`、`verify-app success` |
| 包内关键条目哈希 | `ets/modules.abc` 与本地构建产物一致（`410EB07E44403556394D3E25579518121D9B0CA0B3773F9B970DA9859F083B62`）；三个 `.so` 与 1.1.17 一致；`module.json` 版本 `1.1.20 / 1000030`、`debug=false` |
| 真机覆盖安装 | `hdc install -r …1.1.20-signed.hap` 成功；原配置与预算/desired 状态保留 |

## 3. 真机功能验收

| 验收项 | 操作 | 实际结果 | 证据 |
| --- | --- | --- | --- |
| 1.1.18 懒加载 | 安装 1.1.18 → `aa start` → `hilog`/日志 | `kernel module loaded lazily (official=false)`、`sbStart => ok`、`kernel state: running`；`:vpn` PSS 61,784 kB（初始）/86,866 kB（稳定），`.so` PSS 46,923 kB；1.1.17 基线 115,593–121,443 kB | 《二》4.1 / 《四》7.1 |
| 1.1.18 阈值试验（轻量） | 后台 15 个轻量应用 | 最多 1 次 `:vpn` 瞬时重启并秒级恢复，VPN 不关、不进冷却 | 《二》3 |
| 1.1.18 阈值试验（重型） | 顺序打开重型应用 H2/H3/H4 | 第 3/6/10 个各被回收一次并自动拉起；第 14 个（相机）进入 60s 冷却；H3 14:23:07 到期自动恢复；H2 因安装后 count=1 第 10 个提前冷却 | 《二》3 / 《四》7.1 |
| 1.1.19 预算满探测恢复 | 降级 1.1.17 复现 H5 → 升级 1.1.19 H6 + 风暴 S1 | 1.1.17 静默 8 分钟（14:30:10→14:38:11）；1.1.19 H6 第 14 个进 60s 冷却 14:43:59 自动恢复；风暴预算 5 条时 14:48:02 探测重连成功 | 《四》7.2 |
| 1.1.20 启动与链式任务登记 | `hdc install -r` → `aa start` | 23:07:41 `watchdog registered, cycle=7200000ms`、`watchdog chain seeded, next=600000ms`、`watchdog works in system: [4101,4102]`；`[ui] page show: vpn desired but off, restore vpn` → `vpn extension start accepted (auto=true)`；`phase=running` | 《四》7.3 |
| 1.1.20 长时任务留痕 | 切到文件管理进入后台 | 23:08:21 `[ui] page hidden: bg watchdog armed`、`[ui] continuous task started (dataTransfer) id=551`；随后每 30s `bg watch alive`；5 分钟后出现 `[ui] continuous task renewed in place (id=551)` | 《四》7.3 |
| 1.1.20 链式 watchdog 实际调度 | 保持后台空闲等待 | 详见《四》7.3（`watchdog tick (workId=4102)` / `watchdog chain scheduled, category=alive next=600000ms`） | 《四》7.3 |
| 1.1.20 冷却 15/30/60s | 真机空闲后台 + 行为测试 | 真机空闲期间未触发 LowMemoryKill；步进/文案/预算关系由 `audit-round32.cjs` F32-1b/1c、`audit-round33b.cjs` B33B-2/3、`audit-round34.cjs` F34-2 断言覆盖（如实记录未在真机连续触发） | 本文 1.1 |
| 后台内存压力减载（F31-2） | 系统自然下发 level=5/6 | trim done 正常（真机 1.1.17/1.1.18/1.1.19 均观测） | 《四》7.2 |
| 稳定性 | `ps -ef` 两进程检查 | 1.1.20 空闲后台期间 UI pid 54833 / `:vpn` pid 55062 持续存活；无 `ui-crash.log` | 《四》7.3 |

## 4. 后续验收 / 未真机穷举清单

1. **UI 进程被杀后仅靠链式 watchdog 拉起 VPN**：1.1.20 已修复链式任务调度并确认 4102 tick（见《四》7.3）；受限于 shell 无权限直接杀 UI 进程，完整「UI 被杀 → 4102 tick 自动 `startVpn`」端到端仍建议用风暴持续加压自然触发后复验（关注 `watchdog tick (workId=4102)` 与随后 `alive: vpn not running, start` / `vpn extension start accepted`）。
2. **冷却 15/30/60s 的连续真实 LowMemoryKill**：可跑 `E:\1\tmp\r33b-storm.ps1 -Trial H7 -DurationSec 180 -GapMs 4500`；重点确认日志出现 `ui restart cooldown 15000ms (step=1)` → `30000ms (step=2)` → `60000ms (step=3)`，且每次到期有 `vpn lost: restart extension` → `accepted`。
3. **长时任务 cancelled 回调**：1.1.20 已落盘 reason/id/user；长时间空闲（>10 分钟）或低速率场景可触发 `SYSTEM_CANCEL_DATA_TRANSFER_LOW_SPEED` / `NOT_UPDATE`，届时可直接从 `watchdog.log` 读到 reason；当前空闲 10+ 分钟内仅观测到 started/renewed。
4. **官方内核（official=true）懒加载**：需在 UI 切内核后启动 VPN，验证 `kernel module loaded lazily (official=true)` 与 PSS；当前真机只验证 reF1nd。
5. **Tailscale 真实链路**（F30-1～F30-6 未接真实控制端）：多 SSH 会话切换、轮询竞态、服务切换在途取消、会话失效回退等。
6. **既有边界保持**：内存不足/电源报告采集未接入；Tailscale 实时网速通知未接入并禁用；在线更新未接入；远程控制协议未接入；WARP `WarpField` 未实际渲染；`/proc` 限制导致内存排行仅 1 项；reF1nd `fswatch permission denied` 为非阻塞内核日志边界。
7. **其余未穷举功能**：OpenVPN 真实握手、真实机场订阅更新/用量/provider 失败路径、恢复出厂/删除激活订阅等破坏性路径、文件导出成功/失败注入、弱网/后台切换、STUN/网络质量边界等，按《七》真机调试流程在可丢弃数据上评估后再执行。

---

# 六、发布说明（WHAT'S NEW 1.1.20）

**版本**：`1.1.20`（`versionCode 1000030`） · **包名**：`com.singuedene.singbox` · **真机验证**：HUAWEI nova 16 SE（HarmonyOS 7.0.0.111 / API 26）

本版累计包含 1.1.18、1.1.19、1.1.20 三个中间版本的全部修复，继续针对「**后台多个软件运行，软件容易崩溃、VPN 关闭，需要切换软件后才自动拉起**」深挖，并给出「多少个应用后台运行稳定 / 崩溃」的真机阈值实测。

## 本版核心修复（1.1.20）

### 1. 修复链式看门狗任务 `earliestStartTime` 语义错误（F34-1，P0）

- **问题**：`workScheduler.WorkInfo.earliestStartTime` 在 SDK 中的定义是「相对请求时刻的延迟毫秒数」，不是 Unix 时间戳。旧代码（1.1.17～1.1.19）传 `Date.now() + 600000`（约 1.8e12 ms），系统把它理解成约 **57 年后**才首次执行：日志里每次启动都有 `watchdog chain seeded, next=600000ms`，却从未出现 `workId=4102` 的 `watchdog tick`；循环任务 `4101` 全程只在 12:29 触发过一次，其后的 `watchdog chain scheduled` 同样再未触发。
- **后果**：后台压力大时系统会把 `:vpn` 扩展和 UI 主进程都 LowMemoryKill（1.1.19 风暴测试：14:48:17 `:vpn` 被杀、14:48:22 进入 300s 冷却、14:51:15 UI 进程也被杀，之后设备上没有任何 sing-box 进程）—— 此时唯一能自动恢复的系统级兜底就是 workScheduler，而它从未工作；用户只能切回 App 才会被 `onPageShow → restoreVpnState` 拉起。
- **修复**：`WatchdogWork.registerWatchdog()` 与 `WatchdogExtension.scheduleNext()` 统一只传相对延迟（`WATCHDOG_CHAIN_SEED_MS` / `intervalMs`）；注册后新增 `workScheduler.obtainAllWorks()` 把系统侧登记的任务 ID 写入 `watchdog.log`：`watchdog works in system: [4101,4102]`。

### 2. 冷却退避由 60/120/300 秒缩短为 15/30/60 秒（F34-2，P0）

- 旧步进下，`:vpn` 重启后十几秒又被系统回收，两步就升到 300 秒；UI 进程常在冷却到期前先被系统回收，VPN 便永久停摆（只能切 App）。
- 现在 `handleVpnLost()` 与 `restoreVpnState()` 的冷却步进均为 **15s → 30s → 60s**（step 封顶 3，之后维持 60s）。配合 1.1.19 的探测重连（冷却到期/回前台放行一次、不扣预算），即使连续被杀，VPN 最长只停 60 秒，UI 存活窗口内来得及探测恢复。

### 3. 长时任务生命周期写入 `watchdog.log`（F34-3，P1）

- `EntryAbility` 的 continuousTask 生命周期此前只写 hilog（缓冲约 1～2 分钟即被刷掉），事后无法判断 UI 进程为何失去保活。
- 现在 `watchdog.log` 会记录：`[ui] continuous task started (dataTransfer) id=N`、每 5 分钟 `continuous task renewed in place (id=N)`、`continuous task cancelled reason=R id=N user=bool`、`start failed` / `stop failed` / `reconcile: existing id=N count=M`。

## 1.1.18 / 1.1.19 已包含在本版中的修复

### 1.1.18：内核 NAPI 模块懒加载（F33-1）

- 新增 `common/KernelModules.ets`，`VpnExtAbility.ets` / `TailscaleClient.ets` 不再在模块顶层 `import libentry.so`，改为真正启动时 `loadNativeModule('libentry.so')`。
- 真机效果：日志出现 `kernel module loaded lazily (official=false)`；`:vpn` 进程 PSS 由 1.1.17 的 **115,593～121,443 kB** 降到 **61,784 kB（初始）/ 86,866 kB（稳定）**，`.so` PSS 由 72,858～75,837 kB 降到 46,923 kB，后台抗回收能力增强。

### 1.1.19：预算满时不再永久拒绝恢复（F33B-1～3）

- 10 分钟 5 条 `restart-budget-ui.json` 预算满时：
  - `handleVpnLost()` 冷却到期/回前台标记的探测重试（`probeRetry` / `vpnProbePending`）放行一次、不消耗预算；失败再次掉线仍按连试上限/预算进下一档冷却。
  - `restoreVpnState()` 不再写「已暂停自动恢复，请手动开启」，改为进入冷却退避并记 `restore cooldown …ms (step=N), will retry`。
  - 前台 `tick()` 每 2 秒在 `!vpnOn && vpnDesired` 时自动 `restoreVpnState()`；`onPageShowVpnKick()` 置探测标记并在 `vpnOn=false` 时直接 restore。
- 真机效果：1.1.17 降级复现预算满时 VPN 静默关闭约 8 分钟（14:30:10→14:38:11）；1.1.19 风暴测试预算 5 条时 120s 冷却到期于 14:48:02.335 探测重连成功（accepted 14:48:02.937，预算仍 5 条）。

## 真机阈值结论（用户重点）

- **轻量应用**：后台 **15 个**轻量应用，VPN 全程在线，最多 1 次 `:vpn` 瞬时重启（秒级恢复），不进冷却、不关闭 VPN。
- **重型应用（顺序冷启动）**：
  - 1.1.17：第 3 / 8 / 13 个各被系统 LowMemoryKill 一次并自动拉起，第 19～20 个进入 60s 冷却；
  - 1.1.18（两次复测）与 1.1.19（一次复测）结果一致：第 3（拼多多）、6（QQ）、10（知乎）个各被回收一次并自动拉起，**第 14 个（相机）进入 60s 冷却**（1.1.18 首次 H2 因安装后冷却计数初值 count=1，在第 10 个提前进冷却）。冷却到期可自动恢复（1.1.18 H3 14:23:07→14:23:07.688 accepted；1.1.19 H6 14:43:59.377→14:43:59.952 accepted）。
  - 持续风暴（20+ 个重型应用反复冷启动、预算 5 条耗尽）时，系统可能连 UI 进程一起回收；1.1.20 通过「链式 watchdog 相对延迟修复 + 最长 60s 冷却 + 长时任务留痕」兜底。

## 验证与产物

| 项目 | 结果 |
| --- | --- |
| Node 离线回归 | **43 套全部通过**（`audit-round34.cjs` 5/5、`audit-round34b.cjs` 4/4、`audit-round33.cjs` 9/9、`audit-round33b.cjs` 6/6、`audit-round32.cjs` 6/6、`audit-round31.cjs` 10/10 适配后通过） |
| ArkTS lint | `WatchdogWork.ets`、`WatchdogExtension.ets`、`EntryAbility.ets`、`Index.ets` 全部 `Lint Check: OK` |
| unsigned HAP | `BUILD SUCCESSFUL in 24 s 973 ms`；`verify-release.ps1 -ExpectKernel dual -AllowUnsigned` PASS（0 警告） |
| signed HAP | `BUILD SUCCESSFUL in 26 s 607 ms`；`verify-release.ps1 -ExpectKernel dual` PASS（0 警告）；`hap-sign-tool verify-app` success |
| 真机验证 | `hdc install -r` 成功；启动后 `watchdog works in system: [4101,4102]`、`[ui] continuous task started (dataTransfer) id=551`、5 分钟 `renewed in place`、链式 tick 见《四》7.3 |
| 内核 / native | 未重新编译：reF1nd `1.15.0-beta.2-reF1nd` + 官方 `1.15.0-beta.4`；`ets/modules.abc` 与本地编译产物一致（`410EB07E…083B62`，985,660 B） |

| 包 | 大小 | SHA-256 |
| --- | --- | --- |
| `E:\1\dist\HarmonyOS-sing-box-1.1.20-unsigned.hap` | 152,405,099 B | `BA0A9A94507ED6C16E3CD9B28AA3375FED19701253B3EB68BAFC7A9B80E28786` |
| `E:\1\dist\HarmonyOS-sing-box-1.1.20-signed.hap` | 153,628,744 B | `5F2307290939A6F3D88151A522773CEFB143E7FBA6D766C8B3ECB6E2363D6834` |

## F34-4 补充：长时任务 10 分钟未更新通知被系统撤销（最终实证）

- **问题**：真机 `hilog` 实证 `CancelNotificationByBgTask: more than 10 min not update notification, notification remove`、`detailedCancelReason: 12`；`watchdog.log` 在长时任务启动约 10m03s 出现 `continuous task cancelled reason=1 id=551/553 user=true`，随后 UI 进程冻结、后台 `bg watch alive` 停止，直到切回 App 才重新启动长时任务。旧代码把 `reason=1` 一律当用户撤销，停掉续期定时器且不重建；`updateBackgroundRunning` 每 5 分钟续期不刷新通知时间戳。
- **修复**：`EntryAbility` 每 5 分钟续期时 `refreshDataTransferProgress()`：API 26.0.1+ 用 `backgroundTaskManager.updateDataTransferProgress`；本机 7.0.0.111（API 26.0.0）该函数 `undefined`，回退 `notificationManager.publish` 实况窗 `downloadTemplate`（同一 `notificationId`、`typeCode=8`、`SlotType.LIVE_VIEW`、progress 1..99 递增）。cancel 回调读取 `detailedReason`：`12`（系统未更新撤销）自动重启，`3`（用户移除通知）才停用；`notificationId` 从 start/getAllContinuousTasks 保存，stop/cancel 复位。
- **验证**：新增 `audit-round34b.cjs` 4 条（F34-4a/b/c/d）通过；最终 43 套 Node 回归全部通过；最终包真机 16:10:03 启动 `id=556 notificationId=485`，16:15:03 续期并输出 `continuous task live view refreshed (notificationId=485, progress=1)`。未等待到 16:20:03 的 10 分钟边界（用户要求提前交付），边界后存活待下次后台长跑复核。
- **最终产物**：`E:\1\dist\HarmonyOS-sing-box-1.1.20-signed.hap`（153,628,744 B，SHA-256 `5F2307290939A6F3D88151A522773CEFB143E7FBA6D766C8B3ECB6E2363D6834`）、unsigned 152,405,099 B，SHA-256 `BA0A9A94507ED6C16E3CD9B28AA3375FED19701253B3EB68BAFC7A9B80E28786`。

## 已知边界（如实说明）

- 冷却 15/30/60 秒的连续真实 LowMemoryKill 未在 1.1.20 空闲复验中触发（真机空闲期间未进入冷却）；步进/文案/预算关系由 `audit-round32.cjs`、`audit-round33b.cjs`、`audit-round34.cjs` 行为/静态断言覆盖。
- 链式 watchdog 仍由系统调度，触发时点可能延后（系统省电/繁忙）；1.1.20 修复后已确认系统侧登记 [4101,4102] 并实测到链式 tick（见《四》7.3）。秒级判活仍由界面进程后台 tick 承担。
- 1.1.18 懒加载真机只验证了 reF1nd 内核（`official=false`），官方内核路径待切换内核后验证。
- 内存不足/电源报告采集、在线更新、远程控制协议、Tailscale 实时网速通知仍未接入（页面按原说明标注）；reF1nd `fswatch permission denied` 为非阻塞内核日志边界。
- 更新方式：从 1.1.17 / 1.1.18 / 1.1.19 直接用 `hdc install -r` 覆盖安装 signed 包即可，无需清除数据；升级前建议备份重要自定义配置。

---

# 七、维护与构建指南

## 1. 目录与角色

| 路径 | 说明 |
| --- | --- |
| `E:\1\github` | 源码 git 仓库（`harmony/Demo` 为 HarmonyOS 工程；`tools/` 为 Node 回归脚本与发布自检；`docs/` 仓库文档） |
| `E:\1\github\harmony\Demo\entry\src\main\ets` | ArkTS 源码：`pages/Index.ets`（页面与全部弹层/逻辑）、`common/Subscriptions.ets`（订阅/模板/节点解析/JSON 与链接清洗/provider 格式识别）、`common/OvpnImport.ets`（`.ovpn` 转换）、`common/KernelConfig.ets`（配置校验/本机代理/日志注入）、`common/Warp.ets`（WARP WireGuard / MASQUE 配置生成与身份管理）、`common/VpnState.ets`、`components/Tailscale*.ets`、`entryability/EntryAbility.ets`、`vpnextension/VpnExtAbility.ets`、`watchdog/`、`shareextension/` 等 |
| `E:\1\github\harmony\Demo\entry\src\main\cpp` | N-API 桥（`libentry.so`），链接 `entry/libs/arm64-v8a/libsbbridge*.a` |
| `E:\1\github\harmony\Demo\entry\src\main\resources\rawfile` | 默认模板 `config.json`、`vpn-config.json`（已净化，仅占位节点） |
| `E:\1\github\harmony\Demo\build-profile.signed.bak.json5` | **本地**签名构建用的 profile（含指向 `C:\Users\1\.ohos\config\default_Demo_*.p12/.p7b` 的 `signingConfigs`）；仓库 `build-profile.json5` 始终 `signingConfigs: []` |
| `E:\1\dist` | 发布产物（HAP + `.sha256`）；`dist\release-1.1.3\` ～ `release-1.1.20\` 为各版本文档归档（1.1.20 归档为 `release-1.1.20\`） |
| `E:\1\文档` | 当前交付的文档目录（00～07，1.1.20 版） |
| `E:\1\src\sing-box-1.15.0-beta.4`、`E:\1\src\sing-box-1.15.0-beta.2-reF1nd` | 两个内核的 Go 源码树（核对字段合法性/报错串/Clash API 行为的一手依据） |
| `E:\1\tools\gopath\pkg\mod\github.com\sagernet\` | 内核依赖 Go 模块缓存（`sing-shadowsocks2`、`sing-vmess`、`sing-openvpn` 等） |
| `E:\1\dist\sing-box-windows-amd64.exe` | 本地 Windows 版 sing-box（1.15.0-alpha.12）：可用 `check -c <json>` 验证配置 decode/初始化行为（版本与包内内核有差，仅作行为参考） |
| 真机 hdc | `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe`（3.2.0f）；当前测试机 HUAWEI nova 16 SE（CAS-AL50），HarmonyOS 7.0.0.111 / API 26 |

## 2. 修改版本号

三处同步（每次发版）：

- `harmony/Demo/AppScope/app.json5`：`versionCode` / `versionName`
- `harmony/Demo/build-profile.json5`：`versionCode` / `versionName`
- `harmony/Demo/build-profile.signed.bak.json5`（本地）：同上

当前为 `1.1.20` / `1000030`。`tools/audit-round25.cjs` 的 V25-1 校验三处同步一致（不写死版本号）；`tools/audit-round26.cjs` V26-1、`audit-round27.cjs` V27-1、`audit-round28.cjs` V28-1、`audit-round29.cjs` V29-1、`audit-round30.cjs` V30-1、`audit-round31.cjs` V31-1、`audit-round32.cjs` V32-1、`audit-round33.cjs` V33-1、`audit-round33b.cjs` V33B-1、`audit-round34.cjs` V34-1 共十个脚本固定校验 1.1.20 / `1000030`。下次升版时同步更新这十个脚本的版本断言及文档/脚本中硬编码的版本号（`verify-release.ps1` 不校验版本号）。

## 3. 跑回归测试

```powershell
$env:ARKTS_TYPESCRIPT = 'E:\Program Files\Huawei\DevEco Studio\tools\arktsdoc\node_modules\typescript'
$node = 'E:\Program Files\Huawei\DevEco Studio\tools\node\node.exe'
$tests = Get-ChildItem 'E:\1\github\tools\*.cjs' | Where-Object { $_.Name -notin @('tailscale-test-support.cjs','check-tailscale-coverage.cjs') }
foreach ($t in $tests) { & $node $t.FullName; if ($LASTEXITCODE -ne 0) { throw "FAIL: $($t.Name)" } }
```

- 当前基线：**43 套全过**（`audit-round34.cjs` 5 条；`audit-round33.cjs` 9 条；`audit-round33b.cjs` 6 条；`audit-round32.cjs` 6 条；`audit-round31.cjs` 10 条；`audit-round30.cjs` 7 条；`audit-round29.cjs` 10 条；`audit-round28.cjs` 10 条；`audit-round27.cjs` 8 条；`audit-round26.cjs` 10 条；`audit-round25.cjs` 11 条；`test-harmony-audit.cjs` 18 个测试；其余同 1.1.14）。
- 本轮相关：`audit-round34.cjs`（V34-1 + F34-1a/1b + F34-2 + F34-3：链式任务相对延迟、obtainAllWorks 可见性、冷却 15/30/60s、长时任务落盘断言）；`audit-round33.cjs` / `audit-round33b.cjs`（1.1.18 懒加载 / 1.1.19 探测重连）；`audit-round26.cjs`～`audit-round32.cjs`（版本断言适配 1.1.20）；`audit-round31.cjs`（链式任务期望改为相对延迟）；`audit-round32.cjs` / `audit-round33b.cjs`（冷却预期改为 15/30/60s）；`audit-round17.cjs`（测试桩补 `logKeepAlive`）。
- 回归日志习惯放 `E:\1\tmp\regress-rNN.log`（本轮 1.1.20 为 `regress-r34.log`）；linter 缓存 `E:\1\tmp\linter-cache-r34`。
- 写新的 `@Builder` 动态行时，保持“在 UI 表达式里直接读取 `@State`”：1.1.11 的 `LiveDetailRow` 与 1.1.10 的 `LiveValueRow` 同模式。`audit-round27.cjs` 的 `methodBody()` 定位 `@Builder` 用 `'  BuilderName() {'`（带前导两空格与左花括号），避免匹配 `build()`/`SubPage()` 中的 `this.BuilderName()` 调用点，也避免 CRLF 下 `@Builder\n` 匹配失败。

## 4. 构建 release HAP

```powershell
$DevEco = 'E:\Program Files\Huawei\DevEco Studio'
$env:DEVECO_SDK_HOME = "$DevEco\sdk"; $env:JAVA_HOME = "$DevEco\jbr"
$env:PATH = "$DevEco\jbr\bin;$DevEco\tools\node;$env:PATH"
$node = "$DevEco\tools\node\node.exe"; $hvigor = "$DevEco\tools\hvigor\bin\hvigorw.js"
Set-Location 'E:\1\github\harmony\Demo'
& $node $hvigor --mode module -p product=default -p buildMode=release --no-daemon assembleHap
```

- **必须带 `-p buildMode=release`**：不带时 hvigor 默认出 debug 包（`debug=true`、含 `sourceMaps.map`），`verify-release.ps1` 会判 FAIL。
- 产物在 `harmony\Demo\entry\build\default\outputs\default\`：
  - `entry-default-unsigned.hap`（`signingConfigs: []` 时）
  - `entry-default-signed.hap`（**先备份**仓库态 `build-profile.json5` 到 `E:\1\tmp\deep-audit-1.1.3\profile-<版本>-repo.json5`，临时把 `build-profile.signed.bak.json5` 拷成 `build-profile.json5` 后构建，**构建完在 `finally` 从备份还原**——不要用 `git checkout`，否则会把未提交的版本号改回旧值）
- 每次重新打包字节可能不同（打包元数据/时间戳），以最终产物的哈希与 `.sha256` 为准。**若修复后又重新构建，早先中间包的哈希/验签/真机结论全部作废**（本轮 F27-3 补充 mixed 过滤后即整体重建并重验）。
- 构建后可用 `Expand-Archive`/`ZipFile` 解包核对 `module.json`、`libs/arm64-v8a/*.so` 字节数、`ets/modules.abc` 与 `entry\build\default\intermediates\loader_out\default\ets\modules.abc` 的 SHA-256 是否一致。
- 本轮 1.1.20 构建日志在 `E:\1\tmp\`（unsigned 24 s 973 ms / signed 26 s 607 ms；1.1.19 为 21.1 s / 17.7 s；1.1.18 为 21.1 s / 17.7 s；1.1.17 为 19 s 512 ms / 15 s 869 ms；1.1.16 为 19 s 882 ms / 15 s 422 ms；1.1.14 及更早日志保留在 `E:\1\tmp\deep-audit-1.1.3\`）。

## 5. 发布自检与验签

```powershell
# 未签名包（允许未签名；不允许 debug）
powershell -NoProfile -File E:\1\github\tools\verify-release.ps1 -Hap <unsigned.hap> -ExpectKernel dual -AllowUnsigned
# 已签名包
powershell -NoProfile -File E:\1\github\tools\verify-release.ps1 -Hap <signed.hap> -ExpectKernel dual

# 手工验签（可选）
& "$DevEco\jbr\bin\java.exe" -jar "$DevEco\sdk\default\openharmony\toolchains\lib\hap-sign-tool.jar" `
  verify-app -inFile <signed.hap> -outCertChain out.cer -outProfile out.p7b
```

自检会核对：必需条目、双内核版本串、配置净化、敏感串、打包卫生（无 `execprobe`/`*.bak`/`sourceMaps.map`）、`debug=false`、仅回环明文、签名状态。本轮两包均 `PASS（0 项警告）`，`verify-app success`。

## 6. ArkTS 静态检查（可选）

```powershell
$cli = 'E:\1\dsh-harmonyos-devkit-main\skills\hmos-arkts-knowledge-retriever\linter-cli\bin\linter-cli.js'
& 'E:\Program Files\Huawei\DevEco Studio\tools\node\node.exe' $cli `
  --input E:\1\github\harmony\Demo\entry\src\main\ets\pages\Index.ets `
  --sdk-path 'E:\Program Files\Huawei\DevEco Studio\sdk\default' --cache-dir E:\1\tmp\linter-cache-r30
```

期望输出 `Lint Check: OK`（0 ERROR；既有 WARN 不阻塞构建）。1.1.14 对 4 个改动 ArkTS 文件（`TailscaleTerminalView.ets`、`TailscaleTools.ets`、`TailscaleTerminal.ets`、`TailscaleTerminalSettings.ets`）逐个跑 `linter-cli`，均 `Lint Check: OK`。

## 7. 真机安装与调试（真机巡检流程）

```powershell
$hdc = 'E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe'
& $hdc list targets                       # 在线设备
& $hdc install -r E:\1\dist\HarmonyOS-sing-box-1.1.17-signed.hap
& $hdc shell aa force-stop com.singuedene.singbox
& $hdc shell aa start -a EntryAbility -b com.singuedene.singbox
& $hdc shell "uitest uiInput keyEvent Home"   # 切后台：触发页面 onPageHide → enterPageHidden（F31-4）；之后再批量 aa start 其它应用加压（F32 链路）
& $hdc shell snapshot_display -f /data/local/tmp/r32.jpeg
& $hdc file recv /data/local/tmp/r32.jpeg E:\1\tmp\r32.jpeg
# 文本输入：清空（keyEvent 2072 2017）后用 uitest uiInput inputText x y <text>
# 看门狗日志：hdc shell "tail -n 20 /data/app/el2/100/base/com.singuedene.singbox/haps/entry/files/watchdog.log"
# 预算/期望/状态：cat …/files/restart-budget-ui.json、vpn-desired.json、ref1nd/vpn-state.json
# 注入内存压力（F31-2 链路）：aa send-memory-level -p <UI进程PID> -l <0|1|2>
# 崩溃/LowMemoryKill 记录：hidumper -e --list com.singuedene.singbox -n 8
```

### 7.1 常用坐标（1080×2340 屏，1.1.10～1.1.14 实测）

| 目标 | 坐标 |
| --- | --- |
| 底部 Tab：仪表 / 日志 / 工具 / 设置 | (150,2200) / (400,2200) / (675,2200) / (940,2200) |
| 仪表：配置卡片行 / 紫色启动按钮 / 红色停止按钮 | (400,590) / (870,1890)（1.1.13 实测，1.1.12 约 910,1900）/ (954,1944)（1.1.13 实测，1.1.12 约 945,1960） |
| 运行态仪表：「调试」卡片（打开内存详情弹层） | (280,1070) |
| 内存详情弹层：底部「关闭」按钮 | (540,1680) |
| 底部 Tab 旧坐标（1.1.10 指南） | 130/410/670/930, y=2180 也可用，1.1.11 实测 y=2200 更稳 |
| 设置子页返回 | (80,210) |
| 设置 → 应用（版本在页面顶部） | (540,406) |
| 设置 → 应用 → 终端配置；浅色配置编辑页 TextArea / 应用 / 取消 | (300,1868)；(1.1.14 一次上滑后入口约 (540,1030))；(540,800) / (550,1555) / (350,1555)；收起键盘按钮 (1000,1530) |
| 日志页：右上「⋮」菜单 / 「隐藏测速」切换文本 / 「暂停刷新·继续刷新」按钮 | (982,210) / (780,335) / (740,220) |
| 配置列表：向下滚动到「订阅管理」 | `swipe 540 1900 540 700 300`，入口约 (540,1928) |
| 订阅链接页：返回 / 模式 Select / 启用·立即更新·删除 | (80,210) / (540,1138) / y≈1310（x 250/540/830） |
| 工具页：网络质量 / STUN / 崩溃报告 / 内存不足报告 / 内存详情 / 电源报告 | (540,560) / (540,780) / (540,1155) / (540,1316) / (540,1477) / (540,1638) |
| 设置 → 核心：浏览 / 清理日志 / 销毁 / 恢复出厂 | (139,1403) / y≈1558 / y≈1714 / y≈1869 |
| 网络质量页：「开始测试」/「取消测试」按钮 | (540,1144) |
| 日志菜单：「保存」行 / 「取消」 | y≈530 / (540,1738) |
| 内核选择弹窗：官方 / reF1nd | (540,1185) / (540,1310) |
| 服务模式弹窗：VPN / 本机代理 | 约 (300,1320) / (790,1320) |
| WARP 弹层：MASQUE 启动 | (540,1730)（bounds [110,1664][970,1795]） |
| 配置列表：「+」/ 删除图标 / 确认删除「删除」 | (978,210) / 配置2行 (938,1570) / (760,1250) |

- 真机截屏/布局 dump 与点击坐标依赖 1080×2340 分辨率与当前页面；弹层打开期间 `uitest dumpLayout` 可能只返回底层树或滞后，操作后以 `snapshot_display` 截图确认。
- 设置子页隐藏底部导航且底部红色停止按钮不可见，停止服务需切回仪表/工具/日志页或 `force-stop`。`hdc install -r` 覆盖安装保留应用数据（包括各内核目录配置与签名身份缓存）。
- 验证本机代理实际出网（可选）：先 `hdc fport tcp:<主机空闲端口> tcp:7890`，再用 `curl.exe -x http://127.0.0.1:<端口> -s -o NUL -w "HTTP=%{http_code} TIME=%{time_total}\n" --max-time 20 https://www.gstatic.com/generate_204`；用完后 `hdc fport rm tcp:<端口>` 清理。
- 设备序列号只用于本地命令，不要写入对外文档或回复。
- 真机验证「恢复出厂」「删除激活订阅」「VPN 失败回退」这类破坏性/注入式路径前，先在测试机/可丢弃数据上评估，不要直接拿存有真实订阅和 WARP 身份的日常机做；本轮这些项未真机执行。

### 7.2 本轮（1.1.20）真机验证步骤（可复现）

1. `hdc install -r E:\1\dist\HarmonyOS-sing-box-1.1.20-signed.hap` 安装 1.1.20 signed；`aa start -b com.singuedene.singbox -a EntryAbility` 后 `hdc shell "tail -n 12 …/files/watchdog.log"` 应看到：
   - `watchdog registered, cycle=7200000ms`、`watchdog chain seeded, next=600000ms`、`watchdog works in system: [4101,4102]`（确认链式任务已登记进系统）；
   - `[ui] vpn extension start accepted (auto=true)`；`cat …/ref1nd/vpn-state.json` 为 `phase=running`。
2. **F34-3 长时任务留痕**：`aa start -b com.huawei.hmos.filemanager -a MainAbility` 把 sing-box 切后台 → 日志出现 `[ui] page hidden: bg watchdog armed`、`[ui] continuous task started (dataTransfer) id=<N>`；5 分钟后应出现 `[ui] continuous task renewed in place (id=<N>)`；若被系统取消会出现 `[ui] continuous task cancelled reason=<code> id=<N> user=<bool>`（reason 4=低速率、12=未更新进度）。
3. **F34-1 链式看门狗实际触发**：切后台并保持 VPN 运行，从 `watchdog chain seeded` 起约 10 分钟（系统可能延后）应出现 `watchdog tick (workId=4102)` 与 `watchdog chain scheduled, category=alive next=600000ms`（若 UI 进程已被杀，则 tick 会直接拉起 VPN，日志出现 `alive: vpn not running, start` / `vpn extension start accepted`）。
4. **F34-2 冷却缩短**：用 `r33b-storm.ps1`（重型应用轮转）加压触发 `:vpn` 被系统回收；冷却步骤应为 `ui restart cooldown 15000ms (step=1)` → `30000ms (step=2)` → `60000ms (step=3)`，不再出现 60000/120000/300000 的旧步进；每次冷却到期应自动 `vpn lost: restart extension` → `vpn extension start accepted`。
5. 稳定运行满 2 分钟后 `cat …/files/restart-budget-ui.json` 应为 `[]`。
6. **不要用 `aa force-stop com.singuedene.singbox` 验收自动重拉**：`aa force-stop` 属系统「用户强停」语义，会连带取消 workScheduler 延迟任务（无 tick，切回 App 秒级恢复）；真机「系统回收/后台崩溃」复现靠批量启动其它应用制造真实内存压力让系统 LowMemoryKill `:vpn` 或 UI 进程（1.1.19 风暴测试已实测 UI 进程也会被回收）。`hdc shell "ps -ef | grep singuedene"` 同时确认 UI 与 `:vpn` 两个进程。

> 1.1.17/1.1.18/1.1.19 的验证记录（1.1.17 冷却退避、1.1.18 懒加载 PSS 对比、1.1.19 预算满冷却到期探测恢复、风暴下 UI 进程也被杀）已写入《四》第 7 节与归档 `E:\1\dist\release-1.1.17\` 等。

## 8. 常见坑（踩过的）

1. **只 build 不带 `buildMode=release`** → debug 包，不是交付物。
2. **签名后忘记还原 `build-profile.json5`** → 签名材料（含口令密文）进入仓库。仓库态必须 `signingConfigs: []`。
3. **签名后还原用了 `git checkout -- build-profile.json5`** → 若当次版本号尚未提交，会连同版本号一起退回上一版；用构建前备份文件还原。
4. **`build-profile.signed.bak.json5` 版本号没同步** → 签出来的包版本号回退（签名构建直接读该文件的 `versionCode/versionName`）。
5. **连续构建**：后一次构建会重写同一输出目录的 `entry-default-unsigned.hap`；取产物后立即复制并写 `.sha256`。修复后重建时，之前所有中间哈希/验签/真机结果都要标作废并以最终包重验。
6. **Node 回归必须设 `ARKTS_TYPESCRIPT`**，否则 `tailscale-test-support.cjs` 找不到 TypeScript 模块。
7. **`hdc` 路径**：`DevEco\sdk\default\openharmony\toolchains\hdc.exe`；`hdc list targets` 为空（`[Empty]`）说明没有真机连接。
8. **官方内核订阅**：官方内核不支持 `providers`，一条订阅必须是静态展开；默认模板下 `📦 sing-box` 断言为 `['🟢 自动-测速','DIRECT']`。若日后改动默认模板 `rawfile/config.json`，注意复核 `audit-subscriptions.cjs` 的「默认模板」行为断言。
9. **shadowsocks 链接解析（1.1.5 / 1.1.7 / 1.1.8）**：链接与 JSON 节点（`sanitizeJsonNode`）共用 `SS_METHODS` 18 项白名单（`normalizeSsMethod`）+ 非 `none` 非空密码 + 2022-blake3 `isValidSs2022Key`（StdEncoding base64、盐长 16/32、chacha 不允许多密钥）。JSON 节点里 `method`/`password` 缺失或非 string 会被跳过；`method` 写回小写。改这段务必跑 `audit-round21.cjs`、`audit-round23.cjs`、`audit-round24.cjs`；**升级内核时先核对 `sing-shadowsocks2` 的 `MethodList` 是否增删**。
10. **VLESS reality / uTLS（1.1.6 / 1.1.7）**：`fp` 走 `UTLS_FINGERPRINTS`（10 项）+ `UTLS_LEGACY_CHROME`（5 个旧别名→`chrome`），reality 缺/错 `fp` 回退 `chrome`；`pbk` 规整为 43 位 base64url，`sid` 要求偶数长度 ≤16 纯 hex；`flow` 走 `normalizeVlessFlow`（仅 `xtls-rprx-vision`，含 `udp443` 别名映射）。改后跑 `audit-round22.cjs` 与 `audit-round23.cjs`。
11. **传输 path（1.1.7 / 1.1.8）**：内核 `badhttp.URLSetPath` 对畸形 `%` 报 `parse path` 拒整份配置；链接与 JSON 节点的 `transport.path` 必须走 `sanitizeTransportPath`。1.1.8 起 JSON 节点的数字/布尔 path 会先转字符串再清理，对象/数组 path 直接丢弃该节点。
12. **JSON 订阅节点（1.1.7 / 1.1.8）**：`KERNEL_NODE_TYPES`（13 项）与 `KERNEL_TRANSPORT_TYPES`（5 项）是官方内核 registry 的镜像；`sanitizeJsonNode` 保持「正常值原样保留、只清会让内核拒整份配置的字段」约定。**字段类型规则（1.1.8）**：布尔字段走 `jsonBoolValue`/`normalizeJsonBoolField`（`"true"/"false"/1/0` 容错，非法回落 false）；`transport.headers` 必须对象且只留标量值转字符串；`transport.host` 数组只留 string；`tls.alpn` 数组只留非空 string；`multiplex` 必须对象/null；`tls.server_name` 必须 string。改后跑 `audit-round23.cjs` 与 `audit-round24.cjs`，并保留「缺 `server`/`server_port` 仍保留」的旧兼容样例。
13. **reF1nd 订阅格式门禁（1.1.7 / 1.1.8）**：`looksLikeProviderNodes` 必须放在 `Subscriptions.ets` 原 import 块末行 `firstInvalidGroupDefault } from '../common/Subscriptions'` **之前**（`audit-round13.cjs` 用源结构正则匹配该行）；`Index.ets` 的 `doAddSubscription`、`updateSubscription` 以及 1.1.8 起的 `ensureProviderFiles` 补下载校验都要调用或遵循同口径。若 reF1nd 内核升级增加新链接 scheme，同步 `PROVIDER_LINK_SCHEMES` 与 `CLASH_PROXY_TYPE_RX`。
14. **`.ovpn` 2 MB 上限（1.1.7）**：`OvpnImport.httpGetText` 用纯 TS `utf8ByteLength(text)` 按 UTF-8 字节判断（不依赖 `@kit.ArkTS`，旧测试 mock 才能过）；不要改回 `text.length`。
15. **OpenVPN `key-direction`（1.1.8）**：VPN Gate `.ovpn` 的密钥在 `<tls-auth>` 内嵌块里，方向由独立 `key-direction 1` 给出；`tlsAuthDir` 必须同时接受 `tls-auth <file> <dir>` 与 `key-direction`，内嵌 `<tls-auth>` 分支才写 `control_wrap.direction`。只写 `direction` 值 `server`/`client`（sing-openvpn `keyDirectionValue("")=-1` 是双向，默认缺省会握手失败）。
16. **OpenVPN 算法名白名单（1.1.8）**：`OVPN_AUTH_DIGESTS`（8 项）、`OVPN_FIXED_CIPHERS`（21 项）、`OVPN_STREAM_CIPHER_BASES`（17 项）逐字对齐 `sing-openvpn/options_validation.go:160-202` 与 `data_codec_stream.go:79`、`data_codec_static.go:275`；字段非空就必须是规范大写名，否则 `NewClient` 报 `must use a canonical OpenVPN digest/cipher name`。升级 `sing-openvpn` 时先核对三张表；改完跑 `audit-ovpn-import.cjs` 与 `audit-round24.cjs`，并用本地 `sing-box check` 验证生成配置（注意本地 exe 版本较旧，源码为准）。
17. **OpenVPN 切词与 `verify-x509-name`（1.1.8）**：指令解析必须走 `splitOvpnDirective()`（支持引号与行内 `#`/`;` 注释），不要退回 `split(/\s+/)`；`verify-x509-name` 第二参数只接受 `subject`/`name`/`name-prefix`，写入 `tls.server_name_type`；省略/非法不写（内核默认 `name`）。
18. **`KernelConfig` 校验与日志注入（1.1.8）**：`validateKernelConfig` 直接抽取编译（`audit-round18.cjs`），函数体不要引用它外部的依赖（保持只用内建 JSON/Array/String/typeof）；`proxyOnlyConfig`/`withKernelLog` 用 `configRecord()` 做对象守卫，**ArkTS 严格模式下给原始值（number/string）赋属性会抛 TypeError**——任何 `JSON.parse` 结果都要先判 `typeof === 'object'` 且非 null/非数组。`withKernelLog` 只复用真正的 log 对象，非法形态替换为 `{}`；改后跑 `audit-kernelconfig.cjs`、`audit-round18.cjs`、`audit-round24.cjs`。
19. **自动补下载 provider（1.1.8）**：`ensureProviderFiles` 写盘前必须按模式校验（full 的 `completeSubscriptionConfig(dl.content, true)` 对非 `{` 内容返回 `''` 而不是抛错，调用方必须判空串再抛；官方节点模式 `parseNodeLinks` 非空；reF1nd 节点模式 `parseNodeLinks` 或 `looksLikeProviderNodes` 为真）。校验必须在 `writeProviderFile` 之前，否则错误页会被写盘。
20. **WARP MASQUE 启动必须走 `startWarpMasqueService()`（1.1.9 / F25-1）**：`finishWarpMasque` 的两条分支（延迟重启 / 立即启动）都只能调 `startWarpMasqueService()`，**不要**恢复硬编码 `startVpn()`。helper 按 `localProxyOnly` 分流：本机代理 → `startLocalKernel()`；否则 → `startVpn()`；随后统一 `watchMasqueTunnel()`。WARP 配置自带 `mixed 127.0.0.1:7890` + `wireguard` endpoint + `route.final='warp'`，两种模式都可原样运行；若未来改 WARP 配置生成，必须保留 mixed 入站。回归：`audit-round25.cjs`。
21. **本机代理 MASQUE 自检用 `proxyFetch`，不能 `api.testDelay('warp')`（1.1.9 / F25-2）**：sing-box Clash API 的 `/proxies` 列表会合并 `endpoint.Endpoints()`（UI 能看到 `warp`），但 `/proxies/{name}` 路由只查 `outbound.Outbound(name)`，对 endpoint 的 `delay` 请求必然 404 误判。本机模式用 `proxyFetch('https://www.gstatic.com/generate_204', 10000)`——`proxyOptions()` 在 `!vpnOn` 时设置 `usingProxy = 127.0.0.1:7890`，走 mixed 入站真实出网；2xx 即通，异常/超时返回 -1。`watchMasqueTunnel` 守卫为 `if (!this.vpnOn && !(this.localProxyOnly && this.running)) return;`，VPN 分支保持读 `proxies.json`/`traffic.json`。改后跑 `audit-round25.cjs`。
22. **ArkUI Builder 参数不要传动态状态值或方法调用结果（1.1.9 / 1.1.10 / 1.1.11）**：`ToolRowAction(..., this.warpToolHint())`、`SubValueRow('更新来源', this.updateSource)`、`DetailRow('内核', this.memLine(...))` 这类写法，ArkUI 编译期收集不到方法内部/参数里的 `@State` 依赖。应在 `@Builder` 的 UI 表达式里**直接读取** `@State`：1.1.10 的 `LiveValueRow`（应用/核心/服务 13 行）与 1.1.11 的 `LiveDetailRow`（内存详情弹层 11 行）都是这个模式。**不要再往 `@Builder` 里传 `this.xxx ? ... : ...` 或方法求值结果**；新增动态行时增加 `kind` 并在 `Text(...)` 里直接写 `this.xxx`，同时更新对应 `audit-roundNN.cjs` 的状态/调用计数断言。
23. **切换内核已改为立即生效，必须同步重载目录作用域数据（1.1.10 / F26-1）**：官方与 reF1nd 各有独立数据目录与 `ui-settings.json`；`applyKernel()` 切完后重载 `refreshConfigs`、`subs`、`subUsage*`、`subAutoTried`、`activeBeforeSub`、`loadNodeServers`、`loadDash`、`kernelLogLevel`，并作废旧质量测试；`openConfigList()` 每次都从 `ctxDir()` 重读订阅账本。**若以后在 `applyKernel` 里新增目录作用域字段，务必在切换时重载/复位，并加进 `audit-round26.cjs`**。
24. **reF1nd VPN 扩展日志 `fswatch ... permission denied` 非阻塞（1.1.9/1.1.11 真机观察）**：`ERROR provider: watch provider files: fswatch: watch .../ref1nd/providers: permission denied`、`ERROR router: watch rule-set files ... permission denied` 出现在 VPN 扩展进程启动日志，随后仍打印 `tun: started`、`sing-box started` 且服务可用、流量可转发。真机核对目录本身 `drwxrwxrwx` 且属主为应用 uid；这是 reF1nd 内核在 HarmonyOS 扩展进程的 fswatch/SELinux 权限边界，不是配置错误，本轮未改 native；排查时不要误判为启动失败，除非同时出现启动失败或路由异常。
25. **真机坐标与弹层 dump 滞后（1.1.9 / 1.1.10 / 1.1.11 真机排查）**：`uitest dumpLayout` 在弹层/动画期间可能返回旧树或底层树，操作后以 `snapshot_display` 截图确认；设置子页隐藏底部导航且底部红色停止按钮不可见，停止服务需切回仪表/工具/日志页或 `force-stop`。`hdc install -r` 覆盖安装保留应用数据。1.1.11 实测底部 Tab y=2200，调试卡片 (280,1070)，内存弹层关闭 (540,1680)，内存详情页内滚动对齐、WARP 弹层 `MASQUE 启动` (540,1730)。
26. **WARP MASQUE 在本机代理下的「未连通」告警**：25 秒自检失败时 `warpTunnelOk=false`，工具页显示「未连通（可能 UDP 限速）」，toast 提示可切回普通节点；这属于真实网络对 UDP 443/QUIC 限速的反馈，不是程序崩溃。
27. **WARP 一键出站会把新生成的 `WARP MASQUE` 配置设为激活配置（1.1.10 真机复验）**：这是工具设计行为，不是 bug。测试/使用完想回到原订阅，需要到配置列表点「订阅」切回激活；`WARP MASQUE.json` 会留在 reF1nd 工作目录，若不想要可手动删除该本地配置（不影响订阅配置）。
28. **`stopVpn` 回调守卫必须包含新服务状态（1.1.10 / F26-4）**：`vpnSession` 只在 VPN 启停时递增，本机代理/WARP 启动只递增 `kernelSession`。`stopVpn` 的 then/catch 两处守卫都必须是 `session !== this.vpnSession || this.running || this.starting || this.vpnStarting || this.vpnOn`。
29. **VPN 自动回退必须同时切模式（1.1.10 / F26-3）**：`startVpn(auto, fallback)` 自动启动失败回退时只能调用 `fallbackToLocalProxy(reason)`（先 `localProxyOnly=true` → `saveUiSettings()` → toast → `startLocalKernel()`），不要直接 `startLocalKernel()`；手动启动失败不走该 helper。
30. **异步轮询/测试不能只用一个布尔量兼作取消标志（1.1.10 / F26-5）**：`runQualityPage` 用独立世代号 `qRunSeq`（`(this.qRunSeq ?? 0) + 1`，`?? 0` 兼容测试桩），每个 `await` 后、循环条件、汇总前、`catch`、`finally` 都校验 `this.qRunSeq === seq`；`finally` 只清当前世代的 `qRunning`。新增类似长异步任务照此加独立版本号。
31. **`loadUiSettings` 前要 `resetUiSettingsDefaults()`，`remoteJson` 只信数组（1.1.10 / F26-7）**：`loadUiSettings()` 先复位默认值再读文件，缺失/损坏/顶层非对象不会沿用上一个内核目录的设置；`remoteJson` 逐项跳过非对象、`address` 为空、`name` 空用地址、`token` 转字符串；`activeConfig` 兜底优先真实存在的 `config.json` 否则首项。`loadUiSettings` 依赖 `refreshConfigs()` 已先执行，新增调用点前先刷新配置列表。
32. **恢复出厂复位项统一走 `resetUiSettingsDefaults()`（1.1.10 / F26-6）**：`doFactoryReset()` 里 UI 设置复位直接调用 `resetUiSettingsDefaults()`（含 `localProxyOnly=false`），并显式清 `activeBeforeSub/subUsage*/kernelLogLevel/subAutoTried/subAutoCheckAt/modeChangedAt`、递增 `qRunSeq` 复位质量测试。恢复出厂会清空两套内核目录与根目录运行状态，真机验收请用可丢弃数据的设备/先备份。
33. **`confirmDelete` 删除订阅要与 `removeSubscription` 对齐回退 `activeBeforeSub`（1.1.10 / F26-7）**：配置列表删除订阅分支先记录 `wasActive/back=activeBeforeSub`，`refreshConfigs()` 后若删的是激活配置且 `back` 仍在新配置列表则切回 `back` 并清 `activeBeforeSub`，再 `saveUiSettings()`；`createConfig()` 开头复位 `subMode='nodes'`。`tools/audit-round25.cjs` 的 V25-3 匹配 `LiveValueRow('服务模式'`，改服务模式行时同步该断言。
34. **`MemoryDetail` 动态行也必须直读 `@State`（1.1.11 / F27-1）**：弹层每条动态值都调用 `LiveDetailRow(label, kind)`，由 `kind` 分支在 `Text(...)` 内直接读 `sysTotalMB/sysUsedMB/.../memMB/kernelPssMB/appRssMB/appPssMB/heapMB/goroutineText()/vpnOn`；不要把值算好再传给 `DetailRow(label, value)`（那是给 `ConnDetailPanel` 固定快照用的）。新增内存行时同步 `LiveDetailRow`、`MemoryDetail` 调用与 `audit-round27.cjs` 断言的 5 组调用/13 个状态。
35. **停止态内存字段要清、async 回调要守卫（1.1.11 / F27-2）**：`MemTopPage` 的 PSS/RSS 在 `!(running || vpnOn || starting)` 时显示「未运行」；内核 RSS 用 `memMB`（不是 `appRssMB`）；`tick()` 停止分支与 `stopKernel()` finally 清 `kernelPssMB/appPssMB/appRssMB`；`loadMemoryInfo()` 异步回调先判 `disposed || (!running && !vpnOn)`，本机同进程只在 `!vpnOn && running` 时把 app 内存复制到 `memMB/kernelPssMB`。页面 Scroll 要加 `.align(Alignment.Top)`，否则单卡片/单页会垂直居中。
36. **「隐藏测速」要同时过滤 DNS 与 mixed 入站探针行，保存计数用 `allLogLines`（1.1.11 / F27-3）**：`isProbeLog()` 除原先 `generate_204`/`outbound connection to www.gstatic.com|www.google.com`/`urltest[`，还必须过滤 `dns:` 与 `mixed[mixed-in]:` 中带 `www.gstatic.com`/`www.google.com` 的行；只过滤 DNS 时真机仍会看到 `mixed[mixed-in]: → www.gstatic.com:443`。日志菜单「保存」必须显示 `this.allLogLines.length`，与 `saveLog()` 导出完整原文一致；列表仍可只显示过滤后的 `logLines`。真机复核时用隐藏测速开/关行数对比（1.1.11：41/49 ↔ 49/49，差 8 行 gstatic DNS）验证。
37. **单页 Scroll 顶对齐（1.1.11 / F27-4）**：`SubscriptionsPage()` 与 `MemTopPage()` 的 `Scroll` 均加 `.align(Alignment.Top)`；后续新增单列表页/详情页若内容可能少于视口，也要加，否则 ArkUI 默认垂直居中，单条数据会悬在屏幕中部。
38. **`exportFile()` 分块回退失败必须抛错进入统一清理（1.1.11 / F27-5）**：`copyFileSync` 失败后分块循环按 `offset >= size` 得到 `wrote`；若 `!wrote`，必须 `throw new Error('导出未完成')`，外层 `catch` 在 `targetTouched && targetUri.length > 0` 时 `unlinkSync(targetUri)` 并 toast「导出失败」，避免留下半截文件；成功 toast 用最终分片 `parts[parts.length - 1]`。`audit-round27.cjs` 用 `lastIndexOf('} catch (e) {')` 取外层 catch，别取到内部 `copyFileSync` 的小 catch。
39. **`onAppear` 初始化顺序（1.1.11 / F27-6）**：保持 `refreshConfigs()` → `subs = loadSubscriptions(ctxDir())` → `loadUiSettings()` → `loadNodeServers()` → `loadDash()`。`loadUiSettings()` 的 `activeConfig` 兜底依赖 `listConfigs()`（所以 `refreshConfigs` 必须在前），而节点表/仪表依赖恢复后的 `activeConfig`（所以 `loadUiSettings` 必须在 `loadNodeServers`/`loadDash` 前）。新增 onAppear 逻辑时不要把这三者顺序打乱。
40. **静态回归提取 `@Builder` 方法要注意调用点与 CRLF（1.1.11 / `audit-round27.cjs` 踩坑）**：`methodBody(idx, 'MemoryDetail()')` 会先命中 `build()` 里的 `this.MemoryDetail()` 调用，且 Windows CRLF 下 `'@Builder\n  X()'` 匹配不到；应用 `'  MemoryDetail() {'`（两空格前缀 + 左花括号）定位定义。另 `exportFile` 内部有 `copyFileSync` 的 `catch (e)`，外层 catch 用 `lastIndexOf('} catch (e) {')`。
41. **页面文案必须与真实能力一致，不要保留“假开关/未来承诺”（1.1.12 / F28-1～F28-5）**：`MemReportPage`/`PowerReportPage` 目前只有偏好字段（`memLimit`/`powerReport`），无报告采集/内存限制下发接口；文案必须写「暂未接入」「仅保存偏好」，不要再出现「您也可以手动触发收集报告」「每次运行服务都会保存一份报告」。`AppPage` 的 `notifications` 只控制 Tailscale 通知（`TailscaleNotificationPreferences.ets`），`notifySpeed` 无运行时消费；`updateSource/updateChannel/ghToken/autoCheckUpdate` 无在线更新实现。以后接入某项真实能力时，再同时更新实现、文案和 `audit-round28.cjs` 对应断言。
42. **toggle key 不要用业务字段做兜底（1.1.12 / F28-6）**：`toggleValue()` / `setToggle()` 必须保留显式 `'power'` 分支；未知 key 读取返回 `false`、写入直接 `return` 不调用 `saveUiSettings()`。不要恢复 `else { this.powerReport = v; }` 兜底，否则新增/拼错 key 会静默改写电源报告偏好。
43. **`SubPage()` 不要用 `else` 兜底到某个业务页（1.1.12 / F28-7）**：电源报告必须是显式 `else if (this.subPage === 'power')`；新增子页时在 `openSubPage` 校验列表、`subPageTitle()`、`SubPage()` 三处同步，未知 `subPage` 不显示错误页面。
44. **删除不可达浮层时同步清理全部入口（1.1.12 / F28-8）**：旧 `Service()` 浮层依赖 `showService`/`SettingRow(action=1)`/`SwitchDot(6)`/`switchValue(6)`/`flipSwitch(6)`，实际无入口且「启动服务会自动开启系统代理」与本机代理模式冲突，已整组删除；`Settings → 服务` 走 `SubPage('service')`，不要再把旧浮层接回来。检查死代码可用 `grep showService`、`grep 'SwitchDot(6)'`、`grep '  Service() {'` 应无输出。
45. **分享记录上限守卫不要写 `MAX - 1`（1.1.13 / F29-1）**：`TaildropShareAbility.ets` 的循环在压入 `uris` 之前判断，`SHARED_MAX_RECORDS = 100` 时必须是 `if (uris.length >= SHARED_MAX_RECORDS)`；写成 `>= SHARED_MAX_RECORDS - 1` 会在第 100 项前提前 break，最多只保留 99 项。改后跑 `audit-round29.cjs` F29-1。
46. **`seen` 记账前先做“是否值得通知”的门控（1.1.13 / F29-2）**：`TailscaleNotifications.job()` 的 SSH 退出通知必须先判断 `isUiBackground(root)`，再调用 `this.changed(job.ID + '-exit', 'done')`；若先 `changed()`，前台结束时会把 `seen` 记成 `done`，之后切后台 `changed()` 恒 false，退出提醒永久丢失。Taildrop 错误正文把 `Cancelled` 映射为「已取消」。
47. **Tailscale 通知撤回分两种生命周期（1.1.13 / F29-3）**：`cancelSeen()` 用于服务不可用/`tick()` 撤回本实例发布的通知；`stop(clearNotifications=false)` 默认只清 timer/seen，只有 `clearNotifications=true` 才逐个 `notificationManager.cancel(...).catch(() => {})`。`VpnExtAbility.onDestroy()` 必须 `stop(true)`（VPN 扩展销毁撤通知），`EntryAbility.onDestroy()` 保持 `stop()`（UI 进程销毁不撤后台通知）。改后跑 `audit-round29.cjs` F29-3。
48. **TailscaleTools 轮询失败要保留页面、区分错误字段（1.1.13 / F29-4、F29-5）**：`refresh()` 的 `catch` 不要清空 `endpoints/jobs/showDetails/pageMode`，只把 `error` 设为真实 `message`（空消息回退「正在读取端点状态…」）；不可用分支与 generation 切换要复位 `pageMode/peerID/choosingExit/pingJobID/pingTag/transferError/inboxError`。收件箱读取错误写 `@State inboxError`（不要写 `transferError`），UI 显示 `transferError || inboxError`；`inbox-read` 必须带 `(this.endpoint()?.UnreadFileCount ?? 0) > 0` 未读门控，否则 1.5 s 轮询会持续重复 IPC。改后跑 `audit-round29.cjs` F29-4/F29-5 与 `test-tailscale-boundaries.cjs`。
49. **TailscaleTools 的 1.5 s 轮询只在运行中启动（1.1.13 / F29-6）**：用 `startTimer()/stopTimer()` 统一管理（`stopTimer()` 把 `timer` 置 -1，防重复 start）；`aboutToAppear` 只在 `this.running` 时启动，`aboutToDisappear` 停止，`serviceChanged` 按 `running` 双分支启停。服务未运行时 `refresh()` 会直接返回，不启动定时器避免空转。
50. **终端配置导入/应用都剥 UTF-8 BOM（1.1.13 / F29-8）**：`TailscaleTerminalSettings.ets` 在 `TextDecoder.decodeToString(data)` 后和 `applyConfig()` 写入偏好前都要 `.replace(/^\uFEFF/, '')`，否则 Windows 保存的 `key=value` 首行 key 会带 BOM 被判不支持。终端 `copy()` 对非 string/空串 toast「没有选中内容」，`paste()` 对非 string/空串 toast「剪贴板没有文本」并 return，不要向 WebView 注入空粘贴。
51. **日志页只在暂停 UI 刷新，按钮文案别写“停止日志”（1.1.13 / F29-7）**：`toggleLogPause()` 只切换 `logPaused`，内核日志和导出不受影响；按钮固定用 `this.logPaused ? '继续刷新' : '暂停刷新'`，toast「已暂停日志刷新 / 已继续刷新日志」，避免“停止日志”误导。
52. **新增版本号断言时同步历史脚本（1.1.13 / 1.1.14 / 1.1.16 / 1.1.17 / 1.1.20）**：`audit-round26/27/28/29/30/31/32/33/33b/34.cjs` 的版本断言都固定写当前版本（1.1.20 / 1000030）；下次升版时十处一起改，且 `audit-round25.cjs` 只校验三处同步、不需要改版本号。
53. **终端视图轮询定时器只在 `active && ready` 后启动（1.1.14 / F30-1）**：`TailscaleTerminalView.aboutToAppear()` 不要无条件 `setInterval`；`bridge.onReady` 必须 `this.ready = true; this.configure(); this.resumePolling();`。旧实现在 ready 前切走（清 timer）再切回（`resumePolling` 因 ready=false 直接返回），onReady 只 poll 一次，输出从此停更；改后跑 `audit-round30.cjs` F30-1。
54. **TailscaleTools 追加新 SSH job 前按 ID 去重（1.1.14 / F30-2）**：`connectSSH()` 的 `ssh-start` 在途期间 1.5 s 轮询可能已把同一 job 放进 `this.jobs`；必须 `if (!this.jobs.some((item: TailscaleJob) => item.ID === createdJob.ID)) { this.jobs = this.jobs.concat([createdJob]); }`，否则 `ForEach` 重复 key 可能出现重复会话/终端视图。
55. **异步补偿取消固定使用发起时 client（1.1.14 / F30-3）**：`startPing()`、`connectSSH()` 在 `await` 前冻结 `const client: TailscaleClient = this.client;`，`sendFiles()` 的 `onCreated` 用 `contextClient(context)` 捕获的 client；后续 `job-cancel/job-dismiss` 都用它。否则 `serviceChanged` 替换 `this.client` 后，取消请求发到新目录，旧服务留下孤儿任务。`sendFiles()` 的 catch 与成功收尾也要 `if (this.isCurrent(context))` 守卫，避免旧错误/旧清理污染新页面。
56. **`copyTerminalPreferences` 必须深拷贝数组（1.1.14 / F30-4）**：`fonts` 逐项 push，`remembered` 每条新建 `{ id, username, terminalType, quick }`，不要直接赋引用；否则修改副本会反向改原偏好。
57. **终端设置保存失败要回滚到磁盘值（1.1.14 / F30-5）**：主题点选/字号/字体导入都是先改 `this.preferences` 再 `save()`；`save()` 的 `catch` 必须先 `this.preferences = loadTerminalPreferences(this.directory);` 再 toast，避免界面显示未落盘值。改后跑 `audit-round30.cjs` F30-5。
58. **终端会话选择不能依赖 `activeSessionID || first`（1.1.14 / F30-6）**：新增 `ensureActiveSession()`，在 `refresh()` 更新 `jobs` 后、`serviceChanged()`（清空 `activeSessionID`）、`openRequested()` 通知打开、从 settings 返回以及“SSH 会话”入口都调用；否则服务重启/会话消失后旧 ID 阻止回退，所有终端视图 Hidden，终端区空白。注意 `sessions()` 只返回 `Kind === 'ssh'` 的 job。
59. **循环 workScheduler 任务最小间隔是系统强制的（1.1.15 / F31-1）**：`isRepeat:true` 的任务系统强制间隔 ≥ 2 小时，传小值不保证执行；想要更密的看护必须用「循环任务兜底 + 一次性任务自调度」的组合（链式任务 workId 4102），不要试图改小 `WATCHDOG_CYCLE_MS`。改后跑 `audit-round31.cjs` F31-1 组。
60. **链式任务必须注册即播种；`earliestStartTime` 是相对延迟毫秒数，不是绝对时间戳（1.1.15 / F31-3；1.1.20 / F34-1 根治）**：循环任务首个触发时点由系统决定（12-23 实测 11:49:17Z 注册 → 12:29:00Z 才首次 tick，约 40 分钟，且此后长期不再触发），只靠 `onWorkStart` 播种会在「注册后、首次 tick 前」留空窗，所以 `registerWatchdog()` 必须在注册循环任务后立即 `startWork(buildChainWorkInfo(dir, bundleName, WATCHDOG_CHAIN_SEED_MS))`。**旧实现传 `Date.now() + intervalMs`（约 1.8e12 ms）是 1.1.17 及以前链式任务永不触发的根因**：SDK 文档定义 `earliestStartTime` 为「Interval between the initial execution time and the request time for a task, in milliseconds」，即相对请求时刻的延迟，传绝对时间戳等于排到约 57 年后（真机 `watchdog.log` 只有 seeded/scheduled、从无 `workId=4102` 的 tick）。1.1.20 起 `WatchdogWork.buildChainWorkInfo(dir, bundle, delayMs)` 只接收相对延迟：播种传 `WATCHDOG_CHAIN_SEED_MS`（600000），`WatchdogExtension.scheduleNext()` 传 `intervalMs`；注册后调 `workScheduler.obtainAllWorks()` 把系统侧登记的 workId 落盘为 `watchdog works in system: [4101,4102]`。即使修好，系统仍可能延后一次性任务（省电/繁忙），所以秒级看护仍由 F31-4 界面进程后台 tick 承担，链式任务是「UI 进程也被杀」时最后的兜底。
61. **`aa force-stop` 会连带取消 workScheduler 延迟任务（1.1.15 真机实测）**：强停后链式/循环任务都不会再触发（等价 Android force-stop 清 JobScheduler）；这是系统「用户强停」语义，不要当成看门狗失效。真机模拟「系统回收/后台崩溃」需要用进程级 kill（`hdc shell kill -9`），但非 root 设备（`hdc smode` 报 `Cannot set root run mode in undebuggable version`）无权限杀应用进程——测试方案要提前想清楚，不要在这一步空转。
62. **内存压力减载只响应后台级别（1.1.15 / F31-2）**：`handleMemPressure()` 门控 `level >= 4`（BACKGROUND_MODERATE 及以上），前台低级别不清缓存——用户可能正在看日志/预览。`aa send-memory-level` 只支持 `-l 0|1|2`（Moderate/Low/Critical），后台级别（4～6）没有 hdc 注入入口；不过真机上系统会**自然下发** level=4（切后台一段时间后），1.1.15 / 1.1.16 均实测到 `[ui] memory pressure trim done (level=4, logLines=…)`。linter 会对 `MEMORY_LEVEL_BACKGROUND_*` 报 `since SDK 24` WARN，compatibleSdkVersion=26 真实构建无碍。
63. **`checkAndHeal` 的判定必须区分「心跳年龄」与「失败年龄」（沿用 1.1.9，链式任务加重了正确性要求）**：failed 期间扩展每 2 秒仍在写心跳（`ts` 永远新鲜），判断失败是否新鲜必须看 `since`（进入 failed 的时刻）而不是 `ts`；`vpn-state.json` 在内核子目录 `<filesDir>/<ref1nd|official>/vpn-state.json`，不在 filesDir 根——读错路径会把健康隧道当成已死，每拍都白重拉一次（链式任务下每 10 分钟一次，浪费且可能打断隧道）。
64. **切后台时不能清 `timerId`（1.1.16 / F31-4，本轮最重要）**：`onPageHide()` 里调 `stopUiPolls()`（`clearInterval(timerId)` + `renderGate.pause()`）会让 500ms 主定时器消失，`tick()` 里 `if (!this.renderGate.active ...) { syncVpnState(); ... }` 的后台看护分支**永远不可达** → 界面进程还活着也没有任何心跳判活，VPN 扩展被 LowMemoryKill 后只能等用户切回 App（`onPageShow → resumeUiPolls`）才重拉。正确做法：`onPageHide` 只 `renderGate.pause()`（+ 清 `netCheckTimer/netCheckTimer2` + 重置 `bgWatchSeq`/`bgRecoverSeq`），**保留定时器**；回调门禁 1.1.16 为 `if (this.renderGate.active || this.vpnOn) this.tick();`，1.1.17 起扩为 `if (this.renderGate.active || this.vpnDesiredOrOn()) this.tick();`（见坑 71）。判断「后台 tick 到底跑没跑」看 `watchdog.log` 里有没有 `[ui] bg watch alive` —— 1.1.15 及以前从 12-18 起一条都没有，1.1.16 起切后台 30 秒内必出。改后跑 `audit-round31.cjs` F31-4 组与 `audit-round32.cjs` F32-3。
65. **`onPageShow` 必须先 `renderGate.resume()` 再 `resumeUiPolls()`（1.1.16 / F31-4）**：F31-4 后主定时器在 `onPageHide` 后仍然存在，`resumeUiPolls()` 开头 `if (this.disposed || this.timerId >= 0 || !this.layoutReady) return;` 会直接早退 → 如果只在 `resumeUiPolls()` 里恢复渲染门，回前台后界面永远停在后台分支不再刷新。`onPageShow` 必须写成 `this.renderGate.resume(); this.resumeUiPolls();`（`renderGate.resume()` 自身幂等）。
66. **后台自愈链路上的 `toast()` 必须吞异常（1.1.16 / F31-4）**：`syncVpnState → applyVpnPhase / handleVpnLost` 在后台会被定时器每 500ms 调用，里面多处 `toast(...)`（`promptAction.showToast`）在页面隐藏/应用后台时可能抛错；异常冒泡进 `setInterval` 回调会打断整条自愈链路（甚至引起崩溃）。`common/ClashApi.ets` 的 `toast()` 已包 `try/catch`；新增后台路径上的提示时不要绕过它直接调 `promptAction.showToast`。
67. **`enterPageHidden()` 必须幂等（1.1.16 / F31-4 真机实测）**：真机上切后台后系统可能再派发一次 `onPageHide`（1.1.16 实测 13:05:53Z 在已后台状态又收到一次，随后紧跟 `memory pressure level=3`）。`enterPageHidden()` 里清计时器前判 `>= 0`、`renderGate.pause()` 可重入、`bgWatchSeq = 0` 重新计时，所以重复派发只是多一条 `page hidden: bg watchdog armed` 日志并重新从 0 数 60 拍，不会泄漏定时器。
68. **连试到上限不是「永久放弃」，而是「冷却退避后再试」（1.1.17 / F32-1，本轮最重要）**：旧 `handleVpnLost()` 在 `vpnRestartCount >= 3 || !vpnRestartAllowed()` 时 `vpnOn=false` + 「已暂停自动重连」——后台 tick 门禁变假、VPN 一直关着；真机后台多应用运行时 2 分钟内 `:vpn` 被 LowMemoryKill 4 次即踩中（前 3 次都自动拉起成功）。现在：冷却 `vpnCooldownStep` 1→2→3（60s/120s/300s，之后维 300s），`vpnCooldownUntil = now + cooldownMs`，**保持 `vpnOn=true`** 让后台 tick 继续判活，`vpnRestartCount=0`、`vpnLostCount=0`，到期由 `syncVpnState → handleVpnLost` 自动重试（仍受持久化预算 `consumeRestartBudget(dir,'ui',600000,5,true)` 约束）。`handleVpnLost()` 顶部 `if (now < this.vpnCooldownUntil) return;` 让冷却期静默。复位点两处：`applyVpnPhase` 稳定 RUNNING 满 2 分钟 + `startVpn` 手动启动（`if (!auto)`）。不要把冷却分支改回 `vpnOn=false`，也不要删掉 `vpnCooldownUntil` 守卫（会每拍刷日志/重复 stop）。改后跑 `audit-round32.cjs` F32-1 组。
69. **重连/启动日志别省（1.1.17 / F32-1）**：旧代码正常重连路径无日志，1.1.16 复现时前 3 次重拉只能靠 `restart-budget-ui.json` 与 `vpn-state.json` `since` 反推。现在有 `vpn lost: restart extension (count=N, lostCount=M)`、`vpn extension start accepted (auto=…)`、`vpn extension start failed (auto=…): …`、`ui restart cooldown …ms (step=N)…`。`lostCount` 在冷却期每拍累计（60 秒冷却后会看到 `lostCount=114` 这类大数），是正常现象，不是错误。
70. **`onPageShow` 必须踢一下恢复链路（1.1.17 / F32-2）**：`restoreVpnState()` 只在根 `.onAppear` 调一次；页面不销毁时切回前台只走 `onPageShow`。`onPageShowVpnKick()`：① `vpnCooldownUntil > 0` → 清冷却 + `vpnLostCount=0` + 记 `page show: clear restart cooldown, retry vpn now`（下一拍 tick 立刻重试，不等冷却）；② `!vpnOn && !running && !starting && !resumePending && isVpnDesired(filesRoot())` → 记 `page show: vpn desired but off, restore vpn` + `restoreVpnState()`。改 `onPageShow` 顺序时保持 `renderGate.resume() → resumeUiPolls() → onPageShowVpnKick()`；`audit-round31.cjs` F31-4b 的桩需要同步加 `onPageShowVpnKick() { kickCalls++; }`。改后跑 `audit-round32.cjs` F32-2a 与 `audit-round31.cjs` F31-4b。
71. **后台门禁不能只看 `vpnOn`（1.1.17 / F32-3）**：`vpnOn=false` 但 `vpn-desired.json=true`（启动落空 / 旧放弃态）时，旧门禁 `renderGate.active || vpnOn` 让 500ms 定时器空转、不进 `tick()`，后台没有任何恢复入口。现在门禁为 `renderGate.active || this.vpnDesiredOrOn()`（`vpnOn || vpnStarting || starting || isVpnDesired(filesRoot())`，读盘 try/catch 回落 false）；`tick()` 后台分支在 `vpnOn` 为假时每 30 拍（约 15 秒）`restoreVpnState()` 一次并记 `bg watch: vpn desired but off, try restore`；`enterPageHidden()` 与 `vpnOn` 分支复位 `bgRecoverSeq`。改门禁时同步更新 `audit-round31.cjs` F31-4a 的 `cbAllowsBgTick` 与 `audit-round32.cjs` F32-3。
72. **真机复现「系统后台回收 `:vpn`」的方法（1.1.17 实测有效）**：设备无 kill 权限，不要用 `aa force-stop`。做法：把 sing-box 切后台（`uitest uiInput keyEvent Home`）→ 循环 `hdc shell "aa start -b <bundle> -a <ability>"` 批量启动本机已安装的大型应用（高德/阅读/酷安/设置/12306/BOSS 直聘/音乐/同花顺/出境易/浏览器/相机/文件管理/日历/时钟等，详见《二》4.1），每轮后 `tail -n 3 …/watchdog.log` 并 `ps -ef | grep singuedene` 看 `:vpn` 是否消失；系统约 1～3 轮就会 LowMemoryKill `:vpn`。判断某次是否真的被系统回收：日志出现 `vpn lost: restart extension (count=…)` 或冷却日志；只看 `watchdog.log` 时注意 1.1.16 及以前重拉无日志，要同时看 `restart-budget-ui.json` 和 `vpn-state.json` 的 `since`。`hidumper -e --list com.singuedene.singbox -n 8` 可查到 `com.singuedene.singbox:vpn` 的 LowMemoryKill 记录。
73. **`earliestStartTime` 用绝对值 = 链式看门狗名存实亡（1.1.20 / F34-1，本轮最重要）**：`workScheduler.WorkInfo.earliestStartTime` 的 SDK 语义是相对请求时刻的延迟毫秒数（API 22 文档原文：Interval between the initial execution time and the request time for a task, in milliseconds），不是 Unix 时间戳。旧代码 `Date.now() + WATCHDOG_CHAIN_SEED_MS` / `Date.now() + intervalMs` 让系统把首次执行排到约 57 年后：日志里每次启动都有 `watchdog chain seeded, next=600000ms`，但 `workId=4102` 的 `watchdog tick` 一条都没有；12:29 唯一一次循环任务 4101 tick 后 `watchdog chain scheduled, category=alive next=600000ms` 也再无下文。1.1.20 起统一传相对延迟（`WatchdogWork.buildChainWorkInfo(dir, bundle, delayMs)`；播种传 `WATCHDOG_CHAIN_SEED_MS`，`scheduleNext` 传 `intervalMs`），并在注册后 `obtainAllWorks()` 记 `watchdog works in system: [4101,4102]`。改后跑 `audit-round31.cjs` F31-1 组与 `audit-round34.cjs` F34-1a/1b（后者含「不再出现 Date.now() + WATCHDOG_CHAIN_SEED_MS / Date.now() + intervalMs」反断言）。
74. **UI 进程也会被系统 LowMemoryKill，冷却别设到 300 秒（1.1.20 / F34-2）**：1.1.19 风暴测试（1.1.19 包）里 14:48:17 `:vpn` 被杀 → 14:48:22 进入 `ui restart cooldown 300000ms (step=3)` → 14:51:15 UI 进程也被系统回收（`watchdog.log` 最后一条 `bg watch alive`，之后 `ps` 无任何 singuedene 进程、`vpn-state.json` 停在 14:48:17、`vpn-desired.json` 仍 `on:true`）。此时没有任何 JS 看门狗存活，恢复只能靠 workScheduler（旧版链式任务因坑 73 永不触发）或用户切回 App（`onPageShow → restoreVpnState`）—— 正是「后台多开 → VPN 关闭 → 切换软件后才自动拉起」。1.1.20 把 `handleVpnLost()` 与 `restoreVpnState()` 的冷却步进都从 60s→120s→300s 缩短为 **15s→30s→60s**（step 仍 cap 3），并在 1.1.19 探测重连（`vpnProbePending` / 冷却到期 probeRetry 放行一次、不扣预算）基础上保留 step 复位点（稳定 RUNNING 2 分钟 / 手动启动）。改后跑 `audit-round32.cjs` F32-1 组、`audit-round33b.cjs` B33B-2/B33B-3 与 `audit-round34.cjs` F34-2（同时改 `audit-round31.cjs` 等历史版本断言）。
75. **长时任务（continuousTask）生命周期要落 watchdog.log（1.1.20 / F34-3）**：此前 `EntryAbility` 里 `startBackgroundRunning / updateBackgroundRunning / stopBackgroundRunning / cancel 回调 / reconcile` 只写 hilog，真机 hilog 缓冲约 1～2 分钟即被刷掉，事后无法判断 UI 进程为何失去保活（dataTransfer 长时任务会被系统以低速率或未更新进度取消：`continuous task cancelled reason=…`）。1.1.20 新增 `logKeepAlive()`，把这些事件写入 `watchdog.log`（前缀 `[ui] continuous task …`）：`started (dataTransfer) id=N`、`renewed in place (id=N)`（每 5 分钟原地续期一次）、`cancelled reason=R id=N user=bool`、`start failed: …`、`stop failed: …`、`reconcile: existing id=N count=M`。真机 ID 1.1.20 空闲后台验证基线：`23:08:21 [ui] continuous task started (dataTransfer) id=551`。排查「UI 进程为何被杀」先 grep `continuous task` 看是否被取消（reason 4 = 系统因数据传输速率低取消；12 = 未更新进度取消；用户/应用主动取消也会带 user 标记）。
76. **UI 进程与 `:vpn` 都要看进程数（1.1.20）**：`ps -ef | grep singuedene | grep -v grep` 正常应有 2 行（`com.singuedene.singbox` 与 `com.singuedene.singbox:vpn`）。风暴测试证明 UI 进程也会先于/后于 `:vpn` 被杀；只剩一行说明扩展死了（UI 应自动重连），零行说明 UI 也死了（只能等链式 watchdog tick 或切回 App，见坑 73/74）。`vpn-state.json` 的 `ts` 是扩展每 2 秒写的心跳，可用来判断 `:vpn` 死亡时间；`watchdog.log` 每 30 秒的 `bg watch alive` 可判断 UI 存活到最后时间。
77. **1.1.18 内核 NAPI 模块懒加载（KernelModules.ets）**：`:vpn` 扩展进程不要在模块顶层 `import libentry from 'libentry.so'`（旧版一启动就加载 ~73 MB Go 桥接 + 内核，PSS ≈116 MB）；改为 `KernelModules.ets` 在真正 `start` 时调用 `loadNativeModule('libentry.so')` 懒加载，`VpnExtAbility.ets` / `TailscaleClient.ets` 统一走 `loadKernelModule()`。真机日志出现 `kernel module loaded lazily (official=false)`；`:vpn` PSS 从 ~116 MB 降到 62–87 MB（初始 61,784 kB / 稳定 86,866 kB；`.so` PSS 46,923 kB）。改这里后跑 `audit-round33.cjs` 与 `test-tailscale-review.cjs`（桩模块 require('libentry.so')）。注意 ArkTS linter 不认识全局 `loadNativeModule` 会报 `Cannot find name 'loadNativeModule'`，以 hvigor 真实编译为准。
78. **1.1.19 预算满时冷却到期/回前台探测重连（vpnProbePending）**：`restart-budget-ui.json` 10 分钟 5 条满后，1.1.17 及更早：`handleVpnLost` 冷却到期重试被 `!vpnRestartAllowed()` 再次拒绝并把冷却 60s→120s→300s 升级；`restoreVpnState` 预算满永久拒绝「已暂停自动恢复，请手动开启」；前台 tick 在 `vpnOn=false` 时不重试 restore。1.1.19 在 `pages/Index.ets` 新增 `vpnProbePending` 字段与 `handleVpnLost` / `restoreVpnState` 冷却到期 `probeRetry` 放行一次（不调用 `consumeRestartBudget`）：失败再次掉线仍按连试上限/预算进下一档冷却；`restoreVpnState` 预算满不再永久拒绝，改为设置 `vpnCooldownUntil` 并记 `restore cooldown …ms (step=N), will retry`；前台 `tick()` 每 2s 在 `!vpnOn && desired` 时自动 `restoreVpnState()`；`onPageShowVpnKick` 置 `vpnProbePending=true` 并在 `vpnOn=false` 时直接 restore。改后跑 `audit-round33b.cjs` 全 6 条（B33B-1/2/3/4、S33B-1、V33B-1）与 `audit-round32.cjs`。

## 9. 与历史版本文档的关系

- 1.1.3 的完整历史见 `E:\1\github\docs\RELEASE-NOTES-1.1.3.md`（约 213 KB，19 轮审计记录）与 `docs\WHATS-NEW-1.1.3.md`。
- 1.1.4 ～ 1.1.9 的文档保存在 `E:\1\dist\release-1.1.4\` ～ `release-1.1.9\`（各含 00～07 + `WHATS-NEW-<版本>.md`）与 `docs\WHATS-NEW-<版本>.md`。
- 1.1.10（第 26 轮）的完整文档保存在 `E:\1\dist\release-1.1.10\`（00～07 + `WHATS-NEW-1.1.10.md`）与 `docs\WHATS-NEW-1.1.10.md`；1.1.9 的旧说法「切换内核需重启才生效」「Builder 动态值行需重建子页」已被 1.1.10 的「立即生效 + `LiveValueRow` 全页直读」取代。
- 1.1.11（第 27 轮）的完整文档保存在 `E:\1\dist\release-1.1.11\`（00～07 + `WHATS-NEW-1.1.11.md`）与 `docs\WHATS-NEW-1.1.11.md`。
- 1.1.12（第 28 轮）的完整文档保存在 `E:\1\dist\release-1.1.12\`（00～07 + `WHATS-NEW-1.1.12.md`）与 `docs\WHATS-NEW-1.1.12.md`。
- 1.1.13（第 29 轮）的完整文档保存在 `E:\1\dist\release-1.1.13\`（00～07 + `WHATS-NEW-1.1.13.md`）与 `docs\WHATS-NEW-1.1.13.md`。
- 1.1.14（第 30 轮）的完整文档保存在 `E:\1\dist\release-1.1.14\`（00～07 + `WHATS-NEW-1.1.14.md`）与 `docs\WHATS-NEW-1.1.14.md`。
- 1.1.15（第 31 轮中间包，已被 1.1.16 取代）保留在 `E:\1\dist\release-1.1.15\`（`README.md` + 按实测校订的 `WHATS-NEW-1.1.15.md`）；其临时文档 00～06 已在 1.1.16 文档重写时被覆盖，1.1.15 的真机实测结论并入 `E:\1\文档\03` 7.1 与 `04` 第 3 节。
- 1.1.16（第 31 轮最终版）的完整文档保存在 `E:\1\dist\release-1.1.16\`（00～07 + `WHATS-NEW-1.1.16.md`）与 `docs/WHATS-NEW-1.1.16.md`；其归档内 05 为 `05-发布说明-WHATS-NEW-1.1.16.md`。
- 1.1.17（第 32 轮）的记录保存在 `E:\1\dist\release-1.1.17\`（00～07 + `WHATS-NEW-1.1.17.md`）与 `docs/WHATS-NEW-1.1.17.md`。
- 1.1.18 / 1.1.19（第 33 轮）为中间包，完整修复与真机结论并入本目录 1.1.20 文档；HAP 保留在 `E:\1\dist\`。
- 1.1.20（第 34 轮）的记录即 `E:\1\文档\00`～`07`；`WHATS-NEW-1.1.20.md` 同时存放于 `E:\1\github\docs\WHATS-NEW-1.1.20.md`、`E:\1\dist\release-1.1.20\WHATS-NEW-1.1.20.md` 与 `E:\1\文档\05-发布说明-WHATS-NEW-1.1.20.md`。
- `07-1.1.3文档勘误.md` 为历史勘误，保持原样。

---

# 八、历史勘误（1.1.3 发布说明校验块）

## 结论

`WHATS-NEW-1.1.3.md` 的「## 校验」代码块是**内核更新前的旧构建数据**（初版 1.1.3：beta.1 内核组合，HAP 151,474,401 B），与 2026-12-21 内核更新重建后的 1.1.3 产物不符。2026-12-23 按磁盘实测值更正，共 **6 个字段**（3 个大小 + 3 个 SHA-256）。

已同步修改两份（修改前两份字节相同，SHA-256 均为 `6DB6AB1291086986A979D82BD1142E0FAB41A3F7A50B7F905A4E5BD478C7EF02`）：

- `E:\1\github\docs\WHATS-NEW-1.1.3.md`
- `E:\1\dist\release-1.1.3\WHATS-NEW-1.1.3.md`

未改：正文「下载说明」表中的 `152,354,205 字节`、`153,581,341 字节`、`105,375,518` 等数字（那些本来就是重建后的正确值）。

## 旧值 → 实测值

| 行 | 字段 | 旧值 | 实测值（与磁盘核对） |
| --- | --- | --- | --- |
| 1 | `HarmonyOS-sing-box-1.1.3-unsigned.hap` 大小 | 152,354,045 字节 | **152,354,205 字节** |
| 2 | 同上 SHA-256 | `BC03AA278A1A429426014DB3CD716ECAE2CF6A2B7507A0815AE4D3FF4DC98C58` | **`AE27FBB1DF9A1D7AD682F84B590D8117DD1A8C08EAAFD3B14DDB813B327E2718`** |
| 3 | `libsbbridge.a` SHA-256 | `5AE8D06D4F038E137F439EC3A262348CA304087CD6F6CFE9328944FCA1F6FBD3` | **`BAA0EA5AD7C6EBD8D11289462F0E40A0D475C9294163AAB167CA17D7DE543F40`** |
| 4 | `libsbbridge_official.a` SHA-256 | `B3AE449582B35DC65B4BB71C584D9C66568C2BEC6F59CD973D15CB59860C0826` | **`96E9B2B0E4813828B8DDACDE043F3D6BF3A08F06D6E0939FBCC8AC7A3E68061D`** |
| 5 | `sing-box-1.1.3-core-libs.zip` 大小 | 105,376,251 字节 | **105,375,518 字节** |
| 6 | 同上 SHA-256 | `4dbfff02dd4dd771a29795ea58a82e1d8e0588b3d41551df20ec92a7557e2bed` | **`4C9D42EEA43DB151E525D97323436165AA5AD3D5B90518D261837CF2FCE067C2`** |

其他与 1.1.3 相关的核对（均一致，无需改）：

- `HarmonyOS-sing-box-1.1.3-signed.hap`：153,581,341 字节，SHA-256 `C6C57ED989B6A9C7DBA12E5147A851571B710951F72E2715FC3C2871608C2615`（与 `.sha256` 伴随文件一致）。
- `HarmonyOS-sing-box-1.1.3-unsigned.hap.sha256` 内容为 `AE27FBB1…2718 *HarmonyOS-sing-box-1.1.3-unsigned.hap`，与 HAP 实测哈希一致。
- `sing-box-1.1.3-core-libs.zip.sha256` 内容 `4c9d42eea43db151e525d97323436165aa5ad3d5b90518d261837cf2fce067c2  sing-box-1.1.3-core-libs.zip`（小写），与 zip 实测哈希一致。
- zip 内 `libsbbridge.a`（216,119,466 B）与 `libsbbridge_official.a`（206,375,298 B）的哈希与 `dist\libsbbridge*.a` 实测一致。

## 修正后的「校验」块（即时文档正文）

```text
HAP     HarmonyOS-sing-box-1.1.3-unsigned.hap    152,354,205 字节
SHA-256 AE27FBB1DF9A1D7AD682F84B590D8117DD1A8C08EAAFD3B14DDB813B327E2718
libsbbridge.a          BAA0EA5AD7C6EBD8D11289462F0E40A0D475C9294163AAB167CA17D7DE543F40  (reF1nd 1.15.0-beta.2-reF1nd)
libsbbridge_official.a 96E9B2B0E4813828B8DDACDE043F3D6BF3A08F06D6E0939FBCC8AC7A3E68061D  (official 1.15.0-beta.4)
sing-box-1.1.3-core-libs.zip  105,375,518 字节
SHA-256 4C9D42EEA43DB151E525D97323436165AA5AD3D5B90518D261837CF2FCE067C2
```

## 原因与防再发

- 原因：初版 1.1.3 文档随初版构建发布；随后 `d9f6e5f`（内核更新 + 补丁重建）重新构建了 HAP 与内核库、更新了「下载说明」的数字，但「校验」块被遗漏。另外 `signed HAP` 一项是重建后补的，所以是对的。
- 防再发：发版前用脚本自动从 `dist\*.sha256`、`Get-FileHash` 生成校验块；`verify-release.ps1` 只校验包本身，不读文档，所以文档数字需人工比对——已在《06-维护与构建指南》第 7 节列为注意事项。