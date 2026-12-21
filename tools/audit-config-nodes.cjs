// 回归：loadNodeServers / collectNodeServers 必须容忍配置里的非对象条目。
// 背景：二者在页面 .onAppear 初始化链里被直接调用、外层无 try；
// outbounds/providers 是用户可编辑配置，混进 null / 标量 / 嵌套数组时旧实现会抛
// TypeError，导致 onAppear 后半段（设置加载、轮询启动）全部跳过、页面卡死。
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const { compiled } = require('./tailscale-test-support.cjs');
const { methods } = require('./test-tailscale-review.cjs');

function run() {
  const config = JSON.stringify({
    outbounds: [
      null,                                 // 旧实现此处抛 TypeError
      5,                                    // 标量
      ['nested'],                           // 嵌套数组
      { tag: 'nodeA', server: '1.2.3.4', server_port: 443 },
      { tag: 'noServer' },                  // 缺 server：忽略
    ],
    providers: [
      null,                                 // 旧实现此处抛 TypeError
      { tag: 'sub', path: '/provider-ok' }, // 合法 provider
      { tag: '', path: '/x' },              // 缺 tag：忽略
    ],
  });
  const files = {};
  const { Index } = compiled(
    'export class Index {\n' + methods('pages/Index', ['loadNodeServers', 'collectNodeServers']) + '\n}',
    {
      fs: {
        readTextSync: (p) => (p === '/data/example.json' ? config : '{"outbounds":[{"tag":"P","server":"9.9.9.9","server_port":80}]}'),
      },
    });
  const view = Object.assign(new Index(), {
    ctxDir: () => '/data',
    activeConfig: 'example.json',
    nodeServers: [],
  });
  let threw = null;
  try { view.loadNodeServers(); } catch (e) { threw = e; }
  assert.equal(threw, null, 'loadNodeServers must not throw on null/scalar entries: ' + (threw && threw.message));
  const names = Array.from(view.nodeServers, (n) => String(n.name));
  // 只应收集到合法节点 + 合法 provider 前缀节点，顺序：静态在前、provider 在后
  assert.deepEqual(names, ['nodeA', 'sub/P'], 'unexpected collected nodes: ' + JSON.stringify(names));
  assert.equal(String(view.nodeServers[0].name), 'nodeA');
  assert.equal(String(view.nodeServers[0].addr), '1.2.3.4:443');
  console.log('PASS: loadNodeServers tolerates null/scalar/nested-array entries in outbounds/providers');
}

if (require.main === module) {
  run();
}
module.exports = { run };
