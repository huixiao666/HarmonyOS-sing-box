import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { toast } from '../common/ClashApi';

import { unifiedDataChannel, uniformTypeDescriptor } from '@kit.ArkData';
import { fileIo as fs, picker, fileUri } from '@kit.CoreFileKit';
import { TailscalePeer as Peer, TailscaleUserGroup as UserGroup, TailscaleEndpoint as Endpoint,
 TailscaleSnapshot as Snapshot, TailscaleRequest, TailscaleJob, TaildropInbox, TaildropFile, TaildropReceiving,
 TailscaleClient, tailscalePeerName } from '../common/TailscaleClient';
import { TailscaleFiles } from '../common/TailscaleFiles';
import { TerminalPreferences, SSHRememberedOptions, loadTerminalPreferences, saveTerminalPreferences } from '../common/TailscaleTerminal';
import { TailscaleTerminalView } from './TailscaleTerminalView';
import { TailscaleTerminalSettings } from './TailscaleTerminalSettings';

interface SendGroup { ID: string; PeerName: string; Files: TailscaleJob[]; }

interface EndpointContext { directory: string; tag: string; generation: number; revision: number; }
interface InboxFile { file: TaildropFile; context: EndpointContext; }
interface InboxReceiving { file: TaildropReceiving; context: EndpointContext; }

interface PeerBadge { text: string; color: string; }

function stateText(state: string): string {
  switch (state) {
    case 'NoState': return '正在初始化';
    case 'InUseOtherUser': return '正由其他用户使用';
    case 'NeedsLogin': return '需要登录';
    case 'NeedsMachineAuth': return '需要批准';
    case 'Stopped': return '已停止';
    case 'Starting': return '启动中';
    case 'Running': return '运行中';
    default: return state || '未知状态';
  }
}

@CustomDialog
struct TailscaleAuthQR {
  controller: CustomDialogController;
  authURL: string = '';
  build() {
    Column() { QRCode(this.authURL).width(240).height(240).color(Color.Black).backgroundColor(Color.White) }
      .padding(20).backgroundColor(Color.White).borderRadius(20)
  }
}

@Component
export struct TailscaleTools {
  @Prop @Watch('serviceChanged') directory: string = '';
  @Prop @Watch('serviceChanged') running: boolean = false;
  @StorageLink('tailscaleOpen') requestedOpen: string = '';
  @State coverTop: number = 40;
  @State coverBottom: number = 24;
  @Prop shareURIs: string[] = [];
  @State endpoints: Endpoint[] = [];
  @State jobs: TailscaleJob[] = [];
  @State pageMode: string = '';
  @State inboxLoading: boolean = true;
  private firstInbox: boolean = true;
  private inboxSequence: number = 0;
  private inboxContext: EndpointContext | undefined = undefined;
  @State inbox: TaildropInbox = { Files: [], Receiving: [] };
  @State pingJobID: string = '';
  @State username: string = 'root';
  @State terminalType: string = 'xterm-256color';
  @State rememberOptions: boolean = false;
  @State activeSessionID: string = '';
  @State transferError: string = '';
  @State inboxError: string = '';
  @State pendingURIs: string[] = [];
  @State cancelledGroups: string[] = [];
  private client: TailscaleClient = new TailscaleClient('');
  @State error: string = '';
  @State selectedTag: string = '';
  @State peerID: string = '';
  @State choosingExit: boolean = false;
  @State showDetails: boolean = false;
  // 注意：CustomDialogController 的 builder 参数不支持动态更新（见 SDK custom_dialog_controller.d.ts）。
  // 旧实现把 authURL 固化在字段初始化里，而字段初始化时 endpoints 还是空 → 二维码永远编码空串。
  // 因此这里只放一个占位 controller，真正打开前由 showAuthQR() 用“当前”AuthURL 重建。
  private qrDialog: CustomDialogController = new CustomDialogController({ builder: TailscaleAuthQR({ authURL: '' }), autoCancel: true, customStyle: true });
  @State search: string = '';
  @State busy: boolean = false;
  private generation: number = 0;
  private timer: number = -1;
  private polling: boolean = false;
  private revision: number = 0;
  private disposed: boolean = false;
  /** 当前 ping 任务所属端点标签：停止时用它而不是实时 selectedTag，避免期间切端点导致 cancel 被拒 */
  private pingTag: string = '';
  /** ping 所属对端 StableID：切换设备后不能再显示/操作上一个设备的 ping */
  private pingPeerID: string = '';
  private pingStopping: boolean = false;
  /** ping-start 在途标记：防双击创建两个持续 ping 任务、第一个失去引用无法取消 */
  private pingStarting: boolean = false;
  /** SSH 建连在途标记：防双击创建两个会话 */
  private sshStarting: boolean = false;
  /** 正在被关闭（取消+移除中）的会话 ID：防重复点击 */
  private closingSessions: string[] = [];
  /** 每个发送批次当前在途（file-create 已返回、尚未 commit 完成）的 jobID：取消批次时能取消到 UI 快照尚未包含的文件 */
  private activeSendJobs: Map<string, string> = new Map();
  /** 正在打开/分享的收件箱文件（tag|name）：同一路径同时只允许一个下载，防双击互相 TRUNC/unlink */
  private activeDownloads: Set<string> = new Set();

