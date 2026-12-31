// 分享与片单对话框（严格对齐安卓版搜剧影视网页源码的交互与文案）：
// 1) InviteShareDialog：常用服务「分享」→ 分享搜剧影视（二维码/扫码打开、我的分享码、外部分享链接、复制链接/系统分享、
//    未登录登录提示卡、发现片单与输入分享码入口）；
// 2) PlaylistShareDialog：分享片单（POST /v1/playlists/{id}/share-link 生成短链与邀请码）；
// 3) InputShareCodeDialog：输入分享码查看好友片单（POST /v1/users/invite/open 验证，登录后按 share_code 拉取）；
// 4) CreatePlaylistDialog：新建片单（only_self / private / public 三档可见范围与密码模式）。
// 所有关闭圆钮与圆形复制/分享图标钮均使用官方沉浸光感组件（GlassCircle，内部为 HdsNavigation stackBuilder + systemMaterial）。
import { pasteboard } from '@kit.BasicServicesKit';
import { generateBarcode, scanCore } from '@kit.ScanKit';
import { image } from '@kit.ImageKit';
import { systemShare } from '@kit.ShareKit';
import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { GlassCircle } from '../common/HdsGlass';
import { makeQrPixelMap } from '../common/QrCodeGen';
import { AccountApi, PlaylistSummary } from '../data/AccountApi';
import { DiagLog } from '../data/DiagLog';

export interface ShareFieldItem {
  label: string;
  value: string;
  iconRes: Resource;
  iconBox: boolean;
}

function toastTip(msg: string): void {
  try {
    promptAction.showToast({ message: msg, duration: 2000 });
  } catch (e) {
    // 忽略
  }
}

