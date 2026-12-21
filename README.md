# sing-box for HarmonyOS（非官方）

在 HarmonyOS 上用 `VpnExtensionAbility` + Go 版 **sing-box** 内核跑起来的代理客户端。
界面参考 sing-box 官方 Android 客户端（SFA），内核通过 NAPI 静态链接进 `libentry.so`。

> 非官方项目，与 SagerNet / sing-box 官方无关。内核为 GPL-3.0，本项目同样以 GPL-3.0 发布。

## 双内核（1.0.2 起）

一个安装包里同时带 **官方内核** 和 **reF1nd 内核**，在 **设置 → 核心 → 内核** 一键切换，切换后重启 App 生效。

- 两套内核各有独立的数据目录：`files/ref1nd/`、`files/official/`（配置、订阅、规则集、日志互不干扰）；
- 官方内核不支持订阅的 `providers` 字段，所以在官方模式下添加订阅会自动把节点展开成静态配置；
- 升级时旧数据会自动迁移到 `files/ref1nd/`。

详见 [docs/WHATS-NEW-1.0.2.md](docs/WHATS-NEW-1.0.2.md)；1.0.3 的后台保活、防崩溃、数据体积、聊天页主题、鸿蒙化改动见 [docs/WHATS-NEW-1.0.3.md](docs/WHATS-NEW-1.0.3.md)；1.0.6 修复了「启动服务被误判为失败」的问题，见 [docs/WHATS-NEW-1.0.6.md](docs/WHATS-NEW-1.0.6.md)。；**1.0.8（开发版 1.0.31）** 的后台保活 + 崩溃自愈、UI 官方化与真机修复见 [docs/RELEASE-NOTES-1.0.31.md](docs/RELEASE-NOTES-1.0.31.md)；**1.0.9** 合并 PR #2（@aixmoyu）：Tailscale 端点工具 / Taildrop / SSH 终端，见 [docs/RELEASE-NOTES-1.0.9.md](docs/RELEASE-NOTES-1.0.9.md)。；**1.1.0** 新增 OpenVPN（.ovpn）导入、默认完整配置模板、with_openvpn 双内核，见 [docs/RELEASE-NOTES-1.1.0.md](docs/RELEASE-NOTES-1.1.0.md)；**1.1.2** 修复已知问题并补充文档说明，见 [docs/RELEASE-NOTES-1.1.2.md](docs/RELEASE-NOTES-1.1.2.md)；**1.1.3** 修复已知问题、文档说明（第十九轮深度审计 17 组修复），见 [docs/WHATS-NEW-1.1.3.md](docs/WHATS-NEW-1.1.3.md)。

## 下载

