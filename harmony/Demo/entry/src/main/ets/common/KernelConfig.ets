import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { resourceManager } from '@kit.LocalizationKit';
// 迁移时必须留在 filesDir 根目录的主进程状态文件
import { VPN_DESIRED_FILE, UI_BG_FILE } from './VpnState';

const RULES_DIR_NAME: string = 'abc';
const CONFIG_NAME: string = 'config.json';
const VPN_CONFIG_NAME: string = 'vpn-config.json';
export const VPN_ACTIVE_NAME: string = 'vpn-active.json';
/** VPN 模式下替代 type=local 的 UDP DNS（内建解析器走 socket，能绑到物理网卡） */
const VPN_FALLBACK_DNS: string = '223.5.5.5';
const KERNEL_LOG_NAME: string = 'kernel.log';
const LOG_LEVEL_NAME: string = 'log-level.json';
const LOG_LEVELS: string[] = ['trace', 'debug', 'info', 'warn', 'error', 'fatal', 'panic'];

/** Keep the app's Clash controller separate from the user's API and inbound listeners. */
export function vpnClashController(text: string): string {
  const config: Record<string, Object> = JSON.parse(text) as Record<string, Object>;
  const occupied: number[] = [];
  const sections: string[] = ['services', 'inbounds'];
  for (let i = 0; i < sections.length; i++) {
    const entries: Object[] = (config[sections[i]] as Object[]) ?? [];
    for (let k = 0; k < entries.length; k++) {
      const entry: Record<string, Object> = entries[k] as Record<string, Object>;
      const value: Object = entry['listen_port'];
      if (typeof value === 'number') { occupied.push(value as number); }
    }
  }
  for (let port = 9090; port <= 10090; port++) {
    if (occupied.indexOf(port) < 0) { return '127.0.0.1:' + port; }
  }
  throw new Error('没有可用的本机统计端口');
}

export function vpnClashApiBase(filesDir: string): string {
  try {
    const config: Record<string, Object> = JSON.parse(fs.readTextSync(filesDir + '/' + VPN_ACTIVE_NAME)) as Record<string, Object>;
    const exp: Record<string, Object> = config['experimental'] as Record<string, Object>;
    const api: Record<string, Object> = exp['clash_api'] as Record<string, Object>;
    const controller: string = api['external_controller'] as string;
    if (/^127\.0\.0\.1:[0-9]+$/.test(controller)) { return 'http://' + controller; }
  } catch (e) { /* No derived VPN config yet. */ }
  return 'http://127.0.0.1:9090';
}

interface LogOptions {
  level?: string;
  timestamp?: boolean;
  output?: string;
  disabled?: boolean;
}

interface ConfigShape {
  // sing-box 的 Log 是 *LogOptions，JSON 里 "log": null 是合法写法
  log?: LogOptions | null;
}

function exists(path: string): boolean {
  try {
    return fs.accessSync(path);
  } catch (e) {
    return false;
  }
}

function ensureDir(path: string): void {
  if (!exists(path)) {
    fs.mkdirSync(path, true);
  }
}

function writeBytes(path: string, content: Uint8Array): void {
  const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(file.fd, content.buffer);
  } finally {
    fs.closeSync(file);
  }
}

function writeBytesAtomic(path: string, content: Uint8Array): void {
  const tmp: string = path + '.tmp';
  const file = fs.openSync(tmp, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(file.fd, content.buffer);
  } finally {
    fs.closeSync(file);
  }
  try {
    fs.renameSync(tmp, path);
  } catch (e) {
    try {
      fs.unlinkSync(path);
    } catch (e2) {
      // 目标不存在
    }
    fs.renameSync(tmp, path);
  }
}

function writeText(path: string, text: string): void {
  // 配置写完立刻会被扩展进程读走，TRUNC 覆盖期间读到半截会让内核启动失败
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
    try {
      fs.unlinkSync(path);
    } catch (e2) {
      // 目标不存在
    }
    fs.renameSync(tmp, path);
  }
}

function fillPlaceholders(text: string, filesDir: string): string {
  const rulesDir: string = filesDir + '/' + RULES_DIR_NAME;
  return text.split('__RULES_DIR__').join(rulesDir).split('__FILES_DIR__').join(filesDir);
}

