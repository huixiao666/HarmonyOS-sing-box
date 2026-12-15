# Tailscale 移植与 HAP 交付状态

2026-12-13 · 源码版本保持作者基线 **1.0.6 / 1000006**，本特性不修改版本。下文 **1.0.7-tailscale.9 / 1000015** 是先前调试验收包的历史标识。对应[原始分析报告](TAILSCALE-PORT-REPORT.md)的 01–24，各条目已有实现路径；24 使用限定指令的兼容实现。“已有实现”不等于所有真实网络功能均已验收。

本轮按安卓原版重新对齐本机流程与鸿蒙界面：移除管理 API 连接表单，工具页自动发现本机端点，未登录显示状态、打开登录页面和二维码弹窗。使用用户实际订阅，在安卓原版和鸿蒙官方／reF1nd 两个本机内核验证到真实 NeedsLogin 与认证 URL；鸿蒙二维码和系统浏览器跳转通过。详见[安卓对齐与真实配置验证](TAILSCALE-ANDROID-ALIGNMENT.md)。

tailscale.1–8 均已被当前包替代。tailscale.3 修复了 Go 启动、动态 TLS 与 ArkWeb，但其模拟器联调使用虚构 daemon，未覆盖本机 Tailscale 初始化。本轮进一步修复 OHOS 沙箱拒绝 Linux netlink 导致的真实启动失败。[旧模拟器记录](TAILSCALE-EMULATOR-VALIDATION.md)仅保留为历史证据。当前真机验收范围见下表；各项实现与实测证据分别说明。

**真机更新**：USB ALN-AL00 / API 26 已通过 DevEco 官方 CLI 签名安装 tailscale.5，并修复 gVisor TUN fstat 权限及 VPN 派生配置端口冲突。官方内核已在真机 VPN 扩展进入 running，工具页跨进程自动发现端点，真实 NeedsLogin、二维码与浏览器跳转通过。本轮用户完成登录后，真实直连 Ping、HTTP 200、正常重启和覆盖安装后的身份恢复均通过。tailscale.6 修复断线后残留 running 标记；此前间歇性扩展退出尚未完整归因。详见[登录返回排查](TAILSCALE-LOGIN-RETURN-DEBUG.md)。reF1nd 真机与未列为通过的分支仍未验收。

**最终真机回归**：已验证双向 Taildrop（文本、空文件、二进制大小及 SHA-256）、打开／另存／系统分享、接收进度及取消、出口状态行选择与清除、真实 SSH 输入／中文／ANSI／PTY resize／多会话／退出码／错误主机密钥拒绝、主题与字体渲染、配置导入及校验。tailscale.7–9 修复选择器 URI 读取、SSH 错误误显示 exit 0、后台误标已读，以及通知 WantAgent 参数；Taildrop／SSH 通知点击回跳、SSH 前台抑制及后台对照均在真机通过。测试文件、字体、偏好、会话及临时节点已清理，手机保留原配置与登录。

**评审后修复（未重新安装真机）**：跨端点文件请求绑定运行上下文、网络监视同步上游、无名端点隔离、配置备份范围、明确订阅模式、无端点控制服务隔离、通知开关及紧凑 IPC 等已修复，双内核各 25 项 race、行为回归及新双库 HAP 构建／发布检查通过。详细取舍、修复规格和证据见[评审修复清单](TAILSCALE-REVIEW-FIXES.md)。

## 本轮补齐范围

在 tailscale.1 的状态、登录、设备和出口基础上，补齐 Ping、Taildrop、系统分享与通知、SSH、多会话及终端设置，修复完整配置 URL 被提取成节点而丢失 endpoints 的问题。当前正常入口只使用本机内核；保留的远端协议适配仅有独立测试。

