# 1.1.13 发布说明（WHATS-NEW · 第 29 轮）

**版本**：`1.1.13`（`versionCode 1000023`） · **包名**：`com.singuedene.singbox` · **真机验证**：HUAWEI nova 16 SE（HarmonyOS 7.0.0.111 / API 26）

本轮在 1.1.12 真机巡检基础上，对 Tailscale 通知/分享/工具页轮询、终端配置与复制粘贴、日志页文案和死代码做了专项深挖；修复 9 组问题后重新构建 1.1.13，覆盖安装并完成真机定向复验与 VPN 启停冒烟。

## 本次修了什么

### 1. Taildrop 分享最多保留完整 100 项（P3）

- 之前：`SHARED_MAX_RECORDS = 100`，但守卫写的是 `uris.length >= SHARED_MAX_RECORDS - 1`，第 100 项到来前就提前截断，实际最多只收 99 项。
- 现在：守卫改为 `if (uris.length >= SHARED_MAX_RECORDS)`，完整收集 100 项；第 101 项起仍提示「分享内容超过 100 项，超出部分已忽略」。

### 2. SSH 退出通知不再被前台 `seen` 吞掉（P2）

- 之前：先调用 `changed(job.ID + '-exit', 'done')` 再判断 `isUiBackground(root)`；会话在前台结束时已把 `seen` 记为 `done`，用户切到后台后 `changed()` 恒为 `false`，退出通知永远不会发布。
- 现在：先判断 `isUiBackground(root)`，再在条件内调用 `changed()`；前台结束不记 `seen`，切后台后可补发一次退出通知。Taildrop 取消正文中的英文 `Cancelled` 改为「已取消」。

### 3. Tailscale 通知随服务停止 / VPN 扩展销毁撤回（P2）

- 之前：服务不可用或 VPN 扩展销毁后，已发布的「正在发送」等通知仍留在通知栏。
- 现在：新增 `cancelSeen()`；`tick()` 在服务不可用时撤回本实例发布过的通知；`stop(clearNotifications = false)` 支持带标记撤回；`VpnExtAbility.onDestroy()` 调 `stop(true)`，`EntryAbility.onDestroy()` 保持 `stop()`（UI 进程销毁不误撤后台通知）。

### 4. TailscaleTools 轮询瞬时失败不再清空页面（P2）

- 之前：`refresh()` 的 `catch` 把 `error` 固定为「正在等待本机端点状态…」并清空 `endpoints`、关闭 `showDetails`。
- 现在：保留已加载的端点/任务/详情/页面模式，只写入后端真实错误消息（空消息回退「正在读取端点状态…」）；不可用分支与 `generation` 切换时清理页面/选择/ping/传输/收件箱状态；工具页只要 `error` 非空就显示。

### 5. 收件箱只在确有未读时标记已读，错误分离（P2）

- 之前：停留在收件箱页时，1.5 秒轮询只要列表非空就重复调用 `inbox-read`；读取失败与文件操作错误共用 `transferError` 且成功读取不清除。
- 现在：新增 `inboxError` 与 `transferError` 分离；`loadInbox()` 成功清 `inboxError`、失败写 `inboxError`；仅 `(endpoint()?.UnreadFileCount ?? 0) > 0` 时调用 `inbox-read`；打开收件箱/发送/文件操作前清理对应错误；UI 显示 `transferError || inboxError`。

### 6. 工具页轮询定时器仅在服务运行时启动（P3）

- 之前：服务未运行打开工具页也启动 1.5 秒定时器，每次 `refresh()` 直接返回，定时器空转。
- 现在：新增 `startTimer()/stopTimer()`；`aboutToAppear` 仅在 `running` 时启动；`aboutToDisappear` 停止；`serviceChanged` 按 `running` 启停。

### 7. 日志页按钮改为「暂停刷新 / 继续刷新」（P3）

- 之前：「停止日志 / 启动日志」与 toast「已停止刷新日志 / 已恢复日志」易误解为停止内核日志；实际只暂停 UI 刷新。
- 现在：按钮显示「暂停刷新 / 继续刷新」，toast 为「已暂停日志刷新 / 已继续刷新日志」。真机已验证两态切换与日志 41 / 49 行显示。

### 8. 终端配置去 UTF-8 BOM、按钮样式去重、空复制/粘贴提示（P3）

- 之前：Windows 保存的 `key=value` 配置带 UTF-8 BOM，首行 key 被校验判为不支持；`−`/`+` 字体按钮存在重复样式；无选区复制仍 toast「已复制」、空剪贴板仍注入空粘贴。
- 现在：导入配置与 `applyConfig()` 均剥离 UTF-8 BOM；按钮样式去重；无选区复制提示「没有选中内容」、空剪贴板粘贴提示「剪贴板没有文本」并直接返回。1.1.13 真机已验证编辑页布局与非法配置 `bad = value` 被拒绝（toast「当前终端尚不支持配置项 bad」）。

### 9. 清理未使用状态与零调用构建器（P3）

- 删除 `Index.ets` 中无读写的 `@State statsRaw` 与零调用的 `@Builder ToolRow`，保留 `ToolRowAction`。

