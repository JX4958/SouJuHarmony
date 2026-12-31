// 「我的收藏」（官方对应 SavedLibraryPage）本地持久化 + 云端收藏合并。
// 与安卓官方一致：未登录也可立即收藏到本机收藏夹（Preferences 持久化，重启保留）；
// 登录官方账号后自动与官方收藏夹（/v1/users/me/favorites）双向合并同步。
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { AccountApi, SimpleItem } from './AccountApi';
import { DiagLog } from './DiagLog';

interface StoredFav {
  id: string;
  title: string;
  posterUrl: string;
  sub: string;
  badge: string;
  kindLabel: string;
  ts: number;
}

export class FavoriteStore {
  private static pref: preferences.Preferences | null = null;
  private static items: StoredFav[] = [];
  private static inited: boolean = false;

  static init(ctx: common.Context): void {
    if (FavoriteStore.inited) {
      return;
    }
    FavoriteStore.inited = true;
    try {
      FavoriteStore.pref = preferences.getPreferencesSync(ctx, { name: 'souju_favorites' });
      const raw: string = FavoriteStore.pref.getSync('fav_items_v1', '[]') as string;
      FavoriteStore.items = FavoriteStore.decode(raw);
    } catch (e) {
      FavoriteStore.items = [];
    }
    AppStorage.setOrCreate<number>('favTick', 1);
    AppStorage.setOrCreate<number>('favCount', FavoriteStore.items.length);
  }

  private static ensure(): void {
    if (FavoriteStore.inited) {
      return;
    }
  }