| 编号 | 功能 | 当前实现与验证边界 |
|---|---|---|
| 01 | 端点发现 | 持有真实 Box 的进程订阅端点，经私有 IPC 提供全量快照；无端点不显示本地端点行。socket 状态测试通过。 |
| 02 | 多端点／导航 | 本机目录与按 tag 导航已接入，切换取消旧订阅，同目标可复用会话。旧版本两个端点切换有 fixture 记录；本轮真实配置自动发现 ts-ep。管理 API 地址、密钥、记住目标及自动恢复远端连接 UI 已移除。 |
| 03 | 后端状态 | 七个已知状态、未知状态和对应颜色均接入。双内核真实 NeedsLogin 通过；官方内核真机 NeedsLogin → Starting → Running 有真实日志，其余异常状态仍按项验证。 |
| 04 | 登录与批准 | 真实认证 URL、系统浏览器、二维码弹窗通过；用户已在真机完成账户登录并进入 Running。等待批准、按 tag 回跳和通知代码已接入，额外管理批准情形尚未单独测试。 |
| 05 | 重新认证／登出 | 根据本地接口和远端版本能力显示，避免把旧 reF1nd API 6 当成支持重新认证。命令带运行代次。 |
| 06 | 此设备／网络 | Running 时显示 self、tailnet 名称和详情复制。真机真实网络、MagicDNS、IPv4/IPv6、系统及密钥状态与 Mac 控制面核对通过。默认 hostname 回退为 sing-box-ohos，显式配置优先。 |
| 07 | 用户／peer 分组 | 使用内核真实用户分组与在线排序。真机设备列表和在线标记通过；远端字段转换另有回归测试。 |
| 08 | 设备徽标 | 在线共享、出口、SSH、密钥过期／30 天提醒／禁用过期分别着色。 |
| 09 | 设备详情 | 地址、MagicDNS、主机名、系统、密钥、最后可见及能力信息接入；地址可复制。 |
| 10 | 出口选择／清除 | 搜索、排除 self、按 stableID 选择和清除。真机从顶部状态行核对当前出口及清除结果通过；实际公网 egress 尚未验收。 |
| 11 | Ping | 可取消的内核 Ping 流、Direct／PeerRelay／DERP、错误、最近 30 点；退页取消。真机真实 peer 直连 58.9 ms；其他路径仅有模拟器／回归覆盖。 |
| 12 | 从设备发文件 | 多文件选择与拖放，限制在线且可接收的非本机 peer。真机系统选择器多选三份文件发送到 Mac，大小与 SHA-256 一致；拖放未单独实机验收。 |
| 13 | 系统分享进入 | ShareExtensionAbility 接收单／多文件、文本和链接，选择 Running 端点及 peer。真机系统预览器分享进入 sing-box 后发送到 Mac，副本哈希一致；其余无目标／无服务分支保留实现及编译验证。 |
| 14 | 发送队列 | 按端点、发送批次和文件显示状态，最多 4 个并发发送；取消单个／批次、移除记录。已提交的文件由 Go 服务持有，离开页面继续发送。队列上限及取消测试通过。 |
| 15 | 接收进度 | 按 senderID／名称显示与取消。真机真实 peer API 限速传输出现进度，点击取消后条目移除且发送端收到接收端取消的 HTTP 响应。 |
| 16 | 已收文件 | 真机文本、空文件、二进制另存后大小及 SHA-256 一致；系统打开与双向系统分享通过；清空测试收件箱通过。下载偏移、重试另有回归测试。 |
| 17 | 已读／失败／通知 | 工具及端点标记、通知与按 tag 回跳。真机后台来件保留未读，点击真实 Taildrop 通知进入对应收件箱；只有前台实际查看收件箱才标已读。拒绝通知时仍更新应用内状态；发送通知停止动作未单独实机验收。 |
| 18 | SSH 入口 | 设备按钮、peer 长按、端点长按和多目标选择，仅允许有 host keys 的在线 peer。 |
| 19 | SSH 选项 | root／xterm-256color 默认值、用户名和终端类型持久化、快速连接；记忆按目标、端点和 stableID 隔离。真机表单默认值、保存与再次加载通过；跨内核隔离未单独实测。 |
| 20 | 交互终端 | 真机通过临时受限 SSH 节点验证输入、UTF-8／ANSI、PTY、resize、exit 7 和错误主机密钥拒绝；握手失败不再附错误的 exit 0。关闭 agent forwarding，只信任状态提供的公钥。 |
| 21 | 多会话／通知 | 真机两个真实 SSH 会话分别保留输出，关闭异常会话后原会话可继续输入。唯一 OSC 标记验证当前前台不弹通知、后台对照弹通知，点击可回到对应会话；长期保活未验收。 |
| 22 | 终端主题 | 独立浅／深色、搜索与 8 个内置主题。真机分别选择浅深色 Dracula 并核对持久化通过；浏览器与历史模拟器另有主题／颜色切换验证。 |
| 23 | 字体 | 系统字体、导入／移除、跟随主题、8–32 字号，默认 14。真机经选择器导入 TTF 并作用到现有真实 SSH 输出，字体与 resize 生效；测试后恢复原偏好。 |
| 24 | 自定义配置 | 独立浅／深色 Ghostty 兼容配置。真机实际从选择器读取配置；无效项保留编辑器与原偏好，有效配置保存并作用到真实终端。不是整个 Ghostty 渲染库。 |

