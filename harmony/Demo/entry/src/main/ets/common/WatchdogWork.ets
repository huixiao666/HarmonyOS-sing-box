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
    // 带上目录，扩展侧不必再猜路径
    parameters: {
      'filesDir': dir
    }
  };
}

/** 注册（幂等）。任何失败都只记日志：看门狗是兜底能力，不能影响 VPN 启停。 */
export function registerWatchdog(dir: string, bundleName: string): boolean {
  if (dir.length === 0 || bundleName.length === 0) {
    return false;
  }
  try {
    const work: workScheduler.WorkInfo = buildWorkInfo(dir, bundleName);
    // 先清掉可能残留的同 ID 任务，否则重复 startWork 会报 9700004
    try {
      workScheduler.stopWork(work, true);
    } catch (e) {
      // 没有旧任务
    }
    workScheduler.startWork(work);
    watchdogLog(dir, 'watchdog registered, cycle=' + WATCHDOG_CYCLE_MS + 'ms');
    return true;
  } catch (e) {
    watchdogLog(dir, 'watchdog register failed: ' + JSON.stringify(e));
    return false;
  }
}

/** 用户主动关闭 VPN 时注销看门狗，避免它又把 VPN 拉起来 */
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
}
