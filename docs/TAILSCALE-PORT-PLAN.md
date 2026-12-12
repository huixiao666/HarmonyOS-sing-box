# HarmonyOS Tailscale 移植实施计划

> 真机更新：当前 tailscale.6 已验证官方内核真实登录、peer 直连 Ping、HTTP、正常重启及覆盖安装后的身份恢复；已修复断线残留运行标记。旧间歇性扩展退出尚未完整归因，见[登录返回排查](TAILSCALE-LOGIN-RETURN-DEBUG.md)。
2026-12-12 更新：当前 **1.0.7-tailscale.4** 已按安卓对齐本机流程与鸿蒙 UI，使用实际订阅验证安卓与鸿蒙双内核启动到 NeedsLogin、生成认证 URL、二维码弹窗及鸿蒙浏览器跳转。01–24 已有实现路径，终端与自定义配置为兼容实现；真实账户登录后的 tailnet、VPN、传输及 SSH 仍须逐项验收。详见[实际配置对齐验证](TAILSCALE-ANDROID-ALIGNMENT.md)与[交付状态](TAILSCALE-IMPLEMENTATION-STATUS.md)。以下保留原阶段规划与 T1–T12 验收标准。
2026-12-11 · 配套[功能规格与可行性报告](TAILSCALE-PORT-REPORT.md)。下文编号 01–24 对应该报告的功能表。

## 交付顺序

**首个可发布版本以已有配置能实际使用为准。** 用户导入带 Tailscale 的完整配置，启动后能登录、确认 tailnet 和本机身份、浏览真实设备，并能选择、验证和清除出口节点。先在 Android 对照机和鸿蒙手机上用同一测试 tailnet 记录基线；两台设备使用独立机器身份。Taildrop 和 SSH 的工程量分别核算。

| 阶段 | 工作与功能范围 | 进入下一阶段所需证据 | 粗估投入 |
|---|---|---|---:|
| A　复原构建 | 锁定官方 alpha.17、reF1nd alpha.17 及鸿蒙补丁；补回当前基线所需的 WARP Go 桥源码或等价可复现实现；构建和打包两个命名不同的静态库。 | 两个 .so 均能加载，版本、标签、符号及与旧包对照的 HAP 大小有记录。当前普通 VPN、订阅与 WARP 在真机无回归。 | 2–4 人日 |
| B　实机内核验证 | 为两套构建加入 `with_tailscale`；先用 userspace 端点、独立状态目录和一台测试 peer。在 VPN 扩展中验证私有 IPC 往返，同时覆盖本机代理回退。 | 双核分别取得真实 NeedsLogin／Running、tailnet 名称和 self；停启后仍是同一台机器；至少一条测试业务流量经该端点到达 peer。记录直连与 DERP 所用网络条件。 | 3–6 人日 |
| C　截图对应功能 | 接入端点订阅和账户／出口命令、导入已有完整配置、4 个主要界面（工具分区、端点总览、设备详情、出口选择）。实现 01–10 的本地功能及登录回跳。 | 下表 T1–T7 在两套内核通过；首次登录无需看日志；出口切换有实际流量证据。可先发布此版本。 | 5–9 人日 |
| D　链路诊断 | 接入可取消的 Ping 流，完成 11。 | T8 通过；重复进出设备页无遗留会话。 | 1–3 人日 |
| E　Taildrop | 完成 12–17 的文件流、收发队列、收件箱、系统分享、通知及回跳。 | T9–T10 通过；用户离开页面、接收方取消、磁盘不足均能给出准确结果。 | 5–10 人日 |
| F　SSH 与终端 | 先验证终端渲染、输入法及 host key 校验，然后完成 18–24；跨页面和多会话共享相同连接管理器。 | T11–T12 通过，深浅色、字体、配置有实际渲染对照，在后台和切换页面时能正确回到会话。 | 8–18 人日 |

