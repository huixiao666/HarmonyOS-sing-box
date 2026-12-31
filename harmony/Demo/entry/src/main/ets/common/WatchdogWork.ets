import { workScheduler } from '@kit.BackgroundTasksKit';
import { watchdogLog, WATCHDOG_WORK_ID, WATCHDOG_CYCLE_MS } from './Resilience';

/**
 * 看门狗延迟任务的注册/注销。
 *
 * 单独一个文件，只给主进程（UIAbility / 页面）引用：
 * @ohos.net.vpnExtension 文档明确说明 VpnExtensionAbility 里不能引用一批系统模块，
 * 一旦被间接 import 进来，扩展进程可能在加载阶段异常退出。
 * 因此 VPN 扩展只依赖 Resilience.ets（纯文件 IO），不碰这里的 workScheduler。
 *
 * 看门狗本身由 WatchdogExtensionAbility 实现（见 ets/watchdog/WatchdogExtension.ets）：
 * 界面进程被回收后，系统仍会按周期唤醒它检查隧道并在必要时重新拉起 VPN 扩展。
 */

/** 扩展 ability 名，注册与注销必须完全一致，否则 stopWork 会因校验失败而删不掉任务 */
const WATCHDOG_ABILITY: string = 'WatchdogExtension';

/**
 * 链式快速任务 ID（第 31 轮新增）。
 *
 * 循环任务被系统强制要求间隔 ≥ 2 小时：界面进程在后台被系统回收后，
 * 若 VPN 扩展随后也死掉，最多要等 2 小时才会被看门狗重新拉起 ——
 * 表现为「VPN 关了，切回 App 才自动恢复」。
 *
 * 链式任务由 WatchdogExtension 在每次 tick 结束后自调度：一次性任务、间隔按状态
 * 取 1～120 分钟（第 37 轮存活优先：重启确认 1 分钟、grace 2 分钟、健康 10 分钟等）。
 * 必须诚实记录真机实测：WorkScheduler 在系统省电策略下仍可能把一次性任务拖到约 2 小时
 * （watchdog.log 中 4102 只有相隔 2 小时的两次 tick）。因此减少依赖它做分钟级恢复：
 * 主路径是「UI 长时任务保活 + 扩展内每 2 秒自愈/心跳」，看门狗只做界面进程也没了的最后兜底。
 */
export const WATCHDOG_CHAIN_WORK_ID: number = 4102;

/** 注册看门狗时立即播种链式任务的延迟（存活优先：首次 2 分钟就确认，而不是等 10 分钟） */
export const WATCHDOG_CHAIN_SEED_MS: number = 2 * 60 * 1000;

/**
 * 周期兜底任务的首次执行延迟：旧实现不设 earliestStartTime（默认 0），注册后系统立刻
 * 触发一次 4101，它在 grace 分类下把链式任务改排成 30 分钟（真机 watchdog.log
 * 07:43:47 实测），首次快速确认被白白吞掉。延后 10 分钟既避免抢跑，又保留周期兜底。
 */
const WATCHDOG_BACKUP_FIRST_DELAY_MS: number = 10 * 60 * 1000;

/**
 * 构造看门狗 WorkInfo。
 * 注册与注销复用同一份构造：系统对 startWork / stopWork 都做 WorkInfo 校验，
 * 字段（尤其 isRepeat / repeatCycleTime / parameters）不一致时 stopWork 会报 9700004。
 */
function buildWorkInfo(dir: string, bundleName: string): workScheduler.WorkInfo {
  return {
    workId: WATCHDOG_WORK_ID,
    bundleName: bundleName,
    abilityName: WATCHDOG_ABILITY,
    // 系统重启后仍然保留，这样开机后也能兜底一次
    isPersisted: true,
    // 至少给一个触发条件；ANY 表示不挑网络类型
    networkType: workScheduler.NetworkType.NETWORK_TYPE_ANY,
    isRepeat: true,
    // 系统约束：循环任务间隔至少 2 小时
    repeatCycleTime: WATCHDOG_CYCLE_MS,
    // 首次触发延后，避免注册瞬间的周期 tick 抢走链式快速任务的节奏
    earliestStartTime: WATCHDOG_BACKUP_FIRST_DELAY_MS,
    // 带上目录，扩展侧不必再猜路径
    parameters: {
      'filesDir': dir
    }
  };
}

/**
 * 构造链式快速任务的 WorkInfo（一次性 + 延迟 earliestStartTime 毫秒后触发）。
 *
 * 注意（第 34 轮真机修复）：SDK 文档定义 earliestStartTime 是
 * 「Interval between the initial execution time and the request time for a task, in milliseconds」，
 * 即**相对请求时刻的延迟毫秒数**，不是绝对时间戳。旧实现传 Date.now() + intervalMs（约 1.8e12 ms），
 * 系统把它当成 57 年后的延迟，链式任务注册成功却永远不触发 —— 真机 watchdog.log 里
 * 只有 seeded/scheduled 记录、没有任何 workId=4102 的 tick。这里统一只传相对延迟。
 */
