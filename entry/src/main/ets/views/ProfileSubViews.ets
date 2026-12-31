// 「我的」页 5 个功能子视图：本地（下载的影视）、片单（同步官方收藏/片单）、通知（官方站内公告）、会话历史（AI 会话 + 本机历史）、诊断日志。
import { common } from '@kit.AbilityKit';
import { fileIo, picker as filePicker, fileUri } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { promptAction, display } from '@kit.ArkUI';
import { Theme } from '../common/Theme';
import { Router } from '../common/Router';
import { PosterCard } from '../components/Widgets';
import { AccountApi, SimpleItem, PlaylistSummary, NoticeItem, ThreadSummary, ChatLine } from '../data/AccountApi';
import { Store } from '../data/Store';
import { HistoryItem } from '../model/Models';
import { DiagLog } from '../data/DiagLog';
import { FavoriteStore } from '../data/FavoriteStore';
import { GlassCircle } from '../common/HdsGlass';
import { DownloadStore, DownloadTask } from '../data/DownloadStore';
import { PlaylistShareDialog, InputShareCodeDialog, CreatePlaylistDialog } from '../components/ShareDialogs';

export function subToast(msg: string): void {
  try {
    promptAction.showToast({ message: msg, duration: 2200 });
  } catch (e) {
    // 忽略
  }
}

export interface LocalVideoFile {
  name: string;
  path: string;
  sizeText: string;
}

function fmtSize(bytes: number): string {
  if (bytes >= 1024 * 1024 * 1024) {
    return (bytes / (1024 * 1024 * 1024)).toFixed(2) + ' GB';
  }
  return (bytes / (1024 * 1024)).toFixed(1) + ' MB';
}

// ==================== 1. 本地（下载的影视） ====================
@Component
export struct LocalSubView {
  @StorageProp('topPad') topPad: number = 36;
  @State files: LocalVideoFile[] = [];
  @State busy: boolean = false;
  @State playSrc: string = '';
  @State playName: string = '';
  @State statusMsg: string = '';
  @StorageProp('dlTick') @Watch('onDlTick') dlTick: number = 0;
  @State dlTasks: DownloadTask[] = [];
  private scroller: Scroller = new Scroller();
  private scrollRestoring: boolean = false;
  private restoreTargetY: number = 0;
  private restoreTries: number = 0;
  private restoreTimer: number = -1;

  aboutToAppear(): void {
    this.dlTasks = DownloadStore.list().slice();
    this.reload();
    const savedY: number = AppStorage.get<number>('localScrollY') ?? 0;
    if (savedY > 1) {
      this.restoreTargetY = savedY;
      this.scrollRestoring = true;
      this.scheduleScrollRestore();
    }
  }

  aboutToDisappear(): void {
    if (this.restoreTimer >= 0) {
      clearTimeout(this.restoreTimer);
      this.restoreTimer = -1;
    }
    try {
      const y: number = this.scroller.currentOffset().yOffset;
      if (y > 1) {
        AppStorage.setOrCreate<number>('localScrollY', Math.max(0, y));
      }
    } catch (e) {
      // 忽略
    }
  }

  private scheduleScrollRestore(): void {
    if (this.restoreTargetY <= 0 || this.restoreTries > 6) {
      this.scrollRestoring = false;
      return;
    }
    this.restoreTries++;
    const delay: number = this.restoreTries === 1 ? 90 : 160;
    this.restoreTimer = setTimeout((): void => {
      this.restoreTimer = -1;
      try {
        this.scroller.scrollTo({ xOffset: 0, yOffset: this.restoreTargetY, animation: false });
      } catch (e) {
        // 忽略
      }
      let curY: number = 0;
      try {
        curY = this.scroller.currentOffset().yOffset;
      } catch (e2) {
        // 忽略
      }
      if (Math.abs(curY - this.restoreTargetY) <= 4 || this.restoreTries >= 6) {
        this.scrollRestoring = false;
      } else {
        this.scheduleScrollRestore();
      }
    }, delay);
  }

  onDlTick(): void {
    this.dlTasks = DownloadStore.list().slice();
    this.reload();
  }

  private dlPercentOf(t: DownloadTask): number {
    if (t.total <= 0) {
      return 0;
    }
    return Math.min(100, Math.round(t.bytes * 100 / t.total));
  }

