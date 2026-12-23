# 05 · 发布说明（HarmonyOS sing-box 1.1.5）

发布日期：2026-12-23
适用平台：HarmonyOS API 26（arm64-v8a，默认 + 平板），双内核：reF1nd `1.15.0-beta.2-reF1nd` / 官方 `1.15.0-beta.4`
版本：versionName `1.1.5` / versionCode `1000015`（bundleName `com.singuedene.singbox`）

本版本没有新增界面功能，集中修复第二十一轮深挖审计发现的节点解析缺陷（F21-1 ～ F21-3），并清理 1.1.4 的 1 份文档残留。

## 下载说明

| 附件 | 说明 |
| --- | --- |
| `HarmonyOS-sing-box-1.1.5-unsigned.hap` | 未签名安装包（**152,357,809 字节**，release 构建，双内核）。真机安装前需用 DevEco Studio 自动签名或 AGC 证书重签；直接 `hdc install` 会被系统拒绝 |
| `HarmonyOS-sing-box-1.1.5-unsigned.hap.sha256` | 上面 HAP 的 SHA-256（`<大写HEX> *<文件名>`） |
| `HarmonyOS-sing-box-1.1.5-signed.hap`（仅本地归档，见 `E:\1\dist`） | 本机 DevEco 调试证书签名的 release 包（153,585,929 字节，仅对本机/已登记设备有效） |
| `HarmonyOS-sing-box-1.1.5-signed.hap.sha256` | 已签名包的 SHA-256 |

## 修复内容（F21-1 ～ F21-3）

### 一、明文 `ss://method:password@host:port` 链接不再被误解成乱码节点（F21-1，重要）

- **问题**：订阅里「明文形态」的 shadowsocks 链接（`ss://aes-256-gcm:密码@host:8388#名`，不带 base64）被先拿去做了一次 base64 解码。约 2%～4% 的密码会让解码出的乱码里恰好出现冒号 `:`，于是 `method` 和 `password` 被解成乱码——写进配置后 sing-box 以「未知 method」拒绝**整份**配置，同一订阅里其它正常节点一起失效。
- **同类问题**：SIP002 的 base64 userinfo 若被百分号转义成 `…%3D`，旧解码会跳过 `%` 多吞后面的字符，密码尾部多出一个字节（`abc?>>` → `abc?>>7`）。
- **修复**：
  - 含 `:` 的 userinfo 一律按明文解析，不再做 base64 试探（base64 字母表本身没有冒号，判定无歧义）。
  - base64 形态先还原百分号编码再解码；解码结果必须是 `方法名:密码` 且方法名为合法 ASCII（字母/数字/`-`/`_`），否则按明文处理。
  - 旧版 `ss://base64(method:password@host:port)` 与纯垃圾链接都加了同样的方法名白名单，乱码链接直接丢弃，不再产出会拖垮配置的「毒节点」。

### 二、base64url 编码的订阅列表可以解析（F21-2）

- 部分面板把节点列表编成 base64url（`+`→`-`、`/`→`_`、去掉 `=` 填充）。此前解码器把 `-` `_` 当非法字符丢弃，整条订阅被判定为「没有节点」；现在解码前先规整回标准 base64 字母表（标准 base64 不含这两个字符，旧订阅零影响）。

### 三、只用 CR 分行的订阅列表不再只解析第一条（F21-3）

- 仅以 `\r`（旧式换行）分隔的节点列表此前会被当成一整行：第一条之后的链接粘在首行尾部被丢弃；现在按 `\r` 与 `\n` 统一切行（`\r\n` 照常兼容）。

### 四、文档清理（F21-4）

- 1.1.4 的《04-回归测试与功能验收清单》末尾混入了一段无关残留文本，已在 1.1.5 文档重写时清除。

## 校验（1.1.5）

```text
HAP     HarmonyOS-sing-box-1.1.5-unsigned.hap    152,357,809 字节
SHA-256 6D779939EDD4BBF358E81E1E25FEE8730165D8EBF55FAD757B2AF18A5CABBD48

HAP     HarmonyOS-sing-box-1.1.5-signed.hap      153,585,929 字节
SHA-256 C96DE20C7CFC253CF7774AFE5F3A8E09E52456AB9DEB81218F54B62946410A6A
```

- `module.json`：`bundleName=com.singuedene.singbox` / `versionName=1.1.5` / `versionCode=1000015` / `debug=false` / `buildMode=release` / `minAPIVersion=targetAPIVersion=260000026`
- `verify-release.ps1 -ExpectKernel dual`：两包 **PASS（0 项警告）**；`hap-sign-tool verify-app`：`verify-app success`
- `ets/modules.abc` SHA-256 `2C1DAE51753129924AFA2800BBBF977059499C7F55D8C6810E3C1B4AA2AA83E5`，与本地编译产物一致
- 内核不变：reF1nd `1.15.0-beta.2-reF1nd` + 官方 `1.15.0-beta.4`（两个 `.so` 共 137.3 MB）
- Node 离线回归：**28 套全部通过**（新增 `audit-round21.cjs` 23 条断言）

## 验证范围说明

- 本轮**没有连接真机**（`hdc list targets` 为空）：1.1.5 仅完成 release 构建、`verify-release.ps1` 严格自检、`verify-app` 验签、ArkTS 检查器与 28 套离线回归，**未在真机安装运行**。
- 建议真机优先验证：导入含明文 `ss://` 节点的订阅后服务能正常启动且节点可达；base64url 编码的订阅列表能解析出节点；其余既有真机项同 1.1.4。