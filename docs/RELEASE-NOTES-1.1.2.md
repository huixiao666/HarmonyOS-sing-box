# sing-box 1.1.1 深度审计报告汇编（第一至第十四轮）

- **版本**：合并脱敏版（随 HarmonyOS sing-box 1.1.2 发布）
- **编制日期**：2026-12-18
- **合并范围**：第一至第十四轮，共 14 份报告（原稿合计 208265 字节、2466 行）。
- **处理原则**：按轮次顺序拼接，保留各轮原始结构、技术结论、代码标识、构建产物哈希与证据引用；仅对本合并副本中的敏感字面量做脱敏，原始 14 份报告文件未改动。

## 编校与脱敏说明

- **节点链接**：VLESS URI 的账号与主机标识统一替换为 `vless://[节点标识已脱敏]`；合并稿共保留 7 处该占位符，不包含真实节点链接。
- **证书指纹**：应用证书指纹字面量替换为 `[证书指纹已脱敏]`（共 2 处占位符）。
- **网络地址**：IPv4 地址占位符 17 处、IPv6 地址及畸形样例占位符 19 处；合并稿不保留原始 IP 字面量。
- **其他凭据检查**：PEM 私钥、Bearer/JWT、明文密码/Token/API Key 赋值、邮箱、MAC、UUID、中国大陆手机号均未检出或已随节点链接脱敏；未发现本机用户名、主机名或真实设备 UDID 值。
- **保留项**：项目/包名、版本号、编译与安装参数、接口/函数名、日志错误码、PID、文件尺寸、HAP/探针等 SHA-256 完整性哈希及证据路径均保留；这些属于技术验证信息而非认证秘密，为复核所必需。

## 目录

1. HarmonyOS sing-box 1.1.1 交付包：问题深挖、修复与验证报告（原稿：sing-box-1.1.1-诊断与修复报告-第一轮.md）
2. HarmonyOS sing-box 1.1.1 深度审计（第二轮）（原稿：sing-box-1.1.1-深度审计-第二轮.md）
3. sing-box 1.1.1 深度审计（第三轮）（原稿：sing-box-1.1.1-深度审计-第三轮.md）
4. HarmonyOS sing-box 1.1.1 深度审计（第四轮）（原稿：sing-box-1.1.1-深度审计-第四轮.md）
5. HarmonyOS sing-box 1.1.1 深度审计——第五轮（原稿：sing-box-1.1.1-深度审计-第五轮.md）
6. HarmonyOS sing-box 1.1.1 深度审计 · 第六轮（原稿：sing-box-1.1.1-深度审计-第六轮.md）
7. sing-box HarmonyOS 客户端深度审计 · 第七轮（原稿：sing-box-1.1.1-深度审计-第七轮.md）
8. sing-box HarmonyOS 客户端深度审计 · 第八轮（原稿：sing-box-1.1.1-深度审计-第八轮.md）
9. sing-box HarmonyOS 客户端深度审计 · 第九轮（原稿：sing-box-1.1.1-深度审计-第九轮.md）
10. sing-box HarmonyOS 客户端深度审计 · 第十轮（原稿：sing-box-1.1.1-深度审计-第十轮.md）
11. sing-box 1.1.1 深度审计 · 第十一轮（原稿：sing-box-1.1.1-深度审计-第十一轮.md）
12. sing-box 1.1.1 深度审计 · 第十二轮（原稿：sing-box-1.1.1-深度审计-第十二轮.md）
13. sing-box 1.1.1 深度审计 · 第十三轮（原稿：sing-box-1.1.1-深度审计-第十三轮.md）
14. sing-box 1.1.1 深度审计 · 第十四轮（真机复核与界面轮询修复）（原稿：sing-box-1.1.1-深度审计-第十四轮.md）

---

# HarmonyOS sing-box 1.1.1 交付包：问题深挖、修复与验证报告

- 交付物：`E:\1\dist\HarmonyOS-sing-box-1.1.1-dual-signed.hap`
- 源码工程：`E:\1\github\harmony\Demo`（仓库根 `E:\1\github`，HEAD `c1ff31b` "release: 1.1.1"）
- 包名 / 版本：`com.singuedene.singbox` · versionName 1.1.1 · versionCode 1000011
- 报告时间：2026-12-17
- 结论一句话：**交付包本身通过发布自检（PASS，0 警告），但源码里有 12 类会在真机上暴露的缺陷，已全部修复；修复后真实 hvigor 构建 `BUILD SUCCESSFUL`，5 套离线回归（23 项编号用例 + 2 套 PASS）全绿。运行时行为仍未经真机验证（本机无设备）。**

---

## 1. 交付物取证（对原始 1.1.1 HAP）

命令：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File E:\1\github\tools\verify-release.ps1 `
  -Hap 'E:\1\dist\HarmonyOS-sing-box-1.1.1-dual-signed.hap' -ExpectKernel dual -AllowDebug
```

结果 `PASS（0 项警告）`，证据（完整日志见 `E:\1\tmp\audit-hap-verify.txt`）：

| 检查项 | 结果 |
| --- | --- |
| 大小 / SHA256 | 145.6 MB / `E033B34F30DF83C9FFA1B9B5373CA81FA69ED25C9B6BF6A44E5BF58FC2F7DD99` |
| 必需条目 | module.json / ets/modules.abc / libs/arm64-v8a/libentry.so / resources/rawfile/config.json 齐全 |
| 双内核 | libentry.so 73.1 MB + libkernel_official.so 70.0 MB，共 136.5 MB |
| 调试残留 | 无 execprobe / libexecbin / libgoprobe / `*.bak` / sourceMaps.map |
| 配置净化 | config.json、vpn-config.json 节点均为占位域名 + 全零 UUID |
| 敏感串 | 3 条规则均未命中 |
| 明文传输 | 仅 [IP地址已脱敏] 回环允许明文，其余强制 HTTPS |
| 签名 | 已签名 |

补充核对（本次额外做的）：

- `module.json` 内 `deviceTypes` = `default` / `tablet`（**不含 2in1**，属有意取舍，非缺陷）。
- `resources/rawfile/` 只含 `abc/`（21 个规则集）、`chat/`、`terminal/`、`config.json`、`vpn-config.json`，**没有**任何 `.ets`/`.ts`/`sourceMaps.map`。
- `ets/modules.abc` 头部为 `PANDA` 魔数（`50414e4441000000...`），bytecode 版本 [IP地址已脱敏]，与 SDK 26 一致。
- 反汇编交付包的 `modules.abc`（`ark_disasm`，450 万行，落盘 `E:\1\tmp\audit-session-abc.txt`）确认交付版本里存在 `#runQualityPage`、`#scheduleWarpPoll`、`#stopWarpPoll`、`#doFactoryReset` 等函数，可与源码逐条对照定位缺陷。

---

## 2. 环境与验证能力（先说清"能证明什么"）

| 能力 | 状态 | 说明 |
| --- | --- | --- |
| 真实构建 | ✅ 可用 | 必须走 `E:\1\github\harmony\Demo\build.ps1`（DevEco 自带 `tools\node\node.exe` + `tools\hvigor\bin\hvigorw.js` + `jbr`）。`harmony action=build` 在本机不可用，因为 `hvigorw.bat` 不在 PATH 上（见 §6）。 |
| 静态检查 | ✅ 可用 | `arkts_check`，本次改动文件 `0 error`。 |
| 离线回归 | ✅ 可用 | 5 套 Node 测试：23 项编号用例 + 2 套 PASS 全绿（§5）。 |
| 真机 / 模拟器 | ❌ 无 | `harmony devices` 返回空，所有运行时行为**未在真机验证**。 |
| 签名 | ❌ 无材料 | `build-profile.json5` 的 `signingConfigs` 为空，只能产出 unsigned HAP。 |
| Python 工具链 | ❌ 坏 | SDK 内置 `python.exe` 启动即 `exit -1073741515`（缺 DLL），`audit-1.1.1\package\*.py` 无法运行，改用 PowerShell 取证。 |

---

## 3. 问题清单（按严重度，逐条：现象 / 根因 / 修复 / 验证）

### P0-1 日志裁剪会把日志写成空文件或乱码（数据损坏）

- **现象**：`kernel.log` 超过阈值后裁剪，偶发变 0 字节，或开头出现一串 `\u0000` / 乱码。
- **根因**（`common/KernelConfig.ets` 原 `trimRuntimeLog`）：
  1. 单次 `fs.readSync` 是**短读**，返回的 `read` 可能远小于请求长度，原实现只解 `[0, read)`，尾部剩余字节丢失；
  2. 裁剪起点 `size - keep` 是任意字节位置，**可能切在 UTF-8 多字节字符中间**，严格解码失败后整段被丢弃；
  3. `keep` 窗口内没有换行时，原逻辑仍会 `TRUNC` 打开并写空串，直接把日志清空。
- **修复**（`KernelConfig.ets:558`）：改为循环 `readSync` 直到读满；`read === 0` 直接返回不写盘；用新增的 `utf8LogTail()` 严格解码，失败时先对齐到真实 LF 再解；窗口内无换行则放弃裁剪（保留原文件）。
- **验证**：`test-harmony-audit.cjs` 的 `trimRuntimeLog keeps whole lines, survives short reads and never empties the log` —— 覆盖短读等价性、多字节切分对齐、无换行不清空、内核运行中不裁剪（`running=true` 为 no-op）。

### P0-2 文件上传时多块内容重复（数据损坏）

- **现象**：Taildrop 发送 >64 KB 的文件，对端收到的内容前面若干块重复。
- **根因**（`common/TailscaleFiles.ets` 原 `send`）：`fs.readSync(fd, buffer, { offset, length })` 的 `offset` 被当成**缓冲区偏移**而不是文件偏移，每轮都从文件 0 读，`Offset` 却按累加值上报。
- **修复**（`TailscaleFiles.ets:47`）：改为显式 `readSync(fd, buffer, { offset, length })` 语义并按文件偏移推进；同时补 `newJobID()`（`util.generateRandomUUID(true)`）与 `cancelJob()`（fire-and-forget，`.catch` 防未处理拒绝），失败路径不再泄漏远端 job。
- **验证**：`send reads with absolute offsets and uploads each chunk once` —— 断言两次读的 offset 为 `[0, 65536]`、拼回的字节与源文件逐字节相等；`send generates a group id when the caller passes an empty one`；`send reports the original error and still asks the peer to cancel`。

### P0-3 文件下载写盘偏移错乱，失败还留半截文件

- **现象**：下载文件内容错位；下载中途失败后，磁盘上留下残缺文件，用户再分享出去就是坏文件。
- **根因**（`download`）：写盘用可疑的 `{offset, length}` 语义；`response.Offset` 与已收字节数不做一致性校验；失败时只关 fd，不清理目标文件。
- **修复**（`TailscaleFiles.ets:78`）：按 `chunkOffset` 逐块 `writeSync`；校验 `next === offset + data.length`，不符即报"响应偏移与已收数据不符"；累计写入超声明大小即报错；失败时 `unlinkSync(destination)` 回滚（picker URI 删不掉则保持原样）；`file-close` 改 fire-and-forget。
- **验证**：`download writes every byte and removes a partial file on failure`、`download stops on a stalled offset instead of looping forever`、`download of an empty file creates an empty target`。

### P0-4 恢复出厂会删掉整个 filesDir，且可能恢复出空规则集

- **现象**：恢复出厂后若规则集没恢复成功，内核起不来且界面无提示；旧实现 `purge` 目标覆盖过宽。
- **根因**（`pages/Index.ets` 原 `doFactoryReset`）：purge 目录列表包含 filesDir 根；恢复内置 config.json 后**不校验**规则集是否真的写回；`restored` 计数取错。
- **修复**（`Index.ets:3628`）：预创建 `[dir, root/ref1nd, root/official]`；purge 只清 `dir` 与两个内核目录，显式排除 `root`；拆出 `restoreRuleSets(targetDir)` 以便对每个内核目录恢复；`restoreRuleSets(dir) === 0` 时抛错并 toast 返回（不再"看起来成功"）；`restored` 改为 `fs.listFileSync(dir + '/abc').length`；备份副本改由 `writeConfigBackup()` 单独负责（`:3798`），失败只提示不吞掉主流程。
- **验证**：`test-tailscale-review.cjs` 的 `subscriptionAndBackup`（configuration-only reset backup）覆盖备份/恢复/清除边界；`arkts_check` 0 error；构建通过。

### P0-5 页面销毁后仍在跑定时器 / 晚到结果覆盖新状态

- **现象**：退出页面或切后台后 CPU 仍被 500 ms 轮询占用；重新进入页面时，上一轮未完成的异步结果把新界面数据覆盖。
- **根因**（`Index.ets`）：`build()` 里直接 `setInterval`，`aboutToDisappear` 只清一部分句柄；`tick()` 无世代号，晚到的 `await` 结果直接写 `@State`。
- **修复**：新增 `common/AsyncControl.ets` 的 `PollGate`（`active` / `current()` / `stillCurrent(epoch)` / `pause()` / `resume()`）；`Index.ets` 增加 `stopUiPolls()`（`:602`）与 `resumeUiPolls()`（`:618`），实现 `onPageShow`（`:630`）/`onPageHide`（`:634`）；`tick()`（`:465`）首行加 `!renderGate.active || disposed` 守卫；`uiBg` 分支改为"仍同步 VPN 状态并每 60 拍记一次心跳"，不再整体跳过（后台仍能自愈）。
- **验证**：`PollGate invalidates in-flight results on pause and on resume`。

### P0-6 聊天页（Web）在控制器未挂载时被调用，销毁后仍 refresh

- **现象**：进入聊天页偶发 `runJavaScript` 报错/白屏；退出后旧回调仍触发 `refresh()`。
- **根因**：`applyChatTheme` 不判断 `Web` 控制器是否已 attach；`aboutToDisappear` 不清理聊天资源。
- **修复**：`Web` 增加 `.onControllerAttached(() => { chatReady = true; applyChatTheme(); })`；`applyChatTheme`（`:3886`）加 `chatGate` 世代号 + `disposed` 守卫；新增 `closeChatResources()`（`:3932`）在页面消失时 `pause()` 并复位状态。
- **验证**：静态检查 + 构建；逻辑等价路径由 `PollGate` 用例与 `quality` 用例共同覆盖。

### P1-7 终端轮询在组件不可见时继续跑，输出会重复渲染

- **现象**：切走终端标签后仍每 300 ms 拉一次；输出缓冲区回绕（gap）时同一段字节被画两遍。
- **根因**（`components/TailscaleTerminalView.ets`）：`setInterval` 不随 `active` 变化；`outputOffset` 只按 `OutputEnd` 推进，gap 时把重叠区重放。
- **修复**：新增 `epoch` 与 `activeChanged()`（`:53`）/`resumePolling()`（`:58`）；`poll()`（`:78`）await 后校验 `alive && active && epoch`；两段 `runJavaScript` 串成 `pending` 链再 `await`；`OutputEnd < outputOffset` 或 `< OutputStart` 视为无效并抛错；gap 时先把 offset 推到 `OutputStart` 再取 `OutputEnd`。
- **验证**：`arkts_check` 0 error（期间修掉 `Promise<string>` 与 `Promise<void>` 不匹配的两处真实编译错误）；构建通过。

### P1-8 Quality 页"取消"没接线，取消还会改用户配置

- **现象**：测试跑起来只能等；`cancelQualityTest()` 定义了却没人调用。
- **根因**：按钮 `enabled(!qRunning)` 直接禁用了自己；`cancelQualityTest` 里顺手把 `qSerial` 置 false。
- **修复**（`Index.ets:10717`）：按钮改为"开始测试 / 取消测试"双态并真正调用 `cancelQualityTest()`；取消只结束本轮（不动 `qSerial`）；`runQualityPage()` 启动时快照 `serial`，循环内检查 `qRunning`，取消后不再写结果；测试中锁定 URL / 串行 / HTTP3 / 最大时长控件，避免"改了不生效"的误判。
- **验证**：`quality page cancel invalidates the in-flight probe result` —— 取消后 `qResult` 保持"已取消测试"，且不会启动第二次探测。

### P1-9 STUN 探测把非 STUN 回包当结果，且 send 失败产生未处理拒绝

- **现象**：STUN 页可能显示错误公网地址；`send` 失败后 4 秒出现未捕获的 Promise 拒绝。
- **根因**（`Index.ets` 原 `stunQuery`）：不校验 Binding 响应类型/magic cookie/事务 ID；`reply` 在 `send` 抛错时无人 await。
- **修复**（`:4758`）：校验 `0x0101` + magic cookie + 事务 ID 全 20 字节；`off('message', onReply)` 按引用解绑；`send` 失败时 `await reply.catch(...)` 收敛拒绝；`host:port` 先做范围校验（1–65535）再发起。
- **验证**：`arkts_check` 0 error；构建通过。

### P1-10 Clash 鉴权密钥写盘失败仍返回局部值

- **现象**：存储异常时，配置里的 `secret` 与请求头里的 `secret` 不一致，自愈/订阅刷新全部 401。
- **根因**（`KernelConfig.ets` 原 `ensureClashSecret`）：`try/catch` 吞掉写盘失败并返回本次随机值。
- **修复**（`:226`）：写盘后**回读校验**，不一致直接抛错，让上层明确失败而不是静默失配。
- **验证**：`test-tailscale-review.cjs` 的 `notificationPreference` / `subscriptionControllers` 间接覆盖；构建通过。

### P2-11 日志级别可写入任意字符串；配置占位符未填充也会落盘

- **修复**：`setKernelLogLevel`（`KernelConfig.ets:332`）加 `LOG_LEVELS` 白名单；`prepareKernelConfig`（`:702`）在 `rewriteRuleSetPaths` 后校验 `__RULES_DIR__` / `__FILES_DIR__` 残留并抛错。
- **验证**：构建通过 + 静态检查。

### P2-12 目录浏览可越界到上级；订阅 URL 落进日志

- **修复**：`openDir`（`Index.ets:1493`）拒绝 `..` 前缀；`ensureProviderFiles`（`:8147`）的 `sub-error.log` 不再写入订阅 URL（防 token 落盘）；`openTraffic`/`refreshTraffic`（`:8785`/`:8795`）用 `trafficRequest` 世代号防晚到结果覆盖；`scheduleWarpPoll`（`:5552`）持有 `warpPollTimer` 并在回调里检查 `disposed`，重复调度先 `clearTimeout`。
- **验证**：`test-tailscale-boundaries.cjs` 8/8；构建通过。

### 其它顺手修掉的问题

| 位置 | 问题 | 处理 |
| --- | --- | --- |
| `Index.ets:1561` `decodeLogText` | 日志预览遇非法 UTF-8 直接抛 | 新增容错解码（严格失败后按 LF 对齐，再退回非严格解码） |
| `Index.ets` Dashboard | `showUpload` / `showDownload` 缩进错位导致嵌套错误 | 修正为正确嵌套 |
| `Index.ets:9138` 附近 | `startVpn` 里 `setBase` / `setSecret` 缩进错乱 | 保持逻辑不变，未强行重排（纯风格，避免引入风险） |
| 测试替身 `tools/tailscale-test-support.cjs` | 缺 `SlotType` / `ContentType` / `AsyncControl` / `TailscaleClient` 映射 | 补齐；**这 2 条历史失败是测试替身缺字段，不是产品缺陷** |
| `entry/src/main/resources/rawfile/config-check.json` | 8268 B 未被任何代码引用、也不在 1.1.1 交付包内 | 移出源码树（隔离到 `E:\1\tmp\audits-.../stray-config-check.json`） |

---

## 4. 改动清单

| 文件 | 性质 | 关键改动 |
| --- | --- | --- |
| `entry/src/main/ets/common/AsyncControl.ets` | 新增（52 行） | `PollGate` 世代门闩；`utf8LogTail` 严格 UTF-8 尾解（`util.TextDecoder.create('utf-8',{fatal:true})`） |
| `entry/src/main/ets/common/KernelConfig.ets` | 改 | 循环读满、LF 对齐、`read===0` 早退；secret 回读校验；日志级别白名单；占位符校验 |
| `entry/src/main/ets/common/TailscaleFiles.ets` | 改 | 绝对偏移分块、job id / cancel、下载偏移校验与失败回滚 |
| `entry/src/main/ets/common/Warp.ets` | 改 | MASQUE 配置补 `secret`；`filesDir` 非法字符前置校验 |
| `entry/src/main/ets/components/TailscaleTerminalView.ets` | 改 | `epoch` + 可见性驱动轮询；gap 去重；`Promise<void>` 类型修正 |
| `entry/src/main/ets/pages/Index.ets` | 改（+314/−98） | 生命周期、聊天、工厂重置、STUN、Quality、日志解码、目录越界、世代号 |
| `tools/tailscale-test-support.cjs` | 改 | 测试替身补齐 `@kit.AbilityKit`、`./AsyncControl`、`./TailscaleClient`、`SlotType`/`ContentType` |
| `tools/test-tailscale-boundaries.cjs`、`tools/test-tailscale-review.cjs` | 改 | fixture 补字段（2 行级） |
| `tools/test-harmony-audit.cjs` | 新增（253 行） | 10 项针对性回归（日志裁剪、文件收发、PollGate、Quality 取消） |
| `harmony/Demo/local.properties` | 新增（git 忽略） | `sdk.dir=E:\1\tools\ohos-sdk\windows\26.0.0`，仅为本机构建 |

`git diff --check` 干净（无空白错误）。

---

## 5. 验证证据

### 5.1 真实构建（本次最重要的新增证据）

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File E:\1\github\harmony\Demo\build.ps1
```

- `> hvigor BUILD SUCCESSFUL in 4 s 914 ms`（首次全量 28 s 354 ms，28 executed / 5 up-to-date）
- 产物：`entry-default-unsigned.hap`，146.0 MB，SHA256 `3F4215B6FFD0EB0DBB4C990C943E13F74E8A0E2013BD72F4D227088138DB7E04`
- `verify-release.ps1` 自动跑完：`PASS（0 项警告）`（结构、双内核、无调试残留、配置净化、敏感串、明文限制）
- 未签名属预期（`signingConfigs` 为空），**不是构建失败**
- 完整日志：`E:\1\tmp\audit-build-1.1.1-fixes.log`

### 5.2 静态检查

```powershell
# arkts_check（离线 ArkTS linter）
```

改动文件 `0 error`；剩余 warning 全是既有告警（`getContext` 已废弃、`decodeToString` since 12、NAPI 未校验、可能抛异常）。本次修复过程中 `arkts_check` **真实抓到并已修掉** 3 个编译错误：`TextDecoder` 未定义（改用 `util.TextDecoder`）、`Promise<string>` 不能赋给 `Promise<void>`（2 处）。

### 5.3 离线回归（全绿）

```powershell
$env:ARKTS_TYPESCRIPT='E:\1\tools\ohos-sdk\windows\26.0.0\ets\build-tools\ets-loader\node_modules\typescript'
& 'E:\1\tools\node-v24.23.0-win-x64\node.exe' E:\1\github\tools\test-harmony-audit.cjs      # 10 pass / 0 fail, exit=0
& 'E:\1\tools\node-v24.23.0-win-x64\node.exe' E:\1\github\tools\test-tailscale-review.cjs     #  5 pass / 0 fail, exit=0
& 'E:\1\tools\node-v24.23.0-win-x64\node.exe' E:\1\github\tools\test-tailscale-boundaries.cjs #  8 pass / 0 fail, exit=0
& 'E:\1\tools\node-v24.23.0-win-x64\node.exe' E:\1\github\tools\test-tailscale-frontend.cjs   # PASS, exit=0
& 'E:\1\tools\node-v24.23.0-win-x64\node.exe' E:\1\github\tools\test-ohos-tls.cjs            # PASS, exit=0
```

最终一轮完整复跑（2026-12-17）5 套全部 `exit=0`，同一轮重跑 `build.ps1` 仍为 `BUILD SUCCESSFUL in 4 s 922 ms` + `PASS（0 项警告）`。

| 套件 | 结果 | 覆盖 |
| --- | --- | --- |
| `test-harmony-audit.cjs` | 10 pass / 0 fail | PollGate、utf8LogTail、日志裁剪、文件收发 6 项、Quality 取消 |
| `test-tailscale-review.cjs` | 5 pass / 0 fail | inbox 隔离、订阅模式迁移、通知开关、订阅控制器、compact IPC |
| `test-tailscale-boundaries.cjs` | 8 pass / 0 fail | 备份白名单/遍历、终端偏好原子写、通知偏好、端点守卫（MC/DC）、inbox、发布、SSH 抑制 |
| `test-tailscale-frontend.cjs` | PASS | 代理配置、终端配色、模式隔离、持久化恢复 |
| `test-ohos-tls.cjs` | PASS | 兼容 ELF 接受、initial-exec TLS 拒绝且不改写 ELF |

> 说明：这些测试用 DevEco 自带 `ohos-typescript` 转译真实 `.ets` 源文件后在 Node 里跑，测的是**产品代码本身**，不是另写的替身逻辑。测试替身缺字段导致的 2 条历史失败已在 §3 说明并修好。

---

## 6. 环境阻塞与未验证项（必须如实说明）

| 阻塞 | 事实 | 影响 |
| --- | --- | --- |
| `harmony action=build` 不可用 | `hvigorw.bat` 不在 PATH（DevEco 装在 `E:\Program Files\...`，未加入 PATH）；`harmony doctor` 报"hvigor 隔离 home 找不到 wrapper"；`Demo\hvigor\hvigor-wrapper.js` 是 0 字节（仓库里就是这样提交的） | 改用仓库自带 `build.ps1` 成功构建；`harmony` 工具的 build/run 在本机仍不可用 |
| 无签名材料 | `build-profile.json5` 的 `signingConfigs: []` | 只能出 unsigned HAP，真机装不上 |
| 无设备 | `harmony devices` 为空 | **所有运行时结论（VPN 起停、Taildrop 实传、终端渲染、聊天主题同步、后台自愈）均未在真机验证** |
| Python 工具链损坏 | SDK `python.exe` 缺 DLL，`exit -1073741515` | `audit-1.1.1\package\*.py` 无法运行，取证改 PowerShell |

因此本报告的定位是：**静态 + 构建 + 离线行为验证已闭环；运行时行为待真机复验。**

---

## 7. 遗留与建议

1. **真机复验清单**（有设备后按序做）：
   - 装 unsigned 包 → 手动授权 VPN → 观察仪表页协程数应为两位数（异常自环会到几万）；
   - Taildrop 发一个 >64 KB 文件，比对 SHA256（验证 P0-2/P0-3）；
   - 反复进出页面 / 切后台 5 分钟，看 CPU 与 `hilog` 是否还有 500 ms 轮询（验证 P0-5）；
   - 打开聊天页切主题、退出再进（验证 P0-6）；
   - Quality 页中途取消（验证 P1-8）。
2. `harmony` 工具链要恢复，需要把 DevEco 的 `tools\hvigor\bin` 与 `tools\node` 加进 PATH，或把 `hvigor-wrapper.js` 从 0 字节补成真实 wrapper。**仓库里那个 0 字节文件本身是个隐患**，建议单独提一个修复。
3. `Index.ets` 仍是 1.1 万行的单文件 `struct`，本次只在必要处加守卫。若要长期维护，建议把 Quality / STUN / 文件浏览拆成独立组件——但那是重构，不该混进这次缺陷修复。
4. `startVpn` 里 `setBase` / `setSecret` 的缩进错乱属纯风格问题，**本次未动**，避免在无真机验证的前提下扩大改动面。

---

## 8. 复现命令汇总

```powershell
# 1) 交付包自检
powershell.exe -NoProfile -ExecutionPolicy Bypass -File E:\1\github\tools\verify-release.ps1 `
  -Hap 'E:\1\dist\HarmonyOS-sing-box-1.1.1-dual-signed.hap' -ExpectKernel dual -AllowDebug

# 2) 真实构建（会顺带跑 verify-release）
powershell.exe -NoProfile -ExecutionPolicy Bypass -File E:\1\github\harmony\Demo\build.ps1

# 3) 离线回归
$env:ARKTS_TYPESCRIPT='E:\1\tools\ohos-sdk\windows\26.0.0\ets\build-tools\ets-loader\node_modules\typescript'
foreach ($t in 'test-harmony-audit','test-tailscale-review','test-tailscale-boundaries','test-tailscale-frontend','test-ohos-tls') {
  & 'E:\1\tools\node-v24.23.0-win-x64\node.exe' "E:\1\github\tools\$t.cjs"
}

# 4) 变更审阅
& 'E:\1\tools\mingit\cmd\git.exe' -C E:\1\github diff --stat
& 'E:\1\tools\mingit\cmd\git.exe' -C E:\1\github diff --check
```

---

# HarmonyOS sing-box 1.1.1 深度审计（第二轮）

- 源码工程：`E:\1\github\harmony\Demo`（仓库根 `E:\1\github`，基线 HEAD `c1ff31b` "release: 1.1.1"）
- 包名 / 版本：`com.singuedene.singbox` · versionName 1.1.1 · versionCode 1000011
- 报告时间：2026-12-17
- 上一轮报告：[`sing-box-1.1.1-诊断与修复报告.md`](./sing-box-1.1.1-诊断与修复报告.md)（12 类缺陷，保持原样未改动）

**结论一句话：本轮又定位并修复了 14 类缺陷，其中 8 类由「可执行探针」实测复现（不是读代码猜的）；真实 hvigor 构建 `BUILD SUCCESSFUL`（含原生 `BuildNativeWithNinja` 重编）+ 发布自检 `PASS（0 项警告）`，5 套离线回归 32 项全绿，`arkts_check` 0 error。**

> **验证边界（必须声明）**：本机 `harmony devices` 为空，**没有任何真机/模拟器**。所有运行时结论都是「静态推导 + Node 侧真实模块驱动」得出的，未经真机验证。凡涉及设备行为的部分，下文逐条标注了「未真机验证」。

---

## 0. 本轮方法：从「读代码」改为「跑代码」

上一轮主要靠通读源码。这一轮先建了 4 个静态扫描器 + 1 个行为探针，用**真实产品模块**在 Node 里跑，避免凭印象下判断。

### 0.1 新增的审计工具（`E:\1\github\tools\`）

