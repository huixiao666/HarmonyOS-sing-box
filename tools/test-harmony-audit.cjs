'use strict';
// Focused regressions for the 1.1.1 audit fixes. Runs the real product modules
// (transpiled with the bundled ArkTS compiler) against Node's file system.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { test } = require('node:test');
const { compiled, common, fileIo } = require('./tailscale-test-support.cjs');
const { methods } = require('./test-tailscale-review.cjs');

const root = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');

function temp(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'harmony-audit-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
}

function asyncControl() {
  // util.TextDecoder 在设备上提供 decodeToString；Node 只有 decode，做一层等价映射。
  const decoder = {
    create: (enc, opt) => {
      const impl = new TextDecoder(enc, opt);
      return { decodeToString: input => impl.decode(input) };
    }
  };
  const compatBuffer = require('./tailscale-test-support.cjs').compatBuffer();
  return compiled(fs.readFileSync(path.join(root, 'common/AsyncControl.ets'), 'utf8'), {
    require: name => name === '@kit.ArkTS' ? { util: { TextDecoder: decoder }, buffer: compatBuffer }
      : (name === '@kit.CoreFileKit' ? { fileIo: {} } : {})
  });
}

test('PollGate invalidates in-flight results on pause and on resume', () => {
  const gate = new (asyncControl().PollGate)();
  const first = gate.current();
  assert.equal(gate.stillCurrent(first), true);
  gate.pause();
  assert.equal(gate.active, false);
  assert.equal(gate.stillCurrent(first), false);
  gate.resume();
  assert.equal(gate.active, true);
  assert.equal(gate.stillCurrent(first), false, 'resume must not revive stale work');
  assert.equal(gate.stillCurrent(gate.current()), true);
});

test('utf8LogTail drops the partial scalar, keeps valid UTF-8 and rejects broken tails', () => {
  const { utf8LogTail } = asyncControl();
  const text = Buffer.from('旧行\n中文🌐日志\n下一行\n', 'utf8');
  const bytes = text.buffer.slice(text.byteOffset, text.byteOffset + text.length);
  assert.equal(utf8LogTail(bytes, text.length, false), '旧行\n中文🌐日志\n下一行\n');

  // 切在 3 字节 '中' 的中间：严格解码必须失败，交给调用方走对齐回退。
  const cut = text.indexOf(Buffer.from('中文', 'utf8')) + 1;
  const tail = bytes.slice(cut);
  assert.throws(() => utf8LogTail(tail, tail.byteLength, false), 'strict decode rejects a half scalar');
  // droppedPrefix：首行是半行，整段丢到第一个 LF（含），其后的完整行保留。
  assert.equal(utf8LogTail(tail, tail.byteLength, true), '下一行\n');
  // KernelConfig 的回退路径从首个 LF 本身开始切片，结果必须与上面一致。
  const fromLF = bytes.slice(text.indexOf(0x0a, cut));
  assert.equal(utf8LogTail(fromLF, fromLF.byteLength, true), '下一行\n');
  // 没有 LF 就无法安全对齐：返回空串，调用方据此放弃裁剪而不是写坏文件。
  const noLF = Buffer.from('半行没有换行', 'utf8');
  assert.equal(utf8LogTail(noLF.buffer.slice(noLF.byteOffset, noLF.byteOffset + noLF.length), noLF.length, true), '');
});

