#!/usr/bin/env node
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { common, compiled, fileIo } = require('./tailscale-test-support.cjs');
const { methods } = require('./test-tailscale-review.cjs');
function temporary(t) {
 const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'tailscale-boundaries-'));
 t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
 return directory;
}

test('configuration backup: allowlist, traversal, absent/non-file sources, recursive cleanup and I/O failure', t => {
 const directory = temporary(t), stage = path.join(directory, 'stage');
 const config = common('ConfigFiles', fileIo());
 assert.equal(config.isKernelConfigFile('profile.json'), true);
 // Each rejection varies one factor from an otherwise acceptable JSON name.
 for (const name of ['profile.txt', 'dir/profile.json', 'dir\\profile.json', 'tailscale-terminal.json']) {
  assert.equal(config.isKernelConfigFile(name), false, name);
 }
 fs.mkdirSync(path.join(directory, 'providers'));
 fs.mkdirSync(path.join(directory, 'directory.json'));
 fs.mkdirSync(path.join(directory, 'providers/folder'));
 for (const name of ['profile.json', 'ui-settings.json', 'subscriptions.json', 'log-level.json', 'tailscale-terminal.json', 'private.key', 'providers/node.json']) {
  fs.writeFileSync(path.join(directory, name), name);
 }
 config.stageConfigurationBackup(directory, stage,
  ['profile.json', 'missing.json', 'directory.json', 'private.key', 'tailscale-terminal.json'],
  [directory + '/providers/node.json', '/elsewhere/providers/secret', directory + '/providers/../private.key',
   directory + '/providers/a\\b', directory + '/providers/..', directory + '/providers/missing', directory + '/providers/folder']);
 assert.deepEqual(fs.readdirSync(stage).sort(), ['log-level.json', 'profile.json', 'providers', 'subscriptions.json', 'ui-settings.json']);
 assert.deepEqual(fs.readdirSync(path.join(stage, 'providers')), ['node.json']);
 config.removeStagedBackup(stage);
 assert.equal(fs.existsSync(stage), false);
 config.removeStagedBackup(stage); // idempotent, already absent
 const empty = path.join(directory, 'empty');
 config.stageConfigurationBackup(directory, empty, [], []);
 assert.equal(fs.existsSync(path.join(empty, 'providers')), false);
 const io = fileIo(); io.copyFileSync = () => { throw Error('disk full'); };
 assert.throws(() => common('ConfigFiles', io).stageConfigurationBackup(directory, directory + '/failed', ['profile.json'], []), /disk full/);
});

test('terminal preferences: defaults, partial/null/corrupt input, atomic save and write failure closes file', t => {
 const directory = temporary(t), io = fileIo(), terminal = common('TailscaleTerminal', io);
 assert.equal(terminal.loadTerminalPreferences(directory).fontSize, 14);
 for (const content of ['{', 'null']) {
  fs.writeFileSync(directory + '/tailscale-terminal.json', content);
  assert.equal(terminal.loadTerminalPreferences(directory).fontSize, 14);
 }
 const defaults = terminal.copyTerminalPreferences({});
 assert.equal(defaults.followTheme, true); assert.equal(defaults.lightTheme, 'Paper');
 const changed = Object.assign(new terminal.TerminalPreferences(), { lightTheme: 'Nord', darkTheme: 'Paper',
  fontFamily: 'Test', fontSize: 18, fontPath: '/font', followTheme: false, fonts: ['/font'],
  lightCustom: true, darkCustom: true, lightConfig: '# light', darkConfig: '# dark',
  remembered: [{ id: 'peer', username: 'root', terminalType: 'xterm', quick: false }] });
 terminal.saveTerminalPreferences(directory, changed);
 assert.equal(fs.existsSync(directory + '/tailscale-terminal.json.tmp'), false);
 assert.deepEqual(JSON.parse(JSON.stringify(terminal.loadTerminalPreferences(directory))), JSON.parse(JSON.stringify(changed)));
 const before = fs.readFileSync(directory + '/tailscale-terminal.json', 'utf8');
 let closed = false, renamed = false;
 const originalClose = io.closeSync;
 io.closeSync = file => { closed = true; originalClose(file); };
 io.writeSync = () => { throw Error('disk full'); }; io.renameSync = () => { renamed = true; };
 assert.throws(() => terminal.saveTerminalPreferences(directory, defaults), /disk full/);
 assert.equal(closed, true); assert.equal(renamed, false);
 assert.equal(fs.readFileSync(directory + '/tailscale-terminal.json', 'utf8'), before);
});

