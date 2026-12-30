// 华为视频风首页专用原生卡片组件：所有海报点击均采集自身屏幕矩形并触发卡片伸缩转场（stretch）。
import { promptAction } from '@kit.ArkUI';
import { Theme } from '../common/Theme';
import { Router } from '../common/Router';
import { VideoCard, emptyCard } from '../model/Models';

export function posterBadge(c: VideoCard, override: string = ''): string {
  if (override.length > 0) {
    return override;
  }
  const r: string = c.remarks.trim();
  if (r.length > 0 && r.length <= 12) {
    return r;
  }
  return '';
}

export function shortBlurb(c: VideoCard, maxLen: number = 15): string {
  const d: string = c.description.replace(/\s+/g, '').trim();
  if (d.length > 4) {
    return d.length > maxLen ? d.substring(0, maxLen) : d;
  }
  if (c.actors.length >= 2) {
    return c.actors[0] + '、' + c.actors[1] + '主演';
  }
  if (c.actors.length === 1) {
    return c.actors[0] + '主演 · ' + (c.genres.length > 0 ? c.genres[0] : '精选');
  }
  if (c.genres.length > 0) {
    return c.genres.slice(0, 2).join(' · ');
  }
  return c.kindLabel + ' · 精选';
}

export function cornerBadgeText(c: VideoCard, override: string = ''): string {
  if (override.length > 0) {
    return override;
  }
  const r: string = c.remarks.trim();
  if (r.length > 0 && r.length <= 10) {
    return r;
  }
  const score: string = (7.5 + (c.heatValue % 14) * 0.1).toFixed(1);
  return score + '分';
}

export class ReserveStore {
  private static key(): string {
    return 'reservedIdsStr';
  }
  static init(): void {
    if (AppStorage.get<number>('reservedTick') === undefined) {
      AppStorage.setOrCreate<number>('reservedTick', 0);
    }
    if (AppStorage.get<string>(ReserveStore.key()) === undefined) {
      AppStorage.setOrCreate<string>(ReserveStore.key(), '');
    }
  }
  static ids(): string[] {
    const raw: string = AppStorage.get<string>(ReserveStore.key()) ?? '';
    return raw.length > 0 ? raw.split(',') : [];
  }
  static has(id: string): boolean {
    return ReserveStore.ids().indexOf(id) >= 0;
  }
  static toggle(id: string): boolean {
    if (id.length === 0) {
      return false;
    }
    const list: string[] = ReserveStore.ids();
    const idx: number = list.indexOf(id);
    let now: boolean = false;
    if (idx >= 0) {
      list.splice(idx, 1);
      now = false;
    } else {
      list.push(id);
      now = true;
    }
    AppStorage.setOrCreate<string>(ReserveStore.key(), list.join(','));
    AppStorage.setOrCreate<number>('reservedTick', (AppStorage.get<number>('reservedTick') ?? 0) + 1);
    try {
      promptAction.showToast({ message: now ? '已加入预约，上线后可优先观看' : '已取消预约', duration: 1600 });
    } catch (e) {
      // 忽略
    }
    return now;
  }
}

// 通用卡片点击打开详情（stretch 卡片伸缩）
export function openCardStretch(cover: string, id: string, x: number, y: number, w: number, h: number, r: number = 10): void {
  if (id.length === 0) {
    return;
  }
  Router.setHeroSource(cover, x, y, w, h, r, 'stretch');
  Router.pushDetail(id);
}

// 区分「点单条影片进详情」与「点整张榜卡进榜单页」的防冒泡误触保护
export class RankTapGuard {
  static lastRowMs: number = 0;
  static markRow(): void {
    RankTapGuard.lastRowMs = Date.now();
  }
  static isRowTap(): boolean {
    return Date.now() - RankTapGuard.lastRowMs < 450;
  }
}