export function copyShareText(text: string, tip: string): void {
  try {
    const pb = pasteboard.getSystemPasteboard();
    pb.setDataSync(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
    toastTip(tip);
  } catch (e) {
    toastTip('复制失败，请稍后重试');
  }
}

async function makeQrPm(text: string): Promise<image.PixelMap | undefined> {
  return makeQrPixelMap(text);
}

async function systemShareText(title: string, content: string, fallbackUrl: string): Promise<void> {
  try {
    const ctx = getContext() as common.UIAbilityContext;
    const rec: systemShare.SharedRecord = {
      utd: 'general.plain-text',
      title: title,
      content: content
    };
    const sd = new systemShare.SharedData(rec);
    const want = await systemShare.getWant(sd);
    await ctx.startAbility(want);
  } catch (e) {
    DiagLog.add('share', '系统分享不可用，回退复制链接');
    copyShareText(fallbackUrl, '分享内容已复制');
  }
}

// 安卓 UnifiedShareDialog 主体卡片（二维码 + 字段列表 + 复制链接/分享双按钮）
@Component
struct UnifiedShareCard {
  @Prop @Watch('onQrUrlChange') qrUrl: string = '';
  @Prop shareTitle: string = '搜剧影视';
  @Prop shareText: string = '';
  @Prop shareUrl: string = '';
  @Prop copyBtnLabel: string = '复制链接';
  @Prop copyBtnValue: string = '';
  @Prop fields: ShareFieldItem[] = [];
  @Prop loading: boolean = false;
  @Prop noteText: string = '';

  @State qrPm: image.PixelMap | undefined = undefined;
  private lastQrUrl: string = '';

  aboutToAppear(): void {
    this.buildQr();
  }

  private onQrUrlChange(): void {
    if (this.qrUrl !== this.lastQrUrl) {
      this.qrPm = undefined;
      this.buildQr();
    }
  }

  private buildQr(): void {
    const target: string = this.qrUrl;
    if (target.trim().length === 0) {
      return;
    }
    this.lastQrUrl = target;
    makeQrPm(target).then((pm: image.PixelMap | undefined): void => {
      if (this.qrUrl === target && pm !== undefined) {
        this.qrPm = pm;
      }
    });
  }

  build() {
    Column({ space: 12 }) {
      // 二维码白底圆角卡片（与安卓版一致：白底黑码 + 扫码打开）
      Column({ space: 6 }) {
        if (this.qrPm !== undefined) {
          Image(this.qrPm).width(120).height(120).objectFit(ImageFit.Contain)
        } else {
          Column() {
            if (this.loading) {
              LoadingProgress().width(28).height(28).color('#031114')
            } else {
              Text('暂无二维码').fontSize(11).fontColor('#334155')
            }
          }
          .width(120).height(120).justifyContent(FlexAlign.Center)
        }
        Text('扫码打开').fontSize(12).fontColor('#334155')
      }
      .padding({ left: 14, right: 14, top: 10, bottom: 8 })
      .backgroundColor('#FFFFFF')
      .borderRadius(18)

      // 字段列表（我的分享码 / 外部分享链接 等）
      Column({ space: 10 }) {
        ForEach(this.fields, (f: ShareFieldItem) => {
          Row({ space: 12 }) {
            if (f.iconBox) {
              Column() {
                Image(f.iconRes).width(18).height(18).objectFit(ImageFit.Contain)
              }
              .width(34).height(34).borderRadius(10)
              .backgroundColor('#24353B')
              .justifyContent(FlexAlign.Center)
            } else {
              Image(f.iconRes).width(20).height(20).objectFit(ImageFit.Contain).margin({ left: 6, right: 6 })
            }
            Column({ space: 3 }) {
              Text(f.label).fontSize(11).fontColor('#8FB4BB').maxLines(1)
              Text(f.value)
                .fontSize(13).fontWeight(FontWeight.Bold).fontColor('#F4FBFF')
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start).layoutWeight(1)

            GlassCircle({
              iconRes: $r('app.media.ic_copy'),
              btnSize: 32,
              glyphSize: 16,
              onTap: (): void => {
                copyShareText(f.value, f.label === '我的分享码' ? '我的分享码已复制' : (f.label === '片单访问密码' ? '片单访问密码已复制' : '外部分享链接已复制'));
              }
            })
          }
          .width('100%')
          .padding({ left: 12, right: 10, top: 8, bottom: 8 })
          .backgroundColor('#182327')
          .borderRadius(14)
        }, (f: ShareFieldItem, idx: number): string => f.label + '_' + idx + '_' + f.value)
      }
      .width('100%')

      // 底部双按钮：深底「复制链接」+ 青色「分享」（带系统分享箭头图标）
      Row({ space: 12 }) {
        Button() {
          Row({ space: 8 }) {
            Image($r('app.media.ic_copy')).width(16).height(16).objectFit(ImageFit.Contain)
            Text(this.copyBtnLabel).fontSize(15).fontWeight(FontWeight.Medium).fontColor('#F4FBFF')
          }
        }
        .height(46)
        .layoutWeight(1)
        .backgroundColor('#26363D')
        .borderRadius(23)
        .enabled(this.copyBtnValue.length > 0 || this.qrUrl.length > 0)
        .onClick((): void => {
          copyShareText(this.copyBtnValue.length > 0 ? this.copyBtnValue : this.qrUrl, '分享链接已复制');
        })

        Button() {
          Row({ space: 6 }) {
            Image($r('app.media.ic_share_arrow')).width(16).height(16).objectFit(ImageFit.Contain)
            Text('分享').fontSize(15).fontWeight(FontWeight.Bold).fontColor('#031114')
          }
        }
        .height(46)
        .layoutWeight(1)
        .backgroundColor('#67E8F9')
        .borderRadius(23)
        .enabled(this.shareUrl.length > 0)
        .onClick((): void => {
          const text: string = this.shareText.length > 0 ? this.shareText : this.shareUrl;
          systemShareText(this.shareTitle, text, this.shareUrl);
        })
      }
      .width('100%')

      if (this.noteText.length > 0) {
        Text(this.noteText)
          .fontSize(12).fontColor('#9CC4CC').lineHeight(18).width('100%')
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .backgroundColor('#131F25')
          .borderRadius(10)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }
}

// ==================== 1. 分享搜剧影视（常用服务「分享」） ====================
@Component
export struct InviteShareDialog {
  onClose: () => void = (): void => {};
  onOpenDiscover: () => void = (): void => {};
  onOpenCodeInput: () => void = (): void => {};
  onGoLogin: () => void = (): void => {};

  @StorageLink('accAuthed') accAuthed: boolean = false;
  @StorageProp('bottomPad') bottomPad: number = 20;
  @State code: string = '';
  @State shortUrl: string = '';
  @State loading: boolean = true;
  @State prog: number = 0;

  aboutToAppear(): void {
    this.loadInvite();
    setTimeout((): void => {
      animateTo({ duration: 260, curve: Curve.Friction }, (): void => { this.prog = 1; });
    }, 20);
  }

  private loadInvite(): void {
    this.loading = true;
    AccountApi.getInviteInfo()
      .then((info) => {
        this.code = info.code;
        this.shortUrl = info.shortUrl.length > 0 ? info.shortUrl : (info.code.length > 0 ? 'https://souju1.ai/?share=invite&invite=' + encodeURIComponent(info.code) + '&from=menu' : 'https://souju1.ai/?from=menu');
        this.loading = false;
      })
      .catch(() => {
        this.shortUrl = 'https://souju1.ai/?from=menu';
        this.loading = false;
      });
  }

  private dismiss(after: () => void = (): void => {}): void {
    animateTo({ duration: 200, curve: Curve.EaseInOut }, (): void => { this.prog = 0; });
    setTimeout((): void => {
      this.onClose();
      after();
    }, 210);
  }

  @Builder
  private navEntry(iconRes: Resource, title: string, sub: string, cb: () => void) {
    Row({ space: 12 }) {
      Column() {
        Image(iconRes).width(20).height(20).objectFit(ImageFit.Contain)
      }
      .width(38).height(38).borderRadius(12).backgroundColor('#1B3238').justifyContent(FlexAlign.Center)
      Column({ space: 3 }) {
        Text(title).fontSize(14).fontWeight(FontWeight.Bold).fontColor('#F4FBFF')
        Text(sub).fontSize(11).fontColor('#8FB4BB')
      }
      .alignItems(HorizontalAlign.Start).layoutWeight(1)
      Text('›').fontSize(22).fontColor('#7FA3AA')
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 11, bottom: 11 })
    .backgroundColor('#152227')
    .borderRadius(14)
    .onClick((): void => { this.dismiss(cb); })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {}
      .width('100%').height('100%')
      .backgroundColor('#99000000')
      .opacity(this.prog)
      .onClick((): void => { this.dismiss(); })

      Column() {
        Row() {
          Column({ space: 4 }) {
            Text('分享搜剧影视').fontSize(19).fontWeight(FontWeight.Bold).fontColor('#F4FBFF')
            Text('分享给朋友，也可以发现片单或输入朋友的分享码').fontSize(12).fontColor('#8FB4BB')
          }
          .alignItems(HorizontalAlign.Start).layoutWeight(1)
          GlassCircle({
            iconRes: $r('app.media.ic_close_thin'),
            btnSize: 36,
            glyphSize: 18,
            onTap: (): void => { this.dismiss(); }
          })
        }
        .width('100%')
        .margin({ bottom: 14 })

        Scroll() {
          Column({ space: 16 }) {
            UnifiedShareCard({
              qrUrl: this.shortUrl,
              shareTitle: '把好片分享给朋友',
              shareText: this.code.length > 0 ? '我的搜剧影视分享码：' + this.code + '\n' + this.shortUrl : '一起用搜剧影视发现好片。\n' + this.shortUrl,
              shareUrl: this.shortUrl,
              copyBtnValue: this.shortUrl,
              fields: this.fieldItems(),
              loading: this.loading
            })

            // 未登录提示卡（与安卓一致：现在可以直接分享；登录后会显示你的专属分享码。）
            if (this.code.length === 0) {
              Row() {
                Text('现在可以直接分享；登录后会显示你的专属分享码。')
                  .fontSize(12).fontColor('#B4D8DE').lineHeight(18).layoutWeight(1)
                Button('登录')
                  .height(34).fontSize(13).fontWeight(FontWeight.Bold).fontColor('#031114')
                  .backgroundColor('#67E8F9').borderRadius(17)
                  .margin({ left: 10 })
                  .onClick((): void => { this.dismiss(this.onGoLogin); })
              }
              .width('100%')
              .padding(12)
              .backgroundColor('#131F25')
              .borderRadius(12)
            }

            Divider().color('#1E2D34').strokeWidth(1).margin({ top: 4, bottom: 4 })

            Column({ space: 10 }) {
              this.navEntry($r('app.media.ic_list_play'), '发现片单', '看看大家分享了什么', this.onOpenDiscover)
              this.navEntry($r('app.media.ic_key'), '输入分享码', '查看朋友的片单', this.onOpenCodeInput)
            }
            .width('100%')
          }
          .width('100%')
        }
        .width('100%')
        .constraintSize({ maxHeight: 580 })
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 20, bottom: this.bottomPad + 22 })
      .backgroundColor('#0E181C')
      .borderRadius({ topLeft: 30, topRight: 30 })
      .border({ width: 1, color: '#2A3B42' })
      .translate({ y: (1 - this.prog) * 110 })
      .opacity(this.prog)
    }
    .width('100%').height('100%').zIndex(220)
  }

  private fieldItems(): ShareFieldItem[] {
    const list: ShareFieldItem[] = [];
    if (this.code.length > 0) {
      list.push({ label: '我的分享码', value: this.code, iconRes: $r('app.media.ic_key'), iconBox: true });
    }
    list.push({ label: '外部分享链接', value: this.shortUrl, iconRes: $r('app.media.ic_link'), iconBox: false });
    return list;
  }
}

