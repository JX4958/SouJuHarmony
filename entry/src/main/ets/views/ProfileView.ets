// 「我的」页（按华为视频「我的」版式重做）：
// - 官方 HdsNavigation GRADIENT_BLUR 沉浸页头（自动避让状态栏，不与状态栏重合）+ 右上光感通知圆钮；
// - 最上方头像/昵称支持登录搜剧影视 官方账号（密码登录 / 注册带图形验证码）；
// - 原「AI 找剧助手」位置改为官方成长进度卡（境界徽章雪碧图 + 进度条 + 成长/词元 + 升级预测 + 等级权益弹窗）；
// - 红框四格区只放「本地（下载的影视）」和「片单（同步官方收藏/片单）」；
// - 蓝框「常用服务」放扫一扫、分享、通知、会话历史（UI 与鸿蒙深色主题统一）；
// - 绿框优惠券/权益兑换及一切会员模块均不放；
// - 「帮助和反馈」自动复制反馈邮箱并弹常驻提示（点「确定」才消失）；下方「诊断日志」进入日志页可自选位置导出。
import { pasteboard } from '@kit.BasicServicesKit';
import { scanBarcode } from '@kit.ScanKit';
import { systemShare } from '@kit.ShareKit';
import { promptAction, display } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { Theme } from '../common/Theme';
import { Router } from '../common/Router';
import { HdsGlassScaffold, GlassCircle } from '../common/HdsGlass';
import { GrowthCard, LevelBadge } from '../components/LevelBadge';
import { PosterCard } from '../components/Widgets';
import { AccountApi, CaptchaInfo } from '../data/AccountApi';
import { Store } from '../data/Store';
import { SettingsStore } from '../data/SettingsStore';
import { HistoryItem } from '../model/Models';
import { DiagLog } from '../data/DiagLog';

interface ServiceEntry {
  key: string;
  label: string;
  icon: Resource;
}

const SERVICES: ServiceEntry[] = [
  { key: 'scan', label: '扫一扫', icon: $r('app.media.ic_scan') },
  { key: 'share', label: '分享', icon: $r('app.media.ic_share') },
  { key: 'notice', label: '通知', icon: $r('app.media.ic_bell') },
  { key: 'sessions', label: '会话历史', icon: $r('app.media.ic_chat') }
];

const EMAIL: string = 'jx4958@outlook.com';

@Component
export struct ProfileView {
  @StorageProp('topPad') topPad: number = 36;
  @StorageProp('kbHeight') kbHeight: number = 0;
  @State winW: number = 392;
  @StorageLink('accAuthed') accAuthed: boolean = false;
  @StorageLink('accName') accName: string = '';
  @StorageLink('accSubText') accSubText: string = '';
  @StorageLink('accAvatarUrl') accAvatarUrl: string = '';
  @StorageLink('accAvatarIcon') accAvatarIcon: string = 'lianqi-1';
  @StorageLink('accIconKey') accIconKey: string = 'lianqi-1';
  @StorageLink('accLevelTitle') accLevelTitle: string = '';
  @StorageLink('accBaseLimitText') accBaseLimitText: string = '90万';
  @StorageLink('accGrowthText') accGrowthText: string = '0';
  @StorageLink('accRemainTokens') accRemainTokens: number = 0;
  @StorageLink('accUnreadNotice') accUnreadNotice: boolean = false;
  @StorageLink('historyTick') historyTick: number = 0;
  @StorageLink('accPlaylistCount') accPlaylistCount: number = -1;
  @StorageLink('profileLoginTick') @Watch('onLoginTick') profileLoginTick: number = 0;

  // 本地影片数量（用于「本地」卡片副标题）
  @StorageLink('localVideoCount') localCount: number = 0;
  // 弹窗状态
  @State showLogin: boolean = false;
  @StorageLink('loginPanelOpen') loginPanelOpen: boolean = false;
  @State showBenefits: boolean = false;
  @State showShare: boolean = false;
  @StorageLink('requestProfileLogin') @Watch('onReqProfileLogin') requestProfileLogin: number = 0;
  @State showAccountMenu: boolean = false;
  @State showSettings: boolean = false;
  @State showFeedback: boolean = false;
  @State showScanInput: boolean = false;
  @State showQrAuth: boolean = false;
  @State showScanResult: boolean = false;

  // 登录表单
  @State loginMode: string = 'login'; // login | register
  @State loginAccount: string = '';
  @State loginPassword: string = '';
  @State inviteCode: string = '';
  @State captchaAnswer: string = '';
  @State captchaId: string = '';
  @State captchaUri: string = '';
  @State loginLoading: boolean = false;
  @State loginError: string = '';

  // 分享与扫码状态
  @State shareLink: string = 'https://bpz3.app';
  @State shareLoading: boolean = false;
  @State manualQrText: string = '';
  @State pendingQrId: string = '';
  @State qrClientLabel: string = '网页端';
  @State qrAuthLoading: boolean = false;
  @State scanResultText: string = '';
  @State actionBusy: boolean = false;

  aboutToAppear(): void {
    AppStorage.setOrCreate<number>('localVideoCount', AppStorage.get<number>('localVideoCount') ?? 0);
    AppStorage.setOrCreate<number>('profileLoginTick', AppStorage.get<number>('profileLoginTick') ?? 0);
    AccountApi.init(getContext(this) as common.Context);
    AccountApi.refreshAll();
    SettingsStore.init(getContext(this) as common.Context);
  }