function openRankBoardPage(title: string, over: string, kind: string, genre: string, year: string,
  x: number, y: number, w: number, h: number, entries: RankEntry[]): void {
  if (RankTapGuard.isRowTap()) {
    return;
  }
  let cover: string = '';
  if (entries.length > 0) {
    const c: VideoCard = entries[0].card;
    cover = c.backdropUrl.length > 0 ? c.backdropUrl : (c.carouselUrl.length > 0 ? c.carouselUrl : c.posterUrl);
  }
  AppStorage.setOrCreate<string>('rankBoardCover', cover);
  Router.pushRankDetail(title, over, kind, genre, year, 'heat_desc', x, y, w, h);
}

// 节标题（仿华为视频：大号粗体标题 + 右侧更多 >）
@Component
export struct HwSectionTitle {
  @Prop title: string = '';
  @Prop rightText: string = '更多';
  @Prop showRight: boolean = true;
  onRight: () => void = (): void => {};

  build() {
    Row() {
      Text(this.title)
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor(Theme.TEXT)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (this.showRight && this.rightText.length > 0) {
        Row({ space: 2 }) {
          Text(this.rightText)
            .fontSize(13)
            .fontColor('#9EFFFFFF')
          Image($r('app.media.ic_right'))
            .width(14)
            .height(14)
            .fillColor('#9EFFFFFF')
        }
        .alignItems(VerticalAlign.Center)
        .padding({ left: 8, top: 4, bottom: 4 })
        .onClick((): void => {
          this.onRight();
        })
      }
    }
    .width('100%')
    .height(30)
    .alignItems(VerticalAlign.Center)
    .padding({ left: Theme.PAGE_PAD, right: Theme.PAGE_PAD })
  }
}

// 三列竖版海报卡：右下角半透磨砂角标，下方剧名 + 一行灰简介
@Component
export struct HwPosterCard {
  @Prop cardId: string = '';
  @Prop posterUrl: string = '';
  @Prop title: string = '';
  @Prop sub: string = '';
  @Prop badge: string = '';
  private px: number = 0;
  private py: number = 0;
  private pw: number = 0;
  private ph: number = 0;

  build() {
    Column() {
      Stack({ alignContent: Alignment.BottomEnd }) {
        Image(this.posterUrl)
          .width('100%')
          .aspectRatio(0.69)
          .objectFit(ImageFit.Cover)
          .backgroundColor('#15191D')
        Column()
          .width('100%')
          .height(42)
          .linearGradient({ angle: 180, colors: [['#00000000', 0], ['#99000000', 1]] })
          .hitTestBehavior(HitTestMode.None)
        if (this.badge.length > 0) {
          Text(this.badge)
            .fontSize(10)
            .fontColor('#F2FFFFFF')
            .backgroundColor('#5A000000')
            .borderRadius(5)
            .padding({ left: 5, right: 5, top: 2, bottom: 2 })
            .margin({ right: 6, bottom: 6 })
            .maxLines(1)
        }
      }
      .width('100%')
      .borderRadius(10)
      .clip(true)
      .onAreaChange((_o: Area, n: Area): void => {
        this.px = Router.toVp(n.globalPosition.x);
        this.py = Router.toVp(n.globalPosition.y);
        this.pw = Router.toVp(n.width);
        this.ph = Router.toVp(n.height);
      })

      Text(this.title)
        .fontSize(14.5)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.TEXT)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .margin({ top: 7 })

      if (this.sub.length > 0) {
        Text(this.sub)
          .fontSize(11)
          .fontColor('#8EFFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .margin({ top: 3 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .onClick((): void => {
      openCardStretch(this.posterUrl, this.cardId, this.px, this.py, this.pw, this.ph, 10);
    })
  }
}

// 横版大卡（续看 / 抢先看）：右下角集数标签 + 底部细进度条 + 剧名与看点简介
@Component
export struct HwWideCard {
  @Prop cardId: string = '';
  @Prop imageUrl: string = '';
  @Prop title: string = '';
  @Prop sub: string = '';
  @Prop badge: string = '';
  @Prop showProgress: boolean = false;
  @Prop progress: number = 0.36;
  @Prop cardW: number = 228;
  private px: number = 0;
  private py: number = 0;
  private pw: number = 0;
  private ph: number = 0;

