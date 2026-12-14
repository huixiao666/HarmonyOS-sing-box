import { WorkSchedulerExtensionAbility, workScheduler } from '@kit.BackgroundTasksKit';
import { vpnExtension } from '@kit.NetworkKit';
import { Want } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { readVpnState, isVpnDesired, vpnDesiredAt, VpnStateInfo,
  VPN_PHASE_RUNNING, VPN_PHASE_STARTING, VPN_PHASE_FAILED } from '../common/VpnState';
import { watchdogLog, consumeRestartBudget, restartBudgetLeft, clearAllRestartBudget } from '../common/Resilience';

const DOMAIN: number = 0x0001;
const TAG: string = 'Watchdog';

/**
 * 后台看门狗扩展。
 *
 * 为什么需要它：
 *   原来只有界面进程（Index.ets）在轮询 vpn-state.json 心跳来判断 VPN 是否还活着。
 *   一旦用户把 App 划掉、或界面进程被系统在后台回收，就再没有任何人在看护隧道：
 *   vpn-desired.json 仍然是 true，但 VPN 扩展可能已经被清理，表现为
 *   「下拉状态栏还有钥匙图标、实际全部断网」，并且永远不会自己恢复。
 *
 * 这个扩展由 workScheduler 定时唤醒（循环任务，系统要求间隔 ≥ 2 小时），
 * 每次醒来做三件事：
 *   1. 读 vpn-state.json 心跳，判断扩展/内核是否还活着；
 *   2. 若用户期望 VPN 开着（vpn-desired.json = true）但隧道已死 → 重新拉起 VPN 扩展；
 *   3. 用持久化预算限制频率，避免「一起来就崩」的死循环把电量耗光。
 *
 * 它不常驻、不做长时间工作（onWorkStart 里最多等几秒），因此不会拖累功耗。
 */
export default class WatchdogExtension extends WorkSchedulerExtensionAbility {
  onWorkStart(workInfo: workScheduler.WorkInfo): void {
    const dir: string = this.resolveDir(workInfo);
    if (dir.length === 0) {
      hilog.warn(DOMAIN, TAG, '%{public}s', 'watchdog: no filesDir, skip');
      return;
    }
    watchdogLog(dir, 'watchdog tick (workId=' + workInfo.workId + ')');
    this.checkAndHeal(dir);
  }

