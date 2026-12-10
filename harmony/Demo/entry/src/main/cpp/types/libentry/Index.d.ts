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
/** 启动 WARP 匿名注册（异步）。返回 "" 表示已启动，否则是错误文本 */
export const sbWarpGenerateMasque: () => string;
export const sbWarpGenerate: () => string;
/** 启动端点探测（异步）。参数是 JSON：private_key/peer_public_key/reserved/endpoints/timeout_ms/concurrency */
export const sbWarpProbe: (materialJson: string) => string;
/** 轮询 WARP 状态：{"state":0..3,"kind":"generate|probe","error":"","identity":{...},"results":[...]} */
export const sbWarpPoll: () => string;
/** 复位 WARP 状态（非进行中时生效） */
export const sbWarpReset: () => string;
