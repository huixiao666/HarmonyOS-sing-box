# 鸿蒙 PC（2in1）为什么打不开：完整排查记录

> **2026-12-12 更新：下文是旧构建的历史排查，不再把“应用无法修复 Go 加载”视为当前结论。** Tailscale.3 使用构建 overlay 为 OHOS constructor 提供安全 argc/argv，并通过每模块 C 动态 TLS 保存 Go 的 g，停止抹除 TLS 重定位。双库在 API 26 ARM64 手机模拟器已加载并完成 UI／gRPC 联调；2in1 真机和本记录原设备尚未重测，不能据此断言其已修复或一定不可运行。见 [模拟器验证](TAILSCALE-EMULATOR-VALIDATION.md)。


> tailscale.4 补充：手机 API 26 模拟器已用真实订阅验证双内核本机 Tailscale 初始化，通过 OHOS NetManager 替代沙箱拒绝的 netlink 网卡枚举。该证据不覆盖本报告的 2in1 设备。见[实际配置验证](TAILSCALE-ANDROID-ALIGNMENT.md)。

> 适用机型：HUAWEI MateBook Fold | ULTIMATE DESIGN（`SLM-W32`，麒麟 X90 Plus）
> 系统：HarmonyOS 7.0.0.111（API 26）
> 结论：**不是本项目的 bug，是当前鸿蒙 PC 系统的两处限制叠加**
> 记录时间：2026-12-10

## TL;DR

在鸿蒙 PC 上，「App 打开即闪退」由**两条互不相关的系统限制**共同造成：

| 阻断点 | 系统行为 | 后果 |
|---|---|---|
| ① `dlopen` 加载 Go 库 | musl 拒绝模块内的 `initial-exec TLS` 重定位 | 不打补丁 → 模块加载失败；打补丁 → PC 上 `SIGSEGV` |
| ② 改用独立进程 | 应用私有目录全部 `noexec`，`execve` 返回 `EACCES` | 无法拉起自带的 sing-box 可执行文件 |

两者都与「本项目的代码」无关；手机端（HarmonyOS 6）不受影响。

## 测试环境

| 项 | 值 |
|---|---|
| 设备 | HUAWEI MateBook Fold \| ULTIMATE DESIGN |
| 型号代码 | `SLM-W32` |
| 芯片 | 麒麟 X90 Plus（AArch64） |
| 系统 | HarmonyOS 7.0.0.111 |
| API Level | 26（`apiCompatibleVersion=260000026`） |
| 包 | `com.singuedene.singbox`，release 证书签名 |
| 测试方式 | AGC 云调试（远程真机） |

## 现象

1. `aa start -a EntryAbility -b com.singuedene.singbox` 返回 `start ability successfully`
2. 桌面出现窗口，随即消失（约 1 秒）
3. `ps -ef | grep singuedene` 查不到进程

从 Hilog 导出到关键几行：

```
8337-8337  MUSL-LDSO: Failed to set readonly to relro segment of
           /data/storage/el1/bundle/libs/arm64/libkernel_official.so, errno 95
8337-8763  DfxSignalHandler: DFX_SignalHandler :: signo(11), si_code(1), pid(8337), tid(8763)
8337-8766  DfxSignalHandler: signo(11), si_code(1), pid(8337), tid(8766)
2066-8212  AppMS: [AMSI6515] PROCESS_KILL, processName=com.singuedene.singbox,
           reason=Cpp Crash, FOREGROUND=1
665-665    appspawn: com.singuedene.singbox with pid 8337 exit with signal:11
```

`signo(11)` = `SIGSEGV`，`si_code(1)` = `SEGV_MAPERR`（访问未映射地址）；
崩溃线程（8763 / 8766）在崩溃前没有任何日志输出 —— 这是 Go 运行时创建的 M 线程特征。

## 证据链：7 个递进实验

为了排除「我们的代码有问题」，逐个变量做了隔离测试。所有测试包都以 release 证书签名、走同一条安装路径。

| # | 测试内容 | 变量 | 结果 |
|---|---|---|---|
| 1 | 原版 1.0.6 | 两个内核库都加载 | 💥 `SIGSEGV` |
| 2 | 只加载 `libentry.so` | 去掉第二个库 | 💥 `SIGSEGV` |
| 3 | 启动页不含任何 `.so` | 排除 UI / ArkUI | ✅ 正常显示页面 |
| 4 | 从页内跳回主界面（触发加载） | 只多加载一个库 | 💥 `SIGSEGV` |
| 5 | 最小 Go 模块（Go 侧仅 302 字节）+ TLS 补丁 | 排除 sing-box 体积/逻辑 | 💥 `SIGSEGV` |
| 6 | 最小 Go 模块 **不打** TLS 补丁 | 暴露加载失败的真实错误 | ⚠️ 模块 `undefined`，取得原始错误文本 |
| 7 | 最小 Go 模块改 `-Bsymbolic` / `--exclude-libs` | 尝试让链接器本地绑定 TLS | ⚠️ 仍然 `undefined` |

