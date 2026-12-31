// AI智能搜索（搜剧影视 官方聊天式界面，深色鸿蒙主题适配）：
// 对话流（用户右侧气泡 + AI 状态胶囊/回复文本/相关结果分组与影片横卡）+ 底部词元状态条与快速/智能切换输入面板。
// 已按用户要求彻底去除官方页面中的「官方靠谱推荐」等一切广告内容，仅展示真实影片结果。
import { Theme } from '../common/Theme';
import { Router } from '../common/Router';
import { HdsGlassScaffold, GlassCircle } from '../common/HdsGlass';
import { promptAction } from '@kit.ArkUI';
import { AccountApi, PlaylistSummary, ThreadSummary } from '../data/AccountApi';
import { AiChatApi, AiMovieItem, AiResultGroup } from '../data/AiChatApi';
import { ApiException } from '../core/net/SouJuHttp';
import { LevelBadge } from '../components/LevelBadge';
import { DiagLog } from '../data/DiagLog';
import { SettingsStore } from '../data/SettingsStore';
import { common } from '@kit.AbilityKit';

class ChatMsg {
  id: string = '';
  ver: number = 0;
  isUser: boolean = false;
  text: string = '';
  displayText: string = '';
  loading: boolean = false;
  failed: boolean = false;
  statusText: string = '';
  groups: AiResultGroup[] = [];
  selectedGroup: number = 0;
  collapsed: boolean = false;
  showAll: boolean = false;
  totalCount: number = 0;
  tokensUsed: number = -2; // -2 不显示，-1 未同步，0 快速模式不消耗词元，>0 消耗词元数
  followUps: string[] = [];
  query: string = '';
  canResendCards: boolean = false;
}

function fmtTokensUsed(n: number): string {
  if (n === -1) {
    return '消耗词元待同步';
  }
  if (n === 0) {
    return '快速检索 · 不消耗词元';
  }
  if (n >= 10000) {
    const w: number = n / 10000;
    return '消耗 ' + (Math.abs(w - Math.round(w)) < 0.05 ? w.toFixed(0) : w.toFixed(1)) + '万 词元';
  }
  return '消耗 ' + String(n) + ' 词元';
}

@Component
struct AiResultCard {
  @Prop item: AiMovieItem;
  onAdd: (item: AiMovieItem) => void = (_item: AiMovieItem): void => {};

  build() {
    Row() {
      Image(this.item.posterUrl.length > 0 ? this.item.posterUrl : $r('app.media.ic_film'))
        .width(78)
        .height(106)
        .borderRadius(8)
        .objectFit(ImageFit.Cover)
        .backgroundColor('#162228')
        .flexShrink(0)

      Column() {
        Row({ space: 6 }) {
          Text(this.item.title)
            .fontSize(15.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(Theme.TEXT)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Image($r('app.media.ic_info'))
            .width(14)
            .height(14)
            .opacity(0.55)
            .flexShrink(0)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Text((this.item.year > 0 ? String(this.item.year) + ' · ' : '') + this.item.kindLabel +
          (this.item.area.length > 0 ? ' · ' + this.item.area : ''))
          .fontSize(11.5)
          .fontColor(Theme.TEXT_2)
          .maxLines(1)
          .margin({ top: 4 })

        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.item.genres.slice(0, 2), (g: string) => {
            Text(g)
              .fontSize(9.5)
              .fontColor('#B8F4FBFF')
              .padding({ left: 5, right: 5, top: 2, bottom: 2 })
              .backgroundColor('#1467E8F9')
              .borderRadius(4)
              .margin({ right: 5, top: 5 })
          }, (g: string) => g)
          if (this.item.language.length > 0) {
            Text(this.item.language)
              .fontSize(9.5)
              .fontColor('#B8F4FBFF')
              .padding({ left: 5, right: 5, top: 2, bottom: 2 })
              .backgroundColor('#1467E8F9')
              .borderRadius(4)
              .margin({ right: 5, top: 5 })
          }
        }
        .width('100%')
        .margin({ top: 1 })

        Row({ space: 8 }) {
          Row({ space: 4 }) {
            Text('+')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor('#D8F4FBFF')
            Text('片单')
              .fontSize(11.5)
              .fontColor('#D8F4FBFF')
          }
          .padding({ left: 12, right: 12, top: 5, bottom: 5 })
          .borderRadius(16)
          .border({ width: 1, color: '#3367E8F9' })
          .backgroundColor('#0D1B20')
          .onClick((): void => {
            this.onAdd(this.item);
          })

          Row({ space: 4 }) {
            Text('▷')
              .fontSize(11)
              .fontColor(Theme.ACCENT_TEXT)
            Text('播放')
              .fontSize(11.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(Theme.ACCENT_TEXT)
          }
          .padding({ left: 13, right: 13, top: 5, bottom: 5 })
          .borderRadius(16)
          .backgroundColor(Theme.ACCENT)
          .onClick((): void => {
            Router.pushDetail(this.item.id);
          })
        }
        .margin({ top: 6 })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 11 })
    }
    .width('100%')
    .padding(10)
    .borderRadius(14)
    .backgroundColor(Theme.CARD_HI)
    .alignItems(VerticalAlign.Top)
    .onClick((): void => {
      Router.pushDetail(this.item.id);
    })
  }
}

@Component
export struct DiscoverView {
  @State inputText: string = '';
  @State aiBlurRatio: number = 0;
  private aiScrollAccum: number = 0;
  @State mode: string = 'fast'; // 'fast' 快速 | 'thinking' 智能（默认快速，用户切换后持久化记住）
  @State messages: ChatMsg[] = [];
  @State sending: boolean = false;
  @State threadId: string = '';
  @State previousResponseId: string = '';
  @State lastQuery: string = '';