test('terminal configuration: independent light/dark, limits and invalid directives', () => {
 const terminal = common('TailscaleTerminal', {}), prefs = new terminal.TerminalPreferences();
 const render = config => { prefs.darkConfig = config; return terminal.terminalRenderOptions(prefs, true); };
 assert.equal(terminal.terminalRenderOptions(prefs, false).theme.background, '#fafafa');
 prefs.darkTheme = 'unknown';
 assert.equal(terminal.terminalRenderOptions(prefs, true).theme.background, '#16161e');
 prefs.darkCustom = true;
 const colors = render('# comment\n\nbackground = "11223344"\nforeground = #112233\ncursor-color = 334455\ncursor-text = #445566\nselection-background = 556677\nselection-foreground = #667788');
 assert.equal(colors.theme.background, '#11223344'); assert.equal(colors.theme.cursor, '#334455');
 assert.equal(colors.theme.cursorAccent, '#445566'); assert.equal(colors.theme.selectionBackground, '#556677');
 assert.equal(colors.theme.selectionForeground, '#667788');
 for (const size of [8, 32]) assert.equal(render('font-size = ' + size).fontSize, size);
 for (const size of [7, 33, 'NaN', 'Infinity']) assert.throws(() => render('font-size = ' + size), /字号/);
 for (const [style, expected] of [['block','block'], ['bar','bar'], ['beam','bar'], ['underline','underline']]) assert.equal(render('cursor-style = ' + style).cursorStyle, expected);
 for (const blink of [true, false]) assert.equal(render('cursor-style-blink = ' + blink).cursorBlink, blink);
 const palette = render('palette = 0=#010203\npalette = 255=abcdef');
 assert.equal(palette.palette[0], '#010203'); assert.equal(palette.palette[255], '#abcdef');
 // Each palette guard is independently falsified; the other factors remain valid.
 for (const config of ['palette = abcdef', 'palette = 1.5=#abcdef', 'palette = -1=#abcdef', 'palette = 256=#abcdef', 'palette = 1=invalid',
  'no-equals', '= value', 'background = red', 'cursor-style = triangle', 'cursor-style-blink = maybe', 'unknown = value']) assert.throws(() => render(config), undefined, config);
 prefs.fontPath = '/manual.ttf';
 assert.equal(render('font-family = New').fontPath, '');
 prefs.followTheme = false; prefs.fontSize = 19; prefs.fontFamily = 'Manual';
 const manual = render('font-family = Ignored\nfont-size = NaN');
 assert.equal(manual.fontFamily, 'Manual'); assert.equal(manual.fontSize, 19); assert.equal(manual.fontPath, '/manual.ttf');
 prefs.lightCustom = true; prefs.lightConfig = 'background = #aabbcc';
 assert.equal(terminal.terminalRenderOptions(prefs, false).theme.background, '#aabbcc');
});

test('notification preference: missing/corrupt/default vs explicit false, local and remote directory', t => {
 const directory = temporary(t), prefs = common('TailscaleNotificationPreferences', fileIo());
 assert.equal(prefs.tailscaleNotificationsEnabled(directory), true);
 for (const [content, expected] of [['{',true], ['null',true], ['{}',true], ['{"notifications":true}',true], ['{"notifications":false}',false]]) {
  fs.writeFileSync(directory + '/ui-settings.json', content);
  for (const suffix of ['', '/remote-control']) assert.equal(prefs.tailscaleNotificationsEnabled(directory + suffix), expected);
 }
});

