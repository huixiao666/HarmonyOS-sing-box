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
        const p: number = Number.parseInt(tail.substring(1), 10);
        if (!Number.isNaN(p) && p > 0) {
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
  const port: number = Number.parseInt(text.substring(idx + 1), 10);
  if (Number.isNaN(port) || port <= 0) {
    return { host: text, port: defaultPort };
  }
  return { host: text.substring(0, idx), port: port };
}

/** 172.16.0.2 → 172.16.0.2/32；已经带前缀的原样返回 */
function withPrefix(address: string, bits: string): string {
  const addr: string = address.trim();
  if (addr.length === 0) {
    return '';
  }
  if (addr.indexOf('/') >= 0) {
    return addr;
  }
  return addr + '/' + bits;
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
    addresses.push('"' + masqueV4 + '"');
  }
  if (masqueV6.length > 0) {
    addresses.push('"' + masqueV6 + '"');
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
  text += '      "private_key": "' + privateKey + '",\n';
  text += '      "peer_public_key": "' + peerKey + '",\n';
  text += '      "http_version": 3,\n';
  text += '      "disable_version_fallback": true,\n';
  // 移动网上的 PMTUD 经常卡住，显式关掉并固定初始包大小
  text += '      "disable_path_mtu_discovery": true,\n';
  text += '      "initial_packet_size": 1200,\n';
  text += '      "server": "' + parts.host + '",\n';
  text += '      "server_port": ' + parts.port + ',\n';
  // 备用端点：当前端点连不上时自动轮换（sing-box 端已支持 fallback_servers）；
  // 主端点就是 .2 时不能再把 .2 填成备用，否则等于没有备用
  const fallbackHost: string = parts.host === '162.159.198.2' ? '162.159.198.1' : '162.159.198.2';
  text += '      "fallback_servers": ["' + fallbackHost + ':443"],\n';
  text += '      "tls": { "enabled": true, "server_name": "' + sni + '" }\n';
  text += '    }\n';
  text += '  ],\n';
  text += '  "route": {\n';
  text += '    "rules": [{ "action": "hijack-dns", "port": 53 }],\n';
  text += '    "final": "' + WARP_TAG + '",\n';
  text += '    "auto_detect_interface": false,\n';
  text += '    "default_domain_resolver": "warp-dns"\n';
  text += '  },\n';
  text += '  "experimental": {\n';
  text += '    "cache_file": { "enabled": true, "path": "' + filesDir + '/cache.db", "store_dns": true },\n';
  text += '    "clash_api": { "external_controller": "127.0.0.1:9090", "access_control_allow_origin": ["*"] }\n';
  text += '  }\n';
  text += '}\n';
  return text;
}
