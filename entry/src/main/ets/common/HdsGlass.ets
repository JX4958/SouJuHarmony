// 华为官方 UI Design Kit（@kit.UIDesignKit）与沉浸光感材质（uiMaterial）封装。
// 1) 沉浸式页头：HdsNavigation + ScrollEffectType.GRADIENT_BLUR（空间渐变模糊）+ BlurStrategy.ENABLE；
// 2) 玻璃圆钮：官方 uiMaterial.ImmersiveMaterial 材质（配合半透明底与细描边兜底）；
// 3) 底部悬浮光感页签：在 Index.ets 中通过 Tabs.barFloatingStyle({ systemMaterial }) 使用同一材质。
import { uiMaterial, LengthMetrics } from '@kit.ArkUI';
import {
  HdsNavigation,
  HdsNavigationTitleMode,
  HdsNavigationTitleBarOptions,
  TitleBarContentOptions,
  TitleBarStyleOptions,
  ScrollEffectType,
  BlurStrategy,
  DividerShowType
} from '@kit.UIDesignKit';
import { hdsMaterial } from '@kit.UIDesignKit';
import { IconStyleMode } from '@kit.UIDesignKit';
import { Theme } from './Theme';
import { PillsOnlyBar } from '../components/HomeHeaderBar';
import { Router } from './Router';

export class GlassMat {
  private static probed: boolean = false;
  private static ok: boolean = false;

  static supported(): boolean {
    if (!GlassMat.probed) {
      GlassMat.probed = true;
      try {
        GlassMat.ok = uiMaterial.isImmersiveMaterialSupported();
      } catch (e) {
        GlassMat.ok = false;
      }
    }
    return GlassMat.ok;
  }

  // 顶部玻璃圆钮材质：官方 ULTRA_THIN 高透折射，极低白雾避免磨砂感（点按光感为品牌青色）
  static circleButton(): uiMaterial.ImmersiveMaterial | undefined {
    if (!GlassMat.supported()) {
      return undefined;
    }
    return new uiMaterial.ImmersiveMaterial({
      style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
      materialColor: '#8C050708',
      applyShadow: false,
      interactive: true,
      lightEffect: { color: '#B367E8F9' }
    });
  }

  // 吸顶独立胶囊玻璃材质：与底部悬浮光感导航栏同款 ULTRA_THIN 高透参数（深青黑透底不起白雾）
  static pillGlass(): uiMaterial.ImmersiveMaterial | undefined {
    if (!GlassMat.supported()) {
      return undefined;
    }
    return new uiMaterial.ImmersiveMaterial({
      style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
      materialColor: '#8C050708',
      applyShadow: false,
      interactive: true,
      lightEffect: { color: '#B367E8F9' }
    });
  }

  // 频道菜单未选中胶囊光感材质：官方 ImmersiveMaterial 深灰玻璃混色（黑底上也显玻璃实体轮廓，海报/模糊区透出折射色彩，按压缩放光效）
  static channelPillUnselected(): uiMaterial.ImmersiveMaterial | undefined {
    if (!GlassMat.supported()) {
      return undefined;
    }
    return new uiMaterial.ImmersiveMaterial({
      style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
      materialColor: '#5932363C',
      applyShadow: false,
      interactive: true,
      lightEffect: { color: '#B367E8F9' }
    });
  }

  // 频道菜单选中胶囊光感材质：奶白高亮官方 ImmersiveMaterial（不关 systemMaterial，同样带光感折射与按压光效形变）
  static channelPillSelected(): uiMaterial.ImmersiveMaterial | undefined {
    if (!GlassMat.supported()) {
      return undefined;
    }
    return new uiMaterial.ImmersiveMaterial({
      style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
      materialColor: '#D8F2ECEB',
      applyShadow: false,
      interactive: true,
      lightEffect: { color: '#B367E8F9' }
    });
  }

  // 底部悬浮 Tabs 光感材质（官方 ULTRA_THIN 玻璃 + 深青黑半透明底 + 青色点按光感）
  static tabBar(): uiMaterial.ImmersiveMaterial | undefined {
    if (!GlassMat.supported()) {
      return undefined;
    }
    return new uiMaterial.ImmersiveMaterial({
      style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
      materialColor: '#8C050708',
      applyShadow: false,
      interactive: true,
      lightEffect: { color: '#B367E8F9' }
    });
  }
}

