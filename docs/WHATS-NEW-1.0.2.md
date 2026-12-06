# 1.0.2 更新说明（v1.0.2-alpha16）

这一版的重点是**一个包同时带两套内核，随时切换**，顺带把「官方内核不能用订阅」「节点没延迟」这两件拖了很久的事解决了。

---

## 一、新增

### 1. 双内核单包，设置里一键切换

一个 HAP 里同时打包官方内核和 reF1nd 内核：

| 模块 | 内容 | 大小 |
| --- | --- | --- |
| `libentry.so` | reF1nd 内核 `1.15.0-alpha.16-reF1nd.1` | 50.3 MB |
| `libkernel_official.so` | 官方内核 `1.15.0-alpha.16` | 47.8 MB |

- 位置：**设置 → 核心 → 内核**，点一下在「reF1nd（支持订阅）」和「官方（仅配置文件）」之间切换；
- 切换后提示「重启 App 后生效」；
- 服务运行中会拦截，要求先停止；
- 内核版本行会跟着变（`1.15.0-alpha.16` / `1.15.0-alpha.16-reF1nd.1`）。

技术要点：两套内核各编成一个独立的 NAPI 模块，均静态链接各自的 Go c-archive；用 `-Wl,-Bsymbolic` 防止符号互相串台；构建后同样打 TLS 重定位补丁（鸿蒙 musl 加载器不接受 initial-exec TLS）。

### 2. 两套独立的数据目录

```
files/
  kernel.json      ← 当前选择（ref1nd / official）
  ref1nd/          ← reF1nd 的配置、订阅、规则集、日志、缓存
  official/        ← 官方内核的配置、规则集、日志、缓存
```

- 升级时自动把旧的 `files/*` 整体迁移到 `files/ref1nd/`，老用户无感；
- 两套互不干扰，切内核等于换一整套环境。

### 3. 官方内核也能用订阅（自动转静态）

官方内核不支持 `providers` 字段，所以官方模式下添加订阅时，App 会把订阅内容解析成静态节点再写配置：

- 支持机场返回的 **sing-box JSON 整份配置**（取它的 `outbounds`）；
- 支持 `vless://` 链接列表、base64 编码的链接列表；
- 生成的配置**不含 `providers`**，8 个节点直接进自动测速组；
- Clash YAML / SIP008 仍然只能由 reF1nd 内核解析（内核侧能力）。

### 4. VPN 模式下的节点延迟

内核跑在 VPN 扩展进程里，主进程访问 `127.0.0.1:9090` 会被系统拒掉，所以以前仪表上的「节点」永远是 `—`。现在：

- 扩展每 3 秒把 `/proxies` 快照写到 `<内核目录>/proxies.json`；
- 界面在 API 失败时回退读这个文件；
- 另外派生 VPN 配置时**强制补上 `experimental.clash_api`**（外部导入的配置经常没有它，缺了就没有任何延迟/连接数据）。

---

## 二、修复

| 问题 | 现象 | 修复 |
| --- | --- | --- |
| 导入配置有 JSON 语法错误（数组末尾多余逗号、`udp_disable_doma+_unmapping` 拼写错） | 解析失败后**静默回退旧配置**，实际跑的是占位节点，所以「没延迟」 | 解析失败时自动去尾逗号、修拼写后重试；仍然失败会弹 toast 提示，不再静默 |
| 外部配置的 `rule_set.path` 是本机绝对路径（`E:/sing-box-.../abc/{tag}.srs`） | 手机上文件不存在，内核启动失败 | 派生 VPN 配置时统一改写为当前内核目录下的 `abc/` |
| 路径改写规则误伤 `providers/xxx.nodes.json` | 订阅启动失败：`open .../abc/xxx.nodes.json` | 收紧规则：`.srs` 一律改写，`.json` 只改写带盘符的外部绝对路径 |
| `JSON.stringify` 在修改对象之前执行 | `clash_api` 等改动写不进 `vpn-active.json` | 序列化挪到所有修改之后 |
| 切换内核后仍用旧目录的激活配置 | 切到 reF1nd 却启动官方配置 | 切换后重新加载该目录的界面设置，并校验 `activeConfig` 是否存在，缺失则回落到 `订阅.json` → `config.json` |
| 旧配置里的绝对路径（`files/abc`、`files/providers`、`files/cache.db`） | 迁移到 `files/<kernel>/` 后找不到规则集/节点文件 | 新增 `fixLegacyPaths()`，UI 与扩展启动时各修一次 |
| 派生 VPN 配置写到了根目录 | 扩展读到旧的 `vpn-active.json`（旧路径），启动失败 | 改用当前内核目录派生 |

---

## 三、优化（沿用 1.0.1 并补充）

- 日志单行压缩，平均 35 字符、最长 64 字符，点开看完整原文；
- 日志上限 2000 行，`List + LazyForEach` 只渲染可见行；
- 默认隐藏测速探测日志，urltest 间隔 3m → 10m；
- 每次启动轮转 `kernel.log`；
- 发布前自检脚本 `tools/verify-release.ps1`：结构 / 内核版本 / 配置净化 / 敏感串 / 签名。

---

## 四、体积

| 包 | 大小 |
| --- | --- |
| 单内核（1.0.1） | 55.5 / 58.0 MB |
| **双内核（1.0.2）** | **约 107 MB** |

---

## 五、安装

Release 里的 HAP 是**未签名**的，需要自己签（DevEco 自动签名，或 AGC 调试证书 + profile），详见 [BUILD.md](BUILD.md#6-签名)。

双内核包构建需要 `entry/libs/arm64-v8a/` 下同时存在两个内核库：

```
libsbbridge.a             ← reF1nd 内核（146.8 MB）
libsbbridge_official.a    ← 官方内核（139.7 MB）
```

两个 `.a` 都从 Release 下载（`libsbbridge-alpha16.a` 与 `libsbbridge-alpha16-ref1nd.a`，重命名即可）。

---

## 六、已知限制

1. 官方内核不支持 `providers`，订阅只能走「静态展开」；Clash YAML / SIP008 订阅请用 reF1nd；
2. 远程规则集需要配置里有 `http_clients`，且是启动时同步下载，链接失效会导致启动失败——建议用内置本地规则集；
3. 分应用代理 / 自动重定向在 HarmonyOS 上没有对应系统接口，仅保存偏好；
4. 按应用统计流量不可行（`getInstalledBundleList` 需要企业权限，`/proc` 也看不到其它进程）；
5. 两个内核同时驻留内存，双内核包启动后内存占用比单内核包略高（实测 340–362 MB）。
