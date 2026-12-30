// 排行榜详情页（华为视频榜单详情风格）：
// 卡片原位置撑开进入（前半段底层首页完全可见，不变黑屏），返回缩回原卡片位置；
// 顶部类型胶囊（综合榜/电视剧/电影/综艺/动漫/纪录片/短剧，全部真实接口可查）+ 左侧题材分类栏 + 排行列表；
// 点整行进影片详情（叠在本页之上，返回恢复原榜单滚动位置）；右侧 + 按钮接入真实收藏夹 FavoriteStore。
import { promptAction, display } from '@kit.ArkUI';
import { Theme } from '../common/Theme';
import { Router } from '../common/Router';
import { GlassCircle } from '../common/HdsGlass';
import { VideoCard } from '../model/Models';
import { BrowseQuery, SouJuApi, newBrowseQuery } from '../data/SouJuApi';
import { FavoriteStore } from '../data/FavoriteStore';
import { SimpleItem } from '../data/AccountApi';
import { openCardStretch, shortBlurb } from '../components/HomeWidgets';

interface RankCatItem {
  label: string;      // 左侧栏短标签（热播 / 爱情 / 古装）
  boardTitle: string; // 选中后页头标题（电视剧热播榜 / 浪漫爱情榜）
  kind: string;
  genre: string;
  year: string;
}

interface RankTabDef {
  key: string;
  label: string;
  kind: string;
  hotTitle: string;
  genres: string[]; // 候选题材（均已实测接口可返回足量数据）
}

const RANK_TABS: RankTabDef[] = [
  { key: 'all', label: '综合榜', kind: '', hotTitle: '综合热播榜', genres: [] },
  { key: 'series', label: '电视剧', kind: 'series', hotTitle: '电视剧热播榜',
    genres: ['爱情', '古装', '悬疑', '都市', '奇幻', '喜剧', '战争', '谍战', '罪案', '武侠', '军旅'] },
  { key: 'movie', label: '电影', kind: 'movie', hotTitle: '电影热播榜',
    genres: ['动作', '科幻', '爱情', '喜剧', '悬疑', '战争', '奇幻', '犯罪', '冒险', '灾难'] },
  { key: 'variety', label: '综艺', kind: 'variety', hotTitle: '综艺热播榜',
    genres: ['搞笑', '真人秀', '脱口秀', '情感', '竞技', '访谈', '音乐'] },
  { key: 'anime', label: '动漫', kind: 'anime', hotTitle: '动漫热播榜',
    genres: ['古风', '热血', '奇幻', '玄幻', '科幻', '恋爱', '搞笑', '冒险'] },
  { key: 'documentary', label: '纪录片', kind: 'documentary', hotTitle: '纪录片热播榜',
    genres: ['历史', '自然', '美食', '社会'] },
  { key: 'short_drama', label: '短剧', kind: 'short_drama', hotTitle: '短剧热播榜',
    genres: ['甜宠', '逆袭', '古装', '都市', '悬疑'] }
];

@Component
export struct RankDetailView {
  @StorageProp('topPad') topPad: number = 39;
  @StorageProp('bottomPad') bottomPad: number = 24;
  @StorageLink('rankBackTick') @Watch('onBackTickWatch') rankBackTick: number = 0;
  @StorageLink('favTick') favTick: number = 1;

  @State activeTabKey: string = 'all';
  @State activeCatIdx: number = 0;
  @State heroTitle: string = '综合热播榜';
  @State heroSub: string = '根据实时播放量热度排序';
  @State cards: VideoCard[] = [];
  @State loading: boolean = false;
  @State loadingMore: boolean = false;
  @State hasMore: boolean = false;
  @State err: string = '';
  @State openProg: number = 1;

  private initialCover: string = AppStorage.get<string>('rankBoardCover') ?? '';
  private page: number = 1;
  private reqSeq: number = 0;
  private closing: boolean = false;
  private cache: Map<string, VideoCard[]> = new Map<string, VideoCard[]>();
  private listScroller: Scroller = new Scroller();
  private winW: number = 392;
  private screenH: number = 780;
  private sx: number = 40;
  private sy: number = 220;
  private sw: number = 300;
  private sh: number = 300;

