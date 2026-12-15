#!/usr/bin/env node
// Run pure ArkTS modules with the same TypeScript compiler bundled by DevEco.
// System APIs are mocked; config transformation, persistence and validation stay real.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { common } = require('./tailscale-test-support.cjs');
const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'ts-ui-'));
const fileIo = {
  OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
  accessSync: file => fs.existsSync(file),
  readTextSync: file => fs.readFileSync(file, 'utf8'),
  openSync: file => ({fd:fs.openSync(file, 'w')}),
  closeSync: file => fs.closeSync(file.fd),
  writeSync: (fd,text) => fs.writeSync(fd,text),
  renameSync: (from,to) => fs.renameSync(from,to),
  mkdirSync: file => fs.mkdirSync(file,{recursive:true}),
  unlinkSync: file => fs.unlinkSync(file),
};
function load(name) { return common(name, fileIo); }
try {
 const sub=load('Subscriptions');
 const original={endpoints:[{type:'tailscale',tag:'ts',hostname:'fixture'}],dns:{servers:[{type:'tailscale',tag:'ts-dns',endpoint:'ts'}]},route:{final:'ts',rules:[{domain_suffix:['example.com'],outbound:'ts'}]},outbounds:[{type:'selector',tag:'select',outbounds:['ts']}]};
 assert.equal(JSON.stringify(JSON.parse(sub.completeSubscriptionConfig(JSON.stringify(original)))),JSON.stringify(original));
 assert.equal(JSON.parse(sub.completeSubscriptionConfig('{"endpoints":[{"type":"tailscale","tag":"ts"}]}')).endpoints[0].tag,'ts');
 assert.equal(sub.completeSubscriptionConfig('vless://example'),'');
 assert.equal(sub.completeSubscriptionConfig('{"outbounds":[{"type":"direct","tag":"direct"}]}'),'');
 assert.throws(()=>sub.completeSubscriptionConfig('{"endpoints":{}}'));
 assert.throws(()=>sub.completeSubscriptionConfig('{"endpoints":[],"outbounds":[]}'));
 const item={name:'Full',tag:'Full',config:'full.json',url:'https://example.com/config',interval:'24h'};
 sub.writeProviderFile(temp,item,JSON.stringify(original));
 assert.equal(JSON.parse(sub.completeSubscriptionConfig(fs.readFileSync(sub.providerFilePath(temp,item),'utf8'))).route.final,'ts');
 const kernel=load('KernelConfig');
 const serviceProfile={...original,services:[{type:'api',listen:'127.0.0.1',listen_port:9090}],inbounds:[{type:'mixed',listen_port:9091}]};
 const savedProfile=JSON.stringify(serviceProfile);
 assert.equal(kernel.vpnClashController(savedProfile),'127.0.0.1:9092');
 assert.equal(JSON.stringify(serviceProfile),savedProfile,'user API listener and original config must not change');
 assert.equal(kernel.vpnClashController('{}'),'127.0.0.1:9090');
 fs.writeFileSync(path.join(temp,'vpn-active.json'),JSON.stringify({experimental:{clash_api:{external_controller:'127.0.0.1:9092'}}}));
 assert.equal(kernel.vpnClashApiBase(temp),'http://127.0.0.1:9092');
 fs.writeFileSync(path.join(temp,'vpn-active.json'),JSON.stringify({experimental:{clash_api:{external_controller:'example.com:9090'}}}));
 assert.equal(kernel.vpnClashApiBase(temp),'http://127.0.0.1:9090');
 const fullForProxy={...original,inbounds:[{type:'tun',tag:'tun-in'},{type:'mixed',listen_port:7888}]};
 const proxy=JSON.parse(kernel.proxyOnlyConfig(JSON.stringify(fullForProxy)));
 assert.equal(proxy.inbounds.length,1);assert.equal(proxy.inbounds[0].listen_port,7888);
 assert.deepEqual(proxy.endpoints,original.endpoints);assert.deepEqual(proxy.route,original.route);assert.deepEqual(proxy.dns,original.dns);
 assert.equal(fullForProxy.inbounds.length,2,'original profile must stay unchanged');
 assert.equal(JSON.parse(kernel.proxyOnlyConfig(JSON.stringify({endpoints:original.endpoints}))).inbounds[0].listen,'127.0.0.1');
 const terminal=load('TailscaleTerminal');
 const prefs=new terminal.TerminalPreferences();
 prefs.darkCustom=true;prefs.darkConfig='background = #123456\nforeground = abcdef\nfont-size = 18\nfont-family = TestMono\npalette = 1=#fe1234\ncursor-style = beam\ncursor-style-blink = false';
 const dark=terminal.terminalRenderOptions(prefs,true);
 assert.equal(dark.theme.background,'#123456');assert.equal(dark.theme.foreground,'#abcdef');assert.equal(dark.fontFamily,'TestMono');assert.equal(dark.fontSize,18);assert.equal(dark.palette[1],'#fe1234');assert.equal(dark.cursorStyle,'bar');assert.equal(dark.cursorBlink,false);
 assert.equal(terminal.terminalRenderOptions(prefs,false).theme.background,'#fafafa');
 prefs.followTheme=false;prefs.fontFamily='Manual';prefs.fontSize=16;
 assert.equal(terminal.terminalRenderOptions(prefs,true).fontSize,16);assert.equal(terminal.terminalRenderOptions(prefs,true).fontFamily,'Manual');
 for(const invalid of ['shell-integration = zsh','background = nope','palette = -1=#ffffff','palette = xyz=#ffffff','cursor-style = triangle','cursor-style-blink = perhaps']){
  prefs.darkConfig=invalid;assert.throws(()=>terminal.terminalRenderOptions(prefs,true),invalid);
 }
 prefs.darkConfig='background = #123456';
 terminal.saveTerminalPreferences(temp,prefs);
 assert.equal(terminal.loadTerminalPreferences(temp).darkConfig,prefs.darkConfig);
 fs.writeFileSync(path.join(temp,'tailscale-terminal.json'),'{');
 assert.equal(terminal.loadTerminalPreferences(temp).fontSize,14);
 console.log('PASS: proxy-only preserves endpoints/DNS/routes and original profile; full-config URL preservation, endpoint-only configs, node-only detection, malformed configs, raw storage, terminal colors/palette/fonts/cursor, mode isolation, unsupported config errors, persistence and recovery');
} finally {fs.rmSync(temp,{recursive:true,force:true});}
