// 原生视频播放组件：基于官方 @ohos.multimedia.media AVPlayer + XComponent(SURFACE) 渲染。
// 严格遵循官方状态机顺序：
//   idle --(设置 url)--> initialized --(在 initialized 中设置 surfaceId 后 prepare())--> prepared --(play())--> playing
// 注意：surfaceId 只能在 initialized 状态设置（idle 下设置会报 5400102），loop/speed/volume 在 prepared 设置最稳妥。
import { media } from '@kit.MediaKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { ScreenKeepOn } from '../common/ScreenKeepOn';

export function speedToEnum(mult: number): media.PlaybackSpeed {
  if (mult <= 0.6) {
    return media.PlaybackSpeed.SPEED_FORWARD_0_50_X;
  }
  if (mult < 1) {
    return media.PlaybackSpeed.SPEED_FORWARD_0_75_X;
  }
  if (mult >= 1.15 && mult < 1.4) {
    return media.PlaybackSpeed.SPEED_FORWARD_1_25_X;
  }
  if (mult >= 1.4 && mult < 1.65) {
    return media.PlaybackSpeed.SPEED_FORWARD_1_50_X;
  }
  if (mult >= 1.65 && mult < 1.9) {
    return media.PlaybackSpeed.SPEED_FORWARD_1_75_X;
  }
  if (mult >= 2.5) {
    return media.PlaybackSpeed.SPEED_FORWARD_3_00_X;
  }
  if (mult >= 1.9) {
    return media.PlaybackSpeed.SPEED_FORWARD_2_00_X;
  }
  return media.PlaybackSpeed.SPEED_FORWARD_1_00_X;
}

@Component
export struct AvPlayerSurface {
  @Prop @Watch('onSrcOrPlayChange') srcUrl: string = '';
  @Prop @Watch('onSrcOrPlayChange') playing: boolean = false;
  @Prop @Watch('onMutedChange') muted: boolean = false;
  @Prop @Watch('onVolumeChange') volume: number = 1;
  @Prop loop: boolean = false;
  @Prop @Watch('onFillModeChange') fillCrop: boolean = false;
  @Prop @Watch('onFillModeChange') stretch: boolean = false;
  @Prop @Watch('onSpeedMultChange') speedMult: number = 1;
  @Prop @Watch('onSeekCmdChange') seekCmd: string = '';

  onProgress: (curMs: number, durMs: number) => void = (): void => {};
  onCompleted: () => void = (): void => {};
  onError: (code: number, msg: string) => void = (): void => {};
  onStateText: (state: string) => void = (): void => {};

  private xcId: string = 'avp_' + Math.floor(Math.random() * 100000000);
  private xcController: XComponentController = new XComponentController();
  private player: media.AVPlayer | null = null;
  private surfaceId: string = '';
  private loadedUrl: string = '';
  private loadSeq: number = 0;
  private disposed: boolean = false;
  private keepOn: boolean = false;
  private preparing: boolean = false;
  private localFd: number = -1;
  private videoW: number = 0;
  private videoH: number = 0;
  private boxW: number = 0;
  private boxH: number = 0;
  @State private xcW: number = 0;
  @State private xcH: number = 0;
  @State private stretchScaleX: number = 1;
  @State private stretchScaleY: number = 1;

  private onFillModeChange(): void {
    const p: media.AVPlayer | null = this.player;
    if (p !== null) {
      this.reapplyScale(p);
    }
    this.updateXcSize();
  }

  aboutToAppear(): void {
    this.disposed = false;
    this.ensurePlayer();
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.setKeepScreenOn(false);
    this.loadSeq++;
    this.preparing = false;
    this.closeLocalFd();
    const p: media.AVPlayer | null = this.player;
    this.player = null;
    if (p !== null) {
      try {
        p.release();
      } catch (e) {
        // 忽略释放异常
      }
    }
  }

  private setKeepScreenOn(on: boolean): void {
    if (this.keepOn === on) {
      return;
    }
    this.keepOn = on;
    if (on) {
      ScreenKeepOn.acquire(this.xcId);
    } else {
      ScreenKeepOn.release(this.xcId);
    }
  }

  private closeLocalFd(): void {
    if (this.localFd >= 0) {
      try {
        fileIo.closeSync(this.localFd);
      } catch (e) {
        // 忽略
      }
      this.localFd = -1;
    }
  }

