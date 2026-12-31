// Exercise real controller methods without ArkUI or hard-coded source line numbers.
const fs = require('node:fs');
const { compiled, common } = require('./tailscale-test-support.cjs');
const assert = require('node:assert/strict');
const path = require('node:path');
const ts = require(process.env.ARKTS_TYPESCRIPT || '/Applications/DevEco-Studio.app/Contents/tools/arktsdoc/node_modules/typescript');
const root = path.resolve(__dirname, '../harmony/Demo/entry/src/main/ets');
function methods(file, names) {
 const source = fs.readFileSync(path.join(root, file + '.ets'), 'utf8');
 return names.map(name => {
  const match = new RegExp('^  (?:private )?(?:async )?' + name + '\\(', 'm').exec(source);
  assert(match, 'Missing method ' + name);
  const start = match.index, brace = source.indexOf('{', start);
  const scanner = ts.createScanner(ts.ScriptTarget.Latest, true, ts.LanguageVariant.Standard, source.slice(brace));
  let depth = 0, token;
  while ((token = scanner.scan()) !== ts.SyntaxKind.EndOfFileToken) {
   if (token === ts.SyntaxKind.OpenBraceToken) depth++;
   if (token === ts.SyntaxKind.CloseBraceToken && --depth === 0) return source.slice(start, brace + scanner.getTextPos());
  }
  throw Error('Unterminated method ' + name);
 }).join('\n');
}
async function inboxIsolation() {
 const calls = [], pending = [];
 let confirmation;
 class Client {
  constructor(directory) { this.directory = directory; this.generation = 0; }
  call(action, request) {
   calls.push({ action, tag: request.Tag, generation: this.generation, name: request.Name });
   if (action === 'inbox') return new Promise(resolve => pending.push(resolve));
   return Promise.resolve({});
  }
 }
 const names = ['context','isCurrent','contextClient','contextRequest','files','receiving','loadInbox','fileAction','deleteAll','cancelReceive'];
 const { Controller } = compiled('export class Controller {\n' + methods('components/TailscaleTools', names) + '\n}', {
  TailscaleClient: Client, TailscaleRequest: class {}, AppStorage: { get: () => true },
  getContext: () => ({}), toast: () => {}, AlertDialog: { show: value => { confirmation = value; } },
  TailscaleFiles: { save: async (_, client, tag) => { await Promise.resolve(); calls.push({ action: 'save', tag, generation: client.generation }); } }
 });
 const view = Object.assign(new Controller(), { directory: '/official', selectedTag: 'A', generation: 42, revision: 1,
  disposed: false, running: true, pageMode: 'inbox', showDetails: true, firstInbox: false, inboxSequence: 0,
  inbox: { Files: [], Receiving: [] }, targetDirectory() { return this.directory; }, sends: () => [] });
 const lateA = view.loadInbox(); view.selectedTag = 'B';
 pending.shift()({ Inbox: { Files: [{ Name: 'same.txt' }] } }); await lateA;
 assert.equal(view.inbox.Files.length, 0); assert.equal(calls.length, 1, 'A response must not mark B read');
 const oldB = view.loadInbox(), newB = view.loadInbox();
 const first = pending.shift(), second = pending.shift();
 second({ Inbox: { Files: [{ Name: 'new.txt' }] } }); await newB;
 first({ Inbox: { Files: [{ Name: 'old.txt' }] } }); await oldB;
 assert.equal(view.files()[0].file.Name, 'new.txt', 'older inbox response overwrote newer one');
 const bound = view.files()[0]; view.selectedTag = 'A';
 const before = calls.length;
 await view.fileAction(bound.file, 'delete', bound.context);
 await view.cancelReceive({ Name: 'same.txt', SenderID: 'sender' }, bound.context);
 assert.equal(calls.length, before, 'stale row action must be ignored');
 view.selectedTag = 'B'; view.deleteAll(); view.selectedTag = 'A'; await confirmation.secondaryButton.action();
 assert.equal(calls.length, before, 'confirmation must not retarget after endpoint switch');
 view.selectedTag = 'B'; await view.fileAction(bound.file, 'save', bound.context);
 assert.equal(calls.at(-1).tag, 'B'); assert.equal(calls.at(-1).generation, 42);
 view.generation = 43; const n = calls.length; await view.fileAction(bound.file, 'delete', bound.context);
 assert.equal(calls.length, n, 'old generation must not delete files in restarted service');
 const lateRestart = view.loadInbox(); view.revision++; view.directory = '/ref1nd';
 pending.shift()({ Inbox: { Files: [{ Name: 'wrong-kernel.txt' }] } }); await lateRestart;
 assert.equal(view.inbox.Files[0].Name, 'new.txt');
 console.log('PASS: delayed and reordered inbox responses, same-name endpoint actions, confirmation, pinned save and restarted service isolation');
}

