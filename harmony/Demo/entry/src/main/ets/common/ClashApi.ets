import { http } from '@kit.NetworkKit';
import { promptAction } from '@kit.ArkUI';

export interface ProxyEntry {
  name: string;
  type: string;
  now: string;
  all: string[];
  delay: number;
}

export interface KernelSnapshot {
  proxies: ProxyEntry[];
  groups: ProxyEntry[];
  nodes: ProxyEntry[];
  connected: boolean;
  message: string;
}

/** 解析 /proxies/{name}/delay 的响应；非 JSON、非对象或非法 delay 一律按 0（测试失败）处理。 */
export function parseDelayResponse(raw: string): number {
  let parsed: Object;
  try {
    parsed = JSON.parse(raw) as Object;
  } catch (e) {
    return 0;
  }
  if (parsed === null || parsed === undefined || typeof parsed !== 'object' || Array.isArray(parsed)) {
    return 0;
  }
  const obj: Record<string, Object> = parsed as Record<string, Object>;
  const d: Object | undefined = obj['delay'];
  if (d === undefined || d === null) {
    return 0;
  }
  const n: number = Number(d.toString());
  return Number.isFinite(n) && n > 0 ? n : 0;
}

export class ClashApi {
  private base: string = 'http://127.0.0.1:9090';
  private secret: string = '';

  constructor(base: string) {
    this.base = base;
  }

  setBase(base: string): void {
    this.base = base;
  }

  getBase(): string {
    return this.base;
  }

  /** 本地控制 API 的访问密钥：内核侧配了 clash_api.secret 就必须带 Authorization */
  setSecret(secret: string): void {
    this.secret = secret;
  }

  getSecret(): string {
    return this.secret;
  }

  private async requestText(path: string, method: http.RequestMethod, body: string,
    timeoutMs: number = 5000): Promise<string> {
    const client = http.createHttp();
    try {
      const header: Record<string, string> = { 'Content-Type': 'application/json' };
      if (this.secret.length > 0) {
        header['Authorization'] = 'Bearer ' + this.secret;
      }
      const options: http.HttpRequestOptions = {
        method: method,
        connectTimeout: timeoutMs,
        readTimeout: timeoutMs,
        header: header,
        extraData: body,
        // 内核的响应不一定是 application/json：错误页/中间层可能回 octet-stream，
        // 不声明 STRING 时 result 是 ArrayBuffer，toString() 只会得到 "[object ArrayBuffer]"
        expectDataType: http.HttpDataType.STRING
      };
      const resp = await client.request(this.base + path, options);
      if (resp.responseCode !== 200 && resp.responseCode !== 204) {
        throw new Error('HTTP ' + resp.responseCode);
      }
      return resp.result === undefined || resp.result === null ? '' : resp.result.toString();
    } finally {
      client.destroy();
    }
  }

  async snapshot(): Promise<KernelSnapshot> {
    const raw = await this.requestText('/proxies', http.RequestMethod.GET, '');
    return parseProxies(raw);
  }

  /** 兼容旧实现 */
  async snapshotLegacy(): Promise<KernelSnapshot> {
    const raw = await this.requestText('/proxies', http.RequestMethod.GET, '');
    // 这段 JSON 来自内核 HTTP 响应：内核崩了/回了错误页时可以是任意文本。
    // 旧实现直接 JSON.parse + as Record，坏响应会抛 SyntaxError 冒到调用方；
    // 顶层是数组/null 时 `parsed['proxies']` 还会抛 TypeError。
    // 这里与 snapshot()/parseProxies() 对齐：解析失败一律返回空快照。
    const empty: KernelSnapshot = {
      proxies: [], groups: [], nodes: [], connected: false, message: 'proxies 解析失败'
    };
    let root: Object;
    try {
      root = JSON.parse(raw) as Object;
    } catch (e) {
      return empty;
    }
    if (root === null || root === undefined || Array.isArray(root)) {
      return empty;
    }
    const parsed: Record<string, Object> = root as Record<string, Object>;
    const proxiesRaw: Object | undefined = parsed['proxies'];
    if (proxiesRaw === undefined || proxiesRaw === null || Array.isArray(proxiesRaw)) {
      return empty;
    }
    const proxiesMap: Record<string, Object> = proxiesRaw as Record<string, Object>;
    const names: string[] = Object.keys(proxiesMap);
    const all: ProxyEntry[] = [];
    for (let i = 0; i < names.length; i++) {
      const name: string = names[i];
      const itemRaw: Object = proxiesMap[name];
      // 单个条目也可能是 null/数组（内核半初始化时见过）：跳过而不是整份失败
      if (itemRaw === null || itemRaw === undefined || Array.isArray(itemRaw)) {
        continue;
      }
      const item: Record<string, Object> = itemRaw as Record<string, Object>;
      const type: string = item['type'] === undefined ? '' : item['type'].toString();
      const now: string = item['now'] === undefined ? '' : item['now'].toString();
      let options: string[] = [];
      if (item['all'] !== undefined && item['all'] !== null && Array.isArray(item['all'])) {
        const arr: Object[] = item['all'] as Object[];
        for (let j = 0; j < arr.length; j++) {
          options.push(arr[j].toString());
        }
      }
      let delay: number = 0;
      if (item['history'] !== undefined && item['history'] !== null && Array.isArray(item['history'])) {
        const hist: Object[] = item['history'] as Object[];
        if (hist.length > 0) {
          const lastRaw: Object = hist[hist.length - 1];
          if (lastRaw !== null && lastRaw !== undefined && !Array.isArray(lastRaw)) {
            const last: Record<string, Object> = lastRaw as Record<string, Object>;
            if (last['delay'] !== undefined) {
              delay = Number(last['delay']);
            }
          }
        }
      }
      all.push({ name: name, type: type, now: now, all: options, delay: delay });
    }
    const groups: ProxyEntry[] = all.filter((p: ProxyEntry) => p.all.length > 0);
    const nodes: ProxyEntry[] = all.filter((p: ProxyEntry) => p.all.length === 0);
    return {
      proxies: all,
      groups: groups,
      nodes: nodes,
      connected: true,
      message: '已连接 · ' + all.length + ' 个代理'
    };
  }