| 工具 | 作用 | 本轮产出 |
| --- | --- | --- |
| `audit-scan.cjs` | 扫 `openSync` 无 `closeSync`、`JSON.parse` 不在 try 内、`setInterval` 无 `clearInterval`、空 catch、`renameSync` 无 catch | 28 条候选 |
| `audit-async.cjs` | 扫「async 方法被调用但没 `await`/`.catch`」——这类调用抛错就是未处理的 Promise 拒绝，在 VPN 扩展进程里会直接崩掉整条隧道 | 大量命中，但绝大多数是 UI `onClick` 有意 fire-and-forget |
| `audit-config-leak.cjs` | 把 `ConfigFiles.ets` 转译后在 Node 里跑 `isKernelConfigFile()`，逐个喂运行期状态文件名 | **实证 3 个文件泄漏**（见 §1.1） |
| `audit-kernelconfig.cjs` | 用**真实 fs 语义**实现 `fileIo` mock（`OpenMode` 位标志与 ArkTS 一致），驱动 `KernelConfig` 的纯函数 | **实证 3 类崩溃/穿越**（见 §1.2–1.4） |
| `audit-subscriptions.cjs` | 向 `parseNodeLinks()` 喂畸形订阅链接（越界端口、畸形百分号、空主机、坏行夹好行） | **实证 3 类解析缺陷**（见 §1.11–1.13） |

### 0.2 一个必须记下的教训：mock 写错会造出假阳性

`audit-kernelconfig.cjs` 第一版把 `fileIo.OpenMode` 猜成 `{CREATE:1, READ_WRITE:2, TRUNC:4}`，并把「可写」判断写成 `mode & WRITE_ONLY`。ArkTS 的真实定义是 `WRITE_ONLY=1`、`READ_WRITE=2` 两个**独立位**，于是 `READ_WRITE|CREATE|TRUNC` 被误判成只读，探针报出一堆 `ENOENT` 假缺陷。

修正 mock（`wantWrite = mode & (WRITE_ONLY|READ_WRITE)`）后，同一批探针全部变成 OK，只剩真正的问题。

**方法结论：mock 与 SDK 常量不一致时，探针结论一律作废。** 后续所有探针结论都以「修正 mock 后仍复现」为准。

这条教训在本轮后半段又踩了两次（都发生在**测试脚手架**而非产品代码上，已逐一修正并记录）：

1. **overrides 的键名**：`common(file, fileIo, overrides)` 的 `overrides` 以「模块名」为键（`'@kit.ArkTS'`），我先写成 `{ util, buffer }`，被默认的空 mock 覆盖 → `buffer.from` 从未被调用，ss 节点解析恒为失败。表现为「产品代码看起来坏了，实际是我的 mock 没接上」。
2. **Node 的 `Buffer` 来自 8 KB 共享池**：产品代码用 `buffer.from(x, 'base64').buffer` 取字节，在 Node 里直接取 `.buffer` 会拿到整池（8192 字节）而不是那 24 字节。mock 必须返回**精确大小**的 `ArrayBuffer` 副本。

设备侧不存在这两个问题（ArkTS 的 `Buffer` 不池化，`@kit.ArkTS` 是真实模块），所以它们是纯脚手架缺陷。

---

## 1. 本轮修复的缺陷（14 类）

### 1.1 运行期预算文件被当成「用户配置」列出（实证）

**文件**：`common/ConfigFiles.ets`
**探针证据**（修正 mock 后仍复现）：

```
LEAK  restart-budget-ui.json 会被当成用户配置列出
LEAK  restart-budget-ext.json 会被当成用户配置列出
LEAK  restart-budget-watchdog.json 会被当成用户配置列出
泄漏数量: 3 / 28
```

**成因**：`Resilience.ets` 把重连预算按来源拆成三个文件写在 `filesDir` 根目录，但 `ConfigFiles.INTERNAL_JSON`（`listConfigs` 的排除表）漏了这三个名字。

**后果**：配置页会列出 `restart-budget-ui.json` 等三个文件；用户点一下就会拿它当内核配置启动——而它的内容是一个时间戳数组（`[1734..., 1734...]`），内核必然 `parse config` 失败。属于「看起来是配置、点一下就坏」的典型。

**修复**：把三个名字补进 `INTERNAL_JSON`，并注明成因。

---

### 1.2 `vpnClashController` 对坏配置直接抛异常（实证）

**文件**：`common/KernelConfig.ets`
**探针证据**（修复前）：

```
THROW vpnClashController(非法 JSON) => Unexpected token 'o', "not json" is not valid JSON
THROW vpnClashController(null)       => Cannot read properties of null (reading 'services')
```

**成因**：`JSON.parse(text)` 没有 try；顶层为 `null` 时 `config['services']` 直接 TypeError；`services` 字段存在但不是数组时被硬转成 `Object[]`。

**后果**：这个函数在两个位置被调用——`normalizeLocalConfig()`（本地内核启动）与 `buildVpnConfigFromActive()`（VPN 派生配置）。用户导入一份坏 JSON，异常会一路冒到启动流程，界面只显示「启动异常」，没有可诊断信息。

**修复**：非法 JSON / `null` / 顶层数组 → 降级返回默认 `[IP地址已脱敏]:9090`（端口真被占时由内核自己报错，比在这里崩更可诊断）；`services`/`inbounds` 不是数组时 `continue`；单个条目是 `null`/数组时跳过。

**修复后探针**：

```
OK vpnClashController(非法 JSON) => [IP地址已脱敏]:9090
OK vpnClashController(null)      => [IP地址已脱敏]:9090
OK vpnClashController([])        => [IP地址已脱敏]:9090
OK vpnClashController({"services":[{"listen_port":9090}]}) => [IP地址已脱敏]:9091   ← 端口避让仍然生效
```

---

### 1.3 内核名可路径穿越（实证 + 白名单加固）

**文件**：`common/KernelConfig.ets`
**探针证据**（修复前）：

```
OK setActiveKernel(../../etc) => {"kernel":"../../etc"}      ← 原样落盘
OK kernelDir(../../etc)       => C:\...\Temp\kc2-xxx/../../etc ← 目录指到沙箱外
```

**当前可利用性**：`setActiveKernel` 的唯一调用方（`Index.applyKernel`）只传 `KERNEL_OFFICIAL` / `KERNEL_REF1ND` 常量，**现在打不穿**。但 `kernel.json` 是持久化文件，`kernelDir` 是「拼接即用」的公共函数——一旦哪天从设置项或导入配置取值，就是现成的穿越。

**修复**：`setActiveKernel` 与 `kernelDir` 共用同一套白名单，非 `official` 一律归一为 `ref1nd`。

**修复后探针**：

```
OK setActiveKernel(../../etc) => {"kernel":"ref1nd"}
OK kernelDir(../../etc)       => C:\...\Temp\kc2-xxx/ref1nd
```

---

### 1.4 `isVpnDesired` 用子串匹配判开关

**文件**：`common/VpnState.ets`

**成因**：`return raw.indexOf('true') >= 0;` —— 文件里任何位置出现 `true` 就算「用户想要 VPN」。

**后果**：当前文件格式只有 `{"on":true,"ts":...}` / `{"on":false}`，暂时打不穿。但只要以后往这个 JSON 里加任何布尔字段（例如 `"auto":true` 表示上次是自动恢复的），用户明明点了停止，`restoreVpnState()` 仍会把 VPN 重新拉起来。这属于「下一个改动就会引爆」的脆弱点。

**修复**：严格解析 `on` 字段，兼容历史字符串格式 `{"on":"true"}`；半截文件/非 JSON 一律按「没有期望」处理（宁可让用户手动开，也不要误连）。

**回归用例**：`isVpnDesired reads the on field instead of any "true" substring`（6 个断言，含 `{"on":false,"auto":true}` → `false`）。

---

### 1.5 `snapshotLegacy` 缺解析保护

**文件**：`common/ClashApi.ets`

**成因**：同文件的 `snapshot()` 走 `parseProxies()`（有完整容错），而 `snapshotLegacy()` 直接 `JSON.parse` 后 `as Record` 取 `['proxies']`。内核崩了/回了错误页时，坏响应会抛 `SyntaxError`；顶层是数组/`null` 时还会 TypeError。

**修复**：与 `snapshot()` 对齐——解析失败返回空快照；`proxies` 非对象时返回空；单个节点条目是 `null`/数组时跳过而不是整份失败；`all`/`history` 非数组时不再硬转。

---

### 1.6 自愈兜底定时器泄漏

**文件**：`vpnextension/VpnExtAbility.ets`

**成因**：`healRebuild()` 里那个「本轮 30 秒仍未 running」的兜底 `setTimeout` 只被塞进 `retryTimers` 数组，而该数组**只在 `onDestroy` 统一清理**。自愈成功后 `onKernelRunning()` 不复位它，于是每自愈一次就多留一个 30 秒定时器在队列里空转。

**修复**：新增 `healGuardTimer` 单句柄 + `clearHealGuard()`，在 `onKernelRunning()`（成功）、`escalateHeal()`（升级）、`clearTimers()`（销毁）三处清除。

---

### 1.7 `sleep()` 的定时器不登记，销毁后仍会 resolve

**文件**：`vpnextension/VpnExtAbility.ets`

**成因**：`sleep()` 用裸 `setTimeout`，不进 `retryTimers`。扩展被销毁后这个定时器照样到期并 `resolve`，于是「等 500ms 再继续」的异步流程会在已销毁的 ability 上继续往下跑——全靠调用处的 `destroying` 守卫兜，守卫漏一处就是崩溃或幽灵重连。

**修复**：句柄登记进 `retryTimers`，并在到期时自我摘除（避免数组无限增长）。

---

### 1.8 `recovery.json` 非原子写，崩溃计数可能被清零

**文件**：`entryability/EntryAbility.ets`

**成因**：崩溃环保护用 `WRITE_ONLY|CREATE|TRUNC` 覆盖写 `recovery.json`。而这段代码**恰好运行在「进程刚崩溃过、随时可能再崩」的路径上**：TRUNC 之后、WRITE 之前被杀 → 文件里是空或半个 JSON → 下次 `JSON.parse` 失败 → `list = []` → 崩溃计数清零 → **保护彻底失效，变成无限重启**。

**修复**：改为 `.tmp` + `rename` 原子写，rename 失败时退回「删除后重命名」（与 `VpnState.writeTextAtomic` 同一套写法）。

---

### 1.9 分享文本的 8 MB 上限按「字符数」而非「字节数」判断

**文件**：`shareextension/TaildropShareAbility.ets`

**成因**：`if (record.content.length > MAX_SHARED_TEXT_BYTES)`。`String.length` 是 **UTF-16 码元数**，不是落盘字节数。中文/emoji 在 UTF-8 里占 3~4 字节，所以这个「8 MB」上限对中文文本实际放宽到约 24 MB。

**后果**：分享面板可以塞任意大文本，本意是「不设上限会把 cacheDir 撑爆」，结果上限形同虚设。

**修复**：改用 `new util.TextEncoder().encodeInto(content).byteLength` 按真实 UTF-8 长度判断（已核对 SDK：`encodeInto(input?: string): Uint8Array`，`@since 9`，`byteLength` 可用）。

---

### 1.10 终端偏好写盘无回滚，失败会留 `.tmp` 残骸

**文件**：`common/TailscaleTerminal.ets`

**成因**：`saveTerminalPreferences` 写完 `.tmp` 后裸调 `fs.renameSync`，没有 catch。rename 在个别文件系统上会失败（同文件 `VpnState.writeTextAtomic` 就专门处理了这种情况），失败时异常冒到设置页点击回调，`.tmp` 残留，用户以为保存了其实没落盘。

**修复**：对齐 `writeTextAtomic` 的两段式回退；两次都失败则清掉 `.tmp` 再抛出（不静默吞掉保存失败）。

---

### 1.11 订阅节点端口不做范围校验（实证）

**文件**：`common/Subscriptions.ets` · `splitHostPort()`
**探针证据**（修复前）：

```
OK 端口 70000     => [{"tag":"n1","server":"a.example.com","port":70000}]
OK 端口 65536     => [{"tag":"n1","server":"a.example.com","port":65536}]
OK 端口 999999999 => [{"tag":"n1","server":"a.example.com","port":999999999}]
```

**成因**：只判 `!Number.isNaN(p) && p > 0`，没有上限。`host:70000` 会被原样写进 outbound 的 `server_port`。

**后果（这是本轮最严重的一条）**：sing-box 对越界端口一律拒绝**整份**配置。所以机场订阅里只要有**一个**节点写错端口，整条订阅（几十个节点全部）都起不来 —— 一颗老鼠屎坏一锅汤。而且错误信息是内核层面的 `parse config`，用户完全看不出是「某一个节点端口越界」。

**修复**：新增 `isValidPort()`（1..65535），越界退回该协议的默认端口（vless/trojan 443、ss 8388）。

**修复后探针**（越界一律退回，合法值保留）：

```
OK 端口 70000  => port 443      OK 端口 65535 => port 65535（保留）
OK trojan 80000 => port 443     OK ss  90000  => port 8388
```

---

### 1.12 节点名/密码的畸形百分号编码会丢掉整条节点（实证）

**文件**：`common/Subscriptions.ets` · `parseVlessLink` / `parseTrojanLink` / `parseShadowsocksLink`
**探针证据**（修复前）：

```
OK 名字含 100%(畸形%) => []            ← 整条节点被丢弃
OK 好+坏+好           => [good1, good2] ← 中间那条消失
```

**成因**：`decodeURIComponent` 遇到单独的 `%`、`%ZZ` 会抛 `URIError`。节点名（`#香港%`）、trojan 密码、ss 的 userinfo 共 4 处直接调它，没有 try。抛出后被 `parseNodeLinks` 的「单条失败跳过」吞掉 → **该节点静默消失**。

值得注意的是：同一个文件的 `queryMap()` 早就对 `decodeURIComponent(val)` 做了 try 保护并写了注释「非法百分号编码：保留原值，不因一个参数拖垮整个链接」—— 作者知道这个坑，只是没覆盖到其余 4 处。

**修复**：新增 `safeDecode()`（失败时原样返回），替换全部 4 处。

**修复后探针**：

```
OK 名字含畸形% => [{"tag":"香港%",...}]     ← 节点保住，畸形编码原样保留
OK 好+坏+好    => [good1, bad%, good2]      ← 三条全在
```

---

### 1.13 空/空白 server 被写进配置（实证）

**文件**：`common/Subscriptions.ets` · `parseVlessLink`（缺检查）
**探针证据**（修复前）：

```
OK 空 host    => [{"tag":"n","server":":443","port":443}]   ← server 是 ":443"
OK host 含空格 => [{"tag":"n","server":"a b.com","port":443}]
```

**成因**：

- `vless://[节点标识已脱敏]` —— `splitHostPort` 里的 `colon > 0` 判定不成立（`lastIndexOf(':')` 为 0），整串 `:443` 被当成 host；
- trojan/ss 虽有 `hp[0].length === 0` 检查，但 `":443"` 长度非 0，检查**形同虚设**；
- vless 连这个检查都没有。

**后果**：`:443` / `a b.com` 都不是合法地址，写进配置后同样是 sing-box 拒绝整份配置（与 §1.11 同一条失效链）。

**修复**：新增 `isValidServer()`（非空、≤255、不以 `:` 开头、无空白与控制字符），三个解析器统一使用。

**修复后探针**：

```
OK 空 host     => []
OK host 含空格 => []
OK 正常节点    => [{"tag":"n","server":"a.example.com",...}]
```

---

### 1.15 NAPI 桥在创建异步任务失败时不 settle Promise

**文件**：`cpp/tailscale_ipc.cpp`

**成因**：`TailscaleRequest()` 先 `napi_create_promise` 建好 deferred，随后 `napi_create_async_work` / `napi_queue_async_work` 失败时直接 `return nullptr`（同步抛异常），**没有 reject 那个 deferred**。

**后果**：ArkTS 侧 `await client.call(...)` 会永久挂起。表现为「Tailscale 状态一直转圈，没有任何报错、也没有超时」—— 比直接报错难诊断得多。（触发条件罕见：仅在 NAPI 资源耗尽/内存不足时，但一旦触发就是静默死锁。）

**修复**：新增 `RejectDeferred()`，两条失败路径都先把 deferred reject 掉，再抛同步异常（调用方仍能拿到 throw）。

**验证**：`BuildNativeWithNinja` 重新编译通过（`build.ps1` 输出 `BUILD SUCCESSFUL`），`.so` 时间戳晚于 `.cpp` 修改时间，确认改动真的进了产物。

---

### 1.16 顺带修复：文件下单请求 ID 撞车

**文件**：`pages/Index.ets`

**成因**：`sendVpnAction()` 与 `testViaExtension()` 都用 `const id = Date.now()` 当请求 ID，而扩展侧的去重条件是 `id <= actionLastId` / `id <= delayLastId`。**同一毫秒内发两单**（连点两个节点、切完模式立刻切节点）第二单 ID 与第一单相同，被扩展当成重复请求**静默丢弃**。

**表现**：界面等满 12 秒 → 报「VPN 扩展未响应」，但内核其实已经按第一单改过了 —— 状态与提示完全对不上。

**修复**：新增 `nextActionId()`，返回 `Date.now() * 1000 + 自增序号(0..999)`。既保持与旧 ID 同一量级（扩展侧 `<=` 比较、`ts` 过期判断都不受影响，`ts` 仍是纯 `Date.now()`），又保证严格单调递增。

---

## 3. 查过但判定「不是缺陷」的项（附理由）

诚实记录，避免下一轮重复劳动。

| 位置 | 疑点 | 判定 |
| --- | --- | --- |
| `VpnExtAbility.onCreate` | 重复调用会叠加 `setInterval` | **不是缺陷**：`VpnExtensionAbility` 的 `onCreate` 每实例只调一次，`clearTimers` 在 `onDestroy` 足够 |
| `VpnExtAbility.delayOne` | `.then`/`.catch` 各调一次 `req.destroy()` | **不是缺陷**：两条路径互斥，同一 Promise 不会既 then 又 catch |
| `VpnExtAbility.log` | 每次 `openSync/writeSync/closeSync` | **不是缺陷**：有 `rotateLogIfNeeded` 限长；高频路径写的是 hilog 不是文件 |
| `VpnExtAbility.startStatistics` | 重复调用 | **不是缺陷**：有 `statsStarted` 守卫 |
| `VpnState.isUiBackground` | 无 TTL | **有意设计**：界面进程被杀时来不及删标记，恰恰应该继续按后台降频（源码注释已说明） |
| `Resilience.windowed()` | 时钟回拨丢记录 | **可接受**：预算窗口本来就允许保守 |
| `ConfigFiles.removeStagedBackup` | 递归删除不防符号链接 | **不是缺陷**：删除目标是 App 自己 `staging` 目录，不来自外部输入 |
| `OvpnImport` | 模板 `JSON.parse` | **已完善**：有 try + 顶层类型检查 + 逐条 `null` 检查 |
| `Breakpoints.ets` | 全文审阅 | **无问题**：`windowSizeChange` 有 `off` 配对，`disposed` 守卫齐全，px→vp 用 `UIContext.px2vp` |
| `Index.sleep` | 裸 `setTimeout` | **不是缺陷**：页面侧有 `disposed` 守卫，且无 `onDestroy` 定时器表（与扩展进程的强约束不同） |
| `Subscriptions.buildStaticSubscriptionConfig` | 节点同名 → 重复 `tag` | **已完善**：`used[]` 先占位模板里保留的 tag（含 DIRECT/组名/自动组），再给节点做 `tag #2` 递增去重。订阅里同名节点极常见，这块处理得很到位 |
| `Subscriptions.buildSubscriptionConfig` / `buildStaticSubscriptionConfig` | 模板 `JSON.parse` 无 try | **暂不修**：模板只来自随包 `rawfile/config.json`（`subConfigTemplate()`），是可信输入；与 `completeSubscriptionConfig`/`OvpnImport` 的「外部内容必判」场景不同 |
| `TailscaleFiles.safeName` | 对端文件名穿越 | **已完善**：`/`、`\`、控制字符、`..`/`.`/空、超长（含扩展名保留）全部处理，下载与保存两条路都用它 |
| `napi_init.cpp` `SbProbeTun` / `SbBindSocket` | `napi_get_value_int32` 返回值未检查 | **不是缺陷**：失败时 NAPI 不写入 `fd`，保持初值 `-1`，`SbProbeTun` 有 `fd < 0` 提前返回 |
| `napi_init.cpp` `ReadTunnelsJson` | 无匹配项时是否产出非法 JSON | **不是缺陷**：`out` 初值为 `"["`，无匹配时走到尾部 `out += "]"` 得到 `"[]"`；`lineCount <= 1` 时提前返回 `["Z"]` 也是合法 JSON |
| `napi_init.cpp` `TakeString` / `MakeString` | Go 字符串生命周期、内嵌 NUL | **已完善**：`TakeString` 必 `GoFree`；`MakeString` 显式传长度并在失败时回退空串（注释说明了「不能把 nullptr 当 JS 字符串返回」） |
| `napi_init.cpp` `SbMemTop` | `/proc` 解析越界 | **不是缺陷**：`ReadSmallFile` 多分配 1 字节并写 `buf[n]=0`；`substr(start, end-start)` 在 `end==npos` 时会自动截断 |
| `VpnExtAbility.delayOne` | `.then`/`.catch` 各调一次 `req.destroy()` | **不是缺陷**：两条路径互斥，同一 Promise 不会既 then 又 catch |
| `@kit.ShareKit` 离线检查报 `Cannot find module` | 模块解析 | **既有问题**：HEAD 版本同样 import，真实 hvigor 构建通过（离线 linter 的 SDK 索引不含 ShareKit） |

---

## 4. 验证

### 4.1 真实构建（唯一可用路径）

本机 `harmony action=build` 不可用（`hvigorw.bat` 不在 PATH），`hvigorw` 需走 DevEco 自带 node：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File E:\1\github\harmony\Demo\build.ps1
```

结果：

```
> hvigor BUILD SUCCESSFUL in 14 s 257 ms
  146.0 MB  SHA256 769273B4833E966150B89A88B39EBCAD13453431A9895329341C5153707B0EE8
结果: PASS（0 项警告）
```

> 说明：`build.ps1` 末尾 `hvigor` 会返回非 0 退出码（`WARN: Will skip sign 'hos_hap'. No signingConfigs profile is configured`），这是**已知行为**，判据是日志里有没有 `BUILD SUCCESSFUL`。`build-profile.json5` 的 `signingConfigs` 为空数组，所以只能产出 unsigned HAP。

发布自检逐项：

| 检查项 | 结果 |
| --- | --- |
| 必需条目 | module.json / modules.abc / libentry.so / config.json 齐全 |
| 双内核 | unknown + official + 官方(?)，两个 `.so` 共 136.6 MB |
| 调试残留 | 无 execprobe / libexecbin / libgoprobe / `*.bak` / sourceMaps.map |
| 配置净化 | config.json、vpn-config.json 均为占位域名 + 全零 UUID |
| 敏感串 | 3 条规则均未命中 |
| 明文传输 | 仅回环允许明文，其余强制 HTTPS |
| 签名 | 未签名（允许） |

### 4.2 离线回归：5 套 / 32 项全绿

```powershell
$env:ARKTS_TYPESCRIPT='E:\1\tools\ohos-sdk\windows\26.0.0\ets\build-tools\ets-loader\node_modules\typescript'
& 'E:\1\tools\node-v24.23.0-win-x64\node.exe' --test E:\1\github\tools\<suite>.cjs
```

| 套件 | 结果 |
| --- | --- |
| `test-harmony-audit.cjs` | **17 pass / 0 fail**（上一轮 10 项 + 本轮新增 7 项） |
| `test-tailscale-review.cjs` | 5 pass / 0 fail |
| `test-tailscale-boundaries.cjs` | 8 pass / 0 fail |
| `test-tailscale-frontend.cjs` | 1 pass / 0 fail |
| `test-ohos-tls.cjs` | 1 pass / 0 fail |

本轮新增的 7 项回归：

1. `isVpnDesired reads the on field instead of any "true" substring`
2. `runtime restart-budget files are not offered as user configs`
3. `vpnClashController degrades instead of throwing on malformed config text`
4. `kernel name is whitelisted before it becomes a directory path`
5. `node links with an out-of-range port fall back instead of breaking the whole config`
6. `a malformed percent escape in the node name does not drop the node`
7. `an empty or blank server is rejected rather than written into the config`

### 4.3 ArkTS 静态检查

```
0 error(s), 213 warning(s)
```

警告全部为**既有**类型，无一是本轮引入：

- `decodeToString` / `isNotificationEnabled` / `PATCH` / `VpnExtensionAbility` 等「API 支持版本高于 compatibleSdk」提示 —— `build-profile.json5` 的 `compatibleSdkVersion` 是 `26.0.0`，但离线 linter 按更保守的基线推断，与真实构建结论不一致（真实构建通过）。
- `Function may throw exceptions` —— linter 的通用提示，涉及 `fileIo` 全部调用点。
- `'getContext' has been deprecated` 等废弃 API 提示。
- `libentry.so` / `libkernel_official.so` 的 napi 未校验提示（SDK 后续版本才启用校验）。

---

## 5. 改动清单

```
harmony/Demo/entry/src/main/cpp/tailscale_ipc.cpp             |  22 +-
harmony/Demo/entry/src/main/ets/common/ClashApi.ets           |  45 ++-
harmony/Demo/entry/src/main/ets/common/ConfigFiles.ets        |   6 +-
harmony/Demo/entry/src/main/ets/common/KernelConfig.ets       |  71 ++++-
harmony/Demo/entry/src/main/ets/common/Subscriptions.ets      |  80 ++++-
harmony/Demo/entry/src/main/ets/common/TailscaleFiles.ets     |  49 ++-
harmony/Demo/entry/src/main/ets/common/TailscaleTerminal.ets  |  27 +-
harmony/Demo/entry/src/main/ets/common/VpnState.ets           |  20 +-
harmony/Demo/entry/src/main/ets/common/Warp.ets               |   9 +-
harmony/Demo/entry/src/main/ets/components/TailscaleTerminalView.ets | 43 ++-
harmony/Demo/entry/src/main/ets/entryability/EntryAbility.ets |  17 +-
harmony/Demo/entry/src/main/ets/pages/Index.ets               | 352 ++++++++++++++++-----
harmony/Demo/entry/src/main/ets/shareextension/TaildropShareAbility.ets | 10 +-
harmony/Demo/entry/src/main/ets/vpnextension/VpnExtAbility.ets |  47 ++-
tools/tailscale-test-support.cjs                              |  14 +-
tools/test-tailscale-boundaries.cjs                           |   2 +-
tools/test-tailscale-review.cjs                               |   2 +-
17 files changed, 676 insertions(+), 140 deletions(-)
```

> 上表是**两轮累计**的 `git diff --stat`（工作区 vs HEAD `c1ff31b`）。第一轮改动未提交，与本轮改动混在一起。新增未跟踪文件：`common/AsyncControl.ets`、`tools/test-harmony-audit.cjs`、`tools/audit-*.cjs`。

---

## 6. 仍然存在的风险 / 未验证项

1. **无真机**：全部运行时结论未经设备验证。最需要真机确认的四项：
   - 自愈兜底定时器清理后，反复自愈是否还有残留（看 `VpnExt` 日志的 GC/定时器数量）；
   - 文件下单 ID 改版后，连点两个节点的切换是否都生效（不再出现「未响应」）；
   - 中文大文本分享是否被正确拦在 8 MB；
   - **端口越界修复的副作用**：现在越界端口会退回默认值，该节点仍然保留。真机上需确认这类节点表现为「连不通」而不是被静默剔除（两者都可接受，但要知道是哪种）。
2. **签名**：`build-profile.json5` 的 `signingConfigs` 为空，本轮产物是 **unsigned**。交付包 `E:\1\dist\HarmonyOS-sing-box-1.1.1-dual-signed.hap` 是上一轮之前签好的，**不包含本轮修复**。
3. **未读模块**：本轮已读完 `common/Subscriptions.ets` 的节点解析全链路（`parseNodeLinks` → 三种链接解析器 → `buildStaticSubscriptionConfig`）、`cpp/napi_init.cpp` 全文、`cpp/tailscale_ipc.cpp` 全文、`components/TailscaleTerminalSettings.ets` 全文。仍未通读：`components/TailscaleTools.ets`（763 行，只做了针对性阅读）、`cpp/network_info.cpp`、`Subscriptions` 的 usage 解析段（`parseSubscriptionUsage`～`usageFromResponseHeader`）。
4. **`@kit.ShareKit` 离线 linter 报错**：不影响真实构建，但离线检查会一直报 1 个 error，属工具链限制。

---

## 7. 复现命令速查

```powershell
# 构建（唯一可用路径）
powershell.exe -NoProfile -ExecutionPolicy Bypass -File E:\1\github\harmony\Demo\build.ps1

# 离线回归（必须先设 ARKTS_TYPESCRIPT）
$env:ARKTS_TYPESCRIPT='E:\1\tools\ohos-sdk\windows\26.0.0\ets\build-tools\ets-loader\node_modules\typescript'
& 'E:\1\tools\node-v24.23.0-win-x64\node.exe' --test E:\1\github\tools\test-harmony-audit.cjs

# 本轮新增的行为探针（实证缺陷用）
& 'E:\1\tools\node-v24.23.0-win-x64\node.exe' E:\1\github\tools\audit-kernelconfig.cjs
& 'E:\1\tools\node-v24.23.0-win-x64\node.exe' E:\1\github\tools\audit-config-leak.cjs
& 'E:\1\tools\node-v24.23.0-win-x64\node.exe' E:\1\github\tools\audit-subscriptions.cjs

# 静态扫描
& 'E:\1\tools\node-v24.23.0-win-x64\node.exe' E:\1\github\tools\audit-scan.cjs
& 'E:\1\tools\node-v24.23.0-win-x64\node.exe' E:\1\github\tools\audit-async.cjs
```

---

# sing-box 1.1.1 深度审计（第三轮）

- 日期：2026-12-18
- 审计对象：`E:\1\github\harmony\Demo`（ArkTS 源码）与交付包 `E:\1\dist\HarmonyOS-sing-box-1.1.1-dual-signed.hap`
- 原则：只记录有源码证据与可执行验证的修复；未证实项单列为候选/限制，不夸大严重度。

