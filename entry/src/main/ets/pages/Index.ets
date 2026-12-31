// 应用主页：官方系统沉浸光感悬浮底部 Tabs（Tabs.barFloatingStyle + uiMaterial 材质）
// 4 个原生 Tab（首页 / AI搜剧 / 短剧 / 我的）+ 原生叠加子页（详情一体式原生播放器）。
import { uiMaterial, display, KeyboardAvoidMode } from '@kit.ArkUI';
import { Theme } from '../common/Theme';
import { Router } from '../common/Router';
import { GlassMat } from '../common/HdsGlass';
import { HomeView } from '../views/HomeView';
import { DiscoverView } from '../views/DiscoverView';
import { ShortDramaView } from '../views/ShortDramaView';
import { ShortDramaWatchView } from '../views/ShortDramaWatchView';
import { ProfileView } from '../views/ProfileView';
import { DetailView } from '../views/DetailView';
import { CatalogView } from '../views/CatalogView';
import { RankDetailView } from '../views/RankDetailView';
import { ProfileSubHost } from '../views/ProfileSubHost';
import { InviteShareDialog } from '../components/ShareDialogs';

@Entry
@Component
export struct Index {
  @StorageLink('tabIndex') @Watch('onTabIdxWatch') tabIdx: number = 0;
  @StorageLink('loginPanelOpen') @Watch('onLoginPanelWatch') loginPanelOpen: boolean = false;
  @StorageLink('navRoute') @Watch('onNavRouteWatch') navRoute: string = '';
  @StorageLink('topPad') topPad: number = 36;
  @StorageLink('detailBgScale') detailBgScale: number = 1;
  @StorageLink('globalInviteShare') globalInviteShare: boolean = false;
  @StorageLink('bottomPad') bottomPad: number = 20;
  @StorageProp('kbHeight') kbHeight: number = 0;
  @State immersive: boolean = false;
  @State subHostAlive: boolean = false;
  @State subHostX: number = 0;
  @State subTabsX: number = 0;
  @State subTabsDim: number = 0;
  @State rankHostAlive: boolean = false;
  @State catalogHostAlive: boolean = false;
  private subScreenW: number = 392;
  private subAnimSeq: number = 0;

  aboutToAppear(): void {
    // 仅在 AI 搜剧主页面把软键盘避让切为压缩布局（RESIZE）：输入面板整卡（含快速/智能/发送行）随页面缩到键盘上方；
    // 其它页面/叠加子页保持系统默认 OFFSET，避免详情评论面板等用固定屏高定位的面板被压缩后溢出。
    this.applyKbAvoidMode();
    try {
      this.immersive = uiMaterial.isImmersiveMaterialSupported();
    } catch (e) {
      this.immersive = false;
    }
    try {
      const disp = display.getDefaultDisplaySync();
      this.subScreenW = disp.width / disp.densityPixels;
    } catch (e) {
      this.subScreenW = 392;
    }
    if (this.navRoute === 'profileSub') {
      this.subHostAlive = true;
      this.subHostX = 0;
      this.subTabsX = -this.subScreenW * 0.26;
      this.subTabsDim = 0.42;
    }
  }

  onTabIdxWatch(): void {
    this.applyKbAvoidMode();
  }

  onLoginPanelWatch(): void {
    this.applyKbAvoidMode();
  }

  private applyKbAvoidMode(): void {
    const aiMain: boolean = this.tabIdx === 1 && (this.navRoute === '' || this.navRoute === undefined);
    // 「我的」页登录浮层：关闭系统整页 OFFSET，由 ProfileView 按 kbHeight 手动把面板抬到键盘上方
    const profileLogin: boolean = this.tabIdx === 3 && this.loginPanelOpen && (this.navRoute === '' || this.navRoute === undefined);
    try {
      this.getUIContext().setKeyboardAvoidMode(aiMain ? KeyboardAvoidMode.RESIZE : (profileLogin ? KeyboardAvoidMode.NONE : KeyboardAvoidMode.OFFSET));
    } catch (e) {
      // 旧版本或模拟器不支持时忽略
    }
  }

