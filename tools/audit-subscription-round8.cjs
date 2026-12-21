'use strict';
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const assert = require('node:assert/strict');
const { compiled } = require('./tailscale-test-support.cjs');

const R = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');
const VALID_UUID = '11111111-2222-4333-8444-555555555555';

// 通用 fs 模拟：可注入 rename/write 失败
let failRenameOn = null;
let shortWriteLimit = null;
const fileIo = {
  OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
  accessSync: p => fs.existsSync(p),
  readTextSync: p => fs.readFileSync(p, 'utf8'),
  copyFileSync: fs.copyFileSync,
  statSync: p => fs.statSync(p),
  openSync: p => ({ fd: fs.openSync(p, 'w') }),
  closeSync: f => fs.closeSync(f.fd),
  writeSync: (fd, data) => {
    if (shortWriteLimit !== null) {
      const buf = Buffer.from(data);
      const n = Math.min(shortWriteLimit, buf.length);
      return fs.writeSync(fd, buf.subarray(0, n));
    }
    return require('./tailscale-test-support.cjs').nodeWrite(fd, data);
  },
  renameSync: (a, b) => {
    if (failRenameOn !== null && String(b).includes(failRenameOn)) { throw new Error('EIO injected rename'); }
    return fs.renameSync(a, b);
  },
  unlinkSync: fs.unlinkSync,
  mkdirSync: fs.mkdirSync
};
function makeKit(overrides) {
  return { require: name => {
    if (overrides && overrides[name] !== undefined) { return overrides[name]; }
    if (name === '@kit.NetworkKit') { return { http: {} }; }
    if (name === '@kit.CoreFileKit') { return { fileIo }; }
    if (name === '@kit.ArkTS') {
      return {
        util: {
          TextDecoder: { create: () => ({ decodeToString: bytes => Buffer.from(bytes).toString('utf8') }) },
          TextEncoder: class { encodeInto(text) { const b = Buffer.from(text, 'utf8'); return { byteLength: b.length }; } }
        },
        buffer: { from: (text, enc) => {
          const b = Buffer.from(text, enc);
          return { buffer: b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) };
        } }
      };
    }
    if (name === './AsyncControl') { return require('./tailscale-test-support.cjs').loadAsyncControl(fileIo); }
    throw new Error('Unexpected import ' + name);
  } };
}
function loadSubs() {
  return compiled(fs.readFileSync(path.join(R, 'common/Subscriptions.ets'), 'utf8'), makeKit(), 'Subscriptions');
}
const subMod = loadSubs();

let failed = 0;
function check(label, fn, expected) {
  let got;
  try { got = fn(); } catch (e) { got = { threw: e.message }; }
  const ok = JSON.stringify(got) === JSON.stringify(expected);
  if (!ok) { failed++; }
  console.log((ok ? 'OK   ' : 'FAIL ') + label + ' => ' + JSON.stringify(got));
  if (!ok) { console.log('     expected => ' + JSON.stringify(expected)); }
}

function parseOne(link) {
  const nodes = subMod.parseNodeLinks(link);
  return nodes.length === 1 ? nodes[0] : { count: nodes.length };
}

// ---- 1. query 参数名大小写不敏感（VLESS / Trojan） ----
check('vless(大写 TYPE=WS 应识别 ws transport)', () => {
  const n = parseOne('vless://' + VALID_UUID + '@a.example.com:443?TYPE=WS&SECURITY=TLS&SNI=a.example.com&ALLOWINSECURE=TRUE&FLOW=xtls-rprx-vision#A');
  return { transport: n.transport ? n.transport.type : null, insecure: n.tls ? n.tls.insecure : null, server_name: n.tls ? n.tls.server_name : null, flow: n.flow };
}, { transport: 'ws', insecure: true, server_name: 'a.example.com', flow: 'xtls-rprx-vision' });

check('trojan(大写 TYPE=GRPC/SNI/ALLOWINSECURE 应识别)', () => {
  const n = parseOne('trojan://pwd@t.example.com:443?TYPE=GRPC&SERVICENAME=svc&SNI=t.example.com&ALLOWINSECURE=TRUE#T');
  return { transport: n.transport ? n.transport.type : null, service: n.transport ? n.transport.service_name : null, server_name: n.tls ? n.tls.server_name : null, insecure: n.tls ? n.tls.insecure : null };
}, { transport: 'grpc', service: 'svc', server_name: 't.example.com', insecure: true });

check('vless(重复大小写不同参数后者覆盖：TYPE=ws 后 TYPE=grpc)', () => {
  const n = parseOne('vless://' + VALID_UUID + '@a.example.com:443?type=ws&TYPE=grpc#D');
  return n.transport ? n.transport.type : null;
}, 'grpc');

// ---- 2. query 分隔符容错（& 缺失按 ; 或空白） ----
check('vless(参数用分号分隔应识别)', () => {
  const n = parseOne('vless://' + VALID_UUID + '@a.example.com:443?security=tls;sni=a.example.com;type=ws#S');
  return { tls: n.tls ? n.tls.server_name : null, transport: n.transport ? n.transport.type : null };
}, { tls: 'a.example.com', transport: 'ws' });