  // 弹窗状态
  @State showPlaylistDialog: boolean = false;
  @State playlistLoading: boolean = false;
  @State playlistError: string = '';
  @State playlistNeedLogin: boolean = false;
  @State myPlaylists: PlaylistSummary[] = [];
  @State newPlaylistTitle: string = '';
  @State playlistTarget: AiMovieItem | null = null;

  @State showHistoryDialog: boolean = false;
  @State historyLoading: boolean = false;
  @State historyThreads: ThreadSummary[] = [];
  @State deletingThreadId: string = '';
  @State clearingHistory: boolean = false;

  @StorageProp('aiQueryTick') @Watch('onAskAi') aiQueryTick: number = 0;
  @StorageProp('aiFocusTick') @Watch('onFocusAi') aiFocusTick: number = 0;
  @StorageProp('topPad') topPad: number = 36;
  @StorageProp('kbHeight') kbHeight: number = 0;
  @StorageLink('tabIndex') tabIdx: number = 0;

  @StorageProp('accIconKey') accIconKey: string = 'lianqi-1';
  @StorageProp('accLevelTitle') accLevelTitle: string = '初出茅庐';
  @StorageProp('accGrowthPct') accGrowthPct: number = 0;
  @StorageProp('accTokensText') accTokensText: string = '90万';

  private scroller: Scroller = new Scroller();
  private reqSeq: number = 0;
  private timers: number[] = [];
  private seqCounter: number = 0;

  aboutToAppear(): void {
    SettingsStore.init(getContext(this) as common.Context);
    this.mode = SettingsStore.aiSearchMode();
    AccountApi.ensureGuestSession();
    AccountApi.refreshAll();
  }

  aboutToDisappear(): void {
    this.clearTimers();
  }

  private setAiMode(m: string): void {
    this.mode = m === 'thinking' ? 'thinking' : 'fast';
    SettingsStore.setAiSearchMode(this.mode);
  }

  private clearTimers(): void {
    for (let i = 0; i < this.timers.length; i++) {
      clearInterval(this.timers[i]);
    }
    this.timers = [];
  }

  // 详情页「找类似这部 / 演员作品」跳转过来：带入搜索词并作为对话消息发送
  onAskAi(): void {
    const q: string | undefined = AppStorage.get<string>('aiQuery');
    if (q !== undefined && q.trim().length > 0) {
      this.send(q);
    }
  }

  onFocusAi(): void {
    setTimeout((): void => {
      try {
        focusControl.requestFocus('aiChatInput');
      } catch (e) {
        // 忽略聚焦失败
      }
    }, 350);
  }

  private scrollToBottom(): void {
    setTimeout((): void => {
      try {
        this.scroller.scrollEdge(Edge.Bottom);
      } catch (e) {
        // 忽略滚动异常
      }
    }, 80);
  }

  private nextId(): string {
    this.seqCounter++;
    return 'm_' + String(Date.now()) + '_' + String(this.seqCounter);
  }

  private replaceMsg(index: number, m: ChatMsg): void {
    if (index >= 0 && index < this.messages.length) {
      m.ver = m.ver + 1;
      this.messages.splice(index, 1, m);
    }
  }

  // 新建会话（对应右上角铅笔方框按钮）
  private startNewChat(): void {
    if (this.sending) {
      this.reqSeq++;
      this.sending = false;
    }
    this.clearTimers();
    this.messages = [];
    this.threadId = '';
    this.previousResponseId = '';
    this.lastQuery = '';
    this.inputText = '';
    this.showHistoryDialog = false;
  }

  private send(rawText: string): void {
    const q: string = rawText.trim();
    if (q.length === 0 || this.sending) {
      return;
    }
    this.inputText = '';
    this.lastQuery = q;

    const userMsg = new ChatMsg();
    userMsg.id = this.nextId();
    userMsg.isUser = true;
    userMsg.text = q;
    userMsg.displayText = q;

    const aiMsg = new ChatMsg();
    aiMsg.id = this.nextId();
    aiMsg.isUser = false;
    aiMsg.loading = true;
    aiMsg.statusText = this.mode === 'thinking' ? '正在理解剧情并查找片源…' : '正在快速检索片库…';
    aiMsg.query = q;

    this.messages.push(userMsg);
    this.messages.push(aiMsg);
    this.sending = true;
    const seq: number = ++this.reqSeq;
    const useMode: string = this.mode;
    this.scrollToBottom();

    AiChatApi.ask(q, useMode, this.threadId, this.previousResponseId)
      .then((res) => {
        if (seq !== this.reqSeq) {
          return;
        }
        this.sending = false;
        this.threadId = res.threadId.length > 0 ? res.threadId : this.threadId;
        if (res.responseId.length > 0) {
          this.previousResponseId = res.responseId;
        }
        const idx: number = this.messages.findIndex((m: ChatMsg) => m.id === aiMsg.id);
        if (idx < 0) {
          return;
        }
        const target = this.messages[idx];
        target.loading = false;
        target.statusText = res.totalCount > 0
          ? `✓ 找到约 ${res.totalCount} 个相关结果`
          : '✓ 已完成回复';
        target.groups = res.groups;
        target.totalCount = res.totalCount;
        target.tokensUsed = useMode === 'fast' && res.tokensUsed === 0 ? 0 : res.tokensUsed;
        target.followUps = res.followUps;
        target.text = res.replyText;
        target.displayText = '';
        this.replaceMsg(idx, target);
        this.typewriter(idx, res.replyText);
      })
      .catch((e: Error) => {
        if (seq !== this.reqSeq) {
          return;
        }
        this.sending = false;
        const idx: number = this.messages.findIndex((m: ChatMsg) => m.id === aiMsg.id);
        if (idx < 0) {
          return;
        }
        const target = this.messages[idx];
        target.loading = false;
        target.failed = true;
        const code: number = e instanceof ApiException ? (e as ApiException).code : -1;
        if (code === 401 || code === 402 || code === 403 || code === 429) {
          target.statusText = '额度或权限受限';
          target.text = '当前会话额度已用完或触发频率限制，可点击右上角「新建会话」稍后再试，或登录官方账号提升词元额度。';
        } else {
          target.statusText = '搜索未完成';
          target.text = '刚才查找时网络开小差了，点击下方的「重试」按钮再试一次。';
        }
        target.displayText = target.text;
        this.replaceMsg(idx, target);
        DiagLog.add('ai_chat_err', `「${q}」失败：${e.message}`);
      });
  }

