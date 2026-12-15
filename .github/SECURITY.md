# 安全策略

## 支持的版本

安全修复只提供给最新的 Release。当前支持：**1.0.9**。

## 报告漏洞

**请不要在公开 Issue / Discussions 中披露未修复的安全问题。**

请通过 GitHub 的私密漏洞报告提交：仓库的 **Security** 标签页 → **Report a vulnerability**
（GitHub Security Advisories）。也可以直接私信维护者 [@huixiao666](https://github.com/huixiao666)。

报告中请尽量包含：

- 受影响的版本（如 1.0.9）与内核（official / reF1nd）；
- 复现步骤或 PoC；
- 影响范围（可被利用做什么？是否需要用户交互？）；
- 可能的修复建议（如果有）。

我们会尽快确认并回复；修复后会在 Release Notes 中致谢（如你愿意）。

## 敏感信息提醒

以下内容属于敏感信息，请勿贴在 Issue / Discussions / 截图里：

- 订阅链接、订阅 token；
- 节点 IP / 域名、UUID、密码、私钥；
- Tailscale auth key、`state_directory` 中的身份文件；
- 签名证书私钥 / `.p12` / `.p7b` / `.cer`。

如需附日志，请先删掉上述内容（尤其是 `kernel.log` 里的节点地址与 DNS 查询）。

## 已知的安全边界

- 应用不收集、不上传配置与日志（见 [privacy.html](https://github.com/huixiao666/HarmonyOS-sing-box/blob/main/privacy.html)）；
- 本机 Clash API / 混合入站默认只监听 `127.0.0.1`；
- 发布 HAP 为**未签名**包，需要你用 DevEco 自动签名后安装（见 [docs/SIGNING.md](docs/SIGNING.md)）。
