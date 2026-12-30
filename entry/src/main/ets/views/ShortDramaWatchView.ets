// 短剧正式观看界面（参考图1布局 + 官方安卓短剧操作功能）：
// 从短剧预览流点击画面进入，覆盖底部 Tab；支持选集、全屏观看、上下滑切剧、倍速、换源、评论、片单/收藏。
import { common } from '@kit.AbilityKit';
import { display, promptAction } from '@kit.ArkUI';
import { AvPlayerSurface } from '../components/AvPlayerSurface';
import { GlassCircleBtn, GlassMat } from '../common/HdsGlass';
import { Router } from '../common/Router';
import { Theme } from '../common/Theme';
import { PlaybackApi } from '../data/PlaybackApi';
import { SouJuApi } from '../data/SouJuApi';
import { AccountApi, CommentItem, CommentPage, SimpleItem } from '../data/AccountApi';
import { FavoriteStore } from '../data/FavoriteStore';
import { FavoritePickerSheet } from '../components/FavoritePickerSheet';
import { CatalogDetail, Episode, PlayLine, PlaybackSession, ResolvedLine, ShortDramaItem } from '../model/Models';

function fmtMs(ms: number): string {
  const s: number = Math.max(0, Math.floor(ms / 1000));
  const m: number = Math.floor(s / 60);
  const r: number = s % 60;
  return (m < 10 ? '0' + m : String(m)) + ':' + (r < 10 ? '0' + r : String(r));
}

function fmtCount(n: number): string {
  if (n <= 0) {
    return '';
  }
  if (n >= 10000) {
    return (n / 10000).toFixed(1).replace(/\.0$/, '') + '万';
  }
  return String(n);
}

function toast(msg: string): void {
  try {
    promptAction.showToast({ message: msg, duration: 1600 });
  } catch (e) {
    // 忽略
  }
}

@Component
export struct ShortDramaWatchView {
  @StorageLink('sdWatchIdx') @Watch('onIdxChange') watchIdx: number = 0;
  @StorageLink('sdWatchBackTick') @Watch('onBackTick') backTick: number = 0;
  @StorageLink('favTick') favTick: number = 0;
  @StorageProp('topPad') topPad: number = 36;
  @StorageProp('bottomPad') bottomPad: number = 24;

  @State detail: CatalogDetail | null = null;
  @State curEpIdx: number = 0;
  @State playUrl: string = '';
  @State playing: boolean = true;
  @State speedMult: number = 1;
  @State seekCmd: string = '';
  @State curMs: number = 0;
  @State durMs: number = 0;
  @State resolving: boolean = false;
  @State videoStarted: boolean = false;
  @State playerTip: string = '';
  @State fullscreen: boolean = false;
  @State ctrlVisible: boolean = true;
  @State expandedDesc: boolean = false;
  @State showPicker: boolean = false;
  @State showComments: boolean = false;
  @State showEpisodes: boolean = false;
  @State showLines: boolean = false;
  @State showMore: boolean = false;
  @State commentTotal: number = 0;
  @State commentItems: CommentItem[] = [];
  @State commentsLoading: boolean = false;
  @State commentsErr: string = '';
  @State lines: PlayLine[] = [];
  @State curLineLabel: string = '';
  @State epGroupIdx: number = 0;

  @State enterX: number = 0;
  @State enterOp: number = 1;
  @State winW: number = 390;
  @State screenH: number = 840;

  private curSession: PlaybackSession | null = null;
  private manualLineId: string = '';
  private reqSeq: number = 0;
  private seekSeq: number = 0;
  private exiting: boolean = false;
  private detailCache: Map<string, CatalogDetail> = new Map<string, CatalogDetail>();
  private hideCtrlTimer: number = -1;
  private candidateLines: PlayLine[] = [];
  private candidateIdx: number = 0;
  private lineStarted: boolean = false;
  private tryTimer: number = -1;
  @State commentDraft: string = '';
  @State sendingComment: boolean = false;

  aboutToAppear(): void {
    try {
      const disp = display.getDefaultDisplaySync();
      this.winW = disp.width / disp.densityPixels;
      this.screenH = disp.height / disp.densityPixels;
    } catch (e) {
      this.winW = 390;
      this.screenH = 840;
    }
    this.enterX = Math.round(this.winW * 0.32);
    this.enterOp = 0;
    setTimeout((): void => {
      this.getUIContext().animateTo({ duration: 300, curve: Curve.Friction }, (): void => {
        this.enterX = 0;
        this.enterOp = 1;
      });
    }, 20);
    this.loadCurrent(true);
  }

  aboutToDisappear(): void {
    this.reqSeq++;
    if (this.hideCtrlTimer >= 0) {
      clearTimeout(this.hideCtrlTimer);
      this.hideCtrlTimer = -1;
    }
    this.clearTryTimer();
  }

  private items(): ShortDramaItem[] {
    return Router.sdWatchItems;
  }

  private curItem(): ShortDramaItem | null {
    const list: ShortDramaItem[] = this.items();
    if (this.watchIdx >= 0 && this.watchIdx < list.length) {
      return list[this.watchIdx];
    }
    return null;
  }

  private episodes(): Episode[] {
    if (this.detail !== null) {
      const all: Episode[] = this.detail.episodes;
      const main: Episode[] = all.filter((e: Episode): boolean => e.track === 'main');
      return main.length > 0 ? main : all;
    }
    return [];
  }

  private totalEpCount(): number {
    const eps: Episode[] = this.episodes();
    if (eps.length > 0) {
      return eps.length;
    }
    if (this.curSession !== null && this.curSession.totalEpisodes > 0) {
      return this.curSession.totalEpisodes;
    }
    return this.totalFallback();
  }

  private curEpNum(): number {
    const eps: Episode[] = this.episodes();
    if (this.curEpIdx < eps.length) {
      return eps[this.curEpIdx].number > 0 ? eps[this.curEpIdx].number : this.curEpIdx + 1;
    }
    if (this.curItem() !== null && this.curItem()!.epDisplay.length > 0) {
      return this.epNumFallback();
    }
    return this.curEpIdx + 1;
  }

