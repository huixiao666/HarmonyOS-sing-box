import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { utf8LogTail, writeAllText, writeAllBytesView } from './AsyncControl';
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

/** 仅接受真正的 JSON 对象（排除 null、数组与原始值），其余返回 undefined。 */
function configRecord(value: Object | undefined): Record<string, Object> | undefined {
  if (value === undefined || value === null || typeof value !== 'object' || Array.isArray(value)) {
    return undefined;
  }
  return value as Record<string, Object>;
}

/** 取对象数组，顺带丢弃 null/数组/原始值等坏条目，避免后续逐项取字段时抛 TypeError。 */
function configRecords(value: Object | undefined): Record<string, Object>[] {
  const out: Record<string, Object>[] = [];
  if (value === undefined || value === null || !Array.isArray(value)) {
    return out;
  }
  const arr: Object[] = value as Object[];
  for (let i = 0; i < arr.length; i++) {
    const item: Record<string, Object> | undefined = configRecord(arr[i]);
    if (item !== undefined) {
      out.push(item);
    }
  }
  return out;
}

/**
 * 配置结构校验：`JSON.parse` 通过不代表能用。
 *
 * 编辑器只拦语法错误，所以 `[1,2,3]`、`null`、`{"inbounds":"x"}` 这类都能存进去；
 * 等到点「启动」时才在 proxyOnlyConfig 里抛 TypeError，用户只看到「启动异常」，
 * 既不知道是哪个字段坏了，也没有自愈路径。这里把校验前移到保存/启动两侧。
 *
 * 返回 '' 表示结构可用，否则返回一句可读的原因。
 */
export function validateKernelConfig(text: string): string {
  let parsed: Object;
  try {
    parsed = JSON.parse(text) as Object;
  } catch (e) {
    return 'JSON 语法错误：' + (e as Error).message;
  }
  if (parsed === null || parsed === undefined) {
    return '配置不能是 null';
  }
  // ArkTS 里 Array.isArray 对 Object 有效；非对象（数组/数字/字符串/布尔）一律拒绝
  if (Array.isArray(parsed)) {
    return '配置顶层必须是 JSON 对象（当前是数组）';
  }
  if (typeof parsed !== 'object') {
    return '配置顶层必须是 JSON 对象（当前是数字/字符串/布尔）';
  }
  const cfg: Record<string, Object> = parsed as Record<string, Object>;
  const inboundsRaw: Object | undefined = cfg['inbounds'];
  if (inboundsRaw !== undefined && inboundsRaw !== null) {
    if (Array.isArray(inboundsRaw)) {
      const arr: Object[] = inboundsRaw as Object[];
      for (let i = 0; i < arr.length; i++) {
        const item: Object = arr[i];
        if (item === null || item === undefined || Array.isArray(item) || typeof item !== 'object') {
          return 'inbounds[' + i.toString() + '] 必须是对象';
        }
        const rec: Record<string, Object> = item as Record<string, Object>;
        const ty: Object | undefined = rec['type'];
        // 内核要求 type 是 string：数字/对象/布尔 toString() 后非空，旧校验放行、启动 decode 失败。
        if (ty === undefined || ty === null || typeof ty !== 'string' || (ty as string).trim().length === 0) {
          return 'inbounds[' + i.toString() + '] 缺少 type';
        }
      }
    } else {
      return 'inbounds 必须是数组';
    }
  }
  const outboundsRaw: Object | undefined = cfg['outbounds'];
  if (outboundsRaw !== undefined && outboundsRaw !== null) {
    if (!Array.isArray(outboundsRaw)) {
      return 'outbounds 必须是数组';
    }
    const outArr: Object[] = outboundsRaw as Object[];
    for (let i = 0; i < outArr.length; i++) {
      const item: Object = outArr[i];
      if (item === null || item === undefined || Array.isArray(item) || typeof item !== 'object') {
        return 'outbounds[' + i.toString() + '] 必须是对象';
      }
    }
  }
  const expRaw: Object | undefined = cfg['experimental'];
  if (expRaw !== undefined && expRaw !== null &&
    (Array.isArray(expRaw) || typeof expRaw !== 'object')) {
    return 'experimental 必须是对象';
  }
  return '';
}

/** Keep the app's Clash controller separate from the user's API and inbound listeners. */
export function vpnClashController(text: string): string {
  // 入参是「待序列化/已序列化的配置文本」，来源包括用户导入的配置与内核回包。
  // 旧实现直接 JSON.parse 后按对象取值：非法 JSON 抛 SyntaxError、顶层是 null 抛 TypeError
  // （`null['services']`），两者都会冒到启动流程里，用户只看到「启动异常」。
  // 这里降级为「无占用」，退回默认 9090 —— 端口被占时由内核自己报错，比直接崩在这里更可诊断。
  let root: Object;
  try {
    root = JSON.parse(text) as Object;
  } catch (e) {
    return '127.0.0.1:9090';
  }
  if (root === null || root === undefined || Array.isArray(root)) {
    return '127.0.0.1:9090';
  }
  const config: Record<string, Object> = root as Record<string, Object>;
  const occupied: number[] = [];
  const sections: string[] = ['services', 'inbounds'];
  for (let i = 0; i < sections.length; i++) {
    const raw: Object | undefined = config[sections[i]];
    // 字段存在但不是数组（写成对象/字符串）时不能硬转，否则 entries.length 是 undefined，循环直接跳过但类型已错
    if (raw === undefined || raw === null || !Array.isArray(raw)) { continue; }
    const entries: Object[] = raw as Object[];
    for (let k = 0; k < entries.length; k++) {
      const entryRaw: Object = entries[k];
      if (entryRaw === null || entryRaw === undefined || Array.isArray(entryRaw)) { continue; }
      const entry: Record<string, Object> = entryRaw as Record<string, Object>;
      const value: Object = entry['listen_port'];
      if (typeof value === 'number') { occupied.push(value as number); }
    }
  }
  for (let port = 9090; port <= 10090; port++) {
    if (occupied.indexOf(port) < 0) { return '127.0.0.1:' + port; }
  }
  throw new Error('没有可用的本机统计端口');
}

