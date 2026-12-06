import { http } from '@kit.NetworkKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util, buffer } from '@kit.ArkTS';

/**
 * 订阅（sing-box 官方叫 provider，reF1nd 分支实现）。
 *
 * 思路：把「节点从哪来」交给内核。App 只负责把订阅链接写成配置里的
 * providers（type: remote），内核自己下载、解析（base64 节点列表 / Clash YAML /
 * sing-box JSON / SIP008 都支持）、按 update_interval 自动更新，
 * 并把节点以 `标签/节点名` 的形式注入到选择器里。
 */

export interface SubItem {
  /** 订阅名称，同时用作 provider 标签，节点会显示为 `名称/节点名` */
  name: string;
  url: string;
  /** provider 标签 */
  tag: string;
  /** 由订阅生成的配置文件（位于 filesDir） */
  config: string;
  /** 自动更新间隔，最小 1h */
  interval: string;
}

export interface SubUsage {
  upload: number;
  download: number;
  total: number;
  expire: number;
}

const SUBS_FILE: string = 'subscriptions.json';
const PROVIDER_DIR: string = 'providers';
const HEALTH_URL: string = 'http://www.gstatic.com/generate_204';
const MIN_INTERVAL: string = '1h';

function field(obj: Record<string, Object>, key: string): string {
  const v: Object | undefined = obj[key];
  return v === undefined || v === null ? '' : v.toString();
}

function exists(path: string): boolean {
  try {
    return fs.accessSync(path);
  } catch (e) {
    return false;
  }
}

function writeText(path: string, text: string): void {
  const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(file.fd, text);
  } finally {
    fs.closeSync(file);
  }
}

function asRecords(arr: Object[]): Record<string, Object>[] {
  const out: Record<string, Object>[] = [];
  for (let i = 0; i < arr.length; i++) {
    out.push(arr[i] as Record<string, Object>);
  }
  return out;
}

function membersOf(obj: Record<string, Object>): string[] {
  const raw: Object[] = (obj['outbounds'] as Object[]) ?? [];
  const out: string[] = [];
  for (let i = 0; i < raw.length; i++) {
    out.push(raw[i].toString());
  }
  return out;
}

/** 复制对象并丢掉指定字段（ArkTS 里 delete 不好用，重建更稳） */
function copyWithout(obj: Record<string, Object>, dropKeys: string[]): Record<string, Object> {
  const out: Record<string, Object> = {};
  const keys: string[] = Object.keys(obj);
  for (let i = 0; i < keys.length; i++) {
    const k: string = keys[i];
    if (dropKeys.indexOf(k) >= 0) {
      continue;
    }
    out[k] = obj[k];
  }
  return out;
}

export function loadSubscriptions(filesDir: string): SubItem[] {
  const path: string = filesDir + '/' + SUBS_FILE;
  if (!exists(path)) {
    return [];
  }
  try {
    const raw: string = fs.readTextSync(path);
    const root: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
    const items: Object[] = (root['items'] as Object[]) ?? [];
    const out: SubItem[] = [];
    for (let i = 0; i < items.length; i++) {
      const it: Record<string, Object> = items[i] as Record<string, Object>;
      const name: string = field(it, 'name');
      if (name.length === 0) {
        continue;
      }
      out.push({
        name: name,
        url: field(it, 'url'),
        tag: field(it, 'tag').length > 0 ? field(it, 'tag') : name,
        config: field(it, 'config').length > 0 ? field(it, 'config') : name + '.json',
        interval: field(it, 'interval').length > 0 ? field(it, 'interval') : '24h'
      });
    }
    return out;
  } catch (e) {
    return [];
  }
}

export function saveSubscriptions(filesDir: string, items: SubItem[]): void {
  const root: Record<string, Object> = {};
  const arr: SubItem[] = [];
  for (let i = 0; i < items.length; i++) {
    arr.push(items[i]);
  }
  root['items'] = arr;
  writeText(filesDir + '/' + SUBS_FILE, JSON.stringify(root, null, 2));
}

/**
 * 用模板配置生成一份「订阅配置」：
 * - 加 providers（remote），带自动更新与健康检查；
 * - 把原来「只由节点组成」的选择器/测速组换成 provider 驱动；
 * - 其余分流组、DNS、规则原样保留（规则只引用组名，不引用节点名，所以不用改）。
 */
