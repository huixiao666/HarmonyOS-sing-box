# 1.0.1 更新说明（v1.0.1-alpha16）

这一版不是加新功能为主，而是把之前踩过的坑收口：**内存暴涨、订阅拉取失败、切网断流、日志刷屏、发布包泄露**。

---

## 一、修复

### 1. 启动即自环：内存 1.2 GB、日志 21 MB/2 分钟

**现象**：启动代理后手机发烫、内存飙到 1.2 GB，`kernel.log` 两分钟涨 21 MB，日志里全是同一个节点反复连接。

**原因**：VPN 起来后，内核去连节点的那条出站没有绑定物理网卡，走了 tun 自己 → `inbound → node → direct → inbound` 死循环。

**修复**：
- VPN 配置加 `route.auto_detect_interface = true`；
- 配置里的 `local` DNS 改写成 UDP `223.5.5.5`，避开 VPN 启动瞬间的系统 DNS；
- 启动前 `await conn.protectProcessNet()`，确保扩展进程的 socket 不走 VPN。

**效果**：协程 41877 → 66，RSS 1.2 GB → 139–155 MB，日志 21 MB/2 min → 几 KB。

### 2. 订阅拉取失败（超时 / 403）

**原因**：内核启动时 VPN 已经建立、系统 DNS 被劫持，内核自己去下载订阅必然超时或被机场拦。

**修复**：订阅改由 App 用 ArkTS `http` 下载 → 转成节点文件写到 `files/providers/<tag>.nodes.json` → 内核用 `{"type":"local","path":...}` 的 provider 读取。内核启动阶段不再联网。

### 3. 切换 Wi‑Fi / 蜂窝后所有连接超时

**原因**：VPN 启动时抓到的 `NetConn_NetHandle` 在切网后失效，绑到旧句柄的出站 socket 静默丢包，日志只有 `context deadline exceeded`。

**修复**：新增 `ohos_capture_physical_net()`，枚举全部网络、**跳过 vpn 接口**，优先 `rmnet/wlan/eth`；VPN 扩展里每 5 秒重抓一次，切网后自动刷新并写日志 `physical net update: rmnet0#101`。

### 4. 发布包泄露真实节点信息（安全问题）

**原因**：早期 HAP 是用开发机上的真实配置构建的，里面含机场节点 IP、UUID、域名、token。

**修复**：
- 示例配置全部改成占位：`node1..8.example.com`、全零 UUID、`example.com`；
- 新增 `tools/verify-release.ps1`：发布前自动检查 HAP 结构、内核版本、配置是否净化、全包敏感串、签名状态，**任何一项 FAIL 退出码 1**；
- 已用该脚本复核线上两个新包：PASS。

### 5. 换内核后打出来的包内核不对

**原因**：替换 `entry/libs/arm64-v8a/libsbbridge.a` 不会触发 CMake 重新链接，`libentry.so` 还是旧的 —— 表现为「明明是 reF1nd 包，启动却报 `unknown field "providers"`」。

**修复**：构建前删除所有 `libentry.so` 产物强制重链；校验脚本会打印实际内核（official / ref1nd）并在不匹配时 FAIL。

### 6. 「销毁」不清规则集

**原来**：只删日志和 cache，`abc/` 里的规则集一个不动。

**现在**：清空 `files/abc/`（本地 + 未来远程落地）+ `cache.db`（含远程规则集缓存），再从安装包内置的 `rawfile/abc` 重建 21 个规则集。

### 7. 日志页叠出多份「启动块」

**原因**：`kernel.log` 跨重启累积。

**修复**：每次启动把旧日志轮转成 `kernel.prev.log`，日志页只显示本次会话。

### 8. 官方内核遇到订阅配置直接启动失败

**现象**：`parse config: outbounds[2].providers: json: unknown field "providers"`。

**说明**：官方内核没有 reF1nd 的 providers 能力。**订阅只能用 reF1nd 版**，官方版请用普通配置文件。

---

## 二、优化

### 1. 日志「极限压缩」

原来是每条占 2–3 行的长文本：

```
+0000 2026-12-06 06:48:23 INFO [4034529448 56ms] inbound/tun[tun-in]: inbound connection to ...
```

现在是**级别 + 组件 + 关键信息**：

```
INFO tun: → 142.251.41.3:443
DEBUG router: tun-in => sniff(1s)
DEBUG router: dns => hijack-dns
DEBUG dns: rule_set=[cn +3] => (pkpk-dns)
DEBUG dns: cn. IN A
INFO vless[JP 电信优选]: → www.gstatic.com:80
DEBUG urltest: US 联通优选 315ms
DEBUG ref: vless[JP 电信优选] unreferenced
DEBUG download finished
```

