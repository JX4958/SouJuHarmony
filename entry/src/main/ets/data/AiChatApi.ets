// 搜剧影视 官方「AI智能搜索」聊天接口层：快速模式（fast_v3）与智能模式（yingji/movie-agent）多轮追问。
// 返回结构按官方 bundle（movie-search-thread）1:1 兼容解析，不渲染任何广告位（movie 卡片与 resultGroups 均为真实影片结果）。
import { AccountApi, PlaylistSummary, ThreadSummary } from './AccountApi';
import { JsonNode } from '../common/JsonUtil';
import { DiagLog } from './DiagLog';

export interface AiMovieItem {
  id: string;        // variant_id（av_...），可直接用于详情页与播放
  workId: string;
  title: string;
  posterUrl: string;
  year: number;
  kindLabel: string; // 电影 / 短剧 / 剧集 / 动漫 等
  genres: string[];  // 类型标签（前几个）
  area: string;
  language: string;
}

export interface AiResultGroup {
  key: string;
  label: string;
  count: number;
  items: AiMovieItem[];
}

export interface AiTurnResult {
  replyText: string;     // AI 文本回复（已清洗 Markdown 加粗符号）
  summary: string;       // 结果摘要
  groups: AiResultGroup[];
  totalCount: number;    // 相关结果总数（约 N）
  tokensUsed: number;    // 本次消耗词元（-1 表示未同步）
  responseId: string;    // 下一轮 previous_response_id
  threadId: string;      // 官方会话 ID
  followUps: string[];   // 推荐追问提示
}

export interface HistoryMessageItem {
  role: string;
  text: string;
  responseId: string;
}

function cleanText(t: string): string {
  let s: string = t;
  // 去除官方偶发的内部协议标记与 Markdown 加粗符号
  s = s.replace(/<[^>]*DSML[^>]*>/g, '');
  s = s.replace(/\*\*/g, '');
  return s.trim();
}

function kindToLabel(kind: string, genres: string[]): string {
  if (kind === 'movie' || kind === 'film') {
    return '电影';
  }
  if (kind === 'short_drama' || kind === 'short' || kind === 'drama_short') {
    return '短剧';
  }
  if (kind === 'tv' || kind === 'series' || kind === 'drama' || kind === 'tv_series') {
    return '剧集';
  }
  if (kind === 'anime' || kind === 'animation') {
    return '动漫';
  }
  if (kind === 'variety') {
    return '综艺';
  }
  if (kind === 'documentary') {
    return '纪录片';
  }
  if (kind.length > 0 && kind.indexOf('_') < 0 && /[一-龥]/.test(kind)) {
    return kind;
  }
  for (let i = 0; i < genres.length; i++) {
    const g: string = genres[i];
    if (g === '短剧' || g === '电影' || g === '动漫' || g === '剧集' || g === '电视剧' || g === '综艺' || g === '纪录片') {
      return g === '电视剧' ? '剧集' : g;
    }
  }
  return '影片';
}

function parseMovie(n: JsonNode): AiMovieItem | null {
  const id: string = n.str('id', n.str('variant_id', n.str('selected_variant_id', n.str('target_id', ''))));
  const title: string = n.str('title', n.str('name', ''));
  if (id.length === 0 || title.length === 0) {
    return null;
  }
  const genres: string[] = [];
  const gs: JsonNode[] = n.nodes('genres');
  for (let i = 0; i < gs.length && genres.length < 4; i++) {
    const g: string = gs[i].asString('').trim();
    if (g.length > 0 && genres.indexOf(g) < 0) {
      genres.push(g);
    }
  }
  // 部分接口 tags 字段存标签
  if (genres.length === 0) {
    const ts: JsonNode[] = n.nodes('tags');
    for (let i = 0; i < ts.length && genres.length < 4; i++) {
      const g: string = ts[i].asString('').trim();
      if (g.length > 0) {
        genres.push(g);
      }
    }
  }
  return {
    id,
    workId: n.str('work_id', ''),
    title,
    posterUrl: n.str('poster_url', n.str('posterUrl', n.str('cover', n.str('pic', '')))),
    year: n.num('year', 0),
    kindLabel: kindToLabel(n.str('content_kind', n.str('kind', n.str('type', ''))), genres),
    genres,
    area: n.str('area', ''),
    language: n.str('language', '')
  };
}