  private curTitle(): string {
    if (this.detail !== null && this.detail.title.length > 0) {
      return this.detail.title;
    }
    const it: ShortDramaItem | null = this.curItem();
    return it !== null ? it.title : '';
  }

  private curKindLabel(): string {
    if (this.detail !== null && this.detail.kindLabel.length > 0) {
      return this.detail.kindLabel;
    }
    const it: ShortDramaItem | null = this.curItem();
    if (it !== null && it.genres.length > 0) {
      return it.genres[0];
    }
    return '短剧';
  }

  private totalFallback(): number {
    if (this.detail !== null && this.detail.episodeCount > 0) {
      return this.detail.episodeCount;
    }
    const it: ShortDramaItem | null = this.curItem();
    return it !== null && it.totalEpisodes > 0 ? it.totalEpisodes : 1;
  }

  private epNumFallback(): number {
    const it: ShortDramaItem | null = this.curItem();
    if (it !== null) {
      const m: number = parseInt(it.epDisplay.replace(/[^0-9]/g, ''), 10);
      if (!isNaN(m) && m > 0) {
        return m;
      }
    }
    return 1;
  }

  private statusPart(): string {
    const txt: string = this.detail !== null ? (this.detail.updateText + ' ' + this.detail.remarks) : '';
    if (txt.indexOf('完结') >= 0 || txt.indexOf('全') >= 0 && txt.indexOf('集') >= 0 && txt.indexOf('更新至') < 0) {
      return '已完结';
    }
    if (this.detail !== null && this.detail.updateText.length > 0) {
      return this.detail.updateText;
    }
    if (this.detail !== null && this.detail.remarks.length > 0) {
      return this.detail.remarks;
    }
    return '连载';
  }

  private selBarText(): string {
    return '选集 · ' + this.statusPart() + ' · 全' + this.totalEpCount() + '集';
  }

  private curEpToken(): string {
    const eps: Episode[] = this.episodes();
    if (this.curEpIdx >= 0 && this.curEpIdx < eps.length && eps[this.curEpIdx].token.length > 0) {
      return eps[this.curEpIdx].token;
    }
    if (this.curSession !== null && this.curSession.epToken.length > 0) {
      return this.curSession.epToken;
    }
    const it: ShortDramaItem | null = this.curItem();
    return it !== null ? it.epToken : '';
  }

  private onIdxChange(): void {
    this.curEpIdx = 0;
    this.epGroupIdx = 0;
    this.loadCurrent(true);
  }

  private onBackTick(): void {
    this.doExit();
  }

  private doExit(): void {
    if (this.exiting) {
      return;
    }
    this.exiting = true;
    this.playing = false;
    this.getUIContext().animateTo({ duration: 260, curve: Curve.Friction }, (): void => {
      this.enterX = Math.round(this.winW * 0.35);
      this.enterOp = 0;
    });
    setTimeout((): void => {
      Router.backImmediate();
    }, 270);
  }

  private switchDrama(delta: number): void {
    const list: ShortDramaItem[] = this.items();
    const next: number = this.watchIdx + delta;
    if (next < 0 || next >= list.length) {
      toast(delta > 0 ? '已经是最后一部短剧' : '已经是第一部短剧');
      return;
    }
    this.watchIdx = next;
    AppStorage.setOrCreate<number>('sdWatchIdx', next);
    this.curEpIdx = 0;
    this.epGroupIdx = 0;
    this.expandedDesc = false;
    this.detail = null;
    this.showLines = false;
    this.showEpisodes = false;
    this.showMore = false;
    this.loadCurrent(true);
  }

  private async loadCurrent(resetEp: boolean): Promise<void> {
    const it: ShortDramaItem | null = this.curItem();
    if (it === null) {
      return;
    }
    if (resetEp) {
      this.curEpIdx = 0;
    }
    const seq: number = ++this.reqSeq;
    this.detail = null;
    this.loadDetail(it.id, seq);
    // 先用 feed 自带第1集 token 快速起播正片
    const targetEpIdx: number = this.curEpIdx;
    const epTokenHint: string = targetEpIdx === 0 && it.epToken.length > 0 ? it.epToken : '';
    await this.resolveAndPlay(epTokenHint, seq);
  }

  private async loadDetail(id: string, seq: number): Promise<void> {
    const cached: CatalogDetail | undefined = this.detailCache.get(id);
    if (cached !== undefined) {
      if (seq === this.reqSeq) {
        this.detail = cached;
      }
      return;
    }
    try {
      const d: CatalogDetail = await SouJuApi.detail(id);
      this.detailCache.set(id, d);
      if (seq === this.reqSeq) {
        this.detail = d;
      }
    } catch (e) {
      // 详情拉取失败不阻断播放（仍可基于 feed 的 epToken 播放第1集）
    }
  }

  private async selectEpisode(idx: number): Promise<void> {
    const eps: Episode[] = this.episodes();
    if (idx < 0 || (eps.length > 0 && idx >= eps.length)) {
      toast('已是最后一集');
      return;
    }
    if (eps.length === 0 && idx !== 0) {
      toast('该剧集列表暂未加载完成');
      return;
    }
    this.curEpIdx = idx;
    this.showEpisodes = false;
    this.expandedDesc = false;
    const seq: number = ++this.reqSeq;
    const it: ShortDramaItem | null = this.curItem();
    const epTokenHint: string = this.episodes().length > idx ? this.episodes()[idx].token : (it !== null && idx === 0 ? it.epToken : '');
    await this.resolveAndPlay(epTokenHint, seq);
  }

