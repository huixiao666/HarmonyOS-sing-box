# sing-box（HarmonyOS 客户端）版本变更与修复总览（1.0.10–1.0.14）

> 合并来源：`CHANGELOG.md`、`BUGFIX-1.0.10.md`、`1.0.10 到 1.0.14 各版本的修复.md`
> 主覆盖范围：1.0.10 → 1.0.14（alpha.16 双内核）
> 文档性质：三份源文件的去重合并稿，不引入源文件之外的新事实；数字、哈希、路径、函数名一律照抄。

---

## 1. 文档说明

### 1.1 来源文件与内容定位

| 文件 | 内容定位 | 实际覆盖版本 | 在本总览中的去向 |
|---|---|---|---|
| `CHANGELOG.md` | 版本时间线（时间倒序），每版「修复 / 优化 / 校验」小节，附维护备忘（版本号两处、发版流程、配置自检、手机侧排查入口） | 1.0.1 → 1.0.25 | §2 总览、§3 逐版章节、附录 D |
| `BUGFIX-1.0.10.md` | 1.0.9 包体审计 + 1.0.10 起的逐条缺陷详解（编号 1–81，含现象、根因、修法、验证），并含「留待后续」对账清单 | 1.0.9（审计基线）、1.0.10 → 1.0.25 | §3 条目骨架、附录 C、附录 D.2 |
| `1.0.10 到 1.0.14 各版本的修复.md` | 面向使用与维护的说明书：模块组成、安装、界面、内核与订阅、WARP/MASQUE、状态机、排障、构建发版；其 §10 为 1.0.10–1.0.14 版本摘要表 | 1.0.10 → 1.0.14 | §2 总览、§3 背景与校验、附录 B、附录 C |

### 1.2 三份源文件的内容关系

三者不是并列关系，而是同一批事实的三层表述：

1. **`BUGFIX-1.0.10.md` = 详解层**：按审计顺序编号（1–81），逐条给出函数/字段名、错误串、修法细节，是唯一带连续编号与「留待后续」对账的源文件。它是本总览的条目骨架。
2. **`CHANGELOG.md` = 时间线层**：按版本倒序给每版一段，条目比 BUGFIX 粗，但独有「优化 / 清理 / 校验 / 待补」视角与构建耗时、产物字节、SHA256、`module.json` 复核等交付数据。
3. **`1.0.10 到 1.0.14 各版本的修复.md` = 背景层**：尽管文件名指向「各版本的修复」，实际正文是使用与维护说明书；其 §10 才是 1.0.10–1.0.14 的逐版修复摘要表，§4.5 是 1.0.11 的返回键层序，§11 是已知限制与待决项。版本修复内容与 BUGFIX、CHANGELOG 同源，但补足了模块划分、数据目录、双内核差异、配置合并规则、状态机与发版流程等背景。

因此合并策略是：**以 BUGFIX 的条目为骨架，用 CHANGELOG 补齐后果描述、优化项与校验数据，用说明书补齐背景、待决项与冲突说明**；三层重合处只保留一条。

### 1.3 覆盖版本范围

- **主章节（1.0.10–1.0.14）**：对应 `BUGFIX-1.0.10.md` 编号 1–16 的 16 条修复，逐条展开为根因 / 后果 / 修法 / 校验，共 24 条编号条目（含 1.0.10 的 3 条优化）。
- **窗口外保留**：
  - 1.0.1–1.0.4：`CHANGELOG.md` 有记录，收于附录 D.1（不编号）。
  - 1.0.5–1.0.9：三份源文件均无更新记录，仅 1.0.9 有包体审计数据，收于附录 C 与 D.1。
  - 1.0.15–1.0.25：`BUGFIX-1.0.10.md` 编号 17–81 与 `CHANGELOG.md` 均完整记录，收于附录 D.2（66 条编号条目）。
- 保留窗口外版本的理由：这些条目在源文件中均为实质性修复，删除即造成内容丢失；降级为附录可在不扩大主范围的前提下保真。

### 1.4 合并原则

1. **同一修复只出现一次**：`CHANGELOG` 与 `BUGFIX` 对同一条目各写一次（前者偏现象与后果，后者偏根因与函数），合并为一条并取信息并集。
2. **摘要与清单不另起条目**：说明书的版本摘要表并入 §2 总览表；返回键层序并入 1.0.11 条目；已知限制并入附录 C 待决项表。
3. **编号重排并括注原号**：新编号为「版本-序号」（如 `1.0.14-03`），条目后括注源文件原编号（如 `原 BUGFIX #13`）。源文件二（BUGFIX）的编号在 1.0.10 的两节与第七节（1.0.12）各起一次局部序号，自第八节起连续编到 81，合并后统一按新编号。
4. **数据保真**：版本号、`versionCode`、SHA256、字节数、构建耗时、文件路径、函数/字段名、错误码与错误串逐字照抄；不做规范化、不四舍五入、不换算单位（MB / 字节按源文件原样并存）。
5. **不补写**：源文件未给出的字段（如 1.0.11–1.0.14 的 `module.json` 复核仅 BUGFIX 有、CHANGELOG 无的产物路径）只写有的部分，缺项留空，不推断、不补日期。
6. **条目字段**：根因、后果、修法为固定三段；「校验」段仅在源文件给出该条目专属数据时出现（如「每天少约 2.9 万次 proxies 写入」「5 s → 12 s」），逐版构建数据统一放在各版章末「校验与产物」小节，避免重复。

---

## 2. 版本总览

### 2.1 版本总览表（1.0.10–1.0.14）

| 版本号 | 主题 | 关键修复数量 | 构建 / 产物信息 |
|---|---|---|---|
| 1.0.10 | alpha.16 双内核 · 稳定性与 IO 优化 | 4 修复 + 3 优化（共 7 条） | release BUILD SUCCESSFUL（17 s），未签名 HAP 111,356,517 字节；debug BUILD SUCCESSFUL（35 s），112,303,128 字节；SHA256 `4a293b1cb3ed1df4b9dc172eaa2b759d46197209fb7a5e8e11709206458033d0`；`module.json`：`com.singuedene.singbox` / 1.0.10 / 1000010 / `debug: false` / `buildMode: release` |
| 1.0.11 | alpha.16 双内核 · 返回键适配 | 1 修复 | release BUILD SUCCESSFUL（18.6 s），未签名 HAP 111,357,589 字节；SHA256 `75a11ca7177e57fbe97cfc62c2d0e55f19485c7a0416aa0957bebc29eeb09451`；`module.json`：`com.singuedene.singbox` / 1.0.11 / 1000011 / `debug: false` / `buildMode: release` |
| 1.0.12 | alpha.16 双内核 · 请求与生命周期收尾 | 7 修复 | release BUILD SUCCESSFUL（19.4 s），未签名 HAP 111,358,797 字节；SHA256 `ded8647c9dedfbc4f218125889cf32ef739206e0410315596716e09f5d311407`；`module.json`：`com.singuedene.singbox` / 1.0.12 / 1000012 / `debug: false` / `buildMode: release` |
| 1.0.13 | alpha.16 双内核 · 请求并发与启停竞态 | 3 修复 | release BUILD SUCCESSFUL（19.4 s），未签名 HAP 111,359,265 字节；SHA256 `f4828a75eb716b0eaf195137e795b1a2970b5d9668e176ce832f414e581304a6`；`module.json`：`com.singuedene.singbox` / 1.0.13 / 1000013 / `debug: false` / `buildMode: release` |
| 1.0.14 | alpha.16 双内核 · 订阅链路深挖 | 6 修复 | release BUILD SUCCESSFUL（19.3 s），未签名 HAP 111,360,969 字节；SHA256 `88ecdded9af16b6f10cd58212773ca43e402c0f2c6cc1f4d4bb56560aa30d70a`；`module.json`：`com.singuedene.singbox` / 1.0.14 / 1000014 / `debug: false` / `buildMode: release` |

### 2.2 产物衔接与体积基线

| 版本 | 产物 | 时间 | 字节 | 说明 |
|---|---|---|---|---|
| 1.0.9（审计对象） | `dist/HarmonyOS-sing-box-1.0.9-alpha16-dual-unsigned.hap` | 2026-12-08 12:20 | 111,113,914 | 审计基线包，`debug: true`、`buildMode: debug` |
| 1.0.10 | `dist/HarmonyOS-sing-box-1.0.10-alpha16-dual-unsigned.hap` | 2026-12-09 11:24 | 111,356,517 | 本轮首个 release 交付包 |
| 1.0.11 | `dist/HarmonyOS-sing-box-1.0.11-alpha16-dual-unsigned.hap` | 2026-12-09 11:27 | 111,357,589 | 1.0.10 之后 3 分钟产出 |

### 2.3 体积构成（1.0.9 包体审计结论）

| 项 | 值 | 判断 |
|---|---|---|
| 包名 / 版本 | `com.singuedene.singbox` / 1.0.9 (1000009) | 正常 |
| 构建模式 | `debug: true`、`buildMode: debug` | 调试包，非交付形态 |
| 签名 | 未签名 | 需自签后才能装（既有流程如此） |
| ABI | 仅 `arm64-v8a` | 与 deviceTypes 里的 `2in1` 冲突 |
| 内核 | `libentry.so` 53.2 MB + `libkernel_official.so` 50.4 MB | 两者均已在打包期 strip，无调试段 |
| 其它 | `libc++_shared` 1.26 MB、`modules.abc` 0.87 MB、内嵌 chat Web 资源约 4 MB | — |

体积构成：两个 Go 内核合计约 103 MB，占 93%。因此 debug → release 只省约 0.9 MB（112.3 MB → 111.4 MB），想显著减小只能走单内核打包或 Go 侧裁剪，靠切换构建模式无解。

---

## 3. 逐版章节（1.0.10 → 1.0.14）

### 3.1 1.0.10 — alpha.16 双内核 · 稳定性与 IO 优化

主题覆盖稳定性收口与 IO 降噪：连接对象回收、长时任务取消监听、NAPI 入参校验、内网地址残留、状态文件去重落盘、后台标记 TTL、构建脚本可移植。

#### 3.1.1 缺陷修复

##### 1.0.10-01 VPN 连接对象泄漏（`VpnExtAbility.ets` · 原 BUGFIX #1）

- **根因**：`conn.create()` 失败后直接退避重建，旧 `VpnConnection` 从未 `destroy()`；被新连接顶替与外层异常路径同样不回收。
- **后果**：重试两次最多漏 3 个连接对象。
- **修法**：新增 `dropConnection()`，三条路径统一回收。

##### 1.0.10-02 长时任务取消监听从未注册（`EntryAbility.ets` · 原 BUGFIX #2）

- **根因**：`maybeRetryKeepAlive()` 定义了却没人调用，`onDestroy` 里的 `off('continuousTaskCancel')` 也无对应 `on`。
- **后果**：系统因低流量取消 dataTransfer 任务后，只能等 8 分钟的续命定时器。
- **修法**：`onCreate` 注册监听，取消即触发一次补申请。

##### 1.0.10-03 NAPI 入参未校验（`napi_init.cpp` · 原 BUGFIX #3）

- **根因**：`sbStart` / `sbSetLogDir` / `sbProbeTun` / `sbBindSocket` 直接取 `argv[0]`，缺参时错误码被忽略。
- **后果**：静默传入空串或 -1，报错被静默吞掉。
- **修法**：补 `argc` / 空值 / 类型校验并返回明确错误串。

##### 1.0.10-04 内网 IP 残留（`ClashApi.ets` · 原 BUGFIX #4）

- **根因**：默认 base 写死成某个个人局域网地址（`http://192.168.x.x:9090`）。
- **后果**：实际调用方都显式传 `127.0.0.1`，但默认值仍是个人局域网地址（默认值应同源）。
- **修法**：默认值改为同源地址；顺带删掉空转的 `pad()`。

#### 3.1.2 优化

