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

function pad(text: string): string {
  return text;
}

export class ClashApi {
  private base: string = 'http://192.168.3.72:9090';

  constructor(base: string) {
    this.base = base;
  }

  setBase(base: string): void {
    this.base = base;
  }

  getBase(): string {
    return this.base;
  }

  private async requestText(path: string, method: http.RequestMethod, body: string): Promise<string> {
    const client = http.createHttp();
    try {
      const options: http.HttpRequestOptions = {
        method: method,
        connectTimeout: 5000,
        readTimeout: 5000,
        header: { 'Content-Type': 'application/json' },
        extraData: body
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
    const parsed: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
    const proxiesMap: Record<string, Object> =
      (parsed['proxies'] as Record<string, Object>) ?? {} as Record<string, Object>;
    const names: string[] = Object.keys(proxiesMap);
    const all: ProxyEntry[] = [];
    for (let i = 0; i < names.length; i++) {
      const name: string = names[i];
      const item: Record<string, Object> = proxiesMap[name] as Record<string, Object>;
      const type: string = item['type'] === undefined ? '' : item['type'].toString();
      const now: string = item['now'] === undefined ? '' : item['now'].toString();
      let options: string[] = [];
      if (item['all'] !== undefined && item['all'] !== null) {
        const arr: Object[] = item['all'] as Object[];
        for (let j = 0; j < arr.length; j++) {
          options.push(arr[j].toString());
        }
      }
      let delay: number = 0;
      if (item['history'] !== undefined && item['history'] !== null) {
        const hist: Object[] = item['history'] as Object[];
        if (hist.length > 0) {
          const last: Record<string, Object> = hist[hist.length - 1] as Record<string, Object>;
          if (last['delay'] !== undefined) {
            delay = Number(last['delay']);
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
    const url: string = '/proxies/' + encodeURIComponent(name) +
      '/delay?timeout=10000&url=' + encodeURIComponent('http://www.gstatic.com/generate_204');
    const raw = await this.requestText(url, http.RequestMethod.GET, '');
    const obj: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
    const d: Object | undefined = obj['delay'];
    return d === undefined || d === null ? 0 : Number(d.toString());
  }
}

export function describeError(e: Object): string {
  return pad(e.toString());
}

export function toast(msg: string): void {
  promptAction.showToast({ message: msg, duration: 2000 });
}

/** 解析 Clash /proxies 的原始 JSON（主进程和扩展进程共用） */
export function parseProxies(raw: string): KernelSnapshot {
  const parsed: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
  const proxiesMap: Record<string, Object> =
    (parsed['proxies'] as Record<string, Object>) ?? {} as Record<string, Object>;
  const names: string[] = Object.keys(proxiesMap);
  const all: ProxyEntry[] = [];
  for (let i = 0; i < names.length; i++) {
    const name: string = names[i];
    const item: Record<string, Object> = proxiesMap[name] as Record<string, Object>;
    const type: string = item['type'] === undefined ? '' : item['type'].toString();
    const now: string = item['now'] === undefined ? '' : item['now'].toString();
    let options: string[] = [];
    if (item['all'] !== undefined && item['all'] !== null) {
      const arr: Object[] = item['all'] as Object[];
      for (let j = 0; j < arr.length; j++) {
        options.push(arr[j].toString());
      }
    }
    let delay: number = 0;
    if (item['history'] !== undefined && item['history'] !== null) {
      const hist: Object[] = item['history'] as Object[];
      if (hist.length > 0) {
        const last: Record<string, Object> = hist[hist.length - 1] as Record<string, Object>;
        if (last['delay'] !== undefined) {
          delay = Number(last['delay']);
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