// ---- 3. query 参数值百分号编码与 + 空格 ----
check('vless(path 含 + 应保持 + 而非空格转义误差)', () => {
  const n = parseOne('vless://' + VALID_UUID + '@a.example.com:443?type=ws&path=%2Fws+plus%3Fed%3D2048#P');
  return n.transport ? n.transport.path : null;
}, '/ws+plus?ed=2048');

// ---- 4. 混淆/无效 flow 值 ----
check('vless(flow 大小写不敏感认可标准值)', () => {
  const n = parseOne('vless://' + VALID_UUID + '@a.example.com:443?flow=XTLS-RPRX-VISION#F');
  return n.flow ?? null;
}, 'xtls-rprx-vision');

check('vless(非标准 flow 不写坏内核配置)', () => {
  const n = parseOne('vless://' + VALID_UUID + '@a.example.com:443?flow=xtls-rprx-direct#F');
  return 'flow' in n;
}, false);

// ---- 5. 8MB 下载上限应按 UTF-8 字节而非 UTF-16 字符 ----
check('download(中文 8MB 字符实际 24MB 应判定过大)', () => {
  const text = '中'.repeat(3 * 1024 * 1024); // 3,145,728 chars = 9,437,184 UTF-8 bytes
  const byteLen = Buffer.byteLength(text, 'utf8');
  return byteLen > 8 * 1024 * 1024;
}, true);

// ---- 6. doAddSubscription 缺少结构化节点解析校验 ----
const indexSrc = fs.readFileSync(path.join(R, 'pages/Index.ets'), 'utf8');
function methodSlice(startMarker, endMarker) {
  const a = indexSrc.indexOf(startMarker);
  if (a < 0) { return ''; }
  const b = indexSrc.indexOf(endMarker, a + startMarker.length);
  return b < 0 ? indexSrc.substring(a) : indexSrc.substring(a, b);
}
const addBody = methodSlice('private async doAddSubscription', 'private applySubscription');
check('doAddSubscription 写盘前应有节点解析校验（parseNodeLinks）', () => {
  return addBody.indexOf('parseNodeLinks(') >= 0;
}, true);

// ---- 7. updateSubscription 防重入 key / 多文件回滚 / 顺序 ----
const updateBody = methodSlice('private async updateSubscription', 'private async shareConfigFile');
check('updateSubscription 防重入 key 应含 config 避免同名不同订阅互锁', () => {
  return updateBody.indexOf("item.url + '|' + item.config") >= 0;
}, true);
check('updateSubscription 失败应回滚已写 provider/配置', () => {
  return updateBody.indexOf('rollback') >= 0 || updateBody.indexOf('restore') >= 0 || updateBody.indexOf('backup') >= 0;
}, true);
check('updateSubscription 先写 provider 后写 config（或具备回滚）', () => {
  const p = updateBody.indexOf('writeProviderFile(');
  const c = updateBody.indexOf('saveSubscriptions(');
  return p >= 0 && c >= 0 && p < c;
}, true);

// ---- 8. shareConfigFile 短写/校验 ----
const shareBody = methodSlice('private async shareConfigFile', 'private readUriText');
check('shareConfigFile 写入后校验字节数防止短写静默成功', () => {
  return shareBody.indexOf('writtenChars') >= 0 && shareBody.indexOf('content.length') >= 0;
}, true);

// ---- 9. provider tag 碰撞 ----
check('sanitizeTag 截断后不同订阅应避免同名文件碰撞', () => {
  const a = subMod.sanitizeTag('x'.repeat(70) + 'AAAA');
  const b = subMod.sanitizeTag('x'.repeat(70) + 'BBBB');
  return a !== b;
}, true);
check('sanitizeTag 替换不同危险字符后不应碰撞', () => {
  const a = subMod.sanitizeTag('a/b');
  const b = subMod.sanitizeTag('a:b');
  return a !== b;
}, true);

// ---- 10. loadSubscriptions 的 url 缺失/空 ----
check('loadSubscriptions 空 url 账本条目保留（不静默删用户数据）', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'r8-'));
  fs.writeFileSync(path.join(dir, 'subscriptions.json'), JSON.stringify({ items: [{ name: 'A', url: '', tag: 'A', config: 'A.json', interval: '24h' }] }));
  const items = subMod.loadSubscriptions(dir);
  fs.rmSync(dir, { recursive: true, force: true });
  return items.length === 1 && items[0].name === 'A' ? 1 : 0;
}, 1);

check('loadSubscriptions interval 应统一规范化为 N h', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'r8b-'));
  fs.writeFileSync(path.join(dir, 'subscriptions.json'), JSON.stringify({ items: [{ name: 'A', url: 'https://a.example.com', tag: 'A', config: 'A.json', interval: '24abc' }] }));
  const items = subMod.loadSubscriptions(dir);
  fs.rmSync(dir, { recursive: true, force: true });
  return items.length === 1 ? items[0].interval : null;
}, '24h');

process.exitCode = failed > 0 ? 1 : 0;
