# HarmonyOS sing-box 1.0.31 — 完整变更与测试记录（合并稿）

> 本文合并了原 `CHANGELOG.md` 的「1.0.31（第 1~17 轮）」与 `RELEASE-NOTES-1.0.31.md`
> （一~五 + 三点五~三点十三）两份记录，去重后作为 1.0.31 的唯一完整记录。
> 历史版本更新日志见 [CHANGELOG.md](CHANGELOG.md)。

| 项 | 值 |
|---|---|
| 发布日期 | 2026-12-14 |
| 基线 | 1.0.30-beta1 |
| 版本 | 1.0.31 / versionCode 1000031（可覆盖升级 1.0.30） |
| 产物 | `dist/HarmonyOS-sing-box-1.0.31-beta1-dual-unsigned.hap`（未签名，**116,897,427 字节**） |
| SHA256 | `4bf42ee197781da9ab3935f0d19472d3e32b59aa9339477a7f2a30a2dceb4dca` |
| 真机 | HUAWEI CAS-AL50 · OpenHarmony 7.0.0.111 · API 26 · hdc `7NZBB26907001385` |
| 构建 | `hvigorw assembleHap` BUILD SUCCESSFUL；HAP 301 个条目；`module.json`：`VpnExtAbility`(vpn) + `WatchdogExtension`(workScheduler) |

---

## 一、一页概览

| 主题 | 内容 | 轮次 |
|---|---|---|
| 后台保活 + 崩溃自愈 | 内核自愈、看门狗扩展、界面配合、长时任务原地续期 | 第一轮 |
| 静态审查修复 | 5 轮 bug-hunter / reviewer 深挖，修 ~90 个问题（含 3 个高危） | 第二~第五轮 |
| UI 官方化 | 配置操作界面（Profiles 风格）、编辑配置页（Edit Content 风格） | 第六、第九轮 |
| 真机测试 | 10 轮实测，功能逐项验证；修 5 个真机 bug | 第七、八、十~十五轮 |
| 真机修复 | 内存详情「—」、删订阅回退错、销毁确认 | 第十六轮 |
| LMK 掉线优化 | 判死 12s→6s→4s、net 事件双拍、重启 400ms；窗口 ~14s → ~9.3s | 第七、十七轮 |
| 用量 0 定位 | 订阅源未返回 `subscription-userinfo`，非 bug | 第十七轮 |

本轮只改「后台存活 + 崩溃自愈」、真机暴露的问题与两处 UI 官方化重做；
功能入口、配置语义与 1.0.30 一致。

---

## 二、背景：1.0.30 的后台缺陷

1. **只有界面进程在看护隧道**。`Index.ets` 轮询 `vpn-state.json` 心跳，发现超时就 `handleVpnLost()` 重建。
   界面进程被系统回收（划掉、后台清理）之后，`vpn-desired.json` 还是 `true`，但没有人再看护：
   扩展一死，VPN 就永久消失，直到重新打开 App。
2. **内核「假活」检测不到**。`VpnExtAbility.healthCheck()` 只看 `sbState()`。
   sing-box 的 Go 侧 `state` 只是变量：goroutine 死锁、卡在 tun 读、路由被系统清掉时它仍是 `running`
   —— 界面显示「已启动」但实际全断网。
3. **内核死了只能上报**。`fail()` 只做 `sbStop` + 销毁连接 + 写 `failed`，等界面重建；界面不在就到此为止。
4. **长时任务续期有空窗**。`dataTransfer` 长时任务 10 分钟低速率会被系统取消，
   旧实现每 8 分钟 stop→start 一次，中间没有长时任务，续期可能落空。
5. **失败即放弃**。内核启动失败后界面直接 `stopVpn(true)`，把 `vpn-desired` 置 false，再也不会自动恢复。

---

## 三、核心改动：后台保活 + 自愈（三层）

### 3.1 内核自愈（扩展进程内，不依赖界面）

`VpnExtAbility.ets` 新增自愈：

- **存活探针**（每 2 秒 `healthCheck`）：
  - 先看 `sbState()`；`!= 2` 即内核已退出/失败；
  - 复用每秒的 `/connections` 统计请求作为「内核活着」的证据（`lastStatsOkAt` 5 秒内成功过就不再额外发请求，省电）；
  - 连续 3 次（约 6 秒）拿不到 200 才判挂死；冷启动前 20 秒放宽到 9 次，避免误判。
- **两轮重建** `healRebuild(seq, round)`：`sbStop()` → 销毁旧 `VpnConnection` → 重新 `create` 拿新 tun fd → 重启内核。
  第 1 轮失败由 `fail()` 升级到第 2 轮（`escalateHeal`）；两轮都失败才真正上报 `failed`。
- **关键修正（实测依据）**：sing-tun 的 `NativeTun.Close()`（`tun_linux.go`）在 `FileDescriptor != 0` 时会
  `common.Close(t.tunFile)`；`sbStop()` → `Box.Close()` 必然走到这里。
  即 **`sbStop()` 之后旧 tun fd 已被关闭**，不能再拿它 `sbStart`
  （`sbProbeTun` 的 `F_GETFL=-1 errno=9` 也印证；它开头的 `fd=N` 前缀会骗过粗糙的判断）。
  同时 `VpnConnection.create()` 在旧连接未 destroy 时会报 2203002（exist already），
  所以唯一可行的重建方式就是「销毁旧连接 → 重新 create 拿新 fd → 重启内核」。