function parseGroups(root: JsonNode, snakeCase: boolean, fallbackCards: AiMovieItem[]): AiResultGroup[] {
  const rawKey: string = snakeCase ? 'result_groups' : 'resultGroups';
  const arr: JsonNode[] = root.nodes(rawKey);
  const out: AiResultGroup[] = [];
  for (let i = 0; i < arr.length; i++) {
    const g = arr[i];
    const items: AiMovieItem[] = [];
    const rawItems: JsonNode[] = g.nodes('items');
    for (let j = 0; j < rawItems.length; j++) {
      const it = parseMovie(rawItems[j]);
      if (it !== null) {
        items.push(it);
      }
    }
    if (items.length > 0) {
      out.push({
        key: g.str('key', 'g' + i),
        label: g.str('label', '相关结果'),
        count: g.num('count', items.length),
        items
      });
    }
  }
  // 若分组解析为空但 cards 非空，合成一个「推荐」分组
  if (out.length === 0 && fallbackCards.length > 0) {
    out.push({
      key: 'recommended',
      label: '推荐',
      count: fallbackCards.length,
      items: fallbackCards
    });
  }
  return out;
}

export class AiChatApi {
  // 发起一轮 AI 对话
  // mode: 'fast'（快速）| 'thinking'（智能）
  static async ask(query: string, mode: string, threadId: string, previousResponseId: string): Promise<AiTurnResult> {
    await AccountApi.ensureGuestSession();
    const q: string = query.trim();
    if (mode === 'fast' && previousResponseId.length === 0) {
      return AiChatApi.askFast(q, threadId);
    }
    return AiChatApi.askAgent(q, mode, threadId, previousResponseId);
  }

  private static async askFast(q: string, threadId: string): Promise<AiTurnResult> {
    let path: string = '/v1/browse/catalog?page=1&limit=20&query_mode=fast_v3&q=' + encodeURIComponent(q);
    if (threadId.length > 0) {
      path += '&thread_id=' + encodeURIComponent(threadId);
    }
    const r = await AccountApi.aiHttp('GET', path, undefined, 20000);
    const cards: AiMovieItem[] = [];
    const rawCards: JsonNode[] = r.nodes('cards');
    for (let i = 0; i < rawCards.length; i++) {
      const m = parseMovie(rawCards[i]);
      if (m !== null) {
        cards.push(m);
      }
    }
    const groups: AiResultGroup[] = parseGroups(r, true, cards);
    const respId: string = r.str('continuation.response_id', '');
    const tid: string = r.str('continuation.thread_id', threadId);
    let label: string = '综合';
    const sf: string = r.str('request.params.search_fields', '');
    if (sf === 'title') {
      label = '影片名';
    } else if (sf === 'people' || sf === 'actor' || sf === 'director') {
      label = '演员导演';
    }
    let maxGroupCount: number = cards.length;
    for (let i = 0; i < groups.length; i++) {
      if (groups[i].count > maxGroupCount) {
        maxGroupCount = groups[i].count;
      }
    }
    const summary: string = cards.length > 0
      ? `${label} · 快速找到 ${cards.length} 个与“${q}”相关的可看结果。`
      : `当前使用“${label} · 快速”，已查询片名、演员、导演和内容信息，但没有找到与“${q}”匹配的结果。可以试试“智能”模式描述剧情。`;
    DiagLog.add('ai_chat', `快速搜索「${q}」-> ${cards.length} 条结果`);
    setTimeout((): void => {
      AccountApi.refreshAll();
    }, 1500);
    return {
      replyText: summary,
      summary,
      groups,
      totalCount: maxGroupCount,
      tokensUsed: 0,
      responseId: respId,
      threadId: tid,
      followUps: cards.length > 0 ? ['只要电影版的', '推荐更高分的', '换成动漫版'] : []
    };
  }

