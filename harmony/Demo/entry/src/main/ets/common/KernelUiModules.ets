import { KernelApi } from './KernelConfig';
import { kernelLibName } from './KernelModules';

/**
 * UI 进程的内核模块按需加载（第 37 轮，存活优先）。
 *
 * 旧实现 pages/Index.ets 顶部静态 import 两套内核 .so：UI 进程一启动就把
 * libentry.so + libkernel_official.so 都映射/初始化（真机空载 RSS 约 141 MB、
 * PSS 约 80 MB、Swap 约 77 MB），既放大 LowMemoryKill 风险，也拖慢冷启动。
 * loadNativeModule 是官方提供的 UI 主线程同步按需加载接口，只在真正调用本地内核
 * （本机代理、WARP 工具、核心页/版本查询）时加载当前选中的那一套。
 */
const uiLoadedKernelApis: Map<string, KernelApi> = new Map<string, KernelApi>();

/** 查已加载的内核模块；未加载返回 null（不触发加载） */
export function cachedUiKernelApi(kernel: string): KernelApi | null {
  const hit: KernelApi | undefined = uiLoadedKernelApis.get(kernel);
  return hit === undefined ? null : hit;
}

/** 同步按需加载当前内核；仅可在 UI 主线程调用（loadNativeModule 的平台约束） */
export function loadUiKernelApi(kernel: string): KernelApi {
  const hit: KernelApi | undefined = uiLoadedKernelApis.get(kernel);
  if (hit !== undefined) {
    return hit;
  }
  const name: string = kernelLibName(kernel);
  const loaded: ESObject = loadNativeModule(name) as ESObject;
  let api: KernelApi | null = null;
  if (loaded !== undefined && loaded !== null) {
    const direct: KernelApi = loaded as KernelApi;
    if (typeof direct.sbStart === 'function') {
      api = direct;
    } else {
      // 兼容返回模块命名空间（带 default）的运行时版本
      const fallback: ESObject = loaded.default;
      if (fallback !== undefined && fallback !== null) {
        const inner: KernelApi = fallback as KernelApi;
        if (typeof inner.sbStart === 'function') {
          api = inner;
        }
      }
    }
  }
  if (api === null) {
    throw new Error('内核模块加载失败：' + name);
  }
  uiLoadedKernelApis.set(kernel, api);
  return api;
}
