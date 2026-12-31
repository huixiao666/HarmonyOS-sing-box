# HarmonyOS sing-box 全部审计与修复文档（合并版）

> **版本命名更新（2026-12-31）**：本轮外部交付包文件名已由 1.1.8 改为 1.1.6（HarmonyOS-sing-box-1.1.6-signed.hap / HarmonyOS-sing-box-1.1.6-unsigned.hap）。HAP 二进制未变，内部 versionName=1.1.22 / versionCode=1000032 仍与 1.1.8 fix39 构建一致；证据附件与历史章节中的 1.1.8 仍为原审计阶段代号。

- 整理日期：2026-12-31（Asia/Shanghai）
- 来源目录：`E:\1\文档`
- 合并内容：5 份阶段报告（fix35 → fix39）+ 5 份发布校验和 + 证据附件目录中的文本证据全文与全部附件索引。
- 原文保护：本操作只新增合并文档，未删除、未移动、未改写任何原始报告、截图、日志或构建产物。
- 阅读说明：各阶段报告按时间顺序排列，历史报告保留当时的结论；最新状态以“第 5 部分：1.1.8（fix39）”为准。合并时每份报告的标题层级整体下移一级，正文内容与代码块保持原样。
- 二进制说明：PNG 截图等二进制文件无法转成文本，原文件保留在 `证据附件/`，并在附录“证据附件索引”中提供相对链接；文本日志/JSON 已在本文件附录中折叠收录。

## 目录