/** 逐字节比较磁盘上的规则集与随包内容（大小已相等才调用） */
function ruleContentEquals(dest: string, raw: Uint8Array): boolean {
  try {
    const rf = fs.openSync(dest, fs.OpenMode.READ_ONLY);
    try {
      const buf: ArrayBuffer = new ArrayBuffer(raw.byteLength);
      const read: number = fs.readSync(rf.fd, buf, { offset: 0, length: raw.byteLength });
      if (read !== raw.byteLength) {
        return false;
      }
      const existing: Uint8Array = new Uint8Array(buf, 0, read);
      for (let i = 0; i < raw.byteLength; i++) {
        if (existing[i] !== raw[i]) {
          return false;
        }
      }
      return true;
    } finally {
      fs.closeSync(rf);
    }
  } catch (e) {
    return false;
  }
}

function syncRules(mgr: resourceManager.ResourceManager, filesDir: string): void {
  const rulesDir: string = filesDir + '/' + RULES_DIR_NAME;
  ensureDir(rulesDir);
  let ruleNames: string[] = [];
  try {
    ruleNames = mgr.getRawFileListSync(RULES_DIR_NAME);
  } catch (e) {
    ruleNames = [];
  }
  for (let i = 0; i < ruleNames.length; i++) {
    const name: string = ruleNames[i];
    // 单条规则集失败只跳过该条：旧实现一条失败就抛出，整轮同步中断，
    // 内核启动时缺规则集会直接报配置错误
    try {
      const dest: string = rulesDir + '/' + name;
      const raw: Uint8Array = mgr.getRawFileContentSync(RULES_DIR_NAME + '/' + name);
      // 旧实现「不存在才写」：应用升级后随包规则内容更新不会刷新，
      // 首次写失败留下截断文件后还会被 exists() 永久当成有效。
      // 旧旧实现按字节数比对：同长度的规则更新（.srs 二进制改动很常见）不会刷新。
      // 这里大小相同再逐字节比较，不同才原子覆盖。
      let same: boolean = false;
      try {
        if (fs.statSync(dest).size === raw.byteLength) {
          same = ruleContentEquals(dest, raw);
        }
      } catch (e) {
        same = false;
      }
      if (!same) {
        writeBytesAtomic(dest, raw);
      }
    } catch (e) {
      // 单条失败：下次启动再重试，不阻塞其他规则与内核启动
    }
  }
}

/**
 * 内核日志级别：用户在日志页 ⋮ → 内核级别 里选，存到 files/log-level.json。
 * 没设置过时默认 info（trace/debug 在手机上会写出上百 MB，实测 104 MB）。
 */
export function getKernelLogLevel(filesDir: string): string {
  try {
    const raw: string = fs.readTextSync(filesDir + '/' + LOG_LEVEL_NAME);
    const obj: Record<string, string> = JSON.parse(raw) as Record<string, string>;
    const lv: string = obj['level'] ?? '';
    if (LOG_LEVELS.indexOf(lv) >= 0) {
      return lv;
    }
  } catch (e) {
    // 没设置过
  }
  return 'info';
}

export function setKernelLogLevel(filesDir: string, level: string): void {
  writeText(filesDir + '/' + LOG_LEVEL_NAME, '{"level":"' + level + '"}');
}

/**
 * 把内核日志落到沙箱文件里：
 * - 界面进程可以直接按字节范围读，VPN 扩展进程写的日志也看得到；
 * - 级别从 log-level.json 读，默认 info，可在日志页切换；
 * - 用文件输出后 sing-box 不会再往 stderr 重复写一份。
 */
export function withKernelLog(text: string, filesDir: string): string {
  try {
    const obj: ConfigShape = JSON.parse(text) as ConfigShape;
    // "log": null 是 sing-box 的合法写法（Log 是 *LogOptions）。
    // 旧实现只判 undefined → 拿到 null 后给 logOpt.level 赋值抛 TypeError，
    // 被 catch 吞掉返回原始文本 → kernel.log 输出/disabled 设置全部失效。
    const rawLog: LogOptions | null | undefined = obj.log;
    const logOpt: LogOptions = rawLog === undefined || rawLog === null ? {} : rawLog;
    logOpt.level = getKernelLogLevel(filesDir);
    logOpt.output = filesDir + '/' + KERNEL_LOG_NAME;
    // 外部导入的配置常带 "disabled": true；界面日志页与排障都依赖 kernel.log，统一打开
    logOpt.disabled = false;
    obj.log = logOpt;
    return JSON.stringify(obj, null, 2);
  } catch (e) {
    return text;
  }
}

