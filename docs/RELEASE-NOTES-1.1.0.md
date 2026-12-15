# HarmonyOS sing-box 1.1.0 发布说明 — OpenVPN（.ovpn）导入 + 默认完整配置

发布日期：2026-12-15
适用平台：HarmonyOS（arm64-v8a，双内核：reF1nd / official）
版本：versionName `1.1.0` / versionCode `1000010`

1.1.0 的主要内容：**修复已知问题 + 文档说明**，并新增 **OpenVPN（.ovpn）导入**。

## 新增：OpenVPN（.ovpn）导入

- 配置列表滑到底新增按钮 **「导入 OpenVPN（.ovpn）」**（「＋」配置菜单里也有入口），点开一个小窗：
  - 粘贴 `.ovpn` 下载链接（VPN Gate 页面上的「OpenVPN 配置文件」链接也可以）→「下载并导入」；
  - 或者「选择本地 .ovpn 文件」。
- 下载后**自动转换**成 sing-box 的 `openvpn-client` endpoint 配置：
  - `proto` / `remote` / `cipher` / `data-ciphers` / `auth` / `auth-user-pass` /
    `remote-cert-tls` / `verify-x509-name`，以及内嵌的 `<ca>` `<cert>` `<key>`
    （`tls-auth` / `tls-crypt` / `tls-crypt-v2` 也支持）。
  - `remote` 是域名时先用系统 DNS 解析成 IPv4 再写进 `server`（避免「隧道没起来 → 解析不了服务器域名」的死锁）。
  - VPN Gate：会自动用公开账号 `vpn` / `vpn`，并设 `auth_retry: "nointeract"`
    （默认 `none` 会把 AUTH_FAILED 当永久失败，实测必须设）。
  - VPN Gate 的确认页里有 UDP 和 TCP 两个 `.ovpn` 下载链接（域名版 + IP 版共 4 条）：
    app 会全部下载，去重后**合并成同一个 endpoint 的 `servers`**，例如
    `[{"server":"222.11.3.103","server_port":1639,"network":"udp"},
      {"server":"222.11.3.103","server_port":1237,"network":"tcp"}]`。
  - 生成的配置以 app 的**完整默认配置**为模板（route rules / DNS 规则 / rule_set / 各 selector 都在），
    只把 `📦 sing-box` 选择器的 outbounds 换成 `["ovpn"]`（default 也是 `ovpn`），endpoint tag 为 `ovpn`。
- 生成的配置自动命名为 `OpenVPN N`，并设为当前配置；之后按需停/启 VPN 即可。

### 使用步骤

1. 先**开一个可用的 VPN**（或任何能让手机访问 vpngate.net 的代理）——VPN Gate 的下载链接在国内直连不了。
2. 仪表 → 配置卡片 → 配置列表 → 滑到底 → 「导入 OpenVPN（.ovpn）」。
3. 粘贴链接（用户名/密码留空；VPN Gate 会自动用 vpn/vpn）→ 「下载并导入」。
4. 成功后会生成 `OpenVPN N` 并成为当前配置 → 回到仪表「停止」再「启动」。
5. 在 Chrome 里验证（如打开 youtube.com）。

> 注意：VPN Gate 的下载链接大约 1 小时就过期。若提示「导入失败：返回的是网页，不是 .ovpn 配置」，
> 重新去 vpngate.net/cn/ 的列表页拿一条新的「OpenVPN 配置文件」链接。
> VPN Gate 是志愿者节点，质量不稳定（有的连不上、有的握手超时）——实测同一台服务器也可能时好时坏。

## 默认配置（config.json）更新

- app 自带的 `rawfile/config.json` 换成**完整分流配置**（rule_set / DNS / 各策略组 selector 都在，原来默认模板里那些示例节点已移除）：
  - `rule_set` 路径与手机上的「配置 1」一致：
    `/data/storage/el2/base/haps/entry/files/official/abc/{tag}.srs`
    `/data/storage/el2/base/haps/entry/files/official/abc/{tag}.json`
  - `📦 sing-box` selector 初始为 `DIRECT`（导入 `.ovpn` 后会被换成 `ovpn`）；
  - 去掉了引用不存在节点的 urltest；`log.level = info`。
