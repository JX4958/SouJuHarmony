// 离线缓存与下载：真实下载当前播放线路的媒体（mp4 直链 / m3u8 切片）到应用沙箱 downloads 目录，
// 支持进度回调（AppStorage 'dlTick'）、取消/删除/重试、离线播放。
import { preferences } from '@kit.ArkData';
import { common, abilityAccessCtrl, Permissions } from '@kit.AbilityKit';
import { fileIo, Environment } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { DiagLog } from './DiagLog';

const DOWNLOAD_PUBLIC_DIR: string = '搜剧影视';

export interface DownloadTask {
  id: string;
  videoId: string;
  title: string;
  cover: string;
  epLabel: string;
  lineLabel: string;
  url: string;
  kind: string;
  status: string; // downloading | done | failed
  bytes: number;
  total: number;
  speed: number;
  filePath: string;
  fileName: string;
  error: string;
  createdAt: number;
}

export interface DownloadStartOpt {
  videoId: string;
  title: string;
  cover: string;
  epLabel: string;
  lineLabel: string;
  url: string;
  kind: string;
}

const DL_UA: string = 'Mozilla/5.0 (Linux; HarmonyOS) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

export class DownloadStore {
  private static pref: preferences.Preferences | null = null;
  private static tasks: DownloadTask[] = [];
  private static appCtx: common.Context | null = null;
  private static inited: boolean = false;
  private static dir: string = '';
  private static usingPublic: boolean = false;
  private static reqs: Map<string, http.HttpRequest> = new Map<string, http.HttpRequest>();
  private static canceled: Set<string> = new Set<string>();
  private static lastNotify: number = 0;
  private static speedBytes: Map<string, number> = new Map<string, number>();
  private static speedTime: Map<string, number> = new Map<string, number>();

  static init(ctx: common.Context): void {
    if (DownloadStore.inited) {
      return;
    }
    DownloadStore.inited = true;
    DownloadStore.appCtx = ctx;
    DownloadStore.dir = '';
    DownloadStore.usingPublic = false;
    DownloadStore.dirPath();
    try {
      DownloadStore.pref = preferences.getPreferencesSync(ctx, { name: 'souju_downloads' });
      const raw: string = DownloadStore.pref.getSync('dl_tasks_v1', '[]') as string;
      DownloadStore.decode(raw);
    } catch (e) {
      DownloadStore.tasks = [];
    }
    // 重启后：上次未完成的任务标记为失败（可重试），已完成但文件丢失的剔除
    const kept: DownloadTask[] = [];
    for (let i = 0; i < DownloadStore.tasks.length; i++) {
      const t: DownloadTask = DownloadStore.tasks[i];
      if (t.status === 'downloading' || t.status === 'queued') {
        t.status = 'queued';
        t.error = '';
        t.speed = 0;
        kept.push(t);
      } else if (t.status === 'done') {
        if (t.filePath.length > 0 && DownloadStore.exists(t.filePath)) {
          kept.push(t);
        }
      } else {
        kept.push(t);
      }
    }
    DownloadStore.tasks = kept;
    AppStorage.setOrCreate<number>('dlTick', 1);
    AppStorage.setOrCreate<number>('dlCount', DownloadStore.tasks.length);
    // 上次未完成/排队中的任务自动继续
    DownloadStore.pump();
  }

  // 请求「系统下载目录」读写权限（用户拒绝时自动退回应用沙箱目录）
  static async ensurePermission(ctx: common.UIAbilityContext): Promise<boolean> {
    try {
      const at = abilityAccessCtrl.createAtManager();
      const perms: Permissions[] = ['ohos.permission.READ_WRITE_DOWNLOAD_DIRECTORY'];
      const res = await at.requestPermissionsFromUser(ctx, perms);
      const ok: boolean = res.authResults !== undefined && res.authResults.length > 0 && res.authResults[0] === 0;
      if (ok) {
        DownloadStore.usingPublic = false;
        DownloadStore.dir = '';
        DownloadStore.dirPath();
      }
      return ok;
    } catch (e) {
      return false;
    }
  }

