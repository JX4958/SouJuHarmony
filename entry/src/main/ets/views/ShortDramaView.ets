// 原生短剧频道（仿华为视频「短剧」Tab）：全屏竖版视频沉浸通顶 + 上下滑切换短剧 + 底部「观看完整短剧」入口。
// 全部原生 ArkUI + AVPlayer 实现，无 WebView；数据来自 /v1/short-drama/feed，播放地址经 /v1/playback/resolve 解析。
import { Theme } from '../common/Theme';
import { Router } from '../common/Router';
import { AvPlayerSurface } from '../components/AvPlayerSurface';
import { LoadingBlock } from '../components/Widgets';
import { CatalogDetail, PlaybackSession, ResolvedLine, ShortDramaItem, ShortDramaPage } from '../model/Models';
import { PlaybackApi } from '../data/PlaybackApi';
import { SouJuApi } from '../data/SouJuApi';

@Component
export struct ShortDramaView {
  @Prop @Watch('onActiveChange') active: boolean = true;
  @StorageLink('navRoute') navRoute: string = '';
  @StorageProp('topPad') topPad: number = 40;
  @StorageProp('bottomPad') bottomPad: number = 24;

  @State items: ShortDramaItem[] = [];
  @State curIdx: number = 0;
  @State curPlayUrl: string = '';
  @State userPaused: boolean = false;
  @State errText: string = '';
  @State loadingFirst: boolean = true;
  @State loadMoreIng: boolean = false;
  @State hasMore: boolean = true;
  @State progRatio: number = 0;
  @State winW: number = 392;

  private nextCursor: string = '';
  private urlMap: Map<string, string> = new Map<string, string>();
  private resolvingTokens: string[] = [];

  aboutToAppear(): void {
    this.loadFirst();
  }

  private onActiveChange(): void {
    // 切出短剧 Tab 时暂停播放（playing 绑定响应式属性自动驱动 AvPlayerSurface）
  }

  private shouldPlay(): boolean {
    return this.active && this.navRoute.length === 0 && !this.userPaused && this.curPlayUrl.length > 0;
  }

  private async loadFirst(): Promise<void> {
    this.loadingFirst = true;
    this.errText = '';
    try {
      const page: ShortDramaPage = await PlaybackApi.shortDramaFeed('', 6);
      this.items = page.items;
      this.nextCursor = page.nextCursor;
      this.hasMore = page.hasMore;
      this.curIdx = 0;
      this.loadingFirst = false;
      if (page.items.length > 0) {
        this.focusIndex(0);
      } else {
        this.errText = '暂无短剧内容';
      }
    } catch (e) {
      this.loadingFirst = false;
      this.errText = '短剧加载失败，请检查网络后重试';
    }
  }

  private async loadMore(): Promise<void> {
    if (this.loadMoreIng || !this.hasMore || this.nextCursor.length === 0) {
      return;
    }
    this.loadMoreIng = true;
    try {
      const page: ShortDramaPage = await PlaybackApi.shortDramaFeed(this.nextCursor, 6);
      if (page.items.length > 0) {
        const merged: ShortDramaItem[] = this.items.slice();
        for (let i = 0; i < page.items.length; i++) {
          // 简单去重
          let dup: boolean = false;
          for (let j = 0; j < merged.length; j++) {
            if (merged[j].id === page.items[i].id) {
              dup = true;
              break;
            }
          }
          if (!dup) {
            merged.push(page.items[i]);
          }
        }
        this.items = merged;
      }
      this.nextCursor = page.nextCursor;
      this.hasMore = page.hasMore;
    } catch (e) {
      // 下页失败不打扰当前播放
    }
    this.loadMoreIng = false;
  }