  onWorkStop(workInfo: workScheduler.WorkInfo): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'watchdog onWorkStop, workId=' + workInfo.workId);
  }

  /** workScheduler 会把注册时的 filesDir 原样带回来；取不到时退回 context */
  private resolveDir(workInfo: workScheduler.WorkInfo): string {
    try {
      const params: Record<string, number | string | boolean> | undefined = workInfo.parameters;
      if (params !== undefined) {
        const v: number | string | boolean | undefined = params['filesDir'];
        if (v !== undefined && v.toString().length > 0) {
          return v.toString();
        }
      }
    } catch (e) {
      // 参数缺失
    }
    try {
      return this.context.filesDir;
    } catch (e) {
      return '';
    }
  }

  /**
   * 核心判定。这里刻意「宁可不动」：只有明确证据表明隧道已死才重连，
   * 否则会干扰正在正常工作的扩展（比如内核启动中、系统刚切网）。
   */
  private checkAndHeal(dir: string): void {
    // 用户已经关掉 VPN：什么都不做，顺手把预算清掉
    if (!isVpnDesired(dir)) {
      watchdogLog(dir, 'desired=off, nothing to do');
      clearAllRestartBudget(dir);
      return;
    }
    const now: number = Date.now();
    // 刚开启 VPN 的冷却窗口：workScheduler 的首次触发可能紧接着注册发生
    // （earliestStartTime 默认 0），此时扩展还没写出第一份心跳，
    // 不跳过的话会把它当成「已死」重复 startVpnExtensionAbility。
    const desiredAt: number = vpnDesiredAt(dir);
    if (desiredAt > 0 && now - desiredAt < 60000) {
      watchdogLog(dir, 'desired set ' + (now - desiredAt) + 'ms ago, give extension a grace period');
      return;
    }
    // vpn-state.json 在内核子目录（<filesDir>/<ref1nd|official>/），不在 filesDir 根！
    // 以前直接 readVpnState(dir) 永远读到 null → 健康隧道也会被当成「已死」每 2 小时重拉一次。
    const info: VpnStateInfo | null = this.readState(dir);
    if (info !== null) {
      const age: number = now - info.ts;
      // 心跳新鲜且处于 running/starting：隧道活着，不干预
      if (age <= 30000 && (info.phase === VPN_PHASE_RUNNING || info.phase === VPN_PHASE_STARTING)) {
        watchdogLog(dir, 'alive: phase=' + info.phase + ' age=' + age + 'ms, skip');
        return;
      }
      // 明确 failed：先分辨是「可重试的临时故障」还是「配置本身有问题」。
      // 后者（配置解析失败、内核创建失败）重拉一百次也一样失败，只会白白耗电，
      // 所以直接放弃并清空预算，把决定权交回用户（重新打开 App 会看到失败原因）。
      if (info.phase === VPN_PHASE_FAILED) {
        if (this.isPermanentFailure(info.msg)) {
          watchdogLog(dir, 'phase=failed with permanent error (' + info.msg + '), giving up');
          clearAllRestartBudget(dir);
          return;
        }
        // 注意：failed 期间扩展每 2 秒还在写心跳（ts 永远是新的），
        // 所以失败年龄必须看 since（进入 failed 的时刻），不能看 ts，否则永远 <=120000 永远 skip。
        const failedSince: number = info.since > 0 ? info.since : info.ts;
        const failedAge: number = now - failedSince;
        if (failedAge <= 120000) {
          watchdogLog(dir, 'phase=failed ' + failedAge + 'ms ago (' + info.msg + '), skip to avoid crash loop');
          return;
        }
      }
    }
    // 到这里：用户想要 VPN，但没有新鲜心跳（扩展/内核已死）或明确不是 running
    const left: number = restartBudgetLeft(dir, 'watchdog');
    if (left <= 0) {
      watchdogLog(dir, 'restart budget exhausted, skip');
      return;
    }
    if (!consumeRestartBudget(dir, 'watchdog', 10 * 60 * 1000, 5, true)) {
      watchdogLog(dir, 'restart budget consumed or unwritable, skip');
      return;
    }
    watchdogLog(dir, 'tunnel lost (state=' + (info === null ? 'none' : info.phase + '/' + (now - info.ts) + 'ms') +
      '), restarting vpn extension');
    this.startVpnExtension(dir);
  }

  /**
   * 读 vpn-state.json。
   * 状态文件在内核子目录：按 kernel.json 选 active 内核（默认 ref1nd），
   * 并兜底检查另一个内核目录取 ts 较新的那份（刚切过内核时两边都可能有文件）。
   */
  private readState(dir: string): VpnStateInfo | null {
    let name: string = 'ref1nd';
    try {
      const raw: string = fs.readTextSync(dir + '/kernel.json');
      const obj: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
      if (obj['kernel'] !== undefined && obj['kernel'].toString() === 'official') {
        name = 'official';
      }
    } catch (e) {
      // 没设置过：默认 ref1nd
    }
    const primary: VpnStateInfo | null = readVpnState(dir + '/' + name);
    const otherName: string = name === 'official' ? 'ref1nd' : 'official';
    let other: VpnStateInfo | null = null;
    try {
      other = readVpnState(dir + '/' + otherName);
    } catch (e) {
      other = null;
    }
    if (primary === null) {
      return other;
    }
    if (other === null) {
      return primary;
    }
    return other.ts > primary.ts ? other : primary;
  }

  /**
   * 判断失败原因是否是「重试也没用」的永久性错误。
   * 依据 sing-box 桥接层 SBStart 的错误前缀（parse config / create instance / start:）。
   */
  private isPermanentFailure(msg: string): boolean {
    if (msg.length === 0) {
      return false;
    }
    const permanent: string[] = ['parse config', 'create instance', '配置', 'invalid', 'unknown field',
      'unknown option', 'duplicate', 'unsupported'];
    for (let i = 0; i < permanent.length; i++) {
      if (msg.indexOf(permanent[i]) >= 0) {
        return true;
      }
    }
    return false;
  }

  private startVpnExtension(dir: string): void {
    try {
      const bundle: string = this.bundleName(dir);
      if (bundle.length === 0) {
        return;
      }
      const want: Want = {
        bundleName: bundle,
        abilityName: 'VpnExtAbility'
      };
      // 注意：onWorkStart 返回后系统可能很快回收本扩展进程。
      // startVpnExtensionAbility 是异步的，但它是跨进程的 IPC，发起后即使本进程被回收，
      // 系统侧仍会完成启动；所以这里不需要（也不能）长时间阻塞等待。
      vpnExtension.startVpnExtensionAbility(want).then(() => {
        watchdogLog(dir, 'vpn extension restarted by watchdog');
      }).catch((e: Object) => {
        watchdogLog(dir, 'restart failed: ' + JSON.stringify(e));
      });
    } catch (e) {
      watchdogLog(dir, 'restart exception: ' + (e as Error).message);
    }
  }

  /**
   * 取当前应用包名。
   * ApplicationInfo.name 在 HarmonyOS 里就是 bundleName（不是应用展示名），
   * 这里直接用它，避免依赖 bundleManager 的额外权限与异步查询。
   */
  private bundleName(dir: string): string {
    try {
      const info = this.context.applicationInfo;
      if (info !== undefined && info.name !== undefined && info.name.length > 0) {
        return info.name;
      }
    } catch (e) {
      // 忽略
    }
    watchdogLog(dir, 'cannot resolve bundleName');
    return '';
  }
}
