import { TailscaleNotifications, remoteTailscaleNotifications } from '../common/TailscaleNotifications';
import { AbilityConstant, UIAbility, Want, Configuration, ConfigurationConstant, wantAgent, WantAgent, appRecovery, errorManager } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { isVpnDesired, setUiBackground } from '../common/VpnState';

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

/** 长时任务在数据流量很低时会被系统取消，8 分钟主动续一次，赶在 10 分钟超时之前 */
const KEEPALIVE_RENEW_MS: number = 8 * 60 * 1000;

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
  /** errorManager.on 返回的 observerId；不 off 会在能力重建时重复注册、重复记崩溃日志 */
  private errorObserverId: number = -1;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onCreate');
    // 上一次进程被杀时可能留下「后台」标记，启动先清掉
    try {
      setUiBackground(this.context.filesDir, false);
    } catch (err) {
      // PC(2in1) 上状态文件/目录不可用时不能打断 ability 启动
      hilog.warn(DOMAIN, TAG, 'setUiBackground(false) failed: %{public}s', JSON.stringify(err));
    }
    this.handleTailscaleWant(want);
    this.tailscaleNotifications.onActivity = () => { this.reconcileTailscaleBackground(); };
    remoteTailscaleNotifications.onActivity = () => { this.reconcileTailscaleBackground(); };
    this.tailscaleNotifications.startAuto(this.context.filesDir);
    this.installCrashGuard(launchParam);
    this.registerCancelListener();
  }

  onNewWant(want: Want): void { this.handleTailscaleWant(want); }

  private handleTailscaleWant(want: Want): void {
    if (want.parameters?.tailscalePage) {
      AppStorage.setOrCreate('tailscaleOpen', JSON.stringify(want.parameters));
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
    try {
      setUiBackground(this.context.filesDir, false);
    } catch (err) {
      // PC(2in1) 上状态文件/目录不可用时不能打断 ability 启动
      hilog.warn(DOMAIN, TAG, 'setUiBackground(false) failed: %{public}s', JSON.stringify(err));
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

  onForeground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onForeground');
    this.foreground = true;
    this.cancelRetries = 0;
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
    // 只有「用户本来就开着 VPN」时才申请长时任务：
    // 一是让主进程在后台不被冻结，二是让系统把本应用当作正在传输数据的应用，
    // 降低 VPN 扩展进程被后台清理策略带走的概率。
    if (this.needsBackground()) {
      this.startKeepAlive();
      this.startRenewTimer();
    }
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
      list = JSON.parse(fs.readTextSync(path)) as number[];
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
      const f = fs.openSync(path, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(f.fd, JSON.stringify(recent));
      } finally {
        fs.closeSync(f);
      }
    } catch (e) {
      // 写不进去就按允许处理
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
        fs.writeSync(f.fd, line);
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
      backgroundTaskManager.on('continuousTaskCancel', () => {
        hilog.warn(DOMAIN, TAG, '%{public}s', 'continuous task cancelled by system');
        // 这个回调可能在 doStart 的 await 期间触发；直接写 keepAliveOn 会被在途
        // doStart 的成功分支覆盖回 true，导致 20s 重试被「已在运行」提前拦掉。
        // 入队置 false，保证排在在途 start 之后。
        this.queueKeepAlive(async (): Promise<void> => {
          this.keepAliveOn = false;
        });
        this.maybeRetryKeepAlive();
      });
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'register continuousTaskCancel failed: %{public}s', JSON.stringify(e));
    }
  }

  /** 所有 start/stop 都进同一个 Promise 链：保证「最后一次操作」的意图最终生效 */
  private queueKeepAlive(op: () => Promise<void>): void {
    this.keepAliveChain = this.keepAliveChain.then(op).catch((e: Object) => {
      hilog.warn(DOMAIN, TAG, 'keepalive op failed: %{public}s', JSON.stringify(e));
    });
  }

  private startKeepAlive(): void {
    this.queueKeepAlive(async (): Promise<void> => {
      await this.doStartKeepAlive();
    });
  }

  private needsBackground(): boolean {
    return isVpnDesired(this.context.filesDir) || AppStorage.get<boolean>('tailscaleLocalBusy') === true || AppStorage.get<boolean>('tailscaleRemoteBusy') === true;
  }
  private reconcileTailscaleBackground(): void {
    if (this.destroyed || this.foreground) { return; }
    if (this.needsBackground()) { this.startKeepAlive(); this.startRenewTimer(); }
    else { this.stopKeepAlive(); this.stopRenewTimer(); }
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
    if (this.keepAliveOn) {
      return;
    }
    if (this.foreground || !this.needsBackground()) {
      return;
    }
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
      const agent: WantAgent = await wantAgent.getWantAgent(info);
      await backgroundTaskManager.startBackgroundRunning(this.context,
        backgroundTaskManager.BackgroundMode.DATA_TRANSFER, agent);
      this.keepAliveOn = true;
      hilog.info(DOMAIN, TAG, '%{public}s', 'continuous task started (dataTransfer)');
    } catch (e) {
      // 失败不影响 VPN：隧道本体在 vpn 扩展进程里，由系统托管
      hilog.warn(DOMAIN, TAG, 'start continuous task failed: %{public}s', JSON.stringify(e));
    }
  }

  private async doStopKeepAlive(): Promise<void> {
    if (!this.keepAliveOn) {
      return;
    }
    try {
      await backgroundTaskManager.stopBackgroundRunning(this.context);
      this.keepAliveOn = false;
      hilog.info(DOMAIN, TAG, '%{public}s', 'continuous task stopped');
    } catch (e) {
      // 停止失败也置回 false：否则后续 start 会永远被「已在运行」拦掉
      this.keepAliveOn = false;
      hilog.warn(DOMAIN, TAG, 'stop continuous task failed: %{public}s', JSON.stringify(e));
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

  /** 数据流量低时 dataTransfer 长时任务会被系统取消；每 8 分钟重开一次续命 */
  private renewKeepAlive(): void {
    if (this.foreground || !this.needsBackground()) {
      this.stopRenewTimer();
      return;
    }
    // 顺手刷新“界面在后台”标记的时间戳，避免长期后台时被 30 分钟 TTL 误判为前台
    try {
      setUiBackground(this.context.filesDir, true);
    } catch (err) {
      // PC(2in1) 上状态文件/目录不可用时不能打断 ability 启动
      hilog.warn(DOMAIN, TAG, 'setUiBackground(true) failed: %{public}s', JSON.stringify(err));
    }
    // 同一个串行队列，顺序必然是 stop → start
    this.stopKeepAlive();
    this.startKeepAlive();
  }

  private maybeRetryKeepAlive(): void {
    if (this.foreground || !this.needsBackground()) {
      return;
    }
    if (this.cancelRetries >= 2) {
      return;
    }
    this.cancelRetries++;
    this.retryTimer = setTimeout(() => {
      this.retryTimer = -1;
      if (!this.destroyed && !this.foreground && this.needsBackground()) {
        this.startKeepAlive();
      }
    }, 20000);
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