  private static decode(raw: string): void {
    const out: DownloadTask[] = [];
    try {
      const arr: DownloadTask[] = JSON.parse(raw) as DownloadTask[];
      if (!Array.isArray(arr)) {
        DownloadStore.tasks = [];
        return;
      }
      for (let i = 0; i < arr.length; i++) {
        const o: DownloadTask = arr[i];
        if (o === null || o === undefined || typeof o.id !== 'string' || o.id.length === 0) {
          continue;
        }
        out.push({
          id: o.id,
          videoId: o.videoId ?? '',
          title: o.title ?? '未命名影片',
          cover: o.cover ?? '',
          epLabel: o.epLabel ?? '正片',
          lineLabel: o.lineLabel ?? '',
          url: o.url ?? '',
          kind: o.kind ?? '',
          status: o.status ?? 'failed',
          bytes: typeof o.bytes === 'number' ? o.bytes : 0,
          total: typeof o.total === 'number' ? o.total : 0,
          speed: 0,
          filePath: o.filePath ?? '',
          fileName: o.fileName ?? '',
          error: o.error ?? '',
          createdAt: typeof o.createdAt === 'number' ? o.createdAt : 0
        });
      }
    } catch (e) {
      out.length = 0;
    }
    DownloadStore.tasks = out;
  }

  private static persist(): void {
    try {
      if (DownloadStore.pref !== null) {
        DownloadStore.pref.putSync('dl_tasks_v1', JSON.stringify(DownloadStore.tasks));
        DownloadStore.pref.flush();
      }
    } catch (e) {
      // 忽略持久化异常
    }
  }

  static touch(forcePersist: boolean = false): void {
    const now: number = Date.now();
    if (forcePersist) {
      DownloadStore.lastNotify = now;
      DownloadStore.persist();
      AppStorage.setOrCreate<number>('dlTick', now);
      return;
    }
    if (now - DownloadStore.lastNotify < 350) {
      return;
    }
    DownloadStore.lastNotify = now;
    AppStorage.setOrCreate<number>('dlTick', now);
  }

  static list(): DownloadTask[] {
    return DownloadStore.tasks;
  }

  static listForVideo(videoId: string): DownloadTask[] {
    const out: DownloadTask[] = [];
    for (let i = 0; i < DownloadStore.tasks.length; i++) {
      if (DownloadStore.tasks[i].videoId === videoId) {
        out.push(DownloadStore.tasks[i]);
      }
    }
    return out;
  }

  private static findRaw(id: string): DownloadTask | null {
    for (let i = 0; i < DownloadStore.tasks.length; i++) {
      if (DownloadStore.tasks[i].id === id) {
        return DownloadStore.tasks[i];
      }
    }
    return null;
  }

  static find(videoId: string, epLabel: string): DownloadTask | null {
    return DownloadStore.findRaw(videoId + '|' + epLabel);
  }

  static exists(path: string): boolean {
    if (path.length === 0) {
      return false;
    }
    try {
      return fileIo.accessSync(path);
    } catch (e) {
      return false;
    }
  }

  // 下载根目录：优先系统 Download/搜剧影视（已授权时），否则退回应用沙箱 downloads
  static dirPath(): string {
    if (!DownloadStore.usingPublic) {
      try {
        const pub: string = Environment.getUserDownloadDir();
        if (pub.length > 0) {
          const root: string = pub + '/' + DOWNLOAD_PUBLIC_DIR;
          if (!fileIo.accessSync(root)) {
            fileIo.mkdirSync(root, true);
          }
          DownloadStore.dir = root;
          DownloadStore.usingPublic = true;
          return root;
        }
      } catch (e) {
        // 未授权或设备不支持，退回沙箱
      }
    }
    if (DownloadStore.dir.length > 0 && DownloadStore.usingPublic) {
      return DownloadStore.dir;
    }
    if (DownloadStore.dir.length > 0 && !DownloadStore.usingPublic) {
      return DownloadStore.dir;
    }
    try {
      const ctx: common.Context = DownloadStore.appCtx !== null ? DownloadStore.appCtx : (getContext() as common.Context);
      DownloadStore.dir = ctx.filesDir + '/downloads';
      if (!fileIo.accessSync(DownloadStore.dir)) {
        fileIo.mkdirSync(DownloadStore.dir, true);
      }
    } catch (e) {
      DownloadStore.dir = '';
    }
    return DownloadStore.dir;
  }