  // 鸿蒙设置风格外层转场：进入子页容器右滑入、底层主界面左视差偏移并暗化；退出反向滑回
  private onNavRouteWatch(): void {
    this.applyKbAvoidMode();
    const w: number = this.subScreenW;
    const r: string = this.navRoute;
    // 排行榜详情：进入时挂载；从榜单点影片进详情时保留底层实例，返回榜单原位原状态；其它返回则卸载
    if (r === 'rankDetail') {
      this.rankHostAlive = true;
    } else if (!(r === 'detail' && this.rankHostAlive)) {
      this.rankHostAlive = false;
    }
    // 分类片库：进入时挂载；从片库点海报进详情时保留底层片库实例作为转场背景（不闪回首页），返回原位；其它返回则卸载
    if (r === 'catalog') {
      this.catalogHostAlive = true;
    } else if (!(r === 'detail' && this.catalogHostAlive)) {
      this.catalogHostAlive = false;
    }
    if (r === 'profileSub') {
      if (!this.subHostAlive) {
        this.subAnimSeq++;
        const seq: number = this.subAnimSeq;
        this.subHostAlive = true;
        this.subHostX = w;
        this.subTabsX = 0;
        this.subTabsDim = 0;
        setTimeout((): void => {
          if (seq !== this.subAnimSeq) {
            return;
          }
          animateTo({ duration: 400, curve: Curve.Friction }, (): void => {
            this.subHostX = 0;
            this.subTabsX = -w * 0.26;
            this.subTabsDim = 0.42;
          });
        }, 50);
      } else {
        // 从详情/分类页返回子页时确保已归位
        this.subAnimSeq++;
        this.subHostX = 0;
        this.subTabsX = -w * 0.26;
        this.subTabsDim = 0.42;
      }
    } else if (this.subHostAlive && r !== 'detail' && r !== 'catalog' && r !== 'player') {
      // 退出整个子页容器（详情/分类叠加时保留底层子页原实例不滑走）
      this.subAnimSeq++;
      const seq: number = this.subAnimSeq;
      animateTo({ duration: 380, curve: Curve.Friction }, (): void => {
        this.subHostX = w;
        this.subTabsX = 0;
        this.subTabsDim = 0;
      });
      setTimeout((): void => {
        if (seq !== this.subAnimSeq) {
          return;
        }
        this.subHostAlive = false;
        this.subHostX = 0;
        this.subTabsX = 0;
        this.subTabsDim = 0;
      }, 400);
    }
  }

  // 系统返回键 / 返回手势：播放器全屏时先退全屏，其次关闭叠加子页
  onBackPress(): boolean {
    if (Router.detailBackHandler !== null) {
      const h: () => void = Router.detailBackHandler as () => void;
      h();
      return true;
    }
    return Router.back();
  }

  private tabColor(i: number): string {
    return this.tabIdx === i ? Theme.ACCENT : '#E6F4FBFF';
  }

  private floatingStyle(): FloatingTabBarStyle {
    if (this.immersive) {
      const mat: uiMaterial.ImmersiveMaterial | undefined = GlassMat.tabBar();
      if (mat !== undefined) {
        return {
          barSideMargin: 22,
          barBottomMargin: 20,
          maskColor: '#80000000',
          maskHeight: 96,
          systemMaterial: mat
        } as FloatingTabBarStyle;
      }
    }
    return {
      barSideMargin: 22,
      barBottomMargin: 20
    } as FloatingTabBarStyle;
  }

  @Builder
  tabBarItem(label: string, icon: Resource, i: number) {
    Column({ space: 3 }) {
      Image(icon)
        .width(22)
        .height(22)
        .objectFit(ImageFit.Contain)
        .fillColor(this.tabColor(i))
        .scale({ x: this.tabIdx === i ? 1.08 : 1, y: this.tabIdx === i ? 1.08 : 1 })
        .animation({ duration: 240, curve: Curve.Friction })
      Text(label)
        .fontSize(10)
        .fontWeight(this.tabIdx === i ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.tabColor(i))
    }
    .width('100%')
    .height(56)
    .justifyContent(FlexAlign.Center)
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Tabs({ barPosition: BarPosition.End, index: this.tabIdx }) {
        TabContent() {
          HomeView()
        }
        .tabBar(this.tabBarItem('首页', $r('app.media.ic_home'), 0))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])

