import { http, connection } from '@kit.NetworkKit';

/**
 * OpenVPN .ovpn → sing-box openvpn-client endpoint 配置转换。
 *
 * 说明：
 * - sing-box 1.15 的 OpenVPN 支持需要用 with_openvpn 构建标签编译（我们默认已开）。
 * - sing-box 不直接读 .ovpn，这里把常用指令转成 JSON：
 *   proto / remote / cipher / data-ciphers / auth / auth-user-pass /
 *   remote-cert-tls / verify-x509-name / <ca> <cert> <key> 等。
 * - 不支持的指令（comp-lzo 等）会被忽略，生成的是最小可用的整份配置：
 *   路由 final = endpoint tag「ovpn」，带 hijack-dns 规则 + 走隧道的 DoH 解析。
 * - VPN Gate 的服务器实际需要用户名/密码 vpn/vpn（尽管它的 .ovpn 里
 *   auth-user-pass 是注释掉的），且认证失败时需要 auth_retry=nointeract
 *   才不会被当作永久失败（实测）。
 */

export interface OvpnSummary {
  server: string;
  port: number;
  network: string;
  usedAuth: boolean;
}

export interface OvpnConvertResult {
  config: string;
  summary: OvpnSummary;
  warnings: string[];
}

function jsonObject(value: Object | undefined): Record<string, Object> | undefined {
  if (value === undefined || value === null || typeof value !== 'object' || Array.isArray(value)) {
    return undefined;
  }
  return value as Record<string, Object>;
}

function looksHtml(text: string): boolean {
  const head: string = text.trimStart().substring(0, 200).toLowerCase();
  return head.startsWith('<!doctype') || head.startsWith('<html') || head.startsWith('<head') ||
    head.startsWith('<body') || head.startsWith('<!--');
}

function isIpLiteral(host: string): boolean {
  if (/^\d{1,3}(\.\d{1,3}){3}$/.test(host)) {
    return true;
  }
  return host.indexOf(':') >= 0;
}

/**
 * 把 .ovpn 里 remote 的域名先解析成 IPv4。
 * 生成的配置里 DNS 是「走隧道的 DoH」：隧道还没建立时解析不了服务器域名（死锁）。
 * 所以 server 字段用 IP（之前实测的配置都是 IP），隧道起来后 DoH 才接管普通域名解析。
 */
export async function resolveOvpnHosts(ovpnText: string): Promise<Record<string, string>> {
  const map: Record<string, string> = {};
  const lines: string[] = ovpnText.split('\n');
  for (let i = 0; i < lines.length; i++) {
    const tok: string[] = lines[i].trim().split(/\s+/);
    if (tok.length < 2 || tok[0].toLowerCase() !== 'remote') {
      continue;
    }
    const host: string = tok[1];
    if (map[host] !== undefined) {
      continue;
    }
    if (isIpLiteral(host)) {
      map[host] = host;
      continue;
    }
    try {
      const addrs = await connection.getAddressesByName(host);
      let picked: string = '';
      for (let j = 0; j < addrs.length; j++) {
        const ad: string = addrs[j].address;
        if (ad !== undefined && ad !== '' && ad.indexOf(':') < 0) {
          picked = ad;
          break;
        }
      }
      if (picked === '' && addrs.length > 0) {
        picked = addrs[0].address;
      }
      if (picked !== '' && picked !== undefined) {
        map[host] = picked;
      }
    } catch (e) {
      // 解析失败就保留域名（不做 IP 替换）
    }
  }
  return map;
}

export function isOvpnText(text: string): boolean {
  return /(^|\n)\s*remote\s+\S+/.test(text) && /(^|\n)\s*(client|dev\s+tun)\b/.test(text);
}

/**
 * UTF-8 字节数（与 subscriptions 下载上限的 util.TextEncoder().encodeInto().byteLength 同口径）。
 * 旧实现用 text.length 按 UTF-16 码元计数：含中文/证书注释的 1MB 文本实际可能 3MB，
 * 能绕过 2MB 限制。纯计数不引入 util 依赖，方便离线回归。
 */
function utf8ByteLength(text: string): number {
  let bytes: number = 0;
  for (let i = 0; i < text.length; i++) {
    const c: number = text.charCodeAt(i);
    if (c < 0x80) {
      bytes += 1;
    } else if (c < 0x800) {
      bytes += 2;
    } else if (c >= 0xd800 && c <= 0xdbff && i + 1 < text.length &&
      text.charCodeAt(i + 1) >= 0xdc00 && text.charCodeAt(i + 1) <= 0xdfff) {
      bytes += 4;
      i++;
    } else {
      bytes += 3;
    }
  }
  return bytes;
}