| 部分 | 报告 | 主要内容 |
| --- | --- | --- |
| [第 1 部分](#part-1) | 1.1.5（fix35） | 深度审计与修复 |
| [第 2 部分](#part-2) | 1.1.6（fix36） | 深度审计、修复与真机验证 |
| [第 3 部分](#part-3) | 1.1.6（fix37） | 存活优先加固 |
| [第 4 部分](#part-4) | 1.1.7（fix38） | 深度审计与修复 |
| [第 5 部分](#part-5) | 1.1.8（fix39） | 存活优先深度审计与修复（含真机验证） |
| [附录 A](#appendix-a) | 发布校验和原文 | SHA256SUMS 清单全文 |
| [附录 B](#appendix-b) | 设备验证文字证据 | 三份 device-evidence 文本全文 |
| [附录 C](#appendix-c) | 其余文本证据 | 构建/校验/回归/日志/JSON 全文（折叠） |
| [附录 D](#appendix-d) | 证据附件索引 | 所有截图、日志、JSON、文本文件链接 |

---

<a id="part-1"></a>

> 原文件：[HarmonyOS-sing-box-1.1.5-深度审计与修复报告-20261231.md](HarmonyOS-sing-box-1.1.5-深度审计与修复报告-20261231.md)

## HarmonyOS sing-box 1.1.5 深度审计与修复报告

**报告日期：** 2026-12-31（Asia/Shanghai）  
**审计对象：** `E:\1\dist\HarmonyOS-sing-box-1.1.5-unsigned.hap`（原文件） → 修复后新包已覆盖同名路径  
**源码基线：** `E:\1\github`，修复前 HEAD `639eeba03093a00fcd72798e180d81012f702eb7`（Release 1.1.5）  
**实际构建工程：** `E:\1\github\harmony\Demo`  
**文档位置：** `E:\1\文档`

---

### 1. 最终结论与交付摘要

| 项目 | 结果 |
|---|---|
| 目标 HAP 原状 | 2026-12-28 11:57 构建的旧版：`ets/modules.abc` 为节点详情/界面信息优化之前的字节码；旁边的 `.sha256` 内文件名还写着旧名 `HarmonyOS-sing-box-1.1.20-beta6-official-naive-dual-unsigned.hap` |
| 本轮发现并修复 | 17 类问题（含用户指出的“软件界面白线歪了”）；另有 13 个源码/构建/测试文件修改、1 个新回归套件 |
| 离线回归 | **44/44 套全部通过**（39 个 `audit-*.cjs` + 5 个 `test-*.cjs`），其中新增 `audit-round35.cjs` **17/17 通过** |
| 构建 | Hvigor **release** 模式 `BUILD SUCCESSFUL in 20 s 696 ms`；`verify-release.ps1 -ExpectKernel dual` 对 signed/unsigned 均 **PASS（0 警告）** |
| 真机 | 设备 `CAS-AL50`，序列号 `7NZBB26907001385`，HarmonyOS `7.0.0.130(SP6C00E130R6P5)` / API 26；最终 signed HAP 已安装成功并启动 |
| 真机验证范围 | 本机代理模式完整启停、设置摘要 `运行中/未启动`、设置页分隔线对齐；验证后已停止服务并恢复服务模式为 VPN |
| 原目标 HAP 备份 | `E:\1\backup\HarmonyOS-sing-box-1.1.5-unsigned-original-20261231.hap` |
| 修复后 unsigned HAP | `E:\1\dist\HarmonyOS-sing-box-1.1.5-unsigned.hap`，137,388,643 字节，SHA-256 `4446417109fdcd688e2d7dc451a1ddd7540aba116aa6a2208dd1c6fe2f35f1ff` |
| 修复后 debug-signed HAP | `E:\1\dist\HarmonyOS-sing-box-1.1.5-debug-signed.hap`，138,496,378 字节，SHA-256 `3aeee7a9bc09b52efeaa12d16b8138a2042900afab3ecc2d2099eb315f7b6383` |
| Git 状态 | 修改源码/构建脚本/测试但**未提交**；`build-profile.json5` 已还原为 `signingConfigs: []`；本地忽略的 `build-profile.signed.bak.json5` 已刷新为新生成的调试签名配置（不进入报告/提交） |

#### 1.1 交付产物

| 产物 | 路径 | 大小 | SHA-256 |
|---|---|---|---|
| 修复后 unsigned HAP（同时覆盖了原目标路径） | `E:\1\dist\HarmonyOS-sing-box-1.1.5-unsigned.hap` | 137,388,643 B | `4446417109fdcd688e2d7dc451a1ddd7540aba116aa6a2208dd1c6fe2f35f1ff` |
| 修复后自动调试签名 HAP（可 `hdc install -r`） | `E:\1\dist\HarmonyOS-sing-box-1.1.5-debug-signed.hap` | 138,496,378 B | `3aeee7a9bc09b52efeaa12d16b8138a2042900afab3ecc2d2099eb315f7b6383` |
| 归档目录（同上两份 + .sha256） | `E:\1\dist\release-1.1.5-fix35\` | — | 同上 |
| 原目标 HAP 备份 | `E:\1\backup\HarmonyOS-sing-box-1.1.5-unsigned-original-20261231.hap` | 137,323,499 B | `20b83fb86a96087e37aa0d80eb7f5072ac90d6906756bd70c631fbab7b41219e` |

> 说明：新 HAP 的 `versionName` 仍为应用既有的 `1.1.20`、`versionCode 1000030`（与文件名 1.1.5 不一致是既有命名现状，本轮未改版本号）。签名包使用本机自动生成的调试证书/调试 Profile，不等同于应用市场发布证书签名；正式发布仍需要用发布证书重新签名。

---

### 2. 审计范围与目标 HAP 基线核对

1. 解包目标 HAP 并与 `E:\1\dist\release-1.1.5-final\HarmonyOS-sing-box-1.1.5-unsigned-20261228.hap`（12-28 12:29 构建）逐条目比对：只有 `ets/modules.abc` 不同，其余条目（两个内核 `.so`、资源、配置）哈希完全一致。
2. 对两份 `modules.abc` 做字符串差异：目标包缺少 `detailTls`、`detailNode`、`detailFields`、`uTLSA`、`Alter ID` 等节点详情/界面信息优化相关符号，确认它是 **节点详情改动合入前的旧字节码**（11:57），而后一份才是与 HEAD 源码一致的最终版。
3. 原目标 HAP 旁的 `.sha256` 文件不仅哈希对应旧包，文件名一项也仍是更早的 `HarmonyOS-sing-box-1.1.20-beta6-official-naive-dual-unsigned.hap`。
4. 在现有 38 套离线回归全部通过的基础上，对 `Index.ets`、`common/*`、`VpnExtAbility`、`EntryAbility`、`Watchdog*`、native 桥接代码、构建脚本与签名/安装链路做新一轮逐模块审计，并行做了订阅/OpenVPN、Tailscale、界面配置与生命周期四个方向的只读深挖。

---

### 3. 问题清单与修复详情

#### 3.1 用户反馈：软件界面白线歪了（已修复并真机复核）

- **现象：** 设置页、服务页、工具页等卡片内的分隔线向右溢出，有的跑到卡片圆角外/贴到屏幕边缘，看起来“歪了”。
- **根因：** `Index.ets` 的 `@Builder Hairline()` 同时设置 `.width('100%')` 与 `.margin({ left: 49 })`；ArkUI 中 100% 宽度再加左外边距，总宽度超过父容器 49vp，于是右侧溢出。
- **修复：** 改为外层 `Row().width('100%').padding({ left: 49 })` + 内层 `Row().width('100%').height(0.5)`；外层约束宽度，内层只占 padding 后的剩余空间。
- **验证：** `audit-round35.cjs` F35-7 静态断言；最终 HAP 真机截图见 `证据附件/singbox-settings-hairline-fixed-20261231.png`，所有白线均在卡片内、从文字左侧缩进到卡片右侧内边距。

#### 3.2 数据丢失/安全/状态一致性（P0/P1）

| 编号 | 问题 | 位置/根因 | 修复 | 验证 |
|---|---|---|---|---|
| F35-1 | **恢复出厂只备份当前内核目录，却清空两套内核目录**，另一内核的配置/订阅永久丢失 | `Index.ets` `backupFiles()` 只用 `ctxDir()`/`listConfigs()`；`doFactoryReset()` 的 purge 覆盖 `ref1nd` 与 `official` | 改为对 `ref1nd`、`official` 分别用各自的配置列表与 `loadSubscriptions` 账本/Provider 列表备份到 zip 的 `ref1nd/`、`official/` 子目录；子目录由 `stageConfigurationBackup` 唯一创建（避免重复 `mkdirSync` 抛错） | F35-1（含不重复 mkdir 断言）；离线全回归通过 |
| F35-2 | **恢复出厂后 cacheDir 残留第二份含 token/订阅凭据的明文备份 zip** | `backupFiles` 在 cacheDir 生成 zip，`writeConfigBackup` 只 `copyFileSync` 到工作目录，从不删除源 | `writeConfigBackup` 优先 `renameSync`；跨文件系统时复制成功后再 `unlinkSync(cache zip)`；确认框文案补充“两套内核 + 备份 zip 内含凭据”提示 | F35-1 |
| F35-3 | **WARP MASQUE 生成会静默覆盖同名配置（甚至订阅派生配置）** | `startWarpMasque`/`finishWarpMasque` 只校验名字格式，不查重；默认名固定 `WARP MASQUE` | 新增 `warpConfigNameInUse()`（检查 activeConfig、配置列表、订阅账本 `config`）与 `uniqueWarpConfigName()`；对话框默认名自动避开已占用名；注册前与写盘前各拦截一次冲突 | F35-2 行为+静态断言 |
| F35-4 | **VPN 运行中 UI 重建后 startupTrim 以 running=false 裁剪正在写入的 kernel.log/go-stderr.log** | `onAppear` 无条件 `startupTrim`，对全部内核目录 `trimLogsByTable(dir,false)`；违反 `trimRuntimeLog` 的硬约束，可能截断/交错日志 | 新增 `kernelDirRunning(dir)`：当前 UI 的本地内核/扩展运行态，或该目录 `vpn-state.json` 心跳新鲜且非 stopped 时视为运行中；`startupTrim` 传真实 `running`（运行中仅允许裁 `warp-trace.log`） | F35-3 行为+静态断言 |
| F35-5 | **看门狗注册失败仍返回 true，调用方永久缓存为已注册**（周期任务或链式任务失败后不再重试） | `WatchdogWork.registerWatchdog` 的 catch 只记日志，最终仍 `return true` | `mainOk` 仅在周期任务 `startWork` 成功后置 true；链式 `startWork` 抛错直接返回 false；周期失败（即使链成功）也返回 false，调用方不再错误缓存 | F35-9 行为测试：主失败→false、链失败→false、均成功→true |
| F35-6 | **VPN 回退配置绕过 secret/DNS 规范化**：vpn-active 缺失或派生失败时裸读随包 `vpn-config.json`，控制 API 无鉴权、local DNS 回环超时 | `VpnExtAbility.startKernelWithTun` 旧逻辑回退 `vpn-config.json` | 回退时改调 `buildVpnConfigFromActive(dirPath, ctx.resourceManager, '__vpn_fallback_no_active_config__')`，用随包 config + vpn-config 生成规范化的 `vpn-active.json`（注入 `clash_api.secret`、动态 controller、local DNS→UDP、cache_file、规则路径、memory_limit 单位等） | F35-10；离线全回归通过 |
| F35-7 | **JSON 尾逗号修复用全局正则，误删字符串内部的 `,}` / `,]`**，静默篡改密码/URL/正则 | `KernelConfig.buildVpnConfigFromActive` 的 `replace(/,\s*([\]}])/g,'$1')` | 新增 `stripJsonTrailingCommas(text)`：逐字符扫描，进入双引号字符串并处理反斜杠转义，只删除字符串外部且后跟空白+`]`/`}` 的逗号；构建配置路径改调它 | F35-8 行为测试（含转义引号与字符串内 `,}`/`,]`） |
| F35-8 | **看门狗把新鲜 starting 心跳永久当存活**；扩展 `loadKernelApi` 卡住时 `startGuardTimer` 尚未创建 | `WatchdogExtension.checkAndHeal` 未看 `since`；`VpnExtAbility.onCreate` 未设启动守护 | 看门狗对 starting 用 `since` 计算启动年龄，超过 90 秒按掉线；`VpnExtAbility` 抽出 `armStartGuard()`，`onCreate` 调 `loadKernelApi` 前即启用 40 秒总超时，`.then` 检查 `phase === FAILED`；`fail()` 调用 `clearHealGuard()` | F35-11 静态；F35-10 安全/生命周期断言 |
| F35-9 | **HTTPS-only 下载可被 30x 重定向降级到 http://**，订阅 token 与 .ovpn 凭据明文传输 | `Subscriptions.downloadSubscription` 与 `OvpnImport.httpGetText` 依赖 SDK 默认自动重定向（默认最多 30 次），只校验入口 URL | 两处均设 `maxRedirects: 0`，改为逐跳手动跟随（最多 5 跳）：解析大小写不敏感 `Location`、相对/协议相对/绝对地址，**每一跳重新校验必须 `https://`**，拒绝缺失 Location 或 http 目标 | F35-13 用 mock http 行为测试（302→http 拒绝；https 相对/绝对跳转跟随成功）；F35-17 静态 |
| F35-10 | **更新订阅时非 providerOnly 路径漏掉节点内容校验**，坏内容可覆盖 provider/配置并提示已更新 | `Index.updateSubscription` 只在 `providerOnly` 分支调用 `parseNodeLinks`/`looksLikeProviderNodes` | 在写入/渲染前统一校验所有 `mode !== 'full'` 内容：官方内核必须 `parseNodeLinks>0`，reF1nd 允许 `looksLikeProviderNodes`；与新增订阅同口径，失败抛错触发回滚 | F35-12 静态与全回归 |
| F35-11 | **补下载 provider 成功后不重建缺失配置**，界面“已更新/已下载”但应用按钮不可用 | `ensureProviderFiles` 只 `writeProviderFile` 与更新账本，不检查 `item.config` | provider 写入后检查配置缺失则立即用 `renderSubscriptionConfig` 重建；失败写 `sub-error.log` 并 toast，不影响 provider 已恢复状态 | F35-12 |
| F35-12 | **订阅账本只去重 config、不去重 tag**，重复 tag 共用同一 provider 文件互相覆盖 | `loadSubscriptions` 只处理 `usedConfigs`，`providerFilePath` 仅由 tag 决定 | 新增 `usedTags`：发现重复 `sanitizeTag(rawTag)` 时生成唯一的 `sub-...` 新 tag 并写回账本 | F35-12 |
| F35-13 | **subscription-userinfo 部分字段就生成全量快照，把已有 total/expire 清零** | `parseSubscriptionUserinfo` 识别的任意字段都 `seen=true`，其余缺失字段为 0；`applyUsageSnapshot` 无条件全量覆盖 | `parseSubscriptionUserinfo(raw, withPresence=false)` 保持旧调用兼容；响应头路径传 true 并写 `hasUpload/hasDownload/hasTotal/hasExpire` 可选标记；`applyUsageSnapshot` 只更新标记存在的字段，缺失字段保留旧值 | F35-13 行为测试（upload/download 更新、total/expire 保留）；既有 `audit-subscriptions.cjs` 全通过 |
| F35-14 | **looksLikeProviderNodes 放行内核不支持的 provider**：SIP008 不校验端口；未知 type endpoint 被当有效节点 | `looksLikeProviderNodes` 的 SIP008 分支缺端口校验，endpoints/outbounds 只做组类型黑名单 | SIP008 增加 `parsePortStrict + isValidPort`；JSON 节点/端点改用 `PROVIDER_KNOWN_TYPES` 白名单（含 wireguard/tailscale/warp/warp-masque/naive/tor/openvpn-client 等） | F35-14；既有 `audit-round23.cjs` 全通过 |
| F35-15 | **.ovpn 引用外部 ca/cert/key/tls-auth 文件时静默丢弃**，生成必失败配置却提示成功 | `OvpnImport.convertOvpnToSingBoxConfig` 只读内嵌块，忽略带文件名参数的指令 | 识别 `ca`/`cert`/`key`/`tls-crypt`/`tls-crypt-v2`/`tls-auth` 的外部文件指令，在无对应内嵌块时生成可见 `warnings`（保留 `tls-auth <file> <dir>` 的方向解析），导入成功提示会展示前两条及总数 | F35-15 行为测试 |

#### 3.3 界面与交互修复（P2）

| 编号 | 问题 | 位置/根因 | 修复 | 验证 |
|---|---|---|---|---|
| F35-16 | **设置页“服务”摘要在冷却/启动失败/重连期间仍显示「VPN 运行中」** | `SettingRow` 直接用 `vpnOn ? ...`；而 `vpnOn` 在冷却/失败/重启窗口内保持 true | 新增 `serviceSummaryText()`/`serviceSummaryColor()`，按 `statusText` 与启动态映射为 `VPN 运行中 / 运行中 / 启动中 / 重连中 / 启动失败 / 未启动`，并给失败态错误色 | F35-5 行为测试；真机本地代理运行/停止时分别显示「运行中」「未启动」 |
| F35-17 | **手动测速只更新 nodes，不更新嵌套 groups 延迟**，详情/成员列表短暂或持续显示旧延迟 | `updateNodeDelay` 只重建 `this.nodes` | 同步重建 `this.groups` 匹配项（保留 history/UDP 等字段） | F35-6 行为测试 |
| F35-18 | **本机代理模式下节点详情固定读 vpn-active.json**，缺字段或显示上次 VPN 会话旧详情 | `loadNodeConfigDetail` 固定读 `ctxDir()/vpn-active.json`；本机代理不生成它 | 按模式选候选顺序：VPN 模式 `[vpn-active.json, activeConfig]`，本机模式 `[activeConfig, vpn-active.json]`；逐个解析直到找到节点 tag | F35-4 行为测试（本机 active / VPN stale 两源区分） |
| F35-19 | **本机代理启动跳过旧版订阅配置修复**；VPN 启动路径已调用 `repairLegacySubscriptionConfigs` | `startLocalKernel` 未调用修复逻辑，非法默认出站导致本机代理启动失败 | 本机代理启动前调用 `repairLegacySubscriptionConfigs()`（在 `prepareKernelConfig` 之前） | F35-4 顺序断言 |
| F35-20 | **Tailscale 下载不计入 busy，后台不申请/提前结束长时任务**；下载切后台被冻结、半截文件 | `TailscaleClient.call` 与前端回退 busy 只统计 `ssh/send`；原生 Go busy 同问题 | 客户端按 jobs 快照自行计算（含 `download`），在 jobs 为空时回退服务端 `result.Busy`；同时把 Busy 写入移到业务错误 throw 之前以避免丢状态 | F35-16 行为测试（download Done:false→busy=true，done→false，Busy 兜底） |
| F35-21 | **Tailscale 通知点击/停止按钮硬编码包名 `com.singuedene.singbox`**，官方变体包失效或误拉另一变体 | `TailscaleNotifications.publish` 的两个 WantAgent `bundleName` 写死 | 新增 `setBundleName` 并由 `EntryAbility`、`VpnExtAbility` 注入真实 `abilityInfo.bundleName` / `applicationInfo.name`；默认值保留正确包名 | F35-16 静态；编译通过 |
| F35-22 | **Tailscale 通知发布失败仍把状态记入 seen，永久漏通知**；tick 瞬时 IPC 失败清除 Busy/Badge 导致误停保活 | `changed()` 先写 seen 再 `publish()`；`tick` catch 无条件清状态 | `publish` 整体 try/catch，失败回滚 `seen.delete(key)`；`tick` catch 仅在 `!client.available()` 确认服务消失时清 Busy/Badge | F35-16 静态；离线 Tailscale 套件全通过 |
| F35-23 | **Tailscale 分享发送失败/取消后 pendingURIs 残留**，返回列表又自动弹回分享页，用户无法退出 | `sendFiles` 仅成功时清 pendingURIs；`back()` 只在 share 模式清 | `sendFiles` 入口即消费本批 pendingURIs，失败/取消/成功都不残留；相应更新 `audit-round30.cjs` 的 stalePending 期望为 0（新增语义：发送开始即消费） | F30-3（修改后全通过）、F35-16 静态 |
| F35-24 | **VPN 扩展被销毁后在途 HTTP/delay 回调仍写状态文件**；自愈重试定时器句柄数组只增不删 | `statsTick/proxiesTick/providersTick/clashConfigTick/actionTick` 的 then 无销毁检查；5 处 `addRetryTimer(setTimeout(...))` 触发后不移除 | 各 then 回调加入 `destroying`（及必要 `phase==RUNNING`）保护；delayTick 在 `await delayOne` 后与取消写盘前检查销毁/phase；新增自注销 `scheduleRetry()` 替换全部一次性重试 `addRetryTimer(setTimeout)`；`sleep()` 保留自注销 | F35-10 静态；F35-17 静态 |

#### 3.4 构建与工程修复

| 编号 | 问题 | 根因 | 修复 | 验证 |
|---|---|---|---|---|
| F35-25 | **`build.ps1` 默认产出 debug 包**（`debug=true`、`buildMode=debug`、带 `ets/sourceMaps.map`），不符合发布要求 | hvigor `assembleHap` 未显式传 buildMode，默认按 debug 构建；旧脚本 verify 时用 `-AllowDebug` 掩盖了问题 | `build.ps1` 新增 `-BuildMode` 参数（校验 release/debug，默认 `release`），hvigor 调用加 `-p buildMode=$BuildMode` | 重新构建后 signed/unsigned HAP 经 `verify-release.ps1 -ExpectKernel dual` 检查：`release 构建（debug=false）`、无 `sourceMaps.map`、PASS（0 警告） |
| F35-26 | **原目标 HAP 陈旧且 sidecar 文件名错** | 11:57 旧构建未含节点详情/界面优化；`.sha256` 仍引用旧文件名 | 重新构建 release unsigned 覆盖目标路径并重算 `.sha256`；另生成 signed 包和 `.sha256`；原包备份到 `E:\1\backup` | 新旧 modules.abc 对比证据；verify-release PASS；手机安装成功 |

---

### 4. 测试与构建验证

#### 4.1 离线回归

环境：Node `E:\1\tools\node-v24.23.0-win-x64\node.exe`；`ARKTS_TYPESCRIPT=E:\Program Files\Huawei\DevEco Studio\tools\arktsdoc\node_modules\typescript`。

- 修复后基线复跑：**44/44 套通过**（39 个 `audit-*.cjs` + 5 个 `test-*.cjs`）。
- 新增 `E:\1\github\tools\audit-round35.cjs`：**17/17 通过**，覆盖：
  - F35-1 双内核备份/缓存源清理/重复 mkdir 防护；F35-2 WARP 冲突检查与唯一默认名；
  - F35-3 startupTrim 运行态判定；F35-4 节点详情按模式选配置源 + 本机启动先修复旧订阅；
  - F35-5 设置服务摘要状态机；F35-6 groups 延迟同步；F35-7 Hairline 宽度修复；
  - F35-8 stripJsonTrailingCommas 字符串感知；F35-9 看门狗注册返回; F35-10 VPN 回退规范化/启动守护/销毁守卫/定时器；
  - F35-11 starting 超时；F35-12 订阅校验/重建/tag 去重；F35-13 HTTPS 重定向逐跳校验+部分用量保留；
  - F35-14 provider 类型/端口白名单；F35-15 OVPN 外部文件告警；F35-16 Tailscale busy/bundleName/seen/pending；F35-17 静态收尾。
- 为适配新语义修改 `audit-round30.cjs` 一处期望：发送开始即消费 `pendingURIs`，因此陈旧上下文发送失败后 `stalePending` 由 1 改为 0；其余断言未放宽。

#### 4.2 构建与发布自检

```text
hvigorw assembleHap --mode module -p product=default -p buildMode=release --no-daemon
BUILD SUCCESSFUL in 20 s 696 ms
verify-release.ps1 -ExpectKernel dual (signed)   : PASS（0 项警告）
verify-release.ps1 -ExpectKernel dual -AllowUnsigned: PASS（0 项警告）
module.json: debug=False, buildMode=release, versionName=1.1.20, versionCode=1000030
```

构建签名说明：

- 原有 `build-profile.signed.bak.json5` 里的加密口令与 12-28 重生成的证书不匹配，直接复制导致 `SignHap` 失败（00303242 Unsupported state or unable to authenticate data）。
- 本轮通过 `E:\1\tools\deveco-cli\devecocli.cmd signature generate`（设置 `DEVECO_CLI_STUDIO_PATH=E:\Program Files\Huawei\DevEco Studio`）重新生成当前工程的自动调试签名材料，并刷新本地忽略文件 `build-profile.signed.bak.json5`。
- 构建 `build-profile.json5` 期间临时合并签名配置，构建完成后已恢复为仓库干净状态 `signingConfigs: []`；不把密钥/口令写入 Git 或本文档。

#### 4.3 真机验证（HUAWEI CAS-AL50，序列号 7NZBB26907001385）

1. `hdc install -r E:\1\dist\HarmonyOS-sing-box-1.1.5-debug-signed.hap` → `install bundle successfully`（退出码 0），`aa start -a EntryAbility -b com.singedene.singbox` 成功。
2. 安装后启动：仪表页正常、配置列表保留、设置页版本 `v1.1.20` / 核心 `官方 1.15.0-beta.6`。
3. **分隔线修复验证：** 设置页五条卡片分隔线均在圆角卡片内部，左缩进与文字对齐，不再延伸到卡片右边界以外（截图见证据附件）。
4. **服务摘要验证：** 停服时设置页「服务」显示 `未启动`；切换本机代理并启动后，仪表页显示 `已启动 / 节点 298 ms / 协程 16`，设置页「服务」摘要变为 `运行中`；点击红色停止按钮后回到 `未启动`。
5. **模式恢复：** 停止服务后把「服务模式」从本机代理切回 `VPN`，最终设置显示 `服务模式：VPN / 服务状态：未启动`；`ps` 仅剩 UI 进程，无 `:vpn` 扩展进程。
6. 本机代理启动/停止链路中未改动用户配置；未点击系统 VPN 授权弹窗（遵循仓库约束：VPN 授权由用户本人确认）；VPN 模式运行时链路本轮未重新授权/实测，相关修复由离线行为/静态测试覆盖。

证据附件（位于 `E:\1\文档\证据附件\`）：

- `singbox-settings-hairline-fixed-20261231.png` — 修复后设置页分隔线及摘要（最终构建）
- `singbox-local-running-20261231.png` — 本机代理运行中仪表页（已启动、节点 298 ms、16 协程）
- `singbox-home-final-20261231.png` — 最终构建安装后的仪表主页（首页卡片分隔线同样不再溢出）

---

### 5. 未修复/已知边界与后续建议

1. **应用真正 VPN 模式未在本次真机操作中授权启动**：仅验证了本机代理模式端到端；VPN 回退配置规范化、看门狗/启动超时等由静态与行为单测覆盖。手机当前保持 VPN 模式、服务停止，用户手动启动时若系统弹出 VPN 授权，请自行确认。
2. **本机代理兜底入站仍硬编码 127.0.0.1:7890**（`KernelConfig.proxyOnlyConfig` 在配置无可用入站时注入）；若设备 7890 被其他应用占用，启动可能失败。后续可把实际 mixed 端口动态化并让质量测试/自检读取同一端口。
3. **OVPN 外部证书/密钥文件只做可见告警，尚未自动读取伴随文件**；`.ovpn` 中大量唯一 remote 域名仍是串行 DNS 解析、无总数/超时上限；本地选择 `.ovpn` 读取上限仍为 16MB（下载上限为 2MB）。
4. **Tailscale 原生 Go 侧**（`tools/ohosbridge` / 预编译内核库）`busy()` 仍未把 download 计入，TS 客户端已补偿；若 UI 进程在 `file-open` 后、`file-close` 前被杀，服务端孤儿 download job 仍可能占用并发槽（需要重编内核库的本机侧超时修复）；`TailscaleFiles.safeName` 对刻意构造的哈希同名碰撞仍未完全消除；终端单次粘贴超过 64 KiB 的分片尚未做。
5. **发布证书签名**：当前仅能用本机自动生成的调试证书签出可 `hdc install -r` 的 HAP；AppGallery/发布证书签名的 HAP 需要原发布证书/Profile 重新签，本轮未伪造/未复用旧发布签名。
6. **版本命名不一致**：HAP 文件名仍为 `1.1.5`，内部 `versionName` 仍为应用现有 `1.1.20`/`versionCode 1000030`；是否统一版本号需产品侧决定。
7. **native 内核库未重编**：本轮只改 ArkTS/构建脚本/测试；APK 中 `libentry.so`、`libkernel_official.so`、`libc++_shared.so` 与 12-28 基线一致（beta6 双内核）。
8. **Git 未提交**：所有源码/测试修改仍在工作树，待人工审阅后提交；`build-profile.json5` 已恢复干净，本地调试签名配置仅在忽略文件 `build-profile.signed.bak.json5`。

---

### 6. 变更文件清单

| 文件 | 主要修改 |
|---|---|
| `harmony/Demo/entry/src/main/ets/pages/Index.ets` | Hairline 布局；设置服务摘要；启动日志裁剪保护；双内核备份/清缓存备份/dialog；WARP 防覆盖；节点详情配置源；本机启动修复旧订阅；节点延迟同步 groups；订阅校验/provider 重建/更新路径；传 bundleName 给 Tailscale 通知 |
| `harmony/Demo/entry/src/main/ets/common/Subscriptions.ets` | HTTPS 逐跳重定向校验与 helper；部分用量字段保留；looksLikeProviderNodes 端口/类型白名单；账本 tag 去重；`SubUsage` 存在标记 |
| `harmony/Demo/entry/src/main/ets/common/OvpnImport.ets` | HTTPS 逐跳重定向校验；外部 ca/cert/key/tls-auth 告警 |
| `harmony/Demo/entry/src/main/ets/common/KernelConfig.ets` | `stripJsonTrailingCommas` 字符串感知修复并用于 VPN 配置修复 |
| `harmony/Demo/entry/src/main/ets/vpnextension/VpnExtAbility.ets` | 回退配置规范化；onCreate 启动总超时；fail 清 heal guard；在途回调销毁守卫；自注销 scheduleRetry；注入 bundleName |
| `harmony/Demo/entry/src/main/ets/watchdog/WatchdogExtension.ets` | starting 以 since 计算 90 秒超时 |
| `harmony/Demo/entry/src/main/ets/common/WatchdogWork.ets` | registerWatchdog 如实返回周期/链式任务结果 |
| `harmony/Demo/entry/src/main/ets/entryability/EntryAbility.ets` | 注入 bundleName；desired=false 清理陈旧看门狗任务 |
| `harmony/Demo/entry/src/main/ets/common/TailscaleClient.ets` | busy 计算含 download；Busy 先于业务 Error 写入 |
| `harmony/Demo/entry/src/main/ets/common/TailscaleNotifications.ets` | bundleName 可注入；publish 失败回滚 seen；tick 瞬时失败保留 Busy/Badge |
| `harmony/Demo/entry/src/main/ets/components/TailscaleTools.ets` | sendFiles 入口消费 pendingURIs |
| `harmony/Demo/build.ps1` | 新增 `-BuildMode`（默认 release），修正默认 debug 构建 |
| `tools/audit-round30.cjs` | 更新 F30-3 stalePending 期望为新语义（发送开始即消费 pendingURIs） |
| `tools/audit-round35.cjs`（新增） | 17 项新回归断言 |

---

### 7. 交接与复现命令

```powershell
# 1) 离线回归（需要 DevEco 自带 TypeScript）
$env:ARKTS_TYPESCRIPT = 'E:\Program Files\Huawei\DevEco Studio\tools\arktsdoc\node_modules\typescript'
$node = 'E:\1\tools\node-v24.23.0-win-x64\node.exe'
Get-ChildItem E:\1\github\tools -Filter 'audit-*.cjs' | ForEach-Object { & $node $_.FullName }
Get-ChildItem E:\1\github\tools -Filter 'test-*.cjs'  | ForEach-Object { & $node $_.FullName }

# 2) 构建发布包（默认 release；签名配置在本地忽略文件里）
#    先临时合并 build-profile.signed.bak.json5 → build-profile.json5，构建后还原
powershell -NoProfile -ExecutionPolicy Bypass -File E:\1\github\harmony\Demo\build.ps1

# 3) 发布自检
powershell -NoProfile -ExecutionPolicy Bypass -File E:\1\github\tools\verify-release.ps1 `
  -Hap E:\1\dist\HarmonyOS-sing-box-1.1.5-unsigned.hap -ExpectKernel dual -AllowUnsigned
powershell -NoProfile -ExecutionPolicy Bypass -File E:\1\github\tools\verify-release.ps1 `
  -Hap E:\1\dist\HarmonyOS-sing-box-1.1.5-debug-signed.hap -ExpectKernel dual

# 4) 真机安装
$hdc = 'E:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe'
& $hdc -t 7NZBB26907001385 install -r E:\1\dist\HarmonyOS-sing-box-1.1.5-debug-signed.hap
& $hdc -t 7NZBB26907001385 shell aa start -a EntryAbility -b com.singedene.singbox
```

---

**报告结束。**

---

<a id="part-2"></a>

> 原文件：[HarmonyOS-sing-box-1.1.6-深度审计与修复报告-20261231.md](HarmonyOS-sing-box-1.1.6-深度审计与修复报告-20261231.md)

## HarmonyOS sing-box 1.1.6 深度审计、修复与真机验证报告

> **后续更新（2026-12-31 晚些时候）**：按用户“存活优先”新要求，已完成 round37 加固并重新发布。本报告中的 fix36 最终哈希（signed `f42cd0dd...` / unsigned `eb873c65...`）已被 fix37 最终包取代：signed `7b4e44c2fcfed1c0cb0310b74d3ebf540bedbeca81024a74f80ffe3ffb514dd5`、unsigned `a07fb7f873a3c97d5e7acf5c24902e2928c6c102811117344bf6ccef629f7346`。详见同目录《HarmonyOS-sing-box-1.1.6-存活优先加固报告-20261231.md》，本报告仅保留 fix36 阶段记录。

- 日期：2026-12-31（Asia/Shanghai）
- 审计对象：`E:/1/dist/HarmonyOS-sing-box-1.1.6-unsigned.hap`、`E:/1/dist/HarmonyOS-sing-box-1.1.6-debug-signed.hap`
- 源码：`E:/1/github`（工作树未提交；HEAD `639eeba Release 1.1.5: official Naive kernel, node/group details, and broader UI information improvements`）
- 应用信息：`versionName=1.1.20`、`versionCode=1000030`、`bundleName=com.singuedene.singbox`（本轮未改版本号与包名）
- 构建模式：release（`module.json` 中 `debug=false`，包内无 `sourceMaps.map`）
- 真机：`7NZBB26907001385`（CAS-AL50，HarmonyOS 7.0.0.130，API 26）

### 一、结论摘要

本轮开工时的 1.1.6 目标 HAP 与上一轮最终 1.1.5 构建逐字节相同：

- 初始 unsigned SHA-256：`4446417109fdcd688e2d7dc451a1ddd7540aba116aa6a2208dd1c6fe2f35f1ff`（= 上轮最终 1.1.5 unsigned）
- 初始 signed SHA-256：`3aeee7a9bc09b52efeaa12d16b8138a2042900afab3ecc2d2099eb315f7b6383`（= 上轮最终 1.1.5 signed）
- 两个 1.1.6 `.sha256` 的内容仍错误地写着 `HarmonyOS-sing-box-1.1.5-*.hap` 文件名，属于发布元数据缺陷，已在本轮修正。

本轮在上一轮 44 套脚本的基础上继续深度审计，新增并验证 **28 组修复（F36-1 ～ F36-28）**，覆盖跨进程首次密钥竞争、VPN 配置残留校验、本机代理入站/端口识别、订阅解析与更新、OVPN 端口与凭据、Tailscale 忙态/分片/并发下载/轮询/字体/通知，以及主进程、VPN 扩展与 watchdog 的异步竞态。

最终结果：

- 回归测试：**45/45 个脚本全部通过**（含新增 `tools/audit-round36.cjs` 的 11 项检查；本轮仅更新 5 个因行为收紧而过时的旧断言）。
- 构建：hvigor **BUILD SUCCESSFUL**（release）；signed 与 unsigned 均通过 `verify-release.ps1 -ExpectKernel dual`：**PASS（0 项警告）**。
- 真机：安装、启动、设置摘要与 Hairline 分隔线、本机代理启动/停止均通过；运行中协程 17、节点延迟探测 252 ms；验证后已停止服务并把服务模式恢复为 VPN。未代替用户触发或同意系统 VPN 授权。

最终交付包：

| 文件 | 最终 SHA-256 | 大小 |
| --- | --- | --- |
| `HarmonyOS-sing-box-1.1.6-unsigned.hap` | `eb873c65cbfa85b7fce86b26757d979e1d69fc31fb55298e2edcb93b0c258491` | 137,400,987 字节（131.0 MB） |
| `HarmonyOS-sing-box-1.1.6-debug-signed.hap` | `f42cd0dd42cfed6f844d6b2fca11176c7970600f79540c9e0266ca39080a5a67` | 138,508,610 字节（132.1 MB） |

说明：`-debug-signed` 是沿用的命名，含义是“本地调试证书签名”；实际产物为 release 构建（`debug=false`、无 sourceMaps），不是 debug 包。

### 二、基线、依赖与构建约束

- 应用内部版本维持 `1.1.20 / 1000030`，包文件名使用 1.1.6 发布序列；未改 `bundleName`。
- 双内核：reF1nd `1.15.0-beta.6-reF1nd.1` + 官方 `1.15.0-beta.6`，两个 `.so` 合计约 122.9 MB；HAP 体积由内核主导，非本轮回归。
- `build-profile.json5` 保持 `signingConfigs: []`；构建时临时使用本地忽略文件 `build-profile.signed.bak.json5`，构建脚本在 `finally` 中恢复原配置（已验证恢复后仍为空数组），签名材料未进入仓库。
- `build.ps1` 的默认 `buildMode=release` 修复仍在工作树中，本轮构建据此产出 release。

### 三、本轮发现与修复（F36）

#### 高优先级

**F36-1 Tailscale 下载期间忙碌标志被非 status 响应反复清零（高）**

- 位置：`common/TailscaleClient.ets`（`call()`）。
- 根因：`file-open/file-read/file-chunk/job-cancel` 等窄响应不带完整 Jobs 快照，且 Go 侧 `busy()` 只统计 ssh/send；旧代码只要响应带布尔 `Busy` 就写 AppStorage，每次 `file-read` 的 `Busy=false` 都会覆盖 `status` 刚写入的 `true`，下载中切后台时 EntryAbility 误判无需长时任务。
- 修复：仅 `action === 'status'` 允许置 true/false；非 status 只在计算出 busy=true 时写 true，绝不清零。
- 验证：`audit-round36.cjs` F36-9 行为测试（status 置 busy → file-read Busy=false 不清零 → status 完整空 Jobs 才清零）；`test-tailscale-review.cjs` 相应更新。

**F36-2 收件箱“打开/分享”同文件并发下载互相 TRUNC/删除（高）**

- 位置：`components/TailscaleTools.ets`（`fileAction()`、`activeDownloads`）、`common/TailscaleFiles.ets`（原名短哈希 `nameKey`）。
- 根因：快速双击或同时点“打开/分享”会对同一目标路径发起多路 `file-open`，并发 `openSync(TRUNC)`，失败分支还会 `unlinkSync(destination)` 删掉另一路正在写/已完成的文件。
- 修复：维护 `activeDownloads: Set<string>`（key=`tag|fileName`），命中直接提示正在下载；`finally` 删除；缓存子目录使用 `nameKey(file.Name)`，避免 `safeName` 碰撞导致不同原名落到同一路径。
- 验证：F36-10 静态断言（字段、key、add/has/delete、finally、下载前检查、nameKey 路径）。

**F36-3 首次 Clash 密钥生成跨进程竞争导致永久 401（高）**

- 位置：`common/KernelConfig.ets`（`ensureClashSecret()`）。
- 根因：UI 进程与 `:vpn` 扩展进程可能同时首次生成并原子覆盖 `clash-secret.json`，配置写入 secretA、磁盘最终是 secretB，控制 API 永久 401。
- 修复：以原子 `mkdir(clash-secret.json.lock)` 选主；输者循环读取最多 300 ms；崩溃遗留锁回收后重试；拿锁者写盘后以磁盘最终值为准返回，避免返回被覆盖的局部值。
- 验证：F36-3 行为测试（幂等、锁清理、崩溃遗留锁回收且等待 ≥250 ms）与静态断言（mkdir/Date.now()+300/rmdir/finalSecret 读盘）。

**F36-4 旧版/半截 `vpn-active.json` 未校验即交给内核（高）**

- 位置：`common/KernelConfig.ets`（新增导出 `vpnActiveConfigUsable()`）、`vpnextension/VpnExtAbility.ets`（`startKernelWithTun()`）。
- 根因：残留或半写入的派生配置可能缺 tun、缺 `auto_detect_interface`、缺/错 Clash secret、监听非回环或仍含 `type=local` DNS；扩展旧逻辑只要文件非空就直接启动，可能无鉴权、DNS 回环失败或反复重试坏文件。
- 修复：启动前严格校验：JSON 对象、tun 入站、`route.auto_detect_interface === true`、`experimental.clash_api.external_controller` 匹配 `127.0.0.1:端口`、secret 等于磁盘持久化值、DNS servers 无 `type=local`；不通过则清空并调用 `buildVpnConfigFromActive(..., '__vpn_fallback_no_active_config__')` 重建规范化回退配置。
- 验证：F36-4 9 组行为用例；F36-11 断言扩展调用点与回退标记。

**F36-5 手动启动误走 auto 分支并提前置 starting（高）**

- 位置：`pages/Index.ets`（`startKernel()`、`startVpn()`）。
- 根因：`startKernel()` 旧代码先置 `this.starting=true` 再调用 `startVpn(true)`；`auto=true` 跳过“手动分支”的超时/冷却/重连计数/resumePending 清理，且提前置位会被手动守卫提前 return，造成冷却态下手动启动会话掉线后被旧冷却吞掉。
- 修复：手动启动统一调用 `this.startVpn(false)`，由 `startVpn` 负责置 starting/statusText；仅保留重启预算清理。
- 验证：F36-5。

**F36-6 部分用量响应头会把 total/expire 落盘清零（高/中高）**

- 位置：`pages/Index.ets`（`updateSubscription()`）。
- 根因：构造新账本项时未继承旧用量快照，`applyUsageSnapshot` 只更新本轮实际下发的字段；只返回 upload/download 的响应会把 total/expire 落盘成 0/缺失。
- 修复：先继承 `usedUpload/usedDownload/usedTotal/usedExpire/usageAt`，再应用响应头，并与 provider/config 一起单次提交。
- 验证：F36-5。

**F36-7 添加订阅存在 TOCTOU，下载期间可覆盖同名配置/产生重复账本（高/中高）**

- 位置：`pages/Index.ets`（`doAddSubscription()`）。
- 根因：只在下载前检查 `listConfigs()`；下载 await 期间用户可能新建同名本地配置/订阅，或账本已有同名 tag 但配置文件缺失（`listConfigs` 看不到）。
- 修复：下载前与下载后都同时检查 `listConfigs()` 与 `loadSubscriptions(filesDir)` 中的 `config`/`tag` 冲突；后置检查失败按错误取消并回滚。
- 验证：F36-5（`同名配置或订阅已存在` 与 `loadSubscriptions(filesDir).some(...)` 均出现两次）。

**F36-8 本机代理入站/端口识别错误，且非法入站可能被注入/暴露（中高）**

- 位置：`common/KernelConfig.ets`（`occupiedListenPorts`、`isLocalProxyListen`、`localProxyInboundPort`、`localProxyPort`、`proxyOnlyConfig`）、`pages/Index.ets`（`localProxyPort` 字段、`startLocalKernel`、`proxyOptions`）。
- 根因：`localProxyPort` 旧实现取第一个非 tun 入站的 `listen_port`，可能选中 SOCKS 或监听具体网卡的入站，UI 的 HTTP 客户端/质量测试失败；`proxyOnlyConfig` 仅按 `inbounds.length==0` 注入，遇到只有 SOCKS 或局域网监听 mixed 时不补本机回环入站；fallback 端口固定 7890 也可能与 services 冲突。
- 修复：只认 `type=mixed/http` 且 `listen` 为空/回环/通配的入站；`proxyOnlyConfig` 无可用回环 mixed/http 时注入 `local-mixed-in`，从 7890 起避开 services/inbounds 已占用端口（<7999），并生成不重复 tag；UI 记录实际 `localProxyPort` 供 `usingProxy` 使用。
- 验证：F36-1/F36-2 行为测试（回环/通配/局域网/SOCKS/HTTP、只注入、端口与 tag 冲突、多端口占用）；F36-5 静态；真机本机代理启动后节点延迟探测成功（252 ms），证明质量测试通过注入的正确回环端口到达内核。

#### 中优先级

**F36-9 选择/分享导入 `stat.size=0` 被读成空串，已知大小也需处理短读（中）**

- 位置：`pages/Index.ets`（`readUriText()`，被导入配置、订阅模板、.ovpn 等复用）。
- 根因：部分文件提供方 `stat.size` 返回 0，旧实现 `new ArrayBuffer(0)` 且循环不执行，导入内容变空；单次 `readSync` 可能短读，固定缓冲区尾部会带入 0 字节。
- 修复：已知大小按块循环读满并只拼实际读到的字节；`size<=0` 时分块读到 EOF，累计超过 `maxBytes` 立即抛错；所有路径 finally 关闭句柄。
- 验证：F36-6 行为测试（零大小多块、短读、零大小超限、声明大小超限、句柄关闭）。

**F36-10 统计/网卡异步响应跨会话污染（中）**

- 位置：`pages/Index.ets`（`loadStats()`、`loadIfaceStats()`、`resetIface()`）。
- 根因：停止/重启或本机↔VPN 切换期间迟到的 `/connections` 响应可写入新会话；本机模式失败还会回退读取 VPN 扩展残留的 `traffic.json` 误当本机数据；网卡统计的多个 await 同样可能写回过期状态。
- 修复：`loadStats` 记录 `kernelSession`/`wasVpn`，await 后校验 `disposed/session/vpnOn`，本机模式不再回退读 VPN 的 traffic 文件，stale 时不写统计/不触发退避；`loadIfaceStats` 新增 `ifaceSeq`，`resetIface` 自增，各 await 与 catch 均校验 `disposed/seq`。
- 验证：F36-5（会话守卫、`applyConnFile` 只剩 VPN 分支一次、ifaceSeq 三处及 catch 守卫）。

**F36-11 恢复出厂/自动恢复竞态与失败时备份滞留缓存（中）**

- 位置：`pages/Index.ets`（`pickKernel`、`onPageShowVpnKick`、`startVpn`、`restoreVpnState`、`factoryReset`、`doFactoryReset`）。
- 根因：清理过程中后台自动恢复或前台回页逻辑可能再次拉起 VPN/切内核；`doFactoryReset` 恢复失败时唯一配置备份仍留在 `cacheDir`（可被系统或用户清缓存删除）。
- 修复：`pickKernel` 增加 `vpnStarting || isVpnDesired(filesRoot())` 守卫；`onPageShowVpnKick/startVpn/restoreVpnState` 增加 `factoryBusy` 守卫；`factoryReset` 增加 `vpnStarting || isVpnDesired(...)` 守卫；`doFactoryReset` 的恢复失败 catch 也调用 `writeConfigBackup(dir, backup)`。
- 验证：F36-5。

**F36-12 `.ovpn` remote 端口被 `parseInt` 部分解析或越界（中）**

- 位置：`common/OvpnImport.ets`。
- 根因：`443abc→443`、`0x4d2→0`、`70000` 回落 1194 或越界，导入“成功”却连错端口；无有效 remote 时错误信息未带原因。
- 修复：端口必须 1..65535 纯数字；非法 remote 跳过并累计 warning；若全部无效，错误信息附带 warnings。
- 验证：F36-8（443abc 报错带原值；合法/越界混合只保留合法服务器；99999 告警）。

**F36-13 `.ovpn` 内嵌 `auth-user-pass` 未解析、外部文件无告警（中）**

- 位置：`common/OvpnImport.ets`。
- 根因：内嵌 `<auth-user-pass>user/pass</auth-user-pass>` 被忽略，外部 `auth-user-pass file` 也无提示，结果导入成功却无凭据握手失败。
- 修复：解析内嵌两行凭据并与 UI 填写合并（UI 优先）；使用凭据时设置 `auth_retry=nointeract`；外部文件引用产生可见 warning；格式不完整也告警。
- 验证：F36-8（内嵌 alice/secretpw、UI bob/uipass 优先、`auth_retry`、外部 creds.txt 告警）。

**F36-14 `.ovpn` 本地文件上限与 UTF-8 字节复检（中低）**

- 位置：`pages/Index.ets`（`ovpnPickFile()`）。
- 修复：增加 `ovpnBusy` 防重入与 finally 复位；读取上限由 16 MB 收紧到 2 MB；按 `TextEncoder().encodeInto(content).byteLength` 复检真实 UTF-8 字节数（覆盖 `stat.size=0`/字符数不等于字节数的提供方）。
- 验证：F36-5 静态；与 F36-9 的 `readUriText` 行为测试共同覆盖。

**F36-15 HTTPS 重定向的 `?query`/`#fragment` 相对引用解析错误（中）**

- 位置：`common/Subscriptions.ets`（`resolveHttpsRedirectUrl`）、`common/OvpnImport.ets`（`httpGetText`）。
- 根因：旧实现按最后一个 `/` 拼路径，`https://a/x/y?old=1` + `?new` 会被错成 `https://a/x/?new`，丢失路径；`#fragment` 同样错误。
- 修复：按 RFC 3986 处理 query-only 与 fragment-only 引用：`?` 保留当前路径只替换 query，`#` 只替换 fragment；其余相对路径/根路径/协议相对行为保持。
- 验证：F36-7 行为（Subscriptions 两个 helper 组合），F36-8（OVPN 下载 302 `?new=1` → 302 `#frag` → 200，捕获三跳 URL 精确匹配）。

**F36-16 Shadowsocks SIP003 插件被丢弃（中）**

- 位置：`common/Subscriptions.ets`。
- 根因：`ss://` 直接截掉查询串，带 obfs/v2ray-plugin 的节点被当普通 shadowsocks 写入，必连不通还伪装可用；JSON/SIP008 同名字段也未校验。
- 修复：`normalizeSsPlugin`：`simple-obfs`→`obfs-local`，支持 `obfs-local`/`v2ray-plugin`，未知插件跳过节点；`ss://` 从原始 query 提取 `plugin` 并拆出 `plugin_opts`（避免 `;` 被 `queryMap` 拆散）；JSON 节点与 SIP008 的 `plugin/plugin_opts` 同口径校验（非字符串 opts 跳过）。
- 验证：F36-7 行为（obfs-local/simple-obfs/v2ray-plugin 字段与 opts、未知 kcptun 跳过、JSON 与 SIP008 仅保留合法节点）。

**F36-17 节点显式非法端口被静默改成默认端口（中）**

- 位置：`common/Subscriptions.ets`（`splitHostPort`）。
- 根因：显式端口 `70000`/`8443abc`/`[::1]:99999` 解析失败时回落默认端口（443/8388），导入看似成功却连到错误端口；越界端口本身也会让内核拒绝整份配置。
- 修复：显式写了端口但非法（含 IPv6 方括号后 `:port`、末尾裸冒号）直接返回空 host，调用方跳过该节点；合法节点仍保留。
- 验证：F36-7（vless/trojan/ss 非法端口均跳过，65535 保留，`[::1]:443` 正常，混排坏节点不连累好节点）；旧测试 `audit-subscription-nodes.cjs` 与 `test-harmony-audit.cjs` 已按新语义更新。

**F36-18 Trojan 链接缺 REALITY/uTLS 支持（中）**

- 位置：`common/Subscriptions.ets`（`parseTrojanLink`）。
- 修复：解析 `security=reality` 的 `pbk/sid/fp`，写入 `tls.reality` 与 `tls.utls`（缺 fp 时 reality 回退 chrome）；pbk 非法或缺失时直接跳过该节点，不伪装成普通 TLS。
- 验证：F36-7（合法 REALITY 字段齐全；非法 pbk / 缺 pbk 均跳过）。

**F36-19 官方静态配置丢弃内置 dns 出站（中）**

- 位置：`common/Subscriptions.ets`（`buildStaticSubscriptionConfig`）。
- 根因：模板里的 `dns` 出站被当旧节点丢弃，随后规则里的 `dns-out` 被 `remapMissing` 改成自动代理组，静默改变 DNS 分流语义。
- 修复：保留 `type=dns` 出站并占用其 tag，避免订阅节点同名顶掉。
- 验证：F36-7（输出含 `dns-out` 且 `route.rules` 中 `dns-out` 未被改写，同时节点正常加入）。

**F36-20 SSH 整段粘贴/输入超过 64 KiB 被拒且静默丢失（中）**

- 位置：`components/TailscaleTerminalView.ets`（`send()`）。
- 根因：web 侧整段 base64 一次发送，Go `ssh-input` 解码后 >64 KiB 直接拒绝；界面只写 banner，不重试不分片。
- 修复：按 base64 4 字符块对齐切分（每块 `floor(64KiB/3)*4 = 87380` 字符，解码 ≤65535 字节），沿 `this.writes` Promise 链顺序发送，避免并发乱序。
- 验证：F36-9 行为（长度 87380+10+10 的两次输入共 3 块、全部 `ssh-input`、最大并发 1、总字符数一致）。

**F36-21 已结束 SSH 会话仍每 300 ms 永久轮询（中）**

- 位置：`components/TailscaleTerminalView.ets`（`poll()`、`resumePolling()`）。
- 修复：当 `Done && !Output` 拉完尾输出并置 `phase='finished'` 后 `clearInterval` 且 `timer=-1`；`resumePolling()` 增加 finished 守卫，不再重新启动。
- 验证：F36-10（finished 后 clearInterval/timer 复位，resume 守卫）。

**F36-22 字体导入遗留孤儿文件、超 64 上限、空 source.name（中）**

- 位置：`components/TailscaleTerminalSettings.ets`。
- 根因：校验/写盘失败时刚复制的 ≤32 MiB 字体既不在偏好里也无法在界面删除；第 65 个字体只会被加载端 sanitize 丢弃成孤儿；`source.name` 为空会拼出异常文件名。
- 修复：`save()` 返回 boolean；导入前检查 `fonts.length >= 64`；`source.name` 兜底 `font.bin`；`save()` 失败时删除刚复制的字体文件。
- 验证：F36-10。

**F36-23 通知目录切换时直接清空 seen，旧目录通知永不撤回（中）**

- 位置：`common/TailscaleNotifications.ets`（`tick()`）。
- 修复：检测到内核目录变化时先 `await this.cancelSeen()` 撤回旧目录通知，再切换 directory/client 并 `seen.clear()`。
- 验证：F36-10（cancelSeen 位于目录赋值之前、不可用分支仍撤回）。

#### 其余中高/中优先级竞态与可靠性修复

**F36-24 崩溃恢复记录写盘失败仍放行重试（中高）**

- 位置：`entryability/EntryAbility.ets`（`recoveryAllowed()`）。
- 根因：写盘失败（磁盘满/权限/IO）时旧代码按允许处理，每次崩溃重启重新放行，崩溃环保护失效。
- 修复：catch 记录 `hilog.warn` 并 `return false`（fail-closed）。
- 验证：F36-11。

**F36-25 长时任务启动 await 期间被取消会留下孤儿任务（中）**

- 位置：`entryability/EntryAbility.ets`（`doStartKeepAlive()`）。
- 根因：`startBackgroundRunning` await 前检查一次即置 `keepAliveOn=true`；期间切前台/销毁/用户取消/系统取消（`lastCancelAt` 更新）时，排队取消逻辑只清本地标志不 stop 系统任务。
- 修复：await 前记录 `startRequestedAt`；await 后若 `destroyed/foreground/userCancelledKeepAlive/!needsBackground()/lastCancelAt >= startRequestedAt`，按返回的 `continuousTaskId` 调用 `stopBackgroundRunning` 并返回，不置 keepAliveOn。
- 验证：F36-11。

**F36-26 VPN 扩展动作回调跨重连/销毁回写旧代次（中）**

- 位置：`vpnextension/VpnExtAbility.ets`（`actionTick()`）。
- 修复：发起请求时记录 `actionGen=connGen`；then/catch/同步 catch 写 action-res 前均校验 `!destroying && actionGen===connGen && phase===RUNNING`。
- 验证：F36-11。

**F36-27 VPN 扩展销毁后 sleep Promise 永久 pending；protectProcess 循环不检查销毁（中）**

- 位置：`vpnextension/VpnExtAbility.ets`（`PendingSleep`、`sleeps`、`sleep()`、`clearTimers()`、`protectProcess()`）。
- 修复：新增 `PendingSleep { id, resolve }` 与 `sleeps` 数组；`sleep()` 登记并在正常到期时自注销；`clearTimers()` 清 retryTimers 后主动 resolve 所有 pending sleeps 并清空；`protectProcess()` 循环头检查 `destroying` 并返回 false。
- 验证：F36-11。

**F36-28 watchdog/UI 永久错误判定过宽且永久失败清理其他预算（中）**

- 位置：`watchdog/WatchdogExtension.ets`（`isPermanentFailure()` 及永久失败分支）、`pages/Index.ets`（`isFatalConfigError()`）。
- 根因：旧子串 `invalid/unsupported/duplicate/配置` 会把临时网络/系统错误误判永久失败并长期不重试；永久失败分支还调用 `clearAllRestartBudget(dir)` 抹掉其他来源预算。
- 修复：改为精确配置错误列表（parse config、create instance、unknown field/option、outbound 相关错误、中文配置校验短语等）；永久失败分支不再清理预算；Index 同步精确化。
- 验证：F36-11（解析数组本身检查不含 invalid/unsupported/duplicate/配置，永久分支不含 clearAllRestartBudget）、F36-5（Index fatal 精确）。

### 四、回归测试

#### 1. 新增 `tools/audit-round36.cjs`（11 项检查，全部通过）

- F36-1：`localProxyPort` 回环/通配 mixed、http、socks、LAN、tun、非法 JSON。
- F36-2：`proxyOnlyConfig` 保留已有回环 mixed，按占用端口/标签注入 `local-mixed-in`。
- F36-3：`ensureClashSecret` 幂等、锁清理、崩溃遗留锁回收、最终读盘。
- F36-4：`vpnActiveConfigUsable` 9 组行为用例。
- F36-5：Index 用量继承、手动启动、竞态守卫、订阅重复检查、读取上限、loadStats/iface 守卫、fatal 精确列表。
- F36-6：`readUriText` stat.size=0、短读、零大小/声明大小超限与句柄关闭。
- F36-7：SS 插件、JSON/SIP008 plugin、严格端口、Trojan REALITY、静态 dns 出站、重定向 query/fragment。
- F36-8：OVPN 严格端口、内嵌凭据、UI 优先、外部告警、https 重定向三跳 URL。
- F36-9：Tailscale 非 status 不清 busy 行为 + SSH 输入分片与串行。
- F36-10：SSH 结束停轮询、并发下载保护/nameKey、字体上限/失败清理、通知目录切换先 cancelSeen。
- F36-11：崩溃恢复 fail-closed、长时任务晚取消回收、sleep 清理、protectProcess 守卫、actionGen、VPN 配置校验、watchdog 精确永久错误。

#### 2. 全量回归

- 执行 `E:/1/github/tools` 下全部 `audit-*.cjs` 与 `test-*.cjs`：**PASS=45 / FAIL=0**。
- 测试环境：`E:/1/tools/node-v24.23.0-win-x64/node.exe`，`ARKTS_TYPESCRIPT=E:/Program Files/Huawei/DevEco Studio/tools/arktsdoc/node_modules/typescript`，工作目录 `E:/1/github`。

#### 3. 因有意行为收紧而更新的 5 个旧断言（未放宽其他断言）

1. `audit-round29.cjs` F29-3：`tick()` 在目录切换分支新增了 `cancelSeen`，测试改为从“服务不可用”分支之后查找撤回调用，语义不变。
2. `audit-round30.cjs` F30-5：`TailscaleTerminalSettings.save()` 签名由 `void` 改为 `boolean`，同步测试提取签名。
3. `audit-subscription-nodes.cjs`：`8443abc` 旧预期“部分解析为 443 并生成节点”，新预期按严格端口语义返回 `[]`。
4. `test-harmony-audit.cjs`：越界端口节点由“退回默认端口”改为“跳过该节点但不影响其它好节点”，测试验证跳过与混排保留。
5. `test-tailscale-review.cjs`：`job-cancel` 的 `Busy=false` 不再清 busy；补充 `status` 完整空 Jobs 才允许清零的断言。

此外 `tools/audit-round25.cjs` 的 `proxyOptions` 端口断言已在前一轮改为 `this.localProxyPort`。

### 五、构建与发布校验

- 构建命令：临时将本地忽略的 `build-profile.signed.bak.json5` 复制到 `build-profile.json5`，执行 `harmony/Demo/build.ps1`，`finally` 恢复原 `build-profile.json5`。
- 构建结果：`BUILD SUCCESSFUL in 25 s 724 ms`；生成 `entry-default-signed.hap`（138,508,610 字节）与 `entry-default-unsigned.hap`（137,400,987 字节）；恢复后 `build-profile.json5` 的 `signingConfigs: []`。
- 校验命令与结果：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/verify-release.ps1 -Hap <signed.hap> -ExpectKernel dual
powershell -NoProfile -ExecutionPolicy Bypass -File tools/verify-release.ps1 -Hap <unsigned.hap> -ExpectKernel dual -AllowUnsigned
```

- signed：**PASS（0 项警告）**；unsigned：**PASS（0 项警告）**。
- 校验内容通过：必备条目（module.json/modules.abc/libentry.so/config.json）、双内核（reF1nd 1.15.0-beta.6-reF1nd.1 + 官方 1.15.0-beta.6，122.9 MB）、无 execprobe/libexecbin/libgoprobe/*.bak/sourceMaps.map、config.json 与 vpn-config.json 已净化、无敏感串、仅回环允许明文、签名有效。
- 解包 signed 包核对 `module.json`：`versionName=1.1.20`、`versionCode=1000030`、`debug=false`、`targetAPIVersion=260000026`、`minAPIVersion=260000026`，无 sourceMaps。
- 发布到 `E:/1/dist`：覆盖两个 1.1.6 HAP；重写两个 `.sha256`（内容文件名改为 1.1.6 并重算哈希）；新增 `SHA256SUMS-1.1.6-fix36.txt`；旧件备份在 `E:/1/tmp/dist-1.1.6-pre-fix36/`。

### 六、真机验证

设备：`7NZBB26907001385`（CAS-AL50，HarmonyOS 7.0.0.130，API 26）。安装新 signed HAP 后 `bm dump -n com.singuedene.singbox` 显示 `versionName=1.1.20`、`versionCode=1000030`、`debug=false`。

执行与观察：

1. `hdc install -r E:/1/dist/HarmonyOS-sing-box-1.1.6-debug-signed.hap` 成功；`aa start -a EntryAbility -b com.singuedene.singbox` 成功。仪表页正常显示“配置 1（本地配置）”、编辑/分享与启动按钮。
2. 设置页：显示设置摘要：应用 `v1.1.20`；核心 `官方 1.15.0-beta.6`；服务 `未启动`；配置覆盖 `仅偏好`；远程控制 `未接入`；特权增强 `部分可用`；Hairline 分隔线无白线溢出。
3. 服务页把服务模式从 VPN 切换为“本机代理”，返回仪表点击启动：显示 `已启动`、`节点 252 ms`；仪表数据：上传 866 B/s、下载 1.7 KB/s、内存 236 MB、堆 26 MB、协程 17、连接入站/出站 0、Clash 模式 Rule。协程为两位数正常值，节点延迟探测表明 UI 通过正确的本机回环 mixed 端口连通了内核控制/代理。
4. 点击红色停止按钮：服务停止，仪表恢复未启动状态（启动按钮恢复）。
5. 服务页把服务模式恢复为 VPN；最终状态：`服务模式 VPN`、`服务状态 未启动`、`VPN 未启用`（未启动、无需系统授权提示）。

证据截图（已复制到 `E:/1/文档/证据附件/`）：

- `singbox-1.1.6-home-20261231.png`：安装启动后的仪表首页。
- `singbox-1.1.6-settings-summary-20261231.png`：设置摘要与 Hairline 分隔线。
- `singbox-1.1.6-local-running-20261231.png`：本机代理运行中（已启动、节点 252 ms、协程 17、仪表流量）。
- `singbox-1.1.6-vpn-mode-stopped-20261231.png`：验证后恢复 VPN 模式、服务未启动。

### 七、残余问题与未纳入本轮修复的边界

以下问题经确认仍存在，因需改 Go/原生内核、改下载链路或属于低概率边界，本轮未修改，留作后续：

1. **订阅/OVPN 下载仍先整包读入内存再检查上限**：未改 `requestInStream` 流式下载；恶意超大响应在接收/解码阶段仍可能占用较多内存与时间（8 MB/2 MB 限制在正文拿全后才生效）。
2. **Tailscale 通知 seen 未按当前 jobs/endpoints 完整对账**：本轮只修复目录切换、服务不可用时撤回；被 dismiss/超上限淘汰任务在下一轮快照消失后，其常驻通知仍需更完整的 key 对账清理。
3. **Tailscale Go 原生侧**：`busy()` 仍未统计 download、孤儿 download job 无空闲超时、SSH banner 无长度上限（可能撑大 status 响应甚至触及原生 4 MB 上限）；TS 侧已补偿忙态与输入分片，但这些需重编内核库。
4. **Taildrop 旧 generation 缓存目录**：服务每次启动 generation 变化，旧的 `cacheDir/taildrop/<generation>-<tag>/` 不会自动清理，仅在手动清缓存时删除。
5. **OVPN 外部证书/密钥/`tls-auth` 文件**：仍只告警不自动读取；`resolveOvpnHosts` 串行 DNS 解析但已限制最多 64 个唯一主机。
6. **SSH 会话列表 ForEach**：标签 key 已含 `job.Done`，但 `TailscaleTerminalView` 子项 key 仍仅为 `job.ID`；`job.Name/Phase` 或 `Done` 变化时子组件 `@Prop job` 可能滞后（终端自身轮询会更新完成态，Go 的 job-cancel 幂等，影响局限于 UI/关闭路径）。
7. **Native C++ 低把握项**：`napi_init` 宿主 `netHandleListSize` clamp、`tailscale_ipc` 在 `napi_create_error` 失败时不 reject deferred；未改。
8. **VPN 模式真机启动未在本轮重新测试**：按约束不代替用户点击系统 VPN 授权；本轮真机只验证本机代理，最终恢复到 VPN 模式但保持停止。

### 八、变更文件清单

本轮（round36）修改的源码/工具：

- `harmony/Demo/entry/src/main/ets/common/KernelConfig.ets`
- `harmony/Demo/entry/src/main/ets/common/OvpnImport.ets`
- `harmony/Demo/entry/src/main/ets/common/Subscriptions.ets`
- `harmony/Demo/entry/src/main/ets/common/TailscaleClient.ets`
- `harmony/Demo/entry/src/main/ets/common/TailscaleFiles.ets`
- `harmony/Demo/entry/src/main/ets/common/TailscaleNotifications.ets`
- `harmony/Demo/entry/src/main/ets/components/TailscaleTerminalSettings.ets`
- `harmony/Demo/entry/src/main/ets/components/TailscaleTerminalView.ets`
- `harmony/Demo/entry/src/main/ets/components/TailscaleTools.ets`
- `harmony/Demo/entry/src/main/ets/entryability/EntryAbility.ets`
- `harmony/Demo/entry/src/main/ets/pages/Index.ets`
- `harmony/Demo/entry/src/main/ets/vpnextension/VpnExtAbility.ets`
- `harmony/Demo/entry/src/main/ets/watchdog/WatchdogExtension.ets`
- `tools/audit-round36.cjs`（新增）

同步更新的回归脚本：

- `tools/audit-round25.cjs`、`tools/audit-round29.cjs`、`tools/audit-round30.cjs`、`tools/audit-subscription-nodes.cjs`、`tools/test-harmony-audit.cjs`、`tools/test-tailscale-review.cjs`。

工作树同时保留上一轮（round35）尚未提交的改动：`harmony/Demo/build.ps1`、`harmony/Demo/entry/src/main/ets/common/WatchdogWork.ets`、`tools/audit-round35.cjs`；以及本轮之前的全部源码修复。当前 HEAD 仍为 `639eeba`，本轮未创建 git 提交。`git diff --stat` 快照：21 个已跟踪文件，+1443/-261（不含未跟踪的 `audit-round35.cjs`、`audit-round36.cjs`）。

### 九、复现命令

```powershell
$env:ARKTS_TYPESCRIPT='E:/Program Files/Huawei/DevEco Studio/tools/arktsdoc/node_modules/typescript'
$node='E:/1/tools/node-v24.23.0-win-x64/node.exe'
# 运行全部回归
Get-ChildItem E:/1/github/tools -Filter 'audit-*.cjs' | ForEach-Object { & $node $_.FullName }
Get-ChildItem E:/1/github/tools -Filter 'test-*.cjs'  | ForEach-Object { & $node $_.FullName }
# 构建（临时本地签名，必须在 finally 还原 build-profile.json5）
Copy-Item E:/1/github/harmony/Demo/build-profile.signed.bak.json5 E:/1/github/harmony/Demo/build-profile.json5 -Force
try { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File E:/1/github/harmony/Demo/build.ps1 } finally { Copy-Item E:/1/tmp/build-profile.orig.json5 E:/1/github/harmony/Demo/build-profile.json5 -Force }
# 校验
powershell -NoProfile -ExecutionPolicy Bypass -File E:/1/github/tools/verify-release.ps1 -Hap <signed.hap> -ExpectKernel dual
powershell -NoProfile -ExecutionPolicy Bypass -File E:/1/github/tools/verify-release.ps1 -Hap <unsigned.hap> -ExpectKernel dual -AllowUnsigned
# 真机安装/启动
& 'E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe' -t 7NZBB26907001385 install -r E:/1/dist/HarmonyOS-sing-box-1.1.6-debug-signed.hap
& 'E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe' -t 7NZBB26907001385 shell aa start -a EntryAbility -b com.singuedene.singbox
```

### 十、交付物

- 发布包：`E:/1/dist/HarmonyOS-sing-box-1.1.6-unsigned.hap`、`E:/1/dist/HarmonyOS-sing-box-1.1.6-debug-signed.hap`
- 校验和：`E:/1/dist/*.sha256`、`E:/1/dist/SHA256SUMS-1.1.6-fix36.txt`、`E:/1/文档/SHA256SUMS-1.1.6-fix36.txt`
- 本报告：`E:/1/文档/HarmonyOS-sing-box-1.1.6-深度审计与修复报告-20261231.md`
- 真机截图：`E:/1/文档/证据附件/singbox-1.1.6-*.png`
- 旧件备份：`E:/1/tmp/dist-1.1.6-pre-fix36/`（初始 1.1.6 HAP 与错误命名的 .sha256）

---

<a id="part-3"></a>

> 原文件：[HarmonyOS-sing-box-1.1.6-存活优先加固报告-20261231.md](HarmonyOS-sing-box-1.1.6-存活优先加固报告-20261231.md)

## HarmonyOS sing-box 1.1.6 存活优先加固报告（round37）

- 日期：2026-12-31（Asia/Shanghai）
- 优先级（用户指定）：先保证 sing-box 不崩溃、不闪退、VPN 不掉线；即使其它软件崩溃/被杀也优先保 sing-box 存活
- 设备：7NZBB26907001385（CAS-AL50，HarmonyOS 7.0.0.130，API 26）
- 应用内部版本：versionName=1.1.20，versionCode=1000030，bundleName=com.singuedene.singbox（未改）
- 构建：release，module.json debug=false，无 sourceMaps.map

### 一、结论摘要

本轮把优化目标从“功能审计”切换为“存活优先”，在 fix36 基础上完成 8 组加固（F37-1 ～ F37-8），核心结果：

- **UI 进程不再静态映射两套内核库**：改用官方 loadNativeModule 按需同步加载，并在模块 build-profile 声明 runtimeOnly。真机空载 UI 进程 PSS 从 **79,852 kB 降至 46,250 kB（-42.1%）**，.so PSS 从 **35,175 kB 降至 7,942 kB（-77.4%）**，RSS 141,560→109,188 kB，线程 50→36。
- **本机代理模式也纳入后台长时任务**：新增带 pid 的活跃标记；真机验证切后台后系统长时任务启动（id=272），停止时回收；不再只保护 VPN 模式。
- **VPN 非永久失败不再“永久放弃”**：不再对瞬态启动失败执行 stopVpn(true)/desired=false，而是进入 15/30/60 秒冷却并保持期望开启、看门狗在位，由前台/后台 tick 自动重试；配置性永久错误仍立即停止，避免空转。
- **扩展明确 stopped/心跳过期时快速重启**：跳过后台易被节流的 400ms 定时器。真机用 aa stop-service 强停 VpnExtAbility，日志从 vpn lost 到 start accepted 约 **0.173 秒**，新 :vpn 进程恢复 running（上一版同样操作约 16.4 秒）。
- **看门狗调度避开抢跑与长空窗**：周期备份任务首次延迟 10 分钟、链式任务播种 2 分钟，restart 1 分钟、grace 2 分钟、failed-fresh 2 分钟、budget 10 分钟；同时如实记录真机 WorkScheduler 可能延迟到约 2 小时，因此它只做最后兜底。
- **新增“保活与电池优化”中心**：设置页显示存活优先状态、网关/看门狗/扩展心跳/本机代理标记，提供“打开系统应用详情（电池/后台管理）”入口，真机实测可拉起系统 sing-box 应用详情页；并明确说明系统强制停止/极端低内存无法被绕过。
- **最终真机状态**：服务模式恢复 **VPN**，VPN 服务 **停止**（desired=false、vpn-state=stopped、无 :vpn 进程），本机代理标记 false，UI 进程正常存活。

最终交付包：

| 文件 | SHA-256 | 大小 |
| --- | --- | --- |
| `HarmonyOS-sing-box-1.1.6-debug-signed.hap` | `7b4e44c2fcfed1c0cb0310b74d3ebf540bedbeca81024a74f80ffe3ffb514dd5` | 138,525,846 字节（132.1 MB） |
| `HarmonyOS-sing-box-1.1.6-unsigned.hap` | `a07fb7f873a3c97d5e7acf5c24902e2928c6c102811117344bf6ccef629f7346` | 137,416,519 字节（131.1 MB） |

说明：fix36 交付的 signed `f42cd0dd...` / unsigned `eb873c65...` 已被本轮最终包取代；旧件备份在 `E:/1/tmp/dist-1.1.6-fix36/`，初始 fix36 之前的 1.1.6 旧件仍在 `E:/1/tmp/dist-1.1.6-pre-fix36/`。两个 `.sha256` 已更新为本轮文件名与哈希，新增 `SHA256SUMS-1.1.6-fix37.txt`。

### 二、本轮问题与修复（F37）

#### F37-1 UI 进程按需加载内核，避免空闲即映射两套 .so（高）

- 位置：`common/KernelUiModules.ets`（新增）、`pages/Index.ets`（移除顶部静态 import、`kb()`、`refreshState()`、`refreshSettingsSummary()`、`openSubPage('core')`、`applyKernel()`）。
- 根因：UI 旧实现顶部静态 import `libentry.so` + `libkernel_official.so`，即使 VPN 运行在扩展进程，UI 也常驻映射两套内核；真机 fix36 UI 进程 RSS 141.6 MB、PSS 79.9 MB、.so PSS 35.2 MB，内存压力级别经常到 3/4，是后台被 LowMemoryKill 的首要候选。
- 修复：新增 `loadUiKernelApi(kernel)`，使用官方 `loadNativeModule` 在当前内核真正被用到时同步加载（兼容返回模块本体或带 default 的运行时），按内核缓存；UI 只在以下场景加载：真正需要本地内核（本机代理启动/停止、页面重建且本机标记活跃）、WARP 工具、核心页按需查询。`refreshState()` 在 VPN 模式/未运行时不调用 kb；设置摘要不再为显示版本加载内核；`applyKernel` 切内核不立即加载。
- 真机内存（force-stop 后冷启动、仪表页空闲）对照：

| 指标 | fix36 | fix37 | 变化 |
| --- | --- | --- | --- |
| VmRSS | 141,560 kB | 109,188 kB | -32,372 kB（-22.9%） |
| hidumper PSS Total | 79,852 kB | 46,250 kB | -33,602 kB（-42.1%） |
| .so PSS | 35,175 kB | 7,942 kB | -27,233 kB（-77.4%） |
| Threads | 50 | 36 | -14 |
| VmSwap | 77,344 kB | 77,304 kB | 基本不变 |

- 验证：`audit-round37.cjs` F37-1 行为（只加载选中的内核、缓存、直接/包装形状、加载失败抛错）；F37-6 静态（静态 import 消失、`kb()` 走懒加载、设置摘要不调用 kb）；真机空闲内存与本地代理启动。

#### F37-2 loadNativeModule 的 runtimeOnly 声明（高，真机发现）

- 位置：`harmony/Demo/entry/build-profile.json5`。
- 现象：首版按需加载构建安装后启动本机代理，toast 报 `异常： The module name 'libkernel_official.so' of parameters received by loadNativeModule is incorrect.`。
- 根因：官方 loadNativeModule 要求本地 native 模块在模块级 build-profile 的 `buildOption.arkOptions.runtimeOnly.packages` 中声明；只配 oh-package dependencies 不够。
- 修复：加入：

```json5
arkOptions: {
  runtimeOnly: {
    packages: ["libentry.so", "libkernel_official.so"]
  }
}
```

- 验证：重建后本机代理正常启动（官方内核），`local-proxy-active.json` 写入活跃；最终 HAP verify 仍显示双内核、必需条目齐全；`audit-round33.cjs` 的构建配置断言同步更新为 runtimeOnly=true。

#### F37-3 本机代理后台保活（高）

- 位置：`common/LocalKernelActive.ets`（新增）、`pages/Index.ets`、`entryability/EntryAbility.ets`。
- 根因：旧 `needsBackground()` 只认 VPN desired / Tailscale busy；本机代理内核跑在 UI 进程，切后台后没有 dataTransfer 长时任务，系统可冻结/回收导致本机代理断开。
- 修复：启动本机内核成功时写 `local-proxy-active.json`（记录当前进程 pid）；停止、失败、超时、切换 VPN、WARP 停止等路径清除；EntryAbility.needsBackground 增加 `isLocalProxyActive(filesDir)`，从而切后台申请长时任务、前台/停止时释放；pid 校验保证进程重启后的旧标记不会误保活。
- 验证：真机本机代理启动后标记 `{"on":true,"pid":32309,...}`、仪表“已启动”、隧道 0；按 Home 后日志 `continuous task started (dataTransfer) id=272`；回前台停止后 `continuous task stopped id=272` 且标记 `{"on":false}`。行为测试 F37-2；EntryAbility 四来源真值表测试 `audit-round17`；F37-7 静态。

#### F37-4 瞬态 VPN 启动失败不再永久放弃（高）

- 位置：`pages/Index.ets`（`applyVpnPhase` FAILED 分支、新增 `enterVpnFailureCooldown`）。
- 根因：扩展两级自愈失败后写 failed 心跳；旧 UI 在 `vpnRestartCount >= 2` 或持久化预算不足时调用 `stopVpn(true)`，把 `vpn-desired.json` 写 false 并注销看门狗——之后不再自动恢复，VPN 永久关闭，只有用户手动重开。
- 修复：永久配置错误（`isFatalConfigError`）仍 `stopVpn(true)`；其它失败进入 `enterVpnFailureCooldown`：`vpnCooldownStep` 递增 15/30/60 秒、`vpnCooldownUntil`、`vpnOn=false` 但 **desired 保持 true、看门狗保持注册**，由 tick 的 “desired but off” 恢复路径自动重试；并清理 `vpnRestarting/vpnStarting/resumePending/vpnProbePending/vpnFailNotified`，不会卡住后续恢复。
- 验证：`audit-round37.cjs` F37-3 行为测试（15/30/60/60 秒、首轮状态、无 stopVpn/writeVpnDesired/clearBudget、保留 syncWatchdog）；`audit-round32/33b` 冷却与探测重试测试仍通过。

#### F37-5 handleVpnLost 对明确已停止/过期扩展走快速重启（高）

- 位置：`pages/Index.ets`（`handleVpnLost`、新增 `beginVpnRestartAfterLoss`）。
- 根因：旧实现无论扩展是否已死都固定走 400ms setTimeout 后 startVpn。真机验证中后台定时器会被系统节流：用 `aa stop-service VpnExtAbility` 杀掉扩展后，日志显示 vpn lost 到 start accepted 拖了约 16.4 秒（17:10:23.415 → 17:10:39.857），VPN 白断十几秒。
- 修复：saved snapshot 显示 `phase=stopped` 或心跳超过 4 秒未更新，判定“大概率已死”，直接 `beginVpnRestartAfterLoss()`（内部只允许当前轮 vpnRestarting 启动一次），不再等定时器；仍有新鲜/FAILED 心跳时保留 stop 后 400ms 重建路径并加 1.5 秒兜底；已有旧 vpnRestartTimer 先清理，避免旧定时器误伤新会话。
- 验证：最终包真机再次用 `aa stop-service VpnExtAbility`：日志 `17:15:21.910 vpn lost` → `17:15:22.083 vpn extension start accepted (auto=true)`（约 0.173 秒），新 :vpn 进程恢复，vpn-state 重新 running。F37-8 行为测试（stopped 心跳时 0 定时器、直接 startVpn）；round32/33b 行为测试保持。

#### F37-6 看门狗调度收紧并记录平台延迟边界（中）

- 位置：`common/WatchdogWork.ets`、`watchdog/WatchdogExtension.ets`。
- 根因：周期工作 4101 注册时未设 earliestStartTime（默认 0），系统立刻触发并在 grace 分类把链式任务改排 30 分钟（真机 07:43:47 日志），首次快速确认被吞；grace 30 分钟、budget 30 分钟、restart 5 分钟都过长。
- 修复：周期任务增加 `earliestStartTime: WATCHDOG_BACKUP_FIRST_DELAY_MS`（10 分钟）；链式播种 10→2 分钟；`CHAIN_RESTART_MS` 5→1 分钟、`CHAIN_FAILED_FRESH_MS` 5→2 分钟、`CHAIN_GRACE_MS` 30→2 分钟、`CHAIN_BUDGET_MS` 30→10 分钟；alive 保持 10 分钟、permanent 2 小时。
- 诚实边界：真机 watchdog.log 中 workId=4102 仅在约 01:24 与 03:24 各触发一次（间隔 2 小时），证明 WorkScheduler 在系统省电策略下可能把分钟级一次性任务拖到约 2 小时才执行。因此主恢复路径仍是 UI dataTransfer 长时任务（后台每 500ms tick 判活）+ 扩展进程内每 2 秒心跳/自愈；看门狗是界面进程也不在时的最后兜底，不能承诺分钟级必达。
- 验证：`audit-round37.cjs` F37-4 常量/字段静态；`audit-round31` 间隔映射测试已按新值更新并通过。

#### F37-7 内核版本缓存，避免 UI 为展示版本加载内核（中）

- 位置：`vpnextension/VpnExtAbility.ets`（`rememberKernelVersion` 写 `kernel-version.json`）、`pages/Index.ets`（`readKernelVersion`、`rememberKernelVersion`、设置摘要/核心页/切内核逻辑）。
- 修复：扩展加载内核后写版本缓存；本机内核启动成功后也写；设置摘要只读缓存，不调用 `kb()`；核心页有缓存读缓存、无缓存才按需加载；切内核优先读新目录缓存；`coreVersion` 默认改为空，避免显示陈旧占位版本。
- 验证：F37-6 静态；真机最终包设置页显示 `官方 1.15.0-beta.6`（来自扩展写出的缓存），且 UI 空闲内存维持低位。

#### F37-8 “保活与电池优化”中心与系统设置入口（中）

- 位置：`pages/Index.ets`（设置行 action 8、SubPage keepalive、`KeepAlivePage`、`loadKeepAliveStatus`、`watchdogStateText`、`watchdogLastLine`、`openKeepAliveSettings`、`tryStartSettings`）。
- 功能：
  - 设置页新增“保活与电池优化（存活优先）”。
  - 保活页显示：策略、后台保活说明、系统限制；当前状态（VPN 期望、服务模式、服务状态、扩展心跳 age/phase/自愈次数、本机代理标记、看门狗状态、最近保活记录）；5 条系统保活建议。
  - “刷新保活状态”重新读取状态与日志。
  - “打开系统应用详情（电池/后台管理）”按多个兼容 Want 依次尝试：先 `com.huawei.hmos.settings` + `abilityName=...MainAbility` + `uri=application_info_entry` + `pushParams`，再 `settingsParamBundleName`，最后隐式 action；全部失败时 toast 给出手动路径。
- 真机：点击后成功拉起系统设置中的 sing-box 应用详情页（系统设置进程 PID 25746，页面显示 sing-box / 版本 1.1.20），截图已归档；后续由用户在该页面自行调整后台活动/耗电策略。
- 诚实说明：鸿蒙没有面向三方应用的通用后台 ServiceExtension（service/appService 需系统特权/ACL），本应用不能“优化整个鸿蒙手机”或干预其它软件；本页只能展示状态、引导官方系统设置，不能代替系统白名单，也不能保证极端低内存/强制停止下永生。

### 三、回归测试

- 新增 `tools/audit-round37.cjs`：**8 项检查全部通过**。
- 全量 `tools/audit-*.cjs` + `tools/test-*.cjs`：**PASS=46 / FAIL=0**。
- 本轮因行为/构建配置有意变化而更新的测试：
  1. `audit-round17.cjs`：keeperGlobals 增加 `isLocalProxyActive`，needsBackground 真值表扩为 VPN/Tailscale 本地/远程/本机代理 16 组。
  2. `audit-round27.cjs`：`loadUiSettings` 提前到 refreshState 之前（refreshState 需要先知道 localProxyOnly），断言改为 settingsBeforeNodes/settingsBeforeDash/settingsBeforeConfigs。
  3. `audit-round31.cjs`：看门狗链式播种/分类间隔更新为 2min 播种、restart 1min、failed-fresh 2min、grace 2min、budget 10min。
  4. `audit-round32.cjs`、`audit-round33b.cjs`：handleVpnLost 拆分出 `beginVpnRestartAfterLoss`，行为测试类包含该 helper；原有 400ms/冷却语义保持（null 心跳仍走旧路径）。
  5. `audit-round33.cjs`：UI 断言从“保持静态 import”改为“已移除静态 import、kb 使用 loadUiKernelApi、KernelUiModules 含 loadNativeModule”；构建配置断言从“无 runtimeOnly”改为“已声明两个内核包”。
- 测试命令：`$env:ARKTS_TYPESCRIPT='E:/Program Files/Huawei/DevEco Studio/tools/arktsdoc/node_modules/typescript'` + `E:/1/tools/node-v24.23.0-win-x64/node.exe`，工作目录 `E:/1/github`。

### 四、构建与发布校验

- 临时使用本地忽略的 `build-profile.signed.bak.json5` 覆盖 `build-profile.json5`，构建脚本在 finally 还原（`signingConfigs: []` 已验证）。
- 最终构建：**BUILD SUCCESSFUL**；signed HAP 138,525,846 字节，unsigned HAP 137,416,519 字节。
- `verify-release.ps1 -ExpectKernel dual`（signed）与 `-AllowUnsigned`（unsigned）：**PASS（0 项警告）**；必需条目齐全、双内核 1.15.0-beta.6-reF1nd.1 + 1.15.0-beta.6（两个 .so 122.9 MB）、无 probe/bak/sourceMaps、config/vpn-config 净化、无敏感串、仅回环明文、签名有效；module.json debug=false。
- 最终哈希（也已写入 dist 与文档校验和文件）：
  - signed `7b4e44c2fcfed1c0cb0310b74d3ebf540bedbeca81024a74f80ffe3ffb514dd5`
  - unsigned `a07fb7f873a3c97d5e7acf5c24902e2928c6c102811117344bf6ccef629f7346`

### 五、真机验证记录

设备：7NZBB26907001385（CAS-AL50，HarmonyOS 7.0.0.130，API 26）。最终 signed 包（7b4e44c2...）通过 `hdc install -r` 安装；`bm dump` 显示 1.1.20 / 1000030 / debug=false。

1. **空载 UI 内存**：最终包 force-stop + aa start 后仪表空闲，UID 进程 PID 32436：VmRSS 109,188 kB、Threads 36、PSS 46,250 kB、.so PSS 7,942 kB（fix36 对照 141,560 kB / PSS 79,852 kB / .so 35,175 kB）。
2. **保活与电池优化中心**：设置页新增行截图；进入保活页显示当前状态与建议；点击系统应用详情按钮成功打开系统设置 sing-box 页面（显示 1.1.20）。
3. **本机代理**：服务模式切到本机代理，点击启动后“已启动”、隧道 0（无 VPN 标志）；`local-proxy-active.json` pid=32309 活跃；按 Home 后 watchdog.log 出现 `continuous task started (dataTransfer) id=272`；回前台停止后 `continuous task stopped id=272`、标记 false。
4. **VPN 模式**：启动后 vpn-desired on、vpn-state running、:vpn 进程存在；按 Home 后系统长时任务 id=273 启动；用 `aa stop-service VpnExtAbility` 模拟扩展被杀，日志 `17:15:21.910 vpn lost` → `17:15:22.083 start accepted (auto=true)`（约 0.173 秒），新 :vpn 进程恢复，vpn-state 重新 running；之后在前台停止服务，最终 vpn-desired false、vpn-state stopped、local-proxy-active false、:vpn 进程消失。
5. **最终状态**：服务模式 VPN、服务状态 未启动、VPN 未启用；本机代理标记 false、desired false；UI 进程存活。
6. **授权说明**：设备此前已授予 VPN 权限；本轮未点击任何“允许使用 VPN”系统授权弹窗。验证后已停止服务并恢复 VPN 模式。

证据截图与文字摘录：`E:/1/文档/证据附件/singbox-1.1.6-fix37-*`（settings-entry、keepalive-page、keepalive-actions、system-app-details、local-running、final-vpn-stopped，以及 `singbox-1.1.6-fix37-device-evidence-20261231.txt`）。

### 六、残余风险与未做事项

1. **绝对“永不崩溃/永不掉线”不存在**：系统强制停止、极端低内存、用户划掉/清后台、系统撤销 VPN 权限，都可能终止应用；本应用能做的是降低被杀概率、扩展内自愈、UI 长时任务看护、重启后按 desired 自动恢复。
2. **看门狗不是实时守护**：真机 WorkScheduler 把 4102 链式任务拖到约 2 小时才触发；如果 UI 进程与 :vpn 扩展同时被系统杀掉，恢复可能需要等下一次 WorkScheduler 调度。没有系统特权无法实现更可靠的后台常驻服务。
3. **本机代理不自动恢复**：本轮只保证 UI 进程存活期间的后台保活；如果系统杀掉 UI 进程，本机内核随进程消失，重新打开 App 不会自动重启本机代理（VPN desired 会自动恢复）。
4. **内核原生崩溃**：若 Go 内核因内部 goroutine panic 或 native 崩溃导致 :vpn 扩展进程直接退出，扩展进程内自愈无法运行；本轮未重编 Go 内核库（仍沿用现有双内核产物），需靠 UI 的快速重启路径恢复（本轮已验证外部强停扩展可 0.173 秒拉起）。上轮报告中的 Go 侧 busy/download/banner 等残余项仍在。
5. **第三方应用/系统范围**：本应用不能修改或优化其它软件、不能设置系统电池白名单、不能创建通用常驻 ServiceExtension；“保活与电池优化”页只提供合规的状态展示与官方系统设置入口，用户仍需在系统页面手动允许后台活动/关闭省电限制。
6. **授权与合规**：VPN 启动仍由系统 VPN 权限控制；本轮未代替用户点击授权弹窗，最终已停止 VPN 并恢复 VPN 模式。
7. fix36 报告中的其它残余（订阅/OVPN 整包内存读取、Tailscale 通知对账、SSH banner 长度等）本轮未扩大范围修改，详见上一份报告。

### 七、本轮变更文件

- 新增：`harmony/Demo/entry/src/main/ets/common/KernelUiModules.ets`、`harmony/Demo/entry/src/main/ets/common/LocalKernelActive.ets`
- 修改：`harmony/Demo/entry/src/main/ets/pages/Index.ets`、`entryability/EntryAbility.ets`、`vpnextension/VpnExtAbility.ets`、`common/WatchdogWork.ets`、`watchdog/WatchdogExtension.ets`、`harmony/Demo/entry/build-profile.json5`
- 测试：新增 `tools/audit-round37.cjs`；更新 `tools/audit-round17.cjs`、`audit-round27.cjs`、`audit-round31.cjs`、`audit-round32.cjs`、`audit-round33.cjs`、`audit-round33b.cjs`
- 工作树仍保留 fix35/fix36 未提交改动；本轮未创建 git 提交。`build-profile.json5` 已恢复为 `signingConfigs: []`（只在本地构建时临时使用签名备份）。

### 八、交付物

- 最终包：`E:/1/dist/HarmonyOS-sing-box-1.1.6-unsigned.hap`、`E:/1/dist/HarmonyOS-sing-box-1.1.6-debug-signed.hap`
- 校验和：`E:/1/dist/*.sha256`、`E:/1/dist/SHA256SUMS-1.1.6-fix37.txt`、`E:/1/文档/SHA256SUMS-1.1.6-fix37.txt`
- 本报告：`E:/1/文档/HarmonyOS-sing-box-1.1.6-存活优先加固报告-20261231.md`
- 证据：`E:/1/文档/证据附件/singbox-1.1.6-fix37-*`
- 旧件备份：`E:/1/tmp/dist-1.1.6-fix36/`（fix36 最终包与校验和）、`E:/1/tmp/dist-1.1.6-pre-fix36/`（更早 1.1.6 包）

---

<a id="part-4"></a>

> 原文件：[HarmonyOS-sing-box-1.1.7-深度审计与修复报告-20261231.md](HarmonyOS-sing-box-1.1.7-深度审计与修复报告-20261231.md)

## HarmonyOS sing-box 1.1.7（fix38）深度审计、修复与验证报告

- 日期：2026-12-31（Asia/Shanghai）
- 审计对象：`E:\1\dist\HarmonyOS-sing-box-1.1.7-unsigned.hap`、`E:\1\dist\HarmonyOS-sing-box-1.1.7-debug-signed.hap`
- 源码根：`E:\1\github`（HEAD `639eeba`，工作树含 fix35～fix38 未提交改动）
- 应用：`com.singuedene.singbox`
- 最终内部版本：`1.1.21` / `versionCode 1000031`（初始 1.1.7 实为 `1.1.20 / 1000030`）
- 构建：release（`debug=false`，`buildMode=release`，无 `sourceMaps.map`）
- 真机：`7NZBB26907001385`（HarmonyOS 7.0.0.130 / API 26）

### 一、结论摘要

1. **初始 1.1.7 不是新构建**：两个 1.1.7 包与上一轮 1.1.6 fix37 公布的最终哈希完全一致（unsigned `A07FB7...F7346`、signed `7B4E44...14DD5`），且两个 `.sha256` 伴随文件内容仍写着 `HarmonyOS-sing-box-1.1.6-*.hap`；内部版本也仍是 `1.1.20 / 1000030`，不构成可升级的新版本。已修：版本提升为 `1.1.21 / 1000031`，重新构建、重新验签、重新生成 sidecar 与校验和清单。
2. **旧发布校验存在门禁失效**：`build.ps1` 在 release 模式也无条件传 `-AllowDebug` 且只抽查“最新一个”HAP；`verify-release.ps1` 只凭检测到签名块就报“已签名”，不核验签名结果、摘要、sidecar 文件名、版本或 zip 路径安全。已修。
3. 在 46 套既有回归（修复前 46/46 通过）之外，本轮新增并修复 **22 组问题（F38-1～F38-22）**，覆盖发布完整性、VPN 自愈/看门狗并发、Clash 密钥锁、致命错误误判、VPN 文件下单串行、设置/导出/分享边界、Tailscale 下载/通知/SSH/ping、SIP002/OVPN/provider/订阅性能与上限。
4. 最终验证：**47/47 套回归全部通过**（新增 `audit-round38.cjs` 13 项）；release 构建 **BUILD SUCCESSFUL**；两个最终 HAP 通过强化后的 `verify-release.ps1`（含 sidecar、版本、签名摘要，**PASS / 0 警告**）；签名包已真机安装、启动并确认内部版本 `1.1.21 / 1000031` 与仪表页正常显示。
5. 诚实边界：真机只做安装/启动/主页冒烟，**未启动 VPN 或本机代理，未触发系统 VPN 授权弹窗**；数据面与联网功能由 Node 行为测试、静态回归、构建与验签覆盖，不能等同于本轮 VPN 真机全链路复验。

#### 最终包（替换前基线 → 修复后）

| 文件 | 基线 SHA-256 / 大小 | 最终 SHA-256 / 大小 |
| --- | --- | --- |
| `HarmonyOS-sing-box-1.1.7-unsigned.hap` | `A07FB7F873A3C97D5E7ACF5C24902E2928C6C102811117344BF6CCEF629F7346` / 137,416,519 字节 | `F93201F295940082C72BC660A3DE59CACD677189FCB0B34A822E28CE08300E91` / 137,433,923 字节 |
| `HarmonyOS-sing-box-1.1.7-debug-signed.hap` | `7B4E44C2FCFED1C0CB0310B74D3EBF540BEDBECA81024A74F80FFE3FFB514DD5` / 138,525,846 字节 | `F1DE3D33E31177C067CA514D739A2D17D1B9715CA064D48CEE3E6EDAFC37515D` / 138,541,201 字节 |

> `-debug-signed` 是沿用的命名，指“本地调试证书签名”；实际是 release 构建（`debug=false`），不是 debug 包。

### 二、基线物证与包体审计

- 解包 unsigned 基线 HAP：309 个条目，条目未压缩总量 137,363,873 字节；ZIP 全部为 stored（compress_type=0，无加密条目）。
- 主要原生库：`libkernel_official.so` 68,381,544 B、`libentry.so` 60,526,120 B、`libc++_shared.so` 1,262,504 B；`ets/modules.abc` 1,078,680 B。
- ELF 加固：三个库均为 AArch64 `ET_DYN` 共享对象；`GNU_STACK` 为 `RW`（无执行位）、存在 `GNU_RELRO`、`FLAGS/FLAGS_1` 含 `BIND_NOW/NOW`，符号绑定立即解析。
- `module.json`（基线）：`versionName=1.1.20`、`versionCode=1000030`、`debug=false`、`buildMode=release`、target/min API 26；声明权限仅 `INTERNET`、`GET_NETWORK_INFO`、`KEEP_BACKGROUND_RUNNING`。
- 导出组件：`EntryAbility`（home）、`TaildropShareAbility`（share，接收 file scheme 的通用文件/文本/图片/音视频/超链接）、`VpnExtAbility`（vpn，系统拉起）；`WatchdogExtension` 未导出。
- 网络配置：`base-config.cleartextTrafficPermitted=false`，仅 `127.0.0.1` 与 `localhost` 允许明文；与 Clash 控制 API 的本地回环使用一致。
- 打包卫生：未发现 `sourceMaps.map`、`execprobe`、`libexecbin`、`libgoprobe`、`*.bak`；随包 `config.json`/`vpn-config.json` 节点为占位域名/全零 UUID，无写死绝对路径、无内联 clash secret。
- 旧校验能放过初始 1.1.7 的原因不是上述条目缺失，而是**发布元数据与校验逻辑未被测试覆盖**：`build.ps1` 放宽 debug 检查、`verify-release.ps1` 不核验 sidecar/内部版本/真实签名状态。
- 修复前基线回归：46/46 脚本通过（说明旧测试集对上述发布层与并发边界存在盲区）。

### 三、本轮发现与修复（F38-1～F38-22）

#### A. 发布完整性与工具门禁

**F38-1（高）1.1.7 产物与 1.1.6 fix37 相同，sidecar 指向旧文件名，内部版本未增长**

- 证据：初始两包哈希与 1.1.6 fix37 报告最终哈希一致；`*.1.1.7*.sha256` 内容文件名仍为 1.1.6。
- 修复：`AppScope/app.json5`、`harmony/Demo/build-profile.json5` 及本地忽略的 `build-profile.signed.bak.json5` 同步提升为 `versionCode 1000031 / versionName 1.1.21`；重新构建 release unsigned/signed；用 `write-sha256.ps1` 以最终文件名重写两个 sidecar；生成 `SHA256SUMS-1.1.7-fix38.txt`。
- 验证：最终 HAP `module.json` 与真机 `bm dump` 均为 `1.1.21 / 1000031`；sidecar 摘要与文件名均通过强化校验。

**F38-2（高）build.ps1 在 release 模式传 `-AllowDebug`，且只校验其中一个 HAP**

- 位置：`harmony/Demo/build.ps1`。
- 根因：`& $verify -Hap $hap -AllowUnsigned -AllowDebug` 使 debug 门禁失效；只取最新一个文件可能校验到旧产物/漏掉另一变体。
- 修复：构建前记录开始时间，只校验本次新产出的 HAP 列表；改用品哈希参数集传参，仅在显式 `-BuildMode debug` 时加入 `AllowDebug`；若本次没有新 HAP 直接失败。
- 验证：最终 signed 构建日志中同时校验 signed/unsigned 两个包并 PASS；round38 静态断言覆盖。

**F38-3（高）verify-release.ps1 将“发现签名块”当作“签名有效”，且不校验 sidecar/版本/zip 条目安全**

- 位置：`tools/verify-release.ps1`。
- 根因：旧 `Test-Signed` 只匹配 `Find Hap Signing Block success`；不检查 `verify-app` 退出码、证书链/摘要成功标记、sidecar 文件名、期望内部版本、zip 路径穿越/重复条目。
- 修复：
  - 必须 `exit=0` 且同时命中 `verify-app success`、`Verify success` 且不含 `Verify failed/verify-app failed`，才返回 `signed`；有签名块但验签失败返回 `invalid` 并计 FAIL；
  - 新增 `-ExpectedVersionName`、`-ExpectedVersionCode`、`-RequireSidecar`；
  - 若存在伴随 `.sha256`，校验单行格式、摘要与 HAP 实际哈希一致、文件名与 HAP basename 一致；
  - 解包前拒绝绝对路径、`..` 穿越、盘符/控制字符条目与重复条目；
  - 签名验证临时文件改为唯一 UUID 名并清理。
- 验证：对初始 1.1.7 运行时会明确报 `.sha256 指向的文件名过期：...1.1.6...` 并 FAIL；最终两包 `-RequireSidecar -ExpectedVersionName 1.1.21 -ExpectedVersionCode 1000031` PASS / 0 警告；有效签名包识别为“已签名”。（未用篡改包做无效签名动态复现，该分支目前由代码路径与规则检查覆盖。）

#### B. VPN 生命周期、自愈与看门狗

**F38-4（高）自愈升级未作废旧连接轮次，旧 poll 可在 teardown 后把空壳写回 RUNNING**

- 位置：`vpnextension/VpnExtAbility.ets`（`healRebuild`、`pollKernelState`、`escalateHeal`）。
- 根因：自愈升级只增加 `healSeq`，未增加 `connGen`；旧 poll 在 round2 的 `openConnection` 执行前读到旧内核状态 2，可能调用 `onKernelRunning`，把已无连接的状态标 RUNNING 并使 round2 回调因 seq 不匹配退出。
- 修复：`healRebuild` 在 `sbStop`/销毁连接前先 `this.connGen++`，使旧 poll/create/retry 全部失效；round2 重新 `openConnection` 时再递增。
- 验证：round38 静态断言 `connGen++` 位于 `sbStop()` 之前；既有 round32/36/37 自愈行为断言通过。

**F38-5（中高）进入 STARTING 不刷新 `since`，看门狗把刚开始的自愈误判为“启动卡死 >90s”**

- 位置：`VpnExtAbility.ets`（`selfHeal`、`startKernelWithTun`）与 `watchdog/WatchdogExtension.ets`。
- 修复：两个进入 `VPN_PHASE_STARTING` 的转换都设置 `this.since = Date.now()` 后再写心跳；看门狗原有按 `since` 判活逻辑即可得到正确启动年龄。
- 验证：round38 静态顺序断言；既有 round35 F35-11/round37 F37 启动年龄测试通过。

**F38-6（中高）扩展缓存 `clashApiBase` 只在 onCreate 取一次，重建 active 配置换了控制端口后仍打旧端口**

- 位置：`VpnExtAbility.ets`（`startKernelWithTun`）。
- 修复：读取/重建 `vpn-active.json` 后、`sbStart` 前执行 `this.clashApiBase = vpnClashApiBase(this.dirPath)`，使探针、统计、代理查询、延迟/动作请求使用最终落盘控制器地址。
- 验证：round38 静态顺序断言；配置端口相关既有测试通过。

**F38-7（中高）看门狗“读 desired=true → 拉起”与用户停止存在竞态，且重排前不复查**

- 位置：`WatchdogExtension.ets`（`checkAndHeal`、`scheduleNext`、`startVpnExtension`）。
- 修复：`startVpnExtension` 返回 boolean，紧邻 `startVpnExtensionAbility` 前最后一次 `isVpnDesired(dir)` 复核，失败返回 false；`checkAndHeal` 收到 false 返回 `stop` 不再报 restart；`scheduleNext` 在非 stop 分类时重读 desired，off 时转 `stop` 并只停链、不排下一拍。
- 验证：round38 静态断言；round31 调度映射回归已补 `isVpnDesired` 桩并通过。

**F38-8（中高）Clash 密钥锁 300ms 后由非持有者无条件删除，可能活锁误删/双写不同 secret**

- 位置：`common/KernelConfig.ets`（`ensureClashSecret`）。
- 修复：引入 `reclaim` 原子标记串行化陈旧锁回收；只有锁 mtime 超过租约 2500ms 才允许回收（HarmonyOS `Stat.mtime` 单位为秒，代码按 `mtime * 1000` 换算；测试桩同步为秒语义）；等待循环 12 次×300ms；保持原子 mkdir 选主与最终以磁盘值为准。
- 验证：round38 行为测试构造“无 secret 的新鲜锁”，断言等待至少 1200ms 才回收、最终返回 64 位 hex、锁与 reclaim 标记均清理；round36 用 5 秒前旧时间戳验证陈旧锁可回收。

**F38-9（中高）泛化“内核启动失败：”被当永久错误，绕过第 37 轮冷却重试并永久 desired=false**

- 位置：`pages/Index.ets`（`isFatalConfigError`）与 `WatchdogExtension.ets`（`isPermanentFailure`）。
- 根因：数组包含 `'内核启动失败：'`、`'随包 vpn-config.json'` 等宽泛子串；扩展对所有 sbStart/create 失败都会加统一前缀，端口暂占/内存压力也被判死。
- 修复：移除泛化前缀，仅保留具体配置错误项（`parse config`、`create instance`、`unknown field/option`、`outbound not found`、`随包 vpn-config.json 解析失败`/`顶层必须是 JSON 对象` 等）。
- 验证：round38 行为测试 `isFatalConfigError('内核启动失败：bind: address already in use')` 与内存失败均返回 false，带 `parse config` 的配置错误为 true；watchdog 同类行为一致。

**F38-10（中高）VPN 文件下单单槽 `action-req.json` 被并发覆盖，第一单等不到响应**

- 位置：`pages/Index.ets`（新增 `vpnActionChain`、`sendVpnAction` 包装、`sendVpnActionOnce`）。
- 修复：用 Promise 门串行化所有 `sendVpnAction` 调用，轮到者才写单槽与轮询；`finally` 一定释放下一单；不改变扩展侧协议与 12 秒超时。
- 验证：round38 行为测试并发调用 `select`、`mode`，stub 扩展即时按请求 id 回包，断言两次都成功、写盘顺序为 select→mode、两个 id 不同。

#### C. UI、导出与分享

**F38-11（中）`loadUiSettings` 遇到 `null`/对象型字符串字段会抛异常并中止整份设置加载**

- 位置：`pages/Index.ets`（`loadUiSettings`）。
- 修复：`updateSource/updateChannel/ghToken/chatTheme/activeConfig/remoteJson` 先做 `typeof === 'string'` 校验，非法字段保留默认值并继续读取其余字段。
- 验证：round38 静态断言 + 既有设置加载回归通过。

**F38-12（中）配置导出写失败留下半截目标文件**

- 位置：`pages/Index.ets`（`shareConfigFile`）。
- 修复：记录 `targetUri/targetTouched`，打开目标后任何写失败/短写/关闭异常都在 catch 中 best-effort `unlinkSync(targetUri)`，避免留下损坏 JSON；正常导出提示不变。
- 验证：round38 静态断言。

**F38-13（中）Taildrop 分享文本只有单条 8 MB 上限，无总量预算，最多可写近 800 MB cache**

- 位置：`shareextension/TaildropShareAbility.ets`。
- 修复：增加 `MAX_SHARED_TOTAL_BYTES = 16 MB`；先在 UTF-16 长度层面挡掉明显超单条上限的文本避免先分配大 Buffer；每条编码后先检查 `totalTextBytes + enc.length`，超总预算即告警并 `break`。
- 验证：round38 静态断言；原分享功能测试通过。

**F38-14（高）Taildrop 下载失败会先 TRUNC 并删除用户已有目标文件**

- 位置：`common/TailscaleFiles.ets`（`download`、`save`）、`components/TailscaleTools.ets`（打开/分享下载调用）。
- 根因：file-open 后先以 TRUNC 打开最终目标，再校验 Size/逐块读取；失败清理又删除目标，网络中途失败导致原文件不可恢复。
- 修复：先校验对端声明 Size 为有限非负整数；先写同目录唯一 `.taildrop-part-<uuid>.tmp`（picker URI 场景写 `cacheDir/taildrop` 暂存），完整读取、偏移/累计校验、关闭成功后才 `renameSync` 覆盖本地目标；rename 不支持时退回 `copyFileSync` 到 picker URI；失败只删临时文件，绝不删用户目标。
- 验证：`test-harmony-audit.cjs` 更新为真实临时文件语义：成功逐字节一致；错误偏移前预置目标内容，断言旧内容完整保留、临时文件已清理且目标未删除。

#### D. Tailscale 终端、通知与字体

**F38-15（中高）关闭/重开通知会把全部历史 send/SSH 终态反复推送，且残留通知清理失败被记为“已清空”**

- 位置：`common/TailscaleNotifications.ets`。
- 修复：
  - 新增 `jobsBaselinePending`：首次启用、从关闭/系统权限关闭恢复、服务失效、目录切换后将现存任务当前状态写入 `seen` 但不发布历史终态；之后只有状态变化才通知；
  - 每 tick 统计仍存在的 endpoint/job key，`pruneSeen` 对消失任务取消通知并删除账本；SSH 退出通知 key 修正为 `job.ID + '-exit'` 以与 seen/cancel 对齐；
  - `applyNotificationPreference` 只有本轮所有 cancel 成功才置 `disabledNotificationsCleared=true`，失败保持 false 下一 tick 重试。
- 验证：round38 行为测试：首 tick 无历史发布 → 新增完成发布 1 次 → 关/开不重播 → 移除任务产生 cancel → 再新增只通知新事件（计数 2）；`test-tailscale-boundaries.cjs` 覆盖失败重试与成功幂等。

**F38-16（高）SSH 大批量输入遇 Go 桥接队列满直接丢失当前及后续块**

- 位置：`components/TailscaleTerminalView.ets`（`send`）。
- 修复：对每块 `ssh-input` 识别 `Terminal input is busy`，同一块有界退避重试（最多 120 次，50～300ms），保持 `writes` 链顺序；组件销毁或 `phase === 'finished'` 时停止重试；其它错误仍立即上抛。
- 验证：round38 行为测试第 2 块首次抛 busy 后成功，调用序列为 `87380,10,10,10` 且顺序/内容正确；会话 finished 场景只尝试 1 次即停。

**F38-17（中）ping 只按 ID 绑定且取消失败先清引用；切换设备仍显示旧 ping**

- 位置：`components/TailscaleTools.ets`（`pingPeerID`、`ping()`、`selectPeer`、`stopPing`、peer/self/endpoint 切换入口、openRequested/sshTargets）。
- 修复：ping() 额外校验 `PeerID` 与 `Tag`；切换 peer/端点/openRequested/sshTargets/action 前取消旧 ping；`stopPing` 冻结当前 client 与 jobID，取消成功后才清 `pingJobID/pingTag/pingPeerID`，失败保留引用并提示可再次点击重试，`pingStopping` 防重入。
- 验证：round38 静态断言；未用真实 Tailscale 服务复现 ping 取消，残余处见第六节。

**F38-18（中）移除字体先删文件后保存，保存失败回滚出指向已删除字体的偏好**

- 位置：`components/TailscaleTerminalSettings.ets`（字体“移除”）。
- 修复：先更新偏好并 `save()`，仅保存成功后 `unlinkSync(path)`；保存失败时磁盘旧偏好与文件仍在，不会产生悬空 fontPath；删除失败最多留下孤儿文件。
- 验证：round38 静态顺序断言；既有字体导入/上限测试通过。

#### E. 订阅/OVPN 解析与性能

**F38-19（高）合法 SIP002 `ss://...host:port/?plugin=...` 因尾部 `/` 被全部丢弃**

- 位置：`common/Subscriptions.ets`（`parseShadowsocksLink`）。
- 修复：仅在带 `@` 的 SIP002/明文分支，对去除 query 后的 `hostPort` 去掉恰好一个尾 `/`；legacy `ss://base64(method:pass@host:port)` 分支不动，避免破坏 base64 字符。
- 验证：round38 行为测试带 plugin、无 plugin 尾斜杠、IPv6 尾斜杠均保留并端口 8388；round23/36 的 SS 用例通过。

**F38-20（高）provider 形态识别仅凭 scheme 前缀放行空壳内容，会覆盖正常 provider**

- 位置：`common/Subscriptions.ets`（`hasProviderLink`、新增 `isPlausibleOtherProviderLink`/`isPlausibleAuthorityLink`）。
- 修复：vless/trojan/ss 必须真正通过 `parseOneLink`；vmess 要求 base64 JSON 中有效 server+port+id（或带 @ 的 URI 主机）；hysteria/hysteria2/hy2/tuic/anytls 做主机+端口/可选 userinfo 的最小结构校验；保留原始大小写，避免破坏 base64。
- 验证：round38 行为测试 `vless://`、`hy2://`、base64 包裹的空 vless 均 false，真实 vmess/hy2/合法 vless 为 true；原 round23 测试夹具已改为真实有效 vmess（含 add/port/id）。

**F38-21（中）OVPN 相对重定向把 query/fragment 当目录；无路径 origin-only base 还受 scheme 斜杠干扰**

- 位置：`common/OvpnImport.ets`（`toAbsoluteUrl`，已导出便于测试）。
- 修复：先按 `#`、`?` 顺序剥掉 base 的 fragment/query 得到 `cleanBase`，再提取 origin；仅当最后一个 `/` 位于 origin 之后才按目录拼接，否则用 `origin + '/'`；绝对/根/协议相对行为保持，调用处仍强制 https。
- 验证：round38 行为测试 query 含 `/`、fragment 含 `/`、无路径带 query、根路径、绝对地址 5 组结果精确；既有 round35/36 OVPN 重定向/大小回归通过。

**F38-22（高）官方静态订阅 tag 去重最坏 O(N³)，且节点数量无上限，超大订阅可拖死 UI**

- 位置：`common/Subscriptions.ets`（`MAX_SUBSCRIPTION_NODES=5000`、`parseNodeLinks`、`buildStaticSubscriptionConfig`）。
- 修复：JSON/SIP008/逐行链接解析在超过 5000 个有效节点时抛错拒绝整份内容（保留原 provider 不被覆盖）；tag 去重改用 `Set<string>` 占用表 + `Map<string, number>` 原 tag 后缀计数，后缀跳过已占用项，O(1) 均摊；后续 validTags 查重也改 Set。
- 验证：round38 行为测试 5000 个同名 tag 在 3 秒阈值内完成、tags 数=唯一数=5000、最后一个为 `A #5000`；追加第 5001 个时抛含“上限/5000”的错误。

### 四、测试与验证记录

#### 1. 回归脚本

- 修复前基线：`tools` 下 46 个 `audit-*.cjs`/`test-*.cjs` 全部通过（46/46）。
- 修复后最终：**47/47 通过（0 失败）**，含新增 `tools/audit-round38.cjs` 的 **13/13** 项。
- 新增 round38 覆盖：发布门禁/版本、Clash 密钥新鲜锁租约、自愈代次/since/Clash base、看门狗 desired 二次确认、SIP002、provider 校验、节点上限/线性去重、OVPN 重定向、致命错误分类、VPN 下单串行、SSH busy 重试、通知历史基线/撤回、界面/分享卫生。
- 因有意行为收紧/接口变化同步更新的旧测试：
  - `audit-round23.cjs`：VMess 夹具补成有效 add/port/id；provider 形态校验加强。
  - `audit-round26～34.cjs`（10 个）：版本断言 `1.1.20/1000030` → `1.1.21/1000031`。
  - `audit-round31.cjs`：scheduleNext 测试桩补 `isVpnDesired: () => true`，并保留新增 desired 复查。
  - `audit-round36.cjs`：Clash 陈旧锁测试改为旧 mtime，静态断言匹配 reclaim/租约新实现。
  - `test-harmony-audit.cjs`：下载夹具支持真实临时文件；失败断言从“目标被删除”改为“旧目标保留、仅临时文件被删”。
  - `test-tailscale-boundaries.cjs`：通知清理失败不再被吞，断言重试与 `disabledNotificationsCleared=false`。
  - `tailscale-test-support.cjs`：`statSync` 桩的 `mtime` 对齐设备秒语义（保留 `isFile` 等原型方法）。

#### 2. 构建与发布校验

- release unsigned 构建通过；最终 signed 构建日志：**BUILD SUCCESSFUL in 19 s 172 ms**，产出 signed 135,294 KB / unsigned 134,213 KB（磁盘显示单位）。
- 最终 `verify-release.ps1`（对 `E:\1\dist` 两个包，`-ExpectKernel dual -AllowUnsigned -RequireSidecar -ExpectedVersionName 1.1.21 -ExpectedVersionCode 1000031`）：**PASS（0 项警告）**。两个包均通过：sidecar 文件名/摘要一致、必需条目齐全、双内核 `1.15.0-beta.6-reF1nd.1 + 官 1.15.0-beta.6`、无调试题材/sourceMap、内部版本 1.1.21/1000031、release 构建、随包配置净化、无命中敏感串、仅回环明文；signed 包“已签名”、unsigned 包“未签名（允许）”。
- 关键条目哈希/符号：`libentry.so` 与 `libkernel_official.so` 等原生库未重编，仍沿用 beta.6 双内核；本轮改动集中在 ArkTS/工具脚本，未改 Go 内核源码。

#### 3. 真机冒烟

- 设备：`7NZBB26907001385`（USB Connected）。
- 安装最终 signed 包：`hdc -t <dev> install -r ...` → **install bundle successfully**。
- 启动：`aa start -a EntryAbility -b com.singuedene.singbox` → **start ability successfully**；主进程存活。
- `bm dump -n com.singuedene.singbox`：`versionCode=1000031`、`versionName=1.1.21`、`debug=false`、`bundleName=com.singuedene.singbox`。
- UI 采集：`uitest dumpLayout` 成功（73,171 B）；`uitest screenCap` 成功（153,849 B）；截图显示仪表页“配置 1 / 本地配置”及编辑/分享/底部导航正常，无白屏闪退。
- 边界：未启动 VPN/本机代理，未触发系统 VPN 授权弹窗；因此本轮不声称已复验 VPN 数据面或 Tailscale 运行时。

### 五、最终交付物

| 类别 | 路径 | SHA-256 / 说明 |
| --- | --- | --- |
| 未签名 release HAP | `E:\1\dist\HarmonyOS-sing-box-1.1.7-unsigned.hap` | `F93201F295940082C72BC660A3DE59CACD677189FCB0B34A822E28CE08300E91`；137,433,923 B |
| 本地调试证书签名 release HAP | `E:\1\dist\HarmonyOS-sing-box-1.1.7-debug-signed.hap` | `F1DE3D33E31177C067CA514D739A2D17D1B9715CA064D48CEE3E6EDAFC37515D`；138,541,201 B |
| 单包校验和 | `E:\1\dist\HarmonyOS-sing-box-1.1.7-unsigned.hap.sha256`、`...-debug-signed.hap.sha256` | 文件名已由 1.1.6 修正为 1.1.7，摘要已重算 |
| 合并校验和 | `E:\1\dist\SHA256SUMS-1.1.7-fix38.txt`、`E:\1\文档\SHA256SUMS-1.1.7-fix38.txt` | 两行 `<HEX> *<filename>` |
| 本报告 | `E:\1\文档\HarmonyOS-sing-box-1.1.7-深度审计与修复报告-20261231.md` | 本文件 |
| 修复前基线备份 | `E:\1\tmp\audit-1.1.7\baseline\` | 原 1.1.7 HAP 与旧 sidecar（可回溯） |
| 仓库态配置备份 | `E:\1\tmp\audit-1.1.7\build-profile.repo.json5` | 构建前仓库 profile；构建后已恢复（`signingConfigs: []`） |

#### 证据附件（`E:\1\文档\证据附件\`）

- `singbox-1.1.7-fix38-home.png`：最终 signed 包真机仪表页截图。
- `singbox-1.1.7-fix38-layout.json`：同页面 uitest 布局树。
- `singbox-1.1.7-fix38-device-evidence-20261231.txt`：安装/启动/版本验证文字证据与边界声明。
- `singbox-1.1.7-fix38-build-signed.log`：最终 signed release 构建与双包校验日志。
- `singbox-1.1.7-fix38-verify-final.log`：最终 dist 两包强化校验日志（PASS/0 警告）。
- `singbox-1.1.7-fix38-final-regression.txt`：47/47 回归汇总。

### 六、残余风险与未做事项

1. **订阅/OVPN 下载仍先由系统 HTTP SDK 整包接收再转字符串，再检查 8 MB/2 MB 上限**：本轮未迁移到 `requestInStream` 流式累计并在超限时立即 `destroy`；恶意超大响应/无限流仍可能在接收阶段造成内存峰值。保留旧 provider 不被覆盖的保护已存在，但内存峰值风险未消除。
2. **picker URI 的最终落盘阶段仍非严格事务**：Taildrop 下载已先写完整临时文件，网络失败不会破坏已有目标；但当 rename 不支持、退回 `copyFileSync` 到系统文档 URI 时，若最终复制中途失败，目标仍可能被部分覆盖。要彻底消除需平台文件提供方的原子替换能力或备份/回滚协议。
3. **少数后台取消仍为 fire-and-forget**：`TailscaleFiles` 的 `file-close`、SSH 失效分支的即时 `job-cancel`、下载/通知个别清理调用失败后没有持久重试；主流程的 ping 停止与通知 cancel 已改为可重试/保留句柄，但极端 IPC 失败下 Go 侧任务槽仍可能延迟释放直到服务重启。
4. **终端外观配置并发**：`TailscaleTerminalView.configure()` 未串行化，导入字体导致 `FontFace.load()` 较慢时，快速切换深浅色可能出现旧配置后完成覆盖新主题；属 UI 外观竞态。
5. **Go/native 侧遗留（沿用上轮结论，未重编内核）**：Go `busy()` 对 download/孤儿 download job 的超时、SSH banner 长度上限、Native C++ 的少数组装边界未改；本轮 ArkTS 已补偿下载忙态、下载暂存与 SSH 输入重试，但不改变原生库本身行为。
6. **看门狗调度平台延迟**：WorkScheduler 可能把分钟级任务延后到约 2 小时；主要恢复仍依赖 UI 长时任务 + 扩展进程内自愈，看门狗只是最后兜底。
7. **HAP 全部条目 stored（compress_type=0）**：体积约 137.4 MB，未修改 hvigor 打包压缩策略，避免引入签名/运行时加载兼容风险；后续若需减小分发体积可单独评估。
8. **构建告警**：最终构建无错误，但仍有既有 ArkTS 告警（`getContext` 已弃用、部分调用可能抛异常提示等）；本轮未做全量告警清理。
9. **未做真机联网/VPN 复验**：本轮真机只验证安装、启动、版本与仪表页。系统 VPN 授权弹窗未被代替确认；VPN/本机代理/Tailscale 数据面需在设备上由用户授权后另行回归。
10. **强化校验的 `invalid` 签名分支**：已用有效签名与未签名包实测；未构造篡改签名块包做动态反例，后续可加入发布流水线负向用例。

### 七、复现命令

```powershell
$env:ARKTS_TYPESCRIPT='E:/Program Files/Huawei/DevEco Studio/tools/arktsdoc/node_modules/typescript'
$node='E:/1/tools/node-v24.23.0-win-x64/node.exe'
Set-Location 'E:\1\github'

# 全量回归（47 套）
Get-ChildItem .\tools -File | Where-Object { $_.Name -match '^(audit|test)-.*\.cjs$' } |
  ForEach-Object { & $node $_.FullName; if ($LASTEXITCODE -ne 0) { throw $_.Name } }

# 最终发布校验（两包 + sidecar + 版本）
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\verify-release.ps1 `
  -Hap 'E:\1\dist\HarmonyOS-sing-box-1.1.7-unsigned.hap','E:\1\dist\HarmonyOS-sing-box-1.1.7-debug-signed.hap' `
  -ExpectKernel dual -AllowUnsigned -RequireSidecar -ExpectedVersionName '1.1.21' -ExpectedVersionCode 1000031

# 真机安装/启动
$hdc='E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe'
& $hdc -t 7NZBB26907001385 install -r 'E:\1\dist\HarmonyOS-sing-box-1.1.7-debug-signed.hap'
& $hdc -t 7NZBB26907001385 shell aa start -a EntryAbility -b com.singuedene.singbox
```

> 构建脚本 `harmony/Demo/build.ps1` 使用本地忽略的 `build-profile.signed.bak.json5` 时会在结束时恢复仓库态 `build-profile.json5`；当前已恢复 `signingConfigs: []` 与本轮版本号。

### 八、本轮源码与工具变更清单

**产品 ArkTS 源码（相对 HEAD，含前轮未提交修复）**

- `harmony/Demo/entry/src/main/ets/vpnextension/VpnExtAbility.ets`：自愈 connGen/since、Clash base 刷新（本轮），并保留前轮自愈/销毁/动作代次等修复。
- `harmony/Demo/entry/src/main/ets/watchdog/WatchdogExtension.ets`：desired 二次确认、精确永久错误列表（本轮）。
- `harmony/Demo/entry/src/main/ets/common/KernelConfig.ets`：Clash 密钥租约/reclaim 锁（本轮）。
- `harmony/Demo/entry/src/main/ets/pages/Index.ets`：VPN 下单串行队列、致命错误精确化、设置逐字段类型校验、导出失败清理（本轮）。
- `harmony/Demo/entry/src/main/ets/shareextension/TaildropShareAbility.ets`：分享文本总预算（本轮）。
- `harmony/Demo/entry/src/main/ets/common/TailscaleFiles.ets`：暂存下载、目标保护、picker 暂存（本轮）。
- `harmony/Demo/entry/src/main/ets/common/TailscaleNotifications.ets`：历史基线/撤回对账/cancel 重试/exit key（本轮）。
- `harmony/Demo/entry/src/main/ets/components/TailscaleTerminalView.ets`：SSH busy 重试（本轮）。
- `harmony/Demo/entry/src/main/ets/components/TailscaleTerminalSettings.ets`：字体移除先存后删（本轮）。
- `harmony/Demo/entry/src/main/ets/components/TailscaleTools.ets`：ping 归属/取消失败保留、端点切换取消、下载暂存目录（本轮）。
- `harmony/Demo/entry/src/main/ets/common/Subscriptions.ets`：SIP002 尾斜杠、provider 校验、节点上限/线性去重（本轮）。
- `harmony/Demo/entry/src/main/ets/common/OvpnImport.ets`：相对重定向干净 base/origin 处理（本轮）。
- 版本文件：`harmony/Demo/AppScope/app.json5`、`harmony/Demo/build-profile.json5`（及未入库的 `build-profile.signed.bak.json5`）。

**构建/校验/测试工具**

- `harmony/Demo/build.ps1`：仅校验本次构建产物、hashtable 传参、debug 才允许 AllowDebug。
- `tools/verify-release.ps1`：签名真实性、sidecar、版本、zip 路径安全。
- 新增 `tools/audit-round38.cjs`（13 项）。
- 更新 `tools/audit-round23.cjs`、`audit-round26～34.cjs`、`audit-round36.cjs`、`test-harmony-audit.cjs`、`test-tailscale-boundaries.cjs`、`tailscale-test-support.cjs`。
- 工作树仍保留 fix35～fix37 尚未提交的前轮改动（`KernelUiModules.ets`、`LocalKernelActive.ets`、`audit-round35/36/37.cjs` 等）；本轮未创建 git 提交，未推送远端。

### 九、结论

初始 1.1.7 的“全绿校验”不能证明可发布：它实际是旧 1.1.6 产物的改名副本，旧门禁既未发现哈希/文件名/内部版本异常，也会放过 debug 放宽与签名假阳性。本轮先把发布链修成可信，再修复并发、状态机、文件事务、解析/性能和通知重放等高置信缺陷，最终以 47 套回归、双包强化校验、release 签名构建与真机安装启动形成证据闭环。剩余风险集中在流式下载内存峰值、少数平台 URI/后台清理失败路径、Go/native 侧未重编项以及真机 VPN 数据面尚未在本轮重新授权验证。

---

<a id="part-5"></a>

> 原文件：[HarmonyOS-sing-box-1.1.8-存活优先深度审计与修复报告-20261231.md](HarmonyOS-sing-box-1.1.8-存活优先深度审计与修复报告-20261231.md)

## HarmonyOS sing-box 1.1.8（fix39）存活优先深度审计与修复报告

- 日期：2026-12-31（Asia/Shanghai）
- 审计对象：`E:\1\dist\HarmonyOS-sing-box-1.1.7-unsigned.hap` 对应的源码与构建（基线内部版本 1.1.21 / 1000031）
- 源码根：`E:\1\github`，工程 `harmony/Demo`
- 应用：`com.singuedene.singbox`
- 本轮新内部版本：`1.1.22` / `versionCode 1000032`
- 构建：release（`debug=false`，`buildMode=release`）
- 优先级：用户指定“先保证 sing-box 不崩溃、不闪退、VPN 不掉线；其它软件崩溃/被杀也先保 sing-box 存活”
- 真机：`7NZBB26907001385`（已完成安装、启动、VPN 启停、后台保活、强停扩展恢复、本机代理自动恢复，详见第五节）

### 一、结论摘要

1. 以 1.1.7（内部 1.1.21）为基线，先确认既有 47 套回归全部通过，再围绕“存活/掉线/崩溃”做新一轮静态审计、行为测试与修复。
2. 本轮新增并修复 **19 组问题（F39-1～F39-19）**，主要集中在：
   - VPN 扩展：自愈冷却期间内核已死却仍报 RUNNING、探针 Promise 卡死导致存活检测永久失明、通知初始化异常阻断扩展启动；
   - UI 进程：500ms 看护定时器异常会杀死看护循环、UI 初始化异常会跳过看护定时器、VPN 模式误加载两套内核库、未处理 Promise、陈旧 `ui-bg` 标记冻结前台看护；
   - 长时任务/看门狗：`keepAliveOn` 陈旧标志无法对账重建、看门狗对“已存活但 FAILED/卡死 STARTING”的扩展只 start 不 stop、看门狗任务丢失无校验、保活操作队列无超时；
   - 状态持久化/竞态：`writeVpnDesired` 静默失败、旧会话在途 HTTP 回调覆盖新会话、重连预算文件损坏/未来时间戳 fail-open、本机代理 UI 进程重启后不自动恢复。
3. 最终验证：
   - ArkTS 静态检查（8 个改动文件）：通过（仅既有 warning，无 error）；
   - release 构建：**BUILD SUCCESSFUL in 14 s 765 ms**（最终复测版）；
   - 双 HAP 强化校验（sidecar + 版本 + 双内核 + 签名）：**PASS，0 项警告**；
   - 全量回归：**48 / 48 套通过**（原 47 套 + 新增 `audit-round39.cjs` 16 项）；
   - 真机：已在设备 `7NZBB26907001385` 完成安装/启动/VPN 启停/后台长时任务/强停扩展自动恢复/本机代理进程重启自动恢复；最终已切回 VPN 模式并停止服务。设备复测发现的后台每 2 秒重复 reconcile 问题也已当场修复并重新构建复测。
4. 关于“用鸿蒙插件优化手机/保活”：本应用是第三方应用，无法修改系统电池白名单、无法优化其它应用、无法创建通用常驻后台服务；应用内“保活与电池优化”页只能展示自身状态并拉起官方系统设置入口。相关能力本轮做了真实加固，但不做超出平台权限的承诺。

#### 本轮交付包

| 文件 | 大小 | SHA-256 |
| --- | --- | --- |
| `E:\1\dist\HarmonyOS-sing-box-1.1.6-unsigned.hap` | 137,441,827 B | `BC2D511C952D29AAECC9BD0AFD2FFC7636B508F12EC5F710D531055E10E3666B` |
| `E:\1\dist\HarmonyOS-sing-box-1.1.6-signed.hap` | 138,549,680 B | `25049A87B72126D93201AEE3701942CB0C308EA5C397C1EE23BD48A2AA892B86` |

> `-debug-signed` 仍是沿用的命名：指使用本地调试证书签名；实际构建模式是 release（`debug=false`）。

伴随文件：
- `E:\1\dist\HarmonyOS-sing-box-1.1.6-unsigned.hap.sha256`
- `E:\1\dist\HarmonyOS-sing-box-1.1.6-signed.hap.sha256`
- `E:\1\dist\SHA256SUMS-1.1.6-fix39.txt`、`E:\1\文档\SHA256SUMS-1.1.6-fix39.txt`
- 基线 1.1.7 两个 HAP 与旧 sidecar 保留未动，可用于回溯对比。

### 二、基线与会话初始设备证据

会话开始时设备可见，读取到已安装 1.1.7 的运行数据（当时未安装本轮新包）：

- `vpn-desired.json`：`{"on":false}`；`local-proxy-active.json`：`{"on":false}`；`official/vpn-state.json`：`phase=stopped`。
- `ui-crash.log` 有 2026-12-28 的一次 `app recovered after crash, reason=APP_RECOVERY`。
- `watchdog.log` 历史显示：
  - 2026-12-30 17:10:23.415 vpn lost → 17:10:39.857 start accepted（约 16.4 秒）为 fix37 之前对照；
  - 17:15:21.910 vpn lost → 17:15:22.083 start accepted（约 **0.173 秒**），为 fix37 之后真机效果；
  - 2026-12-31 06:42 出现 memory pressure level=4/5，并执行 `memory pressure trim done (logLines=200)`；
  - `bg watch alive` 累计 864 条，证明 UI 后台看护定时器曾在长时任务期间运行。
- 这些证据说明：前轮“快杀快拉 + 内存压力裁剪 + 后台看护”在设备上确实生效；本轮的重点转向尚未覆盖的异常路径、竞态与平台保活链路的自愈。

### 三、本轮发现与修复（F39-1～F39-19）

#### A. 版本与发布

**F39-1（高）本轮必须提升内部版本并重新出包**

- 基线 1.1.7 内部为 1.1.21 / 1000031；本轮修复后提升为 **1.1.22 / 1000032**，同步三处：`AppScope/app.json5`、`harmony/Demo/build-profile.json5`、本地忽略的 `build-profile.signed.bak.json5`。
- 重新 release 构建，产出新文件 `HarmonyOS-sing-box-1.1.6-{unsigned,signed}.hap`，重写 sidecar 与 `SHA256SUMS-1.1.6-fix39.txt`。
- 同步更新历史版本断言测试（round26～34、round38）到 1.1.22 / 1000032。

#### B. VPN 扩展存活（VpnExtAbility）

**F39-2（高）自愈冷却窗口内，已明确死亡/持续无响应的内核仍保持 RUNNING，UI 与看门狗都误以为 VPN 活着**

- 位置：`vpnextension/VpnExtAbility.ets`（`selfHeal`、`healthCheck`、`onProbeFail`）。
- 根因：`selfHeal` 43 秒冷却只看时间；内核 `sbState() != 2`（明确停止）也走冷却跳过，phase 仍为 `running`，心跳继续 2 秒一跳。此时 UI 的 `syncVpnState`、看门狗都读到“RUNNING 且心跳新鲜”，不会介入；设备流量却已经灌进死 tun，表现为整机断网且长时间不恢复。
- 修复：
  - `selfHeal(reason, force = false)`；明确内核停止（`st !== 2`）强制自愈，绕过冷却；
  - Clash API 连续失败达到 `KERNEL_PROBE_FORCE_HEAL = 10`（约 20 秒）也强制自愈；
  - 强制只绕过冷却，不绕过“10 分钟窗口最多 3 次自愈”和持久化重连预算；窗口/预算耗尽仍进入 `fail()` 上报 UI，不会形成无限重启。
- 验证：round39 F39-2 行为测试：冷却内普通调用被跳过、强制调用触发重建；窗口满/预算耗尽时强制调用仍被拒绝并进入失败路径。

**F39-3（高）探针 HTTP Promise 若永不 settle，`probeInFlight` 永久为 true，存活检测失明**

- 位置：VpnExtAbility `probeKernelAlive` / 新增 `probeSeq`、`probeStartedAt`。
- 根因：旧实现只在 `.then/.catch` 里清 `probeInFlight`；若系统 HTTP 栈异常导致 Promise 永不返回，后续每次 `probeKernelAlive` 都直接 return，健康检查形同关闭。
- 修复：
  - 探针在途超过 `KERNEL_PROBE_STUCK_MS = KERNEL_PROBE_TIMEOUT_MS * 4 = 10s` 后强制释放 `probeInFlight`，按一次探测失败计入 `probeFail`；
  - 引入 `probeSeq` 代次：旧请求迟到返回时不改写新请求状态；
  - `onKernelRunning` 与真实 `fail` 也递增 `probeSeq` 并清理在途标记，避免跨会话污染。
- 验证：round39 F39-3 行为测试：首次请求挂起 → 未超时前跳过 → 超时后 `probe stuck`、seq++；启动新探针后旧请求迟到返回，不覆盖新探针 in-flight 状态；新请求返回 200 正常清零。

**F39-4（中高）扩展通知初始化/销毁异常会阻断 VPN 启动或导致 onDestroy 清理不完整**

- 位置：VpnExtAbility `onCreate`（`tailscaleNotifications.start`）与 `onDestroy`（`stop`）。
- 根因：通知网络助手只是附属功能，但启动/销毁未捕获异常；若它抛错，`onCreate` 会中断后续建连，`onDestroy` 会跳过停内核/写 STOPPED。
- 修复：两处均加 try/catch 并记录日志；通知失败不阻断 VPN 核心生命周期。

#### C. UI 进程崩溃/看护中断（Index.ets）

**F39-5（中高）EntryAbility.onCreate 的 `startAuto` 无异常保护（通知设置/目录异常会让应用启动即崩溃）**

- 位置：`entryability/EntryAbility.ets`。
- 修复：`tailscaleNotifications.startAuto(...)` 包 try/catch 并 hilog 记录；通知助手失败不影响 Ability 启动。

**F39-6（高）UI 500ms 看护定时器无异常兜底；onAppear 初始化链异常会跳过看护启动；`layoutReady` 卡死会让看护定时器永不建立**

- 位置：`pages/Index.ets`：`resumeUiPolls`、`ensureLayout`、`.onAppear(...)`、`watchNetChanges`。
- 根因：
  - 定时器回调直接调用 `tick()`，其中任何同步异常（文件、上下文、迁移）都会冒泡到定时器，可能闪退或让看护循环停摆；
  - `onAppear` 初始化链任一步抛错，后面的 `resumeUiPolls()` 不会执行；
  - `resumeUiPolls` 以 `!this.layoutReady` 为硬门禁；若 `ensureLayout` 失败，看护定时器永远不建；
  - 网络变化监听也放在初始化 try 内，前面失败它就永远不注册。
- 修复：
  - 定时器回调 try/catch；异常记 watchdog 日志，并兜底执行 `syncVpnState()` / `restoreVpnState()`；
  - onAppear 初始化链包 try/catch；`watchNetChanges()` 移到 catch 之后必执行；
  - `ensureLayout` 分别兜住迁移/修路径/取上下文异常；catch 里也置 `layoutReady = true`，让后续 `ctxDir` 能重试；
  - 移除 `resumeUiPolls` 对 `layoutReady` 的硬依赖（`tick()` 自己会 ensureLayout）。
- 验证：round39 F39-6 静态断言；全量既有 round13/27/31 相关断言保持通过。

**F39-7（中高）未处理 Promise 与页面生命周期异常：自动订阅更新缺 catch、`loadSubUsage` 无 try、`ctxDir` 可抛、aboutToAppear/onPageShow 无保护、页面销毁不作废在途 VPN 回调**

- 位置：`pages/Index.ets`：`autoUpdateDueSubs`、`loadSubUsage`、`ctxDir`、`aboutToAppear`、`onPageShow`、`aboutToDisappear`。
- 根因：`autoUpdateDueSubs` 对 `updateSubscription(...).then` 未接 catch；`loadSubUsage` 无整体 try，`ctxDir()` 在 try 外；`ctxDir` 自身 getContext/kernelDir 可抛；页面销毁未递增 `vpnSession`，在途 start/stop IPC 回调仍会改状态与全局 desired/看门狗。
- 修复：
  - 自动更新 `.catch` 写 `sub-error.log`（不阻断主流程）；
  - `loadSubUsage` 整体 try/catch；提交 UI 前检查 `disposed`；
  - `ctxDir` 内部兜住 getContext 与 kernelDir，失败时回退到 `filesDir/<kernel>`（不 mkdir）或返回空串；
  - `aboutToAppear` 整体 try；`onPageShow` 清理/恢复逻辑 try；
  - `aboutToDisappear` 递增 `vpnSession`，使在途回调自动失效。
- 验证：round39 F39-7/F39-16 静态断言 + 既有 round12/27 回归通过。

**F39-8（高）VPN 模式自动重连/停止时仍调用 `kb()`，把内核 60+ MB `.so` 加载进 UI 进程；加载失败还会中止 VPN 自动重连**

- 位置：`pages/Index.ets`：`startVpn`、`stopKernel`、`trimLogsAfterStop`、`stopTunnelThenStart`。
- 根因：`running` 同时被用作“VPN 服务运行”和“本机内核运行”；VPN 模式下 `running` 可能为 true，`startVpn` 中的 `if (this.running) this.kb().sbStop()` 会在每次自动重连时加载 UI 内核库，直接抵消第 37 轮“按需加载”的内存收益；`loadNativeModule` 抛错会被外层 catch 当成 VPN 启动失败。`stopKernel`/`trimLogsAfterStop` 在 VPN 模式也无条件调 `kb()`。
- 修复：
  - `startVpn` 只在 `this.running && this.localProxyOnly` 时停本地内核；
  - `stopKernel` 用 `cachedUiKernelApi`（不触发加载）停本地内核；
  - `trimLogsAfterStop` 用 `cachedUiKernelApi` 判断运行中，未加载则按未运行处理；
  - `stopTunnelThenStart` 同样仅本地模式停本地内核。
- 验证：round39 F39-16 静态断言；round37 的 lazy-load 回归保持通过。

**F39-9（中高）本机代理后台没有判活门禁；UI 进程被杀后本机代理不自动恢复**

- 位置：`pages/Index.ets`（`vpnDesiredOrOn`、`tick`、`restoreLocalProxyState`）、`common/LocalKernelActive.ets`（新增 `wasLocalProxyActive`）。
- 根因：后台看护定时器的门禁只看 VPN；本机代理运行时 `vpnOn=false`、`vpnDesired=false`，页面隐藏后 500ms 回调直接不进 `tick`；tick 内也从不复查本地内核；UI 进程被杀后 `local-proxy-active.json` 仍为 on，但下次启动不会重启。
- 修复：
  - `vpnDesiredOrOn` 增加 `localProxyOnly && running`；
  - `tick` 每约 2 秒用 `cachedUiKernelApi(...).sbState()` 判活（不重新加载）；失败时清状态/标记，15 秒节流后 `startLocalKernel()` 自动恢复；
  - 新增 `wasLocalProxyActive` 读取持久 active 标记（不要求 pid 匹配，用于识别“上一个进程死在运行时”）；
  - onAppear 增加 `restoreLocalProxyState()`：本机代理模式、无 VPN 期望、标记曾为 on 时自动重启本机内核。
- 验证：round39 F39-8（标记语义与页面入口）+ F39-16 静态断言。

**F39-10（中高）陈旧 `ui-bg` 标记让前台页面永久走后台分支、UI 不刷新且 desired-but-off 不恢复；恢复函数不判断服务模式**

- 位置：`pages/Index.ets`：`onPageShow`、`tick` 的 `uiBg` 分支、`restoreVpnState`、`onPageShowVpnKick`。
- 根因：`ui-bg` 只靠 onForeground unlink；失败或时序异常时页面可见却仍走后台分支，vpnOn=false 时连每 15 秒恢复也不跑；`restoreVpnState`/`onPageShowVpnKick` 不检查 `localProxyOnly`，陈旧 `vpn-desired=true` 会在本机代理模式下拉起 VPN 扩展。
- 修复：
  - onPageShow 主动 `setUiBackground(filesRoot, false)`（try 包裹）；
  - `uiBg` 分支补与后台分支一致的 `desired-but-off` 每 15 秒 restore 检查；
  - `restoreVpnState` 与 `onPageShowVpnKick` 增加 `localProxyOnly` 早退。
- 验证：round39 F39-16 静态断言；既有 round31/32/33b 行为测试保持通过。

#### D. 长时任务与看门狗（EntryAbility / Watchdog）

**F39-11（中高）`keepAliveOn` 陈旧后永不重建：对账在 early-return 之后实际不可达**

- 位置：`entryability/EntryAbility.ets`：`doStartKeepAlive`。
- 根因：旧顺序是 `if (this.keepAliveOn) return;` 后再 `getAllContinuousTasks()` 对账；当 `updateBackgroundRunning` 失败 → `doStopKeepAlive` 失败（保留 `keepAliveOn=true`），或系统删掉任务但 cancel 事件未到，后续每次 renew 都 update 失败 → stop 失败 → start 早退，长时任务永久无法重建。
- 修复：把对账移到 `keepAliveOn` 早退之前；对账成功且系统没有任务时清除陈旧标志并继续申请；对账失败时保留旧标志（不误判“没有任务”）；如果系统还有任务则沿用其 ID 并置 `keepAliveOn=true`。
- 验证：round39 F39-9 行为测试：陈旧 true + 系统空列表 → 触发 `startBackgroundRunning` 并成功；系统有任务 → 只对账不重复 start；start 失败时进入短重试。

**F39-12（中高）看门狗对“心跳新鲜但 FAILED/STARTING 卡死”的扩展只 start 不 stop，可能假成功**

- 位置：`watchdog/WatchdogExtension.ets`：`checkAndHeal`、`startVpnExtension`、新增 `startVpnNow`。
- 根因：SDK 的 `VpnExtensionAbility` 仅有 onCreate/onDestroy 生命周期；对仍在运行但处于 FAILED 或 STARTING 卡死的实例再次 `startVpnExtensionAbility` 不会重新走 onCreate；若系统新建实例，旧连接未 destroy 还可能命中 2203002。
- 修复：`checkAndHeal` 计算 `freshState`（心跳 ≤30 秒）；重启时若 `freshState` 为真先 `stopVpnExtensionAbility(want)`，stop 失败也继续 start（catch 后继续）；`startVpnNow` 在真正 start 前再次复核 `isVpnDesired`；只在 start 真正成功后才记录“restarted by watchdog”。
- 验证：round39 F39-10 行为测试：stopFirst=false → 只 start；stopFirst=true → stop→start；stop reject → 仍 stop→start；desired=false → 不发 IPC 且返回 false。round38 相应断言已更新。

**F39-13（中）长时任务申请失败无短周期重试；后台 desired 复查窗口短于本机代理 30 秒启动轮询**

- 位置：`entryability/EntryAbility.ets`：`doStartKeepAlive` catch、`buildWantAgent === null` 分支、`BG_DESIRED_POLL_MAX`。
- 修复：启动失败/拿不到 WantAgent 时调用既有 `maybeRetryKeepAlive()`（15 秒、最多 3 次）；`BG_DESIRED_POLL_MAX` 15 → 60（覆盖本机代理最长 30 秒启动轮询）。
- 验证：round39 F39-9 行为测试的 `retried` 字段；round39 F39-16 静态断言 poll window ≥ 45。

**F39-14（中）`watchdogRegistered` 只信内存缓存，系统任务丢失后不重注册**

- 位置：`common/WatchdogWork.ets`（新增 `verifyWatchdogWork`）、`entryability/EntryAbility.ets`（新增 `verifyWatchdog`，renew 时调用）。
- 根因：`syncWatchdog` 在 desired=true 且 `watchdogRegistered=true` 时直接 return；系统因配额/清理删除 4101/4102 后，进程不重启/用户不重开 VPN 就永远不会重注册。
- 修复：每 5 分钟续期时异步 `obtainAllWorks()` 核对 4101（周期）与 4102（链式）是否都在；缺失则清标志并 `registerWatchdog` 重注册；查询失败不清标志。
- 验证：round39 F39-13 行为测试：两者都在 true、全无 false、只剩周期 false；EntryAbility 调用点静态断言。

**F39-15（中）`keepAliveChain` 无超时，一个挂起的系统 Promise 永久堵死全部 start/stop/renew**

- 位置：`entryability/EntryAbility.ets`：`queueKeepAlive`、新增 `withKeepAliveTimeout`（20 秒）。
- 修复：每个保活操作在队列中用 20 秒超时包裹；超时后记录日志并放行下一操作；正常完成/异常清理定时器。
- 验证：round39 F39-14 行为测试（30ms 测试超时）：第一个永不 resolve 的操作挂起后，第二个操作仍执行；正常操作仍完成。

#### E. 状态持久化与竞态

**F39-16（中高）`writeVpnDesired` 静默失败：start 写 true 失败则看门狗不知道要恢复；stop 写 false 失败则可能被重新拉起**

- 位置：`common/VpnState.ets`、`pages/Index.ets`。
- 修复：
  - `writeVpnDesired` 改为返回 boolean，写盘重试 2 次；写 false 失败时兜底 `unlinkSync(vpn-desired.json)`（缺失等价于 false）；
  - `startVpn` 写入失败时在 watchdog.log 记录并将 serviceMsg 提示“后台自动恢复可能不可用”；`stopVpn` 写入失败也记录日志。
- 验证：round39 F39-11 行为测试：正常 on 返回 true 且文件为 true；写盘强制失败时 off 通过 unlink 返回 true 且文件消失；写盘失败时 on 返回 false。

**F39-17（中）旧会话在途 stats/proxies/providers/clash-config 回调可在自愈回 RUNNING 后覆盖新会话状态**

- 位置：VpnExtAbility `statsTick`、`proxiesTick`、`providersTick`、`clashConfigTick`。
- 根因：旧回调只判 `destroying` 或 `phase === RUNNING`；自愈重建后 phase 回到 RUNNING，旧请求才返回，于是旧 200 会重置 `probeFail/lastStatsOkAt`、覆盖 traffic/proxies/providers/clash-config 文件。
- 修复：每个请求发起时记录 `const gen = this.connGen`；回调增加 `gen !== this.connGen` 守卫，不匹配直接丢弃（stats 仍负责复位自己的 `statsInFlight`）。
- 验证：round39 F39-12 静态断言；既有 round35/36/37 相关回归通过。

**F39-18（中）重连预算文件损坏/非数组被当空预算 fail-open；时钟回拨/未来时间戳清空预算**

- 位置：`common/Resilience.ets`：`windowed`、新增 `budgetFileReadable`、`consumeRestartBudget`。
- 根因：文件存在但 JSON 损坏时 `readList` 返回 []，strict 模式只校验写入不校验读取 → 下一次 consume 成功并覆盖，10 分钟限额被清零；`windowed` 丢弃 `age < 0` 的未来时间戳 → 系统时钟回拨后可无限重连。
- 修复：
  - `consumeRestartBudget` 先 `budgetFileReadable`，文件损坏/不可读时 fail-closed 返回 false 且不改写文件；
  - `windowed` 不再丢弃未来时间戳（`age < windowMs` 即保留）。
- 验证：round39 F39-15 行为测试：损坏文件 → false 且内容保持；5 个未来时间戳 → false；正常文件 6 次调用结果为 true×5、false×1。

**F39-19（高，真机复测发现）后台每 2 秒重复 `getAllContinuousTasks` 对账与日志刷屏**

- 位置：`entryability/EntryAbility.ets`：`reconcileTailscaleBackground`。
- 发现：1.1.8 首版在真机后台日志中每 2 秒出现一次 `continuous task reconcile: existing id=... count=1`。原因是 Tailscale 通知每 2 秒调用 `onActivity` → `reconcileTailscaleBackground` → 无条件 `startKeepAlive()`；而 F39-11 把对账移到了 `keepAliveOn` 早退之前，导致每次空转都调用系统查询并写日志。长期后台会放大唤醒与功耗，也掩盖真实故障日志。
- 修复：`reconcileTailscaleBackground` 仅在 `!this.keepAliveOn` 时调用 `startKeepAlive()`；已存活时只确保续期定时器存在。陈旧 `keepAliveOn` 仍由 5 分钟 renew 路径的 `update→失败→stop→doStartKeepAlive→对账重建` 兜底。
- 验证：重新构建并真机复测：后台 8 秒及后续观察不再出现每 2 秒 reconcile 日志；round39 F39-16 增加 `reconcileGuard` 静态断言。

### 四、测试与验证

#### 1. 回归

- 基线：47 / 47 套通过。
- 修复后：**48 / 48 套通过**（47 套既有 + 新增 `tools/audit-round39.cjs`）。
- `audit-round39.cjs`：**16 / 16 项通过**，覆盖 F39-1～F39-19（F39-19 在 F39-16 中增加 `reconcileGuard` 断言）；其中行为测试包括自愈强制/窗口/预算、探针卡死与迟到回调、长时任务对账重建与失败重试、看门狗 stop→start、`writeVpnDesired` 失败兜底、看门狗任务缺失检测、保活队列超时、预算 fail-closed、本机代理标记语义。
- 因有意行为/接口变化更新的旧测试：
  - `audit-round17.cjs`：renew 路径改为 verifyWatchdog 桩与断言；
  - `audit-round35.cjs`：statsTick 回调守卫断言改为 `destroying || gen !== connGen`；
  - `audit-round38.cjs`：看门狗 `startVpnExtension(dir, stopFirst)` 与 `startVpnNow` 结构、版本 1.1.22；
  - `audit-round26～34`、`audit-round38`：版本断言更新为 1.1.22 / 1000032。

#### 2. ArkTS 静态检查

- 对 8 个改动 `.ets`（Index、EntryAbility、VpnExtAbility、VpnState、Resilience、WatchdogWork、LocalKernelActive、WatchdogExtension）执行 `devecocli check arkts`：**exit=0，无 error**；仅有既有 `getContext` 弃用、权限提示、可能抛异常等 warning。

#### 3. 构建与发布校验

- 最终 release 构建（含 F39-19 修复）：**BUILD SUCCESSFUL in 14 s 765 ms**，产出 signed 135,302 KB / unsigned 134,221 KB（磁盘显示单位）；首次构建为 26 s 282 ms，随后因真机发现 F39-19 重新构建。
- `verify-release.ps1 -ExpectKernel dual -AllowUnsigned -RequireSidecar -ExpectedVersionName 1.1.22 -ExpectedVersionCode 1000032` 对两个新包：**PASS（0 项警告）**；sidecar 文件名/摘要一致、双内核、版本 1.1.22/1000032、release、随包配置净化、签名有效/允许未签名。
- 构建日志、校验日志、ArkTS 日志、回归汇总、round39 输出均已复制到 `E:\1\文档\证据附件\singbox-1.1.8-fix39-*`。

#### 4. 真机

设备 `7NZBB26907001385`，最终安装 `HarmonyOS-sing-box-1.1.6-signed.hap`（`25049A87…892B86`），`bm dump` 确认内部版本 **1.1.22 / 1000032**，设置页截图显示 v1.1.22。

1. **VPN 启动（前台）**：点击仪表页播放按钮后状态栏出现 VPN 图标；仪表页显示“已启动”、隧道 1、节点延迟 247～267 ms；`official/vpn-state.json` 为 `phase=running, kernel=2, session=1`；`ps` 可见 `com.singuedene.singbox:vpn` 进程；`vpn-desired.json` 为 `{"on":true,...}`；看门狗登记 `[4101,4102]`。
2. **后台长时任务**：按 HOME 后日志出现 `continuous task started (dataTransfer) id=287 notificationId=129`；真机发现并修复 F39-19 后，后台 8 秒及后续观察不再出现每 2 秒 reconcile 刷屏。
3. **后台强停扩展自动恢复（最终构建）**：`aa stop-service -a VpnExtAbility -b com.singuedene.singbox` 后日志 `07:13:58.804 vpn lost` → `07:13:58.854 start accepted (auto=true)`（约 **50 ms**）；`vpn-test.log` 显示 `07:13:59.086 enter startKernelWithTun` → `07:14:00.672 sbStart => ok` → `07:14:01.686 kernel state: running`；新 `:vpn` 进程 PID 33638 出现。
4. **前台强停扩展自动恢复**（同一代码路径，首版构建）：ext 停止于 `07:11:20.392`；`07:11:22.257 vpn lost` → `07:11:22.299 start accepted`（约 42 ms）；`07:11:25.115` kernel running。
5. **重装/重开自动恢复**：重新安装最终包并启动后，因 `desired=true`，日志出现 `page show: vpn desired but off, restore vpn`，VPN 自动回到 running。
6. **UI 停止 VPN**：点击停止后 `vpn-desired.json={"on":false}`、`vpn-state phase=stopped`、`:vpn` 进程消失；日志 `continuous task stopped id=287`、`watchdog unregistered`、`watchdog chain work stopped`。
7. **本机代理自动恢复**：切到本机代理并启动后 `local-proxy-active.json={"on":true,"pid":33263,...}`；按 HOME 后 `continuous task started (dataTransfer) id=288 notificationId=130`；`aa force-stop` 杀掉进程后重新启动，日志 `local proxy was active before ui restart, restoring`，新进程 PID 35641，标记 `{"on":true,"pid":35641,...}`，仪表页“已启动/隧道 0/节点延迟 225 ms”。
8. **最终状态**：已停止本机代理（标记 false），已切回 VPN 模式并停止服务；`vpn-desired.json={"on":false}`、`vpn-state phase=stopped`、无 `:vpn` 进程，UI 进程存活。

真机验证中未出现系统 VPN 授权弹窗（设备此前已授权），未代替用户点击任何授权对话框，未修改系统电池/后台管理设置。证据截图与日志见 `E:\1\文档\证据附件\singbox-1.1.8-fix39-*`。

### 五、关于“使用鸿蒙插件优化手机/软件保留存活”的说明

- 如果“鸿蒙插件”指应用内的“保活与电池优化”页：该页已存在，展示 VPN 期望、服务状态、扩展心跳、本机代理标记、看门狗状态与最近记录，并提供 “打开系统应用详情（电池/后台管理）” 入口，由用户在系统页面手动允许后台活动。第三方应用无权直接写入系统电池白名单。
- 如果指工作区的 `@dsh-harmony/plugin 0.5.1`：其说明是 DSH Harmony 的原生登录、会话接口、实时通道、通知队列和网页会话定位，**不提供手机系统优化或应用保活能力**，因此不能用来“优化鸿蒙手机”或直接延长 sing-box 后台存活。
- 本轮真正落地的保活/存活增强是：扩展自愈强制旁路、探针卡死恢复、UI 看护循环抗异常、UI 进程被杀后本机代理自动恢复、长时任务对账重建、看门狗任务缺失校验、看门狗先停后启、保活队列超时、desired 持久化兜底、预算 fail-closed。它们降低被杀/掉线概率并提高自愈成功率，但不能绕过系统强制停止、极端低内存或用户撤销权限。

### 六、残余风险与未做事项

1. **Go/native 内核未重编**：本轮改动集中在 ArkTS 与工具脚本；Go 内核 panic/挂死、native 崩溃只能靠扩展/UI/看门狗重建会话，无法在语言层捕获。
3. **系统级保活限制**：系统强制停止（force-stop）、极端低内存（LMK）、用户划掉/撤销 VPN 权限仍会终止服务；WorkScheduler 在真机省电策略下可能延迟到约 2 小时，看门狗只是最后兜底。
4. **本机代理自动恢复的范围**：只在下次 UI 进程启动/页面出现且持久标记为 on 时自动重启，并加了 15 秒判活节流；它不能像 VPN 扩展那样由系统在进程外托管。
5. **仍存在的次要竞态**：`stopVpn` 的 IPC 回调在页面销毁后虽然已递增 `vpnSession` 使其失效，但 `stopVpn` 本身在销毁后不会执行清理；`updateSubscription` 在页面销毁后的磁盘提交与 toast 仍可能继续（已确保 ctxDir 不抛、防重入 key 能释放）；`tailScale` 相关非核心路径未扩大范围。
6. **重连预算 fail-closed 的副作用**：若预算文件因外部损坏且用户不手动启动 VPN，自动恢复会被拒绝（这是为避免无限重启的保守取舍）；手动启动会清空预算。
7. **UI 其它异步提交**：`loadSubUsage` 已加 disposed 守卫；其它大量 fire-and-forget 异步调用未全部逐一审完。
8. **数据面覆盖边界**：真机已验证 VPN 启动/状态/隧道计数/节点延迟/扩展恢复/后台保活，但未做独立的外部网站下载测速对照、Tailscale 数据面、订阅更新回归；系统 VPN 授权弹窗未出现（此前已授权），本轮未代替用户授权。

### 七、复现命令

```powershell
# 回归（48 套）
$env:ARKTS_TYPESCRIPT='E:/Program Files/Huawei/DevEco Studio/tools/arktsdoc/node_modules/typescript'
$node='E:/1/tools/node-v24.23.0-win-x64/node.exe'
Set-Location 'E:\1\github'
Get-ChildItem .\tools -File | Where-Object { $_.Name -match '^(audit|test)-.*\.cjs$' } |
  ForEach-Object { & $node $_.FullName; if ($LASTEXITCODE -ne 0) { throw $_.Name } }

# 仅本轮
& $node .\tools\audit-round39.cjs

# ArkTS 检查
$env:DEVECO_CLI_STUDIO_PATH='E:\Program Files\Huawei\DevEco Studio'
& 'E:\1\tools\deveco-cli\devecocli.cmd' check arkts `
  entry/src/main/ets/pages/Index.ets `
  entry/src/main/ets/entryability/EntryAbility.ets `
  entry/src/main/ets/vpnextension/VpnExtAbility.ets `
  entry/src/main/ets/common/VpnState.ets `
  entry/src/main/ets/common/Resilience.ets `
  entry/src/main/ets/common/WatchdogWork.ets `
  entry/src/main/ets/common/LocalKernelActive.ets `
  entry/src/main/ets/watchdog/WatchdogExtension.ets

# 发布校验
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\verify-release.ps1 `
  -Hap 'E:\1\dist\HarmonyOS-sing-box-1.1.6-unsigned.hap','E:\1\dist\HarmonyOS-sing-box-1.1.6-signed.hap' `
  -ExpectKernel dual -AllowUnsigned -RequireSidecar -ExpectedVersionName '1.1.22' -ExpectedVersionCode 1000032
```

### 八、本轮源码与工具变更清单

**产品 ArkTS 源码**
- `harmony/Demo/entry/src/main/ets/vpnextension/VpnExtAbility.ets`：F39-2 自愈冷却强制旁路 / 长时间探针强制；F39-3 probeSeq、probeStartedAt、卡死释放；F39-4 通知初始化/销毁异常隔离；F39-17 四类 HTTP 回调 connGen 守卫。
- `harmony/Demo/entry/src/main/ets/entryability/EntryAbility.ets`：F39-5 startAuto try；F39-11 长时任务对账前移；F39-13 启动失败短重试与 60 秒 desired 复查；F39-14 verifyWatchdog；F39-15 保活队列超时；F39-19 后台 reconcile 防重复。
- `harmony/Demo/entry/src/main/ets/pages/Index.ets`：F39-6 定时器/初始化/ensureLayout 兜底与去 layoutReady 门禁；F39-7 未处理 Promise/ctxDir/生命周期/页面销毁作废；F39-8 VPN 模式不加载 UI 内核库；F39-9 本机代理后台判活与自动恢复；F39-10 陈旧 ui-bg、onPageShow 清标记、模式守卫；F39-16 desired 失败处理。
- `harmony/Demo/entry/src/main/ets/common/LocalKernelActive.ets`：新增 `wasLocalProxyActive`。
- `harmony/Demo/entry/src/main/ets/common/VpnState.ets`：`writeVpnDesired` 返回 boolean、重试、off unlink 兜底。
- `harmony/Demo/entry/src/main/ets/common/Resilience.ets`：预算文件可读性 fail-closed、未来时间戳保留。
- `harmony/Demo/entry/src/main/ets/common/WatchdogWork.ets`：新增 `verifyWatchdogWork`。
- `harmony/Demo/entry/src/main/ets/watchdog/WatchdogExtension.ets`：F39-12 新鲜 FAILED/STARTING 先 stop 再 start，新增 `startVpnNow`。
- 版本文件：`AppScope/app.json5`、`build-profile.json5`、`build-profile.signed.bak.json5`（1.1.22 / 1000032）。

**构建/校验/测试**
- 新增 `tools/audit-round39.cjs`（16 项）。
- 更新 `tools/audit-round17.cjs`、`audit-round35.cjs`、`audit-round38.cjs`、`audit-round26～34.cjs`（版本断言）。
- 未改 Go/native 内核，未改 `verify-release.ps1` / `build.ps1` 门禁逻辑。

### 九、结论

本轮把“存活优先”从常规状态机修复推进到**异常路径与平台保活链路**：VPN 扩展不再在冷却窗口里假装存活、探针不会因一个永不返回的 Promise 永久失明；UI 看护循环不再被初始化/定时器异常静默杀死，VPN 自动重连不再把两套内核库加载进 UI 进程；长时任务标志、看门狗任务缺失、desired 持久化、预算损坏和旧会话回调等都补上了可验证的自愈/防覆盖逻辑。最终 48 套回归、ArkTS 静态检查、release 构建与双包强化校验全部通过；真机完成安装、VPN 启停、后台保活、强停扩展恢复（后台约 50 ms 接受启动、约 2.9 秒内核 running）和本机代理进程重启自动恢复；设备复测发现的 F39-19 后台每 2 秒重复 reconcile 也已修复并重新构建验证。

---

<a id="appendix-a"></a>

## 附录 A：发布校验和原文

### SHA256SUMS-1.1.5-fix35.txt

```text
4446417109fdcd688e2d7dc451a1ddd7540aba116aa6a2208dd1c6fe2f35f1ff *HarmonyOS-sing-box-1.1.5-unsigned.hap
3aeee7a9bc09b52efeaa12d16b8138a2042900afab3ecc2d2099eb315f7b6383 *HarmonyOS-sing-box-1.1.5-debug-signed.hap
```

### SHA256SUMS-1.1.6-fix36.txt

```text
eb873c65cbfa85b7fce86b26757d979e1d69fc31fb55298e2edcb93b0c258491 *HarmonyOS-sing-box-1.1.6-unsigned.hap
f42cd0dd42cfed6f844d6b2fca11176c7970600f79540c9e0266ca39080a5a67 *HarmonyOS-sing-box-1.1.6-debug-signed.hap
```

### SHA256SUMS-1.1.6-fix37.txt

```text
a07fb7f873a3c97d5e7acf5c24902e2928c6c102811117344bf6ccef629f7346 *HarmonyOS-sing-box-1.1.6-unsigned.hap
7b4e44c2fcfed1c0cb0310b74d3ebf540bedbeca81024a74f80ffe3ffb514dd5 *HarmonyOS-sing-box-1.1.6-debug-signed.hap
```

### SHA256SUMS-1.1.7-fix38.txt

```text
F93201F295940082C72BC660A3DE59CACD677189FCB0B34A822E28CE08300E91 *HarmonyOS-sing-box-1.1.7-unsigned.hap
F1DE3D33E31177C067CA514D739A2D17D1B9715CA064D48CEE3E6EDAFC37515D *HarmonyOS-sing-box-1.1.7-debug-signed.hap
```

### SHA256SUMS-1.1.6-fix39.txt

```text
BC2D511C952D29AAECC9BD0AFD2FFC7636B508F12EC5F710D531055E10E3666B *HarmonyOS-sing-box-1.1.6-unsigned.hap
25049A87B72126D93201AEE3701942CB0C308EA5C397C1EE23BD48A2AA892B86 *HarmonyOS-sing-box-1.1.6-signed.hap
```

<a id="appendix-b"></a>

## 附录 B：设备验证文字证据（全文）

### singbox-1.1.6-fix37-device-evidence-20261231.txt

```text
# round37 存活优先加固 - 真机证据摘录

- 日期：2026-12-31（Asia/Shanghai）
- 设备：7NZBB26907001385（CAS-AL50，HarmonyOS 7.0.0.130，API 26）
- 最终 HAP（已安装验证）：HarmonyOS-sing-box-1.1.6-debug-signed.hap
  SHA-256: 7b4e44c2fcfed1c0cb0310b74d3ebf540bedbeca81024a74f80ffe3ffb514dd5
- 应用内部版本：1.1.20 / 1000030，release（debug=false）

## 1. UI 进程空闲内存对比（force-stop 后冷启动、仪表页空闲、无 VPN/本机代理运行）

修复前（1.1.6-fix36，静态 import 两套内核库，旧 signed SHA-256 f42cd0dd...）：
- VmRSS 141,560 kB；VmHWM 141,604 kB；VmSwap 77,344 kB；Threads 50
- hidumper PSS Total 79,852 kB；.so PSS 35,175 kB；native heap 23,480 kB；ark ts heap 9,717 kB
- 采样命令：cat /proc/<pid>/status；hidumper --mem <pid>

修复后（1.1.6-fix37，loadNativeModule 按需加载 + 版本缓存，最终 signed SHA-256 7b4e44c2...）：
- VmRSS 109,188 kB；VmHWM 109,188 kB；VmSwap 77,304 kB；Threads 36
- hidumper PSS Total 46,250 kB；.so PSS 7,942 kB；native heap 23,369 kB；ark ts heap 9,638 kB
- 采样 PID 32436（最终包 force-stop + aa start 后）。

变化：PSS -33,602 kB（约 -42.1%）；.so PSS -27,233 kB（约 -77.4%）；
RSS -32,372 kB（约 -22.9%）；线程 -14（约 -28%）。

## 2. 本机代理按需加载 + 后台保活（最终包）

- 服务模式切到“本机代理”后，点击启动：
  - local-proxy-active.json = {"on":true,"pid":32309,"ts":1798650787300}
  - 仪表显示“已启动”，隧道 0（非 VPN），系统状态栏无 VPN 标志。
- 按 Home 切后台：watchdog.log 记录
  [2026-12-30T17:13:19.069Z] [ui] page hidden: bg watchdog armed (timerAlive=true, vpnOn=false)
  [2026-12-30T17:13:19.101Z] [ui] continuous task started (dataTransfer) id=272 notificationId=120
  进程仍存活，local-proxy-active.json 仍为活跃。
- 回到前台点击停止：
  [2026-12-30T17:13:30.065Z] [ui] continuous task stopped id=272
  local-proxy-active.json 变为 {"on":false}。
- 注：最终包之前的一次构建未在 build-profile.json5 声明 arkOptions.runtimeOnly.packages，真机报
  "The module name 'libkernel_official.so' ... is incorrect"；补声明并重打包后本机代理启动成功。

## 3. VPN 模式后台保活与扩展强停自愈（最终包）

- 点击启动后：vpn-desired.json = {"on":true,...}；vpn-state.json phase=running；
  出现 com.singuedene.singbox:vpn 进程。
- 按 Home 切后台：
  [2026-12-30T17:15:16.796Z] [ui] page hidden: bg watchdog armed (timerAlive=true, vpnOn=true)
  [2026-12-30T17:15:16.833Z] [ui] continuous task started (dataTransfer) id=273 notificationId=121
- 用 aa stop-service 强制停止 VpnExtAbility（模拟扩展进程被系统/外部杀死）：
  [2026-12-30T17:15:21.910Z] [ui] vpn lost: restart extension (count=1, lostCount=2)
  [2026-12-30T17:15:22.083Z] [ui] vpn extension start accepted (auto=true)
  新 :vpn 进程 PID=33682，vpn-state.json 重新变为 running（from 17:15:22.083）。
  日志中“vpn lost”到“start accepted”间隔约 0.173 秒。
- 对照：在未加入 stopped/stale 快速重启路径的上一轮构建中，同样操作因后台 400ms 定时器被系统
  节流，日志显示 17:10:23.415 vpn lost → 17:10:39.857 start accepted（约 16.4 秒）。
  本轮据此加入快速重启路径并在最终包复测。
- 最终停止 VPN 后：vpn-desired.json = {"on":false}；vpn-state.json phase=stopped；
  vpn 扩展进程消失；local-proxy-active.json = {"on":false}；服务模式恢复 VPN；服务未启动。

## 4. 保活与电池优化中心 / 系统设置入口（最终包）

- 设置页新增“保活与电池优化（存活优先）”行。
- 保活页显示策略、当前状态（VPN 期望/服务模式/服务状态/扩展心跳/本机代理标记/看门狗状态/最近保活记录）
  与 5 条系统保活建议，并明确“极端低内存或系统强制停止无法被任何应用绝对绕过”。
- 点击“打开系统应用详情（电池/后台管理）”：成功拉起系统设置中的 sing-box 应用详情页
  （com.huawei.hmos.settings 进程出现，页面显示 sing-box 版本 1.1.20）。
- 证据截图见同目录：
  - singbox-1.1.6-fix37-settings-entry-20261231.png
  - singbox-1.1.6-fix37-keepalive-page-20261231.png
  - singbox-1.1.6-fix37-keepalive-actions-20261231.png
  - singbox-1.1.6-fix37-system-app-details-20261231.png
  - singbox-1.1.6-fix37-local-running-20261231.png
  - singbox-1.1.6-fix37-final-vpn-stopped-20261231.png

## 5. 系统限制与诚实边界

- 应用无法修改其它软件、无法阻止系统强制停止或极端低内存回收；HarmonyOS 没有面向三方的
  通用常驻 ServiceExtension（appService/service 需系统特权或 ACL）。
- WorkScheduler 在真机日志中被系统省电策略延迟：历史日志中 workId=4102（链式快速任务）仅出现两次、
  间隔约 2 小时；因此看门狗只能作为“界面进程也不在”的最后兜底，主恢复路径是 UI dataTransfer
  长时任务 + 扩展进程内每 2 秒自愈/心跳 + UI 后台 500ms 判活。
- 本机代理后台保活只在 UI 进程存活时有效；若系统杀掉 UI 进程，本地内核随进程消失，
  下次打开 App 不会自动恢复本机代理（VPN 期望状态会自动恢复）。
```

### singbox-1.1.7-fix38-device-evidence-20261231.txt

```text
# HarmonyOS sing-box 1.1.7 fix38 真机冒烟证据

- 时间：2026-12-31（Asia/Shanghai）
- 设备：7NZBB26907001385（USB Connected）
- 安装包：E:\1\dist\HarmonyOS-sing-box-1.1.7-debug-signed.hap
- 包 SHA-256：F1DE3D33E31177C067CA514D739A2D17D1B9715CA064D48CEE3E6EDAFC37515D
- 安装结果：install bundle successfully（hdc -t <device> install -r）
- 启动结果：start ability successfully（aa start -a EntryAbility -b com.singuedene.singbox）
- 安装后 bm dump：versionCode=1000031，versionName=1.1.21，debug=false，bundleName=com.singuedene.singbox
- 进程：com.singuedene.singbox 主进程存活
- 页面采集：uitest dumpLayout 成功（singbox-1.1.7-fix38-layout.json，73,171 字节）；uitest screenCap 成功（singbox-1.1.7-fix38-home.png，153,849 字节）
- 截图内容：仪表页正常显示“配置 1 / 本地配置”，有“编辑”“分享”按钮与底部导航；无白屏/闪退。
- 验证边界：本轮真机只做安装、启动和主页冒烟；未启动 VPN 或本机代理，未触发/点击系统 VPN 授权弹窗。

## 说明

本轮未在真机上重新执行 VPN 数据面、Tailscale、订阅下载等联网功能；这些路径由 47 套 Node 行为/静态回归与构建/验签覆盖。前一版 1.1.6 的 VPN/本机代理真机记录见同目录 1.1.6 报告，不能直接等同于本轮修复后的真机联网结果。
```

### singbox-1.1.8-fix39-device-evidence.txt

```text
HarmonyOS-sing-box 1.1.8 (fix39) 真机验证记录（2026-12-31，Asia/Shanghai）

设备序列号：7NZBB26907001385（hdc list targets 可见）
应用数据实际路径：/data/app/el2/100/base/com.singuedene.singbox/haps/entry/files/
最终安装包：HarmonyOS-sing-box-1.1.6-signed.hap
最终包 SHA-256：25049A87B72126D93201AEE3701942CB0C308EA5C397C1EE23BD48A2AA892B86
最终内部版本：1.1.22 / 1000032（bm dump 确认）

一、最终版（含真机发现的后台 reconcile 修复）验证步骤
1. 安装与启动
   - hdc install -r -> install bundle successfully
   - aa start -a EntryAbility -b com.singuedene.singbox -> start ability successfully
   - 设置页截图显示 v1.1.22（证据：singbox-1.1.8-fix39-settings.png）
2. VPN 启动
   - 点击仪表页播放按钮后，状态栏出现 VPN 图标；
   - 仪表页显示“已启动”、隧道 1、节点延迟 247～267 ms；
   - official/vpn-state.json：phase=running、kernel=2、session=1；
   - ps 可见 com.singuedene.singbox:vpn 进程；
   - vpn-desired.json：{"on":true,...}；
   - watchdog works in system: [4101,4102]。
   - 证据截图：singbox-1.1.8-fix39-vpn-running.png
3. 后台长时任务与空闲日志
   - 按 HOME 后 watchdog.log：
     [2026-12-31T07:13:47.131Z] [ui] page hidden: bg watchdog armed (timerAlive=true, vpnOn=true)
     [2026-12-31T07:13:47.177Z] [ui] continuous task started (dataTransfer) id=287 notificationId=129
   - 修复前（旧构建）曾每 2 秒出现一次 “continuous task reconcile: existing id=...”，
     修复后（最终构建）后台 8 秒及后续观察未再出现该高频 reconcile 日志。
4. 强停 VPN 扩展后的后台自动恢复（最终构建）
   - 执行 aa stop-service -a VpnExtAbility -b com.singuedene.singbox 后：
     [2026-12-31T07:13:58.804Z] [ui] vpn lost: restart extension (count=2, lostCount=2)
     [2026-12-31T07:13:58.854Z] [ui] vpn extension start accepted (auto=true)
   - 从发现掉线到系统接受启动约 50 ms；
   - vpn-test.log：07:13:59.086 enter startKernelWithTun，07:14:00.672 sbStart => ok，
     07:14:01.686 kernel state: running (session=1)；
   - 新 :vpn 进程 PID 33638 出现，vpn-state 回到 running。
5. 前台强停扩展后的自动恢复（同一代码路径，首版 1.1.8 构建）
   - 07:11:20.392 扩展停止（state=stopped）；
   - 07:11:22.257 [ui] vpn lost -> 07:11:22.299 start accepted（约 42 ms）；
   - 07:11:25.115 kernel state: running；新 :vpn 进程出现。
6. 重新安装/重新打开后的自动恢复
   - 安装新包并启动后，因 desired=true，日志出现：
     [2026-12-31T07:13:38.549Z] [ui] page show: vpn desired but off, restore vpn
   - 随后 VPN 状态恢复 running，说明“期望状态 + 看门狗”在 UI 进程重启后生效。
7. UI 停止 VPN
   - 点击仪表页停止按钮后：
     vpn-desired.json = {"on":false}
     official/vpn-state.json = phase=stopped
     :vpn 进程消失
     日志：
     [2026-12-31T07:14:09.095Z] [ui] continuous task stopped id=287
     [2026-12-31T07:14:19.364Z] watchdog unregistered
     [2026-12-31T07:14:19.368Z] watchdog chain work stopped
8. 本机代理模式（F39-9 自动恢复验证）
   - 通过 设置 -> 服务 -> 服务模式 -> 本机代理 切换成功（截图：singbox-1.1.8-fix39-service-mode.png）；
   - 点击启动后：local-proxy-active.json = {"on":true,"pid":33263,...}，
     vpn-desired.json={"on":false}，无 :vpn 进程；
   - 按 HOME 后：
     [2026-12-31T07:17:52.356Z] [ui] continuous task started (dataTransfer) id=288 notificationId=130
   - aa force-stop 后进程全部消失；重新 aa start 后：
     [2026-12-31T07:18:00.288Z] [ui] local proxy was active before ui restart, restoring
     新进程 PID 35641，local-proxy-active.json 更新为 {"on":true,"pid":35641,...}
   - 仪表页显示“已启动”、隧道 0、节点延迟 225 ms（截图：singbox-1.1.8-fix39-local-restored.png）。
9. 验证结束状态
   - 已停止本机代理（local-proxy-active.json={"on":false}）；
   - 已切回 VPN 模式（服务页显示 服务模式 VPN、服务状态 未启动、VPN 未启用；
     截图：singbox-1.1.8-fix39-back-vpn.png）；
   - vpn-desired.json={"on":false}，vpn-state phase=stopped，无 :vpn 进程；
   - UI 进程 PID 35641 正常存活。

二、说明
- 验证中未出现系统 VPN 授权弹窗（设备此前已授权），未代替用户点击任何授权对话框。
- 未修改系统电池白名单/后台管理设置。
- 设备时间与主机时差：设备状态时间戳/日志为 UTC，截图状态栏为本地时间（Asia/Shanghai）。
- 截图文件均位于 E:\1\文档\证据附件\。
```

<a id="appendix-c"></a>

## 附录 C：其余文本证据（全文，折叠）

<details>
<summary>singbox-1.1.7-fix38-build-signed.log（52.5 KB）</summary>

```text
��= = =   h v i g o r w   a s s e m b l e H a p   = = = 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ P r e B u i l d . . .   a f t e r   1 7 1   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ C r e a t e M o d u l e I n f o . . .   a f t e r   2   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ G e n e r a t e M e t a d a t a . . .   a f t e r   3   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ C o n f i g u r e C m a k e . . .   a f t e r   1 3   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ M e r g e P r o f i l e . . .   a f t e r   4 4   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ C r e a t e B u i l d P r o f i l e . . .   a f t e r   2   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ P r e C h e c k S y s c a p . . .   a f t e r   1   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ G e n e r a t e P k g C o n t e x t I n f o . . .   a f t e r   1 0   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ G e n e r a t e P k g S d k I n f o . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ P r o c e s s I n t e g r a t e d H s p . . .   a f t e r   1   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ B u i l d N a t i v e W i t h C m a k e . . .   a f t e r   1 6   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ M a k e P a c k I n f o . . .   a f t e r   3   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ S y s c a p T r a n s f o r m . . .   a f t e r   1 4   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ P r o c e s s P r o f i l e . . .   a f t e r   1 0 1   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ P r o c e s s R o u t e r M a p . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ P r o c e s s S h a r e C o n f i g . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ P r o c e s s S t a r t u p C o n f i g . . .   a f t e r   1   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ P r o c e s s R e s o u r c e . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ G e n e r a t e L o a d e r J s o n . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ C o m p i l e R e s o u r c e . . .   a f t e r   5 9 4   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ B u i l d J S . . .   a f t e r   3   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ B u i l d N a t i v e W i t h N i n j a . . .   a f t e r   8 6   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ P r o c e s s L i b s . . .   a f t e r   9 5 1   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ D o N a t i v e S t r i p . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ C a c h e N a t i v e L i b s . . .      [ 3 9 m 
 
 p o w e r s h e l l . e x e   :   >   h v i g o r    [ 3 3 m W A R N :    [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / 
 
 c o m m o n / A s y n c C o n t r o l . e t s : 4 0 : 2 6 
 
 @b(WMOn  L�: 1   W[&{:   4 6 7 
 
 +   . . .   d e = 1 ;   t r y   {   p o w e r s h e l l . e x e   - N o P r o f i l e   - E x e c u t i o n P o l i c y   B y p a s s   - F i l e   '   . . . 
 
 +                                   ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ 
 
         +   C a t e g o r y I n f o                     :   N o t S p e c i f i e d :   ( >   h v i g o r    [ 3 3 m W . . . n t r o l . e t s : 4 0 : 2 6 : S t r i n g )   [ ] ,   R e m o t e E x c e p t i o n 
 
         +   F u l l y Q u a l i f i e d E r r o r I d   :   N a t i v e C o m m a n d E r r o r 
 
   
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / A s y n c C o n t r o l . e t s : 7 4 : 2 6 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / V p n S t a t e . e t s : 5 2 : 1 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / V p n S t a t e . e t s : 6 0 : 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 2 3 1 : 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 2 3 6 : 1 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 2 4 1 : 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 2 5 6 : 1 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 2 6 2 : 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 9 0 9 : 3 3 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 9 1 5 : 3 4 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 9 2 1 : 2 5 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 1 1 2 8 : 1 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 1 1 3 0 : 3 3 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 1 1 4 9 : 3 4 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / e n t r y a b i l i t y / E n t r y A b i l i t y . e t s : 7 8 4 : 3 8 
 
   T h e   ' u p d a t e D a t a T r a n s f e r P r o g r e s s '   A P I   i s   s u p p o r t e d   s i n c e   S D K   v e r s i o n   2 6 . 0 . 1 .   H o w e v e r ,   t h e   c u r r e n t   c o m p a t i b l e   S D K   v e r s i o 
 
 n   i s   2 6 . 0 . 0 . 
 
   I t   i s   r e c o m m e n d e d   t o   u s e   a p i A v a i l a b l e   t o   s a f e g u a r d   A P I   c o m p a t i b i l i t y . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / s h a r e e x t e n s i o n / T a i l d r o p S h a r e A b i l i t y . e 
 
 t s : 6 2 : 5 0 
 
   T h e   s y s t e m   c a p a c i t y   o f   t h i s   a p i   ' s y s t e m S h a r e '   i s   n o t   s u p p o r t e d   o n   a l l   d e v i c e s 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / s h a r e e x t e n s i o n / T a i l d r o p S h a r e A b i l i t y . e 
 
 t s : 6 2 : 6 2 
 
   T h e   s y s t e m   c a p a c i t y   o f   t h i s   a p i   ' g e t S h a r e d D a t a '   i s   n o t   s u p p o r t e d   o n   a l l   d e v i c e s 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / s h a r e e x t e n s i o n / T a i l d r o p S h a r e A b i l i t y . e 
 
 t s : 6 3 : 5 6 
 
   T h e   s y s t e m   c a p a c i t y   o f   t h i s   a p i   ' g e t R e c o r d s '   i s   n o t   s u p p o r t e d   o n   a l l   d e v i c e s 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / s h a r e e x t e n s i o n / T a i l d r o p S h a r e A b i l i t y . e 
 
 t s : 7 3 : 2 0 
 
   T h e   s y s t e m   c a p a c i t y   o f   t h i s   a p i   ' u r i '   i s   n o t   s u p p o r t e d   o n   a l l   d e v i c e s 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / s h a r e e x t e n s i o n / T a i l d r o p S h a r e A b i l i t y . e 
 
 t s : 7 3 : 4 4 
 
   T h e   s y s t e m   c a p a c i t y   o f   t h i s   a p i   ' u r i '   i s   n o t   s u p p o r t e d   o n   a l l   d e v i c e s 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / s h a r e e x t e n s i o n / T a i l d r o p S h a r e A b i l i t y . e 
 
 t s : 7 4 : 2 5 
 
   T h e   s y s t e m   c a p a c i t y   o f   t h i s   a p i   ' c o n t e n t '   i s   n o t   s u p p o r t e d   o n   a l l   d e v i c e s 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / s h a r e e x t e n s i o n / T a i l d r o p S h a r e A b i l i t y . e 
 
 t s : 7 9 : 4 2 
 
   T h e   s y s t e m   c a p a c i t y   o f   t h i s   a p i   ' c o n t e n t '   i s   n o t   s u p p o r t e d   o n   a l l   d e v i c e s 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / s h a r e e x t e n s i o n / T a i l d r o p S h a r e A b i l i t y . e 
 
 t s : 1 4 4 : 1 3 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 5 7 : 6 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 6 1 : 1 2 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 6 1 : 3 7 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 6 1 : 5 4 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 6 1 : 6 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 6 3 : 3 4 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 7 2 : 1 2 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 7 2 : 3 7 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 7 2 : 5 4 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 7 2 : 6 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 7 7 : 1 1 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 7 8 : 2 5 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 8 0 : 1 2 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 8 0 : 2 7 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 8 1 : 1 5 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 8 3 : 6 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / T a i l s c a l e T e r m i n a l . e t s : 1 7 6 : 2 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / T a i l s c a l e T e r m i n a l . e t s : 1 8 4 : 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C l a s h A p i . e t s : 9 0 : 3 3 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C l a s h A p i . e t s : 1 4 0 : 1 8 
 
   ' s h o w T o a s t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T e r m i n a l S e t t i n g s . 
 
 e t s : 1 8 : 5 0 
 
   ' g e t S y s t e m F o n t L i s t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T e r m i n a l S e t t i n g s . 
 
 e t s : 3 7 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T e r m i n a l S e t t i n g s . 
 
 e t s : 6 3 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / T a i l s c a l e F i l e s . e t s : 1 2 6 : 3 0 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T e r m i n a l V i e w . e t s : 
 
 7 5 : 7 0 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T e r m i n a l V i e w . e t s : 
 
 1 7 9 : 4 2 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T e r m i n a l V i e w . e t s : 
 
 1 9 6 : 5 9 
 
   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . p e r m i s s i o n . R E A D _ P A S T E B O A R D   [ s i n c e   1 2 ] 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T o o l s . e t s : 1 4 7 : 6 5 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T o o l s . e t s : 2 6 9 : 4 2 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T o o l s . e t s : 4 7 8 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T o o l s . e t s : 5 2 2 : 4 2 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T o o l s . e t s : 5 5 7 : 5 
 
   ' A l e r t D i a l o g '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T o o l s . e t s : 5 5 7 : 1 7 
 
   ' s h o w '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T o o l s . e t s : 7 6 2 : 1 1 
 
   ' A l e r t D i a l o g '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T o o l s . e t s : 7 6 2 : 2 3 
 
   ' s h o w '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / S u b s c r i p t i o n s . e t s : 1 3 1 : 1 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / S u b s c r i p t i o n s . e t s : 1 3 6 : 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / S u b s c r i p t i o n s . e t s : 1 4 7 : 1 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / S u b s c r i p t i o n s . e t s : 1 5 5 : 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / S u b s c r i p t i o n s . e t s : 9 4 0 : 3 1 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / S u b s c r i p t i o n s . e t s : 1 3 1 3 : 4 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / O v p n I m p o r t . e t s : 1 6 7 : 4 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l U i M o d u l e s . e t s : 2 8 : 2 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 6 1 8 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 2 5 8 9 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 3 6 4 : 5 2 
 
   ' F a u l t L o g g e r '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 3 6 4 : 6 4 
 
   ' q u e r y '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 3 6 4 : 7 0 
 
   ' F a u l t L o g g e r '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 3 6 4 : 8 2 
 
   ' F a u l t T y p e '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 3 6 4 : 9 2 
 
   ' J S _ C R A S H '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 3 6 5 : 5 3 
 
   ' F a u l t L o g g e r '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 3 6 5 : 6 5 
 
   ' q u e r y '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 3 6 5 : 7 1 
 
   ' F a u l t L o g g e r '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 3 6 5 : 8 3 
 
   ' F a u l t T y p e '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 3 6 5 : 9 3 
 
   ' C P P _ C R A S H '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 3 6 9 : 3 8 
 
   ' t i m e s t a m p '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 3 6 9 : 6 2 
 
   ' r e a s o n '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 3 7 0 : 1 6 
 
   ' s u m m a r y '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 3 7 0 : 4 4 
 
   ' s u m m a r y '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 3 7 1 : 3 2 
 
   ' s u m m a r y '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 5 3 3 : 2 0 
 
   ' s h o w D i a l o g '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 5 7 3 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 6 2 0 : 5 3 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 6 3 1 : 7 
 
   ' A l e r t D i a l o g '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 6 3 1 : 1 9 
 
   ' s h o w '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 7 4 8 : 4 2 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 2 2 4 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 2 3 3 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 3 7 1 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 4 4 8 : 4 2 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 4 9 3 : 2 0 
 
   ' s h o w D i a l o g '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 5 7 5 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 6 2 3 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 7 2 2 : 4 5 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 8 2 4 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 8 4 9 : 3 3 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 5 8 7 1 : 6 1 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ C o m p i l e A r k T S . . .   a f t e r   5   s   2 9 9   m s    [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 5 8 8 4 : 1 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 9 5 3 1 : 4 2 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 9 5 5 3 : 4 2 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 9 8 6 5 : 4 3 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 9 8 6 6 : 5 3 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 9 9 1 7 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 9 9 4 8 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 0 2 1 0 : 4 2 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 0 2 1 1 : 4 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 0 8 3 9 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 0 8 8 5 : 2 1 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 0 8 8 7 : 2 3 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 0 9 0 1 : 3 2 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 0 9 1 3 : 3 2 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 0 9 3 2 : 1 0 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 0 9 4 4 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 1 4 6 8 : 4 6 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 1 5 0 7 : 4 5 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 1 6 6 0 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 2 2 6 3 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 3 0 5 3 : 2 1 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 3 0 6 0 : 2 1 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 3 0 6 8 : 3 0 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 3 0 8 5 : 1 0 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 3 4 1 9 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 3 6 8 5 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ G e n e r a t e P k g M o d u l e J s o n . . .   a f t e r   4   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ P r o c e s s C o m p i l e d R e s o u r c e s . . .   a f t e r   1   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ P a c k a g e H a p . . .   a f t e r   2   s   9 4 9   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ P a c k i n g C h e c k . . .   a f t e r   1 0   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ S i g n H a p . . .   a f t e r   2   s   9 5 9   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ C o l l e c t D e b u g S y m b o l . . .   a f t e r   7 7   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : a s s e m b l e H a p . . .   a f t e r   1   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m B U I L D   S U C C E S S F U L   i n   1 9   s   1 7 2   m s    [ 3 9 m 
 
 
 
 3 3   t a s k s   i n   t o t a l :   2 6   e x e c u t e d ,   7   u p - t o - d a t e 
 
 e n t r y - d e f a u l t - s i g n e d . h a p     1 3 5 , 2 9 4   K B 
 
 e n t r y - d e f a u l t - u n s i g n e d . h a p     1 3 4 , 2 1 3   K B 
 
 = = =   v e r i f y - r e l e a s e . p s 1   = = = 
 
 
 
 = = =   E : \ 1 \ g i t h u b \ h a r m o n y \ D e m o \ e n t r y \ b u i l d \ d e f a u l t \ o u t p u t s \ d e f a u l t \ e n t r y - d e f a u l t - s i g n e d . h a p   = = = 
 
     1 3 2 . 1   M B     S H A 2 5 6   F 1 D E 3 D 3 3 E 3 1 1 7 7 C 0 6 7 C A 5 1 4 D 7 3 9 A 2 D 1 7 D 1 B 9 7 1 5 C A 0 6 4 D 4 8 C E E 3 E 6 E D A F C 3 7 5 1 5 D 
 
     [ O K ]       �_ �ag�vP�hQ�m o d u l e . j s o n   /   m o d u l e s . a b c   /   l i b e n t r y . s o   /   c o n f i g . j s o n 	�
 
     [ O K ]       �S�Q8hS:   1 . 1 5 . 0 - b e t a . 6 - r e F 1 n d . 1   +   1 . 1 5 . 0 - b e t a . 6   +   �[�e( 1 . 1 5 . 0 - b e t a . 6 ) ,   $N*N  . s o   qQ  1 2 2 . 9   M B 
 
     [ O K ]       �e  e x e c p r o b e   /   l i b e x e c b i n   /   l i b g o p r o b e   /   * . b a k   /   s o u r c e M a p s . m a p 
 
     [ O K ]       �Q�Hr,g  1 . 1 . 2 1   /   1 0 0 0 0 3 1 
 
     [ O K ]       r e l e a s e   �g�^�d e b u g = f a l s e 	�
 
     [ O K ]       c o n f i g . j s o n   �]�QS����p:N`SMO�W
T  /   hQ��  U U I D 	�
 
     [ O K ]       v p n - c o n f i g . j s o n   �]�QS����p:N`SMO�W
T  /   hQ��  U U I D 	�
 
     [ O K ]       *g}T-NOea2N�3   *NĉR	�
 
     [ O K ]       �N�V�sAQ��f�e�vQYO:_6R  H T T P S 
 
     [ O K ]       �]~{
T
 
 
 
 = = =   E : \ 1 \ g i t h u b \ h a r m o n y \ D e m o \ e n t r y \ b u i l d \ d e f a u l t \ o u t p u t s \ d e f a u l t \ e n t r y - d e f a u l t - u n s i g n e d . h a p   = = = 
 
     1 3 1 . 1   M B     S H A 2 5 6   F 9 3 2 0 1 F 2 9 5 9 4 0 0 8 2 C 7 2 B C 6 6 0 A 3 D E 5 9 C A C D 6 7 7 1 8 9 F C B 0 B 3 4 A 8 2 2 E 2 8 C E 0 8 3 0 0 E 9 1 
 
     [ O K ]       �_ �ag�vP�hQ�m o d u l e . j s o n   /   m o d u l e s . a b c   /   l i b e n t r y . s o   /   c o n f i g . j s o n 	�
 
     [ O K ]       �S�Q8hS:   1 . 1 5 . 0 - b e t a . 6 - r e F 1 n d . 1   +   1 . 1 5 . 0 - b e t a . 6   +   �[�e( 1 . 1 5 . 0 - b e t a . 6 ) ,   $N*N  . s o   qQ  1 2 2 . 9   M B 
 
     [ O K ]       �e  e x e c p r o b e   /   l i b e x e c b i n   /   l i b g o p r o b e   /   * . b a k   /   s o u r c e M a p s . m a p 
 
     [ O K ]       �Q�Hr,g  1 . 1 . 2 1   /   1 0 0 0 0 3 1 
 
     [ O K ]       r e l e a s e   �g�^�d e b u g = f a l s e 	�
 
     [ O K ]       c o n f i g . j s o n   �]�QS����p:N`SMO�W
T  /   hQ��  U U I D 	�
 
     [ O K ]       v p n - c o n f i g . j s o n   �]�QS����p:N`SMO�W
T  /   hQ��  U U I D 	�
 
     [ O K ]       *g}T-NOea2N�3   *NĉR	�
 
     [ O K ]       �N�V�sAQ��f�e�vQYO:_6R  H T T P S 
 
     [ O K ]       *g~{
T�AQ��	�
 
 
 
 �~�g:   P A S S �0   y�f�JT	�
 
 
```

</details>

<details>
<summary>singbox-1.1.7-fix38-final-regression.txt（45 B）</summary>

```text
﻿FINAL_REGRESSION pass=47 fail=0 total=47
```

</details>

<details>
<summary>singbox-1.1.7-fix38-layout.json（71.5 KB）</summary>

```json
{"attributes":{"accessibilityId":"","backgroundColor":"","backgroundImage":"","blur":"","bounds":"[0,0][1128,2444]","checkable":"","checked":"","clickable":"","clip":"","description":"","displayId":"","enabled":"","focused":"","hitTestBehavior":"","hostWindowId":"","id":"","key":"","longClickable":"","opacity":"","origBounds":"","originalText":"","scrollable":"","selected":"","text":"","type":"","zIndex":""},"children":[{"attributes":{"abilityName":"EntryAbility","accessibilityId":"0","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[0,267][1128,2444]","bundleName":"com.singuedene.singbox","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"true","hashcode":"1366:0","hierarchy":"ROOT1366","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[0,0][1128,2444]","originalText":"","pagePath":"pages/Index","scrollable":"false","selected":"false","text":"","type":"root","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"4","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[0,267][1128,2360]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"true","hashcode":"1366:4","hierarchy":"ROOT1366,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[0,126][1128,2360]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"5","backgroundColor":"#FFF2F3F5","backgroundImage":"empty source","blur":"","bounds":"[0,267][1128,2360]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:5","hierarchy":"ROOT1366,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[0,126][1128,2360]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"6","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[0,267][1128,2360]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:6","hierarchy":"ROOT1366,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[0,126][1128,2360]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Column","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"8","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[0,267][1128,2138]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:8","hierarchy":"ROOT1366,0,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[0,126][1128,2138]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Column","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"9","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[0,126][683,362]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:9","hierarchy":"ROOT1366,0,0,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[0,126][1128,362]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"10","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[72,201][252,306]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:10","hierarchy":"ROOT1366,0,0,0,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[72,201][252,306]","originalText":"仪表","scrollable":"false","selected":"false","text":"仪表","type":"Text","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"11","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[252,180][683,326]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:11","hierarchy":"ROOT1366,0,0,0,0,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[252,180][988,326]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Blank","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"12","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[988,180][1056,326]","checkable":"false","checked":"false","clickable":"true","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:12","hierarchy":"ROOT1366,0,0,0,0,0,2","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[988,180][1056,326]","originalText":"⋮","scrollable":"false","selected":"false","text":"⋮","type":"Text","visible":"true","zIndex":"0"},"children":[]}]},{"attributes":{"accessibilityId":"13","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[0,362][1128,2138]","checkable":"false","checked":"false","clickable":"false","clip":"true","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:13","hierarchy":"ROOT1366,0,0,0,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[0,362][1128,2138]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Scroll","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"14","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[0,362][1128,1402]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:14","hierarchy":"ROOT1366,0,0,0,0,1,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[0,362][1128,1402]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Column","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"16","backgroundColor":"#FFFFFFFF","backgroundImage":"empty source","blur":"","bounds":"[60,362][1068,940]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:16","hierarchy":"ROOT1366,0,0,0,0,1,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[60,362][1068,940]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Column","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"17","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[108,410][1020,518]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:17","hierarchy":"ROOT1366,0,0,0,0,1,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[108,410][1020,518]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"18","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[108,439][159,490]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:18","hierarchy":"ROOT1366,0,0,0,0,1,0,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[108,439][159,490]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Image","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"19","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[183,436][280,492]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:19","hierarchy":"ROOT1366,0,0,0,0,1,0,0,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[183,436][280,492]","originalText":"配置","scrollable":"false","selected":"false","text":"配置","type":"Text","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"20","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[304,410][888,518]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:20","hierarchy":"ROOT1366,0,0,0,0,1,0,0,0,2","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[304,410][888,518]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Blank","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"21","backgroundColor":"#FFE9EBF0","backgroundImage":"empty source","blur":"","bounds":"[912,410][1020,518]","checkable":"false","checked":"false","clickable":"true","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:21","hierarchy":"ROOT1366,0,0,0,0,1,0,0,0,3","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[912,410][1020,518]","originalText":"＋","scrollable":"false","selected":"false","text":"＋","type":"Text","visible":"true","zIndex":"0"},"children":[]}]},{"attributes":{"accessibilityId":"22","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[108,554][1020,556]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:22","hierarchy":"ROOT1366,0,0,0,0,1,0,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[108,554][1020,556]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"23","backgroundColor":"#FFE2E4E9","backgroundImage":"empty source","blur":"","bounds":"[255,554][1020,556]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:23","hierarchy":"ROOT1366,0,0,0,0,1,0,0,1,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[255,554][1020,556]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[]}]},{"attributes":{"accessibilityId":"73","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[108,592][1020,892]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:73","hierarchy":"ROOT1366,0,0,0,0,1,0,0,2","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[108,592][1020,892]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Column","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"74","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[108,592][1020,730]","checkable":"false","checked":"false","clickable":"true","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:74","hierarchy":"ROOT1366,0,0,0,0,1,0,0,2,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[108,592][1020,730]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"75","backgroundColor":"#FFEDE9FF","backgroundImage":"empty source","blur":"","bounds":"[108,592][246,730]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:75","hierarchy":"ROOT1366,0,0,0,0,1,0,0,2,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[108,592][246,730]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Column","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"76","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[144,628][210,694]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:76","hierarchy":"ROOT1366,0,0,0,0,1,0,0,2,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[144,628][210,694]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Image","visible":"true","zIndex":"0"},"children":[]}]},{"attributes":{"accessibilityId":"77","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[282,599][1020,723]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:77","hierarchy":"ROOT1366,0,0,0,0,1,0,0,2,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[282,599][1020,723]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Column","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"78","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[282,599][1020,666]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:78","hierarchy":"ROOT1366,0,0,0,0,1,0,0,2,0,1,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[282,599][1020,666]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"79","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[282,599][840,666]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:79","hierarchy":"ROOT1366,0,0,0,0,1,0,0,2,0,1,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[282,599][840,666]","originalText":"配置 1","scrollable":"false","selected":"false","text":"配置 1","type":"Text","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"81","backgroundColor":"#FFE9EBF0","backgroundImage":"empty source","blur":"","bounds":"[858,606][966,659]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:81","hierarchy":"ROOT1366,0,0,0,0,1,0,0,2,0,1,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[858,606][966,659]","originalText":"本地","scrollable":"false","selected":"false","text":"本地","type":"Text","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"82","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[984,615][1020,651]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:82","hierarchy":"ROOT1366,0,0,0,0,1,0,0,2,0,1,0,2","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"0.350000","origBounds":"[984,615][1020,651]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Image","visible":"true","zIndex":"0"},"children":[]}]},{"attributes":{"accessibilityId":"83","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[282,681][1020,723]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:83","hierarchy":"ROOT1366,0,0,0,0,1,0,0,2,0,1,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[282,681][1020,723]","originalText":"本地配置","scrollable":"false","selected":"false","text":"本地配置","type":"Text","visible":"true","zIndex":"0"},"children":[]}]}]},{"attributes":{"accessibilityId":"84","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[108,772][1020,892]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:84","hierarchy":"ROOT1366,0,0,0,0,1,0,0,2,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[108,772][1020,892]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"85","backgroundColor":"#FFE9EBF0","backgroundImage":"empty source","blur":"","bounds":"[108,772][552,892]","checkable":"false","checked":"false","clickable":"true","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:85","hierarchy":"ROOT1366,0,0,0,0,1,0,0,2,1,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[108,772][552,892]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"86","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[258,808][306,856]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:86","hierarchy":"ROOT1366,0,0,0,0,1,0,0,2,1,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"0.900000","origBounds":"[258,808][306,856]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Image","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"87","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[324,809][403,855]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:87","hierarchy":"ROOT1366,0,0,0,0,1,0,0,2,1,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[324,809][403,855]","originalText":"编辑","scrollable":"false","selected":"false","text":"编辑","type":"Text","visible":"true","zIndex":"0"},"children":[]}]},{"attributes":{"accessibilityId":"89","backgroundColor":"#FFE9EBF0","backgroundImage":"empty source","blur":"","bounds":"[576,772][1020,892]","checkable":"false","checked":"false","clickable":"true","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:89","hierarchy":"ROOT1366,0,0,0,0,1,0,0,2,1,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[576,772][1020,892]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"90","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[726,808][774,856]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:90","hierarchy":"ROOT1366,0,0,0,0,1,0,0,2,1,1,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"0.900000","origBounds":"[726,808][774,856]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Image","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"91","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[792,809][871,855]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:91","hierarchy":"ROOT1366,0,0,0,0,1,0,0,2,1,1,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[792,809][871,855]","originalText":"分享","scrollable":"false","selected":"false","text":"分享","type":"Text","visible":"true","zIndex":"0"},"children":[]}]}]}]}]},{"attributes":{"accessibilityId":"27","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[60,982][1068,1402]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:27","hierarchy":"ROOT1366,0,0,0,0,1,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[60,982][1068,1402]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Blank","visible":"true","zIndex":"0"},"children":[]}]}]}]},{"attributes":{"accessibilityId":"29","backgroundColor":"#FFFFFFFF","backgroundImage":"empty source","blur":"","bounds":"[0,2138][1128,2360]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:29","hierarchy":"ROOT1366,0,0,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[0,2138][1128,2360]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"30","backgroundColor":"#FFE9EBF0","backgroundImage":"empty source","blur":"","bounds":"[24,2151][294,2325]","checkable":"false","checked":"false","clickable":"true","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:30","hierarchy":"ROOT1366,0,0,0,1,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[24,2151][294,2325]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Column","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"31","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[128,2180][191,2243]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:31","hierarchy":"ROOT1366,0,0,0,1,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[128,2180][191,2243]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Image","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"32","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[126,2258][192,2297]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:32","hierarchy":"ROOT1366,0,0,0,1,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[126,2258][192,2297]","originalText":"仪表","scrollable":"false","selected":"false","text":"仪表","type":"Text","visible":"true","zIndex":"0"},"children":[]}]},{"attributes":{"accessibilityId":"33","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[294,2151][564,2325]","checkable":"false","checked":"false","clickable":"true","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:33","hierarchy":"ROOT1366,0,0,0,1,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[294,2151][564,2325]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Column","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"34","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[398,2180][461,2243]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:34","hierarchy":"ROOT1366,0,0,0,1,1,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"0.420000","origBounds":"[398,2180][461,2243]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Image","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"35","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[396,2258][462,2297]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:35","hierarchy":"ROOT1366,0,0,0,1,1,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[396,2258][462,2297]","originalText":"日志","scrollable":"false","selected":"false","text":"日志","type":"Text","visible":"true","zIndex":"0"},"children":[]}]},{"attributes":{"accessibilityId":"36","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[564,2151][834,2325]","checkable":"false","checked":"false","clickable":"true","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:36","hierarchy":"ROOT1366,0,0,0,1,2","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[564,2151][834,2325]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Column","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"37","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[668,2180][731,2243]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:37","hierarchy":"ROOT1366,0,0,0,1,2,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"0.420000","origBounds":"[668,2180][731,2243]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Image","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"38","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[666,2258][732,2297]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:38","hierarchy":"ROOT1366,0,0,0,1,2,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[666,2258][732,2297]","originalText":"工具","scrollable":"false","selected":"false","text":"工具","type":"Text","visible":"true","zIndex":"0"},"children":[]}]},{"attributes":{"accessibilityId":"39","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[834,2151][1104,2325]","checkable":"false","checked":"false","clickable":"true","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:39","hierarchy":"ROOT1366,0,0,0,1,3","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[834,2151][1104,2325]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Column","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"40","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[938,2180][1001,2243]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:40","hierarchy":"ROOT1366,0,0,0,1,3,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"0.420000","origBounds":"[938,2180][1001,2243]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Image","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"41","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[936,2258][1002,2297]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:41","hierarchy":"ROOT1366,0,0,0,1,3,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[936,2258][1002,2297]","originalText":"设置","scrollable":"false","selected":"false","text":"设置","type":"Text","visible":"true","zIndex":"0"},"children":[]}]}]}]}]},{"attributes":{"accessibilityId":"43","backgroundColor":"#FF0A59F7","backgroundImage":"empty source","blur":"","bounds":"[876,1868][1068,2060]","checkable":"false","checked":"false","clickable":"true","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:43","hierarchy":"ROOT1366,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[876,1868][1068,2060]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Button","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"44","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[933,1925][1011,2003]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1366:44","hierarchy":"ROOT1366,0,1,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"1366","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[933,1925][1011,2003]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Image","visible":"true","zIndex":"0"},"children":[]}]}]}]},{"attributes":{"abilityName":"","accessibilityId":"597","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[0,0][1128,126]","bundleName":"com.ohos.sceneboard","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:597","hierarchy":"ROOT27","hint":"","hitTestBehavior":"HitTestMode.None","hostWindowId":"27","id":"session27","key":"session27","longClickable":"false","opacity":"1.000000","origBounds":"[0,0][1128,126]","originalText":"","pagePath":"","scrollable":"false","selected":"false","text":"","type":"WindowScene","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"598","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[0,0][1128,126]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:598","hierarchy":"ROOT27,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"StatusBarBox","key":"StatusBarBox","longClickable":"false","opacity":"1.000000","origBounds":"[0,0][1128,126]","originalText":"","scrollable":"false","selected":"false","text":"","type":"__Common__","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"604","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[0,0][1128,126]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:604","hierarchy":"ROOT27,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[0,0][1128,126]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"607","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[0,0][1128,126]","checkable":"false","checked":"false","clickable":"true","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:607","hierarchy":"ROOT27,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"StatusBarBridgeView","key":"StatusBarBridgeView","longClickable":"true","opacity":"1.000000","origBounds":"[0,0][1128,126]","originalText":"","scrollable":"false","selected":"false","text":"","type":"__Common__","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"609","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[0,0][1128,126]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:609","hierarchy":"ROOT27,0,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[0,0][1128,126]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"611","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[94,40][1035,112]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:611","hierarchy":"ROOT27,0,0,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"status_bar_color_picker","key":"status_bar_color_picker","longClickable":"false","opacity":"1.000000","origBounds":"[94,40][1035,112]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"612","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"0.00px","bounds":"[0,0][1128,126]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:612","hierarchy":"ROOT27,0,0,0,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"StatusBarView","key":"StatusBarView","longClickable":"false","opacity":"1.000000","origBounds":"[0,0][1128,126]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"415664","backgroundColor":"#FFF7F8FA","backgroundImage":"empty source","blur":"","bounds":"[0,0][1128,126]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:415664","hierarchy":"ROOT27,0,0,0,0,1,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"StatusBarBackground_Row_0","key":"StatusBarBackground_Row_0","longClickable":"false","opacity":"1.000000","origBounds":"[0,0][1128,126]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"618","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[94,40][1128,112]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:618","hierarchy":"ROOT27,0,0,0,0,1,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"sbg_left","key":"sbg_left","longClickable":"false","opacity":"1.000000","origBounds":"[94,40][1222,112]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"619","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[94,40][1128,112]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:619","hierarchy":"ROOT27,0,0,0,0,1,1,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[94,40][1222,112]","originalText":"","scrollable":"false","selected":"false","text":"","type":"RelativeContainer","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"685","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[94,40][215,112]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:685","hierarchy":"ROOT27,0,0,0,0,1,1,0,2","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"StatusBarIconWrapper_status_bar_clock","key":"StatusBarIconWrapper_status_bar_clock","longClickable":"false","opacity":"1.000000","origBounds":"[94,40][215,112]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"700","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[94,40][215,112]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"长按时间切换显示格式","displayId":"0","enabled":"true","focused":"false","hashcode":"1:700","hierarchy":"ROOT27,0,0,0,0,1,1,0,2,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"true","opacity":"1.000000","origBounds":"[94,40][215,112]","originalText":"","scrollable":"false","selected":"false","text":"02, :, 19","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"701","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[94,40][215,112]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:701","hierarchy":"ROOT27,0,0,0,0,1,1,0,2,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"ClockStatusView","key":"ClockStatusView","longClickable":"false","opacity":"1.000000","origBounds":"[94,40][215,112]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Flex","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"703","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[94,50][161,103]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:703","hierarchy":"ROOT27,0,0,0,0,1,1,0,2,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[94,50][161,103]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"704","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[94,50][148,103]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:704","hierarchy":"ROOT27,0,0,0,0,1,1,0,2,0,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"TimeView_Text_timeText","key":"TimeView_Text_timeText","longClickable":"false","opacity":"1.000000","origBounds":"[94,50][148,103]","originalText":"","scrollable":"false","selected":"false","text":"","type":"TextClock","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"705","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[94,50][148,103]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:705","hierarchy":"ROOT27,0,0,0,0,1,1,0,2,0,0,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[94,50][148,103]","originalText":"02","scrollable":"false","selected":"false","text":"02","type":"Text","visible":"true","zIndex":"0"},"children":[]}]},{"attributes":{"accessibilityId":"706","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[148,54][161,99]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:706","hierarchy":"ROOT27,0,0,0,0,1,1,0,2,0,0,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"TimeView_Text_timeText","key":"TimeView_Text_timeText","longClickable":"false","opacity":"1.000000","origBounds":"[148,54][161,99]","originalText":":","scrollable":"false","selected":"false","text":":","type":"Text","visible":"true","zIndex":"0"},"children":[]}]},{"attributes":{"accessibilityId":"707","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[161,50][215,103]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:707","hierarchy":"ROOT27,0,0,0,0,1,1,0,2,0,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"TimeView_Text_timeText","key":"TimeView_Text_timeText","longClickable":"false","opacity":"1.000000","origBounds":"[161,50][215,103]","originalText":"","scrollable":"false","selected":"false","text":"","type":"TextClock","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"708","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[161,50][215,103]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:708","hierarchy":"ROOT27,0,0,0,0,1,1,0,2,0,0,1,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[161,50][215,103]","originalText":"19","scrollable":"false","selected":"false","text":"19","type":"Text","visible":"true","zIndex":"0"},"children":[]}]}]}]}]},{"attributes":{"accessibilityId":"688","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[227,40][335,112]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:688","hierarchy":"ROOT27,0,0,0,0,1,1,0,3","hint":"","hitTestBehavior":"HitTestMode.Transparent","hostWindowId":"27","id":"PluginRootComponent_Stack_status_bar_notification_icon","key":"PluginRootComponent_Stack_status_bar_notification_icon","longClickable":"false","opacity":"1.000000","origBounds":"[227,40][335,112]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"412908","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[227,40][335,112]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:412908","hierarchy":"ROOT27,0,0,0,0,1,1,0,3,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[227,40][335,112]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"416209","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[227,55][269,97]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:416209","hierarchy":"ROOT27,0,0,0,0,1,1,0,3,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[227,55][269,97]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"416210","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[227,55][269,97]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:416210","hierarchy":"ROOT27,0,0,0,0,1,1,0,3,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[227,55][269,97]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"416211","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[227,55][269,97]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:416211","hierarchy":"ROOT27,0,0,0,0,1,1,0,3,0,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"__100_20020021_com.huawei.hmsapp.appgallery__-525080562_StatusBarAppIcon","key":"__100_20020021_com.huawei.hmsapp.appgallery__-525080562_StatusBarAppIcon","longClickable":"false","opacity":"1.000000","origBounds":"[227,55][269,97]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Image","visible":"true","zIndex":"0"},"children":[]}]}]},{"attributes":{"accessibilityId":"412911","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[281,55][323,97]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:412911","hierarchy":"ROOT27,0,0,0,0,1,1,0,3,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[281,55][323,97]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"412912","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[281,55][323,97]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:412912","hierarchy":"ROOT27,0,0,0,0,1,1,0,3,0,1,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[281,55][323,97]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"412913","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[281,55][323,97]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:412913","hierarchy":"ROOT27,0,0,0,0,1,1,0,3,0,1,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"__0_1018___1_StatusBarAppIcon","key":"__0_1018___1_StatusBarAppIcon","longClickable":"false","opacity":"1.000000","origBounds":"[281,55][323,97]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Image","visible":"true","zIndex":"0"},"children":[]}]}]}]}]}]}]},{"attributes":{"accessibilityId":"632","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[0,40][1034,112]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:632","hierarchy":"ROOT27,0,0,0,0,1,2","hint":"","hitTestBehavior":"HitTestMode.None","hostWindowId":"27","id":"sbg_right","key":"sbg_right","longClickable":"false","opacity":"1.000000","origBounds":"[-94,40][1034,112]","originalText":"","scrollable":"false","selected":"false","text":"","type":"RelativeContainer","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"407919","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[720,40][777,112]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:407919","hierarchy":"ROOT27,0,0,0,0,1,2,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"StatusBarIconWrapper_status_bar_net_speed","key":"StatusBarIconWrapper_status_bar_net_speed","longClickable":"false","opacity":"1.000000","origBounds":"[720,40][777,112]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"407922","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[726,40][777,112]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:407922","hierarchy":"ROOT27,0,0,0,0,1,2,1,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[726,40][777,112]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Column","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"407923","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[726,52][777,80]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:407923","hierarchy":"ROOT27,0,0,0,0,1,2,1,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"SignalComponent-StatusBarNetspeed_Text_speed","key":"SignalComponent-StatusBarNetspeed_Text_speed","longClickable":"false","opacity":"1.000000","origBounds":"[726,52][777,80]","originalText":"564","scrollable":"false","selected":"false","text":"564","type":"Text","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"407924","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[726,72][777,100]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:407924","hierarchy":"ROOT27,0,0,0,0,1,2,1,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"SignalComponent-StatusBarNetspeed_Text_unit","key":"SignalComponent-StatusBarNetspeed_Text_unit","longClickable":"false","opacity":"1.000000","origBounds":"[726,72][777,100]","originalText":"B/s","scrollable":"false","selected":"false","text":"B/s","type":"Text","visible":"true","zIndex":"0"},"children":[]}]}]},{"attributes":{"accessibilityId":"408003","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[777,40][846,112]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:408003","hierarchy":"ROOT27,0,0,0,0,1,2,2","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"StatusBarIconWrapper_status_bar_wifi","key":"StatusBarIconWrapper_status_bar_wifi","longClickable":"false","opacity":"1.000000","origBounds":"[777,40][846,112]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"408006","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[783,40][846,112]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:408006","hierarchy":"ROOT27,0,0,0,0,1,2,2,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[783,40][846,112]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"408010","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[783,52][846,100]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:408010","hierarchy":"ROOT27,0,0,0,0,1,2,2,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"WifiComponent-WifiIcon_Image_wifi_signal_category","key":"WifiComponent-WifiIcon_Image_wifi_signal_category","longClickable":"false","opacity":"1.000000","origBounds":"[783,52][846,100]","originalText":"","scrollable":"false","selected":"false","text":"","type":"SymbolGlyph","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"408008","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[784,52][846,100]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:408008","hierarchy":"ROOT27,0,0,0,0,1,2,2,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"WifiComponent-WifiIcon_Image_wifi_signal_level","key":"WifiComponent-WifiIcon_Image_wifi_signal_level","longClickable":"false","opacity":"1.000000","origBounds":"[784,52][846,100]","originalText":"","scrollable":"false","selected":"false","text":"","type":"SymbolGlyph","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"408009","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[786,52][844,100]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:408009","hierarchy":"ROOT27,0,0,0,0,1,2,2,0,2","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"WifiComponent-WifiIcon_Image_wifi_data_flow","key":"WifiComponent-WifiIcon_Image_wifi_data_flow","longClickable":"false","opacity":"1.000000","origBounds":"[786,52][844,100]","originalText":"","scrollable":"false","selected":"false","text":"","type":"SymbolGlyph","visible":"true","zIndex":"0"},"children":[]}]}]},{"attributes":{"accessibilityId":"777","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[846,40][944,112]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:777","hierarchy":"ROOT27,0,0,0,0,1,2,3","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"StatusBarIconWrapper_status_bar_signal","key":"StatusBarIconWrapper_status_bar_signal","longClickable":"false","opacity":"1.000000","origBounds":"[846,40][944,112]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"832","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[852,40][944,112]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:832","hierarchy":"ROOT27,0,0,0,0,1,2,3,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[852,40][944,112]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"1361","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[852,52][944,100]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:1361","hierarchy":"ROOT27,0,0,0,0,1,2,3,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"stack_signal_group","key":"stack_signal_group","longClickable":"false","opacity":"1.000000","origBounds":"[852,52][944,100]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"1376","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[852,52][944,100]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:1376","hierarchy":"ROOT27,0,0,0,0,1,2,3,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[852,52][944,100]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"1568","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[852,52][944,100]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:1568","hierarchy":"ROOT27,0,0,0,0,1,2,3,0,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"SignalComponent-StackSignalIcon_Image_cellular","key":"SignalComponent-StackSignalIcon_Image_cellular","longClickable":"false","opacity":"1.000000","origBounds":"[852,52][944,100]","originalText":"","scrollable":"false","selected":"false","text":"","type":"SymbolGlyph","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"1379","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[884,52][944,100]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:1379","hierarchy":"ROOT27,0,0,0,0,1,2,3,0,0,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"SignalComponent-StackSignalIcon_Image_cellularImage","key":"SignalComponent-StackSignalIcon_Image_cellularImage","longClickable":"false","opacity":"1.000000","origBounds":"[884,52][944,100]","originalText":"","scrollable":"false","selected":"false","text":"","type":"SymbolGlyph","visible":"true","zIndex":"0"},"children":[]}]},{"attributes":{"accessibilityId":"2198","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[852,52][944,100]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:2198","hierarchy":"ROOT27,0,0,0,0,1,2,3,0,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[852,52][944,100]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"2200","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[852,52][944,100]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:2200","hierarchy":"ROOT27,0,0,0,0,1,2,3,0,0,1,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"SignalComponent-StackSignalIcon_Image_cellular","key":"SignalComponent-StackSignalIcon_Image_cellular","longClickable":"false","opacity":"1.000000","origBounds":"[852,52][944,100]","originalText":"","scrollable":"false","selected":"false","text":"","type":"SymbolGlyph","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"2202","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[883,52][944,100]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:2202","hierarchy":"ROOT27,0,0,0,0,1,2,3,0,0,1,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"SignalComponent-StackSignalIcon_Image_cellularImage","key":"SignalComponent-StackSignalIcon_Image_cellularImage","longClickable":"false","opacity":"1.000000","origBounds":"[883,52][944,100]","originalText":"","scrollable":"false","selected":"false","text":"","type":"SymbolGlyph","visible":"true","zIndex":"0"},"children":[]}]}]}]}]},{"attributes":{"accessibilityId":"782","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[944,40][1034,112]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:782","hierarchy":"ROOT27,0,0,0,0,1,2,4","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"StatusBarIconWrapper_status_bar_battery","key":"StatusBarIconWrapper_status_bar_battery","longClickable":"false","opacity":"1.000000","origBounds":"[944,40][1034,112]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"785","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[950,40][1034,112]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:785","hierarchy":"ROOT27,0,0,0,0,1,2,4,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"BatteryComponent-batteryIcon_Image_batteryIcon","key":"BatteryComponent-batteryIcon_Image_batteryIcon","longClickable":"false","opacity":"1.000000","origBounds":"[950,40][1034,112]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Row","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"786","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[950,52][1034,100]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:786","hierarchy":"ROOT27,0,0,0,0,1,2,4,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[950,52][1034,100]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"788","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[950,52][1034,100]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:788","hierarchy":"ROOT27,0,0,0,0,1,2,4,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[950,52][1034,100]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"792","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[950,52][1034,100]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:792","hierarchy":"ROOT27,0,0,0,0,1,2,4,0,0,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"BatteryComponent-batteryIcon_Image_batteryBorder","key":"BatteryComponent-batteryIcon_Image_batteryBorder","longClickable":"false","opacity":"1.000000","origBounds":"[950,52][1034,100]","originalText":"","scrollable":"false","selected":"false","text":"","type":"SymbolGlyph","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"794","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[958,57][1018,96]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:794","hierarchy":"ROOT27,0,0,0,0,1,2,4,0,0,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"BatteryComponent-batteryIcon_Text_batterySoc","key":"BatteryComponent-batteryIcon_Text_batterySoc","longClickable":"false","opacity":"1.000000","origBounds":"[958,57][1018,96]","originalText":"100","scrollable":"false","selected":"false","text":"100","type":"Text","visible":"true","zIndex":"0"},"children":[]}]}]}]}]}]}]},{"attributes":{"accessibilityId":"354069","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[523,34][607,119]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:354069","hierarchy":"ROOT27,0,0,0,0,2","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"StatusBarView_LiveCapsuleListContainer","key":"StatusBarView_LiveCapsuleListContainer","longClickable":"false","opacity":"1.000000","origBounds":"[523,34][607,119]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"354250","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[523,34][607,119]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"1:354250","hierarchy":"ROOT27,0,0,0,0,2,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"27","id":"[Live]LiveCapsuleListView","key":"[Live]LiveCapsuleListView","longClickable":"false","opacity":"1.000000","origBounds":"[523,34][607,119]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[]}]}]}]}]}]}]},{"attributes":{"abilityName":"","accessibilityId":"0","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[608,126][908,342]","bundleName":"com.huawei.hms.floatingnavigation","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"29:0","hierarchy":"ROOT29","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"29","id":"","key":"","longClickable":"false","opacity":"1.000000","origBounds":"[608,42][908,342]","originalText":"","pagePath":"","scrollable":"false","selected":"false","text":"","type":"root","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"4","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[608,126][908,342]","checkable":"false","checked":"false","clickable":"true","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"29:4","hierarchy":"ROOT29,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"29","id":"","key":"","longClickable":"true","opacity":"1.000000","origBounds":"[608,42][908,342]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Stack","visible":"true","zIndex":"0"},"children":[{"attributes":{"accessibilityId":"5","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[608,126][908,342]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"29:5","hierarchy":"ROOT29,0,0","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"29","id":"","key":"","longClickable":"false","opacity":"0.400000","origBounds":"[608,42][908,342]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Canvas","visible":"true","zIndex":"0"},"children":[]},{"attributes":{"accessibilityId":"6","backgroundColor":"#00000000","backgroundImage":"empty source","blur":"","bounds":"[608,126][908,342]","checkable":"false","checked":"false","clickable":"false","clip":"false","description":"","displayId":"0","enabled":"true","focused":"false","hashcode":"29:6","hierarchy":"ROOT29,0,1","hint":"","hitTestBehavior":"HitTestMode.Default","hostWindowId":"29","id":"","key":"","longClickable":"false","opacity":"0.600000","origBounds":"[608,42][908,342]","originalText":"","scrollable":"false","selected":"false","text":"","type":"Canvas","visible":"true","zIndex":"0"},"children":[]}]}]}]}
```

</details>

<details>
<summary>singbox-1.1.7-fix38-verify-final.log（2.5 KB）</summary>

```text
��
 
 = = =   E : \ 1 \ d i s t \ H a r m o n y O S - s i n g - b o x - 1 . 1 . 7 - u n s i g n e d . h a p   = = = 
 
     1 3 1 . 1   M B     S H A 2 5 6   F 9 3 2 0 1 F 2 9 5 9 4 0 0 8 2 C 7 2 B C 6 6 0 A 3 D E 5 9 C A C D 6 7 7 1 8 9 F C B 0 B 3 4 A 8 2 2 E 2 8 C E 0 8 3 0 0 E 9 1 
 
     [ O K ]       . s h a 2 5 6   Xd��N�e�N
T N�
 
     [ O K ]       �_ �ag�vP�hQ�m o d u l e . j s o n   /   m o d u l e s . a b c   /   l i b e n t r y . s o   /   c o n f i g . j s o n 	�
 
     [ O K ]       �S�Q8hS:   1 . 1 5 . 0 - b e t a . 6 - r e F 1 n d . 1   +   1 . 1 5 . 0 - b e t a . 6   +   �[�e( 1 . 1 5 . 0 - b e t a . 6 ) ,   $N*N  . s o   qQ  1 2 2 . 9   M B 
 
     [ O K ]       �e  e x e c p r o b e   /   l i b e x e c b i n   /   l i b g o p r o b e   /   * . b a k   /   s o u r c e M a p s . m a p 
 
     [ O K ]       �Q�Hr,g  1 . 1 . 2 1   /   1 0 0 0 0 3 1 
 
     [ O K ]       r e l e a s e   �g�^�d e b u g = f a l s e 	�
 
     [ O K ]       c o n f i g . j s o n   �]�QS����p:N`SMO�W
T  /   hQ��  U U I D 	�
 
     [ O K ]       v p n - c o n f i g . j s o n   �]�QS����p:N`SMO�W
T  /   hQ��  U U I D 	�
 
     [ O K ]       *g}T-NOea2N�3   *NĉR	�
 
     [ O K ]       �N�V�sAQ��f�e�vQYO:_6R  H T T P S 
 
     [ O K ]       *g~{
T�AQ��	�
 
 
 
 = = =   E : \ 1 \ d i s t \ H a r m o n y O S - s i n g - b o x - 1 . 1 . 7 - d e b u g - s i g n e d . h a p   = = = 
 
     1 3 2 . 1   M B     S H A 2 5 6   F 1 D E 3 D 3 3 E 3 1 1 7 7 C 0 6 7 C A 5 1 4 D 7 3 9 A 2 D 1 7 D 1 B 9 7 1 5 C A 0 6 4 D 4 8 C E E 3 E 6 E D A F C 3 7 5 1 5 D 
 
     [ O K ]       . s h a 2 5 6   Xd��N�e�N
T N�
 
     [ O K ]       �_ �ag�vP�hQ�m o d u l e . j s o n   /   m o d u l e s . a b c   /   l i b e n t r y . s o   /   c o n f i g . j s o n 	�
 
     [ O K ]       �S�Q8hS:   1 . 1 5 . 0 - b e t a . 6 - r e F 1 n d . 1   +   1 . 1 5 . 0 - b e t a . 6   +   �[�e( 1 . 1 5 . 0 - b e t a . 6 ) ,   $N*N  . s o   qQ  1 2 2 . 9   M B 
 
     [ O K ]       �e  e x e c p r o b e   /   l i b e x e c b i n   /   l i b g o p r o b e   /   * . b a k   /   s o u r c e M a p s . m a p 
 
     [ O K ]       �Q�Hr,g  1 . 1 . 2 1   /   1 0 0 0 0 3 1 
 
     [ O K ]       r e l e a s e   �g�^�d e b u g = f a l s e 	�
 
     [ O K ]       c o n f i g . j s o n   �]�QS����p:N`SMO�W
T  /   hQ��  U U I D 	�
 
     [ O K ]       v p n - c o n f i g . j s o n   �]�QS����p:N`SMO�W
T  /   hQ��  U U I D 	�
 
     [ O K ]       *g}T-NOea2N�3   *NĉR	�
 
     [ O K ]       �N�V�sAQ��f�e�vQYO:_6R  H T T P S 
 
     [ O K ]       �]~{
T
 
 
 
 �~�g:   P A S S �0   y�f�JT	�
 
 
```

</details>

<details>
<summary>singbox-1.1.8-fix39-arkts-check.log（36.1 KB）</summary>

```text
��N o   e r r o r s   f o u n d   i n   8   f i l e ( s ) . 
 
 d e v e c o c l i . c m d   :   
 
 @b(WMOn  L�: 1   W[&{:   1 9 8 
 
 +   . . .   c o   S t u d i o ' ;   &   ' E : \ 1 \ t o o l s \ d e v e c o - c l i \ d e v e c o c l i . c m d '   c h e c k   a r k t s   ' e n t r   . . . 
 
 +                                   ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ 
 
         +   C a t e g o r y I n f o                     :   N o t S p e c i f i e d :   ( : S t r i n g )   [ ] ,   R e m o t e E x c e p t i o n 
 
         +   F u l l y Q u a l i f i e d E r r o r I d   :   N a t i v e C o m m a n d E r r o r 
 
   
 
 W a r n i n g s   ( 1 5 5 ) : 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ A s y n c C o n t r o l . e t s : 4 0 : 2 6   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d 
 
 . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ A s y n c C o n t r o l . e t s : 7 4 : 2 6   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d 
 
 . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C l a s h A p i . e t s : 9 0 : 3 3   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C l a s h A p i . e t s : 9 0 : 3 3   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . p e 
 
 r m i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C l a s h A p i . e t s : 1 4 0 : 1 8   -   w a r n i n g :   ' s h o w T o a s t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C o n f i g F i l e s . e t s : 5 7 : 6   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C o n f i g F i l e s . e t s : 6 1 : 1 2   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C o n f i g F i l e s . e t s : 6 1 : 3 7   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C o n f i g F i l e s . e t s : 6 1 : 5 4   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C o n f i g F i l e s . e t s : 6 1 : 6 9   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C o n f i g F i l e s . e t s : 6 3 : 3 4   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C o n f i g F i l e s . e t s : 7 2 : 1 2   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C o n f i g F i l e s . e t s : 7 2 : 3 7   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C o n f i g F i l e s . e t s : 7 2 : 5 4   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C o n f i g F i l e s . e t s : 7 2 : 6 9   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C o n f i g F i l e s . e t s : 7 7 : 1 1   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C o n f i g F i l e s . e t s : 7 8 : 2 5   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C o n f i g F i l e s . e t s : 8 0 : 1 2   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C o n f i g F i l e s . e t s : 8 0 : 2 7   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C o n f i g F i l e s . e t s : 8 1 : 1 5   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ C o n f i g F i l e s . e t s : 8 3 : 6   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ K e r n e l C o n f i g . e t s : 2 3 1 : 8   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d 
 
 . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ K e r n e l C o n f i g . e t s : 2 3 6 : 1 9   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e 
 
 d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ K e r n e l C o n f i g . e t s : 2 4 1 : 8   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d 
 
 . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ K e r n e l C o n f i g . e t s : 2 5 6 : 1 9   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e 
 
 d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ K e r n e l C o n f i g . e t s : 2 6 2 : 8   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d 
 
 . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ K e r n e l C o n f i g . e t s : 9 0 9 : 3 3   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e 
 
 d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ K e r n e l C o n f i g . e t s : 9 1 5 : 3 4   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e 
 
 d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ K e r n e l C o n f i g . e t s : 9 2 1 : 2 5   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e 
 
 d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ K e r n e l C o n f i g . e t s : 1 1 2 8 : 1 9   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r 
 
 e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ K e r n e l C o n f i g . e t s : 1 1 3 0 : 3 3   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r 
 
 e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ K e r n e l C o n f i g . e t s : 1 1 4 9 : 3 4   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r 
 
 e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ K e r n e l U i M o d u l e s . e t s : 2 8 : 2 8   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i 
 
 r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ O v p n I m p o r t . e t s : 7 8 : 3 8   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . 
 
 p e r m i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ O v p n I m p o r t . e t s : 1 6 7 : 4 9   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ O v p n I m p o r t . e t s : 1 6 7 : 4 9   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s 
 
 . p e r m i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ S u b s c r i p t i o n s . e t s : 1 3 1 : 1 9   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r 
 
 e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ S u b s c r i p t i o n s . e t s : 1 3 6 : 8   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e 
 
 d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ S u b s c r i p t i o n s . e t s : 1 4 7 : 1 9   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r 
 
 e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ S u b s c r i p t i o n s . e t s : 1 5 5 : 8   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e 
 
 d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ S u b s c r i p t i o n s . e t s : 9 4 0 : 3 1   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r 
 
 e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ S u b s c r i p t i o n s . e t s : 9 4 0 : 3 1   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o 
 
 h o s . p e r m i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ S u b s c r i p t i o n s . e t s : 1 0 1 5 : 3 1   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   
 
 o h o s . p e r m i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ S u b s c r i p t i o n s . e t s : 1 3 1 3 : 4 9   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i 
 
 r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ S u b s c r i p t i o n s . e t s : 1 3 1 3 : 4 9   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   
 
 o h o s . p e r m i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ T a i l s c a l e F i l e s . e t s : 1 2 6 : 3 0   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i 
 
 r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ T a i l s c a l e T e r m i n a l . e t s : 1 7 6 : 2 8   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e 
 
 q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ T a i l s c a l e T e r m i n a l . e t s : 1 8 4 : 8   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q 
 
 u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ V p n S t a t e . e t s : 5 2 : 1 9   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ V p n S t a t e . e t s : 6 0 : 8   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m m o n \ W a t c h d o g W o r k . e t s : 1 6 5 : 2 4   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e 
 
 d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m p o n e n t s \ T a i l s c a l e T e r m i n a l S e t t i n g s . e t s : 1 8 : 5 0   -   w a r n i n g :   ' g e t S y s t e m F o n t L i s t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m p o n e n t s \ T a i l s c a l e T e r m i n a l S e t t i n g s . e t s : 3 7 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m p o n e n t s \ T a i l s c a l e T e r m i n a l S e t t i n g s . e t s : 6 3 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m p o n e n t s \ T a i l s c a l e T e r m i n a l V i e w . e t s : 7 5 : 7 0   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m p o n e n t s \ T a i l s c a l e T e r m i n a l V i e w . e t s : 1 7 9 : 4 2   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m p o n e n t s \ T a i l s c a l e T e r m i n a l V i e w . e t s : 1 9 6 : 5 9   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e 
 
 r m i s s i o n s :   o h o s . p e r m i s s i o n . R E A D _ P A S T E B O A R D   [ s i n c e   1 2 ] 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m p o n e n t s \ T a i l s c a l e T o o l s . e t s : 1 4 7 : 6 5   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m p o n e n t s \ T a i l s c a l e T o o l s . e t s : 2 6 9 : 4 2   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m p o n e n t s \ T a i l s c a l e T o o l s . e t s : 4 7 8 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m p o n e n t s \ T a i l s c a l e T o o l s . e t s : 5 2 2 : 4 2   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m p o n e n t s \ T a i l s c a l e T o o l s . e t s : 5 5 7 : 5   -   w a r n i n g :   ' A l e r t D i a l o g '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m p o n e n t s \ T a i l s c a l e T o o l s . e t s : 5 5 7 : 1 7   -   w a r n i n g :   ' s h o w '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m p o n e n t s \ T a i l s c a l e T o o l s . e t s : 7 6 2 : 1 1   -   w a r n i n g :   ' A l e r t D i a l o g '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ c o m p o n e n t s \ T a i l s c a l e T o o l s . e t s : 7 6 2 : 2 3   -   w a r n i n g :   ' s h o w '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ e n t r y a b i l i t y \ E n t r y A b i l i t y . e t s : 1 6 8 : 2 9   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o 
 
 n s :   o h o s . p e r m i s s i o n . K E E P _ B A C K G R O U N D _ R U N N I N G 
 
 e n t r y \ s r c \ m a i n \ e t s \ e n t r y a b i l i t y \ E n t r y A b i l i t y . e t s : 5 4 4 : 2 9   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o 
 
 n s :   o h o s . p e r m i s s i o n . K E E P _ B A C K G R O U N D _ R U N N I N G 
 
 e n t r y \ s r c \ m a i n \ e t s \ e n t r y a b i l i t y \ E n t r y A b i l i t y . e t s : 7 1 3 : 3 9   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o 
 
 n s :   o h o s . p e r m i s s i o n . K E E P _ B A C K G R O U N D _ R U N N I N G 
 
 e n t r y \ s r c \ m a i n \ e t s \ e n t r y a b i l i t y \ E n t r y A b i l i t y . e t s : 7 6 5 : 3 7   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o 
 
 n s :   o h o s . p e r m i s s i o n . K E E P _ B A C K G R O U N D _ R U N N I N G 
 
 e n t r y \ s r c \ m a i n \ e t s \ e n t r y a b i l i t y \ E n t r y A b i l i t y . e t s : 8 3 6 : 3 8   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o 
 
 n s :   o h o s . p e r m i s s i o n . K E E P _ B A C K G R O U N D _ R U N N I N G 
 
 e n t r y \ s r c \ m a i n \ e t s \ e n t r y a b i l i t y \ E n t r y A b i l i t y . e t s : 8 3 8 : 3 1   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o 
 
 n s :   o h o s . p e r m i s s i o n . K E E P _ B A C K G R O U N D _ R U N N I N G 
 
 e n t r y \ s r c \ m a i n \ e t s \ e n t r y a b i l i t y \ E n t r y A b i l i t y . e t s : 9 5 2 : 3 7   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o 
 
 n s :   o h o s . p e r m i s s i o n . K E E P _ B A C K G R O U N D _ R U N N I N G 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 6 2 0 : 4 6   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 2 6 2 5 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 4 0 0 : 5 2   -   w a r n i n g :   ' F a u l t L o g g e r '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 4 0 0 : 6 4   -   w a r n i n g :   ' q u e r y '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 4 0 0 : 7 0   -   w a r n i n g :   ' F a u l t L o g g e r '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 4 0 0 : 8 2   -   w a r n i n g :   ' F a u l t T y p e '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 4 0 0 : 9 2   -   w a r n i n g :   ' J S _ C R A S H '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 4 0 1 : 5 3   -   w a r n i n g :   ' F a u l t L o g g e r '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 4 0 1 : 6 5   -   w a r n i n g :   ' q u e r y '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 4 0 1 : 7 1   -   w a r n i n g :   ' F a u l t L o g g e r '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 4 0 1 : 8 3   -   w a r n i n g :   ' F a u l t T y p e '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 4 0 1 : 9 3   -   w a r n i n g :   ' C P P _ C R A S H '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 4 0 5 : 3 8   -   w a r n i n g :   ' t i m e s t a m p '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 4 0 5 : 6 2   -   w a r n i n g :   ' r e a s o n '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 4 0 6 : 1 6   -   w a r n i n g :   ' s u m m a r y '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 4 0 6 : 4 4   -   w a r n i n g :   ' s u m m a r y '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 4 0 7 : 3 2   -   w a r n i n g :   ' s u m m a r y '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 5 6 9 : 2 0   -   w a r n i n g :   ' s h o w D i a l o g '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 6 0 9 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 6 5 6 : 5 3   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 6 6 7 : 7   -   w a r n i n g :   ' A l e r t D i a l o g '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 6 6 7 : 1 9   -   w a r n i n g :   ' s h o w '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 3 7 8 4 : 4 2   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 4 2 6 0 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 4 2 6 9 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 4 4 0 7 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 4 4 8 4 : 4 2   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 4 5 2 9 : 2 0   -   w a r n i n g :   ' s h o w D i a l o g '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 4 6 1 1 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 4 6 5 9 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 4 7 5 8 : 4 5   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 4 8 6 0 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 4 8 8 5 : 3 3   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 5 8 8 7 : 6 1   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . p e r m 
 
 i s s i o n . G E T _ N E T W O R K _ I N F O 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 5 8 9 0 : 6 9   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . p e r m 
 
 i s s i o n . G E T _ N E T W O R K _ I N F O 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 5 9 0 7 : 6 1   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 5 9 0 7 : 6 1   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . p e r m 
 
 i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 5 9 2 0 : 1 8   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 5 9 2 0 : 1 8   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . p e r m 
 
 i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 5 9 6 1 : 2 0   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . p e r m 
 
 i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 5 9 9 4 : 1 4   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . p e r m 
 
 i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 8 5 0 0 : 3 3   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . p e r m 
 
 i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 9 5 6 8 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 9 6 0 3 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 9 9 2 3 : 4 3   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 9 9 2 4 : 5 3   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 9 9 7 5 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 0 0 0 6 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 0 2 6 8 : 4 2   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 0 2 6 9 : 4 9   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 0 9 0 3 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 0 9 4 9 : 2 1   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 0 9 5 1 : 2 3   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 0 9 6 5 : 3 2   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 0 9 7 7 : 3 2   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 0 9 9 6 : 1 0   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 1 0 0 8 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 1 3 3 3 : 3 5   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . p e r 
 
 m i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 1 5 3 2 : 4 6   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 1 5 7 1 : 4 5   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 1 7 2 9 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 1 8 9 0 : 1 0   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . p e r 
 
 m i s s i o n . G E T _ N E T W O R K _ I N F O 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 2 3 4 8 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 2 5 9 7 : 3 5   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . p e r 
 
 m i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 2 8 1 7 : 7 1   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . p e r 
 
 m i s s i o n . G E T _ N E T W O R K _ I N F O 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 2 8 3 2 : 5 2   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . p e r 
 
 m i s s i o n . G E T _ N E T W O R K _ I N F O 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 2 8 4 3 : 6 1   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . p e r 
 
 m i s s i o n . G E T _ N E T W O R K _ I N F O 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 3 0 2 2 : 3 5   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . p e r 
 
 m i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 3 0 8 5 : 3 5   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . p e r 
 
 m i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 3 1 6 4 : 2 1   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 3 1 7 1 : 2 1   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 3 1 7 9 : 3 0   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 3 1 9 6 : 1 0   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 3 5 3 0 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ p a g e s \ I n d e x . e t s : 1 3 7 9 6 : 4 4   -   w a r n i n g :   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
 e n t r y \ s r c \ m a i n \ e t s \ v p n e x t e n s i o n \ V p n E x t A b i l i t y . e t s : 7 5 5 : 1 1   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i 
 
 o n s :   o h o s . p e r m i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ v p n e x t e n s i o n \ V p n E x t A b i l i t y . e t s : 1 0 6 1 : 1 1   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s 
 
 i o n s :   o h o s . p e r m i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ v p n e x t e n s i o n \ V p n E x t A b i l i t y . e t s : 1 1 5 5 : 1 1   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s 
 
 i o n s :   o h o s . p e r m i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ v p n e x t e n s i o n \ V p n E x t A b i l i t y . e t s : 1 3 3 3 : 1 3   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s 
 
 i o n s :   o h o s . p e r m i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ v p n e x t e n s i o n \ V p n E x t A b i l i t y . e t s : 1 4 4 7 : 1 1   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s 
 
 i o n s :   o h o s . p e r m i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ v p n e x t e n s i o n \ V p n E x t A b i l i t y . e t s : 1 5 0 4 : 1 1   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s 
 
 i o n s :   o h o s . p e r m i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ v p n e x t e n s i o n \ V p n E x t A b i l i t y . e t s : 1 5 5 8 : 1 1   -   w a r n i n g :   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s 
 
 i o n s :   o h o s . p e r m i s s i o n . I N T E R N E T 
 
 e n t r y \ s r c \ m a i n \ e t s \ w a t c h d o g \ W a t c h d o g E x t e n s i o n . e t s : 3 4 1 : 2 5   -   w a r n i n g :   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   
 
 r e q u i r e d . 
 
 
```

</details>

<details>
<summary>singbox-1.1.8-fix39-build.log（53.1 KB）</summary>

```text
��= = =   h v i g o r w   a s s e m b l e H a p   = = = 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ P r e B u i l d . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ C r e a t e M o d u l e I n f o . . .   a f t e r   1   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ G e n e r a t e M e t a d a t a . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ C o n f i g u r e C m a k e . . .   a f t e r   1 2   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ M e r g e P r o f i l e . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ C r e a t e B u i l d P r o f i l e . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ P r e C h e c k S y s c a p . . .   a f t e r   1   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ G e n e r a t e P k g C o n t e x t I n f o . . .   a f t e r   1 0   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ G e n e r a t e P k g S d k I n f o . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ P r o c e s s I n t e g r a t e d H s p . . .   a f t e r   1   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ B u i l d N a t i v e W i t h C m a k e . . .   a f t e r   1 6   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ M a k e P a c k I n f o . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ S y s c a p T r a n s f o r m . . .   a f t e r   1 3   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ P r o c e s s P r o f i l e . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ P r o c e s s R o u t e r M a p . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ P r o c e s s S h a r e C o n f i g . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ P r o c e s s S t a r t u p C o n f i g . . .   a f t e r   2   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ P r o c e s s R e s o u r c e . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ G e n e r a t e L o a d e r J s o n . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ C o m p i l e R e s o u r c e . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ B u i l d J S . . .   a f t e r   2   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ B u i l d N a t i v e W i t h N i n j a . . .   a f t e r   7 9   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ P r o c e s s L i b s . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ D o N a t i v e S t r i p . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ C a c h e N a t i v e L i b s . . .      [ 3 9 m 
 
 p o w e r s h e l l   :   >   h v i g o r    [ 3 3 m W A R N :    [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m 
 
 o n / A s y n c C o n t r o l . e t s : 4 0 : 2 6 
 
 @b(WMOn  L�: 1   W[&{:   3 7 0 
 
 +   . . .   o r c e ;   t r y   {   p o w e r s h e l l   - N o P r o f i l e   - E x e c u t i o n P o l i c y   B y p a s s   - F i l e   " $ d e m   . . . 
 
 +                                   ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ 
 
         +   C a t e g o r y I n f o                     :   N o t S p e c i f i e d :   ( >   h v i g o r    [ 3 3 m W . . . n t r o l . e t s : 4 0 : 2 6 : S t r i n g )   [ ] ,   R e m o t e E x c e p t i o n 
 
         +   F u l l y Q u a l i f i e d E r r o r I d   :   N a t i v e C o m m a n d E r r o r 
 
   
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / A s y n c C o n t r o l . e t s : 7 4 : 2 6 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / V p n S t a t e . e t s : 5 2 : 1 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / V p n S t a t e . e t s : 6 0 : 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 2 3 1 : 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 2 3 6 : 1 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 2 4 1 : 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 2 5 6 : 1 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 2 6 2 : 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 9 0 9 : 3 3 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 9 1 5 : 3 4 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 9 2 1 : 2 5 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 1 1 2 8 : 1 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 1 1 3 0 : 3 3 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l C o n f i g . e t s : 1 1 4 9 : 3 4 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / W a t c h d o g W o r k . e t s : 1 6 5 : 2 4 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / e n t r y a b i l i t y / E n t r y A b i l i t y . e t s : 8 3 6 : 3 8 
 
   T h e   ' u p d a t e D a t a T r a n s f e r P r o g r e s s '   A P I   i s   s u p p o r t e d   s i n c e   S D K   v e r s i o n   2 6 . 0 . 1 .   H o w e v e r ,   t h e   c u r r e n t   c o m p a t i b l e   S D K   v e r s i o 
 
 n   i s   2 6 . 0 . 0 . 
 
   I t   i s   r e c o m m e n d e d   t o   u s e   a p i A v a i l a b l e   t o   s a f e g u a r d   A P I   c o m p a t i b i l i t y . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / s h a r e e x t e n s i o n / T a i l d r o p S h a r e A b i l i t y . e 
 
 t s : 6 2 : 5 0 
 
   T h e   s y s t e m   c a p a c i t y   o f   t h i s   a p i   ' s y s t e m S h a r e '   i s   n o t   s u p p o r t e d   o n   a l l   d e v i c e s 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / s h a r e e x t e n s i o n / T a i l d r o p S h a r e A b i l i t y . e 
 
 t s : 6 2 : 6 2 
 
   T h e   s y s t e m   c a p a c i t y   o f   t h i s   a p i   ' g e t S h a r e d D a t a '   i s   n o t   s u p p o r t e d   o n   a l l   d e v i c e s 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / s h a r e e x t e n s i o n / T a i l d r o p S h a r e A b i l i t y . e 
 
 t s : 6 3 : 5 6 
 
   T h e   s y s t e m   c a p a c i t y   o f   t h i s   a p i   ' g e t R e c o r d s '   i s   n o t   s u p p o r t e d   o n   a l l   d e v i c e s 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / s h a r e e x t e n s i o n / T a i l d r o p S h a r e A b i l i t y . e 
 
 t s : 7 3 : 2 0 
 
   T h e   s y s t e m   c a p a c i t y   o f   t h i s   a p i   ' u r i '   i s   n o t   s u p p o r t e d   o n   a l l   d e v i c e s 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / s h a r e e x t e n s i o n / T a i l d r o p S h a r e A b i l i t y . e 
 
 t s : 7 3 : 4 4 
 
   T h e   s y s t e m   c a p a c i t y   o f   t h i s   a p i   ' u r i '   i s   n o t   s u p p o r t e d   o n   a l l   d e v i c e s 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / s h a r e e x t e n s i o n / T a i l d r o p S h a r e A b i l i t y . e 
 
 t s : 7 4 : 2 5 
 
   T h e   s y s t e m   c a p a c i t y   o f   t h i s   a p i   ' c o n t e n t '   i s   n o t   s u p p o r t e d   o n   a l l   d e v i c e s 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / s h a r e e x t e n s i o n / T a i l d r o p S h a r e A b i l i t y . e 
 
 t s : 7 9 : 4 2 
 
   T h e   s y s t e m   c a p a c i t y   o f   t h i s   a p i   ' c o n t e n t '   i s   n o t   s u p p o r t e d   o n   a l l   d e v i c e s 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / s h a r e e x t e n s i o n / T a i l d r o p S h a r e A b i l i t y . e 
 
 t s : 1 4 4 : 1 3 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / w a t c h d o g / W a t c h d o g E x t e n s i o n . e t s : 3 4 1 : 2 5 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 5 7 : 6 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 6 1 : 1 2 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 6 1 : 3 7 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 6 1 : 5 4 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 6 1 : 6 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 6 3 : 3 4 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 7 2 : 1 2 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 7 2 : 3 7 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 7 2 : 5 4 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 7 2 : 6 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 7 7 : 1 1 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 7 8 : 2 5 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 8 0 : 1 2 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 8 0 : 2 7 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 8 1 : 1 5 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C o n f i g F i l e s . e t s : 8 3 : 6 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / T a i l s c a l e T e r m i n a l . e t s : 1 7 6 : 2 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / T a i l s c a l e T e r m i n a l . e t s : 1 8 4 : 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C l a s h A p i . e t s : 9 0 : 3 3 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / C l a s h A p i . e t s : 1 4 0 : 1 8 
 
   ' s h o w T o a s t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T e r m i n a l S e t t i n g s . 
 
 e t s : 1 8 : 5 0 
 
   ' g e t S y s t e m F o n t L i s t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T e r m i n a l S e t t i n g s . 
 
 e t s : 3 7 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T e r m i n a l S e t t i n g s . 
 
 e t s : 6 3 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / T a i l s c a l e F i l e s . e t s : 1 2 6 : 3 0 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T e r m i n a l V i e w . e t s : 
 
 7 5 : 7 0 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T e r m i n a l V i e w . e t s : 
 
 1 7 9 : 4 2 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T e r m i n a l V i e w . e t s : 
 
 1 9 6 : 5 9 
 
   T o   u s e   t h i s   A P I ,   y o u   n e e d   t o   a p p l y   f o r   t h e   p e r m i s s i o n s :   o h o s . p e r m i s s i o n . R E A D _ P A S T E B O A R D   [ s i n c e   1 2 ] 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T o o l s . e t s : 1 4 7 : 6 5 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T o o l s . e t s : 2 6 9 : 4 2 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T o o l s . e t s : 4 7 8 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T o o l s . e t s : 5 2 2 : 4 2 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T o o l s . e t s : 5 5 7 : 5 
 
   ' A l e r t D i a l o g '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T o o l s . e t s : 5 5 7 : 1 7 
 
   ' s h o w '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T o o l s . e t s : 7 6 2 : 1 1 
 
   ' A l e r t D i a l o g '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m p o n e n t s / T a i l s c a l e T o o l s . e t s : 7 6 2 : 2 3 
 
   ' s h o w '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / S u b s c r i p t i o n s . e t s : 1 3 1 : 1 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / S u b s c r i p t i o n s . e t s : 1 3 6 : 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / S u b s c r i p t i o n s . e t s : 1 4 7 : 1 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / S u b s c r i p t i o n s . e t s : 1 5 5 : 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / S u b s c r i p t i o n s . e t s : 9 4 0 : 3 1 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / S u b s c r i p t i o n s . e t s : 1 3 1 3 : 4 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / O v p n I m p o r t . e t s : 1 6 7 : 4 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / c o m m o n / K e r n e l U i M o d u l e s . e t s : 2 8 : 2 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 6 2 0 : 4 6 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 2 6 2 5 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 4 0 0 : 5 2 
 
   ' F a u l t L o g g e r '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 4 0 0 : 6 4 
 
   ' q u e r y '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 4 0 0 : 7 0 
 
   ' F a u l t L o g g e r '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 4 0 0 : 8 2 
 
   ' F a u l t T y p e '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 4 0 0 : 9 2 
 
   ' J S _ C R A S H '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 4 0 1 : 5 3 
 
   ' F a u l t L o g g e r '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 4 0 1 : 6 5 
 
   ' q u e r y '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 4 0 1 : 7 1 
 
   ' F a u l t L o g g e r '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 4 0 1 : 8 3 
 
   ' F a u l t T y p e '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 4 0 1 : 9 3 
 
   ' C P P _ C R A S H '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 4 0 5 : 3 8 
 
   ' t i m e s t a m p '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 4 0 5 : 6 2 
 
   ' r e a s o n '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 4 0 6 : 1 6 
 
   ' s u m m a r y '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 4 0 6 : 4 4 
 
   ' s u m m a r y '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 4 0 7 : 3 2 
 
   ' s u m m a r y '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 5 6 9 : 2 0 
 
   ' s h o w D i a l o g '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 6 0 9 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 6 5 6 : 5 3 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 6 6 7 : 7 
 
   ' A l e r t D i a l o g '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 6 6 7 : 1 9 
 
   ' s h o w '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 3 7 8 4 : 4 2 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 2 6 0 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 2 6 9 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 4 0 7 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 4 8 4 : 4 2 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 5 2 9 : 2 0 
 
   ' s h o w D i a l o g '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 6 1 1 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 6 5 9 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 7 5 8 : 4 5 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 8 6 0 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 4 8 8 5 : 3 3 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 5 9 0 7 : 6 1 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 5 9 2 0 : 1 8 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 9 5 6 8 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 9 6 0 3 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 9 9 2 3 : 4 3 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 9 9 2 4 : 5 3 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 9 9 7 5 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 0 0 0 6 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 0 2 6 8 : 4 2 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 0 2 6 9 : 4 9 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ C o m p i l e A r k T S . . .   a f t e r   5   s   6 5 6   m s    [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 0 9 0 3 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 0 9 4 9 : 2 1 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 0 9 5 1 : 2 3 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 0 9 6 5 : 3 2 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 0 9 7 7 : 3 2 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 0 9 9 6 : 1 0 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 1 0 0 8 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 1 5 3 2 : 4 6 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 1 5 7 1 : 4 5 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 1 7 2 9 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 2 3 4 8 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 3 1 6 4 : 2 1 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 3 1 7 1 : 2 1 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 3 1 7 9 : 3 0 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
 >   h v i g o r    [ 3 2 m U P - T O - D A T E   : e n t r y : d e f a u l t @ G e n e r a t e P k g M o d u l e J s o n . . .      [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ P r o c e s s C o m p i l e d R e s o u r c e s . . .   a f t e r   1   m s    [ 3 9 m 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 3 1 9 6 : 1 0 
 
   F u n c t i o n   m a y   t h r o w   e x c e p t i o n s .   S p e c i a l   h a n d l i n g   i s   r e q u i r e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 3 5 3 0 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 3 m W A R N :    [ 3 3 m  [ 3 3 m A r k T S : W A R N   F i l e :   E : / 1 / g i t h u b / h a r m o n y / D e m o / e n t r y / s r c / m a i n / e t s / p a g e s / I n d e x . e t s : 1 3 7 9 6 : 4 4 
 
   ' g e t C o n t e x t '   h a s   b e e n   d e p r e c a t e d . 
 
  [ 3 9 m  [ 3 9 m 
 
  [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ P a c k a g e H a p . . .   a f t e r   6 8 3   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ P a c k i n g C h e c k . . .   a f t e r   1 3   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ S i g n H a p . . .   a f t e r   2   s   6 5 7   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : d e f a u l t @ C o l l e c t D e b u g S y m b o l . . .   a f t e r   4   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m F i n i s h e d   : e n t r y : a s s e m b l e H a p . . .   a f t e r   1   m s    [ 3 9 m 
 
 >   h v i g o r    [ 3 2 m B U I L D   S U C C E S S F U L   i n   1 4   s   7 6 5   m s    [ 3 9 m 
 
 
 
 3 3   t a s k s   i n   t o t a l :   1 7   e x e c u t e d ,   1 6   u p - t o - d a t e 
 
 e n t r y - d e f a u l t - s i g n e d . h a p     1 3 5 , 3 0 2   K B 
 
 e n t r y - d e f a u l t - u n s i g n e d . h a p     1 3 4 , 2 2 1   K B 
 
 = = =   v e r i f y - r e l e a s e . p s 1   = = = 
 
 
 
 = = =   E : \ 1 \ g i t h u b \ h a r m o n y \ D e m o \ e n t r y \ b u i l d \ d e f a u l t \ o u t p u t s \ d e f a u l t \ e n t r y - d e f a u l t - s i g n e d . h a p   = = = 
 
     1 3 2 . 1   M B     S H A 2 5 6   2 5 0 4 9 A 8 7 B 7 2 1 2 6 D 9 3 2 0 1 A E E 3 7 0 1 9 4 2 C B 0 C 3 0 8 E A 5 C 3 9 7 C 1 E E 2 3 B D 4 8 A 2 A A 8 9 2 B 8 6 
 
     [ O K ]       �_ �ag�vP�hQ�m o d u l e . j s o n   /   m o d u l e s . a b c   /   l i b e n t r y . s o   /   c o n f i g . j s o n 	�
 
     [ O K ]       �S�Q8hS:   1 . 1 5 . 0 - b e t a . 6 - r e F 1 n d . 1   +   1 . 1 5 . 0 - b e t a . 6   +   �[�e( 1 . 1 5 . 0 - b e t a . 6 ) ,   $N*N  . s o   qQ  1 2 2 . 9   M B 
 
     [ O K ]       �e  e x e c p r o b e   /   l i b e x e c b i n   /   l i b g o p r o b e   /   * . b a k   /   s o u r c e M a p s . m a p 
 
     [ O K ]       �Q�Hr,g  1 . 1 . 2 2   /   1 0 0 0 0 3 2 
 
     [ O K ]       r e l e a s e   �g�^�d e b u g = f a l s e 	�
 
     [ O K ]       c o n f i g . j s o n   �]�QS����p:N`SMO�W
T  /   hQ��  U U I D 	�
 
     [ O K ]       v p n - c o n f i g . j s o n   �]�QS����p:N`SMO�W
T  /   hQ��  U U I D 	�
 
     [ O K ]       *g}T-NOea2N�3   *NĉR	�
 
     [ O K ]       �N�V�sAQ��f�e�vQYO:_6R  H T T P S 
 
     [ O K ]       �]~{
T
 
 
 
 = = =   E : \ 1 \ g i t h u b \ h a r m o n y \ D e m o \ e n t r y \ b u i l d \ d e f a u l t \ o u t p u t s \ d e f a u l t \ e n t r y - d e f a u l t - u n s i g n e d . h a p   = = = 
 
     1 3 1 . 1   M B     S H A 2 5 6   B C 2 D 5 1 1 C 9 5 2 D 2 9 A A E C C 9 B D 0 A F D 2 F F C 7 6 3 6 B 5 0 8 F 1 2 E C 5 F 7 1 0 D 5 3 1 0 5 5 E 1 0 E 3 6 6 6 B 
 
     [ O K ]       �_ �ag�vP�hQ�m o d u l e . j s o n   /   m o d u l e s . a b c   /   l i b e n t r y . s o   /   c o n f i g . j s o n 	�
 
     [ O K ]       �S�Q8hS:   1 . 1 5 . 0 - b e t a . 6 - r e F 1 n d . 1   +   1 . 1 5 . 0 - b e t a . 6   +   �[�e( 1 . 1 5 . 0 - b e t a . 6 ) ,   $N*N  . s o   qQ  1 2 2 . 9   M B 
 
     [ O K ]       �e  e x e c p r o b e   /   l i b e x e c b i n   /   l i b g o p r o b e   /   * . b a k   /   s o u r c e M a p s . m a p 
 
     [ O K ]       �Q�Hr,g  1 . 1 . 2 2   /   1 0 0 0 0 3 2 
 
     [ O K ]       r e l e a s e   �g�^�d e b u g = f a l s e 	�
 
     [ O K ]       c o n f i g . j s o n   �]�QS����p:N`SMO�W
T  /   hQ��  U U I D 	�
 
     [ O K ]       v p n - c o n f i g . j s o n   �]�QS����p:N`SMO�W
T  /   hQ��  U U I D 	�
 
     [ O K ]       *g}T-NOea2N�3   *NĉR	�
 
     [ O K ]       �N�V�sAQ��f�e�vQYO:_6R  H T T P S 
 
     [ O K ]       *g~{
T�AQ��	�
 
 
 
 �~�g:   P A S S �0   y�f�JT	�
 
 
```

</details>

<details>
<summary>singbox-1.1.8-fix39-final-regression.txt（3.8 KB）</summary>

```text
﻿HarmonyOS-sing-box 1.1.8 fix39 最终回归汇总（含真机复测版）
时间: 2026-12-31 Asia/Shanghai
TOTAL: 48  PASS: 48  FAIL: 0

PASS	audit-async.cjs	total: 93
PASS	audit-clashapi.cjs	OK   parseProxies(udp 与测速历史) => {"udp":false,"delay":408,"history":[{"time":"2026-12-28T03:59:00.000Z","delay":500},{"time":"2026-12-28T03:59:25.954Z","delay":408}]}
PASS	audit-config-leak.cjs	泄漏数量: 0 / 28
PASS	audit-config-nodes.cjs	PASS: loadNodeServers tolerates null/scalar/nested-array entries in outbounds/providers
PASS	audit-fuzz-round16.cjs	PASS: adversarial parser fuzz — 108 assertions
PASS	audit-kernelconfig.cjs	OK    prepareKernelConfig(clash_api 为数组、cache_file 为 null) => {"controller":"127.0.0.1:9090","secretLength":64,"cachePath":true}
PASS	audit-ovpn-import.cjs	OK   ovpn(缺 remote 明确报错) => {"threw":"没有找到 remote 服务器（不是有效的 .ovpn）"}
PASS	audit-round10.cjs	ALL OK
PASS	audit-round11.cjs	ALL OK
PASS	audit-round12.cjs	ALL OK
PASS	audit-round13.cjs	ALL OK
PASS	audit-round16-ui.cjs	PASS: round16 UI regression — 14 assertions
PASS	audit-round17.cjs	ROUND17 passed=45 failed=0
PASS	audit-round18.cjs	ROUND18 passed=23 failed=0
PASS	audit-round20.cjs	PASS: round20 structural regression — 12 assertions
PASS	audit-round21.cjs	passed=23 failed=0
PASS	audit-round22.cjs	passed=29 failed=0
PASS	audit-round23.cjs	passed=51 failed=0
PASS	audit-round24.cjs	ROUND24 passed=53 failed=0
PASS	audit-round25.cjs	ROUND25 passed=11 failed=0
PASS	audit-round26.cjs	round26 audit: 10 passed, 0 failed
PASS	audit-round27.cjs	round27 audit: 8 passed, 0 failed
PASS	audit-round28.cjs	round28 audit: 10 passed, 0 failed
PASS	audit-round29.cjs	round29 audit: 10 passed, 0 failed
PASS	audit-round30.cjs	round30 audit: 7 passed, 0 failed
PASS	audit-round31.cjs	round31 audit: 10 passed, 0 failed
PASS	audit-round32.cjs	round32 audit: 6 passed, 0 failed
PASS	audit-round33.cjs	round33: 9 passed, 0 failed
PASS	audit-round33b.cjs	round33b audit: 6 passed, 0 failed
PASS	audit-round34.cjs	round34 audit: 5 passed, 0 failed
PASS	audit-round34b.cjs	round34b audit: 4 passed, 0 failed
PASS	audit-round35.cjs	ROUND35 passed=17 failed=0
PASS	audit-round36.cjs	round36 audit: 11 passed, 0 failed
PASS	audit-round37.cjs	round37 audit: 8 passed, 0 failed
PASS	audit-round38.cjs	round38 audit: 13 passed, 0 failed
PASS	audit-round39.cjs	round39 audit: 16 passed, 0 failed
PASS	audit-scan.cjs	total: 20
PASS	audit-subscription-edge.cjs	OK   index(自动更新间隔统一走 normalizeInterval) => true
PASS	audit-subscription-nodes.cjs	OK   static(节点缺 tag 不崩溃并回退默认名) => ["节点1","节点2"]
PASS	audit-subscription-round8.cjs	OK   loadSubscriptions interval 应统一规范化为 N h => "24h"
PASS	audit-subscription-round9.cjs	OK   KernelConfig 原子写：rename 失败旧文件保留且不残留 tmp => {"threw":true,"content":"{\"level\":\"info\"}","leftovers":[]}
PASS	audit-subscriptions.cjs	OK   dynamic(模板已有 PROXY 分组：兜底主选择器避开重名) => {"createdTag":"PROXY 2","createdProviders":["subA"],"duplicates":[],"ruleOutbound":"PROXY 2","templateProxy":["DIRECT"]}
PASS	audit-subscription-templates.cjs	failed=0
PASS	test-harmony-audit.cjs	ℹ duration_ms 3431.7158
PASS	test-ohos-tls.cjs	PASS: compatible ELF accepted, initial-exec TLS rejected without rewriting the ELF
PASS	test-tailscale-boundaries.cjs	ℹ duration_ms 443.9007
PASS	test-tailscale-frontend.cjs	PASS: proxy-only preserves endpoints/DNS/routes and original profile; full-config URL preservation, endpoint-only configs, node-only detection, malformed configs, raw storage, terminal colors/palette/fonts/cursor, mode isolation, unsupported config errors, persistence and recovery
PASS	test-tailscale-review.cjs	ℹ duration_ms 901.6163
```

</details>

<details>
<summary>singbox-1.1.8-fix39-round39.txt（5.4 KB）</summary>

```text
��O K       F 3 9 - 1   Hr,g�cGS  1 . 1 . 2 2 / 1 0 0 0 0 3 2   	NYTek  = >   { " a p p " : t r u e , " p r o f i l e " : t r u e , " s i g n e d " : t r u e } 
 
 O K       F 3 9 - 2   �a�QtS�>f_�Q8h{k�N/ c�~�c��1Y%��S:_6R�a��z�S
NP�N���{�NuHe  = >   { " s k i p p e d " : t r u e , " f o r c e d " : t r u e , " w i n d o w C a p p e d " : t r u e , " b u d g e t C a p p e d " : t r u e , " b u d g e t C a l l s A t L e a s t " : t r u e } 
 
 O K       F 3 9 - 3   �c��aS{k����eʑ>e  i n - f l i g h t   v^��1Y%���e�c��/T�RT�e�V�
Nal�g�r`  = >   { " a f t e r F i r s t " : { " r e q u e s t s " : 1 , " i n F l i g h t " : t r u e , " s e q " : 1 } , " w h i l e F r e s h " : 1 , " s t u c k " : { " r e q u e s t s " : 1 , " i n F l i g h t " : f a l s e , " s e q " : 2 , " f a i l s " : [ " p r o b e   s t u c k " ] } , " a f t e r S e c o n d " : { " r e q u e s t s " : 2 , " i n F l i g h t " : t r u e , " s e q " : 3 } , " s t a l e I g n o r e d " : t r u e , " s u c c e s s " : { " i n F l i g h t " : f a l s e , " p r o b e F a i l " : 0 } } 
 
 O K       F 3 9 - 4   ibU\X[;m��_�/ �a_sQ.��(u�]�R�V  = >   { " s t a r t G u a r d e d " : t r u e , " s t o p G u a r d e d " : t r u e , " e x p l i c i t D e a t h F o r c e d " : t r u e , " p r o b e F o r c e T h r e s h o l d " : t r u e , " c o o l d o w n B y p a s s " : t r u e , " s t u c k R e l e a s e " : t r u e , " p r o b e S e q R e s e t O n R u n " : t r u e , " p r o b e S e q R e s e t O n F a i l " : t r u e } 
 
 O K       F 3 9 - 5   eQ�S/T�R�[hQ�s t a r t A u t o   _8^
N;��e  E n t r y A b i l i t y . o n C r e a t e   = >   t r u e 
 
 O K       F 3 9 - 6   U I   w�b�_�s�b_8^�t i c k / R�YS/ e n s u r e L a y o u t   GW	g\Q�^  = >   { " t i m e r G u a r d e d " : t r u e , " i n i t G u a r d e d " : t r u e , " r e s u m e A f t e r C a t c h " : t r u e , " e n s u r e G u a r d e d " : t r u e } 
 
 O K       F 3 9 - 7   *gYt  P r o m i s e �ꁨR�f�ee�  c a t c h ����(uϑteSO  t r y / c a t c h   = >   { " a u t o C a t c h " : t r u e , " u s a g e G u a r d e d " : t r u e } 
 
 O K       F 3 9 - 8   ,g:g�Nt  U I   ۏz��@gTꁨRb`
Y�h�����SNu�b�b`
YeQ�S  = >   { " d e a d P i d " : { " w a s " : t r u e , " i s " : f a l s e } , " s a m e P i d " : { " w a s " : t r u e , " i s " : t r u e } , " o f f " : { " w a s " : f a l s e , " i s " : f a l s e } , " m i s s i n g " : { " w a s " : f a l s e , " i s " : f a l s e } , " i m p o r t e d " : t r u e , " r e s t o r e G u a r d s " : t r u e , " a p p e a r C a l l s R e s t o r e " : t r u e } 
 
 O K       F 3 9 - 9   ��e�N�RH��eh�_�S�[&�͑�^�/T�R1Y%�O�w͑Ջ  = >   { " r e b u i l t " : { " c a l l s " : [ " g e t A l l " , " s t a r t " ] , " o n " : t r u e , " i d " : 9 } , " a d o p t e d " : { " c a l l s " : [ " g e t A l l " ] , " o n " : t r u e , " i d " : 7 } , " f a i l e d " : { " c a l l s " : [ " g e t A l l " , " s t a r t " ] , " o n " : f a l s e , " r e t r i e d " : t r u e } } 
 
 O K       F 3 9 - 1 0   w��r�[�e��  F A I L E D / S T A R T I N G   HQ  s t o p   �Q  s t a r t �s t o p   1Y%��N�~�~  s t a r t   = >   { " s t a r t O n l y " : [ " s t a r t " ] , " s t o p T h e n S t a r t " : [ " s t o p " , " s t a r t " ] , " s t o p R e j e c t " : [ " s t o p " , " s t a r t " ] , " o f f R e t u r n " : f a l s e , " o f f C a l l s " : [ ] } 
 
 O K       F 3 9 - 1 1   w r i t e V p n D e s i r e d   ԏ�V=��v�~�g��Q1Y%��e  s t o p   �S  u n l i n k   \Q�^  = >   { " o k O n " : t r u e , " f i l e O n " : t r u e , " o k O f f " : t r u e , " e x i s t s O f f " : f a l s e , " u n l i n k e d " : t r u e , " o k O n F a i l " : f a l s e } 
 
 O K       F 3 9 - 1 2   �eO݋(W��~��/ �Nt/ (uϑ/ M�n�V�	c  c o n n G e n   \O�^  = >   { " s t a t s " : t r u e , " p r o x i e s " : t r u e , " p r o v i d e r s " : t r u e , " c o n f i g " : t r u e } 
 
 O K       F 3 9 - 1 3   �|�~w��r�N�R:1Y�hKm�hTg/ ��_��(WMb�{(WMO  = >   { " b o t h " : t r u e , " n o n e " : f a l s e , " o n l y C y c l e " : f a l s e , " e n t r y C a l l s " : t r u e } 
 
 O K       F 3 9 - 1 4   ��e�N�R�RUS!k�d\O	g���e�cw�  P r o m i s e   
N5X{kT�~�d\O  = >   { " t i m e d O u t " : t r u e , " s e c o n d R a n " : t r u e , " n o r m a l R a n " : t r u e } 
 
 O K       F 3 9 - 1 5   ͑ޏ���{_cOW/ *geg�e��3b  f a i l - c l o s e d �ck8^  5   !kT�=\  = >   { " c o r r u p t " : f a l s e , " c o r r u p t K e p t " : t r u e , " f u t u r e R e j e c t e d " : f a l s e , " r e s u l t s " : [ t r u e , t r u e , t r u e , t r u e , t r u e , f a l s e ] } 
 
 O K       F 3 9 - 1 6   U I   X[;m�V P N   !j_
N:N�h�g/ \Pbk�R}��Q8h�^�T�S,g:g�Nt$R;m�H��e  u i - b g   
N�Q�~  = >   { " r e c o n c i l e G u a r d " : t r u e , " s t a r t V p n G u a r d " : t r u e , " s t o p K e r n e l C a c h e d " : t r u e , " t r i m C a c h e d " : t r u e , " s t o p T u n n e l G u a r d " : t r u e , " r e s u m e N o L a y o u t " : t r u e , " e n s u r e C a t c h R e a d y " : t r u e , " p a g e S h o w C l e a r " : t r u e , " u i B g R e s t o r e " : t r u e , " l o c a l G a t e " : t r u e , " l o c a l H e a l " : t r u e , " l o c a l G u a r d s " : t r u e , " a b o u t G u a r d " : t r u e , " d i s a p p e a r S e s s i o n " : t r u e , " c t x G u a r d e d " : t r u e , " u s a g e D i s p o s e d " : t r u e , " p o l l W i n d o w " : t r u e } 
 
 r o u n d 3 9   a u d i t :   1 6   p a s s e d ,   0   f a i l e d 
 
 
```

</details>

<details>
<summary>singbox-1.1.8-fix39-verify.log（2.5 KB）</summary>

```text
��
 
 = = =   E : \ 1 \ d i s t \ H a r m o n y O S - s i n g - b o x - 1 . 1 . 8 - u n s i g n e d . h a p   = = = 
 
     1 3 1 . 1   M B     S H A 2 5 6   B C 2 D 5 1 1 C 9 5 2 D 2 9 A A E C C 9 B D 0 A F D 2 F F C 7 6 3 6 B 5 0 8 F 1 2 E C 5 F 7 1 0 D 5 3 1 0 5 5 E 1 0 E 3 6 6 6 B 
 
     [ O K ]       . s h a 2 5 6   Xd��N�e�N
T N�
 
     [ O K ]       �_ �ag�vP�hQ�m o d u l e . j s o n   /   m o d u l e s . a b c   /   l i b e n t r y . s o   /   c o n f i g . j s o n 	�
 
     [ O K ]       �S�Q8hS:   1 . 1 5 . 0 - b e t a . 6 - r e F 1 n d . 1   +   1 . 1 5 . 0 - b e t a . 6   +   �[�e( 1 . 1 5 . 0 - b e t a . 6 ) ,   $N*N  . s o   qQ  1 2 2 . 9   M B 
 
     [ O K ]       �e  e x e c p r o b e   /   l i b e x e c b i n   /   l i b g o p r o b e   /   * . b a k   /   s o u r c e M a p s . m a p 
 
     [ O K ]       �Q�Hr,g  1 . 1 . 2 2   /   1 0 0 0 0 3 2 
 
     [ O K ]       r e l e a s e   �g�^�d e b u g = f a l s e 	�
 
     [ O K ]       c o n f i g . j s o n   �]�QS����p:N`SMO�W
T  /   hQ��  U U I D 	�
 
     [ O K ]       v p n - c o n f i g . j s o n   �]�QS����p:N`SMO�W
T  /   hQ��  U U I D 	�
 
     [ O K ]       *g}T-NOea2N�3   *NĉR	�
 
     [ O K ]       �N�V�sAQ��f�e�vQYO:_6R  H T T P S 
 
     [ O K ]       *g~{
T�AQ��	�
 
 
 
 = = =   E : \ 1 \ d i s t \ H a r m o n y O S - s i n g - b o x - 1 . 1 . 8 - d e b u g - s i g n e d . h a p   = = = 
 
     1 3 2 . 1   M B     S H A 2 5 6   2 5 0 4 9 A 8 7 B 7 2 1 2 6 D 9 3 2 0 1 A E E 3 7 0 1 9 4 2 C B 0 C 3 0 8 E A 5 C 3 9 7 C 1 E E 2 3 B D 4 8 A 2 A A 8 9 2 B 8 6 
 
     [ O K ]       . s h a 2 5 6   Xd��N�e�N
T N�
 
     [ O K ]       �_ �ag�vP�hQ�m o d u l e . j s o n   /   m o d u l e s . a b c   /   l i b e n t r y . s o   /   c o n f i g . j s o n 	�
 
     [ O K ]       �S�Q8hS:   1 . 1 5 . 0 - b e t a . 6 - r e F 1 n d . 1   +   1 . 1 5 . 0 - b e t a . 6   +   �[�e( 1 . 1 5 . 0 - b e t a . 6 ) ,   $N*N  . s o   qQ  1 2 2 . 9   M B 
 
     [ O K ]       �e  e x e c p r o b e   /   l i b e x e c b i n   /   l i b g o p r o b e   /   * . b a k   /   s o u r c e M a p s . m a p 
 
     [ O K ]       �Q�Hr,g  1 . 1 . 2 2   /   1 0 0 0 0 3 2 
 
     [ O K ]       r e l e a s e   �g�^�d e b u g = f a l s e 	�
 
     [ O K ]       c o n f i g . j s o n   �]�QS����p:N`SMO�W
T  /   hQ��  U U I D 	�
 
     [ O K ]       v p n - c o n f i g . j s o n   �]�QS����p:N`SMO�W
T  /   hQ��  U U I D 	�
 
     [ O K ]       *g}T-NOea2N�3   *NĉR	�
 
     [ O K ]       �N�V�sAQ��f�e�vQYO:_6R  H T T P S 
 
     [ O K ]       �]~{
T
 
 
 
 �~�g:   P A S S �0   y�f�JT	�
 
 
```

</details>

<a id="appendix-d"></a>

## 附录 D：证据附件索引

所有附件均位于 `E:\1\文档\证据附件\`，下列相对链接指向原件。

| 文件 | 大小 | 处理方式 |
| --- | ---: | --- |
| [singbox-1.1.6-fix37-device-evidence-20261231.txt](证据附件/singbox-1.1.6-fix37-device-evidence-20261231.txt) | 5.2 KB | 附录 B 已合并全文 |
| [singbox-1.1.6-fix37-final-vpn-stopped-20261231.png](证据附件/singbox-1.1.6-fix37-final-vpn-stopped-20261231.png) | 160.9 KB | 索引链接（二进制） |
| [singbox-1.1.6-fix37-keepalive-actions-20261231.png](证据附件/singbox-1.1.6-fix37-keepalive-actions-20261231.png) | 371.9 KB | 索引链接（二进制） |
| [singbox-1.1.6-fix37-keepalive-page-20261231.png](证据附件/singbox-1.1.6-fix37-keepalive-page-20261231.png) | 365.9 KB | 索引链接（二进制） |
| [singbox-1.1.6-fix37-local-running-20261231.png](证据附件/singbox-1.1.6-fix37-local-running-20261231.png) | 215.4 KB | 索引链接（二进制） |
| [singbox-1.1.6-fix37-settings-entry-20261231.png](证据附件/singbox-1.1.6-fix37-settings-entry-20261231.png) | 262.4 KB | 索引链接（二进制） |
| [singbox-1.1.6-fix37-system-app-details-20261231.png](证据附件/singbox-1.1.6-fix37-system-app-details-20261231.png) | 197.1 KB | 索引链接（二进制） |
| [singbox-1.1.6-home-20261231.png](证据附件/singbox-1.1.6-home-20261231.png) | 151.1 KB | 索引链接（二进制） |
| [singbox-1.1.6-local-running-20261231.png](证据附件/singbox-1.1.6-local-running-20261231.png) | 217.2 KB | 索引链接（二进制） |
| [singbox-1.1.6-settings-summary-20261231.png](证据附件/singbox-1.1.6-settings-summary-20261231.png) | 249.1 KB | 索引链接（二进制） |
| [singbox-1.1.6-vpn-mode-stopped-20261231.png](证据附件/singbox-1.1.6-vpn-mode-stopped-20261231.png) | 158.6 KB | 索引链接（二进制） |
| [singbox-1.1.7-fix38-build-signed.log](证据附件/singbox-1.1.7-fix38-build-signed.log) | 52.5 KB | 附录 C 已合并全文（折叠） |
| [singbox-1.1.7-fix38-device-evidence-20261231.txt](证据附件/singbox-1.1.7-fix38-device-evidence-20261231.txt) | 1.4 KB | 附录 B 已合并全文 |
| [singbox-1.1.7-fix38-final-regression.txt](证据附件/singbox-1.1.7-fix38-final-regression.txt) | 45 B | 附录 C 已合并全文（折叠） |
| [singbox-1.1.7-fix38-home.png](证据附件/singbox-1.1.7-fix38-home.png) | 150.2 KB | 索引链接（二进制） |
| [singbox-1.1.7-fix38-layout.json](证据附件/singbox-1.1.7-fix38-layout.json) | 71.5 KB | 附录 C 已合并全文（折叠） |
| [singbox-1.1.7-fix38-verify-final.log](证据附件/singbox-1.1.7-fix38-verify-final.log) | 2.5 KB | 附录 C 已合并全文（折叠） |
| [singbox-1.1.8-fix39-arkts-check.log](证据附件/singbox-1.1.8-fix39-arkts-check.log) | 36.1 KB | 附录 C 已合并全文（折叠） |
| [singbox-1.1.8-fix39-back-vpn.png](证据附件/singbox-1.1.8-fix39-back-vpn.png) | 164.4 KB | 索引链接（二进制） |
| [singbox-1.1.8-fix39-build.log](证据附件/singbox-1.1.8-fix39-build.log) | 53.1 KB | 附录 C 已合并全文（折叠） |
| [singbox-1.1.8-fix39-device-evidence.txt](证据附件/singbox-1.1.8-fix39-device-evidence.txt) | 4.6 KB | 附录 B 已合并全文 |
| [singbox-1.1.8-fix39-final-regression.txt](证据附件/singbox-1.1.8-fix39-final-regression.txt) | 3.8 KB | 附录 C 已合并全文（折叠） |
| [singbox-1.1.8-fix39-local-restored.png](证据附件/singbox-1.1.8-fix39-local-restored.png) | 220.1 KB | 索引链接（二进制） |
| [singbox-1.1.8-fix39-round39.txt](证据附件/singbox-1.1.8-fix39-round39.txt) | 5.4 KB | 附录 C 已合并全文（折叠） |
| [singbox-1.1.8-fix39-service-mode.png](证据附件/singbox-1.1.8-fix39-service-mode.png) | 168.7 KB | 索引链接（二进制） |
| [singbox-1.1.8-fix39-settings.png](证据附件/singbox-1.1.8-fix39-settings.png) | 268.5 KB | 索引链接（二进制） |
| [singbox-1.1.8-fix39-verify.log](证据附件/singbox-1.1.8-fix39-verify.log) | 2.5 KB | 附录 C 已合并全文（折叠） |
| [singbox-1.1.8-fix39-vpn-running.png](证据附件/singbox-1.1.8-fix39-vpn-running.png) | 216.5 KB | 索引链接（二进制） |
| [singbox-1.1.8-fix39-vpn-stopped.png](证据附件/singbox-1.1.8-fix39-vpn-stopped.png) | 149.9 KB | 索引链接（二进制） |
| [singbox-home-final-20261231.png](证据附件/singbox-home-final-20261231.png) | 1.10 MB | 索引链接（二进制） |
| [singbox-local-running-20261231.png](证据附件/singbox-local-running-20261231.png) | 1.10 MB | 索引链接（二进制） |
| [singbox-settings-hairline-fixed-20261231.png](证据附件/singbox-settings-hairline-fixed-20261231.png) | 1.10 MB | 索引链接（二进制） |

## 附：原始报告文件清单（均保留在原位置）

| 文件 | 大小 |
| --- | ---: |
| [HarmonyOS-sing-box-1.1.5-深度审计与修复报告-20261231.md](HarmonyOS-sing-box-1.1.5-深度审计与修复报告-20261231.md) | 27.1 KB |
| [HarmonyOS-sing-box-1.1.6-深度审计与修复报告-20261231.md](HarmonyOS-sing-box-1.1.6-深度审计与修复报告-20261231.md) | 32.7 KB |
| [HarmonyOS-sing-box-1.1.6-存活优先加固报告-20261231.md](HarmonyOS-sing-box-1.1.6-存活优先加固报告-20261231.md) | 19.9 KB |
| [HarmonyOS-sing-box-1.1.7-深度审计与修复报告-20261231.md](HarmonyOS-sing-box-1.1.7-深度审计与修复报告-20261231.md) | 31.0 KB |
| [HarmonyOS-sing-box-1.1.8-存活优先深度审计与修复报告-20261231.md](HarmonyOS-sing-box-1.1.8-存活优先深度审计与修复报告-20261231.md) | 32.5 KB |

> 本合并文档生成于 2026-12-31；原始文件内容未做修改。