##### 1.0.10-05 状态文件去重落盘（`VpnExtAbility.ets` · 原 BUGFIX #5）

- **根因**：`traffic.json` 每秒、`proxies.json` 每 3 秒无条件写一次（原为每 3 s / 1 s 无条件写）。
- **后果**：空闲态也在持续写盘，产生大量无效 IO。
- **修法**：改为内容比对，未变化不写；`proxies.json` 还额外检查文件是否存在（防止用户清理日志后不再重建）。
- **校验**：按空闲态估算，每天少约 2.9 万次 proxies 写入。

##### 1.0.10-06 后台标记加 TTL（`VpnState.ets` / `EntryAbility.ets` · 原 BUGFIX #6）

- **根因**：`ui-bg` 标记原本只判存在，界面进程被系统杀死时来不及清标记。
- **后果**：扩展会永久按「后台」降频。
- **修法**：写入时间戳、读侧 30 分钟过期，并在 8 分钟续命时刷新时间戳（CHANGELOG 表述为「30 分钟 TTL，并在长时任务续命时刷新」）。

##### 1.0.10-07 构建脚本可移植（`cpp/CMakeLists.txt` · 原 BUGFIX #7）

- **根因**：硬编码 `E:/1/tools/node-v24.23.0-win-x64` 与 `E:/1/tools/patch-tls.js`。
- **后果**：换目录 / 换机器构建直接失败。
- **修法**：改为相对工程根解析（6 级 `..` 到工程根），并回退 `DEVECO_HOME`、DevEco 默认安装路径；找不到时 `FATAL_ERROR` 而不是静默跳补丁。

#### 3.1.3 校验与产物

- debug 模式：BUILD SUCCESSFUL（35 s），产物 112,303,128 字节（未签名）
- release 模式：BUILD SUCCESSFUL（17 s），产物 111,356,517 字节（未签名）
- `module.json` 复核：`com.singuedene.singbox` / 1.0.10 / 1000010 / `debug: false` / `buildMode: release`
- SHA256：`4a293b1cb3ed1df4b9dc172eaa2b759d46197209fb7a5e8e11709206458033d0`
- 构建后已把 `build-profile.json5` 与 `AppScope/app.json5` 恢复为测试配置（`com.example.demo` / 1.0.10）
- 体积结论：release 相对 debug 只省约 0.9 MB（112.3 MB → 111.4 MB）；93% 体积是两个已 strip 的 Go 内核，要显著变小需改单内核打包
- 待补：1.0.5 ~ 1.0.9 的更新记录缺失，需按发版产物回溯补齐

---

### 3.2 1.0.11 — alpha.16 双内核 · 返回键适配

本版只有一条修复，但影响所有页面的退出行为。

##### 1.0.11-01 按返回键直接退出应用（`Index.ets` · 原 BUGFIX 第六节 / 原 CHANGELOG 1.0.11）

- **现象**：任意页面按返回键直接退出应用，弹层（配置列表、连接详情、日志菜单等）不会关。
- **根因**：`Index` 页从未实现 `onBackPress()`。整个工程搜不到 `onBackPress` / `onBackPressed`；`pages/Index.ets` 的 `@Entry` 组件没有覆盖页面级返回回调，页面栈只有这一个页面，系统收到返回键就把它弹掉 → 直接退出。
- **修法**：在 `Index` 增加 `onBackPress(): boolean`，按 `build()` 里弹层的叠放顺序**倒序**关闭，即用户看到的最上层先关：
  1. 删除确认
  2. WARP 对话框
  3. 配置列表
  4. 订阅 / 新建配置
  5. 质量测试
  6. 节点分组
  7. 日志级别菜单
  8. 日志详情
  9. 文件查看
  10. 目录浏览
  11. 恢复出厂确认
  12. 聊天页
  13. 仪表盘设置
  14. 配置菜单
  15. 服务状态
  16. 远程 / Token 对话框
  17. 子页面
  18. 内存详情
  19. 连接详情
  20. 流量面板
  21. 连接列表
  22. 文件编辑
  23. 选择器
  24. 日志搜索
  25. 非首页页签回首页
- **边界**：只有「首页且无任何浮层」时才返回 `false`，交回系统正常退出。
- **随层清理**（BUGFIX 补充）：WARP 层调 `closeWarp()`（停轮询）；文件查看层清 `fileViewRel`；日志搜索层清空查询并 `rebuildLogLines()`。
- **说明**（说明书 §4.5 补充）：关闭 WARP 对话框会停止端点轮询，但不会清除身份缓存。

#### 3.2.1 校验与产物

- release BUILD SUCCESSFUL（18.6 s）；未签名 HAP 111,357,589 字节
- SHA256：`75a11ca7177e57fbe97cfc62c2d0e55f19485c7a0416aa0957bebc29eeb09451`
- `module.json` 复核：`com.singuedene.singbox` / 1.0.11 / 1000011 / `debug: false` / `buildMode: release`
- 构建后已把构建配置恢复为测试配置
- 产物：`dist/HarmonyOS-sing-box-1.0.11-alpha16-dual-unsigned.hap`（2026-12-09 11:27，111,357,589 字节）

---

### 3.3 1.0.12 — alpha.16 双内核 · 请求与生命周期收尾

源文件二（BUGFIX）对本轮的描述是「按『边改边修』又清了一批」，共 7 条，全部集中在请求并发控制、日志可用性与能力生命周期。

##### 1.0.12-01 `loadGroups()` 请求堆叠（`Index.ets` · 原 BUGFIX 第七节 #1/ 原 CHANGELOG 1.0.12）

- **根因**：VPN 模式下主进程本就连不上 9090，每 2 秒仍发起一次 5 秒超时的请求，且无在途保护。
- **后果**：慢请求互相堆叠，越堆越多。
- **修法**：VPN 模式直接读扩展写出的 `proxies.json`；非 VPN 模式加 `groupsInFlight` 锁。

##### 1.0.12-02 HTTP 客户端泄漏（`Index.ets` · 原 BUGFIX 第七节 #2）

- **根因**：`openConns()` 与 `setMode()` 只在成功分支 `client.destroy()`。
- **后果**：请求抛错时漏掉 http 客户端。
- **修法**：改写为 `finally` 销毁。

##### 1.0.12-03 页面定时器可能重复（`Index.ets` · 原 BUGFIX 第七节 #3）

- **根因**：`build()` 的 `onAppear` 若重复触发，新 `setInterval` 会覆盖 `timerId`，旧定时器永远清不掉。
- **后果**：多个 500 ms 定时器并存，只有最后一个能被清理。
- **修法**：挂新定时器前先清旧的。

##### 1.0.12-04 外部配置关闭日志（`KernelConfig.ets` · 原 BUGFIX 第七节 #4）

- **根因**：外部配置带 `log.disabled: true` 时 `kernel.log` 不生成。
- **后果**：日志页与排障全黑，无现场可看。
- **修法**：`withKernelLog()` 统一置 `disabled = false`。

##### 1.0.12-05 启动失败 / 超时不停内核（`Index.ets` / `VpnExtAbility.ets` · 原 BUGFIX 第七节 #5）

- **根因**：本地 30 秒超时、VPN 扩展 20 秒超时、运行中内核消失，三条路径原先只改状态、不停内核。
- **后果**：可能留下继续运行的实例（「偷偷在跑」），配置与端口被占用。
- **修法**：三处统一补 `sbStop()`。

##### 1.0.12-06 停止失败状态不复位（`Index.ets` · 原 BUGFIX 第七节 #6）

- **根因**：`stopKernel()` 的 `sbStop()` 抛错会跳过后续状态复位。
- **后果**：界面卡在「已启动」。
- **修法**：状态复位移到 `finally`。

##### 1.0.12-07 崩溃观察者重复注册（`EntryAbility.ets` · 原 BUGFIX 第七节 #7）

- **根因**：`errorManager.on('error', ...)` 返回值未保存、从未 `off`。
- **后果**：能力重建会叠加观察者并重复记崩溃日志。
- **修法**：保存 `observerId`，`onDestroy` 注销。

#### 3.3.1 校验与产物

- release BUILD SUCCESSFUL（19.4 s）；未签名 HAP 111,358,797 字节
- SHA256：`ded8647c9dedfbc4f218125889cf32ef739206e0410315596716e09f5d311407`
- `module.json` 复核：`com.singuedene.singbox` / 1.0.12 / 1000012 / `debug: false` / `buildMode: release`

---

### 3.4 1.0.13 — alpha.16 双内核 · 请求并发与启停竞态

本版三条都是「时序窗口」类缺陷：请求没有在途保护、异步回调与会话状态错配。

##### 1.0.13-01 扩展统计请求堆叠（`VpnExtAbility.ets` · 原 BUGFIX #8 / 原 CHANGELOG 1.0.13）

- **根因**：`statsTick` 每秒、`proxiesTick` 每 3 秒发起一次 HTTP，超时都是 2 秒；内核卡顿时上一轮没回来，下一轮又发。
- **后果**：单次请求超过间隔时请求持续堆叠。
- **修法**：加 `statsInFlight` / `proxiesInFlight`，在途时跳过该轮。

##### 1.0.13-02 VPN 启停竞态（`Index.ets` · 原 BUGFIX #9）

- **根因**：`startVpn()` 的 `startVpnExtensionAbility().then()` 是异步的，用户快速点停止后，回调仍会把 `vpnOn/running` 写回 true。
- **后果**：界面显示「已启动」但实际已停。
- **修法**：引入 `vpnSession` 会话号，`stopVpn()` 递增；回调回来发现会话号变了就丢弃。

##### 1.0.13-03 本地内核启停竞态（`Index.ets` · 原 BUGFIX #10）

- **根因**：`startLocalKernel()` 最多等 30 秒，期间用户点停止，循环仍会在 `st === 2` 时把状态写成「已启动」。
- **后果**：已停止的实例被写成运行态，界面与真实状态背离。
- **修法**：引入 `kernelSession`，`stopKernel()` 与切 VPN 时递增，循环每轮校验。

#### 3.4.1 校验与产物

- release BUILD SUCCESSFUL（19.4 s）；未签名 HAP 111,359,265 字节
- SHA256：`f4828a75eb716b0eaf195137e795b1a2970b5d9668e176ce832f414e581304a6`
- `module.json` 复核：`com.singuedene.singbox` / 1.0.13 / 1000013 / `debug: false` / `buildMode: release`

---

### 3.5 1.0.14 — alpha.16 双内核 · 订阅链路深挖

本版首次系统清理订阅链路：路径安全、响应类型、base64 折行、官方内核更新语义、provider 残留、静态配置模板。6 条缺陷全部位于 `Subscriptions.ets` / `Index.ets`。

##### 1.0.14-01 provider 标签路径污染（`Subscriptions.ets` / `Index.ets` · 原 BUGFIX #11）

- **根因**：标签直接取自订阅名，含 `/` 会变成嵌套路径、含 `..` 会越出 `providers/`。
- **后果**：订阅原文被写到子目录甚至沙箱外，路径不可预期。
- **修法**：新增 `sanitizeTag()`，订阅创建时即规范化；`providerFilePath()` 再做一层兜底。

##### 1.0.14-02 订阅返回二进制时内容变垃圾（`Subscriptions.ets` · 原 BUGFIX #12）

- **根因**：`downloadSubscription()` 未声明 `expectDataType: STRING`，机场回 octet-stream 时 `result.toString()` 得到 `[object ArrayBuffer]`。
- **后果**：订阅会被写成垃圾内容，后续解析必然失败。
- **修法**：声明响应类型；同时加 8 MB 上限。

##### 1.0.14-03 带折行的 base64 节点列表解不开（`Subscriptions.ets` · 原 BUGFIX #13）

- **根因**：base64 节点列表带折行时解码失败。
- **后果**：整份订阅解析为空。
- **修法**：解码前先去掉换行 / 空白。

