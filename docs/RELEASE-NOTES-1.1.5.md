# HarmonyOS sing-box 客户端本会话详细技术记录

**记录日期：** 2026-12-28（Asia/Shanghai）  
**记录范围：** 从“节点/策略组详情已安装”的基线开始，扩展到全应用界面信息优化、停止服务与网络恢复验证、Wi-Fi 与蜂窝运营商网络复核，直到本记录生成。  
**说明：** 本文依据本会话实际工具输出、最终源码状态、构建日志、真机截图和网络探测结果整理。公网 IP、映射端口和时延是当次实测值，会随网络会话变化。文中不记录密码、UUID、PSK 等敏感值。

<!-- pagebreak -->

## 目录

1. 最终结论与交接状态
2. 会话目标、用户反馈与需求演进
3. 环境、设备与关键路径
4. 内核与基础功能改动
5. 其它界面信息优化
6. 停止服务与网络清理机制
7. 网络恢复与运营商出口复核
8. 构建、签名、安装与制品版本
9. 仓库最终变更
10. 问题、排错过程与经验
11. 证据附件索引
12. 未完成事项与后续建议

---

## 1. 最终结论与交接状态

| 项目 | 最终状态/记录 |
|---|---|
| 应用 | `com.singedene.singbox`，版本 `1.1.20` / 版本号 `1000030` |
| 最终安装包 | `E:\1\dist\HarmonyOS-sing-box-1.1.20-beta6-official-naive-dual-node-details-debug-signed.hap` |
| 最终安装包大小 | `138482653` 字节 |
| 最终安装包 SHA256 | `7b0d0822e0c5948332be7b72c32787e26d736bbf293302f848f16909e32aa45e` |
| 构建模式 | Hvigor `release` 模式，自动调试签名（文件名含 `debug-signed`） |
| 最终内核 | 官方 `sing-box 1.15.0-beta.6`（含 Naive）、reF1nd `1.15.0-beta.6-reF1nd.1` |
| 设备 | nova 16 SE，HDC 序列号 `7NZBB26907001385` |
| 服务状态（网络验证时） | **已停止**：`vpn-state.json` 为 `phase: stopped`、`kernel: 0`，对应状态时间 12:30 左右 |
| VPN 状态（网络验证时） | 无 VPN 扩展进程、无 `vpn-tun` 网卡、路由中没有 VPN 路由 |
| 网络（网络验证时） | 用户关闭 Wi-Fi 后，使用蜂窝接口 `rmnet0`；原始运营商出口为中国联通 `AS17622` |
| 公网探测（网络验证时，蜂窝） | `112.96.1.1:11111`，经 `stun.cloudflare.com:3478`，时延 `198 ms` |
| 设备状态（文档完成末次复核，12:41:51） | 服务在验证结束后再次处于 `running`：`kernel: 2`、`restarts: 0`，`since` 为 12:41:16；存在 `:vpn` 扩展进程与 `vpn-tun`，路由中出现 `vpn-tun`。Wi-Fi 仍关闭、`rmnet0` 仍在线。文档整理过程没有启动或停止服务，无法从只读检查确定触发者。 |
| 最终仓库状态 | 有未提交改动；`build-profile.json5` 的本地签名配置已还原 |
| 持久目标 | `goal-47c36be3-b8f0-4b78-91a0-984506b571c9`，状态 `complete`，修订号 `2` |

**结论：**

- 本会话把信息优化范围从“策略组/节点详情”扩大到了工具页、设置页和日志页，并保留了此前已完成的节点/策略组详情与 Naive 官方内核能力。
- 最终服务通过设置页底部的红色停止按钮关闭；关闭后 VPN 网卡和 VPN 进程均消失，系统网络恢复。
- 关闭服务后的 Wi-Fi 网络出口为中国电信 `AS4134 CHINANET`；关闭 Wi-Fi 后的蜂窝出口为中国联通 `AS17622`，两者均不是 sing-box 节点出口。
- **状态更新提醒：** 文档完成前的末次只读复核发现设备侧服务已再次处于 `running`，`:vpn` 进程和 `vpn-tun` 已恢复；该变化不是本文档整理过程触发的。第 7 节的网络验证结论对应停止服务时的测试窗口，不代表文档交付瞬间仍为停止状态。
- 最终 HAP 已成功安装到手机并完成真机回归。源码改动尚未提交 Git。

> 重要：最终 HAP 文件名沿用了 `...dual-node-details...`，但内容已经包含本轮的工具栏、设置、日志等广义界面优化，不能仅凭文件名判断功能范围。

![策略组总览，最终阶段截图](证据附件/singbox-policy-groups-20261228.png)

---

## 2. 会话目标、用户反馈与需求演进

### 2.1 用户原始关注点

会话开头聚焦“详细信息”，最初围绕策略组和节点详情展开：希望策略组卡片、节点行和节点详情不仅显示名称，还能展示类型、状态、延迟、协议配置、测速历史等。

本会话中与需求方向直接相关的用户原话：

> “开始检查哪个，需要添加详细信息”

> “开始检查哪个，需要添加详细信息。不是只有策略组，节点信息........”

> “我想说 的是，其它信息，明白我的意思了吗？你眼里只有策略组？节点信息？”

在助手询问“其它信息”具体指什么后，用户选择了：

> “不仅是详情，还要优化其它界面信息”

这一反馈明确纠正了方向：不能只继续扩写节点字段，还要检查整个应用的信息展示。

### 2.2 需求拆分与落实

| 阶段 | 理解 | 落实结果 |
|---|---|---|
| 节点/策略组详细信息 | 各类节点不能只显示通用字段 | 补协议专属字段、策略组运行参数、测速历史与统计、详情内操作 |
| 其它界面信息 | 工具页、设置页、日志页等也需要让信息更清楚 | 工具每行增加说明与真实可用状态；设置增加动态摘要和说明；日志增加级别统计、筛选和更长正文 |
| 停止服务后的网络 | 关闭服务后不能残留代理或 VPN 网络 | 核查并实测停止链路、VPN 网卡、进程和路由 |
| 运营商网络复核 | 确认关闭 Wi-Fi 后是否走手机 SIM 卡原始运营商 | 在 Wi-Fi 与蜂窝两种状态下分别用 STUN 和公网 ASN 查询验证 |
| 文档整理 | 把本会话所有详细信息存档 | 生成本 Markdown 报告、Word 版本和 15 个证据附件 |

### 2.3 后续追加要求

> “最后设置关闭服务，就自动清理网络代理，恢复原来的网络设置。”

> “再一次检查，关闭服务，网络是否是原来的运营商网络，而不是...”

> “已关闭WiFi网络，可以测试了”

> “开始整理本会话所有详细信息，保存在E:\1\文档”

### 2.4 目标管理

