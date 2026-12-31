// 首页（按华为视频参考视频与红框标注图还原）：
// 1) 通顶大轮播（海报飞行 fly）+ 艺术字片名 + 题材标签与看点文案 + 通栏分段进度条；
// 2) 带图标频道胶囊行：展开态为深灰实心胶囊；上滑吸顶时交接为「玻璃轨道 + 细描边胶囊 + 右侧搜索玻璃圆钮」，
//    「首页」与 AI 圆钮淡出，切换平滑无跳动，且全程保留官方 HdsNavigation GRADIENT_BLUR 与沉浸光感材质；
// 3) 精选与各频道差异化原生楼层（续看、今日热播、题材大卡、排行榜、专题、预约、语义找片/片库跳转）；
// 4) 底部 Tab 为 4 个：首页 / AI搜剧 / 短剧 / 我的（镜界已移除）。
import { display } from '@kit.ArkUI';
import { Theme } from '../common/Theme';
import { Router } from '../common/Router';
import { chunkCards, fillerCount } from '../common/Format';
import { GlassMat, HdsGlassScaffold } from '../common/HdsGlass';
import { HistoryItem, HomeSection, VideoCard, emptyCard } from '../model/Models';
import { BrowseQuery, SouJuApi, newBrowseQuery } from '../data/SouJuApi';
import { fallbackSections } from '../data/FallbackData';
import { HOME_CHANNELS, HomeChannelItem } from '../data/Constants';
import { TOPIC_CURATED_COVERS } from '../data/TopicCovers';
import { Store } from '../data/Store';
import {
  EditorialFeatureCard,
  FeatureBannerCard,
  FullRankRow,
  HwPosterCard,
  HwSectionTitle,
  HwWideCard,
  RankBoardCard,
  HwTop5BoardCard,
  ReserveCard,
  ReserveStore,
  SquareCard,
  TopicBigCard,
  cornerBadgeText,
  shortBlurb,
  toRankEntries
} from '../components/HomeWidgets';

interface RankBoardSpec {
  key: string;
  over: string;
  title: string;
  kind: string;
  genre: string;
  year: string;
  cards: VideoCard[];
  footer: string;
}

interface HwRankBoardSpec {
  key: string;
  over: string;
  title: string;
  kind: string;
  genre: string;
  year: string;
  sort: string;
  cards: VideoCard[];
}

interface HwBatchTask {
  gi: number;
  bi: number;
}

interface HwRankGroupSpec {
  key: string;
  label: string;
  boards: HwRankBoardSpec[];
}

@Component
export struct HomeView {
  @StorageProp('topPad') topPad: number = 39;
  @StorageProp('bottomPad') bottomPad: number = 24;
  @StorageLink('historyTick') historyTick: number = 0;

  @State channel: string = 'recommend';
  @State chMeta: HomeChannelItem = HOME_CHANNELS[0];
  @State sections: HomeSection[] = fallbackSections();
  @State bannerIdx: number = 0;
  // 窗口逻辑宽度（vp）：平板/横屏时用于切换轮播比例、网格列数等自适应布局
  @State winWvp: number = 392;
  @State winHvp: number = 850;

  // 页头与吸顶交接状态
  @State isSticky: boolean = false;
  @State topBarOpacity: number = 1;
  @State pillsScreenY: number = -1;
  @State headerBlurRatio: number = 0;

  // 首页横向推荐数据池
  @State hotPool: VideoCard[] = [];
  @State hotPoolReady: boolean = false;
  @State poolSeries: VideoCard[] = [];
  @State poolMovie: VideoCard[] = [];
  @State poolAnime: VideoCard[] = [];

  // 当前频道楼层数据
  @State chCards: VideoCard[] = [];
  @State subA: VideoCard[] = [];
  @State subB: VideoCard[] = [];
  @State chLoading: boolean = false;
  @State chErr: string = '';
  @State chHasMore: boolean = false;
  @State chLoadingMore: boolean = false;
  private chPage: number = 1;
  private chSeq: number = 0;
  private channelCache: Map<string, VideoCard[]> = new Map();
  private topicPoolMap: Map<string, VideoCard[]> = new Map();
  @State topicCoverVer: number = 0;

  // 排行榜频道完整榜单
  @State rankKind: string = '';
  @State rankFull: VideoCard[] = [];
  @State rankFullLoading: boolean = false;
  @State hwRankGroups: HwRankGroupSpec[] = [];
  private hwRankLoading: boolean = false;
  private rankCardWvp: number = 284;

  // 精选上拉加载更多 / 更多好片随机推荐
  @State feedMore: VideoCard[] = [];
  @State feedMoreLoading: boolean = false;
  private feedMorePage: number = 1;
  private feedMoreDone: boolean = false;
  @State feedRandomList: VideoCard[] = [];
  private feedSeed: number = 20261230;

  private scroller: Scroller = new Scroller();
  private inlinePillScroller: Scroller = new Scroller();
  private bannerRects: Map<string, number[]> = new Map();
  private pillRowScreenY: number = 9999;

  // 吸顶白胶囊顶部所在屏幕 y（vp）：与 HomeHeaderBar 吸顶 Row(margin top 40.4, 高 48, 胶囊高 41.5) 严格对齐
  private stickyLineY(): number {
    return this.topPad + 29.65;
  }
  private bannerHeightVp: number = 431.4;
  private pillRestY: number = 0;

  aboutToAppear(): void {
    try {
      const disp = display.getDefaultDisplaySync();
      const screenW: number = disp.width / disp.densityPixels;
      if (screenW > 240) {
        this.winWvp = screenW;
        // 手机取屏宽 0.72 露出下一张榜卡一角；平板限宽，避免单张榜卡占满整屏
        this.rankCardWvp = screenW >= 640 ? Math.min(340, Math.round(screenW * 0.32)) : Math.round(screenW * 0.72);
      }
    } catch (e) {
      this.rankCardWvp = 284;
    }
    this.chMeta = this.channelItemByKey(this.channel);
    ReserveStore.init();
    this.loadHome();
    this.loadPools().then(() => {
      // 等全网真实热播池就绪后再填充下方推荐，保证按热度从高到低排列
      this.appendFeedRandomBatch(18);
      this.appendFeedRandomBatch(18);
      if (this.channel === 'rank') {
        this.loadHwRankGroups();
      }
    });
    this.preloadTopicCovers(this.channelItemByKey('recommend'));
  }

  // ===== 数据加载 =====

  private cleanCards(list: VideoCard[]): VideoCard[] {
    const out: VideoCard[] = [];
    for (let i = 0; i < list.length; i++) {
      const c: VideoCard = list[i];
      if (c.kind === 'adult' || c.kindLabel === '成人') {
        continue;
      }
      out.push(c);
    }
    return out;
  }

  private dedup(list: VideoCard[]): VideoCard[] {
    const seen: Set<string> = new Set<string>();
    const out: VideoCard[] = [];
    for (let i = 0; i < list.length; i++) {
      const c: VideoCard = list[i];
      if (c.id.length === 0 || seen.has(c.id)) {
        continue;
      }
      seen.add(c.id);
      out.push(c);
    }
    return out;
  }

  private async fetchKind(kind: string, genre: string, sort: string, limit: number, page: number = 1): Promise<VideoCard[]> {
    const q: BrowseQuery = newBrowseQuery();
    q.kind = kind;
    q.genre = genre;
    q.sort = sort;
    q.limit = limit;
    q.page = page;
    const r = await SouJuApi.browse(q);
    return this.cleanCards(r.cards);
  }

  private async loadHome(): Promise<void> {
    try {
      const list: HomeSection[] = await SouJuApi.homeFeed();
      const cleaned: HomeSection[] = [];
      for (let i = 0; i < list.length; i++) {
        const cs: VideoCard[] = this.cleanCards(list[i].cards);
        if (cs.length > 0) {
          cleaned.push({ id: list[i].id, title: list[i].title, subtitle: list[i].subtitle, cards: cs });
        }
      }
      if (cleaned.length > 0) {
        this.sections = cleaned;
      }
    } catch (e) {
      // 网络异常时保留兜底首屏
    }
  }

  private sortByHeat(list: VideoCard[]): VideoCard[] {
    const arr: VideoCard[] = list.slice();
    arr.sort((a: VideoCard, b: VideoCard): number => {
      const ha: number = a.heatValue !== undefined ? a.heatValue : 0;
      const hb: number = b.heatValue !== undefined ? b.heatValue : 0;
      if (hb !== ha) {
        return hb - ha;
      }
      const pa: number = a.playbackCount !== undefined ? a.playbackCount : 0;
      const pb: number = b.playbackCount !== undefined ? b.playbackCount : 0;
      return pb - pa;
    });
    return arr;
  }

