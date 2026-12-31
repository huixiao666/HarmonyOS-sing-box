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
    // 恶意/异常 .ovpn 可以塞大量唯一 remote 域名，每个都串行等待系统 DNS 超时：
    // 在解析前限制唯一主机数量，超过直接报错取消导入，避免长时间卡死。
    if (Object.keys(map).length >= 64) {
      throw new Error('remote 服务器数量过多（最多 64 个不同主机），已取消导入');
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

function ovpnHeaderValue(header: Object | undefined, name: string): string {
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

async function httpGetText(url: string): Promise<string> {
  const client = http.createHttp();
  try {
    // 关闭 SDK 自动重定向并逐跳校验 https：否则 https 页面/订阅 302 到 http://
    // 会把含账号密码与私钥的 .ovpn 配置经明文链路拉回。
    let currentUrl: string = url;
    let resp: http.HttpResponse | null = null;
    for (let hop = 0; hop <= 5; hop++) {
      if (!currentUrl.startsWith('https://')) {
        throw new Error('重定向目标不是 https://，已拒绝（避免 .ovpn 凭据明文传输）');
      }
      const r: http.HttpResponse = await client.request(currentUrl, {
        method: http.RequestMethod.GET,
        connectTimeout: 15000,
        readTimeout: 30000,
        maxRedirects: 0,
        header: { 'User-Agent': 'Mozilla/5.0 (Linux; HarmonyOS) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36' },
        expectDataType: http.HttpDataType.STRING
      });
      const code: number = r.responseCode;
      if (code === 301 || code === 302 || code === 303 || code === 307 || code === 308) {
        const location: string = ovpnHeaderValue(r.header, 'location');
        if (location.length === 0) {
          throw new Error('HTTP ' + code + ' 重定向缺少 Location');
        }
        if (hop === 5) {
          throw new Error('重定向次数过多');
        }
        let nextUrl: string = location.trim();
        if (nextUrl.startsWith('//')) {
          nextUrl = 'https:' + nextUrl;
        } else if (nextUrl.startsWith('?')) {
          // RFC 3986：query-only 相对引用保留当前路径
          nextUrl = currentUrl.split('#')[0].split('?')[0] + nextUrl;
        } else if (nextUrl.startsWith('#')) {
          nextUrl = currentUrl.split('#')[0] + nextUrl;
        } else if (!nextUrl.startsWith('https://') && !nextUrl.startsWith('http://')) {
          nextUrl = toAbsoluteUrl(currentUrl, nextUrl);
        }
        if (!nextUrl.startsWith('https://')) {
          throw new Error('重定向目标不是 https://，已拒绝（避免 .ovpn 凭据明文传输）');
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
    if (text.length === 0) {
      throw new Error('服务器返回内容为空');
    }
    if (utf8ByteLength(text) > 2 * 1024 * 1024) {
      throw new Error('内容过大（超过 2 MB）');
    }
    return text;
  } finally {
    client.destroy();
  }
}

export function toAbsoluteUrl(base: string, link: string): string {
  if (link.startsWith('http://') || link.startsWith('https://')) {
    return link;
  }
  // 相对路径只能相对 base 的 scheme/authority/path 解析；query/fragment 中的 '/'
  // 不是目录分隔符（如 file.ovpn?next=/x + next.ovpn），旧实现会拼出完全错误的 URL。
  const cleanBase: string = base.split('#')[0].split('?')[0];
  const m: RegExpExecArray | null = /^https?:\/\/[^\/]+/.exec(cleanBase);
  const origin: string = m !== null ? m[0] : '';
  if (link.startsWith('/')) {
    return origin + link;
  }
  const slash: number = cleanBase.lastIndexOf('/');
  return (slash >= origin.length ? cleanBase.substring(0, slash + 1) : origin + '/') + link;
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

// sing-openvpn options_validation.go（validateDataChannelNames / validateDataCipherName）的精确白名单：
// 只要字段非空，就必须是这里的规范名；别名、小写、拼错的算法会让 NewClient 直接报错，
// 整条 openvpn endpoint 无法创建 → 整份配置启动失败。
const OVPN_AUTH_DIGESTS: string[] = ['SHA1', 'SHA224', 'SHA256', 'SHA384', 'SHA512', 'RIPEMD160', 'MD5', 'NONE'];
const OVPN_FIXED_CIPHERS: string[] = ['BF-CBC', 'DES-CBC', 'DES-EDE-CBC', 'DES-EDE3-CBC', 'CAST5-CBC',
  'AES-128-CBC', 'AES-192-CBC', 'AES-256-CBC', 'ARIA-128-CBC', 'ARIA-192-CBC', 'ARIA-256-CBC',
  'CAMELLIA-128-CBC', 'CAMELLIA-192-CBC', 'CAMELLIA-256-CBC', 'SEED-CBC', 'SM4-CBC',
  'AES-128-GCM', 'AES-192-GCM', 'AES-256-GCM', 'CHACHA20-POLY1305', 'NONE'];
// tlsStreamCipherSpec 接受「staticCipherKeySize 支持的 CBC 算法名 + -CFB/-OFB」；其余写法一律报
// "must use a canonical OpenVPN cipher name"。
const OVPN_STREAM_CIPHER_BASES: string[] = ['BF', 'DES', 'DES-EDE', 'DES-EDE3', 'CAST5',
  'AES-128', 'AES-192', 'AES-256', 'ARIA-128', 'ARIA-192', 'ARIA-256',
  'CAMELLIA-128', 'CAMELLIA-192', 'CAMELLIA-256', 'SEED', 'SM4', 'NONE'];

function stripOvpnQuotes(raw: string): string {
  const s: string = raw.trim();
  if (s.length >= 2 && ((s.startsWith('"') && s.endsWith('"')) || (s.startsWith("'") && s.endsWith("'")))) {
    return s.substring(1, s.length - 1).trim();
  }
  return s;
}

/** 规整 OpenVPN auth 摘要名；不在内核白名单返回 ''（调用方不写该字段，由内核用默认 SHA1）。 */
function normalizeOvpnAuth(raw: string): string {
  const upper: string = stripOvpnQuotes(raw).toUpperCase();
  if (upper === '') {
    return '';
  }
  const compact: string = upper.split('-').join('');
  if (OVPN_AUTH_DIGESTS.indexOf(upper) >= 0) {
    return upper;
  }
  if (OVPN_AUTH_DIGESTS.indexOf(compact) >= 0) {
    return compact;
  }
  return '';
}

/** 规整 OpenVPN 数据通道 cipher 名；不在白名单返回 ''。 */
function normalizeOvpnCipher(raw: string): string {
  const upper: string = stripOvpnQuotes(raw).toUpperCase();
  if (upper === '') {
    return '';
  }
  if (OVPN_FIXED_CIPHERS.indexOf(upper) >= 0) {
    return upper;
  }
  if (upper.endsWith('-CFB') || upper.endsWith('-OFB')) {
    const base: string = upper.substring(0, upper.length - 4);
    if (OVPN_STREAM_CIPHER_BASES.indexOf(base) >= 0) {
      return upper;
    }
  }
  return '';
}

/**
 * 按 OpenVPN 选项语法切词：支持单/双引号包住带空格的参数，并忽略行内 `#` / `;` 注释。
 * 旧实现用 split(/\s+/)：`verify-x509-name "My VPN" subject` 会被拆成 `"My` / `VPN"`，
 * `remote host 1194 udp # 备注` 会把 `#` 当成 proto。
 */
function splitOvpnDirective(line: string): string[] {
  const out: string[] = [];
  let cur: string = '';
  let quote: string = '';
  let started: boolean = false;
  for (let i = 0; i < line.length; i++) {
    const c: string = line.charAt(i);
    if (quote !== '') {
      if (c === quote) {
        quote = '';
      } else {
        cur += c;
      }
    } else if (c === '"' || c === "'") {
      quote = c;
      started = true;
    } else if (c === ' ' || c === '\t') {
      if (started) {
        out.push(cur);
        cur = '';
        started = false;
      }
    } else if ((c === '#' || c === ';') && !started) {
      break;
    } else {
      cur += c;
      started = true;
    }
  }
  if (started) {
    out.push(cur);
  }
  return out;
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
  let verifyNameType: string = '';
  let remoteCertTls: string = '';
  let tlsAuthDir: string = '';
  let remoteRandom: boolean = false;
  const warnings: string[] = [];

  for (let i = 0; i < directives.length; i++) {
    const tok: string[] = splitOvpnDirective(directives[i]);
    if (tok.length === 0) {
      continue;
    }
    const key: string = tok[0].toLowerCase();
    if (key === 'proto' && tok.length > 1) {
      proto = normProto(tok[1]);
    } else if (key === 'remote' && tok.length > 1) {
      let port: number = 1194;
      if (tok.length > 2) {
        const portText: string = stripOvpnQuotes(tok[2]);
        if (!/^[0-9]{1,5}$/.test(portText) || Number(portText) < 1 || Number(portText) > 65535) {
          // 旧实现用 parseInt：443abc→443、0x4d2→0、70000→回落 1194 或越界，导入“成功”却连错端口。
          const msg: string = 'remote ' + tok[1] + ' 端口非法（' + tok[2] + '），已忽略该 remote 服务器';
          if (warnings.indexOf(msg) < 0) {
            warnings.push(msg);
          }
          continue;
        }
        port = Number(portText);
      }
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
      verifyName = stripOvpnQuotes(tok[1]);
      // verify-x509-name <name> [subject|name|name-prefix]：第二参数决定比对证书的哪个字段，
      // 缺省 name。sing-box 支持 tls.server_name_type；旧实现忽略该参数，
      // `verify-x509-name xxx subject` 会按 CN/SAN 去找 subject DN 字符串，握手必然失败。
      if (tok.length > 2) {
        const nt: string = stripOvpnQuotes(tok[2]).toLowerCase();
        if (nt === 'subject' || nt === 'name' || nt === 'name-prefix') {
          verifyNameType = nt;
        }
      }
    } else if (key === 'remote-random') {
      remoteRandom = true;
    } else if (key === 'tls-auth' && tok.length > 1) {
      // tls-auth <file> [direction]：direction 继续识别；外部文件本身读不到，必须有内嵌 <tls-auth> 块
      if (tok.length > 2) {
        const dir: string = stripOvpnQuotes(tok[2]);
        tlsAuthDir = dir === '1' ? 'client' : (dir === '0' ? 'server' : '');
      }
      if ((blocks['tls-auth'] === undefined || blocks['tls-auth'] === '') && tok[1].length > 0) {
        const msg: string = '配置引用了外部文件 tls-auth ' + stripOvpnQuotes(tok[1]) +
          '，只支持内嵌 <tls-auth> 块；导入后可能无法连接';
        if (warnings.indexOf(msg) < 0) {
          warnings.push(msg);
        }
      }
    } else if ((key === 'ca' || key === 'cert' || key === 'key' || key === 'tls-crypt' ||
      key === 'tls-crypt-v2') && tok.length > 1) {
      // 常见本地 .ovpn 写成 ca ca.crt / cert client.crt / key client.key：只认内嵌块。
      // 静默忽略会生成缺证书/私钥的配置，导入提示成功但握手必然失败；至少给出可见告警。
      if ((blocks[key] === undefined || blocks[key] === '') && tok[1].length > 0) {
        const msg: string = '配置引用了外部文件 ' + key + ' ' + stripOvpnQuotes(tok[1]) +
          '，只支持内嵌 <' + key + '> 块；导入后可能无法连接';
        if (warnings.indexOf(msg) < 0) {
          warnings.push(msg);
        }
      }
    } else if (key === 'auth-user-pass') {
      // 凭据可以内嵌在 <auth-user-pass>user\npass</auth-user-pass>；外部文件引用则读不到，
      // 必须明确告警，否则导入成功却因缺账号密码握手失败。
      if (tok.length > 1 && (blocks['auth-user-pass'] === undefined || blocks['auth-user-pass'] === '') &&
        tok[1].length > 0) {
        const msg: string = '配置引用了外部凭据文件 auth-user-pass ' + stripOvpnQuotes(tok[1]) +
          '，无法读取；请在导入对话框填写用户名和密码';
        if (warnings.indexOf(msg) < 0) {
          warnings.push(msg);
        }
      }
    } else if (key === 'key-direction' && tok.length > 1) {
      // VPN Gate 等标准 .ovpn：密钥在 <tls-auth>…</tls-auth> 内嵌块里，方向由独立的
      // `key-direction 1` 指令给出。旧实现只认 `tls-auth <file> <dir>` 的行内方向，
      // 生成的 control_wrap 缺 direction → sing-openvpn 按双向密钥处理 → 与服务器单向密钥不一致，握手失败。
      const dirKey: string = stripOvpnQuotes(tok[1]);
      if (dirKey === '1') {
        tlsAuthDir = 'client';
      } else if (dirKey === '0') {
        tlsAuthDir = 'server';
      }
    } else if (key === 'comp-lzo' || key === 'compress') {
      warnings.push('已忽略压缩指令（' + key + '）');
    }
  }

  if (servers.length === 0) {
    throw new Error(warnings.length > 0 ? '没有找到有效的 remote 服务器：' + warnings.join('；')
      : '没有找到 remote 服务器（不是有效的 .ovpn）');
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
    if (verifyNameType !== '') {
      tls['server_name_type'] = verifyNameType;
    }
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

  // OpenVPN 配置里的算法名大小写/连字符写法五花八门（sha256、SHA-256、aes-256-gcm），
  // 而 sing-openvpn 的 validateDataChannelNames 要求严格规范名，否则 NewClient 报
  // "must use a canonical OpenVPN cipher/digest name" 拒绝整条 endpoint。
  const cleanAuth: string = normalizeOvpnAuth(auth);
  if (auth.trim() !== '' && cleanAuth === '') {
    warnings.push('已忽略不支持的 auth 摘要：' + auth.trim());
  }
  const cleanCipher: string = normalizeOvpnCipher(cipher);
  if (cipher.trim() !== '' && cleanCipher === '') {
    warnings.push('已忽略不支持的 cipher：' + cipher.trim());
  }
  const cleanDataCiphers: string[] = [];
  for (let i = 0; i < dataCiphers.length; i++) {
    const rawItem: string = dataCiphers[i].trim();
    if (rawItem === '') {
      continue;
    }
    const norm: string = normalizeOvpnCipher(rawItem);
    if (norm === '') {
      const msg: string = '已忽略不支持的 data-ciphers 项：' + rawItem;
      if (warnings.indexOf(msg) < 0) {
        warnings.push(msg);
      }
    } else if (cleanDataCiphers.indexOf(norm) < 0) {
      cleanDataCiphers.push(norm);
    }
  }
  let cleanFallback: string = normalizeOvpnCipher(fallback);
  if (fallback.trim() !== '' && cleanFallback === '') {
    warnings.push('已忽略不支持的 data-ciphers-fallback：' + fallback.trim());
  }
  if (cleanDataCiphers.length === 0 && cleanCipher !== '') {
    cleanDataCiphers.push(cleanCipher);
  }
  if (cleanFallback === '' && cleanCipher !== '') {
    cleanFallback = cleanCipher;
  }

  const ep: Record<string, Object> = {
    'type': 'openvpn-client',
    'tag': 'ovpn',
    'mode': 'tls',
    'servers': servers,
    'tls': tls
  };
  if (cleanAuth !== '') {
    ep['auth'] = cleanAuth;
  }
  if (cleanDataCiphers.length > 0) {
    ep['data_ciphers'] = cleanDataCiphers;
  }
  if (cleanFallback !== '') {
    ep['data_ciphers_fallback'] = cleanFallback;
  }
  if (remoteRandom) {
    ep['remote_random'] = true;
  }
  // 内嵌 <auth-user-pass> 解析：第一行用户名、第二行密码；用户在导入对话框填写的优先。
  let embeddedUser: string = '';
  let embeddedPass: string = '';
  const authBlock: string | undefined = blocks['auth-user-pass'];
  if (authBlock !== undefined && authBlock.length > 0) {
    const authLines: string[] = authBlock.split('\n');
    if (authLines.length >= 2 && authLines[0].trim().length > 0 && authLines[1].length > 0) {
      embeddedUser = authLines[0].trim();
      embeddedPass = authLines[1];
    } else {
      warnings.push('内嵌 <auth-user-pass> 格式不完整（需要两行：用户名与密码）');
    }
  }
  const finalUser: string = username !== '' ? username : embeddedUser;
  const finalPass: string = password !== '' ? password : embeddedPass;
  const usedAuth: boolean = finalUser !== '' || finalPass !== '';
  if (finalUser !== '') {
    ep['username'] = finalUser;
  }
  if (finalPass !== '') {
    ep['password'] = finalPass;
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
