# 1.1.12 发布说明（WHATS-NEW · 第 28 轮）

**版本**：`1.1.12`（`versionCode 1000022`） · **包名**：`com.singuedene.singbox` · **真机验证**：HUAWEI nova 16 SE（HarmonyOS 7.0.0.111 / API 26）

本轮在 1.1.11 真机巡检基础上继续「边找边改」：重点修正“文案承诺与实现不一致 / 假开关”，修补 toggle 与子页路由兜底，并清理不可达的旧服务浮层死代码；重新构建后以 1.1.12 覆盖安装并完成真机复验。

## 本次修了什么

### 1. 内存不足报告页：如实说明尚未接入（P2）

- 之前：页面写「启用内存限制后，当服务内存超出限制时，您将会收到报告」「您也可以手动触发收集报告」，但页面没有手动触发按钮，报告区固定「空」，开关仅保存 `ui-settings.json`，不会向内核下发参数。
- 现在：报告区显示「暂未接入」；说明改为「当前 HarmonyOS 版尚未接入内存不足报告采集；下方开关仅保存偏好，不会限制内核内存，也不会生成报告。」；开关副标题改为「仅保存偏好：当前版本未向内核下发内存限制参数。」。
- 真机：文案正确显示；开关切换（开→关）并恢复原状态。

### 2. 电源报告页：移除「每次运行服务都会保存一份报告」（P2）

- 之前：开关副标题承诺「每次运行服务都会保存一份报告」，实际 `powerReport` 仅保存偏好、不会生成报告。
- 现在：副标题改为「仅保存偏好：当前版本不会在服务运行时生成电源报告」；报告区「暂未接入」并说明「当前 HarmonyOS 版尚未接入电源报告采集；此页仅保留开关偏好。」。
- 真机：文案正确显示。

### 3. 应用页通知/更新设置：如实标注作用范围与未接入项（P2）

- 通知：
  - 「启用通知」实际只控制 Tailscale 登录、Taildrop、SSH 通知，改为「启用 Tailscale 通知」并写清关闭后会撤回已发布通知；
  - 「在通知中显示实时网速」没有任何运行时实现，改为置灰禁用并说明「HarmonyOS 通知栏不支持自定义实时网速，当前版本未接入」。
- 更新设置：
  - 「自动检查更新」增加副标题「仅保存偏好：当前版本未接入在线更新检查」；
  - 更新区底部新增总说明「更新来源 / 通道 / Token / 自动检查更新仅保存偏好；当前版本未接入在线更新，检查更新不会联网。」；
  - GitHub Token 对话框说明改为「仅保存偏好：当前版本未接入 GitHub 更新检查，Token 不会发送到网络」；
  - 点击「检查更新」toast 改为「当前 1.1.12 · Beta 通道；当前版本未接入在线更新，请安装新版本安装包」。
- 真机：通知区文案/置灰开关、Tailscale 通知开关切换、更新区总说明、Token 对话框、检查更新 toast 均验证通过。

### 4. 核心页「禁用弃用警告」如实标注仅保存偏好（P3）

- 副标题改为「仅保存偏好：当前内核未提供关闭弃用警告的开关」。真机已复验。

### 5. 崩溃报告页说明与实际查询能力一致（P3）

- 说明由「当遇到崩溃时，您将会收到报告。」改为「展示系统 FaultLogger 最近 20 条 JS / C++ 崩溃记录，进入页面时刷新。」。真机已复验。

### 6. toggle 未知 key 不再兜底改写电源偏好（P3）

- `toggleValue()` 为 `'power'` 增加显式分支、未知 key 返回 `false`；`setToggle()` 为 `'power'` 增加显式分支、未知 key 直接 `return` 不保存。已知开关行为不变（真机内存限制、Tailscale 通知开关切换正常）。

### 7. `SubPage()` 为电源报告提供显式分支（P3）

- 旧 `else { PowerReportPage() }` 会让未知子页显示空白标题+电源报告；改为 `else if (this.subPage === 'power') { this.PowerReportPage() }`。

### 8. 删除不可达且误导的旧 `Service()` 浮层死代码（P3）

- 旧浮层从未可打开（`showService` 无置 true 路径），却保留「启动服务时会自动开启系统代理」过时说明和 `SwitchDot(6)` 直启 VPN 分支；已删除 `showService`、旧构建器、渲染/返回键/SettingRow action 1 分支、`SwitchDot(6)` 与 key 6 分支。设置 → 服务页（`SubPage('service')`）真机复验正常。