// 官方光感材质玻璃圆钮（叠加半透明底色保证任何机型可见）
@Component
export struct GlassCircleBtn {
  @Prop iconRes: Resource = $r('app.media.ic_search');
  @Prop btnSize: number = 40;
  @Prop glyphSize: number = 20;
  @Prop showRing: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Stack() {
      Image(this.iconRes)
        .width(this.glyphSize)
        .height(this.glyphSize)
        .objectFit(ImageFit.Contain)
    }
    .width(this.btnSize)
    .height(this.btnSize)
    .borderRadius(this.btnSize / 2)
    .clip(true)
    .backgroundColor(Color.Transparent)
    .systemMaterial(GlassMat.circleButton())
    .border(this.showRing ? { width: 1, color: '#45FFFFFF' } : { width: 0, color: Color.Transparent })
    .onClick((): void => {
      this.onTap();
    })
  }
}

@Component
export struct HdsGlassScaffold {
  @Prop title: string = '';
  @Prop titleSize: number = 30;
  @Prop showBack: boolean = false;
  // 右侧按钮组：'home' = AI + 搜索；'search' = 单个搜索；'none' = 无
  @Prop rightKind: string = 'search';
  // 背景氛围色（默认近黑）
  @Prop bgColor: string = Theme.BG;
  @Prop headerBg: string = '#59050708';
  // 为 true 时官方页头仅保留 GRADIENT_BLUR 渐变模糊层，不渲染文字按钮且不拦截触摸（供自定义吸顶胶囊层使用）
  @Prop barPassthrough: boolean = false;
  @Prop headerKind: string = 'default';
  @Prop headerSticky: boolean = false;
  @Prop headerChannel: string = 'recommend';
  @Prop headerAlpha: number = 1;
  @Prop headerBlurRatio: number = 1;
  @Prop glassBlurBar: boolean = false;
  @Prop headerPillsY: number = -1;
  onHeaderChannel: (key: string) => void = (_key: string): void => {};
  @StorageProp('topPad') topPad: number = 36;
  @StorageProp('accUnreadNotice') accUnreadNotice: boolean = false;

  onBack: () => void = (): void => { Router.back(); };
  onAi: () => void = (): void => { Router.focusAi(); };
  onSearch: () => void = (): void => { Router.focusAi(); };
  onBell: () => void = (): void => { Router.pushSub('notice'); };
  onCompose: () => void = (): void => {};
  onHistory: () => void = (): void => {};
  onBackIntercept: (() => boolean) | undefined = undefined;
  @BuilderParam body: () => void = this.defaultBody;

  @Builder
  defaultBody() {
  }

  private titleBarOpts(): HdsNavigationTitleBarOptions {
    const isPills: boolean = this.headerKind === 'pills';
    const content: TitleBarContentOptions = {
      title: { mainTitle: '' },
      divider: { showType: DividerShowType.OFF },
      stackBuilder: (): void => { this.barContent(); }
    };
    const ratio: number = Math.max(0, Math.min(1, this.headerBlurRatio));
    if (this.headerKind !== 'pills') {
      // 非首页吸顶胶囊页头：使用官方 GRADIENT_BLUR 滚动效果（enableScrollEffect=true）。
      // originalStyle 滚动偏移为 0 时 blurRadius=0、maskExtraHeight=0（未上滑完全不模糊、无下方模糊带）；
      // 上滑后在 blurEffectiveStartOffset~EndOffset 内平滑过渡到官方渐变模糊，范围用 maskExtraHeight 收窄。
      const styleDefault: TitleBarStyleOptions = {
        blurStrategy: BlurStrategy.ENABLE,
        scrollEffectOpts: {
          enableScrollEffect: true,
          scrollEffectType: ScrollEffectType.GRADIENT_BLUR,
          enableRefreshOffsetChange: false,
          blurEffectiveStartOffset: LengthMetrics.vp(16),
          blurEffectiveEndOffset: LengthMetrics.vp(72)
        },
        originalStyle: {
          backgroundStyle: {
            blurRadius: 0,
            maskExtraHeight: 0
          },
          contentStyle: {
            titleStyle: {
              mainTitleColor: '#FFFFFF'
            }
          }
        },
        scrollEffectStyle: {
          backgroundStyle: {
            blurRadius: 18,
            maskExtraHeight: 6
          },
          contentStyle: {
            titleStyle: {
              mainTitleColor: '#FFFFFF'
            }
          }
        }
      };
      return {
        padding: { start: LengthMetrics.vp(0), end: LengthMetrics.vp(0) },
        avoidLayoutSafeArea: true,
        enableComponentSafeArea: false,
        style: styleDefault,
        content: content
      };
    }
    const blurR: number = Math.round(22 * ratio * 10) / 10;
    const style: TitleBarStyleOptions = {
      blurStrategy: ratio <= 0.01 ? BlurStrategy.DISABLE : BlurStrategy.ENABLE,
      scrollEffectOpts: {
        enableScrollEffect: false,
        scrollEffectType: ScrollEffectType.GRADIENT_BLUR,
        enableRefreshOffsetChange: false
      },
      originalStyle: {
        backgroundStyle: {
          blurRadius: blurR
        },
        contentStyle: {
          titleStyle: {
            mainTitleColor: '#FFFFFF'
          }
        }
      },
      scrollEffectStyle: {
        backgroundStyle: {
          blurRadius: blurR
        },
        contentStyle: {
          titleStyle: {
            mainTitleColor: '#FFFFFF'
          }
        }
      }
    };
    return {
      padding: { start: LengthMetrics.vp(0), end: LengthMetrics.vp(0) },
      avoidLayoutSafeArea: true,
      enableComponentSafeArea: false,
      style: style,
      content: content
    };
  }