## 一、结论摘要

本轮新增 3 项修复，均围绕“合法 JSON 但结构异常”的配置/响应边界：

| # | 位置 | 问题 | 修复 | 验证 |
|---|---|---|---|---|
| 1 | `KernelConfig.ets` `buildVpnConfigFromActive()` | VPN 派生配置对顶层、`inbounds`、`route/dns/experimental/clash_api/cache_file`、`dns.servers` 及元素直接强转；`null`/数组/原始值会触发 `TypeError` 或被静默错处理 | 新增 `configRecord()` / `configRecords()` 安全判定，逐段归一化，并给出可读 JSON/顶层错误 | `audit-kernelconfig.cjs` 新增 4 个 VPN 场景全部通过 |
| 2 | `KernelConfig.ets` `normalizeLocalConfig()` | 本地模式对畸形 `experimental` / `clash_api` / `cache_file` 强转，异常被外层 `catch` 吞掉后原样返回，导致本地控制器密钥与缓存路径未写入配置 | 改用 `configRecord()` 归一化，非对象段安全重建 | `prepareKernelConfig` 2 个畸形场景均生成有效 `clash_api` / `cache_file` |
| 3 | `ClashApi.ets` `testDelay()` | 响应非 JSON、非对象会抛 `TypeError`；`delay` 为非数字时返回 `NaN` | 抽出 `parseDelayResponse()`：非法响应统一返回 0（调用方按“测试失败”处理） | `audit-clashapi.cjs` 10/10 通过 |

同时确认：**`dist` 中的 `HarmonyOS-sing-box-1.1.1-dual-signed.hap` 早于本轮及前两轮修复，不能作为第三轮可安装成品。**

## 二、发现、证据与修复

### 1. `buildVpnConfigFromActive()`：VPN 派生路径缺少结构校验

**证据（修复前行为）**

- 唯一调用点：`pages/Index.ets:9131` `startVpn()`，`9155` 调用 `buildVpnConfigFromActive(this.ctxDir(), vctx.resourceManager, this.activeConfig)`。
- `startVpn()` 的 `try/catch` 会捕获异常、删除旧 `vpn-active.json`，Toast“配置解析失败，已回退默认配置：”后继续请求扩展启动。因此这不是未捕获崩溃；实际缺陷是结构异常时只得到 `Cannot read properties of null` 等原始 `TypeError`，且嵌套段可能被静默跳过或破坏。
- 修复前代码：
  - `JSON.parse(vpnText) as Record` 无 `try`；
  - `baseObj` / `vpnObj` 顶层未判 `null`、数组、原始值；
  - `inbounds` 直接 `as Object[] ?? []`；元素直接 `o['type'].toString()`，元素为 `null` 时抛错；
  - `route`、`dns`、`experimental`、`clash_api`、`cache_file` 直接强转，`dns.servers` 及元素未验证。

**修复内容**

- 在 `KernelConfig.ets` 头部新增私有辅助：
  - `configRecord(value)`：仅接受真正 JSON 对象（排除 `null`、`undefined`、数组、原始值）。
  - `configRecords(value)`：仅接受数组并过滤非对象条目。
- `buildVpnConfigFromActive()`：
  - base 解析走 `configRecord()`；首次或修复后仍非法时抛 `当前配置不是合法 JSON，无法用于 VPN 模式：...`；解析成功但非对象抛 `当前配置顶层必须是 JSON 对象，无法用于 VPN 模式`。
  - 随包 `vpn-config.json` 解析加 `try/catch`，错误为 `随包 vpn-config.json 解析失败：...` / `随包 vpn-config.json 顶层必须是 JSON 对象`。
  - `inbounds`、`dns.servers` 使用 `configRecords()`；`merged` 等数组显式声明为 `Record<string, Object>[]`；读取 `type` 前先判空。
  - `route`、`dns`、`experimental`、`clash_api`、`cache_file` 使用 `configRecord(...) ?? {}`。
- 保持合法配置原有语义：tun 入站优先、active 非 tun 入站合并、无可用入站时回退随包非 tun；`route.auto_detect_interface=true`；`type=local` DNS 改为 UDP `[IP地址已脱敏]` 并移除 `server_port`；空 DNS 补 `vpn-dns` 并设置 `dns.final`；避开端口冲突、写入随机密钥、缓存文件路径、`applyMemoryTuning()` 等均不变。

**验证结果（修复后）**

`node E:\1\github\tools\audit-kernelconfig.cjs` 新增用例输出：

- 顶层 `null` → `THROW ... 当前配置顶层必须是 JSON 对象，无法用于 VPN 模式`
- 非法 JSON → `THROW ... 当前配置不是合法 JSON，无法用于 VPN 模式：Unexpected end of JSON input`
- 畸形段与坏入站条目（`route:true`、`dns.servers:[null,{type:"local",server_port:53}]`、`experimental.clash_api:[]`、`cache_file:null`、`inbounds:[null,7,{type:"mixed"}]`）→
  `OK => {"routeAuto":true,"dnsServers":[{"type":"udp","server":"[IP地址已脱敏]"}],"controllerIsString":true,"secretLength":64,"cachePath":true,"inbounds":["tun","mixed"]}`
- 随包 `vpn-config.json` 顶层 `null` → `THROW ... 随包 vpn-config.json 顶层必须是 JSON 对象`

### 2. `normalizeLocalConfig()`：本地归一化异常被吞，畸形配置未自愈

**证据**

- 调用链：`prepareKernelConfig()`（`KernelConfig.ets:744`）在 `767` 行调用 `normalizeLocalConfig()`；`Index.ets` 的编辑器保存/校验处调用 `validateKernelConfig()`，但 `validateKernelConfig()` 只拦 `experimental` 为数组，不拦 `experimental: true`；`normalizeLocalConfig` 位于 `try/catch` 中，异常时直接 `return text`。
- 修复前 `expRaw !== null` 即强转 `as Record`，对 `true` 取 `['clash_api']`、赋值给布尔值属性会抛错/不生效；数组同样不是合法对象。结果外层 `catch` 吞掉异常，返回未归一化文本，本地模式的 `clash_api.external_controller`、`clash_api.secret` 与 `cache_file.path` 均未写入。

**修复内容**

- `normalizeLocalConfig()` 顶层 `JSON.parse` 结果改用 `configRecord()`；非对象返回原文本。
- `experimental`、`clash_api`、`cache_file` 全部改用 `configRecord(...) ?? {}`，畸形段被安全重建。

**验证结果**

以 `prepareKernelConfig()` 驱动真实本地配置落盘链路：

- `experimental: true` + `outbounds: []` → `{"controller":"[IP地址已脱敏]:9090","secretLength":64,"cachePath":true,"enabled":true}`
- `experimental: { clash_api: [], cache_file: null }` → `{"controller":"[IP地址已脱敏]:9090","secretLength":64,"cachePath":true}`

### 3. `ClashApi.testDelay()`：坏响应解析不一致

**证据**

- 修复前 `JSON.parse(raw) as Record` 无保护；`Index.ets:7547` 与 `7585` 调用点虽均有 `try/catch`，异常只会导致该节点测速失败，但顶层为 `null`/数组时会产生原始 `TypeError`；`delay:"abc"` 会返回 `NaN`，而调用方以 `d > 0` 判断成功（`NaN > 0` 为 false），语义上应返回 0。
- 同文件 `parseProxies()` 对同类问题已有防护，`testDelay()` 缺失，属不一致。

**修复内容**

- 新增导出纯函数 `parseDelayResponse(raw: string): number`：
  - `JSON.parse` 失败、结果非对象/数组/`null` 返回 0；
  - `delay` 缺失/`null` 返回 0；
  - `Number(...)` 非有限数或 `<= 0` 返回 0，否则返回该数值。
- `testDelay()` 改为 `return parseDelayResponse(raw);`。

**验证结果**

`node E:\1\github\tools\audit-clashapi.cjs`：10/10 passed，覆盖 `123`、`"88"`、`{}`、`0`、`-5`、`"abc"`、非 JSON、`null`、`[]`、顶层字符串。

## 三、交付包与签名状态（重要）

### 1. 哈希对比：`dual-signed.hap` 已陈旧

比较对象：`E:\1\dist\HarmonyOS-sing-box-1.1.1-dual-signed.hap` 与最新构建 `entry-default-unsigned.hap`（第三轮 ClashApi 修复前的构建用于首次对比；之后又重建一次）。

| 条目 | dist dual-signed | 本机新构建（未签名） |
|---|---|---|
| `ets/modules.abc` | 876196 字节 / `785FB5400ECB5243` | 1599164 字节 / `2B2401454BE75AD8` |
| `libs/arm64-v8a/libentry.so` | 73118824 / `BC0CF5148B58EE56` | 73202984 / `4EB80D0B6D1CAD0C` |
| `libs/arm64-v8a/libkernel_official.so` | 69986152 / `FC52F1629C8A5A29` | 70070280 / `D79369661DECB532` |
| `resources/rawfile/config.json` | 15290 / `2525280978862F25` | 15290 / `2525280978862F25` |
| `resources/rawfile/vpn-config.json` | 18096 / `FF7C5C7C5444055C` | 18096 / `FF7C5C7C5444055C` |

结论：ABC 与两个 `.so` 均不同，dist 包不包含前两轮与本轮修复；rawfile 示例配置未变。

### 2. 第一、二、三轮及最新构建时间线

- `dist/HarmonyOS-sing-box-1.1.1-dual-signed.hap`：152,636,059 字节，2026-12-17 01:31:49。
- 第二轮后本地 unsigned：153,067,623 字节，2026-12-17 11:45:11（早于第三轮补丁）。
- 第三轮最终重建 unsigned：约 149,484 KB，2026-12-18；SHA256 以 `verify-release.ps1` 最终输出为准（最后一次构建为 `8549419CE3B6A384B508B87900A1089F514E7F23857C3774D6241E4BFCCC7504`，见 `third-round-build.log`）。

### 3. 为什么不能直接给“可安装成品”结论

- `build-profile.json5` 当前 `signingConfigs: []`，hvigor 输出明确警告：`Will skip sign 'hos_hap'. No signingConfigs profile is configured in current project.`，因此产生的 `entry-default-unsigned.hap` 未签名，不能直接 `hdc install`。
- `build.ps1` 调用的 `verify-release.ps1 -AllowUnsigned -AllowDebug` 允许未签名/调试包，仅证明结构与净化检查通过，不等于发布签名或真机验签通过。
- 仓库有 `build-profile.signed.bak.json5` 以及本机调试签名材料，但未来不确定其中口令是否可用/授权是否有效；本轮未修改签名配置或伪造证书，也未将 unsigned 冒充签名包。
- dist 包本身也需重新签名后才能作为第三轮安装包；其内部 ABC/SO 已确认不包含本轮修复。

## 四、验证记录

### 1. 主回归（修复后最终）

```
node --test E:\1\github\tools\test-harmony-audit.cjs
```

结果：exit=0，17 tests / 17 pass / 0 fail。

### 2. KernelConfig 行为探针

```
node E:\1\github\tools\audit-kernelconfig.cjs
```

结果：exit=0。既有日志裁剪（running=true `[6750000,131040]`、false `[524250,131040]`、首行完整/末行无残字 true）、日志级别白名单、内核名白名单、`vpnClashController` 坏输入降级均通过；新增 6 个场景（4 个 VPN + 2 个本地）全部符合预期，输出见上文。

### 3. ClashApi 探针

```
node E:\1\github\tools\audit-clashapi.cjs
```

结果：exit=0，`parseDelayResponse: 10/10 passed`。

### 4. 真实构建

```
powershell.exe -NoProfile -ExecutionPolicy Bypass -File E:\1\github\harmony\Demo\build.ps1
```

最终结果：`BUILD SUCCESSFUL`（33 tasks，17 executed，16 up-to-date）；`entry-default-unsigned.hap` 149,484 KB；`verify-release.ps1` 结果 `PASS（0 项警告）`；仅出现 `Index.ets` 两处 `getContext` 弃用警告与未配置签名配置警告。

## 五、修改文件清单

本轮实际修改/新增（与工具结果一致）：

1. `harmony/Demo/entry/src/main/ets/common/KernelConfig.ets`
   - 新增私有 `configRecord()`、`configRecords()`；
   - 改造 `buildVpnConfigFromActive()` 的解析、入站/DNS/实验段归一化；
   - 改造 `normalizeLocalConfig()` 的顶层和 `experimental` / `clash_api` / `cache_file` 归一化。
2. `harmony/Demo/entry/src/main/ets/common/ClashApi.ets`
   - 新增导出 `parseDelayResponse()`；
   - `testDelay()` 改调用该函数。
3. `tools/audit-kernelconfig.cjs`
   - 补充 `TextDecoder` / `generateRandomUUID` mock；
   - 新增 `buildVpnConfigFromActive` 4 个边界场景与 `prepareKernelConfig` 2 个本地归一化场景。
4. `tools/audit-clashapi.cjs`（新增）
   - 编译真实 `ClashApi.ets` 并测试 `parseDelayResponse` 10 个输入。

补充：`git diff --numstat`（相对 HEAD，包含前两轮累计修改）显示当前工作区 `KernelConfig.ets` 57 insertions / 12 deletions、`ClashApi.ets` 133 insertions / 44 deletions；这不是第三轮单独改动量，仅作为工作区累计差异参考。`audit-clashapi.cjs` 与 `audit-kernelconfig.cjs` 为未跟踪文件。

## 六、限制与尚未验证项

1. **无真机/模拟器**：本轮未做安装、启动、系统 VPN 授权弹窗、真实代理连通性、DNS 解析、节点测速、日志滚动等运行验证；结论来自静态审计、真实产品模块 Node 行为探针、hvigor/BiSheng 构建和结构检查。
2. **签名未完成**：最终产物是 unsigned HAP；dist dual-signed HAP 已确认陈旧且与最新代码不一致；未重新生成经签名的可安装 HAP。
3. **独立 ArkTS linter 未取得新结果**：本轮以 hvigor 真实编译为 ArkTS 编译结论；`arkts_check` 无独立输出记录，不能声称已单独 0 error。
4. **未完全审计区域**：`TailscaleTools` 剩余方法、`TailscaleTerminalView`、`Subscriptions` 中段/usage header、`network_info.cpp` 全文、多处 best-effort 空 `catch` 仍建议后续按设备场景补测。
5. **前两轮已修项**：本轮不重复统计；详见 `sing-box-1.1.1-诊断与修复报告.md` 与 `sing-box-1.1.1-深度审计-第二轮.md`。

---

# HarmonyOS sing-box 1.1.1 深度审计（第四轮）

- 日期：2026-12-18
- 源码工作区：`E:\1\github`（HEAD `c1ff31b`，多轮修改累计未提交）
- 原始签名基线：`E:\1\dist\HarmonyOS-sing-box-1.1.1-dual-signed.hap`（152,636,059 字节，未改动）
- 本轮目标：继续审计运行时解析、账本、订阅模板/节点转换、OpenVPN 模板转换边界，边发现边修复并用可执行探针验证，再完成构建回归。

## 1. 结论摘要

本轮针对 3 个 ArkTS 源码文件完成加固与验证：

| 编号 | 模块 | 问题/风险 | 本轮处理 |
| --- | --- | --- | --- |
| R4-01 | `ClashApi.parseProxies()` | Clash `/proxies` 响应结构异常、条目/字段类型混乱时直接按对象访问，`delay` 未限制有限正数 | 已加固，`audit-clashapi.cjs` exit 0 |
| R4-02 | `Subscriptions` 账本、用量与响应头 | 坏账本/坏记录、非有限负数用量、坏 header 值缺少隔离或归一 | 已加固，`audit-subscriptions.cjs` 20/20 |
| R4-03 | `Subscriptions` 模板、节点与配置生成 | 裸 `JSON.parse`/`as` 假设、坏模板与非数组 outbounds 缺少可读错误或过滤 | 已加固，探针覆盖静态与动态路径 |
| R4-04 | `OvpnImport` 模板转换 | 顶层原始值模板裸 TypeError；`log` 为字符串抛错、为数组丢弃 `info`；坏 outbounds 条目写回配置 | 修复前探针 4 项 FAIL，修复后 11/11 |

验证结果：

- 单元测试：`node --test tools/test-harmony-audit.cjs` → **17 pass / 0 fail**。
- `audit-clashapi.cjs` → **exit 0**；`audit-subscriptions.cjs` → **20/20，exit 0**；`audit-ovpn-import.cjs` → **11/11，exit 0**。
- 构建：`harmony/Demo/build.ps1` → **exit 0，BUILD SUCCESSFUL in 16 s 308 ms**。
- 新 unsigned HAP SHA256：`04B4AD504B93B975A493A255E82C1F0CED85A860E63BED9AE040EB99F0404B4F`。
- 发布限制：该包为 **unsigned debug** 构建，严格发布自检仍报 debug=True 与 `ets/sourceMaps.map`；不是可安装/可发布成品。无真机或模拟器运行验证。

> 重要边界：本轮改的是源码工作区；原始 `E:\1\dist` 中的签名 HAP 未重签、未替换，不能把这里的源码修复表述为“已进入线上签名包”。

## 2. 方法与证据等级

- 静态审阅 ArkTS 源码调用链、类型假设和落盘/配置生成路径。
- 使用 DevEco/ETS 工具链自带 TypeScript 对真实 `.ets` 源码执行 `transpileModule`，在 Node `vm` 中加载；mock `@kit.NetworkKit`、`@kit.CoreFileKit`、`@kit.ArkTS` 等宿主 API，调用真实导出函数。
- `audit-subscriptions.cjs` 使用 Node 临时目录与 fs mock 执行真实 `loadSubscriptions()` 读写、备份与写回。
- 探针属于“源码转译后的行为级验证”，**不是** HarmonyOS 真机运行、不是 ArkTS 独立 linter、也没有用 sing-box 可执行文件对生成配置执行 `check`。
- 对 ClashApi、Subscriptions 主要给出修复后的行为证据；OvpnImport 保留了修复前探针实际失败的输出。

## 3. 详细发现与修复

### R4-01 `ClashApi.ets`：`/proxies` 解析健壮性

位置：`harmony/Demo/entry/src/main/ets/common/ClashApi.ets`，`parseProxies()` 约第 196 行。

问题：

- Clash API 响应来自外部/本机 HTTP 服务，结构异常（根为标量/数组、`proxies` 不是对象、proxy 值为标量/null、`all`/`history` 元素异常、`delay` 非有限或负数）时，直接 `as Record`/取值可能抛裸 TypeError 或产生脏数值。

修复：

- 顶层与 `proxies` 字段必须是非 null、非数组对象，否则返回空快照/`proxies 解析失败`。
- `proxies` 条目跳过 null/标量/数组；`type`/`now` 标量转字符串空值兜底；`all` 跳过 null/undefined 并字符串化。
- `history` 最新项须为对象；`delay` 必须为有限且大于 0 的数值，否则 0。
- `/usr/bin/env`…无——实现仅调整解析逻辑，不引入新依赖。

探针：

- 既有 `parseDelayResponse` 10 项断言仍通过（坏 JSON、非对象、缺字段、零/负/非数均 0）。
- 顶层 `'123'` → `{connected:false,message:"proxies 解析失败",proxies:0}`。
- `{"proxies":"oops"}` → `connected:true, proxies:0`。
- 混合结构 → `proxies:3, groups:1, nodes:2`；坏字段 `type/now` 为 `''`，`all:["A","3"]`，坏 delay 0，字符串 delay `'12'` → 12，负 delay → 0。

### R4-02 `Subscriptions.ets`：账本、用量、响应头数值清洗

位置：`harmony/Demo/entry/src/main/ets/common/Subscriptions.ets`。

修复点：

1. 新增通用 `jsonObject()`（第 63 行）：null/undefined/非 object/数组返回 undefined，避免 `as Record` 后误用。
2. `numField()` 由仅过滤 NaN 改为 `Number.isFinite(n) && n >= 0 ? n : 0`，处理 `Infinity`、负数字符串等。
3. `asRecords()` 仅保留合法对象；`membersOf()` 要求 `outbounds` 为数组并跳过 null/undefined 成员。
4. `loadSubscriptions()`（第 212 行）：
   - 账本根非对象、`items` 缺失/null/非数组时抛内部错误，落入原 catch，将损坏文件备份为 `.corrupt` 并返回 []，不静默覆盖。
   - 循环中非对象记录丢弃并标记 `droppedItems`；若发生过保留名修复或坏记录丢弃，则用 `saveSubscriptions()` 写回清洗后结果（写失败被捕获，不阻断加载）。
   - 正常账本不重写；`{"items":[]}` 合法。
5. 用量/响应头：
   - `parseSubscriptionUsage()` 按 `jsonObject` 逐层校验根、`proxies/providers` 映射、订阅条目、`subscriptionInfo`；字段数值有限且非负，否则 0；坏 `proxies` 可回退到 `providers`。
   - `parseSubscriptionUserinfo()` 空值、`Infinity`、负数等非法/非有限字段跳过，全坏返回 null。
   - `formatBytes()` 对非有限与 <=0 返回 `—`。
   - 响应头取 `subscription-userinfo` 前检查值不为 undefined/null。

探针（20/20）：

- 坏条目（null/7）被过滤，`Infinity/-3` 归零，合法 `'12'` → 12，账本写回 2 条且无 `.corrupt`。
- 根 `[]`、`{"items":{}}` → 返回 [] 且生成 `.corrupt`（根数组时原名被移走）。
- 正常账本加载前后字节一致；空 items 合法。
- 用量 6 组：小写/大写字段、NaN/Infinity/负数归零、坏根 null、坏 proxies 回退均符合预期。
- userinfo：正常多字段保留；全坏/负数/空/Infinity → null；部分有效 upload=1 其他 0。
- `formatBytes` 与模板错误提示断言通过。

注意：`{}` 或缺 `items` 现在会进入损坏备份分支，这是本轮有意的保守行为变化；该具体输入未单独写断言，`items` 非数组与根数组分支已验证。

### R4-03 `Subscriptions.ets`：模板、静态/动态配置与节点解析

位置：`parseConfigTemplate()` 第 184 行，`buildSubscriptionConfig()` 第 351 行，`buildStaticSubscriptionConfig()` 第 1392 行，`parseNodeLinks()` 第 933 行。

修复/加固：

- 新增 `parseConfigTemplate()` 统一处理模板 JSON：解析失败抛 `订阅配置模板不是合法 JSON：<message>`；顶层非对象抛 `订阅配置模板顶层必须是 JSON 对象`。动态与静态配置生成均使用它。
- `buildSubscriptionConfig()` 通过 `asRecords` 清洗 outbounds；成员读取受数组校验保护。
- `parseNodeLinks()` 的 JSON 分支：顶层非对象跳过，outbounds 必须为数组，跳过 null/undefined/数组条目，`type/tag` 空值兜底，过滤 selector/urltest/direct/block/dns；其余情况继续 base64/逐行协议解析，单条异常跳过。

探针：

- 坏模板 `'not json'` 给可读错误；模板 `'[]'` 给顶层对象错误。
- 静态配置回归：删除 `providers`、保留 `route.final`、旧节点丢弃、重名节点 `HK` 去重为 `HK #2`、与模板 `DIRECT` 冲突生成 `DIRECT #2`，主组 members 保持 `['DIRECT']`。
- 动态默认模板（无示例节点）：生成 local provider `{tag:"subA", path:"/data/providers/subA.nodes.json"}`，主选择器 `📦 sing-box` 获得 `providers:["subA"]`、空 `outbounds`；上层分流组保留引用。
- 动态模板含样例节点与自动测速组：生成 `PROXY` selector（同时挂 provider）、保留 `📦 sing-box` 和 `urltest`，旧节点规则 `old-node` 被重映射到 `PROXY`。

**残余观察**：含样例节点+自动测速组时同时存在 `PROXY` 与 urltest 都引用同一个 provider，`old-node` 规则指向新建 `PROXY`；探针固定的是当前输出行为，未证明这是内核运行错误，也未在本轮重构该历史选择逻辑。

### R4-04 `OvpnImport.ets`：模板根、log 与 outbounds 清洗

位置：`harmony/Demo/entry/src/main/ets/common/OvpnImport.ets`，新增 `jsonObject()` 第 31 行；`convertOvpnToSingBoxConfig()` 模板段约 380–421 行。

修复前探针实际输出（exit 1）：

1. 模板顶层 `"x"`：原报 `Cannot create property 'endpoints' on string 'x'`（裸 TypeError），未给出预期的“配置模板顶层必须是 JSON 对象”。
2. `log:"warn"`：原报 `Cannot create property 'level' on string 'warn'`，转换失败。
3. `log:[]`：转换“成功”但 `log` 仍为 `[]`，`level:info` 被丢弃。
4. outbounds 混入 `null/7`：生成函数把它们写回配置；探针读取生成配置的 `outbounds.find(o=>o.tag)` 时遇到 null 抛 `Cannot read properties of null (reading 'tag')`，并暴露输出未清洗（此错误来自探针/消费端读取生成配置，不是转换函数该行抛出）。

修复：

- 新增 `jsonObject()`，模板顶层使用它判断，原始值字符串/数字/布尔/数组/null 均不通过并抛可读错误。
- 遍历 outbounds 时用 `cleanOutbounds` 只收集对象；selector 接线仍为 `outbounds:['ovpn']`、`default:'ovpn'`。
- `jsonObject(cfg['log']) ?? {}` 归一为对象再写 `level:'info'`，保留对象原字段，数组/字符串不再保留错误形态。

修复后探针：`audit-ovpn-import.cjs` **11/11 通过，exit 0**。

- 正常 `.ovpn` 转换：endpoint type/tag `openvpn-client/ovpn`，server/port/network `vpn.example.com/1194/udp`，selector 接线 `['ovpn']`、default `ovpn`、final `📦 sing-box`，原 `log.timestamp:true` 保留且 level 被设为 info。
- 坏 JSON/顶层数组/顶层字符串均给可读错误；log 为字符串/数组/null 均归一为对象并写入 info。
- 混合 outbounds 清洗后仅剩 `📦 sing-box` 对象；缺选择器/缺 remote 给明确错误。

## 4. 回归与构建证据

### 4.1 单元测试与探针

| 命令/脚本 | 实际结果 |
| --- | --- |
| `node --test tools/test-harmony-audit.cjs` | tests 17 / pass 17 / fail 0 / exit 0 |
| `node tools/audit-clashapi.cjs` | delay 10 项 + parseProxies 3 项均通过，exit 0 |
| `node tools/audit-subscriptions.cjs` | 20/20 OK，exit 0 |
| `node tools/audit-ovpn-import.cjs` | 11/11 OK，exit 0 |

### 4.2 构建