- 持久目标 ID：`goal-47c36be3-b8f0-4b78-91a0-984506b571c9`
- 目标：全面审计并优化 HarmonyOS sing-box 应用中策略组/节点之外的界面信息展示，覆盖仪表盘卡片、日志、工具、设置及其子页面，补齐有价值的详细信息与可点击入口，构建安装并在真机验证。
- 目标完成时状态：`complete`，修订号 `2`。
- 会话待办最终状态：逐页采集、实现优化、构建安装回归三项均完成。

---

## 3. 环境、设备与关键路径

### 3.1 主机与工具

| 项目 | 路径/值 |
|---|---|
| 工作目录 | `E:\1` |
| 源码仓库 | `E:\1\github` |
| 仓库分支 / 基线 HEAD | `main` / `db215449c5161ea8377bc4ee6fd05053ce769b3f` |
| 实际构建工程 | `E:\1\github\harmony\Demo` |
| HDC | `E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe` |
| DevEco Studio | `E:\Program Files\Huawei\DevEco Studio` |
| Hvigor 入口 | `DevEco Studio\tools\hvigor\bin\hvigorw.js` |
| DevEco Node | `DevEco Studio\tools\node\node.exe` |
| DevEco CLI | `E:\1\tools\deveco-cli\devecocli.cmd` |
| LLD 23 | `E:\1\tools\lld-23\ld.lld.exe` |
| Node（回归脚本） | `E:\1\tools\node-v24.23.0-win-x64\node.exe` |
| 回归用 TypeScript | `DevEco Studio\tools\arktsdoc\node_modules\typescript` |
| 记录用 Python | `C:\Users\1\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\python\python.exe` |
| 文档生成环境 | 会话内置 Python 依赖：`python-docx 1.2.0` 等 |

### 3.2 手机与应用

| 项目 | 值 |
|---|---|
| 设备 | nova 16 SE |
| HDC 序列号 | `7NZBB26907001385` |
| 应用包名 | `com.singedene.singbox` |
| 入口 Ability | `EntryAbility` |
| 应用数据根目录（设备） | `/data/app/el2/100/base/com.singedene.singbox/haps/entry/files` |
| 官方内核工作目录 | 上述目录下 `official/` |
| 运行状态文件 | `official/vpn-state.json` |
| 活动配置 | `official/vpn-active.json` |
| Clash 代理快照 | `official/proxies.json` |
| 用户配置 | 数据根目录中的 `配置 1.json` |
| 备份配置（添加 Naive 前） | `E:\1\backup\singbox-config-pre-naive-fix-20261228.json` |
| 备份配置（不含 Naive） | `E:\1\backup\singbox-config-without-naive-20261228.json` |
| 旧内核库备份 | `E:\1\backup\kernels-20261221-pre-beta6` |

> 设备路径中的 `official/` 是本机官方内核目录；reF1nd 内核目录与官方目录分离。停止后验证的是最终激活的官方内核工作目录。

### 3.3 常用 HDC 命令

```powershell
$hdc = 'E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe'
$serial = '7NZBB26907001385'

# 安装并启动
& $hdc -t $serial install -r '<signed.hap>'
& $hdc -t $serial shell aa start -a EntryAbility -b com.singedene.singbox

# 状态与网络
& $hdc -t $serial shell "cat /data/app/el2/100/base/com.singedene.singbox/haps/entry/files/official/vpn-state.json; ps -ef | grep -i singbox | grep -v grep"
& $hdc -t $serial shell "ifconfig -a; echo '=== ROUTE ==='; cat /proc/net/route"

# UI 布局与截图
& $hdc -t $serial shell "uitest dumpLayout -p /data/local/tmp/name.json"
& $hdc -t $serial file recv /data/local/tmp/name.json '<本地路径>'
& $hdc -t $serial shell "uitest screenCap -p /data/local/tmp/name.png"
& $hdc -t $serial file recv /data/local/tmp/name.png '<本地路径>'
```

设备 UI 坐标空间为 `1128 × 2444`。底部四个标签中心大致在 x=159/429/699/969、y≈2277；弹层和不同页面会改变控件位置，因此稳定流程应优先从布局树动态读取文本或 clickable 节点的 bounds，再计算点击中心。

---

## 4. 内核与基础功能改动

### 4.1 官方 Naive 内核（已保留，不可回退）

本会话前序阶段已完成官方内核的 Naive 支持，并作为后续所有构建的基础保留。

- 官方 sing-box 源码目录：`E:\1\src\sing-box-1.15.0-beta.6`
- 构建标签：`with_naive_outbound,with_musl`
- 修复内容：WARP-MASQUE 的 HTTP/2 helper、OHOS 依赖补丁、Naive/Cronet 链接适配。
- reF1nd 内核库仍保留，支持订阅；官方内核使用 Naive。

关键构建配置位于 `E:\1\github\harmony\Demo\entry\src\main\cpp\CMakeLists.txt`：

- 显式导入静态库 `libcronet_arm64_musl.a`，使 `kernel_official` 能解析 `with_naive_outbound` 符号。
- Cronet 静态库使用 CREL 压缩重定位，OHOS 自带 LLD 15 无法处理，必须通过 `SB_CRONET_LLD` 缓存项指定 LLD 23：`E:/1/tools/lld-23/ld.lld.exe`。
- `kernel_official` 目标加入 `cronet_compat.cpp`，链接 `cronet` 并附加 `--ld-path=${SB_CRONET_LLD}`。
- `cronet_compat.cpp` 是未跟踪（untracked）的新文件，约 1.1 KB，提供 `posix_close`、`__res_state` 等兼容符号。

项目库文件位于 `entry/libs/arm64-v8a`：

| 文件 | 用途 |
|---|---|
| `libsbbridge.a` | reF1nd `1.15.0-beta.6-reF1nd.1` |
| `libsbbridge_official.a` | 官方 `1.15.0-beta.6`（Naive 构建） |
| `libcronet_arm64_musl.a` | 官方内核 Naive/Cronet 依赖 |

**风险提示：** 后续构建不能移除 `libcronet_arm64_musl.a`、`cronet_compat.cpp`、`libsbbridge_official.a` 或 LLD 23 路径，否则会丢失官方内核 Naive 能力或在链接阶段失败。

### 4.2 Clash API 数据模型与测速历史

修改文件：`E:\1\github\harmony\Demo\entry\src\main\ets\common\ClashApi.ets`

- 新增 `ProxyHistoryPoint`（`time`、`delay`）。
- `ProxyEntry` 新增 `udp: boolean` 与 `history: ProxyHistoryPoint[]`。
- `parseProxies` 对 `udp`、`history` 做类型防御，忽略 null/数字等异常 history 项。
- 单次解析 history 最多保留 20 条。
- sing-box 的 `/proxies` 每次只返回最新一条记录，因此界面通过 `mergeDelayHistory` / `mergeProxyHistory` 在多轮快照之间按 `time + delay` 去重累计，最多保留 20 条。这样详情页的“最少/平均/最高/次数”与历史序列是真实的多次测速结果，而不是单次快照。

回归脚本 `E:\1\github\tools\audit-clashapi.cjs` 同步增加 `udp` 与 `history` 断言，并更新解析期望。最终执行结果为退出码 0，`parseDelayResponse` 10/10 通过，`parseProxies` 的顶层异常值、坏条目、`udp`/`history` 等用例均通过。

