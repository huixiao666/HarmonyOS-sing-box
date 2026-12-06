import { AbilityConstant, UIAbility, Want, Configuration, ConfigurationConstant } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';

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

export default class EntryAbility extends UIAbility {
  private windowStage: window.WindowStage | null = null;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onCreate');
    // 不强制 setColorMode，让界面跟随系统深浅色
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onDestroy');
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
  }

  onBackground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onBackground');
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
