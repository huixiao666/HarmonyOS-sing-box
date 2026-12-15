# Tailscale.4：安卓流程与鸿蒙 UI 对齐验证

> 后续真机版本 tailscale.5 已替代本包，新增官方内核真实 VPN 启动验收。本文保留 tailscale.4 的安卓／模拟器对齐证据，最新见[真机验证](TAILSCALE-PHONE-VALIDATION.md)。

2026-12-12 · 1.0.7-tailscale.4 / 1000010。本记录替代 tailscale.3 的“用虚构远程 daemon 联调即可代表移植完成”的验证口径。

## 修正后的正常流程

用户导入带 `endpoints[].type = tailscale` 的完整配置，启动本机服务。工具页依据本机内核状态自动显示“端点 → Tailscale”；服务停止或无端点时隐藏该分区。进入端点后显示状态，内核返回 AuthURL 时出现“打开登录页面”和“显示登录二维码”。AuthURL 尚未生成、且内核支持时提供重新认证。只有 Running 才显示此设备、出口候选与相应网络设备。

本机 Tailscale 不需要填写 sing-box 管理 API、地址或密钥。本轮已移除该表单、记住目标和自动恢复远程连接的 UI；源码保留的远程传输适配不再作为本机使用入口。通知授权回到设置 → 应用 → 通知。

## UI 对齐

- 与现有工具行一致：56vp 行高、16sp 主标题、19vp 图标、15vp 箭头、16vp 左右内边距。
- 与现有子页一致：返回栏、20sp 页标题、20vp 页面边距，灰色背景、白色／深色资源卡片及细分割线。状态值采用应用已有的右侧数值布局，保留安卓的状态语义和显隐条件。
- 状态、登录操作属于同一张卡片；二维码是可通过返回／点击外部关闭的弹窗。
- 此设备、账户、出口选择、SSH、Taildrop 和终端设置使用同一套分组与颜色资源；去掉默认系统大蓝色胶囊按钮。

## 实际使用的配置和环境

使用用户在本轮提供的 Chorus default 订阅。URL 的 token、节点凭据和认证 URL 均不写入报告、源码或 HAP。完整配置含 1 个 Tailscale 端点 `ts-ep`，未带 auth key；保留 endpoints、DNS、route、服务、出站等字段。导入后的选择会持久保存，应用重启不会退回原默认配置。

安卓对照：本机 `cbn-analysis` 模拟器，Android API 30 / ARM64，官方 SFA 1.15.0-alpha.18；没有操作 ADB 列表中的投影仪。首次启动遇到远程规则集 HTTP 403，重试同一配置后成功，未修改订阅。用户亲自在安卓模拟器完成 VPN 授权。

鸿蒙：Mate 90 Pro / HarmonyOS API 26 / ARM64。通过真实本机 Go 实例、私有 IPC 与真实 Tailscale 控制连接验证，没有使用虚构 daemon。新增设置 → 服务 → 服务模式，本机代理模式保留完整配置，只在运行时移除 TUN 入站；原始订阅不变。VPN 模式仍为默认值。本轮鸿蒙未接受系统 VPN 授权，实际验证采用本机代理模式。

## 修复的实际启动问题

真实配置暴露了此前 fixture 未覆盖的问题：Tailscale 的 Linux 网卡枚举调用 netlink，被鸿蒙沙箱拒绝，报 `netlinkrib: permission denied`。

现在 sing-box 和 Tailscale 使用 OHOS NetManager 提供的物理网卡、地址、DNS、网络类型与默认网络。网卡索引先经 libc 查询，必要时用 `SIOCGIFINDEX` 获取真实值，不把 netId 冒充接口索引。枚举列表不含默认网络时，补查系统默认／已捕获物理网络。VPN 接口按名称和 bearer 排除，socket 仍绑定物理网络。每 2 秒检查网络快照，更新／断网通过平台 monitor 通知内核，关闭时结束轮询。原生默认网络句柄读写加入互斥保护。

该修复已用真实订阅打通初始化和登录 URL 生成。Wi-Fi／蜂窝真实切换、VPN 模式下的出口流量仍须真机验收。

## 验证结果

| 检查 | 结果 |
|---|---|
| 安卓原配置导入、启动 | 通过；第一次公开规则集 403，重试成功 |
| 安卓未登录界面 | 真实 Needs login、Open Auth URL、Show Auth URL QR Code，二维码弹窗通过 |
| 鸿蒙 reF1nd 本机启动 | 真实配置启动，自动发现 ts-ep，通过 |
| 鸿蒙未登录页面 | 实际显示“需要登录”“打开登录页面”“显示登录二维码”，无管理 API 表单 |
| 鸿蒙二维码 | 弹窗实际出现，返回可关闭；认证地址不归档 |
| 鸿蒙浏览器跳转 | 点击登录后系统浏览器进入前台；未代替用户登录账户 |
| 官方内核本机验证 | 同一实际订阅启动成功，显示真实 NeedsLogin、打开登录页面与显示登录二维码 |
| Go 回归 | 两套依赖树各 20 项在 -race 下通过，1 个显式启动的 fixture 默认跳过；新增地址解析、默认网络、切网、断网、关闭与错误验证 |
| ArkTS 纯逻辑 | 完整配置识别、持久化、代理模式保留 endpoints/DNS/route 和原始订阅、终端配置回归通过 |
| 构建 | 双内核与 assembleHap 成功，两个 ELF 含 with_tailscale，TLS 检查通过 |

交付目录 `alignment/` 保存 `android-stopped-tools.png`、`android-running-tools.png`、`android-needs-login.png`、`harmony-stopped-tools.png`、`harmony-needs-login.png` 和 `compare.html`。生成过登录二维码的截图仅作本地调试，没有把认证 URL 提取为文本交付。

## 最终交付

`HarmonyOS-sing-box-1.0.7-tailscale.4-dual-unsigned.hap`，143,698,515 字节，SHA-256 `705b5c44f8622f9af4e160e4996f4c697e8c44df7c554527190e5d0ef27172d3`。官方与 reF1nd 双内核，arm64，API 26，调试未签名包。`verify-release.ps1 -ExpectKernel dual -AllowUnsigned` 为 PASS、0 项警告，ZIP CRC、动态 TLS 与订阅域名未打包检查均通过。模拟器已安装最终包；零售真机仍需对应设备调试签名。

测试连接已停止，鸿蒙恢复 reF1nd 内核，工具页停止状态不显示端点。临时熄屏超时覆盖的恢复命令返回失败，未能确认该系统设置已恢复；未继续修改系统设置。测试用订阅仅留在模拟器私有配置与宿主临时调试目录，不进入发行资源。

## 仍未计入完成的验收

尚未完成真实账户登录后的 tailnet／self／peer、实际出口流量、真实 Taildrop 收发哈希、真实 SSH 设备、VPN 扩展进程和后台保活的全链路验收。此前 fixture 与本地 SSH 测试仍有价值，但不再把它们描述为真实 tailnet 验收。Ghostty 仍是既有的限定配置兼容范围，未移植完整 Ghostty 库及全量主题。