### 4.3 策略组与节点详情

核心文件：`E:\1\github\harmony\Demo\entry\src\main\ets\pages\Index.ets`

#### 4.3.1 策略组总览卡片与成员列表

- 总览卡片显示策略类型 badge（手动选择、自动测速、故障转移等）。
- 显示成员数量、当前指向节点、当前延迟。
- 保留进入箭头；点击进入成员列表。
- 策略组成员列表明确标识协议类型、“节点/策略组”、“点击查看详情”。
- 嵌套策略组可点击打开详情，并通过“进入该策略组”继续下钻。
- 多选测速模式下节点行仍可勾选，同时提供 `ⓘ` 详情入口，避免破坏批量测速。

#### 4.3.2 节点详情面板

`NodeDetailPanel` 展示：

- 顶部：节点名称、协议、当前延迟、测试延迟按钮、设为当前节点按钮（仅手动组）、进入策略组按钮（仅策略组）。
- 基本信息：类型、当前状态、延迟质量、UDP 中继支持、服务器地址与端口、TLS/SNI/uTLS/Reality/ALPN、传输、参数、所属策略组。
- 测速历史：最近记录序列、最低/平均/最高/次数。
- 协议/策略组动态字段：`NodeDetailField[]` + `@State detailFields`，用 `ForEach` 渲染，key 使用 `label + '=' + value`，避免字段值变化后视图冻结。
- 敏感信息排除：不展示密码、UUID、PSK、私钥等敏感项。

#### 4.3.3 动态字段覆盖

| 类型 | 补充展示的字段 |
|---|---|
| URLTest / Fallback / LoadBalance | 测试地址、测试间隔、容差、空闲超时 |
| Selector | 默认选择 |
| Shadowsocks | 加密方式 `method` |
| ShadowTLS / Snell | 版本（如 Snell v4） |
| Hysteria | 上行/下行带宽 |
| TUIC | 拥塞控制 `congestion_control` |
| VMess | `security`、`alter_id` |
| VLESS | `encryption` |
| 链式/前置类型 | `detour`（前置出站）、`dialer-proxy`（拨号代理） |
| WebSocket / HTTP 传输 | Host、User-Agent 请求头（只显示这两类非敏感头） |

#### 4.3.4 互动行为

- 点击“测试延迟”后，顶部延迟、延迟质量、最近记录、统计四处同步刷新。
- 自动测速/自动稳定等 URLTest 自动组不显示“设为当前节点”，并提示“这是一个策略组，可进入查看它的成员”以及自动组不能手动指定的说明。
- 返回层级：节点详情 → 当前策略组成员列表 → 上级策略组 → 策略组总览 → 关闭并回到仪表盘。顶部“返回”和系统返回键都走 `backToGroupParent()` 与 `groupHistory`。
- 通过 `groupHistory` 记录进入嵌套策略组前的父组，避免直接丢失层级。

#### 4.3.5 真机验证结果

| 验证对象 | 真机结果 |
|---|---|
| VLESS JP 节点 | `ws · path / · Host xn--...`，服务器、TLS、uTLS 均显示 |
| Shadowsocks | 显示 `2022-blake3-aes-128-gcm` |
| ShadowTLS（包装器） | 显示加密方式与 `前置出站 🐟 ShadowTLS-底层` |
| Hysteria | 显示 `↑100 Mbps · ↓100 Mbps` |
| TUIC | 显示拥塞控制 `cubic` |
| Snell | 显示 Snell v4 |
| VMess | 显示 `security auto`、`Alter ID 0` |
| Hysteria2 / Naive / AnyTLS / Trojan | 服务器、TLS/SNI/ALPN、UDP 支持等均显示 |
| 嵌套 URLTest 策略组 | 类型自动测速、19 个成员、当前指向、测试地址、间隔 `3m0s`、容差 `30 ms`、空闲超时 `20m0s`、累计历史 |
| 测速历史 | 连续测试后显示 `535 ms → 300 ms → 549 ms`，统计 `最低 300 ms · 平均 461 ms · 最高 549 ms · 共 3 次` |
| 返回逻辑 | 详情 → 成员列表 → 上级组 → 总览 → 仪表盘逐层通过 |

![节点详情：测速历史与统计](证据附件/singbox-node-detail-final-20261228.png)

![自动测速策略组运行参数详情](证据附件/singbox-group-urltest-detail-20261228.png)

---

## 5. 其它界面信息优化

用户明确要求“不仅是详情，还要优化其它界面信息”后，对仪表盘、工具、日志、设置做了逐页审计。审计结论是仪表盘已有信息较完整；工具页、设置页、日志页存在明显信息缺口与误导风险，因此重点补齐这三处。

### 5.1 工具页

文件：`Index.ets`，`ToolsPage()`、`WarpToolRow()`、`ToolRowAction()`。

原状：工具行只显示图标、名称和箭头，用户无法在进入前知道用途，也无法区分“已有功能”和“仅占位/偏好”。

新实现：

- `ToolRowAction` 布局改为图标 + 两行信息（名称/状态 badge、说明）+ 箭头，最小高度 68。
- `WarpToolRow` 保留 WARP/MASQUE 动态状态（运行中/未连通/启动中/已停止），增加说明行，最小高度 70。
- 说明只陈述真实能力，未接入功能不再伪装成可使用。

| 分类 | 工具 | 页面显示说明 | 状态标签 |
|---|---|---|---|
| 网络 | 网络质量 | 测试延迟、抖动、下载速度与 HTTP/3 能力 | 无 |
| 网络 | STUN 测试 | 探测公网出口地址与 NAT 映射行为 | 无 |
| 网络 | WARP 一键出站 | Cloudflare WARP / MASQUE 出站与连通性 | 动态状态行 |
| 调试 | 崩溃报告 | 查看最近 20 条 JS / C++ 崩溃记录 | `可用` |
| 调试 | 内存不足报告 | 当前版本尚未接入低内存报告采集 | `暂未接入` |
| 调试 | 内存详情 | 实时查看系统、内核与应用内存占用 | `实时` |
| 调试 | 电源报告 | 当前版本仅保存电源报告偏好，不生成报告 | `暂未接入` |

真机验证（停止服务状态下）：

- 7 个工具行全部显示说明。
- `崩溃报告` 显示 `可用`，`内存详情` 显示 `实时`，二者使用强调色。
- `内存不足报告` 与 `电源报告` 显示 `暂未接入`，描述明确说明不采集/不生成。
- 原有图标、点击入口和分组布局保留。

![工具页：用途说明与真实状态标签](证据附件/singbox-tools-info-20261228.png)

### 5.2 设置页

文件：`Index.ets`，`SettingsPage()`、`SettingRow()`、`LinkRow()`、`refreshSettingsSummary()`、`loadAppVersion()`。

