export const sbStart: (configJson: string) => string;
export const sbStop: () => string;
export const sbIsRunning: () => number;
export const sbState: () => number;
export const sbLastLog: () => string;
export const sbLastError: () => string;
export const sbSetLogDir: (dir: string) => string;
export const sbReadLog: () => string;
export const sbProbeTun: (fd: number) => string;
export const sbCaptureNet: () => number;
export const sbBindSocket: (fd: number) => number;
export const sbStats: () => string;
export const sbVersion: () => string;
export const sbTunnels: () => string;
/** 内存详情：TSV，先是 total/free/avail/cached/reclaim/swapTotal/swapFree/zram（kB），
 *  然后是 proc\t<rssKB>\t<pid>\t<name> 的进程排行 */
export const sbMemTop: () => string;
export const sbRecaptureNet: () => string;
