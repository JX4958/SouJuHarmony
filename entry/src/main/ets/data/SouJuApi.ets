// 搜剧影视 业务接口封装：首页 Feed、片库浏览/语义搜索、联想、详情。
import { JsonNode } from '../common/JsonUtil';
import { SouJuHttp } from '../core/net/SouJuHttp';
import { SettingsFilter } from './SettingsStore';
import {
  AiAction,
  BrowseResult,
  CatalogDetail,
  Episode,
  HomeSection,
  KindUtil,
  SuggestItem,
  VideoCard,
  emptyCard,
  emptyDetail
} from '../model/Models';

export interface BrowseQuery {
  kind: string;
  sort: string;
  genre: string;
  area: string;
  year: string;
  q: string;
  page: number;
  limit: number;
}

export function newBrowseQuery(): BrowseQuery {
  return {
    kind: '',
    sort: 'heat_desc',
    genre: '',
    area: '',
    year: '',
    q: '',
    page: 1,
    limit: 12
  };
}

function enc(s: string): string {
  return encodeURIComponent(s);
}

function parseCard(node: JsonNode): VideoCard {
  const c: VideoCard = emptyCard();
  c.id = node.str('id', '');
  c.workId = node.str('work_id', '');
  c.title = node.str('title', '');
  c.kind = node.str('content_kind', '');
  c.kindLabel = KindUtil.label(c.kind);
  c.year = node.num('year', 0);
  c.area = node.str('area', '');
  c.genres = node.strArray('genres');
  c.actors = node.strArray('actors');
  c.directors = node.strArray('directors');
  c.posterUrl = node.str('poster_url', '');
  c.carouselUrl = node.str('carousel_url', '');
  c.backdropUrl = node.str('backdrop_url', '');
  if (c.posterUrl.length === 0) {
    c.posterUrl = c.carouselUrl.length > 0 ? c.carouselUrl : c.backdropUrl;
  }
  if (c.carouselUrl.length === 0) {
    c.carouselUrl = c.backdropUrl.length > 0 ? c.backdropUrl : c.posterUrl;
  }
  if (c.backdropUrl.length === 0) {
    c.backdropUrl = c.carouselUrl;
  }
  c.remarks = node.str('remarks', '');
  c.heatValue = node.num('heat_value', 0);
  c.playbackCount = node.num('playback_count', 0);
  c.description = node.str('description', '');
  return c;
}

function parseCards(nodes: JsonNode[]): VideoCard[] {
  const out: VideoCard[] = [];
  for (let i = 0; i < nodes.length; i++) {
    const c: VideoCard = parseCard(nodes[i]);
    if (c.id.length > 0 && c.title.length > 0) {
      out.push(c);
    }
  }
  return out;
}

export class SouJuApi {
  // 首页 Feed（大家都在看 / 韩剧在追 / 日剧上新）
  static async homeFeed(): Promise<HomeSection[]> {
    const body: string = await SouJuHttp.getText(
      '/v1/feed/home?scope=public&mode=preview&sections=3&cards=10', 15000);
    const root: JsonNode | null = JsonNode.parse(body);
    const out: HomeSection[] = [];
    if (root === null) {
      return out;
    }
    const secs: JsonNode[] = root.nodes('sections');
    for (let i = 0; i < secs.length; i++) {
      const sec: JsonNode = secs[i];
      const cards: VideoCard[] = SettingsFilter.filterCards(parseCards(sec.nodes('cards')));
      if (cards.length === 0) {
        continue;
      }
      out.push({
        id: sec.str('id', 'sec_' + i),
        title: sec.str('title', '为你推荐'),
        subtitle: sec.str('subtitle', ''),
        cards: cards
      });
    }
    return out;
  }

  // 片库浏览 / 语义找剧（q 非空时走 search_discovery 语义检索）
  static async browse(q: BrowseQuery): Promise<BrowseResult> {
    let qs: string = '';
    if (q.q.length > 0) {
      qs = '?q=' + enc(q.q) +
        '&intent=catalog_search&scenario=search_discovery&semantic=true&semantic_ratio=0.75' +
        '&explore_ratio=0.25&diversity=0.75&candidate_limit=300&recall_limit=50&search_fields=auto' +
        '&playable=true&page=' + q.page + '&limit=' + q.limit;
      if (q.kind.length > 0) {
        qs += '&kind=' + enc(q.kind);
      }
      if (q.genre.length > 0) {
        qs += '&genre=' + enc(q.genre);
      }
      if (q.area.length > 0) {
        qs += '&area=' + enc(q.area);
      }
    } else {
      const parts: string[] = [];
      if (q.kind.length > 0) {
        parts.push('kind=' + enc(q.kind));
      }
      if (q.genre.length > 0) {
        parts.push('genre=' + enc(q.genre));
      }
      if (q.area.length > 0) {
        parts.push('area=' + enc(q.area));
      }
      if (q.year.length > 0) {
        parts.push('year=' + enc(q.year));
      }
      parts.push('sort=' + enc(q.sort.length > 0 ? q.sort : 'heat_desc'));
      parts.push('page=' + q.page);
      parts.push('limit=' + q.limit);
      qs = '?' + parts.join('&');
    }
    const body: string = await SouJuHttp.getText('/v1/browse/catalog' + qs, 20000);
    const root: JsonNode | null = JsonNode.parse(body);
    if (root === null) {
      throw new Error('返回内容解析失败');
    }
    const cards: VideoCard[] = SettingsFilter.filterCards(parseCards(root.nodes('cards')));
    const total: number = root.num('pagination.total', cards.length);
    const hasMore: boolean = root.bool('pagination.has_more', false);
    return {
      cards: cards,
      total: total,
      hasMore: hasMore
    };
  }