  private static sanitize(s: string): string {
    let out: string = '';
    for (let i = 0; i < s.length; i++) {
      const ch: string = s.charAt(i);
      if (ch === '/' || ch === '\\' || ch === ':' || ch === '*' || ch === '?' || ch === '"' || ch === '<' ||
        ch === '>' || ch === '|' || ch === ' ' || ch === '\n' || ch === '\t' || ch === '\r') {
        out += '_';
      } else {
        out += ch;
      }
    }
    if (out.length > 36) {
      out = out.substring(0, 36);
    }
    return out.length > 0 ? out : 'video';
  }

  private static hashKey(s: string): string {
    let h: number = 0;
    for (let i = 0; i < s.length; i++) {
      h = (h * 31 + s.charCodeAt(i)) % 1000000007;
    }
    return h.toString(16);
  }

  // 每部影片一个子文件夹：Download/搜剧影视/<影片名>/
  private static movieDirOf(t: DownloadTask): string {
    const root: string = DownloadStore.dirPath();
    if (root.length === 0) {
      return '';
    }
    const movieDir: string = root + '/' + DownloadStore.sanitize(t.title);
    try {
      if (!fileIo.accessSync(movieDir)) {
        fileIo.mkdirSync(movieDir, true);
      }
    } catch (e) {
      // 创建失败由后续写入报错
    }
    return movieDir;
  }

  // 文件名以影片文字命名；多集时追加集名区分
  private static fileBaseOf(t: DownloadTask): string {
    const safeTitle: string = DownloadStore.sanitize(t.title);
    const ep: string = t.epLabel.trim();
    if (ep.length === 0 || ep === '正片' || ep === safeTitle) {
      return safeTitle;
    }
    return safeTitle + '_' + DownloadStore.sanitize(ep);
  }

  private static taskDirOf(t: DownloadTask): string {
    const movieDir: string = DownloadStore.movieDirOf(t);
    if (movieDir.length === 0) {
      return '';
    }
    return movieDir + '/' + DownloadStore.fileBaseOf(t) + '_hls';
  }

  // 同时下载的最大任务数（其余排队等待）
  private static readonly MAX_PARALLEL: number = 2;

  private static activeCount(): number {
    let n: number = 0;
    for (let i = 0; i < DownloadStore.tasks.length; i++) {
      if (DownloadStore.tasks[i].status === 'downloading') {
        n++;
      }
    }
    return n;
  }

  // 队列调度：有空闲并发位时按加入顺序启动排队中的任务
  static pump(): void {
    let active: number = DownloadStore.activeCount();
    let started: boolean = false;
    for (let i = 0; i < DownloadStore.tasks.length; i++) {
      const t: DownloadTask = DownloadStore.tasks[i];
      if (t.status === 'queued' && active < DownloadStore.MAX_PARALLEL) {
        t.status = 'downloading';
        t.error = '';
        active++;
        started = true;
        DownloadStore.run(t);
      }
    }
    if (started) {
      DownloadStore.touch(true);
    }
  }

  private static isBusy(t: DownloadTask): boolean {
    return t.status === 'downloading' || t.status === 'queued';
  }