##### 1.0.14-04 官方内核下更新订阅无效（`Index.ets` · 原 BUGFIX #14）

- **根因**：旧实现只写 provider 文件，而官方内核根本不读 provider。
- **后果**：更新等于没发生，节点始终是旧的。
- **修法**：改为重新下载、解析节点并重写静态配置（`buildStaticSubscriptionConfig()`）。

##### 1.0.14-05 删订阅不清理 provider 文件（`Index.ets` · 原 BUGFIX #15）

- **根因**：删除订阅时未删对应的 provider 文件。
- **后果**：`providers/*.nodes.json` 永久残留，`providers/` 越积越多。
- **修法**：删除订阅时一并删除 provider 文件。

##### 1.0.14-06 静态配置模板硬编码（`Subscriptions.ets` · 原 BUGFIX #16）

- **根因**：`buildStaticSubscriptionConfig()` 写死自动组名 `🟢 自动-测速`。
- **后果**：自定义模板会留下悬空成员引用。
- **修法**：改为动态识别 urltest / 含「自动」的组，没有就自建；`providers` 字段改用结构化删除，不再依赖正则。

#### 3.5.1 校验与产物

- release BUILD SUCCESSFUL（19.3 s）；未签名 HAP 111,360,969 字节
- SHA256：`88ecdded9af16b6f10cd58212773ca43e402c0f2c6cc1f4d4bb56560aa30d70a`
- `module.json` 复核：`com.singuedene.singbox` / 1.0.14 / 1000014 / `debug: false` / `buildMode: release`
- 产物：`dist/HarmonyOS-sing-box-1.0.14-alpha16-dual-unsigned.hap`（体积 111,360,969 字节；时间源文件未给出）

---

## 4. 附录 A：跨版本共性问题索引

同一根因在不同版本反复出现，是这套代码的主要缺陷形态。以下小节按主题归并，括注出现的版本与条目号；同一主题的修法在各版逐步收敛（例如原子写从「局部临时文件 + rename」收敛到统一入口 `writeTextAtomic` / `writeBytesAtomic`）。

### A.1 原子写与半截文件

- **共性根因**：`TRUNC` 与 `WRITE` 之间存在空文件窗口；读侧多为单次读、无容错。
- **收敛路径**：1.0.16 引入 `writeTextAtomic`（订阅账本、provider 原文、`Index.writeTo`）→ 1.0.17 覆盖配置派生（`vpn-config.json` / `vpn-active.json`）→ 1.0.18 覆盖心跳（`VpnState.writeVpnState`）→ 1.0.20 新增 `writeBytesAtomic`（规则集）→ 1.0.24 反向修正：内核以 `O_APPEND` 持有 fd 的日志文件不可在运行期用「写 `.tmp` + `rename`」覆盖。
- **涉及条目**：1.0.16-03、1.0.16-07、1.0.17-02、1.0.18-08、1.0.20-06、1.0.24-01。

### A.2 响应类型 `expectDataType: STRING` 与 `[object ArrayBuffer]`

- **共性根因**：中间层或错误页回 octet-stream 时 `resp.result` 是 ArrayBuffer，`toString()` 只能得到 `[object ArrayBuffer]`。
- **收敛路径**：1.0.14 先在订阅下载处声明（并加 8 MB 上限）→ 1.0.15 一次补齐 6 处（`ClashApi.requestText`、`Index.loadStats`、`Index.openConns`、`Subscriptions.fetchSubscriptionUsage`、`VpnExtAbility.statsTick`、`VpnExtAbility.proxiesTick`），因为该串还会被写进 `traffic.json` / `proxies.json`。
- **涉及条目**：1.0.14-02、1.0.15-01。

### A.3 订阅持久化与路径安全

- **共性根因**：订阅名 / 标签 / 配置名直接参与文件路径拼接，未做字符与长度约束；账本（`this.subs`）与磁盘文件缺少一致性检查。
- **收敛路径**：1.0.14 新增 `sanitizeTag()` + `providerFilePath()` 兜底 → 1.0.16 补 `sanitizeConfigFile()`（剥目录、去 `..`、限长）并统一 `writeTextAtomic` → 1.0.18 补 `trojan://` / `ss://` 解析（此前非 vless 节点被静默丢弃）→ 1.0.19 补切换前 `fs.accessSync` 校验、删除后写回守卫、`proxies` 顶层键、reality 参数、tag 去重 → 1.0.21 把损坏文件改名 `.corrupt` 留档而不是用空数组覆盖。
- **涉及条目**：1.0.14-01、1.0.14-03、1.0.14-04、1.0.14-05、1.0.14-06、1.0.16-01、1.0.16-02、1.0.16-04、1.0.18-07、1.0.19-04、1.0.19-05、1.0.19-07、1.0.19-08、1.0.19-09、1.0.21-05。

### A.4 日志链路：裁剪、短读、水位

- **共性根因**：日志读写混用字节长度与字符串长度；裁剪策略与内核 `O_APPEND` 持有 fd 的写模型冲突。
- **收敛路径**：1.0.12 先修 `log.disabled` 导致日志不生成 → 1.0.15 修「启动重试时仍裁剪」导致失败现场被搬成 `kernel.prev.log` 并裁到 256 KB → 1.0.17 又因 `fresh` 参数位置错误引入无限重试回归 → 1.0.19 修 `readSync` 短读与 `lastLogSize` 水位 → 1.0.20 修 `trimRuntimeLog` 短读解出 `\u0000` → 1.0.24 新增 `running` 参数把裁剪收敛到「启动前一次 + 停止后一次」，并删除两个 30 s 运行期定时器。
- **涉及条目**：1.0.12-04、1.0.15-02、1.0.17-01、1.0.19-06、1.0.20-08、1.0.24-01。

### A.5 定时器、句柄与世代号

- **共性根因**：`setTimeout` / `setInterval` 未保存句柄、未记世代，重复调度时后落地的覆盖先落地的；页面销毁后回调仍写已销毁的 `@State`。
- **收敛路径**：1.0.12 先清再挂 → 1.0.18 把长时任务 start/stop 收敛为单一 Promise 串行队列 → 1.0.19 补 `stopWarpPoll()` 与 `vpnRestartTimer` / `vpnResumeTimer` 句柄 → 1.0.20 补 `retryTimer` 与 `destroyed` 标志 → 1.0.22 补 `warpDeferTimer` → 1.0.23 补 `warpTunnelTimer` + `warpTunnelGen` 世代号。
- **涉及条目**：1.0.12-03、1.0.18-06、1.0.19-02、1.0.20-05、1.0.22-02、1.0.23-01。

### A.6 生命周期与竞态：会话号、串行化、fd 复用

- **共性根因**：异步回调落地时不校验「当前会话是否仍是发起时的会话」；`sbStop()` 是异步通知，不等于已退出。
- **收敛路径**：1.0.10 先补长时任务取消监听 → 1.0.12 补三处 `sbStop()`、`finally` 复位、观察者注销 → 1.0.13 引入 `vpnSession` / `kernelSession` / `statsInFlight` → 1.0.18 长时任务串行化 → 1.0.19 停止回调补会话校验、启动成功闭环 `starting` → 1.0.20 补 `openConnectionAfterStaleStop()`、取消回调入队、`destroyed` 守卫 → 1.0.21 重试改为重建新 fd，避免复用已关闭的 tun fd 号。
- **涉及条目**：1.0.10-02、1.0.12-05、1.0.12-06、1.0.12-07、1.0.13-01、1.0.13-02、1.0.13-03、1.0.18-06、1.0.19-01、1.0.19-03、1.0.20-03、1.0.20-04、1.0.20-05、1.0.21-01。

### A.7 MASQUE / WARP：端点解析与身份缓存

- **共性根因**：MASQUE 与 WireGuard 共用端点拆分与回落逻辑，默认端口、备用端点、CIDR 前缀、IPv6 方括号各自处理不一致；身份缓存过期语义写成滑动窗口。
- **收敛路径**：1.0.15 补空地址校验、备用端点动态选择 → 1.0.16 自检改读扩展落盘的 `proxies.json` / `traffic.json`（VPN 模式下主进程连不上 9090）→ 1.0.18 修 IPv6 端点解析与叠加配置引用重映射 → 1.0.19 用 `withPrefix()` 消除重复前缀 → 1.0.20 端点拆分增加 `defaultPort` 参数（MASQUE 传 443）→ 1.0.22 修 90 秒超时只在分支内、延迟启动链不可取消、重复点击 → 1.0.23 修自检定时器世代、坏缓存不失效、7 天过期改 `issued_at` → 1.0.24 / 1.0.25 清理死代码。
- **涉及条目**：1.0.15-03、1.0.15-04、1.0.16-05、1.0.16-06、1.0.16-07、1.0.18-04、1.0.18-05、1.0.19-10、1.0.20-07、1.0.22-01、1.0.22-02、1.0.22-03、1.0.23-01、1.0.23-02、1.0.23-03、1.0.24-02、1.0.25-01。

### A.8 配置派生与配置管理

- **共性根因**：配置目录（`filesDir` 根 / `ctxDir()` / `files/<kernel>/`）三种写法混用；配置与 UI 设置共用同一目录而未隔离；派生配置缺段时静默跳过关键改写。
- **收敛路径**：1.0.17 修 `writeDefaultTo` / `shareConfigFile` 的目录错误、保存前 `JSON.parse` 校验、编辑对象错位 → 1.0.19 缺 `route` / `dns` 段时新建对象（否则表现为「已连接但没网」）→ 1.0.21 排除 `ui-settings.json`、删除激活配置时同步清理订阅账本、路径迁移加边界判断、导入配置加结构校验与 8 MB 上限 → 1.0.22 迁移写 `.migrated` 标记、UI 设置兜底改 `config.json`。
- **涉及条目**：1.0.17-03、1.0.17-04、1.0.17-05、1.0.17-06、1.0.19-11、1.0.21-02、1.0.21-03、1.0.21-04、1.0.21-06、1.0.22-04、1.0.22-05。

### A.9 资源泄漏：VpnConnection 与 HttpRequest

- **共性根因**：错误分支只改状态不清资源；`client` 声明在 `try` 内导致 `catch` 拿不到引用。
- **收敛路径**：1.0.10 新增 `dropConnection()` → 1.0.12 客户端销毁移入 `finally` → 1.0.18 测速超时从 5 s 放宽到 12 s（内核 `/delay?timeout=10000` 本身要 10 s）、`fail()` 补 `dropConnection` → 1.0.20 `healthCheck` 改为复用 `fail()`、`statsTick` / `proxiesTick` 的 `client` 提到 `try` 外。
- **涉及条目**：1.0.10-01、1.0.12-02、1.0.18-01、1.0.18-03、1.0.20-01、1.0.20-02。

### A.10 UI 状态机与数据展示

- **共性根因**：界面状态位（`starting` / `vpnOn` / `warpBusy`）与真实服务状态由不同异步路径写入，缺少守卫。
- **收敛路径**：1.0.11 补返回键层序 → 1.0.17 日志导出改原文、内存交换分区不再被 `hidebug` 覆盖 → 1.0.18 `ForEach` key 加连接 `id`、空文件显示「（空文件）」、VPN 模式测速前置拦截 → 1.0.19 启动成功闭环 `starting` → 1.0.22 重复点击守卫。
- **涉及条目**：1.0.11-01、1.0.17-07、1.0.17-08、1.0.18-09、1.0.19-03、1.0.22-03。

### A.11 构建与文档可维护性