  // 切到某一条：恢复其已解析的播放地址，异步拉简介/集数，并预取下一条
  private focusIndex(idx: number): void {
    if (idx < 0 || idx >= this.items.length) {
      return;
    }
    this.curIdx = idx;
    this.progRatio = 0;
    const it: ShortDramaItem = this.items[idx];
    const cached: string | undefined = this.urlMap.get(it.epToken);
    this.curPlayUrl = cached !== undefined ? cached : '';
    if (this.curPlayUrl.length === 0) {
      this.resolveUrlFor(it.epToken);
    }
    this.fillDetail(idx, it.id);
    // 预取后面 1~2 条，保证下滑秒播
    this.prefetch(idx + 1);
    this.prefetch(idx + 2);
    if (idx >= this.items.length - 2) {
      this.loadMore();
    }
  }

  private prefetch(idx: number): void {
    if (idx < 0 || idx >= this.items.length) {
      return;
    }
    const tok: string = this.items[idx].epToken;
    this.resolveUrlFor(tok);
    if (!this.items[idx].detailLoaded) {
      this.fillDetail(idx, this.items[idx].id);
    }
  }

  private async resolveUrlFor(tok: string): Promise<void> {
    if (tok.length === 0 || this.urlMap.has(tok)) {
      // 已缓存时若当前页 URL 为空，补一次
      if (this.urlMap.has(tok) && this.items[this.curIdx].epToken === tok && this.curPlayUrl.length === 0) {
        const v: string | undefined = this.urlMap.get(tok);
        if (v !== undefined) {
          this.curPlayUrl = v;
        }
      }
      return;
    }
    if (this.resolvingTokens.indexOf(tok) >= 0) {
      return;
    }
    this.resolvingTokens.push(tok);
    try {
      const s: PlaybackSession = await PlaybackApi.resolveSession(tok);
      const r: ResolvedLine = await PlaybackApi.resolveAuto(s, '');
      this.urlMap.set(tok, r.url);
      // 若仍是当前条目，立即上屏播放；同时补上总集数
      if (this.items.length > 0 && this.items[this.curIdx].epToken === tok) {
        this.curPlayUrl = r.url;
        if (s.totalEpisodes > 0 && this.items[this.curIdx].totalEpisodes === 0) {
          const copy: ShortDramaItem = this.cloneItem(this.items[this.curIdx]);
          copy.totalEpisodes = s.totalEpisodes;
          this.replaceItem(this.curIdx, copy);
        }
      }
    } catch (e) {
      if (this.items.length > 0 && this.items[this.curIdx].epToken === tok) {
        this.errText = '当前短剧线路解析较慢，可下滑切换下一部';
      }
    } finally {
      const p: number = this.resolvingTokens.indexOf(tok);
      if (p >= 0) {
        this.resolvingTokens.splice(p, 1);
      }
    }
  }

  private async fillDetail(idx: number, id: string): Promise<void> {
    try {
      const d: CatalogDetail = await SouJuApi.detail(id);
      // 找到当前数组中该 id 所在位置（可能已 loadMore 追加，下标不变但更稳妥地按 id 查找）
      let targetIdx: number = idx;
      if (targetIdx < 0 || targetIdx >= this.items.length || this.items[targetIdx].id !== id) {
        targetIdx = -1;
        for (let i = 0; i < this.items.length; i++) {
          if (this.items[i].id === id) {
            targetIdx = i;
            break;
          }
        }
      }
      if (targetIdx >= 0) {
        const copy: ShortDramaItem = this.cloneItem(this.items[targetIdx]);
        copy.description = d.description.length > 0 ? d.description : d.remarks;
        copy.totalEpisodes = d.episodeCount > 0 ? d.episodeCount : d.episodes.length;
        copy.detailLoaded = true;
        this.replaceItem(targetIdx, copy);
      }
    } catch (e) {
      // 简介拉不到时以类型标签兜底
    }
  }

  private cloneItem(it: ShortDramaItem): ShortDramaItem {
    return {
      id: it.id,
      title: it.title,
      posterUrl: it.posterUrl,
      year: it.year,
      genres: it.genres.slice(),
      heatValue: it.heatValue,
      epToken: it.epToken,
      epDisplay: it.epDisplay,
      description: it.description,
      totalEpisodes: it.totalEpisodes,
      detailLoaded: it.detailLoaded
    };
  }