  async select(group: string, target: string): Promise<void> {
    const body: string = '{"name":' + JSON.stringify(target) + '}';
    await this.requestText('/proxies/' + encodeURIComponent(group), http.RequestMethod.PUT, body);
  }

  async testDelay(name: string): Promise<number> {
    // 内核端按 URL 上的 timeout（毫秒）最多等 8 秒才回结果，客户端必须比它更久。
    // 旧实现写死 5 秒读超时，比内核的 10 秒还短：慢节点一律被客户端先掐断，
    // 表现为「所有节点测试失败 / 延迟永远刷不新」。
    const url: string = '/proxies/' + encodeURIComponent(name) +
      '/delay?timeout=8000&url=' + encodeURIComponent('https://www.gstatic.com/generate_204');
    const raw = await this.requestText(url, http.RequestMethod.GET, '', 12000);
    return parseDelayResponse(raw);
  }
}

export function describeError(e: Object): string {
  if (e === undefined || e === null) {
    return 'unknown error';
  }
  return e.toString();
}

export function toast(msg: string): void {
  promptAction.showToast({ message: msg, duration: 2000 });
}

/** 解析 Clash /proxies 的原始 JSON（主进程和扩展进程共用） */
export function parseProxies(raw: string): KernelSnapshot {
  // 这段 JSON 来自内核 HTTP 响应：内核崩了、被中间层替换、或回了错误页时，
  // 内容可以是任意文本。旧实现直接 `as Record` 后取 ['proxies']，
  // 顶层是数组/null 时会抛 TypeError，把「刷新节点」打成未知错误。
  const empty: KernelSnapshot = {
    proxies: [], groups: [], nodes: [], connected: false, message: 'proxies 解析失败'
  };
  let parsedRoot: Object;
  try {
    parsedRoot = JSON.parse(raw) as Object;
  } catch (e) {
    return empty;
  }
  if (parsedRoot === null || parsedRoot === undefined || typeof parsedRoot !== 'object' ||
    Array.isArray(parsedRoot)) {
    return empty;
  }
  const parsed: Record<string, Object> = parsedRoot as Record<string, Object>;
  const rawMap: Object | undefined = parsed['proxies'];
  const proxiesMap: Record<string, Object> =
    (rawMap !== undefined && rawMap !== null && typeof rawMap === 'object' && !Array.isArray(rawMap))
      ? rawMap as Record<string, Object> : {} as Record<string, Object>;
  const names: string[] = Object.keys(proxiesMap);
  const all: ProxyEntry[] = [];
  for (let i = 0; i < names.length; i++) {
    const name: string = names[i];
    const rawItem: Object = proxiesMap[name];
    // proxies 下每个值必须是对象；混进 null/标量时既可能抛错，也可能被当成幽灵节点
    if (rawItem === null || rawItem === undefined || typeof rawItem !== 'object' || Array.isArray(rawItem)) {
      continue;
    }
    const item: Record<string, Object> = rawItem as Record<string, Object>;
    const rawType: Object | undefined = item['type'];
    const rawNow: Object | undefined = item['now'];
    const type: string = rawType === undefined || rawType === null ? '' : rawType.toString();
    const now: string = rawNow === undefined || rawNow === null ? '' : rawNow.toString();
    let options: string[] = [];
    if (item['all'] !== undefined && item['all'] !== null && Array.isArray(item['all'])) {
      const arr: Object[] = item['all'] as Object[];
      for (let j = 0; j < arr.length; j++) {
        const opt: Object | undefined = arr[j];
        if (opt !== undefined && opt !== null) {
          options.push(opt.toString());
        }
      }
    }
    let delay: number = 0;
    if (item['history'] !== undefined && item['history'] !== null && Array.isArray(item['history'])) {
      const hist: Object[] = item['history'] as Object[];
      if (hist.length > 0) {
        const rawLast: Object = hist[hist.length - 1];
        // history 末项必须是对象：内核可能回 [null] 或 [0]
        if (rawLast !== null && rawLast !== undefined && typeof rawLast === 'object' && !Array.isArray(rawLast)) {
          const last: Record<string, Object> = rawLast as Record<string, Object>;
          if (last['delay'] !== undefined && last['delay'] !== null) {
            const n: number = Number(last['delay']);
            // NaN/负数会让界面显示异常延迟，退化成 0（未知）
            delay = Number.isFinite(n) && n > 0 ? n : 0;
          }
        }
      }
    }
    all.push({ name: name, type: type, now: now, all: options, delay: delay });
  }
  const groups: ProxyEntry[] = all.filter((p: ProxyEntry) => p.all.length > 0);
  const nodes: ProxyEntry[] = all.filter((p: ProxyEntry) => p.all.length === 0);
  return {
    proxies: all,
    groups: groups,
    nodes: nodes,
    connected: true,
    message: '已连接 · ' + all.length + ' 个代理'
  };
}