- **构建**：1.0.10 把 `cpp/CMakeLists.txt` 的 `E:/1/tools/...` 硬编码改为相对工程根解析（并回退 `DEVECO_HOME`、DevEco 默认安装路径，找不到时 `FATAL_ERROR`）。
- **文档**：1.0.5 ~ 1.0.9 更新记录缺失（CHANGELOG「待补」、BUGFIX 第五节「文档缺口」、说明书 §11 三处同源），需按发版产物回溯补齐；`BACKLOG.md` 仍是空表。
- **口径冲突**：说明书 §5.1 指出 `CHANGELOG` 1.0.3 中「`libentry` = 官方、`libkernel_official` = reF1nd」的表述与代码相反，以说明书为准（`libentry.so` = reF1nd，`libkernel_official.so` = 官方）。
- **涉及条目**：1.0.10-07。

---

## 5. 附录 B：配套技术背景（源文件三）

本附录保留说明书中的背景章节，供理解 §§3 的修复落点与校验口径；不包含新事实。

### B.1 应用能力与模块组成

应用能力：
- 在 HarmonyOS 手机上运行 sing-box 内核，通过系统 VPN（tun）接管全局流量。
- 支持本地配置文件、远程订阅、节点分组、延迟测速、连接列表、实时流量与内核日志。
- 内置 WARP 一键出站（MASQUE / 443），手机独立运行，不需要电脑配合。
- 双内核打包：默认 `reF1nd` 内核（支持订阅 providers），可切换官方内核（订阅需展开成静态节点）。

| 模块 | 位置 | 职责 |
|---|---|---|
| 主界面 | `entry/src/main/ets/pages/Index.ets` | 仪表、日志、工具、设置四个页签与全部弹层 |
| VPN 扩展 | `entry/src/main/ets/vpnextension/VpnExtAbility.ets` | 创建 tun、保护进程流量、拉起内核、写心跳 |
| 能力入口 | `entry/src/main/ets/entryability/EntryAbility.ets` | 前后台、长时任务、崩溃防护、系统栏配色 |
| 配置生成 | `entry/src/main/ets/common/KernelConfig.ets` | 规则集落盘、日志参数、VPN 配置派生、内核切换 |
| 订阅 | `entry/src/main/ets/common/Subscriptions.ets` | 下载 / 解析订阅、生成 provider 或静态节点 |
| WARP | `entry/src/main/ets/common/Warp.ets` | WireGuard / MASQUE 配置拼装 |
| 原生桥 | `entry/src/main/cpp/napi_init.cpp` | 暴露 `sbStart` / `sbStop` / `sbState` / `sbStats` 等 NAPI |
| 内核 | `libentry.so`（reF1nd）、`libkernel_official.so`（官方） | Go 编译的 sing-box + 桥接层 |

### B.2 安装前置与签名

- HarmonyOS 6 / API 26 设备（`compatibleSdkVersion` / `targetSdkVersion` 均为 26.0.0）。
- 仅提供 `arm64-v8a` 原生库，x86_64 设备（部分 2in1）无法安装。
- 发布 HAP **未签名**，必须先自签。
- 工程默认使用 DevEco Studio 的调试证书：`C:\Users\<用户>\.ohos\config\default_Demo_*.p12 / .cer / .p7b`；`build-profile.json5` 的 `signingConfigs` 已指向这套材料，用 DevEco 或 `hvigorw assembleHap` 直接构建会产出 `entry-default-signed.hap`。
- 安装：`hdc install -r entry-default-signed.hap`；未签名包需先用 `hap-sign-tool.jar` 自签，签名配置里的 `bundleName` 必须与设备上已装应用一致，否则会被判为不同应用。

### B.3 首次使用与界面结构

首次使用：打开应用默认进入**仪表**页 → 「配置」卡片右上角 `＋`（导入配置文件 / 手动创建 / 订阅链接）→ 点右下角播放按钮启动 → 首次启动弹系统 VPN 授权选择「允许」→ 顶部状态栏出现速率、底部出现「已启动」即成功。若系统 VPN 创建失败，应用会自动退回**本机代理**模式（仅本机 `127.0.0.1:7890` 可用），并在界面提示。

界面结构：
- **仪表**：配置卡片（当前配置、配置列表、订阅列表、编辑 / 分享）、状态区（启动状态、运行时长、上下行速率与总量、内存 / 协程数）、节点区（代理组与节点、延迟测速、分组切换）、连接 / 流量面板、右下角启动 / 停止悬浮按钮。
- **日志**：实时读取 `kernel.log` 尾部，支持暂停、搜索、级别筛选、查看单条详情；右上角 `⋮` 切换内核日志级别（trace/debug/info/warn/error/fatal/panic）；「清空日志」只清理日志与缓存文件，不动配置。
- **工具**：WARP 一键出站、连接列表、流量统计、质量测试（延迟采样 + 限时下载测速）、文件管理（浏览沙箱、查看/编辑配置、查看崩溃日志）、内存详情、双内核测试。
- **设置**：通知、速率显示、深浅色、启动时自动检查更新、远程服务器（多设备管理）、GitHub Token、按应用代理、隐藏 VPN 图标、网卡重命名、恢复出厂、清理数据、导出诊断信息。
- **返回键行为（1.0.11 起）**：层序与边界见 1.0.11-01，不再重复。

### B.4 双内核差异

| 项 | reF1nd（默认） | 官方 |
|---|---|---|
| 原生库 | `libentry.so` | `libkernel_official.so` |
| 订阅 | 支持 `providers`，内核自行下载 / 解析 | 不支持，App 展开成静态 outbounds |
| 订阅格式 | base64 / sing-box JSON / Clash YAML 等 | 仅 `vless://` 链接与 sing-box JSON |
| 选择方式 | 设置 → 内核 → reF1nd | 设置 → 内核 → 官方 |

> 表述冲突：`CHANGELOG` 1.0.3 里「`libentry` = 官方、`libkernel_official` = reF1nd」的表述与代码相反，以本表为准。

### B.5 数据目录

```
files/
├── kernel.json            # 当前内核（ref1nd / official）
├── ref1nd/                # reF1nd 内核的数据目录
│   ├── config.json        # 本地配置（首次从 HAP 释放，之后可编辑）
│   ├── vpn-config.json    # 随包 VPN 模板（每次启动覆盖）
│   ├── vpn-active.json    # 由当前激活配置派生的 VPN 配置
│   ├── providers/         # 订阅原文（*.nodes.json）
│   ├── cache.db           # sing-box 缓存（fakeip / 规则集）
│   ├── kernel.log         # 内核日志（界面日志页读它）
│   ├── go-stderr.log      # Go 运行时 stderr
│   ├── traffic.json       # 连接/流量快照（扩展每秒写）
│   ├── proxies.json       # 代理组/延迟快照（扩展每 3 秒写）
│   ├── vpn-state.json     # 扩展心跳（每 2 秒）
│   ├── vpn-test.log       # 扩展自身日志
│   └── vpn-restarts.json  # 自动重连预算
└── official/              # 官方内核的数据目录（结构同上）
```

### B.6 配置合并规则（VPN 模式）

`buildVpnConfigFromActive()` 以当前激活配置为底：

1. 把 `vpn-config.json` 里的 `tun` 入站放到最前，其余入站从激活配置搬迁（跳过原有 tun）。
2. `route.auto_detect_interface` 强制为 `true`（否则内核出站会回环进 tun）。
3. `dns.servers` 里 `type=local` 改为 `type=udp`、`server=223.5.5.5`（VPN 起来后系统 DNS 会进 tun）。
4. 强制补 `experimental.clash_api`（`127.0.0.1:9090`）与 `cache_file`。
5. 规则集路径统一改写到当前内核目录下的 `abc/`。

### B.7 订阅处理差异

- **reF1nd**：App 下载订阅原文 → 写入 `providers/<tag>.nodes.json` → 配置里挂 `type=local` 的 provider → 内核解析。
- **官方**：App 下载 → `parseNodeLinks()` 展开节点 → `buildStaticSubscriptionConfig()` 重写 outbounds → 写入配置。
- 官方内核下「更新订阅」会重新下载并重写静态配置；reF1nd 下只更新 provider 文件，内核自动重载（该语义在 1.0.14-04、1.0.16-04 中被修正与补齐）。

### B.8 WARP / MASQUE

使用流程：工具页 → 「WARP 一键出站」→ 点「MASQUE 启动」（注册设备 → ECDSA P-256 升级 → 探测端点 → 生成配置 → 启动内核）→ 首次约 20 秒，之后命中 7 天身份缓存约 8 秒 → 工具栏出现 `MASQUE 443 运行中` 即成功；显示 `未连通（可能 UDP 限速）` 表示内核在跑但实际不通。

关键参数：端点 `162.159.198.1/.2:443`，自动选优，失败时轮换备用端点；MTU：tun 与隧道统一 1200，避免大包分片导致「每请求 3 秒」；QUIC 握手超时 12 秒，关闭 PMTUD，初始包 1200；身份重置：对话框「重置身份」或长按「MASQUE 启动」。

已知限制：晚高峰运营商对 UDP/QUIC 限速时可能完全不可用，同时刻 TCP 节点正常；没有 TCP（h2）路径，需要 Cloudflare 的 ECH 配置；延迟高于直连节点（一次请求 4～5 个 RTT，落点常为 LAX）。

### B.9 自动恢复与状态机

- 扩展每 2 秒写 `vpn-state.json`（`phase` / `since` / `kernel` / `restarts` / `msg`）。
- 界面每 1 秒对一次心跳；时间戳超过 12 秒或连续两次读不到 → 判定扩展被回收 → `stop + start` 重建会话。
- 重连预算：10 分钟内最多 5 次；超过后停止自动重连并提示手动开启。
- 内核启动失败（`phase=failed`）→ 界面立即收掉 VPN，避免留下「连着但不通」的空壳。
- 启动失败 / 超时、运行中内核消失都会补 `sbStop()`，不留后台空转实例（1.0.12-05、1.0.18-03、1.0.20-01 的落地结果）。

### B.10 排障入口

连不上 / 没流量：① 看日志页是否有 `kernel start failed`、`context deadline exceeded`；② 检查 `vpn-state.json` 的 `phase` 是否为 `running`；③ 切换节点 / 配置，确认订阅是否更新成功；④ 切网（Wi-Fi ↔ 蜂窝）后若断流，扩展每 5 秒重抓物理网络，观察 `vpn-test.log` 的 `physical net update`。

MASQUE 未连通：先确认工具栏状态，再看 `warp-trace.log`；晚高峰 UDP 限速属运营商行为，换时段或换普通节点验证。

常用 hdc 命令：

```bash
hdc shell "cat /data/app/el2/100/base/com.singuedene.singbox/haps/entry/files/ref1nd/kernel.log"
hdc shell "cat .../files/ref1nd/vpn-test.log"
hdc shell "cat .../files/ref1nd/vpn-state.json"
hdc shell "cat .../files/ref1nd/traffic.json"
```

清理：应用内「设置 → 清理缓存 / 清理日志」（不动配置）；手动删除 `cache.db` 后重启，fakeip 会重新解析。

### B.11 构建与发版（含维护备忘）

构建命令：

```powershell
# 方式一：工程自带脚本
powershell -File build.ps1

# 方式二：直接调 hvigor（等价）
$env:DEVECO_SDK_HOME = "E:\Program Files\Huawei\DevEco Studio\sdk"
& "E:\Program Files\Huawei\DevEco Studio\tools\node\node.exe" `
  "E:\Program Files\Huawei\DevEco Studio\tools\hvigor\bin\hvigorw.js" `
  assembleHap --mode module -p product=default -p buildMode=release --no-daemon
```

发版流程（说明书 §9.2 与 CHANGELOG「维护备忘」合并，两者描述同一流程）：

1. 切发布配置：`build-profile.json5.release-bundle.bak` + `AppScope/app.json5.release-bundle.bak`（`signingConfigs: []`，包名 `com.singuedene.singbox`；输出未签名 HAP）。
2. **两处**改版本号：`build-profile.json5` 与 `AppScope/app.json5` 的 `versionCode` / `versionName`。只改后者不生效（打包会继续用 `build-profile` 里的旧值）。
3. 构建 release，产出 `entry-default-unsigned.hap`。
4. 重命名为 `HarmonyOS-sing-box-<版本>-alpha16-dual-unsigned.hap`，计算 SHA256。
5. 上传 Release（令牌从 Windows 凭据管理器读，不落盘；脚本 `tools/publish-release.ps1`）。
6. 切回测试配置（`com.example.demo`）。

