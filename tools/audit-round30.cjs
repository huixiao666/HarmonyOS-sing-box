'use strict';
// 第 30 轮回归（Tailscale 终端/工具/偏好生命周期深挖）：
// F30-1 TailscaleTerminalView 轮询定时器只在 active && ready 后启动；就绪前切走再切回不再导致输出停更；
// F30-2 TailscaleTools SSH 会话创建与状态轮询竞态时按 ID 去重，避免重复 key/重复终端视图；
// F30-3 在途 ping/SSH/send 的补偿取消固定使用发起时 client，不随 serviceChanged 误打到新服务；失败提示按上下文守卫；
// F30-4 copyTerminalPreferences 深拷贝 fonts/remembered，避免调用方修改副本反向污染原偏好；
// F30-5 终端设置保存失败回滚到磁盘已保存状态，避免界面显示未落盘值；
// F30-6 活动 SSH 会话失效时自动回退到首个可用会话，避免终端区所有视图隐藏成空白。
const fs = require('node:fs');
const path = require('node:path');
const { compiled, common, fileIo } = require('./tailscale-test-support.cjs');

const ROOT = path.resolve(__dirname, '..');
const R = path.join(ROOT, 'harmony/Demo/entry/src/main/ets');
const tools = fs.readFileSync(path.join(R, 'components/TailscaleTools.ets'), 'utf8');
const terminalView = fs.readFileSync(path.join(R, 'components/TailscaleTerminalView.ets'), 'utf8');
const terminalSettings = fs.readFileSync(path.join(R, 'components/TailscaleTerminalSettings.ets'), 'utf8');
const appJson = fs.readFileSync(path.join(ROOT, 'harmony/Demo/AppScope/app.json5'), 'utf8');
const profile = fs.readFileSync(path.join(ROOT, 'harmony/Demo/build-profile.json5'), 'utf8');
const signedBak = fs.readFileSync(path.join(ROOT, 'harmony/Demo/build-profile.signed.bak.json5'), 'utf8');

function methodBody(src, signature) {
  const start = src.indexOf(signature);
  if (start < 0) return '';
  let i = src.indexOf('{', start);
  if (i < 0) return '';
  let depth = 0;
  for (let j = i; j < src.length; j++) {
    const c = src[j];
    if (c === '{') depth++;
    else if (c === '}') {
      depth--;
      if (depth === 0) return src.slice(start, j + 1);
    }
  }
  return src.slice(start);
}