- **防死循环三层**：45 秒冷却 → 窗口内 3 次 → 持久化预算 5 次/10 分钟（strict，写不进盘不放行）。
  稳定运行 2 分钟清空窗口与预算。
- **代际守卫**：`connGen`（每次 openConnection 递增）+ `healSeq`（每次升级递增）让旧轮次的
  create/protect/poll/重试定时器全部失效；`fail()` 也会递增 `connGen` 并更新 `since`。
- `fresh` 只在「本轮首次启动」为 true：失败重试/自愈不再把失败日志搬走裁掉。

### 3.2 看门狗扩展（界面进程被回收后仍能自愈）

新增 `watchdog/WatchdogExtension.ets`（`WorkSchedulerExtensionAbility`，`module.json5` 注册为 `workScheduler`）。

- UI 开启 VPN 时注册延迟任务（`common/WatchdogWork.ets`），关闭时注销（注销无条件执行，幂等）。
- 循环间隔 2 小时（系统对循环任务的最小要求）、`isPersisted=true`（重启后仍在）。
- 每次醒来：
  - 读 `vpn-desired.json`（带 `ts`）：关闭 → 清预算不动；刚开启 <60 秒 → 宽限，不动；
  - 按 `kernel.json` 解析 active 内核目录读 `vpn-state.json`（并兜底另一个内核目录、取 `ts` 较新者）；
  - 心跳新鲜且 running/starting → 不动；
  - `failed`：配置类永久错误（`parse config` / `create instance` 等）→ 放弃清预算；
    否则按 `since` 算失败年龄，<2 分钟 → 先等（避免崩溃环）；
  - 其余（心跳过期 / stopped / 无状态）→ 用看门狗预算重新 `startVpnExtensionAbility`。
- 预算与界面、扩展各自独立（`restart-budget-watchdog.json`），不互相抢额度。

> 第一版曾把 `vpn-state.json` 路径写成 filesDir 根（实际在内核子目录），看门狗永远读到 null、
> 健康隧道也每 2 小时被重拉；已改为按 `kernel.json` 解析目录并兜底。

### 3.3 界面侧配合（`Index.ets`）

- `applyVpnPhase` 收到 `failed`：若用户本来开着 VPN、不是配置类永久错误、预算还有 → 自动重试（最多 2 次）；
  重连途中不重复触发（`vpnFailNotified` / `vpnRestarting` 守卫 + `info.ts >= vpnStartedAt`）。
- 识别扩展自愈中（`phase=starting` 且 `selfHeals` 增长）→ 界面让路，不抢着重启会话；
  自愈计数在 STARTING 只记账，回 RUNNING 才确认「已自动恢复」、累计展示并清 UI 预算。
- 后台时仍每 500ms 用纯文件读判活（旧实现每 2 秒一次，12 秒判死窗口边界上容易错过）。
- 日志页 `⋮` 新增「自愈记录」：合并查看 `watchdog.log` + `vpn-selfheal.log`（filesDir 根目录）。
- `stopKernel` / `stopTunnelThenStart` 在 `starting`（自动恢复窗口）也走 `stopVpn`；
  `startVpn().then` 在 session 过期时补一次 stop，避免孤儿扩展。
- `handleVpnLost` 放弃分支 / `stopVpn` 入口复位 `running`；`pickKernel` / `wipeCoreData` / 恢复出厂拦截 `starting`。

### 3.4 长时任务保活（`EntryAbility.ets`）

- 创建用 `startBackgroundRunning(context, ['dataTransfer'], agent)`；
- 续期改用**匹配重载** `updateBackgroundRunning(context, ['dataTransfer'])` 原地刷新（不闪通知、无空窗），
  失败才回退 stop→start（`ContinuousTaskRequest` 版只认同重载创建的任务、且对 dataTransfer 直接失败）；
- 续期周期 8 → 5 分钟；被系统取消后的重试 2 → 3 次、20 → 15 秒；成功启动后重置重试计数；
- `keepAliveOn=false` 时续期定时器仍会 `doStartKeepAlive()` 兜底；
- `desired` 变 false 时续期逻辑一并 `stopKeepAlive()`（后台被自动停 VPN 后不残留通知）；
- `onBackground` 后 3 秒延迟复查一次 desired，兜住「刚点启动立刻切后台」的窗口；
- `onDestroy` 不再把 `ui-bg` 清成 false（desired=true 时保持后台标记，扩展继续降频）；
- 新增 `onMemoryLevel`：内存压力时刷新后台标记、确保看门狗在位，并写 `watchdog.log` 供事后判断；
- 看门狗在 `onCreate` / 续期时按 `isVpnDesired` 自动同步；`onDestroy` 不注销（界面销毁 ≠ 用户关 VPN）。

### 3.5 新增模块与数据兼容

- 新增 `common/Resilience.ets`：持久化重连预算（按来源分文件，`consumeRestartBudget(..., strict=true)`
  写盘失败视为不放行）+ 自愈日志（`watchdog.log` / `vpn-selfheal.log`，各 256KB 滚动）；
  状态文件统一在 **filesDir 根目录**。