  private typewriter(index: number, full: string): void {
    let pos: number = 0;
    const total: number = full.length;
    const step: number = Math.max(3, Math.ceil(total / 45));
    const timer: number = setInterval((): void => {
      pos += step;
      const cur = this.messages.findIndex((m: ChatMsg, i: number) => i === index);
      if (cur < 0) {
        clearInterval(timer);
        return;
      }
      const m = this.messages[cur];
      if (m.loading) {
        clearInterval(timer);
        return;
      }
      m.displayText = full.substring(0, Math.min(pos, total));
      this.replaceMsg(cur, m);
      if (pos >= total) {
        clearInterval(timer);
      }
      this.scrollToBottom();
    }, 32);
    this.timers.push(timer);
  }

  private retryLast(): void {
    if (this.lastQuery.length > 0 && !this.sending) {
      this.send(this.lastQuery);
    }
  }

  // 打开「+片单」选择弹窗
  private openPlaylist(item: AiMovieItem): void {
    this.playlistTarget = item;
    this.newPlaylistTitle = '';
    this.playlistError = '';
    this.playlistNeedLogin = false;
    this.myPlaylists = [];
    this.showPlaylistDialog = true;
    if (!AppStorage.get<boolean>('accAuthed')) {
      this.playlistNeedLogin = true;
      this.playlistLoading = false;
      return;
    }
    this.loadMyPlaylists();
  }

  private loadMyPlaylists(): void {
    this.playlistLoading = true;
    AiChatApi.myPlaylists()
      .then((list) => {
        this.myPlaylists = list;
        this.playlistLoading = false;
      })
      .catch((e: Error) => {
        this.playlistLoading = false;
        if (e instanceof ApiException && (e as ApiException).code === 401) {
          this.playlistNeedLogin = true;
        } else {
          this.playlistError = e.message;
        }
      });
  }

  private doAddToPlaylist(playlistId: string, playlistTitle: string): void {
    const target = this.playlistTarget;
    if (target === null) {
      return;
    }
    promptAction.showToast({ message: '正在加入《' + playlistTitle + '》…', duration: 1200 });
    AiChatApi.addToPlaylist(playlistId, target.id)
      .then((): void => {
        this.showPlaylistDialog = false;
        promptAction.showToast({ message: '已加入片单「' + playlistTitle + '」', duration: 2000 });
      })
      .catch((e: Error) => {
        if (e instanceof ApiException && (e as ApiException).code === 401) {
          this.playlistNeedLogin = true;
          return;
        }
        promptAction.showToast({ message: '加入失败：' + e.message, duration: 2200 });
      });
  }

  private doCreateAndAdd(): void {
    const t: string = this.newPlaylistTitle.trim();
    const target = this.playlistTarget;
    if (t.length === 0 || target === null) {
      promptAction.showToast({ message: '请输入片单名称', duration: 1500 });
      return;
    }
    AiChatApi.createPlaylist(t)
      .then((pid: string): Promise<void> => {
        return AiChatApi.addToPlaylist(pid, target.id);
      })
      .then((): void => {
        this.showPlaylistDialog = false;
        promptAction.showToast({ message: '已创建片单「' + t + '」并加入影片', duration: 2200 });
      })
      .catch((e: Error) => {
        promptAction.showToast({ message: '创建失败：' + e.message, duration: 2200 });
      });
  }

  private goLogin(): void {
    this.showPlaylistDialog = false;
    AppStorage.setOrCreate<number>('tabIndex', 3);
    setTimeout((): void => {
      AppStorage.setOrCreate<number>('profileLoginTick', (AppStorage.get<number>('profileLoginTick') ?? 0) + 1);
    }, 260);
  }

  private openHistory(): void {
    this.showHistoryDialog = true;
    this.historyLoading = true;
    AiChatApi.historyThreads()
      .then((list) => {
        this.historyThreads = list;
        this.historyLoading = false;
      })
      .catch((e: Error) => {
        this.historyThreads = [];
        this.historyLoading = false;
        promptAction.showToast({ message: '加载历史会话失败：' + e.message, duration: 2000 });
      });
  }

