# Tailscale 从 Android 移植到 HarmonyOS：功能与可行性报告

> 当前交付：**1.0.7-tailscale.9**。已完成本机流程及鸿蒙 UI、真实登录与身份恢复、双向文件收发、SSH 和通知回跳等真机验证；完整范围与未验收分支见[交付状态](TAILSCALE-IMPLEMENTATION-STATUS.md)。下文保留移植前分析基线，旧扩展异常退出的归因边界见[登录返回排查](TAILSCALE-LOGIN-RETURN-DEBUG.md)。


后续首批移植已生成 1.0.7-tailscale.1 HAP，当前代码与验证结果见[构建交付记录](TAILSCALE-IMPLEMENTATION-STATUS.md)。
2026-12-11 · Android 对照版本 1.15.0-alpha.18 · 鸿蒙对照版本 1.0.6 手机／平板双内核版
实施步骤、工期假设和逐项验收见[移植计划](TAILSCALE-PORT-PLAN.md)。

## 结论

**截图中的功能可以分期移植。第一版应打通“导入已有配置 → 启动 → 登录 → 认出自己的网络和设备 → 使用出口节点”。** Android 的端点、用户和设备来自运行中 sing-box 的 Tailscale 后端。配置文件只能回答“打算启动哪个端点”，VPN 心跳只能回答“服务是否还活着”。两者都给不出当前登录的网络、审批状态或实时 peer 列表。

