# 1.0.3 更新说明（稳定性 / 后台保活 / 鸿蒙化 收尾）

版本：`1.0.3`（versionCode 1000003，双内核 alpha.16）
产物：`HarmonyOS-sing-box-1.0.3-alpha16-dual-unsigned.hap`（未签名，装前需 DevEco 自动签名）

这是 1.0.2 之后的一次**集中收尾**：后台保活、防崩溃、数据体积、聊天页主题、鸿蒙化 UI、性能，全部合并进 1.0.3 这一个版本。

---

## 一、后台保活（VPN 不再“悄悄断掉”）

### 1. 状态心跳

扩展每 2 秒写 `<内核目录>/vpn-state.json`：

```json
{"ts":1700000000000,"since":1700000000000,"phase":"running","kernel":2,"restarts":0,"msg":""}
```

- `phase`：`starting` / `running` / `failed` / `stopped`；
- 界面每秒对一次心跳，超过 12 秒判定扩展被回收；
- App 重新打开时直接还原「VPN 其实还开着」，不再误显示「未启动」；
- `files/vpn-desired.json` 记住用户意图，进程被杀后再打开 App 会自动恢复。

### 2. 看门狗自动重连

- 心跳连续丢失 → `stopVpnExtensionAbility` + `startVpnExtensionAbility` 整会话重建（tun fd 一起换新）；
- 15 秒节流、最多 3 次；稳定运行 2 分钟清零配额；
- 重连失败保留 `desired=true`，下次打开 App 继续尝试。

### 3. 扩展生命周期加固

- `onDestroy` 先 `sbStop()` 停内核，再销毁 VPN 连接，并清掉所有 `setInterval`；
- 启动时发现同进程残留的 Go 内核，先 `sbStop()` 再开新会话（旧实现会「已连接但没网」）；
- `create()` 失败退避重试 3 次；
- `protectProcessNet()` 失败重试 5 次，仍失败**不启动内核**（避免 tun 自环、协程暴涨）；
- 内核启动失败用同一个 tun fd 再试 2 次，仍失败才上报 `failed`，界面立刻收掉空转 VPN。

### 4. 长时任务

- `ohos.permission.KEEP_BACKGROUND_RUNNING` + `backgroundModes: ["dataTransfer"]`；
- 退后台且 VPN 开着时申请长时任务，回前台释放；
- 系统因低流量取消时最多补申请 2 次；
- **每 8 分钟主动续期一次**，避开 `dataTransfer` 10 分钟无进度就取消的规则。

### 5. 重连预算（防反复拉起）

`files/vpn-restarts.json` 记录最近 10 分钟的重连时间；超过 5 次就暂停自动重连并提示，用户手动启动会清零。

### 6. 真机锁屏验证（CAS-AL50 / HarmonyOS 7.0.0.111）

锁屏 10 分钟，前后对比：

| 时间点 | 系统时间 | `vpn-state.ts` | 扩展 PID | 内核 PID | phase | restarts |
|---|---|---|---|---|---|---|
| 锁屏前 | 1796703760 | 1796703759281 | 35083 | 35073 | running | 0 |
| 锁屏 5 分钟 | 1796704070 | 1796704068781 | 35083 | 35073 | running | 0 |
| 锁屏 10 分钟 | 1796704375 | 1796704374414 | 35083 | 35073 | running | 0 |

- 进程 PID 完全没变，扩展没有被杀、没有重启；
- 心跳始终只差 1～2 秒；
- `vpn-test.log` 没有新的 `onCreate` / `onDestroy`；
- 唤醒后 VPN 图标、节点延迟仍在。

---

## 二、防崩溃

- `appRecovery.enableAppRecovery(ALWAYS_RESTART, SAVE_WHEN_BACKGROUND, SAVE_WITH_FILE)`：JS/C++ 崩溃、冻屏后自动拉起 Ability；
- `errorManager.on('error')` 把未捕获异常写入 `files/ui-crash.log`（256 KB 自动轮转）；
- **崩溃环保护**：`files/recovery.json` 记录 10 分钟内恢复次数，超过 3 次就不再自动恢复，避免无限重启；正常手动启动清零；
- 崩溃重启后 `restoreVpnState()` 会还原 VPN 状态、必要时自动拉起扩展。