## 终端兼容范围

终端是应用本地打包的 **xterm.js 6.0.0 + addon-fit 0.11.0 / ArkWeb**，资源和 MIT 许可证随包分发；无 CDN 依赖，页面 CSP 禁止网络连接。SSH 连接和字节流由 Go 负责。

支持的 Ghostty 配置项：`background`、`foreground`、`cursor-color`、`cursor-text`、`selection-background`、`selection-foreground`、`palette`（0–255）、`font-family`、`font-size`、`cursor-style`、`cursor-style-blink`。浅／深色配置独立持久化，不支持的项会拒绝应用。内置主题共 8 个，未复制 Android/Ghostty 的完整主题集合。

每个终端保留最近 1 MiB 字节用于页面重建；超过缓存时给出提示。会话可跨页面保留，进程死亡和内核／目标停止后不会恢复远端 shell。字体文件限 32 MiB，配置文件限 256 KiB。文件传输用 64 KiB 分块，不将整个大文件装入 ArkTS 内存。

## 配置、存储与进程

- JSON 文件直接导入保留完整配置；URL 订阅明确区分节点／完整配置模式，节点模式沿用应用模板，完整模式保留 endpoints、DNS、route 等顶层字段。新增、更新和缺失配置重建使用同一生成逻辑，打开列表不覆盖已有配置。
- VPN 模式的服务和文件／SSH 任务在 VpnExtensionAbility 的 Go 实例内，UI 使用异步 NAPI 连接应用私有 Unix socket；本机代理模式使用同一协议。
- 每个内核使用自己的目录；默认状态／Taildrop 目录按有效端点 tag 摘要隔离，无 tag 时沿用上游索引 tag，显式路径按内核原有语义处理。同一内核同名 tag 默认复用身份。
- 控制 socket 权限 0600；运行代次使用 ArkTS 可精确表达的随机整数，跨进程重启拒绝旧操作。SSH 不使用 agent forwarding，只信任状态提供的主机公钥。
- 正常工具页只连接本机私有 IPC，不要求管理 API。源码中的远端传输适配与认证测试保留，当前未提供远端连接 UI，也不恢复旧远端目标。
- 本机代理模式是显式服务选项，默认仍为 VPN；运行时仅移除 TUN 入站，原始订阅、endpoints、DNS、route 及其他字段保留。OHOS NetManager 提供真实网卡、地址、DNS 和默认网络，平台 monitor 轮询更新；不再走被沙箱拒绝的 Linux netlink。
- 队列文件暂存于私有目录，发送完成、失败、取消时清理；进程异常退出留下的暂存文件在下次控制服务启动时清理。系统分享入口在服务未运行时给出状态，不自动获取 VPN 授权。

## 历史调试构建产物

- 历史调试版本：1.0.7-tailscale.9 / 1000015，调试、未签名、arm64、HarmonyOS API 26 手机／平板。
- 双内核：官方 1.15.0-alpha.17；reF1nd 1.15.0-alpha.17-reF1nd。两者均含 with_tailscale，并保留 WARP MASQUE。
- 工程输出：`harmony/Demo/entry/build/default/outputs/default/entry-default-unsigned.hap`。
- 已验收归档未签名包：143,705,748 字节；SHA-256：`374b74d9a370901c3da1dc472e2858841e3af32c8c58ab95d81fce64bd32f102`。重新构建的包另行核对，不以历史归档哈希代替检查。
- 归档副本：`HarmonyOS-sing-box-1.0.7-tailscale.9-dual-unsigned.hap`；大小和哈希记录在同目录 `tailscale.9-package.json`。
- 本机 API 26 模拟器已接受 unsigned 包。ALN-AL00 真机已复用有效调试身份，用 DevEco SDK 官方工具签名并覆盖安装；另交付 dual-signed.hap，只适用于该 profile 所含设备。未更改 bundleName 或生成证书。

## 验证证据

