import { LengthMetrics } from '@kit.ArkUI';
import { GlassCircleBtn, GlassMat } from '../common/HdsGlass';
import { HOME_CHANNELS, HomeChannelItem } from '../data/Constants';

// 首页专用顶部页头（悬浮层渲染，HdsNavigation 保留但首页隐藏标题栏遮罩）：
// 展开态：左「首页」大标题 + 右上角唯一常驻搜索光感圆钮（无 AI 按钮）；
// 吸顶态：「首页」渐隐，下方原位胶囊行吸附到搜索圆钮同一水平线，
// 搜索圆钮全程固定不动，胶囊行右边部分隐藏到搜索圆钮身后（圆钮 zIndex 更高）。
@Component
export struct HomeHeaderBar {
  @Prop @Watch('onParamChange') sticky: boolean = false;
  @Prop @Watch('onParamChange') channel: string = 'recommend';
  @Prop topBarOpacity: number = 1;
  onSelect: (key: string) => void = (_key: string): void => {};
  onSearchTap: () => void = (): void => {};
  onAiTap: () => void = (): void => {};

  private stickyScroller: Scroller = new Scroller();

  private onParamChange(): void {
    if (this.sticky) {
      const target: number = this.pillScrollTarget(this.channel);
      setTimeout(() => {
        try {
          this.stickyScroller.scrollTo({
            xOffset: target,
            yOffset: 0,
            animation: { duration: 220, curve: Curve.EaseOut }
          });
        } catch (e) {
          // 忽略
        }
      }, 60);
    }
  }

  private pillEstWidth(label: string): number {
    return label.length * 16 + 19 + 6 + 34 + 10;
  }

  private pillScrollTarget(key: string): number {
    let prefix: number = 0;
    for (let i = 0; i < HOME_CHANNELS.length; i++) {
      if (HOME_CHANNELS[i].key === key) {
        break;
      }
      prefix += this.pillEstWidth(HOME_CHANNELS[i].label);
    }
    return Math.max(0, prefix - 20);
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 吸顶态页头底色：仅在吸顶后淡入深黑半实底，避免下方滚动文字/海报从胶囊间隙穿出干扰（展开态完全通透透海报）
      Column()
        .width('100%')
        .height(120)
        .backgroundColor('#F5050708')
        .opacity(this.sticky ? 1 : 0)
        .animation({ duration: 180, curve: Curve.EaseOut })
        .hitTestBehavior(HitTestMode.None)
        .zIndex(0)

      // 非吸顶态：左「首页」大标题（不单独放 AI 或搜索按钮，搜索圆钮复用下方常驻实例）
      Row() {
        Text('首页')
          .fontSize(29)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .textShadow({ radius: 12, color: '#80000000' })
      }
      .width('100%')
      .height(48)
      .padding({ left: 18 })
      .alignItems(VerticalAlign.Center)
      .margin({ top: 65.4 })
      .opacity(this.topBarOpacity)
      .translate({ y: -(1 - this.topBarOpacity) * 24 })
      .visibility(this.sticky || this.topBarOpacity <= 0.01 ? Visibility.Hidden : Visibility.Visible)
      .zIndex(1)

      // 吸顶态胶囊行：吸附到与搜索圆钮同一水平线；右端超出胶囊在圆钮左外侧平滑隐入页头背景（不生硬切断）
      Stack({ alignContent: Alignment.End }) {
        Row() {
          Scroll(this.stickyScroller) {
            Row({ space: 10 }) {
              ForEach(HOME_CHANNELS, (t: HomeChannelItem) => {
                this.pillItem(t)
              }, (t: HomeChannelItem) => 'sp_' + t.key)
            }
            .height(41.5)
            .alignItems(VerticalAlign.Center)
          }
          .layoutWeight(1)
          .height(41.5)
          .padding({ left: 20 })
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .align(Alignment.Start)
          .clip(true)
        }
        .width('100%')
        .height(41.5)
        .padding({ right: 68 })

        Column()
          .width(54)
          .height(46)
          .margin({ right: 68 })
          .linearGradient({
            angle: 90,
            colors: [['#00050708', 0.0], ['#70050708', 0.48], ['#FC050708', 1.0]]
          })
          .hitTestBehavior(HitTestMode.None)
      }
      .width('100%')
      .height(41.5)
      .margin({ top: 68.65 })
      .opacity(this.sticky ? 1 : 0)
      .visibility(this.sticky ? Visibility.Visible : Visibility.Hidden)
      .zIndex(2)

      // 唯一常驻搜索光感圆钮：固定在右上角，展开态与吸顶态位置完全不动，层级高于胶囊行
      Row() {
        GlassCircleBtn({
          iconRes: $r('app.media.ic_search'),
          btnSize: 42,
          glyphSize: 23,
          onTap: (): void => {
            this.onSearchTap();
          }
        })
      }
      .width('100%')
      .height(48)
      .justifyContent(FlexAlign.End)
      .alignItems(VerticalAlign.Center)
      .padding({ right: 15 })
      .margin({ top: 65.4 })
      .hitTestBehavior(HitTestMode.Transparent)
      .zIndex(3)
    }
    .width('100%')
  }

  @Builder
  pillItem(t: HomeChannelItem) {
    Row({ space: 6 }) {
      Image(t.icon)
        .width(19)
        .height(19)
        .objectFit(ImageFit.Contain)
        .fillColor(this.channel === t.key ? '#141414' : '#F0FFFFFF')
      Text(t.label)
        .fontSize(16)
        .fontWeight(this.channel === t.key ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.channel === t.key ? '#141414' : '#F7FFFFFF')
        .maxLines(1)
    }
    .height(41.5)
    .padding({ left: 17, right: 17 })
    .backgroundColor(this.channel === t.key ? '#ECE4E2E0' : '#14FFFFFF')
    .borderRadius(21)
    .border({
      width: this.channel !== t.key ? 0.8 : 0,
      color: '#36FFFFFF'
    })
    .systemMaterial(this.channel !== t.key ? GlassMat.pillGlass() : undefined)
    .animation({ duration: 160, curve: Curve.EaseOut })
    .onClick((): void => {
      this.onSelect(t.key);
    })
  }
}

