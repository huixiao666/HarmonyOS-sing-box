import { http } from '@kit.NetworkKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util, buffer } from '@kit.ArkTS';
import { writeAllText } from './AsyncControl';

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
  /** 以下为可选存在标记：仅响应头快照使用，区分「字段缺失」与「字段值就是 0」 */
  hasUpload?: boolean;
  hasDownload?: boolean;
  hasTotal?: boolean;
  hasExpire?: boolean;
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

function jsonObject(value: Object | undefined): Record<string, Object> | undefined {
  if (value === undefined || value === null || typeof value !== 'object' || Array.isArray(value)) {
    return undefined;
  }
  return value as Record<string, Object>;
}

function objectField(value: Object | undefined, label: string): Record<string, Object> | undefined {
  if (value === undefined) {
    return undefined;
  }
  const obj: Record<string, Object> | undefined = jsonObject(value);
  if (obj === undefined) {
    throw new Error(label + ' 必须是 JSON 对象');
  }
  return obj;
}

function arrayField(parent: Record<string, Object>, key: string, label: string): Object[] {
  const raw: Object | undefined = parent[key];
  if (raw === undefined) {
    return [];
  }
  if (raw === null || !Array.isArray(raw)) {
    throw new Error(label + ' 必须是数组');
  }
  return raw as Object[];
}

function objectItems(items: Object[], label: string): Record<string, Object>[] {
  const out: Record<string, Object>[] = [];
  for (let i = 0; i < items.length; i++) {
    const obj: Record<string, Object> | undefined = jsonObject(items[i]);
    if (obj === undefined) {
      throw new Error(label + '[' + i + '] 必须是 JSON 对象');
    }
    out.push(obj);
  }
  return out;
}

function checkStringField(obj: Record<string, Object>, key: string, label: string): void {
  const v: Object | undefined = obj[key];
  if (v !== undefined && typeof v !== 'string') {
    throw new Error(label + ' 必须是字符串');
  }
}

function numField(obj: Record<string, Object>, key: string): number {
  const n: number = Number(field(obj, key));
  return Number.isFinite(n) && n >= 0 ? n : 0;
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
    // 短写保护：订阅原文/派生配置只写出一部分时，内核 provider 解析会直接失败。
    writeAllText(file.fd, text);
  } finally {
    fs.closeSync(file);
  }
}

let atomicWriteSeq: number = 0;