| 检查 | 结果 |
|---|---|
| 完整 assembleHap | BUILD SUCCESSFUL，双原生模块链接、ArkTS、PackageHap、PackingCheck 均通过 |
| 双内核构建 | 两个 c-archive 均含 go.o 与 CGo 对象；HAP 内 ELF 的版本、with_tailscale 标签和新远端／WARP 导出已核对 |
| Go 回归 | 20 项测试在两个源码依赖树的 -race 下通过（模拟器长驻 fixture 默认跳过），覆盖网络快照解析、默认网络、切网／断网／关闭、socket、退出／旧代次、Ping、二进制上传下载与重复分块、队列、取消阻塞读取、真实 SSH 主机密钥、远端认证与 gRPC 流、会话复用、OSC 与缓存、WARP 模拟协议 |
| ArkTS 纯逻辑 | 完整配置及仅端点配置、节点订阅识别、非法输入、原文保存、主题／palette／字体／光标、模式隔离、未知项拒绝、保存与损坏恢复通过 |
| 桌面浏览器终端 | 7 项通过：UTF-8／ANSI 内容、颜色、输入、选区复制、主题／字体／光标、标题、resize 回调；不是鸿蒙 ArkWeb 真机测试 |
| 包内模板 | config.json 和 vpn-config.json 通过同版本 sing-box check；VPN 模板仍有上游 stack 弃用提示 |
| HAP ZIP／发布自检 | CRC 全部通过；verify-release.ps1 使用 dual、AllowUnsigned 检查，PASS，0 项警告 |
| 鸿蒙模拟器 | 当前真实订阅：双内核本机启动、端点发现、NeedsLogin、认证 URL、二维码与浏览器跳转通过；历史 fixture 的出口、文件另存、Ping、ArkWeb SSH 记录单独保留。未登录账户，真实收发仍待验证 |
| 正常服务启动 | 模拟器双内核本机代理启动通过；tailscale.5 真机官方内核 VPN 启动、端点私有 IPC、NeedsLogin、二维码和浏览器跳转通过。真实 tailnet 直连 Ping、HTTP 与身份恢复通过；全局出口流量及 reF1nd 真机 VPN 尚未验收 |
| OHOS 运行时 | 两个 ELF 无 initial-exec TLS 重定位；动态 TLS 检查与拒绝重定位回归通过。Go overlay 未修改本机 GOROOT |

可复现命令：

```sh
# Go 1.27.1、DevEco SDK API 26；源码目录为可修改的固定版本副本
python3 tools/build-kernels.py --official-source /path/to/official17 --ref1nd-source /path/to/ref1nd17
bash tools/build-hap.sh
bash tools/test-tailscale-go.sh /path/to/ref1nd17
node tools/test-tailscale-frontend.cjs
```

`test-tailscale-go.sh` 在临时模块中测试纯 Go 桥；OHOS 专有 C ABI 由真实双内核／HAP 构建验证。浏览器用本机静态服务加载 `resources/rawfile/terminal/index.html`，执行 `tools/test-tailscale-terminal-browser.js`。发布前继续执行仓库规定的 `tools/verify-release.ps1`。

## 待设备验收与明确差异

尚未完成真机验收：reF1nd VPN 与跨内核身份隔离、多端点真实网络切换、实际公网出口、MagicDNS 解析、Wi-Fi／蜂窝切网、强制 DERP、系统 IPv6、发送单项／批次取消及长期后台、系统拖放、软键盘中文与旋转。审批、密钥过期等环境条件未真实覆盖。上表已经通过的文件、SSH 和通知用例不再列为待测；不能据此扩大为所有 24 项全部分支通过。

尚未移植整个 Ghostty 库及其全部配置项／主题库；已有明确兼容实现。Android 入站 ssh_server 的本机用户、Shell、PTY、SFTP，以及 system_interface 创建额外 TUN，不属于这 24 项工具功能，仍是独立的平台可行性项。2in1 也不计入已验证设备范围。

## WARP 构建缺口与首批交付

首批 tailscale.1 已于同日生成，补全版保留其构建修复。作者 b33352d 补齐 MASQUE 端点和传输实现，但缺少 ohosbridge/warp.go；公开 1.0.4 patch-kit 也未收录对应桥源码。本次依据公开说明恢复现有界面的 MASQUE 注册、轮询和重置接口。[作者提交](https://github.com/huixiao666/HarmonyOS-sing-box/commit/b33352d12c65c2e0c3b6165cf5ce483eac248bf4) · [1.0.4 附件](https://github.com/huixiao666/HarmonyOS-sing-box/releases/tag/v1.0.4)

恢复实现包含两步设备注册、P-256 密钥、字段校验、物理网络绑定、引导 DNS、超时及 TLS 公钥校验；以本地模拟服务验证，没有执行真实 Cloudflare 注册。旧界面已不调用的 WireGuard Generate／Probe 私有桥声明已清理。真实 WARP 联网仍需设备回归。