- `vpn-state.json` 新增可选字段 `session`（扩展会话号）、`selfHeals`（累计自愈次数）；
  `readVpnState` 对旧文件缺字段走默认值，完全向后兼容；
- `vpn-desired.json` 开态带 `ts`（`{"on":true,"ts":...}`），`isVpnDesired` 兼容旧格式；
- 预算文件按来源拆分：`restart-budget-ui.json` / `-ext.json` / `-watchdog.json`（filesDir 根目录）；
- 新日志纳入 `computeLogSize` / `cleanLogs` / `wipeCoreData` / `factoryReset` 清理；
- `migrateLegacyLayout` 白名单加入这些根目录文件，避免升级迁移时被搬进内核子目录。

---

## 四、静态审查修复（第二轮 ~ 第五轮）

### 4.1 第二轮：独立 bug-hunter 复核（后台 / 自愈线）

- **看门狗读错目录（高危）**：`vpn-state.json` 在内核子目录，看门狗却按 filesDir 根读 → 永远 null →
  健康隧道也每 2 小时被重拉。改为按 `kernel.json` 解析并兜底另一个。
- **FAILED 心跳永远「新鲜」（高危）**：`fail()` 不更新 `since`，2 秒心跳让 `ts` 永远新 → 看门狗判
  「failed 不足 2 分钟」永远 skip、`restoreVpnState` 也永不恢复。`fail()` 写 `since`，看门狗用 `since` 算年龄。
- **启动中按停止不生效（高危）**：`stopKernel`/`stopTunnelThenStart` 只在 `vpnOn` 时走 `stopVpn`，
  自动恢复窗口里 `starting=true` 而 `vpnOn=false` → 点了停止仍会落地启动。
  改为 `vpnOn || starting || isVpnDesired()` 都走 `stopVpn`；过期会话补 stop。
- **长时任务续期用了错误重载（高危）**：创建用 `startBackgroundRunning(context, string[], agent)`，
  续期却用 `ContinuousTaskRequest` 版 → 每次回退 stop→start。改用匹配的 `updateBackgroundRunning(context, bgModes)`。
- `healedNow` 在 STARTING 就消费 → 「已自动恢复」不显示、自愈没成也清了 UI 预算 → 改为记账到 RUNNING。
- `lastSelfHeals`/`lastExtSession` 基线不随扩展重启对齐 → 新会话自愈漏计/漏提示 → startVpn 与 restore 时对齐。
- 稳定 2 分钟只清内存计数 → 持久化 ui 预算仍拒绝重连 → 同时 `resetRestartBudget('ui')`（`uiBudgetResetDone` 防重复写）。
- 旧轮次重试定时器 / poll 循环干扰新轮次 → `connGen` 守卫；`fail()` 递增 `connGen`；`openConnection` 先 drop 残留连接。
- `running` 残留（放弃分支 / stop 失败路径不清 → 界面以为在跑、启动按钮被禁、tick 每 1.5s 打本地 9090）→ 复位。
- 后台自动停 VPN 后长时任务不撤 → `renewKeepAlive` 的 `!desired` 分支同时 `stopKeepAlive()`。
- 刚点启动就切后台时 desired 尚未写入 → `onBackground` 3 秒延迟复查。
- `onDestroy` 清 `ui-bg` 使扩展恢复高频统计 → desired=true 时保持后台标记。
- `restoreVpnState` 重复触发（onAppear 多次 → 重复扣预算、旧 `vpnResumeTimer` 泄漏）→ 守卫 + 清旧定时器。
- `pickKernel` / `wipeCoreData` / 恢复出厂未拦 `starting` → 补上。
- 从 STARTING 恢复的路径没补 `running=true` → 补在 RUNNING 分支。
- `fresh` 参数恒为 true → 重试/自愈都会搬走失败日志 → 仅本轮首次启动 trim。

### 4.2 第三轮：扩到业务模块

| 问题 | 后果 | 修法 |
|---|---|---|
| **VPN 模式下选组 / 切节点 / 切 Clash 模式全部失败** | 主进程直连 127.0.0.1:9090（内核在扩展进程，不可达）→ 5 秒超时 | 新增 action-req/action-res 文件队列，扩展 `actionTick()` 代发 PUT/PATCH；本地仍直连 |
| **Clash 模式切换从未生效** | sing-box `PATCH /configs` 只认 JSON body；旧实现 `?mode=x` + 空 body → 400，UI 却已改 `this.mode` | 本地分支与扩展 action 都改 `PATCH /configs` + JSON body；成功后才改 `this.mode`，失败回滚 |
| **VPN 模式订阅用量永远为空** | `loadSubUsage` 仍请求 9090 | 扩展每 20 秒（+running 立刻）拉 `/providers/proxies` 写 `providers.json`；UI 读文件 + `parseSubscriptionUsage()` |
| **VPN 模式网络质量测试全失败** | `proxyOptions` 固定 `usingProxy 127.0.0.1:7890` | vpnOn 时不设 usingProxy，走系统 VPN 链路 |
| **VPN 模式节点测速被禁** | `testOneNode/testNodes` 只认 `vpnOn`，本地回退 running=true 时永远「请先启动服务」 | 本地模式走 `api.testDelay` |
| **WARP 配置名输入无效 / 5 个字段永不显示** | 写死 `warpMasqueName`；`warpReady` 从未置 true | 改用 `warpName`（默认仍 `WARP MASQUE`，非法字符替换）；字段填好后 `warpReady=true` |
| **WARP 25 秒自检永远不执行** | `const gen=warpTunnelGen; warpTunnelGen++` 后回调判 `gen!==warpTunnelGen` 恒真 | 改为先自增再取 |
| **`listConfigs` 把运行时 JSON 当配置** | 运行后 proxies/vpn-state/delay-*/warp-identity/log-level 等出现在配置列表，误选后启动失败 | 补齐排除项 |
| **`doCreateConfig` 提前把 activeConfig 指向 0 字节空文件** | 新建后直接关编辑器 → 下次启动解析失败 | 新建写默认模板、不切 activeConfig，`saveConfig` 成功后再切并持久化 |
| **多处 activeConfig 变更未持久化** | 重启后丢新配置 | importConfig / doAddSubscription / saveConfig 补 saveUiSettings；removeSubscription 删活跃配置后补 saveUiSettings |
| **`stopTunnelThenStart` 取消本地内核启动后 `starting` 残留** | `startWarpMasque` 每 1.5s 重入 | 取消时补 `starting=false` |
| **上一轮修复引入的回归** | `stopKernel` 用通用 `starting` → 本地内核 startLocalKernel 期间按停止误调 stopVpn | 新增 `vpnStarting` 专用标志 |