test('trimRuntimeLog keeps whole lines, survives short reads and never empties the log', t => {
  const dir = temp(t);
  const log = path.join(dir, 'kernel.log');
  const shortRead = { on: false };
  const io = Object.assign(fileIo(), {
    statSync: p => fs.statSync(p),
    // r19：共享 fileIo() 的 OpenMode 已改为设备真实位值（READ_ONLY=0 / WRITE_ONLY=1 / CREATE=0o100 / TRUNC=0o1000）。
    // 旧覆盖按早期模拟常量 `flags & 4` 判断，在真实位值下写打开不再截断，会把旧尾部留在文件里。
    // 这里按真实语义：只读(0) 用 'r'，其余写打开（trimRuntimeLog 用 WRITE_ONLY|CREATE|TRUNC）用 'w'。
    openSync: (p, flags) => ({ fd: fs.openSync(p, (flags ?? 0) === 0 ? 'r' : 'w') }),
    readSync: (fd, buffer, options) => {
      const view = buffer instanceof ArrayBuffer ? new Uint8Array(buffer) : buffer;
      const want = Math.min(options?.length ?? view.byteLength, view.byteLength);
      const length = shortRead.on ? Math.min(want, 37) : want;
      return fs.readSync(fd, view, 0, length, typeof options?.offset === 'number' ? options.offset : null);
    },
    writeSync: (fd, data, options) => {
      if (typeof data === 'string') { return fs.writeSync(fd, data); }
      const view = data instanceof ArrayBuffer ? new Uint8Array(data) : data;
      return fs.writeSync(fd, view, 0, view.byteLength, typeof options?.offset === 'number' ? options.offset : null);
    }
  });
  // r19：KernelConfig 现在经 ./AsyncControl 的 writeAllText / writeAllBytesView 写盘；把同一份 io 交给它，
  // 否则会落到默认桩、与这里的 fd 不匹配。loadAsyncControl 的 util.TextEncoder 返回完整 Uint8Array 字节。
  io['AsyncControl'] = require('./tailscale-test-support.cjs').loadAsyncControl(io);
  const kernel = common('KernelConfig', io, { './AsyncControl': io['AsyncControl'] });
  const body = 'first line\n' + 'x'.repeat(300) + '\n中文日志\nlast line\n';
  const original = Buffer.concat([Buffer.from(body, 'utf8'), Buffer.alloc(400, 0x41)]);

  // keep=500 starts inside the padding, so the result must begin on a line boundary.
  fs.writeFileSync(log, original);
  kernel.trimRuntimeLog(log, 100, 500, false);
  const trimmed = fs.readFileSync(log, 'utf8');
  assert.ok(trimmed.length > 0 && trimmed.length < original.length, 'oversized log is trimmed');
  assert.ok(trimmed.endsWith('AAAA'), 'the newest bytes survive');
  assert.ok(!trimmed.includes('\uFFFD'), 'no replacement character is written');

  // Short reads must produce exactly the same file as one full read.
  fs.writeFileSync(log, original);
  shortRead.on = true;
  kernel.trimRuntimeLog(log, 100, 500, false);
  assert.equal(fs.readFileSync(log, 'utf8'), trimmed, 'short reads do not lose bytes');

  // A multibyte scalar split by the keep window is aligned away, not written broken.
  fs.writeFileSync(log, original);
  const cut = original.indexOf(Buffer.from('中文', 'utf8')) + 1;
  kernel.trimRuntimeLog(log, 100, original.length - cut, false);
  const aligned = fs.readFileSync(log, 'utf8');
  assert.ok(!aligned.includes('\uFFFD'), 'split scalar is aligned to a newline');
  assert.ok(aligned.length > 0, 'alignment keeps the tail');

  // No newline in the kept window: leave the file untouched instead of truncating it.
  fs.writeFileSync(log, 'abcdefghij');
  kernel.trimRuntimeLog(log, 4, 3, false);
  assert.equal(fs.readFileSync(log, 'utf8'), 'abcdefghij', 'no-newline tail is not emptied');

  // A running kernel keeps its append fd: trimming must be a no-op.
  fs.writeFileSync(log, original);
  kernel.trimRuntimeLog(log, 100, 500, true);
  assert.deepEqual(fs.readFileSync(log), original, 'running kernel is never trimmed');
});

