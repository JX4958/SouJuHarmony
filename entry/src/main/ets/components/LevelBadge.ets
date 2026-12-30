// 官方等级徽章与成长进度卡：徽章图标直接取自搜剧AI官方雪碧图（5 行 9 列，每格 24x24），
// 成长卡 1:1 对齐官方侧边栏成长卡（徽章 + 等级名 + 渐变进度条 + 百分比 + 问号权益 + 成长/剩余词元 + 升级预测）。

export function iconRowCol(iconKey: string): number[] {
  const names: string[] = ['lianqi', 'zhuji', 'jindan', 'yuanying', 'huashen'];
  const parts: string[] = iconKey.split('-');
  if (parts.length !== 2) {
    return [0, 0];
  }
  const row: number = names.indexOf(parts[0]);
  const col: number = parseInt(parts[1], 10) - 1;
  if (row < 0 || isNaN(col) || col < 0 || col > 8) {
    return [0, 0];
  }
  return [row, col];
}

@Component
export struct LevelBadge {
  @Prop @Watch('onIconKeyChange') iconKey: string = 'lianqi-1';
  @Prop badgeSize: number = 30;
  @State private row: number = 0;
  @State private col: number = 0;

  aboutToAppear(): void {
    const rc: number[] = iconRowCol(this.iconKey);
    this.row = rc[0];
    this.col = rc[1];
  }

  private onIconKeyChange(): void {
    const rc: number[] = iconRowCol(this.iconKey);
    this.row = rc[0];
    this.col = rc[1];
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Image($r('app.media.level_sprite'))
        .width(this.badgeSize * 9)
        .height(this.badgeSize * 5)
        .objectFit(ImageFit.Fill)
        .position({ x: -this.col * this.badgeSize, y: -this.row * this.badgeSize })
    }
    .width(this.badgeSize)
    .height(this.badgeSize)
    .clip(true)
  }
}

// 官方成长进度卡（问号按钮回调打开等级权益面板）
@Component
export struct GrowthCard {
  @StorageLink('accLevelTitle') levelTitle: string = '练气1层';
  @StorageLink('accIconKey') iconKey: string = 'lianqi-1';
  @StorageLink('accGrowthText') growthText: string = '0';
  @StorageLink('accGrowthPct') pct: number = 0;
  @StorageLink('accTokensText') tokensText: string = '—';
  @StorageLink('accProjText') projText: string = '';
  @StorageLink('accAuthed') authed: boolean = false;
  onOpenBenefits: () => void = (): void => {};
  onOpenLogin: () => void = (): void => {};

  build() {
    Column() {
      // 第一行：等级徽章 + 等级名 + 渐变进度条 + 百分比 + 问号
      Row({ space: 8 }) {
        LevelBadge({ iconKey: this.iconKey, badgeSize: 30 })

        Text(this.levelTitle)
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor('#F4FBFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: 88 })

        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width('100%')
            .height(6)
            .borderRadius(3)
            .backgroundColor('#262E33')
          Row()
            .width(`${Math.max(3, Math.min(100, this.pct))}%`)
            .height(6)
            .borderRadius(3)
            .linearGradient({
              angle: 90,
              colors: [['#67E8F9', 0.0], ['#7BD3F7', 0.5], ['#B08CFF', 1.0]]
            })
        }
        .height(6)
        .layoutWeight(1)

        Text(`${this.pct}%`)
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor('#67E8F9')

        // 等级权益说明按钮（官方 size-7 圆角按钮）
        Text('?')
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor('#CFECEF')
          .textAlign(TextAlign.Center)
          .width(26)
          .height(26)
          .borderRadius(13)
          .backgroundColor('#14262B')
          .border({ width: 1, color: '#3367E8F9' })
          .onClick((): void => {
            this.onOpenBenefits();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // 第二行：成长值 + 剩余词元
      Row() {
        Text('⚡ 成长 ' + this.growthText)
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor('#A8C8CE')
          .layoutWeight(1)
        Text('剩余 ' + this.tokensText + ' 词元')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor('#A8C8CE')
      }
      .width('100%')
      .margin({ top: 8 })

      // 第三行：升级预测（未登录时点击直接弹登录面板）
      Text(this.projText)
        .fontSize(10.5)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.authed ? '#8FB4BB' : '#67E8F9')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .margin({ top: 4 })
        .onClick((): void => {
          if (!this.authed) {
            this.onOpenLogin();
          } else {
            this.onOpenBenefits();
          }
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 14, right: 14, top: 12, bottom: 11 })
    .backgroundColor('#0E171B')
    .borderRadius(14)
    .border({ width: 1, color: '#1F67E8F9' })
  }
}
