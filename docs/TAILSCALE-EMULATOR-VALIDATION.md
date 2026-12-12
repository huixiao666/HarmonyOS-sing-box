# Tailscale.3 模拟器验证与修复记录

> 历史 tailscale.3 fixture 联调记录。当前交付为 tailscale.4，旧远程连接表单已移除；真实本机启动、安卓与鸿蒙界面对照见[最新对齐验证](TAILSCALE-ANDROID-ALIGNMENT.md)。下列虚构数据不计入真实 tailnet 验收。

2026-12-12 · 历史包 1.0.7-tailscale.3 / 1000009。对应[实施状态](TAILSCALE-IMPLEMENTATION-STATUS.md)和原报告 01–24。

## 环境与测试数据

本机 DevEco 的 Mate 90 Pro 虚拟设备，API 26、ARM64，HDC `127.0.0.1:5555`。未签名 HAP 实际安装成功，bundleName 保持 `com.singuedene.singbox`。本记录不把该行为推广到零售真机。

工具页通过本机 loopback daemon 的真实认证 gRPC 协议联调，管理地址 `http://127.0.0.1:18881`，测试密钥 `test-secret`。网络名 `SIMULATOR TEST NETWORK`、sim-ts／sim-login、设备名及 100.100.100.x 地址均为虚构数据。SSH 是 daemon 的测试字节流，文件为 5 字节的 `hello`；没有连接真实 Tailscale 账户或真实远端 shell。测试数据只在宿主测试进程中提供，没有注入发行包，也没有伪造应用的生产状态。

## 发现并修复的问题

| 问题 | 原因与修复 | 验证 |
|---|---|---|
| tailscale.2 启动崩溃 | OHOS musl constructor 不提供 Go 预期的 argc/argv，早期 getGodebugEarly/findnull 读到无效指针。为此构建加入 runtime overlay，提供安全合成 argv，并在桥入口从 C environ 恢复 Go 环境。 | tailscale.3 安装、启动并持续执行 UI／gRPC 操作，无同类启动崩溃。 |
| TLS 补丁破坏运行时 | 旧脚本清除 initial-exec TLS 重定位，不能形成有效的 Go g 存储。改为每个模块独立的 C 动态 TLS accessor、对应 load_g/save_g overlay；调用 C 时保留通用寄存器，双模块均使用 -Bsymbolic 隔离。patch-tls.js 现在只检查，遇到不兼容重定位直接失败。 | 两个最终 ELF 无 R_AARCH64_TLS_TPREL64；模拟器可加载和操作。拒绝重定位、且绝不修改 ELF 的回归通过。 |
| 返回按钮被状态栏遮挡 | 全屏 cover 未避让系统区域；改为读取 TYPE_SYSTEM avoid area 并加入上下内边距，内容顶部对齐。 | 返回按钮可点击；状态、设备、收件箱、终端页已操作。 |
| 出口／未读行停留在旧值 | ArkUI V1 的 ForEach 复用了持有旧普通对象快照的行；为端点、peer、文件与任务可见字段增加稳定的内容版本键。 | 选择／清除出口后 UI 跟随快照；打开收件箱后未读正确清除。 |
| ArkWeb 终端白屏 | 原本过于严格的本地 URL 路径判断及页面初始化时序不适配设备环境；放行本地 resource/file 与 about:blank、继续拦截外部导航，补上 onPageEnd 显式 bootstrap 和加载错误提示。资源 CSP 仍禁止网络连接。 | 实际 ArkWeb 可显示 ANSI 颜色、中文及标题；按键输入得到响应。 |
| PTY 初次尺寸／终端布局 | 初次 resize 可能早于 running 而被忽略；首次 running 和重新激活显式同步尺寸。终端高度改为分配剩余空间，工具按钮缩小。 | 键盘出现、两会话切换和关闭可操作；完整旋转／各输入法仍待验。 |
| 5 字节显示 0.0 KiB | 对小于 1024 的文件改为显示 B。 | 已编译进最终包。 |

这些是本项目的 OHOS 构建适配，不表示 Go 已原生支持此平台。runtime overlay 已在 Go 1.27.1 和当前 SDK 组合构建、执行；升级 Go／SDK 后需重新验证启动、回调和长时间运行。