---

## 三、数据体积不再无限增长

| 文件 | 处理 |
|---|---|
| `kernel.log` | 运行期每 30s 检查，超过 4 MB 只保留尾部 512 KB（sing-box 用 `O_APPEND`，截断不失效） |
| `kernel.prev.log` | 启动轮转后裁到 256 KB |
| `go-stderr.log` | 超过 1 MB 裁到 128 KB |
| `vpn-test.log` | 超过 512 KB 轮转 `.1`，运行期再裁 |
| `cache.db` | 超过 8 MB 在下次启动前删除重建 |

- 裁剪覆盖 **ref1nd / official 两套内核目录**（1.0.3 早期只裁当前内核，另一个内核的旧日志能到 5 MB）；
- 设置 → 核心新增「日志大小」，工作目录新增「清理日志」（运行中也能清，只截断日志，不动配置/订阅/规则集）。

真机数据：`数据大小 4.2 MB / 日志大小 832.6 KB`（两套内核合计），稳定不再上涨。

---

## 四、聊天页（deepseek-chat-api）

- 标题栏「主题 · 跟随系统 / 浅色 / 深色」三档循环，持久化到 `ui-settings.json`；
- 修掉了「切浅色只改标题、页面不刷新」的问题：先读 `localStorage['chat-demo:theme-preference']` 对比，真变了才写值并 `refresh()`；
- 冷启动保持选择（`aa force-stop` 后重启验证：标题「主题 · 浅色」+ 页面浅色）；
- 文件预览页右上角「导出」，可把 `providers/订阅.nodes.json` 等存到系统「下载」，文件管理器 / MT 管理器可打开。

---

## 五、鸿蒙化 UI

| 项 | 改动 |
|---|---|
| 开关 | 仪表/服务页自绘 iOS 风格开关 → 系统 `Toggle(ToggleType.Switch)` |
| 弹层材质 | 24 个弹层全部加 `backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)` 毛玻璃 |
| 按压反馈 | Tab、设置行、状态栏圆钮加 `clickEffect`（系统水波纹/回弹） |
| 底栏 | 0.5vp 顶部发丝线 |
| 深浅色 | 跟随系统（资源 base/dark，不强制 colorMode） |

---

## 六、性能

| 项 | 原来 | 现在 |
|---|---|---|
| `ctxDir()` / `filesRoot()` | 每次 `getContext` + `exists`/`mkdir` | 缓存，切内核才失效 |
| 日志页 | 每 500ms 读 512 KB | 先 `stat` 比大小，没变跳过；刷新 1s |
| 网卡统计 | 每 500ms 一次异步调用 | 900ms 限流 |
| 分组刷新 | 每 2s 请求 `/proxies`（所有 Tab） | 只在仪表页刷新 |

---

## 七、验证

- `hvigorw assembleHap`：BUILD SUCCESSFUL；
- `tools/verify-release.ps1`：PASS（结构 / 双内核 / 配置净化 / 敏感串 / 未签名）；
- 真机：1.0.3 覆盖安装、启动、VPN、锁屏 10 分钟、聊天主题、文件导出、数据清理均验证通过。

## 八、已知限制

- 厂商「应用启动管理 / 省电策略」如果强制限制后台，任何应用层手段都无法 100% 保证不被杀；本版靠长时任务续期 + 心跳看门狗 + 崩溃恢复把概率降到最低，建议在系统设置里允许本应用后台活动；
- 崩溃发生在 `enableAppRecovery` 之前的启动极早期时，仍可能直接退出；
- `dataTransfer` 长时任务在深度休眠时可能被系统挂起，唤醒后会自动恢复；
- 发布包未签名，需用 DevEco 自动签名或 AGC 调试证书签名后安装。
