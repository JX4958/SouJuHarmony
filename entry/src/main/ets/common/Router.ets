// 轻量路由：用 AppStorage 承载当前叠加的原生子页（AI找剧 / 详情 / 原生播放），Index 据此叠加。
import { ShortDramaItem } from '../model/Models';

export class Router {
  static detailBackHandler: (() => void) | null = null;
  static readonly ROUTE: string = 'navRoute';
  static readonly TAB: string = 'tabIndex';
  private static routeStack: string[] = [];
  static sdWatchItems: ShortDramaItem[] = [];

  static init(): void {
    AppStorage.setOrCreate<string>('navRoute', '');
    AppStorage.setOrCreate<string>('routeId', '');
    AppStorage.setOrCreate<string>('routeTitle', '');
    AppStorage.setOrCreate<string>('routeEpToken', '');
    AppStorage.setOrCreate<string>('catalogKind', '');
    AppStorage.setOrCreate<string>('catalogGenre', '全部');
    AppStorage.setOrCreate<string>('catalogTitle', '分类片库');
    AppStorage.setOrCreate<string>('catalogSort', 'heat_desc');
    AppStorage.setOrCreate<string>('catalogQuery', '');
    AppStorage.setOrCreate<number>('catalogTick', 0);
    AppStorage.setOrCreate<number>('tabIndex', 0);
    AppStorage.setOrCreate<string>('aiQuery', '');
    AppStorage.setOrCreate<number>('aiQueryTick', 0);
    AppStorage.setOrCreate<number>('aiFocusTick', 0);
    AppStorage.setOrCreate<boolean>('detailFullScreen', false);
    // 共享元素源位置矩形（被点海报在屏幕上的真实位置）
    AppStorage.setOrCreate<string>('heroCover', '');
    AppStorage.setOrCreate<number>('heroSrcX', 0);
    AppStorage.setOrCreate<number>('heroSrcY', 0);
    AppStorage.setOrCreate<number>('heroSrcW', 0);
    AppStorage.setOrCreate<number>('heroSrcH', 0);
    AppStorage.setOrCreate<number>('heroSrcR', 10);
    AppStorage.setOrCreate<string>('heroTransMode', 'stretch');
    AppStorage.setOrCreate<boolean>('heroFresh', false);
    // 本次详情会话锁定的退出目标矩形（详情内换剧也不丢失最初进入时的来源）
    AppStorage.setOrCreate<number>('heroExitX', 0);
    AppStorage.setOrCreate<number>('heroExitY', 0);
    AppStorage.setOrCreate<number>('heroExitW', 0);
    AppStorage.setOrCreate<number>('heroExitH', 0);
    AppStorage.setOrCreate<number>('heroExitR', 10);
    AppStorage.setOrCreate<number>('detailBackTick', 0);
    AppStorage.setOrCreate<number>('rankBackTick', 0);
    AppStorage.setOrCreate<string>('rankBoardTitle', '综合热播榜');
    AppStorage.setOrCreate<string>('rankBoardOver', '根据实时播放量热度排序');
    AppStorage.setOrCreate<string>('rankBoardKind', '');
    AppStorage.setOrCreate<string>('rankBoardGenre', '');
    AppStorage.setOrCreate<string>('rankBoardYear', '');
    AppStorage.setOrCreate<number>('rankSrcX', 0);
    AppStorage.setOrCreate<number>('rankSrcY', 0);
    AppStorage.setOrCreate<number>('rankSrcW', 0);
    AppStorage.setOrCreate<number>('rankSrcH', 0);
    AppStorage.setOrCreate<boolean>('heroHideOrigin', false);
    AppStorage.setOrCreate<number>('heroHideTick', 0);
    AppStorage.setOrCreate<number>('heroHideCX', -1000);
    AppStorage.setOrCreate<number>('heroHideCY', -1000);
    AppStorage.setOrCreate<string>('subPageRoute', '');
    AppStorage.setOrCreate<string>('subPageArg', '');
    AppStorage.setOrCreate<number>('subBackTick', 0);
    // 分类片库页卡片展开转场源矩形
    AppStorage.setOrCreate<number>('catSrcX', 0);
    AppStorage.setOrCreate<number>('catSrcY', 0);
    AppStorage.setOrCreate<number>('catSrcW', 0);
    AppStorage.setOrCreate<number>('catSrcH', 0);
    AppStorage.setOrCreate<number>('catSrcR', 16);
    AppStorage.setOrCreate<string>('catCover', '');
    AppStorage.setOrCreate<boolean>('catFresh', false);
    AppStorage.setOrCreate<number>('catBackTick', 0);
    AppStorage.setOrCreate<number>('sdWatchTick', 0);
    AppStorage.setOrCreate<number>('sdWatchIdx', 0);
    AppStorage.setOrCreate<number>('sdWatchBackTick', 0);
    Router.routeStack = [];
  }

