# 05 · 发布说明（HarmonyOS sing-box 1.1.6）

发布日期：2026-12-23
适用平台：HarmonyOS API 26（arm64-v8a，默认 + 平板），双内核：reF1nd `1.15.0-beta.2-reF1nd` / 官方 `1.15.0-beta.4`
版本：versionName `1.1.6` / versionCode `1000016`（bundleName `com.singuedene.singbox`）

本版本没有新增界面功能，集中修复第二十二轮深挖审计发现的 VLESS reality / uTLS 字段校验缺陷（F22-1 ～ F22-4）。

## 下载说明

| 附件 | 说明 |
| --- | --- |
| `HarmonyOS-sing-box-1.1.6-unsigned.hap` | 未签名安装包（**152,359,021 字节**，release 构建，双内核）。真机安装前需用 DevEco Studio 自动签名或 AGC 证书重签；直接 `hdc install` 会被系统拒绝 |
| `HarmonyOS-sing-box-1.1.6-unsigned.hap.sha256` | 上面 HAP 的 SHA-256（`<大写HEX> *<文件名>`） |
| `HarmonyOS-sing-box-1.1.6-signed.hap`（仅本地归档，见 `E:\1\dist`） | 本机 DevEco 调试证书签名的 release 包（153,584,717 字节，仅对本机/已登记设备有效） |
| `HarmonyOS-sing-box-1.1.6-signed.hap.sha256` | 已签名包的 SHA-256 |

## 修复内容（F22-1 ～ F22-4）

内核（sing-box）在启动出站时会严格校验 TLS 字段，**任一字段不合法就拒绝整份配置**（不是只坏一个节点）。旧版 `parseVlessLink` 把链接里的 `fp` / `pbk` / `sid` 原样写进配置，链接写错一个字，同一订阅里其它正常节点一起失效。

### 一、reality 节点缺 `fp` / `fp` 不合法 → 自动补 `chrome`（F22-1，重要）

- **问题**：reality 强制要求 uTLS。链接不带 `fp`（很多面板导出的 reality 链接如此）时旧版不写 `utls` → 内核报 `uTLS is required by reality client`；`fp` 写了内核不认识的值（如 `hello`、`Chrome`）→ 内核报 `unknown uTLS fingerprint: xxx`。两种情况都导致**整份配置启动失败**。
- **修复**：建立与内核一致的指纹白名单（`chrome/firefox/edge/safari/360/qq/ios/android/random/randomized`）并统一小写；reality 节点缺 `fp` 或 `fp` 不在白名单时回退 `chrome`。

### 二、普通 TLS 节点的未知 `fp` 不再写入配置（F22-1）

- 非 reality 的 vless 节点 `fp` 不在白名单时，不再写 `utls`（退回系统默认 TLS 指纹，仍可正常建连），同样避免毒配置；白名单内的值照旧保留。

### 三、reality 公钥 `pbk` 规整为 32 字节 base64url（F22-2）

- 内核按 `base64.RawURLEncoding` 解码公钥：链接里带 `+`、`/` 或 `=` 填充（标准 base64 编码后再进链接）会报 `decode public_key` → 整份配置被拒。现在统一换成 URL 安全字母表并去掉填充，校验 43 位长度；不合法则**不写 `reality`**（节点降级为普通 TLS，连不通但不会拖垮配置）。

### 四、reality `short_id` 校验（F22-3 / F22-4）

- `sid` 非十六进制、奇数长度或超过 16 字符时内核报 `decode short_id` / `invalid short_id` → 整份配置被拒。现在要求偶数长度 ≤16 的纯十六进制并小写化；不合法则省略该字段。`pbk` 非法时不再顺手写出没有 `reality` 的空壳 `utls`。

## 校验（1.1.6）

```text
HAP     HarmonyOS-sing-box-1.1.6-unsigned.hap    152,359,021 字节
SHA-256 637F1BBE6D4834C6C6EE38A64B2F766F58CCD7558D3CBC9CFA2485201FDD38CD

HAP     HarmonyOS-sing-box-1.1.6-signed.hap      153,584,717 字节
SHA-256 AB12B3CF92DCA888B685C4ED0AF427FB126EF8C10E3B751E0DFDCB9E18406BF2
```

- `module.json`：`bundleName=com.singuedene.singbox` / `versionName=1.1.6` / `versionCode=1000016` / `debug=false` / `buildMode=release` / `minAPIVersion=targetAPIVersion=260000026`
- `verify-release.ps1 -ExpectKernel dual`：两包 **PASS（0 项警告）**；`hap-sign-tool verify-app`：`verify-app success`
- `ets/modules.abc` SHA-256 `AD71E461D36045910CD3DC058D95026A498CA71B875AE810CE63A9D75CB861D4`，与本地编译产物一致
- 内核不变：reF1nd `1.15.0-beta.2-reF1nd` + 官方 `1.15.0-beta.4`（两个 `.so` 共 137.3 MB）
- Node 离线回归：**29 套全部通过**（新增 `audit-round22.cjs` 29 条断言）

## 验证范围说明

- 本轮**没有连接真机**（`hdc list targets` 为空）：1.1.6 仅完成 release 构建、`verify-release.ps1` 严格自检、`verify-app` 验签、ArkTS 检查器与 29 套离线回归，**未在真机安装运行**。
- 建议真机优先验证：导入含「不带 `fp` 的 reality 节点」的订阅后服务能正常启动；混有 `fp=hello` / `sid=zzzz` 坏节点的订阅里其它节点仍可用；`pbk` 为标准 base64（含 `+ / =`）的 reality 节点仍可用；其余既有真机项同 1.1.5。