/**
 * 本地内核模式的运行时规范化：
 *  - clash_api.external_controller 固定 127.0.0.1:9090（界面固定按这个地址采集数据）
 *  - 清空 clash_api.secret：界面/扩展发请求不带 Authorization，留着会让所有本地 API 返回 401，
 *    连健康探针都会被判成「内核无响应」→ 触发自愈循环
 *  - cache_file 指向内核目录（导入配置里常是 Windows 绝对路径，手机上必然打不开）
 * 之前这些只在 VPN 路径（buildVpnConfigFromActive）里做，本地回退内核跑的是原始配置。
 */
function normalizeLocalConfig(text: string, filesDir: string): string {
  try {
    const obj: Record<string, Object> = JSON.parse(text) as Record<string, Object>;
    const expRaw: Object | undefined = obj['experimental'];
    const expObj: Record<string, Object> = (expRaw !== undefined && expRaw !== null)
      ? expRaw as Record<string, Object> : {};
    const apiRaw: Object | undefined = expObj['clash_api'];
    const apiObj: Record<string, Object> = (apiRaw !== undefined && apiRaw !== null)
      ? apiRaw as Record<string, Object> : {};
    apiObj['external_controller'] = '127.0.0.1:9090';
    apiObj['secret'] = '';
    expObj['clash_api'] = apiObj;
    const cacheRaw: Object | undefined = expObj['cache_file'];
    const cacheObj: Record<string, Object> = (cacheRaw !== undefined && cacheRaw !== null)
      ? cacheRaw as Record<string, Object> : {};
    cacheObj['enabled'] = true;
    cacheObj['path'] = filesDir + '/cache.db';
    expObj['cache_file'] = cacheObj;
    obj['experimental'] = expObj;
    return JSON.stringify(obj, null, 2);
  } catch (e) {
    return text;
  }
}

/**
 * 裁剪内核日志：保留最后 keepBytes 字节（从整行开始），避免把日志页正在看的内容一刀切没。
 *
 * 【调用时机是硬约束】只允许在内核「未运行」时调用；running=true 时直接返回、不写盘。
 * 原因：内核以 O_APPEND 长期持有 kernel.log 的 fd，而本实现是「写 .tmp → rename 覆盖」。
 * rename 只把目录项指到新 inode，内核手里的 fd 仍然指向被替换掉的旧 inode，
 * 它之后所有输出都写进那个已无名的旧文件；界面按路径读到的新文件里只剩我们写进去的尾部，
 * 于是日志表现为「回退 / 消失」，运行期输出再也看不到。
 * 所以裁剪固定为「启动内核前一次 + 停止内核后一次」，运行中一律不裁。
 */
export function trimRuntimeLog(path: string, maxBytes: number, keepBytes: number, running: boolean = false): void {
  if (running) {
    // 内核在跑：O_APPEND 的 fd 还挂在旧 inode 上，rename 后新日志文件收不到内核输出
    return;
  }
  try {
    const size: number = fs.statSync(path).size;
    if (size <= maxBytes) {
      return;
    }
    let keep: number = keepBytes;
    if (keep > size) {
      keep = size;
    }
    const start: number = size - keep;
    const rf = fs.openSync(path, fs.OpenMode.READ_ONLY);
    let text: string = '';
    try {
      const buf: ArrayBuffer = new ArrayBuffer(keep);
      const read: number = fs.readSync(rf.fd, buf, { offset: start, length: keep });
      // 按实际读取长度解码：短读时缓冲区尾部是 0，会解出一串 \u0000
      text = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf, 0, read));
    } finally {
      fs.closeSync(rf);
    }
    // 从第一个换行处开始，避免留下半行/半个 UTF-8 字符
    const nl: number = text.indexOf('\n');
    if (nl >= 0) {
      text = text.substring(nl + 1);
    }
    const wf = fs.openSync(path, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(wf.fd, text);
    } finally {
      fs.closeSync(wf);
    }
  } catch (e) {
    // 日志裁剪失败不影响主流程
  }
}

/** 单个日志文件的裁剪阈值：超过 max 就只保留尾部 keep 字节 */
export interface LogLimit {
  name: string;
  max: number;
  keep: number;
}

/**
 * 各日志的长度上限集中在这里，免得再出现「某个文件一直涨、没人裁」。
 * 单位字节。取舍依据：
 * - kernel.log 是日志页正在看的内容，留 4 MB 够翻很久，界面每 500ms 读一次也不至于卡；
 * - kernel.prev.log 只是上一次会话的尾巴，2 MB 足够定位「上一轮为什么挂」；
 * - vpn-test.log 是扩展自己的取证日志，1 MB 远够用；
 * - warp-trace.log 是 MASQUE 每步一条的追踪，一次排查就能写十几万行，压到 512 KB。
 */
