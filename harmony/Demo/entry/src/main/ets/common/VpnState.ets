import { fileIo as fs } from '@kit.CoreFileKit';

/**
 * VPN 扩展 <-> 界面进程之间的状态通道。
 *
 * 背景：VPN 扩展跑在独立进程里，界面进程看不到它的 Go 内核状态；
 * 原来只能靠解析 vpn-test.log 猜，扩展被系统回收时界面完全无感（开关还亮着、其实已经断网）。
 * 现在扩展每 2 秒写一次 vpn-state.json（心跳），界面据此：
 *   1. App 重新打开时还原「VPN 已开」状态（不再误显示未启动）；
 *   2. 心跳超时 -> 判定扩展已死 -> 自动 stop/start 重连；
 *   3. 内核启动失败 -> 及时收掉空转的 VPN，避免整机断网。
 */

export const VPN_STATE_FILE: string = 'vpn-state.json';
export const VPN_DESIRED_FILE: string = 'vpn-desired.json';
export const UI_BG_FILE: string = 'ui-bg';

export const VPN_PHASE_STARTING: string = 'starting';
export const VPN_PHASE_RUNNING: string = 'running';
export const VPN_PHASE_FAILED: string = 'failed';
export const VPN_PHASE_STOPPED: string = 'stopped';

export interface VpnStateInfo {
  ts: number;
  since: number;
  phase: string;
  kernel: number;
  restarts: number;
  msg: string;
  /** 扩展进程自增的会话号：界面据此区分「同一个扩展的新会话」与「新拉起的扩展」 */
  session?: number;
  /** 扩展侧自愈次数（内核挂死/退出被扩展自己拉回来的次数），单调递增，界面按增量展示 */
  selfHeals?: number;
}

function exists(path: string): boolean {
  try {
    return fs.accessSync(path);
  } catch (e) {
    return false;
  }
}

/** 先写临时文件再 rename，避免界面读到写了一半的 JSON */
export function writeTextAtomic(path: string, text: string): void {
  const tmp: string = path + '.tmp';
  const file = fs.openSync(tmp, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(file.fd, text);
  } finally {
    fs.closeSync(file);
  }
  try {
    fs.renameSync(tmp, path);
  } catch (e) {
    // 个别文件系统不允许 rename 覆盖，退回「删除后重命名」
    try {
      fs.unlinkSync(path);
    } catch (e2) {
      // 目标不存在
    }
    fs.renameSync(tmp, path);
  }
}

export function writeVpnState(dir: string, phase: string, kernel: number, restarts: number,
  since: number, msg: string, session: number = 0, selfHeals: number = 0): void {
  const info: VpnStateInfo = {
    ts: Date.now(),
    since: since,
    phase: phase,
    kernel: kernel,
    restarts: restarts,
    msg: msg,
    session: session,
    selfHeals: selfHeals
  };
  // 心跳每 2 秒写一次，但仍走原子写：
  // 「TRUNC 后 WRITE」之间存在文件长度为 0 的窗口，界面恰好落在窗口里就会读到空文件。
  // restoreVpnState 是单次读、没有容错，会把「其实连着」显示成未连接。
  // 心跳只有约 110 字节，rename 的元数据开销可以接受。
  writeTextAtomic(dir + '/' + VPN_STATE_FILE, JSON.stringify(info));
}

export function readVpnState(dir: string): VpnStateInfo | null {
  try {
    const raw: string = fs.readTextSync(dir + '/' + VPN_STATE_FILE);
    if (raw.length === 0) {
      return null;
    }
    const obj: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
    const phase: string = obj['phase'] === undefined ? '' : obj['phase'].toString();
    if (phase.length === 0) {
      return null;
    }
    const info: VpnStateInfo = {
      ts: obj['ts'] === undefined ? 0 : Number(obj['ts']),
      since: obj['since'] === undefined ? 0 : Number(obj['since']),
      phase: phase,
      kernel: obj['kernel'] === undefined ? 0 : Number(obj['kernel']),
      restarts: obj['restarts'] === undefined ? 0 : Number(obj['restarts']),
      msg: obj['msg'] === undefined ? '' : obj['msg'].toString(),
      session: obj['session'] === undefined ? 0 : Number(obj['session']),
      selfHeals: obj['selfHeals'] === undefined ? 0 : Number(obj['selfHeals'])
    };
    return info;
  } catch (e) {
    return null;
  }
}

/** 用户期望的 VPN 开关状态：进程被杀后也要能自动恢复 */
export function writeVpnDesired(filesDir: string, on: boolean): void {
  try {
    // 带上写入时间：看门狗据此判断「用户是不是刚刚才开 VPN」，
    // 避免它刚注册就被系统立即调度时，把还没写出第一份心跳的新扩展误判成已死而重复拉起。
    writeTextAtomic(filesDir + '/' + VPN_DESIRED_FILE,
      on ? '{"on":true,"ts":' + Date.now() + '}' : '{"on":false}');
  } catch (e) {
    // 记不住也不影响本次运行
  }
}

export function isVpnDesired(filesDir: string): boolean {
  try {
    const raw: string = fs.readTextSync(filesDir + '/' + VPN_DESIRED_FILE);
    return raw.indexOf('true') >= 0;
  } catch (e) {
    return false;
  }
}

/** 读取「用户最后一次把 VPN 置为开」的时间（毫秒）；旧格式/读不到返回 0 */
export function vpnDesiredAt(filesDir: string): number {
  try {
    const raw: string = fs.readTextSync(filesDir + '/' + VPN_DESIRED_FILE);
    const obj: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
    const ts: Object | undefined = obj['ts'];
    if (ts === undefined || ts === null) {
      return 0;
    }
    const n: number = Number(ts);
    return Number.isFinite(n) && n > 0 ? n : 0;
  } catch (e) {
    return 0;
  }
}

/** 界面在后台时标记一下，扩展据此把 1s/3s 的统计刷新降频，减少后台耗电与被系统清理的概率 */
export function setUiBackground(filesDir: string, background: boolean): void {
  AppStorage.setOrCreate('appUiForeground', !background);
  const path: string = filesDir + '/' + UI_BG_FILE;
  try {
    if (background) {
      // 每次都刷新时间戳：界面进程若被系统杀死来不及清标记，读侧可据此判定标记是否过期
      writeTextAtomic(path, String(Date.now()));
    } else if (exists(path)) {
      fs.unlinkSync(path);
    }
  } catch (e) {
    // 忽略
  }
}

export function isUiBackground(filesDir: string): boolean {
  // 标记由 onBackground 写入、onForeground 删除；界面存活时每 5 分钟续一次。
  // 界面进程被系统回收时来不及删标记 —— 这种场景恰恰应该继续按「后台」降频，
  // 否则扩展会误以为用户在前台，恢复 1 秒一次的统计请求白白耗电。
  // 旧实现带了 2 小时 TTL：界面进程被杀、没人续写后 TTL 到期自动失效 → 后台降频整个没了。
  // 用户重新打开 App 时 onForeground 会清标记，不需要 TTL 兜底。
  return exists(filesDir + '/' + UI_BG_FILE);
}