  // 加入下载队列：同影片同集只保留一个任务，超过并发数的进入排队
  static start(o: DownloadStartOpt): DownloadTask | null {
    if (o.url.length === 0) {
      return null;
    }
    const id: string = o.videoId + '|' + o.epLabel;
    DownloadStore.canceled.delete(id);
    let t: DownloadTask | null = DownloadStore.findRaw(id);
    if (t !== null) {
      if (DownloadStore.isBusy(t)) {
        return t;
      }
      if (t.status === 'done' && DownloadStore.exists(t.filePath)) {
        return t;
      }
      DownloadStore.removeFiles(t);
      t.title = o.title;
      t.cover = o.cover;
      t.lineLabel = o.lineLabel;
      t.url = o.url;
      t.kind = o.kind;
      t.status = DownloadStore.activeCount() < DownloadStore.MAX_PARALLEL ? 'downloading' : 'queued';
      t.bytes = 0;
      t.total = 0;
      t.speed = 0;
      t.error = '';
      t.filePath = '';
      t.fileName = '';
      t.createdAt = Date.now();
    } else {
      t = {
        id: id,
        videoId: o.videoId,
        title: o.title,
        cover: o.cover,
        epLabel: o.epLabel,
        lineLabel: o.lineLabel,
        url: o.url,
        kind: o.kind,
        status: 'queued',
        bytes: 0,
        total: 0,
        speed: 0,
        filePath: '',
        fileName: '',
        error: '',
        createdAt: Date.now()
      };
      DownloadStore.tasks.push(t);
    }
    DownloadStore.touch(true);
    DownloadStore.pump();
    return t;
  }

  static retry(id: string): void {
    const t: DownloadTask | null = DownloadStore.findRaw(id);
    if (t === null || t.url.length === 0) {
      return;
    }
    if (DownloadStore.isBusy(t)) {
      return;
    }
    DownloadStore.canceled.delete(id);
    DownloadStore.removeFiles(t);
    t.status = 'queued';
    t.bytes = 0;
    t.total = 0;
    t.speed = 0;
    t.error = '';
    t.filePath = '';
    t.fileName = '';
    DownloadStore.touch(true);
    DownloadStore.pump();
  }

  private static removeFiles(t: DownloadTask): void {
    try {
      if (t.filePath.length > 0 && fileIo.accessSync(t.filePath)) {
        fileIo.unlinkSync(t.filePath);
      }
    } catch (e) {
      // 忽略
    }
    DownloadStore.rmTaskDir(t);
  }

  private static rmTaskDir(t: DownloadTask): void {
    try {
      const root: string = DownloadStore.dirPath();
      if (root.length === 0) {
        return;
      }
      const movieDir: string = root + '/' + DownloadStore.sanitize(t.title);
      const taskDir: string = movieDir + '/' + DownloadStore.fileBaseOf(t) + '_hls';
      if (fileIo.accessSync(taskDir)) {
        fileIo.rmdirSync(taskDir);
      }
      const part: string = movieDir + '/' + DownloadStore.hashKey(t.id) + '.part';
      if (fileIo.accessSync(part)) {
        fileIo.unlinkSync(part);
      }
      // 影片文件夹已空时一并清理（rmdirSync 对非空目录会失败，安全忽略）
      try {
        if (fileIo.accessSync(movieDir)) {
          const left: string[] = fileIo.listFileSync(movieDir);
          if (left.length === 0) {
            fileIo.rmdirSync(movieDir);
          }
        }
      } catch (e2) {
        // 忽略
      }
    } catch (e) {
      // 忽略删除异常
    }
  }

  static cancel(id: string): void {
    const t: DownloadTask | null = DownloadStore.findRaw(id);
    if (t === null) {
      return;
    }
    DownloadStore.canceled.add(id);
    const req: http.HttpRequest | undefined = DownloadStore.reqs.get(id);
    if (req !== undefined) {
      try {
        req.destroy();
      } catch (e) {
        // 忽略
      }
      DownloadStore.reqs.delete(id);
    }
    DownloadStore.removeFiles(t);
    DownloadStore.tasks = DownloadStore.tasks.filter((x: DownloadTask): boolean => x.id !== id);
    DownloadStore.touch(true);
    DownloadStore.pump();
  }

  static remove(id: string): void {
    DownloadStore.cancel(id);
  }

  private static fail(t: DownloadTask, msg: string): void {
    if (DownloadStore.canceled.has(t.id)) {
      return;
    }
    t.status = 'failed';
    t.error = msg;
    t.speed = 0;
    DownloadStore.touch(true);
    DownloadStore.pump();
  }