function transferFixture(t, options) {
  const dir = temp(t);
  const source = path.join(dir, 'input.bin');
  const target = path.join(dir, 'target.bin');
  const payload = Buffer.alloc(70000);
  for (let i = 0; i < payload.length; i++) { payload[i] = (i * 61 + 19) & 255; }
  fs.writeFileSync(source, options.empty ? Buffer.alloc(0) : payload);
  fs.writeFileSync(target, Buffer.alloc(0));
  const state = { reads: [], jobs: [], closed: 0, unlinked: '', source, target };
  const wire = options.shortWire ? payload.subarray(0, 17) : payload;
  const client = {
    async call(action, request) {
      state.jobs.push([action, request]);
      if (action === 'file-create') { return { Job: { ID: 'job-send' } }; }
      if (action === 'file-open') { return { Job: { ID: 'job-download', Size: options.declared ?? wire.length } }; }
      if (action === 'job-cancel') { if (options.cancelFails) { throw new Error('cancel failed'); } return {}; }
      if (action === 'file-chunk') {
        if (options.chunkFails && state.jobs.filter(j => j[0] === 'file-chunk').length === 2) { throw new Error('chunk failed'); }
        return {};
      }
      if (action === 'file-read') {
        if (options.stalled) { return { Offset: request.Offset, Data: Buffer.from('a').toString('base64') }; }
        if (options.wrongOffset) { return { Offset: request.Offset + 5, Data: wire.subarray(0, 4).toString('base64') }; }
        return { Offset: request.Offset + wire.length, Data: wire.toString('base64') };
      }
      return {};
    }
  };
  let realTempFd = null;
  const io = Object.assign(fileIo(), {
    OpenMode: { CREATE: 1, READ_ONLY: 2, READ_WRITE: 3, TRUNC: 4 },
    statSync: p => ({ size: fs.statSync(p === 'input' ? state.source : p).size }),
    openSync: p => {
      if (p === state.source) { return { fd: 'input', name: path.basename(p) }; }
      if (p === state.target) { return { fd: 'target', name: path.basename(p) }; }
      // 第 38 轮起下载先写同目录唯一临时文件；临时文件必须落到真实磁盘，成功后再 rename。
      fs.mkdirSync(path.dirname(p), { recursive: true });
      realTempFd = fs.openSync(p, 'w+');
      return { fd: 'temp', name: path.basename(p) };
    },
    closeSync: file => {
      state.closed++;
      if (file && file.fd === 'temp' && realTempFd !== null) { fs.closeSync(realTempFd); realTempFd = null; }
    },
    unlinkSync: p => { state.unlinked = p; if (fs.existsSync(p)) fs.unlinkSync(p); },
    readSync: (fd, buffer, opt) => {
      assert.equal(fd, 'input');
      state.reads.push({ offset: opt?.offset ?? 0, length: opt?.length ?? 0 });
      const start = opt?.offset ?? 0;
      // Model a regular file: a read returns what was asked for, capped by EOF.
      const length = Math.min(opt?.length ?? 0, payload.length - start);
      assert.ok(length > 0, 'product must not read past EOF');
      new Uint8Array(buffer).set(payload.subarray(start, start + length));
      return length;
    },
    writeSync: (fd, data) => {
      const view = data instanceof ArrayBuffer ? new Uint8Array(data) : Buffer.from(data);
      if (fd === 'temp') { return fs.writeSync(realTempFd, view); }
      assert.equal(fd, 'target');
      return fs.writeSync(state.targetFd, view, 0, view.byteLength, fs.fstatSync(state.targetFd).size);
    }
  });
  state.targetFd = fs.openSync(target, 'r+');
  t.after(() => fs.closeSync(state.targetFd));
  const module = compiled(fs.readFileSync(path.join(root, 'common/TailscaleFiles.ets'), 'utf8'), {
    require: name => {
      if (name === '@kit.AbilityKit') { return {}; }
      if (name === '@kit.CoreFileKit') { return { fileIo: io }; }
      if (name === '@kit.ArkTS') {
        return { util: {
          generateRandomUUID: () => 'generated-job-id',
          Base64Helper: class {
            encodeToStringSync(data) { return Buffer.from(data).toString('base64'); }
            decodeSync(text) { return new Uint8Array(Buffer.from(text, 'base64')); }
          }
        } };
      }
      if (name === './TailscaleClient') { return { TailscaleClient: class {}, TailscaleRequest: class {} }; }
      throw new Error('unexpected import ' + name);
    }
  });
  return { files: module.TailscaleFiles, state, payload, client, wire };
}

test('send reads with absolute offsets and uploads each chunk once', async t => {
  const f = transferFixture(t, {});
  const id = await f.files.send(f.client, 'tag', 'peer', f.state.source, '');
  assert.equal(id, 'job-send');
  assert.deepEqual(f.state.reads, [{ offset: 0, length: 65536 }, { offset: 65536, length: 70000 - 65536 }],
    'each chunk is read from its own offset, not from 0');
  const chunks = f.state.jobs.filter(j => j[0] === 'file-chunk');
  assert.deepEqual(chunks.map(j => j[1].Offset), [0, 65536]);
  const uploaded = Buffer.concat(chunks.map(j => Buffer.from(j[1].Data, 'base64')));
  assert.deepEqual(uploaded, f.payload, 'uploaded bytes equal the source file');
  assert.equal(f.state.jobs[f.state.jobs.length - 1][0], 'file-commit');
  assert.equal(f.state.closed, 1, 'the source descriptor is closed');
});