// ==================== 2. 分享片单 ====================
@Component
export struct PlaylistShareDialog {
  playlistId: string = '';
  playlistTitle: string = '';
  playlistDescription: string = '';
  plVisibility: string = '';
  onClose: () => void = (): void => {};
  onVisChanged: (vis: string) => void = (v: string): void => {};

  @State shortUrl: string = '';
  @State inviteCode: string = '';
  @State loading: boolean = true;
  @State errMsg: string = '';
  @State prog: number = 0;
  @State vis: string = '';
  @State visBusy: boolean = false;
  @State pwdTip: string = '';

  aboutToAppear(): void {
    this.vis = this.plVisibility.length > 0 ? this.plVisibility : 'only_self';
    this.loadShare();
    setTimeout((): void => {
      animateTo({ duration: 260, curve: Curve.Friction }, (): void => { this.prog = 1; });
    }, 20);
  }

  private loadShare(): void {
    this.loading = true;
    this.errMsg = '';
    if (this.vis === 'only_self') {
      // 官方接口规则：仅自己可见的片单不允许生成分享链接（409 Only-self playlists cannot be shared）
      this.loading = false;
      return;
    }
    AccountApi.createPlaylistShareLink(this.playlistId)
      .then((info) => {
        this.shortUrl = info.shortUrl.length > 0 ? info.shortUrl : info.shareUrl;
        this.inviteCode = info.inviteCode.trim().toUpperCase();
        this.loading = false;
      })
      .catch((e: Error): void => {
        this.loading = false;
        const msg: string = e.message && e.message.length > 0 ? e.message : '片单分享链接生成失败';
        if (msg.indexOf('Only-self') >= 0 || msg.indexOf('only-self') >= 0 || msg.indexOf('409') >= 0) {
          this.vis = 'only_self';
          this.errMsg = '';
        } else {
          this.errMsg = msg;
        }
      });
  }

