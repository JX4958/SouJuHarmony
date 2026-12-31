import { AbilityConstant, UIAbility, Want, Configuration, ConfigurationConstant } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window, display } from '@kit.ArkUI';
import { Router } from '../common/Router';
import { Store } from '../data/Store';
import { DiagLog } from '../data/DiagLog';
import { AccountApi } from '../data/AccountApi';
import { FavoriteStore } from '../data/FavoriteStore';
import { DownloadStore } from '../data/DownloadStore';
import { ScreenKeepOn } from '../common/ScreenKeepOn';

const TAG: string = 'SouJuHarmony';

/**
 * 应用入口：深色沉浸式全屏窗口（仿华为视频鸿蒙版），初始化路由与本地存储。
 */
export default class EntryAbility extends UIAbility {
  private mainWindow: window.Window | null = null;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(0x0000, TAG, '%{public}s', 'EntryAbility onCreate');
    Router.init();
    Store.init(this.context);
    DiagLog.init(this.context);
    AccountApi.init(this.context);
    FavoriteStore.init(this.context);
    DownloadStore.init(this.context);
    AppStorage.setOrCreate<number>('topPad', 0);
    AppStorage.setOrCreate<number>('bottomPad', 0);
  }

  onDestroy(): void {
    hilog.info(0x0000, TAG, '%{public}s', 'EntryAbility onDestroy');
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    if (this.mainWindow !== null) {
      try {
        this.mainWindow.setWindowBackgroundColor('#050708');
      } catch (e) {
        hilog.error(0x0000, TAG, 'setWindowBackgroundColor failed');
      }
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    try {
      this.mainWindow = windowStage.getMainWindowSync();
    } catch (e) {
      this.mainWindow = null;
    }
    ScreenKeepOn.bind(this.mainWindow);
    if (this.mainWindow !== null) {
      try {
        // 部分机型不支持该接口时会抛错，单独兜底，避免影响后面的沉浸式全屏
        this.mainWindow.setWindowBackgroundColor('#050708');
      } catch (e) {
        hilog.error(0x0000, TAG, 'setWindowBackgroundColor failed');
      }
      this.applyFullScreen('stage-create');
    }

    windowStage.loadContent('pages/Index', (err): void => {
      if (err.code) {
        hilog.error(0x0000, TAG, 'loadContent failed: %{public}d', err.code);
        return;
      }
      hilog.info(0x0000, TAG, '%{public}s', 'loadContent succeeded');
      // 系统可能在加载后重置窗口布局，再应用一次全屏与安全区
      this.applyFullScreen('after-load');
      this.watchKeyboard();
    });
  }

  // 监听软键盘高度（px→vp）写入 AppStorage：页面据此隐藏底部悬浮 Tab 栏、收紧输入面板下边距
  private watchKeyboard(): void {
    if (this.mainWindow === null) {
      return;
    }
    try {
      this.mainWindow.on('keyboardHeightChange', (height: number): void => {
        let d: number = 3;
        try {
          const dens: number = display.getDefaultDisplaySync().densityPixels;
          if (dens > 0) {
            d = dens;
          }
        } catch (e) {
          d = 3;
        }
        AppStorage.setOrCreate<number>('kbHeight', Math.round(height / d));
      });
    } catch (e) {
      hilog.error(0x0000, TAG, 'watchKeyboard failed');
    }
  }

  onWindowStageDestroy(): void {
    ScreenKeepOn.reset();
    this.mainWindow = null;
  }

  private applyFullScreen(tag: string): void {
    if (this.mainWindow === null) {
      return;
    }
    const w: window.Window = this.mainWindow;
    w.setWindowLayoutFullScreen(true)
      .then((): void => {
        this.applyBars(w);
        this.updateInsets(w);
        try {
          w.setImmersiveModeEnabledState(true);
        } catch (e) {
          hilog.error(0x0000, TAG, 'immersive(%{public}s) failed', tag);
        }
      })
      .catch((e: Error): void => {
        hilog.error(0x0000, TAG, 'fullscreen(%{public}s) failed: %{public}s', tag, e.message);
      });
  }

  // 状态栏 / 导航栏透明，内容颜色白色，与深色页面融为一体
  private applyBars(w: window.Window): void {
    w.setWindowSystemBarProperties({
      statusBarColor: '#00000000',
      statusBarContentColor: '#FFFFFF',
      navigationBarColor: '#00000000',
      navigationBarContentColor: '#FFFFFF'
    }).catch((): void => {
    });
  }

  // 计算状态栏与底部手势条高度（vp），写入 AppStorage 供页面做安全区留白
  private updateInsets(w: window.Window): void {
    try {
      const density: number = display.getDefaultDisplaySync().densityPixels;
      const sys: window.AvoidArea = w.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const nav: window.AvoidArea = w.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      const d: number = density > 0 ? density : 3;
      AppStorage.setOrCreate<number>('topPad', sys.topRect.height / d);
      AppStorage.setOrCreate<number>('bottomPad', Math.max(nav.bottomRect.height / d, 16));
    } catch (e) {
      hilog.error(0x0000, TAG, 'updateInsets failed');
    }
  }
}