  private ensurePlayer(): void {
    if (this.player !== null || this.disposed) {
      return;
    }
    media.createAVPlayer().then((p: media.AVPlayer) => {
      if (this.disposed) {
        try {
          p.release();
        } catch (e) {
          // 忽略
        }
        return;
      }
      this.player = p;
      p.on('stateChange', (state: media.AVPlayerState, _reason: media.StateChangeReason): void => {
        if (this.disposed) {
          return;
        }
        this.onStateText(String(state));
        // 只有真实处于播放状态才保持屏幕常亮，暂停/结束/错误/重置立即恢复系统锁屏
        this.setKeepScreenOn(state === 'playing');
        if (state === 'initialized') {
          // 官方要求：initialized 状态下设置 surfaceId，然后 prepare
          this.tryPrepare();
        } else if (state === 'prepared') {
          this.preparing = false;
          this.readVideoSize(p);
          this.applyPlaybackProps(p);
          if (this.playing) {
            this.safePlay();
          }
        } else if (state === 'completed') {
          this.onCompleted();
        }
      });
      p.on('videoSizeChange', (w: number, h: number): void => {
        if (!this.disposed && w > 0 && h > 0) {
          this.videoW = w;
          this.videoH = h;
          this.updateXcSize();
        }
      });
      p.on('timeUpdate', (ms: number): void => {
        if (!this.disposed && this.player !== null) {
          if (this.videoW <= 0 || this.videoH <= 0) {
            this.readVideoSize(this.player);
          }
          const d: number = this.player.duration > 0 ? this.player.duration : 0;
          this.onProgress(ms, d);
        }
      });
      p.on('durationUpdate', (ms: number): void => {
        if (!this.disposed && this.player !== null) {
          const c: number = this.player.currentTime;
          this.onProgress(c, ms);
        }
      });
      p.on('error', (err: BusinessError): void => {
        // 5400102 为倍速操作不被当前解码器/状态允许，不是播放源故障，绝不能触发换源
        if (err.code === 5400102) {
          if (p !== null && (p.state === 'paused' || p.state === 'prepared') && this.playing) {
            this.safePlay();
          }
          return;
        }
        this.preparing = false;
        this.setKeepScreenOn(false);
        if (!this.disposed) {
          this.onError(err.code, String(err.message));
        }
      });
      this.loadSource();
    }).catch((_e: Object) => {
      this.onError(-1, '播放器初始化失败');
    });
  }

  // 仅当处于 initialized 且 surfaceId 就绪时执行 prepare（防重复）
  private tryPrepare(): void {
    const p: media.AVPlayer | null = this.player;
    if (p === null || this.disposed || this.preparing) {
      return;
    }
    if (p.state !== 'initialized') {
      return;
    }
    if (this.surfaceId.length === 0) {
      return;
    }
    try {
      p.surfaceId = this.surfaceId;
    } catch (e) {
      this.onError(-5, '设置渲染 Surface 失败');
      return;
    }
    this.preparing = true;
    p.prepare().catch((_e: Object) => {
      this.preparing = false;
      this.onError(-4, '视频 prepare 失败');
    });
  }

  private readVideoSize(p: media.AVPlayer): void {
    try {
      if (p.width > 0 && p.height > 0) {
        this.videoW = p.width;
        this.videoH = p.height;
        this.updateXcSize();
      }
    } catch (e) {
      // 忽略
    }
    this.reapplyScale(p);
  }

  private reapplyScale(p: media.AVPlayer): void {
    try {
      p.videoScaleType = this.fillCrop
        ? media.VideoScaleType.VIDEO_SCALE_TYPE_FIT_CROP
        : media.VideoScaleType.VIDEO_SCALE_TYPE_FIT;
    } catch (e) {
      // 忽略
    }
  }

