'use strict';
// 第十一轮探针：修复前应出现 FAIL，修复后全部 OK。
const fs=require('node:fs'),os=require('node:os'),path=require('node:path');
const {compiled,fileIo,common}=require('./tailscale-test-support.cjs');
const R=path.resolve(__dirname,'../harmony/Demo/entry/src/main/ets');
const read=rel=>fs.readFileSync(path.join(R,rel),'utf8');
let failed=0;
function check(label,fn,expected){let got;try{got=fn();}catch(e){got={threw:e.message};}const ok=JSON.stringify(got)===JSON.stringify(expected);if(!ok)failed++;console.log((ok?'OK   ':'FAIL ')+label+' => '+JSON.stringify(got));if(!ok)console.log('     expected => '+JSON.stringify(expected));}
function temp(p){return fs.mkdtempSync(path.join(os.tmpdir(),p));}
function loadWarp(){const cf=common('ConfigFiles',fileIo());return compiled(read('common/Warp.ets'),{require:name=>{if(name==='./KernelConfig')return{ensureClashSecret:()=> 'a'.repeat(48)};if(name==='./ConfigFiles')return cf;throw new Error('Unexpected import '+name);}});}
const warp=loadWarp();
const poll=()=>({state:2,kind:'generate-masque',private_key:'pk',peer_public_key:'peer',ipv4:'172.16.0.2',ipv6:'2606:4700::1',endpoint:'162.159.198.2:443',sni:'cloudflareclient.com'});
function addr(over){try{const t=warp.buildWarpMasqueConfig(Object.assign(poll(),over),'/data/files/t');return{ok:true,address:JSON.parse(t).endpoints[0].address};}catch(e){return{ok:false};}}
check('Warp 拒绝非法 IPv4',()=>addr({ipv4:'not-an-ip'}),{ok:false});
check('Warp 拒绝越界 IPv4 前缀',()=>addr({ipv4:'172.16.0.2/33'}),{ok:false});
check('Warp 拒绝前导零 IPv4',()=>addr({ipv4:'172.016.0.2'}),{ok:false});
check('Warp 拒绝非法 IPv6',()=>addr({ipv6:'2606:4700::zz'}),{ok:false});
check('Warp 拒绝越界 IPv6 前缀',()=>addr({ipv6:'2606:4700::1/129'}),{ok:false});
check('Warp 接受合法地址并补全前缀',()=>addr({}),{ok:true,address:['172.16.0.2/32','2606:4700::1/128']});
check('Warp 接受合法带前缀地址',()=>addr({ipv4:'172.16.0.2/24',ipv6:'2606:4700::1/64'}),{ok:true,address:['172.16.0.2/24','2606:4700::1/64']});
check('Warp 接受 IPv4 映射 IPv6',()=>addr({ipv6:'::ffff:172.16.0.2'}),{ok:true,address:['172.16.0.2/32','::ffff:172.16.0.2/128']});
function vpnState(io){return compiled(read('common/VpnState.ets'),{require:name=>{if(name==='@kit.CoreFileKit')return{fileIo:io};if(name==='./AsyncControl')return require('./tailscale-test-support.cjs').loadAsyncControl(io);throw new Error('Unexpected import '+name);}});}
check('VpnState.cleanupStaleTempFiles 清理过期临时/备份并保留其他文件',()=>{const dir=temp('r11-cleanup-');const now=1000000000000;const DAY=86400000;const fresh=`ui-settings.json.tmp.${now-1000}.3`;const names=['ui-settings.json','subscriptions.json',`ui-settings.json.tmp.${now-DAY-1}.1`,`ui-settings.json.bak.${now-DAY-1}.2`,fresh,`recovery.json.tmp.${now-DAY-5000}`,`foo.json.bak.${now-2*DAY}`,'weird.tmp.abc.1','note.tmp.json'];names.forEach(n=>fs.writeFileSync(path.join(dir,n),'x'));const mod=vpnState(fileIo());if(typeof mod.cleanupStaleTempFiles!=='function'){fs.rmSync(dir,{recursive:true,force:true});return{hasFn:false};}const removed=mod.cleanupStaleTempFiles(dir,DAY,now);const left=fs.readdirSync(dir).sort();fs.rmSync(dir,{recursive:true,force:true});return{hasFn:true,removed,left};},{hasFn:true,removed:4,left:['note.tmp.json','subscriptions.json','ui-settings.json',`ui-settings.json.tmp.${1000000000000-1000}.3`,'weird.tmp.abc.1'].sort()});
function prefs(obj){const dir=temp('r11-term-');fs.writeFileSync(path.join(dir,'tailscale-terminal.json'),JSON.stringify(obj));const io=fileIo();const mod=compiled(read('common/TailscaleTerminal.ets'),{require:name=>{if(name==='@kit.CoreFileKit')return{fileIo:io};if(name==='./AsyncControl')return require('./tailscale-test-support.cjs').loadAsyncControl(io);throw new Error('Unexpected import '+name);}});try{return mod.loadTerminalPreferences(dir);}finally{fs.rmSync(dir,{recursive:true,force:true});}}
check('TailscaleTerminal 加载时清洗非法字段类型',()=>{const p=prefs({fontSize:'big',fonts:'not-array',lightTheme:123,followTheme:'yes',lightCustom:'true',darkConfig:{},fontFamily:7,remembered:[{id:'a',username:'u',terminalType:'vt100',quick:true},{id:2},null,'x']});return{fontSize:p.fontSize,fontsIsArray:Array.isArray(p.fonts),fontsLen:Array.isArray(p.fonts)?p.fonts.length:null,lightTheme:p.lightTheme,followTheme:p.followTheme,lightCustom:p.lightCustom,darkConfigType:typeof p.darkConfig,fontFamily:p.fontFamily,remembered:Array.isArray(p.remembered)?p.remembered.map(r=>r.id):p.remembered};},{fontSize:14,fontsIsArray:true,fontsLen:0,lightTheme:'Paper',followTheme:true,lightCustom:false,darkConfigType:'string',fontFamily:'monospace',remembered:['a']});
check('TailscaleTerminal 越界字号回退默认 14',()=>prefs({fontSize:999}).fontSize,14);
check('TailscaleTerminal fonts 过滤非字符串项',()=>prefs({fonts:['/data/a.ttf',5,null,'/data/b.ttf']}).fonts,['/data/a.ttf','/data/b.ttf']);
check('TailscaleTerminal 合法偏好原样保留',()=>{const p=prefs({fontSize:18,fonts:['/data/a.ttf'],lightTheme:'Dracula',darkTheme:'Nord',followTheme:false,lightCustom:true,darkConfig:'foreground: #fff',remembered:[{id:'a',username:'u',terminalType:'vt100',quick:false}]});return{fontSize:p.fontSize,fonts:p.fonts,lightTheme:p.lightTheme,darkTheme:p.darkTheme,followTheme:p.followTheme,lightCustom:p.lightCustom,darkConfig:p.darkConfig,remembered:p.remembered};},{fontSize:18,fonts:['/data/a.ttf'],lightTheme:'Dracula',darkTheme:'Nord',followTheme:false,lightCustom:true,darkConfig:'foreground: #fff',remembered:[{id:'a',username:'u',terminalType:'vt100',quick:false}]});
const idx=read('pages/Index.ets');
check('Index.applySubUsage 账本保存失败写入日志',()=>{const b=idx.substring(idx.indexOf('private applySubUsage('),idx.indexOf('private markSubUpdated('));return{logged:/sub-error\.log/.test(b)};},{logged:true});
check('Index.markSubUpdated 账本保存失败写入日志',()=>{const b=idx.substring(idx.indexOf('private markSubUpdated('),idx.indexOf('private autoUpdateDueSubs('));return{logged:/sub-error\.log/.test(b)};},{logged:true});
check('Index 启动时调用 cleanupStaleTempFiles',()=>{const head=idx.substring(0,idx.indexOf('interface StatsJson'));const b=idx.substring(idx.indexOf('aboutToAppear(): void'),idx.indexOf('aboutToDisappear'));return{imported:/cleanupStaleTempFiles/.test(head),called:/cleanupStaleTempFiles\(/.test(b)};},{imported:true,called:true});
console.log(failed?'FAILED '+failed:'ALL OK');process.exit(failed?1:0);
