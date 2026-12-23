# 1.1.20 发布说明（WHATS-NEW · 第 33～34 轮）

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
| Node 离线回归 | **43 套全部通过**（`audit-round34.cjs` 5/5、`audit-round33.cjs` 9/9、`audit-round33b.cjs` 6/6、`audit-round32.cjs` 6/6、`audit-round31.cjs` 10/10 适配后通过） |
| ArkTS lint | `WatchdogWork.ets`、`WatchdogExtension.ets`、`EntryAbility.ets`、`Index.ets` 全部 `Lint Check: OK` |
| unsigned HAP | `BUILD SUCCESSFUL in 24 s 973 ms`；`verify-release.ps1 -ExpectKernel dual -AllowUnsigned` PASS（0 警告） |
| signed HAP | `BUILD SUCCESSFUL in 26 s 607 ms`；`verify-release.ps1 -ExpectKernel dual` PASS（0 警告）；`hap-sign-tool verify-app` success |
| 真机验证 | `hdc install -r` 成功；启动后 `watchdog works in system: [4101,4102]`、`[ui] continuous task started (dataTransfer) id=551`、5 分钟 `renewed in place`、链式 tick 见《03》7.3 |
| 内核 / native | 未重新编译：reF1nd `1.15.0-beta.2-reF1nd` + 官方 `1.15.0-beta.4`；`ets/modules.abc` 与本地编译产物一致（`BBF5FF76…6119F3`） |

| 包 | 大小 | SHA-256 |
| --- | --- | --- |
| `E:\1\dist\HarmonyOS-sing-box-1.1.20-unsigned.hap` | 152,405,099 B | `BA0A9A94507ED6C16E3CD9B28AA3375FED19701253B3EB68BAFC7A9B80E28786` |
| `E:\1\dist\HarmonyOS-sing-box-1.1.20-signed.hap` | 153,628,744 B | `5F2307290939A6F3D88151A522773CEFB143E7FBA6D766C8B3ECB6E2363D6834` |

## 已知边界（如实说明）

- 冷却 15/30/60 秒的连续真实 LowMemoryKill 未在 1.1.20 空闲复验中触发（真机空闲期间未进入冷却）；步进/文案/预算关系由 `audit-round32.cjs`、`audit-round33b.cjs`、`audit-round34.cjs` 行为/静态断言覆盖。
- 链式 watchdog 仍由系统调度，触发时点可能延后（系统省电/繁忙）；1.1.20 修复后已确认系统侧登记 [4101,4102] 并实测到链式 tick（见《03》7.3）。秒级判活仍由界面进程后台 tick 承担。
- 1.1.18 懒加载真机只验证了 reF1nd 内核（`official=false`），官方内核路径待切换内核后验证。
- 内存不足/电源报告采集、在线更新、远程控制协议、Tailscale 实时网速通知仍未接入（页面按原说明标注）；reF1nd `fswatch permission denied` 为非阻塞内核日志边界。
- 更新方式：从 1.1.17 / 1.1.18 / 1.1.19 直接用 `hdc install -r` 覆盖安装 signed 包即可，无需清除数据；升级前建议备份重要自定义配置。
---

## 第 34 轮最终补充：F34-4（长时任务 10 分钟未更新通知被系统撤销）

- **问题**：真机 `hilog` 实证 `CancelNotificationByBgTask: more than 10 min not update notification, notification remove`、`detailedCancelReason: 12`；`watchdog.log` 在长时任务启动约 10m03s 出现 `continuous task cancelled reason=1 id=551/553 user=true`，随后 UI 进程冻结、后台 `bg watch alive` 停止，直到切回 App 才重新启动长时任务。旧代码把 `reason=1` 一律当用户撤销，停掉续期定时器且不重建；`updateBackgroundRunning` 每 5 分钟续期不刷新通知时间戳。
- **修复**：`EntryAbility` 每 5 分钟续期时 `refreshDataTransferProgress()`：API 26.0.1+ 用 `backgroundTaskManager.updateDataTransferProgress`；本机 7.0.0.111（API 26.0.0）该函数 `undefined`，回退 `notificationManager.publish` 实况窗 `downloadTemplate`（同一 `notificationId`、`typeCode=8`、`SlotType.LIVE_VIEW`、progress 1..99 递增）。cancel 回调读取 `detailedReason`：`12`（系统未更新撤销）自动重启，`3`（用户移除通知）才停用；`notificationId` 从 start/getAllContinuousTasks 保存，stop/cancel 复位。
- **验证**：新增 `audit-round34b.cjs` 4 条（F34-4a/b/c/d）通过；最终 43 套 Node 回归全部通过；最终包真机 16:10:03 启动 `id=556 notificationId=485`，16:15:03 续期并输出 `continuous task live view refreshed (notificationId=485, progress=1)`。未等待到 16:20:03 的 10 分钟边界（用户要求提前交付），边界后存活待下次后台长跑复核。
- **最终产物**：`E:\1\dist\HarmonyOS-sing-box-1.1.20-signed.hap`（153,628,744 B，SHA-256 `5F2307290939A6F3D88151A522773CEFB143E7FBA6D766C8B3ECB6E2363D6834`）、unsigned 152,405,099 B，SHA-256 `BA0A9A94507ED6C16E3CD9B28AA3375FED19701253B3EB68BAFC7A9B80E28786`。