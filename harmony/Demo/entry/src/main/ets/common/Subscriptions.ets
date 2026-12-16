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
  /**
   * 最近一次下载订阅时从响应头 subscription-userinfo 解析到的用量快照。
   * 订阅配置用的是 type=local provider（reF1nd 的 ProviderLocal 不实现
   * ProviderSubscriptionInfo，/providers/proxies 里没有 subscriptionInfo），
   * 所以流量/到期只能靠下载响应头这份本地数据来展示。
   */
  usedUpload?: number;
  usedDownload?: number;
  usedTotal?: number;
  usedExpire?: number;
  usageAt?: number;
  /** 最近一次成功下载订阅内容的时间（自动更新依据 interval 判断是否到期） */
  updatedAt?: number;
  /** nodes keeps the app template; full explicitly preserves the whole JSON. */
  mode?: string;
}

export interface SubUsage {
  upload: number;
  download: number;
  total: number;
  expire: number;
}

export interface DownloadResult {
  content: string;
  usage: SubUsage | null;
}

const SUBS_FILE: string = 'subscriptions.json';
const PROVIDER_DIR: string = 'providers';
const HEALTH_URL: string = 'https://www.gstatic.com/generate_204';
const MIN_INTERVAL: string = '1h';

function field(obj: Record<string, Object>, key: string): string {
  const v: Object | undefined = obj[key];
  return v === undefined || v === null ? '' : v.toString();
}

