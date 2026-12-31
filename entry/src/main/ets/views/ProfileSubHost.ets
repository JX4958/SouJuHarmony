// 「我的」功能子页容器：固定双槽位页面栈 + 鸿蒙官方设置风格推入/返回转场。
// 转场效果（对照参考视频）：推入时新页从屏幕右侧滑入并淡入，旧页向左视差偏移并渐暗；返回时旧页向右滑出，目标页从左侧归位、暗化褪去。
// 两个槽位容器在 Stack 中位置固定不变，转场中原当前页实例原地保留（滚动位置与状态不丢、不重复触发 aboutToAppear）；
// 动画结束后活跃页始终是原实例，无替换重建、无闪烁。
// 每个页面单元自带官方 HdsGlassScaffold（GRADIENT_BLUR 渐变模糊沉浸页头 + GlassCircleBtn 光感返回圆钮）。
import { display } from '@kit.ArkUI';
import { Theme } from '../common/Theme';
import { Router } from '../common/Router';
import { HdsGlassScaffold } from '../common/HdsGlass';
import { LocalSubView, PlaylistSubView, NoticeSubView, SessionsSubView, DiagSubView } from './ProfileSubViews';
import { SettingsPanelHost } from './SettingsSubViews';

interface PageSnap {
  id: string;
  route: string;
  inner: string;
  title: string;
}

@Component
export struct ProfileSubHost {
  @StorageLink('subPageRoute') @Watch('scheduleSync') route: string = 'local';
  @StorageLink('topPad') topPad: number = 36;
  @StorageLink('subBackTick') @Watch('onSubBack') subBackTick: number = 0;
  @StorageLink('settingsInnerView') @Watch('scheduleSync') settingsInnerView: string = 'main';
  @StorageLink('subPageArg') @Watch('scheduleSync') subArg: string = '';

  // 槽位 A / 槽位 B：位置固定，不参与条件挂载切换，杜绝 ArkUI 因 if 插拔移动子节点导致组件重建
  @State hasA: boolean = true;
  @State itemA: PageSnap = { id: '', route: '', inner: '', title: '' };
  @State xA: number = 0;
  @State zA: number = 1;

  @State hasB: boolean = false;
  @State itemB: PageSnap = { id: '', route: '', inner: '', title: '' };
  @State xB: number = 0;
  @State zB: number = 1;

  @State dimAlpha: number = 0;
  @State transiting: boolean = false;

  private activeSlot: number = 0; // 0 = A, 1 = B
  private navStack: string[] = [];
  private screenW: number = 392;
  private animSeq: number = 0;
  private syncSeq: number = 0;

  aboutToAppear(): void {
    try {
      const disp = display.getDefaultDisplaySync();
      this.screenW = disp.width / disp.densityPixels;
    } catch (e) {
      this.screenW = 392;
    }
    const cur: PageSnap = this.snapOf(this.route, this.settingsInnerView);
    this.activeSlot = 0;
    this.itemA = cur;
    this.hasA = true;
    this.xA = 0;
    this.zA = 1;
    this.hasB = false;
    this.xB = 0;
    this.zB = 1;
    this.dimAlpha = 0;
    this.transiting = false;
    this.navStack = [cur.id];
  }

  private snapOf(route: string, inner: string): PageSnap {
    const effInner: string = route === 'settings' ? (inner.length > 0 ? inner : 'main') : 'main';
    const id: string = route + '|' + effInner;
    let title: string = '我的';
    if (route === 'local') {
      title = '本地';
    } else if (route === 'playlist') {
      title = '片单';
    } else if (route === 'notice') {
      title = '通知';
    } else if (route === 'sessions') {
      title = '会话历史';
    } else if (route === 'diag') {
      title = '诊断日志';
    } else if (route === 'settings') {
      if (effInner === 'profile') {
        title = '个人资料';
      } else if (effInner === 'security') {
        title = '账号安全';
      } else if (effInner === 'content') {
        title = '青少年与内容显示';
      } else if (effInner === 'update') {
        title = '关于搜剧影视';
      } else {
        title = '设置';
      }
    }
    return { id: id, route: route, inner: effInner, title: title };
  }

  private curItem(): PageSnap {
    return this.activeSlot === 0 ? this.itemA : this.itemB;
  }