test('send generates a group id when the caller passes an empty one', async t => {
  const f = transferFixture(t, {});
  await f.files.send(f.client, 'tag', 'peer', f.state.source, '');
  assert.equal(f.state.jobs[0][1].GroupID, 'generated-job-id');
});

test('send reports the original error and still asks the peer to cancel', async t => {
  const f = transferFixture(t, { chunkFails: true, cancelFails: true });
  await assert.rejects(() => f.files.send(f.client, 'tag', 'peer', f.state.source, 'group'), /chunk failed/);
  assert.equal(f.state.jobs.filter(j => j[0] === 'job-cancel').length, 1, 'cancel is attempted once');
  assert.equal(f.state.closed, 1);
});

test('download writes every byte and removes a partial file on failure', async t => {
  const ok = transferFixture(t, {});
  await ok.files.download(ok.client, 'tag', 'name', ok.state.target);
  assert.deepEqual(fs.readFileSync(ok.state.target), ok.payload);
  assert.equal(ok.state.closed, 1, 'target descriptor is closed');

  const bad = transferFixture(t, { wrongOffset: true });
  fs.writeFileSync(bad.state.target, Buffer.from('keep-existing-target'));
  await assert.rejects(() => bad.files.download(bad.client, 'tag', 'name', bad.state.target), /偏移/);
  assert.equal(bad.state.unlinked.includes('.taildrop-part-'), true, 'only the temporary partial download is deleted');
  assert.equal(fs.readFileSync(bad.state.target, 'utf8'), 'keep-existing-target', 'failed download leaves existing target intact');
  assert.deepEqual(fs.readdirSync(path.dirname(bad.state.target)).filter(name => name.includes('.taildrop-part-')), [], 'no staging file remains');
});

test('download stops on a stalled offset instead of looping forever', async t => {
  const f = transferFixture(t, { stalled: true });
  await assert.rejects(() => f.files.download(f.client, 'tag', 'name', f.state.target), /偏移/);
});

test('download of an empty file creates an empty target', async t => {
  const f = transferFixture(t, { empty: true, declared: 0 });
  await f.files.download(f.client, 'tag', 'name', f.state.target);
  assert.equal(fs.statSync(f.state.target).size, 0);
  assert.equal(f.state.jobs.filter(j => j[0] === 'file-read').length, 0);
});

test('quality page cancel invalidates the in-flight probe result', async () => {
  let release = () => {};
  let probes = 0;
  const view = Object.assign(
    new (compiled('export class View { ' + methods('pages/Index', ['runQualityPage', 'cancelQualityTest']) + ' }').View)(),
    {
      qRunning: false, qSerial: true, qResult: '', qUrl: 'https://fixture.example/', qHttp3: false, qMax: 30,
      proxyFetch: () => { probes++; return new Promise(resolve => { release = () => resolve(204); }); }
    }
  );
  const running = view.runQualityPage();
  await new Promise(setImmediate);
  assert.deepEqual([view.qRunning, probes], [true, 1]);
  view.cancelQualityTest();
  release();
  await running;
  assert.equal(view.qRunning, false);
  assert.equal(view.qResult, '已取消测试', 'cancel message is not overwritten by the late result');
  assert.equal(probes, 1, 'no extra probe starts after cancel');
});

test('quality page cancel + immediate restart isolates the new run from the stale warm-up', async () => {
  const warmups = [];
  let probes = 0;
  const view = Object.assign(
    new (compiled('export class View { ' + methods('pages/Index', ['runQualityPage', 'cancelQualityTest']) + ' }').View)(),
    {
      qRunning: false, qSerial: true, qResult: '', qUrl: 'https://fixture.example/', qHttp3: false, qMax: 30,
      proxyFetch: () => {
        probes++;
        if (probes <= 2) {
          return new Promise(resolve => { warmups.push(() => resolve(204)); });
        }
        return Promise.resolve(204);
      }
    }
  );
  const first = view.runQualityPage();
  await new Promise(setImmediate);
  assert.equal(probes, 1);
  view.cancelQualityTest();
  assert.equal(view.qRunning, false);
  const second = view.runQualityPage();
  await new Promise(setImmediate);
  assert.deepEqual([view.qRunning, probes], [true, 2], 'new run starts its own warm-up');
  warmups.shift()();
  await new Promise(setImmediate);
  assert.equal(view.qRunning, true, 'stale run must not clear the new run flag');
  assert.equal(view.qResult, '测试中…', 'stale run must not overwrite the new result');
  warmups.shift()();
  await Promise.all([first, second]);
  assert.equal(probes, 14, '2 warm-ups + 12 serial probes');
  assert.equal(view.qRunning, false);
  assert.ok(view.qResult.includes('第 12 次：'), 'new run completes all 12 probes');
  assert.ok(!view.qResult.includes('已取消测试'), 'cancel message stays out of the new run');
});