  private buildCandidates(s: PlaybackSession): PlayLine[] {
    const list: PlayLine[] = [];
    const used: string[] = [];
    const pushIfNew = (l: PlayLine): void => {
      if (used.indexOf(l.id) < 0) {
        used.push(l.id);
        list.push(l);
      }
    };
    if (this.manualLineId.length > 0) {
      for (let i = 0; i < s.lines.length; i++) {
        if (s.lines[i].id === this.manualLineId) {
          pushIfNew(s.lines[i]);
        }
      }
    }
    for (let i = 0; i < s.lines.length; i++) {
      const l: PlayLine = s.lines[i];
      if (l.direct && l.kind === 'm3u8') {
        pushIfNew(l);
      }
    }
    for (let i = 0; i < s.lines.length; i++) {
      const l: PlayLine = s.lines[i];
      if (!l.direct && l.priority) {
        pushIfNew(l);
      }
    }
    for (let i = 0; i < s.lines.length; i++) {
      const l: PlayLine = s.lines[i];
      if (l.direct && l.kind === 'mp4') {
        pushIfNew(l);
      }
    }
    for (let i = 0; i < s.lines.length; i++) {
      pushIfNew(s.lines[i]);
    }
    return list;
  }

  private clearTryTimer(): void {
    if (this.tryTimer >= 0) {
      clearTimeout(this.tryTimer);
      this.tryTimer = -1;
    }
  }

  private async playCandidate(seq: number): Promise<void> {
    if (seq !== this.reqSeq || this.candidateIdx >= this.candidateLines.length) {
      return;
    }
    const line: PlayLine = this.candidateLines[this.candidateIdx];
    this.resolving = true;
    this.playerTip = '正在加载线路 ' + line.label + '…';
    this.lineStarted = false;
    this.playing = false;
    try {
      const r: ResolvedLine = await PlaybackApi.resolveLine(line);
      if (seq !== this.reqSeq) {
        return;
      }
      this.playUrl = r.url;
      this.curLineLabel = r.label;
      this.curMs = 0;
      this.durMs = 0;
      this.playing = true;
      this.clearTryTimer();
      const curIdx: number = this.candidateIdx;
      this.tryTimer = setTimeout((): void => {
        if (!this.lineStarted && seq === this.reqSeq && curIdx === this.candidateIdx) {
          this.tryNextCandidate();
        }
      }, 12000);
    } catch (e) {
      if (seq !== this.reqSeq) {
        return;
      }
      this.tryNextCandidate();
    }
  }

  private tryNextCandidate(): void {
    this.clearTryTimer();
    if (this.lineStarted) {
      return;
    }
    if (this.candidateIdx + 1 < this.candidateLines.length) {
      this.candidateIdx++;
      const seq: number = this.reqSeq;
      this.resolving = true;
      this.playUrl = '';
      this.videoStarted = false;
      setTimeout((): void => {
        this.playCandidate(seq);
      }, 40);
    } else {
      this.resolving = false;
      this.playing = false;
      this.playerTip = '当前线路暂未起播，可点击「换源」或稍后重试';
    }
  }

  private async resolveAndPlay(epTokenHint: string, seq: number): Promise<void> {
    this.resolving = true;
    this.videoStarted = false;
    this.playerTip = '正在加载第 ' + (this.curEpIdx + 1) + ' 集…';
    this.curMs = 0;
    this.durMs = 0;
    this.playUrl = '';
    this.lineStarted = false;
    this.clearTryTimer();
    try {
      let token: string = epTokenHint;
      if (token.length === 0) {
        const eps: Episode[] = this.episodes();
        if (this.curEpIdx < eps.length) {
          token = eps[this.curEpIdx].token;
        }
      }
      if (token.length === 0 && this.detail === null) {
        const it: ShortDramaItem | null = this.curItem();
        if (it !== null) {
          const d: CatalogDetail = await SouJuApi.detail(it.id);
          this.detailCache.set(it.id, d);
          if (seq !== this.reqSeq) {
            return;
          }
          this.detail = d;
          const eps: Episode[] = this.episodes();
          if (this.curEpIdx < eps.length) {
            token = eps[this.curEpIdx].token;
          }
        }
      }
      if (token.length === 0) {
        throw new Error('缺少剧集 token');
      }
      const s: PlaybackSession = await PlaybackApi.resolveSession(token);
      if (seq !== this.reqSeq) {
        return;
      }
      this.curSession = s;
      this.lines = s.lines;
      this.candidateLines = this.buildCandidates(s);
      this.candidateIdx = 0;
      this.playing = true;
      if (this.candidateLines.length > 0) {
        this.playCandidate(seq);
      } else {
        this.resolving = false;
        this.playerTip = '暂无可用播放线路，请稍后重试';
      }
      this.loadCommentsSilent();
    } catch (e) {
      if (seq !== this.reqSeq) {
        return;
      }
      this.resolving = false;
      this.playerTip = '播放源解析失败，可点击右侧「换源」重试';
    }
  }

  private async switchLine(l: PlayLine): Promise<void> {
    if (this.curSession === null) {
      this.showLines = false;
      return;
    }
    const seq: number = ++this.reqSeq;
    this.showLines = false;
    this.resolving = true;
    this.videoStarted = false;
    this.lineStarted = false;
    this.clearTryTimer();
    this.playerTip = '正在切换线路：' + l.label + '…';
    this.manualLineId = l.id;
    this.candidateLines = this.buildCandidates(this.curSession);
    this.candidateIdx = 0;
    this.playUrl = '';
    this.playing = true;
    setTimeout((): void => {
      this.playCandidate(seq);
    }, 40);
  }

  private onVideoStateText(st: string): void {
    if (st === 'playing') {
      this.lineStarted = true;
      this.videoStarted = true;
      this.resolving = false;
      this.playerTip = '';
      this.playing = true;
      this.clearTryTimer();
    } else if (st === 'paused') {
      this.playing = false;
    } else if (st === 'completed') {
      this.playing = false;
    }
  }

  private onVideoError(code: number, msg: string): void {
    if (this.playUrl.length === 0) {
      return;
    }
    if (!this.lineStarted) {
      this.tryNextCandidate();
    } else {
      this.playerTip = '播放异常 (' + String(code) + ')，可点击换源';
    }
  }

