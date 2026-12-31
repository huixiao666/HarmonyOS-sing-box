import { fileIo as fs } from '@kit.CoreFileKit';
import { writeAllText } from './AsyncControl';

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

let atomicWriteSeq: number = 0;

/** 先写临时文件再 rename，避免界面读到写了一半的 JSON */
export function writeTextAtomic(path: string, text: string): void {
  atomicWriteSeq++;
  // 唯一临时名：避免同一路径的先后写入共用同一个 .tmp 互相截断
  const tmp: string = path + '.tmp.' + Date.now().toString() + '.' + atomicWriteSeq.toString();
  const file = fs.openSync(tmp, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  let writeErr: Error | null = null;
  try {
    // 短写保护：心跳/期望状态/配置若只写出一部分，rename 后读侧会拿到截断 JSON。
    writeAllText(file.fd, text);
  } catch (e) {
    writeErr = e as Error;
  } finally {
    fs.closeSync(file);
  }
  if (writeErr !== null) {
    // 写失败：清掉半截临时文件，目标文件保持原样
    try {
      fs.unlinkSync(tmp);
    } catch (e2) {
      // 临时文件可能尚未创建成功
    }
    throw writeErr as Error;
  }
  try {
    fs.renameSync(tmp, path);
    return;
  } catch (e) {
    // 个别文件系统不允许 rename 覆盖：退回「先备份旧文件，新文件再就位」。
    // 旧实现先 unlink 旧文件再 rename，第二次 rename 失败时旧内容永久丢失
    // （ui-settings / 配置 / delay-res 等全部走这里）；现在任一步失败都会把备份恢复回原路径，
    // 恢复也失败时旧内容仍完整保存在 backup，不在异常路径上删除它。
  }
  const backup: string = path + '.bak.' + Date.now().toString() + '.' + atomicWriteSeq.toString();
  let backedUp: boolean = false;
  try {
    fs.renameSync(path, backup);
    backedUp = true;
  } catch (e) {
    // 目标不存在：没有旧文件需要备份
  }
  try {
    fs.renameSync(tmp, path);
  } catch (e) {
    if (backedUp) {
      try {
        fs.renameSync(backup, path);
      } catch (e2) {
        // 恢复失败：旧内容仍完整保存在 backup
      }
    }
    try {
      fs.unlinkSync(tmp);
    } catch (e3) {
      // 临时文件可能已被移动
    }
    const err: Error = e as Error;
    throw err;
  }
  if (backedUp) {
    try {
      fs.unlinkSync(backup);
    } catch (e) {
      // 新文件已就位，备份清理失败不影响结果
    }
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
export function writeVpnDesired(filesDir: string, on: boolean): boolean {
  const path: string = filesDir + '/' + VPN_DESIRED_FILE;
  const payload: string = on ? '{"on":true,"ts":' + Date.now() + '}' : '{"on":false}';
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      // 带上写入时间：看门狗据此判断「用户是不是刚刚才开 VPN」，
      // 避免它刚注册就被系统立即调度时，把还没写出第一份心跳的新扩展误判成已死而重复拉起。
      writeTextAtomic(path, payload);
      return true;
    } catch (e) {
      // 重试一次；仍失败由下方兜底/返回 false
    }
  }
  if (!on) {
    try {
      fs.unlinkSync(path);
      return true;
    } catch (e) {
      // 文件可能本就不存在或无法删除
    }
  }
  return false;
}

export function isVpnDesired(filesDir: string): boolean {
  try {
    const raw: string = fs.readTextSync(filesDir + '/' + VPN_DESIRED_FILE);
    if (raw.length === 0) {
      return false;
    }
    // 旧实现是 raw.indexOf('true') >= 0：文件里任何一个 true 都算「用户想要 VPN」。
    // 将来若在 JSON 里加别的布尔字段（例如 "auto":true 表示上次是自动恢复的），
    // 用户明明点了停止（"on":false，"auto":true），这里仍会返回 true →
    // restoreVpnState 会把 VPN 又拉起来。改成严格解析 on 字段。
    try {
      const obj: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
      const on: Object | undefined = obj['on'];
      if (on === undefined || on === null) {
        return false;
      }
      // 兼容写成字符串 "true" 的历史格式
      return on.toString() === 'true';
    } catch (e) {
      // 半截文件/非 JSON：按「没有期望」处理，宁可让用户手动开，也不要误连
      return false;
    }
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

/** 原子写中断遗留的临时/备份文件名：<原名>.tmp.<ts>[.<seq>] 或 <原名>.bak.<ts>[.<seq>] */
const STALE_TEMP_PATTERN: RegExp = /\.(?:tmp|bak)\.([0-9]+)(?:\.[0-9]+)?$/;

/**
 * 回收超过 maxAgeMs 的原子写遗留临时/备份文件。
 * 只删除文件名带数值时间戳且确已过期的 .tmp./.bak. 后缀文件：
 * 正常配置、用户文件、名字里带字母或时间戳很新的文件一律不动；任何单文件失败都被忽略。
 */
function cleanupStaleTempFilesIn(directory: string, maxAgeMs: number, now: number): number {
  let removed: number = 0;
  let names: string[] = [];
  try {
    names = fs.listFileSync(directory);
  } catch (e) {
    return 0;
  }
  for (let i = 0; i < names.length; i++) {
    const name: string = names[i];
    const m: RegExpExecArray | null = STALE_TEMP_PATTERN.exec(name);
    if (m === null) {
      continue;
    }
    const ts: number = Number(m[1]);
    if (!Number.isFinite(ts) || ts <= 0 || now - ts <= maxAgeMs) {
      continue;
    }
    try {
      fs.unlinkSync(directory + '/' + name);
      removed++;
    } catch (e) {
      // 单个临时文件清理失败不影响其他文件
    }
  }
  return removed;
}

/**
 * 回收 filesDir 根目录及其 providers 子目录里过期的原子写遗留临时/备份文件。
 * 先扫根目录再扫 providers（目录不存在时内部直接返回 0），返回两处合计删除数量。
 */
export function cleanupStaleTempFiles(directory: string, maxAgeMs: number = 86400000, now: number = Date.now()): number {
  if (directory.length === 0) {
    return 0;
  }
  let removed: number = cleanupStaleTempFilesIn(directory, maxAgeMs, now);
  removed += cleanupStaleTempFilesIn(directory + '/providers', maxAgeMs, now);
  return removed;
}
