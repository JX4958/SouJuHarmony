// 全网影视（片库分类筛选）：大竖版主海报 + 热播大片横排 + 类型筛选 + 三列海报片库。
import { display } from '@kit.ArkUI';
import { Theme } from '../common/Theme';
import { Router } from '../common/Router';
import { HdsGlassScaffold } from '../common/HdsGlass';
import { chunkCards, fillerCount, posterSub, tagLine } from '../common/Format';
import { ChannelTab, KindUtil, VideoCard, emptyCard } from '../model/Models';
import { BrowseQuery, SouJuApi, newBrowseQuery } from '../data/SouJuApi';
import { fallbackSections } from '../data/FallbackData';
import { CATALOG_KIND_TABS, genresForKind } from '../data/Constants';
import {
  CircleIconButton,
  HintBlock,
  LoadingBlock,
  PosterCard,
  SectionHeader
} from '../components/Widgets';

@Component
export struct CatalogView {
  @State kind: string = 'series';
  @State genre: string = '全部';
  @State sort: string = 'heat_desc';
  @State pageTitle: string = '分类片库';
  @State qText: string = '';
  @State compactMode: boolean = false;
  @State hero: VideoCard = emptyCard();
  @State heroReady: boolean = false;
  @State hotMovies: VideoCard[] = [];
  @State cards: VideoCard[] = [];
  @State total: number = 0;
  @State page: number = 1;
  @State hasMore: boolean = false;
  @State loading: boolean = true;
  @State loadingMore: boolean = false;
  @State err: string = '';
  @StorageProp('topPad') topPad: number = 36;
  @StorageLink('catBackTick') @Watch('onCatBackTick') catBackTick: number = 0;
  @State openProg: number = 1;
  @State coverAlphaVal: number = 0;
  @State contentAlphaVal: number = 1;
  private reqSeq: number = 0;
  private hasSrc: boolean = false;
  private catCover: string = '';
  private closing: boolean = false;
  private winW: number = 392;
  private screenH: number = 840;
  private sx: number = 0;
  private sy: number = 0;
  private sw: number = 0;
  private sh: number = 0;
  private sr: number = 16;

  aboutToAppear(): void {
    // 卡片展开转场源：由题材/类型大卡点击时写入的屏幕矩形与封面
    try {
      const disp = display.getDefaultDisplaySync();
      this.winW = disp.width / disp.densityPixels;
      this.screenH = disp.height / disp.densityPixels;
    } catch (e) {
      // 默认尺寸
    }
    const cw: number = AppStorage.get<number>('catSrcW') ?? 0;
    const ch: number = AppStorage.get<number>('catSrcH') ?? 0;
    this.catCover = AppStorage.get<string>('catCover') ?? '';
    if (cw > 8 && ch > 8) {
      this.hasSrc = true;
      this.sx = AppStorage.get<number>('catSrcX') ?? 0;
      this.sy = AppStorage.get<number>('catSrcY') ?? 0;
      this.sw = cw;
      this.sh = ch;
      this.sr = AppStorage.get<number>('catSrcR') ?? 16;
      this.openProg = 0;
      // 片库页真实内容随卡片一起展开（不再用纯封面图放大）
      setTimeout((): void => {
        if (!this.closing) {
          animateTo({ duration: 340, curve: Curve.Friction }, (): void => {
            this.openProg = 1;
          });
        }
      }, 24);
    } else {
      this.hasSrc = false;
      this.openProg = 1;
      this.coverAlphaVal = 0;
      this.contentAlphaVal = 1;
    }
    this.compactMode = (AppStorage.get<number>('catalogTick') ?? 0) > 0;
    const k: string | undefined = AppStorage.get<string>('catalogKind');
    const g: string | undefined = AppStorage.get<string>('catalogGenre');
    const t: string | undefined = AppStorage.get<string>('catalogTitle');
    const s: string | undefined = AppStorage.get<string>('catalogSort');
    if (k !== undefined) {
      this.kind = k;
    }
    if (g !== undefined) {
      this.genre = g;
    }
    if (t !== undefined && t.length > 0) {
      this.pageTitle = t;
    }
    if (s !== undefined) {
      this.sort = s;
    }
    const qy: string | undefined = AppStorage.get<string>('catalogQuery');
    if (qy !== undefined) {
      this.qText = qy;
    }
    this.loadHero();
    this.loadHot();
    this.loadList(true);
  }