  private toggleCommentLike(c: CommentItem): void {
    const nextLiked: boolean = !(c.liked === true);
    const nextList: CommentItem[] = [];
    for (let i = 0; i < this.commentItems.length; i++) {
      const it: CommentItem = this.commentItems[i];
      if (it.id === c.id) {
        it.liked = nextLiked;
        it.likeCount = Math.max(0, it.likeCount + (nextLiked ? 1 : -1));
      }
      nextList.push(it);
    }
    this.commentItems = nextList;
    AccountApi.reactComment(c.id, nextLiked).catch((): void => {
      const revert: CommentItem[] = [];
      for (let i = 0; i < this.commentItems.length; i++) {
        const it: CommentItem = this.commentItems[i];
        if (it.id === c.id) {
          it.liked = !nextLiked;
          it.likeCount = Math.max(0, it.likeCount + (nextLiked ? -1 : 1));
        }
        revert.push(it);
      }
      this.commentItems = revert;
      toast('点赞失败，请登录后重试');
    });
  }

  private sendShortComment(): void {
    const txt: string = this.commentDraft.trim();
    if (txt.length === 0 || this.sendingComment) {
      return;
    }
    if (txt.length > 120) {
      toast('评论最多 120 字（单个 emoji 表情占 2 个字符）');
      return;
    }
    this.sendingComment = true;
    AccountApi.postComment((this.curItem() !== null && this.curItem()!.id.indexOf('av_') === 0) ? this.curItem()!.id : this.curEpToken(), txt)
      .then((): void => {
        this.sendingComment = false;
        this.commentDraft = '';
        toast('评论发布成功');
        this.loadCommentsSilent();
      })
      .catch(() => {
        this.sendingComment = false;
        toast('发布失败：请先登录官方账号后评论');
      });
  }

  private sendSeek(ms: number): void {
    this.seekSeq++;
    this.seekCmd = String(this.seekSeq) + ':' + Math.max(0, Math.floor(ms));
  }

  private onProgressUpdate(cur: number, dur: number): void {
    if (!this.resolving) {
      this.curMs = cur;
      this.durMs = dur;
    }
  }

  private onVideoCompleted(): void {
    const eps: Episode[] = this.episodes();
    if (this.curEpIdx + 1 < eps.length) {
      this.selectEpisode(this.curEpIdx + 1);
    } else if (this.watchIdx + 1 < this.items().length) {
      this.switchDrama(1);
    } else {
      this.playing = false;
      toast('已播完全部剧集');
    }
  }

  private toggleFullscreen(): void {
    this.fullscreen = !this.fullscreen;
    this.ctrlVisible = true;
  }

  private speedLabel(): string {
    return this.speedMult.toFixed(2).replace(/0$/, '') + 'X';
  }

  private cycleSpeed(): void {
    const order: number[] = [1, 1.25, 1.5, 2];
    const idx: number = order.findIndex((v: number): boolean => Math.abs(v - this.speedMult) < 0.02);
    this.speedMult = order[(idx + 1) % order.length];
    toast('倍速 ' + this.speedMult + 'x');
  }

  private togglePlay(): void {
    if (this.playUrl.length === 0) {
      return;
    }
    this.playing = !this.playing;
  }

  private loadCommentsSilent(): void {
    const tok: string = (this.curItem() !== null && this.curItem()!.id.indexOf('av_') === 0) ? this.curItem()!.id : this.curEpToken();
    if (tok.length === 0) {
      return;
    }
    AccountApi.getVariantComments(tok, 30).then((p: CommentPage): void => {
      this.commentTotal = p.total;
    }).catch((): void => {});
  }

  private openComments(): void {
    this.showComments = true;
    this.commentsLoading = true;
    this.commentsErr = '';
    const tok: string = (this.curItem() !== null && this.curItem()!.id.indexOf('av_') === 0) ? this.curItem()!.id : this.curEpToken();
    AccountApi.getVariantComments(tok, 40).then((p: CommentPage): void => {
      this.commentTotal = p.total;
      this.commentItems = p.items;
      this.commentsLoading = false;
    }).catch((e: Error): void => {
      this.commentsLoading = false;
      this.commentsErr = e.message ?? '评论加载失败';
    });
  }

  private goDetail(): void {
    const it: ShortDramaItem | null = this.curItem();
    if (it !== null) {
      this.showMore = false;
      Router.pushDetail(it.id);
    }
  }

  private goLoginFromWatch(): void {
    AppStorage.setOrCreate<number>('tabIndex', 3);
    Router.backImmediate();
    setTimeout((): void => {
      const cur: number = AppStorage.get<number>('profileLoginTick') ?? 0;
      AppStorage.setOrCreate<number>('profileLoginTick', cur + 1);
    }, 350);
  }

  private videoTopY(): number {
    if (this.fullscreen) {
      return 0;
    }
    // 图1：视频带居中偏上（约屏高 22% 处，下方便是「全屏观看」胶囊与信息区）
    return Math.round(this.screenH * 0.21);
  }

  private videoH(): number {
    if (this.fullscreen) {
      return this.screenH;
    }
    return Math.round(this.winW * 9 / 16);
  }

  @Builder
  private dockBtn(icon: Resource, label: string, active: boolean, onTap: () => void) {
    Column({ space: 6 }) {
      Image(icon)
        .width(22)
        .height(22)
        .objectFit(ImageFit.Contain)
        .fillColor(active ? '#67E8F9' : '#F4FBFF')
      Text(label)
        .fontSize(11)
        .fontColor(active ? '#67E8F9' : '#F4FBFF')
        .maxLines(1)
    }
    .width(52)
    .height(54)
    .justifyContent(FlexAlign.Center)
    .borderRadius(13)
    .backgroundColor(active ? '#CC1E343B' : '#B8192127')
    .border({ width: 1, color: active ? '#8067E8F9' : '#33FFFFFF' })
    .onClick(onTap)
  }

  @Builder
  private compactDockBtn(icon: Resource, label: string, active: boolean, onTap: () => void) {
    Column({ space: 2 }) {
      Image(icon)
        .width(15)
        .height(15)
        .objectFit(ImageFit.Contain)
        .fillColor(active ? '#67E8F9' : '#F4FBFF')
      Text(label)
        .fontSize(9)
        .fontColor(active ? '#67E8F9' : '#F4FBFF')
        .maxLines(1)
    }
    .width(48)
    .height(35)
    .justifyContent(FlexAlign.Center)
    .borderRadius(10)
    .backgroundColor(active ? '#CC1E343B' : '#B8192127')
    .border({ width: 1, color: active ? '#8067E8F9' : '#33FFFFFF' })
    .onClick(onTap)
  }

