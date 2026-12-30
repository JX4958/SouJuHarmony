// 原生全屏/内嵌播放器子页（纯 ArkUI + AVPlayer，不使用 WebView）：
// 支持选集切换、线路解析与换源、进度条拖动、倍速、全屏沉浸、播完自动下一集。
import { display, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { Theme } from '../common/Theme';
import { Router } from '../common/Router';
import { chunkCards, fillerCount } from '../common/Format';
import { AvPlayerSurface } from '../components/AvPlayerSurface';
import { CircleIconButton, LoadingBlock } from '../components/Widgets';
import { CatalogDetail, Episode, PlayLine, PlaybackSession, ResolvedLine, emptyDetail } from '../model/Models';
import { SouJuApi } from '../data/SouJuApi';
import { PlaybackApi } from '../data/PlaybackApi';
import { SettingsStore } from '../data/SettingsStore';

@Component
export struct PlayerView {
  @StorageLink('routeId') routeId: string = '';
  @StorageLink('routeTitle') routeTitle: string = '';
  @StorageLink('routeEpToken') routeEpToken: string = '';
  @StorageProp('topPad') topPad: number = 40;
  @StorageProp('bottomPad') bottomPad: number = 16;

  @State detail: CatalogDetail = emptyDetail();
  @State epIdx: number = 0;
  @State playUrl: string = '';
  @State playing: boolean = true;
  @State resolving: boolean = true;
  @State errText: string = '';
  @State lineLabel: string = '';
  @State lineKind: string = '';
  @State showCtrl: boolean = true;
  @State fullScreen: boolean = false;
  @State curMs: number = 0;
  @State durMs: number = 0;
  @State speedMult: number = 1;
  @State seekCmd: string = '';
  @State showLines: boolean = false;
  @State session: PlaybackSession | null = null;
  @State winW: number = 400;

  private reqSeq: number = 0;
  private seekSeq: number = 0;
  private hideTimer: number = -1;
  private introEndSec: number = 0;
  private outroFromEndSec: number = 0;
  private skipIntroDoneKey: string = '';
  private skipOutroDoneKey: string = '';

  aboutToAppear(): void {
    try {
      this.winW = display.getDefaultDisplaySync().width / display.getDefaultDisplaySync().densityPixels;
    } catch (e) {
      this.winW = 400;
    }
    SettingsStore.init(getContext(this) as common.Context);
    this.speedMult = SettingsStore.defaultSpeed();
    this.initPlay();
  }

  aboutToDisappear(): void {
    this.reqSeq++;
    if (this.hideTimer >= 0) {
      clearTimeout(this.hideTimer);
      this.hideTimer = -1;
    }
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

  private async initPlay(): Promise<void> {
    this.resolving = true;
    this.errText = '';
    try {
      this.detail = await SouJuApi.detail(this.routeId);
      const eps: Episode[] = this.mainEps();
      let idx: number = 0;
      if (this.routeEpToken.length > 0) {
        for (let i = 0; i < eps.length; i++) {
          if (eps[i].token === this.routeEpToken) {
            idx = i;
            break;
          }
        }
      }
      if (idx >= eps.length) {
        idx = 0;
      }
      this.epIdx = idx;
      await this.loadSessionForCurrent('');
    } catch (e) {
      this.detail = emptyDetail();
      // 详情拉取失败也尝试用 routeId 走 playback 解析
      await this.loadFallbackById();
    }
  }

  private async loadFallbackById(): Promise<void> {
    try {
      const s: PlaybackSession = await PlaybackApi.resolveSession(this.routeId);
      this.session = s;
      const r: ResolvedLine = await PlaybackApi.resolveAuto(s, '');
      this.playUrl = r.url;
      this.lineLabel = r.label;
      this.lineKind = r.kind;
      this.errText = '';
    } catch (e2) {
      this.errText = '播放地址解析失败，请检查网络后重试';
    }
    this.resolving = false;
  }

  // 自动加载剧集时，若开启线路偏好且已达解锁条件，优先匹配记住的偏好线路标签/ID
  private pickPreferredLineId(s: PlaybackSession, explicitPreferId: string): string {
    if (explicitPreferId.length > 0) {
      return explicitPreferId;
    }
    if (!SettingsStore.linePrefEnabled() || !SettingsStore.isLinePrefUnlocked()) {
      return '';
    }
    const prefLabel: string = SettingsStore.preferredLineLabel();
    if (prefLabel.length > 0) {
      for (let i = 0; i < s.lines.length; i++) {
        if (s.lines[i].label === prefLabel) {
          return s.lines[i].id;
        }
      }
    }
    const prefId: string = SettingsStore.preferredLineId();
    if (prefId.length > 0) {
      for (let i = 0; i < s.lines.length; i++) {
        if (s.lines[i].id === prefId) {
          return s.lines[i].id;
        }
      }
    }
    return '';
  }

  private async resolveWithFallback(s: PlaybackSession, preferId: string): Promise<ResolvedLine> {
    try {
      return await PlaybackApi.resolveAuto(s, preferId);
    } catch (e) {
      if (preferId.length > 0) {
        // 偏好线路当前不可用，自动回退默认自动选线，保证正常播放
        return await PlaybackApi.resolveAuto(s, '');
      }
      throw e;
    }
  }

  private async loadSessionForCurrent(preferLineId: string): Promise<void> {
    const seq: number = ++this.reqSeq;
    const eps: Episode[] = this.mainEps();
    if (eps.length === 0 || this.epIdx >= eps.length) {
      this.errText = '暂无剧集数据';
      this.resolving = false;
      return;
    }
    const ep: Episode = eps[this.epIdx];
    this.resolving = true;
    this.errText = '';
    try {
      const s: PlaybackSession = await PlaybackApi.resolveSession(ep.token);
      if (seq !== this.reqSeq) {
        return;
      }
      this.session = s;
      if (PlaybackApi.lastSkipEpToken === ep.token) {
        this.introEndSec = PlaybackApi.lastIntroEndSec;
        this.outroFromEndSec = PlaybackApi.lastOutroFromEndSec;
      } else {
        this.introEndSec = 0;
        this.outroFromEndSec = 0;
      }
      this.skipIntroDoneKey = '';
      this.skipOutroDoneKey = '';
      const effPreferId: string = this.pickPreferredLineId(s, preferLineId);
      const r: ResolvedLine = await this.resolveWithFallback(s, effPreferId);
      if (seq !== this.reqSeq) {
        return;
      }
      this.playUrl = r.url;
      this.lineLabel = r.label;
      this.lineKind = r.kind;
      this.curMs = 0;
      this.durMs = 0;
      this.playing = true;
      this.resolving = false;
      this.scheduleHideCtrl();
    } catch (e) {
      if (seq !== this.reqSeq) {
        return;
      }
      this.resolving = false;
      this.errText = '当前剧集线路暂不可用（部分官方源需登录，可点「换源」选其它线路）';
    }
  }

  private selectEp(i: number): void {
    if (i === this.epIdx && this.playUrl.length > 0) {
      return;
    }
    this.epIdx = i;
    this.playUrl = '';
    this.loadSessionForCurrent('');
  }

  private playNext(): void {
    const eps: Episode[] = this.mainEps();
    if (this.epIdx + 1 < eps.length) {
      this.selectEp(this.epIdx + 1);
    }
  }

  private async pickLine(line: PlayLine): Promise<void> {
    this.showLines = false;
    SettingsStore.rememberLine(line.id, line.label);
    this.loadSessionForCurrent(line.id);
  }

  private skipToast(msg: string): void {
    try {
      promptAction.showToast({ message: msg, duration: 1600 });
    } catch (e) {
      // 忽略
    }
  }

  // 按影片已设置的片头/片尾时间点自动跳过（对应设置页「跳过片头」「跳过片尾」开关）
  private checkAutoSkip(cur: number, dur: number): void {
    const tok: string = this.session !== null ? this.session.epToken : String(this.epIdx);
    const epKey: string = this.epIdx + ':' + tok;

    if (this.introEndSec >= 5 && this.skipIntroDoneKey !== epKey) {
      const introMs: number = this.introEndSec * 1000;
      if (cur >= 300 && cur < introMs - 2500) {
        this.skipIntroDoneKey = epKey;
        if (SettingsStore.skipIntroOn()) {
          this.sendSeek(introMs);
          this.skipToast('已跳过片头（' + Math.round(this.introEndSec) + 's）');
        }
      } else if (cur >= introMs) {
        this.skipIntroDoneKey = epKey;
      }
    }

    if (this.outroFromEndSec >= 5 && dur > 0 && this.skipOutroDoneKey !== epKey) {
      const remainMs: number = dur - cur;
      const outroMs: number = this.outroFromEndSec * 1000;
      if (remainMs <= outroMs && remainMs > 1200 && cur >= this.introEndSec * 1000) {
        this.skipOutroDoneKey = epKey;
        if (SettingsStore.skipOutroOn()) {
          this.skipToast('已跳过片尾，即将播放下一集');
          this.playNext();
        }
      }
    }
  }

  private sendSeek(ms: number): void {
    this.seekSeq++;
    this.seekCmd = String(this.seekSeq) + ':' + Math.max(0, Math.floor(ms));
  }

  private scheduleHideCtrl(): void {
    if (this.hideTimer >= 0) {
      clearTimeout(this.hideTimer);
      this.hideTimer = -1;
    }
    this.hideTimer = setTimeout((): void => {
      this.showCtrl = false;
    }, 4200);
  }

  private toggleCtrl(): void {
    this.showCtrl = !this.showCtrl;
    if (this.showCtrl) {
      this.scheduleHideCtrl();
    }
  }

  private togglePlay(): void {
    this.playing = !this.playing;
    this.showCtrl = true;
    this.scheduleHideCtrl();
  }

  private cycleSpeed(): void {
    const seq: number[] = [1, 1.25, 1.5, 2, 0.75];
    let next: number = 1;
    for (let i = 0; i < seq.length; i++) {
      if (Math.abs(seq[i] - this.speedMult) < 0.01) {
        next = seq[(i + 1) % seq.length];
        break;
      }
    }
    this.speedMult = next;
  }

  private fmtTime(ms: number): string {
    const total: number = Math.max(0, Math.floor(ms / 1000));
    const h: number = Math.floor(total / 3600);
    const m: number = Math.floor((total % 3600) / 60);
    const s: number = total % 60;
    const ss: string = s < 10 ? '0' + s : String(s);
    if (h > 0) {
      const mm: string = m < 10 ? '0' + m : String(m);
      return h + ':' + mm + ':' + ss;
    }
    return (m < 10 ? '0' + m : String(m)) + ':' + ss;
  }

  @Builder
  playerBox() {
    Stack({ alignContent: Alignment.Bottom }) {
      AvPlayerSurface({
        srcUrl: this.playUrl,
        playing: this.playing && this.playUrl.length > 0,
        loop: false,
        fillCrop: false,
        speedMult: this.speedMult,
        seekCmd: this.seekCmd,
        onProgress: (cur: number, dur: number): void => {
          this.curMs = cur;
          this.durMs = dur;
          this.checkAutoSkip(cur, dur);
        },
        onCompleted: (): void => {
          this.playNext();
        },
        onError: (_code: number, _msg: string): void => {
          if (this.playUrl.length > 0 && !this.resolving) {
            this.errText = '当前线路加载超时或失效，请点「换源」或重新加载';
          }
        },
        onStateText: (st: string): void => {
          if (st === 'playing') {
            this.errText = '';
          }
        }
      })

      // 点击画面切换控制条（放在播放器之上、控制栏之下）
      Column() {
      }
      .width('100%')
      .height('100%')
      .onClick((): void => {
        this.toggleCtrl();
      })

      // 中央播放/暂停大按钮
      if (this.showCtrl && this.playUrl.length > 0) {
        Stack() {
          Text(this.playing ? '❚❚' : '▶')
            .fontSize(24)
            .fontColor('#FFFFFF')
        }
        .width(58)
        .height(58)
        .borderRadius(29)
        .backgroundColor('#66000000')
        .onClick((): void => {
          this.togglePlay();
        })
      }

      // 加载与错误遮罩
      if (this.resolving || this.playUrl.length === 0) {
        Column() {
          LoadingBlock({ text: this.errText.length > 0 ? '' : '正在解析并起播…' })
          if (this.errText.length > 0) {
            Text('播放暂不可用')
              .fontSize(15)
              .fontColor(Theme.TEXT)
            Text(this.errText)
              .fontSize(12)
              .fontColor(Theme.TEXT_2)
              .margin({ top: 8 })
              .textAlign(TextAlign.Center)
              .width('80%')
            Row({ space: 14 }) {
              Text('重新加载')
                .fontSize(13)
                .fontColor(Theme.TEXT)
                .padding({ left: 16, right: 16, top: 8, bottom: 8 })
                .backgroundColor(Theme.CARD_HI)
                .borderRadius(16)
                .onClick((): void => {
                  this.loadSessionForCurrent('');
                })
              Text('换源')
                .fontSize(13)
                .fontColor(Theme.ACCENT_TEXT)
                .padding({ left: 16, right: 16, top: 8, bottom: 8 })
                .backgroundColor(Theme.ACCENT)
                .borderRadius(16)
                .onClick((): void => {
                  this.showLines = true;
                })
            }
            .margin({ top: 18 })
          }
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#CC000000')
      } else if (this.errText.length > 0 && this.showCtrl) {
        // 起播后流错误提示（不挡住画面）
        Column() {
          Text('画面异常，点此尝试换源')
            .fontSize(12)
            .fontColor(Theme.TEXT)
            .padding({ left: 12, right: 12, top: 5, bottom: 5 })
            .backgroundColor('#AA000000')
            .borderRadius(14)
            .onClick((): void => {
              this.showLines = true;
            })
        }
        .margin({ bottom: 58 })
      }

      // 底部控制栏
      if (this.showCtrl && this.playUrl.length > 0) {
        Column() {
          Row() {
            Text(this.fmtTime(this.curMs))
              .fontSize(11)
              .fontColor('#E6FFFFFF')
            Slider({
              value: this.curMs,
              min: 0,
              max: this.durMs > 0 ? this.durMs : 100
            })
              .layoutWeight(1)
              .selectedColor(Theme.ACCENT)
              .trackColor('#4DFFFFFF')
              .trackThickness(2.5)
              .blockColor('#FFFFFF')
              .margin({ left: 8, right: 8 })
              .onChange((val: number, mode: SliderChangeMode): void => {
                if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                  this.curMs = val;
                  this.sendSeek(val);
                }
              })
            Text(this.fmtTime(this.durMs))
              .fontSize(11)
              .fontColor('#E6FFFFFF')
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Row() {
            Text(this.speedMult.toFixed(this.speedMult === 1 || this.speedMult === 2 ? 0 : 2) + 'X')
              .fontSize(12)
              .fontColor('#FFFFFF')
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .backgroundColor('#33FFFFFF')
              .borderRadius(10)
              .onClick((): void => {
                this.cycleSpeed();
              })
            Blank()
            Text(this.lineLabel.length > 0 ? this.lineLabel : '换源')
              .fontSize(12)
              .fontColor('#FFE6C8')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: 130 })
              .margin({ right: 10 })
              .onClick((): void => {
                this.showLines = !this.showLines;
              })
            Text(this.fullScreen ? '退出全屏' : '全屏')
              .fontSize(12)
              .fontColor('#FFFFFF')
              .padding({ left: 12, right: 12, top: 5, bottom: 5 })
              .backgroundColor('#33FFFFFF')
              .borderRadius(12)
              .onClick((): void => {
                this.fullScreen = !this.fullScreen;
                this.scheduleHideCtrl();
              })
          }
          .width('100%')
          .margin({ top: 6 })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 8, bottom: 8 })
        .linearGradient({
          angle: 180,
          colors: [['#00000000', 0.0], ['#B3000000', 1.0]]
        })
      }
    }
    .width('100%')
    .height(this.fullScreen ? '100%' : (this.winW * 9 / 16))
    .backgroundColor('#000000')
    .margin({ top: this.fullScreen ? 0 : (this.topPad + 50) })
    .zIndex(this.fullScreen ? 30 : 10)
  }

  @Builder
  topBar() {
    Row() {
      CircleIconButton({
        iconRes: $r('app.media.ic_back'),
        btnSize: 38,
        bgColor: '#26FFFFFF',
        onTap: (): void => {
          if (this.fullScreen) {
            this.fullScreen = false;
          } else {
            Router.back();
          }
        }
      })
      Column() {
        Text(this.detail.title.length > 0 ? this.detail.title : this.routeTitle)
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.curEpLabel())
          .fontSize(11)
          .fontColor(Theme.ACCENT)
          .margin({ top: 2 })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 12, right: 10 })

      Text('换源')
        .fontSize(12)
        .fontColor(Theme.ACCENT_TEXT)
        .fontWeight(FontWeight.Medium)
        .padding({ left: 14, right: 14, top: 7, bottom: 7 })
        .backgroundColor(Theme.ACCENT)
        .borderRadius(15)
        .onClick((): void => {
          this.showLines = true;
        })
    }
    .width('100%')
    .height(50)
    .padding({ left: Theme.PAGE_PAD, right: Theme.PAGE_PAD })
    .backgroundColor(Theme.BG)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  bodyInfo() {
    Scroll() {
      Column() {
        Text('选集' + (this.detail.episodeCount > 0 ? '（共 ' + this.detail.episodeCount + ' 集）' : ''))
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.TEXT)
          .width('100%')
          .margin({ top: 12, bottom: 10 })

        ForEach(chunkCards(this.mainEps(), 4), (row: Episode[], ri: number) => {
          Row({ space: 8 }) {
            ForEach(row, (ep: Episode, ci: number) => {
              Text(ep.title)
                .fontSize(12)
                .fontColor((this.epIdx === ri * 4 + ci) ? Theme.ACCENT_TEXT : Theme.TEXT)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
                .height(38)
                .textAlign(TextAlign.Center)
                .backgroundColor(this.epIdx === ri * 4 + ci ? Theme.ACCENT : Theme.CARD)
                .borderRadius(8)
                .onClick((): void => {
                  this.selectEp(ri * 4 + ci);
                })
            }, (ep: Episode) => ep.id)
            ForEach(this.fillersFor(fillerCount(row.length, 4)), (f: number) => {
              Column().layoutWeight(1)
            }, (f: number) => 'pf_' + ri + '_' + f)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
          .margin({ bottom: 8 })
        }, (row: Episode[], ri: number) => 'pr_' + ri + '_' + (row.length > 0 ? row[0].id : ''))

        if (this.detail.description.length > 0) {
          Text('剧情简介')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(Theme.TEXT)
            .margin({ top: 16, bottom: 6 })
          Text(this.detail.description)
            .fontSize(13)
            .fontColor(Theme.TEXT_2)
            .lineHeight(20)
        }

        Blank().height(this.bottomPad + 30)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: Theme.PAGE_PAD, right: Theme.PAGE_PAD })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  private curEpLabel(): string {
    const eps: Episode[] = this.mainEps();
    if (this.epIdx >= 0 && this.epIdx < eps.length) {
      return eps[this.epIdx].title;
    }
    return '';
  }

  private playLines(): PlayLine[] {
    return this.session === null ? [] : this.session.lines;
  }

  private fillersFor(n: number): number[] {
    const arr: number[] = [];
    for (let i = 0; i < n; i++) {
      arr.push(i);
    }
    return arr;
  }

  @Builder
  lineSheet() {
    Column() {
      Blank()
        .width('100%')
        .layoutWeight(1)
        .backgroundColor('#99000000')
        .onClick((): void => {
          this.showLines = false;
        })
      Column() {
        Row() {
          Text('切换线路')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.TEXT)
            .layoutWeight(1)
          Text('关闭')
            .fontSize(13)
            .fontColor(Theme.TEXT_2)
            .onClick((): void => {
              this.showLines = false;
            })
        }
        .width('100%')
        .padding({ bottom: 12 })

        List({ space: 8 }) {
          ForEach(this.playLines(), (ln: PlayLine) => {
              ListItem() {
                Row() {
                  Column() {
                    Text(ln.label)
                      .fontSize(14)
                      .fontColor(this.lineLabel === ln.label ? Theme.ACCENT : Theme.TEXT)
                    Text(ln.direct ? '直连线路（免解析）' : '高清专线（需解析）')
                      .fontSize(11)
                      .fontColor(Theme.TEXT_3)
                      .margin({ top: 2 })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  if (this.lineLabel === ln.label) {
                    Text('播放中')
                      .fontSize(11)
                      .fontColor(Theme.ACCENT)
                  }
                }
                .width('100%')
                .padding({ left: 14, right: 14, top: 11, bottom: 11 })
                .backgroundColor(Theme.CARD)
                .borderRadius(12)
                .onClick((): void => {
                  this.pickLine(ln);
                })
              }
          }, (ln: PlayLine) => ln.id)
        }
        .constraintSize({ maxHeight: 360 })
        .width('100%')
      }
      .width('100%')
      .padding({ left: Theme.PAGE_PAD, right: Theme.PAGE_PAD, top: 16, bottom: this.bottomPad + 18 })
      .backgroundColor(Theme.BG_ELEV)
      .borderRadius({ topLeft: 22, topRight: 22 })
    }
    .width('100%')
    .height('100%')
    .position({ x: 0, y: 0 })
    .zIndex(50)
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column() {
        Blank().height(this.topPad)
        this.topBar()
        Blank().height(12)
        // 播放窗口占位（实际组件在顶层 Stack 的 playerBox，避免全屏切换时销毁播放器）
        Blank().height(this.winW * 9 / 16)
        Column() {
          this.bodyInfo()
        }
        .width('100%')
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(Theme.BG)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])

      this.playerBox()

      if (this.showLines) {
        this.lineSheet()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}