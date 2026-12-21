/**
 * WARP（Cloudflare 免费出站）配置生成。
 *
 * 流程对应 Throne 桌面版的「生成 WARP 配置」：
 *   1. 界面调 sbWarpGenerateMasque() → Go 侧匿名注册一台 MASQUE 版 WARP 设备；
 *   2. 界面每 400ms 调 sbWarpPoll() 轮询生成进度；
 *   3. 本文件把结果拼成一份 sing-box 配置（endpoints 形式），写进内核目录，
 *      设为激活配置后即可一键启动。
 *
 * 注意 1：sing-box 1.11 起 wireguard 只剩 endpoint 形式（outbound 已移除），
 *         所以必须写 "endpoints" 而不是 "outbounds"。
 * 注意 2：ArkTS 禁止无类型对象字面量（arkts-no-untyped-obj-literals），
 *         所以配置这里直接拼 JSON 文本，而不是先建对象再 JSON.stringify。
 * 注意 3：1.0.24 起只保留 MASQUE 一条生成路径；WireGuard 版的 buildWarpConfig /
 *         buildWarpOverlay（及其专用的 WarpIdentity、isIpLiteral、endpointWithIp、
 *         WARP_FALLBACK_ENDPOINT、sanitizeConfigName）因零调用已删除。
 * 注意 4：1.0.25 起 WarpProbeRequest（端点探测入参）与 KernelApi.sbWarpProbe
 *         因零调用已删除；warpProbe* 状态字段此前已不存在，无连带清理项。
 */
import { ensureClashSecret } from './KernelConfig';
import { isValidConfigFileName } from './ConfigFiles';

/** 严格解析端口：整段必须是纯数字且落在 1..65535，否则返回 0（交给调用方回退默认端口） */
function strictPort(raw: string): number {
  if (!/^[0-9]{1,5}$/.test(raw)) {
    return 0;
  }
  const p: number = Number(raw);
  return Number.isInteger(p) && p >= 1 && p <= 65535 ? p : 0;
}

/** JSON 字符串字面量转义：动态字段（密钥/SNI/主机名/目录）直接拼接会产出非法 JSON 甚至注入字段 */
function jsonString(value: string): string {
  let out: string = '';
  for (let i = 0; i < value.length; i++) {
    const ch: string = value.charAt(i);
    const code: number = value.charCodeAt(i);
    if (ch === '"') {
      out += '\\"';
    } else if (ch === '\\') {
      out += '\\\\';
    } else if (code < 0x20) {
      // 控制字符（含换行/制表/NUL）一律走 \u00XX
      const hex: string = code.toString(16);
      out += '\\u' + '0000'.substring(hex.length) + hex;
    } else {
      out += ch;
    }
  }
  return out;
}

/** 一个可用端点 */
export interface WarpEndpoint {
  endpoint: string;
  rtt_ms: number;
  via?: string;
}

/** sbWarpPoll() 的返回结构 */
export interface WarpPoll {
  state: number;
  kind?: string;
  error?: string;
  results?: WarpEndpoint[];
  tested?: number;
  elapsed_ms?: number;
  // MASQUE 生成（kind === 'generate-masque'）时才有下面这些字段
  private_key?: string;
  peer_public_key?: string;
  ipv4?: string;
  ipv6?: string;
  endpoint?: string;
  sni?: string;
  /** 缓存身份时写入的时间戳（毫秒） */
  ts?: number;
  /** 身份缓存首次写入时间戳（毫秒）；7 天过期判定用，一经写入不可变 */
  issued_at?: number;
  mtu?: number;
}

export const WARP_STATE_IDLE: number = 0;
export const WARP_STATE_RUNNING: number = 1;
export const WARP_STATE_DONE: number = 2;
export const WARP_STATE_FAILED: number = 3;

/** WARP 的内部 tag：整份配置只挂这一个 endpoint */
export const WARP_TAG: string = 'warp';

export interface WarpEndpointParts {
  host: string;
  port: number;
}

/**
 * 把 "host:port" 拆开，输出给 sing-box 的 host 不带 IPv6 方括号。
 *
 * 旧实现只按最后一个冒号切：
 *   - "[2606:4700::1]:2408" 会把方括号一起留在 host 里，sing-box 解析 peer 地址失败；
 *   - "2606:4700::1"（无端口的裸 IPv6）会把末组 "1" 当成端口，host 变成 "2606:4700:"。
 */
