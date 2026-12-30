// 本地轻量存储：最近浏览记录（用于「我的」页展示与继续观看入口），Preferences 持久化。
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { JsonNode } from '../common/JsonUtil';
import { HistoryItem } from '../model/Models';

export class Store {
  private static p: preferences.Preferences | null = null;
  private static history: HistoryItem[] = [];
  private static readonly KEY_HISTORY: string = 'history_v1';
  private static readonly MAX_HISTORY: number = 30;

  static init(ctx: common.Context): void {
    if (Store.p !== null) {
      return;
    }
    try {
      Store.p = preferences.getPreferencesSync(ctx, { name: 'souju_prefs' });
      const raw: preferences.ValueType = Store.p.getSync(Store.KEY_HISTORY, '[]');
      const text: string = typeof raw === 'string' ? raw as string : '[]';
      Store.history = Store.parseHistory(text);
    } catch (e) {
      Store.history = [];
    }
    AppStorage.setOrCreate<number>('historyTick', 0);
  }

  private static parseHistory(text: string): HistoryItem[] {
    const out: HistoryItem[] = [];
    const root: JsonNode | null = JsonNode.parse(text);
    if (root === null) {
      return out;
    }
    const list: JsonNode[] = Store.nodesOfArray(root);
    for (let i = 0; i < list.length; i++) {
      const v: JsonNode = list[i];
      const id: string = v.str('id', '');
      const title: string = v.str('title', '');
      if (id.length === 0 || title.length === 0) {
        continue;
      }
      out.push({
        id: id,
        title: title,
        posterUrl: v.str('posterUrl', ''),
        subtitle: v.str('subtitle', ''),
        ts: v.num('ts', 0)
      });
    }
    return out;
  }

  // 顶层为数组时的元素节点列表
  private static nodesOfArray(root: JsonNode): JsonNode[] {
    const out: JsonNode[] = [];
    const arr: Object[] | null = root.asList();
    if (arr === null) {
      return out;
    }
    for (let i = 0; i < arr.length; i++) {
      const item: Object = arr[i];
      if (item !== null && item !== undefined) {
        out.push(new JsonNode(item));
      }
    }
    return out;
  }

  static getHistory(): HistoryItem[] {
    return Store.history;
  }

  static addHistory(item: HistoryItem): void {
    const out: HistoryItem[] = [item];
    for (let i = 0; i < Store.history.length; i++) {
      if (Store.history[i].id !== item.id && out.length < Store.MAX_HISTORY) {
        out.push(Store.history[i]);
      }
    }
    Store.history = out;
    Store.persist();
  }

  static clearHistory(): void {
    Store.history = [];
    Store.persist();
  }

  private static persist(): void {
    try {
      const tick: number | undefined = AppStorage.get<number>('historyTick');
      AppStorage.setOrCreate<number>('historyTick', (tick === undefined ? 0 : tick) + 1);
      if (Store.p === null) {
        return;
      }
      Store.p.putSync(Store.KEY_HISTORY, JSON.stringify(Store.history));
      Store.p.flush();
    } catch (e) {
      // 本地持久化失败不影响页面使用
    }
  }
}