function httpGetText(url: string): Promise<string> {
  return new Promise<string>((resolve: (v: string) => void, reject: (e: Error) => void) => {
    const client = http.createHttp();
    client.request(url, {
      method: http.RequestMethod.GET,
      connectTimeout: 15000,
      readTimeout: 30000,
      header: { 'User-Agent': 'Mozilla/5.0 (Linux; HarmonyOS) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36' },
      expectDataType: http.HttpDataType.STRING
    }).then((resp: http.HttpResponse) => {
      client.destroy();
      if (resp.responseCode !== 200) {
        reject(new Error('HTTP ' + resp.responseCode));
        return;
      }
      const text: string = resp.result.toString();
      if (text.length === 0) {
        reject(new Error('服务器返回内容为空'));
        return;
      }
      if (utf8ByteLength(text) > 2 * 1024 * 1024) {
        reject(new Error('内容过大（超过 2 MB）'));
        return;
      }
      resolve(text);
    }).catch((e: Object) => {
      client.destroy();
      reject(e as Error);
    });
  });
}

function toAbsoluteUrl(base: string, link: string): string {
  if (link.startsWith('http://') || link.startsWith('https://')) {
    return link;
  }
  const m: RegExpExecArray | null = /^https?:\/\/[^\/]+/.exec(base);
  const origin: string = m !== null ? m[0] : '';
  if (link.startsWith('/')) {
    return origin + link;
  }
  const slash: number = base.lastIndexOf('/');
  return (slash > 0 ? base.substring(0, slash + 1) : base + '/') + link;
}

