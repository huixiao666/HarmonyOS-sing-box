import { TailscaleNotifications, remoteTailscaleNotifications } from '../common/TailscaleNotifications';
import { AbilityConstant, UIAbility, Want, Configuration, ConfigurationConstant, wantAgent, WantAgent, appRecovery, errorManager } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { isVpnDesired, setUiBackground, cleanupStaleTempFiles } from '../common/VpnState';
import { watchdogLog, clearAllRestartBudget } from '../common/Resilience';
import { writeAllText } from '../common/AsyncControl';
import { registerWatchdog, unregisterWatchdog, verifyWatchdogWork } from '../common/WatchdogWork';
import { isLocalProxyActive } from '../common/LocalKernelActive';

const DOMAIN: number = 0x0000;
const TAG: string = 'DemoAbility';

// 深浅色各自的系统栏配色；页面主体颜色走 resources/base|dark
const DARK_WINDOW_BG: string = '#0D0D0F';
const DARK_STATUS_BG: string = '#0D0D0F';
const DARK_NAV_BG: string = '#131316';
const LIGHT_WINDOW_BG: string = '#F2F3F5';
const LIGHT_STATUS_BG: string = '#F7F8FA';
const LIGHT_NAV_BG: string = '#FFFFFF';

const DARK_CONTENT: string = '#FFFFFF';
const LIGHT_CONTENT: string = '#1A1A1C';

/**
 * 长时任务续期周期。
 * dataTransfer 型长时任务在「数据传输速率低」时会被系统取消（SYSTEM_CANCEL_DATA_TRANSFER_LOW_SPEED），
 * 系统侧的判定窗口是 10 分钟。旧实现每 8 分钟做一次 stop+start，中间存在一个「无长时任务」的空窗，
 * 恰好被系统判定时就白续期了。现在改成：
 *   - 每 5 分钟用 updateBackgroundRunning 原地续期（不销毁任务，没有空窗）；
 *   - 续期失败才退回 stop+start；
 *   - 被系统取消时立刻重申请（见 registerCancelListener）。
 */
const KEEPALIVE_RENEW_MS: number = 5 * 60 * 1000;
/** 被系统取消后的重试间隔与次数：太频繁会被系统判为滥用 */
const KEEPALIVE_RETRY_DELAY_MS: number = 15000;
const KEEPALIVE_RETRY_MAX: number = 3;
const KEEPALIVE_OP_TIMEOUT_MS: number = 20000;
/** 刚点启动就切后台：VPN/本机代理期望状态晚于 onBackground 落盘的复查窗口（每 1s 一次，最多 60 次） */
const BG_DESIRED_POLL_MS: number = 1000;
const BG_DESIRED_POLL_MAX: number = 60;
/** 长时任务类型：字符串形式的重载才能拿回 continuousTaskId（用于原地续期） */
const BG_MODES: string[] = ['dataTransfer'];