test('endpoint context: each of six guard conditions independently invalidates a row (MC/DC table)', () => {
 const { Controller } = compiled('export class Controller {\n' + methods('components/TailscaleTools', ['context','isCurrent']) + '\n}');
 const view = Object.assign(new Controller(), { disposed: false, running: true, directory: '/official', selectedTag: 'A', generation: 42, revision: 1, targetDirectory() { return this.directory; } });
 const context = view.context();
 assert.equal(view.isCurrent(context), true);
 for (const [key, invalid] of Object.entries({ disposed: true, running: false, directory: '/ref1nd', selectedTag: 'B', generation: 43, revision: 2 })) {
  const original = view[key]; view[key] = invalid;
  assert.equal(view.isCurrent(context), false, key);
  view[key] = original; assert.equal(view.isCurrent(context), true);
 }
});

test('inbox: empty first load, pending receive/send, visibility guards, missing snapshot and errors', async () => {
 let foreground = true, response, failure, reads = 0;
 class Client {
  async call(action) {
   if (action === 'inbox-read') { reads++; return {}; }
   if (failure) throw failure;
   return response;
  }
 }
 const { Controller } = compiled('export class Controller {\n' + methods('components/TailscaleTools', ['context','isCurrent','contextClient','contextRequest','files','receiving','endpoint','loadInbox']) + '\n}',
  { TailscaleClient: Client, TailscaleRequest: class {}, AppStorage: { get: () => foreground }, toast: () => {} });
 const fresh = () => Object.assign(new Controller(), { disposed: false, running: true, directory: '/official', selectedTag: 'A', generation: 42, revision: 1, targetDirectory() { return this.directory; }, endpoints: [{ Tag: 'A', UnreadFileCount: 1 }],
  firstInbox: true, inboxSequence: 0, pageMode: 'inbox', showDetails: true, inbox: {}, sends: () => [] });
 response = {}; let view = fresh(); await view.loadInbox(); assert.equal(view.inboxLoading, true);
 response = { Inbox: {} }; view = fresh(); await view.loadInbox(); assert.equal(view.pageMode, ''); assert.equal(view.firstInbox, false);
 response = { Inbox: { Receiving: [{}] } }; view = fresh(); await view.loadInbox(); assert.equal(view.pageMode, 'inbox');
 response = { Inbox: {} }; view = fresh(); view.sends = () => [{}]; await view.loadInbox(); assert.equal(view.pageMode, 'inbox');
 response = { Inbox: { Files: [{ Name: 'x' }] } }; view = fresh(); await view.loadInbox(); assert.equal(reads, 1); assert.equal(view.inboxError, '');
 view = fresh(); view.endpoints = [{ Tag: 'A', UnreadFileCount: 0 }]; view.inboxError = 'old'; await view.loadInbox(); assert.equal(reads, 1); assert.equal(view.inboxError, '');
 foreground = false; view = fresh(); await view.loadInbox(); assert.equal(reads, 1);
 foreground = true; view = fresh(); view.showDetails = false; await view.loadInbox(); assert.equal(reads, 1);
 view = fresh(); view.pageMode = 'terminals'; await view.loadInbox(); assert.equal(reads, 1); assert.equal(view.inboxContext, undefined);
 failure = Error('endpoint disconnected'); view = fresh(); view.endpoints = [{ Tag: 'A', UnreadFileCount: 1 }]; await view.loadInbox(); assert.equal(view.inboxError, failure.message);
});

function notifierFixture() {
 const state = { enabled: true, permission: true, published: [], cancelled: [], agents: [], background: false };
 const { Notifier } = compiled('export class Notifier {\n' + methods('common/TailscaleNotifications', ['publish','applyNotificationPreference','job']) + '\n}', {
  tailscaleNotificationsEnabled: () => state.enabled, isUiBackground: () => state.background,
  notificationManager: { SlotType: { SERVICE_INFORMATION: 1 }, ContentType: { NOTIFICATION_CONTENT_BASIC_TEXT: 1 }, isNotificationEnabled: async () => state.permission, publish: async request => state.published.push(request),
   getActiveNotifications: async () => { if (state.listError) throw Error('denied'); return [{ groupName:'tailscale',id:1 }, { groupName:'tailscale' }, { groupName:'vpn',id:2 }]; },
   cancel: async id => { state.cancelled.push(id); if (state.cancelError) throw Error('denied'); } },
  notification: { SlotType: { SERVICE_INFORMATION: 1 }, ContentType: { NOTIFICATION_CONTENT_BASIC_TEXT: 1 } },
  wantAgent: { OperationType: { START_ABILITY: 1 }, WantAgentFlags: { UPDATE_PRESENT_FLAG: 1 }, getWantAgent: async value => { state.agents.push(value); if (state.duringAgent) state.duringAgent(); return {}; } }
 });
 const notifier = Object.assign(new Notifier(), { directory:'/official/remote-control', timer:1, epoch:0, seen:new Map(), id:()=>7, changed:()=>true });
 return { state, notifier };
}