  private static bumpSpeed(t: DownloadTask, add: number): void {
    const now: number = Date.now();
    const lastB: number = DownloadStore.speedBytes.get(t.id) ?? t.bytes - add;
    const lastT: number = DownloadStore.speedTime.get(t.id) ?? now;
    const dt: number = now - lastT;
    if (dt >= 500) {
      const sp: number = Math.max(0, Math.round((t.bytes - lastB) * 1000 / dt));
      t.speed = sp;
      DownloadStore.speedBytes.set(t.id, t.bytes);
      DownloadStore.speedTime.set(t.id, now);
    } else if (!DownloadStore.speedTime.has(t.id)) {
      DownloadStore.speedBytes.set(t.id, t.bytes);
      DownloadStore.speedTime.set(t.id, now);
    }
  }

  private static run(t: DownloadTask): void {
    const isM3u8: boolean = t.kind === 'm3u8' || t.url.indexOf('.m3u8') >= 0;
    DownloadStore.speedBytes.delete(t.id);
    DownloadStore.speedTime.delete(t.id);
    if (isM3u8) {
      DownloadStore.runM3u8(t);
    } else {
      DownloadStore.runDirect(t);
    }
  }

  private static async fetchText(url: string): Promise<string> {
    const req: http.HttpRequest = http.createHttp();
    try {
      const hdr: Record<string, string> = { 'User-Agent': DL_UA };
      const resp: http.HttpResponse = await req.request(url, {
        method: http.RequestMethod.GET,
        header: hdr,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 15000,
        readTimeout: 25000
      });
      if (resp.responseCode !== 200) {
        throw new Error('HTTP ' + resp.responseCode);
      }
      return typeof resp.result === 'string' ? resp.result as string : '';
    } finally {
      try {
        req.destroy();
      } catch (e) {
        // 忽略
      }
    }
  }

  private static resolveUrl(base: string, ref: string): string {
    const r: string = ref.trim();
    if (r.indexOf('http://') === 0 || r.indexOf('https://') === 0) {
      return r;
    }
    if (r.indexOf('//') === 0) {
      return base.indexOf('https://') === 0 ? 'https:' + r : 'http:' + r;
    }
    const schemeIdx: number = base.indexOf('://');
    const hostEnd: number = schemeIdx >= 0 ? base.indexOf('/', schemeIdx + 3) : -1;
    const origin: string = hostEnd > 0 ? base.substring(0, hostEnd) : base;
    if (r.indexOf('/') === 0) {
      return origin + r;
    }
    const qIdx: number = base.indexOf('?');
    const clean: string = qIdx > 0 ? base.substring(0, qIdx) : base;
    const slash: number = clean.lastIndexOf('/');
    const dir: string = slash > 0 ? clean.substring(0, slash + 1) : (origin + '/');
    return dir + r;
  }

  private static pad5(n: number): string {
    let s: string = String(n);
    while (s.length < 5) {
      s = '0' + s;
    }
    return s;
  }