### 4.3 第四轮：KernelConfig / Subscriptions / 模式与日志

| 问题 | 后果 | 修法 |
|---|---|---|
| **导入配置带 `clash_api.secret` → 本地 API 全 401** | 请求不带 Authorization；健康探针把 401 当无响应 → 自愈循环，VPN 反复重建直至失败 | VPN 派生时清空 `secret` |
| **本地内核回退不做 clash_api 规范化** | 导入配置缺 clash_api 或端口非 9090 → 「已启动但全是 —」 | 新增 `normalizeLocalConfig` 两条路径共用（固定 9090、清 secret、cache_file 指内核目录） |
| **订阅用量在 local provider 下永远为空** | `ProviderLocal` 不实现 `ProviderSubscriptionInfo`，providers.json 永远没有 subscriptionInfo | 下载时读响应头 `subscription-userinfo` 存进 `SubItem`；loadSubUsage 优先用它 |
| **订阅 interval 自动更新没实现** | 界面承诺的 24h 自动更新永不发生 | 持久化 `updatedAt`，tick 每 60s 检查到期并自动 `updateSubscription` |
| **静态订阅 tag 未预留模板 tag** | 节点撞 DIRECT/组名 → duplicate outbound tag，整份订阅起不来 | 预填模板保留 tag 进 `used` |
| **VLESS 丢 flow/insecure** | Reality+Vision / 自签证书节点连不上 | 解析 `flow=xtls-rprx-vision` 与 insecure 系列参数 |
| **queryMap 按 `=` 全量 split** | pbk/path 值含 `=` 整条参数丢失 | 只按第一个 `=` 切 |
| **splitHostPort 裸 IPv6 截断** | host 变 `2606:4700:`、port 变 1 | 冒号 >= 2 视为裸 IPv6 |
| **派生失败仍留旧 vpn-active.json** | 扩展静默跑上一份旧配置，提示「已回退默认」是假的 | catch 里删旧 vpn-active.json |
| **迁移快速分支只搬 4 个资产** | 订阅账本/自定义配置/ui-settings 永久留根目录不可见 | 统一循环搬非白名单文件；失败不写 marker；.migrated 存在也补搬 |
| **配置/订阅名不拦保留名与路径穿越** | 订阅名 `subscriptions` 覆盖账本；`../` 可写到其他目录 | 保留名表 + `isValidConfigName` 校验 |
| **syncRules 只比字节数** | 同长度规则更新不刷新 | 大小相同再逐字节比较 |
| **withKernelLog 遇 `"log": null` 抛异常** | kernel.log 输出/disabled 设置全失效 | null-safe |
| **action 过期重放** | UI 超时回滚后扩展仍执行；重启重放上次 select/mode | req 带 ts，>5s 的旧请求只回 expired 不执行 |
| **mode 从不与内核同步 / 无效 mode 被 204 忽略** | 重启后 UI 显示 rule 而内核是 global；mode 不在 modeList 时假成功 | 扩展 GET /configs 落盘 clash-config.json；UI 回填；setMode 加并发序号 |
| **测速批次不随 phase 中止 / 旧 delay-req 重放** | delayInFlight 长期占用，自愈后新测速排队超时 | 循环内检查 phase；req 带 ts（>120s 跳过） |
| **恢复出厂/清数据后日志页仍显示旧日志** | allLogLines 未清、rebuild 又填回 | clearLog 全清；两处调 clearLog |
| **loadMemoryInfo hidebug 兜底未置 ok=true** | 异步应用内存采样与刷新时间被跳过 | 补 `ok = true` |
| **保存日志导出的是筛选后视图** | 默认隐藏测速行 → generate_204 等关键行缺失 | 导出 allLogLines 全量原文 |
| **urltest 组可手动选节点** | 内核 400 Must be a Selector；VPN 下误报「扩展未响应」 | applySelection 拦截非 Selector 组 |
| **action 失败原因被丢弃 / 测速中延迟被冲掉** | 只显示「扩展未响应」；loadGroups 每 2s 覆盖刚测出的延迟 | 透传 lastVpnActionError；testingDelay 期间跳过 loadGroups |