命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File E:\1\github\harmony\Demo\build.ps1`（日志 `E:\1\文档\fourth-round-build.log`，514 行）。

- exit 0；`BUILD SUCCESSFUL in 16 s 308 ms`。
- 产物：`entry-default-unsigned.hap`，146.0 MB（脚本统计 149,489 KB）。
- SHA256：`04B4AD504B93B975A493A255E82C1F0CED85A860E63BED9AE040EB99F0404B4F`。
- `build.ps1` 内置 `verify-release.ps1 -AllowUnsigned -AllowDebug`：`结果: PASS（0 项警告）`，必需条目、双内核、配置净化、敏感串、明文策略均 OK，`未签名（允许）`。
- 另做严格自检（不带 AllowDebug/AllowUnsigned）：`结果: FAIL（2 项失败, 1 项警告）`：
  - `[FAIL] 包内残留调试/诊断产物: ets/sourceMaps.map`；
  - `[FAIL] 这是 debug 构建（debug=True, buildMode=debug）`；
  - 未签名警告。
- 直接读取 ZIP 复核：共 310 个条目，确实包含 `ets/sourceMaps.map`。
- 结论：项目脚本构建成功且默认宽容自检通过，但该产物是 unsigned debug 包，不可当发布级 release 或可安装签名成品。

### 4.3 关键内部条目 SHA256

| 条目 | 字节数 | SHA256 |
| --- | ---: | --- |
| `ets/modules.abc` | 1,602,424 | `24EBF97E7558ECDEB1CB61CEAE7A4B9337ABD348355EE7F236B384B508C9EB01` |
| `libs/arm64-v8a/libentry.so` | 73,202,984 | `4EB80D0B6D1CAD0C53E183F6AB4FCBD072BB8D46453554606A3BE82749B9EE5A` |
| `resources/rawfile/config.json` | 15,290 | `2525280978862F255A15B5064EF0DA5ACB89A82EF0474D3C84F768E0114B7468` |

### 4.4 改动规模说明

`git diff --numstat`（相对 HEAD `c1ff31b`，**累计多轮、不等于全部属第四轮**）：

- `ClashApi.ets`：+73 / -22
- `Subscriptions.ets`：+151 / -36
- `OvpnImport.ets`：+16 / -8

探针文件（当前均为未跟踪）：`audit-clashapi.cjs` 78 行（第三轮基础上扩展）、`audit-subscriptions.cjs` 220 行（本轮新增）、`audit-ovpn-import.cjs` 119 行（本轮新增）。

## 5. 未闭环与限制

1. **无真机/模拟器验证**：未安装、未拉起 VPN、未观察真实内核日志或通知行为。
2. **未跑内核配置校验**：未用 sing-box 可执行文件对探针生成的 JSON 执行 `check`；探针验证 JSON 结构和既有语义，不能替代内核对 provider/selector/routing 的最终接受性。
3. **未修复发布级构建链**：`build.ps1` 默认产出 debug 且 archive 含 `ets/sourceMaps.map`；严格自检失败是发布门禁问题，本轮未改构建脚本/签名配置，也未生成新签名包。旧签名 dist 保持不变。
4. **探针不是 ArkTS Runtime**：转译在 Node 中运行并 mock 系统 kit；真实 ArkTS 严格模式、文件系统错误码、NetworkKit 重定向/证书等行为未覆盖。
5. **修复前证据范围**：OvpnImport 有修复前实际 FAIL 输出；ClashApi、Subscriptions 以修复后探针为主，未声称保存了之前的崩溃堆栈。
6. **历史逻辑观察**：订阅动态配置在“样例节点+自动组”模板下额外生成 `PROXY` 并共享 provider；当前不作为已证缺陷计分。
7. **未独立运行 ArkTS linter**：`devecocli check lint` 在本机已知不可用；构建日志仍有 ArkTS 警告（如 `Index.ets` 的 `getContext` 弃用与函数可能抛异常提示），构建成功不等于警告清零。
8. **其他未闭环范围**：`fetchSubscriptionUsage` 真实网络行为、`TailscaleTerminalView`、Native C++ JSON 所有权/network_info、Go 内核实现未在本轮完成。

## 6. 下一轮建议

- 在真机验证订阅 dynamic/official 两条路径与 OpenVPN 配置启动，抓内核日志确认无 duplicate provider/selector/missing outbound。
- 单独处理发布构建：release 模式去除 `sourceMaps.map`、debug=False，并完成签名上架/自动签名链路验证。
- 增加 `parseNodeLinks` base64/畸形百分号编码、完整配置模式、响应头实际返回路径的探针。
- 对 C++/JNI 与 Go core 的输入边界继续审计。

---

# HarmonyOS sing-box 1.1.1 深度审计——第五轮

日期：2026-12-18  
仓库：`E:\1\github`；工程：`E:\1\github\harmony\Demo`；本轮前 HEAD：`c1ff31b`  
本轮源码范围：`entry/src/main/ets/common/Subscriptions.ets`（订阅模板结构校验）  
本轮新增探针：`tools/audit-subscription-templates.cjs`

## 1. 摘要

第五轮继续沿订阅配置生成链路检查，“发现—证据—修复—验证—限制”如下：

1. `buildSubscriptionConfig()` 对模板的 `route`、`dns`、`http_clients`、`route.rules`、`dns.servers` 及其引用字段缺少结构校验，部分坏输入抛出裸 `TypeError`，部分直接被静默接受并生成畸形配置；分组 `providers` 非数组时还会把字符串长度当作非空来源绕过最终闸门。
2. `buildStaticSubscriptionConfig()` 对模板 `outbounds` 及组成员缺少运行时校验：非数组字符串被按字符遍历后仍生成配置，`null` 成员触发裸异常，组内混入非对象成员时在引用扫描阶段崩溃。
3. `completeSubscriptionConfig()` 只校验顶层及 `endpoints`/`outbounds` 是数组，未校验数组成员必须是对象，`null`、数字等坏条目被原样写回完整配置。
4. 已在 `Subscriptions.ets` 增加四个结构化校验辅助函数，并统一动态模板、静态模板、完整配置三条路径的容器/成员/字符串引用校验。合法模板的既有输出顺序、引用重映射、provider 接线和去重逻辑保持不变。
5. 新增模板结构探针共 31 项：修复前 **29 项 FAIL、exit=1**；修复后 **31 项全部 OK、failed=0、exit=0**。既有订阅探针 20/20、ClashAPI 探针、OpenVPN 探针 11/11、仓库单测 17/17 均通过。
6. HarmonyOS 工程重新 `assembleHap`：**BUILD SUCCESSFUL in 11 s 910 ms，exit=0**。新 unsigned debug HAP SHA256 为 `11B4EF97850A2E6AC61F32340D3CD2D7D68620CD48E64067D637407B54E5D592`。
7. 严格 `verify-release.ps1` 对该包仍 **FAIL（2 项失败、1 项警告，exit=1）**：包内残留 `ets/sourceMaps.map`、构建为 debug、未签名。因此新包只是**编译验证产物**，不是发布级成品，也不能当作可安装包。原始 `E:\1\dist\HarmonyOS-sing-box-1.1.1-dual-signed.hap` 未修改。

## 2. 修复前发现与实测证据

### R5-01：动态模板子结构未校验，坏输入裸崩或被静默吞掉

位置：`Subscriptions.ets` 的 `buildSubscriptionConfig()`（修复前约 351 行起）。旧代码对 `cfg['outbounds']`、`cfg['route']`、`cfg['dns']`、`cfg['http_clients']` 及内部数组成员使用 `as ...` 强转，只做 `?? []` 或 `!== undefined` 判断，`as` 在运行时不会验证类型。

修复前运行 `tools/audit-subscription-templates.cjs`，动态模板相关实测：

- `route: null` → `Cannot read properties of null (reading 'final')`
- `route: "oops"` / `7` / `[]` → 未抛错，函数直接返回生成的配置
- `route.rules: {}` → 未抛错；`route.rules: [null]` → `Cannot read properties of null (reading 'outbound')`
- `dns: null` → `Cannot read properties of null (reading 'servers')`
- `dns: "oops"` / `7` / `[]`、`dns.servers: "oops"`、`dns.servers: [7]` → 均未抛错
- `http_clients: null` → `Cannot read properties of null (reading 'detour')`
- `http_clients: "oops"` / `{}` 未抛错；`http_clients: [null]` → `Cannot read properties of null (reading 'detour')`
- `outbounds: null` / `"oops"` / `{}` → 均未抛错，函数反而生成了一份回退配置（字符串/对象经 `as Object[]` 传给只按 `length`/索引遍历的 `asRecords()`，最终得到空 outbounds 并继续兜底）
- `route.final: 123`、`route.rules[0].outbound: 7`、`dns.servers[0].detour: 7`、`http_clients[0].detour: false` → 均未抛错，非字符串引用原样留在生成配置中
- 分组 `providers: "oops"` → 未抛错。旧闸门用 `(o['providers'] as Object[]) ?? []` 取长度，字符串 `"oops"` 的 `length` 为 4，被误认为有非空来源从而绕过“既无成员也无 provider”检查。

影响判断：这些是模板结构损坏时的健壮性与错误可诊断性问题。`null`/坏成员在 TypeScript/ArkTS 运行时会触发裸异常；非数组或非字符串则可能逃过校验，生成内核不接受的 schema，或把非法模板误判为可成功生成。

### R5-02：静态模板 `outbounds` 与分组成员缺少校验

位置：`buildStaticSubscriptionConfig()`（修复前约 1392 行起）。旧代码直接 `(cfg['outbounds'] as Record[]) ?? []`，遍历条目时假定每个元素都是对象；组成员用 `(o['outbounds'] as Object[]) ?? []` 后直接 `arr[j].toString()`。

修复前实测：

- `outbounds: [null]` → `Cannot read properties of null (reading 'type')`
- `outbounds: "oops"`（非数组）→ 未报错，把字符串按索引长度遍历，跳过无法识别的字符条目，最终反而生成了带 `🟢 自动-测速` 和节点 `HK` 的配置。
- 组 `outbounds: [null, "DIRECT", 5]` → `Cannot read properties of null (reading 'toString')`。

### R5-03：完整配置数组只查“是数组”，不查成员

位置：`completeSubscriptionConfig()`（修复前约 1514 行起）。旧代码只判断 `endpoints`/`outbounds` 的 `Array.isArray`，随后直接计数并返回。

修复前实测：

- `{ "outbounds": [null] }`（`explicit=true`）→ 未抛错，返回格式化 JSON，其中仍含 `null` 出站。
- `{ "endpoints": [7] }`（`explicit=true`）→ 未抛错，返回格式化 JSON，其中仍含数字 `7` 端点。
- 合法 `endpoints + outbounds` → 正常保留。

### 正常基线（修复前也通过）

- 动态模板中 `route.final`、规则 `outbound`、DNS `detour`、`http_clients.detour` 对旧节点 `old-node` 的引用均被重映射到主选择器 `📦 sing-box`，主选择器挂 provider `subA`。
- 完整配置 `endpoints:[wireguard] + outbounds:[direct]` 正常返回。

## 3. 本轮修复

仅修改 `E:\1\github\harmony\Demo\entry\src\main\ets\common\Subscriptions.ets`；ClashAPI、OpenVPN 等文件本轮未改。

### 3.1 新增四个校验辅助函数

最终文件位置：`Subscriptions.ets:70-109`。

- `objectField(value, label)`（第 70 行）：`undefined` 保持可选语义返回 `undefined`；一旦字段存在但为 `null`、数组或非对象，抛出 `<label> 必须是 JSON 对象`。
- `arrayField(parent, key, label)`（第 81 行）：字段缺失返回 `[]`，保持旧模板缺省字段兼容；字段为 `null` 或非数组抛 `<label> 必须是数组`。
- `objectItems(items, label)`（第 92 行）：逐项要求为 JSON 对象，坏条目抛 `<label>[i] 必须是 JSON 对象`；不再让 `as` 强转蒙混过关。
- `checkStringField(obj, key, label)`（第 104 行）：字段可缺省；若存在但不是字符串，抛 `<label> 必须是字符串`。

统一错误格式为中文可读文本，字段路径直接给出 `route.rules[0].outbound`、`dns.servers[0].detour` 等位置。

### 3.2 `buildSubscriptionConfig()` 动态模板校验

函数最终位于 `Subscriptions.ets:392`。

- 顶部统一解析并持有：`outbounds`、`routeObj`、`rules`、`dnsObj`、`dnsServers`、`clients`。
  - `outbounds`：`arrayField(cfg, 'outbounds', ...)` 校验容器后继续交给既有 `asRecords()` 过滤非对象成员；缺失仍等价空数组，保留“无组时创建带 provider 的 PROXY”的历史兜底。
  - `route` / `dns`：缺失合法；`null`、标量、数组报错。
  - `route.rules` / `dns.servers` / `http_clients`：必须是对象数组，成员非对象报错。
  - `route.final`、每条 `route.rules[i].outbound`、`dns.servers[i].detour`、`http_clients[i].detour`：存在时必须是字符串。
- 早期引用计数和后期 `fixRef()` 重映射共用同一批已校验对象，删除重复的 `cfg['route'] as Record`、`(route['rules'] as Object[])`、`(servers[i] as Record)` 等裸强转路径，避免只修前半段、后半段仍崩。
- 最终分组闸门改用 `arrayField(o, 'providers', ...)`；分组 `providers` 为字符串/对象/null 时给出可读错误，不再用字符串长度绕过空组检查。

边界语义：没有 `route`、`dns`、`http_clients` 的模板仍可工作；字段存在但类型错误才拒绝。`dns.servers` 等缺失时仍视为空列表。

### 3.3 `buildStaticSubscriptionConfig()` 静态模板校验

函数最终位于 `Subscriptions.ets:1446`。

- 模板 `outbounds` 改为 `objectItems(arrayField(cfg, 'outbounds', ...))`：非数组与数组内非对象均给出可读错误。
- 原本手动遍历 `o['outbounds']` 并 `arr[j].toString()` 的代码改为复用 `membersOf(o)`：`outbounds` 非数组或缺失返回空；`null`/`undefined` 成员被跳过；数字等标量转为字符串后继续走既有白名单过滤（`DIRECT`、`❌ REJECT-DROP`、`GLOBAL`、`autoTag`、`📦*`、含“自动”等）。因此探针输入 `[null, "DIRECT", 5]` 最终输出组 `outbounds: ["DIRECT"]`。
- 节点去重、保留 `DIRECT`、删除 `providers` 字段、自动测速组创建等逻辑未改。

### 3.4 `completeSubscriptionConfig()` 完整配置成员校验

函数最终位于 `Subscriptions.ets:1565`。

- `endpoints`、`outbounds` 改为 `objectItems(arrayField(...))`：缺失仍为 `[]`；非数组仍报原“必须是数组”；容器内 `null`、数字、字符串、数组等成员报 `<字段>[i] 必须是 JSON 对象`。
- “端点与出站总数至少一个”的原闸门保留。

## 4. 修复后验证

### 4.1 新增第五轮探针

文件：`E:\1\github\tools\audit-subscription-templates.cjs`，147 行，未跟踪。使用 `tools/tailscale-test-support.cjs` 的 `compiled()` 对真实 `.ets` 执行 `ts.transpileModule`，在 Node `vm` 中 mock `@kit.NetworkKit`、`@kit.CoreFileKit`、`@kit.ArkTS` 后调用导出函数。

结果：**31 项全部 OK，failed=0，exit=0**。主要断言：

- 合法动态模板：`route.final`、规则 `outbound`、DNS `detour`、`http_clients.detour` 旧节点均重映射为 `📦 sing-box`；主组 `outbounds: []`、`providers: ["subA"]`，provider path `/data/providers/subA.nodes.json`。
- `route` / `dns` 的 `null`、字符串、数字、数组均抛中文 `必须是 JSON 对象`。
- `route.rules`、`dns.servers`、`http_clients` 非数组抛 `必须是数组`；成员 `null`/数字抛 `... [i] 必须是 JSON 对象`。
- `outbounds` 为 `null`/字符串/对象抛 `订阅配置模板的 outbounds 必须是数组`。
- `route.final`、`outbound`、`detour` 数值/布尔等非字符串引用抛对应 `必须是字符串`。
- 分组 `providers: "oops"` 抛 `订阅配置里的分组「🧭 分流」providers 必须是数组`。
- 静态模板 `outbounds` 非数组、成员 `null` 均给可读错误；组成员 `[null, "DIRECT", 5]` 清洗后只剩 `["DIRECT"]`。
- 完整配置 `outbounds:[null]`、`endpoints:[7]` 抛对应成员错误；合法配置原样保留。

### 4.2 既有探针与单测回归（均来自实际运行）

| 检查 | 实际结果 | exit |
| --- | --- | --- |
| `tools/audit-subscriptions.cjs`（第四轮既有 20 项） | 20/20 OK，包含坏账本/坏模板/用量解析/静态去重/动态默认模板/provider 接线 | 0 |
| `tools/audit-clashapi.cjs` | `parseDelayResponse` 10/10 + `parseProxies` 3 项 OK | 0 |
| `tools/audit-ovpn-import.cjs` | 11/11 OK | 0 |
| `node --test tools/test-harmony-audit.cjs` | 17 tests / 17 pass / 0 fail / 0 skipped，duration 1778.9945 ms | 0 |

说明：仅运行了上述探针与仓库单测；其他未跟踪的旧探针未在本轮重新执行，不能记作第五轮通过证据。

## 5. 构建与发布门禁

### 5.1 真实 HarmonyOS 构建

命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File E:\1\github\harmony\Demo\build.ps1`  
日志：`E:\1\文档\fifth-round-build.log`（514 行）

实际结果：

- `CompileArkTS... after 5 s 227 ms`
- `PackageHap... after 1 s 25 ms`
- **`BUILD SUCCESSFUL in 11 s 910 ms`**，脚本统计 `entry-default-unsigned.hap 149,493 KB`，`buildExit=0`。
- 编译仍有项目既有的 ArkTS 警告（例如 `VpnState.ets`、`Index.ets` 的 `Function may throw exceptions`、`getContext has been deprecated`）以及 `No signingConfigs profile is configured` 跳过签名。构建成功不等于零警告。

### 5.2 新产物核对

路径：`E:\1\github\harmony\Demo\entry\build\default\outputs\default\entry-default-unsigned.hap`

- 文件大小：153,080,356 bytes（146.0 MB）；脚本显示 149,493 KB；mtime `2026-12-18 12:55:41`。
- SHA256：`11B4EF97850A2E6AC61F32340D3CD2D7D68620CD48E64067D637407B54E5D592`
- ZIP entries：310
- `ets/modules.abc`：1,604,728 bytes，SHA256 `7DC3C7AF0124FC1B7A807365890546EBA49CF064F18A241125F66F3F0CB87425`（相对第四轮发生变化）
- `libs/arm64-v8a/libentry.so`：73,202,984 bytes，SHA256 `4EB80D0B6D1CAD0C53E183F6AB4FCBD072BB8D46453554606A3BE82749B9EE5A`（未变）
- `resources/rawfile/config.json`：15,290 bytes，SHA256 `2525280978862F255A15B5064EF0DA5ACB89A82EF0474D3C84F768E0114B7468`（未变）
- `ets/sourceMaps.map`：772,082 bytes，SHA256 `3BB25D3FF12B55B82455DEE4B4895AC85BA0908E065C592DEC16C4B8DF2E4BE8`（确在包内）。

### 5.3 自检差异与严格门禁

- `build.ps1` 内置自检调用 `verify-release.ps1` 时传入 `-AllowUnsigned -AllowDebug`，因此日志显示 `[OK] 无 ... sourceMaps.map`、`[OK] 未签名（允许）`、`结果: PASS（0 项警告）`。这是宽容的 debug 自检，不能当作发布级通过。
- 对同一个新 HAP 独立运行严格检查：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File E:\1\github\tools\verify-release.ps1 -Hap <新HAP> -ExpectKernel auto`
  - `[OK]` 必需条目齐全、双内核包、配置净化、敏感串、HTTPS 策略。
  - `[FAIL] 包内残留调试/诊断产物: ets/sourceMaps.map`
  - `[FAIL] 这是 debug 构建（debug=True, buildMode=debug）`
  - `[WARN] 未签名，需要使用者自己签（DevEco 自动签名 / AGC）`
  - **结果：FAIL（2 项失败, 1 项警告），verifyExit=1**。
- 结论：本轮新 HAP 可用于证明源码通过 ArkTS 编译与打包，但不是 release 成品，不可直接上架或当作已签名安装包。未生成新 signed HAP，未改签名配置，未替换 `E:\1\dist` 下原包。
- 原始基线 `E:\1\dist\HarmonyOS-sing-box-1.1.1-dual-signed.hap`：152,636,059 bytes，mtime `2026-12-17 01:31:49`，未修改。

## 6. Git 状态与归属

- HEAD：`c1ff31b`；工作区为多轮累计未提交修改。
- 本轮源码仅改 `Subscriptions.ets`，文件行数由 1552 变为 1603（净 +51 行，实际行数来自工具统计；精确逐行增删本轮工具未提供独立统计）。
- 本轮新增未跟踪探针 `tools/audit-subscription-templates.cjs` 147 行。
- 相对 HEAD 的累计 `git diff --numstat`（**包含前几轮，不是第五轮单独改动**）：
  - `ClashApi.ets`：+73 / -22（本轮未改）
  - `OvpnImport.ets`：+16 / -8（本轮未改）
  - `Subscriptions.ets`：+233 / -67（累计修改，含本轮）
- 未提交、未打 tag；原签名 dist 包未改动。

## 7. 限制、未闭环与后续候选

1. **探针不是真机/ArkTS Runtime 验证**：第五轮探针把 `.ets` 经 TypeScript `transpileModule` 后在 Node `vm` 执行并 mock Host Kit，能验证函数逻辑与抛错文本，但不代表真实 ArkTS 运行时、UI 线程、进程状态或完整模块加载。
2. **无真机、模拟器、VPN 运行或 hilog**：未安装 HAP、未启动 VPN、未用 `sing-box check -c` 对探针生成的每份配置做内核级校验。因此只能确认“坏模板不再裸崩/被错误放行、合法模板生成结构符合既有断言”，不能证明内核接受所有合法输出。
3. **调用方错误展示未闭环**：本轮只保证模板生成函数对坏结构抛中文 `Error`；`Index.ets` 中订阅新增/更新/重建调用点如何 catch、是否保留原配置、UI 如何展示这些新错误，本轮未重新逐点审计。
4. **校验策略有有意差异**：动态 `outbounds` 数组仍沿用既有 `asRecords()`“过滤非对象成员”的策略；静态模板与完整配置则对非对象成员直接拒绝。原因是动态路径需保持历史容错与兜底建组，而完整配置/静态模板属于明确结构契约。该差异已由探针固化，后续如要统一从严需单独评估兼容性。
5. **未覆盖候选**：`buildStaticSubscriptionConfig()` 直接接收的 `nodes` 参数仍假定每项有可调用 `.toString()` 的 `tag`（约 1493 行）；正常 `renderSubscriptionConfig()` 官方路径的节点来自 `parseNodeLinks()`，是否可能产出缺 `tag` 节点、以及是否有其他直接调用方传入裸数据，尚未证明可达，列为后续候选，不在本轮盲改。
6. 订阅 base64/畸形 percent 编码、真实网络响应头、`fetchSubscriptionUsage` 网络错误、`TailscaleTerminalView`、C++ JSON 所有权/`network_info`、Go 内核等仍不在第五轮闭环范围。
7. `devecocli check lint` 已知损坏恒报 0 文件，不能作为 linter 通过证据；本轮未运行 `arkts_check`。真实编译通过但存在既有 ArkTS 警告，不能宣称“零警告”。

## 8. 结论

第五轮把订阅模板生成的三类坏结构问题从“裸 `TypeError` 或静默生成畸形配置”收敛为带字段路径的中文可读错误，同时保留合法模板、缺省可选字段、旧引用重映射、provider 接线与节点去重行为。新增 31 项探针、既有 20+10+3+11+17 项回归与实际 HarmonyOS 构建均通过。发布门禁仍因 debug 构建、`ets/sourceMaps.map` 残留与未签名失败，不能把本轮 unsigned debug HAP 当作发布成品。

---

# HarmonyOS sing-box 1.1.1 深度审计 · 第六轮

- 日期：2026-12-18
- 仓库：`E:\1\github`，HEAD `c1ff31b`
- 工程：`E:\1\github\harmony\Demo`
- 原始签名基线：`E:\1\dist\HarmonyOS-sing-box-1.1.1-dual-signed.hap`（本轮未改动、未重签、未替换）
- 本轮聚焦：订阅节点解析与静态节点出站生成（`entry/src/main/ets/common/Subscriptions.ets`）
- 关联审计：`entry/src/main/ets/pages/Index.ets` 的订阅更新事务仅完成代码核查，未在本轮修改

## 1. 结论摘要

本轮在节点解析链路上确认并修复 5 类可复现缺陷，集中在“坏节点应被隔离，而不是污染整份配置；好节点也不应被误杀”两类边界。

- 新增行为探针 `tools/audit-subscription-nodes.cjs`，共 12 个用例。修复前基线：**9 个 FAIL、exit=1**；其中 1 个输入（`[IPv6地址已脱敏]junk`）虽显示通过，是因为当时所有 `::` 开头的合法 IPv6 都被错误拒绝，并非畸形输入被正确识别。
- 修复后：**12/12 OK，exit=0**。
- 既有回归全部通过：订阅探针 20/20、模板探针 31/31、Clash API 10 项 delay + 3 项 proxies、OpenVPN 11/11、仓库单测 17/17。
- HarmonyOS 构建成功：`BUILD SUCCESSFUL in 12 s 354 ms`，`buildExit=0`。
- 新 unsigned HAP：153,085,484 bytes，SHA256 `C0A11E792BA3B6848F208C85B3B68440C83E1BF86BB02F9607974ED7D08428A5`。
- 严格 `verify-release.ps1` 仍 **FAIL（2 项失败、1 项警告）**：debug 构建、残留 `ets/sourceMaps.map`、未签名。因此该 HAP 仅证明源码可编译打包，**不是发布级成品**。

## 2. 审计方法与证据边界

- 用真实工程源码、行为探针和本机构建交叉验证；每个修复点先记录修复前输出，再改源码，再重跑同一探针。
- 探针通过 `tailscale-test-support.cjs` 的 `compiled()` 使用本机 ArkTS TypeScript（`ts.transpileModule`）转译 `.ets`，在 Node vm 中 mock `@kit.NetworkKit` / `@kit.CoreFileKit` / `@kit.ArkTS` 后执行。
- 这属于逻辑层行为验证，不代表 HarmonyOS ArkTS Runtime、真机 VPN、`hilog` 或 Go 内核实际运行验证。
- 本机没有用 `sing-box check -c` 对生成配置做内核级校验；关于非法 outbound 字段会导致内核拒绝配置的判断来自现有代码注释与协议配置模型，本轮未做内核实跑证明。
- `devecocli check lint` 在本机已知损坏（恒报 `Files checked: 0`），不能作为通过证据；本会话未运行独立 `arkts_check`。构建成功也不等于编译器零警告，日志仍有 `getContext` deprecated、跳过签名等告警。

## 3. 发现、基线证据与修复

### R6-01 JSON 节点 `type`/`tag` 校验不足

**修复前实测**

- `{"outbounds":[{"tag":"bad"},{"type":7,"tag":"num"},{"type":"   ","tag":"blank"},{"type":"vless","tag":"good",...}]}` 返回 `["bad","num","blank","good"]`。
- 缺失 `type`、数字 `type`、纯空白 `type` 都被当成节点保留；纯空白 `tag` 也被保留且未裁剪。后续静态构建会把这些对象写入 `outbounds`，产生缺字段出站或空白 tag。

**修复**

- `parseNodeLinks()`（`Subscriptions.ets:987`，JSON 分支 `1010–1025`）：
  - `type` 必须是字符串；非字符串或裁剪后为空则跳过；
  - `tag` 转为字符串并 `trim()`，空则跳过；
  - 通过后把规范化值写回节点对象。

**修复后**：坏节点被跳过，仅返回 `good`，`ok` 的空白被裁剪。

### R6-02 VLESS UUID 未校验

**修复前实测**

- `vless://[节点标识已脱敏]` 与 `vless://[节点标识已脱敏]` 均被解析为 VLESS 节点（返回 2 个），任意垃圾字符串直接进入 `uuid` 字段。

**修复**

- 新增 `isValidUuid()`（`Subscriptions.ets:1161`）：接受标准 `8-4-4-4-12` 与 32 位纯十六进制两种形式，大小写不敏感；其他形式拒绝。
- `parseVlessLink()`（`1277` 起）：UUID 经 `safeDecode()`（行 `1290`），并用 `isValidUuid(uuid)` 校验（行 `1296`）。

**修复后**：标准 UUID、32 位无连字符 UUID 均保留；两个垃圾 UUID 输入均返回 0 个节点。

**限制**：带花括号或 `urn:uuid:` 前缀等非主流文本形式会被拒绝；未用真实 sing-box 验证其全部 UUID 解析兼容面。

### R6-03 IPv6 方括号解析与合法压缩 IPv6 被误杀

**修复前实测**

- `vless://[节点标识已脱敏]`（未闭合方括号）被接受为 1 个节点，主机名残留 `[[IPv6地址已脱敏]`。
- `vless://[节点标识已脱敏]` 显示 0 个节点，但这是全局 IPv6 拒绝造成的假阴性。
- 合法的 `vless://[节点标识已脱敏]` 与无端口形式 `@[IPv6地址已脱敏]#v6` 均返回空数组；根因是 `isValidServer()` 用 `server.startsWith(':')` 一刀切，误杀 `[IPv6地址已脱敏]` 这类压缩 IPv6。

**修复**

- `splitHostPort()`（`1089`）：
  - `[` 后找不到合法 `]` 直接返回空 host，由 `isValidServer()` 拒绝；
  - `]` 后只允许空串或 `:端口`，`[IPv6地址已脱敏]junk` 与 `[IPv6地址已脱敏]:` 等畸形尾缀拒绝；
  - 方括号内主机正常剥离后进入统一校验。
- `isValidServer()`（`1216`）：仅当以单个 `:` 开头且第二字符不是 `:` 时拒绝，从而保留 `[IPv6地址已脱敏]` 等合法压缩 IPv6，同时继续拒绝 `:443`。

**修复后**

- 未闭合方括号、`]` 后垃圾均返回 0 个节点，且这次是主机结构校验生效。
- `[IPv6地址已脱敏]:8443` → server `[IPv6地址已脱敏]`、port `8443`；`[IPv6地址已脱敏]` → server `[IPv6地址已脱敏]`、默认 port `443`。

### R6-04 端口宽容解析与主机非法定界符

**修复前实测**

- `a.example.com:8443abc` 被 `Number.parseInt` 部分解析为端口 `8443`。
- `a.example.com/path:443` 被接受，主机字段携带 `/path`，随后写入配置成为非法地址。

**修复**

- 新增 `parsePortStrict()`（`Subscriptions.ets:1147`）：整段必须是十进制数字，否则返回 `NaN`；`splitHostPort()` 的方括号与非方括号端口分支均改走该函数。
- 非法端口继续沿用既有策略回退默认端口（VLESS/Trojan 443、SS 8388），不让单个坏节点产生越界/畸形端口。
- `isValidServer()`（`1233–1237`）拒绝 `/ ? # @ \ [ ]`：IPv6 方括号已在拆分阶段剥离，正常 DNS/IP 主机不应包含 URL 定界符。

**修复后**

- `a.example.com:8443abc` 不再得到 8443，按策略回退默认 443。
- `a.example.com/path:443` 返回 0 个节点。

**限制**：该策略会把“端口写坏”的节点保留为默认端口节点，可能仍不可连接，但避免坏端口进入整份配置；是否需要直接丢弃该节点应在产品策略层决定。

### R6-05 静态节点缺 `tag` 时抛未包装 `TypeError`

**修复前实测**

- 直接调用 `buildStaticSubscriptionConfig(template, [{type:'vless', server:...}, {type:'vless', tag:null,...}])` 抛 `Cannot read properties of undefined (reading 'toString')`。

**修复**

- `buildStaticSubscriptionConfig()`（`1516` 起）节点 tag 处理（行 `1563`）：兼容 `undefined`/`null`，先转字符串并 `trim()`，为空则回退 `节点<序号>`，再进入原有去重与 `used` 占位逻辑。

**修复后**：两个缺/空 tag 节点生成 `节点1`、`节点2`，不再抛异常。

**限制**：生产节点流通常经 `parseNodeLinks()` 过滤掉空 tag，因此本项主要保护导出函数的直接调用方/未来复用，不宣称已在真实 UI 流程触发崩溃。

## 4. 探针与回归结果

| 项目 | 命令/脚本 | 结果 |
|---|---|---|
| 本轮新探针（修复前） | `tools/audit-subscription-nodes.cjs` | 12 项中 9 FAIL，exit=1 |
| 本轮新探针（修复后） | 同上 | 12/12 OK，exit=0 |
| 既有订阅探针 | `tools/audit-subscriptions.cjs` | 20/20 OK，exit=0 |
| 既有模板探针 | `tools/audit-subscription-templates.cjs` | 31/31 OK，exit=0 |
| Clash API 探针 | `tools/audit-clashapi.cjs` | delay 10/10 + parseProxies 3 项 OK，exit=0 |
| OpenVPN 探针 | `tools/audit-ovpn-import.cjs` | 11/11 OK，exit=0 |
| 仓库单测 | `node --test tools/test-harmony-audit.cjs` | tests 17 / pass 17 / fail 0，exit=0 |

其他未跟踪旧探针（如 async/config-leak/kernelconfig/scan）本轮未运行，不能宣称通过。