  aboutToAppear(): void {
    try {
      const disp = display.getDefaultDisplaySync();
      this.winW = disp.width / disp.densityPixels;
      this.screenH = disp.height / disp.densityPixels;
    } catch (e) {
      // 默认尺寸
    }
    const rx: number = AppStorage.get<number>('rankSrcX') ?? 0;
    const ry: number = AppStorage.get<number>('rankSrcY') ?? 0;
    const rw: number = AppStorage.get<number>('rankSrcW') ?? 0;
    const rh: number = AppStorage.get<number>('rankSrcH') ?? 0;
    if (rw > 20 && rh > 20) {
      this.sx = rx;
      this.sy = ry;
      this.sw = rw;
      this.sh = rh;
    } else {
      this.sx = this.winW * 0.08;
      this.sy = this.screenH * 0.24;
      this.sw = this.winW * 0.84;
      this.sh = 300;
    }

    // 初始分类：按来源榜单的类型与题材精准定位，顶部胶囊行同步切到对应分类
    const bKind: string = AppStorage.get<string>('rankBoardKind') ?? '';
    const bGenre: string = AppStorage.get<string>('rankBoardGenre') ?? '';
    const bYear: string = AppStorage.get<string>('rankBoardYear') ?? '';
    const bTitle: string = AppStorage.get<string>('rankBoardTitle') ?? '综合热播榜';
    const bOver: string = AppStorage.get<string>('rankBoardOver') ?? '根据实时播放量热度排序';

    let tabKey: string = 'all';
    for (let i = 0; i < RANK_TABS.length; i++) {
      if (RANK_TABS[i].kind.length > 0 && RANK_TABS[i].kind === bKind) {
        tabKey = RANK_TABS[i].key;
        break;
      }
    }
    this.activeTabKey = tabKey;
    const cats: RankCatItem[] = this.catsForTab(tabKey);
    let idx: number = 0;
    for (let j = 0; j < cats.length; j++) {
      if (cats[j].genre === bGenre && cats[j].year === bYear) {
        idx = j;
        break;
      }
    }
    this.activeCatIdx = idx;
    this.heroTitle = (idx >= 0 && cats[idx].genre === bGenre && cats[idx].year === bYear) ? bTitle : cats[idx].boardTitle;
    this.heroSub = bOver;
    this.loadCategory(true);

    // 进入动画：从被点榜单卡片矩形撑开为全屏，底层遮罩前 55% 完全不出现黑底
    this.openProg = 0;
    setTimeout((): void => {
      animateTo({ duration: 320, curve: Curve.Friction }, (): void => {
        this.openProg = 1;
      });
    }, 20);
  }

  private catsForTab(tabKey: string): RankCatItem[] {
    const t: RankTabDef = this.tabDef(tabKey);
    const out: RankCatItem[] = [];
    if (t.key === 'all') {
      out.push({ label: '综合热播', boardTitle: t.hotTitle, kind: '', genre: '', year: '' });
      out.push({ label: '年度热榜', boardTitle: '年度热片榜', kind: '', genre: '', year: '2026' });
    } else {
      out.push({ label: '热播', boardTitle: t.hotTitle, kind: t.kind, genre: '', year: '' });
      for (let i = 0; i < t.genres.length; i++) {
        const g: string = t.genres[i];
        out.push({ label: g, boardTitle: g + '热播榜', kind: t.kind, genre: g, year: '' });
      }
    }
    // 若来源榜单携带了本分类列表外的题材（如悬疑总榜），动态补进左侧栏并选上，保证点开的就是该榜
    if (out.length >= 2) {
      const bKind: string = AppStorage.get<string>('rankBoardKind') ?? '';
      const bGenre: string = AppStorage.get<string>('rankBoardGenre') ?? '';
      const bYear: string = AppStorage.get<string>('rankBoardYear') ?? '';
      const bTitle: string = AppStorage.get<string>('rankBoardTitle') ?? '';
      if (bGenre.length > 0 && bKind === t.kind && bYear.length === 0) {
        let has: boolean = false;
        for (let k = 0; k < out.length; k++) {
          if (out[k].genre === bGenre) {
            has = true;
            break;
          }
        }
        if (!has) {
          out.splice(1, 0, { label: bGenre, boardTitle: bTitle.length > 0 ? bTitle : bGenre + '热播榜', kind: t.kind, genre: bGenre, year: '' });
        }
      }
    }
    return out;
  }

