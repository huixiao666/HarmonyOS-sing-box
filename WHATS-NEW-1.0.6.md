# HarmonyOS sing-box 1.0.6 修复说明

## 问题现象

点「启动」后立即显示「启动失败」，VPN 起不来。设备上 `vpn-state.json` 留下：

```json
{"phase":"stopped","kernel":0,"restarts":1,"msg":"内核启动失败：ok"}
```

## 根因

内核其实**已经正常启动**，是 App 自己的判断把成功当成了失败。

原生层 `sbStart` 成功时返回字符串 `"ok"`：

```cpp
// entry/src/main/ets 对应的原生入口 entry/src/main/cpp/napi_init.cpp
std::string err = TakeString(SBStart(...));
return MakeString(env, err.empty() ? "ok" : err);   // 成功 → "ok"
```

但 VPN 扩展里判断同步错误时只认空串：

```ts
const result: string = this.api.sbStart(configText);
if (result !== '') {                 // "ok" 非空 → 被当成错误
  this.api.sbStop();
  this.fail('内核启动失败：' + result);
  return;
}
```

于是每次启动都走 `fail()` → `sbStop()` + 销毁 `VpnConnection`，界面显示启动失败。

## 影响范围

- 受影响：内部版本 1.0.18 — 1.0.26（含公开版本 1.0.5）
- 不受影响：1.0.4 及更早（当时不检查返回值）

## 修复

`VpnExtAbility.startKernelWithTun` 改为与界面侧 `Index.startKernel` 一致的判定：

```ts
if (result !== '' && result !== 'ok') {
```

## 验证

设备日志（同一秒内）：

```
16:02:05.684 sbStart => ok
16:02:06.694 kernel state: running
```

- 内核启动约 1 秒进入 running，界面显示已连接
- `kernel.log` 有真实转发记录（`router: flow closed ... download 240 B`）
- 主动停止后 `phase: stopped` / `restarts: 0` / `msg: ""`，无残留死 tun

## 安装

包**未签名**（`HarmonyOS-sing-box-1.0.6-alpha16-dual-unsigned.hap`），
需用 DevEco Studio 自动签名后再安装。SHA256：

```
224850bd75f572890c23b0b4dd305c362183bf2189495730944b5843ad4418ec
```
