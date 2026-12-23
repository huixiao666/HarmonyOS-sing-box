# 1.1.17 发布说明（WHATS-NEW · 第 32 轮）

**版本**：`1.1.17`（`versionCode 1000027`） · **包名**：`com.singuedene.singbox` · **真机验证**：HUAWEI nova 16 SE（HarmonyOS 7.0.0.111 / API 26）

本轮继续针对「**后台多个软件运行，软件容易崩溃、VPN 关闭，需要切换软件后才自动拉起**」深挖。1.1.16 已修复「切后台后主定时器被清掉、后台心跳判活跑不到」；本轮真机复现出下一个断点：后台连续启动多个应用时 `:vpn` 扩展被系统 LowMemoryKill 连续回收，前 3 次界面自动拉起都成功，**第 4 次撞到「连试上限 3 次 / 10 分钟 5 次预算」后旧代码直接把 `vpnOn` 置 false 并永久放弃（`已暂停自动重连`）**，后台 tick 因门禁 `vpnOn` 为假停摆，VPN 一直关着；切回 App 时 `onPageShow` 也不做恢复（`restoreVpnState()` 只在页面 `onAppear` 调一次）—— 用户看到的「软件崩溃 + VPN 关闭 + 切回才拉起」。本轮落地 F32-1/2/3 三项修复。

## 本轮修复

### 1. 连续重连到上限不再永久放弃：改为冷却退避（60s → 120s → 300s），到期自动重试（F32-1，P1，核心）

- **旧行为**：`handleVpnLost()` 在 `vpnRestartCount >= 3 || !vpnRestartAllowed()` 时把 `vpnOn = false`、`running = false`，文案「VPN 扩展反复退出，已暂停自动重连，请手动重新开启」，记 `ui gave up restart, watchdog keeps guarding`。后台定时器门禁 `renderGate.active || vpnOn` 随之变假 → `tick()` 不再执行 → 无人判活；且没有任何自动路径会把它再拉起来。
- **新行为**：
  - 增加冷却退避状态 `vpnCooldownUntil` / `vpnCooldownStep`；到上限时 `step` 递增（1→60 秒、2→120 秒、3→300 秒，之后维持 300 秒），**保持 `vpnOn = true`**，`vpnRestartCount` 清零，状态文案显示「连接中断，N 秒后自动重试…」，只在页面可见时 toast「VPN 被系统回收，稍后自动重试」，记 `ui restart cooldown {ms}ms (step=N), keep background watching, will retry`，仍 `syncWatchdog(true)`。
  - 冷却期内 `handleVpnLost()` 直接静默返回；到期后由后台 tick 的 `syncVpnState()` 判死再次进入 `handleVpnLost()` 自动重连（仍受持久化预算 10 分钟 5 次约束）。
  - 稳定 RUNNING 满 2 分钟：`vpnCooldownStep` / `vpnCooldownUntil` 与 `vpnRestartCount` 一起归零；用户手动启动 VPN 也清掉冷却与连试计数。
  - 可观测日志：`vpn lost: restart extension (count=N, lostCount=M)`、`vpn extension start accepted (auto=…)`、`vpn extension start failed (auto=…): …`。

### 2. 切回前台立刻恢复 VPN（F32-2，P1）

- `onPageShow()` 末尾新增 `onPageShowVpnKick()`：
  - 若正处于冷却期：立刻清冷却、`vpnLostCount = 0`，记 `page show: clear restart cooldown, retry vpn now`，下一拍 tick 立即重试（不用等 60s 冷却走完）；
  - 若 `vpnOn=false`、未运行、未在启动/恢复排队中，但 `vpn-desired.json` 仍为 true（旧「放弃重连」残留态 / 后台重启落空）：记 `page show: vpn desired but off, restore vpn` 并立刻 `restoreVpnState()`。
- 修复了「切回 App 也不自动拉起、只能手动点启动」的问题。

### 3. 后台看护门禁扩大 + 低频恢复：`vpnOn=false` 但用户仍期望 VPN 时后台也会尝试恢复（F32-3，P2）