  private scheduleSync(): void {
    this.syncSeq++;
    const seq: number = this.syncSeq;
    setTimeout((): void => {
      if (seq !== this.syncSeq) {
        return;
      }
      this.doSync();
    }, 0);
  }

  private doSync(): void {
    const next: PageSnap = this.snapOf(this.route, this.settingsInnerView);
    if (next.id === this.curItem().id) {
      return;
    }
    const idx: number = this.navStack.indexOf(next.id);
    if (idx >= 0 && idx < this.navStack.length - 1) {
      this.navStack = this.navStack.slice(0, idx + 1);
      this.startPop(next);
    } else {
      this.navStack.push(next.id);
      this.startPush(next);
    }
  }

  private setSlotHas(slot: number, val: boolean): void {
    if (slot === 0) {
      this.hasA = val;
    } else {
      this.hasB = val;
    }
  }

  private setSlotItem(slot: number, v: PageSnap): void {
    if (slot === 0) {
      this.itemA = v;
    } else {
      this.itemB = v;
    }
  }

  private setSlotX(slot: number, v: number): void {
    if (slot === 0) {
      this.xA = v;
    } else {
      this.xB = v;
    }
  }

  private setSlotZ(slot: number, v: number): void {
    if (slot === 0) {
      this.zA = v;
    } else {
      this.zB = v;
    }
  }

  private startPush(next: PageSnap): void {
    this.animSeq++;
    const seq: number = this.animSeq;
    const oldSlot: number = this.activeSlot;
    const newSlot: number = 1 - oldSlot;
    const w: number = this.screenW;

    // 新页放入另一槽位并设为顶层（旧当前页槽位保持原实例不动，仅做视差偏移）
    this.setSlotItem(newSlot, next);
    this.setSlotHas(newSlot, true);
    this.setSlotX(newSlot, w);
    this.setSlotZ(newSlot, 3);
    this.setSlotZ(oldSlot, 1);
    this.dimAlpha = 0;
    this.transiting = true;
    this.activeSlot = newSlot;

    setTimeout((): void => {
      if (seq !== this.animSeq) {
        return;
      }
      animateTo({ duration: 380, curve: Curve.Friction }, (): void => {
        this.setSlotX(newSlot, 0);
        this.setSlotX(oldSlot, -w * 0.26);
        this.dimAlpha = 0.42;
      });
    }, 50);

    setTimeout((): void => {
      if (seq !== this.animSeq) {
        return;
      }
      // 动画完成后移除已退到左下层的旧槽位；新活跃槽位实例保持不动
      this.setSlotHas(oldSlot, false);
      this.setSlotX(oldSlot, 0);
      this.setSlotZ(oldSlot, 1);
      this.setSlotZ(newSlot, 1);
      this.setSlotX(newSlot, 0);
      this.dimAlpha = 0;
      this.transiting = false;
    }, 445);
  }

  private startPop(next: PageSnap): void {
    this.animSeq++;
    const seq: number = this.animSeq;
    const oldSlot: number = this.activeSlot; // 正在展示的当前页：放在顶层向右滑出
    const newSlot: number = 1 - oldSlot;     // 目标页：放在底层从左侧归位
    const w: number = this.screenW;

    this.setSlotItem(newSlot, next);
    this.setSlotHas(newSlot, true);
    this.setSlotX(newSlot, -w * 0.26);
    this.setSlotZ(newSlot, 1);
    this.setSlotZ(oldSlot, 3);
    this.dimAlpha = 0.42;
    this.transiting = true;

    setTimeout((): void => {
      if (seq !== this.animSeq) {
        return;
      }
      animateTo({ duration: 360, curve: Curve.Friction }, (): void => {
        this.setSlotX(oldSlot, w);
        this.setSlotX(newSlot, 0);
        this.dimAlpha = 0;
      });
    }, 50);

    setTimeout((): void => {
      if (seq !== this.animSeq) {
        return;
      }
      // 清掉滑出屏幕的旧槽位；目标槽位原实例直接晋升为活跃页（零重建、零闪烁）
      this.setSlotHas(oldSlot, false);
      this.setSlotX(oldSlot, 0);
      this.setSlotZ(oldSlot, 1);
      this.setSlotX(newSlot, 0);
      this.setSlotZ(newSlot, 1);
      this.activeSlot = newSlot;
      this.dimAlpha = 0;
      this.transiting = false;
    }, 425);
  }