  private gridCols(): number {
    if (this.winW >= 1000) {
      return 6;
    }
    if (this.winW >= 640) {
      return 5;
    }
    return 3;
  }

  private fallbackCards(): VideoCard[] {
    const secs = fallbackSections();
    const out: VideoCard[] = [];
    for (let i = 0; i < secs.length; i++) {
      for (let j = 0; j < secs[i].cards.length; j++) {
        out.push(secs[i].cards[j]);
      }
    }
    return out;
  }

  private async loadHero(): Promise<void> {
    try {
      const q: BrowseQuery = newBrowseQuery();
      q.kind = 'series';
      q.sort = 'heat_desc';
      q.page = 1;
      q.limit = 6;
      const r = await SouJuApi.browse(q);
      if (r.cards.length > 0) {
        this.hero = r.cards[0];
      } else {
        const fb: VideoCard[] = this.fallbackCards();
        this.hero = fb.length > 0 ? fb[0] : emptyCard();
      }
    } catch (e) {
      const fb: VideoCard[] = this.fallbackCards();
      this.hero = fb.length > 0 ? fb[0] : emptyCard();
    }
    this.heroReady = true;
  }

  private async loadHot(): Promise<void> {
    try {
      const q: BrowseQuery = newBrowseQuery();
      q.kind = 'movie';
      q.sort = 'heat_desc';
      q.page = 1;
      q.limit = 10;
      const r = await SouJuApi.browse(q);
      if (r.cards.length > 0) {
        this.hotMovies = r.cards;
        return;
      }
    } catch (e) {
      // 走下面的兜底
    }
    const fb: VideoCard[] = this.fallbackCards();
    this.hotMovies = fb.slice(1, 9);
  }

  private async loadList(reset: boolean): Promise<void> {
    const token: number = ++this.reqSeq;
    if (reset) {
      this.loading = true;
      this.err = '';
      this.cards = [];
      this.page = 1;
    } else {
      this.loadingMore = true;
    }
    const q: BrowseQuery = newBrowseQuery();
    q.kind = this.kind;
    q.genre = this.genre === '全部' ? '' : this.genre;
    q.sort = this.sort;
    q.page = this.page;
    q.limit = 12;
    q.q = this.qText;
    try {
      const r = await SouJuApi.browse(q);
      if (token !== this.reqSeq) {
        return;
      }
      this.cards = reset ? r.cards : this.cards.concat(r.cards);
      this.total = r.total;
      this.hasMore = r.hasMore;
    } catch (e) {
      if (token !== this.reqSeq) {
        return;
      }
      if (reset) {
        this.err = '片库加载失败，请检查网络后重试';
      }
    }
    this.loading = false;
    this.loadingMore = false;
  }

  private loadMore(): void {
    if (this.loading || this.loadingMore || !this.hasMore || this.err.length > 0) {
      return;
    }
    this.page += 1;
    this.loadList(false);
  }

  private changeKind(key: string): void {
    if (this.kind === key && this.qText.length === 0) {
      return;
    }
    this.qText = '';
    this.kind = key;
    this.genre = '全部';
    this.loadList(true);
  }

  private changeGenre(g: string): void {
    if (this.genre === g && this.qText.length === 0) {
      return;
    }
    this.qText = '';
    this.genre = g;
    this.loadList(true);
  }

  private changeSort(s: string): void {
    if (this.sort === s) {
      return;
    }
    this.sort = s;
    this.loadList(true);
  }

  private openCard(c: VideoCard): void {
    Router.pushDetail(c.id);
  }