- `.ovpn` 导入的转换模板就是这份 `config.json`（不再是之前的最小配置）。

## 内核 / 构建

- **默认启用 `with_openvpn`**（official、reF1nd 双内核都带）：`build-core-libs.ps1`、`update-core.ps1`、`build-kernels.py` 的默认 tags 加上了 `with_openvpn`。
- 重新编译的两套内核（仍带 `with_tailscale` 和 Go runtime overlay）：
  - official：`libsbbridge_official.a` — 205,662,994 B
  - reF1nd：`libsbbridge.a` — 214,471,194 B
- `tools/verify-release.ps1` 自检 PASS（0 项警告）。

## 文档 / 社区文件

- 新增本文档（`docs/RELEASE-NOTES-1.1.0.md`）与 README 的 1.1.0 下载表 / 功能条目。
- 新增社区健康文件（.github/）：
  - `CODE_OF_CONDUCT.md` 贡献者行为准则
  - `CONTRIBUTING.md` 贡献指南（构建 / 测试 / 提交规则）
  - `SECURITY.md` 安全策略（私密漏洞报告）
  - `ISSUE_TEMPLATE/`（Bug 反馈 / 功能建议 / 配置）
  - `PULL_REQUEST_TEMPLATE.md`
  - `ACCESSIBILITY.md` 无障碍说明
- GitHub Community Standards 检查表 8/8 全通过（health 100%）。

## 修复的已知问题

- OpenVPN endpoint 用域名作 `server` 时，DNS 走「隧道内的 DoH」→ 隧道未建立 → 永远 `endpoint is not ready yet` 的死锁：
  现在先把 `remote` 域名解析成 IPv4 再写入 `server`。
- VPN Gate 需要账号密码且认证失败时不能当永久失败：自动填 `vpn/vpn` + `auth_retry: "nointeract"`。
- VPN Gate 的 TLS 证书域名校验不匹配：仅在 `.ovpn` 有 `verify-x509-name` 时才设置 `tls.server_name`。
- 只下 UDP 版 `.ovpn` → 现在把确认页里 UDP+TCP 的 remote 都合并进 `servers`。
- 1.0.9 遗留：手动点启动后没有清空 `vpnRestartCount` / 持久化重启预算
  （`ui gave up restart` 之后再手动开启，掉线会被立刻再次放弃）——继续保留修复。

## 资产

| 文件 | 大小 | SHA256 |
| --- | --- | --- |
| `HarmonyOS-sing-box-1.1.0-beta1-dual-unsigned.hap` | 155,832,728 B | `3ebe3b146a6642a36fb7541006cd6a6ee81b40ff9c8f98a1c092f1384c0a5131` |
| `sing-box-1.1.0-core-libs.zip` | 104,832,300 B | `f2246be50a1e8fd6bed8636cb611dcce59afffecfea3941d175d7b5bac91a70e` |

- 未签名 HAP（需用 DevEco 自动签名，见 [SIGNING.md](SIGNING.md)）。
- core-libs 内含：`libsbbridge.a`（reF1nd，214,471,194 B）、`libsbbridge_official.a`（official，205,662,994 B）、`README.txt`。

## 已知问题

- VPN Gate 免费节点不稳定（超时 / 下线 / 链接过期）；同一服务器也可能时好时坏。
- `.ovpn` 的 `comp-lzo` / `compress` 等压缩指令会被忽略（导入时给出提示），仅支持 TLS 模式的常规 `.ovpn`。
- 非 VPN Gate 的 `.ovpn` 若需要用户名密码，请在导入弹窗的「用户名 / 密码」里填写。
