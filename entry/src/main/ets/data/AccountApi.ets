// 搜剧影视 官方账号、成长配额、片单收藏、扫码登录、邀请分享、站内通知与 AI 会话历史接口层。
// 会话通过服务端下发的 ai_movie_session Cookie 维持，并在 Preferences 持久化，重启后自动恢复登录。
import { http } from '@kit.NetworkKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { SouJuHttp, ApiException } from '../core/net/SouJuHttp';
import { JsonNode } from '../common/JsonUtil';
import { DiagLog } from './DiagLog';

export interface SimpleItem {
  id: string;
  title: string;
  posterUrl: string;
  sub: string;
  badge: string;
  kindLabel?: string;
}

export interface CommentItem {
  id: string;
  author: string;
  body: string;
  timeText: string;
  likeCount: number;
  liked?: boolean;
  avatarUrl?: string;
  levelTitle?: string;
  levelKey?: string;
  lineLabel?: string;
  episodeLabel?: string;
  posSec?: number;
  epId?: string;
  replyCount?: number;
  replyToName?: string;
  replies?: CommentItem[];
}

function relTimeText(iso: string): string {
  if (iso.length < 10) {
    return iso;
  }
  const t: number = Date.parse(iso);
  if (isNaN(t)) {
    return iso.substring(0, 10);
  }
  const diffSec: number = Math.max(0, Math.floor((Date.now() - t) / 1000));
  if (diffSec < 60) {
    return '刚刚';
  }
  if (diffSec < 3600) {
    return Math.floor(diffSec / 60).toString() + ' 分钟前';
  }
  if (diffSec < 86400) {
    return Math.floor(diffSec / 3600).toString() + ' 小时前';
  }
  return Math.floor(diffSec / 86400).toString() + ' 天前';
}

export interface CommentPage {
  total: number;
  items: CommentItem[];
}

function kindLabelOf(kind: string): string {
  const m: Record<string, string> = {
    'movie': '电影',
    'series': '剧集',
    'short_drama': '短剧',
    'anime': '动漫',
    'variety': '综艺',
    'documentary': '纪录片',
    'sports': '体育'
  };
  return m[kind] !== undefined ? m[kind] : '影片';
}

interface MembershipTarget {
  target_type: string;
  target_id: string;
}

export interface PlaylistSummary {
  id: string;
  title: string;
  description: string;
  posterUrl: string;
  posters: string[];
  count: number;
  ownerName: string;
  visibility?: string;
  privatePassword?: string;
}

export interface InviteInfo {
  code: string;
  shortUrl: string;
  shareUrl: string;
}

export interface PlaylistShareLinkInfo {
  playlistId: string;
  shareUrl: string;
  shortUrl: string;
  inviteCode: string;
}

export interface NoticeItem {
  id: string;
  title: string;
  summary: string;
  body: string;
  date: string;
}

export interface ThreadSummary {
  id: string;
  title: string;
  updatedAt: string;
  snippet: string;
}

export interface ChatLine {
  role: string;
  text: string;
}

export interface CaptchaInfo {
  challengeId: string;
  svgDataUri: string;
}

export interface QrInspectInfo {
  state: string;
  clientType: string;
  message: string;
}

export interface OfficialContentPrefs {
  youthMode: boolean;
  foldingDisabled: boolean;
  prefsMap: Record<string, Object>;
}

export interface AppUpdateResult {
  updateAvailable: boolean;
  required: boolean;
  reason: string;
  versionName: string;
  changelog: string;
  summary: string;
}

function str(v: preferences.ValueType): string {
  return typeof v === 'string' ? v as string : '';
}

export class AccountApi {
  private static pref: preferences.Preferences | null = null;
  private static cookies: Map<string, string> = new Map<string, string>();
  private static anonId: string = '';
  private static initPromise: Promise<void> | null = null;

  // 初始化持久化 Cookie 并刷新全局账号状态
  static init(ctx: common.Context): void {
    if (AccountApi.pref !== null) {
      return;
    }
    try {
      AccountApi.pref = preferences.getPreferencesSync(ctx, { name: 'souju_account_prefs' });
      const rawPairs: string = str(AccountApi.pref.getSync('cookie_pairs', '[]'));
      const root = JsonNode.parse(rawPairs);
      if (root !== null) {
        const list: Object[] | null = root.asList();
        if (list !== null) {
          for (let i = 0; i < list.length; i++) {
            const itemNode = new JsonNode(list[i]).asList();
            if (itemNode !== null && itemNode.length >= 2) {
              const k = new JsonNode(itemNode[0]).asString('');
              const v = new JsonNode(itemNode[1]).asString('');
              if (k.length > 0 && v.length > 0) {
                AccountApi.cookies.set(k, v);
              }
            }
          }
        }
      }
      AccountApi.anonId = str(AccountApi.pref.getSync('anon_id', ''));
    } catch (e) {
      DiagLog.add('account', '初始化账号偏好失败');
    }
    AccountApi.refreshAll();
  }

  private static saveCookies(): void {
    try {
      if (AccountApi.pref === null) {
        return;
      }
      const pairs: string[][] = [];
      AccountApi.cookies.forEach((val: string, key: string): void => {
        pairs.push([key, val]);
      });
      AccountApi.pref.putSync('cookie_pairs', JSON.stringify(pairs));
      AccountApi.pref.flush();
    } catch (e) {
      DiagLog.add('account', '保存 Cookie 失败');
    }
  }

  private static absorbCookies(headerObj: Object | string | undefined): void {
    if (headerObj === undefined || headerObj === null) {
      return;
    }
    try {
      let h: Record<string, Object> | null = null;
      if (typeof headerObj === 'string') {
        const t = (headerObj as string).trim();
        if (t.startsWith('{')) {
          h = JsonNode.parse(t)?.asRecord() ?? null;
        } else {
          // 部分场景 header 是原始多行文本
          const lines: string[] = t.split('\n');
          for (let i = 0; i < lines.length; i++) {
            const line: string = lines[i].trim();
            if (line.toLowerCase().startsWith('set-cookie:')) {
              AccountApi.applySetCookie(line.substring(11).trim());
            }
          }
          return;
        }
      } else {
        h = headerObj as Record<string, Object>;
      }
      if (h === null) {
        return;
      }
      const keys: string[] = Object.keys(h);
      for (let i = 0; i < keys.length; i++) {
        if (keys[i].toLowerCase() === 'set-cookie') {
          const val: Object = h[keys[i]];
          if (typeof val === 'string') {
            const s: string = val as string;
            const lines: string[] = s.indexOf('\n') >= 0 ? s.split('\n') : [s];
            for (let j = 0; j < lines.length; j++) {
              AccountApi.applySetCookie(lines[j].trim());
            }
          } else if (Array.isArray(val)) {
            for (let j = 0; j < val.length; j++) {
              AccountApi.applySetCookie(String(val[j]).trim());
            }
          }
        }
      }
      AccountApi.saveCookies();
    } catch (e) {
      DiagLog.add('account', '解析 Set-Cookie 异常');
    }
  }