  private static async askAgent(q: string, mode: string, threadId: string, previousResponseId: string): Promise<AiTurnResult> {
    const meta: Record<string, Object> = {};
    meta['search_mode'] = mode;
    if (mode === 'thinking') {
      meta['smart_mode'] = 'v3_forced_agent';
      meta['smart_escalation'] = 'user_requested';
      meta['fast_query'] = q;
      meta['recall_limit'] = '50';
    }
    if (threadId.length > 0) {
      meta['thread_id'] = threadId;
    }
    const movieObj: Record<string, Object> = {};
    movieObj['quality'] = 'auto';
    if (threadId.length > 0) {
      movieObj['threadId'] = threadId;
    }
    const body: Record<string, Object> = {};
    body['model'] = 'yingji/movie-agent';
    body['input'] = q;
    body['stream'] = false;
    body['metadata'] = meta;
    body['movie'] = movieObj;
    if (previousResponseId.length > 0) {
      body['previous_response_id'] = previousResponseId;
    }

    const r = await AccountApi.aiHttp('POST', '/v1/responses', body, 90000);
    const respId: string = r.str('id', '');
    const m: JsonNode | null = r.get('movie');
    const cards: AiMovieItem[] = [];
    let groups: AiResultGroup[] = [];
    let threadOut: string = r.str('metadata.thread_id', threadId);
    let resultCount: number = 0;
    const followUps: string[] = [];

    if (m !== null) {
      const rawCards: JsonNode[] = m.nodes('cards');
      for (let i = 0; i < rawCards.length; i++) {
        const item = parseMovie(rawCards[i]);
        if (item !== null) {
          cards.push(item);
        }
      }
      groups = parseGroups(m, false, cards);
      const mt: string = m.str('threadId', '');
      if (mt.length > 0) {
        threadOut = mt;
      }
      resultCount = m.num('resultCount', cards.length);
      const fu: JsonNode[] = m.nodes('followUps');
      for (let i = 0; i < fu.length && followUps.length < 4; i++) {
        const s: string = fu[i].asString('').trim();
        if (s.length > 0 && s.length <= 40) {
          followUps.push(s);
        }
      }
    }

    let reply: string = cleanText(r.str('output_text', ''));
    if (reply.length === 0) {
      reply = cards.length > 0
        ? `综合 · 为你整理了 ${groups.length > 0 ? groups[0].items.length : cards.length} 个与“${q}”相关的可看结果。`
        : `暂时没有直接匹配到与“${q}”相关的结果，可以换个说法再问我。`;
    }
    const tokensUsed: number = m !== null ? m.num('usageBreakdown.total.total_tokens', -1) : -1;
    DiagLog.add('ai_chat', `${mode} 搜索「${q}」-> ${cards.length} 张卡 / ${groups.length} 组，token=${tokensUsed}`);
    setTimeout((): void => {
      AccountApi.refreshAll();
    }, 1500);

    return {
      replyText: reply,
      summary: reply,
      groups,
      totalCount: resultCount > 0 ? resultCount : (groups.length > 0 ? groups[0].items.length : cards.length),
      tokensUsed,
      responseId: respId,
      threadId: threadOut,
      followUps
    };
  }

  // 拉取历史会话消息
  static async loadHistory(threadId: string): Promise<HistoryMessageItem[]> {
    const r = await AccountApi.aiHttp('GET', `/v1/threads/${encodeURIComponent(threadId)}/messages?limit=50`, undefined, 20000);
    const arr: JsonNode[] = r.nodes('data');
    const out: HistoryMessageItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const n = arr[i];
      const role: string = n.str('role', '');
      const text: string = cleanText(n.str('content_text', n.str('content', n.str('text', ''))));
      if ((role === 'user' || role === 'assistant') && text.length > 0) {
        out.push({ role, text, responseId: n.str('response_id', '') });
      }
    }
    return out;
  }

  // 新建官方片单
  static async createPlaylist(title: string): Promise<string> {
    const body: Record<string, Object> = {};
    body['kind'] = 'movies';
    body['title'] = title;
    const r = await AccountApi.aiHttp('POST', '/v1/users/me/playlists', body, 20000);
    let id: string = r.str('id', '');
    if (id.length === 0) {
      id = r.str('playlist.id', r.str('data.id', ''));
    }
    if (id.length === 0) {
      throw new Error('创建片单失败：未返回片单 ID');
    }
    return id;
  }

  // 把影片 variant_id 加入官方片单
  static async addToPlaylist(playlistId: string, variantId: string): Promise<void> {
    const body: Record<string, Object> = {};
    body['target_type'] = 'variant';
    body['target_id'] = variantId;
    await AccountApi.aiHttp('POST', `/v1/users/me/playlists/${encodeURIComponent(playlistId)}/items`, body, 20000);
  }

  static async myPlaylists(): Promise<PlaylistSummary[]> {
    return AccountApi.getMyPlaylists(false);
  }

  static async historyThreads(): Promise<ThreadSummary[]> {
    return AccountApi.getThreads();
  }

  static async deleteHistory(threadId: string): Promise<void> {
    return AccountApi.deleteThread(threadId);
  }

  static async clearHistory(threadIds: string[]): Promise<void> {
    return AccountApi.deleteThreads(threadIds);
  }
}
