# 05 · 发布说明（HarmonyOS sing-box 1.1.4）

发布日期：2026-12-23
适用平台：HarmonyOS API 26（arm64-v8a，默认 + 平板），双内核：reF1nd `1.15.0-beta.2-reF1nd` / 官方 `1.15.0-beta.4`
版本：versionName `1.1.4` / versionCode `1000014`（bundleName `com.singuedene.singbox`）

本版本没有新增界面功能，集中修复第二十轮深挖审计发现的 4 个缺陷，并更正 1.1.3 发布说明的校验数据。

## 下载说明

| 附件 | 说明 |
| --- | --- |
| `HarmonyOS-sing-box-1.1.4-unsigned.hap` | 未签名安装包（**152,357,017 字节**，release 构建，双内核）。真机安装前需用 DevEco Studio 自动签名或 AGC 证书重签；直接 `hdc install` 会被系统拒绝（`9568320 no signature file`） |
| `HarmonyOS-sing-box-1.1.4-unsigned.hap.sha256` | 上面 HAP 的 SHA-256（`<大写HEX> *<文件名>`） |
| `HarmonyOS-sing-box-1.1.4-signed.hap`（仅本地归档，见 `E:\1\dist`） | 本机 DevEco 调试证书签名的 release 包（153,578,530 字节，仅对本机/已登记设备有效） |
| `HarmonyOS-sing-box-1.1.4-signed.hap.sha256` | 已签名包的 SHA-256 |

## 修复内容（F20-1 ～ F20-4）

### 一、官方内核订阅真正可用（F20-1，重要）

- **问题**：用官方内核（静态展开，无 providers）导入节点订阅时，新建的 `🟢 自动-测速` 组没有任何选择器或规则引用；默认模板的主选择器 `📦 sing-box` 只剩 `DIRECT`，解析出来的节点全部不可达——VPN 显示已连接，但所有流量实际直连，订阅等于没生效。
- **修复**：
  - 自动测速组现在会接到被引用最多的叶子选择器首位（默认模板即 `📦 sing-box`：`outbounds = ["🟢 自动-测速", "DIRECT"]`），并把空模板占位的 `default=DIRECT` 改为自动组（与 reF1nd 动态模式“默认走节点”一致）。
  - 模板里自带自动组但没有任何组引用它的，同样补接线。
  - 修掉成员过滤后 `default` 仍指向被删节点的非法默认出站；自动组若是 selector 且带旧 `default` 也会重建为合法值。
  - 路由 `final` / 规则 `outbound` / DNS `detour` 若仍引用被丢弃的示例节点名，统一指回自动组（不再让内核报 `outbound not found` 拒绝整份配置）。

### 二、reF1nd 动态订阅边界：模板已有 `PROXY` 分组不再重名（F20-2）

- 模板里已有名为 `PROXY` 的分组时，兜底新建的主选择器会改名避让（`PROXY 2`、`PROXY 3` …），不再产生两个同 tag 出站（`duplicate outbound tag`，整份配置被内核拒绝）。

### 三、返回键正确关闭 `.ovpn` 导入弹层（F20-3）

- `.ovpn` 导入对话框打开时按系统返回键，现在只关闭弹层并停留在当前页面；不再出现“弹层留在屏幕上、页面已被切走/应用被退出”的情况（`onBackPress` 补齐 `showOvpnDialog` 层，与 `build()` 叠放顺序严格互逆）。

### 四、质量测试异常后按钮不再卡死（F20-4）

- 质量测试（延迟/下载）中途发生意外异常时，`qualityRunning` 会在 `finally` 中复位并显示可读的失败文本，不再永久停在「测试中…」。

### 五、文档更正（F20-5）

- 1.1.3 发布说明的「校验」块为内核更新前的旧值，已按实测更正（未签名 HAP 大小/SHA-256、`libsbbridge.a`、`libsbbridge_official.a`、core-libs zip 大小/SHA-256 共 6 项）。详见 `docs/WHATS-NEW-1.1.3.md`。

## 校验（1.1.4）

```text
HAP     HarmonyOS-sing-box-1.1.4-unsigned.hap    152,357,017 字节
SHA-256 ABEDE039F4C24C9D8A838E33A653E6ED22352E945F92C49A4AAB64B944C286E9

HAP     HarmonyOS-sing-box-1.1.4-signed.hap      153,578,530 字节
SHA-256 DAE585DF2681F83682CE4B5CB17C8B72D9F5AFB3DC7F1937F0C18F90E63CBABE
```

- `module.json`：`bundleName=com.singuedene.singbox` / `versionName=1.1.4` / `versionCode=1000014` / `debug=false` / `buildMode=release` / `minAPIVersion=targetAPIVersion=260000026`
- `verify-release.ps1 -ExpectKernel dual`：两包 **PASS（0 项警告）**；`hap-sign-tool verify-app`：`verify-app success`
- 内核不变：reF1nd `1.15.0-beta.2-reF1nd` + 官方 `1.15.0-beta.4`（两个 `.so` 共 137.3 MB）
- Node 离线回归：**27 套全部通过**（新增 `audit-round20.cjs` 12 断言；`audit-subscriptions.cjs` 新增 4 条并更新 2 条旧期望）

## 验证范围说明

- 本轮**没有连接真机**（`hdc list targets` 为空）：1.1.4 仅完成 release 构建、`verify-release.ps1` 严格自检、`verify-app` 验签、ArkTS 检查器与 27 套离线回归，**未在真机安装运行**。
- 建议真机优先验证：官方内核 + 节点订阅后节点真的走代理；打开 `.ovpn` 弹层按返回键只关弹层；质量测试异常后按钮恢复；其余既有真机项同 1.1.3。