  private static decode(raw: string): StoredFav[] {
    try {
      const arr: StoredFav[] = JSON.parse(raw) as StoredFav[];
      if (!Array.isArray(arr)) {
        return [];
      }
      const out: StoredFav[] = [];
      for (let i = 0; i < arr.length; i++) {
        const o: StoredFav = arr[i];
        if (o !== null && typeof o.id === 'string' && o.id.length > 0) {
          out.push({
            id: o.id,
            title: o.title ?? '未命名影片',
            posterUrl: o.posterUrl ?? '',
            sub: o.sub ?? '',
            badge: o.badge ?? '',
            kindLabel: o.kindLabel ?? '',
            ts: typeof o.ts === 'number' ? o.ts : 0
          });
        }
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  private static persist(): void {
    try {
      if (FavoriteStore.pref !== null) {
        FavoriteStore.pref.putSync('fav_items_v1', JSON.stringify(FavoriteStore.items));
        FavoriteStore.pref.flush();
      }
    } catch (e) {
      // 忽略持久化异常
    }
    const tick: number = AppStorage.get<number>('favTick') ?? 0;
    AppStorage.setOrCreate<number>('favTick', tick + 1);
    AppStorage.setOrCreate<number>('favCount', FavoriteStore.items.length);
  }

  static list(): SimpleItem[] {
    FavoriteStore.ensure();
    const sorted: StoredFav[] = FavoriteStore.items.slice().sort((a: StoredFav, b: StoredFav): number => b.ts - a.ts);
    const out: SimpleItem[] = [];
    for (let i = 0; i < sorted.length; i++) {
      const s: StoredFav = sorted[i];
      out.push({ id: s.id, title: s.title, posterUrl: s.posterUrl, sub: s.sub, badge: s.badge, kindLabel: s.kindLabel });
    }
    return out;
  }

  static findByVariantId(id: string): SimpleItem | null {
    FavoriteStore.ensure();
    for (let i = 0; i < FavoriteStore.items.length; i++) {
      const s: StoredFav = FavoriteStore.items[i];
      if (s.id === id) {
        return { id: s.id, title: s.title, posterUrl: s.posterUrl, sub: s.sub, badge: s.badge, kindLabel: s.kindLabel };
      }
    }
    return null;
  }

  static isFav(id: string): boolean {
    FavoriteStore.ensure();
    for (let i = 0; i < FavoriteStore.items.length; i++) {
      if (FavoriteStore.items[i].id === id) {
        return true;
      }
    }
    return false;
  }

  // 切换收藏状态（本地立即生效），若已登录后台同步官方收藏夹
  static async toggle(item: SimpleItem): Promise<boolean> {
    FavoriteStore.ensure();
    const nowSaved: boolean = !FavoriteStore.isFav(item.id);
    if (nowSaved) {
      const ns: StoredFav = {
        id: item.id,
        title: item.title,
        posterUrl: item.posterUrl,
        sub: item.sub,
        badge: item.badge,
        kindLabel: item.kindLabel ?? '',
        ts: Date.now()
      };
      FavoriteStore.items.unshift(ns);
    } else {
      FavoriteStore.items = FavoriteStore.items.filter((s: StoredFav): boolean => s.id !== item.id);
    }
    FavoriteStore.persist();

    // 已登录时后台尽力同步官方收藏云端（失败不影响本机收藏）
    const authed: boolean = AppStorage.get<boolean>('accAuthed') === true;
    if (authed) {
      FavoriteStore.pushOneCloud(item.id, nowSaved).catch(() => {});
    }
    DiagLog.add('favorite', (nowSaved ? '加入收藏：' : '取消收藏：') + item.title);
    return nowSaved;
  }

  private static async pushOneCloud(id: string, saved: boolean): Promise<void> {
    try {
      if (saved) {
        await AccountApi.pushFavoriteCloudAdd(id, FavoriteStore.findByVariantId(id));
      } else {
        await AccountApi.pushFavoriteCloudRemove(id);
      }
    } catch (e) {
      DiagLog.add('favorite', '云端同步收藏状态延后：' + (e instanceof Error ? e.message : ''));
    }
  }

  static async removeMany(ids: string[]): Promise<number> {
    FavoriteStore.ensure();
    const set: string[] = ids.slice();
    const before: number = FavoriteStore.items.length;
    FavoriteStore.items = FavoriteStore.items.filter((s: StoredFav): boolean => set.indexOf(s.id) < 0);
    FavoriteStore.persist();
    const authed: boolean = AppStorage.get<boolean>('accAuthed') === true;
    if (authed) {
      for (let i = 0; i < set.length; i++) {
        FavoriteStore.pushOneCloud(set[i], false).catch(() => {});
      }
    }
    return before - FavoriteStore.items.length;
  }

  static async clearAll(): Promise<number> {
    FavoriteStore.ensure();
    const count: number = FavoriteStore.items.length;
    FavoriteStore.items = [];
    FavoriteStore.persist();
    return count;
  }

  // 登录后从官方拉取收藏夹并与本地合并（保留本机新收藏，合入官方云端收藏）
  static async syncFromCloud(): Promise<void> {
    FavoriteStore.ensure();
    const authed: boolean = AppStorage.get<boolean>('accAuthed') === true;
    if (!authed) {
      return;
    }
    try {
      const cloud: SimpleItem[] = await AccountApi.getFavorites();
      const existingIds: string[] = FavoriteStore.items.map((s: StoredFav): string => s.id);
      let added: number = 0;
      for (let i = 0; i < cloud.length; i++) {
        const c: SimpleItem = cloud[i];
        if (existingIds.indexOf(c.id) < 0) {
          const ns: StoredFav = {
            id: c.id, title: c.title, posterUrl: c.posterUrl, sub: c.sub, badge: c.badge, kindLabel: c.kindLabel ?? '', ts: Date.now() - i * 1000
          };
          FavoriteStore.items.push(ns);
          existingIds.push(c.id);
          added++;
        }
      }
      if (added > 0) {
        FavoriteStore.persist();
      }
    } catch (e) {
      DiagLog.add('favorite', '拉取云端收藏失败：' + (e instanceof Error ? e.message : ''));
    }
  }

  // 分类标签（对应官方 SavedLibraryPage 的 kind_facets 胶囊）
  static categoryOf(it: SimpleItem): string {
    const kl: string = it.kindLabel ?? '';
    if (kl.length > 0) {
      return kl;
    }
    const txt: string = it.badge + ' ' + it.sub;
    if (txt.indexOf('短剧') >= 0 || txt.indexOf('漫剧') >= 0) {
      return '短剧';
    }
    if (txt.indexOf('动漫') >= 0 || txt.indexOf('动画') >= 0) {
      return '动漫';
    }
    if (txt.indexOf('综艺') >= 0) {
      return '综艺';
    }
    if (txt.indexOf('纪录片') >= 0) {
      return '纪录片';
    }
    if (txt.indexOf('电影') >= 0) {
      return '电影';
    }
    if (txt.indexOf('电视') >= 0 || txt.indexOf('剧') >= 0) {
      return '电视剧';
    }
    return '未分类';
  }
}