/** 先写临时文件再 rename：进程被杀时不会留下半截 JSON（订阅列表/provider 原文）。 */
function writeTextAtomic(path: string, text: string): void {
  atomicWriteSeq++;
  // 唯一临时名：避免并发保存共用同一个 .tmp 互相截断。
  const tmp: string = path + '.tmp.' + Date.now().toString() + '.' + atomicWriteSeq.toString();
  const file = fs.openSync(tmp, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  let writeErr: Error | null = null;
  try {
    // 短写保护：订阅账本/原文/节点文件被截断时，rename 后的读侧只会拿到半截 JSON。
    writeAllText(file.fd, text);
  } catch (e) {
    writeErr = e as Error;
  } finally {
    fs.closeSync(file);
  }
  if (writeErr !== null) {
    // 写失败：清理半截临时文件，目标文件保持原样。
    try {
      fs.unlinkSync(tmp);
    } catch (e2) {
      // 临时文件可能尚未创建成功
    }
    throw writeErr as Error;
  }
  try {
    fs.renameSync(tmp, path);
    return;
  } catch (e) {
    // 个别文件系统不允许 rename 覆盖：退回「先备份旧文件、新文件再就位」。
    // 旧实现先 unlink 旧文件再 rename，一旦第二次 rename 失败旧数据永久丢失；
    // 这里任一步失败都会把备份恢复回原路径，且不删除备份（若恢复也失败）。
  }
  const backup: string = path + '.bak.' + Date.now().toString() + '.' + atomicWriteSeq.toString();
  let backedUp: boolean = false;
  try {
    fs.renameSync(path, backup);
    backedUp = true;
  } catch (e) {
    // 目标不存在：没有旧文件需要备份
  }
  try {
    fs.renameSync(tmp, path);
  } catch (e) {
    if (backedUp) {
      try {
        fs.renameSync(backup, path);
      } catch (e2) {
        // 恢复失败：旧内容仍完整保存在 backup，不在异常路径上删除它
      }
    }
    try {
      fs.unlinkSync(tmp);
    } catch (e3) {
      // 临时文件可能已被移动
    }
    const err: Error = e as Error;
    throw err;
  }
  if (backedUp) {
    try {
      fs.unlinkSync(backup);
    } catch (e) {
      // 新文件已就位，备份清理失败不影响结果
    }
  }
}

const CONFIG_FILE_MAX: number = 80;
const CONFIG_FILE_EXT: string = '.json';
const CONFIG_HASH_SUFFIX_LEN: number = 9; // '~' + 8 位小写 hex
/** 追加哈希后缀后仍不超过 80：80 - 5(.json) - 9(~hash) = 66 */
const CONFIG_BODY_LIMIT: number = CONFIG_FILE_MAX - CONFIG_FILE_EXT.length - CONFIG_HASH_SUFFIX_LEN;

/** 截断文件名正文时不要切开 UTF-16 代理对，否则 provider/配置名会带孤立代理项。 */
function configFilePrefix(text: string, maxUnits: number): string {
  if (text.length <= maxUnits) {
    return text;
  }
  let end: number = maxUnits;
  const last: number = text.charCodeAt(end - 1);
  if (last >= 0xd800 && last <= 0xdbff) {
    end -= 1;
  }
  return text.substring(0, end);
}

/**
 * 配置文件名必须是扁平的 .json。
 * 旧版订阅名直接拼成 <name>.json，含 / 或 .. 时会写到子目录甚至沙箱外；
 * 订阅记录里的 config 字段又会被直接拿来 writeTo / unlink，必须在读入时兜底。
 *
 * 规范形：正文 ≤66 code units，必要时追加 '~' + 8 位 hex，总长始终 ≤80。
 * 初版截到 76 + '.json' 再追加 9 字符哈希得到 90 字符，下一次 loadSubscriptions
 * 会再次截断并重算哈希，config 文件名漂移、原配置成为孤儿；现在任何输出都保证
 * 二次调用原样返回（幂等）。
 */
function sanitizeConfigFile(raw: string): string {
  let out: string = raw.trim();
  const slash: number = Math.max(out.lastIndexOf('/'), out.lastIndexOf('\\'));
  if (slash >= 0) {
    out = out.substring(slash + 1);
  }
  const original: string = out;
  // 连续点要折叠到稳定：一次 split('..') 处理不了 '...' / '....'，下一轮还会变化。
  while (out.indexOf('..') >= 0) {
    out = out.split('..').join('.');
  }
  const bad: string[] = [':', '*', '?', '"', '<', '>', '|', '\n', '\r', '\t'];
  for (let i = 0; i < bad.length; i++) {
    out = out.split(bad[i]).join('-');
  }
  if (!out.endsWith(CONFIG_FILE_EXT)) {
    out = out + CONFIG_FILE_EXT;
  }
  // 发生替换（如 a/b → a-b）时也要加哈希，避免与字面名 a-b.json 相撞。
  let mutated: boolean = out !== original && out !== original + CONFIG_FILE_EXT;
  if (out.length <= 5) {
    out = 'sub.json';
  }
  if (out.length > CONFIG_FILE_MAX) {
    mutated = true;
  }
  if (mutated) {
    const stem: string = configFilePrefix(out.substring(0, out.length - CONFIG_FILE_EXT.length), CONFIG_BODY_LIMIT);
    out = stem + '~' + tagHash(original) + CONFIG_FILE_EXT;
  }
  return out;
}

/**
 * 运行时状态文件名（与 Index.isReservedConfigName 同一套）：订阅的 config 不能用它们。
 * listConfigs 会过滤这些文件，但旧账本里的 config 可能已经存成了保留名。
 */
const RESERVED_CONFIG_BASES: string[] = ['traffic', 'vpn-config', 'kernel-config', 'dashboard',
  'subscriptions', 'vpn-active', 'ui-settings', 'tailscale-terminal', 'proxies', 'vpn-state', 'delay-req', 'delay-res',
  'warp-masque-identity', 'log-level', 'providers', 'action-req', 'action-res', 'recovery',
  'vpn-desired', 'restart-budget-ui', 'restart-budget-ext', 'restart-budget-watchdog',
  'kernel', 'clash-config', 'clash-secret', 'vpn-restarts'];

function isReservedConfigBase(fileName: string): boolean {
  const lower: string = fileName.toLowerCase();
  const base: string = lower.endsWith('.json') ? lower.substring(0, lower.length - 5) : lower;
  return RESERVED_CONFIG_BASES.indexOf(base) >= 0;
}

function asRecords(arr: Object[]): Record<string, Object>[] {
  const out: Record<string, Object>[] = [];
  for (let i = 0; i < arr.length; i++) {
    const r: Record<string, Object> | undefined = jsonObject(arr[i]);
    if (r !== undefined) {
      out.push(r);
    }
  }
  return out;
}

function membersOf(obj: Record<string, Object>): string[] {
  const out: string[] = [];
  const rawValue: Object | undefined = obj['outbounds'];
  if (rawValue === undefined || rawValue === null || !Array.isArray(rawValue)) {
    return out;
  }
  const raw: Object[] = rawValue as Object[];
  for (let i = 0; i < raw.length; i++) {
    const v: Object | undefined = raw[i];
    if (v !== undefined && v !== null) {
      out.push(v.toString());
    }
  }
  return out;
}

function parseConfigTemplate(templateText: string): Record<string, Object> {
  let parsed: Object;
  try {
    parsed = JSON.parse(templateText) as Object;
  } catch (e) {
    throw new Error('订阅配置模板不是合法 JSON：' + (e as Error).message);
  }
  const cfg: Record<string, Object> | undefined = jsonObject(parsed);
  if (cfg === undefined) {
    throw new Error('订阅配置模板顶层必须是 JSON 对象');
  }
  return cfg;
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
    const root: Record<string, Object> | undefined = jsonObject(JSON.parse(raw) as Object);
    if (root === undefined) {
      throw new Error('订阅账本顶层必须是 JSON 对象');
    }
    const rawItems: Object | undefined = root['items'];
    if (rawItems === undefined || rawItems === null || !Array.isArray(rawItems)) {
      throw new Error('订阅账本 items 必须是数组');
    }
    const items: Object[] = rawItems as Object[];
    const out: SubItem[] = [];
    const usedConfigs: string[] = [];
    const usedTags: string[] = [];
    let renamedCfg: boolean = false;
    let droppedItems: boolean = false;
    for (let i = 0; i < items.length; i++) {
      const it: Record<string, Object> | undefined = jsonObject(items[i]);
      if (it === undefined) {
        droppedItems = true;
        continue;
      }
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
        // 新名字也必须经过同一套规范化和 80 字符上限：直接拼 'sub-' 可能得到 84 字符，
        // 下次加载又被截断重算哈希，账本里保存的 config 与实际使用的文件名就会分叉。
        let alt: string = sanitizeConfigFile('sub-' + cfg);
        let seq: number = 2;
        while (usedConfigs.indexOf(alt) >= 0 || alt === cfg) {
          alt = sanitizeConfigFile('sub-' + seq.toString() + '-' + cfg);
          seq++;
        }
        cfg = alt;
        renamedCfg = true;
      }
      // 两条订阅共用同一个 config 文件名（旧账本脏数据）：后写者会覆盖先写者的配置，
      // 删掉其中一条还会把另一条的配置文件一起删掉。加载时给后出现的条目改名并写回。
      if (usedConfigs.indexOf(cfg) >= 0) {
        let alt: string = sanitizeConfigFile('sub-' + cfg);
        let seq: number = 2;
        while (usedConfigs.indexOf(alt) >= 0 || alt === cfg) {
          alt = sanitizeConfigFile('sub-' + seq.toString() + '-' + cfg);
          seq++;
        }
        cfg = alt;
        renamedCfg = true;
      }
      usedConfigs.push(cfg);
      // 两条订阅共用同一个 tag 时会共用同一个 providers/<tag>.nodes.json：
      // 更新任一条都会覆盖另一条实际使用的节点文件，删除时还会被当成共享文件保留。
      // 加载时给后出现的重复 tag 换一个安全且唯一的新 tag，并写回账本。
      let tag: string = sanitizeTag(rawTag);
      if (usedTags.indexOf(tag) >= 0) {
        let altTag: string = sanitizeTag('sub-' + tag);
        let tagSeq: number = 2;
        while (usedTags.indexOf(altTag) >= 0 || altTag === tag) {
          altTag = sanitizeTag('sub-' + tagSeq.toString() + '-' + tag);
          tagSeq++;
        }
        tag = altTag;
        renamedCfg = true;
      }
      usedTags.push(tag);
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
      const rawUrl: string = field(it, 'url').trim();
      out.push({
        mode: mode,
        name: name,
        url: rawUrl,
        tag: tag,
        config: cfg,
        interval: normalizeInterval(field(it, 'interval').length > 0 ? field(it, 'interval') : '24h'),
        usedUpload: numField(it, 'usedUpload'),
        usedDownload: numField(it, 'usedDownload'),
        usedTotal: numField(it, 'usedTotal'),
        usedExpire: numField(it, 'usedExpire'),
        usageAt: numField(it, 'usageAt'),
        updatedAt: numField(it, 'updatedAt')
      });
    }
    if (renamedCfg || droppedItems) {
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

/** selector/urltest 的 default 必须属于自身候选节点或 providers；返回空串表示合法。 */
function invalidGroupDefault(o: Record<string, Object>): string {
  const ty: string = field(o, 'type');
  if (ty !== 'selector' && ty !== 'urltest') {
    return '';
  }
  const def: string = field(o, 'default');
  if (def.length === 0) {
    return '';
  }
  const ms: string[] = membersOf(o);
  if (ms.indexOf(def) >= 0) {
    return '';
  }
  const pv: Object[] = arrayField(o, 'providers', '订阅配置里的分组「' + field(o, 'tag') + '」providers');
  const slash: number = def.indexOf('/');
  if (slash > 0) {
    const prefix: string = def.substring(0, slash);
    for (let j = 0; j < pv.length; j++) {
      if (pv[j].toString() === prefix) {
        return '';
      }
    }
  }
  return '订阅配置里的分组「' + field(o, 'tag') + '」默认出站「' + def +
    '」不在其候选节点或订阅来源中';
}

/** 检测旧版生成器遗留的非法分组 default；返回首个问题，空串表示合法。 */
export function firstInvalidGroupDefault(configText: string): string {
  const cfg: Record<string, Object> = parseConfigTemplate(configText);
  const groups: Record<string, Object>[] = asRecords(arrayField(cfg, 'outbounds', '配置的 outbounds'));
  for (let i = 0; i < groups.length; i++) {
    const problem: string = invalidGroupDefault(groups[i]);
    if (problem.length > 0) {
      return problem;
    }
  }
  return '';
}

/**
 * 用模板配置生成一份「订阅配置」：
 * - 加 providers（remote），带自动更新与健康检查；
 * - 把原来「只由节点组成」的选择器/测速组换成 provider 驱动；
 * - 其余分流组、DNS、规则原样保留（规则只引用组名，不引用节点名，所以不用改）。
 */
export function buildSubscriptionConfig(templateText: string, filesDir: string, item: SubItem): string {
  const cfg: Record<string, Object> = parseConfigTemplate(templateText);
  const outbounds: Record<string, Object>[] = asRecords(arrayField(cfg, 'outbounds', '订阅配置模板的 outbounds'));
  const routeObj: Record<string, Object> | undefined = objectField(cfg['route'], '订阅配置模板的 route');
  const rules: Record<string, Object>[] = routeObj === undefined ? [] :
    objectItems(arrayField(routeObj, 'rules', '订阅配置模板的 route.rules'), '订阅配置模板的 route.rules');
  if (routeObj !== undefined) {
    checkStringField(routeObj, 'final', '订阅配置模板的 route.final');
    for (let i = 0; i < rules.length; i++) {
      checkStringField(rules[i], 'outbound', '订阅配置模板的 route.rules[' + i + '].outbound');
    }
  }
  const dnsObj: Record<string, Object> | undefined = objectField(cfg['dns'], '订阅配置模板的 dns');
  const dnsServers: Record<string, Object>[] = dnsObj === undefined ? [] :
    objectItems(arrayField(dnsObj, 'servers', '订阅配置模板的 dns.servers'), '订阅配置模板的 dns.servers');
  if (dnsObj !== undefined) {
    for (let i = 0; i < dnsServers.length; i++) {
      checkStringField(dnsServers[i], 'detour', '订阅配置模板的 dns.servers[' + i + '].detour');
    }
  }
  const clients: Record<string, Object>[] = objectItems(
    arrayField(cfg, 'http_clients', '订阅配置模板的 http_clients'), '订阅配置模板的 http_clients');
  for (let i = 0; i < clients.length; i++) {
    checkStringField(clients[i], 'detour', '订阅配置模板的 http_clients[' + i + '].detour');
  }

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
    if (routeObj !== undefined) {
      const fin: Object | undefined = routeObj['final'];
      if (fin !== undefined && fin !== null) {
        bump(fin.toString());
      }
      for (let i = 0; i < rules.length; i++) {
        const ob: Object | undefined = rules[i]['outbound'];
        if (ob !== undefined && ob !== null) {
          bump(ob.toString());
        }
      }
    }
    if (dnsObj !== undefined) {
      for (let i = 0; i < dnsServers.length; i++) {
        const dt: Object | undefined = dnsServers[i]['detour'];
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
  // r20 修复：兜底名不再硬编码 'PROXY'。若模板里恰好已有名为 PROXY 的分组（或已有自动测速组之外的
  // 同名出站），旧实现会产出两个 tag=PROXY 的 selector → duplicate outbound tag，整份配置被内核拒绝。
  // 现在从 'PROXY' 起顺延找一个模板里不存在的名字（PROXY 2 / PROXY 3 …）。
  const created: Record<string, Object>[] = [];
  if (mainTag.length === 0) {
    const takenTags: string[] = [];
    for (let i = 0; i < outbounds.length; i++) {
      const t: string = field(outbounds[i], 'tag');
      if (t.length > 0) {
        takenTags.push(t);
      }
    }
    let fallbackTag: string = 'PROXY';
    let fallbackSeq: number = 2;
    while (takenTags.indexOf(fallbackTag) >= 0) {
      fallbackTag = 'PROXY ' + fallbackSeq.toString();
      fallbackSeq++;
    }
    mainTag = fallbackTag;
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
        if (autoTag.length > 0) {
          const g: Record<string, Object> = copyWithout(o, ['outbounds']);
          // 主选择器保留「自动选择」，节点由它间接来自 provider
          g['outbounds'] = [autoTag] as string[];
          const def: string = field(o, 'default');
          if (def.length > 0 && def !== autoTag && isNodeTag(def)) {
            g['default'] = autoTag;
          } else if (def.length > 0 && (droppedPure.indexOf(def) >= 0 || deadTags.indexOf(def) >= 0)) {
            g['default'] = autoTag;
          }
          kept.push(g);
        } else {
          // 没有自动组可复用：provider 直接挂在主选择器上。原 default 指向
          // 模板里的 DIRECT/示例节点，替换成员后不再是本组的合法候选；必须删除，
          // 否则内核启动报 default outbound not found: DIRECT。
          const g: Record<string, Object> = copyWithout(o, ['outbounds', 'default']);
          g['outbounds'] = [] as string[];
          g['providers'] = [item.tag] as string[];
          kept.push(g);
        }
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

  if (routeObj !== undefined) {
    fixRef(routeObj, 'final');
    for (let i = 0; i < rules.length; i++) {
      fixRef(rules[i], 'outbound');
    }
  }
  if (dnsObj !== undefined) {
    for (let i = 0; i < dnsServers.length; i++) {
      fixRef(dnsServers[i], 'detour');
    }
  }
  for (let i = 0; i < clients.length; i++) {
    fixRef(clients[i], 'detour');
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
    const pv: Object[] = arrayField(o, 'providers', '订阅配置里的分组「' + field(o, 'tag') + '」providers');
    if (ms.length === 0 && pv.length === 0) {
      throw new Error('订阅配置里的分组「' + field(o, 'tag') + '」没有任何节点或订阅来源');
    }
    const problem: string = invalidGroupDefault(o);
    if (problem.length > 0) {
      throw new Error(problem);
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

/**
 * 规整订阅自动更新间隔：只接受 `<纯十进制整数>h`（h 大小写不敏感）。
 * 空值或 "24hh"/"1.5h"/"0x10h"/"24abc" 等脏值回退默认 24h；
 * 0h 抬到最小 1h，超过上限钳到 MAX_INTERVAL_HOURS（一年）。
 * 旧实现用 parseInt 宽容解析；且 Index.ets 另有一套 parseInt 逻辑，两处口径不一致。
 * 现在导出并由 autoUpdateDueSubs 复用，保证账本、界面与到期判断一致。
 */
export function normalizeInterval(raw: string): string {
  const t: string = raw.trim();
  if (t.length === 0) {
    return '24h';
  }
  const lower: string = t.toLowerCase();
  if (!lower.endsWith('h')) {
    return '24h';
  }
  const num: string = lower.substring(0, lower.length - 1);
  if (num.length === 0) {
    return '24h';
  }
  for (let i = 0; i < num.length; i++) {
    const c: number = num.charCodeAt(i);
    if (c < 0x30 || c > 0x39) {
      return '24h';
    }
  }
  const m: number = Number.parseInt(num, 10);
  // 位数极多（如 310 个 9）的纯数字串 parseInt 得到 Infinity：旧逻辑 !isFinite 命中后返回最小间隔 1h，
  // 与注释「超大钳到一年」相反，自动更新会变成每小时请求一次。只有 NaN 才算「非数字」回退默认。
  if (Number.isNaN(m)) {
    return '24h';
  }
  if (!Number.isFinite(m) || m > MAX_INTERVAL_HOURS) {
    return MAX_INTERVAL_HOURS.toString() + 'h';
  }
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

/**
 * 从 /providers/proxies 的原始响应文本里解析某个订阅的用量。
 * 抽出来是为了两处复用：
 *   - 本地内核模式：主进程直接请求 9090 拿到文本后解析（fetchSubscriptionUsage）；
 *   - VPN 模式：主进程连不上 9090，读扩展落盘的 providers.json 解析。
 */
export function parseSubscriptionUsage(raw: string, tag: string): SubUsage | null {
  try {
    const root: Record<string, Object> | undefined = jsonObject(JSON.parse(raw) as Object);
    if (root === undefined) {
      return null;
    }
    // 接口实际返回的顶层键是 proxies（与 /proxies 一致）；
    // 旧实现只读 providers，map 恒为空，订阅流量/到期永远显示不出来且不报错。
    const byProxies: Record<string, Object> | undefined = jsonObject(root['proxies']);
    const byProviders: Record<string, Object> | undefined = jsonObject(root['providers']);
    const map: Record<string, Object> | undefined = byProxies !== undefined ? byProxies : byProviders;
    if (map === undefined) {
      return null;
    }
    const one: Record<string, Object> | undefined = jsonObject(map[tag]);
    if (one === undefined) {
      return null;
    }
    const info: Record<string, Object> | undefined = jsonObject(one['subscriptionInfo']);
    if (info === undefined) {
      return null;
    }
    // 内核序列化用的是首字母大写字段
    const num: (lower: string, upper: string) => number = (lower: string, upper: string) => {
      let v: Object | undefined = info[lower];
      if (v === undefined) {
        v = info[upper];
      }
      if (v === undefined || v === null) {
        return 0;
      }
      const n: number = Number(v.toString());
      return Number.isFinite(n) && n >= 0 ? n : 0;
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

/**
 * 订阅流量/到期：Clash 兼容接口 /providers/proxies 里带 subscriptionInfo。
 * header 必须由调用方传入本机 Clash API 的鉴权头（Authorization: Bearer <secret>）：
 * 本地内核由 normalizeLocalConfig 写入了随机 secret，且 store-selected/store-fakeip 等全局缓存
 * 在重启后会让未带鉴权的请求拿到 401——旧签名没有 header 可选参数，结果恒为 null、用量永远空白。
 */
export async function fetchSubscriptionUsage(base: string, tag: string,
  header?: Record<string, string>): Promise<SubUsage | null> {
  const client = http.createHttp();
  const reqHeader: Record<string, string> = header !== undefined ? header : {};
  try {
    const resp = await client.request(base + '/providers/proxies', {
      method: http.RequestMethod.GET,
      connectTimeout: 5000,
      readTimeout: 5000,
      header: reqHeader,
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
  if (!Number.isFinite(bytes) || bytes <= 0) {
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

/** FNV-1a 32 位哈希：给被截断/替换过危险字符的标签加稳定短后缀，避免不同订阅映射到同一 provider 文件 */
function tagHash(input: string): string {
  let h: number = 0x811c9dc5;
  for (let i = 0; i < input.length; i++) {
    h ^= input.charCodeAt(i);
    h = Math.imul(h, 0x01000193) >>> 0;
  }
  const hex: string = h.toString(16);
  return ('00000000'.substring(0, 8 - hex.length)) + hex;
}

const TAG_BODY_LIMIT: number = 52;
const TAG_HASH_SUFFIX_LEN: number = 9; // '~' + 8 位十六进制

/** 截断时不要从 UTF-16 代理对中间切开（否则会产生孤立代理项，文件名编码异常） */
function tagPrefix(text: string, maxUnits: number): string {
  if (text.length <= maxUnits) {
    return text;
  }
  let end: number = maxUnits;
  const last: number = text.charCodeAt(end - 1);
  if (last >= 0xd800 && last <= 0xdbff) {
    end -= 1;
  }
  return text.substring(0, end);
}

/** 去掉禁用字符/`..` 替换与首尾空白之后是否已无需再清洗 */
function isStableTagBody(body: string): boolean {
  if (body.length === 0 || body.length > TAG_BODY_LIMIT || body !== body.trim() || body.indexOf('..') >= 0) {
    return false;
  }
  const bad: string[] = ['/', '\\', ':', '*', '?', '"', '<', '>', '|', '\n', '\r', '\t'];
  for (let i = 0; i < bad.length; i++) {
    if (body.indexOf(bad[i]) >= 0) {
      return false;
    }
  }
  return true;
}

/**
 * 是否已经是 sanitizeTag 自己生成的「安全正文~8位小写hex」形态。
 * loadSubscriptions / providerFilePath 会对已保存的 tag 再调一次 sanitizeTag；
 * 旧实现第二次会把 52 字符正文后的 '~hash' 当普通正文再算一次哈希（tagHash 输入变了），
 * 导致重启后 tag 变化 → provider 文件名对不上 → 订阅节点全部消失。
 */
function isCanonicalTag(tag: string): boolean {
  if (tag.length <= TAG_HASH_SUFFIX_LEN || tag.length > TAG_BODY_LIMIT + TAG_HASH_SUFFIX_LEN) {
    return false;
  }
  const sep: number = tag.length - TAG_HASH_SUFFIX_LEN;
  if (tag.charAt(sep) !== '~') {
    return false;
  }
  for (let i = sep + 1; i < tag.length; i++) {
    const c: number = tag.charCodeAt(i);
    const digit: boolean = c >= 0x30 && c <= 0x39;
    const lowerHex: boolean = c >= 0x61 && c <= 0x66;
    if (!digit && !lowerHex) {
      return false;
    }
  }
  return isStableTagBody(tag.substring(0, sep));
}

/**
 * provider 标签同时用作文件名与内核标识：去掉路径分隔符等危险字符。
 * 幂等：isCanonicalTag 的输出原样返回；任何替换或截断都追加原串短哈希，避免不同原名撞到同一文件。
 */
export function sanitizeTag(name: string): string {
  const raw: string = name.trim();
  if (isCanonicalTag(raw)) {
    return raw;
  }
  let out: string = raw;
  const bad: string[] = ['/', '\\', ':', '*', '?', '"', '<', '>', '|', '\n', '\r', '\t'];
  for (let i = 0; i < bad.length; i++) {
    out = out.split(bad[i]).join('-');
  }
  // 一次 split('..').join('.') 只能折叠成对的点：'...' 会留下 '..'，第二轮清洗又变一次。
  // 循环折叠到不再出现连续点（每轮长度严格减小，最多 log 次），与 isStableTagBody 的判定一致，保证幂等。
  while (out.indexOf('..') >= 0) {
    out = out.split('..').join('.');
  }
  if (out.length === 0) {
    out = 'sub';
  }
  let mutated: boolean = out !== raw;
  // 旧实现只在 >60 时记 mutated、却按 >52 截断：53–60 字符的普通标签被静默截短且不加哈希，
  // 前 52 字符相同的两个订阅会共用同一个 provider 文件。现在只要发生截断就打哈希。
  if (out.length > TAG_BODY_LIMIT) {
    out = tagPrefix(out, TAG_BODY_LIMIT);
    mutated = true;
  }
  if (mutated) {
    out = out + '~' + tagHash(raw);
  }
  return out;
}

/**
 * 解析订阅响应头 subscription-userinfo（Clash 生态通用）：
 *   upload=123; download=456; total=1024; expire=1700000000
 * 值是字节数 / Unix 秒。字段缺失或没有该头时返回 null。
 */
export function parseSubscriptionUserinfo(raw: string, withPresence: boolean = false): SubUsage | null {
  if (raw.length === 0) {
    return null;
  }
  let upload: number = 0;
  let download: number = 0;
  let total: number = 0;
  let expire: number = 0;
  let hasUpload: boolean = false;
  let hasDownload: boolean = false;
  let hasTotal: boolean = false;
  let hasExpire: boolean = false;
  let seen: boolean = false;
  const parts: string[] = raw.split(';');
  for (let i = 0; i < parts.length; i++) {
    const p: string = parts[i].trim();
    const eq: number = p.indexOf('=');
    if (eq <= 0) {
      continue;
    }
    const key: string = p.substring(0, eq).trim().toLowerCase();
    const rawVal: string = p.substring(eq + 1).trim();
    const val: number = Number(rawVal);
    if (rawVal.length === 0 || !Number.isFinite(val) || val < 0) {
      continue;
    }
    if (key === 'upload') {
      upload = val;
      hasUpload = true;
      seen = true;
    } else if (key === 'download') {
      download = val;
      hasDownload = true;
      seen = true;
    } else if (key === 'total') {
      total = val;
      hasTotal = true;
      seen = true;
    } else if (key === 'expire') {
      expire = val;
      hasExpire = true;
      seen = true;
    }
  }
  if (!seen) {
    return null;
  }
  const usage: SubUsage = { upload: upload, download: download, total: total, expire: expire };
  if (withPresence) {
    usage.hasUpload = hasUpload;
    usage.hasDownload = hasDownload;
    usage.hasTotal = hasTotal;
    usage.hasExpire = hasExpire;
  }
  return usage;
}

/** 从响应头里找 subscription-userinfo（大小写不敏感） */
function usageFromResponseHeader(header: Object): SubUsage | null {
  try {
    const hdr: Record<string, Object> = header as Record<string, Object>;
    const keys: string[] = Object.keys(hdr);
    for (let i = 0; i < keys.length; i++) {
      if (keys[i].toLowerCase() === 'subscription-userinfo') {
        const v: Object | undefined = hdr[keys[i]];
        if (v !== undefined && v !== null) {
          // 带字段存在标记：只有响应头实际出现的字段才更新账本，缺失字段保留旧值，
          // 避免只下发 upload/download 时把原有 total/expire 清零。
          return parseSubscriptionUserinfo(v.toString(), true);
        }
      }
    }
  } catch (e) {
    // 头字段缺失/不可读：没有用量信息也不影响订阅使用
  }
  return null;
}

/** 读取响应头（大小写不敏感；数组值取第一个）。 */
export function httpHeaderValue(header: Object | undefined, name: string): string {
  if (header === undefined || header === null || typeof header !== 'object' || Array.isArray(header)) {
    return '';
  }
  const hdr: Record<string, Object> = header as Record<string, Object>;
  const keys: string[] = Object.keys(hdr);
  const lower: string = name.toLowerCase();
  for (let i = 0; i < keys.length; i++) {
    if (keys[i].toLowerCase() !== lower) {
      continue;
    }
    const v: Object | undefined = hdr[keys[i]];
    if (v === undefined || v === null) {
      return '';
    }
    if (Array.isArray(v)) {
      const arr: Object[] = v as Object[];
      if (arr.length === 0) {
        return '';
      }
      const first: Object | undefined = arr[0];
      return first === undefined || first === null ? '' : first.toString();
    }
    return v.toString();
  }
  return '';
}

/** 按 RFC 3986 基础规则把 Location 解析成绝对 URL（只接受 https/http 绝对地址、// 与站内相对路径）。 */
export function resolveHttpsRedirectUrl(base: string, location: string): string {
  const loc: string = location.trim();
  if (loc.length === 0) {
    return '';
  }
  if (loc.startsWith('https://') || loc.startsWith('http://')) {
    return loc;
  }
  if (loc.startsWith('//')) {
    return 'https:' + loc;
  }
  // RFC 3986：?query 只替换 query（保留路径），#fragment 只替换 fragment；
  // 旧实现按最后一个 '/' 拼路径，会把 https://a/x/y?old=1 + "?new" 错成 https://a/x/?new。
  if (loc.startsWith('?')) {
    return base.split('#')[0].split('?')[0] + loc;
  }
  if (loc.startsWith('#')) {
    return base.split('#')[0] + loc;
  }
  const m: RegExpExecArray | null = /^https:\/\/[^\/]+/.exec(base);
  const origin: string = m !== null ? m[0] : '';
  if (loc.startsWith('/')) {
    return origin + loc;
  }
  const clean: string = base.split('#')[0].split('?')[0];
  const slash: number = clean.lastIndexOf('/');
  return (slash >= 8 ? clean.substring(0, slash + 1) : origin + '/') + loc;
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
    // 关键：SDK 默认自动跟随最多 30 次重定向，入口只校验首跳 https:// 会被
    // 「https → http」重定向绕过，token 明文落地。这里关闭自动跟随，逐跳校验协议。
    let currentUrl: string = url;
    let resp: http.HttpResponse | null = null;
    for (let hop = 0; hop <= 5; hop++) {
      if (!currentUrl.startsWith('https://')) {
        throw new Error('重定向目标不是 https://，已拒绝（避免订阅 token 走明文）');
      }
      const r: http.HttpResponse = await client.request(currentUrl, {
        method: http.RequestMethod.GET,
        connectTimeout: 15000,
        readTimeout: 30000,
        maxRedirects: 0,
        header: { 'User-Agent': 'sing-box 1.15.0' },
        // 机场可能返回 octet-stream：不声明 STRING 时 result 会是 ArrayBuffer，toString() 拿到 "[object ArrayBuffer]"
        expectDataType: http.HttpDataType.STRING
      });
      const code: number = r.responseCode;
      if (code === 301 || code === 302 || code === 303 || code === 307 || code === 308) {
        const location: string = httpHeaderValue(r.header, 'location');
        if (location.length === 0) {
          throw new Error('HTTP ' + code + ' 重定向缺少 Location');
        }
        if (hop === 5) {
          throw new Error('重定向次数过多');
        }
        const nextUrl: string = resolveHttpsRedirectUrl(currentUrl, location);
        if (!nextUrl.startsWith('https://')) {
          throw new Error('重定向目标不是 https://，已拒绝（避免订阅 token 走明文）');
        }
        currentUrl = nextUrl;
        continue;
      }
      resp = r;
      break;
    }
    if (resp === null) {
      throw new Error('重定向次数过多');
    }
    if (resp.responseCode !== 200) {
      throw new Error('HTTP ' + resp.responseCode);
    }
    const text: string = resp.result.toString();
    // 纯空白同样视为空：旧实现只判 length===0，'\n  ' 会通过并被 providerOnly 热更新写进 provider，
    // 内核解析失败、原有节点被清空，界面却提示已更新。
    if (text.trim().length === 0) {
      throw new Error('订阅内容为空');
    }
    // 按 UTF-8 字节数限制：text.length 是 UTF-16 码元数，中文占 3 字节，
    // 8M 个中文字符会实际落盘 24MB，旧判断能放行。
    const encodedBytes: number = new util.TextEncoder().encodeInto(text).byteLength;
    if (encodedBytes > 8 * 1024 * 1024) {
      throw new Error('订阅内容过大（超过 8 MB）');
    }
    // 机场/WAF/限流可能返回 HTTP 200 的网页（登录页/错误页/XML/任意标签片段）：直接写入 provider 会让
    // 内核 local provider 解析失败（下次启动内核直接起不来），界面却显示「已更新」。
    // 任何以 '<' 开头的响应都不可能是订阅节点格式（JSON 以 '{' 或 '[' 开头、base64/节点链接为普通字符），
    // 一律报错并保留旧节点——旧实现只认 <!doctype/<html/<head/<body/<!-- 前缀，<div>/<title>/<?xml 能绕过。
    const head: string = text.trimStart().substring(0, 200).toLowerCase();
    if (head.charAt(0) === '<') {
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

/** 将下载响应头里的用量快照写入（或清空）订阅条目；只改内存字段，持久化由调用方统一完成。 */
export function applyUsageSnapshot(item: SubItem, usage: SubUsage | null, now: number): void {
  if (usage === null) {
    item.usageAt = 0;
    item.usedUpload = 0;
    item.usedDownload = 0;
    item.usedTotal = 0;
    item.usedExpire = 0;
    return;
  }
  // 响应头可能只带部分字段（常见：只有 upload/download，没有 total/expire）：
  // 缺失字段保留账本旧值，不能用 0 覆盖原有总量/到期时间。
  if (usage.hasUpload !== false) {
    item.usedUpload = usage.upload;
  }
  if (usage.hasDownload !== false) {
    item.usedDownload = usage.download;
  }
  if (usage.hasTotal !== false) {
    item.usedTotal = usage.total;
  }
  if (usage.hasExpire !== false) {
    item.usedExpire = usage.expire;
  }
  item.usageAt = now;
}

/**
 * 账本成功移除订阅后清理不再被保留订阅引用的 config/provider 文件。
 * 同名不同 config、同 tag 共用 provider、共享 config 都不会误删仍在使用的文件；
 * 文件原本不存在不算错误，真正删除失败会拼接返回给调用方记录，不静默吞掉。
 */
export function cleanupSubscriptionFiles(filesDir: string, removed: SubItem[], kept: SubItem[]): string {
  const errors: string[] = [];
  const configs: string[] = [];
  const providers: string[] = [];
  for (let i = 0; i < removed.length; i++) {
    const item: SubItem = removed[i];
    let configShared: boolean = item.config.length === 0;
    for (let j = 0; j < kept.length; j++) {
      if (kept[j].config === item.config) {
        configShared = true;
        break;
      }
    }
    if (!configShared && configs.indexOf(item.config) < 0) {
      configs.push(item.config);
    }
    const provider: string = providerFilePath(filesDir, item);
    let providerShared: boolean = false;
    for (let j = 0; j < kept.length; j++) {
      if (providerFilePath(filesDir, kept[j]) === provider) {
        providerShared = true;
        break;
      }
    }
    if (!providerShared && providers.indexOf(provider) < 0) {
      providers.push(provider);
    }
  }
  for (let i = 0; i < configs.length; i++) {
    const path: string = filesDir + '/' + configs[i];
    if (!exists(path)) {
      continue;
    }
    try {
      fs.unlinkSync(path);
    } catch (e) {
      errors.push('config ' + configs[i] + ': ' + (e as Error).message);
    }
  }
  for (let i = 0; i < providers.length; i++) {
    const path: string = providers[i];
    if (!exists(path)) {
      continue;
    }
    try {
      fs.unlinkSync(path);
    } catch (e) {
      errors.push('provider ' + path + ': ' + (e as Error).message);
    }
  }
  return errors.join('; ');
}

// 官方内核（1.15.0-beta.4，include/registry.go）真正能创建可用的节点出站类型。
// 刻意不收：shadowsocksr / wireguard（旧 outbound 只剩启动即报错的桩）、naive（本构建未开 with_naive_outbound）、
// loadbalance / pass（reF1nd 专有组）、selector / urltest / direct / block / dns（组与特殊出站）。
// 旧实现只跳过 5 种，机场 JSON 里混一个 SSR / WireGuard 旧节点就会让整份静态配置启动失败。
const KERNEL_NODE_TYPES: string[] = ['vless', 'vmess', 'trojan', 'shadowsocks', 'socks', 'http',
  'shadowtls', 'anytls', 'snell', 'hysteria', 'hysteria2', 'tuic', 'ssh'];

// provider 内容识别用：在节点类型之上再含 sing-box 的内核支持的 endpoint 类型
// （wireguard/tailscale/warp 等），以及 reF1nd provider 可解析的其它出站。
const PROVIDER_KNOWN_TYPES: string[] = ['vless', 'vmess', 'trojan', 'shadowsocks', 'socks', 'http',
  'shadowtls', 'anytls', 'snell', 'hysteria', 'hysteria2', 'tuic', 'ssh',
  'wireguard', 'tailscale', 'warp', 'warp-masque', 'naive', 'tor', 'openvpn-client'];

// v2ray transport type：kcp / xhttp 等内核不认识 → "unknown transport type" 整份失败；quic 还要求启用 TLS。
const KERNEL_TRANSPORT_TYPES: string[] = ['ws', 'grpc', 'http', 'httpupgrade', 'quic'];

/**
 * 把 JSON 里「声称是布尔」的值规整成真正的 boolean：内核 decode 遇到
 * `"enabled":"true"` / `1` / `"yes"` 会报 json: cannot unmarshal ... into Go value of type bool
 * 并拒绝**整份**配置（实测 1.15.0-alpha.12：tls.enabled:"true" 直接 FATAL）。
 * 无法识别的值退回 fallback（默认 false，即该特性关闭）。
 */
function jsonBoolValue(value: Object | undefined, fallback: boolean): boolean {
  if (typeof value === 'boolean') {
    return value as boolean;
  }
  if (typeof value === 'number') {
    const n: number = value as number;
    if (n === 1) {
      return true;
    }
    if (n === 0) {
      return false;
    }
    return fallback;
  }
  if (typeof value === 'string') {
    const s: string = (value as string).trim().toLowerCase();
    if (s === 'true' || s === '1') {
      return true;
    }
    if (s === 'false' || s === '0') {
      return false;
    }
    return fallback;
  }
  return fallback;
}

/** 字段存在时（含 null）写回规整后的 boolean；字段缺失保持缺失（内核零值即 false）。 */
function normalizeJsonBoolField(obj: Record<string, Object>, key: string, fallback: boolean): void {
  if (obj[key] === undefined) {
    return;
  }
  obj[key] = jsonBoolValue(obj[key], fallback);
}

/**
 * 清理机场 sing-box JSON 里带回来的出站节点：只修正会让内核拒绝**整份**配置的字段，
 * 正常值一律原样保留。返回 false 表示节点无法安全修正，调用方跳过该节点。
 */
function sanitizeJsonNode(o: Record<string, Object>, type: string): boolean {
  // shadowsocks：method 必须在 sing-shadowsocks2 白名单内且密码合法，否则内核
  // initialize outbound 直接 FATAL（unknown method: rc4 / missing password）。
  // 链接订阅走 normalizeSsMethod/isValidSsPassword，JSON 订阅此前漏了同一道闸。
  if (type === 'shadowsocks') {
    const methodRaw: Object | undefined = o['method'];
    const passwordRaw: Object | undefined = o['password'];
    if (typeof methodRaw !== 'string' || typeof passwordRaw !== 'string') {
      return false;
    }
    const method: string = normalizeSsMethod(methodRaw as string);
    if (method.length === 0) {
      return false;
    }
    if (!isValidSsPassword(method, passwordRaw as string)) {
      return false;
    }
    o['method'] = method;
    // 带 plugin 的 JSON/SIP008 节点：只接受内核支持的名称，未知插件整节点跳过；
    // plugin_opts 必须是字符串，否则内核 decode 失败拖垮整份配置。
    const pluginRaw: Object | undefined = o['plugin'];
    if (pluginRaw !== undefined && pluginRaw !== null && pluginRaw.toString().length > 0) {
      if (typeof pluginRaw !== 'string') {
        return false;
      }
      const pluginName: string = normalizeSsPlugin(pluginRaw as string);
      if (pluginName.length === 0) {
        return false;
      }
      o['plugin'] = pluginName;
      const pluginOptsRaw: Object | undefined = o['plugin_opts'];
      if (pluginOptsRaw !== undefined && pluginOptsRaw !== null) {
        if (typeof pluginOptsRaw !== 'string') {
          return false;
        }
      }
    }
  }
  // multiplex 必须是对象（或 null/缺失）；字符串/数字/数组会让整份 decode 失败。
  // 对象内 enabled 也必须是 bool。
  const muxRaw: Object | undefined = o['multiplex'];
  if (muxRaw !== undefined && muxRaw !== null) {
    const mux: Record<string, Object> | undefined = jsonObject(muxRaw);
    if (mux === undefined) {
      return false;
    }
    normalizeJsonBoolField(mux, 'enabled', false);
  }
  const rawServer: Object | undefined = o['server'];
  if (rawServer !== undefined && rawServer !== null) {
    if (typeof rawServer !== 'string') {
      return false;
    }
    const sv: string = (rawServer as string).trim();
    if (!isValidServer(sv)) {
      return false;
    }
    o['server'] = sv;
  }
  const rawPort: Object | undefined = o['server_port'];
  if (rawPort !== undefined && rawPort !== null) {
    let p: number = NaN;
    if (typeof rawPort === 'number') {
      p = rawPort as number;
    } else if (typeof rawPort === 'string') {
      p = parsePortStrict((rawPort as string).trim());
    }
    if (Number.isNaN(p) || p < 1 || p > 65535 || Math.floor(p) !== p) {
      return false;
    }
    o['server_port'] = p;
  }
  if (type === 'vless' && o['flow'] !== undefined && o['flow'] !== null) {
    o['flow'] = normalizeVlessFlow(o['flow'].toString());
  }
  const trRaw: Object | undefined = o['transport'];
  if (trRaw !== undefined && trRaw !== null) {
    const tr: Record<string, Object> | undefined = jsonObject(trRaw);
    if (tr === undefined) {
      return false;
    }
    const tRaw: Object | undefined = tr['type'];
    if (tRaw !== undefined && tRaw !== null) {
      const t: string = tRaw.toString().trim().toLowerCase();
      if (t.length === 0) {
        tr['type'] = '';
      } else {
        if (KERNEL_TRANSPORT_TYPES.indexOf(t) < 0) {
          return false;
        }
        tr['type'] = t;
        if (t === 'quic') {
          const tlsChk: Record<string, Object> | undefined = jsonObject(o['tls']);
          // 这里也按容错后的布尔值判断：tls.enabled 写 "true"/1 的节点后面会被规整为 true，
          // 若这里只认 === true 会把本来可用的 quic 节点误丢。
          if (tlsChk === undefined || !jsonBoolValue(tlsChk['enabled'], false)) {
            return false;
          }
        }
      }
    }
    const pathRaw: Object | undefined = tr['path'];
    if (pathRaw !== undefined && pathRaw !== null) {
      if (typeof pathRaw === 'string') {
        tr['path'] = sanitizeTransportPath(pathRaw as string);
      } else if (typeof pathRaw === 'number' || typeof pathRaw === 'boolean') {
        // 少数订阅把 path 写成数字；内核要求 string，转成字符串再按百分号规则清理。
        tr['path'] = sanitizeTransportPath(pathRaw.toString());
      } else {
        // 对象/数组无法安全转成 ws path，丢掉该节点而不是让整份 decode 失败。
        return false;
      }
    }
    const headersRaw: Object | undefined = tr['headers'];
    if (headersRaw !== undefined && headersRaw !== null) {
      const headersObj: Record<string, Object> | undefined = jsonObject(headersRaw);
      if (headersObj === undefined) {
        return false;
      }
      // badoption.HTTPHeader 只接受「对象 + 标量值（自动转 string）」：
      // headers:{"Host":123} 实测 decode 失败；headers:["Host"] 不是对象也失败。
      const cleanHeaders: Record<string, Object> = {};
      const headerKeys: string[] = Object.keys(headersObj);
      for (let i = 0; i < headerKeys.length; i++) {
        const hv: Object | undefined = headersObj[headerKeys[i]];
        if (typeof hv === 'string' || typeof hv === 'number' || typeof hv === 'boolean') {
          cleanHeaders[headerKeys[i]] = hv.toString();
        }
      }
      tr['headers'] = cleanHeaders;
    }
    const hostRaw: Object | undefined = tr['host'];
    if (hostRaw !== undefined && hostRaw !== null) {
      if (Array.isArray(hostRaw)) {
        // badoption.Listable[string]：数组里混入非字符串 -> decode 失败，过滤掉。
        const cleanHosts: string[] = [];
        const hostArr: Object[] = hostRaw as Object[];
        for (let i = 0; i < hostArr.length; i++) {
          if (typeof hostArr[i] === 'string') {
            cleanHosts.push(hostArr[i] as string);
          }
        }
        tr['host'] = cleanHosts;
      } else if (typeof hostRaw !== 'string') {
        return false;
      }
    }
    const sniRaw: Object | undefined = tr['service_name'];
    if (sniRaw !== undefined && sniRaw !== null) {
      if (typeof sniRaw === 'number' || typeof sniRaw === 'boolean') {
        tr['service_name'] = sniRaw.toString();
      } else if (typeof sniRaw !== 'string') {
        return false;
      }
    }
  }
  const tlsRaw: Object | undefined = o['tls'];
  if (tlsRaw === undefined || tlsRaw === null) {
    return true;
  }
  const tls: Record<string, Object> | undefined = jsonObject(tlsRaw);
  if (tls === undefined) {
    return false;
  }
  // 类型纠偏：这三个字段内核要求 bool，字符串/数字/非法值会拒绝整份配置。
  normalizeJsonBoolField(tls, 'enabled', false);
  normalizeJsonBoolField(tls, 'insecure', false);
  normalizeJsonBoolField(tls, 'disable_sni', false);
  const serverNameRaw: Object | undefined = tls['server_name'];
  if (serverNameRaw !== undefined && serverNameRaw !== null && typeof serverNameRaw !== 'string') {
    return false;
  }
  // alpn 必须是 string 或 string 数组；数组里混数字（实测 alpn:[123]）会 decode 失败。
  // 非法项过滤后为空则写空数组（内核接受）；非数组非字符串（对象/布尔/数字）丢节点。
  const alpnRaw: Object | undefined = tls['alpn'];
  if (alpnRaw !== undefined && alpnRaw !== null) {
    if (Array.isArray(alpnRaw)) {
      const cleanAlpn: string[] = [];
      const alpnArr: Object[] = alpnRaw as Object[];
      for (let i = 0; i < alpnArr.length; i++) {
        if (typeof alpnArr[i] === 'string' && (alpnArr[i] as string).trim().length > 0) {
          cleanAlpn.push((alpnArr[i] as string).trim());
        }
      }
      tls['alpn'] = cleanAlpn;
    } else if (typeof alpnRaw !== 'string') {
      return false;
    }
  }
  // uTLS 指纹：非法值写成 'chrome'（内核默认指纹），否则报 unknown uTLS fingerprint 拒绝整份配置。
  const utlsRaw: Object | undefined = tls['utls'];
  let utls: Record<string, Object> | undefined = jsonObject(utlsRaw);
  if (utlsRaw !== undefined && utlsRaw !== null && utls === undefined) {
    utls = {};
    tls['utls'] = utls;
  }
  if (utls !== undefined) {
    normalizeJsonBoolField(utls, 'enabled', false);
    const fpRaw: Object | undefined = utls['fingerprint'];
    if (fpRaw !== undefined && fpRaw !== null) {
      const fp: string = typeof fpRaw === 'string' ? normalizeUtlsFingerprint(fpRaw as string) : '';
      utls['fingerprint'] = fp.length > 0 ? fp : 'chrome';
    }
  }
  // reality：公钥 / short_id 非法时内核报 decode public_key / decode short_id / invalid short_id。
  const realityRaw: Object | undefined = tls['reality'];
  let reality: Record<string, Object> | undefined = jsonObject(realityRaw);
  if (realityRaw !== undefined && realityRaw !== null && reality === undefined) {
    reality = {};
    reality['enabled'] = false;
    tls['reality'] = reality;
  }
  if (reality !== undefined) {
    normalizeJsonBoolField(reality, 'enabled', false);
  }
  if (reality !== undefined && reality['enabled'] === true) {
    const pbk: string = normalizeRealityPublicKey((reality['public_key'] ?? '').toString());
    if (pbk.length === 0) {
      // 公钥不合法就不能启用 reality：关掉比留着让内核拒整份配置好（节点降级为普通 TLS）。
      reality['enabled'] = false;
    } else {
      reality['public_key'] = pbk;
      const sidRaw: Object | undefined = reality['short_id'];
      if (sidRaw !== undefined && sidRaw !== null && sidRaw.toString().trim().length > 0) {
        // 非法 short_id 写空串 = 不启用 short id（空串内核接受；原值会让内核拒绝整份配置）。
        reality['short_id'] = normalizeRealityShortId(sidRaw.toString());
      }
      // reality 强制要求启用 uTLS（否则 uTLS is required by reality client）。
      if (utls === undefined) {
        const u: Record<string, Object> = {};
        u['enabled'] = true;
        u['fingerprint'] = 'chrome';
        tls['utls'] = u;
      } else {
        utls['enabled'] = true;
        const fpNow: Object | undefined = utls['fingerprint'];
        if (fpNow === undefined || fpNow === null || fpNow.toString().length === 0) {
          utls['fingerprint'] = 'chrome';
        }
      }
    }
  }
  return true;
}

/**
 * 解析订阅内容里的节点链接（vless:// / trojan:// / ss://），返回 sing-box outbound 数组。
 * 官方内核不支持 providers，只能把节点展开成静态 outbounds。
 * 另外兼容两类 JSON 订阅：整份 sing-box 配置（取 outbounds）与 SIP008（servers 数组）。
 */
export const MAX_SUBSCRIPTION_NODES: number = 5000;

function rejectTooManyNodes(count: number): void {
  if (count > MAX_SUBSCRIPTION_NODES) {
    throw new Error('订阅节点数量超过上限（' + MAX_SUBSCRIPTION_NODES + '），已拒绝整份内容');
  }
}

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
          if (item === null || item === undefined || Array.isArray(item) || typeof item !== 'object') {
            continue;
          }
          const o: Record<string, Object> = item as Record<string, Object>;
          // type 必须是字符串：缺 type、数字 type 或纯空白 type 都会被内核拒绝，
          // 保留在 outbounds 里会让一颗坏节点拖垮整份静态配置。
          const rawType: Object | undefined = o['type'];
          if (rawType === undefined || rawType === null || typeof rawType !== 'string') {
            continue;
          }
          // 节点 type 统一小写：机场 JSON 偶见 "VLESS"/"Trojan"，内核只认小写；
          // 同时保证下面 selector/urltest/direct/block/dns 的判断不会因大小写漏判。
          const type: string = (rawType as string).trim().toLowerCase();
          if (type.length === 0) {
            continue;
          }
          const tag: string = (o['tag'] ?? '').toString().trim();
          if (tag.length === 0) {
            continue;
          }
          o['type'] = type;
          o['tag'] = tag;
          if (KERNEL_NODE_TYPES.indexOf(type) < 0) {
            continue;
          }
          if (!sanitizeJsonNode(o, type)) {
            continue;
          }
          rejectTooManyNodes(nodes.length + 1);
          nodes.push(o);
        }
        // SIP008（shadowsocks 官方订阅 JSON：{"servers":[{server,server_port,password,method,remarks}]}）：
        // 旧实现当作无节点直接丢弃；这里转成与 ss:// 解析结果完全同构的 shadowsocks 出站。
        if (nodes.length === 0) {
          const serversRaw: Object | undefined = cfg['servers'];
          if (serversRaw !== undefined && serversRaw !== null && Array.isArray(serversRaw)) {
            const servers: Object[] = serversRaw as Object[];
            for (let i = 0; i < servers.length; i++) {
              const s: Record<string, Object> | undefined = jsonObject(servers[i]);
              if (s === undefined) {
                continue;
              }
              const host: string = field(s, 'server').trim();
              const port: number = parsePortStrict(field(s, 'server_port').trim());
              const method: string = normalizeSsMethod(field(s, 'method'));
              const password: string = field(s, 'password');
              if (!isValidServer(host) || !isValidPort(port) || method.length === 0 ||
                !isValidSsPassword(method, password)) {
                continue;
              }
              const remarks: string = field(s, 'remarks').trim();
              const sid: string = field(s, 'id').trim();
              const nm: string = remarks.length > 0 ? remarks : (sid.length > 0 ? sid : ('节点' + (nodes.length + 1)));
              const so: Record<string, Object> = {};
              // SIP008 可选 plugin/plugin_opts 与 ss:// 同口径：不支持的插件跳过，
              // 不静默降级成普通 shadowsocks。
              const sipPluginRaw: string = field(s, 'plugin').trim();
              let sipPlugin: string = '';
              let sipPluginOpts: string = '';
              if (sipPluginRaw.length > 0) {
                sipPlugin = normalizeSsPlugin(sipPluginRaw);
                if (sipPlugin.length === 0) {
                  continue;
                }
                const sipOptsRaw: Object | undefined = s['plugin_opts'];
                if (sipOptsRaw !== undefined && sipOptsRaw !== null) {
                  if (typeof sipOptsRaw !== 'string') {
                    continue;
                  }
                  sipPluginOpts = (sipOptsRaw as string).trim();
                }
              }
              so['type'] = 'shadowsocks';
              so['tag'] = nm;
              so['server'] = host;
              so['server_port'] = port;
              so['method'] = method;
              so['password'] = password;
              if (sipPlugin.length > 0) {
                so['plugin'] = sipPlugin;
                if (sipPluginOpts.length > 0) {
                  so['plugin_opts'] = sipPluginOpts;
                }
              }
              rejectTooManyNodes(nodes.length + 1);
              nodes.push(so);
            }
          }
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
      const decoded: string = decodeUtf8Bytes(compact);
      if (decoded.indexOf('://') >= 0) {
        text = decoded;
      }
    } catch (e) {
      // 不是 base64
    }
  }
  const out: Record<string, Object>[] = [];
  // 兼容只用 CR 分行的旧式列表：line.trim() 不会去掉行中间的 '\r'，
  // 两条链接粘在一行时后一条会被当成前一条的尾巴直接丢掉。
  const lines: string[] = text.split('\r').join('\n').split('\n');
  let idx: number = 0;
  for (let i = 0; i < lines.length; i++) {
    const line: string = lines[i].trim();
    if (line.length === 0) {
      continue;
    }
    try {
      const o: Record<string, Object> | null = parseOneLink(line, idx + 1);
      if (o !== null) {
        rejectTooManyNodes(out.length + 1);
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
    // 方括号 IPv6 必须成对闭合；`[::1` 这种残骸不能把 "[::1" 直接当主机名。
    if (close <= 1) {
      return ['', fallbackPort.toString()];
    }
    host = hostPort.substring(1, close);
    const tail: string = hostPort.substring(close + 1);
    if (tail.length > 0) {
      // `]` 后面只允许紧跟空串或 `:port`，`[::1]junk` 属于畸形链接。
      if (!tail.startsWith(':') || tail.length === 1) {
        return ['', fallbackPort.toString()];
      }
      const p: number = parsePortStrict(tail.substring(1));
      // 显式写了端口但非法（99999/abc/空）时拒绝整个节点，不能静默替换成默认端口
      // 造成“导入/更新成功却连到错误端口”。
      if (!isValidPort(p)) {
        return ['', fallbackPort.toString()];
      }
      port = p;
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
      const p: number = parsePortStrict(hostPort.substring(colon + 1));
      if (!isValidPort(p)) {
        return ['', fallbackPort.toString()];
      }
      host = hostPort.substring(0, colon);
      port = p;
    } else if (colon === hostPort.length - 1) {
      return ['', fallbackPort.toString()];
    }
  }
  return [host, port.toString()];
}

/**
 * 端口合法性：1..65535。
 *
 * 旧实现只判 `p > 0`，于是 `host:70000` / `host:999999999` 会被原样写进
 * outbound 的 server_port。sing-box 对越界端口一律拒绝整份配置 ——
 * 一个坏节点就让**整条订阅（全部节点）**起不来，属于「一颗老鼠屎」。
 * 越界时退回默认端口（该节点大概率连不通，但不会再连累其它节点）。
 */
function isValidPort(p: number): boolean {
  return !Number.isNaN(p) && p > 0 && p <= 65535;
}

/** 端口必须整段都是十进制数字：parseInt("8443abc") 会宽容地得到 8443。 */
function parsePortStrict(raw: string): number {
  if (raw.length === 0) {
    return NaN;
  }
  for (let i = 0; i < raw.length; i++) {
    const c: number = raw.charCodeAt(i);
    if (c < 0x30 || c > 0x39) {
      return NaN;
    }
  }
  return Number.parseInt(raw, 10);
}

/** VLESS UUID 合法性：接受标准 8-4-4-4-12 与 32 位裸十六进制，拒绝任意垃圾串。 */
function isValidUuid(raw: string): boolean {
  const s: string = raw.toLowerCase();
  if (s.length === 32) {
    for (let i = 0; i < s.length; i++) {
      const c: number = s.charCodeAt(i);
      if (!((c >= 0x30 && c <= 0x39) || (c >= 0x61 && c <= 0x66))) {
        return false;
      }
    }
    return true;
  }
  if (s.length !== 36) {
    return false;
  }
  for (let i = 0; i < s.length; i++) {
    const ch: string = s.charAt(i);
    if (i === 8 || i === 13 || i === 18 || i === 23) {
      if (ch !== '-') {
        return false;
      }
      continue;
    }
    const c: number = s.charCodeAt(i);
    if (!((c >= 0x30 && c <= 0x39) || (c >= 0x61 && c <= 0x66))) {
      return false;
    }
  }
  return true;
}

/**
 * 安全解码百分号编码。
 *
 * decodeURIComponent 遇到单独的 '%'、'%ZZ' 这类畸形编码会抛 URIError。
 * 节点名（`#香港%`）与 trojan/ss 的密码都可能含畸形编码，
 * 抛出后会被 parseNodeLinks 的「单条失败跳过」吞掉 → **整条正常节点被静默丢弃**。
 * queryMap 早就对参数做了同样的保护，这里补齐其余 4 处。
 */
function safeDecode(text: string): string {
  try {
    return decodeURIComponent(text);
  } catch (e) {
    return text;
  }
}

function isHexCode(c: number): boolean {
  return (c >= 0x30 && c <= 0x39) || (c >= 0x61 && c <= 0x66) || (c >= 0x41 && c <= 0x46);
}

/**
 * 清理节点传输的 path：内核在创建 ws / http / httpupgrade 出站时会调用 badhttp.URLSetPath
 * （net/url.URL.setPath 的 linkname，见 common/badhttp/badhttp.go）。path 里只要有畸形的百分号编码
 * （单独的 '%'、'%zz'、末尾 '%A'）就会报 "parse path" 并拒绝**整份**配置。
 * 这里把不成对的 '%' 转义成 '%25'，合法 %XX 原样保留；同时去掉首尾空白。
 */
function sanitizeTransportPath(raw: string): string {
  const v: string = raw.trim();
  let out: string = '';
  for (let i = 0; i < v.length; i++) {
    const ch: string = v.charAt(i);
    if (ch === '%') {
      if (i + 2 < v.length && isHexCode(v.charCodeAt(i + 1)) && isHexCode(v.charCodeAt(i + 2))) {
        out += v.substring(i, i + 3);
        i += 2;
      } else {
        out += '%25';
      }
    } else {
      out += ch;
    }
  }
  return out;
}

/**
 * VLESS flow 规整：官方内核 vless.NewClient 只接受 "" 和 "xtls-rprx-vision"，
 * 其它值（含 xtls-rprx-vision-udp443 / xtls-rprx-direct）会报 "unknown flow: xxx" 拒绝整份配置。
 * Xray 的 "xtls-rprx-vision-udp443" 只是客户端路由提示，实际发送的 flow 就是 "xtls-rprx-vision"，
 * 这里统一映射过去，其它值一律视为未指定（不写 flow 字段）。
 */
function normalizeVlessFlow(raw: string): string {
  const v: string = raw.trim().toLowerCase();
  if (v === 'xtls-rprx-vision' || v === 'xtls-rprx-vision-udp443') {
    return 'xtls-rprx-vision';
  }
  return '';
}

/**
 * outbound.server 合法性。
 *
 * 必须能挡掉这几种从畸形链接解析出来的垃圾值：
 *   ''        —— `vless://uuid@:443`（host 解析出空串）
 *   ':443'    —— 同上，splitHostPort 里的 colon>0 判定不成立时整串被当成 host
 *   'a b.com' —— 链接里带空格，写进配置后 sing-box 解析地址失败
 * 这些值都会让 sing-box 拒绝**整份**配置，从而连累同一订阅里的所有节点。
 */
function isValidServer(server: string): boolean {
  if (server.length === 0 || server.length > 255) {
    return false;
  }
  // ":443" 是「只有端口没有主机」的残骸，但合法的压缩 IPv6（::1）也以 ':' 开头；
  // 只有单冒号开头且第二字符不是 ':' 才拒绝。
  if (server.startsWith(':')) {
    if (server.length < 2 || server.charAt(1) !== ':') {
      return false;
    }
  }
  for (let i = 0; i < server.length; i++) {
    const c: number = server.charCodeAt(i);
    // 空白与控制字符一律拒绝：地址里不可能合法出现
    if (c <= 0x20 || c === 0x7f) {
      return false;
    }
    // 主机字段里不可能合法出现 URL 定界符或方括号（IPv6 方括号已在拆分时剥掉）。
    if (c === 0x2f || c === 0x3f || c === 0x23 || c === 0x40 || c === 0x5c ||
      c === 0x5b || c === 0x5d) {
      return false;
    }
  }
  return true;
}

function queryMap(query: string): Map<string, string> {
  const params: Map<string, string> = new Map<string, string>();
  // 机场链接参数分隔符不统一：标准 `&`，也有 `;` 或空白/换行分隔（部分面板粘出 TSV）。
  // 统一成 `&` 再切，避免整段参数被当作一个 key。
  const normalized: string = query.split(';').join('&').split('\t').join('&').split('\n').join('&').split('\r').join('&').split(' ').join('&');
  const parts: string[] = normalized.split('&');
  for (let i = 0; i < parts.length; i++) {
    const part: string = parts[i].trim();
    if (part.length === 0) {
      continue;
    }
    // 只按第一个 '=' 切：值里带 '=' 很常见（base64 的 pbk 末尾、path=/ws?ed=2048）。
    // 旧实现 parts[i].split('=') 得到 3 段就整条丢弃 → pbk/path 丢失，节点必连不通。
    const eq: number = part.indexOf('=');
    const key: string = (eq < 0 ? part : part.substring(0, eq)).trim();
    if (key.length === 0) {
      continue;
    }
    let val: string = eq < 0 ? '' : part.substring(eq + 1);
    try {
      val = decodeURIComponent(val);
    } catch (e) {
      // 非法百分号编码：保留原值，不因一个参数拖垮整个链接
    }
    // 机场常写大写参数名（TYPE/SECURITY/SNI/ALLOWINSECURE），key 统一小写后写入；
    // 后出现的大小写变体覆盖前者，行为可预期。值本身不转小写（host/path 等保留原样）。
    params.set(key.toLowerCase(), val);
  }
  return params;
}

/**
 * 把 base64 文本解码成 UTF-8 文本。
 * buffer.from 返回 @ohos.buffer.Buffer，它的 .buffer 是底层的整块内存池（byteOffset 可能非 0）：
 * 旧代码 new Uint8Array(b.buffer) 会把池前缀垃圾/别的对象残片一并解码，污染 ss 节点的 method/password
 * 或 base64 节点列表的首行。必须按 byteOffset + length 构造视图。
 */
function decodeUtf8Bytes(text: string): string {
  // 部分面板把订阅列表 / SIP002 userinfo 编成 base64url（'-' '_'，常省略 '=' 填充）：
  // 规整回标准字母表再解码。标准 base64 不含 '-' '_'，对旧输入没有影响。
  const normalized: string = text.split('-').join('+').split('_').join('/');
  const b: buffer.Buffer = buffer.from(normalized, 'base64');
  const view: Uint8Array = new Uint8Array(b.buffer, b.byteOffset, b.length);
  return util.TextDecoder.create('utf-8').decodeToString(view);
}

/** 依次取第一个非空参数值（空串/空白视同缺失），用于 sni→host/peer 这类回退链。 */
function firstNonEmptyParam(params: Map<string, string>, keys: string[]): string {
  for (let i = 0; i < keys.length; i++) {
    const v: string | undefined = params.get(keys[i]);
    if (v !== undefined && v.trim().length > 0) {
      return v.trim();
    }
  }
  return '';
}

function decodeBase64(text: string): string {
  try {
    return decodeUtf8Bytes(text);
  } catch (e) {
    return '';
  }
}

// uTLS 指纹白名单，与 sing-box getFingerprint 的 switch 一致（chrome/firefox/edge/safari/360/qq/ios/android/random/randomized）。
// 其它名字（含拼错、带空格的大小写变体）会让内核在启动出站时报 "unknown uTLS fingerprint: xxx"，
// 直接拒绝**整份**配置——同一订阅里其它正常节点一起失效（r22 修复）。
const UTLS_FINGERPRINTS: string[] = ['chrome', 'firefox', 'edge', 'safari', '360', 'qq', 'ios', 'android',
  'random', 'randomized'];

// 内核 getFingerprint 里仍接受的旧版 Chrome 系指纹名（utls_client.go 1.15.0-beta.4 里这 5 个 case
// 直接 fallthrough 到 HelloChrome_Auto）。显式规整成 'chrome'：语义与内核一致，也不依赖内核是否保留别名。
const UTLS_LEGACY_CHROME: string[] = ['chrome_psk', 'chrome_psk_shuffle', 'chrome_padding_psk_shuffle',
  'chrome_pq', 'chrome_pq_psk'];

/** 返回内核认识的小写指纹名；空串/不认识一律返回 ''（调用方按「没给指纹」处理）。 */
function normalizeUtlsFingerprint(raw: string): string {
  const v: string = raw.trim().toLowerCase();
  if (UTLS_LEGACY_CHROME.indexOf(v) >= 0) {
    return 'chrome';
  }
  return UTLS_FINGERPRINTS.indexOf(v) >= 0 ? v : '';
}

/**
 * reality 公钥规整：内核按 base64.RawURLEncoding 解码（只认 A-Za-z0-9-_、无 '=' 填充），
 * 标准 base64 的 '+', '/', '=' 会报 "decode public_key" 并拒绝整份配置。
 * 这里统一换成 URL 安全字母表并去掉填充；32 字节公钥的 base64url 长度恒为 43，长度不对一律视为无效。
 */
function normalizeRealityPublicKey(raw: string): string {
  const v: string = raw.trim().split('+').join('-').split('/').join('_').split('=').join('');
  if (!/^[A-Za-z0-9_-]{43}$/.test(v)) {
    return '';
  }
  return v;
}

/**
 * reality short_id 规整：内核 hex.DecodeString 解码，要求纯十六进制、偶数长度、不超过 16 字符（8 字节）。
 * 不合法（非 hex、奇数长度、超长）时返回 ''，调用方直接省略该字段——原样写进配置会让内核报
 * "decode short_id" / "invalid short_id" 拒绝整份配置。
 */
function normalizeRealityShortId(raw: string): string {
  const v: string = raw.trim().toLowerCase();
  if (v.length === 0 || v.length > 16 || v.length % 2 !== 0) {
    return '';
  }
  for (let i = 0; i < v.length; i++) {
    const c: number = v.charCodeAt(i);
    const digit: boolean = c >= 0x30 && c <= 0x39;
    const lowerHex: boolean = c >= 0x61 && c <= 0x66;
    if (!digit && !lowerHex) {
      return '';
    }
  }
  return v;
}

function parseVlessLink(line: string, n: number): Record<string, Object> | null {
  const body: string = line.substring('vless://'.length);
  const hashAt: number = body.indexOf('#');
  // 名字里的畸形百分号编码不能让整条节点被丢弃（见 safeDecode 注释）
  const name: string = hashAt >= 0 ? safeDecode(body.substring(hashAt + 1)) : ('节点' + n);
  let rest: string = hashAt >= 0 ? body.substring(0, hashAt) : body;
  const qAt: number = rest.indexOf('?');
  const query: string = qAt >= 0 ? rest.substring(qAt + 1) : '';
  rest = qAt >= 0 ? rest.substring(0, qAt) : rest;
  const at: number = rest.lastIndexOf('@');
  if (at < 0) {
    return null;
  }
  const uuid: string = safeDecode(rest.substring(0, at));
  const hp: string[] = splitHostPort(rest.substring(at + 1), 443);
  // 与 trojan/ss 对齐：server 必须是真地址。
  // 旧实现不做检查，`vless://uuid@:443` 会得到 server=":443"，
  // 写进配置后 sing-box 直接拒绝整份配置（同样连累整条订阅）。
  const server: string = hp[0];
  if (!isValidServer(server) || !isValidUuid(uuid)) {
    return null;
  }
  const port: number = Number(hp[1]);

  const params: Map<string, string> = queryMap(query);
  const o: Record<string, Object> = {};
  o['type'] = 'vless';
  o['tag'] = name;
  o['server'] = server;
  o['server_port'] = port;
  o['uuid'] = uuid;

  // VLESS flow（如 xtls-rprx-vision）：Reality+Vision 节点必需。旧实现丢弃 flow → 握手/协议校验失败。
  // xtls-rprx-vision-udp443 是 Xray 的等价别名，规整成内核唯一接受的 xtls-rprx-vision。
  const flow: string = normalizeVlessFlow(params.get('flow') ?? '');
  if (flow.length > 0) {
    o['flow'] = flow;
  }

  const security: string = (params.get('security') ?? '').trim().toLowerCase();
  if (security === 'tls' || security === 'reality') {
    const tls: Record<string, Object> = {};
    tls['enabled'] = true;
    // 空串不回退：`sni=&host=cdn.example.com` 时旧写法 ?? 被 '' 短路，tls 缺少 server_name，
    // 内核按 IP 校验证书必然失败。取第一个非空值。
    const sni: string = firstNonEmptyParam(params, ['sni', 'host']);
    if (sni.length > 0) {
      tls['server_name'] = sni;
    }
    // 自签证书节点：insecure / allowInsecure / skip-cert-verify → tls.insecure。
    // 旧实现从不读这些参数，自签节点报 x509 错误连不上。
    // 三个参数可能同时存在且某个是空串（如 insecure=&allowInsecure=1）：?? 只在 nullish 时回退，
    // 空串会短路 → 取第一个非空值
    let insecureRaw: string = params.get('insecure') ?? '';
    if (insecureRaw.length === 0) {
      insecureRaw = params.get('allowinsecure') ?? '';
    }
    if (insecureRaw.length === 0) {
      insecureRaw = params.get('skip-cert-verify') ?? '';
    }
    insecureRaw = insecureRaw.trim().toLowerCase();
    if (insecureRaw === '1' || insecureRaw === 'true') {
      tls['insecure'] = true;
    }
    // r22：reality 与 uTLS 的三个字段都会被内核严格校验，任一非法都会让内核拒绝整份配置：
    //   fp 不在白名单        → unknown uTLS fingerprint: xxx
    //   reality 缺 uTLS      → uTLS is required by reality client
    //   pbk 不是 32 字节 url-base64 → decode public_key
    //   sid 非 hex/奇数/超长  → decode short_id / invalid short_id
    // 旧实现原样透传链接里的 fp/pbk/sid，一个机场写错的节点就能拖垮整条订阅。
    const fp: string = normalizeUtlsFingerprint(params.get('fp') ?? '');
    let realityPbk: string = '';
    let realitySid: string = '';
    if (security === 'reality') {
      // reality 必须带服务端公钥；旧实现只当普通 TLS 处理，握手必然被拒
      realityPbk = normalizeRealityPublicKey(params.get('pbk') ?? '');
      if (realityPbk.length > 0) {
        realitySid = normalizeRealityShortId(params.get('sid') ?? '');
      }
    }
    // reality 强制要求 uTLS：链接没给 fp（或 fp 不认识）时按各客户端的通用做法回退 chrome；
    // 普通 TLS 节点 fp 不认识时干脆不带 utls（用系统默认 Go TLS 指纹，仍可正常建连）。
    const utlsFp: string = fp.length > 0 ? fp : (realityPbk.length > 0 ? 'chrome' : '');
    if (utlsFp.length > 0) {
      const utls: Record<string, Object> = {};
      utls['enabled'] = true;
      utls['fingerprint'] = utlsFp;
      tls['utls'] = utls;
    }
    if (realityPbk.length > 0) {
      const reality: Record<string, Object> = {};
      reality['enabled'] = true;
      reality['public_key'] = realityPbk;
      if (realitySid.length > 0) {
        reality['short_id'] = realitySid;
      }
      tls['reality'] = reality;
    }
    o['tls'] = tls;
  }

  const transport: Record<string, Object> | null = buildLinkTransport(params);
  if (transport === null) {
    // 未知/暂不支持的传输（kcp、xhttp 等）：返回 null 让该条被跳过，
    // 旧实现静默产出「无 transport 的裸 TCP 节点」，必然连不通还会写进配置。
    return null;
  }
  if (Object.keys(transport).length > 0) {
    o['transport'] = transport;
  }
  return o;
}

/**
 * 把 vless / trojan 链接的 type(/network)、host、path、servicename 等参数转成 sing-box transport。
 * 返回 null 表示该传输不被支持/无法表达，调用方应丢弃该节点（不要伪装成 TCP）。
 * 返回空对象表示裸 TCP（不写 transport 字段）。
 * sing-box 支持：ws、grpc、httpupgrade、http(h2)；tcp 带 headerType=http 时映射为 http。
 */
function buildLinkTransport(params: Map<string, string>): Record<string, Object> | null {
  // network= 是旧写法（许多面板对 vless 用 type=、对 trojan 用 peer/host，个别用 network=），两者都认，type 优先。
  const rawType: string = params.get('type') ?? params.get('network') ?? 'tcp';
  const netType: string = rawType.trim().toLowerCase();
  const pathRaw: string = sanitizeTransportPath(params.get('path') ?? '');
  const host: string = (params.get('host') ?? '').trim();
  if (netType === 'ws') {
    const transport: Record<string, Object> = {};
    transport['type'] = 'ws';
    transport['path'] = pathRaw.length > 0 ? pathRaw : '/';
    if (host.length > 0) {
      const headers: Record<string, Object> = {};
      headers['Host'] = host;
      transport['headers'] = headers;
    }
    return transport;
  }
  if (netType === 'grpc') {
    const transport: Record<string, Object> = {};
    transport['type'] = 'grpc';
    transport['service_name'] = (params.get('servicename') ?? '').trim();
    return transport;
  }
  if (netType === 'httpupgrade') {
    const transport: Record<string, Object> = {};
    transport['type'] = 'httpupgrade';
    if (host.length > 0) {
      transport['host'] = host;
    }
    if (pathRaw.length > 0) {
      transport['path'] = pathRaw;
    }
    return transport;
  }
  if (netType === 'http' || netType === 'h2') {
    const transport: Record<string, Object> = {};
    transport['type'] = 'http';
    if (host.length > 0) {
      transport['host'] = [host] as string[];
    }
    if (pathRaw.length > 0) {
      transport['path'] = pathRaw;
    }
    return transport;
  }
  if (netType === 'tcp' || netType === 'raw' || netType.length === 0) {
    const headerType: string = (params.get('headertype') ?? params.get('headerType') ?? params.get('header-type') ?? '').trim().toLowerCase();
    if (headerType === 'http') {
      const transport: Record<string, Object> = {};
      transport['type'] = 'http';
      if (host.length > 0) {
        transport['host'] = [host] as string[];
      }
      if (pathRaw.length > 0) {
        transport['path'] = pathRaw;
      }
      return transport;
    }
    return {};
  }
  return null;
}

/** trojan://password@host:port?sni=&allowInsecure=&type=ws&path=&host=#name */
function parseTrojanLink(line: string, n: number): Record<string, Object> | null {
  const body: string = line.substring('trojan://'.length);
  const hashAt: number = body.indexOf('#');
  const name: string = hashAt >= 0 ? safeDecode(body.substring(hashAt + 1)) : ('节点' + n);
  let rest: string = hashAt >= 0 ? body.substring(0, hashAt) : body;
  const qAt: number = rest.indexOf('?');
  const query: string = qAt >= 0 ? rest.substring(qAt + 1) : '';
  rest = qAt >= 0 ? rest.substring(0, qAt) : rest;
  const at: number = rest.lastIndexOf('@');
  if (at < 0) {
    return null;
  }
  const password: string = safeDecode(rest.substring(0, at));
  if (password.length === 0) {
    return null;
  }
  const hp: string[] = splitHostPort(rest.substring(at + 1), 443);
  if (!isValidServer(hp[0])) {
    return null;
  }
  const params: Map<string, string> = queryMap(query);
  const o: Record<string, Object> = {};
  o['type'] = 'trojan';
  o['tag'] = name;
  o['server'] = hp[0];
  o['server_port'] = Number(hp[1]);
  o['password'] = password;

  // 同 VLESS：空 sni= 不得短路 peer/host 回退
  const sni: string = firstNonEmptyParam(params, ['sni', 'peer', 'host']);
  const tls: Record<string, Object> = {};
  tls['enabled'] = true;
  if (sni.length > 0) {
    tls['server_name'] = sni;
  }
  let allowInsecure: string = params.get('allowinsecure') ?? '';
  if (allowInsecure.length === 0) {
    allowInsecure = params.get('allow_insecure') ?? '';
  }
  if (allowInsecure.length === 0) {
    allowInsecure = params.get('insecure') ?? '';
  }
  if (allowInsecure.length === 0) {
    allowInsecure = params.get('skip-cert-verify') ?? '';
  }
  // 与 VLESS 分支对齐：机场常写 True/TRUE，值比较前统一裁剪并转小写。
  allowInsecure = allowInsecure.trim().toLowerCase();
  if (allowInsecure === '1' || allowInsecure === 'true') {
    tls['insecure'] = true;
  }
  // REALITY 与 VLESS 同样需要 pbk/sid/fp；旧实现只当普通 TLS，握手必然被拒。
  // 明确写 security=reality 但公钥非法时直接跳过该节点，不降级成普通 TLS 伪装可用。
  const security: string = (params.get('security') ?? '').trim().toLowerCase();
  const fp: string = normalizeUtlsFingerprint(params.get('fp') ?? '');
  let realityPbk: string = '';
  let realitySid: string = '';
  if (security === 'reality') {
    realityPbk = normalizeRealityPublicKey(params.get('pbk') ?? '');
    if (realityPbk.length === 0) {
      return null;
    }
    realitySid = normalizeRealityShortId(params.get('sid') ?? '');
  }
  const utlsFp: string = fp.length > 0 ? fp : (realityPbk.length > 0 ? 'chrome' : '');
  if (utlsFp.length > 0) {
    const utls: Record<string, Object> = {};
    utls['enabled'] = true;
    utls['fingerprint'] = utlsFp;
    tls['utls'] = utls;
  }
  if (realityPbk.length > 0) {
    const reality: Record<string, Object> = {};
    reality['enabled'] = true;
    reality['public_key'] = realityPbk;
    if (realitySid.length > 0) {
      reality['short_id'] = realitySid;
    }
    tls['reality'] = reality;
  }
  o['tls'] = tls;

  // 与 VLESS 共用同一传输映射：ws/grpc/httpupgrade/http(h2)；未支持的传输返回 null（跳过而非伪装 TCP）。
  const transport: Record<string, Object> | null = buildLinkTransport(params);
  if (transport === null) {
    return null;
  }
  if (Object.keys(transport).length > 0) {
    o['transport'] = transport;
  }
  return o;
}

/**
 * shadowsocks 加密方法名合法性：只认 ASCII 字母/数字/-/_。
 * 明文链接被误当 base64 解码时会得到乱码方法名（见 parseShadowsocksLink），
 * 若不拦下，乱码方法名会被写进 outbound，sing-box 启动直接报「未知 method」并拒绝整份配置。
 */
function isPlausibleSsMethod(method: string): boolean {
  if (method.length === 0 || method.length > 64) {
    return false;
  }
  for (let i = 0; i < method.length; i++) {
    const c: number = method.charCodeAt(i);
    const lower: boolean = c >= 0x61 && c <= 0x7a;
    const upper: boolean = c >= 0x41 && c <= 0x5a;
    const digit: boolean = c >= 0x30 && c <= 0x39;
    if (!lower && !upper && !digit && c !== 0x2d && c !== 0x5f) {
      return false;
    }
  }
  return true;
}

// sing-box 内核（sing-shadowsocks2 v0.2.2）注册的全部 method：none + shadowstream 9 种 +
// shadowaead 5 种 + shadowaead_2022 3 种，共 18 种。CreateMethod 遇到名单外的名字会直接返回
// "unknown method: xxx"，出站创建失败 → 整份配置启动失败（旧实现只做 ASCII 检查，任何拼错/停用方法都放行）。
const SS_METHODS: string[] = ['none',
  'aes-128-ctr', 'aes-192-ctr', 'aes-256-ctr', 'aes-128-cfb', 'aes-192-cfb', 'aes-256-cfb',
  'rc4-md5', 'chacha20-ietf', 'xchacha20',
  'aes-128-gcm', 'aes-192-gcm', 'aes-256-gcm', 'chacha20-ietf-poly1305', 'xchacha20-ietf-poly1305',
  '2022-blake3-aes-128-gcm', '2022-blake3-aes-256-gcm', '2022-blake3-chacha20-poly1305'];

/** 返回内核真正支持的 method（小写）；名单外返回 ''。 */
function normalizeSsMethod(raw: string): string {
  const v: string = raw.trim().toLowerCase();
  return SS_METHODS.indexOf(v) >= 0 ? v : '';
}

/** shadowsocks SIP003 插件名规范化：simple-obfs 映射到 sing-box 认识的 obfs-local；未知返回 ''。 */
function normalizeSsPlugin(raw: string): string {
  const name: string = raw.trim();
  if (name === 'obfs-local' || name === 'simple-obfs') {
    return 'obfs-local';
  }
  if (name === 'v2ray-plugin') {
    return 'v2ray-plugin';
  }
  return '';
}

/**
 * 2022-blake3 的 PSK：必须 StdEncoding base64（带 '=' 填充）、解码后长度等于盐长度；
 * 多把密钥用 ':' 分隔。内核 NewMethod 对非法 base64 / 长度不对报 decode key / bad key length，
 * chacha20-poly1305 还不允许多把密钥（ErrNoEIH）——都会让整份配置起不来。
 */
function isValidSs2022Key(password: string, method: string): boolean {
  const keyBytes: number = method === '2022-blake3-aes-128-gcm' ? 16 : 32;
  const parts: string[] = password.split(':');
  if (parts.length === 0) {
    return false;
  }
  if (method === '2022-blake3-chacha20-poly1305' && parts.length > 1) {
    return false;
  }
  for (let i = 0; i < parts.length; i++) {
    const seg: string = parts[i];
    if (seg.length === 0 || seg.length % 4 !== 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(seg)) {
      return false;
    }
    let pad: number = 0;
    if (seg.endsWith('==')) {
      pad = 2;
    } else if (seg.endsWith('=')) {
      pad = 1;
    }
    const bytes: number = seg.length / 4 * 3 - pad;
    if (bytes !== keyBytes) {
      return false;
    }
  }
  return true;
}

/** 内核 NewMethod 除 none 外都要求非空密码；2022 系还要求密钥格式/长度正确，否则报错拒绝整份配置。 */
function isValidSsPassword(method: string, password: string): boolean {
  if (method === 'none') {
    return true;
  }
  if (password.length === 0) {
    return false;
  }
  if (method.indexOf('2022-blake3-') === 0) {
    return isValidSs2022Key(password, method);
  }
  return true;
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
  const name: string = hashAt >= 0 ? safeDecode(body.substring(hashAt + 1)) : ('节点' + n);
  let rest: string = hashAt >= 0 ? body.substring(0, hashAt) : body;
  // 保留 SIP003 plugin 信息（不能把查询串直接截掉：带 obfs/v2ray-plugin 的节点
  // 若按普通 shadowsocks 写入，必连不通还会伪装成可用节点）。
  let ssPlugin: string = '';
  let ssPluginOpts: string = '';
  const qAt: number = rest.indexOf('?');
  if (qAt >= 0) {
    const rawQuery: string = rest.substring(qAt + 1);
    rest = rest.substring(0, qAt);
    let rawPlugin: string = '';
    const ampParts: string[] = rawQuery.split('&');
    for (let i = 0; i < ampParts.length; i++) {
      const part: string = ampParts[i];
      const eq: number = part.indexOf('=');
      if (eq > 0 && part.substring(0, eq).trim().toLowerCase() === 'plugin') {
        rawPlugin = part.substring(eq + 1);
        break;
      }
    }
    if (rawPlugin.length > 0) {
      const decodedPlugin: string = safeDecode(rawPlugin);
      const segs: string[] = decodedPlugin.split(';');
      const normPlugin: string = normalizeSsPlugin(segs[0]);
      if (normPlugin.length === 0) {
        // 不支持的 plugin 拒绝该节点，避免生成“看似可用”的坏 shadowsocks 出站
        return null;
      }
      ssPlugin = normPlugin;
      ssPluginOpts = segs.slice(1).join(';');
    }
  }
  let method: string = '';
  let password: string = '';
  let hostPort: string = '';
  const at: number = rest.lastIndexOf('@');
  if (at >= 0) {
    const rawInfo: string = rest.substring(0, at);
    let userinfo: string = '';
    if (rawInfo.indexOf(':') >= 0) {
      // 明文 method:password：base64 字母表不含 ':'，出现 ':' 就一定是明文形态。
      // 旧实现无条件先做 base64 解码试试：约 4% 的密码会让「method:password」的 base64 乱码里
      // 恰好出现 ':'，于是 method/password 被解成乱码 → 内核拒绝整份配置。
      userinfo = safeDecode(rawInfo);
    } else {
      // SIP002：userinfo 是 base64(method:password)，可能被百分号转义（= → %3D）或 URL-safe 字母表。
      // 先还原百分号编码再解码（不能拿带 % 的原文去解：decoder 会跳过 % 继续吞后面的字符，
      // 把 "…%3D" 解出多一个字节的密码）；解码结果必须像 method:password（方法名为 ASCII），
      // 否则视为解码垃圾并退回百分号解码。
      const plainCandidate: string = safeDecode(rawInfo);
      const decodedSs: string = decodeBase64(plainCandidate);
      const decColon: number = decodedSs.indexOf(':');
      if (decColon > 0 && isPlausibleSsMethod(decodedSs.substring(0, decColon))) {
        userinfo = decodedSs;
      } else {
        userinfo = plainCandidate;
      }
    }
    const sep: number = userinfo.indexOf(':');
    if (sep <= 0) {
      return null;
    }
    method = userinfo.substring(0, sep);
    password = userinfo.substring(sep + 1);
    hostPort = rest.substring(at + 1);
    // SIP002 规范允许 userinfo@host:port 后带一个 '/'（例如带 plugin 的 ...:8388/?plugin=...）。
    // 去掉 query 后若不剥离该斜杠，严格主机端口解析会把整个节点静默丢弃。仅处理带 '@' 的
    // SIP002/明文分支；legacy base64(method:pass@host:port) 中的 '/' 可能是合法 base64 字符。
    if (hostPort.endsWith('/')) {
      hostPort = hostPort.substring(0, hostPort.length - 1);
    }
  } else {
    const decoded: string = decodeBase64(rest);
    const sep: number = decoded.indexOf(':');
    const at2: number = decoded.lastIndexOf('@');
    // 方法名必须是合法 ASCII：`ss://乱码` 解码后碰巧出现 ':' 与 '@' 时，
    // 旧实现会产出一个 method 为乱码的 shadowsocks 出站，拖垮整份配置。
    if (sep <= 0 || at2 <= sep || !isPlausibleSsMethod(decoded.substring(0, sep))) {
      return null;
    }
    method = decoded.substring(0, sep);
    password = decoded.substring(sep + 1, at2);
    hostPort = decoded.substring(at2 + 1);
  }
  const normMethod: string = normalizeSsMethod(method);
  if (hostPort.length === 0 || normMethod.length === 0 || !isValidSsPassword(normMethod, password)) {
    return null;
  }
  method = normMethod;
  const hp: string[] = splitHostPort(hostPort, 8388);
  if (!isValidServer(hp[0])) {
    return null;
  }
  const o: Record<string, Object> = {};
  o['type'] = 'shadowsocks';
  o['tag'] = name;
  o['server'] = hp[0];
  o['server_port'] = Number(hp[1]);
  o['method'] = method;
  o['password'] = password;
  if (ssPlugin.length > 0) {
    o['plugin'] = ssPlugin;
    if (ssPluginOpts.length > 0) {
      o['plugin_opts'] = ssPluginOpts;
    }
  }
  return o;
}

/** 把订阅节点展开成静态配置（官方内核用，不含 providers） */
export function buildStaticSubscriptionConfig(templateText: string, nodes: Record<string, Object>[]): string {
  rejectTooManyNodes(nodes.length);
  const cfg: Record<string, Object> = parseConfigTemplate(templateText);
  const rewritten: Record<string, Object>[] = [];
  const src: Record<string, Object>[] = objectItems(
    arrayField(cfg, 'outbounds', '订阅配置模板的 outbounds'), '订阅配置模板的 outbounds');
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

  // ---------- 引用统计：挑出「主选择器」，并判断自动测速组是否已经被接线 ----------
  // 修复（r20）：官方内核静态展开没有 providers，解析出来的节点唯一入口就是自动测速组。
  // 旧实现只保留成员里的 DIRECT / 📦… / 自动…，默认模板的 📦 sing-box 只有一个 DIRECT，
  // 成员过滤后仍是 ['DIRECT']；新建的 🟢 自动-测速 没有任何组或规则引用（悬空组），
  // 节点全部不可达 —— 界面显示 VPN 已连上，实际所有流量仍走 DIRECT，订阅等于没生效。
  // 这里统计模板里的引用关系，把悬空的自动组接到被引用最多的叶子 selector（主选择器）上。
  const refCount: Record<string, number> = {};
  const bumpRef: (tag: string) => void = (tag: string) => {
    if (tag.length === 0) {
      return;
    }
    const cur: number | undefined = refCount[tag];
    refCount[tag] = (cur === undefined ? 0 : cur) + 1;
  };
  const routeRec: Record<string, Object> | undefined = jsonObject(cfg['route']);
  const ruleRecs: Record<string, Object>[] = [];
  const rawRules: Object | undefined = routeRec === undefined ? undefined : routeRec['rules'];
  if (rawRules !== undefined && rawRules !== null && Array.isArray(rawRules)) {
    const arr: Object[] = rawRules as Object[];
    for (let i = 0; i < arr.length; i++) {
      const r: Record<string, Object> | undefined = jsonObject(arr[i]);
      if (r !== undefined) {
        ruleRecs.push(r);
      }
    }
  }
  if (routeRec !== undefined) {
    bumpRef(field(routeRec, 'final'));
    for (let i = 0; i < ruleRecs.length; i++) {
      bumpRef(field(ruleRecs[i], 'outbound'));
    }
  }
  const dnsRec: Record<string, Object> | undefined = jsonObject(cfg['dns']);
  const dnsRecs: Record<string, Object>[] = [];
  const rawServers: Object | undefined = dnsRec === undefined ? undefined : dnsRec['servers'];
  if (rawServers !== undefined && rawServers !== null && Array.isArray(rawServers)) {
    const arr: Object[] = rawServers as Object[];
    for (let i = 0; i < arr.length; i++) {
      const s: Record<string, Object> | undefined = jsonObject(arr[i]);
      if (s !== undefined) {
        dnsRecs.push(s);
      }
    }
  }
  if (dnsRec !== undefined) {
    for (let i = 0; i < dnsRecs.length; i++) {
      bumpRef(field(dnsRecs[i], 'detour'));
    }
  }
  for (let i = 0; i < src.length; i++) {
    const tp: string = (src[i]['type'] ?? '').toString();
    if (tp !== 'selector' && tp !== 'urltest') {
      continue;
    }
    const ms: string[] = membersOf(src[i]);
    for (let j = 0; j < ms.length; j++) {
      bumpRef(ms[j]);
    }
  }
  // 主选择器：叶子 selector（成员不含其它组），按被引用次数最高取；分数相同取模板里靠前的。
  // 默认模板里是 📦 sing-box（被 🧭/📬/📺/📠/GLOBAL/🚦 等组和大量规则引用）。
  let mainSelector: string = '';
  let bestScore: number = -1;
  for (let i = 0; i < src.length; i++) {
    if ((src[i]['type'] ?? '').toString() !== 'selector') {
      continue;
    }
    const tg: string = (src[i]['tag'] ?? '').toString();
    if (tg.length === 0 || tg === autoTag) {
      continue;
    }
    const ms: string[] = membersOf(src[i]);
    let leaf: boolean = true;
    for (let j = 0; j < ms.length && leaf; j++) {
      for (let k = 0; k < src.length; k++) {
        const kt: string = (src[k]['type'] ?? '').toString();
        if ((kt === 'selector' || kt === 'urltest') && (src[k]['tag'] ?? '').toString() === ms[j]) {
          leaf = false;
          break;
        }
      }
    }
    if (!leaf) {
      continue;
    }
    const sc: number | undefined = refCount[tg];
    const score: number = sc === undefined ? 0 : sc;
    if (score > bestScore) {
      bestScore = score;
      mainSelector = tg;
    }
  }
  const autoRefs: number | undefined = refCount[autoTag];
  let autoReferenced: boolean = autoRefs !== undefined && autoRefs > 0;

  // 模板里会保留下来的 outbound tag（组 / DIRECT / block / 自动测速组）要先占位：
  // 订阅节点若恰好同名（比如 "DIRECT"、"GLOBAL" 或某个组名），只做节点之间的去重会让它
  // 与模板里的 tag 撞车 → duplicate outbound tag → 整份配置启动失败。
  const usedSet: Set<string> = new Set<string>();
  for (let i = 0; i < src.length; i++) {
    const tp: string = (src[i]['type'] ?? '').toString();
    const tg: string = (src[i]['tag'] ?? '').toString();
    // dns 出站是内置能力（自定义模板常配 dns-out 给规则/DNS detour 引用），
    // 不是需要被订阅节点替换的旧节点；保留并占用 tag，避免被节点同名顶掉。
    if ((tp === 'selector' || tp === 'urltest' || tp === 'direct' || tp === 'block' || tp === 'dns') &&
      tg.length > 0) {
      usedSet.add(tg);
    }
  }
  usedSet.add(autoTag);
  const tags: string[] = [];
  const origTagMap: Record<string, string> = {};
  const nextSuffix: Map<string, number> = new Map<string, number>();
  for (let i = 0; i < nodes.length; i++) {
    // 订阅里同名节点极常见（多协议都叫 HK-01）：tag 重复会让 sing-box
    // 在配置校验阶段直接报 duplicate outbound tag，整份订阅都起不来
    const rawTag: Object | undefined = nodes[i]['tag'];
    const origTag: string = rawTag === undefined || rawTag === null ? '' : rawTag.toString().trim();
    let tag: string = origTag;
    if (tag.length === 0) {
      tag = '节点' + (i + 1);
    }
    let candidate: string = tag;
    if (usedSet.has(candidate)) {
      let suffix: number = nextSuffix.get(tag) ?? 2;
      while (usedSet.has(tag + ' #' + suffix)) {
        suffix++;
      }
      candidate = tag + ' #' + suffix;
      nextSuffix.set(tag, suffix + 1);
    } else {
      nextSuffix.set(tag, 2);
    }
    usedSet.add(candidate);
    nodes[i]['tag'] = candidate;
    if (origTag.length > 0) {
      const existed: string | undefined = origTagMap[origTag];
      if (existed === undefined) {
        origTagMap[origTag] = candidate;
      }
    }
    tags.push(candidate);
  }
  for (let i = 0; i < src.length; i++) {
    const o: Record<string, Object> = src[i];
    const type: string = (o['type'] ?? '').toString();
    const tag: string = (o['tag'] ?? '').toString();
    if (type === 'selector' || type === 'urltest') {
      if (tag === autoTag) {
        // 自动组接管解析出来的节点。default 若指向模板里的示例节点会变成非法默认出站，统一重建。
        const g: Record<string, Object> = copyWithout(o, ['default']);
        g['outbounds'] = tags as Object[];
        g['interval'] = '10m0s';
        g['tolerance'] = 50;
        if (type === 'selector' && tags.length > 0) {
          g['default'] = tags[0];
        }
        rewritten.push(g);
        continue;
      }
      const old: string[] = membersOf(o);
      // 只保留仍然存在的组/DIRECT，其余换成自动组
      const keep: Object[] = [];
      let keepHasAuto: boolean = false;
      for (let j = 0; j < old.length; j++) {
        const m: string = old[j];
        if (m === 'DIRECT' || m === '❌ REJECT-DROP' || m === 'GLOBAL' || m === autoTag ||
          (m.indexOf('📦') === 0) || m.indexOf('自动') >= 0) {
          keep.push(m);
          if (m === autoTag) {
            keepHasAuto = true;
          }
        }
      }
      if (keep.length === 0) {
        keep.push(autoTag);
        keepHasAuto = true;
      }
      // 悬空的自动组：接进主选择器（放在首位），否则解析出来的节点根本不可达
      let wired: boolean = false;
      if (!autoReferenced && tag === mainSelector && !keepHasAuto) {
        keep.unshift(autoTag);
        autoReferenced = true;
        wired = true;
      }
      o['outbounds'] = keep;
      // default 必须是本组候选之一：旧默认指向被过滤掉的示例节点时回退到第一个候选；
      // 刚刚接线的主选择器若保留着空模板的 default=DIRECT，则改为自动组（与 reF1nd 动态模式默认走节点一致）
      const def: string = field(o, 'default');
      let defInKeep: boolean = false;
      for (let j = 0; j < keep.length; j++) {
        if (keep[j].toString() === def) {
          defInKeep = true;
          break;
        }
      }
      if (def.length > 0 && !defInKeep) {
        o['default'] = keep[0].toString();
      } else if (wired && (def.length === 0 || def === 'DIRECT')) {
        o['default'] = autoTag;
      }
      rewritten.push(o);
      continue;
    }
    if (type === 'direct' || type === 'block' || type === 'dns') {
      // 保留内置出站：旧实现把 dns 出站也当旧节点丢弃，随后规则里的 dns-out
      // 被 remapMissing 改成自动代理组，静默改变 DNS 分流语义。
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
  // 路由/DNS 若还引用被丢弃的旧节点名（带示例节点的模板），统一指回自动组：
  // 留着不存在的出站名会让内核直接拒绝整份配置（outbound not found）。
  const validTags: Set<string> = new Set<string>();
  for (let i = 0; i < rewritten.length; i++) {
    const tg: string = (rewritten[i]['tag'] ?? '').toString();
    if (tg.length > 0) {
      validTags.add(tg);
    }
  }
  const remapMissing: (holder: Record<string, Object>, key: string) => void =
    (holder: Record<string, Object>, key: string) => {
      const v: Object | undefined = holder[key];
      if (v === undefined || v === null) {
        return;
      }
      if (!validTags.has(v.toString())) {
        holder[key] = autoTag;
      }
    };
  // 节点自带 dialer detour：内核 InitializeDetour 找不到目标会报 "outbound detour not found: xxx" 拒整份配置。
  // 目标被过滤/改名时：能映射到改名后的保留节点就改写，否则清空成 ''（内核按无 detour 处理）。
  for (let i = 0; i < nodes.length; i++) {
    const dRaw: Object | undefined = nodes[i]['detour'];
    if (dRaw === undefined || dRaw === null) {
      continue;
    }
    const d: string = dRaw.toString().trim();
    if (d.length === 0) {
      continue;
    }
    if (validTags.has(d)) {
      nodes[i]['detour'] = d;
      continue;
    }
    const mappedDetour: string | undefined = origTagMap[d];
    if (mappedDetour !== undefined && validTags.has(mappedDetour)) {
      nodes[i]['detour'] = mappedDetour;
    } else {
      nodes[i]['detour'] = '';
    }
  }
  if (routeRec !== undefined) {
    remapMissing(routeRec, 'final');
    for (let i = 0; i < ruleRecs.length; i++) {
      remapMissing(ruleRecs[i], 'outbound');
    }
  }
  if (dnsRec !== undefined) {
    for (let i = 0; i < dnsRecs.length; i++) {
      remapMissing(dnsRecs[i], 'detour');
    }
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
  const endpoints: Record<string, Object>[] = objectItems(
    arrayField(config, 'endpoints', '完整配置的 endpoints'), '完整配置的 endpoints');
  const outbounds: Record<string, Object>[] = objectItems(
    arrayField(config, 'outbounds', '完整配置的 outbounds'), '完整配置的 outbounds');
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

// reF1nd 本地 provider（provider/parser/parser.go）支持原始链接的 scheme：
// vless/vmess/trojan/ss/hysteria/hysteria2/hy2/tuic/anytls（ParseSubscriptionLink）。
const PROVIDER_LINK_SCHEMES: string[] = ['vless://', 'vmess://', 'trojan://', 'ss://', 'hysteria://',
  'hysteria2://', 'hy2://', 'tuic://', 'anytls://'];

// Clash YAML 里内核 provider/parser/clash.go 能构建为 outbound / endpoint 的 proxy type。
const CLASH_PROXY_TYPE_RX: RegExp = /(?:^|[\s{,])type\s*:\s*['"]?(ss|tuic|vmess|vless|socks5|http|trojan|hysteria2|hysteria|ssh|snell|anytls|wireguard|tailscale)\b/i;

function hasProviderLink(text: string): boolean {
  const lines: string[] = text.split('\r').join('\n').split('\n');
  for (let i = 0; i < lines.length; i++) {
    const line: string = lines[i].trim();
    const lower: string = line.toLowerCase();
    for (let j = 0; j < PROVIDER_LINK_SCHEMES.length; j++) {
      const scheme: string = PROVIDER_LINK_SCHEMES[j];
      if (!lower.startsWith(scheme)) {
        continue;
      }
      // 仅凭 scheme 前缀会把 'vless://' 或 'hy2://' 这类空壳当成有效节点，
      // 覆盖原本正常的 provider。vless/trojan/ss 必须真正可解析；其余内核 scheme 做最小结构校验。
      const normalized: string = scheme + line.substring(scheme.length);
      if (scheme === 'vless://' || scheme === 'trojan://' || scheme === 'ss://') {
        if (parseOneLink(normalized, i + 1) !== null) {
          return true;
        }
      } else if (isPlausibleOtherProviderLink(normalized)) {
        return true;
      }
    }
  }
  return false;
}

/** VMess / hysteria / hysteria2 / hy2 / tuic / anytls 链接的最小结构校验（只用于 provider 形态识别）。 */
function isPlausibleOtherProviderLink(line: string): boolean {
  if (line.startsWith('vmess://')) {
    const payload: string = line.substring('vmess://'.length).split('#')[0].trim();
    if (payload.length === 0) {
      return false;
    }
    if (payload.indexOf('@') >= 0) {
      return isPlausibleAuthorityLink(payload, false);
    }
    try {
      const obj: Record<string, Object> | undefined = jsonObject(JSON.parse(decodeUtf8Bytes(payload)) as Object);
      if (obj === undefined) {
        return false;
      }
      let server: string = field(obj, 'add').trim();
      if (server.length === 0) {
        server = field(obj, 'server').trim();
      }
      const port: number = parsePortStrict(field(obj, 'port').trim());
      return isValidServer(server) && isValidPort(port) && field(obj, 'id').trim().length > 0;
    } catch (e) {
      return false;
    }
  }
  if (line.startsWith('hysteria://') || line.startsWith('hysteria2://') || line.startsWith('hy2://') ||
    line.startsWith('tuic://') || line.startsWith('anytls://')) {
    const schemeLen: number = line.indexOf('://') + 3;
    return isPlausibleAuthorityLink(line.substring(schemeLen), true);
  }
  return false;
}

function isPlausibleAuthorityLink(raw: string, allowNoUserInfo: boolean): boolean {
  let rest: string = raw.split('#')[0];
  const qAt: number = rest.indexOf('?');
  if (qAt >= 0) {
    rest = rest.substring(0, qAt);
  }
  const at: number = rest.lastIndexOf('@');
  if (at < 0 && !allowNoUserInfo) {
    return false;
  }
  if (at >= 0 && rest.substring(0, at).trim().length === 0) {
    return false;
  }
  let hostPort: string = at >= 0 ? rest.substring(at + 1) : rest;
  if (hostPort.endsWith('/')) {
    hostPort = hostPort.substring(0, hostPort.length - 1);
  }
  if (hostPort.length === 0 || hostPort.indexOf('/') >= 0) {
    return false;
  }
  const hp: string[] = splitHostPort(hostPort, 443);
  return isValidServer(hp[0]) && isValidPort(Number(hp[1]));
}

function looksLikeClashProxies(text: string): boolean {
  const lines: string[] = text.split('\r').join('\n').split('\n');
  for (let i = 0; i < lines.length; i++) {
    const head: RegExpExecArray | null = /^proxies\s*:\s*(.*)$/.exec(lines[i]);
    if (head === null) {
      continue;
    }
    const inline: string = head[1].trim();
    if (inline.length > 0) {
      return CLASH_PROXY_TYPE_RX.test(inline);
    }
    for (let j = i + 1; j < lines.length; j++) {
      const l: string = lines[j];
      const trimmed: string = l.trim();
      if (trimmed.length === 0 || trimmed.startsWith('#')) {
        continue;
      }
      if (l.charAt(0) !== ' ' && l.charAt(0) !== '\t') {
        break; // 下一个顶层键：proxies 段结束
      }
      if (CLASH_PROXY_TYPE_RX.test(l)) {
        return true;
      }
    }
    return false;
  }
  return false;
}

/**
 * reF1nd 内核本地 provider（provider/parser/parser.go）实际支持 4 种订阅格式：
 *   sing-box JSON（outbounds/endpoints）、Clash YAML（proxies:）、SIP008（servers:）、
 *   原始链接（vless/vmess/trojan/ss/hysteria/hysteria2/hy2/tuic/anytls，可 base64 包裹）。
 * 旧校验只认 parseNodeLinks 能解析的 3 种（sing-box JSON + vless/trojan/ss 链接），
 * 导致 Clash YAML、SIP008、纯 vmess/hysteria2/tuic 链接订阅在 reF1nd 节点模式下被误判为
 * 「没有可解析的节点」，尽管内核本身完全能解析（r23 修复）。
 * 这里按内核真实支持的格式做语法级判断：至少能解析出 1 个节点才算通过。
 */
export function looksLikeProviderNodes(raw: string): boolean {
  if (parseNodeLinks(raw).length > 0) {
    return true;
  }
  const text: string = raw.trim();
  if (text.length === 0) {
    return false;
  }
  if (text.startsWith('{')) {
    try {
      const parsed: Object = JSON.parse(text) as Object;
      const obj: Record<string, Object> | undefined = jsonObject(parsed);
      if (obj !== undefined) {
        // SIP008：至少一个 method/password 合法的 server
        const serversRaw: Object | undefined = obj['servers'];
        if (serversRaw !== undefined && serversRaw !== null && Array.isArray(serversRaw)) {
          const servers: Object[] = serversRaw as Object[];
          for (let i = 0; i < servers.length; i++) {
            const s: Record<string, Object> | undefined = jsonObject(servers[i]);
            if (s === undefined) {
              continue;
            }
            const sm: string = normalizeSsMethod(field(s, 'method'));
            const sp: number = parsePortStrict(field(s, 'server_port'));
            if (isValidServer(field(s, 'server').trim()) && isValidPort(sp) && sm.length > 0 &&
              isValidSsPassword(sm, field(s, 'password'))) {
              return true;
            }
          }
        }
        // sing-box JSON：outbounds / endpoints 里至少一个内核认识的节点/端点（含 wireguard、tailscale 等端点）
        const arrs: Object[] = [];
        const obRaw: Object | undefined = obj['outbounds'];
        if (obRaw !== undefined && obRaw !== null && Array.isArray(obRaw)) {
          const arr: Object[] = obRaw as Object[];
          for (let i = 0; i < arr.length; i++) {
            arrs.push(arr[i]);
          }
        }
        const epRaw: Object | undefined = obj['endpoints'];
        if (epRaw !== undefined && epRaw !== null && Array.isArray(epRaw)) {
          const arr: Object[] = epRaw as Object[];
          for (let i = 0; i < arr.length; i++) {
            arrs.push(arr[i]);
          }
        }
        for (let i = 0; i < arrs.length; i++) {
          const o: Record<string, Object> | undefined = jsonObject(arrs[i]);
          if (o === undefined) {
            continue;
          }
          const tp: string = field(o, 'type').trim().toLowerCase();
          const tg: string = field(o, 'tag').trim();
          if (tp.length === 0 || tg.length === 0) {
            continue;
          }
          // 只把内核真正认识的节点/端点类型算作有效内容；
          // 旧实现用黑名单只排除几个组类型，type=totally-unknown 也会被放行，
          // 写进 provider 后内核解析整份 provider 失败。
          if (PROVIDER_KNOWN_TYPES.indexOf(tp) < 0) {
            continue;
          }
          return true;
        }
      }
    } catch (e) {
      // 不是合法 JSON：继续按链接 / YAML 判断
    }
  }
  if (hasProviderLink(text)) {
    return true;
  }
  if (text.indexOf('://') < 0) {
    try {
      const compact: string = text.split('\n').join('').split('\r').join('').split(' ').join('');
      if (hasProviderLink(decodeUtf8Bytes(compact))) {
        return true;
      }
    } catch (e) {
      // 不是 base64
    }
  }
  return looksLikeClashProxies(text);
}