原状：设置页只有“应用、核心、服务、配置覆盖、远程控制、特权增强”等分类标题，用户必须逐页点开才知道当前版本、内核版本、服务状态和哪些功能仅保存偏好。

新实现：

- `SettingRow(img, label, action, desc='')`：图标 + 标题/动态摘要 + 说明 + 箭头，最小高度 68。
- `LinkRow(img, label, url, desc='')`：文档、源代码、赞助增加说明，最小高度 64。
- 新增 `refreshSettingsSummary()`：在底部标签切到“设置”（index=3）时调用 `loadAppVersion()` 并通过 `this.kb().sbVersion()` 刷新 `coreVersion`。
- 设置页动态摘要：

| 设置行 | 动态摘要 | 说明文字 |
|---|---|---|
| 应用 | `v1.1.20` | 版本、缓存、通知与更新偏好 |
| 核心 | `官方 1.15.0-beta.6` 或 `reF1nd <版本>` | 内核切换、核心版本与工作目录 |
| 服务 | `VPN 运行中` / `运行中` / `未启动` | 服务模式、VPN 状态、节点延迟与绕过选项 |
| 配置覆盖 | `仅偏好` | 自动重定向与分应用代理（当前仅保存偏好） |
| 远程控制 | `未接入` 或 `N 个记录` | 保存远程 Clash API 记录（控制协议尚未接入） |
| 特权增强 | `部分可用` | VPN 检测；HarmonyOS 无 ROOT / LSPosed 增强 |
| 关于 | 无动态摘要 | 文档：sing-box 官方中文文档；源代码：GitHub 开源仓库；赞助：支持上游项目开发 |

真机结果：

- 停止状态：应用 `v1.1.20`、核心 `官方 1.15.0-beta.6`、服务 `未启动`、配置覆盖 `仅偏好`、远程控制 `未接入`、特权增强 `部分可用`。
- 运行状态：服务摘要正确变为 `VPN 运行中`。
- 停止后重新查看：服务摘要回到 `未启动`，没有缓存旧运行状态。
- 说明文字存在截断时保留省略号；内容与页面实际能力一致。

![设置页最终停止状态](证据附件/singbox-settings-info-20261228.png)

![设置页运行状态摘要](证据附件/singbox-settings-running-20261228.png)

### 5.3 日志页

文件：`Index.ets`，`LogsPage()`、`rebuildLogLines()`、`compactLog()`、`LogSummaryChip()`、`logSummaryCount()`、`logSummaryColor()`。

原状：日志有搜索、暂停刷新、菜单、隐藏测速、跟随、行点击详情，但只有“当前可见 / 总行数”和更新时间，缺 ERROR/WARN 概览；单行被压到 56 字符并再按一行显示，长错误严重截断。

新实现：

- 新增状态：`logAllLevelCount`、`logErrorCount`、`logWarnCount`。
- `rebuildLogLines()` 在隐藏测速之后、级别/查询过滤之前统计：
  - `logAllLevelCount`：当前非测速日志的“全部级别”数量；
  - `logErrorCount`：`lineLevel === 4` 的错误数量；
  - `logWarnCount`：`lineLevel >= 3` 的警告及以上数量。
- 这三个数量不受当前级别筛选与搜索词影响；切到“错误”后仍能看到警告及以上和全部数量。顶部“当前可见 / 总行数”仍保留原语义。
- 新增 `LogSummaryChip(label, level)` 三个概览 chip：`全部`、`警告及以上`、`错误`。点击设置或取消级别筛选；再次点击已选中的非“全部”chip 会回到全部。
- chip 颜色：选中用强调色；错误数量大于 0 显示错误色；警告数量大于 0 显示警告色；否则用弱化色。
- 日志正文 `maxLines` 从 1 改为 2。
- `compactLog()` 中间截断阈值从 56 字符放宽到 140 字符；head 64、tail 75，超长仍从中间截断，优先保留行尾目标地址/错误详情。
- 完整原文仍通过行点击详情面板查看，导出仍使用 `allLogLines` 完整原文，不导出截断的展示行。
- `clearLog()` 同步清零三个统计值，避免清空后 chip 残留旧数量。

真机验证：

- 停止后启动服务，日志页显示 `8 / 74 行`，统计 chip 为 `全部 8`、`警告及以上 1`、`错误 1`。
- 错误原文此前显示为 `ERROR router: watch rule-...ffici...` 之类被截断内容；放宽后两行可读为完整路径关键部分：`watch rule-set files: fswatch: watch .../official/abc: permission denied`。
- 点击 `错误` 后顶部变为 `1 / 74 行`，只保留 1 条 ERROR 行；再点一次恢复 `8 / 74 行` 与全部日志行。
- 搜索、暂停刷新、隐藏测速、跟随、点击行查看详情的原有行为保持不变。

![日志页：级别概览与完整错误路径](证据附件/singbox-logs-info-20261228.png)

### 5.4 仪表盘审计结果

本轮没有推翻仪表盘已有结构；审计确认它已经包含较完整的实时信息：

- 上传/下载卡片：实时速度、累计流量。
- 调试卡片：内存、堆、协程、系统内存占用；可点击进入内存详情。
- 连接卡片：入站/出站/隧道数量、内核上下行；可点击进入连接列表。
- Clash 模式：模式切换入口。
- 配置卡片：当前配置、编辑/分享、配置列表入口。
- 暂停服务时可通过配置卡片和右下角启动按钮继续操作；运行时可从未关闭的底部状态栏查看状态并停止。

### 5.5 仍未接入的能力（如实标注）

以下能力在源码/页面中仍是偏好保存或占位，本轮没有伪装为已实现，并在工具/设置摘要中明确标注：

| 能力 | 当前状态 |
|---|---|
| 内存不足报告 | 页面写“暂未接入”，仅保存开关偏好，不采集低内存报告 |
| 电源报告 | 页面写“暂未接入”，仅保存开关偏好，不生成报告 |
| 配置覆盖：自动重定向 | 仅保存偏好；HarmonyOS 无对应系统级能力 |
| 配置覆盖：分应用代理 | 仅保存偏好；HarmonyOS 不开放对应的应用白名单/VpnService 接口 |
| 远程控制协议 | 仅保存远程 Clash API 记录，控制协议尚未接入 |
| 特权增强 | HarmonyOS 无 ROOT/LSPosed，属于“部分可用” |

---

## 6. 停止服务与网络清理机制

### 6.1 关键结论

**本应用不是通过设置系统全局 HTTP 代理来接管流量，而是通过 HarmonyOS 的 VpnExtension / TUN 虚拟网卡接管系统流量。**

源码检索未发现应用调用 `setGlobalProxy`、`setHttpProxy` 等系统全局代理设置接口。因此用户所说的“清理网络代理”，在本应用上的实际含义是：

1. 停止 sing-box 内核；
2. 停止并销毁 VPN 扩展连接；
3. 让系统撤销 VPN 路由与 `vpn-tun` 网卡；
4. HTTP/HTTPS 流量自动回到原始物理网络出口。