### 4.4 第五轮：生命周期 / 订阅竞态 / 恢复出厂

| 问题 | 后果 | 修法 |
|---|---|---|
| **启动无总超时**（高危） | `conn.create`/`protectProcessNet` 卡死 → 永远 STARTING（healthCheck 不跑、看门狗当活着） | 40 秒 `startGuardTimer`（connGen 代际）+ `fail('启动超时')` |
| **迟到 start 回调误杀新会话**（高危） | stop→start B 后 A 的 then 才到，无条件 stop 当前扩展 → 杀 B | 只在「当前确实停止态」才补 stop |
| **恢复重复进入 / 无视用户已停止** | onAppear 多次 → 重复扣预算、重复挂定时器；desired=false 仍被残留心跳采纳 | 守卫加 `vpnStarting/starting`；采纳前先看 desired |
| **ui-bg 2h TTL 让后台降频失效** | 界面进程被杀 2h 后扩展恢复 1s 一次统计 | 去掉 TTL（onForeground 清标记） |
| **自动更新重启后不运行** | `subs` 仅在订阅页加载 → `subs.length===0` 直接 return | 惰性 `loadSubscriptions` |
| **`clash-config` 漏保留名** | 配置取名 clash-config 会被扩展每 15s 写的 mode 覆盖 | 加入保留名表 |
| **delay 重放/过期** | 过期不写终态 → UI 轮询到 deadline；扩展重启重放已 done 批次 → 「38/30 成功」 | 过期写 done；同 id done 跳过；`applied=Math.max` |
| **迁移搬走 .tmp** | 扩展/看门狗原子写 rename ENOENT | 跳过 `.tmp` |
| **旧账本保留名 config 覆盖账本** | 订阅名 subscriptions 的旧记录让 rebuild 覆盖账本 → 列表变空 | 改 `sub-…` 安全名并写回 |
| **用量快照未启动不显示 / 错位** | loadSubUsage 未启动 return；加载按旧索引写回；无 header 时旧快照永不过期 | canQuery 分离；世代号；清旧快照 |
| **action 6s 等待 vs 5s+HTTP** | UI 回滚后内核才改 | 等待 12s |
| **deleteLogs/clearLog 复位不全** | 删完仍显示旧时间/旧日志 | 复用 clearLog + 补字段 |
| **更新订阅并发/同名替换** | 自动+手动撞车；删后建同名被旧下载写入 | subUpdating + name+url 校验 |
| **官方内核新增订阅漏写 provider** | 切回 reF1nd 离线时 rebuild 引空 provider | 补 writeProviderFile |
| **mode 在途 GET 回滚** | PATCH 前发出的 GET 晚到把 UI 拨回旧值 | 本地 seq+modeBefore；扩展 ts 用请求开始时间 |
| **订阅返回 HTML 200** | 当订阅写入 → 内核 provider 解析失败 | 明显 HTML 报错，保留旧 provider |
| **insecure 空串/trojan** | `insecure=&allowInsecure=1` 被空串短路；trojan 不认 insecure | 补空串回退参数 |
| **恢复出厂只清当前内核目录** | 另一内核/根级 desired 残留 → 旧数据复活、自动拉起 VPN | 清全部 kernelDirs + 根状态 + syncWatchdog(false) |
| **恢复出厂后内存设置未复位** | 下次 saveUiSettings 把 token/远程服务器写回 | 重置全部设置字段 + 刷新 |
| **备份失败仍清空** | 失败也 purge、旧备份先删 | 旧备份挪 cacheDir，失败搬回并取消 |
| **网卡首帧 GB/s 尖刺** | fallback 首帧 / resetIface 不清基线 | 首帧只建基线；resetIface 清基线/曲线 |
| **恢复出厂可重入 / 期间服务被拉起** | 双击并发备份/purge | factoryBusy + 复检 running |
| **loadMemTop 阻塞 / qMax / STUN 校验** | 主线程同步跑；warm-up 算进 qMax；任意 UDP 回包当 STUN | 30ms 延迟+disposed；deadline 后移；校验 0x0101/cookie/txid + reply.catch |

---

## 五、UI 官方化改版（第六、第九轮）

### 5.1 配置操作界面：对齐 sing-box 官方 Profiles 风格（第六轮）

| 位置 | 官方风格改法 |
|---|---|
| 仪表「配置」卡片 | 名称 + **类型徽标（本地 / 远程）** + 更新时间；右下角 **编辑 / 刷新 / 分享**（远程才有刷新）；右上角 `＋` → 新建配置；无配置显示「无配置」 |
| 配置列表 | 由居中弹窗改为整页「配置」页：`‹ 配置 ＋` 顶部栏 + 卡片列表（名称 / 已启用 / 本地·远程 / 更新时间 / 编辑·刷新·分享·删除）；点卡片切换；底部「从文件导入配置」「订阅管理」 |
| 新建配置 | 官方「New Profile」表单：**名称 → 类型（本地 / 远程 二选一）→ 远程时 URL + 自动更新间隔（1h/6h/24h/72h）→ 创建**；本地走默认模板+编辑器，远程走订阅下载流程 |