  private onCatBackTick(): void {
    if (this.closing) {
      return;
    }
    if (!this.hasSrc) {
      Router.backImmediate();
      return;
    }
    this.closing = true;
    // 整张片库页卡片缩回原题材卡片矩形，结束后关闭片库页
    animateTo({
      duration: 320,
      curve: Curve.Friction,
      onFinish: (): void => {
        Router.backImmediate();
      }
    }, (): void => {
      this.openProg = 0;
    });
  }

  private cardX(): number {
    return this.sx * (1 - this.openProg);
  }

  private cardY(): number {
    return this.sy * (1 - this.openProg);
  }

  private cardW(): number {
    return this.sw + (this.winW - this.sw) * this.openProg;
  }

  private cardH(): number {
    return this.sh + (this.screenH - this.sh) * this.openProg;
  }

  private curRadius(): number {
    return this.sr * (1 - this.openProg);
  }

  private scrimAlpha(): number {
    const p: number = this.openProg;
    if (p <= 0.6) {
      return 0;
    }
    return Math.min(1, (p - 0.6) / 0.4);
  }


  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 底层遮罩：展开前段不出现底色，能看清来源页面上的原题材卡片
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(Theme.BG)
        .opacity(this.scrimAlpha())
        .hitTestBehavior(this.openProg >= 0.99 ? HitTestMode.Default : HitTestMode.None)