  private onLoginTick(): void {
    if (this.profileLoginTick > 0) {
      this.openLogin();
    }
  }

  private refreshLocalSummary(): void {
    try {
      const ctx = getContext(this) as common.Context;
      const fs = ctx.filesDir + '/downloads';
      // 延迟到子页也做同样扫描；这里用轻量方式探测目录是否存在
      if (fs.length > 0) {
        // 实际文件列表由 LocalSubView 实时扫描，此处给一个轻量估算标记
        const key: string = 'localVideoCount';
        const v: number | undefined = AppStorage.get<number>(key);
        if (v !== undefined) {
          this.localCount = v;
        }
      }
    } catch (e) {
      // 忽略
    }
  }

  private toast(msg: string): void {
    try {
      promptAction.showToast({ message: msg, duration: 2000 });
    } catch (e) {
      // 忽略
    }
  }

  private openLogin(): void {
    this.loginError = '';
    this.loginPassword = '';
    this.showLogin = true;
    this.loginPanelOpen = true;
  }

  private async submitLogin(): Promise<void> {
    if (this.loginLoading) {
      return;
    }
    const acc: string = this.loginAccount.trim();
    if (acc.length < 3) {
      this.loginError = '请输入账号（至少 3 位字母/数字或邮箱）';
      return;
    }
    if (this.loginPassword.length < 4) {
      this.loginError = '请输入密码';
      return;
    }
    if (this.loginMode === 'register' && this.captchaAnswer.trim().length === 0) {
      this.loginError = '请输入图形验证码';
      return;
    }
    this.loginLoading = true;
    this.loginError = '';
    try {
      if (this.loginMode === 'register') {
        await AccountApi.register(acc, this.loginPassword, this.inviteCode, this.captchaId, this.captchaAnswer.trim());
      } else {
        await AccountApi.login(acc, this.loginPassword);
      }
      this.loginLoading = false;
      this.showLogin = false;
      this.loginPanelOpen = false;
      this.toast('已登录官方账号：' + (AppStorage.get<string>('accName') ?? ''));
    } catch (e) {
      this.loginLoading = false;
      const msg: string = e instanceof Error ? e.message : '操作失败，请稍后重试';
      this.loginError = msg;
      if (this.loginMode === 'register') {
        this.loadCaptchaImg();
      }
    }
  }

  private async loadCaptchaImg(): Promise<void> {
    try {
      const c: CaptchaInfo = await AccountApi.loadCaptcha();
      this.captchaId = c.challengeId;
      this.captchaUri = c.svgDataUri;
      this.captchaAnswer = '';
    } catch (e) {
      this.captchaUri = '';
      DiagLog.add('captcha', '图形验证码加载失败');
    }
  }