  static toVp(v: Length | undefined): number {
    if (typeof v === 'number') {
      return v;
    }
    if (typeof v === 'string') {
      const n: number = parseFloat(v);
      return isNaN(n) ? 0 : n;
    }
    return 0;
  }

  // 卡片点击瞬间调用：记录这张海报在屏幕上的精确位置、尺寸与封面
  static setHeroSource(cover: string, x: number, y: number, w: number, h: number, r: number = 10, mode: string = 'stretch'): void {
    AppStorage.setOrCreate<string>('heroTransMode', mode);
    AppStorage.setOrCreate<string>('heroCover', cover);
    AppStorage.setOrCreate<number>('heroSrcX', x);
    AppStorage.setOrCreate<number>('heroSrcY', y);
    AppStorage.setOrCreate<number>('heroSrcW', w);
    AppStorage.setOrCreate<number>('heroSrcH', h);
    AppStorage.setOrCreate<number>('heroSrcR', r);
    AppStorage.setOrCreate<boolean>('heroFresh', w > 8 && h > 8);

  }

  private static setRoute(route: string): void {
    // 字符串路由无需外层 animateTo（避免污染外层子页自定义转场的动画上下文）
    AppStorage.setOrCreate<string>(Router.ROUTE, route);
  }

  static current(): string {
    const v: string | undefined = AppStorage.get<string>(Router.ROUTE);
    return v === undefined ? '' : v;
  }

  private static pushStacked(route: string): void {
    const cur: string = Router.current();
    if (cur.length > 0 && cur !== route) {
      Router.routeStack.push(cur);
    }
    Router.setRoute(route);
  }

  private static lastDetailPushMs: number = 0;

  static pushDetail(id: string): void {
    if (id.length === 0) {
      return;
    }
    const nowMs: number = Date.now();
    if (nowMs - Router.lastDetailPushMs < 380) {
      return;
    }
    Router.lastDetailPushMs = nowMs;
    // 消费本次点击的源位置矩形（锁存为退出缩回目标，避免串用上一次位置）
    const fresh: boolean = AppStorage.get<boolean>('heroFresh') === true;
    AppStorage.setOrCreate<boolean>('heroFresh', false);
    if (fresh && Router.current() !== 'detail') {
      AppStorage.setOrCreate<number>('heroExitX', AppStorage.get<number>('heroSrcX') ?? 0);
      AppStorage.setOrCreate<number>('heroExitY', AppStorage.get<number>('heroSrcY') ?? 0);
      AppStorage.setOrCreate<number>('heroExitW', AppStorage.get<number>('heroSrcW') ?? 0);
      AppStorage.setOrCreate<number>('heroExitH', AppStorage.get<number>('heroSrcH') ?? 0);
      AppStorage.setOrCreate<number>('heroExitR', AppStorage.get<number>('heroSrcR') ?? 10);
    } else if (!fresh) {
      // 没有可用的源矩形（非海报卡片入口直接打开详情）：清掉上一次残留的缩回目标，退出走淡出，避免缩到错误位置
      AppStorage.setOrCreate<number>('heroExitW', 0);
      AppStorage.setOrCreate<number>('heroExitH', 0);
    }
    AppStorage.setOrCreate<string>('routeId', id);
    Router.pushStacked('detail');
  }

