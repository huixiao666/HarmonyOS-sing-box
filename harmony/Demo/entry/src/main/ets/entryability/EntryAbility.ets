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
  private windowStage: window.WindowStage | null = null;
  private keepAliveOn: boolean = false;
  private foreground: boolean = true;
  private cancelRetries: number = 0;
  private renewTimer: number = -1;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onCreate');
    // 上一次进程被杀时可能留下「后台」标记，启动先清掉
    setUiBackground(this.context.filesDir, false);
    this.installCrashGuard(launchParam);
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onDestroy');
    try {
      backgroundTaskManager.off('continuousTaskCancel');
    } catch (e) {
      // 忽略
    }
    this.stopRenewTimer();
    this.stopKeepAlive();
    setUiBackground(this.context.filesDir, false);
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
    this.applySystemBars(newConfig.colorMode);
  }

  onForeground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onForeground');
    this.foreground = true;
    this.cancelRetries = 0;
    setUiBackground(this.context.filesDir, false);
    this.stopRenewTimer();
    // 回到前台后不需要长时任务（VPN 扩展进程由系统托管），收掉通知
    this.stopKeepAlive();
  }

  onBackground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onBackground');
    this.foreground = false;
    setUiBackground(this.context.filesDir, true);
    // 保存状态，供 appRecovery 崩溃重启后恢复
    try {
      appRecovery.saveAppState(this.context);
    } catch (e) {
      // ignore
    }
    // 只有「用户本来就开着 VPN」时才申请长时任务：
    // 一是让主进程在后台不被冻结，二是让系统把本应用当作正在传输数据的应用，
    // 降低 VPN 扩展进程被后台清理策略带走的概率。
    if (isVpnDesired(this.context.filesDir)) {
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
      errorManager.on('error', observer);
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

  private async startKeepAlive(): Promise<void> {
    if (this.keepAliveOn) {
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

  private async stopKeepAlive(): Promise<void> {
    if (!this.keepAliveOn) {
      return;
    }
    this.keepAliveOn = false;
    try {
      await backgroundTaskManager.stopBackgroundRunning(this.context);
      hilog.info(DOMAIN, TAG, '%{public}s', 'continuous task stopped');
    } catch (e) {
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
  private async renewKeepAlive(): Promise<void> {
    if (this.foreground || !isVpnDesired(this.context.filesDir)) {
      this.stopRenewTimer();
      return;
    }
    try {
      await this.stopKeepAlive();
    } catch (e) {
      // ignore
    }
    await this.startKeepAlive();
  }

  private maybeRetryKeepAlive(): void {
    if (this.foreground || !isVpnDesired(this.context.filesDir)) {
      return;
    }
    if (this.cancelRetries >= 2) {
      return;
    }
    this.cancelRetries++;
    setTimeout(() => {
      if (!this.foreground && isVpnDesired(this.context.filesDir)) {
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