**鸿蒙 1.0.6 的两个发布内核都缺少 Tailscale。** 我读取了公开 HAP 中两个 ELF 的 Go 构建信息。官方库的标签为 `with_gvisor,with_quic,with_utls,with_clash_api,with_wireguard,with_dhcp,with_acme`，另一份只多 `ref1nd`。未启用 `with_tailscale` 时，上游仍注册配置类型，但创建端点时会返回需要重新编译的错误。因此，单改工具页或换一份带端点的 JSON，都不能补齐功能。[1.0.6 发布包](https://github.com/huixiao666/HarmonyOS-sing-box/releases/tag/1.0.6) · [上游未启用时的实现](https://github.com/SagerNet/sing-box/blob/v1.15.0-alpha.17/include/tailscale_stub.go)

按**可独立验收的用户行为**，本报告计 **24 项**。端点、账户、设备和出口管理 10 项，链路诊断 1 项，Taildrop 6 项，SSH 与终端设置 7 项。Android 有 **6 条工具子路由、4 条设置子路由**，另有外部分享面板、二维码弹窗、菜单和通知。前 10 项覆盖三张截图及其主要点击路径。24 是本报告的工程拆分，Android 没有提供官方功能点计数。[Android 路由表](https://github.com/SagerNet/sing-box-for-android/blob/faf6a7f5cdeb6b610a97b283cb314281c0336e23/app/src/main/java/io/nekohasekai/sfa/compose/navigation/Navigation.kt)

## 三张截图怎样产生

| 场景 | Android 行为 | 鸿蒙验收应看到什么 |
|---|---|---|
| 图一，服务未启动 | 本地模式取消状态订阅、清空端点快照。工具列表把所有已发现的端点放在同一分区，合计为零就隐藏整个分区。 | 保留鸿蒙现有网络、WARP、调试工具。即使所选配置写了 Tailscale，停机时也不出现端点行。 |
| 图二，已启动且配置包含 Tailscale | 服务启动后订阅端点状态。一个 Tailscale 端点显示“Tailscale”，多个各显示 `Tailscale: <tag>`。进入工具页时，未登录端点也可以出现。 | “端点”位于“网络”上方。无 Tailscale 的运行配置不出现 Tailscale 行。两端点分别进入自己的详情。 |
| 图三，端点已经登录 | “运行中”来自端点的 `backendState`。“此设备”来自 `selfPeer`。“出口节点”行需要当前已有出口或存在非本机候选。下面按设备所属用户分组。 | 分组标题取 `displayName`，空时取 `loginName`。**实际登录的 tailnet 名称**取 `CurrentTailnet.Name → networkName`，在“此设备 → 网络”显示。截图里的组标题、设备名和地址均由运行数据决定。 |

“出口节点已禁用”和某台设备带蓝色“出口节点”徽标可以同时成立。前者表示本端点当前没有选用出口，后者表示那台设备提供出口能力。灰色“密钥过期已禁用”指该设备的密钥不设到期时间。Android 当前 Compose 版与截图在文字布局、图标上有差异，这些显隐规则和数据语义可直接作为鸿蒙规格。[工具列表实现](https://github.com/SagerNet/sing-box-for-android/blob/faf6a7f5cdeb6b610a97b283cb314281c0336e23/app/src/main/java/io/nekohasekai/sfa/compose/screen/tools/ToolsScreen.kt) · [端点总览](https://github.com/SagerNet/sing-box-for-android/blob/faf6a7f5cdeb6b610a97b283cb314281c0336e23/app/src/main/java/io/nekohasekai/sfa/compose/screen/tools/TailscaleEndpointScreen.kt) · [上游状态转换](https://github.com/SagerNet/sing-box/blob/v1.15.0-alpha.17/protocol/tailscale/status.go)

## 24 项功能规格

### 端点、账户、设备和出口管理 · 10 项

| 编号 | 功能／界面 | Android 行为和边界 |
|---|---|---|
| 01 | 工具页发现端点 | 本地服务 Started 时订阅，停止时取消。用内核回报的端点列表驱动分区。Tailscale 与 OpenConnect、OpenVPN 共用分区，后两种协议另有各自的实现。 |
| 02 | 多端点与导航生命周期 | 一行对应一个 tag，单个隐藏 tag，多个显示 tag。按 tag 找端点，子页随端点或 peer 消失返回。Android 也可以订阅选定的远端服务，切换目标先取消旧订阅。 |
| 03 | 后端状态 | `NoState` 正在初始化、`InUseOtherUser` 正由其他用户使用、`NeedsLogin` 需要登录、`NeedsMachineAuth` 需要批准、`Stopped` 已停止、`Starting` 启动中、`Running` 运行中。未知值有兜底。运行显示绿色，启动用中间色，登录和审批用警示色，其余灰色。 |
| 04 | 初次登录与审批 | 后端给出非空 `authURL` 时，提供外部浏览器和同一 URL 的二维码。浏览器完成后由订阅更新页面，等待机器批准单独显示。配置提供 `auth_key` 时由内核执行认证。Android 平台还可收到登录通知。 |
| 05 | 重新认证与登出 | 交互登录且 Running 时，从“此设备”登出；内核支持时还可重新认证。若 NeedsLogin、没有 URL、并且非密钥登录，也可在总览请求重新认证。Android 对重新认证使用服务 API ≥ 5 的门槛。登出会删除当前登录 profile 并重新引导登录，不能拿来代替重新认证。 |
| 06 | 此设备和所登录网络 | 仅 Running 且有 self 才显示“此设备”。点击看 `networkName` 并可复制；端点还传回 `magicDNSSuffix`。设备显示名优先取 DNS 名首段，再回退主机名。 |
| 07 | 所属用户与设备列表 | 内核按 UserID 分组，每组在线设备优先。每台设备显示在线点、显示名以及第一个 Tailscale 地址。自机另有专属入口，设备消失后详情退出。 |
| 08 | 设备徽标 | 在线时可同时显示共享进入、可作出口、SSH 能力，以及密钥已过期／30 天内到期／未启用到期之一；未到提醒窗口不显示到期徽标。离线行保留状态，略去徽标。 |
| 09 | 设备详情与地址复制 | 页顶显示连接状态；按可用字段显示 MagicDNS 完整名、主机名、所有 IPv4/IPv6 地址，可分别复制。详情包括系统、密钥到期、离线最后可见时间、出口使用中／可用、共享及 SSH 能力。当前 Android UI 未将收到的所有底层统计字段都做成可见行。 |
| 10 | 出口节点查看、选择、清除 | 仅 Running 且有当前出口或候选时出现。选择器排除 self，保留 `exitNodeOption`，可按显示名或主机名忽略大小写搜索，显示在线点和当前勾选；Android 未按离线过滤候选。“禁用”传空串，选中传该 peer 的 `stableID`，操作限定 endpointTag。内核检查候选以及本机广告出口的互斥条件，状态回报作为最终结果。 |

Android 的状态订阅、能力判断、操作和数据字段均可在同一 ViewModel 核对。特别注意 Android 详情路由使用 DNS 名或主机名作显示对象 ID，选择出口和发送文件则使用 stableID；把首个 IP 当作永久身份会在重连、换名或多端点时串设备。[状态模型和操作](https://github.com/SagerNet/sing-box-for-android/blob/faf6a7f5cdeb6b610a97b283cb314281c0336e23/app/src/main/java/io/nekohasekai/sfa/compose/screen/tools/TailscaleStatusViewModel.kt) · [设备详情](https://github.com/SagerNet/sing-box-for-android/blob/faf6a7f5cdeb6b610a97b283cb314281c0336e23/app/src/main/java/io/nekohasekai/sfa/compose/screen/tools/TailscalePeerScreen.kt) · [出口选择器](https://github.com/SagerNet/sing-box-for-android/blob/faf6a7f5cdeb6b610a97b283cb314281c0336e23/app/src/main/java/io/nekohasekai/sfa/compose/screen/tools/TailscaleExitNodePickerScreen.kt)

### 链路诊断 · 1 项

| 编号 | 功能／界面 | Android 行为和边界 |
|---|---|---|
| 11 | 设备页实时 Ping | 在线、非本机、有 Tailscale IP 时显示。开始／停止针对首个地址发起内核 `PingDisco`，按约 1 秒节拍探测；显示毫秒延迟、直连地址／peer relay 地址／DERP 区域、错误和最多 30 个采样点。离页或销毁时关闭会话。公网节点 URL 测速和 STUN 都不能区分这三种路径。 |

依据见 [Android Ping 会话](https://github.com/SagerNet/sing-box-for-android/blob/faf6a7f5cdeb6b610a97b283cb314281c0336e23/app/src/main/java/io/nekohasekai/sfa/compose/screen/tools/TailscalePingViewModel.kt) · [内核 Ping 实现](https://github.com/SagerNet/sing-box/blob/v1.15.0-alpha.17/protocol/tailscale/ping.go)。

### Taildrop 文件传送 · 6 项

| 编号 | 功能／界面 | Android 行为和边界 |
|---|---|---|
| 12 | 从设备发文件 | 非本机、在线、端点 `canShareFiles` 且对端 `canReceiveFiles` 时，设备页出现接收拖放区和多文件选择器，发送后进入对应端点的收件箱。 |
| 13 | 从系统分享发送 | 独立 ShareActivity 接收单文件、多文件及文本；在有发送能力的 Running 端点间选择，再选目标设备。排除本机，离线目标不可点。无服务、无文件、无可用目标各有状态。 |
| 14 | 发送队列 | 按端点、发送会话、文件显示目标、进度、完成和失败；可取消进行中的发送、移除已结束记录。Android 前台服务在离开界面后继续传输，通知提供进度和停止入口。 |
| 15 | 实时接收 | 收件箱订阅传输中的文件，显示来源、已收字节、总大小和进度，可按 senderID 和文件名取消。总览仅在 Running 且有待处理／接收中文件或有本端发送记录时显示 Taildrop 行。 |
| 16 | 已收文件 | 显示文件名、大小、来源和时间；打开、另存为、系统分享、单删、清空。需要时通过命令接口取文件到本地。加载中单独显示，首包确认收件箱和发送记录均空时自动返回。 |
| 17 | 已读、失败和通知回跳 | 进入有文件的收件箱后标为已读。工具导航和端点入口反映未读／发送失败，端点行失败提示优先。接收通知可按 tag 回到对应收件箱，发送通知可停止发送。 |

依据见 [收件箱及文件操作](https://github.com/SagerNet/sing-box-for-android/blob/faf6a7f5cdeb6b610a97b283cb314281c0336e23/app/src/main/java/io/nekohasekai/sfa/compose/screen/tools/TaildropInboxScreen.kt) · [系统分享面板](https://github.com/SagerNet/sing-box-for-android/blob/faf6a7f5cdeb6b610a97b283cb314281c0336e23/app/src/main/java/io/nekohasekai/sfa/compose/ShareActivity.kt) · [发送会话](https://github.com/SagerNet/sing-box-for-android/blob/faf6a7f5cdeb6b610a97b283cb314281c0336e23/app/src/main/java/io/nekohasekai/sfa/compose/screen/tools/TaildropSendManager.kt)。

### SSH 客户端与终端设置 · 7 项

| 编号 | 功能／界面 | Android 行为和边界 |
|---|---|---|
| 18 | SSH 入口 | 对端在线、非本机、至少一个 IP 且有 SSH host keys 时，设备页可连接，长按 peer 或工具端点也可发起。端点有多个目标时展开目标菜单。 |
| 19 | 连接选项与快速连接 | 输入用户名和终端类型，默认 `root`、`xterm-256color`；可按 stableID 记住选项，启用快速连接后跳过表单。可否登录由对端策略决定。 |
| 20 | 交互终端 | 经选定端点拨对端 TCP 22，校验状态提供的主机公钥，Android 客户端关闭 agent forwarding。支持输入、输出、PTY 尺寸变化、带可点 URL 的认证提示、退出码／信号和错误。 |
| 21 | 多会话与通知 | 新建、切换、关闭会话，可在菜单选其他已记住的设备。视图重建可接回进程内存中的会话，离开界面后的终端通知有前台抑制条件。进程死亡后的远端 shell 恢复没有同等保证。 |
| 22 | 终端外观 | 设置 → 应用 → Tailscale 终端配置；浅色和深色分别选择、搜索主题，并作用到终端。 |
| 23 | 字体管理 | 可跟随主题、选择系统字体、导入／管理字体，字号默认 14，设置页可调 8–32。 |
| 24 | Ghostty 自定义配置 | 浅色／深色各一份配置，可编辑、导入并持久保存。验收包括实际渲染效果；替换终端组件时须明确可兼容的指令。 |

依据见 [SSH 连接表单](https://github.com/SagerNet/sing-box-for-android/blob/faf6a7f5cdeb6b610a97b283cb314281c0336e23/app/src/main/java/io/nekohasekai/sfa/compose/screen/tools/TailscaleSSHPromptScreen.kt) · [会话数据与生命周期](https://github.com/SagerNet/sing-box-for-android/blob/faf6a7f5cdeb6b610a97b283cb314281c0336e23/app/src/main/java/io/nekohasekai/sfa/terminal/TailscaleSSHSessionStore.kt) · [终端设置各页](https://github.com/SagerNet/sing-box-for-android/tree/faf6a7f5cdeb6b610a97b283cb314281c0336e23/app/src/main/java/io/nekohasekai/sfa/compose/screen/settings) · [服务端会话适配及主机密钥校验](https://github.com/SagerNet/sing-box/blob/v1.15.0-alpha.17/daemon/started_service_tailscale_ssh.go)。

## 页面和配置边界

| 入口 | 页面及辅助界面 | 鸿蒙对应位置 |
|---|---|---|
| 工具 | 端点总览 → 此设备／其他设备（共用详情）、出口选择、Taildrop 收件箱；设备详情 → SSH 选项 → 终端。共 6 条工具子路由。 | 在现有 ToolsPage 的“网络”之前渲染动态分区。为这些子页保存 tag、peer 标识、返回栈及会话，使用 ArkUI 原有卡片、主题、返回和复制交互。 |
| 设置 | 终端配置、主题选择、字体选择、自定义配置编辑，共 4 条参数化或普通设置路由。 | 从设置进入；主题和自定义配置在浅／深色模式间共用同类页面。 |
| 系统 | 打开浏览器、二维码弹窗、文件选择／保存、分享给本应用、分享出去、拖放、进度通知及回跳。 | 浏览器 Want、二维码组件、DocumentViewPicker、系统分享和通知逐项适配。文件数据流和终端字节流应脱离页面生命周期。 |

配置的入口是已有配置里的 `endpoints[].type = "tailscale"`。参照 Android，工具页不承担创建 tailnet、管理用户／ACL、审批机器、签发 auth key 的职责。可选的 Tailscale DNS 服务器引用端点 tag，内核还支持证书提供器、DERP 服务等配置能力；Android 这组工具页面没有对应管理路由。SSH 到别的设备与“让别人 SSH 到这部手机”的 `ssh_server` 有不同的平台依赖，后者是另一个可行性项。[端点配置文档](https://sing-box.sagernet.org/configuration/endpoint/tailscale/) · [Tailscale DNS 配置](https://sing-box.sagernet.org/configuration/dns/server/tailscale/)

已有配置迁移时，重点核对下列字段。除目录映射和平台适配外，应保留配置作者的选择。

| 配置用途 | 涉及字段 | 对移植的要求 |
|---|---|---|
| 身份、控制服务器 | `tag`、`state_directory`、`hostname`、`auth_key`、`control_url`、`ephemeral` | 持久节点优先恢复已有身份；auth key 用于创建新节点。临时节点遵从临时注册语义。自定义控制服务器的认证地址取自后端。 |
| 路由和出口 | `accept_routes`、`advertise_routes`、`advertise_tags`、`advertise_exit_node`、`exit_node`、`exit_node_allow_lan_access` | 配置中的初始 exit_node 接受名称或 IP；选择器运行时写 stableID。广告路由需配合控制端批准及访问策略；区分本机发布出口、使用出口、仅连接普通 peer 三种配置。 |
| 传输与切网 | `listen_port`、`relay_server_port`、`relay_server_static_endpoints`、`udp_timeout`、`on_demand` 和 Dial Fields | 继承 detour、域名解析等已有拨号设置；按需休眠／恢复、移动网 UDP、指定监听端口分别留实机用例。 |
| 系统接口 | `system_interface`、`system_interface_name`、`system_interface_mtu` | 默认 userspace 可复用现有 VPN。显式要求系统接口的配置会触发创建另一张 TUN，需另验平台能力；不能静默忽略这一要求。 |
| 文件与入站 SSH | `taildrop_directory`、`ssh_server` 及 enabled、disable_pty、disable_sftp、disable_forwarding | 收件目录须可写，重启后能找到已收文件。入站 SSH 选项须按手机实际支持的服务能力处理。 |
| DNS 与业务选择 | `dns.servers[].type=tailscale`、`endpoint`、`accept_default_resolvers`、`accept_search_domain`，以及引用端点 tag 的 route、selector、detour | 保留 tailnet DNS 和短名搜索的既有策略，确保控制面域名有独立的引导解析；用受控流量检验配置选定的业务走向。 |

字段以[官方 alpha.17 配置结构](https://github.com/SagerNet/sing-box/blob/v1.15.0-alpha.17/option/tailscale.go)和[该标签的端点说明](https://github.com/SagerNet/sing-box/blob/v1.15.0-alpha.17/docs/configuration/endpoint/tailscale.md)为准。两套内核各自保留的扩展字段按各自版本验证。

## 鸿蒙现状、可复用部分与卡点

**版本选择会直接改变按钮能否工作。** 下表来自逐标签核对的 `adapter.TailscaleEndpoint`、端点实现和 `daemon.StartedService`，表示上游源码具备的能力。要在鸿蒙使用，还要编入 HAP 并接上运行实例。

| 对照内核 | daemon API | 状态／退出登录／出口／Ping／Taildrop | 单独的重新认证 |
|---|---:|---|---|
| 官方 alpha.16（README 基线） | 4 | 有 | 无 |
| reF1nd alpha.16-reF1nd.1（README 基线） | 6 | 有 | 无；仅比较版本号会误判 |
| 官方 alpha.17（对应发布包内版本名） | 5 | 有 | 有 |
| reF1nd alpha.17-reF1nd（对应发布包内版本名） | 7 | 有 | 有 |
| 官方 alpha.18（Android 对照） | 5 | 有 | 有 |

建议以发布包内两个 alpha.17 版本对应的源码为重建起点，用方法和构建结果发布能力标记。仅为重新认证而整体升级到 alpha.18 没有必要。SSH 客户端连接在 daemon 的双向流中实现；即便 Go 端已有 `adapter.TailscaleEndpoint`，也仍需对接终端流。[官方 alpha.16](https://github.com/SagerNet/sing-box/blob/v1.15.0-alpha.16/adapter/tailscale.go) · [reF1nd alpha.16](https://github.com/reF1nd/sing-box/blob/v1.15.0-alpha.16-reF1nd.1/adapter/tailscale.go) · [官方 alpha.17](https://github.com/SagerNet/sing-box/blob/v1.15.0-alpha.17/adapter/tailscale.go) · [reF1nd alpha.17](https://github.com/reF1nd/sing-box/blob/v1.15.0-alpha.17-reF1nd/adapter/tailscale.go) · [Android 对照内核](https://github.com/SagerNet/sing-box/blob/v1.15.0-alpha.18/daemon/started_service.go)

| 优先级 | 实际差距 | 移植含义 |
|---|---|---|
| 阻断构建 | 仓库 README／HAP 文件名写 alpha.16，1.0.6 HAP 里 `libentry.so` 写入 `1.15.0-alpha.17-reF1nd`，`libkernel_official.so` 写入 `1.15.0-alpha.17`。CMake 对应 `libsbbridge.a` 和 `libsbbridge_official.a`。发布头文件导出五个 SBWarp 方法，当前 Go 模板缺少实现，快速构建脚本还会检查 `warp.go`；检查过的 1.0.4 patch-kit 也未收录它。 | 先复原能构建现有功能的双内核源码和补丁清单。把现有预编译库换进去只能构建原功能；连续跑两次 update-core 默认会写同一个归档路径，需显式分开产物。 |
| 阻断进入真实网络 | 默认标签没有 `with_tailscale`。即便加入，Go 跑的是 linux/arm64 + OHOS musl。鸿蒙关闭 sing-box 的 netlink 网络监视，网卡枚举、默认路由监视、平台通知未接。VPN 先抓物理网络，再取 tun fd，并调用 `protectProcessNet`；socket 还有 `OH_NetConn_BindSocket`。 | 先走 userspace 端点。控制面 TLS／DNS、直连 UDP、DERP 及切网重绑分别测。reF1nd 和官方的 system binding、依赖和补丁有差异。既有 WARP 的 UDP 控制消息问题只能作为排查线索。 |
| 阻断工具页 | ArkTS 工具页是固定列表；Go 桥只持有 `*box.Box`。Android 用 libbox 命令客户端订阅，鸿蒙没有这条服务。VPN 模式的实例在扩展进程，UI 的 `kb()` 指向本进程。现有 `vpn-state.json` 是约 2 秒一次的存活心跳，Clash API 用于代理组和连接。 | 从持有实例的进程枚举 `Box.Endpoint().Endpoints()`，筛 `tailscale`，订阅 `adapter.TailscaleEndpoint`。用应用私有 IPC 送到 UI；本机代理回退模式接同一协议。 |
| 阻断部分现有配置 | 文件导入先要求 `outbounds` 数组，合法的仅端点配置可能在 UI 就被拒绝。VPN 从激活配置派生时保留顶层 endpoints，并会重建 TUN 入站及改写 local DNS。订阅走内置模板生成，官方模式展开节点，reF1nd 模式生成 provider；远端完整 JSON 的顶层 endpoints 不会因为订阅成功就自动成为激活配置。 | 区分完整配置和节点订阅；验收用原始文件、远端完整配置和实际生成的配置三方对照。核查 selector 成员、路由和 DNS 仍引用正确 tag；特别是官方静态展开的选择器会过滤成员。 |
| 身份与存储 | 上游 `state_directory` 默认相对目录 `tailscale`，`taildrop_directory` 默认 `Taildrop`。Android 设置工作目录；鸿蒙已分 `files/official`、`files/ref1nd`，当前 Go 桥从 background context 开始。Android 可取设备名称，鸿蒙 `TailscaleHostname()` 返回空。 | 为每个内核／配置／端点分配稳定的应用私有可写目录，明确显式目录的解析和共享语义。重启后复用原机器身份，多个端点避免抢同一目录。主机名遵从显式 hostname，提供可用的平台回退。 |
| 网络覆盖 | VPN 扩展写死了 IPv4 地址和 IPv4 默认路由、两个 DNS 地址及 MTU 1200。端点内部能给出 IPv6 peer 地址；能显示地址、应用内 Ping、系统应用能通过 VPN 访问是三种验收结果。 | 验证 MagicDNS 的 sing-box 解析和系统应用解析、IPv4/IPv6 的真实流量；按需补 VPN 地址与路由。出口选择只影响被分流到该端点的流量。 |
| 高风险扩展 | Android 使用 libghostty-android 和 Compose；Taildrop 使用 Android URI、前台服务和通知。鸿蒙平台 Shell、通知回调均未实现。 | Taildrop 先打通私有文件流，再做系统分享和通知；SSH 客户端先验证渲染器、输入法和密钥校验。Android 入站 SSH 另有本地 shell、用户解析及 root helper 路径，零售鸿蒙尚无等价验证。 |

鸿蒙源码定位：[构建标签和补丁](../tools/update-core.ps1) · [归档及双模块链接](../harmony/Demo/entry/src/main/cpp/CMakeLists.txt) · [Go 实例与生命周期](../tools/ohosbridge/bridge.go) · [平台接口](../tools/ohosbridge/platform.go) · [VPN 扩展](../harmony/Demo/entry/src/main/ets/vpnextension/VpnExtAbility.ets) · [心跳格式](../harmony/Demo/entry/src/main/ets/common/VpnState.ets) · [工具页及导入](../harmony/Demo/entry/src/main/ets/pages/Index.ets) · [配置派生](../harmony/Demo/entry/src/main/ets/common/KernelConfig.ets) · [订阅转换](../harmony/Demo/entry/src/main/ets/common/Subscriptions.ets)。

## 证据与验证范围

Android 取本地 dev 提交 `faf6a7f5`，鸿蒙取 main 提交 `b7203e3a`。发布包依据是 **1.0.6** 资产中两个 ELF 的 `.go.buildinfo`，通过分段读取检查了版本、标签、Go 1.26.11 及 c-archive 模式；没有把 HAP 文件名当作内核版本。可复核方式是从该 HAP 取出 `libs/arm64-v8a/` 下两个库，对两者分别运行 `go version -m`，核对 `-tags` 与 `-ldflags`。链接器写入的版本不能单独证明发行者使用了哪份未提交的本地补丁。[Android 基线](https://github.com/SagerNet/sing-box-for-android/tree/faf6a7f5cdeb6b610a97b283cb314281c0336e23) · [鸿蒙基线](https://github.com/huixiao666/HarmonyOS-sing-box/tree/b7203e3a2f07ac25662f5daabab1cadc5e8933e0) · [鸿蒙 1.0.6 资产](https://github.com/huixiao666/HarmonyOS-sing-box/releases/tag/1.0.6)

本次完成的是源码、构建产物和交互规格分析。未构建修改版 HAP、未在鸿蒙设备登录或切换真实出口；登录态持久化、UDP 直连、IPv6 系统流量、文件后台传输与 SSH 终端均保留为实施计划中的实机验收项。