  // 先调整片单可见范围再生成分享链接（官方网页版分享前的同款处理）
  private changeVisibilityThenShare(target: string): void {
    if (this.visBusy) {
      return;
    }
    this.visBusy = true;
    this.errMsg = '';
    AccountApi.updatePlaylistVisibility(this.playlistId, this.playlistTitle, target, 'auto', '', this.playlistDescription)
      .then((pwd: string): void => {
        this.visBusy = false;
        this.vis = target;
        if (pwd.length > 0) {
          this.pwdTip = pwd;
        }
        this.onVisChanged(target);
        this.loadShare();
        if (target === 'private' && pwd.length > 0) {
          toastTip('片单已设为密码访问，访问密码：' + pwd);
        }
      })
      .catch((e: Error): void => {
        this.visBusy = false;
        const msg: string = e.message ?? '';
        this.errMsg = msg.indexOf('401') >= 0 ? '登录状态已失效，请重新登录' : ('设置可见范围失败：' + (msg.length > 0 ? msg : '请稍后重试'));
      });
  }

  private dismiss(): void {
    animateTo({ duration: 200, curve: Curve.EaseInOut }, (): void => { this.prog = 0; });
    setTimeout((): void => { this.onClose(); }, 210);
  }

  private shareFields(): ShareFieldItem[] {
    const out: ShareFieldItem[] = [];
    if (this.inviteCode.length > 0) {
      out.push({ label: '我的分享码', value: this.inviteCode, iconRes: $r('app.media.ic_key'), iconBox: true });
    }
    if (this.shortUrl.length > 0) {
      out.push({ label: '外部分享链接', value: this.shortUrl, iconRes: $r('app.media.ic_link'), iconBox: false });
    }
    return out;
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {}
      .width('100%').height('100%')
      .backgroundColor('#99000000')
      .opacity(this.prog)
      .onClick((): void => { this.dismiss(); })

      Column({ space: 14 }) {
        Row() {
          Column({ space: 4 }) {
            Text('分享片单').fontSize(19).fontWeight(FontWeight.Bold).fontColor('#F4FBFF')
            Text(this.playlistTitle).fontSize(13).fontColor('#67E8F9').maxLines(1)
          }
          .alignItems(HorizontalAlign.Start).layoutWeight(1)
          GlassCircle({
            iconRes: $r('app.media.ic_close_thin'),
            btnSize: 36,
            glyphSize: 18,
            onTap: (): void => { this.dismiss(); }
          })
        }
        .width('100%')

        if (this.vis === 'only_self') {
          Column({ space: 12 }) {
            Row({ space: 8 }) {
              Image($r('app.media.ic_lock_open')).width(18).height(18).fillColor('#67E8F9')
              Text('当前为「仅自己可见」，官方不支持直接分享').fontSize(14).fontWeight(FontWeight.Medium).fontColor('#F4FBFF').layoutWeight(1)
            }
            .width('100%')
            Text('改为公开后即可生成分享链接，其他用户能在「发现片单」看到你的片单；若不想公开，可设为密码访问，仅拿到链接和密码的好友可查看。')
              .fontSize(12.5).fontColor('#9CC4CC').lineHeight(19).width('100%')
            if (this.errMsg.length > 0) {
              Text(this.errMsg).fontSize(12.5).fontColor('#FF9A9A').width('100%')
            }
            if (this.visBusy) {
              Row({ space: 8 }) {
                LoadingProgress().width(18).height(18).color('#67E8F9')
                Text('正在更新片单设置…').fontSize(12.5).fontColor('#9CC4CC')
              }
              .width('100%').justifyContent(FlexAlign.Center)
            } else {
              Button('改为公开并分享')
                .width('100%').height(42).fontSize(14).fontWeight(FontWeight.Bold)
                .fontColor('#031114').backgroundColor('#67E8F9').borderRadius(21)
                .onClick((): void => { this.changeVisibilityThenShare('public'); })
              Button('设为密码访问并分享')
                .width('100%').height(42).fontSize(14).fontWeight(FontWeight.Medium)
                .fontColor('#D5EBEF').backgroundColor('#1B2A30').borderRadius(21)
                .border({ width: 1, color: '#2A424A' })
                .onClick((): void => { this.changeVisibilityThenShare('private'); })
            }
          }
          .width('100%').padding(16).backgroundColor('#182327').borderRadius(14)
          .alignItems(HorizontalAlign.Start)
        } else if (this.errMsg.length > 0) {
          Column({ space: 10 }) {
            Text(this.errMsg).fontSize(13).fontColor('#FF9A9A').width('100%')
            if (this.pwdTip.length > 0) {
              Text('访问密码：' + this.pwdTip).fontSize(13).fontColor('#67E8F9').width('100%')
            }
            Button('重试').width('100%').height(40).backgroundColor('#67E8F9').fontColor('#031114').borderRadius(20)
              .onClick((): void => { this.loadShare(); })
            if (this.vis === 'private') {
              Button('改为公开并分享').width('100%').height(40).backgroundColor('#1B2A30').fontColor('#D5EBEF').borderRadius(20)
                .onClick((): void => { this.changeVisibilityThenShare('public'); })
            }
          }.width('100%').padding(14).backgroundColor('#182327').borderRadius(14)
        } else {
          Scroll() {
            UnifiedShareCard({
              qrUrl: this.shortUrl,
              shareTitle: '片单｜' + this.playlistTitle,
              shareText: this.inviteCode.length > 0 ? '好友分享了片单「' + this.playlistTitle + '」\n分享码：' + this.inviteCode + '\n' + this.shortUrl : '好友分享了片单「' + this.playlistTitle + '」\n' + this.shortUrl,
              shareUrl: this.shortUrl,
              copyBtnValue: this.shortUrl,
              fields: this.shareFields(),
              loading: this.loading,
              noteText: this.vis === 'private' ? '此片单需要密码访问，好友打开链接时请提供片单访问密码。' + (this.pwdTip.length > 0 ? ('当前密码：' + this.pwdTip) : '') : ''
            })
          }
          .width('100%')
          .constraintSize({ maxHeight: 560 })
          .scrollBar(BarState.Off)
          .align(Alignment.Top)
        }
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 18, bottom: 28 })
      .backgroundColor('#0E181C')
      .borderRadius({ topLeft: 26, topRight: 26 })
      .border({ width: 1, color: '#2A3B42' })
      .translate({ y: (1 - this.prog) * 110 })
      .opacity(this.prog)
    }
    .width('100%').height('100%').zIndex(220)
  }
}

