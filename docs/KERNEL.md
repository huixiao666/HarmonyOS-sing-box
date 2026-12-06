# 内核与补丁

当前内核：**sing-box 1.15.0-alpha.16-reF1nd.1**
（[reF1nd/sing-box](https://github.com/reF1nd/sing-box)，上游 `1.15.0-alpha.16` 的分支）。

## 为什么用 reF1nd 分支

订阅链接（订阅源 `providers`）是 reF1nd 分支独有的：上游 SagerNet 版 `option/options.go`
里没有 `providers` 字段，写了会被忽略。reF1nd 在 `provider/parser` 里实现了完整解析
（base64 节点列表 / Clash YAML / sing-box JSON / SIP008），在 `provider/remote` 里做了
下载、缓存、`update_interval` 自动更新与 `subscription-userinfo` 解析，
所以 App 侧只需要把订阅 URL 写进配置，节点由内核注入成 `provider/节点名`。

## 为什么其他部分要改

sing-box 官方没有 HarmonyOS 目标，直接搬过来会遇到四个问题：

### 1. 系统 VPN 的 tun fd 传不进去

HarmonyOS 的 `VpnExtensionAbility` 通过 `VpnConnection.create()` 拿到一个 tun fd，
但 sing-box 的 tun inbound 只接受自己创建的设备。

补丁：

- `option/tun.go`：`TunInboundOptions` 增加
  `FileDescriptor int \`json:"file_descriptor,omitempty"\``；
- `protocol/tun/inbound.go`：把 `options.FileDescriptor` 传给 `tun.Options`。

配置里由 App 写入 `"file_descriptor": <fd>`。

### 2. 鸿蒙不允许 netlink

`route/network.go` 会创建网络监视器，每秒调 `netlinkrib`，在鸿蒙上被 SELinux 拒绝：

```
ERROR network: update interface: route ip+net: netlinkrib: permission denied
```

上游 alpha.15 删除了 `route.DisableNetworkMonitor`，本地在 `route/network.go` 加回：

```go
var DisableNetworkMonitor bool

// NewNetworkManager 里：
if DisableNetworkMonitor {
    return nm, nil
}
```

`ohosbridge` 在 `SBStart` 开头置 `route.DisableNetworkMonitor = true`。

### 3. gVisor 的 `IsSocketFD`

`pkg/tcpip/link/fdbased/endpoint.go` 用 `unix.Fstat` 判断 fd 类型，
鸿蒙 VPN fd 不允许 fstat（EACCES）：

```go
if err := unix.Fstat(fd, &stat); err != nil {
    // OHOS patch
    return false, nil
}
```

这段在 Go 模块缓存里，`update-core.ps1` 会在 `go mod download` 后自动重打。

### 4. 构建标签与链接参数

- 默认标签带 `with_naive_outbound`，依赖 Cronet 静态库，OHOS 链接报
  `undefined symbol: Cronet_Buffer_*`；脚本改用：
  `with_gvisor,with_quic,with_utls,with_clash_api,with_wireguard,with_dhcp,with_acme`；
- REALITY 节点需要 `with_utls`；
- oomkiller 的 linkname 需要 `-ldflags -checklinkname=0`；
- 注入版本：`-X 'github.com/sagernet/sing-box/constant.Version=<version>'`。

## 升级内核

```powershell
powershell -File tools/update-core.ps1 -Version 1.15.0-alpha.16
```

脚本会：

1. 从 GitHub 下载对应 tag 源码到 `src/sing-box-<version>`；
2. 复制 `tools/ohosbridge`；
3. 打 `file_descriptor` 两处补丁；
4. 打 `route/network.go` 的 `DisableNetworkMonitor` 补丁；
5. `go mod download`（走 goproxy.cn）；
6. 重打 gVisor `IsSocketFD` 补丁；
7. 编译 `libsbbridge.a` 并复制到 `entry/libs/arm64-v8a/`；
8. 默认继续重建 HAP（`-SkipHap` 可跳过）。

升级后注意：

- 新版本可能删除/改名配置字段。alpha.16 起严格校验，旧配置里的
  `udp_disable_domain_unmapping` 等字段会直接导致内核启动失败；
- 如果 App 之前已生成过 `files/config.json`，删掉它让 App 重新复制 rawfile；
- 看 `files/kernel.log` 是否有 `parse config` / `unknown field`。

## 接口

`tools/ohosbridge` 暴露：

| 函数 | 作用 |
| --- | --- |
| `SBStart(configJson)` | 后台 goroutine 启动内核 |
| `SBStop()` | 停止 |
| `SBState()` | 0 停止 / 1 启动中 / 2 运行 / 3 失败 |
| `SBStats()` | 内存、goroutine 数 JSON |
| `SBVersion()` | 内核版本字符串 |
| `SBLastError()` | 最近错误 |
| `SBReadLog()` | 读崩溃日志 |

NAPI 侧在 `entry/src/main/cpp/napi_init.cpp`。
## 构建标签切换上游差异

`PlatformInterface` 在两条分支上签名不同：

| 方法 | 官方 alpha.16 | reF1nd alpha.16 |
| --- | --- | --- |
| `OpenInterface` | `(options, platformOptions)` | `(options, platformOptions, androidVPNRouteBypass)` |
| `CreateAutoRedirectListener` | 不存在 | `(inet6 bool) (int, error)` |

`tools/ohosbridge/` 里按构建标签分开实现：

- `platform_openinterface_default.go`（`!ref1nd`）：官方签名；
- `platform_openinterface_ref1nd.go`（`ref1nd`）：reF1nd 签名 + 自动重定向返回「不支持」。

`tools/update-core.ps1` 在版本号或仓库名含 `reF1nd` 时会自动追加 `ref1nd` 标签：

```powershell
powershell -File tools/update-core.ps1 -Version 1.15.0-alpha.16-reF1nd.1 -Repo reF1nd/sing-box -SkipHap
```

## 订阅下载走哪条链路

provider 的下载使用 `route.default_http_client`（本配置里是 detour 到「📦 sing-box」的 `rule` 客户端），
和 mihomo 的 proxy-provider 一样经代理出网；首次启动时代理组还没有节点，内核按直连加载。
`detour: "DIRECT"` 不能用于 http client —— 上游 `common/dialer/detour.go` 明确拒绝
"detour to an empty direct outbound makes no sense"。