export function buildSubscriptionConfig(templateText: string, filesDir: string, item: SubItem): string {
  const cfg: Record<string, Object> = JSON.parse(templateText) as Record<string, Object>;
  const outbounds: Record<string, Object>[] = asRecords((cfg['outbounds'] as Object[]) ?? []);

  const nodeTags: string[] = [];
  const isGroup: (o: Record<string, Object>) => boolean = (o: Record<string, Object>) => {
    const t: string = field(o, 'type');
    return t === 'selector' || t === 'urltest';
  };
  for (let i = 0; i < outbounds.length; i++) {
    const t: string = field(outbounds[i], 'type');
    if (t !== 'selector' && t !== 'urltest' && t !== 'direct' && t !== 'block' && t !== 'dns') {
      nodeTags.push(field(outbounds[i], 'tag'));
    }
  }
  const isNodeTag: (tag: string) => boolean = (tag: string) => nodeTags.indexOf(tag) >= 0;

  // 第一轮：找出「成员全是节点」的测速组（🚀 自动-测速 / 🐢 自动-稳定 这类）
  const pureGroupTags: string[] = [];
  for (let i = 0; i < outbounds.length; i++) {
    const o: Record<string, Object> = outbounds[i];
    if (!isGroup(o)) {
      continue;
    }
    const ms: string[] = membersOf(o);
    if (ms.length === 0) {
      continue;
    }
    let pure: boolean = true;
    for (let j = 0; j < ms.length; j++) {
      if (!isNodeTag(ms[j])) {
        pure = false;
        break;
      }
    }
    if (pure) {
      pureGroupTags.push(field(o, 'tag'));
    }
  }

  // 选一个「自动选择」组（优先 urltest）接管 provider，其余纯节点组删掉
  let autoTag: string = '';
  for (let i = 0; i < outbounds.length; i++) {
    const o: Record<string, Object> = outbounds[i];
    if (field(o, 'type') === 'urltest' && pureGroupTags.indexOf(field(o, 'tag')) >= 0) {
      autoTag = field(o, 'tag');
      break;
    }
  }
  if (autoTag.length === 0 && pureGroupTags.length > 0) {
    autoTag = pureGroupTags[0];
  }
  const droppedPure: string[] = [];
  for (let i = 0; i < pureGroupTags.length; i++) {
    if (pureGroupTags[i] !== autoTag) {
      droppedPure.push(pureGroupTags[i]);
    }
  }

  // 第二轮：剔除节点、自动组与多余测速组后为空的组，就是主选择器（📦 sing-box）
  const deadTags: string[] = [];
  let mainTag: string = '';
  for (let i = 0; i < outbounds.length; i++) {
    const o: Record<string, Object> = outbounds[i];
    if (!isGroup(o) || field(o, 'tag') === autoTag) {
      continue;
    }
    const ms: string[] = membersOf(o);
    let alive: number = 0;
    for (let j = 0; j < ms.length; j++) {
      const m: string = ms[j];
      if (!isNodeTag(m) && droppedPure.indexOf(m) < 0 && m !== autoTag) {
        alive++;
      }
    }
    if (alive === 0) {
      if (mainTag.length === 0) {
        mainTag = field(o, 'tag');
      } else {
        deadTags.push(field(o, 'tag'));
      }
    }
  }

  // 全是节点、没有组可复用时，自己造一个主选择器
  const created: Record<string, Object>[] = [];
  if (mainTag.length === 0) {
    mainTag = 'PROXY';
    const g: Record<string, Object> = {};
    g['type'] = 'selector';
    g['tag'] = mainTag;
    created.push(g);
  }

  const kept: Record<string, Object>[] = [];
  for (let i = 0; i < created.length; i++) {
    kept.push(created[i]);
  }
  for (let i = 0; i < outbounds.length; i++) {
    const o: Record<string, Object> = outbounds[i];
    const tag: string = field(o, 'tag');
    const type: string = field(o, 'type');

    if (tag === autoTag) {
      // 自动组接管 provider：延迟测试由 urltest 自己做，不再需要 provider 健康检查
      const g: Record<string, Object> = copyWithout(o, ['default', 'outbounds']);
      g['outbounds'] = [] as string[];
      g['providers'] = [item.tag] as string[];
      // 探测间隔从 3m 放宽到 10m：8 个节点每轮都会产生探测日志，3m 一轮太吵也更费电
      g['interval'] = '10m0s';
      g['tolerance'] = 50;
      kept.push(g);
      continue;
    }

    if (type === 'selector' || type === 'urltest') {
      if (tag === mainTag) {
        const g: Record<string, Object> = copyWithout(o, ['outbounds']);
        if (autoTag.length > 0) {
          // 主选择器保留「自动选择」，节点由它间接来自 provider
          g['outbounds'] = [autoTag] as string[];
          const def: string = field(o, 'default');
          if (def.length > 0 && def !== autoTag && isNodeTag(def)) {
            g['default'] = autoTag;
          } else if (def.length > 0 && (droppedPure.indexOf(def) >= 0 || deadTags.indexOf(def) >= 0)) {
            g['default'] = autoTag;
          }
        } else {
          // 没有自动组可复用：provider 直接挂在主选择器上
          g['outbounds'] = [] as string[];
          g['providers'] = [item.tag] as string[];
        }
        kept.push(g);
        continue;
      }
      if (deadTags.indexOf(tag) >= 0 || droppedPure.indexOf(tag) >= 0) {
        continue;
      }
      const ms: string[] = membersOf(o);
      const survivors: string[] = [];
      for (let j = 0; j < ms.length; j++) {
        const m: string = ms[j];
        if (isNodeTag(m) || droppedPure.indexOf(m) >= 0 || deadTags.indexOf(m) >= 0) {
          continue;
        }
        survivors.push(m);
      }
      if (survivors.length === 0) {
        continue;
      }
      let g: Record<string, Object> = copyWithout(o, ['outbounds']);
      g['outbounds'] = survivors;
      const def: string = field(o, 'default');
      if (def.length > 0 && (isNodeTag(def) || droppedPure.indexOf(def) >= 0 ||
        deadTags.indexOf(def) >= 0)) {
        g = copyWithout(g, ['default']);
      }
      kept.push(g);
      continue;
    }
    if (isNodeTag(tag)) {
      continue; // 节点改由 provider 提供
    }
    kept.push(o);
  }

  // 规则/DNS/HTTP 客户端里若引用了被删掉的组或旧节点，统一指回主选择器
  const remap: string[] = droppedPure.concat(deadTags).concat(nodeTags);
  const fixRef: (holder: Record<string, Object>, key: string) => void =
    (holder: Record<string, Object>, key: string) => {
      const v: Object | undefined = holder[key];
      if (v === undefined || v === null) {
        return;
      }
      const s: string = v.toString();
      if (remap.indexOf(s) >= 0) {
        holder[key] = mainTag;
      }
    };

  const route: Record<string, Object> | undefined = cfg['route'] as Record<string, Object>;
  if (route !== undefined) {
    fixRef(route, 'final');
    const rules: Object[] = (route['rules'] as Object[]) ?? [];
    for (let i = 0; i < rules.length; i++) {
      fixRef(rules[i] as Record<string, Object>, 'outbound');
    }
  }
  const dns: Record<string, Object> | undefined = cfg['dns'] as Record<string, Object>;
  if (dns !== undefined) {
    const servers: Object[] = (dns['servers'] as Object[]) ?? [];
    for (let i = 0; i < servers.length; i++) {
      fixRef(servers[i] as Record<string, Object>, 'detour');
    }
  }
  const clients: Object[] = (cfg['http_clients'] as Object[]) ?? [];
  for (let i = 0; i < clients.length; i++) {
    fixRef(clients[i] as Record<string, Object>, 'detour');
  }

  cfg['outbounds'] = kept;

  // providers：远程订阅 + 自动更新
  const health: Record<string, Object> = {};
  health['enabled'] = false;
  health['url'] = HEALTH_URL;
  health['interval'] = '10m';
  health['timeout'] = '3s';

  // 订阅内容由 App 自己下载（ArkTS 的 http 走系统网络，不受 VPN 扩展进程限制），
  // 内核这边只用 local provider 读文件——好处是内核启动完全不联网：
  // 不会出现 VPN 起来后 DNS 指向 VPN、内核又在 tun 起来之前做解析导致的 deadline exceeded，
  // 也不会因为机场限流 403 而启动失败。文件改了内核会自动重载。
  const provider: Record<string, Object> = {};
  provider['type'] = 'local';
  provider['tag'] = item.tag;
  provider['path'] = providerFilePath(filesDir, item);
  provider['health_check'] = health;
  cfg['providers'] = [provider] as Object[];

  return JSON.stringify(cfg, null, 2);
}

