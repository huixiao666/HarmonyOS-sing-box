# AGENTS.md

给 AI agent 的入口。人看 [README](README.md)，构建细节看 [docs/BUILD.md](docs/BUILD.md)，签名看 [docs/SIGNING.md](docs/SIGNING.md)。

## 这是什么

HarmonyOS 上的 sing-box 客户端：ArkTS 界面 + Go 内核（`libsbbridge.a`，静态链进 `libentry.so`），通过 `VpnExtensionAbility` 拿 tun fd 做全局代理。GPL-3.0。

仓库只放源码和文档；**内核库和安装包在 [Releases](../../releases)**。

## 三条路线（选一条，别混）

```powershell
# A. 只想装：下载 Release 里的 HAP，再用 DevEco 自动签名装
#    HarmonyOS-sing-box-1.15.0-alpha.16-{ref1nd|official}-unsigned.hap

# B. 改界面/功能：下载内核库，覆盖后构建
Copy-Item .\libsbbridge-alpha16.a harmony\Demo\entry\libs\arm64-v8a\libsbbridge.a -Force
powershell -NoProfile -ExecutionPolicy Bypass -File harmony/Demo/build.ps1

# C. 改内核：需要 Go 1.26 + OpenHarmony NDK
powershell -NoProfile -ExecutionPolicy Bypass -File tools/update-core.ps1 `
  -Version 1.15.0-alpha.16-reF1nd.1 -Repo reF1nd/sing-box -SkipHap
```

产物：`harmony/Demo/entry/build/default/outputs/default/entry-default-{signed|unsigned}.hap`
（hvigor 可能返回非 0 退出码，**看有没有打印 `BUILD SUCCESSFUL`**）。

## 签名（装不上的唯一原因）

- 未签名 → 不能安装；
- DevEco 自动签名 → 需要华为账号 + 手机 + UDID；
- 自动签名配置在 `.sign/sign-config.json5`，**hvigor 命令行只认 `build-profile.json5`**，要手动合并，否则一直产出 unsigned；
- 发布证书签的包 `hdc install` 会报 `9568322`，只能走 AppGallery。

```powershell
& $hdc install -r .\entry-default-signed.hap
& $hdc shell aa start -a EntryAbility -b com.singuedene.singbox
```

## 工具

| 脚本 | 用途 |
| --- | --- |
| `tools/update-core.ps1` | 下载 sing-box 源码 → 打鸿蒙补丁 → 编 `libsbbridge.a`（`-Version/-Repo/-SkipHap`） |
| `tools/switch-variant.ps1` | 切内核/包名，用于两个版本并存（`-Variant official|ref1nd -Bundle ... -ClearSigning`） |
| `tools/verify-release.ps1` | 发布前自检：结构 / 内核版本 / 配置净化 / 敏感串 / 签名，FAIL 时退出码 1 |

发版前必须跑：

```powershell
powershell -File tools/verify-release.ps1 -Hap .\*.hap -ExpectKernel auto
```

## 硬性约束

1. 不提交密钥：`*.p12` `*.p7b` `*.cer` `.sign/` `build-profile.signed.bak.json5`；
2. 示例配置只能占位：`node*.example.com` + 全零 UUID，禁止真实机场节点（IP/UUID/域名/token）；
3. 不改 `bundleName` 去凑别人的 profile；
4. 不伪造证书（自签链零售机不认）；
5. 不擅自 `git push --force`；
6. 装完让用户自己点「允许使用 VPN」，不要代替用户同意系统授权。

## 自检

- `sing-box.exe check -c config.json` 等价校验通过；
- HAP 里 `resources/rawfile/config.json` 无真实 IP/UUID/域名；
- 启动服务后仪表页协程应为两位数（异常自环会到几万）。

## 排错

见 [docs/BUILD.md#常见错误](docs/BUILD.md#8-常见错误)。高频三条：

| 现象 | 处理 |
| --- | --- |
| `00401019` API 不匹配 | `compatibleSdkVersion` 改 `"26.0.0"` |
| `9568320 no signature file` | 合并 `.sign/sign-config.json5` 到 `build-profile.json5` |
| 开服务后没网 / 协程暴涨 | VPN 配置要 `auto_detect_interface: true`，且订阅走 local provider |