export default class EntryAbility extends UIAbility {
  private tailscaleNotifications: TailscaleNotifications = new TailscaleNotifications();
  private windowStage: window.WindowStage | null = null;
  private keepAliveOn: boolean = false;
  private foreground: boolean = true;
  /** 长时任务 start/stop 的串行队列：前后台快速切换时两个操作会交叠，早到的 start 可能在 stop 之后才落地 */
  private keepAliveChain: Promise<void> = Promise.resolve();
  /** ability 已销毁：排队中的 start 与 20s 重试定时器都不能再用失效 context */
  private destroyed: boolean = false;
  private retryTimer: number = -1;
  private cancelRetries: number = 0;
  private renewTimer: number = -1;
  /** 切后台后的延迟复查定时器：用于兜住「刚点启动就切后台」时 desired 尚未写入的窗口 */
  private bgCheckTimer: number = -1;
  /** errorManager.on 返回的 observerId；不 off 会在能力重建时重复注册、重复记崩溃日志 */
  private errorObserverId: number = -1;
  /** 当前长时任务的 continuousTaskId：优先用它做原地续期 */
  private continuousTaskId: number = -1;
  /** 第 34 轮 F34-4：长时任务通知 ID（startBackgroundRunning 返回），API 26.0.0 及以下用同一 ID 发实况窗进度通知 */
  private continuousNotificationId: number = -1;
  /** 第 34 轮 F34-4：实况窗进度环数值 1..99，每次刷新递增，保证通知内容确实发生变化 */
  private dataTransferProgressTick: number = 0;
  /** 看门狗是否已注册：避免每次前后台切换都重复 startWork */
  private watchdogRegistered: boolean = false;
  /** desired=false 时是否已做过一次陈旧任务清理（上个进程可能留下持久化 workScheduler 任务） */
  private watchdogStaleCleanupDone: boolean = false;
  /**
   * 用户在通知栏主动取消了长时任务（USER_CANCEL / 移除通知）。
   * 这是用户明确撤销，不能在本后台周期内自动重申请或原地续期，否则通知反复弹出、抗拒用户操作。
   * 下次 onBackground（新的后台周期）或 onForeground 时复位。
   */
  private userCancelledKeepAlive: boolean = false;
  /** 刚切后台时 desired 尚未落盘的复查计数（0 表示当前没有进行中的复查） */
  private bgDesiredChecks: number = 0;
  /** 最近一次收到系统/用户取消事件的时刻：短窗口内 getAllContinuousTasks 可能仍列出正在拆除的旧任务 */
  private lastCancelAt: number = 0;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onCreate');
    // 上一次进程被杀时可能留下「后台」标记，启动先清掉
    try {
      setUiBackground(this.context.filesDir, false);
    } catch (err) {
      // PC(2in1) 上状态文件/目录不可用时不能打断 ability 启动
      hilog.warn(DOMAIN, TAG, 'setUiBackground(false) failed: %{public}s', JSON.stringify(err));
    }
    try {
      const removedStale: number = cleanupStaleTempFiles(this.context.filesDir);
      if (removedStale > 0) {
        hilog.info(DOMAIN, TAG, 'cleanup stale temp files: %{public}d', removedStale);
      }
    } catch (err) {
      // 清理失败只能留下垃圾文件，绝不能阻断 ability 启动
      hilog.warn(DOMAIN, TAG, 'cleanupStaleTempFiles failed: %{public}s', JSON.stringify(err));
    }
    this.handleTailscaleWant(want);
    this.tailscaleNotifications.onActivity = () => { this.reconcileTailscaleBackground(); };
    remoteTailscaleNotifications.onActivity = () => { this.reconcileTailscaleBackground(); };
    try {
      // 通知点击/停止按钮的 WantAgent 必须使用当前包名：
      // 官方变体包 bundleName 不是硬编码的 com.singuedene.singbox，否则点通知拉不起本应用。
      const bundle: string = this.context.abilityInfo.bundleName;
      this.tailscaleNotifications.setBundleName(bundle);
      remoteTailscaleNotifications.setBundleName(bundle);
    } catch (e) {
      // 取不到时保留默认包名
    }
    try {
      this.tailscaleNotifications.startAuto(this.context.filesDir);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'tailscaleNotifications.startAuto failed: %{public}s', JSON.stringify(e));
    }
    this.installCrashGuard(launchParam);
    this.registerCancelListener();
    // 用户期望 VPN 开着就顺手把看门狗挂上：即使界面进程之后被回收，
    // 系统仍会定时唤醒看门狗检查隧道（详见 WatchdogExtension.ets）
    this.syncWatchdog();
  }

  onNewWant(want: Want): void { this.handleTailscaleWant(want); }

  private tailscaleWantSeq: number = 0;
  private handleTailscaleWant(want: Want): void {
    const params: Record<string, Object> | undefined = want.parameters;
    if (params === undefined || params === null) {
      return;
    }
    const page: Object | undefined = params['tailscalePage'];
    if (page !== undefined && page !== null && page.toString().length > 0) {
      // 附加一次性序号：同一通知连点两次时参数完全相同，@StorageLink 值不变就不会触发 @Watch，
      // 界面可能停在别的 tab 不动。TailscaleTools 解析时只读它认识的字段，忽略未知键。
      const payload: Record<string, Object> = {};
      const keys: string[] = Object.keys(params);
      for (let i = 0; i < keys.length; i++) {
        const k: string = keys[i];
        if (k !== 'tailscaleNonce') {
          payload[k] = params[k];
        }
      }
      this.tailscaleWantSeq++;
      payload['tailscaleNonce'] = Date.now().toString() + '.' + this.tailscaleWantSeq.toString();
      AppStorage.setOrCreate('tailscaleOpen', JSON.stringify(payload));
    }
  }

  onDestroy(): void {
    this.tailscaleNotifications.stop();
    remoteTailscaleNotifications.onActivity = () => {};
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onDestroy');
    this.destroyed = true;
    if (this.retryTimer >= 0) {
      clearTimeout(this.retryTimer);
      this.retryTimer = -1;
    }
    if (this.bgCheckTimer >= 0) {
      clearTimeout(this.bgCheckTimer);
      this.bgCheckTimer = -1;
    }
    try {
      backgroundTaskManager.off('continuousTaskCancel');
    } catch (e) {
      // 忽略
    }
    try {
      if (this.errorObserverId >= 0) {
        errorManager.off('error', this.errorObserverId).catch((e: Object) => {
          // 忽略
        });
        this.errorObserverId = -1;
      }
    } catch (e) {
      // 忽略
    }
    this.stopRenewTimer();
    this.stopKeepAlive();
    // 注意：这里不注销看门狗。onDestroy 只代表界面 ability 销毁（例如被系统回收），
    // 此时隧道可能还活着，看门狗必须继续值班；用户主动关 VPN 时才由页面注销。
    // ui-bg 标记也不要清：界面进程被回收时，扩展恰恰应该继续按「后台」降频；
    // 若清成 false，扩展会恢复 1s 一次的统计请求白白耗电（用户重开 App 时 onForeground 会清）。
    try {
      if (isVpnDesired(this.context.filesDir)) {
        setUiBackground(this.context.filesDir, true);
      } else {
        setUiBackground(this.context.filesDir, false);
      }
    } catch (err) {
      // PC(2in1) 上状态文件/目录不可用时不能打断 ability 启动
      hilog.warn(DOMAIN, TAG, 'setUiBackground on destroy failed: %{public}s', JSON.stringify(err));
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onWindowStageCreate');
    this.windowStage = windowStage;

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, TAG, '%{public}s', 'Succeeded in loading the content.');
      this.applySystemBars();
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onWindowStageDestroy');
    this.windowStage = null;
  }

  /** 系统深浅色切换时同步状态栏 / 导航栏 / 窗口底色 */
  onConfigurationUpdate(newConfig: Configuration): void {
    hilog.info(DOMAIN, TAG, 'onConfigurationUpdate colorMode=%{public}d', newConfig.colorMode);
    AppStorage.setOrCreate('tailscaleColorMode', newConfig.colorMode ?? -1);
    this.applySystemBars(newConfig.colorMode);
  }

  /**
   * 系统内存压力回调。
   *
   * 后台场景下最常见的一种「被自杀」是：整机内存紧张，系统先杀大内存应用。
   * 本应用的大头在 VPN 扩展进程（Go 内核），主进程这边能做的很有限，但至少可以：
   *   1. 通知界面释放可重建的缓存（日志行等），避免主进程成为被清理的候选；
   *   2. 在后台低内存/临界级别把「界面在后台」标记刷一次，让扩展立刻进入低频模式；
   *   3. 确保看门狗在位（内存压力下界面进程最可能被回收）；
   *   4. 把内存压力写进日志，便于事后判断「VPN 是被系统杀掉的」还是「自己崩的」。
   * 注意：不能在这里停 VPN —— 用户要的是隧道持续可用。
   */
  onMemoryLevel(level: AbilityConstant.MemoryLevel): void {
    hilog.warn(DOMAIN, TAG, 'onMemoryLevel=%{public}d', level);
    try {
      watchdogLog(this.context.filesDir, '[ui] memory pressure level=' + level);
    } catch (e) {
      // 忽略
    }
    // 通知界面释放可重建缓存：AppStorage 值变化会触发页面的 @Watch 处理，
    // 页面隐藏（tick 已停）时也仍然生效 —— 后台低内存恰是主进程最危险的时候。
    try {
      AppStorage.setOrCreate('tailscaleMemPressure', Date.now().toString() + '.' + level.toString());
    } catch (e) {
      // 忽略
    }
    const backgroundLow: boolean = level === AbilityConstant.MemoryLevel.MEMORY_LEVEL_BACKGROUND_LOW ||
      level === AbilityConstant.MemoryLevel.MEMORY_LEVEL_BACKGROUND_CRITICAL;
    if (level === AbilityConstant.MemoryLevel.MEMORY_LEVEL_CRITICAL || backgroundLow) {
      // 临界：立刻让扩展降频，并确保看门狗在位（内存压力下界面进程最可能被回收）
      try {
        if (!this.foreground) {
          setUiBackground(this.context.filesDir, true);
        }
      } catch (e) {
        // 忽略
      }
      this.syncWatchdog();
    }
  }

  onForeground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onForeground');
    this.foreground = true;
    this.cancelRetries = 0;
    if (this.bgCheckTimer >= 0) {
      clearTimeout(this.bgCheckTimer);
      this.bgCheckTimer = -1;
    }
    this.bgDesiredChecks = 0;
    // 回到前台即开启新的后台周期：上一周期里用户对长时任务通知的取消不再沿用。
    this.userCancelledKeepAlive = false;
    try {
      setUiBackground(this.context.filesDir, false);
    } catch (err) {
      // PC(2in1) 上状态文件/目录不可用时不能打断 ability 启动
      hilog.warn(DOMAIN, TAG, 'setUiBackground(false) failed: %{public}s', JSON.stringify(err));
    }
    this.stopRenewTimer();
    // 回到前台后不需要长时任务（VPN 扩展进程由系统托管），收掉通知
    this.stopKeepAlive();
  }

  onBackground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onBackground');
    this.foreground = false;
    try {
      setUiBackground(this.context.filesDir, true);
    } catch (err) {
      // PC(2in1) 上状态文件/目录不可用时不能打断 ability 启动
      hilog.warn(DOMAIN, TAG, 'setUiBackground(true) failed: %{public}s', JSON.stringify(err));
    }
    // 保存状态，供 appRecovery 崩溃重启后恢复
    try {
      appRecovery.saveAppState(this.context);
    } catch (e) {
      // ignore
    }
    // 新的后台周期：上一周期用户对通知的手动取消不再沿用（继续保活若属用户再次授权后的正常行为）。
    this.userCancelledKeepAlive = false;
    // 只有「用户本来就开着 VPN」时才申请长时任务：
    // 一是让主进程在后台不被冻结，二是让系统把本应用当作正在传输数据的应用，
    // 降低 VPN 扩展进程被后台清理策略带走的概率。
    if (this.needsBackground()) {
      this.startKeepAlive();
      this.startRenewTimer();
      // 进入后台时确保看门狗在位（注册是幂等的；已注册时 syncWatchdog 直接返回）
      this.syncWatchdog();
    } else {
      // 刚点「启动」就切后台的窗口：此时 startVpnExtensionAbility 还没 resolve，
      // writeVpnDesired(true) 还没落盘，onBackground 这一瞬间读到 desired=false。
      // 旧实现只延迟复查一次（3s）：首次拉起扩展慢于 3s 时复查仍为 false，之后不再重排，
      // 整个后台周期都没有长时任务、续期定时器与看门狗。改为有界轮询（每 1s，最多 60 次）。
      this.pollDesiredAfterBackground();
    }
  }

  /** 刚切后台时等待 desired=true 落盘的有界复查；命中或到达上限即停止，回前台/销毁时由调用方清理定时器。 */
  private pollDesiredAfterBackground(): void {
    if (this.bgCheckTimer >= 0) {
      clearTimeout(this.bgCheckTimer);
      this.bgCheckTimer = -1;
    }
    this.bgDesiredChecks++;
    if (this.bgDesiredChecks > BG_DESIRED_POLL_MAX) {
      this.bgDesiredChecks = 0;
      return;
    }
    this.bgCheckTimer = setTimeout(() => {
      this.bgCheckTimer = -1;
      if (this.destroyed || this.foreground) {
        this.bgDesiredChecks = 0;
        return;
      }
      if (this.needsBackground() || isVpnDesired(this.context.filesDir)) {
        this.bgDesiredChecks = 0;
        if (!this.userCancelledKeepAlive) {
          this.startKeepAlive();
          this.startRenewTimer();
          this.syncWatchdog();
        }
        return;
      }
      this.pollDesiredAfterBackground();
    }, BG_DESIRED_POLL_MS);
  }

  // ---------------- 崩溃防护 ----------------

  /**
   * JS 未捕获异常只记录不拦截；真正的“重启”交给 appRecovery。
   * 另外做崩溃环保护：10 分钟内连续拉起 3 次就停用自动恢复，避免无限重启。
   */
  private installCrashGuard(launchParam: AbilityConstant.LaunchParam): void {
    try {
      const observer: errorManager.ErrorObserver = {
        onUnhandledException: (msg: string) => {
          this.logCrash('unhandled exception: ' + msg);
        },
        onException: (err: Error) => {
          this.logCrash('exception: ' + (err === undefined ? 'unknown' : err.message));
        }
      };
      this.errorObserverId = errorManager.on('error', observer);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'register error observer failed: %{public}s', JSON.stringify(e));
    }
    try {
      let recovered: boolean = false;
      try {
        recovered = launchParam.launchReason === AbilityConstant.LaunchReason.APP_RECOVERY;
      } catch (e) {
        recovered = false;
      }
      if (this.recoveryAllowed(recovered)) {
        appRecovery.enableAppRecovery(appRecovery.RestartFlag.ALWAYS_RESTART,
          appRecovery.SaveOccasionFlag.SAVE_WHEN_BACKGROUND,
          appRecovery.SaveModeFlag.SAVE_WITH_FILE);
        if (recovered) {
          this.logCrash('app recovered after crash, reason=APP_RECOVERY');
        }
      } else {
        this.logCrash('auto recovery disabled: too many crashes in 10 minutes');
        hilog.warn(DOMAIN, TAG, '%{public}s', 'auto recovery disabled: crash loop guard');
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'enableAppRecovery failed: %{public}s', JSON.stringify(e));
    }
  }

  private recoveryFile(): string {
    return this.context.filesDir + '/recovery.json';
  }

  /** 正常启动清空历史；崩溃拉起时把本次时间记进去，10 分钟内超过 3 次就不恢复 */
  private recoveryAllowed(recovered: boolean): boolean {
    const now: number = Date.now();
    const path: string = this.recoveryFile();
    let list: number[] = [];
    try {
      const parsed: Object = JSON.parse(fs.readTextSync(path)) as Object;
      // recovery.json 被写坏成 null/对象/字符串时，旧代码直接拿 list.length 当数组用会抛 TypeError，
      // 异常冒到 installCrashGuard → 整个崩溃恢复被静默放弃。这里严格校验数组 + 有限正数。
      if (Array.isArray(parsed)) {
        const raw: Object[] = parsed as Object[];
        for (let i = 0; i < raw.length; i++) {
          const t: number = Number(raw[i]);
          if (Number.isFinite(t) && t > 0) {
            list.push(t);
          }
        }
      }
    } catch (e) {
      list = [];
    }
    if (!recovered) {
      try {
        fs.unlinkSync(path);
      } catch (e) {
        // 不存在
      }
      return true;
    }
    const recent: number[] = [];
    for (let i = 0; i < list.length; i++) {
      if (now - list[i] < 10 * 60 * 1000) {
        recent.push(list[i]);
      }
    }
    recent.push(now);
    try {
      // 原子写：崩溃拉起时本进程随时可能再次被杀，TRUNC 覆盖期间留下半个 JSON，
      // 下次 JSON.parse 失败后 list=[] → 崩溃计数被清零 → 崩溃环保护失效（无限重启）。
      // 先写唯一临时文件再 rename，读侧要么看到旧内容要么看到新内容；
      // rename 覆盖失败时先备份旧文件、失败再恢复（旧实现先 unlink 旧文件，
      // 第二次 rename 失败就把崩溃计数删了 → 崩溃环保护照样失效）。
      const tmp: string = path + '.tmp.' + now.toString();
      const f = fs.openSync(tmp, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      let writeErr: Error | null = null;
      try {
        // 短写保护：崩溃记录只写出一部分时，下次会被当成空历史 → 崩溃环保护失效。
        writeAllText(f.fd, JSON.stringify(recent));
      } catch (e) {
        writeErr = e as Error;
      } finally {
        fs.closeSync(f);
      }
      if (writeErr !== null) {
        try {
          fs.unlinkSync(tmp);
        } catch (e0) {
          // 临时文件可能尚未创建
        }
        throw writeErr as Error;
      }
      try {
        fs.renameSync(tmp, path);
      } catch (e) {
        const backup: string = path + '.bak.' + now.toString();
        let backedUp: boolean = false;
        try {
          fs.renameSync(path, backup);
          backedUp = true;
        } catch (e1) {
          // 目标不存在
        }
        try {
          fs.renameSync(tmp, path);
        } catch (e2) {
          if (backedUp) {
            try {
              fs.renameSync(backup, path);
            } catch (e3) {
              // 旧内容仍完整保存在 backup
            }
          }
          try {
            fs.unlinkSync(tmp);
          } catch (e4) {
            // 临时文件可能已被移动
          }
          throw e2 as Error;
        }
        if (backedUp) {
          try {
            fs.unlinkSync(backup);
          } catch (e5) {
            // 新文件已就位，备份清理失败不影响结果
          }
        }
      }
    } catch (e) {
      // 写盘失败（磁盘满/权限/IO 错误）无法记录本次崩溃：必须 fail-closed，
      // 旧实现「写不进去就按允许处理」会让每次崩溃重启都重新放行，崩溃环保护失效。
      hilog.warn(DOMAIN, TAG, 'recovery state write failed, disable auto recovery: %{public}s', JSON.stringify(e));
      return false;
    }
    return recent.length <= 3;
  }

  private logCrash(text: string): void {
    try {
      const path: string = this.context.filesDir + '/ui-crash.log';
      let size: number = 0;
      try {
        size = fs.statSync(path).size;
      } catch (e) {
        size = 0;
      }
      if (size > 256 * 1024) {
        try {
          fs.unlinkSync(path);
        } catch (e) {
          // 忽略
        }
      }
      const line: string = '[' + new Date().toISOString() + '] ' + text.substring(0, 4000) + '\n';
      const f = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.APPEND);
      try {
        // 追加日志同样处理短写：否则中文崩栈文本会被截断，排障时关键堆栈缺失。
        writeAllText(f.fd, line);
      } finally {
        fs.closeSync(f);
      }
    } catch (e) {
      // 崩溃日志失败不影响主流程
    }
  }

  // ---------------- 后台长时任务 ----------------

  /**
   * 系统因流量低/超时取消 dataTransfer 长时任务后，立即补申请一次。
   * 旧实现只定义了 maybeRetryKeepAlive() 却从未注册监听，取消后只能等 8 分钟的续命定时器。
   */
  private registerCancelListener(): void {
    try {
      // 回调参数必须接收：旧实现无视 info.reason/info.id，用户主动取消也会被当成系统回收而自动补申请，
      // 通知栏取消了又弹回来；迟到的旧任务事件还会把新任务的 keepAliveOn 清错。
      backgroundTaskManager.on('continuousTaskCancel',
        (info: backgroundTaskManager.ContinuousTaskCancelInfo): void => {
          const reason: string = info !== undefined && info !== null ? String(info.reason) : 'unknown';
          const eventId: number = info !== undefined && info !== null && info.id !== undefined ? info.id : -1;
          const detailedId: number = info !== undefined && info !== null && info.detailedReason !== undefined ?
            info.detailedReason : -1;
          const detailed: string = String(detailedId);
          // 第 34 轮 F34-4（真机系统日志实证）：dataTransfer 长时任务超过 10 分钟没有调用
          // updateDataTransferProgress 时，系统以「CancelNotificationByBgTask / more than 10 min
          // not update notification」撤销任务（detailedReason=12），但回调的 reason 仍是
          // USER_CANCEL(1)。旧代码只看 reason 就当成用户手动撤销，置 userCancelledKeepAlive=true
          // 并停掉续期定时器 → 界面进程几秒后被冻结 → 后台判活停摆，只能切换 App 才恢复。
          // 这里用 API 26 的 detailedReason 精确区分：只有真正移除通知才算用户撤销。
          const systemNotUpdate: boolean = detailedId ===
            backgroundTaskManager.ContinuousTaskDetailedCancelReason.SYSTEM_CANCEL_DATA_TRANSFER_NOT_UPDATE;
          const userCancel: boolean = !systemNotUpdate && info !== undefined && info !== null &&
            (detailedId === backgroundTaskManager.ContinuousTaskDetailedCancelReason.USER_CANCEL_REMOVE_NOTIFICATION ||
              (detailedId < 0 && (info.reason === backgroundTaskManager.ContinuousTaskCancelReason.USER_CANCEL ||
                info.reason === backgroundTaskManager.ContinuousTaskCancelReason.USER_CANCEL_REMOVE_NOTIFICATION)));
          hilog.warn(DOMAIN, TAG, 'continuous task cancelled reason=%{public}s detailed=%{public}s id=%{public}d user=%{public}s',
            reason, detailed, eventId, String(userCancel));
          // 第 34 轮：长时任务是否被系统取消（未更新进度/用户撤销等）以前只进 hilog，
          // 短缓冲里很快被刷掉，事后无法判断 UI 进程为何失去保活。写进 watchdog.log 留痕。
          this.logKeepAlive('continuous task cancelled reason=' + reason + ' detailed=' + detailed + ' id=' + eventId +
            ' user=' + String(userCancel) + (systemNotUpdate ? ' systemNotUpdate=true' : ''));
          if (this.destroyed) {
            return;
          }
          this.lastCancelAt = Date.now();
          if (userCancel) {
            // 用户明确撤销：本后台周期内不再自动申请/续期
            this.userCancelledKeepAlive = true;
            this.stopRenewTimer();
            if (this.retryTimer >= 0) {
              clearTimeout(this.retryTimer);
              this.retryTimer = -1;
            }
          }
          // 回调可能在 doStart 的 await 期间触发：入队保证排在在途 start 之后。
          // 只有事件对应的就是当前任务（或 id 未知）时才清标志；旧任务的迟到事件不能误伤新任务。
          this.queueKeepAlive(async (): Promise<void> => {
            const trackedId: number = this.continuousTaskId;
            if (trackedId >= 0 && eventId >= 0 && trackedId !== eventId) {
              hilog.warn(DOMAIN, TAG, 'ignore cancel of stale task %{public}d (current %{public}d)', eventId, trackedId);
              return;
            }
            this.keepAliveOn = false;
            this.continuousTaskId = -1;
            this.continuousNotificationId = -1;
          });
          if (!userCancel) {
            this.maybeRetryKeepAlive();
          }
        });
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'register continuousTaskCancel failed: %{public}s', JSON.stringify(e));
    }
  }

  /** 所有 start/stop 都进同一个 Promise 链：保证「最后一次操作」的意图最终生效 */
  private queueKeepAlive(op: () => Promise<void>): void {
    this.keepAliveChain = this.keepAliveChain.then((): Promise<void> => {
      return this.withKeepAliveTimeout(op());
    }).catch((e: Object) => {
      hilog.warn(DOMAIN, TAG, 'keepalive op failed: %{public}s', JSON.stringify(e));
    });
  }

  private withKeepAliveTimeout(op: Promise<void>): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      let done: boolean = false;
      const timer: number = setTimeout(() => {
        if (done) {
          return;
        }
        done = true;
        this.logKeepAlive('keepalive op timeout');
        resolve();
      }, KEEPALIVE_OP_TIMEOUT_MS);
      op.then(() => {
        if (done) {
          return;
        }
        done = true;
        clearTimeout(timer);
        resolve();
      }).catch((e: Object) => {
        if (!done) {
          done = true;
          clearTimeout(timer);
        }
        hilog.warn(DOMAIN, TAG, 'keepalive op failed: %{public}s', JSON.stringify(e));
        resolve();
      });
    });
  }

  /** 第 34 轮：长时任务生命周期同时落 watchdog.log（仅 hilog 排障时已被刷掉） */
  private logKeepAlive(text: string): void {
    try {
      watchdogLog(this.context.filesDir, '[ui] ' + text);
    } catch (e) {
      // 日志失败不影响保活
    }
  }

  private startKeepAlive(): void {
    if (this.userCancelledKeepAlive) {
      // 用户在本后台周期内主动取消了通知上的长时任务：不再自动重新申请。
      return;
    }
    this.queueKeepAlive(async (): Promise<void> => {
      await this.doStartKeepAlive();
    });
  }

  private needsBackground(): boolean {
    // 第 37 轮：本机代理模式下内核跑在 UI 进程内，切后台时同样需要 dataTransfer 长时任务
    // 才能不被冻结/回收；标记带启动进程 pid，进程重启后旧标记自动失效。
    return isVpnDesired(this.context.filesDir) || isLocalProxyActive(this.context.filesDir) ||
      AppStorage.get<boolean>('tailscaleLocalBusy') === true || AppStorage.get<boolean>('tailscaleRemoteBusy') === true;
  }
  private reconcileTailscaleBackground(): void {
    if (this.destroyed || this.foreground) { return; }
    if (this.needsBackground()) {
      if (!this.keepAliveOn) {
        this.startKeepAlive();
      }
      this.startRenewTimer();
    } else {
      this.stopKeepAlive();
      this.stopRenewTimer();
    }
  }

  private stopKeepAlive(): void {
    this.queueKeepAlive(async (): Promise<void> => {
      await this.doStopKeepAlive();
    });
  }

  /**
   * 真正申请长时任务。
   * 旧实现检查完 keepAliveOn 就 await getWantAgent()，这期间 onForeground 的 stop
   * 会因 keepAliveOn 还是 false 直接返回，随后 start 落地 —— 人已在前台、通知却挂上了；
   * 快速「后台→前台→后台」还会并发两次 startBackgroundRunning。
   * 串行队列 + 入队后复查前台/VPN 状态，才不会留下错位的长时任务。
   */
  private async doStartKeepAlive(): Promise<void> {
    if (this.destroyed) {
      // 销毁后才排到的 start 不能再拿失效 context 去申请长时任务
      return;
    }
    if (this.userCancelledKeepAlive) {
      // 用户主动取消后的同一后台周期：不重建任务（等待下次新的后台周期）。
      return;
    }
    if (this.foreground || !this.needsBackground()) {
      return;
    }
    // 对账：keepAliveOn 可能陈旧（系统已删除任务但 cancel 事件未送达，或 stop 失败保留了 true）。
    // 必须在 keepAliveOn 早退之前对账，否则后续 renew 会一直 update 失败→stop 失败→start 早退。
    let existingId: number = -1;
    let reconcileChecked: boolean = false;
    // 刚收到取消事件后的 3 秒内不信任列表：被取消的任务可能尚未从系统列表中移除，
    // 误把它当成「仍在运行的任务」会导致既没清掉旧任务、也不再申请新任务。
    if (Date.now() - this.lastCancelAt > 3000) {
      try {
        const tasks: backgroundTaskManager.ContinuousTaskInfo[] =
          await backgroundTaskManager.getAllContinuousTasks(this.context);
        reconcileChecked = true;
        if (Array.isArray(tasks) && tasks.length > 0) {
          const first: backgroundTaskManager.ContinuousTaskInfo = tasks[0];
          if (first.continuousTaskId !== undefined && first.continuousTaskId !== null) {
            existingId = first.continuousTaskId;
          } else {
            existingId = 0;
          }
          if (first.notificationId !== undefined && first.notificationId !== null) {
            this.continuousNotificationId = first.notificationId;
          }
          hilog.info(DOMAIN, TAG, 'reconcile: found existing continuous task id=%{public}d count=%{public}d',
            existingId, tasks.length);
          this.logKeepAlive('continuous task reconcile: existing id=' + existingId + ' count=' + tasks.length);
        }
      } catch (e) {
        // 查询失败不能断言系统没有任务：保留旧标志，交给下一轮续期继续尝试。
        hilog.warn(DOMAIN, TAG, 'getAllContinuousTasks failed: %{public}s', JSON.stringify(e));
        this.logKeepAlive('continuous task reconcile failed: ' + JSON.stringify(e));
      }
    }
    if (existingId >= 0) {
      if (existingId > 0) {
        this.continuousTaskId = existingId;
      }
      this.keepAliveOn = true;
      return;
    }
    if (this.keepAliveOn) {
      if (!reconcileChecked) {
        return;
      }
      this.keepAliveOn = false;
      this.continuousTaskId = -1;
      this.continuousNotificationId = -1;
      this.logKeepAlive('continuous task stale flag cleared (system has no task)');
    }
    try {
      const agent: WantAgent | null = await this.buildWantAgent();
      if (agent === null) {
        this.maybeRetryKeepAlive();
        return;
      }
      // 等 WantAgent 期间状态可能已变：回前台、销毁、VPN/Tailscale 已不需要后台、或用户已主动取消。
      if (this.destroyed || this.foreground || this.userCancelledKeepAlive || !this.needsBackground()) {
        return;
      }
      // 用字符串数组形式的重载：它能返回 ContinuousTaskNotification（带 continuousTaskId），
      // 而 BackgroundMode 枚举那个重载返回 Promise<void>，拿不到 ID 就没法原地续期。
      const startRequestedAt: number = Date.now();
      const notif: backgroundTaskManager.ContinuousTaskNotification =
        await backgroundTaskManager.startBackgroundRunning(this.context, BG_MODES, agent);
      // await 期间可能切前台/销毁/用户取消/系统取消（lastCancelAt 更新）：
      // 旧实现只在 await 前检查，随后仍置 keepAliveOn=true 并留下无人停止的孤儿任务；
      // 排队执行的取消清理只清本地标志不 stop 系统任务，前台也会误以为没任务可停。
      if (this.destroyed || this.foreground || this.userCancelledKeepAlive || !this.needsBackground() ||
        this.lastCancelAt >= startRequestedAt) {
        try {
          if (notif !== undefined && notif !== null && notif.continuousTaskId !== undefined &&
            notif.continuousTaskId !== null && notif.continuousTaskId >= 0) {
            await backgroundTaskManager.stopBackgroundRunning(this.context, notif.continuousTaskId);
          } else {
            await backgroundTaskManager.stopBackgroundRunning(this.context);
          }
          this.logKeepAlive('continuous task stopped after late cancellation');
        } catch (_e) {
          // 取消失败交给后续 reconcile/foreground stop 兜底，不能覆盖主流程
        }
        return;
      }
      this.keepAliveOn = true;
      // 记下任务 ID：续期时用它做 updateBackgroundRunning，避免 stop+start 的空窗
      if (notif !== undefined && notif !== null && notif.continuousTaskId !== undefined) {
        this.continuousTaskId = notif.continuousTaskId;
      }
      if (notif !== undefined && notif !== null && notif.notificationId !== undefined) {
        this.continuousNotificationId = notif.notificationId;
      }
      hilog.info(DOMAIN, TAG, '%{public}s', 'continuous task started (dataTransfer)');
      this.logKeepAlive('continuous task started (dataTransfer) id=' + this.continuousTaskId +
        ' notificationId=' + this.continuousNotificationId);
    } catch (e) {
      // 失败不影响 VPN：隧道本体在 vpn 扩展进程里，由系统托管
      hilog.warn(DOMAIN, TAG, 'start continuous task failed: %{public}s', JSON.stringify(e));
      this.logKeepAlive('continuous task start failed: ' + JSON.stringify(e));
      this.maybeRetryKeepAlive();
    }
  }

  private async buildWantAgent(): Promise<WantAgent | null> {
    try {
      const info: wantAgent.WantAgentInfo = {
        wants: [{
          bundleName: this.context.abilityInfo.bundleName,
          abilityName: 'EntryAbility'
        }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      return await wantAgent.getWantAgent(info);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'getWantAgent failed: %{public}s', JSON.stringify(e));
      return null;
    }
  }

  /**
   * 第 34 轮 F34-4：刷新 dataTransfer 长时任务的通知进度，避免系统按「超过 10 分钟未更新通知」撤销。
   * 两条路径：
   *   1) API 26.0.1+ 设备提供 backgroundTaskManager.updateDataTransferProgress，优先调用；
   *   2) 本机 HarmonyOS 7.0.0.111（API 26.0.0）运行时没有该函数（真机日志实测
   *      "updateDataTransferProgress is not callable, updateDataTransferProgress is undefined"），
   *      按官方 startBackgroundRunning() 示例用 notificationManager.publish + 实况窗 downloadTemplate
   *      更新同一个 notificationId 的进度通知（typeCode=8 / SlotType.LIVE_VIEW，进度值 1..99 递增）。
   * 失败只记日志，不影响后续 updateBackgroundRunning 续期。
   */
  private refreshDataTransferProgress(): void {
    const taskId: number = this.continuousTaskId;
    if (taskId <= 0) {
      return;
    }
    if (typeof backgroundTaskManager.updateDataTransferProgress === 'function') {
      try {
        backgroundTaskManager.updateDataTransferProgress(this.context, {
          continuousTaskId: taskId,
          progressInfo: {
            title: 'sing-box',
            fileName: 'VPN 后台连接保活',
            isMute: true
          }
        });
        hilog.info(DOMAIN, TAG, '%{public}s', 'continuous task progress refreshed');
        this.logKeepAlive('continuous task progress refreshed (id=' + taskId + ')');
        return;
      } catch (e) {
        const err: BusinessError = e as BusinessError;
        hilog.warn(DOMAIN, TAG, 'updateDataTransferProgress failed, fallback live view: code=%{public}d msg=%{public}s',
          err.code, err.message);
        this.logKeepAlive('continuous task progress refresh failed, fallback live view: code=' + err.code +
          ' msg=' + err.message);
      }
    }
    this.refreshLiveViewNotification();
  }

  /**
   * 第 34 轮 F34-4：API 26.0.0 及以下的实况窗进度通知刷新。
   * 必须使用 startBackgroundRunning()/getAllContinuousTasks() 拿到的同一个 notificationId，
   * 模板名固定 downloadTemplate、systemLiveView.typeCode 固定 8、SlotType 固定 LIVE_VIEW。
   */
  private refreshLiveViewNotification(): void {
    const notifId: number = this.continuousNotificationId;
    if (notifId <= 0) {
      hilog.warn(DOMAIN, TAG, '%{public}s', 'live view refresh skipped: no notification id');
      this.logKeepAlive('continuous task live view refresh skipped: no notification id');
      return;
    }
    this.dataTransferProgressTick = this.dataTransferProgressTick >= 99 ? 1 : this.dataTransferProgressTick + 1;
    const progress: number = this.dataTransferProgressTick;
    const downloadTemplate: notificationManager.NotificationTemplate = {
      name: 'downloadTemplate',
      data: {
        title: 'sing-box 后台运行中',
        fileName: 'VPN 连接保活',
        progressValue: progress
      }
    };
    const request: notificationManager.NotificationRequest = {
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_SYSTEM_LIVE_VIEW,
        systemLiveView: {
          typeCode: 8,
          title: 'sing-box 后台运行中',
          text: 'VPN 连接保活中'
        }
      },
      id: notifId,
      notificationSlotType: notificationManager.SlotType.LIVE_VIEW,
      template: downloadTemplate
    };
    try {
      notificationManager.publish(request).then(() => {
        hilog.info(DOMAIN, TAG, 'continuous task live view refreshed: id=%{public}d progress=%{public}d', notifId, progress);
        this.logKeepAlive('continuous task live view refreshed (notificationId=' + notifId +
          ', progress=' + progress + ')');
      }).catch((err: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'live view refresh failed: code=%{public}d msg=%{public}s', err.code, err.message);
        this.logKeepAlive('continuous task live view refresh failed: code=' + err.code + ' msg=' + err.message);
      });
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'live view refresh throw: code=%{public}d msg=%{public}s', err.code, err.message);
      this.logKeepAlive('continuous task live view refresh failed: code=' + err.code + ' msg=' + err.message);
    }
  }

  /**
   * 原地续期：用 updateBackgroundRunning 刷新长时任务。
   *
   * 旧实现是 stopBackgroundRunning + startBackgroundRunning，中间有一段「没有长时任务」的窗口，
   * 系统正好在窗口里做低速率判定就会把它当成「用户不要了」，续期白做；
   * 而且频繁 stop/start 会让通知栏闪一下。
   * updateBackgroundRunning 不销毁任务、不闪通知，是官方推荐的续期方式。
   * 若 update 失败（系统拒绝等）才退回 stop+start。
   */
  private async doRenewKeepAlive(): Promise<void> {
    if (this.destroyed) {
      return;
    }
    if (this.foreground || !this.needsBackground()) {
      return;
    }
    if (this.userCancelledKeepAlive) {
      // 用户在本后台周期内已主动取消长时任务通知：停止续期定时器，不再原地 update/重建。
      // （旧实现无视取消原因，5 分钟后这里会再次重建任务，通知反复出现。）
      this.stopRenewTimer();
      return;
    }
    if (!this.keepAliveOn) {
      // 上一次被系统取消、且连续重试次数已用尽（maybeRetryKeepAlive 不再重试）：
      // 续期定时器是最后一道保险，必须在这里把它重新拉起来。
      // 旧实现每次续期都会无条件 stop→start，所以能自愈；改造成原地续期后不能丢掉这条路径。
      await this.doStartKeepAlive();
      return;
    }
    // 原地续期要用与创建任务匹配的 updateBackgroundRunning(context, bgModes: string[]) 重载：
    // 它明确允许更新由 startBackgroundRunning(context, bgModes, wantAgent) 创建的任务。
    // （ContinuousTaskRequest 那个重载只能更新同重载创建的任务，而且对 dataTransfer 类型直接失败，
    //   之前的实现混用了两个重载，结果每次 update 都进 catch 回退 stop→start，等于没改。）
    // 第 34 轮 F34-4：dataTransfer 长时任务的系统通知必须至少每 10 分钟刷新一次进度，
    // 否则系统日志 CancelNotificationByBgTask 判定「more than 10 min not update notification」
    // 并撤销任务（App 侧收到 detailedReason=12，reason 仍报 USER_CANCEL）。updateBackgroundRunning
    // 只续期任务模式，不刷新通知时间戳（真机实测 5 分钟调用一次仍在第 10 分钟被撤销），
    // 所以这里显式刷新进度通知：API 26.0.1+ 走 updateDataTransferProgress，本机 API 26.0.0 走实况窗 publish。
    this.refreshDataTransferProgress();
    try {
      const renewed: backgroundTaskManager.ContinuousTaskNotification =
        await backgroundTaskManager.updateBackgroundRunning(this.context, BG_MODES);
      if (renewed !== undefined && renewed !== null && renewed.notificationId !== undefined &&
        renewed.notificationId > 0) {
        this.continuousNotificationId = renewed.notificationId;
      }
      hilog.info(DOMAIN, TAG, '%{public}s', 'continuous task renewed in place');
      this.logKeepAlive('continuous task renewed in place (id=' + this.continuousTaskId + ')');
      return;
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'update continuous task failed, fallback to restart: %{public}s', JSON.stringify(e));
      this.logKeepAlive('continuous task renew failed, fallback to restart: ' + JSON.stringify(e));
    }
    // 退回「先停后起」：同一个串行队列，顺序必然是 stop → start
    await this.doStopKeepAlive();
    await this.doStartKeepAlive();
  }

  private async doStopKeepAlive(): Promise<void> {
    if (!this.keepAliveOn) {
      return;
    }
    const taskId: number = this.continuousTaskId;
    try {
      // 优先按任务 ID 精确停止当前持有的那一条（API 21+）。旧的无 ID 重载会停掉本 ability 的
      // 全部长时任务，与 cancel 回调里「旧任务事件不得误伤新任务」的保护相矛盾。
      if (taskId >= 0) {
        await backgroundTaskManager.stopBackgroundRunning(this.context, taskId);
      } else {
        await backgroundTaskManager.stopBackgroundRunning(this.context);
      }
      this.keepAliveOn = false;
      this.continuousTaskId = -1;
      this.continuousNotificationId = -1;
      hilog.info(DOMAIN, TAG, '%{public}s', 'continuous task stopped');
      this.logKeepAlive('continuous task stopped id=' + taskId);
    } catch (e) {
      // 停止失败不能假装已停：系统里任务可能还在，若置 false 后续 start 会因「已有任务」失败且
      // 再也没人去 stop。保留标志，让前台/下一轮续期再次尝试，并由下次 start 前的对账兜底。
      hilog.warn(DOMAIN, TAG, 'stop continuous task failed: %{public}s', JSON.stringify(e));
      this.logKeepAlive('continuous task stop failed: ' + JSON.stringify(e));
    }
  }

  private startRenewTimer(): void {
    if (this.renewTimer >= 0) {
      return;
    }
    this.renewTimer = setInterval(() => {
      this.renewKeepAlive();
    }, KEEPALIVE_RENEW_MS);
  }

  private stopRenewTimer(): void {
    if (this.renewTimer >= 0) {
      clearInterval(this.renewTimer);
      this.renewTimer = -1;
    }
  }

  /** 数据流量低时 dataTransfer 长时任务会被系统取消；每 5 分钟原地续期一次 */
  private renewKeepAlive(): void {
    if (this.foreground) {
      this.stopRenewTimer();
      return;
    }
    if (this.userCancelledKeepAlive) {
      this.stopRenewTimer();
      return;
    }
    if (!this.needsBackground()) {
      // 后台期间 VPN 被自动停掉了（FAILED 重试耗尽 / 掉线放弃等都会写 desired=false），
      // 且没有 Tailscale 传输任务：收掉续期定时器、长时任务与看门狗。
      // 不能在这里单独判 !isVpnDesired：needsBackground() 还包含 tailscaleLocalBusy/RemoteBusy，
      // 纯 Tailscale 后台传输（VPN 未开启或已停止）第一次续期就会被误杀保活，系统随后回收进程。
      this.stopRenewTimer();
      this.stopKeepAlive();
      this.syncWatchdog();
      return;
    }
    // 顺手刷新“界面在后台”标记的时间戳，避免长期后台时被 TTL 误判为前台
    try {
      setUiBackground(this.context.filesDir, true);
    } catch (err) {
      // PC(2in1) 上状态文件/目录不可用时不能打断 ability 启动
      hilog.warn(DOMAIN, TAG, 'setUiBackground(true) failed: %{public}s', JSON.stringify(err));
    }
    // 入队到同一个串行链：与 cancel 回调、前后台切换天然串行
    this.queueKeepAlive(async (): Promise<void> => {
      await this.doRenewKeepAlive();
    });
    // 顺带核对看门狗（用户可能刚在页面里关掉又开，或系统已清掉任务）
    this.verifyWatchdog();
  }

  private verifyWatchdog(): void {
    if (this.destroyed || !isVpnDesired(this.context.filesDir)) {
      return;
    }
    if (!this.watchdogRegistered) {
      this.syncWatchdog();
      return;
    }
    try {
      verifyWatchdogWork().then((ok: boolean) => {
        if (this.destroyed || ok || !isVpnDesired(this.context.filesDir)) {
          return;
        }
        this.watchdogRegistered = registerWatchdog(this.context.filesDir, this.context.abilityInfo.bundleName);
        this.logKeepAlive('watchdog work missing in system, re-registered=' + String(this.watchdogRegistered));
      }).catch((e: Object) => {
        hilog.warn(DOMAIN, TAG, 'verify watchdog failed: %{public}s', JSON.stringify(e));
      });
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'verify watchdog exception: %{public}s', JSON.stringify(e));
    }
  }

  private maybeRetryKeepAlive(): void {
    if (this.foreground || !this.needsBackground() || this.userCancelledKeepAlive) {
      return;
    }
    if (this.cancelRetries >= KEEPALIVE_RETRY_MAX) {
      return;
    }
    this.cancelRetries++;
    if (this.retryTimer >= 0) {
      clearTimeout(this.retryTimer);
    }
    this.retryTimer = setTimeout(() => {
      this.retryTimer = -1;
      if (!this.destroyed && !this.foreground && !this.userCancelledKeepAlive && this.needsBackground()) {
        this.startKeepAlive();
      }
    }, KEEPALIVE_RETRY_DELAY_MS);
  }

  /**
   * 让看门狗延迟任务与「用户是否想要 VPN」保持一致。
   * 注册是幂等的（同 workId 先 stopWork 再 startWork），这里再用标志位挡掉重复调用。
   */
  private syncWatchdog(): void {
    const dir: string = this.context.filesDir;
    const want: boolean = isVpnDesired(dir);
    if (want) {
      if (this.watchdogRegistered) {
        return;
      }
      const bundle: string = this.context.abilityInfo.bundleName;
      this.watchdogRegistered = registerWatchdog(dir, bundle);
    } else if (this.watchdogRegistered || !this.watchdogStaleCleanupDone) {
      // 即使本进程从未注册过也要清理一次：旧进程可能留下 isPersisted 的 4101/4102 任务，
      // 只按本地 watchdogRegistered 判断会永远不注销（每 2 小时空转）。
      unregisterWatchdog(dir, this.context.abilityInfo.bundleName);
      this.watchdogRegistered = false;
      this.watchdogStaleCleanupDone = true;
      clearAllRestartBudget(dir);
    }
  }

  private applySystemBars(mode?: ConfigurationConstant.ColorMode): void {
    if (this.windowStage === null) {
      return;
    }
    try {
      const colorMode: ConfigurationConstant.ColorMode | undefined =
        mode !== undefined ? mode : this.context.config.colorMode;
      const isDark: boolean = colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
      const win: window.Window = this.windowStage.getMainWindowSync();
      win.setWindowSystemBarProperties({
        statusBarColor: isDark ? DARK_STATUS_BG : LIGHT_STATUS_BG,
        statusBarContentColor: isDark ? DARK_CONTENT : LIGHT_CONTENT,
        navigationBarColor: isDark ? DARK_NAV_BG : LIGHT_NAV_BG,
        navigationBarContentColor: isDark ? DARK_CONTENT : LIGHT_CONTENT
      }).catch((e: Object) => {
        hilog.warn(DOMAIN, TAG, 'setWindowSystemBarProperties failed: %{public}s', JSON.stringify(e));
      });
      win.setWindowBackgroundColor(isDark ? DARK_WINDOW_BG : LIGHT_WINDOW_BG);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'applySystemBars failed: %{public}s', JSON.stringify(e));
    }
  }
}