  // 输入联想（片名 / 意图问句）
  static async suggest(q: string): Promise<SuggestItem[]> {
    const body: string = await SouJuHttp.getText(
      '/v1/suggest?q=' + enc(q) + '&limit=8', 10000);
    const root: JsonNode | null = JsonNode.parse(body);
    const out: SuggestItem[] = [];
    if (root === null) {
      return out;
    }
    const arr: JsonNode[] = root.nodes('suggestions');
    for (let i = 0; i < arr.length; i++) {
      const s: JsonNode = arr[i];
      const type: string = s.str('type', '');
      const label: string = s.str('label', '');
      if (label.length === 0) {
        continue;
      }
      out.push({
        id: s.str('id', 'sug_' + i),
        label: label,
        subtitle: s.str('subtitle', ''),
        prompt: s.str('prompt', label),
        variantId: s.str('target.variant_id', ''),
        isTitle: type === 'title'
      });
    }
    return out;
  }

  // 详情内存缓存：短剧上下滑复用简介与选集，避免每次重拉
  private static detailCache: Map<string, CatalogDetail> = new Map<string, CatalogDetail>();

  // 作品详情
  static async detail(id: string): Promise<CatalogDetail> {
    const cached: CatalogDetail | undefined = SouJuApi.detailCache.get(id);
    if (cached !== undefined) {
      return cached;
    }
    const body: string = await SouJuHttp.getText(
      '/v1/catalog/' + enc(id), 15000);
    const root: JsonNode | null = JsonNode.parse(body);
    if (root === null) {
      throw new Error('详情解析失败');
    }
    const d: CatalogDetail = emptyDetail();
    d.id = root.str('id', id);
    let wid: string = root.str('work_id', '');
    if (wid.length === 0) {
      wid = root.str('work.id', '');
    }
    d.workId = wid;
    d.title = root.str('title', '');
    d.kind = root.str('content_kind', '');
    d.kindLabel = KindUtil.label(d.kind);
    d.year = root.num('year', 0);
    d.area = root.str('area', '');
    d.genres = root.strArray('genres');
    d.actors = root.strArray('actors');
    d.directors = root.strArray('directors');
    d.posterUrl = root.str('poster_url', '');
    d.carouselUrl = root.str('carousel_url', '');
    d.backdropUrl = root.str('backdrop_url', '');
    if (d.posterUrl.length === 0) {
      d.posterUrl = d.carouselUrl.length > 0 ? d.carouselUrl : d.backdropUrl;
    }
    if (d.backdropUrl.length === 0) {
      d.backdropUrl = d.carouselUrl.length > 0 ? d.carouselUrl : d.posterUrl;
    }
    d.remarks = root.str('remarks', '');
    d.description = root.str('description', '');
    d.episodeCount = root.num('episode_count', 0);
    d.heatValue = root.num('heat_value', 0);
    d.updateText = root.str('recent_update.display_text', '');

    const epArr: JsonNode[] = root.nodes('episodes');
    for (let i = 0; i < epArr.length; i++) {
      const e: JsonNode = epArr[i];
      const ep: Episode = {
        id: e.str('id', ''),
        number: e.num('number', i + 1),
        title: e.str('title', '第' + (i + 1) + '集'),
        track: e.str('episode_track', 'main'),
        token: e.str('token', '')
      };
      d.episodes.push(ep);
    }
    const actArr: JsonNode[] = root.nodes('ai_entry_actions');
    for (let i = 0; i < actArr.length; i++) {
      const a: JsonNode = actArr[i];
      const label: string = a.str('label', '');
      if (label.length === 0) {
        continue;
      }
      const act: AiAction = {
        key: a.str('key', 'act_' + i),
        label: label,
        prompt: a.str('prompt', label)
      };
      d.aiActions.push(act);
    }
    if (id.length > 0) {
      SouJuApi.detailCache.set(id, d);
    }
    return d;
  }
}