## 包与校验

| 文件 | 大小 | SHA-256 |
| --- | --- | --- |
| `E:\1\dist\HarmonyOS-sing-box-1.1.13-unsigned.hap` | 152,388,831 B | `2348F7483A70293D6CEC47BA25C3256066C97E734A052F9FB76E740DA1F51463` |
| `E:\1\dist\HarmonyOS-sing-box-1.1.13-signed.hap` | 153,612,243 B | `13316CE0DA98ACCD83AD69DB195DE37BC0C001DE76B38874C72940CFF8ADA7CA` |

- 同目录另有对应的 `.sha256` 文件（`<大写HEX>  <文件名>`，ASCII，两空格分隔）。
- 双内核：reF1nd `1.15.0-beta.2-reF1nd` + 官方 `1.15.0-beta.4`；`libentry.so` 73,744,104 B + `libkernel_official.so` 70,245,160 B + `libc++_shared.so` 1,262,504 B。
- `ets/modules.abc`：969,392 B，SHA-256 `AA9D53B00B559162867D16999A6D068139B32616FEDE4EA87A6A230351CBEAFF`（与本地编译产物一致）。
- `verify-release.ps1 -ExpectKernel dual`（unsigned `-AllowUnsigned` / signed）均 **PASS，0 警告**；`hap-sign-tool verify-app` **success**；**36 套** Node 回归全过（含新增 `audit-round29.cjs` 10/10，`audit-round28.cjs` 10/10，`audit-round27.cjs` 8/8，`audit-round26.cjs` 10/10）；7 个改动 ArkTS 文件 lint 均 `Lint Check: OK`。

## 真机验证摘要

- **1.1.12 巡检（修改前）**：系统通知权限弹窗允许；STUN 成功（`119.134.103.96:50457`，约 192 ms）；网络质量 HTTP/3 正常。
- **1.1.13 安装与版本**：`hdc install -r` 成功，保留原配置与订阅；设置 → 应用页显示 **1.1.13**。
- **终端配置**：编辑页布局正常；输入 `bad = value` 点应用被拒绝并 toast「当前终端尚不支持配置项 bad」，停留编辑页；随后取消，未改偏好。
- **日志页**：显示「暂停刷新」；点击后变「继续刷新」、状态「已暂停」、toast「已暂停日志刷新」；再点恢复「暂停刷新」、toast「已继续刷新日志」；日志 41 / 49 行。
- **VPN 启停冒烟**：启动后「已启动」、上传/下载速率、调试内存约 330 MB、连接隧道 1、红色停止按钮；停止后回未启动态与配置卡片。
- **结束状态**：仪表页配置卡片「订阅 · 远程订阅 · 更新于 2026-12-23 17:25」，服务停止，无遗留弹层。

## 尚未真机穷举 / 已知边界

- **Tailscale 修复（F29-1～F29-6）**：仅由源码断言与 Node 行为测试验证；真实 Tailscale 端点下的 100 项分享、SSH 后台退出通知、通知撤回、瞬时 IPC 失败恢复、收件箱 `inbox-read` 次数等尚未真机穷举。
- **终端配置 BOM / 空剪贴板**：仅静态断言；真机验证的是编辑页与非法配置拒绝，未逐一构造带 UTF-8 BOM 文件与空选区/空剪贴板。
- 内存不足报告 / 电源报告采集与内存限制下发仍未接入内核/系统接口，页面与开关已如实标注仅保存偏好。
- 「启用 Tailscale 通知」只控制 Tailscale 扩展通知；「在通知中显示实时网速」未接入已禁用。
- 在线更新未接入：更新来源/通道/GitHub Token/自动检查更新仅保存偏好，检查更新不联网。
- 远程控制协议尚未接入（页面有明示）；添加服务器仅本地保存。
- 既有未真机穷举项：OpenVPN 真实握手、真实订阅更新/用量/provider 失败路径、Tailscale 终端/SSH/Taildrop 实际链路、文件导出失败注入、恢复出厂/删除激活订阅等破坏性路径、长时任务与弱网切换等。
- reF1nd 内核在 VPN 扩展进程仍打印 `fswatch ... permission denied`（provider/rule-set 目录 watch），随后 `tun: started`、`sing-box started` 且 VPN 正常；属既有内核 fswatch 权限边界，本轮未改内核/原生库。
- HarmonyOS 对 `/proc` 可见性有限，内存详情页进程排行在真机上只列出本应用自身 1 项。
- 已签名包使用本机 DevEco 调试证书，仅对本机/已登记设备有效；其它设备请用 DevEco 自动签名或 AGC 证书重签。

## 升级建议

- 从 1.1.12（或更早）直接用 `hdc install -r` 覆盖安装 signed 包即可，无需清除数据；升级前建议自行备份重要自定义配置。
- 源码与测试：`E:\1\github`（`tools/audit-round29.cjs`、`tools/audit-round28.cjs`、`tools/audit-round27.cjs`、`tools/audit-round26.cjs`、`tools/test-tailscale-boundaries.cjs` 等）；完整审计/修复/构建/验收细节见同目录《00》～《06》。