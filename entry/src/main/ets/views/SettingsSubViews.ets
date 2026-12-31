// 完整「设置」子页：严格对照官方安卓设置面板分组与功能，排除「外观」整组。
// 分组：账号（个人资料/账号安全）、播放（默认倍速/线路偏好/跳过片头/跳过片尾/下载管理）、
//       内容偏好（青少年与内容显示）、应用与服务（检查更新/我的片单），底部退出登录卡片。
// 视觉：深色圆角分组卡片 + 鸿蒙原生 Switch + 官方沉浸光感材质按钮（GlassMat.pillGlass），页头沿用 HdsGlassScaffold GRADIENT_BLUR。
import { common, bundleManager } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { Theme } from '../common/Theme';
import { Router } from '../common/Router';
import { GlassMat } from '../common/HdsGlass';
import { AccountApi, AppUpdateResult } from '../data/AccountApi';
import { SettingsStore } from '../data/SettingsStore';
import { DiagLog } from '../data/DiagLog';
import { subToast } from './ProfileSubViews';

interface SelfVersion {
  versionName: string;
  versionCode: number;
}

function readSelfVersion(): SelfVersion {
  try {
    const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
    return { versionName: info.versionName, versionCode: info.versionCode };
  } catch (e) {
    return { versionName: '1.58', versionCode: 58 };
  }
}

function openSubInner(view: string): void {
  AppStorage.setOrCreate<string>('settingsInnerView', view);
}

// 从设置子页跳本地下载/官方片单（复用当前 profileSub 容器，返回时通过 subFromSettings 标记回到设置）
function openFromSettings(targetRoute: string): void {
  AppStorage.setOrCreate<string>('subFromSettings', '1');
  AppStorage.setOrCreate<string>('settingsInnerView', 'main');
  if (targetRoute === 'playlist') {
    AppStorage.setOrCreate<string>('subViewState', 'list');
  }
  AppStorage.setOrCreate<string>('subPageRoute', targetRoute);
}

function goLoginFromSettings(): void {
  AppStorage.setOrCreate<number>('tabIndex', 3);
  Router.backImmediate();
  setTimeout((): void => {
    const cur: number = AppStorage.get<number>('profileLoginTick') ?? 0;
    AppStorage.setOrCreate<number>('profileLoginTick', cur + 1);
  }, 430);
}

function openOfficialSite(host: Object, url: string): void {
  try {
    const ctx = getContext(host) as common.UIAbilityContext;
    ctx.openLink(url, { appLinkingOnly: false })
      .then((): void => {
        subToast('已打开官方页面');
      })
      .catch(() => {
        try {
          ctx.openLink('https://bpz3.app', { appLinkingOnly: false });
        } catch (e) {
          subToast('请手动访问 https://bpz3.app');
        }
      });
  } catch (e) {
    subToast('请手动访问 https://bpz3.app');
  }
}

// 官方光感材质按钮（任何状态均保持挂载 systemMaterial，不置 undefined）
@Component
struct GlassActionBtn {
  @Prop label: string = '';
  @Prop textColor: string = '#67E8F9';
  @Prop loading: boolean = false;
  @Prop disabled: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Row() {
      Row({ space: 8 }) {
        if (this.loading) {
          LoadingProgress().width(20).height(20).color('#67E8F9')
        }
        Text(this.label)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.textColor)
          .maxLines(1)
      }
      .width('100%')
      .height(48)
      .justifyContent(FlexAlign.Center)
      .borderRadius(24)
      .clip(true)
      .backgroundColor(Color.Transparent)
      .systemMaterial(GlassMat.pillGlass())
    }
    .width('100%')
    .height(48)
    .borderRadius(24)
    .backgroundColor('#2A323B42')
    .border({ width: 1, color: '#4D67E8F9' })
    .opacity(this.disabled ? 0.6 : 1)
    .onClick((): void => {
      if (!this.disabled && !this.loading) {
        this.onTap();
      }
    })
  }
}

// 分组标题（带小图标）
@Component
struct GroupTitleRow {
  @Prop iconRes: Resource = $r('app.media.ic_settings');
  @Prop label: string = '';

  build() {
    Row({ space: 7 }) {
      Image(this.iconRes).width(15).height(15).fillColor('#8FD8E0')
      Text(this.label).fontSize(13).fontWeight(FontWeight.Medium).fontColor('#A8C9CF')
    }
    .width('100%')
    .padding({ left: 4, bottom: 9, top: 2 })
  }
}

