# 回复模板：鸿蒙 PC 打开闪退

> 用途：回复 issue / 评论里关于「鸿蒙电脑打开就闪退」的问题。直接用下面这段即可。

---

**已定位，不是不修，是当前鸿蒙 PC 系统的限制。**

现象是「桌面闪一下、进程消失」，日志里是：

```
PROCESS_KILL ... reason=Cpp Crash
exit with signal:11        # SIGSEGV
```

排查过程做了 7 组隔离实验（用一个 302 字节的最小 Go 程序排除业务代码），最终卡在两处**系统行为**上：

1. **进程内加载 Go 库**：musl 的 `dlopen` 拒绝模块里的 initial-exec TLS 重定位，
   报错原文是 `initial-exec TLS resolves to dynamic definition`；
   我们现有为手机写的补丁（把重定位抹掉）在 PC 上会导致 `SEGV_MAPERR`——手机能跑是因为那个槽位在手机版 musl 上恰好不被读取。

2. **改成独立进程**：应用私有目录（`files`、`cache`、`bundle/libs`）全部是 `noexec` 挂载，
   `execve` 一律返回 `EACCES`；只有 `/system/bin/sh` 这类系统目录能执行。

所以这两条路都得等系统侧放开，App 自己绕不过去。

**当前计划**：下一版本对 2in1 做降级处理 —— 不加载内核，界面正常打开并给出说明，先把「闪退」消掉。手机、平板不受影响。

完整证据（含每一条报错原文、7 组实验的对照表、复测方法）：
<https://github.com/huixiao666/HarmonyOS-sing-box/blob/main/docs/HARMONYOS-PC-KERNEL.md>

如果系统更新后想确认是否修复，装这个最小探针包看一眼页面就行，不需要改代码（文档末尾有步骤）。