| 安装包 | 内核 | 订阅 |
| --- | --- | --- |
| `HarmonyOS-sing-box-1.1.3-unsigned.hap`（未签名，需重签后安装；2026-12-21 内核更新版，152,354,205 B；1.1.2 的旧包仍保留在旧 Release） | 官方 `1.15.0-beta.4` + [reF1nd](https://github.com/reF1nd/sing-box) `1.15.0-beta.2-reF1nd` 双内核 | ✅（reF1nd 模式支持 providers） |

最新版本：<https://github.com/huixiao666/HarmonyOS-sing-box/releases/latest>

调试签名包用于已纳入本机调试证书的测试设备；未签名包需用 DevEco 自动签名后再装，见 [docs/SIGNING.md](docs/SIGNING.md)。

> 1.0.2 起改为**双内核单包**：两套 Go 内核各编成一个独立 NAPI 模块，都能静态链进同一个 HAP；切换内核等于换一整套数据目录。
## 功能

- **仪表盘**：上传/下载曲线、内存/协程、入站/出站/隧道连接数、Clash 模式切换、配置切换；
- **日志**：内核日志实时跟随，支持级别切换、搜索、暂停；
- **连接**：连接列表 + 内核隧道行（受保护、绕过 TUN），入站/出站/隧道统计；
- **节点**：单节点测延迟、多选测速、全部测速，延迟按档位着色；
- **工具**：网络质量（URL / 串行 / HTTP3 / 最大运行时间）、STUN 测试、崩溃/内存不足/电源报告；
- **Tailscale（1.0.9，由 @aixmoyu 贡献）**：端点状态 / 登录 / 出口节点 / Ping，Taildrop 文件互传，SSH 终端（xterm.js，多会话、主题、字体）；
- **OpenVPN（1.1.0）**：配置列表 →「导入 OpenVPN（.ovpn）」→ 粘贴 .ovpn 链接（VPN Gate 确认页链接也行，自动抓 UDP+TCP 合并）或选本地 .ovpn → 自动转成 sing-box openvpn-client endpoint 配置（完整分流模板、域名先解析成 IP、VPN Gate 自动 vpn/vpn + auth_retry=nointeract）；内核默认带 with_openvpn。
- **设置**：应用、核心、服务、配置覆盖、远程控制、特权增强，以及文档/源代码/赞助外链；
- 深浅色跟随系统；设置持久化到 `files/ui-settings.json`。

## 订阅链接

配置卡片 → ＋ → **订阅链接**，粘贴机场给的订阅地址即可。

实现走内核的 `providers`（订阅源）能力，而不是在 App 里手搓解析：

- 内核自己下载订阅，支持 **base64 节点列表**（`vmess://` / `vless://` / `ss://` / `trojan://` / `hysteria2://` / `tuic://`）、
  **Clash YAML**、**sing-box JSON**、**SIP008**；
- 节点显示为 `订阅名/节点名`，挂进「🟢 自动-测速」(urltest)，再由「📦 sing-box」选择器引用；
- 默认 **24h 自动更新**；订阅页可「立即更新」（`PUT /providers/proxies/{tag}`，实测 12.7s/204）；
- 订阅页显示流量与到期时间（读 `subscription-userinfo` 响应头）；
- 原配置的 DNS、分流规则、规则集原样保留——规则只引用组名，换订阅不用改规则。

> `providers` 是 [reF1nd/sing-box](https://github.com/reF1nd/sing-box) 分支独有的能力（上游 SagerNet 版没有），
> 本项目内核因此使用该分支：`1.15.0-beta.2-reF1nd`（2026-12-21 起；此前为 `1.15.0-beta.1-reF1nd`），官方内核同步升级到 `1.15.0-beta.4`，细节见 `docs/KERNEL.md`。

订阅下载单独指定了 DNS（UDP 223.5.5.5 + `ipv4_only`）：系统解析器在纯 IPv4 网络上可能只回
AAAA，直连 dial 会失败并让内核启动直接 FATAL；provider 的健康检查默认关掉，延迟测试交给
urltest，冷启动约 2s（开启健康检查时实测要 40s+）。

## 截图

| 仪表盘 | 连接 | 日志 |
| --- | --- | --- |
| ![dashboard](screenshots/ui-alpha16-dashboard.jpg) | ![conns](screenshots/ui-alpha16-conns.jpg) | ![logs](screenshots/ui-alpha16-logs.jpg) |

| 核心 | 网络质量 | STUN |
| --- | --- | --- |
| ![core](screenshots/ui-settings-core.jpg) | ![quality](screenshots/ui-quality-result.jpg) | ![stun](screenshots/ui-stun-result.jpg) |

更多截图见 `screenshots/`。

## 已知限制

- 仅 **arm64-v8a**，HarmonyOS API 26（DevEco 6.0）；
- **鸿蒙 PC（2in1）暂不支持内核**：应用可打开，但代理不可用。原因已完整排查并记录在
  [docs/HARMONYOS-PC-KERNEL.md](docs/HARMONYOS-PC-KERNEL.md) —— 系统同时阻断了两条路：
  `dlopen` 拒绝 Go 库的 initial-exec TLS 重定位，应用私有目录又被挂载为 `noexec`
  （`execve` 返回 `EACCES`）。手机/平板不受影响；
- **分应用代理 / 自动重定向**：HarmonyOS 没有对应系统接口，设置只保存偏好；
- **远程控制**：只保存服务器地址，未接远程协议；
- **通知**：两个开关只保存偏好，未接系统通知；
- **特权增强**：没有 ROOT / LSPosed，隐藏设置、接口重命名仅展示；
- 内核为 sing-box `1.15.0-beta.2-reF1nd`（预发布版；官方内核 `1.15.0-beta.4`），配置字段随上游变化，升级见 `docs/KERNEL.md`；
- 订阅只在 **reF1nd 内核**下有效（上游没有 `providers`），换成官方内核后配置里要删掉 `providers`。

## 目录

```
harmony/Demo/          HarmonyOS 工程（ArkTS + NAPI）
tools/ohosbridge/      Go 侧 C 接口（SBStart/SBStop/SBStats/SBVersion）
tools/update-core.ps1  下载/打补丁/编译 sing-box 内核并重建 HAP
screenshots/           界面截图
docs/                  构建、签名、内核说明
```

## 构建

> 完整步骤（含签名与排错）见 [docs/BUILD.md](docs/BUILD.md)；交给 AI agent 时让它先读 [AGENTS.md](AGENTS.md)。

环境：

- DevEco Studio 6.0（HarmonyOS SDK API 26）；
- Go 1.26（仅编译内核时需要）；
- OpenHarmony NDK（`clang` + sysroot，编译内核时需要）。

步骤：

1. 生成内核静态库（或直接下载 Release 里的预编译库，省掉 Go + NDK）：

   | 预编译内核 | 说明 |
   | --- | --- |
   | `sing-box-1.1.3-core-libs.zip` → `libsbbridge.a` | reF1nd `1.15.0-beta.2-reF1nd` 内核（带订阅 providers），构建为 `libentry.so` |
   | 同上 → `libsbbridge_official.a` | 官方 `1.15.0-beta.4` 内核，构建为 `libkernel_official.so` |

   把下载的 `.a` 放到 `harmony/Demo/entry/libs/arm64-v8a/` 即可直接构建 HAP。

   想自己编（需要 Go 1.26.11 + OpenHarmony NDK）：

   ```powershell
   powershell -File tools/update-core.ps1 -Version 1.15.0-beta.2-reF1nd -Repo reF1nd/sing-box -SkipHap
   ```

2. 用 DevEco Studio 打开 `harmony/Demo`，配置签名（见下）；
3. 构建：

   ```powershell
   powershell -File harmony/Demo/build.ps1 -DevEco "C:\Program Files\Huawei\DevEco Studio"
   ```

   产物在 `harmony/Demo/entry/build/default/outputs/default/`：配了签名是 `entry-default-signed.hap`，没配签名是 `entry-default-unsigned.hap`（必须再签名才能安装）。

## 回归测试

Tailscale 的纯逻辑 UT、宿主 IPC／SSH 集成测试及覆盖率门槛见 [docs/TAILSCALE-TESTING.md](docs/TAILSCALE-TESTING.md)。统一入口为 `bash tools/test-tailscale.sh --help`，不需要操作手机或登录真实网络。

## 签名与安装（重要）

Release 里的 `singbox-1.0.0-release.hap` 是**发布证书**签名，profile 不绑 UDID，
但 HarmonyOS 只信任 AppGallery 分发的发布包——直接 `hdc install` 会报
`9568322 signature verification failed due to not trusted app source`。
发布包请用于 AGC 内部测试/上架，详见 [docs/SIGNING.md](docs/SIGNING.md)。

想直接 `hdc install` 到手机，需要**调试签名**：

1. 用 DevEco 打开项目，登录华为账号，连接手机，勾选自动签名后重新构建；
2. 或用 AGC 调试证书 + 调试 Profile（profile 里绑定设备 UDID）重新签名。

首次启动系统会弹「是否允许使用 VPN？」，必须点允许。

## 内核与补丁

内核 `1.15.0-beta.2-reF1nd`（[reF1nd/sing-box](https://github.com/reF1nd/sing-box)，带订阅源 `providers` 等能力；
官方内核同步使用 `1.15.0-beta.4`），并打了几个 HarmonyOS 必需的补丁（以下 5 条为初版说明，均为历史记录）：

- `option/tun.go` + `protocol/tun/inbound.go`：把系统 VPN 扩展拿到的 tun fd 传进 sing-tun；
- `route/network.go`：鸿蒙禁止 netlink，禁用网络监视器（否则日志每秒刷 `netlinkrib: permission denied`）；
- gVisor `IsSocketFD`：VPN tun fd 不允许 `fstat`，按非 socket 处理；
- `ohosbridge`：`SBStart/SBStop/SBStats/SBVersion` 等 C 接口；
- `platform_openinterface_*.go`：上游与 reF1nd 的 `PlatformInterface` 签名不同
  （`OpenInterface` 多一个参数、reF1nd 多了 `CreateAutoRedirectListener`），用 `ref1nd` 构建标签切换。

以上补丁已在 2026-12-21 复刻到 beta.4 / beta.2-reF1nd 源码树，详见 `docs/WHATS-NEW-1.1.3.md` 的“内核更新（2026-12-21）”一节，
另外还有 sing-tun `tun_linux_flags.go` 的 `TUNGETIFF` 放行、`UDPEgressPool` nil 守卫、wireguard-go `listenNet` bind 次序修正与关闭 GSO/PKTINFO、WARP-MASQUE 端点 `warp-masque`。

换上游/换分支只要给脚本指定仓库（示例；`-SkipHap` 只编库）：

```powershell
# 官方版
powershell -File tools/update-core.ps1 -Version 1.15.0-beta.4 -SkipHap
# reF1nd 版（自动追加 ref1nd 构建标签；订阅 providers 只在带 -reF1nd 的标签里）
powershell -File tools/update-core.ps1 -Version 1.15.0-beta.2-reF1nd -Repo reF1nd/sing-box -SkipHap
```

细节见 `docs/KERNEL.md`。

## License

GPL-3.0。本项目链接/分发了 [sing-box](https://github.com/SagerNet/sing-box)（GPL-3.0），
完整许可证见 [LICENSE](LICENSE)，版权声明见 [NOTICE](NOTICE)。
