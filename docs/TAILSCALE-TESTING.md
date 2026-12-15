# Tailscale 回归测试

截至作者基线 `b7203e3`，项目没有 Hypium/Jest UT、设备 ST 套件或测试 CI；原有自动检查主要是构建、`sing-box check` 和 `verify-release.ps1`。本特性沿用独立脚本方式：Go 标准 `testing`、Node 自带 `node:test` / `assert`，使用 DevEco 的 TypeScript 编译器运行真实 ArkTS 纯逻辑。没有新增包依赖或测试业务开关。

## 一条命令

```sh
# 使用构建双内核时准备的同版本源码与本地依赖替换，不会下载新版本或操作手机。
bash tools/test-tailscale.sh \
  --official-source /path/to/official17 \
  --ref1nd-source /path/to/ref1nd17

# 只改前端时可显式选择；这不表示完整回归通过。
bash tools/test-tailscale.sh --frontend-only
```

需要 Bash、Node >=24、Python 3 和匹配上游源码要求的 Go。默认使用 PATH 中的 Node，可用 `NODE_BIN=/path/to/node`；编译器默认位于 macOS DevEco 安装目录，可用 `ARKTS_TYPESCRIPT=/path/to/typescript`。两套 Go 源码必须先按 [BUILD](BUILD.md) 和 `tools/build-kernels.py` 准备好依赖；完整入口缺少任意一套时失败，不静默跳过。

结果默认在已忽略的 `harmony/Demo/entry/build/tailscale-tests/`，可用 `--reports DIR` 改位置：

- 每次前端运行使用独立 `arkts.*/`，保存编译后的完整纯逻辑模块、V8 数据、`lcov.info` 和日志，避免旧覆盖数据混入。
- `official/`、`ref1nd/` 保存 `coverage.out`、`functions.txt` 和可直接打开的 `coverage.html`；对应 `.log` 保存测试及跳过项。
- 默认 Go `-race -count=1 -timeout=120s`；失败、超时或覆盖率低于门槛均返回非零。常驻模拟器 fixture 默认跳过，需单独显式启用。
- TLS 检查和 gVisor 补丁的真实文件描述符回归包含在完整入口中；前端入口执行 TLS 检查，不运行 Go/gVisor。

单独定位 Go 用例：

```sh
bash tools/test-tailscale-go.sh /path/to/official17 \
  --run '^TestSSHInputRejectsEndedSession$' --coverage /tmp/tailscale-focused
```

有 `--run` 的局部覆盖不能代替完整门槛检查。

## UT、宿主集成与设备 ST 的边界

| 层次 | 自动入口／内容 | 不代表什么 |
| --- | --- | --- |
| 纯逻辑 UT | `test-tailscale-frontend.cjs`、`test-tailscale-review.cjs`、`test-tailscale-boundaries.cjs`：配置、持久化、终端、通知、控制器状态隔离；Go 的路径、分块、缓存与状态机测试 | 系统文件选择器、ArkUI 绘制、系统通知权限并未由 mock 验证 |
| 宿主集成 | `test-tailscale-go.sh`：真实 Unix socket/JSON、真实临时文件与权限、本地 SSH 握手、密钥校验、流与取消、真实上游 NetworkManager；端点和网络输入使用隔离 fixture | 不是手机 VPN 或真实 tailnet E2E；Darwin overlay 只选择 OHOS/Linux 的上游接口更新分支 |
| 构建／包检查 | 双内核交叉编译、HAP 构建、`verify-release.ps1 -ExpectKernel dual -AllowUnsigned` | 不替代手机权限、系统生命周期与网络可达性 |
| 设备 ST | [真机验证记录](TAILSCALE-PHONE-VALIDATION.md)及[实现状态](TAILSCALE-IMPLEMENTATION-STATUS.md) | 只有实际设备和网络证据才记通过；审批、过期密钥等未满足环境条件的分支保持未验收 |

ArkUI 控制器的方法按名称和语法 token 提取后执行真实方法体，不依赖行号。提取失败会让测试失败；这些用例不计入整个页面覆盖率。纯逻辑完整模块由同一编译器转换并记录生成代码覆盖率，不是 ArkTS 编译器本身的覆盖率，也不是整包覆盖率。

## 覆盖策略与门槛

2026-12-13 完整运行：前端 **14 组通过**；两套依赖各 **33 项顶层 Go 测试通过**（另各 15 个表驱动子例），常驻 fixture 各跳过 1 项；TLS 和 gVisor 2 项通过。Go 总语句覆盖从 74.2% 提升到 **78.7%**，总分母含兼容远端与 WARP 注册代码，不含 OHOS C ABI、上游网络库或 ArkUI。