  private async loadPools(): Promise<void> {
    // 全网热播总榜（不带类型，按最近热度实时排序）作为首页顶部轮播 / 榜单 / 推荐的第一数据源
    let hot: VideoCard[] = [];
    try {
      hot = await this.fetchKind('', '', 'heat_desc', 30);
    } catch (e) {
      // 忽略
    }
    try {
      this.poolSeries = await this.fetchKind('series', '', 'heat_desc', 24);
    } catch (e) {
      // 忽略
    }
    try {
      this.poolMovie = await this.fetchKind('movie', '', 'heat_desc', 24);
    } catch (e) {
      // 忽略
    }
    try {
      this.poolAnime = await this.fetchKind('anime', '', 'heat_desc', 24);
    } catch (e) {
      // 忽略
    }
    // 综合热播池：全网热榜 + 各类型热榜 + 首页楼层卡片，按 heatValue 全局降序（不再按类型拼接固定顺序）
    let all: VideoCard[] = hot.concat(this.poolSeries, this.poolMovie, this.poolAnime);
    for (let i = 0; i < this.sections.length; i++) {
      all = all.concat(this.sections[i].cards);
    }
    const merged: VideoCard[] = this.dedup(all);
    if (merged.length > 0) {
      this.hotPool = this.sortByHeat(merged);
      this.hotPoolReady = true;
    }
  }

  private channelItem(): HomeChannelItem {
    for (let i = 0; i < HOME_CHANNELS.length; i++) {
      if (HOME_CHANNELS[i].key === this.channel) {
        return HOME_CHANNELS[i];
      }
    }
    return HOME_CHANNELS[0];
  }

  private selectChannel(key: string): void {
    if (this.channel === key) {
      return;
    }
    this.channel = key;
    const item: HomeChannelItem = this.channelItemByKey(key);
    this.chMeta = item;
    this.preloadTopicCovers(item);
    // 让被点胶囊自动滚到可见靠前位置（展开态与吸顶态同步滚动）
    this.revealPill(key);
    if (this.isSticky) {
      setTimeout(() => {
        this.scrollToStickyTop();
      }, 120);
      setTimeout(() => {
        this.scrollToStickyTop();
      }, 320);
    }
    if (key === 'recommend') {
      return;
    }
    if (key === 'rank') {
      this.loadHwRankGroups();
      return;
    }
    // 缓存秒开 + 后台刷新
    const cached: VideoCard[] | undefined = this.channelCache.get(key);
    if (cached !== undefined && cached.length > 0) {
      this.chCards = cached;
      this.chLoading = false;
      this.refreshChannelMain(key, false);
    } else {
      this.chCards = [];
      this.subA = [];
      this.subB = [];
      this.chLoading = true;
      this.chErr = '';
      this.refreshChannelMain(key, true);
    }
    this.loadChannelSubs(key);
  }

  private async refreshChannelMain(key: string, showLoading: boolean): Promise<void> {
    const seq: number = ++this.chSeq;
    this.chPage = 1;
    if (showLoading) {
      this.chLoading = true;
    }
    this.chErr = '';
    const item: HomeChannelItem = this.channelItemByKey(key);
    try {
      const list: VideoCard[] = await this.fetchKind(item.kind, item.genre, 'heat_desc', 30, 1);
      if (seq !== this.chSeq) {
        return;
      }
      this.chCards = list;
      this.channelCache.set(key, list);
      this.chHasMore = list.length >= 15;
    } catch (e) {
      if (seq !== this.chSeq) {
        return;
      }
      if (this.chCards.length === 0) {
        this.chErr = '频道加载失败，点击重试';
      }
    }
    if (seq === this.chSeq) {
      this.chLoading = false;
    }
  }

  private channelItemByKey(key: string): HomeChannelItem {
    for (let i = 0; i < HOME_CHANNELS.length; i++) {
      if (HOME_CHANNELS[i].key === key) {
        return HOME_CHANNELS[i];
      }
    }
    return HOME_CHANNELS[0];
  }

  private async loadChannelSubs(key: string): Promise<void> {
    const seq: number = this.chSeq;
    const item: HomeChannelItem = this.channelItemByKey(key);
    const gs: string[] = item.genres;
    const g1: string = gs.length > 1 ? gs[1] : '喜剧';
    const g2: string = gs.length > 2 ? gs[2] : '爱情';
    const res: VideoCard[][] = await Promise.all([
      this.fetchTopicPool(item, g1),
      this.fetchTopicPool(item, g2)
    ]);
    if (seq !== this.chSeq) {
      return;
    }
    this.subA = res[0].length >= 4 ? res[0] : this.chCards.slice(0, 12);
    this.subB = res[1].length >= 4 ? res[1] : this.chCards.slice(0, 12);
  }

  private loadChannelMore(): void {
    if (this.chLoading || this.chLoadingMore || !this.chHasMore) {
      return;
    }
    this.chLoadingMore = true;
    const key: string = this.channel;
    const item: HomeChannelItem = this.channelItem();
    const nextPage: number = this.chPage + 1;
    const seq: number = this.chSeq;
    this.fetchKind(item.kind, item.genre, 'heat_desc', 24, nextPage)
      .then((list: VideoCard[]) => {
        if (seq !== this.chSeq) {
          return;
        }
        this.chPage = nextPage;
        this.chCards = this.dedup(this.chCards.concat(list));
        this.chHasMore = list.length >= 10;
        this.channelCache.set(key, this.chCards);
      })
      .catch(() => {
        // 保留已加载内容
      })
      .finally(() => {
        if (seq === this.chSeq) {
          this.chLoadingMore = false;
        }
      });
  }

  private loadRankFull(): void {
    if (this.rankFullLoading) {
      return;
    }
    this.rankFullLoading = true;
    const rk: string = this.rankKind;
    this.fetchKind(rk, '', 'heat_desc', 30, 1)
      .then((list: VideoCard[]) => {
        this.rankFull = list;
      })
      .catch(() => {
        this.rankFull = this.allHot().slice(0, 30);
      })
      .finally(() => {
        this.rankFullLoading = false;
      });
  }

  private loadFeedMore(): void {
    if (this.feedMoreLoading || this.feedMoreDone) {
      return;
    }
    this.feedMoreLoading = true;
    const next: number = this.feedMorePage + 1;
    this.fetchKind('', '', 'heat_desc', 18, next)
      .then((list: VideoCard[]) => {
        this.feedMorePage = next;
        this.feedMore = this.dedup(this.feedMore.concat(list));
        if (list.length < 18) {
          this.feedMoreDone = true;
        }
        if (list.length > 0) {
          this.appendFeedRandomBatch(6);
        }
      })
      .catch(() => {
        // 网络异常时保留已加载的热榜内容，不再随机塞入旧片
      })
      .finally(() => {
        this.feedMoreLoading = false;
      });
  }

  private feedPool(): VideoCard[] {
    return this.sortByHeat(this.cleanCards(this.dedup(
      this.allHot()
        .concat(this.poolSeries)
        .concat(this.poolMovie)
        .concat(this.poolAnime)
        .concat(this.feedMore)
        .concat(this.chCards)
        .concat(this.subA)
        .concat(this.subB)
    )));
  }

  // 追加一批推荐卡片：按最近热度从高到低依次填充（不再随机洗牌/固定顺序），本地池用尽后分页拉取全网热榜补充
  private appendFeedRandomBatch(count: number): void {
    const pool: VideoCard[] = this.feedPool();
    if (pool.length === 0) {
      return;
    }
    const used: Set<string> = new Set<string>();
    for (let i = 0; i < this.feedRandomList.length; i++) {
      used.add(this.feedRandomList[i].id);
    }
    const cand: VideoCard[] = pool.filter((c: VideoCard): boolean => !used.has(c.id));
    if (cand.length === 0) {
      if (!this.feedMoreDone && !this.feedMoreLoading) {
        this.loadFeedMore();
      }
      return;
    }
    const take: VideoCard[] = cand.slice(0, count);
    const merged: VideoCard[] = this.feedRandomList.concat(take);
    // 顺序即热度顺序：只追加不重排；上限 240 张保留热度最高的前 240 张
    this.feedRandomList = merged.length > 240 ? merged.slice(0, 240) : merged;
  }

  // ===== 数据切片辅助 =====

  private banners(): VideoCard[] {
    if (this.hotPool.length >= 6) {
      return this.hotPool.slice(0, 8);
    }
    if (this.sections.length > 0) {
      const s0: VideoCard[] = this.sections[0].cards.slice(0, 6);
      return s0.length > 0 ? s0 : this.poolMovie.slice(0, 6);
    }
    return this.poolMovie.slice(0, 6);
  }

  private allHot(): VideoCard[] {
    if (this.hotPool.length > 0) {
      return this.hotPool;
    }
    let all: VideoCard[] = [];
    for (let i = 0; i < this.sections.length; i++) {
      all = all.concat(this.sections[i].cards);
    }
    return this.sortByHeat(this.dedup(all).concat(this.poolSeries, this.poolMovie, this.poolAnime));
  }

  private slice(list: VideoCard[], start: number, count: number): VideoCard[] {
    return list.slice(start, start + count);
  }

