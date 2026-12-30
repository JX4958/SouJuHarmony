// 视觉规范：安卓原版（搜剧AI）同款深色主题 + 华为视频式沉浸式布局。
// 色值取自搜剧AI官方前端 .dark 主题变量与 manifest（#67E8F9 青色主色 / #050708 背景 / #0B1114 卡片）。
export class Theme {
  // 页面与卡片底色（官方 --background / --card / --secondary）
  static readonly BG: string = '#050708';
  static readonly BG_ELEV: string = '#0B1114';
  static readonly CARD: string = '#0B1114';
  static readonly CARD_HI: string = '#10181C';
  static readonly LINE: string = '#1AF4FBFF';
  // 文字（官方 --foreground / --muted-foreground）
  static readonly TEXT: string = '#F4FBFF';
  static readonly TEXT_2: string = '#94F4FBFF';
  static readonly TEXT_3: string = '#73F4FBFF';
  // 强调色（安卓原版青色 --primary）
  static readonly ACCENT: string = '#67E8F9';
  static readonly ACCENT_DEEP: string = '#22D3EE';
  static readonly ACCENT_TEXT: string = '#031114';
  static readonly ACCENT_SOFT: string = '#1F67E8F9';
  // 角标
  static readonly BADGE_BG: string = '#B3050708';
  static readonly BADGE_TEXT: string = '#F4FBFF';
  // 尺寸与会员点缀金（CSS 内 #f3c869）
  static readonly PAGE_PAD: number = 16;
  static readonly TAB_BAR_H: number = 58;
  static readonly GOLD: string = '#F3C869';
}