  private replaceItem(idx: number, copy: ShortDramaItem): void {
    const next: ShortDramaItem[] = this.items.slice();
    next[idx] = copy;
    this.items = next;
  }

  private briefOf(it: ShortDramaItem): string {
    if (it.description.length > 0) {
      return it.description;
    }
    const out: string[] = [];
    for (let i = 0; i < it.genres.length && out.length < 4; i++) {
      if (it.genres[i] !== '短剧') {
        out.push(it.genres[i]);
      }
    }
    return out.length > 0 ? out.join(' · ') : '精彩短剧，一口气看到爽';
  }

  private ctaText(it: ShortDramaItem): string {
    const n: number = it.totalEpisodes;
    return n > 0 ? '点击观看完整短剧 · 共' + n + '集' : '点击观看完整短剧';
  }

  private retryCurrent(): void {
    if (this.curIdx >= 0 && this.curIdx < this.items.length) {
      this.errText = '';
      this.resolveUrlFor(this.items[this.curIdx].epToken);
    }
  }

  @Builder
  dramaPage(it: ShortDramaItem, idx: number) {
    Stack({ alignContent: Alignment.BottomStart }) {
      // 海报背景（始终铺在最底层，起播前/加载中都有画面）
      Image(it.posterUrl)
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Cover)
        .backgroundColor('#000000')

      // 当前页挂载原生播放器（其它页不建解码器实例）
      if (idx === this.curIdx && this.curPlayUrl.length > 0) {
        AvPlayerSurface({
          srcUrl: this.curPlayUrl,
          playing: this.shouldPlay(),
          muted: false,
          loop: true,
          fillCrop: true,
          onProgress: (cur: number, dur: number): void => {
            if (idx === this.curIdx && dur > 0) {
              this.progRatio = Math.max(0, Math.min(1, cur / dur));
            }
          },
          onCompleted: (): void => {
            this.progRatio = 0;
          },
          onError: (_code: number, _msg: string): void => {}
        })
      }

      // 底部渐变遮罩，保证白色文案清晰
      Column()
        .width('100%')
        .height('46%')
        .linearGradient({
          angle: 180,
          colors: [['#00000000', 0.0], ['#CC000000', 1.0]]
        })
        .hitTestBehavior(HitTestMode.None)
        .position({ x: 0, y: '54%' })

      // 左下剧名 + 简介 + 观看完整短剧按钮
      Column() {
        Blank()
          .layoutWeight(1)
          .onClick((): void => {
            // 再次点击短剧画面进入图1式真正观看界面
            Router.pushShortDramaWatch(this.items, idx);
          })

        Text(it.title)
          .fontSize(25)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Text((it.epDisplay.length > 0 ? it.epDisplay : '第1集') + '  |  ' + this.briefOf(it))
          .fontSize(13)
          .fontColor('#D9FFFFFF')
          .maxLines(2)
          .lineHeight(19)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 8 })
          .width('100%')

        Text(this.errText.length > 0 && idx === this.curIdx ? this.errText : '上下滑切换短剧 · 点击画面进入观看')
          .fontSize(10.5)
          .fontColor('#8CFFFFFF')
          .margin({ top: 10, bottom: 14 })

