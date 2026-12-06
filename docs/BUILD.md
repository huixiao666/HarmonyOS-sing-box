# 构建与安装

这份文档按「一条命令就能跑」的标准写，人和 AI agent 都能照着做。

## 0. 先选路线

| 你想做的事 | 走哪条 | 需要什么 |
| --- | --- | --- |
| 只想装到手机上用 | [路线 A](#3-路线-a直接用-release-的-hap) | DevEco（签名用）+ 手机 |
| 想改界面 / 改功能，内核不动 | [路线 B](#4-路线-b用预编译内核构建-hap) | DevEco + Release 里的 `.a` |
| 想改内核（换 sing-box 版本、改补丁） | [路线 C](#5-路线-c从源码编译内核) | DevEco + Go 1.26 + OpenHarmony NDK |

三条路线最终都要过[签名](#6-签名)这一步，否则装不上。

## 1. 环境

| 依赖 | 版本 | 说明 |
| --- | --- | --- |
| DevEco Studio | 6.0 及以上 | 自带 hvigor / node / ohpm / jdk / SDK |
| HarmonyOS SDK | API 26（HarmonyOS 7.0） | `compatibleSdkVersion: "26.0.0"` |
| 手机 | API 26 真机 | 模拟器没有 VpnExtensionAbility |
| Go | 1.26.x | 仅路线 C 需要 |
| OpenHarmony NDK | 随 SDK 附带 | 仅路线 C 需要（`clang` + sysroot） |

`harmony/Demo/build.ps1` 会自动在这些位置找 DevEco：

```
E:\Program Files\Huawei\DevEco Studio
C:\Program Files\Huawei\DevEco Studio
D:\Program Files\Huawei\DevEco Studio
```

找不到就显式传：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File harmony/Demo/build.ps1 -DevEco "D:\DevEco Studio"
```

`hdc` 在 `<DevEco>\sdk\default\openharmony\toolchains\hdc.exe`。

## 2. 目录

```
harmony/Demo/            HarmonyOS 工程（ArkTS + NAPI）
  entry/libs/arm64-v8a/libsbbridge.a     内核静态库（不入库，来自 Release 或路线 C）
  entry/src/main/ets/                   界面与逻辑
  entry/src/main/cpp/napi_init.cpp       NAPI 桥 + 物理网卡绑定
  entry/src/main/resources/rawfile/      默认配置模板（示例节点，占位）
tools/ohosbridge/        Go 侧 C 接口（SBStart/SBStop/SBStats/SBVersion…）
tools/update-core.ps1    下载 sing-box 源码 → 打补丁 → 编 libsbbridge.a
docs/                    构建 / 签名 / 内核说明
```

## 3. 路线 A：直接用 Release 的 HAP

从 [Releases](../../releases) 下载：

| 文件 | 内核 | 订阅 |
| --- | --- | --- |
| `HarmonyOS-sing-box-1.15.0-alpha.16-ref1nd-unsigned.hap` | reF1nd `1.15.0-alpha.16-reF1nd.1` | 支持 |
| `HarmonyOS-sing-box-1.15.0-alpha.16-official-unsigned.hap` | 官方 `1.15.0-alpha.16` | 不支持 |

两个都是**未签名**的，必须自己签（[第 6 节](#6-签名)）。

> 一个 HAP 只能带一套内核：Go 内核用 `-buildmode=c-archive` 静态链进 `libentry.so`，两套内核符号会冲突，所以分成两个包。

## 4. 路线 B：用预编译内核构建 HAP

1. 从 Releases 下载内核库：

   | 文件 | 内核 |
   | --- | --- |
   | `libsbbridge-alpha16.a` | 官方 `1.15.0-alpha.16` |
   | `libsbbridge-alpha16-ref1nd.a` | reF1nd `1.15.0-alpha.16-reF1nd.1` |

2. 覆盖到工程里（文件名必须是 `libsbbridge.a`）：

   ```powershell
   Copy-Item .\libsbbridge-alpha16.a harmony\Demo\entry\libs\arm64-v8a\libsbbridge.a -Force
   ```

3. 构建：

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File harmony/Demo/build.ps1
   ```

4. 产物在 `harmony/Demo/entry/build/default/outputs/default/`：

   - 配了签名 → `entry-default-signed.hap`
   - 没配签名 → `entry-default-unsigned.hap`（只用于再签名）

> `build.ps1` 里 `hvigor` 即使成功也可能返回非 0 退出码，**以是否打印 `BUILD SUCCESSFUL` 为准**。

## 5. 路线 C：从源码编译内核

前提：本机有 Go 1.26（如 `tools/go/go/bin/go.exe`）、OpenHarmony NDK（如 `ndk/llvm/bin/clang.exe` + `ndk/sysroot`）、以及提供 `ar.exe` 的目录（如 `tools/shim`）。脚本里这三个路径是 `$go` / `$ndk` / `$shim`，按需修改或用 `-Root` 指向包含它们的仓库根。

```powershell
# 官方内核
powershell -NoProfile -ExecutionPolicy Bypass -File tools/update-core.ps1 -Version 1.15.0-alpha.16 -SkipHap

# reF1nd 内核（自动追加 ref1nd 构建标签）
powershell -NoProfile -ExecutionPolicy Bypass -File tools/update-core.ps1 `
  -Version 1.15.0-alpha.16-reF1nd.1 -Repo reF1nd/sing-box -SkipHap
```

脚本做的事：

1. `codeload.github.com/<Repo>/zip/refs/tags/v<Version>` 下载源码到 `src/sing-box-<Version>`；
2. 复制 `tools/ohosbridge`（导出 `SBStart/SBStop/SBStats/SBVersion/SBCaptureDefaultNet` 等）；
3. 打三个鸿蒙补丁：`option/tun.go` + `protocol/tun/inbound.go`（tun fd 透传）、`route/network.go`（禁用 netlink 监视器）、gVisor `IsSocketFD`（VPN fd 不能 fstat）；
4. `GOOS=linux GOARCH=arm64 CGO_ENABLED=1` + NDK clang/sysroot 编译：

   ```
   go build -buildmode=c-archive -tags "with_gvisor,with_quic,with_utls,with_clash_api,with_wireguard,with_dhcp,with_acme[,ref1nd]" \
     -ldflags "-X 'github.com/sagernet/sing-box/constant.Version=<Version>' -checklinkname=0" \
     -o dist/libsbbridge.a ./ohosbridge
   ```

5. 把产物拷贝到 `harmony/Demo/entry/libs/arm64-v8a/libsbbridge.a`。

构建标签说明：

| 标签 | 作用 |
| --- | --- |
| `with_gvisor` | tun 用户态协议栈，**必须有** |
| `with_quic` | hysteria2 / tuic / HTTP3 |
| `with_utls` | TLS 指纹伪装 |
| `with_clash_api` | 界面的 API 依赖它 |
| `with_wireguard` / `with_dhcp` / `with_acme` | 按需 |
| `ref1nd` | 切 `PlatformInterface` 的签名差异（reF1nd 分支专用） |

编完再执行路线 B 的第 3 步构建 HAP。

## 6. 签名

HarmonyOS 安装时会验签，**没有「无签名直接装」这条路**。

### 6.1 方案一：DevEco 自动签名（推荐，需要华为账号 + 手机）

1. DevEco 打开 `harmony/Demo`；
2. 登录华为开发者账号；
3. 手机开开发者模式 + USB 调试，连接电脑，`hdc list targets` 能看到设备；
4. `File → Project Structure → Signing Configs`，勾选 `Automatically generate signature`；
5. 重新构建。

**已知坑**：DevEco 的自动签名不会写进 `build-profile.json5`，而是写到 `.sign/sign-config.json5`。hvigor 命令行构建只认 `build-profile.json5` 里的 `app.signingConfigs`，所以：

- 命令行构建仍然产出 `entry-default-unsigned.hap`；
- IDE 部署可能报 `code: 9568320 error: no signature file`。

处理：把 `.sign/sign-config.json5` 里的 `signingConfigs` 合并进 `build-profile.json5`，并在 product 上加 `signingConfig: "default"`。密码是 DevEco 的密文串（`0000001A…`），hvigor 能解，原样粘贴即可。

```json5
{
  app: {
    signingConfigs: [ /* 从 .sign/sign-config.json5 原样复制 */ ],
    products: [
      { name: "default", signingConfig: "default", /* ... */ }
    ]
  }
}
```

> 这类配置含密钥路径和密文，**不要提交到 Git**（`.gitignore` 已忽略 `.sign/`；`build-profile.json5` 入库版本应保持 `signingConfigs: []`）。

### 6.2 方案二：AGC 证书 + hap-sign-tool（无 GUI / CI）

需要 AGC 上的证书 `.cer`、profile `.p7b`、keystore `.p12` 及其密码。

```powershell
java -jar hap-sign-tool.jar sign-app -mode localSign `
  -keyAlias <alias> -keyPwd <pwd> `
  -appCertFile <cert.cer> -profileFile <profile.p7b> -profileSigned 1 `
  -inFile entry-default-unsigned.hap -signAlg SHA256withECDSA `
  -keystoreFile <store.p12> -keystorePwd <pwd> `
  -outFile entry-default-signed.hap -compatibleVersion 26
```

关键约束：

- **调试 profile** 必须包含目标手机的 UDID，否则装不上：

  ```powershell
  hdc shell bm get --udid
  ```

- **发布证书签的包不能 `hdc install`**，会报
  `9568322 signature verification failed due to not trusted app source`。发布包只能走 AppGallery 内测/上架。
- 自签证书链（自己当 CA）零售机不认，`verify-app` 能过也没用。

详见 [SIGNING.md](SIGNING.md)。

## 7. 安装与首次启动

```powershell
$hdc = "<DevEco>\sdk\default\openharmony\toolchains\hdc.exe"
& $hdc install -r .\entry-default-signed.hap
& $hdc shell aa start -a EntryAbility -b com.singuedene.singbox
```

首次启动会弹「是否允许使用 VPN？」，**必须点允许**，否则只能跑本机代理模式。

验证是否真的在工作：

1. 仪表页点右下角 ▶，状态变「已启动」，状态栏出现 VPN 钥匙图标；
2. 「配置」里选中订阅配置 → 节点页点「测速」，应出现延迟数字；
3. 工具 → 内存详情：协程应稳定在两位数（异常自环会涨到几万）。

## 8. 常见错误

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| `00401019 应用的 compatibleSdkVersion 与设备 apiVersion 不匹配` | `compatibleSdkVersion` 写成 `26.0.1` | 改成 `"26.0.0"` |
| `9568320 no signature file` | 签名配置只在 `.sign/` 里 | 按 [6.1](#61-方案一deveco-自动签名推荐需要华为账号--手机) 合并进 `build-profile.json5` |
| `9568322 not trusted app source` | 用了发布证书 | 换调试签名，或走 AGC 分发 |
| `hvigor` 报 `error: no signature file` 但仍生成 unsigned | 同上 | 同上 |
| `undefined symbol: Cronet_Buffer_*` | 构建标签带了 `with_naive_outbound` | 去掉该标签（脚本默认已去掉） |
| `proxy.golang.org` 超时 | 国内网络 | 脚本已设 `GOPROXY=https://goproxy.cn,...` |
| `start provider ... context deadline exceeded` | VPN 起来后系统 DNS 指向 VPN，内核却还没起 tun | 本项目已改为 App 下载订阅 + local provider；自编译时勿改回 remote |
| `start provider ... 403` | 机场限流 | 稍后重试 |
| 开启服务后整机断网 | 未清理的 TUN / 全流量走代理 | 停止服务；PC 上参考 `config.safe.json`（`final: DIRECT`） |
| 协程数暴涨、`too many open files` | 出站 socket 未绑定物理网卡导致自环 | 确认 VPN 配置里 `auto_detect_interface: true` |

## 9. 给 AI agent 的约束

如果把本仓库交给 agent 构建/签名，请让它遵守：

1. **不要提交任何密钥材料**：`*.p12` / `*.p7b` / `*.cer` / `*.csr` / `.sign/` / `build-profile.signed.bak.json5`；
2. **示例配置必须是占位值**：`rawfile/config.json` 与 `vpn-config.json` 里的节点只能是 `node*.example.com`、UUID 全零，禁止写真实机场信息；
3. **不要为了装上去改 `bundleName`** 去凑别人的 profile —— 正确做法是让 DevEco 重新生成签名配置；
4. **不要伪造证书**：自签 CA 链零售机不认；
5. **不要 `git push --force`**，除非明确要求；历史里曾有真实节点，重写前先确认；
6. 构建完自检：`sing-box.exe check -c config.json`（或仓库里的等价校验）、确认 HAP 里的 `rawfile/config.json` 没有真实 IP/UUID/域名；
7. 装完让用户自己点「允许使用 VPN」，agent 不要代替用户同意系统授权。
## 10. 两个版本并存（同一台手机）

官方内核和 reF1nd 内核是**两个包**（一个 HAP 只能带一套内核）。默认两个包用同一个 `bundleName`，装上就是覆盖，不能并存。

想同时装两个：

1. 用脚本把一个版本换成**不同包名**：

   ```powershell
   powershell -File tools/switch-variant.ps1 -Variant official `
       -Bundle com.singuedene.singbox.official -LibPath .\libsbbridge-alpha16.a -ClearSigning
   ```

2. DevEco 打开 `harmony/Demo` → 登录华为账号 + 连手机 → 勾「自动生成签名」→ 构建；
3. `hdc install -r entry-default-signed.hap`。

> **为什么必须走 DevEco**：签名 profile 里写死了 `bundle-name`。用旧 profile 签新包名，hvigor 直接报
> `00303074 The bundleName in app.json5 does not match the bundleName in the generated SigningConfigs`。
> 新包名必须有新 profile，而生成 profile 需要华为账号（AGC 调试证书/自动签名）。

两个包的包名不同 → 应用数据（配置、订阅、缓存）互相独立，互不影响。

## 11. 发布前自检

发 Release 之前跑一遍，任何 FAIL 都会以退出码 1 结束：

```powershell
powershell -File tools/verify-release.ps1 -Hap .\HarmonyOS-sing-box-*.hap `
    -ExpectKernel auto -ExtraSecrets myairport.example
```

检查内容：

| 检查项 | 说明 |
| --- | --- |
| HAP 结构 | 是否合法 zip、是否含 `module.json` / `ets/modules.abc` / `libs/arm64-v8a/libentry.so` |
| 内核 | 从 `libentry.so` 里的字符串判断 official / reF1nd，并核对版本号；可用 `-ExpectKernel` 强制要求 |
| 配置净化 | `rawfile/config.json`、`vpn-config.json` 里的节点必须是 `node*.example.com`、UUID 全零、SNI/Host 为 `example.com` |
| 敏感串 | 全包二进制扫描（默认含示例机场域名/UUID/设备号，可用 `-ExtraSecrets` 追加） |
| 签名 | 用 `hap-sign-tool verify-app` 判断；未装 java 时标 WARN |

示例输出：

```
=== HarmonyOS-sing-box-1.15.0-alpha.16-ref1nd-unsigned.hap ===
  53.7 MB  SHA256 423DEE55...
  [OK]   必需条目齐全（module.json / modules.abc / libentry.so / config.json）
  [OK]   内核: ref1nd (1.15.0-alpha.16-reF1nd.1), libentry.so 50.3 MB
  [OK]   config.json 已净化（节点为占位域名 / 全零 UUID）
  [OK]   vpn-config.json 已净化（节点为占位域名 / 全零 UUID）
  [OK]   未命中敏感串（4 个规则）
  [WARN] 未签名，需要使用者自己签（DevEco 自动签名 / AGC）
结果: PASS（1 项警告）
```

未签名是 Release 的常态（大家用各自的证书签），所以默认只 WARN；要强制签名就加 `-AllowUnsigned:$false` 之外别加该开关即可（FAIL 条件已在脚本内）。
