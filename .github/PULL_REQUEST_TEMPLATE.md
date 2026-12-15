## 改了什么

<!-- 简单说明这个 PR 的目的与改动 -->

## 为什么 / 关联 Issue

<!-- 例如 Fixes #1；或说明动机 -->

## 验证

<!-- 在哪些设备/环境验证了什么 -->

- [ ] 本地构建通过（`harmony/Demo/build.ps1`）
- [ ] 改了内核时已重新编译内核 / 通过 `tools/verify-release.ps1` 自检（如适用）
- [ ] 跑过相关测试（见 [docs/TAILSCALE-TESTING.md](docs/TAILSCALE-TESTING.md) 或 `docs/BUILD.md`）

## 自查

- [ ] 没有提交签名材料 / 密钥 / 真实节点、订阅链接或 token
- [ ] 示例配置只用了占位值（`node*.example.com`、全零 UUID）
- [ ] 没有改 `bundleName` 去凑别人的签名 profile
- [ ] 改动范围与 PR 主题相关