export const LOG_LIMITS: LogLimit[] = [
  { name: 'kernel.log', max: 4 * 1024 * 1024, keep: 512 * 1024 },
  { name: 'kernel.prev.log', max: 2 * 1024 * 1024, keep: 256 * 1024 },
  { name: 'go-stderr.log', max: 1024 * 1024, keep: 128 * 1024 },
  { name: 'vpn-test.log', max: 1024 * 1024, keep: 256 * 1024 },
  { name: 'vpn-test.log.1', max: 1024 * 1024, keep: 256 * 1024 },
  { name: 'warp-trace.log', max: 512 * 1024, keep: 128 * 1024 }
];

/**
 * 按表裁剪一个目录下的日志。
 * running=true 时只裁 warp-trace.log：它是 Go 侧 trace() 每次 OpenFile/Close 追加的，
 * 没有长期持有的 fd，运行期裁剪不会出现「写进已删除 inode」的问题；
 * 其余文件（kernel.log / go-stderr.log）内核长期持有 fd，运行中一律不碰。
 */
export function trimLogsByTable(dir: string, running: boolean = false): void {
  if (dir.length === 0) {
    return;
  }
  for (let i = 0; i < LOG_LIMITS.length; i++) {
    const it: LogLimit = LOG_LIMITS[i];
    if (running && it.name !== 'warp-trace.log') {
      continue;
    }
    trimRuntimeLog(dir + '/' + it.name, it.max, it.keep, false);
  }
}

/** cache.db 是 bbolt，删条目不会缩文件；超过阈值时在「内核未运行」阶段直接删掉重建 */export function trimCacheFile(path: string, maxBytes: number): void {
  try {
    if (fs.statSync(path).size > maxBytes) {
      fs.unlinkSync(path);
    }
  } catch (e) {
    // 文件不存在
  }
}

/**
 * 启动前清理过大的日志，避免界面每 500ms 读几十 MB 的老日志。
 * 调用点全部在「启动内核之前」，内核还没拿到日志 fd，裁剪是安全的。
 */
export function trimKernelLogs(filesDir: string): void {
  // 每次启动都从干净的日志开始：上一次的留一份 kernel.prev.log，避免日志页里叠出多份"启动块"
  const current: string = filesDir + '/' + KERNEL_LOG_NAME;
  try {
    if (fs.accessSync(current)) {
      const file = fs.openSync(current, fs.OpenMode.READ_ONLY);
      const size: number = fs.statSync(file.fd).size;
      fs.closeSync(file);
      if (size > 0) {
        try {
          fs.unlinkSync(filesDir + '/kernel.prev.log');
        } catch (e) {
          // 旧备份不存在
        }
        fs.renameSync(current, filesDir + '/kernel.prev.log');
        // 上一次会话可能跑了很久，备份也裁到 256 KB，别把上一份 100 MB 日志一直留着
        // 显式 running=false：这里始终是启动前，内核尚未持有 fd
        trimRuntimeLog(filesDir + '/kernel.prev.log', 2 * 1024 * 1024, 256 * 1024, false);
      }
    }
  } catch (e) {
    // 清理失败不影响启动
  }
  trimRuntimeLog(filesDir + '/go-stderr.log', 1024 * 1024, 128 * 1024, false);
}

/**
 * 把随 HAP 打包的配置与规则集落到 App 沙箱。
 * 普通内核配置：首次写入后复用（手机上可编辑）。
 * VPN 配置：每次覆盖，保证和 HAP 内的一致。
 */
export function prepareKernelConfig(filesDir: string, mgr: resourceManager.ResourceManager,
  configName: string = CONFIG_NAME): string {
  syncRules(mgr, filesDir);

  const configPath: string = filesDir + '/' + (configName.length > 0 ? configName : CONFIG_NAME);
  if (!exists(configPath)) {
    const raw: Uint8Array = mgr.getRawFileContentSync(CONFIG_NAME);
    const text: string = util.TextDecoder.create('utf-8').decodeToString(raw);
    writeText(configPath, fillPlaceholders(text, filesDir));
  }

  const vpnPath: string = filesDir + '/' + VPN_CONFIG_NAME;
  const rawVpn: Uint8Array = mgr.getRawFileContentSync(VPN_CONFIG_NAME);
  const textVpn: string = util.TextDecoder.create('utf-8').decodeToString(rawVpn);
  writeText(vpnPath, fillPlaceholders(textVpn, filesDir));

  // 本地内核也做同样的运行时规范化（clash_api 固定 9090、清 secret、cache_file 路径）：
  // 之前只有 VPN 派生路径做了，本地回退 + 导入配置时界面/自愈用的 9090 接口全部失效。
  let text: string = fs.readTextSync(configPath);
  text = normalizeLocalConfig(text, filesDir);
  return withKernelLog(text, filesDir);
}