  private safeKindPool(kind: string, genre: string): Promise<VideoCard[]> {
    return this.fetchKind(kind, genre, 'heat_desc', 16, 1).then((list: VideoCard[]): VideoCard[] => {
      return list;
    }).catch((): VideoCard[] => {
      return [];
    });
  }

  private safeQueryPool(kind: string, query: string): Promise<VideoCard[]> {
    const q: BrowseQuery = newBrowseQuery();
    q.kind = kind;
    q.genre = '';
    q.sort = 'heat_desc';
    q.limit = 20;
    q.page = 1;
    q.q = query;
    return SouJuApi.browse(q).then((r): VideoCard[] => {
      return this.cleanCards(r.cards);
    }).catch((): VideoCard[] => {
      return [];
    });
  }

  // 题材对应的语义检索词：让「美食/自然/历史」等题材准确召回该题材影片而非全网热播
  private topicSearchQuery(item: HomeChannelItem, g: string): string {
    if (item.key === 'documentary') {
      if (g === '美食') { return '美食纪录片 舌尖上的中国 风味人间'; }
      if (g === '自然') { return '自然纪录片 野生动物 地球脉动 生命'; }
      if (g === '历史') { return '历史纪录片 中国通史 朝代文明'; }
      if (g === '人文') { return '人文纪录片 社会百态 传统文化'; }
      if (g === '科技' || g === '科学') { return '科技科普纪录片 宇宙探索'; }
      if (g === '地理' || g === '旅游') { return '地理风光旅行纪录片'; }
      return g + ' 纪录片';
    }
    if (item.key === 'kids') {
      return '适合儿童观看的' + g + '动画片';
    }
    if (item.key === 'movie') {
      return g + '题材电影';
    }
    if (item.key === 'series') {
      return g + '题材电视剧';
    }
    if (item.key === 'variety') {
      return g + '综艺';
    }
    if (item.key === 'anime') {
      return g + '动漫';
    }
    if (item.key === 'short_drama') {
      return g + '短剧';
    }
    return g;
  }

  private topicScore(c: VideoCard, g: string): number {
    let score: number = 0;
    if (c.title.indexOf(g) >= 0) {
      score += 120;
    }
    for (let i = 0; i < c.genres.length; i++) {
      if (c.genres[i].indexOf(g) >= 0 || (g.length >= 2 && c.genres[i] === g.substring(0, 2))) {
        score += 70;
        break;
      }
    }
    if (c.kindLabel.indexOf(g) >= 0) {
      score += 40;
    }
    if (c.remarks.indexOf(g) >= 0) {
      score += 20;
    }
    return score;
  }

  // 按题材真实拉取作品池（精确 genre + 语义检索合并去重，按题材相关度优先排序并带缓存）
  private async fetchTopicPool(item: HomeChannelItem, g: string): Promise<VideoCard[]> {
    const cacheKey: string = item.key + '|' + g;
    const cached: VideoCard[] | undefined = this.topicPoolMap.get(cacheKey);
    if (cached !== undefined && cached.length > 0) {
      return cached;
    }
    const pair: VideoCard[][] = await Promise.all([
      this.safeKindPool(item.kind, g),
      this.safeQueryPool(item.kind, this.topicSearchQuery(item, g))
    ]);
    let merged: VideoCard[] = this.dedup(pair[0].concat(pair[1]));
    if (merged.length === 0) {
      const fallback: VideoCard[] = await this.safeQueryPool('', this.topicSearchQuery(item, g));
      merged = this.dedup(fallback);
    }
    // 按题材相关度降序排（稳定排序保留同分内的热度顺序），无海报的卡不参与配图但仍排后
    merged.sort((a: VideoCard, b: VideoCard): number => {
      const pa: number = a.posterUrl.length > 0 ? 0 : -50;
      const pb: number = b.posterUrl.length > 0 ? 0 : -50;
      return (this.topicScore(b, g) + pb) - (this.topicScore(a, g) + pa);
    });
    if (merged.length > 0) {
      this.topicPoolMap.set(cacheKey, merged);
      this.topicCoverVer += 1;
    }
    return merged;
  }

  // 预加载某频道前若干题材的真实配图池，分批并发避免请求洪峰
  private async preloadTopicCovers(item: HomeChannelItem): Promise<void> {
    const gs: string[] = [];
    for (let i = 1; i < item.genres.length && gs.length < 8; i++) {
      gs.push(item.genres[i]);
    }
    for (let i = 0; i < gs.length; i += 4) {
      const batch: Promise<VideoCard[]>[] = [];
      for (let j = i; j < i + 4 && j < gs.length; j++) {
        batch.push(this.fetchTopicPool(item, gs[j]));
      }
      await Promise.all(batch);
    }
  }

  private topicCoverUrls(g: string): string[] {
    const out: string[] = [];
    const seen: Set<string> = new Set<string>();
    const pushUrl = (u: string): void => {
      if (u.length > 8 && u.indexOf('placeholder') < 0 && !seen.has(u)) {
        seen.add(u);
        out.push(u);
      }
    };
    // 1. 优先使用已核验画面内容的精选海报池（首屏秒出、保证配图与题材一致）
    const curated: string[] | undefined = TOPIC_CURATED_COVERS.get(this.channel + '|' + g);
    if (curated !== undefined) {
      for (let i = 0; i < curated.length; i++) {
        pushUrl(curated[i]);
      }
    }
    const collect = (src: VideoCard[]): void => {
      for (let i = 0; i < src.length && i < 14 && out.length < 10; i++) {
        if (src[i].posterUrl.indexOf('placeholder') < 0) {
          pushUrl(src[i].posterUrl);
        }
      }
      for (let i = 0; i < src.length && i < 10 && out.length < 12; i++) {
        if (src[i].backdropUrl.length > 8) {
          pushUrl(src[i].backdropUrl);
        }
      }
    };
    // 2. 无精选配置或精选不足时，用该题材真实作品池 / 频道海报池补充备选
    const pool: VideoCard[] | undefined = this.topicPoolMap.get(this.channel + '|' + g);
    if (pool !== undefined && pool.length > 0) {
      collect(pool);
    }
    if (out.length === 0 || g === '全部') {
      collect(this.channel === 'recommend' ? this.allHot() : this.chCards);
    }
    return out;
  }

  private continueList(): VideoCard[] {
    const out: VideoCard[] = [];
    const pool: VideoCard[] = this.allHot().concat(this.poolSeries, this.poolMovie);
    const hist: HistoryItem[] = Store.getHistory();
    const used: Set<string> = new Set<string>();
    for (let i = 0; i < hist.length && out.length < 10; i++) {
      const h: HistoryItem = hist[i];
      let found: VideoCard = emptyCard();
      for (let j = 0; j < pool.length; j++) {
        if (pool[j].id === h.id) {
          found = pool[j];
          break;
        }
      }
      if (found.id.length === 0 && h.posterUrl.length > 0) {
        found.id = h.id;
        found.title = h.title;
        found.posterUrl = h.posterUrl;
        found.backdropUrl = h.posterUrl;
        found.carouselUrl = h.posterUrl;
      }
      if (found.id.length > 0 && !used.has(found.id)) {
        used.add(found.id);
        out.push(found);
      }
    }
    const more: VideoCard[] = this.poolSeries.length > 0 ? this.poolSeries : this.allHot();
    for (let i = 0; i < more.length && out.length < 10; i++) {
      const c: VideoCard = more[i];
      if (!used.has(c.id)) {
        used.add(c.id);
        out.push(c);
      }
    }
    return out;
  }

  private pillEstWidth(label: string): number {
    return label.length * 14.5 + 17 + 6 + 32 + 10;
  }

  private revealPill(key: string): void {
    let prefix: number = 0;
    for (let i = 0; i < HOME_CHANNELS.length; i++) {
      if (HOME_CHANNELS[i].key === key) {
        break;
      }
      prefix += this.pillEstWidth(HOME_CHANNELS[i].label);
    }
    const target: number = Math.max(0, prefix - 26);
    try {
      this.inlinePillScroller.scrollTo({ xOffset: target, yOffset: 0, animation: { duration: 260, curve: Curve.EaseOut } });
    } catch (e) {
      // 忽略
    }
  }

