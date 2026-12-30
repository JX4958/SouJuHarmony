// 卡片 / 详情文案拼装：把作品字段拼成华为视频风格的副标题文案。
import { CatalogDetail, VideoCard } from '../model/Models';

function joinNonEmpty(parts: string[], sep: string): string {
  const out: string[] = [];
  for (let i = 0; i < parts.length; i++) {
    if (parts[i].length > 0) {
      out.push(parts[i]);
    }
  }
  return out.join(sep);
}

function firstGenres(genres: string[], max: number): string {
  const out: string[] = [];
  for (let i = 0; i < genres.length && out.length < max; i++) {
    out.push(genres[i]);
  }
  return out.join('/');
}

// 横版大卡副标题：类型 · 地区 · 主类型
export function wideSub(c: VideoCard): string {
  const g: string = firstGenres(c.genres, 2);
  return joinNonEmpty([c.kindLabel, c.area, g], ' · ');
}

// 竖版海报卡副标题：年份 · 地区
export function posterSub(c: VideoCard): string {
  return joinNonEmpty([c.year > 0 ? String(c.year) : '', c.area], ' · ');
}

// 详情页元信息：2026 · 中国大陆 · 剧情/战争
export function detailMeta(d: CatalogDetail): string {
  return joinNonEmpty([
    d.year > 0 ? String(d.year) : '',
    d.area,
    firstGenres(d.genres, 3)
  ], ' · ');
}

// 详情页 / 主海报标签行：热度 · 年份 · 类型
export function tagLine(heatText: string, year: number, genres: string[]): string {
  return joinNonEmpty([heatText, year > 0 ? String(year) : '', firstGenres(genres, 2)], ' · ');
}

// 「主演：A / B / C」文案，最多取 max 位
export function actorsLine(actors: string[], max: number): string {
  const out: string[] = [];
  for (let i = 0; i < actors.length && out.length < max; i++) {
    out.push(actors[i]);
  }
  return out.join(' / ');
}

// 「导演：X」文案
export function directorsLine(directors: string[]): string {
  return directors.join(' / ');
}

// 把列表按 cols 个一行切成若干行（用于手写等宽海报网格，避免嵌套滚动容器）
export function chunkCards<T>(cards: T[], cols: number): T[][] {
  const out: T[][] = [];
  if (cols <= 0) {
    return out;
  }
  for (let i = 0; i < cards.length; i += cols) {
    out.push(cards.slice(i, i + cols));
  }
  return out;
}

// 一行不足 cols 个时，补齐占位格的数量（每格用 layoutWeight(1) 的 Blank 撑住等宽）
export function fillerCount(rowLength: number, cols: number): number {
  const n: number = cols - rowLength;
  return n > 0 ? n : 0;
}

// 时间戳转「x 分钟前 / x 小时前 / x 天前」
export function timeAgo(ts: number): string {
  const diff: number = Date.now() - ts;
  if (diff < 60000) {
    return '刚刚';
  }
  if (diff < 3600000) {
    return Math.floor(diff / 60000) + ' 分钟前';
  }
  if (diff < 86400000) {
    return Math.floor(diff / 3600000) + ' 小时前';
  }
  return Math.floor(diff / 86400000) + ' 天前';
}