## 5. 构建与产物

- 构建命令：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File E:\1\github\harmony\Demo\build.ps1`
- 日志：`E:\1\文档\sixth-round-build.log`（58,628 bytes）
- 结果：`BUILD SUCCESSFUL in 12 s 354 ms`，`buildExit=0`；脚本自检 PASS（其内置 verify 使用 `-AllowUnsigned -AllowDebug` 宽容模式）。
- 新产物：`E:\1\github\harmony\Demo\entry\build\default\outputs\default\entry-default-unsigned.hap`
  - 153,085,484 bytes（146.0 MB），mtime `2026-12-18 13:08:38`
  - SHA256：`C0A11E792BA3B6848F208C85B3B68440C83E1BF86BB02F9607974ED7D08428A5`
  - ZIP entries：310
  - `ets/modules.abc`：1,607,372 bytes，SHA256 `1D7B4354F330B8AA1322EA5D66687A037BC2CDE92B30407E0AAC8E3D67DD633E`
  - `libs/arm64-v8a/libentry.so`：73,202,984 bytes，SHA256 `4EB80D0B6D1CAD0C53E183F6AB4FCBD072BB8D46453554606A3BE82749B9EE5A`
  - `resources/rawfile/config.json`：15,290 bytes，SHA256 `2525280978862F255A15B5064EF0DA5ACB89A82EF0474D3C84F768E0114B7468`
  - `ets/sourceMaps.map`：774,566 bytes，SHA256 `75F4035F386AFA40173231DBF2D86DE36F69796BB39DEE7A1847AAE1720D52C2`

### 严格发布门禁（独立执行，不带 Allow 参数）

命令：`E:\1\github\tools\verify-release.ps1 -Hap <新HAP> -ExpectKernel auto`

- `[OK]` 必需条目齐全
- `[OK]` 双内核包条目
- `[FAIL]` 包内残留调试/诊断产物：`ets/sourceMaps.map`
- `[FAIL]` 这是 debug 构建（`debug=True, buildMode=debug`）
- `[OK]` `config.json` / `vpn-config.json` 已净化，无敏感串，HTTPS 策略通过
- `[WARN]` 未签名，需要使用者自己签
- **结果：FAIL（2 项失败, 1 项警告），verifyExit=1**

结论：新 HAP 仅用于证明 ArkTS 源码通过编译打包，不可上架、不可作为签名安装包交付。原始 `HarmonyOS-sing-box-1.1.1-dual-signed.hap` 保持 152,636,059 bytes、mtime `2026-12-17 01:31:49`、SHA256 `E033B34F30DF83C9FFA1B9B5373CA81FA69ED25C9B6BF6A44E5BF58FC2F7DD99`，未改动。

## 6. 变更归属

- 本轮修改文件：`E:\1\github\harmony\Demo\entry\src\main\ets\common\Subscriptions.ets`（1603 行 → 1674 行）。工具未提供本轮单独的增删行数；相对 HEAD 的累计 `git diff --numstat` 为 `316 79`（含前几轮修改，不能全部归到第六轮）。
- 新增探针：`E:\1\github\tools\audit-subscription-nodes.cjs`，未跟踪。
- 未修改 `Index.ets`、`ClashApi.ets`、`OvpnImport.ets`、构建配置、签名配置及原始 dist 包。
- 前五轮报告保持存在且未被覆盖。本轮报告为独立文件。

## 7. 未闭环与后续候选

1. **Index.ets 更新事务（本轮只读未改）**：`updateSubscription()` 在判断 `providerOnly` 前无条件调用 `renderSubscriptionConfig()`，即使最终只更新 provider、不重写 config，也可能因模板渲染错误阻断更新；同时 config/provider/账本多文件写入失败时没有跨文件回滚。
2. **原子写回退窗口**：`writeTextAtomic()` 在 rename 覆盖失败时先 `unlinkSync(path)` 再重试 rename；若第二次 rename 仍失败，旧文件已删除、新内容留在 `.tmp`，存在丢失窗口。固定 `.tmp` 名也未做并发防撞设计。
3. **provider 文件碰撞**：`sanitizeTag()` 会替换非法字符并把长 tag 截到 60 字符，不同订阅名可能映射到同一 provider 文件/标签；本轮未重构标识生成或做迁移。
4. **自动更新 interval 解析**：`autoUpdateDueSubs()` 用 `parseInt(s.interval, 10)`，对 `24abc`、小数、超大/负数等旧账本脏值没有按 `normalizeInterval()` 同等级严格约束。
5. **新增订阅验证层次**：`doAddSubscription()` 只有生成后 `JSON.parse(text)` 语法自检；虽底层模板构建已在第五轮结构化校验，仍值得核对 UI 保存边界是否还有其他旁路。
6. **前端可观测性**：`rebuildSubscriptionConfigs()` 与若干 `saveSubscriptions` / `saveUiSettings` 空 catch 仍会静默吞错，缺少日志或用户提示。
7. **下载边界**：`downloadSubscription()` 的 8MB 限制按字符串长度而非 UTF-8 字节数；HTML 嗅探只覆盖少数开头模式，仍可能有非预期内容落盘，需要结合 local provider 解析行为进一步设计白名单/内容校验。
8. **节点格式兼容面**：UUID 严格校验可能拒绝少数非主流合法写法；未在真实 sing-box 二进制上批量验证真实机场链接兼容性。
9. **验证环境限制**：无真机/模拟器、无 VPN 运行、无 hilog、无内核 check；未跑 `arkts_check`，独立 lint 能力当前不可用。
10. **历史范围**：Go 内核、C++ JSON 所有权/network_info、`TailscaleTerminalView` 等不在本轮闭环范围。

## 8. 最终判定

第六轮在节点解析与静态配置生成边界上取得了可复现、可回归的修复结果，且未破坏既有订阅/模板/Clash API/OpenVPN 行为。但严格发布门禁仍失败，缺少真机与内核级验证，因此当前状态应描述为：**源码逻辑加固与编译通过，非发布就绪成品**。

---

# sing-box HarmonyOS 客户端深度审计 · 第七轮

- 工程根：`E:\1\github\harmony\Demo`
- 基线 HEAD：`c1ff31b`
- SDK：compileSdkVersion / compatibleSdkVersion / targetSdkVersion = 26.0.1 / 26.0.0 / 26.0.0
- bundleName：`com.singuedene.singbox`（未改动）；versionCode 1000011 / versionName 1.1.1；signingConfigs 为空（未改动）
- 原始双签名 HAP：`E:\1\dist\HarmonyOS-sing-box-1.1.1-dual-signed.hap`
  - 本轮复核：大小 152,636,059；mtime 2026-12-17 01:31:49；SHA256 `E033B34F30DF83C9FFA1B9B5373CA81FA69ED25C9B6BF6A44E5BF58FC2F7DD99`，与基线一致，未被修改、重签或替换。
- 本轮未覆盖或修改任何前五轮与第六轮报告。

## 一、第七轮修复清单

### 1. `Subscriptions.ets`：`writeTextAtomic()` 并发撞名与失败丢旧文件

旧实现固定使用 `<path>.tmp`，并发保存会互相截断；rename 覆盖失败后先 `unlinkSync(path)` 删除旧文件再二次 rename，二次失败旧数据永久丢失；写失败也没有清理半截临时文件。

修复后：
- 临时文件与备份改为唯一名（`Date.now()` + 模块级自增 `atomicWriteSeq`），避免并发共用同一 `.tmp`。
- 写临时文件失败时在 finally 关闭句柄后清理半截临时文件，旧目标原样保留。
- 直接 `renameSync(tmp, path)` 成功即返回，不留残留。
- 首次 rename 失败时把旧文件改名为备份，再让新文件就位；第二次 rename 失败则把备份恢复回原路径并清理临时文件，异常继续上抛；新文件就位后清理备份。恢复也失败时备份保留而不被删除，保证旧数据不丢。

### 2. `Subscriptions.ets`：`normalizeInterval()` 严格解析并导出

旧实现内部使用宽容 `parseInt`（`24abc` → 24、`24hh` → 24、`0x10h` → 16、`1.5h` → 1），且是未接入生产路径的私有死代码；`Index.ets` 的 `autoUpdateDueSubs()` 另有一套独立 `parseInt`，两处口径不一致。

修复后：
- `normalizeInterval()` 改为导出的严格解析：`trim` 后要求末尾为 `h/H`，前面必须是纯 ASCII 十进制数字；空串与 `24hh`、`1.5h`、`0x10h`、`24abc` 等脏值回退 `24h`；`0h` 抬到最小 `1h`；超过一年上限（8760h）钳到 `8760h`。
- `Index.ets` 导入并复用 `normalizeInterval(s.interval)`，删除本地 `Number.parseInt` 分支，自动更新到期判断与账本口径统一。

### 3. `Subscriptions.ets`：Trojan `allowInsecure` 大小写不敏感

`parseTrojanLink` 原先仅接受小写 `allowInsecure=true` 或 `'1'`，机场常见 `True`/`TRUE` 会失效。修复后值先 `trim().toLowerCase()` 再比较，与 VLESS 分支一致。

### 4. `Index.ets`：`updateSubscription()` 先判定 providerOnly 再渲染模板

旧顺序无条件先调用 `renderSubscriptionConfig()`，纯 provider 热更新（nodes 模式、非官方内核且配置存在）也会被模板渲染错误阻断。修复后先计算 `providerOnly`，仅在非纯 provider 热更新时才渲染并写入配置，随后写 provider、替换内存账本并持久化。

## 二、验证记录

### 新增独立探针 `E:\1\github\tools\audit-subscription-edge.cjs`

| 指标 | 修复前基线 | 修复后 |
| --- | --- | --- |
| 用例总数 | 17 | 17 |
| OK | 1 | 17 |
| FAIL | 16 | 0 |
| exit code | 1 | 0 |

修复前关键失败证据：
- 间隔 10 项全部因 `normalizeInterval` 未导出（`mod.normalizeInterval is not a function`）失败；Trojan 大小写 2 项返回 `undefined`（未命中 `insecure: true`）。
- `atomic(替换失败时旧文件保留且清理临时文件)`：注入 rename 失败后 `exists=false, content=null`，旧文件被删且残留 `.tmp`——复现真实数据丢失路径。
- `atomic(写临时文件失败时旧文件保留且清理临时文件)`：旧文件内容保留但残留 `atomic-a.nodes.json.tmp`。
- `index(providerOnly 判断先于模板渲染)` 与 `index(自动更新间隔统一走 normalizeInterval)` 2 项源码顺序/接入检查失败。

修复后 17/17 通过，包括 10 项间隔规范化、2 项 Trojan 大小写、3 项原子写（正常替换、替换失败保旧、写失败保旧且清理）与 2 项 `Index.ets` 结构接入检查。其中 `index(providerOnly 判断先于模板渲染)` 为源码顺序静态检查，不是组件运行时行为验证。

### 全量回归（修复后）

- 新探针 `audit-subscription-edge.cjs`：17/17，exit=0
- 第六轮探针 `audit-subscription-nodes.cjs`：12/12，exit=0
- `audit-subscriptions.cjs`：20/20，exit=0
- `audit-subscription-templates.cjs`：31/31，exit=0
- `audit-clashapi.cjs`、`audit-ovpn-import.cjs`：通过，exit=0
- `node --test test-harmony-audit.cjs`：17 pass / 0 fail，exit=0

探针均通过 Node `ts.transpileModule` 静态转译 + 模拟 ArkTS Kit 运行，属于逻辑层验证，不等同真机运行、hilog 抓取、VPN 授权、sing-box `check` 或真实订阅下载验证。

## 三、构建与发布门禁（如实记录）

- 构建命令：`powershell -NoProfile -ExecutionPolicy Bypass -File E:\1\github\harmony\Demo\build.ps1`
- 构建结果：`BUILD SUCCESSFUL in 16 s 473 ms`，exit=0；日志保存至 `E:\1\文档\seventh-round-build.log`。
- 构建过程输出 ArkTS 静态告警（`Function may throw exceptions. Special handling is required.` 以及 `'getContext' has been deprecated.`）与未配置 signingConfigs 跳过签名的提示，未阻断构建。
- 产物：`E:\1\github\harmony\Demo\entry\build\default\outputs\default\entry-default-unsigned.hap`
  - 大小 153,088,349 字节，mtime 2026-12-18 13:34:22
  - SHA256 `34AE880F2A507D864C8A95E19A39A97E0D07C0D268D504153EF0A671AB77371F`
- `build.ps1` 末尾内置的 `verify-release.ps1` 对本次 unsigned HAP 给出 `PASS（0 项警告）`：必需条目齐全、双内核 .so、无 sourceMaps.map、config.json 与 vpn-config.json 已净化、未命中敏感串、仅允许回环明文；该结果为未签名构建产物且在本次真实构建后执行。
- 严格独立发布门禁 `verify-release.ps1` 未作为签名发布包通过；本轮构建产物为 unsigned，不是发布成品。原始双签名 HAP 保持未改动。

## 四、未闭环与局限

1. **`vless://` / `trojan://` query 参数 key 大小写敏感仍未修复**：`queryMap()` 以原样 key 入 Map，机场若传 `TYPE=WS`、`SNI=`、`ALLOWINSECURE=1` 等大写参数仍会识别失败；本轮只修复了 Trojan `allowInsecure` 的值大小写，未对参数名做归一，留待下一轮。
2. **`updateSubscription()` 多文件无跨文件事务回滚**：provider、配置与账本三步写盘仍是先 provider 后账本，中途失败可能留下不一致；防重入 key 仍为 `name|url`；`saveSubscriptions` 空 catch 静默吞错问题仍在。
3. **provider 文件/tag 碰撞**：`sanitizeTag` 截断与字符替换后不同订阅可能映射到同一 `.nodes.json` 文件名，尚未引入唯一后缀或碰撞检测。
4. **`doAddSubscription()`** 仍仅做 `JSON.parse` 语法校验，缺少结构化节点解析校验；`ensureProviderFiles()` 补下载失败仅记录日志与 toast。
5. 下载 8MB 限制仍按字符串长度而非 UTF-8 字节；HTML 嗅探规则偏少。
6. Go 内核、C++ `network_info`、`TailscaleTerminalView` 未在本轮系统审计；无真机/hilog/sing-box `check` 实机验证。

## 五、本轮改动文件

- 源码：`E:\1\github\harmony\Demo\entry\src\main\ets\common\Subscriptions.ets`、`E:\1\github\harmony\Demo\entry\src\main\ets\pages\Index.ets`
- 探针：`E:\1\github\tools\audit-subscription-edge.cjs`
- 日志：`E:\1\文档\seventh-round-build.log`
- 本报告：`E:\1\文档\sing-box-1.1.1-深度审计-第七轮.md`

---

# sing-box HarmonyOS 客户端深度审计 · 第八轮

- 工程根：`E:\1\github\harmony\Demo`
- 基线 HEAD：`c1ff31b`
- SDK：compileSdkVersion / compatibleSdkVersion / targetSdkVersion = 26.0.1 / 26.0.0 / 26.0.0
- bundleName：`com.singuedene.singbox`（未改动）；versionCode 1000011 / versionName 1.1.1；signingConfigs 为空（未改动）
- 原始双签名 HAP：`E:\1\dist\HarmonyOS-sing-box-1.1.1-dual-signed.hap`
  - 本轮复核：大小 152,636,059；mtime 2026-12-17 01:31:49；SHA256 `E033B34F30DF83C9FFA1B9B5373CA81FA69ED25C9B6BF6A44E5BF58FC2F7DD99`，与基线一致，未被修改、重签或替换。
- 本轮未覆盖或修改任何前五轮、第六轮、第七轮报告。

## 一、第八轮深挖修复清单

### 1. `Subscriptions.ets`：`queryMap()` 参数名大小写不敏感 + 分隔符容错

上一轮遗留的 `vless://` / `trojan://` query 参数 **key** 大小写敏感缺陷已修复：
- `key` 统一 `trim` 后 `toLowerCase()` 写入 Map；机场常写 `TYPE=WS`、`SECURITY=TLS`、`SNI=`、`ALLOWINSECURE=1`、`SERVICENAME=` 等大写参数现在能正确识别。大小写变体的重复 key 由后出现者覆盖，行为可预期；值本身保留原样（host/path 不被错误小写）。
- 参数分隔符除 `&` 外兼容 `;`、Tab、换行、空格（部分面板粘贴出的链接如此），统一归一后再切分。
- VLESS / Trojan 的 `security`、`flow`、`type`、`serviceName`、`allowInsecure` 读取同步改为小写 key 与小写比对，修复此前统一小写后读取侧漏掉的大写 key。

### 2. `Subscriptions.ets`：8MB 下载上限改为按 UTF-8 字节数

`downloadSubscription()` 原用 `text.length`（UTF-16 码元数）判断 8MB 上限，中文/emoji 每个字符 UTF-8 占 3~4 字节，8M 个中文字符会实际落盘约 24MB。改为 `new util.TextEncoder().encodeInto(text).byteLength` 判断（`TaildropShareAbility.ets` 已有同款用法）。

### 3. `Subscriptions.ets`：`loadSubscriptions()` 的 interval 规范化

账本加载时把 `field(it, 'interval')` 交给严格 `normalizeInterval()`，避免 `24abc` 等脏值被读入内存后原样写回界面/用于到期判断。加载时对 `url` 做 `trim` 但**不丢弃**空 url 条目（保留用户数据，第八轮探针曾尝试丢弃，触发第六轮账本回归失败后已改回保留，见第五自纠）。

### 4. `Subscriptions.ets`：`sanitizeTag()` 碰撞消除

旧 `sanitizeTag()` 对超长标签截断到 60 字符、把 `/`、`:` 等危险字符统一替换为 `-`，不同原始标签会映射到同一个 provider 文件（`providers/<tag>.nodes.json`），导致两条订阅互相覆盖对方节点或删除一条时误删另一条的 provider。
修复：普通标签保持原样（兼容旧账本路径）；仅当发生字符替换或截断时追加 `~` + FNV-1a 32 位短哈希（8 位十六进制）后缀，并把截断长度改为 52 留足后缀空间，使 `x*52 + 'AAAA'` 与 `x*52 + 'BBBB'`、`a/b` 与 `a:b` 等不再碰撞。

### 5. `Index.ets`：`updateSubscription()` 防重入 key 与跨文件失败回滚

- 防重入 key 由 `name + '|' + url` 扩展为 `name + '|' + url + '|' + config`，避免同名订阅（旧账本脏数据）互相阻塞。
- 新增失败回滚：写配置/provider 前先把旧文件复制到带随机时间戳的 `.bak` 备份；若渲染、写配置、写 provider 或写账本任一步抛错，按逆序恢复 provider、配置旧内容（若原本不存在则删除新文件），并把内存 `subs` 数组对应条目回退为更新前对象；成功则清理备份。配置恢复不再依赖 `configWrote` 标志（即使 `writeTo` 中途抛错也按备份幂等恢复）。

### 6. `Index.ets`：`doAddSubscription()` 非官方内核补结构化节点校验

reF1nd 内核走 local provider 路径时，`renderSubscriptionConfig()` 只生成 provider 配置、不解析订阅原文，导致 HTML 错误页/乱码原文可能被当作成功订阅写入。现在在写盘前对 `mode !== 'full'` 且非官方内核的订阅内容调用 `parseNodeLinks(content)`，解析出 0 个节点则抛错阻断写入（官方内核已在 render 内校验）。注意这是 `Index.ets` 源码级接入，探针只做了静态字符串检查。

### 7. `Index.ets`：`shareConfigFile()` 导出写入校验

旧实现 `fs.writeSync(out.fd, content)` 后直接 toast“已导出到所选位置”，短写/部分写入会静默成功。现在记录 `writeSync` 返回的写入字符数并 `closeSync` 后与 `content.length` 比对，不等则抛错走失败提示。

## 二、探针与验证记录

### 新增独立探针 `E:\1\github\tools\audit-subscription-round8.cjs`

| 指标 | 修复前基线 | 修复后 |
| --- | --- | --- |
| 用例总数 | 17 | 17 |
| OK | 5 | 17 |
| FAIL | 12 | 0 |
| exit code | 1 | 0 |

修复前关键失败证据：
- 大写 `TYPE=WS/SECURITY=TLS/SNI/ALLOWINSECURE/FLOW` 的 VLESS 链接：`transport=null, insecure=null, server_name=null`，flow 丢失。
- 大写 `TYPE=GRPC/SERVICENAME/SNI/ALLOWINSECURE` 的 Trojan 链接：`transport=null, service=null`。
- `TYPE=ws` 后 `TYPE=grpc` 因 key 大小写不同并存，`ws` 先命中未覆盖。
- 分号分隔参数完全不识别（`tls=null, transport=null`）。
- `flow=XTLS-RPRX-VISION` 不被认可；`doAddSubscription` 无 `parseNodeLinks` 校验；`sanitizeTag` 截断/危险字符替换两种碰撞为 true（相同结果）；`loadSubscriptions` 把 `24abc` 原样带出。

另有 5 项在修复前即通过：`+` 不误转空格（保持原样）、非标准 flow 不写入配置、`updateSubscription` provider 在 config 之前写、以及第八轮探针里其他初版通过项。

修复后 17/17 通过。须如实说明：其中 `doAddSubscription 写盘前应有节点解析校验`、`updateSubscription` 防重入/回滚/顺序三项、`shareConfigFile` 写入校验均为**源码字符串静态检查**，不是组件运行时行为验证；其余节点解析、下载字节判断、sanitizeTag、loadSubscriptions 是转译后逻辑层行为验证。

### 全量回归（修复后，全部通过）

- 第八轮探针 `audit-subscription-round8.cjs`：17/17，exit=0
- 第七轮探针 `audit-subscription-edge.cjs`：17/17，exit=0
- 第六轮探针 `audit-subscription-nodes.cjs`：12/12，exit=0
- 订阅探针 `audit-subscriptions.cjs`：20/20，exit=0（中途一次 FAIL 见自纠）
- 模板探针 `audit-subscription-templates.cjs`：31/31，exit=0
- `audit-clashapi.cjs`：10/10 及 parseProxies 回归，exit=0
- `audit-ovpn-import.cjs`：11/11，exit=0
- `node --test test-harmony-audit.cjs`：17 pass / 0 fail，exit=0

ArkTS 离线检查 `arkts_check`：0 error，172 warning（均为历史已存在警告：Function may throw exceptions / deprecated API / 未签名模块提示等，非本轮引入错误）。修复过程中曾出现 `prevSub` 作用域未找到 3 个 error，已提到 `try` 外后复检 0 error。

### 自纠记录（重要）

- 第八轮探针初版曾把“空 url 订阅应在 loadSubscriptions 丢弃”作为断言。修复后运行 `audit-subscriptions.cjs` 时 2 项账本回归 FAIL（`Cannot read properties of undefined (reading 'usedTotal')`、`正常账本不重写` 返回 names=[]）。核实是旧探针账本夹具（既有行为）本就不含 url 字段，直接丢弃属于破坏性改动、会静默删除用户订阅；已撤回丢弃逻辑，保留空 url 条目，探针断言改为“账本条目保留不崩溃”，复跑全部通过。
- 第八轮探针早期清理代码误写 `fs.rmSync(os.tmpdir(), ...)` 被 Node EPERM 拒绝（系统临时目录本身未受影响），已删除该行，改为每个用例各自 `fs.mkdtempSync` 后精确清理。

## 三、构建与发布门禁（如实记录）

- 构建命令：`powershell -NoProfile -ExecutionPolicy Bypass -File E:\1\github\harmony\Demo\build.ps1`
- 构建结果：`BUILD SUCCESSFUL in 16 s 280 ms`，exit=0；日志保存至 `E:\1\文档\eighth-round-build.log`。
- 产物：`E:\1\github\harmony\Demo\entry\build\default\outputs\default\entry-default-unsigned.hap`
  - 大小 153,097,738 字节，mtime 2026-12-18 13:44:37
  - SHA256 `02FCB401EFF888B3A6D9C138F5ECE269641119F1E9B242AFFBB25DB32FD81314`
- `build.ps1` 末尾内置 `verify-release.ps1` 对本次 unsigned HAP 输出 `PASS（0 项警告）`（必需条目齐全、双内核 .so、无 sourceMaps.map、config.json/vpn-config.json 已净化、未命中敏感串、仅回环明文；未签名 allowed）。
- **该产物仍为 unsigned debug 构建，不是发布成品**；严格发布门禁不将其视为可通过签名的发布包。原始双签名 HAP 保持未改动（SHA256 复核一致）。

## 四、本轮改动文件

- 源码：`E:\1\github\harmony\Demo\entry\src\main\ets\common\Subscriptions.ets`
- 源码：`E:\1\github\harmony\Demo\entry\src\main\ets\pages\Index.ets`
- 新增探针：`E:\1\github\tools\audit-subscription-round8.cjs`
- 构建日志：`E:\1\文档\eighth-round-build.log`
- 本报告：`E:\1\文档\sing-box-1.1.1-深度审计-第八轮.md`

## 五、未闭环与局限

1. **`updateSubscription()` 回滚逻辑未经运行时注入验证**：`Index.ets` 是 ArkUI 组件，探针只做源码字符串静态检查（是否含回滚、key 含 config、顺序），未在真机/ArkUI 运行时注入写盘失败验证真实回滚路径。**`shareConfigFile()` 校验、`doAddSubscription()` 校验亦为静态检查。**
2. **`sanitizeTag()` 哈希后缀对既有账本的兼容**：旧版已写入超长/含危险字符标签的订阅，其 `providers/<旧tag>.nodes.json` 路径在升级后会被映射为新带 `~hash` 的名称，旧 provider 文件不会被新逻辑找到；`loadSubscriptions()` 重新 `sanitizeTag(rawTag)` 会生成新 tag，需一次显式“更新订阅”重新生成 provider（本条属于兼容性注意，未做迁移逻辑）。
3. **`updateSubscription()` 仍存在多文件非原子窗口**：备份+恢复为尽力而为回滚，若回滚自身也失败（磁盘满/权限）旧数据可能不一致，但备份文件保留、错误不掩盖。
4. **`saveSubscriptions` / `applySubUsage` / `markSubUpdated` 中的空 catch 仍会静默吞掉账本保存失败**（本轮未改动，留待下一轮）。
5. `ensureProviderFiles()` 补下载失败仅日志+toast；下载 HTML 嗅探规则仍偏少；`autoUpdateDueSubs()` 对空 url 订阅仍会尝试下载并失败 toast（保留原行为未额外过滤）。
6. Go 内核、C++ `network_info`、`TailscaleTerminalView` 未在本轮系统审计；无真机 / hilog / sing-box `check` 实机验证；全部探针为 Node 静态转译 + mock 运行，只证明逻辑层行为，不等同真实设备运行结果。

---

# sing-box HarmonyOS 客户端深度审计 · 第九轮

- 工程根：`E:\1\github\harmony\Demo`
- 基线 HEAD：`c1ff31b`
- SDK：compileSdkVersion / compatibleSdkVersion / targetSdkVersion = 26.0.1 / 26.0.0 / 26.0.0
- bundleName：`com.singuedene.singbox`（未改动）；versionCode 1000011 / versionName 1.1.1；signingConfigs 为空（未改动）
- 原始双签名 HAP：`E:\1\dist\HarmonyOS-sing-box-1.1.1-dual-signed.hap`
  - 本轮复核：大小 152,636,059；SHA256 `E033B34F30DF83C9FFA1B9B5373CA81FA69ED25C9B6BF6A44E5BF58FC2F7DD99`，与基线一致，未被修改、重签或替换。
- 真机：CAS-AL50（7NZBB26907001385，API 26）已连接。
- 本轮未覆盖或修改任何此前报告。

## 一、第九轮深挖修复清单

### 1. `Subscriptions.ets`：`sanitizeConfigFile()` 超长名截断碰撞

旧实现把超长配置名直接截到 76 字符 + `.json`，不同长原名（如 `c*80 + 'AAAA.json'` 与 `c*80 + 'BBBB.json'`）会得到同一个配置文件名，两条订阅互相覆盖/删除。修复：仅当发生截断或危险字符替换时，追加原名的 FNV-1a 短哈希后缀（`<前段>~<hash>.json`），普通配置名保持原样以兼容旧账本。

### 2. `Subscriptions.ets`：`isReservedConfigBase()` 大小写不敏感

保留名检查原先把传入文件名按原样比较，`SUBSCRIPTIONS.json`、`Vpn-Active.json` 等大小写变体在大小写不敏感文件系统上可能覆盖同名运行时状态文件。修复：比较前 `.toLowerCase()`。

### 3. `Subscriptions.ets`：JSON 订阅节点 `type` 统一小写

机场返回的 sing-box JSON 里偶尔有 `"type":"VLESS"` / `"Trojan"` 等大写类型，内核只认小写，同时 `selector/urltest/direct/block/dns` 判断会因大小写漏判。修复：`parseNodeLinks()` 把 `type` 做 `trim().toLowerCase()` 归一化（保持节点原始其它字段不动）。

### 4. `KernelConfig.ets`：三个写函数原子写加固（本轮新发现）

第六轮加固了 `Subscriptions.ets` 的 `writeTextAtomic`，但审计发现 `KernelConfig.ets` 里 `writeBytes`、`writeBytesAtomic`、`writeText` 仍是旧实现：固定 `.tmp` 文件名（并发写互相截断）、rename 失败时先 `unlinkSync(path)` 删除旧文件再重试（二次 rename 失败旧配置/`vpn-active.json` 永久丢失）、写失败不清理临时文件。
修复：三函数统一走新 `atomicReplace()`：
- 唯一临时名（`Date.now()` + 自增序号）；
- 写失败先关句柄、清理半截临时文件、旧目标不动、错误上抛；
- 首次 rename 成功即返回；失败则把旧文件改名为备份、新文件再就位；二次 rename 失败则恢复备份并清理临时文件，异常上抛；新文件就位后删备份；恢复失败备份保留不删除。
- 文件迁移跳过规则同步扩展：原 `endsWith('.tmp')` 增加 `indexOf('.tmp.')`，避免遗留新式临时文件。

## 二、探针与验证记录

### 新增独立探针 `E:\1\github\tools\audit-subscription-round9.cjs`