  build() {
    Column() {
      Stack({ alignContent: Alignment.Bottom }) {
        Stack({ alignContent: Alignment.BottomEnd }) {
          Image(this.imageUrl)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
            .backgroundColor('#15191D')
            Column()
            .width('100%')
            .height(46)
            .linearGradient({ angle: 180, colors: [['#00000000', 0], ['#A6000000', 1]] })
            .hitTestBehavior(HitTestMode.None)
          if (this.badge.length > 0) {
            Text(this.badge)
              .fontSize(10)
              .fontColor('#F2FFFFFF')
              .backgroundColor('#59000000')
              .borderRadius(5)
              .padding({ left: 5, right: 5, top: 2, bottom: 2 })
              .margin({ right: 7, bottom: 7 })
              .maxLines(1)
          }
        }
        .width('100%')
        .height('100%')

        if (this.showProgress) {
          // 底部细进度条
          Row() {
            Column().width(this.progress * 100 + '%').height('100%').backgroundColor('#E6FFFFFF')
          }
          .width('100%')
          .height(2.5)
          .backgroundColor('#33FFFFFF')
        }
      }
      .width(this.cardW)
      .height(this.cardW * 0.5625)
      .borderRadius(10)
      .clip(true)
      .onAreaChange((_o: Area, n: Area): void => {
        this.px = Router.toVp(n.globalPosition.x);
        this.py = Router.toVp(n.globalPosition.y);
        this.pw = Router.toVp(n.width);
        this.ph = Router.toVp(n.height);
      })

      Text(this.title)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.TEXT)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width(this.cardW)
        .margin({ top: 8 })

      Text(this.sub)
        .fontSize(11)
        .fontColor('#8EFFFFFF')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width(this.cardW)
        .margin({ top: 3 })
    }
    .width(this.cardW)
    .alignItems(HorizontalAlign.Start)
    .onClick((): void => {
      openCardStretch(this.imageUrl, this.cardId, this.px, this.py, this.pw, this.ph, 10);
    })
  }
}

// 题材标签大卡：左侧大字标签，右侧人物海报渐变融合（全部 / 科幻 / 谍战…）
@Component
export struct TopicBigCard {
  @Prop label: string = '全部';
  @Prop @Watch('onUrlReset') urls: string[] = [];
  @Prop bgColor: string = '#24312C';
  @Prop textColor: string = '#F2FFFFFF';
  @State private curIdx: number = 0;
  onTap: (cover: string, x: number, y: number, w: number, h: number) => void =
    (_cover: string, _x: number, _y: number, _w: number, _h: number): void => {};
  private px: number = 0;
  private py: number = 0;
  private pw: number = 0;
  private ph: number = 0;

  private onUrlReset(): void {
    this.curIdx = 0;
  }

  private curCover(): string {
    return this.curIdx < this.urls.length ? this.urls[this.curIdx] : '';
  }