  private static applySetCookie(rawLine: string): void {
    if (rawLine.length === 0) {
      return;
    }
    const firstSemi: number = rawLine.indexOf(';');
    const pair: string = firstSemi >= 0 ? rawLine.substring(0, firstSemi) : rawLine;
    const eq: number = pair.indexOf('=');
    if (eq <= 0) {
      return;
    }
    const name: string = pair.substring(0, eq).trim();
    const val: string = pair.substring(eq + 1).trim();
    const lower: string = rawLine.toLowerCase();
    if (val.length === 0 || lower.indexOf('max-age=0') >= 0) {
      AccountApi.cookies.delete(name);
    } else {
      AccountApi.cookies.set(name, val);
    }
  }

  private static cookieHeader(): string {
    if (AccountApi.cookies.size === 0) {
      return '';
    }
    const parts: string[] = [];
    AccountApi.cookies.forEach((val: string, key: string): void => {
      parts.push(key + '=' + val);
    });
    return parts.join('; ');
  }

  // 统一带 Cookie 与 HMAC 签名的请求；autoAuth=false 用于登录/注册等无需旧会话接口
  private static async req(method: string, pathAndQuery: string, body?: Record<string, Object>, autoAuth: boolean = true, timeoutMs: number = 15000): Promise<JsonNode> {
    const reqObj = http.createHttp();
    try {
      const upper: string = method.toUpperCase();
      const headers: Record<string, string> = SouJuHttp.signedHeaders(pathAndQuery, upper);
      const ch: string = AccountApi.cookieHeader();
      if (autoAuth && ch.length > 0) {
        headers['Cookie'] = ch;
      }
      const options: http.HttpRequestOptions = {
        method: upper === 'GET' ? http.RequestMethod.GET :
          (upper === 'DELETE' ? http.RequestMethod.DELETE :
            (upper === 'PATCH' ? http.RequestMethod.PATCH :
              (upper === 'PUT' ? http.RequestMethod.PUT : http.RequestMethod.POST))),
        header: headers,
        connectTimeout: timeoutMs,
        readTimeout: timeoutMs,
        expectDataType: http.HttpDataType.STRING
      };
      if (body !== undefined) {
        options.extraData = JSON.stringify(body);
        headers['Content-Type'] = 'application/json';
      }
      const resp: http.HttpResponse = await reqObj.request(SouJuHttp.BASE + pathAndQuery, options);
      AccountApi.absorbCookies(resp.header as Object | string | undefined);
      const code: number = resp.responseCode as number;
      const text: string = typeof resp.result === 'string' ? resp.result as string : '';
      if (code === 200 || code === 201 || code === 202 || code === 204) {
        const n = text.trim().length > 0 ? JsonNode.parse(text) : null;
        return n ?? new JsonNode(new Object());
      }
      const errNode = JsonNode.parse(text);
      let msg: string = errNode !== null ? errNode.str('message', errNode.str('error.message', '')) : '';
      if (msg.length === 0 && errNode !== null) {
        const eo: string = errNode.str('error', '');
        msg = eo.indexOf('{') >= 0 ? '' : eo;
      }
      let retryAfter: number = 0;
      if (errNode !== null) {
        retryAfter = Math.max(0, Math.round(errNode.num('retry_after_seconds', errNode.num('error.retry_after_seconds', 0))));
      }
      if (code === 429 && retryAfter === 0) {
        try {
          const hs: string = JSON.stringify(resp.header);
          const m = hs.match(/"?retry-after"?\s*:\s*"?(\d+)/i);
          if (m !== null && m.length > 1) {
            retryAfter = Math.max(0, parseInt(m[1]));
          }
        } catch (e2) {
          // 忽略
        }
      }
      DiagLog.add('http_' + code, `${method} ${pathAndQuery} -> ${code} ${msg}`);
      throw new ApiException(code, msg.length > 0 ? msg : ('接口返回 ' + code), retryAfter);
    } catch (e) {
      if (e instanceof ApiException) {
        throw e;
      }
      DiagLog.add('net_err', `${method} ${pathAndQuery} 网络异常`);
      throw new ApiException(-1, '网络连接失败，请稍后重试');
    } finally {
      reqObj.destroy();
    }
  }

  static async ensureGuestSession(): Promise<boolean> {
    const existing: string | undefined = AccountApi.cookies.get('ai_movie_session');
    if (existing !== undefined && existing.length > 0) {
      return true;
    }
    if (AccountApi.anonId.length < 16) {
      AccountApi.anonId = util.generateRandomUUID(false).replace(/-/g, '');
      try {
        if (AccountApi.pref !== null) {
          AccountApi.pref.putSync('anon_id', AccountApi.anonId);
          AccountApi.pref.flush();
        }
      } catch (e) {
        // 忽略
      }
    }
    try {
      const body: Record<string, Object> = {};
      body['anonymous_id'] = AccountApi.anonId;
      await AccountApi.req('POST', '/v1/users/anonymous', body, false);
      DiagLog.add('account', '已建立官方游客会话');
      return AccountApi.cookies.get('ai_movie_session') !== undefined;
    } catch (e) {
      DiagLog.add('account', '建立游客会话失败：' + (e instanceof Error ? e.message : ''));
      return false;
    }
  }

  private static fmtTokens(n: number): string {
    const v: number = Math.max(0, Math.trunc(n));
    if (v >= 10000) {
      const w: number = v / 10000;
      return (Math.abs(w - Math.round(w)) < 0.05 ? w.toFixed(0) : w.toFixed(1)) + '万';
    }
    return String(v);
  }

  static async refreshAll(): Promise<void> {
    AppStorage.setOrCreate<boolean>('accLoading', true);
    // 先尝试拉 /users/me；401 或无会话则建匿名游客会话再拉
    try {
      await AccountApi.refreshProfileAndQuota();
      DiagLog.add('account', '已恢复现有会话登录态');
    } catch (e) {
      const code: number = e instanceof ApiException ? (e as ApiException).code : -1;
      if (code === 401) {
        // 仅服务端明确判定会话失效（401）时才清除 Cookie 并重建游客会话
        AccountApi.cookies.delete('ai_movie_session');
        AccountApi.saveCookies();
        const ok: boolean = await AccountApi.ensureGuestSession();
        if (ok) {
          try {
            await AccountApi.refreshProfileAndQuota();
          } catch (e2) {
            DiagLog.add('account', '游客资料拉取失败');
          }
        }
      } else if (code === -1) {
        // 网络异常绝不能清掉本地会话：保留 Cookie，等网络恢复后仍保持登录
        DiagLog.add('account', '网络异常，保留本地登录会话');
      }
    }
    AppStorage.setOrCreate<boolean>('accReady', true);
    AppStorage.setOrCreate<boolean>('accLoading', false);
    await Promise.all([
      AccountApi.refreshPlaylistCount(),
      AccountApi.refreshNoticeUnread()
    ]);
  }

  private static async refreshProfileAndQuota(): Promise<void> {
    const me = await AccountApi.req('GET', '/v1/users/me');
    const id: string = me.str('id', '');
    const name: string = me.str('display_name', '搜剧用户');
    const authed: boolean = me.bool('authenticated', false);
    const avatarUrl: string = me.str('avatar.url', '');
    const avatarIcon: string = me.str('avatar.level_icon_key', 'lianqi-1');
    AppStorage.setOrCreate<string>('accUserId', id);
    AppStorage.setOrCreate<string>('accName', name);
    AppStorage.setOrCreate<boolean>('accAuthed', authed);
    AppStorage.setOrCreate<string>('accAvatarUrl', avatarUrl);
    AppStorage.setOrCreate<string>('accAvatarIcon', avatarIcon);
    DiagLog.add('account', `已获取用户资料 name=${name} authed=${authed}`);

    const q = await AccountApi.req('GET', '/v1/users/me/quota?view=summary');
    const role: string = q.str('role', 'guest');
    const levelTitle: string = q.str('level_title', '练气1层');
    const iconKey: string = q.str('level_icon_key', avatarIcon.length > 0 ? avatarIcon : 'lianqi-1');
    const growth: number = q.num('growth', 0);
    const curG: number = q.num('current_level_growth', 0);
    const nextG: number = q.num('next_level_growth', 0);
    let progress: number = q.num('level_progress', -1);
    if (progress < 0) {
      progress = nextG > curG ? (growth - curG) / (nextG - curG) : 1;
    }
    progress = Math.max(0, Math.min(1, progress));
    const pct: number = Math.round(progress * 100);
    const remainTokens: number = q.num('remaining_tokens', 0);
    const limitTokens: number = q.num('base_limit_tokens', q.num('limit_tokens', 0));
    const nextTitle: string = q.str('economy.progression.next_level.title', q.str('next_level_title', ''));
    const remG: number = q.num('economy.progression.next_level.remaining_growth', Math.max(0, nextG - growth));
    const estDays: number = q.num('economy.progression.next_level.estimated_active_days', 0);
    const estInvites: number = q.num('economy.progression.next_level.estimated_invites', 0);

    // 官方升级预测文案（与官方 Ce() 一致）
    let proj: string = '';
    if (!authed && role === 'guest') {
      proj = '登录正式账号同步成长与片单权益 ›';
    } else if (remG <= 0 && nextTitle.length > 0) {
      proj = nextTitle.length > 0 ? `即将升级至 ${nextTitle}` : '已解锁当前全部成长权益';
    } else {
      const parts: string[] = [];
      if (estDays > 0) {
        parts.push(`约${estDays}天后升级`);
      }
      if (estInvites > 0) {
        parts.push('或邀请' + (estInvites === 1 ? '一位' : `${estInvites}位`) + '好友');
      }
      proj = `还差${remG}成长` + (parts.length > 0 ? ` · ${parts.join(' / ')}` : '');
    }

    AppStorage.setOrCreate<string>('accRole', role);
    AppStorage.setOrCreate<string>('accLevelTitle', levelTitle);
    AppStorage.setOrCreate<string>('accIconKey', iconKey);
    AppStorage.setOrCreate<number>('accGrowth', growth);
    AppStorage.setOrCreate<string>('accGrowthText', String(growth));
    AppStorage.setOrCreate<number>('accGrowthPct', pct);
    AppStorage.setOrCreate<string>('accTokensText', AccountApi.fmtTokens(remainTokens));
    AppStorage.setOrCreate<number>('accRemainTokens', remainTokens);
    AppStorage.setOrCreate<string>('accBaseLimitText', AccountApi.fmtTokens(limitTokens));
    AppStorage.setOrCreate<string>('accNextTitle', nextTitle);
    AppStorage.setOrCreate<string>('accProjText', proj);
    AppStorage.setOrCreate<string>('accSubText', authed ? ('账号使用中 · ' + levelTitle) : '登录后同步成长进度与官方片单');
  }

  static async login(account: string, password: string): Promise<void> {
    const body: Record<string, Object> = {};
    body['account'] = account.trim();
    body['password'] = password;
    await AccountApi.req('POST', '/v1/users/password/login', body, false);
    DiagLog.add('login', '密码登录接口调用成功，刷新资料');
    await AccountApi.refreshAll();
    const authed: boolean = AppStorage.get<boolean>('accAuthed') ?? false;
    if (!authed) {
      throw new ApiException(401, '登录后未确认到正式账号会话，请检查账号密码');
    }
  }

  static async loadCaptcha(): Promise<CaptchaInfo> {
    const body: Record<string, Object> = {};
    const r = await AccountApi.req('POST', '/v1/users/captcha', body, false);
    const cid: string = r.str('challenge_id', '');
    const svg: string = r.str('image_svg', '');
    const out: CaptchaInfo = { challengeId: cid, svgDataUri: '' };
    if (svg.length > 0) {
      const bytes: Uint8Array = new util.TextEncoder().encodeInto(svg);
      out.svgDataUri = 'data:image/svg+xml;base64,' + new util.Base64Helper().encodeToStringSync(bytes);
    }
    return out;
  }

  static async register(account: string, password: string, inviteCode: string, challengeId: string, answer: string): Promise<void> {
    const cap: Record<string, Object> = {};
    cap['challenge_id'] = challengeId;
    cap['answer'] = answer;
    const body: Record<string, Object> = {};
    body['account'] = account.trim();
    body['password'] = password;
    body['captcha'] = cap;
    if (inviteCode.trim().length > 0) {
      body['invite_code'] = inviteCode.trim();
    }
    await AccountApi.req('POST', '/v1/users/password/register', body, false);
    DiagLog.add('register', '账号注册成功，刷新会话');
    await AccountApi.refreshAll();
  }

  static async logout(): Promise<void> {
    try {
      const body: Record<string, Object> = {};
      await AccountApi.req('POST', '/v1/users/logout', body, true);
    } catch (e) {
      // 即使服务端退出失败，本地也清除 Cookie
    }
    AccountApi.cookies.clear();
    AccountApi.saveCookies();
    AppStorage.setOrCreate<boolean>('accAuthed', false);
    AppStorage.setOrCreate<number>('accPlaylistCount', 0);
    DiagLog.add('account', '用户退出登录，已清除本地会话');
    await AccountApi.refreshAll();
  }

  // ===== 片单与收藏 =====
  private static pickVideoId(n: JsonNode): string {
    const cands: string[] = [
      n.str('target_id', ''),
      n.str('variant_id', ''),
      n.str('card.variant_id', ''),
      n.str('card.id', ''),
      n.str('id', '')
    ];
    for (let i = 0; i < cands.length; i++) {
      if (cands[i].startsWith('av_') || cands[i].startsWith('aw_')) {
        return cands[i];
      }
    }
    for (let i = 0; i < cands.length; i++) {
      if (cands[i].length > 0 && !cands[i].startsWith('playlist_item_') && !cands[i].startsWith('user_')) {
        return cands[i];
      }
    }
    return '';
  }

  static async getFavorites(): Promise<SimpleItem[]> {
    const r = await AccountApi.req('GET', '/v1/users/me/favorites?limit=50');
    const nodes: JsonNode[] = r.nodes('items');
    const out: SimpleItem[] = [];
    for (let i = 0; i < nodes.length; i++) {
      const n = nodes[i];
      const id: string = AccountApi.pickVideoId(n);
      const title: string = n.str('title', n.str('card.title', '未命名影片'));
      const poster: string = n.str('poster_url', n.str('card.poster_url', ''));
      const year: string = n.str('year', n.str('display.year', ''));
      const badge: string = n.str('remarks', n.str('card.remarks', n.str('display.remarks', '')));
      const sub: string = year.length > 0 ? (year + (badge.length > 0 ? ' · ' + badge : '')) : badge;
      if (id.length > 0 && title.length > 0) {
        out.push({ id, title, posterUrl: poster, sub, badge: '' });
      }
    }
    return out;
  }

  private static parsePlaylistList(r: JsonNode): PlaylistSummary[] {
    let key: string = 'data';
    if (r.nodes('data').length === 0) {
      if (r.nodes('playlists').length > 0) {
        key = 'playlists';
      } else {
        key = 'items';
      }
    }
    const nodes: JsonNode[] = r.nodes(key);
    const out: PlaylistSummary[] = [];
    for (let i = 0; i < nodes.length; i++) {
      const n = nodes[i];
      const posters: string[] = n.path('cover.posters') !== null ? (n.path('cover.posters')?.asStringArray() ?? []) : [];
      const pUrl: string = n.str('cover.poster_url', '');
      if (posters.length === 0 && pUrl.length > 0) {
        posters.push(pUrl);
      }
      out.push({
        id: n.str('id', ''),
        title: n.str('title', '未命名片单'),
        description: n.str('description', ''),
        posterUrl: posters.length > 0 ? posters[0] : pUrl,
        posters,
        count: n.num('item_count', 0),
        ownerName: n.str('owner.display_name', ''),
        visibility: n.str('visibility', 'only_self'),
        privatePassword: n.str('private_password', '')
      });
    }
    return out.filter((p: PlaylistSummary): boolean => p.id.length > 0);
  }

  static async getMyPlaylists(saved: boolean = false): Promise<PlaylistSummary[]> {
    const path: string = saved ? '/v1/users/me/playlists/saved?kind=movies&limit=30&offset=0'
      : '/v1/users/me/playlists?kind=movies&limit=30&offset=0';
    const r = await AccountApi.req('GET', path);
    return AccountApi.parsePlaylistList(r);
  }

  static async getExplorePlaylists(sort: string = 'hot', shareCode: string = ''): Promise<PlaylistSummary[]> {
    let path: string = '/v1/playlists/explore?limit=24&offset=0&sort=' + encodeURIComponent(sort === 'latest' ? 'latest' : 'hot');
    if (shareCode.trim().length > 0) {
      path += '&share_code=' + encodeURIComponent(shareCode.trim().toUpperCase());
    }
    const r = await AccountApi.req('GET', path);
    return AccountApi.parsePlaylistList(r);
  }

  static async getPlaylistItems(id: string): Promise<SimpleItem[]> {
    const path: string = '/v1/playlists/' + encodeURIComponent(id) + '?items_limit=50';
    const r = await AccountApi.req('GET', path, undefined, true);
    const nodes: JsonNode[] = r.nodes('items');
    const out: SimpleItem[] = [];
    for (let i = 0; i < nodes.length; i++) {
      const n = nodes[i];
      const vid: string = AccountApi.pickVideoId(n);
      const title: string = n.str('title', '未命名影片');
      const poster: string = n.str('poster_url', '');
      const year: string = n.str('display.year', '');
      const remark: string = n.str('display.remarks', '');
      const area: string = n.str('display.area', '');
      const subParts: string[] = [];
      if (year.length > 0) {
        subParts.push(year);
      }
      if (area.length > 0) {
        subParts.push(area);
      }
      out.push({
        id: vid,
        title,
        posterUrl: poster,
        sub: subParts.join(' · '),
        badge: remark
      });
    }
    return out.filter((it: SimpleItem): boolean => it.id.length > 0);
  }

  // 收藏云端同步：官方新版走 POST /v1/users/me/library/sync 的 outbox 操作（旧 /favorites REST 已 404）
  private static async syncLibraryOp(type: string, variantId: string, fav: SimpleItem | null): Promise<void> {
    const opId: string = 'fav_' + util.generateRandomUUID(false);
    const op: Record<string, Object> = {};
    op['op_id'] = opId;
    op['type'] = type;
    op['variant_id'] = variantId;
    if (type === 'favorite_upsert') {
      const payload: Record<string, Object> = {};
      payload['variant_id'] = variantId;
      if (fav !== null) {
        payload['title'] = fav.title;
        payload['poster_url'] = fav.posterUrl;
        const kind: string = AccountApi.kindFromLabel(fav.kindLabel ?? '');
        if (kind.length > 0) {
          payload['content_kind'] = kind;
        }
        const card: Record<string, Object> = {};
        card['id'] = variantId;
        card['variant_id'] = variantId;
        card['title'] = fav.title;
        card['poster_url'] = fav.posterUrl;
        if (kind.length > 0) {
          card['content_kind'] = kind;
        }
        payload['card'] = card;
      }
      op['payload'] = payload;
    }
    const ops: Record<string, Object>[] = [op];
    const body: Record<string, Object> = {};
    body['ops'] = ops;
    await AccountApi.req('POST', '/v1/users/me/library/sync', body);
  }

  private static kindFromLabel(label: string): string {
    if (label.indexOf('电影') >= 0) {
      return 'movie';
    }
    if (label.indexOf('剧') >= 0) {
      return 'series';
    }
    if (label.indexOf('动漫') >= 0 || label.indexOf('动画') >= 0) {
      return 'anime';
    }
    if (label.indexOf('综艺') >= 0 || label.indexOf('真人秀') >= 0) {
      return 'variety';
    }
    if (label.indexOf('短剧') >= 0) {
      return 'short_drama';
    }
    if (label.indexOf('纪录片') >= 0) {
      return 'documentary';
    }
    return '';
  }

  static async pushFavoriteCloudAdd(variantId: string, fav: SimpleItem | null = null): Promise<void> {
    await AccountApi.syncLibraryOp('favorite_upsert', variantId, fav);
  }

  static async pushFavoriteCloudRemove(variantId: string): Promise<void> {
    await AccountApi.syncLibraryOp('favorite_delete', variantId, null);
  }

  // 更新片单可见性（官方 PATCH 校验要求 title 必填，同时带上 kind/description 避免清空片单信息）
  static async updatePlaylistVisibility(playlistId: string, title: string, visibility: string,
                                         passwordMode: string = 'auto', password: string = '',
                                         description: string = ''): Promise<string> {
    const body: Record<string, Object> = {};
    body['title'] = title.trim();
    body['kind'] = 'movies';
    body['description'] = description.trim();
    body['visibility'] = visibility;
    if (visibility === 'private') {
      body['password_mode'] = passwordMode === 'custom' ? 'custom' : 'auto';
      if (passwordMode === 'custom' && password.trim().length > 0) {
        body['password'] = password.trim();
      }
    }
    const r = await AccountApi.req('PATCH', '/v1/users/me/playlists/' + encodeURIComponent(playlistId), body);
    const node: JsonNode | null = r.path('playlist') !== null ? r.path('playlist') : r;
    return node !== null ? node.str('private_password', '') : '';
  }

  // 删除我创建的片单：DELETE /v1/users/me/playlists/{id}
  static async deletePlaylist(playlistId: string): Promise<void> {
    await AccountApi.req('DELETE', '/v1/users/me/playlists/' + encodeURIComponent(playlistId));
  }

  // ===== 收藏（片单对应官方收藏）与自定义片单、评论接口 =====

  // 加入/确认某影片在哪些自定义片单中：返回 playlist_id -> 是否已加入
  static async checkPlaylistMemberships(playlistIds: string[], targetId: string): Promise<Record<string, boolean>> {
    const result: Record<string, boolean> = {};
    if (playlistIds.length === 0 || targetId.length === 0) {
      return result;
    }
    const t: MembershipTarget = { target_type: 'variant', target_id: targetId };
    const targetsArr: MembershipTarget[] = [t];
    const body: Record<string, Object> = {};
    body['playlist_ids'] = playlistIds.slice(0, 50);
    body['targets'] = targetsArr;
    try {
      const r = await AccountApi.req('POST', '/v1/users/me/playlists/memberships', body);
      const arr: JsonNode[] = r.nodes('data');
      for (let i = 0; i < arr.length; i++) {
        const pid: string = arr[i].str('playlist_id', '');
        const idxNode: JsonNode | null = arr[i].path('target_indexes');
        const idxCount: number = idxNode !== null ? (idxNode.asList()?.length ?? 0) : 0;
        if (pid.length > 0) {
          result[pid] = idxCount > 0;
        }
      }
    } catch (e) {
      DiagLog.add('playlist', '查询片单加入状态失败：' + (e instanceof Error ? e.message : ''));
    }
    return result;
  }

  static async createPlaylist(title: string): Promise<PlaylistSummary> {
    return AccountApi.createPlaylistWithOptions(title, '', 'only_self', 'auto', '');
  }

  static async createPlaylistWithOptions(title: string, description: string, visibility: string,
                                         passwordMode: string = 'auto', password: string = ''): Promise<PlaylistSummary> {
    const body: Record<string, Object> = {};
    body['title'] = title.trim();
    if (description.trim().length > 0) {
      body['description'] = description.trim();
    }
    body['kind'] = 'movies';
    body['visibility'] = visibility;
    if (visibility === 'private') {
      body['password_mode'] = passwordMode === 'custom' ? 'custom' : 'auto';
      if (passwordMode === 'custom' && password.trim().length > 0) {
        body['password'] = password.trim();
      }
    }
    const r = await AccountApi.req('POST', '/v1/users/me/playlists', body);
    const node: JsonNode | null = r.path('playlist') !== null ? r.path('playlist') : r;
    if (node !== null) {
      const posters: string[] = node.path('cover.posters') !== null ? (node.path('cover.posters')?.asStringArray() ?? []) : [];
      const pUrl: string = node.str('cover.poster_url', '');
      if (posters.length === 0 && pUrl.length > 0) {
        posters.push(pUrl);
      }
      return {
        id: node.str('id', ''),
        title: node.str('title', title),
        description: node.str('description', description),
        posterUrl: posters.length > 0 ? posters[0] : pUrl,
        posters,
        count: node.num('item_count', 0),
        ownerName: node.str('owner.display_name', ''),
        visibility: node.str('visibility', visibility),
        privatePassword: node.str('private_password', '')
      };
    }
    return { id: '', title, description, posterUrl: '', posters: [], count: 0, ownerName: '', visibility };
  }

  // 生成/获取片单分享链接（对齐安卓版 POST /v1/playlists/{id}/share-link，无请求体）
  static async createPlaylistShareLink(playlistId: string): Promise<PlaylistShareLinkInfo> {
    const r = await AccountApi.req('POST', '/v1/playlists/' + encodeURIComponent(playlistId) + '/share-link', {}, true, 20000);
    const shortUrl: string = r.str('short_url', r.str('share_url', ''));
    return {
      playlistId: r.str('playlist_id', playlistId),
      shareUrl: r.str('share_url', shortUrl),
      shortUrl: shortUrl,
      inviteCode: r.str('invite_code', '')
    };
  }

  // 我的邀请/分享信息：code（AI 开头分享码，游客为空）与 short_url
  static async getInviteInfo(): Promise<InviteInfo> {
    const r = await AccountApi.req('GET', '/v1/users/me/invite', undefined, true, 18000);
    const code: string = r.str('code', '').trim().toUpperCase();
    const shortUrl: string = r.str('short_url', '');
    const shareUrl: string = r.str('share_url', '');
    return { code, shortUrl, shareUrl };
  }

  // 验证好友分享码（POST /v1/users/invite/open），返回 attributed
  static async openInviteCode(code: string): Promise<boolean> {
    const body: Record<string, Object> = {};
    body['invite_code'] = code.trim().toUpperCase();
    const r = await AccountApi.req('POST', '/v1/users/invite/open', body, true, 18000);
    return r.bool('attributed', false);
  }

  static async addPlaylistItem(playlistId: string, targetId: string): Promise<void> {
    const body: Record<string, Object> = {};
    body['target_type'] = 'variant';
    body['target_id'] = targetId;
    await AccountApi.req('POST', '/v1/users/me/playlists/' + encodeURIComponent(playlistId) + '/items', body);
  }

  private static parseOneComment(n: JsonNode): CommentItem | null {
    let bodyTxt: string = n.str('content', '');
    if (bodyTxt.length === 0) {
      bodyTxt = n.str('body', n.str('text', ''));
    }
    if (bodyTxt.length === 0) {
      return null;
    }
    let author: string = n.str('author.nickname', n.str('author.display_name', n.str('user.nickname', n.str('user.display_name', ''))));
    if (author.length === 0) {
      author = n.str('author_name', n.str('nickname', '剧友'));
    }
    const created: string = n.str('created_at', '');
    const repliesRaw: JsonNode[] = n.nodes('replies');
    const replyItems: CommentItem[] = [];
    for (let r: number = 0; r < repliesRaw.length && r < 2; r++) {
      const sub: CommentItem | null = AccountApi.parseOneComment(repliesRaw[r]);
      if (sub !== null) {
        if (!sub.replyToName) {
          sub.replyToName = '';
        }
        replyItems.push(sub);
      }
    }
    return {
      id: n.str('id', ''),
      author,
      body: bodyTxt,
      timeText: relTimeText(created),
      likeCount: n.num('up_count', n.num('like_count', 0)),
      liked: n.str('viewer_reaction', '') === 'up' || n.bool('is_liked', false),
      avatarUrl: n.str('author.avatar_url', ''),
      levelTitle: n.str('metadata.level_title', ''),
      levelKey: n.str('metadata.level_icon_key', ''),
      lineLabel: n.str('metadata.playback_context.line_label', ''),
      episodeLabel: n.str('metadata.playback_context.episode_label', '正片'),
      posSec: n.num('metadata.playback_context.position_seconds', -1),
      epId: n.str('metadata.playback_context.episode_id', ''),
      replyCount: n.num('reply_count', replyItems.length),
      replyToName: n.str('reply_to_nickname', n.str('reply_to_author.nickname', n.str('parent.author.nickname', ''))),
      replies: replyItems
    };
  }

  // 官方评论列表（按 variant_id 拉取当前集公开评论，附带楼中楼回复预览）
  static async getVariantComments(variantId: string, limit: number = 30): Promise<CommentPage> {
    const path: string = '/v1/comments?variant_id=' + encodeURIComponent(variantId) +
      '&limit=' + limit + '&sort=latest&include_folded=false&include_total=true&include_folded_count=false&reply_preview_limit=2&offset=0';
    const r = await AccountApi.req('GET', path);
    const arr: JsonNode[] = r.nodes('results');
    const items: CommentItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const it: CommentItem | null = AccountApi.parseOneComment(arr[i]);
      if (it !== null) {
        if (it.id.length === 0) {
          it.id = String(i);
        }
        items.push(it);
      }
    }
    const total: number = r.num('total_count', r.num('total', items.length));
    return { total, items };
  }