| 指标 | 修复前基线 | 修复后 |
| --- | --- | --- |
| 用例总数 | 13 | 13 |
| OK | 9 | 13 |
| FAIL | 4 | 0 |
| exit code | 1 | 0 |

修复前失败证据（4 项）：
- `configFile 超长名字截断后不应碰撞`：`{"count":2,"same":true}`（不同原名得到同一 config）。
- `configFile 保留名大小写不敏感`：`SUBSCRIPTIONS.json` 未被改名（返回 true 即未处理）。
- `json(节点 type 大写 VLESS 应归一为小写)`：返回 `["VLESS"]`。
- `download 非 https 应拒绝`：探针初版未 await 导致误报，修正后通过（实现本身已有该检查）。

修复后 13/13 通过。新增 `KernelConfig 原子写：rename 失败旧文件保留且不残留 tmp` 用例：注入 rename 失败后 `log-level.json` 旧内容 `{"level":"info"}` 保留、目录无残留临时文件，通过。

### 全量回归（修复后，全部通过）

- 第九轮探针 `audit-subscription-round9.cjs`：13/13，exit=0
- 第八轮探针 `audit-subscription-round8.cjs`：17/17，exit=0
- 第七轮探针 `audit-subscription-edge.cjs`：17/17，exit=0
- 第六轮探针 `audit-subscription-nodes.cjs`：12/12，exit=0
- `audit-subscriptions.cjs`：20/20，exit=0
- `audit-subscription-templates.cjs`：31/31，exit=0
- `audit-clashapi.cjs`：10/10 及 parseProxies 回归，exit=0
- `audit-ovpn-import.cjs`：11/11，exit=0
- `audit-kernelconfig.cjs`：全部通过，exit=0
- `test-tailscale-boundaries.cjs`：8/8，exit=0
- `node --test test-harmony-audit.cjs`：17 pass / 0 fail，exit=0

ArkTS 离线检查 `arkts_check`（`Subscriptions.ets` + `KernelConfig.ets`）：0 error，31 warning（均为历史已存在警告）。

## 三、构建、真机与门禁（如实记录）

- 构建命令：`powershell -NoProfile -ExecutionPolicy Bypass -File E:\1\github\harmony\Demo\build.ps1`
- 构建结果：`BUILD SUCCESSFUL in 12 s 144 ms`，exit=0；日志保存至 `E:\1\文档\ninth-round-build.log`。
- 产物：`E:\1\github\harmony\Demo\entry\build\default\outputs\default\entry-default-unsigned.hap`
  - 大小 153,100,600 字节，mtime 2026-12-18 13:55:54
  - SHA256 `BA79669A760302ADE3ECFBEB38C3B7BAC1E8E09DBCD5C3E29CD8D4530F5B028D`
- `build.ps1` 末尾内置 `verify-release.ps1`：`PASS（0 项警告）`（必需条目齐全、双内核 .so、无 sourceMaps.map、config 净化、未命中敏感串、仅回环明文；未签名 allowed）。
- **真机验证（如实记录）**：
  - 设备 CAS-AL50（7NZBB26907001385，API 26）已连接，`harmony devices` 确认。
  - `harmony run` / `harmony compile` 在“编译”阶段失败：环境 PATH 找不到 `hvigorw.bat`（`'hvigorw.bat' 不是内部或外部命令`），属工具链环境问题，非源码编译错误（项目自带 `build.ps1` 用绝对路径及自带 SDK 已 BUILD SUCCESSFUL）。
  - `harmony deploy` 安装 unsigned HAP 被系统拒绝：`code:9568320 error: no signature file`（未签名包不能安装，属预期；约束禁止自行签名或伪造证书）。
  - `harmony app query` 确认设备上未安装 `com.singuedene.singbox`。因此本轮**未能在真机运行验证**，也无真机 hilog/sing-box check 结果。
- 原始双签名 HAP SHA256 复核未变，未被修改、重签或替换；本轮未触碰签名配置。

## 四、本轮改动文件

- 源码：`E:\1\github\harmony\Demo\entry\src\main\ets\common\Subscriptions.ets`
- 源码：`E:\1\github\harmony\Demo\entry\src\main\ets\common\KernelConfig.ets`
- 新增探针：`E:\1\github\tools\audit-subscription-round9.cjs`
- 构建日志：`E:\1\文档\ninth-round-build.log`
- 本报告：`E:\1\文档\sing-box-1.1.1-深度审计-第九轮.md`

## 五、未闭环与局限

1. **真机运行未验证**：unsigned 包被 `9568320 no signature file` 拒绝，`harmony run/compile` 环境缺少 `hvigorw.bat`；没有真机安装后行为、hilog、VPN 授权、sing-box `check` 结果。
2. **`KernelConfig.ets` 写函数仍存在非原子窗口**：`atomicReplace` 的备份恢复是尽力而为，若恢复自身再失败（磁盘满/权限），错误会上抛但旧文件可能停在备份名；“writeBytes”（非原子直接写）仍保留原状且当前无调用点。
3. **`sanitizeConfigFile` 哈希后缀迁移**：旧账本中已落盘的超长/含危险字符配置名会被映射到带 `~hash` 的新名，旧文件不自动搬移；且 `sanitizeConfigFile()` 现在先引用后定义的 `tagHash`，依赖函数提升，ArkTS 检查通过但建议后续统一提前声明。
4. **`sanitizeConfigFile` 重复 config 未去重/改名**：账本里两条订阅同 config 名时加载仍保留两条（不丢数据），但后续更新/删除可能互相影响，留待下一轮评估。
5. **`saveSubscriptions`/`applySubUsage`/`markSubUpdated` 空 catch 吞错仍在**；`ensureProviderFiles` 失败仅日志 toast；HTML 嗅探规则少。
6. Go 内核、C++ `network_info`、`TailscaleTerminalView` 未做系统审计；全部探针为 Node 静态转译 + mock，只证明逻辑层行为。

---

# sing-box HarmonyOS 客户端深度审计 · 第十轮

- 工程根：`E:\1\github\harmony\Demo`
- 基线 HEAD：`c1ff31b`
- SDK：compileSdkVersion / compatibleSdkVersion / targetSdkVersion = 26.0.1 / 26.0.0 / 26.0.0
- bundleName：`com.singuedene.singbox`（未改动）；versionCode 1000011 / versionName 1.1.1；signingConfigs 为空（未改动）
- 原始双签名 HAP：`E:\1\dist\HarmonyOS-sing-box-1.1.1-dual-signed.hap`
  - 本轮复核：大小 152,636,059；SHA256 `E033B34F30DF83C9FFA1B9B5373CA81FA69ED25C9B6BF6A44E5BF58FC2F7DD99`，与基线一致，未被修改、重签或替换。
- 本轮审计范围（此前未系统覆盖的模块）：`VpnState`、`Resilience`、`TailscaleTerminal`、`TailscaleFiles`、`Warp`、`ConfigFiles` 内部清单、`AsyncControl`、`EntryAbility` 崩溃恢复、`VpnExtAbility.delayOne/delayTick`、`Subscriptions.loadSubscriptions` 脏账本与保留名，以及 `Index.ets` 的 WARP 配置命名路径。
- 本轮未修改此前各轮报告；第九轮未闭环第 4 项（账本重复 config）已在本轮闭环。

## 一、第十轮深挖修复清单

### 1. [高] `Index.ets` / `Warp.ets`：WARP(MASQUE) 配置名未做合法性 / 保留名校验，可直接覆盖订阅账本、激活配置、内核指针、Clash 密钥

- 旧实现 `finishWarpMasque()` 只把 `\ / : * ? " < > |` 替换成 `_`，随后就 `writeTextAtomic(dir + '/' + name, text)`，既没有走 `isValidConfigName()`，也没有沿 `startWarpMasque()` 在停隧道 / 注册前预检。
- 用户在「配置名称」里填 `subscriptions` → 直接覆盖 `subscriptions.json`（订阅账本丢失）；填 `vpn-active` / `vpn-config` / `kernel` / `log-level` / `clash-secret` / `warp-masque-identity` 等保留名同样会覆盖对应的账本、激活配置、内核指针或密钥文件；填 `.xxx`、`a..b` 也未被拒绝。
- 修复：
  - `Warp.ets` 新增导出 `resolveWarpConfigName(raw, fallback)`：trim → 空则回退默认名 → 替换非法字符 → 补 `.json` → 走 `ConfigFiles.isValidConfigFileName()`（非空、≤80、无 `/ \ ..`、不以 `.` 开头、非保留名）；不合法返回 `''`。
  - `Index.ets`：`startWarpMasque()` 在停隧道 / 注册前先校验（避免跑 7 秒注册、停掉现有隧道后才失败）；`finishWarpMasque()` 写盘前再校验一次，不合法设置 `warpError` 并返回 `false`。
  - `ConfigFiles.ets` 新增共享保留名清单 `RESERVED_CONFIG_BASES`、`isReservedConfigFileName()`、`isValidConfigFileName()`，与 `Index.isReservedConfigName()`、`Subscriptions.RESERVED_CONFIG_BASES` 保持同一份清单（含本轮补入的 `clash-secret`）。

### 2. [高] `ConfigFiles.ets` / `Subscriptions.ets` / `Index.ets`：`clash-secret.json` 漏出内部文件排除表与保留名清单

- `KernelConfig.ensureClashSecret()` 把本地 Clash 控制 API 的鉴权密钥写在**内核目录**的 `clash-secret.json`（`{"secret":"<48~64 hex>"}`），但 `ConfigFiles.INTERNAL_JSON` 没有它 → `isKernelConfigFile('clash-secret.json')` 返回 `true` → `listConfigs()` 把它当用户配置列出来：
  - 用户点「使用 / 启动」会拿密钥文件当内核配置启动（必然解析失败）；
  - 「导出 / 分享」配置会泄露本机控制 API 密钥；
  - `Index.isReservedConfigName()` 与 `Subscriptions.RESERVED_CONFIG_BASES` 同样缺 `clash-secret` → 新建配置 / 订阅名 / WARP 配置名填 `clash-secret` 会直接覆盖密钥文件 → 界面与内核鉴权头失配，控制 API 全部 401（状态、节点、测速、连接全部失效）。
- 修复：`clash-secret.json` 补入 `ConfigFiles.INTERNAL_JSON`；`clash-secret` 补入 `ConfigFiles.RESERVED_CONFIG_BASES`、`Subscriptions.RESERVED_CONFIG_BASES`、`Index.isReservedConfigName()`。
- 旧账本里的 `config: "clash-secret.json"` 现在会被 `loadSubscriptions()` 改名为 `sub-clash-secret.json` 并写回。

### 3. [高] `VpnState.writeTextAtomic()`：固定 `.tmp` 名 + 先 `unlink` 旧文件再重试 rename，二次失败旧文件永久丢失

- `Index.ets` 的 `writeTo()`（编辑器保存、订阅配置、导出前配置、WARP 配置、`ui-settings.json`、`delay-req.json`、`action-req.json` 等所有写盘）、`VpnExtAbility` 的 `proxies.json` / `traffic.json` / `delay-res.json` / `action-res.json`、`VpnState` 心跳与 `vpn-desired.json`、`EntryAbility` 的 `ui-bg` 全部走这个函数，覆盖面最大。
- 旧实现：固定 `path + '.tmp'`（同一路径并发写会互相截断）；`writeSync` 抛错时不清理 `.tmp`；第一次 rename 失败后直接 `unlinkSync(path)` 删掉旧文件再 `renameSync(tmp, path)` —— 第二次 rename 再失败（权限 / 磁盘满 / 只读挂载）时旧文件已被删除，新文件也没就位，异常上抛后**旧数据永久丢失**。
- 修复（与第六、九轮加固的同类实现一致）：唯一临时名 `path + '.tmp.' + Date.now() + '.' + seq`；写失败先清理临时文件、旧目标不动、错误上抛；首次 rename 成功即返回；失败则把旧文件改名为 `path + '.bak.<ts>.<seq>'` 作为备份，再把新文件 rename 就位；第二次 rename 失败则恢复备份并清理临时文件、异常上抛；新文件就位后删备份；若恢复也失败，备份保留不删。

### 4. [中] `TailscaleTerminal.saveTerminalPreferences()`：同款非原子替换，二次 rename 失败旧终端设置已被删且被清掉 `.tmp`

- 旧实现先 `unlinkSync(path)` 再 `renameSync(tmp, path)`，第二次失败时只清了 `.tmp`，旧 `tailscale-terminal.json` 已经没了（用户主题 / 字体 / 字号 / 历史 SSH 记忆全部回默认）；固定 `.tmp` 名也容易被并发保存互相截断。
- 修复：唯一临时名 + 备份/恢复重命名；写失败（如磁盘满）保留旧文件并清理临时文件后原样上抛错误（`disk full` 消息保持）。

### 5. [中] `Resilience.writeAtomic()` / `appendResilienceLog()`：同类缺陷，写预算失败反而把旧预算删了 → 自动重连限额被清零

- `consumeRestartBudget()` 在 10 分钟窗口内已达上限时会回写窗口内记录。旧 `writeAtomic` 在 rename 失败时 `unlinkSync(path)` 删旧预算文件再重试；第二次 rename 失败后返回 `false`，但**旧预算文件已经被删** → 下一次 `restartBudgetLeft()` 读到空 → 返回满额 5 次 → 崩溃环保护形同虚设。
- `appendResilienceLog()` 256 KB 截断同样 `unlink` 后 rename（失败日志直接消失）。
- 修复：`writeAtomic` 改为唯一临时名 + 备份/恢复（普通路径、写失败清理、恢复语义同第 3 条）；日志截断重写直接复用 `writeAtomic(path, keep)`。

### 6. [中] `Warp.buildWarpMasqueConfig()`：动态字段直接拼进 JSON 字符串（未转义）+ `splitEndpoint()` 端口无上限

- `private_key`、`peer_public_key`、`sni`、`server`（`parts.host`）、`address`（ipv4/ipv6）、`cache_file.path`（`filesDir`）、`clash_api.secret` 全部用 `'"...' + value + '..."'` 直接拼接；值里只要含 `"`、`\` 或控制字符（换行 / 制表 / NUL）就会产出非法 JSON，甚至注入额外字段（`filesDir` 只挡了 `"` / `\n` / `\r`，没挡 `\` 与 `\t`）。
- `splitEndpoint()` 用 `parseInt` 取端口，只判断 `> 0`：`[IP地址已脱敏]:99999`、`[[IPv6地址已脱敏]]:70000` 会被原样写进 `server_port`（sing-box 启动阶段报错）；`[IP地址已脱敏]:443abc` 也被静默当成 443。
- 修复：新增 `jsonString()`（转义 `"`、`\` 和 `< 0x20` 控制字符为 `\u00XX`），全部动态字段改走它；`filesDir` 的既有显式检查保留；新增 `strictPort()`（只接受 1~5 位纯数字且 1..65535，否则回退默认端口）。

### 7. [中] `TailscaleFiles.safeName()`：按 UTF-16 字符数 200 截断（不是字节数）+ 截断/替换后重名；`download()` 未拒绝非法 `Size`

- 文件系统单个文件名上限是 **255 字节**（Linux/鸿蒙 `NAME_MAX`），旧实现按 `n.length > 200`（UTF-16 码元）判断：100 个汉字只有 100 个字符、却是 300 字节，不会被截断 → 下载/保存时 `ENAMETOOLONG`。
- 两个不同超长原名（如 `'a'*210 + '1.txt'` 与 `'a'*210 + '2.txt'`）截断后都变成 `'a'*196 + '.txt'` → 同名互相覆盖；`'a/b'` 替换成 `'a_b'` 也会与真的叫 `a_b` 的文件撞名。
- `download()` 的 `total = opened.Job!.Size` 只检查 `total < 0`：`Size` 为 `undefined` / `NaN` 时 `while (offset < total)` 一次不跑，却把「刚创建的空文件」当成功返回，用户拿到 0 字节文件以为下载成功。
- 修复：
  - `safeName()` 新增 `utf8Bytes()` 与 `shortHash()`（36 进制 6 位稳定短哈希）：按 UTF-8 字节截到 ≤200（保留 ≤16 字节的扩展名，不切断代理对）；凡发生截断或字符替换，追加 `~<hash>` 后缀去重；普通安全名字输出保持原样。
  - `download()` 要求 `Number.isFinite(total) && total >= 0 && Math.floor(total) === total`，否则抛「对端声明了非法文件大小」并走失败清理（不留空文件）。

### 8. [中] `VpnExtAbility.delayOne()`：延迟值未洗数 → `"delay":NaN` 写进 `delay-res.json`，整份 JSON 非法、整批测速丢失

- `delayTick()` 把结果直接拼进 JSON 文本（`'"delay":' + delay + '}'`），而 `delayOne()` 里 `d = Number((o['delay'] ?? 0).toString())` 没有有限性 / 正数校验（`ClashApi.parseDelayResponse` 早有此校验，扩展进程这份漏了）。
- 内核/中间层返回 `{"delay":"abc"}`、`{"delay":-1}`、`Infinity` 等坏值时，`delay-res.json` 变成 `... "delay":NaN ...` 非法 JSON → 界面 `JSON.parse` 整份失败 → 这一批所有节点的测速结果全部丢弃。
- 修复：`AsyncControl.ets` 新增 `finiteDelay(raw)`（与 `ClashApi.parseDelayResponse` 同语义：非有限、非正、缺失 → 0）；`VpnExtAbility.delayOne()` 改为 `d = finiteDelay(o['delay'])` 并补 import。

### 9. [中] `Subscriptions.loadSubscriptions()`：两条订阅共用同一 `config` 文件名时不改名（第九轮遗留项）

- 旧账本里若两条订阅 `config` 相同（例如旧版按订阅名生成配置名、或手工改坏账本），加载后仍保留两份原样：
  - `updateSubscription` / `rebuildSubscriptionConfigs` 写配置时后写覆盖先写；
  - `removeSubscription` 删除其中一条会 `unlinkSync` 同一配置文件，另一条配置也没了。
- 修复：加载时维护 `usedConfigs`，后出现的重复 `config` 改名为不冲突的 `sub-…` / `sub-2-…` 并置 `renamedCfg = true` 写回账本（保留两条订阅不丢数据）；保留名改名循环也改用 `usedConfigs` 判重。

### 10. [低] `EntryAbility.recoveryAllowed()`：`recovery.json` 非数组时抛 `TypeError` 静默放弃崩溃恢复；写盘同款先删后 rename

- `JSON.parse(fs.readTextSync(path)) as number[]` 未校验数组：文件内容为 `null` / `{}` / `"abc"` 时 `list.length` 抛 `TypeError`（try/catch 只包了读取+解析）→ 异常冒到 `installCrashGuard()` 外层 catch → `enableAppRecovery` 被整体放弃，崩溃恢复与崩溃环保护全部失效。
- 过滤只判 `now - list[i] < 10 分钟`，非数字 / 未来时间戳未清洗；写盘固定 `.tmp` 且先 `unlink` 旧文件再 rename，二次失败旧计数丢失 → 环保护被清零。
- 修复：`Array.isArray(parsed)` 校验并只接收有限正数；写盘改唯一临时名 `.tmp.<now>` + 写失败清理 + 备份/恢复重命名（与第 3 条同语义）。

### 11. 顺手加固

- `KernelConfig.migrateLegacyLayout()`：迁移跳过规则在 `.tmp` / `.tmp.` 之外补充 `.bak.`（本轮加固后的失败恢复备份文件），避免遗留的备份文件被搬进内核目录。

## 二、探针与验证记录

### 新增独立探针 `E:\1\github\tools\audit-round10.cjs`（18 个用例）

| 指标 | 修复前基线 | 修复后 |
| --- | --- | --- |
| 用例总数 | 18 | 18 |
| OK | 2 | 18 |
| FAIL | 16 | 0 |
| exit code | 1 | 0 |

修复前失败证据（16 项，挑关键）：

- `VpnState.writeTextAtomic 二次 rename 失败不丢旧文件`：`{"threw":true,"content":"<missing>","leftovers":["ui-settings.json.tmp"]}`（旧文件被删 + 残留 `.tmp`）。
- `TailscaleTerminal.saveTerminalPreferences 二次 rename 失败保留旧设置`：`{"threw":true,"content":"<missing>","leftovers":[]}`。
- `Resilience 预算写盘失败后旧预算文件仍在`：`{"allowed":false,"left":5,"exists":false}`（预算被清零，剩 5 次）。
- `ConfigFiles.isKernelConfigFile(clash-secret.json) === false`：`{"secret":true,"normal":true}`（被当作普通配置列出）。
- `Warp MASQUE 配置：动态字段含引号/反斜杠/换行时仍是合法 JSON`：`{"threw":"Expected ',' or '}' after property value in JSON at position 471 (line 15 column 26)"}`。
- `Warp splitEndpoint 端口必须在 1..65535 且整段是数字`：`{"tooBig":99999,"v6Big":70000,"junk":443,"ok4":2408,"ok6":"[IPv6地址已脱敏]|2408"}`。
- `Warp 配置名保留名/路径穿越拒绝`：`{"threw":"warp.resolveWarpConfigName is not a function"}`（函数本轮新增；修复前对所有输入均无校验）。
- `TailscaleFiles.safeName 100 个汉字（300 字节）截断到 ≤200 字节`：`{"bytes":false,"nonEmpty":true}`；`两个超长原名截断后不能同名`：`{"differ":false,...}`。
- `TailscaleFiles.download 拒绝 NaN Size`：`{"threw":"","exists":true}`（解析成 0 字节空文件成功）。
- `AsyncControl.finiteDelay`：`{"threw":"ac.finiteDelay is not a function"}`；`VpnExtAbility.delayOne 使用 finiteDelay`：`{"imported":false,"used":false}`。
- `loadSubscriptions 两条订阅共用同一 config`：`{"count":2,"differ":false,"first":"same.json","secondStartsSub":false}`；`clash-secret.json 保留名`：`{"renamed":false}`。
- `Index.ets 保留名含 clash-secret / WARP 配置名走 resolveWarpConfigName`：全 `false`。
- `EntryAbility.recoveryAllowed 对非数组 recovery.json 不抛异常`：`{"arrayChecked":false}`。

修复后上述 18 项全部 `OK`，`ALL OK`，exit=0（其中还包含 2 个正常路径回归：`writeTextAtomic` 正常写入无残留、`Resilience` 正常消耗一次后剩 4 次）。

### 全量回归（修复后，全部通过）

- 第十轮探针 `audit-round10.cjs`：18/18，exit=0
- 第九轮探针 `audit-subscription-round9.cjs`：13/13，exit=0
- 第八轮探针 `audit-subscription-round8.cjs`：17/17，exit=0
- 第七轮探针 `audit-subscription-edge.cjs`：17/17，exit=0
- 第六轮探针 `audit-subscription-nodes.cjs`：12/12，exit=0
- `audit-subscriptions.cjs`：20/20，exit=0
- `audit-subscription-templates.cjs`：31/31，`failed=0`，exit=0
- `audit-clashapi.cjs`：13/13，exit=0
- `audit-ovpn-import.cjs`：11/11，exit=0
- `audit-kernelconfig.cjs`：14/14，exit=0
- `audit-config-leak.cjs`：泄漏数量 0 / 28，exit=0
- `audit-async.cjs`、`audit-scan.cjs`（扫描报告型）：exit=0，无 FAIL
- `node --test test-harmony-audit.cjs test-tailscale-boundaries.cjs test-tailscale-frontend.cjs test-tailscale-review.cjs`：**31 pass / 0 fail**，exit=0
  - 说明：回归时发现 `test-tailscale-review.cjs` 的 `subscriptionControllers` 用例失败于测试桩 `fs.copyFileSync is not a function`（更早轮次给 `updateSubscription` 加了失败回滚备份，测试桩没同步补 `copyFileSync` / `unlinkSync`，并非本轮源码引入）。已给该测试桩补齐这两个文件操作后 31/31 通过。

## 三、构建、门禁与产物（如实记录）

- 构建命令：`powershell -NoProfile -ExecutionPolicy Bypass -File E:\1\github\harmony\Demo\build.ps1`
- 构建结果：`BUILD SUCCESSFUL in 14 s 832 ms`（33 tasks：15 executed，18 up-to-date），exit=0；完整日志保存至 `E:\1\文档\tenth-round-build.log`。
- 产物：`E:\1\github\harmony\Demo\entry\build\default\outputs\default\entry-default-unsigned.hap`
  - 大小 153,121,392 字节，mtime 2026-12-18 14:45:38
  - SHA256 `94A9C28AFF94605E5BF158FE8185B4F828C19CF9DEDB6FEAA65F51C6DDE96B85`
- `build.ps1` 末尾内置 `verify-release.ps1`：`PASS（0 项警告）`（必需条目齐全、双内核 .so、无 sourceMaps.map / .bak / 调试残留、config.json 与 vpn-config.json 已净化、未命中敏感串、仅回环允许明文；未签名 allowed）。
- 原始双签名 HAP 复核：大小 152,636,059，SHA256 `E033B34F30DF83C9FFA1B9B5373CA81FA69ED25C9B6BF6A44E5BF58FC2F7DD99`，**未被修改、重签或替换**；本轮未触碰签名配置。
- **真机运行未验证**：延续前几轮的环境限制（unsigned HAP 无法安装、`harmony run/compile` 环境缺 `hvigorw.bat`、设备未安装 `com.singuedene.singbox`），本轮没有真机安装后的行为、hilog、VPN 授权或 sing-box `check` 结果。

## 四、本轮改动文件

- 源码 `E:\1\github\harmony\Demo\entry\src\main\ets\common\VpnState.ets`
- 源码 `E:\1\github\harmony\Demo\entry\src\main\ets\common\TailscaleTerminal.ets`
- 源码 `E:\1\github\harmony\Demo\entry\src\main\ets\common\Resilience.ets`
- 源码 `E:\1\github\harmony\Demo\entry\src\main\ets\common\ConfigFiles.ets`
- 源码 `E:\1\github\harmony\Demo\entry\src\main\ets\common\Warp.ets`
- 源码 `E:\1\github\harmony\Demo\entry\src\main\ets\common\TailscaleFiles.ets`
- 源码 `E:\1\github\harmony\Demo\entry\src\main\ets\common\AsyncControl.ets`
- 源码 `E:\1\github\harmony\Demo\entry\src\main\ets\common\Subscriptions.ets`
- 源码 `E:\1\github\harmony\Demo\entry\src\main\ets\common\KernelConfig.ets`
- 源码 `E:\1\github\harmony\Demo\entry\src\main\ets\vpnextension\VpnExtAbility.ets`
- 源码 `E:\1\github\harmony\Demo\entry\src\main\ets\entryability\EntryAbility.ets`
- 源码 `E:\1\github\harmony\Demo\entry\src\main\ets\pages\Index.ets`
- 新增探针 `E:\1\github\tools\audit-round10.cjs`
- 测试桩 `E:\1\github\tools\test-tailscale-review.cjs`（仅补 `fs.copyFileSync` / `fs.unlinkSync` mock）
- 构建日志 `E:\1\文档\tenth-round-build.log`
- 本报告 `E:\1\文档\sing-box-1.1.1-深度审计-第十轮.md`

## 五、未闭环与局限

1. **真机运行未验证**：同前几轮，unsigned 包被拒装、`harmony run/compile` 环境缺 `hvigorw.bat`，本轮没有真机安装后行为、hilog、VPN 授权、sing-box `check` 结果；全部探针为 Node 静态转译 + mock，只证明逻辑层行为。
2. **原子写备份恢复仍是尽力而为**：若第二次 rename 失败且恢复备份也失败，旧内容会完整保留在 `xxx.bak.<ts>.<seq>` 而不在原名；错误已上抛但应用无自动清理 / 回收这些 `.bak.`、`.tmp.` 文件的逻辑（`migrateLegacyLayout` 已跳过它们）。建议后续在启动时做一次过期 `.tmp.` / `.bak.` 清理。
3. **`Warp.resolveWarpConfigName` 对 `/` 等非法字符仍是「替换为 `_` 后接受」**（与旧 `finishWarpMasque` 行为一致，例如 `a/b` → `a_b.json`），只有替换后仍不合法（保留名、`..`、以 `.` 开头、超长）才拒绝；若希望显式报错需下轮调整。
4. **`Warp.withPrefix` 不校验地址字符**：`ipv4` / `ipv6` 字段现在至少被 `jsonString` 转义为合法 JSON，但任意乱填字符串仍会被当作地址写入配置（内核启动时才会报错）。
5. **`EntryAbility.recoveryAllowed` 为代码审阅 + 静态检查**（Ability 依赖 `@kit.AbilityKit` 无法在 Node 探针直接执行）；`VpnExtAbility.delayOne` 行为靠 `finiteDelay` 单测 + 静态接线检查，未跑真实 HTTP。
6. **上一轮遗留仍未动**：`saveSubscriptions` / `applySubUsage` / `markSubUpdated` 空 catch 吞错；`ensureProviderFiles` 失败仅 toast；`TailscaleTerminal.loadTerminalPreferences` 不校验字段类型（`fontSize` 非 `custom` 配置路径未校验、`fonts` 非数组会流到设置页）；`TailscaleNotifications` / `TailscaleTools` 渲染层、C++ `tailscale_ipc.cpp` / `network_info`、Go 内核与 sing-box 本体未做系统审计。

---

# sing-box 1.1.1 深度审计 · 第十一轮

日期：2026-12-18
对象：`E:\1\dist\HarmonyOS-sing-box-1.1.1-dual-signed.hap`（原件只读，本轮未覆盖、未重签）
工程：`E:\1\github\harmony\Demo`（com.singuedene.singbox，versionName 1.1.1 / versionCode 1000011，compatibleSdkVersion 26.0.0）

## 一、本轮结论速览

本轮延续第十轮遗留清单，聚焦四类逻辑层缺陷并修复：

| # | 问题 | 修复 | 验证 |
| --- | --- | --- | --- |
| 1 | WARP MASQUE 地址字段不做语法校验，非法 IPv4/IPv6、越界前缀会写入配置，直到内核启动才失败 | `Warp.ets` 增加严格 IPv4/IPv6 与前缀校验，非法输入抛出可读异常 | 探针 8 项通过 |
| 2 | 原子写失败遗留的 `.tmp.<ts>.<seq>` / `.bak.<ts>.<seq>` 永不回收 | `VpnState.cleanupStaleTempFiles` 启动时清理超过 24 小时的同模式文件 | 探针 1 项通过 |
| 3 | 终端偏好 JSON 无类型校验，坏字段直接流入设置页/渲染层 | 新增 `sanitizeTerminalPreferences` 逐字段类型与范围清洗 | 探针 4 项通过 |
| 4 | 订阅用量/更新时间写账本失败被 `catch` 静默吞掉 | 失败写入 `sub-error.log`，保留诊断线索 | 静态探针 2 项通过 |

验证结果：

- 第十一轮探针 `E:\1\github\tools\audit-round11.cjs`：修复前 15 项中 12 项 FAIL，修复后 **15/15 OK**。
- 第十轮探针 `audit-round10.cjs` 回归：**18/18 OK**，未破坏上轮修复。
- 真实工程构建：**BUILD SUCCESSFUL in 20 s 769 ms**，ArkTS 编译错误 0；产物自检 `verify-release.ps1` 结果 **PASS（0 项警告）**。
- 构建产物为 `entry-default-unsigned.hap`（146.0 MB，SHA256 `15DF154946AEF926653590413EC471DB82E67D116BBC5915DE13C233BB06C885`）；本轮**未做签名与真机安装**。
- 原始 HAP 未被改动，SHA256 仍为 `E033B34F30DF83C9FFA1B9B5373CA81FA69ED25C9B6BF6A44E5BF58FC2F7DD99`。

## 二、问题与修复详情

### 2.1 WARP MASQUE 身份地址校验（高危可用性/输入边界）

**问题**

`Warp.ets` 原 `withPrefix(address, bits)` 只做两件事：为空返回空串；含 `/` 原样返回；否则直接拼 `/32` 或 `/128`。任何字符串都会进入最终 sing-box 配置的 `endpoints[0].address`，例如：

- `not-an-ip` → `not-an-ip/32`
- `[IP地址已脱敏]/33` → 前缀越界仍写入
- `[IPv6地址已脱敏]` → 非法十六进制仍写入
- `172.016.0.2` → 前导零地址可能被解析为八进制歧义

上游 `sbWarpPoll` 返回身份字段异常、缓存文件被篡改或响应被中间人替换时，界面会把坏配置写盘并设为激活配置，最终在内核启动阶段失败，错误信息远离真实根因。

**修复**（`entry/src/main/ets/common/Warp.ets`）

- 新增 `isValidIpv4(addr)`（约第 162 行）：四段十进制，每段 0..255，拒绝前导零。
- 新增 `ipv6PartGroups(part)`（约第 180 行）与 `isValidIpv6(addr)`（约第 204 行）：最多一个 `::`，拒绝 `:::`、重复压缩、zone id（`%`）、非法字符；无压缩时必须 8 组，带压缩时总组数必须小于 8；末组支持内嵌 IPv4（如 `[IPv6地址已脱敏]`，占 2 组）。
- 重写 `withPrefix`（约第 230 行）：按族校验 host；前缀必须是 `0` 或非前导零十进制且不超过 32/128；非法时抛出 `MASQUE IPv4/IPv6 地址非法` 或 `前缀非法/越界`；合法地址补全默认前缀并规范化。
- 空地址仍返回空串，由 `buildWarpMasqueConfig` 原有逻辑汇总为「MASQUE 身份缺少 IPv4/IPv6 地址」。

**兼容性**

- `[IP地址已脱敏]` → `[IP地址已脱敏]/32`
- `[IP地址已脱敏]/24` → 原样保留
- `[IPv6地址已脱敏]` → `[IPv6地址已脱敏]/128`
- `[IPv6地址已脱敏]` → `[IPv6地址已脱敏]/128`
- 第十轮关于动态字段 JSON 转义、端口范围、配置名保留名的 3 项 Warp 探针全部保持通过。

**遗留说明**

`resolveWarpConfigName` 仍保留「把 `/ : * ? " < > |` 替换为 `_` 后接受」的归一化行为（第十轮探针明确断言 `a/b` → `a_b.json`）。该行为不构成覆盖保留文件的安全问题（归一化后仍会走 `isValidConfigFileName` 保留名/穿越检查），但属于静默改名而非显式报错；若未来产品要求非法字符直接拒绝，需要同步调整第十轮探针契约。