/** update_interval 最小 1h，写小了内核会重置为 1h，这里先规整掉 */
function normalizeInterval(raw: string): string {
  const t: string = raw.trim();
  if (t.length === 0) {
    return '24h';
  }
  const m: number = t.endsWith('h') ? parseInt(t.substring(0, t.length - 1)) : 0;
  if (m <= 0) {
    return MIN_INTERVAL;
  }
  return m + 'h';
}

/** 让内核立刻重新拉一次订阅（Clash 兼容接口：PUT /providers/proxies/{tag}） */
export async function refreshProvider(base: string, tag: string): Promise<void> {
  const client = http.createHttp();
  try {
    const resp = await client.request(base + '/providers/proxies/' + encodeURIComponent(tag), {
      method: http.RequestMethod.PUT,
      connectTimeout: 8000,
      readTimeout: 20000
    });
    if (resp.responseCode !== 204 && resp.responseCode !== 200) {
      throw new Error('HTTP ' + resp.responseCode);
    }
  } finally {
    client.destroy();
  }
}

/** 订阅流量/到期：Clash 兼容接口 /providers/proxies 里带 subscriptionInfo */
export async function fetchSubscriptionUsage(base: string, tag: string): Promise<SubUsage | null> {
  const client = http.createHttp();
  try {
    const resp = await client.request(base + '/providers/proxies', {
      method: http.RequestMethod.GET,
      connectTimeout: 5000,
      readTimeout: 5000
    });
    if (resp.responseCode !== 200) {
      return null;
    }
    const root: Record<string, Object> = JSON.parse(resp.result.toString()) as Record<string, Object>;
    const map: Record<string, Object> = (root['providers'] as Record<string, Object>) ?? {};
    const one: Record<string, Object> | undefined = map[tag] as Record<string, Object>;
    if (one === undefined) {
      return null;
    }
    const info: Record<string, Object> | undefined = one['subscriptionInfo'] as Record<string, Object>;
    if (info === undefined) {
      return null;
    }
    // 内核序列化用的是首字母大写字段
    const num: (lower: string, upper: string) => number = (lower: string, upper: string) => {
      let v: Object | undefined = info[lower];
      if (v === undefined) {
        v = info[upper];
      }
      return v === undefined || v === null ? 0 : Number(v.toString());
    };
    return {
      upload: num('upload', 'Upload'),
      download: num('download', 'Download'),
      total: num('total', 'Total'),
      expire: num('expire', 'Expire')
    };
  } catch (e) {
    return null;
  } finally {
    client.destroy();
  }
}

