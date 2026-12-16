/**
 * 响应式断点系统 —— 鸿蒙 7.0 多设备适配基础。
 *
 * 为什么需要它：应用在 module.json5 里声明了 `tablet` 设备类型，但整个工程
 * 没有任何断点/窗口尺寸监听代码，平板和折叠屏上只会把手机布局等比放大。
 *
 * 断点划分（与 HarmonyOS Design 的 sm/md/lg 三档对齐，单位 vp）：
 *   sm  : 宽度 < 600vp    手机竖屏
 *   md  : 600 ~ 840vp     折叠屏展开、手机横屏、小平板竖屏
 *   lg  : >= 840vp        平板横屏、2in1、折叠屏完全展开
 *
 * 为什么监听 windowSizeChange 而不用 mediaquery：
 *   mediaquery 要写 `(width >= 600vp)` 这种条件字符串，写错不报错、只是永不
 *   触发；windowSizeChange 给真实像素尺寸，转换后直接比较，出错在类型层面暴露。
 *   折叠屏展开/折叠也会触发 windowSizeChange，正是需要的时机。
 *
 * 【单位陷阱】Size.width 是 **px**（见 @ohos.window.d.ts 的 Size 注释），
 * 必须转 vp 再比较，否则高 DPI 屏上判断全错。
 *
 * 【API 选择】不用全局 px2vp（已废弃），改用 UIContext.px2vp；
 * getLastWindow 返回 Promise，必须 await。
 */
import { window, display } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';

/** 断点枚举。命名带 Bp 前缀，避免与 SDK/其它文件同名声明冲突。 */
export enum BpSize {
  /** < 600vp：手机竖屏 */
  SM = 'sm',
  /** 600 ~ 840vp：折叠屏展开、手机横屏 */
  MD = 'md',
  /** >= 840vp：平板、2in1、折叠屏完全展开 */
  LG = 'lg',
}

/** 断点阈值（vp） */
export const BP_MD_MIN: number = 600;
export const BP_LG_MIN: number = 840;

/** 由宽度（vp）算出断点 */
export function breakpointOf(widthVp: number): BpSize {
  if (widthVp >= BP_LG_MIN) {
    return BpSize.LG;
  }
  if (widthVp >= BP_MD_MIN) {
    return BpSize.MD;
  }
  return BpSize.SM;
}

/**
 * 断点监听器。
 *
 * 用法（在 @Entry 组件的 aboutToAppear 里）：
 *   this.bp = new BreakpointWatcher(getContext(this), (bp: BpSize, w: number) => {
 *     this.bpSize = bp;
 *     this.windowWidthVp = w;
 *   });
 *   this.bp.start();
 * 在 aboutToDisappear 里：this.bp.stop();
 */
export class BreakpointWatcher {
  private win: window.Window | undefined = undefined;
  private listener: ((size: window.Size) => void) | undefined = undefined;
  private onChange: (bp: BpSize, widthVp: number) => void;
  private ctx: Context;
  private lastBp: BpSize = BpSize.SM;
  private lastWidth: number = -1;
  private disposed: boolean = false;

  constructor(ctx: Context, onChange: (bp: BpSize, widthVp: number) => void) {
    this.ctx = ctx;
    this.onChange = onChange;
  }

  /** 取当前主窗口并开始监听。失败时静默降级为 SM（不影响主流程）。 */
  async start(): Promise<void> {
    let w: window.Window;
    try {
      w = await window.getLastWindow(this.ctx);
    } catch (e) {
      // 拿不到窗口（极少见）：保持默认 SM，不抛给调用方
      const err = e as BusinessError;
      console.warn(`[bp] getLastWindow 失败: ${err.code} ${err.message}`);
      return;
    }
    if (this.disposed) {
      return;
    }
    this.win = w;
    this.listener = (size: window.Size): void => {
      this.handle(size);
    };
    try {
      w.on('windowSizeChange', this.listener);
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`[bp] on(windowSizeChange) 失败: ${err.code} ${err.message}`);
      return;
    }
    // 立即用当前窗口尺寸初始化一次，避免首帧用错断点
    try {
      const props: window.WindowProperties = w.getWindowProperties();
      this.handle({ width: props.windowRect.width, height: props.windowRect.height } as window.Size);
    } catch (e) {
      // 拿不到属性就等第一次 windowSizeChange
    }
  }

  stop(): void {
    this.disposed = true;
    const w: window.Window | undefined = this.win;
    if (w !== undefined && w !== null && this.listener !== undefined) {
      try {
        w.off('windowSizeChange', this.listener);
      } catch (e) {
        // 已注销或窗口已销毁，忽略
      }
    }
    this.listener = undefined;
    this.win = undefined;
  }

  private handle(size: window.Size): void {
    // Size.width 单位是 px，必须转 vp（用 UIContext.px2vp，全局 px2vp 已废弃）
    let widthVp: number = 0;
    try {
      widthVp = this.win !== undefined && this.win !== null
        ? this.win.getUIContext().px2vp(size.width) : 0;
    } catch (e) {
      return;
    }
    if (widthVp <= 0) {
      return;
    }
    const bp: BpSize = breakpointOf(widthVp);
    // 只有断点或宽度真的变了才回调，避免每帧重渲染
    if (bp === this.lastBp && Math.abs(widthVp - this.lastWidth) < 1) {
      return;
    }
    this.lastBp = bp;
    this.lastWidth = widthVp;
    this.onChange(bp, widthVp);
  }

  /** 当前断点（未启动时为 SM） */
  current(): BpSize {
    return this.lastBp;
  }
}

/** 屏幕物理宽度（vp），用于静态计算栅格列数等 */
export function screenWidthVp(): number {
  try {
    const d: display.Display = display.getDefaultDisplaySync();
    // 用 densityPixels 手动换算，避免依赖已废弃的全局 px2vp
    const density: number = d.densityPixels;
    return density > 0 ? d.width / density : 360;
  } catch (e) {
    return 360;
  }
}