// ==================== 设置主面板 ====================
@Component
struct SettingsMainPanel {
  @StorageProp('topPad') topPad: number = 36;
  @StorageLink('accAuthed') accAuthed: boolean = false;
  @StorageLink('accLevelTitle') accLevelTitle: string = '练气1层';
  @StorageProp('setDefaultSpeed') defaultSpeed: number = 1;
  @StorageProp('linePrefEnabled') linePrefEnabled: boolean = false;
  @StorageProp('skipIntro') skipIntro: boolean = true;
  @StorageProp('skipOutro') skipOutro: boolean = true;
  @State showSpeedMenu: boolean = false;

  private versionName: string = readSelfVersion().versionName;
  private versionCode: number = readSelfVersion().versionCode;
  private scroller: Scroller = new Scroller();
  private scrollRestoring: boolean = false;
  private restoreTargetY: number = 0;
  private restoreTries: number = 0;
  private restoreTimer: number = -1;

  aboutToAppear(): void {
    // 只有「从设置进入子页再返回」才恢复设置滚动位置；从个人主页重新进入设置一律回到顶部
    const allowRestore: boolean = AppStorage.get<boolean>('settingsRestoreScroll') === true;
    AppStorage.setOrCreate<boolean>('settingsRestoreScroll', false);
    const savedY: number = allowRestore ? (AppStorage.get<number>('settingsScrollY') ?? 0) : 0;
    if (!allowRestore) {
      AppStorage.setOrCreate<number>('settingsScrollY', 0);
    }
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
        AppStorage.setOrCreate<number>('settingsScrollY', Math.max(0, y));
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

  private speedText(): string {
    if (Math.abs(this.defaultSpeed - 1) < 0.01) {
      return '正常 · 1 倍';
    }
    return String(this.defaultSpeed) + ' 倍';
  }

  @Builder
  speedOptRow(label: string, val: number) {
    Row() {
      Text(label).fontSize(14).fontColor(this.defaultSpeed === val ? '#67E8F9' : '#F4FBFF').layoutWeight(1)
      if (this.defaultSpeed === val) {
        Text('✓').fontSize(14).fontColor('#67E8F9')
      }
    }
    .width('100%')
    .height(40)
    .padding({ left: 14, right: 14 })
    .onClick((): void => {
      SettingsStore.setDefaultSpeed(val);
      this.showSpeedMenu = false;
      subToast('默认播放倍速已设为 ' + label);
    })
  }

  private confirmLogout(): void {
    AlertDialog.show({
      title: '退出登录',
      message: '退出后将清除本机官方账号登录会话，确认退出当前账号？',
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        fontColor: '#9CC4CC',
        action: (): void => {}
      },
      secondaryButton: {
        value: '退出登录',
        fontColor: '#FF6B6B',
        action: (): void => {
          AccountApi.logout()
            .then((): void => {
              subToast('已退出登录');
            })
            .catch((): void => {
              subToast('已退出本机会话');
            });
        }
      }
    });
  }

  @Builder
  dividerLine() {
    Row().width('100%').height(0.5).backgroundColor('#1AFFFFFF').margin({ left: 54, right: 14 })
  }

  @Builder
  navRight() {
    Image($r('app.media.ic_right')).width(15).height(15).fillColor('#5E7B82')
  }

  @Builder
  switchItem(title: string, sub: string, iconRes: Resource, isOn: boolean, enabledFlag: boolean,
    onToggle: (v: boolean) => void, onLockedTap: () => void) {
    Row({ space: 12 }) {
      Row() {
        Image(iconRes).width(20).height(20).fillColor(enabledFlag ? '#7CCDD6' : '#5C767C')
      }
      .width(24).justifyContent(FlexAlign.Center)
      Column({ space: 5 }) {
        Text(title).fontSize(15).fontColor(enabledFlag ? '#F4FBFF' : '#7E989E').fontWeight(FontWeight.Medium)
        Text(sub).fontSize(12).fontColor(enabledFlag ? '#8CAAB1' : '#627E84').lineHeight(17)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: isOn })
        .selectedColor('#67E8F9')
        .enabled(enabledFlag)
        .onChange((v: boolean): void => { onToggle(v); })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .onClick((): void => {
      if (!enabledFlag) {
        onLockedTap();
      }
    })
  }