  // 发表评论/回复（官方 POST /v1/comments，需会话 Cookie；parentId 非空时传 parent_comment_id）
  static async postComment(variantId: string, text: string, parentId: string = ''): Promise<void> {
    const body: Record<string, Object> = {};
    body['variant_id'] = variantId;
    body['body'] = text.trim();
    body['external_comment_id'] = 'hm_' + Date.now().toString() + '_' + Math.floor(Math.random() * 100000).toString();
    const playbackCtx: Record<string, Object> = {};
    playbackCtx['surface'] = 'player_page';
    body['playback_context'] = playbackCtx;
    if (parentId.length > 0) {
      body['parent_comment_id'] = parentId;
    }
    await AccountApi.req('POST', '/v1/comments', body, true, 20000);
  }

  // 点赞 / 取消点赞评论（官方 POST/DELETE /v1/comments/{id}/reactions）
  static async reactComment(commentId: string, like: boolean): Promise<void> {
    const path: string = '/v1/comments/' + encodeURIComponent(commentId) + '/reactions';
    if (like) {
      const body: Record<string, Object> = {};
      body['reaction'] = 'up';
      await AccountApi.req('POST', path, body, true, 15000);
    } else {
      await AccountApi.req('DELETE', path, undefined, true, 15000);
    }
  }