  build() {
    Stack({ alignContent: Alignment.Start }) {
      // 右侧柔光色晕装饰底（即便网络图全挂也有精致层次感，不留死板色块）
      Column()
        .width(132)
        .height('100%')
        .position({ x: 60, y: 0 })
        .linearGradient({
          angle: 135,
          colors: [[this.bgColor, 0.0], [this.textColor, 0.55], [this.bgColor, 1.0]]
        })
        .opacity(0.32)
      if (this.curIdx < this.urls.length) {
        Image(this.urls[this.curIdx])
          .width(132)
          .height('100%')
          .objectFit(ImageFit.Cover)
          .position({ x: 60, y: 0 })
          .onError(() => {
            if (this.curIdx < this.urls.length) {
              this.curIdx = this.curIdx + 1;
            }
          })
      }
      Column()
        .width(132)
        .height('100%')
        .linearGradient({
          angle: 90,
          colors: [[this.bgColor, 0.0], [this.bgColor, 0.32], ['#001E242C', 1.0]]
        })
        .hitTestBehavior(HitTestMode.None)
      Text(this.label)
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.textColor)
        .maxLines(1)
        .margin({ left: 20 })
    }
    .width(192)
    .height(106)
    .backgroundColor(this.bgColor)
    .borderRadius(16)
    .clip(true)
    .onAreaChange((_o: Area, n: Area): void => {
      this.px = Router.toVp(n.globalPosition.x);
      this.py = Router.toVp(n.globalPosition.y);
      this.pw = Router.toVp(n.width);
      this.ph = Router.toVp(n.height);
    })
    .onClick((event: ClickEvent): void => {
      let x: number = this.px;
      let y: number = this.py;
      let w: number = this.pw;
      let h: number = this.ph;
      if (event !== undefined && event.target !== undefined && event.target.area !== undefined) {
        const a: Area = event.target.area;
        const aw: number = Router.toVp(a.width);
        const ay: number = Router.toVp(a.globalPosition.y);
        if (aw > 8 && ay > 0) {
          x = Router.toVp(a.globalPosition.x);
          y = ay;
          w = aw;
          h = Router.toVp(a.height);
        }
      }
      this.onTap(this.curCover(), x, y, w, h);
    })
  }
}

export interface RankEntry {
  key: string;
  rank: number;
  card: VideoCard;
}

export function toRankEntries(cards: VideoCard[], salt: string, max: number = 4): RankEntry[] {
  const out: RankEntry[] = [];
  let picked: number = 0;
  for (let i = 0; i < cards.length && picked < max; i++) {
    if (cards[i].posterUrl.length === 0 || cards[i].posterUrl.indexOf('placeholder') >= 0) {
      continue;
    }
    picked += 1;
    out.push({ key: salt + '_' + picked + '_' + cards[i].id, rank: picked, card: cards[i] });
  }
  return out;
}

// 排行榜卡片：TOP LIST 头部 + 1~4 名列表（点击单条按该行海报位置进详情）
@Component
export struct RankBoardCard {
  @Prop overTitle: string = '根据播放量排序';
  @Prop title: string = '综合热播榜';
  @Prop entries: RankEntry[] = [];
  @Prop footerText: string = '';
  @Prop cardW: number = 286;
  @Prop boardKind: string = '';
  @Prop boardGenre: string = '';
  @Prop boardYear: string = '';
  private bx: number = 0;
  private by: number = 0;
  private bw: number = 0;
  private bh: number = 0;
  onMore: () => void = (): void => {};

  build() {
    Column() {
      Text(this.overTitle)
        .fontSize(11)
        .fontColor('#8CFFFFFF')
        .width('100%')
      Text(this.title)
        .fontSize(19)
        .fontWeight(FontWeight.Bold)
        .fontColor('#F7FFFFFF')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .margin({ top: 3, bottom: 12 })

      ForEach(this.entries, (e: RankEntry) => {
        RankRowItem({ entry: e })
          .margin({ bottom: 11 })
      }, (e: RankEntry) => e.key)

      if (this.footerText.length > 0) {
        Text(this.footerText)
          .fontSize(11.5)
          .fontColor('#D9FFFFFF')
          .textAlign(TextAlign.Center)
          .width('100%')
          .height(30)
          .backgroundColor('#12FFFFFF')
          .borderRadius(15)
          .margin({ top: 2 })
          .onClick((): void => {
            this.onMore();
          })
      }
    }
    .width(this.cardW)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor('#191B1F')
    .borderRadius(18)
    .padding({ left: 16, right: 16, top: 16, bottom: 14 })
    .onAreaChange((_o: Area, n: Area): void => {
      this.bx = Router.toVp(n.globalPosition.x);
      this.by = Router.toVp(n.globalPosition.y);
      this.bw = Router.toVp(n.width);
      this.bh = Router.toVp(n.height);
    })
    .onClick((): void => {
      openRankBoardPage(this.title, this.overTitle, this.boardKind, this.boardGenre, this.boardYear,
        this.bx, this.by, this.bw, this.bh, this.entries);
    })
  }
}