  private tabDef(tabKey: string): RankTabDef {
    for (let i = 0; i < RANK_TABS.length; i++) {
      if (RANK_TABS[i].key === tabKey) {
        return RANK_TABS[i];
      }
    }
    return RANK_TABS[0];
  }

  private curCat(): RankCatItem {
    const cats: RankCatItem[] = this.catsForTab(this.activeTabKey);
    if (this.activeCatIdx >= 0 && this.activeCatIdx < cats.length) {
      return cats[this.activeCatIdx];
    }
    return cats[0];
  }

  private cacheKey(c: RankCatItem): string {
    return c.kind + '|' + c.genre + '|' + c.year;
  }

  private onSelectTab(tabKey: string): void {
    if (this.closing || tabKey === this.activeTabKey) {
      return;
    }
    this.activeTabKey = tabKey;
    this.activeCatIdx = 0;
    this.heroTitle = this.catsForTab(tabKey)[0].boardTitle;
    this.heroSub = '根据实时播放量热度排序';
    this.listScroller.scrollTo({ xOffset: 0, yOffset: 0 });
    this.loadCategory(true);
  }

  private onSelectCat(idx: number): void {
    if (this.closing || idx === this.activeCatIdx) {
      return;
    }
    this.activeCatIdx = idx;
    const cat: RankCatItem = this.curCat();
    this.heroTitle = cat.boardTitle;
    this.heroSub = cat.year.length > 0 ? (cat.year + ' 年度播放量热度排序') : '根据实时播放量热度排序';
    this.listScroller.scrollTo({ xOffset: 0, yOffset: 0 });
    this.loadCategory(true);
  }

  private async fetchPage(kind: string, genre: string, year: string, pageNum: number): Promise<VideoCard[]> {
    const q: BrowseQuery = newBrowseQuery();
    q.kind = kind;
    q.genre = genre;
    q.year = year;
    q.sort = 'heat_desc';
    q.limit = 30;
    q.page = pageNum;
    const r = await SouJuApi.browse(q);
    const seen: Set<string> = new Set<string>();
    const seenTitle: Set<string> = new Set<string>();
    const out: VideoCard[] = [];
    for (let i = 0; i < r.cards.length; i++) {
      const c: VideoCard = r.cards[i];
      if (seen.has(c.id) || seenTitle.has(c.title) || c.kind === 'adult' || c.kindLabel === '成人') {
        continue;
      }
      seen.add(c.id);
      seenTitle.add(c.title);
      out.push(c);
    }
    return out;
  }

  private dedupAppend(base: VideoCard[], more: VideoCard[]): VideoCard[] {
    const seen: Set<string> = new Set<string>();
    const seenTitle: Set<string> = new Set<string>();
    const out: VideoCard[] = [];
    for (let i = 0; i < base.length; i++) {
      if (!seen.has(base[i].id) && !seenTitle.has(base[i].title)) {
        seen.add(base[i].id);
        seenTitle.add(base[i].title);
        out.push(base[i]);
      }
    }
    for (let j = 0; j < more.length; j++) {
      if (!seen.has(more[j].id) && !seenTitle.has(more[j].title)) {
        seen.add(more[j].id);
        seenTitle.add(more[j].title);
        out.push(more[j]);
      }
    }
    return out;
  }

  private loadCategory(useCache: boolean): void {
    const seq: number = ++this.reqSeq;
    const cat: RankCatItem = this.curCat();
    const key: string = this.cacheKey(cat);
    this.err = '';
    this.page = 1;
    if (useCache && this.cache.has(key)) {
      this.cards = this.cache.get(key) ?? [];
      this.loading = false;
      this.hasMore = true;
      return;
    }
    this.loading = true;
    this.fetchPage(cat.kind, cat.genre, cat.year, 1)
      .then((list: VideoCard[]) => {
        if (seq !== this.reqSeq || this.closing) {
          return;
        }
        this.cache.set(key, list);
        this.cards = list;
        this.hasMore = list.length >= 20;
        if (list.length === 0) {
          this.err = '暂无该分类榜单数据';
        }
      })
      .catch(() => {
        if (seq !== this.reqSeq || this.closing) {
          return;
        }
        this.err = '榜单加载失败，点击重试';
      })
      .finally((): void => {
        if (seq === this.reqSeq) {
          this.loading = false;
        }
      });
  }