module.exports = { methods, compiled, inboxIsolation };

function subscriptionAndBackup() {
 const os = require('node:os');
 const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'ts-review-'));
 // 真实句柄桩：OpenMode 位与设备一致，openSync 返回数字 fd，writeSync 接受 ArrayBuffer/字符串并按该 fd 写入
 const io = { accessSync: fs.existsSync, statSync: fs.statSync, readTextSync: p => fs.readFileSync(p, 'utf8'),
  listFileSync: fs.readdirSync, copyFileSync: fs.copyFileSync, mkdirSync: fs.mkdirSync, rmdirSync: fs.rmdirSync,
  unlinkSync: fs.unlinkSync, renameSync: fs.renameSync, ...require('./tailscale-test-support.cjs').fileIo() };
 try {
  const sub = common('Subscriptions', io), config = common('ConfigFiles', io), kernel = common('KernelConfig', io);
  const template = JSON.stringify({outbounds:[{type:'selector',tag:'select',outbounds:['direct']},{type:'direct',tag:'direct'}],route:{final:'select'}});
  const full = JSON.stringify({endpoints:[{type:'tailscale',tag:'t'}],route:{final:'t'}});
  const nodes = JSON.stringify({outbounds:[{type:'socks',tag:'new',server:'node.example.com',server_port:1080}]});
  const ordinaryJson=JSON.stringify({...JSON.parse(nodes),dns:{},route:{final:'ignored'}});
  const item = {name:'example',tag:'example',config:'example.json',url:'https://example.com',interval:'24h',mode:'nodes'};
  for (const official of [true,false]) {
   assert.equal(JSON.parse(sub.renderSubscriptionConfig(template,temp,item,ordinaryJson,official)).route.final,'select');
   assert.equal(JSON.parse(sub.renderSubscriptionConfig(template,temp,item,nodes,official)).route.final,'select');
   const fullItem = {...item,mode:'full'};
   assert.equal(JSON.parse(sub.renderSubscriptionConfig(template,temp,fullItem,full,official)).route.final,'t');
   assert.throws(()=>sub.renderSubscriptionConfig(template,temp,fullItem,'socks://node.example.com:1080',official));
  }
  const files = {'legacy-full.json':ordinaryJson,'example.json':full,'ordinary.json':JSON.stringify({dns:{},outbounds:[]}),
   'tailscale-terminal.json':'{"remembered":["private-user"]}', 'ui-settings.json':'{"notifications":false}',
   'subscriptions.json':JSON.stringify({items:[item,{...item,name:'legacy',config:'example.json',mode:undefined},{...item,name:'ordinary',config:'ordinary.json',mode:undefined},{...item,name:'legacy-full',tag:'legacy-full',config:'legacy-full.json',mode:undefined}]})};
  for (const [name,data] of Object.entries(files)) fs.writeFileSync(path.join(temp,name),data);
  fs.mkdirSync(path.join(temp,'providers'));fs.writeFileSync(path.join(temp,'providers/legacy-full.nodes.json'),ordinaryJson);
  assert.equal(config.isKernelConfigFile('example.json'),true);
  for (const name of ['tailscale-terminal.json','log-level.json','vpn-state.json','../escape.json']) assert.equal(config.isKernelConfigFile(name),false);
  const saved = sub.loadSubscriptions(temp);assert.equal(saved[0].mode,'nodes');assert.equal(saved[1].mode,'full');assert.equal(saved[2].mode,'nodes');assert.equal(saved[3].mode,'full');
  sub.saveSubscriptions(temp,saved);assert.equal(sub.loadSubscriptions(temp)[1].mode,'full');
  for (const dir of ['tailscale','Taildrop','custom-state']) fs.mkdirSync(path.join(temp,dir));
  for (const name of ['tailscale/tailscaled.state','Taildrop/private.txt','custom-state/private-key','old-backup.zip']) fs.writeFileSync(path.join(temp,name),'private runtime data');
  fs.writeFileSync(path.join(temp,'providers/example.nodes'),nodes);
  const stage=path.join(temp,'stage');config.stageConfigurationBackup(temp,stage,Object.keys(files),[path.join(temp,'providers/example.nodes')]);
  assert.deepEqual(fs.readdirSync(stage).sort(),['example.json','legacy-full.json','ordinary.json','providers','subscriptions.json','ui-settings.json']);
  assert.equal(fs.readFileSync(path.join(stage,'providers/example.nodes'),'utf8'),nodes);
  config.removeStagedBackup(stage);assert.equal(fs.existsSync(stage),false);
  const proxy=JSON.parse(kernel.proxyOnlyConfig(JSON.stringify({endpoints:[],services:[{listen_port:9090}],inbounds:[{type:'mixed',listen_port:9091}]})));
  assert.equal(proxy.experimental.clash_api.external_controller,'127.0.0.1:9092');
  const prefs=common('TailscaleNotificationPreferences',io);assert.equal(prefs.tailscaleNotificationsEnabled(temp),false);assert.equal(prefs.tailscaleNotificationsEnabled(temp+'/remote-control'),false);
  fs.writeFileSync(path.join(temp,'ui-settings.json'),'{"notifications":true}');assert.equal(prefs.tailscaleNotificationsEnabled(temp),true);
  console.log('PASS: explicit subscription modes and legacy migration, reserved configuration names, configuration-only reset backup, notification preference and proxy controller');
 } finally { fs.rmSync(temp,{recursive:true,force:true}); }
}
async function notificationPreference() {
 let enabled=false, publications=0, cancelled=[];
 let resolveAgent;
 const { Notifier }=compiled('export class Notifier {\n'+methods('common/TailscaleNotifications',['publish','applyNotificationPreference'])+'\n}',{
  tailscaleNotificationsEnabled:()=>enabled,
  notificationManager:{SlotType:{SERVICE_INFORMATION:1},ContentType:{NOTIFICATION_CONTENT_BASIC_TEXT:1},isNotificationEnabled:async()=>true,publish:async()=>publications++,cancel:async id=>cancelled.push(id),
   getActiveNotifications:async()=>[{id:1,groupName:'tailscale'},{id:2,groupName:'vpn-keepalive'}]},
  notification:{SlotType:{SERVICE_INFORMATION:1},ContentType:{NOTIFICATION_CONTENT_BASIC_TEXT:1}},
  wantAgent:{OperationType:{START_ABILITY:1},WantAgentFlags:{UPDATE_PRESENT_FLAG:1},getWantAgent:()=>new Promise(resolve=>{resolveAgent=resolve;})}
 });
 const notifier=Object.assign(new Notifier(),{directory:'/official',timer:1,epoch:0,seen:new Map(),id:()=>1,disabledNotificationsCleared:false});
 await notifier.publish('key','tag','title','text','inbox');assert.equal(publications,0);
 assert.equal(await notifier.applyNotificationPreference(),false);assert.deepEqual(cancelled,[1]);
 enabled=true;await notifier.applyNotificationPreference();
 const pending=notifier.publish('key','tag','title','text','inbox');await new Promise(setImmediate);assert.equal(typeof resolveAgent,'function');enabled=false;resolveAgent({});await pending;
 assert.equal(publications,0,'turning off during async WantAgent creation must suppress publication');
 console.log('PASS: app notification switch suppresses publication and cancels only Tailscale notices, including async toggle race');
}
async function subscriptionControllers() {
 const sub=common('Subscriptions',{accessSync:()=>false});
 const template=JSON.stringify({outbounds:[{type:'selector',tag:'select',outbounds:['direct']},{type:'direct',tag:'direct'}],route:{final:'select'}});
 const full=JSON.stringify({endpoints:[{type:'tailscale',tag:'t'}],route:{final:'old-route'}});
 const nodes=JSON.stringify({outbounds:[{type:'socks',tag:'new',server:'node.example.com',server_port:1080}]});
 let downloaded=nodes;const files={'example.json':full,provider:full},toasts=[];
 const item={name:'example',config:'example.json',tag:'example',url:'https://example.com',interval:'24h',mode:'full'};
 const {Index}=compiled('export class Index {\n'+methods('pages/Index',['updateSubscription','rebuildSubscriptionConfigs','listConfigs'])+'\n}',{
  // updateSubscription 的失败回滚会先 copyFileSync 备份、成功后 unlinkSync 清理备份：测试桩补齐这两个文件操作
  fs:{accessSync:p=>p.replace('/data/','') in files,readTextSync:()=>files.provider,statSync:()=>({isFile:()=>true}),listFileSync:()=>['example.json','tailscale-terminal.json','vpn-state.json','ui-settings.json'],
   copyFileSync:(a,b)=>{files[b.replace('/data/','')]=files[a.replace('/data/','')];},unlinkSync:p=>{delete files[p.replace('/data/','')];}},
  renderSubscriptionConfig:sub.renderSubscriptionConfig,downloadSubscription:async()=>({content:downloaded,usage:null}),providerFilePath:()=>'/provider',
  // updateSubscription 现在会调用从 Subscriptions 导入的 applyUsageSnapshot（写用量快照）；
  // 提取出来单独测试时若不提供会 ReferenceError → 每次更新都被判失败并回滚，造成假失败。
  applyUsageSnapshot:sub.applyUsageSnapshot,cleanupSubscriptionFiles:sub.cleanupSubscriptionFiles,
  // r19：providerOnly 热更新写盘前会先用 parseNodeLinks 校验下载内容，抽取的类需要注入该真实函数
  parseNodeLinks:sub.parseNodeLinks,
  writeProviderFile:(_d,_i,c)=>{files.provider=c;},saveSubscriptions:()=>{},toast:t=>toasts.push(t),isKernelConfigFile:common('ConfigFiles',{}).isKernelConfigFile
 });
 const controller=Object.assign(new Index(),{subs:[item],ctxDir:()=>'/data',isOfficialKernel:()=>false,subConfigTemplate:()=>template,
  writeTo:(name,content)=>{files[name]=content;},loadSubUsage:()=>{},subUpdating:[],markSubUpdated:()=>{},applySubUsage:()=>{}});
 await controller.updateSubscription(item);assert.equal(JSON.parse(files['example.json']).route,undefined,'full JSON update retained old route');
 downloaded='socks://node.example.com:1080';const before=files['example.json'];await controller.updateSubscription(item);
 assert.equal(files['example.json'],before);assert(toasts.at(-1).startsWith('更新失败：'),'invalid full source reported success');
 downloaded=nodes;item.mode='nodes';files['example.json']=full;await controller.updateSubscription(item);
 assert.equal(JSON.parse(files['example.json']).route.final,'select','node mode kept stale full-config route');
 files['example.json']='manual edits';await controller.updateSubscription(item);
 assert.equal(files['example.json'],'manual edits','ordinary reF1nd node update overwrote user config');
 assert.equal(files.provider,nodes);assert(toasts.at(-1).includes('自动重载'));
 controller.rebuildSubscriptionConfigs();assert.equal(files['example.json'],'manual edits','opening subscriptions overwrote existing file');
 assert.deepEqual(Array.from(controller.listConfigs()),['example.json']);
 console.log('PASS: real subscription update/rebuild/list methods replace stale routes, reject wrong source mode without writes and preserve manual configs');
}
async function compactClientAndMissingService() {
 const storage=new Map([['tailscaleLocalBusy',true]]);let response={Generation:42,Ready:true},requests=0;
 const probeStub={tailscaleRequest:async()=>{requests++;return JSON.stringify(response);}};
 // 第 33 轮：TailscaleClient 改为 `await import('libentry.so')` 懒加载；TS 转成 CommonJS 后走 require('libentry.so')，
 // 桩的默认导出形状与设备上动态 import 的命名空间一致（ns.default = 内核模块 exports）。
 const {Client}=compiled('export class Client {\n'+methods('common/TailscaleClient',['call','available'])+'\n}',{
  fs:{accessSync:()=>{throw Error('missing socket');}},
  require:(name)=>(name==='libentry.so'?{default:probeStub}:{}),
  TailscaleRequest:class{},AppStorage:{setOrCreate:(key,value)=>storage.set(key,value)}
 });
 const client=Object.assign(new Client(),{generation:42,directory:'/official'});
 assert.equal(client.available(),false);
 await client.call('ssh-input',{});assert.equal(storage.get('tailscaleLocalBusy'),true,'narrow legacy response cleared busy state');
 response={Generation:42,Ready:true,Busy:false};await client.call('job-cancel',{});assert.equal(storage.get('tailscaleLocalBusy'),true,'non-status response must not clear busy state');
 response={Generation:42,Ready:true,Busy:false,Jobs:[]};await client.call('status',{});assert.equal(storage.get('tailscaleLocalBusy'),false,'status with complete empty job snapshot may clear busy');
 response={Generation:42,Ready:true,Busy:true};await client.call('file-chunk',{});assert.equal(storage.get('tailscaleLocalBusy'),true);
 const {Tools}=compiled('export class Tools {\n'+methods('components/TailscaleTools',['refresh'])+'\n}',{});
 const ui=Object.assign(new Tools(),{running:true,polling:false,disposed:false,revision:1,endpoints:[{}],jobs:[{}],showDetails:true,shareURIs:['known-file'],client});
 const before=requests;await ui.refresh();assert.equal(requests,before);assert.equal(ui.endpoints.length,0);assert.equal(ui.showDetails,false);assert(ui.error.includes('服务未运行'));
 console.log('PASS: compact IPC preserves busy state; missing control service performs no IPC and explains unavailable system sharing');
}
if (require.main === module) {
 const test = require('node:test');
 for (const scenario of [inboxIsolation, subscriptionAndBackup, notificationPreference, subscriptionControllers, compactClientAndMissingService]) test(scenario.name, scenario);
}