/** 把字节数格式化成 1.2 GB */
export function formatBytes(bytes: number): string {
  if (bytes <= 0) {
    return '—';
  }
  const units: string[] = ['B', 'KB', 'MB', 'GB', 'TB'];
  let v: number = bytes;
  let i: number = 0;
  while (v >= 1024 && i < units.length - 1) {
    v = v / 1024;
    i++;
  }
  return (i < 2 ? v.toFixed(0) : v.toFixed(2)) + ' ' + units[i];
}
/** 订阅原文落盘位置（local provider 读这个文件） */
export function providerFilePath(filesDir: string, item: SubItem): string {
  return filesDir + '/' + PROVIDER_DIR + '/' + item.tag + '.nodes.json';
}

/** 用 App 自己的网络下载订阅原文；UA 跟内核一致，机场会据此返回 sing-box 格式 */
export async function downloadSubscription(url: string): Promise<string> {
  const client = http.createHttp();
  try {
    const resp = await client.request(url, {
      method: http.RequestMethod.GET,
      connectTimeout: 15000,
      readTimeout: 30000,
      header: { 'User-Agent': 'sing-box 1.15.0' }
    });
    if (resp.responseCode !== 200) {
      throw new Error('HTTP ' + resp.responseCode);
    }
    const text: string = resp.result.toString();
    if (text.length === 0) {
      throw new Error('订阅内容为空');
    }
    return text;
  } finally {
    client.destroy();
  }
}

