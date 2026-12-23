/**
 * 第 33 轮：内核 NAPI 模块懒加载（只用于 :vpn 扩展进程）。
 *
 * 旧实现：VpnExtAbility.ets 顶部静态 import 两个内核模块，ArkTS 模块图在扩展启动时
 * 就把 libentry.so（约 73 MB）和 libkernel_official.so（约 70 MB）一起 dlopen 进 :vpn 进程 ——
 * 无论当前选中的是哪个内核，:vpn 进程都同时映射两套内核库。
 * 真机实测 :vpn 进程 .so PSS 达 72~76 MB（占整个进程 PSS 六成以上），后台多应用、系统内存紧张时
 * 最先被 LowMemoryKill 挑中；被杀后界面自动重连，2 分钟连杀 4 次便进入冷却（VPN 表现为「关闭」）。
 *
 * 现在扩展进程按「当前选中的内核」异步动态 import()，只 dlopen 真正要用的那一套；
 * TailscaleClient.call 里对 libentry.so 的引用同样改为用到时才动态 import。
 * UI 进程（pages/Index.ets）仍保持静态 import：本轮被 LowMemoryKill 的只有 :vpn 进程，
 * 而 UI 主线程同步加载内核库所需的 loadNativeModule 全局接口在轻量 linter 的 SDK 声明里缺失，
 * 为避免把风险引入 UI 进程，暂不改动。
 */
import { KernelApi, KERNEL_OFFICIAL } from './KernelConfig';

/** reF1nd 内核（默认）的模块文件名 */
export const KERNEL_LIB_NATIVE: string = 'libentry.so';
/** 官方内核的模块文件名 */
export const KERNEL_LIB_OFFICIAL: string = 'libkernel_official.so';

/** 内核名 → 模块文件名（只认 official，其余按 reF1nd 处理，与 getActiveKernel 的收敛规则一致） */
export function kernelLibName(kernel: string): string {
  return kernel === KERNEL_OFFICIAL ? KERNEL_LIB_OFFICIAL : KERNEL_LIB_NATIVE;
}

/** 已加载的内核模块缓存（key 为内核名） */
const loadedKernelApis: Map<string, KernelApi> = new Map<string, KernelApi>();

/** 查已加载的内核模块；未加载返回 null（不触发加载） */
export function cachedKernelApi(kernel: string): KernelApi | null {
  const hit: KernelApi | undefined = loadedKernelApis.get(kernel);
  return hit === undefined ? null : hit;
}

/**
 * 异步动态 import 当前内核的 NAPI 模块（VpnExtAbility 的 :vpn 进程用）。
 * 返回的是模块的默认导出（exports 对象，形状即 KernelApi）。
 * 常量字符串的动态 import 会被编译进依赖树（无需 runtimeOnly 配置），运行时只 dlopen 被选中的 .so。
 */
export async function loadKernelApi(kernel: string): Promise<KernelApi> {
  const hit: KernelApi | undefined = loadedKernelApis.get(kernel);
  if (hit !== undefined) {
    return hit;
  }
  let ns: ESObject;
  if (kernel === KERNEL_OFFICIAL) {
    ns = await import('libkernel_official.so');
  } else {
    ns = await import('libentry.so');
  }
  const api: KernelApi = ns.default as KernelApi;
  loadedKernelApis.set(kernel, api);
  return api;
}