- 后台定时器回调门禁从 `renderGate.active || vpnOn` 扩为 `renderGate.active || vpnDesiredOrOn()`（`vpnOn || vpnStarting || starting || isVpnDesired(filesRoot())`，读盘异常安全回落 false）。
- `tick()` 后台分支在 `vpnOn` 为假时增加 `else if`：未在启动/恢复中且 `isVpnDesired` 为真 → 每 30 拍（约 15 秒）尝试一次 `restoreVpnState()`，记 `bg watch: vpn desired but off, try restore`；`vpnOn` 分支与进入后台时复位 `bgRecoverSeq`。

## 真机复现（1.1.16，修复前）

- 21:19:27 按 Home 切后台 → `page hidden: bg watchdog armed (timerAlive=true, vpnOn=true)`；批量 `aa start` 启动多个应用（高德 / 阅读 / 酷安 / 设置 / 铁路 12306 / BOSS 直聘 / 音乐 / 同花顺 / 出境易等）。
- 系统内存压力下 `:vpn` 被 LowMemoryKill 4 次（hidumper 记录 21:20:21、21:21:45、21:22:19、21:22:41）。前 3 次界面后台自动拉起成功（`restart-budget-ui.json` 3 条预算；`vpn-state.json` `since` 依次变为 1798032028031 / 1798032112155 / 1798032145448，约 5–7 秒拉起；期间 `bg watch alive, vpnOn=true selfHeals=0` 每 30 秒正常出现，内存压力 `level=4/5` 时 `memory pressure trim done` 正常）。
- 第 4 次杀后 21:22:45.170 出现 `[ui] ui gave up restart, watchdog keeps guarding` → `vpnOn=false`、`running=false`、`statusText=连接中断`、`serviceMsg='VPN 扩展反复退出，已暂停自动重连，请手动重新开启'`；此后 `bg watch alive` 不再出现，`:vpn` 进程消失，VPN 一直关着。
- 21:23:05 `aa start -b com.singuedene.singbox -a EntryAbility` 切回前台：**无任何恢复**（无恢复日志、无 `:vpn` 进程）—— 旧 `restoreVpnState()` 只在根 `.onAppear` 调用，`onPageShow` 不调用。
- 旁证：UI 进程全程存活（无 `ui-crash.log`、无 JS 崩溃），用户感知的「软件崩溃」实为 `:vpn` 被系统回收 + 界面放弃重连。

## 真机复验（1.1.17 signed，最终包）

- 21:29:05 `hdc install -r` 成功 → `aa start` → 13:29:06.331Z `[ui] page show: vpn desired but off, restore vpn`（1.1.16 旧放弃态残留：desired=true、vpnOn=false，F32-2 立即拉起）→ 13:29:07.372Z `vpn extension start accepted (auto=true)` → VPN `running`。
- 21:29:20 切后台 → 批量启动应用触发 4 次 LowMemoryKill：
  - 13:29:36 杀 → 13:29:40.440Z `vpn lost: restart extension (count=1, lostCount=2)` → 13:29:40.960Z `start accepted (auto=true)`；13:29:50.640Z `bg watch alive`；
  - 13:30:53 杀 → 13:30:58.402Z `count=2` → 13:30:59.260Z accepted；
  - 13:31:53 `memory pressure level=5` → trim done → 13:31:55.053Z `count=3` → 13:31:56.569Z accepted；
  - 13:32:42.131Z 撞上限 → **`[ui] ui restart cooldown 60000ms (step=1), keep background watching, will retry`**（新逻辑，未放弃）；`:vpn` 消失期间 13:33:00.033Z、13:33:31.207Z 仍有 `bg watch alive, vpnOn=true selfHeals=0`；
  - 冷却 60 秒到期：13:33:42.364Z `vpn lost: restart extension (count=1, lostCount=114)` → 13:33:42.929Z `start accepted (auto=true)`，`:vpn` 重新起来（pid 13698），`vpn-state.json` `phase=running`。