本会话**没有新增系统 HTTP 代理清理 API 调用**。停止后的干净状态来自应用已有的停止链路，且已通过界面、进程、网卡、路由、公网出口和连通性多层复核。

### 6.2 停止链路

源码位置（最终文件）：

| 方法/生命周期 | 文件 | 作用 |
|---|---|---|
| `stopVpn(failed)` | `Index.ets` | `vpnSession++` 作废在途回调；`vpnOn/starting/vpnStarting/running=false`；`writeVpnDesired(filesRoot, false)`；停止看门狗；清理重启预算；调用 `stopVpnExtensionAbility` |
| `stopKernel()` | `Index.ets` | `kernelSession++` 作废本地启动循环；必要时 `stopVpn()`；调用 `sbStop()`；复位 UI 状态；保留最后日志并裁剪日志 |
| `VpnExtAbility.onDestroy()` | `vpnextension/VpnExtAbility.ets` | `destroying=true`；清除定时器；`sbStop()`；写停止状态；`conn.destroy()` 销毁 `VpnConnection`；停止 Tailscale 通知 |
| `VpnExtAbility.fail()` | `vpnextension/VpnExtAbility.ets` | 启动失败时停止内核并 `dropConnection`，避免留下空壳 VPN 导致整机断网 |

停止服务后，`vpn-state.json` 写入 `phase: "stopped"`、`kernel: 0`。主进程可以继续存在（用于 UI、日志、诊断），但 VPN 扩展进程应退出，`vpn-tun` 应消失。

### 6.3 关于界面停止入口的准确认识

- 设置中的“服务”子页（`ServicePage()`）是信息与偏好页面，包含服务模式、服务状态、VPN 状态、节点延迟、绕过 VPN 开关；它本身没有红色停止按钮。
- 真正停止入口是运行状态下底部状态栏右侧的红色方块按钮。该按钮在布局树中是 clickable 的 `Row`，不是 `Button`。
- 当次布局树中的红色停止区域为 `[948,1982][1074,2108]`，中心约 `1011,2045`；这是 1128×2444 坐标空间下的当次坐标，后续仍建议从布局动态定位。
- 会话中确实有一次误点：工具页的“电源报告”位于类似 y 坐标，脚本本意点击启动按钮却点开了电源报告子页；通过布局文本确认后才纠正。该误点没有启动服务，也没有修改任何业务数据。

### 6.4 为什么不能只看界面状态

为避免“界面显示未启动但 VPN 仍残留”的假象，最终采用多层证据：

| 层级 | 检查内容 | 结果 |
|---|---|---|
| 界面层 | 设置页摘要与底部状态栏 | `未启动`，无红色停止按钮，状态栏无 VPN 标识 |
| 扩展进程层 | `ps -ef` 过滤 `singbox` | 没有 `com.singedene.singbox:vpn` 进程，仅主界面进程 |
| 文件状态层 | `official/vpn-state.json` | `phase: stopped`、`kernel: 0`、`restarts: 0` |
| 内核网络层 | `ifconfig -a` | 无 `vpn-tun` 网卡 |
| 路由层 | `/proc/net/route` | 无 VPN 路由；仅保留物理网络路由 |
| 公网出口层 | 应用内 STUN | Wi-Fi 时为中国电信，蜂窝时为中国联通，且公网 IP 随网络切换而变化 |
| 连通性层 | `ping` 公网 IP 与域名 | 均 0% 丢包，DNS 可解析 |

---

## 7. 网络恢复与运营商出口复核

### 7.1 Wi-Fi 网络（关闭服务后）

停止前（运行中）抓取的基线中可以看到：

- `vpn-tun` 网卡存在，地址 `30.0.0.1`，点对点、MTU 1200。
- `/proc/net/route` 中存在 `vpn-tun` 路由项（目的地址十六进制 `0000001E`，即 `30.0.0.0/24`）。
- Wi-Fi `wlan0` 地址为 `192.168.3.147/24`。
- 应用状态为 `running`，存在主进程与 `:vpn` 扩展进程。

从设置页停止后：

| 检查项 | Wi-Fi 停止后的结果 |
|---|---|
| 应用界面 | `未启动`，无 VPN 标识 |
| `vpn-state.json` | `phase: stopped`、`kernel: 0`、`restarts: 0` |
| 进程 | 仅主进程，`:vpn` 进程消失 |
| `vpn-tun` | **不存在** |
| 路由表 | 仅 `ancowlan0`、`wlan0` |
| Wi-Fi 地址 | `wlan0 = 192.168.3.147`，保持原局域网地址 |
| STUN 公网地址 | `119.134.2.2:22222` |
| STUN 服务器 / 时延 | `stun.cloudflare.com:3478` / `186 ms` |
| 公网归属 | `AS4134 CHINANET BACKBONE`（中国电信） |
| 主机对照 | 同一局域网内电脑查询 `ipinfo.io/json` 得到相同公网 IP `119.134.2.2:22222` |
| ping `223.5.5.5` | 3/3 成功，后续复测 2/2 成功 |
| ping `www.baidu.com` | 3/3 成功，DNS 正常 |

Wi-Fi 停止后的 STUN 截图：

![Wi-Fi 下关闭服务后的公网出口](证据附件/singbox-network-egress-20261228.png)

公网地址归属查询来源：

- <https://ipinfo.io/119.134.2.2:22222/json>
- <https://ipapi.co/119.134.2.2:22222/json/>
- <https://ipinfo.io/json>

### 7.2 蜂窝网络（用户关闭 Wi-Fi 后）

用户在会话中明确关闭 Wi-Fi 并通知可以测试后，重新做了完整复核。

网络层状态：

| 检查项 | 关闭 Wi-Fi 后的结果 |
|---|---|
| 服务状态 | 仍为 `stopped`，未重新启动服务 |
| `vpn-tun` | 不存在 |
| `wlan0` | 仍存在但无 IPv4 地址（`NO IPv4 ADDRESS`） |
| 蜂窝接口 | `rmnet0`，`inet addr:10.15.61.64`，掩码 `255.255.255.255`，`UP RUNNING NOARP`，MTU 1400 |
| 路由 | `ancormnet0`（蜂窝物理网络）；无 VPN 路由 |
| 进程 | 仅主界面进程，无 VPN 扩展进程 |
| 状态栏 | 显示蜂窝信号（`5A`），没有 Wi-Fi、没有 VPN 标识 |
| ping `223.5.5.5` | 2/2 成功，0% 丢包 |
| ping `www.baidu.com` | 2/2 成功，DNS 解析为 IPv6 地址并连通 |

蜂窝 STUN 结果：

- 页面配置仍为 `stun.voipgate.com:3478`，实际成功服务器显示为 `stun.cloudflare.com:3478`（应用内置回退列表）。
- 公网地址：`112.96.1.1:11111`
- 时延：`198 ms`
- 映射端口：`59093`
- 公网归属（两处查询一致）：`AS17622 China Unicom Guangzhou network`，中国联通。
- 该地址与 Wi-Fi 时 `119.134.2.2:22222` 的 `AS4134 CHINANET` 完全不同，证明网络出口随物理网络切换而改变，且没有走 sing-box 节点。

