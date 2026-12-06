# 构建说明

## 环境

| 依赖 | 版本 / 说明 |
| --- | --- |
| DevEco Studio | 6.0 及以上，HarmonyOS SDK API 26 |
| HarmonyOS 手机 | API 26（HarmonyOS 7.0） |
| Go | 1.26.x（仅编译内核） |
| OpenHarmony NDK | 提供 aarch64 clang 与 sysroot |

`build.ps1` 会自动在以下位置找 DevEco：

```
E:\Program Files\Huawei\DevEco Studio
C:\Program Files\Huawei\DevEco Studio
D:\Program Files\Huawei\DevEco Studio
```

也可以用参数指定：

```powershell
powershell -File harmony/Demo/build.ps1 -DevEco "D:\DevEco Studio"
```

## 1. 准备内核静态库

仓库不包含 146 MB 的 `libsbbridge.a`（GitHub 单文件限制）。需要先编译：

```powershell
powershell -File tools/update-core.ps1 -Version 1.15.0-alpha.16 -SkipHap
```

脚本默认 `-Root` 为仓库根目录，要求本机有：

- Go：`tools/go/go/bin/go.exe`；
- NDK：`ndk/llvm/bin/clang.exe`、`ndk/sysroot`；
- 垫片：`tools/shim`（`ar.exe` 等）。

如果目录不同，改脚本顶部的 `$go`、`$ndk`、`$shim`，或直接设置 `CGO_*` 后用 `go build -buildmode=c-archive -o dist/libsbbridge.a ./ohosbridge`。

编译产物会复制到 `harmony/Demo/entry/libs/arm64-v8a/libsbbridge.a`。

## 2. 签名

见 [SIGNING.md](SIGNING.md)。仓库里的 `build-profile.json5` 故意留空 `signingConfigs`，
用 DevEco 自动签名即可。

## 3. 构建 HAP

```powershell
powershell -File harmony/Demo/build.ps1
```

产物：

```
harmony/Demo/entry/build/default/outputs/default/entry-default-signed.hap
```

## 常见问题

- **`hvigorw` 找不到**：DevEco 安装路径不对，用 `-DevEco` 指定；
- **`libsbbridge.a` missing**：先做第 1 步；
- **签名失败**：没有配置签名，或 bundleName 与证书 profile 不一致；
- **内核编译时 `proxy.golang.org` 超时**：脚本已固定 `GOPROXY=https://goproxy.cn,https://goproxy.io,direct`；
- **`undefined symbol: Cronet_Buffer_*`**：构建标签里带了 `with_naive_outbound`，去掉即可（脚本默认已去掉）。