// ---------------- 第二轮：状态/配置解析与文件分类 ----------------

function vpnStateModule(io) {
  return compiled(fs.readFileSync(path.join(root, 'common/VpnState.ets'), 'utf8'), {
    require: name => name === '@kit.CoreFileKit' ? { fileIo: io }
      : (name === './AsyncControl' ? require('./tailscale-test-support.cjs').loadAsyncControl(io) : {})
  });
}

test('isVpnDesired reads the on field instead of any "true" substring', t => {
  const dir = temp(t);
  const io = fileIo();
  const vpnState = vpnStateModule(io);
  const file = path.join(dir, 'vpn-desired.json');

  // 关键回归：off 状态下文件里出现别的 true 字段，不能把 VPN 又拉起来
  fs.writeFileSync(file, '{"on":false,"auto":true}');
  assert.equal(vpnState.isVpnDesired(dir), false);

  fs.writeFileSync(file, '{"on":true,"ts":1}');
  assert.equal(vpnState.isVpnDesired(dir), true);

  // 历史格式（字符串布尔）
  fs.writeFileSync(file, '{"on":"true"}');
  assert.equal(vpnState.isVpnDesired(dir), true);

  // 半截文件：宁可让用户手动开，也不要误连
  fs.writeFileSync(file, '{"on":tr');
  assert.equal(vpnState.isVpnDesired(dir), false);

  // 空文件 / 缺字段
  fs.writeFileSync(file, '');
  assert.equal(vpnState.isVpnDesired(dir), false);
  fs.writeFileSync(file, '{"ts":123}');
  assert.equal(vpnState.isVpnDesired(dir), false);
});

test('runtime restart-budget files are not offered as user configs', t => {
  const cfg = common('ConfigFiles', fileIo());
  for (const name of ['restart-budget-ui.json', 'restart-budget-ext.json', 'restart-budget-watchdog.json']) {
    assert.equal(cfg.isKernelConfigFile(name), false, name + ' 必须被排除，否则会被当成内核配置启动');
  }
  // 真实用户配置仍然要列出来
  assert.equal(cfg.isKernelConfigFile('config.json'), true);
  assert.equal(cfg.isKernelConfigFile('我的配置.json'), true);
});

test('vpnClashController degrades instead of throwing on malformed config text', () => {
  const kc = common('KernelConfig', fileIo());
  // 非法 JSON / 顶层 null / 顶层数组：旧实现分别抛 SyntaxError 与 TypeError
  assert.equal(kc.vpnClashController('not json'), '127.0.0.1:9090');
  assert.equal(kc.vpnClashController('null'), '127.0.0.1:9090');
  assert.equal(kc.vpnClashController('[]'), '127.0.0.1:9090');
  assert.equal(kc.vpnClashController('{}'), '127.0.0.1:9090');
  // 端口真的被占用时仍然要避让
  assert.equal(kc.vpnClashController('{"services":[{"listen_port":9090}]}'), '127.0.0.1:9091');
  assert.equal(kc.vpnClashController('{"inbounds":[{"listen_port":9090}]}'), '127.0.0.1:9091');
  // 字段类型不对时跳过而不是崩
  assert.equal(kc.vpnClashController('{"services":{}}'), '127.0.0.1:9090');
  assert.equal(kc.vpnClashController('{"services":[null]}'), '127.0.0.1:9090');
});

test('kernel name is whitelisted before it becomes a directory path', t => {
  const dir = temp(t);
  const kc = common('KernelConfig', fileIo());
  kc.setActiveKernel(dir, '../../etc');
  assert.equal(JSON.parse(fs.readFileSync(path.join(dir, 'kernel.json'), 'utf8')).kernel, 'ref1nd');
  // kernelDir 用 '/' 拼接（设备是 POSIX 路径），比较前先归一化
  assert.equal(path.normalize(kc.kernelDir(dir, '../../etc')), path.join(dir, 'ref1nd'));
  assert.equal(path.normalize(kc.kernelDir(dir, 'official')), path.join(dir, 'official'));
});

