import { WorkSchedulerExtensionAbility, workScheduler } from '@kit.BackgroundTasksKit';
import { vpnExtension } from '@kit.NetworkKit';
import { Want } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { readVpnState, isVpnDesired, vpnDesiredAt, VpnStateInfo,
  VPN_PHASE_RUNNING, VPN_PHASE_STARTING, VPN_PHASE_FAILED } from '../common/VpnState';
import { watchdogLog, consumeRestartBudget, restartBudgetLeft, clearAllRestartBudget } from '../common/Resilience';
import { buildChainWorkInfo, stopChainWork } from '../common/WatchdogWork';

const DOMAIN: number = 0x0001;
const TAG: string = 'Watchdog';

/**
 * 链式快速任务的间隔（第 31 轮引入，第 37 轮按存活优先收紧）：
 *   - ALIVE：隧道健康时 10 分钟一拍（系统可再延迟；真机日志显示可能拖到约 2 小时）。
 *   - RESTART / FAILED_FRESH：刚发起重拉或扩展处于可重试失败时 1 / 2 分钟一拍，
 *     尽快确认重拉结果。
 *   - GRACE：刚开 VPN 的 60 秒保护窗口内只安排 2 分钟后复核，不再等 30 分钟。
 *   - BUDGET：重连预算耗尽后 10 分钟一拍（旧 30 分钟），与预算窗口一致。
 *   - PERMANENT：配置性永久失败，重试无用，2 小时一拍，把决定权交回用户。
 */
// 第 37 轮（存活优先）收紧间隔：真机 watchdog.log 证明 WorkScheduler 的一次性链式任务
// 在系统省电策略下可能被拖到约 2 小时才触发（10 分钟调度实际 2 小时才 tick）。
// 因此看门狗只能作为「界面进程也没了」时的最后兜底；主恢复路径是 UI 长时任务下的
// 轮询 + 扩展进程内自愈。这里仍缩短间隔，并修掉 grace 30 分钟把首次检查吞掉的问题：
//   alive 10min / restart 1min（尽快确认重拉结果）/ failed-fresh 2min /
//   grace 2min（首次检查后尽快复核）/ budget 10min（预算用尽后更早重试）/ permanent 2h。
const CHAIN_ALIVE_MS: number = 10 * 60 * 1000;
const CHAIN_RESTART_MS: number = 60 * 1000;
const CHAIN_FAILED_FRESH_MS: number = 2 * 60 * 1000;
const CHAIN_GRACE_MS: number = 2 * 60 * 1000;
const CHAIN_BUDGET_MS: number = 10 * 60 * 1000;
const CHAIN_PERMANENT_MS: number = 120 * 60 * 1000;

/** checkAndHeal 的判定分类，直接决定下一拍链式任务的间隔 */
type HealCategory = 'stop' | 'grace' | 'alive' | 'failed-fresh' | 'permanent' | 'budget' | 'restart';