配套：`configIsRemote/configMeta/refreshConfigByName/doCreateProfile/intervalOptions` 等 helper；
`SubItem.interval` 取表单所选间隔（订阅页「添加订阅」仍 24h）；`onAppear`/`openConfigList` 加载订阅账本；
新增状态 `newConfigType/newConfigUrl/newConfigInterval`。

### 5.2 编辑配置页：对齐 sing-box 官方「Edit Content」（第九轮）

`Editor()` 由 420px 居中弹窗改为官方风格全屏编辑页：

- 顶栏 `‹ 编辑配置` + 右上 **格式化**（官方 Format）与 **保存**；下方 文件名 / 本地·远程徽标 / 行数。
- TextArea 铺满屏幕（`layoutWeight(1)`、等宽字体 `monospace`、可选中复制 `copyOption(LocalDevice)`）。
- 底部 **实时 JSON 校验**：`● JSON 有效`（绿）/ `● JSON 有误：<message>`（红） + 字符数；下方 `重置为默认内容` / `保存`。
- 「格式化」= `JSON.parse` + `JSON.stringify(..., 2)`；非法时标红并 toast；保存时非法也写红字并拦截。
- 新增 helper：`refreshEditorError()` / `editorLineCount()` / `formatEditorText()`；`openEditor()` 打开时也校验。

---

## 六、真机测试与修复（第七 ~ 第十七轮）

真机：**HUAWEI CAS-AL50 · OpenHarmony 7.0.0.111 · API 26 · hdc `7NZBB26907001385`**

### 6.1 测试准备（安装 / 权限 / 观测手段）

- **安装**：未签名 HAP 会报 `9568320 no signature file`；必须装 build 自动签名的 `entry-default-signed.hap`
  （debug 证书，签名配置在 `build-profile.json5`）。`hdc install -r <signed.hap>` 成功（1.0.31/1000031）。
  dist 仍提供未签名 HAP。
- **观测**：`vpn-state.json` 轮询、`restart-budget-ui.json`、`watchdog.log`、`traffic.json`/`proxies.json`、
  `hilog`、`uitest dumpLayout` + `snapshot_display` 截图。
- **注意**：`hdc shell` 的流量**不经过** VPN（traffic.json 计数不变）→ 不能用 shell 的 curl/openssl 验证 VPN 分流，
  要用浏览器等普通 App + sing-box `/connections` 记录。

### 6.2 逐项功能验证（通过项）

| 项目 | 结果 |
|---|---|
| 启动 / 停止 | 点 FAB → 状态栏 VPN 图标、`vpn-tun` 30.0.0.1、`:vpn` 进程、仪表「已启动」；停止 → `phase=stopped`、`:vpn` 退出、vpn-tun 消失、desired=false |
| 流量去向 | 见 6.3 |
| 切 Clash 模式 | global → action-res ok → `clash-config.json {"mode":"global"}` → 回 Rule 也 ok |
| 策略组 / 选节点 | 打开策略组 → sing-box 组 → 选 `US 联通优选5` → `proxies.now` 生效（history 429ms） |
| 测速 | delay-req 写 10 个节点 → 逐项刷新 → done 10/10（479/869/3250/1068/1322/1338/429/611/549/452 ms） |
| 配置 UI | 配置页 / 新建配置表单（本地·远程、URL、间隔 1h/6h/24h/72h）正常 |
| 编辑配置页 | 全屏 825 行/17431 字符/JSON 有效；格式化 toast；插 `{` 变红「JSON 有误: Unexpected Object Prop in JSON」；保存被拦；返回丢弃后磁盘未变 |
| 日志页 | 12/60 行、更新时间、隐藏测速/跟随/停止日志/搜索/⋮；内容为内核启动日志（sing-box started 0.11s） |
| 设置页 | 应用 / 核心 / 服务 / 配置覆盖 / 远程控制 / 特权增强 + 关于 |
| 核心页 / 内核切换 | 官方 1.15.0-beta.1 ↔ reF1nd 1.15.0-beta.1-reF1nd 切换成功（`kernel.json` 落盘，重启保持）；reF1nd 下 VPN 也启动成功；运行中点内核 → toast「请先停止服务再切换内核」 |
| 连接面板 | 列表 + 隧道详情（tcp/tunnel、链路、规则 protectProcessNet、上下行、ID） |
| 网络质量 | 12 次采样 → 汇总「206 / 355 / 1029 ms（最小/平均/最大）」 |
| STUN | 修前 VPN 开全超时；修后 VPN 开也成功（直连） |
| WARP 一键出站 | MASQUE 启动 → 生成/更新 WARP MASQUE.json + warp-masque-identity.json → 自动切配置并启动；浏览器 google 成功，`chain=warp rule=final`，kernel.log `via outbound/warp-masque[warp]` |
| 调试报告 | 崩溃报告（历史记录 2026-12-12 TypeError walletLabel，旧版遗留）；内存不足报告（空 + 开关）；电源报告（空 + 开关） |
| 设置子页 | 服务（状态/延迟/允许绕过 VPN）、配置覆盖（自动重定向、分应用代理）、远程控制（添加服务器弹窗）、特权增强（VPN 检测「已检测到 VPN 连接」） |
| 订阅管理 | 空态/添加表单/错误 URL（HTTP 404）/真实订阅添加/立即更新/删除 |
| 清理日志 / 浏览 | 日志截断为 0（日志大小 577.2KB → 5.4KB）；工作目录 27 项 + 文件内容查看器（导出/关闭） |
| 销毁 / 恢复出厂 | 销毁：运行中拦 + 确认框（取消不变 26 项 / 确认后 17 项）；恢复出厂：确认弹窗（取消） |