产物校验：

```python
import zipfile, json
z = zipfile.ZipFile(hap)
m = json.loads(z.read("module.json"))
print(m["app"]["bundleName"], m["app"]["versionName"], m["app"].get("debug"))
```

`debug` 必须为 `false`、`buildMode` 必须为 `release` 才是交付形态。

配置自检习惯：改完配置先在电脑上验证再装手机 —— `sing-box.exe check -c <config.json>`。

手机侧排查入口：

```bash
hdc shell "cat /data/app/el2/100/base/com.example.demo/haps/entry/files/official/kernel.log"
hdc shell "cat .../vpn-test.log"       # 扩展自己的日志（sbStart / kernel start failed）
hdc shell "cat .../warp-trace.log"     # 注册、端点探测、bind 记录
hdc shell "cat .../vpn-state.json"     # phase: starting/running/stopped
```

### B.12 关键文件索引

| 路径 | 用途 |
|---|---|
| `docs/README.md` | 文档索引与快速上手 |
| `docs/CHANGELOG.md` | 版本更新日志 |
| `docs/BUGFIX-1.0.10.md` | 1.0.9 审计 + 1.0.10～1.0.14 修复记录 |
| `docs/warp-masque.md` | MASQUE 实现细节与排查手册 |
| `docs/SOP.md` | 开发 / 提交流程 |
| `BACKLOG.md` | Feature 路线图（当前为空表） |
| `harmony/Demo/build.ps1` | 构建脚本 |
| `tools/publish-release.ps1` | 发版上传脚本 |
| `tools/build-core-libs.ps1` | 重新编译 Go 内核静态库 |

---

## 6. 附录 C：1.0.9 审计基线、待决项与留待对账

### C.1 1.0.9 审计基线

见 §2.3 表（包名、构建模式、签名、ABI、内核体积、其它构成）与 §2.2 产物衔接（111,113,914 字节，2026-12-08 12:20）。审计结论：1.0.9 为调试包（`debug: true`、`buildMode: debug`），非交付形态；ABI 仅 `arm64-v8a` 与 `deviceTypes` 里的 `2in1` 冲突。

### C.2 待决项（合并 BUGFIX 第五节与说明书 §11）

| 项 | 说明 | 建议 / 状态 |
|---|---|---|
| 2in1 兼容 | `module.json5` 声明 `2in1`，但只打 `arm64-v8a` 库；x86_64 PC 上安装会失败 | 去掉 `2in1`，或补 x86_64 交叉编译 |
| 包体 111 MB | 两个 Go 内核合计约 103 MB，占 93%；release 相对 debug 只省约 0.9 MB（112.3 MB → 111.4 MB） | 接受单内核可降到约 60 MB；双内核是当前设计取舍，未擅自改动 |
| `SbProbeTun` 同步阻塞 | 最长 poll 1500 ms 且在扩展主线程，且会读走 tun 首包；当前只用于启动诊断 | 降到 300 ms 或移到异步任务；未改语义 |
| 官方内核订阅格式 | `parseOneLink()` / `parseNodeLinks` 仅支持 `vless://`，Clash YAML 不支持 | 1.0.18 已修（补 `trojan://` / `ss://`） |
| 死代码备份文件 | `Index.ets.bak-deadcode`、`entry/src/main/ets/pages/Index.ets.bak-deadcode` 保留未删 | 确认后清理（1.0.24 / 1.0.25 只清理了 `Warp.ets` 内的死代码，未动这两个备份文件） |
| 文档缺口 | CHANGELOG 只到 1.0.4（1.0.10 审计时口径），1.0.5 ~ 1.0.9 无记录；`BACKLOG.md` 仍是空表 | 按 dist 产物回溯补齐 |

### C.3 「留待后续」对账清单（源文件二第十二节）

审计当时未纳入、后续逐项对账结果：

- `EntryAbility` 长时任务 `keepAliveOn` 提前置位导致前后台快速切换时 start/stop 交叠（需串行化）—— **1.0.18 已修**（条目 1.0.18-06）。
- Windows 导入配置时 `providers[*].path` 会被规则集正则误改到 `abc/` —— **1.0.18 复核：`.json` 正则已限定 Windows 盘符，不成立**。
- `parseNodeLinks` 仅支持 `vless://`，`trojan://` / `ss://` 与整份配置型订阅会被静默丢弃 —— **1.0.18 已修**（条目 1.0.18-07）。
- `trimRuntimeLog` 按字节切 UTF-8，可能留下乱码或与内核 `APPEND` 并发清零日志 —— 1.0.20 修短读（条目 1.0.20-08）、1.0.24 改运行期不裁剪（条目 1.0.24-01）；源文件标注「仍留待后续（现实现已从首个换行起截，风险已降低）」。
- 连接列表 `ForEach` key 只用 `host+chain`，并发同目标连接会重复 key —— **1.0.18 已修**（条目 1.0.18-09）。
- 打开 0 字节文件时 `fileView` 空串与「关闭」哨值撞车，浮层不显示 —— **1.0.18 已修**（条目 1.0.18-09）。

---

## 7. 附录 D：窗口外版本记录（保留备查）

### D.1 1.0.1 – 1.0.4 与 1.0.5 – 1.0.9

**1.0.4 — alpha.17 双内核 · WARP MASQUE**

新增：
- **WARP MASQUE（443）**：手机上直接跑 Cloudflare WARP，不需要电脑、不需要登录 Cloudflare。
  - 一键：注册 WARP 设备 → ECDSA P-256 升级成 MASQUE → 探测端点 → 生成配置 → 启动。
  - 端点自动选优：并发 TLS 探测 `162.159.198.1/.2`，选最快（实测 `.1` 比 `.2` 快一个数量级）。
  - 运行时轮换：连接失败自动切备用端点，连接稳定后切回主端点。
  - 身份缓存：注册结果存本地（7 天过期），第二次启动跳过注册（20s → 8s）。
  - 连通性自检：启动 25 秒后测一次真实延迟，不通时工具栏标注「未连通（可能 UDP 限速）」。
  - 长按「MASQUE 启动」或点「重置身份」可清缓存重新注册。
- 工具栏 WARP 行显示状态：`MASQUE 443 运行中` / `未连通（可能 UDP 限速）`。
- `warp-masque` endpoint 类型（从 throneproj/sing-box 移植，见 `docs/warp-masque.md`）。
- 回归脚本：`tools/patch-warp-masque.ps1`（已挂进 `update-core.ps1`）。

修复（9 条）：
1. **点开 WARP 对话框就断网**：`openWarp` 原本为了「生成前先停」直接停服务；改为只在点「MASQUE 启动」时才停。
2. **内核刚 running 就被 onDestroy**：MASQUE 与已在运行的服务抢启动；改为先停 → 等 1.5s → 再起。
3. **每请求 3 秒以上**：tun MTU 1400 与隧道 MTU 1200 不一致，大包被丢导致 TCP 反复重传；两边统一 1200。
4. **内核完全起不来**（`phase: starting` 卡死）：`route.default_domain_resolver` 指向了不存在的 `warp-dns`。
5. 备用端点列表里混进了被 RST 的 `162.159.205.1`；两次失败后回到主端点重试。
6. 对话框显示的是上一次 WireGuard 的残留密钥 / 地址；改为显示当前 MASQUE 身份。
7. 死代码清理：`warpMasquePending`、`warpIdentityCache`、WireGuard 的 6 个方法。
8. 配置生成器漏掉 QUIC 的 PMTUD 卡顿：加 `disable_path_mtu_discovery` + `initial_packet_size: 1200`。
9. QUIC 握手超时 5s → 12s（蜂窝网首包经常超过 5s，太短会触发退避重连）。

变更 / 移除：
- **移除 WireGuard 的 WARP 路径**：对话框删掉「生成 / 查找端点 / 叠加 / 启动」四个按钮（HarmonyOS 上 UDP 2408 握手发不出去，`address family not supported by protocol`）。
- 对话框精简为两行：「MASQUE 启动」+「取消 / 重置身份」。
- 内核版本：sing-box `1.15.0-alpha.17` 官方 + `1.15.0-alpha.17-reF1nd`（双内核）。

已知问题：
- 晚高峰可能完全不可用：运营商对 UDP/QUIC 限速，内核 running 但没网；同时刻 TCP 节点正常（详见 `warp-masque.md` §7）。
- 没有 TCP（h2）路径：需要 Cloudflare 的 ECH 配置，未公开。
- 延迟仍高于直连节点：一次请求 4~5 个 RTT，落点常为 LAX。
- DNS 分流（.cn 走本地解析）暂时做不了：sing-box 报 `detour to an empty direct outbound makes no sense`。

**1.0.3 — alpha.16 双内核**：升级到 sing-box `1.15.0-alpha.16`（官方 + reF1nd）；双内核打包：`libentry.so`（官方）+ `libkernel_official.so`（reF1nd）；未签名 HAP，体积约 106 MB。
> 表述冲突：本条的库名对应关系与说明书 §5.1 / 附录 B.4 相反，以附录 B.4 为准（`libentry.so` = reF1nd，`libkernel_official.so` = 官方）。

**1.0.2 — alpha.16 双内核**：首次提供双内核打包。

**1.0.1 — alpha.16**：升级到 alpha.16，单内核，分别提供官方版 / reF1nd 版两个 HAP。

**1.0.5 – 1.0.9**：三份源文件均无更新记录，属已知文档缺口（见附录 A.11、C.2）。

### D.2 1.0.15 – 1.0.25（源文件二编号 17–81，共 66 条）

#### D.2.1 汇总表

