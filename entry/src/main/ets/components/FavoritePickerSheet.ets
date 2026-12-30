// 官方同款「加入片单」弹层（对应安卓 AddToPlaylistDialog）：
// 顶部为「我的收藏」（对应收藏功能，未登录也可本机收藏，登录后同步官方收藏夹），
// 下方为「自定义片单」勾选列表、搜索、新建片单与批量加入按钮。
import { promptAction } from '@kit.ArkUI';
import { AccountApi, PlaylistSummary, SimpleItem } from '../data/AccountApi';
import { FavoriteStore } from '../data/FavoriteStore';
import { GlassCircleBtn } from '../common/HdsGlass';

function toast(msg: string): void {
  try {
    promptAction.showToast({ message: msg, duration: 1800 });
  } catch (e) {
    // 忽略
  }
}

@Component
export struct FavoritePickerSheet {
  @Prop itemId: string = '';
  @Prop itemTitle: string = '';
  @Prop itemPoster: string = '';
  @Prop itemSub: string = '';
  @Prop itemBadge: string = '';
  @Prop itemKindLabel: string = '';
  onClose: () => void = (): void => {};
  onGoLogin: () => void = (): void => {};

  @StorageLink('accAuthed') @Watch('onAuthChange') accAuthed: boolean = false;
  @StorageLink('favTick') favTick: number = 0;
  @State favSaved: boolean = false;
  @State favSaving: boolean = false;
  @State playlists: PlaylistSummary[] = [];
  @State joinedIds: string[] = [];
  @State selectedIds: string[] = [];
  @State searchQuery: string = '';
  @State loadingLists: boolean = false;
  @State submitting: boolean = false;
  @State showCreate: boolean = false;
  @State newTitle: string = '';

  aboutToAppear(): void {
    this.favSaved = FavoriteStore.isFav(this.itemId);
    this.loadPlaylists();
  }

  private onAuthChange(): void {
    this.loadPlaylists();
  }

  private loadPlaylists(): void {
    if (!this.accAuthed) {
      this.playlists = [];
      this.joinedIds = [];
      this.selectedIds = [];
      return;
    }
    this.loadingLists = true;
    AccountApi.getMyPlaylists(false).then(async (list: PlaylistSummary[]): Promise<void> => {
      this.playlists = list;
      this.loadingLists = false;
      const ids: string[] = list.map((p: PlaylistSummary): string => p.id);
      const map: Record<string, boolean> = await AccountApi.checkPlaylistMemberships(ids, this.itemId);
      const joined: string[] = [];
      for (let i = 0; i < ids.length; i++) {
        if (map[ids[i]] === true) {
          joined.push(ids[i]);
        }
      }
      this.joinedIds = joined;
    }).catch((): void => {
      this.loadingLists = false;
    });
  }

  private async toggleFavorite(): Promise<void> {
    if (this.favSaving) {
      return;
    }
    this.favSaving = true;
    const it: SimpleItem = {
      id: this.itemId,
      title: this.itemTitle.length > 0 ? this.itemTitle : '未命名影片',
      posterUrl: this.itemPoster,
      sub: this.itemSub,
      badge: this.itemBadge,
      kindLabel: this.itemKindLabel
    };
    try {
      const saved: boolean = await FavoriteStore.toggle(it);
      this.favSaved = saved;
      toast(saved ? '已收藏到我的收藏' : '已取消收藏');
    } finally {
      this.favSaving = false;
    }
  }

  private toggleSelect(pid: string): void {
    if (this.joinedIds.indexOf(pid) >= 0 || this.submitting) {
      return;
    }
    if (this.selectedIds.indexOf(pid) >= 0) {
      this.selectedIds = this.selectedIds.filter((id: string): boolean => id !== pid);
    } else {
      this.selectedIds = this.selectedIds.concat([pid]);
    }
  }

  private isJoined(pid: string): boolean {
    return this.joinedIds.indexOf(pid) >= 0;
  }

  private isSelected(pid: string): boolean {
    return this.selectedIds.indexOf(pid) >= 0;
  }

  private filteredLists(): PlaylistSummary[] {
    const q: string = this.searchQuery.trim().toLowerCase();
    if (q.length === 0) {
      return this.playlists;
    }
    return this.playlists.filter((p: PlaylistSummary): boolean =>
      p.title.toLowerCase().indexOf(q) >= 0 || p.description.toLowerCase().indexOf(q) >= 0);
  }

  private submitText(): string {
    if (this.submitting) {
      return '正在加入…';
    }
    return this.selectedIds.length > 0 ? '加入 ' + this.selectedIds.length + ' 个片单' : '请选择片单';
  }