export function buildChainWorkInfo(dir: string, bundleName: string, earliestStartTime: number): workScheduler.WorkInfo {
  return {
    workId: WATCHDOG_CHAIN_WORK_ID,
    bundleName: bundleName,
    abilityName: WATCHDOG_ABILITY,
    isPersisted: true,
    networkType: workScheduler.NetworkType.NETWORK_TYPE_ANY,
    isRepeat: false,
    earliestStartTime: earliestStartTime,
    parameters: {
      'filesDir': dir
    }
  };
}

/** 取消链式快速任务。失败只记日志：链式任务在下次 tick 看到 desired=off 时会自行终止。 */
export function stopChainWork(dir: string, bundleName: string): void {
  if (dir.length === 0 || bundleName.length === 0) {
    return;
  }
  try {
    workScheduler.stopWork(buildChainWorkInfo(dir, bundleName, 0), true);
    watchdogLog(dir, 'watchdog chain work stopped');
  } catch (e) {
    watchdogLog(dir, 'watchdog chain work stop failed: ' + JSON.stringify(e));
  }
}

/** 注册（幂等）。任何失败都只记日志：看门狗是兜底能力，不能影响 VPN 启停。 */
export function registerWatchdog(dir: string, bundleName: string): boolean {
  if (dir.length === 0 || bundleName.length === 0) {
    return false;
  }
  // 只有周期任务真正 startWork 成功才算注册成功；旧实现 catch 后仍 return true，
  // 调用方把 watchdogRegistered/watchdogOn 永久置 true，后续 syncWatchdog 直接早退，
  // 看门狗实际没挂上，UI 进程被回收后 VPN 扩展死亡无人拉起。
  let mainOk: boolean = false;
  try {
    const work: workScheduler.WorkInfo = buildWorkInfo(dir, bundleName);
    // 先清掉可能残留的同 ID 任务，否则重复 startWork 会报 9700004
    try {
      workScheduler.stopWork(work, true);
    } catch (e) {
      // 没有旧任务
    }
    workScheduler.startWork(work);
    mainOk = true;
    watchdogLog(dir, 'watchdog registered, cycle=' + WATCHDOG_CYCLE_MS + 'ms');
  } catch (e) {
    watchdogLog(dir, 'watchdog register failed: ' + JSON.stringify(e));
  }
  // 循环任务的首个触发时点由系统决定，可能很久之后才来；链式任务必须在这里就播种，
  // 否则「注册成功但还没 tick 过」的窗口里界面进程被回收后，VPN 死了没人管。
  try {
    try {
      workScheduler.stopWork(buildChainWorkInfo(dir, bundleName, 0), true);
    } catch (e) {
      // 没有旧链式任务或校验失败，均可忽略
    }
    // 只传相对延迟（不是 Date.now() + 延迟）：SDK 里 earliestStartTime 是相对请求时刻的毫秒数
    workScheduler.startWork(buildChainWorkInfo(dir, bundleName, WATCHDOG_CHAIN_SEED_MS));
    watchdogLog(dir, 'watchdog chain seeded, next=' + WATCHDOG_CHAIN_SEED_MS + 'ms');
    // 把系统侧当前登记的任务 ID 落盘：排障时能直接区分「没注册上」和「注册上但系统没调度」
    try {
      workScheduler.obtainAllWorks().then((works: workScheduler.WorkInfo[]) => {
        const ids: string[] = [];
        for (let i = 0; i < works.length; i++) {
          ids.push(String(works[i].workId));
        }
        watchdogLog(dir, 'watchdog works in system: [' + ids.join(',') + ']');
      }).catch((e: Object) => {
        watchdogLog(dir, 'watchdog obtainAllWorks failed: ' + JSON.stringify(e));
      });
    } catch (e) {
      watchdogLog(dir, 'watchdog obtainAllWorks exception: ' + (e as Error).message);
    }
    // 周期任务或链式任务任一步失败都返回 false，让调用方下次可以重试注册
    return mainOk;
  } catch (e) {
    watchdogLog(dir, 'watchdog chain seed failed: ' + JSON.stringify(e));
    return false;
  }
}

/** 核对系统里周期与链式看门狗任务是否都还在；查询失败由调用方决定是否重试 */
export function verifyWatchdogWork(): Promise<boolean> {
  return workScheduler.obtainAllWorks().then((works: workScheduler.WorkInfo[]): boolean => {
    let main: boolean = false;
    let chain: boolean = false;
    for (let i = 0; i < works.length; i++) {
      const id: number = works[i].workId;
      if (id === WATCHDOG_WORK_ID) {
        main = true;
      }
      if (id === WATCHDOG_CHAIN_WORK_ID) {
        chain = true;
      }
    }
    return main && chain;
  });
}

/** 用户主动关闭 VPN 时注销看门狗，避免它又把 VPN 拉起来（循环任务与链式任务一起停） */
export function unregisterWatchdog(dir: string, bundleName: string): void {
  if (dir.length === 0 || bundleName.length === 0) {
    return;
  }
  try {
    workScheduler.stopWork(buildWorkInfo(dir, bundleName), true);
    watchdogLog(dir, 'watchdog unregistered');
  } catch (e) {
    // 没注册过时 stopWork 会抛错，属正常；但校验失败（9700004）也会走到这里，
    // 所以必须记日志，否则排障时分不清「本来就没注册」和「删不掉」。
    watchdogLog(dir, 'watchdog unregister failed: ' + JSON.stringify(e));
  }
  stopChainWork(dir, bundleName);
}
