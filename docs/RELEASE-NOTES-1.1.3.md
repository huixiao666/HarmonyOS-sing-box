# sing-box HarmonyOS 客户端 · 第十五～十九轮 全部文档合并版

- **合并日期**：2026-12-21（Asia/Shanghai）
- **合并范围**：`E:\1\文档` 下与第 15～19 轮审计相关的全部 **11 份** Markdown 文档 —— 文档总览 1 份、深度审计报告 5 份（第十五～十九轮）、构建与验证记录 4 份（1.1.2-fixed、r17、r18、r19）、真机后台稳定性测试记录 1 份（r18）。
- **编排顺序**：总览 → 深度审计报告（按轮次 15→19）→ 构建与验证记录（按 1.1.2-fixed→r17→r18→r19）→ 真机测试记录；每篇以“第 N 部分”标出。

## 合并说明

- **只汇集、不删改**：11 篇原文全文收录，不删节、不去重、不改写结论。每篇原标题成为该部分的二级标题（`## 第N部分　原标题`），原文的二级标题降为三级标题（`###`）、三级标题降为四级标题（`####`）；章节编号（如 §5.1、§6、§2.1）、表格、列表、代码块、数值、哈希与措辞均保持原样。各篇之间以水平分隔线分隔。
- **重复内容保留**：总览、各轮报告与构建记录之间存在正常的摘要与交叉引用（例如总览的结论总览概括了各轮结果，构建记录与对应审计报告引用同一批哈希与测试数据）；这些重复原文全部保留，未做合并或取舍，因此同一事实可能在不同部分多次出现。
- **各篇口径独立**：每篇只代表其定稿时刻的状态，后续轮次的结论、产物、验证进度与待办以更晚的文档为准。典型如：
  - 第十五～十七轮报告及各自的构建记录写于真机测试之前，其中“无真机/模拟器”“未验证安装”等是当时边界；真机阶段从 r18 开始，见[第十一部分 真机后台稳定性测试记录](#part11)，r19 报告 §5.1/§5.2 另有构建安装与真机验收记录。
  - 第十八轮审计报告与《构建与验证记录-r18.md》定稿时尚未真机安装，二者所述“未做 `hdc install`/`aa start`、未做真机验证”等限制，不覆盖随后进行的 r18 真机后台稳定性抽测结果（见第十一部分）。
  - 总览（README）与《构建与验证记录-r19.md》中“`.sha256` 待生成 / 待宿主 PowerShell 生成”“`verify-release.ps1`、25 套 Node 离线回归待跑”等表述属于 r19 当时状态；总览的最新交付为 `HarmonyOS-sing-box-1.1.3-unsigned.hap`（r19 源码，1.1.3/1000013，未签名），手机上验证用的 1.1.2/1000012 签名测试包与 1.1.3 交付物不同，详情见第六部分与第十部分。
- **链接、路径与称谓**：各篇原文中的“本文件 / 本报告 / 本记录”“见 README”“更新后的 `README-总览.md`”等称谓，以及相对链接（如总览文档索引里的 `[…](构建与验证记录-r19.md)`、`证据/…`）、绝对路径（`E:\1\文档\…`、`E:\1\dist\…`、`%TEMP%\…`）均保留原文语境，指向的是原独立文件、外部目录或当时环境，并不会因并入本文件而改写；相关原始文档与 `证据/` 目录文件全部原样保留。
- **原始文件保护**：11 份原始文档未作任何修改、覆盖或删除；本合并版是新增文件。上一轮仅合并 5 份审计报告的中间文件《sing-box-HarmonyOS-深度审计-第十五至十九轮-合并版.md》已由本“全部文档合并版”取代并移除，避免同一目录存在两份范围不同的合并稿。

## 总目录

**一、总览**

- [第一部分　HarmonyOS sing-box 客户端 · 深度审计与修复文档总览](#part01)
  - 最新交付（r19 / 1.1.3）、文档索引、结论总览、r18 交付产物、源码改动清单与验证证据

**二、深度审计报告（第十五～十九轮）**

- [第二部分　sing-box HarmonyOS 客户端 · 深度审计（第十五轮）](#part02)
  - F15-1、F15-2；审计范围与方法；21 套件；静态检查说明；残余风险
- [第三部分　sing-box HarmonyOS 客户端 · 深度审计（第十六轮）](#part03)
  - F16-1～F16-3（Tailscale 登录二维码、出口节点列表、终端复制）；23 套件；r16 产物
- [第四部分　sing-box HarmonyOS 客户端 · 深度审计（第十七轮）](#part04)
  - F17-1～F17-5（memory_limit、订阅标签、后台续期、缓存清理、OpenVPN 协议）；24 套件；r17 构建
- [第五部分　sing-box HarmonyOS 客户端 · 深度审计（第十八轮）](#part05)
  - F18-1～F18-7（导出/导入短读、订阅文件名、保留名、连接统计、日志清理、Taildrop 文件名）；release r18；25 套件
- [第六部分　sing-box HarmonyOS 客户端 · 深度审计与修复（第十九轮 / r19）](#part06)
  - F19-1～F19-17；r19 源码改动；§5.1 真实构建与安装；§5.2 真机功能验收；待办

**三、构建与验证记录**

- [第七部分　构建与验证记录（1.1.2-fixed）](#part07)
  - 对应第十五轮：基线与修复后未签名/签名构建、静态检查、21 套件、复现步骤、未做项
- [第八部分　构建与验证记录（r17，1.1.2 / versionCode 1000012）](#part08)
  - 隔离副本、24 套件与 45 条新断言、发布自检原文、日志统计、归档边界
- [第九部分　构建与验证记录（r18，1.1.2 / versionCode 1000012，release）](#part09)
  - 显式 release 未签名/已签名构建、25 套件与 21 条新断言、红灯→绿灯、归档边界
- [第十部分　构建与验证记录（r19，1.1.3 / versionCode 1000013，release）](#part10)
  - 工具链绕行、三次真实 release 构建、`HarmonyOS-sing-box-1.1.3-unsigned.hap` 归档、真机验证摘要、未完成项

**四、真机验收**

- [第十一部分　sing-box 1.1.2 r18 真机后台稳定性测试记录（2026-12-21）](#part11)
  - HUAWEI CAS-AL50 上约 6.5 分钟多应用后台抽样、日志核查、返回前台与连通性、结论与范围限制、证据哈希

<a id="part01"></a>

## 第一部分　HarmonyOS sing-box 客户端 · 深度审计与修复文档总览

- **最新交付（r19 / 1.1.3）**：`E:\1\dist\HarmonyOS-sing-box-1.1.3-unsigned.hap`（**151,474,401 B，未签名**，versionName `1.1.3` / versionCode `1000013`，release 构建 18s；`.sha256` 伴随文件待宿主 PowerShell 生成，见构建记录 §3）。真机安装需用 DevEco 自动签名或 AGC 证书重签；unsigned 直接安装会被拒（`9568320 no signature file`）。
- **用户指定审计起点（保持不变）**：`E:\1\dist\HarmonyOS-sing-box-1.1.2-r16-signed.hap`（r16 签名包，154,413,742 B，SHA256 `11FF8B8138D403A04C35514C7BE91459995CFC5EB51249A76F34029FB839CE6C`）；r18 的 signed/unsigned 包及其 `.sha256` 也原样保留。历史 `.sha256` 中 r18 签名包 `B5886875…0795E`、未签名包 `76BDC695…4CA57`（勿与 1.1.3 新包混淆）。
- **源码工程**：`E:\1\github\harmony\Demo`（Stage 模型，`com.singuedene.singbox`，versionName `1.1.3` / versionCode `1000013`（r19 前为 1.1.2 / 1000012），compileSdkVersion `26.0.1`，compatible/targetSdkVersion `26.0.0`，`signingConfigs: []`；工程根新增转发脚本 `hvigorw.bat`）。
- **文档更新**：2026-12-21（Asia/Shanghai），r19 已真机构建、安装、验收并产出 `HarmonyOS-sing-box-1.1.3-unsigned.hap`。
- **环境**：Windows / DevEco Studio（SDK 26.0.1.130，装在 `E:` 盘）/ hvigorw；真机 HUAWEI CAS-AL50（OpenHarmony 7.0.0.111 / API 26，hdc 序列号 `7NZBB26907001385`）。主会话无 shell，构建/部署/截图/文件归档经持有 `harmony` 工具的子代理完成。

> 本目录汇总第 15～19 轮持续审计记录。第 1～14 轮完整报告合并归档在 `E:\1\dist\release-1.1.2\HarmonyOS-sing-box-technical-archive-1.1.2.md`。各轮只写增量，不重复历史全文。

### 文档索引

| 文档 | 内容 |
| --- | --- |
| [README-总览.md](README-总览.md) | 本文件：最新交付概览、结论、产物、文档与证据索引 |
| **[构建与验证记录-r19.md](构建与验证记录-r19.md)** | **最新（r19 / 1.1.3）：三次真实 release 构建、工具链绕行、`HarmonyOS-sing-box-1.1.3-unsigned.hap`（151,474,401 B）通过 hdc send→recv 往返字节一致的归档过程、真机验收数据、未完成项** |
| **[sing-box-1.1.2-深度审计-第十九轮.md](sing-box-1.1.2-深度审计-第十九轮.md)** | **最新：17 组修复 F19-1～F19-17 的根因/修复/行号、未改项与理由、测试桩同步、静态检查、§5.1 真实构建与安装、§5.2 真机功能验收（已通过：安装/冷启动无崩溃、VPN 启动 已启动 节点 249 ms 隧道 1 协程 21、F19-1 回前台轮询恢复数值证据）、待办** |
| [sing-box-1.1.2-深度审计-第十八轮.md](sing-box-1.1.2-深度审计-第十八轮.md) | 上一轮：7 个缺陷族 / 11 个具体缺陷点、逐项根因/修复/21 条回归、release 构建与哈希、残余验收建议；历史（r18 包仍原样保留） |
| [构建与验证记录-r18.md](构建与验证记录-r18.md) | r18 release 构建方法、隔离副本、签名还原、初始 debug 拒绝记录、原始日志统计、25 套件与证据；历史 |
| [证据/build-r18-verification.log](证据/build-r18-verification.log) | r18 构建关键行、发布自检逐项、最终哈希与过程说明摘要 |
| [证据/regression-r18-summary.log](证据/regression-r18-summary.log) | r18 最终 25 套件逐项结果（`TOTAL_SUITES=25 FAILED=0`） |
| [证据/round18-regression-full.log](证据/round18-regression-full.log) | `audit-round18.cjs` 21 条完整输出（`ROUND18 passed=21 failed=0`） |
| **[真机后台稳定性测试-r18-20261221.md](真机后台稳定性测试-r18-20261221.md)** | **最新真机验收：HUAWEI CAS-AL50 安装 r18 signed；4 个其他应用切换/桌面停留约 6.5 分钟，sing-box 后台 PID 不变、无崩溃/被杀、返回前台隧道正常；含范围限制与证据哈希** |
| `证据/device-r18/` | 真机后台测试监控日志、hilog 快照、仪表截图/布局与 `bg-monitor.ps1` |
| `证据/build-r18-release-*.raw.log`、`verify-r18-*.log` | r18 release 原始 hvigor 日志与发布自检原始输出 |
| [sing-box-1.1.2-深度审计-第十七轮.md](sing-box-1.1.2-深度审计-第十七轮.md) | 第 17 轮：五个缺陷族 6 处源码问题、逐项回归、签名/未签名构建；历史 |
| [构建与验证记录-r17.md](构建与验证记录-r17.md) | 第 17 轮构建记录；历史 |
| [sing-box-1.1.2-深度审计-第十六轮.md](sing-box-1.1.2-深度审计-第十六轮.md) | 第 16 轮：Tailscale 登录二维码/出口 IP/终端复制 3 项修复、fuzz 98 断言、UI 14 断言；历史 |
| [sing-box-1.1.1-深度审计-第十五轮.md](sing-box-1.1.1-深度审计-第十五轮.md) | 第 15 轮：2 处修复、21 套件；历史 |
| `证据/` 其他文件 | 历史第 15～17 轮日志与回归摘要 |

权威顺序：数量/哈希/过程以第十八轮报告和 `构建与验证记录-r18.md` 为准；旧记录只说明当时轮次。`README-总览.md` 修改前原文件备份于 `C:\Users\1\.qwenworkcn\workspace\2026-12-21\mxttuqd8e6xnbaky\backup-r18\README-总览.md`（r18 离线定稿）；真机阶段追加前版本备份于同目录 `README-总览.before-device-test.md`。

### 结论总览

- **第 15～17 轮历史**：累计定位并修复 Tailscale 登录二维码/出口 IP/终端复制、节点配置混入非对象、`memory_limit` 清理丢失、订阅标签截断/漂移、纯 Tailscale 后台误杀、缓存清理假成功/目录联接、OpenVPN 逐 remote 协议等问题；第 17 轮 24 套件全过、45 条新断言。
- **第 18 轮最新**：继续深挖文件导入/导出、订阅文件名、保留名、日志读取、流量统计与清理记账，定位并修复 **11 个具体缺陷点，归入 7 个缺陷族 F18-1～F18-7**；新增 `tools/audit-round18.cjs` **21 条断言全过**；全部 **25 套件 EXIT=0、FAILED=0**；最终两个 **release** HAP 均真实 hvigor `BUILD SUCCESSFUL`、严格发布自检 **PASS（0 项警告）**，`module.json` 均 `debug=false / buildMode=release`。
- **第 18 轮真机验收（2026-12-21）**：`HarmonyOS-sing-box-1.1.2-r18-signed.hap` 在 HUAWEI CAS-AL50 上覆盖升级安装并启动 VPN；约 6.5 分钟内切换 Chrome、Google、出境易、Cloudflare One 3 轮并在桌面停留 60 秒，sing-box 主进程 `5113` 与 VPN 扩展 `11310` 始终存活且后台运行，`oom_score_adj=200/500`；保留窗口 hilog 崩溃/杀进程/LMK 关键字 0 命中，返回前台仪表显示“已启动 / 节点 271 ms / 隧道 1”且流量与页面正常。该结果为本轮抽样验收，范围限制见真机报告 §5。

- **第 19 轮最新（r19 / 1.1.3）**：修复 **17 组问题**（F19-1…F19-17，Tailscale 模块含 a–i 子项）；修改的 `.ets` `arkts_check` 0 error；三次真实 release 构建成功（1.1.2 未签名 34s、1.1.2 临时签名 21s 后 profile 还原、**1.1.3 未签名 18s**）；签名 r19 包在 CAS-AL50 上安装、拉起、启动 VPN 正常（已启动 / 节点 249 ms / 隧道 1 / 协程 21），**回桌面 25 s+ 再回前台后流量累计与内存读数持续变化（F19-1 修复经真机证实生效）**，日志页可读内核日志，无崩溃日志；交付 `E:\1\dist\HarmonyOS-sing-box-1.1.3-unsigned.hap`（151,474,401 B，未签名）。**未完成**：`.sha256` 生成、`verify-release.ps1`、25 套 Node 回归、其余真机项（长时任务取消、真实订阅解析、切网、WARP、Tailscale/Taildrop 实网）。

#### 第 19 轮（r19）修复速览

| 编号 | 严重度 | 位置 | 根因/影响 | 处理 |
| --- | --- | --- | --- | --- |
| F19-1 | P1 | `pages/Index.ets` `resumeUiPolls/tick` | `uiBg` 缓存挡住定时器刷新自身；后台切回前台后整个界面不再刷新，直到杀进程 | 定时器不再以缓存 `uiBg` 为门禁；每次 tick 重新读 `ui-bg` 标记 |
| F19-2 | P1 | `entryability/EntryAbility.ets` | 取消监听不接 `reason/id`：用户取消被自动重建；迟到旧事件误伤新任务；stop 失败仍清标志；只查一次 3s 漏保活 | 区分用户取消并尊重；按 id 匹配；`getAllContinuousTasks` 对账；按 id 停止；失败保留标志；后台有界轮询 15×1s |
| F19-3 | P1 | `AsyncControl` + 9 文件约 20 处 | `fs.writeSync` 短写返回值被忽略，原子写的半截 JSON 被 rename 转正 | 统一 `writeAllText/writeAllBytesView/writeAllBytes` 循环写满，0/负值判失败 |
| F19-4 | P1 | `common/Subscriptions.ets` | base64 解码取 `.buffer` 整池，污染 ss 密码/丢首节点 | 按 `byteOffset/length` 构造视图 |
| F19-5 | P1/P2 | `cpp/napi_init.cpp` `network_info.cpp` `CMakeLists.txt` | 物理网抓取失败回退绑定 VPN 句柄（自环）；快照 `Default` 取自物理缓存；缺 Bearer 被当归类以太网；官方内核缺 `-Bsymbolic` | 回退候选须确为物理网否则保留旧句柄报错；Default 用系统默认网；能力缺失跳过；对齐链接标志 |
| F19-6 | 中 | `common/Subscriptions.ets` | `kcp/xhttp` 等被静默当裸 TCP；`sni=` 空串短路；超长 interval 得 1h；`<div>/<?xml` 绕过网页识别 | 新增 `httpupgrade/http/headerType=http` 映射、未知传输丢弃；`firstNonEmptyParam`；Infinity 钳一年；任何 `<` 开头拒绝 |
| F19-7 | 中 | `common/ClashApi.ets` | `snapshotLegacy` 重复解析器在坏响应抛错/造假节点 | 委托 `snapshot()` |
| F19-8 | 中 | `common/Warp.ets` | `initial_packet_size=1200` 未含 46 字节 DATAGRAM 开销，满包被拒/丢；IPv6 接受 `1.2.3.4::` | 改 `mtu+46`；`::` 左侧禁点分十进制 |
| F19-9 | 中 | `Subscriptions.fetchSubscriptionUsage` + `Index.loadSubUsage` | 本机内核 Clash API 带随机 secret，此请求无 Authorization 恒 401，用量空白 | 增加 `header` 参数，传入 `clashHeaders()` |
| F19-10 | 中 | `Index.applyConnJson/loadStats/backoff` | >5s 间隔被钳 500ms 分母造成假尖峰；HTTP 200 非 JSON 当成功；退避按发起时刻已过期 | 大间隔只重置基线；返回 boolean 决定回退；以结束时刻退避 |
| F19-11 | 中 | `Index.autoUpdateDueSubs/updateSubscription/openSubscriptions/ensureProviderFiles` | 自动额度被并发挡掉白耗；无提示；打开订阅页先串行等待；下载期间被删订阅 provider 复活 | 返回 `'done'/'busy'/'failed'/'stale'`；同 key 口径并撤销额度；先开页后台补；重入守卫+存在性复核 |
| F19-12 | 中 | `Index.saveLog` | await 系统保存面板期间日志数组被 tick/clearLog 改变 | await 前做快照，写与 toast 用快照 |
| F19-13 | 中 | `Index.refreshConnsFromFile` | 流量聚合面板不随 tick 刷新 | 打开聚合面板时同步 `buildTrafficRows` |
| F19-14 | 中 | `VpnExtAbility.delayTick` + `Index.testViaExtension` | 自愈/停止中断测速仍写 `done:true`，界面误报完成 | 新增 `cancelled/expired` 终态并提示中断 |
| F19-15 | 中 | `TaildropShareAbility.ets` `pages/TaildropShare.ets` | 新分享会话无条件删除上一会话仍在发送的临时文件；部分超限掩盖可用记录 | 仅回收 ≥1h 文件；`warning` 与 `error` 分离并展示；100 条上限；循环写满 |
| F19-16 | 低 | `VpnExtAbility` 三处快照缓存、`Index.deleteLogs/loadSubUsage`、`TailscaleFiles.send` | 写失败后去重缓存已前进永不重试；删除不存在的日志报成功；0 字节显示 `—`；负写入量未判 | 写成功后再记缓存；存在才截断并如实提示；`0 B`；`n<=0` 失败 |

- **未修但已定位**：官方内核 `buildStaticSubscriptionConfig` 新建的自动组无人引用导致节点不可达、`buildSubscriptionConfig` 在"有纯节点组且有 PROXY 组"时可产生重复 tag —— 两者修改都会改变既有回归（`audit-subscriptions.cjs` 等）锁定的输出，本轮无执行环境未同步改动；`vmess/hysteria2/tuic/anytls` 链接解析缺失；`buildConnList` 200 条截断影响聚合；Go 桥 `SBStart` 空串语义与 `tailscale_ipc` 256KiB 边界。
- **静态检查**：修改文件 `arkts_check` 0 error（`TaildropShareAbility.ets` 仅既有的 `@kit.ShareKit` 离线索引缺失提示）。
- **r19 真实构建与安装（2026-12-21，经 `harmony` 工具子代理）**：工程根新增 `hvigorw.bat` 转发脚本后，`harmony build mode=release` 共三次成功——1.1.2 未签名 34s、1.1.2 临时合并本机签名配置后已签名 21s（构建后 `build-profile.json5` 已还原为 `signingConfigs: []`）、**1.1.3 未签名 18s**。签名 r19（1.1.2）包 `harmony deploy` 安装并拉起成功，应用在前台仪表页、无崩溃日志；未签名包装机被拒 `9568320 no signature file`（预期）。真机功能验收结果见第十九轮报告 §5.2：已通过「安装/冷启动无崩溃」「VPN 启动：已启动、节点 249 ms、隧道 1、协程 21」「**F19-1 回前台轮询恢复**（Home 25 s 后拉回，两次 dump 间隔 4 s 流量累计/内存读数持续变化）」「日志页可读内核日志」；其余项（长时任务取消、订阅解析、切网、WARP、Taildrop、Tailscale 实网）待验。**交付物为 `E:\1\dist\HarmonyOS-sing-box-1.1.3-unsigned.hap`（151,474,401 B，未签名，`.sha256` 待宿主生成）；1.1.3 包未上机**（unsigned 需重签后安装）。Node 回归套件与 `verify-release.ps1` 自检待跑。

#### 第 18 轮修复速览

| 编号 | 严重度 | 源码位置 | 根因/影响 | 最终处理 |
| --- | --- | --- | --- | --- |
| F18-1 | P1 功能/静默损坏 | `pages/Index.ets` `shareConfigFile`、`exportFile` | `writeSync(string)` 返回字节数却与 UTF-16 `length` 比较，中文/emoji 配置导出误报失败；回退分块复制忽略短写返回值，77,777/240,025 B 仍报成功；失败残留半截目标 | 统一 UTF-8 字节编码/循环写满；按字节校验；失败清理半截目标并报错 |
| F18-2 | P1 功能/路径漂移 | `common/Subscriptions.ets` `sanitizeConfigFile`、改名逻辑 | 超长/替换名加哈希后 84～90 字符，二次加载再截断重算 → config 漂移、旧配置成孤儿；emoji 切出孤立代理项；`...` 不收敛 | 规范形 ≤80（正文 66 + `~8hex` + `.json`），循环折叠/代理对安全，改名同样走规范化，保存重载稳定 |
| F18-3 | P1 配置覆盖 | `pages/Index.ets` `isReservedConfigName`、`common/Subscriptions.ets` 清单 | 两处漏 `tailscale-terminal` 且 Index 大小写敏感；同名配置/订阅可覆盖终端偏好文件且自身从配置列表消失，旧账本也不改名 | 补齐清单 + 小写归一；旧账本自动改名为 `sub-*`；遍历 26 个保留名验证三处一致 |
| F18-4 | P1 功能/稳定性 | `pages/Index.ets` `readUriText`、`importConfig`、`readKernelLog` | 单次 `readSync` 短读截断/补 NUL；未限制大小先分配缓冲可 OOM；8 MB 按 UTF-16 计数且导入不校验结构；kernel.log 短读后水位前进导致尾部永久缺失 | 16 MB/8 MB 先限大小、分块循环读满；导入按 UTF-8 字节复核并跑 `validateKernelConfig`；日志按 64 KB 循环读满 |
| F18-5 | P2 健壮性 | `pages/Index.ets` `applyConnJson`、`buildConnList` | `connections` 混入 null/标量、`metadata:null`、`chains` 非数组时抛错/计数不更新；字符串 chains 被按字符拆成幽灵出站；坏根保留旧列表 | 顶层/条目/metadata/chains 逐级校验，只取字符串链；坏根重置隧道占位行 |
| F18-6 | P2 误导提示 | `pages/Index.ets` `cleanLogs` | 先加释放量再操作，占用/失败仍提示「已清理日志 X」 | 仅成功才计释放字节，失败计数并提示「部分清理/未能清理」 |
| F18-7 | P2 文件名碰撞 | `common/TailscaleFiles.ets` `safeName` | 近 200 字节的替换名在加哈希超限时退回无哈希原名，与字面合法名碰撞覆盖 | 统一按 UTF-8 预算截正文 + 短哈希 + 保留扩展名，≤200 字节且二洗稳定 |

### 第 18 轮最终交付产物（真实 release 构建，已落盘 `E:\1\dist`）

构建命令：`hvigorw --mode module -p product=default -p buildMode=release --no-daemon assembleHap`。

| 产物 | 绝对路径 | 字节数 | SHA256 |
| --- | --- | ---: | --- |
| r18 已签名 release HAP | `E:\1\dist\HarmonyOS-sing-box-1.1.2-r18-signed.hap` | 152,678,430 | `B5886875F31D471BCA669EE73A209FF6E57BD1A9F35AC127DB412AB17B10795E` |
| r18 未签名 release HAP | `E:\1\dist\HarmonyOS-sing-box-1.1.2-r18-unsigned.hap` | 151,459,077 | `76BDC69524A60B86673901102959FBCB1E1A1D2F092807B6ADD713F1CAF4CA57` |

- 已写入对应 `.sha256` 伴随文件。
- **最终构建**：未签名 `BUILD SUCCESSFUL in 20 s 644 ms`（33 tasks：25 executed / 8 up-to-date）；已签名 `BUILD SUCCESSFUL in 18 s 558 ms`（33 tasks：25 executed / 8 up-to-date，CompileArkTS、PackageHap、SignHap 全部完成）。两包 `module.json` 均 `debug=false / buildMode=release`，版本 `1.1.2 / 1000012`。
- **发布自检**：两包均 `PASS（0 项警告）`、退出码 0；必需条目齐全；双内核两 `.so` 共 136.5 MB；无调试探针/备份/source map；release `debug=false`；配置净化；敏感规则 0 命中；仅回环绕过明文；未签名版 `[OK] 未签名（允许）`，签名版 `[OK] 已签名`。对 `E:\1\dist` 最终文件再次运行原 `verify-release.ps1` 复核通过。
- **签名安全**：仅在隔离临时副本注入既有 `signingConfigs`，`try/finally` 还原，`PROFILE_RESTORED=True`；隔离副本与原工程 clean `build-profile.json5` SHA256 均 `5AA7CE9E30958B0D9C8E3F329D62F59D2A591C47E17E5D9928C5FE277561F9BC`（`signingConfigs: []`），未输出/归档签名材料。
- **关于默认 debug 尝试**：本轮最初隔离副本默认构建（未传 `buildMode`）重试后成功，但被严格自检判定为 `debug=true / buildMode=debug` 且含 `sourceMaps.map`，**未作为交付物**（仅在临时目录）；随后改为显式 release 重建，上表为唯一 r18 交付 HAP。
- **历史保护**：r16 基线 `HarmonyOS-sing-box-1.1.2-r16-signed.hap`（154,413,742 B / `11FF8B…CE6C`）与 `fixed-signed` 均未覆盖。

### 历史产物（供追溯，不是第 18 轮新包）

| 产物 | 路径 | 字节数 | SHA256 |
| --- | --- | ---: | --- |
| r17 已签名（临时目录交付，当时未落盘 dist） | `C:\Users\1\AppData\Local\Temp\r17-artifacts\HarmonyOS-sing-box-1.1.2-r17-signed.hap` | 154,421,466 | `CFD1858DF23232643FD2FA797094E57C9EE540E8066EA3285D80DEFEA0F62BBD` |
| r17 未签名（同上） | `C:\Users\1\AppData\Local\Temp\r17-artifacts\HarmonyOS-sing-box-1.1.2-r17-unsigned.hap` | 153,177,522 | `6F41D5C95C178C47D1DFD616CF802B8AEE60669C6FA264EF3023D54B6C19C9BD` |
| r16 修复版签名包（第十八轮起点） | `E:\1\dist\HarmonyOS-sing-box-1.1.2-r16-signed.hap` | 154,413,742 | `11FF8B8138D403A04C35514C7BE91459995CFC5EB51249A76F34029FB839CE6C` |
| 1.1.2 修复版签名包（历史） | `E:\1\dist\HarmonyOS-sing-box-1.1.2-fixed-signed.hap` | 154,406,957 | `62486115EF49FBC74BD0B0EE9FFF1FAD6AECDE65FA74CFF7A56A9121757ECFC9` |

> 历史签名采用本机 DevEco 调试证书并构建后还原；零售机安装仍受调试 Profile 绑定 UDID 限制，正式分发走 AppGallery。各轮哈希不可混用。

### 第 18 轮源码改动清单与 Diff 口径

受版本控制文件（`git diff --numstat` 为当前工作树对 HEAD 总量，**包含 r16/r17 尚未提交的改动**，不能整表归为 r18）：

| 文件（相对 `E:\1\github`） | numstat（总） | 本轮范围 |
| --- | ---: | --- |
| `harmony/Demo/entry/src/main/ets/common/Subscriptions.ets` | +118 / −24 | 含 r17 +73/−7；r18 增量：配置文件名规范化重写、清单补 `tailscale-terminal`、改名走规范化 |
| `harmony/Demo/entry/src/main/ets/common/TailscaleFiles.ets` | +6 / −13 | 全部 r18：`safeName` 近 200 字节替换名统一截断+哈希 |
| `harmony/Demo/entry/src/main/ets/pages/Index.ets` | +380 / −169 | 含 r16/r17 未提交；r18：导出/分享、URI/日志读取、import 校验、连接统计、cleanLogs、保留名校验 |
| `harmony/Demo/entry/src/main/ets/common/KernelConfig.ets` | +21 / −8 | r17 既有，r18 未改 |
| `harmony/Demo/entry/src/main/ets/common/OvpnImport.ets` | +11 / −1 | r17 既有，r18 未改 |
| `harmony/Demo/entry/src/main/ets/entryability/EntryAbility.ets` | +7 / −5 | r17 既有，r18 未改 |
| `harmony/Demo/entry/src/main/ets/components/TailscaleTerminalView.ets` | +9 / −4 | 前轮既有，r18 未改 |
| `harmony/Demo/entry/src/main/ets/components/TailscaleTools.ets` | +17 / −3 | 前轮既有，r18 未改 |
| `tools/test-tailscale-review.cjs` | +3 / −0 | 前轮既有，r18 未改 |

新增未跟踪测试 `E:\1\github\tools\audit-round18.cjs`（35,135 B，21 条断言；git numstat 不列未跟踪文件）。前轮未跟踪的 r16/r17 测试保留。本轮未回退任何前轮改动；`build-profile.json5` 仅隔离副本临时注入签名，不是源码交付改动。

### 第十八轮验证与证据

- **release 编译/打包**：隔离副本 `%TEMP%\r18-build\harmony\Demo`，复制后及源码定稿后两次核对 `entry/src` 335 个文件 SHA256：`mismatches=0`。未签名/已签名 release 均 `BUILD SUCCESSFUL`，自检 PASS 0 警告。过程细节见[构建与验证记录-r18.md](构建与验证记录-r18.md)与[构建证据摘要](证据/build-r18-verification.log)。
- **离线全部 25 套件**：EXIT 全 0、`TOTAL_SUITES=25 FAILED=0`；新 `audit-round18.cjs` 为 `ROUND18 passed=21 failed=0`（F18-1 3、F18-2 3、F18-3 3、F18-4 5、F18-5 3、F18-6 2、F18-7 2）。逐项见[回归摘要](证据/regression-r18-summary.log)、[新套件完整输出](证据/round18-regression-full.log)与报告 §5.2。
- **红灯→绿灯**：回归测试桩自身缺口与一处计数期望修正后、改产品源码前为 19 失败 / 1 通过；修复后 21/21 全绿，既有 24 套无回归。详见报告 §3、§5.2。
- **验证边界与真机进展（务必阅读）**：上面第 18 轮离线结论是 **release 编译构建 + 严格发布自检 + 离线真实函数回归通过**，不等于所有功能已全面验收。后续真机阶段已完成：`hdc install -r` 覆盖升级、`aa start` 拉起、既有 VPN 授权下的启动与状态栏 VPN 图标、首页/日志/工具/设置多页面操作、Chrome 经 VPN 加载 `https://example.com`、4 个其他应用后台运行约 6.5 分钟稳定性抽样；结果见[真机后台稳定性测试-r18-20261221.md](真机后台稳定性测试-r18-20261221.md)。仍未系统验收：签名 Profile UDID 在其他零售机的安装、Tailscale 实网、真实 OpenVPN 握手、订阅下载、系统分享/文件选择器真实 URI、数小时后台/息屏/省电冻结/内存压力等长时场景；详见真机报告 §5 与第十八轮报告 §6。

---

<a id="part02"></a>

## 第二部分　sing-box HarmonyOS 客户端 · 深度审计（第十五轮）

- **日期**：2026-12-19
- **工程**：`E:\1\github\harmony\Demo`（`com.singuedene.singbox`，versionName 1.1.2 / versionCode 1000012）
- **对象基线**：`E:\1\dist\HarmonyOS-sing-box-1.1.1-dual-signed.hap`
- **本轮定位**：在历史第 1–14 轮（已归档于 `E:\1\dist\release-1.1.2\HarmonyOS-sing-box-technical-archive-1.1.2.md`）
  的基础上，针对**前轮未覆盖或回归失守**的点再挖一轮，并给出可复现的构建/测试证据。
- **能力边界**：本机无真机/模拟器（`harmony devices` 返回空）。因此运行时行为**未**做端到端验证，
  本轮结论全部建立在：源码通读 + `arkts_check` 静态检查 + 真实 hvigor 构建 + 21 个离线回归套件之上。

---

### 1. 结论

1. 修复 **2 处真实缺陷**（详见 §3）：一处产品健壮性缺陷、一处回归测试替身缺陷；新增 1 个回归用例。
2. 修复后：
   - `arkts_check`：**0 error**（152 warning，均为历史既有的“可抛异常未处理/废弃 API/兼容版本提示”，见 §5）；
   - hvigor 构建：**BUILD SUCCESSFUL**（未签名 18s、签名 16s）；
   - 发布自检 `verify-release.ps1`：**PASS（0 项警告）**；
   - 离线回归：**21 个套件全部 exit=0，FAILED=0**。
3. 产出修复版签名包 `HarmonyOS-sing-box-1.1.2-fixed-signed.hap`（见 README 产物表）。
4. **未声称**“所有功能已在真机验证正常”——受限于无设备。详见 §6。

---

### 2. 审计范围与方法

| 维度 | 做法 |
| --- | --- |
| 通读核心模块 | `vpnextension/VpnExtAbility.ets`（1533 行）、`entryability/EntryAbility.ets`（716 行）、`common/KernelConfig.ets`（1189 行）、`common/ConfigFiles.ets`、`common/VpnState.ets`、`common/ClashApi.ets`、`common/OvpnImport.ets`、`common/Warp.ets`、`common/Resilience.ets`、`common/TailscaleFiles.ets`、`common/WatchdogWork.ets`、`watchdog/WatchdogExtension.ets`、`shareextension/TaildropShareAbility.ets`、`cpp/napi_init.cpp`、`cpp/network_info.cpp`、`cpp/tailscale_ipc.cpp` |
| 重点抽查 | `pages/Index.ets`（11450 行）中的生命周期（`aboutToAppear/aboutToDisappear/onPageShow/onPageHide/onAppear`）、VPN 启停状态机（`startVpn/stopVpn/syncVpnState/applyVpnPhase/handleVpnLost`）、配置读写（`saveConfig/exportFile/importConfig/doFactoryReset/listConfigs/openDir/openFile`）、轮询（`tick/loadStats/applyConnJson`）、订阅（`updateSubscription`） |
| 静态检查 | `arkts_check`（捆绑离线 ArkTS linter），针对全部 25 个 `.ets` |
| 构建 | `harmony/Demo/build.ps1`（DevEco 自带 node + hvigorw + jbr），未签名 / 签名两次 |
| 发布自检 | `tools/verify-release.ps1`（包结构 / 双内核 / 无调试残留 / 配置净化 / 敏感串 / 明文限制 / 签名） |
| 回归 | 21 个 `tools/*.cjs` 套件（提取真实源码方法 + Node test/vm 运行） |

**特别说明（版本）**：任务给的是 1.1.1 的 HAP，但仓库源码树已是 1.1.2（含历史 14 轮对 1.1.1 问题的修复，
例如订阅 `default` 非法、日志裁剪短读、Taildrop 收发偏移、`onAppear` 定时器复位等）。本轮修复叠加在 1.1.2 源码上，
故产物版本号为 1.1.2。1.1.1 基线 HAP 未改动（保留为对照）。

---

### 3. 问题逐项（本轮）

#### F15-1　回归测试替身缺依赖导致「订阅整份配置更新」假失败（P1 · 测试可信度）

- **现象**：`node tools/test-tailscale-review.cjs` 中 `subscriptionControllers` 用例失败：
  `AssertionError: full JSON update retained old route`（期望更新后 `example.json` 的 `route` 为 `undefined`，实际仍是 `{final:'old-route'}`）。
- **根因**：`pages/Index.ets` 的 `updateSubscription()` 现在会调用从 `Subscriptions.ets` 导入的
  `applyUsageSnapshot(next, dl.usage, next.updatedAt)`（约 8760 行）。测试用 `methods()` 把
  `updateSubscription` 单独抽出编译，注入的依赖表里**没有** `applyUsageSnapshot`
  → 运行到该行抛 `ReferenceError: applyUsageSnapshot is not defined` → 进入 catch 回滚分支
  （把刚备份的旧 `example.json` 恢复回来）→ 磁盘上仍是旧配置、旧 `route`。
- **判定**：这是**测试替身缺陷（假失败）**，不是产品逻辑回归。产品真实运行时该符号由顶部 import 正常解析。
- **修复**：`tools/test-tailscale-review.cjs` 依赖注入补齐
  `applyUsageSnapshot: sub.applyUsageSnapshot` 与 `cleanupSubscriptionFiles: sub.cleanupSubscriptionFiles`
  （用真实实现，而非空桩，以便继续校验真实行为）。
- **验证**：该套件由 `4 pass / 1 fail` 变为 `5 pass / 0 fail`；断言 `rejects wrong source mode without writes`
  等其余行为仍全部符合预期。

#### F15-2　`loadNodeServers` 对非对象配置元素不设防，可中断页面初始化（P1 · 健壮性）

- **位置**：`entry/src/main/ets/pages/Index.ets` — `loadNodeServers()`（约 9028 行起）与 `collectNodeServers()`。
- **现象（代码证据）**：
  - `collectNodeServers(arr, …)` 原实现：`const rec = arr[i] as Record<string, Object>; const tag = rec['tag']…`，
    若 `arr[i]` 为 `null`/`undefined`，取属性直接抛 `TypeError`。
  - `loadNodeServers()` 中 `const provs = (cfg['providers'] as Object[]) ?? [];` 再 `provs[i] as Record` 同样不设防；
    且顶层 `cfg['outbounds']` 未校验是否真为数组。
  - **关键**：`loadNodeServers()` 在根组件 `.onAppear()` 回调里**直接调用**（约 946 行），该回调
    **没有 try 包裹**。一旦抛错，同回调后续的 `loadUiSettings / loadDash / loadLog / watchNetChanges / resumeUiPolls`
    全部不会执行 → 设置不加载、网络监听不注册、500ms 轮询不启动，页面停留在初始态。
- **触发面**：`config.json` / 任意激活配置由用户可编辑，`outbounds`、`providers` 里混入 `null`、
  数字、字符串、嵌套数组（手写错误、外部导入配置）即可能命中。
- **修复**：
  - 顶层用 `Array.isArray(...)` 判定 `outbounds` / `providers`，非数组按空处理；
  - 遍历 `providers` 前校验元素是对象；`collectNodeServers` 对每个元素做
    `null/undefined/非对象/数组` 跳过；
  - 保持“静态节点在前、provider 派生节点在后”的原有收集顺序与命名规则不变。
- **回归**：新增 `tools/audit-config-nodes.cjs`，构造含 `[null, 5, ['nested'], {合法节点}, {缺 server}]` 的
  `outbounds` 与含 `[null, {合法}, {缺 tag}]` 的 `providers`，断言 `loadNodeServers()` **不抛异常**且只收集到
  `['nodeA','sub/P']`。运行通过。
- **兼容性**：`arkts_check` 对 `Index.ets` **0 error**；hvigor 重新构建 **BUILD SUCCESSFUL**。

---

### 4. 已验证为健壮（本轮复核，无需改动）的关键点

以下均通过源码复核 + 既有/新增回归确认无回归（详细断言见 `证据/regression-tests.log`）：

- **VPN 扩展状态机**：`onCreate` 清理陈旧内核→轮询等真正退出→建连；`protectProcessNet` 失败**拒绝启动内核**
  （防 tun 自环/协程暴涨）；启动 40s 总超时守护；`pollKernelState` 失败用新 fd 重试；自愈两级（重建连接→重建会话）
  带 45s 冷却、窗口内 3 次上限、持久化预算（`consumeRestartBudget` 严格模式）；`onDestroy` 统一清所有定时器/连接。
- **日志裁剪**：`trimRuntimeLog` 循环 `readSync` 读满、`utf8LogTail` 严格解码 + 按真实 LF 对齐，`running=true` 时
  对内核长期持有的文件直接跳过（避免写进已删除 inode）。
- **原子写**：`VpnState.writeTextAtomic` / `Resilience.writeAtomic` / `EntryAbility.recoveryAllowed` 均为
  “唯一临时名 + rename + 备份恢复”，失败不丢旧内容。
- **Clash API 解析**：`parseProxies/parseDelayResponse/snapshotLegacy` 对非 JSON、顶层数组、坏条目、非法 delay 全部降级为空/0。
- **OpenVPN 导入**：仅 https、二次跳转协议复检、HTML 识别、`remote` 缺失明确报错、无 `📦 sing-box` 选择器明确报错。
- **WARP MASQUE**：`splitEndpoint` 正确处理 `[IPv6]:port`/裸 IPv6/非法端口；`withPrefix` 严格校验 IPv4/IPv6 与前缀；
  `jsonString` 转义动态字段；保留名校验防止覆盖账本/密钥。
- **Taildrop 收发**：`send` 按文件偏移分块（`readSync{offset,length}`）避免重复块；`download` 校验声明大小、
  偏移前进、失败删半截文件；`safeName` 按 UTF-8 字节截断并加短哈希防撞名与路径穿越。
- **看门狗**：读内核子目录心跳、刚开启 60s 宽限、FAILED 用 `since` 判年龄、永久错误直接放弃并清预算、按来源独立预算文件。
- **NAPI 边界**：字符串长度上限、空指针/非法 UTF-8 回退空串、`deferred` reject 后再抛、socket `CLOEXEC`+超时、
  响应 4MB 上限、`/proc` 解析边界收敛。

---

### 5. 静态检查说明（`arkts_check`）

- 对全部 25 个 `.ets`：**0 error**。
- 152 条 warning 均为历史既有类别，非本轮引入：
  - `Function may throw exceptions. Special handling is required.`（提示型，多数调用点已有 try/兜底）；
  - `'getContext'/'showToast'/'FaultLogger'/'AlertDialog'` 等 **废弃 API** 提示；
  - `The 'xxx' API is supported since SDK version N. However, the current compatible SDK version is 10.`
    —— 该提示由 `arkts_check` 自带 SDK 的默认 compatible 值（10）产生，**与工程 `build-profile.json5`
    声明的 `compatibleSdkVersion: '26.0.0'` 不一致**，属**检查器环境口径**，不代表工程真实最低版本；
  - `Now the module for 'libentry.so' is not verified …` —— NAPI 校验提示。
- **一个需澄清的“报错”**：对全量文件运行时，`arkts_check` 曾报
  `shareextension/TaildropShareAbility.ets … Cannot find module '@kit.ShareKit'`。经核实：
  - 该文件确实使用 `import { systemShare } from '@kit.ShareKit'`（分享数据接收）；
  - DevEco SDK 中**存在** `sdk\default\hms\ets\kits\@kit.ShareKit.d.ts`，真实 hvigor 构建 **BUILD SUCCESSFUL**；
  - 该错误是因为 `arkts_check` 自动探测到了另一套不含 HMS Kit 的独立 SDK（`E:\1\tools\ohos-sdk\windows\26.0.0`）。
  - 结论：**环境口径造成的假报错，非产品缺陷**；以真实 hvigor 构建为准。
  - 另注：`common/TailscaleFiles.ets` 内有一处注释称“API 26 已移除 ShareKit”——该注释与当前 SDK 事实不符
    （已不影响行为，本轮不改代码，仅记录，避免误导后续维护）。

---

### 6. 残余风险与未覆盖范围（据实声明）

1. **无真机/模拟器 → 运行时未验证**：以下均**未**在设备上端到端跑通，属于本轮证据盲区：
   VPN 授权与隧道连通性、真实联网/分流、订阅真实下载与用量、Tailscale 登录/文件传输/SSH 终端、
   WARP 实网生成、通知与长时任务、崩溃自愈的真机时序。
2. **签名包可安装性**：调试签名 Profile 需绑定目标设备 UDID；当前无设备，无法验证 `hdc install` 与首启授权。
3. **静态检查口径**：`arkts_check` 的 compatible=10 提示与 ShareKit 假报错如上，不能据此声称“零 warning”。
4. **历史遗留（沿用前轮报告，未在本轮关闭）**：
   - 订阅 `autoTag + DIRECT` 旧账本的自动修复兼容性（`invalidGroupDefault` 仅覆盖生成期校验，未穷尽所有历史订阅）；
   - `config.json` 全量 route/DNS/HTTP/inbound 引用闭合未做穷尽校验；
   - `repairLegacySubscriptionConfigs` 无旧文件备份回滚（原子写有，迁移无）；
   - 仪表盘「节点 —」在无静态手选节点时仍显示占位；
   - `isFatalConfigError / isPermanentFailure` 关键词匹配偏宽，存在误判可恢复错误为永久错误的可能。
5. **本轮对 `loadNodeServers` 的修复**只保证“不因非对象元素中断初始化”，未改变节点收集的字段语义；
   对极端畸形配置仍以“跳过坏元素”处理，不保证还原出全部预期节点。

---

### 7. 证据文件

- 构建：`证据/build-baseline.log`（基线未改）、`证据/build-fix-unsigned.log`（修复后未签名）、`证据/build-fix-signed.log`（修复后签名）
- 回归：`证据/regression-tests.log`（21 套件完整输出，末尾 `TOTAL_SUITES=21 FAILED=0`）
- 产物 SHA256：见 `README-总览.md`「交付产物」；签名包随附 `E:\1\dist\HarmonyOS-sing-box-1.1.2-fixed-signed.hap.sha256`
- 历史对照：`E:\1\dist\release-1.1.2\HarmonyOS-sing-box-technical-archive-1.1.2.md`（第 1–14 轮）

---

<a id="part03"></a>

## 第三部分　sing-box HarmonyOS 客户端 · 深度审计（第十六轮）

- **日期**：2026-12-19
- **基线包**：`E:\1\dist\HarmonyOS-sing-box-1.1.2-fixed-signed.hap`（154,406,957 B，SHA256 `62486115…7ECFC9`，第 15 轮修复版）
- **工程**：`E:\1\github\harmony\Demo`（`com.singuedene.singbox`，versionName 1.1.2 / versionCode 1000012）
- **本轮范围**：前 15 轮未充分覆盖的模块 —— `Subscriptions` 节点链接解析、`TailscaleTools` / `TailscaleTerminalView` / `TailscaleTerminal` / `TailscaleClient`、`Index` 的日志读取 / 网络质量 / STUN / 模式同步 / 数据量统计 / 恢复出厂备份等。
- **能力边界**：本机仍**无真机/模拟器**连接；结论以 **源码通读 + `arkts_check` + 真实 hvigor 构建 + 离线回归** 为证据，**未做真机端到端运行验证**。

---

### 1. 结论

本轮定位并修复 **3 处缺陷**（1 处功能性、2 处健壮性/稳定性），并新增 2 个回归套件：

| 编号 | 严重度 | 位置 | 问题 | 处理 |
| --- | --- | --- | --- | --- |
| F16-1 | P1（功能） | `components/TailscaleTools.ets` | Tailscale「显示登录二维码」永远编码空串：`qrDialog` 的 `authURL` 固化在字段初始化时（此时 endpoints 为空） | 打开前用当前 `AuthURL` 重建 `CustomDialogController` |
| F16-2 | P2（健壮性） | `components/TailscaleTools.ets` | 出口节点列表 `peer.TailscaleIPs[0]` 直取，运行时字段缺失会抛错 | 改为 `(peer.TailscaleIPs ?? [])[0] ?? ''` |
| F16-3 | P2（稳定性） | `components/TailscaleTerminalView.ets` | 终端「复制」由 `onClick` 直接调 async，`runJavaScript`/剪贴板失败会变成未处理 Promise 拒绝且无提示 | 包 try/catch，成功/失败都 toast |

验证结果：
- 改动文件 `arkts_check`：**0 error**（仅历史既有 warning）；
- hvigor 构建：**BUILD SUCCESSFUL**；发布自检 `verify-release.ps1`：**PASS（0 项警告）**；
- 离线回归：**23 个套件全部通过，FAILED=0**（含本轮新增 fuzz 98 断言 + UI 结构回归 14 断言）。

---

### 2. 问题详情

#### F16-1　Tailscale 登录二维码永远为空（P1 · 功能缺陷）

- **证据（SDK 原文）**：`custom_dialog_controller.d.ts`
  - 第 56–61 行：“To listen for data changes in the builder, use the @Link or @Consume decorator; other decorators, such as @Prop and @ObjectLink, do not apply.”
  - 第 777–782 行：“**Custom dialog box parameters do not support dynamic updates.**”
- **根因**：`TailscaleTools` 中
  `private qrDialog = new CustomDialogController({ builder: TailscaleAuthQR({ authURL: this.endpoint()?.AuthURL ?? '' }), … })`
  是**字段初始化器**，在结构体构造时求值；此时 `endpoints` 仍为空 → `authURL` 被固化为 `''`。之后用户触发登录、`endpoint.AuthURL` 变为真实链接，
  但 dialog 参数不支持动态更新，`this.qrDialog.open()` 渲染的二维码依旧编码空串。
  该入口只在 `if (endpoint.AuthURL)` 为真时出现，因此用户点“显示登录二维码”看到的是**空白/无效二维码**，无法手机扫码登录。
- **修复**：新增 `showAuthQR()`：读取**当前** `endpoint()?.AuthURL`，用它**重建** controller 后再 `open()`；空 URL 时 toast 提示。字段初始化为占位 controller。
  点击入口由 `() => { this.qrDialog.open(); }` 改为 `() => { this.showAuthQR(); }`。
- **回归**：`tools/audit-round16-ui.cjs` 断言 —— `qrDialog` 初始化器不再引用 `this.endpoint()`、`showAuthQR` 存在且用当前 AuthURL 重建并 open、QR 按钮调用 `showAuthQR`。

#### F16-2　出口节点列表 `TailscaleIPs[0]` 未兜底（P2 · 健壮性）

- **位置**：`TailscaleTools.ets` `choosingExit` 分支：`Text(peer.TailscaleIPs[0] || '')`。
- **问题**：`TailscalePeer.TailscaleIPs` 类型为 `string[]`，但数据来自 Go 侧 JSON 反序列化，运行时可能缺失（同文件其他位置均用 `(peer.TailscaleIPs ?? [])[0] ?? ''` 兜底，说明作者也承认该字段运行时可能为空）。直取 `[0]` 在 `undefined` 上会抛 `TypeError`，导致出口节点列表渲染失败。
- **修复**：改为 `(peer.TailscaleIPs ?? [])[0] ?? ''`。
- **回归**：`audit-round16-ui.cjs` 断言不再出现 `peer.TailscaleIPs[0]` 直取。

#### F16-3　终端「复制」未处理 Promise 拒绝（P2 · 稳定性）

- **位置**：`TailscaleTerminalView.ets` `copy()`，由按钮 `onClick(() => { this.copy(); })` 调用（未 await）。
- **问题**：`controller.runJavaScript('window.copySelection()')` 或 `pasteboard.setData(...)` 任一 reject 时，`copy()` 返回的 Promise 无人 `.catch`，形成未处理拒绝（页面无任何反馈，hilog 一条 unhandled rejection）。
- **修复**：`copy()` 内 try/catch，成功 `toast('已复制')`，失败 `toast('复制失败：'+message)`（与同文件 `paste()` 一致）。
- **回归**：`audit-round16-ui.cjs` 断言 `copy()` 含 try/catch 且失败有提示。

---

### 3. 本轮审计覆盖与结论

| 模块 | 结论 |
| --- | --- |
| `Subscriptions.ets` 解析（vless/trojan/ss、base64、queryMap、splitHostPort、UUID/端口/服务器校验、normalizeInterval、sanitizeTag、sanitizeConfigFile、parseSubscriptionUserinfo/Usage、buildSubscriptionConfig/buildStaticSubscriptionConfig） | 通读 + 对抗性 fuzz（98 断言）通过；未发现崩溃/越权 |
| `TailscaleTools.ets`（状态机、inbox 隔离、发送分组、SSH、exit 节点、分享） | 发现 F16-1 / F16-2，已修 |
| `TailscaleTerminalView.ets`（轮询/偏移/主题/复制粘贴） | 发现 F16-3，已修；轮询 epoch/偏移逻辑复核无新增问题 |
| `TailscaleTerminal.ets`（偏好清洗/渲染/原子写） | 清洗与原子写健壮；`terminalRenderOptions` 的 `font-family/size` 受 `followTheme` 门控属既有设计，未擅改 |
| `TailscaleClient.ets` / 通知 / Watchdog | 复核无新增问题 |
| `Index.ets` 日志读取（`loadLog/readKernelLog` 短读+水位）、质量测试、STUN 校验、模式同步（`syncModeFromFile/syncModeLocal/setMode` 的 seq/session 守卫）、`computeDataSize/cleanLogs/wipeCoreData`、恢复出厂备份（`backupFiles` → zlib 支持目录压缩） | 复核无新增缺陷 |
| 双内核数据目录 / 原子写 / 恢复出厂取消路径 | 复核健壮 |

**本轮未改动**但记录为残余（见 §5）：`clearAppCache` 对缓存子目录用非递归 `rmdirSync`，非空子目录清不掉（仅影响“缓存已清理”的提示与部分残留，不影响主功能）；`terminalRenderOptions` 自定义配置里 `font-family/font-size` 受 `followTheme` 门控的语义。

---

### 4. 验证证据

- 静态检查：改动文件 `arkts_check` **0 error**（warning 为既有可抛异常/废弃 API/兼容版本提示）。
- 构建：`证据/build-r16-unsigned.log`（BUILD SUCCESSFUL 20s 642ms）、`证据/build-r16-signed.log`（BUILD SUCCESSFUL 16s 320ms，verify PASS 0 项警告）。
- 回归：`证据/regression-tests-r16.log`（23 套件完整输出，末尾 `TOTAL_SUITES=23 FAILED=0`）。
- 新增回归：`tools/audit-fuzz-round16.cjs`（不可信输入 fuzz，98 断言）、`tools/audit-round16-ui.cjs`（UI 修复结构回归，14 断言）。

---

### 5. 残余风险与未覆盖范围（据实声明）

1. **无真机/模拟器**：以下运行时行为仍未验证 —— Tailscale 登录二维码在真实登录流程下的渲染、出口节点列表、终端复制、VPN 隧道联网/分流、订阅真实下载、WARP、通知、后台保活与自愈时序。
2. **F16-1 的修复方式**（在打开前重建 `CustomDialogController`）符合 SDK 对“参数不支持动态更新”的约束，但“运行时重建 controller 再 open”的具体表现仍建议真机确认一次。
3. **签名包可安装性**：调试签名 Profile 需绑定目标设备 UDID，本机无设备，未验证 `hdc install` 与首启授权。
4. **`arkts_check` 口径**：其默认 compatible=10 的版本提示与 `@kit.ShareKit` 假报错属检查器环境问题，真实 hvigor 构建为准（见第 15 轮报告 §5）。
5. **历史遗留**（沿用第 15 轮，未在本轮关闭）：订阅 `autoTag+DIRECT` 旧账本兼容、全量 route/DNS 引用闭合未穷尽校验、`repairLegacySubscriptionConfigs` 无旧文件备份回滚、仪表盘「节点 —」占位、`isFatalConfigError` 关键词偏宽。
6. **本轮记录的次要项**：`clearAppCache` 子目录非递归清理、终端自定义主题 `font-family/font-size` 的 `followTheme` 门控语义，均未改动，仅供参考。

---

### 6. 产物

| 产物 | 路径 | 大小 (B) | SHA256 |
| --- | --- | --- | --- |
| 第 16 轮修复版签名包 | `E:\1\dist\HarmonyOS-sing-box-1.1.2-r16-signed.hap` | 154,413,742 | `11FF8B8138D403A04C35514C7BE91459995CFC5EB51249A76F34029FB839CE6C` |
| 同次未签名包 | `...\entry-default-unsigned.hap` | 153,168,464 | `C23FF4E2398502FD36F094F095EC00FBCA8CA4BEDC9877332310945C57443B71` |

签名构建使用本机调试证书临时合并 `build-profile.json5`，构建后已还原（`RESTORED_OK=True`，仓库内 `signingConfigs` 仍为空数组，未提交任何密钥）。

### 7. 证据文件

- `证据/build-r16-unsigned.log`、`证据/build-r16-signed.log`、`证据/regression-tests-r16.log`
- 源码：`components/TailscaleTools.ets`、`components/TailscaleTerminalView.ets`
- 回归：`tools/audit-fuzz-round16.cjs`、`tools/audit-round16-ui.cjs`

---

<a id="part04"></a>

## 第四部分　sing-box HarmonyOS 客户端 · 深度审计（第十七轮）

- **日期**：2026-12-21
- **起点 / 回归基线**：`E:\1\dist\HarmonyOS-sing-box-1.1.2-r16-signed.hap`（154,413,742 B，SHA256 `11FF8B8138D403A04C35514C7BE91459995CFC5EB51249A76F34029FB839CE6C`，本轮只读复核仍在且哈希未变）
- **源码工程**：`E:\1\github\harmony\Demo`（bundleName `com.singuedene.singbox`，versionName `1.1.2` / versionCode `1000012`；compileSdkVersion `26.0.1`，compatible/targetSdkVersion `26.0.0`）
- **本轮范围**：`common/KernelConfig.ets`、`common/Subscriptions.ets`、`entryability/EntryAbility.ets`、`pages/Index.ets` 缓存清理、`common/OvpnImport.ets` 的逐服务器协议，以及对应回归。
- **能力边界（先说明）**：本机没有真机/模拟器连接，也没有可调用的 `harmony` 设备工具。本轮能证明的是**真实源码改动、真实 hvigor/ArkTS 编译打包、发布自检、离线真实函数执行回归**；**不能声称所有功能已在真机上端到端正常**（VPN 授权、真实隧道联网、系统后台保活时序、订阅下载、Tailscale 等仍需真机验收）。

---

### 1. 结论

本轮共定位并修复 **6 处源码问题**，归入 5 个缺陷族 F17-1～F17-5（F17-2 与 F17-4 各含一个在回归编写中进一步发现/补齐的边界），另新增 1 个包含 **45 条断言**的回归套件。

| 编号 | 严重度 | 位置 | 真实问题 | 最终处理 |
| --- | --- | --- | --- | --- |
| F17-1 | P1（功能） | `common/KernelConfig.ets` `normalizedMemoryLimit` / `applyMemoryTuning` | `experimental.debug` 只有 `memory_limit` 且值非法（如 `"96MiB2"`、`-1`）时，剔除后 debug 已空，但旧代码只改临时对象不返回、原非法 debug 仍写回；内核会拒绝整份配置，本地内核/VPN 配置均可能启动失败 | 校验 number 为有限且非负（0 保留）；函数返回 `Record<string, Object>`；debug 清空时返回不含 debug 的重建对象；两处调用点都用返回值覆盖 `experimental` |
| F17-2a | P1（功能/数据丢失风险） | `common/Subscriptions.ets` `sanitizeTag` | 53–60 字符普通标签被静默截断为 52 字符却不追加哈希，前 52 字符相同的不同订阅映射同一 provider 文件/标签；需变异的输出为 61 字符，重启后 `loadSubscriptions`/`providerFilePath` 再清洗时超过旧阈值 60 被再次截断并重算哈希 → tag 改变、找不到原 `*.nodes.json` → 订阅节点消失 | 以 52 正文 + `~` + 8 位小写 hex 为规范形；任何替换/截断都追加基于原始输入的哈希；已是规范形则原样返回；截断避开 UTF-16 高代理项 |
| F17-2b | P2（边界） | 同上，连续点归一化 | 初版用一次 `split('..').join('.')`，`"..."` 仍留下 `".."`，下一轮清洗结果再变，破坏幂等 | 编写边界用例时发现；改为循环折叠至不含连续点，与 `isStableTagBody` 判定一致 |
| F17-3 | P1（后台保活） | `entryability/EntryAbility.ets` `renewKeepAlive` / `doRenewKeepAlive` | `needsBackground()` 已包含 Tailscale 本地/远程忙，但续期函数却单独按 `isVpnDesired` 判活；纯 Tailscale 后台传输（VPN 未开启/已关）第一次续期就被当成 VPN 已停，被杀长时任务与续期定时器 | 续期统一以 `needsBackground()` 为准；前台只停定时器；仅当 VPN 与 Tailscale 均不忙时才清理；保留看门狗只跟 VPN desired 的原语义 |
| F17-4a | P1（功能/误导提示） | `pages/Index.ets` `clearAppCache`（及新增 `removeCacheEntry`、`dirSize`） | 对缓存子目录只做非递归 `rmdirSync`，含文件的嵌套缓存（WebView 等）删不掉且异常被吞，仍提示“缓存已清理”，实际容量未降 | 新增有深度上限的递归删除：`lstatSync` 不跟符号链接，文件 unlink、目录先递归子项再 rmdir；失败保留父目录并计数；清理前后实测字节，全成功提示释放量，部分失败提示占用项数；解除占用后可重试清空 |
| F17-4b | P2（一致性/安全加固） | 同上 `dirSize` | 删除用 `lstat` 不跟随链接，但统计仍用 `stat` 跟随，会把目录联接指向的外部容量算入缓存并虚报释放量，也可能因循环链接递归 | `dirSize` 改 `lstatSync`，只统计目录自身拥有的数据；真实 Windows junction 回归验证外部目标原样保留 |
| F17-5 | P1（功能） | `common/OvpnImport.ets` `convertOvpnToSingBoxConfig` | 只认全局 `proto`，忽略合法 `remote host port tcp/udp` 第四列；且 `proto` 写在 remote 之后时按解析瞬间默认 `udp` 固化。仅 `remote host 443 tcp` 的无全局 proto 配置生成 `udp`，TCP 服务器连接必失败；摘要也可能与实际不符 | 逐 remote 记录协议覆盖值；解析完全部指令后每个服务器写回：有逐 remote 值用它，否则用最终全局 proto；摘要取首个服务器实际 network。第一版补丁漏了显式值回写，新增红测抓出后修正 |

**最终验证（本轮实测）**

- 最终留存版本真实 hvigor `assembleHap`：未签名 **BUILD SUCCESSFUL in 21 s 408 ms**；已签名 **BUILD SUCCESSFUL in 25 s 326 ms**，ArkTS `CompileArkTS`、`PackageHap`、`SignHap` 全部完成。
- `verify-release.ps1`：两次均 **PASS（0 项警告）**，签名包 `[OK] 已签名`。
- 离线回归：**24 个套件，EXIT 全 0，FAILED=0**；新增 `audit-round17.cjs`：**45 passed / 0 failed**。
- 最终两次构建原始日志中 WARN 行统计：未签名构建日志 131 行、签名构建日志 130 行（含历史 `getContext`/`FaultLogger`/`AlertDialog` 等废弃 API 与“Function may throw exceptions”提示，以及 hvigor 自身 WARN；不是编译 error）。本轮未调用独立 `arkts_check`（该工具不在当前可调用工具集），以真实 hvigor ArkTS 编译通过为准，不虚报其 warning 数。多次真实构建的耗时/WARN 会随任务是否 up-to-date 而不同，此处只报告最终留存产物对应的构建。

---

### 2. 修复详情（文件 → 函数/位置 → 原因 → 回归）

行号为本轮修改后当前源码行号；Diff 统计见 §4，注意仓库存在前轮未提交改动，只有部分文件的 `git numstat` 完全等于本轮改动。

#### F17-1　非法且唯一的 `memory_limit` 导致整份内核配置仍被拒

- **文件**：`entry/src/main/ets/common/KernelConfig.ets`
- **位置与改动**
  - `normalizedMemoryLimit`（L501）：number 分支由“直接返回 number”改为 `Number.isFinite(n) && n >= 0 ? n : undefined`（L508）；`0` 仍合法保留，负数/NaN/Infinity 剔除。
  - `applyMemoryTuning`（L548）：返回类型由 `void` 改为 `Record<string, Object>`。`debug.memory_limit` 有效或 debug 还有其它键时返回修改后的 `expObj`；当剔除后 `dbg` 为空且 `expObj` 只剩原始 debug 时，重建 `cleaned`（L581）跳过 `debug` 键并返回。ArkTS 无 `delete`，所以重建而非删属性。
  - 两处调用点 L618 `normalizeLocalConfig`、L1009 `buildVpnConfigFromActive` 均改为 `obj['experimental'] = applyMemoryTuning(expObj)` / `baseObj['experimental'] = applyMemoryTuning(expObj)`，确保清理结果写回最终序列化对象。
- **为什么**：旧函数对 `expObj.debug` 的清理只改了局部副本；在“唯一键且值非法”分支什么也没写回，调用点又不接收返回值，非法值原样保留，等于白清理。两条路径分别是本地内核与 VPN 模式的配置生成，均受影响。
- **回归（15 条）**：真实加载 `KernelConfig.ets`，用真实 fs mock 调用 `prepareKernelConfig` 与 `buildVpnConfigFromActive`。
  - 本地/VPN 两路径 × 五种非法值（`"96MiB2"`、`"-1"`、`-1`、`{}`、`true`）唯一键：输出 `experimental` 不再有 own property `debug`，同时仍注入 `clash_api`、64 位 secret、`cache_file`，模板入站保留。
  - 同段还有 `gc_percent:100`：本地/VPN 都只剔除非法 `memory_limit`，`gc_percent` 保留。
  - 合法 `"96MiB"` 规范为 `"96MB"` 并保留兄弟键；数字 `0`/`1048576` 保留；无 debug 不凭空注入；已有 `clash_api.external_ui` 保留并覆盖 controller/secret。
- **边界**：仅验证配置生成与内核接受该结构的预期；未在真机拉起内核进程验证真实解析日志。

#### F17-2　订阅标签截断碰撞与二次清洗漂移

- **文件**：`entry/src/main/ets/common/Subscriptions.ets`
- **位置与改动**
  - L984 `TAG_BODY_LIMIT=52`、L985 `TAG_HASH_SUFFIX_LEN=9`。
  - L988 `tagPrefix(text,maxUnits)`：截取 52 个 UTF-16 code unit，若末位是高代理项则回退一位，避免切坏 emoji。
  - L1001 `isStableTagBody(body)`：非空、≤52、无首尾空白、不含 `..`、不含 `/ \ : * ? " < > |` 与换行/回车/制表；L1020 `isCanonicalTag(tag)`：长度 53–61 左右、倒数第 9 位为 `~`、末尾 8 位为小写十六进制、前半正文稳定。
  - L1043 `sanitizeTag(name)`：先 trim；已是规范形原样返回（稳定旧版已追加哈希的 61 字符输出）；替换危险字符为 `-`；L1055 循环折叠连续点 `..`→`.` 至不再含连续点（`"..."`、`"...."` 等收敛）；空正文回退 `sub`；任何 `out !== raw` 或截断均追加 `'~' + tagHash(raw)`，其中哈希对原始（trim 后）输入计算。普通 ≤52 安全标签输出保持原样。
  - `loadSubscriptions`（L308）与 `providerFilePath`（L969）继续对保存的 tag 再清洗，但现在幂等；首次由原始名生成规范 tag 后，原子保存、重载、重算 provider 路径三段一致。
- **为什么**：旧 `mutated` 判定用 `>60`、实际截断用 `>52`，阈值不一致造成 53–60 碰撞；旧输出长度 61 超过下一次 `>60`，第二次把旧输出的 `~hash` 当作正文再截断重算，tag 漂移，provider 文件名对不上，表现为重启后订阅节点丢失。这是索引/路径同源的双重编码缺陷。
- **回归（7 条）**：真实 `Subscriptions.ets` 的 `sanitizeTag`、`loadSubscriptions`、`saveSubscriptions`、`providerFilePath`。
  - 普通短标签与恰好 52 字符不变；53/54/57/58/59/60 字符输出 52 正文 + 9 后缀 = 61，带 8 位小写 hex，二洗不变；`A×52+"1"` 与 `A×52+"2"` 不再相等。
  - 25 项语料（`/ \ : * ?`、引号/尖括号/竖线、制表换行、首尾空白、空名/纯空白、`..hidden`、`a..b`、`...`、`....`、`a...b`、`......`、超长 80、emoji 重复、emoji 落在 52 边界、全角中文+斜杠、两种仅差尾字的中文危险名、本就形似规范标签的 `foo~abcdef12` 等）：输出非空、≤61、危险字符消除、无 `..`、无孤立代理项、`f(f(x))===f(x)`。
  - 52 边界恰落在 emoji 高代理时回退一位：`a`+30 个 😀，正文 `a`+25 个 😀（51 code units）。
  - 账本持久化 4 类原名（危险字符/80 字符/53 字符/连续点）：真实 `loadSubscriptions` 得规范 tag → 在对应 provider 文件写哨兵 → 真实原子 `saveSubscriptions` → 再 `loadSubscriptions`：tag 不变，`providerFilePath` 仍指向首次文件，哨兵完整。
- **兼容说明**：旧版已持久化且已带 `~8hex` 的规范形输出会被直接保留；旧版曾把 53–60 字符截成纯 52 字符且没哈希的账本无法反推原始全名，这属于既成数据，本修复不伪造来源；但对同一 52 字符安全正文原样保留，不会主动改路径。旧版把原始未标化长名仍存在账本时，新 `loadSubscriptions` 首次规范化为带哈希并保存，随后稳定。

#### F17-3　纯 Tailscale 后台传输被续期逻辑误杀

- **文件**：`entry/src/main/ets/entryability/EntryAbility.ets`
- **位置与改动**
  - `needsBackground`（L477）未改，仍为 `isVpnDesired(filesDir) || tailscaleLocalBusy===true || tailscaleRemoteBusy===true`，是后台保活需求的唯一口径。
  - `doRenewKeepAlive`（L563）入口判断由 `this.foreground || !isVpnDesired(...)` 改为 `this.foreground || !this.needsBackground()`（实际 L567）。
  - `renewKeepAlive`（L627）：先前台 `if (this.foreground) { stopRenewTimer(); return; }`；再 `if (!this.needsBackground()) { stopRenewTimer(); stopKeepAlive(); syncWatchdog(); return; }`；只有在仍有后台需求时写 `setUiBackground(true)`、入队 `doRenewKeepAlive`、`syncWatchdog`。删除了后段重复的单独 `!isVpnDesired → stopKeepAlive` 分支。
- **为什么**：旧 renew 先按 `needsBackground` 放行，又马上按 `!isVpnDesired` 清理，Tailscale-only 自相矛盾；即使绕过第一层，队内 `doRenewKeepAlive` 还会再按 VPN desired 退出。结果纯 Tailscale 本地/远程文件传输没有 VPN desired 时首次 5 分钟续期被杀保活；开启 VPN 时不会触发，所以隐蔽。
- **回归（11 条）**：抽出真实 `needsBackground`、`doRenewKeepAlive`、`renewKeepAlive` 方法，注入三者状态与系统 API 记录器。
  - `needsBackground` 8 种真值组合全部符合 OR。
  - 前台只 `stopRenewTimer`；后台三者全 false 才执行 stop timer/keepalive/watchdog 清理且不入队。
  - 5 种应续期组合：纯本地、纯远程、本地+远程、仅 VPN、VPN+Tailscale → 均不误清理，写 `setUiBackground:true`、入队一次、同步看门狗，执行队列调用 `updateBackgroundRunning(context,['dataTransfer'])`，`keepAliveOn` 保持 true。
  - 系统取消过任务 `keepAliveOn=false`：纯 Tailscale 续期走 `doStartKeepAlive` 重建，不被杀。
  - `doRenewKeepAlive` 对 destroyed / foreground / 无后台需求三个入口都直接返回，不调用系统接口。
  - `updateBackgroundRunning` 抛错：按序回退 `doStopKeepAlive → doStartKeepAlive`，最终仍在保活。
- **边界**：系统 `continuousTaskCancel` 实际回调调度、5 分钟定时精度、真实后台冻结/回收策略未在真机验证；测试验证的是真实方法控制流与系统调用顺序。看门狗仍只看 VPN desired，未扩大其注册范围。

#### F17-4　缓存清理假成功、递归安全与容量口径

- **文件**：`entry/src/main/ets/pages/Index.ets`
- **位置与改动**
  - 新增 `removeCacheEntry(path, depth)`（L3359）：`depth > 32` 拒绝；`fs.lstatSync(path).isDirectory()` 判断（L3365，不跟随链接）；普通文件/链接 `unlinkSync`；目录先 `listFileSync` 对所有子项递归，任一失败则 `allOk=false` 保留父目录返回 false，全部子项删完才 `rmdirSync` 返回 true；所有 fs 异常局部捕获按失败返回，不向清理主流程抛半截。
  - `clearAppCache`（L3401）：清理前 `before=dirSize(cacheDir)`，逐顶层条目调用 `removeCacheEntry(...,0)` 统计失败顶层条目数 `failed`，`computeCacheSize()` 更新界面缓存容量，`after=dirSize(cacheDir)`，`freed=max(before-after,0)`。`failed===0` 提示 `缓存已清理，释放 <formatSize(freed)>`（L3416）；否则提示 `已清理部分缓存，释放 <…>，N 项被占用`（L3419）；外层异常仍提示 `清理失败：<message>`。
  - `dirSize`（L3254）：递归统计处 `fs.statSync` 改 `fs.lstatSync`（L3262），只计目录自有条目，不把符号链接/目录联接目标的外部容量算进缓存，不因循环链接递归；`computeCacheSize`（L3278）仍经 `formatSize` 输出（`formatSize` 在 L10600，0→`0 B`）。
- **为什么**：旧实现对每个顶层子目录只调用一次非递归 rmdir，目录内有内容必然失败，且 catch 静默忽略；随后无条件 toast 成功且 `cacheText` 重新统计仍非零。用户清缓存无效、界面文字与实际不一致。缓存目录由 WebView/内核/系统组件写入，嵌套是常态。另外若简单递归跟随链接，可能删到缓存目录外；因此 lstat 与统计口径一起统一。
- **回归（5 条，全部操作真实临时目录）**
  - 多层嵌套、空目录、中文路径：3098 B 缓存被完全删除，根目录为空、`cacheText==='0 B'`，toast `缓存已清理，释放 3.0 KB`。
  - 注入嵌套 `child.lock` 删除 EBUSY（不存在的 Windows 强制占用用 fs 包装注入）：顶层未占用与嵌套其它文件都删掉，锁定文件及其父目录保留，剩余 20 B，toast `已清理部分缓存，释放 140 B，1 项被占用`；解除故障后再次清理清空，`缓存已清理，释放 20 B`、`cacheText 0 B`。
  - 同次顶层+深层两个 EBUSY：失败统计 2，未占用文件照删、父目录保留、释放 5 B、toast 对应。
  - 深度上限：文件 depth=33 拒绝且保留；depth=32 可删。
  - 真实 Windows 目录联接 junction 指向外部 4000 B 哨兵目录：`lstat.isDirectory()===false`，`dirSize` 只计缓存自有 77 B（<4096），清理只移除链接，外部哨兵 `KEEP×1000` 完整，根目录空、`cacheText 0 B`。
- **边界**：用注入 EBUSY 模拟文件被占用，未在真实 HarmonyOS 上触发系统组件占用；递归深度上限 32 是防御极端深目录/链接树，不是设备常规限制。清理统计的是缓存根目录下直接条目中失败的个数，不表示系统每个占用文件句柄数。

#### F17-5　OpenVPN 逐 `remote` 协议被忽略与声明顺序错误

- **文件**：`entry/src/main/ets/common/OvpnImport.ets`
- **位置与改动**
  - `convertOvpnToSingBoxConfig`（L226）内 L262 新增与 servers 对齐的 `remoteProto: string[]`；`remote` 分支解析第四个 token（L288）`remoteProto.push(tok.length > 3 ? normProto(tok[3]) : '')`；`normProto`（L211）保持原规则：`tcp*→tcp`、`udp*→udp`，其它小写原值。
  - 解析完所有指令、确认有 remote 后，L314–317 对每个服务器：`servers[i]['network'] = remoteProto[i] === '' ? proto : remoteProto[i]`。无逐服务器协议的服务器才回落到**最终**全局 `proto`，所以 `proto` 写在 `remote` 后面也正确，显式第四列优先于全局。
  - L435 摘要 `summary.network = servers[0]['network'] as string`，不再用可能与实际首服务器不同的全局 `proto`。
- **为什么**：OpenVPN 正式语法 `remote host [port] [proto]`，同一个客户端可列多个服务器并分别指定 TCP/UDP。旧实现只读前三 token，且 remote 解析当下取默认 `udp` 固化。当配置仅 `remote vpn.example.com 443 tcp` 且无全局 proto 时，生成的 sing-box endpoint `servers[0].network` 为 `udp`，连接必失败；若全局 `proto` 在 remote 后声明或不一致，生成值和 UI 摘要也会错。许多商业 VPN Gate/自建配置用 TCP 443 穿墙，这是现实路径。
- **回归（7 条）**：真实 `OvpnImport.ets` 转换，读取生成配置端点 `endpoints[0].servers` 与返回 `summary`。
  - 仅 `remote ... 443 tcp` 无全局 proto → 实际/摘要都 `tcp`。
  - 全局 `udp` + remote 第四列 `tcp-client` → `tcp` 覆盖全局。
  - 全局 `tcp` + remote `udp4` → `udp`。
  - `remote` 在 `proto tcp` 之前、无逐远程协议 → 最终为 `tcp`。
  - 多 remote 混写：显式 tcp、缺省、显式 udp6，再 `proto tcp6-client` → 分别 tcp/tcp/udp，摘要取第一台 tcp。
  - 同主机 TCP/UDP 两份配置生成的 server network 与摘要各自不同。
  - IPv6 remote `2001:db8::1 443 tcp` → 地址/端口/tcp 正确，selector 接线仍为 ovpn/default ovpn。
- **过程说明**：第一版补丁只把显式值存入 `remoteProto`、循环只处理空值回落，忘回写非空值；新回归直接报实际仍 `udp`，探针确认后修为每台按三元表达式写回，重跑 45 条全绿。这说明本轮测试是真实判别，而非只走后确认。

---

### 3. 审计覆盖、排除项与方法

- **真实执行而非文本匹配**：`audit-round17.cjs` 通过 `tailscale-test-support.cjs` 的 TypeScript 转译加载真实 `.ets`；KernelConfig/Subscriptions/OvpnImport 是完整模块，Index 与 EntryAbility 抽出待测方法置入最小类（与前轮 `test-tailscale-review.cjs` 同法），不复制业务算法到测试。fs 使用真实临时目录，只有“占用失败”“日志/系统API”按需注入；Windows junction 真实创建。
- **本轮复核未认定为缺陷、未改**：`TailscaleNotifications` 本地目录 `filesDir/<kernel>` 两次取父得 `filesDir`，与 `setUiBackground`/`isUiBackground` 一致；`ui-settings.json` 位于激活内核目录且与通知偏好读取一致；`TailscaleNotifications.tick` 的 `readVpnState(this.directory)` 与写入目录一致；`ClashApi.snapshotLegacy` 无调用不贸改；`TailscaleTerminal.terminalRenderOptions` 自定义字体/字号受 `followTheme` 门控是 UI 语义；`VpnExtAbility` 对异常 JSON 的 catch 与 `delayTick` 防护等价安全；`TailscaleFiles.download` 目标截断/失败清理属边缘设计未列修。
- **前轮改动保留**：工作树在本轮开始前已有 `TailscaleTerminalView.ets`、`TailscaleTools.ets`、`pages/Index.ets` 与 `tools/test-tailscale-review.cjs` 的第 16 轮未提交改动，以及 3 个未跟踪第 16 轮测试。本轮只追加自己的改动，未回退、未覆盖它们。原 `build-profile.json5` 保持 `signingConfigs: []`；`.sign` 等密钥材料未写入文档或源码。

---

### 4. 改动清单与 Diff 统计

**本轮修改的受版本控制文件**（Git diff 统计为工具 `git diff --numstat` 原样输出，包含前轮尚未提交的改动，故不能把整表全部归为本轮）：

| 文件 | Git numstat（+新增 / −删除） | 本轮具体改动 |
| --- | --- | --- |
| `harmony/Demo/entry/src/main/ets/common/KernelConfig.ets` | +21 / −8 | 该文件改动全部属于本轮 F17-1：数值校验、返回类型/重建清理、两调用点赋值（以及内联注释） |
| `harmony/Demo/entry/src/main/ets/common/OvpnImport.ets` | +11 / −1 | 该文件改动全部属于本轮 F17-5：remoteProto、逐服务器解析/最终回写、摘要取实际首项、注释 |
| `harmony/Demo/entry/src/main/ets/common/Subscriptions.ets` | +73 / −7 | 该文件改动全部属于本轮 F17-2：阈值常量、tagPrefix、isStableTagBody、isCanonicalTag、重写 sanitizeTag、循环折叠连续点与说明 |
| `harmony/Demo/entry/src/main/ets/entryability/EntryAbility.ets` | +7 / −5 | 该文件改动全部属于本轮 F17-3：doRenew 条件、renew 分支重排及说明 |
| `harmony/Demo/entry/src/main/ets/pages/Index.ets` | +79 / −15（含前轮既有未提交改动；本轮新增行的独立统计工具未提供） | 本轮为 F17-4：dirSize 的 lstatSync 改口径 1 行；新增 removeCacheEntry（约 L3356–3399）与重写 clearAppCache（L3401–3424）及注释；不把整文件 +79 当作本轮净增 |
| `harmony/Demo/entry/src/main/ets/components/TailscaleTerminalView.ets` | +9 / −4 | 前轮既有改动，本轮未改 |
| `harmony/Demo/entry/src/main/ets/components/TailscaleTools.ets` | +17 / −3 | 前轮既有改动，本轮未改 |
| `tools/test-tailscale-review.cjs` | +3 / −0 | 前轮既有改动，本轮未改 |

**本轮新增未跟踪文件**：`tools/audit-round17.cjs`（33,009 B，测试源代码；Git numstat 不列未跟踪文件，因此不报其新增行数的 Git 统计）。既有未跟踪的第 16 轮 `audit-config-nodes.cjs`、`audit-fuzz-round16.cjs`、`audit-round16-ui.cjs` 原样保留。临时探针 `_probe17.cjs` 只用于定位 F17-5，已删除，不在交付物中。

---

### 5. 构建与验证证据

#### 5.1 真实构建

- **环境**：Windows，本机 DevEco `E:\Program Files\Huawei\DevEco Studio`，SDK 26.0.1，hvigorw `assembleHap --mode module -p product=default --no-daemon`；Node 24.23.0。
- **执行说明（如实）**：当前会话终端令牌对 `E:\1` 只读（写探针/直接 build 缓存写入报 Access denied/EPERM），而编辑工具可写源码。最终用可写临时根 `C:\Users\1\AppData\Local\Temp\r17-build` 建立同层复制（`harmony\Demo`、`tools\verify-release.ps1`、`tools\patch-tls.js`），设置独立 `HVIGOR_USER_HOME=%TEMP%\r17-build\hvigor-user-home`，运行复制的原 `build.ps1` 与原始 `verify-release.ps1`。复制后运行前核对：`entry/src` 335 文件逐一 SHA256 与原工程一致（mismatches=0）；临时还原后的 `build-profile.json5` 与原文件 SHA256 均为 `5AA7CE9E30958B0D9C8E3F329D62F59D2A591C47E17E5D9928C5FE277561F9BC`；原工程配置保持 `signingConfigs: []`。
- **签名方式**：只在临时副本上把既有 `build-profile.signed.bak.json5` 的 signingConfigs 块注入；`try/finally` 还原。输出 `profileRestored=True`，无密钥输出/入库。原 r16 签名包只读复核仍存在且哈希 `11FF8B…CE6C` 未变。

| 构建 | 结果 | 最终留存绝对路径 | 大小 (B) | SHA256（对留存文件复核） |
| --- | --- | --- | --- | --- |
| r17 未签名（干净配置） | BUILD SUCCESSFUL in 21 s 408 ms；verify PASS 0 警告 | `C:\Users\1\AppData\Local\Temp\r17-artifacts\HarmonyOS-sing-box-1.1.2-r17-unsigned.hap` | 153,177,522 | `6F41D5C95C178C47D1DFD616CF802B8AEE60669C6FA264EF3023D54B6C19C9BD` |
| r17 已签名 | BUILD SUCCESSFUL in 25 s 326 ms；`CompileArkTS`→`PackageHap`→`SignHap` 完成；verify PASS 0 警告、已签名 | `C:\Users\1\AppData\Local\Temp\r17-artifacts\HarmonyOS-sing-box-1.1.2-r17-signed.hap` | 154,421,466 | `CFD1858DF23232643FD2FA797094E57C9EE540E8066EA3285D80DEFEA0F62BBD` |

**产物留存的核对过程**：未签名干净构建原始产物 `entry-default-unsigned.hap` 经 verify 得 `6F41D5…C9BD`，随后用 `Copy-Item` 逐字节保留为 `r17-artifacts\...-r17-unsigned.hap` 并重算 SHA256 相同。其后带签名构建原始产物 `entry-default-signed.hap` 经 verify 得 `CFD185…2BBD`，同样保留为 `r17-artifacts\...-r17-signed.hap` 并重算相同。同一源码的多次重新打包并非按位确定：不同阶段生成的未签名 HAP 字节数同为 153,177,522 B 但 SHA256 不同；签名构建也会在同输出目录再生一个未签名文件（最新重生成哈希 `664370E7…19EF8`）。因此**交付只取上述经各自日志校验并独立留存的副本**，不把被后续构建覆盖的中间输出或再生成的未签名文件混入交付；哈希只承诺对应留存的字节，不承诺重新编译必然得到同一 SHA256。

**发布自检逐项（签名包）**：必需条目齐全（module.json / modules.abc / libentry.so / config.json）；双内核包存在，两 .so 共 136.6 MB；无调试残留/备份/source map；`config.json` 与 `vpn-config.json` 已净化；敏感串 0 命中；仅回环允许明文、其余 HTTPS；`[OK] 已签名`；`结果: PASS（0 项警告）`。原生构建后 `patch-tls.js` 对产物检查通过（BuildNativeWithCmake 等任务成功），回归 `test-ohos-tls.cjs` 仍 PASS：兼容 ELF 接受、initial-exec TLS 拒绝且不改写 ELF。

**产物落盘限制**：终端令牌不能写 `E:\1\dist`（`Copy-Item` 明确 Access denied），故**新二进制尚未复制到 `E:\1\dist`，该目录只有历史 r16 等文件**；最终通过文件交付卡片交付 `%TEMP%\r17-artifacts` 的签名 HAP 与未签名 HAP，用户可下载后自行另存/侧载。文档目录由具备写权限的工具写入；不将临时目录冒充持久归档。历史 r16 包未被覆盖。

#### 5.2 离线回归（24 套件，全部 EXIT=0）

最终一次完整运行采用 `E:\1\tools\node-v24.23.0-win-x64\node.exe`，`ARKTS_TYPESCRIPT=E:\1\tools\ohos-sdk\windows\26.0.0\ets\build-tools\ets-loader\node_modules\typescript`。完整原始日志输出 47,121 B 位于临时路径 `%TEMP%\regression-tests-r17.log`；本目录 `证据\regression-r17-summary.log` 归档逐套件结果摘要，`证据\build-r17-verification.log` 归档构建关键段与哈希（完整 hvigor 日志为临时 `%TEMP%\build-r17-unsigned.log` 26,954 B / 445 行、`%TEMP%\build-r17-signed.log` 26,750 B / 444 行，非持久目录）。

| # | 套件 | 退出码 / 摘要 |
| --- | --- | --- |
| 1 | test-harmony-audit.cjs | 0 |
| 2 | test-tailscale-review.cjs | 0 |
| 3 | test-tailscale-boundaries.cjs | 0 |
| 4 | test-tailscale-frontend.cjs | 0 PASS |
| 5 | test-ohos-tls.cjs | 0 PASS |
| 6 | audit-async.cjs | 0 |
| 7 | audit-clashapi.cjs | 0 |
| 8 | audit-config-leak.cjs | 0，泄漏 0/28 |
| 9 | audit-kernelconfig.cjs | 0 |
| 10 | audit-ovpn-import.cjs | 0 |
| 11 | audit-subscriptions.cjs | 0 |
| 12 | audit-subscription-templates.cjs | 0 failed=0 |
| 13 | audit-subscription-nodes.cjs | 0 |
| 14 | audit-subscription-round8.cjs | 0 |
| 15 | audit-subscription-round9.cjs | 0 |
| 16 | audit-subscription-edge.cjs | 0 |
| 17 | audit-round10.cjs | 0 ALL OK |
| 18 | audit-round11.cjs | 0 ALL OK |
| 19 | audit-round12.cjs | 0 ALL OK |
| 20 | audit-round13.cjs | 0 ALL OK |
| 21 | audit-config-nodes.cjs | 0 PASS |
| 22 | audit-fuzz-round16.cjs | 0 PASS，98 断言 |
| 23 | audit-round16-ui.cjs | 0 PASS，14 断言 |
| 24 | audit-round17.cjs（本轮新增） | 0，**ROUND17 passed=45 failed=0** |

总计：**TOTAL_SUITES=24 FAILED=0**。此前先跑既有 23 套也全 0，新套件从初版红测（定位测试桩路径/常量问题与真实 F17-5 漏回写）到终版绿测有实际失败—修正—重跑记录。

---

### 6. 残余风险与验收建议（不夸大）

1. **无真机/模拟器是最大边界**：本轮及历史修复的“代码路径正确”不等于所有功能真机端到端可用。未验证安装签名 Profile 的目标设备 UDID 绑定、VPN 授权、实际 TCP/UDP OpenVPN 握手与数据、TUN 路由/DNS、订阅远端下载/自动更新、Tailscale 实网、WARP、通知、系统后台保活。
2. **后台保活建议真机长测**：纯 Tailscale 本地/远程传输在后台持续超过 5/10/20 分钟、任务被系统取消后重建、VPN+Tailscale 同时启停切换、低流量下 `dataTransfer` 被回收；本轮仅保证控制流与续期 API 调用/回退正确。
3. **缓存清理建议真机验证**：用实际 WebView 缓存、内核日志被打开时清缓存，确认失败项提示、占用解除后可再清、目录联接/Junction 不会出现在正常缓存中但防御有效。
4. **OpenVPN 实网**：建议用一份仅 `remote host 443 tcp` 无全局 proto 的 .ovpn、一份多 remote 混合 TCP/UDP、一份 `proto` 后置的配置在真机导入连接，核对内核日志实际选中协议；未做真实握手。
5. **历史遗留不由本轮关闭**：独立 `arkts_check` 本轮未运行；订阅全量 route/DNS 引用闭合未穷尽；旧账本已不可逆丢失的 53–60 字符标签原名无法恢复；FNV32 短哈希仍非密码学防碰撞但文件名为本地受控范围；其他前 15/16 轮报告列出的残余继续保留。
6. **交付位置**：文档已保存 `E:\1\文档`；签名/未签名 r17 HAP 最终分别留存于 `%TEMP%\r17-artifacts\HarmonyOS-sing-box-1.1.2-r17-signed.hap`、`%TEMP%\r17-artifacts\HarmonyOS-sing-box-1.1.2-r17-unsigned.hap`，并通过本次交付文件卡片提供，未复制进无写权限的 `E:\1\dist`。系统清理 Temp 后留存文件不保证仍在；重新编译可按 §5.1 进行，但新生成文件哈希可能因打包非确定性而不同，需重新自检，不应把旧哈希套到新包上。本报告不声称包已位于原 dist。

---

### 7. 证据文件索引

- 报告：本文件 `sing-box-1.1.2-深度审计-第十七轮.md`
- 构建记录：`构建与验证记录-r17.md`
- 总览：`README-总览.md`（追加第十七轮索引与交付状态）
- 证据：`证据/build-r17-verification.log`（关键构建输出/哈希/自检摘要）、`证据/regression-r17-summary.log`（24 套件逐项结果与新套件 45 项清单）
- 测试源码：`E:\1\github\tools\audit-round17.cjs`
- 改动源码：上述 5 个 `.ets` 文件（其中前轮已修改的 Index 为叠加）

---

<a id="part05"></a>

## 第五部分　sing-box HarmonyOS 客户端 · 深度审计（第十八轮）

- **日期**：2026-12-21
- **起点 / 回归基线**：`E:\1\dist\HarmonyOS-sing-box-1.1.2-r16-signed.hap`（154,413,742 B，SHA256 `11FF8B8138D403A04C35514C7BE91459995CFC5EB51249A76F34029FB839CE6C`，本轮结束后只读复核仍在且哈希未变）
- **源码工程**：`E:\1\github\harmony\Demo`（bundleName `com.singuedene.singbox`，versionName `1.1.2` / versionCode `1000012`；compileSdkVersion `26.0.1`，compatible/targetSdkVersion `26.0.0`）
- **本轮范围**：`pages/Index.ets` 的配置导出/导入、日志读取、连接统计、日志清理、保留名校验；`common/Subscriptions.ets` 的订阅配置文件名规范化与保留名；`common/TailscaleFiles.ets` 的下载文件名安全化；新增第十八轮回归套件。
- **能力边界（先说明）**：本机没有可用的真机/模拟器目标（`hdc list targets` 仅有串口占位，无设备），因此本轮**不能声称所有功能已在真机上端到端正常**。本轮能证明的是：真实源码修复、真实 hvigor **release 构建**（未签名 + 已签名）、严格发布自检、25 套离线真实函数回归全部通过。VPN 授权、真实隧道联网、系统后台保活时序、Tailscale 实网、实际分享面板/文件选择器交互仍需真机验收。

---

### 1. 结论

本轮共定位并修复 **11 个具体缺陷点，归入 7 个缺陷族 F18-1～F18-7**；新增 `tools/audit-round18.cjs`（35,135 B，**21 条断言**）。修复后：

- 新套件：`ROUND18 passed=21 failed=0`；
- 全部回归：**25 套件，`TOTAL_SUITES=25 FAILED=0`**；
- 最终留存 **release** 包：未签名构建 `BUILD SUCCESSFUL in 20 s 644 ms`，已签名构建 `BUILD SUCCESSFUL in 18 s 558 ms`，`module.json` 均为 `debug=false / buildMode=release`；
- 严格发布自检：两包均 **PASS（0 项警告）**；已签名包 `[OK] 已签名`，未签名包配置了 `-AllowUnsigned`；
- **r18 HAP 已实际写入 `E:\1\dist`（并生成本轮 `.sha256`）**，r16 原包未覆盖。

| 编号 | 严重度 | 位置 | 真实问题 | 最终处理 |
| --- | --- | --- | --- | --- |
| F18-1a | P1（功能/误报） | `pages/Index.ets` `shareConfigFile`（L8951） | `fs.writeSync(string)` 返回**字节数**，旧代码却与 `content.length`（UTF-16 码元数）比较；任何含中文/emoji 的配置完整写盘后仍抛出「写入不完整」并提示导出失败；且未处理短写 | 按 `TextEncoder` 编码为 UTF-8 字节，循环写余量，按实际写入字节数与编码后字节数校验 |
| F18-1b | P1（静默数据损坏） | `pages/Index.ets` `exportFile`（L3632）回退分块复制 | 忽略 `fs.writeSync` 返回值：模拟短写 77,777 / 240,025 字节时，旧代码仍按 `offset += read` 把进度推满并提示「已导出」，留下 32% 大小的截断文件；写失败也留下半截目标文件 | 内层循环按实际写入字节推进；任一分块写失败抛错；失败时尝试删除目标 URI 的半截输出并提示导出失败 |
| F18-2 | P1（功能/路径漂移） | `common/Subscriptions.ets` `sanitizeConfigFile`（L230）、保留/重复改名（L371 起） | 超长/被替换文件名先截到 76+`.json`，再追加 9 字符哈希得 90 字符，第二轮加载再次截断重算哈希 → config 文件名漂移、旧配置变孤儿；80 字符重复名重命名为 `sub-`+80=84 字符同样漂移；80 字符边界替换后加哈希达 89；emoji 截断产生孤立代理项；`...` 单次折叠不收敛 | 规范形上限 80：正文 ≤66 + `~` + 8 位 hex + `.json`；循环折叠连续点；代理对安全截断；保留名/重复名改名也走同一规范化，输出稳定 ≤80 且二洗不变 |
| F18-3 | P1（配置/数据覆盖） | `pages/Index.ets` `isReservedConfigName`（L7925）、`common/Subscriptions.ets` `RESERVED_CONFIG_BASES`（L267） | 两份保留名清单都漏掉 `tailscale-terminal`（`ConfigFiles` 有），且 Index 判定大小写敏感；用户可新建/订阅同名 `tailscale-terminal.json`，覆盖终端偏好文件，而该文件又在配置列表排除表中导致配置「消失」；旧账本中该保留名也不会被改名 | 两处补齐 `tailscale-terminal`；Index 改为大小写不敏感；`loadSubscriptions` 对旧账本保留名统一改名并写回；新回归遍历共享清单全部 26 个保留名，验证三处一致且不触碰终端偏好 |
| F18-4a | P1（功能/稳定性） | `pages/Index.ets` `readUriText`（L8992） | 导入/打开 .ovpn 时只调用一次 `fs.readSync`，短读即截断或尾部补 `\u0000`；且未设上限先 `new ArrayBuffer(stat.size)`，选中超大文件可直接 OOM | 读取前按 `stat.size` 限制（默认 16 MB，配置导入传 8 MB）；按 1 MB 分块循环读满，只解码实际读到的字节 |
| F18-4b | P2（校验/一致性） | `pages/Index.ets` `importConfig`（L8187） | 8 MB 上限用 `content.length`（UTF-16 码元）而非 UTF-8 字节，3M 中文字符（约 9 MB）能绕过；只校验 outbounds/endpoints 数组，不跑结构校验，`inbounds:"x"` 也会被设为激活配置，直到启动才失败 | 先按 8 MB 上限读取并用 `TextEncoder` 真实字节数复核；导入前调用与编辑器相同的 `validateKernelConfig`，结构不合法时提示并拒绝写入/切换 |
| F18-4c | P1（功能） | `pages/Index.ets` `readKernelLog`（L10920） | 尾部 512 KB 只单次 `readSync`；短读时只解出前段，而 `loadLog` 按 `stat.size` 记水位，文件不再增长时缺失的日志尾部**永远不会补读** | 按 64 KB 分块循环读满尾部窗口，只解码实际读取字节 |
| F18-5 | P2（健壮性/统计失真） | `pages/Index.ets` `applyConnJson`（L10435）、`buildConnList`（L9394） | `traffic.json` 的 `connections` 混入 `null`/标量、`metadata:null` 或 `chains` 为非数组时，旧代码直接取字段抛异常：`applyConnJson` 中途退出导致入站/出站计数不更新；`chains:"bad"` 被按字符迭代成幽灵出站；`buildConnList` 抛出后保留旧列表或空列表 | 严格限定顶层为对象；逐条跳过非对象连接；只接受数组内字符串链；`metadata` 非对象按空对象；无效/非对象根时重置为「隧道 → —」占位行 |
| F18-6 | P2（误导提示/可观测性） | `pages/Index.ets` `cleanLogs`（L3430） | 先 `statSync` 累加「释放量」，再尝试截断/删除；文件被占用或权限失败仍提示「已清理日志 X B」，实际容量未降、无失败告知 | 只有截断/删除成功才计入释放字节；失败单独计数；全部成功提示「已清理日志 X」，否则提示「已清理部分日志，释放 X，N 个文件未能清理」 |
| F18-7 | P2（文件名碰撞） | `common/TailscaleFiles.ets` `safeName`（L62） | 字符替换后若「正文+哈希」超过 200 字节，旧代码退回**不带哈希**的替换名；接近 200 字节时与字面同名的合法文件碰撞（同一 cache 路径互相覆盖） | 截断/替换统一走「按 UTF-8 预算截正文 + 追加原串短哈希 + 保留扩展名」，任何分支不丢哈希；结果 ≤200 字节且二次 `safeName` 稳定 |

---

### 2. 修复详情（现象 / 根因 / 修复 / 回归）

行号为本轮修改后源码行号。

#### F18-1 配置导出/分享的字节口径与短写

- **文件与位置**：`pages/Index.ets` `shareConfigFile`（L8951）、`exportFile`（L3632）。
- **现象与根因**
  1. `@ohos.file.fs.d.ts` 明确 `writeSync(fd, buffer: ArrayBuffer | string)` 返回「Length of the data written, in bytes」。默认配置与导入配置常含中文标签或 emoji（如 `📦 sing-box`），UTF-8 字节数大于 JS `length`。旧代码写完后比较 `writtenChars !== content.length`，必然在中文/emoji 配置上误判失败：目标文件其实完整，但界面提示「导出失败：写入不完整」。
  2. 回退分块导出（`copyFileSync` 失败时）调用一次 `fs.writeSync(df.fd, buf.slice(0, read))` 后完全忽略返回值，直接 `offset += read`。回归用 240,025 B 源文件、单次最多写 77,777 B 的模拟，旧代码提示「已导出」但目标只有 77,777 B；这是静默数据损坏。
  3. 旧失败路径不清理目标 URI：分块写失败时磁盘留下半截文件。
- **修复**
  - `shareConfigFile` 先 `new util.TextEncoder().encodeInto(content)` 得 `Uint8Array`，以 `expectedBytes` 为总字节数，循环 `fs.writeSync(out.fd, remaining)` 直到写满；写入返回 ≤0 判失败；最后按实际写入字节数与 `expectedBytes` 比较。保留 `content.length === 0` 的空内容分支。
  - `exportFile` 内层改为 `while (chunkWritten < read)`，每轮写入 `buf.slice(chunkWritten, read)` 并按返回的 `n` 推进，`n <= 0` 抛错；目标 URI 在用户选定后标记 `targetTouched`，外层 catch 中尝试 `unlinkSync(targetUri)` 清理半截输出，再提示「导出失败」。
- **回归（3 条）**
  - 含中文/emoji 的 `中文配置.json` 经真实临时目录 + `shareConfigFile` 导出：目标内容逐字节一致，toast 为「已导出到所选位置」。
  - 强制走回退分块、模拟每次 77,777 B 短写：240,025 B 文件完整导出且逐字节一致，toast 成功。
  - 分块写第二次返回 0：目标部分文件被移除，toast「导出失败」。
- **边界**：在 Windows 上用真实临时文件与包装 fs 模拟短写；真机系统保存面板 URI 的删除/覆盖行为未在设备验证。

#### F18-2 订阅配置文件名规范化不幂等、超长与代理对

- **文件与位置**：`common/Subscriptions.ets` `CONFIG_FILE_MAX`/`configFilePrefix`/`sanitizeConfigFile`（L201–262）、`loadSubscriptions` 保留名与重复名改名（L371 起）。
- **现象与根因**
  1. 旧 `sanitizeConfigFile` 对 `c×100 + ".json"` 得到 `76×c + ".json"`（81），又追加 `~8hex` 变 90 字符；若保存回账本，下次加载把 90 字符再截到 76+`.json` 并重新哈希，生成另一个 90 字符文件名。配置文件名每次「保存账本→重启」都变，旧配置成为孤儿。
  2. 两条订阅共用 80 字符合法 config 时，后一条改名 `'sub-' + cfg` 得 84 字符；`renamedCfg` 触发写回后，下次加载再次截断重算哈希，同样漂移。
  3. 80 字符文件名仅替换一个危险字符，旧逻辑 `substring(0,75)` 后加 `~hash` 得 89 字符。
  4. 65 个 ASCII + 10 个 emoji 的例子中，`substring(0,76)` 切出孤立高代理项 `\ud83d`。
  5. 连续点 `...` 一次 `split('..').join('.')` 后仍剩 `..`，与「不含 `..`」目标不一致。
- **修复**
  - 常量：`CONFIG_FILE_MAX=80`、`CONFIG_FILE_EXT='.json'`、`CONFIG_HASH_SUFFIX_LEN=9`、`CONFIG_BODY_LIMIT=66`。
  - 新增 `configFilePrefix(text,maxUnits)`：末位为 UTF-16 高代理项时回退一位。
  - `sanitizeConfigFile`：trim → 去最后一个路径分隔符前内容 → **循环**折叠 `..` 至稳定 → 替换危险字符 → 补 `.json` → 保留 `sub.json` 兜底 → 发生替换/超长时仅保留 66 单元正文并追加 `~tagHash(original)` + `.json`，总长恒 ≤80。规范输出再次进入时长度不超限、字符安全、`out === original`，原样返回。
  - `loadSubscriptions` 的保留名/重复名备选名改为 `sanitizeConfigFile('sub-' + cfg)` / `sanitizeConfigFile('sub-' + seq + '-' + cfg)`，并在 `usedConfigs` 冲突或等于原名时递增，避免 80 字符边界再次超限。
- **回归（3 条）**
  - 7 类脏/长名语料（100 字符、重复斜杠、长名带 `?`、`...`、emoji ×40、78 字符带冒号、空白点组合）：首次加载 config ≤80、无危险字符、无 `..`、无孤立代理项；`saveSubscriptions → loadSubscriptions` 两轮不变。
  - 80 字符重复 config 两条：改名后均 ≤80、互不相同、`sub-` 前缀，保存重载后稳定。
  - 65 ASCII + 10 emoji 边界：输出无孤立代理项、≤80、保存重载稳定。
- **兼容说明**：短且安全的正常文件名保持原样；旧账本中已存在且长度 ≤80 的常规 config 不受影响。旧账本被旧版写到 84/90 字符的历史文件名首次加载会规范为 ≤80 并保持该结果，后续不再漂移。

#### F18-3 保留名清单漂移与大小写敏感

- **文件与位置**：`pages/Index.ets` `isReservedConfigName`（L7925）、`common/Subscriptions.ets` `RESERVED_CONFIG_BASES`（L267）。
- **现象与根因**：`ConfigFiles.RESERVED_CONFIG_BASES` 含 `tailscale-terminal`，但 Index 与 Subscriptions 手抄清单都漏掉它。Index 的 `isReservedConfigName` 还不做 `toLowerCase()`。`tailscale-terminal.json` 存终端主题/字号/字体/记住的 SSH 选项，且被 `ConfigFiles.INTERNAL_JSON` 排除出配置列表；新建或订阅使用该名字会覆盖用户终端偏好，随后该配置又不出现在列表里。旧账本里已有的 `TAILSCALE-TERMINAL.json` 也不会被 `loadSubscriptions` 改名。
- **修复**
  - 两处清单补 `tailscale-terminal`，与 `ConfigFiles` 的 26 个基名一致。
  - Index 判定先 `name.toLowerCase()`，再去 `.json` 后比较；带不带 `.json`、大小写混合都拦截。
  - `loadSubscriptions` 已调用 `isReservedConfigBase`（内部已小写归一），补清单后旧账本条目自动重命名为 `sub-...json` 并写回，不触碰原终端偏好文件。
- **回归（3 条）**
  - `ConfigFiles` 清单含 `tailscale-terminal` 等关键项，大小写 `.json` 均识别。
  - 提取真实 `isReservedConfigName`/`isValidConfigName`：遍历共享清单全部 26 个基名 × 小写/大写/`.json` 五种形态，Index 均拒绝；正常名 `config.json`、`我的配置.json`、`Profile 1.json`、`a~b.json` 通过；`.hidden.json`、`../escape.json`、`a/b.json` 拒绝。
  - 订阅账本逐个写入 26 个保留名（大写 `.json`），`loadSubscriptions` 全部改名成 `sub-*.json`、长度 ≤80、重载稳定；全程 `tailscale-terminal.json` 哨兵内容不变（每个基名独立临时目录）。

#### F18-4 导入/日志读取短读、超大文件与校验缺口

- **文件与位置**：`pages/Index.ets` `readUriText`（L8992）、`importConfig`（L8187）、`readKernelLog`（L10920）。
- **现象与根因**
  1. `readUriText` 单次 `readSync(file.fd, buf)`，短读即只解码前段并在后段留下 0；`new ArrayBuffer(stat.size)` 无上限，选中几十/几百 MB 文件先 OOM。
  2. `importConfig` 用 `content.length > 8 MB` 判断大小，中文/emoji 的 UTF-8 字节被低估；只查顶层对象和 `outbounds/endpoints` 数组，不调用 `validateKernelConfig`，坏结构（如 `inbounds:"x"`）仍被写入并切为激活配置。
  3. `readKernelLog` 单次读尾部 512 KB，短读后 `loadLog` 仍把 `lastLogSize` 置为 `stat.size`；文件不再增长时永远提前返回，缺失尾部不再补读。
- **修复**
  - `readUriText(uri, maxBytes = 16 MB)`：先 `statSync` 限制大小，抛「文件过大（上限 N MB）」；按 1 MB 分块顺序 `readSync` 直到读满或 EOF，按实际 `offset` 解码；`finally` 关闭 fd。
  - `importConfig`：传入 `maxBytes=8 MB` 读取；再用 `TextEncoder` 计算真实字节数复核；调用 `validateKernelConfig(content)`，失败 toast「导入失败：<原因>」并返回，不写盘、不切换 `activeConfig`。
  - `readKernelLog`：按 64 KB 分块带 `offset:start+read, length` 读满 `len`；仅解码实际读到的 `read` 字节，后续去首行逻辑不变。
- **回归（5 条）**
  - `readUriText` 每次最多返回 5 字节且切在 UTF-8 多字节字符中间：循环拼接后还原完整中文/emoji JSON，fd 只关一次。
  - 20 MB+1 文件：默认 16 MB 上限在读取前抛「文件过大」，`readSync` 0 次、fd 关闭；传 8 MB 上限抛含「8 MB」。
  - 含中文的 kernel.log 每次最多读 7 字节：`readKernelLog` 返回完整多行文本。
  - `importConfig` 读取 `{"inbounds":"x","outbounds":[]}`：真实 `validateKernelConfig` 返回结构错误，toast「导入失败：inbounds 必须是数组」，`activeConfig` 保持原值、写入次数 0。
  - 3,145,728 个中文字符（UTF-8 约 9.4 MB、UTF-16 约 3.1M）：按 8 MB 字节上限拒绝，fd 关闭。
- **边界**：未在真机系统文件选择器上选真实大文件；在 Node 中模拟短读/URI 文件描述符。默认 16 MB 上限覆盖 .ovpn/文本配置，实际导入 JSON 仍限制 8 MB。

#### F18-5 `traffic.json` 异常结构导致连接统计失真

- **文件与位置**：`pages/Index.ets` `applyConnJson`（L10435）、`buildConnList`（L9394）。
- **现象与根因**：`traffic.json` 来自扩展对 `/connections` 响应的落盘，可能因内核错误页/半初始化出现 `connections:[null]`、标量、`metadata:null`、`chains:"bad"` 等。旧 `applyConnJson` 在 `conns[i].chains` 处抛 TypeError 被外层 catch 吞掉，`inboundCount/outboundCount` 保留旧值或 0；`chains` 为字符串时有 `length`，按字符当作多个出站；旧 `buildConnList` 直接 `item.metadata ?? {}` 与 `item.chains ?? []`，遇 `null` 元素抛错，`raw !== ''` 的 catch 不重置状态，面板保留空/旧列表。
- **修复**
  - `applyConnJson`：先解析并校验顶层为对象；`memory/pssKb/rssKb/goroutines` 用有限数字校验；`connections` 只接受数组，逐项跳过非对象；`chains` 必须为数组，只取首个字符串作为首跳出站名；有效对象数计入入站数。
  - `buildConnList`：解析顶层为对象后才继续；`textOf/numOf` 清洗字段；`metadata` 非对象则用空对象；`chains` 只收集字符串元素；数值有限性校验；任何解析异常或非对象根都将 `connList` 重置为单条「隧道 → —」占位并更新时间。
- **回归（3 条）**
  - 混合 `null / 7 / "bad" / [] / {chains:"not-an-array"} / {chains:["A","B",null,9]} / {chains:["C"], metadata:"bad"}`：`applyConnJson` 不抛错，`inboundCount=3`，首跳唯一出站 `A/C` 计 2（字符串 `"not-an-array"` 不再拆成字符），累计流量 1234/5678 正确。
  - `buildConnList` 返回占位隧道行 + 3 条有效连接，第 2 条链 `A → B`，`metadata:null` 安全显示 `:`，字符串 metadata 的 `sourceIP` 回退空串。
  - `{`、`null`、`[]`、`42`、`"text"` 五种坏输入均重置为 1 条隧道占位行并刷新 `connUpdatedAt`。
- **边界**：测试验证解析/展示数据清洗；真实连接面板 UI 在真机上的滚动/详情交互未验证。

#### F18-6 `cleanLogs` 失败仍虚报释放量

- **文件与位置**：`pages/Index.ets` `cleanLogs`（L3430）。
- **现象与根因**：旧循环先 `freed += fs.statSync(p).size`，再尝试 `openSync(TRUNC)` 或 `unlinkSync`；若文件被占用/权限不足，异常被吞掉，`freed` 仍计入，最后无条件 toast「已清理日志 X」。用户看到容量未降、提示却称已清理。
- **修复**：对存在的文件先记录 `before`；只有截断或删除真正成功后才把 `before` 计入 `freed`，失败则 `failed++`。全部成功 toast「已清理日志 X」；有失败 toast「已清理部分日志，释放 X，N 个文件未能清理」。
- **回归（2 条，真实临时文件）**
  - `kernel.log` 100 B 截断成功、`proxies.json` 50 B 删除成功、`kernel.prev.log` 30 B 的 TRUNC 被注入 EBUSY：日志保留 30 B，toast 精确为「已清理部分日志，释放 150 B，1 个文件未能清理」。
  - 无占用时 100+50+30 B：`kernel.log`/`kernel.prev.log` 变 0 字节、`proxies.json` 删除，toast「已清理日志 180 B」。

#### F18-7 `TailscaleFiles.safeName` 近 200 字节替换名碰撞

- **文件与位置**：`common/TailscaleFiles.ets` `safeName`（L62）。
- **现象与根因**：旧逻辑对「发生字符替换但原字节数 ≤200」的名字，先拼 `body + '~' + shortHash + ext`，若拼后 >200 字节就放弃哈希退回 `n`。例如 `'a'.repeat(198) + '/x'`（200 字节）替换为 `'a'.repeat(198) + '_x'`，与字面合法名 `'a'.repeat(198) + '_x'` 结果完全相同；Taildrop 下载目录内同名会互相覆盖。带 `.txt` 扩展名的 200 字节替换名同样碰撞。
- **修复**：合并「超长截断」与「字符替换」两条分支：只要 `utf8Bytes(n) > 200 || replaced`，提取可用扩展名（点号>0、字符数 ≤16、字节 ≤16），生成 `~` + 6 位 36 进制短哈希，按 `200 - extBytes - suffixBytes` 的 UTF-8 预算逐字符（代理对成对）截正文，再拼 `kept + suffix + ext`。`'' / '.' / '..'` 的空/越界名仍直接返回 `taildrop-<ts>`。
- **回归（2 条）**
  - `'a'×198 + '/x'` 与字面 `'a'×198 + '_x'`：输出不等、≤200 字节、无分隔符；字面安全名保持原样。
  - `'b'×194 + '/x.txt'` 与字面 `'b'×194 + '_x.txt'`：输出不等、保留 `.txt`、≤200 字节，再 `safeName` 不变。

---

### 3. 审计方法、红灯→绿灯与排除项

- **真实执行**：`audit-round18.cjs` 用 `tailscale-test-support.cjs` 的 TypeScript 转译执行真实 `.ets` 模块/方法；`Subscriptions`、`ConfigFiles`、`TailscaleFiles` 加载完整模块；`Index` 通过括号扫描抽出真实方法置于最小类，不复制业务算法。文件测试使用真实临时目录；仅 `fs` 短读、占用失败、picker 返回等做最小注入。
- **红灯记录（如实）**：测试编写中先修正了回归自身的测试桩缺口（`shareConfigFile` 桩缺 `ctxDir`、`applyConnJson` 桩缺 `pushHistory`、`readKernelLog` 桩缺 `OpenMode`、`importConfig` 桩缺 `TextDecoder`，以及一处 `outboundCount` 期望应按首跳计 2 而非 3）。这些不是产品修复。测试桩修正后、改产品源码前，首轮 20 条用例为 **19 失败 / 1 通过（对照组：全部成功时的 cleanLogs 提示）**，失败均对应上述真实缺陷；修复后 21 条全绿。
- **未认定为缺陷、未改**
  - `ClashApi.snapshotLegacy` 旧解析仍存在对 `all` 元素/`history.delay` 的不严格处理；该方法当前无调用，不在本轮贸然扩大改动面，保留为后续候选。
  - `Index.isReservedConfigName` 与 `Subscriptions.RESERVED_CONFIG_BASES` 仍是三处独立清单（`ConfigFiles` 共享份 + 两份本地副本）；本轮用「遍历共享 26 项」回归防漂移，但未强行合并定义，避免改动多个旧测试的加载桩。
  - `TailscaleTools`、`TailscaleNotifications`、`EntryAbility`、`VpnExtAbility` 本轮只读复核，未发现足以列入本轮修复的新增确证缺陷；前轮修改未回退。
- **前轮改动保留**：工作树在本轮开始前已有第 16/17 轮未提交改动；本轮只叠加自己的修改，未回退、未覆盖它们。`build-profile.json5` 保持 `signingConfigs: []`，签名材料未写入文档或源码。

---

### 4. 改动清单与 Diff 口径

**本轮修改的受版本控制文件**（`git diff --numstat` 为当前工作树对 HEAD 的总量，包含本轮之前尚未提交的 r16/r17 改动）：

| 文件 | Git numstat（总） | 本轮（r18）具体改动 |
| --- | ---: | --- |
| `harmony/Demo/entry/src/main/ets/common/Subscriptions.ets` | +118 / −24（含 r17 +73 / −7） | 全部 r18 增量：`sanitizeConfigFile`/`configFilePrefix`/常量重写（≤80、幂等、循环折叠、代理对安全）；保留名清单补 `tailscale-terminal`；保留/重复改名调用规范化 |
| `harmony/Demo/entry/src/main/ets/common/TailscaleFiles.ets` | +6 / −13 | 全部 r18：`safeName` 统一按 UTF-8 预算截断并追加哈希，消除近 200 字节替换名碰撞 |
| `harmony/Demo/entry/src/main/ets/pages/Index.ets` | +380 / −169（含 r16/r17 未提交改动，**不把整表归为本轮**） | 本轮：`shareConfigFile`、`exportFile` 回退写、`readUriText`、`importConfig`、`readKernelLog`、`applyConnJson`、`buildConnList`、`cleanLogs`、`isReservedConfigName` 及注释 |
| `harmony/Demo/entry/src/main/ets/common/KernelConfig.ets` | +21 / −8 | 前轮 r17 既有，本轮未改 |
| `harmony/Demo/entry/src/main/ets/common/OvpnImport.ets` | +11 / −1 | 前轮 r17 既有，本轮未改 |
| `harmony/Demo/entry/src/main/ets/entryability/EntryAbility.ets` | +7 / −5 | 前轮 r17 既有，本轮未改 |
| `harmony/Demo/entry/src/main/ets/components/TailscaleTerminalView.ets` | +9 / −4 | 前轮既有，本轮未改 |
| `harmony/Demo/entry/src/main/ets/components/TailscaleTools.ets` | +17 / −3 | 前轮既有，本轮未改 |
| `tools/test-tailscale-review.cjs` | +3 / −0 | 前轮既有，本轮未改 |

**本轮新增未跟踪文件**：`tools/audit-round18.cjs`（35,135 B，21 条断言；git numstat 不列未跟踪文件）。此前未跟踪的 r16/r17 测试原样保留。无临时探针文件遗留在仓库。

---

### 5. 构建与验证证据

#### 5.1 真实 release 构建与留存产物

- **环境**：Windows；DevEco Studio `E:\Program Files\Huawei\DevEco Studio`（SDK 26.0.1.130、jbr、Node 24.23.0、hvigorw、BiSheng/CMake/Ninja）；源码复制到 `%TEMP%\r18-build\harmony\Demo`，排除旧 build/.cxx/.hvigor/.idea；复制后 `entry/src` 335 个文件逐一 SHA256：**335 vs 335，mismatches=0**。
- **真实构建命令**：`hvigorw --mode module -p product=default -p buildMode=release --no-daemon assembleHap`。
- **构建过程如实说明**：第一次按默认（未显式 `buildMode`）构建时，隔离副本在 `BuildNativeWithNinja` 遇到一次瞬时 `ld.lld.exe` 执行失败；直接执行同一 `ld.lld.exe --version` 正常，重试后默认构建成功。随后严格自检发现默认产物是 debug（`debug=true, buildMode=debug` 且含 `sourceMaps.map`），**该 debug 产物未作为交付物**（仅存在于临时目录）。之后显式传 `-p buildMode=release` 完成干净的未签名 release 构建，再在隔离副本临时注入签名配置完成已签名 release 构建。下表为唯一 r18 交付 HAP。

| 构建 | 结果 | 最终路径 | 大小 (B) | SHA256 |
| --- | --- | --- | ---: | --- |
| r18 未签名 release | `BUILD SUCCESSFUL in 20 s 644 ms`；33 tasks（25 executed / 8 up-to-date）；CompileArkTS 12.526 s、PackageHap 1.214 s；verify **PASS 0 警告** | `E:\1\dist\HarmonyOS-sing-box-1.1.2-r18-unsigned.hap` | 151,459,077 | `76BDC69524A60B86673901102959FBCB1E1A1D2F092807B6ADD713F1CAF4CA57` |
| r18 已签名 release | `BUILD SUCCESSFUL in 18 s 558 ms`；33 tasks（25 executed / 8 up-to-date）；CompileArkTS 6.097 s、PackageHap 1.286 s、SignHap 3.772 s；verify **PASS 0 警告、`[OK] 已签名`** | `E:\1\dist\HarmonyOS-sing-box-1.1.2-r18-signed.hap` | 152,678,430 | `B5886875F31D471BCA669EE73A209FF6E57BD1A9F35AC127DB412AB17B10795E` |

- **产物落盘与复核**：构建后复制到 `E:\1\dist`，对 `E:\1\dist` 中最终文件再次运行原 `verify-release.ps1`，两包均退出码 0、`PASS（0 项警告）`；同时写入同格式 `.sha256` 伴随文件。`module.json` 复核：`bundleName=com.singuedene.singbox`、`versionName=1.1.2`、`versionCode=1000012`、`debug=false`、`buildMode=release`。
- **发布自检逐项（两包）**：必需条目齐全（module.json / modules.abc / libentry.so / config.json）；双内核两 `.so` 共 136.5 MB；无 execprobe/libexecbin/libgoprobe/*.bak/sourceMaps.map；release 构建 `debug=false`；`config.json` 与 `vpn-config.json` 净化；敏感串规则 0 命中；仅回环允许明文、其余强制 HTTPS；未签名版 `[OK] 未签名（允许）`，签名版 `[OK] 已签名`。
- **签名与还原**：仅在隔离副本 `build-profile.json5` 临时注入既有本地 `build-profile.signed.bak.json5` 的 `signingConfigs` 数组，`try/finally` 还原，输出 `PROFILE_RESTORED=True`；隔离副本与原工程 clean profile SHA256 均为 `5AA7CE9E30958B0D9C8E3F329D62F59D2A591C47E17E5D9928C5FE277561F9BC`（`signingConfigs: []`）；未输出或写入签名材料。
- **历史未被覆盖**：`E:\1\dist\HarmonyOS-sing-box-1.1.2-r16-signed.hap` 仍为 154,413,742 B / `11FF8B8138D403A04C35514C7BE91459995CFC5EB51249A76F34029FB839CE6C`；`fixed-signed` 仍为 154,406,957 B / `62486115EF49FBC74BD0B0EE9FFF1FAD6AECDE65FA74CFF7A56A9121757ECFC9`。
- **日志量**：release 未签名原始日志 62,414 B / 581 行，含 `WARN` 行 138；已签名原始日志 59,532 B / 564 行，含 `WARN` 行 130；两份日志中 `hvigor ERROR` / `BUILD FAILED` 行 0。原始 Tee 日志各包含 1 行 PowerShell `NativeCommandError` 包装标记（来自 hvigor 向 stderr 写的 WARN，进程退出码 0），不是 hvigor 编译错误。WARN 主要是历史 ArkTS `getContext` 废弃、`Function may throw exceptions` 提示及工具链 `--gcc-toolchain` 未使用参数警告，未计入独立 `arkts_check` 统计（本轮未运行独立工具）。
- **可重复性边界**：同一源码重新打包不保证按位一致；以上哈希只对应 `E:\1\dist` 当前留存字节，重新编译后需重新自检。

#### 5.2 离线回归（25 套件，全部 EXIT=0）

最终一轮完整运行使用 `E:\1\tools\node-v24.23.0-win-x64\node.exe` 与 `ARKTS_TYPESCRIPT=E:\1\tools\ohos-sdk\windows\26.0.0\ets\build-tools\ets-loader\node_modules\typescript`。逐套件摘要持久化在 `证据\regression-r18-summary.log`（3,740 B），新套件完整输出在 `证据\round18-regression-full.log`。

| # | 套件 | 退出码 / 摘要 |
| ---: | --- | --- |
| 1 | test-harmony-audit.cjs | 0 |
| 2 | test-tailscale-review.cjs | 0 |
| 3 | test-tailscale-boundaries.cjs | 0 |
| 4 | test-tailscale-frontend.cjs | 0 PASS |
| 5 | test-ohos-tls.cjs | 0 PASS |
| 6 | audit-async.cjs | 0（静态巡检，total 92） |
| 7 | audit-clashapi.cjs | 0 OK |
| 8 | audit-config-leak.cjs | 0，泄漏 0/28 |
| 9 | audit-kernelconfig.cjs | 0 OK |
| 10 | audit-ovpn-import.cjs | 0 OK |
| 11 | audit-subscriptions.cjs | 0 OK |
| 12 | audit-subscription-templates.cjs | 0，failed=0 |
| 13 | audit-subscription-nodes.cjs | 0 OK |
| 14 | audit-subscription-round8.cjs | 0 OK |
| 15 | audit-subscription-round9.cjs | 0 OK |
| 16 | audit-subscription-edge.cjs | 0 OK |
| 17 | audit-round10.cjs | 0 ALL OK |
| 18 | audit-round11.cjs | 0 ALL OK |
| 19 | audit-round12.cjs | 0 ALL OK |
| 20 | audit-round13.cjs | 0 ALL OK |
| 21 | audit-config-nodes.cjs | 0 PASS |
| 22 | audit-fuzz-round16.cjs | 0 PASS，98 assertions |
| 23 | audit-round16-ui.cjs | 0 PASS，14 assertions |
| 24 | audit-round17.cjs | 0，ROUND17 passed=45 failed=0 |
| 25 | **audit-round18.cjs（本轮新增）** | 0，**ROUND18 passed=21 failed=0** |

总计：**TOTAL_SUITES=25 FAILED=0**。新套件 21 条分布：F18-1 3 条、F18-2 3 条、F18-3 3 条、F18-4 5 条、F18-5 3 条、F18-6 2 条、F18-7 2 条。

---

### 6. 残余风险与验收建议（不夸大）

1. **无真机/模拟器是最大边界**：本轮证明的是源码修复、release 编译打包、严格发布自检、离线真实函数回归；**不等于所有功能已真机端到端验收**。未做 `hdc install`/`aa start`、真实 VPN 授权与联网、TUN 路由/DNS、真实订阅下载/自动更新、Tailscale 实网、WARP、OpenVPN 握手、通知、自愈/后台长时、系统分享/文件选择器交互。
2. **配置导出/导入真机复核**：建议真机导出含中文/emoji 的配置到「文件管理」，确认 toast 成功且文件可被重新导入；再选一个 >8 MB 的 JSON 与损坏 `inbounds` 的 JSON，确认分别提示大小/结构错误且不切换当前配置。
3. **订阅旧账本**：建议准备一份含超长 config 名（>80 字符）或 `tailscale-terminal.json` 的旧 `subscriptions.json`，打开订阅页/更新后重启，确认改名稳定、原终端偏好未被覆盖；旧账本中原本已丢失的旧文件名无法反推，仍需用户重新更新订阅。
4. **连接统计/日志清理**：`traffic.json` 的坏结构防御只在离线模拟验证；真机可临时写入畸形 `traffic.json` 观察面板不崩、不残留旧统计；清日志被占用时确认提示「部分清理/失败数」。
5. **Taildrop 文件名**：建议真机从对端发送接近 200 字节且含 `/`/`\` 等替换字符的文件名，确认落盘为一个带短哈希、≤200 字节且不覆盖同名合法文件的名称。
6. **签名安装**：r18 签名包使用本机既有 DevEco 调试签名配置；零售机安装仍受调试 Profile 的 UDID 绑定限制，正式分发需走华为 AppGallery 的发布证书/Profile。未在真机验证该签名。

---

### 7. 证据文件索引

- 主报告：本文件 `E:\1\文档\sing-box-1.1.2-深度审计-第十八轮.md`
- 构建记录：`E:\1\文档\构建与验证记录-r18.md`
- 总览：`E:\1\文档\README-总览.md`（已追加 r18 索引与交付状态；修改前原文件已备份至 `C:\Users\1\.qwenworkcn\workspace\2026-12-21\mxttuqd8e6xnbaky\backup-r18\README-总览.md`）
- 证据摘要：`E:\1\文档\证据\build-r18-verification.log`
- release 原始构建日志：`E:\1\文档\证据\build-r18-release-unsigned.raw.log`、`build-r18-release-signed.raw.log`
- 发布自检原始输出：`E:\1\文档\证据\verify-r18-unsigned.log`、`verify-r18-signed.log`
- 回归摘要与完整输出：`E:\1\文档\证据\regression-r18-summary.log`、`round18-regression-full.log`
- 测试源码：`E:\1\github\tools\audit-round18.cjs`
- 最终安装包：`E:\1\dist\HarmonyOS-sing-box-1.1.2-r18-signed.hap`、`E:\1\dist\HarmonyOS-sing-box-1.1.2-r18-unsigned.hap` 及各自 `.sha256`

---

<a id="part06"></a>

## 第六部分　sing-box HarmonyOS 客户端 · 深度审计与修复（第十九轮 / r19）

- **日期**：2026-12-21（Asia/Shanghai）
- **被审计产物**：`E:\1\dist\HarmonyOS-sing-box-1.1.2-r18-signed.hap`（152,678,430 B，SHA256 `B5886875F31D471BCA669EE73A209FF6E57BD1A9F35AC127DB412AB17B10795E`）
- **改动源码**：`E:\1\github\harmony\Demo`（`com.singuedene.singbox`，1.1.2 / versionCode 1000012，compileSdk 26.0.1 / compatible 26.0.0）与测试工具 `E:\1\github\tools`
- **本轮执行方式**：主会话没有 shell/harmony 工具，但通过持有 `harmony` 设备工具的子代理完成了真机连接、真实构建、安装与验收。直接结论：
  - ✅ 源码修复（17 组）+ 修改文件 `arkts_check` 0 error；
  - ✅ **真实 hvigor release 构建成功**，且包含 C++ 改动（`napi_init.cpp / network_info.cpp / CMakeLists.txt`）：未签名 34s、已签名 21s；
  - ✅ **签名 release HAP 已安装到 CAS-AL50 并成功拉起**（见 §5.1）；未签名 HAP 被设备拒绝（`9568320 no signature file`，预期行为）；
  - ⚠️ Node 回归套件（25 套）与全功能真机验收：见 §5.2 / §6，按实际完成情况记录；
  - ✅ **交付物已归档**：工程版本升为 `1.1.3 / 1000013` 后再次未签名 release 构建（18s），`E:\1\dist\HarmonyOS-sing-box-1.1.3-unsigned.hap`（151,474,401 B）已就位（经 `hdc file send`→`recv` 往返字节一致归档，详见《构建与验证记录-r19.md》）；其 `.sha256` 伴随文件待宿主 PowerShell 生成。

---

### 1. 结论速览

本轮围绕 r18 包对应的源码继续深挖，共修复 **17 组问题**（编号 F19-1…F19-17，其中 F19-17 为 Tailscale 模块 9 个子项 a–i）。其中影响真实用户体验最大的五条：

| 级别 | 问题 | 用户可见后果 |
| --- | --- | --- |
| P1 | **回前台后整个界面停止刷新**（F19-1） | 从桌面切回 sing-box 后，流量/连接/日志/标题栏全部"卡死"，只有杀进程重开才恢复 |
| P1 | **长时任务被用户取消后又被自动重建**（F19-2） | 通知栏点取消，15 秒后又弹回来；续期路径还会再次重建 |
| P1 | **大量持久化写入忽略短写**（F19-3） | 订阅账本/配置/vpn-state/终端偏好一旦短写就会落盘半截 JSON，读侧当损坏丢弃 |
| P1 | **Mihomo/Clash 订阅在 App 内无法导入**——base64 解码读整块内存池（F19-4） |  `ss://` / base64 节点列表可能带上前/后垃圾字节导致 method/password 污染、首节点丢失 |
| P1 | **原生网络绑定回退到 VPN 句柄**（F19-5） | 找不到物理网卡时把出站 socket 绑回 tun，形成自环/超时，日志却报 "default#…" 成功 |

以及一批中低级别修复：WARP 的 QUIC 包大小、IPv6 校验、XML/任意 `<tag>` 网页响应绕过订阅校验、本机代理 Clash API 取订阅用量缺鉴权头导致恒 401、流量采样间隔 >5s 被钳成 500ms 造成虚假尖峰、HTTP 200 却非 JSON 被当成功、自动更新额度被并发挡掉后白耗、日志导出 TOCTOU、测速被自愈中断却伪装成"已完成"、分享临时文件误删仍在发送的文件等。

---

### 2. 修复明细（现象 → 根因 → 修复）

行号为本轮修改后的源码行号；部分文件在 r18 之后行号已变化，以"方法名/符号名"定位最可靠。

#### F19-1 【P1】回前台后所有轮询停止：`uiBg` 缓存只"隔拍刷新"，而刷新它的定时器本身被该缓存挡住

- **位置**：`pages/Index.ets` `resumeUiPolls()`、`tick()`
- **根因链**：
  1. 定时器回调条件 `if (this.renderGate.active && !this.uiBg && !this.disposed) this.tick();` —— `uiBg === true` 时连 `tick()` 都不进；
  2. `uiBg` 只在 `tick()` 里每逢 `tickCount % 2 === 0` 才从 `ui-bg` 标记文件刷新；
  3. `EntryAbility.onForeground()` 会删除 `ui-bg`，但 `Index` 没有任何 `onForeground` 钩子，`resumeUiPolls()` 也不重置 `uiBg`；
  4. 一旦后台期间某次 `tick()` 读到 `true`，回到前台后缓存仍是 `true`，定时器永远不再调用 `tick()` → 连刷新 `uiBg` 的代码都跑不到。页面 `onPageShow` 调用的 `resumeUiPolls()` 因 `timerId >= 0` 直接返回，不重启。
- **修复**：
  - 定时器回调去掉 `!this.uiBg` 前置门禁，只保留 `renderGate.active && !disposed`；
  - `tick()` 每次进入都重新读 `isUiBackground(filesRoot())`，不再隔拍刷新。
  - 后台降频逻辑仍保留在 `tick()` 内部（`if (this.uiBg) { 只做 syncVpnState + 低频日志; return; }`），所以耗电口径不变，只是能自行恢复。
- **回归建议**：真机启动服务 → 切到桌面 30 秒 → 切回，观察仪表内存/连接数/日志更新时间是否恢复跳动。

#### F19-2 【P1】后台长时任务：无视取消原因、旧任务事件误伤新任务、停止失败后状态错乱、申请得过晚

- **位置**：`entryability/EntryAbility.ets` `registerCancelListener()`、`startKeepAlive()`、`doStartKeepAlive()`、`doRenewKeepAlive()`、`doStopKeepAlive()`、`renewKeepAlive()`、`maybeRetryKeepAlive()`、`onForeground()/onBackground()`、`pollDesiredAfterBackground()`（新增）
- **根因**：
  1. `backgroundTaskManager.on('continuousTaskCancel', () => …)` 不接参数。SDK d.ts `ContinuousTaskCancelInfo { reason; id }` 明确区分 `USER_CANCEL(1)`、`USER_CANCEL_REMOVE_NOTIFICATION(3)`、`SYSTEM_CANCEL_DATA_TRANSFER_LOW_SPEED(4)` 等；代码把用户取消也当系统取消 → 15s 后重试、每次成功又 `cancelRetries = 0`、5 分钟续期定时器 `!keepAliveOn` 分支再 `doStartKeepAlive()` → 通知"取消不掉"。
  2. 迟到的旧任务取消事件（`info.id` 与当前 `continuousTaskId` 不符）会把新任务 `keepAliveOn` 清成 false → 之后 start 被系统以"已有任务"拒绝，状态永久失配。
  3. `doStopKeepAlive()` 在 `stopBackgroundRunning` reject 时也把 `keepAliveOn=false`，但系统任务其实还在 → 之后既不会再 stop，也 start 不上。
  4. 续期/停止用无 ID 的 `stopBackgroundRunning(context)`，会停掉本 ability 全部任务；本包 SDK 26 有 `stopBackgroundRunning(context, continuousTaskId)`（API 21+）与 `getAllContinuousTasks(context)`（API 20+）。
  5. onBackground 时 `desired` 尚未落盘（刚点启动就切后台）只安排一次 3 秒后复查；扩展拉起慢于 3 秒则整个后台周期没有长时任务/续期/看门狗。
  6. `doStartKeepAlive` 在 `await getWantAgent()` 之后没有复查 `!needsBackground()` 与用户取消。
- **修复**：
  - 取消回调接收 `ContinuousTaskCancelInfo`，`reason` 为用户取消（`USER_CANCEL` / `USER_CANCEL_REMOVE_NOTIFICATION`）时置 `userCancelledKeepAlive = true` 并立即停续期定时器与重试定时器；只有非用户取消才 `maybeRetryKeepAlive()`；
  - `userCancelledKeepAlive` 在 `onForeground` / 新的 `onBackground` 周期复位；`startKeepAlive`、`doStartKeepAlive`、`doRenewKeepAlive`、`renewKeepAlive`、`maybeRetryKeepAlive` 全部尊重该标志；
  - 入队清标志时比较 `continuousTaskId` 与事件 `id`，旧任务事件忽略；记录 `lastCancelAt`，取消事件后 3 秒内不信任 `getAllContinuousTasks` 列表（避免把正在拆除的旧任务当存活）；
  - `doStartKeepAlive` 申请前先用 `getAllContinuousTasks` 对账：若系统里已有本 ability 的任务则采纳其 ID 置 `keepAliveOn=true`，不再重复申请；
  - `doStopKeepAlive` 优先按 `continuousTaskId` 精确停止；失败时**保留** `keepAliveOn=true`（日志说明），让前台/续期可再尝试；
  - `onBackground` 的 3 秒单次复查改为有界轮询 `pollDesiredAfterBackground()`（1s × 最多 15 次），命中/超限/回前台/销毁即停；`onForeground` 复位计数。
- **边界**：上述行为依据 SDK 26 d.ts 与代码路径静态推导；未在真机验证 `getAllContinuousTasks` 的实际返回时机与 `USER_CANCEL` 事件到达顺序。
- **备注**：`KEEPALIVE_RENEW_MS=5min`、`updateBackgroundRunning` 原地续期是否重置低流量取消计时，SDK 文档未承诺，维持原设计未改。

#### F19-3 【P1】全局写入短写保护：`fs.writeSync` 可能只写一部分却返回字节数，20 余处调用忽略返回值

- **根因**：r18 只修了 `shareConfigFile` 与 `exportFile` 回退分支。其余持久化路径直接 `fs.writeSync(fd, text)` 或 `fs.writeSync(fd, content.buffer)`，不比较写入量；`TRUNC` 后短写或 `writeSync(string)` 按 UTF-8 字节数返回都与调用方假设不符。一旦发生：账本/配置/预算/心跳/终端偏好在 rename 之后就是半截 JSON；规则集写残会被内核当坏文件。
- **修复**：在 `common/AsyncControl.ets` 新增三个导出（供各模块共用，实现只有一处）：
  - `writeAllText(fd, text): number` —— `util.TextEncoder().encodeInto(text)` 编码后**拷贝到独立 ArrayBuffer**（按 `raw.byteOffset/byteLength` 取视图，防共享缓冲越界），循环 `fs.writeSync(fd, bytes.slice(written))` 直到写满；返回负数抛错；连续 3 次返回 0 抛「写入未完成 x/y 字节」。
  - `writeAllBytesView(fd, view: Uint8Array)` —— 只拷贝视图有效段再交给 `writeAllBytes`。
  - `writeAllBytes(fd, content: ArrayBuffer)` —— 同上循环写满。
- **接入点**（全部改为上述函数）：
  - `common/VpnState.ets` `writeTextAtomic`（心跳/期望状态/所有原子写）
  - `common/Resilience.ets` `writeAtomic`（重连预算）、`appendResilienceLog`（自愈日志）
  - `common/KernelConfig.ets` `writeBytes`、`writeBytesAtomic`（规则集）、`writeText`（配置/密钥）、`trimRuntimeLog` 截断写回
  - `common/Subscriptions.ets` `writeText`、`writeTextAtomic`（账本、provider 原文、派生配置）
  - `common/TailscaleTerminal.ets` `saveTerminalPreferences`
  - `entryability/EntryAbility.ets` `recoveryAllowed` 的 tmp 写、`logCrash`
  - `vpnextension/VpnExtAbility.ets` `log()`（vpn-test.log 追加）
  - `shareextension/TaildropShareAbility.ets` 分享文本落盘：改用 `@ohos.buffer.from(content,'utf-8')` 得到字节，按 `byteOffset/length` 拷出，循环写满，失败删半截临时文件并给出告警
  - `pages/Index.ets` `restoreRuleSets`（字节视图）、`doFactoryReset` 默认配置、`saveDash`、`saveLog`
- **仍保留自有循环的**：`shareConfigFile`、`exportFile` 回退分支、`TailscaleFiles.download`（后者本轮补了 `n <= 0` 判定）。

#### F19-4 【P1】订阅 base64 解码读整块内存池：`new Uint8Array(buffer.from(x,'base64').buffer)` 忽略 `byteOffset/byteLength`

- **位置**：`common/Subscriptions.ets` `parseNodeLinks` 的 base64 列表分支、`decodeBase64`（`ss://` 旧格式 / 非 SIP002 userinfo）。
- **根因**：`@ohos.buffer.from` 返回 `@ohos.buffer.Buffer`（`buffer/byteOffset/length`），大块分配来自共享池，`.buffer` 是整池。直接包 `Uint8Array` 会把池前缀垃圾和相邻对象残片一并解码：base64 节点列表首行可能出现 `GARBAGE…vless://…` 导致 `startsWith` 失败丢首节点；`ss://base64(method:pass)@host` 的 method/password 被污染。测试桩此前把 `buffer` 裁成精确大小，掩盖了问题（`audit-fuzz-round16.cjs` 桩本轮改成"带前后垃圾的 slab"以覆盖）。
- **修复**：新增 `decodeUtf8Bytes(text)`：`const b: buffer.Buffer = buffer.from(text,'base64'); new Uint8Array(b.buffer, b.byteOffset, b.length)` 再 `TextDecoder` 解码；两处统一调用。
- **同类检查**：全仓 `buffer.from` 只剩 `TaildropShareAbility.ets`（已按 `byteOffset/length` 拷出）与本处。

#### F19-5 【P1/P2】原生网络层：回退绑定 VPN 句柄、快照 Default 标记来源错误、能力查询失败被当归类为以太网、官方内核缺少 `-Bsymbolic`

- **位置**：`entry/src/main/cpp/napi_init.cpp` `ohos_capture_physical_net`、`network_info.cpp` `ohos_network_snapshot`、`CMakeLists.txt`
- **根因/修复**：
  1. `ohos_capture_physical_net` 枚举不到 `rmnet/wlan/eth/en` 物理口时回退 `OH_NetConn_GetDefaultNet` 并直接缓存。VPN 开启时默认网就是 `vpn-tun`，出站 socket 被 `OH_NetConn_BindSocket` 绑回 tun → 自环/静默超时，日志却写 `physical net update: default#…`。现在回退候选必须 `OH_NetConn_GetConnectionProperties` 成功、接口名非空且不含 `vpn/tun/tailscale`、`GetNetCapabilities` 的承载类型不含 `NETCONN_BEARER_VPN`；否则不覆盖旧句柄并返回 -1，`outName` 输出 `rejected#<id>:<iface>` 供日志定位，失败时输出 `error#<rc>`。
  2. `network_info.cpp` 把物理缓存句柄 `ohos_default_net_id()` 当作 `"Default"` 标记；多网络并存时 Go `platformInterfaceMonitor` 会把非系统默认网当默认接口回调给 sing-box。改为快照里始终用 `OH_NetConn_GetDefaultNet()` 的 `netId` 作 `Default`，并把它加入枚举列表。
  3. `OH_NetConn_GetNetCapabilities` 失败/为空时旧实现仍输出 `Bearer:-1`，Go 侧 `default:` 分支归类为以太网且 `Expensive=false`。现在该接口直接跳过并计入 `missingBearer`；全空时返回的错误 JSON 带 `bearers=N` 诊断计数（并去掉原先仅 `defaultId>=0` 才报错的限制）。
  4. `kernel_official` 链接缺少 `-Wl,-Bsymbolic`（`entry` 有）。两个 `.so` 导出同名 N-API/Tailscale/bind 符号且各自有静态 `g_defaultNet`，官方内核内部调用可能被先加载的 `libentry.so` 抢占。按链接顺序（`-Bsymbolic` 位于 whole-archive 之前）与 `entry` 对齐。
- **未改动项**：`napi_init.cpp` `TakeString(nullptr)` → 空串→`"ok"`；Go `SBStart` 在 `stateStopping` 等状态返回 `""` 的语义问题属于 Go 桥接层（`tools/ohosbridge/bridge.go`），修改需重编 `libsbbridge.a`，本轮无 Go/NDK 环境未改，列入待办。`tailscale_ipc.cpp` 的 256KiB 边界（256*1024 通过校验再追加 `\n` 成 262145 被 Go `bufio.Scanner` 上限截断）也属同类；现有 UI 分块远小于该值，未动。

#### F19-6 【中】Mihomo/Clash 订阅与 `type=httpupgrade/http` 节点解析

- **位置**：`common/Subscriptions.ets` `parseVlessLink` / `parseTrojanLink` 尾部 transport 逻辑，新增共享 `buildLinkTransport(params)`；`firstNonEmptyParam`；`normalizeInterval`
- **修复**：
  - VLESS/Trojan 的 `type`（或 `network=` 旧写法）新增映射：`httpupgrade` → `{"type":"httpupgrade","host":…,"path":…}`；`http`/`h2` → `{"type":"http","host":["…"],"path":…}`；`tcp/raw/空` 且 `headerType=http`（含 `header-type` 写法）→ `type:http` 伪装；`tcp` 无伪装不写 transport。**其它未知传输（`kcp`、`xhttp`、`quic` 等）返回 null 跳过该节点**，不再静默产出"无 transport 的裸 TCP 节点"（必然连不通还会写进静态配置）。
  - `tls.server_name`：`sni=` 空串时不再用 `??` 短路回退：VLESS 取 `sni→host`，Trojan 取 `sni→peer→host` 的第一个非空值。
  - `normalizeInterval`：纯数字位数极大（如 310 个 9）`parseInt` 得 `Infinity`，旧逻辑命中 `!isFinite` 返回 `1h`，与"超大钳到一年"相反；现在只有 `NaN` 回退 `24h`，`Infinity` 钳到 `8760h`。
  - `downloadSubscription`：空白内容（`'  \n '`）按空拒绝；任何以 `<` 开头的响应都判为网页/XML/标签片段并拒绝，不再只认 `<!doctype/<html/…` 五个前缀。
- **未改（重要）**：
  - **官方内核（official）静态渲染 `buildStaticSubscriptionConfig` 的已知缺陷未修**：默认模板下新建的 `🟢 自动-测速` 组未被任何 selector 引用，所有 selector 只保留 `DIRECT/📦…`，节点实际不可达。曾尝试"selector 追加 autoTag"，但现有回归 `tools/audit-subscriptions.cjs`『static(正常回归…)』明确断言 `mainMembers: ['DIRECT']`，`audit-subscription-templates.cjs` 也断言 `📦 sing-box` 仅 `['DIRECT']`；无执行环境无法同步更新并验证这些既有断言，故保留原行为并在源码加注，列为**下一轮首要待办**（需同时更新这两处回归期望）。
  - `buildSubscriptionConfig` 在"模板已有纯节点组且存在 PROXY 组"时兜底创建可能与模板 `PROXY` 重名（duplicate tag）；修法（mainTag 复用 autoTag）会改变 `audit-subscriptions.cjs`『dynamic(含样例节点与自动测速组)』期望的 `ruleOutbounds:['PROXY']`，同样留待下轮连同回归一起改。
  - 仅解析 `vless/trojan/ss` 链接；`vmess://`、`hysteria2://`、`tuic://`、`anytls://` 不识别（官方内核/新增订阅闸门会因此拒绝纯此类订阅；reF1nd 走内核 provider 不受影响）。新增协议解析属功能增量，需配套回归，本轮不做。`ss://` 的 `plugin=` 仍忽略，未改。

#### F19-7 【中】ClashApi.snapshotLegacy 重复解析器在坏响应上抛错/造假节点

- **位置**：`common/ClashApi.ets`
- **修复**：`snapshotLegacy()` 直接 `return this.snapshot()`（`parseProxies` 已对 `type:null`、`all:[null]`、`proxies:"ab"`、NaN/负延迟等严格清洗），删除约 60 行重复逻辑。全仓无调用方，属导出兼容面。

#### F19-8 【中】WARP MASQUE：关闭 PMTUD 后 `initial_packet_size=1200` 未给 QUIC DATAGRAM 封装留开销；IPv6 校验接受 `1.2.3.4::…`

- **位置**：`common/Warp.ets` `buildWarpMasqueConfig`、`isValidIpv6`
- **证据**：捆绑内核 `protocol/warpmasque/endpoint.go`：`datagramOverhead = 46`（短头+连接 ID+包号+AEAD+DATAGRAM 帧头），`newQUICConfig` 在 `DisablePathMTUDiscovery` 且未手写 initial 时取 `MTU + datagramOverhead`；手写 `initial_packet_size: 1200` 覆盖了该补偿，满 MTU=1200 的隧道内数据报 >1200 被拒发（IPv6 无 ICMP PTB，直接丢）。
- **修复**：`initial_packet_size` 改为 `mtu + 46`（输出 1246）。
- **IPv6**：`::` 左侧出现 `.`（内嵌 IPv4 只能在最右端）直接返回 false。

#### F19-9 【中】本机代理解析订阅用量请求不带鉴权头 → 恒 401 → 用量永远空白

- **位置**：`common/Subscriptions.ets` `fetchSubscriptionUsage(base, tag, header?)` 新增可选 `header` 参数（默认空对象，保持旧调用兼容）；`pages/Index.ets` `loadSubUsage` 传入 `this.clashHeaders()`。
- **依据**：`prepareKernelConfig → normalizeLocalConfig` 给本机内核注入 `clash_api.secret = ensureClashSecret()`；同文件其它接口（`loadStats`、`openConns`、`setMode`）都带 `Authorization: Bearer`。只有此函数不带头。VPN 模式读 `providers.json` 不受影响。

#### F19-10 【中】流量速率：采样间隔 >5s 被钳成 500ms 分母；陈旧 fallback 基线；HTTP 200 非 JSON 当成功；退避按发起时刻计

- **位置**：`pages/Index.ets` `applyConnJson`、`loadStats`、`backoff`
- **修复**：
  - `applyConnJson` 改为**返回 boolean**：仅当 raw 为合法 JSON 对象并完成提交时 true；销毁/解析失败/非对象 false。
  - `loadStats`：`ok = this.applyConnJson(resp.result.toString())`；只有 true 才清零失败计数并以 `Date.now() + 500` 排下一拍，否则 `applyConnFile()` 回退 + `backoff()`。
  - `backoff()` 去掉 `now` 入参，一律以调用时刻 `Date.now()` 为基准，避免请求耗时 1.5s 时退避窗口已过期。
  - 代理速率：间隔 `pDt` 仅在 `0 < pDt <= 5000` 时按真实间隔计算；`pDt > 5000`（后台回前台/息屏/主线程阻塞）只重置基线并把 `proxyUp/proxyDown` 归零，不再用 500ms 当分母放大整段增量。
  - fallback 速率（`!ifaceStatsReady`）：建立基线条件扩展为 `lastSampleMs<=0 || 计数回退 || fallbackDt<=0 || fallbackDt>5000`，同样清零速率、写 0 历史点；正常间隔仍按真实 `fallbackDt` 计算。

#### F19-11 【中】订阅自动更新额度被并发挡掉白耗、并发更新无提示、打开订阅页先阻塞

- **位置**：`pages/Index.ets` `autoUpdateDueSubs`、`updateSubscription`、`openSubscriptions`、`ensureProviderFiles`（本轮未改 `removeSubscription` 的 `subAutoTried` 清理，自动 key 已含 url，同名新 URL 重建的订阅不受旧记录影响）
- **修复**：
  - `updateSubscription(item, mode, auto=false): Promise<string>` 返回 `'done' | 'busy' | 'failed' | 'stale'`。防重入 `'busy'` 时非自动调用 toast「正在更新，请稍后再试」；自动调用不 toast。
  - `autoUpdateDueSubs` 的 `autoKey` 改为与 `subUpdating` 相同的 `name|url|config`；先记额度，返回值 `'busy'` 或 `'stale'`（下载期间被删/换目录）时从 `subAutoTried` 撤销；自动调用传 `auto=true` 不弹「正在更新」。
  - `openSubscriptions`：先 `loadSubscriptions → rebuildSubscriptionConfigs → openSubPage('subscriptions') → loadSubUsage()`，最后才 `await ensureProviderFiles()`，界面立即显示不再等串行下载。
  - `ensureProviderFiles`：新增 `ensuringProviders` 重入守卫 + `finally` 复位；遍历 `this.subs.slice(0)` 快照；每次 `await downloadSubscription` 后校验该订阅仍在账本且 `url` 一致、provider 路径未变、页面未销毁才写盘/标记，避免把已删订阅的 provider "复活"；错误分支同样检查 disposed 后再 toast/写日志。
- **口径变化**：`updateSubscription` 其他调用点（UI 的「更新」「立即更新」、`refreshConfigByName`）忽略返回值即可，无签名兼容问题。

#### F19-12 【中】日志导出 TOCTOU

- **位置**：`pages/Index.ets` `saveLog`
- **修复**：在 `await dp.save()` **之前**对 `this.allLogLines` 做 `slice(0)` 快照并 `join('\n')`；写出与 toast 行数都只用快照。await 期间 tick 追加/裁剪行或停止服务 `clearLog()` 不再影响本次导出内容。

#### F19-13 【中】流量详情面板不随 tick 刷新

- **位置**：`pages/Index.ets` `refreshConnsFromFile`
- **修复**：`buildConnList(raw)` 之后若 `this.showTraffic` 则调用 `this.buildTrafficRows()`，每 2 秒同步聚合/排序。
- **未改**：`buildConnList` 仍只取前 200 条连接；按目标聚合仍基于这 200 条，连接数 >200 时聚合少算的问题保留（需把原始连接列表与展示截断解耦，改动面较大，列待办）。

#### F19-14 【中】测速被自愈/停止中断或过期，却写成 `done:true` 被界面当完整完成

- **位置**：`vpnextension/VpnExtAbility.ets` `delayTick`；`pages/Index.ets` `testViaExtension`、`testOneNode`、`testNodes`、新增字段 `delayBatchInterrupted`
- **修复**：
  - 扩展：`cancelled` 分支写 `{"id":…,"done":false,"cancelled":true,"results":[…已测部分]}`；`expired` 分支写 `done:false,expired:true`；同一 id 已完成/已取消/已过期的判定都视为终态，重建后不再重放。
  - 界面：`testViaExtension` 读到 `cancelled/expired` 即置 `delayBatchInterrupted=true` 并结束等待；`testNodes` 在 VPN 模式下若被中断 toast「测速被中断：已测 x/y 个，其余请重试」；`testOneNode` 在 0 成功且被中断时给对应提示；否则保持原「测速完成/失败」文案。

#### F19-15 【中】Taildrop 分享接收：无条件清空旧临时文件会删掉仍在发送的文件；部分超限/失败掩盖有效记录

- **位置**：`shareextension/TaildropShareAbility.ets`；`pages/TaildropShare.ets`
- **修复**：
  - `cleanStaleSharedFiles` 只回收文件名 `shared-<毫秒时间戳>-<序号>.txt` 中时间戳距今 ≥1 小时的文件；活动会话刚生成的文件保留。
  - 记录上限 100；文本落盘使用与限流一致的 UTF-8 字节并循环写满；失败删除半截文件，置 `warning` 而非 `error`。
  - `uris` 非空时读取异常降级为 `warning`（「部分内容读取失败」），只在一条可用记录都没有时置 `error`。
  - 新增 LocalStorage 键 `taildropShareWarning`，页面在标题下以警告色显示告警，同时照常渲染接收方选择与其余有效项。
- **实测边界**：`@kit.ShareKit` 在离线 `arkts_check` 的 SDK 索引中报 `Cannot find module`（r18 文档已记录：真实 hvigor 构建通过，属离线 linter 索引限制）；本轮无 hvigor，**未能复核真实构建**。

#### F19-16 【低】杂项

- `vpnextension/VpnExtAbility.ets` `statsTick/proxiesTick/providersTick`：把 `lastTrafficText/lastProxiesText/lastProvidersText` 的更新移到 `writeTextAtomic` 成功之后；旧顺序写失败时缓存已被更新，内容不变便永不重试，`traffic.json`/`proxies.json`/`providers.json` 停在旧值。
- `pages/Index.ets` `deleteLogs`：仅当 `kernel.log` 存在时才截断（旧代码 `CREATE|TRUNC` 会把不存在的文件"删"成空文件）；截断失败时 toast 区分「界面缓存已清空，但日志文件未能截断（原因）」。
- `pages/Index.ets` `loadSubUsage`：`used===0` 时显示 `已用 0 B`（`formatBytes(0)` 返回占位符 `—` 是既有回归锁定的行为，不改函数本身）。
- `common/TailscaleFiles.ets` `send`：`fs.writeSync` 返回 `<=0` 即判失败（原来只判 `===0`）。
- 测试桩更新（见 §4）。

#### F19-17 【P1/P2】Tailscale 模块（终端视图、通知、SSH/ping 任务、文件发送）

| 编号 | 位置 | 根因/影响 | 修复 |
| --- | --- | --- | --- |
| F19-17a | `components/TailscaleTerminalView.ets` `poll()` | 隐藏（`active=false`，会话未销毁）期间 `runJavaScript(feed)` 已把输出写进本实例 xterm，但随后因 `!active/epoch` 提前返回，`outputOffset` 不推进；切回后以同一 Offset 再拉再喂 → 终端重复输出 | 喂入与偏移提交只以 `alive` 为准（隐藏不等于销毁）；`polling` 标志保证恢复后新一轮读取的是已推进的偏移 |
| F19-17b | `common/TailscaleNotifications.ets` `job()` | SSH OSC 9 通知在前台可见时先 `changed()` 记账再被条件抑制；随后切后台 `changed()` 永远 false → 该通知永不提醒 | 只有「确实要发布」时才记账（条件与 `changed()` 合取且 background/未查看在前） |
| F19-17c | `common/TailscaleNotifications.ets` `tick()` | `status` 已成功写入 Busy/Badge 后，若通知发布失败（权限撤回/WantAgent 拒绝）统一 catch 把 Busy 复位 false、角标清空 → 入口可能提前结束长时任务，角标恒空 | 记录 `statusLoaded`，仅在其为 false 时复位 Busy/Badge |
| F19-17d | `common/TailscaleTerminal.ets` `sanitizeTerminalPreferences` | 清洗允许字号 8–48，但渲染校验只认 8–32：偏好中若为 33–48，加载被接受、设置页显示，之后每次保存/应用主题都抛「字号范围为 8–32」 | 清洗上限改为 32，与 `terminalRenderOptions` 一致 |
| F19-17e | `components/TailscaleTools.ets` `connectSSH()` | `await ssh-start` 之后用实时 `this.peerID/selectedTag` 写「记住选项」，切了对端会把 A 的配置记到 B 名下；保存偏好抛错会跳过后续 UI 更新，服务端会话已建却停在选项页 | 调用前冻结 peer/tag/revision/用户名/终端类型；返回时若已销毁或换代立即 `job-cancel`+`job-dismiss` 收掉孤儿会话；先进入终端视图再保存偏好，保存失败仅提示；新增 `sshStarting` 防双击；`remembered.id` 用冻结的 `local|tag|peerID` |
| F19-17f | `components/TailscaleTools.ets` `startPing()/stopPing()` | 无在途保护，连点会创建两个 ping 任务、后返回者覆盖 `pingJobID`，另一个永远取消不掉；停止用实时 `selectedTag`，期间切端点会被服务端拒绝 | `pingStarting` 在途标记；返回时若对端/端点/revision 已变或已销毁，对刚建的任务发 cancel+dismiss；记录 `pingTag` 供 `stopPing` 使用；`serviceChanged` 清 `pingTag` |
| F19-17g | `components/TailscaleTools.ets` `cancelGroup()/sendFiles()` + `common/TailscaleFiles.ets` `send()` | UI 的 jobs 快照 1.5s 才刷新；一批多文件时「停止此批发送」只取消快照里已出现的任务，正在上传的后续文件 commit 后仍被送达 | `TailscaleFiles.send` 新增可选 `onCreated(jobID)` 回调；Tools 用 `activeSendJobs: Map<group, jobID>` 登记在途 job，`cancelGroup` 对快照外但仍活动的 jobID 补发 cancel+dismiss；`onCreated` 里若组已在 `cancelledGroups` 也立即取消；批次结束 `finally` 清理登记；循环中取消/换代后 `break` |
| F19-17h | `components/TailscaleTools.ets` `jobAction()/closeSession()` | `job-cancel`/`job-dismiss` 失败被吞掉，仍切换 `activeSessionID`，原 SSH 会话还活着而界面已切走；可重复点击 | `jobAction` 返回 boolean；`closeSession` 任一步失败即中止不改选择；新增 `closingSessions` 防重入 |
| F19-17i | `common/TailscaleFiles.ets` `download()`/`send()` 的 `finally` | `closeSync` 在磁盘满/介质错误时再抛，直接冲出 `finally`：跳过半截文件 `unlink` 与 `file-close`（服务端 download job 泄漏到上限 8），并覆盖原始写错误；`send` 同理可能覆盖上传错误 | 两处均把 `closeSync` 包 try/catch：`download` 无论 close 是否失败都执行 unlink 与 `file-close`，close 错误只在成功路径上抛；`send` 用 `failed` 标志，只有发送成功而 close 失败时才抛 close 错误 |

Tailscale 模块改动后 `arkts_check`：`TailscaleTools.ets / TailscaleNotifications.ets / TailscaleTerminalView.ets / TailscaleTerminal.ets / TailscaleFiles.ets` **0 error**。
测试桩兼容性：`test-tailscale-boundaries.cjs` 的 notifierFixture 注入 `changed:()=>true`，合取顺序调整后行为不变；`audit-round16-ui.cjs` 的静态结构断言涉及方法未改名；`test-harmony-audit.cjs` 的 `transferFixture` 自定义 `closeSync` 正常计数；`TailscaleFiles.send` 新增参数为可选，旧调用不受影响。

---

### 3. 已审计、未认定或未改动（透明记录）

- `KernelConfig.ets` `memory_limit` 的单位规则：本轮对照 Go 模块缓存 `sagernet/sing …/byteformats/json.go`，确认 `memoryUnitValueTable` 只有 `b,k,kb,m,mb,g,…`，`mib` 等不在表内，r17 的"MiB→MB 规范化/非法剔除"仍正确。注意最近缓存中另有一个更新版本的 `json.go` 出现了 `ki/kib/mi/mib…` 扩展表；在用内核以 alpha.12/alpha.16/ref1nd 的构建为准，规范化结果 `96MB` 对新旧表都合法，无需改。
- `TailscaleFiles.download` 对每个 chunk 的 base64 解码、偏移一致性、失败清理已复核，只补 `n<=0`。
- `EntryAbility` 崩溃环计数写入已走 `writeAllText`；`recoveryAllowed` 写失败仍"按允许处理"（保守保可用），未改为拒绝恢复。
- `Index.onBackPress/GroupPanel` 等 UI 层未逐行复核；`loadIfaceStats` 正常路径未改。

---

### 4. 工具与回归桩的同步修改（重要：未执行验证）

由于 `Subscriptions.ets / KernelConfig.ets / VpnState.ets / Resilience.ets / TailscaleTerminal.ets / EntryAbility.ets / VpnExtAbility.ets` 新增了对 `./AsyncControl` 的依赖，而 `AsyncControl.ets` 现在 import `@kit.CoreFileKit` 的 `fileIo`，旧回归里手写的小桩必须同步，否则会在加载阶段 `Unexpected import ./AsyncControl` 或 `writeSync(ArrayBuffer)` 类型错误。以下修改均为**静态推理**，必须在有 Node 的会话重跑：

- `tools/tailscale-test-support.cjs`
  - `fileIo()`：OpenMode 改为与设备一致的位值（READ_ONLY 0 / WRITE_ONLY 1 / READ_WRITE 2 / CREATE 0o100 / TRUNC 0o1000 / APPEND 0o2000）；`openSync` 返回 `{fd(真实数字), name, path}`；`closeSync/writeSync/readSync` 接受数字 fd 或带 `.fd` 的句柄；`writeSync` 经 `nodeWrite` 把裸 `ArrayBuffer` 转 Buffer；`statSync(number)` 走 `fstatSync`；`accessSync` 保持历史布尔返回。
  - 新增导出 `nodeWrite`、`compatBuffer()`（模拟带 13 字节前缀的共享池视图）、`loadAsyncControl(io)`（真实编译 `AsyncControl.ets`，注入 `util.TextDecoder/TextEncoder` 兼容实现与 `buffer`）。
  - `common()` 把同一 `fileIo` 透传给 `./AsyncControl`。
- `audit-kernelconfig.cjs / audit-round17.cjs / audit-run17 subIO`：注入 `TextEncoder`（返回 Uint8Array）与 `compatBuffer`；`./AsyncControl` 改由 `loadAsyncControl(io)` 加载；`subIO.writeSync` 改 `nodeWrite`。
- `audit-round10.cjs / audit-round11.cjs / audit-round12.cjs`：为 `VpnState / Resilience / TailscaleTerminal` 的 `./AsyncControl` 提供 `loadAsyncControl(io)`；`loadAsyncControl()` 桩补 `TextEncoder` 与 `buffer`。
- `audit-subscription-round9.cjs`：KernelConfig 的 `./AsyncControl` 桩补 `writeAllBytesView`，`writeAllText` 返回字节数。
- `audit-subscription-round8.cjs / audit-subscription-edge / nodes / templates / subscriptions / round9 / audit-round17 的 Subscriptions 桩`：补 `./AsyncControl → loadAsyncControl(io)`；`writeSync` 数组/短写分支走 `nodeWrite`。
- `audit-round18.cjs`：`loadSubscriptionsModule` 的 `writeSync` 用 `nodeWrite` 并补 `./AsyncControl`；新增 `r19AsyncControl(fsImpl)` 辅助（当前 F18 抽取的方法不直接调用这些新函数，此注入为防御性）；新增/调整三条断言：
  - F18-5 第一条断言 `applyConnJson(raw) === true`；
  - 新增「非 JSON / 非对象返回 false 且不提交状态」；
  - 新增「>5s 间隔只重置基线」：通过 `newConnOps()` 的字段直接设置 `lastProxyUp/lastProxyMs/lastSampleMs` 等来模拟时间差（没有劫持 `Date.now`）。
- `audit-fuzz-round16.cjs`：`bufferStub` 改 `slabBuffer`（带前后垃圾、byteOffset 非 0）；`fsStub.writeSync` 返回写入字节数；新增 9 条断言：SIP002 userinfo 在 slab 下仍解析正确、base64 列表首尾行完整、`kcp` 被跳过、`httpupgrade`/`http` 正确映射、空 `sni=` 回落 host、超长 interval 钳到 `8760h`。
- `test-harmony-audit.cjs / test-tailscale-frontend.cjs / test-tailscale-review.cjs`：`asyncControl()`、`vpnStateModule()`、订阅桩补 `buffer/TextEncoder` 与 `./AsyncControl`；`frontend` 的 `fileIo` 改为展开共享 `fileIo()`；`review` 的 `io` 展开共享 `fileIo()`，`subscriptionControllers` 的 Index 抽取环境补 `parseNodeLinks: sub.parseNodeLinks`（providerOnly 新校验会调用它）。

**风险提示**：这些桩修改未经执行。尤其旧 `test-harmony-audit.cjs`『trimRuntimeLog keeps whole lines…』里对 `openSync` 的自定义覆盖仍用 `(flags & 4) ? 'r' : 'r+'`，在 OpenMode 位值变为真实常量后语义可能改变（写截断路径可能打开为 `r+` 而不截断），若该用例失败，应把该行改为按真实位判断（`READ_ONLY` 用 `mode===0`，写截断用 `'w'`）。

---

### 5. 静态检查结果（本轮唯一可提供的验证）

对修改后的 `.ets` 运行离线 `arkts_check`（ArkTS linter）：

| 文件组 | 结果 |
| --- | --- |
| `common/AsyncControl.ets`、`common/ClashApi.ets`、`common/KernelConfig.ets`、`common/Resilience.ets`、`common/Subscriptions.ets`、`common/TailscaleFiles.ets`、`common/TailscaleTerminal.ets`、`common/VpnState.ets`、`common/Warp.ets` | **0 error**（仅既有 `Function may throw exceptions`、`decodeToString since 12 / compatible 10` 等 WARN） |
| `pages/Index.ets`、`pages/TaildropShare.ets`、`entryability/EntryAbility.ets`、`vpnextension/VpnExtAbility.ets` | **0 error**（仅既有 `getContext`/`showDialog`/`HTTP3`/权限等 WARN） |
| `shareextension/TaildropShareAbility.ets` | 仅 `@kit.ShareKit Cannot find module` 1 条 error —— 与 r18 文档记录一致，是离线 linter 的 SDK 索引缺少 ShareKit 所致，需真实 hvigor 复核 |
| `cpp/napi_init.cpp`、`network_info.cpp`、`CMakeLists.txt` | **未编译**（无 NDK/CMake 工具） |

本轮修复过程中 `arkts_check` 实际拦下并已改正的问题：`writeAllBytesView` 的 `Uint8Array.buffer.slice` 结构类型错误（改为 `new ArrayBuffer + set`）、`buffer.from(text, encoding:string)` 不符合 `BufferEncoding` 字面量联合（去掉参数）、`header: header ?? {}` 触发 `arkts-no-untyped-obj-literals`（改为具名 `Record<string,string>` 变量）、`want.parameters?.tailscalePage` 的 `Object|undefined` 赋值类型错误（改显式取 `Record<string, Object>`）。

---

### 5.1 真实构建与安装记录（2026-12-21，经持有 `harmony` 工具的子代理执行）

- **工具链**：DevEco Studio `E:\Program Files\Huawei\DevEco Studio`（hvigorw.bat / jbr / 内置 node）、SDK `E:\1\tools\ohos-sdk\windows\26.0.0`（来自 `local.properties`）、hdc server `E:\1\tools\ohos-sdk\windows\26.0.0\toolchains\hdc.exe` v3.2.0f。
- **发现并绕过的工具链问题**：`harmony action=build` 的 `resolveHvigorw()` 只查工程根 `hvigorw.bat`、`DEVECO_STUDIO_HOME` 与系统盘常见目录，找不到装在 `E:` 的 DevEco，退回裸 `hvigorw.bat` 导致 `'hvigorw.bat' 不是内部或外部命令`（doctor 仍显示 ✓ 属误报）。处理：在工程根新增标准的转发脚本 `hvigorw.bat`（设置 `DEVECO_HOME/DEVECO_SDK_HOME/JAVA_HOME/PATH` 后 `call` DevEco 的 `tools\hvigor\bin\hvigorw.bat %*`），未改动任何产品源码。
- **未签名 release**：`harmony build mode=release` → `构建成功（34s），未签名`；产物 `entry\build\default\outputs\default\entry-default-unsigned.hap`（另有 `pack.info`：bundleName `com.singuedene.singbox`，versionCode 1000012 / 1.1.2，compatible 26 / target 26）。
- **已签名 release**：把 `build-profile.signed.bak.json5` 的 `signingConfigs` 块临时替换进 `build-profile.json5`（版本字段保持 1000012/1.1.2），`harmony build mode=release` → `构建成功（21s），已签名`，产物 `entry\build\default\outputs\default\entry-default-signed.hap`；随后按原文还原 `build-profile.json5`（`signingConfigs: []`，56 行逐行一致），签名材料未输出、未写入文档。
- **未签名包安装实测**：`hdc install` 失败，原文 `code:9568320 error: no signature file.`（hdc 返回 0，工具按输出判定失败）。手机保留的签名包安装结果正常。
- **已签名包安装**：`harmony deploy` → `安装成功：…\entry-default-signed.hap`、`已拉起 Ability。`；8 秒后无应用崩溃日志（`/data/log/faultlog/faultlogger` 为空；未过滤 hilog 无 FATAL/JS ERROR/jscrash）；`ui dump` 显示前台为仪表页：配置卡 `config / 本地 / 本地配置`（按钮 编辑/分享/＋）、底部 Tab `仪表/日志/工具/设置`、右下角悬浮按钮；无错误提示。截图 `C:\Users\1\AppData\Local\Temp\dsh-harmony-shots\7NZBB26907001385-2026-12-21T09-12-13.jpeg`。
- **未完成**：复制新 HAP 到 `E:\1\dist`、计算 SHA-256、`verify-release.ps1` 正式自检（本轮无宿主文件复制/哈希工具）；`harmony sign op=verify` 因 profile 已还原为无签名配置未给出判定（签名有效性由构建报告与设备成功安装佐证）。

#### 5.2 真机功能验收（进行中，2026-12-21，HUAWEI CAS-AL50 · 7NZBB26907001385 · API 26，r19 签名包覆盖安装）

**已通过项**

| 验证点 | 操作 | 结果 |
| --- | --- | --- |
| 安装、冷启动、无崩溃 | `harmony deploy` 覆盖安装签名 r19 包并拉起 | 安装成功、拉起成功；前台仪表页正常；`faultlog` 为空，hilog 无 JSERROR/FATAL/jscrash；`app op=query` 误报"未安装"属工具解析问题，忽略 |
| VPN 启动（已授权设备） | 点仪表右下角悬浮按钮（932,1885） | 未弹授权框（沿用既有授权）；约 6 s 后状态 **已启动**、**节点 249 ms**、调试内存 245 MB/堆 16 MB/协程 39、系统 74%、连接 入站 10/出站 2/隧道 1、Clash 模式 ✓ Rule；日志见 `singbox:vpn` pid 64876 存活、每 0.5–1 s 对 `127.0.0.1:9090` 的 `NETSTACK RespCode:200`、`NetsysFwmark HookSocket ProtectFromVpn`；仅内核 C 层 `file_api … ret is -2` 无害探测告警；无崩溃 |
| **F19-1 回前台轮询恢复** | `ui op=key Home` 回桌面，停留 25 s+，`app op=start` 拉回前台，两次 `ui op=dump` 间隔 4 s+ | 状态保持 **已启动**、节点 249 ms、隧道 1；两次读数：上传速率 0→38 B/s（累计 56.3→56.4 KB）、下载 516→662 B/s（累计 118.1→120.1 KB）、内存 294→297 MB、协程 21（无协程暴涨）、系统 72%；**tick 仍在刷新**（修复前缓存 `uiBg=true` 会让界面冻结不再更新）。后台及回前台后 10 s hilog 仅 pid 64876 正常行，无 FATAL/JSERROR |

**观察到的既有噪声（非本轮回归，记录备查）**：运行期 VPN 扩展进程周期输出 `file_api: [read_text.cpp:184->Sync] Failed to open file by ret: -2` 与偶发 `[stat.cpp:91] Failed to stat file … -2`，与 r18 真机报告所述一致，属内核 C 代码轮询可选文件的告警，不影响功能。

**尚未真机验证（待下轮或后续继续）**：F19-2 长时任务取消行为（需在后台观察通知栏并长按取消）；F19-3/F19-4/F19-6 的订阅导入与解析（需真实订阅源）；F19-5 切网（Wi‑Fi↔蜂窝）后的物理网重抓；F19-8 WARP MASQUE 首次注册/大流量；F19-9 本机代理模式旧订阅用量；F19-10/13 流量聚合面板自动刷新与假尖峰（本次空闲时入站/出站为 0，未产生大流量）；F19-15 Taildrop 分享接收（需另一台 Tailscale 设备）；F19-16 Tailscale 模块各项（需 Tailscale 登录与对端）；全部 25 套 Node 离线回归与 `verify-release.ps1` 自检。

**日志页检查**：切到「日志」Tab 后能看到内核日志行（读取管线在 `writeAllText` 等改动后正常）。

**收尾：停止 VPN（已成功）**

- 测试结束后先尝试 `ui op=tap` 点击仪表右下悬浮按钮中心/略偏上位置，两次均被系统识别为「回到桌面」手势（FAB 无文本标签，`uitest click` 在该底部手势热区被系统拦截）；「设置 → 服务」子页是只读状态页（`服务模式 / VPN`、`服务状态 / 已启动`、`VPN / 已启用`、`节点延迟 / 249 ms`、`允许绕过 VPN` 开关），没有 VPN 总开关。
- 最终在**运行中状态的仪表状态栏最右端红色停止按钮**（约 `[909,1902][1029,2022]`，中心 969,1962）点击成功：状态栏与「已启动」消失，仪表回到空闲态（配置卡片 + 播放 FAB）；随后 hilog 中 `:vpn` 进程（原 pid 64876）不再输出，只剩主应用 pid 61829，无 FATAL/JSERROR。截图 `…\dsh-harmony-shots\7NZBB26907001385-2026-12-21T09-22-59.jpeg`。最终状态：VPN 已停止，应用前台停留在仪表页空闲态。
- 观察（供下轮参考，不在本轮修复范围）：停止按钮位于右下角与系统返回桌面手势重叠的热区，自动化点击易触发 Home；「设置→服务」只读页没有提供停止/切换开关的直接入口；`Service()` 模态（`系统代理（VPN）` + `SwitchDot(6)`）在当前 UI 中未见可达的调用行。用户手动点击状态栏红色按钮可正常停止。
- 另：为归档 1.1.3 包，子代理通过 `hdc file send` 在手机 `/data/local/tmp/` 留下了 `r19-1113-unsigned.hap` 与 `verify-roundtrip.hap`（各约 144 MB）；工具无远程删除操作，属无害临时文件，可用 `hdc shell rm` 清理。手机上安装的仍是 r19 源码的 **1.1.2/1000012 签名测试包**，它不是交付物；交付物是 `E:\1\dist\HarmonyOS-sing-box-1.1.3-unsigned.hap`。

---

### 6. 待办 / 需要在下一次可执行会话中完成

1. **交付归档**：把 `entry\build\default\outputs\default\entry-default-signed.hap` 与 `entry-default-unsigned.hap` 复制到 `E:\1\dist`（建议命名 `HarmonyOS-sing-box-1.1.2-r19-{signed,unsigned}.hap`），计算 SHA-256 写 `.sha256` 伴随文件，并跑
   `powershell -File tools\verify-release.ps1 -Hap <新hap> -ExpectKernel auto [-AllowUnsigned]`。`E:\1\dist\HarmonyOS-sing-box-1.1.2-r18-signed.hap` 保持原样不覆盖。
2. **回归**：用 `E:\1\tools\node-v24.23.0-win-x64\node.exe` 与 `ARKTS_TYPESCRIPT` 环境跑全部套件；重点观察 §4 的桩同步（`test-harmony-audit.cjs` trim 用例已按真实 OpenMode 修正；`audit-round18.cjs` 新增断言；round8/9 短写注入；`test-tailscale-review.cjs` 订阅控制器已补 `parseNodeLinks`）。发现失败先判断是桩问题还是产品回归。
3. **真机验证清单（进行中，见 §5.2 追加记录）**：
   - 启动服务 → 回桌面 30s+ → 切回：仪表/日志/连接恢复刷新（F19-1）；
   - 后台时长按通知取消长时任务：不应再自动弹回；再次切后台重新申请（F19-2）；
   - 打开「设置→服务」观察流量与聚合面板自动更新（F19-10/13）；旧订阅（无用量快照）在**本机代理**模式下应能查到用量（F19-9）；
   - 导入一个 base64 的 `ss://` 订阅、一个带 `type=httpupgrade` 的 VLESS 链接、一个 `kcp` 链接（应被跳过而非生成 TCP 节点）；
   - WARP MASQUE 首次注册并拉大文件观察是否卡顿（`initial_packet_size 1246`）；
   - 通知中心点击同一 Tailscale 通知两次应都能回到工具页（r19 在 `EntryAbility.handleTailscaleWant` 给 `tailscaleOpen` 负载追加 `tailscaleNonce`）。
4. **下轮首要功能缺陷**：官方内核静态订阅渲染节点不可达 / PROXY 重名（F19-6 未改项），需同步改回归期望后修复；再评估 vmess/hysteria2/tuic 等链接解析支持面。

> 附：F19 还包含一处小修——`entryability/EntryAbility.ets` `handleTailscaleWant` 在转发 `tailscaleOpen` 前附加单调 `tailscaleNonce` 字段（`Date.now().seq`），解决"同一通知参数未变时 `@StorageLink` 值不变不触发 `@Watch`，用户在别的 tab 再点通知无反应"；`TailscaleTools.openRequested` 只读取认识的键，未知键被忽略。

---

<a id="part07"></a>

## 第七部分　构建与验证记录（1.1.2-fixed）

- 日期：2026-12-19
- 工程：`E:\1\github\harmony\Demo`
- DevEco：`E:\Program Files\Huawei\DevEco Studio`（SDK 26.0.1.130）
- Node：`E:\1\tools\node-v24.23.0-win-x64\node.exe`

### 1. 构建

命令（未签名 / 签名均为同一入口，签名版先临时合并本机调试证书再还原）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "E:\1\github\harmony\Demo\build.ps1" -DevEco "E:\Program Files\Huawei\DevEco Studio"
```

| 构建 | 结果 | 产物 | 大小 (B) | SHA256 |
| --- | --- | --- | --- | --- |
| 基线（改动前复核） | BUILD SUCCESSFUL in 22s 740ms；verify PASS（0 项警告） | entry-default-unsigned.hap | 153,165,xxx | — |
| 修复后·未签名 | BUILD SUCCESSFUL in 18s 487ms；verify PASS（0 项警告） | entry-default-unsigned.hap | 153,166,460 | `F567E7668E705D026C70B1A8A3D47DE53AE235674A4D1C4AD06798D88E3B7101` |
| 修复后·签名 | BUILD SUCCESSFUL in 16s 304ms；verify PASS（0 项警告） | entry-default-signed.hap → 已发布为 `dist\HarmonyOS-sing-box-1.1.2-fixed-signed.hap` | 154,406,957 | `62486115EF49FBC74BD0B0EE9FFF1FAD6AECDE65FA74CFF7A56A9121757ECFC9` |

- 签名材料：`C:\Users\1\.ohos\config\default_Demo_8ht6yd7t5bdRPuuqHzNfc7EsD4rVCgl7IwqBuoDZMs=.{cer,p7b,p12}`
  （DevEco 本机调试证书）。构建时通过精确字符串替换把 `signingConfigs` 注入 `build-profile.json5`，
  构建后从备份还原：`RESTORED_OK=True`，还原后仓库内仍为 `signingConfigs: []`，**未提交任何密钥/证书口令**。
- 发布自检项（`verify-release.ps1`）：包结构（module.json / ets/modules.abc / libs/arm64-v8a/libentry.so /
  resources/rawfile/config.json 齐全）、双内核存在、无 execprobe/libgoprobe/sourceMaps 等调试残留、
  配置净化（仅示例域名+全零 UUID）、敏感串、明文传输限制、签名状态 —— 均 **PASS**。

### 2. 静态检查（arkts_check）

- 全量 25 个 `.ets`：**0 error / 152 warning**（warning 为历史既有的可抛异常提示、废弃 API、兼容版本提示、NAPI 校验提示）。
- `pages/Index.ets`（改动文件）单测：**0 error / 152 warning**。
- 已知假报错：`TaildropShareAbility.ets` 的 `@kit.ShareKit` 在 `arkts_check` 自动探测的独立 SDK 中缺失 →
  报 `Cannot find module`；但 DevEco SDK 含 `@kit.ShareKit.d.ts` 且真实 hvigor 构建成功，属检查器环境口径问题。

### 3. 离线回归（21 套件，全部 exit=0）

运行环境变量：`ARKTS_TYPESCRIPT=E:\1\tools\ohos-sdk\windows\26.0.0\ets\build-tools\ets-loader\node_modules\typescript`

| # | 套件 | 结果 |
| --- | --- | --- |
| 1 | test-harmony-audit.cjs | fail 0 |
| 2 | test-tailscale-review.cjs | 5 pass / 0 fail（本轮修复后） |
| 3 | test-tailscale-boundaries.cjs | fail 0 |
| 4 | test-tailscale-frontend.cjs | PASS |
| 5 | test-ohos-tls.cjs | PASS |
| 6 | audit-async.cjs | exit 0 |
| 7 | audit-clashapi.cjs | OK |
| 8 | audit-config-leak.cjs | 泄漏 0/28 |
| 9 | audit-kernelconfig.cjs | OK |
| 10 | audit-ovpn-import.cjs | OK |
| 11 | audit-subscriptions.cjs | OK |
| 12 | audit-subscription-templates.cjs | failed=0 |
| 13 | audit-subscription-nodes.cjs | OK |
| 14 | audit-subscription-round8.cjs | OK |
| 15 | audit-subscription-round9.cjs | OK |
| 16 | audit-subscription-edge.cjs | OK |
| 17 | audit-round10.cjs | ALL OK |
| 18 | audit-round11.cjs | ALL OK |
| 19 | audit-round12.cjs | ALL OK |
| 20 | audit-round13.cjs | ALL OK |
| 21 | audit-config-nodes.cjs（**本轮新增**） | PASS |

**TOTAL_SUITES=21，FAILED=0**（完整输出：`证据/regression-tests.log`）。

### 4. 复现步骤（摘要）

```powershell
# 1) 静态检查（0 error 视为通过；warning 见上文说明）
#    使用 arkts_check 工具，目标：entry/src/main/ets/**/*.ets

# 2) 构建 + 发布自检
powershell -NoProfile -ExecutionPolicy Bypass -File "E:\1\github\harmony\Demo\build.ps1" `
  -DevEco "E:\Program Files\Huawei\DevEco Studio"

# 3) 回归
$env:ARKTS_TYPESCRIPT='E:\1\tools\ohos-sdk\windows\26.0.0\ets\build-tools\ets-loader\node_modules\typescript'
& 'E:\1\tools\node-v24.23.0-win-x64\node.exe' E:\1\github\tools\test-tailscale-review.cjs
& 'E:\1\tools\node-v24.23.0-win-x64\node.exe' E:\1\github\tools\audit-config-nodes.cjs
# …其余套件同理
```

### 5. 未做（受限于无设备）

- `hdc install` / `aa start` 真机安装启动、VPN 授权弹窗、真实联网与分流、订阅下载、Tailscale、WARP、通知、崩溃自愈时序。

---

<a id="part08"></a>

## 第八部分　构建与验证记录（r17，1.1.2 / versionCode 1000012）

- **日期**：2026-12-21
- **源码**：`E:\1\github\harmony\Demo`（`com.singuedene.singbox`）
- **工具链**：DevEco `E:\Program Files\Huawei\DevEco Studio`（SDK 26.0.1.130、jbr、内置 node）、hvigorw、BiSheng/CMake/Ninja；原仓库 `tools\verify-release.ps1`、`tools\patch-tls.js`；Node `E:\1\tools\node-v24.23.0-win-x64\node.exe`；转译 TypeScript `E:\1\tools\ohos-sdk\windows\26.0.0\ets\build-tools\ets-loader\node_modules\typescript`。
- **最终口径**：最终留存的两个 r17 HAP 均有真实 hvigor 构建成功记录及对应完整临时原始日志，发布自检 PASS；24 套离线回归全通过。无真机/模拟器，不把本轮表述为真机端到端全功能验收。

### 1. 构建环境与隔离副本

本轮终端令牌对 `E:\1` 仅可读：原位置 hvigor 写缓存报 EPERM，`C:\Users\1\.hvigor` 同样不可写。最终在可写 `%TEMP%\r17-build`（本次 `%TEMP%=C:\Users\1\AppData\Local\Temp`）构建，不更改原工程签名配置。

```text
%TEMP%\r17-build\
├─ harmony\Demo\                 # 从 E:\1\github\harmony\Demo robocopy（排除旧 build/.cxx/.hvigor/.idea）
├─ tools\verify-release.ps1      # 原仓库发布自检脚本逐字节复制
├─ tools\patch-tls.js            # 原生产物 TLS 重定位校验脚本
└─ hvigor-user-home\             # HVIGOR_USER_HOME；首次由包装器自动安装 pnpm@10.28.2
%TEMP%\r17-artifacts\            # 最终交付的独立字节副本（与构建输出分开，避免后续构建覆盖）
├─ HarmonyOS-sing-box-1.1.2-r17-unsigned.hap
└─ HarmonyOS-sing-box-1.1.2-r17-signed.hap
```

- 复制后运行前核对 `entry/src` 全部 335 个文件与原工程逐一 SHA256：**335 vs 335，mismatches=0**。
- 执行方式：设置 `$env:HVIGOR_USER_HOME="$env:TEMP\r17-build\hvigor-user-home"`，调用 `& "$env:TEMP\r17-build\harmony\Demo\build.ps1" -DevEco 'E:\Program Files\Huawei\DevEco Studio'`。包装器定位 SDK/JBR，运行 `hvigorw assembleHap --mode module -p product=default --no-daemon`，随后调用原始 `verify-release.ps1` 验证最新产物。它也能写回其他输出文件，故不能假设只更新签名包。
- 签名前临时副本 `build-profile.json5` 是 `signingConfigs: [],`。仅在执行签名 hvigor 时，从既有本地 `build-profile.signed.bak.json5` 提取 `signingConfigs` 数组（757 字符）临时替换该空数组；输出 `profileChanged=True`，`try/finally` 恢复清洁文本，输出 `profileRestored=True`。没有打印口令/私钥/证书配置内容，文档不含签名材料。
- 最终复核原工程和临时副本的 `build-profile.json5` SHA256 均为 `5AA7CE9E30958B0D9C8E3F329D62F59D2A591C47E17E5D9928C5FE277561F9BC`；原工程仍包含 `signingConfigs: []`。原 `E:\1\dist\HarmonyOS-sing-box-1.1.2-r16-signed.hap` 只读哈希仍 `11FF8B8138D403A04C35514C7BE91459995CFC5EB51249A76F34029FB839CE6C`，未覆盖。

### 2. 最终构建与留存产物

两个文件都已从原始产物用 `Copy-Item` 逐字节留存，并独立运行 `Get-FileHash -Algorithm SHA256` 与读取字节数。下表哈希对应最终交付字节，不沿用被覆盖的旧输出。

| 最终产物 | 构建结果 | 留存绝对路径 | 大小 (B) | SHA256 |
| --- | --- | --- | --- | --- |
| r17 未签名（临时配置已还原为 clean） | `BUILD SUCCESSFUL in 21 s 408 ms`；33 tasks：26 executed / 7 up-to-date；CompileArkTS 7.027 s、PackageHap 1.552 s；SignHap 因无签名配置按预期跳过；verify PASS 0 警告 | `C:\Users\1\AppData\Local\Temp\r17-artifacts\HarmonyOS-sing-box-1.1.2-r17-unsigned.hap` | 153,177,522 | `6F41D5C95C178C47D1DFD616CF802B8AEE60669C6FA264EF3023D54B6C19C9BD` |
| r17 已签名 | `BUILD SUCCESSFUL in 25 s 326 ms`；33 tasks：26 executed / 7 up-to-date；CompileArkTS 7.032 s、PackageHap 1.587 s、SignHap 3.840 s；verify PASS 0 警告、`[OK] 已签名` | `C:\Users\1\AppData\Local\Temp\r17-artifacts\HarmonyOS-sing-box-1.1.2-r17-signed.hap` | 154,421,466 | `CFD1858DF23232643FD2FA797094E57C9EE540E8066EA3285D80DEFEA0F62BBD` |

**留存与时序说明（防止哈希错配）**：

1. 未签名构建后立即从输出目录 `%TEMP%\r17-build\harmony\Demo\entry\build\default\outputs\default\entry-default-unsigned.hap` 留存到 `r17-artifacts\...-r17-unsigned.hap`；留存文件复核哈希 `6F41D5…C9BD`，与未签名原始构建日志中的 verify 结果和字节数 153,177,522 一致。
2. 随后临时注入签名配置重建，输出签名 HAP，从 `...\entry-default-signed.hap` 留存到 `r17-artifacts\...-r17-signed.hap`；日志 verify 与留存副本的哈希 `CFD185…2BBD`、字节数 154,421,466 一致。
3. 该带签名 hvigor 过程也会在同输出目录重新生成未签名 HAP，后来算得 SHA256 `664370E7549F235108C20821FBE0614629017A7EF4F999F10CF32FB707B19EF8`（153,177,522 B）；它不是交付的未签名产物。交付只取步骤 1 留存的、与未签名原始日志匹配的那份。`r17-artifacts` 中仅有上表两个最终 HAP。

**可重复性边界**：实测同一源码重新打包不是按位确定的。不同轮未签名 HAP 字节数相同但 SHA256 不同；签名包不同轮次大小/哈希也可变化。以上承诺仅针对当前留存的精确字节；重新构建后应重新 verify 并以新哈希为记录，不套用旧值。最终两次构建是真实执行，日志显示 `CompileArkTS`、`PackageHap` 完成，已签名版 `SignHap` 完成。

#### 发布自检原始内容（最终留存版本）

```text
=== entry-default-unsigned.hap ===
  146.1 MB  SHA256 6F41D5C95C178C47D1DFD616CF802B8AEE60669C6FA264EF3023D54B6C19C9BD
  [OK]   必需条目齐全（module.json / modules.abc / libentry.so / config.json）
  [OK]   双内核包: unknown + official + 官方(?), 两个 .so 共 136.6 MB
  [OK]   无 execprobe / libexecbin / libgoprobe / *.bak / sourceMaps.map
  [OK]   config.json 已净化（节点为占位域名 / 全零 UUID）
  [OK]   vpn-config.json 已净化（节点为占位域名 / 全零 UUID）
  [OK]   未命中敏感串（3 个规则）
  [OK]   仅回环允许明文，其余强制 HTTPS
  [OK]   未签名（允许）
结果: PASS（0 项警告）

=== entry-default-signed.hap ===
  147.3 MB  SHA256 CFD1858DF23232643FD2FA797094E57C9EE540E8066EA3285D80DEFEA0F62BBD
  [OK]   必需条目齐全（module.json / modules.abc / libentry.so / config.json）
  [OK]   双内核包: unknown + official + 官方(?), 两个 .so 共 136.6 MB
  [OK]   无 execprobe / libexecbin / libgoprobe / *.bak / sourceMaps.map
  [OK]   config.json 已净化（节点为占位域名 / 全零 UUID）
  [OK]   vpn-config.json 已净化（节点为占位域名 / 全零 UUID）
  [OK]   未命中敏感串（3 个规则）
  [OK]   仅回环允许明文，其余强制 HTTPS
  [OK]   已签名
结果: PASS（0 项警告）

profileRestored=True
r17-artifacts\HarmonyOS-sing-box-1.1.2-r17-signed.hap    bytes=154421466 SHA256 CFD1858D…2BBD
r17-artifacts\HarmonyOS-sing-box-1.1.2-r17-unsigned.hap  bytes=153177522 SHA256 6F41D5C9…C9BD
```

- `patch-tls.js` 原生产物校验以及 `test-ohos-tls.cjs` 回归（接受兼容 ELF、拒绝 initial-exec TLS 且不改写 ELF）通过。
- 归档脚本自检完整摘要显示：必需条目/双内核/无残留/两配置净化/敏感串/HTTPS 强制检查均 PASS；官方内核文案括号“官方(?)”沿用自检脚本原输出，报告不据此推断额外内容。

#### 编译警告口径

对最终原始日志按含 `WARN` 的行计数（日志含终端颜色控制码；归档摘要去除控制码，不改变内容）：

| 最终日志文件（`%TEMP%`） | 字节 | 行数 | 含 WARN 行 | `ERROR` 或 `BUILD FAILED` 行 | 关键构建耗时 |
| --- | --- | --- | --- | --- | --- |
| `build-r17-unsigned.log` | 26,954 | 445 | 131 | 0 | BUILD SUCCESSFUL 21 s 408 ms |
| `build-r17-signed.log` | 26,750 | 444 | 130 | 0 | BUILD SUCCESSFUL 25 s 326 ms |
| `regression-tests-r17.log` | 47,121 | — | — | — | 最终 `ROUND17 passed=45 failed=0`、`TOTAL_SUITES=24 FAILED=0` |

WARN 包含 hvigor 自身 WARN、历史 ArkTS `getContext`/`FaultLogger`/`AlertDialog`/`summary`/`show` 等废弃项与 `Function may throw exceptions` 等提示；不是 error 数，更不等同安全缺陷数。耗时和 WARN 行数会因增量任务/构建轮次略变，本表只对应最终留存两个 HAP 的原始日志。本轮没有可调用的独立 `arkts_check`/`harmony` 工具，未报告该工具统计；证据是上述真实 hvigor CompileArkTS 完成。

### 3. 离线回归

最终在源码原位置执行全部 24 个既有+新增套件，Node 退出码全 0；完整原始输出在 `%TEMP%\regression-tests-r17.log`（47,121 B），持久摘要写入 `证据\regression-r17-summary.log`。重点命令：

```powershell
$env:ARKTS_TYPESCRIPT='E:\1\tools\ohos-sdk\windows\26.0.0\ets\build-tools\ets-loader\node_modules\typescript'
& 'E:\1\tools\node-v24.23.0-win-x64\node.exe' 'E:\1\github\tools\audit-round17.cjs'
# ROUND17 passed=45 failed=0 ; exit 0
```

套件源码位于 `E:\1\github\tools\`。结果摘要：

| # | 套件 | exit | 可观察结果 |
| --- | --- | --- | --- |
| 1 | test-harmony-audit.cjs | 0 | node:test 汇总 fail 0 |
| 2 | test-tailscale-review.cjs | 0 | node:test 汇总 fail 0 |
| 3 | test-tailscale-boundaries.cjs | 0 | node:test 汇总 fail 0 |
| 4 | test-tailscale-frontend.cjs | 0 | PASS |
| 5 | test-ohos-tls.cjs | 0 | PASS |
| 6 | audit-async.cjs | 0 | 静态巡检输出（历史异步调用清单，不是报错） |
| 7 | audit-clashapi.cjs | 0 | OK |
| 8 | audit-config-leak.cjs | 0 | 泄漏 0 / 28 |
| 9 | audit-kernelconfig.cjs | 0 | 旧断言全部跑完、退出 0 |
| 10 | audit-ovpn-import.cjs | 0 | 旧断言全部跑完、退出 0 |
| 11 | audit-subscriptions.cjs | 0 | OK |
| 12 | audit-subscription-templates.cjs | 0 | failed=0 |
| 13 | audit-subscription-nodes.cjs | 0 | OK |
| 14 | audit-subscription-round8.cjs | 0 | OK |
| 15 | audit-subscription-round9.cjs | 0 | OK |
| 16 | audit-subscription-edge.cjs | 0 | OK |
| 17 | audit-round10.cjs | 0 | ALL OK |
| 18 | audit-round11.cjs | 0 | ALL OK |
| 19 | audit-round12.cjs | 0 | ALL OK |
| 20 | audit-round13.cjs | 0 | ALL OK |
| 21 | audit-config-nodes.cjs | 0 | PASS |
| 22 | audit-fuzz-round16.cjs | 0 | PASS 98 assertions |
| 23 | audit-round16-ui.cjs | 0 | PASS 14 assertions |
| 24 | audit-round17.cjs（本轮新增） | 0 | **passed=45 failed=0** |

#### 新套件 45 项覆盖

| 缺陷族 | 条数 | 可观察结果 |
| --- | --- | --- |
| F17-1 KernelConfig | 15 | 两配置生成路径×五种非法唯一键均无 debug；混合键仅剔非法值；IEC 规范、0/普通数字保留、无 debug 不注入、已有 API 字段保留 |
| F17-2 Subscriptions | 7 | 53–60 截断标签均带哈希不碰撞；25 项语料幂等/安全/代理对；emoji 边界；4 类原名账本保存重载和 provider 路径稳定 |
| F17-3 EntryAbility | 11 | 三来源真值表；前台/无任务清理；5 种应后台续期组合调用 update 而非 stop；被系统取消后重建；入口守卫；update 失败回退 stop→start |
| F17-4 Index 缓存 | 5 | 多层嵌套/空目录/中文全清与字节提示；嵌套 EBUSY 部分成功可重试；两失败计数；深度上限32/33；真实 Windows junction 外部目标保留及 lstat 统计口径 |
| F17-5 OvpnImport | 7 | 无全局 proto 的逐 remote tcp；逐 remote 覆盖全局（tcp/udp 双向）；proto 后置；混合多 remote；TCP/UDP 同主机各自输出；IPv6+tcp |
| **合计** | **45** | **ROUND17 passed=45 failed=0** |

#### 红灯→绿灯证据

真实转译加载 `.ets` 函数；KernelConfig/Subscriptions/OvpnImport 为完整模块，EntryAbility/Index 抽真实方法置于最小类，fs 测试用真实临时目录，依赖做最小注入。首轮失败暴露了测试桩缺 `vpn-config.json`/日志常量、Windows join 反斜杠与 ArkTS `'/'` 拼接差异、一处释放量期望误算（实际140 B，初始160−剩余20，已修正断言），以及**真实代码错误**：F17-5 第一版只存 `remoteProto` 却漏写回显式协议，运行探针输出仍为 udp，修正后才转绿。F17-2 补语料时发现单个 `...` 一次折叠仍不幂等，改循环折叠后通过。不是单靠调整测试掩盖产品错误。

### 4. 归档与残余边界

- **文档持久文件（均写入 `E:\1\文档`）**：`sing-box-1.1.2-深度审计-第十七轮.md`、本构建记录、更新的 `README-总览.md`、`证据\build-r17-verification.log`（最终日志筛选/脱控码摘要与实际哈希，不冒称完整 raw）、`证据\regression-r17-summary.log`（逐套件结果、新套件输出摘要及总计）。完整原始日志与 HAP 在 `%TEMP%`，系统清理后不保证存在；摘要可独立阅读。
- **产物未写至原 dist**：终端 `Copy-Item` 到 `E:\1\dist` 返回 Access denied；最终 HAP 在 `%TEMP%\r17-artifacts` 由文件交付卡片下载。历史 r16 HAP 未改。
- **未验证/未运行**：`hdc install`/`aa start`、真机签名 Profile 绑定、VPN 授权与联网、真机后台长时、实际订阅下载、Tailscale 实网、WARP/OpenVPN/TUN/DNS 握手等。不得把编译/离线回归写成真机全功能验收。

---

<a id="part09"></a>

## 第九部分　构建与验证记录（r18，1.1.2 / versionCode 1000012，release）

- **日期**：2026-12-21
- **源码**：`E:\1\github\harmony\Demo`（`com.singuedene.singbox`，versionName `1.1.2`，versionCode `1000012`）
- **工具链**：DevEco Studio `E:\Program Files\Huawei\DevEco Studio`（SDK 26.0.1.130 / jbr / 内置 Node / hvigorw / BiSheng / CMake / Ninja）；原仓库 `tools\verify-release.ps1` 逐字节复制到隔离副本；Node `E:\1\tools\node-v24.23.0-win-x64\node.exe`；TypeScript `E:\1\tools\ohos-sdk\windows\26.0.0\ets\build-tools\ets-loader\node_modules\typescript`
- **最终口径**：最终留存的两个 r18 HAP 均为**显式 release 构建**，有真实 hvigor `BUILD SUCCESSFUL` 记录、`module.json debug=false/buildMode=release`、严格发布自检 `PASS（0 项警告）`；25 套离线回归 `FAILED=0`。无真机/模拟器，不把本轮表述为真机端到端全功能验收。

### 1. 隔离构建副本与源码一致性

```text
源工程：E:\1\github\harmony\Demo
  ↓ robocopy /E /XD build .cxx .hvigor .idea
隔离副本：C:\Users\1\AppData\Local\Temp\r18-build\harmony\Demo
  ├─ tools\verify-release.ps1      # 原仓库脚本逐字节复制
  ├─ tools\patch-tls.js
  ├─ hvigor-user-home\            # HVIGOR_USER_HOME
  ├─ build-release-unsigned.log   # release 未签名原始 hvigor 输出
  ├─ build-release-signed.log     # release 已签名原始 hvigor 输出
  ├─ verify-release-UNSIGNED.log / verify-release-SIGNED.log
  └─ summary-release.txt
最终交付：E:\1\dist\HarmonyOS-sing-box-1.1.2-r18-{signed,unsigned}.hap
```

- 复制后在构建前及最终源码定稿后各核对一次 `entry/src`：全部 **335 个文件**逐一 SHA256 对比，**335 vs 335，mismatches=0**。
- 原工程 `build-profile.json5` 与隔离副本 clean profile 的 SHA256 均为 `5AA7CE9E30958B0D9C8E3F329D62F59D2A591C47E17E5D9928C5FE277561F9BC`，保持 `signingConfigs: []`。
- 原工程未执行签名注入；签名只在隔离副本临时进行（见 §3）。

### 2. 构建过程（如实）

#### 2.1 默认（debug）尝试与瞬时工具链异常

1. 首次隔离副本默认构建（未传 `buildMode`，等价 `build.ps1` 的 `assembleHap --mode module -p product=default --no-daemon`）在 `BuildNativeWithNinja` 链接阶段失败：`clang++` 报 `Couldn't execute program '.../BiSheng/bin/ld.lld.exe'`。直接执行同一 `ld.lld.exe --version` 返回 `LLD 15.0.4`，属瞬时占用/执行异常；随后重试同一默认命令，`BUILD SUCCESSFUL in 24 s 155 ms`。
2. 但该默认产物 `module.json` 为 `app.debug=true, app.buildMode=debug`，且包含 `ets/sourceMaps.map`。用严格发布自检（仅 `-AllowUnsigned`、**不带** `-AllowDebug`）复核时两项 FAIL，因此该产物被判定为 **debug 尝试，不是 r18 交付包**，未写入 `E:\1\dist`（只在临时目录 `%TEMP%\r18-artifacts` 留有过程文件）。

#### 2.2 最终 release 构建（交付口径）

显式命令（在 `r18-build\harmony\Demo` 工作目录执行）：

```powershell
& "$deveco\tools\node\node.exe" "$deveco\tools\hvigor\bin\hvigorw.js" `
  --mode module -p product=default -p buildMode=release --no-daemon assembleHap
```

- 未签名 release（clean profile）：`BUILD SUCCESSFUL in 20 s 644 ms`；33 tasks（25 executed / 8 up-to-date）；`CompileArkTS` 12 s 526 ms、`PackageHap` 1 s 214 ms、`SignHap` 3 ms（按预期跳过签名）。
- 已签名 release：仅在隔离副本 `build-profile.json5` 把 `signingConfigs: []` 临时替换为从既有 `build-profile.signed.bak.json5` 解析出的 `signingConfigs` 数组（提取仅打印数组长度，不打印内容），执行同一 release 命令，得到 `BUILD SUCCESSFUL in 18 s 558 ms`；33 tasks（25 executed / 8 up-to-date）；`CompileArkTS` 6 s 97 ms、`PackageHap` 1 s 286 ms、`SignHap` 3 s 772 ms。`try/finally` 恢复 clean 字节，`PROFILE_RESTORED=True`。
- 过程中还遇到两次可定位的操作问题并已修正（不涉及业务源码）：
  - 首次在脚本里直接调 hvigor 时未 `Push-Location` 到工程目录，hvigor 报找不到 `E:\1\github\hvigor\hvigor-config.json5`；改为在工程目录执行后正常，profile 由 `finally` 还原。
  - 首次 release 签名构建时未把 DevEco 的 `jbr\bin` 加入 `PATH`，`PackageHap` 阶段报 `spawn java ENOENT`；补齐 `PATH` 后 `SignHap` 成功，profile 同样已还原。

### 3. 最终留存产物与发布自检

最终两文件已真实复制到 `E:\1\dist`，并对 `E:\1\dist` 中的文件再次执行原 `verify-release.ps1`（退出码 0）。

| 最终产物 | 构建结果 | 绝对路径 | 大小 (B) | SHA256 |
| --- | --- | --- | ---: | --- |
| r18 未签名 release | BUILD SUCCESSFUL 20 s 644 ms；verify PASS 0 警告 | `E:\1\dist\HarmonyOS-sing-box-1.1.2-r18-unsigned.hap` | 151,459,077 | `76BDC69524A60B86673901102959FBCB1E1A1D2F092807B6ADD713F1CAF4CA57` |
| r18 已签名 release | BUILD SUCCESSFUL 18 s 558 ms；verify PASS 0 警告、`[OK] 已签名` | `E:\1\dist\HarmonyOS-sing-box-1.1.2-r18-signed.hap` | 152,678,430 | `B5886875F31D471BCA669EE73A209FF6E57BD1A9F35AC127DB412AB17B10795E` |

- 伴随校验文件：`E:\1\dist\HarmonyOS-sing-box-1.1.2-r18-signed.hap.sha256`、`E:\1\dist\HarmonyOS-sing-box-1.1.2-r18-unsigned.hap.sha256`（`HASH *filename` 格式）。
- `module.json` 复核：`bundleName=com.singuedene.singbox` / `versionName=1.1.2` / `versionCode=1000012` / `debug=false` / `buildMode=release`。
- 发布自检逐项：
  - 必需条目齐全（module.json / ets/modules.abc / libs/arm64-v8a/libentry.so / resources/rawfile/config.json）；
  - 双内核存在，两个 `.so` 共 136.5 MB；
  - 无 execprobe / libexecbin / libgoprobe / `*.bak` / `sourceMaps.map`；
  - `[OK] release 构建（debug=false）`；
  - `config.json` 与 `vpn-config.json` 已净化（占位域名 + 全零 UUID）；
  - 敏感串 3 条规则均未命中；
  - 仅回环允许明文，其余强制 HTTPS；
  - 未签名版 `[OK] 未签名（允许）`；签名版 `[OK] 已签名`；
  - 两包 `结果: PASS（0 项警告）`。
- 历史文件未被覆盖：`HarmonyOS-sing-box-1.1.2-r16-signed.hap` 154,413,742 B / `11FF8B…CE6C`；`HarmonyOS-sing-box-1.1.2-fixed-signed.hap` 154,406,957 B / `62486115…CFC9`。
- 可重复性：同一源码重新打包不保证按位一致；以上哈希只对应 `E:\1\dist` 当前留存字节。签名包使用本机调试签名配置，零售机安装仍受 Profile UDID 绑定限制，正式分发需走 AppGallery。

#### 编译日志统计

| 日志（`%TEMP%\r18-build\`） | 字节 | 行数 | 含 `WARN` 行 | `hvigor ERROR` / `BUILD FAILED` 行 | 关键结果 |
| --- | ---: | ---: | ---: | ---: | --- |
| `build-release-unsigned.log` | 62,414 | 581 | 138 | 0 | BUILD SUCCESSFUL 20 s 644 ms |
| `build-release-signed.log` | 59,532 | 564 | 130 | 0 | BUILD SUCCESSFUL 18 s 558 ms |

- 两份日志中均可见 1 行 PowerShell 的 `FullyQualifiedErrorId : NativeCommandError` 包装文本：这是 `Tee-Object` 捕获 hvigor 写到 stderr 的 WARN 时 PowerShell 附加的输出，hvigor 本身退出码 0、无 `hvigor ERROR`/`BUILD FAILED`。
- WARN 主要是历史 `getContext` 废弃、`Function may throw exceptions`、工具链 `--gcc-toolchain` 未使用参数提示与 hvigor 自身 WARN；不是 error，也没有运行独立 `arkts_check`。完整原始日志已归档到 `E:\1\文档\证据\build-r18-release-{unsigned,signed}.raw.log`。

### 4. 离线回归（25 套件）

命令框架（完整脚本见工具记录）：

```powershell
$env:ARKTS_TYPESCRIPT='E:\1\tools\ohos-sdk\windows\26.0.0\ets\build-tools\ets-loader\node_modules\typescript'
& 'E:\1\tools\node-v24.23.0-win-x64\node.exe' 'E:\1\github\tools\audit-round18.cjs'
# ROUND18 passed=21 failed=0 ; exit 0
```

最终一轮 25 套全部 `exit=0`，`TOTAL_SUITES=25 FAILED=0`。摘要见 `证据\regression-r18-summary.log`（3,740 B），新套件完整输出见 `证据\round18-regression-full.log`。

| # | 套件 | exit | 可观察结果 |
| ---: | --- | ---: | --- |
| 1 | test-harmony-audit.cjs | 0 | node:test 汇总 fail 0 |
| 2 | test-tailscale-review.cjs | 0 | node:test 汇总 fail 0 |
| 3 | test-tailscale-boundaries.cjs | 0 | node:test 汇总 fail 0 |
| 4 | test-tailscale-frontend.cjs | 0 | PASS |
| 5 | test-ohos-tls.cjs | 0 | PASS |
| 6 | audit-async.cjs | 0 | 静态巡检输出，total 92 |
| 7 | audit-clashapi.cjs | 0 | OK |
| 8 | audit-config-leak.cjs | 0 | 泄漏 0 / 28 |
| 9 | audit-kernelconfig.cjs | 0 | OK |
| 10 | audit-ovpn-import.cjs | 0 | OK |
| 11 | audit-subscriptions.cjs | 0 | OK |
| 12 | audit-subscription-templates.cjs | 0 | failed=0 |
| 13 | audit-subscription-nodes.cjs | 0 | OK |
| 14 | audit-subscription-round8.cjs | 0 | OK |
| 15 | audit-subscription-round9.cjs | 0 | OK |
| 16 | audit-subscription-edge.cjs | 0 | OK |
| 17 | audit-round10.cjs | 0 | ALL OK |
| 18 | audit-round11.cjs | 0 | ALL OK |
| 19 | audit-round12.cjs | 0 | ALL OK |
| 20 | audit-round13.cjs | 0 | ALL OK |
| 21 | audit-config-nodes.cjs | 0 | PASS |
| 22 | audit-fuzz-round16.cjs | 0 | PASS 98 assertions |
| 23 | audit-round16-ui.cjs | 0 | PASS 14 assertions |
| 24 | audit-round17.cjs | 0 | passed=45 failed=0 |
| 25 | audit-round18.cjs（新增） | 0 | **passed=21 failed=0** |

#### 新套件 21 条覆盖

| 缺陷族 | 条数 | 可观察结果 |
| --- | ---: | --- |
| F18-1 导出/分享 | 3 | 中文/emoji 配置导出成功且内容一致；回退分块短写完整导出 240,025 B；分块失败移除半截目标 |
| F18-2 配置文件名规范化 | 3 | 7 类超长/脏名 ≤80 且两轮保存重载稳定；80 字符重复名改名 ≤80 且稳定；emoji 边界无孤立代理项 |
| F18-3 保留名 | 3 | 共享清单含 `tailscale-terminal`；Index 拒绝 26 个基名的五种大小写/后缀形态；Subscriptions 全部改名且终端偏好哨兵不变 |
| F18-4 导入/日志读取 | 5 | 5 字节短读跨 UTF-8 边界还原；20 MB+1 提前拒绝不读；中文 kernel.log 7 字节短读完整还原；非法 `inbounds` 不写入/不切换；9.4 MB 中文按 8 MB 拒绝 |
| F18-5 traffic 健壮性 | 3 | 异常 connections 不抛错、计数正确；buildConnList 保留有效行与箭头链；5 种坏根重置占位行 |
| F18-6 cleanLogs 记账 | 2 | 占用失败仅报实际释放 150 B / 1 失败；全部成功报 180 B |
| F18-7 safeName 近上限 | 2 | 200 字节替换名不再与字面名碰撞；保留 `.txt`、≤200 字节且二洗稳定 |
| **合计** | **21** | **ROUND18 passed=21 failed=0** |

#### 红灯→绿灯说明

- 测试先真实运行；在修正回归自身测试桩（`ctxDir`/`pushHistory`/`OpenMode`/`TextDecoder` 缺失与一处首跳出站计数期望 2 而非 3）后、未改产品代码前，20 条用例为 **19 失败 / 1 通过（全成功 cleanLogs 对照组）**。失败包括：配置名 90/84 字符与孤立代理项、保留名未改名、短读截断、20 MB 未提前拒绝、畸形连接计数、cleanLogs 虚报 180 B、safeName 碰撞、shareConfigFile 误报、exportFile 只写出 77,777/240,025 B 且失败残留等。
- 修复后新增第 21 条（非法结构导入），最终 21/21 全绿；全部既有 24 套无回归。

### 5. 归档与残余边界

- 持久文档（均写入 `E:\1\文档`）：`sing-box-1.1.2-深度审计-第十八轮.md`、本记录、更新后的 `README-总览.md`（原文件备份在 `C:\Users\1\.qwenworkcn\workspace\2026-12-21\mxttuqd8e6xnbaky\backup-r18\README-总览.md`）、`证据\build-r18-verification.log`、`证据\build-r18-release-unsigned.raw.log`、`证据\build-r18-release-signed.raw.log`、`证据\verify-r18-{unsigned,signed}.log`、`证据\regression-r18-summary.log`、`证据\round18-regression-full.log`。
- 未验证/未运行：`hdc install` / `aa start`、真机签名 Profile 绑定、VPN 授权与联网、实际订阅下载、Tailscale 实网、WARP/OpenVPN/TUN/DNS 握手、系统分享/文件选择器真实 URI、系统后台长时与取消回调。不得把构建/自检/离线回归写成真机全功能验收。

---

<a id="part10"></a>

## 第十部分　构建与验证记录（r19，1.1.3 / versionCode 1000013，release）

- **日期**：2026-12-21（Asia/Shanghai）
- **源码**：`E:\1\github\harmony\Demo`（bundleName `com.singuedene.singbox`，r18 时 versionName `1.1.2` / versionCode `1000012`；**本轮交付前升为 `1.1.3` / `1000013`**，改于 `build-profile.json5` 与 `AppScope/app.json5` 两处，其余版本串已 grep 无残留）
- **工具链**：DevEco Studio `E:\Program Files\Huawei\DevEco Studio`（hvigorw.bat / jbr / 内置 node）；SDK `E:\1\tools\ohos-sdk\windows\26.0.0`（来自 `local.properties`）；hdc `E:\1\tools\ohos-sdk\windows\26.0.0\toolchains\hdc.exe` v3.2.0f；设备 HUAWEI CAS-AL50 · `7NZBB26907001385` · API 26
- **执行通道**：主会话无 shell，构建/安装/截图/文件拉取均通过持有 `harmony` 工具的子代理完成；下文数据均来自该工具的真实输出。

### 1. 工具链问题与处理

`harmony action=build` 的 `resolveHvigorw()` 只查工程根 `hvigorw.bat`、环境变量 `DEVECO_STUDIO_HOME` 与系统盘常见安装目录；本机 DevEco 装在 `E:` 盘，找不到时退回裸 `hvigorw.bat`，cmd 报 `'hvigorw.bat' 不是内部或外部命令`（`doctor` 的 ✓ 是误报）。处理：在工程根新增标准转发脚本 `hvigorw.bat`：

```bat
set "DEVECO_HOME=E:\Program Files\Huawei\DevEco Studio"   (未定义时)
set "DEVECO_SDK_HOME=%DEVECO_HOME%\sdk"
set "JAVA_HOME=%DEVECO_HOME%\jbr"
set "PATH=%JAVA_HOME%\bin;%DEVECO_HOME%\tools\node;%PATH%"
call "%DEVECO_HOME%\tools\hvigor\bin\hvigorw.bat" %*
```

未改任何产品源码。

### 2. 构建经过（全部真实执行）

| 次序 | 版本 | 签名配置 | 命令 | 结果 | 产物 |
| --- | --- | --- | --- | --- | --- |
| 1 | 1.1.2 / 1000012 | `signingConfigs: []` | `harmony build mode=release` | `构建成功（34s），未签名` | `entry-default-unsigned.hap`（r19 源码首次编译通过，含 C++ 三个改动） |
| 2 | 1.1.2 / 1000012 | 临时合入 `build-profile.signed.bak.json5` 的 `signingConfigs` 块（版本字段保持 1000012/1.1.2） | `harmony build mode=release` | `构建成功（21s），已签名` | `entry-default-signed.hap`；构建后 `build-profile.json5` 按原文还原为 `signingConfigs: []`（56 行逐行一致，签名材料未输出） |
| 3 | **1.1.3 / 1000013** | `signingConfigs: []` | `harmony build mode=release` | **`构建成功（18s），未签名`** | `entry-default-unsigned.hap` → 归档为 `E:\1\dist\HarmonyOS-sing-box-1.1.3-unsigned.hap` |

第 3 次构建后的 `pack.info`：`bundleName com.singuedene.singbox`，`version.code 1000013`，`version.name 1.1.3`，`mainAbility EntryAbility`，`apiVersion compatible 26 / target 26`。输出目录内只剩未签名的 `entry-default-unsigned.hap`（1.1.2 的签名产物已被本次构建覆盖/清除）。

### 3. 交付产物（`E:\1\dist`）

| 文件 | 字节数 | 说明 |
| --- | ---: | --- |
| `HarmonyOS-sing-box-1.1.3-unsigned.hap` | **151,474,401** | r19 源码、1.1.3/1000013、release、**未签名**。归档方式：`hdc file send` 从构建输出推到设备 `/data/local/tmp/r19-1113-unsigned.hap`，再 `hdc file recv` 拉回到 dist（hdc 报告 151474401 字节）；再把 dist 文件推回设备另一路径并拉回，字节数仍为 151474401，确认往返一致 |
| `HarmonyOS-sing-box-1.1.3-unsigned.hap.sha256` | — | **待生成**：本会话无 SHA-256 工具（`harmony` 插件也不提供哈希动作）。已备好一键脚本 `E:\1\tools\write-sha256.cmd`（双击）或 `E:\1\tools\write-sha256.ps1`：对 HAP 计算 SHA-256，按 r18 格式（`<大写HEX> *<文件名>`，单行 ASCII）写入同名 `.sha256`，并回读重算校验。手动等价命令：`(Get-FileHash -Algorithm SHA256 E:\1\dist\HarmonyOS-sing-box-1.1.3-unsigned.hap).Hash` |

- **未覆盖任何历史包**：`E:\1\dist` 中 r16-signed、r18-signed、r18-unsigned 及其 `.sha256` 原样保留。
- **未生成 1.1.3 的签名包**：用户要求交付 unsigned。手机上此前装的是 1.1.2/1000012 的签名构建（用于 r19 真机验收），未受影响。

### 4. 真机验证（HUAWEI CAS-AL50 · 7NZBB26907001385 · API 26）

被测对象为第 2 次构建的 **r19 源码签名包（1.1.2/1000012，已签名）**；第 3 次 1.1.3 构建与第 2 次仅版本号与签名差异，**1.1.3 包未上机**（unsigned 真机拒装，见下）。

- **unsigned 包拒装实测**：`hdc install` 未签名 HAP → `error: failed to install bundle. code:9568320 error: no signature file.`（预期；因此 1.1.3 unsigned 也只能供重签后安装）。
- **安装与冷启动**：`harmony deploy` 签名 r19 包 → `安装成功`、`已拉起 Ability。`；前台为仪表页（配置卡 `config / 本地 / 本地配置`，按钮 编辑/分享/＋，Tab 仪表/日志/工具/设置，右下悬浮按钮）；`/data/log/faultlog/faultlogger` 为空；未过滤 hilog 无 FATAL/JS ERROR/jscrash；工具 `app op=query` 误报"未安装"为其解析问题，忽略。
- **VPN 启动**（设备已有授权，未弹授权框）：点悬浮按钮后约 6 s：状态 **已启动**、**节点 249 ms**、调试 内存 245 MB / 堆 16 MB / 协程 39、系统 74%（5.5/7.4 GB）、连接 入站 10 / 出站 2 / 隧道 1、Clash 模式 ✓ Rule。hilog：`com.singuedene.singbox:vpn` pid 64876 存活，`NetsysFwmark: HookSocket ProtectFromVpn`、每 0.5–1 s `NETSTACK … RespCode:200 … daddr:127.0.0.1 dport:9090`（控制 API 正常应答）；仅 `file_api … ret is -2` / `stat.cpp … -2` 既有无害探测告警。截图 `…\dsh-harmony-shots\7NZBB26907001385-2026-12-21T09-15-14.jpeg`。
- **F19-1 回归（回前台轮询停摆）**：`Home` 回桌面停留 ≥25 s → `aa start` 拉回前台 → 间隔 4 s 两次 `ui dump`：

  | 字段 | Dump A | Dump B（4 s 后） |
  | --- | --- | --- |
  | 状态 / 节点 | 已启动 / 249 ms | 已启动 / 249 ms |
  | 上传速率 / 累计 | 0 B/s / 56.3 KB | 38 B/s / 56.4 KB |
  | 下载速率 / 累计 | 516 B/s / 118.1 KB | 662 B/s / 120.1 KB |
  | 内存 | 294 MB | 297 MB |
  | 协程 | 21 | 21 |
  | 系统 | 72% · 5.4/7.4 GB | 72% · 5.3/7.4 GB |
  | 连接 | 入站 0 / 出站 0 / 隧道 1 | 同左 |

  流量累计与内存读数在持续更新，协程未暴涨 → `tick()` 回前台后仍在刷新。回前台前后 10 s hilog 仅 pid 64876 正常行。截图 `…09-16-00.jpeg`。
- **日志页**：切到「日志」Tab，能看到内核日志行（首行若干正常输出）。
- **停止服务**：自动化点击 FAB 两次误触系统 Home 手势；改点运行中状态栏最右的红色停止按钮（约 969,1962）成功——状态栏与「已启动」消失、仪表回到空闲态（配置卡片 + 播放 FAB）、hilog 中 `:vpn` 进程不再输出、无 FATAL/JSERROR；截图 `…09-22-59.jpeg`。最终 VPN 已停止。

### 5. 未完成 / 残留

1. **`HarmonyOS-sing-box-1.1.3-unsigned.hap.sha256` 待宿主生成**（见 §3）：双击 `E:\1\tools\write-sha256.cmd`，或手动 `Get-FileHash` 后按 `<大写HEX> *<文件名>` 写入；生成后把哈希值贴回即可补进本表。
2. `verify-release.ps1` 正式自检未跑（需宿主 PowerShell；`patch-tls.js` 等后置校验在 hvigor 构建链内已执行）。
3. 25 套 Node 离线回归套件未跑（本会话无 node 执行通道）；修改后的测试桩见第十九轮报告 §4。
4. 真机未验项：长时任务取消行为、真实订阅导入解析（base64/`httpupgrade`/`kcp`）、Wi‑Fi↔蜂窝切网后的物理网重抓、WARP MASQUE 注册、本机代理用量查询、Taildrop/Tailscale 实网、混合流量下的采样尖峰。
5. 设备临时文件 `/data/local/tmp/r19-1113-unsigned.hap`、`/data/local/tmp/verify-roundtrip.hap`（各约 144 MB）尝试清理；手机上的 1.1.2 签名测试包不是交付物。

---

<a id="part11"></a>

## 第十一部分　sing-box 1.1.2 r18 真机后台稳定性测试记录（2026-12-21）

- **被测包**：`E:\1\dist\HarmonyOS-sing-box-1.1.2-r18-signed.hap`（152,678,430 B，SHA256 `B5886875F31D471BCA669EE73A209FF6E57BD1A9F35AC127DB412AB17B10795E`）
- **设备**：HUAWEI CAS-AL50，OpenHarmony 7.0.0.111（API 26），hdc 序列号 `7NZBB26907001385`
- **应用**：`com.singuedene.singbox`，versionName `1.1.2` / versionCode `1000012`；由 1.1.1 覆盖升级安装（`hdc install -r`），保留原测试数据与既有 VPN 授权
- **测试时间**：设备本地时间约 `15:16:04 ～ 15:24:49`（Asia/Shanghai），后台保持与多应用切换主观察窗口约 6 分 30 秒
- **结论**：**通过本轮抽样验收**。sing-box 主进程与 VPN 扩展全程为同一对 PID、始终处于后台，未观察到崩溃、被系统杀掉、自动重启或 VPN 断连；返回前台后仪表显示“已启动”、节点延迟与实时流量正常、隧道数 1，状态栏 VPN 图标保留。详见“范围与限制”，本结果不等同于所有场景或长时老化验收。

### 1. 测试方法

1. 安装 r18 signed 包，打开应用并启动 VPN，确认：
   - 主进程 `com.singuedene.singbox` PID `5113`（`ps` 启动时间 13:57:17），`oom_score_adj=200`
   - VPN 扩展 `com.singuedene.singbox:vpn` PID `11310`（`ps` 启动时间 14:09:51），`oom_score_adj=500`
   - 仪表显示已启动、隧道 1、节点延迟正常；状态栏出现 VPN 图标。
2. 依次前台打开 4 个其他应用并保留在最近任务：
   - Chrome：`com.android.chrome:entry:com.google.android.apps.chrome.Main`
   - Google：`com.google.android.googlequicksearchbox:entry:com.google.android.googlequicksearchbox.SearchActivity`
   - 出境易：`com.easy.abroad:entry:com.easy.abroad.activities.MainActivity`
   - Cloudflare One：`com.cloudflare.cloudflareoneagent:entry:com.cloudflare.app.presentation.main.MainActivity`
3. 每轮按上述顺序依次切到前台，每个应用停留约 20 秒；通过 `aa dump -l` 核实真实前台应用与 sing-box mission 状态，通过 `ps -ef`、`/proc/<pid>/status`、`/proc/<pid>/oom_score_adj` 记录 PID、RSS、线程数与 OOM 优先级。共执行：
   - 第 2 轮（15:18:34 ～ 15:19:41）：Chrome → Google → 出境易 → Cloudflare One
   - 第 3 轮（15:20:11 ～ 15:21:17）：Chrome → Google → 出境易 → Cloudflare One
   - 第 4 轮（15:22:28 起）：按 Home 回到桌面，停留 60 秒后快照；随后 `aa dump -l` 核实 5 个任务（sing-box + 4 应用）全部为 `BACKGROUND`
4. 后台期间 Chrome 实际经 VPN 加载 `https://example.com` 成功（截图证据见工作区 `device-r18\chrome-example.jpeg`）。
5. 返回 sing-box 前台，核对仪表状态、流量、连接数、状态栏 VPN 图标，并做工具页 STUN 连通性测试；随后采集 `hilog -x` 做崩溃/杀进程关键字扫描。

> 工具说明：第 1 轮（15:16 ～ 15:17:54）监控脚本有两个宿主机解析问题：设备无 `awk` 导致 RSS/线程字段未采到；前台应用解析误匹配 `app state #FOREGROUND`、且 Cloudflare One 不能由 `aa start` 直达（`Error Code:10103001 Application visibility check failed`）。这两个问题属于测试脚本问题，不是被测应用问题；修正脚本（改用 PowerShell 正则解析 `/proc`、仅匹配 `^\s+state #FOREGROUND`、Cloudflare One 改走 Home + 桌面图标点击）后第 2～4 轮数据完整。第 1 轮有效观测为：sing-box `BACKGROUND`、PID `5113/11310`、`oom_score_adj=200/500` 未变。

### 2. 后台监控结果

#### 2.1 第 2 轮（15:18:34 ～ 15:19:41）

| 前台应用 | sing-box 状态 | 主进程 PID / RSS(KB) / 线程 / oom | VPN 扩展 PID / RSS(KB) / 线程 / oom |
| --- | --- | --- | --- |
| Chrome | BACKGROUND | 5113 / 121,536 / 32 / 200 | 11310 / 191,208 / 39 / 500 |
| Google | BACKGROUND | 5113 / 121,596 / 31 / 200 | 11310 / 191,384 / 39 / 500 |
| 出境易 | BACKGROUND | 5113 / 121,684 / 31 / 200 | 11310 / 191,760 / 39 / 500 |
| Cloudflare One | BACKGROUND | 5113 / 121,772 / 30 / 200 | 11310 / 192,000 / 39 / 500 |

#### 2.2 第 3 轮（15:20:11 ～ 15:21:17）

| 前台应用 | sing-box 状态 | 主进程 PID / RSS(KB) / 线程 / oom | VPN 扩展 PID / RSS(KB) / 线程 / oom |
| --- | --- | --- | --- |
| Chrome | BACKGROUND | 5113 / 121,884 / 31 / 200 | 11310 / 189,704 / 38 / 500 |
| Google | BACKGROUND | 5113 / 121,996 / 31 / 200 | 11310 / 190,120 / 39 / 500 |
| 出境易 | BACKGROUND | 5113 / 122,044 / 31 / 200 | 11310 / 189,428 / 39 / 500 |
| Cloudflare One | BACKGROUND | 5113 / 125,252 / 32 / 200 | 11310 / 189,808 / 39 / 500 |

#### 2.3 第 4 轮：桌面停留 60 秒（15:22:28 快照）

| 前台 | sing-box 状态 | 主进程 PID / RSS(KB) / 线程 / oom | VPN 扩展 PID / RSS(KB) / 线程 / oom |
| --- | --- | --- | --- |
| 桌面（Home） | BACKGROUND | 5113 / 125,608 / 33 / 200 | 11310 / 189,044 / 40 / 500 |

- 60 秒后 `aa dump -l` 核实：Mission `#6779`（sing-box）、`#6780`（Chrome）、`#6781`（Google）、`#6783`（出境易）、`#6785`（Cloudflare One）的 `state` 与 `app state` 均为 `BACKGROUND`，无任务丢失或重建。
- 后台 RSS 对比第 2 轮开始到第 4 轮结束：主进程 `121,536 → 125,608 KB`（+4,072 KB，约 +3.3%）；VPN 扩展 `191,208 → 189,044 KB`（-2,164 KB）；线程数主进程 30～33、扩展 38～40，在正常波动范围，未见持续单调上涨。

### 3. 日志核查（崩溃 / 被杀 / LMK）

采集两份系统日志（原始文件已归档到 `证据/device-r18/`）：

| 文件 | 总行数 | 实际保留时间窗 | 应用相关行 | 崩溃/杀进程关键字命中 |
| --- | ---: | --- | ---: | ---: |
| `hilog-background.log`（15:22:50 采集） | 8,658 | `15:20:34.396 ～ 15:22:49.637`（8,638 行；另 20 行为更早残留） | 219 | 0 |
| `hilog-after-return.log`（15:24:00 采集） | 8,251 | `15:22:59.558 ～ 15:23:59.603`（8,231 行；另 20 行为更早残留） | 468 | 0 |

- 关键字覆盖：`FATAL EXCEPTION`、`JSERROR`、`JSCRASH`、`SIGSEGV`、`SIGABRT`、`CPPCRASH`、`APP_FREEZE`、`LowMemoryKill`、`lowmemorykill`、`lmk`、`out of memory`、`ANR in`、`Process com.singuedene.singbox...died`、`kill(ed) ... singbox` 等，保留窗口内均 0 命中（全文件同样 0 命中）。
- **日志覆盖限制**：`hilog -r` 后单条 `NETSTACK` 统计日志较密，环形缓冲在采集时只保留最近约 1～2.5 分钟，因此 `15:16:04 ～ 15:20:33` 的系统日志未留在快照中；该时段由每应用约 20 秒一次的 `ps` + `aa dump -l` 采样覆盖（PID 未变、状态为 BACKGROUND）。因此“无崩溃/无杀进程”的结论由 **PID 连续性 + 任务状态 + 前台恢复状态 + 保留窗口日志 0 命中**共同支持，而不是全时段系统日志逐行覆盖。
- 应用相关日志内容正常：`NetsysFwmark: HookSocket ProtectFromVpn` 周期出现；`NETSTACK` 统计请求 `RespCode:200`、目标 `127.0.0.1:9090`、`reuse:1`、`errCode:0` 周期性输出（例如 15:22:35 ～ 15:22:48 多次 `total:1.8～5.3s` 的 200 响应）；15:22:14 出现一次 `ArkCompiler: [gc] IdleGCTrigger: trigger full gc`（空闲 GC，非崩溃）。
- 伴随日志噪声：VPN 扩展周期输出 `file_api: [read_text.cpp:184->Sync] Failed to open file by ret: -2`（约 1 次/秒）及偶发 `stat.cpp:91 ... ret is -2`，为轮询文件不存在时的读取告警，未伴随功能异常、隧道中断或进程退出。本轮未修改该日志噪声。

### 4. 返回前台与连通性验证

1. 15:23 左右 `aa start -a EntryAbility -b com.singuedene.singbox` 返回前台：
   - 仪表：**已启动**、**节点 271 ms**、上传 1.7 MB / 下载 4.9 MB、调试内存 312 MB / 堆 14 MB / 协程 29、入站 5 / 出站 2 / 隧道 1、内核 ↑106K ↓513K、Rule 模式选中；状态栏 VPN 图标在位。
   - `ps`：主进程仍为 PID `5113`（累计 CPU 4 秒），VPN 扩展仍为 PID `11310`（累计 CPU 23 秒），无重启。
2. 工具页 STUN 测试正常返回结果（延迟 178 ms）；按隐私要求未归档公网地址/映射端口原文，且该项仅作连通性检查，不单独作为代理出口验证。
3. 随后在页面间切换并返回仪表（15:24:49 最终快照）：
   - 已启动、节点 271 ms；上传 1.7 MB / 下载 5.0 MB；调试内存 343 MB / 堆 16 MB / 协程 25；入站 3 / 出站 2 / 隧道 1；状态栏 VPN 与 Wi-Fi 图标正常，无错误/断线提示；`ps` PID 仍为 `5113/11310`（累计 CPU 6 秒 / 25 秒）。
   - 内存读数从 312 MB 到 343 MB 的变化发生在返回前台并进行 STUN/页面切换期间，属于前台 UI 与测试操作后的读数变化，不是后台阶段持续上涨（后台阶段主进程 RSS +4 MB、扩展 RSS -2 MB）。
4. 截图证据：
   - `证据/device-r18/bg-return.jpeg`：后台返回仪表
   - `证据/device-r18/final-dashboard3.jpeg`：最终仪表状态
   - 布局 JSON：`bg-return.json`、`final-dashboard3.json`

### 5. 结论与范围限制

- **结论**：r18 signed release 在本轮约 6.5 分钟观察窗口内，先后台运行于 4 个其他应用（Chrome、Google、出境易、Cloudflare One）之后，未发生崩溃、未被系统杀掉、未自动重启，VPN 隧道保持 1 条可用；返回前台后状态、流量、连接与节点延迟均正常，满足“后台 3～4 个其他软件运行时不被杀/不崩溃”的抽样验收。
- **范围限制**：
  - 单台设备、单次安装、单轮约 6.5 分钟抽样，4 个应用为日常类应用，未覆盖大型游戏、视频录制、长时息屏/省电冻结、内存压力注入、数小时老化等场景。
  - 系统日志窗口因环形缓冲未覆盖 15:16:04 ～ 15:20:33，但该时段有 20 秒级进程/任务采样，PID 未变。
  - STUN 工具页测试仅作连通性检查；本报告不将公网 IP 或节点信息写入文档。
  - 本轮未改动产品源码；仅新增监控脚本与归档文档。

### 6. 证据文件索引

目录：`E:\1\文档\证据\device-r18\`

| 文件 | 大小(B) | SHA256 |
| --- | ---: | --- |
| `background-test-monitor.log` | 4,221 | `76BA7DD24BDFAAD156E112F354E9B96724C9C7194EB57A722E9ADBC65A6A8621` |
| `bg-monitor.ps1` | 3,641 | `6752192BEE80AB6146FAC5D163C67BFF3EEF600D4F7108142148DA4BCB97389E` |
| `hilog-background.log` | 1,316,701 | `BF30952AF2C323257A1EC1DFC9B5115E097C8AFE2F3B124889831E34E8CA3DC7` |
| `hilog-after-return.log` | 1,273,187 | `E8F41F24358578B2C255D5B47FABDFECB72800F9A88E483EF4A966D9F74C2A7D` |
| `bg-return.jpeg` | 209,143 | `6591DE749087EA61E7B1AD4CB191D2D34D04387282021E62540337798E7600C7` |
| `bg-return.json` | 163,958 | `66DCBA0E877932E693050222F1095D61B3E92C1581633AD7588829961E611239` |
| `final-dashboard3.jpeg` | 207,223 | `185ABB93BE8D3852467E0390613236275A38CA46F175BBC788B123B5A31453FE` |
| `final-dashboard3.json` | 164,308 | `AA8E2DDBFD18D4FEC5A3BB3D76371988F132C4AFEF7217239F5D5DC07F6439CD` |

原始工作副本：`C:\Users\1\.qwenworkcn\workspace\2026-12-21\mxttuqd8e6xnbaky\device-r18\`（含 `chrome-example.jpeg`、`ui.cjs`、`parse-layout.cjs` 及测试过程布局/截图）。
