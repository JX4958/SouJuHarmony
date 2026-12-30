// 原生短剧流与原生播放地址解析（全部直连 bpz3 /v1 接口，不走网页播放器）。
import { JsonNode } from '../common/JsonUtil';
import { SouJuHttp, ApiException } from '../core/net/SouJuHttp';
import {
  PlayLine,
  PlaybackSession,
  ResolvedLine,
  ShortDramaItem,
  ShortDramaPage
} from '../model/Models';

function enc(s: string): string {
  return encodeURIComponent(s);
}

function parseShortDramaItem(n: JsonNode): ShortDramaItem {
  const genres: string[] = n.strArray('genres');
  return {
    id: n.str('selected_variant_id', n.str('id', '')),
    title: n.str('title', ''),
    posterUrl: n.str('poster_url', ''),
    year: n.num('year', 0),
    genres: genres,
    heatValue: n.num('heat_value', 0),
    epToken: n.str('playback_entry.token', ''),
    epDisplay: n.str('playback_entry.display_name', '第1集'),
    description: '',
    totalEpisodes: 0,
    detailLoaded: false
  };
}

export class PlaybackApi {
  // 最近一次 resolveSession 解析到的官方片头片尾跳过时间点（秒）
  static lastSkipEpToken: string = '';
  static lastIntroEndSec: number = 0;
  static lastOutroFromEndSec: number = 0;

  private static parseSkipPreset(root: JsonNode, epToken: string): void {
    PlaybackApi.lastSkipEpToken = epToken;
    PlaybackApi.lastIntroEndSec = 0;
    PlaybackApi.lastOutroFromEndSec = 0;
    const paths: string[] = [
      'playback_skip_settings_preset',
      'episode.playback_skip_settings_preset',
      'current_episode.playback_skip_settings_preset',
      'variant.playback_skip_settings_preset',
      'skip_settings'
    ];
    for (let i = 0; i < paths.length; i++) {
      const n: JsonNode | null = root.path(paths[i]);
      if (n !== null) {
        const intro: number = n.num('intro_end_seconds', 0);
        const outro: number = n.num('outro_from_end_seconds', 0);
        if (intro > 0 || outro > 0) {
          PlaybackApi.lastIntroEndSec = Math.min(300, Math.max(0, intro));
          PlaybackApi.lastOutroFromEndSec = Math.min(300, Math.max(0, outro));
          return;
        }
      }
    }
  }