  @Builder
  private sheetHeader(title: string, sub: string) {
    Row() {
      Column({ space: 3 }) {
        Text(title).fontSize(17).fontWeight(FontWeight.Bold).fontColor('#F4FBFF')
        if (sub.length > 0) {
          Text(sub).fontSize(12).fontColor('#8FB4BB').maxLines(1)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      GlassCircleBtn({
        iconRes: $r('app.media.ic_close'),
        btnSize: 34,
        glyphSize: 17,
        onTap: (): void => {
          this.showComments = false;
          this.showEpisodes = false;
          this.showLines = false;
          this.showMore = false;
        }
      })
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 16, bottom: 12 })
    .alignItems(VerticalAlign.Center)
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000')

      // 纵向流式布局：顶栏占位（Blank）→ 16:9 视频带（不使用 position 偏移，保证 XComponent 画面位置准确）
      Column() {
        if (!this.fullscreen) {
          Row() {
            GlassCircleBtn({
              iconRes: $r('app.media.ic_back'),
              btnSize: 40,
              glyphSize: 20,
              onTap: (): void => {
                this.doExit();
              }
            })
            Text('第' + this.curEpNum() + '集')
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .margin({ left: 14 })
              .layoutWeight(1)
            Stack() {
              Text('⋮')
                .fontSize(22)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
                .textAlign(TextAlign.Center)
            }
            .width(40)
            .height(40)
            .borderRadius(20)
            .backgroundColor(Color.Transparent)
            .systemMaterial(GlassMat.circleButton())
            .onClick((): void => {
              this.showMore = !this.showMore;
            })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: this.topPad + 6 })
          .alignItems(VerticalAlign.Center)

          Blank().height(42)
        }

        // ===== 视频画面 Stack（正常文档流，全屏与切集均不重建 AvPlayerSurface 组件实例） =====
        Stack() {
          if (this.playUrl.length > 0) {
            AvPlayerSurface({
              srcUrl: this.playUrl,
              playing: this.playing,
              muted: false,
              loop: false,
              fillCrop: this.fullscreen,
              speedMult: this.speedMult,
              seekCmd: this.seekCmd,
              onProgress: (cur: number, dur: number): void => {
                this.onProgressUpdate(cur, dur);
              },
              onCompleted: (): void => {
                this.onVideoCompleted();
              },
              onStateText: (st: string): void => {
                this.onVideoStateText(st);
              },
              onError: (code: number, msg: string): void => {
                this.onVideoError(code, msg);
              }
            })
              .width('100%')
              .height('100%')
          }

          // 起播前海报封面遮罩（仅在真正 playing 后移除，杜绝黑屏只有顶条画面）
          if (!this.videoStarted && this.curItem() !== null) {
            Image((this.curItem() as ShortDramaItem).posterUrl)
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Cover)
          }

          if (this.resolving || (!this.videoStarted && this.playUrl.length > 0)) {
            Column({ space: 10 }) {
              LoadingProgress().width(34).height(34).color('#67E8F9')
              Text(this.playerTip.length > 0 ? this.playerTip : '正在准备播放…').fontSize(12).fontColor('#E6F4FBFF')
            }
            .padding(14)
            .backgroundColor('#80000000')
            .borderRadius(14)
          } else if (!this.playing) {
            Stack() {
              Image($r('app.media.ic_play'))
                .width(30)
                .height(30)
                .fillColor('#E6FFFFFF')
                .margin({ left: 4 })
            }
            .width(62)
            .height(62)
            .borderRadius(31)
            .backgroundColor(Color.Transparent)
            .systemMaterial(GlassMat.circleButton())
            .onClick((): void => {
              this.togglePlay();
            })
          }

          if (this.playerTip.length > 0 && !this.resolving && this.videoStarted) {
            Text(this.playerTip)
              .fontSize(11)
              .fontColor('#E6F4FBFF')
              .backgroundColor('#990D1519')
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .borderRadius(12)
              .margin({ top: 8 })
          }

          // 全屏模式控制层（叠在视频 Stack 内，不改变视频组件位置）
          if (this.fullscreen && this.ctrlVisible) {
            Column() {
              Row() {
                GlassCircleBtn({
                  iconRes: $r('app.media.ic_back'),
                  btnSize: 40,
                  glyphSize: 20,
                  onTap: (): void => {
                    this.toggleFullscreen();
                  }
                })
                Text('第' + this.curEpNum() + '集 · ' + this.curTitle())
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#FFFFFF')
                  .margin({ left: 12 })
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text('退出全屏')
                  .fontSize(12)
                  .fontColor('#67E8F9')
                  .backgroundColor('#8C1A262C')
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .borderRadius(14)
                  .onClick((): void => {
                    this.toggleFullscreen();
                  })
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: this.topPad + 6 })
              .alignItems(VerticalAlign.Center)

              Blank().layoutWeight(1)

              Row({ space: 10 }) {
                Text(fmtMs(this.curMs)).fontSize(11).fontColor('#CFECEF')
                Slider({ value: this.curMs, min: 0, max: Math.max(1, this.durMs), style: SliderStyle.OutSet })
                  .layoutWeight(1)
                  .trackColor('#33FFFFFF')
                  .selectedColor('#67E8F9')
                  .trackThickness(2)
                  .onChange((val: number, mode: SliderChangeMode): void => {
                    if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                      this.sendSeek(val);
                    }
                  })
                Text(fmtMs(this.durMs)).fontSize(11).fontColor('#CFECEF')
              }
              .width('100%')
              .padding({ left: 18, right: 18, bottom: this.bottomPad + 22 })
              .alignItems(VerticalAlign.Center)
            }
            .width('100%')
            .height('100%')
          }
        }
        .width('100%')
        .height(this.fullscreen ? this.screenH : this.videoH())
        .backgroundColor('#000000')
        .clip(true)
        .onClick((): void => {
          if (this.fullscreen) {
            this.ctrlVisible = !this.ctrlVisible;
          } else {
            this.togglePlay();
          }
        })

        // 非全屏下半部：全屏胶囊 + 信息/右侧按钮列 + 底部进度与选集横条
        if (!this.fullscreen) {
          Column({ space: 0 }) {
            // 「全屏观看」居中胶囊
            Row({ space: 6 }) {
              Text('⛶').fontSize(13).fontColor('#FFFFFF')
              Text('全屏观看').fontSize(12).fontColor('#FFFFFF')
            }
            .height(28)
            .padding({ left: 14, right: 14 })
            .borderRadius(14)
            .backgroundColor('#B3262B31')
            .border({ width: 1, color: '#40485055' })
            .margin({ top: 8 })
            .onClick((): void => {
              this.toggleFullscreen();
            })

            // 中部弹性 Row：左下剧名简介 + 右侧紧凑 5 按钮列（不重叠不溢出）
            Row() {
              Column({ space: 7 }) {
                Row({ space: 4 }) {
                  Text(this.curTitle())
                    .fontSize(18)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#FFFFFF')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                  Text('›')
                    .fontSize(18)
                    .fontWeight(FontWeight.Medium)
                    .fontColor('#B8CFD5')
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                .onClick((): void => {
                  this.goDetail();
                })

                Text('第' + this.curEpNum() + '集 | ' + (this.detail !== null && this.detail.description.length > 0 ? this.detail.description : (this.curItem() !== null ? (this.curItem()!.description.length > 0 ? this.curItem()!.description : this.curItem()!.genres.join(' · ')) : '精彩短剧持续更新中')))
                  .fontSize(12)
                  .fontColor('#CFECEF')
                  .lineHeight(18)
                  .maxLines(this.expandedDesc ? 5 : 2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                  .onClick((): void => {
                    this.expandedDesc = !this.expandedDesc;
                  })

                Row({ space: 10 }) {
                  Text(this.expandedDesc ? '收起简介' : '展开简介')
                    .fontSize(11)
                    .fontColor('#67E8F9')
                    .onClick((): void => {
                      this.expandedDesc = !this.expandedDesc;
                    })
                  Text('ⓘ ' + this.curKindLabel() + (this.detail !== null && this.detail.heatValue > 0 ? ' · 热度 ' + fmtCount(Math.round(this.detail.heatValue)) : ''))
                    .fontSize(11)
                    .fontColor('#8FA3A8')
                }

                Text('上下滑切剧 · 点「片单」加入我的收藏')
                  .fontSize(10)
                  .fontColor('#6F858B')
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .padding({ right: 12 })
              .gesture(
                PanGesture({ direction: PanDirection.Vertical, distance: 64 })
                  .onActionEnd((event: GestureEvent): void => {
                    const dy: number = event.offsetY;
                    if (!this.showPicker && !this.showComments && !this.showEpisodes && !this.showLines) {
                      if (dy < -40) {
                        this.switchDrama(1);
                      } else if (dy > 40) {
                        this.switchDrama(-1);
                      }
                    }
                  })
              )

              // 右侧 5 功能按钮列：片单/评论/选集/换源/倍速（紧凑 5×44+4×9 = 256vp 高度内完整展示）
              Column({ space: 6 }) {
                this.compactDockBtn($r('app.media.ic_chip_star'), '片单', FavoriteStore.isFav(this.curItem()?.id ?? ''), (): void => {
                  this.showPicker = true;
                })
                this.compactDockBtn($r('app.media.ic_chat'), this.commentTotal > 0 ? fmtCount(this.commentTotal) : '评论', false, (): void => {
                  this.openComments();
                })
                this.compactDockBtn($r('app.media.ic_list'), '选集', false, (): void => {
                  this.showEpisodes = true;
                })
                this.compactDockBtn($r('app.media.ic_swap'), '换源', this.manualLineId.length > 0, (): void => {
                  this.showLines = true;
                })
                this.compactDockBtn($r('app.media.ic_bolt'), this.speedLabel(), this.speedMult !== 1, (): void => {
                  this.cycleSpeed();
                })
              }
              .justifyContent(FlexAlign.End)
            }
            .width('100%')
            .layoutWeight(1)
            .alignItems(VerticalAlign.Bottom)
            .padding({ left: 16, right: 16, bottom: 6 })

            // 底部进度条 + 选集横条（图1底栏）
            Column({ space: 6 }) {
              Row({ space: 10 }) {
                Text(fmtMs(this.curMs)).fontSize(11).fontColor('#9FB8BD')
                Slider({ value: this.curMs, min: 0, max: Math.max(1, this.durMs), style: SliderStyle.OutSet })
                  .layoutWeight(1)
                  .trackColor('#3D434A52')
                  .selectedColor('#67E8F9')
                  .trackThickness(2)
                  .blockSize({ width: 10, height: 10 })
                  .onChange((val: number, mode: SliderChangeMode): void => {
                    if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                      this.sendSeek(val);
                    }
                  })
                Text(fmtMs(this.durMs)).fontSize(11).fontColor('#9FB8BD')
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Row({ space: 12 }) {
                Row() {
                  Text('选集').fontSize(14).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
                  Text(' · ' + this.statusPart() + ' · 全' + this.totalEpCount() + '集')
                    .fontSize(12)
                    .fontColor('#B8CFD5')
                    .layoutWeight(1)
                  Text('⌃')
                    .fontSize(16)
                    .fontColor('#CFECEF')
                    .fontWeight(FontWeight.Bold)
                }
                .height(44)
                .layoutWeight(1)
                .padding({ left: 16, right: 14 })
                .backgroundColor('#CC1D2329')
                .borderRadius(15)
                .border({ width: 1, color: '#262C353C' })
                .alignItems(VerticalAlign.Center)
                .onClick((): void => {
                  this.showEpisodes = true;
                })

                Text('⛶')
                  .fontSize(18)
                  .fontColor('#CFECEF')
                  .width(34)
                  .height(44)
                  .textAlign(TextAlign.Center)
                  .onClick((): void => {
                    this.toggleFullscreen();
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }
            .width('100%')
            .padding({ left: 16, right: 16, bottom: this.bottomPad + 12 })
          }
          .width('100%')
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Center)
        }
      }
      .width('100%')
      .height('100%')
      // 手势层：非全屏时屏幕空白区上下滑切剧（避开按钮/弹层）
      if (!this.showPicker && !this.showComments && !this.showEpisodes && !this.showLines) {
        Blank()
          .width(this.winW - 96)
          .height(Math.max(60, this.videoTopY() - (this.topPad + 64)))
          .position({ x: 0, y: this.topPad + 60 })
          .onTouch((): void => {})
          .gesture(
            PanGesture({ direction: PanDirection.Vertical, distance: 60 })
              .onActionEnd((event: GestureEvent): void => {
                const dy: number = event.offsetY;
                if (dy < -40) {
                  this.switchDrama(1);
                } else if (dy > 40) {
                  this.switchDrama(-1);
                }
              })
          )
      }

      // 右上 ⋮ 小菜单
      if (!this.fullscreen && this.showMore) {
        Column() {
          Column({ space: 2 }) {
            Text('查看详情')
              .width('100%').fontSize(13).fontColor('#F4FBFF').padding(11)
              .onClick((): void => { this.showMore = false; this.goDetail(); })
            Divider().color('#22343B').margin({ left: 8, right: 8 })
            Text('下一部短剧')
              .width('100%').fontSize(13).fontColor('#F4FBFF').padding(11)
              .onClick((): void => { this.showMore = false; this.switchDrama(1); })
            Divider().color('#22343B').margin({ left: 8, right: 8 })
            Text('上一部短剧')
              .width('100%').fontSize(13).fontColor('#F4FBFF').padding(11)
              .onClick((): void => { this.showMore = false; this.switchDrama(-1); })
          }
          .width(136)
          .backgroundColor('#F21A262C')
          .borderRadius(14)
          .border({ width: 1, color: '#2EFFFFFF' })
          .shadow({ radius: 18, color: '#66000000' })
        }
        .width('100%')
        .alignItems(HorizontalAlign.End)
        .padding({ right: 16, top: this.topPad + 52 })
        .zIndex(35)
      }

      // 弹层：加入片单（对应收藏）
      if (this.showPicker) {
        FavoritePickerSheet({
          itemId: this.curItem()?.id ?? '',
          itemTitle: this.curTitle(),
          itemPoster: this.detail !== null ? this.detail.posterUrl : (this.curItem()?.posterUrl ?? ''),
          itemSub: this.curKindLabel(),
          itemBadge: this.statusPart(),
          itemKindLabel: this.curKindLabel(),
          onClose: (): void => {
            this.showPicker = false;
          },
          onGoLogin: (): void => {
            this.goLoginFromWatch();
          }
        })
          .zIndex(60)
      }

      // 弹层：评论
      if (this.showComments) {
        Stack({ alignContent: Alignment.Bottom }) {
          Column()
            .width('100%').height('100%').backgroundColor('#99000000')
            .onClick((): void => { this.showComments = false; })
          Column() {
            this.sheetHeader('评论' + (this.commentTotal > 0 ? ' · ' + this.commentTotal + ' 条' : ''), this.curTitle())
            if (this.commentsLoading) {
              Row() {
                LoadingProgress().width(30).height(30).color('#67E8F9')
              }
              .width('100%').justifyContent(FlexAlign.Center).padding(40)
            } else if (this.commentsErr.length > 0) {
              Column({ space: 10 }) {
                Text(this.commentsErr).fontSize(13).fontColor('#FF9B9B')
                Text('重新加载').fontSize(12).fontColor('#67E8F9').padding(8)
                  .onClick((): void => { this.openComments(); })
              }
              .width('100%').padding(24)
            } else if (this.commentItems.length === 0) {
              Text('还没有剧友发表评论，快来抢沙发吧')
                .fontSize(13).fontColor('#8FB4BB').width('100%').padding(40).textAlign(TextAlign.Center)
            } else {
              List({ space: 12 }) {
                ForEach(this.commentItems, (c: CommentItem) => {
                  ListItem() {
                    Row({ space: 10 }) {
                      Text(c.author.length > 0 ? c.author.substring(0, 1) : '剧')
                        .width(34).height(34).borderRadius(17)
                        .backgroundColor('#1D363E').fontColor('#67E8F9').fontSize(14).textAlign(TextAlign.Center)
                      Column({ space: 5 }) {
                        Row() {
                          Text(c.author).fontSize(12).fontColor('#9CC4CC').layoutWeight(1)
                          Text((c.liked === true ? '♥ ' : '♡ ') + c.likeCount)
                            .fontSize(11).fontColor(c.liked === true ? '#67E8F9' : '#8FB4BB')
                            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                            .onClick((): void => { this.toggleCommentLike(c); })
                        }
                        .width('100%')
                        Text(c.body).fontSize(14).fontColor('#F4FBFF').lineHeight(20).width('100%')
                        Text(c.timeText).fontSize(10).fontColor('#6E8B93')
                      }
                      .alignItems(HorizontalAlign.Start).layoutWeight(1)
                    }
                    .width('100%').padding({ left: 18, right: 18, top: 4, bottom: 4 }).alignItems(VerticalAlign.Top)
                  }
                }, (c: CommentItem): string => c.id)
              }
              .layoutWeight(1).width('100%').scrollBar(BarState.Off)
            }
            Row({ space: 10 }) {
              TextInput({ text: this.commentDraft, placeholder: '写一句刚看完的感受' })
                .layoutWeight(1).height(40).fontSize(13).fontColor('#F4FBFF')
                .placeholderColor('#6E8B93').backgroundColor('#152228').borderRadius(20)
                .padding({ left: 14, right: 14 }).maxLength(120)
                .onChange((v: string): void => { this.commentDraft = v; })
              Button('发送')
                .height(38).fontSize(13).fontColor('#031114')
                .backgroundColor(this.commentDraft.trim().length > 0 ? '#67E8F9' : '#264048')
                .borderRadius(19)
                .onClick((): void => { this.sendShortComment(); })
            }
            .width('100%').padding({ left: 16, right: 16, top: 8 })
            Text('官方限制：评论最多 120 字（1 个 emoji 约占 2 字符） · 同步搜剧AI')
              .fontSize(10).fontColor('#6E8B93').width('100%').textAlign(TextAlign.Center)
              .padding({ top: 6, bottom: this.bottomPad + 12 })
          }
          .width('100%').height('62%').backgroundColor('#0F171B')
          .borderRadius({ topLeft: 24, topRight: 24 })
          .onClick((): void => {})
        }
        .width('100%').height('100%').zIndex(55)
      }

      // 弹层：选集
      if (this.showEpisodes) {
        Stack({ alignContent: Alignment.Bottom }) {
          Column()
            .width('100%').height('100%').backgroundColor('#99000000')
            .onClick((): void => { this.showEpisodes = false; })
          Column() {
            this.sheetHeader('选集 · ' + this.curTitle(), '共 ' + this.totalEpCount() + ' 集 · ' + this.statusPart())
            if (this.episodes().length > 60) {
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.epGroups(), (g: string, gi: number) => {
                    Text(g)
                      .fontSize(12)
                      .fontColor(this.epGroupIdx === gi ? '#031114' : '#CFECEF')
                      .backgroundColor(this.epGroupIdx === gi ? '#67E8F9' : '#18262C')
                      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                      .borderRadius(15)
                      .onClick((): void => { this.epGroupIdx = gi; })
                  }, (g: string, gi: number): string => g + '_' + gi)
                }
                .padding({ left: 18, right: 18, bottom: 12 })
              }
              .width('100%').height(40).scrollable(ScrollDirection.Horizontal).align(Alignment.TopStart).scrollBar(BarState.Off)
            }
            Grid() {
              ForEach(this.visibleEpIndices(), (idx: number) => {
                GridItem() {
                  Text(String(this.episodes().length > idx ? this.episodes()[idx].number : idx + 1))
                    .fontSize(14)
                    .fontColor(this.curEpIdx === idx ? '#031114' : '#F4FBFF')
                    .fontWeight(this.curEpIdx === idx ? FontWeight.Bold : FontWeight.Regular)
                    .width('100%').height(42).textAlign(TextAlign.Center).borderRadius(10)
                    .backgroundColor(this.curEpIdx === idx ? '#67E8F9' : '#1A282E')
                }
                .onClick((): void => { this.selectEpisode(idx); })
              }, (idx: number): string => String(idx))
            }
            .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr')
            .columnsGap(8).rowsGap(10).layoutWeight(1).width('100%')
            .padding({ left: 18, right: 18, bottom: this.bottomPad + 16 })
            if (this.episodes().length === 0) {
              Text('正在加载完整剧集列表，当前播放第 ' + (this.curEpIdx + 1) + ' 集')
                .fontSize(12).fontColor('#8FB4BB').padding(16)
            }
          }
          .width('100%').height('56%').backgroundColor('#0F171B')
          .borderRadius({ topLeft: 24, topRight: 24 })
          .onClick((): void => {})
        }
        .width('100%').height('100%').zIndex(56)
      }

      // 弹层：换源
      if (this.showLines) {
        Stack({ alignContent: Alignment.Bottom }) {
          Column()
            .width('100%').height('100%').backgroundColor('#99000000')
            .onClick((): void => { this.showLines = false; })
          Column() {
            this.sheetHeader('播放线路', '当前：' + (this.curLineLabel.length > 0 ? this.curLineLabel : '自动选择'))
            if (this.lines.length === 0) {
              Text('当前集暂无其它可选线路，可稍后重试或换集')
                .fontSize(13).fontColor('#8FB4BB').width('100%').padding(28).textAlign(TextAlign.Center)
            } else {
              Scroll() {
                Column({ space: 8 }) {
                  ForEach(this.lines, (l: PlayLine) => {
                    Row() {
                      Column({ space: 4 }) {
                        Text(l.label).fontSize(14).fontColor(this.curLineLabel === l.label ? '#67E8F9' : '#F4FBFF')
                        Text((l.direct ? '直链秒播' : '智能解析') + ' · ' + l.kind).fontSize(11).fontColor('#8FB4BB')
                      }
                      .alignItems(HorizontalAlign.Start).layoutWeight(1)
                      if (this.curLineLabel === l.label) {
                        Text('当前').fontSize(11).fontColor('#67E8F9')
                      }
                    }
                    .width('100%').padding({ left: 14, right: 14, top: 11, bottom: 11 })
                    .backgroundColor('#17252B').borderRadius(12)
                    .onClick((): void => { this.switchLine(l); })
                  }, (l: PlayLine): string => l.id)
                }
                .padding({ left: 18, right: 18, bottom: this.bottomPad + 18 })
              }
              .layoutWeight(1).scrollBar(BarState.Off)
            }
          }
          .width('100%').height('52%').backgroundColor('#0F171B')
          .borderRadius({ topLeft: 24, topRight: 24 })
          .onClick((): void => {})
        }
        .width('100%').height('100%').zIndex(57)
      }
    }
  }

  private epGroups(): string[] {
    const eps: Episode[] = this.episodes();
    const out: string[] = [];
    for (let i = 0; i < eps.length; i += 60) {
      const end: number = Math.min(eps.length, i + 60);
      out.push((i + 1) + '-' + end);
    }
    return out;
  }

  private visibleEpIndices(): number[] {
    const eps: Episode[] = this.episodes();
    const out: number[] = [];
    const start: number = eps.length > 60 ? this.epGroupIdx * 60 : 0;
    const end: number = eps.length > 60 ? Math.min(eps.length, start + 60) : eps.length;
    for (let i = start; i < end; i++) {
      out.push(i);
    }
    if (out.length === 0 && this.curEpIdx >= 0) {
      out.push(this.curEpIdx);
    }
    return out;
  }
}