### 6.3 流量去向（实测）

浏览器打开 google：

- `www.google.com:443 → US 联通优选7 > 📦 sing-box > GLOBAL`
  （rule `geosite-android proxy gfw ai games networktest => route(GLOBAL)`）
- `www.gstatic.com → US 联通优选7 > 📦 sing-box`
- 国内域名 → `DIRECT > 🇨🇳 国内流量`（rule_set cn/cnip/games-cn）
- 浏览器 Google 页面正常打开 ⇒ 分流与代理链路有效。

### 6.4 多 App 后台与 LowMemoryKill 掉线

- 连拉 browser / wechat / 抖音 / 设置 / B站 / 知乎 / 美团 / 快手 / 高德 / 拼多多 → 内存压力 level 3~5 →
  **`memmgrservice LowMemoryKill` 杀 `com.example.demo:vpn`**（pid 4024, prio=500, freedBuf=116557；同刻
  photos picker 等也被杀）；无 crash/fault 日志 → 不是我们代码崩溃/闪退。
  UI 进程全程存活；长时任务 dataTransfer 正常（check success）。
- 系统未给三方 VPN 扩展内存豁免（API24+ 宣称的专项策略本机未体现）。
- 每次被杀后 UI `handleVpnLost` 自动重建扩展（扣一次 ui 重连预算）→ 自动恢复 running。

**判死窗口的演进（实测）**：

| 阶段 | 判死阈值 | 最后心跳 → 扣预算 | 最后心跳 → running |
|---|---|---|---|
| 最初 | 12s | ~12s | ~14s+ |
| 第七轮后 | 6s | 7.03s | 10.5s |
| 第十七轮后 | **4s** | **4.91s** | **9.3s** |

其它：`handleVpnLost` 重启定时 800→**400ms**；新增 `connection.createNetConnection()`
`netCapabilitiesChange/netAvailable/netLost/netUnavailable` 监听 + `netQuickCheck` 双拍复核
（700ms / 2600ms）——实测掉线时系统**不发** net 事件（只有启动/建链时收到 avail/cap），该快路径在该场景无效；
修后仍靠 4s 阈值兜底。系统拉起新扩展耗时波动 1.3~2.6s（app 不可控）。

### 6.5 真机发现并修复的问题

| # | 问题 | 根因 | 修法 / 验证 |
|---|---|---|---|
| 1 | **`vpn-restarts.json` 出现在配置列表**（旧版遗留状态文件） | `listConfigs` 排除表漏了它；误选会把 activeConfig 写成它 → 下次启动解析失败 | 加入 `listConfigs` 排除 + `isReservedConfigName` + `Subscriptions.RESERVED_CONFIG_BASES`；重装后消失 |
| 2 | **VPN 开时 STUN 测试 4 个服务器全超时**（关时正常） | STUN 的 UDPSocket 走 tun，被配置里 `reject protocol=stun` 规则丢弃（traffic.json connections=0） | `stunQuery` 在 `sock.bind` 后 `pickDirectNet()`（带 `NOT_VPN` + `INTERNET` 的网络）→ `netHandle.bindSocket(sock)` 绑物理网络绕 tun；VPN 开着 STUN 成功（公网 119.134.102.210:11629 / 207ms） |
| 3 | **内存详情页全「—」** | 不是 /proc 读不到（日志 total=7797500、selfPss=85887 都有）；真因是 `SubValueRow(label,value)` 的 @Builder **按值传参不随 @State 刷新** | 8 行改为内联 Row、Text 直接绑 @State → 总内存 7615MB / 可用 2234 / 空闲 315 / 页缓存 2435 / Swap 3501 / 界面 PSS 82.8MB / 内核 PSS 67MB / RSS 156MB |
| 4 | **删「使用中」订阅后 activeConfig 回退到 WARP MASQUE**（界面显示 WARP 但内核还跑旧配置） | `refreshConfigs` 回退成列表第一项 | 新增 `activeBeforeSub`（添加/启用订阅前记录；selectConfig 清空），删当前订阅时回退到它 → 删除后回到 `配置 1.json` |
| 5 | **「销毁」没有二次确认**（VPN 停时点一下直接清数据） | `handleAction('wipe')` 直接 `wipeCoreData()` | 新增 `confirmWipe()` 对话框（取消→26 文件不变；确认→17 个，清成功）；运行中仍 toast「请先停止服务再销毁」 |

### 6.6 其它真机观察（非 bug）

- **订阅「用量 0」**：openssl 直拉订阅 URL，响应头只有 Date/Content-Type/Content-Length/Profile-web-page-url/
  Report-To/Nel/Cache-Control/Content-Disposition/Profile-Update-Interval/Server/cf-cache-status/CF-RAY/alt-svc
  —— **没有 `subscription-userinfo`** → 订阅源不提供用量，非解析 bug（带该头的源会走 downloadSubscription 快照）。