// 官方 HdsNavigation 页头 stackBuilder 内的吸顶胶囊行：只渲染胶囊，搜索圆钮由官方 HDS menu 渲染
@Component
export struct PillsOnlyBar {
  @Prop @Watch('onChannelChange') channel: string = 'recommend';
  @Prop stickyMode: boolean = true;
  onSelect: (key: string) => void = (_key: string): void => {};
  private stickyScroller: Scroller = new Scroller();
  @State private wrapW: number = 300;

  private onChannelChange(): void {
    // 频道切换时平滑滚动到可见位置（纯动画连续位移，不瞬跳）
    const target: number = this.pillScrollTarget(this.channel);
    setTimeout(() => {
      try {
        this.stickyScroller.scrollTo({
          xOffset: target,
          yOffset: 0,
          animation: { duration: 280, curve: Curve.EaseOut }
        });
      } catch (e) {
      }
    }, 40);
  }

  private pillEstWidth(label: string): number {
    return label.length * 16 + 19 + 6 + 32 + 10;
  }

  private pillScrollTarget(key: string): number {
    let prefix: number = 0;
    for (let i = 0; i < HOME_CHANNELS.length; i++) {
      if (HOME_CHANNELS[i].key === key) {
        break;
      }
      prefix += this.pillEstWidth(HOME_CHANNELS[i].label);
    }
    return Math.max(0, prefix - 12);
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (!this.stickyMode) {
        // 未吸顶（原位展示）：完整显示胶囊，不做右端渐隐、不预留搜索钮空间
        Scroll(this.stickyScroller) {
          Row({ space: 10 }) {
            ForEach(HOME_CHANNELS, (t: HomeChannelItem) => {
              this.pillItem(t)
            }, (t: HomeChannelItem) => 'np_' + t.key)
          }
          .height(40)
          .padding({ left: 0, right: 16 })
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .height(40)
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .align(Alignment.Start)
        .fadingEdge(false)
      } else {
        // 已吸顶：胶囊行吸附到搜索圆钮同一行，右端在圆钮左侧平滑渐隐让位
        Scroll(this.stickyScroller) {
          Row({ space: 10 }) {
            ForEach(HOME_CHANNELS, (t: HomeChannelItem) => {
              this.pillItem(t)
            }, (t: HomeChannelItem) => 'op_' + t.key)
          }
          .height(40)
          .padding({ left: 60, right: 14 })
          .alignItems(VerticalAlign.Center)
        }
        .width(this.wrapW + 60)
        .height(40)
        .margin({ left: -60 })
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .align(Alignment.Start)
        .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(68) })
      }
    }
    .width('100%')
    .height(40)
    .clip(true)
    .onAreaChange((_o: Area, cur: Area) => {
      const w: number = Number(cur.width);
      if (w > 50 && Math.abs(w - this.wrapW) > 0.5) {
        this.wrapW = w;
      }
    })
  }

  @Builder
  pillItem(t: HomeChannelItem) {
    Row({ space: 6 }) {
      Image(t.icon)
        .width(18)
        .height(18)
        .objectFit(ImageFit.Contain)
        .fillColor(this.channel === t.key ? '#141414' : '#F2FFFFFF')
      Text(t.label)
        .fontSize(15.5)
        .fontWeight(this.channel === t.key ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.channel === t.key ? '#141414' : '#F7FFFFFF')
        .maxLines(1)
    }
    .height(40)
    .padding({ left: 16, right: 16 })
    .borderRadius(20)
    .clip(true)
    .backgroundColor(Color.Transparent)
    .systemMaterial(this.channel === t.key ? GlassMat.channelPillSelected() : GlassMat.pillGlass())
    .onClick((): void => {
      this.onSelect(t.key);
    })
  }
}