![蜂窝网络下关闭服务后的 STUN 直连结果](证据附件/singbox-cellular-egress-20261228.png)

公网地址归属查询来源：

- <https://ipinfo.io/112.96.1.1/json>
- <https://ipapi.co/112.96.1.1/json/>

### 7.3 STUN 测试的实现注意点

- `StunPage` 默认配置服务器 `stun.voipgate.com:3478`，随后尝试 `stun.cloudflare.com:3478`、`stun.nextcloud.com:443`、`stun.qq.com:3478`。
- 两次实测成功服务器均为 `stun.cloudflare.com:3478`，说明实际使用了回退服务器，而不是配置框中显示的 voipgate。
- `stunQuery()` 会尝试通过 `pickDirectNet()` 获取非 VPN 物理网络 `NetHandle` 并 `bindSocket(sock)`，目的是即使 VPN 开启时也让 STUN 走物理网络；失败才退回默认网络。
- 因此本次 STUN 结果与“VPN 已停止、无 `vpn-tun`、无 `:vpn` 进程”共同证明：结果来自物理网络出口，而不是 VPN 隧道。STUN 的映射端口是临时 NAT 映射端口，不是应用监听端口。
- 同一公网 IP 的不同 GeoIP 数据库可能在城市字段上不一致（例如有的显示广州、有的显示中山/茂名），但 ASN 与运营商名称一致；判断运营商应看 ASN/组织，不应只看城市字段。

### 7.4 网络结论

| 网络 | 实际出口 | 是否 sing-box VPN | 结论 |
|---|---|---|---|
| 关闭服务后、Wi-Fi 开启 | 中国电信 `AS4134`，与电脑同一公网 IP | 否 | 已恢复原始 Wi-Fi 网络 |
| 关闭服务后、Wi-Fi 关闭 | 中国联通 `AS17622`，蜂窝 `rmnet0` | 否 | 使用手机 SIM 卡的原始蜂窝网络 |
| 两者对比 | 公网 IP 与 ASN 均改变 | 否 | 网络切换真实生效，无残留 VPN/节点代理 |

> 时间边界：以上结论对应 12:30–12:35 停止服务时的验证窗口。文档完成前（12:41:51）的只读复核发现服务已被重新启动，存在 `:vpn` 进程与 `vpn-tun`；判断此刻的公网出口前应再次确认 `vpn-state.json`。停止状态下的原始网络证据仍然有效。

---

## 8. 构建、签名、安装与制品版本

### 8.1 自动调试签名

```powershell
$env:DEVECO_CLI_STUDIO_PATH = 'E:\Program Files\Huawei\DevEco Studio'
$env:DEVECO_HOME = 'E:\Program Files\Huawei\DevEco Studio'
Push-Location 'E:\1\github\harmony\Demo'
& 'E:\1\tools\deveco-cli\devecocli.cmd' signature generate --type debug --product default --force
Pop-Location
```

该命令会临时写入 `build-profile.json5` 的本地 `signingConfigs`。最终交付后已用干净备份还原：

```powershell
Copy-Item 'E:\1\tmp\kernel-update\build-profile.before-autosign.json5' 'E:\1\github\harmony\Demo\build-profile.json5' -Force
```

还原后 `build-profile.json5` 中 `signingConfigs: []`，不在仓库改动列表中。下次若要重新签名构建，需要再次生成签名或使用项目既有签名配置。

### 8.2 Hvigor 构建

```powershell
$dev  = 'E:\Program Files\Huawei\DevEco Studio'
$demo = 'E:\1\github\harmony\Demo'
$env:DEVECO_SDK_HOME = "$dev\sdk"
$env:JAVA_HOME = "$dev\jbr"
$env:PATH = "$dev\jbr\bin;$dev\tools\node;$env:PATH"
$log = 'E:\1\tmp\kernel-update\build-hap-broad-ui2.log'
Push-Location $demo
& "$dev\tools\node\node.exe" "$dev\tools\hvigor\bin\hvigorw.js" assembleHap --mode module -p product=default -p buildMode=release --no-daemon *> $log
$rc = $LASTEXITCODE
Pop-Location
```

最终结果：

- `hvigor exit: 0`
- `BUILD SUCCESSFUL in 23 s 860 ms`
- `CompileArkTS` 约 11 s 986 ms
- `PackageHap` 约 2 s 739 ms
- `SignHap` 约 2 s 606 ms
- 产物：`entry\build\default\outputs\default\entry-default-signed.hap`
- 最终构建日志：`E:\1\tmp\kernel-update\build-hap-broad-ui2.log`

### 8.3 复制到分发目录、计算哈希、安装

```powershell
$src = 'E:\1\github\harmony\Demo\entry\build\default\outputs\default\entry-default-signed.hap'
$dst = 'E:\1\dist\HarmonyOS-sing-box-1.1.20-beta6-official-naive-dual-node-details-debug-signed.hap'
Copy-Item -LiteralPath $src -Destination $dst -Force
$hash = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash.ToLower()
"$hash *$(Split-Path $dst -Leaf)" | Set-Content -LiteralPath ($dst + '.sha256') -Encoding ASCII
& $hdc -t '7NZBB26907001385' install -r $dst
```

最终安装结果：`install bundle successfully.`，随后 `aa start` 成功，应用服务恢复运行，再进行界面与网络测试，最后人工停止服务。

### 8.4 本会话制品迭代

| SHA256 | 主要内容 |
|---|---|
| `a262030ef4a103ad1aa09385e14d4db41b78646a4a0ceacc27cb7c14581007b2` | 节点/策略组详情、协议专属字段、层级返回完善版 |
| `c122d4d81bc0f34379aa40426f2f6e450c4f8c36d42c275f86e4a5d567795f39` | 补充策略组运行参数、协议字段、WS Host 头等 |
| `62d329f122d78550460379de66d13fc66ef2c993c00c6a86fa2a2959bdfa89a8` | 广义 UI 首版：工具说明/状态、设置摘要、日志级别概览（日志仍为 56 字符压缩） |
| `7b0d0822e0c5948332be7b72c32787e26d736bbf293302f848f16909e32aa45e` | **最终版**：日志放宽到 140 字符、统计口径修正、完整真机回归 |

所有版本都使用同一个分发文件名，后一版会覆盖前一版；最终仅保留最后一个路径对应的文件。文件名中的 `...dual-node-details...` 是历史命名，不代表最终版只有节点详情。

### 8.5 解析回归

```powershell
$env:ARKTS_TYPESCRIPT = 'E:\Program Files\Huawei\DevEco Studio\tools\arktsdoc\node_modules\typescript'
& 'E:\1\tools\node-v24.23.0-win-x64\node.exe' 'E:\1\github\tools\audit-clashapi.cjs'
```

最终退出码 `0`。覆盖范围包括：