| 范围 | 实测 | 自动门槛 |
| --- | --- | --- |
| ConfigFiles、TailscaleNotificationPreferences、TailscaleTerminal 三个完整纯逻辑模块 | 行／V8 分支／函数均 100% | 均 100%；LCOV 缺模块也失败 |
| network_model.go | 96.30% 语句 | 95% |
| network_monitor.go | 85.53% 语句 | 85% |
| tailscale.go | 77.22% 语句 | 75% |
| tailscale_jobs.go | 84.18% 语句 | 83% |
| tailscale_paths.go | 92.86% 语句 | 90% |
| tailscale_remote.go | 76.01% 语句 | 75% |
| Unix 服务 `serve`、上传 `uploadChunk` | 100% 语句 | 100% |
| 会话操作 `handleJob` | 至少 95% 语句 | 95% |

门槛在 `tools/check-tailscale-coverage.cjs`，以功能风险和当前已覆盖行为设定。正常新增逻辑应补相应失败／边界用例；不能用降低门槛或排除新代码处理回归。Go 原生工具只提供语句覆盖，Node V8 分支覆盖也不等于所有原子条件覆盖。以下关键判定另外用表驱动方式验证条件独立变化，没有声称全项目 MC/DC。

| 风险／判定 | 用例与预期 |
| --- | --- |
| 端点上下文（6 条 AND） | 以合法目录/tag/代次/revision、运行且未销毁为真基线；只改变其中一个因素，结果分别变假，再恢复为真。明确的 MC/DC 表 |
| 通知发布与异步重入 | 分别关闭应用开关、系统许可、定时器；WantAgent 等待期间分别切换开关、定时器、epoch，均不发布；成功路径验证 inbox、SSH、cancel 的回跳参数 |
| SSH 前台通知 | 前台刚查看不发；单独变为后台或超过查看窗口则发；结束通知只在后台发。系统实际显示／点击仍属设备 ST |
| 收件箱 | 首次空列表返回；待收文件或发送队列非空时保留；缺快照继续加载；只有前台且详情打开才标已读；乱序、切端点、切内核、服务重启、确认框延迟不会作用于新上下文；错误可见 |
| 文件分块与重放 | 0 字节；64 KiB−1／等于／+1；非法 base64；负／超前／超声明大小 offset；同内容重放不增加进度，不同内容拒绝；未完成不可提交，成功提交可重复 |
| 文件失败与取消 | 暂存目录被文件占用、端点消失、发送失败、下载源消失／错 offset／EOF；清理暂存文件；取消打断阻塞读取；取消后不继续上传／下载 |
| 会话边界 | SSH 32、发送 128、下载 8 的上限／上限+1；完成后释放名额；160 项历史优先淘汰最早完成任务，保留活动任务；错端点、旧代次、缺失 ID、停服拒绝操作 |
| SSH 输入与尺寸 | 非 SSH、非法 base64、64 KiB 边界、队列满、已结束且队列仍可写；rows/cols 分别为 −1、0、1、1000、1001，四条越界条件各自可独立拒绝；未就绪拒绝 resize |
| 私有协议与恢复 | 畸形 JSON、超 256 KiB 帧不挂起也不破坏后续 status；socket 0600；第二个内核不能替换活跃 socket；普通无端点 VPN 不创建 socket |
| 终端与持久化 | 配色合法／非法；palette 0、255 及 −1、256、非整数、非法色；字号 8、32 及越界、NaN/Infinity；全部光标类型；浅深色、主题字体开关独立；缺失／损坏／null／部分偏好；写失败关闭文件、不替换原文件 |
| 配置备份与订阅 | 后缀、正反斜线、内部 JSON 各自拒绝；provider 越界、嵌套、目录／缺失文件；递归清理与复制失败；不带身份／私钥／Taildrop；full/nodes、模式迁移、更新失败及普通订阅手改保留 |

两套 OHOS 原生内核重编和完整 HAP 构建通过；新 HAP 的 ZIP CRC、双内核发布自检通过（0 项警告），包内版本确认仍为 `1.0.6 / 1000006`。这些构建与包检查日志也保存在上述结果目录。

新增测试曾在修复前实际触发 `TestSSHInputRejectsEndedSession` 失败：已取消 context 和空输入队列同时可选，`select` 可能接受新输入。现已在入队前检查取消状态，并保留回归，两个内核依赖下通过。

## 设备与发布检查

改变 ArkUI、通知／WantAgent、VPN 生命周期、文件选择器或原生平台接口时，按受影响范围在设备上复测；不要把宿主覆盖数字当作系统行为验收。至少检查登录返回及身份恢复、网络连通、文件哈希、SSH、通知点击回跳和前台抑制。涉及破坏性账户条件时使用专门测试身份，审批／密钥过期仍需真实条件。

源码与本次特性提交保持作者的 `1.0.6 / 1000006`，两个版本文件与 `b7203e3` 一致；版本由作者发版时修改。此前手机上的 `tailscale.9` 是历史调试包，不据此改变仓库版本或自动降级覆盖手机。本特性按一个提交范围整理，版本由作者发版时决定。