export function splitEndpoint(endpoint: string, defaultPort: number = 2408): WarpEndpointParts {
  const text: string = endpoint.trim();
  // 标准写法 [IPv6]:port
  if (text.startsWith('[')) {
    const close: number = text.indexOf(']');
    if (close > 1) {
      const host: string = text.substring(1, close);
      const tail: string = text.substring(close + 1);
      if (tail.startsWith(':')) {
        // 旧实现用 parseInt：端口 99999 / 70000 原样进配置（sing-box 直接报错），"443abc" 也被当成 443
        const p: number = strictPort(tail.substring(1));
        if (p > 0) {
          return { host: host, port: p };
        }
      }
      return { host: host, port: defaultPort };
    }
  }
  // 裸 IPv6：冒号 >= 2 且无方括号，整串都是地址，端口用默认
  let colons: number = 0;
  for (let i = 0; i < text.length; i++) {
    if (text.charAt(i) === ':') {
      colons++;
    }
  }
  if (colons >= 2) {
    return { host: text, port: defaultPort };
  }
  const idx: number = text.lastIndexOf(':');
  if (idx <= 0) {
    return { host: text, port: defaultPort };
  }
  const port: number = strictPort(text.substring(idx + 1));
  if (port === 0) {
    return { host: text, port: defaultPort };
  }
  return { host: text.substring(0, idx), port: port };
}

/**
 * 校验并规范 WARP 配置文件名（用户对话框里的「配置名称」）。
 * 返回 '' 表示名字不可用：调用方必须拒绝并提示，不能写盘。
 *
 * 旧实现只把非法字符替换成下划线就拼出了文件名：填 subscriptions / vpn-active / kernel / clash-secret
 * 等保留名时会直接覆盖订阅账本、激活配置、内核指针或 Clash 密钥文件。
 */