/** 本机代理模式沿用完整配置，只关闭需要系统 VPN/TUN 的入站。原始订阅不修改。 */
export function proxyOnlyConfig(text: string): string {
  const config: Record<string, Object> = JSON.parse(text) as Record<string, Object>;
  const inbounds: Record<string, Object>[] = (config['inbounds'] as Record<string, Object>[]) ?? [];
  config['inbounds'] = inbounds.filter((inbound: Record<string, Object>) => inbound['type'] !== 'tun');
  if ((config['inbounds'] as Object[]).length === 0) {
    const fallback: Record<string, Object> = JSON.parse('{"type":"mixed","tag":"mixed-in","listen":"127.0.0.1","listen_port":7890}') as Record<string, Object>;
    config['inbounds'] = [fallback];
  }
  const exp: Record<string, Object> = (config['experimental'] as Record<string, Object>) ?? {};
  const api: Record<string, Object> = (exp['clash_api'] as Record<string, Object>) ?? {};
  api['external_controller'] = vpnClashController(JSON.stringify(config));
  exp['clash_api'] = api; config['experimental'] = exp;
  return JSON.stringify(config);
}

/**
 * 生成 VPN 扩展用的配置：以「当前激活的配置」为底，把入站换成 tun（file_descriptor 由扩展填）。
 *
 * 旧实现固定读随包的 vpn-config.json，导致切换配置、用订阅配置时 VPN 模式用的还是老配置。
 * 现在统一从激活配置派生，配置/订阅在 VPN 模式下同样生效。
 */