- 保留 `TRACE / DEBUG / INFO / WARN / ERROR / FATAL` 全称和配色；
- 压缩时间戳、连接 ID、耗时、`inbound/tun[tun-in]` 前缀、`outbound connection to`、规则集列表（`[cn +3]` / `[+3]`）；
- 超过 64 字符硬截断加 `…`；
- **点任意一行看完整原文**，可长按复制。

实测 1857 行原始日志：平均 35 字符、最长 64 字符（原来最长 102、平均 ~90）。

### 2. 日志容量与渲染

| 项 | 之前 | 现在 |
| --- | --- | --- |
| 内存里保留行数 | 400 | **2000** |
| 读取文件尾部 | 48 KB | 512 KB |
| 渲染方式 | `Scroll + ForEach`（一次建 N 个节点） | **`List + LazyForEach`**（只渲染可见行） |
| 刷新间隔 | 限流 1 秒 | 每个 tick 500 ms |

### 3. 日志噪声治理

- 默认隐藏测速探测（`generate_204` / `www.gstatic.com` / `urltest[...]`），顶部可切换「隐藏测速」；
- 订阅配置里 urltest 探测间隔 **3m → 10m**、`tolerance` 30 → 50，探测日志少 3 倍、更省电；
- DNS 命中缓存缩写成 `dns: x NOERROR ✓`。

### 4. 设置 → 核心 → 工作目录

- **浏览**：原来是弹一个沙箱路径 toast（等于没功能）。现在是**应用内文件浏览器**：文件夹/文件大小、进入/返回、点文本看内容（最多 128 KB）、点 `.zip` 可导出到手机任意位置；
- **销毁**：清规则集 + 缓存 + 日志，保留订阅；
- **恢复出厂**：清空整个工作目录（配置 / 订阅 / 节点缓存 / 规则集 / 日志 / 界面设置），再从内置数据还原 `config.json` + 21 个规则集。

### 5. 恢复出厂自动备份

点「确定恢复」后：

1. 先把整个工作目录压成 `sing-box-backup-<时间戳>.zip`；
2. 再清空并还原；
3. 备份 zip 会放回工作目录，可在「浏览」里点它导出到手机（系统保存面板）。

---

## 三、新增

| 功能 | 位置 |
| --- | --- |
| **恢复出厂**（带自动备份） | 设置 → 核心；设置 → 应用 |
| **应用内文件浏览器** + zip 导出 | 设置 → 核心 → 工作目录 → 浏览 |
| **物理网卡重抓**（切网自愈） | VPN 扩展每 5 s 自动执行 |
| **deepseek-chat-api** 内置页（Web 组件加载 rawfile） | 设置 → 应用 → 附加 |
| `tools/verify-release.ps1` | 发布前自检，防止再打包真实节点 |
| `tools/switch-variant.ps1` | 切内核/切包名，便于官方版与 reF1nd 版并存 |
| `AGENTS.md`、重写的 `docs/BUILD.md` | 让 AI agent / 群友能照着构建和签名 |

---

## 四、已知限制

1. **官方内核不支持订阅**（无 `providers`），订阅请用 reF1nd 版；
2. **远程规则集**需要配置里有 `http_clients` / `default_http_client`，否则 1.15 内核直接 FATAL；且是启动时同步下载，链接失效/超时=启动失败。建议用内置本地规则集；
3. **分应用代理 / 自动重定向**在 HarmonyOS 上无对应系统接口，只保存偏好；
4. **按应用统计流量**做不到：`getInstalledBundleList` 需要企业权限，`/proc` 也看不到别的进程；
5. 发布证书签的包不能用 `hdc install`（`9568322`），只能走 AppGallery；调试签名需要 DevEco 自动签名或 AGC 调试 profile。

---

## 五、安装

Release 里两个包都是**未签名**的，需要自己签：

| 文件 | 内核 | 订阅 |
| --- | --- | --- |
| `HarmonyOS-sing-box-1.0.1-alpha16-ref1nd-unsigned.hap` | reF1nd `1.15.0-alpha.16-reF1nd.1` | ✅ |
| `HarmonyOS-sing-box-1.0.1-alpha16-official-unsigned.hap` | 官方 `1.15.0-alpha.16` | ❌ |

签名方式见 [BUILD.md](BUILD.md#6-签名)。内核静态库与上一版相同，可直接用 v1.0.0-alpha16 里的 `libsbbridge-alpha16*.a`。