export function resolveWarpConfigName(raw: string, fallback: string): string {
  let base: string = raw.trim();
  if (base.length === 0) {
    base = fallback.trim();
  }
  base = base.replace(/[\\/:*?"<>|]/g, '_');
  const name: string = base.endsWith('.json') ? base : base + '.json';
  if (!isValidConfigFileName(name)) {
    return '';
  }
  return name;
}

/** 严格 IPv4：四段十进制、每段 0..255，拒绝前导零（避免被内核当作八进制） */
function isValidIpv4(addr: string): boolean {
  if (!/^[0-9]{1,3}(\.[0-9]{1,3}){3}$/.test(addr)) {
    return false;
  }
  const parts: string[] = addr.split('.');
  for (let i = 0; i < parts.length; i++) {
    if (parts[i].length > 1 && parts[i].startsWith('0')) {
      return false;
    }
    const n: number = Number(parts[i]);
    if (!Number.isInteger(n) || n < 0 || n > 255) {
      return false;
    }
  }
  return true;
}

/** 统计 IPv6 一段（不含压缩符 ::）展开后的 16bit 组数；非法返回 -1。末组允许内嵌 IPv4（占 2 组） */
function ipv6PartGroups(part: string): number {
  if (part.length === 0) {
    return 0;
  }
  const tokens: string[] = part.split(':');
  let groups: number = 0;
  for (let i = 0; i < tokens.length; i++) {
    const token: string = tokens[i];
    if (token.indexOf('.') >= 0) {
      // 点分十进制只能出现在最后一组
      if (i !== tokens.length - 1 || !isValidIpv4(token)) {
        return -1;
      }
      groups += 2;
    } else if (/^[0-9a-fA-F]{1,4}$/.test(token)) {
      groups += 1;
    } else {
      return -1;
    }
  }
  return groups;
}

/** 严格 IPv6：最多一个 ::，总组数不足 8 时必须用 :: 压缩，拒绝 zone id 与其他字符 */
function isValidIpv6(addr: string): boolean {
  if (addr.length === 0 || addr.length > 45 || addr.indexOf('%') >= 0) {
    return false;
  }
  if (addr.indexOf(':::') >= 0) {
    return false;
  }
  const first: number = addr.indexOf('::');
  if (first >= 0 && addr.indexOf('::', first + 2) >= 0) {
    return false;
  }
  if (first >= 0) {
    const left: string = addr.substring(0, first);
    // 内嵌 IPv4 只能出现在地址最右端：`1.2.3.4::1` 旧实现被算成 2+1<8 组而接受，
    // 生成出内核拒绝的非法地址。:: 左侧出现点分十进制一律非法。
    if (left.indexOf('.') >= 0) {
      return false;
    }
    const right: string = addr.substring(first + 2);
    const leftGroups: number = ipv6PartGroups(left);
    const rightGroups: number = ipv6PartGroups(right);
    return leftGroups >= 0 && rightGroups >= 0 && leftGroups + rightGroups < 8;
  }
  return ipv6PartGroups(addr) === 8;
}

/**
 * 172.16.0.2 → 172.16.0.2/32；已经带前缀的校验后原样返回。
 * 旧实现不校验内容：任意字符串都会进配置，直到内核启动才报错。
 * 地址非法或前缀越界时抛出可读异常，由调用方直接拒写。
 */
function withPrefix(address: string, bits: string): string {
  const addr: string = address.trim();
  if (addr.length === 0) {
    return '';
  }
  const maxBits: number = bits === '32' ? 32 : 128;
  const family: string = bits === '32' ? 'IPv4' : 'IPv6';
  let host: string = addr;
  let prefix: number = maxBits;
  const slash: number = addr.indexOf('/');
  if (slash >= 0) {
    host = addr.substring(0, slash);
    const rawPrefix: string = addr.substring(slash + 1);
    if (!/^(0|[1-9][0-9]?)$/.test(rawPrefix)) {
      throw new Error('MASQUE ' + family + ' 前缀非法: ' + addr);
    }
    prefix = Number(rawPrefix);
    if (prefix < 0 || prefix > maxBits) {
      throw new Error('MASQUE ' + family + ' 前缀越界: ' + addr);
    }
  }
  const valid: boolean = bits === '32' ? isValidIpv4(host) : isValidIpv6(host);
  if (!valid) {
    throw new Error('MASQUE ' + family + ' 地址非法: ' + addr);
  }
  return host + '/' + prefix.toString();
}

/**
 * MASQUE 版 WARP 配置（443/TCP+QUIC，绕开 WireGuard 的 UDP 2408）。
 *
 * 参数来自 sbWarpGenerateMasque() 的结果：
 *   private_key（ECDSA P-256）、peer_public_key（pin 服务端证书）、ipv4/ipv6、endpoint、sni
 *
 * 注意：MASQUE 的端点由 Cloudflare 固定分配（162.159.198.2:443），不需要也不支持"找最快端点"。
 */
export function buildWarpMasqueConfig(poll: WarpPoll, filesDir: string): string {
  if (filesDir.indexOf('"') >= 0 || filesDir.indexOf('\n') >= 0 || filesDir.indexOf('\r') >= 0) {
    throw new Error('MASQUE 存储目录包含不支持的字符');
  }
  const privateKey: string = poll.private_key !== undefined ? poll.private_key : '';
  const peerKey: string = poll.peer_public_key !== undefined ? poll.peer_public_key : '';
  const endpoint: string = poll.endpoint !== undefined && poll.endpoint !== '' ? poll.endpoint : '162.159.198.2:443';
  const sni: string = poll.sni !== undefined && poll.sni !== '' ? poll.sni : 'cloudflareclient.com';
  // MASQUE 走 QUIC，MTU 抬高会分片丢包，这里统一用 1200（比默认 1280 保守）
  const mtu: number = 1200;
  if (privateKey === '' || peerKey === '') {
    throw new Error('MASQUE 身份不完整');
  }

  const parts: WarpEndpointParts = splitEndpoint(endpoint, 443);
  const addresses: string[] = [];
  // 上游可能直接给带前缀的 CIDR（如 172.16.0.2/32）；无脑拼 /32 会得到
  // "172.16.0.2/32/32"，sing-box 解析 endpoint 地址失败。统一走 withPrefix。
  const masqueV4: string = withPrefix(poll.ipv4 !== undefined ? poll.ipv4 : '', '32');
  const masqueV6: string = withPrefix(poll.ipv6 !== undefined ? poll.ipv6 : '', '128');
  if (masqueV4.length > 0) {
    addresses.push('"' + jsonString(masqueV4) + '"');
  }
  if (masqueV6.length > 0) {
    addresses.push('"' + jsonString(masqueV6) + '"');
  }
  if (addresses.length === 0) {
    // 没有本地地址时 sing-box 会在启动阶段报配置错误，这里提前给出可读原因
    throw new Error('MASQUE 身份缺少 IPv4/IPv6 地址');
  }

  let text: string = '';
  text += '{\n';
  text += '  "log": { "level": "info", "timestamp": true },\n';
  text += '  "dns": {\n';
  // 注：想按域名分流（.cn 直连解析）时 sing-box 会报
  // "detour to an empty direct outbound makes no sense"，故暂时统一走隧道 DNS
  text += '    "servers": [{ "type": "udp", "tag": "warp-dns", "server": "1.1.1.1" }],\n';
  text += '    "final": "warp-dns",\n';
  text += '    "strategy": "prefer_ipv4"\n';
  text += '  },\n';
  text += '  "inbounds": [{ "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890 }],\n';  text += '  "endpoints": [\n';
  text += '    {\n';
  text += '      "type": "warp-masque",\n';
  text += '      "tag": "' + WARP_TAG + '",\n';
  text += '      "mtu": ' + mtu + ',\n';
  text += '      "address": [' + addresses.join(', ') + '],\n';
  text += '      "private_key": "' + jsonString(privateKey) + '",\n';
  text += '      "peer_public_key": "' + jsonString(peerKey) + '",\n';
  text += '      "http_version": 3,\n';
  text += '      "disable_version_fallback": true,\n';
  // 移动网上的 PMTUD 经常卡住，显式关掉。关闭 PMTUD 后 quic 包上限不会自动增长，
  // 必须从第一包起就容得下「满 MTU 的隧道内 IP 包 + QUIC DATAGRAM 封装开销」
  // （内核 warpmasque/endpoint.go 的 datagramOverhead = 46）。旧实现手写 initial_packet_size=1200
  // 与隧道 MTU 相等，没有给封装留空间：满包被 quic-go 以 DatagramTooLarge 拒发，
  // IPv6 无 ICMP 反馈（下限 1280）直接静默丢包。这里取 1200 + 46 = 1246。
  const datagramOverhead: number = 46;
  text += '      "disable_path_mtu_discovery": true,\n';
  text += '      "initial_packet_size": ' + (mtu + datagramOverhead).toString() + ',\n';
  text += '      "server": "' + jsonString(parts.host) + '",\n';
  text += '      "server_port": ' + parts.port + ',\n';
  // 备用端点：当前端点连不上时自动轮换（sing-box 端已支持 fallback_servers）；
  // 主端点就是 .2 时不能再把 .2 填成备用，否则等于没有备用
  const fallbackHost: string = parts.host === '162.159.198.2' ? '162.159.198.1' : '162.159.198.2';
  text += '      "fallback_servers": ["' + jsonString(fallbackHost + ':443') + '"],\n';
  text += '      "tls": { "enabled": true, "server_name": "' + jsonString(sni) + '" }\n';
  text += '    }\n';
  text += '  ],\n';
  text += '  "route": {\n';
  text += '    "rules": [{ "action": "hijack-dns", "port": 53 }],\n';
  text += '    "final": "' + WARP_TAG + '",\n';
  text += '    "auto_detect_interface": false,\n';
  text += '    "default_domain_resolver": "warp-dns"\n';
  text += '  },\n';
  text += '  "experimental": {\n';
  text += '    "cache_file": { "enabled": true, "path": "' + jsonString(filesDir) + '/cache.db", "store_dns": true },\n';
  // WARP 与普通配置共用控制端点和鉴权文件。不能依赖旧 secret 或裸 loopback。
  const controller: string = '127.0.0.1:9090';
  text += '    "clash_api": { "external_controller": "' + controller +
    '", "secret": "' + jsonString(ensureClashSecret(filesDir)) + '", "access_control_allow_origin": [] }\n';
  text += '  }\n';
  text += '}\n';
  return text;
}