  // 官方「猜你喜欢」：POST /v1/recommendations/similar（method: co_watch=观众也看过 / content_tags=相似影片）
  static async getSimilarCards(workId: string, method: string, limit: number = 30): Promise<Record<string, string>[]> {
    const body: Record<string, Object> = {};
    body['workId'] = workId;
    body['method'] = method;
    body['limit'] = limit;
    body['excludeWorkIds'] = [];
    const r = await AccountApi.req('POST', '/v1/recommendations/similar', body, true, 18000);
    const arr: JsonNode[] = r.nodes('items');
    const out: Record<string, string>[] = [];
    for (let i = 0; i < arr.length; i++) {
      const n: JsonNode = arr[i];
      const title: string = n.str('title', '');
      const vid: string = n.str('variantId', n.str('variant_id', ''));
      if (title.length === 0 || vid.length === 0) {
        continue;
      }
      const kind: string = n.str('contentKind', n.str('content_kind', ''));
      const item: Record<string, string> = {
        'id': vid,
        'workId': n.str('workId', n.str('work_id', '')),
        'title': title,
        'posterUrl': n.str('posterUrl', n.str('poster_url', '')),
        'kind': kind,
        'kindLabel': kindLabelOf(kind)
      };
      out.push(item);
    }
    return out;
  }