### 实验 6：把错误原文抓出来

静态 `import` 失败会静默变成 `undefined`，所以改成在 C++ 里显式 `dlopen` 并回传 `dlerror()`：

```
Error relocating /data/storage/el1/bundle/libs/arm64/libgoprobe_go.so:
initial-exec TLS resolves to dynamic definition
in /data/storage/el1/bundle/libs/arm64/libgoprobe_go.so
```

这是 musl 对 `dlopen` 模块里 `R_AARCH64_TLS_TPREL64`（initial-exec 模型）的固定拒绝策略。

### 为什么打了补丁会崩

本项目此前为手机端写了一个补丁 `tools/patch-tls.js`，做法是把该重定位**直接置零**：

```js
// 把 R_AARCH64_TLS_TPREL64 改成 R_AARCH64_NONE，也就是让槽位保持 0
if (type === R_AARCH64_TLS_TPREL64) { buf.writeBigUInt64LE(0n, ro + 8); }
```

- 手机上：该槽位在运行路径中未被读取 → 侥幸可用
- 鸿蒙 PC 上：运行时读取了该槽位 → 得到 0 + 偏移 → `SEGV_MAPERR`

### 独立进程路线：也被挡住

既然 `dlopen` 不通，尝试「编成独立可执行文件 + `fork`/`exec`」。先验证沙箱是否允许：

| 目标 | 结果 |
|---|---|
| 应用 `files` 目录 | `exit=127`，`errno=13 (Permission denied)` |
| 应用 `cache` 目录 | `exit=127`，`errno=13 (Permission denied)` |
| 应用 `bundle/libs/arm64/`（`bundleCodeDir`） | `exit=127`，`errno=13 (Permission denied)` |
| `/system/bin/sh` | `exit=0`，`out=[SHELL_OK]` |
| `/bin/sh` | `exit=0`，`out=[SH_OK]` |

文件权限已确认为 `mode=0100755`、`access(X_OK)=ok`，因此不是权限设置问题：**系统把应用私有目录整体挂载为 `noexec`**，只允许执行 `/system` 下的系统二进制。

## 根因小结

```
┌─ 路线 A：进程内 ─────────────────────────┐
│ dlopen(Go .so)                            │
│   ├─ 不打补丁 → musl: IE TLS 拒绝          │
│   └─ 打补丁   → PC 上 SIGSEGV（手机正常）  │
├─ 路线 B：独立进程 ───────────────────────┤
│ fork/exec 自带二进制                       │
│   └─ 应用目录 noexec → EACCES              │
└──────────────────────────────────────────┘
```

两条路都依赖系统侧行为，App 无法绕过。

## 为什么手机正常、PC 崩溃

| 环境 | 同一份 `.so` | 结果 |
|---|---|---|
| HarmonyOS 6（手机，AArch64） | `libentry.so` 53 MB | ✅ 内核正常启动、代理可用 |
| HarmonyOS 7（2in1，AArch64） | 同一份文件 | ❌ `dlopen` 后 `SIGSEGV` |

差别不在架构（都是 AArch64），而在**系统版本**：PC 版对同一处 TLS 槽位的处理与手机版不同，导致「把重定位置零」这个补丁从「侥幸可用」变成「必然崩溃」。

## 当前影响

- **手机 / 平板**：不受影响，功能完整
- **鸿蒙 PC（2in1）**：内核无法加载，代理功能不可用
- 计划在下一版本对 2in1 做**降级处理**：不加载内核，界面可正常打开并给出说明，避免「打开即闪退」

## 复测方法

系统后续版本若修复了上述任一项，可用下面的最小包 5 分钟内确认，无需改代码：

1. 安装一个只含最小 Go 探针的诊断包（`libgoprobe_go.so`，2.6 MB）
2. 打开 App，页面会打印 `dlopen` 结果与 `GoHello()` 返回值
3. `dlopen ... ok` + 返回字符串 → 路线 A 已可用
4. 再装 exec 探针包，看 `errno` 是否仍为 13 → 路线 B 是否可用

## 附：完整的实验包构成（供复现）

| 包 | 改动 | 目的 |
|---|---|---|
| diag-c | 启动页换成不含 `.so` 的空页面 | 排除 UI 层 |
| diag-d | 最小 Go 模块（302 字节）+ TLS 补丁 | 排除 sing-box |
| diag-e | 同上，但跳过补丁 | 观察加载失败 |
| diag-g | 显式 `dlopen` + 回传 `dlerror` | 取得真实错误 |
| diag-h | `-Bsymbolic` + `--exclude-libs` | 尝试本地绑定 TLS |
| diag-k | 四个目录/系统 shell 的 exec 矩阵 | 区分 noexec 与策略 |
| diag-l | 把可执行文件放进 `libs/arm64/` | 验证唯一可能可执行的位置 |

> 所有诊断包只改启动页与构建参数，不修改业务代码；测试后工程已还原。