      // 卡片主体：从题材卡片矩形撑开到全屏，返回时精确缩回原位
      Stack({ alignContent: Alignment.TopStart }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(Theme.BG)
        Column() {
        HdsGlassScaffold({
          title: this.pageTitle,
      titleSize: 27,
      showBack: true,
      rightKind: 'search',
      bgColor: Theme.BG,
      onBack: (): void => {
        Router.back();
      }
    }) {
    Scroll() {
      Column() {
        Text(this.qText.length > 0 ? '为你找到「' + this.qText + '」的相关好片' : (this.compactMode ? this.pageTitle + ' · 筛选总有一款合你胃口' : '全站片库 · 分类筛选随心挑'))
          .fontSize(12)
          .fontColor(Theme.TEXT_3)
          .width('100%')
          .margin({ top: 12, bottom: 6 })
          .padding({ left: Theme.PAGE_PAD })

        // ===== 影院式主海报 =====
        if (!this.compactMode && this.heroReady && this.hero.id.length > 0) {
          Stack({ alignContent: Alignment.Bottom }) {
            Image(this.hero.carouselUrl.length > 0 ? this.hero.carouselUrl : this.hero.posterUrl)
              .width('100%')
              .height(380)
              .objectFit(ImageFit.Cover)
              .blur(30)
              .opacity(0.5)
              .alt($r('app.media.app_icon'))
            Column()
              .width('100%')
              .height(380)
              .linearGradient({
                angle: 180,
                colors: [['#660B0A0F', 0.0], ['#CC0B0A0F', 0.62], ['#FF0B0A0F', 1.0]]
              })
            Column() {
              Image(this.hero.posterUrl)
                .width(178)
                .height(262)
                .objectFit(ImageFit.Cover)
                .borderRadius(14)
                .backgroundColor(Theme.CARD)
                .shadow({ radius: 24, color: '#99000000', offsetX: 0, offsetY: 10 })
                .alt($r('app.media.app_icon'))

              Text(this.hero.title)
                .fontSize(23)
                .fontWeight(FontWeight.Bold)
                .fontColor(Theme.TEXT)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .margin({ top: 14 })

              Row() {
                Text('AI 精选')
                  .fontSize(10)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(Theme.ACCENT_TEXT)
                  .backgroundColor(Theme.ACCENT)
                  .borderRadius(4)
                  .padding({ left: 6, right: 6, top: 3, bottom: 3 })
                Text(tagLine(KindUtil.heatText(this.hero.heatValue), this.hero.year, this.hero.genres))
                  .fontSize(12)
                  .fontColor(Theme.TEXT_2)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .margin({ left: 8 })
                  .layoutWeight(1)
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .padding({ left: 30, right: 30 })
              .margin({ top: 8 })

              Text(this.hero.remarks.length > 0 ? this.hero.remarks + ' · 点击查看详情' : '点击查看详情')
                .fontSize(11)
                .fontColor(Theme.TEXT_3)
                .margin({ top: 6 })
            }
            .width('100%')
            .padding({ bottom: 6 })
          }
          .width('100%')
          .height(380)
          .margin({ top: 12 })
          .onClick((): void => {
            this.openCard(this.hero);
          })
        } else if (!this.compactMode && !this.heroReady) {
          LoadingBlock({ text: '正在精选今日主推…' })
        }

        // ===== 热播大片 =====
        if (!this.compactMode && this.hotMovies.length > 0) {
          Column() {
            SectionHeader({
              title: '热播大片',
              subtitle: '院线新片与口碑佳作',
              more: '更多',
              onMore: (): void => {
                this.changeKind('movie');
              }
            })
            Scroll() {
              Row({ space: 10 }) {
                ForEach(this.hotMovies, (c: VideoCard) => {
                  Column() {
                    PosterCard({
                      posterUrl: c.posterUrl,
                      title: c.title,
                      sub: posterSub(c),
                      badge: c.remarks,
                      onTap: (): void => {
                        this.openCard(c);
                      }
                    })
                  }
                  .width(112)
                }, (c: VideoCard) => c.id)
              }
              .padding({ left: Theme.PAGE_PAD, right: 8 })
              .alignItems(VerticalAlign.Top)
            }
            .width('100%')
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring)
          }
          .width('100%')
          .margin({ top: 18 })
        }

        // ===== 分类频道胶囊 =====
        Scroll() {
          Row() {
            ForEach(CATALOG_KIND_TABS, (k: ChannelTab) => {
              Text(k.label)
                .fontSize(13)
                .fontWeight(this.kind === k.key ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(this.kind === k.key ? Theme.ACCENT_TEXT : Theme.TEXT_2)
                .backgroundColor(this.kind === k.key ? Theme.ACCENT : Theme.CARD)
                .borderRadius(17)
                .height(34)
                .padding({ left: 15, right: 15 })
                .margin({ right: 8 })
                .onClick((): void => {
                  this.changeKind(k.key);
                })
            }, (k: ChannelTab) => k.key)
          }
          .alignItems(VerticalAlign.Center)
          .padding({ left: Theme.PAGE_PAD, right: 8 })
        }
        .width('100%')
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .margin({ top: 24 })

        // ===== 类型筛选 =====
        Scroll() {
          Row() {
            ForEach(genresForKind(this.kind), (g: string) => {
              Text(g)
                .fontSize(12)
                .fontColor(this.genre === g ? Theme.ACCENT : Theme.TEXT_2)
                .backgroundColor(this.genre === g ? Theme.ACCENT_SOFT : Theme.CARD)
                .borderRadius(6)
                .height(28)
                .padding({ left: 12, right: 12 })
                .margin({ right: 8 })
                .onClick((): void => {
                  this.changeGenre(g);
                })
            }, (g: string) => g)
          }
          .alignItems(VerticalAlign.Center)
          .padding({ left: Theme.PAGE_PAD, right: 8 })
        }
        .width('100%')
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .margin({ top: 12 })

        // ===== 排序 + 数量 =====
        Row() {
          Text('排序')
            .fontSize(12)
            .fontColor(Theme.TEXT_3)
            .margin({ right: 8 })
          Text('最热')
            .fontSize(12)
            .fontWeight(this.sort === 'heat_desc' ? FontWeight.Bold : FontWeight.Normal)
            .fontColor(this.sort === 'heat_desc' ? Theme.TEXT : Theme.TEXT_3)
            .backgroundColor(this.sort === 'heat_desc' ? Theme.CARD_HI : Color.Transparent)
            .borderRadius(6)
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .margin({ right: 6 })
            .onClick((): void => {
              this.changeSort('heat_desc');
            })
          Text('最新')
            .fontSize(12)
            .fontWeight(this.sort === 'updated_desc' ? FontWeight.Bold : FontWeight.Normal)
            .fontColor(this.sort === 'updated_desc' ? Theme.TEXT : Theme.TEXT_3)
            .backgroundColor(this.sort === 'updated_desc' ? Theme.CARD_HI : Color.Transparent)
            .borderRadius(6)
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .onClick((): void => {
              this.changeSort('updated_desc');
            })
          Blank()
          if (this.total > 0) {
            Text('共 ' + this.total + ' 部')
              .fontSize(11)
              .fontColor(Theme.TEXT_3)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ left: Theme.PAGE_PAD, right: Theme.PAGE_PAD })
        .margin({ top: 14, bottom: 12 })

        // ===== 片库网格 =====
        if (this.loading) {
          LoadingBlock({ text: '正在加载片库…' })
        } else if (this.err.length > 0) {
          HintBlock({
            title: this.err,
            actionText: '重新加载',
            onAction: (): void => {
              this.loadList(true);
            }
          })
        } else if (this.cards.length === 0) {
          HintBlock({
            title: '该筛选下暂无作品',
            desc: '换个分类或类型试试',
            actionText: '重置筛选',
            onAction: (): void => {
              this.genre = '全部';
              this.loadList(true);
            }
          })
        } else {
          Column() {
            ForEach(chunkCards(this.cards, this.gridCols()), (row: VideoCard[], ri: number) => {
              Row({ space: 10 }) {
                ForEach(row, (c: VideoCard) => {
                  Column() {
                    PosterCard({
                      posterUrl: c.posterUrl,
                      title: c.title,
                      sub: posterSub(c),
                      badge: c.remarks,
                      onTap: (): void => {
                        this.openCard(c);
                      }
                    })
                  }
                  .layoutWeight(1)
                }, (c: VideoCard) => c.id)
                ForEach(this.fillerArr(fillerCount(row.length, this.gridCols())), (f: number) => {
                  Column()
                    .layoutWeight(1)
                }, (f: number) => 'fill_' + ri + '_' + f)
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)
              .margin({ bottom: 16 })
            }, (row: VideoCard[], ri: number) => 'cat_' + ri + '_' + this.kind + '_' + (row.length > 0 ? row[0].id : ''))

            if (this.loadingMore) {
              Text('正在加载更多…')
                .fontSize(12)
                .fontColor(Theme.TEXT_3)
                .margin({ top: 2, bottom: 20 })
            } else if (this.hasMore) {
              Text('点击加载更多')
                .fontSize(12)
                .fontColor(Theme.TEXT_2)
                .backgroundColor(Theme.CARD)
                .borderRadius(16)
                .padding({ left: 20, right: 20, top: 8, bottom: 8 })
                .margin({ top: 2, bottom: 20 })
                .onClick((): void => {
                  this.loadMore();
                })
            } else {
              Text('— 已经到底了 —')
                .fontSize(11)
                .fontColor(Theme.TEXT_3)
                .margin({ top: 2, bottom: 20 })
            }
          }
          .width('100%')
          .padding({ left: Theme.PAGE_PAD, right: Theme.PAGE_PAD })
          .alignItems(HorizontalAlign.Center)
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
      .padding({ top: this.topPad + 56 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .align(Alignment.Top)
    .backgroundColor(Theme.BG)
    .onScrollEdge((edge: Edge): void => {
      if (edge === Edge.Bottom) {
        this.loadMore();
      }
    })
    }
        }
      }
      .position({ x: this.cardX(), y: this.cardY() })
      .width(this.hasSrc ? this.cardW() : '100%')
      .height(this.hasSrc ? this.cardH() : '100%')
      .borderRadius(this.hasSrc ? this.curRadius() : 0)
      .clip(this.hasSrc)
      .shadow(this.hasSrc && this.openProg < 0.99 ? { radius: 30, color: '#99000000', offsetX: 0, offsetY: 16 } : { radius: 0, color: '#00000000', offsetX: 0, offsetY: 0 })
    }
    .width('100%')
    .height('100%')
  }

  private fillerArr(n: number): number[] {
    const out: number[] = [];
    for (let i = 0; i < n; i++) {
      out.push(i);
    }
    return out;
  }
}