  private startTimer(): void {
    if (this.timer < 0 && !this.disposed) {
      this.timer = setInterval(() => { this.refresh(); }, 1500);
    }
  }
  private stopTimer(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }
  aboutToAppear(): void {
    this.disposed = false;
    this.updateCoverInsets();
    this.client = new TailscaleClient(this.targetDirectory());
    this.pendingURIs = this.shareURIs.slice();
    // 服务未运行时 refresh 会直接返回，不启动轮询可避免工具页常驻 1.5s 空转定时器。
    if (this.running) { this.startTimer(); }
    this.refresh();
  }
  aboutToDisappear(): void {
    this.stopPing();
    this.disposed = true;
    this.revision++;
    this.stopTimer();
  }
  private serviceChanged(): void {
    this.stopPing(); this.pageMode = ''; this.peerID = '';
    this.revision++;
    this.client = new TailscaleClient(this.targetDirectory());
    this.endpoints = [];
    this.jobs = [];
    this.activeSessionID = '';
    this.error = '';
    this.transferError = '';
    this.inboxError = '';
    this.showDetails = false;
    if (this.running) { this.startTimer(); } else { this.stopTimer(); }
    this.refresh();
  }
  private async updateCoverInsets(): Promise<void> {
    try {
      const current: window.Window = await window.getLastWindow(getContext(this) as common.UIAbilityContext);
      const area: window.AvoidArea = current.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      this.coverTop = this.getUIContext().px2vp(area.topRect.height);
      this.coverBottom = this.getUIContext().px2vp(area.bottomRect.height);
    } catch (_) {
      // 取窗口/避让区失败时保持默认 0：分享面板只是内边距略差，不能因此让页面渲染失败
    }
  }
  private targetDirectory(): string { return this.directory; }
  private async refresh(): Promise<void> {
    if (!this.running || this.polling || this.disposed) { return; }
    const revision: number = this.revision;
    if (!this.client.available()) {
      this.endpoints = []; this.jobs = []; this.showDetails = false;
      this.pageMode = ''; this.peerID = ''; this.choosingExit = false;
      this.pingJobID = ''; this.pingTag = ''; this.pingPeerID = '';
      this.transferError = ''; this.inboxError = '';
      this.error = this.shareURIs.length > 0 ? '服务未运行或没有可用的 Tailscale 端点，请先启动含 Tailscale 的配置。' : '';
      return;
    }
    this.polling = true;
    try {
      const request: TailscaleRequest = new TailscaleRequest(); request.Action = 'status';
      const snapshot: Snapshot = await this.client.call('status', request);
      if (revision !== this.revision || this.disposed || !this.running) { return; }
      if (snapshot.Error) { throw new Error(snapshot.Error); }
      if (this.generation !== 0 && this.generation !== snapshot.Generation) {
        this.stopPing(); this.pageMode = '';
        this.showDetails = false;
        this.peerID = '';
        this.choosingExit = false;
        this.transferError = ''; this.inboxError = '';
      }
      this.generation = snapshot.Generation;
      this.client.generation = snapshot.Generation;
      this.jobs = snapshot.Jobs ?? [];
      this.endpoints = snapshot.Endpoints ?? [];
      this.ensureActiveSession();
      this.error = snapshot.Ready ? '' : '正在读取端点状态…';
      if (this.selectedTag && !this.endpoint()) { this.showDetails = false; }
      if (this.peerID && !this.peer()) { this.stopPing(); this.peerID = ''; }
      if (this.pendingURIs.length > 0 && this.endpoints.length > 0 && !this.showDetails) {
        const available: Endpoint[] = this.shareEndpoints();
        if (available.length > 0) { this.selectedTag = available[0].Tag; this.pageMode = 'share'; this.showDetails = true; }
      }
      if (this.requestedOpen) { await this.openRequested(); }
      if (this.pageMode === 'inbox') { await this.loadInbox(); }
    } catch (e) {
      // 轮询失败不清空已加载的端点/详情覆盖层：瞬时 IPC 失败不应打断正在看的收件箱或终端列表，
      // 同时保留后端真实错误信息，而不是一律替换成“正在等待”。
      if (revision === this.revision && !this.disposed) {
        const message: string = (e as Error).message;
        this.error = message.length > 0 ? message : '正在读取端点状态…';
      }
    } finally { this.polling = false; }
  }
  private async openRequested(): Promise<void> {
    try {
      const pending: Record<string, string> = JSON.parse(this.requestedOpen) as Record<string, string>;
      if (pending['tailscaleRemote'] === 'true') { this.requestedOpen = ''; return; }
      const endpoint: Endpoint | undefined = this.endpoints.find((endpoint: Endpoint) => endpoint.Tag === pending['tailscaleTag']);
      if (!endpoint) { return; }
      this.requestedOpen = ''; this.stopPing(); this.selectedTag = endpoint.Tag; this.peerID = ''; this.showDetails = true;
      const page: string = pending['tailscalePage'];
      if (page === 'cancel') {
        const request: TailscaleRequest = this.request(); request.JobID = pending['tailscaleJobID'];
        await this.client.call('job-cancel', request); this.pageMode = 'inbox';
      } else if (page === 'terminals') { this.pageMode = page; this.activeSessionID = pending['tailscaleJobID']; this.ensureActiveSession(); }
      else { if (page === 'inbox') { this.openInbox(); } else { this.pageMode = ''; } }
    } catch (e) { this.requestedOpen = ''; toast((e as Error).message); }
  }
  private peerRevision(peer: Peer): string {
    return JSON.stringify([peer.StableID, peer.HostName, peer.DNSName, peer.OS,
      JSON.stringify(peer.TailscaleIPs ?? []), JSON.stringify(peer.SSHHostKeys ?? []),
      String(peer.Online), String(peer.ExitNode), String(peer.ExitNodeOption), String(peer.ShareeNode),
      String(peer.Expired), String(peer.KeyExpiry), String(peer.LastSeen), String(peer.CanReceiveFiles)]);
  }
  private endpointRevision(endpoint: Endpoint): string {
    return JSON.stringify([endpoint.Tag, endpoint.BackendState, endpoint.AuthURL, endpoint.NetworkName,
      String(endpoint.SupportsReauthenticate), String(endpoint.KeyAuth), String(endpoint.CanShareFiles),
      String(endpoint.WaitingFileCount), String(endpoint.ReceivingFileCount), String(endpoint.UnreadFileCount),
      endpoint.Self ? this.peerRevision(endpoint.Self) : '', endpoint.ExitNode ? this.peerRevision(endpoint.ExitNode) : '',
      JSON.stringify((endpoint.UserGroups ?? []).map((group: UserGroup) => String(group.UserID) + group.DisplayName + group.LoginName + (group.Peers ?? []).map((peer: Peer) => this.peerRevision(peer)).join(','))) ]);
  }
  private endpoint(): Endpoint | undefined {
    return this.endpoints.find((endpoint: Endpoint) => endpoint.Tag === this.selectedTag);
  }
  private peers(): Peer[] {
    return (this.endpoint()?.UserGroups ?? []).flatMap((group: UserGroup) => group.Peers ?? []);
  }
  private peer(): Peer | undefined {
    const endpoint: Endpoint | undefined = this.endpoint();
    if (endpoint?.Self?.StableID === this.peerID) { return endpoint.Self; }
    return this.peers().find((peer: Peer) => peer.StableID === this.peerID);
  }
  private candidates(): Peer[] {
    return this.peers().filter((peer: Peer) => peer.ExitNodeOption && peer.StableID !== this.endpoint()?.Self?.StableID &&
      (tailscalePeerName(peer) + ' ' + peer.HostName).toLowerCase().includes(this.search.toLowerCase()));
  }
  private async action(action: string, stableID: string = ''): Promise<void> {
    if (this.busy || !this.running) { return; }
    this.busy = true;
    const revision: number = this.revision;
    const request: TailscaleRequest = new TailscaleRequest(); request.Action = action; request.Generation = this.generation; request.Tag = this.selectedTag; request.StableID = stableID;
    try {
      const response: Snapshot = await this.client.call(action, request);
      if (revision !== this.revision || this.disposed) { return; }
      if (response.Error) { throw new Error(response.Error); }
      this.choosingExit = false;
      this.peerID = '';
      this.stopPing();
      await this.refresh();
    } catch (e) { toast((e as Error).message); }
    finally { this.busy = false; }
  }
  private copy(value: string): void {
    pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, value))
      .then(() => { toast('已复制'); }).catch(() => { toast('复制失败'); });
  }
  private openAuth(): void {
    const url: string = this.endpoint()?.AuthURL ?? '';
    if (!/^https?:\/\//i.test(url)) { toast('认证地址无效'); return; }
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    ctx.startAbility({ action: 'ohos.want.action.viewData', uri: url }).catch(() => { toast('无法打开认证页面'); });
  }
  /**
   * 打开登录二维码。
   * CustomDialogController 的 builder 参数在构造时求值、之后不随状态更新，所以必须
   * 在打开前用“当前” AuthURL 重新构造 controller；否则二维码会编码字段初始化时的空串。
   */
  private showAuthQR(): void {
    const url: string = this.endpoint()?.AuthURL ?? '';
    if (url.length === 0) { toast('当前没有登录链接，请先触发登录'); return; }
    this.qrDialog = new CustomDialogController({ builder: TailscaleAuthQR({ authURL: url }), autoCancel: true, customStyle: true });
    this.qrDialog.open();
  }
  private back(): void {
    if (this.pageMode === 'settings') { this.pageMode = 'terminals'; this.ensureActiveSession(); }
    else if (this.pageMode) {
      if (this.pageMode === 'share') { this.pendingURIs = []; }
      this.pageMode = '';
    }
    else if (this.peerID) { this.stopPing(); this.peerID = ''; }
    else if (this.choosingExit) { this.choosingExit = false; }
    else { this.showDetails = false; }
  }
  private expiry(peer: Peer): string {
    if (peer.Expired) { return '密钥已过期'; }
    if (!peer.KeyExpiry) { return '密钥过期已禁用'; }
    const days: number = Math.ceil((peer.KeyExpiry * 1000 - Date.now()) / 86400000);
    return days >= 0 ? days.toString() + ' 天后到期' : '已到期';
  }
  private badges(peer: Peer): PeerBadge[] {
    if (!peer.Online) { return []; }
    const badges: PeerBadge[] = [];
    if (peer.ShareeNode) { badges.push({ text: '共享进入', color: '#df4545' }); }
    if (peer.ExitNodeOption) { badges.push({ text: '出口节点', color: '#0087ef' }); }
    if (peer.Expired || !peer.KeyExpiry || peer.KeyExpiry * 1000 - Date.now() <= 30 * 86400000) {
      badges.push({ text: this.expiry(peer), color: peer.Expired ? '#df4545' : '#898b91' });
    }
    if ((peer.SSHHostKeys ?? []).length > 0) { badges.push({ text: 'SSH', color: '#248c4d' }); }
    return badges;
  }
  private statusColor(state: string): string {
    if (state === 'Running') { return '#30c759'; }
    if (state === 'Starting') { return '#e2a12f'; }
    if (state === 'NeedsLogin' || state === 'NeedsMachineAuth') { return '#e15454'; }
    return '#898b91';
  }
  private request(): TailscaleRequest { const request: TailscaleRequest = new TailscaleRequest(); request.Tag = this.selectedTag; return request; }
  private ping(): TailscaleJob | undefined {
    const job: TailscaleJob | undefined = this.jobs.find((job: TailscaleJob) => job.ID === this.pingJobID);
    if (!job) { return undefined; }
    if (this.pingPeerID.length > 0 && job.PeerID && job.PeerID !== this.pingPeerID) { return undefined; }
    if (this.pingTag.length > 0 && job.Tag && job.Tag !== this.pingTag) { return undefined; }
    return job;
  }
  private selectPeer(id: string): void {
    if (this.peerID !== id) { this.stopPing(); }
    this.peerID = id;
  }
  private ensureActiveSession(): void {
    const sessions: TailscaleJob[] = this.sessions();
    if (sessions.some((job: TailscaleJob) => job.ID === this.activeSessionID)) { return; }
    this.activeSessionID = sessions.length > 0 ? sessions[0].ID : '';
  }
  private async startPing(): Promise<void> {
    // 在途保护：旧实现无标记，连点两次会创建两个持续 ping 任务，后返回的覆盖 pingJobID，另一个失去引用永远取消不掉。
    if (this.pingStarting || this.disposed || !this.peerID) { return; }
    const peerID: string = this.peerID;
    const tag: string = this.selectedTag;
    const revision: number = this.revision;
    // 冻结发起时的客户端：await 期间若服务/内核目录切换，this.client 已指向新目录，
    // 拿它去取消刚在旧目录创建的 ping 会打到错误的 socket，旧任务无法回收。
    const client: TailscaleClient = this.client;
    this.pingStarting = true;
    try {
      const request: TailscaleRequest = new TailscaleRequest(); request.Tag = tag; request.StableID = peerID;
      const result = await client.call('ping-start', request);
      const jobID: string = result.Job !== undefined && result.Job !== null ? result.Job.ID : '';
      // 在途期间用户已返回/销毁/切换对端或端点：这个刚创建的 ping 任务不再属于界面，立刻收掉，别让它在服务端永久运行。
      if (jobID.length > 0 && (this.disposed || this.peerID !== peerID || this.selectedTag !== tag || revision !== this.revision)) {
        const cancel: TailscaleRequest = new TailscaleRequest(); cancel.Tag = tag; cancel.JobID = jobID;
        client.call('job-cancel', cancel).then(() => {
          client.call('job-dismiss', cancel).catch(() => {});
        }).catch(() => {});
        return;
      }
      if (jobID.length === 0) { return; }
      this.pingJobID = jobID;
      this.pingTag = tag;
      this.pingPeerID = peerID;
      await this.refresh();
    } catch (e) { toast((e as Error).message); } finally { this.pingStarting = false; }
  }
  private stopPing(): void {
    if (!this.pingJobID || this.pingStopping) { return; }
    const jobID: string = this.pingJobID;
    const client: TailscaleClient = this.client;
    const request: TailscaleRequest = new TailscaleRequest();
    request.Tag = this.pingTag.length > 0 ? this.pingTag : this.selectedTag;
    request.JobID = jobID;
    // 取消成功前保留引用：job-cancel 失败（超时/连接错误）时界面仍可再次点击停止重试；
    // 旧实现先清引用再吞错，Go 侧 ping 没有超时，任务会永久运行直到服务重启。
    this.pingStopping = true;
    client.call('job-cancel', request).then(() => {
      if (this.pingJobID === jobID) { this.pingJobID = ''; this.pingTag = ''; this.pingPeerID = ''; }
      return client.call('job-dismiss', request).catch(() => {});
    }).catch((e: Object) => {
      if (!this.disposed) { toast('停止 ping 失败：' + (e as Error).message + '，请再次点击停止重试'); }
    }).then(() => { this.pingStopping = false; });
  }
  private pingPoints(): Array<[number, number]> {
    const history: number[] = this.ping()?.History ?? [];
    const max: number = Math.max(1, ...history);
    return history.map((value: number, index: number): [number, number] => [index * 300 / Math.max(1, history.length - 1), 85 - value / max * 80]);
  }
  private shareEndpoints(): Endpoint[] { return this.endpoints.filter((endpoint: Endpoint) => endpoint.BackendState === 'Running' && endpoint.CanShareFiles); }
  private context(): EndpointContext {
    return { directory: this.targetDirectory(), tag: this.selectedTag, generation: this.generation, revision: this.revision };
  }
  private isCurrent(context: EndpointContext): boolean {
    return !this.disposed && this.running && context.directory === this.targetDirectory() &&
      context.tag === this.selectedTag && context.generation === this.generation && context.revision === this.revision;
  }
  private contextClient(context: EndpointContext): TailscaleClient {
    const client: TailscaleClient = new TailscaleClient(context.directory); client.generation = context.generation; return client;
  }
  private contextRequest(context: EndpointContext): TailscaleRequest {
    const request: TailscaleRequest = new TailscaleRequest(); request.Tag = context.tag; request.Generation = context.generation; return request;
  }
  private files(): InboxFile[] {
    const context: EndpointContext | undefined = this.inboxContext;
    return context && this.isCurrent(context) ? (this.inbox.Files ?? []).map((file: TaildropFile): InboxFile => { return { file: file, context: context }; }) : [];
  }
  private receiving(): InboxReceiving[] {
    const context: EndpointContext | undefined = this.inboxContext;
    return context && this.isCurrent(context) ? (this.inbox.Receiving ?? []).map((file: TaildropReceiving): InboxReceiving => { return { file: file, context: context }; }) : [];
  }
  private openInbox(): void { this.firstInbox = true; this.inboxLoading = true; this.transferError = ''; this.inboxError = ''; this.pageMode = 'inbox'; this.loadInbox(); }
  private async loadInbox(): Promise<void> {
    const context: EndpointContext = this.context();
    const sequence: number = ++this.inboxSequence;
    const client: TailscaleClient = this.contextClient(context);
    try {
      const result = await client.call('inbox', this.contextRequest(context));
      if (!this.isCurrent(context) || sequence !== this.inboxSequence || this.pageMode !== 'inbox') { return; }
      if (!result.Inbox) { this.inboxLoading = true; return; }
      this.inboxLoading = false; this.inboxContext = context; this.inbox = result.Inbox;
      this.inboxError = '';
      if (this.firstInbox && this.files().length === 0 && this.receiving().length === 0 && this.sends().length === 0) { this.pageMode = ''; toast('收件箱为空'); }
      this.firstInbox = false;
      // 只在确有未读时标记已读：收件箱轮询每 1.5s 一次，旧实现只要列表非空就反复 inbox-read，
      // 页面停留在收件箱期间会持续产生无意义 IPC。
      if (AppStorage.get<boolean>('appUiForeground') === true && this.showDetails && this.pageMode === 'inbox' &&
        this.files().length > 0 && (this.endpoint()?.UnreadFileCount ?? 0) > 0) {
        await client.call('inbox-read', this.contextRequest(context));
      }
    } catch (e) { if (this.isCurrent(context) && sequence === this.inboxSequence) { this.inboxError = (e as Error).message; } }
  }
  private sends(): TailscaleJob[] { return this.jobs.filter((job: TailscaleJob) => job.Tag === this.selectedTag && job.Kind === 'send'); }
  private sendGroups(): SendGroup[] {
    const groups: SendGroup[] = [];
    for (const job of this.sends()) {
      const id: string = job.GroupID || job.ID;
      let group: SendGroup | undefined = groups.find((group: SendGroup) => group.ID === id);
      if (!group) { group = { ID: id, PeerName: job.PeerName, Files: [] }; groups.push(group); }
      group.Files.push(job);
    }
    return groups;
  }
  private async cancelGroup(group: SendGroup): Promise<void> {
    this.cancelledGroups = this.cancelledGroups.concat([group.ID]);
    // 取消所有可见的未完成任务（沿用原逻辑，失败仅 toast 不阻断其余）。
    for (const job of group.Files) { if (!job.Done) { await this.jobAction(job, 'job-cancel'); } }
    // 关键补充：UI 的 jobs 快照每 1.5s 才刷新，正在上传的后续文件 job 可能尚未出现在 group.Files 里；
    // 只取消快照中的任务会让它在 file-commit 后照常发出。按登记的在途 jobID 再补一次 cancel。
    const activeID: string = this.activeSendJobs.get(group.ID) ?? '';
    if (activeID.length > 0 && !group.Files.some((job: TailscaleJob) => job.ID === activeID)) {
      const tag: string = group.Files.length > 0 ? group.Files[0].Tag : this.selectedTag;
      const cancel: TailscaleRequest = new TailscaleRequest(); cancel.Tag = tag; cancel.JobID = activeID;
      try {
        await this.client.call('job-cancel', cancel);
        this.client.call('job-dismiss', cancel).catch(() => {});
      } catch (_e) { /* 已结束/已取消：忽略 */ }
    }
  }
  private sshTargets(endpoint: Endpoint): void {
    this.stopPing();
    this.selectedTag = endpoint.Tag;
    const candidates: Peer[] = this.peers().filter((peer: Peer) => this.canSSH(peer));
    if (candidates.length === 0) { toast('没有在线且允许 SSH 的设备'); return; }
    this.showDetails = true; this.peerID = '';
    if (candidates.length === 1) { this.sshOptions(candidates[0]); }
    else { this.pageMode = 'ssh-targets'; }
  }
  private sessions(): TailscaleJob[] { return this.jobs.filter((job: TailscaleJob) => job.Kind === 'ssh'); }
  private canSSH(peer: Peer): boolean { return peer.Online && peer.StableID !== this.endpoint()?.Self?.StableID && (peer.SSHHostKeys ?? []).length > 0 && (peer.TailscaleIPs ?? []).length > 0; }
  private async jobAction(job: TailscaleJob, action: string): Promise<boolean> {
    const request: TailscaleRequest = new TailscaleRequest(); request.Tag = job.Tag; request.JobID = job.ID;
    try {
      await this.client.call(action, request);
      await this.refresh();
      return true;
    } catch (e) {
      toast((e as Error).message);
      return false;
    }
  }
  private async selectFiles(): Promise<void> {
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const view: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
      const context: EndpointContext = this.context(); const peerID: string = this.peerID;
      const uris: string[] = await view.select({ maxSelectNumber: 100 });
      if (this.isCurrent(context)) { await this.sendFiles(uris, peerID); }
    } catch (e) { toast((e as Error).message); }
  }
  private async sendFiles(uris: string[], peerID: string): Promise<void> {
    if (uris.length === 0) { return; }
    // 进入发送即消费本批分享 URI：失败/取消也不能残留 pendingURIs，
    // 否则返回后 refresh 又会因 pendingURIs 非空自动弹出分享页，用户无法退出。
    this.pendingURIs = [];
    const tag: string = this.selectedTag;
    const group: string = Date.now().toString();
    this.firstInbox = false; this.inboxLoading = true; this.pageMode = 'inbox'; this.transferError = ''; this.inboxError = '';
    const context: EndpointContext = this.context();
    const client: TailscaleClient = this.contextClient(context);
    const revision: number = this.revision;
    try {
      for (const uri of uris) {
        if (this.revision !== revision || this.cancelledGroups.includes(group)) { break; }
        // 登记当前在途 job：用户点「停止此批发送」时即使 jobs 快照还没刷新到它，也能按 jobID 取消。
        await TailscaleFiles.send(client, tag, peerID, uri, group, (jobID: string): void => {
          this.activeSendJobs.set(group, jobID);
          // 取消可能恰好发生在 file-create 在途窗口：此时 cancelGroup 还查不到 jobID，这里回调时补判。
          if (this.cancelledGroups.includes(group)) {
            const cancel: TailscaleRequest = new TailscaleRequest(); cancel.Tag = tag; cancel.JobID = jobID;
            client.call('job-cancel', cancel).then(() => { client.call('job-dismiss', cancel).catch(() => {}); }).catch(() => {});
          }
        });
        if (this.cancelledGroups.includes(group) || this.revision !== revision) { break; }
      }
      if (this.isCurrent(context)) {
        this.pendingURIs = [];
        await this.refresh();
      }
    } catch (e) { if (this.isCurrent(context)) { this.transferError = (e as Error).message; } }
    finally { this.activeSendJobs.delete(group); }
  }
  private async fileAction(file: TaildropFile, action: string, context: EndpointContext): Promise<void> {
    if (!this.isCurrent(context)) { return; }
    this.transferError = '';
    const request: TailscaleRequest = this.contextRequest(context); request.Name = file.Name;
    const client: TailscaleClient = this.contextClient(context);
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    try {
      if (action === 'save') { await TailscaleFiles.save(ctx, client, context.tag, file.Name); }
      else if (action === 'delete') { await client.call('file-delete', request); if (this.isCurrent(context)) { await this.loadInbox(); } }
      else {
        const downloadKey: string = context.tag + '|' + file.Name;
        if (this.activeDownloads.has(downloadKey)) {
          toast('该文件正在下载，请稍候');
          return;
        }
        this.activeDownloads.add(downloadKey);
        try {
          const folder: string = ctx.cacheDir + '/taildrop/' + context.generation.toString() + '-' + encodeURIComponent(context.tag);
          // 对端可控的文件名：用 safeName 处理 ".."、分隔符、控制字符与超长名，
          // 否则 ".." 会让路径上跳到 cacheDir（逃出 taildrop 目录）。
          // 另外按「对端原名」的稳定哈希分目录：safeName("a/b") 会得到带哈希的 "a_b~xxx"，
          // 若对端同时提供一个字面名 "a_b~xxx" 的文件，两者旧实现会落到同一路径互相覆盖。
          const fileDir: string = folder + '/' + TailscaleFiles.nameKey(file.Name);
          try { fs.mkdirSync(fileDir, true); } catch (_) {}
          const path: string = fileDir + '/' + TailscaleFiles.safeName(file.Name);
          await TailscaleFiles.download(client, context.tag, file.Name, path, ctx.cacheDir + '/taildrop');
          if (action === 'share') { await TailscaleFiles.share(ctx, path); }
          else {
            let mime: string = 'application/octet-stream';
            try { const utd: string = uniformTypeDescriptor.getUniformDataTypeByFilenameExtension(file.Name.substring(file.Name.lastIndexOf('.'))); mime = uniformTypeDescriptor.getTypeDescriptor(utd).mimeTypes[0] || mime; } catch (_) {}
            await ctx.startAbility({ action: 'ohos.want.action.viewData', uri: fileUri.getUriFromPath(path), type: mime, flags: 1 });
          }
        } finally {
          this.activeDownloads.delete(downloadKey);
        }
      }
    } catch (e) { if (this.isCurrent(context)) { this.transferError = (e as Error).message; } }
  }
  private deleteAll(): void {
    const entries: InboxFile[] = this.files().slice();
    AlertDialog.show({ title: '清空收到的文件', message: '这些文件将从 Taildrop 收件箱删除。',
      primaryButton: { value: '取消', action: () => {} }, secondaryButton: { value: '清空', action: async () => {
        for (const entry of entries) { await this.fileAction(entry.file, 'delete', entry.context); }
      } } });
  }
  private async cancelReceive(file: TaildropReceiving, context: EndpointContext): Promise<void> {
    if (!this.isCurrent(context)) { return; }
    const request: TailscaleRequest = this.contextRequest(context); request.Name = file.Name; request.SenderID = file.SenderID;
    try { await this.contextClient(context).call('receive-cancel', request); if (this.isCurrent(context)) { await this.loadInbox(); } } catch (e) { if (this.isCurrent(context)) { toast((e as Error).message); } }
  }
  private optionsID(peerID: string): string { return 'local' + '|' + this.selectedTag + '|' + peerID; }
  private sshOptions(peer: Peer): void {
    this.selectPeer(peer.StableID);
    const remembered: SSHRememberedOptions | undefined = loadTerminalPreferences(this.directory).remembered.find((options: SSHRememberedOptions) => options.id === this.optionsID(peer.StableID));
    this.username = remembered?.username ?? 'root'; this.terminalType = remembered?.terminalType ?? 'xterm-256color'; this.rememberOptions = remembered?.quick ?? false;
    if (remembered?.quick) { this.connectSSH(); } else { this.pageMode = 'ssh-options'; }
  }
  private async connectSSH(): Promise<void> {
    // 冻结本次连接的目标与参数：await 期间用户可能切回列表/换了端点，旧实现用实时的 this.peerID/request()
    // 写「记住选项」，会把 A 的用户名/终端类型记到 B 名下；且 saveTerminalPreferences 失败会跳过后续 UI 更新，
    // 服务端会话已建但界面停在选项页，用户重试就会多开一个 SSH 会话。
    if (this.sshStarting || this.disposed || !this.peerID) { return; }
    const peerID: string = this.peerID;
    const tag: string = this.selectedTag;
    const revision: number = this.revision;
    const client: TailscaleClient = this.client;
    const user: string = this.username.trim() || 'root';
    const termType: string = this.terminalType.trim() || 'xterm-256color';
    const remember: boolean = this.rememberOptions;
    this.sshStarting = true;
    let job: TailscaleJob | undefined = undefined;
    try {
      const request: TailscaleRequest = new TailscaleRequest();
      request.Tag = tag; request.StableID = peerID; request.Username = user; request.TerminalType = termType;
      const result = await client.call('ssh-start', request);
      job = result.Job !== undefined && result.Job !== null ? result.Job : undefined;
    } catch (e) {
      this.sshStarting = false;
      toast((e as Error).message);
      return;
    }
    this.sshStarting = false;
    if (job === undefined) { return; }
    const createdJob: TailscaleJob = job;
    if (this.disposed || revision !== this.revision) {
      // 已销毁或界面上下文已换代：刚创建的服务端会话无人接管，立即取消并移除，避免孤儿 shell。
      // 必须用发起时的 client（旧目录/旧 generation），不能跟随后续 serviceChanged 改去新服务。
      const cancel: TailscaleRequest = new TailscaleRequest(); cancel.Tag = tag; cancel.JobID = createdJob.ID;
      client.call('job-cancel', cancel).then(() => { client.call('job-dismiss', cancel).catch(() => {}); }).catch(() => {});
      return;
    }
    // 先进入终端视图，再保存偏好：保存失败只提示，不影响已建立的会话。
    this.activeSessionID = createdJob.ID;
    this.pageMode = 'terminals';
    // 轮询可能已先一步把新会话放进 this.jobs：按 ID 去重，避免重复 key 造成重复终端视图。
    if (!this.jobs.some((item: TailscaleJob) => item.ID === createdJob.ID)) {
      this.jobs = this.jobs.concat([createdJob]);
    }
    try {
      const preferences: TerminalPreferences = loadTerminalPreferences(this.directory);
      const id: string = 'local|' + tag + '|' + peerID;
      preferences.remembered = preferences.remembered.filter((option: SSHRememberedOptions) => option.id !== id);
      preferences.remembered.push({ id: id, username: user, terminalType: termType, quick: remember });
      saveTerminalPreferences(this.directory, preferences);
    } catch (e) {
      toast('会话已建立，但保存连接选项失败：' + (e as Error).message);
    }
  }
  private async closeSession(job: TailscaleJob): Promise<void> {
    if (this.closingSessions.includes(job.ID)) { return; }
    this.closingSessions = this.closingSessions.concat([job.ID]);
    try {
      // 旧实现把取消/移除失败都吞在 jobAction 里，仍继续下一步并切换当前会话选择：
      // 原 SSH 会话其实还活着，界面却切走/隐藏，用户以为已关闭。现在任一步失败即中止。
      if (!job.Done && !await this.jobAction(job, 'job-cancel')) { return; }
      if (!await this.jobAction(job, 'job-dismiss')) { return; }
      this.activeSessionID = this.sessions().find((session: TailscaleJob) => session.ID !== job.ID)?.ID ?? '';
    } finally {
      const at: number = this.closingSessions.indexOf(job.ID);
      if (at >= 0) { this.closingSessions.splice(at, 1); }
    }
  }
  private bytes(value: number): string { if (value < 1024) { return value.toString() + ' B'; } return value >= 1048576 ? (value / 1048576).toFixed(1) + ' MiB' : (value / 1024).toFixed(1) + ' KiB'; }
  @Builder
  private separator() {
    Divider().strokeWidth(0.5).color($r('app.color.hairline')).margin({ left: 16, right: 16 })
  }
  @Builder
  private section(label: string) {
    Text(label).fontSize(13).fontColor($r('app.color.text_dim')).width('100%').margin({ top: 8, bottom: 8 })
  }
  @Builder
  private row(label: string, value: string = '', chevron: boolean = false, icon: Resource = $r('app.media.ic_doc'), showIcon: boolean = false) {
    Row({ space: 10 }) {
      if (showIcon) { Image(icon).width(19).height(19) }
      Text(label).fontSize(15).fontColor($r('app.color.text')).layoutWeight(1)
      if (value) { Text(value).fontSize(13).fontColor($r('app.color.text_dim')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '58%' }) }
      if (chevron) { Image($r('app.media.ic_chevron')).width(14).height(14).opacity(0.35) }
    }.height(56).padding({ left: 16, right: 16 }).width('100%')
  }
  @Builder
  private actionRow(label: string, icon: Resource, action: () => void, danger: boolean = false) {
    Row({ space: 12 }) {
      Image(icon).width(19).height(19)
      Text(label).fontSize(15).fontColor(danger ? '#df4545' : $r('app.color.text')).layoutWeight(1)
      Image($r('app.media.ic_chevron')).width(14).height(14).opacity(0.35)
    }.height(56).padding({ left: 16, right: 16 }).width('100%').onClick(action)
      .clickEffect({ level: ClickEffectLevel.LIGHT })
  }
  @Builder
  private peerRow(peer: Peer) {
    Row({ space: 12 }) {
      Circle().width(8).height(8).fill(peer.Online ? '#30C759' : '#888888')
      Column({ space: 5 }) {
        Text(tailscalePeerName(peer)).fontSize(15).fontColor($r('app.color.text'))
        Text((peer.TailscaleIPs ?? [])[0] ?? '').fontColor($r('app.color.text_dim')).fontSize(12)
        if (this.badges(peer).length > 0) {
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.badges(peer), (badge: PeerBadge) => {
              Text(badge.text).fontSize(12).fontColor(Color.White).backgroundColor(badge.color).padding({ left: 7, right: 7, top: 3, bottom: 3 }).borderRadius(12).margin({ right: 4, bottom: 4 })
            }, (badge: PeerBadge) => badge.text)
          }
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Image($r('app.media.ic_chevron')).width(14).height(14).opacity(0.35)
    }.padding({ left: 16, right: 16, top: 12, bottom: 12 }).constraintSize({ minHeight: 72 }).width('100%').onClick(() => { this.selectPeer(peer.StableID); })
      .gesture(LongPressGesture().onAction(() => { if (this.canSSH(peer)) { this.sshOptions(peer); } }))
  }
  @Builder
  private endpointContent(endpoint: Endpoint) {
    this.section('状态')
    Column() {
      Row({ space: 12 }) {
        Image($r('app.media.ic_ts_power')).width(19).height(19)
        Text('状态').fontSize(15).fontColor($r('app.color.text')).layoutWeight(1)
        Circle().width(8).height(8).fill(this.statusColor(endpoint.BackendState))
        Text(stateText(endpoint.BackendState)).fontSize(13).fontColor(this.statusColor(endpoint.BackendState))
      }.height(56).padding({ left: 16, right: 16 }).width('100%')
      if (endpoint.BackendState === 'Running' && endpoint.Self) {
        this.separator()
        Row() { this.row('此设备', tailscalePeerName(endpoint.Self), true, $r('app.media.ic_ts_device'), true) }
          .onClick(() => { this.selectPeer(endpoint.Self!.StableID); })
        if (endpoint.ExitNode || this.peers().some((peer: Peer) => peer.ExitNodeOption)) {
          this.separator()
          Row() { this.row('出口节点', endpoint.ExitNode ? tailscalePeerName(endpoint.ExitNode) : '已禁用', true, $r('app.media.ic_ts_route'), true) }
            .onClick(() => { this.search = ''; this.choosingExit = true; })
        }
      }
      if (endpoint.BackendState === 'Running' && (endpoint.WaitingFileCount + endpoint.ReceivingFileCount > 0 || this.sends().length > 0)) {
        this.separator()
        Row() { this.row('Taildrop', (endpoint.WaitingFileCount + endpoint.ReceivingFileCount).toString() + ' 个文件', true, $r('app.media.ic_ts_inbox'), true) }.onClick(() => { this.openInbox(); })
      }
      if (endpoint.AuthURL) {
        this.separator()
        this.actionRow('打开登录页面', $r('app.media.ic_ts_login'), () => { this.openAuth(); })
        this.separator()
        this.actionRow('显示登录二维码', $r('app.media.ic_ts_qr'), () => { this.showAuthQR(); })
      }
      if (endpoint.SupportsReauthenticate && endpoint.BackendState === 'NeedsLogin' && !endpoint.AuthURL && !endpoint.KeyAuth) {
        this.separator()
        Row() { this.actionRow('重新认证', $r('app.media.ic_ts_key'), () => { this.action('reauthenticate'); }) }.enabled(!this.busy)
      }
    }.width('100%').backgroundColor($r('app.color.card')).borderRadius(20).clip(true)
    ForEach(endpoint.UserGroups ?? [], (group: UserGroup) => {
      this.section(group.DisplayName || group.LoginName)
      Column() {
        ForEach(group.Peers ?? [], (peer: Peer, index: number) => {
          if (index > 0) { this.separator() }
          this.peerRow(peer)
        }, (peer: Peer) => this.peerRevision(peer))
      }.width('100%').backgroundColor($r('app.color.card')).borderRadius(20).clip(true)
    }, (group: UserGroup) => group.UserID.toString())
  }
  @Builder
  private peerContent(peer: Peer) {
    this.section('设备信息')
    Column() {
    this.row('状态', peer.Online ? '已连接' : '未连接')
    if (peer.StableID === this.endpoint()?.Self?.StableID) {
      this.separator()
    Row() { this.row('网络', this.endpoint()?.NetworkName ?? '') }
        .onClick(() => { this.copy(this.endpoint()?.NetworkName ?? ''); })
    }
    this.separator()
    Row() { this.row('MagicDNS', peer.DNSName ?? '') }.onClick(() => { this.copy(peer.DNSName); })
    this.separator()
    Row() { this.row('主机名', peer.HostName) }.onClick(() => { this.copy(peer.HostName); })
    ForEach(peer.TailscaleIPs ?? [], (ip: string) => {
      this.separator()
    Row() { this.row(ip.includes(':') ? 'IPv6' : 'IPv4', ip) }.onClick(() => { this.copy(ip); })
    }, (ip: string) => ip)
    this.separator()
    this.row('系统', peer.OS)
    this.separator()
    this.row('密钥', this.expiry(peer))
    if (!peer.Online && peer.LastSeen > 0) { this.row('最后可见', new Date(peer.LastSeen * 1000).toLocaleString()) }
    if (peer.ExitNodeOption) { this.row('出口节点', peer.ExitNode ? '使用中' : '可用') }
    if (peer.ShareeNode) { this.row('共享进入', '是') }
    if ((peer.SSHHostKeys ?? []).length > 0) { this.row('SSH', '可用') }
    }.width('100%').backgroundColor($r('app.color.card')).borderRadius(20).clip(true)
    if (peer.StableID === this.endpoint()?.Self?.StableID && this.endpoint()?.BackendState === 'Running' && !this.endpoint()?.KeyAuth) {
      this.section('账户')
      Column() {
        if (this.endpoint()?.SupportsReauthenticate) { this.actionRow('重新认证', $r('app.media.ic_ts_key'), () => { this.action('reauthenticate'); }); this.separator() }
        this.actionRow('退出登录', $r('app.media.ic_ts_login'), () => {
          AlertDialog.show({ title: '退出 Tailscale 登录', message: '此设备将离开当前网络，随后可重新登录。', primaryButton: { value: '取消', action: () => {} }, secondaryButton: { value: '退出登录', action: () => { this.action('logout'); } } });
        }, true)
      }.width('100%').backgroundColor($r('app.color.card')).borderRadius(20).clip(true)
    }
    if (this.canSSH(peer)) {
      Column() { this.actionRow('SSH 连接', $r('app.media.ic_ts_terminal'), () => { this.sshOptions(peer); }) }.width('100%').backgroundColor($r('app.color.card')).borderRadius(20)
    }
    if (peer.Online && peer.CanReceiveFiles && this.endpoint()?.CanShareFiles && peer.StableID !== this.endpoint()?.Self?.StableID) {
      Column() { this.actionRow('发送文件', $r('app.media.ic_share_a'), () => { this.selectFiles(); }) }.width('100%').backgroundColor($r('app.color.card')).borderRadius(20)
        .onDrop((event: DragEvent) => {
          try {
            const records: unifiedDataChannel.UnifiedRecord[] = event.getData().getRecords();
            const uris: string[] = [];
            for (const record of records) {
              if (record instanceof unifiedDataChannel.File) { uris.push(record.uri); }
            }
            this.sendFiles(uris, peer.StableID);
          } catch (e) { toast((e as Error).message); }
        })
    }
    if (peer.Online && (peer.TailscaleIPs ?? []).length > 0 && peer.StableID !== this.endpoint()?.Self?.StableID) {
      this.pingContent()
    }
  }
  @Builder
  private pingContent() {
    Text('Ping').fontSize(18).fontColor($r('app.color.text'))
    Button(this.pingJobID && !this.ping()?.Done ? '停止' : '开始').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => { if (this.pingJobID && !this.ping()?.Done) { this.stopPing(); } else { this.startPing(); } })
    if (this.ping()?.Ping) {
      Text(this.ping()!.Ping!.Error || this.ping()!.Ping!.LatencyMs.toFixed(1) + ' ms').fontColor($r('app.color.text'))
      Text(this.ping()!.Ping!.IsDirect ? '直接连接 · ' + this.ping()!.Ping!.Endpoint : this.ping()!.Ping!.PeerRelay ? '对等中继 · ' + this.ping()!.Ping!.PeerRelay : 'DERP 中继 · ' + this.ping()!.Ping!.DERPRegionCode).fontColor($r('app.color.text_dim'))
      if ((this.ping()?.History ?? []).length > 1) { Polyline().points(this.pingPoints()).stroke($r('app.color.accent')).strokeWidth(2).fill(Color.Transparent).width(300).height(90) }
    }
  }
  @Builder
  private inboxContent() {
    if (this.inboxLoading) { Text('正在读取收件箱…').fontColor($r('app.color.text_dim')) }
    Text('Taildrop').fontSize(20).fontColor($r('app.color.text'))
    if (this.transferError || this.inboxError) { Text(this.transferError || this.inboxError).fontColor('#df4545').copyOption(CopyOptions.LocalDevice) }
    ForEach(this.sendGroups(), (group: SendGroup) => {
      Column({ space: 10 }) {
        Row() { Text('发送给 ' + group.PeerName).fontColor($r('app.color.text')).layoutWeight(1)
          Button('停止此批发送').enabled(group.Files.some((job: TailscaleJob) => !job.Done)).fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => { this.cancelGroup(group); }) }
        ForEach(group.Files, (job: TailscaleJob) => {
      Column({ space: 6 }) {
        Text(job.Name + ' → ' + job.PeerName).fontColor($r('app.color.text'))
        Text((job.Error === 'Cancelled' ? '已取消' : job.Error) || (job.Done ? '已发送' : job.Phase === 'uploading' ? '正在准备文件' : job.Phase === 'queued' ? '等待发送' : '正在发送')).fontColor(job.Error ? '#df4545' : $r('app.color.text_dim'))
        Text(this.bytes(job.Progress) + ' / ' + this.bytes(job.Size)).fontColor($r('app.color.text_dim'))
        Progress({ value: job.Size > 0 ? job.Progress / job.Size * 100 : 0, total: 100, type: ProgressType.Linear }).width('100%')
        Button(job.Done ? '移除记录' : '取消').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => { this.jobAction(job, job.Done ? 'job-dismiss' : 'job-cancel'); })
      }.width('100%').padding(14).backgroundColor($r('app.color.card')).borderRadius(14)
    }, (job: TailscaleJob) => job.ID)
      }.width('100%')
    }, (group: SendGroup) => group.ID + JSON.stringify(group.Files))
    ForEach(this.receiving(), (entry: InboxReceiving) => {
      Column({ space: 6 }) {
        Text(entry.file.Name + ' · 来自 ' + entry.file.SenderName).fontColor($r('app.color.text'))
        Text(this.bytes(entry.file.ReceivedBytes) + ' / ' + this.bytes(entry.file.Size)).fontColor($r('app.color.text_dim'))
        Progress({ value: entry.file.Size > 0 ? entry.file.ReceivedBytes / entry.file.Size * 100 : 0, total: 100, type: ProgressType.Linear }).width('100%')
        Button('取消接收').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => { this.cancelReceive(entry.file, entry.context); })
      }.width('100%').padding(14).backgroundColor($r('app.color.card')).borderRadius(14)
    }, (entry: InboxReceiving) => entry.context.generation.toString() + '|' + entry.context.tag + '|' + entry.file.SenderID + '/' + entry.file.Name + '/' + String(entry.file.ReceivedBytes) + '/' + String(entry.file.Size))
    ForEach(this.files(), (entry: InboxFile) => {
      Column({ space: 6 }) {
        Text(entry.file.Name).fontColor($r('app.color.text')).onClick(() => { this.fileAction(entry.file, 'open', entry.context); })
        Text(this.bytes(entry.file.Size) + ' · ' + entry.file.SenderName + ' · ' + new Date(entry.file.ModifiedAt * 1000).toLocaleString()).fontSize(12).fontColor($r('app.color.text_dim'))
        Row({ space: 8 }) {
          Button('打开').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => { this.fileAction(entry.file, 'open', entry.context); })
          Button('另存为').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => { this.fileAction(entry.file, 'save', entry.context); })
          Button('分享').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => { this.fileAction(entry.file, 'share', entry.context); })
          Button('删除').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => { this.fileAction(entry.file, 'delete', entry.context); })
        }
      }.width('100%').padding(14).backgroundColor($r('app.color.card')).borderRadius(14)
    }, (entry: InboxFile) => entry.context.generation.toString() + '|' + entry.context.tag + '|' + entry.file.Name + '/' + String(entry.file.Size) + '/' + String(entry.file.ModifiedAt))
    if (this.files().length > 0) { Button('清空收到的文件').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => { this.deleteAll(); }) }
    if (this.files().length === 0 && this.receiving().length === 0 && this.sends().length === 0) { Text('收件箱为空').fontColor($r('app.color.text_dim')) }
  }
  @Builder
  private terminalContent() {
    Column() {
      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.sessions(), (job: TailscaleJob) => {
            Button(job.Name + (job.Done ? ' · 已结束' : '')).fontSize(13).height(36).borderRadius(10)
              .fontColor(job.ID === this.activeSessionID ? Color.White : $r('app.color.text'))
              .backgroundColor(job.ID === this.activeSessionID ? $r('app.color.accent') : $r('app.color.card_btn'))
              .onClick(() => { this.activeSessionID = job.ID; })
          }, (job: TailscaleJob) => job.ID + String(job.Done))
          Button('新建会话').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => { this.pageMode = 'ssh-targets'; this.peerID = ''; })
          Button('终端设置').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => { this.pageMode = 'settings'; })
        }
      }.scrollable(ScrollDirection.Horizontal).width('100%')
      Stack() {
        ForEach(this.sessions(), (job: TailscaleJob) => {
          Column() {
            TailscaleTerminalView({ directory: this.targetDirectory(), preferencesDirectory: this.directory, active: job.ID === this.activeSessionID, job: job })
            Button('关闭会话').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => { this.closeSession(job); })
          }.width('100%').height('100%').visibility(job.ID === this.activeSessionID ? Visibility.Visible : Visibility.Hidden)
        }, (job: TailscaleJob) => job.ID)
      }.layoutWeight(1).width('100%')
    }.layoutWeight(1).width('100%')
  }
  @Builder
  private details() {
    Column() {
      Row({ space: 8 }) {
        Text('‹').fontSize(28).fontColor($r('app.color.text')).width(34).textAlign(TextAlign.Center).onClick(() => { this.back(); })
        Text(this.pageMode === 'inbox' ? 'Taildrop' : this.pageMode === 'terminals' ? 'SSH' : this.pageMode === 'settings' ? '终端配置' : this.choosingExit ? '出口节点' : this.peerID ? (this.peer() ? tailscalePeerName(this.peer()!) : '设备') : (this.endpoints.length > 1 ? 'Tailscale: ' + this.selectedTag : 'Tailscale'))
          .fontSize(20).fontColor($r('app.color.text')).layoutWeight(1)
      }.width('100%').padding({ left: 12, right: 20, top: 16, bottom: 12 })
      if (this.pageMode === 'terminals') { this.terminalContent() }
      else if (this.pageMode === 'settings') { Column() { TailscaleTerminalSettings({ directory: this.directory }) }.layoutWeight(1).width('100%') }
      else {
        Scroll() {
          Column({ space: 14 }) {
            if (this.pageMode === 'inbox') { this.inboxContent() }
            else if (this.pageMode === 'ssh-targets') {
              Text('选择 SSH 设备').fontSize(18).fontColor($r('app.color.text'))
              Select(this.endpoints.map((endpoint: Endpoint): SelectOption => { return { value: endpoint.Tag }; })).value(this.selectedTag).onSelect((_: number, tag: string) => { this.selectedTag = tag; })
              ForEach(this.peers().filter((peer: Peer) => this.canSSH(peer)), (peer: Peer) => {
                Button(tailscalePeerName(peer)).fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => { this.sshOptions(peer); })
              }, (peer: Peer) => peer.StableID)
            }
            else if (this.pageMode === 'ssh-options') {
              TextInput({ text: this.username, placeholder: '用户名' }).onChange((value: string) => { this.username = value; })
              TextInput({ text: this.terminalType, placeholder: '终端类型' }).onChange((value: string) => { this.terminalType = value; })
              Row() {
                Text('记住选项并快速连接').fontColor($r('app.color.text')).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.rememberOptions }).onChange((value: boolean) => { this.rememberOptions = value; })
              }
              Button('连接').fontSize(15).height(44).borderRadius(12).backgroundColor($r('app.color.accent')).fontColor(Color.White).onClick(() => { this.connectSSH(); })
            } else if (this.pageMode === 'share') {
              Text('选择接收设备 · ' + this.pendingURIs.length.toString() + ' 个文件').fontColor($r('app.color.text'))
              Select(this.shareEndpoints().map((endpoint: Endpoint): SelectOption => { return { value: endpoint.Tag }; })).value(this.selectedTag).onSelect((_: number, tag: string) => { this.selectedTag = tag; })
              if (!this.peers().some((peer: Peer) => peer.Online && peer.CanReceiveFiles && peer.StableID !== this.endpoint()?.Self?.StableID)) { Text('没有可接收文件的在线设备').fontColor($r('app.color.text_dim')) }
              ForEach(this.peers().filter((peer: Peer) => peer.CanReceiveFiles && peer.StableID !== this.endpoint()?.Self?.StableID), (peer: Peer) => {
                Button(tailscalePeerName(peer) + (peer.Online ? '' : ' · 离线')).enabled(peer.Online).fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => { this.sendFiles(this.pendingURIs, peer.StableID); })
              }, (peer: Peer) => peer.StableID)
            } else if (this.choosingExit) {
              TextInput({ placeholder: '搜索出口节点', text: this.search }).onChange((value: string) => { this.search = value; })
              Column() {
                Row() { this.row('已禁用', this.endpoint()?.ExitNode ? '' : '✓') }.enabled(!this.busy).onClick(() => { this.action('exit'); })
                ForEach(this.candidates(), (peer: Peer) => {
                  this.separator()
                  Row({ space: 12 }) {
                    Circle().width(8).height(8).fill(peer.Online ? '#30c759' : '#898b91')
                    Column({ space: 4 }) {
                      Text(tailscalePeerName(peer)).fontSize(15).fontColor($r('app.color.text'))
                      Text((peer.TailscaleIPs ?? [])[0] ?? '').fontSize(12).fontColor($r('app.color.text_dim'))
                    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                    if (peer.StableID === this.endpoint()?.ExitNode?.StableID) { Text('✓').fontSize(15).fontColor($r('app.color.accent')) }
                  }.height(64).padding({ left: 16, right: 16 }).width('100%').enabled(!this.busy).onClick(() => { this.action('exit', peer.StableID); })
                }, (peer: Peer) => this.peerRevision(peer))
              }.width('100%').backgroundColor($r('app.color.card')).borderRadius(20).clip(true)
            } else if (this.peerID && this.peer()) {
              ForEach([this.peer()!], (peer: Peer) => { this.peerContent(peer) }, (peer: Peer) => this.peerRevision(peer))
            }
            else if (this.endpoint()) {
              ForEach([this.endpoint()!], (endpoint: Endpoint) => { this.endpointContent(endpoint) }, (endpoint: Endpoint) => this.endpointRevision(endpoint))
            }
          }.width('100%').padding({ left: 20, right: 20, top: 8, bottom: 24 }).alignItems(HorizontalAlign.Start)
        }.layoutWeight(1).width('100%').align(Alignment.TopStart)
      }
    }.padding({ top: this.coverTop, bottom: this.coverBottom }).height('100%').width('100%').backgroundColor($r('app.color.bg'))
  }
  build() {
    Column({ space: 8 }) {
      if (this.running && this.endpoints.length > 0) {
        Text('端点').fontSize(13).fontColor($r('app.color.text_dim')).width('100%').margin({ bottom: 8 })
        Column() {
          ForEach(this.endpoints, (endpoint: Endpoint, index: number) => {
            if (index > 0) { this.separator() }
            Row({ space: 14 }) {
              Image($r('app.media.ic_ts_logo')).width(19).height(19)
              Text(this.endpoints.length === 1 ? 'Tailscale' : 'Tailscale: ' + endpoint.Tag).fontSize(16).fontColor($r('app.color.text')).layoutWeight(1)
              if (endpoint.UnreadFileCount > 0) { Text(endpoint.UnreadFileCount.toString()).fontSize(12).fontColor($r('app.color.accent')) }
              if (this.jobs.some((job: TailscaleJob) => job.Tag === endpoint.Tag && job.Kind === 'send' && !!job.Error && job.Error !== 'Cancelled')) { Text('!').fontSize(12).fontColor('#df4545') }
              Image($r('app.media.ic_chevron')).width(15).height(15).opacity(0.35)
            }.height(56).padding({ left: 16, right: 16 }).width('100%')
              .onClick(() => {
                this.stopPing(); this.selectedTag = endpoint.Tag; this.peerID = ''; this.choosingExit = false;
                this.pageMode = ''; this.showDetails = true;
              })
              .gesture(LongPressGesture().onAction(() => { this.sshTargets(endpoint); }))
          }, (endpoint: Endpoint) => this.endpointRevision(endpoint) + String(this.jobs.some((job: TailscaleJob) => job.Tag === endpoint.Tag && job.Kind === 'send' && !!job.Error && job.Error !== 'Cancelled')))
        }.width('100%').backgroundColor($r('app.color.card')).borderRadius(20).clip(true)
      }
      if (this.error) { Text(this.error).fontSize(13).fontColor($r('app.color.text_dim')) }
      if (this.shareURIs.length > 0 && this.shareEndpoints().length === 0 && !this.error) { Text('当前没有可发送文件的 Tailscale 端点').fontColor($r('app.color.text_dim')) }
      if (this.sessions().length > 0) {
        Column() { this.actionRow('SSH 会话 · ' + this.sessions().length.toString(), $r('app.media.ic_ts_terminal'), () => {
          this.pageMode = 'terminals'; this.ensureActiveSession(); this.showDetails = true;
        }) }.width('100%').backgroundColor($r('app.color.card')).borderRadius(20)
      }
    }.width('100%')
      // 【鸿蒙 7.0 / API 26 变更】`$$this.xxx` 双向绑定语法已被移除，
      // 编译直接报 `Cannot find name '$$this'`。
      // bindContentCover 的第一个参数是普通 boolean（见 common.d.ts:23553
      // `bindContentCover(isShow: boolean, builder: CustomBuilder, ...)`），
      // 所以这里直接传状态值；关闭时由 onWillDismiss 回写状态。
      .bindContentCover(this.showDetails, this.details, {
        onWillDismiss: () => {
          this.showDetails = false;
          this.back();
        }
      })
  }
}