| 版本 | 主题 | 条目数 | 构建 / 产物信息 |
|---|---|---|---|
| 1.0.15 | alpha.16 双内核 · 响应类型与启动重试收口 | 5 修复 + 1 清理 | release BUILD SUCCESSFUL（16.5 s），未签名 HAP 111,361,417 字节，SHA256 `02a2accd15bd11a8b3068dfcb4651bf3a338f646fe1ba377f95657c57e87c07e`，`com.singuedene.singbox` / 1.0.15 / 1000015 |
| 1.0.16 | alpha.16 双内核 · 订阅持久化与 MASQUE 自检 | 7 修复 | release BUILD SUCCESSFUL（18.8 s），未签名 HAP 111,361,953 字节，SHA256 `28f90bcf199e605973b3cbebbcbf05233de5a939b07e1f134e288f28086b1051`，1.0.16 / 1000016 |
| 1.0.17 | alpha.16 双内核 · 启动重试回归与配置编辑器闭环 | 8 修复 | release BUILD SUCCESSFUL（19.0 s），未签名 HAP 111,361,841 字节，SHA256 `7fb81e8f30b957c3a44741bc78b5a497bb93f17bb5e0a9eab22cc1b05829f062`，1.0.17 / 1000017 |
| 1.0.18 | alpha.16 双内核 · 测速超时、WARP 引用与生命周期收口 | 9 修复 | release BUILD SUCCESSFUL（19 s 568 ms），未签名 HAP 111,368,029 字节，SHA256 `91e9d9f54982a501d7a9384b1eb16016544285822a078be8d9fe364284ce1580`，1.0.18 / 1000018 |
| 1.0.19 | alpha.16 双内核 · 生命周期竞态与配置健壮性收口 | 11 修复 | release BUILD SUCCESSFUL（20 s 171 ms），未签名 HAP 111,369,561 字节，SHA256 `bab4981f649a22fa4a02990a9a618026b747966acba033c8f7b16348df7a8278`，1.0.19 / 1000019 |
| 1.0.20 | alpha.16 双内核 · 内核意外退出与启动门禁收口 | 8 修复 | release BUILD SUCCESSFUL（19 s 139 ms），未签名 HAP 111,370,721 字节，SHA256 `4de6aed4884834664f4fdc178189728036aee38e24b78fb0bac3a4d95b6ac5fa`，1.0.20 / 1000020 |
| 1.0.21 | alpha.16 双内核 · 重试 fd 与配置管理收口 | 6 修复 | release BUILD SUCCESSFUL（20 s 201 ms），未签名 HAP 111,371,945 字节，SHA256 `7adb0c0101f1a8585dce96179a28ec3e7f198b43c93fdfebf0e42d3706277597`，1.0.21 / 1000021 |
| 1.0.22 | alpha.16 双内核 · MASQUE 轮询与迁移幂等收口 | 5 修复 | release BUILD SUCCESSFUL（19 s 458 ms），未签名 HAP 111,372,817 字节，SHA256 `4800b2be9a87281d14a848e8a6a2090db19886630a63ae24e02fa6f1daebf949`，1.0.22 / 1000022 |
| 1.0.23 | alpha.16 双内核 · MASQUE 自检与身份缓存收口 | 3 修复 | release BUILD SUCCESSFUL（20 s 127 ms），未签名 HAP 111,373,573 字节，SHA256 `053045d79fe3c8c65db48b225cb3e071484e8e915923dbfc2396394af9808c2e`，1.0.23 / 1000023 / `buildMode: release` |
| 1.0.24 | alpha.16 双内核 · 日志裁剪与死代码收口 | 2 修复 | release BUILD SUCCESSFUL（19 s 45 ms），未签名 HAP 111,369,105 字节，SHA256 `c85e7e32b1a875201b8afe3789aeec6171ee32c94cc000b3929b8204a9945fa0`，1.0.24 / 1000024 / `module: entry` |
| 1.0.25 | alpha.16 双内核 · 零调用清理 | 1 修复 | release BUILD SUCCESSFUL（19 s 665 ms），未签名 HAP 111,369,105 字节，SHA256 `be552402513e0dcccf25727fdd943bab6db137931044563aa633bfbd8f211cf4`，1.0.25 / 1000025 / `module: entry` |

#### D.2.2 1.0.15 条目

- **[1.0.15-01] HTTP 响应类型未声明**（`ClashApi.ets` / `Index.ets` / `Subscriptions.ets` / `VpnExtAbility.ets` · 原 BUGFIX #17）：内核 API 与扩展统计共 6 处请求没有 `expectDataType: STRING`（`ClashApi.requestText`、`Index.loadStats`、`Index.openConns`、`Subscriptions.fetchSubscriptionUsage`、`VpnExtAbility.statsTick`、`VpnExtAbility.proxiesTick`）；中间层或错误页回 octet-stream 时 `resp.result` 是 ArrayBuffer，`toString()` 只得 `[object ArrayBuffer]`，快照 / 测速 / 切组 / 连接面板整块失效，扩展还会把这段垃圾写进 `traffic.json` / `proxies.json`，界面读文件后一起坏。修法：逐处声明。
- **[1.0.15-02] 启动重试吃掉失败日志**（`VpnExtAbility.ets` · 原 BUGFIX #18）：`startKernelWithTun` 每次进入都调 `trimKernelLogs`；第一次启动失败 → 重试，失败日志先被 rename 成 `kernel.prev.log` 再裁到 256 KB，第二次重试再走一遍，首次失败现场基本没了。修法：重试路径加 `fresh = false`，只在会话第一次启动时裁剪。
- **[1.0.15-03] MASQUE 空地址配置**（`Warp.ets` · 原 BUGFIX #19）：`buildWarpMasqueConfig` 在注册结果缺 IPv4/IPv6 时生成 `"address": []`，要到 sing-box 启动阶段才报配置错误。修法：构建前校验并抛出可读原因「身份缺少 IPv4/IPv6 地址」。
- **[1.0.15-04] MASQUE 备用端点重复**（`Warp.ets` · 原 BUGFIX #20）：`fallback_servers` 写死 `162.159.198.2:443`；主端点本身就是 `.2` 时备用与主相同，连接失败后不会真正换路。修法：按主端点动态选 `.1` / `.2`。
- **[1.0.15-05] `describeError` 空值**（`ClashApi.ets` · 原 BUGFIX #21）：`e.toString()` 对 `null` / `undefined` 会抛 TypeError。修法：补空值分支返回 `unknown error`。
- **[1.0.15-06] 未使用的序列化变量**（`KernelConfig.buildVpnConfigFromActive` · 原 CHANGELOG 1.0.15「清理」）：删除一处未使用的序列化变量（改动本就统一在末尾序列化）。

#### D.2.3 1.0.16 条目

- **[1.0.16-01] 订阅配置文件名未安全化**（`Index.doAddSubscription` · 原 BUGFIX #22）：`cfgName = name + '.json'`，订阅名含 `/` 会变成嵌套路径、含 `..` 会越出沙箱。修法：改用 `sanitizeTag(name) + '.json'`，与 provider 标签同源。
- **[1.0.16-02] 旧订阅记录无兜底**（`Subscriptions.loadSubscriptions` · 原 BUGFIX #23）：`tag` / `config` 原样沿用文件里的值，而 `config` 会被 `writeTo` / `unlinkSync` 直接拼进路径。修法：读入时 `tag` 过 `sanitizeTag`、`config` 过新增的 `sanitizeConfigFile`（剥目录、去 `..`、限长），防路径穿越与 provider 引用不一致。
- **[1.0.16-03] 订阅数据非原子写**（`saveSubscriptions` / `writeProviderFile` / `Index.writeTo` · 原 BUGFIX #24）：进程被杀会留下半截 JSON / provider 原文，订阅列表读回为空、内核重载 provider 解析失败。修法：前两者加 `writeTextAtomic`；`Index.writeTo` 统一改走 `writeTextAtomic`，覆盖编辑器保存、订阅配置、UI 设置等全部写盘。
- **[1.0.16-04] 官方内核更新订阅漏写 provider**（`Index.updateSubscription` · 原 BUGFIX #25）：官方分支只重写静态配置，provider 原文停在旧版本，切回 reF1nd 内核后节点过期。修法：补写 provider 原文。
- **[1.0.16-05] WARP 轮询残留调试文案**（`Index.pollWarpOnce` · 原 BUGFIX #26）：`TEMP-DEBUG` 每 400ms 覆盖界面提示。修法：已删除。
- **[1.0.16-06] MASQUE 自检必然误报**（`Index.watchMasqueTunnel` · 原 BUGFIX #27）：VPN 模式下主进程连不上扩展里的 9090，`api.testDelay('warp')` 5 秒超时后一律判「未连通」。修法：改为读扩展落盘的 `proxies.json`（warp 节点延迟）与 `traffic.json`（累计流量），都没数据才提示「未检测到流量」。
- **[1.0.16-07] MASQUE 写盘非原子**（`Index.finishWarpMasque` · 原 BUGFIX #28）：配置与身份缓存写盘未原子化，半截配置会导致下次启动直接失败。修法：改 `writeTextAtomic`。

#### D.2.4 1.0.17 条目

- **[1.0.17-01] 重试计数丢失**（`VpnExtAbility.startKernelWithTun` · 原 BUGFIX #29）：1.0.16 为保留失败日志加了 `fresh` 参数，重试处 `startKernelWithTun(fd, false)` 的 `false` 被当作 `fresh`，`attempt` 从未递增 → `attempt < 2` 永远成立，内核启动失败会无限重试且永不 `fail()`，界面卡在「启动中…」且全机断网。修法：签名改为 `(fd, attempt, fresh)`，重试传 `attempt + 1`。
- **[1.0.17-02] 配置派生非原子**（`KernelConfig.writeText` · 原 BUGFIX #30）：`vpn-config.json` / `vpn-active.json` 写完立刻被扩展读取，TRUNC 期间读到半截会让内核启动失败（正是上一条无限重试的高频触发器）。修法：改临时文件 + rename。
- **[1.0.17-03] 保存不校验 JSON**（`Index.saveConfig` · 原 BUGFIX #31）：坏 JSON 会被原子覆盖，销毁唯一可用配置且启动必然失败。修法：保存前 `JSON.parse` 拦截，语法错误直接提示并拒绝写入。
- **[1.0.17-04] 编辑对象错位**（`Index` 配置菜单 · 原 BUGFIX #32）：卡片用 `activeConfig`，`openEditor` 用 `editingFile`；切配置后编辑会打开 / 覆盖错误文件，保存后还会把激活配置静默改回去。修法：点编辑前同步 `editingFile = activeConfig`。
- **[1.0.17-05] 默认配置规则集路径错误**（`Index.writeDefaultTo` · 原 BUGFIX #33）：用 `filesDir/abc` 生成，实际规则集在 `files/<kernel>/abc`，默认配置首次启动报规则集打不开，重启一次才被 `fixLegacyPaths` 修好。修法：改用 `ctxDir()` / 内核目录。
- **[1.0.17-06] 导出 / 分享配置恒失败**（`Index.shareConfigFile` · 原 BUGFIX #34）：读的是 `filesDir` 根，配置实际在内核目录。修法：改 `ctxDir()`。
- **[1.0.17-07] 日志导出丢内容**（`Index.saveLog` · 原 BUGFIX #35）：导出的是展示行（截断到 64 字符、隐藏测速行），报障无价值。修法：改为导出 `logOriginals` 原文。
- **[1.0.17-08] 交换分区恒 0**（`Index.loadMemoryInfo` · 原 BUGFIX #36）：成功解析 `/proc/meminfo` 后又被 `hidebug` 无条件覆盖，`swapTotalMB` / `swapFreeMB` 被清零。修法：只在解析失败时兜底。

#### D.2.5 1.0.18 条目

