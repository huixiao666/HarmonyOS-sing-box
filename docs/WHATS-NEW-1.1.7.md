# 05 · 发布说明（HarmonyOS sing-box 1.1.7）

发布日期：2026-12-23
适用平台：HarmonyOS API 26（arm64-v8a，默认 + 平板），双内核：reF1nd `1.15.0-beta.2-reF1nd` / 官方 `1.15.0-beta.4`
版本：versionName `1.1.7` / versionCode `1000017`（bundleName `com.singuedene.singbox`）

本版本没有新增界面功能，集中修复第二十三轮深挖审计发现的「坏节点拖垮整份配置 / 合法订阅被误拒」问题（F23-1 ～ F23-8）。本轮首次对照内核真实源码（官方 `1.15.0-beta.4`、reF1nd `1.15.0-beta.2-reF1nd` 与 `sing-shadowsocks2 v0.2.2`）逐项核对字段。

## 下载说明

| 附件 | 说明 |
| --- | --- |
| `HarmonyOS-sing-box-1.1.7-unsigned.hap` | 未签名安装包（**152,367,425 字节**，release 构建，双内核）。真机安装前需用 DevEco Studio 自动签名或 AGC 证书重签；直接 `hdc install` 会被系统拒绝 |
| `HarmonyOS-sing-box-1.1.7-unsigned.hap.sha256` | 上面 HAP 的 SHA-256（`<大写HEX> *<文件名>`） |
| `HarmonyOS-sing-box-1.1.7-signed.hap`（仅本地归档，见 `E:\1\dist`） | 本机 DevEco 调试证书签名的 release 包（153,592,698 字节，仅对本机/已登记设备有效） |
| `HarmonyOS-sing-box-1.1.7-signed.hap.sha256` | 已签名包的 SHA-256 |

## 修复内容（F23-1 ～ F23-8）

sing-box 在启动创建出站时，**任一节点字段非法都会返回错误、拒绝整份配置**（不是只坏一个节点）。本轮把剩余能让内核拒绝整份配置的入口补齐，并修掉 reF1nd 模式误拒合法订阅的问题。

### 一、Shadowsocks：方法白名单 + 密码/2022-blake3 密钥校验（F23-1，重要）

- **问题**：旧解析只检查方法名「像 ASCII」。方法不在内核 18 种注册表（如 `rc4`、`aes-256-ccm`、拼错名、大写名）→ 内核 `unknown method`；非 `none` 空密码 → `missing password`；`2022-blake3-*` 密钥不是带填充的标准 base64 或解码长度不对（16/32 字节）→ `decode key` / `bad key length`；`2022-blake3-chacha20-poly1305` 用多把密钥 → `Shadowsocks 2022 EIH is not supported`。以上全部会导致**整份配置启动失败**。
- **修复**：内置 18 种 method 白名单并小写规整；非 `none` 必须非空密码；2022 系 PSK 校验 StdEncoding base64、盐长 16/32、chacha 禁止多密钥。不合规节点直接丢弃（只坏该节点）。

### 二、ws / http / httpupgrade 传输 path 畸形 `%` 自动转义（F23-2，重要）

- **问题**：内核建 ws/http/httpupgrade 出站时调用 `badhttp.URLSetPath`（等价 Go `url.setPath`）；path 里只要有不成对的 `%`（`/%zz`、`/ws%`、`/ws%2`）就报 `parse path` → 整份配置被拒。
- **修复**：新增 `sanitizeTransportPath()`：畸形 `%` 转义成 `%25`，合法 `%XX` 原样保留；vless/trojan 链接与 JSON 节点共用。

### 三、JSON 订阅节点白名单 + 字段清理 + SIP008（F23-3，重要）

- **问题**：机场返回的 sing-box JSON 里混入 `shadowsocksr` / `wireguard` 旧 outbound（内核只剩启动即报错的桩）、`naive`（未编入）、`dns`（1.13 起 JSON 直接拒绝）、reF1nd 组 `pass`/`loadbalance` 或未知类型；或带非法 `transport.type` / `quic` 未开 TLS / 非法 `utls.fingerprint` / 坏 `reality.public_key`·`short_id` / 非法 `flow` / 越界 `server_port` / 非对象 `tls` —— 都会让整份静态配置启动失败。SIP008 订阅则完全解析不出节点。
- **修复**：出站类型改 13 项白名单；新增 `sanitizeJsonNode()` 逐字段规整或丢弃坏节点（reality 坏公钥→关闭 reality 降级普通 TLS，坏 `short_id`→空串，reality 强制启用 uTLS + chrome，非法指纹→chrome，vless flow 规整，transport type 白名单且 quic 必须启用 TLS，`server_port` 字符串数字转 number/越界丢弃）；新增 SIP008 `servers` → shadowsocks 节点转换。