## 包与校验

| 文件 | 大小 | SHA-256 |
| --- | --- | --- |
| `E:\1\dist\HarmonyOS-sing-box-1.1.12-unsigned.hap` | 152,387,895 B | `0D9A57D156E14967E605F00B818E295D07211AE250575D95BF8D5448EDDC24C3` |
| `E:\1\dist\HarmonyOS-sing-box-1.1.12-signed.hap` | 153,613,178 B | `D553780CB3650E0E466A8A2D109B1CADFF813F06E6184808759FA0B72737BA26` |

- 同目录另有对应的 `.sha256` 文件（`<大写HEX>  <文件名>`，ASCII，两空格分隔）。
- 双内核：reF1nd `1.15.0-beta.2-reF1nd` + 官方 `1.15.0-beta.4`；`libentry.so` 73,744,104 B + `libkernel_official.so` 70,245,160 B。
- `ets/modules.abc`：968,456 B，SHA-256 `82563C90BF314B9A397C657D88D0F4F1EB31675D38901BA1A8E83CFB723DC792`（与本地编译产物一致）。
- `verify-release.ps1 -ExpectKernel dual`（unsigned `-AllowUnsigned` / signed）均 **PASS，0 警告**；`hap-sign-tool verify-app` **success**；**35 套** Node 回归全过（含新增 `audit-round28.cjs` 10/10，`audit-round27.cjs` 8/8，`audit-round26.cjs` 10/10）；ArkTS linter `Lint Check: OK`。

## 真机验证摘要（1.1.12 signed 覆盖安装）

- 安装：`hdc install -r` 成功，覆盖安装保留原配置与订阅；设置 → 应用页显示版本号 **1.1.12**。
- 应用页：通知区「启用 Tailscale 通知」与禁用「在通知中显示实时网速」文案正确；更新区总说明、GitHub Token 对话框、检查更新 toast 均正确；Tailscale 通知开关切换恢复。
- 工具页：内存不足报告/电源报告显示「暂未接入」与边界说明；内存限制开关切换恢复；崩溃报告显示 FaultLogger 新说明。
- 核心页：Beta 版设置「禁用弃用警告」副标题正确。
- 服务页：删除旧浮层后设置 → 服务仍正常打开。
- 1.1.11 巡检复核：工作目录浏览/`abc` 子目录/`kernel.log` 预览、Chat WebView 主题循环、终端配置页、远程服务器添加/删除均正常，测试后数据恢复原状。
- 结束状态：仪表页配置卡片「订阅 · 远程订阅 · 更新于 2026-12-23 17:25」，服务停止，无遗留弹层。

## 尚未真机穷举 / 已知边界

- 内存不足报告 / 电源报告采集与内存限制下发仍未接入内核/系统接口，页面与开关已如实标注仅保存偏好。
- 「启用 Tailscale 通知」只控制 Tailscale 扩展通知；「在通知中显示实时网速」未接入已禁用。
- 在线更新未接入：更新来源/通道/GitHub Token/自动检查更新仅保存偏好，检查更新不联网。
- 远程控制协议尚未接入（页面有明示）；添加服务器仅本地保存。
- 既有未真机穷举项：OpenVPN 真实握手、真实订阅更新/用量/provider 失败路径、Tailscale 终端/SSH/Taildrop 实际链路、文件导出失败注入、恢复出厂/删除激活订阅等破坏性路径、长时任务与弱网切换等。
- reF1nd 内核在 VPN 扩展进程仍打印 `fswatch ... permission denied`（provider/rule-set 目录 watch），随后 `tun: started`、`sing-box started` 且 VPN 正常转发；属既有内核 fswatch 权限边界，本轮未改内核/原生库。
- HarmonyOS 对 `/proc` 可见性有限，内存详情页进程排行在真机上只列出本应用自身 1 项。
- 已签名包使用本机 DevEco 调试证书，仅对本机/已登记设备有效；其它设备请用 DevEco 自动签名或 AGC 证书重签。

## 升级建议

- 从 1.1.11（或更早）直接用 `hdc install -r` 覆盖安装 signed 包即可，无需清除数据；升级前建议自行备份重要自定义配置。
- 源码与测试：`E:\1\github`（`tools/audit-round28.cjs`、`tools/audit-round27.cjs`、`tools/audit-round26.cjs`、`tools/audit-round25.cjs` 等）；完整审计/修复/构建/验收细节见同目录《00》～《06》。