        Row({ space: 12 }) {
          // 毛玻璃质感主按钮
          Row() {
            Text('▶')
              .fontSize(12)
              .fontColor('#FFFFFF')
              .margin({ right: 7 })
            Text(this.ctaText(it))
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text('›')
              .fontSize(20)
              .fontColor('#E6FFFFFF')
              .margin({ left: 6 })
          }
          .height(46)
          .layoutWeight(1)
          .padding({ left: 15, right: 14 })
          .borderRadius(23)
          .backgroundColor('#38FFFFFF')
          .backgroundBlurStyle(BlurStyle.Thin)
          .border({ width: 0.8, color: '#40FFFFFF' })
          .alignItems(VerticalAlign.Center)
          .onClick((): void => {
            Router.pushShortDramaWatch(this.items, idx);
          })

          // 右侧海报小卡 + 播放按钮
          Column() {
            Image(it.posterUrl)
              .width(60)
              .height(76)
              .objectFit(ImageFit.Cover)
              .borderRadius({ topLeft: 10, topRight: 10 })
            Row() {
              Text(this.userPaused && idx === this.curIdx ? '▶ 继续' : '❚❚ 播放')
                .fontSize(10)
                .fontColor('#FFFFFF')
            }
            .width(60)
            .height(24)
            .justifyContent(FlexAlign.Center)
            .backgroundColor('#3A3A40')
            .borderRadius({ bottomLeft: 10, bottomRight: 10 })
          }
          .width(60)
          .borderRadius(10)
          .clip(true)
          .onClick((): void => {
            if (idx === this.curIdx) {
              Router.pushShortDramaWatch(this.items, idx);
            }
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Bottom)

        // 底部细播放进度线
        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width('100%')
            .height(2)
            .backgroundColor('#26FFFFFF')
            .borderRadius(1)
          Row()
            .width((Math.max(0.02, this.progRatio) * 100) + '%')
            .height(2)
            .backgroundColor('#F2FFFFFF')
            .borderRadius(1)
        }
        .width('100%')
        .height(2)
        .margin({ top: 14, bottom: 96 })
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 16 })
      .justifyContent(FlexAlign.End)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      if (this.items.length === 0) {
        Column() {
          Blank().height(160)
          if (this.loadingFirst) {
            LoadingBlock({ text: '正在加载短剧…' })
          } else {
            Column() {
              Text(this.errText.length > 0 ? this.errText : '暂无短剧')
                .fontSize(14)
                .fontColor(Theme.TEXT_2)
              Text('重新加载')
                .fontSize(13)
                .fontColor(Theme.ACCENT_TEXT)
                .padding({ left: 22, right: 22, top: 9, bottom: 9 })
                .backgroundColor(Theme.ACCENT)
                .borderRadius(18)
                .margin({ top: 18 })
                .onClick((): void => {
                  this.loadFirst();
                })
            }
          }
        }
        .width('100%')
        .height('100%')
      } else {
        // 平板/宽屏：竖屏短剧内容限制为居中 9:16 画幅，两侧留黑，避免竖视频被横向裁满
        Column() {
          Swiper() {
            ForEach(this.items, (it: ShortDramaItem, idx: number) => {
              this.dramaPage(it, idx)
            }, (it: ShortDramaItem) => it.id)
          }
          .vertical(true)
          .loop(false)
          .indicator(false)
          .cachedCount(1)
          .width(this.winW >= 640 ? 460 : '100%')
          .height('100%')
          .onChange((index: number): void => {
            if (index !== this.curIdx) {
              this.errText = '';
              this.focusIndex(index);
            }
          })
        }
        .width('100%')
        .height('100%')
        .alignItems(HorizontalAlign.Center)
        .justifyContent(FlexAlign.Center)

        // 左上「短剧」大标题（通顶悬浮，压在画面上方）
        Row() {
          Text('短剧')
            .fontSize(31)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .layoutWeight(1)
          Text(this.userPaused ? '已暂停 · 点击继续' : '↻ 换一批')
            .fontSize(12)
            .fontColor('#E6FFFFFF')
            .padding({ left: 13, right: 13, top: 7, bottom: 7 })
            .backgroundColor('#38000000')
            .backgroundBlurStyle(BlurStyle.Thin)
            .borderRadius(16)
            .onClick((): void => {
              if (this.userPaused) {
                this.userPaused = false;
              } else {
                this.userPaused = false;
                this.loadFirst();
              }
            })
        }
        .width('100%')
        .padding({ left: 20, right: 16 })
        .margin({ top: this.topPad + 10 })
        .hitTestBehavior(HitTestMode.Default)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
    .onAreaChange((_o: Area, n: Area): void => {
      const w: number = Router.toVp(n.width);
      if (w > 100 && Math.abs(w - this.winW) > 2) {
        this.winW = w;
      }
    })
  }
}