- **[1.0.18-01] 测速必然失败**（`ClashApi.requestText` / `testDelay` · 原 BUGFIX #37）：客户端连接 / 读超时写死 5 s，内核 `/delay?timeout=10000` 却要等 10 s 才回结果，慢节点一律被客户端先掐断。修法：`requestText` 增加 `timeoutMs` 形参（默认 5000），测速传 12000，URL timeout 降到 8000。
- **[1.0.18-02] 启动错误被超时掩盖**（`VpnExtAbility.startKernelWithTun` · 原 BUGFIX #38）：`sbStart` 同步返回错误时只记日志，随后白等 20 s 报「内核启动超时」，配置非法 / 端口占用等真实原因丢失。修法：立即 `sbStop()` + `fail('内核启动失败：' + result)` 并 return。
- **[1.0.18-03] 失败后留下死 tun**（`VpnExtAbility.fail` · 原 BUGFIX #39）：只写 `phase=failed` 不销毁 `VpnConnection`；`protectProcess` 失败 / `sbStart` 异常 / 轮询超时三种情况下系统默认路由已指向 tun，界面进程若被回收，整机流量进黑洞，tun fd 泄漏到下次 `onDestroy`。修法：先 `sbStop()` 再 `dropConnection(this.connection)`。
- **[1.0.18-04] IPv6 端点解析错误**（`Warp.splitEndpoint` · 原 BUGFIX #40）：旧实现只按最后一个冒号切，`[2606:4700:d0::a29f:c001]:2408` → host 留方括号；`2606:4700::1` → port=1、host=`2606:4700:`。修法：`[...]:port` 按方括号解析并去掉括号；冒号 ≥ 2 判为裸 IPv6（端口 2408）；否则才用 `lastIndexOf`；输出给 sing-box 的 host 不带方括号。
- **[1.0.18-05] WARP 叠加引用未重映射**（`Warp.buildWarpOverlay` · 原 BUGFIX #41）：删真节点时把 tag 收进 `removedTags`，但 `route.final`、`route.rules[].outbound`、`dns.servers[].detour`、保留出站的 `detour` 未重映射，内核报 `outbound not found`。修法：命中被删 tag 的引用统一改成 `WARP_TAG`。
- **[1.0.18-06] 长时任务 start/stop 交叠**（`EntryAbility` · 原 BUGFIX #42）：`stopKeepAlive` 先置 `keepAliveOn=false` 再 await，`startKeepAlive` 在 `await getWantAgent()` 期间不设标记，前后台快速切换会并发两次 `startBackgroundRunning`，或人已在前台通知仍挂着。修法：新增 `keepAliveChain: Promise<void>`，两者都入队串行；`doStartKeepAlive` 真正申请前复查 `foreground` 与 `isVpnDesired`；`doStopKeepAlive` 在 `await stopBackgroundRunning` 成功后才清 `keepAliveOn`（失败也清，避免后续 start 被拦）；`renewKeepAlive` 改同步入队 stop → start。
- **[1.0.18-07] 订阅只解析 vless**（`Subscriptions` · 原 BUGFIX #43）：`parseOneLink` 只认 `vless://`，trojan / ss 节点与整份 base64 列表被静默丢弃。修法：`parseOneLink` 改分派；新增 `parseTrojanLink`（TLS、`allowInsecure`、ws / grpc transport）、`parseShadowsocksLink`（SIP002 `base64(userinfo)@host:port`、明文 userinfo、旧版整串 base64）、`splitHostPort`（IPv6 方括号）、`queryMap`、`decodeBase64`；vless 的 host:port 拆分统一走 `splitHostPort`。
- **[1.0.18-08] 心跳非原子写**（`VpnState.writeVpnState` · 原 BUGFIX #44）：`TRUNC` 与 `WRITE` 之间存在空文件窗口，`readVpnState` 返回 null，`restoreVpnState` 是单次读、无容错，会把「其实连着」显示成未连接。修法：改 `writeTextAtomic`。
- **[1.0.18-09] 连接列表 key 重复 / 空文件打不开 / VPN 模式测速**（`Index` · 原 BUGFIX #45）：① `ForEach` key 由 `host+chain` 改为 `id + '|' + host + chain`，并发同目标连接不再撞 key；② `openFile` 读到 `len === 0` 时置 `（空文件）`，否则 `fileView.length > 0` 的浮层不显示；③ `testOneNode` / `testNodes` 在 `vpnOn` 时提示「VPN 运行中无法实时测速，请先断开 VPN」（VPN 扩展独立进程，主进程访问不到 `127.0.0.1:9090`）。

#### D.2.6 1.0.19 条目

- **[1.0.19-01] 停止回调清掉新会话**（`Index.stopVpn` · 原 BUGFIX #46）：`stopVpnExtensionAbility().then()` 不校验 `vpnSession`（启动侧有代际校验）；点停止后立即点启动时，停止回调后落地会把 `running` 清成 false、流量计数归零，界面「VPN 在跑但显示未启动」且再点启动被 `vpnOn` 拦住。修法：`const session = ++this.vpnSession`，`then` / `catch` 首行校验 `session !== this.vpnSession` 即返回。
- **[1.0.19-02] 页面销毁后 WARP 轮询不停**（`Index.aboutToDisappear` · 原 BUGFIX #47）：只清 `timerId`，未停 `scheduleWarpPoll` 的自调度链（400ms 一轮，靠 `warpPolling` 递归），销毁后仍调 `sbWarpPoll` 并改写已销毁状态。修法：补 `stopWarpPoll()`；新增 `vpnRestartTimer` / `vpnResumeTimer` 字段，自动重连（800ms）与自动恢复（1000ms）的 `setTimeout` 存句柄并在销毁时 `clearTimeout`，同时复位 `vpnRestarting` / `resumePending`。
- **[1.0.19-03] 启动成功不闭环 starting**（`Index.startVpn` · 原 BUGFIX #48）：成功回调只置 `vpnOn/running`，`starting` 要等心跳；扩展心跳持续 STARTING 时界面永久「启动中…」且手动启动被静默拦截。修法：成功回调补 `this.starting = false;`。
- **[1.0.19-04] 切订阅持久化坏配置名**（`Index.applySubscription` · 原 BUGFIX #49）：先 `refreshConfigs()` 兜底、随后又强制写回 `item.config`，兜底被覆盖；订阅从未生成配置（官方内核解析 0 节点）或配置被手工删掉时，会把不存在的文件名持久化，之后启动必失败。修法：切前 `fs.accessSync(ctxDir()+'/'+item.config)`，不存在则 toast 并 return。
- **[1.0.19-05] 删除订阅后又被更新写回**（`Index.updateSubscription` · 原 BUGFIX #50）：下载慢时用户删除订阅，下载返回后仍把配置 / provider 写回，账本里没有它、目录里却多出孤儿配置。修法：`downloadSubscription` 返回后先检查 `this.subs` 中是否仍有该 `name`，已删除则直接 return。
- **[1.0.19-06] 日志短读与水位前移**（`Index` · 原 BUGFIX #51）：忽略 `fs.readSync` 返回值，短读时缓冲区尾部 0 被解成 `\u0000`；读失败先提交 `lastLogSize` 导致该窗口永不再读；清日志不复位水位。修法：`readKernelLog` 取返回值并用 `new Uint8Array(buf, 0, read)`；`loadLog` 读取成功后才提交 `lastLogSize`，失败（且 size > 0）直接返回；`clearLog` 置 `lastLogSize = -1`。
- **[1.0.19-07] 订阅流量永远为空**（`Subscriptions.fetchSubscriptionUsage` · 原 BUGFIX #52）：Clash 接口 `/providers/proxies` 的顶层键是 `proxies`，旧实现只读 `providers`，map 恒空、静默返回 null。修法：顶层键优先 `proxies`、`providers` 兜底。
- **[1.0.19-08] reality 节点当普通 TLS**（`Subscriptions.parseVlessLink` · 原 BUGFIX #53）：`security=reality` 只产出 `tls.enabled`，不读 `pbk` / `sid`，握手必被拒且日志只有失败。修法：`security === 'reality'` 且有 `pbk` 时补 `tls.reality = { enabled, public_key, short_id? }`。
- **[1.0.19-09] 同名节点 tag 冲突**（`Subscriptions.buildStaticSubscriptionConfig` · 原 BUGFIX #54）：订阅里同名节点极常见，重复 tag 会让 sing-box 报 `duplicate outbound tag`、整份订阅起不来。修法：tag 去重，重复项追加 ` #2`、` #3`，并回写节点对象与 `tags` 数组。
- **[1.0.19-10] MASQUE 本地地址重复前缀**（`Warp.buildWarpMasqueConfig` · 原 BUGFIX #55）：上游可能给带 CIDR 的 `ipv4` / `ipv6`，直接拼 `/32` 会得到 `172.16.0.2/32/32`。修法：改用 `withPrefix(poll.ipv4, '32')` / `withPrefix(poll.ipv6, '128')`。
- **[1.0.19-11] 缺 route / dns 段的配置跳过关键改动**（`KernelConfig.buildVpnConfigFromActive` · 原 BUGFIX #56）：`auto_detect_interface` 与 local→udp 的 DNS 改写都包在「段已存在」的条件里；极简配置 / 导入配置缺段时 VPN 模式下出站回环、DNS 查询全超时（表现为「已连接但没网」）。修法：`route` / `dns` 缺段时新建对象；`auto_detect_interface = true` 无条件写入；DNS servers 为空时补内置 UDP（tag `vpn-dns`）并设 `dns.final`。

#### D.2.7 1.0.20 条目

- **[1.0.20-01] healthCheck 不收 tun**（`VpnExtAbility.healthCheck` · 原 BUGFIX #57）：只置 `phase=failed` 并 `sbStop()`，不销毁 `VpnConnection`，与 `fail()` 的清理标准不一致；界面进程被回收后系统默认路由仍指向已死的 tun，整机流量进黑洞。修法：失败分支改为直接调 `this.fail(...)`（已含 sbStop + dropConnection + 相位 + 心跳 + 日志），删掉重复的 `sbStop` / `writeStateNow`。
- **[1.0.20-02] statsTick / proxiesTick 泄漏 HttpRequest**（`VpnExtAbility` · 原 BUGFIX #58）：`client` 声明在 `try` 内，`catch` 块在语言层面拿不到它，同步抛错时既不 destroy 也不 close，1s 循环下持续泄漏。修法：`client` 提到 `try` 外，回调统一走局部 `req`，`catch` 兜底 `client.destroy()`。
- **[1.0.20-03] stale kernel 未退出就启动**（`VpnExtAbility.onCreate` · 原 BUGFIX #59）：`sbStop()` 是异步通知，不代表已退出；立刻 `openConnection` → `sbStart` 会与旧实例抢 9090 / tun fd（`bind: address already in use`）。修法：新增 `openConnectionAfterStaleStop()`，100ms 一轮、上限 1s 等 `sbIsRunning() !== 1` 再 `openConnection(0)`。
- **[1.0.20-04] 取消回调被在途 start 覆盖**（`EntryAbility.registerCancelListener` · 原 BUGFIX #60）：`continuousTaskCancel` 回调在串行队列外直接写 `keepAliveOn = false`，若恰在 `doStart` 的 `await` 期间触发，会被成功分支覆盖回 true，20s 重试被「已在运行」提前拦掉。修法：改为 `queueKeepAlive(async () => { keepAliveOn = false; })` 后再 `maybeRetryKeepAlive()`。
- **[1.0.20-05] 销毁后仍用失效 context**（`EntryAbility` · 原 BUGFIX #61）：`onDestroy` 排队的 start 与 20s 重试定时器没有生命周期守卫。修法：新增 `destroyed` 标志与 `retryTimer` 句柄；`onDestroy` 置位并 `clearTimeout`；`doStartKeepAlive` 入口判 `destroyed`；20s 重试存句柄并复查。
- **[1.0.20-06] 规则集不随升级刷新**（`KernelConfig.syncRules` · 原 BUGFIX #62）：旧实现「目标不存在才写」，应用升级后随包 `.srs` / `.json` 内容更新不生效；首次写失败留下截断文件还会被 `exists()` 永久当成有效。修法：新增 `writeBytesAtomic()`；按 `statSync(dest).size === raw.byteLength` 比对，不同才原子覆盖。
- **[1.0.20-07] MASQUE 默认端口**（`Warp.splitEndpoint` · 原 BUGFIX #63）：拆分解函数写死 WireGuard 默认端口，MASQUE（443/QUIC）端点不带端口时会静默打到 2408/UDP，25 秒后报「未检测到流量」。修法：签名改为 `(endpoint, defaultPort = 2408)`，内部四处 2408 改用 `defaultPort`；`buildWarpMasqueConfig` 调用传 443。
- **[1.0.20-08] trimRuntimeLog 短读**（`KernelConfig` · 原 BUGFIX #64）：忽略 `fs.readSync` 返回值，短读时缓冲区尾部 0 会被解成 `\u0000` 并写回日志文件。修法：取返回值，用 `new Uint8Array(buf, 0, read)` 解码。

#### D.2.8 1.0.21 条目