@Component
struct RankRowItem {
  private onEntryReset(): void { this.loadFail = false; }
  @Prop @Watch('onEntryReset') entry: RankEntry = { key: '', rank: 1, card: emptyCard() };
  @State private loadFail: boolean = false;
  private px: number = 0;
  private py: number = 0;
  private pw: number = 0;
  private ph: number = 0;

  build() {
    Row({ space: 10 }) {
      Text(String(this.entry.rank))
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.entry.rank === 1 ? '#F6D48A' : '#B8FFFFFF')
        .width(20)
        .textAlign(TextAlign.Center)
      Stack() {
        Image($r('app.media.ic_drama'))
          .width(20)
          .height(20)
          .fillColor('#4D5360')
        if (!this.loadFail && this.entry.card.posterUrl.length > 0 && this.entry.card.posterUrl.indexOf('placeholder') < 0) {
          Image(this.entry.card.posterUrl)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
            .onError(() => {
              this.loadFail = true;
            })
        }
      }
      .backgroundColor('#20242B')
      .width(44)
      .height(60)
      .borderRadius(6)
      .clip(true)
      .onAreaChange((_o: Area, n: Area): void => {
        this.px = Router.toVp(n.globalPosition.x);
        this.py = Router.toVp(n.globalPosition.y);
        this.pw = Router.toVp(n.width);
        this.ph = Router.toVp(n.height);
      })

      Column({ space: 4 }) {
        Text(this.entry.card.title)
          .fontSize(13.5)
          .fontWeight(FontWeight.Medium)
          .fontColor('#F0FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(shortBlurb(this.entry.card, 14))
          .fontSize(10.5)
          .fontColor('#7FFFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .onClick((): void => {
      RankTapGuard.markRow();
      openCardStretch(this.entry.card.posterUrl, this.entry.card.id, this.px, this.py, this.pw, this.ph, 6);
    })
  }
}

// 臻选专题大横卡（视觉参考华为视频编辑推荐楼层，命名不借用镜界功能）
@Component
export struct EditorialFeatureCard {
  @Prop cardId: string = '';
  @Prop imageUrl: string = '';
  @Prop title: string = '';
  @Prop sub: string = '';
  @Prop issue: string = '';
  private px: number = 0;
  private py: number = 0;
  private pw: number = 0;
  private ph: number = 0;

  build() {
    Stack({ alignContent: Alignment.BottomStart }) {
      Image(this.imageUrl)
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Cover)
        .backgroundColor('#15191D')
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          angle: 180,
          colors: [['#33000000', 0], ['#B3000000', 0.6], ['#EE0A0C0F', 1]]
        })
      Column() {
        Row({ space: 5 }) {
          Text('✦')
            .fontSize(13)
            .fontColor('#F2FFFFFF')
          Text('臻选片单')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor('#E6FFFFFF')
        }
        .width('100%')
        .margin({ bottom: 14 })

        if (this.issue.length > 0) {
          Text(this.issue)
            .fontSize(11.5)
            .fontColor('#B8FFFFFF')
        }
        Text(this.title)
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 4 })
        Text(this.sub)
          .fontSize(12)
          .fontColor('#C8FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 5 })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding(18)
    }
    .width('100%')
    .height(206)
    .borderRadius(18)
    .clip(true)
    .onAreaChange((_o: Area, n: Area): void => {
      this.px = Router.toVp(n.globalPosition.x);
      this.py = Router.toVp(n.globalPosition.y);
      this.pw = Router.toVp(n.width);
      this.ph = Router.toVp(n.height);
    })
    .onClick((): void => {
      openCardStretch(this.imageUrl, this.cardId, this.px, this.py, this.pw, this.ph, 18);
    })
  }
}