// ==================== 3. 输入分享码（查看好友片单） ====================
@Component
export struct InputShareCodeDialog {
  onClose: () => void = (): void => {};
  onAccepted: (code: string) => void = (code: string): void => {};
  onGoLogin: () => void = (): void => {};

  @StorageLink('accAuthed') accAuthed: boolean = false;
  @StorageProp('bottomPad') bottomPad: number = 20;
  @State codeText: string = '';
  @State busy: boolean = false;
  @State errMsg: string = '';
  @State verifiedCode: string = ''; // 已验证通过但未登录时暂存，登录后继续
  @State prog: number = 0;

  aboutToAppear(): void {
    setTimeout((): void => {
      animateTo({ duration: 260, curve: Curve.Friction }, (): void => { this.prog = 1; });
    }, 20);
  }

  private normalize(raw: string): string {
    const t: string = raw.trim().toUpperCase();
    const m: RegExpMatchArray | null = t.match(/AI[A-Z0-9]{4,20}/);
    return m !== null && m.length > 0 ? m[0] : t;
  }

  private async submit(): Promise<void> {
    const code: string = this.normalize(this.codeText);
    if (!code.startsWith('AI') || code.length < 6) {
      this.errMsg = '请输入以 AI 开头的好友分享码，例如 AI123456';
      return;
    }
    if (this.busy) {
      return;
    }
    this.codeText = code;
    this.busy = true;
    this.errMsg = '';
    try {
      const ok: boolean = await AccountApi.openInviteCode(code);
      this.busy = false;
      if (!ok) {
        this.errMsg = '好友分享码无效或已失效，请核对后重试';
        return;
      }
      if (!this.accAuthed) {
        this.verifiedCode = code;
        return;
      }
      this.dismiss((): void => { this.onAccepted(code); });
    } catch (e) {
      this.busy = false;
      const msg: string = e instanceof Error ? e.message : '';
      this.errMsg = msg.length > 0 ? msg : '网络异常，请稍后重试';
    }
  }