  private dlSizeText(bytes: number): string {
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
      return '已缓存 · ' + this.dlSizeText(t.bytes);
    }
    if (t.status === 'queued') {
      return '排队等待中' + (t.lineLabel.length > 0 ? ' · ' + t.lineLabel : '');
    }
    if (t.status === 'failed') {
      return t.error.length > 0 ? t.error : '下载失败';
    }
    const p: string = t.total > 0 ? (' · ' + this.dlPercentOf(t).toString() + '%') : '';
    const sp: string = t.speed > 0 ? (' · ' + this.dlSizeText(t.speed) + '/s') : '';
    return '缓存中 ' + this.dlSizeText(t.bytes) + (t.total > 0 ? ' / ' + this.dlSizeText(t.total) : '') + p + sp;
  }

  private playTask(t: DownloadTask): void {
    if (!DownloadStore.exists(t.filePath)) {
      subToast('缓存文件已不存在');
      DownloadStore.remove(t.id);
      return;
    }
    let src: string = t.filePath;
    try {
      src = fileUri.getUriFromPath(t.filePath);
    } catch (e) {
      src = 'file://' + t.filePath;
    }
    this.playSrc = src;
    this.playName = t.title + ' · ' + (t.epLabel.length > 0 ? t.epLabel : '正片');
  }

  private dirPath(): string {
    const ctx = getContext(this) as common.Context;
    const dir: string = ctx.filesDir + '/downloads';
    try {
      if (!fileIo.accessSync(dir)) {
        fileIo.mkdirSync(dir, true);
      }
    } catch (e) {
      // 忽略
    }
    return dir;
  }

  reload(): void {
    const out: LocalVideoFile[] = [];
    // 已被下载任务接管的缓存文件不在「本地影视」文件列表里重复展示
    const managed: string[] = [];
    const tasks: DownloadTask[] = DownloadStore.list();
    for (let i = 0; i < tasks.length; i++) {
      if (tasks[i].filePath.length > 0) {
        managed.push(tasks[i].filePath);
      }
    }
    try {
      const dir: string = this.dirPath();
      const names: string[] = fileIo.listFileSync(dir);
      for (let i = 0; i < names.length; i++) {
        const n: string = names[i];
        const low: string = n.toLowerCase();
        if (!low.endsWith('.mp4') && !low.endsWith('.mkv') && !low.endsWith('.mov') && !low.endsWith('.m4v') && !low.endsWith('.avi')) {
          continue;
        }
        const full: string = dir + '/' + n;
        if (managed.indexOf(full) >= 0) {
          continue;
        }
        try {
          const st = fileIo.statSync(full);
          out.push({ name: n, path: full, sizeText: fmtSize(st.size) });
        } catch (e) {
          // 单文件 stat 失败跳过
        }
      }
    } catch (e) {
      DiagLog.add('local', '扫描本地影视目录异常');
    }
    let doneCount: number = 0;
    for (let i = 0; i < tasks.length; i++) {
      if (tasks[i].status === 'done') {
        doneCount++;
      }
    }
    AppStorage.setOrCreate<number>('localVideoCount', out.length + doneCount);
    this.files = out;
  }

  private async importVideos(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const opt: photoAccessHelper.PhotoSelectOptions = {
        MIMEType: photoAccessHelper.PhotoViewMIMETypes.VIDEO_TYPE,
        maxSelectNumber: 9
      };
      const pv = new photoAccessHelper.PhotoViewPicker();
      const res: photoAccessHelper.PhotoSelectResult = await pv.select(opt);
      const uris: string[] = res.photoUris ?? [];
      if (uris.length === 0) {
        this.busy = false;
        return;
      }
      const dir: string = this.dirPath();
      let imported: number = 0;
      for (let i = 0; i < uris.length; i++) {
        try {
          const srcFd = fileIo.openSync(uris[i], fileIo.OpenMode.READ_ONLY);
          const extIdx: number = uris[i].lastIndexOf('.');
          const ext: string = extIdx > 0 && uris[i].length - extIdx <= 5 ? uris[i].substring(extIdx) : '.mp4';
          const dest: string = `${dir}/影视_${Date.now()}_${i}${ext}`;
          fileIo.copyFileSync(srcFd.fd, dest);
          fileIo.closeSync(srcFd);
          imported++;
        } catch (e) {
          DiagLog.add('local_import_err', '第 ' + String(i + 1) + ' 个视频导入失败');
        }
      }
      this.busy = false;
      DiagLog.add('local', `导入本地影视完成，新增 ${imported} 个`);
      this.reload();
      subToast(`已导入 ${imported} 个视频到本地影视`);
    } catch (e) {
      this.busy = false;
      DiagLog.add('local_import_cancel', '用户取消导入或选择器不可用');
    }
  }

  private delFile(f: LocalVideoFile): void {
    try {
      fileIo.unlinkSync(f.path);
      DiagLog.add('local', '删除本地视频：' + f.name);
      this.reload();
      subToast('已删除本地文件');
    } catch (e) {
      subToast('删除失败');
    }
  }

  build() {
    Stack() {
      Scroll(this.scroller) {
        Column({ space: 10 }) {
          if (this.dlTasks.length > 0) {
            Column({ space: 10 }) {
              Row() {
                Text('缓存任务')
                  .fontSize(16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#F4FBFF')
                Blank()
                Text(this.dlTasks.length.toString() + ' 项')
                  .fontSize(12)
                  .fontColor('#7FA3AA')
              }
              .width('100%')
              ForEach(this.dlTasks, (t: DownloadTask) => {
                Row({ space: 10 }) {
                  Image(t.cover.length > 0 ? t.cover : $r('app.media.ic_download'))
                    .width(46)
                    .height(64)
                    .borderRadius(8)
                    .objectFit(ImageFit.Cover)
                    .backgroundColor('#1A252C')
                  Column({ space: 4 }) {
                    Text(t.title + ' · ' + (t.epLabel.length > 0 ? t.epLabel : '正片'))
                      .fontSize(13.5)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#F4FBFF')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                    Text(this.dlStatusText(t))
                      .fontSize(11.5)
                      .fontColor(t.status === 'failed' ? '#FF8A80' : '#7FA3AA')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                    if (t.status === 'downloading') {
                      Progress({ value: this.dlPercentOf(t), total: 100, type: ProgressType.Linear })
                        .width('100%')
                        .height(4)
                        .color(Theme.ACCENT)
                        .backgroundColor('#243139')
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  if (t.status === 'done') {
                    Row({ space: 2 }) {
                      Text('播放')
                        .fontSize(12.5)
                        .fontColor(Theme.ACCENT)
                        .padding(6)
                        .onClick((): void => { this.playTask(t); })
                      Text('删除')
                        .fontSize(12.5)
                        .fontColor('#FF8A8A')
                        .padding(6)
                        .onClick((): void => {
                          DownloadStore.remove(t.id);
                          this.dlTasks = DownloadStore.list().slice();
                          this.reload();
                        })
                    }
                  } else if (t.status === 'downloading' || t.status === 'queued') {
                    Text('取消')
                      .fontSize(12.5)
                      .fontColor('#FFB4A8')
                      .padding(6)
                      .onClick((): void => {
                        DownloadStore.cancel(t.id);
                        this.dlTasks = DownloadStore.list().slice();
                        this.reload();
                      })
                  } else {
                    Row({ space: 2 }) {
                      Text('重试')
                        .fontSize(12.5)
                        .fontColor(Theme.ACCENT)
                        .padding(6)
                        .onClick((): void => {
                          DownloadStore.retry(t.id);
                          this.dlTasks = DownloadStore.list().slice();
                        })
                      Text('删除')
                        .fontSize(12.5)
                        .fontColor('#FF8A8A')
                        .padding(6)
                        .onClick((): void => {
                          DownloadStore.remove(t.id);
                          this.dlTasks = DownloadStore.list().slice();
                          this.reload();
                        })
                    }
                  }
                }
                .width('100%')
                .padding(10)
                .borderRadius(12)
                .backgroundColor('#141E25')
                .alignItems(VerticalAlign.Center)
              }, (t: DownloadTask): string => t.id + '_' + t.status + '_' + String(this.dlTick))
            }
            .width('100%')
            .padding(14)
            .backgroundColor('#0E161A')
            .borderRadius(16)
          }

          Column({ space: 8 }) {
            Text('本地影视')
              .fontSize(16).fontWeight(FontWeight.Bold).fontColor('#F4FBFF').width('100%')
            Text('这里存放已下载到本地的影视视频。你可以从相册导入已下载的视频文件，点击即可离线播放，无需联网。')
              .fontSize(12).fontColor('#9CC4CC').width('100%').lineHeight(18)
            Button(this.busy ? '正在导入…' : '导入本地视频')
              .width('100%').height(44).fontSize(14).fontWeight(FontWeight.Bold)
              .fontColor('#031114').backgroundColor(this.busy ? '#3D7D86' : '#67E8F9').borderRadius(22)
              .enabled(!this.busy)
              .onClick((): void => { this.importVideos(); })
          }
          .width('100%').padding(16).backgroundColor('#0E161A').borderRadius(16).alignItems(HorizontalAlign.Start)

          if (this.files.length === 0) {
            Column({ space: 10 }) {
              Image($r('app.media.ic_download')).width(44).height(44).fillColor('#3F6972')
              Text('暂无本地视频').fontSize(15).fontWeight(FontWeight.Medium).fontColor('#B4D8DE')
              Text('点击上方「导入本地视频」添加你下载好的影片').fontSize(12).fontColor('#6E929A')
            }
            .width('100%').padding({ top: 44, bottom: 44 }).backgroundColor('#0E161A').borderRadius(16)
          } else {
            ForEach(this.files, (f: LocalVideoFile) => {
              Row({ space: 12 }) {
                Stack() {
                  Image($r('app.media.ic_play')).width(22).height(22).fillColor(Theme.ACCENT)
                }
                .width(48).height(48).borderRadius(12).backgroundColor('#182E33')

                Column({ space: 5 }) {
                  Text(f.name).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#F4FBFF').maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(f.sizeText).fontSize(11).fontColor('#7FA3AA')
                }
                .alignItems(HorizontalAlign.Start).layoutWeight(1)

                Text('删除')
                  .fontSize(12).fontColor('#FF8A8A').padding({ left: 10, right: 4, top: 6, bottom: 6 })
                  .onClick((): void => { this.delFile(f); })
              }
              .width('100%').padding(14).backgroundColor('#0E161A').borderRadius(14)
              .onClick((): void => {
                try {
                  DiagLog.add('local_play', '播放本地视频：' + f.name);
                  this.playSrc = fileUri.getUriFromPath(f.path);
                  this.playName = f.name;
                } catch (e) {
                  this.playSrc = f.path;
                  this.playName = f.name;
                }
              })
            }, (f: LocalVideoFile): string => f.path)
          }
          Blank().height(110)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.topPad + 64, bottom: 40 })
      }
      .width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
      .onDidScroll((_x: number, y: number): void => {
        if (!this.scrollRestoring) {
          AppStorage.setOrCreate<number>('localScrollY', Math.max(0, y));
        }
      })
      .onAreaChange((_oldArea: Area, newArea: Area): void => {
        if (this.scrollRestoring && this.restoreTargetY > 1 && newArea.height > 0) {
          try {
            this.scroller.scrollTo({ xOffset: 0, yOffset: this.restoreTargetY, animation: false });
          } catch (e) {
            // 忽略
          }
        }
      })

      if (this.playSrc.length > 0) {
        Column() {
          Row() {
            Text(this.playName).fontSize(13).fontColor('#FFFFFF').layoutWeight(1).maxLines(1)
            Text('关闭播放')
              .fontSize(13).fontColor('#67E8F9').padding(8)
              .onClick((): void => { this.playSrc = ''; })
          }
          .width('100%').margin({ top: 10 })
          Video({ src: this.playSrc, previewUri: '' })
            .width('100%')
            .height('72%')
            .controls(true)
            .autoPlay(true)
            .objectFit(ImageFit.Contain)
            .margin({ top: 12 })
        }
        .width('100%').height('100%').padding({ left: 12, right: 12 }).backgroundColor('#F0000000').zIndex(60)
      }
    }
    .width('100%').height('100%')
  }
}

// ==================== 2. 片单（对应官方「我的收藏」SavedLibraryPage + 自定义片单） ====================
@Component
export struct PlaylistSubView {
  @StorageProp('topPad') topPad: number = 36;
  @StorageProp('bottomPad') bottomPad: number = 20;
  @StorageLink('accAuthed') @Watch('onAuthChanged') accAuthed: boolean = false;
  @StorageLink('subViewState') @Watch('onViewStateChange') subViewState: string = '';
  @StorageLink('favTick') @Watch('onFavChanged') favTick: number = 0;

  @State tab: string = 'fav'; // fav(默认：我的收藏) | mine | saved | explore
  @State favAll: SimpleItem[] = [];
  @State query: string = '';
  @State kindFilter: string = 'all';
  @State managing: boolean = false;
  @State selectedIds: string[] = [];
  @State confirmClear: boolean = false;
  @State favToast: string = '';

  @State playlists: PlaylistSummary[] = [];
  @State detailTitle: string = '';
  @State detailItems: SimpleItem[] = [];
  @State loading: boolean = false;
  @State errMsg: string = '';
  @State screenW: number = 390;
  private curPlaylistId: string = '';
  private favRectMap: Map<string, number[]> = new Map();
  private shareTapTs: number = 0;

  @State showCreateDialog: boolean = false;
  @State showPlShareDialog: boolean = false;
  @State plShareId: string = '';
  @State plShareTitle: string = '';
  @State plShareVis: string = '';
  @State showInputCodeDialog: boolean = false;
  @State exploreShareCode: string = '';
  @State exploreSort: string = 'hot';
  @State curPlaylistVis: string = '';
  @State curPlaylistDesc: string = '';
  @State curPlaylistPwd: string = '';
  @State showDelPlaylistConfirm: boolean = false;
  @State delPlaylistBusy: boolean = false;
  @State plShareDesc: string = '';
  @State showVisMenu: boolean = false;
  @State visBusy: boolean = false;
  @State plDetailShown: boolean = false;
  @State plDetailX: number = 0;
  @State plListX: number = 0;
  @State plDim: number = 0;
  @State plAnimating: boolean = false;
  @State detailLoading: boolean = false;
  private plSeq: number = 0;
  private plTimer: number = -1;
  private plOpenTs: number = 0;

  aboutToAppear(): void {
    const wantTab: string = AppStorage.get<string>('playlistWantTab') ?? '';
    if (wantTab.length > 0) {
      AppStorage.setOrCreate<string>('playlistWantTab', '');
      this.tab = wantTab;
      this.subViewState = 'list';
      AppStorage.setOrCreate<string>('subViewState', 'list');
    }
    const wantCode: number = AppStorage.get<number>('playlistWantOpenCode') ?? 0;
    if (wantCode > 0 && Date.now() - wantCode < 60000) {
      AppStorage.setOrCreate<number>('playlistWantOpenCode', 0);
      setTimeout((): void => { this.showInputCodeDialog = true; }, 420);
    }
    try {
      const disp = display.getDefaultDisplaySync();
      this.screenW = disp.width / disp.densityPixels;
    } catch (e) {
      this.screenW = 390;
    }
    this.refreshFav();
    if (this.tab === 'fav') {
      FavoriteStore.syncFromCloud().then((): void => {
        this.refreshFav();
      });
    } else {
      this.loadTab();
    }
  }

  private onAuthChanged(): void {
    if (this.tab === 'fav') {
      FavoriteStore.syncFromCloud().then((): void => {
        this.refreshFav();
      });
    } else {
      this.loadTab();
    }
  }

  private onFavChanged(): void {
    this.refreshFav();
  }

  private refreshFav(): void {
    this.favAll = FavoriteStore.list();
    if (this.selectedIds.length > 0) {
      const alive: string[] = this.favAll.map((x: SimpleItem): string => x.id);
      this.selectedIds = this.selectedIds.filter((id: string): boolean => alive.indexOf(id) >= 0);
    }
  }

  private showTip(msg: string): void {
    this.favToast = msg;
    promptAction.showToast({ message: msg, duration: 1700 });
  }

  private filteredFavs(): SimpleItem[] {
    const q: string = this.query.trim().toLowerCase();
    return this.favAll.filter((it: SimpleItem): boolean => {
      if (this.kindFilter !== 'all' && FavoriteStore.categoryOf(it) !== this.kindFilter) {
        return false;
      }
      if (q.length === 0) {
        return true;
      }
      const hay: string = (it.title + ' ' + it.sub + ' ' + it.badge + ' ' + (it.kindLabel ?? '')).toLowerCase();
      return hay.indexOf(q) >= 0;
    });
  }

  private facets(): string[] {
    const out: string[] = [];
    const allCats: string[] = ['短剧', '电影', '电视剧', '动漫', '综艺', '纪录片'];
    for (let i = 0; i < allCats.length; i++) {
      const cat: string = allCats[i];
      const has: boolean = this.favAll.some((it: SimpleItem): boolean => FavoriteStore.categoryOf(it) === cat);
      if (has) {
        out.push(cat);
      }
    }
    return out;
  }

  private cardW(): number {
    return Math.floor((this.screenW - 32 - 16) / 3);
  }

  private favRows(): SimpleItem[][] {
    const list: SimpleItem[] = this.filteredFavs();
    const rows: SimpleItem[][] = [];
    for (let i = 0; i < list.length; i += 3) {
      rows.push(list.slice(i, i + 3));
    }
    return rows;
  }

  private isPicked(id: string): boolean {
    return this.selectedIds.indexOf(id) >= 0;
  }

  private togglePick(id: string): void {
    if (this.isPicked(id)) {
      this.selectedIds = this.selectedIds.filter((x: string): boolean => x !== id);
    } else {
      this.selectedIds = this.selectedIds.concat([id]);
    }
  }

  private async removeSelected(): Promise<void> {
    if (this.selectedIds.length === 0) {
      return;
    }
    const ids: string[] = this.selectedIds.slice();
    this.selectedIds = [];
    this.managing = false;
    await FavoriteStore.removeMany(ids);
    this.refreshFav();
    this.showTip('已删除 ' + ids.length + ' 部收藏影片');
  }

  private async doClearAll(): Promise<void> {
    this.confirmClear = false;
    const n: number = await FavoriteStore.clearAll();
    this.managing = false;
    this.selectedIds = [];
    this.refreshFav();
    this.showTip('已清空我的收藏（' + n + ' 部）');
  }

  aboutToDisappear(): void {
    if (this.plTimer >= 0) {
      clearTimeout(this.plTimer);
      this.plTimer = -1;
    }
  }

  private onViewStateChange(): void {
    if (this.subViewState === 'list' && this.plDetailShown) {
      this.closePlaylistAnimated();
    }
  }

  // 进出片单详情：复用「设置 → 子页」同款双页推入/返回动画，列表实例始终保留（滚动位置不丢）
  private closePlaylistAnimated(): void {
    if (!this.plDetailShown) {
      return;
    }
    this.plSeq++;
    const seq: number = this.plSeq;
    if (this.plTimer >= 0) {
      clearTimeout(this.plTimer);
      this.plTimer = -1;
    }
    this.plAnimating = true;
    this.showVisMenu = false;
    // 用无回弹的缓出曲线，避免 Friction 弹簧把页面甩过头造成二次跳动
    animateTo({ duration: 320, curve: Curve.EaseOut }, (): void => {
      this.plDetailX = this.screenW;
      this.plListX = 0;
      this.plDim = 0;
    });
    this.plTimer = setTimeout((): void => {
      if (seq !== this.plSeq) {
        return;
      }
      this.plDetailShown = false;
      this.plAnimating = false;
      this.plDetailX = 0;
      this.plListX = 0;
      this.plDim = 0;
      this.curPlaylistId = '';
      this.curPlaylistVis = '';
      this.curPlaylistDesc = '';
      this.curPlaylistPwd = '';
      this.detailTitle = '';
      this.detailItems = [];
      this.detailLoading = false;
      this.showVisMenu = false;
      this.plTimer = -1;
    }, 350);
  }

  private setVisibility(target: string): void {
    if (this.visBusy || this.curPlaylistId.length === 0) {
      return;
    }
    const cur: string = this.curPlaylistVis.length > 0 ? this.curPlaylistVis : 'only_self';
    if (target === cur) {
      this.showVisMenu = false;
      return;
    }
    this.visBusy = true;
    const pid: string = this.curPlaylistId;
    const title: string = this.detailTitle;
    const desc: string = this.curPlaylistDesc;
    AccountApi.updatePlaylistVisibility(pid, title, target, 'auto', '', desc)
      .then((pwd: string): void => {
        this.visBusy = false;
        this.showVisMenu = false;
        this.curPlaylistVis = target;
        this.plShareVis = target;
        if (target === 'private' && pwd.length > 0) {
          this.curPlaylistPwd = pwd;
        }
        for (let i = 0; i < this.playlists.length; i++) {
          if (this.playlists[i].id === pid) {
            const old: PlaylistSummary = this.playlists[i];
            const np: PlaylistSummary = {
              id: old.id,
              title: old.title,
              description: old.description,
              posterUrl: old.posterUrl,
              posters: old.posters,
              count: old.count,
              ownerName: old.ownerName,
              visibility: target,
              privatePassword: target === 'private' && pwd.length > 0 ? pwd : old.privatePassword
            };
            const next: PlaylistSummary[] = this.playlists.slice();
            next[i] = np;
            this.playlists = next;
            break;
          }
        }
        if (target === 'private' && pwd.length > 0) {
          this.showTip('已设为密码访问，访问密码：' + pwd);
        } else if (target === 'public') {
          this.showTip('片单已设为公开');
        } else if (target === 'private') {
          this.showTip('片单已设为密码访问');
        } else {
          this.showTip('片单已设为仅自己可见');
        }
      })
      .catch((e: Error): void => {
        this.visBusy = false;
        const msg: string = e.message ?? '';
        this.showTip(msg.indexOf('401') >= 0 ? '登录状态已失效，请重新登录' : ('设置可见范围失败：' + (msg.length > 0 ? msg : '请稍后重试')));
      });
  }

  private loadTab(): void {
    this.loading = true;
    this.errMsg = '';
    if (this.tab === 'fav') {
      this.refreshFav();
      this.loading = false;
      FavoriteStore.syncFromCloud().then((): void => {
        this.refreshFav();
      });
      return;
    }
    let p: Promise<PlaylistSummary[]>;
    if (this.tab === 'mine') {
      p = this.accAuthed ? AccountApi.getMyPlaylists(false) : Promise.resolve([]);
    } else if (this.tab === 'saved') {
      p = this.accAuthed ? AccountApi.getMyPlaylists(true) : Promise.resolve([]);
    } else {
      p = AccountApi.getExplorePlaylists(this.exploreSort, this.exploreShareCode);
    }
    p.then((list: PlaylistSummary[]): void => {
      this.playlists = list;
      this.loading = false;
      if (this.tab === 'mine') {
        AppStorage.setOrCreate<number>('accPlaylistCount', list.length);
      }
    })
      .catch((e: Error): void => { this.errMsg = e.message ?? '加载失败'; this.loading = false; });
  }

  private openPlaylist(p: PlaylistSummary): void {
    if (this.plDetailShown && this.plAnimating) {
      return;
    }
    if (Date.now() - this.plOpenTs < 450) {
      return;
    }
    this.plOpenTs = Date.now();
    this.curPlaylistId = p.id;
    this.curPlaylistVis = p.visibility !== undefined ? p.visibility : '';
    this.curPlaylistDesc = p.description;
    this.curPlaylistPwd = p.privatePassword !== undefined ? p.privatePassword : '';
    this.detailTitle = p.title;
    this.detailItems = [];
    this.showVisMenu = false;
    this.detailLoading = true;
    this.plSeq++;
    const seq: number = this.plSeq;
    if (this.plTimer >= 0) {
      clearTimeout(this.plTimer);
      this.plTimer = -1;
    }
    this.plDetailX = this.screenW;
    this.plListX = 0;
    this.plDim = 0;
    this.plDetailShown = true;
    this.plAnimating = true;
    AppStorage.setOrCreate<string>('subViewState', 'detail');
    setTimeout((): void => {
      if (seq !== this.plSeq) {
        return;
      }
      animateTo({ duration: 340, curve: Curve.EaseOut }, (): void => {
        this.plDetailX = 0;
        this.plListX = -this.screenW * 0.26;
        this.plDim = 0.42;
      });
    }, 40);
    this.plTimer = setTimeout((): void => {
      if (seq !== this.plSeq) {
        return;
      }
      this.plAnimating = false;
      this.plTimer = -1;
    }, 410);
    AccountApi.getPlaylistItems(p.id)
      .then((items: SimpleItem[]): void => {
        this.detailItems = items;
        this.detailLoading = false;
      })
      .catch((e: Error): void => {
        this.detailLoading = false;
        this.showTip('片单加载失败：' + (e.message ?? ''));
        AppStorage.setOrCreate<string>('subViewState', 'list');
      });
  }

  private goLoginFromSub(): void {
    AppStorage.setOrCreate<number>('tabIndex', 3);
    Router.backImmediate();
    setTimeout((): void => {
      const cur: number = AppStorage.get<number>('profileLoginTick') ?? 0;
      AppStorage.setOrCreate<number>('profileLoginTick', cur + 1);
    }, 430);
  }

  @Builder
  private subTabBtn(key: string, label: string) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.tab === key ? FontWeight.Bold : FontWeight.Medium)
      .fontColor(this.tab === key ? '#031114' : '#B8CFD5')
      .backgroundColor(this.tab === key ? '#67E8F9' : '#142126')
      .borderRadius(14)
      .height(28)
      .padding({ left: 11, right: 11 })
      .onClick((): void => {
        if (this.tab !== key) {
          this.tab = key;
          this.managing = false;
          this.confirmClear = false;
          this.subViewState = 'list';
          AppStorage.setOrCreate<string>('subViewState', 'list');
          if (key !== 'explore') {
            this.exploreShareCode = '';
          }
          this.loadTab();
        }
      })
  }

  @Builder
  private kindPill(key: string, label: string) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.kindFilter === key ? FontWeight.Bold : FontWeight.Medium)
      .fontColor(this.kindFilter === key ? '#031114' : '#D5EBEF')
      .backgroundColor(this.kindFilter === key ? '#67E8F9' : '#17252B')
      .borderRadius(16)
      .height(30)
      .padding({ left: 14, right: 14 })
      .onClick((): void => {
        this.kindFilter = key;
      })
  }

  @Builder
  private favPosterCard(it: SimpleItem, cw: number) {
    Column({ space: 5 }) {
      Stack({ alignContent: Alignment.TopEnd }) {
        Image(it.posterUrl)
          .width(cw)
          .height(Math.round(cw * 1.42))
          .objectFit(ImageFit.Cover)
          .backgroundColor('#162327')
          .onAreaChange((_o: Area, n: Area): void => {
            this.favRectMap.set(it.id, [
              Number(n.globalPosition.x), Number(n.globalPosition.y),
              Number(n.width), Number(n.height)
            ]);
          })

        if (this.managing) {
          Stack() {
            Circle()
              .width(21)
              .height(21)
              .fill(this.isPicked(it.id) ? '#67E8F9' : '#99000000')
              .stroke(this.isPicked(it.id) ? '#67E8F9' : '#DDFFFFFF')
              .strokeWidth(1.6)
            if (this.isPicked(it.id)) {
              Text('✓').fontSize(13).fontColor('#031114').fontWeight(FontWeight.Bold)
            }
          }
          .width(28)
          .height(28)
          .margin({ top: 5, right: 5 })
        } else if (it.badge.length > 0) {
          Text(it.badge)
            .fontSize(9)
            .fontColor('#FFFFFF')
            .backgroundColor('#99000000')
            .borderRadius({ bottomLeft: 6 })
            .padding({ left: 5, right: 5, top: 2, bottom: 2 })
        }
      }
      .width(cw)
      .height(Math.round(cw * 1.42))
      .borderRadius(10)
      .clip(true)
      .border({ width: this.managing && this.isPicked(it.id) ? 2 : 0, color: '#67E8F9' })

      Text(it.title)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor('#F4FBFF')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width(cw)
      Text(it.kindLabel !== undefined && it.kindLabel.length > 0 ? it.kindLabel : it.sub)
        .fontSize(10)
        .fontColor('#8FB4BB')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width(cw)
    }
    .width(cw)
    .alignItems(HorizontalAlign.Start)
    .onClick((): void => {
      if (this.managing) {
        this.togglePick(it.id);
      } else {
        const r: number[] | undefined = this.favRectMap.get(it.id);
        if (r !== undefined && r[2] > 8 && r[3] > 8) {
          Router.setHeroSource(it.posterUrl, r[0], r[1], r[2], r[3], 10, 'stretch');
        } else {
          const idx: number = this.favAll.findIndex((x: SimpleItem): boolean => x.id === it.id);
          const col: number = idx >= 0 ? idx % 3 : 1;
          const cw: number = this.cardW();
          const estX: number = 16 + col * (cw + 8);
          const estY: number = this.topPad + 190 + Math.floor(Math.max(idx, 0) / 3) * (Math.round(cw * 1.42) + 44);
          Router.setHeroSource(it.posterUrl, estX, estY, cw, Math.round(cw * 1.42), 10, 'stretch');
        }
        Router.pushDetail(it.id);
      }
    })
  }

  @Builder
  private myFavContent() {
    Column({ space: 12 }) {
      // 标题行：图标 + 我的收藏 + 数量胶囊 + 管理/清空
      Row({ space: 8 }) {
        Image($r('app.media.ic_fav'))
          .width(20).height(20).fillColor('#67E8F9')
        Text('我的收藏')
          .fontSize(20).fontWeight(FontWeight.Bold).fontColor('#F4FBFF')
        Text(this.filteredFavs().length === this.favAll.length ? String(this.favAll.length) : (this.filteredFavs().length + ' / ' + this.favAll.length))
          .fontSize(12)
          .fontColor('#CFECEF')
          .border({ width: 1, color: '#3D5A63' })
          .borderRadius(12)
          .padding({ left: 8, right: 8, top: 2, bottom: 2 })

        Blank()

        if (this.favAll.length > 0) {
          Text(this.managing ? '取消' : '管理')
            .fontSize(12)
            .fontColor('#67E8F9')
            .padding({ left: 10, right: 8, top: 5, bottom: 5 })
            .onClick((): void => {
              this.managing = !this.managing;
              this.selectedIds = [];
            })
          if (!this.managing) {
            Text('清空')
              .fontSize(12)
              .fontColor('#FF9B9B')
              .padding({ left: 6, right: 2, top: 5, bottom: 5 })
              .onClick((): void => {
                this.confirmClear = !this.confirmClear;
              })
          }
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // 清空二次确认小条
      if (this.confirmClear) {
        Row() {
          Text('确定清空全部 ' + this.favAll.length + ' 部收藏吗？')
            .fontSize(12).fontColor('#F4FBFF').layoutWeight(1)
          Text('取消')
            .fontSize(12).fontColor('#9CC4CC').padding({ left: 12, right: 10 })
            .onClick((): void => { this.confirmClear = false; })
          Text('确认清空')
            .fontSize(12).fontColor('#FF8A8A').fontWeight(FontWeight.Bold)
            .padding({ left: 6, right: 4 })
            .onClick((): void => { this.doClearAll(); })
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 9, bottom: 9 })
        .backgroundColor('#2B1B1F')
        .borderRadius(10)
      }

      // 搜索框 + 管理态「删除已选(N)」按钮（官方 SavedLibraryPage 结构）
      Row({ space: 8 }) {
        Row({ space: 6 }) {
          Image($r('app.media.ic_search'))
            .width(16).height(16).fillColor('#8FB4BB')
          TextInput({ text: this.query, placeholder: '搜索标题、类型、地区' })
            .layoutWeight(1)
            .height(40)
            .fontSize(13)
            .backgroundColor(Color.Transparent)
            .fontColor('#F4FBFF')
            .placeholderColor('#6E8B93')
            .padding({ left: 0, right: 0 })
            .onChange((v: string): void => {
              this.query = v;
            })
          if (this.query.length > 0) {
            Text('×')
              .fontSize(16).fontColor('#8FB4BB').padding({ left: 4, right: 6 })
              .onClick((): void => { this.query = ''; })
          }
        }
        .layoutWeight(1)
        .height(42)
        .padding({ left: 12, right: 4 })
        .backgroundColor('#121D22')
        .borderRadius(21)
        .border({ width: 1, color: '#1E333B' })

        if (this.managing) {
          Button(this.selectedIds.length > 0 ? '删除已选(' + this.selectedIds.length + ')' : '删除已选')
            .height(40)
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.selectedIds.length > 0 ? '#FFFFFF' : '#7F9BA3')
            .backgroundColor(this.selectedIds.length > 0 ? '#D9534F' : '#1B2C33')
            .borderRadius(20)
            .onClick((): void => {
              this.removeSelected();
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // 分类胶囊（官方 kind_facets）
      if (this.facets().length > 0) {
        Scroll() {
          Row({ space: 8 }) {
            this.kindPill('all', '全部')
            ForEach(this.facets(), (cat: string) => {
              this.kindPill(cat, cat)
            }, (cat: string): string => cat)
          }
          .padding({ bottom: 2 })
        }
        .width('100%')
        .height(32)
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
      }

      // 未登录轻提示条（本机收藏可用，登录可同步官方收藏）
      if (!this.accAuthed) {
        Row({ space: 8 }) {
          Text('当前为本机收藏，登录后自动同步官方收藏夹')
            .fontSize(11).fontColor('#8FB4BB').layoutWeight(1)
          Text('登录同步')
            .fontSize(11).fontColor('#67E8F9')
            .onClick((): void => { this.goLoginFromSub(); })
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .backgroundColor('#121E24')
        .borderRadius(10)
      }

      // 海报网格 / 空态
      if (this.favAll.length === 0) {
        Column({ space: 10 }) {
          Text('还没有收藏影片').fontSize(15).fontWeight(FontWeight.Medium).fontColor('#CFECEF')
          Text('在短剧观看页或详情页点击「片单 / 收藏」即可把喜欢的影片加到这里')
            .fontSize(12).fontColor('#7F9BA3').textAlign(TextAlign.Center).lineHeight(18)
        }
        .width('100%')
        .padding({ top: 48, bottom: 48, left: 24, right: 24 })
      } else if (this.filteredFavs().length === 0) {
        Text('没有匹配的内容')
          .fontSize(14).fontColor('#8FB4BB').width('100%').padding(40).textAlign(TextAlign.Center)
      } else {
        Column({ space: 12 }) {
          ForEach(this.favRows(), (row: SimpleItem[], ri: number) => {
            Row({ space: 8 }) {
              ForEach(row, (it: SimpleItem) => {
                this.favPosterCard(it, this.cardW())
              }, (it: SimpleItem): string => it.id)
              if (row.length < 3) {
                ForEach([0, 1], (k: number) => {
                  if (row.length + k < 3) {
                    Blank().width(this.cardW())
                  }
                }, (k: number): string => 'ph_' + ri + '_' + k)
              }
            }
            .width('100%')
          }, (row: SimpleItem[], ri: number): string => row.map((it: SimpleItem): string => it.id).join('_') + '_' + ri)
        }
        .width('100%')
      }
    }
    .width('100%')
  }

  @Builder
  private exploreBar() {
    Column({ space: 10 }) {
      if (this.exploreShareCode.length > 0) {
        Row() {
          Column({ space: 3 }) {
            Text('好友分享片单').fontSize(13).fontWeight(FontWeight.Bold).fontColor(Theme.ACCENT)
            Text('来自分享码 ' + this.exploreShareCode).fontSize(11).fontColor('#9CC4CC')
          }
          .alignItems(HorizontalAlign.Start).layoutWeight(1)
          Button('退出好友')
            .height(32).fontSize(12).backgroundColor('#1D3238').fontColor('#F4FBFF').borderRadius(16)
            .onClick((): void => {
              this.exploreShareCode = '';
              this.loadTab();
            })
        }
        .width('100%').padding(12).backgroundColor('#122328').borderRadius(12)
      } else {
        Row() {
          Row({ space: 6 }) {
            Text('热门')
              .fontSize(12).fontWeight(this.exploreSort === 'hot' ? FontWeight.Bold : FontWeight.Normal)
              .fontColor(this.exploreSort === 'hot' ? '#031114' : '#B8CFD5')
              .backgroundColor(this.exploreSort === 'hot' ? '#67E8F9' : '#142126')
              .borderRadius(14).height(28).padding({ left: 12, right: 12 })
              .onClick((): void => {
                if (this.exploreSort !== 'hot') {
                  this.exploreSort = 'hot';
                  this.loadTab();
                }
              })
            Text('最新')
              .fontSize(12).fontWeight(this.exploreSort === 'latest' ? FontWeight.Bold : FontWeight.Normal)
              .fontColor(this.exploreSort === 'latest' ? '#031114' : '#B8CFD5')
              .backgroundColor(this.exploreSort === 'latest' ? '#67E8F9' : '#142126')
              .borderRadius(14).height(28).padding({ left: 12, right: 12 })
              .onClick((): void => {
                if (this.exploreSort !== 'latest') {
                  this.exploreSort = 'latest';
                  this.loadTab();
                }
              })
          }
          Blank()
          Row({ space: 5 }) {
            Image($r('app.media.ic_key')).width(15).height(15)
            Text('输入分享码').fontSize(12).fontColor(Theme.ACCENT)
          }
          .height(28).padding({ left: 10, right: 10 }).backgroundColor('#142A30').borderRadius(14)
          .onClick((): void => { this.showInputCodeDialog = true; })
        }
        .width('100%')
      }
    }
    .width('100%')
  }

  @Builder
  private mineBar() {
    Row() {
      Text(this.playlists.length + ' 个片单').fontSize(12).fontColor('#8FB4BB').layoutWeight(1)
      Row({ space: 5 }) {
        Image($r('app.media.ic_plus_white')).width(13).height(13)
        Text('新建片单').fontSize(12).fontWeight(FontWeight.Bold).fontColor('#031114')
      }
      .height(32).padding({ left: 12, right: 12 }).backgroundColor('#67E8F9').borderRadius(16)
      .onClick((): void => { this.showCreateDialog = true; })
    }
    .width('100%')
  }

  private openShareFor(p: PlaylistSummary): void {
    this.shareTapTs = Date.now();
    this.plShareId = p.id;
    this.plShareTitle = p.title;
    this.plShareDesc = p.description;
    this.plShareVis = p.visibility !== undefined ? p.visibility : '';
    this.showPlShareDialog = true;
  }

  // 删除我创建的片单（先弹确认，防误删）
  private confirmDeleteMyPlaylist(): void {
    if (this.delPlaylistBusy || this.curPlaylistId.length === 0) {
      return;
    }
    this.delPlaylistBusy = true;
    const pid: string = this.curPlaylistId;
    AccountApi.deletePlaylist(pid)
      .then((): void => {
        this.delPlaylistBusy = false;
        this.showDelPlaylistConfirm = false;
        const deletedTitle: string = this.detailTitle;
        this.playlists = this.playlists.filter((p: PlaylistSummary): boolean => p.id !== pid);
        if (this.tab === 'mine') {
          AppStorage.setOrCreate<number>('accPlaylistCount', this.playlists.length);
        }
        this.showTip('已删除片单「' + deletedTitle + '」');
        // 交给 onViewStateChange 播放返回动画，列表实例保留不重载
        AppStorage.setOrCreate<string>('subViewState', 'list');
      })
      .catch((e: Error): void => {
        this.delPlaylistBusy = false;
        const msg: string = e.message ?? '';
        this.showTip(msg.indexOf('401') >= 0 ? '请先登录后再删除片单' : ('删除失败：' + (msg.length > 0 ? msg : '请稍后重试')));
      });
  }

  @Builder
  private visOpt(key: string, label: string, sub: string) {
    Row({ space: 8 }) {
      Column({ space: 3 }) {
        Text(label).fontSize(13.5)
          .fontColor((key === 'only_self' && this.curPlaylistVis.length === 0) || this.curPlaylistVis === key ? '#67E8F9' : '#F4FBFF')
          .fontWeight(FontWeight.Medium)
        Text(sub).fontSize(10.5).fontColor('#8FB4BB').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (key === 'private' && this.curPlaylistPwd.length > 0) {
          Text('访问码：' + this.curPlaylistPwd)
            .fontSize(11.5).fontColor('#67E8F9').fontWeight(FontWeight.Medium)
            .copyOption(CopyOptions.LocalDevice)
        }
      }
      .alignItems(HorizontalAlign.Start).layoutWeight(1)
      if ((key === 'only_self' && this.curPlaylistVis.length === 0) || this.curPlaylistVis === key) {
        Text('✓').fontSize(14).fontColor('#67E8F9')
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 9, bottom: 9 })
    .onClick((): void => { this.setVisibility(key); })
  }

  private gridTpl(): string {
    try {
      const w: number = display.getDefaultDisplaySync().width / display.getDefaultDisplaySync().densityPixels;
      if (w >= 1000) {
        return '1fr 1fr 1fr 1fr 1fr 1fr';
      }
      if (w >= 640) {
        return '1fr 1fr 1fr 1fr 1fr';
      }
    } catch (e) {
      // 默认手机列数
    }
    return '1fr 1fr 1fr';
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 列表层常驻挂载：进出片单详情做推入/返回动画时保留实例与滚动位置，不重建不闪加载
      Scroll() {
        Column({ space: 14 }) {
          // 次级视图切换：默认落在官方「我的收藏」
          Scroll() {
            Row({ space: 8 }) {
              this.subTabBtn('fav', '我的收藏')
              this.subTabBtn('mine', '我的片单')
              this.subTabBtn('saved', '收藏片单')
              this.subTabBtn('explore', '发现片单')
            }
          }
          .width('100%').height(32).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)

          if (this.tab === 'explore') {
            this.exploreBar()
          }
          if (this.tab === 'mine' && this.accAuthed && !this.loading) {
            this.mineBar()
          }

          if (this.tab === 'fav') {
            this.myFavContent()
          } else if (this.loading) {
            Column() { LoadingProgress().width(32).height(32).color(Theme.ACCENT) }.width('100%').padding(40)
          } else if ((this.tab !== 'explore' && !this.accAuthed)) {
            Column({ space: 14 }) {
              Text('同步官方片单').fontSize(16).fontWeight(FontWeight.Bold).fontColor('#F4FBFF').width('100%')
              Text('自定义片单登录官方账号后自动同步；若只需收藏影片，直接使用「我的收藏」即可（无需登录也可保存在本机）。')
                .fontSize(13).fontColor('#9CC4CC').width('100%').lineHeight(20)
              Button('登录官方账号')
                .width('100%').height(44).fontSize(15).fontWeight(FontWeight.Bold).fontColor('#031114')
                .backgroundColor('#67E8F9').borderRadius(22)
                .onClick((): void => { this.goLoginFromSub(); })
            }
            .width('90%').alignItems(HorizontalAlign.Start).padding(18).backgroundColor('#0E161A').borderRadius(16)
          } else {
            Column({ space: 10 }) {
              if (this.errMsg.length > 0) {
                Column({ space: 8 }) {
                  Text(this.tab === 'explore' && this.exploreShareCode.length > 0 && (this.errMsg.indexOf('401') >= 0 || this.errMsg.toLowerCase().indexOf('login') >= 0) ? '查看好友分享片单需要登录账号' : this.errMsg)
                    .fontSize(12).fontColor('#FF9A9A').width('100%')
                  if (this.tab === 'explore' && this.exploreShareCode.length > 0) {
                    Button('登录后查看').height(34).fontSize(12).backgroundColor('#67E8F9').fontColor('#031114').borderRadius(17)
                      .onClick((): void => { this.goLoginFromSub(); })
                  }
                }.width('100%').padding(12)
              }
              if (this.playlists.length === 0 && this.errMsg.length === 0) {
                Text(this.tab === 'mine' ? '还没有创建片单，点上方「+ 新建片单」创建你的第一个片单' : (this.exploreShareCode.length > 0 ? '该好友暂时没有分享片单' : '暂无片单'))
                  .fontSize(13).fontColor('#8FB4BB').textAlign(TextAlign.Center).width('100%').padding(28)
              }
              ForEach(this.playlists, (p: PlaylistSummary) => {
                Row({ space: 12 }) {
                  Stack({ alignContent: Alignment.TopStart }) {
                    if (p.posterUrl.length > 0) {
                      Image(p.posterUrl).width(66).height(88).borderRadius(10).objectFit(ImageFit.Cover)
                    } else {
                      Image($r('app.media.ic_fav')).width(26).height(26).fillColor('#67E8F9').margin(20)
                    }
                    Text(p.count + '部')
                      .fontSize(10).fontColor('#FFFFFF').backgroundColor('#99000000')
                      .borderRadius({ bottomRight: 8 }).padding({ left: 5, right: 5, top: 2, bottom: 2 })
                  }
                  .width(66).height(88).backgroundColor('#162327').borderRadius(10).clip(true)

                  Column({ space: 6 }) {
                    Text(p.title).fontSize(15).fontWeight(FontWeight.Bold).fontColor('#F4FBFF').maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(p.description.length > 0 ? p.description : (p.ownerName.length > 0 ? '来自 ' + p.ownerName : '官方片单'))
                      .fontSize(12).fontColor('#8FB4BB').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                    Row({ space: 6 }) {
                      Text(p.count + ' 部影片').fontSize(11).fontColor(Theme.ACCENT)
                      if (this.tab === 'mine' && p.visibility === 'private') {
                        Text('密码访问').fontSize(10).fontColor('#8FB4BB')
                      } else if (this.tab === 'mine' && p.visibility === 'public') {
                        Text('公开').fontSize(10).fontColor('#8FB4BB')
                      }
                    }
                  }
                  .alignItems(HorizontalAlign.Start).layoutWeight(1)

                  GlassCircle({
                    iconRes: $r('app.media.ic_share'),
                    btnSize: 34,
                    glyphSize: 18,
                    onTap: (): void => { this.openShareFor(p); }
                  })
                  Image($r('app.media.ic_right')).width(16).height(16).fillColor('#6F939B')
                }
                .width('100%').padding(12).backgroundColor('#0E161A').borderRadius(14)
                .onClick((): void => {
                  if (Date.now() - this.shareTapTs < 350) {
                    return;
                  }
                  this.openPlaylist(p);
                })
              }, (p: PlaylistSummary): string => p.id)
            }
            .width('100%')
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 16, right: 16, top: this.topPad + 56, bottom: this.bottomPad + 36 })
      }
      .width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
      .backgroundColor(Theme.BG)
      .translate({ x: this.plListX })
      .shadow(this.plAnimating ? { radius: 30, color: '#B3000000', offsetX: -12, offsetY: 0 } : { radius: 0, color: Color.Transparent })
      .zIndex(1)

      // 推入时底层列表暗化
      Column()
        .width('100%').height('100%')
        .backgroundColor('#000000')
        .opacity(this.plDim)
        .hitTestBehavior(HitTestMode.None)
        .zIndex(2)

      // 片单详情层：右侧滑入 / 向右滑出，与设置子页一致
      if (this.plDetailShown) {
        Stack({ alignContent: Alignment.TopStart }) {
          if (this.detailItems.length > 0 && this.detailItems[0].posterUrl.length > 0) {
            Image(this.detailItems[0].posterUrl)
              .width('100%').height(330).objectFit(ImageFit.Cover)
              .opacity(0.38)
          }
          Column() {}
          .width('100%').height(330)
          .linearGradient({ angle: 180, colors: [['#33050708', 0.0], ['#B3050708', 0.6], ['#FF050708', 1.0]] })

          Scroll() {
            Column({ space: 12 }) {
              Row({ space: 10 }) {
                Column({ space: 4 }) {
                  Text(this.detailTitle).fontSize(21).fontWeight(FontWeight.Bold).fontColor('#F4FBFF').maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(this.detailItems.length + ' 部影片' + (this.curPlaylistVis === 'private' ? ' · 密码访问' : (this.curPlaylistVis === 'public' ? ' · 公开' : (this.curPlaylistVis === 'only_self' ? ' · 仅自己可见' : ''))))
                    .fontSize(12).fontColor('#9CC4CC')
                }
                .alignItems(HorizontalAlign.Start).layoutWeight(1)

                Row({ space: 10 }) {
                  if (this.tab === 'mine') {
                    GlassCircle({
                      iconRes: $r('app.media.ic_trash'),
                      btnSize: 38,
                      glyphSize: 19,
                      onTap: (): void => {
                        this.showDelPlaylistConfirm = true;
                      }
                    })
                  }
                  GlassCircle({
                    iconRes: $r('app.media.ic_share'),
                    btnSize: 38,
                    glyphSize: 20,
                    onTap: (): void => {
                      this.plShareId = this.curPlaylistId;
                      this.plShareTitle = this.detailTitle;
                      this.plShareDesc = this.curPlaylistDesc;
                      this.plShareVis = this.curPlaylistVis;
                      this.showPlShareDialog = true;
                    }
                  })
                  if (this.tab === 'mine') {
                    GlassCircle({
                      iconRes: $r('app.media.ic_dots4'),
                      btnSize: 38,
                      glyphSize: 19,
                      onTap: (): void => {
                        this.showVisMenu = !this.showVisMenu;
                      }
                    })
                  }
                }
                .alignItems(VerticalAlign.Center)
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              if (this.detailLoading) {
                Column() { LoadingProgress().width(32).height(32).color(Theme.ACCENT) }.width('100%').padding(30)
              } else if (this.detailItems.length === 0) {
                Text('这个片单里还没有影片').fontSize(13).fontColor('#9CC4CC').width('100%').textAlign(TextAlign.Center).padding(30)
              } else {
                Grid() {
                  ForEach(this.detailItems, (it: SimpleItem) => {
                    GridItem() {
                      PosterCard({
                        posterUrl: it.posterUrl, title: it.title, sub: it.sub, badge: it.badge,
                        onTap: (): void => { Router.pushDetail(it.id); }
                      })
                    }
                  }, (it: SimpleItem): string => it.id)
                }
                .columnsTemplate(this.gridTpl()).columnsGap(10).rowsGap(12)
                .width('100%')
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding({ left: 16, right: 16, top: this.topPad + 56, bottom: 48 })
          }
          .width('100%').height('100%')
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
          .backgroundColor(Color.Transparent)

          if (this.showVisMenu) {
            Column()
              .width('100%').height('100%')
              .backgroundColor(Color.Transparent)
              .zIndex(250)
              .onClick((): void => { this.showVisMenu = false; })
            Column() {
              Text('片单可见范围')
                .fontSize(11).fontColor('#7FA3AA')
                .width('100%').padding({ left: 12, right: 12, top: 10, bottom: 6 })
              this.visOpt('only_self', '仅自己可见', '只有自己能看到该片单')
              this.visOpt('public', '公开', '好友可通过分享链接查看')
              this.visOpt('private', '密码访问', '好友需输入访问密码查看')
              if (this.visBusy) {
                Row({ space: 6 }) {
                  LoadingProgress().width(14).height(14).color(Theme.ACCENT)
                  Text('正在设置…').fontSize(11).fontColor('#8FB4BB')
                }
                .width('100%').padding({ left: 12, right: 12, top: 4, bottom: 8 })
              }
            }
            .width(214)
            .padding({ top: 2, bottom: 8 })
            .backgroundColor('#18252C')
            .borderRadius(16)
            .border({ width: 1, color: '#2A424A' })
            .shadow({ radius: 24, color: '#99000000', offsetX: 0, offsetY: 8 })
            .position({ x: this.screenW - 16 - 214, y: this.topPad + 104 })
            .zIndex(260)
          }
        }
        .width('100%').height('100%')
        .backgroundColor(Theme.BG)
        .clip(true)
        .translate({ x: this.plDetailX })
        .shadow({ radius: 30, color: '#B3000000', offsetX: -12, offsetY: 0 })
        .zIndex(3)
      }

      if (this.showDelPlaylistConfirm) {
        Stack({ alignContent: Alignment.Center }) {
          Column() {}
          .width('100%').height('100%')
          .backgroundColor('#99000000')
          .onClick((): void => {
            if (!this.delPlaylistBusy) {
              this.showDelPlaylistConfirm = false;
            }
          })
          Column({ space: 14 }) {
            Text('删除片单').fontSize(18).fontWeight(FontWeight.Bold).fontColor('#F4FBFF')
            Text('确定删除片单「' + this.detailTitle + '」吗？删除后片单及其中的影片记录将无法恢复。')
              .fontSize(13).fontColor('#9CC4CC').lineHeight(20).width('100%').textAlign(TextAlign.Center)
            Row({ space: 10 }) {
              Button('取消')
                .height(42).layoutWeight(1).fontSize(14).fontColor('#D5EBEF').backgroundColor('#1B2A30').borderRadius(21)
                .enabled(!this.delPlaylistBusy)
                .onClick((): void => { this.showDelPlaylistConfirm = false; })
              Button(this.delPlaylistBusy ? '删除中…' : '删除')
                .height(42).layoutWeight(1).fontSize(14).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').backgroundColor('#E5484D').borderRadius(21)
                .enabled(!this.delPlaylistBusy)
                .onClick((): void => { this.confirmDeleteMyPlaylist(); })
            }
            .width('100%').margin({ top: 4 })
          }
          .width('84%')
          .padding(20)
          .backgroundColor('#122026')
          .borderRadius(20)
          .border({ width: 1, color: '#2A424A' })
          .onClick((): void => {})
        }
        .width('100%').height('100%')
        .zIndex(280)
      }
      if (this.showCreateDialog) {
        Stack({ alignContent: Alignment.TopStart }) {
          CreatePlaylistDialog({
            onClose: (): void => { this.showCreateDialog = false; },
            onCreated: (p: PlaylistSummary): void => {
              if (this.tab !== 'mine') {
                this.tab = 'mine';
              }
              this.subViewState = 'list';
              AppStorage.setOrCreate<string>('subViewState', 'list');
              this.loadTab();
            }
          })
        }
        .width('100%').height('100%')
        .zIndex(290)
      }
      if (this.showPlShareDialog && this.plShareId.length > 0) {
        Stack({ alignContent: Alignment.TopStart }) {
          PlaylistShareDialog({
            playlistId: this.plShareId,
            playlistTitle: this.plShareTitle,
            playlistDescription: this.plShareDesc,
            plVisibility: this.plShareVis,
            onClose: (): void => {
              this.showPlShareDialog = false;
              if (this.subViewState === 'detail') {
                this.plShareVis = this.curPlaylistVis;
              } else {
                this.loadTab();
              }
            },
            onVisChanged: (v: string): void => {
              this.plShareVis = v;
              if (this.curPlaylistId === this.plShareId) {
                this.curPlaylistVis = v;
              }
              for (let i = 0; i < this.playlists.length; i++) {
                if (this.playlists[i].id === this.plShareId) {
                  const np: PlaylistSummary = {
                    id: this.playlists[i].id,
                    title: this.playlists[i].title,
                    description: this.playlists[i].description,
                    posterUrl: this.playlists[i].posterUrl,
                    posters: this.playlists[i].posters,
                    count: this.playlists[i].count,
                    ownerName: this.playlists[i].ownerName,
                    visibility: v,
                    privatePassword: this.playlists[i].privatePassword
                  };
                  const next: PlaylistSummary[] = this.playlists.slice();
                  next[i] = np;
                  this.playlists = next;
                }
              }
            }
          })
        }
        .width('100%').height('100%')
        .zIndex(290)
      }
      if (this.showInputCodeDialog) {
        Stack({ alignContent: Alignment.TopStart }) {
          InputShareCodeDialog({
            onClose: (): void => { this.showInputCodeDialog = false; },
            onAccepted: (code: string): void => {
              this.tab = 'explore';
              this.exploreShareCode = code;
              this.subViewState = 'list';
              AppStorage.setOrCreate<string>('subViewState', 'list');
              this.loadTab();
            },
            onGoLogin: (): void => { this.goLoginFromSub(); }
          })
        }
        .width('100%').height('100%')
        .zIndex(290)
      }
    }
    .width('100%').height('100%')
  }
}
// ==================== 3. 通知（官方站内通知） ====================
@Component
export struct NoticeSubView {
  @StorageProp('topPad') topPad: number = 36;
  @State list: NoticeItem[] = [];
  @State loading: boolean = true;
  @State expandedId: string = '';

  aboutToAppear(): void {
    AccountApi.getNotices()
      .then((items: NoticeItem[]): void => {
        this.list = items;
        this.loading = false;
        if (items.length > 0) {
          AccountApi.markNoticesRead(items[0].id);
        }
      })
      .catch((): void => {
        this.loading = false;
      });
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        if (this.loading) {
          Column() { LoadingProgress().width(32).height(32).color(Theme.ACCENT) }.width('100%').padding(40)
        } else {
          if (this.list.length === 0) {
            Text('暂时没有站内通知').fontSize(13).fontColor('#8FB4BB').width('100%').textAlign(TextAlign.Center).padding(30)
          }
          ForEach(this.list, (n: NoticeItem) => {
            Column({ space: 8 }) {
              Row() {
                Text(n.title).fontSize(15).fontWeight(FontWeight.Bold).fontColor('#F4FBFF').layoutWeight(1)
                Text(n.date).fontSize(11).fontColor('#7FA3AA').margin({ left: 8 })
              }
              .width('100%')
              Text(this.expandedId === n.id ? n.body : (n.summary.length > 0 ? n.summary : n.body))
                .fontSize(13).fontColor('#B4D8DE').lineHeight(20).width('100%')
            }
            .width('100%').alignItems(HorizontalAlign.Start).padding(14).backgroundColor('#0E161A').borderRadius(14)
            .onClick((): void => {
              this.expandedId = this.expandedId === n.id ? '' : n.id;
            })
          }, (n: NoticeItem): string => n.id)
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.topPad + 64, bottom: 40 })
    }
    .width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }
}

// ==================== 4. 会话历史（官方 AI 会话 + 本机浏览历史） ====================
@Component
export struct SessionsSubView {
  @StorageProp('topPad') topPad: number = 36;
  @StorageLink('accAuthed') accAuthed: boolean = false;
  @State threads: ThreadSummary[] = [];
  @State loading: boolean = false;
  @State activeThread: string = '';
  @State activeTitle: string = '';
  @State chat: ChatLine[] = [];
  @State chatLoading: boolean = false;
  @State deletingThreadId: string = '';
  @State clearingThreads: boolean = false;

  aboutToAppear(): void {
    AppStorage.setOrCreate<string>('subViewState', '');
    this.loadThreads();
  }

  private loadThreads(): void {
    if (!this.accAuthed) {
      return;
    }
    this.loading = true;
    AccountApi.getThreads()
      .then((t: ThreadSummary[]): void => { this.threads = t; this.loading = false; })
      .catch((): void => { this.loading = false; });
  }

  private openThread(t: ThreadSummary): void {
    this.activeThread = t.id;
    this.activeTitle = t.title;
    this.chat = [];
    this.chatLoading = true;
    AccountApi.getThreadMessages(t.id)
      .then((c: ChatLine[]): void => { this.chat = c; this.chatLoading = false; })
      .catch((): void => { this.chatLoading = false; });
  }

  private confirmDeleteThread(t: ThreadSummary): void {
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
          this.doDeleteThread(t);
        }
      }
    });
  }

  private doDeleteThread(t: ThreadSummary): void {
    if (this.deletingThreadId.length > 0) {
      return;
    }
    this.deletingThreadId = t.id;
    AccountApi.deleteThread(t.id)
      .then((): void => {
        this.deletingThreadId = '';
        this.threads = this.threads.filter((x: ThreadSummary): boolean => x.id !== t.id);
        if (this.activeThread === t.id) {
          this.activeThread = '';
          this.activeTitle = '';
          this.chat = [];
        }
        subToast('已删除历史会话');
      })
      .catch((e: Error): void => {
        this.deletingThreadId = '';
        subToast('删除失败：' + e.message);
      });
  }

  private confirmClearThreads(): void {
    if (this.threads.length === 0 || this.deletingThreadId.length > 0 || this.clearingThreads) {
      return;
    }
    AlertDialog.show({
      title: '清空历史会话',
      message: '确定清空全部 ' + this.threads.length + ' 条历史会话吗？清空后不可恢复。',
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
          this.doClearThreads();
        }
      }
    });
  }

  private doClearThreads(): void {
    if (this.threads.length === 0 || this.clearingThreads) {
      return;
    }
    const ids: string[] = this.threads.map((t: ThreadSummary): string => t.id);
    this.clearingThreads = true;
    AccountApi.deleteThreads(ids)
      .then((): void => {
        this.clearingThreads = false;
        this.threads = [];
        if (ids.indexOf(this.activeThread) >= 0) {
          this.activeThread = '';
          this.activeTitle = '';
          this.chat = [];
        }
        subToast('历史会话已清空');
      })
      .catch((e: Error): void => {
        this.clearingThreads = false;
        subToast('清空失败：' + e.message);
      });
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        if (this.activeThread.length > 0) {
          Row() {
            Text('‹ 返回会话列表').fontSize(13).fontColor(Theme.ACCENT)
              .onClick((): void => { this.activeThread = ''; })
            Blank()
            Text('去 AI 搜剧')
              .fontSize(12).fontColor('#031114').backgroundColor('#67E8F9').borderRadius(12)
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .onClick((): void => { Router.askAi(this.activeTitle); })
          }
          .width('100%')
          Text(this.activeTitle).fontSize(18).fontWeight(FontWeight.Bold).fontColor('#F4FBFF').width('100%')

          if (this.chatLoading) {
            Column() { LoadingProgress().width(28).height(28).color(Theme.ACCENT) }.width('100%').padding(24)
          } else if (this.chat.length === 0) {
            Text('该会话暂无消息记录').fontSize(12).fontColor('#8FB4BB').width('100%').padding(20)
          } else {
            ForEach(this.chat, (c: ChatLine, idx: number) => {
              Row() {
                if (c.role === 'user') { Blank().layoutWeight(1) }
                Text(c.text)
                  .fontSize(13)
                  .fontColor(c.role === 'user' ? '#031114' : '#E4F5F8')
                  .backgroundColor(c.role === 'user' ? '#67E8F9' : '#142227')
                  .borderRadius(14)
                  .padding(12)
                  .constraintSize({ maxWidth: '82%' })
                if (c.role !== 'user') { Blank().layoutWeight(1) }
              }
              .width('100%')
            }, (c: ChatLine, idx: number): string => String(idx))
          }
        } else {
          // 官方 AI 会话列表
          Column({ space: 10 }) {
            Row({ space: 14 }) {
              Text('AI 找剧会话').fontSize(15).fontWeight(FontWeight.Bold).fontColor('#F4FBFF').layoutWeight(1)
              if (this.accAuthed) {
                if (this.threads.length > 0 && !this.loading) {
                  Text(this.clearingThreads ? '清空中…' : '清空')
                    .fontSize(12)
                    .fontColor(this.clearingThreads ? '#6E929A' : '#FF8A8A')
                    .padding({ top: 4, bottom: 4 })
                    .onClick((): void => { this.confirmClearThreads(); })
                }
                Text('刷新').fontSize(12).fontColor(Theme.ACCENT).padding({ top: 4, bottom: 4 })
                  .onClick((): void => { this.loadThreads(); })
              }
            }
            .width('100%')

            if (!this.accAuthed) {
              Column({ space: 10 }) {
                Text('登录官方账号后，这里会同步你在官方账号中的 AI 找剧会话历史。')
                  .fontSize(13).fontColor('#9CC4CC').width('100%').lineHeight(19)
                Button('登录官方账号')
                  .width('100%').height(40).fontSize(13).fontWeight(FontWeight.Bold).fontColor('#031114')
                  .backgroundColor('#67E8F9').borderRadius(20)
                  .onClick((): void => {
                    AppStorage.setOrCreate<number>('tabIndex', 3);
                    Router.backImmediate();
                    setTimeout((): void => {
                      const cur: number = AppStorage.get<number>('profileLoginTick') ?? 0;
                      AppStorage.setOrCreate<number>('profileLoginTick', cur + 1);
                    }, 220);
                  })
              }
              .width('100%').padding(14).backgroundColor('#0E161A').borderRadius(14)
            } else if (this.loading) {
              Column() { LoadingProgress().width(28).height(28).color(Theme.ACCENT) }.width('100%').padding(20)
            } else if (this.threads.length === 0) {
              Text('暂无 AI 会话记录，去「AI 搜剧」提问后会自动同步到这里')
                .fontSize(12).fontColor('#8FB4BB').width('100%').padding(18).backgroundColor('#0E161A').borderRadius(14)
            } else {
              ForEach(this.threads, (t: ThreadSummary) => {
                Row() {
                  Row() {
                    Column({ space: 4 }) {
                      Text(t.title).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#F4FBFF').maxLines(1)
                      Text(t.updatedAt).fontSize(11).fontColor('#7FA3AA')
                    }
                    .alignItems(HorizontalAlign.Start).layoutWeight(1)
                    Image($r('app.media.ic_right')).width(14).height(14).fillColor('#6F939B')
                  }
                  .layoutWeight(1).alignItems(VerticalAlign.Center)
                  .onClick((): void => { this.openThread(t); })
                  Stack({ alignContent: Alignment.Center }) {
                    if (this.deletingThreadId === t.id) {
                      LoadingProgress().width(16).height(16).color('#7FA3AA')
                    } else {
                      Image($r('app.media.ic_trash_line')).width(17).height(17).objectFit(ImageFit.Contain).opacity(0.72)
                    }
                  }
                  .width(34).height(34).margin({ left: 4 })
                  .onClick((): void => { this.confirmDeleteThread(t); })
                }
                .width('100%').padding(14).backgroundColor('#0E161A').borderRadius(12)
              }, (t: ThreadSummary): string => t.id)
            }
          }
          .width('100%').alignItems(HorizontalAlign.Start)

          // 本机浏览历史（会话历史相关的本地记录，始终可见可用）
          Column({ space: 12 }) {
            Text('本机最近浏览记录').fontSize(15).fontWeight(FontWeight.Bold).fontColor('#F4FBFF').width('100%')
            if (Store.getHistory().length === 0) {
              Text('本机暂无最近浏览记录').fontSize(12).fontColor('#8FB4BB').padding(16).width('100%').backgroundColor('#0E161A').borderRadius(12)
            } else {
              Grid() {
                ForEach(Store.getHistory().slice(0, 12), (h: HistoryItem) => {
                  GridItem() {
                    PosterCard({
                      posterUrl: h.posterUrl, title: h.title, sub: h.subtitle, badge: '',
                      onTap: (): void => { Router.pushDetail(h.id); }
                    })
                  }
                }, (h: HistoryItem): string => h.id)
              }
              .columnsTemplate('1fr 1fr 1fr').columnsGap(10).rowsGap(12).width('100%')
            }
          }
          .width('100%').alignItems(HorizontalAlign.Start)
        }
      }
      .width('100%').padding({ left: 16, right: 16, top: this.topPad + 64, bottom: 40 })
    }
    .width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }
}