  private loadMore(): void {
    if (this.loading || this.loadingMore || !this.hasMore || this.closing) {
      return;
    }
    const cat: RankCatItem = this.curCat();
    const next: number = this.page + 1;
    const seq: number = this.reqSeq;
    this.loadingMore = true;
    this.fetchPage(cat.kind, cat.genre, cat.year, next)
      .then((list: VideoCard[]) => {
        if (seq !== this.reqSeq || this.closing) {
          return;
        }
        this.page = next;
        const merged: VideoCard[] = this.dedupAppend(this.cards, list);
        if (merged.length === this.cards.length || list.length === 0) {
          this.hasMore = false;
        } else {
          this.hasMore = list.length >= 20;
        }
        this.cards = merged;
        const key: string = this.cacheKey(cat);
        this.cache.set(key, this.cards);
      })
      .catch(() => {
        // 下次触底重试
      })
      .finally((): void => {
        this.loadingMore = false;
      });
  }

  private heroBannerUrl(): string {
    if (this.cards.length === 0 && this.initialCover.length > 0) {
      return this.initialCover;
    }
    for (let i = 0; i < this.cards.length; i++) {
      const c: VideoCard = this.cards[i];
      if (c.backdropUrl.length > 0) {
        return c.backdropUrl;
      }
      if (c.carouselUrl.length > 0) {
        return c.carouselUrl;
      }
      if (c.posterUrl.length > 0) {
        return c.posterUrl;
      }
    }
    return '';
  }

  private onBackTickWatch(): void {
    this.requestClose();
  }