  private dismiss(after: () => void = (): void => {}): void {
    animateTo({ duration: 200, curve: Curve.EaseInOut }, (): void => { this.prog = 0; });
    setTimeout((): void => {
      this.onClose();
      after();
    }, 210);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column() {}
      .width('100%').height('100%')
      .backgroundColor('#99000000')
      .opacity(this.prog)
      .onClick((): void => { this.dismiss(); })

      Column({ space: 14 }) {
        Row() {
          Text('输入分享码').fontSize(18).fontWeight(FontWeight.Bold).fontColor('#F4FBFF').layoutWeight(1)
          GlassCircle({
            iconRes: $r('app.media.ic_close_thin'),
            btnSize: 34,
            glyphSize: 17,
            onTap: (): void => { this.dismiss(); }
          })
        }
        .width('100%')

        Text('输入朋友发来的 AI 开头分享码，查看 TA 分享的片单。')
          .fontSize(13).fontColor('#9CC4CC').lineHeight(20).width('100%')

        Row({ space: 10 }) {
          TextInput({ placeholder: '例如 AI123456', text: this.codeText })
            .layoutWeight(1).height(44)
            .backgroundColor('#16242B').fontColor('#F4FBFF').placeholderColor('#6E8B93')
            .fontSize(15).borderRadius(12)
            .padding({ left: 12, right: 12 })
            .onChange((v: string): void => { this.codeText = v; this.errMsg = ''; })
          Text('粘贴')
            .fontSize(13).fontColor('#67E8F9')
            .padding({ left: 10, right: 10, top: 10, bottom: 10 })
            .backgroundColor('#162B32').borderRadius(10)
            .onClick((): void => {
              try {
                const data = pasteboard.getSystemPasteboard().getDataSync();
                const raw: string = String(data.getPrimaryText());
                this.codeText = this.normalize(raw);
              } catch (e) {
                toastTip('剪贴板暂无内容');
              }
            })
        }
        .width('100%')

        if (this.errMsg.length > 0) {
          Text(this.errMsg).fontSize(12).fontColor('#FF8A8A').width('100%')
        }

        if (this.verifiedCode.length > 0) {
          Column({ space: 10 }) {
            Text('分享码 ' + this.verifiedCode + ' 验证通过。查看好友片单需要登录账号。')
              .fontSize(12).fontColor('#B4D8DE').lineHeight(18).width('100%')
            Button('登录后继续')
              .width('100%').height(44).fontSize(15).fontWeight(FontWeight.Bold)
              .fontColor('#031114').backgroundColor('#67E8F9').borderRadius(22)
              .onClick((): void => { this.dismiss(this.onGoLogin); })
          }
          .width('100%').padding(12).backgroundColor('#131F25').borderRadius(12)
        } else {
          Button(this.busy ? '正在验证…' : '查看好友片单')
            .width('100%').height(46).fontSize(15).fontWeight(FontWeight.Bold)
            .fontColor('#031114').backgroundColor('#67E8F9').borderRadius(23)
            .enabled(!this.busy)
            .onClick((): void => { this.submit(); })
        }
      }
      .width('90%')
      .constraintSize({ maxWidth: 360 })
      .padding(20)
      .backgroundColor('#0E181C')
      .borderRadius(24)
      .border({ width: 1, color: '#2A3B42' })
      .scale({ x: 0.94 + 0.06 * this.prog, y: 0.94 + 0.06 * this.prog })
      .opacity(this.prog)
    }
    .width('100%').height('100%').zIndex(230)
  }
}

