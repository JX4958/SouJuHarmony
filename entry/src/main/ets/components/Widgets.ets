// 通用视觉组件：仿华为视频鸿蒙版的圆角海报卡、横版大卡、节标题、圆形图标按钮、标签胶囊。
import { Theme } from '../common/Theme';
import { Router } from '../common/Router';
import { GlassMat } from '../common/HdsGlass';

// 竖版海报卡（2:3），角标显示 remark（如「更新至30集」「高清」）。宽度撑满父容器。
@Component
export struct PosterCard {
  @Prop posterUrl: string = '';
  @Prop title: string = '';
  @Prop sub: string = '';
  @Prop badge: string = '';
  @StorageProp('heroHideTick') hideTick: number = 0;
  onTap: () => void = (): void => {
  };
  private imgX: number = 0;
  private imgY: number = 0;
  private imgW: number = 0;
  private imgH: number = 0;

  build() {
    Column() {
      Stack({ alignContent: Alignment.TopStart }) {
        Image(this.posterUrl)
          .width('100%')
          .aspectRatio(0.68)
          .objectFit(ImageFit.Cover)
          .borderRadius(10)
          .backgroundColor(Theme.CARD)
          .alt($r('app.media.app_icon'))
        if (this.badge.length > 0) {
          Text(this.badge)
            .fontSize(10)
            .fontColor(Theme.BADGE_TEXT)
            .backgroundColor(Theme.BADGE_BG)
            .borderRadius(6)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .margin({ left: 6, top: 6 })
            .maxLines(1)
        }
      }
      .width('100%')
      .onAreaChange((oldVal: Area, newVal: Area): void => {
        this.imgX = Router.toVp(newVal.globalPosition.x);
        this.imgY = Router.toVp(newVal.globalPosition.y);
        this.imgW = Router.toVp(newVal.width);
        this.imgH = Router.toVp(newVal.height);
      })

      Text(this.title)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.TEXT)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .margin({ top: 6 })

      if (this.sub.length > 0) {
        Text(this.sub)
          .fontSize(11)
          .fontColor(Theme.TEXT_3)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .margin({ top: 2 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .onClick((event: ClickEvent): void => {
      // 点击瞬间用事件自带面积校正源矩形（列表滚动后 onAreaChange 缓存会过期）
      let sx: number = this.imgX;
      let sy: number = this.imgY;
      let sw: number = this.imgW;
      let sh: number = this.imgH;
      if (event !== undefined && event.target !== undefined && event.target.area !== undefined) {
        const a: Area = event.target.area;
        const aw: number = Router.toVp(a.width);
        const ax: number = Router.toVp(a.globalPosition.x);
        const ay: number = Router.toVp(a.globalPosition.y);
        if (aw > 8 && ay > 0) {
          sx = ax;
          sy = ay;
          sw = aw;
          sh = Math.round(aw / 0.68);
        }
      }
      Router.setHeroSource(this.posterUrl, sx, sy, sw, sh, 10);
      this.onTap();
    })
  }
}

// 横版大卡（16:9），用于「猜你想追 / 大家都在看」式横向滚动。
@Component
export struct WideCard {
  @Prop imageUrl: string = '';
  @Prop title: string = '';
  @Prop sub: string = '';
  @Prop badge: string = '';
  @StorageProp('heroHideTick') hideTick: number = 0;
  onTap: () => void = (): void => {
  };
  private imgX: number = 0;
  private imgY: number = 0;
  private imgW: number = 0;
  private imgH: number = 0;

  build() {
    Column() {
      Stack({ alignContent: Alignment.BottomEnd }) {
        Image(this.imageUrl)
          .width(250)
          .height(140)
          .objectFit(ImageFit.Cover)
          .borderRadius(10)
          .backgroundColor(Theme.CARD)
          .alt($r('app.media.app_icon'))
        // 底部渐变压暗，保证角标可读
        Column()
          .width(250)
          .height(56)
          .borderRadius({ bottomLeft: 10, bottomRight: 10 })
          .linearGradient({
            angle: 180,
            colors: [['#00000000', 0.0], ['#B3000000', 1.0]]
          })
        if (this.badge.length > 0) {
          Text(this.badge)
            .fontSize(10)
            .fontColor(Theme.BADGE_TEXT)
            .backgroundColor(Theme.BADGE_BG)
            .borderRadius(6)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .margin({ right: 8, bottom: 8 })
            .maxLines(1)
        }
      }
      .width(250)
      .height(140)
      .onAreaChange((oldVal: Area, newVal: Area): void => {
        this.imgX = Router.toVp(newVal.globalPosition.x);
        this.imgY = Router.toVp(newVal.globalPosition.y);
        this.imgW = Router.toVp(newVal.width);
        this.imgH = Router.toVp(newVal.height);
      })

      Text(this.title)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.TEXT)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width(250)
        .margin({ top: 7 })

      if (this.sub.length > 0) {
        Text(this.sub)
          .fontSize(11)
          .fontColor(Theme.TEXT_3)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width(250)
          .margin({ top: 2 })
      }
    }
    .width(250)
    .alignItems(HorizontalAlign.Start)
    .onClick((event: ClickEvent): void => {
      let sx: number = this.imgX;
      let sy: number = this.imgY;
      let sw: number = this.imgW;
      let sh: number = this.imgH;
      if (event !== undefined && event.target !== undefined && event.target.area !== undefined) {
        const a: Area = event.target.area;
        const aw: number = Router.toVp(a.width);
        const ax: number = Router.toVp(a.globalPosition.x);
        const ay: number = Router.toVp(a.globalPosition.y);
        if (aw > 8 && ay > 0) {
          sx = ax;
          sy = ay;
          sw = aw;
          sh = 140;
        }
      }
      Router.setHeroSource(this.imageUrl, sx, sy, sw, sh, 10);
      this.onTap();
    })
  }
}

// 节标题：左侧大标题 + 副标题，右侧「更多 >」
@Component
export struct SectionHeader {
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop more: string = '';
  onMore: () => void = (): void => {
  };

  build() {
    Row() {
      Column() {
        Text(this.title)
          .fontSize(19)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.TEXT)
        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(11)
            .fontColor(Theme.TEXT_3)
            .margin({ top: 2 })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.more.length > 0) {
        Row() {
          Text(this.more)
            .fontSize(12)
            .fontColor(Theme.TEXT_3)
          Image($r('app.media.ic_right'))
            .width(12)
            .height(12)
            .fillColor(Theme.TEXT_3)
            .margin({ left: 1 })
        }
        .onClick((): void => {
          this.onMore();
        })
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: Theme.PAGE_PAD, right: Theme.PAGE_PAD })
  }
}

// 圆形图标按钮（顶部搜索圆钮、返回圆钮）
@Component
export struct CircleIconButton {
  @Prop iconRes: Resource = $r('app.media.ic_search');
  @Prop btnSize: number = 38;
  @Prop glyphSize: number = 20;
  @Prop bgColor: string = '#1FFFFFFF';
  @Prop iconColor: string = '#FFFFFF';
  onTap: () => void = (): void => {
  };