  private updateXcSize(): void {
    if (this.boxW <= 0 || this.boxH <= 0) {
      return;
    }
    // 铺满模式：XComponent 铺满容器，由系统 FIT_CROP 居中裁剪（不拉伸）
    if (this.fillCrop) {
      if (this.stretchScaleX !== 1 || this.stretchScaleY !== 1) {
        this.stretchScaleX = 1;
        this.stretchScaleY = 1;
      }
      if (Math.abs(this.xcW - this.boxW) > 0.5 || Math.abs(this.xcH - this.boxH) > 0.5) {
        this.xcW = this.boxW;
        this.xcH = this.boxH;
      }
      return;
    }
    // 适应 / 拉伸模式：XComponent 按视频真实宽高比计算 FIT 尺寸
    let w: number = this.boxW;
    let h: number = this.boxH;
    if (this.videoW > 0 && this.videoH > 0) {
      const va: number = this.videoW / this.videoH;
      const ca: number = this.boxW / this.boxH;
      if (va > ca) {
        w = this.boxW;
        h = this.boxW / va;
      } else {
        h = this.boxH;
        w = this.boxH * va;
      }
    }
    if (Math.abs(this.xcW - w) > 0.5 || Math.abs(this.xcH - h) > 0.5) {
      this.xcW = w;
      this.xcH = h;
    }
    // 拉伸模式：把 FIT 画面在横/纵方向分别缩放到容器尺寸，真正铺满且不裁剪
    const sx: number = this.stretch && w > 0 ? this.boxW / w : 1;
    const sy: number = this.stretch && h > 0 ? this.boxH / h : 1;
    if (Math.abs(this.stretchScaleX - sx) > 0.001 || Math.abs(this.stretchScaleY - sy) > 0.001) {
      this.stretchScaleX = sx;
      this.stretchScaleY = sy;
    }
  }

  private applyPlaybackProps(p: media.AVPlayer): void {
    try {
      p.videoScaleType = this.fillCrop
        ? media.VideoScaleType.VIDEO_SCALE_TYPE_FIT_CROP
        : media.VideoScaleType.VIDEO_SCALE_TYPE_FIT;
    } catch (e) {
      // 忽略
    }
    try {
      p.loop = this.loop;
    } catch (e) {
      // 忽略
    }
    try {
      p.setVolume(this.muted ? 0 : Math.max(0, Math.min(1, this.volume)));
    } catch (e) {
      // 忽略
    }
    try {
      p.setSpeed(speedToEnum(this.speedMult));
    } catch (e) {
      // 某些源不支持倍速时忽略
    }
  }

  private onSrcOrPlayChange(): void {
    if (this.player === null || this.disposed) {
      return;
    }
    if (this.srcUrl !== this.loadedUrl) {
      this.loadSource();
    } else {
      if (this.playing) {
        this.safePlay();
      } else {
        this.safePause();
      }
    }
  }

  private onMutedChange(): void {
    const p: media.AVPlayer | null = this.player;
    if (p !== null) {
      try {
        p.setVolume(this.muted ? 0 : Math.max(0, Math.min(1, this.volume)));
      } catch (e) {
        // 忽略
      }
    }
  }

  private onVolumeChange(): void {
    const p: media.AVPlayer | null = this.player;
    if (p !== null) {
      try {
        p.setVolume(this.muted ? 0 : Math.max(0, Math.min(1, this.volume)));
      } catch (e) {
        // 忽略
      }
    }
  }

  private onSpeedMultChange(): void {
    const p: media.AVPlayer | null = this.player;
    if (p !== null && (p.state === 'playing' || p.state === 'paused')) {
      try {
        p.setSpeed(speedToEnum(this.speedMult));
      } catch (e) {
        // 忽略
      }
    }
  }

  private onSeekCmdChange(): void {
    if (this.seekCmd.length === 0) {
      return;
    }
    const idx: number = this.seekCmd.indexOf(':');
    if (idx < 0) {
      return;
    }
    const ms: number = Number(this.seekCmd.substring(idx + 1));
    if (isNaN(ms)) {
      return;
    }
    this.seekTo(ms);
  }

  public seekTo(ms: number): void {
    const p: media.AVPlayer | null = this.player;
    if (p !== null) {
      try {
        p.seek(Math.max(0, Math.floor(ms)));
      } catch (e) {
        // 忽略
      }
    }
  }

  public changeSpeed(mult: number): void {
    const p: media.AVPlayer | null = this.player;
    if (p !== null) {
      try {
        p.setSpeed(speedToEnum(mult));
      } catch (e) {
        // 忽略
      }
    }
  }

