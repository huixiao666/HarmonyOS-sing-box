# 05 · 发布说明（HarmonyOS sing-box 1.1.8）

发布日期：2026-12-23
适用平台：HarmonyOS API 26（arm64-v8a，默认 + 平板），双内核：reF1nd `1.15.0-beta.2-reF1nd` / 官方 `1.15.0-beta.4`
版本：versionName `1.1.8` / versionCode `1000018`（bundleName `com.singuedene.singbox`）

本版本没有新增界面功能，集中修复第二十四轮深挖审计发现的「OpenVPN 转换结果被 sing-openvpn 拒绝 / JSON 订阅坏字段拖垮整份配置 / 异常输入触发启动异常或日志失效」问题（F24-1 ～ F24-9）。

## 下载说明

| 附件 | 说明 |
| --- | --- |
| `HarmonyOS-sing-box-1.1.8-unsigned.hap` | 未签名安装包（**152,373,649 字节**，release 构建，双内核）。真机安装前需用 DevEco Studio 自动签名或 AGC 证书重签；直接 `hdc install` 会被系统拒绝 |
| `HarmonyOS-sing-box-1.1.8-unsigned.hap.sha256` | 上面 HAP 的 SHA-256（`<大写HEX> *<文件名>`） |
| `HarmonyOS-sing-box-1.1.8-signed.hap`（仅本地归档，见 `E:\1\dist`） | 本机 DevEco 调试证书签名的 release 包（153,594,658 字节，仅对本机/已登记设备有效） |
| `HarmonyOS-sing-box-1.1.8-signed.hap.sha256` | 已签名包的 SHA-256 |

## 修复内容（F24-1 ～ F24-9）

### 一、OpenVPN 导入（F24-1 / F24-2 / F24-3 / F24-9）

- **`key-direction` 方向（F24-1，重要）**：VPN Gate 等标准 `.ovpn` 把静态密钥放在内嵌 `<tls-auth>…</tls-auth>`，并用独立的 `key-direction 1` 指定方向。旧版只识别 `tls-auth <文件> <方向>` 的行内写法，生成的配置缺少 `direction`，内核按双向密钥处理，与服务器单向密钥不一致 → **TLS-auth 握手失败**。现在 `key-direction 1` → `client`、`0` → `server`。
- **算法名规范（F24-2，重要）**：内核依赖 `sing-openvpn` 严格要求 `auth` 是规范大写摘要名（`SHA256`、`SHA1`、`RIPEMD160` 等）、`cipher`/`data-ciphers`/`data-ciphers-fallback` 是规范大写算法名（`AES-256-GCM`、`CHACHA20-POLY1305`、`BF-CFB` 等）。旧版原样写入 `auth sha256`、小写 `cipher aes-256-gcm` 或拼错算法，导致 `NewClient` 报 `must use a canonical OpenVPN digest/cipher name`，**整条 OpenVPN 配置启动失败**。现在按白名单规整（`SHA-256` 等连字符别名自动兼容），不支持的算法忽略并告警，不再因单个算法名整份失败。
- **`verify-x509-name` 类型（F24-3）**：支持第二参数 `subject` / `name` / `name-prefix`（写入 `server_name_type`）；旧版忽略该参数，`verify-x509-name "xxx" subject` 会按默认 `name` 去匹配证书，必然失败。顺带修复带引号带空格名称被拆坏、`remote … udp # 注释` 的注释被当成协议名的问题。
- **导入告警可见（F24-9）**：转换时被忽略的指令/算法（如 `comp-lzo`、不支持的 `cipher`）现在会在「已导入」提示里显示前两条（「提示：…」），不再静默降级。

### 二、JSON 订阅节点（F24-4 / F24-5，重要）

- **Shadowsocks JSON 节点校验（F24-4）**：链接订阅的 ss 方法白名单/密码/2022-blake3 密钥校验现在也覆盖 JSON 订阅节点。`method:"rc4"`（内核 `unknown method`）、空密码（`missing password`）、坏 2022 PSK（`decode key`）节点会被跳过，不再让整份静态配置启动失败；大写方法名规整为小写。
- **字段类型纠偏（F24-5）**：实测内核会因以下字段类型直接拒绝整份配置：`tls.enabled:"true"`（字符串）、`transport.path:123`、`transport.headers:{"Host":123}` / 数组、`transport.host:123`、`tls.alpn:[123]`、`multiplex:"x"`。现在：
  - 布尔字段（`tls.enabled/insecure/disable_sni`、`utls.enabled`、`reality.enabled`、`multiplex.enabled`）容错转换 `"true"`/`"false"`/`1`/`0` 为真正布尔，非法值回落 `false`；`quic` 节点 + `tls.enabled:"true"` 不再被误丢；
  - `transport.path` 数字/布尔转字符串再清理；对象/数组无法安全修正时丢弃该节点；
  - `transport.headers` 只保留标量值并转字符串；非对象丢节点；
  - `transport.host` 数组过滤非字符串；`tls.alpn` 数组过滤非字符串/空串；`server_name`/`service_name` 非字符串时按情况丢弃或转字符串；
  - `multiplex` 非对象（字符串/数字/数组）丢节点，`null` 仍兼容；
  - `tls.server_name` 为数字等非字符串时丢弃节点；`reality.enabled:"true"` 可正常启用（公钥非法仍安全降级为关闭 reality）。
  - 缺失 `server`/`server_port` 的 JSON 节点仍按旧兼容行为保留；正常值原样不动。

