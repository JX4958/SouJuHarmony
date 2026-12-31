// 设置项本地持久化（Preferences 'souju_settings'）+ AppStorage 同步 + 内容偏好本地过滤。
// 注意：严格不包含任何「外观」设置项（界面主题/布局风格均不做）。
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { VideoCard } from '../model/Models';

export class SettingsStore {
  private static pref: preferences.Preferences | null = null;
  private static inited: boolean = false;

  static init(ctx: common.Context): void {
    if (!SettingsStore.inited) {
      try {
        SettingsStore.pref = preferences.getPreferencesSync(ctx, { name: 'souju_settings' });
      } catch (e) {
        SettingsStore.pref = null;
      }
      SettingsStore.inited = true;
    }
    AppStorage.setOrCreate<number>('setDefaultSpeed', SettingsStore.readNum('defaultSpeed', 1));
    AppStorage.setOrCreate<boolean>('linePrefEnabled', SettingsStore.readBool('linePrefEnabled', false));
    AppStorage.setOrCreate<boolean>('skipIntro', SettingsStore.readBool('skipIntro', true));
    AppStorage.setOrCreate<boolean>('skipOutro', SettingsStore.readBool('skipOutro', true));
    AppStorage.setOrCreate<boolean>('teenMode', SettingsStore.readBool('teenMode', false));
    AppStorage.setOrCreate<boolean>('foldContent', SettingsStore.readBool('foldContent', false));
    // 若历史误存了未达解锁条件的线路偏好开启，自动回落关闭
    if (SettingsStore.linePrefEnabled() && !SettingsStore.isLinePrefUnlocked()) {
      SettingsStore.setLinePrefEnabled(false);
    }
  }

  private static readBool(key: string, defVal: boolean): boolean {
    try {
      if (SettingsStore.pref !== null) {
        const v: preferences.ValueType = SettingsStore.pref.getSync(key, defVal);
        if (typeof v === 'boolean') {
          return v as boolean;
        }
      }
    } catch (e) {
      // 忽略
    }
    return defVal;
  }

  private static readNum(key: string, defVal: number): number {
    try {
      if (SettingsStore.pref !== null) {
        const v: preferences.ValueType = SettingsStore.pref.getSync(key, defVal);
        if (typeof v === 'number') {
          return v as number;
        }
      }
    } catch (e) {
      // 忽略
    }
    return defVal;
  }

  private static readStr(key: string, defVal: string): string {
    try {
      if (SettingsStore.pref !== null) {
        const v: preferences.ValueType = SettingsStore.pref.getSync(key, defVal);
        if (typeof v === 'string') {
          return v as string;
        }
      }
    } catch (e) {
      // 忽略
    }
    return defVal;
  }

  private static write(key: string, val: preferences.ValueType): void {
    try {
      if (SettingsStore.pref !== null) {
        SettingsStore.pref.putSync(key, val);
        SettingsStore.pref.flush();
      }
    } catch (e) {
      // 忽略
    }
  }

  // AI 搜剧输入模式：默认「快速」，记住用户切换到「智能」或切回「快速」的选择
  static aiSearchMode(): string {
    return SettingsStore.readStr('aiSearchMode', 'fast') === 'thinking' ? 'thinking' : 'fast';
  }

  static setAiSearchMode(mode: string): void {
    SettingsStore.write('aiSearchMode', mode === 'thinking' ? 'thinking' : 'fast');
  }

  static defaultSpeed(): number {
    const v: number = SettingsStore.readNum('defaultSpeed', 1);
    const allow: number[] = [1, 1.25, 1.5, 2, 0.75];
    for (let i = 0; i < allow.length; i++) {
      if (Math.abs(allow[i] - v) < 0.001) {
        return allow[i];
      }
    }
    return 1;
  }

  static setDefaultSpeed(v: number): void {
    SettingsStore.write('defaultSpeed', v);
    AppStorage.setOrCreate<number>('setDefaultSpeed', v);
  }

  // 长按倍速（播放器手势）：默认 3x，可选 1.5x / 2x / 3x
  static longPressSpeed(): number {
    const v: number = SettingsStore.readNum('longPressSpeed', 3);
    const allow: number[] = [1.5, 2, 3];
    for (let i = 0; i < allow.length; i++) {
      if (Math.abs(allow[i] - v) < 0.001) {
        return allow[i];
      }
    }
    return 3;
  }

  static setLongPressSpeed(v: number): void {
    SettingsStore.write('longPressSpeed', v);
    AppStorage.setOrCreate<number>('setLongPressSpeed', v);
  }

  static linePrefEnabled(): boolean {
    return SettingsStore.readBool('linePrefEnabled', false);
  }

  static setLinePrefEnabled(v: boolean): void {
    SettingsStore.write('linePrefEnabled', v);
    AppStorage.setOrCreate<boolean>('linePrefEnabled', v);
  }

  static preferredLineId(): string {
    return SettingsStore.readStr('preferredLineId', '');
  }

  static preferredLineLabel(): string {
    return SettingsStore.readStr('preferredLineLabel', '');
  }

