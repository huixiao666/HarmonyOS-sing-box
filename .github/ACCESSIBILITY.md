# 无障碍说明

我们希望这个应用尽可能好用，也欢迎你反馈使用障碍。

## 支持的环境

- **设备**：HarmonyOS / 手机、平板（arm64-v8a）
- **系统**：API 26（DevEco 6.0，HarmonyOS 6+）
- 深浅色跟随系统主题；字号跟随应用内设置（界面主要使用系统字体）

## 已知限制

- 鸿蒙 PC（2in1）目前不支持内核，代理不可用（见
  [docs/HARMONYOS-PC-KERNEL.md](docs/HARMONYOS-PC-KERNEL.md)）；
- 仅 arm64-v8a；
- 部分界面文字较小（如卡片副标题 10–12fp），大字号模式下可能显得拥挤；
- 终端（Tailscale SSH，xterm.js）的屏幕阅读器体验未验证；
- 多数图标按钮没有单独的 content description（可访问性标签）。

## 如何反馈无障碍问题

请到 [Discussions](https://github.com/huixiao666/HarmonyOS-sing-box/discussions)
或开一个 Issue（[模板](https://github.com/huixiao666/HarmonyOS-sing-box/issues/new/choose)），
写明：

- 设备型号、系统版本、App 版本；
- 遇到的障碍（哪个界面 / 用了什么辅助功能，如大字体、屏幕阅读器、色弱模式）；
- 如有必要，附截图（请先遮掉敏感信息）。