  // 官方播放体验反馈：POST /v1/reports/batch（批量事件上报，6 个预设 issue_type）
  static async submitPlaybackFeedback(variantId: string, title: string, issueType: string, issueText: string): Promise<void> {
    const idem: string = 'client:feedback:v1:' + Date.now().toString() + '-' + Math.floor(Math.random() * 1000000000).toString();
    const meta: Record<string, Object> = {};
    meta['feedback'] = 'issue';
    meta['issue_type'] = issueType;
    if (issueText.trim().length > 0) {
      meta['issue_text'] = issueText.trim();
    }
    meta['client'] = 'harmony_native';
    const ev: Record<string, Object> = {};
    ev['type'] = 'playback_feedback';
    ev['event_id'] = idem;
    ev['idempotency_key'] = idem;
    ev['variant_id'] = variantId;
    ev['surface'] = 'player_page';
    ev['query'] = title;
    ev['issue_type'] = issueType;
    ev['issue_text'] = issueText.trim();
    ev['metadata'] = meta;
    const body: Record<string, Object> = {};
    body['events'] = [ev];
    await AccountApi.req('POST', '/v1/reports/batch', body, true, 15000);
  }

  private static async refreshPlaylistCount(): Promise<void> {
    const authed: boolean = AppStorage.get<boolean>('accAuthed') ?? false;
    if (!authed) {
      AppStorage.setOrCreate<number>('accPlaylistCount', -1);
      return;
    }
    try {
      const mine: PlaylistSummary[] = await AccountApi.getMyPlaylists(false);
      AppStorage.setOrCreate<number>('accPlaylistCount', mine.length);
    } catch (e) {
      AppStorage.setOrCreate<number>('accPlaylistCount', -1);
    }
  }