/** 把订阅原文写到 provider 文件里 */
export function writeProviderFile(filesDir: string, item: SubItem, content: string): string {
  const dir: string = filesDir + '/' + PROVIDER_DIR;
  try {
    fs.mkdirSync(dir, true);
  } catch (e) {
    // 目录已存在
  }
  const path: string = providerFilePath(filesDir, item);
  writeText(path, content);
  return path;
}

/**
 * 解析订阅内容里的节点链接（vless:// / trojan:// / ss://），返回 sing-box outbound 数组。
 * 官方内核不支持 providers，只能把节点展开成静态 outbounds。
 */
export function parseNodeLinks(raw: string): Record<string, Object>[] {
  let text: string = raw.trim();
  // 机场对 sing-box UA 经常直接返回一整份 sing-box 配置：直接取它的 outbounds
  if (text.startsWith('{')) {
    try {
      const cfg: Record<string, Object> = JSON.parse(text) as Record<string, Object>;
      const list: Object[] = (cfg['outbounds'] as Object[]) ?? [];
      const nodes: Record<string, Object>[] = [];
      for (let i = 0; i < list.length; i++) {
        const o: Record<string, Object> = list[i] as Record<string, Object>;
        const type: string = (o['type'] ?? '').toString();
        const tag: string = (o['tag'] ?? '').toString();
        if (tag.length === 0) {
          continue;
        }
        if (type === 'selector' || type === 'urltest' || type === 'direct' ||
          type === 'block' || type === 'dns') {
          continue;
        }
        nodes.push(o);
      }
      if (nodes.length > 0) {
        return nodes;
      }
    } catch (e) {
      // 不是合法 JSON，继续按链接解析
    }
  }
  // base64 编码的节点列表
  if (text.indexOf('://') < 0) {
    try {
      const decoded: string = util.TextDecoder.create('utf-8').decodeToString(
        new Uint8Array(buffer.from(text, 'base64').buffer));
      if (decoded.indexOf('://') >= 0) {
        text = decoded;
      }
    } catch (e) {
      // 不是 base64
    }
  }
  const out: Record<string, Object>[] = [];
  const lines: string[] = text.split('\n');
  let idx: number = 0;
  for (let i = 0; i < lines.length; i++) {
    const line: string = lines[i].trim();
    if (line.length === 0) {
      continue;
    }
    try {
      const o: Record<string, Object> | null = parseOneLink(line, idx + 1);
      if (o !== null) {
        out.push(o);
        idx++;
      }
    } catch (e) {
      // 单条解析失败跳过
    }
  }
  return out;
}

