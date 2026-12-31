// 播放期间保持屏幕常亮：按持有者计数管理窗口 keepScreenOn，避免多个播放器或暂停/切页时误关。
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'SouJuScreenKeep';

export class ScreenKeepOn {
  private static win: window.Window | null = null;
  private static holders: Set<string> = new Set<string>();

  static bind(w: window.Window | null): void {
    ScreenKeepOn.win = w;
    if (w !== null && ScreenKeepOn.holders.size > 0) {
      ScreenKeepOn.apply(true);
    }
  }

  static acquire(key: string): void {
    const wasEmpty: boolean = ScreenKeepOn.holders.size === 0;
    ScreenKeepOn.holders.add(key);
    if (wasEmpty) {
      ScreenKeepOn.apply(true);
    }
  }

  static release(key: string): void {
    if (!ScreenKeepOn.holders.has(key)) {
      return;
    }
    ScreenKeepOn.holders.delete(key);
    if (ScreenKeepOn.holders.size === 0) {
      ScreenKeepOn.apply(false);
    }
  }

  static reset(): void {
    if (ScreenKeepOn.holders.size > 0) {
      ScreenKeepOn.holders.clear();
      ScreenKeepOn.apply(false);
    }
    ScreenKeepOn.win = null;
  }

  private static apply(on: boolean): void {
    const w: window.Window | null = ScreenKeepOn.win;
    if (w === null) {
      return;
    }
    try {
      w.setWindowKeepScreenOn(on).catch((e: Error): void => {
        hilog.warn(0x0000, TAG, 'setWindowKeepScreenOn(%{public}s) failed: %{public}s', String(on), e.message);
      });
    } catch (e) {
      hilog.warn(0x0000, TAG, 'setWindowKeepScreenOn(%{public}s) threw', String(on));
    }
  }
}