  // 唯一胶囊行连续吸顶模型：位置 = max(吸顶目标线, 原位自然位置)，逐像素跟随滚动、到线原地停住，绝不跳变
  private updatePillScrollPos(): void {
    let offY: number = 0;
    try {
      offY = this.scroller.currentOffset().yOffset;
    } catch (e) {
      offY = 0;
    }
    const restY: number = this.pillRestY > 0 ? this.pillRestY : (this.topPad + this.bannerHeightVp + 20);
    const naturalY: number = restY - offY;
    // 相对 HDS 标题栏行（屏幕 Y = topPad，高 56vp）的偏移：吸顶居中偏移 = 8vp
    this.pillsScreenY = Math.max(8, naturalY - this.topPad);

    // 「首页」在胶囊接近吸顶线的最后 70vp 行程内平滑上移渐隐，交接后彻底隐藏不重叠
    const dist: number = naturalY - (this.topPad + 48);
    const alpha: number = dist <= 0 ? 0 : (dist >= 70 ? 1 : dist / 70);
    this.topBarOpacity = alpha;
    const stickyNow: boolean = alpha <= 0.01;
    if (this.isSticky !== stickyNow) {
      this.isSticky = stickyNow;
    }

    // 官方页头 GRADIENT_BLUR：在顶部静止时完全不模糊，向上滑动后模糊度随滚动平滑渐增
    const br: number = Math.max(0, Math.min(1, (offY - 6) / 110));
    if (Math.abs(br - this.headerBlurRatio) > 0.004 || (br === 0 && this.headerBlurRatio !== 0) || (br === 1 && this.headerBlurRatio !== 1)) {
      this.headerBlurRatio = br;
    }
  }

  private applySticky(v: boolean): void {
    this.isSticky = v;
  }

  // ===== 点击跳转 =====

  private openCatalog(kind: string, genre: string, title: string, query: string = ''): void {
    Router.pushCatalog(kind, genre, title, 'heat_desc', query);
  }

  private topicClick(g: string): void {
    const item: HomeChannelItem = this.channelItem();
    let kind: string = item.kind;
    if (item.key === 'kids') {
      if (g === '全部') {
        this.openCatalog('', '儿童', '少儿片库', '');
        return;
      }
      const mapped: string = g === '亲子' ? '' : g;
      if (mapped.length === 0) {
        this.openCatalog('', '儿童', '亲子合家欢', '合家欢动画');
      } else {
        this.openCatalog('', '儿童', '少儿 · ' + g, '适合儿童观看的' + g + '动画');
      }
      return;
    }
    if (item.key === 'recommend') {
      kind = '';
    }
    if (g === '全部') {
      this.openCatalog(kind, '', item.label + '全片库', '');
      return;
    }
    // 常见标准题材走精确 genre 筛选；个性化标签用语义找片补充召回更准
    const exactGenres: string[] = ['古装', '谍战', '都市', '悬疑', '喜剧', '军旅', '科幻', '动作', '爱情', '喜剧', '战争',
      '真人秀', '脱口秀', '搞笑', '竞技', '情感', '访谈', '热血', '奇幻', '古风', '治愈', '恋爱', '武侠', '玄幻', '罪案'];
    if (exactGenres.indexOf(g) >= 0) {
      this.openCatalog(kind, g, item.label + ' · ' + g, '');
    } else {
      this.openCatalog(kind, '', item.label + ' · ' + g, this.topicSearchQuery(item, g));
    }
  }

  private genreChip(c: VideoCard): string {
    if (c.genres.length > 0) {
      return c.genres[0].length > 4 ? c.genres[0].substring(0, 4) : c.genres[0];
    }
    return c.kindLabel.length > 0 ? c.kindLabel : '精选';
  }

  private bannerLine(c: VideoCard): string {
    return shortBlurb(c, 20);
  }

  private artFontSize(title: string): number {
    if (title.length >= 9) {
      return 32;
    }
    if (title.length >= 6) {
      return 38;
    }
    return 44;
  }

  // ===== 顶部页头（HDS titleBar 内渲染，位于官方渐变模糊层之上，清晰且点击无遮挡） =====