  // 打开短剧正式观看页（图1式沉浸观看界面，覆盖底部 Tab）
  static pushShortDramaWatch(items: ShortDramaItem[], index: number): void {
    if (items.length === 0 || index < 0 || index >= items.length) {
      return;
    }
    Router.sdWatchItems = items.slice();
    AppStorage.setOrCreate<number>('sdWatchIdx', index);
    const tick: number = AppStorage.get<number>('sdWatchTick') ?? 0;
    AppStorage.setOrCreate<number>('sdWatchTick', tick + 1);
    Router.pushStacked('sdwatch');
  }

  // 打开原生播放器子页；epToken 指定起始剧集 token（为空则默认第 1 集）
  static pushPlayer(id: string, title: string, epToken: string = ''): void {
    if (id.length === 0) {
      return;
    }
    AppStorage.setOrCreate<string>('routeId', id);
    AppStorage.setOrCreate<string>('routeTitle', title);
    AppStorage.setOrCreate<string>('routeEpToken', epToken);
    Router.pushStacked('player');
  }

  // 关闭当前子页；详情页先播放「缩回原海报位置」动画再真正销毁
  static back(): boolean {
    const cur: string = Router.current();
    if (cur.length === 0) {
      return false;
    }
    if (cur === 'detail') {
      const tick: number = AppStorage.get<number>('detailBackTick') ?? 0;
      AppStorage.setOrCreate<number>('detailBackTick', tick + 1);
      return true;
    }
    if (cur === 'profileSub') {
      const stick: number = AppStorage.get<number>('subBackTick') ?? 0;
      AppStorage.setOrCreate<number>('subBackTick', stick + 1);
      return true;
    }
    if (cur === 'rankDetail') {
      const rtick: number = AppStorage.get<number>('rankBackTick') ?? 0;
      AppStorage.setOrCreate<number>('rankBackTick', rtick + 1);
      return true;
    }
    if (cur === 'catalog') {
      const ctick: number = AppStorage.get<number>('catBackTick') ?? 0;
      AppStorage.setOrCreate<number>('catBackTick', ctick + 1);
      return true;
    }
    if (cur === 'sdwatch') {
      const wtick: number = AppStorage.get<number>('sdWatchBackTick') ?? 0;
      AppStorage.setOrCreate<number>('sdWatchBackTick', wtick + 1);
      return true;
    }
    return Router.backImmediate();
  }

  // 打开「我的」页下的功能子页（本地/片单/通知/会话历史/诊断日志）
  static pushSub(route: string, arg: string = ''): void {
    AppStorage.setOrCreate<string>('subPageRoute', route);
    AppStorage.setOrCreate<string>('subPageArg', arg);
    if (route === 'playlist') {
      AppStorage.setOrCreate<string>('subViewState', 'list');
    }
    AppStorage.setOrCreate<number>('subBackTick', 0);
    Router.pushStacked('profileSub');
  }

  // 真正立即关闭叠加子页（供详情缩回动画结束后调用）
  static backImmediate(): boolean {
    const cur: string = Router.current();
    if (cur.length === 0) {
      return false;
    }
    const prev: string | undefined = Router.routeStack.pop();
    AppStorage.setOrCreate<string>(Router.ROUTE, prev !== undefined ? prev : '');
    return true;
  }