(async () => {
  let passed = 0;
  let failed = 0;
  const failures = [];
  function check(label, fn, expected) {
    let got;
    try { got = fn(); } catch (e) { got = { threw: e.message }; }
    const ok = JSON.stringify(got) === JSON.stringify(expected);
    if (ok) passed++; else { failed++; failures.push(label); }
    console.log((ok ? 'OK   ' : 'FAIL ') + label + ' => ' + JSON.stringify(got));
    if (!ok) console.log('     expected => ' + JSON.stringify(expected));
  }
  async function checkAsync(label, fn, expected) {
    let got;
    try { got = await fn(); } catch (e) { got = { threw: e.message }; }
    const ok = JSON.stringify(got) === JSON.stringify(expected);
    if (ok) passed++; else { failed++; failures.push(label); }
    console.log((ok ? 'OK   ' : 'FAIL ') + label + ' => ' + JSON.stringify(got));
    if (!ok) console.log('     expected => ' + JSON.stringify(expected));
  }

  // ---------------- 版本号 ----------------
  check('V30-1 版本号提升到 1.1.14 / 1000032（三处同步）', () => ({
    appCode: /versionCode:\s*1000032\b/.test(appJson),
    appName: /versionName:\s*"1\.1\.22"/.test(appJson),
    profileCode: /versionCode:\s*1000032\b/.test(profile),
    profileName: /versionName:\s*'1\.1\.22'/.test(profile),
    signedCode: /versionCode:\s*1000032\b/.test(signedBak),
    signedName: /versionName:\s*'1\.1\.22'/.test(signedBak)
  }), { appCode: true, appName: true, profileCode: true, profileName: true, signedCode: true, signedName: true });

  // ---------------- F30-1 终端轮询定时器生命周期 ----------------
  await checkAsync('F30-1 终端就绪前切走再切回：onReady 仍会启动 300ms 轮询，且隐藏/未就绪不空转', async () => {
    const appear = methodBody(terminalView, '  aboutToAppear(): void {');
    const activeChanged = methodBody(terminalView, '  private activeChanged(): void {');
    const resumePolling = methodBody(terminalView, '  private resumePolling(): void {');
    const intervals = [];
    const cleared = [];
    const { TerminalView } = compiled('export class TerminalView {\n' + appear + '\n' + activeChanged + '\n' + resumePolling + '\n}', {
      TailscaleClient: class { constructor(d) { this.directory = d; } },
      setInterval: (fn, ms) => { intervals.push(ms); return intervals.length; },
      clearInterval: (id) => { cleared.push(id); }
    });
    const view = new TerminalView();
    Object.assign(view, {
      alive: false, active: true, ready: false, timer: -1, epoch: 0,
      directory: '/data/files/ts', preferencesDirectory: '',
      configureCalls: 0, pollCalls: 0,
      configure() { this.configureCalls++; },
      poll() { this.pollCalls++; },
      bridge: { onReady: () => {}, onInput: () => {}, onResize: () => {}, onTitle: () => {}, onURL: () => {} }
    });
    view.aboutToAppear();
    const timerAfterAppear = view.timer;
    view.active = false; view.activeChanged();
    view.active = true; view.activeChanged();
    const timerCheckedBeforeReady = view.timer;
    const intervalsBeforeReady = intervals.length;
    view.bridge.onReady();
    const timerAfterReady = view.timer;
    const pollAfterReady = view.pollCalls;
    const configureAfterReady = view.configureCalls;
    view.active = false; view.activeChanged();
    const timerHidden = view.timer;
    view.active = true; view.activeChanged();
    const timerShown = view.timer;
    return {
      timerAfterAppear,
      timerCheckedBeforeReady,
      intervalsBeforeReady,
      timerAfterReady,
      pollAfterReady,
      configureAfterReady,
      timerHidden,
      timerShown,
      intervalMs: intervals[0],
      clearedCount: cleared.length,
      hasUnconditionalInterval: appear.indexOf('setInterval') >= 0,
      onReadyResumes: appear.indexOf('this.configure(); this.resumePolling();') >= 0
    };
  }, {
    timerAfterAppear: -1,
    timerCheckedBeforeReady: -1,
    intervalsBeforeReady: 0,
    timerAfterReady: 1,
    pollAfterReady: 1,
    configureAfterReady: 1,
    timerHidden: -1,
    timerShown: 2,
    intervalMs: 300,
    clearedCount: 1,
    hasUnconditionalInterval: false,
    onReadyResumes: true
  });

  // ---------------- F30-2 SSH 会话去重 ----------------
  await checkAsync('F30-2 connectSSH 与轮询竞态：状态里已出现新会话时不重复 concat，保留单条会话', async () => {
    const connectBody = methodBody(tools, '  private async connectSSH(): Promise<void> {');
    const { Tools } = compiled('export class Tools {\n' + connectBody + '\n}', {
      TailscaleRequest: class { constructor() { this.Tag = ''; this.StableID = ''; this.Username = ''; this.TerminalType = ''; this.JobID = ''; } },
      loadTerminalPreferences: () => ({ remembered: [] }),
      saveTerminalPreferences: () => {},
      toast: () => {}
    });
    const created = { ID: 'ssh-1', Tag: 'ts', Kind: 'ssh', Name: 'peer' };
    const ui = Object.assign(new Tools(), {
      sshStarting: false, disposed: false, peerID: 'peer', selectedTag: 'ts', revision: 4,
      username: 'root', terminalType: 'xterm-256color', rememberOptions: false,
      activeSessionID: '', pageMode: '', jobs: [], directory: '/tmp/round30-nonexistent'
    });
    ui.client = {
      call: async (action) => {
        if (action === 'ssh-start') {
          // 模拟 1.5s 轮询先一步回来，把新 job 放进列表
          ui.jobs = ui.jobs.concat([created]);
          return { Job: created };
        }
        return {};
      }
    };
    await ui.connectSSH();
    return {
      jobs: ui.jobs.length,
      activeSessionID: ui.activeSessionID,
      pageMode: ui.pageMode,
      sshStarting: ui.sshStarting
    };
  }, { jobs: 1, activeSessionID: 'ssh-1', pageMode: 'terminals', sshStarting: false });

  // ---------------- F30-3 在途取消固定使用发起时 client ----------------
  await checkAsync('F30-3 服务切换期间在途 ping/发送回调仍用旧 client 取消旧任务；过期上下文失败不污染新页面', async () => {
    // --- startPing ---
    const pingBody = methodBody(tools, '  private async startPing(): Promise<void> {');
    const { PingTools } = compiled('export class PingTools {\n' + pingBody + '\n}', {
      TailscaleRequest: class { constructor() { this.Tag = ''; this.StableID = ''; this.JobID = ''; } },
      toast: () => {}
    });
    const callsA = [];
    const callsB = [];
    const clientB = { call: async (action) => { callsB.push(action); return {}; } };
    const pingUi = Object.assign(new PingTools(), {
      pingStarting: false, disposed: false, peerID: 'peer', selectedTag: 'ts', revision: 7,
      pingJobID: '', pingTag: '', client: null
    });
    const clientA = {
      call: async (action) => {
        callsA.push(action);
        if (action === 'ping-start') {
          // 模拟 serviceChanged 在 await 期间发生：client 已替换、revision 已递增
          pingUi.client = clientB;
          pingUi.revision = 8;
          return { Job: { ID: 'ping-new' } };
        }
        return {};
      }
    };
    pingUi.client = clientA;
    await pingUi.startPing();
    await new Promise(resolve => setImmediate(resolve));

    // --- sendFiles ---
    const sendBody = methodBody(tools, '  private async sendFiles(uris: string[], peerID: string): Promise<void> {');
    const stored = { callsSendA: [], callsSendB: [], refresh: 0 };
    let sendUi;
    const sendClientA = { call: async (action) => { stored.callsSendA.push(action); return {}; } };
    const sendClientB = { call: async (action) => { stored.callsSendB.push(action); return {}; } };
    const { SendTools } = compiled('export class SendTools {\n' + sendBody + '\n}', {
      TailscaleRequest: class { constructor() { this.Tag = ''; this.JobID = ''; } },
      TailscaleFiles: {
        send: async (client, tag, peerID, uri, group, onCreated) => {
          sendUi.cancelledGroups = [group];
          onCreated('send-job-1');
          return 'send-job-1';
        }
      }
    });
    sendUi = Object.assign(new SendTools(), {
      disposed: false, running: true, directory: '/d', selectedTag: 'ts', generation: 3, revision: 4,
      firstInbox: true, inboxLoading: false, pageMode: '', transferError: '', inboxError: '',
      pendingURIs: ['uri-1'], cancelledGroups: [], activeSendJobs: new Map(),
      client: sendClientB,
      targetDirectory() { return this.directory; },
      contextClient() { return sendClientA; },
      async refresh() { stored.refresh++; }
    });
    sendUi.isCurrent = function (context) {
      return !this.disposed && this.running && context.directory === this.directory && context.tag === this.selectedTag &&
        context.generation === this.generation && context.revision === this.revision;
    };
    sendUi.context = function () {
      return { directory: this.directory, tag: this.selectedTag, generation: this.generation, revision: this.revision };
    };
    await sendUi.sendFiles(['uri-1'], 'peer');
    await new Promise(resolve => setImmediate(resolve));

    // --- 过期上下文的 sendFiles 失败不污染新页面 ---
    const stale = { refresh: 0 };
    const { StaleTools } = compiled('export class StaleTools {\n' + sendBody + '\n}', {
      TailscaleRequest: class { constructor() { this.Tag = ''; this.JobID = ''; } },
      TailscaleFiles: {
        send: async () => {
          staleUi.revision = 99; // 模拟发送期间服务上下文换代
          throw new Error('old service stopped');
        }
      }
    });
    const staleUi = Object.assign(new StaleTools(), {
      disposed: false, running: true, directory: '/d', selectedTag: 'ts', generation: 3, revision: 4,
      firstInbox: true, inboxLoading: false, pageMode: '', transferError: '', inboxError: '',
      pendingURIs: ['uri-2'], cancelledGroups: [], activeSendJobs: new Map(),
      targetDirectory() { return this.directory; },
      contextClient() { return sendClientB; },
      async refresh() { stale.refresh++; }
    });
    staleUi.isCurrent = function (context) {
      return !this.disposed && this.running && context.directory === this.directory && context.tag === this.selectedTag &&
        context.generation === this.generation && context.revision === this.revision;
    };
    staleUi.context = function () {
      return { directory: this.directory, tag: this.selectedTag, generation: this.generation, revision: this.revision };
    };
    await staleUi.sendFiles(['uri-2'], 'peer');

    return {
      pingOld: callsA,
      pingNew: callsB,
      sendOld: stored.callsSendA,
      sendNew: stored.callsSendB,
      pendingCleared: sendUi.pendingURIs.length,
      refreshed: stored.refresh,
      staleTransferError: staleUi.transferError,
      stalePending: staleUi.pendingURIs.length,
      staleRefresh: stale.refresh
    };
  }, {
    pingOld: ['ping-start', 'job-cancel', 'job-dismiss'],
    pingNew: [],
    sendOld: ['job-cancel', 'job-dismiss'],
    sendNew: [],
    pendingCleared: 0,
    refreshed: 1,
    staleTransferError: '',
    // 发送一开始就消费本批 pendingURIs（无论成功/失败/取消都不残留），
    // 否则失败后返回会因 pendingURIs 仍在而自动弹回分享页。
    stalePending: 0,
    staleRefresh: 0
  });

  // ---------------- F30-4 终端偏好深拷贝 ----------------
  check('F30-4 copyTerminalPreferences 深拷贝 fonts/remembered，修改副本不污染原偏好', () => {
    const mod = common('TailscaleTerminal', fileIo());
    const input = {
      lightTheme: 'Paper', darkTheme: 'Tokyo Night', fontFamily: 'monospace', fontSize: 14, fontPath: '',
      followTheme: true, fonts: ['a.ttf'], lightCustom: false, darkCustom: false, lightConfig: '', darkConfig: '',
      remembered: [{ id: 'local|ts|peer', username: 'root', terminalType: 'xterm-256color', quick: true }]
    };
    const copy = mod.copyTerminalPreferences(input);
    copy.fonts.push('b.ttf');
    copy.remembered[0].username = 'hacked';
    copy.remembered.push({ id: 'other', username: 'u', terminalType: 'vt100', quick: false });
    return {
      originalFonts: input.fonts.length,
      originalUser: input.remembered[0].username,
      originalRemembered: input.remembered.length,
      copyFonts: copy.fonts.length,
      copyUser: copy.remembered[0].username,
      copyRemembered: copy.remembered.length
    };
  }, {
    originalFonts: 1,
    originalUser: 'root',
    originalRemembered: 1,
    copyFonts: 2,
    copyUser: 'hacked',
    copyRemembered: 2
  });

  // ---------------- F30-5 终端设置保存失败回滚 ----------------
  check('F30-5 终端设置 save 校验/写盘失败时重新加载磁盘偏好，界面不保留未落盘值', () => {
    const saveBody = methodBody(terminalSettings, '  private save(): boolean {');
    const persisted = { lightTheme: 'Paper', marker: 'persisted' };
    const toasts = [];
    let savedCalls = 0;
    const { Settings } = compiled('export class Settings {\n' + saveBody + '\n}', {
      terminalRenderOptions: (prefs) => {
        if (prefs.lightTheme === 'Bad') throw new Error('bad custom config');
        return {};
      },
      saveTerminalPreferences: () => { savedCalls++; },
      copyTerminalPreferences: (p) => p,
      loadTerminalPreferences: () => persisted,
      toast: (msg) => { toasts.push(msg); }
    });
    const ui = Object.assign(new Settings(), { directory: '/d', preferences: { lightTheme: 'Bad' } });
    ui.save();
    return { reloaded: ui.preferences === persisted, toasts, savedCalls };
  }, { reloaded: true, toasts: ['bad custom config'], savedCalls: 0 });

  // ---------------- F30-6 活动 SSH 会话回退 ----------------
  await checkAsync('F30-6 activeSessionID 失效时回退到首个 SSH 会话，终端区不再所有视图隐藏', async () => {
    const ensure = methodBody(tools, '  private ensureActiveSession(): void {');
    const sessions = methodBody(tools, '  private sessions(): TailscaleJob[] {');
    const { Tools } = compiled('export class Tools {\n' + ensure + '\n' + sessions + '\n}', {});
    const ui = new Tools();
    ui.jobs = [
      { ID: 'ping-1', Kind: 'ping' },
      { ID: 'a', Kind: 'ssh' },
      { ID: 'b', Kind: 'ssh' },
      { ID: 'send-1', Kind: 'send' }
    ];
    ui.activeSessionID = 'b';
    ui.ensureActiveSession();
    const kept = ui.activeSessionID;
    ui.activeSessionID = 'missing';
    ui.ensureActiveSession();
    const fallback = ui.activeSessionID;
    ui.jobs = [{ ID: 'send-only', Kind: 'send' }];
    ui.activeSessionID = 'missing';
    ui.ensureActiveSession();
    const empty = ui.activeSessionID;
    const refreshBody = methodBody(tools, '  private async refresh(): Promise<void> {');
    const serviceChangedBody = methodBody(tools, '  private serviceChanged(): void {');
    const openRequestedBody = methodBody(tools, '  private async openRequested(): Promise<void> {');
    const backBody = methodBody(tools, '  private back(): void {');
    return {
      kept, fallback, empty,
      refreshEnsures: refreshBody.indexOf('this.ensureActiveSession();') >= 0,
      serviceClears: serviceChangedBody.indexOf("this.activeSessionID = '';") >= 0,
      openRequestedEnsures: openRequestedBody.indexOf('this.ensureActiveSession();') >= 0,
      backEnsures: backBody.indexOf('this.ensureActiveSession();') >= 0,
      actionRowEnsures: tools.indexOf("this.pageMode = 'terminals'; this.ensureActiveSession(); this.showDetails = true;") >= 0,
      oldExprGone: tools.indexOf('this.activeSessionID = this.activeSessionID || this.sessions()[0].ID') < 0
    };
  }, {
    kept: 'b', fallback: 'a', empty: '',
    refreshEnsures: true, serviceClears: true, openRequestedEnsures: true,
    backEnsures: true, actionRowEnsures: true, oldExprGone: true
  });

  console.log('\nround30 audit: ' + passed + ' passed, ' + failed + ' failed');
  if (failed > 0) {
    console.log('FAILED: ' + failures.join(' | '));
    process.exit(1);
  }
})();