  private loadThread(t: ThreadSummary): void {
    if (this.sending) {
      return;
    }
    AiChatApi.loadHistory(t.id)
      .then((items) => {
        this.clearTimers();
        const list: ChatMsg[] = [];
        let lastUserText: string = '';
        for (let i = 0; i < items.length; i++) {
          const it = items[i];
          const m = new ChatMsg();
          m.id = this.nextId();
          m.isUser = it.role === 'user';
          if (m.isUser) {
            lastUserText = it.text;
          }
          m.text = it.text;
          m.displayText = it.text;
          m.statusText = '历史会话';
          m.query = lastUserText;
          m.canResendCards = !m.isUser && lastUserText.length > 0;
          list.push(m);
        }
        this.messages = list;
        this.threadId = t.id;
        // 用该会话最后一条 assistant 消息的 response_id 继续追问
        let lastResp: string = '';
        for (let i = items.length - 1; i >= 0; i--) {
          if (items[i].role === 'assistant' && items[i].responseId.length > 0) {
            lastResp = items[i].responseId;
            break;
          }
        }
        this.previousResponseId = lastResp;
        this.showHistoryDialog = false;
        this.scrollToBottom();
      })
      .catch((e: Error) => {
        promptAction.showToast({ message: '恢复会话失败：' + e.message, duration: 2000 });
      });
  }