  // ===== 扫码登录 =====
  static async qrInspect(qrId: string): Promise<QrInspectInfo> {
    const body: Record<string, Object> = {};
    body['action'] = 'inspect';
    body['id'] = qrId;
    const r = await AccountApi.req('POST', '/v1/users/qr-login', body, true);
    return {
      state: r.str('state', ''),
      clientType: r.str('clientType', r.str('client_type', 'web')),
      message: r.str('message', '')
    };
  }

  static async qrAction(action: string, qrId: string): Promise<string> {
    const body: Record<string, Object> = {};
    body['action'] = action;
    body['id'] = qrId;
    const r = await AccountApi.req('POST', '/v1/users/qr-login', body, true);
    return r.str('state', '');
  }

  // ===== 邀请与分享 =====
  static async getShareLink(): Promise<string> {
    try {
      const r = await AccountApi.req('GET', '/v1/users/me/invite');
      const shortUrl: string = r.str('short_url', r.str('share_url', ''));
      const code: string = r.str('code', '');
      if (shortUrl.length > 0) {
        if (code.length > 0 && shortUrl.indexOf('?') < 0 && shortUrl.indexOf(code) < 0) {
          return shortUrl + '?invite=' + encodeURIComponent(code);
        }
        return shortUrl;
      }
    } catch (e) {
      DiagLog.add('share', '获取邀请链接失败，使用默认官网地址');
    }
    return 'https://bpz3.app';
  }