- `parseDelayResponse` 正常值、字符串数字、缺失字段、0、负数、非数字、非法 JSON、null、数组、字符串，共 10/10 通过。
- `parseProxies` 顶层原始值异常、proxies 为字符串、坏条目与坏字段、udp 与测速历史解析。
- 历史数据示例解析出 `500 → 408` 并保留 `time`、`delay`。

---

## 9. 仓库最终变更

### 9.1 Git 状态

- 分支：`main`
- 基线 HEAD：`db215449c5161ea8377bc4ee6fd05053ce769b3f`
- 本会话没有创建提交（commit）。
- 最终工作树：

| 状态 | 文件 | 变更规模/说明 |
|---|---|---|
| M | `harmony/Demo/entry/src/main/cpp/CMakeLists.txt` | 20 行变更；Cronet 导入、LLD 23、兼容源文件、链接选项 |
| M | `harmony/Demo/entry/src/main/ets/common/ClashApi.ets` | 45 行变更；udp、history 类型与解析 |
| M | `harmony/Demo/entry/src/main/ets/pages/Index.ets` | 1230 行变更；节点/策略组、工具、设置、日志 |
| M | `tools/audit-clashapi.cjs` | 24 行变更；解析断言 |
| ?? | `harmony/Demo/entry/src/main/cpp/cronet_compat.cpp` | 新文件，约 1138 字节；必须随 Naive 官方内核保留 |

已跟踪的 4 个文件统计：**1216 insertions(+)，103 deletions(-)**。`build-profile.json5` 已还原为干净状态，不在 `git status` 中。

### 9.2 关键位置

| 功能 | 代码位置 |
|---|---|
| 节点详情动态字段接口 | `Index.ets`：`interface NodeDetailField` 约 97 行 |
| 策略组层级历史 | `Index.ets`：`@State groupHistory` 约 417 行 |
| 节点动态字段状态 | `Index.ets`：`@State detailFields` 约 424 行 |
| 日志统计状态 | `Index.ets`：`logAllLevelCount`、`logErrorCount`、`logWarnCount` 约 452–454 行 |
| 工具页 | `Index.ets`：`ToolsPage()` 约 2268 行 |
| WARP 工具行 | `Index.ets`：`WarpToolRow()` 约 2326 行 |
| 通用工具行 | `Index.ets`：`ToolRowAction()` 约 2362 行 |
| 设置页 | `Index.ets`：`SettingsPage()` 约 2425 行 |
| 设置行/链接行 | `Index.ets`：`SettingRow()` 约 2477 行、`LinkRow()` 约 2541 行 |
| 版本/摘要刷新 | `Index.ets`：`loadAppVersion()` 约 3919 行、`refreshSettingsSummary()` 约 3929 行 |
| 返回父策略组 | `Index.ets`：`backToGroupParent()` 约 8471 行 |
| 节点配置解析 | `Index.ets`：`loadNodeConfigDetail()` 约 8484 行 |
| 历史合并 | `Index.ets`：`mergeDelayHistory()` 约 9044 行、`mergeProxyHistory()` 约 9065 行 |
| 停止 VPN | `Index.ets`：`stopVpn()` 约 11129 行 |
| 日志压缩 | `Index.ets`：`compactLog()` 约 12567 行 |
| 日志重建与统计 | `Index.ets`：`rebuildLogLines()` 约 12711 行、`lineLevel()` 约 12755 行 |
| 日志 chip 统计/颜色 | `Index.ets`：`logSummaryCount()` 约 12783 行、`logSummaryColor()` 约 12793 行 |
| 停止内核 | `Index.ets`：`stopKernel()` 约 13163 行 |
| Clash 历史类型 | `ClashApi.ets`：`ProxyHistoryPoint` 约 4 行、`ProxyEntry` 约 9 行 |
| Clash history/UDP 解析 | `ClashApi.ets`：约 183–227 行 |
| Cronet/LLD 链接 | `CMakeLists.txt`：约 50–81 行 |

> 行号会随后续修改变化；用于定位时优先搜索方法名。

---

## 10. 问题、排错过程与经验

### 10.1 范围理解偏差

- 用户两次指出不应只看策略组/节点信息。最初继续扩写节点字段，导致用户再次纠正。
- 直到用户选择“不仅是详情，还要优化其它界面信息”，范围才真正扩展到工具、设置、日志。后续报告与回复均先说明这一范围变化，不再只说节点详情。

### 10.2 导致日志“看似改了但信息仍不足”的问题

- 初版只把 `maxLines` 从 1 改成 2，但 `compactLog()` 仍将字符串压到 56 字符，两行没有带来实质信息。
- 通过真机截图发现错误路径仍被截断，随后把压缩阈值放宽到 140，并修正“全部”计数口径。
- 教训：改 UI 渲染参数后要检查数据源本身是否已截断，不能只看布局属性。

### 10.3 日志统计口径不一致

- 初版“全部”使用 `logTotal`（所有原始行），而“警告及以上/错误”在隐藏测速后统计，导致 chip 与顶部可见行数不一致。
- 修正为 `logAllLevelCount`（隐藏测速后、级别/查询过滤前的数量）；顶部“当前可见 / 总行数”仍保留原始总行数，二者语义明确区分。

### 10.4 UI 自动化坐标与控件类型问题

- 固定坐标会随详情弹层高度、页面滚动位置变化而失效；脚本曾因固定“返回”坐标错误而反复停留在详情页，最终终止脚本，改为从布局树动态读取 bounds。
- 模板/字符串替换容易产生错误：PowerShell 里 `R` 与 history 别名冲突，因此脚本不使用单字母函数名；使用 `WalkText`、`FindBestBounds` 等明确命名。
- 同一个坐标在工具页可能落到“电源报告”行，而不是主页面启动按钮；工具页打开子页后应通过 dumpLayout 确认页面再操作。
- 停止按钮在布局树中是 clickable `Row`，不是 `Button`；启动按钮才是 `Button`。只按类型找会漏掉停止控件。
- 用户可能随时手动切换页面（包括切到其它应用），每次服务/网络操作前必须用布局树确认前台页面，不假设仍在应用内。

### 10.5 服务与安装状态

- 安装覆盖运行时，若持久化 `desired=true`，应用可能在更新后自动恢复 VPN；因此“安装完成”后仍要检查 `vpn-state.json`，不能假定服务是停止的。
- 停止验证后 `desired=false`。文档完成末次复核（12:41:51）时设备服务已再次处于 `running`；运行态可能随后变化，交接时应以 `vpn-state.json` 为准。
- 停止状态下的“内存不足报告”“电源报告”等仅保存偏好，不能把工具行标签“暂未接入”误认为异常。

### 10.6 STUN 与运营商判断

- STUN 配置框默认显示 `stun.voipgate.com:3478`，但实际成功服务器是回退的 Cloudflare；看到结果时要同时记录“实际服务器”字段，避免误判。
- STUN 通过 UDP 直连物理网络，失败可能是 UDP 被网络限制；本次两种网络均成功。
- 判断运营商用 ASN（AS4134/AS17622）而非 GeoIP 城市；不同服务对城市字段可能有差异。
- 公网 IP 和端口会随运营商 NAT、会话和时间变化，不是固定配置。