export function buildVpnConfigFromActive(filesDir: string, mgr: resourceManager.ResourceManager,
  configName: string): string {
  const activePath: string = filesDir + '/' + (configName.length > 0 ? configName : CONFIG_NAME);
  let baseText: string = '';
  if (exists(activePath)) {
    baseText = fs.readTextSync(activePath);
  } else {
    const raw: Uint8Array = mgr.getRawFileContentSync(CONFIG_NAME);
    baseText = fillPlaceholders(util.TextDecoder.create('utf-8').decodeToString(raw), filesDir);
  }
  // 兼容旧版本生成的配置：规则集路径还在 files/abc，迁移到 files/<kernel>/abc 后要改过来
  const parentDir: string = filesDir.substring(0, filesDir.lastIndexOf('/'));
  if (parentDir.length > 0) {
    baseText = baseText.split(parentDir + '/abc').join(filesDir + '/abc');
  }
  // 外部导入的配置（比如 Windows 版）里 rule_set 用的是本机绝对路径，
  // 在手机上必然不存在：统一改指向当前内核目录下的 abc。
  const rulesDir: string = filesDir + '/abc';
  baseText = baseText.replace(/"path":\s*"[^"]*\{tag\}\.srs"/g, '"path": "' + rulesDir + '/{tag}.srs"');
  baseText = baseText.replace(/"path":\s*"[^"]*\{tag\}\.json"/g, '"path": "' + rulesDir + '/{tag}.json"');
  // 只改「规则集」：.srs 一律归位；.json 只处理外部绝对路径（Windows 盘符），
  // 否则会把 providers 的 xxx.nodes.json 也错改到 abc/ 下。
  baseText = baseText.replace(/"path":\s*"[^"]*[\/\\]([^"\/\\]+\.srs)"/g, '"path": "' + rulesDir + '/$1"');
  baseText = baseText.replace(/"path":\s*"[A-Za-z]:[\/\\][^"]*[\/\\]([^"\/\\]+\.json)"/g,
    '"path": "' + rulesDir + '/$1"');

  const rawVpn: Uint8Array = mgr.getRawFileContentSync(VPN_CONFIG_NAME);
  const vpnText: string = fillPlaceholders(util.TextDecoder.create('utf-8').decodeToString(rawVpn), filesDir);

  // 外部导入的配置常见问题：数组/对象末尾多余逗号、字段拼写错误。
  // 先尝试原样解析，失败就修一遍常见语法问题再解析（避免整份配置被静默丢弃）。
  let baseObj: Record<string, Object>;
  try {
    baseObj = JSON.parse(baseText) as Record<string, Object>;
  } catch (e0) {
    let repaired: string = baseText;
    repaired = repaired.replace(/,\s*([\]}])/g, '$1');
    repaired = repaired.replace(/udp_disable_doma\+_unmapping/g, 'udp_disable_domain_unmapping');
    repaired = repaired.split('\u001b').join('');
    baseObj = JSON.parse(repaired) as Record<string, Object>;
    baseText = repaired;
  }
  const vpnObj: Record<string, Object> = JSON.parse(vpnText) as Record<string, Object>;
  const vpnInbounds: Object[] = (vpnObj['inbounds'] as Object[]) ?? [];
  const activeInbounds: Object[] = (baseObj['inbounds'] as Object[]) ?? [];

  // tun 入站放最前，其余入站从激活配置里搬（跳过原有的 tun）
  const merged: Object[] = [];
  for (let i = 0; i < vpnInbounds.length; i++) {
    const o: Record<string, Object> = vpnInbounds[i] as Record<string, Object>;
    const t: string = o['type'] === undefined ? '' : o['type'].toString();
    if (t === 'tun') {
      merged.push(o);
    }
  }
  const before: number = merged.length;
  for (let i = 0; i < activeInbounds.length; i++) {
    const o: Record<string, Object> = activeInbounds[i] as Record<string, Object>;
    const t: string = o['type'] === undefined ? '' : o['type'].toString();
    if (t === 'tun') {
      continue;
    }
    merged.push(o);
  }
  if (merged.length === before) {
    // 激活配置没有可用入站时，退回随包 vpn-config.json 里的 non-tun 入站
    for (let i = 0; i < vpnInbounds.length; i++) {
      const o: Record<string, Object> = vpnInbounds[i] as Record<string, Object>;
      const t: string = o['type'] === undefined ? '' : o['type'].toString();
      if (t !== 'tun') {
        merged.push(o);
      }
    }
  }
  baseObj['inbounds'] = merged;

  // ---- VPN 模式下的两处必须改动 ----
  // 1) auto_detect_interface = true
  //    sing-box 只有在这个开关打开时，才会给每个出站 socket 调
  //    PlatformInterface.AutoDetectInterfaceControl（我们用 OH_NetConn_BindSocket
  //    把 socket 绑到 VPN 建立前抓到的物理网卡）。关掉的话内核自己的出站连接会再次
  //    进入 tun，形成「节点IP → direct → 又 inbound」的自环，协程和内存会疯长，
  //    节点也永远连不通（测速无延迟）。网络监视器使用 OHOS NetManager，避免 netlink。
  // 2) type=local 的 DNS 换成 UDP
  //    local 走系统 getaddrinfo，而 VPN 起来后系统 DNS 指向 VpnConfig.dnsAddresses，
  //    查询必然进 tun；这类由 libc 创建的 socket 不受平台绑定控制，会一直超时。
  //    换成 sing-box 自己建的 UDP DNS（能走平台的 socket 绑定）。
  const routeObj: Record<string, Object> = (baseObj['route'] as Record<string, Object>) ?? {};
  routeObj['auto_detect_interface'] = true;
  baseObj['route'] = routeObj;

  const dnsObj: Record<string, Object> = (baseObj['dns'] as Record<string, Object>) ?? {};
  const servers: Object[] = (dnsObj['servers'] as Object[]) ?? [];
  const rewritten: Object[] = [];
  for (let i = 0; i < servers.length; i++) {
    const one: Record<string, Object> = servers[i] as Record<string, Object>;
    const type: string = one['type'] === undefined ? '' : one['type'].toString();
    if (type === 'local') {
      const udp: Record<string, Object> = {};
      const keys: string[] = Object.keys(one);
      for (let k = 0; k < keys.length; k++) {
        const key: string = keys[k];
        if (key === 'server_port') {
          continue;
        }
        udp[key] = one[key];
      }
      udp['type'] = 'udp';
      udp['server'] = VPN_FALLBACK_DNS;
      rewritten.push(udp);
    } else {
      rewritten.push(one);
    }
  }
  if (rewritten.length === 0) {
    // 配置没写 dns 段时内核会用系统解析器，VPN 起来后查询必然进 tun、全部超时。
    // 补一个内置 UDP DNS，并让 route.final 的域名解析走它。
    const fallback: Record<string, Object> = {};
    fallback['type'] = 'udp';
    fallback['tag'] = 'vpn-dns';
    fallback['server'] = VPN_FALLBACK_DNS;
    rewritten.push(fallback);
    dnsObj['final'] = 'vpn-dns';
  }
  dnsObj['servers'] = rewritten;
  baseObj['dns'] = dnsObj;

  // 3) 保证 clash_api 存在：节点延迟、连接列表、流量统计都靠它。
  //    外部导入的配置经常没有 experimental.clash_api，缺了它界面就全是「—」。
  const expObj: Record<string, Object> = (baseObj['experimental'] as Record<string, Object>) ?? {};
  const apiObj: Record<string, Object> = (expObj['clash_api'] as Record<string, Object>) ?? {};
  // PR: 动态选一个不冲突的本机控制器端口；1.0.31: 仍要清掉导入配置里的 secret。
  apiObj['external_controller'] = vpnClashController(JSON.stringify(baseObj));
  // 外部导入的配置可能带 clash_api.secret：界面与扩展的本地 API 请求都不带 Authorization，
  // 留着它会让 /connections、/proxies 等全部 401 —— 健康探针把 401 当无响应 → 反复自愈重启。
  apiObj['secret'] = '';
  expObj['clash_api'] = apiObj;
  const cacheObj: Record<string, Object> = (expObj['cache_file'] as Record<string, Object>) ?? {};
  cacheObj['enabled'] = true;
  cacheObj['path'] = filesDir + '/cache.db';
  expObj['cache_file'] = cacheObj;
  baseObj['experimental'] = expObj;
  // 注意：上面所有改动都在 baseObj 上完成，这里统一序列化一次；
  // 不能在改 clash_api 之前就序列化，否则那些改动不会落盘。
  const finalText: string = JSON.stringify(baseObj, null, 2);
  writeText(filesDir + '/' + VPN_ACTIVE_NAME, finalText);
  return finalText;
}