function numField(obj: Record<string, Object>, key: string): number {
  const n: number = Number(field(obj, key));
  return Number.isNaN(n) ? 0 : n;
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

/** 先写临时文件再 rename：进程被杀时不会留下半截 JSON（订阅列表/provider 原文）。 */
function writeTextAtomic(path: string, text: string): void {
  const tmp: string = path + '.tmp';
  const file = fs.openSync(tmp, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(file.fd, text);
  } finally {
    fs.closeSync(file);
  }
  try {
    fs.renameSync(tmp, path);
  } catch (e) {
    // 个别文件系统不允许 rename 覆盖，退回「删除后重命名」
    try {
      fs.unlinkSync(path);
    } catch (e2) {
      // 目标不存在
    }
    fs.renameSync(tmp, path);
  }
}

/**
 * 配置文件名必须是扁平的 .json。
 * 旧版订阅名直接拼成 <name>.json，含 / 或 .. 时会写到子目录甚至沙箱外；
 * 订阅记录里的 config 字段又会被直接拿来 writeTo / unlink，必须在读入时兜底。
 */
function sanitizeConfigFile(raw: string): string {
  let out: string = raw.trim();
  const slash: number = Math.max(out.lastIndexOf('/'), out.lastIndexOf('\\'));
  if (slash >= 0) {
    out = out.substring(slash + 1);
  }
  out = out.split('..').join('.');
  const bad: string[] = [':', '*', '?', '"', '<', '>', '|', '\n', '\r', '\t'];
  for (let i = 0; i < bad.length; i++) {
    out = out.split(bad[i]).join('-');
  }
  if (!out.endsWith('.json')) {
    out = out + '.json';
  }
  if (out.length <= 5) {
    out = 'sub.json';
  }
  if (out.length > 80) {
    out = out.substring(0, 76) + '.json';
  }
  return out;
}

/**
 * 运行时状态文件名（与 Index.isReservedConfigName 同一套）：订阅的 config 不能用它们。
 * listConfigs 会过滤这些文件，但旧账本里的 config 可能已经存成了保留名。
 */
const RESERVED_CONFIG_BASES: string[] = ['traffic', 'vpn-config', 'kernel-config', 'dashboard',
  'subscriptions', 'vpn-active', 'ui-settings', 'proxies', 'vpn-state', 'delay-req', 'delay-res',
  'warp-masque-identity', 'log-level', 'providers', 'action-req', 'action-res', 'recovery',
  'vpn-desired', 'restart-budget-ui', 'restart-budget-ext', 'restart-budget-watchdog',
  'kernel', 'clash-config', 'vpn-restarts'];

function isReservedConfigBase(fileName: string): boolean {
  const base: string = fileName.endsWith('.json') ? fileName.substring(0, fileName.length - 5) : fileName;
  return RESERVED_CONFIG_BASES.indexOf(base) >= 0;
}

function asRecords(arr: Object[]): Record<string, Object>[] {  const out: Record<string, Object>[] = [];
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
    let renamedCfg: boolean = false;
    for (let i = 0; i < items.length; i++) {
      const it: Record<string, Object> = items[i] as Record<string, Object>;
      const name: string = field(it, 'name');
      if (name.length === 0) {
        continue;
      }
      // 旧版订阅记录可能带 /、.. 等字符：tag 会被 sanitizeTag 兜底到 providers/，
      // 但 config 是直接拼 filesDir 的文件名，不规范化会写到子目录甚至沙箱外
      const rawTag: string = field(it, 'tag').length > 0 ? field(it, 'tag') : name;
      const rawCfg: string = field(it, 'config').length > 0 ? field(it, 'config') : name + '.json';
      let cfg: string = sanitizeConfigFile(rawCfg);
      // 修复前的版本可能把保留名存进 config（如订阅名 subscriptions → subscriptions.json）：
      // 再进订阅页 rebuild 时 writeTo(item.config) 会把账本/状态文件覆盖 → 改成安全名并写回。
      if (isReservedConfigBase(cfg)) {
        let alt: string = 'sub-' + cfg;
        let seq: number = 2;
        let clash: boolean = true;
        while (clash) {
          clash = false;
          for (let j = 0; j < out.length; j++) {
            if (out[j].config === alt) {
              clash = true;
              break;
            }
          }
          if (clash) {
            alt = 'sub-' + seq + '-' + cfg;
            seq++;
          }
        }
        cfg = alt;
        renamedCfg = true;
      }
      let mode: string = field(it, 'mode') === 'full' ? 'full' : 'nodes';
      if (!field(it, 'mode')) {
        // Migrate already-saved full profiles, not arbitrary subscriptions with DNS/routes.
        // 这里只是在「猜测旧订阅属于哪种模式」，猜不出来就保持默认 nodes；
        // 因此任何异常都不该影响订阅列表的加载 —— 但仍要保证不因类型假设而抛出。
        try {
          const parsedExisting: Object =
            JSON.parse(fs.readTextSync(filesDir + '/' + sanitizeConfigFile(rawCfg))) as Object;
          if (parsedExisting !== null && parsedExisting !== undefined && !Array.isArray(parsedExisting)) {
            const existing: Record<string, Object> = parsedExisting as Record<string, Object>;
            const rawEndpoints: Object | undefined = existing['endpoints'];
            const endpoints: Record<string, Object>[] =
              (rawEndpoints !== undefined && rawEndpoints !== null && Array.isArray(rawEndpoints))
                ? rawEndpoints as Record<string, Object>[] : [];
            if (endpoints.some((endpoint: Record<string, Object>) =>
              endpoint !== null && endpoint !== undefined && endpoint['type'] === 'tailscale')) {
              mode = 'full';
            } else {
              const source: string = fs.readTextSync(filesDir + '/' + PROVIDER_DIR + '/' + sanitizeTag(rawTag) + '.nodes.json');
              const original: string = completeSubscriptionConfig(source);
              if (original && completeSubscriptionConfig(JSON.stringify(existing), true) === original) { mode = 'full'; }
            }
          }
        } catch (_) {
          // 旧配置缺失/损坏/类型不符：保持默认 nodes 模式，不影响订阅加载
        }
      }
      out.push({
        mode: mode,
        name: name,
        url: field(it, 'url'),
        tag: sanitizeTag(rawTag),
        config: cfg,
        interval: field(it, 'interval').length > 0 ? field(it, 'interval') : '24h',
        usedUpload: numField(it, 'usedUpload'),
        usedDownload: numField(it, 'usedDownload'),
        usedTotal: numField(it, 'usedTotal'),
        usedExpire: numField(it, 'usedExpire'),
        usageAt: numField(it, 'usageAt'),
        updatedAt: numField(it, 'updatedAt')
      });
    }
    if (renamedCfg) {
      try {
        saveSubscriptions(filesDir, out);
      } catch (e2) {
        // 写回失败：本次仍用安全名，避免覆盖状态文件
      }
    }
    return out;
  } catch (e) {
    // 解析失败时先把损坏文件留档：直接返回空数组会让界面在下次保存时用 [] 覆盖原文，
    // 用户的订阅列表就彻底消失了。
    try {
      fs.unlinkSync(path + '.corrupt');
    } catch (e2) {
      // 旧备份不存在
    }
    try {
      fs.renameSync(path, path + '.corrupt');
    } catch (e2) {
      // 重命名失败就保留原文件，至少不被覆盖
    }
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
  writeTextAtomic(filesDir + '/' + SUBS_FILE, JSON.stringify(root, null, 2));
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

  // 第二轮：找「主选择器」——真正直接承接订阅节点的那个组。
  //
  // 旧实现假设「把节点成员剔除后仍然存活的组就是主组」，这只在模板里带示例节点时成立。
  // 1.1.0 的默认模板已把示例节点删掉（nodeTags 为空），于是每个组都被判成「活着」，
  // mainTag 永远选不出来，最后兜底造出一个既没有 outbounds 也没有 providers 的空
  // selector[PROXY]，内核直接拒绝启动：
  //   start outbound/selector[PROXY]: missing outbound and provider tags
  // 新判据：候选必须是「叶子组」（成员里不含其它组），再按被引用次数排序——
  // 被其它分流组 / route.final / 规则 / DNS detour 引用最多的那个，就是用户选节点的入口
  // （默认模板里是 📦 sing-box，被 🧭/📬/📺/📠/GLOBAL/🚦 引用）。
  const deadTags: string[] = [];
  let mainTag: string = '';
  if (autoTag.length === 0) {
    const refCount: Record<string, number> = {};
    const bump: (tag: string) => void = (tag: string) => {
      if (tag.length === 0) {
        return;
      }
      refCount[tag] = (refCount[tag] === undefined ? 0 : refCount[tag]) + 1;
    };
    const routeObj: Record<string, Object> | undefined = cfg['route'] as Record<string, Object>;
    if (routeObj !== undefined) {
      const fin: Object | undefined = routeObj['final'];
      if (fin !== undefined && fin !== null) {
        bump(fin.toString());
      }
      const rules: Object[] = (routeObj['rules'] as Object[]) ?? [];
      for (let i = 0; i < rules.length; i++) {
        const ob: Object | undefined = (rules[i] as Record<string, Object>)['outbound'];
        if (ob !== undefined && ob !== null) {
          bump(ob.toString());
        }
      }
    }
    const dnsObj: Record<string, Object> | undefined = cfg['dns'] as Record<string, Object>;
    if (dnsObj !== undefined) {
      const servers: Object[] = (dnsObj['servers'] as Object[]) ?? [];
      for (let i = 0; i < servers.length; i++) {
        const dt: Object | undefined = (servers[i] as Record<string, Object>)['detour'];
        if (dt !== undefined && dt !== null) {
          bump(dt.toString());
        }
      }
    }
    // 组之间的引用权重更高：它们表达的正是「这个组用来出网」
    for (let i = 0; i < outbounds.length; i++) {
      const o: Record<string, Object> = outbounds[i];
      if (!isGroup(o)) {
        continue;
      }
      const ms: string[] = membersOf(o);
      for (let j = 0; j < ms.length; j++) {
        bump(ms[j]);
      }
    }
    const groupTags: string[] = [];
    for (let i = 0; i < outbounds.length; i++) {
      if (isGroup(outbounds[i])) {
        groupTags.push(field(outbounds[i], 'tag'));
      }
    }
    let bestScore: number = -1;
    for (let i = 0; i < outbounds.length; i++) {
      const o: Record<string, Object> = outbounds[i];
      if (!isGroup(o)) {
        continue;
      }
      const tag: string = field(o, 'tag');
      const ms: string[] = membersOf(o);
      let leaf: boolean = true;
      for (let j = 0; j < ms.length; j++) {
        if (groupTags.indexOf(ms[j]) >= 0) {
          leaf = false;
          break;
        }
      }
      if (!leaf) {
        continue;
      }
      const score: number = refCount[tag] === undefined ? 0 : refCount[tag];
      if (score > bestScore) {
        bestScore = score;
        mainTag = tag;
      }
    }
    // 把落选的纯节点组记为待删，避免它们变成空组
    for (let i = 0; i < pureGroupTags.length; i++) {
      if (pureGroupTags[i] !== mainTag) {
        deadTags.push(pureGroupTags[i]);
      }
    }
  }

  // 模板里连叶子组都没有（异常输入）：兜底造主选择器时必须挂上 provider，
  // 否则就是内核会拒绝的空 selector。
  const created: Record<string, Object>[] = [];
  if (mainTag.length === 0) {
    mainTag = 'PROXY';
    const g: Record<string, Object> = {};
    g['type'] = 'selector';
    g['tag'] = mainTag;
    g['outbounds'] = [] as string[];
    g['providers'] = [item.tag] as string[];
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

  // 最后一道闸：任何 selector/urltest 只要既没有成员、也没有 provider，内核就会拒绝启动。
  // 与其把坏配置写盘、让用户在 VPN 启动时看到内核报错，不如在这里就失败并给出可读原因。
  for (let i = 0; i < kept.length; i++) {
    const o: Record<string, Object> = kept[i];
    const ty: string = field(o, 'type');
    if (ty !== 'selector' && ty !== 'urltest') {
      continue;
    }
    const ms: string[] = membersOf(o);
    const pv: Object[] = (o['providers'] as Object[]) ?? [];
    if (ms.length === 0 && pv.length === 0) {
      throw new Error('订阅配置里的分组「' + field(o, 'tag') + '」没有任何节点或订阅来源');
    }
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
/** 更新间隔上限：超过一年没有意义，且超大值会让内核的 time.ParseDuration 溢出 */
const MAX_INTERVAL_HOURS: number = 24 * 365;

function normalizeInterval(raw: string): string {
  const t: string = raw.trim();
  if (t.length === 0) {
    return '24h';
  }
  const m: number = t.endsWith('h') ? parseInt(t.substring(0, t.length - 1)) : 0;
  // `NaN <= 0` 在 JS/ArkTS 里是 false，不是 true：旧写法 `if (m <= 0)` 拦不住
  // parseInt("abc") 得到的 NaN，最终返回字符串 "NaNh" 并写进内核配置的 interval 字段
  // （内核 time.ParseDuration("NaNh") 失败，整个 provider 加载不了）。
  // 必须显式用 isFinite 判断，同时给一个上限避免超长间隔。
  if (!Number.isFinite(m) || m <= 0) {
    return MIN_INTERVAL;
  }
  if (m > MAX_INTERVAL_HOURS) {
    return MAX_INTERVAL_HOURS.toString() + 'h';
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

/**
 * 从 /providers/proxies 的原始响应文本里解析某个订阅的用量。
 * 抽出来是为了两处复用：
 *   - 本地内核模式：主进程直接请求 9090 拿到文本后解析（fetchSubscriptionUsage）；
 *   - VPN 模式：主进程连不上 9090，读扩展落盘的 providers.json 解析。
 */
export function parseSubscriptionUsage(raw: string, tag: string): SubUsage | null {
  try {
    const root: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
    // 接口实际返回的顶层键是 proxies（与 /proxies 一致）；
    // 旧实现只读 providers，map 恒为空，订阅流量/到期永远显示不出来且不报错。
    let map: Record<string, Object> = {};
    const byProxies: Record<string, Object> | undefined = root['proxies'] as Record<string, Object>;
    const byProviders: Record<string, Object> | undefined = root['providers'] as Record<string, Object>;
    if (byProxies !== undefined && byProxies !== null) {
      map = byProxies;
    } else if (byProviders !== undefined && byProviders !== null) {
      map = byProviders;
    }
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
  }
}

/** 订阅流量/到期：Clash 兼容接口 /providers/proxies 里带 subscriptionInfo */
export async function fetchSubscriptionUsage(base: string, tag: string): Promise<SubUsage | null> {
  const client = http.createHttp();
  try {
    const resp = await client.request(base + '/providers/proxies', {
      method: http.RequestMethod.GET,
      connectTimeout: 5000,
      readTimeout: 5000,
      // 与下载订阅同理：不声明 STRING 时二进制响应会变成 ArrayBuffer
      expectDataType: http.HttpDataType.STRING
    });
    if (resp.responseCode !== 200) {
      return null;
    }
    return parseSubscriptionUsage(resp.result.toString(), tag);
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
  return filesDir + '/' + PROVIDER_DIR + '/' + sanitizeTag(item.tag) + '.nodes.json';
}

/** provider 标签同时用作文件名与内核标识：去掉路径分隔符等危险字符 */
export function sanitizeTag(name: string): string {
  let out: string = name.trim();
  const bad: string[] = ['/', '\\', ':', '*', '?', '"', '<', '>', '|', '\n', '\r', '\t'];
  for (let i = 0; i < bad.length; i++) {
    out = out.split(bad[i]).join('-');
  }
  out = out.split('..').join('.');
  if (out.length === 0) {
    out = 'sub';
  }
  if (out.length > 60) {
    out = out.substring(0, 60);
  }
  return out;
}

/**
 * 解析订阅响应头 subscription-userinfo（Clash 生态通用）：
 *   upload=123; download=456; total=1024; expire=1700000000
 * 值是字节数 / Unix 秒。字段缺失或没有该头时返回 null。
 */
export function parseSubscriptionUserinfo(raw: string): SubUsage | null {
  if (raw.length === 0) {
    return null;
  }
  let upload: number = 0;
  let download: number = 0;
  let total: number = 0;
  let expire: number = 0;
  let seen: boolean = false;
  const parts: string[] = raw.split(';');
  for (let i = 0; i < parts.length; i++) {
    const p: string = parts[i].trim();
    const eq: number = p.indexOf('=');
    if (eq <= 0) {
      continue;
    }
    const key: string = p.substring(0, eq).trim().toLowerCase();
    const val: number = Number(p.substring(eq + 1).trim());
    if (Number.isNaN(val)) {
      continue;
    }
    if (key === 'upload') {
      upload = val;
      seen = true;
    } else if (key === 'download') {
      download = val;
      seen = true;
    } else if (key === 'total') {
      total = val;
      seen = true;
    } else if (key === 'expire') {
      expire = val;
      seen = true;
    }
  }
  return seen ? { upload: upload, download: download, total: total, expire: expire } : null;
}

/** 从响应头里找 subscription-userinfo（大小写不敏感） */
function usageFromResponseHeader(header: Object): SubUsage | null {
  try {
    const hdr: Record<string, Object> = header as Record<string, Object>;
    const keys: string[] = Object.keys(hdr);
    for (let i = 0; i < keys.length; i++) {
      if (keys[i].toLowerCase() === 'subscription-userinfo') {
        return parseSubscriptionUserinfo(hdr[keys[i]].toString());
      }
    }
  } catch (e) {
    // 头字段缺失/不可读：没有用量信息也不影响订阅使用
  }
  return null;
}

/** 用 App 自己的网络下载订阅原文；UA 跟内核一致，机场会据此返回 sing-box 格式 */
export async function downloadSubscription(url: string): Promise<DownloadResult> {
  // 旧版订阅 URL 可能是 http://：明文链路上机场 token / 节点密码会被中间人直接读走。
  // 只放行 https，让历史订阅在自动更新时明确失败并提示用户改链接。
  if (!url.startsWith('https://')) {
    throw new Error('订阅地址必须是 https://（明文 http 会泄露订阅 token）');
  }
  const client = http.createHttp();
  try {
    const resp = await client.request(url, {
      method: http.RequestMethod.GET,
      connectTimeout: 15000,
      readTimeout: 30000,
      header: { 'User-Agent': 'sing-box 1.15.0' },
      // 机场可能返回 octet-stream：不声明 STRING 时 result 会是 ArrayBuffer，toString() 拿到 "[object ArrayBuffer]"
      expectDataType: http.HttpDataType.STRING
    });
    if (resp.responseCode !== 200) {
      throw new Error('HTTP ' + resp.responseCode);
    }
    const text: string = resp.result.toString();
    if (text.length === 0) {
      throw new Error('订阅内容为空');
    }
    if (text.length > 8 * 1024 * 1024) {
      throw new Error('订阅内容过大（超过 8 MB）');
    }
    // 机场/WAF/限流可能返回 HTTP 200 的 HTML（登录页/错误页）：直接写入 provider 会让
    // 内核 local provider 解析失败（下次启动内核直接起不来），界面却显示「已更新」。
    // 明显是网页就报错，保留旧 provider 文件不动。
    const head: string = text.trimStart().substring(0, 200).toLowerCase();
    if (head.startsWith('<!doctype') || head.startsWith('<html') || head.startsWith('<head') ||
      head.startsWith('<body') || head.startsWith('<!--')) {
      throw new Error('订阅返回的是网页（可能被劫持或需要登录），已保留旧节点');
    }
    // 订阅用量/到期：当前配置用的是 local provider，/providers/proxies 里不会有
    // subscriptionInfo，只能在下订阅时顺手记下响应头里的 subscription-userinfo。
    return { content: text, usage: usageFromResponseHeader(resp.header) };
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
  // 内核随时可能重载这个文件，TRUNC 覆盖期间读到半截会让 provider 解析失败
  writeTextAtomic(path, content);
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
      const parsedCfg: Object = JSON.parse(text) as Object;
      // 顶层必须是对象：机场回一份数组/字符串时下面取 ['outbounds'] 会抛 TypeError
      if (parsedCfg !== null && parsedCfg !== undefined && !Array.isArray(parsedCfg)) {
        const cfg: Record<string, Object> = parsedCfg as Record<string, Object>;
        const rawList: Object | undefined = cfg['outbounds'];
        // outbounds 必须是数组：字符串有 length，会被 for 循环按字符遍历；
        // 对象没有 length，循环直接不执行 —— 两种都得不到节点，直接跳过。
        const list: Object[] = (rawList !== undefined && rawList !== null && Array.isArray(rawList))
          ? rawList as Object[] : [];
        const nodes: Record<string, Object>[] = [];
        for (let i = 0; i < list.length; i++) {
          const item: Object = list[i];
          // 元素必须是对象：outbounds:[null] / [1] / ["x"] 在 ArkTS 里 `as` 不报错，
          // 但随后取 ['type'] 会抛 TypeError，把整条订阅更新打成「未知错误」。
          if (item === null || item === undefined || Array.isArray(item)) {
            continue;
          }
          const o: Record<string, Object> = item as Record<string, Object>;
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
      }
    } catch (e) {
      // 不是合法 JSON，继续按链接解析
    }
  }
  // base64 编码的节点列表
  if (text.indexOf('://') < 0) {
    try {
      // base64 列表经常会折行：先去掉换行/空白再解码，否则解码结果为乱码
      const compact: string = text.split('\n').join('').split('\r').join('').split(' ').join('');
      const decoded: string = util.TextDecoder.create('utf-8').decodeToString(
        new Uint8Array(buffer.from(compact, 'base64').buffer));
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
  if (line.startsWith('vless://')) {
    return parseVlessLink(line, n);
  }
  if (line.startsWith('trojan://')) {
    return parseTrojanLink(line, n);
  }
  if (line.startsWith('ss://')) {
    return parseShadowsocksLink(line, n);
  }
  return null;
}

/** 按 "host:port" 拆开，兼容 [IPv6]:port 与裸 IPv6（端口用默认值） */
function splitHostPort(hostPort: string, fallbackPort: number): string[] {
  let host: string = hostPort;
  let port: number = fallbackPort;
  if (hostPort.startsWith('[')) {
    const close: number = hostPort.indexOf(']');
    if (close > 1) {
      host = hostPort.substring(1, close);
      const tail: string = hostPort.substring(close + 1);
      if (tail.startsWith(':')) {
        const p: number = Number.parseInt(tail.substring(1), 10);
        if (!Number.isNaN(p) && p > 0) {
          port = p;
        }
      }
    }
  } else {
    // 裸 IPv6（未加方括号）：例如 2606:4700::1 —— 整串都是地址，端口用默认值。
    // 旧实现直接 lastIndexOf(':')，把末组当端口、host 截成 "2606:4700:"（虽然注释声称兼容）。
    let colons: number = 0;
    for (let i = 0; i < hostPort.length; i++) {
      if (hostPort.charAt(i) === ':') {
        colons++;
      }
    }
    if (colons >= 2) {
      return [hostPort, fallbackPort.toString()];
    }
    const colon: number = hostPort.lastIndexOf(':');
    if (colon > 0) {
      host = hostPort.substring(0, colon);
      const p: number = Number.parseInt(hostPort.substring(colon + 1), 10);
      if (!Number.isNaN(p) && p > 0) {
        port = p;
      }
    }
  }
  return [host, port.toString()];
}

function queryMap(query: string): Map<string, string> {
  const params: Map<string, string> = new Map<string, string>();
  const parts: string[] = query.split('&');
  for (let i = 0; i < parts.length; i++) {
    const part: string = parts[i];
    if (part.length === 0) {
      continue;
    }
    // 只按第一个 '=' 切：值里带 '=' 很常见（base64 的 pbk 末尾、path=/ws?ed=2048）。
    // 旧实现 parts[i].split('=') 得到 3 段就整条丢弃 → pbk/path 丢失，节点必连不通。
    const eq: number = part.indexOf('=');
    const key: string = eq < 0 ? part : part.substring(0, eq);
    if (key.length === 0) {
      continue;
    }
    let val: string = eq < 0 ? '' : part.substring(eq + 1);
    try {
      val = decodeURIComponent(val);
    } catch (e) {
      // 非法百分号编码：保留原值，不因一个参数拖垮整个链接
    }
    params.set(key, val);
  }
  return params;
}

function decodeBase64(text: string): string {
  try {
    return util.TextDecoder.create('utf-8').decodeToString(
      new Uint8Array(buffer.from(text, 'base64').buffer));
  } catch (e) {
    return '';
  }
}

function parseVlessLink(line: string, n: number): Record<string, Object> | null {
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
  const hp: string[] = splitHostPort(rest.substring(at + 1), 443);
  const server: string = hp[0];
  const port: number = Number(hp[1]);

  const params: Map<string, string> = queryMap(query);
  const o: Record<string, Object> = {};
  o['type'] = 'vless';
  o['tag'] = name;
  o['server'] = server;
  o['server_port'] = port;
  o['uuid'] = uuid;

  // VLESS flow（如 xtls-rprx-vision）：Reality+Vision 节点必需。旧实现丢弃 flow → 握手/协议校验失败。
  const flow: string = params.get('flow') ?? '';
  if (flow === 'xtls-rprx-vision') {
    o['flow'] = flow;
  }

  const security: string = params.get('security') ?? '';
  if (security === 'tls' || security === 'reality') {
    const tls: Record<string, Object> = {};
    tls['enabled'] = true;
    const sni: string = params.get('sni') ?? params.get('host') ?? '';
    if (sni.length > 0) {
      tls['server_name'] = sni;
    }
    // 自签证书节点：insecure / allowInsecure / skip-cert-verify → tls.insecure。
    // 旧实现从不读这些参数，自签节点报 x509 错误连不上。
    // 三个参数可能同时存在且某个是空串（如 insecure=&allowInsecure=1）：?? 只在 nullish 时回退，
    // 空串会短路 → 取第一个非空值
    let insecureRaw: string = params.get('insecure') ?? '';
    if (insecureRaw.length === 0) {
      insecureRaw = params.get('allowInsecure') ?? '';
    }
    if (insecureRaw.length === 0) {
      insecureRaw = params.get('skip-cert-verify') ?? '';
    }
    insecureRaw = insecureRaw.toLowerCase();
    if (insecureRaw === '1' || insecureRaw === 'true') {
      tls['insecure'] = true;
    }
    const fp: string = params.get('fp') ?? '';
    if (fp.length > 0) {
      const utls: Record<string, Object> = {};
      utls['enabled'] = true;
      utls['fingerprint'] = fp;
      tls['utls'] = utls;
    }
    if (security === 'reality') {
      // reality 必须带服务端公钥；旧实现只当普通 TLS 处理，握手必然被拒
      const pbk: string = params.get('pbk') ?? '';
      const sid: string = params.get('sid') ?? '';
      if (pbk.length > 0) {
        const reality: Record<string, Object> = {};
        reality['enabled'] = true;
        reality['public_key'] = pbk;
        if (sid.length > 0) {
          reality['short_id'] = sid;
        }
        tls['reality'] = reality;
      }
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

/** trojan://password@host:port?sni=&allowInsecure=&type=ws&path=&host=#name */
function parseTrojanLink(line: string, n: number): Record<string, Object> | null {
  const body: string = line.substring('trojan://'.length);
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
  const password: string = decodeURIComponent(rest.substring(0, at));
  if (password.length === 0) {
    return null;
  }
  const hp: string[] = splitHostPort(rest.substring(at + 1), 443);
  if (hp[0].length === 0) {
    return null;
  }
  const params: Map<string, string> = queryMap(query);
  const o: Record<string, Object> = {};
  o['type'] = 'trojan';
  o['tag'] = name;
  o['server'] = hp[0];
  o['server_port'] = Number(hp[1]);
  o['password'] = password;

  const sni: string = params.get('sni') ?? params.get('peer') ?? params.get('host') ?? '';
  const tls: Record<string, Object> = {};
  tls['enabled'] = true;
  if (sni.length > 0) {
    tls['server_name'] = sni;
  }
  let allowInsecure: string = params.get('allowInsecure') ?? '';
  if (allowInsecure.length === 0) {
    allowInsecure = params.get('allow_insecure') ?? '';
  }
  if (allowInsecure.length === 0) {
    allowInsecure = params.get('insecure') ?? '';
  }
  if (allowInsecure.length === 0) {
    allowInsecure = params.get('skip-cert-verify') ?? '';
  }
  if (allowInsecure === '1' || allowInsecure === 'true') {
    tls['insecure'] = true;
  }
  o['tls'] = tls;

  const netType: string = params.get('type') ?? 'tcp';
  if (netType === 'ws') {
    const transport: Record<string, Object> = {};
    transport['type'] = 'ws';
    transport['path'] = params.get('path') ?? '/';
    const hostHeader: string = params.get('host') ?? '';
    if (hostHeader.length > 0) {
      const headers: Record<string, Object> = {};
      headers['Host'] = hostHeader;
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

/**
 * ss:// 的三种常见形态：
 *   SIP002：ss://base64(method:password)@host:port?plugin=...#name
 *   明文：  ss://method:password@host:port#name（百分号编码）
 *   旧版：  ss://base64(method:password@host:port)#name
 */
function parseShadowsocksLink(line: string, n: number): Record<string, Object> | null {
  const body: string = line.substring('ss://'.length);
  const hashAt: number = body.indexOf('#');
  const name: string = hashAt >= 0 ? decodeURIComponent(body.substring(hashAt + 1)) : ('节点' + n);
  let rest: string = hashAt >= 0 ? body.substring(0, hashAt) : body;
  const qAt: number = rest.indexOf('?');
  if (qAt >= 0) {
    // plugin 暂不支持：带 obfs/v2ray-plugin 的节点仍按普通 ss 解析，连不通好过静默丢弃
    rest = rest.substring(0, qAt);
  }
  let method: string = '';
  let password: string = '';
  let hostPort: string = '';
  const at: number = rest.lastIndexOf('@');
  if (at >= 0) {
    const rawInfo: string = rest.substring(0, at);
    let userinfo: string = decodeBase64(rawInfo);
    if (userinfo.indexOf(':') <= 0) {
      userinfo = decodeURIComponent(rawInfo);
    }
    const sep: number = userinfo.indexOf(':');
    if (sep <= 0) {
      return null;
    }
    method = userinfo.substring(0, sep);
    password = userinfo.substring(sep + 1);
    hostPort = rest.substring(at + 1);
  } else {
    const decoded: string = decodeBase64(rest);
    const sep: number = decoded.indexOf(':');
    const at2: number = decoded.lastIndexOf('@');
    if (sep <= 0 || at2 <= sep) {
      return null;
    }
    method = decoded.substring(0, sep);
    password = decoded.substring(sep + 1, at2);
    hostPort = decoded.substring(at2 + 1);
  }
  if (method.length === 0 || hostPort.length === 0) {
    return null;
  }
  const hp: string[] = splitHostPort(hostPort, 8388);
  if (hp[0].length === 0) {
    return null;
  }
  const o: Record<string, Object> = {};
  o['type'] = 'shadowsocks';
  o['tag'] = name;
  o['server'] = hp[0];
  o['server_port'] = Number(hp[1]);
  o['method'] = method;
  o['password'] = password;
  return o;
}

/** 把订阅节点展开成静态配置（官方内核用，不含 providers） */
export function buildStaticSubscriptionConfig(templateText: string, nodes: Record<string, Object>[]): string {
  const cfg: Record<string, Object> = JSON.parse(templateText) as Record<string, Object>;
  const rewritten: Record<string, Object>[] = [];
  const src: Record<string, Object>[] = (cfg['outbounds'] as Record<string, Object>[]) ?? [];
  // 自动测速组：优先 urltest，其次名字带「自动」的组；模板里都没有就自己建一个。
  // 旧实现写死了 '🟢 自动-测速'，换成自定义模板时会把成员指向不存在的组。
  let autoTag: string = '';
  for (let i = 0; i < src.length; i++) {
    if ((src[i]['type'] ?? '').toString() === 'urltest') {
      autoTag = (src[i]['tag'] ?? '').toString();
      break;
    }
  }
  if (autoTag.length === 0) {
    for (let i = 0; i < src.length; i++) {
      const tg: string = (src[i]['tag'] ?? '').toString();
      const tp: string = (src[i]['type'] ?? '').toString();
      if (tg.indexOf('自动') >= 0 && tp !== 'direct' && tp !== 'block') {
        autoTag = tg;
        break;
      }
    }
  }
  let autoCreated: boolean = false;
  if (autoTag.length === 0) {
    autoTag = '🟢 自动-测速';
    autoCreated = true;
  }
  // 模板里会保留下来的 outbound tag（组 / DIRECT / block / 自动测速组）要先占位：
  // 订阅节点若恰好同名（比如 "DIRECT"、"GLOBAL" 或某个组名），只做节点之间的去重会让它
  // 与模板里的 tag 撞车 → duplicate outbound tag → 整份配置启动失败。
  const used: string[] = [];
  for (let i = 0; i < src.length; i++) {
    const tp: string = (src[i]['type'] ?? '').toString();
    const tg: string = (src[i]['tag'] ?? '').toString();
    if ((tp === 'selector' || tp === 'urltest' || tp === 'direct' || tp === 'block') && tg.length > 0) {
      used.push(tg);
    }
  }
  if (used.indexOf(autoTag) < 0) {
    used.push(autoTag);
  }
  const tags: string[] = [];
  for (let i = 0; i < nodes.length; i++) {
    // 订阅里同名节点极常见（多协议都叫 HK-01）：tag 重复会让 sing-box
    // 在配置校验阶段直接报 duplicate outbound tag，整份订阅都起不来
    let tag: string = nodes[i]['tag'].toString();
    if (tag.length === 0) {
      tag = '节点' + (i + 1);
    }
    let candidate: string = tag;
    let suffix: number = 2;
    while (used.indexOf(candidate) >= 0) {
      candidate = tag + ' #' + suffix;
      suffix++;
    }
    used.push(candidate);
    nodes[i]['tag'] = candidate;
    tags.push(candidate);
  }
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
  if (autoCreated) {
    const g: Record<string, Object> = {};
    g['type'] = 'urltest';
    g['tag'] = autoTag;
    g['outbounds'] = tags as Object[];
    g['interval'] = '10m0s';
    g['tolerance'] = 50;
    rewritten.push(g);
  }
  for (let i = 0; i < nodes.length; i++) {
    rewritten.push(nodes[i]);
  }
  cfg['outbounds'] = rewritten as Object[];
  // 官方内核不认识 providers 字段（哪怕是空数组）：结构化重建对象删掉，
  // 比正则可靠（旧正则遇到嵌套数组会漏删或删坏 JSON）。
  const clean: Record<string, Object> = {};
  const keys: string[] = Object.keys(cfg);
  for (let i = 0; i < keys.length; i++) {
    if (keys[i] !== 'providers') {
      clean[keys[i]] = cfg[keys[i]];
    }
  }
  return JSON.stringify(clean, null, 2);
}
/** 完整配置必须整份保留；提取节点会丢失 endpoints、DNS 和引用它们的路由。 */
export function completeSubscriptionConfig(content: string, explicit: boolean = false): string {
  if (!content.trim().startsWith('{')) { return ''; }
  // 顶层必须是对象。startsWith('{') 只保证首字符是 '{'，
  // 但 JSON.parse 仍可能抛（截断/尾部多余逗号），也可能返回非对象。
  let parsed: Object;
  try {
    parsed = JSON.parse(content) as Object;
  } catch (e) {
    throw new Error('完整配置不是合法 JSON：' + (e as Error).message);
  }
  if (parsed === null || parsed === undefined || Array.isArray(parsed)) {
    throw new Error('完整配置顶层必须是 JSON 对象');
  }
  const config: Record<string, Object> = parsed as Record<string, Object>;
  const complete: boolean = config['endpoints'] !== undefined || config['inbounds'] !== undefined ||
    config['route'] !== undefined || config['dns'] !== undefined;
  if (!explicit && !complete) { return ''; }
  if (config['endpoints'] !== undefined && !Array.isArray(config['endpoints'])) { throw new Error('endpoints 必须是数组'); }
  if (config['outbounds'] !== undefined && !Array.isArray(config['outbounds'])) { throw new Error('outbounds 必须是数组'); }
  const endpoints: Object[] = (config['endpoints'] as Object[]) ?? [];
  const outbounds: Object[] = (config['outbounds'] as Object[]) ?? [];
  if (endpoints.length + outbounds.length === 0) { throw new Error('完整配置没有端点或出站'); }
  return JSON.stringify(config, null, 2);
}

/** One renderer for add/update/rebuild. Validate before replacing saved sources. */
export function renderSubscriptionConfig(template: string, directory: string, item: SubItem, content: string, official: boolean): string {
  if (item.mode === 'full') {
    const text: string = completeSubscriptionConfig(content, true);
    if (!text) { throw new Error('完整配置订阅需要包含端点或出站的 sing-box JSON；内容已变为节点订阅，请明确切换订阅模式'); }
    return text;
  }
  if (official) {
    const nodes = parseNodeLinks(content);
    if (nodes.length === 0) { throw new Error('官方内核只支持可解析的节点订阅；完整 sing-box JSON 请选择完整配置模式'); }
    return buildStaticSubscriptionConfig(template, nodes);
  }
  return buildSubscriptionConfig(template, directory, item);
}