  build() {
    Stack() {
      Image(this.iconRes)
        .width(this.glyphSize)
        .height(this.glyphSize)
        .fillColor(this.iconColor)
    }
    .width(this.btnSize)
    .height(this.btnSize)
    .borderRadius(this.btnSize / 2)
    .clip(true)
    .backgroundColor(Color.Transparent)
    .systemMaterial(GlassMat.circleButton())
    .onClick((): void => {
      this.onTap();
    })
  }
}

// 内容加载中
@Component
export struct LoadingBlock {
  @Prop text: string = '正在加载…';

  build() {
    Column() {
      LoadingProgress()
        .width(34)
        .height(34)
        .color(Theme.ACCENT)
      Text(this.text)
        .fontSize(12)
        .fontColor(Theme.TEXT_3)
        .margin({ top: 10 })
    }
    .width('100%')
    .padding({ top: 36, bottom: 36 })
    .justifyContent(FlexAlign.Center)
  }
}

// 空态 / 错误态：一句提示 + 可选操作按钮
@Component
export struct HintBlock {
  @Prop title: string = '';
  @Prop desc: string = '';
  @Prop actionText: string = '';
  onAction: () => void = (): void => {
  };

  build() {
    Column() {
      Text(this.title)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.TEXT_2)
      if (this.desc.length > 0) {
        Text(this.desc)
          .fontSize(12)
          .fontColor(Theme.TEXT_3)
          .margin({ top: 6 })
          .textAlign(TextAlign.Center)
      }
      if (this.actionText.length > 0) {
        Text(this.actionText)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.TEXT)
          .backgroundColor(Theme.CARD_HI)
          .borderRadius(18)
          .padding({ left: 20, right: 20, top: 8, bottom: 8 })
          .margin({ top: 16 })
          .onClick((): void => {
            this.onAction();
          })
      }
    }
    .width('100%')
    .padding({ top: 40, bottom: 40, left: 24, right: 24 })
    .justifyContent(FlexAlign.Center)
  }
}