  // 短剧竖屏流：/v1/short-drama/feed，支持 cursor 分页
  static async shortDramaFeed(cursor: string, limit: number): Promise<ShortDramaPage> {
    let path: string = '/v1/short-drama/feed?limit=' + limit;
    if (cursor.length > 0) {
      path += '&cursor=' + enc(cursor);
    }
    const body: string = await SouJuHttp.getText(path, 15000);
    const root: JsonNode | null = JsonNode.parse(body);
    if (root === null) {
      throw new Error('短剧数据解析失败');
    }
    const arr: JsonNode[] = root.nodes('items');
    const items: ShortDramaItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const it: ShortDramaItem = parseShortDramaItem(arr[i]);
      if (it.id.length > 0 && it.epToken.length > 0) {
        items.push(it);
      }
    }
    const nextCursor: string = root.str('next_cursor', '');
    return {
      items: items,
      nextCursor: nextCursor,
      hasMore: nextCursor.length > 0 && items.length > 0
    };
  }

  // 解析某集播放会话：返回可用线路、上下集 token 与总集数
  static async resolveSession(epToken: string): Promise<PlaybackSession> {
    const path: string = '/v1/playback/resolve/' + enc(epToken);
    const body: string = await SouJuHttp.getText(path, 15000);
    const root: JsonNode | null = JsonNode.parse(body);
    if (root === null) {
      throw new Error('播放会话解析失败');
    }
    const lineNodes: JsonNode[] = root.nodes('line_options');
    const lines: PlayLine[] = [];
    for (let i = 0; i < lineNodes.length; i++) {
      const ln: JsonNode = lineNodes[i];
      const url: string = ln.str('url', '');
      if (url.length === 0) {
        continue;
      }
      const kind: string = ln.str('url_kind', 'unknown');
      const resolved: boolean = ln.bool('resolved', kind !== 'resolve_ticket');
      const isHttp: boolean = url.indexOf('http://') === 0 || url.indexOf('https://') === 0;
      lines.push({
        id: ln.str('playback_source_id', ln.str('id', 'line_' + i)),
        label: ln.str('display_label', ln.str('label', ln.str('provider_name', '线路' + (i + 1)))),
        url: url,
        kind: kind,
        direct: isHttp && resolved,
        priority: ln.bool('default_priority', false),
        resolveMode: ln.str('resolve_mode', ''),
        resolveRequired: ln.bool('resolve_required', false)
      });
    }
    PlaybackApi.parseSkipPreset(root, epToken);
    return {
      epToken: epToken,
      epName: root.str('current_episode.display_name', '正片'),
      epNumber: root.num('current_episode.episode_number', 0),
      prevToken: root.str('current_episode.previous_episode_token', ''),
      nextToken: root.str('current_episode.next_episode_token', ''),
      totalEpisodes: root.num('episode_count', 0),
      lines: lines
    };
  }

  private static ticketOf(line: PlayLine): string {
    const u: string = line.url;
    if (u.indexOf('resolve://') === 0) {
      return u.substring('resolve://'.length);
    }
    return u;
  }

  // 解析单条线路为真实播放地址；失败抛 ApiException/Error
  static async resolveLine(line: PlayLine): Promise<ResolvedLine> {
    if (line.direct) {
      return { label: line.label, url: line.url, kind: line.kind };
    }
    const ticket: string = PlaybackApi.ticketOf(line);
    const body: string = await SouJuHttp.postText(
      '/v1/playback/resolve-line?view=compact',
      '{"ticket":"' + ticket + '"}',
      14000);
    const root: JsonNode | null = JsonNode.parse(body);
    if (root === null) {
      throw new ApiException(-1, '线路解析返回为空');
    }
    const realUrl: string = root.str('line.url', '');
    if (realUrl.length === 0 || realUrl.indexOf('http') !== 0) {
      throw new ApiException(-1, '线路未返回直链');
    }
    const kind: string = root.str('line.url_kind', line.kind);
    return {
      label: root.str('line.label', line.label),
      url: realUrl,
      kind: kind
    };
  }

  // 自动选线：优先默认 mp4/免登录直链；尝试前几条默认解析线路；失败回退可用 m3u8 资源线路
  static async resolveAuto(session: PlaybackSession, preferLineId: string): Promise<ResolvedLine> {
    // 0. 手动指定线路优先
    if (preferLineId.length > 0) {
      for (let i = 0; i < session.lines.length; i++) {
        if (session.lines[i].id === preferLineId) {
          return await PlaybackApi.resolveLine(session.lines[i]);
        }
      }
    }
    // 1. 直接的 mp4 直链优先（如部分官方线路直接返回）
    for (let i = 0; i < session.lines.length; i++) {
      const l: PlayLine = session.lines[i];
      if (l.direct && l.kind === 'mp4' && l.priority) {
        return PlaybackApi.resolveLine(l);
      }
    }
    // 2. 尝试 default_priority 的解析线路（短剧官方 1080P 红果 mp4 免登录直链）
    let tried: number = 0;
    for (let i = 0; i < session.lines.length && tried < 2; i++) {
      const l: PlayLine = session.lines[i];
      if (!l.direct && l.priority) {
        tried++;
        try {
          return await PlaybackApi.resolveLine(l);
        } catch (e) {
          // 官方线路要求登录时会 401，继续下一条或回退 m3u8
        }
      }
    }
    // 3. 直接的 m3u8 资源线路（长剧魔都/新浪等资源实测 HTTP 200 可用）
    for (let i = 0; i < session.lines.length; i++) {
      const l: PlayLine = session.lines[i];
      if (l.direct && l.kind === 'm3u8' && l.label.indexOf('魔都') >= 0) {
        return PlaybackApi.resolveLine(l);
      }
    }
    for (let i = 0; i < session.lines.length; i++) {
      const l: PlayLine = session.lines[i];
      if (l.direct && l.kind === 'm3u8') {
        return PlaybackApi.resolveLine(l);
      }
    }
    // 4. 最后兜底再试任意解析线路
    for (let i = 0; i < session.lines.length; i++) {
      if (!session.lines[i].direct) {
        try {
          return await PlaybackApi.resolveLine(session.lines[i]);
        } catch (e) {
          // 继续
        }
      }
    }
    throw new ApiException(401, '当前线路均需登录或暂不可用，请在换源中重试');
  }
}