  private async createNewPlaylist(): Promise<void> {
    const title: string = this.newTitle.trim();
    if (title.length === 0) {
      toast('请输入片单名称');
      return;
    }
    try {
      const p: PlaylistSummary = await AccountApi.createPlaylist(title);
      if (p.id.length > 0) {
        this.playlists = [p].concat(this.playlists);
        if (this.selectedIds.indexOf(p.id) < 0) {
          this.selectedIds = this.selectedIds.concat([p.id]);
        }
        this.newTitle = '';
        this.showCreate = false;
        toast('片单已创建，点击下方按钮加入');
      } else {
        toast('创建失败，请重试');
      }
    } catch (e) {
      toast(e instanceof Error ? e.message : '创建片单失败');
    }
  }

  private async submitSelected(): Promise<void> {
    if (this.selectedIds.length === 0 || this.submitting) {
      return;
    }
    this.submitting = true;
    let okCount: number = 0;
    let failCount: number = 0;
    const okIds: string[] = [];
    for (let i = 0; i < this.selectedIds.length; i++) {
      const pid: string = this.selectedIds[i];
      try {
        await AccountApi.addPlaylistItem(pid, this.itemId);
        okCount++;
        okIds.push(pid);
      } catch (e) {
        const msg: string = e instanceof Error ? e.message : '';
        if (msg.indexOf('already') >= 0 || msg.indexOf('已经') >= 0) {
          okCount++;
          okIds.push(pid);
        } else {
          failCount++;
        }
      }
    }
    const mergedJoined: string[] = this.joinedIds.concat(okIds);
    const dedupJoined: string[] = [];
    for (let i = 0; i < mergedJoined.length; i++) {
      if (dedupJoined.indexOf(mergedJoined[i]) < 0) {
        dedupJoined.push(mergedJoined[i]);
      }
    }
    this.joinedIds = dedupJoined;
    this.selectedIds = [];
    this.submitting = false;
    if (failCount === 0) {
      toast('已成功加入 ' + okCount + ' 个片单');
    } else {
      toast('已加入 ' + okCount + ' 项，' + failCount + ' 项失败');
    }
    this.loadPlaylists();
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#99000000')
        .onClick((): void => {
          this.onClose();
        })

      Column() {
        // 标题栏
        Row() {
          Column({ space: 4 }) {
            Text('加入片单')
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor('#F4FBFF')
            Text(this.itemTitle)
              .fontSize(12)
              .fontColor('#9CC4CC')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          GlassCircleBtn({
            iconRes: $r('app.media.ic_close'),
            btnSize: 36,
            glyphSize: 18,
            onTap: (): void => {
              this.onClose();
            }
          })
        }
        .width('100%')
        .padding({ left: 18, right: 18, top: 18, bottom: 12 })
        .alignItems(VerticalAlign.Center)

        Scroll() {
          Column({ space: 12 }) {
            // 顶部「我的收藏」行（对应收藏功能）
            Row({ space: 12 }) {
              Row() {
                Image($r('app.media.ic_fav'))
                  .width(20)
                  .height(20)
                  .fillColor(this.favSaved ? '#67E8F9' : '#B8CFD5')
                  .opacity(this.favSaved ? 1 : 0.85)
              }
              .width(38)
              .height(38)
              .borderRadius(10)
              .backgroundColor('#1B2C33')
              .justifyContent(FlexAlign.Center)

              Text('我的收藏')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor('#F4FBFF')
                .layoutWeight(1)

              Text(this.favSaving ? '处理中…' : (this.favSaved ? '已收藏 ✓' : '收藏'))
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.favSaved ? '#67E8F9' : '#9CC4CC')
            }
            .width('100%')
            .padding({ left: 14, right: 16, top: 12, bottom: 12 })
            .borderRadius(14)
            .backgroundColor(this.favSaved ? '#182E35' : '#141F24')
            .border({ width: 1, color: this.favSaved ? '#5567E8F9' : '#1E333B' })
            .onClick((): void => {
              this.toggleFavorite();
            })

            // 自定义片单标题 + 新建
            Row() {
              Text('自定义片单')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor('#9CC4CC')
              Blank()
              if (this.accAuthed) {
                Text('＋ 新建')
                  .fontSize(13)
                  .fontColor('#67E8F9')
                  .padding({ left: 10, right: 6, top: 4, bottom: 4 })
                  .onClick((): void => {
                    this.showCreate = !this.showCreate;
                  })
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            if (this.showCreate && this.accAuthed) {
              Row({ space: 8 }) {
                TextInput({ text: this.newTitle, placeholder: '片单名称（如：本周必看短剧）' })
                  .layoutWeight(1)
                  .height(40)
                  .fontSize(13)
                  .backgroundColor('#16252B')
                  .fontColor('#F4FBFF')
                  .onChange((v: string): void => {
                    this.newTitle = v;
                  })
                Text('创建')
                  .fontSize(13)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#031114')
                  .backgroundColor('#67E8F9')
                  .height(40)
                  .padding({ left: 16, right: 16 })
                  .borderRadius(10)
                  .textAlign(TextAlign.Center)
                  .onClick((): void => {
                    this.createNewPlaylist();
                  })
              }
              .width('100%')
            }

            if (this.accAuthed) {
              TextInput({ text: this.searchQuery, placeholder: '搜索片单标题或简介' })
                .width('100%')
                .height(40)
                .fontSize(13)
                .backgroundColor('#111C21')
                .fontColor('#F4FBFF')
                .placeholderColor('#6E8B93')
                .onChange((v: string): void => {
                  this.searchQuery = v;
                })

              if (this.loadingLists) {
                Row() {
                  LoadingProgress().width(28).height(28).color('#67E8F9')
                }
                .width('100%')
                .justifyContent(FlexAlign.Center)
                .padding(16)
              } else if (this.filteredLists().length === 0) {
                Column({ space: 10 }) {
                  Text(this.searchQuery.trim().length > 0 ? '没有找到相关片单' : '还没有自定义片单')
                    .fontSize(13)
                    .fontColor('#8FB4BB')
                  Text('可点击右上角「＋ 新建」创建专属片单')
                    .fontSize(11)
                    .fontColor('#6E8B93')
                }
                .width('100%')
                .padding(20)
              } else {
                Column({ space: 8 }) {
                  ForEach(this.filteredLists(), (p: PlaylistSummary) => {
                    Row({ space: 12 }) {
                      Image(p.posterUrl.length > 0 ? p.posterUrl : $r('app.media.ic_catalog'))
                        .width(44)
                        .height(56)
                        .borderRadius(8)
                        .objectFit(ImageFit.Cover)
                        .backgroundColor('#1B2C33')
                      Column({ space: 4 }) {
                        Text(p.title)
                          .fontSize(14)
                          .fontWeight(FontWeight.Medium)
                          .fontColor('#F4FBFF')
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        Text(p.count + ' 部影片')
                          .fontSize(11)
                          .fontColor('#8FB4BB')
                      }
                      .alignItems(HorizontalAlign.Start)
                      .layoutWeight(1)

                      if (this.isJoined(p.id)) {
                        Text('已加入')
                          .fontSize(11)
                          .fontColor('#67E8F9')
                      } else {
                        Stack() {
                          Circle()
                            .width(20)
                            .height(20)
                            .fill(this.isSelected(p.id) ? '#67E8F9' : '#00000000')
                            .stroke(this.isSelected(p.id) ? '#67E8F9' : '#5B7A82')
                            .strokeWidth(1.5)
                          if (this.isSelected(p.id)) {
                            Text('✓').fontSize(12).fontColor('#031114').fontWeight(FontWeight.Bold)
                          }
                        }
                        .width(24)
                        .height(24)
                      }
                    }
                    .width('100%')
                    .padding({ left: 10, right: 12, top: 8, bottom: 8 })
                    .backgroundColor(this.isSelected(p.id) ? '#182E35' : '#121D22')
                    .borderRadius(12)
                    .opacity(this.isJoined(p.id) ? 0.65 : 1)
                    .onClick((): void => {
                      this.toggleSelect(p.id);
                    })
                  }, (p: PlaylistSummary): string => p.id)
                }
                .width('100%')
              }
            } else {
              // 未登录提示（与官方一致：收藏可直接用，自定义片单需登录）
              Row({ space: 10 }) {
                Text('登录后可选择自定义片单')
                  .fontSize(12)
                  .fontColor('#9CC4CC')
                  .layoutWeight(1)
                Text('登录或注册')
                  .fontSize(12)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#031114')
                  .backgroundColor('#67E8F9')
                  .padding({ left: 14, right: 14, top: 7, bottom: 7 })
                  .borderRadius(15)
                  .onClick((): void => {
                    this.onClose();
                    setTimeout((): void => {
                      this.onGoLogin();
                    }, 80);
                  })
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 12, bottom: 12 })
              .backgroundColor('#121D22')
              .borderRadius(12)
            }
          }
          .width('100%')
          .padding({ left: 18, right: 18, bottom: 12 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)

        Button(this.accAuthed && this.selectedIds.length > 0 ? this.submitText() : '完成')
          .width('90%')
          .height(44)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.accAuthed && this.selectedIds.length > 0 && !this.submitting ? '#031114' : '#CFEAF0')
          .backgroundColor(this.accAuthed && this.selectedIds.length > 0 && !this.submitting ? '#67E8F9' : '#1C3037')
          .borderRadius(22)
          .margin({ bottom: 20, top: 8 })
          .onClick((): void => {
            if (this.accAuthed && this.selectedIds.length > 0) {
              this.submitSelected();
            } else {
              this.onClose();
            }
          })
      }
      .width('100%')
      .height('78%')
      .backgroundColor('#0D1519')
      .borderRadius({ topLeft: 24, topRight: 24 })
      .onClick((): void => {
        // 拦截点击穿透
      })
    }
    .width('100%')
    .height('100%')
  }
}