  private confirmDeleteHistory(t: ThreadSummary): void {
    if (this.deletingThreadId.length > 0) {
      return;
    }
    AlertDialog.show({
      title: '删除历史会话',
      message: '确定删除「' + t.title + '」吗？删除后不可恢复。',
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        fontColor: '#68787D',
        action: (): void => {}
      },
      secondaryButton: {
        value: '删除',
        fontColor: '#E5484D',
        action: (): void => {
          this.doDeleteHistory(t);
        }
      }
    });
  }

  private confirmClearHistory(): void {
    if (this.historyThreads.length === 0 || this.deletingThreadId.length > 0 || this.clearingHistory) {
      return;
    }
    AlertDialog.show({
      title: '清空历史会话',
      message: '确定清空全部 ' + this.historyThreads.length + ' 条历史会话吗？清空后不可恢复。',
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        fontColor: '#68787D',
        action: (): void => {}
      },
      secondaryButton: {
        value: '清空',
        fontColor: '#E5484D',
        action: (): void => {
          this.doClearHistory();
        }
      }
    });
  }

  private doClearHistory(): void {
    if (this.historyThreads.length === 0 || this.clearingHistory) {
      return;
    }
    const ids: string[] = this.historyThreads.map((t: ThreadSummary): string => t.id);
    this.clearingHistory = true;
    AiChatApi.clearHistory(ids)
      .then((): void => {
        this.clearingHistory = false;
        this.historyThreads = [];
        if (ids.indexOf(this.threadId) >= 0) {
          this.clearTimers();
          if (this.sending) {
            this.reqSeq++;
            this.sending = false;
          }
          this.messages = [];
          this.threadId = '';
          this.previousResponseId = '';
          this.lastQuery = '';
          this.inputText = '';
        }
        promptAction.showToast({ message: '历史会话已清空', duration: 1600 });
      })
      .catch((e: Error): void => {
        this.clearingHistory = false;
        promptAction.showToast({ message: '清空失败：' + e.message, duration: 2200 });
      });
  }

  private doDeleteHistory(t: ThreadSummary): void {
    if (this.deletingThreadId.length > 0) {
      return;
    }
    this.deletingThreadId = t.id;
    AiChatApi.deleteHistory(t.id)
      .then((): void => {
        this.deletingThreadId = '';
        this.historyThreads = this.historyThreads.filter((x: ThreadSummary): boolean => x.id !== t.id);
        if (this.threadId === t.id) {
          this.clearTimers();
          if (this.sending) {
            this.reqSeq++;
            this.sending = false;
          }
          this.messages = [];
          this.threadId = '';
          this.previousResponseId = '';
          this.lastQuery = '';
          this.inputText = '';
        }
        promptAction.showToast({ message: '已删除历史会话', duration: 1600 });
      })
      .catch((e: Error): void => {
        this.deletingThreadId = '';
        promptAction.showToast({ message: '删除失败：' + e.message, duration: 2200 });
      });
  }

  @Builder
  plusMenuBuilder() {
    Menu() {
      MenuItem({ content: '智能 · 高分悬疑片' })
        .onClick((): void => {
          this.setAiMode('thinking');
          this.inputText = '推荐几部高分悬疑电影';
        })
      MenuItem({ content: '快速 · 周星驰作品' })
        .onClick((): void => {
          this.setAiMode('fast');
          this.inputText = '周星驰';
        })
      MenuItem({ content: '智能 · 按剧情描述找片' })
        .onClick((): void => {
          this.setAiMode('thinking');
          this.inputText = '主角失忆后卷入连环阴谋的电影';
        })
      MenuItem({ content: '查看历史会话' })
        .onClick((): void => {
          this.openHistory();
        })
    }
  }

  @Builder
  welcomeView() {
    Column() {
      Column() {
        Image($r('app.media.ic_sparkle'))
          .width(46)
          .height(46)
          .margin({ bottom: 14 })
        Text('今天想看什么?')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.TEXT)
        Text('片名、演员、剧情描述都能搜，支持连续追问\n或直接点击下面灵感开始')
          .fontSize(13)
          .fontColor(Theme.TEXT_2)
          .textAlign(TextAlign.Center)
          .lineHeight(20)
          .margin({ top: 10, bottom: 24 })

        Row({ space: 10 }) {
          this.sampleCard('凡人修仙传', '快速找片 · 多版本', 'fast')
          this.sampleCard('周星驰喜剧', '演员作品 · 经典', 'fast')
        }
        .width('100%')
        .margin({ bottom: 10 })

        Row({ space: 10 }) {
          this.sampleCard('高分悬疑电影', '口味推荐 · 智能', 'thinking')
          this.sampleCard('类似隐秘的角落的剧', '相似剧集 · 追问', 'thinking')
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 20, right: 20 })
      .margin({ top: this.topPad + 66, bottom: 6 })
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Start)
  }

  @Builder
  sampleCard(title: string, sub: string, m: string) {
    Column({ space: 6 }) {
      Text(title)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.TEXT)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Row({ space: 4 }) {
        Text(m === 'thinking' ? '✦' : '⚡')
          .fontSize(11)
          .fontColor(Theme.ACCENT)
        Text(sub)
          .fontSize(11)
          .fontColor(Theme.TEXT_2)
      }
    }
    .layoutWeight(1)
    .padding({ left: 14, right: 12, top: 14, bottom: 14 })
    .borderRadius(14)
    .backgroundColor(Theme.CARD_HI)
    .border({ width: 1, color: '#1E67E8F9' })
    .alignItems(HorizontalAlign.Start)
    .onClick((): void => {
      this.setAiMode(m);
      this.send(title);
    })
  }

  @Builder
  aiMessageBlock(m: ChatMsg, index: number) {
    Column() {
      // 状态胶囊行：星芒图标 + 状态文字胶囊（对应官方「已打开 / 消耗词元」行）
      Row({ space: 8 }) {
        Image($r('app.media.ic_sparkle'))
          .width(20)
          .height(20)
        Row() {
          Text(m.statusText)
            .fontSize(12.5)
            .fontColor(m.failed ? '#FF8A80' : '#C8F4FBFF')
        }
        .padding({ left: 12, right: 12, top: 5, bottom: 5 })
        .borderRadius(14)
        .backgroundColor(m.failed ? '#2A1E20' : '#151D21')
        if (m.loading) {
          LoadingProgress()
            .width(16)
            .height(16)
            .color(Theme.ACCENT)
        }
      }
      .alignItems(VerticalAlign.Center)
      .margin({ bottom: 10 })

      // AI 文本回复
      if (m.displayText.length > 0) {
        Text(m.displayText)
          .fontSize(14.5)
          .fontColor(m.failed ? '#FF8A80' : '#E8F7FA')
          .lineHeight(23)
          .width('100%')
      }

      if (m.failed) {
        Text('↻ 重试')
          .fontSize(12.5)
          .fontColor(Theme.ACCENT)
          .padding({ left: 14, right: 14, top: 6, bottom: 6 })
          .borderRadius(16)
          .border({ width: 1, color: '#4467E8F9' })
          .margin({ top: 10 })
          .onClick((): void => {
            this.retryLast();
          })
      }

      // 相关结果卡片（仅在有真实影片分组时显示；绝不含广告）
      if (!m.loading && m.groups.length > 0) {
        Column() {
          // 标题行：相关结果(约N) + 消耗词元 + 收起/展开
          Row() {
            Text(`相关结果(约${Math.max(m.totalCount, m.groups[0].count)})`)
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(Theme.TEXT)
            Blank()
              .layoutWeight(1)
            Text(fmtTokensUsed(m.tokensUsed))
              .fontSize(11)
              .fontColor(Theme.TEXT_3)
            Text(m.collapsed ? '点击展开' : '点击收起')
              .fontSize(11)
              .fontColor(Theme.ACCENT)
              .margin({ left: 10 })
              .onClick((): void => {
                m.collapsed = !m.collapsed;
                this.replaceMsg(index, m);
              })
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 12, bottom: 10 })

          if (!m.collapsed) {
            // 分组筛选胶囊：推荐 / 短剧 / 剧集 / 电影 等
            if (m.groups.length > 1 || m.groups[0].label.length > 0) {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(m.groups, (g: AiResultGroup, gi: number) => {
                  Text(`${g.label} ${g.count}`)
                    .fontSize(11.5)
                    .fontColor(gi === m.selectedGroup ? Theme.ACCENT_TEXT : '#C8F4FBFF')
                    .fontWeight(gi === m.selectedGroup ? FontWeight.Medium : FontWeight.Normal)
                    .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                    .borderRadius(8)
                    .backgroundColor(gi === m.selectedGroup ? Theme.ACCENT : '#151F24')
                    .margin({ right: 7, bottom: 7 })
                    .onClick((): void => {
                      m.selectedGroup = gi;
                      m.showAll = false;
                      this.replaceMsg(index, m);
                    })
                }, (g: AiResultGroup, gi: number) => g.key + '_' + String(gi))
              }
              .width('100%')
              .padding({ left: 12, right: 12 })
            }

            // 当前分组副标题（靠左对齐）
            Row({ space: 8 }) {
              Text(m.groups[m.selectedGroup].label)
                .fontSize(12.5)
                .fontWeight(FontWeight.Medium)
                .fontColor(Theme.TEXT_2)
              Text(`已整理 ${m.groups[m.selectedGroup].count} 个相关版本`)
                .fontSize(11.5)
                .fontColor(Theme.TEXT_3)
            }
            .width('100%')
            .justifyContent(FlexAlign.Start)
            .padding({ left: 12, bottom: 8 })

            // 影片横卡列表
            Column({ space: 8 }) {
              ForEach(m.showAll ? m.groups[m.selectedGroup].items : m.groups[m.selectedGroup].items.slice(0, 6),
                (item: AiMovieItem) => {
                  AiResultCard({
                    item: item,
                    onAdd: (it: AiMovieItem): void => {
                      this.openPlaylist(it);
                    }
                  })
                }, (item: AiMovieItem) => item.id)
            }
            .padding({ left: 10, right: 10 })

            if (m.groups[m.selectedGroup].items.length > 6) {
              Text(m.showAll ? '收起结果' : `查看全部 ${m.groups[m.selectedGroup].items.length} 部 ›`)
                .fontSize(12)
                .fontColor(Theme.ACCENT)
                .textAlign(TextAlign.Center)
                .width('100%')
                .padding({ top: 10, bottom: 12 })
                .onClick((): void => {
                  m.showAll = !m.showAll;
                  this.replaceMsg(index, m);
                })
            } else {
              Row().height(10)
            }
          }
        }
        .width('100%')
        .borderRadius(16)
        .backgroundColor(Theme.CARD)
        .border({ width: 1, color: Theme.LINE })
        .margin({ top: 12 })
      }

      // 追问建议胶囊
      if (!m.loading && m.followUps.length > 0) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(m.followUps, (f: string) => {
            Text(f)
              .fontSize(11.5)
              .fontColor(Theme.ACCENT)
              .padding({ left: 11, right: 11, top: 5, bottom: 5 })
              .borderRadius(14)
              .border({ width: 1, color: '#3867E8F9' })
              .backgroundColor('#102026')
              .margin({ right: 7, top: 10 })
              .onClick((): void => {
                this.send(f);
              })
          }, (f: string) => f)
        }
        .margin({ top: 0 })
      }

      // 历史恢复的会话：提供一键重看结果按钮
      if (m.canResendCards && !m.loading && !m.failed && m.groups.length === 0) {
        Text('🎬 查看对应影片结果')
          .fontSize(12)
          .fontColor(Theme.ACCENT)
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .borderRadius(16)
          .border({ width: 1, color: '#3867E8F9' })
          .margin({ top: 10 })
          .onClick((): void => {
            this.send(m.query);
          })
      }
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 14, bottom: 8 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  composerPanel() {
    Column() {
      // 第一行：词元状态条（等级徽章 + 等级名 + 迷你进度 + 剩余词元 + 刷新时间）
      Row({ space: 6 }) {
        LevelBadge({ iconKey: this.accIconKey, badgeSize: 18 })
        Text(this.accLevelTitle.length > 0 ? this.accLevelTitle : '初出茅庐')
          .fontSize(11)
          .fontColor('#C8F4FBFF')
        Progress({ value: Math.min(100, Math.max(0, this.accGrowthPct)), total: 100, type: ProgressType.Linear })
          .width(44)
          .height(4)
          .color(Theme.ACCENT)
          .backgroundColor('#2A3B42')
        Text('剩余 ' + (this.accTokensText.length > 0 ? this.accTokensText : '90万') + ' 词元')
          .fontSize(11)
          .fontColor(Theme.TEXT_2)
          .layoutWeight(1)
          .textAlign(TextAlign.End)
          .maxLines(1)
        Text('明日 00:00刷新')
          .fontSize(10)
          .fontColor(Theme.TEXT_3)
          .margin({ left: 8 })
      }
      .width('100%')
      .height(22)
      .margin({ bottom: 10 })

      // 第二行：输入框
      TextInput({ text: this.inputText, placeholder: '今天你想看点什么?' })
        .id('aiChatInput')
        .fontSize(14.5)
        .fontColor(Theme.TEXT)
        .placeholderColor(Theme.TEXT_3)
        .backgroundColor('#0D1417')
        .borderRadius(10)
        .height(40)
        .padding({ left: 10, right: 10 })
        .onChange((v: string): void => {
          this.inputText = v;
        })
        .onSubmit((): void => {
          this.send(this.inputText);
        })

      // 第三行：+ 菜单 + 快速/智能切换 + 发送按钮
      Row({ space: 10 }) {
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.ic_plus'))
            .width(18)
            .height(18)
        }
        .width(34)
        .height(34)
        .backgroundColor('#141E23')
        .border({ width: 1, color: '#2A3B42' })
        .bindMenu(this.plusMenuBuilder())

        Row({ space: 2 }) {
          Row({ space: 4 }) {
            Image($r('app.media.ic_bolt'))
              .width(13)
              .height(13)
              .fillColor(this.mode === 'fast' ? Theme.ACCENT_TEXT : Theme.ACCENT)
            Text('快速')
              .fontSize(12)
              .fontColor(this.mode === 'fast' ? Theme.ACCENT_TEXT : '#B8F4FBFF')
          }
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .borderRadius(15)
          .backgroundColor(this.mode === 'fast' ? Theme.ACCENT : Color.Transparent)
          .onClick((): void => {
            this.setAiMode('fast');
          })

          Row({ space: 4 }) {
            Text('✦')
              .fontSize(12)
              .fontColor(this.mode === 'thinking' ? Theme.ACCENT_TEXT : Theme.ACCENT)
            Text('智能')
              .fontSize(12)
              .fontColor(this.mode === 'thinking' ? Theme.ACCENT_TEXT : '#B8F4FBFF')
          }
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .borderRadius(15)
          .backgroundColor(this.mode === 'thinking' ? Theme.ACCENT : Color.Transparent)
          .onClick((): void => {
            this.setAiMode('thinking');
          })
        }
        .padding(3)
        .borderRadius(20)
        .backgroundColor('#121B1F')

        Blank().layoutWeight(1)

        if (this.sending) {
          Button('停止')
            .fontSize(12)
            .fontColor('#FF8A80')
            .backgroundColor('#2A1A1E')
            .height(34)
            .padding({ left: 14, right: 14 })
            .onClick((): void => {
              this.reqSeq++;
              this.sending = false;
              // 将最后一条 loading 消息置为已取消
              for (let i = this.messages.length - 1; i >= 0; i--) {
                if (this.messages[i].loading) {
                  const m = this.messages[i];
                  m.loading = false;
                  m.statusText = '已停止';
                  m.text = '已停止本次查找。';
                  m.displayText = m.text;
                  this.replaceMsg(i, m);
                  break;
                }
              }
            })
        } else {
          Button({ type: ButtonType.Circle }) {
            Image($r('app.media.ic_send_dark'))
              .width(19)
              .height(19)
          }
          .width(40)
          .height(40)
          .backgroundColor(Theme.ACCENT)
          .opacity(this.inputText.trim().length > 0 ? 1 : 0.5)
          .onClick((): void => {
            this.send(this.inputText);
          })
        }
      }
      .width('100%')
      .height(44)
      .margin({ top: 10 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding(14)
    .margin({ left: 12, right: 12, bottom: this.kbHeight > 8 ? 12 : 94 })
    .borderRadius(22)
    .backgroundColor(this.kbHeight > 8 ? '#FF10181C' : '#E6111A1E')
    .border({ width: 1, color: '#2667E8F9' })
    .shadow({ radius: 24, color: '#88000000', offsetY: 6 })
  }

  @Builder
  playlistDialog() {
    if (this.showPlaylistDialog) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#B3050708')

        Column() {
          Row() {
            Text('加入片单')
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor(Theme.TEXT)
            Blank()
              .layoutWeight(1)
            Text('✕')
              .fontSize(18)
              .fontColor(Theme.TEXT_2)
              .padding(6)
              .onClick((): void => {
                this.showPlaylistDialog = false;
              })
          }
          .width('100%')

          if (this.playlistTarget !== null) {
            Text('把《' + this.playlistTarget.title + '》加入你的官方片单')
              .fontSize(12.5)
              .fontColor(Theme.TEXT_2)
              .margin({ top: 6, bottom: 14 })
          }

          if (this.playlistNeedLogin) {
            Column({ space: 14 }) {
              Text('同步官方片单需要先登录官方账号')
                .fontSize(13.5)
                .fontColor(Theme.TEXT_2)
                .textAlign(TextAlign.Center)
              Button('去登录官方账号')
                .fontSize(13.5)
                .fontColor(Theme.ACCENT_TEXT)
                .backgroundColor(Theme.ACCENT)
                .borderRadius(20)
                .height(38)
                .onClick((): void => {
                  this.goLogin();
                })
            }
            .width('100%')
            .padding({ top: 14, bottom: 10 })
            .alignItems(HorizontalAlign.Center)
          } else if (this.playlistLoading) {
            Row({ space: 8 }) {
              LoadingProgress().width(20).height(20).color(Theme.ACCENT)
              Text('正在加载我的片单…').fontSize(13).fontColor(Theme.TEXT_2)
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .padding({ top: 20, bottom: 20 })
          } else {
            if (this.playlistError.length > 0) {
              Text(this.playlistError)
                .fontSize(12)
                .fontColor('#FF8A80')
                .margin({ bottom: 8 })
            }
            if (this.myPlaylists.length === 0) {
              Text('你还没有片单，在下方新建一个吧')
                .fontSize(12.5)
                .fontColor(Theme.TEXT_3)
                .margin({ top: 8, bottom: 8 })
            } else {
              Scroll() {
                Column({ space: 8 }) {
                  ForEach(this.myPlaylists, (p: PlaylistSummary) => {
                    Row() {
                      Text(p.title)
                        .fontSize(14)
                        .fontColor(Theme.TEXT)
                        .maxLines(1)
                        .layoutWeight(1)
                      Text('加入 ›')
                        .fontSize(12.5)
                        .fontColor(Theme.ACCENT)
                    }
                    .width('100%')
                    .padding(12)
                    .borderRadius(12)
                    .backgroundColor('#172228')
                    .onClick((): void => {
                      this.doAddToPlaylist(p.id, p.title);
                    })
                  }, (p: PlaylistSummary) => p.id)
                }
              }
              .width('100%')
              .constraintSize({ maxHeight: 220 })
              .margin({ bottom: 12 })
            }

            Row({ space: 8 }) {
              TextInput({ text: this.newPlaylistTitle, placeholder: '新建片单名称' })
                .layoutWeight(1)
                .height(38)
                .fontSize(13)
                .fontColor(Theme.TEXT)
                .backgroundColor('#0C1418')
                .onChange((v: string): void => {
                  this.newPlaylistTitle = v;
                })
              Button('创建并加入')
                .fontSize(12)
                .fontColor(Theme.ACCENT_TEXT)
                .backgroundColor(Theme.ACCENT)
                .height(38)
                .borderRadius(19)
                .onClick((): void => {
                  this.doCreateAndAdd();
                })
            }
            .width('100%')
          }
        }
        .width('88%')
        .padding(20)
        .borderRadius(22)
        .backgroundColor('#101A1E')
        .border({ width: 1, color: '#3367E8F9' })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .zIndex(120)
    }
  }

  @Builder
  historyDialog() {
    if (this.showHistoryDialog) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#B3050708')
          .onClick((): void => {
            this.showHistoryDialog = false;
          })

        Column() {
          Row() {
            Text('历史会话')
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor(Theme.TEXT)
            Blank()
              .layoutWeight(1)
            GlassCircle({
              iconRes: $r('app.media.ic_close_thin'),
              btnSize: 36,
              glyphSize: 18,
              onTap: (): void => {
                this.showHistoryDialog = false;
              }
            })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          Row() {
            Text('来自官方账号的 AI 找剧会话记录')
              .fontSize(12)
              .fontColor(Theme.TEXT_2)
              .layoutWeight(1)
            if (this.historyThreads.length > 0 && !this.historyLoading) {
              Text(this.clearingHistory ? '清空中…' : '清空')
                .fontSize(12)
                .fontColor(this.clearingHistory ? Theme.TEXT_3 : '#FF8A8A')
                .padding({ left: 10, right: 2, top: 4, bottom: 4 })
                .onClick((): void => {
                  this.confirmClearHistory();
                })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .margin({ top: 4, bottom: 12 })
          if (this.historyLoading) {
            Row({ space: 8 }) {
              LoadingProgress().width(20).height(20).color(Theme.ACCENT)
              Text('加载中…').fontSize(13).fontColor(Theme.TEXT_2)
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .padding(20)
          } else if (this.historyThreads.length === 0) {
            Text('暂无历史会话，开始你的第一次 AI 找剧吧')
              .fontSize(13)
              .fontColor(Theme.TEXT_3)
              .padding(20)
          } else {
            Scroll() {
              Column({ space: 8 }) {
                ForEach(this.historyThreads, (t: ThreadSummary) => {
                  Row() {
                    Row() {
                      Column({ space: 4 }) {
                        Text(t.title)
                          .fontSize(14)
                          .fontColor(Theme.TEXT)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        Text(t.updatedAt)
                          .fontSize(11)
                          .fontColor(Theme.TEXT_3)
                      }
                      .layoutWeight(1)
                      .alignItems(HorizontalAlign.Start)
                      Text('›')
                        .fontSize(18)
                        .fontColor(Theme.ACCENT)
                    }
                    .layoutWeight(1)
                    .alignItems(VerticalAlign.Center)
                    .onClick((): void => {
                      this.loadThread(t);
                    })
                    Stack({ alignContent: Alignment.Center }) {
                      if (this.deletingThreadId === t.id) {
                        LoadingProgress().width(16).height(16).color(Theme.TEXT_3)
                      } else {
                        Image($r('app.media.ic_trash_line'))
                          .width(17)
                          .height(17)
                          .objectFit(ImageFit.Contain)
                          .opacity(0.72)
                      }
                    }
                    .width(34)
                    .height(34)
                    .margin({ left: 4 })
                    .onClick((): void => {
                      this.confirmDeleteHistory(t);
                    })
                  }
                  .width('100%')
                  .padding(12)
                  .borderRadius(12)
                  .backgroundColor('#172228')
                }, (t: ThreadSummary) => t.id)
              }
            }
            .constraintSize({ maxHeight: 300 })
            .width('100%')
          }

          Button('开启新会话')
            .fontSize(13)
            .fontColor(Theme.ACCENT_TEXT)
            .backgroundColor(Theme.ACCENT)
            .height(38)
            .width('100%')
            .margin({ top: 14 })
            .borderRadius(19)
            .onClick((): void => {
              this.startNewChat();
            })
        }
        .width('88%')
        .padding(20)
        .borderRadius(22)
        .backgroundColor('#101A1E')
        .border({ width: 1, color: '#3367E8F9' })
      }
      .width('100%')
      .height('100%')
      .zIndex(120)
    }
  }

  build() {
    Stack() {
      HdsGlassScaffold({
        title: 'AI智能搜索',
        titleSize: 25,
        rightKind: 'compose',
        bgColor: Theme.BG,
        headerKind: 'default',
        onCompose: (): void => {
          this.startNewChat();
        },
        onHistory: (): void => {
          this.openHistory();
        }
      }) {
        Stack({ alignContent: Alignment.Bottom }) {
          if (this.messages.length === 0) {
            Scroll() {
              this.welcomeView()
            }
            .width('100%')
            .height('100%')
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring)
            .onDidScroll((_dx: number, dy: number): void => {
              this.aiScrollAccum = Math.max(0, Math.min(90, this.aiScrollAccum + dy));
              const r: number = Math.max(0, Math.min(1, this.aiScrollAccum / 36));
              if (Math.abs(r - this.aiBlurRatio) > 0.01) {
                this.aiBlurRatio = r;
              }
            })
          } else {
            Scroll(this.scroller) {
              Column() {
                ForEach(this.messages, (m: ChatMsg, index: number) => {
                  if (m.isUser) {
                    Row() {
                      Blank().layoutWeight(1)
                      Text(m.text)
                        .fontSize(14.5)
                        .fontColor(Theme.ACCENT_TEXT)
                        .lineHeight(21)
                        .padding({ left: 14, right: 14, top: 9, bottom: 9 })
                        .borderRadius(18)
                        .backgroundColor(Theme.ACCENT)
                        .constraintSize({ maxWidth: '78%' })
                    }
                    .width('100%')
                    .padding({ left: 16, right: 12, top: 12 })
                  } else {
                    Row() {
                      this.aiMessageBlock(m, index)
                    }
                    .width('100%')
                    .padding({ left: 12, right: 12 })
                  }
                }, (m: ChatMsg) => m.id + '_' + String(m.ver))
              }
              .width('100%')
              .padding({ top: this.topPad + 64, bottom: this.kbHeight > 8 ? 216 : 290 })
            }
            .width('100%')
            .height('100%')
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring)
            .onDidScroll((_dx: number, dy: number): void => {
              this.aiScrollAccum = Math.max(0, Math.min(90, this.aiScrollAccum + dy));
              const r: number = Math.max(0, Math.min(1, this.aiScrollAccum / 36));
              if (Math.abs(r - this.aiBlurRatio) > 0.01) {
                this.aiBlurRatio = r;
              }
            })
          }

          this.composerPanel()
        }
        .width('100%')
        .height('100%')
      }

      this.playlistDialog()
      this.historyDialog()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.BG)
  }
}