function parseOneLink(line: string, n: number): Record<string, Object> | null {
  if (!line.startsWith('vless://')) {
    return null;
  }
  const body: string = line.substring('vless://'.length);
  const hashAt: number = body.indexOf('#');
  const name: string = hashAt >= 0 ? decodeURIComponent(body.substring(hashAt + 1)) : ('节点' + n);
  let rest: string = hashAt >= 0 ? body.substring(0, hashAt) : body;
  const qAt: number = rest.indexOf('?');
  const query: string = qAt >= 0 ? rest.substring(qAt + 1) : '';
  rest = qAt >= 0 ? rest.substring(0, qAt) : rest;
  const at: number = rest.lastIndexOf('@');
  if (at < 0) {
    return null;
  }
  const uuid: string = rest.substring(0, at);
  const hostPort: string = rest.substring(at + 1);
  const colon: number = hostPort.lastIndexOf(':');
  const server: string = colon > 0 ? hostPort.substring(0, colon) : hostPort;
  const port: number = colon > 0 ? Number(hostPort.substring(colon + 1)) : 443;

  const params: Map<string, string> = new Map<string, string>();
  const parts: string[] = query.split('&');
  for (let i = 0; i < parts.length; i++) {
    const kv: string[] = parts[i].split('=');
    if (kv.length === 2) {
      params.set(kv[0], decodeURIComponent(kv[1]));
    }
  }
  const o: Record<string, Object> = {};
  o['type'] = 'vless';
  o['tag'] = name;
  o['server'] = server;
  o['server_port'] = port;
  o['uuid'] = uuid;

  const security: string = params.get('security') ?? '';
  if (security === 'tls' || security === 'reality') {
    const tls: Record<string, Object> = {};
    tls['enabled'] = true;
    const sni: string = params.get('sni') ?? params.get('host') ?? '';
    if (sni.length > 0) {
      tls['server_name'] = sni;
    }
    const fp: string = params.get('fp') ?? '';
    if (fp.length > 0) {
      const utls: Record<string, Object> = {};
      utls['enabled'] = true;
      utls['fingerprint'] = fp;
      tls['utls'] = utls;
    }
    o['tls'] = tls;
  }

  const netType: string = params.get('type') ?? 'tcp';
  if (netType === 'ws') {
    const transport: Record<string, Object> = {};
    transport['type'] = 'ws';
    transport['path'] = params.get('path') ?? '/';
    const host: string = params.get('host') ?? '';
    if (host.length > 0) {
      const headers: Record<string, Object> = {};
      headers['Host'] = host;
      transport['headers'] = headers;
    }
    o['transport'] = transport;
  } else if (netType === 'grpc') {
    const transport: Record<string, Object> = {};
    transport['type'] = 'grpc';
    transport['service_name'] = params.get('serviceName') ?? '';
    o['transport'] = transport;
  }
  return o;
}

/** 把订阅节点展开成静态配置（官方内核用，不含 providers） */
export function buildStaticSubscriptionConfig(templateText: string, nodes: Record<string, Object>[]): string {
  const cfg: Record<string, Object> = JSON.parse(templateText) as Record<string, Object>;
  const tags: string[] = [];
  for (let i = 0; i < nodes.length; i++) {
    tags.push(nodes[i]['tag'].toString());
  }
  const autoTag: string = '🟢 自动-测速';
  const rewritten: Record<string, Object>[] = [];
  const src: Record<string, Object>[] = (cfg['outbounds'] as Record<string, Object>[]) ?? [];
  for (let i = 0; i < src.length; i++) {
    const o: Record<string, Object> = src[i];
    const type: string = (o['type'] ?? '').toString();
    const tag: string = (o['tag'] ?? '').toString();
    if (type === 'selector' || type === 'urltest') {
      if (tag === autoTag) {
        o['outbounds'] = tags as Object[];
        o['interval'] = '10m0s';
        o['tolerance'] = 50;
      } else {
        const old: string[] = [];
        const arr: Object[] = (o['outbounds'] as Object[]) ?? [];
        for (let j = 0; j < arr.length; j++) {
          old.push(arr[j].toString());
        }
        // 只保留仍然存在的组/DIRECT，其余换成自动组
        const keep: Object[] = [];
        for (let j = 0; j < old.length; j++) {
          const m: string = old[j];
          if (m === 'DIRECT' || m === '❌ REJECT-DROP' || m === 'GLOBAL' || m === autoTag ||
            (m.indexOf('📦') === 0) || m.indexOf('自动') >= 0) {
            keep.push(m);
          }
        }
        if (keep.length === 0) {
          keep.push(autoTag);
        }
        o['outbounds'] = keep;
      }
      rewritten.push(o);
      continue;
    }
    if (type === 'direct' || type === 'block') {
      rewritten.push(o);
    }
    // 其它类型（原来的节点）全部丢弃，用解析出来的节点替换
  }
  for (let i = 0; i < nodes.length; i++) {
    rewritten.push(nodes[i]);
  }
  cfg['outbounds'] = rewritten as Object[];
  // 官方内核不认识 providers 字段（哪怕是空数组），序列化后整体删掉
  let text: string = JSON.stringify(cfg, null, 2);
  text = text.replace(/"providers":\s*\[[^\]]*\],?\s*/g, '');
  return text;
}