  // ===== 站内通知 =====
  static async getNotices(): Promise<NoticeItem[]> {
    const r = await AccountApi.req('GET', '/v1/announcements/manifest', undefined, false);
    const nodes: JsonNode[] = r.nodes('items');
    const out: NoticeItem[] = [];
    for (let i = 0; i < nodes.length; i++) {
      const n = nodes[i];
      out.push({
        id: n.str('id', String(i)),
        title: n.str('title', '站内通知'),
        summary: n.str('summary', ''),
        body: n.str('body', ''),
        date: n.str('updated_at', n.str('starts_at', '')).substring(0, 10)
      });
    }
    return out;
  }

  static async refreshNoticeUnread(): Promise<void> {
    try {
      const list: NoticeItem[] = await AccountApi.getNotices();
      if (list.length === 0) {
        AppStorage.setOrCreate<boolean>('accUnreadNotice', false);
        return;
      }
      let lastId: string = '';
      try {
        if (AccountApi.pref !== null) {
          lastId = str(AccountApi.pref.getSync('last_notice_id', ''));
        }
      } catch (e) {
        lastId = '';
      }
      AppStorage.setOrCreate<boolean>('accUnreadNotice', list[0].id !== lastId);
    } catch (e) {
      AppStorage.setOrCreate<boolean>('accUnreadNotice', false);
    }
  }

  static markNoticesRead(firstId: string): void {
    AppStorage.setOrCreate<boolean>('accUnreadNotice', false);
    try {
      if (AccountApi.pref !== null) {
        AccountApi.pref.putSync('last_notice_id', firstId);
        AccountApi.pref.flush();
      }
    } catch (e) {
      // 忽略
    }
  }

  // ===== AI 会话历史 =====
  static async getThreads(): Promise<ThreadSummary[]> {
    const r = await AccountApi.req('GET', '/v1/threads?limit=30');
    const list: JsonNode[] = r.nodes('data');
    const out: ThreadSummary[] = [];
    for (let i = 0; i < list.length; i++) {
      const n = list[i];
      if (n.str('status', 'active') === 'archived') {
        continue;
      }
      out.push({
        id: n.str('id', ''),
        title: n.str('title', '未命名会话'),
        updatedAt: n.str('updated_at', n.str('last_message_at', n.str('created_at', ''))).substring(0, 10),
        snippet: n.str('summary', n.str('preview', ''))
      });
    }
    return out.filter((t: ThreadSummary): boolean => t.id.length > 0);
  }

