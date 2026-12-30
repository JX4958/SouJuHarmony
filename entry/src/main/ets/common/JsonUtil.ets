// 严格模式的 JSON 只读访问器：基于 JSON.parse 结果做显式类型判定，
// 不使用 any / unknown / 自定义索引签名，符合 ArkTS 严格编译规则。

function isObjectLike(v: Object | null): boolean {
  if (v === null) {
    return false;
  }
  return typeof v === 'object';
}

export class JsonNode {
  private value: Object | null;

  constructor(value: Object | null) {
    this.value = value;
  }

  static parse(text: string): JsonNode | null {
    try {
      const v: Object | null = JSON.parse(text) as Object | null;
      if (v === null || v === undefined) {
        return null;
      }
      return new JsonNode(v);
    } catch (e) {
      return null;
    }
  }

  // 当前节点视为 JSON 对象（Record）
  asRecord(): Record<string, Object> | null {
    const v: Object | null = this.value;
    if (!isObjectLike(v) || Array.isArray(v)) {
      return null;
    }
    return v as Record<string, Object>;
  }

  // 当前节点视为 JSON 数组
  asList(): Object[] | null {
    const v: Object | null = this.value;
    if (!isObjectLike(v) || !Array.isArray(v)) {
      return null;
    }
    return v as Object[];
  }

  // 取对象字段
  get(key: string): JsonNode | null {
    const rec: Record<string, Object> | null = this.asRecord();
    if (rec === null) {
      return null;
    }
    const next: Object | undefined = rec[key];
    if (next === undefined || next === null) {
      return null;
    }
    return new JsonNode(next);
  }

  // 取数组字段的子节点列表（用于 sections / cards / episodes / suggestions）
  nodes(key: string): JsonNode[] {
    const field: JsonNode | null = this.get(key);
    const out: JsonNode[] = [];
    if (field === null) {
      return out;
    }
    const arr: Object[] | null = field.asList();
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

  // 点号路径取值：如 'pagination.total'、'target.variant_id'
  path(dotPath: string): JsonNode | null {
    const parts: string[] = dotPath.split('.');
    let cur: JsonNode | null = this;
    for (let i = 0; i < parts.length; i++) {
      if (cur === null) {
        return null;
      }
      cur = cur.get(parts[i]);
    }
    return cur;
  }

  asString(def: string): string {
    const v: Object | null = this.value;
    if (v === null || v === undefined) {
      return def;
    }
    if (typeof v === 'string') {
      return v as string;
    }
    if (typeof v === 'number' || typeof v === 'boolean') {
      return String(v);
    }
    return def;
  }

  asNumber(def: number): number {
    const v: Object | null = this.value;
    if (v === null || v === undefined) {
      return def;
    }
    if (typeof v === 'number') {
      return v as number;
    }
    if (typeof v === 'string') {
      const n: number = Number(v as string);
      return isNaN(n) ? def : n;
    }
    return def;
  }

  asBool(def: boolean): boolean {
    const v: Object | null = this.value;
    if (v === null || v === undefined) {
      return def;
    }
    if (typeof v === 'boolean') {
      return v as boolean;
    }
    if (typeof v === 'string') {
      return (v as string) === 'true';
    }
    if (typeof v === 'number') {
      return (v as number) !== 0;
    }
    return def;
  }

  asStringArray(): string[] {
    const arr: Object[] | null = this.asList();
    const out: string[] = [];
    if (arr === null) {
      return out;
    }
    for (let i = 0; i < arr.length; i++) {
      const item: Object = arr[i];
      if (typeof item === 'string' && (item as string).length > 0) {
        out.push(item as string);
      }
    }
    return out;
  }

  str(dotPath: string, def: string): string {
    const n: JsonNode | null = this.path(dotPath);
    return n === null ? def : n.asString(def);
  }

  num(dotPath: string, def: number): number {
    const n: JsonNode | null = this.path(dotPath);
    return n === null ? def : n.asNumber(def);
  }

  bool(dotPath: string, def: boolean): boolean {
    const n: JsonNode | null = this.path(dotPath);
    return n === null ? def : n.asBool(def);
  }

  // 取字符串数组字段（genres / actors / directors）
  strArray(dotPath: string): string[] {
    const n: JsonNode | null = this.path(dotPath);
    return n === null ? [] : n.asStringArray();
  }

  // 原始数组长度（无节点时 0）
  count(): number {
    const arr: Object[] | null = this.asList();
    return arr === null ? 0 : arr.length;
  }
}