  // 单个频道胶囊：expanded=false 展开态深灰实心；sticky=true 吸顶态玻璃细描边
  @Builder
  pillItem(t: HomeChannelItem, sticky: boolean) {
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
      width: this.channel === t.key ? 0 : 0.8,
      color: '#36FFFFFF'
    })
    .systemMaterial(this.channel === t.key ? undefined : GlassMat.pillGlass())
    .animation({ duration: 180, curve: Curve.EaseOut })
    .onClick((): void => {
      this.selectChannel(t.key);
    })
  }

  // 原位胶囊行（位于轮播下方，滚动到吸顶线时隐藏内容保留占位高度，做到零抖动交接）
  @Builder
  inlinePillsRow() {
    Row() {
      Scroll(this.inlinePillScroller) {
        Row({ space: 10 }) {
          ForEach(HOME_CHANNELS, (t: HomeChannelItem) => {
            this.pillItem(t, false)
          }, (t: HomeChannelItem) => 'ip_' + t.key)
        }
        .height(41.5)
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .height(41.5)
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height(41.5)
    .padding({ left: Theme.PAGE_PAD, right: Theme.PAGE_PAD })
    .opacity(this.isSticky ? 0 : 1)
    .onAreaChange((_o: Area, n: Area): void => {
      // 仅在未滚动时记录原位胶囊基准屏幕 Y（vp），滚动过程由 updatePillScrollPos 用滚动偏移精确推算
      let offY: number = 0;
      try {
        offY = this.scroller.currentOffset().yOffset;
      } catch (e) {
        offY = 0;
      }
      if (Math.abs(offY) < 2 || this.pillRestY === 0) {
        this.pillRestY = Router.toVp(n.globalPosition.y) + offY;
      }
      this.updatePillScrollPos();
    })
  }

  // ===== 通顶大轮播 =====

  @Builder
  bannerFace(c: VideoCard) {
    Image(c.backdropUrl.length > 0 ? c.backdropUrl : c.carouselUrl)
      .width('100%')
      .height('100%')
      .objectFit(ImageFit.Cover)
      .backgroundColor('#15191D')

    // 顶部柔暗渐变，保证状态栏与「首页」可读
    Column()
      .width('100%')
      .height(170)
      .linearGradient({ angle: 180, colors: [['#59000000', 0], ['#00000000', 1]] })
      .hitTestBehavior(HitTestMode.None)
      .position({ x: 0, y: 0 })

    // 底部向深色首页底色柔和融入
    Column()
      .width('100%')
      .height('52%')
      .linearGradient({
        angle: 180,
        colors: [['#00050708', 0.0], ['#6A050708', 0.52], ['#E6050708', 0.88], ['#FF050708', 1.0]]
      })
      .hitTestBehavior(HitTestMode.None)

    Column() {
      // 居中艺术字片名 Logo（仿华为视频轮播海报字标）
      Text(c.title)
        .fontSize(this.artFontSize(c.title))
        .fontWeight(FontWeight.Bold)
        .fontStyle(FontStyle.Italic)
        .letterSpacing(3)
        .fontColor('#FFFFFF')
        .textShadow({ radius: 16, color: '#B3000000', offsetX: 0, offsetY: 4 })
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('88%')
        .textAlign(TextAlign.Center)

      // 左对齐：题材小方标签 + 一句看点文案
      Row({ space: 10 }) {
        Text(this.genreChip(c))
          .fontSize(11.5)
          .fontColor('#E6FFFFFF')
          .backgroundColor('#4D000000')
          .borderRadius(5)
          .padding({ left: 6, right: 6, top: 3, bottom: 3 })
        Text(this.bannerLine(c))
          .fontSize(13)
          .fontColor('#F0FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
          .textShadow({ radius: 6, color: '#80000000' })
      }
      .width('100%')
      .margin({ top: 18 })
      .padding({ left: Theme.PAGE_PAD, right: Theme.PAGE_PAD })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ bottom: 30 })
  }

  @Builder
  bannerBlock() {
    Stack({ alignContent: Alignment.Bottom }) {
      if (this.hotPoolReady && this.banners().length > 0) {
        // 热播池一次性就绪后再挂载 Swiper：避免先渲染兜底列表再整体换数据导致轮播连续快跳
        Swiper() {
          ForEach(this.banners(), (c: VideoCard) => {
            Stack({ alignContent: Alignment.Bottom }) {
              this.bannerFace(c)
            }
            .width('100%')
            .height('100%')
            .onAreaChange((_o: Area, n: Area): void => {
              this.bannerRects.set(c.id, [
                Router.toVp(n.globalPosition.x),
                Router.toVp(n.globalPosition.y),
                Router.toVp(n.width),
                Router.toVp(n.height)
              ]);
            })
            .onClick((event: ClickEvent): void => {
              // 首页顶部大轮播：整卡从当前轮播矩形撑开（点击瞬间用事件面积校正，避免滚动后缓存偏移）
              const r: number[] | undefined = this.bannerRects.get(c.id);
              const cover: string = c.backdropUrl.length > 0 ? c.backdropUrl : c.carouselUrl;
              let bx: number = r !== undefined ? r[0] : 0;
              let by: number = r !== undefined ? r[1] : 0;
              let bw: number = r !== undefined ? r[2] : 0;
              let bh: number = r !== undefined ? r[3] : 0;
              if (event !== undefined && event.target !== undefined && event.target.area !== undefined) {
                const a: Area = event.target.area;
                const aw: number = Router.toVp(a.width);
                const ay: number = Router.toVp(a.globalPosition.y);
                if (aw > 8 && ay > 0) {
                  bx = Router.toVp(a.globalPosition.x);
                  by = ay;
                  bw = aw;
                  bh = Router.toVp(a.height);
                }
              }
              if (bw > 8 && bh > 8) {
                Router.setHeroSource(cover, bx, by, bw, bh, 0, 'stretch');
              }
              Router.pushDetail(c.id);
            })
          }, (c: VideoCard) => 'bn_' + c.id)
        }
        .autoPlay(true)
        .interval(5200)
        .loop(true)
        .indicator(false)
        .duration(560)
        .width('100%')
        .height('100%')
        .onChange((index: number): void => {
          this.bannerIdx = index;
        })
      } else if (this.banners().length > 0) {
        // 热播池加载中的静态占位：只展示首张海报，不启动轮播
        Stack({ alignContent: Alignment.Bottom }) {
          this.bannerFace(this.banners()[0])
        }
        .width('100%')
        .height('100%')
        .onClick((): void => {
          if (this.banners().length > 0) {
            Router.pushDetail(this.banners()[0].id);
          }
        })
      }

      // 通栏均分分段进度条：只在轮播底部渲染一条
      Row({ space: 7 }) {
        ForEach(this.bannerSegs(), (sg: SegItem) => {
          Row()
            .layoutWeight(1)
            .height(2.5)
            .borderRadius(1.5)
            .backgroundColor(sg.active ? '#FFFFFF' : '#59FFFFFF')
        }, (sg: SegItem) => sg.key)
      }
      .width('100%')
      .padding({ left: Theme.PAGE_PAD, right: Theme.PAGE_PAD })
      .margin({ bottom: 11 })
    }
    .width('100%')
    .aspectRatio(this.bannerRatio())
    .onAreaChange((_o: Area, n: Area): void => {
      this.bannerHeightVp = Router.toVp(n.height);
    })
  }

  // ===== 复用网格与横滑 Builder =====

  private bannerRatio(): number {
    // 手机保持通顶方卡电影感；平板/宽屏改为 16:9 横版并限制最大高度，避免占满整屏把下方内容挤到屏幕外
    if (this.winWvp >= 600) {
      const maxH: number = Math.min(this.winHvp * 0.58, 440);
      const h: number = Math.min(this.winWvp * 9 / 16, maxH);
      return this.winWvp / Math.max(120, h);
    }
    return 1.02;
  }

  private gridCols(): number {
    if (this.winWvp >= 1000) {
      return 6;
    }
    if (this.winWvp >= 640) {
      return 5;
    }
    return 3;
  }

  private wideCols(): number {
    return this.winWvp >= 640 ? 4 : 2;
  }

  @Builder
  posterGrid(cards: VideoCard[], badgeOverride: string = '') {
    Column() {
      ForEach(chunkCards(cards, this.gridCols()), (row: VideoCard[], ri: number) => {
        Row({ space: 10 }) {
          ForEach(row, (c: VideoCard) => {
            Column() {
              HwPosterCard({
                cardId: c.id,
                posterUrl: c.posterUrl,
                title: c.title,
                sub: shortBlurb(c, 13),
                badge: cornerBadgeText(c, badgeOverride)
              })
            }
            .layoutWeight(1)
          }, (c: VideoCard) => c.id)
          ForEach(this.fillerItems(fillerCount(row.length, this.gridCols())), (f: FillerItem) => {
            Column().layoutWeight(1)
          }, (f: FillerItem) => 'f_' + row[0].id + '_' + f.key)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .margin({ bottom: 18 })
      }, (row: VideoCard[], ri: number) => 'g_' + ri + '_' + (row.length > 0 ? row[0].id : ''))
    }
    .width('100%')
    .padding({ left: Theme.PAGE_PAD, right: Theme.PAGE_PAD })
  }

  private fillerItems(n: number): FillerItem[] {
    const out: FillerItem[] = [];
    for (let i = 0; i < n; i++) {
      out.push({ key: 'fl' + i });
    }
    return out;
  }

  private bannerSegs(): SegItem[] {
    const n: number = this.banners().length;
    const out: SegItem[] = [];
    for (let i = 0; i < n; i++) {
      const active: boolean = i === this.bannerIdx;
      // key 带上选中态：ForEach 仅在 key 变化时才重建子项，否则白条高亮不会跟随轮播切换
      out.push({ key: 'seg_' + i + (active ? '_on' : '_off'), active: active });
    }
    return out;
  }

  private rankItems(): RankFullItem[] {
    const out: RankFullItem[] = [];
    for (let i = 0; i < this.rankFull.length; i++) {
      const c: VideoCard = this.rankFull[i];
      out.push({ key: 'rf_' + c.id + '_' + i, card: c, idx: i });
    }
    return out;
  }

  @Builder
  topicStrip(genres: string[], kindLabel: string) {
    Scroll() {
      Row({ space: 12 }) {
        ForEach(genres, (g: string, gi: number) => {
          TopicBigCard({
            label: g,
            urls: this.topicCoverUrls(g),
            bgColor: this.topicBg(gi),
            textColor: this.topicFg(gi),
            onTap: (cover: string, x: number, y: number, w: number, h: number): void => {
              Router.setCatalogSource(cover, x, y, w, h, 16);
              this.topicClick(g);
            }
          })
        }, (g: string) => 'tp_' + kindLabel + '_' + g)
      }
      .padding({ left: Theme.PAGE_PAD, right: 8 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height(108)
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  private topicBg(i: number): string {
    const arr: string[] = ['#25332B', '#2D2538', '#233340', '#392829', '#253A36', '#33301F'];
    return arr[i % arr.length];
  }

  private topicFg(i: number): string {
    const arr: string[] = ['#F2FFFFFF', '#D4C6FF', '#BDE4FF', '#FFE1D6', '#C8F5E8', '#F5E8A8'];
    return arr[i % arr.length];
  }

  private nonEmptyBoards(boards: RankBoardSpec[]): RankBoardSpec[] {
    const out: RankBoardSpec[] = [];
    for (let i = 0; i < boards.length; i++) {
      if (boards[i].cards.length >= 4) {
        out.push(boards[i]);
      }
    }
    return out;
  }

  @Builder
  rankStrip(boards: RankBoardSpec[]) {
    Scroll() {
      Row({ space: 12 }) {
        ForEach(this.nonEmptyBoards(boards), (b: RankBoardSpec) => {
          RankBoardCard({
            overTitle: b.over,
            title: b.title,
            entries: toRankEntries(b.cards, b.key, 4),
            footerText: b.footer,
            cardW: this.rankCardWvp,
            boardKind: b.kind,
            boardGenre: b.genre,
            boardYear: b.year,
            onMore: (): void => {
              this.gotoRankChannel();
            }
          })
        }, (b: RankBoardSpec) => 'rk_' + b.key)
      }
      .padding({ left: Theme.PAGE_PAD, right: 8 })
      .alignItems(VerticalAlign.Top)
    }
    .width('100%')
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  private gotoRankChannel(): void {
    this.selectChannel('rank');
    // 切到排行榜频道后回到吸顶位置展示榜单
    setTimeout(() => {
      this.scrollToStickyTop();
    }, 120);
    setTimeout(() => {
      this.scrollToStickyTop();
    }, 320);
  }

  // 吸顶态下切换频道或跳排行榜后，定位到胶囊刚好吸顶的临界滚动位置
  private scrollToStickyTop(): void {
    try {
      const target: number = this.channel === 'recommend'
        ? 0
        : Math.max(0, this.bannerHeightVp + 20 - this.stickyLineY());
      this.scroller.scrollTo({
        xOffset: 0,
        yOffset: target,
        animation: { duration: 260, curve: Curve.EaseOut }
      });
    } catch (e) {
      // 忽略
    }
  }

  @Builder
  twoColSquare(list: VideoCard[]) {
    Column() {
      ForEach(chunkCards(this.slice(list, 0, this.wideCols() * 2), this.wideCols()), (row: VideoCard[], ri: number) => {
        Row({ space: 12 }) {
          ForEach(row, (c: VideoCard) => {
            Column() {
              SquareCard({
                cardId: c.id,
                posterUrl: c.posterUrl,
                title: c.title,
                tagText: c.genres.length > 0 ? c.genres.slice(0, 2).join(' · ') : c.kindLabel + '精选'
              })
            }
            .layoutWeight(1)
          }, (c: VideoCard) => 'sq_' + c.id)
          ForEach(this.fillerItems(fillerCount(row.length, this.wideCols())), (f: FillerItem) => {
            Column().layoutWeight(1)
          }, (f: FillerItem) => 'sqf_' + row[0].id + '_' + f.key)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .margin({ bottom: 12 })
      }, (row: VideoCard[], ri: number) => 'sqr_' + ri + '_' + (row.length > 0 ? row[0].id : ''))
    }
    .width('100%')
    .padding({ left: Theme.PAGE_PAD, right: Theme.PAGE_PAD })
  }

  @Builder
  twoColReserve(list: VideoCard[]) {
    Column() {
      ForEach(chunkCards(this.slice(list, 0, this.wideCols() * 2), this.wideCols()), (row: VideoCard[], ri: number) => {
        Row({ space: 12 }) {
          ForEach(row, (c: VideoCard) => {
            Column() {
              ReserveCard({
                cardId: c.id,
                imageUrl: c.backdropUrl.length > 0 ? c.backdropUrl : c.posterUrl,
                title: c.title,
                badge: c.remarks.length > 0 ? c.remarks : '即将上线'
              })
            }
            .layoutWeight(1)
          }, (c: VideoCard) => 'rv_' + c.id)
          ForEach(this.fillerItems(fillerCount(row.length, this.wideCols())), (f: FillerItem) => {
            Column().layoutWeight(1)
          }, (f: FillerItem) => 'rvf_' + row[0].id + '_' + f.key)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .margin({ bottom: 12 })
      }, (row: VideoCard[], ri: number) => 'rvr_' + ri + '_' + (row.length > 0 ? row[0].id : ''))
    }
    .width('100%')
    .padding({ left: Theme.PAGE_PAD, right: Theme.PAGE_PAD })
  }

  // ===== 精选楼层（完整对齐参考视频 0~19s 楼层顺序与卡片形态） =====

  @Builder
  recommendFloors() {
    // 1. 欢迎你回来续看（横版大卡）
    HwSectionTitle({
      title: '欢迎你回来续看',
      rightText: '更多',
      onRight: (): void => {
        this.openCatalog('', '', '最近更新 · 继续追看', '');
      }
    })
    Scroll() {
      Row({ space: 10 }) {
        ForEach(this.continueList(), (c: VideoCard) => {
          HwWideCard({
            cardId: c.id,
            imageUrl: c.backdropUrl.length > 0 ? c.backdropUrl : c.carouselUrl,
            title: c.title,
            sub: shortBlurb(c, 18),
            badge: cornerBadgeText(c),
            showProgress: true,
            progress: 0.32,
            cardW: 198
          })
        }, (c: VideoCard) => 'cont_' + c.id)
      }
      .padding({ left: Theme.PAGE_PAD, right: 16 })
      .alignItems(VerticalAlign.Top)
    }
    .width('100%')
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .margin({ top: 14 })

    // 2. 你的今日热播（3 列竖版海报）
    HwSectionTitle({
      title: '你的今日热播',
      rightText: '更多',
      onRight: (): void => {
        this.openCatalog('', '', '全网今日热播', '');
      }
    })
      .margin({ top: 24, bottom: 14 })
    this.posterGrid(this.slice(this.allHot(), 0, 9))

    // 3. 题材标签大卡横滑（全部 / 古装 / 悬疑…）
    Column() {
        this.topicStrip(this.channelItemByKey('recommend').genres, 'rec')
      }
      .margin({ top: 6, bottom: 8 })

    // 4. 全网影视排行榜（横滑 TOP LIST 卡片）
    HwSectionTitle({
      title: '全网影视排行榜',
      rightText: '更多',
      onRight: (): void => {
        this.gotoRankChannel();
      }
    })
      .margin({ top: 24, bottom: 14 })
    this.rankStrip([
      { key: 'all', over: '根据播放量排序', title: '综合热播榜', kind: '', genre: '', year: '', cards: this.allHot(), footer: '' },
      { key: 'series', over: '根据剧集播放量排序', title: '电视剧热播榜', kind: 'series', genre: '', year: '', cards: this.poolSeries, footer: '' },
      { key: 'movie', over: '根据电影播放量排序', title: '电影热播榜', kind: 'movie', genre: '', year: '', cards: this.poolMovie, footer: '' },
      { key: 'anime', over: '根据动漫播放量排序', title: '动漫热播榜', kind: 'anime', genre: '', year: '', cards: this.poolAnime, footer: '' }
    ])

    // 5. 臻选专题编辑推荐（视觉参考，不使用镜界命名）
    if (this.allHot().length > 10) {
      HwSectionTitle({
        title: '臻选专题 · 不止所见',
        rightText: '',
        showRight: false
      })
        .margin({ top: 24, bottom: 14 })
      Column() {
        EditorialFeatureCard({
          cardId: this.allHot()[9].id,
          imageUrl: this.allHot()[9].carouselUrl.length > 0 ? this.allHot()[9].carouselUrl : this.allHot()[9].backdropUrl,
          title: this.allHot()[9].title,
          sub: shortBlurb(this.allHot()[9], 22),
          issue: '「臻享」第 105 期'
        })
      }
      .width('100%')
      .padding({ left: Theme.PAGE_PAD, right: Theme.PAGE_PAD })
    }

    // 6. 你可能还想看（2 列深底大卡）
    HwSectionTitle({
      title: '你可能还想看',
      rightText: '更多',
      onRight: (): void => {
        this.openCatalog('', '', '猜你喜欢', '');
      }
    })
      .margin({ top: 24, bottom: 14 })
    this.twoColSquare(this.allHot().slice(12, 20))

    // 7. 更多好片：直接展示可加载的随机推荐内容，触底持续追加随机推荐（去掉「即将上线/我的预约」和加载不出来的按钮）
    HwSectionTitle({
      title: '更多好片',
      rightText: '',
      showRight: false
    })
      .margin({ top: 24, bottom: 14 })
    this.posterGrid(this.feedRandomList.length > 0 ? this.feedRandomList : this.slice(this.allHot(), 0, 18))
  }

  // ===== 非精选各频道差异化楼层 =====

  @Builder
  channelFloors() {
    if (this.chLoading && this.chCards.length === 0) {
      // 华为视频频道切换加载态：白圈 + 正在加载… + 骨架海报块
      Column() {
        LoadingProgress()
          .width(40)
          .height(40)
          .color('#FFFFFF')
        Text('正在加载…')
          .fontSize(13)
          .fontColor('#B8FFFFFF')
          .margin({ top: 14 })
      }
      .width('100%')
      .padding({ top: 46, bottom: 40 })
      this.skeletonGrid()
    } else if (this.chErr.length > 0 && this.chCards.length === 0) {
      Column() {
        Text(this.chErr)
          .fontSize(14)
          .fontColor('#B8FFFFFF')
        Text('重试')
          .fontSize(13)
          .fontColor('#111317')
          .backgroundColor('#F0F4F7')
          .borderRadius(16)
          .padding({ left: 24, right: 24, top: 8, bottom: 8 })
          .margin({ top: 14 })
          .onClick((): void => {
            this.refreshChannelMain(this.channel, true);
            this.loadChannelSubs(this.channel);
          })
      }
      .width('100%')
      .padding({ top: 40, bottom: 50 })
    } else {
      if (this.chMeta.key === 'movie') {
        // 电影专属：热播影片 -> 类型大卡 -> TOP LIST 榜 -> 光影专题横幅 -> 即将上线预约
        HwSectionTitle({
          title: this.chMeta.hotTitle,
          rightText: '更多',
          onRight: (): void => {
            this.openCatalog('movie', '', '电影全片库', '');
          }
        })
          .margin({ top: 24, bottom: 14 })
        this.posterGrid(this.slice(this.chCards, 0, 6))

        HwSectionTitle({ title: '按类型找电影', rightText: '', showRight: false })
          .margin({ top: 22, bottom: 14 })
        this.topicStrip(this.chMeta.genres, 'movie')

        HwSectionTitle({ title: '电影排行榜', rightText: '更多', onRight: (): void => { this.gotoRankChannel(); } })
          .margin({ top: 24, bottom: 14 })
        this.rankStrip([
          { key: 'm_hot', over: 'TOP LIST · 根据播放量', title: '电影热播榜', kind: this.chMeta.kind, genre: this.chMeta.genre, year: '', cards: this.chCards, footer: '' },
          { key: 'm_a', over: 'TOP LIST · ' + this.chMeta.genres[1], title: this.chMeta.genres[1] + '热榜', kind: this.chMeta.kind, genre: this.chMeta.genres[1], year: '', cards: this.subA, footer: '' },
          { key: 'm_b', over: 'TOP LIST · ' + this.chMeta.genres[2], title: this.chMeta.genres[2] + '热榜', kind: this.chMeta.kind, genre: this.chMeta.genres[2], year: '', cards: this.subB, footer: '' }
        ])

        if (this.chCards.length >= 14) {
          Column() {
            FeatureBannerCard({
              title: '光影史诗 · 热血银幕',
              sub: '战火与信念交织，口碑大片一次看个够',
              cards: this.slice(this.chCards, 10, 4),
              onTapBanner: (): void => {
                this.openCatalog('movie', '战争', '热血光影佳片', '');
              }
            })
          }
          .width('100%')
          .padding({ left: Theme.PAGE_PAD, right: Theme.PAGE_PAD })
          .margin({ top: 20 })
        }

      } else {
        // 电视剧 / 综艺 / 动漫 / 短剧 / 纪录片 / 少儿：通用但内容独立的华为视频类型频道楼层
        HwSectionTitle({
          title: this.chMeta.hotTitle,
          rightText: '更多',
          onRight: (): void => {
            this.openCatalog(this.chMeta.kind, this.chMeta.genre, this.chMeta.label + '全片库', '');
          }
        })
          .margin({ top: 24, bottom: 14 })
        this.posterGrid(this.slice(this.chCards, 0, 6))

        // 主题标签大卡（横向「全部 / 古装 / 谍战」大卡）
        Column() {
            this.topicStrip(this.chMeta.genres, this.chMeta.key)
          }
          .margin({ top: 8, bottom: 4 })

        // TOP LIST 热播榜横滑（本频道主榜 + 2 个子题材榜）
        HwSectionTitle({
          title: this.chMeta.label + '排行榜',
          rightText: '更多',
          onRight: (): void => { this.gotoRankChannel(); }
        })
          .margin({ top: 24, bottom: 14 })
        this.rankStrip(this.channelBoards(this.chMeta))

        // 新片/新剧抢先看（横版宽卡）
        if (this.chCards.length > 12) {
          HwSectionTitle({
            title: this.chMeta.key === 'documentary' ? '口碑纪录专题' : '新剧抢先看',
            rightText: '更多',
            onRight: (): void => { this.openCatalog(this.chMeta.kind, this.chMeta.genre, this.chMeta.label + '抢先看', ''); }
          })
            .margin({ top: 24, bottom: 14 })
          Scroll() {
            Row({ space: 12 }) {
              ForEach(this.slice(this.chCards, 12, 10), (c: VideoCard) => {
                HwWideCard({
                  cardId: c.id,
                  imageUrl: c.backdropUrl.length > 0 ? c.backdropUrl : c.carouselUrl,
                  title: c.title,
                  sub: shortBlurb(c, 18),
                  badge: c.remarks.length > 0 ? c.remarks : this.chMeta.label,
                  cardW: 224
                })
              }, (c: VideoCard) => 'cw_' + c.id)
            }
            .padding({ left: Theme.PAGE_PAD, right: 8 })
            .alignItems(VerticalAlign.Top)
          }
          .width('100%')
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
        }

        // 更多佳作网格（展示已加载主池 9 张之后的部分，触底加载更多会持续追加到这里）
        HwSectionTitle({
          title: this.chMeta.moreTitle,
          rightText: '片库',
          onRight: (): void => {
            this.openCatalog(this.chMeta.kind, this.chMeta.genre, this.chMeta.label + '全片库', '');
          }
        })
          .margin({ top: 24, bottom: 14 })
        this.posterGrid(this.slice(this.chCards, 9, 60))
        if (this.chLoadingMore) {
          Text('正在加载更多…')
            .fontSize(12)
            .fontColor('#9AFFFFFF')
            .width('100%')
            .textAlign(TextAlign.Center)
            .margin({ top: 6, bottom: 14 })
        } else if (this.chHasMore) {
          Text('上拉加载更多')
            .fontSize(12)
            .fontColor('#9AFFFFFF')
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 6, bottom: 12 })
            .onClick((): void => {
              this.loadChannelMore();
            })
        }
      }
    }
  }

  private channelBoards(item: HomeChannelItem): RankBoardSpec[] {
    const out: RankBoardSpec[] = [
      { key: item.key + '_hot', over: '根据播放量排序', title: item.label + '热播榜', kind: item.kind, genre: item.genre, year: '', cards: this.chCards, footer: '' }
    ];
    if (item.genres.length > 1) {
      out.push({ key: item.key + '_sa', over: item.genres[1] + '题材榜', title: item.genres[1] + '热播榜', kind: item.kind, genre: item.genres[1], year: '', cards: this.subA, footer: '' });
    }
    if (item.genres.length > 2) {
      out.push({ key: item.key + '_sb', over: item.genres[2] + '题材榜', title: item.genres[2] + '热榜', kind: item.kind, genre: item.genres[2], year: '', cards: this.subB, footer: '' });
    }
    return out;
  }

  @Builder
  skeletonGrid() {
    Column() {
      ForEach(['r0', 'r1'], (rk: string) => {
        Row({ space: 10 }) {
          ForEach(['c0', 'c1', 'c2'], (ck: string) => {
            Column().layoutWeight(1).height(178).borderRadius(10).backgroundColor('#14181D')
          }, (ck: string) => 'sk_' + rk + '_' + ck)
        }
        .width('100%')
        .margin({ bottom: 12 })
      }, (rk: string) => 'skr_' + rk)
    }
    .width('100%')
    .padding({ left: Theme.PAGE_PAD, right: Theme.PAGE_PAD })
  }

  // ===== 排行榜频道完整原生榜单（华为视频原版多分类横滑 Top5 大卡） =====

  private rankGroupDefs(): HwRankGroupSpec[] {
    // 仅使用后端真实支持的 heat_desc 热度排序 + 已实测返回充足数据的 kind/genre/year 组合；
    // 不做后端不支持的「最新上线/豆瓣评分/高分」等伪榜，缺数据的组直接不展示（能做就做，做不了不硬塞）。
    const mk = (key: string, over: string, title: string, kind: string, genre: string, year: string = ''): HwRankBoardSpec => {
      return { key, over, title, kind, genre, year, sort: 'heat_desc', cards: [] };
    };
    return [
      { key: 'hot', label: '热门排行榜', boards: [
        mk('hot_all', '根据播放量排序', '综合热播榜', '', ''),
        mk('hot_y2026', '2026 年度热度排序', '年度热片榜', '', '', '2026'),
        mk('hot_act', '动作题材热度排序', '动作热播榜', '', '动作')
      ] },
      { key: 'series', label: '电视剧榜', boards: [
        mk('ser_all', 'TOP LIST', '电视剧热播榜', 'series', ''),
        mk('ser_love', 'TOP LIST', '浪漫爱情榜', 'series', '爱情'),
        mk('ser_cos', 'TOP LIST', '古装热播榜', 'series', '古装')
      ] },
      { key: 'movie', label: '电影榜', boards: [
        mk('mov_all', 'TOP LIST', '电影热播榜', 'movie', ''),
        mk('mov_act', 'TOP LIST', '超燃动作榜', 'movie', '动作'),
        mk('mov_scifi', 'TOP LIST', '科幻大片榜', 'movie', '科幻')
      ] },
      { key: 'variety', label: '综艺榜', boards: [
        mk('var_all', 'TOP LIST', '综艺热播榜', 'variety', ''),
        mk('var_fun', 'TOP LIST', '欢乐搞笑榜', 'variety', '搞笑'),
        mk('var_real', 'TOP LIST', '真人秀榜', 'variety', '真人秀')
      ] },
      { key: 'anime', label: '动漫榜', boards: [
        mk('ani_all', 'TOP LIST', '动漫热播榜', 'anime', ''),
        mk('ani_gu', 'TOP LIST', '仙侠古风榜', 'anime', '古风'),
        mk('ani_hot', 'TOP LIST', '热血奇幻榜', 'anime', '热血')
      ] },
      { key: 'kids', label: '少儿榜', boards: [
        mk('kid_all', 'TOP LIST', '少儿热播榜', '', '儿童'),
        mk('kid_ani', 'TOP LIST', '奇幻动画榜', 'anime', '奇幻')
      ] },
      { key: 'doc', label: '纪录片榜', boards: [
        mk('doc_all', 'TOP LIST', '纪录片热播榜', 'documentary', ''),
        mk('doc_his', 'TOP LIST', '恢弘历史榜', 'documentary', '历史'),
        mk('doc_nat', 'TOP LIST', '自然万象榜', 'documentary', '自然')
      ] },
      { key: 'short', label: '短剧榜', boards: [
        mk('sh_all', 'TOP LIST', '短剧热播榜', 'short_drama', ''),
        mk('sh_sweet', 'TOP LIST', '甜宠短剧榜', 'short_drama', '甜宠'),
        mk('sh_ni', 'TOP LIST', '逆袭短剧榜', 'short_drama', '逆袭')
      ] },
      { key: 'crime', label: '悬疑罪案榜', boards: [
        mk('cri_all', 'TOP LIST', '悬疑热播榜', '', '悬疑'),
        mk('cri_ser', 'TOP LIST', '刑侦剧集榜', 'series', '罪案'),
        mk('cri_spy', 'TOP LIST', '谍战剧集榜', 'series', '谍战')
      ] }
    ];
  }

  private rankFallback(b: HwRankBoardSpec): VideoCard[] {
    const base: VideoCard[] = b.key === 'hot_all' ? this.allHot().slice(0, 10) : this.allHot().concat(this.chCards);
    const out: VideoCard[] = [];
    for (let i = 0; i < base.length; i++) {
      const c: VideoCard = base[i];
      if (b.kind.length > 0 && c.kind !== b.kind) {
        continue;
      }
      if (b.genre.length > 0 && c.genres.indexOf(b.genre) < 0) {
        continue;
      }
      if (b.year.length > 0 && String(c.year) !== b.year) {
        continue;
      }
      out.push(c);
      if (out.length >= 10) {
        break;
      }
    }
    return out;
  }

  private readyHwBoards(boards: HwRankBoardSpec[]): HwRankBoardSpec[] {
    const out: HwRankBoardSpec[] = [];
    for (let i = 0; i < boards.length; i++) {
      if (boards[i].cards.length >= 5) {
        out.push(boards[i]);
      }
    }
    return out;
  }

  private visibleRankGroups(): HwRankGroupSpec[] {
    const out: HwRankGroupSpec[] = [];
    for (let i = 0; i < this.hwRankGroups.length; i++) {
      const g: HwRankGroupSpec = this.hwRankGroups[i];
      if (this.readyHwBoards(g.boards).length > 0) {
        out.push(g);
      }
    }
    return out;
  }

  private loadHwRankGroups(): void {
    if (this.hwRankLoading) {
      return;
    }
    const defs: HwRankGroupSpec[] = this.rankGroupDefs();
    // 先用同类型/题材已有热池预填秒开（不足 5 条的预填先不硬塞，等接口真实数据）
    for (let g = 0; g < defs.length; g++) {
      for (let b = 0; b < defs[g].boards.length; b++) {
        const fb: VideoCard[] = this.rankFallback(defs[g].boards[b]);
        defs[g].boards[b].cards = fb.length >= 5 ? fb : [];
      }
    }
    this.hwRankGroups = defs;
    // 每次进入排行榜都重新拉取全网热榜，保证榜单随最近热度自动更新（不再只加载一次）
    this.hwRankLoading = true;
    this.runHwRankBatches(defs).then((): void => {
      this.hwRankLoading = false;
    }).catch((): void => {
      this.hwRankLoading = false;
    });
  }

  private async runHwRankBatches(defs: HwRankGroupSpec[]): Promise<void> {
    const tasks: Array<HwBatchTask> = [];
    for (let gi = 0; gi < defs.length; gi++) {
      for (let bi = 0; bi < defs[gi].boards.length; bi++) {
        tasks.push({ gi, bi });
      }
    }
    const batchSize: number = 5;
    for (let s = 0; s < tasks.length; s += batchSize) {
      const slice: Array<HwBatchTask> = tasks.slice(s, s + batchSize);
      await Promise.all(slice.map(async (t): Promise<void> => {
        const b: HwRankBoardSpec = defs[t.gi].boards[t.bi];
        try {
          const q: BrowseQuery = newBrowseQuery();
          q.kind = b.kind;
          q.genre = b.genre;
          q.year = b.year;
          q.sort = b.sort;
          q.limit = 14;
          q.page = 1;
          const r = await SouJuApi.browse(q);
          const list: VideoCard[] = this.dedup(this.cleanCards(r.cards));
          // 接口返回不足 5 条说明该榜数据不够，清掉预填也不硬塞假数据
          defs[t.gi].boards[t.bi] = {
            key: b.key,
            over: b.over,
            title: b.title,
            kind: b.kind,
            genre: b.genre,
            year: b.year,
            sort: b.sort,
            cards: list.length >= 5 ? list : []
          };
        } catch (e) {
          // 请求异常时保留已有真实预填
        }
      }));
      // 深拷贝新引用触发 ArkUI ForEach 刷新；key 恒定为 b.key，卡片原地更新行数据不跳动不重叠
      this.hwRankGroups = defs.map((g: HwRankGroupSpec): HwRankGroupSpec => {
        return {
          key: g.key,
          label: g.label,
          boards: g.boards.map((b: HwRankBoardSpec): HwRankBoardSpec => {
            return { key: b.key, over: b.over, title: b.title, kind: b.kind, genre: b.genre, year: b.year, sort: b.sort, cards: b.cards };
          })
        };
      });
    }
  }

  @Builder
  rankChannelPage() {
    Column() {
      ForEach(this.visibleRankGroups(), (g: HwRankGroupSpec, gi: number) => {
        Column() {
          Text(g.label)
            .fontSize(19)
            .fontWeight(FontWeight.Medium)
            .fontColor('#F2FFFFFF')
            .width('100%')
            .padding({ left: 20, right: 20 })
            .margin({ top: gi === 0 ? 10 : 24, bottom: 12 })

          Scroll() {
            Row({ space: 12 }) {
              ForEach(this.readyHwBoards(g.boards), (b: HwRankBoardSpec) => {
                HwTop5BoardCard({
                  overTitle: b.over,
                  title: b.title,
                  entries: toRankEntries(b.cards, b.key, 5),
                  cardW: this.rankCardWvp,
                  boardKind: b.kind,
                  boardGenre: b.genre,
                  boardYear: b.year
                })
              }, (b: HwRankBoardSpec) => 'hwb_' + b.key)
            }
            .padding({ left: 20, right: 20 })
            .alignItems(VerticalAlign.Top)
          }
          .width('100%')
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
        }
        .width('100%')
      }, (g: HwRankGroupSpec) => 'rg_' + g.key)
    }
    .width('100%')
  }

  // ===== 页面主体 =====

  build() {
    HdsGlassScaffold({
      title: '',
      rightKind: 'none',
      bgColor: Theme.BG,
      headerBg: '#00000000',
      headerKind: 'pills',
      headerSticky: this.isSticky,
      headerChannel: this.channel,
      headerAlpha: this.topBarOpacity,
      headerBlurRatio: this.headerBlurRatio,
      headerPillsY: this.pillsScreenY,
      onHeaderChannel: (key: string): void => {
        this.selectChannel(key);
      },
      onAi: (): void => {
        Router.focusAi();
      },
      onSearch: (): void => {
        Router.focusAi();
      }
    }) {
      Stack({ alignContent: Alignment.Top }) {
        Scroll(this.scroller) {
          Column() {
            // 通顶大轮播（Scroll 负上边距抵消 HDS 正文的安全区起点，让海报真正通顶到状态栏后方）
            this.bannerBlock()

            // 原位胶囊行纯透明占位：唯一胶囊行由悬浮层按此基准 Y 连续定位
            Row()
              .width('100%')
              .height(40)
              .margin({ top: 20, bottom: 22 })
              .onAreaChange((_o: Area, n: Area): void => {
                let offY: number = 0;
                try {
                  offY = this.scroller.currentOffset().yOffset;
                } catch (e) {
                  offY = 0;
                }
                if (Math.abs(offY) < 2 || this.pillRestY === 0) {
                  this.pillRestY = Router.toVp(n.globalPosition.y) + offY;
                }
                this.updatePillScrollPos();
              })

            if (this.channel === 'recommend') {
              this.recommendFloors()
            } else if (this.channel === 'rank') {
              this.rankChannelPage()
            } else {
              this.channelFloors()
            }

            Blank().height(this.bottomPad + 112)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .height('100%')
        .margin({ top: 0 })
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .align(Alignment.Top)
        .backgroundColor(Theme.BG)
        .onScroll((_x: number, _y: number): void => {
          this.updatePillScrollPos();
        })
        .onReachEnd((): void => {
          if (this.channel === 'recommend') {
            this.appendFeedRandomBatch(12);
            this.loadFeedMore();
          } else if (this.channel !== 'rank') {
            this.loadChannelMore();
          }
        })

        // 顶部状态栏保护柔光：仅在未吸顶时给状态栏字一点点柔暗可读保护；
        // 吸顶后完全交给官方 HdsNavigation GRADIENT_BLUR 渐变模糊层，让下方海报画面通透模糊透上来，不再盖任何实色黑层。
        Column()
          .width('100%')
          .height(this.topPad + 42)
          .linearGradient({
            angle: 180,
            colors: this.isSticky
              ? [['#00000000', 0.0], ['#00000000', 1.0]]
              : [['#4D050708', 0.0], ['#00050708', 1.0]]
          })
          .margin({ top: 0 })
          .animation({ duration: 200, curve: Curve.EaseOut })
          .hitTestBehavior(HitTestMode.None)
          .zIndex(2)
      }
      .width('100%')
      .height('100%')
      .onAreaChange((_o: Area, n: Area): void => {
        const w: number = Router.toVp(n.width);
        const h: number = Router.toVp(n.height);
        if (w > 100 && Math.abs(w - this.winWvp) > 2) {
          this.winWvp = w;
        }
        if (h > 100 && Math.abs(h - this.winHvp) > 2) {
          this.winHvp = h;
        }
      })
    }
  }
}

interface FillerItem {
  key: string;
}

interface SegItem {
  key: string;
  active: boolean;
}

interface RankFullItem {
  key: string;
  card: VideoCard;
  idx: number;
}

interface RankTabOpt {
  k: string;
  l: string;
}