// 「你可能还想看」2 列深底大卡
@Component
export struct SquareCard {
  @Prop cardId: string = '';
  @Prop posterUrl: string = '';
  @Prop title: string = '';
  @Prop tagText: string = '';
  private px: number = 0;
  private py: number = 0;
  private pw: number = 0;
  private ph: number = 0;

  build() {
    Column() {
      Image(this.posterUrl)
        .width('100%')
        .aspectRatio(1.02)
        .objectFit(ImageFit.Cover)
        .borderRadius(12)
        .backgroundColor('#15191D')
        .onAreaChange((_o: Area, n: Area): void => {
          this.px = Router.toVp(n.globalPosition.x);
          this.py = Router.toVp(n.globalPosition.y);
          this.pw = Router.toVp(n.width);
          this.ph = Router.toVp(n.height);
        })
      Column() {
        Text(this.title)
          .fontSize(14.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (this.tagText.length > 0) {
          Text(this.tagText)
            .fontSize(10)
            .fontColor('#A8FFFFFF')
            .backgroundColor('#16FFFFFF')
            .borderRadius(5)
            .padding({ left: 6, right: 6, top: 3, bottom: 3 })
            .margin({ top: 6 })
            .maxLines(1)
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 6, right: 6, top: 10, bottom: 8 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .backgroundColor('#13161A')
    .borderRadius(16)
    .clip(true)
    .onClick((): void => {
      openCardStretch(this.posterUrl, this.cardId, this.px, this.py, this.pw, this.ph, 12);
    })
  }
}

// 预约卡（重磅内容即将上线）：海报 + 标题 + 预约/已预约胶囊按钮
@Component
export struct ReserveCard {
  @Prop cardId: string = '';
  @Prop imageUrl: string = '';
  @Prop title: string = '';
  @Prop badge: string = '';
  @StorageLink('reservedTick') rTick: number = 0;
  private px: number = 0;
  private py: number = 0;
  private pw: number = 0;
  private ph: number = 0;

  private isRes(): boolean {
    return ReserveStore.has(this.cardId);
  }

  build() {
    Column() {
      Stack({ alignContent: Alignment.BottomEnd }) {
        Image(this.imageUrl)
          .width('100%')
          .aspectRatio(1.18)
          .objectFit(ImageFit.Cover)
          .backgroundColor('#15191D')
        if (this.badge.length > 0) {
          Text(this.badge)
            .fontSize(10)
            .fontColor('#F2FFFFFF')
            .backgroundColor('#66000000')
            .borderRadius(5)
            .padding({ left: 5, right: 5, top: 2, bottom: 2 })
            .margin(7)
        }
      }
      .width('100%')
      .onAreaChange((_o: Area, n: Area): void => {
        this.px = Router.toVp(n.globalPosition.x);
        this.py = Router.toVp(n.globalPosition.y);
        this.pw = Router.toVp(n.width);
        this.ph = Router.toVp(n.height);
      })

      Row() {
        Text(this.title)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text(this.isRes() ? '已预约' : '预约')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.isRes() ? '#E6FFFFFF' : '#111417')
          .backgroundColor(this.isRes() ? '#24FFFFFF' : '#F2F5F7')
          .borderRadius(12)
          .padding({ left: 11, right: 11, top: 4, bottom: 4 })
          .margin({ left: 6 })
          .onClick((): void => {
            ReserveStore.toggle(this.cardId);
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: 10, right: 10, top: 9, bottom: 10 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .backgroundColor('#13161A')
    .borderRadius(16)
    .clip(true)
    .onClick((): void => {
      openCardStretch(this.imageUrl, this.cardId, this.px, this.py, this.pw, this.ph, 12);
    })
  }
}

// 主题策划横幅大卡（电影「光影史诗」式：大标题+文案+4 张横排小海报，各自独立可点）
@Component
export struct FeatureBannerCard {
  @Prop title: string = '';
  @Prop sub: string = '';
  @Prop cards: VideoCard[] = [];
  onTapBanner: () => void = (): void => {};

  build() {
    Column() {
      Text(this.title)
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor('#F5FFFFFF')
        .maxLines(1)
        .width('100%')
      Text(this.sub)
        .fontSize(12)
        .fontColor('#B0FFFFFF')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ top: 5 })
        .width('100%')
        .margin({ bottom: 12 })

      Row({ space: 10 }) {
        ForEach(this.cards, (c: VideoCard) => {
          BannerPosterItem({ card: c })
            .layoutWeight(1)
        }, (c: VideoCard) => 'bf_' + c.id)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(16)
    .backgroundColor('#1B1B22')
    .borderRadius(20)
    .linearGradient({
      angle: 135,
      colors: [['#33282F', 0], ['#191B22', 1]]
    })
    .onClick((): void => {
      this.onTapBanner();
    })
  }
}

@Component
struct BannerPosterItem {
  @Prop card: VideoCard = emptyCard();
  private px: number = 0;
  private py: number = 0;
  private pw: number = 0;
  private ph: number = 0;

  build() {
    Column({ space: 5 }) {
      Image(this.card.posterUrl)
        .width('100%')
        .aspectRatio(0.68)
        .objectFit(ImageFit.Cover)
        .borderRadius(8)
        .backgroundColor('#15191D')
        .onAreaChange((_o: Area, n: Area): void => {
          this.px = Router.toVp(n.globalPosition.x);
          this.py = Router.toVp(n.globalPosition.y);
          this.pw = Router.toVp(n.width);
          this.ph = Router.toVp(n.height);
        })
      Text(this.card.title)
        .fontSize(11)
        .fontColor('#D9FFFFFF')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
        .width('100%')
    }
    .alignItems(HorizontalAlign.Center)
    .onClick((): void => {
      openCardStretch(this.card.posterUrl, this.card.id, this.px, this.py, this.pw, this.ph, 8);
    })
  }
}


// 华为视频原版风格 Top5 榜单大卡（用于排行榜频道）：TOP LIST/根据播放量排序 + 5 条带内缩分割线条目
@Component
export struct HwTop5BoardCard {
  @Prop overTitle: string = '根据播放量排序';
  @Prop title: string = '综合热播榜';
  @Prop entries: RankEntry[] = [];
  @Prop cardW: number = 296;
  @Prop boardKind: string = '';
  @Prop boardGenre: string = '';
  @Prop boardYear: string = '';
  private bx: number = 0;
  private by: number = 0;
  private bw: number = 0;
  private bh: number = 0;

  build() {
    Column() {
      Text(this.overTitle)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor('#A8FFFFFF')
        .width('100%')
      Text(this.title)
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor('#F7FFFFFF')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .margin({ top: 5, bottom: 14 })

      ForEach(this.entries, (e: RankEntry, idx: number) => {
        Column() {
          HwTop5RowItem({ entry: e })
          if (idx < this.entries.length - 1) {
            Row()
              .width('100%')
              .height(0.6)
              .backgroundColor('#1FFFFFFF')
              .margin({ left: 84, top: 11, bottom: 11 })
          }
        }
        .width('100%')
      }, (e: RankEntry) => e.key)
    }
    .width(this.cardW)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor('#2D3134')
    .borderRadius(20)
    .padding({ left: 18, right: 18, top: 18, bottom: 14 })
    .onAreaChange((_o: Area, n: Area): void => {
      this.bx = Router.toVp(n.globalPosition.x);
      this.by = Router.toVp(n.globalPosition.y);
      this.bw = Router.toVp(n.width);
      this.bh = Router.toVp(n.height);
    })
    .onClick((): void => {
      openRankBoardPage(this.title, this.overTitle, this.boardKind, this.boardGenre, this.boardYear,
        this.bx, this.by, this.bw, this.bh, this.entries);
    })
  }
}

@Component
struct HwTop5RowItem {
  @Prop @Watch('onReset') entry: RankEntry = { key: '', rank: 1, card: emptyCard() };
  @State private fail: boolean = false;
  private px: number = 0;
  private py: number = 0;
  private pw: number = 0;
  private ph: number = 0;

  private onReset(): void {
    this.fail = false;
  }

  build() {
    Row() {
      Text(String(this.entry.rank))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor('#D2FFFFFF')
        .width(20)

      Stack() {
        Image($r('app.media.ic_drama'))
          .width(18)
          .height(18)
          .fillColor('#5A606A')
        if (!this.fail && this.entry.card.posterUrl.length > 0 && this.entry.card.posterUrl.indexOf('placeholder') < 0) {
          Image(this.entry.card.posterUrl)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
            .onError(() => {
              this.fail = true;
            })
        }
      }
      .backgroundColor('#1F2328')
      .width(40)
      .height(46)
      .borderRadius(6)
      .clip(true)
      .margin({ left: 10, right: 14 })
      .onAreaChange((_o: Area, n: Area): void => {
        this.px = Router.toVp(n.globalPosition.x);
        this.py = Router.toVp(n.globalPosition.y);
        this.pw = Router.toVp(n.width);
        this.ph = Router.toVp(n.height);
      })

      Column({ space: 5 }) {
        Text(this.entry.card.title)
          .fontSize(14.5)
          .fontWeight(FontWeight.Medium)
          .fontColor('#F4FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(shortBlurb(this.entry.card, 16))
          .fontSize(11.5)
          .fontColor('#8AFFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height(46)
    .alignItems(VerticalAlign.Center)
    .onClick((): void => {
      RankTapGuard.markRow();
      openCardStretch(this.entry.card.posterUrl, this.entry.card.id, this.px, this.py, this.pw, this.ph, 6);
    })
  }
}


// 完整排行榜单列表行（排行榜频道使用）
@Component
export struct FullRankRow {
  @Prop card: VideoCard = emptyCard();
  @Prop index: number = 0;
  private px: number = 0;
  private py: number = 0;
  private pw: number = 0;
  private ph: number = 0;

  build() {
    Row({ space: 12 }) {
      Text(String(this.index + 1))
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.index === 0 ? '#F6D48A' : (this.index === 1 ? '#E2E8F0' : (this.index === 2 ? '#D4A37A' : '#7AFFFFFF')))
        .width(28)
        .textAlign(TextAlign.Center)
      Image(this.card.posterUrl)
        .width(52)
        .height(72)
        .objectFit(ImageFit.Cover)
        .borderRadius(8)
        .backgroundColor('#15191D')
        .onAreaChange((_o: Area, n: Area): void => {
          this.px = Router.toVp(n.globalPosition.x);
          this.py = Router.toVp(n.globalPosition.y);
          this.pw = Router.toVp(n.width);
          this.ph = Router.toVp(n.height);
        })
      Column({ space: 5 }) {
        Text(this.card.title)
          .fontSize(15.5)
          .fontWeight(FontWeight.Medium)
          .fontColor('#F5FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(this.card.kindLabel + (this.card.year > 0 ? ' · ' + this.card.year : '') + (this.card.area.length > 0 ? ' · ' + this.card.area : ''))
          .fontSize(11.5)
          .fontColor('#8CFFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(this.card.remarks.length > 0 ? this.card.remarks : shortBlurb(this.card, 16))
          .fontSize(11)
          .fontColor('#6EFFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Text('›')
        .fontSize(22)
        .fontColor('#7AFFFFFF')
        .margin({ right: 4 })
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .backgroundColor('#111417')
    .borderRadius(14)
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .onClick((): void => {
      openCardStretch(this.card.posterUrl, this.card.id, this.px, this.py, this.pw, this.ph, 8);
    })
  }
}