/** VPN Gate 的「OpenVPN 配置文件」按钮指向 do_openvpn.aspx 确认页，需要从页面里找出真正的 .ovpn 下载链接 */
function extractOvpnLink(html: string, baseUrl: string): string {
  let found: string = '';
  const re: RegExp = /openvpn_download\.aspx[^"'\s<>]*/gi;
  let m: RegExpExecArray | null = re.exec(html);
  while (m !== null) {
    let link: string = m[0].split('&amp;').join('&');
    // 页面里的顺序通常是 UDP 链接在前：对 VPN Gate 来说 UDP 比 TCP 更容易连上
    if (found === '') {
      found = toAbsoluteUrl(baseUrl, '/common/' + link);
    }
    m = re.exec(html);
  }
  return found;
}

export async function downloadOvpnText(url: string): Promise<string> {
  const u: string = url.trim();
  if (u.length === 0) {
    throw new Error('请输入 .ovpn 链接');
  }
  if (!u.startsWith('https://')) {
    throw new Error('.ovpn 链接必须是 https://（配置里含账号密码与私钥，明文下载会被中间人截获）');
  }
  let text: string = await httpGetText(u);
  if (looksHtml(text)) {
    // VPN Gate 的下载确认页 → 找真正的 .ovpn 链接；直接填 .ovpn 链接时不会进这里
    const link: string = extractOvpnLink(text, u);
    if (link === '') {
      throw new Error('返回的是网页，不是 .ovpn 配置（请贴 OpenVPN 配置文件的直接下载链接）');
    }
    // 第二跳必须再校验一次协议：link 来自对端返回的 HTML，不是用户输入的。
    // 只在入口检查 https 的话，一个 https 页面里放一条 http 的 .ovpn 链接就能
    // 把「含账号密码与私钥」的配置拉回明文链路 —— 正是入口校验想防的那件事。
    // 协议相对链接（//host/path）在 https 页面上按 https 处理，是安全的。
    let followUrl: string = link;
    if (followUrl.startsWith('//')) {
      followUrl = 'https:' + followUrl;
    }
    if (!followUrl.startsWith('https://')) {
      throw new Error('下载页给出的 .ovpn 链接不是 https://，已拒绝（明文会泄露账号密码与私钥）');
    }
    text = await httpGetText(followUrl);
    if (looksHtml(text)) {
      throw new Error('下载页面仍是网页，没有拿到 .ovpn 文件');
    }
  }
  if (!isOvpnText(text)) {
    throw new Error('下载内容不是 OpenVPN 配置（.ovpn）');
  }
  return text;
}

function normProto(v: string): string {
  const s: string = v.toLowerCase();
  if (s.startsWith('tcp')) {
    return 'tcp';
  }
  if (s.startsWith('udp')) {
    return 'udp';
  }
  return s;
}

/**
 * 把 .ovpn 文本转成 sing-box 配置 JSON 文本。
 * username/password 为空时不加认证（VPN Gate 除外：调用方应传 vpn/vpn）。
 */
export function convertOvpnToSingBoxConfig(ovpnText: string, username: string, password: string,
  ipMap: Record<string, string>, templateText: string): OvpnConvertResult {
  const text: string = ovpnText.split('\r\n').join('\n');
  const blocks: Record<string, string> = {};
  const directives: string[] = [];
  let cur: string = '';
  let buf: string[] = [];
  const lines: string[] = text.split('\n');
  for (let i = 0; i < lines.length; i++) {
    const line: string = lines[i].trim();
    if (cur !== '') {
      if (line.toLowerCase() === '</' + cur + '>') {
        blocks[cur] = buf.join('\n').trim();
        cur = '';
        buf = [];
      } else {
        buf.push(lines[i]);
      }
      continue;
    }
    const bm: RegExpExecArray | null = /^<([a-zA-Z0-9_-]+)>$/.exec(line);
    if (bm !== null) {
      cur = bm[1].toLowerCase();
      buf = [];
      continue;
    }
    if (line === '' || line.startsWith('#') || line.startsWith(';')) {
      continue;
    }
    directives.push(line);
  }

  let proto: string = 'udp';
  const servers: Record<string, Object>[] = [];
  // 与 servers 一一对应的逐服务器协议：'' 表示该 remote 没写 proto，循环结束后统一回落到全局 proto。
  // OpenVPN 的 `proto` 可以写在 `remote` 之后，旧实现在解析 remote 的当下就取 proto，会错误地写成默认 udp。
  const remoteProto: string[] = [];
  let cipher: string = '';
  let dataCiphers: string[] = [];
  let fallback: string = '';
  let auth: string = '';
  let verifyName: string = '';
  let remoteCertTls: string = '';
  let tlsAuthDir: string = '';
  let remoteRandom: boolean = false;
  const warnings: string[] = [];

  for (let i = 0; i < directives.length; i++) {
    const tok: string[] = directives[i].split(/\s+/);
    const key: string = tok[0].toLowerCase();
    if (key === 'proto' && tok.length > 1) {
      proto = normProto(tok[1]);
    } else if (key === 'remote' && tok.length > 1) {
      const rawPort: number = tok.length > 2 ? Number.parseInt(tok[2], 10) : 1194;
      const port: number = Number.isFinite(rawPort) && rawPort > 0 && rawPort <= 65535 ? rawPort : 1194;
      let host: string = tok[1];
      if (ipMap[host] !== undefined && ipMap[host] !== '') {
        host = ipMap[host];
      }
      const s: Record<string, Object> = { 'server': host, 'server_port': port, 'network': proto };
      servers.push(s);
      // OpenVPN 语法：remote host [port] [proto]。逐服务器 proto 优先级高于全局 proto。
      remoteProto.push(tok.length > 3 ? normProto(tok[3]) : '');
    } else if (key === 'cipher' && tok.length > 1) {
      cipher = tok[1];
    } else if (key === 'data-ciphers' && tok.length > 1) {
      dataCiphers = tok[1].split(':');
    } else if (key === 'data-ciphers-fallback' && tok.length > 1) {
      fallback = tok[1];
    } else if (key === 'auth' && tok.length > 1) {
      auth = tok[1];
    } else if (key === 'remote-cert-tls' && tok.length > 1) {
      remoteCertTls = tok[1];
    } else if (key === 'verify-x509-name' && tok.length > 1) {
      verifyName = tok[1].replace(/^"|"$/g, '').replace(/^'|'$/g, '');
    } else if (key === 'remote-random') {
      remoteRandom = true;
    } else if (key === 'tls-auth' && tok.length > 2) {
      tlsAuthDir = tok[2] === '1' ? 'client' : (tok[2] === '0' ? 'server' : '');
    } else if (key === 'comp-lzo' || key === 'compress') {
      warnings.push('已忽略压缩指令（' + key + '）');
    }
  }

  if (servers.length === 0) {
    throw new Error('没有找到 remote 服务器（不是有效的 .ovpn）');
  }
  // 解析完全部指令后全局 proto 才是最终值（兼容 proto 写在 remote 后面）；逐服务器显式 proto 保持不变。
  for (let i = 0; i < servers.length; i++) {
    // 非空：该 remote 自己声明的协议覆盖全局；为空：采用解析完全部指令后的最终全局 proto。
    servers[i]['network'] = remoteProto[i] === '' ? proto : remoteProto[i];
  }
  if (blocks['ca'] === undefined && blocks['cert'] === undefined) {
    warnings.push('没有找到内嵌证书（<ca>/<cert>）');
  }

  const tls: Record<string, Object> = {};
  if (verifyName !== '') {
    tls['server_name'] = verifyName;
  }
  if (blocks['ca'] !== undefined && blocks['ca'] !== '') {
    tls['certificate'] = [blocks['ca']];
  }
  if (blocks['cert'] !== undefined && blocks['cert'] !== '') {
    tls['client_certificate'] = [blocks['cert']];
  }
  if (blocks['key'] !== undefined && blocks['key'] !== '') {
    tls['client_key'] = [blocks['key']];
  }
  if (remoteCertTls === 'server' || remoteCertTls === 'client') {
    tls['remote_certificate_tls'] = remoteCertTls;
  }
  if (blocks['tls-crypt'] !== undefined && blocks['tls-crypt'] !== '') {
    const cwCrypt: Record<string, Object> = { 'type': 'tls_crypt', 'key': [blocks['tls-crypt']] };
    tls['control_wrap'] = cwCrypt;
  } else if (blocks['tls-crypt-v2'] !== undefined && blocks['tls-crypt-v2'] !== '') {
    const cwCrypt2: Record<string, Object> = { 'type': 'tls_crypt_v2', 'key': [blocks['tls-crypt-v2']] };
    tls['control_wrap'] = cwCrypt2;
  } else if (blocks['tls-auth'] !== undefined && blocks['tls-auth'] !== '') {
    const cw: Record<string, Object> = { 'type': 'tls_auth', 'key': [blocks['tls-auth']] };
    if (tlsAuthDir !== '') {
      cw['direction'] = tlsAuthDir;
    }
    tls['control_wrap'] = cw;
  }

  if (dataCiphers.length === 0 && cipher !== '') {
    dataCiphers = [cipher];
  }
  if (fallback === '' && cipher !== '') {
    fallback = cipher;
  }

  const ep: Record<string, Object> = {
    'type': 'openvpn-client',
    'tag': 'ovpn',
    'mode': 'tls',
    'servers': servers,
    'tls': tls
  };
  if (auth !== '') {
    ep['auth'] = auth;
  }
  if (dataCiphers.length > 0) {
    ep['data_ciphers'] = dataCiphers;
  }
  if (fallback !== '') {
    ep['data_ciphers_fallback'] = fallback;
  }
  if (remoteRandom) {
    ep['remote_random'] = true;
  }
  const usedAuth: boolean = username !== '' || password !== '';
  if (username !== '') {
    ep['username'] = username;
  }
  if (password !== '') {
    ep['password'] = password;
  }
  if (usedAuth) {
    // 认证失败时允许重试（sing-box 默认 none 会把 AUTH_FAILED 当永久失败）
    ep['auth_retry'] = 'nointeract';
  }

  // 用 app 自带的完整配置做模板（rule_set / DNS 规则 / 各 selector 都在），
  // 只把代理出口接到 openvpn endpoint 上：selector「📦 sing-box」→ ovpn
  // 模板来自资源文件，正常不会坏；但用户可能编辑过 rawfile 同名的自定义模板，
  // 这里给出可读错误而不是裸 TypeError。
  let parsedTemplate: Object;
  try {
    parsedTemplate = JSON.parse(templateText) as Object;
  } catch (e) {
    throw new Error('配置模板不是合法 JSON：' + (e as Error).message);
  }
  const cfg: Record<string, Object> | undefined = jsonObject(parsedTemplate);
  if (cfg === undefined) {
    throw new Error('配置模板顶层必须是 JSON 对象');
  }
  cfg['endpoints'] = [ep];
  const rawOutbounds: Object | undefined = cfg['outbounds'];
  const oldOutbounds: Object[] =
    (rawOutbounds !== undefined && rawOutbounds !== null && Array.isArray(rawOutbounds))
      ? rawOutbounds as Object[] : [];
  let wired: boolean = false;
  const cleanOutbounds: Record<string, Object>[] = [];
  for (let i = 0; i < oldOutbounds.length; i++) {
    // 非对象条目既不能参与接线，也不能原样写回生成配置（sing-box 会拒绝整份配置）
    const o: Record<string, Object> | undefined = jsonObject(oldOutbounds[i]);
    if (o === undefined) {
      continue;
    }
    if (o['type'] === 'selector' && o['tag'] === '📦 sing-box') {
      o['outbounds'] = ['ovpn'];
      o['default'] = 'ovpn';
      wired = true;
    }
    cleanOutbounds.push(o);
  }
  if (!wired) {
    // 静默生成「没有出口」的配置只会让用户在启动时才看到一句内核报错
    throw new Error('默认模板里没有「📦 sing-box」选择器，无法把 OpenVPN 接进出口');
  }
  cfg['outbounds'] = cleanOutbounds as Object[];
  const oldLog: Record<string, Object> = jsonObject(cfg['log']) ?? {};
  oldLog['level'] = 'info';
  cfg['log'] = oldLog;
  const summary: OvpnSummary = {
    server: servers[0]['server'] as string,
    port: servers[0]['server_port'] as number,
    network: servers[0]['network'] as string,
    usedAuth: usedAuth
  };
  return { config: JSON.stringify(cfg, null, 2), summary: summary, warnings: warnings };
}