- **[1.0.21-01] 重试复用已关闭的 tun fd**（`VpnExtAbility` · 原 BUGFIX #65）：`sbState() === 3` 时 sing-box 可能已 close 掉 tun fd，旧实现拿同一个 fd 号重试；fd 号会被日志 / 原子写复用，可能读错对象。修法：`pollKernelState` 在 `state = 3` 且 `attempt < 2` 时改为 `dropConnection(this.connection)` + `setTimeout(() => this.openConnection(attempt + 1), ...)`；`openConnection` 的 then 分支改为 `this.startKernelWithTun(fd, attempt)`，重试计数不会重置为 0。
- **[1.0.21-02] UI 设置被当配置**（`Index.listConfigs` · 原 BUGFIX #66）：排除名单缺 `ui-settings.json`，它会出现在配置菜单里；选中后编辑保存会把配置写回 UI 设置（设置全丢），`configs[0]` 兜底还可能拿它当内核配置。修法：补排除。
- **[1.0.21-03] 删除激活配置后不复位 / 被重建**（`Index.confirmDelete` · 原 BUGFIX #67）：只 unlink + 内存重置，没持久化 `activeConfig`；订阅账本里 `item.config` 仍指向它时 `rebuildSubscriptionConfigs` 会把文件重新生成（删了又复活）。修法：删除后过滤 `this.subs` 中 `config === name` 的项并 `saveSubscriptions`；再 `refreshConfigs()` + `saveUiSettings()` 持久化新激活值。
- **[1.0.21-04] 路径迁移无边界替换**（`KernelConfig.fixLegacyPaths` · 原 BUGFIX #68）：`files/providers` 是无边界子串，`files/providers_v2` 会被误改到 `files/ref1nd/providers_v2`。修法：逐次 `split(legacy[k])` 后按前后字符（引号 / 斜杠 / 空格 / 串首尾）判断是否真为路径段边界，不是就保留原串。
- **[1.0.21-05] 订阅文件损坏被静默清空**（`Subscriptions.loadSubscriptions` · 原 BUGFIX #69）：解析失败直接 `return []`，下次保存用空数组回写，订阅列表彻底消失。修法：`catch` 中先删旧 `.corrupt`，再 `renameSync(path, path + '.corrupt')` 留档，然后返回空数组；原文件不再被空数组覆盖。
- **[1.0.21-06] 导入配置只校验 JSON 语法**（`Index.importConfig` · 原 BUGFIX #70）：`[]`、`"abc"`、`123` 都能成为激活配置，内核按结构取值时报错且反复重启复现。修法：限制 8 MB；`JSON.parse` 后拒绝 null / 数组；要求 `outbounds` 为数组，不符则 toast 并 return，不写盘。

#### D.2.9 1.0.22 条目

- **[1.0.22-01] 90 秒超时只在分支内生效**（`Index.pollWarpOnce` · 原 BUGFIX #71）：超时判定嵌在 `RUNNING/IDLE` 分支里，`sbWarpPoll()` 抛异常、JSON 解析失败、空结果三条提前 `return` 路径完全不看时间，自调度链继续每 400ms 重排，`warpBusy` 永久为 true，「MASQUE 启动」与「重置身份」双双禁用。修法：截止判定提到函数第一段，所有路径统一退出；新增 `warpPollFails`，异常 / 解析失败连续 5 次则 `warpPolling=false`、`warpBusy=false` 并写 `warpError`。
- **[1.0.22-02] 延迟启动链不可取消**（`Index` · 原 BUGFIX #72）：`setTimeout(next, 1500)` 无句柄，1.5 秒内点「取消」/ 返回键后仍会注册身份、覆盖 `WARP MASQUE.json`、改 `activeConfig`、拆启 VPN。修法：新增 `warpDeferTimer` 字段，`stopTunnelThenStart` 保存句柄，`closeWarp` / `aboutToDisappear` `clearTimeout` 并置 -1。
- **[1.0.22-03] 重复点击「MASQUE 启动」**（`Index.startWarpMasque` · 原 BUGFIX #73）：`warpBusy` 要到延迟链执行时才置位，1.5 秒窗口内连点会排入两条链：配置写两遍、两个 25 秒自检定时器互相覆盖。修法：入口改为 `if (warpBusy || warpDeferTimer >= 0) return;`，延迟回调先把 `warpDeferTimer` 置 -1 再重新进入。
- **[1.0.22-04] 旧目录迁移非幂等**（`KernelConfig.migrateLegacyLayout` · 原 BUGFIX #74）：只以 `target/config.json` 是否存在判断迁移完成；半途失败（config 已移、providers 未移）后永不补搬。修法：新增 `target/.migrated` 标记；无标记但已有 `config.json` 时只补搬 `providers / abc / cache.db / kernel.log`，完成后写标记；不动 `vpn-desired/ui-bg/recovery` 等主进程根文件。
- **[1.0.22-05] UI 设置兜底指向不存在的配置**（`Index.loadUiSettings` · 原 BUGFIX #75）：探测 `订阅.json` 并把它设为激活配置，该文件从未作为配置存在。修法：去掉探测，兜底直接 `config.json`。

#### D.2.10 1.0.23 条目

- **[1.0.23-01] 25 秒自检定时器无句柄、无去重、无清理**（`Index.watchMasqueTunnel` · 原 BUGFIX #76）：`setTimeout(..., 25000)` 既没存句柄也没记世代，`closeWarp` / 返回键 / 页面销毁都撤不掉；重复启动则多个定时器互相覆盖，最后落地的那个赢，可能把已连通的状态又写回「未检测到流量」并 toast 误导用户，页面销毁后回调还会写已销毁页面的 `@State`。修法：新增 `warpTunnelTimer` 句柄与 `warpTunnelGen` 世代号；调度前 `clearTimeout`，调度时取 `gen` 并递增，回调首行 `if (gen !== this.warpTunnelGen) return;` 后把句柄置 -1；`closeWarp` / `aboutToDisappear` 统一 `clearTimeout`；`finishWarpMasque` 入口复位 `warpTunnelOk = true`、`warpError = ''`。
- **[1.0.23-02] 命中坏缓存却当成成功**（`Index.tryStartWarpMasqueCached` / `finishWarpMasque` · 原 BUGFIX #77）：`finishWarpMasque` 返回 `void`，配置生成 / 写入失败只写 `warpError` 就 return，调用方无从得知仍 `return true`，`startWarpMasque` 既不注册也不重试，界面停在「复用已保存的 MASQUE 身份」后什么都没发生。修法：`finishWarpMasque` 改返回 `boolean`（配置写完、`activeConfig` 已切换、启动链已发出才 true，任何 catch / 提前 return 均 false）；cached 分支拿到 false 就 `fs.unlinkSync(this.warpMasqueIdentityPath())`（包 try/catch）并 `return false`，让本次直接走全新注册 `sbWarpGenerateMasque()`；成功才 `return true`；`pollWarpOnce` 调用点忽略返回值。
- **[1.0.23-03] 7 天过期判定是滑动窗口**（`Index.finishWarpMasque` / `tryStartWarpMasqueCached` · 原 BUGFIX #78）：缓存里只有每次写入都刷新的 `ts`，过期判定用的正是 `ts`，于是只要还在用就永远不会过期，设备端密钥被回收后一路复用失败的身份。修法：缓存写入不可变 `issued_at`（毫秒时间戳；已有缓存保留原值，复用命中只更新 `ts`）；过期判定改用 `issued_at`（缺失时回退 `ts`），超 `7 * 24 * 3600 * 1000` 即视为过期，清掉缓存文件后走全新注册；`Warp.ets` 的 `WarpPoll` 相应补 `issued_at?: number`。

#### D.2.11 1.0.24 条目

- **[1.0.24-01] 运行中裁剪日志导致日志「回退 / 消失」**（`KernelConfig.trimRuntimeLog` · 原 BUGFIX #79）：内核以 `O_APPEND` 长期持有 `kernel.log` 的 fd，而裁剪是「写 `.tmp` → `rename` 覆盖」；`rename` 只把目录项指到新 inode，内核手里的 fd 仍指向被替换掉的旧 inode，它之后的输出全部写进那个已无名的旧文件，界面按路径读到的新文件里只剩裁剪时写进去的尾部。修法：新增可选参数 `running: boolean`（默认 false），入口 `if (running) { return; }` 且不写盘，原因写进注释；调用点统一为「启动内核前一次 + 停止内核后一次」：`Index.startupTrim`、`KernelConfig.trimKernelLogs`（启动前，显式 `false`）、`Index.stopKernel → trimLogsAfterStop`（停止后，传 `sbIsRunning() === 1` 的真实状态）、`VpnExtAbility.onDestroy`（同样传 `sbIsRunning() === 1`）；移除 `Index.tick` 与 `VpnExtAbility.startStatistics` 里两个「运行期每 30s 裁一次」的定时器（连带删除不再使用的 `lastLogTrimAt` 字段）。短读保护保留：按 `readSync` 实际读取字节数解码，缓冲区尾部不会再解出 `\u0000`。
- **[1.0.24-02] Warp.ets 死代码**（`Warp.ets` · 原 BUGFIX #80）：`buildWarpConfig` / `buildWarpOverlay` / `sanitizeConfigName` 在 `entry/src/main/ets` 全量 grep 下确认为零真实代码调用（`buildWarpOverlay` 仅在一行注释里被提到）；删除这三个函数，及仅被它们使用的 `WarpIdentity` 接口、`WarpPoll.identity` 字段、`isIpLiteral`、`endpointWithIp`、`WARP_FALLBACK_ENDPOINT`；`withPrefix` / `splitEndpoint` / `WarpEndpointParts` / `WARP_TAG` 仍被 `buildWarpMasqueConfig` 使用，保留。删后无未使用导入、无悬空类型引用。

#### D.2.12 1.0.25 条目

- **[1.0.25-01] Warp.ets 零调用清理**（`Warp.ets` · 原 BUGFIX #81）：`WarpProbeRequest`（端点探测入参）与 `KernelApi.sbWarpProbe` 在 `entry/src/main/ets` 全量 grep 下确认为零真实调用（唯一匹配仅为声明本身；`pages/Index.ets` 只在注释里提到 `sbWarpProbe`，不计）；删除该接口与 `KernelApi` 方法声明。`warpProbe*` 状态字段（`warpProbeCount` / `warpProbeFails` / `warpProbeResults` / `warpProbeStage`）在文件中不存在，无连带清理项。`sbWarpReset`、`sbWarpGenerate`、`sbWarpGenerateMasque`、`sbWarpPoll` 均为当前 MASQUE 流程必需接口，保留；`buildWarpMasqueConfig`、`splitEndpoint`、`withPrefix`、`WarpPoll` 结构同样保留。删后无未使用导入、无悬空类型引用。

---

## 8. 合并统计与校验说明

- **编号条目总数**：90 条。其中主范围（1.0.10–1.0.14）24 条，窗口外续章（1.0.15–1.0.25）66 条。
- **去重合并**：97 处重复出现被合并为 81 条唯一修复条目 + 16 处摘要 / 清单层面合并，明细见下表。
- **数据保真自检**：全部版本号、`versionCode`、SHA256、字节数、构建耗时、文件路径、函数名、错误串均照抄源文件；源文件间冲突（1.0.3 双内核库名表述）以并列注明的方式保留，未做取舍性改写。
- **未纳入内容**：源文件未给出的数字一律留空（如 1.0.14 产物时间、1.0.11–1.0.14 的部分 `module.json` 字段在缺项处不臆造）。

### 8.1 去重明细

| 重合类型 | 条数 |
|---|---|
| 1.0.10–1.0.14 修复条目在 `CHANGELOG` 与 `BUGFIX` 各写一次（共 16 条） | 16 |
| 1.0.15–1.0.25 修复条目在 `CHANGELOG` 与 `BUGFIX` 各写一次（编号 17–81，共 65 条） | 65 |
| 1.0.11 返回键层序（`CHANGELOG` / `BUGFIX` / 说明书 §4.5 三处） | 2 |
| 说明书 §10 版本摘要表 5 行（并入 §2 总览表） | 5 |
| 已知限制 / 待决项（`BUGFIX` 第五节 ↔ 说明书 §11，5 项重合） | 5 |
| 「仅支持 `vless://`」（说明书 §11 / `BUGFIX` 留待后续 / `CHANGELOG` 1.0.18 三处） | 2 |
| 1.0.5–1.0.9 文档缺口说明（`CHANGELOG`「待补」/ `BUGFIX` 第五节 / 说明书 §11 三处） | 2 |
| **合计** | **97** |

> 本文由三份源文件合并整理，不含源文件之外的任何新增事实。若与代码不一致，以代码为准。