  // ===== 帮助和反馈：复制邮箱 + 常驻弹窗（点「确定」才消失） =====
  private onHelpFeedback(): void {
    try {
      const pb = pasteboard.getSystemPasteboard();
      pb.setDataSync(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, EMAIL));
    } catch (e) {
      DiagLog.add('clipboard', '复制邮箱失败');
    }
    DiagLog.add('feedback', '用户点击帮助和反馈，已复制邮箱 ' + EMAIL);
    this.showFeedback = true;
  }

  // ===== 分享（安卓原版「分享搜剧影视」对话框） =====
  private openShare(): void {
    AppStorage.setOrCreate('globalInviteShare', true);
  }

  private onReqProfileLogin(): void {
    if (this.requestProfileLogin > 0) {
      this.loginError = '';
      this.loginPassword = '';
      this.showLogin = true;
      this.loginPanelOpen = true;
    }
  }

  private copyText(text: string, tip: string): void {
    try {
      const pb = pasteboard.getSystemPasteboard();
      pb.setDataSync(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
      this.toast(tip);
    } catch (e) {
      this.toast('复制失败，请手动长按复制');
    }
  }

  private async doSystemShare(): Promise<void> {
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      const rec: systemShare.SharedRecord = {
        utd: 'general.plain-text',
        content: '搜剧影视 - AI 精准找片，免费高清看剧 ' + this.shareLink,
        title: '搜剧影视'
      };
      const sd = new systemShare.SharedData(rec);
      const want = await systemShare.getWant(sd);
      await ctx.startAbility(want);
    } catch (e) {
      DiagLog.add('share', '系统分享面板不可用，已改为复制链接');
      this.copyText(this.shareLink, '已复制分享链接，可直接粘贴分享');
    }
  }

  // ===== 扫一扫 =====
  private startScan(): void {
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      scanBarcode.startScanForResult(ctx)
        .then((res: scanBarcode.ScanResult): void => {
          const raw: string = res.originalValue ?? '';
          if (raw.length > 0) {
            this.handleQrText(raw);
          }
        })
        .catch((err: Object): void => {
          DiagLog.add('scan', '相机扫码取消或不可用，打开手动/兜底输入');
          this.manualQrText = '';
          this.showScanInput = true;
        });
    } catch (e) {
      this.manualQrText = '';
      this.showScanInput = true;
    }
  }

  private extractQrLoginId(raw: string): string {
    const s: string = raw.trim();
    // 直接匹配 aimovie:login:v1:<43位> 或 URL 中编码的参数
    const direct = new RegExp('aimovie:login:v1:([a-zA-Z0-9_-]{43})').exec(s);
    if (direct !== null && direct.length >= 2) {
      return direct[1];
    }
    const dec: string = decodeURIComponent(s);
    const m2 = new RegExp('aimovie:login:v1:([a-zA-Z0-9_-]{43})').exec(dec);
    if (m2 !== null && m2.length >= 2) {
      return m2[1];
    }
    return '';
  }

  private handleQrText(raw: string): void {
    DiagLog.add('scan', '扫码结果长度=' + String(raw.length));
    const qrId: string = this.extractQrLoginId(raw);
    if (qrId.length > 0) {
      if (!this.accAuthed) {
        this.scanResultText = '扫码登录需要先在「我的」页登录你的官方账号。\n\n二维码内容：\n' + raw;
        this.showScanResult = true;
        return;
      }
      this.pendingQrId = qrId;
      AccountApi.qrInspect(qrId)
        .then((info): void => {
          if (info.state === 'scanned') {
            const ct: string = info.clientType;
            this.qrClientLabel = ct === 'desktop' ? 'PC 客户端' : (ct === 'app' ? 'APP' : '网页端');
            this.showQrAuth = true;
          } else {
            this.scanResultText = info.state === 'login_required' ? '登录二维码需要在已登录状态下扫描。' : '二维码已失效或不属于本站，请重新扫描。';
            this.showScanResult = true;
          }
        })
        .catch((e: Error): void => {
          this.scanResultText = '验证二维码失败：' + (e.message ?? '请稍后重试');
          this.showScanResult = true;
        });
      return;
    }
    this.scanResultText = raw;
    this.showScanResult = true;
  }

  private confirmQr(action: string): void {
    if (this.qrAuthLoading) {
      return;
    }
    this.qrAuthLoading = true;
    AccountApi.qrAction(action, this.pendingQrId)
      .then((state: string): void => {
        this.qrAuthLoading = false;
        this.showQrAuth = false;
        if (action === 'deny') {
          this.toast('已拒绝该次登录请求');
        } else {
          this.toast(state === 'approved' ? '已确认，正在登录目标设备' : '操作完成');
        }
      })
      .catch((e: Error): void => {
        this.qrAuthLoading = false;
        this.showQrAuth = false;
        this.scanResultText = '确认失败：' + (e.message ?? '二维码可能已过期');
        this.showScanResult = true;
      });
  }

  @Builder
  private serviceCell(s: ServiceEntry) {
    Column({ space: 8 }) {
      Stack({ alignContent: Alignment.TopEnd }) {
        Stack() {
          Image(s.icon)
            .width(21)
            .height(21)
            .fillColor(Theme.ACCENT)
        }
        .width(44)
        .height(44)
        .borderRadius(13)
        .backgroundColor('#162327')
        .border({ width: 1, color: '#2667E8F9' })
        if (s.key === 'notice' && this.accUnreadNotice) {
          Circle().width(8).height(8).fill('#FF5B5B').margin({ right: -2, top: 2 })
        }
      }
      .width(48)
      .height(44)

      Text(s.label)
        .fontSize(12)
        .fontColor('#D5E6EA')
        .maxLines(1)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
    .onClick((): void => {
      if (s.key === 'scan') {
        this.startScan();
      } else if (s.key === 'share') {
        this.openShare();
      } else if (s.key === 'notice') {
        Router.pushSub('notice');
      } else {
        Router.pushSub('sessions');
      }
    })
  }

  @Builder
  private loginPanel() {
    Column() {
      // 顶部拖拽条与标题
      Row() {
        Text(this.loginMode === 'login' ? '登录官方账号' : '注册官方账号')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor('#F4FBFF')
          .layoutWeight(1)
        GlassCircle({
          iconRes: $r('app.media.ic_close_thin'),
          btnSize: 38,
          glyphSize: 20,
          onTap: (): void => {
            if (!this.loginLoading) {
              this.showLogin = false;
              this.loginPanelOpen = false;
            }
          }
        })
      }
      .width('100%')
      .margin({ bottom: this.kbHeight > 8 ? 8 : 16 })

      // Tab 切换
      Row({ space: 10 }) {
        Text('密码登录')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.loginMode === 'login' ? '#031114' : '#D5E6EA')
          .backgroundColor(this.loginMode === 'login' ? '#67E8F9' : '#162327')
          .borderRadius(18)
          .height(34)
          .padding({ left: 18, right: 18 })
          .onClick((): void => {
            this.loginMode = 'login';
            this.loginError = '';
          })
        Text('注册新账号')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.loginMode === 'register' ? '#031114' : '#D5E6EA')
          .backgroundColor(this.loginMode === 'register' ? '#67E8F9' : '#162327')
          .borderRadius(18)
          .height(34)
          .padding({ left: 18, right: 18 })
          .onClick((): void => {
            this.loginMode = 'register';
            this.loginError = '';
            this.loadCaptchaImg();
          })
      }
      .width('100%')
      .margin({ bottom: this.kbHeight > 8 ? 10 : 18 })

      // 账号与密码
      TextInput({ placeholder: '账号（字母/数字/邮箱，至少 3 位）', text: this.loginAccount })
        .width('100%')
        .height(this.kbHeight > 8 ? 42 : 46)
        .fontSize(14)
        .fontColor('#F4FBFF')
        .placeholderColor('#6E8E96')
        .backgroundColor('#162227')
        .borderRadius(12)
        .padding({ left: 14, right: 14 })
        .onChange((v: string): void => { this.loginAccount = v; })

      TextInput({ placeholder: '登录密码', text: this.loginPassword })
        .type(InputType.Password)
        .width('100%')
        .height(this.kbHeight > 8 ? 42 : 46)
        .fontSize(14)
        .fontColor('#F4FBFF')
        .placeholderColor('#6E8E96')
        .backgroundColor('#162227')
        .borderRadius(12)
        .margin({ top: this.kbHeight > 8 ? 8 : 12 })
        .padding({ left: 14, right: 14 })
        .onChange((v: string): void => { this.loginPassword = v; })

      if (this.loginMode === 'register') {
        TextInput({ placeholder: '邀请码（选填，填写可获额外奖励）', text: this.inviteCode })
          .width('100%')
          .height(this.kbHeight > 8 ? 42 : 46)
          .fontSize(14)
          .fontColor('#F4FBFF')
          .placeholderColor('#6E8E96')
          .backgroundColor('#162227')
          .borderRadius(12)
          .margin({ top: this.kbHeight > 8 ? 8 : 12 })
          .padding({ left: 14, right: 14 })
          .onChange((v: string): void => { this.inviteCode = v; })

        Row({ space: 10 }) {
          TextInput({ placeholder: '图形验证码', text: this.captchaAnswer })
            .width('100%')
            .height(this.kbHeight > 8 ? 42 : 46)
            .fontSize(14)
            .fontColor('#F4FBFF')
            .placeholderColor('#6E8E96')
            .backgroundColor('#162227')
            .borderRadius(12)
            .layoutWeight(1)
            .onChange((v: string): void => { this.captchaAnswer = v; })
          if (this.captchaUri.length > 0) {
            Image(this.captchaUri)
              .width(108)
              .height(46)
              .objectFit(ImageFit.Contain)
              .backgroundColor('#FFFFFF')
              .borderRadius(8)
              .onClick((): void => { this.loadCaptchaImg(); })
          } else {
            Text('点击加载')
              .fontSize(12)
              .fontColor(Theme.ACCENT)
              .textAlign(TextAlign.Center)
              .width(108)
              .height(46)
              .backgroundColor('#162227')
              .borderRadius(8)
              .onClick((): void => { this.loadCaptchaImg(); })
          }
        }
        .width('100%')
        .margin({ top: this.kbHeight > 8 ? 8 : 12 })
      }

      if (this.loginError.length > 0) {
        Text(this.loginError)
          .fontSize(12)
          .fontColor('#FF7A7A')
          .width('100%')
          .margin({ top: 12 })
      }

      Button(this.loginLoading ? '正在处理…' : (this.loginMode === 'login' ? '登录' : '注册并登录'))
        .width('100%')
        .height(this.kbHeight > 8 ? 42 : 46)
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor('#031114')
        .backgroundColor(this.loginLoading ? '#3D7D86' : '#67E8F9')
        .borderRadius(23)
        .margin({ top: this.kbHeight > 8 ? 12 : 20 })
        .enabled(!this.loginLoading)
        .onClick((): void => {
          this.submitLogin();
        })

      if (this.kbHeight <= 8) {
        Text('与官方账号体系互通，登录后自动同步成长等级、词元额度与片单收藏')
          .fontSize(11)
          .fontColor('#7BA0A8')
          .textAlign(TextAlign.Center)
          .width('100%')
          .margin({ top: 14, bottom: 24 })
      }
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: this.kbHeight > 8 ? 12 : 20, bottom: this.kbHeight > 8 ? 8 : 10 })
    .backgroundColor('#0E181C')
    .borderRadius(24)
    .border({ width: 1, color: '#2E67E8F9' })
    .shadow({ radius: 34, color: '#99000000', offsetX: 0, offsetY: 16 })
  }

  @Builder
  private benefitsDialog() {
    Column() {
      Row() {
        Text('等级权益')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor('#F4FBFF')
          .layoutWeight(1)
        Text('×')
          .fontSize(22)
          .fontColor('#94B8C0')
          .width(32)
          .height(32)
          .textAlign(TextAlign.Center)
          .onClick((): void => { this.showBenefits = false; })
      }
      .width('100%')

      Text('查看当前等级与下一级能力')
        .fontSize(12)
        .fontColor('#8FB4BB')
        .width('100%')
        .margin({ top: 4 })

      // 承诺卡
      Row({ space: 10 }) {
        Text('¥')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.ACCENT)
          .width(30)
          .height(30)
          .textAlign(TextAlign.Center)
          .backgroundColor('#1E67E8F9')
          .borderRadius(15)
        Column({ space: 3 }) {
          Text('本站承诺永久免费')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.ACCENT)
          Text('词元与等级仅用于解锁能力、提升体验和防止滥用。')
            .fontSize(12)
            .fontColor('#BFE3E8')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .padding(12)
      .backgroundColor('#143136')
      .borderRadius(12)
      .margin({ top: 16 })

      // 当前等级卡
      Column({ space: 10 }) {
        Row({ space: 12 }) {
          LevelBadge({ iconKey: this.accIconKey, badgeSize: 42 })
          Column({ space: 4 }) {
            Text(this.accAuthed ? this.accLevelTitle : '游客账号')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor('#F4FBFF')
            Text('每日 ' + this.accBaseLimitText + ' 词元 · ⚡ 每日刷新')
              .fontSize(12)
              .fontColor('#94C8D0')
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        if (!this.accAuthed) {
          Text('当前为游客账号，登录正式账号后即可永久累积成长值并同步片单。')
            .fontSize(12)
            .fontColor('#F3C869')
            .width('100%')
        }
      }
      .width('100%')
      .padding(14)
      .backgroundColor('#162227')
      .borderRadius(14)
      .margin({ top: 12 })

      Column({ space: 8 }) {
        Text('成长与境界说明').fontSize(14).fontWeight(FontWeight.Bold).fontColor('#F4FBFF').width('100%')
        Text('境界分为：练气 → 筑基 → 金丹 → 元婴 → 化神，每个大境界含 9 层（第 9 层为圆满）。')
          .fontSize(12).fontColor('#B4D2D8').width('100%')
        Text('当前成长值 ' + this.accGrowthText + '，剩余可用词元 ' + this.accRemainTokens.toLocaleString('zh-CN') + '。日常使用搜片、签到活跃或邀请好友均可获得成长与额外词元。')
          .fontSize(12).fontColor('#B4D2D8').width('100%')
      }
      .width('100%')
      .padding(14)
      .backgroundColor('#162227')
      .borderRadius(14)
      .margin({ top: 10 })

      Button('知道了')
        .width('100%')
        .height(42)
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor('#031114')
        .backgroundColor('#67E8F9')
        .borderRadius(21)
        .margin({ top: 16, bottom: 4 })
        .onClick((): void => { this.showBenefits = false; })
    }
    .width('88%')
    .constraintSize({ maxWidth: 360 })
    .padding(20)
    .backgroundColor('#0E181C')
    .borderRadius(22)
    .border({ width: 1, color: '#3367E8F9' })
  }

  private gridTpl(): string {
    if (this.winW >= 1000) {
      return '1fr 1fr 1fr 1fr 1fr 1fr';
    }
    if (this.winW >= 640) {
      return '1fr 1fr 1fr 1fr 1fr';
    }
    return '1fr 1fr 1fr';
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      HdsGlassScaffold({
        title: '我的',
        titleSize: 28,
        rightKind: 'bell',
        bgColor: Theme.BG,
        headerKind: 'default'
      }) {
        Scroll() {
          Column() {
            // ===== 1. 用户头像昵称 + 登录 =====
            Row({ space: 14 }) {
              Stack({ alignContent: Alignment.BottomEnd }) {
                if (this.accAvatarUrl.length > 0) {
                  Image(this.accAvatarUrl)
                    .width(62)
                    .height(62)
                    .borderRadius(31)
                    .objectFit(ImageFit.Cover)
                } else {
                  Stack() {
                    LevelBadge({ iconKey: this.accAuthed ? this.accIconKey : this.accAvatarIcon, badgeSize: 34 })
                  }
                  .width(62)
                  .height(62)
                  .borderRadius(31)
                  .linearGradient({ angle: 135, colors: [['#1B3B44', 0.0], ['#132228', 1.0]] })
                  .border({ width: 1.5, color: '#5967E8F9' })
                }
              }
              .width(62)
              .height(62)

              Column({ space: 6 }) {
                Row({ space: 8 }) {
                  Text(this.accAuthed ? this.accName : (this.accName.length > 0 ? this.accName : '点击登录官方账号'))
                    .fontSize(20)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#F4FBFF')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .constraintSize({ maxWidth: 200 })
                  if (!this.accAuthed) {
                    Text('登录')
                      .fontSize(12)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#031114')
                      .backgroundColor('#67E8F9')
                      .borderRadius(12)
                      .padding({ left: 10, right: 10, top: 3, bottom: 3 })
                  }
                }
                Text(this.accAuthed ? this.accSubText : '未登录官方账号 · 登录后同步成长与片单')
                  .fontSize(12.5)
                  .fontColor(this.accAuthed ? '#67E8F9' : '#8FB4BB')
                  .maxLines(1)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Image($r('app.media.ic_right'))
                .width(18)
                .height(18)
                .fillColor('#6F939B')
            }
            .width('100%')
            .padding({ left: 4, right: 4 })
            .alignItems(VerticalAlign.Center)
            .onClick((): void => {
              if (this.accAuthed) {
                this.showAccountMenu = true;
              } else {
                this.openLogin();
              }
            })

            // ===== 成长进度卡（替换原 AI 找剧助手位置） =====
            Column() {
              GrowthCard({
                onOpenBenefits: (): void => { this.showBenefits = true; },
                onOpenLogin: (): void => { this.openLogin(); }
              })
            }
            .width('100%')
            .margin({ top: 14 })

            // ===== 红框区：只放「本地」和「片单」 =====
            Row() {
              Column({ space: 6 }) {
                Stack() {
                  Image($r('app.media.ic_download'))
                    .width(23)
                    .height(23)
                    .fillColor(Theme.ACCENT)
                }
                .width(46)
                .height(46)
                .borderRadius(14)
                .backgroundColor('#1B2E33')

                Text('本地')
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#F4FBFF')
                Text(this.localCount > 0 ? (this.localCount + ' 个视频') : '下载的影视')
                  .fontSize(11)
                  .fontColor('#8FB4BB')
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Center)
              .padding({ top: 16, bottom: 16 })
              .onClick((): void => { Router.pushSub('local'); })

              Divider()
                .vertical(true)
                .height(48)
                .color('#1EFFFFFF')

              Column({ space: 6 }) {
                Stack() {
                  Image($r('app.media.ic_fav'))
                    .width(22)
                    .height(22)
                    .fillColor('#F3C869')
                }
                .width(46)
                .height(46)
                .borderRadius(14)
                .backgroundColor('#26261B')

                Text('片单')
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#F4FBFF')
                Text(this.accAuthed && this.accPlaylistCount >= 0 ? (this.accPlaylistCount + ' 个片单') : '同步官方收藏')
                  .fontSize(11)
                  .fontColor('#8FB4BB')
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Center)
              .padding({ top: 16, bottom: 16 })
              .onClick((): void => { Router.pushSub('playlist'); })
            }
            .width('100%')
            .backgroundColor('#0E161A')
            .borderRadius(16)
            .margin({ top: 14 })

            // ===== 蓝框区：常用服务（扫一扫 / 分享 / 通知 / 会话历史） =====
            Column({ space: 14 }) {
              Row() {
                Text('常用服务')
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#F4FBFF')
                Blank()
                if (this.actionBusy) {
                  LoadingProgress().width(18).height(18).color(Theme.ACCENT)
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Row() {
                ForEach(SERVICES, (s: ServiceEntry) => {
                  this.serviceCell(s)
                }, (s: ServiceEntry): string => s.key)
              }
              .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding({ left: 14, right: 14, top: 14, bottom: 16 })
            .backgroundColor('#0E161A')
            .borderRadius(16)
            .margin({ top: 14 })

            // ===== 最近在看（参考华为视频「我的」页楼层，无则隐藏标题占位） =====
            if (this.historyTick >= 0 && Store.getHistory().length > 0) {
              Column({ space: 12 }) {
                Row() {
                  Text('最近在看').fontSize(15).fontWeight(FontWeight.Bold).fontColor('#F4FBFF').layoutWeight(1)
                  Text('清空')
                    .fontSize(12)
                    .fontColor('#7FA3AA')
                    .onClick((): void => { Store.clearHistory(); this.historyTick++; })
                }
                .width('100%')

                Grid() {
                  ForEach(Store.getHistory().slice(0, 6), (h: HistoryItem) => {
                    GridItem() {
                      PosterCard({
                        posterUrl: h.posterUrl,
                        title: h.title,
                        sub: '',
                        badge: '',
                        onTap: (): void => {
                          Router.pushDetail(h.id);
                        }
                      })
                    }
                  }, (h: HistoryItem): string => h.id)
                }
                .columnsTemplate(this.gridTpl())
                .columnsGap(10)
                .rowsGap(12)
                .width('100%')
              }
              .width('100%')
              .margin({ top: 20 })
            }

            // ===== 底部功能列表：设置 / 帮助和反馈 / 诊断日志 =====
            Column() {
              Row({ space: 12 }) {
                Image($r('app.media.ic_settings'))
                  .width(20).height(20).fillColor('#9CC4CC')
                Text('设置').fontSize(15).fontColor('#F4FBFF').layoutWeight(1)
                Image($r('app.media.ic_right')).width(16).height(16).fillColor('#6F939B')
              }
              .width('100%')
              .height(54)
              .padding({ left: 16, right: 16 })
              .onClick((): void => {
                AppStorage.setOrCreate<string>('settingsInnerView', 'main');
                AppStorage.setOrCreate<string>('subFromSettings', '0');
                Router.pushSub('settings');
              })

              Divider().color('#16FFFFFF').margin({ left: 48 })

              Row({ space: 12 }) {
                Image($r('app.media.ic_info'))
                  .width(20).height(20).fillColor('#9CC4CC')
                Text('帮助和反馈').fontSize(15).fontColor('#F4FBFF').layoutWeight(1)
                Image($r('app.media.ic_right')).width(16).height(16).fillColor('#6F939B')
              }
              .width('100%')
              .height(54)
              .padding({ left: 16, right: 16 })
              .onClick((): void => {
                this.onHelpFeedback();
              })

              Divider().color('#16FFFFFF').margin({ left: 48 })

              Row({ space: 12 }) {
                Image($r('app.media.ic_doc'))
                  .width(20).height(20).fillColor('#9CC4CC')
                Text('诊断日志').fontSize(15).fontColor('#F4FBFF').layoutWeight(1)
                Text('可导出').fontSize(11).fontColor('#67E8F9').margin({ right: 4 })
                Image($r('app.media.ic_right')).width(16).height(16).fillColor('#6F939B')
              }
              .width('100%')
              .height(54)
              .padding({ left: 16, right: 16 })
              .onClick((): void => { Router.pushSub('diag'); })
            }
            .width('100%')
            .backgroundColor('#0E161A')
            .borderRadius(16)
            .margin({ top: 20 })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 16, right: 16, top: this.topPad + 64, bottom: 126 })
        }
        .width('100%')
        .height('100%')
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .backgroundColor(Theme.BG)
        .onAreaChange((_o: Area, n: Area): void => {
          const w: number = Router.toVp(n.width);
          if (w > 100 && Math.abs(w - this.winW) > 2) {
            this.winW = w;
          }
        })
      }

      // ==================== 以下均为悬浮弹窗层 ====================

      // 登录/注册居中面板（避开底部悬浮 Tab 栏）
      if (this.showLogin) {
        Column() {
          Scroll() {
            Column() {
              this.loginPanel()
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: this.kbHeight > 8 ? this.topPad + 6 : 16, bottom: 16 })
          }
          .width('100%')
          .height(this.kbHeight > 8 ? ('calc(100% - ' + String(this.kbHeight) + 'vp)') : '100%')
          .align(this.kbHeight > 8 ? Alignment.Top : Alignment.Center)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.None)
        }
        .width('100%').height('100%')
        .backgroundColor('#8C000000')
        .backdropBlur(22)
        .zIndex(100)
      }

      // 等级权益弹窗
      if (this.showBenefits) {
        Column() {
          this.benefitsDialog()
        }
        .width('100%').height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#B3000000')
        .zIndex(100)
        .onClick((): void => { this.showBenefits = false; })
      }

      // 帮助和反馈：常驻弹窗（点遮罩或返回也不自动消失，仅点「确定」或「去导出日志」关闭）
      if (this.showFeedback) {
        Column() {
          Column({ space: 12 }) {
            Text('帮助和反馈')
              .fontSize(18).fontWeight(FontWeight.Bold).fontColor('#F4FBFF')
              .width('100%').textAlign(TextAlign.Center)
            Text('反馈邮箱已自动复制')
              .fontSize(14).fontWeight(FontWeight.Medium).fontColor('#67E8F9')
              .width('100%').textAlign(TextAlign.Center)
            Text(EMAIL)
              .fontSize(15).fontWeight(FontWeight.Bold).fontColor('#F4FBFF')
              .textAlign(TextAlign.Center)
              .padding(12).width('100%')
              .backgroundColor('#162327').borderRadius(12)
            Text('请发邮件至上方邮箱，并在邮件附件中附上「诊断日志」，以便我们快速定位问题。')
              .fontSize(13)
              .fontColor('#BCDCE2')
              .lineHeight(20)
              .width('100%')
              .textAlign(TextAlign.Center)
            Text('本提示将一直保留，点击「确定」后关闭。')
              .fontSize(11).fontColor('#7FA3AA').width('100%').textAlign(TextAlign.Center)

            Row({ space: 12 }) {
              Button('去导出日志')
                .fontSize(14)
                .fontColor('#67E8F9')
                .backgroundColor('#183136')
                .borderRadius(22)
                .height(44)
                .layoutWeight(1)
                .onClick((): void => {
                  this.showFeedback = false;
                  Router.pushSub('diag');
                })
              Button('确定')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor('#031114')
                .backgroundColor('#67E8F9')
                .borderRadius(22)
                .height(44)
                .layoutWeight(1)
                .onClick((): void => {
                  this.showFeedback = false;
                })
            }
            .width('100%')
            .margin({ top: 6 })
          }
          .width('88%')
          .constraintSize({ maxWidth: 350 })
          .padding(22)
          .backgroundColor('#0E181C')
          .borderRadius(22)
          .border({ width: 1, color: '#3367E8F9' })
        }
        .width('100%').height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#C4000000')
        .zIndex(105)
      }

      // 扫码授权确认弹窗
      if (this.showQrAuth) {
        Column() {
          Column({ space: 14 }) {
            Text('扫码登录确认').fontSize(18).fontWeight(FontWeight.Bold).fontColor('#F4FBFF').width('100%').textAlign(TextAlign.Center)
            Text('有设备正在请求登录你的官方账号')
              .fontSize(13).fontColor('#B4D8DE').width('100%').textAlign(TextAlign.Center)
            Column({ space: 6 }) {
              Text('登录目标').fontSize(12).fontColor('#7FA3AA')
              Text('登录' + this.qrClientLabel).fontSize(16).fontWeight(FontWeight.Bold).fontColor(Theme.ACCENT)
            }
            .width('100%').padding(14).backgroundColor('#162327').borderRadius(12)
            Text('请确认是你本人正在登录该设备，避免账号被盗用。')
              .fontSize(11).fontColor('#8FB4BB').width('100%').textAlign(TextAlign.Center)

            Row({ space: 12 }) {
              Button('拒绝')
                .fontSize(15).fontColor('#F4FBFF').backgroundColor('#252F34').borderRadius(22).height(44).layoutWeight(1)
                .enabled(!this.qrAuthLoading)
                .onClick((): void => { this.confirmQr('deny'); })
              Button(this.qrAuthLoading ? '处理中…' : '确认登录')
                .fontSize(15).fontWeight(FontWeight.Bold).fontColor('#031114').backgroundColor('#67E8F9').borderRadius(22).height(44).layoutWeight(1)
                .enabled(!this.qrAuthLoading)
                .onClick((): void => { this.confirmQr('approve'); })
            }
            .width('100%')
          }
          .width('88%')
          .constraintSize({ maxWidth: 350 })
          .padding(22)
          .backgroundColor('#0E181C')
          .borderRadius(22)
          .border({ width: 1, color: '#3367E8F9' })
        }
        .width('100%').height('100%').justifyContent(FlexAlign.Center).backgroundColor('#B3000000').zIndex(102)
      }

      // 扫一扫兜底输入弹窗（相机扫码取消/模拟器无摄像头时，可粘贴二维码文本体验官方扫码登录）
      if (this.showScanInput) {
        Column() {
          Column({ space: 12 }) {
            Row() {
              Text('扫一扫 / 扫码登录').fontSize(17).fontWeight(FontWeight.Bold).fontColor('#F4FBFF').layoutWeight(1)
              Text('×').fontSize(22).fontColor('#94B8C0').width(28).height(28).textAlign(TextAlign.Center)
                .onClick((): void => { this.showScanInput = false; })
            }
            .width('100%')
            Text('未获取到摄像头扫码结果，你也可以直接粘贴网页/电脑端登录二维码中的文本（如 aimovie:login:v1:…）进行授权。')
              .fontSize(12).fontColor('#9CC4CC').width('100%').lineHeight(18)
            TextArea({ placeholder: '粘贴二维码内容或链接', text: this.manualQrText })
              .width('100%').height(96).fontSize(13).fontColor('#F4FBFF').placeholderColor('#6E8E96')
              .backgroundColor('#152428').borderRadius(12).padding(12)
              .onChange((v: string): void => { this.manualQrText = v; })
            Button('识别并验证')
              .width('100%').height(44).fontSize(15).fontWeight(FontWeight.Bold).fontColor('#031114').backgroundColor('#67E8F9').borderRadius(22)
              .onClick((): void => {
                const t: string = this.manualQrText.trim();
                if (t.length === 0) {
                  this.toast('请先输入二维码内容');
                  return;
                }
                this.showScanInput = false;
                this.handleQrText(t);
              })
          }
          .width('88%')
          .constraintSize({ maxWidth: 350 })
          .padding(20)
          .backgroundColor('#0E181C')
          .borderRadius(22)
          .border({ width: 1, color: '#3367E8F9' })
        }
        .width('100%').height('100%').justifyContent(FlexAlign.Center).backgroundColor('#B3000000').zIndex(101)
        .onClick((): void => { this.showScanInput = false; })
      }

      // 扫码结果展示弹窗
      if (this.showScanResult) {
        Column() {
          Column({ space: 12 }) {
            Text('扫一扫结果').fontSize(17).fontWeight(FontWeight.Bold).fontColor('#F4FBFF').width('100%')
            Text(this.scanResultText)
              .fontSize(13).fontColor('#D5E6EA').width('100%').lineHeight(20).padding(12)
              .backgroundColor('#152428').borderRadius(10)
              .copyOption(CopyOptions.LocalDevice)
            Row({ space: 10 }) {
              Button('复制内容')
                .fontSize(14).fontColor('#67E8F9').backgroundColor('#183136').borderRadius(22).height(42).layoutWeight(1)
                .onClick((): void => { this.copyText(this.scanResultText, '已复制扫码内容'); })
              Button('确定')
                .fontSize(14).fontWeight(FontWeight.Bold).fontColor('#031114').backgroundColor('#67E8F9').borderRadius(22).height(42).layoutWeight(1)
                .onClick((): void => { this.showScanResult = false; })
            }
            .width('100%')
          }
          .width('88%')
          .constraintSize({ maxWidth: 350 })
          .padding(20)
          .backgroundColor('#0E181C')
          .borderRadius(22)
          .border({ width: 1, color: '#3367E8F9' })
        }
        .width('100%').height('100%').justifyContent(FlexAlign.Center).backgroundColor('#B3000000').zIndex(103)
        .onClick((): void => { this.showScanResult = false; })
      }

      // 已登录账号菜单弹窗
      if (this.showAccountMenu) {
        Column() {
          Column({ space: 12 }) {
            Text(this.accName).fontSize(18).fontWeight(FontWeight.Bold).fontColor('#F4FBFF').width('100%')
            Text(this.accSubText).fontSize(12).fontColor(Theme.ACCENT).width('100%')
            Button('同步官方账号数据')
              .width('100%').height(44).fontSize(14).fontColor('#67E8F9').backgroundColor('#183136').borderRadius(22)
              .onClick((): void => {
                this.showAccountMenu = false;
                AccountApi.refreshAll();
                this.toast('正在同步最新账号数据');
              })
            Button('退出登录')
              .width('100%').height(44).fontSize(14).fontColor('#FF7A7A').backgroundColor('#2A181C').borderRadius(22)
              .onClick((): void => {
                this.showAccountMenu = false;
                AccountApi.logout().then((): void => {
                  this.toast('已退出官方账号');
                });
              })
            Button('取消')
              .width('100%').height(42).fontSize(14).fontColor('#94B8C0').backgroundColor('#162227').borderRadius(22)
              .onClick((): void => { this.showAccountMenu = false; })
          }
          .width('88%')
          .constraintSize({ maxWidth: 350 })
          .padding(20)
          .backgroundColor('#0E181C')
          .borderRadius(22)
          .border({ width: 1, color: '#3367E8F9' })
        }
        .width('100%').height('100%').justifyContent(FlexAlign.Center).backgroundColor('#B3000000').zIndex(100)
        .onClick((): void => { this.showAccountMenu = false; })
      }

      // 完整设置页已改为独立子页路由 profileSub -> settings（见 SettingsSubViews.ets）
    }
    .width('100%')
    .height('100%')
  }
}