// ===== 双内核：选择与数据目录 =====
export const KERNEL_FILE: string = 'kernel.json';
export const KERNEL_REF1ND: string = 'ref1nd';
export const KERNEL_OFFICIAL: string = 'official';

/** 当前选择的内核：ref1nd（默认，支持订阅）/ official */
export function getActiveKernel(filesDir: string): string {
  try {
    const raw: string = fs.readTextSync(filesDir + '/' + KERNEL_FILE);
    const obj: Record<string, string> = JSON.parse(raw) as Record<string, string>;
    if ((obj['kernel'] ?? '') === KERNEL_OFFICIAL) {
      return KERNEL_OFFICIAL;
    }
  } catch (e) {
    // 没设置过
  }
  return KERNEL_REF1ND;
}

export function setActiveKernel(filesDir: string, name: string): void {
  writeText(filesDir + '/' + KERNEL_FILE, JSON.stringify({ kernel: name }));
}

/** 某个内核的数据目录：files/ref1nd 或 files/official */
export function kernelDir(filesDir: string, name: string): string {
  const dir: string = filesDir + '/' + name;
  ensureDir(dir);
  return dir;
}

/** 旧版本把配置直接放在 files/ 根目录，升级时整体迁到 files/ref1nd/ */
export function migrateLegacyLayout(filesDir: string): void {
  const target: string = kernelDir(filesDir, KERNEL_REF1ND);
  const marker: string = target + '/.migrated';
  // 注意：不能因为 .migrated 存在就整个跳过。旧版「快速分支」只搬 4 个内核资产就写下了
  // .migrated，subscriptions.json / ui-settings.json / 自定义配置仍留在根目录，UI 看不到。
  // 现在每次启动都扫一遍根目录（幂等：目标已存在的跳过），把残余文件补搬过来。
  let names: string[] = [];
  try {
    names = fs.listFileSync(filesDir);
  } catch (e) {
    names = [];
  }
  let failed: boolean = false;
  for (let i = 0; i < names.length; i++) {
    const n: string = names[i];
    if (n === KERNEL_FILE || n === KERNEL_REF1ND || n === KERNEL_OFFICIAL) {
      continue;
    }
    // 原子写的临时文件（xxx.json.tmp 等）：迁移时扩展/看门狗可能正在写它们，
    // 搬走会让写入方 rename(tmp→path) ENOENT → 预算/日志写入失败。留给写入方自己收尾。
    if (n.endsWith('.tmp')) {
      continue;
    }
    // 主进程根目录状态文件不参与迁移：vpn-desired / ui-bg / recovery / ui-crash
    // 的读侧始终按 filesDir 根解析，搬进内核目录会导致「VPN 期望状态丢失、崩溃环保护失效」。
    // 自愈链路的状态文件（预算 / watchdog.log / vpn-selfheal.log）同样固定在根目录，
    // 界面、扩展、看门狗三方都按根目录读写，不能被迁移走。
    if (n === VPN_DESIRED_FILE || n === UI_BG_FILE || n === 'recovery.json' || n === 'ui-crash.log' ||
      n === 'watchdog.log' || n === 'vpn-selfheal.log' ||
      n === 'restart-budget-ui.json' || n === 'restart-budget-ext.json' || n === 'restart-budget-watchdog.json') {
      continue;
    }
    const src: string = filesDir + '/' + n;
    const dest: string = target + '/' + n;
    // 目标已存在（旧逻辑可能已搬过一部分）：不覆盖、不重复搬。
    // 旧实现只搬 4 个「内核资产」就写 .migrated，导致 subscriptions.json / 自定义配置 /
    // ui-settings.json 等永久留在根目录、UI（只读内核目录）再也看不到。
    // 现在统一遍历所有非白名单文件，逐个「目标不存在才搬」。
    if (exists(dest)) {
      continue;
    }
    try {
      fs.renameSync(src, dest);
      if (n === VPN_ACTIVE_NAME) {
        // 旧文件里的规则集路径指向迁移前的目录，删掉让启动时重新派生
        try {
          fs.unlinkSync(dest);
        } catch (e) {
          // 忽略
        }
      }
    } catch (e) {
      // 单个失败：保留标记不写，下次启动再试（旧实现照样写 ok，失败就永久丢了）
      failed = true;
    }
  }
  if (!failed) {
    writeText(marker, 'ok');
  }
}