// ==================== 4. 新建片单（三档可见范围 + 密码模式） ====================
@Component
export struct CreatePlaylistDialog {
  onClose: () => void = (): void => {};
  onCreated: (p: PlaylistSummary) => void = (p: PlaylistSummary): void => {};

  @State titleText: string = '';
  @State descText: string = '';
  @State visMode: string = 'only_self'; // only_self | private | public
  @State passwordMode: string = 'auto'; // auto | custom
  @State passwordText: string = '';
  @State busy: boolean = false;
  @State errMsg: string = '';
  @State prog: number = 0;

  aboutToAppear(): void {
    setTimeout((): void => {
      animateTo({ duration: 260, curve: Curve.Friction }, (): void => { this.prog = 1; });
    }, 20);
  }

  @Builder
  private visOption(key: string, title: string, sub: string) {
    Row({ space: 10 }) {
      Stack({ alignContent: Alignment.Center }) {
        Circle()
          .width(18).height(18)
          .fill(Color.Transparent)
          .stroke(this.visMode === key ? '#67E8F9' : '#6F939B')
          .strokeWidth(2)
        if (this.visMode === key) {
          Circle().width(10).height(10).fill('#67E8F9')
        }
      }
      .width(22).height(22)
      Column({ space: 2 }) {
        Text(title).fontSize(14).fontWeight(FontWeight.Bold).fontColor('#F4FBFF')
        Text(sub).fontSize(11).fontColor('#8FB4BB')
      }
      .alignItems(HorizontalAlign.Start).layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor(this.visMode === key ? '#193237' : '#152227')
    .borderRadius(12)
    .border({ width: 1, color: this.visMode === key ? '#55B367E8' : '#22343B' })
    .onClick((): void => { this.visMode = key; })
  }

  private async submit(): Promise<void> {
    const t: string = this.titleText.trim();
    if (t.length === 0) {
      this.errMsg = '请先填写片单名称';
      return;
    }
    if (this.visMode === 'private' && this.passwordMode === 'custom') {
      const pw: string = this.passwordText.trim();
      if (pw.length < 4) {
        this.errMsg = '请设置至少 4 位的访问密码';
        return;
      }
    }
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.errMsg = '';
    try {
      const p: PlaylistSummary = await AccountApi.createPlaylistWithOptions(
        t, this.descText, this.visMode, this.passwordMode, this.passwordText);
      this.busy = false;
      if (p.visibility === 'private') {
        if (this.passwordMode === 'custom' && this.passwordText.trim().length > 0) {
          toastTip('密码访问片单已创建，密码：' + this.passwordText.trim());
        } else if (p.privatePassword !== undefined && p.privatePassword.length > 0) {
          toastTip('片单已创建，访问密码：' + p.privatePassword);
        } else {
          toastTip('密码访问片单已创建');
        }
      } else {
        toastTip('片单已创建');
      }
      this.dismiss((): void => { this.onCreated(p); });
    } catch (e) {
      this.busy = false;
      const msg: string = e instanceof Error ? e.message : '';
      this.errMsg = msg.indexOf('401') >= 0 ? '登录后才能创建片单，请先登录' : (msg.length > 0 ? msg : '创建失败，请稍后重试');
    }
  }

  private dismiss(after: () => void = (): void => {}): void {
    animateTo({ duration: 200, curve: Curve.EaseInOut }, (): void => { this.prog = 0; });
    setTimeout((): void => {
      this.onClose();
      after();
    }, 210);
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {}
      .width('100%').height('100%')
      .backgroundColor('#99000000')
      .opacity(this.prog)
      .onClick((): void => { this.dismiss(); })

      Column({ space: 12 }) {
        Row() {
          Text('新建片单').fontSize(19).fontWeight(FontWeight.Bold).fontColor('#F4FBFF').layoutWeight(1)
          GlassCircle({
            iconRes: $r('app.media.ic_close_thin'),
            btnSize: 36,
            glyphSize: 18,
            onTap: (): void => { this.dismiss(); }
          })
        }
        .width('100%')

        Scroll() {
          Column({ space: 10 }) {
            TextInput({ placeholder: '片单名称（必填）', text: this.titleText })
              .height(44).width('100%').backgroundColor('#16242B').fontColor('#F4FBFF').placeholderColor('#6E8B93')
              .fontSize(14).borderRadius(12).padding({ left: 12, right: 12 })
              .maxLength(40)
              .onChange((v: string): void => { this.titleText = v; this.errMsg = ''; })
            TextInput({ placeholder: '一句话介绍这个片单（选填）', text: this.descText })
              .height(44).width('100%').backgroundColor('#16242B').fontColor('#F4FBFF').placeholderColor('#6E8B93')
              .fontSize(14).borderRadius(12).padding({ left: 12, right: 12 })
              .maxLength(80)
              .onChange((v: string): void => { this.descText = v; })

            Text('谁可以查看').fontSize(13).fontWeight(FontWeight.Medium).fontColor('#B4D8DE').width('100%')
              .margin({ top: 2 })
            this.visOption('only_self', '仅自己', '只在我的片单中可见')
            this.visOption('private', '密码访问', '通过密码分享')
            this.visOption('public', '公开', '审核通过后出现在探索')

            if (this.visMode === 'private') {
              Row({ space: 10 }) {
                Button(this.passwordMode === 'auto' ? '✓ 自动随机密码' : '自动随机密码')
                  .fontSize(12).height(36).layoutWeight(1)
                  .fontColor(this.passwordMode === 'auto' ? '#031114' : '#B8CFD5')
                  .backgroundColor(this.passwordMode === 'auto' ? '#67E8F9' : '#18282E')
                  .borderRadius(18)
                  .onClick((): void => { this.passwordMode = 'auto'; })
                Button(this.passwordMode === 'custom' ? '✓ 自定义密码' : '自定义密码')
                  .fontSize(12).height(36).layoutWeight(1)
                  .fontColor(this.passwordMode === 'custom' ? '#031114' : '#B8CFD5')
                  .backgroundColor(this.passwordMode === 'custom' ? '#67E8F9' : '#18282E')
                  .borderRadius(18)
                  .onClick((): void => { this.passwordMode = 'custom'; })
              }
              .width('100%').margin({ top: 2 })
              if (this.passwordMode === 'custom') {
                TextInput({ placeholder: '设置 4–8 位访问密码', text: this.passwordText })
                  .height(42).width('100%').backgroundColor('#16242B').fontColor('#F4FBFF').placeholderColor('#6E8B93')
                  .fontSize(14).borderRadius(12).padding({ left: 12, right: 12 })
                  .maxLength(12)
                  .onChange((v: string): void => { this.passwordText = v; })
              }
            }

            if (this.errMsg.length > 0) {
              Text(this.errMsg).fontSize(12).fontColor('#FF8A8A').width('100%')
            }

            Button(this.busy ? '正在创建…' : '创建片单')
              .width('100%').height(46).fontSize(15).fontWeight(FontWeight.Bold)
              .fontColor('#031114').backgroundColor('#67E8F9').borderRadius(23)
              .margin({ top: 4 })
              .enabled(!this.busy)
              .onClick((): void => { this.submit(); })
          }
          .width('100%')
        }
        .width('100%')
        .constraintSize({ maxHeight: 530 })
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 18, bottom: 28 })
      .backgroundColor('#0E181C')
      .borderRadius({ topLeft: 26, topRight: 26 })
      .border({ width: 1, color: '#2A3B42' })
      .translate({ y: (1 - this.prog) * 110 })
      .opacity(this.prog)
    }
    .width('100%').height('100%').zIndex(225)
  }
}