上述为一名熟悉 Go、ArkTS 和鸿蒙原生桥接的工程师顺序投入的估算。A–C 约 **10–19 人日**，A–F 约 **24–50 人日**。假设有 API 26 手机／平板、调试签名、两台可控 peer 和可恢复的发行补丁；等待源码或设备的时间另计。若需自行移植整个 Ghostty 渲染后端，先完成 F 的技术验证再重估。Android 的远程命令目标以及把鸿蒙设备用作入站 SSH 服务器的工作量另列在文末。

## A–B　先证明内核和网络链路

1. **固定输入。** 保存 HAP、两个归档、头文件、准确上游提交、Go/NDK 版本、补丁顺序和最终构建标签。官方目标产物为 `libsbbridge_official.a → libkernel_official.so`，reF1nd 为 `libsbbridge.a → libentry.so`。快速构建脚本检查的 `ohosbridge/warp.go` 在当前模板缺失；发行头文件列出 `SBWarpReset/Generate/GenerateMasque/Probe/Poll`。先比对新旧 ABI，并保留平台接口的分支签名。两次构建各用独立源码目录及输出名，打包时对两个 .so 都执行现有 TLS 补丁。核对打包后的 `.go.buildinfo`；目前 release 本身已能证明两者都需重建。[构建入口](../tools/update-core.ps1) · [增量脚本](../tools/build-core-libs.ps1) · [双模块链接](../harmony/Demo/entry/src/main/cpp/CMakeLists.txt)
2. **给核心一个可写、稳定的工作位置。** 在创建 `Box` 之前注册文件管理上下文，或在派生的运行配置中解析目录。未指定路径时按内核、稳定配置 ID、端点分配私有目录。避免使用会随重命名改变的展示名，也避免所有 tag 共用默认 `tailscale`。对配置显式指定的相对目录，以清楚定义的工作目录解析；显式共享目录遇到并发占用时给明确信息。迁移既有有效状态时保留原身份。应用清理统计缓存、切换内核或刷新订阅不能顺带清空机器密钥。Taildrop 文件另放。按 tag 转路径时使用稳定编码。[端点目录处理](https://github.com/SagerNet/sing-box/blob/v1.15.0-alpha.17/protocol/tailscale/endpoint.go) · [鸿蒙内核数据目录](../harmony/Demo/entry/src/main/ets/common/KernelConfig.ets)
3. **从最少变量开始。** 一份完整 JSON，单个 `endpoints` 元素使用 `type=tailscale`、唯一 tag、`system_interface=false`，初次使用交互登录；提供能独立解析控制域名的 DNS，将测试 peer 的业务流量明确路由到该 tag。使用前核对激活配置名和实际传给 `sbStart` 的内存配置。先验证控制面能登录、能获 peer 图和路由，再通过普通应用请求 peer 上的测试服务。补测配置内 `auth_key` 和自定义 `control_url`，例如已有 Headscale 环境；从收到的 URL 启动浏览器，不能硬编码托管服务域名。[Tailscale 端点配置](https://sing-box.sagernet.org/configuration/endpoint/tailscale/)
4. **分别检查内层和外层网络。** 鸿蒙已有系统 VPN TUN；默认使用 sing-box 内嵌 Tailscale 的用户态网络栈。验证控制连接、DERP TCP、peer 直连 UDP 和 Wi-Fi／蜂窝切换。现有 `AutoDetectInterfaceControl` 和 `protectProcessNet` 应优先复用；`UsePlatformNetworkInterfaces=false`、默认监视关闭时，要核实 Tailscale 自身的网卡／default-route hooks 在 OHOS 上如何工作。若登录成功但只有 DERP，先记录 Ping 路径和 UDP 错误，再定位网卡变更通知或控制消息。把有意开启 `system_interface=true`、第二个 TUN、系统级 IPv6 作为独立能力测试，失败时说明具体限制。[鸿蒙平台实现](../tools/ohosbridge/platform.go) · [上游 socket 绑定](https://github.com/SagerNet/sing-box/blob/v1.15.0-alpha.17/protocol/tailscale/system_binding.go)

## B–C　把运行中的端点接到工具页

**推荐路径为「ArkUI → 应用私有 Unix socket → 持有 Box 的 Go 进程 → adapter.TailscaleEndpoint」。** VPN 模式由 VpnExtAbility 持有实例，本机代理回退由 UI 进程持有。两种模式在同一个应用私有协议上提供相同语义，按当次运行选择唯一服务端。本机 DevEco SDK 已包含 ArkTS LocalSocket 与原生 AF_UNIX 声明，能否跨这两个沙箱进程成功连接、后台重新建立仍是 B 阶段的真机验证。若平台限制 socket 路径或访问权限，改测受应用身份限制的系统 IPC；已有心跳可辅助识别服务生命周期。认证 URL、文件内容和交互输入均不适合写入每两秒落盘的心跳。[VPN 状态通道](../harmony/Demo/entry/src/main/ets/common/VpnState.ets) · [VPN 实例入口](../harmony/Demo/entry/src/main/ets/vpnextension/VpnExtAbility.ets)

| 合同 | 最少传递内容 | 验收约束 |
|---|---|---|
| 能力及订阅 | 实际内核、运行代次、能力列表、快照版本；每次快照含各端点 tag、backendState、authURL、keyAuth、networkName、magicDNSSuffix、self、exitNode、userGroups 和文件计数。 | 复用上游枚举和订阅。区分“还没收到首包”“确认零端点”“连接错误”。重连给完整快照；切配置、停止、服务易主后忽略旧回调并清除旧 URL 和 peer。 |
| 用户与 peer | 用户 ID、显示名、登录名；peer 的 stableID、主机名、DNS 名、地址列表、OS、在线、共享、出口候选／已选、过期／到期时间、最后可见、SSH host keys、文件接收资格。 | UI 键用运行目标、tag 和稳定身份；时间按上游 Unix 秒转换。保留地址族和地址顺序，列表用首个地址。缺字段按原版控制显隐。 |
| 单次操作 | `setExitNode(tag, stableID)`、`logout(tag)`、`reauthenticate(tag)`；请求带运行代次和请求 ID，返回明确的错误或成功。 | 空 stableID 禁用出口。接口错误、节点消失、未就绪分别可见；等待后续状态更新。断线后的登出等操作不自动重放。 |
| 长连接与数据流 | Ping 的结果、取消；Taildrop 的元数据、分块内容、进度、取消；SSH 的输入、输出、窗口尺寸、认证提示、结束。 | 为会话分配 ID；输出有限缓冲，慢消费者可取消。UI 离页关闭 Ping；文件任务或 SSH 视图重建时按既定生命周期重连。文件与终端使用二进制流，避免整文件 JSON 或逐键落盘。 |

Go 层以 `Box.Endpoint().Endpoints()` 获取活实例，参考上游 `SubscribeTailscaleStatus` 按 tag 聚合。运行代次与对应 context 一起管理；停止时先撤订阅和会话，再关闭 Box，避免启动 goroutine 延迟完成后重新发布旧实例。能力判断取当前编入的方法：特别是 reF1nd alpha.16 的 daemon API 达到 6 仍缺独立重新认证。若选用 libbox／daemon 整体命令服务，要把现有 Box 的创建和关闭交给同一所有者，并验证 TUN fd、日志和恢复逻辑；同时持有两个 Box 会争用同一 VPN 和认证目录。[上游状态服务](https://github.com/SagerNet/sing-box/blob/v1.15.0-alpha.17/daemon/started_service.go) · [现有 Go 桥](../tools/ohosbridge/bridge.go)

**配置入口随首版一起做。** 文件导入接受有效的仅端点配置，保留带 outbounds 的旧配置。对于订阅 URL，识别“完整 sing-box 配置”和“只提供节点的订阅”，完整配置原样保存为配置，再派生 VPN 运行稿；节点订阅沿用两套内核现有生成方式。刷新时先验证新配置，再原子替换，失败保留上次可用配置。至少比对 endpoints、DNS servers 中的 endpoint 引用、路由中的 outbound、selector 成员和 detour，防止只留下入口却丢了业务路由。完整配置里若含分支专属字段，应提示实际内核不兼容。[导入与订阅入口](../harmony/Demo/entry/src/main/ets/pages/Index.ets) · [订阅转换](../harmony/Demo/entry/src/main/ets/common/Subscriptions.ets)

**ArkUI 只绑定当前快照。** 工具首页追加动态分区，总览把“状态／此设备／出口节点／认证”和用户分组分别渲染。设备详情共用组件，用 self 分支展示网络名及账户操作。出口选择器对照已回报的 stableID 打勾。子页面栈至少保存工具 → 端点 → peer／出口三级；系统返回键、端点被停用、浏览器回跳和前后台切换各走一次。登录 URL 仅给本机授权浏览器或按用户操作展示二维码；上游会在日志打印认证 URL，应同时检查应用日志、错误弹窗和诊断导出，把含凭据的路径／参数遮蔽。[Android 端点总览](https://github.com/SagerNet/sing-box-for-android/blob/faf6a7f5cdeb6b610a97b283cb314281c0336e23/app/src/main/java/io/nekohasekai/sfa/compose/screen/tools/TailscaleEndpointScreen.kt)

## D–F　高级功能的实现边界

| 功能 | 复用 | 鸿蒙专有工作及放行条件 |
|---|---|---|
| Ping | 端点 `StartTailscalePing`；保留 Direct、PeerRelay、DERP 和错误四类结果。 | ArkUI 设备页显示延迟曲线、路径和对应地址／地区；切设备、停止服务后结束流。实际网络不能制造 peer relay 时，用固定事件验证显示，同时单独标记真机该路径尚未覆盖。 |
| Taildrop | 复用内核的收件箱订阅、已读、收发、取消、打开、删除接口和文件命名语义。 | 实现单／多文件授予、拖放、系统分享入口、打开／另存为／分享出去、后台任务归属与通知回跳。中断只保留已确认的文件状态；显式区分接收中、已经收到、已另存。用大小和哈希验实物。 |
| SSH 客户端 | 复用 daemon 的端点拨号、host key 检查、PTY 和双向消息语义；Android 使用 Ghostty 原生库及 Compose 绑定。 | 做一页终端原型验证中文输入、软键盘、横竖屏 resize、滚动、多会话和认证 banner。优先验证兼容的鸿蒙渲染器。若采用 ArkWeb 本地终端，分别验证字节流、隔离、字体及 Ghostty 配置兼容度；未兑现的配置项保留为差距。 |
| 平台范围 | Android 远程模式可把相同命令发送给选定 daemon；Android 的 `ssh_server` 可走平台 Shell 和用户解析。 | 鸿蒙远程控制目前仅存地址。完整远端对齐需另接认证的命令协议，覆盖目标切换、断连和收件下载；它不是本地端点运行的前提。入站 SSH 单独验证零售机可用的用户、Shell、PTY 和 SFTP，给启用不受支持配置的用户明确诊断。2in1 已有 Go 加载限制，本轮设备基线为 arm64 手机／平板。 |

## 验收矩阵

所有实机结果注明应用版本、实际内核标识、模式、网络和端点 tag。使用测试 tailnet，包括本机、普通 peer、一个可作出口的 peer；增加第二个端点、离线 peer、允许传文件和 SSH 的设备以覆盖条件分支。证据中隐去登录链接、密钥和私人设备信息。

| 用例 | 操作 | 通过标准 |
|---|---|---|
| T1　入口生命周期（01–03） | 停机、启动无端点配置、启动单／双端点、停机、运行中切配置；一个端点待登录、另一个 Running。 | 前两种没有 Tailscale 行，单端点一行、双端点带各自 tag；待登录可进入。旧详情退出、旧快照不复活。逐个后端状态用固定输入补测。 |
| T2　导入和分流（01、10） | 本地完整 JSON、无 outbounds 的端点配置、完整配置 URL、普通节点订阅；重启及刷新订阅。 | 对照原始配置和生效配置，端点和 route、DNS、selector 引用均正确。无端点普通配置、官方静态订阅、reF1nd provider 仍可使用。 |
| T3　登录与身份（03–06） | 首次网页／另一设备扫码、需要管理员批准、密钥登录、重启、重新认证、登出。 | 真实状态依次更新；密钥模式无交互账户按钮；重新认证不会先注销机器身份；登出后回到需登录。正常重启不新增机器。自定义控制服务使用其实际返回 URL。 |
| T4　网络与设备（06–09） | 两用户分组，显示名为空，设备有双栈／只有单地址、在线转离线、共享、快到期、已过期或不设到期。 | 组名与实际 tailnet 分字段核对，“此设备 → 网络”与控制面一致。设备顺序、徽标及复制值符合规格；已离网设备不再可操作。 |
| T5　出口与业务（10） | 未选、搜索并选 A、清除；试无候选、自机、候选消失、本机正广告出口；保留一条明确走别的 outbound 的对照流。 | 选择和清除可从第二次快照读回；通过受控服务观察路由到端点的流量从所选出口到达，清除后恢复。其他分流符合原配置。失败不显示成功勾选。 |
| T6　进程／内核隔离（01–10） | 双核分别测试；VPN 与本机代理回退分别测试，前后台、UI 被回收、扩展重建、快速停启、不同配置使用同名 tag。 | 工具页连到实际持有 Box 的进程；停止后关闭订阅、撤销旧写请求。UI 重连能拿新全量状态，身份目录符合约定，切换内核不会显示上一套设备。 |
| T7　DNS 与系统流量（01–10） | 用 MagicDNS 名和 IP 各访问 peer 服务，分别测试 IPv4／IPv6、Wi-Fi／蜂窝切换和 DERP；比较应用内探测与系统其他应用访问。 | 记录每条路径是否经过端点、有无隧道回环。测试含 Tailscale DNS 的配置，验证外部引导 DNS 与 tailnet 内部解析各自正常。系统 IPv6 要以系统应用可达为凭。 |
| T8　Ping（11） | 打开在线 peer，开始、停止、退页；注入直连／peer relay／DERP、超时和掉线。 | 对应地址或地区、延迟和最近 30 点正确；退页取消，切到第二台设备无旧数据。 |
| T9　文件流（12–16） | 发送单／多文件、文本、较大文件、同名文件；双向取消，测试磁盘不足及无权限目标。 | 文件哈希一致，待接收、已收、失败和已取消状态准确；半成品不显示为已完成。另存、打开、转发和删除操作正确。 |
| T10　系统分享和后台（13–17） | 从系统分享面板发起，传输中切后台，点击通知，打开收件箱、移除失败记录。 | 跳到正确端点；未读和失败标记更新，后台发送有真实进度；拒绝通知权限时仍可在应用内操作。 |
| T11　SSH（18–21） | 允许和拒绝的测试用户、主机密钥不匹配、认证链接、中文输入、尺寸变化、新建／切换／关闭两个会话、网络中断。 | 不匹配的主机密钥拒连；认证和错误可读，输入输出无串流，退出信息正确，关闭后释放会话。 |
| T12　终端配置（22–24） | 切深浅色、搜索主题、导入／移除字体、调字号，分别编辑和导入亮／暗配置；重进应用。 | 实际终端渲染与保存设置一致，默认值可恢复。记录与 Android/Ghostty 有差异的具体指令。 |

建议先评审 A 的构建材料和 B 的真实联网记录，再投入页面开发。能同时展示安卓与鸿蒙的“此设备 → 网络”、两个真实 peer 和一次实际出口切换，是首版最有说服力的验收材料。
