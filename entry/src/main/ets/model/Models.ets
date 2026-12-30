// 搜剧AI 数据模型（字段与 /v1/feed/home、/v1/browse/catalog、/v1/catalog/{id} 返回对齐）。

export interface VideoCard {
  id: string;
  workId: string;
  title: string;
  kind: string;
  kindLabel: string;
  year: number;
  area: string;
  genres: string[];
  actors: string[];
  directors: string[];
  posterUrl: string;
  carouselUrl: string;
  backdropUrl: string;
  remarks: string;
  heatValue: number;
  playbackCount: number;
  description: string;
}

export interface HomeSection {
  id: string;
  title: string;
  subtitle: string;
  cards: VideoCard[];
}

export interface Episode {
  id: string;
  number: number;
  title: string;
  track: string;
  token: string;
}

export interface AiAction {
  key: string;
  label: string;
  prompt: string;
}

export interface CatalogDetail {
  id: string;
  workId: string;
  title: string;
  kind: string;
  kindLabel: string;
  year: number;
  area: string;
  genres: string[];
  actors: string[];
  directors: string[];
  posterUrl: string;
  carouselUrl: string;
  backdropUrl: string;
  remarks: string;
  description: string;
  episodes: Episode[];
  episodeCount: number;
  heatValue: number;
  aiActions: AiAction[];
  updateText: string;
}

export interface SuggestItem {
  id: string;
  label: string;
  subtitle: string;
  prompt: string;
  variantId: string;
  isTitle: boolean;
}

export interface BrowseResult {
  cards: VideoCard[];
  total: number;
  hasMore: boolean;
}

export interface HistoryItem {
  id: string;
  title: string;
  posterUrl: string;
  subtitle: string;
  ts: number;
}

export interface ChannelTab {
  key: string;
  label: string;
}

export class KindUtil {
  static label(kind: string): string {
    if (kind === 'movie') {
      return '电影';
    }
    if (kind === 'series') {
      return '电视剧';
    }
    if (kind === 'anime') {
      return '动漫';
    }
    if (kind === 'variety') {
      return '综艺';
    }
    if (kind === 'short_drama') {
      return '短剧';
    }
    if (kind === 'adult') {
      return '成人';
    }
    return kind.length > 0 ? kind : '影视';
  }

  // 把播放热度转成「热度 3.2万」这样的短文案
  static heatText(v: number): string {
    if (v <= 0) {
      return '';
    }
    if (v >= 10000) {
      const w: number = v / 10000;
      return '热度 ' + w.toFixed(1) + '万';
    }
    return '热度 ' + v.toFixed(0);
  }
}

export function emptyCard(): VideoCard {
  return {
    id: '',
    workId: '',
    title: '',
    kind: '',
    kindLabel: '',
    year: 0,
    area: '',
    genres: [],
    actors: [],
    directors: [],
    posterUrl: '',
    carouselUrl: '',
    backdropUrl: '',
    remarks: '',
    heatValue: 0,
    playbackCount: 0,
    description: ''
  };
}

export function emptyDetail(): CatalogDetail {
  return {
    id: '',
    workId: '',
    title: '',
    kind: '',
    kindLabel: '',
    year: 0,
    area: '',
    genres: [],
    actors: [],
    directors: [],
    posterUrl: '',
    carouselUrl: '',
    backdropUrl: '',
    remarks: '',
    description: '',
    episodes: [],
    episodeCount: 0,
    heatValue: 0,
    aiActions: [],
    updateText: ''
  };
}

// ===== 原生短剧与原生播放器模型 =====

export interface ShortDramaItem {
  id: string;
  title: string;
  posterUrl: string;
  year: number;
  genres: string[];
  heatValue: number;
  epToken: string;
  epDisplay: string;
  description: string;
  totalEpisodes: number;
  detailLoaded: boolean;
}

export interface ShortDramaPage {
  items: ShortDramaItem[];
  nextCursor: string;
  hasMore: boolean;
}

// 播放线路：direct=true 表示 url 已是可直接播放的 http(s) 地址；否则需 resolve-line 二次解析
export interface PlayLine {
  id: string;
  label: string;
  url: string;
  kind: string;
  direct: boolean;
  priority: boolean;
  resolveMode?: string;
  resolveRequired?: boolean;
}

export interface ResolvedLine {
  label: string;
  url: string;
  kind: string;
}

export interface PlaybackSession {
  epToken: string;
  epName: string;
  epNumber: number;
  prevToken: string;
  nextToken: string;
  totalEpisodes: number;
  lines: PlayLine[];
}