/**
 * 校验派生 VPN 配置是否可信可用：JSON 对象、tun 入站、auto_detect_interface、
 * 带鉴权的回环 clash_api（secret 必须等于磁盘当前持久化值）、无 type=local DNS。
 * 旧版/半截/残留的 vpn-active.json 不应被扩展直接交给内核。
 */
export function vpnActiveConfigUsable(text: string, filesDir: string): boolean {
  try {
    const root: Record<string, Object> | undefined = configRecord(JSON.parse(text) as Object);
    if (root === undefined) {
      return false;
    }
    const exp: Record<string, Object> | undefined = configRecord(root['experimental']);
    if (exp === undefined) {
      return false;
    }
    const api: Record<string, Object> | undefined = configRecord(exp['clash_api']);
    if (api === undefined) {
      return false;
    }
    const ctrlObj: Object | undefined = api['external_controller'];
    const ctrl: string = ctrlObj === undefined || ctrlObj === null ? '' : ctrlObj.toString();
    if (!/^127\.0\.0\.1:[0-9]+$/.test(ctrl)) {
      return false;
    }
    const persisted: string = readClashSecret(filesDir);
    const secretObj: Object | undefined = api['secret'];
    const secret: string = secretObj === undefined || secretObj === null ? '' : secretObj.toString();
    if (persisted.length === 0 || secret !== persisted) {
      return false;
    }
    const route: Record<string, Object> | undefined = configRecord(root['route']);
    if (route === undefined || route['auto_detect_interface'] !== true) {
      return false;
    }
    const inbounds: Record<string, Object>[] = configRecords(root['inbounds']);
    let hasTun: boolean = false;
    for (let i = 0; i < inbounds.length; i++) {
      const item: Record<string, Object> = inbounds[i];
      const ty: Object | undefined = item['type'];
      if (ty !== undefined && ty !== null && ty.toString() === 'tun') {
        hasTun = true;
        break;
      }
    }
    if (!hasTun) {
      return false;
    }
    const dns: Record<string, Object> | undefined = configRecord(root['dns']);
    if (dns !== undefined) {
      const servers: Record<string, Object>[] = configRecords(dns['servers']);
      for (let i = 0; i < servers.length; i++) {
        const ty: Object | undefined = servers[i]['type'];
        if (ty !== undefined && ty !== null && ty.toString() === 'local') {
          return false;
        }
      }
    }
    return true;
  } catch (e) {
    return false;
  }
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
    // 短写保护：规则集只写出一部分会被内核当成坏文件；按实际写入字节推进。
    writeAllBytesView(file.fd, content);
  } finally {
    fs.closeSync(file);
  }
}

let kernelWriteSeq: number = 0;

/**
 * 原子写公共实现：唯一临时名 + 写失败清理 + rename 失败改走备份恢复。
 * 旧实现固定 .tmp：并发写会互相截断；rename 失败时先 unlink 旧文件再重试，
 * 第二次 rename 失败会把原配置/vpn-active.json 永久删掉（VPN 扩展随即读到缺失/半截状态）。
 */
function atomicReplace(path: string, writeData: (fd: number) => void): void {
  kernelWriteSeq++;
  const tmp: string = path + '.tmp.' + Date.now().toString() + '.' + kernelWriteSeq.toString();
  let writeErr: Error | null = null;
  const file = fs.openSync(tmp, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    writeData(file.fd);
  } catch (e) {
    writeErr = e as Error;
  } finally {
    fs.closeSync(file);
  }
  if (writeErr !== null) {
    try { fs.unlinkSync(tmp); } catch (e2) { /* 临时文件可能未创建成功 */ }
    throw writeErr as Error;
  }
  try {
    fs.renameSync(tmp, path);
    return;
  } catch (e) {
    // 个别文件系统不允许 rename 覆盖：转备份恢复路径
  }
  const backup: string = path + '.bak.' + Date.now().toString() + '.' + kernelWriteSeq.toString();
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
      try { fs.renameSync(backup, path); } catch (e2) { /* 恢复失败备份仍保留，不删 */ }
    }
    try { fs.unlinkSync(tmp); } catch (e3) { /* 临时文件可能已移动 */ }
    const err: Error = e as Error;
    throw err;
  }
  if (backedUp) {
    try { fs.unlinkSync(backup); } catch (e) { /* 新文件已就位，备份清理失败不影响结果 */ }
  }
}

function writeBytesAtomic(path: string, content: Uint8Array): void {
  atomicReplace(path, (fd: number): void => {
    // 只写本视图的有效字节范围：直接传 content.buffer 会在视图不是整块缓冲时写入多余字节。
    writeAllBytesView(fd, content);
  });
}

function writeText(path: string, text: string): void {
  // 配置写完立刻会被扩展进程读走，TRUNC 覆盖期间读到半截会让内核启动失败；
  // 短写时 writeAllText 会继续写余量，最终字节数与 UTF-8 编码长度一致才返回。
  atomicReplace(path, (fd: number): void => {
    writeAllText(fd, text);
  });
}