- 稳定运行 2 分钟后（13:35:44）`restart-budget-ui.json` 复位为 `[]`（连试计数与冷却 step 归零）。
- 第二轮加压（新预算）：13:36:15 `memory pressure level=6` → trim done；13:36:24.981Z `count=1` → 13:36:26.297Z accepted；13:36:48.955Z `count=2` → 13:36:51.172Z accepted；13:37:15.026Z `count=3` → 13:37:15.843Z accepted；13:37:47.031Z `ui restart cooldown 60000ms (step=1)`。
- 21:38:07 冷却期内切回前台：13:38:07.372Z **`[ui] page show: clear restart cooldown, retry vpn now`** → 13:38:08.764Z `vpn lost: restart extension (count=1, lostCount=2)` → 13:38:09.209Z `start accepted (auto=true)`，`:vpn` pid 29196、`phase=running`（`since=1798033090743`），未等冷却走完即恢复。
- 全程 UI 进程未被杀（pid 62347）。

## 验证与产物

| 项目 | 结果 |
| --- | --- |
| Node 离线回归 | **39 套全部通过**（`audit-round32.cjs` 6/6；`audit-round31.cjs` 10/10 适配后通过；`audit-round26`～`audit-round30` 版本断言适配 1.1.17 / 1000027） |
| ArkTS lint | `Index.ets` `Lint Check: OK`（仅既有 WARN） |
| unsigned HAP | `BUILD SUCCESSFUL in 19 s 512 ms`；`verify-release.ps1 -ExpectKernel dual -AllowUnsigned` PASS（0 警告） |
| signed HAP | `BUILD SUCCESSFUL in 15 s 869 ms`；`verify-release.ps1 -ExpectKernel dual` PASS（0 警告）；`hap-sign-tool verify-app` success |
| 内核 / native | 未重新编译：reF1nd `1.15.0-beta.2-reF1nd` + 官方 `1.15.0-beta.4`；`ets/modules.abc` 与本地编译产物一致 |

| 包 | 大小 | SHA-256 |
| --- | --- | --- |
| `E:\1\dist\HarmonyOS-sing-box-1.1.17-unsigned.hap` | 152,396,399 B | `69ADE76E3484D3BFB1F627886DDC25CC3264C73BAACC432849C2565657DF7670` |
| `E:\1\dist\HarmonyOS-sing-box-1.1.17-signed.hap` | 153,621,059 B | `6AB33251B09E4CAC3C075D7C8BB87120909F65C0D305B73B0DAFFC0794515C3C` |

## 已知边界（如实说明）

- 连试上限 3 次 + 持久化预算（10 分钟 5 次）仍然保留：冷却退避只是把「永久放弃」改成「稍后再试」，高频反复被杀时仍会进入 60s / 120s / 300s 冷却（期间 VPN 断开，`statusText` 显示倒计时）；若系统持续内存压力（例如不断新开大型应用）仍可能反复进入冷却。此时切回 App 会立即清冷却重试；VPN 稳定运行 2 分钟会自动复位预算与退避等级。
- 1.1.17 真机复验实测到了：冷却 60 秒到期自动重连成功；冷却期内切前台清冷却立即重连成功；`onPageShowVpnKick` 的「desired 但 vpnOn=false 直接 restore」分支在升级后首次启动时实测成功。未在真机单独复现到的分支：`vpn extension start failed` 日志、后台 `bg watch: vpn desired but off, try restore`（每 15 秒低频恢复）—— 由 `audit-round32.cjs` 行为/静态断言覆盖。
- 本轮未改 native/内核、配置/订阅格式与权限；1.1.14 的 F30-1～F30-6、1.1.16 的 F31-1～F31-4 修复全部保留。
- 内存不足/电源报告采集、在线更新、远程控制协议、Tailscale 实时网速通知仍未接入（页面按原说明标注）；reF1nd `fswatch permission denied` 仍为非阻塞内核日志边界。
- 更新方式：从 1.1.16（或更早）直接用 `hdc install -r` 覆盖安装 signed 包即可，无需清除数据；升级前建议自行备份重要自定义配置。