### 三、自动补下载 provider 校验（F24-6）

- **问题**：订阅账本存在但 provider 原文缺失时，应用会自动重新下载补回。下载函数只拦 HTML（`<` 开头），HTTP 200 的纯文本错误页（`error: invalid token`、`rate limit exceeded` 等）会通过并被写成 provider 文件 → reF1nd 内核 provider 解析失败，配置启动/重载失败。
- **修复**：补下载后、写盘前按订阅模式校验内容（完整配置必须是含端点/出站的 sing-box JSON；官方节点模式必须能解析出节点；reF1nd 节点模式必须是内核可识别的订阅格式）。不通过只提示下载失败并写 `sub-error.log`，不写坏文件、不更新账本时间。

### 四、配置校验与本机代理健壮性（F24-7 / F24-8）

- **配置结构校验（F24-7）**：`validateKernelConfig` 现在会拒绝顶层为数字/字符串/布尔的配置、`inbounds`/`outbounds` 中的原始值元素（如 `[1]`）、`inbounds[].type` 非字符串或为空、`experimental` 非对象；此前这些能通过保存校验，到了启动/本机代理时才抛 `TypeError` 或让内核 decode 失败。本机代理配置过滤也会跳过原始值入站，`experimental`/`clash_api` 为异常类型时不再抛异常。
- **内核日志注入容错（F24-8）**：配置里 `"log":"warn"` / 数字 / 数组（非法类型）时，旧版写入日志配置抛异常被吞掉，导致 `kernel.log` 输出与级别设置全部失效，且非法 `log` 留给内核会 decode 失败。现在只有真正的 JSON 对象才保留其 `timestamp` 等字段，其余形态替换为对象并正常写入 `level`/`output`/`disabled=false`。

## 校验（1.1.8）

```text
HAP     HarmonyOS-sing-box-1.1.8-unsigned.hap    152,373,649 字节
SHA-256 63892714059A31024CE1B09B1BE82253D0B0ACBF8BE0C346B0012CE29DDD27A7

HAP     HarmonyOS-sing-box-1.1.8-signed.hap      153,594,658 字节
SHA-256 284A94B9AB0552C671D28E5AFAE92D2CC59CCF30309777A3B78FE27B8FB5A452
```

- `module.json`：`bundleName=com.singuedene.singbox` / `versionName=1.1.8` / `versionCode=1000018` / `debug=false` / `buildMode=release` / `minAPIVersion=targetAPIVersion=260000026`
- `verify-release.ps1 -ExpectKernel dual`：未签名包（`-AllowUnsigned`）与已签名包均 **PASS（0 项警告）**；`hap-sign-tool verify-app`：`verify-app success`
- `ets/modules.abc` SHA-256 `D82F3E4AA7A30A8EA1BB205CA2BC6C563B2910178C58B26BAFE8963FE4B2C442`，与本地编译产物及两个 HAP 三处一致
- 内核不变：reF1nd `1.15.0-beta.2-reF1nd` + 官方 `1.15.0-beta.4`（两个 `.so` 共 137.3 MB）
- ArkTS 检查器：`OvpnImport.ets` / `Subscriptions.ets` / `KernelConfig.ets` / `Index.ets` 均 `Lint Check: OK`
- Node 离线回归：**31 套全部通过**（新增 `audit-round24.cjs` 53 条断言）
- 本地 `sing-box check`：合成 `.ovpn` 转换结果 exit=0；17 个坏 JSON 样本反向确认旧行为 FATAL

## 验证范围说明

- 本轮**没有连接真机**（`hdc list targets` 为空）：1.1.8 仅完成 release 构建、`verify-release.ps1` 严格自检、`verify-app` 验签、ArkTS 检查器、31 套离线回归与本地 `sing-box check` 探针，**未在真机安装运行**。
- 建议真机优先验证：
  1. VPN Gate 标准 `.ovpn`（`<tls-auth>` + `key-direction 1`、`auth sha256`、`cipher aes-256-gcm`、`verify-x509-name "…" subject`）导入后配置 `control_wrap.direction=client`、算法名为大写规范名，启动后能完成 TLS-auth 握手；成功提示出现「提示：…」告警；
  2. 含 `rc4` 方法/空密码/坏 2022 PSK 的 JSON shadowsocks 节点只丢坏节点，整份配置能启动；
  3. 含 `tls.enabled:"true"`、`headers:{"Host":123}`、`alpn:[123,"h2"]`、`multiplex:"x"` 的 JSON 订阅能正常启动（`multiplex:"x"` 节点被丢弃，其余规整）；
  4. 删 provider 文件后下载到纯文本错误页时只提示失败并记 `sub-error.log`，不写坏文件；
  5. 配置编辑器保存 `123` / `{"inbounds":[1]}` 等被明确拒绝；`"log":"warn"` 配置仍能生成 `kernel.log`；
  6. 其余既有真机项同 1.1.7（详见《04》第 4 节）。