/**
 * 后台看门狗扩展。
 *
 * 为什么需要它：
 *   原来只有界面进程（Index.ets）在轮询 vpn-state.json 心跳来判断 VPN 是否还活着。
 *   一旦用户把 App 划掉、或界面进程被系统在后台回收，就再没有任何人在看护隧道：
 *   vpn-desired.json 仍然是 true，但 VPN 扩展可能已经被清理，表现为
 *   「下拉状态栏还有钥匙图标、实际全部断网」，并且永远不会自己恢复。
 *
 * 这个扩展由 workScheduler 定时唤醒，每次醒来做三件事：
 *   1. 读 vpn-state.json 心跳，判断扩展/内核是否还活着；
 *   2. 若用户期望 VPN 开着（vpn-desired.json = true）但隧道已死 → 重新拉起 VPN 扩展；
 *   3. 用持久化预算限制频率，避免「一起来就崩」的死循环把电量耗光。
 *
 * 调度方式（第 31 轮起）：
 *   - 循环任务（2 小时，系统约束的最小间隔）作为兜底；
 *   - 链式快速任务：每次 tick 结束后按判定结果自调度下一拍（见文件头常量），
 *     隧道健康时 10 分钟一拍。界面进程被系统回收后，若 VPN 扩展随后死亡，
 *     最多约 10 分钟就会被自动重新拉起 —— 而不是等 2 小时或用户切回 App。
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
    let category: HealCategory = 'alive';
    try {
      category = this.checkAndHeal(dir);
    } catch (e) {
      // 判定过程出现意外（如状态文件半截）：宁可下一拍再来，也不能让链式任务断掉
      watchdogLog(dir, 'checkAndHeal exception: ' + (e as Error).message + ', keep chain alive');
      category = 'restart';
    }
    // 每次醒来都重排下一拍：链式任务因此持续存在，直到用户关掉 VPN（category=stop）
    this.scheduleNext(dir, category);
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
   * 返回值分类本次判定的结果，供 onWorkStart 决定下一拍链式任务的间隔。
   */
  private checkAndHeal(dir: string): HealCategory {
    // 用户已经关掉 VPN：什么都不做，顺手把预算清掉
    if (!isVpnDesired(dir)) {
      watchdogLog(dir, 'desired=off, nothing to do');
      clearAllRestartBudget(dir);
      return 'stop';
    }
    const now: number = Date.now();
    // 刚开启 VPN 的冷却窗口：workScheduler 的首次触发可能紧接着注册发生
    // （earliestStartTime 默认 0），此时扩展还没写出第一份心跳，
    // 不跳过的话会把它当成「已死」重复 startVpnExtensionAbility。
    const desiredAt: number = vpnDesiredAt(dir);
    if (desiredAt > 0 && now - desiredAt < 60000) {
      watchdogLog(dir, 'desired set ' + (now - desiredAt) + 'ms ago, give extension a grace period');
      return 'grace';
    }
    // vpn-state.json 在内核子目录（<filesDir>/<ref1nd|official>/），不在 filesDir 根！
    // 以前直接 readVpnState(dir) 永远读到 null → 健康隧道也会被当成「已死」每 2 小时重拉一次。
    const info: VpnStateInfo | null = this.readState(dir);
    const freshState: boolean = info !== null && now - info.ts <= 30000;
    if (info !== null) {
      const age: number = now - info.ts;
      // 心跳新鲜且 running：隧道活着，不干预
      if (age <= 30000 && info.phase === VPN_PHASE_RUNNING) {
        watchdogLog(dir, 'alive: phase=' + info.phase + ' age=' + age + 'ms, skip');
        return 'alive';
      }
      // starting 心跳每 2 秒刷新，不能只看 ts 新鲜就永远当活着：
      // 模块加载 Promise 卡死/建连挂住时 since 不变，超过 90 秒必须按掉线重拉。
      if (age <= 30000 && info.phase === VPN_PHASE_STARTING) {
        const startedAt: number = info.since > 0 ? info.since : info.ts;
        const startAge: number = now - startedAt;
        if (startAge <= 90000) {
          watchdogLog(dir, 'alive: phase=' + info.phase + ' age=' + age + 'ms, skip');
          return 'alive';
        }
        watchdogLog(dir, 'starting stuck for ' + startAge + 'ms, treating as lost');
      }
      // 明确 failed：先分辨是「可重试的临时故障」还是「配置本身有问题」。
      // 后者（配置解析失败、内核创建失败）重拉一百次也一样失败，只会白白耗电，
      // 所以直接放弃并清空预算，把决定权交回用户（重新打开 App 会看到失败原因）。
      if (info.phase === VPN_PHASE_FAILED) {
        if (this.isPermanentFailure(info.msg)) {
          watchdogLog(dir, 'phase=failed with permanent error (' + info.msg + '), giving up');
          // 永久失败不清理其他来源的预算；避免一次误判把 ui/ext 的自愈额度也抹掉。
          return 'permanent';
        }
        // 注意：failed 期间扩展每 2 秒还在写心跳（ts 永远是新的），
        // 所以失败年龄必须看 since（进入 failed 的时刻），不能看 ts，否则永远 <=120000 永远 skip。
        const failedSince: number = info.since > 0 ? info.since : info.ts;
        const failedAge: number = now - failedSince;
        if (failedAge <= 120000) {
          watchdogLog(dir, 'phase=failed ' + failedAge + 'ms ago (' + info.msg + '), skip to avoid crash loop');
          return 'failed-fresh';
        }
      }
    }
    // 到这里：用户想要 VPN，但没有新鲜心跳（扩展/内核已死）或明确不是 running
    const left: number = restartBudgetLeft(dir, 'watchdog');
    if (left <= 0) {
      watchdogLog(dir, 'restart budget exhausted, skip');
      return 'budget';
    }
    if (!consumeRestartBudget(dir, 'watchdog', 10 * 60 * 1000, 5, true)) {
      watchdogLog(dir, 'restart budget consumed or unwritable, skip');
      return 'budget';
    }
    watchdogLog(dir, 'tunnel lost (state=' + (info === null ? 'none' : info.phase + '/' + (now - info.ts) + 'ms') +
      '), restarting vpn extension');
    if (!this.startVpnExtension(dir, freshState)) {
      watchdogLog(dir, 'restart aborted: desired changed to off or bundle unavailable');
      return 'stop';
    }
    return 'restart';
  }

  /**
   * 重排下一拍链式快速任务。
   *
   * 间隔由本轮判定分类决定（见文件头常量）。stop 分类代表用户已关 VPN：
   * 取消链式任务且不再排下一拍；链式任务即使取消失败也会在下次 tick 时
   * 看到 desired=off 自行终止，不会把 VPN 重新拉起。
   */
  private scheduleNext(dir: string, category: HealCategory): void {
    let intervalMs: number = CHAIN_ALIVE_MS;
    // 用户停止与正在执行的 tick 可能交错：真正重排前再读一次期望状态，
    // desired=false 时只停链，不再注册下一拍（避免停止后又被看门狗拉起）。
    if (category !== 'stop' && !isVpnDesired(dir)) {
      category = 'stop';
    }
    if (category === 'stop') {
      try {
        stopChainWork(dir, this.bundleName(dir));
      } catch (e) {
        // stopChainWork 内部已记日志
      }
      return;
    }
    if (category === 'restart') {
      intervalMs = CHAIN_RESTART_MS;
    } else if (category === 'failed-fresh') {
      intervalMs = CHAIN_FAILED_FRESH_MS;
    } else if (category === 'grace') {
      intervalMs = CHAIN_GRACE_MS;
    } else if (category === 'budget') {
      intervalMs = CHAIN_BUDGET_MS;
    } else if (category === 'permanent') {
      intervalMs = CHAIN_PERMANENT_MS;
    }
    try {
      const bundle: string = this.bundleName(dir);
      if (bundle.length === 0) {
        return;
      }
      // 先尝试取消可能仍挂着的旧链式任务（同 workId 重复 startWork 会报 9700004）。
      // 取消时用 earliestStartTime=0 的形态；若系统校验字段导致取消失败，
      // 后续 startWork 的 9700004 也会被 catch 吞掉 —— 旧任务仍会按原计划触发，
      // 链不会断，只是间隔与最新状态不完全一致，下一拍即恢复。
      try {
        workScheduler.stopWork(buildChainWorkInfo(dir, bundle, 0), true);
      } catch (e) {
        // 没有旧任务或校验失败，均可忽略
      }
      // earliestStartTime 是相对当前请求时刻的延迟毫秒数（不是绝对时间戳，见 WatchdogWork.buildChainWorkInfo）
      workScheduler.startWork(buildChainWorkInfo(dir, bundle, intervalMs));
      watchdogLog(dir, 'watchdog chain scheduled, category=' + category + ' next=' + intervalMs + 'ms');
    } catch (e) {
      watchdogLog(dir, 'watchdog chain schedule failed: ' + JSON.stringify(e));
    }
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
    // 只认明确的配置性永久错误；旧列表的 'invalid'/'unsupported'/'duplicate'/'配置'
    // 等宽泛子串会把临时网络/系统错误误判为永久失败，导致长期不重试。
    const permanent: string[] = ['parse config', 'create instance', 'unknown field', 'unknown option',
      'default outbound not found', 'missing outbound and provider tags',
      'provider outbounds must be referenced', 'outbound not found', 'no available outbounds',
      '配置路径占位符未填充', '当前配置不是合法 JSON', '当前配置顶层必须是 JSON 对象',
      '随包 vpn-config.json 解析失败', '随包 vpn-config.json 顶层必须是 JSON 对象'];
    for (let i = 0; i < permanent.length; i++) {
      if (msg.indexOf(permanent[i]) >= 0) {
        return true;
      }
    }
    return false;
  }

  private startVpnExtension(dir: string, stopFirst: boolean = false): boolean {
    try {
      // 紧邻 IPC 的最后一次 desired 复核。checkAndHeal 开头读过一次，但用户
      // 可能在预算判定/日志期间停止 VPN；此时启动会留下停止后的孤儿扩展。
      if (!isVpnDesired(dir)) {
        watchdogLog(dir, 'desired=off, skip vpn extension restart');
        return false;
      }
      const bundle: string = this.bundleName(dir);
      if (bundle.length === 0) {
        return false;
      }
      const want: Want = {
        bundleName: bundle,
        abilityName: 'VpnExtAbility'
      };
      // 注意：onWorkStart 返回后系统可能很快回收本扩展进程。
      // startVpnExtensionAbility 是异步的，但它是跨进程的 IPC，发起后即使本进程被回收，
      // 系统侧仍会完成启动；所以这里不需要（也不能）长时间阻塞等待。
      if (stopFirst) {
        vpnExtension.stopVpnExtensionAbility(want).catch((e: Object) => {
          watchdogLog(dir, 'restart stop failed, continue start: ' + JSON.stringify(e));
        }).then(() => {
          return this.startVpnNow(dir, want);
        }).catch((e: Object) => {
          watchdogLog(dir, 'restart failed: ' + JSON.stringify(e));
        });
      } else {
        this.startVpnNow(dir, want).catch((e: Object) => {
          watchdogLog(dir, 'restart failed: ' + JSON.stringify(e));
        });
      }
      return true;
    } catch (e) {
      watchdogLog(dir, 'restart exception: ' + (e as Error).message);
      return false;
    }
  }

  private startVpnNow(dir: string, want: Want): Promise<void> {
    if (!isVpnDesired(dir)) {
      watchdogLog(dir, 'desired=off, skip vpn extension restart');
      return Promise.resolve();
    }
    return vpnExtension.startVpnExtensionAbility(want).then(() => {
      watchdogLog(dir, 'vpn extension restarted by watchdog');
    });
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