### 10.7 安全与隐私

- 节点详情读取活动配置时只展示非敏感字段，不展示密码、UUID、PSK、私钥等。
- 本记录不包含账号凭证、签名密码或节点密钥；网络公网 IP 属于本次验证数据，仅用于本机归档。
- 调试签名配置在最终交付前已还原，但调试 HAP 本身仍包含调试签名信息，应注意分发范围。

---

## 11. 证据附件索引

全部附件已复制到 `E:\1\文档\证据附件`，原始文件仍保留在 `E:\1\backup`。

| 类型 | 文件名 | 内容 |
|---|---|---|
| PNG | `singbox-policy-groups-20261228.png` | 策略组总览卡片 |
| PNG | `singbox-policy-nodes-20261228.png` | 节点成员列表与多选入口 |
| PNG | `singbox-node-detail-final-20261228.png` | 节点详情、测速历史与统计 |
| PNG | `singbox-policy-group-detail-20261228.png` | 嵌套策略组详情 |
| PNG | `singbox-group-urltest-detail-20261228.png` | URLTest 组运行参数 |
| PNG | `singbox-tools-info-20261228.png` | 工具页说明与状态 badge |
| PNG | `singbox-logs-info-20261228.png` | 日志统计 chip、两行完整错误 |
| PNG | `singbox-settings-info-20261228.png` | 设置页最终停止状态与摘要 |
| PNG | `singbox-settings-running-20261228.png` | 设置页运行状态与摘要 |
| PNG | `singbox-network-egress-20261228.png` | Wi-Fi 停止后的 STUN 出口 |
| PNG | `singbox-cellular-egress-20261228.png` | 蜂窝网络关闭服务后的 STUN 出口 |
| TXT | `singbox-network-before-stop-20261228.txt` | 停止前 `ifconfig -a` 与路由基线 |
| TXT | `singbox-network-after-stop-20261228.txt` | Wi-Fi 停止后接口与路由 |
| TXT | `singbox-network-recheck-20261228.txt` | Wi-Fi 再次复核时的接口与路由 |
| TXT | `singbox-cellular-network-20261228.txt` | 关闭 Wi-Fi 后的蜂窝接口与路由 |

附件命名中的日期均为 2026-12-28。PNG 为设备原始分辨率 `1128×2444`。

---

## 12. 未完成事项与后续建议

1. **Git 提交**：当前有 4 个已跟踪文件修改和 1 个新文件未提交；建议先审阅 diff，确保 `cronet_compat.cpp`、CMake Cronet/LLD 改动随 Naive 功能一起提交。
2. **产物命名**：分发文件名仍含 `...dual-node-details...`，与当前“广义界面优化”内容不完全一致；如果后续发布，可另起更清晰名称并更新 `.sha256`，但本会话未擅自改名。
3. **签名配置**：`build-profile.json5` 已还原，后续构建需重新生成调试签名或使用正式签名流程。
4. **未接入功能**：低内存报告、电源报告、配置覆盖的系统级实现、远程控制协议、ROOT/LSPosed 增强仍属于未实现或因系统限制不可用项，应在后续版本继续保持真实标注。
5. **网络状态**：12:30–12:35 的网络验证结论是在服务停止时取得的；文档完成末次复核（12:41:51）发现服务已再次运行，VPN 扩展进程与 `vpn-tun` 恢复，手机仍关闭 Wi-Fi 并保留中国联通蜂窝接口。若希望服务保持关闭，需要手动停止并再次按第 6、7 节复核；若用户重新开启 Wi-Fi，关闭服务后的出口会回到之前记录的中国电信网络。
6. **回归建议**：后续改动 `Index.ets` 后，至少重新运行 `audit-clashapi.cjs`、Hvigor release 构建、`hdc install -r`，并在真机复核停止/启动、日志筛选、设置摘要、节点详情和网络出口。

---

## 附录 A：关键状态抽样

### A.1 vpn-state.json（12:30 停止验证时）

```json
{
  "ts": 1798432237294,
  "since": 1798432174105,
  "phase": "stopped",
  "kernel": 0,
  "restarts": 0,
  "msg": "",
  "session": 1,
  "selfHeals": 0
}
```

### A.2 Wi-Fi 停止后的网络抽样

```text
wlan0     inet addr:192.168.3.147  Mask:255.255.255.0
vpn-tun   NOT PRESENT
routes:   ancowlan0, wlan0
STUN:     119.134.2.2:22222
server:   stun.cloudflare.com:3478
latency:  186 ms
ASN:      AS4134 CHINANET BACKBONE
```

### A.3 关闭 Wi-Fi 后的蜂窝网络抽样

```text
wlan0     NO IPv4 ADDRESS
rmnet0    inet addr:10.15.61.64  Mask:255.255.255.255  UP RUNNING NOARP  MTU:1400
route:    ancormnet0
vpn-tun   NOT PRESENT
STUN:     112.96.1.1:11111
server:   stun.cloudflare.com:3478
latency:  198 ms
ASN:      AS17622 China Unicom Guangzhou network
ping:     223.5.5.5 2/2；www.baidu.com 2/2
```

### A.4 最终构建日志关键行

```text
hvigor exit: 0
BUILD SUCCESSFUL in 23 s 860 ms
artifact: 138482653 bytes
sha256=7b0d0822e0c5948332be7b72c32787e26d736bbf293302f848f16909e32aa45e
hdc install exit: 0
```

### A.5 最终仓库状态

```text
 M harmony/Demo/entry/src/main/cpp/CMakeLists.txt
 M harmony/Demo/entry/src/main/ets/common/ClashApi.ets
 M harmony/Demo/entry/src/main/ets/pages/Index.ets
 M tools/audit-clashapi.cjs
?? harmony/Demo/entry/src/main/cpp/cronet_compat.cpp
```

`build-profile.json5`：`signingConfigs: []`。

### A.6 文档完成末次只读复核（12:41:51）

```json
{
  "ts": 1798432909625,
  "since": 1798432876265,
  "phase": "running",
  "kernel": 2,
  "restarts": 0,
  "msg": "",
  "session": 1,
  "selfHeals": 0
}
```

```text
since:       2026-12-28 12:41:16 +08:00
processes:   com.singedene.singbox（PID 14298）
             com.singedene.singbox:vpn（PID 16271）
vpn-tun:     存在；路由表中出现 vpn-tun
wlan0:       NO IPv4 ADDRESS（Wi-Fi 仍关闭）
rmnet0:      10.15.61.64，UP RUNNING NOARP，MTU 1400
route:       vpn-tun、ancormnet0
```

该状态是文档完成前的只读快照，不是 12:30–12:35 停止验证时的状态；文档整理过程没有对服务执行启动/停止操作。

---

本记录由本会话实际结果整理，生成位置：`E:\1\文档`。