  // 直链（mp4 等）流式下载
  private static async runDirect(t: DownloadTask): Promise<void> {
    const movieDir: string = DownloadStore.movieDirOf(t);
    if (movieDir.length === 0) {
      DownloadStore.fail(t, '存储目录不可用');
      return;
    }
    const fileName: string = DownloadStore.fileBaseOf(t) + '.mp4';
    const tmpPath: string = movieDir + '/' + DownloadStore.hashKey(t.id) + '.part';
    const finalPath: string = movieDir + '/' + fileName;
    let fd: number = -1;
    try {
      fd = fileIo.openSync(tmpPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC).fd;
    } catch (e) {
      DownloadStore.fail(t, '无法创建缓存文件');
      return;
    }
    const req: http.HttpRequest = http.createHttp();
    DownloadStore.reqs.set(t.id, req);
    req.on('headersReceive', (h: Object): void => {
      try {
        const hh: Record<string, string> = h as Record<string, string>;
        const cl: string = hh['content-length'] ?? hh['Content-Length'] ?? '';
        const n: number = parseInt(cl, 10);
        if (!isNaN(n) && n > 0) {
          t.total = n;
          DownloadStore.touch();
        }
      } catch (e) {
        // 忽略长度解析
      }
    });
    req.on('dataReceive', (chunk: ArrayBuffer): void => {
      if (DownloadStore.canceled.has(t.id)) {
        return;
      }
      try {
        fileIo.writeSync(fd, chunk);
      } catch (e) {
        // 写入异常在下方统一处理
      }
      t.bytes += chunk.byteLength;
      DownloadStore.bumpSpeed(t, chunk.byteLength);
      DownloadStore.touch();
    });
    let ok: boolean = false;
    let errMsg: string = '';
    try {
      const hdr: Record<string, string> = { 'User-Agent': DL_UA };
      const code: number = await req.requestInStream(t.url, {
        method: http.RequestMethod.GET,
        header: hdr,
        connectTimeout: 20000,
        readTimeout: 120000
      });
      if (code === 200 || code === 206) {
        ok = true;
      } else {
        errMsg = '下载失败（HTTP ' + code + '）';
      }
    } catch (e) {
      errMsg = '网络中断，下载失败';
    }
    try {
      fileIo.closeSync(fd);
    } catch (e) {
      // 忽略
    }
    try {
      req.destroy();
    } catch (e) {
      // 忽略
    }
    DownloadStore.reqs.delete(t.id);
    if (DownloadStore.canceled.has(t.id)) {
      try {
        if (fileIo.accessSync(tmpPath)) {
          fileIo.unlinkSync(tmpPath);
        }
      } catch (e) {
        // 忽略
      }
      return;
    }
    if (!ok) {
      try {
        if (fileIo.accessSync(tmpPath)) {
          fileIo.unlinkSync(tmpPath);
        }
      } catch (e) {
        // 忽略
      }
      DownloadStore.fail(t, errMsg.length > 0 ? errMsg : '下载失败');
      return;
    }
    try {
      if (fileIo.accessSync(finalPath)) {
        fileIo.unlinkSync(finalPath);
      }
      fileIo.renameSync(tmpPath, finalPath);
    } catch (e) {
      DownloadStore.fail(t, '保存文件失败');
      return;
    }
    t.filePath = finalPath;
    t.fileName = fileName;
    t.total = t.bytes;
    t.status = 'done';
    t.speed = 0;
    DiagLog.add('download', '缓存完成：' + fileName + ' ' + String(Math.round(t.bytes / 1024)) + 'KB');
    DownloadStore.touch(true);
    DownloadStore.pump();
  }

  private static async downloadSegment(url: string, dest: string, t: DownloadTask): Promise<void> {
    const req: http.HttpRequest = http.createHttp();
    DownloadStore.reqs.set(t.id, req);
    let fd: number = -1;
    try {
      fd = fileIo.openSync(dest, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC).fd;
    } catch (e) {
      throw new Error('无法写入切片文件');
    }
    req.on('dataReceive', (chunk: ArrayBuffer): void => {
      if (DownloadStore.canceled.has(t.id)) {
        return;
      }
      try {
        fileIo.writeSync(fd, chunk);
      } catch (e) {
        // 忽略
      }
      t.bytes += chunk.byteLength;
      DownloadStore.bumpSpeed(t, chunk.byteLength);
      DownloadStore.touch();
    });
    let ok: boolean = false;
    try {
      const hdr: Record<string, string> = { 'User-Agent': DL_UA };
      const code: number = await req.requestInStream(url, {
        method: http.RequestMethod.GET,
        header: hdr,
        connectTimeout: 20000,
        readTimeout: 60000
      });
      ok = code === 200 || code === 206;
    } catch (e) {
      ok = false;
    }
    try {
      fileIo.closeSync(fd);
    } catch (e) {
      // 忽略
    }
    try {
      req.destroy();
    } catch (e) {
      // 忽略
    }
    DownloadStore.reqs.delete(t.id);
    if (!ok) {
      throw new Error('切片下载失败');
    }
  }

