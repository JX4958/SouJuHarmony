// 一体式详情页（仿华为视频「点海报 → 顶部内嵌播放器 → 下方详情」转场逻辑）：
// 1) 入场：顶部播放器框从卡片尺度弹性放大展开（Hero 展开感）；
// 2) 下方先展示骨架屏（圆角条 / 圆点 / 选集方块 / 横卡），随后渐隐并分块错峰浮入真实内容；
// 3) 顶部原生 AVPlayer 自动解析并起播第 1 集（封面 → LoadingProgress → 视频画面无缝切换），
//    点击选集方块直接在顶部播放器切集，支持换源、倍速、进度拖动与页内全屏（复用同一播放器不中断）。
import { display, promptAction, window, KeyboardAvoidMode } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { Theme } from '../common/Theme';
import { Router } from '../common/Router';
import { actorsLine, chunkCards, detailMeta, fillerCount, posterSub } from '../common/Format';
import {
  AiAction,
  CatalogDetail,
  Episode,
  PlayLine,
  PlaybackSession,
  ResolvedLine,
  VideoCard,
  emptyDetail
} from '../model/Models';
import { BrowseQuery, SouJuApi, newBrowseQuery } from '../data/SouJuApi';
import { PlaybackApi } from '../data/PlaybackApi';
import { SettingsStore } from '../data/SettingsStore';
import { Store } from '../data/Store';
import { FavoriteStore } from '../data/FavoriteStore';
import { DownloadStore, DownloadTask } from '../data/DownloadStore';
import { fileUri } from '@kit.CoreFileKit';
import { AccountApi, CommentItem, CommentPage, PlaylistSummary, SimpleItem } from '../data/AccountApi';
import { ApiException } from '../core/net/SouJuHttp';
import { CreatePlaylistDialog } from '../components/ShareDialogs';
import { pasteboard } from '@kit.BasicServicesKit';
import { avSession } from '@kit.AVSessionKit';
import { AvPlayerSurface } from '../components/AvPlayerSurface';
import { GlassCircleBtn, GlassMaterialBar, GlassCircle } from '../common/HdsGlass';
import { PosterCard } from '../components/Widgets';

function fmtTime(ms: number): string {
  if (ms <= 0) {
    return '00:00';
  }
  const total: number = Math.floor(ms / 1000);
  const m: number = Math.floor(total / 60);
  const s: number = total % 60;
  return (m < 10 ? '0' + m.toString() : m.toString()) + ':' + (s < 10 ? '0' + s.toString() : s.toString());
}

function fmtHMS(ms: number): string {
  const total: number = Math.max(0, Math.floor(ms / 1000));
  const h: number = Math.floor(total / 3600);
  const m: number = Math.floor((total % 3600) / 60);
  const sec: number = total % 60;
  const mm: string = m < 10 ? '0' + m.toString() : m.toString();
  const ss: string = sec < 10 ? '0' + sec.toString() : sec.toString();
  return (h < 10 ? '0' + h.toString() : h.toString()) + ':' + mm + ':' + ss;
}

// 播放器时间（华为视频样式：不足 1 小时显示 mm:ss，超过 1 小时显示 h:mm:ss）
function fmtPlayTime(ms: number): string {
  const total: number = Math.max(0, Math.floor(ms / 1000));
  const h: number = Math.floor(total / 3600);
  const m: number = Math.floor((total % 3600) / 60);
  const s: number = total % 60;
  const ss: string = s < 10 ? '0' + s.toString() : s.toString();
  if (h > 0) {
    const mm: string = m < 10 ? '0' + m.toString() : m.toString();
    return h.toString() + ':' + mm + ':' + ss;
  }
  return (m < 10 ? '0' + m.toString() : m.toString()) + ':' + ss;
}

interface LineCardParam {
  line: PlayLine;
  isOfficial: boolean;
}

interface SheetHeaderParam {
  title: string;
  sub: string;
  onClose: () => void;
}

interface CmCardParam {
  item: CommentItem;
}

interface FsCircleBtnParam {
  icon: Resource;
  fn: () => void;
}

interface GlassCellParam {
  icon: Resource;
  label: string;
  active: boolean;
  onTapFn: () => void;
}

interface PillParam {
  label: string;
  active: boolean;
  onTapFn: () => void;
}

interface SwitchRowParam {
  title: string;
  sub: string;
  isOn: boolean;
  onChangeFn: (v: boolean) => void;
}

interface SimCard {
  id: string;
  workId: string;
  title: string;
  posterUrl: string;
  kind: string;
  kindLabel: string;
}

interface CrewItem {
  key: string;
  name: string;
  role: string;
  ch: string;
  bg: string;
}

interface DiscoverBtn {
  key: string;
  label: string;
  icon: Resource;
  prompt: string;
  similarAction: boolean;
}

interface IssuePreset {
  id: string;
  label: string;
}

function issuePresets(): IssuePreset[] {
  return [
    { id: 'feature_suggestion', label: '功能建议' },
    { id: 'bug_report', label: 'BUG反馈' },
    { id: 'playback_unavailable', label: '播放不了' },
    { id: 'stutter', label: '卡顿' },
    { id: 'update_slow', label: '更新慢' },
    { id: 'resource_missing', label: '资源缺少' }
  ];
}

function quickEmojis(): string[] {
  return ['😀', '😂', '😭', '👍', '❤️', '🔥', '😍', '🤔', '😅', '🥰', '👏', '🎉'];
}

function kindTextOf(kind: string): string {
  const map: Record<string, string> = {
    'movie': '电影',
    'series': '剧集',
    'short_drama': '短剧',
    'anime': '动漫',
    'variety': '综艺',
    'documentary': '纪录片'
  };
  return map[kind] !== undefined ? map[kind] : '影片';
}

function simFromVideoCard(c: VideoCard): SimCard {
  return {
    id: c.id,
    workId: c.workId,
    title: c.title,
    posterUrl: c.posterUrl,
    kind: c.kind,
    kindLabel: c.kindLabel.length > 0 ? c.kindLabel : kindTextOf(c.kind)
  };
}

@Component
export struct DetailView {
  @StorageProp('routeId') @Watch('onRouteIdChange') routeId: string = '';
  @StorageProp('topPad') topPad: number = 40;
  @StorageProp('bottomPad') bottomPad: number = 20;
  @StorageLink('detailFullScreen') detailFullScreen: boolean = false;

  @State detail: CatalogDetail = emptyDetail();
  @State loading: boolean = true;
  @State err: string = '';
  @State expanded: boolean = false;
  @State recs: VideoCard[] = [];
  @State fav: boolean = false;
  @StorageLink('favTick') @Watch('onFavStoreTick') favStoreTick: number = 0;

  // 播放器状态
  @State epIdx: number = 0;
  @State playUrl: string = '';
  @State playing: boolean = false;
  @State resolving: boolean = false;
  @State videoStarted: boolean = false;
  @State playerMsg: string = '';
  @State playErrorDetail: string = '';
  @State lineLabel: string = '';
  private playKind: string = '';
  private playIsLocal: boolean = false;
  @StorageProp('dlTick') @Watch('onDlTick') dlTick: number = 0;
  @State dlTasks: DownloadTask[] = [];
  @State dlCurStatus: string = '';
  @State dlCurPct: number = 0;
  @State dlCurText: string = '';
  @State dlEpStatuses: string[] = [];
  @State dlEpPcts: number[] = [];
  @State dlLineLabels: string[] = [];
  @State dlLineLabel: string = '';
  @State dlEpSel: number[] = [];
  @State dlBusy: boolean = false;
  @State dlBatchText: string = '';
  @State showCtrl: boolean = true;
  @State curMs: number = 0;
  @State durMs: number = 0;
  @State speedMult: number = 1;
  @State seekCmd: string = '';
  @State @Watch('onSourceSheetWatch') showLines: boolean = false;
  @State sessionLineList: PlayLine[] = [];

  // 卡片伸缩转场状态：整张详情卡片从源矩形位置与尺寸撑开为全屏，返回缩回原矩形
  @State cardX: number = 0;
  @State cardY: number = 0;
  @State cardW: number = 390;
  @State cardH: number = 800;
  @State cardR: number = 0;
  @State maskAlpha: number = 1;
  @State cardBgAlpha: number = 1;
  @State enterCoverAlpha: number = 0;
  @State heroEnterCover: string = '';
  @State cardOpening: boolean = false;
  @State coverMorph: number = 1;
  @State cardExpandT: number = 1;
  @State srcX: number = 0;
  @State srcY: number = 0;
  @State srcW: number = 0;
  @State srcH: number = 0;
  @State srcR: number = 10;
  @State heroExitCover: string = '';
  @State exitCoverAlpha: number = 0;
  @State heroCoverAlpha: number = 0;
  @State screenH: number = 840;
  @State detailAlpha: number = 1;
  @State flyLayerVisible: boolean = false;
  @State flyX: number = 0;
  @State flyY: number = 0;
  @State flyW: number = 390;
  @State flyH: number = 400;
  @State flyR: number = 0;
  @StorageProp('detailBackTick') @Watch('onBackTick') backTick: number = 0;
  @State skeletonVisible: boolean = true;
  @State skeletonOpacity: number = 1;
  @State fadeStage: number = 0;
  @State winW: number = 390;

  // 弹层开关
  @State @Watch('onIntroSheetWatch') showIntroPanel: boolean = false;
  @State @Watch('onCommentSheetWatch') showCommentPanel: boolean = false;
  @State @Watch('onEpSheetWatch') showEpPanel: boolean = false;
  // 选集/简介/换源面板开合动画进度（0=收起，1=完全打开）
  @State introSheetProg: number = 0;
  @State epSheetProg: number = 0;
  @State srcSheetProg: number = 0;
  private introSheetTimer: number = -1;
  private epSheetTimer: number = -1;
  private srcSheetTimer: number = -1;
  @State @Watch('onFeedbackSheetWatch') showFeedbackPanel: boolean = false;
  @State commentSheetProg: number = 0;
  @State feedbackSheetProg: number = 0;
  private commentSheetTimer: number = -1;
  private feedbackSheetTimer: number = -1;
  @State showDownloadPanel: boolean = false;
  @State @Watch('onSettingsSheetWatch') showPlayerSettings: boolean = false;
  @State settingsSheetProg: number = 0;
  private settingsSheetTimer: number = -1;
  @State playerTab: string = 'play';
  @StorageProp('kbHeight') kbHeight: number = 0;

  // 播放页「收藏」面板：我的收藏 + 我创建的片单 + 底部新建片单
  @State @Watch('onFavSheetWatch') showFavPanel: boolean = false;
  @State favSheetProg: number = 0;
  private favSheetTimer: number = -1;
  @State favMyPlaylists: PlaylistSummary[] = [];
  @State favMembers: Record<string, boolean> = {};
  @State favPlLoading: boolean = false;
  @State favPlErr: string = '';
  @State favAddingId: string = '';
  @State showCreatePl: boolean = false;
  @State favLoginTick: number = 0;
  @StorageProp('accAuthed') accAuthed: boolean = false;

  // 播放器设置（四点面板）
  @State ratioMode: string = 'fit'; // fit=适应 fill=填满 stretch=拉伸
  @State skipIntroOn: boolean = SettingsStore.skipIntroOn();
  @State skipOutroOn: boolean = SettingsStore.skipOutroOn();
  @State autoPlayNext: boolean = true;
  @State sleepTimerMin: number = 0;
  @State ctrlLocked: boolean = false;
  @State aiEnhanceOn: boolean = false;
  @State aiEnhanceLevel: number = 1;

  // 弹幕设置与飘屏
  @State danmakuOn: boolean = true;
  @State showDmSettings: boolean = false;
  @State showFsSpeedMenu: boolean = false;
  // 手势控制（仿华为视频）：双击播放/暂停、长按倍速、横滑进度、全屏竖滑音量/亮度
  @State volume: number = 1;
  @State screenBright: number = 0.5;
  @State longPressSpeed: number = 3;
  @State hudMode: string = '';
  @State hudTime: string = '';
  @State hudPct: number = 0;
  @State hudProgress: number = 0;
  @State flashIcon: string = '';
  private gPanMode: string = '';
  private gPanStartMs: number = 0;
  private gPanTargetMs: number = 0;
  private gPanStartVal: number = 1;
  private gPanW: number = 360;
  private gPanH: number = 640;
  private lpSavedSpeed: number = 1;
  private lpHolding: boolean = false;
  private hudTimer: number = -1;
  private flashTimer: number = -1;
  private winRef: window.Window | null = null;
  private brightInit: boolean = false;
  @State dmOpacityVal: number = 100;
  @State danmakuWeight: string = '标准';
  @State danmakuSpeed: string = '标准';
  @State danmakuDraft: string = '';
  @State dmText: string = '';
  @State dmX: number = 400;
  @State dmY: number = 56;
  private dmTimer: number = -1;
  private sleepDeadline: number = 0;
  private sleepCheckTimer: number = -1;

  // 评论面板（官方规则：120 UTF-16 长度、贴纸/emoji 每次最多 1 个）
  @State cmList: CommentItem[] = [];
  @State cmTotal: number = 0;
  @State cmLoading: boolean = false;
  @State cmErr: string = '';
  @State cmDraft: string = '';
  @State lastSticker: string = '';
  @State cmStickerOpen: boolean = false;
  @State cmSending: boolean = false;
  @State cmReplyId: string = '';
  @State cmReplyName: string = '';
  private cmScroller: Scroller = new Scroller();
  private pinnedCm: CommentItem | null = null;
  private pinnedCmTimer: number = -1;

  // 反馈表单
  @State fbIssueType: string = 'playback_unavailable';
  @State fbText: string = '';
  @State fbSubmitting: boolean = false;

  // 猜你喜欢（官方 /v1/recommendations/similar）
  @State simMethod: string = 'co_watch';
  @State simKindFilter: string = 'all';
  @State simList: SimCard[] = [];
  private simCacheCo: SimCard[] = [];
  private simCacheTag: SimCard[] = [];
  private simSeq: number = 0;

  private reqSeq: number = 0;
  private seekSeq: number = 0;
  private hideTimer: number = -1;
  private startTs: number = 0;
  private candidateLines: PlayLine[] = [];
  private candidateIdx: number = 0;
  private curSession: PlaybackSession | null = null;
  private lineStarted: boolean = false;
  private tryTimer: number = -1;
  private introEndSec: number = 0;
  private outroFromEndSec: number = 0;
  private skipIntroDoneKey: string = '';
  private skipOutroDoneKey: string = '';

  private exiting: boolean = false;
  private flyCover: string = '';
  private enterDelayTimer: number = -1;
  private flyDoneTimer: number = -1;
  private cardFrameTimer: number = -1;
  private lastHeroRouteId: string = '';