function fillPlaceholders(text: string, filesDir: string): string {
  const rulesDir: string = filesDir + '/' + RULES_DIR_NAME;
  return text.split('__RULES_DIR__').join(rulesDir).split('__FILES_DIR__').join(filesDir);
}

/**
 * 把任意来源的规则集路径统一指到「当前内核目录」的 abc/ 下。
 *
 * 随包 config.json 曾被写成 /data/.../files/official/abc/{tag}.srs（作者手机上的「配置 1」），
 * 而默认内核目录是 files/ref1nd/abc —— 全新安装走本机代理时内核启动即报
 * `parse rule-set[0]: open .../official/abc/cn.srs: no such file`。
 * 这里与 buildVpnConfigFromActive 用同一套重写规则，保证本地 / VPN 两条路径一致。
 */
function rewriteRuleSetPaths(text: string, rulesDir: string): string {
  let out: string = text.replace(/"path":\s*"[^"]*\{tag\}\.srs"/g, '"path": "' + rulesDir + '/{tag}.srs"');
  out = out.replace(/"path":\s*"[^"]*\{tag\}\.json"/g, '"path": "' + rulesDir + '/{tag}.json"');
  // 外部导入配置里的绝对路径（如 Windows 盘符）也归位；只处理 .srs，避免误改 providers 的 *.nodes.json
  out = out.replace(/"path":\s*"[^"]*[\/\\]([^"\/\\]+\.srs)"/g, '"path": "' + rulesDir + '/$1"');
  // 外部导入配置里的 Windows 绝对路径 .json 规则集（geosite-*.json 之类）同样要归位。
  // 只认盘符开头，避免把 providers 的 xxx.nodes.json 也错改到 abc/ 下。
  out = out.replace(/"path":\s*"[A-Za-z]:[\/\\][^"]*[\/\\]([^"\/\\]+\.json)"/g,
    '"path": "' + rulesDir + '/$1"');
  return out;
}

export const CLASH_SECRET_FILE: string = 'clash-secret.json';

/**
 * 本地 Clash 控制 API 的访问密钥。
 *
 * 鸿蒙的 loopback 是全设备共享的：external_controller 不带 secret 时，同机任意应用都能
 * GET /connections（读到用户访问过的全部域名）、PUT /proxies、PATCH /configs。
 * 旧实现为了让界面请求不带 Authorization，主动把 secret 清空；这里改成「生成一次、
 * 写盘持久化、界面与扩展都带上」，不再用「无鉴权」换取「不会 401」。
 */
export function readClashSecret(dir: string): string {
  try {
    const obj: Record<string, string> = JSON.parse(fs.readTextSync(dir + '/' + CLASH_SECRET_FILE)) as Record<string, string>;
    const secret: string = obj['secret'] ?? '';
    if (/^[0-9a-f]{32,64}$/.test(secret)) {
      return secret;
    }
  } catch (e) {
    // 还没生成
  }
  return '';
}

export function ensureClashSecret(dir: string): string {
  const existing: string = readClashSecret(dir);
  if (existing.length > 0) {
    return existing;
  }
  // 首次生成可能同时发生在 UI 进程与 :vpn 扩展进程（UI 派生 vpn-active 的同时扩展启动/
  // 回退重建）。无锁时两边各自生成并原子覆盖，一个进程的配置里写 secretA、磁盘最终是
  // secretB → 控制 API 永久 401。用原子 mkdir(lock) 选主：拿锁者生成，另一进程短暂
  // 等待并读取最终值；只有锁超过租约（2500ms）才由单独的 reclaim 标记串行接管，
  // 避免活锁持有者写盘稍慢就被等待者误删，产生两个不同 secret。
  const lock: string = dir + '/' + CLASH_SECRET_FILE + '.lock';
  const reclaim: string = lock + '.reclaim';
  const staleLeaseMs: number = 2500;
  let locked: boolean = false;
  for (let attempt = 0; attempt < 12 && !locked; attempt++) {
    try {
      fs.mkdirSync(lock);
      locked = true;
    } catch (e) {
      const deadline: number = Date.now() + 300;
      while (Date.now() < deadline) {
        const winner: string = readClashSecret(dir);
        if (winner.length > 0) {
          return winner;
        }
      }
      // 串行化陈旧锁回收：拿不到 reclaim 就只等待；拿到后还必须二次确认租约过期。
      let canReclaim: boolean = false;
      try { fs.mkdirSync(reclaim); canReclaim = true; } catch (e2) { /* 另一个等待者正在回收 */ }
      if (canReclaim) {
        try {
          let ageMs: number = 0;
          try { ageMs = Date.now() - fs.statSync(lock).mtime * 1000; } catch (e3) { ageMs = 0; }
          if (ageMs > staleLeaseMs) {
            try { fs.rmdirSync(lock); } catch (e4) { /* 已被释放 */ }
          }
        } finally {
          try { fs.rmdirSync(reclaim); } catch (e5) { /* 标记清理失败下次仍可重试 */ }
        }
      }
    }
  }
  if (locked) {
    try {
      const again: string = readClashSecret(dir);
      if (again.length > 0) {
        return again;
      }
      const uuidA: string = util.generateRandomUUID(false).split('-').join('');
      const uuidB: string = util.generateRandomUUID(false).split('-').join('');
      const secret: string = uuidA + uuidB;
      writeText(dir + '/' + CLASH_SECRET_FILE, JSON.stringify({ secret: secret }));
    } finally {
      try { fs.rmdirSync(lock); } catch (e3) { /* 锁清理失败不覆盖主错误 */ }
    }
  }
  // 配置和请求头由不同进程消费：以磁盘最终持久化值为准，不返回可能已被覆盖的局部值。
  const finalSecret: string = readClashSecret(dir);
  if (finalSecret.length === 0) {
    throw new Error('Clash 鉴权密钥未能持久化，请检查应用存储空间');
  }
  return finalSecret;
}

/** 本地控制 API 的请求头（无密钥时返回空对象，行为与旧版一致） */
export function clashAuthHeader(dir: string): Record<string, string> {
  const header: Record<string, string> = {};
  const secret: string = readClashSecret(dir);
  if (secret.length > 0) {
    header['Authorization'] = 'Bearer ' + secret;
  }
  return header;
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
  if (LOG_LEVELS.indexOf(level) < 0) {
    throw new Error('不支持的内核日志级别');
  }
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
    const parsed: Object = JSON.parse(text) as Object;
    const obj: Record<string, Object> | undefined = configRecord(parsed);
    if (obj === undefined) {
      // 顶层不是 JSON 对象：原样返回，由 validateKernelConfig / 内核报错，别在这里二次破坏文本。
      return text;
    }
    // "log": null 是 sing-box 的合法写法（Log 是 *LogOptions）；但 "log":"warn" / 数字 / 数组
    // 既无法写入 level/output（旧实现赋值抛 TypeError 被 catch 吞掉 → 日志落盘全部失效），
    // 原样留给内核又会 decode 失败（cannot unmarshal string into LogOptions）。
    // 只有真正的 JSON 对象才保留其 timestamp 等既有字段，其余非法形态一律换成空对象。
    let logOpt: Record<string, Object> | undefined = configRecord(obj['log']);
    if (logOpt === undefined) {
      logOpt = {};
    }
    logOpt['level'] = getKernelLogLevel(filesDir);
    logOpt['output'] = filesDir + '/' + KERNEL_LOG_NAME;
    // 外部导入的配置常带 "disabled": true；界面日志页与排障都依赖 kernel.log，统一打开
    logOpt['disabled'] = false;
    obj['log'] = logOpt;
    return JSON.stringify(obj, null, 2);
  } catch (e) {
    return text;
  }
}

/*
 * 关于「要不要给内核设 experimental.debug.gc_percent」的结论：**不设**。
 *
 * 曾经试过 gc_percent=50（让 Go 堆增长 50% 就 GC，理论上降峰值），做了严格的
 * A/B 对照（两组都全新安装、同一份配置、同样加载 6 次请求后静置）：
 *
 *   gc_percent=50   : 主进程 RSS 172.6 MB 私有 66.0 MB | VPN RSS 112.2 MB 私有 44.4 MB
 *   gc_percent=100  : 主进程 RSS 169.4 MB 私有 68.0 MB | VPN RSS 114.7 MB 私有 47.2 MB
 *
 * 差异在噪声范围内，50 甚至略差。原因：这个应用的 Go 堆本来就只有 9~13 MB，
 * 而进程 RSS 有 110~180 MB —— 大头是 ArkTS VM、mmap 的 .so（libentry.so 73 MB +
 * libkernel_official.so 70 MB）和共享页，Go 堆怎么调都影响不到它们。
 *
 * 所以这里不注入任何 debug 段，保持内核默认行为（少一个可能出错的字段）。
 * 真正能降内存的是拆小 Index.ets（10,900 行、上百个 @State）或让 VPN 进程
 * 复用主进程的 ArkTS 代码，但那都是大改动，不是配置能解决的。
 */

/**
 * memory_limit 的合法单位表 —— 逐字对齐 sing 的 common/byteformats/json.go：
 *   memoryUnitValueTable = {b,k,kb,m,mb,g,gb,t,tb,p,pb,e,eb}
 *   parseUnit(..., caseSensitive=false) 先 ToLower 再查表
 *
 * 所以 **`MiB` / `GiB` / `KiB` 全是非法单位**：小写后是 mib/gib/kib，表里没有，
 * 内核会直接 `parse config: experimental.debug.memory_limit: unsupported unit: MiB`
 * 并**启动失败**（VPN 反复重试后放弃，界面只剩「内核启动失败」）。
 *
 * 另外注意表里 `mb` 映射到 MiByte(1024²) 而不是 MByte(1000²)，所以 `96MB`
 * 和 `96MiB` 的**数值含义相同**，只是后者的拼写内核不认。
 */
const MEMORY_UNITS: string[] = ['b', 'k', 'kb', 'm', 'mb', 'g', 'gb',
  't', 'tb', 'p', 'pb', 'e', 'eb'];

/**
 * IEC 拼写 → 内核认识的等价 SI 拼写（数值含义完全一致，只换拼法）。
 * 统一输出大写形式，落盘后配置更易读（内核本身大小写不敏感）。
 */
function canonicalMemoryUnit(raw: string): string {
  const lower: string = raw.trim().toLowerCase();
  if (lower === 'kib') {
    return 'KB';
  }
  if (lower === 'mib') {
    return 'MB';
  }
  if (lower === 'gib') {
    return 'GB';
  }
  if (lower === 'tib') {
    return 'TB';
  }
  if (lower === 'pib') {
    return 'PB';
  }
  if (lower === 'eib') {
    return 'EB';
  }
  return raw;
}

/**
 * 把 memory_limit 规范成内核认识的形式，返回「规范后的值」或 undefined（表示剔除）。
 *
 * 三种情况：
 *   1. 数字 → 原样保留（内核按字节处理，无单位问题）
 *   2. `NNMiB` 这类 IEC 拼写 → 换成 `NNMB`（数值不变，内核能认）
 *   3. 单位仍然不认识 → 返回 undefined，由调用方剔除该字段。
 *      宁可让内核用默认内存策略，也不能因为一个字段让整份配置被拒、VPN 起不来。
 *
 * ArkTS 不支持 delete 运算符（arkts-no-delete），所以走「返回可选值 + 调用方重建对象」。
 */
function normalizedMemoryLimit(raw: Object | undefined): string | number | undefined {
  if (raw === undefined || raw === null) {
    return undefined;
  }
  if (typeof raw === 'number') {
    // 负数 / 非有限值同样会让内核解析失败；0 保持原样（交给内核语义），只剔除明确非法的值
    const n: number = raw as number;
    return Number.isFinite(n) && n >= 0 ? n : undefined;
  }
  if (typeof raw !== 'string') {
    // 对象/数组等非法类型：剔除
    return undefined;
  }
  const text: string = raw as string;
  // 拆出数字前缀与单位后缀（与 parseUnit 的切分方式一致：首个非数字字符处切开）
  let splitAt: number = -1;
  for (let i = 0; i < text.length; i++) {
    const code: number = text.charCodeAt(i);
    if (code < 0x30 || code > 0x39) {
      splitAt = i;
      break;
    }
  }
  if (splitAt <= 0) {
    // 没有数字前缀（或整串都是数字但已被上面的 number 分支拦掉）
    return undefined;
  }
  const digits: string = text.substring(0, splitAt);
  const unitRaw: string = text.substring(splitAt);
  const unit: string = canonicalMemoryUnit(unitRaw).trim();
  if (MEMORY_UNITS.indexOf(unit.toLowerCase()) < 0) {
    return undefined;
  }
  return digits + unit;
}

/**
 * 规范化 experimental.debug：**只修 memory_limit 的单位，不注入任何调优参数**。
 *
 * 为什么只修单位：`memory_limit` 写错单位会让内核 `parse config` 直接失败、
 * VPN 反复重试后放弃（实测 `"96MiB"` → `unsupported unit: MiB`），
 * 这是外部配置（订阅/导入/用户手改）真能把应用搞崩的路径，必须挡。
 *
 * 为什么不做 GC 调优：见文件上方那段 A/B 对照结论 —— 没效果。
 *
 * 没有 debug 段时直接返回，不凭空造一个出来。
 */
function applyMemoryTuning(expObj: Record<string, Object>): Record<string, Object> {
  const dbgRaw: Object | undefined = expObj['debug'];
  if (dbgRaw === undefined || dbgRaw === null || Array.isArray(dbgRaw)) {
    // 没有 debug 段，或畸形（数组）：无需处理。数组是非法结构，交给内核自己拒。
    return expObj;
  }
  const src: Record<string, Object> = dbgRaw as Record<string, Object>;
  if (src['memory_limit'] === undefined || src['memory_limit'] === null) {
    return expObj;
  }
  // ArkTS 没有 delete，重建一份：逐键复制，memory_limit 单独处理
  const dbg: Record<string, Object> = {};
  const keys: string[] = Object.keys(src);
  for (let i = 0; i < keys.length; i++) {
    const k: string = keys[i];
    if (k === 'memory_limit') {
      continue;
    }
    dbg[k] = src[k];
  }
  const limit: string | number | undefined = normalizedMemoryLimit(src['memory_limit']);
  if (limit !== undefined) {
    dbg['memory_limit'] = limit;
  }
  // 剔除非法 memory_limit 后 debug 变空，就把整个 debug 段去掉，
  // 不留一个空对象（内核认空对象，但没必要留垃圾）
  if (Object.keys(dbg).length > 0) {
    expObj['debug'] = dbg;
    return expObj;
  }
  // 旧实现这里什么都不做：expObj 上仍挂着原始 debug.memory_limit，非法值原样写回，
  // 规范化等于白做（仅当 debug 里只有 memory_limit 一个键且它非法时触发）。
  // ArkTS 没有 delete，重建一份不含 debug 的 experimental 对象返回给调用方。
  const cleaned: Record<string, Object> = {};
  const expKeys: string[] = Object.keys(expObj);
  for (let i = 0; i < expKeys.length; i++) {
    const k: string = expKeys[i];
    if (k !== 'debug') {
      cleaned[k] = expObj[k];
    }
  }
  return cleaned;
}

/**
 * 本地内核模式的运行时规范化：
 *  - clash_api.external_controller 固定 127.0.0.1:9090（界面固定按这个地址采集数据）；
 *  - clash_api.secret 写入本机随机密钥（见 ensureClashSecret）：不能留空，
 *    HarmonyOS 的 loopback 是全设备共享的，留空等于同机任意应用都能读 /connections
 *    （用户访问过的全部域名）并改 /configs 切分流。旧实现以「留着会 401 → 自愈循环」
 *    为由清空，属于用可用性换掉了鉴权，已改回带鉴权 + 客户端补 Authorization 头；
 *  - cache_file 指向内核目录（导入配置里常是 Windows 绝对路径，手机上必然打不开）。
 */
function normalizeLocalConfig(text: string, filesDir: string): string {
  try {
    const obj: Record<string, Object> | undefined = configRecord(JSON.parse(text) as Object);
    if (obj === undefined) {
      return text;
    }
    const expObj: Record<string, Object> = configRecord(obj['experimental']) ?? {};
    const apiObj: Record<string, Object> = configRecord(expObj['clash_api']) ?? {};
    apiObj['external_controller'] = '127.0.0.1:9090';
    // 带鉴权：否则同机任意应用都能读到用户的连接记录（loopback 共享）
    apiObj['secret'] = ensureClashSecret(filesDir);
    expObj['clash_api'] = apiObj;
    const cacheObj: Record<string, Object> = configRecord(expObj['cache_file']) ?? {};
    cacheObj['enabled'] = true;
    cacheObj['path'] = filesDir + '/cache.db';
    expObj['cache_file'] = cacheObj;
    // 修 memory_limit 的非法单位：写错会让内核拒绝整份配置并启动失败
    obj['experimental'] = applyMemoryTuning(expObj);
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
      let read: number = 0;
      while (read < keep) {
        const part: ArrayBuffer = new ArrayBuffer(keep - read);
        const n: number = fs.readSync(rf.fd, part, { offset: start + read, length: keep - read });
        if (n <= 0) { break; }
        new Uint8Array(buf, read, n).set(new Uint8Array(part, 0, n));
        read += n;
      }
      if (read === 0) { return; }
      try {
        text = utf8LogTail(buf, read, false);
      } catch (_e) {
        // Align to a real newline before decoding, never an arbitrary byte count.
        let cut: number = 0;
        while (cut < read && new Uint8Array(buf, cut)[0] !== 0x0a) { cut++; }
        if (cut >= read) { return; }
        text = utf8LogTail(buf.slice(cut), read - cut, true);
      }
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
      writeAllText(wf.fd, text);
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
  text = rewriteRuleSetPaths(text, filesDir + '/' + RULES_DIR_NAME);
  if (text.includes('__RULES_DIR__') || text.includes('__FILES_DIR__')) {
    throw new Error('配置路径占位符未填充');
  }
  text = normalizeLocalConfig(text, filesDir);
  return withKernelLog(text, filesDir);
}

/** 本机代理模式沿用完整配置，只关闭需要系统 VPN/TUN 的入站。原始订阅不修改。 */
/** 收集配置里 services/inbounds 已声明的 listen_port（用于挑选不冲突的本机入站/控制端口） */
function occupiedListenPorts(config: Record<string, Object>): number[] {
  const occupied: number[] = [];
  const sections: string[] = ['services', 'inbounds'];
  for (let i = 0; i < sections.length; i++) {
    const raw: Object | undefined = config[sections[i]];
    if (raw === undefined || raw === null || !Array.isArray(raw)) {
      continue;
    }
    const entries: Object[] = raw as Object[];
    for (let k = 0; k < entries.length; k++) {
      const entryRaw: Object = entries[k];
      if (entryRaw === null || entryRaw === undefined || typeof entryRaw !== 'object' || Array.isArray(entryRaw)) {
        continue;
      }
      const value: Object | undefined = (entryRaw as Record<string, Object>)['listen_port'];
      if (typeof value === 'number' && Number.isFinite(value as number) && (value as number) > 0) {
        occupied.push(value as number);
      }
    }
  }
  return occupied;
}

function isLocalProxyListen(listen: Object | undefined): boolean {
  const text: string = listen === undefined || listen === null ? '' : listen.toString().trim().toLowerCase();
  return text === '' || text === '127.0.0.1' || text === 'localhost' || text === '0.0.0.0' ||
    text === '::1' || text === '::' || text === '[::1]' || text === '[::]';
}

/** 查找配置里可被 UI HTTP 客户端使用的本机代理入站（mixed/http + 回环或通配监听）。0 表示没有。 */
function localProxyInboundPort(cfg: Record<string, Object>): number {
  const raw: Object | undefined = cfg['inbounds'];
  if (raw === undefined || raw === null || !Array.isArray(raw)) {
    return 0;
  }
  const arr: Object[] = raw as Object[];
  for (let i = 0; i < arr.length; i++) {
    const rec: Record<string, Object> | undefined = configRecord(arr[i]);
    if (rec === undefined) {
      continue;
    }
    const tpRaw: Object | undefined = rec['type'];
    const tp: string = tpRaw === undefined || tpRaw === null ? '' : tpRaw.toString().toLowerCase();
    // http.usingProxy 只支持 HTTP 代理协议，SOCKS/redirect 等入站不能作为 UI 自检/质量测试入口；
    // 监听非回环的具体网卡地址也不能用 127.0.0.1 访问。
    if (tp !== 'mixed' && tp !== 'http') {
      continue;
    }
    if (!isLocalProxyListen(rec['listen'])) {
      continue;
    }
    const port: Object | undefined = rec['listen_port'];
    if (typeof port === 'number' && Number.isFinite(port as number) && (port as number) > 0 && (port as number) <= 65535) {
      return port as number;
    }
  }
  return 0;
}

/** 本机代理实际可用的本地入站端口：必须是回环/通配监听的 mixed/http 入站，否则回落 7890。 */
export function localProxyPort(configText: string): number {
  try {
    const parsed: Object = JSON.parse(configText) as Object;
    const cfg: Record<string, Object> | undefined = configRecord(parsed);
    if (cfg !== undefined) {
      const port: number = localProxyInboundPort(cfg);
      if (port > 0) {
        return port;
      }
    }
  } catch (e) {
    // 非合法配置由内核报错，这里只负责给 UI 一个安全默认值
  }
  return 7890;
}

export function proxyOnlyConfig(text: string): string {
  let config: Record<string, Object>;
  try {
    const parsed: Object = JSON.parse(text) as Object;
    // 结构非法（数组/null/数字/字符串…）时不能硬转，否则下面的 ['inbounds'] 或属性赋值会抛 TypeError，
    // 用户只看到「启动异常」且没有任何线索。这里退化成空对象，后面按「无入站」补默认 mixed。
    config = (parsed === null || parsed === undefined || Array.isArray(parsed) || typeof parsed !== 'object')
      ? {} as Record<string, Object> : parsed as Record<string, Object>;
  } catch (e) {
    config = {} as Record<string, Object>;
  }
  const inboundsRaw: Object | undefined = config['inbounds'];
  const inbounds: Object[] =
    (inboundsRaw !== undefined && inboundsRaw !== null && Array.isArray(inboundsRaw))
      ? inboundsRaw as Object[] : [];
  // 入站数组里混入的原始值（1 / "x" / 数组）不是合法入站：旧过滤只判 null 与 type，
  // 原始值会原样进入配置让内核 decode 失败。
  config['inbounds'] = inbounds.filter((inbound: Object) => {
    if (inbound === null || inbound === undefined || Array.isArray(inbound) || typeof inbound !== 'object') {
      return false;
    }
    return (inbound as Record<string, Object>)['type'] !== 'tun';
  });
  // 只要配置里没有「回环/通配监听的 mixed/http 入站」，就补一个专用本地 mixed 入站：
  // 旧实现仅按 inbounds.length 判断，遇到只有 SOCKS/redirect 或监听具体局域网 IP 的入站时
  // 不会注入，UI 用 127.0.0.1 做质量测试/自检会失败；监听 0.0.0.0 的旧入站还可能暴露到局域网。
  if (localProxyInboundPort(config) === 0) {
    const existing: Object[] = config['inbounds'] as Object[];
    const occupied: number[] = occupiedListenPorts(config);
    let fallbackPort: number = 7890;
    while (fallbackPort < 7999 && occupied.indexOf(fallbackPort) >= 0) {
      fallbackPort++;
    }
    const usedTags: string[] = [];
    for (let i = 0; i < existing.length; i++) {
      const rec: Record<string, Object> | undefined = configRecord(existing[i]);
      if (rec !== undefined && rec['tag'] !== undefined && rec['tag'] !== null) {
        usedTags.push(rec['tag'].toString());
      }
    }
    let tag: string = 'local-mixed-in';
    let seq: number = 2;
    while (usedTags.indexOf(tag) >= 0) {
      tag = 'local-mixed-in-' + seq.toString();
      seq++;
    }
    const fallback: Record<string, Object> = {
      'type': 'mixed',
      'tag': tag,
      'listen': '127.0.0.1',
      'listen_port': fallbackPort
    };
    config['inbounds'] = existing.concat([fallback]);
  }
  const expRaw: Object | undefined = config['experimental'];
  const exp: Record<string, Object> = configRecord(expRaw) ?? {} as Record<string, Object>;
  const apiRaw: Object | undefined = exp['clash_api'];
  const api: Record<string, Object> = configRecord(apiRaw) ?? {} as Record<string, Object>;
  api['external_controller'] = vpnClashController(JSON.stringify(config));
  exp['clash_api'] = api; config['experimental'] = exp;
  return JSON.stringify(config);
}

/**
 * 删除 JSON 对象/数组尾部的多余逗号，但跳过双引号字符串内部：
 * 旧实现的全局正则 /,\s*([\]}])/g 会把密码、URL、正则字符串里的 ",}" / ",]"
 * 静默删掉一个字符，修复后的 JSON 看似合法却已篡改用户凭据/规则。
 * 逐字符扫描并正确处理反斜杠转义，只删除字符串外部且后面仅剩空白再跟 ]/} 的逗号。
 */
export function stripJsonTrailingCommas(text: string): string {
  let out: string = '';
  let inString: boolean = false;
  let escaped: boolean = false;
  for (let i = 0; i < text.length; i++) {
    const ch: string = text.charAt(i);
    if (inString) {
      out += ch;
      if (escaped) {
        escaped = false;
      } else if (ch === '\\') {
        escaped = true;
      } else if (ch === '"') {
        inString = false;
      }
      continue;
    }
    if (ch === '"') {
      inString = true;
      out += ch;
      continue;
    }
    if (ch === ',') {
      let j: number = i + 1;
      while (j < text.length) {
        const code: number = text.charCodeAt(j);
        if (code !== 0x20 && code !== 0x09 && code !== 0x0a && code !== 0x0d) {
          break;
        }
        j++;
      }
      if (j < text.length && (text.charAt(j) === '}' || text.charAt(j) === ']')) {
        continue;
      }
    }
    out += ch;
  }
  return out;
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
  let parsedBase: Record<string, Object> | undefined = undefined;
  try {
    parsedBase = configRecord(JSON.parse(baseText) as Object);
  } catch (e0) {
    let repaired: string = stripJsonTrailingCommas(baseText);
    repaired = repaired.replace(/udp_disable_doma\+_unmapping/g, 'udp_disable_domain_unmapping');
    repaired = repaired.split('\u001b').join('');
    try {
      parsedBase = configRecord(JSON.parse(repaired) as Object);
    } catch (e1) {
      throw new Error('当前配置不是合法 JSON，无法用于 VPN 模式：' + (e1 as Error).message);
    }
    baseText = repaired;
  }
  if (parsedBase === undefined) {
    throw new Error('当前配置顶层必须是 JSON 对象，无法用于 VPN 模式');
  }
  const baseObj: Record<string, Object> = parsedBase;
  let parsedVpn: Record<string, Object> | undefined = undefined;
  try {
    parsedVpn = configRecord(JSON.parse(vpnText) as Object);
  } catch (e2) {
    throw new Error('随包 vpn-config.json 解析失败：' + (e2 as Error).message);
  }
  if (parsedVpn === undefined) {
    throw new Error('随包 vpn-config.json 顶层必须是 JSON 对象');
  }
  const vpnObj: Record<string, Object> = parsedVpn;
  const vpnInbounds: Record<string, Object>[] = configRecords(vpnObj['inbounds']);
  const activeInbounds: Record<string, Object>[] = configRecords(baseObj['inbounds']);

  // tun 入站放最前，其余入站从激活配置里搬（跳过原有的 tun）
  const merged: Record<string, Object>[] = [];
  for (let i = 0; i < vpnInbounds.length; i++) {
    const o: Record<string, Object> = vpnInbounds[i];
    const ty: Object | undefined = o['type'];
    const t: string = ty === undefined || ty === null ? '' : ty.toString();
    if (t === 'tun') {
      merged.push(o);
    }
  }
  const before: number = merged.length;
  for (let i = 0; i < activeInbounds.length; i++) {
    const o: Record<string, Object> = activeInbounds[i];
    const ty: Object | undefined = o['type'];
    const t: string = ty === undefined || ty === null ? '' : ty.toString();
    if (t === 'tun') {
      continue;
    }
    merged.push(o);
  }
  if (merged.length === before) {
    // 激活配置没有可用入站时，退回随包 vpn-config.json 里的 non-tun 入站
    for (let i = 0; i < vpnInbounds.length; i++) {
      const o: Record<string, Object> = vpnInbounds[i];
      const ty: Object | undefined = o['type'];
      const t: string = ty === undefined || ty === null ? '' : ty.toString();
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
  const routeObj: Record<string, Object> = configRecord(baseObj['route']) ?? {};
  routeObj['auto_detect_interface'] = true;
  baseObj['route'] = routeObj;

  const dnsObj: Record<string, Object> = configRecord(baseObj['dns']) ?? {};
  const servers: Record<string, Object>[] = configRecords(dnsObj['servers']);
  const rewritten: Record<string, Object>[] = [];
  for (let i = 0; i < servers.length; i++) {
    const one: Record<string, Object> = servers[i];
    const ty: Object | undefined = one['type'];
    const type: string = ty === undefined || ty === null ? '' : ty.toString();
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
  const expObj: Record<string, Object> = configRecord(baseObj['experimental']) ?? {};
  const apiObj: Record<string, Object> = configRecord(expObj['clash_api']) ?? {};
  // 动态选一个不冲突的本机控制器端口；secret 一律换成 app 生成的这一个：
  // 既不因导入配置里的旧 secret 而全部 401，也不再是「无鉴权」——界面/扩展按同一文件取值。
  apiObj['external_controller'] = vpnClashController(JSON.stringify(baseObj));
  apiObj['secret'] = ensureClashSecret(filesDir);
  expObj['clash_api'] = apiObj;
  const cacheObj: Record<string, Object> = configRecord(expObj['cache_file']) ?? {};
  cacheObj['enabled'] = true;
  cacheObj['path'] = filesDir + '/cache.db';
  expObj['cache_file'] = cacheObj;
  // 与本地模式一致：修 memory_limit 的非法单位（写错会让内核整体拒绝启动）
  baseObj['experimental'] = applyMemoryTuning(expObj);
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
  // 白名单：这个值会被拼进目录路径（kernelDir）并落盘，任何非 ref1nd/official 的
  // 输入（`../../etc`、绝对路径）都会让内核目录指到沙箱外。当前调用方只传常量，
  // 但 writeText 落盘的字符串是持久的 —— 一旦哪天从设置项/导入配置里取，就是路径穿越。
  const safe: string = name === KERNEL_OFFICIAL ? KERNEL_OFFICIAL : KERNEL_REF1ND;
  writeText(filesDir + '/' + KERNEL_FILE, JSON.stringify({ kernel: safe }));
}

/** 某个内核的数据目录：files/ref1nd 或 files/official */
export function kernelDir(filesDir: string, name: string): string {
  // 与 setActiveKernel 同一套白名单：kernelDir 是「拼接即用」的，
  // 这里不做校验就等于把目录穿越交给每个调用方自己保证。
  const safe: string = name === KERNEL_OFFICIAL ? KERNEL_OFFICIAL : KERNEL_REF1ND;
  const dir: string = filesDir + '/' + safe;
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
    // 原子写的临时文件与失败恢复用的备份（xxx.json.tmp.… / xxx.json.bak.…）：
    // 迁移时扩展/看门狗可能正在写它们，搬走会让写入方 rename(tmp→path) ENOENT → 预算/日志写入失败。
    if (n.endsWith('.tmp') || n.indexOf('.tmp.') >= 0 || n.indexOf('.bak.') >= 0) {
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
  // 除旧版 files/abc 外，还要纠正「另一个内核目录」的绝对路径：
  // 随包 config.json 曾把规则集写死在 files/official/abc，默认内核却是 ref1nd。
  const legacy: string[] = [parent + '/abc', parent + '/providers', parent + '/cache.db',
    parent + '/official/abc', parent + '/ref1nd/abc'];
  const current: string[] = [filesDir + '/abc', filesDir + '/providers', filesDir + '/cache.db',
    filesDir + '/abc', filesDir + '/abc'];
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
