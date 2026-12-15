# 贡献指南

感谢你愿意为 HarmonyOS sing-box 做贡献！

## 提问 / 反馈

- **不确定是不是 bug、想交流使用体验**：到 [Discussions](https://github.com/huixiao666/HarmonyOS-sing-box/discussions)；
- **Bug 反馈**：用 [Issue 模板](https://github.com/huixiao666/HarmonyOS-sing-box/issues/new/choose)（会提示填 App 版本、设备、内核、复现步骤）；
- **安全漏洞**：不要公开开 Issue，请看 [SECURITY.md](SECURITY.md)。

提交 Issue 前请先搜索是否已有相同问题。

## 提交 Pull Request

1. Fork 本仓库，从 `main` 建一个分支；
2. 修改后尽量只做与 PR 主题相关的改动；
3. 在 PR 里写清：改了什么、为什么、怎么验证的（设备 / 系统 / 命令）；
4. 合并前保持提交历史干净（不需要强行 squash，但请写清 commit message）。

### 硬性约束（请务必遵守）

- **不要提交密钥 / 签名材料**：`*.p12`、`*.p7b`、`*.cer`、`.sign/`、`build-profile.signed.bak.json5` 等；
- **示例配置只能占位**：域名用 `node*.example.com`，UUID 用全零，**禁止真实机场域名 / IP / UUID / 订阅 token**；
- 不要为了凑签名去改 `bundleName`；
- 不要伪造证书；
- 不要 `git push --force` 到 `main`。

### 本地构建

需 DevEco Studio 6.0（HarmonyOS SDK API 26）。

```powershell
powershell -File harmony/Demo/build.ps1 -DevEco "C:\Program Files\Huawei\DevEco Studio"
```

产物在 `harmony/Demo/entry/build/default/outputs/default/`：
配置了签名是 `entry-default-signed.hap`，没签名是 `entry-default-unsigned.hap`。
未签名包不能直接安装，签名方法见 [docs/SIGNING.md](docs/SIGNING.md)。

### 测试 / 自检

- 发布前自检：

  ```powershell
  powershell -File tools/verify-release.ps1 -Hap .\*.hap -ExpectKernel auto
  ```

- Tailscale 相关的 UT / 宿主集成测试见 [docs/TAILSCALE-TESTING.md](docs/TAILSCALE-TESTING.md)：

  ```bash
  bash tools/test-tailscale.sh --help
  ```

- 改了内核相关代码时，请同时跑 `go test`（见上面的测试文档）。

更多细节：

- [README.md](README.md) — 项目概览、下载、功能
- [docs/BUILD.md](docs/BUILD.md) — 完整构建与排错
- [docs/KERNEL.md](docs/KERNEL.md) — 内核与补丁
- [docs/RELEASE-NOTES-1.0.9.md](docs/RELEASE-NOTES-1.0.9.md) — 当前版本的改动与验证范围

## 行为准则

参与本项目即表示同意遵守 [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)。
