import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { resourceManager } from '@kit.LocalizationKit';

const RULES_DIR_NAME: string = 'abc';
const CONFIG_NAME: string = 'config.json';
const VPN_CONFIG_NAME: string = 'vpn-config.json';
export const VPN_ACTIVE_NAME: string = 'vpn-active.json';
/** VPN 模式下替代 type=local 的 UDP DNS（内建解析器走 socket，能绑到物理网卡） */
const VPN_FALLBACK_DNS: string = '223.5.5.5';
const KERNEL_LOG_NAME: string = 'kernel.log';
const LOG_LEVEL_NAME: string = 'log-level.json';
const LOG_LEVELS: string[] = ['trace', 'debug', 'info', 'warn', 'error', 'fatal', 'panic'];

interface LogOptions {
  level?: string;
  timestamp?: boolean;
  output?: string;
  disabled?: boolean;
}

interface ConfigShape {
  log?: LogOptions;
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

function writeText(path: string, text: string): void {
  const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(file.fd, text);
  } finally {
    fs.closeSync(file);
  }
}

function fillPlaceholders(text: string, filesDir: string): string {
  const rulesDir: string = filesDir + '/' + RULES_DIR_NAME;
  return text.split('__RULES_DIR__').join(rulesDir).split('__FILES_DIR__').join(filesDir);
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
    const dest: string = rulesDir + '/' + name;
    if (!exists(dest)) {
      writeBytes(dest, mgr.getRawFileContentSync(RULES_DIR_NAME + '/' + name));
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
    const logOpt: LogOptions = obj.log !== undefined ? obj.log : {};
    logOpt.level = getKernelLogLevel(filesDir);
    logOpt.output = filesDir + '/' + KERNEL_LOG_NAME;
    obj.log = logOpt;
    return JSON.stringify(obj, null, 2);
  } catch (e) {
    return text;
  }
}

/**
 * 运行中裁剪日志：sing-box 用 O_APPEND 打开日志文件，
 * 把文件重写/截断后它下一次写仍然落在新的文件尾，fd 不会失效。
 * 保留最后 keepBytes 字节（从整行开始），避免把日志页正在看的内容一刀切没。
 */
export function trimRuntimeLog(path: string, maxBytes: number, keepBytes: number): void {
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
      fs.readSync(rf.fd, buf, { offset: start, length: keep });
      text = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf));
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

/** cache.db 是 bbolt，删条目不会缩文件；超过阈值时在「内核未运行」阶段直接删掉重建 */
export function trimCacheFile(path: string, maxBytes: number): void {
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
        trimRuntimeLog(filesDir + '/kernel.prev.log', 2 * 1024 * 1024, 256 * 1024);
      }
    }
  } catch (e) {
    // 清理失败不影响启动
  }
  trimRuntimeLog(filesDir + '/go-stderr.log', 1024 * 1024, 128 * 1024);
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

  return withKernelLog(fs.readTextSync(configPath), filesDir);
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
  //    节点也永远连不通（测速无延迟）。鸿蒙禁止 netlink，网络监视器已被
  //    route.DisableNetworkMonitor 关掉，开这个开关不会去订阅 netlink。
  // 2) type=local 的 DNS 换成 UDP
  //    local 走系统 getaddrinfo，而 VPN 起来后系统 DNS 指向 VpnConfig.dnsAddresses，
  //    查询必然进 tun；这类由 libc 创建的 socket 不受平台绑定控制，会一直超时。
  //    换成 sing-box 自己建的 UDP DNS（能走平台的 socket 绑定）。
  const routeObj: Record<string, Object> | undefined = baseObj['route'] as Record<string, Object>;
  if (routeObj !== undefined) {
    routeObj['auto_detect_interface'] = true;
  }

  const dnsObj: Record<string, Object> | undefined = baseObj['dns'] as Record<string, Object>;
  if (dnsObj !== undefined) {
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
    dnsObj['servers'] = rewritten;
  }

  const text: string = JSON.stringify(baseObj, null, 2);
  // 3) 保证 clash_api 存在：节点延迟、连接列表、流量统计都靠它。
  //    外部导入的配置经常没有 experimental.clash_api，缺了它界面就全是「—」。
  const expObj: Record<string, Object> = (baseObj['experimental'] as Record<string, Object>) ?? {};
  const apiObj: Record<string, Object> = (expObj['clash_api'] as Record<string, Object>) ?? {};
  apiObj['external_controller'] = '127.0.0.1:9090';
  expObj['clash_api'] = apiObj;
  const cacheObj: Record<string, Object> = (expObj['cache_file'] as Record<string, Object>) ?? {};
  cacheObj['enabled'] = true;
  cacheObj['path'] = filesDir + '/cache.db';
  expObj['cache_file'] = cacheObj;
  baseObj['experimental'] = expObj;
  // 注意：text 是在上面序列化的，这里必须重新序列化一次，否则 clash_api 等改动不会落盘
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
  try {
    if (exists(target + '/' + CONFIG_NAME)) {
      return;
    }
  } catch (e) {
    // 继续迁移
  }
  let names: string[] = [];
  try {
    names = fs.listFileSync(filesDir);
  } catch (e) {
    names = [];
  }
  for (let i = 0; i < names.length; i++) {
    const n: string = names[i];
    if (n === KERNEL_FILE || n === KERNEL_REF1ND || n === KERNEL_OFFICIAL) {
      continue;
    }
    try {
      fs.renameSync(filesDir + '/' + n, target + '/' + n);
      if (n === VPN_ACTIVE_NAME) {
        // 旧文件里的规则集路径指向迁移前的目录，删掉让启动时重新派生
        try {
          fs.unlinkSync(target + '/' + n);
        } catch (e) {
          // 忽略
        }
      }
    } catch (e) {
      // 单个失败跳过
    }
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
        if (text.includes(legacy[k])) {
          text = text.split(legacy[k]).join(current[k]);
          changed = true;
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