- **系统 Canvas 悬浮层**：偶发 `Stack [753,2031][1038,2316]`（2 个 Canvas、clickable）盖住底部 tab 栏
  （设置列被挤到 [966..1058]），点 (929,2145) 会回桌面。app 代码里没有任何 Canvas → 系统悬浮物；
  点 tab 右侧未覆盖的 (1045,2160) 可正常进设置，之后该层消失。
- 恢复出厂后 `activeConfig`、配置与 21 个内置规则集正常还原；销毁后 FAB 重启 VPN 成功（running）。

---

## 七、文件清单

| 文件 | 类型 | 说明 |
|---|---|---|
| `entry/src/main/ets/common/Resilience.ets` | 新增 | 持久化重连预算（按来源分文件、strict）+ 自愈日志 |
| `entry/src/main/ets/common/WatchdogWork.ets` | 新增 | workScheduler 注册/注销（注册与注销共用同一 WorkInfo 构造） |
| `entry/src/main/ets/watchdog/WatchdogExtension.ets` | 新增 | `WorkSchedulerExtensionAbility` 看门狗 |
| `entry/src/main/ets/vpnextension/VpnExtAbility.ets` | 改造 | 存活探针 + 两轮重建自愈 + `session`/`selfHeals` 心跳 + action/providers/clash-config tick |
| `entry/src/main/ets/entryability/EntryAbility.ets` | 改造 | 原地续期（匹配重载）、取消重试、`onMemoryLevel`、看门狗同步、后台延迟复查 |
| `entry/src/main/ets/pages/Index.ets` | 改造 | 看门狗同步、统一预算、FAILED 自动重试、后台判活、自愈记录、action 队列、UI 改版、真机修复等（本轮主要文件） |
| `entry/src/main/ets/common/VpnState.ets` | 扩展 | 心跳新增 `session` / `selfHeals` 可选字段；desired 带 ts |
| `entry/src/main/ets/common/KernelConfig.ets` | 小改 | 迁移白名单加入自愈状态文件；normalizeLocalConfig 等 |
| `entry/src/main/ets/common/Subscriptions.ets` | 小改 | `parseSubscriptionUsage`、保留名、`subscription-userinfo` 快照 |
| `entry/src/main/module.json5` | 修改 | 注册 `WatchdogExtension`（type: workScheduler） |
| `build-profile.json5` / `AppScope/app.json5` | 修改 | 版本 1.0.31 / 1000031 |

---

## 八、验证

- `hvigorw assembleHap`：**BUILD SUCCESSFUL**（ArkTS 无 error；仅原有弃用/可能抛异常类 warn）。
- HAP：301 个条目，`module.json` 中 `versionName=1.0.31`、`versionCode=1000031`，
  `extensionAbilities` = `VpnExtAbility`(vpn) + `WatchdogExtension`(workScheduler)。
- 依赖图核对：`VpnExtAbility` 的 import 闭包不含 `@kit.BackgroundTasksKit`（符合 `@ohos.net.vpnExtension` 的模块限制）。
- 五轮静态审查（reviewer + bug-hunter×8 + 自查）发现的问题均已修复（见第四节）。
- 真机（HUAWEI CAS-AL50）验证：见第六节（功能逐项 + 真机修复后复测）。
- 产物：`dist/HarmonyOS-sing-box-1.0.31-beta1-dual-unsigned.hap`，116,897,427 字节，
  SHA256 `4bf42ee197781da9ab3935f0d19472d3e32b59aa9339477a7f2a30a2dceb4dca`（与 build 产物一致）。

### 尚未在真机实测的项目

1. 看门狗 2 小时周期的实际唤醒（本轮没等到 2 小时）；
2. 内核崩溃注入（kill -9 / panic）→ 自愈两轮重建 → failed → 界面重试的完整时序；
3. 长时任务 `updateBackgroundRunning(context, bgModes)` 原地续期在目标机型上的长期表现；
4. 恢复出厂「确定恢复」的完整执行（只验证了确认弹窗与取消）；备份/恢复路径未走完；
5. 4s 阈值下长时间正常使用的误判率（本轮多次压力测试未出现误判）。

---

## 九、已知限制与遗留

- **LowMemoryKill 仍会杀 `:vpn`**：系统未给三方 VPN 扩展内存豁免；当前策略是「掉了自动恢复」，
  掉线窗口约 9.3s（判死 4.9s + 系统拉起 ~1.3~2.6s + 内核 running ~1.4s）。
  4s 阈值已是 2 拍心跳的下限，再降误判风险会变大；进一步只能靠降低扩展内存占用（RSS ~150MB）。
- workScheduler 的循环任务最小间隔 2 小时：看门狗是**兜底**，不是秒级看护；
  秒级看护靠界面进程（长时任务保活）和扩展自愈。
- `onWorkStart` 内 `startVpnExtensionAbility` 是异步的，不阻塞等待。
- 三个进程读写的预算文件已按来源拆开；同一来源内仍为单写者，无并发覆盖问题。
- 订阅「用量」依赖订阅源返回 `subscription-userinfo`；不返回的源用量为 0 属正常。
- 偶发系统 Canvas 悬浮层盖住底部 tab 栏（非本 app 代码）。
- 出问题先看 `files/watchdog.log`、`files/vpn-selfheal.log`、`files/restart-budget-*.json`。