  @Builder
  barContent() {
    if (this.headerKind === 'pills') {
      Stack({ alignContent: Alignment.TopStart }) {
        Row() {
          Text('首页')
            .fontSize(28)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .opacity(this.headerAlpha)
            .translate({ x: 0, y: -(1 - this.headerAlpha) * 20 })
            .visibility(this.headerAlpha <= 0.01 ? Visibility.Hidden : Visibility.Visible)
            .hitTestBehavior(HitTestMode.None)
        }
        .width('100%')
        .height(56)
        .padding({ left: 16 })
        .alignItems(VerticalAlign.Center)

        // 唯一胶囊行：位于 HDS stackBuilder 内保证官方 systemMaterial 光感材质正常渲染，按滚动连续 translate 吸顶
        if (this.headerPillsY >= 0) {
          Row() {
            PillsOnlyBar({
              channel: this.headerChannel,
              stickyMode: this.headerSticky,
              onSelect: (key: string): void => {
                this.onHeaderChannel(key);
              }
            })
          }
          .width('100%')
          .height(40)
          .padding({ right: this.headerSticky ? 62 : 0 })
          .translate({ x: 0, y: this.headerPillsY })
          .zIndex(5)
        }

        // 常驻搜索光感圆钮：固定在右上角（圆心屏幕 Y = topPad + 28vp），层级高于胶囊行
        Row() {
          GlassCircleBtn({
            iconRes: $r('app.media.ic_search'),
            btnSize: 40,
            glyphSize: 20,
            onTap: (): void => {
              this.onSearch();
            }
          })
        }
        .width('100%')
        .height(56)
        .padding({ right: 16 })
        .justifyContent(FlexAlign.End)
        .alignItems(VerticalAlign.Center)
        .hitTestBehavior(HitTestMode.Transparent)
        .zIndex(10)
      }
      .width('100%')
      .height(56)
      .padding({ left: 16 })
      .clip(false)
    } else if (this.glassBlurBar) {
      Stack({ alignContent: Alignment.TopStart }) {
        Column()
          .width('100%')
          .height('100%')
          .backdropBlur(Math.round(Math.max(0, Math.min(1, this.headerBlurRatio)) * 50))
          .backgroundColor('rgba(8, 14, 18, ' + (0.55 * Math.max(0, Math.min(1, this.headerBlurRatio))).toFixed(3) + ')')
        this.headerButtonRow()
      }
      .width('100%')
      .height(56)
    } else {
      this.headerButtonRow()
    }
  }

  @Builder
  headerButtonRow() {
      Row() {
        if (this.showBack) {
          GlassCircleBtn({
            iconRes: $r('app.media.ic_back'),
            btnSize: 38,
            glyphSize: 19,
            onTap: (): void => {
              this.onBack();
            }
          })
            .margin({ right: 10 })
        }

        Text(this.title)
          .fontSize(this.titleSize)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        if (this.rightKind === 'home') {
          Row({ space: 10 }) {
            GlassCircleBtn({
              iconRes: $r('app.media.ic_ai'),
              btnSize: 38,
              glyphSize: 20,
              onTap: (): void => {
                this.onAi();
              }
            })
            GlassCircleBtn({
              iconRes: $r('app.media.ic_search'),
              btnSize: 38,
              glyphSize: 20,
              onTap: (): void => {
                this.onSearch();
              }
            })
          }
        } else if (this.rightKind === 'search') {
          GlassCircleBtn({
            iconRes: $r('app.media.ic_search'),
            btnSize: 38,
            glyphSize: 20,
            onTap: (): void => {
              this.onSearch();
            }
          })
        } else if (this.rightKind === 'bell') {
          Stack({ alignContent: Alignment.TopEnd }) {
            GlassCircleBtn({
              iconRes: $r('app.media.ic_bell'),
              btnSize: 38,
              glyphSize: 20,
              onTap: (): void => {
                this.onBell();
              }
            })
            if (this.accUnreadNotice) {
              Circle()
                .width(8)
                .height(8)
                .fill('#FF5B5B')
                .margin({ right: 3, top: 3 })
            }
          }
          .width(38)
          .height(38)
        } else if (this.rightKind === 'compose') {
          Row({ space: 10 }) {
            GlassCircleBtn({
              iconRes: $r('app.media.ic_history'),
              btnSize: 38,
              glyphSize: 19,
              onTap: (): void => {
                this.onHistory();
              }
            })
            GlassCircleBtn({
              iconRes: $r('app.media.ic_compose'),
              btnSize: 38,
              glyphSize: 19,
              onTap: (): void => {
                this.onCompose();
              }
            })
          }
        }
      }
      .width('100%')
      .height(56)
      .padding({ left: 20, right: 16 })
      .alignItems(VerticalAlign.Center)
  }

