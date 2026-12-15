# feat: 移植 Android Tailscale 端点工具，支持 Taildrop 与 SSH

## 改动说明

原应用可以加载包含 Tailscale 的内核配置，但缺少对应的端点工具与交互入口。本 PR 将 Android 端的 Tailscale 工具流程移植到 HarmonyOS：导入完整配置并启动服务后，工具页自动显示 Tailscale 端点，可查看状态、完成登录、管理出口、收发文件和连接 SSH。

入口使用运行中的本机内核，无需填写 sing-box 管理 API 地址或密钥。页面沿用现有鸿蒙应用的分组、行样式和浅深色主题。

## 功能范围

- **状态与设备**：端点发现、登录浏览器／二维码、重新认证与登出、当前设备与 tailnet、按用户分组的设备列表、在线及能力标记、设备详情、出口节点选择／清除、可取消的 Ping。
- **Taildrop**：多文件发送、系统分享进入、发送队列及取消、接收进度及取消、文件打开／另存／分享／删除、未读标记与通知回跳。发送任务由内核服务持有，离开工具页后继续执行。
- **SSH**：校验 tailnet 提供的主机公钥，支持用户名／终端类型记忆、多会话、UTF-8／ANSI、PTY resize、退出状态及通知回跳；终端提供独立浅深色主题、字体导入和部分 Ghostty 配置兼容。
- **配置与隔离**：订阅显式区分“节点”和“完整配置”，保留 endpoints、DNS、route；默认身份与收件目录按内核及有效端点 tag 隔离，重启复用身份；跨端点／内核／服务代次的旧响应和文件操作被拒绝。

## 实现与配套修复

- 两套内核均启用 `with_tailscale`，通过权限为 `0600` 的应用私有 Unix socket 提供异步状态和操作；只有实际存在 Tailscale 端点时才创建本机控制服务。
- 适配 OHOS NetManager，并同步上游 NetworkManager／InterfaceFinder；补齐 Go 动态 TLS、gVisor TUN 元数据权限和原工程缺失的 WARP MASQUE 桥接，使整包可以从源码构建。
- 增加本机代理服务模式；VPN／本机代理的统计控制器避开已有监听端口。文件以 64 KiB 分块，发送最多四路并发；SSH 输出缓存有界。
- 通知遵守系统许可与应用开关，后台收件不会提前标已读；恢复出厂前的备份仅包含配置，不归档运行时 Tailscale 身份文件、收到的文件或旧备份。
- 本地打包 xterm.js、addon-fit 与许可证，终端不依赖 CDN。

**版本号、versionCode 和 bundleName 保持作者基线不变。**

## 界面

以下为鸿蒙模拟器中的实际页面截图。截图用于展示 UI；登录、网络与传输的验收范围见后文。

| 工具页端点入口 | 未登录状态与认证入口 | 终端主题配置 |
| --- | --- | --- |
| ![工具页 Tailscale 入口](images/tailscale-pr/01-tools.jpeg) | ![Tailscale 需要登录](images/tailscale-pr/02-needs-login.png) | ![终端浅深色主题及自定义配置入口](images/tailscale-pr/03-terminal-settings.jpeg) |

## 验证

| 检查 | 结果 |
| --- | --- |
| 官方与 reF1nd 双内核交叉编译、完整 HAP 构建 | 通过 |
| HAP ZIP CRC、双内核发布自检 | 通过，发布自检 0 项警告 |
| Go UT／宿主集成测试 | 两套依赖各 33 项通过，开启 `-race`；常驻模拟器 fixture 默认跳过 |
| 前端纯逻辑及控制器回归 | 14 组通过，覆盖乱序响应、跨端点操作、通知竞态、配置模式及备份边界 |
| 覆盖率 | Go 测试模块语句覆盖 78.7%；配置筛选、通知偏好、终端偏好三个完整纯逻辑模块的行／分支／函数覆盖均为 100%，设置失败门槛 |
| 边界与错误路径 | 分块大小／偏移／重放、零字节文件、会话及队列上限、取消与磁盘失败、畸形协议、SSH 输入／尺寸、关键条件独立变化均有回归 |
| TLS 与 gVisor 补丁回归 | 通过 |

测试中复现并修复了已结束 SSH 会话仍可能接收输入的问题。统一测试入口及覆盖范围见 [TAILSCALE-TESTING.md](TAILSCALE-TESTING.md)。

**已有真机验证（官方内核、此前调试构建）**：登录与重启／覆盖安装后身份恢复、直连 Ping 和 HTTP、双向文件大小与 SHA-256、系统分享、真实 SSH／多会话／主题／字体、Taildrop／SSH 通知回跳及前台通知抑制。最新的评审与测试补充修复通过宿主回归和整包构建，尚未完整重跑真机 ST。

## 边界与待验证项

- 终端使用 ArkWeb + xterm.js；Ghostty 配置为限定指令兼容，未移植整个 Ghostty 库与全部主题。
- reF1nd 真机 VPN、实际公网出口、MagicDNS 解析、强制 DERP、Wi-Fi／蜂窝切换、长期后台及审批／密钥过期等条件尚未完整验收。双内核构建及宿主测试不代表这些场景已通过。
- SSH 会话跨页面保留，进程或内核停止后不恢复远端 shell；系统拖放、中文输入法及旋转仍需设备验证。

完整实现与验收范围见 [TAILSCALE-IMPLEMENTATION-STATUS.md](TAILSCALE-IMPLEMENTATION-STATUS.md)。