### 2.2 原子写遗留临时文件回收（低危存储泄漏）

**问题**

第十轮把 `VpnState.writeTextAtomic`、`TailscaleTerminal.saveTerminalPreferences`、`Resilience` 的写盘改成「唯一临时名 + 备份/恢复重命名」，解决二次 rename 丢旧文件问题；但进程被杀、掉电或恢复失败时仍可能遗留 `<原名>.tmp.<ts>.<seq>` 或 `<原名>.bak.<ts>.<seq>`。这些文件没有回收逻辑，长期会累积占用沙箱空间，也会让故障现场难以辨认。

**修复**（`entry/src/main/ets/common/VpnState.ets`）

- 新增 `STALE_TEMP_PATTERN = /\.(?:tmp|bak)\.([0-9]+)(?:\.[0-9]+)?$/`（第 240 行）。
- 新增导出函数 `cleanupStaleTempFiles(directory, maxAgeMs = 86400000, now = Date.now())`（第 247 行）：
  - `fs.listFileSync` 列目录；列目录失败直接返回 0，不抛异常。
  - 仅匹配 `.tmp.<纯数字>[.<纯数字>]` 或 `.bak.<纯数字>[.<纯数字>]` 结尾的文件。
  - 解析文件名内嵌时间戳；`<=0`、非有限数、或 `now - ts <= maxAgeMs` 的一律保留。
  - 删除单个文件失败被忽略，不影响其他文件。
  - 返回实际删除数量。
- `pages/Index.ets` 第 30 行导入 `cleanupStaleTempFiles`，`aboutToAppear()` 第 565 行启动时调用 `cleanupStaleTempFiles(this.ctxDir())`。

**安全性**

正常配置 `ui-settings.json`、`subscriptions.json`、`note.tmp.json`、`weird.tmp.abc.1` 等不匹配模式的文件全部保留；新鲜临时文件（1 秒前）保留；`recovery.json.tmp.<ts>`（无 seq 段）也能被识别并清理。测试用例模拟 9 个文件，删除 4 个过期临时/备份，保留 5 个。

**局限**

- 只在主界面 `aboutToAppear` 触发，VPN 扩展进程启动不会清理。
- 只扫描 `ctxDir()` 顶层，不递归 `providers/` 等子目录。
- 依赖文件名内嵌的 `Date.now()` 时间戳；若设备时钟被大幅回拨，旧文件可能暂时不会到期。

### 2.3 终端偏好类型清洗（中危健壮性）

**问题**

`TailscaleTerminal.loadTerminalPreferences` 原实现：

```ts
const data: TerminalPreferences = JSON.parse(fs.readTextSync(...)) as TerminalPreferences;
return copyTerminalPreferences(data);
```

`as` 不改变运行时值；`copyTerminalPreferences` 只用 `??` 兜底 `null/undefined`。手改坏的 `tailscale-terminal.json` 中：`fontSize` 为字符串、`fonts` 非数组、布尔字段为字符串、`remembered` 含 `null`/字符串/缺字段对象时都会原样流入 `TailscaleTerminalSettings`（例如 `this.preferences.fonts.push(...)`、`ForEach(this.preferences.fonts)`）与 `TailscaleTerminalView`，导致渲染异常或设置页崩溃。修复前测试中 `remembered` 含 `null` 时甚至在探针侧就触发 `Cannot read properties of null`。

**修复**（`entry/src/main/ets/common/TailscaleTerminal.ets`）

- 新增导出函数 `sanitizeTerminalPreferences(input: Object | null | undefined)`（第 58 行）：
  - 根值必须是普通对象；否则直接返回默认 `TerminalPreferences`。
  - `lightTheme`/`darkTheme`/`fontFamily`：仅接受非空字符串。
  - `fontSize`：仅接受有限数且 8..48，越界/类型错误回退默认 14。
  - `fontPath`/`lightConfig`/`darkConfig`：仅接受字符串。
  - `followTheme`/`lightCustom`/`darkCustom`：仅接受布尔值。
  - `fonts`：仅接受数组，逐项保留非空字符串，上限 64 项。
  - `remembered`：仅接受数组，元素必须是普通对象且 `id` 为非空字符串、`username` 与 `terminalType` 为字符串；`quick` 非布尔时回落 `false`；上限 50 项。
- `loadTerminalPreferences`（第 144 行）改为 `JSON.parse` 后先按 `Object | null` 接收，再交给 `sanitizeTerminalPreferences`。
- 保留原 `copyTerminalPreferences` 供设置页内部复制对象使用，不改变调用方契约。

**验证**

- 混合非法字段输入：`fontSize: 'big'`、`fonts: 'not-array'`、`lightTheme: 123`、`followTheme: 'yes'`、`lightCustom: 'true'`、`darkConfig: {}`、`fontFamily: 7`、`remembered: [{合法}, {id:2}, null, 'x']` → 清洗为默认字号 14、空数组、默认主题、默认布尔，仅保留合法 remembered 项。
- `fontSize: 999` → 14。
- `fonts: ['/data/a.ttf', 5, null, '/data/b.ttf']` → `['/data/a.ttf', '/data/b.ttf']`。
- 全合法输入完整保留，不改变正常用户设置。

### 2.4 订阅账本保存失败可观测性（低危诊断盲区）

**问题**

`pages/Index.ets` 中 `applySubUsage` 与 `markSubUpdated` 调用 `saveSubscriptions(this.ctxDir(), this.subs)` 时：

```ts
try { saveSubscriptions(...); } catch (e) { /* 注释：忽略 */ }
```

账本写盘失败（磁盘满、权限异常、rename 失败）时，用量快照和更新时间在内存生效但不会落盘；下次启动丢失，自动更新判断也会失真，且没有任何日志可供排查。

**修复**（`entry/src/main/ets/pages/Index.ets`）

- `applySubUsage` 的 catch（约第 8250 行）写入 `this.writeTo('sub-error.log', 'ledger-save fail usage ' + name + ' err=' + message)`。
- `markSubUpdated` 的 catch（约第 8268 行）写入 `this.writeTo('sub-error.log', 'ledger-save fail updated ' + name + ' err=' + message)`。
- 与 `ensureProviderFiles` 失败日志共用 `sub-error.log`，便于用户导出诊断。

**局限**

仍只是日志可观测，未在订阅卡片上显示持久化失败状态，也未自动重试；`ensureProviderFiles` 失败依旧只写日志 + toast，不阻止进入订阅页。`saveSubscriptions` 内部或其他调用点的 `catch` 未在本轮逐一改写。

## 三、验证证据

### 3.1 探针与回归

探针运行环境：DevEco Studio 自带 `tools\node\node.exe`（Node.js v24.14.1），`ARKTS_TYPESCRIPT` 指向 SDK 的 `ets-loader\node_modules\typescript`。

第十一轮探针修复前基线（节选）：

```text
FAIL Warp 拒绝非法 IPv4 => { ok: true, address: ['not-an-ip/32', ...] }
FAIL Warp 拒绝越界 IPv4 前缀 => { ok: true, ... '/33' }
FAIL Warp 拒绝非法 IPv6 => { ok: true, ... '/zz/128' }
FAIL VpnState.cleanupStaleTempFiles ... => { hasFn: false }
FAIL TailscaleTerminal 加载时清洗非法字段类型 => { threw: Cannot read properties of null }
FAIL TailscaleTerminal 越界字号回退默认 14 => 999
FAIL TailscaleTerminal fonts 过滤非字符串项 => ['/data/a.ttf', 5, null, ...]
FAIL Index.applySubUsage 账本保存失败写入日志 => { logged: false }
FAIL Index.markSubUpdated 账本保存失败写入日志 => { logged: false }
FAIL Index 启动时调用 cleanupStaleTempFiles => { imported: false, called: false }
FAILED 12
```

修复后第十一轮探针：15 项全部 OK，`ALL OK`，exit=0。

第十轮探针回归：18 项全部 OK，`ALL OK`，exit=0；覆盖 `writeTextAtomic`、`saveTerminalPreferences`、`Resilience` 预算、`ConfigFiles`、Warp JSON 转义/端口/配置名、`TailscaleFiles.safeName`、`AsyncControl.finiteDelay`、`VpnExtAbility.delayOne`、`loadSubscriptions` 冲突改名与保留名、`EntryAbility.recoveryAllowed`、下载 Size 校验。

### 3.2 构建

- 构建脚本：`E:\1\github\harmony\Demo\build.ps1`（hvigor `assembleHap` + `verify-release.ps1`）。
- 日志：`E:\1\文档\eleventh-round-build.log`，54,508 字节。
- 结果：`BUILD SUCCESSFUL in 20 s 769 ms`；33 tasks，17 executed，16 up-to-date；`ArkTS:ERROR`/`BUILD FAILED` 命中 0 条。
- 自检：`结果: PASS（0 项警告）`，必需条目齐全、双内核 official、config.json 与 vpn-config.json 已净化、敏感串未命中、仅回环允许明文、未签名（允许）。
- 构建警告仍存在（与历史版本同类）：`getContext` 已废弃提示、部分函数可能抛异常的 ArkTS:WARN；不是本轮引入的编译错误。
- 当前 `build-profile.json5` 的 `signingConfigs` 为空，故只产出 unsigned HAP；本轮没有修改签名配置，也没有输出任何签名凭据。

### 3.3 原件完整性

原始包 `E:\1\dist\HarmonyOS-sing-box-1.1.1-dual-signed.hap` 本轮只读校验，未被覆盖或重签；SHA256 与基线一致：`E033B34F30DF83C9FFA1B9B5373CA81FA69ED25C9B6BF6A44E5BF58FC2F7DD99`。

## 四、未完成与后续建议

1. **签名与真机验证未在本轮进行**：unsigned HAP 无法直接 `hdc install`。若需真机回归，需临时合并 debug 签名配置另存新签名包并保留原件不动，安装后检查启动、终端设置页加载坏 JSON 的降级表现、以及 `sub-error.log` 是否出现。
2. **启动清理覆盖范围可扩大**：除 `Index.aboutToAppear` 外，可在 `EntryAbility.onCreate` 或扩展侧启动阶段也调用；并考虑递归扫描 `providers/` 与 tailscale 子目录（需严格限定同模式文件名，避免误删用户数据）。
3. **WARP 配置名静默归一化**：是否改为拒绝 `/` 等字符需产品确认，并同步更新第十轮探针与界面提示文案。
4. **订阅持久化失败 UX**：可增加持久化错误计数或订阅页提示，而非仅日志；并审计其余 `saveSubscriptions` 调用点与 `saveSubscriptions` 内部异常处理。
5. **未系统审计的模块**（沿用十轮清单）：`TailscaleNotifications`、`TailscaleTools` 渲染层、C++ `tailscale_ipc.cpp` / `network_info.cpp` / `napi_init.cpp` 全量边界、Go 内核与 sing-box 本体配置语义。
6. **验证性质**：第十一轮探针仍是 Node 静态转译 + mock，只证明逻辑层行为；真实构建通过只证明可编译与打包自检通过，不等于真机运行验证。

## 五、本轮改动文件清单

| 文件 | 本轮改动 |
| --- | --- |
| `harmony/Demo/entry/src/main/ets/common/Warp.ets` | 新增 IPv4/IPv6 严格校验与 `withPrefix` 拒写 |
| `harmony/Demo/entry/src/main/ets/common/VpnState.ets` | 新增 `cleanupStaleTempFiles` 与时间戳模式常量 |
| `harmony/Demo/entry/src/main/ets/common/TailscaleTerminal.ets` | 新增 `sanitizeTerminalPreferences`，改造 `loadTerminalPreferences` |
| `harmony/Demo/entry/src/main/ets/pages/Index.ets` | 导入并调用启动清理；两处账本保存 catch 写 `sub-error.log` |
| `github/tools/audit-round11.cjs`（新增） | 第十一轮 15 项行为/静态探针 |
| `文档/eleventh-round-build.log`（新增） | 本轮真实构建与自检日志 |
| `文档/sing-box-1.1.1-深度审计-第十一轮.md`（本文件） | 本轮审计报告 |

说明：对这 4 个源码文件执行 `git diff --stat`（相对 HEAD `c1ff31b`，包含前几轮累积未提交改动）显示 `4 files changed, 775 insertions(+), 126 deletions(-)`；该统计不是第十一轮单独新增行数，本轮精确行数工具未单独提供。

---

# sing-box 1.1.1 深度审计 · 第十二轮

- **日期**：2026-12-18
- **工程**：`E:\1\github\harmony\Demo`（Stage 模型，`com.singuedene.singbox`，1.1.1 / 1000011）
- **本轮范围**：第 12 轮续审；修复 6 个源码文件，新增 1 个探针；完成探针回归、unsigned/signed 构建、离线发布校验与真机签名覆盖安装/启动/日志验证。

## 1. 本轮结论

- 本轮修复 4 类问题：订阅回填时间戳写盘失败静默、过期临时文件清理覆盖不足、native JSON 控制字符未转义、Tailscale IPC socket/响应/NAPI 边界加固。
- 探针：第十二轮 **12/12 OK**；第十一轮回归 **15/15 OK**；第十轮回归 **18/18 OK**。
- 构建：unsigned 与 signed 构建各一次 `BUILD SUCCESSFUL`，`BUILD FAILED=0`、`ArkTS:ERROR=0`；`verify-release.ps1` 两次均 **PASS（0 项警告）**。注意构建仍有既有 ArkTS / clang warning，不等于零 warning。
- 真机：debug 签名 HAP `verify-app success`，Profile 为 `debug` 且与本机 UDID（64 位）精确匹配；`hdc install -r` 覆盖安装成功，`EntryAbility` 启动成功，PID 7381 存活，主界面 UI 树和 hilog 正常，未见崩溃关键字。
- **未宣称全项目审计完成**；下方“残余风险与未覆盖范围”列明本轮仍存在的未审区域和实测限制。

## 2. 本轮新发现与修复

### 2.1 订阅 `updatedAt` 回填失败被静默吞掉

- 文件：[Index.ets](</E:/1/github/harmony/Demo/entry/src/main/ets/pages/Index.ets>)；函数 `autoUpdateDueSubs()`（约 8277–8321 行）。
- 老订阅回填 `updatedAt` 后调用 `saveSubscriptions` 失败时，原 `catch` 为空，账本保存失败不可见。
- 修复：`catch`（约 8306–8309 行）改为写入 `sub-error.log`，日志为 `ledger-save fail backfill updatedAt err=...`，仍继续处理后续订阅，不中断自动更新流程。

### 2.2 过期临时文件清理只覆盖根目录，且入口只挂载在页面

- 文件：[VpnState.ets](</E:/1/github/harmony/Demo/entry/src/main/ets/common/VpnState.ets>)；将清理主体抽为内部 `cleanupStaleTempFilesIn(directory, maxAgeMs, now)`（约 247–273 行），新增导出包装 `cleanupStaleTempFiles`（约 275–286 行）：空 `directory` 直接返回 0；先清目录本身，再清 `directory + '/providers'`，返回合计删除数。仍只匹配 `STALE_TEMP_PATTERN` 且时间戳为正、超龄才删。
- 文件：[EntryAbility.ets](</E:/1/github/harmony/Demo/entry/src/main/ets/entryability/EntryAbility.ets>)；导入 `cleanupStaleTempFiles`；`onCreate`（约 71–79 行）新增独立 try/catch 调用 `cleanupStaleTempFiles(this.context.filesDir)`，删除数 >0 时 `hilog.info`，异常仅 `hilog.warn`，不阻断启动。
- 文件：[VpnExtAbility.ets](</E:/1/github/harmony/Demo/entry/src/main/ets/vpnextension/VpnExtAbility.ets>)；导入后在 `onCreate` 取得 `ctx.filesDir` 与 `this.dirPath` 后（约 143–145 行）分别调用 `cleanupStaleTempFiles(ctx.filesDir)` 与 `cleanupStaleTempFiles(this.dirPath)`。注意两处调用仍在既有初始化 try 内，没有做独立隔离；helper 设计上不主动抛异常。

### 2.3 native `network_info.cpp` 手拼 JSON 只处理引号/反斜杠

- 文件：[network_info.cpp](</E:/1/github/harmony/Demo/entry/src/main/cpp/network_info.cpp>)；新增 `JsonString(const std::string&)` 辅助函数：转义双引号、反斜杠及 `\b\f\n\r\t`，其他 `<0x20` 字节输出为 `\u%04x`。
- `Addresses` 输出、接口 `Name`、`GetAllNets` 错误 JSON、无物理接口错误 JSON 全部改走 `JsonString`，不再使用 `std::quoted`；JSON 结构、默认接口语义与异常返回保持不变。

### 2.4 Tailscale IPC 边界与 NAPI 错误处理

- 文件：[tailscale_ipc.cpp](</E:/1/github/harmony/Demo/entry/src/main/cpp/tailscale_ipc.cpp>)。
- `ReadString` 拒绝含内嵌 NUL 的字符串。
- `Execute` 拒绝空 socket 路径；`connect` 地址长度改为 `offsetof(sockaddr_un, sun_path) + path.size() + 1` 并转换为 `socklen_t`，不再传整个 `sockaddr_un` 长度。
- 响应增加严格 4 MB 上限：发现换行后检查 `newline + 1 > kMaxResponse`，无换行且超限即报错。
- `Complete`、`TailscaleRequest` 增加 NAPI 参数读取、Promise 创建、UTF-8 编码等失败检查，避免未初始化值进入 reject。

### 2.5 本轮改动统计说明

- 本轮产品源码改动 6 个文件；另新增探针 [audit-round12.cjs](</E:/1/github/tools/audit-round12.cjs>)，不计入产品源码。
- **本轮新增/删除行数：工具未提供单轮 diff 统计，不估算。**

## 3. 探针与回归

证据日志：[twelfth-round-probe.log](</E:/1/文档/twelfth-round-probe.log>)。

| 探针 | 覆盖 | 结果 |
| --- | --- | --- |
| `audit-round12.cjs` | 清理根目录+providers、空/不存在目录；回填失败日志；EntryAbility/VpnExtAbility 接入；network_info JSON 转义；tailscale_ipc 路径/NUL/4MB/NAPI | **12/12 ALL OK** |
| `audit-round11.cjs` | Warp 校验、清理、终端偏好清洗、账本失败日志等回归 | **15/15 ALL OK** |
| `audit-round10.cjs` | 原子写、预算、配置名、订阅改名、下载大小等回归 | **18/18 ALL OK** |

- 第十二轮探针初跑 11/12，唯一失败来自探针自身切片结束边界误选方法，已把结束边界改为后续方法 `private usageFromItem(`；**这是探针问题，没有因此修改源码**。
- 清理行为探针实际构造了根目录与 `providers` 下的过期/新鲜/非匹配文件：共删除 4 个过期项，正常文件与新鲜临时文件保留；空路径与不存在目录返回 0。
- C++ 相关项为源码静态与结构探针；本轮没有对恶意 socket/JSON/NAPI 输入做真机动态注入。

## 4. 构建、离线校验与产物

| 构建 | 日志 | 结果 | 产物 |
| --- | --- | --- | --- |
| unsigned | [twelfth-round-build.log](</E:/1/文档/twelfth-round-build.log>)（56,292 B） | `BUILD SUCCESSFUL in 16 s 423 ms`；原生 Ninja 重编译 `8 s 403 ms`；`verify-release` PASS（0 项警告） | `entry-default-unsigned.hap` 153,142,989 B（149,554 KB），SHA256 `54B453122675244938847FA7C19BA2DC3E70181B528A0C7831E37CE0C7891C8A` |
| signed（debug） | [twelfth-round-signed-build.log](</E:/1/文档/twelfth-round-signed-build.log>)（54,318 B） | `BUILD SUCCESSFUL in 15 s 511 ms`；`verify-release` PASS（0 项警告） | `entry-default-signed.hap` 154,389,875 B（150,771 KB），SHA256 `DE85489ECAD1E8131D179380DBE55290C6B38478278531BEC828ACD5890BD9A7` |

- 两份日志统计：`BUILD FAILED=0`、`ArkTS:ERROR=0`；`verify-release.ps1` 均输出 `结果: PASS（0 项警告）`。
- 既有 warning 仍存在，例如 ArkTS `Function may throw exceptions`、BiSheng clang `--gcc-toolchain ... unused during compilation`；历史日志还出现过 `getContext` deprecated。因此仅能说“无错误、发布校验 0 项警告”，不能说编译零 warning。
- 签名成品已另存为 [HarmonyOS-sing-box-1.1.1-round12-debug-signed.hap](</E:/1/dist/HarmonyOS-sing-box-1.1.1-round12-debug-signed.hap>)，大小 154,389,875 B，SHA256 `DE85489ECAD1E8131D179380DBE55290C6B38478278531BEC828ACD5890BD9A7`。
- 原始基线 [HarmonyOS-sing-box-1.1.1-dual-signed.hap](</E:/1/dist/HarmonyOS-sing-box-1.1.1-dual-signed.hap>) 未被修改：152,636,059 B，SHA256 `E033B34F30DF83C9FFA1B9B5373CA81FA69ED25C9B6BF6A44E5BF58FC2F7DD99`。
- 签名链路：`verify-app` 输出 `verify codesign success`、`verify-app success`、exit 0；Profile 校验 `verifiedPassed=true`、`type=debug`、`bundle=com.singuedene.singbox`、`device-ids` 唯一项与本机 64 位 UDID 精确匹配。`verify-app` 的 `WARN - Missing parameter: outproof` 为未传可选输出参数，不影响最终成功。
- 构建完成后已恢复工程 [build-profile.json5](</E:/1/github/harmony/Demo/build-profile.json5>) 为 `signingConfigs: []`，未把签名配置留在工程中。

## 5. 真机安装、启动与日志验证

设备证据日志：[twelfth-round-device.log](</E:/1/文档/twelfth-round-device.log>)。

- 目标：`hdc -t 7NZBB26907001385` 在线。
- 安装前：已装应用 `com.singuedene.singbox`，`versionName=1.1.1`、`versionCode=1000011`、`appProvisionType=debug`，应用证书指纹 `[证书指纹已脱敏]`，与新签名 HAP 叶子证书指纹一致；安装前无 singbox 进程。
- 覆盖安装：`hdc -t 7NZBB26907001385 install -r ...round12-debug-signed.hap` 返回 `install bundle successfully`、exit 0；安装后 `firstInstallTime` 未变，`updateTime=1797578847251` 已更新，说明为同签名覆盖更新而非卸载重装。
- 启动：`aa start -a EntryAbility -b com.singuedene.singbox` 返回 `start ability successfully`；等待 5 秒后 `pidof` 与 `ps` 均为 PID **7381** 存活，后续复查仍为 7381。
- 界面：`snapshot_display` 成功输出 1080×2340 JPEG（73,081 B），保存为 [twelfth-round-device.jpg](</E:/1/文档/twelfth-round-device.jpg>)；当前工具集未提供图片查看调用，因此改用 `uitest dumpLayout` 导出 [twelfth-round-layout.json](</E:/1/文档/twelfth-round-layout.json>)（80,083 B，51 个节点），提取到主界面文字：仪表、配置、本地、本地配置、编辑、分享、日志、工具、设置、实时速率单位 `B/s` 等，确认页面正常渲染而非空白/崩溃页。
- 日志：抓取 `hilog -x` 共 7,869 行；应用自有 `DemoAbility` 日志 4 条：`Ability onCreate`、`Ability onWindowStageCreate`、`Ability onForeground`、`Succeeded in loading the content.`；另有 `Resilience [ui] netwatch registered` 与 `vpnOn=false` 状态。
- 应用 PID 7381 的 E 级日志汇总：`file_api`×36、`ResourceManager`×4、`PARAM`×2、`webview`×2、`SilentProxy`×1、`BEGET`×1；`file_api` 样例为 `stat/read_text ret=-2`（可选配置文件不存在），未见初始化失败或业务异常链路。
- 崩溃关键字 `FATAL EXCEPTION|JSERROR|JSCRASH|SIGSEGV|SIGABRT|Process com.singuedene.singbox.*died|APP_FREEZE|CPPCRASH` 命中 **0** 次。
- 限制：真机 `run-as com.singuedene.singbox` 不可用（设备返回 `run-as: inaccessible or not found`），无法向沙箱注入过期临时文件夹具；`/data/log/faultlog/faultlogger` 读取为 `Permission denied`，无法核对系统故障日志目录。本轮未启动 VPN，因此 `VpnExtAbility` 启动清理路径未在真机实际触发；主进程未出现 `cleanup stale temp files` 日志是因为没有待删旧文件（或删除数为 0），不能据此宣称真机完成了实际删除。

## 6. 残余风险与未覆盖范围

- [tailscale_ipc.cpp](</E:/1/github/harmony/Demo/entry/src/main/cpp/tailscale_ipc.cpp>) 仍有低危/未证点：`setsockopt` 返回值、`napi_create_string_utf8` 的 `TailscaleRequest` 分支、`RejectDeferred` 内部分对象创建未全面检查；socket 路径未限制为绝对路径但调用来源可信。
- [network_info.cpp](</E:/1/github/harmony/Demo/entry/src/main/cpp/network_info.cpp>) 信任系统提供的 MTU/prefixlen 等字段；本轮未改变 `defaultId < 0` 返回空接口列表的行为。
- `VpnExtAbility.onCreate` 的清理调用位于既有 try 内，理论上若出现非预期异常会落入原初始化错误路径；如需彻底隔离需后续单独评估。
- [Index.ets](</E:/1/github/harmony/Demo/entry/src/main/ets/pages/Index.ets>) 约 8310–8700 行的自动更新主流程、创建订阅保存事务、删除订阅回滚、订阅 config/provider 备份清理一致性尚未完整审完，可能仍存在账本/备份失败一致性缺口。
- [napi_init.cpp](</E:/1/github/harmony/Demo/entry/src/main/cpp/napi_init.cpp>) 的 `ohos_network_snapshot` 返回 `nullptr` 的调用者、`TailscaleRequest` 的 ArkTS 消费者，以及其 JSON parse/诊断 UI 可达性尚未完整追踪。
- 本轮未对 VPN 建立/断连、Tailscale socket IPC、恶意 JSON/NAPI 参数做真机动态渗透；相关结论仅来自静态检查、Node 转译行为探针与成功编译/启动。

