// 频道、片库筛选项与热搜词（取自 /v1/runtime/bootstrap 的 catalog_ui 配置）。
import { ChannelTab } from '../model/Models';

// 首页胶囊频道（与 bootstrap.catalog_ui.channels 对齐，首项为推荐流）
export const CHANNEL_TABS: ChannelTab[] = [
  { key: 'recommend', label: '精选' },
  { key: 'updates', label: '最近更新' },
  { key: 'series', label: '电视剧' },
  { key: 'movie', label: '电影' },
  { key: 'anime', label: '动漫' },
  { key: 'variety', label: '综艺' }
];

// 片单页的分类频道
export const KIND_TABS: ChannelTab[] = [
  { key: 'series', label: '电视剧' },
  { key: 'movie', label: '电影' },
  { key: 'anime', label: '动漫' },
  { key: 'variety', label: '综艺' },
  { key: 'short_drama', label: '短剧' }
];

// 分类筛选（电影 / 电视剧通用）
export const GENRE_OPTIONS: string[] = [
  '全部', '喜剧', '爱情', '动作', '犯罪', '科幻', '奇幻', '悬疑', '剧情', '战争', '恐怖', '动画'
];

// 地区筛选
export const AREA_OPTIONS: string[] = ['全部', '大陆', '香港', '台湾', '日本', '韩国', '欧美', '英国', '泰国'];

// 年份筛选
export const YEAR_OPTIONS: string[] = ['全部', '今年', '去年', '更早'];

// AI找剧页的热搜词示例
export const HOT_QUERIES: string[] = [
  '和《狂飙》类似的剧',
  '2026 热播韩剧',
  '下饭喜剧电影',
  '高分悬疑剧',
  '治愈系动漫',
  '奇幻古装'
];

// ===== 华为视频风首页频道胶囊（带图标，点击切换专属楼层与内容逻辑） =====
export interface HomeChannelItem {
  key: string;
  label: string;
  icon: Resource;
  kind: string;      // 片库 content_kind（空表示混合）
  genre: string;     // 固定题材筛选（如少儿=儿童）
  genres: string[];  // 该频道的题材大卡/筛选词
  hotTitle: string;  // 首屏海报楼层标题
  moreTitle: string; // 更多海报楼层标题
}

export const HOME_CHANNELS: HomeChannelItem[] = [
  { key: 'recommend', label: '精选', icon: $r('app.media.ic_chip_star'), kind: '', genre: '', hotTitle: '你的今日热播', moreTitle: '全网热播佳作',
    genres: ['古装', '悬疑', '喜剧', '爱情', '科幻', '动作'] },
  { key: 'series', label: '电视剧', icon: $r('app.media.ic_chip_tv'), kind: 'series', genre: '', hotTitle: '你的今日热播', moreTitle: '剧力狂飙 · 重温爆款佳作',
    genres: ['古装', '谍战', '都市', '悬疑', '喜剧', '军旅'] },
  { key: 'movie', label: '电影', icon: $r('app.media.ic_chip_film'), kind: 'movie', genre: '', hotTitle: '你的今日热播影片', moreTitle: '高分口碑佳片',
    genres: ['全部', '科幻', '动作', '喜剧', '战争', '悬疑'] },
  { key: 'kids', label: '少儿', icon: $r('app.media.ic_chip_kids'), kind: '', genre: '儿童', hotTitle: '你的今日热播', moreTitle: '益智欢乐动画',
    genres: ['全部', '亲子', '儿童', '冒险', '喜剧', '奇幻'] },
  { key: 'variety', label: '综艺', icon: $r('app.media.ic_chip_variety'), kind: 'variety', genre: '', hotTitle: '热门综艺榜', moreTitle: '爆笑名场面合集',
    genres: ['真人秀', '脱口秀', '搞笑', '竞技', '情感', '访谈'] },
  { key: 'anime', label: '动漫', icon: $r('app.media.ic_chip_anime'), kind: 'anime', genre: '', hotTitle: '你的今日热播', moreTitle: '热血新番追更',
    genres: ['热血', '奇幻', '古风', '科幻', '治愈', '恋爱'] },
  { key: 'short_drama', label: '短剧', icon: $r('app.media.ic_chip_short'), kind: 'short_drama', genre: '', hotTitle: '你的今日热播', moreTitle: '爆款短剧连看',
    genres: ['都市', '古装', '爱情', '逆袭', '悬疑', '甜宠'] },
  { key: 'documentary', label: '纪录片', icon: $r('app.media.ic_chip_doc'), kind: 'documentary', genre: '', hotTitle: '高分纪录片精选', moreTitle: '探索世界万象',
    genres: ['自然', '历史', '美食', '人文', '科技', '地理'] },
  { key: 'rank', label: '排行榜', icon: $r('app.media.ic_chip_rank'), kind: '', genre: '', hotTitle: '全网热播排行', moreTitle: '',
    genres: [] }
];

// 分类片库页支持的类型 Tab（含全部、纪录片、短剧）
export const CATALOG_KIND_TABS: ChannelTab[] = [
  { key: '', label: '全部' },
  { key: 'series', label: '电视剧' },
  { key: 'movie', label: '电影' },
  { key: 'anime', label: '动漫' },
  { key: 'variety', label: '综艺' },
  { key: 'short_drama', label: '短剧' },
  { key: 'documentary', label: '纪录片' }
];

// 依据官方 bootstrap catalog_ui 与实测可用 genre，返回对应类型的题材筛选列表
export function genresForKind(kind: string): string[] {
  if (kind === 'series' || kind === 'short_drama') {
    return ['全部', '偶像', '爱情', '古装', '历史', '玄幻', '谍战', '都市', '科幻', '军旅', '喜剧', '武侠', '罪案', '青春', '悬疑'];
  }
  if (kind === 'anime') {
    return ['全部', '热血', '奇幻', '古风', '格斗', '科幻', '爆笑', '推理', '冒险', '恋爱', '校园', '治愈'];
  }
  if (kind === 'variety') {
    return ['全部', '真人秀', '脱口秀', '搞笑', '竞技', '情感', '访谈', '选秀', '演唱会'];
  }
  if (kind === 'documentary') {
    return ['全部', '纪录片', '自然', '历史', '美食', '人文', '地理'];
  }
  if (kind === 'movie') {
    return ['全部', '喜剧', '爱情', '动作', '犯罪', '科幻', '奇幻', '冒险', '恐怖', '惊悚', '剧情', '战争', '悬疑', '动画'];
  }
  return GENRE_OPTIONS;
}