  // 打开原生分类片库筛选页（传入类型 kind、题材 genre、标题与排序）
  // 题材/类型卡片点击瞬间调用：记录卡片在屏幕上的矩形与封面，供分类片库页从该卡片展开
  static setCatalogSource(cover: string, x: number, y: number, w: number, h: number, r: number = 16): void {
    AppStorage.setOrCreate<string>('catCover', cover);
    AppStorage.setOrCreate<number>('catSrcX', x);
    AppStorage.setOrCreate<number>('catSrcY', y);
    AppStorage.setOrCreate<number>('catSrcW', w);
    AppStorage.setOrCreate<number>('catSrcH', h);
    AppStorage.setOrCreate<number>('catSrcR', r);
    AppStorage.setOrCreate<boolean>('catFresh', w > 8 && h > 8);
  }

  static pushCatalog(kind: string, genre: string, title: string, sort: string = 'heat_desc', query: string = ''): void {
    // 消费本次点击的卡片矩形；非卡片入口（更多/全片库）清空源矩形，不做卡片展开动画
    const fresh: boolean = AppStorage.get<boolean>('catFresh') === true;
    AppStorage.setOrCreate<boolean>('catFresh', false);
    if (!fresh) {
      AppStorage.setOrCreate<number>('catSrcW', 0);
      AppStorage.setOrCreate<number>('catSrcH', 0);
    }
    AppStorage.setOrCreate<string>('catalogKind', kind);
    AppStorage.setOrCreate<string>('catalogGenre', genre.length > 0 ? genre : '全部');
    AppStorage.setOrCreate<string>('catalogTitle', title.length > 0 ? title : '分类片库');
    AppStorage.setOrCreate<string>('catalogSort', sort);
    AppStorage.setOrCreate<string>('catalogQuery', query);
    const tick: number = AppStorage.get<number>('catalogTick') ?? 0;
    AppStorage.setOrCreate<number>('catalogTick', tick + 1);
    Router.pushStacked('catalog');
  }

  // 打开排行榜详情页（卡片伸缩过渡，参数为榜单标题、类型 kind、题材 genre、年份 year、排序 sort 与来源卡片矩形）
  static pushRankDetail(title: string, over: string, kind: string, genre: string, year: string, _sort: string,
    sx: number, sy: number, sw: number, sh: number): void {
    AppStorage.setOrCreate<string>('rankBoardTitle', title);
    AppStorage.setOrCreate<string>('rankBoardOver', over.length > 0 ? over : '根据实时播放量热度排序');
    AppStorage.setOrCreate<string>('rankBoardKind', kind);
    AppStorage.setOrCreate<string>('rankBoardGenre', genre);
    AppStorage.setOrCreate<string>('rankBoardYear', year);
    AppStorage.setOrCreate<number>('rankSrcX', sx);
    AppStorage.setOrCreate<number>('rankSrcY', sy);
    AppStorage.setOrCreate<number>('rankSrcW', sw);
    AppStorage.setOrCreate<number>('rankSrcH', sh);
    Router.pushStacked('rankDetail');
  }

  // 切换底部 Tab（0 首页 / 1 AI搜剧 / 2 短剧 / 3 我的）
  static openTab(index: number): void {
    AppStorage.setOrCreate<number>(Router.TAB, index);
  }

  // 打开底部「AI搜剧」Tab 并让搜索框聚焦（首页搜索圆钮 / 我的权益卡 进入）
  static focusAi(): void {
    const base: number | undefined = AppStorage.get<number>('aiFocusTick');
    AppStorage.setOrCreate<number>('aiFocusTick', (base === undefined ? 0 : base) + 1);
    AppStorage.setOrCreate<number>(Router.TAB, 1);
    Router.routeStack = [];
    Router.setRoute('');
  }

  // 把详情页 AI 动作（找类似这部 / 演员作品…）转成 AI搜剧 Tab 的搜索词并立即搜索
  static askAi(prompt: string): void {
    AppStorage.setOrCreate<string>('aiQuery', prompt);
    const base: number | undefined = AppStorage.get<number>('aiQueryTick');
    AppStorage.setOrCreate<number>('aiQueryTick', (base === undefined ? 0 : base) + 1);
    AppStorage.setOrCreate<number>(Router.TAB, 1);
    Router.routeStack = [];
    Router.setRoute('');
  }
}