// ==================== 5. 诊断日志（参考官方设置面板分组卡片样式，导出位置自选） ====================
@Component
export struct DiagSubView {
  @StorageProp('topPad') topPad: number = 36;
  @State logEnabled: boolean = DiagLog.isEnabled();
  @State logText: string = '';
  @State countText: string = '';
  @State exportUri: string = '';
  @State exportBusy: boolean = false;

  aboutToAppear(): void {
    this.refresh();
  }

  private refresh(): void {
    const all: string[] = DiagLog.getLines();
    this.countText = `${all.length} 条记录 · ${(DiagLog.sizeBytes() / 1024).toFixed(1)} KB`;
    const tail: string[] = all.slice(-80);
    this.logText = tail.length > 0 ? tail.join('\n') : '（当前暂无日志）';
  }

  private async exportLogs(): Promise<void> {
    if (this.exportBusy) {
      return;
    }
    this.exportBusy = true;
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      const dp = new filePicker.DocumentViewPicker(ctx);
      const opt = new filePicker.DocumentSaveOptions();
      const d = new Date();
      const p = (n: number): string => (n < 10 ? '0' + String(n) : String(n));
      opt.newFileNames = [`souju-diag-${d.getFullYear()}${p(d.getMonth() + 1)}${p(d.getDate())}-${p(d.getHours())}${p(d.getMinutes())}${p(d.getSeconds())}.txt`];
      const uris: string[] = await dp.save(opt);
      this.exportBusy = false;
      if (uris.length === 0) {
        subToast('未选择导出位置');
        return;
      }
      const ok: boolean = DiagLog.exportToUri(uris[0]);
      this.refresh();
      if (ok) {
        this.exportUri = uris[0];
        subToast('诊断日志导出成功');
      } else {
        subToast('写入文件失败，请检查导出位置权限');
      }
    } catch (e) {
      this.exportBusy = false;
      subToast('已取消导出');
    }
  }

  build() {
    Scroll() {
      Column({ space: 16 }) {
        // 卡片 1：记录开关与统计
        Column() {
          Row() {
            Text('记录诊断日志').fontSize(15).fontColor('#F4FBFF').layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.logEnabled })
              .selectedColor('#67E8F9')
              .onChange((on: boolean): void => {
                DiagLog.setEnabled(on);
                this.logEnabled = on;
                this.refresh();
              })
          }
          .width('100%').padding(14)
          Divider().color('#16FFFFFF').margin({ left: 14 })
          Row() {
            Text('日志数量与大小').fontSize(14).fontColor('#D5E6EA').layoutWeight(1)
            Text(this.countText).fontSize(12).fontColor('#8FB4BB')
          }.width('100%').padding(14)
          Divider().color('#16FFFFFF').margin({ left: 14 })
          Row() {
            Text('记录范围').fontSize(14).fontColor('#D5E6EA').layoutWeight(1)
            Text('账号登录 / 片单同步 / 网络错误').fontSize(12).fontColor('#8FB4BB')
          }.width('100%').padding(14)
        }
        .width('100%').backgroundColor('#0E161A').borderRadius(16)

        // 卡片 2：日志预览
        Column({ space: 10 }) {
          Row() {
            Text('日志预览').fontSize(15).fontWeight(FontWeight.Bold).fontColor('#F4FBFF').layoutWeight(1)
            Text('刷新')
              .fontSize(12).fontColor(Theme.ACCENT).padding({ left: 8, right: 4, top: 4, bottom: 4 })
              .onClick((): void => { DiagLog.add('manual', '用户手动刷新日志预览'); this.refresh(); })
          }
          .width('100%')
          Scroll() {
            Text(this.logText)
              .fontSize(10)
              .fontColor('#9ADCE4')
              .lineHeight(15)
              .width('100%')
              .copyOption(CopyOptions.LocalDevice)
          }
          .width('100%').height(220).backgroundColor('#080E11').borderRadius(12).padding(10).align(Alignment.Top)
        }
        .width('100%').padding(14).backgroundColor('#0E161A').borderRadius(16)

        // 卡片 3：导出与清空（自选导出位置）
        Column() {
          Row() {
            Column({ space: 4 }) {
              Text('导出日志').fontSize(15).fontWeight(FontWeight.Bold).fontColor(this.exportBusy ? '#6E929A' : '#67E8F9')
              Text('点击自选文件夹保存位置，用于反馈邮件附件').fontSize(11).fontColor('#8FB4BB')
            }
            .alignItems(HorizontalAlign.Start).layoutWeight(1)
            Image($r('app.media.ic_right')).width(16).height(16).fillColor('#6F939B')
          }
          .width('100%').padding(14)
          .onClick((): void => { this.exportLogs(); })

          Divider().color('#16FFFFFF').margin({ left: 14 })

          Row() {
            Text('清空诊断日志').fontSize(14).fontColor('#FF8A8A').layoutWeight(1)
          }
          .width('100%').padding(14)
          .onClick((): void => {
            DiagLog.clear();
            this.exportUri = '';
            this.refresh();
            subToast('诊断日志已清空');
          })
        }
        .width('100%').backgroundColor('#0E161A').borderRadius(16)

        if (this.exportUri.length > 0) {
          Column({ space: 6 }) {
            Text('最近一次导出位置：').fontSize(12).fontColor('#67E8F9').width('100%')
            Text(this.exportUri).fontSize(11).fontColor('#B4D8DE').width('100%').copyOption(CopyOptions.LocalDevice)
          }
          .width('100%').padding(14).backgroundColor('#11262B').borderRadius(14)
        }

        Text('反馈时请先在「我的 → 帮助和反馈」复制反馈邮箱（jx4958@outlook.com），再将导出的日志文件作为邮件附件发送。')
          .fontSize(11).fontColor('#6E929A').lineHeight(17).width('100%').padding({ left: 4, right: 4 })

        Blank().height(30)
      }
      .width('100%').padding({ left: 16, right: 16, top: this.topPad + 64, bottom: 40 })
    }
    .width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }
}