  build() {
    Navigation() {
      NavDestination() {
        HdsNavigation() {
          Stack({ alignContent: Alignment.Top }) {
            Column() {
              this.body()
            }
            .width('100%')
            .height('100%')
          }
          .width('100%')
          .height('100%')
        }
        .mode(NavigationMode.Stack)
        .titleMode(HdsNavigationTitleMode.MINI)
        .hideBackButton(true)
        .hideToolBar(true)
        .hideTitleBar(false)
        .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP])
        .titleBar(this.titleBarOpts())
        .width('100%')
        .height('100%')
        .backgroundColor(this.bgColor)
      }
      .hideTitleBar(true)
      .hideBackButton(true)
      .hideToolBar(true)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP])
      .onBackPressed((): boolean => {
        return false;
      })
      .backgroundColor(this.bgColor)
    }
    .mode(NavigationMode.Stack)
    .hideTitleBar(true)
    .hideToolBar(true)
    .hideBackButton(true)
    .backgroundColor(this.bgColor)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP])
  }
}


// 透明官方光感容器：通过 HdsNavigation 的 stackBuilder 提供官方 uiMaterial 材质环境，
// 标题栏与页面背景全透明、无模糊，内部 stackBuilder 子组件按原位置悬浮并保留完整点击。
@Component
export struct GlassMaterialBar {
  @Prop barHeight: number = 56;
  @BuilderParam content: () => void = this.defaultContent;

  @Builder
  defaultContent() {
  }

  @Builder
  barSlot() {
    Row() {
      this.content()
    }
    .width('100%')
    .height(this.barHeight)
  }

  build() {
    HdsNavigation() {
    }
    .mode(NavigationMode.Stack)
    .hideBackButton(true)
    .hideToolBar(true)
    .hideTitleBar(false)
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .width('100%')
    .height(this.barHeight)
    .titleMode(HdsNavigationTitleMode.MINI)
    .titleBar({
      padding: { start: LengthMetrics.vp(0), end: LengthMetrics.vp(0) },
      avoidLayoutSafeArea: false,
      enableComponentSafeArea: false,
      style: {
        blurStrategy: BlurStrategy.DISABLE,
        scrollEffectOpts: { enableScrollEffect: false, scrollEffectType: ScrollEffectType.GRADIENT_BLUR },
        originalStyle: { backgroundStyle: { backgroundColor: '#00000000', blurRadius: 0 } }
      },
      content: {
        title: { mainTitle: '' },
        divider: { showType: DividerShowType.OFF },
        stackBuilder: (): void => { this.barSlot(); }
      }
    })
    .backgroundColor(Color.Transparent)
    .clip(false)
  }
}

// 普通页面或弹窗（非外层 HdsNavigation 内部）使用的官方沉浸光感圆钮。
// 内部自带 HdsNavigation stackBuilder 容器，确保 systemMaterial 玻璃圆底在任何位置都能真实渲染；
// 外层尺寸严格约束为 btnSize，避免 HdsNavigation 撑满宽度。
@Component
export struct GlassCircle {
  @Prop iconRes: Resource = $r('app.media.ic_search');
  @Prop btnSize: number = 40;
  @Prop glyphSize: number = 20;
  onTap: () => void = (): void => {};

  @Builder
  circleContent() {
    GlassCircleBtn({ iconRes: this.iconRes, btnSize: this.btnSize, glyphSize: this.glyphSize, showRing: false, onTap: this.onTap })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      GlassMaterialBar({ barHeight: 56, content: (): void => { this.circleContent(); } })
        .width(this.btnSize)
        .height(56)
        .position({ x: 0, y: -((56 - this.btnSize) / 2) })
    }
    .width(this.btnSize)
    .height(this.btnSize)
    .clip(false)
  }
}