  aboutToDisappear(): void {
    // 整个「我的」子页容器退出（回到个人主页/切换 Tab）时，清掉设置的滚动记忆，下次重新进入设置从顶部开始
    AppStorage.setOrCreate<boolean>('settingsRestoreScroll', false);
    AppStorage.setOrCreate<number>('settingsScrollY', 0);
  }

  private onSubBack(): void {
    const vs: string = AppStorage.get<string>('subViewState') ?? '';
    if (this.route === 'playlist' && vs === 'detail') {
      AppStorage.setOrCreate<string>('subViewState', 'list');
      return;
    }
    if (this.route === 'settings' && this.settingsInnerView !== 'main') {
      AppStorage.setOrCreate<string>('settingsInnerView', 'main');
      return;
    }
    if ((this.route === 'local' || this.route === 'playlist') &&
      (AppStorage.get<string>('subFromSettings') ?? '0') === '1') {
      AppStorage.setOrCreate<string>('subFromSettings', '0');
      AppStorage.setOrCreate<string>('settingsInnerView', 'main');
      // 从设置进入的子页返回到设置：允许恢复设置页之前的滚动位置
      AppStorage.setOrCreate<boolean>('settingsRestoreScroll', true);
      AppStorage.setOrCreate<string>('subPageRoute', 'settings');
      return;
    }
    AppStorage.setOrCreate<string>('settingsInnerView', 'main');
    AppStorage.setOrCreate<string>('subFromSettings', '0');
    AppStorage.setOrCreate<boolean>('settingsRestoreScroll', false);
    AppStorage.setOrCreate<number>('settingsScrollY', 0);
    Router.backImmediate();
  }

  @Builder
  private pageBody(item: PageSnap) {
    Column() {
      if (item.route === 'local') {
        LocalSubView()
      } else if (item.route === 'playlist') {
        PlaylistSubView()
      } else if (item.route === 'notice') {
        NoticeSubView()
      } else if (item.route === 'sessions') {
        SessionsSubView()
      } else if (item.route === 'diag') {
        DiagSubView()
      } else {
        SettingsPanelHost({ view: item.inner })
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private pageCell(item: PageSnap) {
    HdsGlassScaffold({
      title: item.title,
      titleSize: 24,
      showBack: true,
      rightKind: 'none',
      bgColor: Theme.BG,
      headerBg: '#00000000',
      headerKind: 'default',
      headerBlurRatio: 1,
      onBack: (): void => {
        this.onSubBack();
      }
    }) {
      this.pageBody(item)
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 槽位 A（固定第 0 个子节点）
      Column() {
        if (this.hasA) {
          this.pageCell(this.itemA)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.hasA ? Theme.BG : Color.Transparent)
      .hitTestBehavior(this.hasA ? HitTestMode.Default : HitTestMode.None)
      .clip(true)
      .translate({ x: this.xA })
      .shadow(this.transiting ? { radius: 30, color: '#B3000000', offsetX: -12, offsetY: 0 } : { radius: 0, color: Color.Transparent })
      .zIndex(this.zA)

      // 槽位 B（固定第 1 个子节点）
      Column() {
        if (this.hasB) {
          this.pageCell(this.itemB)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.hasB ? Theme.BG : Color.Transparent)
      .hitTestBehavior(this.hasB ? HitTestMode.Default : HitTestMode.None)
      .clip(true)
      .translate({ x: this.xB })
      .shadow(this.transiting ? { radius: 30, color: '#B3000000', offsetX: -12, offsetY: 0 } : { radius: 0, color: Color.Transparent })
      .zIndex(this.zB)

      // 底层暗化遮罩（zIndex 恒定在 2，夹在底层页 z=1 与顶层页 z=3 之间；静止时 opacity=0 且不拦截）
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000')
        .opacity(this.dimAlpha)
        .hitTestBehavior(HitTestMode.None)
        .zIndex(2)

      // 转场期间拦截触摸防穿透
      if (this.transiting) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(Color.Transparent)
          .hitTestBehavior(HitTestMode.Block)
          .zIndex(10)
      }
    }
    .width('100%')
    .height('100%')
    .clip(true)
  }
}
