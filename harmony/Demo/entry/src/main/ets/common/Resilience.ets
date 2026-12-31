import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { writeAllText } from './AsyncControl';

/**
 * 后台自愈 / 保活 的公共基础设施。
 *
 * 背景（1.0.31 之前的实际缺陷）：
 *   1. 只有界面进程（Index.ets）轮询 vpn-state.json 心跳来发现 VPN 扩展死掉。
 *      界面进程一旦被系统回收，就再没有任何人看护扩展 —— vpn-desired.json 还是 true，
 *      但隧道已经没了，表现为「一直显示已连接、其实全断」且永不自愈。
 *   2. 扩展进程里内核（Go）挂死时 sbState() 仍返回 running，healthCheck() 看不出来。
 *   3. 重连预算散落在两个进程里各写一份，窗口/上限不一致，难以统一压制崩溃环。
 *
 * 设计要点：
 *   - 预算按「来源」拆成独立文件（ui / ext / watchdog），彻底避免三个进程并发写同一文件
 *     造成 lost update（最后写入者覆盖），否则预算会被算少、限制形同虚设。
 *   - 所有写入都返回是否成功；自愈路径使用 strict 模式 —— 写盘失败时视为「不允许重连」，
 *     宁可放弃一次自愈，也不能因为写不进去而让预算永远不增长（那会变成无限重启）。
 */

const DOMAIN: number = 0x0001;
const TAG: string = 'Resilience';

export const WATCHDOG_LOG_FILE: string = 'watchdog.log';
export const SELF_HEAL_LOG_FILE: string = 'vpn-selfheal.log';
export const WATCHDOG_WORK_ID: number = 4101;

/** 默认窗口与上限：10 分钟内最多 5 次自动重连 */
export const DEFAULT_BUDGET_WINDOW_MS: number = 10 * 60 * 1000;
export const DEFAULT_BUDGET_MAX: number = 5;

/** 看门狗延迟任务的循环间隔：系统对循环任务要求至少 2 小时，这里取 2 小时 */
export const WATCHDOG_CYCLE_MS: number = 2 * 60 * 60 * 1000;

/** 每个来源一个独立文件，避免跨进程并发覆盖 */
function budgetFile(source: string): string {
  return 'restart-budget-' + source + '.json';
}

function exists(path: string): boolean {
  try {
    return fs.accessSync(path);
  } catch (e) {
    return false;
  }
}

let resilienceWriteSeq: number = 0;