## 7. 证据文件

- 探针：[audit-round12.cjs](</E:/1/github/tools/audit-round12.cjs>)、[audit-round11.cjs](</E:/1/github/tools/audit-round11.cjs>)、[audit-round10.cjs](</E:/1/github/tools/audit-round10.cjs>)、[twelfth-round-probe.log](</E:/1/文档/twelfth-round-probe.log>)
- 构建：[twelfth-round-build.log](</E:/1/文档/twelfth-round-build.log>)、[twelfth-round-signed-build.log](</E:/1/文档/twelfth-round-signed-build.log>)
- 真机：[twelfth-round-device.log](</E:/1/文档/twelfth-round-device.log>)、[twelfth-round-hilog.log](</E:/1/文档/twelfth-round-hilog.log>)、[twelfth-round-layout.json](</E:/1/文档/twelfth-round-layout.json>)、[twelfth-round-device.jpg](</E:/1/文档/twelfth-round-device.jpg>)
- 签名成品：[HarmonyOS-sing-box-1.1.1-round12-debug-signed.hap](</E:/1/dist/HarmonyOS-sing-box-1.1.1-round12-debug-signed.hap>)

---

# sing-box 1.1.1 深度审计 · 第十三轮

- **日期**：2026-12-18
- **工程**：`E:\1\github\harmony\Demo`（Stage 模型，`com.singuedene.singbox`，1.1.1 / 1000011）
- **本轮重点**：定位并修复真机 VPN 内核启动失败；修复订阅模板派生配置的非法默认出站与旧坏配置启动前迁移，并补充回归探针。
- **交付关系**：本轮首次真机复核发现内核已能运行但界面停在“启动中…”，该后续缺陷及最终验收见《sing-box-1.1.1-深度审计-第十四轮》。本轮构建/验证日志沿用 `thirteenth-round-*` 文件名。

## 1. 本轮结论

- **真机根因已实证**：旧包的 VPN 扩展、TUN、路由均建立成功，但 reF1nd 内核启动后报
  `start: start outbound: start outbound/selector[📦 sing-box]: default outbound not found: DIRECT`，
  扩展在三次尝试后记 `FAILED: 内核启动失败：…`。问题在生成的订阅配置，而非 VPN 授权或系统建隧道失败。
- **源码根因**：`Subscriptions.ets` 的 `buildSubscriptionConfig()` 在“无自动选中节点、主选择器仅挂 provider”的分支中把 `outbounds` 设为 `[]`、把 `providers` 设为订阅 tag，却保留了模板中的 `default: 'DIRECT'`。DIRECT 既不是该 provider 的成员，也不是内置 direct 出站的有效选择，内核因此拒绝启动。
- **修复**：主选择器改挂 provider 时同时移除 `default`；新增分组默认出站校验 `invalidGroupDefault()` / `firstInvalidGroupDefault()`；启动 VPN 前对新旧派生配置做一次性迁移；确定性配置错误不再当作可重试故障。
- **验证**：最终探针 **17/17 OK**（其中 16 项覆盖本轮配置/迁移/账本，1 项为后续第十四轮追加的轮询回归断言）；历史第 10–12 轮探针回归全部 `ALL OK`。
- **真机进展**：修复配置后的中间签名包覆盖安装后，点击主控不再出现 `default outbound not found: DIRECT`，扩展日志进入 `kernel state: running (session=1)`。但当时界面持续显示“启动中…”，说明还存在第二个独立缺陷，转入第十四轮处理。
- **边界**：本报告不宣称全项目审计完成；自动选择节点分支的旧订阅兼容性、完整配置引用闭合、迁移备份回滚等残余风险见第 7 节。

## 2. 真机故障证据链

历史旧包故障证据：[thirteenth-round-legacy-failure.log](</E:/1/文档/thirteenth-round-legacy-failure.log>)（从设备 hilog 过滤出的旧包应用/扩展日志，不含设备标识）；修复后中间包的首轮验证见第 6 节与 [thirteenth-round-device.log](</E:/1/文档/thirteenth-round-device.log>)。

- 系统侧网络已建立：日志显示 `vpn created, fd=…`、`protectProcessNet ok`，系统侧 VPN/TUN 正常，不能归因到授权失败。
- 扩展读取当前配置 `/data/storage/el2/base/haps/entry/files/ref1nd/vpn-active.json`，探测 TUN 后可读到报文，`sbStart => ok` 只表示启动调用被接受。
- 约 1 秒后 `kernel state` 返回错误，主选择器 `📦 sing-box` 的默认出站 `DIRECT` 不存在；第 3 次失败后扩展记录 `FAILED: 内核启动失败：…`。
- 旧包三次尝试都复现同一确定性错误；因此 `isFatalConfigError()` 原先未识别该错误、把它当可恢复故障自动重试，也是次生问题。

## 3. 本轮源码修复

### 3.1 订阅配置生成不再输出非法 default

- 文件：[Subscriptions.ets](</E:/1/github/harmony/Demo/entry/src/main/ets/common/Subscriptions.ets>)。
- `buildSubscriptionConfig()`（约 493 行起）：无 `autoTag` 的主选择器使用 `copyWithout(o, ['outbounds', 'default'])`，再设置 `outbounds: []`、`providers: [item.tag]`，保留分组其他字段；有 `autoTag` 时保留自动选择节点并重映射规则/DNS/HTTP 客户端引用。
- 新增 `invalidGroupDefault(o)`（447 行）与导出 `firstInvalidGroupDefault(configText)`（475 行）：对 selector/urltest，校验 `default` 为空、属于 `outbounds` 成员，或以 `<provider>/<outbound>` 形式指向已声明 provider；不合法时生成阶段直接报错，不允许写出坏配置。
- `renderSubscriptionConfig()`（1894 行）区分三种来源：完整 JSON 原样保留、官方内核静态展开节点、reF1nd 模板挂 local provider 生成配置。

### 3.2 启动 VPN 前迁移历史坏配置

- 文件：[Index.ets](</E:/1/github/harmony/Demo/entry/src/main/ets/pages/Index.ets>)，`repairLegacySubscriptionConfigs()`（8248 行）。
- 调用位置：`startVpn()`（9381 行起）在重置网络统计之后、`buildVpnConfigFromActive()` 之前调用，使历史坏 `vpn-active.json` 在扩展读取前被重新生成。
- 仅处理非 `full` 且非官方内核的订阅；读取现有配置并用 `firstInvalidGroupDefault()` 检查，只有发现问题才从 provider 原始数据重新渲染。
- 写回前再次调用 `firstInvalidGroupDefault(text)`，仍非法则抛出并跳过，不覆盖原文件；写入走 `writeTextAtomic`。
- 单项失败写 `repair-skip`，外层扫描失败写 `repair-scan fail`，日志写入失败均在独立 try/catch 中吞掉，避免影响启动；成功写 `repaired-default`。

### 3.3 其他配套修复

- `isFatalConfigError()`（9921 行）改为小写匹配，新增 `default outbound not found`、`provider outbounds must be referenced`、`missing outbound and provider tags`、`outbound not found` 等确定性错误，避免对必然失败配置反复自动重启。
- `doAddSubscription()` 将 `cfgName` 声明提升到 try 外，保证 catch 回滚时可安全引用。
- 订阅账本与文件事务加固：`applyUsageSnapshot()`（1132 行）支持写入/清空用量快照；`cleanupSubscriptionFiles()`（1153 行）删除已移除订阅的配置和专用 provider 文件、保留与现存订阅共享的 provider 文件，并对每个 `unlinkSync` 单独捕获错误并拼接返回。
- `Index.ets` 中 provider 就绪后才记用量、autoUpdate 去重、删除/更新订阅时账本与文件回滚、保存失败日志等改动纳入本轮构建；部分仅经源码审查/静态探针，不能视为全部真机验证。
- **改动行数：工具未提供单轮 diff 统计，不估算。**

## 4. 探针与回归

证据日志：[thirteenth-round-probe.log](</E:/1/文档/thirteenth-round-probe.log>)、[thirteenth-round-probe-regression.log](</E:/1/文档/thirteenth-round-probe-regression.log>)。

| 探针 | 覆盖 | 结果 |
| --- | --- | --- |
| `audit-round13.cjs` | 模板生成、非法 default 识别、旧坏配置重建与稳定性、full/官方模式、autoTag 重映射、无叶子组兜底、用量快照、provider 文件清理及删除失败、迁移调用顺序、cfgName、fatal 错误识别、轮询定时器回归 | **17/17 ALL OK** |
| `audit-round12.cjs` | 旧临时文件清理、回填失败日志、清理入口、native JSON 转义、Tailscale IPC/NAPI 边界 | **ALL OK，exit 0** |
| `audit-round11.cjs` | Warp 地址校验、终端偏好清洗、账本失败日志、旧临时清理 | **ALL OK，exit 0** |
| `audit-round10.cjs` | 原子写、重启预算、配置名、Warp、Tailscale 下载边界 | **ALL OK，exit 0** |

- 探针运行真实 `Subscriptions.ets` 转译结果与真实 rawfile 模板，在临时目录模拟文件系统；Index 相关多项是源码/行为静态断言，不等同真机动态验证。
- 探针自测修正过预期值/样本文件名和清理失败样本，最终输出 17 条 `OK`、`ALL OK`，工具统计 `PROBE_OK=17, ALL_OK=1`。

## 5. 构建、签名与产物

| 项目 | 日志/产物 | 结果 |
| --- | --- | --- |
| 未签名构建 | [thirteenth-round-build.log](</E:/1/文档/thirteenth-round-build.log>)，54,140 B | `BUILD SUCCESSFUL`；发布自检 PASS（0 项警告） |
| 首次签名中间构建（不含后续轮询修复） | [thirteenth-round-signed-build.log](</E:/1/文档/thirteenth-round-signed-build.log>)；随后被最终重建覆盖 | 中间 HAP SHA256 `6E79B0F7…FB90`，仅用于定位“内核运行但界面不动”的第二缺陷 |
| 最终签名构建（含第十四轮轮询修复） | 同上日志最终内容，53,784 B | `BUILD SUCCESSFUL in 18 s 321 ms`，`BUILD FAILED=0`，`ArkTS:ERROR=0`；脚本发布自检 PASS |
| 最终签名包独立校验 | [thirteenth-round-verify-signed.log](</E:/1/文档/thirteenth-round-verify-signed.log>)，1,088 B | `VERIFY_EXIT=0`，最终 `结果: PASS（0 项警告）` |

- 最终签名包：[HarmonyOS-sing-box-1.1.1-round13-debug-signed.hap](</E:/1/dist/HarmonyOS-sing-box-1.1.1-round13-debug-signed.hap>)，**154,407,420 B**，SHA256 `D7763D2735A3FBC4C8B1A2EA4BF0D36F002C77C05B11FDED321557619AD74C7A`。
- 同次构建的 unsigned 输出 153,165,384 B，SHA256 `4A8CF9AC259FC8CC4162B72661788F379C4437AF9CA698B7870984632A74EEDF`；未单独作为发布验收入口。
- 最终签名构建完成后已恢复 `build-profile.json5`：工具核验 `RESTORED=True`、`SIGNED_BAK_UNCHANGED=True`、`BUILD_EXIT=0`。
- **警告说明**：日志中含 `WARN` 文本的行有 132 行（包含既有 ArkTS/BiSheng 告警，不等于 132 个独立问题）。只能声称“无构建错误且发布自检 0 项警告”，不能声称编译零 warning。
- 基线 [HarmonyOS-sing-box-1.1.1-dual-signed.hap](</E:/1/dist/HarmonyOS-sing-box-1.1.1-dual-signed.hap>) 未改：152,636,059 B，SHA256 `E033B34F30DF83C9FFA1B9B5373CA81FA69ED25C9B6BF6A44E5BF58FC2F7DD99`。
- 第十二轮归档包未改：154,389,875 B，SHA256 `DE85489ECAD1E8131D179380DBE55290C6B38478278531BEC828ACD5890BD9A7`。

## 6. 真机首轮验证结果

- `hdc install -r` 覆盖安装中间签名包成功，exit 0；仅清空日志并冷启动，没有卸载应用数据。该包真机日志归档为 [thirteenth-round-device.log](</E:/1/文档/thirteenth-round-device.log>)（14 条过滤后的应用/扩展记录），其中可见 `VpnExtAbility onCreate`、`vpn created`、`sbStart => ok` 与 `kernel state: running (session=1)`。
- 初始界面订阅数据仍在；点击原订阅页右下角浮动主控触发启动，内核在约 2 秒后进入 `kernel state: running (session=1)`，未再出现 `default outbound not found: DIRECT` 或 provider 语法错误。
- 该中间包等待 12 秒后 [thirteenth-round-layout.json](</E:/1/文档/thirteenth-round-layout.json>) 仍显示“启动中…”，且协程/节点未填充；这是下一轮修复的直接证据，不能把中间包当成最终通过版本。
- 迁移是否实际写 `repaired-default` 日志无法直接读取：真机 `run-as` 不可用，未读取应用沙箱内 `sub-error.log`。可以确认的是覆盖安装沿用旧数据后，内核已能读取重新生成的活跃配置并正常运行。

## 7. 残余风险与未覆盖范围

- **自动选择节点分支兼容性仍未闭环**：有 `autoTag` 且旧默认值为 `DIRECT` 的订阅，新校验可能拒绝或需要重映射；现有探针只覆盖已构造的 autoTag 合法场景，尚无真实旧订阅行为回归。不能承诺所有历史订阅都会自动修复成功。
- **校验范围有限**：`invalidGroupDefault` 只检查 selector/urltest 的 `default`，不保证 provider 文件内部实际存在可用节点，也未完整验证所有 route/DNS/HTTP/inbound 引用；实际内核仍可能报告其他配置错误。
- **迁移写回不具备事务备份**：`repairLegacySubscriptionConfigs` 虽原子写且写前二次校验，但没有保留旧文件备份或回滚；会重建任何被判非法的 reF1nd 派生配置，包括用户手工编辑过的文件；只在 `startVpn` 主路径调用，其他热更新入口未完全覆盖。
- `isFatalConfigError` 新增了较宽泛的子串，理论上有误判某些可恢复错误的风险，本轮未做负向真机测试。
- 本轮未完成 `arkts_check`/独立 linter；本地 `devecocli check lint` 已损坏，不能给出静态检查通过结论。
- 订阅新增用量与清理函数、更新/删除回滚等旁支没有全部端到端真机操作验证，仍属残余风险。

## 8. 证据文件

- 源码：[Subscriptions.ets](</E:/1/github/harmony/Demo/entry/src/main/ets/common/Subscriptions.ets>)、[Index.ets](</E:/1/github/harmony/Demo/entry/src/main/ets/pages/Index.ets>)
- 探针：[audit-round13.cjs](</E:/1/github/tools/audit-round13.cjs>)、[thirteenth-round-probe.log](</E:/1/文档/thirteenth-round-probe.log>)、[thirteenth-round-probe-regression.log](</E:/1/文档/thirteenth-round-probe-regression.log>)
- 构建与校验：[thirteenth-round-build.log](</E:/1/文档/thirteenth-round-build.log>)、[thirteenth-round-signed-build.log](</E:/1/文档/thirteenth-round-signed-build.log>)、[thirteenth-round-verify-signed.log](</E:/1/文档/thirteenth-round-verify-signed.log>)
- 真机：[thirteenth-round-legacy-failure.log](</E:/1/文档/thirteenth-round-legacy-failure.log>)（历史旧包三次失败）、[thirteenth-round-device.log](</E:/1/文档/thirteenth-round-device.log>)（修复后中间包进入 RUNNING）、[thirteenth-round-layout.json](</E:/1/文档/thirteenth-round-layout.json>)（中间包界面仍显示启动中）
- 成品：[HarmonyOS-sing-box-1.1.1-round13-debug-signed.hap](</E:/1/dist/HarmonyOS-sing-box-1.1.1-round13-debug-signed.hap>)

---

# sing-box 1.1.1 深度审计 · 第十四轮（真机复核与界面轮询修复）

- **日期**：2026-12-18
- **工程**：`E:\1\github\harmony\Demo`（Stage 模型，`com.singuedene.singbox`，1.1.1 / 1000011）
- **本轮来源**：对第十三轮配置修复进行真机复核时，内核已进入 `running (session=1)`，但界面持续显示“启动中…”，因此追加发现并修复独立的界面轮询定时器缺陷。
- **文件命名说明**：本轮属于同一条连续修复/构建流程，最终 HAP 与构建日志仍沿用 `thirteenth-round-*` / `round13` 文件名；本报告以独立文档记录第二次缺陷与最终验收，避免把不同证据混在同一结论里。

## 1. 本轮结论

- **第二缺陷已定位并修复**：`Index.ets` 的 `.onAppear` 用 `clearInterval(this.timerId)` 清除了已有轮询，却没有把 `timerId` 重置为 `-1`；随后 `resumeUiPolls()` 看到非负旧句柄而直接返回，不再建立 500ms `setInterval`，界面因此收不到内核状态更新。
- **改动**：在 `.onAppear` 清定时器后补上 `this.timerId = -1;`，使 `resumeUiPolls()` 能真正重新启动轮询；原有防重复定时器和 `onPageHide → stopUiPolls()` 逻辑保留。
- **验证**：更新后的第十三轮探针新增轮询回归断言，最终 **17/17 ALL OK**；历史第 10–12 轮探针回归保持 `ALL OK`。
- **最终构建**：签名包含“配置修复 + 迁移 + 界面轮询修复”，SHA256 `D7763D2735A3FBC4C8B1A2EA4BF0D36F002C77C05B11FDED321557619AD74C7A`，154,407,420 B；独立发布校验 PASS（0 项警告）。
- **真机最终结果**：覆盖安装最终签名包后，保留的 `desired=true` 自动恢复 VPN；日志进入 `kernel state: running (session=1)`，8 秒后仪表布局显示 **“已启动”**、协程 35、连接计数与实时流量，证明内核修复与界面轮询修复在最终包中同时生效。
- **未完成/边界**：最终包的人工“停止→再启动”没有成功点中仪表页控件，不能称其已端到端验证；未做外网访问/泄漏测试；仪表仍显示“节点 —”未进一步归因。详见第 6、7 节。

## 2. 界面停在“启动中…”的根因与修复

相关源码：[Index.ets](</E:/1/github/harmony/Demo/entry/src/main/ets/pages/Index.ets>)。

- 轮询入口 `resumeUiPolls()`（636 行）：`if (this.disposed || this.timerId >= 0 || !this.layoutReady) return;`，只有通过此门才 `renderGate.resume()` 并创建 500ms 定时器；每次回调只在 `renderGate.active && !uiBg && !disposed` 时调用 `tick()`。
- `onPageShow()`（648 行）调用 `resumeUiPolls()`；`onPageHide()`（652 行）调用 `stopUiPolls()`，后者 `clearInterval` 后会把 `timerId` 置为 `-1`。
- `.onAppear`（932 行起）负责恢复页面状态：重设 `disposed=false`、刷新状态/恢复 VPN/加载订阅和统计/监听网络，然后原本只有：
  `if (this.timerId >= 0) { clearInterval(this.timerId); } this.resumeUiPolls();`
- **缺陷**：若此时已有由 `onPageShow` 等先前路径建立的定时器，`clearInterval` 删除了实际 interval，但 `timerId` 仍为原来的非负值；紧接着 `resumeUiPolls()` 被 `timerId >= 0` 拦截返回。页面再无有效轮询，即便扩展/kernel 已运行，`syncVpnState()` 也从不到达，状态文本停在“启动中…”。
- **修复**（953–957 行）：清除后补充 `this.timerId = -1;`，再调用 `this.resumeUiPolls();`。
- 说明：本轮没有在运行时直接打印定时器 id；结论由明确的句柄状态缺陷、旧包“内核 RUNNING 但 UI 不动”的反证，以及修复后真机冷启动 8 秒内状态变为“已启动”共同支持。

## 3. 本轮变更清单

- 产品源码仅新增 1 处逻辑修复：[Index.ets:955](</E:/1/github/harmony/Demo/entry/src/main/ets/pages/Index.ets#L955>)，在 `.onAppear` 定时器清理块设置 `this.timerId = -1;`。此前第十三轮的 `Subscriptions.ets`、`Index.ets` 配置生成/迁移/fatal 分类及订阅事务改动仍包含在最终包中，不在本轮重复计数。
- 探针：[audit-round13.cjs](</E:/1/github/tools/audit-round13.cjs>) 追加“Index onAppear 清理轮询后重置 timerId，可重新建立 500ms 定时器”断言，检查 `cleared`、`restarted`、`guarded`、`interval` 四项。
- 最终构建/归档产物：新的 signed unsigned 输出与最终归档 HAP；日志继续写入第十三轮日志文件，另新增 `fourteenth-round-device.log` / `fourteenth-round-layout.json`。
- **行数统计**：工具未提供单轮新增/删除行数，不估算。

## 4. 探针结果

- [thirteenth-round-probe.log](</E:/1/文档/thirteenth-round-probe.log>)：`PROBE_OK=17, ALL_OK=1`；17 项中新增的第 17 项即本轮 `.onAppear → timerId=-1 → resumeUiPolls → 500ms tick` 回归。
- [thirteenth-round-probe-regression.log](</E:/1/文档/thirteenth-round-probe-regression.log>)：`audit-round12.cjs`、`audit-round11.cjs`、`audit-round10.cjs` 均 exit 0、`ALL OK`。回归在最终 timer 一行补丁前已通过；该补丁只影响页面 UI 定时器恢复，不涉及旧轮次模块的探针范围，最终验证以重新签名构建和真机冷启动为准。
- 新增断言是源码结构与行为特征静态检查，不是模拟 ArkUI 生命周期的运行测试；其价值是防止再次清除 interval 后遗留非负句柄。

## 5. 最终构建与产物

| 项目 | 日志/产物 | 结果 |
| --- | --- | --- |
| 最终签名构建 | [thirteenth-round-signed-build.log](</E:/1/文档/thirteenth-round-signed-build.log>)，53,784 B | `BUILD SUCCESSFUL in 18 s 321 ms`，`BUILD FAILED=0`，`ArkTS:ERROR=0`；脚本自检 PASS |
| 最终独立发布校验 | [thirteenth-round-verify-signed.log](</E:/1/文档/thirteenth-round-verify-signed.log>)，1,088 B | `VERIFY_EXIT=0`，`结果: PASS（0 项警告）` |
| 签名构建配置恢复 | 同上构建命令输出 | `RESTORED=True`、`SIGNED_BAK_UNCHANGED=True`、`BUILD_EXIT=0` |

- **建议使用/已装机验证的成品**：[HarmonyOS-sing-box-1.1.1-round13-debug-signed.hap](</E:/1/dist/HarmonyOS-sing-box-1.1.1-round13-debug-signed.hap>)，**154,407,420 B**，SHA256 `D7763D2735A3FBC4C8B1A2EA4BF0D36F002C77C05B11FDED321557619AD74C7A`。
- 同次构建 unsigned 输出：153,165,384 B，SHA256 `4A8CF9AC259FC8CC4162B72661788F379C4437AF9CA698B7870984632A74EEDF`；未单独做发布验收入口。
- 独立校验确认关键条目、双内核、无探测/备份残留、配置已净化、仅回环明文、已签名；发布自检的 0 项警告不等于编译器零 warning。
- **警告残留**：签名构建日志中含 `WARN` 文本的行有 132 行（既有 ArkTS/BiSheng 告警，行数不等于独立问题数）。本轮未跑独立 ArkTS linter；本地 `devecocli check lint` 已损坏。
- 历史基线包与第十二轮归档包哈希保持原值；此前中间签名包 SHA256 `6E79B0F7…FB90` 已被最终 `D776…` 构建覆盖归档，不再作为交付版本。

## 6. 最终签名包真机验收

### 6.1 安装与冷启动自动恢复

- 证据：[fourteenth-round-device.log](</E:/1/文档/fourteenth-round-device.log>)（2,583 B，22 条过滤后的本应用/扩展日志）、[fourteenth-round-layout.json](</E:/1/文档/fourteenth-round-layout.json>)（149,146 B）。
- 覆盖安装最终签名包：`install bundle successfully`，`INSTALL_EXIT=0`；随后仅 `aa force-stop`、清 hilog、`aa start -a EntryAbility -b com.singuedene.singbox` 冷启动，不卸载应用数据、不清 desired。
- 关键时间线（设备本地时间，均为 `A00001/com.singuedene.singbox` 记录）：

| 时间 | 事件 |
| --- | --- |
| 16:25:35.645 | `DemoAbility: Ability onCreate` |
| 16:25:35.755 | `Succeeded in loading the content.` |
| 16:25:35.901 | `Resilience: [ui] net event ... starting=true`，说明应用根据持久化 desired 进入自动恢复 |
| 16:25:37.074 | `VpnExtAbility onCreate` |
| 16:25:37.128–37.130 | `vpn created, fd=54`、`protectProcessNet ok`、`enter startKernelWithTun, fd=54, fresh=true` |
| 16:25:37.225 | `starting kernel with tun fd 54`，配置仍为 `files/ref1nd/vpn-active.json` |
| 16:25:38.469 | `sbStart => ok`（仅同步调用返回） |
| 16:25:39.473 | **`kernel state: running (session=1)`** |
| 16:25:44.480 | `physical net update: 0 wlan0#829` |

- 归档的应用/扩展 22 条日志中未见此前 `default outbound not found: DIRECT`、provider 引用错误、`Resilience: failed` 或扩展 `FAILED`；未据此声称其他系统进程无任何错误。
- 启动后 8 秒抓取布局，仪表文本含：`已启动`、`协程 | 35`、`连接 | 入站 | 4 | 出站 | 1 | 隧道 | 内核 | ↑549B ↓2.6K`、`内存 | 356 MB`、`Rule`、实时上传/下载速率等。与中间包等待 12 秒仍“启动中…”、协程未填充形成对照，证明轮询已工作并实际更新界面。
- 系统侧 VPN 建立链本身在历史旧包已成功；本轮重点验证配置不再阻断内核、内核进入运行态、UI 同步到运行态。

### 6.2 人工停止→启动尝试的诚实记录

- 曾尝试在仪表页沿用旧坐标 `(932,1885)` 点击停止再启动，两次 `uiInput click` 都返回 `No Error`，但 App/扩展专属日志为 **0 条**，两次布局仍显示“已启动”，实时速率/内存等仍在变化。
- 检查布局发现仪表页此时并没有订阅页右下浮动主控；`已启动`只是左下状态区非可点击 `Text`，bounds `[51,1917][180,1967]`，当时 `clickable` 列表也不含旧坐标的浮动按钮。
- 因而这两次点击是**测试坐标未命中**，不能解读为“停止按钮失效”或“重启失败”。先前中间包从订阅页浮动主控点击启动成功有日志；最终包本次仅实证冷启动自动恢复与 UI 同步。最终包人工停止/重启、失败 toast 的完整交互在本报告完成时尚未实测闭环。

## 7. 残余风险与未覆盖范围

- **最终包人工停止/重启未验证**：见 6.2；需要依据实际页面按钮 bounds 点击，并检查扩展销毁、`desired=false`、再次授权/启动与 UI 状态，不应沿用旧坐标结论。
- **基础运行态不等于完整联网验收**：日志有 TUN 建立与 kernel RUNNING，仪表显示入站/出站及 tunnel 非零字节计数；本轮没有访问外部站点、测时延/DNS/泄漏/断网恢复，也未验证真实业务流量路径。
- **仪表“节点 —”仍存在**：已启动状态仍显示 `节点 —`。可能与该配置无静态手工选中节点、由 provider 动态选节点有关，但本轮未追到显示数据源，不把它当已修复项，也不断言正常或故障。
- **配置修复残余风险仍沿用第十三轮**：`autoTag` + `DIRECT` 旧订阅兼容性、provider 内实际节点存在性、全部 route/DNS/HTTP/inbound 引用闭合未穷尽验证；`repairLegacySubscriptionConfigs` 无旧文件备份回滚、仅挂 `startVpn` 主路径；无法读取沙箱 `sub-error.log` 以直接确认本次运行是否写了 `repaired-default`。
- **fatal 分类误判风险**：`isFatalConfigError` 新增较宽泛子串，缺少对瞬态可恢复错误的负向真机测试，可能存在过宽匹配。
- **静态/构建边界**：含 132 行 WARN 文本；无独立 ArkTS linter 通过结论；未审阅完整 ArkTS/Hvigor 所有 warning。
- **订阅旁支**：账本用量、删除/更新回滚、自动更新去重等改动已经纳入最终包，但并非全部做过端到端真机操作；探针通过只证明已断言行为。

## 8. 证据文件

- 源码与探针：[Index.ets](</E:/1/github/harmony/Demo/entry/src/main/ets/pages/Index.ets>)、[audit-round13.cjs](</E:/1/github/tools/audit-round13.cjs>)
- 探针日志：[thirteenth-round-probe.log](</E:/1/文档/thirteenth-round-probe.log>)、[thirteenth-round-probe-regression.log](</E:/1/文档/thirteenth-round-probe-regression.log>)
- 构建校验：[thirteenth-round-signed-build.log](</E:/1/文档/thirteenth-round-signed-build.log>)、[thirteenth-round-verify-signed.log](</E:/1/文档/thirteenth-round-verify-signed.log>)
- 真机最终证据：[fourteenth-round-device.log](</E:/1/文档/fourteenth-round-device.log>)、[fourteenth-round-layout.json](</E:/1/文档/fourteenth-round-layout.json>)
- 前轮对照：[thirteenth-round-legacy-failure.log](</E:/1/文档/thirteenth-round-legacy-failure.log>)、[thirteenth-round-device.log](</E:/1/文档/thirteenth-round-device.log>)、[thirteenth-round-layout.json](</E:/1/文档/thirteenth-round-layout.json>)
- 最终成品：[HarmonyOS-sing-box-1.1.1-round13-debug-signed.hap](</E:/1/dist/HarmonyOS-sing-box-1.1.1-round13-debug-signed.hap>)
- 关联报告：[sing-box-1.1.1-深度审计-第十三轮.md](</E:/1/文档/sing-box-1.1.1-深度审计-第十三轮.md>)