test('notification publish: permission, running/epoch guards, async toggle and callback/cancel parameters', async () => {
 for (const reason of ['enabled', 'permission', 'timer', 'epoch-during', 'timer-during', 'enabled-during']) {
  const { state, notifier } = notifierFixture();
  if (reason === 'enabled' || reason === 'permission') state[reason] = false;
  if (reason === 'timer') notifier.timer = -1;
  state.duringAgent = () => {
   if (reason === 'epoch-during') notifier.epoch++;
   if (reason === 'timer-during') notifier.timer = -1;
   if (reason === 'enabled-during') state.enabled = false;
  };
  await notifier.publish('key','ts','title','body','inbox');
  assert.equal(state.published.length, 0, reason);
 }
 const { state, notifier } = notifierFixture();
 await notifier.publish('key','ts','title','body','inbox','job',true);
 assert.equal(state.published.length,1); assert.equal(state.published[0].groupName,'tailscale');
 assert.equal(state.published[0].isOngoing,true); assert.equal(state.published[0].actionButtons.length,1);
 const parameters = state.agents.map(agent => agent.wants[0].parameters);
 assert.equal(parameters[0].tailscalePage,'inbox'); assert.equal(parameters[0].tailscaleTag,'ts');
 assert.equal(parameters[0].tailscaleRemote,'true'); assert.equal(parameters[1].tailscalePage,'cancel'); assert.equal(parameters[1].tailscaleJobID,'job');
 notifier.directory='/official'; state.agents=[]; await notifier.publish('key','ts','title','body','auth');
 assert.equal(state.agents[0].wants[0].parameters.tailscaleRemote,'false');
 state.enabled=false; state.listError=true;
 assert.equal(await notifier.applyNotificationPreference(),false); assert.equal(notifier.disabledNotificationsCleared,false);
 state.listError=false; state.cancelError=true; await notifier.applyNotificationPreference();
 assert.deepEqual(state.cancelled,[1]); assert.equal(notifier.disabledNotificationsCleared,false);
 state.cancelError=false; await notifier.applyNotificationPreference();
 assert.deepEqual(state.cancelled,[1,1]); assert.equal(notifier.disabledNotificationsCleared,true);
 await notifier.applyNotificationPreference(); assert.deepEqual(state.cancelled,[1,1]);
  state.enabled=true; assert.equal(await notifier.applyNotificationPreference(),true); assert.equal(notifier.disabledNotificationsCleared,false);
});

test('SSH notice suppression: foreground viewed now vs stale or background; exit only in background', async () => {
 const { state, notifier } = notifierFixture();
 const job = { Kind:'ssh', ID:'job', Tag:'ts', NoticeSerial:1, Name:'peer', Notice:'notice', LastViewedAt:Date.now(), Done:false };
 await notifier.job(job); assert.equal(state.published.length,0);
 job.LastViewedAt=Date.now()-4000; await notifier.job(job); assert.equal(state.published.length,1);
 state.background=true; job.LastViewedAt=Date.now(); await notifier.job(job); assert.equal(state.published.length,2);
 job.Done=true; job.NoticeSerial=0; job.ExitCode=7;
 state.background=false; await notifier.job(job); assert.equal(state.published.length,2);
 state.background=true; await notifier.job(job); assert.equal(state.published.length,3);
 assert.equal(state.agents.at(-1).wants[0].parameters.tailscalePage,'terminals');
 assert.equal(state.agents.at(-1).wants[0].parameters.tailscaleJobID,'job');
});
