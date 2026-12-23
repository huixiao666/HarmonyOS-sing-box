# 1.1.14 发布说明（WHATS-NEW · 第 30 轮）

**版本**：`1.1.14`（`versionCode 1000024`） · **包名**：`com.singuedene.singbox` · **真机验证**：HUAWEI nova 16 SE（HarmonyOS 7.0.0.111 / API 26）

本轮在 1.1.13 基础上继续做第 30 轮源码深挖，聚焦 **Tailscale 终端轮询定时器、SSH 会话创建/取消/选择竞态、终端偏好复制与保存失败回滚**，共修复 6 组问题（F30-1～F30-6）；重新构建 1.1.14 并覆盖安装到真机，完成版本、终端配置页、非法配置拒绝与 VPN 启停冒烟复验。

## 本轮修复

### 1. 终端输出在就绪前切换会话后不再更新（F30-1，P2）

- **现象**：新建 SSH 会话后、终端页面尚未加载完成时切到另一个会话，再切回来；终端只显示/刷新一次，之后不再输出新内容（实际 WebView 与 shell 仍在，只是 UI 轮询定时器没了）。
- **原因**：`TailscaleTerminalView.aboutToAppear()` 无条件启动 300 ms 定时器；`activeChanged()` 在非激活时清掉定时器；若此时 `ready=false`，`activeChanged(true)` 调用 `resumePolling()` 会直接返回不重建；旧 `onReady` 只 `poll()` 一次，不启动定时器。
- **修复**：`aboutToAppear()` 不再裸建定时器，只调用 `resumePolling()`；`onReady` 改为 `this.configure(); this.resumePolling();`；定时器统一只在 `alive && active && ready` 后创建，隐藏/未就绪视图零空转。

### 2. SSH 新会话与轮询竞态导致重复会话项/重复终端视图（F30-2，P2）

- **原因**：`connectSSH()` 收到 `ssh-start` 结果后无条件 `this.jobs = this.jobs.concat([job])`；若 1.5 s 轮询已先把同一会话写入状态，列表会出现两个相同 ID，`ForEach` 重复 key。
- **修复**：追加前按 `ID` 检查，已存在则保留轮询版本、不再追加。

### 3. 服务切换期间在途任务取消打到新服务，旧服务残留孤儿任务（F30-3，P2）

- **原因**：`startPing()`、`connectSSH()` 与 Taildrop `sendFiles()` 的 `onCreated` 回调在 `await` 后使用实时 `this.client` 取消任务；如果期间发生服务/内核目录切换，`this.client` 已指向新目录，取消请求打不到旧服务，旧 ping/SSH/上传任务残留。`sendFiles()` 的失败提示与收尾也没有做上下文判断，旧上下文错误会显示到新页面。
- **修复**：三个流程都冻结发起时的 `client` 用于创建与补偿取消（`file-create` 回调改用 `contextClient(context)`）；`sendFiles()` 的 catch 与收尾统一用 `isCurrent(context)` 守卫。

### 4. 终端偏好浅拷贝共享数组，修改副本污染原偏好（F30-4，P3）

- **原因**：`copyTerminalPreferences()` 直接复用 `fonts` 与 `remembered` 数组引用，后续对副本 push/修改会反向修改原偏好。
- **修复**：逐项复制 `fonts` 和 `remembered` 条目（对象也新建）。

### 5. 终端设置保存失败界面仍显示未落盘值（F30-5，P3）

- **原因**：主题点选、字号增减、字体导入都是先改 `this.preferences` 再 `save()`；保存校验/写盘失败时只 toast，内存仍保留未保存的值。
- **修复**：`save()` 失败时重新 `loadTerminalPreferences(this.directory)` 回到磁盘已保存状态，再 toast 错误。

### 6. 活动 SSH 会话 ID 失效后终端区空白（F30-6，P2）

- **原因**：服务重启或会话被远端结束后 `activeSessionID` 可能残留旧 ID；入口用 `activeSessionID || sessions()[0].ID`，旧非空 ID 阻止回退，所有终端视图都是 `Hidden`，终端区显示空白。
- **修复**：新增 `ensureActiveSession()`：当前 ID 不在 `sessions()` 时回退首个 SSH 会话或 `''`；`refresh()`、`serviceChanged()`、通知打开、设置返回与“SSH 会话”入口全部接入。

## 真机验证摘要（1.1.14 signed 覆盖安装）

- 安装：`hdc install -r HarmonyOS-sing-box-1.1.14-signed.hap` 成功，原配置/订阅保留；设置 → 应用显示「应用版本 **1.1.14**」。
- 终端配置页：浅色/深色主题列表正常，原选中 `Paper`；点击 `Solarized Light` 保存成功并勾选切换，点回 `Paper` 恢复原状。
- 自定义配置：输入非法 `bad=value` 点「应用」被拒绝，toast「当前终端尚不支持配置项 bad」并停留编辑页；点取消退出未改偏好。
- VPN 冒烟：仪表页启动显示「已启动」、上传/下载卡片、内存约 377 MB、隧道 1、红色停止按钮；点击停止回到停止态与配置卡片；最终服务保持停止。
- **范围说明**：F30-1～F30-3、F30-6 的 Tailscale 运行态路径与 F30-4/F30-5 失败注入由 Node 源码/行为测试锁定；本轮真机未接入真实 Tailscale 控制端，未进入 SSH 终端/工具页逐项复验。

## 验证与产物

| 项目 | 结果 |
| --- | --- |
| Node 离线回归 | **37 套全部通过**（新增 `audit-round30.cjs` 7/7；`audit-round26`～`audit-round29` 版本断言适配 1.1.14 / 1000024） |
| ArkTS lint | 4 个改动文件均 `Lint Check: OK` |
| unsigned HAP | `BUILD SUCCESSFUL in 30 s 981 ms`；`verify-release.ps1 -ExpectKernel dual -AllowUnsigned` PASS（0 警告） |
| signed HAP | `BUILD SUCCESSFUL in 20 s 661 ms`；`verify-release.ps1 -ExpectKernel dual` PASS（0 警告）；`hap-sign-tool verify-app` success |
| 内核 / native | 未重新编译：reF1nd `1.15.0-beta.2-reF1nd` + 官方 `1.15.0-beta.4`；`ets/modules.abc` 970,580 B 与本地编译产物一致 |

| 包 | 大小 | SHA-256 |
| --- | --- | --- |
| `E:\1\dist\HarmonyOS-sing-box-1.1.14-unsigned.hap` | 152,390,019 B | `C6D979A7AFA2A770F49F4C5B8AA719C8C3569384D3C6D82B543CA4CEAF35245C` |
| `E:\1\dist\HarmonyOS-sing-box-1.1.14-signed.hap` | 153,611,057 B | `AA5848CEA4B22D2D14AA6E3A40CB65DE6CFFC9791E3D8E0C4842BD68F6761B4E` |

## 已知边界（如实说明）

- 本轮未改 native/内核、配置/订阅格式与权限；1.1.13 的 F29-1～F29-9 修复全部保留。
- Tailscale 真实控制端/多 SSH 会话/服务切换竞态、终端偏好存储失败注入仍未真机穷举，详见 `04-回归测试与功能验收清单.md` 第 4 节。
- 内存不足/电源报告采集、在线更新、远程控制协议、Tailscale 实时网速通知仍未接入（页面按原说明标注）；reF1nd `fswatch permission denied` 仍为非阻塞内核日志边界。
- 更新方式：从 1.1.13（或更早）直接用 `hdc install -r` 覆盖安装 signed 包即可，无需清除数据；升级前建议自行备份重要自定义配置。