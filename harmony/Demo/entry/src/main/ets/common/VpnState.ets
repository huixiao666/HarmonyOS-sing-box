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
  since: number, msg: string): void {
  const info: VpnStateInfo = {
    ts: Date.now(),
    since: since,
    phase: phase,
    kernel: kernel,
    restarts: restarts,
    msg: msg
  };
  // 心跳每 2 秒都在写，用原地覆盖（而不是 rename）减少文件元数据操作；
  // 界面侧对「读不出 JSON」有两次容错，偶发的半截读取不会误判掉线。
  const path: string = dir + '/' + VPN_STATE_FILE;
  const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(file.fd, JSON.stringify(info));
  } finally {
    fs.closeSync(file);
  }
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
      msg: obj['msg'] === undefined ? '' : obj['msg'].toString()
    };
    return info;
  } catch (e) {
    return null;
  }
}

/** 用户期望的 VPN 开关状态：进程被杀后也要能自动恢复 */
export function writeVpnDesired(filesDir: string, on: boolean): void {
  try {
    writeTextAtomic(filesDir + '/' + VPN_DESIRED_FILE, on ? '{"on":true}' : '{"on":false}');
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

/** 界面在后台时标记一下，扩展据此把 1s/3s 的统计刷新降频，减少后台耗电与被系统清理的概率 */
export function setUiBackground(filesDir: string, background: boolean): void {
  const path: string = filesDir + '/' + UI_BG_FILE;
  try {
    if (background) {
      if (!exists(path)) {
        writeTextAtomic(path, String(Date.now()));
      }
    } else if (exists(path)) {
      fs.unlinkSync(path);
    }
  } catch (e) {
    // 忽略
  }
}

export function isUiBackground(filesDir: string): boolean {
  return exists(filesDir + '/' + UI_BG_FILE);
}