  private requestClose(): void {
    if (this.closing) {
      return;
    }
    this.closing = true;
    animateTo({
      duration: 260,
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

  private scrimAlpha(): number {
    const p: number = this.openProg;
    if (p <= 0.55) {
      return 0;
    }
    return Math.min(1, (p - 0.55) / 0.45);
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 底层遮罩：动画前 55% 完全不透明底为 0，能清楚看到首页原榜单和海报
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(Theme.BG)
        .opacity(this.scrimAlpha())
        .hitTestBehavior(this.openProg >= 0.99 ? HitTestMode.Default : HitTestMode.None)

      // 卡片主体（真实位置与尺寸插值，内部按屏宽固定排版裁切）
      Stack({ alignContent: Alignment.TopStart }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(Theme.BG)

        Column() {
          // ===== 头图 Banner + 标题 + 沉浸光感返回圆钮 =====
          Stack({ alignContent: Alignment.BottomStart }) {
            if (this.heroBannerUrl().length > 0) {
              Image(this.heroBannerUrl())
                .width('100%')
                .height('100%')
                .objectFit(ImageFit.Cover)
            }
            Column()
              .width('100%')
              .height('100%')
              .linearGradient({
                angle: 180,
                colors: [['#66000000', 0], ['#40050708', 0.38], ['#D0050708', 0.78], [Theme.BG, 1]]
              })
            Column({ space: 6 }) {
              Text(this.heroTitle)
                .fontSize(28)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Text(this.heroSub)
                .fontSize(12)
                .fontColor('#B3FFFFFF')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }
            .width('100%')
            .padding({ left: 20, right: 20, bottom: 14 })
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .height(this.topPad + 156)

          // ===== 顶部类型胶囊行（官方沉浸光感/毛玻璃风格参数，不做假分类） =====
          Scroll() {
            Row({ space: 10 }) {
              ForEach(RANK_TABS, (t: RankTabDef) => {
                Text(t.label)
                  .fontSize(14)
                  .fontWeight(this.activeTabKey === t.key ? FontWeight.Bold : FontWeight.Medium)
                  .fontColor(this.activeTabKey === t.key ? '#14181B' : '#E6FFFFFF')
                  .textAlign(TextAlign.Center)
                  .padding({ left: 17, right: 17 })
                  .height(36)
                  .backgroundColor(this.activeTabKey === t.key ? '#F2F6F8' : '#22FFFFFF')
                  .borderRadius(18)
                  .onClick((): void => {
                    this.onSelectTab(t.key);
                  })
              }, (t: RankTabDef) => 'rt_' + t.key)
            }
            .height(44)
            .padding({ right: 12 })
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')
          .height(46)
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .align(Alignment.Start)
          .padding({ left: 16 })

          // ===== 左侧题材栏 + 右侧排行榜列表 =====
          Row() {
            Scroll() {
              Column({ space: 6 }) {
                ForEach(this.catsForTab(this.activeTabKey), (cat: RankCatItem, idx: number) => {
                  Text(cat.label)
                    .fontSize(13.5)
                    .fontWeight(this.activeCatIdx === idx ? FontWeight.Bold : FontWeight.Normal)
                    .fontColor(this.activeCatIdx === idx ? '#FFFFFF' : '#99FFFFFF')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .textAlign(TextAlign.Center)
                    .width('100%')
                    .padding({ top: 11, bottom: 11 })
                    .backgroundColor(this.activeCatIdx === idx ? '#2A323A' : Color.Transparent)
                    .borderRadius(10)
                    .onClick((): void => {
                      this.onSelectCat(idx);
                    })
                }, (cat: RankCatItem, idx: number) => 'rc_' + cat.genre + '_' + cat.year + '_' + idx)
              }
              .width('100%')
              .padding({ left: 10, right: 6, top: 6, bottom: 30 })
            }
            .width(96)
            .height('100%')
            .scrollBar(BarState.Off)
            .align(Alignment.Top)

            List({ space: 4, scroller: this.listScroller }) {
              ForEach(this.cards, (c: VideoCard, idx: number) => {
                ListItem() {
                  RankDetailRow({ card: c, rank: idx + 1 })
                }
              }, (c: VideoCard, idx: number) => c.id + '_r_' + idx)

              ListItem() {
                Column() {
                  if (this.loadingMore) {
                    Row({ space: 8 }) {
                      LoadingProgress().width(18).height(18).color(Theme.ACCENT)
                      Text('加载更多…').fontSize(12).fontColor('#8CFFFFFF')
                    }
                    .justifyContent(FlexAlign.Center)
                    .padding({ top: 14, bottom: 20 })
                    .width('100%')
                  } else if (!this.hasMore && this.cards.length > 0) {
                    Text('已展示全部榜单内容')
                      .fontSize(12)
                      .fontColor('#73FFFFFF')
                      .width('100%')
                      .textAlign(TextAlign.Center)
                      .padding({ top: 14, bottom: 24 })
                  }
                }
                .width('100%')
              }
            }
            .layoutWeight(1)
            .height('100%')
            .padding({ left: 8, right: 14, top: 4 })
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring)
            .onReachEnd((): void => {
              this.loadMore();
            })
          }
          .width('100%')
          .layoutWeight(1)
          .alignItems(VerticalAlign.Top)

          // 加载/空态覆盖提示
          if (this.loading || this.err.length > 0 || (this.cards.length === 0 && !this.loading)) {
            Column() {
              Blank().height(this.topPad + 210)
              if (this.loading) {
                Column({ space: 10 }) {
                  LoadingProgress().width(30).height(30).color(Theme.ACCENT)
                }
                .padding({ top: 40 })
              } else if (this.err.length > 0) {
                Text(this.err)
                  .fontSize(13)
                  .fontColor('#B3FFFFFF')
                  .padding(20)
                  .onClick((): void => {
                    this.loadCategory(false);
                  })
              } else {
                Text('暂无该分类榜单数据')
                  .fontSize(13)
                  .fontColor('#8CFFFFFF')
                  .padding(20)
              }
            }
            .width('100%')
            .height('100%')
            .position({ x: 96, y: 0 })
            .hitTestBehavior(this.err.length > 0 ? HitTestMode.Default : HitTestMode.None)
          }

          // 顶部返回钮：GlassCircle 内置 HdsNavigation stackBuilder + 官方 systemMaterial 玻璃圆底
          GlassCircle({
            iconRes: $r('app.media.ic_back'),
            btnSize: 38,
            glyphSize: 20,
            onTap: (): void => {
              this.requestClose();
            }
          })
          .position({ x: 16, y: this.topPad })
          .zIndex(20)
        }
        .width(this.winW)
        .height(this.screenH)
        .backgroundColor(Theme.BG)
      }
      .position({ x: this.cardX(), y: this.cardY() })
      .width(this.cardW())
      .height(this.cardH())
      .borderRadius(20 * (1 - this.openProg))
      .clip(true)
      .backgroundColor(Theme.BG)
      .opacity(this.openProg < 0.12 ? this.openProg / 0.12 : 1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Transparent)
  }
}

@Component
struct RankDetailRow {
  @Prop card: VideoCard = emptyRankCard();
  @Prop rank: number = 1;
  @StorageLink('favTick') favTick: number = 1;
  private px: number = 0;
  private py: number = 0;
  private pw: number = 0;
  private ph: number = 0;
  private lastFavMs: number = 0;

  private isSaved(): boolean {
    // 依赖 favTick 触发刷新
    if (this.favTick < 0) {
      return false;
    }
    return FavoriteStore.isFav(this.card.id);
  }

  private metaLine(): string {
    const parts: string[] = [];
    if (this.card.remarks.length > 0 && this.card.remarks.length <= 12) {
      parts.push(this.card.remarks);
    }
    if (this.card.year > 0) {
      parts.push(String(this.card.year));
    }
    if (this.card.genres.length > 0) {
      parts.push(this.card.genres.slice(0, 2).join('/'));
    } else if (this.card.kindLabel.length > 0) {
      parts.push(this.card.kindLabel);
    }
    if (parts.length > 0) {
      return parts.join(' · ');
    }
    return shortBlurb(this.card, 18);
  }

  private toggleFav(): void {
    this.lastFavMs = Date.now();
    const c: VideoCard = this.card;
    const item: SimpleItem = {
      id: c.id,
      title: c.title,
      posterUrl: c.posterUrl,
      sub: this.metaLine(),
      badge: c.remarks,
      kindLabel: c.kindLabel
    };
    FavoriteStore.toggle(item)
      .then((saved: boolean): void => {
        try {
          promptAction.showToast({ message: saved ? '已加入收藏' : '已取消收藏', duration: 1500 });
        } catch (e) {
          // 忽略
        }
      })
      .catch((): void => {});
  }

  build() {
    Row() {
      Text(String(this.rank))
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.rank === 1 ? '#F6D48A' : (this.rank === 2 ? '#E2E8F0' : (this.rank === 3 ? '#D4A37A' : '#7AFFFFFF')))
        .width(28)
        .textAlign(TextAlign.Center)

      Stack() {
        Image($r('app.media.ic_drama'))
          .width(22)
          .height(22)
          .fillColor('#5A606A')
        if (this.card.posterUrl.length > 0 && this.card.posterUrl.indexOf('placeholder') < 0) {
          Image(this.card.posterUrl)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
        }
      }
      .backgroundColor('#1F2328')
      .width(54)
      .height(72)
      .borderRadius(7)
      .clip(true)
      .margin({ left: 8, right: 12 })
      .onAreaChange((_o: Area, n: Area): void => {
        this.px = Router.toVp(n.globalPosition.x);
        this.py = Router.toVp(n.globalPosition.y);
        this.pw = Router.toVp(n.width);
        this.ph = Router.toVp(n.height);
      })

      Column({ space: 6 }) {
        Text(this.card.title)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor('#F4FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(this.metaLine())
          .fontSize(11.5)
          .fontColor('#8CFFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      // 右侧收藏 + 圆钮（真实收藏能力）
      Stack() {
        Image(this.isSaved() ? $r('app.media.ic_fav') : $r('app.media.ic_plus'))
          .width(this.isSaved() ? 15 : 16)
          .height(this.isSaved() ? 15 : 16)
          .objectFit(ImageFit.Contain)
          .fillColor(this.isSaved() ? Theme.ACCENT_TEXT : '#E6FFFFFF')
      }
      .width(28)
      .height(28)
      .borderRadius(14)
      .backgroundColor(this.isSaved() ? Theme.ACCENT : '#1AFFFFFF')
      .margin({ left: 10 })
      .onClick((): void => {
        this.toggleFav();
      })
    }
    .width('100%')
    .padding({ top: 7, bottom: 7 })
    .alignItems(VerticalAlign.Center)
    .border({ width: { bottom: 0.5 }, color: '#14FFFFFF' })
    .onClick((): void => {
      if (Date.now() - this.lastFavMs < 350) {
        return;
      }
      openCardStretch(this.card.posterUrl, this.card.id, this.px, this.py, this.pw, this.ph, 8);
    })
  }
}

function emptyRankCard(): VideoCard {
  return {
    id: '', workId: '', title: '', kind: '', kindLabel: '', year: 0, area: '', genres: [], actors: [], directors: [],
    posterUrl: '', carouselUrl: '', backdropUrl: '', remarks: '', heatValue: 0, playbackCount: 0, description: ''
  };
}