  aboutToAppear(): void {
    Router.detailBackHandler = (): void => { this.onBackTick(); };
    this.detailFullScreen = false;
    SettingsStore.init(getContext(this) as common.Context);
    this.speedMult = SettingsStore.defaultSpeed();
    this.longPressSpeed = SettingsStore.longPressSpeed();
    try {
      const disp = display.getDefaultDisplaySync();
      this.winW = disp.width / disp.densityPixels;
      this.screenH = disp.height / disp.densityPixels;
    } catch (e) {
      this.winW = 390;
    }
    // 平板双栏评论输入由侧栏按 kbHeight 手动收缩避让，关闭系统整页 OFFSET 平移
    if (this.winW >= 840 && this.winW > this.screenH) {
      try {
        this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.NONE);
      } catch (e) {
        // 忽略
      }
    }
    this.lastHeroRouteId = this.routeId;
    this.startHeroEnter();
    this.load();
    this.loadComments();
  }

  aboutToDisappear(): void {
    Router.detailBackHandler = null;
    this.reqSeq++;
    this.clearFlyTimers();
    this.clearTryTimer();
    if (this.hideTimer >= 0) {
      clearTimeout(this.hideTimer);
      this.hideTimer = -1;
    }
    this.applyFsWindow(false);
    this.detailFullScreen = false;
    if (this.dmTimer >= 0) { clearTimeout(this.dmTimer); this.dmTimer = -1; }
    if (this.sleepCheckTimer >= 0) { clearInterval(this.sleepCheckTimer); this.sleepCheckTimer = -1; }
    if (this.introSheetTimer >= 0) { clearTimeout(this.introSheetTimer); this.introSheetTimer = -1; }
    if (this.epSheetTimer >= 0) { clearTimeout(this.epSheetTimer); this.epSheetTimer = -1; }
    if (this.srcSheetTimer >= 0) { clearTimeout(this.srcSheetTimer); this.srcSheetTimer = -1; }
    if (this.commentSheetTimer >= 0) { clearTimeout(this.commentSheetTimer); this.commentSheetTimer = -1; }
    if (this.feedbackSheetTimer >= 0) { clearTimeout(this.feedbackSheetTimer); this.feedbackSheetTimer = -1; }
    if (this.settingsSheetTimer >= 0) { clearTimeout(this.settingsSheetTimer); this.settingsSheetTimer = -1; }
    if (this.favSheetTimer >= 0) { clearTimeout(this.favSheetTimer); this.favSheetTimer = -1; }
    if (this.pinnedCmTimer >= 0) { clearTimeout(this.pinnedCmTimer); this.pinnedCmTimer = -1; }
    this.pinnedCm = null;
    try {
      this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.OFFSET);
    } catch (e) {
      // 忽略
    }
    if (this.hudTimer >= 0) { clearTimeout(this.hudTimer); this.hudTimer = -1; }
    if (this.flashTimer >= 0) { clearTimeout(this.flashTimer); this.flashTimer = -1; }
    this.restoreBrightness();
    AppStorage.setOrCreate<number>('detailBgScale', 1);
  }

  // 面板顶边（非全屏时紧贴播放器下缘下方 12vp，绝不侵占播放器画面）
  private belowPlayerSheetTopVp(): number {
    return this.topPad + this.targetPlayerH() + 12;
  }

  private belowPlayerSheetHeightVp(): number {
    return Math.max(180, this.screenH - this.belowPlayerSheetTopVp());
  }

  private onIntroSheetWatch(): void {
    if (this.introSheetTimer >= 0) { clearTimeout(this.introSheetTimer); this.introSheetTimer = -1; }
    if (this.showIntroPanel) {
      this.introSheetProg = 0;
      this.introSheetTimer = setTimeout((): void => {
        this.introSheetTimer = -1;
        animateTo({ duration: 280, curve: Curve.Friction }, (): void => { this.introSheetProg = 1; });
      }, 20);
    } else {
      animateTo({ duration: 220, curve: Curve.Friction }, (): void => { this.introSheetProg = 0; });
      this.introSheetTimer = setTimeout((): void => { this.introSheetTimer = -1; }, 230);
    }
  }

  private onEpSheetWatch(): void {
    if (this.epSheetTimer >= 0) { clearTimeout(this.epSheetTimer); this.epSheetTimer = -1; }
    if (this.showEpPanel) {
      this.epSheetProg = 0;
      this.epSheetTimer = setTimeout((): void => {
        this.epSheetTimer = -1;
        animateTo({ duration: 280, curve: Curve.Friction }, (): void => { this.epSheetProg = 1; });
      }, 20);
    } else {
      animateTo({ duration: 220, curve: Curve.Friction }, (): void => { this.epSheetProg = 0; });
      this.epSheetTimer = setTimeout((): void => { this.epSheetTimer = -1; }, 230);
    }
  }

  private onSourceSheetWatch(): void {
    if (this.srcSheetTimer >= 0) { clearTimeout(this.srcSheetTimer); this.srcSheetTimer = -1; }
    if (this.showLines) {
      this.srcSheetProg = 0;
      this.srcSheetTimer = setTimeout((): void => {
        this.srcSheetTimer = -1;
        animateTo({ duration: 280, curve: Curve.Friction }, (): void => { this.srcSheetProg = 1; });
      }, 20);
    } else {
      animateTo({ duration: 220, curve: Curve.Friction }, (): void => { this.srcSheetProg = 0; });
      this.srcSheetTimer = setTimeout((): void => { this.srcSheetTimer = -1; }, 230);
    }
  }

  private onCommentSheetWatch(): void {
    if (this.commentSheetTimer >= 0) { clearTimeout(this.commentSheetTimer); this.commentSheetTimer = -1; }
    if (this.showCommentPanel) {
      // 评论输入使用手动键盘避让：关闭系统 OFFSET 平移，由输入区按 kbHeight 自行上移，避免提示行被键盘工具栏遮住
      try {
        this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.NONE);
      } catch (e) {
        // 忽略
      }
      this.commentSheetProg = 0;
      this.commentSheetTimer = setTimeout((): void => {
        this.commentSheetTimer = -1;
        animateTo({ duration: 280, curve: Curve.Friction }, (): void => { this.commentSheetProg = 1; });
      }, 20);
    } else {
      try {
        this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.OFFSET);
      } catch (e) {
        // 忽略
      }
      this.clearPinnedComment();
      animateTo({ duration: 220, curve: Curve.Friction }, (): void => { this.commentSheetProg = 0; });
      this.commentSheetTimer = setTimeout((): void => { this.commentSheetTimer = -1; }, 230);
    }
  }

  private clearPinnedComment(): void {
    if (this.pinnedCmTimer >= 0) {
      clearTimeout(this.pinnedCmTimer);
      this.pinnedCmTimer = -1;
    }
    this.pinnedCm = null;
  }

  private pinMyNewComment(txt: string): void {
    const author: string = AppStorage.get<string>('accName') ?? '';
    const avatar: string = AppStorage.get<string>('accAvatarUrl') ?? '';
    const levelTitle: string = AppStorage.get<string>('accLevelTitle') ?? '';
    const levelKey: string = AppStorage.get<string>('accIconKey') ?? '';
    const cm: CommentItem = {
      id: 'self_' + String(Date.now()),
      author: author.length > 0 ? author : '我',
      body: txt,
      timeText: '刚刚',
      likeCount: 0,
      avatarUrl: avatar,
      levelTitle: levelTitle,
      levelKey: levelKey
    };
    this.clearPinnedComment();
    this.pinnedCm = cm;
    this.cmList = [cm].concat(this.cmList.filter((x: CommentItem): boolean => x.id !== cm.id));
    this.cmTotal = this.cmTotal + 1;
    setTimeout((): void => {
      try {
        this.cmScroller.scrollToIndex(0);
      } catch (e) {
        // 忽略
      }
    }, 60);
    // 自己刚发布的评论只临时置顶 45 秒作为反馈，之后恢复正常排序
    this.pinnedCmTimer = setTimeout((): void => {
      this.pinnedCmTimer = -1;
      this.pinnedCm = null;
      if (this.showCommentPanel) {
        this.loadComments();
      }
    }, 45000);
  }

  private onSettingsSheetWatch(): void {
    if (this.settingsSheetTimer >= 0) { clearTimeout(this.settingsSheetTimer); this.settingsSheetTimer = -1; }
    if (this.detailFullScreen) {
      this.settingsSheetProg = this.showPlayerSettings ? 1 : 0;
      return;
    }
    if (this.showPlayerSettings) {
      this.settingsSheetProg = 0;
      this.settingsSheetTimer = setTimeout((): void => {
        this.settingsSheetTimer = -1;
        animateTo({ duration: 280, curve: Curve.Friction }, (): void => { this.settingsSheetProg = 1; });
      }, 20);
    } else {
      animateTo({ duration: 220, curve: Curve.Friction }, (): void => { this.settingsSheetProg = 0; });
      this.settingsSheetTimer = setTimeout((): void => { this.settingsSheetTimer = -1; }, 230);
    }
  }

  private onFavSheetWatch(): void {
    if (this.favSheetTimer >= 0) { clearTimeout(this.favSheetTimer); this.favSheetTimer = -1; }
    if (this.showFavPanel) {
      this.favSheetProg = 0;
      this.favSheetTimer = setTimeout((): void => {
        this.favSheetTimer = -1;
        animateTo({ duration: 280, curve: Curve.Friction }, (): void => { this.favSheetProg = 1; });
      }, 20);
    } else {
      animateTo({ duration: 220, curve: Curve.Friction }, (): void => { this.favSheetProg = 0; });
      this.favSheetTimer = setTimeout((): void => { this.favSheetTimer = -1; }, 230);
    }
  }

  private onFeedbackSheetWatch(): void {
    if (this.feedbackSheetTimer >= 0) { clearTimeout(this.feedbackSheetTimer); this.feedbackSheetTimer = -1; }
    if (this.showFeedbackPanel) {
      this.feedbackSheetProg = 0;
      this.feedbackSheetTimer = setTimeout((): void => {
        this.feedbackSheetTimer = -1;
        animateTo({ duration: 280, curve: Curve.Friction }, (): void => { this.feedbackSheetProg = 1; });
      }, 20);
    } else {
      animateTo({ duration: 220, curve: Curve.Friction }, (): void => { this.feedbackSheetProg = 0; });
      this.feedbackSheetTimer = setTimeout((): void => { this.feedbackSheetTimer = -1; }, 230);
    }
  }

  private clearTryTimer(): void {
    if (this.tryTimer >= 0) {
      clearTimeout(this.tryTimer);
      this.tryTimer = -1;
    }
  }

  private targetPlayerH(): number {
    return Math.round(this.winW * 9 / 16);
  }

  private clearFlyTimers(): void {
    if (this.enterDelayTimer >= 0) {
      clearTimeout(this.enterDelayTimer);
      this.enterDelayTimer = -1;
    }
    if (this.flyDoneTimer >= 0) {
      clearTimeout(this.flyDoneTimer);
      this.flyDoneTimer = -1;
    }
    if (this.cardFrameTimer >= 0) {
      clearInterval(this.cardFrameTimer);
      this.cardFrameTimer = -1;
    }
  }

  private easeOutCubic(t: number): number {
    const k: number = 1 - t;
    return 1 - k * k * k;
  }

  private easeOutQuart(t: number): number {
    const k: number = 1 - t;
    return 1 - k * k * k * k;
  }

  private easeInCubic(t: number): number {
    return t * t * t;
  }

  private easeInOutSine(t: number): number {
    return -(Math.cos(Math.PI * t) - 1) / 2;
  }

  // 精确时间戳逐帧插值卡片矩形（避免 position 与 width 布局属性动画进度不一致导致中列偏移异常）。
  // 三列轨迹各自独立：左列左边缘快速贴左向右撑开；右列右边缘快速贴右向左撑开；中列中心锚定源位置向两侧对称扩散再归中。
  // 精确时间戳逐帧插值卡片矩形：左列贴左向右撑开、右列贴右向左撑开、中列以源中心对称向两侧扩开并平滑归中。
  // 返回时按目标源矩形判定列类型（避免退出时因起点全屏导致全部误判为中列），且卡片始终不透明、封面层盖顶不黑屏。
  // 统一整卡矩形插值：进入从源海报矩形单调展开到全屏（无过冲、不飞出屏幕），退出精确缩回原矩形与原圆角；
  // 封面在卡片内从铺满整卡平滑过渡到播放器位置，底层页面带缩放（1.0↔0.92）与轻压暗而始终可见。
  private runCardRectAnim(sx: number, sy: number, sw: number, sh: number,
    tx: number, ty: number, tw: number, th: number, durationMs: number, isExit: boolean, done: () => void): void {
    if (this.cardFrameTimer >= 0) {
      clearInterval(this.cardFrameTimer);
      this.cardFrameTimer = -1;
    }
    const startR: number = isExit ? 0 : (this.cardR > 0 ? this.cardR : 12);
    const exRVal: number = AppStorage.get<number>('heroExitR') ?? 10;
    const targetR: number = isExit ? (exRVal > 0 ? exRVal : 12) : 0;
    const startTs: number = Date.now();
    this.cardFrameTimer = setInterval((): void => {
      const raw: number = (Date.now() - startTs) / durationMs;
      const t: number = Math.min(1, Math.max(0, raw));
      const e: number = isExit ? (t * t * (3 - 2 * t)) : (1 - Math.pow(1 - t, 2.6));
      this.cardX = sx + (tx - sx) * e;
      this.cardY = sy + (ty - sy) * e;
      this.cardW = sw + (tw - sw) * e;
      this.cardH = sh + (th - sh) * e;
      this.cardR = startR + (targetR - startR) * e;
      if (isExit) {
        this.coverMorph = Math.max(0, 1 - t / 0.4);
        this.cardExpandT = Math.max(0, 1 - t / 0.62);
        this.exitCoverAlpha = 1;
        this.enterCoverAlpha = 0;
        this.detailAlpha = Math.max(0, 1 - t / 0.2);
        this.cardBgAlpha = 1;
        this.maskAlpha = 0.42 * Math.max(0, 1 - t / 0.72);
        AppStorage.setOrCreate<number>('detailBgScale', 0.92 + 0.08 * Math.min(1, t / 0.85));
      } else {
        this.coverMorph = Math.min(1, e * 1.06);
        this.cardExpandT = e;
        this.exitCoverAlpha = 0;
        this.enterCoverAlpha = t < 0.74 ? 1 : Math.max(0, 1 - (t - 0.74) / 0.22);
        this.detailAlpha = Math.min(1, Math.max(0, (t - 0.24) / 0.48));
        this.cardBgAlpha = Math.min(1, t * 3.0);
        this.maskAlpha = 0.42 * Math.min(1, t / 0.5);
        AppStorage.setOrCreate<number>('detailBgScale', 1 - 0.08 * Math.min(1, t / 0.62));
      }
      if (t >= 1) {
        if (this.cardFrameTimer >= 0) {
          clearInterval(this.cardFrameTimer);
          this.cardFrameTimer = -1;
        }
        this.cardX = tx;
        this.cardY = ty;
        this.cardW = tw;
        this.cardH = th;
        this.cardR = targetR;
        done();
      }
    }, 16);
  }

  private easeOutBackLite(t: number): number {
    // 轻量 overshoot 曲线：中列向两侧展开更有张力，且不夸张
    const c1: number = 0.75;
    const c3: number = c1 + 1;
    const u: number = t - 1;
    return 1 + c3 * u * u * u + c1 * u * u;
  }

  // 说明：ArkUI 的 animateTo 只对「属性初值→末值」做隐式插值，build 中由进度派生的表达式不会逐帧重算。
  // 因此封面淡入淡出不走进度公式，而是拆成独立阶段：先整卡封面纯展开，展开到位后再单独淡出封面露出详情；
  // 返回时先淡入封面盖住详情，再整卡缩回原海报矩形。
  // 三列分列：按源卡片中心横坐标判定列类型（左列 / 中列 / 右列）
  private heroColType(cx: number): string {
    if (cx < this.winW * 0.36) {
      return 'L';
    }
    if (cx > this.winW * 0.64) {
      return 'R';
    }
    return 'M';
  }

  private startHeroEnter(): void {
    this.clearFlyTimers();
    this.exiting = false;
    const sx: number = AppStorage.get<number>('heroSrcX') ?? 0;
    const sy: number = AppStorage.get<number>('heroSrcY') ?? 0;
    const sw: number = AppStorage.get<number>('heroSrcW') ?? 0;
    const sh: number = AppStorage.get<number>('heroSrcH') ?? 0;
    const sr: number = AppStorage.get<number>('heroSrcR') ?? 10;
    const cover: string = AppStorage.get<string>('heroCover') ?? '';
    this.flyLayerVisible = false;
    this.exitCoverAlpha = 0;

    if (sw > 8 && sh > 8) {
      this.srcX = sx;
      this.srcY = sy;
      this.srcW = sw;
      this.srcH = sh;
      this.srcR = sr > 0 ? sr : 10;
      this.heroEnterCover = cover.length > 0 ? cover : '';
      this.heroExitCover = this.heroEnterCover;
      this.cardX = sx;
      this.cardY = sy;
      this.cardW = sw;
      this.cardH = sh;
      this.cardR = sr > 0 ? sr : 10;
      this.maskAlpha = 0;
      this.cardBgAlpha = 0;
      this.detailAlpha = 0;
      this.enterCoverAlpha = 0;
      this.heroCoverAlpha = 0;
      this.coverMorph = 0;
      this.cardExpandT = 0;
      this.cardOpening = true;
      AppStorage.setOrCreate<number>('detailBgScale', 1);
      // 三列分列轨迹（沿用旧版分列手感，但改为多路 GPU 隐式动画并发，无逐帧定时器）：
      //   左列：左边缘先快速贴向屏幕左边，卡片向右撑开；
      //   右列：右边缘先快速贴向屏幕右边，卡片向左撑开；
      //   中列：以源卡片中心为锚点，向两侧对称撑开，再平滑归中。
      const colType: string = this.heroColType(sx + sw / 2);
      // 交给渲染管线做 GPU 插值，避免详情加载阻塞 JS 主线程造成跳帧与纯黑首帧
      this.enterDelayTimer = setTimeout((): void => {
        this.enterDelayTimer = -1;
        if (this.exiting) {
          return;
        }
        // 垂直方向三列一致：顶边快速上移、高度撑满全屏、圆角渐消、状态栏避让渐显
        animateTo({ duration: 400, curve: Curve.Friction }, (): void => {
          this.cardY = 0;
          this.cardH = this.screenH;
          this.cardR = 0;
          this.cardExpandT = 1;
          AppStorage.setOrCreate<number>('detailBgScale', 0.92);
        });
        if (colType === 'L') {
          // 左列：左边缘 200ms 内极快贴到屏幕左边缘
          animateTo({ duration: 200, curve: Curve.Sharp }, (): void => {
            this.cardX = 0;
          });
          // 宽度独立以阻尼减速曲线向右撑开
          animateTo({ duration: 400, curve: Curve.Friction }, (): void => {
            this.cardW = this.winW;
          });
        } else if (colType === 'R') {
          // 右列：x 与宽度同曲线协同，使右边缘基本固定、向左撑开
          animateTo({ duration: 400, curve: Curve.Friction }, (): void => {
            this.cardX = 0;
            this.cardW = this.winW;
          });
        } else {
          // 中列：x 与宽度同一缓入缓出曲线，以源中心对称向两侧扩散再归中
          animateTo({ duration: 430, curve: Curve.FastOutSlowIn }, (): void => {
            this.cardX = 0;
            this.cardW = this.winW;
          });
        }
      }, 28);
      this.flyDoneTimer = setTimeout((): void => {
        this.flyDoneTimer = -1;
        if (this.exiting) {
          return;
        }
        this.cardOpening = false;
        this.cardX = 0;
        this.cardY = 0;
        this.cardW = this.winW;
        this.cardH = this.screenH;
        this.cardR = 0;
        this.coverMorph = 1;
        this.cardExpandT = 1;
        this.maskAlpha = 0;
        this.cardBgAlpha = 1;
        this.detailAlpha = 1;
        AppStorage.setOrCreate<number>('detailBgScale', 0.92);
      }, 470);
    } else {
      this.cardX = 0;
      this.cardY = 0;
      this.cardW = this.winW;
      this.cardH = this.screenH;
      this.cardR = 0;
      this.coverMorph = 1;
      this.cardExpandT = 1;
      this.maskAlpha = 0;
      this.cardBgAlpha = 1;
      this.detailAlpha = 1;
      this.enterCoverAlpha = 0;
      this.heroCoverAlpha = 0;
      this.cardOpening = false;
      AppStorage.setOrCreate<number>('detailBgScale', 1);
    }
  }

  // 返回：统一缩回原海报矩形与原圆角，背景从 0.92 恢复 1.0
  private onBackTick(): void {
    if (this.exiting) {
      return;
    }
    if (this.detailFullScreen) { this.toggleFullScreen(); return; }
    if (this.showDmSettings) { this.showDmSettings = false; return; }
    if (this.showPlayerSettings) { this.showPlayerSettings = false; return; }
    if (this.showCommentPanel) { this.showCommentPanel = false; return; }
    if (this.showIntroPanel) { this.showIntroPanel = false; return; }
    if (this.showEpPanel) { this.showEpPanel = false; return; }
    if (this.showFeedbackPanel) { this.showFeedbackPanel = false; return; }
    if (this.showDownloadPanel) { this.showDownloadPanel = false; return; }
    if (this.showLines) { this.showLines = false; return; }
    this.exiting = true;
    this.clearFlyTimers();
    this.playing = false;
    this.showCtrl = false;
    this.showLines = false;

    const ex: number = AppStorage.get<number>('heroExitX') ?? 0;
    const ey: number = AppStorage.get<number>('heroExitY') ?? 0;
    const ew: number = AppStorage.get<number>('heroExitW') ?? 0;
    const eh: number = AppStorage.get<number>('heroExitH') ?? 0;
    const hasSrc: boolean = ew > 8 && eh > 8;

    this.flyLayerVisible = false;
    if (hasSrc) {
      this.srcX = ex;
      this.srcY = ey;
      this.srcW = ew;
      this.srcH = eh;
      const er: number = AppStorage.get<number>('heroSrcR') ?? 10;
      this.srcR = er > 0 ? er : 10;
      const hc: string = AppStorage.get<string>('heroCover') ?? '';
      this.heroExitCover = hc.length > 0 ? hc : this.coverUrl();
      this.enterCoverAlpha = 0;
      this.exitCoverAlpha = 0;
      this.heroCoverAlpha = 0;
      // 整张详情卡片（含真实详情内容）从全屏缩回原海报矩形，缩到位后关闭详情
      this.cardOpening = true;
      animateTo({
        duration: 330,
        curve: Curve.Friction,
        onFinish: (): void => {
          this.exiting = false;
          this.cardOpening = false;
          AppStorage.setOrCreate<number>('detailBgScale', 1);
          Router.backImmediate();
        }
      }, (): void => {
        this.cardX = ex;
        this.cardY = ey;
        this.cardW = ew;
        this.cardH = eh;
        this.cardR = this.srcR;
        this.cardExpandT = 0;
        AppStorage.setOrCreate<number>('detailBgScale', 1);
      });
    } else {
      this.cardOpening = false;
      animateTo({ duration: 210, curve: Curve.Friction }, (): void => {
        this.maskAlpha = 0;
        this.detailAlpha = 0;
        this.cardBgAlpha = 0;
        AppStorage.setOrCreate<number>('detailBgScale', 1);
      });
      this.flyDoneTimer = setTimeout((): void => {
        this.flyDoneTimer = -1;
        AppStorage.setOrCreate<number>('detailBgScale', 1);
        this.exiting = false;
        this.cardOpening = false;
        Router.backImmediate();
      }, 230);
    }
  }

  onRouteIdChange(): void {
    if (this.routeId === this.lastHeroRouteId) {
      return;
    }
    this.lastHeroRouteId = this.routeId;
    this.expanded = false;
    this.fav = FavoriteStore.isFav(this.routeId);
    this.favMembers = {};
    this.clearFlyTimers();
    this.exiting = false;
    this.cardX = 0;
    this.cardY = 0;
    this.cardW = this.winW;
    this.cardH = this.screenH;
    this.cardR = 0;
    this.coverMorph = 1;
    this.cardExpandT = 1;
    this.maskAlpha = 0;
    this.cardBgAlpha = 1;
    this.detailAlpha = 1;
    this.enterCoverAlpha = 0;
    this.heroCoverAlpha = 0;
    this.cardOpening = false;
    this.load();
  }

  private onFavStoreTick(): void {
    this.fav = FavoriteStore.isFav(this.routeId);
  }

  // 本片是否已加入任意自定义片单（只要在任一自己的片单里，收藏按钮就显示实心状态）
  private inAnyPlaylist(): boolean {
    const keys: string[] = Object.keys(this.favMembers);
    for (let i = 0; i < keys.length; i++) {
      if (this.favMembers[keys[i]] === true) {
        return true;
      }
    }
    return false;
  }

  private isCollected(): boolean {
    return this.fav || this.inAnyPlaylist();
  }

  private mainEps(): Episode[] {
    const out: Episode[] = [];
    for (let i = 0; i < this.detail.episodes.length; i++) {
      if (this.detail.episodes[i].track === 'main') {
        out.push(this.detail.episodes[i]);
      }
    }
    return out.length > 0 ? out : this.detail.episodes;
  }

  private async load(): Promise<void> {
    const id: string = this.routeId;
    if (id.length === 0) {
      return;
    }
    this.startTs = Date.now();
    this.loading = true;
    this.skeletonVisible = true;
    this.skeletonOpacity = 1;
    this.fadeStage = 0;
    this.err = '';
    this.playUrl = '';
    this.videoStarted = false;
    this.detail = emptyDetail();
    this.recs = [];
    try {
      const d: CatalogDetail = await SouJuApi.detail(id);
      if (this.routeId !== id) {
        return;
      }
      if (d.id.length === 0) {
        d.id = id;
      }
      this.detail = d;
      this.refreshDl();
      this.favMembers = {};
      this.fav = FavoriteStore.isFav(this.routeId);
      if (this.accAuthed) {
        this.reloadFavPlaylists();
      }
      Store.addHistory({
        id: d.id,
        title: d.title,
        posterUrl: d.posterUrl,
        subtitle: detailMeta(d),
        ts: Date.now()
      });
      this.loading = false;
      this.loadRecs(d).then((): void => {
        this.loadSimilarCards(d);
      });
      this.loadSimilarCards(d);
      this.preloadCommentCount();
      // 立即开始解析首集播放源（封面下后台预加载）
      this.autoPlayFirst();
      // 骨架至少停留 420ms 让用户看清骨架→真实内容过渡，随后渐隐并错峰浮入内容
      const elapsed: number = Date.now() - this.startTs;
      const waitMs: number = Math.max(80, 420 - elapsed);
      setTimeout((): void => {
        if (this.routeId !== id) {
          return;
        }
        animateTo({ duration: 220, curve: Curve.Friction }, (): void => {
          this.skeletonOpacity = 0;
        });
        setTimeout((): void => {
          if (this.routeId !== id) {
            return;
          }
          this.skeletonVisible = false;
          this.playStagger();
        }, 200);
      }, waitMs);
    } catch (e) {
      if (this.routeId !== id) {
        return;
      }
      this.err = '详情加载失败，请检查网络后重试';
      this.skeletonVisible = false;
    }
    this.loading = false;
  }

  // 详情各块错峰上浮淡入（复刻华为视频骨架→内容分块入场节奏）
  private playStagger(): void {
    this.fadeStage = 0;
    for (let step = 1; step <= 4; step++) {
      setTimeout((): void => {
        animateTo({ duration: 300, curve: Curve.Friction }, (): void => {
          this.fadeStage = step;
        });
      }, step * 65);
    }
  }

  private async loadRecs(d: CatalogDetail): Promise<void> {
    try {
      const q: BrowseQuery = newBrowseQuery();
      q.kind = d.kind;
      q.sort = 'heat_desc';
      q.page = 1;
      q.limit = 12;
      const res = await SouJuApi.browse(q);
      const out: VideoCard[] = [];
      for (let i = 0; i < res.cards.length; i++) {
        if (res.cards[i].id !== d.id) {
          out.push(res.cards[i]);
        }
      }
      this.recs = out.slice(0, 9);
    } catch (e) {
      this.recs = [];
    }
  }

  // ===== 原生播放器逻辑 =====
  private async autoPlayFirst(): Promise<void> {
    const eps: Episode[] = this.mainEps();
    if (eps.length === 0) {
      // 无剧集列表（电影）：用作品 id 直接尝试解析
      this.epIdx = 0;
      await this.loadSessionByToken(this.routeId, '');
      return;
    }
    this.epIdx = 0;
    await this.loadSessionByToken(eps[0].token, '');
  }

  private async loadSessionByToken(token: string, preferLineId: string): Promise<void> {
    if (token.length === 0) {
      return;
    }
    const seq: number = ++this.reqSeq;
    this.clearTryTimer();
    this.lineStarted = false;
    this.resolving = true;
    this.playerMsg = '';
    this.playing = false;
    try {
      const s: PlaybackSession = await PlaybackApi.resolveSession(token);
      if (seq !== this.reqSeq) {
        return;
      }
      this.curSession = s;
      this.sessionLineList = s.lines;
      if (PlaybackApi.lastSkipEpToken === token) {
        this.introEndSec = PlaybackApi.lastIntroEndSec;
        this.outroFromEndSec = PlaybackApi.lastOutroFromEndSec;
      } else {
        this.introEndSec = 0;
        this.outroFromEndSec = 0;
      }
      this.skipIntroDoneKey = '';
      this.skipOutroDoneKey = '';
      // 本集已有离线缓存：直接播本地缓存（无网络也能看）
      if (preferLineId.length === 0) {
        const cachedT: DownloadTask | null = DownloadStore.find(this.currentVideoId(), this.curEpLabel());
        if (cachedT !== null && cachedT.status === 'done' && DownloadStore.exists(cachedT.filePath)) {
          this.playDownloaded(cachedT);
          return;
        }
      }
      // 手动指定线路时直接解析这一条；否则构建候选队列自动依次尝试
      if (preferLineId.length > 0) {
        this.candidateLines = [];
        for (let i = 0; i < s.lines.length; i++) {
          if (s.lines[i].id === preferLineId) {
            this.candidateLines.push(s.lines[i]);
            break;
          }
        }
        this.candidateIdx = 0;
      } else {
        this.candidateLines = this.buildCandidates(s);
        // 线路偏好开启且已解锁：将偏好线路提到候选队列首位（失败仍自动回退其它候选）
        if (SettingsStore.linePrefEnabled() && SettingsStore.isLinePrefUnlocked()) {
          const prefLabel: string = SettingsStore.preferredLineLabel();
          const prefId: string = SettingsStore.preferredLineId();
          for (let i = 0; i < s.lines.length; i++) {
            const ln: PlayLine = s.lines[i];
            const hit: boolean = (prefLabel.length > 0 && ln.label === prefLabel) || (prefLabel.length === 0 && prefId.length > 0 && ln.id === prefId);
            if (hit) {
              const filtered: PlayLine[] = [];
              filtered.push(ln);
              for (let j = 0; j < this.candidateLines.length; j++) {
                if (this.candidateLines[j].id !== ln.id) {
                  filtered.push(this.candidateLines[j]);
                }
              }
              this.candidateLines = filtered;
              break;
            }
          }
        }
        this.candidateIdx = 0;
      }
      if (this.candidateLines.length === 0) {
        this.resolving = false;
        this.playerMsg = '暂无可解析线路';
        return;
      }
      await this.playCandidate(seq);
    } catch (e) {
      if (seq !== this.reqSeq) {
        return;
      }
      this.resolving = false;
      this.playerMsg = '线路解析失败，点「换源」尝试其它线路';
    }
  }

  // 原生友好候选队列：魔都 m3u8 直链 → 官方优先 mp4 解析源 → 其它 m3u8 直链 → 其余线路
  private buildCandidates(s: PlaybackSession): PlayLine[] {
    const list: PlayLine[] = [];
    const used: string[] = [];
    const pushIfNew = (l: PlayLine): void => {
      if (used.indexOf(l.id) < 0) {
        used.push(l.id);
        list.push(l);
      }
    };
    for (let i = 0; i < s.lines.length; i++) {
      const l: PlayLine = s.lines[i];
      if (l.direct && l.kind === 'm3u8' && l.label.indexOf('魔都') >= 0) {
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
      const l: PlayLine = s.lines[i];
      if (l.direct && l.kind === 'm3u8') {
        pushIfNew(l);
      }
    }
    for (let i = 0; i < s.lines.length; i++) {
      pushIfNew(s.lines[i]);
    }
    return list;
  }

  private async playCandidate(seq: number): Promise<void> {
    if (seq !== this.reqSeq || this.candidateIdx >= this.candidateLines.length) {
      return;
    }
    const line: PlayLine = this.candidateLines[this.candidateIdx];
    this.resolving = true;
    this.playerMsg = '';
    this.playing = false;
    this.lineStarted = false;
    try {
      const r: ResolvedLine = await PlaybackApi.resolveLine(line);
      if (seq !== this.reqSeq) {
        return;
      }
      this.videoStarted = false;
      this.playUrl = r.url;
      this.playKind = r.kind;
      this.playIsLocal = false;
      this.lineLabel = r.label;
      this.curMs = 0;
      this.durMs = 0;
      this.playing = true;
      // 12 秒内未起播则自动尝试下一条候选线路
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
      this.playCandidate(seq);
    } else {
      this.resolving = false;
      this.playerMsg = '各线路均未能起播，可点下方按钮手动换源';
    }
  }

  private selectEp(i: number): void {
    const eps: Episode[] = this.mainEps();
    if (i < 0 || i >= eps.length) {
      return;
    }
    if (i === this.epIdx && this.playUrl.length > 0) {
      return;
    }
    this.epIdx = i;
    this.playUrl = '';
    this.videoStarted = false;
    this.refreshDl();
    this.loadSessionByToken(eps[i].token, '');
  }

  private playNext(): void {
    const eps: Episode[] = this.mainEps();
    if (this.epIdx + 1 < eps.length) {
      this.selectEp(this.epIdx + 1);
    }
  }

  private pickLine(line: PlayLine): void {
    this.showLines = false;
    SettingsStore.rememberLine(line.id, line.label);
    const eps: Episode[] = this.mainEps();
    const token: string = eps.length > this.epIdx ? eps[this.epIdx].token : this.routeId;
    this.playUrl = '';
    this.videoStarted = false;
    this.loadSessionByToken(token, line.id);
  }

  private sendSeek(ms: number): void {
    this.seekSeq++;
    this.seekCmd = String(this.seekSeq) + ':' + Math.max(0, Math.floor(ms));
  }

  private checkAutoSkip(cur: number, dur: number): void {
    if (!this.videoStarted) {
      return;
    }
    const tok: string = this.curSession !== null ? this.curSession.epToken : String(this.epIdx);
    const epKey: string = this.epIdx + ':' + tok;
    if (this.introEndSec >= 5 && this.skipIntroDoneKey !== epKey) {
      const introMs: number = this.introEndSec * 1000;
      if (cur >= 300 && cur < introMs - 2500) {
        this.skipIntroDoneKey = epKey;
        if (SettingsStore.skipIntroOn()) {
          this.sendSeek(introMs);
          try {
            promptAction.showToast({ message: '已跳过片头', duration: 1500 });
          } catch (e) {}
        }
      } else if (cur >= introMs) {
        this.skipIntroDoneKey = epKey;
      }
    }
    if (this.outroFromEndSec >= 5 && dur > 0 && this.skipOutroDoneKey !== epKey) {
      const remainMs: number = dur - cur;
      if (remainMs <= this.outroFromEndSec * 1000 && remainMs > 1200 && cur >= this.introEndSec * 1000) {
        this.skipOutroDoneKey = epKey;
        if (SettingsStore.skipOutroOn()) {
          try {
            promptAction.showToast({ message: '已跳过片尾，即将播放下一集', duration: 1600 });
          } catch (e) {}
          this.playNext();
        }
      }
    }
  }

  private scheduleHideCtrl(): void {
    if (this.hideTimer >= 0) {
      clearTimeout(this.hideTimer);
      this.hideTimer = -1;
    }
    this.hideTimer = setTimeout((): void => {
      animateTo({ duration: 200, curve: Curve.Friction }, (): void => {
        this.showCtrl = false;
      });
    }, 3500);
  }

  private toggleCtrl(): void {
    if (this.showCtrl) {
      if (this.hideTimer >= 0) {
        clearTimeout(this.hideTimer);
        this.hideTimer = -1;
      }
      animateTo({ duration: 180, curve: Curve.Friction }, (): void => {
        this.showCtrl = false;
      });
    } else {
      animateTo({ duration: 220, curve: Curve.Friction }, (): void => {
        this.showCtrl = true;
      });
      this.scheduleHideCtrl();
    }
  }

  // 平板横屏（宽 >= 840vp 且横屏）：参照华为视频平板详情页 lg 断点，左侧播放器+简介/选集/猜你喜欢，右侧 360vp 评论栏
  private tabletWide(): boolean {
    return !this.detailFullScreen && !this.cardOpening && this.winW >= 840 && this.winW > this.screenH;
  }

  // 平板横屏版式（不受卡片转场影响）：开合转场期间也按最终双栏版式渲染，避免先全屏单栏再闪切双栏
  private tabletLayout(): boolean {
    return !this.detailFullScreen && this.winW >= 840 && this.winW > this.screenH;
  }

  private playerBoxHeight(): number {
    if (this.detailFullScreen) {
      return 0;
    }
    const colW: number = this.tabletLayout() ? Math.max(360, this.winW - 360) : this.winW;
    return Math.round(colW * 9 / 16);
  }

  private isTabletDevice(): boolean {
    try {
      const t: string = deviceInfo.deviceType;
      return t === 'tablet' || t === '2in1' || t === 'fold';
    } catch (e) {
      return false;
    }
  }

  private applyFsWindow(enter: boolean): void {
    try {
      window.getLastWindow(getContext(this)).then((win: window.Window): void => {
        // 平板/2in1 保持系统当前方向，不锁定竖屏或横屏：退出全屏/离开详情时不再把平板强行转成竖屏
        if (!this.isTabletDevice()) {
          win.setPreferredOrientation(enter ? window.Orientation.LANDSCAPE : window.Orientation.PORTRAIT).then((): void => {}).catch((): void => {});
        }
        win.setWindowSystemBarEnable(enter ? [] : ['status', 'navigation']).then((): void => {}).catch((): void => {});
      }).catch((): void => {});
    } catch (e) {
      // 模拟器方向或系统栏接口异常时保底不崩溃
    }
    const refreshDim = (): void => {
      try {
        const disp = display.getDefaultDisplaySync();
        this.winW = disp.width / disp.densityPixels;
        this.screenH = disp.height / disp.densityPixels;
      } catch (e) {
        // ignore
      }
      if (!this.detailFullScreen) {
        this.cardX = 0;
        this.cardY = 0;
        this.cardW = this.winW;
        this.cardH = this.screenH;
        this.cardR = 0;
      }
    };
    setTimeout(refreshDim, 60);
    setTimeout(refreshDim, 260);
    setTimeout(refreshDim, 520);
  }

  private toggleFullScreen(): void {
    const next: boolean = !this.detailFullScreen;
    if (next) {
      this.detailFullScreen = true;
      this.showCtrl = true;
      this.ctrlLocked = false;
      this.cardOpening = false;
      this.cardX = 0;
      this.cardY = 0;
      this.cardW = this.winW;
      this.cardH = this.screenH;
      this.cardR = 0;
      this.applyFsWindow(true);
    } else {
      this.detailFullScreen = false;
      this.showDmSettings = false;
      this.showFsSpeedMenu = false;
      this.ctrlLocked = false;
      this.applyFsWindow(false);
      this.cardX = 0;
      this.cardY = 0;
      this.cardW = this.winW;
      this.cardH = this.screenH;
      this.cardR = 0;
      this.maskAlpha = 1;
      this.cardBgAlpha = 1;
    }
    this.scheduleHideCtrl();
  }

  private toast(msg: string): void {
    try {
      promptAction.showToast({ message: msg, duration: 1800 });
    } catch (e) {
      // 忽略
    }
  }

  private coverUrl(): string {
    if (this.detail.backdropUrl.length > 0) {
      return this.detail.backdropUrl;
    }
    if (this.detail.carouselUrl.length > 0) {
      return this.detail.carouselUrl;
    }
    return this.detail.posterUrl;
  }

  // ==================== UI 构建 ====================
  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 底层轻遮罩：仅 16% 轻压暗，底层首页/片单海报与文字始终清晰可见
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(Theme.BG)
        .opacity(this.cardOpening ? 0.42 : this.maskAlpha)
        .hitTestBehavior(HitTestMode.None)

      // 详情卡片本体：cardExpandT 单一进度纯函数驱动外框，渲染管线插值无跳帧
      Stack({ alignContent: Alignment.TopStart }) {
      // 独立底色层：封面铺满起点，随展开渐显详情深色底
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(Theme.BG)
        .opacity(this.cardOpening ? 1 : this.cardBgAlpha)
        .hitTestBehavior(HitTestMode.None)
      Column() {
        if (this.tabletLayout()) {
          // 平板横屏详情页：主内容区（播放器 + 剧集信息/选集/猜你喜欢） + 右侧评论侧栏（键盘弹出时整体收缩到键盘上方）
          Row() {
            Column() {
              Blank().height(this.topPad)
              this.playerBox()
              this.detailBody()
            }
            .layoutWeight(1)
            .height('100%')
            this.tabletSidePanel()
          }
          .width('100%')
          .height('100%')
          .alignItems(VerticalAlign.Top)
        } else {
          // 非全屏时状态栏避让（卡片伸缩时按卡片高度比例插值，小卡片时顶部即画面）
          if (!this.detailFullScreen) {
            Blank().height(this.cardOpening ? Math.round(this.topPad * this.cardExpandT) : this.topPad)
          }

          // ===== 顶部原生播放器框（Hero 放大展开动画载体） =====
          this.playerBox()

          // ===== 下方详情内容（非全屏显示） =====
          if (!this.detailFullScreen) {
            this.detailBody()
          }
        }
      }
      .width(this.cardOpening ? this.winW : '100%')
      .height(this.cardOpening ? this.screenH : '100%')
      .backgroundColor(Color.Transparent)
      }
      .position({
        x: this.detailFullScreen ? 0 : this.cardX,
        y: this.detailFullScreen ? 0 : this.cardY
      })
      .width(this.detailFullScreen ? '100%' : this.cardW)
      .height(this.detailFullScreen ? '100%' : this.cardH)
      .borderRadius(this.detailFullScreen ? 0 : this.cardR)
      .clip(true)
      .backgroundColor(Color.Transparent)
      // 转场期间卡片浮起投影（华为视频式「卡片被拿起」观感），静止全屏时去掉阴影
      .shadow(this.cardOpening ? { radius: 30, color: '#99000000', offsetX: 0, offsetY: 16 } : { radius: 0, color: '#00000000', offsetX: 0, offsetY: 0 })

      // 换源面板由根 Stack 末尾统一挂载（全屏宽度）

      // 海报飞行层（仅首页顶部大轮播 fly 模式显示，从源轮播矩形飞到顶部播放器位置）
      if (this.flyLayerVisible) {
        Image(this.flyCover)
          .position({ x: this.flyX, y: this.flyY })
          .width(this.flyW)
          .height(this.flyH)
          .borderRadius(this.flyR)
          .objectFit(ImageFit.Cover)
          .clip(true)
          .backgroundColor(Theme.CARD)
          .zIndex(60)
      }

      // ===== 详情页二级功能弹层（统一华为视频面板风格 + 右上沉浸光感关闭圆钮，全屏根节点挂载） =====
      if (!this.cardOpening) {
        this.sourceSheet()
        this.introSheet()
        this.commentSheet()
        this.epSheet()
        this.feedbackSheet()
        this.downloadSheet()
        this.playerSettingsSheet()
        this.dmSettingsPanel()
        this.favSheet()
        if (this.showCreatePl) {
          CreatePlaylistDialog({
            onClose: (): void => { this.showCreatePl = false; },
            onCreated: (p: PlaylistSummary): void => { this.onFavPlaylistCreated(p); }
          })
        }
      }
      if (this.detailFullScreen && this.showFsSpeedMenu && !this.cardOpening) {
        // 空白处点击关闭倍速菜单
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(Color.Transparent)
          .zIndex(84)
          .onClick((): void => {
            this.showFsSpeedMenu = false;
          })
        Column({ space: 6 }) {
          ForEach([0.75, 1, 1.25, 1.5, 2, 3], (sp: number) => {
            Text(sp.toString() + 'x')
              .fontSize(14)
              .fontColor(Math.abs(this.speedMult - sp) < 0.01 ? Theme.ACCENT : '#FFFFFF')
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding({ top: 10, bottom: 10 })
              .onClick((): void => {
                this.showFsSpeedMenu = false;
                this.cycleSpeedValue(sp);
              })
          }, (sp: number) => sp.toString())
        }
        .width(120)
        .padding({ top: 6, bottom: 6 })
        .position({ x: this.winW - 210, y: this.screenH - 310 })
        .backgroundColor('#D9141E26')
        .borderRadius(14)
        .border({ width: 0.8, color: '#2A3A45' })
        .zIndex(85)
      }
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_o: Area, n: Area): void => {
      const w: number = Router.toVp(n.width);
      const h: number = Router.toVp(n.height);
      if (w > 100 && Math.abs(w - this.winW) > 2) {
        this.winW = w;
      }
      if (h > 100 && Math.abs(h - this.screenH) > 2) {
        this.screenH = h;
      }
    })
  }

  // ==================== 新增交互逻辑 ====================
  private curVariantToken(): string {
    // 官方评论/反馈接口的 variant_id 为影片变体 ID（av_...），不是单集播放 token
    if (this.detail.id.length > 0 && this.detail.id.indexOf('av_') === 0) {
      return this.detail.id;
    }
    if (this.routeId.length > 0 && this.routeId.indexOf('av_') === 0) {
      return this.routeId;
    }
    if (this.detail.id.length > 0) {
      return this.detail.id;
    }
    return this.routeId;
  }

  private closeAllSheets(): void {
    this.showIntroPanel = false;
    this.showCommentPanel = false;
    this.showEpPanel = false;
    this.showFeedbackPanel = false;
    this.showDownloadPanel = false;
    this.showPlayerSettings = false;
    this.showFavPanel = false;
    this.showCreatePl = false;
    this.showLines = false;
    this.cmStickerOpen = false;
  }

  private favItem(): SimpleItem {
    return {
      id: this.routeId.length > 0 ? this.routeId : this.detail.id,
      title: this.detail.title,
      posterUrl: this.detail.posterUrl,
      sub: detailMeta(this.detail),
      badge: '',
      kindLabel: this.detail.kindLabel
    };
  }

  private toggleFav(): void {
    FavoriteStore.toggle(this.favItem())
      .then((saved: boolean): void => {
        this.fav = saved;
        this.toast(saved ? '已加入收藏' : '已取消收藏');
      })
      .catch((): void => {
        this.toast('收藏操作失败，请稍后重试');
      });
  }

  // 播放页「收藏」入口：打开与简介/选集同款二级面板（我的收藏 + 我创建的片单 + 底部新建片单）
  private openFavPanel(): void {
    this.showFavPanel = true;
    this.favLoginTick = AppStorage.get<number>('accLoginTick') ?? 0;
    this.reloadFavPlaylists();
  }

  private reloadFavPlaylists(): void {
    const authed: boolean = this.accAuthed;
    if (!authed) {
      this.favMyPlaylists = [];
      this.favMembers = {};
      this.favPlLoading = false;
      this.favPlErr = '';
      return;
    }
    this.favPlLoading = true;
    this.favPlErr = '';
    const vid: string = this.curVariantToken();
    AccountApi.getMyPlaylists(false)
      .then((list: PlaylistSummary[]): void => {
        this.favMyPlaylists = list;
        const ids: string[] = [];
        for (let i = 0; i < list.length; i++) {
          ids.push(list[i].id);
        }
        AccountApi.checkPlaylistMemberships(ids, vid)
          .then((m: Record<string, boolean>): void => {
            this.favMembers = m;
            this.favPlLoading = false;
          })
          .catch((): void => {
            this.favPlLoading = false;
          });
      })
      .catch((e: Object): void => {
        this.favPlLoading = false;
        const msg: string = e instanceof Error ? e.message : '';
        this.favPlErr = msg.indexOf('401') >= 0 ? '登录状态已失效，请重新登录' : (msg.length > 0 ? msg : '片单加载失败，请稍后重试');
      });
  }

  private favToggleCollection(): void {
    FavoriteStore.toggle(this.favItem())
      .then((saved: boolean): void => {
        this.fav = saved;
        this.toast(saved ? '已加入我的收藏' : '已取消收藏');
      })
      .catch((): void => {
        this.toast('收藏操作失败，请稍后重试');
      });
  }

  private addItemToPlaylist(p: PlaylistSummary): void {
    if (p.id.length === 0 || this.favAddingId.length > 0) {
      return;
    }
    if (this.favMembers[p.id] === true) {
      this.toast('已在片单「' + p.title + '」中');
      return;
    }
    const authed: boolean = this.accAuthed;
    if (!authed) {
      this.toast('请先登录后再加入自定义片单');
      return;
    }
    const vid: string = this.curVariantToken();
    if (vid.length === 0) {
      this.toast('当前影片暂不支持加入片单');
      return;
    }
    this.favAddingId = p.id;
    AccountApi.addPlaylistItem(p.id, vid)
      .then((): void => {
        this.favAddingId = '';
        const next: Record<string, boolean> = {};
        const keys: string[] = Object.keys(this.favMembers);
        for (let i = 0; i < keys.length; i++) {
          next[keys[i]] = this.favMembers[keys[i]];
        }
        next[p.id] = true;
        this.favMembers = next;
        this.toast('已加入片单「' + p.title + '」');
      })
      .catch((e: Object): void => {
        this.favAddingId = '';
        const msg: string = e instanceof Error ? e.message : '';
        if (msg.indexOf('401') >= 0 || msg.indexOf('403') >= 0) {
          this.toast('请先登录官方账号后再加入片单');
        } else {
          this.toast(msg.length > 0 ? ('加入失败：' + msg) : '加入片单失败，请稍后重试');
        }
      });
  }

  private onFavPlaylistCreated(p: PlaylistSummary): void {
    this.showCreatePl = false;
    const vid: string = this.curVariantToken();
    this.reloadFavPlaylists();
    if (p.id.length === 0) {
      return;
    }
    AccountApi.addPlaylistItem(p.id, vid)
      .then((): void => {
        const next: Record<string, boolean> = {};
        const keys: string[] = Object.keys(this.favMembers);
        for (let i = 0; i < keys.length; i++) {
          next[keys[i]] = this.favMembers[keys[i]];
        }
        next[p.id] = true;
        this.favMembers = next;
        this.toast('已创建片单「' + p.title + '」并加入本片');
      })
      .catch((): void => {
        this.toast('片单已创建，但加入本片失败，可在片单页重试');
      });
  }

  private openCreateFavPlaylist(): void {
    const authed: boolean = this.accAuthed;
    if (!authed) {
      this.toast('请先登录官方账号后再创建片单');
      return;
    }
    this.showCreatePl = true;
  }

  // 鸿蒙系统官方投屏面板（avSession.AVCastPickerHelper.select）
  private startSystemCast(): void {
    try {
      const helper = new avSession.AVCastPickerHelper(getContext(this));
      helper.select({ sessionType: 'video' })
        .then((): void => {
          this.toast('已拉起系统投屏选择面板');
        })
        .catch((): void => {
          this.toast('未找到可投屏设备，请确认电视与本机在同一局域网');
        });
    } catch (e) {
      this.toast('当前环境不支持系统投屏或模拟器无投屏设备');
    }
  }

  // ---------- 评论（官方接口与 120 字/emoji 长度限制） ----------
  private loadComments(): void {
    const vid: string = this.curVariantToken();
    if (vid.length === 0) {
      return;
    }
    this.cmLoading = true;
    this.cmErr = '';
    AccountApi.getVariantComments(vid, 30)
      .then((page: CommentPage): void => {
        this.cmLoading = false;
        let merged: CommentItem[] = page.items;
        if (this.pinnedCm !== null) {
          const pin: CommentItem = this.pinnedCm;
          merged = [pin].concat(page.items.filter((c: CommentItem): boolean =>
            c.id !== pin.id && !(c.author === pin.author && c.body === pin.body)));
        }
        this.cmList = merged;
        this.cmTotal = Math.max(page.total, merged.length);
      })
      .catch((e: Object): void => {
        this.cmLoading = false;
        const msg: string = e instanceof Error ? e.message : '';
        this.cmErr = (msg.indexOf('Invalid') >= 0 || msg.indexOf('public variant') >= 0) ? '当前线路暂未开放评论互动，可切换其它线路试试' : (msg.length > 0 ? msg : '评论加载失败，请稍后重试');
      });
  }

  private preloadCommentCount(): void {
    const vid: string = this.curVariantToken();
    if (vid.length === 0) {
      return;
    }
    AccountApi.getVariantComments(vid, 5)
      .then((page: CommentPage): void => {
        this.cmTotal = page.total;
      })
      .catch((): void => {});
  }

  private openCommentsPanel(): void {
    this.showCommentPanel = true;
    this.loadComments();
  }

  // 贴纸/emoji 插入：官方贴纸最多 1 个（再次点击其它表情替换当前贴纸而非叠加），总长受 120 UTF-16 码元限制
  private tapStickerEmoji(emo: string): void {
    let base: string = this.cmDraft;
    if (this.lastSticker.length > 0 && base.endsWith(this.lastSticker)) {
      base = base.substring(0, base.length - this.lastSticker.length);
    } else if (this.lastSticker.length > 0 && base.length > 0) {
      // 已有贴纸不在末尾时，先去掉旧贴纸字符，保证全程最多 1 个贴纸表情
      const idx: number = base.indexOf(this.lastSticker);
      if (idx >= 0) {
        base = base.substring(0, idx) + base.substring(idx + this.lastSticker.length);
      }
    }
    if (base.length + emo.length > 120) {
      this.toast('官方限制：评论最多 120 字（单个 emoji 表情约占 2 个字符）');
      return;
    }
    this.cmDraft = base + emo;
    this.lastSticker = emo;
  }

  private onCommentTextChange(v: string): void {
    if (v.length > 120) {
      this.cmDraft = v.substring(0, 120);
      this.toast('已达到 120 字上限');
    } else {
      this.cmDraft = v;
    }
  }

  private startReplyComment(c: CommentItem): void {
    this.cmReplyId = c.id;
    this.cmReplyName = c.author;
  }

  private jumpCommentTime(c: CommentItem): void {
    const sec: number = c.posSec !== undefined ? c.posSec : -1;
    if (sec < 0) {
      return;
    }
    this.sendSeek(sec * 1000);
    this.showCommentPanel = false;
    this.toast('已跳转至 ' + fmtTime(sec * 1000));
  }

  private levelBadgeColor(key: string): string {
    if (key.indexOf('zhuji') === 0) {
      return '#7FE6C8';
    }
    if (key.indexOf('jindan') === 0) {
      return '#F0CC64';
    }
    if (key.indexOf('yuanying') === 0) {
      return '#C6A1FF';
    }
    if (key.indexOf('huashen') === 0) {
      return '#FFA07E';
    }
    return '#8FD4E8';
  }

  private levelBadgeBg(key: string): string {
    if (key.indexOf('zhuji') === 0) {
      return '#1F7FE6C8';
    }
    if (key.indexOf('jindan') === 0) {
      return '#26F0CC64';
    }
    if (key.indexOf('yuanying') === 0) {
      return '#1FC6A1FF';
    }
    if (key.indexOf('huashen') === 0) {
      return '#20FFA07E';
    }
    return '#1F8FD4E8';
  }

  private submitDetailComment(): void {
    const txt: string = this.cmDraft.trim();
    if (txt.length === 0 || this.cmSending) {
      return;
    }
    if (txt.length > 120) {
      this.toast('评论超出 120 字限制');
      return;
    }
    this.cmSending = true;
    AccountApi.postComment(this.curVariantToken(), txt, this.cmReplyId)
      .then((): void => {
        this.cmSending = false;
        this.cmDraft = '';
        this.cmReplyId = '';
        this.cmReplyName = '';
        this.lastSticker = '';
        this.cmStickerOpen = false;
        this.toast('评论发布成功');
        // 自己刚发的评论临时置顶，给出即时可见反馈
        this.pinMyNewComment(txt);
        this.loadComments();
      })
      .catch((e: Object): void => {
        this.cmSending = false;
        const raw: string = e instanceof Error ? e.message : '';
        const code: number = e instanceof ApiException ? (e as ApiException).code : 0;
        const wait: number = e instanceof ApiException ? (e as ApiException).retryAfter : 0;
        if (code === 429 || raw.indexOf('429') >= 0 || raw.indexOf('频繁') >= 0 || raw.indexOf('rate_limit') >= 0 ||
          raw.indexOf('rate') >= 0 || raw.indexOf('Rate') >= 0) {
          if (wait > 0) {
            this.toast(wait >= 60 ? ('评论发送太频繁，请 ' + Math.ceil(wait / 60).toString() + ' 分钟后再试') : ('评论发送太频繁，请 ' + wait.toString() + ' 秒后再试'));
          } else {
            this.toast(raw.length > 0 ? ('评论发送受限：' + raw) : '评论发送太频繁，请稍后再试');
          }
        } else if (code === 401 || code === 403 || raw.indexOf('401') >= 0 || raw.indexOf('403') >= 0 || raw.indexOf('登录') >= 0 || raw.indexOf('unauthor') >= 0) {
          this.toast('需登录官方账号后才能发表评论');
        } else {
          this.toast(raw.length > 0 ? ('发布失败：' + raw) : '发布失败，请先登录官方账号');
        }
      });
  }

  private toggleDetailCommentLike(c: CommentItem): void {
    const nextLiked: boolean = !(c.liked === true);
    const update = (arr: CommentItem[], liked: boolean, delta: number): CommentItem[] => {
      const out: CommentItem[] = [];
      for (let i = 0; i < arr.length; i++) {
        const it: CommentItem = arr[i];
        if (it.id === c.id) {
          it.liked = liked;
          it.likeCount = Math.max(0, it.likeCount + delta);
        }
        out.push(it);
      }
      return out;
    };
    this.cmList = update(this.cmList, nextLiked, nextLiked ? 1 : -1);
    AccountApi.reactComment(c.id, nextLiked).catch((): void => {
      this.cmList = update(this.cmList, !nextLiked, nextLiked ? -1 : 1);
      this.toast('点赞失败，请登录官方账号后重试');
    });
  }

  private goLoginFromDetail(): void {
    this.closeAllSheets();
    AppStorage.setOrCreate<number>('tabIndex', 3);
    Router.backImmediate();
    setTimeout((): void => {
      const cur: number = AppStorage.get<number>('profileLoginTick') ?? 0;
      AppStorage.setOrCreate<number>('profileLoginTick', cur + 1);
    }, 350);
  }

  // ---------- 简介演职人员列表（导演 + 主演/演员） ----------
  private crewItems(): CrewItem[] {
    const out: CrewItem[] = [];
    const bgs: string[] = ['#1E4A55', '#2D415E', '#3B3156', '#4A3540', '#214B3D', '#4A4124'];
    const pushOne = (name: string, role: string): void => {
      const nm: string = name.trim();
      if (nm.length === 0 || out.length >= 20) {
        return;
      }
      let dup: boolean = false;
      for (let k = 0; k < out.length; k++) {
        if (out[k].name === nm) { dup = true; }
      }
      if (dup) { return; }
      let h: number = 0;
      for (let j = 0; j < nm.length; j++) { h = (h * 31 + nm.charCodeAt(j)) % 997; }
      out.push({
        key: role + '_' + nm,
        name: nm,
        role: role,
        ch: nm.substring(0, 1),
        bg: bgs[h % bgs.length]
      });
    };
    for (let i = 0; i < this.detail.directors.length; i++) {
      pushOne(this.detail.directors[i], '导演');
    }
    for (let i = 0; i < this.detail.actors.length; i++) {
      pushOne(this.detail.actors[i], i < 3 ? '主演' : '演员');
    }
    return out;
  }

  private genreLine(): string {
    const parts: string[] = [];
    if (this.detail.genres.length > 0) {
      for (let i = 0; i < this.detail.genres.length && i < 3; i++) { parts.push(this.detail.genres[i]); }
    } else {
      parts.push(this.detail.kindLabel.length > 0 ? this.detail.kindLabel : '影视');
    }
    if (this.detail.year > 0) { parts.push(String(this.detail.year)); }
    if (this.detail.area.length > 0) { parts.push(this.detail.area); }
    return parts.join(' · ');
  }

  // ---------- 反馈（官方 6 预设 + POST /v1/reports/batch） ----------
  private submitFeedback(): void {
    if (this.fbSubmitting) {
      return;
    }
    this.fbSubmitting = true;
    AccountApi.submitPlaybackFeedback(this.curVariantToken(), this.detail.title, this.fbIssueType, this.fbText)
      .then((): void => {
        this.fbSubmitting = false;
        this.showFeedbackPanel = false;
        this.fbText = '';
        this.toast('已反馈，感谢你的意见！');
      })
      .catch((e: Object): void => {
        this.fbSubmitting = false;
        const raw: string = e instanceof Error ? e.message : '';
        this.toast(raw.length > 0 ? ('反馈提交失败：' + raw) : '反馈提交失败，请稍后重试');
      });
  }

  // ---------- 缓存下载：真实下载 / 取消 / 离线播放 / 复制地址 ----------
  onDlTick(): void {
    this.refreshDl();
  }

  private currentVideoId(): string {
    return this.detail.id.length > 0 ? this.detail.id : this.routeId;
  }

  private epTitleOf(i: number): string {
    const eps: Episode[] = this.mainEps();
    if (i >= 0 && i < eps.length && eps[i].title.length > 0) {
      return eps[i].title;
    }
    return '第' + String(i + 1) + '集';
  }

  private curEpLabel(): string {
    const eps: Episode[] = this.mainEps();
    if (eps.length > this.epIdx && eps[this.epIdx].title.length > 0) {
      return eps[this.epIdx].title;
    }
    if (this.curSession !== null && this.curSession.epName.length > 0) {
      return this.curSession.epName;
    }
    return '正片';
  }

  private refreshDl(): void {
    const vid: string = this.currentVideoId();
    const out: DownloadTask[] = vid.length > 0 ? DownloadStore.listForVideo(vid) : [];
    this.dlTasks = out.slice();
    const eps: Episode[] = this.mainEps();
    const stArr: string[] = [];
    const pcArr: number[] = [];
    for (let i = 0; i < eps.length; i++) {
      const t: DownloadTask | null = DownloadStore.find(vid, this.epTitleOf(i));
      if (t === null) {
        stArr.push('');
        pcArr.push(0);
      } else {
        stArr.push(t.status);
        pcArr.push(t.status === 'downloading' ? this.dlPercent(t) : (t.status === 'done' ? 100 : 0));
      }
    }
    this.dlEpStatuses = stArr;
    this.dlEpPcts = pcArr;
    const labels: string[] = [];
    for (let i = 0; i < this.sessionLineList.length; i++) {
      const lb: string = this.sessionLineList[i].label;
      if (lb.length > 0 && labels.indexOf(lb) < 0) {
        labels.push(lb);
      }
    }
    this.dlLineLabels = labels;
    if (this.dlLineLabel.length > 0 && labels.indexOf(this.dlLineLabel) < 0) {
      this.dlLineLabel = '';
    }
    if (this.dlEpSel.length > 0) {
      const kept: number[] = [];
      for (let i = 0; i < this.dlEpSel.length; i++) {
        if (this.dlEpSel[i] < eps.length) {
          kept.push(this.dlEpSel[i]);
        }
      }
      if (kept.length !== this.dlEpSel.length) {
        this.dlEpSel = kept;
      }
    }
    this.syncCurDl();
  }

  private toggleEpSel(i: number): void {
    const st: string = i < this.dlEpStatuses.length ? this.dlEpStatuses[i] : '';
    if (st === 'done') {
      this.toast('该集已缓存，可直接离线播放');
      return;
    }
    if (st === 'downloading' || st === 'queued') {
      this.toast('该集正在缓存中');
      return;
    }
    const cur: number[] = this.dlEpSel.slice();
    const p: number = cur.indexOf(i);
    if (p >= 0) {
      cur.splice(p, 1);
    } else {
      cur.push(i);
    }
    cur.sort((a: number, b: number): number => a - b);
    this.dlEpSel = cur;
  }

  private selectAllPending(): void {
    const sel: number[] = [];
    for (let i = 0; i < this.dlEpStatuses.length; i++) {
      const st: string = this.dlEpStatuses[i];
      if (st !== 'done' && st !== 'downloading' && st !== 'queued') {
        sel.push(i);
      }
    }
    this.dlEpSel = sel;
  }

  // 批量缓存：逐集解析线路后加入下载队列（并发上限 2，其余排队）
  private async startBatch(indices: number[]): Promise<void> {
    if (this.dlBusy || indices.length === 0) {
      return;
    }
    const eps: Episode[] = this.mainEps();
    if (eps.length === 0) {
      this.startDownload();
      return;
    }
    const vid: string = this.currentVideoId();
    const title: string = this.detail.title;
    const cover: string = this.coverUrl();
    const wantLabel: string = this.dlLineLabel;
    try {
      await DownloadStore.ensurePermission(getContext(this) as common.UIAbilityContext);
    } catch (e) {
      // 未授权时 DownloadStore 自动退回沙箱目录
    }
    this.dlBusy = true;
    let added: number = 0;
    let skipped: number = 0;
    let failed: number = 0;
    for (let k = 0; k < indices.length; k++) {
      const idx: number = indices[k];
      if (idx < 0 || idx >= eps.length) {
        continue;
      }
      const epT: string = this.epTitleOf(idx);
      const exist: DownloadTask | null = DownloadStore.find(vid, epT);
      if (exist !== null && (exist.status === 'done' || exist.status === 'downloading' || exist.status === 'queued')) {
        skipped++;
        continue;
      }
      this.dlBatchText = '正在加入缓存队列 ' + String(k + 1) + '/' + String(indices.length) + '…';
      try {
        let done: boolean = false;
        if (idx === this.epIdx && wantLabel.length === 0 && this.playUrl.length > 0 && !this.playIsLocal) {
          DownloadStore.start({
            videoId: vid,
            title: title,
            cover: cover,
            epLabel: epT,
            lineLabel: this.lineLabel.length > 0 ? this.lineLabel : '当前线路',
            url: this.playUrl,
            kind: this.playKind
          });
          done = true;
        }
        if (!done) {
          const s: PlaybackSession = await PlaybackApi.resolveSession(eps[idx].token);
          let rl: ResolvedLine = { label: '', url: '', kind: '' };
          if (wantLabel.length > 0) {
            let target: PlayLine | null = null;
            for (let j = 0; j < s.lines.length; j++) {
              if (s.lines[j].label === wantLabel) {
                target = s.lines[j];
                break;
              }
            }
            if (target === null && s.lines.length > 0) {
              target = s.lines[0];
            }
            if (target === null) {
              throw new Error('no line');
            }
            rl = await PlaybackApi.resolveLine(target);
          } else {
            rl = await PlaybackApi.resolveAuto(s, SettingsStore.preferredLineId());
          }
          if (rl.url.length > 0) {
            DownloadStore.start({
              videoId: vid,
              title: title,
              cover: cover,
              epLabel: epT,
              lineLabel: rl.label.length > 0 ? rl.label : '默认线路',
              url: rl.url,
              kind: rl.kind
            });
            added++;
          } else {
            failed++;
          }
        } else {
          added++;
        }
      } catch (e) {
        failed++;
      }
      this.refreshDl();
    }
    this.dlBusy = false;
    this.dlBatchText = '';
    this.dlEpSel = [];
    this.refreshDl();
    let msg: string = added > 0 ? ('已加入缓存队列 ' + added.toString() + ' 集') : '没有新增可缓存的剧集';
    if (skipped > 0) {
      msg += '，跳过已缓存/进行中 ' + skipped.toString() + ' 集';
    }
    if (failed > 0) {
      msg += '，' + failed.toString() + ' 集线路解析失败';
    }
    this.toast(msg);
  }

  private curDlTask(): DownloadTask | null {
    return DownloadStore.find(this.currentVideoId(), this.curEpLabel());
  }

  private async startDownload(): Promise<void> {
    if (this.playUrl.length === 0) {
      this.toast('当前线路还在解析，请稍候再试');
      return;
    }
    if (this.playIsLocal || this.playUrl.indexOf('file://') === 0) {
      this.toast('当前已在播放离线缓存');
      return;
    }
    try {
      await DownloadStore.ensurePermission(getContext(this) as common.UIAbilityContext);
    } catch (e) {
      // 未授权时 DownloadStore 自动退回沙箱目录
    }
    const t: DownloadTask | null = DownloadStore.start({
      videoId: this.currentVideoId(),
      title: this.detail.title,
      cover: this.coverUrl(),
      epLabel: this.curEpLabel(),
      lineLabel: this.lineLabel.length > 0 ? this.lineLabel : '默认线路',
      url: this.playUrl,
      kind: this.playKind
    });
    if (t === null) {
      this.toast('无法创建下载任务');
      return;
    }
    this.refreshDl();
    this.toast('已开始缓存「' + this.curEpLabel() + '」，可在此查看进度');
  }

  private dlEpLabel(t: DownloadTask): string {
    return t.epLabel.length > 0 ? t.epLabel : '正片';
  }

  // 离线播放已缓存文件（mp4 或本地 m3u8），直接复用顶部原生播放器
  private playDownloaded(t: DownloadTask): void {
    if (!DownloadStore.exists(t.filePath)) {
      this.toast('缓存文件已不存在');
      DownloadStore.remove(t.id);
      this.refreshDl();
      return;
    }
    const src: string = t.filePath;
    this.showDownloadPanel = false;
    this.reqSeq++;
    this.clearTryTimer();
    this.resolving = false;
    this.playerMsg = '';
    this.playErrorDetail = '';
    this.videoStarted = false;
    this.curMs = 0;
    this.durMs = 0;
    this.playKind = 'local';
    this.playIsLocal = true;
    this.playUrl = src;
    this.lineLabel = '离线缓存';
    this.playing = true;
    this.lineStarted = true;
    this.toast('正在播放离线缓存：' + this.dlEpLabel(t));
  }

  private copyDownloadUrl(): void {
    const url: string = this.playUrl.length > 0 ? this.playUrl : ('https://souju.ai/detail/' + this.detail.id);
    try {
      const pb = pasteboard.getSystemPasteboard();
      pb.setDataSync(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, url));
      this.toast('下载地址已复制');
    } catch (e) {
      this.toast('复制失败，请稍后重试');
    }
  }

  private fmtDlSize(bytes: number): string {
    if (bytes >= 1024 * 1024 * 1024) {
      return (bytes / (1024 * 1024 * 1024)).toFixed(2) + ' GB';
    }
    if (bytes >= 1024 * 1024) {
      return (bytes / (1024 * 1024)).toFixed(1) + ' MB';
    }
    return Math.max(0, Math.round(bytes / 1024)).toString() + ' KB';
  }

  private dlStatusText(t: DownloadTask): string {
    if (t.status === 'done') {
      return '已缓存 · ' + this.fmtDlSize(t.bytes);
    }
    if (t.status === 'queued') {
      return '排队等待中' + (t.lineLabel.length > 0 ? ' · ' + t.lineLabel : '');
    }
    if (t.status === 'failed') {
      return t.error.length > 0 ? t.error : '下载失败';
    }
    if (t.total > 0) {
      return this.fmtDlSize(t.bytes) + ' / ' + this.fmtDlSize(t.total) +
        (t.speed > 0 ? ' · ' + this.fmtDlSize(t.speed) + '/s' : '');
    }
    return this.fmtDlSize(t.bytes) + (t.speed > 0 ? ' · ' + this.fmtDlSize(t.speed) + '/s' : '');
  }

  private dlPercent(t: DownloadTask): number {
    if (t.total <= 0) {
      return 0;
    }
    return Math.min(100, Math.round(t.bytes * 100 / t.total));
  }

  // ---------- 四点面板：播放倍速 / 画面比例 / 定时关闭 / 画质增强 / 弹幕 ----------
  private cycleSpeedValue(v: number): void {
    this.speedMult = v;
    this.scheduleHideCtrl();
  }

  private setLongPressSpeed(v: number): void {
    this.longPressSpeed = v;
    SettingsStore.setLongPressSpeed(v);
  }

  // ===== 播放器手势 =====
  private ensureWinRef(): void {
    if (this.winRef !== null) {
      return;
    }
    try {
      window.getLastWindow(getContext(this)).then((win: window.Window): void => {
        this.winRef = win;
        if (!this.brightInit) {
          this.brightInit = true;
          try {
            const props = win.getWindowProperties();
            if (props.brightness >= 0 && props.brightness <= 1) {
              this.screenBright = props.brightness;
            }
          } catch (e) {
            // 忽略
          }
        }
      }).catch((): void => {});
    } catch (e) {
      // 忽略
    }
  }

  private setScreenBrightness(v: number): void {
    this.screenBright = Math.max(0.02, Math.min(1, v));
    this.ensureWinRef();
    if (this.winRef !== null) {
      try {
        this.winRef.setWindowBrightness(this.screenBright).catch((): void => {});
      } catch (e) {
        // 忽略
      }
    }
  }

  private restoreBrightness(): void {
    if (this.winRef !== null) {
      try {
        this.winRef.setWindowBrightness(-1).catch((): void => {});
      } catch (e) {
        // 忽略
      }
    }
    this.screenBright = 0.5;
    this.brightInit = false;
  }

  private clearHudSoon(ms: number): void {
    if (this.hudTimer >= 0) {
      clearTimeout(this.hudTimer);
      this.hudTimer = -1;
    }
    this.hudTimer = setTimeout((): void => {
      this.hudMode = '';
      this.hudTimer = -1;
    }, ms);
  }

  private flashCenter(icon: string): void {
    if (this.flashTimer >= 0) {
      clearTimeout(this.flashTimer);
    }
    this.flashIcon = icon;
    this.flashTimer = setTimeout((): void => {
      this.flashIcon = '';
      this.flashTimer = -1;
    }, 620);
  }

  private onSingleTap(): void {
    if (this.ctrlLocked) {
      return;
    }
    this.toggleCtrl();
  }

  private onDoubleTap(): void {
    if (this.playUrl.length === 0 || this.ctrlLocked) {
      return;
    }
    this.playing = !this.playing;
    this.flashCenter(this.playing ? 'pause' : 'play');
    this.scheduleHideCtrl();
  }

  private onLongPressStart(): void {
    if (this.playUrl.length === 0 || this.ctrlLocked) {
      return;
    }
    this.lpHolding = true;
    this.lpSavedSpeed = this.speedMult;
    this.longPressSpeed = SettingsStore.longPressSpeed();
    this.speedMult = this.longPressSpeed;
    if (this.hudTimer >= 0) {
      clearTimeout(this.hudTimer);
      this.hudTimer = -1;
    }
    this.hudMode = 'speed';
    this.hudTime = this.longPressSpeed.toString() + 'X 快进中';
  }

  private onLongPressEnd(): void {
    if (!this.lpHolding) {
      return;
    }
    this.lpHolding = false;
    this.speedMult = this.lpSavedSpeed;
    this.clearHudSoon(280);
  }

  private onPanStart(_e: GestureEvent): void {
    this.gPanMode = '';
  }

  private onPanUpdate(e: GestureEvent): void {
    if (this.playUrl.length === 0 || this.ctrlLocked) {
      return;
    }
    const dx: number = e.offsetX;
    const dy: number = e.offsetY;
    if (this.gPanMode.length === 0) {
      if (Math.abs(dx) < 10 && Math.abs(dy) < 10) {
        return;
      }
      if (Math.abs(dx) >= Math.abs(dy)) {
        if (this.durMs <= 0) {
          this.gPanMode = 'ignore';
          return;
        }
        this.gPanMode = 'seek';
        this.gPanStartMs = Math.min(this.curMs, this.durMs);
        this.gPanTargetMs = this.gPanStartMs;
        this.hudMode = 'seek';
        this.hudTime = fmtPlayTime(this.gPanStartMs) + '/' + fmtPlayTime(this.durMs);
        this.hudProgress = this.durMs > 0 ? this.gPanStartMs / this.durMs : 0;
      } else {
        if (!this.detailFullScreen) {
          this.gPanMode = 'ignore';
          return;
        }
        let lx: number = this.gPanW / 2;
        if (e.fingerList !== undefined && e.fingerList.length > 0) {
          lx = e.fingerList[0].localX;
        }
        if (lx >= this.gPanW / 2) {
          this.gPanMode = 'volume';
          this.gPanStartVal = this.volume;
          this.hudMode = 'volume';
          this.hudPct = Math.round(this.volume * 100);
          this.hudProgress = this.volume;
        } else {
          this.gPanMode = 'brightness';
          this.ensureWinRef();
          this.gPanStartVal = this.screenBright;
          this.hudMode = 'brightness';
          this.hudPct = Math.round(this.screenBright * 100);
          this.hudProgress = this.screenBright;
        }
      }
      if (this.hideTimer >= 0) {
        clearTimeout(this.hideTimer);
        this.hideTimer = -1;
      }
      if (this.hudTimer >= 0) {
        clearTimeout(this.hudTimer);
        this.hudTimer = -1;
      }
    }
    const spanPx: number = Math.max(120, this.gPanH * 0.72);
    if (this.gPanMode === 'seek') {
      const spanMs: number = Math.max(30000, Math.min(this.durMs * 0.4, 600000));
      const delta: number = dx / Math.max(180, this.gPanW) * spanMs;
      const target: number = Math.max(0, Math.min(this.durMs, this.gPanStartMs + delta));
      this.gPanTargetMs = target;
      this.hudTime = fmtPlayTime(target) + '/' + fmtPlayTime(this.durMs);
      this.hudProgress = this.durMs > 0 ? target / this.durMs : 0;
    } else if (this.gPanMode === 'volume') {
      const nv: number = Math.max(0, Math.min(1, this.gPanStartVal - dy / spanPx));
      this.volume = nv;
      this.hudPct = Math.round(nv * 100);
      this.hudProgress = nv;
    } else if (this.gPanMode === 'brightness') {
      const nv: number = Math.max(0.02, Math.min(1, this.gPanStartVal - dy / spanPx));
      this.setScreenBrightness(nv);
      this.hudPct = Math.round(nv * 100);
      this.hudProgress = nv;
    }
  }

  private onPanEnd(_e: GestureEvent): void {
    const mode: string = this.gPanMode;
    this.gPanMode = '';
    if (mode === 'seek') {
      this.sendSeek(this.gPanTargetMs);
      this.clearHudSoon(520);
    } else if (mode === 'volume' || mode === 'brightness') {
      this.clearHudSoon(760);
    }
    if (!this.ctrlLocked) {
      this.scheduleHideCtrl();
    }
  }

  private onPanCancel(): void {
    this.gPanMode = '';
    this.clearHudSoon(200);
  }

  private setRatioMode(mode: string): void {
    this.ratioMode = mode;
    if (mode === 'fill') {
      this.toast('画面已填满');
    } else if (mode === 'stretch') {
      this.toast('画面已拉伸');
    } else {
      this.toast('画面已适应');
    }
  }

  private toggleSkipIntro(v: boolean): void {
    this.skipIntroOn = v;
    SettingsStore.setSkipIntro(v);
    this.toast(v ? '已开启跳过片头' : '已关闭跳过片头');
  }

  private toggleSkipOutro(v: boolean): void {
    this.skipOutroOn = v;
    SettingsStore.setSkipOutro(v);
    this.toast(v ? '已开启跳过片尾' : '已关闭跳过片尾');
  }

  private setSleepTimer(min: number): void {
    this.sleepTimerMin = min;
    if (this.sleepCheckTimer >= 0) {
      clearInterval(this.sleepCheckTimer);
      this.sleepCheckTimer = -1;
    }
    if (min > 0) {
      this.sleepDeadline = Date.now() + min * 60000;
      this.sleepCheckTimer = setInterval((): void => {
        if (this.sleepTimerMin > 0 && Date.now() >= this.sleepDeadline) {
          this.playing = false;
          this.sleepTimerMin = 0;
          if (this.sleepCheckTimer >= 0) {
            clearInterval(this.sleepCheckTimer);
            this.sleepCheckTimer = -1;
          }
          this.toast('定时关闭已暂停播放');
        }
      }, 5000);
      this.toast(min + ' 分钟后关闭播放');
    } else {
      this.sleepDeadline = 0;
      this.toast('已取消定时关闭');
    }
  }

  private setAiEnhance(on: boolean): void {
    this.aiEnhanceOn = on;
    this.toast(on ? 'AI 画质增强已开启' : '已关闭 AI 画质增强');
  }

  private setDanmakuEnabled(on: boolean): void {
    this.danmakuOn = on;
    if (on) {
      this.toast('弹幕已开启');
      if (this.dmText.length === 0) {
        this.emitDanmaku('前方高能，名场面来了 💛');
      }
    } else {
      this.dmText = '';
      this.toast('弹幕已关闭');
    }
  }

  private emitDanmaku(text: string): void {
    if (!this.danmakuOn) {
      this.toast('请先开启弹幕');
      return;
    }
    if (this.dmTimer >= 0) {
      clearTimeout(this.dmTimer);
      this.dmTimer = -1;
    }
    this.dmText = text;
    this.dmX = this.winW - 20;
    this.dmY = 52 + (Math.floor(Math.random() * 3) * 28);
    const durMap: Record<string, number> = { '较慢': 11000, '标准': 8000, '较快': 6200, '快速': 4800, '极快': 3600 };
    const dur: number = durMap[this.danmakuSpeed] !== undefined ? durMap[this.danmakuSpeed] : 8000;
    setTimeout((): void => {
      this.getUIContext().animateTo({ duration: dur, curve: Curve.Linear }, (): void => {
        this.dmX = -320;
      });
    }, 30);
    this.dmTimer = setTimeout((): void => {
      this.dmText = '';
      this.dmTimer = -1;
    }, dur + 80);
  }

  private sendDanmakuFromPanel(): void {
    const txt: string = this.danmakuDraft.trim();
    if (txt.length === 0) {
      this.toast('请输入弹幕内容');
      return;
    }
    if (txt.length > 40) {
      this.toast('弹幕最多 40 字');
      return;
    }
    this.emitDanmaku(txt);
    this.danmakuDraft = '';
    this.toast('弹幕已发送');
  }

  // ---------- 猜你喜欢（官方 /v1/recommendations/similar） ----------
  private loadSimilarCards(d: CatalogDetail): void {
    this.simSeq++;
    const seq: number = this.simSeq;
    const workId: string = d.workId.length > 0 ? d.workId : (this.routeId.startsWith('aw_') ? this.routeId : '');
    const mapArr = (raw: Record<string, string>[]): SimCard[] => {
      const out: SimCard[] = [];
      for (let i = 0; i < raw.length; i++) {
        const r: Record<string, string> = raw[i];
        out.push({
          id: r['id'] ?? '',
          workId: r['workId'] ?? '',
          title: r['title'] ?? '',
          posterUrl: r['posterUrl'] ?? '',
          kind: r['kind'] ?? '',
          kindLabel: r['kindLabel'] ?? kindTextOf(r['kind'] ?? '')
        });
      }
      return out;
    };

    if (workId.length > 0) {
      AccountApi.getSimilarCards(workId, 'co_watch', 30)
        .then((raw: Record<string, string>[]): void => {
          if (seq !== this.simSeq) { return; }
          const cards: SimCard[] = mapArr(raw);
          this.simCacheCo = cards;
          if (this.simMethod === 'co_watch') { this.simList = cards; }
          if (cards.length === 0) { this.fillSimFallback(); }
        })
        .catch((): void => {
          if (seq !== this.simSeq) { return; }
          this.fillSimFallback();
        });
      AccountApi.getSimilarCards(workId, 'content_tags', 30)
        .then((raw: Record<string, string>[]): void => {
          if (seq !== this.simSeq) { return; }
          const cards: SimCard[] = mapArr(raw);
          this.simCacheTag = cards;
          if (this.simMethod === 'content_tags') { this.simList = cards; }
        })
        .catch((): void => {});
    } else {
      // detail 未返回 work_id 时直接用 recs（同类型高热）填充双模式
      this.fillSimFallback();
    }
  }

  private fillSimFallback(): void {
    const base: SimCard[] = [];
    for (let i = 0; i < this.recs.length; i++) {
      base.push(simFromVideoCard(this.recs[i]));
    }
    if (this.simCacheCo.length === 0 && base.length > 0) {
      this.simCacheCo = base;
    }
    if (this.simCacheTag.length === 0 && base.length > 0) {
      const rev: SimCard[] = base.slice().reverse();
      this.simCacheTag = rev;
    }
    const cur: SimCard[] = this.simMethod === 'co_watch' ? this.simCacheCo : this.simCacheTag;
    if (cur.length > 0 && this.simList.length === 0) {
      this.simList = cur;
    }
  }

  private switchSimMethod(m: string): void {
    this.simMethod = m;
    this.simKindFilter = 'all';
    const cached: SimCard[] = m === 'co_watch' ? this.simCacheCo : this.simCacheTag;
    if (cached.length > 0) {
      this.simList = cached;
      return;
    }
    const workId: string = this.detail.workId.length > 0 ? this.detail.workId : (this.routeId.startsWith('aw_') ? this.routeId : '');
    if (workId.length > 0) {
      AccountApi.getSimilarCards(workId, m, 30)
        .then((raw: Record<string, string>[]): void => {
          if (this.simMethod !== m) { return; }
          const out: SimCard[] = [];
          for (let i = 0; i < raw.length; i++) {
            const r: Record<string, string> = raw[i];
            out.push({ id: r['id'] ?? '', workId: r['workId'] ?? '', title: r['title'] ?? '', posterUrl: r['posterUrl'] ?? '', kind: r['kind'] ?? '', kindLabel: r['kindLabel'] ?? '' });
          }
          if (m === 'co_watch') { this.simCacheCo = out; } else { this.simCacheTag = out; }
          this.simList = out.length > 0 ? out : this.simList;
        })
        .catch((): void => {
          this.fillSimFallback();
        });
    } else {
      this.fillSimFallback();
      this.simList = this.simMethod === 'co_watch' ? this.simCacheCo : this.simCacheTag;
    }
  }

  private filteredSimList(): SimCard[] {
    if (this.simKindFilter === 'all') {
      return this.simList;
    }
    return this.simList.filter((c: SimCard): boolean => c.kind === this.simKindFilter);
  }

  private simKindOptions(): string[] {
    const kinds: string[] = ['all', 'series', 'anime', 'variety', 'movie'];
    return kinds;
  }

  private simKindLabel(k: string): string {
    if (k === 'all') { return '全部'; }
    return kindTextOf(k);
  }

  // ---------- 继续发现按钮（图 d3dd 同款，官方 prompt 跳 AI 搜剧） ----------
  private continueButtons(): DiscoverBtn[] {
    const out: DiscoverBtn[] = [];
    out.push({
      key: 'similar',
      label: '找类似这部',
      icon: $r('app.media.ic_cam'),
      prompt: '推荐几部跟《' + this.detail.title + '》相似、剧情类型相近的影片',
      similarAction: true
    });
    for (let i = 0; i < this.detail.actors.length && i < 3; i++) {
      const a: string = this.detail.actors[i];
      if (a.length > 0) {
        out.push({
          key: 'actor_' + i,
          label: a + '作品',
          icon: $r('app.media.ic_people'),
          prompt: '推荐演员' + a + '主演或出演的影视作品',
          similarAction: false
        });
      }
    }
    if (this.detail.directors.length > 0 && this.detail.directors[0].length > 0) {
      const dir: string = this.detail.directors[0];
      out.push({
        key: 'director_0',
        label: dir + '导演作品',
        icon: $r('app.media.ic_wand'),
        prompt: '推荐' + dir + '导演执导的影视作品',
        similarAction: false
      });
    }
    out.push({ key: 'hot_cn', label: '国产剧热播', icon: $r('app.media.ic_hot'), prompt: '推荐当前热播的国产电视剧', similarAction: false });
    out.push({ key: 'hot_tv', label: '连续剧热播', icon: $r('app.media.ic_hot'), prompt: '推荐近期好看的连续剧', similarAction: false });
    return out;
  }

  private tapContinueBtn(b: DiscoverBtn): void {
    if (b.similarAction) {
      this.switchSimMethod('content_tags');
      this.toast('已切换到「相似影片」');
      return;
    }
    Router.askAi(b.prompt.length > 0 ? b.prompt : b.label);
    Router.backImmediate();
  }

  private sessionLines(): PlayLine[] {
    return this.sessionLineList;
  }

  private isOfficialLine(l: PlayLine): boolean {
    return l.resolveMode === 'parse' || l.resolveRequired === true;
  }

  private officialLines(): PlayLine[] {
    return this.sessionLineList.filter((l: PlayLine): boolean => this.isOfficialLine(l));
  }

  private normalLines(): PlayLine[] {
    return this.sessionLineList.filter((l: PlayLine): boolean => !this.isOfficialLine(l));
  }

  private lineKindLabel(l: PlayLine): string {
    const k: string = (l.kind || '').toLowerCase();
    if (k.indexOf('resolve') >= 0 || k.indexOf('ticket') >= 0) {
      return '高清线路';
    }
    if (k.indexOf('m3u8') >= 0 || k.indexOf('hls') >= 0) {
      return 'HLS 超清';
    }
    if (k.indexOf('mp4') >= 0) {
      return 'MP4 原画';
    }
    if (k.length === 0 || k.length > 8) {
      return '高清点播';
    }
    return l.kind.toUpperCase();
  }

  // ===== 顶部播放器组件块 =====
  @Builder
  playerBox() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 原生 AVPlayer 常驻
      AvPlayerSurface({
        srcUrl: this.playUrl,
        playing: this.playing,
        fillCrop: this.ratioMode === 'fill',
        stretch: this.ratioMode === 'stretch',
        volume: this.volume,
        speedMult: this.speedMult,
        seekCmd: this.seekCmd,
        onProgress: (cur: number, dur: number): void => {
          this.curMs = cur;
          if (dur > 0) {
            this.durMs = dur;
          }
          this.checkAutoSkip(cur, dur);
        },
        onCompleted: (): void => {
          if (this.autoPlayNext) {
            this.playNext();
          } else {
            this.playing = false;
          }
        },
        onError: (code: number, msg: string): void => {
          if (code === 5400102) {
            return;
          }
          this.playErrorDetail = 'code=' + code.toString() + ' ' + msg;
          this.tryNextCandidate();
        },
        onStateText: (st: string): void => {
          if (st === 'playing') {
            this.lineStarted = true;
            this.clearTryTimer();
            this.videoStarted = true;
            this.resolving = false;
            this.playerMsg = '';
            this.scheduleHideCtrl();
          }
        }
      })
      .contrast(this.aiEnhanceOn ? (this.aiEnhanceLevel === 2 ? 1.16 : 1.08) : 1)
      .saturate(this.aiEnhanceOn ? (this.aiEnhanceLevel === 2 ? 1.22 : 1.12) : 1)
      .brightness(this.aiEnhanceOn ? 1.03 : 1)

      // 封面海报：起播后淡出隐藏
      if (!this.videoStarted) {
        Image(this.coverUrl())
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .backgroundColor('#000000')
      }

      // 点击画面切换控制条（改由 playerBox 根 Stack 统一冒泡接收，避免 Loading/海报层遮挡兄弟点击）
      Row()
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.None)

      // 加载转圈（解析中 / 已拿到地址但首帧未出画面）
      if (this.resolving || (this.playUrl.length > 0 && !this.videoStarted)) {
        Column({ space: 10 }) {
          LoadingProgress()
            .width(36)
            .height(36)
            .color(Theme.ACCENT)
          Text(this.candidateLines.length > 1 && !this.lineStarted
            ? ('正在起播 (' + (this.candidateIdx + 1).toString() + '/' + this.candidateLines.length.toString() + ' 线路)')
            : '正在解析线路…')
            .fontSize(11)
            .fontColor('#B8F4FBFF')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      }

      // 弹幕飘字层
      if (this.danmakuOn && this.dmText.length > 0) {
        Text(this.dmText)
          .fontSize(15)
            .opacity(this.dmOpacityVal / 100)
          .fontWeight(this.danmakuWeight === '加粗' ? FontWeight.Bold : (this.danmakuWeight === '纤细' ? FontWeight.Normal : FontWeight.Medium))
          .fontColor('#FFFFFF')
          .backgroundColor('#55000000')
          .padding({ left: 10, right: 10, top: 3, bottom: 3 })
          .borderRadius(12)
          .position({ x: this.dmX, y: this.dmY })
          .zIndex(4)
      }

      // 锁定播放器状态：仅显示解锁光感圆钮
      if (this.ctrlLocked && this.showCtrl) {
        Column({ space: 8 }) {
          GlassCircleBtn({
            iconRes: $r('app.media.ic_lock_open'),
            btnSize: 44,
            glyphSize: 22,
            onTap: (): void => {
              this.ctrlLocked = false;
              this.toast('已解锁播放器');
              this.scheduleHideCtrl();
            }
          })
          Text('点击解锁')
            .fontSize(11)
            .fontColor('#DDE6F4FBFF')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.End)
        .alignItems(HorizontalAlign.Center)
        .padding({ bottom: 48 })
        .backgroundColor('#33000000')
        .zIndex(6)
      }

      // 全屏 / 非全屏控制层分流
      if (this.showCtrl && !this.ctrlLocked) {
        if (this.detailFullScreen) {
          this.fsControlOverlay()
        } else {
        Column() {
          // 顶部光感圆钮：GlassMaterialBar 官方容器 + 向下渐弱消散的柔和黑渐变阴影（非黑方块）
          Column() {
            GlassMaterialBar({ barHeight: 56, content: (): void => { this.nonfsTopGlassRow(); } })
              .width('100%')
              .height(56)
              .margin({ top: 6 })
          }
          .width('100%')
          .height(88)
          .alignItems(HorizontalAlign.Center)
          .linearGradient({ angle: 180, colors: [['#8C000000', 0.0], ['#40000000', 0.45], ['#00000000', 1.0]] })

          // 底部进度与控制条
          Row({ space: 10 }) {
            Stack({ alignContent: Alignment.Center }) {
              Image(this.playing ? $r('app.media.ic_fs_pause') : $r('app.media.ic_fs_play'))
                .width(24)
                .height(24)
                .objectFit(ImageFit.Contain)
            }
            .width(32)
            .height(32)
            .onClick((): void => {
              this.playing = !this.playing;
              this.scheduleHideCtrl();
            })
            Text(fmtTime(this.curMs))
              .fontSize(11)
              .fontColor('#E6F4FBFF')
            Slider({
              value: this.durMs > 0 ? Math.min(this.curMs, this.durMs) : 0,
              min: 0,
              max: this.durMs > 0 ? this.durMs : 100,
              style: SliderStyle.OutSet
            })
              .layoutWeight(1)
              .selectedColor(Theme.ACCENT)
              .trackColor('#33FFFFFF')
              .blockColor('#FFFFFF')
              .trackThickness(2)
              .blockSize({ width: 12, height: 12 })
              .onChange((val: number, mode: SliderChangeMode): void => {
                if (mode === SliderChangeMode.Moving || mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                  this.sendSeek(val);
                }
              })
            Text(fmtTime(this.durMs))
              .fontSize(11)
              .fontColor('#B8F4FBFF')
            Text(this.speedMult.toString() + 'x')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(Theme.ACCENT)
              .onClick((): void => {
                const list: number[] = [1, 1.25, 1.5, 2, 3, 0.75];
                let idx: number = list.indexOf(this.speedMult);
                this.speedMult = list[(idx + 1) % list.length];
                this.scheduleHideCtrl();
              })
            Image($r('app.media.ic_fs_expand'))
              .width(24)
              .height(24)
              .padding(4)
              .objectFit(ImageFit.Contain)
              .fillColor(Theme.ACCENT)
              .onClick((): void => {
                this.toggleFullScreen();
              })
          }
          .width('100%')
          .padding({ left: 14, right: 14, bottom: 12, top: 30 })
          .linearGradient({ angle: 180, colors: [['#00000000', 0.0], ['#4D000000', 0.5], ['#A6000000', 1.0]] })
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.SpaceBetween)
        .zIndex(10)
        .transition(TransitionEffect.opacity(0.6))
        }
      }

      // 错误提示小胶囊
      if (this.playerMsg.length > 0 && !this.resolving) {
        Column({ space: 8 }) {
          Text(this.playerMsg)
            .fontSize(12)
            .fontColor('#E6F4FBFF')
            .textAlign(TextAlign.Center)
          if (this.playErrorDetail.length > 0) {
            Text(this.playErrorDetail)
              .fontSize(10)
              .fontColor('#99F4FBFF')
              .maxLines(2)
          }
          Text('手动换源')
            .fontSize(12)
            .fontColor(Theme.ACCENT_TEXT)
            .backgroundColor(Theme.ACCENT)
            .borderRadius(14)
            .padding({ left: 14, right: 14, top: 5, bottom: 5 })
            .onClick((): void => {
              this.playerMsg = '';
              this.showLines = true;
            })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .hitTestBehavior(HitTestMode.Transparent)
        .zIndex(2)
      }

      // 手势 HUD 层
      this.gestureHudLayer()
    }
    .width('100%')
    .height(this.detailFullScreen ? '100%' : this.playerBoxHeight())
      .opacity(1)
    .backgroundColor('#000000')
    .clip(true)
    .onAreaChange((_oldArea: Area, newArea: Area): void => {
      const w: number = Number(newArea.width);
      const h: number = Number(newArea.height);
      if (w > 0) {
        this.gPanW = w;
      }
      if (h > 0) {
        this.gPanH = h;
      }
    })
    .gesture(
      GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ repeat: false, duration: 360 })
          .onAction((_event: GestureEvent): void => { this.onLongPressStart(); })
          .onActionEnd((_event: GestureEvent): void => { this.onLongPressEnd(); })
          .onActionCancel((): void => { this.onLongPressEnd(); }),
        PanGesture({ fingers: 1, direction: PanDirection.All, distance: 8 })
          .onActionStart((event: GestureEvent): void => { this.onPanStart(event); })
          .onActionUpdate((event: GestureEvent): void => { this.onPanUpdate(event); })
          .onActionEnd((event: GestureEvent): void => { this.onPanEnd(event); })
          .onActionCancel((): void => { this.onPanCancel(); }),
        TapGesture({ count: 2 })
          .onAction((): void => { this.onDoubleTap(); }),
        TapGesture({ count: 1 })
          .onAction((): void => { this.onSingleTap(); })
      )
    )
  }

  // ===== 手势 HUD（进度 / 音量 / 亮度 / 长按倍速 / 双击播放暂停） =====
  @Builder
  gestureHudLayer() {
    if (this.hudMode === 'speed') {
      Column() {
        Row({ space: 5 }) {
          Image($r('app.media.ic_speed_ff'))
            .width(15)
            .height(15)
            .objectFit(ImageFit.Contain)
            .fillColor('#F2FFFFFF')
          Text(this.hudTime)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
        }
        .alignItems(VerticalAlign.Center)
        .padding({ left: 15, right: 18, top: 8, bottom: 8 })
        .backgroundColor('#99000000')
        .borderRadius(18)
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Start)
      .alignItems(HorizontalAlign.Center)
      .padding({ top: this.detailFullScreen ? 64 : 18 })
      .hitTestBehavior(HitTestMode.None)
      .zIndex(22)
    } else if (this.hudMode === 'seek') {
      Column() {
        Column({ space: 12 }) {
          Text(this.hudTime)
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
          Stack({ alignContent: Alignment.Start }) {
            Row()
              .width('100%')
              .height(3)
              .borderRadius(1.5)
              .backgroundColor('#4DFFFFFF')
            Row()
              .width(Math.max(0, Math.min(100, this.hudProgress * 100)).toString() + '%')
              .height(3)
              .borderRadius(1.5)
              .backgroundColor(Theme.ACCENT)
          }
          .width(132)
          .height(3)
        }
        .padding({ left: 22, right: 22, top: 16, bottom: 16 })
        .backgroundColor('#B3000000')
        .borderRadius(12)
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .hitTestBehavior(HitTestMode.None)
      .zIndex(22)
    } else if (this.hudMode === 'volume' || this.hudMode === 'brightness') {
      Column() {
        Column({ space: 8 }) {
          Text(this.hudMode === 'volume' ? '音量' : '亮度')
            .fontSize(12)
            .fontColor('#B8FFFFFF')
          Text(this.hudPct.toString() + '%')
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
          Stack({ alignContent: Alignment.Start }) {
            Row()
              .width('100%')
              .height(3)
              .borderRadius(1.5)
              .backgroundColor('#4DFFFFFF')
            Row()
              .width(Math.max(0, Math.min(100, this.hudProgress * 100)).toString() + '%')
              .height(3)
              .borderRadius(1.5)
              .backgroundColor(Theme.ACCENT)
          }
          .width(112)
          .height(3)
        }
        .padding({ left: 20, right: 20, top: 14, bottom: 16 })
        .backgroundColor('#B3000000')
        .borderRadius(12)
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .hitTestBehavior(HitTestMode.None)
      .zIndex(22)
    }
    if (this.flashIcon.length > 0) {
      Column() {
        Stack({ alignContent: Alignment.Center }) {
          Image(this.flashIcon === 'pause' ? $r('app.media.ic_fs_pause') : $r('app.media.ic_fs_play'))
            .width(34)
            .height(34)
            .objectFit(ImageFit.Contain)
        }
        .width(72)
        .height(72)
        .borderRadius(36)
        .backgroundColor('#66000000')
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .hitTestBehavior(HitTestMode.None)
      .zIndex(21)
    }
  }

  // ===== 骨架屏（还原参考视频中的骨架元素排布） =====
  @Builder
  nonfsTopGlassRow() {
Row({ space: 10 }) {
              GlassCircleBtn({
                iconRes: $r('app.media.ic_back'),
                btnSize: 38,
                glyphSize: 20,
                onTap: (): void => {
                  this.onBackTick();
                }
              })
              Text(this.detail.title)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor('#F0FFFFFF')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              GlassCircleBtn({
                iconRes: $r('app.media.ic_cast'),
                btnSize: 38,
                glyphSize: 20,
                onTap: (): void => {
                  this.startSystemCast();
                }
              })
              GlassCircleBtn({
                iconRes: $r('app.media.ic_dots4'),
                btnSize: 38,
                glyphSize: 19,
                onTap: (): void => {
                  this.showPlayerSettings = true;
                }
              })
            }
            .width('100%')
            .padding({ left: 14, right: 14 })
            .alignItems(VerticalAlign.Center)
  }

  @Builder
  fsTopGlassRow() {
Row({ space: 14 }) {
          GlassCircleBtn({
            iconRes: $r('app.media.ic_back'),
            btnSize: 44,
            glyphSize: 24,
            onTap: (): void => {
              this.toggleFullScreen();
            }
          })
          Text(this.detail.title)
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          GlassCircleBtn({
            iconRes: $r('app.media.ic_cast'),
            btnSize: 44,
            glyphSize: 23,
            onTap: (): void => {
              this.startSystemCast();
            }
          })
          GlassCircleBtn({
            iconRes: $r('app.media.ic_dots4'),
            btnSize: 44,
            glyphSize: 22,
            onTap: (): void => {
              this.playerTab = 'play';
              this.showDmSettings = false;
              this.showFsSpeedMenu = false;
              this.showPlayerSettings = true;
            }
          })
        }
        .width('100%')
        .padding({ left: 22, right: 22 })
        .alignItems(VerticalAlign.Center)
  }

  // ==================== 真横屏全屏控制层（仿华为视频参考图2） ====================
  @Builder
  fsCircleBtn(p: FsCircleBtnParam) {
    GlassCircleBtn({
      iconRes: p.icon,
      btnSize: 44,
      glyphSize: 22,
      onTap: p.fn
    })
  }

  @Builder
  fsControlOverlay() {
    Column() {
      // 顶部：左返回圆钮 + 大剧名，右侧 AI画质 / 投屏 / 四点三圆钮（官方光感圆钮 + 向下渐隐黑渐变阴影）
      Column() {
        GlassMaterialBar({ barHeight: 60, content: (): void => { this.fsTopGlassRow(); } })
          .width('100%')
          .height(60)
          .margin({ top: 12 })
      }
      .width('100%')
      .height(110)
      .alignItems(HorizontalAlign.Center)
      .linearGradient({ angle: 180, colors: [['#8C000000', 0.0], ['#3D000000', 0.48], ['#00000000', 1.0]] })

      // 中部偏左：纯白解锁线条图标（点击锁定播放器，隐藏控制层）
      Row() {
        Image($r('app.media.ic_lock_unlock'))
          .width(28)
          .height(28)
          .padding(2)
          .onClick((): void => {
            this.ctrlLocked = true;
            this.showCtrl = false;
          })
      }
      .width('100%')
      .height(54)
      .padding({ left: 24 })
      .alignItems(VerticalAlign.Center)

      Blank()

      // 底部控制区（对齐华为视频全屏样式）：进度行 + 播放/下一集/弹幕开关/弹幕设置/弹幕输入/选集·倍速·高清
      Column({ space: 8 }) {
        Row({ space: 10 }) {
          Text(fmtPlayTime(this.curMs))
            .fontSize(12)
            .fontColor('#FFFFFF')
            .width(42)
          Slider({
            value: this.durMs > 0 ? Math.min(this.curMs, this.durMs) : 0,
            min: 0,
            max: this.durMs > 0 ? this.durMs : 100,
            style: SliderStyle.OutSet
          })
            .layoutWeight(1)
            .selectedColor(Theme.ACCENT)
            .trackColor('#59FFFFFF')
            .blockColor('#FFFFFF')
            .trackThickness(3)
            .blockSize({ width: 15, height: 15 })
            .onChange((val: number, mode: SliderChangeMode): void => {
              if (mode === SliderChangeMode.Moving || mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                this.sendSeek(val);
              }
            })
          Text(fmtPlayTime(this.durMs))
            .fontSize(12)
            .fontColor('#FFFFFF')
            .width(42)
            .textAlign(TextAlign.End)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row() {
          // 播放 / 暂停（白色线条图标）
          Stack({ alignContent: Alignment.Center }) {
            Image(this.playing ? $r('app.media.ic_fs_pause') : $r('app.media.ic_fs_play'))
              .width(24)
              .height(24)
              .objectFit(ImageFit.Contain)
          }
          .width(40)
          .height(40)
          .onClick((): void => {
            this.playing = !this.playing;
          })
          // 下一集（三角 + 竖条）
          Stack({ alignContent: Alignment.Center }) {
            Image($r('app.media.ic_fs_next'))
              .width(22)
              .height(22)
              .objectFit(ImageFit.Contain)
          }
          .width(40)
          .height(40)
          .margin({ left: 2 })
          .onClick((): void => {
            this.playNext();
          })
          // 弹幕开关：白色圆角方框「弹」+ 右下角主题色小开关
          Stack({ alignContent: Alignment.Center }) {
            Stack({ alignContent: Alignment.Center }) {
              Text('弹')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
            }
            .width(23)
            .height(23)
            .borderRadius(4.5)
            .border({ width: 1.7, color: '#FFFFFF' })
            Row() {
              if (this.danmakuOn) {
                Blank()
                Row().width(6).height(6).borderRadius(3).backgroundColor('#FFFFFF')
              } else {
                Row().width(6).height(6).borderRadius(3).backgroundColor('#FFFFFF')
                Blank()
              }
            }
            .width(15)
            .height(8)
            .borderRadius(4)
            .padding(1)
            .backgroundColor(this.danmakuOn ? Theme.ACCENT : '#66FFFFFF')
            .position({ x: 16.5, y: 22.5 })
          }
          .width(36)
          .height(36)
          .margin({ left: 4 })
          .onClick((): void => {
            this.setDanmakuEnabled(!this.danmakuOn);
          })
          // 弹幕设置：白色圆角方框「弹」+ 右下角小齿轮，打开独立弹幕设置面板（不在四点里）
          Stack({ alignContent: Alignment.Center }) {
            Stack({ alignContent: Alignment.Center }) {
              Text('弹')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
            }
            .width(23)
            .height(23)
            .borderRadius(4.5)
            .border({ width: 1.7, color: '#FFFFFF' })
            Image($r('app.media.ic_fs_gear'))
              .width(12)
              .height(12)
              .objectFit(ImageFit.Contain)
              .position({ x: 19.5, y: 19.5 })
          }
          .width(36)
          .height(36)
          .margin({ left: 2 })
          .onClick((): void => {
            this.showPlayerSettings = false;
            this.showFsSpeedMenu = false;
            this.showDmSettings = true;
          })
          // 弹幕输入胶囊（开启弹幕时显示，与华为视频一致：半透明深灰胶囊 + 左占位右「发弹幕」）
          if (this.danmakuOn) {
            Row() {
              TextInput({ placeholder: '来发弹幕吧', text: this.danmakuDraft })
                .fontSize(13)
                .fontColor('#FFFFFF')
                .placeholderColor('#8CFFFFFF')
                .placeholderFont({ size: 13 })
                .backgroundColor(Color.Transparent)
                .padding(0)
                .maxLength(40)
                .height('100%')
                .layoutWeight(1)
                .onChange((v: string): void => { this.danmakuDraft = v; })
                .onSubmit((): void => { this.sendDanmakuFromPanel(); })
              Row()
                .width(1)
                .height(15)
                .backgroundColor('#33FFFFFF')
              Text('发弹幕')
                .fontSize(13)
                .fontColor('#FFFFFF')
                .padding({ left: 14, right: 16 })
                .onClick((): void => { this.sendDanmakuFromPanel(); })
            }
            .width(232)
            .height(36)
            .borderRadius(18)
            .backgroundColor('#24FFFFFF')
            .border({ width: 1, color: '#40FFFFFF' })
            .padding({ left: 16, right: 0 })
            .alignItems(VerticalAlign.Center)
            .margin({ left: 10 })
          }
          Blank()
          Text('选集')
            .fontSize(14)
            .fontColor('#FFFFFF')
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .onClick((): void => {
              this.showFsSpeedMenu = false;
              this.showEpPanel = true;
            })
          Text(this.speedMult === 1 ? '倍速' : (this.speedMult.toString() + 'x'))
            .fontSize(14)
            .fontColor(this.showFsSpeedMenu ? Theme.ACCENT : '#FFFFFF')
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .onClick((): void => {
              this.showFsSpeedMenu = !this.showFsSpeedMenu;
            })
          Text('换源')
            .fontSize(14)
            .fontColor('#FFFFFF')
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .onClick((): void => {
              this.showFsSpeedMenu = false;
              this.showLines = true;
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .padding({ left: 22, right: 22, top: 42, bottom: 14 })
      .linearGradient({ angle: 180, colors: [['#00000000', 0.0], ['#4D000000', 0.42], ['#B8000000', 1.0]] })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Start)
    .zIndex(10)
    .hitTestBehavior(HitTestMode.Transparent)
  }

  @Builder
  skeletonBlock() {
    Column() {
      // 剧名条 + 副标题条
      Row() {
        Column({ space: 10 }) {
          Row().width(132).height(18).borderRadius(6).backgroundColor(Theme.CARD_HI)
          Row().width(210).height(11).borderRadius(5).backgroundColor(Theme.CARD)
        }
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
      .margin({ top: 18 })

      // 5 个圆形按钮骨架
      Row({ space: 24 }) {
        ForEach([1, 2, 3, 4, 5], (n: number) => {
          Row()
            .width(42)
            .height(42)
            .borderRadius(21)
            .backgroundColor(Theme.CARD_HI)
        }, (n: number) => n.toString())
      }
      .width('100%')
      .padding({ left: 24, top: 20, bottom: 18 })

      // 选集标题条
      Row() {
        Row().width(56).height(14).borderRadius(5).backgroundColor(Theme.CARD_HI)
      }
      .padding({ left: 16, bottom: 12 })

      // 6 个选集方块骨架 × 2 行
      ForEach([1, 2], (r: number) => {
        Row({ space: 10 }) {
          ForEach([1, 2, 3, 4, 5, 6], (c: number) => {
            Column()
              .layoutWeight(1)
              .height(44)
              .borderRadius(8)
              .backgroundColor(Theme.CARD_HI)
          }, (c: number) => r.toString() + '_' + c.toString())
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 10 })
      }, (r: number) => 'skr_' + r.toString())

      // 2 张横版卡片骨架
      Row({ space: 12 }) {
        Column().layoutWeight(1).height(105).borderRadius(10).backgroundColor(Theme.CARD_HI)
        Column().layoutWeight(1).height(105).borderRadius(10).backgroundColor(Theme.CARD_HI)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8 })
    }
    .width('100%')
    .opacity(this.skeletonOpacity)
    .alignItems(HorizontalAlign.Start)
  }

  // ===== 真实详情内容（分块错峰浮入） =====

  // 下方 5 个官方沉浸光感圆钮单元格（图标圆钮 + 下方文字）
  @Builder
  cmCard(p: CmCardParam) {
    Column({ space: 6 }) {
      Row({ space: 11 }) {
        Stack({ alignContent: Alignment.Center }) {
          if (p.item.avatarUrl !== undefined && p.item.avatarUrl.length > 0) {
            Image(p.item.avatarUrl)
              .width(40)
              .height(40)
              .borderRadius(20)
              .objectFit(ImageFit.Cover)
          } else {
            Text(p.item.author.length > 0 ? p.item.author.substring(0, 1) : '友')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
          }
        }
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor('#245C68')
        .clip(true)

        Column({ space: 5 }) {
          Row({ space: 6 }) {
            Text(p.item.author.length > 0 ? p.item.author : '热心观众')
              .fontSize(12.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(p.item.levelTitle !== undefined && p.item.levelTitle.length > 0 ? this.levelBadgeColor(p.item.levelKey || '') : '#D0DEE2')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (p.item.levelTitle !== undefined && p.item.levelTitle.length > 0) {
              Row({ space: 4 }) {
                Text('◆')
                  .fontSize(8)
                  .fontColor(this.levelBadgeColor(p.item.levelKey || ''))
                Text(p.item.levelTitle)
                  .fontSize(10)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.levelBadgeColor(p.item.levelKey || ''))
              }
              .padding({ left: 6, right: 6, top: 1.5, bottom: 1.5 })
              .backgroundColor(this.levelBadgeBg(p.item.levelKey || ''))
              .borderRadius(5)
              .border({ width: 0.8, color: this.levelBadgeBg(p.item.levelKey || '') })
            }
            Text('· ' + p.item.timeText)
              .fontSize(10.5)
              .fontColor('#7E949B')
          }
          .alignItems(VerticalAlign.Center)
          .width('100%')

          Text(p.item.body)
            .fontSize(14)
            .fontColor(Theme.TEXT)
            .lineHeight(20)
            .width('100%')

          // 发布时的播放线路/集数与分秒时间点（可点击跳转对应时间）
          if ((p.item.lineLabel !== undefined && p.item.lineLabel.length > 0) || (p.item.posSec !== undefined && p.item.posSec >= 0)) {
            Row({ space: 4 }) {
              if (p.item.lineLabel !== undefined && p.item.lineLabel.length > 0) {
                Text(p.item.lineLabel)
                  .fontSize(11)
                  .fontColor('#8CA2AA')
                  .maxLines(1)
              }
              if (p.item.episodeLabel !== undefined && p.item.episodeLabel.length > 0) {
                Text((p.item.lineLabel !== undefined && p.item.lineLabel.length > 0 ? '· ' : '') + p.item.episodeLabel)
                  .fontSize(11)
                  .fontColor('#8CA2AA')
              }
              if (p.item.posSec !== undefined && p.item.posSec >= 0) {
                Text('· ' + fmtTime(p.item.posSec * 1000))
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Theme.ACCENT)
                  .onClick((): void => { this.jumpCommentTime(p.item); })
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }

          Row() {
            Text('参与讨论')
              .fontSize(10.5)
              .fontColor('#7E949B')
              .layoutWeight(1)
              .onClick((): void => { this.startReplyComment(p.item); })
            Row({ space: 4 }) {
              Image(p.item.liked === true ? $r('app.media.ic_fav') : $r('app.media.ic_heart_line'))
                .width(14)
                .height(14)
                .objectFit(ImageFit.Contain)
              Text(String(p.item.likeCount))
                .fontSize(11)
                .fontColor(p.item.liked === true ? '#FF7D9B' : '#C4D2D8')
            }
            .padding({ left: 11, right: 11, top: 5, bottom: 5 })
            .borderRadius(6)
            .border({ width: 0.8, color: p.item.liked === true ? '#44FF7D9B' : '#2E4048' })
            .backgroundColor(p.item.liked === true ? '#1AFF7D9B' : '#00000000')
            .margin({ right: 8 })
            .onClick((): void => { this.toggleDetailCommentLike(p.item); })
            Row({ space: 4 }) {
              Image($r('app.media.ic_reply_line'))
                .width(15)
                .height(15)
                .objectFit(ImageFit.Contain)
              Text('回复')
                .fontSize(11)
                .fontColor('#C4D2D8')
            }
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(6)
            .border({ width: 0.8, color: '#2E4048' })
            .onClick((): void => { this.startReplyComment(p.item); })
          }
          .width('100%')
          .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      // 楼中楼回复预览（官方 reply_preview_limit 返回前 2 条回复）
      if (p.item.replies !== undefined && p.item.replies.length > 0) {
        Column({ space: 6 }) {
          ForEach(p.item.replies, (rc: CommentItem) => {
            Row({ space: 8 }) {
              Text(rc.author + (rc.replyToName !== undefined && rc.replyToName.length > 0 ? ' 回复 @' + rc.replyToName : '') + '：')
                .fontSize(11)
                .fontColor('#8FD4E8')
                .maxLines(1)
              Text(rc.body)
                .fontSize(12)
                .fontColor('#D8E6EA')
                .layoutWeight(1)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
          }, (rc: CommentItem) => rc.id)
        }
        .width('100%')
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor('#0E171C')
        .borderRadius(8)
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 12, bottom: 12 })
    .backgroundColor('#111B21')
    .borderRadius(12)
    .border({ width: 1, color: p.item.levelKey !== undefined && p.item.levelKey.length > 0 ? this.levelBadgeBg(p.item.levelKey) : '#1F2E36' })
  }

  @Builder
  fiveGlassIconsBar() {
    Row() {
      Row() {
        GlassCircleBtn({
          iconRes: this.isCollected() ? $r('app.media.ic_fav') : $r('app.media.ic_heart_line'),
          btnSize: 46,
          glyphSize: 23,
          onTap: (): void => { this.openFavPanel(); }
        })
      }
      .layoutWeight(1).justifyContent(FlexAlign.Center)
      Row() {
        GlassCircleBtn({
          iconRes: $r('app.media.ic_chat'),
          btnSize: 46,
          glyphSize: 23,
          onTap: (): void => { this.openCommentsPanel(); }
        })
      }
      .layoutWeight(1).justifyContent(FlexAlign.Center)
      Row() {
        GlassCircleBtn({
          iconRes: $r('app.media.ic_download'),
          btnSize: 46,
          glyphSize: 23,
          onTap: (): void => { this.refreshDl(); this.showDownloadPanel = true; }
        })
      }
      .layoutWeight(1).justifyContent(FlexAlign.Center)
      Row() {
        GlassCircleBtn({
          iconRes: $r('app.media.ic_swap'),
          btnSize: 46,
          glyphSize: 23,
          onTap: (): void => { this.showLines = true; }
        })
      }
      .layoutWeight(1).justifyContent(FlexAlign.Center)
      Row() {
        GlassCircleBtn({
          iconRes: $r('app.media.ic_feedback'),
          btnSize: 46,
          glyphSize: 23,
          onTap: (): void => { this.showFeedbackPanel = true; }
        })
      }
      .layoutWeight(1).justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  glassActionCell(p: GlassCellParam) {
    Column({ space: 7 }) {
      GlassCircleBtn({
        iconRes: p.icon,
        btnSize: 52,
        glyphSize: 24,
        onTap: p.onTapFn
      })
      Text(p.label)
        .fontSize(11.5)
        .fontWeight(p.active ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(p.active ? Theme.ACCENT : '#C8D6DA')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .alignItems(HorizontalAlign.Center)
    .layoutWeight(1)
    .onClick(p.onTapFn)
  }

  @Builder
  detailBody() {
    Stack({ alignContent: Alignment.Top }) {
      if (this.err.length > 0 && this.detail.title.length === 0) {
        Column({ space: 12 }) {
          Text(this.err)
            .fontSize(14)
            .fontColor(Theme.TEXT_2)
          Text('点击重试')
            .fontSize(13)
            .fontColor(Theme.ACCENT_TEXT)
            .backgroundColor(Theme.ACCENT)
            .borderRadius(16)
            .padding({ left: 20, right: 20, top: 8, bottom: 8 })
            .onClick((): void => {
              this.load();
            })
        }
        .width('100%')
        .padding({ top: 60 })
      } else if (this.skeletonVisible || this.detail.title.length === 0) {
        this.skeletonBlock()
      } else {
        this.realDetail()
      }
    }
    .width('100%')
    .layoutWeight(1)
    .clip(true)
    .opacity(this.cardOpening ? 1 : this.detailAlpha)
  }

  // 平板横屏右侧评论栏：参照华为视频平板详情页「右侧边栏显示全部评论 + 写评论」
  @Builder
  tabletSidePanel() {
    Column() {
      Blank().height(this.topPad)
      Row() {
        Text('简介')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.TEXT)
          .layoutWeight(1)
        Text('评论 ' + String(this.cmTotal))
          .fontSize(12)
          .fontColor(Theme.TEXT_2)
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 16, bottom: 10 })

      Column({ space: 8 }) {
        Row({ space: 10 }) {
          Image(this.coverUrl())
            .width(46)
            .height(62)
            .objectFit(ImageFit.Cover)
            .borderRadius(8)
            .backgroundColor(Theme.CARD)
          Column({ space: 4 }) {
            Text(this.detail.title.length > 0 ? this.detail.title : '正在加载…')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(Theme.TEXT)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.genreLine() + (this.detail.updateText.length > 0 ? (' · ' + this.detail.updateText) : ''))
              .fontSize(11.5)
              .fontColor(Theme.TEXT_2)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)

        Text(this.detail.description.length > 0 ? this.detail.description : '暂无剧情简介')
          .fontSize(12.5)
          .fontColor('#B8C9CF')
          .lineHeight(18)
          .maxLines(4)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 20, right: 20, bottom: 14 })

      Divider().color('#1D2B33').strokeWidth(0.8).margin({ left: 20, right: 20 })

      Row() {
        Text('全部评论')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.TEXT)
        Text(this.cmTotal > 0 ? ('  共 ' + String(this.cmTotal) + ' 条') : '')
          .fontSize(11.5)
          .fontColor(Theme.TEXT_3)
        Blank()
        Text('刷新')
          .fontSize(11.5)
          .fontColor(Theme.ACCENT)
          .padding({ left: 8, top: 4, bottom: 4 })
          .onClick((): void => { this.loadComments(); })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 12, bottom: 8 })

      if (this.cmLoading && this.cmList.length === 0) {
        Column({ space: 8 }) {
          LoadingProgress().width(26).height(26).color(Theme.ACCENT)
          Text('正在加载评论…').fontSize(12).fontColor(Theme.TEXT_3)
        }
        .layoutWeight(1)
        .width('100%')
        .justifyContent(FlexAlign.Center)
      } else if (this.cmErr.length > 0 && this.cmList.length === 0) {
        Column({ space: 10 }) {
          Text(this.cmErr).fontSize(12).fontColor(Theme.TEXT_2).padding({ left: 20, right: 20 })
          Text('重新加载')
            .fontSize(12).fontColor(Theme.ACCENT_TEXT).backgroundColor(Theme.ACCENT)
            .padding({ left: 16, right: 16, top: 6, bottom: 6 }).borderRadius(14)
            .onClick((): void => { this.loadComments(); })
        }
        .layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      } else if (this.cmList.length === 0) {
        Column({ space: 6 }) {
          Text('还没有评论')
            .fontSize(13).fontColor(Theme.TEXT_2)
          Text('来写第一条吧').fontSize(11.5).fontColor(Theme.TEXT_3)
        }
        .layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      } else {
        List({ space: 10, scroller: this.cmScroller }) {
          ForEach(this.cmList, (c: CommentItem) => {
            ListItem() {
              this.cmCard({ item: c })
            }
          }, (c: CommentItem) => c.id)
        }
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .padding({ left: 16, right: 16, top: 2, bottom: 8 })
        .layoutWeight(1)
        .width('100%')
      }

      // 底部写评论区（回复提示 + 输入框 + 发送）
      Column({ space: 6 }) {
        if (this.cmReplyName.length > 0) {
          Row() {
            Text('正在回复 @' + this.cmReplyName)
              .fontSize(11.5)
              .fontColor(Theme.ACCENT)
              .layoutWeight(1)
            Text('取消')
              .fontSize(11.5)
              .fontColor(Theme.TEXT_3)
              .onClick((): void => {
                this.cmReplyId = '';
                this.cmReplyName = '';
              })
          }
          .width('100%')
        }
        Row({ space: 8 }) {
          TextInput({
            placeholder: this.cmReplyName.length > 0 ? ('回复 @' + this.cmReplyName + '…') : '写一句刚看完的感受',
            text: this.cmDraft
          })
            .placeholderColor('#778E96')
            .fontSize(13)
            .fontColor(Theme.TEXT)
            .maxLength(120)
            .height(40)
            .backgroundColor('#18242B')
            .borderRadius(10)
            .padding({ left: 12, right: 12 })
            .layoutWeight(1)
            .onChange((v: string): void => { this.onCommentTextChange(v); })
          Column() {
            Image($r('app.media.ic_send_plane'))
              .width(19)
              .height(19)
              .objectFit(ImageFit.Contain)
          }
          .width(44)
          .height(40)
          .borderRadius(10)
          .backgroundColor(this.cmDraft.trim().length > 0 ? Theme.ACCENT : '#3B6F78')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .opacity(this.cmSending ? 0.5 : 1)
          .onClick((): void => { this.submitDetailComment(); })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10, bottom: this.bottomPad + 10 })
      .backgroundColor('#111A20')
    }
    .width(360)
    .height(this.kbHeight > 8 && this.tabletWide() ? ('calc(100% - ' + String(this.kbHeight) + 'vp)') : '100%')
    .backgroundColor('#0B1216')
    .border({ width: { left: 0.8 }, color: '#1D2B33' })
  }

  @Builder
  realDetail() {
    Scroll() {
      Column() {
        // ---- 1. 剧名 + 右侧「简介 ›」（点击弹出简介面板） ----
        Row() {
          Column({ space: 6 }) {
            Text(this.detail.title)
              .fontSize(22)
              .fontWeight(FontWeight.Bold)
              .fontColor(Theme.TEXT)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.genreLine() + (this.detail.updateText.length > 0 ? (' · ' + this.detail.updateText) : ''))
              .fontSize(12)
              .fontColor(Theme.TEXT_2)
              .maxLines(1)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Row({ space: 3 }) {
            Text('简介')
              .fontSize(13)
              .fontColor(Theme.ACCENT)
            Text('›')
              .fontSize(17)
              .fontColor(Theme.ACCENT)
          }
          .padding({ left: 12, right: 4, top: 8, bottom: 8 })
          .onClick((): void => {
            this.showIntroPanel = true;
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)

        // ---- 2. 下方 5 个光感圆钮：GlassMaterialBar 承载官方圆底材质 + 独立文字标签层 ----
        Column({ space: 6 }) {
          GlassMaterialBar({ barHeight: 54, content: (): void => { this.fiveGlassIconsBar(); } })
            .width('100%')
            .height(54)
          Row() {
            Text(this.isCollected() ? '已收藏' : '收藏')
              .fontSize(11.5)
              .fontWeight(this.isCollected() ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.isCollected() ? Theme.ACCENT : '#C8D6DA')
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
            Text(this.cmTotal > 0 ? ('评论 ' + String(this.cmTotal)) : '评论')
              .fontSize(11.5)
              .fontColor('#C8D6DA')
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
            Text('下载')
              .fontSize(11.5)
              .fontColor('#C8D6DA')
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
            Text('换源')
              .fontSize(11.5)
              .fontColor('#C8D6DA')
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
            Text('反馈')
              .fontSize(11.5)
              .fontColor('#C8D6DA')
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
          }
          .width('100%')
        }
        .width('100%')
        .margin({ top: 18, bottom: 8 })

        // ---- 3. 选集预览（标题行右侧点开完整 6 列选集面板；横滑集数方块可直接切集） ----
        if (this.mainEps().length > 0) {
          Row() {
            Text('选集')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor(Theme.TEXT)
            Row({ space: 2 }) {
              Text(this.detail.updateText.length > 0 ? this.detail.updateText : ('共' + String(this.mainEps().length) + '集'))
                .fontSize(12)
                .fontColor(Theme.TEXT_2)
              Text('›')
                .fontSize(15)
                .fontColor(Theme.TEXT_2)
            }
            .onClick((): void => {
              this.showEpPanel = true;
            })
          }
          .width('100%')
          .justifyContent(FlexAlign.SpaceBetween)
          .margin({ top: 12, bottom: 10 })

          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.mainEps(), (ep: Episode, idx: number) => {
                Text(String(idx + 1))
                  .fontSize(13)
                  .fontWeight(this.epIdx === idx ? FontWeight.Bold : FontWeight.Normal)
                  .fontColor(this.epIdx === idx ? Theme.ACCENT : Theme.TEXT)
                  .width(44)
                  .height(42)
                  .textAlign(TextAlign.Center)
                  .backgroundColor(this.epIdx === idx ? '#2236D9E0' : Theme.CARD)
                  .borderRadius(10)
                  .border({ width: 1, color: this.epIdx === idx ? Theme.ACCENT : Theme.CARD })
                  .onClick((): void => {
                    this.selectEp(idx);
                  })
              }, (ep: Episode, idx: number) => ep.token + '_' + String(idx))
            }
            .padding({ right: 16 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .align(Alignment.TopStart)
          .scrollBar(BarState.Off)
          .width('100%')
        }

        // ---- 4. 猜你喜欢（安卓官方样式：观众也看过/相似影片 + 全部/剧集/动漫/综艺/电影 + 横滑海报） ----
        Column({ space: 12 }) {
          Text('猜你喜欢')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.TEXT)
            .width('100%')
          Row({ space: 10 }) {
            Text('观众也看过')
              .fontSize(14)
              .fontWeight(this.simMethod === 'co_watch' ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.simMethod === 'co_watch' ? Theme.ACCENT : '#AFC2C8')
              .backgroundColor(this.simMethod === 'co_watch' ? '#1A2730' : '#232D37')
              .border({ width: 1, color: this.simMethod === 'co_watch' ? Theme.ACCENT : '#2A3744' })
              .borderRadius(20)
              .padding({ left: 18, right: 18, top: 7, bottom: 7 })
              .onClick((): void => { this.switchSimMethod('co_watch'); })
            Text('相似影片')
              .fontSize(14)
              .fontWeight(this.simMethod === 'content_tags' ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.simMethod === 'content_tags' ? Theme.ACCENT : '#AFC2C8')
              .backgroundColor(this.simMethod === 'content_tags' ? '#1A2730' : '#232D37')
              .border({ width: 1, color: this.simMethod === 'content_tags' ? Theme.ACCENT : '#2A3744' })
              .borderRadius(20)
              .padding({ left: 18, right: 18, top: 7, bottom: 7 })
              .onClick((): void => { this.switchSimMethod('content_tags'); })
          }
          .width('100%')

          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.simKindOptions(), (k: string) => {
                Text(this.simKindLabel(k))
                  .fontSize(12.5)
                  .fontColor(this.simKindFilter === k ? Theme.ACCENT : '#B8C7CD')
                  .backgroundColor(this.simKindFilter === k ? '#1A2730' : '#202A33')
                  .border({ width: 1, color: this.simKindFilter === k ? Theme.ACCENT : '#2A3744' })
                  .borderRadius(16)
                  .padding({ left: 15, right: 15, top: 5, bottom: 5 })
                  .onClick((): void => { this.simKindFilter = k; })
              }, (k: string) => k)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .align(Alignment.TopStart)
          .scrollBar(BarState.Off)
          .width('100%')

          if (this.filteredSimList().length > 0) {
            Scroll() {
              Row({ space: 10 }) {
                ForEach(this.filteredSimList(), (c: SimCard) => {
                  Stack({ alignContent: Alignment.BottomStart }) {
                    Image(c.posterUrl)
                      .width('100%')
                      .height('100%')
                      .objectFit(ImageFit.Cover)
                    Column()
                      .width('100%')
                      .height('56%')
                      .linearGradient({ direction: GradientDirection.Bottom, colors: [['#00000000', 0], ['#D9000000', 0.45], ['#FF000000', 1]] })
                    Column({ space: 3 }) {
                      Text(c.title)
                        .fontSize(14)
                        .fontWeight(FontWeight.Bold)
                        .fontColor('#FFFFFF')
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(c.kindLabel.length > 0 ? c.kindLabel : kindTextOf(c.kind))
                        .fontSize(11)
                        .fontColor('#B9CFD5')
                    }
                    .alignItems(HorizontalAlign.Start)
                    .padding({ left: 10, right: 8, bottom: 9 })
                  }
                  .width(Math.round(this.winW * 0.37))
                  .height(Math.round(this.winW * 0.37 * 1.42))
                  .borderRadius(12)
                  .clip(true)
                  .backgroundColor(Theme.CARD)
                  .onClick((): void => {
                    Router.pushDetail(c.id);
                  })
                }, (c: SimCard) => c.id)
              }
              .padding({ right: 16 })
            }
            .scrollable(ScrollDirection.Horizontal)
          .align(Alignment.TopStart)
            .scrollBar(BarState.Off)
            .width('100%')
          } else {
            Text('该分类下暂无更多相似推荐')
              .fontSize(12)
              .fontColor(Theme.TEXT_3)
              .padding({ top: 12, bottom: 12 })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .margin({ top: 22 })

        // ---- 5. 继续发现（安卓官方样式：星芒方块 + 说明 + 2 列功能按钮） ----
        Column({ space: 14 }) {
          Row({ space: 10 }) {
            Stack({ alignContent: Alignment.Center }) {
              Image($r('app.media.ic_sparkle'))
                .width(22)
                .height(22)
                .fillColor('#5FF2FF')
            }
            .width(40)
            .height(40)
            .borderRadius(11)
            .backgroundColor('#123B45')
            Column({ space: 3 }) {
              Text('继续发现')
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(Theme.TEXT)
              Text('按这部的演员、导演和类型，继续找能看的内容。')
                .fontSize(11.5)
                .fontColor('#9FB5BC')
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')

          ForEach(chunkCards(this.continueButtons(), 2), (rowBtns: DiscoverBtn[], rIdx: number) => {
            Row({ space: 10 }) {
              ForEach(rowBtns, (b: DiscoverBtn) => {
                Row({ space: 8 }) {
                  Image(b.icon)
                    .width(17)
                    .height(17)
                    .fillColor('#E6FFFFFF')
                  Text(b.label)
                    .fontSize(12.5)
                    .fontWeight(FontWeight.Medium)
                    .fontColor('#F2FFFFFF')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                }
                .height(46)
                .padding({ left: 13, right: 10 })
                .backgroundColor('#28333E')
                .borderRadius(9)
                .border({ width: 0.6, color: '#374650' })
                .layoutWeight(1)
                .onClick((): void => { this.tapContinueBtn(b); })
              }, (b: DiscoverBtn) => b.key)
              if (rowBtns.length === 1) {
                Blank().layoutWeight(1)
              }
            }
            .width('100%')
          }, (rowBtns: DiscoverBtn[], rIdx: number) => 'disc_' + String(rIdx))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .margin({ top: 22 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 62, bottom: this.bottomPad + 36 })
      .alignItems(HorizontalAlign.Start)
    }
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .width('100%')
    .height('100%')
  }

  @Builder
  actionCircle(glyph: string, label: string, onTapFn: () => void) {
    Column({ space: 6 }) {
      Stack() {
        Text(glyph)
          .fontSize(19)
          .fontColor(this.fav && label === '已收藏' ? Theme.ACCENT : (label === '收藏' && this.fav ? Theme.ACCENT : Theme.TEXT))
      }
      .width(46)
      .height(46)
      .borderRadius(23)
      .backgroundColor(Theme.CARD_HI)
      .border({ width: 0.6, color: '#1A67E8F9' })

      Text(label)
        .fontSize(11)
        .fontColor(Theme.TEXT_2)
    }
    .alignItems(HorizontalAlign.Center)
    .onClick((): void => {
      onTapFn();
    })
  }

  private fillerArr(n: number): number[] {
    const out: number[] = [];
    for (let i = 0; i < n; i++) {
      out.push(i);
    }
    return out;
  }

  // ==================== 视频同款二级面板（深色顶圆角 + 大标题副标题 + 右上光感关闭圆钮） ====================
  @Builder
  sheetHeader(p: SheetHeaderParam) {
    Row({ space: 12 }) {
      Column({ space: 3 }) {
        Text(p.title)
          .fontSize(19)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.TEXT)
          .maxLines(1)
        if (p.sub.length > 0) {
          Text(p.sub)
            .fontSize(12)
            .fontColor(Theme.TEXT_3)
            .maxLines(1)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      GlassCircle({
        iconRes: $r('app.media.ic_close_thin'),
        btnSize: 38,
        glyphSize: 20,
        onTap: p.onClose
      })
    }
    .width('100%')
    .padding({ left: 20, right: 18, top: this.tabletWide() && !this.detailFullScreen ? this.topPad + 14 : 18, bottom: 12 })
    .alignItems(VerticalAlign.Center)
  }

  // 1. 换源面板（替换分享后的核心功能，仿视频二级面板 UI）
  @Builder
  lineCardItem(p: LineCardParam) {
    Row({ space: 12 }) {
      Stack({ alignContent: Alignment.Center }) {
        Text(p.isOfficial ? '官' : '线')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.lineLabel === p.line.label ? Theme.ACCENT : (p.isOfficial ? '#67E8F9' : '#B8CFD5'))
      }
      .width(38)
      .height(38)
      .borderRadius(10)
      .backgroundColor(this.lineLabel === p.line.label ? '#1C3C43' : (p.isOfficial ? '#1B333B' : '#232E38'))
      Column({ space: 4 }) {
        Text(p.line.label)
          .fontSize(14.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.lineLabel === p.line.label ? Theme.ACCENT : Theme.TEXT)
        Text(this.lineKindLabel(p.line) + (p.isOfficial ? (p.line.direct ? ' · 官方直连' : ' · 官方高速解析') : (p.line.direct ? ' · 直链播放' : ' · 智能解析')))
          .fontSize(11.5)
          .fontColor(Theme.TEXT_3)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (this.lineLabel === p.line.label) {
        Text('播放中')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.ACCENT)
          .backgroundColor('#1F3B42')
          .borderRadius(10)
          .padding({ left: 9, right: 9, top: 3, bottom: 3 })
      }
    }
    .width('100%')
    .padding({ left: 13, right: 13, top: 11, bottom: 11 })
    .backgroundColor(this.lineLabel === p.line.label ? '#1B2D33' : '#1B242C')
    .borderRadius(13)
    .border({ width: 1, color: this.lineLabel === p.line.label ? Theme.ACCENT : '#25323C' })
    .onClick((): void => {
      this.pickLine(p.line);
      this.showLines = false;
    })
  }

  @Builder
  sourceSheet() {
    if ((this.showLines || this.srcSheetProg > 0.01) && !this.cardOpening) {
      Column() {
        if (!this.detailFullScreen && !this.tabletWide()) {
          Column().width('100%').layoutWeight(1)
        }
        Column() {
          this.sheetHeader({title: '换源', sub: '当前：' + (this.lineLabel.length > 0 ? this.lineLabel : '默认线路') + ' · 共 ' + String(this.sessionLines().length) + ' 条可用线路', onClose: (): void => {
            this.showLines = false;
          }})
          Scroll() {
            Column({ space: 9 }) {
              if (this.sessionLines().length === 0) {
                Text('当前剧集暂无其它可选线路')
                  .fontSize(13)
                  .fontColor(Theme.TEXT_3)
                  .padding({ top: 24, bottom: 24 })
              }
              if (this.officialLines().length > 0) {
                Row({ space: 8 }) {
                  Text('官方线路')
                    .fontSize(15)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#FFFFFF')
                  Text(String(this.officialLines().length))
                    .fontSize(11)
                    .fontColor(Theme.ACCENT)
                    .backgroundColor('#1F3B42')
                    .borderRadius(9)
                    .padding({ left: 7, right: 7, top: 1, bottom: 1 })
                }
                .width('100%')
                .padding({ left: 2, top: 4, bottom: 2 })
                ForEach(this.officialLines(), (l: PlayLine) => {
                  this.lineCardItem({ line: l, isOfficial: true })
                }, (l: PlayLine) => 'of_' + l.id)
              }
              if (this.normalLines().length > 0) {
                Column({ space: 4 }) {
                  Row({ space: 8 }) {
                    Text('普通线路')
                      .fontSize(15)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#FFFFFF')
                    Text(String(this.normalLines().length))
                      .fontSize(11)
                      .fontColor('#B8CFD5')
                      .backgroundColor('#28343E')
                      .borderRadius(9)
                      .padding({ left: 7, right: 7, top: 1, bottom: 1 })
                    Blank()
                    Text('点击即可切换')
                      .fontSize(11)
                      .fontColor(Theme.TEXT_3)
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)
                  Text('网络公开收集，请勿相信视频内广告；高峰期可能卡顿')
                    .fontSize(11)
                    .fontColor(Theme.TEXT_3)
                    .width('100%')
                }
                .alignItems(HorizontalAlign.Start)
                .width('100%')
                .padding({ left: 2, top: 12, bottom: 2 })
                ForEach(this.normalLines(), (l: PlayLine) => {
                  this.lineCardItem({ line: l, isOfficial: false })
                }, (l: PlayLine) => 'nm_' + l.id)
              }
            }
            .width('100%')
            .padding({ left: 18, right: 18, bottom: this.bottomPad + 20 })
          }
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
          .layoutWeight(1)
        }
        .width(this.detailFullScreen ? 330 : (this.tabletWide() ? 360 : '100%'))
        .height(this.detailFullScreen ? '90%' : (this.tabletWide() ? '100%' : this.belowPlayerSheetHeightVp()))
        .backgroundColor(this.detailFullScreen ? '#D9141E26' : (this.tabletWide() ? '#0B1216' : '#131B22'))
        .borderRadius(this.detailFullScreen ? 18 : (this.tabletWide() ? 0 : { topLeft: 26, topRight: 26 }))
        .border(this.tabletWide() && !this.detailFullScreen ? { width: { left: 0.8 }, color: '#1D2B33' } : { width: 0.8, color: '#2A3A45' })
        .clip(true)
        .onClick((): void => {})
        .translate((this.detailFullScreen || this.tabletWide()) ? { x: (1 - this.srcSheetProg) * 380, y: 0 } : { x: 0, y: (1 - this.srcSheetProg) * (this.belowPlayerSheetHeightVp() + 60) })
        .opacity(this.srcSheetProg)
      }
      .width(this.tabletWide() ? 360 : '100%')
      .height('100%')
      .position(this.tabletWide() ? { x: this.winW - 360, y: 0 } : { x: 0, y: 0 })
      .justifyContent(this.detailFullScreen ? FlexAlign.Center : FlexAlign.End)
      .alignItems(this.detailFullScreen ? HorizontalAlign.End : HorizontalAlign.Center)
      .padding(this.detailFullScreen ? { right: 24, top: 8, bottom: 8 } : {})
      .backgroundColor(Color.Transparent)
      .clip(true)
      .zIndex(85)
      .hitTestBehavior(this.showLines ? HitTestMode.Default : HitTestMode.None)
      .onClick((): void => {
        this.showLines = false;
      })
    }
  }

  // 2. 简介面板（海报信息 + 横滑圆形演职人员 + 剧情全文）
  @Builder
  introSheet() {
    if (this.showIntroPanel || this.introSheetProg > 0.01) {
      Column() {
        if (!this.detailFullScreen && !this.tabletWide()) {
          Column().width('100%').layoutWeight(1)
        }
        Column() {
          this.sheetHeader({title: '简介', sub: this.detail.title, onClose: (): void => {
            this.showIntroPanel = false;
          }})
          Scroll() {
            Column({ space: 16 }) {
              Row({ space: 14 }) {
                Image(this.coverUrl())
                  .width(64)
                  .height(88)
                  .objectFit(ImageFit.Cover)
                  .borderRadius(10)
                Column({ space: 7 }) {
                  Text(this.detail.title)
                    .fontSize(17)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Theme.TEXT)
                  Text(this.genreLine())
                    .fontSize(12.5)
                    .fontColor(Theme.TEXT_2)
                  if (this.detail.updateText.length > 0) {
                    Text(this.detail.updateText)
                      .fontSize(11.5)
                      .fontColor(Theme.ACCENT)
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')

              if (this.crewItems().length > 0) {
                Column({ space: 12 }) {
                  Text('演职人员')
                    .fontSize(15.5)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Theme.TEXT)
                    .width('100%')
                  Scroll() {
                    Row({ space: 16 }) {
                      ForEach(this.crewItems(), (c: CrewItem) => {
                        Column({ space: 6 }) {
                          Stack({ alignContent: Alignment.Center }) {
                            Text(c.ch)
                              .fontSize(20)
                              .fontWeight(FontWeight.Bold)
                              .fontColor('#FFFFFF')
                          }
                          .width(60)
                          .height(60)
                          .borderRadius(30)
                          .backgroundColor(c.bg)
                          Text(c.name)
                            .fontSize(12)
                            .fontColor(Theme.TEXT)
                            .maxLines(1)
                            .width(66)
                            .textAlign(TextAlign.Center)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                          Text(c.role)
                            .fontSize(10.5)
                            .fontColor(Theme.TEXT_3)
                        }
                        .width(68)
                      }, (c: CrewItem) => c.key)
                    }
                    .padding({ right: 20 })
                  }
                  .scrollable(ScrollDirection.Horizontal)
          .align(Alignment.TopStart)
                  .scrollBar(BarState.Off)
                  .width('100%')
                }
                .alignItems(HorizontalAlign.Start)
              }

              Column({ space: 10 }) {
                Text('剧情简介')
                  .fontSize(15.5)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(Theme.TEXT)
                  .width('100%')
                Text(this.detail.description.length > 0 ? this.detail.description : '暂无剧情简介')
                  .fontSize(14)
                  .fontColor('#CFDDE2')
                  .lineHeight(23)
                  .width('100%')
              }
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            .padding({ left: 20, right: 20, bottom: this.bottomPad + 24 })
          }
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
          .layoutWeight(1)
        }
        .width(this.detailFullScreen ? 330 : (this.tabletWide() ? 360 : '100%'))
        .height(this.detailFullScreen ? '90%' : (this.tabletWide() ? '100%' : this.belowPlayerSheetHeightVp()))
        .backgroundColor(this.detailFullScreen ? '#D9141E26' : (this.tabletWide() ? '#0B1216' : '#131B22'))
        .borderRadius(this.detailFullScreen ? 18 : (this.tabletWide() ? 0 : { topLeft: 26, topRight: 26 }))
        .border(this.tabletWide() && !this.detailFullScreen ? { width: { left: 0.8 }, color: '#1D2B33' } : { width: 0.8, color: '#2A3A45' })
        .clip(true)
        .onClick((): void => {})
        .translate((this.detailFullScreen || this.tabletWide()) ? { x: (1 - this.introSheetProg) * 380, y: 0 } : { x: 0, y: (1 - this.introSheetProg) * (this.belowPlayerSheetHeightVp() + 60) })
        .opacity(this.introSheetProg)
      }
      .width(this.tabletWide() ? 360 : '100%')
      .height('100%')
      .position(this.tabletWide() ? { x: this.winW - 360, y: 0 } : { x: 0, y: 0 })
      .justifyContent(this.detailFullScreen ? FlexAlign.Center : FlexAlign.End)
      .alignItems(this.detailFullScreen ? HorizontalAlign.End : HorizontalAlign.Center)
      .padding(this.detailFullScreen ? { right: 24, top: 8, bottom: 8 } : {})
      .backgroundColor(Color.Transparent)
      .clip(true)
      .zIndex(82)
      .hitTestBehavior(this.showIntroPanel ? HitTestMode.Default : HitTestMode.None)
      .onClick((): void => {
        this.showIntroPanel = false;
      })
    }
  }

  // 3. 评论面板（官方接口 + 120 UTF-16 字限制 + 贴纸每次最多 1 个）
  @Builder
  commentSheet() {
    if (this.showCommentPanel || this.commentSheetProg > 0.01) {
      Column() {
        if (!this.detailFullScreen && !this.tabletWide()) {
          Column().width('100%').layoutWeight(1)
        }
        Column() {
          this.sheetHeader({title: '评论', sub: this.cmTotal > 0 ? (String(this.cmTotal) + ' 条评论 · 当前：' + (this.mainEps().length > this.epIdx ? this.mainEps()[this.epIdx].title : '正片')) : '快来说说刚看完的感受', onClose: (): void => {
            this.showCommentPanel = false;
          }})
          // 列表
          if (this.cmLoading && this.cmList.length === 0) {
            Column({ space: 10 }) {
              LoadingProgress().width(28).height(28).color(Theme.ACCENT)
              Text('正在加载评论…').fontSize(12).fontColor(Theme.TEXT_3)
            }
            .layoutWeight(1)
            .width('100%')
            .justifyContent(FlexAlign.Center)
          } else if (this.cmErr.length > 0 && this.cmList.length === 0) {
            Column({ space: 12 }) {
              Text(this.cmErr).fontSize(13).fontColor(Theme.TEXT_2)
              Text('重新加载')
                .fontSize(12.5).fontColor(Theme.ACCENT_TEXT).backgroundColor(Theme.ACCENT)
                .padding({ left: 18, right: 18, top: 6, bottom: 6 }).borderRadius(14)
                .onClick((): void => { this.loadComments(); })
            }
            .layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
          } else {
            List({ space: 10, scroller: this.cmScroller }) {
              ForEach(this.cmList, (c: CommentItem) => {
                ListItem() {
                  this.cmCard({ item: c })
                }
              }, (c: CommentItem) => c.id)
            }
            .scrollBar(BarState.Off)
            .padding({ left: 18, right: 18, top: 4 })
            .layoutWeight(1)
            .width('100%')
          }

          // 贴纸表情快捷栏（官方贴纸最多 1 个，重复点击替换当前贴纸）
          if (this.cmStickerOpen) {
            Column({ space: 6 }) {
              Row() {
                Text('贴纸/表情（官方规则：每次最多选 1 个，点新表情会替换旧表情）')
                  .fontSize(11).fontColor(Theme.TEXT_3).layoutWeight(1)
                Text('收起')
                  .fontSize(11).fontColor(Theme.ACCENT)
                  .onClick((): void => { this.cmStickerOpen = false; })
              }
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(quickEmojis(), (emo: string) => {
                  Text(emo)
                    .fontSize(22)
                    .padding({ left: 9, right: 9, top: 5, bottom: 5 })
                    .backgroundColor(this.lastSticker === emo ? '#1E3E44' : '#222D35')
                    .borderRadius(10)
                    .margin({ right: 6, bottom: 6 })
                    .onClick((): void => { this.tapStickerEmoji(emo); })
                }, (emo: string) => emo)
              }
            }
            .width('100%')
            .padding({ left: 16, right: 16, bottom: 6 })
          }

          // 底部输入区（回复提示 + 「+」表情方钮 + 输入胶囊 + 纸飞机发送钮）
          Column({ space: 6 }) {
            if (this.cmReplyName.length > 0) {
              Row() {
                Text('正在回复 @' + this.cmReplyName)
                  .fontSize(11.5)
                  .fontColor(Theme.ACCENT)
                  .layoutWeight(1)
                Text('取消')
                  .fontSize(11.5)
                  .fontColor(Theme.TEXT_3)
                  .padding({ left: 10, right: 4, top: 2, bottom: 2 })
                  .onClick((): void => {
                    this.cmReplyId = '';
                    this.cmReplyName = '';
                  })
              }
              .width('100%')
              .padding({ left: 4, right: 4 })
            }
            Row({ space: 10 }) {
              Column() {
                Text('+')
                  .fontSize(22)
                  .fontColor('#D8E6EA')
                  .fontWeight(FontWeight.Normal)
              }
              .width(38)
              .height(38)
              .borderRadius(8)
              .backgroundColor(this.cmStickerOpen ? '#24444D' : '#18242B')
              .border({ width: 1, color: '#2A3B44' })
              .justifyContent(FlexAlign.Center)
              .alignItems(HorizontalAlign.Center)
              .onClick((): void => {
                this.cmStickerOpen = !this.cmStickerOpen;
              })
              TextInput({
                placeholder: this.cmReplyName.length > 0 ? ('回复 @' + this.cmReplyName + '…') : '写一句刚看完的感受',
                text: this.cmDraft
              })
                .placeholderColor('#778E96')
                .fontSize(13.5)
                .fontColor(Theme.TEXT)
                .maxLength(120)
                .height(40)
                .backgroundColor('#18242B')
                .borderRadius(9)
                .padding({ left: 12, right: 12 })
                .layoutWeight(1)
                .onChange((v: string): void => { this.onCommentTextChange(v); })
              Column() {
                Image($r('app.media.ic_send_plane'))
                  .width(19)
                  .height(19)
                  .objectFit(ImageFit.Contain)
              }
              .width(42)
              .height(40)
              .borderRadius(9)
              .backgroundColor(this.cmDraft.trim().length > 0 ? Theme.ACCENT : '#3B6F78')
              .justifyContent(FlexAlign.Center)
              .alignItems(HorizontalAlign.Center)
              .opacity(this.cmSending ? 0.5 : 1)
              .onClick((): void => { this.submitDetailComment(); })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            Row() {
              Text('友好交流，别剧透太狠 · 有可用信息时显示线路、集数和播放时间')
                .fontSize(9.5)
                .fontColor('#788F96')
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(String(this.cmDraft.length) + '/120')
                .fontSize(10)
                .fontColor(this.cmDraft.length >= 115 ? '#FF8A8A' : '#788F96')
            }
            .width('100%')
            .padding({ left: 2, right: 2 })
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 8, bottom: this.bottomPad + 10 + (this.kbHeight > 8 && !this.detailFullScreen ? this.kbHeight : 0) })
          .backgroundColor('#172128')
        }
        .width(this.detailFullScreen ? 340 : (this.tabletWide() ? 360 : '100%'))
        .height(this.detailFullScreen ? '86%' : (this.tabletWide() ? '100%' : this.belowPlayerSheetHeightVp()))
        .backgroundColor(this.detailFullScreen ? '#D9141E26' : (this.tabletWide() ? '#0B1216' : '#131B22'))
        .borderRadius(this.detailFullScreen ? 18 : (this.tabletWide() ? 0 : { topLeft: 26, topRight: 26 }))
        .border(this.tabletWide() && !this.detailFullScreen ? { width: { left: 0.8 }, color: '#1D2B33' } : { width: 0.8, color: '#2A3A45' })
        .clip(true)
        .onClick((): void => {})
        .translate((this.detailFullScreen || this.tabletWide()) ? { x: (1 - this.commentSheetProg) * 380, y: 0 } : { x: 0, y: (1 - this.commentSheetProg) * (this.belowPlayerSheetHeightVp() + 60) })
        .opacity(this.commentSheetProg)
      }
      .width(this.tabletWide() ? 360 : '100%')
      .height('100%')
      .position(this.tabletWide() ? { x: this.winW - 360, y: 0 } : { x: 0, y: 0 })
      .justifyContent(this.detailFullScreen ? FlexAlign.Center : FlexAlign.End)
      .alignItems(this.detailFullScreen ? HorizontalAlign.End : HorizontalAlign.Center)
      .padding(this.detailFullScreen ? { right: 24, top: 8, bottom: 8 } : {})
      .backgroundColor(Color.Transparent)
      .clip(true)
      .zIndex(83)
      .hitTestBehavior(this.showCommentPanel ? HitTestMode.Default : HitTestMode.None)
      .onClick((): void => {
        this.showCommentPanel = false;
      })
    }
  }

  // 3.5 收藏面板（与简介/选集同款底部大圆角二级面板：我的收藏 + 我创建的片单 + 底部新建片单）
  @Builder
  favSheet() {
    if (this.showFavPanel || this.favSheetProg > 0.01) {
      Column() {
        if (!this.detailFullScreen && !this.tabletWide()) {
          Column().width('100%').layoutWeight(1)
        }
        Column() {
          this.sheetHeader({title: '收藏到片单', sub: this.detail.title + ' · 我的收藏与自定义片单', onClose: (): void => {
            this.showFavPanel = false;
          }})
          Scroll() {
            Column({ space: 10 }) {
              // 我的收藏
              Row({ space: 12 }) {
                Stack({ alignContent: Alignment.Center }) {
                  Image(this.fav ? $r('app.media.ic_fav') : $r('app.media.ic_heart_line'))
                    .width(22).height(22)
                    .fillColor(this.fav ? Theme.ACCENT : '#C8D6DA')
                }
                .width(46).height(46).borderRadius(12)
                .backgroundColor(this.fav ? '#1C3C43' : '#202B33')
                Column({ space: 3 }) {
                  Text('我的收藏').fontSize(15).fontWeight(FontWeight.Medium).fontColor(Theme.TEXT)
                  Text(this.fav ? '已在我的收藏中，再次点击可取消' : '点击加入我的收藏，登录后多端同步').fontSize(11.5).fontColor(Theme.TEXT_3)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Text(this.fav ? '已收藏' : '收藏')
                  .fontSize(12.5)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.fav ? Theme.ACCENT_TEXT : '#C8D6DA')
                  .backgroundColor(this.fav ? Theme.ACCENT : '#26333D')
                  .borderRadius(15)
                  .padding({ left: 14, right: 14, top: 6, bottom: 6 })
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .backgroundColor('#1B242C')
              .borderRadius(14)
              .border({ width: 1, color: this.fav ? '#4467E8F9' : '#25323C' })
              .onClick((): void => { this.favToggleCollection(); })

              Row() {
                Text('我的片单').fontSize(13).fontWeight(FontWeight.Medium).fontColor(Theme.TEXT_2)
                Blank()
                if (this.favMyPlaylists.length > 0) {
                  Text(String(this.favMyPlaylists.length) + ' 个片单').fontSize(11.5).fontColor(Theme.TEXT_3)
                }
              }
              .width('100%')
              .margin({ top: 4 })

              if (!this.accAuthed) {
                Column({ space: 10 }) {
                  Text('登录后可把影片加入自己创建的片单').fontSize(13).fontColor(Theme.TEXT_2)
                  Text('去登录')
                    .fontSize(13).fontWeight(FontWeight.Medium).fontColor(Theme.ACCENT_TEXT)
                    .backgroundColor(Theme.ACCENT).borderRadius(18)
                    .padding({ left: 22, right: 22, top: 8, bottom: 8 })
                    .onClick((): void => { this.goLoginFromDetail(); })
                }
                .width('100%').padding({ top: 22, bottom: 18 })
                .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
              } else if (this.favPlLoading) {
                Row({ space: 8 }) {
                  LoadingProgress().width(20).height(20).color(Theme.ACCENT)
                  Text('正在加载我的片单…').fontSize(12.5).fontColor(Theme.TEXT_3)
                }
                .width('100%').padding({ top: 20, bottom: 16 }).justifyContent(FlexAlign.Center)
              } else if (this.favPlErr.length > 0) {
                Column({ space: 8 }) {
                  Text(this.favPlErr).fontSize(12.5).fontColor(Theme.TEXT_2)
                  Text('重新加载')
                    .fontSize(12.5).fontColor(Theme.ACCENT_TEXT).backgroundColor(Theme.ACCENT)
                    .padding({ left: 18, right: 18, top: 6, bottom: 6 }).borderRadius(14)
                    .onClick((): void => { this.reloadFavPlaylists(); })
                }
                .width('100%').padding({ top: 18, bottom: 14 }).justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
              } else if (this.favMyPlaylists.length === 0) {
                Text('还没有片单，点击下方「新建片单」创建一个吧')
                  .fontSize(12.5).fontColor(Theme.TEXT_3)
                  .width('100%').textAlign(TextAlign.Center)
                  .padding({ top: 20, bottom: 18 })
              } else {
                ForEach(this.favMyPlaylists, (p: PlaylistSummary) => {
                  Row({ space: 12 }) {
                    if (p.posterUrl.length > 0) {
                      Image(p.posterUrl)
                        .width(46).height(60).borderRadius(8).objectFit(ImageFit.Cover)
                        .backgroundColor(Theme.CARD)
                    } else {
                      Stack({ alignContent: Alignment.Center }) {
                        Text(p.title.length > 0 ? p.title.substring(0, 1) : '片')
                          .fontSize(18).fontWeight(FontWeight.Bold).fontColor(Theme.ACCENT)
                      }
                      .width(46).height(60).borderRadius(8).backgroundColor('#1C3C43')
                    }
                    Column({ space: 4 }) {
                      Text(p.title).fontSize(14.5).fontWeight(FontWeight.Medium).fontColor(Theme.TEXT)
                        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(String(p.count) + ' 部影片' + (p.visibility === 'public' ? ' · 公开' : (p.visibility === 'private' ? ' · 密码访问' : ' · 仅自己')))
                        .fontSize(11.5).fontColor(Theme.TEXT_3)
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    if (this.favAddingId === p.id) {
                      LoadingProgress().width(20).height(20).color(Theme.ACCENT)
                    } else if (this.favMembers[p.id] === true) {
                      Text('已加入')
                        .fontSize(12).fontColor('#9BE7EF')
                        .backgroundColor('#1C3C43')
                        .borderRadius(13)
                        .padding({ left: 12, right: 12, top: 5, bottom: 5 })
                    } else {
                      Text('加入')
                        .fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(Theme.ACCENT_TEXT)
                        .backgroundColor(Theme.ACCENT)
                        .borderRadius(13)
                        .padding({ left: 14, right: 14, top: 5, bottom: 5 })
                    }
                  }
                  .width('100%')
                  .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                  .backgroundColor('#1B242C')
                  .borderRadius(14)
                  .border({ width: 1, color: this.favMembers[p.id] === true ? '#4467E8F9' : '#25323C' })
                  .onClick((): void => { this.addItemToPlaylist(p); })
                }, (p: PlaylistSummary): string => p.id + '_' + (this.favMembers[p.id] === true ? '1' : '0') + '_' +
                  (this.favAddingId === p.id ? 'a' : 'i') + '_' + String(p.count) + '_' + p.title)
              }
            }
            .width('100%')
            .padding({ left: 18, right: 18, bottom: 16 })
          }
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
          .layoutWeight(1)

          // 底部固定：新建片单
          Column() {
            Button('＋ 新建片单')
              .width('100%')
              .height(46)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(Theme.ACCENT_TEXT)
              .backgroundColor(this.accAuthed ? Theme.ACCENT : '#3A555C')
              .borderRadius(23)
              .onClick((): void => { this.openCreateFavPlaylist(); })
          }
          .width('100%')
          .padding({ left: 18, right: 18, top: 10, bottom: this.bottomPad + 14 })
          .backgroundColor('#131B22')
        }
        .width(this.detailFullScreen ? 340 : (this.tabletWide() ? 360 : '100%'))
        .height(this.detailFullScreen ? '86%' : (this.tabletWide() ? '100%' : this.belowPlayerSheetHeightVp()))
        .backgroundColor(this.detailFullScreen ? '#D9141E26' : (this.tabletWide() ? '#0B1216' : '#131B22'))
        .borderRadius(this.detailFullScreen ? 18 : (this.tabletWide() ? 0 : { topLeft: 26, topRight: 26 }))
        .border(this.tabletWide() && !this.detailFullScreen ? { width: { left: 0.8 }, color: '#1D2B33' } : { width: 0.8, color: '#2A3A45' })
        .clip(true)
        .onClick((): void => {})
        .translate((this.detailFullScreen || this.tabletWide()) ? { x: (1 - this.favSheetProg) * 380, y: 0 } : { x: 0, y: (1 - this.favSheetProg) * (this.belowPlayerSheetHeightVp() + 60) })
        .opacity(this.favSheetProg)
      }
      .width(this.tabletWide() ? 360 : '100%')
      .height('100%')
      .position(this.tabletWide() ? { x: this.winW - 360, y: 0 } : { x: 0, y: 0 })
      .justifyContent(this.detailFullScreen ? FlexAlign.Center : FlexAlign.End)
      .alignItems(this.detailFullScreen ? HorizontalAlign.End : HorizontalAlign.Center)
      .padding(this.detailFullScreen ? { right: 24, top: 8, bottom: 8 } : {})
      .backgroundColor(Color.Transparent)
      .clip(true)
      .zIndex(86)
      .hitTestBehavior(this.showFavPanel ? HitTestMode.Default : HitTestMode.None)
      .onClick((): void => {
        this.showFavPanel = false;
      })
    }
  }

  // 4. 选集全量面板（剧名标题 + 更新副标题 + 右上光感关闭 + 6 列网格）
  @Builder
  epSheet() {
    if (this.showEpPanel || this.epSheetProg > 0.01) {
      Column() {
        if (!this.detailFullScreen && !this.tabletWide()) {
          Column().width('100%').layoutWeight(1)
        }
        Column() {
          this.sheetHeader({title: this.detail.title.length > 0 ? this.detail.title : '选集', sub: (this.detail.updateText.length > 0 ? this.detail.updateText + ' · ' : '') + '共 ' + String(this.mainEps().length) + ' 集', onClose: (): void => {
            this.showEpPanel = false;
          }})
          Scroll() {
            Grid() {
              ForEach(this.mainEps(), (ep: Episode, idx: number) => {
                GridItem() {
                  Column({ space: 3 }) {
                    Text(String(idx + 1))
                      .fontSize(15)
                      .fontWeight(this.epIdx === idx ? FontWeight.Bold : FontWeight.Medium)
                      .fontColor(this.epIdx === idx ? Theme.ACCENT_TEXT : Theme.TEXT)
                  }
                  .width('100%')
                  .height(48)
                  .justifyContent(FlexAlign.Center)
                  .backgroundColor(this.epIdx === idx ? Theme.ACCENT : '#202B33')
                  .borderRadius(11)
                }
                .onClick((): void => {
                  this.selectEp(idx);
                  this.showEpPanel = false;
                })
              }, (ep: Episode, idx: number) => ep.token + '_grid_' + String(idx))
            }
            .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr')
            .columnsGap(10)
            .rowsGap(10)
            .width('100%')
            .padding({ left: 18, right: 18, bottom: this.bottomPad + 24 })
          }
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
          .layoutWeight(1)
        }
        .width(this.detailFullScreen ? 330 : (this.tabletWide() ? 360 : '100%'))
        .height(this.detailFullScreen ? '90%' : (this.tabletWide() ? '100%' : this.belowPlayerSheetHeightVp()))
        .backgroundColor(this.detailFullScreen ? '#D9141E26' : (this.tabletWide() ? '#0B1216' : '#131B22'))
        .borderRadius(this.detailFullScreen ? 18 : (this.tabletWide() ? 0 : { topLeft: 26, topRight: 26 }))
        .border(this.tabletWide() && !this.detailFullScreen ? { width: { left: 0.8 }, color: '#1D2B33' } : { width: 0.8, color: '#2A3A45' })
        .clip(true)
        .onClick((): void => {})
        .translate((this.detailFullScreen || this.tabletWide()) ? { x: (1 - this.epSheetProg) * 380, y: 0 } : { x: 0, y: (1 - this.epSheetProg) * (this.belowPlayerSheetHeightVp() + 60) })
        .opacity(this.epSheetProg)
      }
      .width(this.tabletWide() ? 360 : '100%')
      .height('100%')
      .position(this.tabletWide() ? { x: this.winW - 360, y: 0 } : { x: 0, y: 0 })
      .justifyContent(this.detailFullScreen ? FlexAlign.Center : FlexAlign.End)
      .alignItems(this.detailFullScreen ? HorizontalAlign.End : HorizontalAlign.Center)
      .padding(this.detailFullScreen ? { right: 24, top: 8, bottom: 8 } : {})
      .backgroundColor(Color.Transparent)
      .clip(true)
      .zIndex(84)
      .hitTestBehavior(this.showEpPanel ? HitTestMode.Default : HitTestMode.None)
      .onClick((): void => {
        this.showEpPanel = false;
      })
    }
  }

  // 5. 播放反馈面板（官方 6 预设分类 + 说明 + 提交接口）
  @Builder
  feedbackSheet() {
    if (this.showFeedbackPanel || this.feedbackSheetProg > 0.01) {
      Column() {
        if (!this.detailFullScreen && !this.tabletWide()) {
          Column().width('100%').layoutWeight(1)
        }
        Column() {
          this.sheetHeader({title: '播放体验反馈', sub: '选择类型后填写说明并提交（也可只选类型直接提交）', onClose: (): void => {
            this.showFeedbackPanel = false;
          }})
          Scroll() {
            Column({ space: 14 }) {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(issuePresets(), (p: IssuePreset) => {
                  Text(p.label)
                    .fontSize(13)
                    .fontColor(this.fbIssueType === p.id ? Theme.ACCENT : '#D4E1E5')
                    .backgroundColor(this.fbIssueType === p.id ? '#1B3B41' : '#212D35')
                    .border({ width: 1, color: this.fbIssueType === p.id ? Theme.ACCENT : '#2B3943' })
                    .borderRadius(18)
                    .padding({ left: 15, right: 15, top: 8, bottom: 8 })
                    .margin({ right: 9, bottom: 9 })
                    .onClick((): void => { this.fbIssueType = p.id; })
                }, (p: IssuePreset) => p.id)
              }
              .width('100%')

              TextArea({ placeholder: '补充说明（选填，最多 600 字）：例如哪一集无法播放、卡顿时间点…', text: this.fbText })
                .placeholderColor('#778E96')
                .fontSize(13)
                .fontColor(Theme.TEXT)
                .maxLength(600)
                .height(110)
                .backgroundColor('#202B33')
                .borderRadius(14)
                .padding(12)
                .width('100%')
                .onChange((v: string): void => { this.fbText = v; })

              Button(this.fbSubmitting ? '正在提交…' : '提交反馈')
                .width('100%')
                .height(44)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(Theme.ACCENT_TEXT)
                .backgroundColor(Theme.ACCENT)
                .borderRadius(22)
                .enabled(!this.fbSubmitting)
                .onClick((): void => { this.submitFeedback(); })
            }
            .width('100%')
            .padding({ left: 18, right: 18, bottom: this.bottomPad + 20 })
          }
          .scrollBar(BarState.Off)
          .align(Alignment.Top)
          .layoutWeight(1)
        }
        .width(this.detailFullScreen ? 330 : (this.tabletWide() ? 360 : '100%'))
        .height(this.detailFullScreen ? '80%' : (this.tabletWide() ? '100%' : this.belowPlayerSheetHeightVp()))
        .backgroundColor(this.detailFullScreen ? '#D9141E26' : (this.tabletWide() ? '#0B1216' : '#131B22'))
        .borderRadius(this.detailFullScreen ? 18 : (this.tabletWide() ? 0 : { topLeft: 26, topRight: 26 }))
        .border(this.tabletWide() && !this.detailFullScreen ? { width: { left: 0.8 }, color: '#1D2B33' } : { width: 0.8, color: '#2A3A45' })
        .clip(true)
        .onClick((): void => {})
        .translate((this.detailFullScreen || this.tabletWide()) ? { x: (1 - this.feedbackSheetProg) * 380, y: 0 } : { x: 0, y: (1 - this.feedbackSheetProg) * (this.belowPlayerSheetHeightVp() + 60) })
        .opacity(this.feedbackSheetProg)
      }
      .width(this.tabletWide() ? 360 : '100%')
      .height('100%')
      .position(this.tabletWide() ? { x: this.winW - 360, y: 0 } : { x: 0, y: 0 })
      .justifyContent(this.detailFullScreen ? FlexAlign.Center : FlexAlign.End)
      .alignItems(this.detailFullScreen ? HorizontalAlign.End : HorizontalAlign.Center)
      .padding(this.detailFullScreen ? { right: 24, top: 8, bottom: 8 } : {})
      .backgroundColor(Color.Transparent)
      .clip(true)
      .zIndex(86)
      .hitTestBehavior(this.showFeedbackPanel ? HitTestMode.Default : HitTestMode.None)
      .onClick((): void => {
        this.showFeedbackPanel = false;
      })
    }
  }

  // 6. 下载面板：缓存本集 / 多选选集批量缓存 / 选择清晰度线路 / 任务队列（进度、排队、取消、重试、删除、离线播放）
  private syncCurDl(): void {
    const t: DownloadTask | null = this.curDlTask();
    if (t === null) {
      this.dlCurStatus = '';
      this.dlCurPct = 0;
      this.dlCurText = '';
    } else {
      this.dlCurStatus = t.status;
      this.dlCurPct = t.status === 'downloading' ? this.dlPercent(t) : (t.status === 'done' ? 100 : 0);
      this.dlCurText = this.dlStatusText(t);
    }
  }

  private startSelected(): void {
    this.startBatch(this.dlEpSel.slice());
  }

  private startAllPending(): void {
    const all: number[] = [];
    for (let i = 0; i < this.dlEpStatuses.length; i++) {
      const st: string = this.dlEpStatuses[i];
      if (st !== 'done' && st !== 'downloading' && st !== 'queued') {
        all.push(i);
      }
    }
    if (all.length === 0) {
      this.toast('全部剧集都已缓存或正在缓存');
      return;
    }
    this.startBatch(all);
  }

  private dlEpChipText(i: number, st: string): string {
    const base: string = this.epTitleOf(i);
    if (st === 'done') {
      return base + ' ✓';
    }
    if (st === 'downloading') {
      const pct: number = i < this.dlEpPcts.length ? this.dlEpPcts[i] : 0;
      return base + ' ' + pct.toString() + '%';
    }
    if (st === 'queued') {
      return base + ' 排队';
    }
    if (st === 'failed') {
      return base + ' 失败';
    }
    return base;
  }

  private dlEpChipSel(i: number): boolean {
    return this.dlEpSel.indexOf(i) >= 0;
  }

  private dlEpChipFont(i: number, st: string): string {
    if (this.dlEpChipSel(i)) {
      return Theme.ACCENT_TEXT;
    }
    if (st === 'done') {
      return '#7FE3C8';
    }
    if (st === 'downloading') {
      return Theme.ACCENT;
    }
    if (st === 'failed') {
      return '#FF8A80';
    }
    if (st === 'queued') {
      return '#9BD3DE';
    }
    return '#D9ECF0';
  }

  private dlEpChipBg(i: number, st: string): string {
    if (this.dlEpChipSel(i)) {
      return Theme.ACCENT;
    }
    if (st === 'done') {
      return '#123028';
    }
    if (st === 'downloading') {
      return '#12262C';
    }
    if (st === 'failed') {
      return '#2A1A1E';
    }
    return '#1B262E';
  }

  private dlEpChipBorder(i: number, st: string): string {
    if (this.dlEpChipSel(i)) {
      return Theme.ACCENT;
    }
    if (st === 'done') {
      return '#2F8F7A';
    }
    if (st === 'downloading') {
      return '#67E8F9';
    }
    if (st === 'failed') {
      return '#7A3B3B';
    }
    return '#2A3A45';
  }

  @Builder
  dlEpChip(i: number, st: string) {
    Text(this.dlEpChipText(i, st))
      .fontSize(12)
      .fontColor(this.dlEpChipFont(i, st))
      .fontWeight(this.dlEpChipSel(i) ? FontWeight.Medium : FontWeight.Normal)
      .backgroundColor(this.dlEpChipBg(i, st))
      .border({ width: 1, color: this.dlEpChipBorder(i, st) })
      .borderRadius(10)
      .padding({ left: 10, right: 10, top: 7, bottom: 7 })
      .margin({ right: 8, bottom: 8 })
      .constraintSize({ maxWidth: 170 })
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .onClick((): void => { this.toggleEpSel(i); })
  }

  @Builder
  dlLinePill(label: string) {
    Text(label)
      .fontSize(12)
      .fontColor(this.dlLineLabel === label ? Theme.ACCENT_TEXT : '#C8D6DB')
      .fontWeight(this.dlLineLabel === label ? FontWeight.Medium : FontWeight.Normal)
      .backgroundColor(this.dlLineLabel === label ? Theme.ACCENT : '#1B262E')
      .border({ width: 1, color: this.dlLineLabel === label ? Theme.ACCENT : '#2A3A45' })
      .borderRadius(10)
      .padding({ left: 10, right: 10, top: 7, bottom: 7 })
      .margin({ right: 8, bottom: 8 })
      .maxLines(1)
      .onClick((): void => {
        this.dlLineLabel = label;
      })
  }

  @Builder
  dlTaskRow(t: DownloadTask) {
    Row({ space: 10 }) {
      Image(t.cover.length > 0 ? t.cover : this.coverUrl())
        .width(44)
        .height(62)
        .borderRadius(8)
        .objectFit(ImageFit.Cover)
        .backgroundColor('#1A252C')
      Column({ space: 4 }) {
        Text(t.title + ' · ' + this.dlEpLabel(t))
          .fontSize(13.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(this.dlStatusText(t))
          .fontSize(11.5)
          .fontColor(t.status === 'failed' ? '#FF8A80' : Theme.TEXT_3)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (t.status === 'downloading') {
          Progress({ value: this.dlPercent(t), total: 100, type: ProgressType.Linear })
            .width('100%')
            .height(4)
            .color(Theme.ACCENT)
            .backgroundColor('#243139')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (t.status === 'downloading' || t.status === 'queued') {
        Text('取消')
          .fontSize(12.5)
          .fontColor('#FFB4A8')
          .padding({ left: 8, right: 8, top: 8, bottom: 8 })
          .onClick((): void => {
            DownloadStore.cancel(t.id);
            this.refreshDl();
          })
      } else if (t.status === 'done') {
        Row({ space: 2 }) {
          Text('播放')
            .fontSize(12.5)
            .fontColor(Theme.ACCENT)
            .padding({ left: 6, right: 6, top: 8, bottom: 8 })
            .onClick((): void => { this.playDownloaded(t); })
          Text('删除')
            .fontSize(12.5)
            .fontColor('#FF8A8A')
            .padding({ left: 6, right: 6, top: 8, bottom: 8 })
            .onClick((): void => {
              DownloadStore.remove(t.id);
              this.refreshDl();
            })
        }
      } else {
        Row({ space: 2 }) {
          Text('重试')
            .fontSize(12.5)
            .fontColor(Theme.ACCENT)
            .padding({ left: 6, right: 6, top: 8, bottom: 8 })
            .onClick((): void => {
              DownloadStore.retry(t.id);
              this.refreshDl();
            })
          Text('删除')
            .fontSize(12.5)
            .fontColor('#FF8A8A')
            .padding({ left: 6, right: 6, top: 8, bottom: 8 })
            .onClick((): void => {
              DownloadStore.remove(t.id);
              this.refreshDl();
            })
        }
      }
    }
    .width('100%')
    .padding(10)
    .borderRadius(12)
    .backgroundColor('#141E25')
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  downloadSheet() {
    if (this.showDownloadPanel) {
      Column() {
        Column() {
          this.sheetHeader({
            title: '缓存与下载',
            sub: '当前剧集：' + this.curEpLabel() + ' · 线路：' + (this.lineLabel.length > 0 ? this.lineLabel : '解析中'),
            onClose: (): void => {
              this.showDownloadPanel = false;
            }
          })
          Scroll() {
            Column({ space: 12 }) {
              // ===== 当前集卡片 =====
              Row({ space: 12 }) {
                Image(this.coverUrl())
                  .width(62)
                  .height(88)
                  .borderRadius(10)
                  .objectFit(ImageFit.Cover)
                  .backgroundColor('#1A252C')
                Column({ space: 6 }) {
                  Text(this.detail.title)
                    .fontSize(15)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Theme.TEXT)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(this.curEpLabel() + ' · ' + (this.lineLabel.length > 0 ? this.lineLabel : '默认线路'))
                    .fontSize(12)
                    .fontColor(Theme.TEXT_2)
                    .maxLines(1)
                  if (this.dlCurStatus === 'downloading') {
                    Text('正在缓存 ' + this.dlCurPct.toString() + '%')
                      .fontSize(12)
                      .fontColor(Theme.ACCENT)
                  } else if (this.dlCurStatus === 'queued') {
                    Text('排队等待中')
                      .fontSize(12)
                      .fontColor('#9BD3DE')
                  } else if (this.dlCurStatus === 'done') {
                    Text(this.dlCurText)
                      .fontSize(12)
                      .fontColor(Theme.ACCENT)
                  } else if (this.dlCurStatus === 'failed') {
                    Text(this.dlCurText.indexOf('下载') >= 0 ? this.dlCurText : ('下载失败：' + this.dlCurText))
                      .fontSize(12)
                      .fontColor('#FF8A80')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  } else {
                    Text('尚未缓存，可缓存后离线观看')
                      .fontSize(12)
                      .fontColor(Theme.TEXT_3)
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')
              .padding(12)
              .borderRadius(14)
              .backgroundColor('#18222A')
              .alignItems(VerticalAlign.Center)

              // ===== 当前集下载进度 / 操作 =====
              if (this.dlCurStatus === 'downloading') {
                Column({ space: 8 }) {
                  Progress({ value: this.dlCurPct, total: 100, type: ProgressType.Linear })
                    .width('100%')
                    .height(5)
                    .color(Theme.ACCENT)
                    .backgroundColor('#243139')
                  Row() {
                    Text(this.dlCurText)
                      .fontSize(11.5)
                      .fontColor(Theme.TEXT_3)
                      .layoutWeight(1)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text('取消下载')
                      .fontSize(12.5)
                      .fontColor('#FFB4A8')
                      .padding({ left: 10, right: 2, top: 6, bottom: 6 })
                      .onClick((): void => {
                        const t: DownloadTask | null = this.curDlTask();
                        if (t !== null) {
                          DownloadStore.cancel(t.id);
                        }
                        this.refreshDl();
                      })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)
                }
                .width('100%')
                .padding({ left: 12, right: 12, top: 10, bottom: 8 })
                .borderRadius(12)
                .backgroundColor('#141E25')
              } else if (this.dlCurStatus === 'queued') {
                Row({ space: 10 }) {
                  Text('排队等待中，前面任务完成后自动开始')
                    .fontSize(12.5)
                    .fontColor('#9BD3DE')
                    .layoutWeight(1)
                  Text('取消排队')
                    .fontSize(12.5)
                    .fontColor('#FFB4A8')
                    .padding({ left: 8, right: 4, top: 6, bottom: 6 })
                    .onClick((): void => {
                      const t: DownloadTask | null = this.curDlTask();
                      if (t !== null) {
                        DownloadStore.cancel(t.id);
                      }
                      this.refreshDl();
                    })
                }
                .width('100%')
                .padding({ left: 12, right: 12, top: 10, bottom: 10 })
                .borderRadius(12)
                .backgroundColor('#141E25')
                .alignItems(VerticalAlign.Center)
              } else if (this.dlCurStatus === 'done') {
                Row({ space: 10 }) {
                  Button('离线播放')
                    .height(42)
                    .layoutWeight(1)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(Theme.ACCENT_TEXT)
                    .backgroundColor(Theme.ACCENT)
                    .borderRadius(21)
                    .onClick((): void => {
                      const t: DownloadTask | null = this.curDlTask();
                      if (t !== null) {
                        this.playDownloaded(t);
                      }
                    })
                  Button('删除缓存')
                    .height(42)
                    .layoutWeight(1)
                    .fontSize(14)
                    .fontColor(Theme.TEXT)
                    .backgroundColor('#26323B')
                    .borderRadius(21)
                    .onClick((): void => {
                      const t: DownloadTask | null = this.curDlTask();
                      if (t !== null) {
                        DownloadStore.remove(t.id);
                      }
                      this.refreshDl();
                    })
                }
                .width('100%')
              } else if (this.dlCurStatus === 'failed') {
                Row({ space: 10 }) {
                  Button('重试下载')
                    .height(42)
                    .layoutWeight(1)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(Theme.ACCENT_TEXT)
                    .backgroundColor(Theme.ACCENT)
                    .borderRadius(21)
                    .onClick((): void => {
                      const t: DownloadTask | null = this.curDlTask();
                      if (t !== null) {
                        DownloadStore.retry(t.id);
                      }
                      this.refreshDl();
                    })
                  Button('删除任务')
                    .height(42)
                    .layoutWeight(1)
                    .fontSize(14)
                    .fontColor(Theme.TEXT)
                    .backgroundColor('#26323B')
                    .borderRadius(21)
                    .onClick((): void => {
                      const t: DownloadTask | null = this.curDlTask();
                      if (t !== null) {
                        DownloadStore.remove(t.id);
                      }
                      this.refreshDl();
                    })
                }
                .width('100%')
              } else {
                Button('缓存本集到本地')
                  .width('100%')
                  .height(44)
                  .fontSize(14.5)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Theme.ACCENT_TEXT)
                  .backgroundColor(Theme.ACCENT)
                  .borderRadius(22)
                  .onClick((): void => { this.startDownload(); })
              }

              // ===== 清晰度 / 线路选择（多线路时显示） =====
              if (this.dlLineLabels.length > 1) {
                Column({ space: 8 }) {
                  Text('下载线路 / 清晰度')
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(Theme.TEXT_2)
                    .width('100%')
                  Flex({ wrap: FlexWrap.Wrap }) {
                    this.dlLinePill('跟随当前(' + (this.lineLabel.length > 0 ? this.lineLabel : '默认') + ')')
                    ForEach(this.dlLineLabels, (lb: string) => {
                      this.dlLinePill(lb)
                    }, (lb: string): string => 'dl_' + lb + '_' + this.dlLineLabel)
                  }
                  .width('100%')
                }
                .width('100%')
                .padding({ left: 12, right: 12, top: 10, bottom: 2 })
                .borderRadius(12)
                .backgroundColor('#101A21')
              }

              // ===== 选集下载 =====
              if (this.dlEpStatuses.length > 1) {
                Column({ space: 6 }) {
                  Row() {
                    Text('选集下载（可多选）')
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(Theme.TEXT_2)
                    Blank()
                    Text('全选未缓存')
                      .fontSize(12.5)
                      .fontColor(Theme.ACCENT)
                      .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                      .onClick((): void => { this.selectAllPending(); })
                    Text('清空')
                      .fontSize(12.5)
                      .fontColor(Theme.TEXT_3)
                      .padding({ left: 8, right: 2, top: 4, bottom: 4 })
                      .onClick((): void => { this.dlEpSel = []; })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  Flex({ wrap: FlexWrap.Wrap }) {
                    ForEach(this.dlEpStatuses, (st: string, i: number) => {
                      this.dlEpChip(i, st)
                    }, (st: string, i: number): string => 'ep_' + String(i) + '_' + st + '_' +
                      String(i < this.dlEpPcts.length ? this.dlEpPcts[i] : 0) + '_' + String(this.dlEpChipSel(i) ? '1' : '0'))
                  }
                  .width('100%')

                  Row({ space: 10 }) {
                    Button(this.dlBusy ? (this.dlBatchText.length > 0 ? this.dlBatchText : '正在解析线路…')
                      : ('缓存已选 ' + this.dlEpSel.length.toString() + ' 集'))
                      .height(42)
                      .layoutWeight(1)
                      .fontSize(13.5)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(Theme.ACCENT_TEXT)
                      .backgroundColor(this.dlBusy || this.dlEpSel.length === 0 ? '#3A555C' : Theme.ACCENT)
                      .borderRadius(21)
                      .enabled(!this.dlBusy && this.dlEpSel.length > 0)
                      .onClick((): void => { this.startSelected(); })
                    Button(this.dlBusy ? '解析中…' : '缓存全集')
                      .height(42)
                      .layoutWeight(1)
                      .fontSize(13.5)
                      .fontColor(Theme.TEXT)
                      .backgroundColor('#26323B')
                      .borderRadius(21)
                      .enabled(!this.dlBusy)
                      .onClick((): void => { this.startAllPending(); })
                  }
                  .width('100%')
                  .margin({ top: 2 })
                }
                .width('100%')
                .padding(12)
                .borderRadius(12)
                .backgroundColor('#101A21')
              }

              // ===== 本片全部缓存任务 =====
              if (this.dlTasks.length > 0) {
                Text('本片缓存任务')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Theme.TEXT_2)
                  .width('100%')
                  .margin({ top: 4 })
                ForEach(this.dlTasks, (t: DownloadTask) => {
                  this.dlTaskRow(t)
                }, (t: DownloadTask): string => t.id + '_' + t.status + '_' + String(this.dlTick))
              }

              // ===== 辅助操作 =====
              Row({ space: 10 }) {
                Button('复制下载地址')
                  .height(40)
                  .layoutWeight(1)
                  .fontSize(13)
                  .fontColor(Theme.TEXT)
                  .backgroundColor('#1D2932')
                  .borderRadius(20)
                  .onClick((): void => { this.copyDownloadUrl(); })
                Button('本地/下载 管理')
                  .height(40)
                  .layoutWeight(1)
                  .fontSize(13)
                  .fontColor(Theme.TEXT)
                  .backgroundColor('#1D2932')
                  .borderRadius(20)
                  .onClick((): void => {
                    this.showDownloadPanel = false;
                    Router.pushSub('local');
                  })
              }
              .width('100%')
              .margin({ top: 2 })
            }
            .width('100%')
            .padding({ left: 16, right: 16, bottom: this.bottomPad + 24 })
          }
          .layoutWeight(1)
          .scrollBar(BarState.Off)
          .align(Alignment.Top)
        }
        .width(this.tabletWide() ? 360 : '100%')
        .height(this.tabletWide() ? '100%' : '82%')
        .backgroundColor(this.tabletWide() ? '#0B1216' : '#131B22')
        .borderRadius(this.tabletWide() ? 0 : { topLeft: 24, topRight: 24 })
        .border(this.tabletWide() ? { width: { left: 0.8 }, color: '#1D2B33' } : { width: { top: 0.8 }, color: '#2A3A45' })
        .onClick((): void => {})
      }
      .width(this.tabletWide() ? 360 : '100%')
      .height('100%')
      .position(this.tabletWide() ? { x: this.winW - 360, y: 0 } : { x: 0, y: 0 })
      .justifyContent(FlexAlign.End)
      .backgroundColor(this.tabletWide() ? Color.Transparent : '#8A000000')
      .zIndex(87)
      .transition(this.tabletWide() ? TransitionEffect.translate({ x: 380 }) : TransitionEffect.translate({ y: 200 }))
      .onClick((): void => {
        this.showDownloadPanel = false;
      })
    }
  }
  @Builder
  settingPill(p: PillParam) {
    Text(p.label)
      .fontSize(13)
      .fontColor(p.active ? Theme.ACCENT_TEXT : Theme.TEXT)
      .fontWeight(p.active ? FontWeight.Medium : FontWeight.Normal)
      .backgroundColor(p.active ? Theme.ACCENT : '#222E37')
      .borderRadius(18)
      .padding({ left: 15, right: 15, top: 7, bottom: 7 })
      .margin({ right: 8, bottom: 8 })
      .onClick(p.onTapFn)
  }

  @Builder
  settingSwitchRow(p: SwitchRowParam) {
    Row() {
      Column({ space: 3 }) {
        Text(p.title).fontSize(14.5).fontColor(Theme.TEXT).fontWeight(FontWeight.Medium)
        if (p.sub.length > 0) {
          Text(p.sub).fontSize(11).fontColor(Theme.TEXT_3)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: p.isOn })
        .selectedColor(Theme.ACCENT)
        .onChange(p.onChangeFn)
    }
    .width('100%')
    .padding({ top: 10, bottom: 10 })
  }

  // 7. 四点面板：安卓原生「播放设置 / 弹幕设置 / AI 画质增强」三大功能组
  //    非全屏时与简介/选集一致：底部深色大圆角二级面板 + 上滑渐显动画；全屏保持右侧悬浮卡片
  @Builder
  playerSettingsSheet() {
    if (this.showPlayerSettings || this.settingsSheetProg > 0.01) {
      Column() {
        Column() {
          this.sheetHeader({title: '播放与画面设置', sub: this.detail.title + ' · 当前 ' + this.speedMult.toString() + 'x', onClose: (): void => {
            this.showPlayerSettings = false;
          }})
          // 三个安卓功能分组页签
          Row({ space: 8 }) {
            Text('播放设置')
              .fontSize(13)
              .fontColor(this.playerTab === 'play' ? Theme.ACCENT_TEXT : '#C8D6DB')
              .backgroundColor(this.playerTab === 'play' ? Theme.ACCENT : '#202C34')
              .borderRadius(17).padding({ left: 14, right: 14, top: 6, bottom: 6 })
              .onClick((): void => { this.playerTab = 'play'; })
            if (!this.detailFullScreen) {
              Text('弹幕设置')
                .fontSize(13)
                .fontColor(this.playerTab === 'dm' ? Theme.ACCENT_TEXT : '#C8D6DB')
                .backgroundColor(this.playerTab === 'dm' ? Theme.ACCENT : '#202C34')
                .borderRadius(17).padding({ left: 14, right: 14, top: 6, bottom: 6 })
                .onClick((): void => { this.playerTab = 'dm'; })
            }
            Text('AI画质增强')
              .fontSize(13)
              .fontColor(this.playerTab === 'ai' ? Theme.ACCENT_TEXT : '#C8D6DB')
              .backgroundColor(this.playerTab === 'ai' ? Theme.ACCENT : '#202C34')
              .borderRadius(17).padding({ left: 14, right: 14, top: 6, bottom: 6 })
              .onClick((): void => { this.playerTab = 'ai'; })
          }
          .width('100%')
          .padding({ left: 18, right: 18, bottom: 10 })

          Scroll() {
            Column() {
              if (this.playerTab === 'play') {
                Column({ space: 6 }) {
                  Text('播放倍速').fontSize(13).fontColor(Theme.TEXT_2).width('100%').margin({ top: 6 })
                  Flex({ wrap: FlexWrap.Wrap }) {
                    this.settingPill({label: '0.75x', active: Math.abs(this.speedMult - 0.75) < 0.01, onTapFn: (): void => { this.cycleSpeedValue(0.75); }})
                    this.settingPill({label: '1.0x', active: Math.abs(this.speedMult - 1) < 0.01, onTapFn: (): void => { this.cycleSpeedValue(1); }})
                    this.settingPill({label: '1.25x', active: Math.abs(this.speedMult - 1.25) < 0.01, onTapFn: (): void => { this.cycleSpeedValue(1.25); }})
                    this.settingPill({label: '1.5x', active: Math.abs(this.speedMult - 1.5) < 0.01, onTapFn: (): void => { this.cycleSpeedValue(1.5); }})
                    this.settingPill({label: '2.0x', active: Math.abs(this.speedMult - 2) < 0.01, onTapFn: (): void => { this.cycleSpeedValue(2); }})
                    this.settingPill({label: '3.0x', active: Math.abs(this.speedMult - 3) < 0.01, onTapFn: (): void => { this.cycleSpeedValue(3); }})
                  }
                  Text('长按倍速').fontSize(13).fontColor(Theme.TEXT_2).width('100%').margin({ top: 8 })
                  Flex({ wrap: FlexWrap.Wrap }) {
                    this.settingPill({label: '1.5x', active: Math.abs(this.longPressSpeed - 1.5) < 0.01, onTapFn: (): void => { this.setLongPressSpeed(1.5); }})
                    this.settingPill({label: '2.0x', active: Math.abs(this.longPressSpeed - 2) < 0.01, onTapFn: (): void => { this.setLongPressSpeed(2); }})
                    this.settingPill({label: '3.0x', active: Math.abs(this.longPressSpeed - 3) < 0.01, onTapFn: (): void => { this.setLongPressSpeed(3); }})
                  }
                  Text('长按画面按所选倍速快进，松开恢复原倍速（默认 3.0x）').fontSize(11).fontColor(Theme.TEXT_3).width('100%').margin({ top: 2 })
                  Text('画面比例').fontSize(13).fontColor(Theme.TEXT_2).width('100%').margin({ top: 8 })
                  Flex({ wrap: FlexWrap.Wrap }) {
                    this.settingPill({label: '适应', active: this.ratioMode === 'fit', onTapFn: (): void => { this.setRatioMode('fit'); }})
                    this.settingPill({label: '填满', active: this.ratioMode === 'fill', onTapFn: (): void => { this.setRatioMode('fill'); }})
                    this.settingPill({label: '拉伸', active: this.ratioMode === 'stretch', onTapFn: (): void => { this.setRatioMode('stretch'); }})
                  }
                  this.settingSwitchRow({title: '跳过片头', sub: '检测到片头信息时自动跳过', isOn: this.skipIntroOn, onChangeFn: (v: boolean): void => { this.toggleSkipIntro(v); }})
                  this.settingSwitchRow({title: '跳过片尾', sub: '临近片尾时自动播放下一集', isOn: this.skipOutroOn, onChangeFn: (v: boolean): void => { this.toggleSkipOutro(v); }})
                  this.settingSwitchRow({title: '自动连播下一集', sub: '当前集播放完毕后自动切下一集', isOn: this.autoPlayNext, onChangeFn: (v: boolean): void => { this.autoPlayNext = v; }})
                  Text('定时关闭').fontSize(13).fontColor(Theme.TEXT_2).width('100%').margin({ top: 8 })
                  Flex({ wrap: FlexWrap.Wrap }) {
                    this.settingPill({label: '关闭', active: this.sleepTimerMin === 0, onTapFn: (): void => { this.setSleepTimer(0); }})
                    this.settingPill({label: '15分钟', active: this.sleepTimerMin === 15, onTapFn: (): void => { this.setSleepTimer(15); }})
                    this.settingPill({label: '30分钟', active: this.sleepTimerMin === 30, onTapFn: (): void => { this.setSleepTimer(30); }})
                    this.settingPill({label: '60分钟', active: this.sleepTimerMin === 60, onTapFn: (): void => { this.setSleepTimer(60); }})
                  }
                  Button('锁定播放器')
                    .width('100%').height(42).fontSize(14).fontColor(Theme.TEXT).backgroundColor('#26333D').borderRadius(21)
                    .margin({ top: 10 })
                    .onClick((): void => {
                      this.ctrlLocked = true;
                      this.showPlayerSettings = false;
                      this.toast('播放器已锁定，点击画面后按解锁圆钮解除');
                    })
                }
                .alignItems(HorizontalAlign.Start)
                .width('100%')
              } else if (this.playerTab === 'dm') {
                Column({ space: 8 }) {
                  this.settingSwitchRow({title: '开启弹幕', sub: '开启后弹幕将从播放器画面上方飘过', isOn: this.danmakuOn, onChangeFn: (v: boolean): void => { this.setDanmakuEnabled(v); }})
                  Text('弹幕字重').fontSize(13).fontColor(Theme.TEXT_2).width('100%').margin({ top: 6 })
                  Flex({ wrap: FlexWrap.Wrap }) {
                    this.settingPill({label: '纤细', active: this.danmakuWeight === '纤细', onTapFn: (): void => { this.danmakuWeight = '纤细'; }})
                    this.settingPill({label: '标准', active: this.danmakuWeight === '标准', onTapFn: (): void => { this.danmakuWeight = '标准'; }})
                    this.settingPill({label: '加粗', active: this.danmakuWeight === '加粗', onTapFn: (): void => { this.danmakuWeight = '加粗'; }})
                  }
                  Text('弹幕速度').fontSize(13).fontColor(Theme.TEXT_2).width('100%').margin({ top: 6 })
                  Flex({ wrap: FlexWrap.Wrap }) {
                    this.settingPill({label: '较慢', active: this.danmakuSpeed === '较慢', onTapFn: (): void => { this.danmakuSpeed = '较慢'; }})
                    this.settingPill({label: '标准', active: this.danmakuSpeed === '标准', onTapFn: (): void => { this.danmakuSpeed = '标准'; }})
                    this.settingPill({label: '较快', active: this.danmakuSpeed === '较快', onTapFn: (): void => { this.danmakuSpeed = '较快'; }})
                    this.settingPill({label: '极快', active: this.danmakuSpeed === '极快', onTapFn: (): void => { this.danmakuSpeed = '极快'; }})
                  }
                  Text('发送弹幕').fontSize(13).fontColor(Theme.TEXT_2).width('100%').margin({ top: 8 })
                  Row({ space: 10 }) {
                    TextInput({ placeholder: '发条弹幕', text: this.danmakuDraft })
                      .placeholderColor('#778E96').fontSize(13).fontColor(Theme.TEXT)
                      .maxLength(40).height(40).backgroundColor('#202B33').borderRadius(20)
                      .layoutWeight(1)
                      .onChange((v: string): void => { this.danmakuDraft = v; })
                    Button('发送弹幕')
                      .height(38).fontSize(13).fontColor(Theme.ACCENT_TEXT).backgroundColor(Theme.ACCENT).borderRadius(19)
                      .onClick((): void => { this.sendDanmakuFromPanel(); })
                  }
                  .width('100%')
                }
                .alignItems(HorizontalAlign.Start)
                .width('100%')
              } else {
                Column({ space: 12 }) {
                  Row({ space: 12 }) {
                    Stack({ alignContent: Alignment.Center }) {
                      Image($r('app.media.ic_chip_star')).width(24).height(24).fillColor(Theme.ACCENT_TEXT)
                    }
                    .width(44).height(44).borderRadius(12).backgroundColor(Theme.ACCENT)
                    Column({ space: 3 }) {
                      Text('AI 画质增强').fontSize(16).fontWeight(FontWeight.Bold).fontColor(Theme.TEXT)
                      Text('正在准备清晰画面 · 提升对比度、锐度与色彩层次').fontSize(11.5).fontColor(Theme.TEXT_3)
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                  }
                  .width('100%')
                  this.settingSwitchRow({title: 'AI 画质增强开关', sub: '关闭后立即恢复原始画面参数', isOn: this.aiEnhanceOn, onChangeFn: (v: boolean): void => { this.setAiEnhance(v); }})
                  Text('增强档位').fontSize(13).fontColor(Theme.TEXT_2).width('100%').margin({ top: 6 })
                  Flex({ wrap: FlexWrap.Wrap }) {
                    this.settingPill({label: '标准增强', active: this.aiEnhanceOn && this.aiEnhanceLevel === 1, onTapFn: (): void => {
                      this.aiEnhanceLevel = 1;
                      this.setAiEnhance(true);
                    }})
                    this.settingPill({label: '深度增强', active: this.aiEnhanceOn && this.aiEnhanceLevel === 2, onTapFn: (): void => {
                      this.aiEnhanceLevel = 2;
                      this.setAiEnhance(true);
                    }})
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .width('100%')
              }
            }
            .width('100%')
            .padding({ left: 18, right: 18, bottom: this.bottomPad + 24 })
          }
          .scrollBar(BarState.Off)
          .layoutWeight(1)
        }
        .width(this.detailFullScreen ? 330 : (this.tabletWide() ? 360 : '100%'))
        .height(this.detailFullScreen ? '90%' : (this.tabletWide() ? '100%' : this.belowPlayerSheetHeightVp()))
        .backgroundColor(this.detailFullScreen ? '#D9141E26' : (this.tabletWide() ? '#0B1216' : '#131B22'))
        .borderRadius(this.detailFullScreen ? 18 : (this.tabletWide() ? 0 : { topLeft: 26, topRight: 26 }))
        .border(this.tabletWide() && !this.detailFullScreen ? { width: { left: 0.8 }, color: '#1D2B33' } : { width: 0.8, color: '#2A3A45' })
        .clip(true)
        .onClick((): void => {})
        .translate(this.detailFullScreen ? { x: 0, y: 0 } : (this.tabletWide() ? { x: (1 - this.settingsSheetProg) * 380, y: 0 } : { x: 0, y: (1 - this.settingsSheetProg) * (this.belowPlayerSheetHeightVp() + 60) }))
        .opacity(this.detailFullScreen ? 1 : this.settingsSheetProg)
      }
      .width(this.tabletWide() ? 360 : '100%')
      .height('100%')
      .position(this.tabletWide() ? { x: this.winW - 360, y: 0 } : { x: 0, y: 0 })
      .justifyContent(this.detailFullScreen ? FlexAlign.Center : FlexAlign.End)
      .alignItems(this.detailFullScreen ? HorizontalAlign.End : HorizontalAlign.Center)
      .padding(this.detailFullScreen ? { right: 24, top: 8, bottom: 8 } : {})
      .backgroundColor(this.detailFullScreen ? '#26000000' : Color.Transparent)
      .clip(true)
      .zIndex(88)
      .hitTestBehavior(this.showPlayerSettings ? HitTestMode.Default : HitTestMode.None)
      .onClick((): void => {
        this.showPlayerSettings = false;
      })
    }
  }

  // 弹幕设置独立面板（从底部第二个「弹⚙」打开；全屏时右侧微透悬浮卡片，不放进四点）
  @Builder
  dmSettingsPanel() {
    if (this.showDmSettings) {
      Column() {
        Column() {
          this.sheetHeader({title: '弹幕设置', sub: this.detail.title, onClose: (): void => {
            this.showDmSettings = false;
          }})
          Scroll() {
            Column({ space: 8 }) {
              this.settingSwitchRow({title: '开启弹幕', sub: '开启后弹幕将从播放器画面上方飘过', isOn: this.danmakuOn, onChangeFn: (v: boolean): void => { this.setDanmakuEnabled(v); }})
              Row() {
                Text('不透明度').fontSize(13).fontColor(Theme.TEXT_2).layoutWeight(1)
                Text(this.dmOpacityVal.toString() + '%').fontSize(12).fontColor(Theme.ACCENT)
              }
              .width('100%')
              Slider({ value: this.dmOpacityVal, min: 20, max: 100, step: 5 })
                .selectedColor(Theme.ACCENT)
                .trackColor('#44FFFFFF')
                .blockColor('#FFFFFF')
                .onChange((val: number): void => { this.dmOpacityVal = Math.round(val); })
              Text('弹幕字重').fontSize(13).fontColor(Theme.TEXT_2).width('100%').margin({ top: 4 })
              Flex({ wrap: FlexWrap.Wrap }) {
                this.settingPill({label: '纤细', active: this.danmakuWeight === '纤细', onTapFn: (): void => { this.danmakuWeight = '纤细'; }})
                this.settingPill({label: '标准', active: this.danmakuWeight === '标准', onTapFn: (): void => { this.danmakuWeight = '标准'; }})
                this.settingPill({label: '加粗', active: this.danmakuWeight === '加粗', onTapFn: (): void => { this.danmakuWeight = '加粗'; }})
              }
              Text('弹幕速度').fontSize(13).fontColor(Theme.TEXT_2).width('100%').margin({ top: 4 })
              Flex({ wrap: FlexWrap.Wrap }) {
                this.settingPill({label: '较慢', active: this.danmakuSpeed === '较慢', onTapFn: (): void => { this.danmakuSpeed = '较慢'; }})
                this.settingPill({label: '标准', active: this.danmakuSpeed === '标准', onTapFn: (): void => { this.danmakuSpeed = '标准'; }})
                this.settingPill({label: '较快', active: this.danmakuSpeed === '较快', onTapFn: (): void => { this.danmakuSpeed = '较快'; }})
                this.settingPill({label: '极快', active: this.danmakuSpeed === '极快', onTapFn: (): void => { this.danmakuSpeed = '极快'; }})
              }
              Button('恢复默认')
                .width('100%').height(38).fontSize(13).fontColor(Theme.ACCENT_TEXT).backgroundColor(Theme.ACCENT).borderRadius(19)
                .margin({ top: 10 })
                .onClick((): void => {
                  this.danmakuWeight = '标准';
                  this.danmakuSpeed = '标准';
                  this.dmOpacityVal = 100;
                  this.setDanmakuEnabled(true);
                })
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')
            .padding({ left: 18, right: 18, bottom: 18 })
          }
          .scrollBar(BarState.Off)
          .layoutWeight(1)
        }
        .width(this.detailFullScreen ? 290 : (this.tabletWide() ? 360 : '100%'))
        .height(this.detailFullScreen ? '88%' : (this.tabletWide() ? '100%' : '62%'))
        .backgroundColor(this.detailFullScreen ? '#D9141E26' : (this.tabletWide() ? '#0B1216' : '#131B22'))
        .borderRadius(this.detailFullScreen ? 18 : (this.tabletWide() ? 0 : { topLeft: 24, topRight: 24 }))
        .border(this.tabletWide() && !this.detailFullScreen ? { width: { left: 0.8 }, color: '#1D2B33' } : { width: 0.8, color: '#2A3A45' })
        .clip(true)
        .onClick((): void => {})
      }
      .width(this.tabletWide() ? 360 : '100%')
      .height('100%')
      .position(this.tabletWide() ? { x: this.winW - 360, y: 0 } : { x: 0, y: 0 })
      .justifyContent(FlexAlign.Center)
      .alignItems(this.detailFullScreen ? HorizontalAlign.End : HorizontalAlign.Center)
      .padding(this.detailFullScreen ? { right: 24, top: 8, bottom: 8 } : {})
      .backgroundColor(this.tabletWide() ? Color.Transparent : '#26000000')
      .zIndex(89)
      .onClick((): void => { this.showDmSettings = false; })
    }
  }
}