        TabContent() {
          DiscoverView()
        }
        .tabBar(this.tabBarItem('AI搜剧', $r('app.media.ic_ai'), 1))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])

        TabContent() {
          ShortDramaView({ active: this.tabIdx === 2 })
        }
        .tabBar(this.tabBarItem('短剧', $r('app.media.ic_drama'), 2))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])

        TabContent() {
          ProfileView()
        }
        .tabBar(this.tabBarItem('我的', $r('app.media.ic_me'), 3))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      }
      .barMode(BarMode.Fixed)
      .barHeight(this.kbHeight > 8 ? 0 : 56)
      .barOverlap(true)
      .vertical(false)
      .scrollable(false)
      .barFloatingStyle(this.floatingStyle())
      .barBackgroundColor('#00000000')
      .barBackgroundBlurStyle(BlurStyle.NONE)
      .onChange((index: number): void => {
        this.tabIdx = index;
      })
      .width('100%')
      .height('100%')
      .backgroundColor(Theme.BG)
      .translate({ x: this.subTabsX })
      .scale({ x: this.detailBgScale, y: this.detailBgScale })

      // ===== 子页推入期间底层主界面暗化遮罩 =====
      if (this.subHostAlive) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#000000')
          .opacity(this.subTabsDim)
          .hitTestBehavior(HitTestMode.None)
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
          .zIndex(41)
      }

      // ===== 叠加子页：原生分类片库筛选页（海报点击同样支持卡片伸缩；进详情时保留实例作背景） =====
      if (this.catalogHostAlive) {
        CatalogView()
          .width('100%')
          .height('100%')
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
          .scale({ x: this.detailBgScale, y: this.detailBgScale })
          .zIndex(40)
      }

      // ===== 「我的」功能子页（本地/片单/通知/会话历史/诊断日志），zIndex 低于详情页 =====
      if (this.subHostAlive) {
        ProfileSubHost()
          .width('100%')
          .height('100%')
          .backgroundColor(Theme.BG)
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
          .translate({ x: this.subHostX })
          .scale({ x: this.detailBgScale, y: this.detailBgScale })
          .shadow({ radius: 28, color: '#88000000', offsetX: -10, offsetY: 0 })
          .zIndex(42)
      }

      // ===== 叠加子页：排行榜详情页（榜单分类 + 左侧题材栏 + 排行列表） =====
      if (this.rankHostAlive) {
        RankDetailView()
          .width('100%')
          .height('100%')
          .backgroundColor('#00000000')
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
          .scale({ x: this.detailBgScale, y: this.detailBgScale })
          .zIndex(40)
      }

      // ===== 叠加子页：详情 + 顶部内嵌原生播放器一体页（纯原生） =====
      if (this.navRoute === 'detail') {
        DetailView()
          .width('100%')
          .height('100%')
          .backgroundColor('#00000000')
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
          .zIndex(45)
      }
      // ===== 叠加子页：短剧正式观看界面（图1式沉浸观看，覆盖底部 Tab） =====
      if (this.navRoute === 'sdwatch') {
        ShortDramaWatchView()
          .width('100%')
          .height('100%')
          .backgroundColor('#000000')
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
          .zIndex(46)
      }

      // ===== 全局「分享搜剧影视」模态弹层：挂在根 Stack 顶层，完整盖住底部悬浮 Tab 栏 =====
      if (this.globalInviteShare) {
        InviteShareDialog({
          onClose: (): void => { AppStorage.setOrCreate('globalInviteShare', false); },
          onOpenDiscover: (): void => {
            AppStorage.setOrCreate('playlistWantTab', 'explore');
            Router.pushSub('playlist');
          },
          onOpenCodeInput: (): void => {
            AppStorage.setOrCreate('playlistWantOpenCode', Date.now());
            Router.pushSub('playlist');
          },
          onGoLogin: (): void => {
            AppStorage.setOrCreate('globalInviteShare', false);
            AppStorage.setOrCreate('tabIndex', 3);
            AppStorage.setOrCreate('requestProfileLogin', Date.now());
          }
        })
          .zIndex(300)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.BG)
  }
}