  private safePlay(): void {
    const p: media.AVPlayer | null = this.player;
    if (p === null) {
      return;
    }
    if (p.state === 'prepared' || p.state === 'paused' || p.state === 'stopped') {
      p.play().catch((_e: Object) => {});
    } else if (p.state === 'completed') {
      try {
        p.seek(0);
      } catch (e) {
        // 忽略
      }
      p.play().catch((_e: Object) => {});
    }
  }

  private safePause(): void {
    const p: media.AVPlayer | null = this.player;
    if (p === null) {
      return;
    }
    if (p.state === 'playing') {
      p.pause().catch((_e: Object) => {});
    }
  }

  private loadSource(): void {
    const p: media.AVPlayer | null = this.player;
    if (p === null || this.disposed) {
      return;
    }
    if (this.srcUrl.length === 0) {
      this.loadedUrl = '';
      this.preparing = false;
      // 切集/清地址时复位旧播放器，避免残留画面继续播放
      if (p.state !== 'idle') {
        p.reset().catch((_e: Object) => {});
      }
      return;
    }
    if (this.surfaceId.length === 0) {
      // 等 XComponent onLoad 拿到 surfaceId 后再加载
      return;
    }
    if (this.srcUrl === this.loadedUrl && (p.state === 'initialized' || this.preparing)) {
      this.tryPrepare();
      return;
    }
    if (this.srcUrl === this.loadedUrl && (p.state === 'playing' || p.state === 'paused')) {
      return;
    }

    const seq: number = ++this.loadSeq;
    this.loadedUrl = this.srcUrl;
    const url: string = this.srcUrl;
    this.preparing = false;

    const afterReset = (): void => {
      if (this.disposed || seq !== this.loadSeq || this.player === null) {
        return;
      }
      try {
        // 离线缓存文件（应用沙箱绝对路径）：mp4 走 fdSrc；本地 HLS 列表（.m3u8）用 file:// 绝对路径交给播放器解析相对分片
        if (url.charAt(0) === '/') {
          if (url.endsWith('.m3u8')) {
            p.url = 'file://' + url;
          } else {
            this.closeLocalFd();
            const f = fileIo.openSync(url, fileIo.OpenMode.READ_ONLY);
            const st = fileIo.statSync(url);
            this.localFd = f.fd;
            p.fdSrc = { fd: f.fd, offset: 0, length: st.size };
          }
        } else {
          // 仅先设置 url，触发进入 initialized 状态（不要在 idle 下设置 surfaceId）
          p.url = url;
        }
      } catch (e) {
        this.loadedUrl = '';
        this.onError(-2, '设置播放源失败');
      }
    };

    if (p.state === 'idle') {
      afterReset();
    } else {
      this.preparing = false;
      p.reset().then((): void => {
        afterReset();
      }).catch((_e: Object) => {
        if (!this.disposed && seq === this.loadSeq) {
          this.loadedUrl = '';
          this.onError(-3, '重置播放器失败');
        }
      });
    }
  }

  build() {
    Stack() {
      XComponent({
        id: this.xcId,
        type: XComponentType.SURFACE,
        controller: this.xcController
      })
        .width(this.xcW > 0 ? this.xcW : '100%')
        .height(this.xcH > 0 ? this.xcH : '100%')
        .scale({ x: this.stretchScaleX, y: this.stretchScaleY })
        .onLoad((): void => {
          this.surfaceId = this.xcController.getXComponentSurfaceId();
          const p: media.AVPlayer | null = this.player;
          if (p !== null && p.state === 'initialized') {
            this.tryPrepare();
          } else if (this.srcUrl.length > 0) {
            if (this.loadedUrl === this.srcUrl) {
              this.loadedUrl = '';
            }
            this.loadSource();
          }
        })
        .onDestroy((): void => {
          this.surfaceId = '';
        })
    }
    .width('100%')
    .height('100%')
    .alignContent(Alignment.Center)
    .backgroundColor('#000000')
    .onAreaChange((_oldArea: Area, newArea: Area): void => {
      const w: number = Number(newArea.width);
      const h: number = Number(newArea.height);
      if (w > 0 && h > 0) {
        this.boxW = w;
        this.boxH = h;
        this.updateXcSize();
      }
      const p: media.AVPlayer | null = this.player;
      if (p !== null && (p.state === 'prepared' || p.state === 'playing')) {
        this.reapplyScale(p);
      }
    })
  }
}