// ---------------- 第二轮：订阅节点解析（外部不可信输入） ----------------

function subscriptions() {
  // parseNodeLinks 依赖 util.TextDecoder + buffer.from 走 base64 分支，给等价实现。
  const util = {
    TextDecoder: {
      create: () => ({
        decodeToString: input => Buffer.from(input instanceof ArrayBuffer ? new Uint8Array(input) : input).toString('utf8')
      })
    }
  };
  // 产品代码用 buffer.from(x).buffer 取字节：必须返回「精确大小」的 ArrayBuffer。
  // Node 的 Buffer 常常是 8KB 共享池的一片段，直接取 .buffer 会拿到整池垃圾。
  const buffer = {
    from: (value, encoding) => {
      const raw = Buffer.from(value, encoding || 'utf8');
      const exact = new ArrayBuffer(raw.length);
      new Uint8Array(exact).set(raw);
      return { buffer: exact, byteOffset: 0, length: raw.length };
    }
  };
  // Subscriptions 已依赖 ./AsyncControl 的 writeAllText：把这份桩也传给 AsyncControl，别让它拿默认 util。
  const io = fileIo();
  // overrides 以「模块名」为键（require('@kit.ArkTS')），不是以成员名为键。
  return common('Subscriptions', io, {
    '@kit.ArkTS': { util, buffer },
    './AsyncControl': require('./tailscale-test-support.cjs').loadAsyncControl(io)
  });
}

function node(input) {
  return subscriptions().parseNodeLinks(input);
}

const UUID = '11111111-1111-1111-1111-111111111111';

test('node links with an out-of-range port are skipped instead of breaking the whole config', () => {
  // 端口越界会让 sing-box 拒绝整份配置：显式写了非法端口的节点直接跳过，不静默改端口。
  for (const bad of ['70000', '65536', '999999999']) {
    assert.equal(node(`vless://${UUID}@a.example.com:${bad}#n1`).length, 0,
      `端口 ${bad} 的节点必须跳过`);
  }
  assert.equal(node(`vless://${UUID}@a.example.com:65535#n1`)[0].server_port, 65535);
  assert.equal(node(`trojan://pass@a.example.com:80000#t1`).length, 0);
  assert.equal(node(`ss://${Buffer.from('aes-128-gcm:pass').toString('base64')}@a.example.com:90000#s1`).length, 0);
  // 一颗坏节点不能拖垮同一份订阅里的其它好节点
  const mixed = node([
    `vless://${UUID}@a.example.com:70000#bad1`,
    `vless://${UUID}@a.example.com:443#good1`,
    `trojan://pass@a.example.com:80000#bad2`,
    `trojan://pass@b.example.com:443#good2`
  ].join('\n'));
  assert.deepEqual(Array.from(mixed, o => o.tag), ['good1', 'good2']);
});

test('a malformed percent escape in the node name does not drop the node', () => {
  // decodeURIComponent('香港%') 抛 URIError，旧实现会连整条节点一起丢掉
  const bad = node(`vless://${UUID}@a.example.com:443#香港%`);
  assert.equal(bad.length, 1, '节点不能被静默丢弃');
  assert.equal(bad[0].tag, '香港%', '畸形编码原样保留');
  assert.equal(node(`vless://${UUID}@a.example.com:443#%E9%A6%99%E6%B8%AF`)[0].tag, '香港');
  // 一条坏名字不能连累同一份订阅里的其它节点
  const mixed = node([
    `vless://${UUID}@a.example.com:443#good1`,
    `vless://${UUID}@b.example.com:443#bad%`,
    'trojan://pass@c.example.com:443#good2'
  ].join('\n'));
  assert.equal(mixed.length, 3);
  assert.deepEqual(Array.from(mixed, o => o.tag), ['good1', 'bad%', 'good2']);
});

test('an empty or blank server is rejected rather than written into the config', () => {
  // vless://uuid@:443 旧实现得到 server=":443" —— 写进配置同样让整份订阅失效
  assert.equal(node(`vless://${UUID}@:443#n`).length, 0);
  assert.equal(node(`vless://${UUID}@a b.com:443#n`).length, 0);
  assert.equal(node(`trojan://pass@:443#t`).length, 0);
  // 正常节点不受影响
  assert.equal(node(`vless://${UUID}@a.example.com:443#n`).length, 1);
});