/** 两套内核模块共用的 API 形状（libentry.so 与 libkernel_official.so 完全一致） */
export interface KernelApi {
  sbStart(configJson: string): string;
  sbStop(): string;
  sbIsRunning(): number;
  sbState(): number;
  sbLastLog(): string;
  sbLastError(): string;
  sbSetLogDir(dir: string): string;
  sbReadLog(): string;
  sbProbeTun(fd: number): string;
  sbCaptureNet(): number;
  sbRecaptureNet(): string;
  sbBindSocket(fd: number): number;
  sbStats(): string;
  sbVersion(): string;
  sbTunnels(): string;
  sbMemTop(): string;
  /** WARP 匿名注册（异步）：返回 "" 表示已启动 */
  sbWarpGenerateMasque(): string;
  /** 轮询 WARP 状态，JSON */
  sbWarpPoll(): string;
  /** 复位 WARP 状态 */
  sbWarpReset(): string;
}

/**
 * 迁移/切内核后修一次旧路径：旧版本配置里写死的是 files/abc、files/providers、files/cache.db，
 * 现在数据在 files/<kernel>/ 下，不改就会「找不到规则集 / 找不到节点文件」。
 */
export function fixLegacyPaths(filesDir: string): void {
  const idx: number = filesDir.lastIndexOf('/');
  if (idx <= 0) {
    return;
  }
  const parent: string = filesDir.substring(0, idx);
  const legacy: string[] = [parent + '/abc', parent + '/providers', parent + '/cache.db'];
  const current: string[] = [filesDir + '/abc', filesDir + '/providers', filesDir + '/cache.db'];
  let names: string[] = [];
  try {
    names = fs.listFileSync(filesDir);
  } catch (e) {
    return;
  }
  for (let i = 0; i < names.length; i++) {
    const n: string = names[i];
    if (!n.endsWith('.json')) {
      continue;
    }
    try {
      const p: string = filesDir + '/' + n;
      let text: string = fs.readTextSync(p);
      let changed: boolean = false;
      for (let k = 0; k < legacy.length; k++) {
        // 旧实现是无边界子串替换：files/providers_v2 会被误改到 files/ref1nd/providers_v2。
        // 按路径段边界判断（前后必须是引号/斜杠/空格/字符串头尾）。
        const parts: string[] = text.split(legacy[k]);
        if (parts.length > 1) {
          let joined: string = parts[0];
          for (let p = 1; p < parts.length; p++) {
            const prev: string = parts[p - 1];
            const next: string = parts[p];
            const chBefore: string = prev.length === 0 ? '' : prev.charAt(prev.length - 1);
            const chAfter: string = next.length === 0 ? '' : next.charAt(0);
            const okBefore: boolean = chBefore === '' || chBefore === '"' || chBefore === ' ' || chBefore === '\\';
            const okAfter: boolean = chAfter === '' || chAfter === '/' || chAfter === '"' || chAfter === ' '
              || chAfter === '\\';
            joined += (okBefore && okAfter ? current[k] : legacy[k]) + next;
          }
          if (joined !== text) {
            text = joined;
            changed = true;
          }
        }
      }
      if (changed) {
        writeText(p, text);
      }
    } catch (e) {
      // 单个文件失败跳过
    }
  }
}