  // 删除（归档）官方 AI 会话：与网页端一致走 /v1/threads/archive 批量归档接口
  static async deleteThread(threadId: string): Promise<void> {
    const body: Record<string, Object> = {};
    body['thread_ids'] = [threadId];
    await AccountApi.req('POST', '/v1/threads/archive', body, true);
  }

  // 批量删除（归档）官方 AI 会话，单次最多 100 条，自动分批
  static async deleteThreads(threadIds: string[]): Promise<void> {
    for (let i = 0; i < threadIds.length; i += 100) {
      const chunk: string[] = threadIds.slice(i, i + 100);
      const body: Record<string, Object> = {};
      body['thread_ids'] = chunk;
      await AccountApi.req('POST', '/v1/threads/archive', body, true);
    }
  }

  static async getThreadMessages(threadId: string): Promise<ChatLine[]> {
    const path: string = '/v1/threads/' + encodeURIComponent(threadId) + '/messages?limit=50';
    const r = await AccountApi.req('GET', path);
    let arr: JsonNode[] = r.nodes('messages');
    if (arr.length === 0) {
      arr = r.nodes('items');
    }
    if (arr.length === 0) {
      arr = r.nodes('data');
    }
    const out: ChatLine[] = [];
    for (let i = 0; i < arr.length; i++) {
      const n = arr[i];
      const role: string = n.str('role', n.str('type', ''));
      let text: string = n.str('content_text', n.str('content', n.str('text', '')));
      if (text.length === 0) {
        text = n.str('content.text', n.str('prompt', n.str('query', '')));
      }
      if (text.length > 0) {
        out.push({ role, text });
      }
    }
    return out;
  }

  // 供 AI 聊天接口复用统一 Cookie 会话与 HMAC 签名请求（返回原始 JSON 根节点）
  static async aiHttp(method: string, pathAndQuery: string, body?: Record<string, Object>, timeoutMs: number = 90000): Promise<JsonNode> {
    return AccountApi.req(method, pathAndQuery, body, true, timeoutMs);
  }

  // ===== 个人资料 / 账号安全（与官方网页端接口一致） =====
  static async updateNickname(name: string): Promise<void> {
    const le: string = name.trim();
    if (le.length < 2) {
      throw new ApiException(-1, '昵称至少 2 个字符');
    }
    if (le.length > 32) {
      throw new ApiException(-1, '昵称最多 32 个字符');
    }
    const b1: Record<string, Object> = {};
    b1['nickname'] = le;
    try {
      await AccountApi.req('PATCH', '/v1/users/me', b1, true);
    } catch (e1) {
      const b2: Record<string, Object> = {};
      b2['display_name'] = le;
      await AccountApi.req('PATCH', '/v1/users/me', b2, true);
    }
    await AccountApi.refreshAll();
    DiagLog.add('account', '个人资料昵称已更新为 ' + le);
  }

  static async changePassword(newPassword: string): Promise<void> {
    if (newPassword.length < 8) {
      throw new ApiException(-1, '新密码至少 8 个字符');
    }
    const body: Record<string, Object> = {};
    body['new_password'] = newPassword;
    await AccountApi.req('PATCH', '/v1/users/me/password', body, true);
    DiagLog.add('account', '账号密码已修改');
  }

  static async restoreDefaultAvatar(): Promise<void> {
    await AccountApi.req('DELETE', '/v1/users/me/avatar', undefined, true);
    await AccountApi.refreshAll();
    DiagLog.add('account', '已恢复默认头像');
  }

  // ===== 青少年与内容显示（官方 /v1/users/me/preferences） =====
  static async getContentPrefs(): Promise<OfficialContentPrefs> {
    const r = await AccountApi.req('GET', '/v1/users/me/preferences', undefined, true);
    const prefsRec: Record<string, Object> = {};
    const rawPrefNode: JsonNode | null = r.get('preferences');
    if (rawPrefNode !== null) {
      const m: Record<string, Object> | null = rawPrefNode.asRecord();
      if (m !== null) {
        Object.keys(m).forEach((k: string): void => {
          prefsRec[k] = m[k];
        });
      }
    }
    return {
      youthMode: r.bool('youth_mode_enabled', false),
      foldingDisabled: r.bool('content_folding_disabled', false),
      prefsMap: prefsRec
    };
  }

  static async updateContentPrefs(youthMode: boolean, foldingDisabled: boolean, prefsMap: Record<string, Object>): Promise<void> {
    const body: Record<string, Object> = {};
    body['preferences'] = prefsMap;
    body['youth_mode_enabled'] = youthMode;
    body['content_folding_disabled'] = foldingDisabled;
    await AccountApi.req('PUT', '/v1/users/me/preferences', body, true);
    DiagLog.add('settings', `官方内容偏好已同步 youth=${youthMode} foldingDisabled=${foldingDisabled}`);
  }

  // ===== 检查更新（官方 /v1/app-updates/check 与官方下载页） =====
  static async checkAppUpdate(versionCode: number): Promise<AppUpdateResult> {
    const path: string = '/v1/app-updates/check?platform=android&channel=stable' +
      '&package_name=com.JX.souju&version_code=' + versionCode +
      '&sdk_int=34&abi=arm64-v8a&signer_sha256=0000000000000000000000000000000000000000000000000000000000000000';
    const r: JsonNode = await AccountApi.req('GET', path, undefined, false, 12000);
    const avail: boolean = r.bool('update_available', false);
    const reqFlag: boolean = r.bool('required', false);
    const reason: string = r.str('reason', '');
    const verName: string = r.str('release.version_name', '');
    const changelog: string = r.str('release.changelog', '');
    let summary: string = '';
    if (avail) {
      summary = '发现新版本 ' + verName + (reqFlag ? '（必要更新）' : '');
    } else if (reason === 'up_to_date') {
      summary = '已是最新版本，您可以继续使用当前版本。';
    } else if (reason === 'no_compatible_release') {
      summary = '暂时没有适合当前设备的更新，您也可前往官方下载页查看最新安装包。';
    } else if (reason === 'signer_mismatch') {
      summary = '当前鸿蒙包与官方安卓更新渠道签名不同，可前往官方下载页查看最新版本。';
    } else {
      summary = '检查完成，可前往官方下载页确认最新发布版本。';
    }
    return {
      updateAvailable: avail,
      required: reqFlag,
      reason: reason,
      versionName: verName,
      changelog: changelog,
      summary: summary
    };
  }
}