  build() {
    Scroll(this.scroller) {
      Column({ space: 20 }) {
        // 分组 1：账号
        Column() {
          GroupTitleRow({ iconRes: $r('app.media.ic_me'), label: '账号' })
          Column() {
            Row({ space: 12 }) {
              Row() { Image($r('app.media.ic_me')).width(20).height(20).fillColor('#8FD8E0') }.width(24).justifyContent(FlexAlign.Center)
              Column({ space: 5 }) {
                Text('个人资料').fontSize(15).fontColor('#F4FBFF').fontWeight(FontWeight.Medium)
                Text('头像、昵称').fontSize(12).fontColor('#8CAAB1')
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              this.navRight()
            }
            .width('100%').padding({ left: 16, right: 16, top: 15, bottom: 15 })
            .onClick((): void => { openSubInner('profile'); })

            this.dividerLine()

            Row({ space: 12 }) {
              Row() { Image($r('app.media.ic_info')).width(20).height(20).fillColor('#8FD8E0') }.width(24).justifyContent(FlexAlign.Center)
              Column({ space: 5 }) {
                Text('账号安全').fontSize(15).fontColor('#F4FBFF').fontWeight(FontWeight.Medium)
                Text('修改密码').fontSize(12).fontColor('#8CAAB1')
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              this.navRight()
            }
            .width('100%').padding({ left: 16, right: 16, top: 15, bottom: 15 })
            .onClick((): void => { openSubInner('security'); })
          }
          .width('100%').backgroundColor('#161E22').borderRadius(20).clip(true)
        }
        .width('100%')

        // 分组 2：播放
        Column() {
          GroupTitleRow({ iconRes: $r('app.media.ic_play'), label: '播放' })
          Column() {
            // 默认播放倍速
            Row({ space: 12 }) {
              Row() { Image($r('app.media.ic_bolt')).width(20).height(20).fillColor('#8FD8E0') }.width(24).justifyContent(FlexAlign.Center)
              Column({ space: 5 }) {
                Text('默认播放倍速').fontSize(15).fontColor('#F4FBFF').fontWeight(FontWeight.Medium)
                Text('下次打开视频时使用').fontSize(12).fontColor('#8CAAB1')
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)

              Row() {
                Row({ space: 4 }) {
                  Text(this.speedText()).fontSize(13).fontColor('#CFEAF0')
                  Text('v').fontSize(12).fontColor('#8FD8E0').margin({ left: 2, bottom: 4 })
                }
                .padding({ left: 13, right: 10, top: 7, bottom: 7 })
                .borderRadius(16)
                .backgroundColor(Color.Transparent)
                .systemMaterial(GlassMat.pillGlass())
              }
              .borderRadius(16)
              .backgroundColor('#2A323B42')
              .border({ width: 1, color: '#3367E8F9' })
              .onClick((): void => { this.showSpeedMenu = !this.showSpeedMenu; })
            }
            .width('100%').padding({ left: 16, right: 16, top: 13, bottom: 13 })

            if (this.showSpeedMenu) {
              Column() {
                this.speedOptRow('正常 · 1 倍', 1)
                this.speedOptRow('1.25 倍', 1.25)
                this.speedOptRow('1.5 倍', 1.5)
                this.speedOptRow('2 倍', 2)
                this.speedOptRow('0.75 倍', 0.75)
              }
              .margin({ left: 52, right: 16, bottom: 10 })
              .padding({ top: 4, bottom: 4 })
              .backgroundColor('#101A1E')
              .borderRadius(14)
              .border({ width: 1, color: '#2A67E8F9' })
            }

            this.dividerLine()

            // 线路偏好（Lv.28 元婴1层 解锁）
            this.switchItem('线路偏好', 'Lv.28 元婴1层 解锁，仍可手动换源', $r('app.media.ic_chip_film'),
              this.linePrefEnabled, SettingsStore.isLinePrefUnlocked(),
              (v: boolean): void => {
                SettingsStore.setLinePrefEnabled(v);
                subToast(v ? '线路偏好已开启，手动换源时会记住偏好线路' : '线路偏好已关闭');
              },
              (): void => {
                subToast('达到 Lv.28 元婴1层 后解锁（当前：' + this.accLevelTitle + '）');
              })

            this.dividerLine()

            // 跳过片头
            this.switchItem('跳过片头', '使用影片已设置的时间点', $r('app.media.ic_play'),
              this.skipIntro, true,
              (v: boolean): void => {
                SettingsStore.setSkipIntro(v);
              }, (): void => {})

            this.dividerLine()

            // 跳过片尾
            this.switchItem('跳过片尾', '使用影片已设置的时间点', $r('app.media.ic_play'),
              this.skipOutro, true,
              (v: boolean): void => {
                SettingsStore.setSkipOutro(v);
              }, (): void => {})

            this.dividerLine()

            // 下载管理
            Row({ space: 12 }) {
              Row() { Image($r('app.media.ic_download')).width(20).height(20).fillColor('#8FD8E0') }.width(24).justifyContent(FlexAlign.Center)
              Column({ space: 5 }) {
                Text('下载管理').fontSize(15).fontColor('#F4FBFF').fontWeight(FontWeight.Medium)
                Text('查看离线影片与下载任务').fontSize(12).fontColor('#8CAAB1')
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              this.navRight()
            }
            .width('100%').padding({ left: 16, right: 16, top: 15, bottom: 15 })
            .onClick((): void => { openFromSettings('local'); })
          }
          .width('100%').backgroundColor('#161E22').borderRadius(20).clip(true)
        }
        .width('100%')

        // 分组 3：内容偏好
        Column() {
          GroupTitleRow({ iconRes: $r('app.media.ic_settings'), label: '内容偏好' })
          Column() {
            Row({ space: 12 }) {
              Row() { Image($r('app.media.ic_chip_kids')).width(20).height(20).fillColor('#8FD8E0') }.width(24).justifyContent(FlexAlign.Center)
              Column({ space: 5 }) {
                Text('青少年与内容显示').fontSize(15).fontColor('#F4FBFF').fontWeight(FontWeight.Medium)
                Text('青少年模式、内容折叠').fontSize(12).fontColor('#8CAAB1')
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              this.navRight()
            }
            .width('100%').padding({ left: 16, right: 16, top: 15, bottom: 15 })
            .onClick((): void => { openSubInner('content'); })
          }
          .width('100%').backgroundColor('#161E22').borderRadius(20).clip(true)
        }
        .width('100%')

        // 分组 4：应用与服务（仅保留「关于搜剧影视」单一入口）
        Column() {
          GroupTitleRow({ iconRes: $r('app.media.ic_sparkle'), label: '应用与服务' })
          Column() {
            Row({ space: 12 }) {
              Row() { Image($r('app.media.ic_info')).width(20).height(20).fillColor('#8FD8E0') }.width(24).justifyContent(FlexAlign.Center)
              Column({ space: 5 }) {
                Text('关于搜剧影视').fontSize(15).fontColor('#F4FBFF').fontWeight(FontWeight.Medium)
                Text('非官方鸿蒙移植版 · 版本信息').fontSize(12).fontColor('#8CAAB1')
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              Text('v' + this.versionName).fontSize(12).fontColor('#6E929A').margin({ right: 4 })
              this.navRight()
            }
            .width('100%').padding({ left: 16, right: 16, top: 15, bottom: 15 })
            .onClick((): void => { openSubInner('update'); })
          }
          .width('100%').backgroundColor('#161E22').borderRadius(20).clip(true)
        }
        .width('100%')

        // 底部独立退出登录卡片
        if (this.accAuthed) {
          Column() {
            Text('退出登录')
              .width('100%').height(54).fontSize(15).fontColor('#FF7A7A').fontWeight(FontWeight.Medium)
              .textAlign(TextAlign.Center)
          }
          .width('100%').backgroundColor('#22171B').borderRadius(20)
          .onClick((): void => { this.confirmLogout(); })
        } else {
          Column() {
            GlassActionBtn({
              label: '登录官方账号',
              textColor: '#67E8F9',
              onTap: (): void => { goLoginFromSettings(); }
            })
          }
          .width('100%')
        }

        Text('搜剧影视 鸿蒙版 v' + this.versionName + '（' + this.versionCode + '）')
          .fontSize(11).fontColor('#5E7E85').width('100%').textAlign(TextAlign.Center).margin({ bottom: 24 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.topPad + 64, bottom: 24 })
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .onDidScroll((_x: number, y: number): void => {
      if (!this.scrollRestoring) {
        AppStorage.setOrCreate<number>('settingsScrollY', Math.max(0, y));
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
  }
}

// ==================== 二级页 1：个人资料（头像、昵称） ====================
@Component
struct ProfileEditPanel {
  @StorageProp('topPad') topPad: number = 36;
  @StorageLink('accAuthed') accAuthed: boolean = false;
  @StorageLink('accName') accName: string = '搜剧用户';
  @StorageLink('accAvatarUrl') accAvatarUrl: string = '';
  @StorageLink('accUserId') accUserId: string = '';
  @StorageLink('accLevelTitle') accLevelTitle: string = '练气1层';
  @StorageLink('accGrowthText') accGrowthText: string = '0';
  @StorageProp('accGrowthPct') accGrowthPct: number = 0;

  @State nickInput: string = '';
  @State busy: boolean = false;
  @State avatarBusy: boolean = false;
  @State errMsg: string = '';

  aboutToAppear(): void {
    this.nickInput = this.accName;
    AccountApi.refreshAll();
  }

  private submitNick(): void {
    if (this.busy) {
      return;
    }
    this.errMsg = '';
    this.busy = true;
    AccountApi.updateNickname(this.nickInput)
      .then((): void => {
        this.busy = false;
        subToast('个人资料已保存');
      })
      .catch((e: Object) => {
        this.busy = false;
        const raw: string = e instanceof Error ? e.message : '';
        const msg: string = raw.length > 0 ? raw : '昵称保存失败';
        this.errMsg = msg;
        subToast(msg);
        DiagLog.add('settings', '昵称修改失败：' + msg);
      });
  }

  private restoreAvatar(): void {
    if (this.avatarBusy) {
      return;
    }
    this.avatarBusy = true;
    AccountApi.restoreDefaultAvatar()
      .then((): void => {
        this.avatarBusy = false;
        subToast('已恢复默认头像');
      })
      .catch((e: Object) => {
        this.avatarBusy = false;
        const raw: string = e instanceof Error ? e.message : '';
        subToast('恢复失败：' + (raw.length > 0 ? raw : '请稍后重试'));
      });
  }

  build() {
    Scroll() {
      Column({ space: 18 }) {
        // 当前资料卡
        Column({ space: 14 }) {
          Row({ space: 14 }) {
            if (this.accAvatarUrl.length > 0) {
              Image(this.accAvatarUrl).width(74).height(74).borderRadius(37).objectFit(ImageFit.Cover)
                .border({ width: 1, color: '#3367E8F9' })
            } else {
              Stack({ alignContent: Alignment.Center }) {
                Text(this.accName.length > 0 ? this.accName.substring(0, 1) : '剧').fontSize(28).fontColor('#67E8F9').fontWeight(FontWeight.Bold)
              }
              .width(74).height(74).borderRadius(37).backgroundColor('#1B3238')
            }
            Column({ space: 6 }) {
              Text(this.accName).fontSize(18).fontWeight(FontWeight.Bold).fontColor('#F4FBFF')
              Text(this.accAuthed ? ('等级称号：' + this.accLevelTitle) : '当前为游客/未登录状态')
                .fontSize(13).fontColor('#8FD8E0')
              Text('成长值 ' + this.accGrowthText).fontSize(12).fontColor('#8CAAB1')
              Progress({ value: this.accGrowthPct, total: 100 }).width('100%').height(5).color('#67E8F9').backgroundColor('#24353B')
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          }
          .width('100%')
          if (this.accUserId.length > 0) {
            Text('账号 ID：' + this.accUserId).fontSize(11).fontColor('#6E929A').width('100%')
          }
        }
        .width('100%').padding(18).backgroundColor('#161E22').borderRadius(20)

        if (!this.accAuthed) {
          Column({ space: 14 }) {
            Text('修改头像与昵称需要登录官方正式账号')
              .fontSize(14).fontColor('#CFEAF0').width('100%')
            Text('登录后可在此同步修改你在官方账号中的昵称，并查看头像与成长进度。')
              .fontSize(12).fontColor('#8CAAB1').width('100%').lineHeight(19)
            GlassActionBtn({ label: '登录官方账号', onTap: (): void => { goLoginFromSettings(); } })
          }
          .width('100%').padding(18).backgroundColor('#161E22').borderRadius(20)
        } else {
          // 修改昵称卡片
          Column({ space: 12 }) {
            Text('昵称').fontSize(14).fontWeight(FontWeight.Medium).fontColor('#F4FBFF').width('100%')
            TextInput({ placeholder: '请输入昵称（2-32 个字符）', text: this.nickInput })
              .width('100%').height(48).fontSize(14).fontColor('#F4FBFF')
              .placeholderColor('#6E929A').backgroundColor('#0F171B').borderRadius(14)
              .maxLength(32)
              .onChange((v: string): void => { this.nickInput = v; })
            Text('昵称将同步保存到官方服务器并立即生效。')
              .fontSize(11).fontColor('#7FA0A7').width('100%')
            if (this.errMsg.length > 0) {
              Text(this.errMsg).fontSize(12).fontColor('#FF8A8A').width('100%')
            }
            GlassActionBtn({
              label: this.busy ? '正在保存…' : '保存资料',
              loading: this.busy,
              onTap: (): void => { this.submitNick(); }
            })
          }
          .width('100%').padding(18).backgroundColor('#161E22').borderRadius(20)

          Column({ space: 10 }) {
            GlassActionBtn({
              label: this.avatarBusy ? '正在恢复头像…' : '恢复默认头像',
              textColor: '#CFEAF0',
              loading: this.avatarBusy,
              onTap: (): void => { this.restoreAvatar(); }
            })
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.topPad + 64, bottom: 24 })
    }
    .width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }
}

// ==================== 二级页 2：账号安全（修改密码） ====================
@Component
struct PasswordPanel {
  @StorageProp('topPad') topPad: number = 36;
  @StorageLink('accAuthed') accAuthed: boolean = false;
  @State pwd1: string = '';
  @State pwd2: string = '';
  @State busy: boolean = false;
  @State errMsg: string = '';

  private submitPwd(): void {
    if (this.busy) {
      return;
    }
    this.errMsg = '';
    if (this.pwd1.length < 8) {
      this.errMsg = '密码至少 8 个字符';
      return;
    }
    if (this.pwd1 !== this.pwd2) {
      this.errMsg = '两次输入的新密码不一致';
      return;
    }
    this.busy = true;
    AccountApi.changePassword(this.pwd1)
      .then((): void => {
        this.busy = false;
        this.pwd1 = '';
        this.pwd2 = '';
        subToast('密码已更新');
      })
      .catch((e: Object) => {
        this.busy = false;
        const raw: string = e instanceof Error ? e.message : '';
        const msg: string = raw.length > 0 ? raw : '密码修改失败';
        this.errMsg = msg;
        subToast(msg);
      });
  }

  build() {
    Scroll() {
      Column({ space: 18 }) {
        Column({ space: 10 }) {
          Text('修改密码').fontSize(17).fontWeight(FontWeight.Bold).fontColor('#F4FBFF').width('100%')
          Text('新密码至少 8 个字符。密码通过加密连接直接提交官方服务器修改，本机不会保存你的密码。')
            .fontSize(13).fontColor('#8CAAB1').width('100%').lineHeight(20)
        }
        .width('100%').padding(18).backgroundColor('#161E22').borderRadius(20)

        if (!this.accAuthed) {
          Column({ space: 14 }) {
            Text('当前账号不支持密码修改，请先登录官方正式账号。')
              .fontSize(14).fontColor('#CFEAF0').width('100%')
            GlassActionBtn({ label: '登录官方账号', onTap: (): void => { goLoginFromSettings(); } })
          }
          .width('100%').padding(18).backgroundColor('#161E22').borderRadius(20)
        } else {
          Column({ space: 14 }) {
            Column({ space: 8 }) {
              Text('新密码').fontSize(13).fontColor('#CFEAF0').width('100%')
              TextInput({ placeholder: '请输入新密码（至少 8 位）', text: this.pwd1 })
                .type(InputType.Password)
                .width('100%').height(48).fontSize(14).fontColor('#F4FBFF')
                .placeholderColor('#6E929A').backgroundColor('#0F171B').borderRadius(14)
                .onChange((v: string): void => { this.pwd1 = v; })
            }.width('100%')

            Column({ space: 8 }) {
              Text('确认新密码').fontSize(13).fontColor('#CFEAF0').width('100%')
              TextInput({ placeholder: '请再次输入新密码', text: this.pwd2 })
                .type(InputType.Password)
                .width('100%').height(48).fontSize(14).fontColor('#F4FBFF')
                .placeholderColor('#6E929A').backgroundColor('#0F171B').borderRadius(14)
                .onChange((v: string): void => { this.pwd2 = v; })
            }.width('100%')

            if (this.errMsg.length > 0) {
              Text(this.errMsg).fontSize(12).fontColor('#FF8A8A').width('100%')
            }

            GlassActionBtn({
              label: this.busy ? '正在更新密码…' : '确认修改密码',
              loading: this.busy,
              onTap: (): void => { this.submitPwd(); }
            })
          }
          .width('100%').padding(18).backgroundColor('#161E22').borderRadius(20)
        }
      }
      .width('100%').padding({ left: 16, right: 16, top: this.topPad + 64, bottom: 24 })
    }
    .width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }
}

// ==================== 二级页 3：青少年与内容显示 ====================
@Component
struct ContentPrefPanel {
  @StorageProp('topPad') topPad: number = 36;
  @StorageLink('accAuthed') accAuthed: boolean = false;
  @StorageProp('teenMode') teenOn: boolean = false;
  @StorageProp('foldContent') foldOn: boolean = false;

  @State busy: boolean = false;
  @State statusText: string = '';
  private prefsMap: Record<string, Object> = {};
  private foldingDisabledCached: boolean = true;

  aboutToAppear(): void {
    // 先确保本地持久化值就位，若已登录正式账号再拉取官方偏好覆盖同步
    SettingsStore.setTeenMode(SettingsStore.teenModeOn());
    SettingsStore.setFoldContent(SettingsStore.foldContentOn());
    if (this.accAuthed) {
      this.loadOfficial();
    }
  }

  private loadOfficial(): void {
    AccountApi.getContentPrefs()
      .then((p) => {
        this.prefsMap = p.prefsMap;
        this.foldingDisabledCached = p.foldingDisabled;
        SettingsStore.setTeenMode(p.youthMode);
        SettingsStore.setFoldContent(!p.foldingDisabled);
        this.statusText = '已与官方账号内容偏好同步';
      })
      .catch(() => {
        this.statusText = '使用本机保存的内容偏好设置';
      });
  }

  private applyPrefs(nextTeen: boolean, nextFold: boolean): void {
    if (this.busy) {
      return;
    }
    const prevTeen: boolean = SettingsStore.teenModeOn();
    const prevFold: boolean = SettingsStore.foldContentOn();
    // 本地立即持久化并生效（过滤青少年不适宜关键词、折叠同剧重复卡片）
    SettingsStore.setTeenMode(nextTeen);
    SettingsStore.setFoldContent(nextFold);

    if (!this.accAuthed) {
      this.statusText = '已保存到本机并生效（登录官方账号后可同步云端偏好）';
      subToast(nextTeen ? '青少年模式已开启' : '设置已保存');
      return;
    }

    this.busy = true;
    this.statusText = '正在更新内容偏好';
    AccountApi.updateContentPrefs(nextTeen, !nextFold, this.prefsMap)
      .then((): void => {
        this.busy = false;
        this.foldingDisabledCached = !nextFold;
        this.statusText = nextTeen !== prevTeen ? (nextTeen ? '青少年模式已开启' : '青少年模式已关闭')
          : (nextFold ? '内容折叠已开启' : '内容折叠已关闭');
        subToast(this.statusText);
      })
      .catch((e: Object) => {
        this.busy = false;
        SettingsStore.setTeenMode(prevTeen);
        SettingsStore.setFoldContent(prevFold);
        const raw: string = e instanceof Error ? e.message : '';
        const msg: string = '内容偏好更新失败，已恢复原设置：' + (raw.length > 0 ? raw : '网络异常');
        this.statusText = msg;
        subToast('同步官方失败，已恢复原设置');
      });
  }

  build() {
    Scroll() {
      Column({ space: 18 }) {
        if (this.statusText.length > 0) {
          Row() {
            Text(this.statusText).fontSize(12).fontColor('#8FD8E0')
          }
          .width('100%').padding({ left: 6 })
        }

        Column() {
          // 青少年模式
          Row({ space: 14 }) {
            Column({ space: 7 }) {
              Text('青少年模式').fontSize(16).fontWeight(FontWeight.Medium).fontColor('#F4FBFF')
              Text('开启严格数据过滤，但部分内容仍然不适合儿童，儿童请在家长监护下使用本产品。')
                .fontSize(12).fontColor('#8CAAB1').lineHeight(19)
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.teenOn })
              .selectedColor('#67E8F9')
              .enabled(!this.busy)
              .onChange((v: boolean): void => { this.applyPrefs(v, this.foldOn); })
          }
          .width('100%').padding(16)

          Row().width('100%').height(0.5).backgroundColor('#1AFFFFFF').margin({ left: 16, right: 16 })

          // 内容折叠
          Row({ space: 14 }) {
            Column({ space: 7 }) {
              Text('内容折叠').fontSize(16).fontWeight(FontWeight.Medium).fontColor('#F4FBFF')
              Text('折叠列表中同一部影片的重复条目与低质重复推荐，让浏览更清爽；同步官方「内容折叠」偏好。')
                .fontSize(12).fontColor('#8CAAB1').lineHeight(19)
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.foldOn })
              .selectedColor('#67E8F9')
              .enabled(!this.busy)
              .onChange((v: boolean): void => { this.applyPrefs(this.teenOn, v); })
          }
          .width('100%').padding(16)
        }
        .width('100%').backgroundColor('#161E22').borderRadius(20).clip(true)

        Text('提示：青少年模式开启后，首页推荐与片库浏览将实时过滤成人及敏感题材卡片；内容折叠开启后，同一作品的多来源重复卡片将自动合并显示。')
          .fontSize(12).fontColor('#6E929A').width('100%').lineHeight(19).padding({ left: 4, right: 4 })
      }
      .width('100%').padding({ left: 16, right: 16, top: this.topPad + 64, bottom: 24 })
    }
    .width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }
}

// ==================== 二级页 4：关于搜剧影视 ====================
@Component
struct UpdatePanel {
  @StorageProp('topPad') topPad: number = 36;
  private ver: SelfVersion = readSelfVersion();

  private openSoujuAi(): void {
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      ctx.openLink('https://souju.ai', { appLinkingOnly: false })
        .then((): void => {
          subToast('已打开 souju.ai');
        })
        .catch(() => {
          subToast('请在浏览器访问 souju.ai');
        });
    } catch (e) {
      subToast('请在浏览器访问 souju.ai');
    }
  }

  build() {
    Scroll() {
      Column({ space: 18 }) {
        // 应用卡片（保留原样式，去掉包名）
        Column({ space: 14 }) {
          Row({ space: 14 }) {
            Image($r('app.media.app_icon')).width(58).height(58).borderRadius(14).objectFit(ImageFit.Cover)
            Column({ space: 6 }) {
              Text('搜剧影视 鸿蒙版').fontSize(17).fontWeight(FontWeight.Bold).fontColor('#F4FBFF')
              Text('当前版本 v' + this.ver.versionName + '（' + this.ver.versionCode + '）').fontSize(12).fontColor('#8FD8E0')
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          }
          .width('100%')
        }
        .width('100%').padding(18).backgroundColor('#161E22').borderRadius(20)

        // 移植说明与前往官网（去掉「查看当前应用的新版本」与检查更新模块）
        Column({ space: 16 }) {
          Text('此应用为souju.ai平台app的非官方鸿蒙移植版')
            .fontSize(14)
            .fontColor('#CFEAF0')
            .lineHeight(22)
            .width('100%')

          Button('前往souju.ai')
            .width('100%').height(46).fontSize(14).fontColor(Theme.ACCENT)
            .backgroundColor('#15282D').borderRadius(23)
            .onClick((): void => { this.openSoujuAi(); })
        }
        .width('100%').padding(18).backgroundColor('#161E22').borderRadius(20)
      }
      .width('100%').padding({ left: 16, right: 16, top: this.topPad + 64, bottom: 24 })
    }
    .width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }
}

// ==================== 设置总入口（由 ProfileSubHost 在 route==='settings' 时挂载） ====================
@Component
export struct SettingsRootView {
  @StorageLink('settingsInnerView') innerView: string = 'main';

  aboutToAppear(): void {
    SettingsStore.init(getContext(this) as common.Context);
  }

  build() {
    Column() {
      if (this.innerView === 'profile') {
        ProfileEditPanel()
      } else if (this.innerView === 'security') {
        PasswordPanel()
      } else if (this.innerView === 'content') {
        ContentPrefPanel()
      } else if (this.innerView === 'update') {
        UpdatePanel()
      } else {
        SettingsMainPanel()
      }
    }
    .width('100%')
    .layoutWeight(1)
  }
}
// 供 ProfileSubHost 转场双层栈使用：按显式 view 渲染面板（不读全局 settingsInnerView，保证底层页与顶层页互不干扰）
@Component
export struct SettingsPanelHost {
  @Prop view: string = 'main';

  build() {
    Column() {
      if (this.view === 'profile') {
        ProfileEditPanel()
      } else if (this.view === 'security') {
        PasswordPanel()
      } else if (this.view === 'content') {
        ContentPrefPanel()
      } else if (this.view === 'update') {
        UpdatePanel()
      } else {
        SettingsMainPanel()
      }
    }
    .width('100%')
    .height('100%')
  }
}