  // m3u8（HLS）：下载全部分片到任务目录并生成本地 index.m3u8，可在 App 内离线播放
  private static async runM3u8(t: DownloadTask): Promise<void> {
    const dir: string = DownloadStore.dirPath();
    if (dir.length === 0) {
      DownloadStore.fail(t, '存储目录不可用');
      return;
    }
    const taskDir: string = DownloadStore.taskDirOf(t);
    try {
      if (!fileIo.accessSync(taskDir)) {
        fileIo.mkdirSync(taskDir, true);
      }
    } catch (e) {
      DownloadStore.fail(t, '无法创建缓存目录');
      return;
    }
    try {
      let playlistUrl: string = t.url;
      let text: string = await DownloadStore.fetchText(playlistUrl);
      if (DownloadStore.canceled.has(t.id)) {
        return;
      }
      if (text.indexOf('#EXTM3U') < 0) {
        throw new Error('播放列表无效');
      }
      // 主播放列表（多码率）：取第一条子列表
      if (text.indexOf('#EXT-X-STREAM-INF') >= 0) {
        const mlines: string[] = text.split('\n');
        let variant: string = '';
        for (let i = 0; i < mlines.length; i++) {
          const ln: string = mlines[i].trim();
          if (ln.indexOf('#EXT-X-STREAM-INF') === 0) {
            for (let j = i + 1; j < mlines.length; j++) {
              const v: string = mlines[j].trim();
              if (v.length > 0 && v.indexOf('#') !== 0) {
                variant = v;
                break;
              }
            }
            if (variant.length > 0) {
              break;
            }
          }
        }
        if (variant.length === 0) {
          throw new Error('未找到可用清晰度列表');
        }
        playlistUrl = DownloadStore.resolveUrl(playlistUrl, variant);
        text = await DownloadStore.fetchText(playlistUrl);
        if (DownloadStore.canceled.has(t.id)) {
          return;
        }
      }
      const lines: string[] = text.split('\n');
      const localLines: string[] = [];
      let segIdx: number = 0;
      let mapName: string = '';
      for (let i = 0; i < lines.length; i++) {
        const raw: string = lines[i];
        const ln: string = raw.trim();
        if (ln.length === 0) {
          localLines.push('');
          continue;
        }
        if (ln.indexOf('#EXT-X-MAP') === 0) {
          // fMP4 初始化段
          const m = ln.match(/URI="([^"]+)"/);
          if (m !== null && m.length > 1) {
            mapName = 'init_' + String(Date.now()) + '.mp4';
            const mapUrl: string = DownloadStore.resolveUrl(playlistUrl, m[1]);
            await DownloadStore.downloadSegment(mapUrl, taskDir + '/' + mapName, t);
            localLines.push(ln.replace(m[1], mapName));
            continue;
          }
          localLines.push(ln);
          continue;
        }
        if (ln.charAt(0) === '#') {
          localLines.push(ln);
          continue;
        }
        if (DownloadStore.canceled.has(t.id)) {
          return;
        }
        const segUrl: string = DownloadStore.resolveUrl(playlistUrl, ln);
        const segName: string = 'seg_' + DownloadStore.pad5(segIdx) + '.ts';
        await DownloadStore.downloadSegment(segUrl, taskDir + '/' + segName, t);
        localLines.push(segName);
        segIdx++;
        if (segIdx % 5 === 0) {
          DownloadStore.touch(true);
        }
      }
      if (segIdx === 0) {
        throw new Error('播放列表内没有可下载的分片');
      }
      const localM3u8: string = taskDir + '/' + DownloadStore.fileBaseOf(t) + '.m3u8';
      const outFd: number = fileIo.openSync(localM3u8, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC).fd;
      fileIo.writeSync(outFd, localLines.join('\n'));
      fileIo.closeSync(outFd);
      if (DownloadStore.canceled.has(t.id)) {
        return;
      }
      t.filePath = localM3u8;
      t.fileName = DownloadStore.fileBaseOf(t) + '.m3u8';
      t.status = 'done';
      t.speed = 0;
      DiagLog.add('download', 'HLS 缓存完成：' + t.title + ' ' + String(segIdx) + ' 片');
      DownloadStore.touch(true);
      DownloadStore.pump();
    } catch (e) {
      if (DownloadStore.canceled.has(t.id)) {
        return;
      }
      const msg: string = e instanceof Error ? e.message : '下载失败';
      DownloadStore.removeFiles(t);
      DownloadStore.rmTaskDir(t);
      DownloadStore.fail(t, msg);
    }
  }
}