/** 原子写；返回是否真正落盘（调用方据此决定要不要放行重连） */
function writeAtomic(path: string, text: string): boolean {
  try {
    resilienceWriteSeq++;
    // 唯一临时名 + 备份恢复：旧实现用固定 .tmp，且 rename 失败时先 unlink 旧文件再重试 ——
    // 第二次 rename 再失败就把上一份预算文件删掉了，限额被清零 → 自动重连限制形同虚设。
    const tmp: string = path + '.tmp.' + Date.now().toString() + '.' + resilienceWriteSeq.toString();
    const f = fs.openSync(tmp, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    let writeErr: Error | null = null;
    try {
      // 短写保护：预算文件只剩半截时 readList 会当成空预算 → 重连限额失效。
      // writeAllText 循环写满全部 UTF-8 字节，写不动时抛错，由下方统一返回 false。
      writeAllText(f.fd, text);
    } catch (e) {
      writeErr = e as Error;
    } finally {
      fs.closeSync(f);
    }
    if (writeErr !== null) {
      try { fs.unlinkSync(tmp); } catch (e2) { /* 临时文件可能尚未创建 */ }
      throw writeErr as Error;
    }
    try {
      fs.renameSync(tmp, path);
      return true;
    } catch (e) {
      // 个别文件系统不允许 rename 覆盖：先备份旧文件，再让新文件就位
    }
    const backup: string = path + '.bak.' + Date.now().toString() + '.' + resilienceWriteSeq.toString();
    let backedUp: boolean = false;
    try {
      fs.renameSync(path, backup);
      backedUp = true;
    } catch (e) {
      // 目标不存在
    }
    try {
      fs.renameSync(tmp, path);
    } catch (e) {
      if (backedUp) {
        try { fs.renameSync(backup, path); } catch (e2) { /* 旧内容仍完整保存在 backup */ }
      }
      try { fs.unlinkSync(tmp); } catch (e3) { /* 临时文件可能已被移动 */ }
      throw e as Error;
    }
    if (backedUp) {
      try { fs.unlinkSync(backup); } catch (e) { /* 新文件已就位，备份清理失败不影响结果 */ }
    }
    return true;
  } catch (e) {
    hilog.warn(DOMAIN, TAG, 'write budget failed: %{public}s', JSON.stringify(e));
    return false;
  }
}

function readList(path: string): number[] {
  if (!exists(path)) {
    return [];
  }
  try {
    const raw: string = fs.readTextSync(path);
    if (raw.length === 0) {
      return [];
    }
    const arr: Object[] = JSON.parse(raw) as Object[];
    if (!Array.isArray(arr)) {
      return [];
    }
    const list: number[] = [];
    for (let i = 0; i < arr.length; i++) {
      const n: number = Number(arr[i]);
      if (Number.isFinite(n) && n > 0) {
        list.push(n);
      }
    }
    return list;
  } catch (e) {
    return [];
  }
}

function writeList(path: string, list: number[]): boolean {
  return writeAtomic(path, '[' + list.join(',') + ']');
}

function windowed(list: number[], now: number, windowMs: number): number[] {
  const out: number[] = [];
  for (let i = 0; i < list.length; i++) {
    const age: number = now - list[i];
    if (age < windowMs) {
      out.push(list[i]);
    }
  }
  return out;
}

function budgetFileReadable(path: string): boolean {
  if (!exists(path)) {
    return true;
  }
  try {
    const raw: string = fs.readTextSync(path);
    if (raw.length === 0) {
      return true;
    }
    const parsed: Object = JSON.parse(raw) as Object;
    return Array.isArray(parsed);
  } catch (e) {
    return false;
  }
}

/**
 * 判断还能不能再自动重连一次；返回 true 时已经把这次计入预算。
 * source: 'ui' | 'ext' | 'watchdog'
 * strict: true 时「写盘失败」返回 false（自愈路径必须用严格模式，否则预算永不增长 → 无限重启）
 */
export function consumeRestartBudget(dir: string, source: string,
  windowMs: number = DEFAULT_BUDGET_WINDOW_MS, max: number = DEFAULT_BUDGET_MAX,
  strict: boolean = false): boolean {
  if (dir.length === 0) {
    return true;
  }
  const path: string = dir + '/' + budgetFile(source);
  const now: number = Date.now();
  if (!budgetFileReadable(path)) {
    hilog.warn(DOMAIN, TAG, 'restart budget unreadable, fail closed: %{public}s', path);
    return false;
  }
  const recent: number[] = windowed(readList(path), now, windowMs);
  if (recent.length >= max) {
    // 只回写窗口内的记录，顺手把过期项清掉，避免文件无限增长
    writeList(path, recent);
    return false;
  }
  recent.push(now);
  const ok: boolean = writeList(path, recent);
  if (!ok && strict) {
    // 严格模式：记不下来就不放行，否则计数丢失会让限制彻底失效
    return false;
  }
  return true;
}

/** 只查询不消耗 */
export function restartBudgetLeft(dir: string, source: string,
  windowMs: number = DEFAULT_BUDGET_WINDOW_MS, max: number = DEFAULT_BUDGET_MAX): number {
  if (dir.length === 0) {
    return max;
  }
  const recent: number[] = windowed(readList(dir + '/' + budgetFile(source)), Date.now(), windowMs);
  const left: number = max - recent.length;
  return left > 0 ? left : 0;
}

/** 稳定运行足够久之后清空预算，避免偶发抖动长期累积到上限 */
export function resetRestartBudget(dir: string, source: string): void {
  if (dir.length === 0) {
    return;
  }
  writeList(dir + '/' + budgetFile(source), []);
}

/** 用户主动开关 VPN / 恢复出厂时清空所有来源的预算 */
export function clearAllRestartBudget(dir: string): void {
  if (dir.length === 0) {
    return;
  }
  const sources: string[] = ['ui', 'ext', 'watchdog'];
  for (let i = 0; i < sources.length; i++) {
    try {
      fs.unlinkSync(dir + '/' + budgetFile(sources[i]));
    } catch (e) {
      // 不存在
    }
  }
}

/** 追加一行带时间戳的日志（带 256 KB 上限，超了就截掉前半，避免日志无限增长） */
export function appendResilienceLog(dir: string, file: string, text: string): void {
  if (dir.length === 0) {
    return;
  }
  const path: string = dir + '/' + file;
  try {
    try {
      if (fs.statSync(path).size > 256 * 1024) {
        const raw: string = fs.readTextSync(path);
        const half: string = raw.substring(Math.floor(raw.length / 2));
        const nl: number = half.indexOf('\n');
        const keep: string = nl >= 0 ? half.substring(nl + 1) : half;
        // 截断重写也走 writeAtomic（唯一临时名 + 失败保留旧日志），不再 unlink 旧文件后再 rename
        writeAtomic(path, keep);
      }
    } catch (e) {
      // 文件不存在
    }
    const line: string = '[' + new Date().toISOString() + '] ' + text + '\n';
    const f = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.APPEND);
    try {
      writeAllText(f.fd, line);
    } finally {
      fs.closeSync(f);
    }
  } catch (e) {
    hilog.warn(DOMAIN, TAG, 'append log failed: %{public}s', JSON.stringify(e));
  }
}

/** 看门狗日志（单独文件，方便排障时只看自愈链路） */
export function watchdogLog(dir: string, text: string): void {
  appendResilienceLog(dir, WATCHDOG_LOG_FILE, text);
  hilog.info(DOMAIN, TAG, '%{public}s', text);
}

/** 扩展自愈日志 */
export function selfHealLog(dir: string, text: string): void {
  appendResilienceLog(dir, SELF_HEAL_LOG_FILE, text);
  hilog.info(DOMAIN, TAG, '%{public}s', text);
}