  // 手动换源时调用：仅在线路偏好开关开启时记录偏好线路
  static rememberLine(lineId: string, label: string): void {
    if (!SettingsStore.linePrefEnabled()) {
      return;
    }
    SettingsStore.write('preferredLineId', lineId);
    SettingsStore.write('preferredLineLabel', label);
  }

  static skipIntroOn(): boolean {
    return SettingsStore.readBool('skipIntro', true);
  }

  static setSkipIntro(v: boolean): void {
    SettingsStore.write('skipIntro', v);
    AppStorage.setOrCreate<boolean>('skipIntro', v);
  }

  static skipOutroOn(): boolean {
    return SettingsStore.readBool('skipOutro', true);
  }

  static setSkipOutro(v: boolean): void {
    SettingsStore.write('skipOutro', v);
    AppStorage.setOrCreate<boolean>('skipOutro', v);
  }

  static teenModeOn(): boolean {
    return SettingsStore.readBool('teenMode', false);
  }

  static setTeenMode(v: boolean): void {
    SettingsStore.write('teenMode', v);
    AppStorage.setOrCreate<boolean>('teenMode', v);
  }

  static foldContentOn(): boolean {
    return SettingsStore.readBool('foldContent', false);
  }

  static setFoldContent(v: boolean): void {
    SettingsStore.write('foldContent', v);
    AppStorage.setOrCreate<boolean>('foldContent', v);
  }

  // 境界等级换算：练气/筑基/金丹各 9 层（Lv.1~27），元婴1层即 Lv.28，与官方「Lv.28 元婴1层」一致
  private static realmIndex(title: string): number {
    const realms: string[] = ['元婴', '化神', '炼虚', '合体', '大乘', '渡劫'];
    for (let i = 0; i < realms.length; i++) {
      if (title.indexOf(realms[i]) >= 0) {
        return 3 + i;
      }
    }
    if (title.indexOf('金丹') >= 0) {
      return 2;
    }
    if (title.indexOf('筑基') >= 0) {
      return 1;
    }
    if (title.indexOf('练气') >= 0 || title.indexOf('炼气') >= 0) {
      return 0;
    }
    return -1;
  }

  static levelValue(): number {
    const title: string = AppStorage.get<string>('accLevelTitle') ?? '练气1层';
    const rIdx: number = SettingsStore.realmIndex(title);
    if (rIdx < 0) {
      return -1;
    }
    // 提取境界后的数字层数（支持阿拉伯数字与简单中文数字）
    const afterRealm: string = title.replace(/练气|炼气|筑基|金丹|元婴|化神|炼虚|合体|大乘|渡劫/g, '');
    const m: RegExpMatchArray | null = afterRealm.match(/(\d+)/);
    let layer: number = 1;
    if (m !== null && m.length > 1) {
      layer = Number(m[1]);
    } else {
      const cnNums: string[] = ['一', '二', '三', '四', '五', '六', '七', '八', '九', '十'];
      for (let i = 0; i < cnNums.length; i++) {
        if (afterRealm.indexOf(cnNums[i]) >= 0) {
          layer = i + 1;
          break;
        }
      }
    }
    if (isNaN(layer) || layer < 1) {
      layer = 1;
    }
    return rIdx * 9 + layer;
  }

  static isLinePrefUnlocked(): boolean {
    const lv: number = SettingsStore.levelValue();
    if (lv >= 0) {
      return lv >= 28;
    }
    // 解析不到时按高阶境界关键字兜底
    const title: string = AppStorage.get<string>('accLevelTitle') ?? '';
    return SettingsStore.realmIndex(title) >= 3;
  }
}

// 内容偏好的真实本地生效：青少年模式关键词过滤 + 内容折叠同剧去重。
export class SettingsFilter {
  private static bannedWords(): string[] {
    return ['限制级', '18禁', '18+', '成人影片', '色情', '伦理片', '激情伦理', '情欲', '三级片', '午夜诱惑'];
  }

  static filterCards(list: VideoCard[]): VideoCard[] {
    const teen: boolean = SettingsStore.teenModeOn();
    const fold: boolean = SettingsStore.foldContentOn();
    if (!teen && !fold) {
      return list;
    }
    const out: VideoCard[] = [];
    const seenKeys: Set<string> = new Set<string>();
    const words: string[] = SettingsFilter.bannedWords();
    for (let i = 0; i < list.length; i++) {
      const c: VideoCard = list[i];
      if (teen) {
        const text: string = c.title + ' ' + c.description + ' ' + c.remarks + ' ' + c.genres.join(' ');
        let hit: boolean = false;
        for (let j = 0; j < words.length; j++) {
          if (text.indexOf(words[j]) >= 0) {
            hit = true;
            break;
          }
        }
        if (hit) {
          continue;
        }
      }
      if (fold) {
        const key: string = c.workId.length > 0 ? c.workId : c.title;
        if (seenKeys.has(key)) {
          continue;
        }
        seenKeys.add(key);
      }
      out.push(c);
    }
    return out;
  }
}