运行时修复参考：[Go 的 constructor 参数问题](https://github.com/golang/go/pull/69325)、[Go Android ARM64 启动参数](https://go.dev/src/runtime/rt0_android_arm64.s)、[go-ohos-kit 动态 TLS 方案](https://github.com/isfk/go-ohos-kit)。本机 GOROOT 未被修改，overlay 与 Go BSD 许可证保存在 tools/go-runtime。

## 实际执行结果

| 操作 | 结果与边界 |
|---|---|
| 双内核版本与切换 | 通过 NAPI 分别取得 1.15.0-alpha.17-reF1nd 和 1.15.0-alpha.17，切换未崩溃，随后恢复 reF1nd。此项不计端点启动成功。 |
| unsigned 安装、启动 | 成功。旧 tailscale.2 启动崩溃包已标记被替代。 |
| 远端认证及两个端点 | sim-ts Running、sim-login NeedsLogin 均显示；返回本机后无本地端点时隐藏端点分区。 |
| self、tailnet、peer | 名称、地址、在线／离线、SSH／出口能力可见，可进入设备详情。 |
| 出口节点 | 选择 sim-ssh-peer 后显示名称，清除后回到已禁用；同时核对宿主服务实际 selected 值。测试服务不承载出口流量。 |
| Ping | 开始、连续延迟及 Direct／PeerRelay／DERP 标签、停止通过。这些路径是 fixture 返回的数据，没有测量真实链路。 |
| 收件箱 | sim-received.txt 显示，已读标记清除；打开系统另存选择器，选择 Documents 并确认保存，返回无错误。受设备路径空间限制，未独立提取导出文件核对哈希。 |
| 登录二维码 | NeedsLogin 的登录入口和二维码实际显示；内容为 example.com 测试 URL，没有进行真实授权。 |
| SSH 选项与 ArkWeb | 默认 root／xterm-256color 可发起会话；ANSI 绿色中文、标题、硬件 A／Enter 输入及测试响应可见。自动化文本注入未证明中文 IME 输入正确，因此只计中文输出通过。 |
| 会话与主题 | 两个会话可创建、切换、关闭；设置页选择 Dracula 后返回，主题和之前的输出恢复。 |
| 通知未授权 | 不授予通知权限时，应用内未读仍更新；未验证系统通知展示／回跳。 |

证据在交付目录的 `emulator/`，主要文件：v3-02-status、v3-05-exit-selected、v3-05b-exit-disabled、v3-06-inbox、v3-07b-save-documents、v3-10-ping-paths.txt、v3-13-terminal-retry、v3-18-terminal-key-input、v3-19-multi-session、v3-20-session-switch、v3-22-login-qr、v3-26-local-tools。v3-12-terminal 是白屏修复前的失败截图，不能当作通过证据。

## 构建和回归

- 双内核从准备好的官方 alpha.17／reF1nd alpha.17 源码完整重编；HAP assembleHap 成功，包含 with_tailscale 与 WARP MASQUE。
- 两套依赖树均为 17 项 Go 测试在 -race 下通过，模拟器长驻 fixture 默认跳过。
- ArkTS 配置／终端参数纯逻辑回归、动态 TLS 校验器回归通过。
- HAP ZIP CRC、两个 ELF 版本／标签／TLS 检查通过。
- verify-release.ps1 使用 dual、AllowUnsigned 结果 PASS、0 项警告。
- 最终包 143,569,370 字节，SHA-256 `09833f6e82678773fe70b7bb6ba488abaaf72e61414b487ff2ad97591dead03e`。交付目录保存完整构建、测试和发布检查日志。

## 复现模拟器联调

先按实施状态中的步骤准备固定版本源码及依赖，在两个终端分别执行：

```sh
# 宿主：显式启动虚构 daemon；默认普通回归不会启动长驻服务
PATH=/usr/local/go/bin:$PATH bash tools/test-tailscale-go.sh /path/to/prepared-sing-box --emulator

# 设备：把模拟器的 loopback 18881 反向映射到宿主端口
hdc -t 127.0.0.1:5555 rport tcp:18881 tcp:18881
hdc -t 127.0.0.1:5555 install -r /path/to/HarmonyOS-sing-box-1.0.7-tailscale.3-dual-unsigned.hap
hdc -t 127.0.0.1:5555 shell aa start -a EntryAbility -b com.singuedene.singbox
```

工具 → 远程 Tailscale 管理，填写上述 loopback 地址和测试密钥。测试后关闭会话、返回本机，清除“记住此目标”，停止宿主测试进程并移除该端口映射。不要把真实管理服务的密钥用于该 fixture。

## 额外启动检查的限制

另建了只含 loopback mixed 入站、direct 出站的最小配置，尝试从应用正常启动入口验证本地 Box。该入口先请求 VPN 扩展；模拟器停留在“启动中”，未取得 Running，也未出现可操作的授权对话框，随后主动停止。没有证据证明这次已进入本机代理 fallback，因此此项记为**未通过验收／原因未确定**，不能据此声称本地或 VPN 内核完整运行正常。无尾网凭证，未尝试真实 Tailscale 登录。保留 v3-32／v3-33 的启动状态记录。

测试后已关闭两个 SSH 会话、取消记住并断开虚构远程目标、停止 fixture、移除 18881 映射，恢复 reF1nd 和原 config 选择，删除本次最小测试配置。应用与模拟器保留运行，Documents 中保留本次导出的 sim-received.txt 测试文件。

## 尚需真实环境验收

真实 Tailscale 登录／审批、双内核端点身份持久化、VPN 扩展进程 IPC、出口实际流量和 MagicDNS、Direct／DERP 建链、网络切换、系统分享传入及 URI 授权、真实多文件收发及哈希、通知回跳与后台保活、导入字体、中文 IME 和旋转。未代替用户接受 VPN 系统授权。

Ghostty 完整库、全量主题／配置及 Android 入站 ssh_server／system_interface 不在本次 24 项兼容工具实现的完成范围；2in1 真机也未重测。