### 四、reF1nd 节点模式不再误拒 Clash YAML / SIP008 / vmess 等订阅（F23-4，重要）

- **问题**：reF1nd 内核本地 provider 原生支持 Clash YAML、SIP008、`vmess://`/`hysteria2://`/`hy2://`/`tuic://`/`anytls://` 等链接（可 base64 包裹），但旧校验只看应用自己的 3 种解析格式（sing-box JSON / vless / trojan / ss），这类订阅被误判「没有可解析的节点」无法添加或更新；空内容反而会被写入。
- **修复**：新增 `looksLikeProviderNodes()` 按内核真实支持格式判断（Clash `proxies:` 段、SIP008 合法 server、链接 scheme 原文/base64、sing-box JSON 节点与端点出站）；`Index.ets` 新增订阅与更新订阅两条链路统一改为「`parseNodeLinks` 为空 **且** `looksLikeProviderNodes` 为假」才抛错；空内容现在被拒绝。

### 五、其他（F23-5 ～ F23-8）

- **VLESS flow（F23-5，P3）**：`flow=xtls-rprx-vision-udp443`（Xray 等价写法）规整为内核唯一接受的 `xtls-rprx-vision`，其它非法 flow 不写；`allowInsecure=%20true%20` 这类带空白值现在能识别。
- **静态配置节点 detour（F23-6，P3）**：JSON 节点自带 `detour` 指向被过滤/改名的 tag 会让内核报 `outbound detour not found` 拒绝整份配置。现在能映射到改名后的保留节点就改写，否则清空。
- **旧版 Chrome 指纹别名（F23-7，P4）**：内核仍接受的 5 个旧别名（`chrome_psk` / `chrome_psk_shuffle` / `chrome_padding_psk_shuffle` / `chrome_pq` / `chrome_pq_psk`）显式规整为 `chrome`。
- **`.ovpn` 导入（F23-8，P4）**：2 MB 上限由 UTF-16 `text.length` 改为 UTF-8 字节口径（与订阅下载一致）；删除死代码 `blockOf()`。

## 校验（1.1.7）

```text
HAP     HarmonyOS-sing-box-1.1.7-unsigned.hap    152,367,425 字节
SHA-256 6CCB5B69B8D61539DF621F87AEB09003253A6C69D19B5023D567149FE15BA00D

HAP     HarmonyOS-sing-box-1.1.7-signed.hap      153,592,698 字节
SHA-256 25B1D233CFD21A581F8DA7AE3866F0CFFC7FB70A22E678FC00ED0B83369B32FC
```

- `module.json`：`bundleName=com.singuedene.singbox` / `versionName=1.1.7` / `versionCode=1000017` / `debug=false` / `buildMode=Release` / `minAPIVersion=targetAPIVersion=260000026`
- `verify-release.ps1 -ExpectKernel dual`：未签名包（`-AllowUnsigned`）与已签名包均 **PASS（0 项警告）**；`hap-sign-tool verify-app`：`verify-app success`
- `ets/modules.abc` SHA-256 `13FF59E72209B01CDFD24A76A10C632DB7F11F964DEF0CDEAE937AD2A6473AFA`，与本地编译产物及两个 HAP 三处一致
- 内核不变：reF1nd `1.15.0-beta.2-reF1nd` + 官方 `1.15.0-beta.4`（两个 `.so` 共 137.3 MB）
- ArkTS 检查器：`Subscriptions.ets` / `OvpnImport.ets` / `Index.ets` 均 `Lint Check: OK`
- Node 离线回归：**30 套全部通过**（新增 `audit-round23.cjs` 51 条断言）

## 验证范围说明

- 本轮**没有连接真机**（`hdc list targets` 为空）：1.1.7 仅完成 release 构建、`verify-release.ps1` 严格自检、`verify-app` 验签、ArkTS 检查器与 30 套离线回归，**未在真机安装运行**。
- 建议真机优先验证：
  1. 含 `rc4`/`aes-256-ccm` 方法或坏 2022 PSK 节点的 ss 订阅：只坏该节点，其它节点与服务正常启动；
  2. `path` 含 `%zz` 的 ws/http/httpupgrade 节点不再让整份配置报 `parse path`；
  3. 含 `shadowsocksr`/`wireguard` 旧类型或非法 `utls.fingerprint` 的机场 JSON 订阅能正常启动；SIP008 订阅能出节点；
  4. reF1nd 节点模式能添加/更新 Clash YAML、SIP008、纯 `vmess://`/`hysteria2://` 链接订阅，空内容被拒；
  5. 其余既有真机项同 1.1.6（详见《04》第 4 节）。