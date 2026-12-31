import { isKernelConfigFile, stageConfigurationBackup, removeStagedBackup } from '../common/ConfigFiles';
import { TailscaleTerminalSettings } from '../components/TailscaleTerminalSettings';
import { TailscaleTools } from '../components/TailscaleTools';
import { notificationManager } from '@kit.NotificationKit';
import { common, Want } from '@kit.AbilityKit';
import { bundleManager } from '@kit.AbilityKit';
import { BusinessError, zlib } from '@kit.BasicServicesKit';
import { KeyboardAvoidMode, promptAction } from '@kit.ArkUI';
// 第 37 轮（存活优先）：UI 进程不再静态 import 两套内核 .so。
// 旧写法让 UI 一启动就映射 libentry.so + libkernel_official.so（真机空载 RSS ~141 MB / PSS ~80 MB），
// LowMemoryKill 风险显著升高；现在由 KernelUiModules 在当前内核真正被用到时按需同步加载。
import { http, vpnExtension, connection, statistics, socket } from '@kit.NetworkKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { webview } from '@kit.ArkWeb';
import { resourceManager } from '@kit.LocalizationKit';
import { hidebug } from '@kit.PerformanceAnalysisKit';
import { FaultLogger } from '@kit.PerformanceAnalysisKit';
import { ClashApi, ProxyEntry, ProxyHistoryPoint, toast, parseProxies } from '../common/ClashApi';
import { prepareKernelConfig, trimKernelLogs, getKernelLogLevel, setKernelLogLevel,
  buildVpnConfigFromActive, proxyOnlyConfig, localProxyPort, getActiveKernel, setActiveKernel, kernelDir, migrateLegacyLayout, fixLegacyPaths,
  validateKernelConfig,
  trimRuntimeLog, trimCacheFile, trimLogsByTable, vpnClashApiBase, vpnClashController,
  KERNEL_REF1ND, KERNEL_OFFICIAL, KernelApi, readClashSecret } from '../common/KernelConfig';
import { SubItem, loadSubscriptions, saveSubscriptions, buildSubscriptionConfig,
  completeSubscriptionConfig, renderSubscriptionConfig, downloadSubscription, writeProviderFile, providerFilePath, fetchSubscriptionUsage, parseSubscriptionUsage, SubUsage,
  formatBytes, parseNodeLinks, buildStaticSubscriptionConfig, sanitizeTag, normalizeInterval, looksLikeProviderNodes,
  applyUsageSnapshot, cleanupSubscriptionFiles, firstInvalidGroupDefault } from '../common/Subscriptions';
import { downloadOvpnText, convertOvpnToSingBoxConfig, isOvpnText, resolveOvpnHosts } from '../common/OvpnImport';
import { VpnStateInfo, readVpnState, isVpnDesired, writeVpnDesired, isUiBackground, setUiBackground,
  writeTextAtomic,
VPN_PHASE_STARTING, VPN_PHASE_RUNNING, VPN_PHASE_FAILED, VPN_PHASE_STOPPED, cleanupStaleTempFiles } from '../common/VpnState';
import { registerWatchdog, unregisterWatchdog } from '../common/WatchdogWork';
import { watchdogLog, consumeRestartBudget,
  resetRestartBudget, clearAllRestartBudget } from '../common/Resilience';
import { WarpEndpoint, WarpPoll, WARP_STATE_IDLE, WARP_STATE_RUNNING,
  WARP_STATE_DONE, WARP_STATE_FAILED, buildWarpMasqueConfig, resolveWarpConfigName } from '../common/Warp';
import { BpSize, BreakpointWatcher, breakpointOf, screenWidthVp } from '../common/Breakpoints';
import { PollGate, utf8LogTail, writeAllText, writeAllBytesView } from '../common/AsyncControl';
import { loadUiKernelApi, cachedUiKernelApi } from '../common/KernelUiModules';
import { isLocalProxyActive, wasLocalProxyActive, writeLocalProxyActive } from '../common/LocalKernelActive';

// 语义色全部走资源（base 为浅色、dark 为深色），跟随系统深浅色自动切换
const BG: ResourceColor = $r('app.color.bg');
const CARD: ResourceColor = $r('app.color.card');
const CARD_INNER: ResourceColor = $r('app.color.card_inner');
const CARD_BTN: ResourceColor = $r('app.color.card_btn');
const HAIRLINE: ResourceColor = $r('app.color.hairline');
const TEXT: ResourceColor = $r('app.color.text');
const TEXT_DIM: ResourceColor = $r('app.color.text_dim');
const ACCENT: ResourceColor = $r('app.color.accent');

interface StatsJson {
  mem: number;
  goroutines: number;
}

interface ConnItem {
  id?: string;
  chains?: string[];
  upload?: number;
  download?: number;
  start?: string;
  rule?: string;
  rulePayload?: string;
  metadata?: ConnMeta;
}

interface ConnMeta {
  host?: string;
  destinationIP?: string;
  destinationPort?: string;
  sourceIP?: string;
  sourcePort?: string;
  network?: string;
  type?: string;
  processPath?: string;
}

interface ConnDetail {
  id: string;
  host: string;
  chain: string;
  upload: number;
  download: number;
  network: string;
  type: string;
  sourceIP: string;
  sourcePort: string;
  destIP: string;
  destPort: string;
  rule: string;
  rulePayload: string;
  start: string;
  processPath: string;
}

interface NodeDetailField {
  label: string;
  value: string;
}

interface NodeServer {
  name: string;
  addr: string;
}

interface UiSettings {
  notifications: boolean;
  notifySpeed: boolean;
  deprecatedWarn: boolean;
  allowBypass: boolean;
  memLimit: boolean;
  powerReport: boolean;
  updateSource: string;
  updateChannel: string;
  ghToken: string;
  autoCheckUpdate: boolean;
  autoRedirect: boolean;
  perAppProxy: boolean;
  hideVpn: boolean;
  renameIfaces: boolean;
  remoteJson: string;
  chatTheme?: string;
  activeConfig?: string;
}

interface TrafficRow {
  label: string;
  up: number;
  down: number;
  count: number;
}

interface MemProc {
  name: string;
  pid: number;
  rssKb: number;
}

interface RemoteServer {
  name: string;
  address: string;
  token: string;
}

interface ConnResp {
  uploadTotal: number;
  downloadTotal: number;
  connections: ConnItem[];
  memory?: number;
  goroutines?: number;
  pssKb?: number;
  rssKb?: number;
  tunnels?: string[];
}

/** 日志列表数据源：2000 行用 LazyForEach 只渲染可见项，避免一次建几千个 Text 节点 */
/** 工作目录浏览项 */
class DirItem {
  name: string = '';
  isDir: boolean = false;
  size: number = 0;
}
class LogDataSource implements IDataSource {
  private items: string[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): string {
    return this.items[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const pos: number = this.listeners.indexOf(listener);
    if (pos >= 0) {
      this.listeners.splice(pos, 1);
    }
  }

  setItems(items: string[]): void {
    this.items = items;
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i].onDataReloaded();
    }
  }
}
@Entry
@Component
struct Index {
  @StorageLink('tailscaleOpen') @Watch('openTailscaleTools') tailscaleOpen: string = '';
  @State tab: number = 0;
  private openTailscaleTools(): void { if (this.tailscaleOpen) { this.tab = 2; } }
  /**
   * 响应式断点（鸿蒙 7.0 多设备适配）。
   *
   * 应用声明了 tablet 设备类型，但之前没有任何断点逻辑 —— 平板/折叠屏上只是把
   * 手机布局等比放大：内容被拉得过宽、一行塞下过多元素、点按目标过大。
   *
   * 三档（vp）：sm < 600（手机竖屏） / md 600~840（折叠展开、手机横屏） /
   *            lg >= 840（平板、2in1、折叠屏完全展开）。
   *
   * 用 @State 而非普通字段：断点变化要触发整页重排。
   */
  @State bpSize: string = BpSize.SM;
  /** 当前窗口宽度（vp），用于按比例算内容最大宽度等 */
  @State windowWidthVp: number = 360;
  /** 断点监听器（非状态，避免参与 diff） */
  private bpWatcher: BreakpointWatcher | undefined = undefined;
  @State running: boolean = false;
  @State starting: boolean = false;
  @State statusText: string = '未启动';
  @State configName: string = 'config.json';
  @State configs: string[] = [];
  @State activeConfig: string = 'config.json';
  @State editingFile: string = 'config.json';
  @State showConfigList: boolean = false;
  @State showDashSettings: boolean = false;
  @State showCreateDialog: boolean = false;
  @State showQuality: boolean = false;
  @State qualityText: string = '未测试';
  @State qualityRunning: boolean = false;
  @State newConfigName: string = '';
  /** 新建配置表单（对齐 sing-box 官方 Profiles 的 New Profile）：类型 local / remote、URL、自动更新间隔 */
  @State newConfigType: string = 'local';
  @State newConfigUrl: string = '';
  @State newConfigInterval: string = '24h';
  // ---------------- 订阅 ----------------
  @State subs: SubItem[] = [];
  @State showSubDialog: boolean = false;
  @State subUrl: string = '';
  @State subName: string = '';
  @State subMode: string = 'nodes';
  @State subError: string = '';
  @State subBusy: boolean = false;
  @State subUsage: string[] = [];
  @State subUsageLoaded: boolean = false;
  /** 订阅自动更新：上次检查时间 / 本会话已自动尝试过的订阅名 */
  private subAutoCheckAt: number = 0;
  private subAutoTried: string[] = [];
  /** 正在更新中的订阅（name|url）：防自动更新与手动更新并发 */
  private subUpdating: string[] = [];
  /** loadSubUsage 世代号：晚到的旧加载结果直接丢弃（防用量错位） */
  private subUsageSeq: number = 0;
  /** setMode 并发序号：只允许最新一次请求改 this.mode（避免旧请求超时回滚覆盖新值） */
  private modeSeq: number = 0;
  /** 输入框、导入器和本地编辑共用一个配置写锁，不能仅靠按钮文案防并发。 */
  private configMutationBusy: boolean = false;
  /** 最近一次 VPN 文件下单失败的原因（扩展写的 error：HTTP 400 / expired / …） */
  private lastVpnActionError: string = '';
  /**
   * 文件下单（action-req / delay-req）的请求 ID 发号器。
   *
   * 旧实现用 `Date.now()` 当 id：扩展侧按 `id <= actionLastId` 去重，
   * 同一毫秒内发两次（连点两个节点、切模式后立刻切节点）第二单的 id 与第一单相同，
   * 会被扩展当成重复请求直接丢弃 → 界面等满 12 秒后报「VPN 扩展未响应」，
   * 但内核其实已经按第一单改过了。
   * 这里改成「毫秒时间戳 * 1000 + 自增序号」：既保持与旧 id 同一量级（可比大小），
   * 又保证严格单调递增。
   */
  private actionSerial: number = 0;
  /** VPN 文件下单是单槽邮箱（action-req.json）：并发请求必须串行，否则后单覆盖前单。 */
  private vpnActionChain: Promise<void> = Promise.resolve();
  private nextActionId(): number {
    this.actionSerial = (this.actionSerial + 1) % 1000;
    return Date.now() * 1000 + this.actionSerial;
  }
  /** 最近一次成功切 mode 的时间：早于它的 clash-config.json（旧值）不允许回填 UI */
  private modeChangedAt: number = 0;
  /** 恢复出厂进行中：防双击并发（并发备份会撞同一个输出名、并发 purge 会互相撕） */
  private factoryBusy: boolean = false;
  @State createError: string = '';
  @State showUpload: boolean = true;
  @State showDownload: boolean = true;
  @State showDebug: boolean = true;
  @State showConn: boolean = true;
  @State showMode: boolean = true;
  @State pendingDelete: string = '';
  @State mode: string = 'rule';
  @State upSpeed: number = 0;
  @State downSpeed: number = 0;
  @State upTotal: number = 0;
  @State downTotal: number = 0;
  @State proxyUp: number = 0;
  @State proxyDown: number = 0;
  @State logUpdatedAt: string = '';
  @State memMB: number = 0;
  @State kernelPssMB: number = 0;
  @State heapMB: number = 0;
  @State goroutines: number = 0;
  @State sysTotalMB: number = 0;
  @State sysUsedMB: number = 0;
  @State sysFreeMB: number = 0;
  @State sysAvailMB: number = 0;
  @State sysCachedMB: number = 0;
  @State swapTotalMB: number = 0;
  @State swapFreeMB: number = 0;
  @State appRssMB: number = 0;
  @State appPssMB: number = 0;
  @State memUpdatedAt: string = '';
  @State memTopProcs: MemProc[] = [];
  @State memTopLoading: boolean = false;
  @State memTotalKb: number = 0;
  @State memFreeKb: number = 0;
  @State memAvailKb: number = 0;
  @State memCachedKb: number = 0;
  @State memSwapTotalKb: number = 0;
  @State memSwapFreeKb: number = 0;
  @State selfPssKb: number = 0;
  @State showTraffic: boolean = false;
  @State trafficMode: number = 1;
  @State trafficRows: TrafficRow[] = [];
  @State memScanned: number = 0;
  @State memReadable: number = 0;
  @State showMemDetail: boolean = false;
  @State subPage: string = '';
  @State crashText: string = '';
  @State crashLoading: boolean = false;
  @State memLimit: boolean = false;
  @State powerReport: boolean = false;
  @State qUrl: string = 'https://www.gstatic.com/generate_204';
  @State qSerial: boolean = true;
  @State qHttp3: boolean = false;
  @State qMax: number = 30;
  @State qResult: string = '';
  @State qRunning: boolean = false;
  /** 网络质量测试世代号：取消后立刻重开时，旧一轮的 warm-up/探针/收尾不得影响新一轮 */
  private qRunSeq: number = 0;
  @State stunServer: string = 'stun.voipgate.com:3478';
  @State stunText: string = '';
  @State stunRunning: boolean = false;

  // ---------------- WARP 一键出站 ----------------
  @State showWarp: boolean = false;
  @State warpBusy: boolean = false;
  @State warpStage: string = '';
  @State warpError: string = '';
  @State warpName: string = 'WARP MASQUE';
  /** 注册结果；undefined 表示还没生成 */
  @State warpReady: boolean = false;
  @State warpResults: WarpEndpoint[] = [];
  @State warpSelected: string = '';
  /** 界面上只读展示的字段 */
  @State warpPrivateKeyMasked: string = '';
  @State warpPeerKey: string = '';
  @State warpReservedText: string = '';
  @State warpAddressText: string = '';
  @State warpScanned: number = 0;
  private warpPolling: boolean = false;
  /** 本次 WARP 操作开始时间，用于超时兜底 */
  private warpStartedAt: number = 0;
  /** 延迟启动链的 timer；取消/关闭/页面销毁时必须清，否则取消后仍会拉起 VPN */
  private warpDeferTimer: number = -1;
  private warpPollTimer: number = -1;
  private trafficRequest: number = 0;
  /** 轮询连续失败计数：异常/空结果不能无限重排，连续 5 次按失败收尾 */
  private warpPollFails: number = 0;
  /** 自检 25 秒定时器的句柄；取消/关闭/页面销毁时必须清，否则取消后仍会拉起 VPN */
  private warpTunnelTimer: number = -1;
  /** 自检世代号：调度时递增，回调里只认最新一代 */
  private warpTunnelGen: number = 0;
  /** 注册结果本体，只给逻辑用，不参与渲染 */
  /** MASQUE 一键启动时用的配置名 */
  private warpMasqueName: string = 'WARP MASQUE';
  /** 自检结果：区分"内核在跑"和"真的能上网"（晚高峰 UDP 限速时后者为 false） */
  @State warpTunnelOk: boolean = true;
  @State notifications: boolean = true;
  @State notifySpeed: boolean = true;
  @State deprecatedWarn: boolean = false;
  @State allowBypass: boolean = true;
  @State localProxyOnly: boolean = false;
  @State cacheText: string = '—';
  @State dataText: string = '—';
  @State logSizeText: string = '—';
  @State appVersion: string = '';
  // 内核版本首选项从持久化缓存读取（扩展/本机内核启动时写入），避免仅为了显示版本就在 UI 进程加载内核库
  @State coreVersion: string = '';
  @State updateSource: string = '应用市场';
  @State updateChannel: string = 'Beta';
  @State ghToken: string = '';
  @State autoCheckUpdate: boolean = false;
  @State autoRedirect: boolean = false;
  @State perAppProxy: boolean = false;
  @State hideVpn: boolean = false;
  @State renameIfaces: boolean = false;
  @State privilegeText: string = '';
  @State keepAliveText: string = '';
  @State remoteServers: RemoteServer[] = [];
  @State showRemoteDialog: boolean = false;
  @State remoteNameDraft: string = '';
  @State remoteAddrDraft: string = '';
  @State remoteTokenDraft: string = '';
  @State showTokenDialog: boolean = false;
  @State tokenDraft: string = '';
  @State conns: ConnDetail[] = [];
  @State inboundCount: number = 0;
  @State outboundCount: number = 0;
  @State upHistory: number[] = [];
  @State downHistory: number[] = [];
  @State logText: string = '服务未启动';
  @State apiBase: string = 'http://127.0.0.1:9090';
  @State groups: ProxyEntry[] = [];
  @State nodes: ProxyEntry[] = [];
  @State testingDelay: boolean = false;
  @State testingNode: string = '';
  @State nodeSelectMode: boolean = false;
  @State selectedNodes: string[] = [];
  @State pickerGroup: string = '';
  @State pickerItems: string[] = [];
  @State showPicker: boolean = false;
  @State showGroups: boolean = false;
  @State pickedGroup: string = '';
  @State groupHistory: string[] = [];
  @State showNodeDetail: boolean = false;
  @State detailNode: string = '';
  @State detailServer: string = '';
  @State detailTls: string = '';
  @State detailTransport: string = '';
  @State detailExtra: string = '';
  @State detailFields: NodeDetailField[] = [];
  @State connList: ConnDetail[] = [];
  @State showConns: boolean = false;
  @State showConnDetail: boolean = false;
  @State connUpdatedAt: string = '';
  @State tunUpTotal: number = 0;
  @State tunDownTotal: number = 0;
  @State connDetail: ConnDetail = {
    id: '', host: '', chain: '', upload: 0, download: 0, network: '', type: '',
    sourceIP: '', sourcePort: '', destIP: '', destPort: '', rule: '', rulePayload: '',
    start: '', processPath: ''
  };
  @State showEditor: boolean = false;
  @State editorText: string = '';
  /** 编辑页的 JSON 实时校验结果（'' 表示合法） */
  @State editorError: string = '';
  @State showConfigPanel: boolean = false;
  @State showOvpnDialog: boolean = false;
  @State ovpnUrl: string = '';
  @State ovpnUser: string = '';
  @State ovpnPass: string = '';
  @State ovpnBusy: boolean = false;
  @State ovpnError: string = '';
  @State vpnOn: boolean = false;
  @State serviceMsg: string = '未启用';
  @State logLevel: number = 0;
  @State logLines: string[] = [];
  @State logTotal: number = 0;
  @State logAllLevelCount: number = 0;
  @State logErrorCount: number = 0;
  @State logWarnCount: number = 0;
  @State logFollow: boolean = true;
  @State logHideProbe: boolean = true;
  @State logDetail: string = '';
  @State showDir: boolean = false;
  @State showFactory: boolean = false;
  @State showChat: boolean = false;
  @State chatTheme: string = 'system';
  private chatThemeSyncPending: boolean = false;
  private twoKernelTested: boolean = false;
  @StorageLink('tailscaleLocalBadge') tailscaleLocalBadge: string = '';
  @StorageLink('tailscaleRemoteBadge') tailscaleRemoteBadge: string = '';
  /** 系统内存压力事件（EntryAbility.onMemoryLevel 写入 "<时间戳>.<级别>"），用于释放可重建缓存 */
  @StorageLink('tailscaleMemPressure') @Watch('handleMemPressure') tailscaleMemPressure: string = '';
  @State activeKernel: string = 'ref1nd';
  private layoutReady: boolean = false;
  private chatCtrl: webview.WebviewController = new webview.WebviewController();
  private chatReady: boolean = false;
  private chatGate: PollGate = new PollGate();
  private renderGate: PollGate = new PollGate();
  @State dirPath: string = '';
  @State dirItems: DirItem[] = [];
  @State fileView: string = '';
  @State fileViewRel: string = '';
  private logOriginals: string[] = [];
  private lastLogReadAt: number = 0;
  private lastLogSize: number = -1;
  private lastIfaceCallAt: number = 0;
  private ctxDirCache: string = '';
  private filesRootCache: string = '';
  @State logPaused: boolean = false;
  @State logQuery: string = '';
  @State searchActive: boolean = false;
  @State showLogMenu: boolean = false;
  @State showLogLevel: boolean = false;
  @State showKernelLevel: boolean = false;
  @State kernelLogLevel: string = 'info';

  private api: ClashApi = new ClashApi('http://127.0.0.1:9090');
  /** 本机代理当前实际使用的本地入站端口（质量测试/自检走这个端口，不再假定 7890） */
  private localProxyPort: number = 7890;
  private nodeServers: NodeServer[] = [];
  private timerId: number = -1;
  /** 网络变化监听（connection.createNetConnection）：VPN 扩展被系统回收时系统会切默认网络，用它秒级感知掉线 */
  private netConn: connection.NetConnection | null = null;
  private netCheckTimer: number = -1;
  private netCheckTimer2: number = -1;
  private lastUp: number = 0;
  private lastSampleMs: number = 0;
  private tickCount: number = 0;
  private lastDown: number = 0;
  private statsInFlight: boolean = false;
  private groupsInFlight: boolean = false;
  private apiFailCount: number = 0;
  private nextStatsAt: number = 0;
  private logScroller: Scroller = new Scroller();
  private logSource: LogDataSource = new LogDataSource();
  private allLogLines: string[] = [];
  private lastLogRaw: string = '';
  private vpnFailNotified: boolean = false;
  // VPN 扩展心跳/看门狗
  private vpnStartedAt: number = 0;
  /** 启动/停止会话号：异步回调回来时发现会话已变，就不再回写状态 */
  private vpnSession: number = 0;
  private kernelSession: number = 0;
  private vpnLostCount: number = 0;
  private vpnRestartCount: number = 0;
  private vpnRestartAt: number = 0;
  private vpnRestarting: boolean = false;
  private resumePending: boolean = false;
  /**
   * 连续重连达到上限后的冷却截止时间（第 32 轮，第 34 轮缩短）。
   * 旧实现到上限直接把 vpnOn 置 false「已暂停自动重连」：后台 tick 不再判活，
   * 真机实测后台连续启动多个应用时 :vpn 扩展 2 分钟被 LowMemoryKill 4 次，
   * 前 3 次都自动拉起了，第 4 次撞上限后 VPN 就一直关着（切回 App 也不恢复）。
   * 现在改为冷却期退避；第 34 轮把 60s→120s→300s 缩短为 15s→30s→60s：
   * 风暴测试里 :vpn 重启后几秒就被系统再次回收，旧步进很快升到 300s，
   * UI 进程常常在冷却到期前先被 LowMemoryKill，VPN 就永久停住（只能切换 App 才拉起）。
   * 缩短后即使连续被杀，VPN 最长也只停 60s，UI 存活窗口内来得及探测重连。
   */
  private vpnCooldownUntil: number = 0;
  private vpnCooldownStep: number = 0;
  /**
   * 第 33 轮补充修复：一次性「探测重连」标记。
   * 冷却到期（或用户切回前台清掉冷却）后的那一次重试是探测性的：冷却/用户回前台本身就是节流，
   * 这一次不再被 10 分钟持久化预算拦住；用掉即清，避免陈旧标记让后续故障绕过预算门禁。
   */
  private vpnProbePending: boolean = false;
  /** 自动重连 / 自动恢复的延迟定时器句柄；页面销毁时必须清，否则会在无 UI 上下文再拉起 VPN */
  private vpnRestartTimer: number = -1;
  private vpnResumeTimer: number = -1;
  private uiBg: boolean = false;
  private lastDownloadRate: number = 0;
  // 系统网卡流量（与状态栏右上角的速率同源）
  private ifaceName: string = '';
  private ifaceRefreshAt: number = 0;
  private ifaceSeq: number = 0;
  private lastIfaceRx: number = -1;
  private lastIfaceTx: number = -1;
  private lastIfaceMs: number = 0;
  private ifaceBaseRx: number = -1;
  private ifaceBaseTx: number = -1;
  private ifaceHistMs: number[] = [];
  private ifaceHistRx: number[] = [];
  private ifaceHistTx: number[] = [];
  private ifaceInFlight: boolean = false;
  private memAsyncInFlight: boolean = false;
  private nextMemAt: number = 0;
  private ifaceStatsReady: boolean = false;
  private lastProxyUp: number = -1;
  private lastProxyDown: number = -1;
  private lastProxyMs: number = 0;
  /** 页面已销毁：所有 await 回来的异步流程都不能再写 @State */
  private disposed: boolean = false;
  /**
   * 切到订阅配置之前的 activeConfig。真机实测：删掉当前「使用中」的订阅后，
   * refreshConfigs 会把 activeConfig 回退成列表第一项（WARP MASQUE），而不是用户之前用的配置。
   * 记下切换前的值，删除当前订阅时回退到它。
   */
  private activeBeforeSub: string = '';
  /** 上一次看到的扩展会话号：变化说明扩展重启过（自愈或重建），用于刷新提示与预算 */
  private lastExtSession: number = 0;
  /** 上一次看到的扩展自愈计数：用于在界面提示「已自动恢复 N 次」 */
  private lastSelfHeals: number = 0;
  /** 扩展自愈累计（跨扩展进程保留在内存里，仅用于展示） */
  private selfHealSeen: number = 0;
  /** 后台巡检节拍：每 60 次 tick（约 30 秒）落一次自愈链路日志 */
  private bgWatchSeq: number = 0;
  /** 后台恢复节拍（第 32 轮）：vpnOn=false 但用户仍期望 VPN 时每 30 次 tick（约 15 秒）尝试一次恢复 */
  private bgRecoverSeq: number = 0;
  /** 看门狗当前是否已注册（避免每次前后台切换都 stopWork+startWork） */
  private watchdogOn: boolean = false;
  /** 已看到但尚未确认（尚未回到 RUNNING）的自愈增量：等真正确认成功再计入与清预算 */
  private pendingHealDelta: number = 0;
  /** 本轮会话是否已做过「稳定 2 分钟后清一次 ui 预算」，避免每 tick 写盘 */
  private uiBudgetResetDone: boolean = false;
  /**
   * 「VPN 启动进行中」专用标志。
   * 不能用通用的 starting：本地内核模式（startLocalKernel）也会把 starting 置 true，
   * 而本地模式不该走 stopVpn（那会调 stopVpnExtensionAbility 并写 desired=false）。
   */
  private vpnStarting: boolean = false;
  private localHealAt: number = 0;

  /**
   * 启动响应式断点监听。
   *
   * 之前整个工程没有 aboutToAppear（初始化靠 @State 默认值 + 定时器轮询），
   * 这里补上是为了拿窗口尺寸 —— 断点必须在首帧前确定，否则大屏上会先按
   * 手机布局渲染一帧再跳变。
   *
   * 先用屏幕宽度给个初值（不依赖窗口），再用 BreakpointWatcher 精化：
   * 窗口宽度和屏幕宽度在分屏/自由窗口下不一样，以窗口为准。
   */
  aboutToAppear(): void {
    try {
      // 启动时回收超过一天的原子写遗留临时/备份文件，避免异常退出累积垃圾文件
      cleanupStaleTempFiles(this.ctxDir());
      const initialWidth: number = screenWidthVp();
      this.windowWidthVp = initialWidth;
      this.bpSize = breakpointOf(initialWidth);
      this.bpWatcher = new BreakpointWatcher(getContext(this), (bp: BpSize, widthVp: number): void => {
        if (this.disposed) {
          return;
        }
        this.bpSize = bp;
        this.windowWidthVp = widthVp;
      });
      // start() 是 async：失败只会在内部降级为 SM，不影响主流程
      this.bpWatcher.start();
    } catch (e) {
      this.logWatchdog('aboutToAppear failed: ' + (e as Error).message);
    }
  }

  aboutToDisappear(): void {
    // 先置销毁标记，再清定时器：即使有回调正在排队，也不会继续更新已销毁页面的状态
    this.disposed = true;
    this.vpnSession++;
    // 解绑窗口尺寸监听，否则窗口销毁后仍会回调到已销毁页面
    if (this.bpWatcher !== undefined) {
      this.bpWatcher.stop();
      this.bpWatcher = undefined;
    }
    this.unwatchNetChanges();
    // 自检代数 +1，让已经排队但还没执行的 25 秒回调作废
    this.warpTunnelGen++;
    if (this.warpPollTimer >= 0) {
      clearTimeout(this.warpPollTimer);
      this.warpPollTimer = -1;
    }
    this.stopUiPolls();
    // WARP 轮询是自调度 setTimeout 链，只清 timerId 不会停下它：
    // 页面销毁后仍会每 400ms 调 sbWarpPoll 并改写已销毁页面的状态
    this.stopWarpPoll();
    if (this.warpDeferTimer >= 0) {
      clearTimeout(this.warpDeferTimer);
      this.warpDeferTimer = -1;
    }
    // 25 秒自检定时器同样必须清：否则页面销毁后仍会写已销毁页面的状态
    clearTimeout(this.warpTunnelTimer);
    this.warpTunnelTimer = -1;
    if (this.vpnRestartTimer >= 0) {
      clearTimeout(this.vpnRestartTimer);
      this.vpnRestartTimer = -1;
    }
    if (this.vpnResumeTimer >= 0) {
      clearTimeout(this.vpnResumeTimer);
      this.vpnResumeTimer = -1;
    }
    this.vpnRestarting = false;
    this.resumePending = false;
    this.closeChatResources();
  }

  private stopUiPolls(): void {
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
    if (this.netCheckTimer >= 0) {
      clearTimeout(this.netCheckTimer);
      this.netCheckTimer = -1;
    }
    if (this.netCheckTimer2 >= 0) {
      clearTimeout(this.netCheckTimer2);
      this.netCheckTimer2 = -1;
    }
    this.renderGate.pause();
  }

  private resumeUiPolls(): void {
    if (this.disposed || this.timerId >= 0) {
      return;
    }
    this.renderGate.resume();
    this.timerId = setInterval(() => {
      if (this.disposed) {
        return;
      }
      // 不能再用缓存的 this.uiBg 当门禁：后台期间读到 true 后，回前台时没有别处复位它，
      // 轮询会被永久卡死。是否后台交给 tick() 每次从 ui-bg 标记重新判断。
      // renderGate 暂停 = 页面已隐藏（onPageHide）：此时只在「VPN 开着」或「用户仍期望 VPN 开着」时调用 tick()，
      // 由 tick() 的后台分支做心跳判活 / 低频恢复（见 tick 内的 !renderGate.active 分支），不做任何界面刷新。
      // 第 32 轮：判据从 `this.vpnOn` 扩成 vpnDesiredOrOn() —— 后台重启落空或冷却期间 vpnOn 可能是 false，
      // 旧门禁会让 500ms 定时器空转、不再进 tick()，后台看护从此断掉（直到切回 App）。
      try {
        if (this.renderGate.active || this.vpnDesiredOrOn()) {
          this.tick();
        }
      } catch (e) {
        this.logWatchdog('ui tick failed: ' + (e as Error).message);
        try {
          if (this.vpnOn) {
            this.syncVpnState();
          } else if (this.vpnDesiredOrOn()) {
            this.restoreVpnState();
          }
        } catch (e2) {
          // ignore
        }
      }
    }, 500);
  }

  /** 后台 tick 门禁：VPN 开着 / 正在启动 / 用户仍期望 VPN 开着（vpn-desired.json=true）三者任一成立 */
  private vpnDesiredOrOn(): boolean {
    if (this.vpnOn || this.vpnStarting || this.starting) {
      return true;
    }
    if (this.localProxyOnly && this.running) {
      return true;
    }
    try {
      return isVpnDesired(this.filesRoot());
    } catch (e) {
      return false;
    }
  }

  onPageShow(): void {
    // onPageHide 不再清主定时器：resumeUiPolls 会因 timerId >= 0 早退，
    // 所以必须先把渲染门恢复，否则回到前台后一直停在后台分支、界面不刷新。
    this.renderGate.resume();
    this.resumeUiPolls();
    try {
      try {
        setUiBackground(this.filesRoot(), false);
      } catch (e) {
        // 标记清理失败不能阻断页面显示与 VPN 恢复
      }
      this.onPageShowVpnKick();
      if (this.subPage === 'keepalive') {
        this.loadKeepAliveStatus();
      }
    } catch (e) {
      this.logWatchdog('onPageShow failed: ' + (e as Error).message);
    }
  }

  /**
   * 回到前台时把 VPN 恢复链路踢一下（第 32 轮）：
   *   - 正在冷却（后台连续被系统回收扩展后的退避）：立刻结束冷却，下一拍 tick 立即重试；
   *   - vpnOn=false 但用户仍期望 VPN 开着（旧版放弃重连后残留 / 后台重启落空）：立刻走 restoreVpnState。
   * 旧实现 onPageShow 只恢复渲染门，这个态下即使切回 App 也不会自动拉起，只能手动点「启动」。
   */
  private onPageShowVpnKick(): void {
    if (this.disposed || this.factoryBusy || this.localProxyOnly) {
      return;
    }
    if (this.vpnCooldownUntil > 0) {
      this.vpnCooldownUntil = 0;
      this.vpnLostCount = 0;
      // 第 33 轮补充修复：切回前台这次重试是探测性的，不受 10 分钟预算阻拦
      this.vpnProbePending = true;
      this.logWatchdog('page show: clear restart cooldown, retry vpn now');
      // vpnOn=true：下一拍 tick → syncVpnState → handleVpnLost 用探测标记重试；
      // vpnOn=false（恢复路径的冷却）：前台 tick 不会再自动调 restoreVpnState，这里直接走一次恢复。
      if (!this.vpnOn && !this.running && !this.starting && !this.resumePending && isVpnDesired(this.filesRoot())) {
        this.restoreVpnState();
      }
      return;
    }
    if (!this.vpnOn && !this.running && !this.starting && !this.resumePending && isVpnDesired(this.filesRoot())) {
      this.logWatchdog('page show: vpn desired but off, restore vpn');
      this.restoreVpnState();
    }
  }

  /**
   * 页面隐藏：切到桌面 / 切到别的 App 进入后台时系统会回调 onPageHide。
   *
   * 旧实现走 stopUiPolls()（清 500ms 主定时器 + 渲染门暂停），于是「后台期间」tick() 里的
   * 后台看门狗分支永远执行不到：界面进程明明还活着（长时任务保活、onMemoryLevel 还能回调），
   * 却没人再读 vpn-state.json —— VPN 扩展被系统 LowMemoryKill 后只能等用户切回 App，
   * 由 onPageShow → resumeUiPolls 重新拉起（真机实测：11:07~11:30 进程存活、扩展两次被杀，
   * 全程无一次心跳判活；watchdog.log 自 12-18 起再无 bg watch alive）。
   *
   * 现在只暂停渲染门：主定时器保留，回调按 renderGate 状态分流 ——
   * 前台走完整 tick()，后台只走 tick() 的后台分支（纯文件读判活 + 每 30 秒一条 bg watch alive）。
   */
  private enterPageHidden(): void {
    if (this.netCheckTimer >= 0) {
      clearTimeout(this.netCheckTimer);
      this.netCheckTimer = -1;
    }
    if (this.netCheckTimer2 >= 0) {
      clearTimeout(this.netCheckTimer2);
      this.netCheckTimer2 = -1;
    }
    this.renderGate.pause();
    // 进入后台后尽快（≤30 秒）落第一条 bg watch alive，事后可确认后台看门狗真的在跑
    this.bgWatchSeq = 0;
    this.bgRecoverSeq = 0;
    this.logWatchdog('page hidden: bg watchdog armed (timerAlive=' + (this.timerId >= 0) +
      ', vpnOn=' + this.vpnOn + ')');
  }

  onPageHide(): void {
    this.enterPageHidden();
  }

  /**
   * 返回键适配：按「最上层窗口先关」的顺序逐层退出。
   * 旧实现没有该回调，系统会直接弹掉唯一的页面，表现就是按返回键直接退出应用。
   * 返回 true = 本次返回已被页面消费；返回 false = 交回系统处理（根页签时正常退出）。
   */
  onBackPress(): boolean {
    // 弹层按 build() 里的叠放顺序倒序关闭，保证关的是用户看到的最上层
    if (this.pendingDelete !== '') {
      this.pendingDelete = '';
      return true;
    }
    if (this.showWarp) {
      this.closeWarp();
      return true;
    }
    if (this.showConfigList) {
      this.showConfigList = false;
      return true;
    }
    if (this.showSubDialog) {
      this.showSubDialog = false;
      return true;
    }
    if (this.showCreateDialog) {
      this.showCreateDialog = false;
      return true;
    }
    if (this.showQuality) {
      this.showQuality = false;
      return true;
    }
    if (this.showNodeDetail) {
      this.showNodeDetail = false;
      return true;
    }
    if (this.showGroups) {
      if (this.pickedGroup !== '') {
        this.backToGroupParent();
        return true;
      }
      this.showGroups = false;
      return true;
    }
    if (this.showKernelLevel) {
      this.showKernelLevel = false;
      return true;
    }
    if (this.showLogLevel) {
      this.showLogLevel = false;
      return true;
    }
    if (this.showLogMenu) {
      this.showLogMenu = false;
      return true;
    }
    if (this.logDetail.length > 0) {
      this.logDetail = '';
      return true;
    }
    if (this.fileView.length > 0) {
      this.fileView = '';
      this.fileViewRel = '';
      return true;
    }
    if (this.showDir) {
      this.showDir = false;
      return true;
    }
    if (this.showFactory) {
      this.showFactory = false;
      return true;
    }
    if (this.showChat) {
      this.showChat = false;
      return true;
    }
    if (this.showDashSettings) {
      this.showDashSettings = false;
      return true;
    }
    // 与 build() 的叠放顺序对应：OvpnDialog 在 ConfigMenu 之上、DashSettings 之下。
    // 旧实现漏了这一层：.ovpn 导入对话框打开时按返回键不会关它，
    // 反而继续往下命中「非首页页签→回首页 / 退出应用」，弹层留在屏幕上但页面已被切走。
    if (this.showOvpnDialog) {
      this.showOvpnDialog = false;
      return true;
    }
    if (this.showConfigPanel) {
      this.showConfigPanel = false;
      return true;
    }
    if (this.showRemoteDialog) {
      this.showRemoteDialog = false;
      return true;
    }
    if (this.showTokenDialog) {
      this.showTokenDialog = false;
      return true;
    }
    if (this.subPage !== '') {
      this.subPage = '';
      return true;
    }
    if (this.showMemDetail) {
      this.showMemDetail = false;
      return true;
    }
    if (this.showConnDetail) {
      this.showConnDetail = false;
      return true;
    }
    if (this.showTraffic) {
      this.showTraffic = false;
      return true;
    }
    if (this.showConns) {
      this.showConns = false;
      return true;
    }
    if (this.showEditor) {
      this.showEditor = false;
      return true;
    }
    if (this.showPicker) {
      this.showPicker = false;
      return true;
    }
    // 日志页的搜索框：先退搜索，不直接退页签
    if (this.searchActive) {
      this.searchActive = false;
      this.logQuery = '';
      this.rebuildLogLines();
      return true;
    }
    // 非首页页签：回到首页，而不是退出应用
    if (this.tab !== 0) {
      this.tab = 0;
      return true;
    }
    // 首页且无任何浮层：交回系统，正常退出
    return false;
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      // 大屏（lg）上把内容限制在 840vp 并居中：
      // 平板/折叠屏展开后若继续 100% 拉满，卡片会被拉得极宽、文字行过长难读，
      // 这正是「没有响应式适配」最典型的症状。
      // sm/md 不限制（手机与折叠屏展开后宽度都在可读范围内）。
      Row() {
        Column() {
          if (this.tab === 0) {
            this.Dashboard()
          } else if (this.tab === 1) {
            this.LogsPage()
          } else if (this.tab === 2) {
            this.ToolsPage()
          } else {
            this.SettingsPage()
          }

          if (this.running || this.vpnOn || this.starting) {
            this.StatusBar()
          }

          this.TabBar()
        }
        .width('100%')
        // 用有限大值而非 Infinity：constraintSize 传 Infinity 在部分版本会算出 NaN
        .constraintSize({ maxWidth: this.bpSize === BpSize.LG ? 840 : 10000 })
        .height('100%')
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .backgroundColor(BG)

      if (!this.running && !this.vpnOn && !this.starting && this.tab === 0) {
        Button() {
          Image($r('app.media.ic_play')).width(26).height(26)
        }
        .width(64)
        .height(64)
        .borderRadius(21)
        .linearGradient({
          angle: 150,
          colors: [[$r('app.color.fab_top'), 0.0], [$r('app.color.fab_bottom'), 1.0]]
        })
        .shadow({ radius: 18, color: $r('app.color.fab_shadow'), offsetX: 0, offsetY: 6 })
        .stateStyles({
          pressed: {
            .opacity(0.85)
          }
        })
        .margin({ right: 20, bottom: 100 })
        .onClick(() => {
          this.startKernel();
        })
      }

      if (this.showPicker) {
        this.Picker()
      }
      if (this.showEditor) {
        this.Editor()
      }
      if (this.showConns) {
        this.Conns()
      }
      if (this.showTraffic) {
        this.TrafficPanel()
      }
      if (this.showConnDetail) {
        this.ConnDetailPanel()
      }
      if (this.showMemDetail) {
        this.MemoryDetail()
      }
      if (this.subPage !== '') {
        this.SubPage()
      }
      if (this.showTokenDialog) {
        this.TokenDialog()
      }
      if (this.showRemoteDialog) {
        this.RemoteDialog()
      }
      if (this.showConfigPanel) {
        this.ConfigMenu()
      }
      if (this.showOvpnDialog) {
        this.OvpnDialog()
      }
      if (this.showDashSettings) {
        this.DashSettings()
      }
      if (this.showChat) {
        this.ChatDemo()
      }
      if (this.showFactory) {
        this.FactoryConfirm()
      }
      if (this.showDir) {
        this.DirBrowser()
      }
      if (this.fileView.length > 0) {
        this.FileViewer()
      }
      if (this.logDetail.length > 0) {
        this.LogDetailPanel()
      }
      if (this.showLogMenu) {
        this.LogMenu()
      }
      if (this.showLogLevel) {
        this.LogLevelPanel()
      }
      if (this.showKernelLevel) {
        this.KernelLevelPanel()
      }
      if (this.showGroups) {
        this.GroupPanel()
      }
      if (this.showNodeDetail) {
        this.NodeDetailPanel()
      }
      if (this.showQuality) {
        this.Quality()
      }
      if (this.showCreateDialog) {
        this.CreateConfig()
      }
      if (this.showSubDialog) {
        this.SubDialog()
      }
      if (this.showConfigList) {
        this.ConfigList()
      }
      if (this.showWarp) {
        this.WarpDialog()
      }
      if (this.pendingDelete !== '') {
        this.DeleteConfirm()
      }
    }
    .width('100%')
    .height('100%')
    .onAppear(() => {
      // 页面重新可见时恢复可写状态（onAppear 可能多次触发）
      this.disposed = false;
      try {
        try {
          this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
        } catch (e) {
          // 旧版本 SDK 没有该接口时忽略
        }
        // 持久化设置里的服务模式决定 refreshState 是否需要探测本机内核，
        // 必须在 refreshState 之前加载（旧顺序在其后，refreshState 无法区分 VPN/本机代理）。
        this.loadUiSettings();
        this.refreshState();
        this.restoreVpnState();
        this.startupTrim();
        this.refreshConfigs();
        // 配置卡片要显示「本地 / 远程 + 更新时间」：确保订阅账本已加载
        this.subs = loadSubscriptions(this.ctxDir());
        // 先恢复持久化的 activeConfig，再读节点/仪表数据：
        // 旧顺序先 loadNodeServers（此时 activeConfig 还是默认 config.json）再 loadUiSettings，
        // 冷启动后服务页「节点延迟」会拿错配置文件，直到打开连接面板才重新加载。
        this.loadNodeServers();
        this.loadDash();
        this.kernelLogLevel = getKernelLogLevel(this.ctxDir());
        this.loadLog();
      } catch (e) {
        this.logWatchdog('onAppear init failed: ' + (e as Error).message);
      }
      // 监听系统网络变化：VPN 扩展被系统回收后默认网络会切走，用来秒级发现掉线并重启
      this.watchNetChanges();
      this.restoreLocalProxyState();
      if (this.timerId >= 0) {
        clearInterval(this.timerId);
        this.timerId = -1;
      }
      this.resumeUiPolls();
    })
  }

  @Builder
  Icon(img: Resource, size: number, opacity: number) {
    Image(img)
      .width(size)
      .height(size)
      .objectFit(ImageFit.Contain)
      .opacity(opacity)
  }

  // ---------------- 配置卡片（sing-box 官方 Profiles 风格：名称 / 类型 / 更新时间 / 编辑·刷新·分享） ----------------
  @Builder
  ConfigCard() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        this.Icon($r('app.media.ic_config_a'), 17, 1)
        Text('配置')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(TEXT)
        Blank()
        Text('＋')
          .fontSize(22)
          .fontColor(TEXT)
          .width(36)
          .height(36)
          .textAlign(TextAlign.Center)
          .borderRadius(12)
          .backgroundColor(CARD_BTN)
          .onClick(() => {
            this.createConfig();
          })
      }
      .width('100%')

      this.Hairline()

      if (this.configs.length === 0) {
        Text('无配置')
          .fontSize(14)
          .fontColor(TEXT_DIM)
          .width('100%')
          .height(60)
          .textAlign(TextAlign.Center)
      } else {
        Column({ space: 14 }) {
          Row({ space: 12 }) {
            Column() {
              this.Icon($r('app.media.ic_config_a'), 22, 1)
            }
            .width(46)
            .height(46)
            .borderRadius(14)
            .backgroundColor($r('app.color.accent_soft'))
            .justifyContent(FlexAlign.Center)

            Column({ space: 5 }) {
              Row({ space: 6 }) {
                Text(this.activeConfig.replace('.json', ''))
                  .fontSize(19)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(TEXT)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                if (this.configIsRemote(this.activeConfig)) {
                  Text('远程')
                    .fontSize(10)
                    .fontColor(ACCENT)
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .backgroundColor($r('app.color.accent_soft'))
                    .borderRadius(8)
                } else {
                  Text('本地')
                    .fontSize(10)
                    .fontColor(TEXT_DIM)
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .backgroundColor(CARD_BTN)
                    .borderRadius(8)
                }
                Image($r('app.media.ic_chevron')).width(12).height(12).opacity(0.35)
              }
              .width('100%')

              Text(this.configMeta(this.activeConfig))
                .fontSize(12)
                .fontColor(TEXT_DIM)
                .width('100%')
                .maxLines(1)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .onClick(() => {
            this.openConfigList();
          })

          Row({ space: 8 }) {
            Row({ space: 6 }) {
              this.Icon($r('app.media.ic_edit'), 16, 0.9)
              Text('编辑').fontSize(13).fontColor(TEXT)
            }
            .layoutWeight(1)
            .height(40)
            .justifyContent(FlexAlign.Center)
            .borderRadius(12)
            .backgroundColor(CARD_BTN)
            .onClick(() => {
              // 卡片显示的是 activeConfig，编辑的也必须是它；
              // editingFile 只在列表/导入/新建时更新，切换配置后可能还是旧值
              this.editingFile = this.activeConfig;
              this.openEditor();
            })

            if (this.configIsRemote(this.activeConfig)) {
              Row({ space: 6 }) {
                this.Icon($r('app.media.ic_swap'), 16, 0.9)
                Text('刷新').fontSize(13).fontColor(TEXT)
              }
              .layoutWeight(1)
              .height(40)
              .justifyContent(FlexAlign.Center)
              .borderRadius(12)
              .backgroundColor(CARD_BTN)
              .onClick(() => {
                this.refreshConfigByName(this.activeConfig);
              })
            }

            Row({ space: 6 }) {
              this.Icon($r('app.media.ic_share'), 16, 0.9)
              Text('分享').fontSize(13).fontColor(TEXT)
            }
            .layoutWeight(1)
            .height(40)
            .justifyContent(FlexAlign.Center)
            .borderRadius(12)
            .backgroundColor(CARD_BTN)
            .onClick(() => {
              this.shareConfig();
            })
          }
          .width('100%')
        }
        .width('100%')
      }
    }
    .padding(16)
    .backgroundColor(CARD)
    .borderRadius(20)
  }

  // ---------------- 仪表 ----------------
  @Builder
  Dashboard() {
    Column() {
      Row() {
        Text('仪表')
          .fontSize(30)
          .fontWeight(FontWeight.Bold)
          .fontColor(TEXT)
        Blank()
        Text('⋮')
          .fontSize(24)
          .fontColor(TEXT_DIM)
          .padding(8)
          .onClick(() => {
            this.showDashSettings = true;
          })
      }
      .width('100%')
      .padding({ left: 24, right: 24, top: 18, bottom: 12 })

      Scroll() {
        Column({ space: 14 }) {
          if (!this.running && !this.vpnOn) {
            this.ConfigCard()
          }
          if (this.running || this.vpnOn) {
            if (this.showUpload || this.showDownload) {
              Row({ space: 12 }) {
          if (this.showUpload) {
            this.StatCard('上传', true)
          }
          if (this.showDownload) {
            this.StatCard('下载', false)
          }
              }
              .width('100%')
            }

            if (this.showDebug || this.showConn) {
              Row({ space: 12 }) {
                if (this.showDebug) {
                  Column({ space: 12 }) {
                    Row({ space: 8 }) {
                      this.Icon($r('app.media.ic_debug_a'), 17, 1)
                      Text('调试').fontSize(15).fontColor(TEXT)
                    }
                    this.KvRow('内存')
                    this.KvRow('堆')
                    this.KvRow('协程')
                    Text(this.sysSummary())
                      .fontSize(10)
                      .fontColor(TEXT_DIM)
                  }
                  .layoutWeight(1)
                  .padding(16)
                  .backgroundColor(CARD)
                  .borderRadius(20)
                  .alignItems(HorizontalAlign.Start)
                  .onClick(() => {
                    this.showMemDetail = true;
                  })
                }
                if (this.showConn) {
                  Column({ space: 12 }) {
                    Row({ space: 8 }) {
                      this.Icon($r('app.media.ic_link_a'), 17, 1)
                      Text('连接').fontSize(15).fontColor(TEXT)
                    }
                    this.KvRow('入站')
                    this.KvRow('出站')
                    this.KvRow('隧道')
                    this.KvRow('内核')
                  }
                  .layoutWeight(1)
                  .padding(16)
                  .backgroundColor(CARD)
                  .borderRadius(20)
                  .alignItems(HorizontalAlign.Start)
                  .onClick(() => {
                    this.openConns();
                  })
                }
              }
              .width('100%')
            }

            if (this.showMode) {
              this.ModeCard()
            }

            this.ConfigCard()
          }
          Blank().height(140)
        }
        .padding({ left: 20, right: 20 })
      }
      .layoutWeight(1)
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  StatCard(title: string, isUp: boolean) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        this.Icon(isUp ? $r('app.media.ic_upload_a') : $r('app.media.ic_download_a'), 16, 1)
        Text(title).fontSize(15).fontColor(TEXT)
        Blank()
        Text('系统').fontSize(10).fontColor(TEXT_DIM)
      }
      .width('100%')

      Text(this.formatSpeed(isUp ? this.upSpeed : this.downSpeed))
        .fontSize(23)
        .fontWeight(FontWeight.Medium)
        .fontColor(TEXT)
        .width('100%')
      Text(this.formatSize(isUp ? this.upTotal : this.downTotal))
        .fontSize(12)
        .fontColor(TEXT_DIM)
        .width('100%')

      Row({ space: 1 }) {
        ForEach(isUp ? this.upHistory : this.downHistory, (v: number, i: number) => {
          Column()
            .layoutWeight(1)
            .height(this.barHeight(v))
            .borderRadius(1)
            .backgroundColor(ACCENT)
        }, (v: number, i: number) => i + '_' + v)
      }
      .width('100%')
      .height(40)
      .alignItems(VerticalAlign.Bottom)
      .clip(true)
      .margin({ top: 8 })
    }
    .layoutWeight(1)
    .padding(16)
    .backgroundColor(CARD)
    .borderRadius(20)
    .alignItems(HorizontalAlign.Start)
    .onClick(() => {
      this.openTraffic(isUp);
    })
  }

  @Builder
  KvRow(k: string) {
    Row() {
      Text(k).fontSize(14).fontColor(TEXT_DIM)
      Blank()
      Text(this.kvValue(k)).fontSize(14).fontColor(TEXT)
    }
    .width('100%')
  }

  /** 值在 @Builder 内部现算，才能跟着 @State 刷新（传值参数不会触发重绘） */
  private kvValue(k: string): string {
    if (k === '内存') {
      const total: number = this.totalRssMB();
      return total > 0 ? total + ' MB' : '—';
    }
    if (k === '堆') {
      return this.heapMB > 0 ? this.heapMB + ' MB' : '—';
    }
    if (k === '协程') {
      return this.goroutineText();
    }
    if (k === '入站') {
      return this.inboundCount + '';
    }
    if (k === '隧道') {
      return this.vpnOn ? '1' : '0';
    }
    if (k === '内核') {
      return '↑' + this.shortSpeed(this.proxyUp) + ' ↓' + this.shortSpeed(this.proxyDown);
    }
    return this.outboundCount + '';
  }

  /** 卡片里用的紧凑速率：1.2K / 340B / 4.5M */
  private shortSpeed(v: number): string {
    if (v < 1024) {
      return Math.round(v) + 'B';
    }
    if (v < 1048576) {
      return (v / 1024).toFixed(v < 10240 ? 1 : 0) + 'K';
    }
    return (v / 1048576).toFixed(1) + 'M';
  }

  @Builder
  ModeItem(label: string, value: string) {
    Row({ space: 4 }) {
      if (this.mode === value) {
        Text('✓').fontSize(13).fontColor(TEXT)
      }
      Text(label)
        .fontSize(14)
        .fontColor(this.mode === value ? TEXT : TEXT_DIM)
    }
    .layoutWeight(1)
    .height(40)
    .justifyContent(FlexAlign.Center)
    .borderRadius(12)
    .backgroundColor(this.mode === value ? $r('app.color.switch_off') : Color.Transparent)
    .onClick(() => {
      this.setMode(value);
    })
  }

  // ---------------- 日志 ----------------
  @Builder
  LogsPage() {
    Column() {
      Row({ space: 6 }) {
        Text('日志')
          .fontSize(30)
          .fontWeight(FontWeight.Bold)
          .fontColor(TEXT)
        Blank()

        Text(this.logPaused ? '继续刷新' : '暂停刷新')
          .fontSize(12)
          .fontColor(TEXT)
          .height(32)
          .padding({ left: 10, right: 10 })
          .borderRadius(11)
          .backgroundColor(CARD_BTN)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.toggleLogPause();
          })

        Row() {
          this.Icon($r('app.media.ic_search'), 16, 0.9)
        }
        .width(34)
        .height(32)
        .justifyContent(FlexAlign.Center)
        .borderRadius(11)
        .backgroundColor(this.searchActive ? $r('app.color.accent_soft') : CARD_BTN)
        .onClick(() => {
          this.searchActive = !this.searchActive;
          if (!this.searchActive) {
            this.logQuery = '';
            this.rebuildLogLines();
          }
        })

        Text('⋮')
          .fontSize(22)
          .fontColor(TEXT)
          .width(32)
          .height(32)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.showLogMenu = true;
          })
      }
      .width('100%')
      .padding({ left: 24, right: 20, top: 18, bottom: 10 })

      if (this.searchActive) {
        Column() {
          Row({ space: 8 }) {
            this.Icon($r('app.media.ic_search'), 15, 0.5)
            TextInput({ text: this.logQuery, placeholder: '搜索日志内容' })
              .layoutWeight(1)
              .height(40)
              .fontSize(13)
              .fontColor(TEXT)
              .placeholderColor(TEXT_DIM)
              .caretColor(ACCENT)
              .backgroundColor(Color.Transparent)
              .onChange((v: string) => {
                this.logQuery = v;
                this.rebuildLogLines();
              })
            if (this.logQuery.length > 0) {
              Text('×')
                .fontSize(18)
                .fontColor(TEXT_DIM)
                .padding({ left: 4, right: 4 })
                .onClick(() => {
                  this.logQuery = '';
                  this.rebuildLogLines();
                })
            }
          }
          .width('100%')
          .height(44)
          .padding({ left: 12, right: 12 })
          .backgroundColor(CARD_INNER)
          .borderRadius(12)
        }
        .width('100%')
        .padding({ left: 20, right: 20, bottom: 8 })
      }

      Row() {
        Text(this.logTotal > 0 ? (this.logLines.length + ' / ' + this.logTotal + ' 行') : '暂无日志')
          .fontSize(11)
          .fontColor(TEXT_DIM)
        if (this.logLevel > 0) {
          Text(this.logLevelLabel())
            .fontSize(11)
            .fontColor(ACCENT)
            .margin({ left: 8 })
        }
        if (this.logPaused) {
          Text('已暂停')
            .fontSize(11)
            .fontColor(TEXT_DIM)
            .margin({ left: 8 })
        } else {
          Text('●')
            .fontSize(7)
            .fontColor($r('app.color.delay_good'))
            .margin({ left: 8 })
          Text('更新 ' + (this.logUpdatedAt.length > 0 ? this.logUpdatedAt : '—'))
            .fontSize(11)
            .fontColor(TEXT_DIM)
            .margin({ left: 4 })
        }
        Blank()
        Text(this.logHideProbe ? '隐藏测速' : '显示测速')
          .fontSize(11)
          .fontColor(this.logHideProbe ? ACCENT : TEXT_DIM)
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .onClick(() => {
            this.logHideProbe = !this.logHideProbe;
            this.rebuildLogLines();
          })
        Text(this.logFollow ? '↓ 跟随' : '不跟随')
          .fontSize(11)
          .fontColor(this.logFollow ? ACCENT : TEXT_DIM)
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .onClick(() => {
            this.logFollow = !this.logFollow;
            if (this.logFollow) {
              this.scrollLogToEnd();
            }
          })
      }
      .width('100%')
      .padding({ left: 24, right: 24, bottom: 6 })

      Row({ space: 8 }) {
        this.LogSummaryChip('全部', 0)
        this.LogSummaryChip('警告及以上', 3)
        this.LogSummaryChip('错误', 4)
      }
      .width('100%')
      .padding({ left: 22, right: 22, bottom: 8 })

      if (this.logLines.length === 0) {
        Column({ space: 10 }) {
          this.Icon($r('app.media.ic_logs'), 34, 0.25)
          Text(this.logTotal === 0
            ? ((this.running || this.vpnOn) ? '已启动，等待连接事件…' : '服务未启动，暂无日志')
            : '没有匹配的日志')
            .fontSize(13)
            .fontColor(TEXT_DIM)
          if ((this.running || this.vpnOn) && this.logTotal === 0) {
            Text('日志只记录连接 / DNS 事件，同一条连接持续传输不会重复刷行')
              .fontSize(11)
              .fontColor(TEXT_DIM)
              .textAlign(TextAlign.Center)
              .padding({ left: 40, right: 40 })
          }
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List({ scroller: this.logScroller, space: 1 }) {
          LazyForEach(this.logSource, (line: string, idx: number) => {
            ListItem() {
              Text(line)
                .fontSize(11)
                .lineHeight(15)
                .fontColor(this.logColor(line))
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
                .padding({ left: 20, right: 20 })
                .onClick(() => {
                  this.logDetail = idx < this.logOriginals.length ? this.logOriginals[idx] : line;
                })
            }
          }, (line: string, idx: number) => idx + '|' + line)
        }
        .layoutWeight(1)
        .padding({ bottom: 40 })
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  LogSummaryChip(label: string, level: number) {
    Row({ space: 5 }) {
      Text(label)
        .fontSize(11)
        .fontColor(this.logSummaryColor(level))
      Text(this.logSummaryCount(level).toString())
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.logSummaryColor(level))
    }
    .height(28)
    .padding({ left: 9, right: 9 })
    .borderRadius(9)
    .backgroundColor(this.logLevel === level ? $r('app.color.accent_soft') : CARD_BTN)
    .onClick(() => {
      this.logLevel = (this.logLevel === level && level !== 0) ? 0 : level;
      this.rebuildLogLines();
      if (this.logFollow && !this.logPaused) {
        this.scrollLogToEnd();
      }
    })
  }

  private openDir(rel: string): void {
    if (rel.startsWith('..') && (rel.length === 2 || rel[2] === '/' || rel[2] === '\\')) {
      this.dirPath = '';
      this.openDir('');
      return;
    }
    const base: string = this.ctxDir();
    const full: string = rel.length > 0 ? (base + '/' + rel) : base;
    const items: DirItem[] = [];
    try {
      const names: string[] = fs.listFileSync(full);
      for (let i = 0; i < names.length; i++) {
        const it = new DirItem();
        it.name = names[i];
        try {
          const st = fs.statSync(full + '/' + names[i]);
          it.isDir = st.isDirectory();
          it.size = st.size;
        } catch (e) {
          it.isDir = false;
        }
        items.push(it);
      }
    } catch (e) {
      toast('无法读取目录');
    }
    items.sort((a: DirItem, b: DirItem) => {
      if (a.isDir !== b.isDir) {
        return a.isDir ? -1 : 1;
      }
      return a.name.localeCompare(b.name);
    });
    this.dirPath = rel;
    this.dirItems = items;
    this.showDir = true;
  }

  private openFile(rel: string, size: number): void {
    const full: string = this.ctxDir() + '/' + rel;
    try {
      const st = fs.statSync(full);
      const cap: number = 128 * 1024;
      const len: number = st.size > cap ? cap : st.size;
      const file = fs.openSync(full, fs.OpenMode.READ_ONLY);
      try {
        const buf: ArrayBuffer = new ArrayBuffer(len);
        const read: number = fs.readSync(file.fd, buf, { offset: 0, length: len });
        // 短读时缓冲区尾部是 0：只解码真正读到的字节，避免内容后面拖一串 \u0000
        let text: string = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf, 0, read));
        if (len === 0) {
          // fileView.length > 0 是面板的显示条件；空文件不置占位字符的话，点了没有任何反应
          text = '（空文件）';
        }
        if (st.size > cap) {
          text += '\n\n…（只显示前 128 KB，共 ' + this.fmtSize(st.size) + '）';
        } else if (read < st.size) {
          text += '\n\n…（仅读取 ' + this.fmtSize(read) + '，共 ' + this.fmtSize(st.size) + '）';
        }
        this.fileView = text;
        this.fileViewRel = rel;
      } finally {
        fs.closeSync(file);
      }
    } catch (e) {
      toast('无法读取文件');
    }
  }

  private decodeLogText(buf: ArrayBuffer, count: number, droppedPrefix: boolean): string {
    try {
      return utf8LogTail(buf, count, droppedPrefix);
    } catch (_e) {
      // The UI decoder is tolerant for legacy invalid bytes; still align to LF.
      const data: Uint8Array = new Uint8Array(buf, 0, count);
      let cut: number = 0;
      while (cut < data.length && data[cut] >= 0x80 && cut < 8) { cut++; }
      while (cut < data.length && data[cut] !== 0x0a) { cut++; }
      if (cut < data.length) { cut++; }
      return util.TextDecoder.create('utf-8').decodeToString(data.subarray(cut));
    }
  }

  /** 自愈链路日志：watchdog.log（看门狗/界面）与 vpn-selfheal.log（扩展自愈）合并展示 */
  private openSelfHealLog(): void {
    // 这些文件统一位于 filesDir 根目录（与 vpn-desired.json / ui-bg 同级），
    // 不是内核子目录（ctxDir）。写和读必须用同一个根，否则界面上永远看不到记录。
    const dir: string = this.filesRoot();
    const parts: string[] = [];
    const files: string[] = ['watchdog.log', 'vpn-selfheal.log'];
    for (let i = 0; i < files.length; i++) {
      const full: string = dir + '/' + files[i];
      try {
        const st = fs.statSync(full);
        const cap: number = 96 * 1024;
        const len: number = st.size > cap ? cap : st.size;
        const start: number = st.size > cap ? st.size - cap : 0;
        const file = fs.openSync(full, fs.OpenMode.READ_ONLY);
        try {
          const buf: ArrayBuffer = new ArrayBuffer(len);
          const read: number = fs.readSync(file.fd, buf, { offset: start, length: len });
          let text: string = this.decodeLogText(buf, read, start > 0);
          if (start > 0) {
            // 只保留从整行开始的部分，避免开头半行
            const nl: number = text.indexOf('\n');
            if (nl >= 0) {
              text = text.substring(nl + 1);
            }
          }
          parts.push('===== ' + files[i] + ' =====\n' + text);
        } finally {
          fs.closeSync(file);
        }
      } catch (e) {
        // 该文件不存在：跳过
      }
    }
    if (parts.length === 0) {
      this.fileView = '（暂无自愈记录）\n\n开启 VPN 后，若内核或扩展出现异常被自动恢复，' +
        '这里会记录：谁在什么时候因为什么原因重新拉起了 VPN。';
    } else {
      this.fileView = parts.join('\n\n');
    }
    this.fileViewRel = '自愈记录';
  }

  private fmtSize(n: number): string {
    if (n >= 1024 * 1024) {
      return (n / 1024 / 1024).toFixed(1) + ' MB';
    }
    if (n >= 1024) {
      return (n / 1024).toFixed(1) + ' KB';
    }
    return n + ' B';
  }

  @Builder
  DirBrowser() {
    Column() {
      Column({ space: 10 }) {
        Row() {
          Text('工作目录').fontSize(17).fontColor(TEXT)
          Blank()
          Text('关闭').fontSize(13).fontColor(TEXT_DIM).onClick(() => {
            this.showDir = false;
          })
        }
        .width('100%')

        Text('/' + this.dirPath + '    ' + this.dirItems.length + ' 项')
          .fontSize(11)
          .fontColor(TEXT_DIM)
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        List({ space: 1 }) {
          if (this.dirPath.length > 0) {
            ListItem() {
              Text('.. 返回上级').fontSize(14).fontColor(ACCENT)
                .width('100%')
                .padding({ left: 4, right: 4, top: 10, bottom: 10 })
                .onClick(() => {
                  const parts: string[] = this.dirPath.split('/');
                  parts.pop();
                  this.openDir(parts.join('/'));
                })
            }
          }
          ForEach(this.dirItems, (it: DirItem) => {
            ListItem() {
              Row({ space: 8 }) {
                Text(it.isDir ? '📁' : '📄').fontSize(13)
                Text(it.name)
                  .fontSize(13)
                  .fontColor(TEXT)
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                if (!it.isDir) {
                  Text(this.fmtSize(it.size)).fontSize(11).fontColor(TEXT_DIM)
                }
              }
              .width('100%')
              .padding({ left: 4, right: 4, top: 10, bottom: 10 })
              .onClick(() => {
                const rel: string = this.dirPath.length > 0 ? (this.dirPath + '/' + it.name) : it.name;
                if (it.isDir) {
                  this.openDir(rel);
                } else if (it.name.endsWith('.zip')) {
                  this.exportFile(rel);
                } else {
                  this.openFile(rel, it.size);
                }
              })
            }
          }, (it: DirItem) => this.dirPath + '/' + it.name)
        }
        .width('100%')
        .constraintSize({ maxHeight: 520 })
        .scrollBar(BarState.Off)
      }
      .width('92%')
      .padding(16)
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }

  @Builder
  FileViewer() {
    Column() {
      Column({ space: 12 }) {
        Row() {
          Text(this.fileViewRel === '自愈记录' ? '自愈记录' : '文件内容').fontSize(17).fontColor(TEXT)
          Blank()
          // 自愈记录是多个日志的合并视图（fileViewRel='自愈记录'），没有对应文件可导出，隐藏导出入口
          if (this.fileViewRel !== '自愈记录') {
            Text('导出').fontSize(13).fontColor(ACCENT)
              .padding({ right: 14 })
              .onClick(() => {
                this.exportFile(this.fileViewRel);
              })
          }
          Text('关闭').fontSize(13).fontColor(TEXT_DIM).onClick(() => {
            this.fileView = '';
            this.fileViewRel = '';
          })
        }
        .width('100%')

        Scroll() {
          Text(this.fileView)
            .fontSize(11)
            .lineHeight(16)
            .fontColor(TEXT)
            .width('100%')
            .copyOption(CopyOptions.LocalDevice)
        }
        .width('100%')
        .constraintSize({ maxHeight: 460 })
        .scrollBar(BarState.Off)
      }
      .width('92%')
      .padding(16)
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }
  @Builder
  LogDetailPanel() {
    Column() {
      Column({ space: 12 }) {
        Row() {
          Text('日志详情').fontSize(17).fontColor(TEXT)
          Blank()
          Text('关闭').fontSize(13).fontColor(TEXT_DIM).onClick(() => {
            this.logDetail = '';
          })
        }
        .width('100%')

        Scroll() {
          Text(this.logDetail)
            .fontSize(12)
            .lineHeight(18)
            .fontColor(TEXT)
            .width('100%')
            .copyOption(CopyOptions.LocalDevice)
        }
        .width('100%')
        .constraintSize({ maxHeight: 360 })
        .scrollBar(BarState.Off)

        Button('关闭')
          .width('100%')
          .height(44)
          .backgroundColor(CARD_BTN)
          .fontColor(TEXT)
          .onClick(() => {
            this.logDetail = '';
          })
      }
      .width('92%')
      .padding(16)
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }
  @Builder
  LogMenu() {
    Column() {
      Column({ space: 0 }) {
        Text('日志')
          .fontSize(17)
          .fontColor(TEXT)
          .padding({ top: 18, bottom: 14 })

        Row({ space: 14 }) {
          this.Icon($r('app.media.ic_filter_a'), 19, 1)
          Text('显示级别').fontSize(16).fontColor(TEXT)
          Blank()
          Text(this.logLevelLabel()).fontSize(13).fontColor(TEXT_DIM)
          this.Icon($r('app.media.ic_chevron'), 14, 0.35)
        }
        .width('100%')
        .height(56)
        .padding({ left: 16, right: 16 })
        .borderRadius(14)
        .backgroundColor(CARD_INNER)
        .onClick(() => {
          this.showLogMenu = false;
          this.showLogLevel = true;
        })

        Row({ space: 14 }) {
          this.Icon($r('app.media.ic_code_a'), 19, 1)
          Text('内核级别').fontSize(16).fontColor(TEXT)
          Blank()
          Text(this.kernelLogLevel).fontSize(13).fontColor(TEXT_DIM)
          this.Icon($r('app.media.ic_chevron'), 14, 0.35)
        }
        .width('100%')
        .height(56)
        .padding({ left: 16, right: 16 })
        .borderRadius(14)
        .backgroundColor(CARD_INNER)
        .margin({ top: 8 })
        .onClick(() => {
          this.showLogMenu = false;
          this.showKernelLevel = true;
        })

        Row({ space: 14 }) {
          this.Icon($r('app.media.ic_download_a'), 19, 1)
          Text('保存').fontSize(16).fontColor(TEXT)
          Blank()
          // 保存导出的是完整原文 allLogLines，不是当前筛选后的可见行；
          // 旧实现显示 logLines.length（隐藏测速/搜索/级别筛选后的行数），与保存结果和 toast 行数对不上。
          Text(this.allLogLines.length + ' 行').fontSize(13).fontColor(TEXT_DIM)
        }
        .width('100%')
        .height(56)
        .padding({ left: 16, right: 16 })
        .borderRadius(14)
        .backgroundColor(CARD_INNER)
        .margin({ top: 8 })
        .onClick(() => {
          this.showLogMenu = false;
          this.saveLog();
        })

        // 自愈记录：VPN 被自动拉起 / 内核被自动重启时，谁做的、为什么做，都记在 watchdog.log
        Row({ space: 14 }) {
          this.Icon($r('app.media.ic_shield_a'), 19, 1)
          Text('自愈记录').fontSize(16).fontColor(TEXT)
          Blank()
          Text(this.selfHealSeen > 0 ? ('已自愈 ' + this.selfHealSeen + ' 次') : '')
            .fontSize(13)
            .fontColor(TEXT_DIM)
          this.Icon($r('app.media.ic_chevron'), 14, 0.35)
        }
        .width('100%')
        .height(56)
        .padding({ left: 16, right: 16 })
        .borderRadius(14)
        .backgroundColor(CARD_INNER)
        .margin({ top: 8 })
        .onClick(() => {
          this.showLogMenu = false;
          this.openSelfHealLog();
        })

        Row({ space: 14 }) {
          this.Icon($r('app.media.ic_trash_a'), 19, 1)
          Text('删除').fontSize(16).fontColor($r('app.color.danger'))
          Blank()
        }
        .width('100%')
        .height(56)
        .padding({ left: 16, right: 16 })
        .borderRadius(14)
        .backgroundColor(CARD_INNER)
        .margin({ top: 8 })
        .onClick(() => {
          this.showLogMenu = false;
          this.deleteLogs();
        })

        Button('取消')
          .width('100%')
          .height(46)
          .margin({ top: 14 })
          .backgroundColor(CARD_BTN)
          .fontColor(TEXT)
          .onClick(() => {
            this.showLogMenu = false;
          })
      }
      .width('92%')
      .padding({ left: 16, right: 16, bottom: 16 })
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }

  @Builder
  LogLevelPanel() {
    Column() {
      Column({ space: 8 }) {
        Row() {
          Text('显示级别').fontSize(17).fontColor(TEXT)
          Blank()
          Text('关闭').fontSize(14).fontColor(TEXT_DIM).onClick(() => {
            this.showLogLevel = false;
          })
        }
        .width('100%')
        .padding({ bottom: 4 })

        Text('只过滤界面显示，不改内核写入级别；内核级别在 ⋮ → 内核级别 里设置')
          .fontSize(11)
          .fontColor(TEXT_DIM)
          .width('100%')

        ForEach(this.logLevelOptions(), (label: string, idx: number) => {
          Row() {
            Text(label).fontSize(15).fontColor(TEXT)
            Blank()
            if (this.logLevel === idx) {
              Text('✓').fontSize(15).fontColor(ACCENT)
            }
          }
          .width('100%')
          .height(48)
          .padding({ left: 14, right: 14 })
          .borderRadius(12)
          .backgroundColor(this.logLevel === idx ? $r('app.color.selected_bg') : CARD_INNER)
          .onClick(() => {
            this.logLevel = idx;
            this.showLogLevel = false;
            this.rebuildLogLines();
          })
        }, (label: string, idx: number) => idx + label)

        Button('取消')
          .width('100%')
          .height(44)
          .margin({ top: 8 })
          .backgroundColor(CARD_BTN)
          .fontColor(TEXT)
          .onClick(() => {
            this.showLogLevel = false;
          })
      }
      .width('92%')
      .padding(16)
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }

  @Builder
  KernelLevelPanel() {
    Column() {
      Column({ space: 8 }) {
        Row() {
          Text('内核级别').fontSize(17).fontColor(TEXT)
          Blank()
          Text('关闭').fontSize(14).fontColor(TEXT_DIM).onClick(() => {
            this.showKernelLevel = false;
          })
        }
        .width('100%')
        .padding({ bottom: 4 })

        Text('写入内核日志的级别（更改后需重启服务生效）。trace/debug 会明显增大日志文件')
          .fontSize(11)
          .fontColor(TEXT_DIM)
          .width('100%')

        ForEach(this.kernelLevelValues(), (level: string, idx: number) => {
          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text(this.kernelLevelName(level)).fontSize(15).fontColor(TEXT)
              Text(level).fontSize(11).fontColor(TEXT_DIM)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            if (this.kernelLogLevel === level) {
              Text('✓').fontSize(15).fontColor(ACCENT)
            }
          }
          .width('100%')
          .height(54)
          .padding({ left: 14, right: 14 })
          .borderRadius(12)
          .backgroundColor(this.kernelLogLevel === level ? $r('app.color.selected_bg') : CARD_INNER)
          .onClick(() => {
            this.applyKernelLevel(level);
          })
        }, (level: string, idx: number) => level)

        Button('取消')
          .width('100%')
          .height(44)
          .margin({ top: 8 })
          .backgroundColor(CARD_BTN)
          .fontColor(TEXT)
          .onClick(() => {
            this.showKernelLevel = false;
          })
      }
      .width('92%')
      .padding(16)
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }

  private kernelLevelValues(): string[] {
    return ['trace', 'debug', 'info', 'warn', 'error'];
  }

  private kernelLevelName(level: string): string {
    if (level === 'trace') {
      return '详细';
    }
    if (level === 'debug') {
      return '调试';
    }
    if (level === 'info') {
      return '信息';
    }
    if (level === 'warn') {
      return '警告';
    }
    return '错误';
  }

  private applyKernelLevel(level: string): void {
    this.kernelLogLevel = level;
    this.showKernelLevel = false;
    try {
      setKernelLogLevel(this.ctxDir(), level);
    } catch (e) {
      toast('保存失败：' + (e as Error).message);
      return;
    }
    if (this.running || this.vpnOn) {
      toast('已保存，重启服务后生效');
    } else {
      toast('已保存，下次启动生效');
    }
  }

  // ---------------- 工具 ----------------
  @Builder
  ToolsPage() {
    Scroll() {
      Column({ space: 16 }) {
        Row() {
          Text('工具')
            .fontSize(30)
            .fontWeight(FontWeight.Bold)
            .fontColor(TEXT)
        }
        .width('100%')
        .padding({ top: 18, bottom: 4 })

        TailscaleTools({ directory: this.ctxDir(), running: this.running || this.vpnOn })

        Text('网络').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column() {
          this.ToolRowAction($r('app.media.ic_signal_a'), '网络质量', 1, '测试延迟、抖动、下载速度与 HTTP/3 能力')
          this.Hairline()
          this.ToolRowAction($r('app.media.ic_swap_a'), 'STUN 测试', 5, '探测公网出口地址与 NAT 映射行为')
          this.Hairline()
          this.WarpToolRow()
        }
        .backgroundColor(CARD)
        .borderRadius(20)

        Text('调试').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column() {
          this.ToolRowAction($r('app.media.ic_warning_a'), '崩溃报告', 2, '查看最近 20 条 JS / C++ 崩溃记录', '可用')
          this.Hairline()
          this.ToolRowAction($r('app.media.ic_memory_a'), '内存不足报告', 3, '当前版本尚未接入低内存报告采集', '暂未接入')
          this.Hairline()
          this.ToolRowAction($r('app.media.ic_memory_a'), '内存详情', 6, '实时查看系统、内核与应用内存占用', '实时')
          this.Hairline()
          this.ToolRowAction($r('app.media.ic_bolt_a'), '电源报告', 4, '当前版本仅保存电源报告偏好，不生成报告', '暂未接入')
        }
        .backgroundColor(CARD)
        .borderRadius(20)

        Blank().height(24)
      }
      .width('100%')
      .padding({ left: 20, right: 20 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  /**
   * 工具栏上的 WARP 状态行：一眼看出当前跑的是哪种传输、是否在运行。
   * 注意提示文字里的 @State 必须在 UI 表达式里直接读取（不能经 warpToolHint() 方法传参）：
   * 旧写法把 this.warpToolHint() 的结果当参数传给 ToolRowAction，ArkUI 编译期收集不到
   * 方法内部的 running/vpnOn/starting 依赖，在工具页内启动或停止服务后提示不会实时刷新，
   * 要切走再切回来才变。本机代理模式运行态只体现在 localProxyOnly && running，旧逻辑同样漏判。
   */
  @Builder
  WarpToolRow() {
    Row({ space: 14 }) {
      this.Icon($r('app.media.ic_bolt_a'), 19, 1)
      Column({ space: 3 }) {
        Text('WARP 一键出站').fontSize(16).fontColor(TEXT)
        Text('Cloudflare WARP / MASQUE 出站与连通性').fontSize(11).fontColor(TEXT_DIM).maxLines(1)
        if (this.activeConfig.indexOf('MASQUE') >= 0 || this.activeConfig.indexOf('WARP') >= 0) {
          if (this.vpnOn || (this.localProxyOnly && this.running)) {
            Text(this.activeConfig.indexOf('MASQUE') >= 0
              ? (this.warpTunnelOk ? 'MASQUE 443 运行中' : '未连通（可能 UDP 限速）')
              : 'WireGuard 运行中')
              .fontSize(10)
              .fontColor(this.warpTunnelOk ? $r('app.color.delay_good') : $r('app.color.log_warn'))
          } else if (this.starting) {
            Text(this.activeConfig.indexOf('MASQUE') >= 0 ? 'MASQUE 443 启动中' : 'WireGuard 启动中')
              .fontSize(10).fontColor(TEXT_DIM)
          } else {
            Text(this.activeConfig.indexOf('MASQUE') >= 0 ? 'MASQUE 443 已停止' : 'WireGuard 已停止')
              .fontSize(10).fontColor(TEXT_DIM)
          }
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Blank()
      this.Icon($r('app.media.ic_chevron'), 15, 0.35)
    }
    .width('100%')
    .constraintSize({ minHeight: 70 })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .onClick(() => {
      this.openWarp();
    })
  }

  @Builder
  ToolRowAction(img: Resource, label: string, action: number, desc: string = '', hint: string = '') {
    Row({ space: 14 }) {
      this.Icon(img, 19, 1)
      Column({ space: 3 }) {
        Row({ space: 8 }) {
          Text(label).fontSize(16).fontColor(TEXT)
          if (hint.length > 0) {
            Text(hint)
              .fontSize(9)
              .fontColor(hint === '可用' || hint === '实时' ? ACCENT : TEXT_DIM)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(6)
              .backgroundColor(hint === '可用' || hint === '实时'
                ? $r('app.color.accent_soft') : CARD_BTN)
          }
        }
        if (desc.length > 0) {
          Text(desc)
            .fontSize(11)
            .fontColor(TEXT_DIM)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Blank()
      this.Icon($r('app.media.ic_chevron'), 15, 0.35)
    }
    .width('100%')
    .constraintSize({ minHeight: 68 })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .onClick(() => {
      if (action === 1) {
        this.openSubPage('quality');
      } else if (action === 2) {
        this.openSubPage('crash');
      } else if (action === 3) {
        this.openSubPage('mem');
      } else if (action === 4) {
        this.openSubPage('power');
      } else if (action === 5) {
        this.openSubPage('stun');
      } else if (action === 6) {
        this.openSubPage('memtop');
      } else if (action === 7) {
        this.openWarp();
      }
    })
  }

  @Builder
  Hairline() {
    // 旧写法 width('100%') + margin(left:49) 会让总宽超出父容器 49，
    // 分隔线向右溢出卡片并在圆角外露出半截，看起来就是“白线歪了”。
    // 改为外层定宽 100%，用 padding 缩进，内层宽度只占剩余空间。
    Row() {
      Row()
        .width('100%')
        .height(0.5)
        .backgroundColor(HAIRLINE)
    }
    .width('100%')
    .padding({ left: 49 })
  }

  // ---------------- 设置 ----------------
  @Builder
  SettingsPage() {
    Scroll() {
      Column({ space: 16 }) {
        Row() {
          Text('设置')
            .fontSize(30)
            .fontWeight(FontWeight.Bold)
            .fontColor(TEXT)
        }
        .width('100%')
        .padding({ top: 18, bottom: 4 })

        Column() {
          this.SettingRow($r('app.media.ic_info_a'), '应用', 2, '版本、缓存、通知与更新偏好')
          this.Hairline()
          this.SettingRow($r('app.media.ic_settings_a'), '核心', 3, '内核切换、核心版本与工作目录')
          this.Hairline()
          this.SettingRow($r('app.media.ic_server_a'), '服务', 4, '服务模式、VPN 状态、节点延迟与绕过选项')
          this.Hairline()
          this.SettingRow($r('app.media.ic_bolt_a'), '保活与电池优化', 8, '长时任务、看门狗与系统后台/电池设置')
          this.Hairline()
          this.SettingRow($r('app.media.ic_filter_a'), '配置覆盖', 5, '自动重定向与分应用代理（当前仅保存偏好）')
          this.Hairline()
          this.SettingRow($r('app.media.ic_broadcast_a'), '远程控制', 6, '保存远程 Clash API 记录（控制协议尚未接入）')
          this.Hairline()
          this.SettingRow($r('app.media.ic_shield_a'), '特权增强', 7, 'VPN 检测；HarmonyOS 无 ROOT / LSPosed 增强')
        }
        .backgroundColor(CARD)
        .borderRadius(20)

        Text('关于').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column() {
          this.LinkRow($r('app.media.ic_doc_a'), '文档', 'https://sing-box.sagernet.org/zh/', 'sing-box 官方中文文档')
          this.Hairline()
          this.LinkRow($r('app.media.ic_code_a'), '源代码', 'https://github.com/SagerNet/sing-box', 'GitHub 开源仓库')
          this.Hairline()
          this.LinkRow($r('app.media.ic_heart_a'), '赞助', 'https://sing-box.sagernet.org/zh/sponsors/', '支持上游项目开发')
        }
        .backgroundColor(CARD)
        .borderRadius(20)

        Blank().height(24)
      }
      .width('100%')
      .padding({ left: 20, right: 20 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  @Builder
  SettingRow(img: Resource, label: string, action: number, desc: string = '') {
    Row({ space: 14 }) {
      this.Icon(img, 19, 1)
      Column({ space: 3 }) {
        Row({ space: 8 }) {
          Text(label).fontSize(16).fontColor(TEXT)
          Blank()
          if (action === 2 && this.appVersion.length > 0) {
            Text('v' + this.appVersion).fontSize(10).fontColor(TEXT_DIM)
          } else if (action === 3) {
            Text((this.activeKernel === KERNEL_OFFICIAL ? '官方' : 'reF1nd') +
              (this.coreVersion.length > 0 ? ' ' + this.coreVersion : ''))
              .fontSize(10)
              .fontColor(ACCENT)
              .maxLines(1)
          } else if (action === 4) {
            Text(this.serviceSummaryText())
              .fontSize(10)
              .fontColor(this.serviceSummaryColor())
          } else if (action === 5) {
            Text('仅偏好').fontSize(10).fontColor(TEXT_DIM)
          } else if (action === 6) {
            Text(this.remoteServers.length > 0 ? this.remoteServers.length + ' 个记录' : '未接入')
              .fontSize(10)
              .fontColor(TEXT_DIM)
          } else if (action === 7) {
            Text('部分可用').fontSize(10).fontColor(TEXT_DIM)
          } else if (action === 8) {
            Text('存活优先').fontSize(10).fontColor(ACCENT)
          }
        }
        .width('100%')
        if (desc.length > 0) {
          Text(desc)
            .fontSize(11)
            .fontColor(TEXT_DIM)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      this.Icon($r('app.media.ic_chevron'), 15, 0.35)
    }
    .width('100%')
    .constraintSize({ minHeight: 68 })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .onClick(() => {
      if (action === 2) {
        this.openSubPage('app');
      } else if (action === 3) {
        this.openSubPage('core');
      } else if (action === 4) {
        this.openSubPage('service');
      } else if (action === 5) {
        this.openSubPage('override');
      } else if (action === 6) {
        this.openSubPage('remote');
      } else if (action === 7) {
        this.openSubPage('privilege');
      } else if (action === 8) {
        this.openSubPage('keepalive');
      }
    })
  }

  @Builder
  LinkRow(img: Resource, label: string, url: string, desc: string = '') {
    Row({ space: 14 }) {
      this.Icon(img, 19, 1)
      Column({ space: 3 }) {
        Text(label).fontSize(16).fontColor(TEXT).width('100%')
        if (desc.length > 0) {
          Text(desc).fontSize(11).fontColor(TEXT_DIM).width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text('↗').fontSize(15).fontColor(TEXT_DIM)
    }
    .width('100%')
    .constraintSize({ minHeight: desc.length > 0 ? 64 : 56 })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .onClick(() => {
      this.openUrl(url);
    })
  }

  private openUrl(url: string): void {
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const want: Want = {
        action: 'ohos.want.action.viewData',
        entities: ['entity.system.browsable'],
        uri: url
      };
      ctx.startAbility(want).catch((e: BusinessError) => {
        toast('无法打开浏览器：' + e.message);
      });
    } catch (e) {
      toast('无法打开浏览器');
    }
  }

  // ---------------- 底部 ----------------
  @Builder
  StatusBar() {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(this.statusText)
          .fontSize(15)
          .fontColor(this.statusText === '启动失败' ? $r('app.color.danger') : TEXT)
        if (this.running) {
          Text('节点 ' + this.delayLabel(this.currentNodeDelay()))
            .fontSize(10)
            .fontColor(this.delayColor(this.currentNodeDelay()))
        }
      }
      .alignItems(HorizontalAlign.Start)

      Blank()

      Row({ space: 5 }) {
        this.Icon($r('app.media.ic_link_a'), 17, 1)
        Text(this.badgeText(this.inboundCount + (this.vpnOn ? 1 : 0)))
          .fontSize(13)
          .fontColor(TEXT)
      }
      .height(42)
      .padding({ left: 12, right: 12 })
      .justifyContent(FlexAlign.Center)
      .borderRadius(13)
      .backgroundColor(CARD_INNER)
      .onClick(() => {
        this.openConns();
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT })

      Row({ space: 5 }) {
        this.Icon($r('app.media.ic_swap_a'), 17, 1)
        Text(this.badgeText(this.groups.length))
          .fontSize(13)
          .fontColor(TEXT)
      }
      .height(42)
      .padding({ left: 12, right: 12 })
      .justifyContent(FlexAlign.Center)
      .borderRadius(13)
      .backgroundColor(CARD_INNER)
      .onClick(() => {
        this.pickedGroup = '';
        this.groupHistory = [];
        this.showNodeDetail = false;
        this.showGroups = true;
        this.loadGroups();
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT })

      Row() {
        this.Icon($r('app.media.ic_stop'), 16, 1)
      }
      .width(42)
      .height(42)
      .justifyContent(FlexAlign.Center)
      .borderRadius(13)
      .backgroundColor($r('app.color.danger'))
      .onClick(() => {
        this.stopKernel();
      })
      .clickEffect({ level: ClickEffectLevel.MIDDLE })
    }
    .width('100%')
    .height(62)
    .padding({ left: 18, right: 18 })
    .backgroundColor($r('app.color.bar_bg'))
  }
  @Builder
  TabBar() {
    Row() {
      this.TabItem($r('app.media.ic_dashboard'), '仪表', 0)
      this.TabItem($r('app.media.ic_logs'), '日志', 1)
      this.TabItem($r('app.media.ic_tools'), '工具', 2)
      this.TabItem($r('app.media.ic_settings'), '设置', 3)
    }
    .width('100%')
    .height(74)
    .border({ width: { top: 0.5 }, color: HAIRLINE })
    .backgroundColor($r('app.color.bar_bg'))
    .padding({ left: 8, right: 8, bottom: 8 })
  }

  @Builder
  TabItem(img: Resource, label: string, index: number) {
    Column({ space: 5 }) {
      this.Icon(img, 21, this.tab === index ? 1 : 0.42)
      Text(label + (index === 2 && (this.tailscaleLocalBadge || this.tailscaleRemoteBadge) ? ' · ' + (this.tailscaleLocalBadge === '!' || this.tailscaleRemoteBadge === '!' ? '!' : (Number(this.tailscaleLocalBadge || '0') + Number(this.tailscaleRemoteBadge || '0')).toString()) : ''))
        .fontSize(11)
        .fontColor(this.tab === index ? TEXT : TEXT_DIM)
    }
    .layoutWeight(1)
    .height(58)
    .justifyContent(FlexAlign.Center)
    .borderRadius(18)
    .backgroundColor(this.tab === index ? $r('app.color.tab_selected') : Color.Transparent)
    .onClick(() => {
      this.tab = index;
      if (index === 3) {
        this.refreshSettingsSummary();
      }
      if (index === 1 && !this.logPaused) {
        this.loadLog();
        this.scrollLogToEnd();
      }
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT })
  }

  @Builder
  SwitchDot(key: number) {
    Toggle({ type: ToggleType.Switch, isOn: this.switchValue(key) })
      .selectedColor(ACCENT)
      .onChange((v: boolean) => {
        this.flipSwitch(key, v);
      })
  }

  /** 开关状态统一从这里读，保证 @Builder 内部直接依赖 @State，切换后会重绘 */
  private switchValue(key: number): boolean {
    if (key === 1) {
      return this.showUpload;
    }
    if (key === 2) {
      return this.showDownload;
    }
    if (key === 3) {
      return this.showDebug;
    }
    if (key === 4) {
      return this.showConn;
    }
    return this.showMode;
  }

  private flipSwitch(key: number, value: boolean): void {
    if (key === 1) {
      this.showUpload = value;
    } else if (key === 2) {
      this.showDownload = value;
    } else if (key === 3) {
      this.showDebug = value;
    } else if (key === 4) {
      this.showConn = value;
    } else if (key === 5) {
      this.showMode = value;
    }
    this.saveDash();
  }

  @Builder
  ModeCard() {
    Column({ space: 14 }) {
      Row({ space: 8 }) {
        this.Icon($r('app.media.ic_mode_a'), 17, 1)
        Text('Clash 模式').fontSize(15).fontColor(TEXT)
      }
      .width('100%')

      Row() {
        this.ModeItem('Rule', 'rule')
        this.ModeItem('direct', 'direct')
        this.ModeItem('global', 'global')
      }
      .width('100%')
      .height(48)
      .padding(4)
      .borderRadius(16)
      .backgroundColor(CARD_INNER)
    }
    .padding(16)
    .backgroundColor(CARD)
    .borderRadius(20)
  }

  @Builder
  GroupPanel() {
    Column() {
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Text(this.pickedGroup === '' ? '策略组' : this.pickedGroup)
            .fontSize(17)
            .fontColor(TEXT)
            .layoutWeight(1)
            .maxLines(1)
          if (this.pickedGroup !== '') {
            if (this.nodeSelectMode) {
              Text('全选')
                .fontSize(12)
                .fontColor(ACCENT)
                .padding({ left: 6, right: 6, top: 4, bottom: 4 })
                .onClick(() => {
                  this.selectAllNodes();
                })
              Text(this.testingDelay ? '测速中…' : '测(' + this.selectedNodes.length + ')')
                .fontSize(12)
                .fontColor(this.testingDelay || this.selectedNodes.length === 0 ? TEXT_DIM : ACCENT)
                .padding({ left: 6, right: 6, top: 4, bottom: 4 })
                .onClick(() => {
                  this.testSelected();
                })
              Text('取消')
                .fontSize(12)
                .fontColor(TEXT_DIM)
                .padding({ left: 6, right: 6, top: 4, bottom: 4 })
                .onClick(() => {
                  this.exitNodeSelect();
                })
            } else {
              Text(this.testingDelay ? '测速中…' : '测速')
                .fontSize(12)
                .fontColor(this.testingDelay ? TEXT_DIM : ACCENT)
                .padding({ left: 6, right: 6, top: 4, bottom: 4 })
                .onClick(() => {
                  this.testGroupDelays();
                })
              Text('选择')
                .fontSize(12)
                .fontColor(ACCENT)
                .padding({ left: 6, right: 6, top: 4, bottom: 4 })
                .onClick(() => {
                  this.enterNodeSelect();
                })
            }
          }
          Button('关闭')
            .height(32)
            .padding({ left: 14, right: 14 })
            .fontSize(13)
            .backgroundColor(CARD_BTN)
            .fontColor(TEXT)
            .onClick(() => {
              this.showGroups = false;
              this.showNodeDetail = false;
            })
        }
        .width('100%')

        if (this.pickedGroup !== '') {
          Row({ space: 6 }) {
            Text('‹ 返回').fontSize(13).fontColor(ACCENT).onClick(() => {
              this.backToGroupParent();
            })
            Blank()
            Text('当前：' + this.groupNow(this.pickedGroup)).fontSize(11).fontColor(TEXT_DIM).maxLines(1)
          }
          .width('100%')
        }

        if (this.pickedGroup === '') {
          if (this.groups.length === 0) {
            Text('暂无策略组').fontSize(14).fontColor(TEXT_DIM).height(120).width('100%').textAlign(TextAlign.Center)
          }
          List({ space: 6 }) {
            ForEach(this.groups, (item: ProxyEntry) => {
              ListItem() {
                Column({ space: 6 }) {
                  Row({ space: 8 }) {
                    Text(item.name)
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(TEXT)
                      .layoutWeight(1)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(this.delayLabel(this.nodeDelay(item.now)))
                      .fontSize(11)
                      .fontColor(this.delayColor(this.nodeDelay(item.now)))
                    Image($r('app.media.ic_chevron')).width(14).height(14).opacity(0.4)
                  }
                  .width('100%')
                  Row({ space: 6 }) {
                    Text(this.groupTypeShort(item.type))
                      .fontSize(10)
                      .fontColor(ACCENT)
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .borderRadius(6)
                      .backgroundColor($r('app.color.selected_bg'))
                    Text(item.all.length + ' 个节点').fontSize(10).fontColor(TEXT_DIM)
                    Blank()
                    Text('当前 ' + (item.now.length > 0 ? item.now : '—'))
                      .fontSize(11)
                      .fontColor(TEXT_DIM)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .constraintSize({ maxWidth: 230 })
                  }
                  .width('100%')
                }
                .width('100%')
                .constraintSize({ minHeight: 66 })
                .justifyContent(FlexAlign.Center)
                .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                .borderRadius(12)
                .backgroundColor(CARD_INNER)
                .onClick(() => {
                  this.exitNodeSelect();
                  this.showNodeDetail = false;
                  this.groupHistory = [];
                  this.pickedGroup = item.name;
                })
              }
            }, (item: ProxyEntry) => item.name)
          }
          .constraintSize({ maxHeight: 380 })
          .scrollBar(BarState.Off)
        } else {
          List({ space: 6 }) {
            ForEach(this.groupItems(this.pickedGroup), (node: string) => {
              ListItem() {
                Row({ space: 10 }) {
                  if (this.nodeSelectMode) {
                    Text(this.selectedNodes.indexOf(node) >= 0 ? '✓' : '○')
                      .fontSize(15)
                      .fontColor(this.selectedNodes.indexOf(node) >= 0 ? ACCENT : TEXT_DIM)
                  }
                  Column({ space: 4 }) {
                    Row({ space: 6 }) {
                      Text(node)
                        .fontSize(15)
                        .fontColor(TEXT)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                      if (!this.nodeSelectMode && this.groupNow(this.pickedGroup) === node) {
                        Text('当前')
                          .fontSize(10)
                          .fontColor(ACCENT)
                          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                          .borderRadius(6)
                          .backgroundColor($r('app.color.selected_bg'))
                      }
                    }
                    .width('100%')
                    Row({ space: 6 }) {
                      Text(this.nodeTypeShort(node)).fontSize(10).fontColor(TEXT_DIM)
                      if (this.isPolicyGroup(node)) {
                        Text('策略组')
                          .fontSize(10)
                          .fontColor(ACCENT)
                          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                          .borderRadius(5)
                          .backgroundColor($r('app.color.selected_bg'))
                      } else {
                        Text('节点').fontSize(10).fontColor(TEXT_DIM).opacity(0.75)
                      }
                      if (!this.nodeSelectMode) {
                        Text('点击查看详情').fontSize(10).fontColor(TEXT_DIM).opacity(0.75)
                      }
                    }
                    .width('100%')
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  if (this.nodeSelectMode) {
                    if (this.testingNode === node) {
                      Text('测试中…').fontSize(11).fontColor(ACCENT)
                    } else {
                      Text(this.delayLabel(this.nodeDelay(node)))
                        .fontSize(11)
                        .fontColor(this.delayColor(this.nodeDelay(node)))
                    }
                    Text('ⓘ')
                      .fontSize(17)
                      .fontColor(ACCENT)
                      .padding({ left: 6, right: 2, top: 4, bottom: 4 })
                      .onClick(() => {
                        this.openNodeDetail(node);
                      })
                  } else {
                    Column({ space: 2 }) {
                      if (this.testingNode === node) {
                        Text('测试中…').fontSize(11).fontColor(ACCENT)
                      } else {
                        Text(this.delayLabel(this.nodeDelay(node)))
                          .fontSize(11)
                          .fontColor(this.delayColor(this.nodeDelay(node)))
                        Text('测')
                          .fontSize(11)
                          .fontColor(ACCENT)
                          .padding({ left: 8, right: 2, top: 2, bottom: 2 })
                          .onClick(() => {
                            this.testOneNode(node);
                          })
                      }
                    }
                    .alignItems(HorizontalAlign.End)
                    Image($r('app.media.ic_chevron')).width(14).height(14).opacity(0.4)
                  }
                }
                .width('100%')
                .constraintSize({ minHeight: 66 })
                .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                .borderRadius(12)
                .backgroundColor(this.nodeSelectMode
                  ? (this.selectedNodes.indexOf(node) >= 0 ? $r('app.color.selected_bg') : CARD_INNER)
                  : (this.groupNow(this.pickedGroup) === node ? $r('app.color.selected_bg') : CARD_INNER))
                .onClick(() => {
                  if (this.nodeSelectMode) {
                    this.toggleNodeSelect(node);
                  } else {
                    this.openNodeDetail(node);
                  }
                })
              }
            }, (node: string) => node)
          }
          .constraintSize({ maxHeight: 380 })
          .scrollBar(BarState.Off)
        }
      }
      .width('90%')
      .padding(16)
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }

  @Builder
  NodeDetailRow(label: string, value: string) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(12)
        .fontColor(TEXT_DIM)
        .width(76)
      Text(value === '' ? '—' : value)
        .fontSize(13)
        .fontColor(TEXT)
        .layoutWeight(1)
        .copyOption(CopyOptions.LocalDevice)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  /** 详情里会随测速刷新的行：在 UI 表达式内直接读取状态，不能按值传入 Builder */
  @Builder
  NodeDetailLiveRow(label: string, kind: string) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(12)
        .fontColor(TEXT_DIM)
        .width(76)
      if (kind === 'delayQuality') {
        Text(this.detailDelayQuality())
          .fontSize(13)
          .fontColor(TEXT)
          .layoutWeight(1)
          .copyOption(CopyOptions.LocalDevice)
      } else if (kind === 'historyText') {
        Text(this.detailHistoryText())
          .fontSize(13)
          .fontColor(TEXT)
          .layoutWeight(1)
          .copyOption(CopyOptions.LocalDevice)
      } else if (kind === 'historyStats') {
        Text(this.detailHistoryStats())
          .fontSize(13)
          .fontColor(TEXT)
          .layoutWeight(1)
          .copyOption(CopyOptions.LocalDevice)
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  NodeDetailPanel() {
    Column() {
      Column({ space: 12 }) {
        Row() {
          Text('‹ 返回')
            .fontSize(14)
            .fontColor(ACCENT)
            .padding({ top: 4, bottom: 4, right: 8 })
            .onClick(() => {
              this.showNodeDetail = false;
            })
          Blank()
          Text('节点详情').fontSize(17).fontColor(TEXT)
          Blank()
          Text('关闭')
            .fontSize(14)
            .fontColor(TEXT_DIM)
            .padding({ top: 4, bottom: 4, left: 8 })
            .onClick(() => {
              this.showNodeDetail = false;
              this.showGroups = false;
            })
        }
        .width('100%')

        Scroll() {
          Column({ space: 12 }) {
            Column({ space: 8 }) {
              Row({ space: 8 }) {
                Text(this.detailNode)
                  .fontSize(19)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(TEXT)
                  .layoutWeight(1)
                Text(this.detailTypeBadge())
                  .fontSize(10)
                  .fontColor(ACCENT)
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .borderRadius(8)
                  .backgroundColor($r('app.color.selected_bg'))
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)

              Row({ space: 8 }) {
                Text(this.detailProtocolHint())
                  .fontSize(12)
                  .fontColor(TEXT_DIM)
                  .layoutWeight(1)
                if (this.detailIsCurrent()) {
                  Text('当前使用中')
                    .fontSize(11)
                    .fontColor(ACCENT)
                }
                Text(this.delayLabel(this.nodeDelay(this.detailNode)))
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.delayColor(this.nodeDelay(this.detailNode)))
              }
              .width('100%')
            }
            .width('100%')
            .padding(14)
            .borderRadius(16)
            .backgroundColor(CARD_INNER)
            .alignItems(HorizontalAlign.Start)

            Row({ space: 8 }) {
              Button(this.testingNode === this.detailNode ? '测速中…' : '测试延迟')
                .height(40)
                .layoutWeight(1)
                .fontSize(13)
                .fontColor(TEXT)
                .backgroundColor(CARD_BTN)
                .borderRadius(12)
                .enabled(this.testingNode !== this.detailNode)
                .onClick(() => {
                  this.testOneNode(this.detailNode);
                })
              if (this.canSetDetailNode()) {
                Button(this.detailIsCurrent() ? '当前使用中' : '设为当前节点')
                  .height(40)
                  .layoutWeight(1)
                  .fontSize(13)
                  .fontColor(Color.White)
                  .backgroundColor(ACCENT)
                  .borderRadius(12)
                  .enabled(!this.detailIsCurrent())
                  .onClick(() => {
                    this.useDetailNode();
                  })
              }
            }
            .width('100%')

            if (this.isPolicyGroup(this.detailNode)) {
              Button('进入该策略组 ›')
                .width('100%')
                .height(40)
                .fontSize(13)
                .fontColor(ACCENT)
                .backgroundColor(CARD_BTN)
                .borderRadius(12)
                .onClick(() => {
                  const parent: string = this.pickedGroup;
                  if (parent.length > 0 && parent !== this.detailNode) {
                    const history: string[] = this.groupHistory.slice();
                    history.push(parent);
                    this.groupHistory = history;
                  }
                  this.exitNodeSelect();
                  this.pickedGroup = this.detailNode;
                  this.showNodeDetail = false;
                })
            }

            if (this.detailActionHint().length > 0) {
              Text(this.detailActionHint())
                .fontSize(11)
                .fontColor(TEXT_DIM)
                .width('100%')
                .textAlign(TextAlign.Center)
            }

            Column({ space: 10 }) {
              Text('基本信息')
                .fontSize(12)
                .fontColor(TEXT_DIM)
                .width('100%')
              this.NodeDetailRow('类型', this.detailProtocolHint())
              this.NodeDetailRow('当前状态', this.detailStatusText())
              this.NodeDetailLiveRow('延迟质量', 'delayQuality')
              this.NodeDetailRow('UDP 中继', this.detailUdpText())
              if (this.isPolicyGroup(this.detailNode)) {
                this.NodeDetailRow('成员数量', this.detailGroupCountText())
                this.NodeDetailRow('当前指向', this.detailGroupNowText())
              } else {
                if (this.detailServer.length > 0) {
                  this.NodeDetailRow('服务器', this.detailServer)
                }
                if (this.detailTls.length > 0) {
                  this.NodeDetailRow('TLS', this.detailTls)
                }
                if (this.detailTransport.length > 0) {
                  this.NodeDetailRow('传输', this.detailTransport)
                }
                if (this.detailExtra.length > 0) {
                  this.NodeDetailRow('参数', this.detailExtra)
                }
              }
              ForEach(this.detailFields, (field: NodeDetailField) => {
                this.NodeDetailRow(field.label, field.value)
              }, (field: NodeDetailField) => field.label + '=' + field.value)
              this.NodeDetailRow('所属策略组', this.detailParentsText())
            }
            .width('100%')
            .padding(14)
            .borderRadius(16)
            .backgroundColor(CARD_INNER)
            .alignItems(HorizontalAlign.Start)

            Column({ space: 10 }) {
              Text('测速历史')
                .fontSize(12)
                .fontColor(TEXT_DIM)
                .width('100%')
              this.NodeDetailLiveRow('最近记录', 'historyText')
              if (this.detailHistoryCount() > 0) {
                this.NodeDetailLiveRow('统计', 'historyStats')
              }
            }
            .width('100%')
            .padding(14)
            .borderRadius(16)
            .backgroundColor(CARD_INNER)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
        }
        .constraintSize({ maxHeight: 590 })
        .scrollBar(BarState.Off)
      }
      .width('90%')
      .padding(16)
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }

  // ---------------- 工具子页面 ----------------
  private openSubPage(page: string): void {
    this.subPage = page;
    if (page === 'crash') {
      this.loadCrashReport();
    } else if (page === 'app') {
      this.loadAppVersion();
      this.computeCacheSize();
    } else if (page === 'memtop') {
      this.loadMemTop();
    } else if (page === 'keepalive') {
      this.loadKeepAliveStatus();
    } else if (page === 'core') {
      this.computeDataSize();
      const cached: string = this.readKernelVersion();
      if (cached.length > 0) {
        this.coreVersion = cached;
      } else {
        // 只有用户明确打开核心页且缓存缺失时才加载内核查询版本
        this.rememberKernelVersion();
      }
    }
  }

  private closeSubPage(): void {
    this.subPage = '';
  }

  private subPageTitle(): string {
    if (this.subPage === 'terminal') { return '终端配置'; }
    if (this.subPage === 'override') {
      return '配置覆盖';
    }
    if (this.subPage === 'remote') {
      return '远程控制';
    }
    if (this.subPage === 'privilege') {
      return '特权增强';
    }
    if (this.subPage === 'keepalive') {
      return '保活与电池优化';
    }
    if (this.subPage === 'app') {
      return '应用';
    }
    if (this.subPage === 'core') {
      return '核心';
    }
    if (this.subPage === 'service') {
      return '服务';
    }
    if (this.subPage === 'quality') {
      return '网络质量';
    }
    if (this.subPage === 'stun') {
      return 'STUN 测试';
    }
    if (this.subPage === 'crash') {
      return '崩溃报告';
    }
    if (this.subPage === 'mem') {
      return '内存不足报告';
    }
    if (this.subPage === 'power') {
      return '电源报告';
    }
    if (this.subPage === 'subscriptions') {
      return '订阅链接';
    }
    if (this.subPage === 'memtop') {
      return '内存详情';
    }
    return '';
  }

  private crashTime(ts: number): string {
    const d: Date = new Date(ts);
    const p = (n: number): string => (n < 10 ? '0' + n : '' + n);
    return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate()) + ' ' +
      p(d.getHours()) + ':' + p(d.getMinutes());
  }

  private async loadCrashReport(): Promise<void> {
    if (this.crashLoading) {
      return;
    }
    this.crashLoading = true;
    this.crashText = '查询中…';
    const lines: string[] = [];
    try {
      const js: FaultLogger.FaultLogInfo[] = await FaultLogger.query(FaultLogger.FaultType.JS_CRASH);
      const cpp: FaultLogger.FaultLogInfo[] = await FaultLogger.query(FaultLogger.FaultType.CPP_CRASH);
      const all: FaultLogger.FaultLogInfo[] = js.concat(cpp);
      for (let i = 0; i < all.length && i < 20; i++) {
        const it: FaultLogger.FaultLogInfo = all[i];
        lines.push(this.crashTime(it.timestamp) + ' · ' + it.reason);
        if (it.summary !== undefined && it.summary.length > 0) {
          lines.push('  ' + it.summary);
        }
      }
      this.crashText = lines.length > 0 ? lines.join('\n') : '空';
    } catch (e) {
      this.crashText = '查询失败：' + (e as Error).message;
    } finally {
      this.crashLoading = false;
    }
  }

  @Builder
  SubPage() {
    Column() {
      Row({ space: 8 }) {
        Text('‹')
          .fontSize(28)
          .fontColor(TEXT)
          .width(34)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.closeSubPage();
          })
        Text(this.subPageTitle())
          .fontSize(20)
          .fontColor(TEXT)
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 12, right: 20, top: 16, bottom: 12 })

      if (this.subPage === 'quality') {
        this.QualityPage()
      } else if (this.subPage === 'stun') {
        this.StunPage()
      } else if (this.subPage === 'terminal') {
        TailscaleTerminalSettings({ directory: this.ctxDir() })
      } else if (this.subPage === 'app') {
        this.AppPage()
      } else if (this.subPage === 'core') {
        this.CorePage()
      } else if (this.subPage === 'service') {
        this.ServicePage()
      } else if (this.subPage === 'override') {
        this.OverridePage()
      } else if (this.subPage === 'remote') {
        this.RemotePage()
      } else if (this.subPage === 'privilege') {
        this.PrivilegePage()
      } else if (this.subPage === 'keepalive') {
        this.KeepAlivePage()
      } else if (this.subPage === 'crash') {
        this.CrashReportPage()
      } else if (this.subPage === 'mem') {
        this.MemReportPage()
      } else if (this.subPage === 'subscriptions') {
        this.SubscriptionsPage()
      } else if (this.subPage === 'memtop') {
        this.MemTopPage()
      } else if (this.subPage === 'power') {
        this.PowerReportPage()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(BG)
  }

  @Builder
  SubValueRow(label: string, value: string) {
    Row({ space: 10 }) {
      Text(label).fontSize(15).fontColor(TEXT)
      Blank()
      Text(value).fontSize(14).fontColor(TEXT_DIM)
    }
    .width('100%')
    .height(54)
    .padding({ left: 14, right: 14 })
  }

  @Builder
  SubActionRow(label: string, action: string) {
    Row({ space: 10 }) {
      Text(label).fontSize(15).fontColor(TEXT)
      Blank()
      this.Icon($r('app.media.ic_chevron'), 14, 0.35)
    }
    .width('100%')
    .height(54)
    .padding({ left: 14, right: 14 })
    .onClick(() => {
      this.handleAction(action);
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT })
  }

  /**
   * 动态值行：kind 对应的 @State 必须在这个 @Builder 的 UI 表达式里直接读取。
   * 把 this.updateSource / this.statusText 等当参数传给 @Builder 是「按值捕获」，
   * 状态变化后 ArkUI 不会重建这一行（真机实测点「更新来源」后页面仍显示旧值）。
   */
  @Builder
  LiveValueRow(label: string, kind: string, action: string) {
    Row({ space: 8 }) {
      Text(label).fontSize(15).fontColor(TEXT)
      Blank()
      if (kind === 'appVersion') {
        Text(this.appVersion.length > 0 ? this.appVersion : '—').fontSize(13).fontColor(TEXT_DIM)
      } else if (kind === 'cache') {
        Text(this.cacheText).fontSize(13).fontColor(TEXT_DIM)
      } else if (kind === 'updateSource') {
        Text(this.updateSource).fontSize(13).fontColor(TEXT_DIM)
      } else if (kind === 'updateChannel') {
        Text(this.updateChannel).fontSize(13).fontColor(TEXT_DIM)
      } else if (kind === 'ghToken') {
        Text(this.ghToken.length > 0 ? '已设置' : '未设置').fontSize(13).fontColor(TEXT_DIM)
      } else if (kind === 'kernel') {
        Text(this.activeKernel === 'official' ? '官方（仅配置文件）' : 'reF1nd（支持订阅）').fontSize(13).fontColor(TEXT_DIM)
      } else if (kind === 'coreVersion') {
        Text(this.coreVersion).fontSize(13).fontColor(TEXT_DIM)
      } else if (kind === 'dataSize') {
        Text(this.dataText).fontSize(13).fontColor(TEXT_DIM)
      } else if (kind === 'logSize') {
        Text(this.logSizeText).fontSize(13).fontColor(TEXT_DIM)
      } else if (kind === 'serviceMode') {
        Text(this.localProxyOnly ? '本机代理' : 'VPN').fontSize(13).fontColor(TEXT_DIM)
      } else if (kind === 'serviceStatus') {
        Text(this.statusText).fontSize(13).fontColor(TEXT_DIM)
      } else if (kind === 'vpnState') {
        Text(this.vpnOn ? '已启用' : '未启用').fontSize(13).fontColor(TEXT_DIM)
      } else if (kind === 'nodeDelay') {
        Text(this.delayLabel(this.currentNodeDelay())).fontSize(13).fontColor(TEXT_DIM)
      }
      if (action.length > 0) {
        this.Icon($r('app.media.ic_chevron'), 14, 0.35)
      }
    }
    .width('100%')
    .height(action.length > 0 ? 56 : 54)
    .padding({ left: 14, right: 14 })
    .onClick(() => {
      if (action.length > 0) {
        this.handleAction(action);
      }
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT })
  }

  /**
   * 内核切换：弹一个小窗口，点哪个切哪个。
   * 原先是「点一下直接切到另一个」，看不到当前状态、也没法取消；
   * 现在把两个内核都列出来，当前那个高亮，点同一个等于什么都不做。
   */
  private pickKernel(): void {
    if (this.running || this.vpnOn || this.starting || this.vpnStarting ||
      isVpnDesired(this.filesRoot())) {
      toast('请先停止服务再切换内核');
      return;
    }
    const isOfficial: boolean = this.activeKernel === KERNEL_OFFICIAL;
    const current: string = isOfficial ? '官方（仅配置文件）' : 'reF1nd（支持订阅）';
    try {
      promptAction.showDialog({
        title: '选择内核',
        message: '当前：' + current + '\n切换后立即生效，两套内核的配置与订阅目录相互隔离',
        buttons: [
          {
            text: '官方（仅配置文件）',
            color: isOfficial ? $r('app.color.accent') : $r('app.color.text')
          },
          {
            text: 'reF1nd（支持订阅）',
            color: isOfficial ? $r('app.color.text') : $r('app.color.accent')
          },
          {
            text: '取消',
            color: $r('app.color.text_dim')
          }
        ]
      }, (err: BusinessError, data: promptAction.ShowDialogSuccessResponse) => {
        if (err) {
          // 点外部或按返回键取消，保持原状
          return;
        }
        if (data.index === 0) {
          this.applyKernel(KERNEL_OFFICIAL);
        } else if (data.index === 1) {
          this.applyKernel(KERNEL_REF1ND);
        }
      });
    } catch (e) {
      toast('切换失败：' + (e as Error).message);
    }
  }

  /** 真正落盘并刷新界面；调用前已确保服务停止 */
  private applyKernel(next: string): void {
    if (next === this.activeKernel) {
      toast('已是当前内核');
      return;
    }
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      setActiveKernel(ctx.filesDir, next);
      this.activeKernel = next;
      this.ctxDirCache = '';
      this.coreVersion = '';
      this.layoutReady = false;
      this.ensureLayout();
      this.loadUiSettings();
      // 切换内核 = 切换到另一个配置/订阅目录：这些目录作用域的缓存必须整体重载，
      // 否则配置卡片、订阅账本、用量、节点名、面板都会继续显示旧内核的数据，
      // 甚至把旧目录的订阅删除/更新写进新目录。
      this.refreshConfigs();
      this.subs = loadSubscriptions(this.ctxDir());
      this.subUsage = [];
      this.subUsageLoaded = false;
      this.subUsageSeq++;
      this.subAutoTried = [];
      this.activeBeforeSub = '';
      this.loadNodeServers();
      this.loadDash();
      this.kernelLogLevel = getKernelLogLevel(this.ctxDir());
      this.qRunSeq = (this.qRunSeq ?? 0) + 1;
      this.qRunning = false;
      this.qResult = '';
      // 优先读新内核目录的版本缓存；缓存不存在时留给用户打开“核心”页再按需加载，
      // 不在切换内核时无谓地把 UI 进程的内核库映射进来。
      const cachedVersion: string = this.readKernelVersion();
      if (cachedVersion.length > 0) {
        this.coreVersion = cachedVersion;
      }
      toast(next === 'official'
        ? '已切换到官方内核'
        : '已切换到 reF1nd 内核');
      // 子页是「打开时构建」的，强制重建一次让标签/版本立刻刷新
      this.subPage = '';
      setTimeout(() => {
        if (!this.disposed) {
          this.subPage = 'core';
        }
      }, 60);
    } catch (e) {
      toast('切换失败：' + (e as Error).message);
    }
  }

  private handleAction(action: string): void {
    if (action === 'notificationPermission') {
      notificationManager.requestEnableNotification(getContext(this) as common.UIAbilityContext).catch(() => { toast('未开启系统通知权限'); });
    } else if (action === 'clearCache') {
      this.clearAppCache();
    } else if (action === 'cleanlogs') {
      this.cleanLogs();
    } else if (action === 'browse') {
      this.openDir('');
    } else if (action === 'wipe') {
      this.confirmWipe();
    } else if (action === 'serviceMode') {
      if (this.running || this.vpnOn || this.starting) { toast('请先停止服务再切换模式'); return; }
      AlertDialog.show({ title: '服务模式', message: 'VPN 模式接管系统流量。本机代理模式保留 Tailscale 和代理端口，不接管系统流量。',
        primaryButton: { value: 'VPN', action: () => { this.localProxyOnly = false; this.saveUiSettings(); this.subPage = ''; setTimeout(() => { this.subPage = 'service'; }, 0); } },
        secondaryButton: { value: '本机代理', action: () => { this.localProxyOnly = true; this.saveUiSettings(); this.subPage = ''; setTimeout(() => { this.subPage = 'service'; }, 0); } } });
    } else if (action === 'kernel') {
      this.pickKernel();
    } else if (action === 'chat') {
      this.chatThemeSyncPending = true;
      this.showChat = true;
    } else if (action === 'factory') {
      if (this.running || this.vpnOn || this.starting) {
        toast('请先停止服务再恢复出厂');
        return;
      }
      this.showFactory = true;
    } else if (action === 'update') {
      toast('当前 ' + (this.appVersion.length > 0 ? this.appVersion : '1.0.0') +
        ' · ' + this.updateChannel + ' 通道；当前版本未接入在线更新，请安装新版本安装包');
    } else if (action === 'ghostty') {
      this.openSubPage('terminal');
    } else if (action === 'source') {
      this.updateSource = this.updateSource === '应用市场' ? 'GitHub' : '应用市场';
      this.saveUiSettings();
    } else if (action === 'channel') {
      this.updateChannel = this.updateChannel === 'Beta' ? '稳定' : 'Beta';
      this.saveUiSettings();
    } else if (action === 'token') {
      this.tokenDraft = this.ghToken;
      this.showTokenDialog = true;
    } else if (action === 'addremote') {
      this.remoteNameDraft = '';
      this.remoteAddrDraft = '';
      this.remoteTokenDraft = '';
      this.showRemoteDialog = true;
    } else if (action === 'vpndetect') {
      this.privilegeText = this.vpnOn ? '已检测到 VPN 连接（内核隧道在运行）' : '未检测到 VPN（服务未启动）';
    } else if (action === 'keepaliveRefresh') {
      this.loadKeepAliveStatus();
    } else if (action === 'keepaliveSettings') {
      this.openKeepAliveSettings();
    }
  }

  /** 第 37 轮：保活中心状态汇总（只读文件/内存状态，不触发内核加载） */
  private loadKeepAliveStatus(): void {
    const root: string = this.filesRoot();
    const desired: boolean = isVpnDesired(root);
    const info: VpnStateInfo | null = readVpnState(this.ctxDir());
    const now: number = Date.now();
    const lines: string[] = [];
    lines.push('保活优先级：sing-box 优先（其它应用退出不影响 VPN 扩展进程）');
    lines.push('VPN 期望：' + (desired ? '开启（掉线自动恢复，看门狗已挂载）' : '关闭'));
    lines.push('服务模式：' + (this.localProxyOnly ? '本机代理' : 'VPN'));
    let svc: string = '未启动';
    if (this.vpnOn) {
      svc = this.statusText;
    } else if (this.localProxyOnly && this.running) {
      svc = '本机代理运行中';
    } else if (this.starting || this.vpnStarting || this.statusText.indexOf('重连') >= 0 ||
      this.statusText.indexOf('连接中断') >= 0) {
      svc = this.statusText;
    }
    lines.push('服务状态：' + svc);
    if (info !== null) {
      lines.push('扩展心跳：' + Math.max(0, now - info.ts) + ' ms 前 · ' + info.phase + ' · 自愈 ' + (info.selfHeals ?? 0) + ' 次');
    } else {
      lines.push('扩展心跳：无（VPN 扩展未运行）');
    }
    lines.push('本机代理标记：' + (isLocalProxyActive(root) ? '活跃（本进程内）' : '无'));
    lines.push('看门狗：' + this.watchdogStateText());
    const tail: string = this.watchdogLastLine();
    if (tail.length > 0) {
      lines.push('最近保活记录：' + tail);
    }
    this.keepAliveText = lines.join(String.fromCharCode(10));
  }

  private watchdogStateText(): string {
    try {
      const raw: string = fs.readTextSync(this.filesRoot() + '/watchdog.log');
      const lines: string[] = raw.split(String.fromCharCode(10));
      let state: string = '未记录';
      for (let i = 0; i < lines.length; i++) {
        if (lines[i].indexOf('watchdog registered') >= 0) {
          state = '已注册（周期 + 链式快速任务）';
        } else if (lines[i].indexOf('watchdog unregistered') >= 0) {
          state = '未注册（用户已停止）';
        }
      }
      return state + (this.watchdogOn ? ' · 页面已挂载' : '');
    } catch (e) {
      return '无日志';
    }
  }

  private watchdogLastLine(): string {
    try {
      const raw: string = fs.readTextSync(this.filesRoot() + '/watchdog.log');
      const lines: string[] = raw.split(String.fromCharCode(10));
      for (let i = lines.length - 1; i >= 0; i--) {
        const line: string = lines[i].trim();
        if (line.length > 0) {
          return line.length > 150 ? line.substring(0, 150) + '…' : line;
        }
      }
    } catch (e) {
      // 无日志
    }
    return '';
  }

  /** 打开系统“应用详情”页：鸿蒙不允许三方应用直接改电池白名单，只能引导用户手动允许后台活动 */
  private openKeepAliveSettings(): void {
    const bundleName: string = this.bundleNameSafe();
    if (bundleName.length === 0) {
      toast('无法读取应用包名，请手动进入：设置 → 应用和元服务 → sing-box → 耗电管理');
      return;
    }
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    const tries: Want[] = [
      { bundleName: 'com.huawei.hmos.settings', abilityName: 'com.huawei.hmos.settings.MainAbility',
        uri: 'application_info_entry', parameters: { 'pushParams': bundleName } },
      { bundleName: 'com.huawei.hmos.settings', abilityName: 'com.huawei.hmos.settings.MainAbility',
        uri: 'application_info_entry', parameters: { 'settingsParamBundleName': bundleName } },
      { action: 'ohos.settings.application.details', uri: 'package:' + bundleName }
    ];
    this.tryStartSettings(ctx, tries, 0);
  }

  private tryStartSettings(ctx: common.UIAbilityContext, tries: Want[], idx: number): void {
    if (idx >= tries.length) {
      toast('无法自动打开系统设置，请手动进入：设置 → 应用和元服务 → sing-box → 耗电管理/后台活动');
      return;
    }
    try {
      ctx.startAbility(tries[idx]).then(() => {
        // 系统设置页已拉起；不同 ROM 的入口参数略有差异，用户直接在页面中设置后台活动/省电限制
      }).catch((e: BusinessError) => {
        this.tryStartSettings(ctx, tries, idx + 1);
      });
    } catch (e) {
      this.tryStartSettings(ctx, tries, idx + 1);
    }
  }

  @Builder
  KeepAlivePage() {
    Scroll() {
      Column({ space: 14 }) {
        Text('存活优先').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column({ space: 0 }) {
          this.SubValueRow('策略', 'sing-box 优先存活')
          this.Hairline()
          this.SubValueRow('后台保活', '长时任务 + 看门狗 + 扩展自愈')
          this.Hairline()
          this.SubValueRow('系统限制', '不能绕过强制停止/极端低内存')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)

        Text('当前状态').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Text(this.keepAliveText)
          .fontSize(13)
          .fontColor(TEXT)
          .lineHeight(21)
          .width('100%')
          .padding(14)
          .backgroundColor(CARD)
          .borderRadius(16)

        Text('系统保活设置建议').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column({ space: 8 }) {
          Text('1. 打开系统应用详情，进入“耗电管理/后台活动”，允许 sing-box 后台活动并关闭省电限制。').fontSize(12).fontColor(TEXT_DIM).width('100%')
          Text('2. 在最近任务中锁定 sing-box（下拉卡片加锁），不要让系统一键清理。').fontSize(12).fontColor(TEXT_DIM).width('100%')
          Text('3. 保持通知权限开启，不要手动移除“sing-box 后台运行中”的长时任务通知。').fontSize(12).fontColor(TEXT_DIM).width('100%')
          Text('4. VPN 运行中不要点“停止”；切换 Wi-Fi/蜂窝后会自动重连。').fontSize(12).fontColor(TEXT_DIM).width('100%')
          Text('5. 极端低内存或系统强制停止无法被任何应用绝对绕过；本应用会在进程重启后按 VPN 期望状态自动恢复。').fontSize(12).fontColor(TEXT_DIM).width('100%')
        }
        .width('100%')
        .padding(14)
        .backgroundColor(CARD)
        .borderRadius(16)

        Column({ space: 0 }) {
          this.SubActionRow('刷新保活状态', 'keepaliveRefresh')
          this.Hairline()
          this.SubActionRow('打开系统应用详情（电池/后台管理）', 'keepaliveSettings')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)
      }
      .padding({ left: 20, right: 20, bottom: 20 })
      .width('100%')
    }
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  @Builder
  SubToggle(label: string, desc: string, key: string) {
    Row({ space: 12 }) {
      Column({ space: 3 }) {
        Text(label).fontSize(15).fontColor(TEXT)
        if (desc.length > 0) {
          Text(desc).fontSize(11).fontColor(TEXT_DIM)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Toggle({ type: ToggleType.Switch, isOn: this.toggleValue(key) })
        .selectedColor(ACCENT)
        .onChange((v: boolean) => {
          this.setToggle(key, v);
        })
    }
    .width('100%')
    .padding(14)
  }

  @Builder
  SubToggleOff(label: string, desc: string) {
    Row({ space: 12 }) {
      Column({ space: 3 }) {
        Text(label).fontSize(15).fontColor(TEXT_DIM)
        if (desc.length > 0) {
          Text(desc).fontSize(11).fontColor(TEXT_DIM)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Toggle({ type: ToggleType.Switch, isOn: false })
        .enabled(false)
        .opacity(0.4)
    }
    .width('100%')
    .padding(14)
  }

  private toggleValue(key: string): boolean {
    if (key === 'notify') {
      return this.notifications;
    }
    if (key === 'speed') {
      return this.notifySpeed;
    }
    if (key === 'warn') {
      return this.deprecatedWarn;
    }
    if (key === 'bypass') {
      return this.allowBypass;
    }
    if (key === 'mem') {
      return this.memLimit;
    }
    if (key === 'autocheck') {
      return this.autoCheckUpdate;
    }
    if (key === 'autoredirect') {
      return this.autoRedirect;
    }
    if (key === 'perapp') {
      return this.perAppProxy;
    }
    if (key === 'hidevpn') {
      return this.hideVpn;
    }
    if (key === 'rename') {
      return this.renameIfaces;
    }
    if (key === 'power') {
      return this.powerReport;
    }
    return false;
  }

  private setToggle(key: string, v: boolean): void {
    if (key === 'notify') {
      this.notifications = v;
    } else if (key === 'speed') {
      this.notifySpeed = v;
    } else if (key === 'warn') {
      this.deprecatedWarn = v;
    } else if (key === 'bypass') {
      this.allowBypass = v;
    } else if (key === 'mem') {
      this.memLimit = v;
    } else if (key === 'autocheck') {
      this.autoCheckUpdate = v;
    } else if (key === 'autoredirect') {
      this.autoRedirect = v;
    } else if (key === 'perapp') {
      this.perAppProxy = v;
    } else if (key === 'hidevpn') {
      this.hideVpn = v;
    } else if (key === 'rename') {
      this.renameIfaces = v;
    } else if (key === 'power') {
      this.powerReport = v;
    } else {
      return;
    }
    this.saveUiSettings();
  }

  /** 把持久化设置恢复为默认值：用于首次加载 / 切换内核 / 恢复出厂，避免沿用另一内核目录的残留值 */
  private resetUiSettingsDefaults(): void {
    this.localProxyOnly = false;
    this.notifications = true;
    this.notifySpeed = true;
    this.deprecatedWarn = false;
    this.allowBypass = true;
    this.memLimit = false;
    this.powerReport = false;
    this.updateSource = '应用市场';
    this.updateChannel = 'Beta';
    this.ghToken = '';
    this.autoCheckUpdate = false;
    this.autoRedirect = false;
    this.perAppProxy = false;
    this.hideVpn = false;
    this.renameIfaces = false;
    this.chatTheme = 'system';
    this.remoteServers = [];
    this.activeConfig = 'config.json';
    this.configName = 'config.json';
  }

  private loadUiSettings(): void {
    // 先回到默认值：当前内核目录没有/损坏 ui-settings.json 时，不能把上一个内核的偏好继续留在内存里
    this.resetUiSettingsDefaults();
    try {
      const text: string = fs.readTextSync(this.ctxDir() + '/ui-settings.json');
      const parsedRoot: Object = JSON.parse(text) as Object;
      if (parsedRoot === null || parsedRoot === undefined || typeof parsedRoot !== 'object' || Array.isArray(parsedRoot)) {
        throw new Error('ui-settings 顶层不是对象');
      }
      const o: Record<string, Object> = parsedRoot as Record<string, Object>;
      this.localProxyOnly = o['localProxyOnly'] === true;
      if (o['notifications'] !== undefined) {
        this.notifications = o['notifications'] === true;
      }
      if (o['notifySpeed'] !== undefined) {
        this.notifySpeed = o['notifySpeed'] === true;
      }
      if (o['deprecatedWarn'] !== undefined) {
        this.deprecatedWarn = o['deprecatedWarn'] === true;
      }
      if (o['allowBypass'] !== undefined) {
        this.allowBypass = o['allowBypass'] === true;
      }
      if (o['memLimit'] !== undefined) {
        this.memLimit = o['memLimit'] === true;
      }
      if (o['powerReport'] !== undefined) {
        this.powerReport = o['powerReport'] === true;
      }
      if (o['updateSource'] !== undefined) {
        if (typeof o['updateSource'] === 'string') { this.updateSource = o['updateSource'] as string; }
      }
      if (o['updateChannel'] !== undefined) {
        if (typeof o['updateChannel'] === 'string') { this.updateChannel = o['updateChannel'] as string; }
      }
      if (o['ghToken'] !== undefined) {
        if (typeof o['ghToken'] === 'string') { this.ghToken = o['ghToken'] as string; }
      }
      if (o['autoCheckUpdate'] !== undefined) {
        this.autoCheckUpdate = o['autoCheckUpdate'] === true;
      }
      if (o['autoRedirect'] !== undefined) {
        this.autoRedirect = o['autoRedirect'] === true;
      }
      if (o['perAppProxy'] !== undefined) {
        this.perAppProxy = o['perAppProxy'] === true;
      }
      if (o['hideVpn'] !== undefined) {
        this.hideVpn = o['hideVpn'] === true;
      }
      if (o['renameIfaces'] !== undefined) {
        this.renameIfaces = o['renameIfaces'] === true;
      }
      if (o['chatTheme'] !== undefined) {
        if (typeof o['chatTheme'] === 'string') {
          const theme: string = o['chatTheme'] as string;
          if (theme === 'system' || theme === 'light' || theme === 'dark') {
            this.chatTheme = theme;
          }
        }
      }
      if (o['activeConfig'] !== undefined) {
        if (typeof o['activeConfig'] === 'string') {
          const saved: string = o['activeConfig'] as string;
          if (saved.length > 0 && this.listConfigs().includes(saved)) {
            this.activeConfig = saved;
            this.configName = saved;
          }
        }
      }
      if (o['remoteJson'] !== undefined) {
        try {
          if (typeof o['remoteJson'] !== 'string') { throw new Error('remoteJson 不是字符串'); }
          const remoteRaw: Object = JSON.parse(o['remoteJson'] as string) as Object;
          const clean: RemoteServer[] = [];
          if (Array.isArray(remoteRaw)) {
            const arr: Object[] = remoteRaw as Object[];
            for (let i = 0; i < arr.length; i++) {
              const it: Object = arr[i];
              if (it === null || it === undefined || typeof it !== 'object' || Array.isArray(it)) {
                continue;
              }
              const rec: Record<string, Object> = it as Record<string, Object>;
              const rName: string = (rec['name'] ?? '').toString().trim();
              const rAddress: string = (rec['address'] ?? '').toString().trim();
              const rTokenObj: Object | undefined = rec['token'];
              const rToken: string = rTokenObj === undefined || rTokenObj === null ? '' : rTokenObj.toString();
              if (rAddress.length === 0) {
                continue;
              }
              clean.push({ name: rName.length > 0 ? rName : rAddress, address: rAddress, token: rToken });
            }
          }
          this.remoteServers = clean;
        } catch (e) {
          this.remoteServers = [];
        }
      }
    } catch (e) {
      // 没存过就用默认值
    }
    // 切换内核对目录后，旧目录里的激活配置名可能不存在：回落到订阅配置或默认配置
    try {
      const dir: string = this.ctxDir();
      let ok: boolean = false;
      try {
        fs.accessSync(dir + '/' + this.activeConfig);
        ok = true;
      } catch (e) {
        ok = false;
      }
      if (!ok) {
        // 旧实现探测「订阅.json」并把它设为激活配置：该文件从未作为配置存在，
        // 现代订阅账本是 subscriptions.json（也不是配置）。优先用真实存在的 config.json，否则用首项。
        const configs: string[] = this.listConfigs();
        if (configs.includes('config.json')) {
          this.activeConfig = 'config.json';
        } else if (configs.length > 0) {
          this.activeConfig = configs[0];
        } else {
          this.activeConfig = 'config.json';
        }
        this.configName = this.activeConfig;
      }
    } catch (e) {
      // 忽略
    }
  }

  private saveUiSettings(): void {
    const o: Record<string, Object> = {};
    o['localProxyOnly'] = this.localProxyOnly;
    o['notifications'] = this.notifications;
    o['notifySpeed'] = this.notifySpeed;
    o['deprecatedWarn'] = this.deprecatedWarn;
    o['allowBypass'] = this.allowBypass;
    o['memLimit'] = this.memLimit;
    o['powerReport'] = this.powerReport;
    o['updateSource'] = this.updateSource;
    o['updateChannel'] = this.updateChannel;
    o['ghToken'] = this.ghToken;
    o['autoCheckUpdate'] = this.autoCheckUpdate;
    o['autoRedirect'] = this.autoRedirect;
    o['perAppProxy'] = this.perAppProxy;
    o['hideVpn'] = this.hideVpn;
    o['renameIfaces'] = this.renameIfaces;
    o['chatTheme'] = this.chatTheme;
    o['activeConfig'] = this.activeConfig;
    o['remoteJson'] = JSON.stringify(this.remoteServers);
    try {
      this.writeTo('ui-settings.json', JSON.stringify(o));
    } catch (e) {
      // ignore
    }
  }

  private loadAppVersion(): void {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.appVersion = info.versionName;
    } catch (e) {
      this.appVersion = '1.0.0';
    }
  }

  /**
   * 设置页「服务」摘要必须按真实状态机显示：
   * vpnOn 在冷却/重连/启动失败期间仍可能是 true，不能用它直接判断为「VPN 运行中」。
   */
  private serviceSummaryText(): string {
    if (this.statusText === '已启动') {
      return this.vpnOn ? 'VPN 运行中' : '运行中';
    }
    if (this.starting) {
      return this.statusText === '重连中…' ? '重连中' : '启动中';
    }
    if (this.statusText.indexOf('重连') >= 0 || this.statusText.indexOf('连接中断') >= 0) {
      return '重连中';
    }
    if (this.statusText.indexOf('失败') >= 0 || this.statusText === '启动超时' || this.statusText === '启动异常') {
      return '启动失败';
    }
    return '未启动';
  }

  private serviceSummaryColor(): ResourceColor {
    const s: string = this.serviceSummaryText();
    if (s === 'VPN 运行中' || s === '运行中') {
      return $r('app.color.delay_good');
    }
    if (s === '启动失败') {
      return $r('app.color.log_error');
    }
    return TEXT_DIM;
  }

  /** 读取扩展/本机内核上次启动时写入的版本缓存（避免 UI 为显示版本加载内核库） */
  private readKernelVersion(): string {
    try {
      const raw: string = fs.readTextSync(this.ctxDir() + '/kernel-version.json');
      if (raw.length === 0) {
        return '';
      }
      const obj: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
      const v: Object | undefined = obj['version'];
      if (v === undefined || v === null) {
        return '';
      }
      const s: string = v.toString();
      return s.length > 0 && s !== 'unknown' ? s : '';
    } catch (e) {
      return '';
    }
  }

  /** 记录当前内核版本：本机内核启动/核心页查询时调用，供设置摘要下次直接读取 */
  private rememberKernelVersion(): void {
    try {
      const v: string = this.kb().sbVersion();
      if (v.length > 0 && v !== 'unknown') {
        this.coreVersion = v;
        writeTextAtomic(this.ctxDir() + '/kernel-version.json',
          JSON.stringify({ version: v, ts: Date.now() }));
      }
    } catch (e) {
      // 版本号只用于展示，失败不影响服务
    }
  }

  /** 设置页摘要依赖安装版本与当前内核版本；只读缓存，不触发内核库加载 */
  private refreshSettingsSummary(): void {
    this.loadAppVersion();
    const v: string = this.readKernelVersion();
    if (v.length > 0) {
      this.coreVersion = v;
    }
  }

  private dirSize(path: string): number {
    let total: number = 0;
    try {
      const names: string[] = fs.listFileSync(path);
      for (let i = 0; i < names.length; i++) {
        const p: string = path + '/' + names[i];
        try {
          // lstat 不跟随符号链接/目录联接：只统计该目录真正拥有的数据，避免把外部目标容量算进来或因循环链接递归
          const st = fs.lstatSync(p);
          if (st.isDirectory()) {
            total += this.dirSize(p);
          } else {
            total += st.size;
          }
        } catch (e) {
          // skip
        }
      }
    } catch (e) {
      // skip
    }
    return total;
  }

  private computeCacheSize(): void {
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      this.cacheText = this.formatSize(this.dirSize(ctx.cacheDir));
    } catch (e) {
      this.cacheText = '—';
    }
  }

  private computeDataSize(): void {
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      this.dataText = this.formatSize(this.dirSize(ctx.filesDir));
    } catch (e) {
      this.dataText = '—';
    }
    this.computeLogSize();
  }

  /** 双内核各有一套数据目录：统计/清理/裁剪都要覆盖两份，否则另一个内核的旧日志会一直占着空间 */
  private kernelDirs(): string[] {
    const root: string = this.filesRoot();
    if (root.length === 0) {
      return [this.ctxDir()];
    }
    const dirs: string[] = [root + '/' + KERNEL_REF1ND, root + '/' + KERNEL_OFFICIAL, root];
    try {
      const active: string = this.ctxDir();
      if (dirs.indexOf(active) < 0) {
        dirs.push(active);
      }
    } catch (e) {
      // 忽略
    }
    return dirs;
  }

  /**
   * 该内核目录当前是否可能有内核在写日志。
   * UI 进程被回收重开时 VPN 扩展/内核仍在运行，startupTrim 绝不能按 running=false
   * 去截断它 O_APPEND 持有的 kernel.log / go-stderr.log。
   */
  private kernelDirRunning(dir: string): boolean {
    if (dir.length === 0) {
      return false;
    }
    const current: string = this.ctxDir();
    if (dir === current && (this.running || this.vpnOn || this.vpnStarting || this.starting)) {
      return true;
    }
    try {
      const info: VpnStateInfo | null = readVpnState(dir);
      if (info !== null && Date.now() - info.ts < 12000 && info.phase !== VPN_PHASE_STOPPED) {
        return true;
      }
    } catch (e) {
      // 读取失败按未运行处理，后面的裁剪自身会捕获单文件错误
    }
    return false;
  }

  /** 启动时先裁一次历史大日志；只裁确认未运行的内核目录，运行中的只裁可安全处理的 warp-trace.log */
  private startupTrim(): void {
    try {
      const dirs: string[] = this.kernelDirs();
      for (let i = 0; i < dirs.length; i++) {
        if (dirs[i].length === 0) {
          continue;
        }
        trimLogsByTable(dirs[i], this.kernelDirRunning(dirs[i]));
      }
    } catch (e) {
      // 忽略
    }
    this.computeLogSize();
  }

  /** 单独统计会持续增长的那几个文件，方便判断「数据大小」涨在哪 */
  private computeLogSize(): void {
    const names: string[] = ['kernel.log', 'kernel.log.1', 'kernel.prev.log', 'go-stderr.log',
      'vpn-test.log', 'vpn-test.log.1', 'warp-trace.log', 'traffic.json', 'proxies.json', 'vpn-state.json',
      'watchdog.log', 'vpn-selfheal.log'];
    let total: number = 0;
    try {
      const dirs: string[] = this.kernelDirs();
      for (let d = 0; d < dirs.length; d++) {
        for (let i = 0; i < names.length; i++) {
          try {
            total += fs.statSync(dirs[d] + '/' + names[i]).size;
          } catch (e) {
            // 不存在
          }
        }
      }
    } catch (e) {
      this.logSizeText = '—';
      return;
    }
    this.logSizeText = this.formatSize(total);
  }

  /**
   * 递归删除缓存目录下的一个条目；返回是否彻底删除。
   * 目录必须自底向上逐层删（fileIo.rmdirSync 只能删空目录）；用 lstat 不跟随符号链接，避免误删链接指向的外部目录。
   */
  private removeCacheEntry(path: string, depth: number): boolean {
    if (depth > 32) {
      return false;
    }
    let isDir: boolean = false;
    try {
      isDir = fs.lstatSync(path).isDirectory();
    } catch (e) {
      return false;
    }
    if (!isDir) {
      try {
        fs.unlinkSync(path);
        return true;
      } catch (e) {
        return false;
      }
    }
    let names: string[] = [];
    try {
      names = fs.listFileSync(path);
    } catch (e) {
      return false;
    }
    let allOk: boolean = true;
    for (let i = 0; i < names.length; i++) {
      if (!this.removeCacheEntry(path + '/' + names[i], depth + 1)) {
        allOk = false;
      }
    }
    if (!allOk) {
      // 有子项被占用：保留父目录，下次还能继续清
      return false;
    }
    try {
      fs.rmdirSync(path);
      return true;
    } catch (e) {
      return false;
    }
  }

  private clearAppCache(): void {
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const before: number = this.dirSize(ctx.cacheDir);
      const names: string[] = fs.listFileSync(ctx.cacheDir);
      let failed: number = 0;
      for (let i = 0; i < names.length; i++) {
        if (!this.removeCacheEntry(ctx.cacheDir + '/' + names[i], 0)) {
          failed++;
        }
      }
      this.computeCacheSize();
      const after: number = this.dirSize(ctx.cacheDir);
      const freed: number = before > after ? before - after : 0;
      if (failed === 0) {
        toast('缓存已清理，释放 ' + this.formatSize(freed));
      } else {
        // 不再无条件报成功：被系统/内核占用的条目删不掉时如实告知，用户能看出缓存为何没降
        toast('已清理部分缓存，释放 ' + this.formatSize(freed) + '，' + failed + ' 项被占用');
      }
    } catch (e) {
      toast('清理失败：' + (e as Error).message);
    }
  }

  /**
   * 清理「数据」里会一直长的那几项：内核日志、崩溃日志、VPN 日志、流量/节点快照。
   * 规则集、配置、订阅、cache.db 不动；日志用 TRUNC 截断，内核还开着也能清。
   */
  private cleanLogs(): void {
    const dirs: string[] = this.kernelDirs();
    const names: string[] = ['kernel.log', 'kernel.log.1', 'kernel.prev.log', 'go-stderr.log',
      'vpn-test.log', 'vpn-test.log.1', 'warp-trace.log', 'traffic.json', 'proxies.json', 'sub-error.log', 'ui-crash.log',
      'watchdog.log', 'vpn-selfheal.log'];
    let freed: number = 0;
    let failed: number = 0;
    for (let i = 0; i < dirs.length; i++) {
      if (dirs[i].length === 0) {
        continue;
      }
      for (let k = 0; k < names.length; k++) {
        const p: string = dirs[i] + '/' + names[k];
        let before: number = 0;
        try {
          before = fs.statSync(p).size;
        } catch (e) {
          continue;
        }
        try {
          if (names[k].endsWith('.log')) {
            // 运行中的内核用 O_APPEND 持有 fd，截断后还能继续写；删除会让新日志写不进来。
            // closeSync 抛错说明截断结果不可确认：抛出后由外层计入 failed，不计入释放量。
            const f = fs.openSync(p, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
            fs.closeSync(f);
          } else {
            fs.unlinkSync(p);
          }
          // 只有操作真正成功才计入释放量：旧实现先累加 stat.size 再尝试删除，
          // 文件被占用/权限失败时仍提示「已清理日志 X」，容量其实没降。
          freed += before > 0 ? before : 0;
        } catch (e) {
          failed++;
        }
      }
    }
    this.computeDataSize();
    if (failed === 0) {
      toast('已清理日志 ' + this.formatSize(freed));
    } else {
      toast('已清理部分日志，释放 ' + this.formatSize(freed) + '，' + failed.toString() + ' 个文件未能清理');
    }
  }

  /** 把内置 rawfile/abc 下的规则集全部写回工作目录，返回写入个数 */
  private restoreLocalRuleSets(): number {
    return this.restoreRuleSets(this.ctxDir());
  }

  private restoreRuleSets(targetDir: string): number {
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    const mgr: resourceManager.ResourceManager = ctx.resourceManager;
    const dir: string = targetDir + '/abc';
    try {
      fs.mkdirSync(dir);
    } catch (e) {
      // 已存在
    }
    let names: string[] = [];
    try {
      names = mgr.getRawFileListSync('abc');
    } catch (e) {
      names = [];
    }
    let ok: number = 0;
    for (let i = 0; i < names.length; i++) {
      try {
        const raw: Uint8Array = mgr.getRawFileContentSync('abc/' + names[i]);
        const f = fs.openSync(dir + '/' + names[i],
          fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        try {
          // 规则集字节完整写入（短写循环 + 只写视图有效范围）才算恢复成功
          writeAllBytesView(f.fd, raw);
          ok++;
        } finally {
          fs.closeSync(f);
        }
      } catch (e) {
        // 单个失败不影响其它
      }
    }
    return ok;
  }

  /** 销毁：清空规则集（本地 + 远程缓存）+ 缓存/日志，然后恢复内置本地规则集 */
  /**
   * 「销毁」二次确认。真机实测：原来点「销毁」会直接执行 wipeCoreData()（VPN 已停时）——
   * 没有确认就删掉规则集/缓存/日志，与「恢复出厂」有确认弹窗不一致。补一个同风格对话框。
   */
  private confirmWipe(): void {
    if (this.running || this.vpnOn || this.starting) {
      toast('请先停止服务再销毁');
      return;
    }
    try {
      promptAction.showDialog({
        title: '销毁工作数据？',
        message: '将删除规则集、缓存与日志，并恢复内置规则集。配置不会被删除。\n此操作不可撤销。',
        buttons: [
          { text: '取消', color: $r('app.color.text_dim') },
          { text: '确认销毁', color: $r('app.color.danger') }
        ]
      }, (err: BusinessError, data: promptAction.ShowDialogSuccessResponse) => {
        if (err) {
          return;
        }
        if (data.index === 1) {
          this.wipeCoreData();
        }
      });
    } catch (e) {
      toast('销毁失败：' + (e as Error).message);
    }
  }

  private wipeCoreData(): void {
    if (this.running || this.vpnOn || this.starting) {
      toast('请先停止服务再销毁');
      return;
    }
    // 1. 规则集目录：本地 srs/json 与将来下载的远程规则集都在这里
    const rulesDir: string = this.ctxDir() + '/abc';
    let removed: number = 0;
    try {
      const names: string[] = fs.listFileSync(rulesDir);
      for (let i = 0; i < names.length; i++) {
        try {
          fs.unlinkSync(rulesDir + '/' + names[i]);
          removed++;
        } catch (e) {
          // 跳过
        }
      }
    } catch (e) {
      // 目录不存在
    }
    // 2. 缓存与日志（cache.db 里有 fakeip / 远程规则集的缓存）
    const names: string[] = ['kernel.log', 'kernel.log.1', 'kernel.prev.log', 'go-stderr.log', 'traffic.json',
      'proxies.json', 'vpn-state.json', 'cache.db', 'vpn-test.log', 'vpn-test.log.1', 'vpn-active.json', 'sub-error.log',
      'ui-crash.log', 'vpn-restarts.json'];
    for (let i = 0; i < names.length; i++) {
      try {
        fs.unlinkSync(this.ctxDir() + '/' + names[i]);
      } catch (e) {
        // 不存在就跳过
      }
    }
    // 2b. 自愈链路的状态文件在 filesDir 根目录（不在内核子目录），单独清一次：
    //     预算文件按来源拆分（restart-budget-ui/ext/watchdog.json），必须逐个删；
    //     只删旧的 restart-budget.json 名字是删不掉的。
    const root: string = this.filesRoot();
    if (root.length > 0) {
      clearAllRestartBudget(root);
      const rootLogs: string[] = ['watchdog.log', 'vpn-selfheal.log', 'ui-crash.log', 'recovery.json'];
      for (let i = 0; i < rootLogs.length; i++) {
        try {
          fs.unlinkSync(root + '/' + rootLogs[i]);
        } catch (e) {
          // 不存在就跳过
        }
      }
    }
    // 3. 恢复内置本地规则集
    const restored: number = this.restoreLocalRuleSets();
    // 日志文件刚被删掉：内存里的旧日志也要一起清，否则日志页继续显示被删的内容
    this.clearLog();
    this.computeDataSize();
    toast('已清理 ' + removed + ' 个规则集并恢复 ' + restored + ' 个内置规则集');
  }

  /**
   * 仅备份配置、订阅原文与 UI 设置，不归档运行身份、收件、缓存或旧备份。
   * 恢复出厂会清理 ref1nd 与 official 两套内核目录，因此备份也必须覆盖两套目录
   * （分别放在 zip 的 ref1nd/、official/ 子目录下），不能只备份当前激活内核。
   */
  private backupFiles(): Promise<string> {
    return new Promise<string>((resolve: (v: string) => void) => {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const staging: string = ctx.cacheDir + '/reset-config-' + Date.now().toString();
      try {
        const root: string = this.filesRoot().length > 0 ? this.filesRoot() : ctx.filesDir;
        fs.mkdirSync(staging, true);
        const kernelNames: string[] = [KERNEL_REF1ND, KERNEL_OFFICIAL];
        for (let i = 0; i < kernelNames.length; i++) {
          const sourceDir: string = root + '/' + kernelNames[i];
          if (!fs.accessSync(sourceDir)) {
            continue;
          }
          const subStaging: string = staging + '/' + kernelNames[i];
          // 子目录由 stageConfigurationBackup 自己 mkdirSync 创建（重复创建已存在目录会抛错）
          const subList: SubItem[] = loadSubscriptions(sourceDir);
          stageConfigurationBackup(sourceDir, subStaging, this.listConfigsIn(sourceDir),
            subList.map((item: SubItem) => providerFilePath(sourceDir, item)));
        }
        const out: string = ctx.cacheDir + '/sing-box-backup-' + new Date().getTime() + '.zip';
        try {
          fs.unlinkSync(out);
        } catch (e) {
          // 不存在
        }
        const opts: zlib.Options = {
          level: zlib.CompressLevel.COMPRESS_LEVEL_DEFAULT_COMPRESSION,
          memLevel: zlib.MemLevel.MEM_LEVEL_DEFAULT,
          strategy: zlib.CompressStrategy.COMPRESS_STRATEGY_DEFAULT_STRATEGY
        };
        zlib.compressFile(staging, out, opts, (err: BusinessError) => {
          try { removeStagedBackup(staging); } catch (_) {}
          if (err) {
            resolve('');
          } else {
            resolve(out);
          }
        });
      } catch (e) {
        try { removeStagedBackup(staging); } catch (_) {}
        resolve('');
      }
    });
  }

  /** 把工作目录里的文件导出到用户选择的位置（系统保存面板，默认下载目录） */
  private async exportFile(rel: string): Promise<void> {
    let targetUri: string = '';
    let targetTouched: boolean = false;
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const src: string = this.ctxDir() + '/' + rel;
      const parts: string[] = rel.split('/');
      const opt = new picker.DocumentSaveOptions();
      opt.newFileNames = [parts[parts.length - 1]];
      const vp = new picker.DocumentViewPicker(ctx);
      const uris: string[] = await vp.save(opt);
      if (uris.length === 0) {
        return;
      }
      targetUri = uris[0];
      // 先试 copyFileSync：由系统按流复制，不把整文件读进 ArkTS 堆。
      // 旧实现先 new ArrayBuffer(size) 再尝试复制，导出几百 MB 的备份/日志会直接 OOM。
      let wrote: boolean = false;
      try {
        targetTouched = true;
        fs.copyFileSync(src, targetUri);
        wrote = true;
      } catch (e) {
        wrote = false;
      }
      if (!wrote) {
        // 逐块复制（1 MB/块）：既避免大文件占满内存，也保证两个 fd 都必然关闭。
        // fs.writeSync 可能短写（只写请求的一部分并返回实际字节数）：必须按返回值推进，
        // 旧实现忽略返回值，即使只写出 77 KB 也按「复制完成」报成功，留下截断文件。
        const rf = fs.openSync(src, fs.OpenMode.READ_ONLY);
        try {
          const df = fs.openSync(targetUri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
          try {
            const size: number = fs.statSync(rf.fd).size;
            const chunk: number = 1024 * 1024;
            let offset: number = 0;
            while (offset < size) {
              const len: number = Math.min(chunk, size - offset);
              const buf: ArrayBuffer = new ArrayBuffer(len);
              const read: number = fs.readSync(rf.fd, buf, { offset: offset, length: len });
              if (read <= 0) {
                break;
              }
              let chunkWritten: number = 0;
              while (chunkWritten < read) {
                const n: number = fs.writeSync(df.fd, buf.slice(chunkWritten, read));
                if (n <= 0) {
                  throw new Error('写入目标文件失败');
                }
                chunkWritten += n;
              }
              offset += read;
            }
            wrote = offset >= size;
          } finally {
            fs.closeSync(df);
          }
        } finally {
          fs.closeSync(rf);
        }
      }
      if (!wrote) {
        // 分块复制短读时循环 break 后 wrote=false：必须进入下面的统一失败清理，
        // 旧实现只直接 toast「导出失败」，用户选定的位置会留下半截文件。
        throw new Error('导出未完成');
      }
      toast('已导出：' + parts[parts.length - 1]);
    } catch (e) {
      // 回退分块写失败时不要留下半截文件：它看起来像导出的配置，实际无法解析。
      if (targetTouched && targetUri.length > 0) {
        try {
          fs.unlinkSync(targetUri);
        } catch (e2) {
          // picker URI 不允许删除时保持原样
        }
      }
      toast('导出失败');
    }
  }
  /** 恢复出厂入口：加并发保护（按钮可被连点） */
  private async factoryReset(): Promise<void> {
    if (this.factoryBusy) {
      return;
    }
    // 菜单入口已经拦过 running/vpnOn/starting，但对话框打开期间后台恢复可能又把 VPN 拉起来；
    // 冷却/探测恢复态（desired=true 但 vpnOn=false）同样禁止恢复出厂，避免清理过程中被自动连上。
    if (this.running || this.vpnOn || this.starting || this.vpnStarting || isVpnDesired(this.filesRoot())) {
      this.showFactory = false;
      toast('请先停止服务再恢复出厂');
      return;
    }
    this.factoryBusy = true;
    try {
      await this.doFactoryReset();
    } finally {
      this.factoryBusy = false;
    }
  }

  /** 恢复出厂：删除工作目录下所有文件，再从内置 rawfile 还原配置与本地规则集 */
  private async doFactoryReset(): Promise<void> {
    const dir: string = this.ctxDir();
    const root: string = this.filesRoot();
    const appCtx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    const targetDirs: string[] = [dir, root + '/ref1nd', root + '/official'];
    for (let i = 0; i < targetDirs.length; i++) {
      try { fs.mkdirSync(targetDirs[i], true); } catch (_e) { /* already present */ }
    }
    // 上一轮恢复出厂放回工作目录的备份 zip 先挪到 cacheDir：否则这次压缩会把旧备份也压进去，
    // 多次恢复后体积递归膨胀（backup → 里面还有 backup → …）。
    // 记下挪走的文件名：备份失败时原样搬回，不能「备份失败还把旧备份删了」。
    const parked: string[] = [];
    try {
      const olds: string[] = fs.listFileSync(dir);
      for (let i = 0; i < olds.length; i++) {
        if (olds[i].startsWith('sing-box-backup-') && olds[i].endsWith('.zip')) {
          try {
            fs.renameSync(dir + '/' + olds[i], appCtx.cacheDir + '/parked-' + olds[i]);
            parked.push(olds[i]);
          } catch (e) {
            // 单个挪不动就跳过
          }
        }
      }
    } catch (e) {
      // ignore
    }
    // 先备份到缓存目录（清空后再搬回工作目录）
    const backup: string = await this.backupFiles();
    if (backup.length === 0) {
      // 备份失败绝不能继续清空：把挪走的旧备份放回去，明确告诉用户
      for (let i = 0; i < parked.length; i++) {
        try {
          fs.renameSync(appCtx.cacheDir + '/parked-' + parked[i], dir + '/' + parked[i]);
        } catch (e) {
          // ignore
        }
      }
      toast('备份失败（缓存空间不足？），已取消恢复出厂');
      return;
    }
    for (let i = 0; i < parked.length; i++) {
      try {
        fs.unlinkSync(appCtx.cacheDir + '/parked-' + parked[i]);
      } catch (e) {
        // ignore
      }
    }
    // 递归删除所有内容
    const purge = (d: string): void => {
      let names: string[] = [];
      try {
        names = fs.listFileSync(d);
      } catch (e) {
        return;
      }
      for (let i = 0; i < names.length; i++) {
        const full: string = d + '/' + names[i];
        try {
          if (fs.statSync(full).isDirectory()) {
            purge(full);
            fs.rmdirSync(full);
          } else {
            fs.unlinkSync(full);
          }
        } catch (e) {
          // 单个删不掉就跳过
        }
      }
    };
    // 双内核都要清：只清当前 ctxDir 时，切回另一个内核 / 重启后旧配置订阅会「复活」
    const purgeDirs: string[] = [];
    try {
      const allDirs: string[] = this.kernelDirs();
      for (let i = 0; i < allDirs.length; i++) {
        const candidate: string = allDirs[i];
        const isKernelDir: boolean = candidate === root + '/ref1nd' || candidate === root + '/official';
        if ((candidate === dir || isKernelDir) && candidate !== root && purgeDirs.indexOf(candidate) < 0) {
          purgeDirs.push(candidate);
        }
      }
    } catch (e) {
      // ignore
    }
    for (let i = 0; i < purgeDirs.length; i++) {
      purge(purgeDirs[i]);
    }
    // 根目录：自愈预算/日志、崩溃恢复状态、VPN 期望状态（不删的话重开 App 会自动拉起 VPN）
    try {
      clearAllRestartBudget(root);
      const stray: string[] = ['watchdog.log', 'vpn-selfheal.log', 'ui-crash.log', 'recovery.json',
        'vpn-desired.json', 'ui-bg'];
      for (let i = 0; i < stray.length; i++) {
        try {
          fs.unlinkSync(root + '/' + stray[i]);
        } catch (e) {
          // 不存在
        }
      }
    } catch (e) {
      // 清理失败不影响恢复出厂主流程
    }

    // 还原内置配置与规则集
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const mgr: resourceManager.ResourceManager = ctx.resourceManager;
      const cfgRaw: Uint8Array = mgr.getRawFileContentSync('config.json');
      const cfgText: string = util.TextDecoder.create('utf-8').decodeToString(cfgRaw)
        .split('__RULES_DIR__').join(dir + '/abc')
        .split('__FILES_DIR__').join(dir);
      const f = fs.openSync(dir + '/config.json',
        fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        writeAllText(f.fd, cfgText);
      } finally {
        fs.closeSync(f);
      }
      if (this.restoreRuleSets(dir) === 0) { throw new Error('内置规则集恢复失败'); }
      for (let i = 0; i < targetDirs.length; i++) {
        if (targetDirs[i] !== dir) { this.restoreRuleSets(targetDirs[i]); }
      }
      this.writeConfigBackup(dir, backup);
    } catch (e) {
      // 工作目录已被清空但恢复失败：必须把 cacheDir 的唯一备份尽快搬回工作目录，
      // 否则它含 token/凭据却只留在可被系统/用户清缓存删掉的位置。
      this.writeConfigBackup(dir, backup);
      toast('恢复内置配置或规则集失败，请检查可用存储空间（备份已尽量保留）');
      return;
    }
    const restored: number = fs.listFileSync(dir + '/abc').length;
    const backupName: string = backup.split('/').pop() ?? '';

    // 界面状态复位
    this.subs = [];
    this.activeConfig = 'config.json';
    this.showFactory = false;
    this.memMB = 0;
    this.heapMB = 0;
    this.goroutines = 0;
    // 只清 logLines 不够：allLogLines 还在，rebuildLogLines 会把旧日志又填回来。
    // clearLog 同时清 allLogLines/logOriginals/水位并复位 logSource。
    this.clearLog();
    // 内存里的设置也必须回到默认值：否则下一次 saveUiSettings 会把刚删掉的
    // ui-settings.json（含 token / 远程服务器 / 主题 / 开关）整份写回，等于没恢复出厂。
    // 统一复用 resetUiSettingsDefaults：旧实现手写清单漏了 localProxyOnly，会继续以本机代理模式落盘。
    this.resetUiSettingsDefaults();
    this.activeBeforeSub = '';
    this.kernelLogLevel = getKernelLogLevel(dir);
    this.subs = [];
    this.subUsage = [];
    this.subUsageLoaded = false;
    this.subUsageSeq++;
    this.subAutoTried = [];
    this.subAutoCheckAt = 0;
    this.modeChangedAt = 0;
    this.qRunSeq = (this.qRunSeq ?? 0) + 1;
    this.qRunning = false;
    this.qResult = '';
    this.syncWatchdog(false);
    this.refreshConfigs();
    this.loadNodeServers();
    this.loadSubUsage();
    this.saveUiSettings();
    this.computeDataSize();
    toast('已恢复出厂：' + restored + ' 个内置规则集' + (backupName.length > 0 ? ('，备份 ' + backupName) : ''));
  }

  private writeConfigBackup(dir: string, backup: string): void {
    const backupName: string = backup.split('/').pop() ?? '';
    if (backupName.length === 0) { return; }
    const target: string = dir + '/' + backupName;
    try {
      try {
        // 同文件系统直接改名，避免在 cacheDir 留下含 token/订阅凭据的第二份明文 zip
        fs.renameSync(backup, target);
        return;
      } catch (e) {
        // cacheDir → filesDir 可能跨文件系统（EXDEV），退回复制后删除缓存源
      }
      fs.copyFileSync(backup, target);
      try { fs.unlinkSync(backup); } catch (_e2) { /* 源清理失败不影响已生成的备份 */ }
    } catch (_e) {
      toast('配置已恢复，但备份副本保存失败');
    }
  }

  @Builder
  ChatDemo() {
    Column() {
      Row({ space: 10 }) {
        Text('‹').fontSize(24).fontColor(TEXT)
          .padding({ left: 14, right: 10 })
          .onClick(() => {
            this.showChat = false;
          })
        Text('deepseek-chat-api').fontSize(18).fontColor(TEXT)
        Blank()
        Text('主题 · ' + this.chatThemeLabel()).fontSize(13).fontColor(ACCENT)
          .padding({ left: 8, right: 14 })
          .onClick(() => {
            this.cycleChatTheme();
          })
        Text('关闭').fontSize(13).fontColor(TEXT_DIM)
          .padding({ right: 16 })
          .onClick(() => {
            this.showChat = false;
          })
      }
      .width('100%')
      .height(56)
      .backgroundColor(BG)

      Web({ src: $rawfile('chat/index.html'), controller: this.chatCtrl })
        .width('100%')
        .layoutWeight(1)
        .javaScriptAccess(true)
        .domStorageAccess(true)
        // 聊天页是三方前端包（无 CSP、多处 dangerouslySetInnerHTML）：关掉 file:// 读取，
        // 避免被注入的脚本顺着 fileAccess 读走配置 / 订阅 / WARP 私钥。
        .fileAccess(false)
        .darkMode(WebDarkMode.Auto)
        .onControllerAttached(() => {
          this.chatReady = true;
          this.applyChatTheme();
        })
        .onPageEnd(() => {
          this.applyChatTheme();
        })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(BG)
  }

  /** 聊天页（WebView）的三档主题：跟随系统 / 浅色 / 深色 */
  private chatThemeLabel(): string {
    if (this.chatTheme === 'light') {
      return '浅色';
    }
    if (this.chatTheme === 'dark') {
      return '深色';
    }
    return '跟随系统';
  }

  private cycleChatTheme(): void {
    if (this.chatTheme === 'system') {
      this.chatTheme = 'light';
    } else if (this.chatTheme === 'light') {
      this.chatTheme = 'dark';
    } else {
      this.chatTheme = 'system';
    }
    this.saveUiSettings();
    this.chatThemeSyncPending = true;
    this.applyChatTheme();
    toast('聊天界面主题：' + this.chatThemeLabel());
  }

  /**
   * 聊天页是打包进来的 Web 应用，它自己用 localStorage 的 chat-demo:theme-preference 记主题。
   * 这里把原生选择同步过去：只在「打开聊天页 / 用户切主题」时同步一次，
   * 值真的变了才 refresh，避免 onPageEnd 反复刷新。
   */
  private applyChatTheme(): void {
    const epoch: number = this.chatGate.current();
    if (!this.chatThemeSyncPending || !this.chatReady || !this.showChat || !this.chatGate.active) {
      return;
    }
    const readScript: string =
      "(function(){try{return localStorage.getItem('chat-demo:theme-preference')||'';}catch(e){return '';}})()";
    try {
      this.chatCtrl.runJavaScript(readScript).then((raw: string) => {
        if (!this.chatGate.stillCurrent(epoch) || this.disposed) {
          return;
        }
        let current: string = raw === undefined || raw === null ? '' : raw.trim();
        if (current.length >= 2 && current.startsWith('"') && current.endsWith('"')) {
          current = current.substring(1, current.length - 1);
        }
        if (current.length === 0) {
          // 没存过时 Web 应用默认就是 system
          current = 'system';
        }
        if (current === this.chatTheme) {
          this.chatThemeSyncPending = false;
          return;
        }
        const writeScript: string =
          "localStorage.setItem('chat-demo:theme-preference','" + this.chatTheme + "')";
        this.chatCtrl.runJavaScript(writeScript).then(() => {
          if (!this.chatGate.stillCurrent(epoch) || this.disposed) {
            return;
          }
          this.chatThemeSyncPending = false;
          try {
            this.chatCtrl.refresh();
          } catch (e) {
            // ignore
          }
        }).catch((e: Object) => {
          // ignore
        });
      }).catch((e: Object) => {
        if (this.chatGate.stillCurrent(epoch)) { this.chatThemeSyncPending = false; }
      });
    } catch (e) {
      // ignore
    }
  }
  private closeChatResources(): void {
    if (this.showChat) {
      this.showChat = false;
      this.chatReady = false;
      this.chatThemeSyncPending = false;
      this.chatGate.pause();
    }
  }
  @Builder
  FactoryConfirm() {
    Column() {
      Column({ space: 12 }) {
        Text('恢复出厂设置？').fontSize(17).fontColor(TEXT).width('100%')
        Text('将删除两套内核目录下的全部内容：配置、订阅、节点缓存、规则集、日志。\n' +
          '恢复前会尽量把两套内核的配置、订阅原文与设置备份到工作目录下的 ' +
          'sing-box-backup-*.zip（备份内含凭据，请妥善保管）。\n' +
          '随后从安装包内置数据还原 config.json 与 21 个本地规则集。\n' +
          '此操作不可撤销。')
          .fontSize(12)
          .fontColor(TEXT_DIM)
          .width('100%')
        Row({ space: 10 }) {
          Button('取消')
            .layoutWeight(1)
            .height(44)
            .backgroundColor(CARD_BTN)
            .fontColor(TEXT)
            .onClick(() => {
              this.showFactory = false;
            })
          Button('确定恢复')
            .layoutWeight(1)
            .height(44)
            .backgroundColor($r('app.color.log_error'))
            .fontColor(Color.White)
            .onClick(() => {
              this.factoryReset();
            })
        }
        .width('100%')
      }
      .width('92%')
      .padding(16)
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }
  @Builder
  OverridePage() {
    Scroll() {
      Column({ space: 14 }) {
        Text('覆盖项').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column({ space: 0 }) {
          this.SubToggle('自动重定向',
            '需要 ROOT 权限；HarmonyOS 不支持自动重定向，仅保存偏好。', 'autoredirect')
          this.Hairline()
          this.SubToggle('分应用代理',
            '只代理选中的应用；HarmonyOS 需要系统级 VPN 应用白名单，当前版本仅保存偏好。', 'perapp')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)

        Text('说明').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column() {
          Text('这两项在桌面版 sing-box 分别用 iptables 重定向和 Android VpnService 的 allowedApplications 实现。\n' +
            'HarmonyOS 的 VpnExtensionAbility 没有开放对应的应用选择/重定向接口，因此这里只做配置展示与保存。')
            .fontSize(12)
            .fontColor(TEXT_DIM)
            .padding(14)
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)
      }
      .padding({ left: 20, right: 20, bottom: 20 })
    }
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  @Builder
  RemotePage() {
    Scroll() {
      Column({ space: 14 }) {
        Text('服务器').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column({ space: 0 }) {
          if (this.remoteServers.length === 0) {
            Text('无服务器')
              .fontSize(13)
              .fontColor(TEXT_DIM)
              .width('100%')
              .padding(14)
          } else {
            ForEach(this.remoteServers, (s: RemoteServer, idx: number) => {
              Row({ space: 10 }) {
                Column({ space: 3 }) {
                  Text(s.name).fontSize(15).fontColor(TEXT)
                  if (s.name !== s.address) {
                    Text(s.address + (s.token.length > 0 ? ' · Token 已设置' : ''))
                      .fontSize(11)
                      .fontColor(TEXT_DIM)
                  } else if (s.token.length > 0) {
                    Text('Token 已设置')
                      .fontSize(11)
                      .fontColor(TEXT_DIM)
                  }
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                Text('删除')
                  .fontSize(12)
                  .fontColor(ACCENT)
                  .onClick(() => {
                    this.removeRemoteServer(idx);
                  })
              }
              .width('100%')
              .padding(14)

              this.Hairline()
            }, (s: RemoteServer, idx: number) => s.address + '|' + idx.toString())
          }
          this.SubActionRow('添加服务器', 'addremote')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)

        Text('说明').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column() {
          Text('服务器信息保存在本机，用于记录远程 sing-box 的 Clash API 地址；\n' +
            '远程控制协议尚未接入，当前不会发起连接。')
            .fontSize(12)
            .fontColor(TEXT_DIM)
            .padding(14)
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)
      }
      .padding({ left: 20, right: 20, bottom: 20 })
    }
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  @Builder
  PrivilegePage() {
    Scroll() {
      Column({ space: 14 }) {
        Column({ space: 0 }) {
          this.SubValueRow('LSPosed 模块', '未激活')
          this.Hairline()
          this.SubValueRow('运行环境', 'HarmonyOS（无 ROOT / LSPosed）')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)

        Text('隐藏设置').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column({ space: 0 }) {
          this.SubToggleOff('隐藏设置', '抵抗 VPN 检测；HarmonyOS 不支持，仅展示')
          this.Hairline()
          this.SubToggleOff('接口重命名', 'HarmonyOS 不支持，仅展示')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)

        Text('VPN 检测').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column({ space: 0 }) {
          this.SubActionRow('运行测试', 'vpndetect')
          if (this.privilegeText.length > 0) {
            Text(this.privilegeText)
              .fontSize(12)
              .fontColor(TEXT_DIM)
              .width('100%')
              .padding({ left: 14, right: 14, bottom: 14 })
          }
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)

        Text('HarmonyOS 没有 LSPosed / ROOT 层，隐藏设置、接口重命名等增强项不可用。')
          .fontSize(12)
          .fontColor(TEXT_DIM)
          .width('100%')
      }
      .padding({ left: 20, right: 20, bottom: 20 })
    }
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  @Builder
  RemoteDialog() {
    Column() {
      Scroll() {
        Column({ space: 12 }) {
        Text('添加远程服务器').fontSize(17).fontColor(TEXT)
        TextInput({ text: this.remoteNameDraft, placeholder: '名称（可选）' })
          .height(44)
          .fontSize(13)
          .fontColor(TEXT)
          .backgroundColor(CARD_INNER)
          .borderRadius(10)
          .onChange((v: string) => {
            this.remoteNameDraft = v;
          })
        TextInput({ text: this.remoteAddrDraft, placeholder: '地址，如 http://192.168.1.2:9090' })
          .height(44)
          .fontSize(13)
          .fontColor(TEXT)
          .backgroundColor(CARD_INNER)
          .borderRadius(10)
          .onChange((v: string) => {
            this.remoteAddrDraft = v;
          })
        TextInput({ text: this.remoteTokenDraft, placeholder: 'Token（可选）' })
          .height(44)
          .fontSize(13)
          .fontColor(TEXT)
          .backgroundColor(CARD_INNER)
          .borderRadius(10)
          .onChange((v: string) => {
            this.remoteTokenDraft = v;
          })
        Row({ space: 10 }) {
          Button('取消')
            .layoutWeight(1)
            .height(44)
            .backgroundColor(CARD_BTN)
            .fontColor(TEXT)
            .onClick(() => {
              this.showRemoteDialog = false;
            })
          Button('保存')
            .layoutWeight(1)
            .height(44)
            .backgroundColor(ACCENT)
            .fontColor(Color.White)
            .onClick(() => {
              this.addRemoteServer();
            })
        }
        .width('100%')
      }
      }
      .width('88%')
      .constraintSize({ maxHeight: '70%' })
      .scrollBar(BarState.Off)
      .padding(16)
      .backgroundColor(CARD)
      .borderRadius(20)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }

  private addRemoteServer(): void {
    const addr: string = this.remoteAddrDraft.trim();
    if (addr.length === 0) {
      toast('请填写服务器地址');
      return;
    }
    const name: string = this.remoteNameDraft.trim();
    const s: RemoteServer = {
      name: name.length > 0 ? name : '远程 ' + (this.remoteServers.length + 1),
      address: addr,
      token: this.remoteTokenDraft.trim()
    };
    this.remoteServers = this.remoteServers.concat([s]);
    this.saveUiSettings();
    this.showRemoteDialog = false;
    this.remoteNameDraft = '';
    this.remoteAddrDraft = '';
    this.remoteTokenDraft = '';
    toast('已添加');
  }

  private removeRemoteServer(idx: number): void {
    this.remoteServers = this.remoteServers.filter((v: RemoteServer, i: number) => i !== idx);
    this.saveUiSettings();
  }

  @Builder
  TokenDialog() {
    Column() {
      Scroll() {
        Column({ space: 12 }) {
        Text('GitHub Token').fontSize(17).fontColor(TEXT)
        Text('仅保存偏好：当前版本未接入 GitHub 更新检查，Token 不会发送到网络')
          .fontSize(11)
          .fontColor(TEXT_DIM)
        TextInput({ text: this.tokenDraft, placeholder: 'ghp_…' })
          .height(44)
          .fontSize(13)
          .fontColor(TEXT)
          .backgroundColor(CARD_INNER)
          .borderRadius(10)
          .onChange((v: string) => {
            this.tokenDraft = v;
          })
        Row({ space: 10 }) {
          Button('取消')
            .layoutWeight(1)
            .height(44)
            .backgroundColor(CARD_BTN)
            .fontColor(TEXT)
            .onClick(() => {
              this.showTokenDialog = false;
            })
          Button('保存')
            .layoutWeight(1)
            .height(44)
            .backgroundColor(ACCENT)
            .fontColor(Color.White)
            .onClick(() => {
              this.ghToken = this.tokenDraft.trim();
              this.saveUiSettings();
              this.showTokenDialog = false;
              toast(this.ghToken.length > 0 ? 'Token 已保存' : 'Token 已清空');
            })
        }
        .width('100%')
      }
      }
      .width('88%')
      .constraintSize({ maxHeight: '70%' })
      .scrollBar(BarState.Off)
      .padding(16)
      .backgroundColor(CARD)
      .borderRadius(20)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }

  @Builder
  AppPage() {
    Scroll() {
      Column({ space: 14 }) {
        Column({ space: 0 }) {
          this.LiveValueRow('应用版本', 'appVersion', '')
          this.Hairline()
          this.SubValueRow('语言', '跟随系统')
          this.Hairline()
          this.LiveValueRow('缓存大小', 'cache', '')
          this.Hairline()
          this.SubActionRow('清除缓存', 'clearCache')
          this.Hairline()
          this.SubActionRow('恢复出厂', 'factory')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)

        Text('附加').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column({ space: 0 }) {
          this.SubActionRow('deepseek-chat-api', 'chat')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)

        Text('通知').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column({ space: 0 }) {
          this.SubActionRow('系统通知权限', 'notificationPermission')
          this.Hairline()
          this.SubToggle('启用 Tailscale 通知', '用于登录、Taildrop 与 SSH 通知；关闭后会撤回已发布的 Tailscale 通知', 'notify')
          this.Hairline()
          this.SubToggleOff('在通知中显示实时网速', 'HarmonyOS 通知栏不支持自定义实时网速，当前版本未接入')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)

        Text('Tailscale').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column({ space: 0 }) {
          this.SubActionRow('终端配置', 'ghostty')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)

        Text('更新设置').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column({ space: 0 }) {
          this.LiveValueRow('更新来源', 'updateSource', 'source')
          this.Hairline()
          this.LiveValueRow('更新通道', 'updateChannel', 'channel')
          this.Hairline()
          this.LiveValueRow('GitHub Token', 'ghToken', 'token')
          this.Hairline()
          this.SubToggle('自动检查更新', '仅保存偏好：当前版本未接入在线更新检查', 'autocheck')
          this.Hairline()
          this.SubToggleOff('静默安装', 'HarmonyOS 不支持静默安装')
          this.Hairline()
          this.SubToggleOff('自动更新', 'HarmonyOS 不支持后台安装')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)
        Text('更新来源 / 通道 / Token / 自动检查更新仅保存偏好；当前版本未接入在线更新，检查更新不会联网。')
          .fontSize(12)
          .fontColor(TEXT_DIM)
          .width('100%')

        Text('操作').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column({ space: 0 }) {
          this.SubActionRow('检查更新', 'update')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)
      }
      .padding({ left: 20, right: 20, bottom: 20 })
    }
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  @Builder
  CorePage() {
    Scroll() {
      Column({ space: 14 }) {
        Column({ space: 0 }) {
          this.LiveValueRow('内核', 'kernel', 'kernel')
          this.Hairline()
          this.LiveValueRow('核心版本', 'coreVersion', '')
          this.Hairline()
          this.LiveValueRow('数据大小', 'dataSize', '')
          this.Hairline()
          this.LiveValueRow('日志大小', 'logSize', '')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)

        Text('Beta 版设置').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column({ space: 0 }) {
          this.SubToggle('禁用弃用警告', '仅保存偏好：当前内核未提供关闭弃用警告的开关', 'warn')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)

        Text('工作目录').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column({ space: 0 }) {
          this.SubActionRow('浏览', 'browse')
          this.Hairline()
          this.SubActionRow('清理日志', 'cleanlogs')
          this.Hairline()
          this.SubActionRow('销毁', 'wipe')
          this.Hairline()
          this.SubActionRow('恢复出厂', 'factory')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)

      }
      .padding({ left: 20, right: 20, bottom: 20 })
    }
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  @Builder
  ServicePage() {
    Scroll() {
      Column({ space: 14 }) {
        Column({ space: 0 }) {
          this.LiveValueRow('服务模式', 'serviceMode', 'serviceMode')
          this.Hairline()
          this.LiveValueRow('服务状态', 'serviceStatus', '')
          this.Hairline()
          this.LiveValueRow('VPN', 'vpnState', '')
          this.Hairline()
          this.LiveValueRow('节点延迟', 'nodeDelay', '')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)

        if (this.localProxyOnly && this.serviceMsg) { Text(this.serviceMsg).fontSize(13).fontColor(TEXT_DIM).copyOption(CopyOptions.LocalDevice).width('100%') }
        Text('VPN').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column({ space: 0 }) {
          this.SubToggle('允许绕过 VPN',
            '启用后，应用可以绕过此 VPN 连接，直接使用底层网络。HarmonyOS 上仅保存偏好，系统不提供逐应用绕过接口。',
            'bypass')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)
      }
      .padding({ left: 20, right: 20, bottom: 20 })
    }
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  @Builder
  QualityPage() {
    Scroll() {
      Column({ space: 14 }) {
        Text('配置').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column({ space: 0 }) {
          Row({ space: 10 }) {
            Text('URL').fontSize(14).fontColor(TEXT_DIM).width(56)
            TextInput({ text: this.qUrl, placeholder: 'https://…' })
              .layoutWeight(1)
              .height(44)
              .fontSize(12)
              .fontColor(TEXT)
              .backgroundColor(Color.Transparent)
              .caretColor(ACCENT)
              .enabled(!this.qRunning)
              .onChange((v: string) => {
                this.qUrl = v;
              })
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 6, bottom: 6 })

          this.Hairline()

          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text('串行').fontSize(15).fontColor(TEXT)
              Text('逐个测试，延迟更稳定').fontSize(11).fontColor(TEXT_DIM)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            // 测试进行中锁定选项：本轮的串行/并发已在启动时快照，改动不会生效，只会让人误判。
            Toggle({ type: ToggleType.Switch, isOn: this.qSerial })
              .enabled(!this.qRunning)
              .selectedColor(ACCENT)
              .onChange((v: boolean) => {
                this.qSerial = v;
              })
          }
          .padding(14)

          this.Hairline()

          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text('HTTP/3').fontSize(15).fontColor(TEXT)
              Text('直连 QUIC（需 HTTPS，HTTP 代理无法承载）').fontSize(11).fontColor(TEXT_DIM)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Toggle({ type: ToggleType.Switch, isOn: this.qHttp3 })
              .enabled(!this.qRunning)
              .selectedColor(ACCENT)
              .onChange((v: boolean) => {
                this.qHttp3 = v;
              })
          }
          .padding(14)

          this.Hairline()

          Row({ space: 10 }) {
            Text('最大运行时间').fontSize(15).fontColor(TEXT)
            Blank()
            Text(this.qMax + 's').fontSize(14).fontColor(TEXT_DIM)
            this.Icon($r('app.media.ic_chevron'), 14, 0.35)
          }
          .width('100%')
          .height(56)
          .padding({ left: 14, right: 14 })
          .onClick(() => {
            if (this.qRunning) { return; }
            this.qMax = this.qMax === 15 ? 30 : (this.qMax === 30 ? 60 : 15);
          })
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)

        Button(this.qRunning ? '取消测试' : '开始测试')
          .width('100%')
          .height(48)
          .fontSize(16)
          // 取消态用卡片底色 + 正文色，避免白字压在浅色卡片上看不清。
          .fontColor(this.qRunning ? TEXT : Color.White)
          .backgroundColor(this.qRunning ? CARD : ACCENT)
          .borderRadius(14)
          .onClick(() => {
            if (this.qRunning) {
              this.cancelQualityTest();
            } else {
              this.runQualityPage();
            }
          })

        if (this.qResult.length > 0) {
          Text(this.qResult)
            .fontSize(13)
            .fontColor(TEXT)
            .width('100%')
            .padding(14)
            .backgroundColor(CARD)
            .borderRadius(14)
        }
      }
      .padding({ left: 20, right: 20, bottom: 20 })
    }
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  @Builder
  StunPage() {
    Scroll() {
      Column({ space: 14 }) {
        Text('配置').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column({ space: 0 }) {
          Row({ space: 10 }) {
            Text('服务器').fontSize(14).fontColor(TEXT_DIM).width(56)
            TextInput({ text: this.stunServer, placeholder: 'stun.example.com:3478' })
              .layoutWeight(1)
              .height(48)
              .fontSize(14)
              .fontColor(TEXT)
              .backgroundColor(Color.Transparent)
              .caretColor(ACCENT)
              .onChange((v: string) => {
                this.stunServer = v;
              })
          }
          .width('100%')
          .padding({ left: 14, right: 14 })
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(16)

        Button(this.stunRunning ? '测试中…' : '开始测试')
          .width('100%')
          .height(48)
          .fontSize(16)
          .fontColor(Color.White)
          .backgroundColor(ACCENT)
          .borderRadius(14)
          .enabled(!this.stunRunning)
          .onClick(() => {
            this.runStunTest();
          })

        if (this.stunText.length > 0) {
          Text(this.stunText)
            .fontSize(13)
            .fontColor(TEXT)
            .width('100%')
            .padding(14)
            .backgroundColor(CARD)
            .borderRadius(14)
        }
      }
      .padding({ left: 20, right: 20, bottom: 20 })
    }
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  private async runQualityPage(): Promise<void> {
    if (this.qRunning) {
      return;
    }
    // 每轮一个序号：取消后马上重开时，旧轮可能在 warm-up/probe 的 await 中；
    // 它恢复后必须发现序号已变并安静退出，不能并发写结果、更不能把新一轮的 qRunning 清掉。
    const seq: number = (this.qRunSeq ?? 0) + 1;
    this.qRunSeq = seq;
    this.qRunning = true;
    const serial: boolean = this.qSerial;
    this.qResult = '测试中…';
    const url: string = this.qUrl.trim().length > 0 ? this.qUrl.trim() : 'https://www.gstatic.com/generate_204';
    if (this.qHttp3 && !url.startsWith('https://')) {
      this.qResult = 'HTTP/3 只能用于 HTTPS 地址，请改用 https:// 开头的 URL';
      this.qRunning = false;
      return;
    }
    const direct: boolean = this.qHttp3;
    let deadline: number = 0;
    const lines: string[] = [];
    const samples: number[] = [];
    try {
      await this.proxyFetch(url, 10000, direct);
      if (this.qRunSeq !== seq) { return; }
      // warm-up 之后再开始计时：旧实现在 warm-up 之前就算 deadline，
      // 实际可跑「qMax + 最多 10s」，「最大运行时间」不准。
      deadline = Date.now() + this.qMax * 1000;
      let round: number = 0;
      while (Date.now() < deadline && round < 12) {
        round++;
        if (this.qRunSeq !== seq) { return; }
        if (serial) {
          const t0: number = Date.now();
          const n: number = await this.proxyFetch(url, 8000, direct);
          if (this.qRunSeq !== seq) { return; }
          const dt: number = Date.now() - t0;
          if (n >= 0) {
            samples.push(dt);
            lines.push('第 ' + round + ' 次：' + dt + ' ms');
          } else {
            lines.push('第 ' + round + ' 次：失败');
          }
        } else {
          const t0: number = Date.now();
          const tasks: Promise<number>[] = [];
          for (let i = 0; i < 3; i++) {
            tasks.push(this.proxyFetch(url, 8000, direct));
          }
          const res: number[] = await Promise.all(tasks);
          if (this.qRunSeq !== seq) { return; }
          const dt: number = Date.now() - t0;
          let ok: number = 0;
          for (let i = 0; i < res.length; i++) {
            if (res[i] >= 0) {
              ok++;
            }
          }
          if (ok > 0) {
            samples.push(dt);
            lines.push('第 ' + round + ' 轮（3 并发）：' + dt + ' ms，成功 ' + ok + '/3');
          } else {
            lines.push('第 ' + round + ' 轮（3 并发）：失败');
          }
        }
        if (this.qRunSeq !== seq) { return; }
        this.qResult = lines.join('\n');
      }
      if (this.qRunSeq !== seq) { return; }
      if (samples.length > 0) {
        let min: number = samples[0];
        let max: number = samples[0];
        let sum: number = 0;
        for (let i = 0; i < samples.length; i++) {
          min = Math.min(min, samples[i]);
          max = Math.max(max, samples[i]);
          sum += samples[i];
        }
        lines.push('');
        lines.push('延迟 ' + min + ' / ' + Math.round(sum / samples.length) + ' / ' + max +
          ' ms（最小 / 平均 / 最大）');
        lines.push('URL：' + url);
      } else {
        lines.push('全部失败，请检查 URL 或代理状态');
      }
      if (this.qRunSeq === seq) { this.qResult = lines.join('\n'); }
    } catch (e) {
      if (this.qRunSeq === seq) { this.qResult = '测试失败：' + (e as Error).message; }
    } finally {
      if (this.qRunSeq === seq) { this.qRunning = false; }
    }
  }

  private parseStunAddress(res: Uint8Array): string {
    if (res.length < 20) {
      return '';
    }
    let off: number = 20;
    while (off + 4 <= res.length) {
      const type: number = (res[off] << 8) | res[off + 1];
      const len: number = (res[off + 2] << 8) | res[off + 3];
      const val: number = off + 4;
      if (val + len > res.length) {
        break;
      }
      if ((type === 0x0020 || type === 0x0001) && len >= 8) {
        const family: number = res[val + 1];
        if (family === 0x01) {
          let port: number = (res[val + 2] << 8) | res[val + 3];
          let ip0: number = res[val + 4];
          let ip1: number = res[val + 5];
          let ip2: number = res[val + 6];
          let ip3: number = res[val + 7];
          if (type === 0x0020) {
            port = port ^ 0x2112;
            ip0 = ip0 ^ 0x21;
            ip1 = ip1 ^ 0x12;
            ip2 = ip2 ^ 0xA4;
            ip3 = ip3 ^ 0x42;
          }
          return ip0 + '.' + ip1 + '.' + ip2 + '.' + ip3 + ':' + port;
        }
      }
      off = val + len + ((4 - (len % 4)) % 4);
    }
    return '';
  }

  /**
   * 找「直连」用的物理网络：带 INTERNET 且带 NOT_VPN 的 netHandle（wlan / 蜂窝）。
   * VPN 开启时系统默认会把本应用的 socket 路由进 tun，需要显式 bindSocket 到物理网络才能绕开。
   */
  private async pickDirectNet(): Promise<connection.NetHandle | null> {
    try {
      const nets: connection.NetHandle[] = await connection.getAllNets();
      for (let i = 0; i < nets.length; i++) {
        try {
          const caps: connection.NetCapabilities = await connection.getNetCapabilities(nets[i]);
          const nc: connection.NetCap[] = caps.networkCap ?? [];
          if (nc.indexOf(connection.NetCap.NET_CAPABILITY_NOT_VPN) >= 0 &&
            nc.indexOf(connection.NetCap.NET_CAPABILITY_INTERNET) >= 0) {
            return nets[i];
          }
        } catch (e) {
          // 单个网络查询失败忽略
        }
      }
    } catch (e) {
      // ignore
    }
    return null;
  }

  private async stunQuery(host: string, port: number): Promise<string> {
    const addrs: connection.NetAddress[] = await connection.getAddressesByName(host);
    let ip: string = '';
    for (let i = 0; i < addrs.length; i++) {
      if (addrs[i].family === 1) {
        ip = addrs[i].address;
        break;
      }
    }
    if (ip.length === 0) {
      throw new Error('没有可用的 IPv4 地址');
    }
    const sock: socket.UDPSocket = socket.constructUDPSocketInstance();
    try {
      await sock.bind({ address: '0.0.0.0', port: 0, family: 1 });
      // STUN 测试应当走「直连」：默认 socket 会跟本应用路由进 tun，再被配置里的
      // reject protocol=stun 规则丢弃（真机实测 VPN 开着时 4 个 STUN 服务器全超时）。
      // 把 socket 绑到「非 VPN 的物理网络」的 netHandle 上绕过 tun。
      try {
        const directNet: connection.NetHandle | null = await this.pickDirectNet();
        if (directNet !== null) {
          await directNet.bindSocket(sock);
        }
      } catch (e) {
        // 绑定失败就退回默认网络
      }
      const req: ArrayBuffer = new ArrayBuffer(20);
      const b: Uint8Array = new Uint8Array(req);
      b[0] = 0x00;
      b[1] = 0x01;
      b[2] = 0x00;
      b[3] = 0x00;
      b[4] = 0x21;
      b[5] = 0x12;
      b[6] = 0xA4;
      b[7] = 0x42;
      for (let i = 8; i < 20; i++) {
        b[i] = Math.floor(Math.random() * 256);
      }
      const t0: number = Date.now();
      const reply: Promise<Uint8Array> = new Promise<Uint8Array>(
        (resolve: (v: Uint8Array) => void, reject: (e: Error) => void) => {
          let timer: number = -1;
          const onReply: (info: socket.SocketMessageInfo) => void = (info: socket.SocketMessageInfo): void => {
            clearTimeout(timer);
            sock.off('message', onReply);
            resolve(new Uint8Array(info.message));
          };
          timer = setTimeout(() => {
            sock.off('message', onReply);
            reject(new Error('超时'));
          }, 4000);
          sock.on('message', onReply);
        });
      try {
        await sock.send({ data: req, address: { address: ip, port: port, family: 1 } });
      } catch (e) {
        // Close the socket to settle the pending timeout; the caller sees send's error.
        await reply.catch((_timeout: Error) => undefined);
        throw e as Error;
      }
      const res: Uint8Array = await reply;
      const rtt: number = Date.now() - t0;
      // 校验 STUN 头：Binding 成功响应 0x0101 + magic cookie + 事务 ID 必须与请求一致。
      // 旧实现把任意 UDP 回包都按 STUN 解析，网络上的无关回包会被当成公网地址显示。
      if (res.length < 20 || ((res[0] << 8) | res[1]) !== 0x0101 || res[4] !== 0x21 ||
        res[5] !== 0x12 || res[6] !== 0xA4 || res[7] !== 0x42) {
        throw new Error('不是有效的 STUN 响应');
      }
      for (let i = 8; i < 20; i++) {
        if (res[i] !== b[i]) {
          throw new Error('STUN 事务 ID 不匹配');
        }
      }
      const mapped: string = this.parseStunAddress(res);
      if (mapped.length === 0) {
        throw new Error('响应无法解析');
      }
      const at: number = mapped.lastIndexOf(':');
      // Report the mapped endpoint, not the destination port from the config.
      if (rtt >= 0) {
        this.stunText = '公网地址：' + mapped + '\n延迟：' + rtt + ' ms\n服务器：' + host + ':' + port +
          (at >= 0 ? '\n映射端口：' + mapped.substring(at + 1) : '');
      }
      if (at < 0 || mapped.substring(at + 1) === '') { throw new Error('STUN 未返回映射端口'); }
      return mapped + '|' + rtt;
    } finally {
      try {
        sock.close();
      } catch (e) {
        // ignore
      }
    }
  }

  private async runStunTest(): Promise<void> {
    if (this.stunRunning) {
      return;
    }
    this.stunRunning = true;
    this.stunText = '测试中…';
    const raw: string = this.stunServer.trim().length > 0 ? this.stunServer.trim() : 'stun.voipgate.com:3478';
    const list: string[] = [raw];
    const extra: string[] = ['stun.cloudflare.com:3478', 'stun.nextcloud.com:443', 'stun.qq.com:3478'];
    for (let i = 0; i < extra.length; i++) {
      if (list.indexOf(extra[i]) < 0) {
        list.push(extra[i]);
      }
    }
    const errors: string[] = [];
    try {
      for (let i = 0; i < list.length; i++) {
        const one: string = list[i];
        const idx: number = one.lastIndexOf(':');
        const host: string = idx > 0 ? one.substring(0, idx) : one;
        const port: number = idx > 0 ? Number(one.substring(idx + 1)) : 3478;
        this.stunText = '测试中…（' + host + '）';
        try {
        if (!Number.isInteger(port) || port < 1 || port > 65535 || host.length === 0) {
          errors.push(one + '：无效的服务器地址（应为 host:port）');
          continue;
        }
        const r: string = await this.stunQuery(host, port);
          const parts: string[] = r.split('|');
          return;
        } catch (e) {
          errors.push(host + '：' + (e as Error).message);
        }
      }
      this.stunText = '全部失败：\n' + errors.join('\n');
    } finally {
      this.stunRunning = false;
    }
  }

  @Builder
  CrashReportPage() {
    Scroll() {
      Column({ space: 12 }) {
        Text('报告').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Text(this.crashText.length === 0 ? '空' : this.crashText)
          .fontSize(13)
          .fontColor(TEXT)
          .width('100%')
          .padding(14)
          .backgroundColor(CARD)
          .borderRadius(14)
        Text('展示系统 FaultLogger 最近 20 条 JS / C++ 崩溃记录，进入页面时刷新。')
          .fontSize(12)
          .fontColor(TEXT_DIM)
          .width('100%')
      }
      .padding({ left: 20, right: 20, bottom: 20 })
    }
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  @Builder
  MemReportPage() {
    Scroll() {
      Column({ space: 12 }) {
        Text('报告').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Text('暂未接入')
          .fontSize(13)
          .fontColor(TEXT)
          .width('100%')
          .padding(14)
          .backgroundColor(CARD)
          .borderRadius(14)
        Text('当前 HarmonyOS 版尚未接入内存不足报告采集；下方开关仅保存偏好，不会限制内核内存，也不会生成报告。')
          .fontSize(12)
          .fontColor(TEXT_DIM)
          .width('100%')

        Text('设置').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column() {
          this.SubToggle('启用内存限制',
            '仅保存偏好：当前版本未向内核下发内存限制参数。', 'mem')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(14)
      }
      .padding({ left: 20, right: 20, bottom: 20 })
    }
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  @Builder
  PowerReportPage() {
    Scroll() {
      Column({ space: 12 }) {
        Text('设置').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Column() {
          this.SubToggle('启用电源报告', '仅保存偏好：当前版本不会在服务运行时生成电源报告', 'power')
        }
        .width('100%')
        .backgroundColor(CARD)
        .borderRadius(14)

        Text('报告').fontSize(13).fontColor(TEXT_DIM).width('100%')
        Text('暂未接入')
          .fontSize(13)
          .fontColor(TEXT)
          .width('100%')
          .padding(14)
          .backgroundColor(CARD)
          .borderRadius(14)
        Text('当前 HarmonyOS 版尚未接入电源报告采集；此页仅保留开关偏好。')
          .fontSize(12)
          .fontColor(TEXT_DIM)
          .width('100%')
      }
      .padding({ left: 20, right: 20, bottom: 20 })
    }
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  @Builder
  Quality() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
        .onClick(() => {
          this.showQuality = false;
        })
      Column({ space: 14 }) {
        Row() {
          Text('网络质量').fontSize(17).fontColor(TEXT)
          Blank()
          Button('关闭')
            .height(32)
            .padding({ left: 14, right: 14 })
            .fontSize(13)
            .backgroundColor(CARD_BTN)
            .fontColor(TEXT)
            .onClick(() => {
              this.showQuality = false;
            })
        }
        .width('100%')

        Text(this.qualityText)
          .fontSize(13)
          .fontColor($r('app.color.text_soft'))
          .lineHeight(22)
          .width('100%')
          .padding(12)
          .backgroundColor(CARD_INNER)
          .borderRadius(12)

        Button(this.qualityRunning ? '测试中…' : '重新测试')
          .width('100%')
          .height(44)
          .backgroundColor(ACCENT)
          .enabled(!this.qualityRunning)
          .onClick(() => {
            this.runQuality();
          })
      }
      .width('88%')
      .padding(18)
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .alignContent(Alignment.Center)
  }

  @Builder
  CreateConfig() {
    // sing-box 官方「New Profile」表单：名称 → 类型（本地/远程）→（远程时）URL + 自动更新 → 创建
    Column() {
      Column({ space: 10 }) {
        Row() {
          Text('新建配置').fontSize(17).fontColor(TEXT)
          Blank()
          Text('关闭').fontSize(14).fontColor(TEXT_DIM).onClick(() => {
            this.showCreateDialog = false;
          })
        }
        .width('100%')

        TextInput({ text: this.newConfigName, placeholder: '名称' })
          .width('100%')
          .height(48)
          .fontSize(15)
          .fontColor(TEXT)
          .placeholderColor(TEXT_DIM)
          .backgroundColor(CARD_INNER)
          .borderRadius(12)
          .onChange((v: string) => {
            this.newConfigName = v;
            this.createError = '';
            this.subError = '';
          })

        Text('类型').fontSize(11).fontColor(TEXT_DIM).width('100%')

        Row({ space: 10 }) {
          Column({ space: 3 }) {
            Text('本地').fontSize(15).fontColor(this.newConfigType === 'local' ? ACCENT : TEXT)
            Text('本机 JSON 配置').fontSize(10).fontColor(TEXT_DIM)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .padding(12)
          .borderRadius(12)
          .backgroundColor(this.newConfigType === 'local' ? $r('app.color.accent_soft') : CARD_INNER)
          .onClick(() => {
            this.newConfigType = 'local';
            this.createError = '';
            this.subError = '';
          })

          Column({ space: 3 }) {
            Text('远程').fontSize(15).fontColor(this.newConfigType === 'remote' ? ACCENT : TEXT)
            Text('订阅 URL，自动更新').fontSize(10).fontColor(TEXT_DIM)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .padding(12)
          .borderRadius(12)
          .backgroundColor(this.newConfigType === 'remote' ? $r('app.color.accent_soft') : CARD_INNER)
          .onClick(() => {
            this.newConfigType = 'remote';
            this.createError = '';
            this.subError = '';
          })
        }
        .width('100%')

        if (this.newConfigType === 'remote') {
          TextInput({ text: this.newConfigUrl, placeholder: '配置 URL（https://…）' })
            .width('100%')
            .height(48)
            .fontSize(14)
            .fontColor(TEXT)
            .placeholderColor(TEXT_DIM)
            .backgroundColor(CARD_INNER)
            .borderRadius(12)
            .onChange((v: string) => {
              this.newConfigUrl = v;
              this.createError = '';
              this.subError = '';
            })

          Row({ space: 6 }) {
            Text('自动更新间隔').fontSize(12).fontColor(TEXT_DIM)
            Blank()
            ForEach(this.intervalOptions(), (it: string) => {
              Text(it)
                .fontSize(12)
                .fontColor(this.newConfigInterval === it ? ACCENT : TEXT_DIM)
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .borderRadius(9)
                .backgroundColor(this.newConfigInterval === it ? $r('app.color.accent_soft') : CARD_INNER)
                .onClick(() => {
                  this.newConfigInterval = it;
                })
            }, (it: string) => it)
          }
          .width('100%')

          Text('节点显示为「名称/节点名」；到期后自动更新，也可在订阅管理里立即更新。')
            .fontSize(11)
            .fontColor(TEXT_DIM)
            .width('100%')
        } else {
          Text('以内置默认模板为起点创建，创建后进入 JSON 编辑器。')
            .fontSize(11)
            .fontColor(TEXT_DIM)
            .width('100%')
        }

        if (this.createError !== '' || this.subError !== '') {
          Text(this.createError !== '' ? this.createError : this.subError)
            .fontSize(12)
            .fontColor($r('app.color.danger'))
            .width('100%')
        }

        Row({ space: 12 }) {
          Button('取消')
            .layoutWeight(1)
            .height(44)
            .backgroundColor(CARD_BTN)
            .fontColor(TEXT)
            .onClick(() => {
              this.showCreateDialog = false;
            })
          Button(this.subBusy ? '创建中…' : '创建')
            .layoutWeight(1)
            .height(44)
            .backgroundColor(ACCENT)
            .enabled(!this.subBusy)
            .onClick(() => {
              this.doCreateProfile();
            })
        }
        .width('100%')
        .margin({ top: 4 })
      }
      .width('88%')
      .padding(18)
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }

  // ---------------- WARP 一键出站：对话框 + 生成 / 探测 / 落盘 ----------------

  /** 目标配置名是否已被现有配置（或订阅账本）占用；WARP 生成不得静默覆盖用户配置 */
  private warpConfigNameInUse(name: string): boolean {
    if (name.length === 0) {
      return true;
    }
    const dir: string = this.ctxDir();
    if (this.activeConfig === name || this.listConfigsIn(dir).indexOf(name) >= 0) {
      return true;
    }
    const items: SubItem[] = loadSubscriptions(dir);
    for (let i = 0; i < items.length; i++) {
      if (items[i].config === name) {
        return true;
      }
    }
    return false;
  }

  /** 对话框默认名：WARP MASQUE 已存在时自动找下一个可用名，避免一打开就撞名 */
  private uniqueWarpConfigName(): string {
    const base: string = 'WARP MASQUE';
    if (!this.warpConfigNameInUse(base + '.json')) {
      return base;
    }
    for (let i = 2; i < 1000; i++) {
      const name: string = base + ' ' + i.toString();
      if (!this.warpConfigNameInUse(name + '.json')) {
        return name;
      }
    }
    return base + ' ' + Date.now().toString();
  }

  private openWarp(): void {
    // 先告诉内核日志目录：WARP 的诊断日志（go-stderr / warp-trace）都写在这里
    try {
      this.kb().sbSetLogDir(this.ctxDir());
    } catch (e) {
      // 旧内核没有该接口时忽略
    }
    // VPN 已经开着时，注册请求会默认进 tun 卡死；先抓一次物理网卡（跳过 vpn* 接口），
    // Go 侧注册/探测的 socket 会通过 ohos_bind_socket 绑上去。
    try {
      this.kb().sbRecaptureNet();
    } catch (e) {
      // 忽略
    }
    // 注意：这里不再停服务、也不自动生成。
    // 打开对话框就断网是很糟的体验；改成用户点「生成」或「MASQUE」时才停（见 stopTunnelThenStart）。
    this.showWarp = true;
    this.warpBusy = false;
    this.warpStage = '';
    this.warpError = '';
    this.warpReady = false;
    this.warpResults = [];
    this.warpSelected = '';
    this.warpScanned = 0;
    this.warpPrivateKeyMasked = '';
    this.warpPeerKey = '';
    this.warpReservedText = '';
    this.warpAddressText = '';
    this.warpName = this.uniqueWarpConfigName();
    try {
      this.kb().sbWarpReset();
    } catch (e) {
      // 旧内核没有该接口时忽略
    }
    // 刚停掉 VPN 时隧道还没拆干净，等 1.5 秒再发注册请求
  }

  private closeWarp(): void {
    this.stopWarpPoll();
    if (this.warpDeferTimer >= 0) {
      clearTimeout(this.warpDeferTimer);
      this.warpDeferTimer = -1;
    }
    clearTimeout(this.warpTunnelTimer);
    this.warpTunnelTimer = -1;
    this.warpPollFails = 0;
    this.showWarp = false;
    this.warpBusy = false;
    this.warpStage = '';
  }

  /** 第一步：匿名注册一台 WARP 设备 */
  /**
   * 注册/探测前必须先把隧道停掉：VPN 开着时 UI 进程的请求会被默认路由卷进 tun，
   * 表现就是卡在「内核处理中…」。停完等 1.5 秒再继续。
   */
  private stopTunnelThenStart(next: () => void): void {
    const busy: boolean = this.vpnOn || this.starting || this.running;
    if (!busy) {
      next();
      return;
    }
    if (this.vpnOn || this.vpnStarting || isVpnDesired(this.filesRoot())) {
      // vpnStarting=true 时也要走 stopVpn：它会作废在途的 startVpn（vpnSession++）、
      // 取消 resume/restart 定时器并把 desired 置 false，否则 1.5 秒后 WARP 会和刚落地的 VPN 抢路由。
      this.stopVpn();
    }
    if (this.starting && !this.vpnStarting) {
      // 本地内核正在启动（startLocalKernel 的轮询循环）：作废它，免得 1.5 秒后又把 running 置回 true。
      // 还要清 starting：startLocalKernel 发现 session 不符会直接 return（不清 starting），
      // 若留着 true，startWarpMasque 的 `vpnOn || starting || running` 会一直命中、每 1.5 秒重入。
      this.kernelSession++;
      this.starting = false;
    }
    if (this.running && this.localProxyOnly) {
      try {
        this.kb().sbStop();
      } catch (e) {
        // 旧内核忽略
      }
      this.running = false;
      writeLocalProxyActive(this.filesRoot(), false);
    }
    this.statusText = '已停止';
    toast('已先停止服务，正在注册 WARP…');
    if (this.warpDeferTimer >= 0) {
      clearTimeout(this.warpDeferTimer);
    }
    this.warpDeferTimer = setTimeout(next, 1500);
  }

  /**
   * MASQUE 一键启动：注册 ECDSA 身份 → 生成 443 配置 → 启动。
   * 不需要"找端点"：MASQUE 的端点由 Cloudflare 固定分配。
   */
  private startWarpMasque(): void {
    if (this.warpBusy || this.warpDeferTimer >= 0) {
      return;
    }
    // 配置名先校验：避免跑了 7 秒注册、甚至停掉现有隧道之后，才因保留名（subscriptions 等）失败
    if (resolveWarpConfigName(this.warpName, this.warpMasqueName) === '') {
      this.warpError = '配置名称不可用：不能以 . 开头、不能含 ..，不能与保留文件（subscriptions 等）同名，且不超过 80 字';
      return;
    }
    // 同名冲突必须在停隧道/注册之前就拦截，不能覆盖已有本地配置或订阅配置
    if (this.warpConfigNameInUse(resolveWarpConfigName(this.warpName, this.warpMasqueName))) {
      this.warpError = '同名配置已存在：请换一个名称，避免覆盖现有配置';
      return;
    }
    if (this.vpnOn || this.starting || this.running) {
      this.stopTunnelThenStart(() => {
        this.warpDeferTimer = -1;
        this.startWarpMasque();
      });
      return;
    }
    this.warpError = '';
    // 优先复用已保存的身份：注册+升级约 7 秒，而 QUIC 握手只要 5 秒左右
    if (this.tryStartWarpMasqueCached()) {
      return;
    }
    this.warpBusy = true;
    this.warpStartedAt = Date.now();
    this.warpStage = '正在注册 MASQUE 身份…';
    let ret: string = '';
    try {
      ret = this.kb().sbWarpGenerateMasque();
    } catch (e) {
      this.warpBusy = false;
      this.warpStage = '';
      this.warpError = '调用内核失败：' + (e as Error).message;
      return;
    }
    if (ret !== '') {
      this.warpBusy = false;
      this.warpStage = '';
      this.warpError = ret;
      return;
    }
    this.startWarpPoll();
  }

  /** 长按 MASQUE：清掉本地身份，下次点按会重新注册（设备被回收/密钥失效时用） */
  private resetWarpMasqueIdentity(): void {
    try {
      fs.unlinkSync(this.warpMasqueIdentityPath());
      toast('已清除 MASQUE 身份，下次点击会重新注册');
    } catch (e) {
      toast('没有可清除的身份缓存');
    }
  }
  /**
   * MASQUE 启动后的连通性自检：25 秒还没通就在界面上说明原因。
   * 晚高峰运营商常对 UDP/QUIC 限速，表现就是"内核 running 但没网"。
   */
  private watchMasqueTunnel(): void {
    // 同一时刻只允许一个自检在跑：重复调用先撤掉上一次，避免多个 25 秒定时器叠加
    if (this.warpTunnelTimer >= 0) {
      clearTimeout(this.warpTunnelTimer);
    }
    // 代数：先自增再取，回调里 gen === warpTunnelGen 才说明还是本轮
    // （旧写法先取后自增，回调判断恒不相等 → 25 秒自检永远直接 return，形同虚设）
    this.warpTunnelGen++;
    const gen: number = this.warpTunnelGen;
    this.warpTunnelTimer = setTimeout(() => {
      // 代数不符说明已被新一轮自检或关闭动作取代，本次结果作废
      if (gen !== this.warpTunnelGen) {
        return;
      }
      this.warpTunnelTimer = -1;
      const localActive: boolean = this.localProxyOnly && this.running;
      if (!this.vpnOn && !localActive) {
        return;
      }
      if (this.localProxyOnly) {
        // 本机代理模式：主进程就是内核宿主，直接走 mixed-in(127.0.0.1:7890) 发一次真实请求。
        // 不能照搬 VPN 分支读扩展落盘的 proxies.json/traffic.json（本机模式不写这两份快照），
        // 也不能用 api.testDelay('warp')：sing-box Clash API 的 /proxies/{name} 只查 outbounds，
        // 不查 endpoints，WARP 是 endpoint，会必然 404 误判失败。
        const t0: number = Date.now();
        this.proxyFetch('https://www.gstatic.com/generate_204', 10000).then((len: number) => {
          if (gen !== this.warpTunnelGen || !this.localProxyOnly || !this.running) {
            return;
          }
          if (len >= 0) {
            this.warpTunnelOk = true;
            toast('MASQUE 已连通，耗时 ' + (Date.now() - t0) + ' ms');
            return;
          }
          this.warpTunnelOk = false;
          this.warpError = 'MASQUE 25 秒内未能通过本机代理连通：当前网络可能对 UDP/QUIC 限速，可切回普通节点';
          toast('MASQUE 暂未连通，可切回普通节点');
        }).catch((e: Object) => {
          if (gen !== this.warpTunnelGen || !this.localProxyOnly || !this.running) {
            return;
          }
          this.warpTunnelOk = false;
          this.warpError = 'MASQUE 本机代理连通性检测失败：' + (e as Error).message;
          toast('MASQUE 暂未连通，可切回普通节点');
        });
        return;
      }
      // VPN 模式下内核跑在扩展进程，主进程连不上 127.0.0.1:9090：
      // 原来的 api.testDelay('warp') 必然 5 秒超时后判「未连通」，等于每次都误报。
      // 改为读扩展落盘的两份数据：/proxies 里的延迟，或累计流量。
      const dir: string = this.ctxDir();
      let delay: number = 0;
      try {
        const snap = parseProxies(fs.readTextSync(dir + '/proxies.json'));
        for (let i = 0; i < snap.nodes.length; i++) {
          if (snap.nodes[i].name === 'warp') {
            delay = snap.nodes[i].delay;
            break;
          }
        }
      } catch (e) {
        delay = 0;
      }
      if (delay > 0) {
        this.warpTunnelOk = true;
        toast('MASQUE 已连通，延迟 ' + delay + ' ms');
        return;
      }
      let moved: number = 0;
      try {
        const t: Record<string, Object> =
          JSON.parse(fs.readTextSync(dir + '/traffic.json')) as Record<string, Object>;
        const up: Object | undefined = t['uploadTotal'];
        const down: Object | undefined = t['downloadTotal'];
        moved = (up === undefined ? 0 : Number(up.toString())) +
          (down === undefined ? 0 : Number(down.toString()));
      } catch (e) {
        moved = 0;
      }
      if (moved > 0) {
        this.warpTunnelOk = true;
        toast('MASQUE 已连通（已有流量）');
        return;
      }
      this.warpTunnelOk = false;
      this.warpError = 'MASQUE 25 秒内未检测到流量：可能当前网络对 UDP/QUIC 限速（晚高峰常见），也可能只是空闲；可切回普通节点';
      toast('MASQUE 暂未检测到流量，可切回普通节点');
    }, 25000);
  }
  /** MASQUE 身份缓存文件：存在就跳过 7 秒的注册流程 */
  private warpMasqueIdentityPath(): string {
    return this.ctxDir() + '/warp-masque-identity.json';
  }

  private tryStartWarpMasqueCached(): boolean {
    let raw: string = '';
    try {
      raw = fs.readTextSync(this.warpMasqueIdentityPath());
    } catch (e) {
      return false;
    }
    if (raw.length < 20) {
      return false;
    }
    let data: WarpPoll | undefined = undefined;
    try {
      data = JSON.parse(raw) as WarpPoll;
    } catch (e) {
      return false;
    }
    if (data === undefined || data.private_key === undefined || data.private_key === '' ||
      data.peer_public_key === undefined || data.peer_public_key === '') {
      return false;
    }
    // 身份放太久（>7 天）就重新注册：设备被回收或密钥失效时不会一直卡着。
    // 过期判定必须用不可变的 issued_at（缺失时回退 ts）：旧实现用每次都刷新的 ts，成了滑动窗口，永不过期
    const issuedAt: number = data.issued_at === undefined ?
      (data.ts === undefined ? 0 : data.ts) : data.issued_at;
    if (issuedAt > 0 && Date.now() - issuedAt > 7 * 24 * 3600 * 1000) {
      toast('MASQUE 身份已过期，将重新注册');
      // 过期身份必须清掉：否则新身份会继承旧 issued_at，下次进来又判过期，反复重注册
      try {
        fs.unlinkSync(this.warpMasqueIdentityPath());
      } catch (e) {
        // 清除失败不影响本次重注册
      }
      return false;
    }
    data.state = WARP_STATE_DONE;
    data.kind = 'generate-masque';
    toast('复用已保存的 MASQUE 身份，已跳过注册');
    // 缓存的密钥/端点可能已失效：配置生成或写入失败时把坏缓存丢掉，本次直接走全新注册
    if (!this.finishWarpMasque(data)) {
      try {
        fs.unlinkSync(this.warpMasqueIdentityPath());
      } catch (e) {
        // 清除失败不影响本次重试
      }
      return false;
    }
    return true;
  }

  /**
   * 按当前服务模式启动刚生成的 WARP MASQUE 配置。
   * 旧实现无论「服务模式」是否为本机代理都直接 startVpn()：
   * 本机代理会在毫无提示的情况下被切成 VPN（状态栏出现 VPN、Tailscale/代理端口让路），
   * 而界面服务模式仍显示本机代理，前后矛盾。MASQUE 配置自带 mixed 入站，两种模式都能跑，
   * 这里按用户选择分流；本机代理由 startLocalKernel 的异步状态机负责启动完成。
   */
  private startWarpMasqueService(): void {
    if (this.disposed) {
      return;
    }
    if (this.localProxyOnly) {
      this.startLocalKernel();
    } else {
      this.startVpn();
    }
    this.watchMasqueTunnel();
  }

  /** MASQUE 身份拿到后：写配置、设为激活、启动 */
  private finishWarpMasque(poll: WarpPoll): boolean {
    // 自检成功：复位 25 秒自检结果，等待下一次自检
    this.warpTunnelOk = true;
    this.warpError = '';
    this.warpBusy = false;
    this.stopWarpPoll();
    this.warpStage = '';
    const dir: string = this.ctxDir();
    let text: string = '';
    try {
      text = buildWarpMasqueConfig(poll, dir);
    } catch (e) {
      this.warpError = '生成 MASQUE 配置失败：' + (e as Error).message;
      return false;
    }
    // 配置名用对话框里的「配置名称」（warpName）：旧实现写死 warpMasqueName，
    // 用户在输入框里改名完全无效，每次都会覆盖同一个 WARP MASQUE.json。
    // 名字必须走与「新建配置/订阅」同一套校验：旧实现只替换了非法字符，
    // 填 subscriptions / vpn-active / kernel / clash-secret 等保留名会直接覆盖订阅账本、
    // 激活配置、内核指针或 Clash 密钥文件。
    const name: string = resolveWarpConfigName(this.warpName, this.warpMasqueName);
    if (name.length === 0) {
      this.warpError = '配置名称不可用：不能以 . 开头、不能含 ..，不能与保留文件（subscriptions 等）同名，且不超过 80 字';
      return false;
    }
    // 生成注册期间配置列表可能变化（用户新建/删除）：写盘前再检查一次，绝不静默覆盖
    if (this.warpConfigNameInUse(name)) {
      this.warpError = '同名配置已存在，已取消覆盖：请换一个名称';
      return false;
    }
    try {
      writeTextAtomic(dir + '/' + name, text);
    } catch (e) {
      this.warpError = '写入配置失败：' + (e as Error).message;
      return false;
    }
    // 让对话框显示当前真正在跑的 MASQUE 身份，而不是上一次 WireGuard 的残留结果
    const maskedKey: string = poll.private_key === undefined ? '' : poll.private_key;
    this.warpPrivateKeyMasked = maskedKey.length > 12 ?
      maskedKey.substring(0, 6) + '…' + maskedKey.substring(maskedKey.length - 4) : maskedKey;
    this.warpPeerKey = poll.peer_public_key === undefined ? '' : poll.peer_public_key;
    this.warpReservedText = 'MASQUE（ECDSA）';
    const masqueAddrs: string[] = [];
    if (poll.ipv4 !== undefined && poll.ipv4 !== '') {
      masqueAddrs.push(poll.ipv4);
    }
    if (poll.ipv6 !== undefined && poll.ipv6 !== '') {
      masqueAddrs.push(poll.ipv6);
    }
    this.warpAddressText = masqueAddrs.join('  ');
    if (poll.endpoint !== undefined && poll.endpoint !== '') {
      this.warpSelected = poll.endpoint;
    }
    // 字段已经填好：让 WarpCard 里的 5 个只读 WarpField 显示出来
    // （旧实现 warpReady 永远是 false，这 5 行永远不显示）
    this.warpReady = true;
    this.activeConfig = name;
    this.configName = name;
    this.refreshConfigs();
    this.saveUiSettings();
    // 存下身份，下次点「MASQUE 启动」直接复用，跳过注册。
    // issued_at 一旦写入不可变：已有缓存保留原值，否则写当前时间；ts 每次更新
    try {
      const cached: Record<string, Object> = JSON.parse(JSON.stringify(poll)) as Record<string, Object>;
      cached['ts'] = Date.now();
      let issuedAt: number = 0;
      try {
        const prevRaw: string = fs.readTextSync(this.warpMasqueIdentityPath());
        const prev: WarpPoll = JSON.parse(prevRaw) as WarpPoll;
        if (prev.issued_at !== undefined && prev.issued_at > 0) {
          issuedAt = prev.issued_at;
        }
      } catch (e) {
        issuedAt = 0;
      }
      if (issuedAt <= 0) {
        issuedAt = Date.now();
      }
      cached['issued_at'] = issuedAt;
      const idText: string = JSON.stringify(cached);
      writeTextAtomic(this.warpMasqueIdentityPath(), idText);
    } catch (e) {
      // 缓存失败不影响启动
    }
    this.showWarp = false;
    toast('已生成 ' + name.replace('.json', '') + '（MASQUE 443），正在启动…');
    // 服务还在跑/正在起时直接再 startVpn 会和扩展抢，表现为"内核刚 running 就被 onDestroy"。
    // 和 openWarp 一致：先停，等扩展退干净再起。
    if (this.vpnOn || this.starting) {
      this.stopVpn();
      // 复用带句柄的延迟定时器：页面销毁/关闭对话框时必须能取消，
      // 否则用户退出页面后 1.5 秒仍会拉起 VPN。
      if (this.warpDeferTimer >= 0) {
        clearTimeout(this.warpDeferTimer);
      }
      this.warpDeferTimer = setTimeout(() => {
        this.warpDeferTimer = -1;
        this.startWarpMasqueService();
      }, 1500);
    } else {
      this.startWarpMasqueService();
    }
    return true;
  }
  /** 第二步：对候选端点发真实 WireGuard 握手 */

  /** 用自调度的 setTimeout 链驱动轮询，不依赖页面 tick 心跳 */
  private startWarpPoll(): void {
    this.warpPolling = true;
    this.pollWarpOnce();
    this.scheduleWarpPoll();
  }

  private scheduleWarpPoll(): void {
    if (this.warpPollTimer >= 0) {
      clearTimeout(this.warpPollTimer);
    }
    this.warpPollTimer = setTimeout(() => {
      this.warpPollTimer = -1;
      if (!this.warpPolling || this.disposed) {
        return;
      }
      this.pollWarpOnce();
      if (this.warpPolling && !this.disposed) { this.scheduleWarpPoll(); }
    }, 400);
  }

  private stopWarpPoll(): void {
    this.warpPolling = false;
    if (this.warpPollTimer >= 0) {
      clearTimeout(this.warpPollTimer);
      this.warpPollTimer = -1;
    }
  }

  private pollWarpOnce(): void {
    // 超时是所有轮询路径的统一退出条件：旧实现只写在 RUNNING/IDLE 分支里，
    // 内核抛错/返回空 JSON 时永远走不到，按钮会被 warpBusy 永久禁用。
    if (this.warpStartedAt > 0 && Date.now() - this.warpStartedAt > 90000) {
      this.warpPolling = false;
      this.warpBusy = false;
      this.warpStage = '';
      this.warpError = '等待内核超时（90 秒），请重试';
      return;
    }
    let raw: string = '';
    try {
      raw = this.kb().sbWarpPoll();
    } catch (e) {
      this.warpPollFails++;
      if (this.warpPollFails >= 5) {
        this.warpPolling = false;
        this.warpBusy = false;
        this.warpStage = '';
        this.warpError = '轮询连续失败：' + (e as Error).message;
        return;
      }
      this.warpStage = '轮询失败：' + (e as Error).message;
      return;
    }
    let poll: WarpPoll | undefined = undefined;
    try {
      poll = JSON.parse(raw) as WarpPoll;
    } catch (e) {
      this.warpPollFails++;
      if (this.warpPollFails >= 5) {
        this.warpPolling = false;
        this.warpBusy = false;
        this.warpStage = '';
        this.warpError = '轮询解析连续失败';
        return;
      }
      this.warpStage = '轮询解析失败：' + raw.substring(0, 80);
      return;
    }
    this.warpPollFails = 0;
    if (poll === undefined) {
      this.warpStage = '轮询空结果';
      return;
    }
    if (poll.state === WARP_STATE_RUNNING || poll.state === WARP_STATE_IDLE) {
      // 刚提交时内核还没发布结果（缓存仍是 idle），必须继续等，不能当成已结束
      if (this.warpStartedAt > 0 && Date.now() - this.warpStartedAt > 90000) {
        this.warpPolling = false;
        this.warpBusy = false;
        this.warpStage = '';
        this.warpError = '等待内核超时（90 秒），请重试';
        return;
      }
      this.warpStage = '内核处理中…';
      return;
    }
    this.warpPolling = false;
    this.warpBusy = false;
    this.warpStage = '';
    if (poll.state === WARP_STATE_FAILED) {
      this.warpError = poll.error !== undefined && poll.error !== '' ? poll.error : 'WARP 操作失败';
      return;
    }
    if (poll.state !== WARP_STATE_DONE) {
      return;
    }
    if (poll.kind === 'generate-masque') {
      this.finishWarpMasque(poll);
    }
  }



  /** 第三步：把结果写成一份配置、设为激活配置并启动 */

  /** 把 WARP 作为出站叠加进「当前激活配置」，保留其分流规则与 DNS */

  @Builder
  WarpDialog() {    Column() {
      this.WarpCard()
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }

  @Builder
  WarpCard() {
    Column({ space: 10 }) {
      Text('WARP 一键出站')
        .fontSize(17)
        .fontColor(TEXT)
        .width('100%')
      Text('不需要 VPS、不需要登录；生成的配置会存成新配置并直接启动')
        .fontSize(11)
        .fontColor(TEXT_DIM)
        .width('100%')

      Scroll() {
        Column({ space: 10 }) {
          TextInput({ text: this.warpName, placeholder: '配置名称' })
            .width('100%')
            .height(46)
            .fontSize(15)
            .fontColor(TEXT)
            .placeholderColor(TEXT_DIM)
            .backgroundColor(CARD_INNER)
            .borderRadius(12)
            .onChange((v: string) => {
              this.warpName = v;
            })

          if (this.warpReady) {
            this.WarpField('私钥', this.warpPrivateKeyMasked)
            this.WarpField('公钥', this.warpPeerKey)
            this.WarpField('预留', this.warpReservedText)
            this.WarpField('本地地址', this.warpAddressText)
            this.WarpField('当前端点', this.warpSelected)
          }

        }
        .width('100%')
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      // 状态/错误/端点列表都放在 Scroll 外面：Scroll 内部内容变化时 ArkUI 不会重新布局，
      // 会出现"数据已更新但界面不变"的现象（实测踩过）。
      Text(this.warpStage)
        .fontSize(12)
        .fontColor(ACCENT)
        .width('100%')
      Text(this.warpError)
        .fontSize(12)
        .fontColor($r('app.color.danger'))
        .width('100%')
        .visibility(this.warpError === '' ? Visibility.None : Visibility.Visible)
      Text('可用端点 ' + this.warpResults.length + ' 个（共测 ' + this.warpScanned + ' 个），点一行选中')
        .fontSize(11)
        .fontColor(TEXT_DIM)
        .width('100%')
        .visibility(this.warpResults.length === 0 ? Visibility.None : Visibility.Visible)
      List({ space: 6 }) {
        ForEach(this.warpResults, (item: WarpEndpoint) => {
          ListItem() {
            Row() {
              Text(item.endpoint)
                .fontSize(13)
                .fontColor(this.warpSelected === item.endpoint ? ACCENT : TEXT)
              Blank()
              Text(item.rtt_ms + ' ms').fontSize(12).fontColor(TEXT_DIM)
            }
            .width('100%')
            .height(38)
            .padding({ left: 12, right: 12 })
            .borderRadius(10)
            .backgroundColor(CARD_INNER)
            .onClick(() => {
              this.warpSelected = item.endpoint;
            })
          }
        }, (item: WarpEndpoint) => item.endpoint)
      }
      .width('100%')
      .height(this.warpResults.length === 0 ? 0 : 132)
      .scrollBar(BarState.Off)

      // 鸿蒙上 WireGuard(UDP 2408) 目前发不出去包，点「生成」很容易把用户带进断网状态，
      // 这里明示推荐路径（长按 MASQUE 可重置身份）。
      Text('鸿蒙上 WireGuard(UDP) 暂不可用，已改用 MASQUE（443）')
        .fontSize(10)
        .fontColor(TEXT_DIM)
        .width('100%')
        .maxLines(2)
        .margin({ bottom: 4 })

      Button('MASQUE 启动')
        .width('100%')
        .height(46)
        .fontSize(16)
        .backgroundColor(ACCENT)
        .enabled(!this.warpBusy)
        .onClick(() => {
          this.startWarpMasque();
        })
        .gesture(LongPressGesture().onAction(() => {
          this.resetWarpMasqueIdentity();
        }))

      Row({ space: 12 }) {
        Button('取消')
          .layoutWeight(1)
          .height(42)
          .backgroundColor(CARD_BTN)
          .fontColor(TEXT)
          .onClick(() => {
            this.closeWarp();
          })
        Button('重置身份')
          .layoutWeight(1)
          .height(42)
          .fontSize(14)
          .backgroundColor(CARD_BTN)
          .fontColor(TEXT)
          .enabled(!this.warpBusy)
          .onClick(() => {
            this.resetWarpMasqueIdentity();
          })
      }
      .width('100%')
    }
    .width('88%')
    .height(560)
    .backgroundColor(CARD)
    .borderRadius(22)
    .padding(16)
  }

  @Builder
  WarpField(label: string, value: string) {
    Column({ space: 3 }) {
      Text(label).fontSize(11).fontColor(TEXT_DIM).width('100%')
      Text(value.length > 0 ? value : '—')
        .fontSize(12)
        .fontColor(TEXT)
        .width('100%')
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .backgroundColor(CARD_INNER)
    .borderRadius(10)
  }

  @Builder
  DashSettings() {
    Column() {
      Column({ space: 6 }) {
        Row() {
          Text('仪表项').fontSize(17).fontColor(TEXT)
          Blank()
          Text('完成').fontSize(14).fontColor(ACCENT).onClick(() => {
            this.showDashSettings = false;
            this.saveDash();
          })
        }
        .width('100%')
        .padding({ bottom: 6 })

        Row({ space: 14 }) {
          this.Icon($r('app.media.ic_config_a'), 19, 1)
          Text('配置').fontSize(16).fontColor(TEXT)
          Blank()
          Text('始终显示').fontSize(12).fontColor(TEXT_DIM)
        }
        .width('100%')
        .height(52)
        .padding({ left: 14, right: 14 })
        .borderRadius(12)
        .backgroundColor(CARD_INNER)

        this.DashToggle($r('app.media.ic_upload_a'), '上传', 1)
        this.DashToggle($r('app.media.ic_download_a'), '下载', 2)
        this.DashToggle($r('app.media.ic_debug_a'), '调试', 3)
        this.DashToggle($r('app.media.ic_link_a'), '连接', 4)
        this.DashToggle($r('app.media.ic_mode_a'), 'Clash 模式', 5)
      }
      .width('92%')
      .padding(16)
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }

  @Builder
  DashToggle(img: Resource, label: string, key: number) {
    Row({ space: 14 }) {
      this.Icon(img, 19, 1)
      Text(label).fontSize(16).fontColor(TEXT)
      Blank()
      this.SwitchDot(key)
    }
    .width('100%')
    .height(52)
    .padding({ left: 14, right: 14 })
    .borderRadius(12)
    .backgroundColor(CARD_INNER)
  }

  @Builder
  ConfigList() {
    // sing-box 官方 Profiles 页风格：整页列表 + 卡片（名称 / 类型 / 更新时间 / 操作图标）
    Column() {
      Row({ space: 4 }) {
        Text('‹')
          .fontSize(28)
          .fontColor(TEXT)
          .width(36)
          .height(36)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.showConfigList = false;
          })
        Text('配置')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(TEXT)
        Blank()
        Text('＋')
          .fontSize(22)
          .fontColor(TEXT)
          .width(40)
          .height(40)
          .textAlign(TextAlign.Center)
          .borderRadius(12)
          .backgroundColor(CARD_BTN)
          .onClick(() => {
            this.showConfigList = false;
            this.createConfig();
          })
      }
      .width('100%')
      .padding({ left: 14, right: 16, top: 12, bottom: 8 })

      Scroll() {
        Column({ space: 12 }) {
          if (this.configs.length === 0) {
            Text('无配置')
              .fontSize(14)
              .fontColor(TEXT_DIM)
              .width('100%')
              .height(120)
              .textAlign(TextAlign.Center)
          }

          ForEach(this.configs, (name: string) => {
            Column({ space: 8 }) {
              Row({ space: 8 }) {
                Text(name.replace('.json', ''))
                  .fontSize(17)
                  .fontColor(TEXT)
                  .layoutWeight(1)
                  .maxLines(1)
                if (this.activeConfig === name) {
                  Text('已启用')
                    .fontSize(10)
                    .fontColor(ACCENT)
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .backgroundColor($r('app.color.accent_soft'))
                    .borderRadius(8)
                }
                if (this.configIsRemote(name)) {
                  Text('远程')
                    .fontSize(10)
                    .fontColor(TEXT_DIM)
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .backgroundColor(CARD_BTN)
                    .borderRadius(8)
                } else {
                  Text('本地')
                    .fontSize(10)
                    .fontColor(TEXT_DIM)
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .backgroundColor(CARD_BTN)
                    .borderRadius(8)
                }
              }
              .width('100%')
              .onClick(() => {
                this.selectConfig(name);
              })

              Text(this.configMeta(name))
                .fontSize(11)
                .fontColor(TEXT_DIM)
                .width('100%')
                .maxLines(1)
                .onClick(() => {
                  this.selectConfig(name);
                })

              Row({ space: 6 }) {
                Blank()
                Row() {
                  this.Icon($r('app.media.ic_edit'), 18, 0.85)
                }
                .width(40)
                .height(34)
                .justifyContent(FlexAlign.Center)
                .borderRadius(10)
                .backgroundColor(CARD_BTN)
                .onClick(() => {
                  this.editConfigFile(name);
                })

                if (this.configIsRemote(name)) {
                  Row() {
                    this.Icon($r('app.media.ic_swap'), 18, 0.85)
                  }
                  .width(40)
                  .height(34)
                  .justifyContent(FlexAlign.Center)
                  .borderRadius(10)
                  .backgroundColor(CARD_BTN)
                  .onClick(() => {
                    this.refreshConfigByName(name);
                  })
                }

                Row() {
                  this.Icon($r('app.media.ic_share'), 18, 0.85)
                }
                .width(40)
                .height(34)
                .justifyContent(FlexAlign.Center)
                .borderRadius(10)
                .backgroundColor(CARD_BTN)
                .onClick(() => {
                  this.shareConfigFile(name);
                })

                Row() {
                  this.Icon($r('app.media.ic_trash'), 18, 0.85)
                }
                .width(40)
                .height(34)
                .justifyContent(FlexAlign.Center)
                .borderRadius(10)
                .backgroundColor(CARD_BTN)
                .onClick(() => {
                  this.deleteConfigFile(name);
                })
              }
              .width('100%')
            }
            .width('100%')
            .padding(14)
            .borderRadius(16)
            .backgroundColor(this.activeConfig === name ? $r('app.color.selected_bg') : CARD)
            .onClick(() => {
              this.selectConfig(name);
            })
          }, (name: string) => name)

          // 官方之外的入口（导入 / 订阅管理）收在列表底部
          Row({ space: 12 }) {
            this.Icon($r('app.media.ic_upload'), 18, 0.8)
            Text('从文件导入配置').fontSize(15).fontColor(TEXT)
            Blank()
            Image($r('app.media.ic_chevron')).width(13).height(13).opacity(0.3)
          }
          .width('100%')
          .height(52)
          .padding({ left: 14, right: 14 })
          .borderRadius(14)
          .backgroundColor(CARD)
          .onClick(() => {
            this.showConfigList = false;
            this.importConfig();
          })

          Row({ space: 12 }) {
            this.Icon($r('app.media.ic_link'), 18, 0.8)
            Text('订阅管理（用量 / 更新）').fontSize(15).fontColor(TEXT)
            Blank()
            Image($r('app.media.ic_chevron')).width(13).height(13).opacity(0.3)
          }
          .width('100%')
          .height(52)
          .padding({ left: 14, right: 14 })
          .borderRadius(14)
          .backgroundColor(CARD)
          .onClick(() => {
            this.showConfigList = false;
            this.openSubscriptions();
          })

          Row({ space: 12 }) {
            this.Icon($r('app.media.ic_upload'), 18, 0.8)
            Text('导入 OpenVPN（.ovpn）').fontSize(15).fontColor(TEXT)
            Blank()
            Image($r('app.media.ic_chevron')).width(13).height(13).opacity(0.3)
          }
          .width('100%')
          .height(52)
          .padding({ left: 14, right: 14 })
          .borderRadius(14)
          .backgroundColor(CARD)
          .onClick(() => {
            this.showConfigList = false;
            this.openOvpnDialog();
          })
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 24 })
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(BG)
  }

  @Builder
  DeleteConfirm() {
    Column() {
      Column({ space: 14 }) {
        Text('删除配置').fontSize(17).fontColor(TEXT)
        Text('确定要删除「' + this.pendingDelete.replace('.json', '') + '」吗？删除后不可恢复。')
          .fontSize(13)
          .fontColor(TEXT_DIM)
          .width('100%')
        Row({ space: 12 }) {
          Button('取消')
            .layoutWeight(1)
            .height(44)
            .backgroundColor(CARD_BTN)
            .fontColor(TEXT)
            .onClick(() => {
              this.pendingDelete = '';
            })
          Button('删除')
            .layoutWeight(1)
            .height(44)
            .backgroundColor($r('app.color.danger'))
            .onClick(() => {
              this.confirmDelete();
            })
        }
        .width('100%')
      }
      .width('88%')
      .padding(18)
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }

  @Builder
  ConfigMenu() {
    Column() {
      Column({ space: 0 }) {
        Text('配置')
          .fontSize(17)
          .fontColor(TEXT)
          .padding({ top: 18, bottom: 14 })

        Row({ space: 14 }) {
          Image($r('app.media.ic_share')).width(19).height(19).rotate({ angle: 180 }).opacity(0.9)
          Column({ space: 3 }) {
            Text('导入配置文件').fontSize(16).fontColor(TEXT)
            Text('从文件管理器选择 .json').fontSize(11).fontColor(TEXT_DIM)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          Image($r('app.media.ic_chevron')).width(15).height(15).opacity(0.35)
        }
        .width('100%')
        .height(64)
        .padding({ left: 16, right: 16 })
        .borderRadius(14)
        .backgroundColor(CARD_INNER)
        .onClick(() => {
          this.showConfigPanel = false;
          this.importConfig();
        })

        Row({ space: 14 }) {
          Image($r('app.media.ic_edit')).width(19).height(19).opacity(0.9)
          Column({ space: 3 }) {
            Text('手动创建').fontSize(16).fontColor(TEXT)
            Text('从空白模板开始编辑').fontSize(11).fontColor(TEXT_DIM)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          Image($r('app.media.ic_chevron')).width(15).height(15).opacity(0.35)
        }
        .width('100%')
        .height(64)
        .padding({ left: 16, right: 16 })
        .borderRadius(14)
        .backgroundColor(CARD_INNER)
        .margin({ top: 8 })
        .onClick(() => {
          this.showConfigPanel = false;
          this.createConfig();
        })

        Row({ space: 14 }) {
          Image($r('app.media.ic_link_a')).width(19).height(19).opacity(0.9)
          Column({ space: 3 }) {
            Text('订阅链接').fontSize(16).fontColor(TEXT)
            Text('粘贴机场订阅，内核自动拉取并更新').fontSize(11).fontColor(TEXT_DIM)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          Image($r('app.media.ic_chevron')).width(15).height(15).opacity(0.35)
        }
        .width('100%')
        .height(64)
        .padding({ left: 16, right: 16 })
        .borderRadius(14)
        .backgroundColor(CARD_INNER)
        .margin({ top: 8 })
        .onClick(() => {
          this.showConfigPanel = false;
          this.openSubscriptions();
        })

        Row({ space: 14 }) {
          Image($r('app.media.ic_upload')).width(19).height(19).opacity(0.9)
          Column({ space: 3 }) {
            Text('OpenVPN（.ovpn 链接）').fontSize(16).fontColor(TEXT)
            Text('粘贴 .ovpn 链接，下载后自动转成配置').fontSize(11).fontColor(TEXT_DIM)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          Image($r('app.media.ic_chevron')).width(15).height(15).opacity(0.35)
        }
        .width('100%')
        .height(64)
        .padding({ left: 16, right: 16 })
        .borderRadius(14)
        .backgroundColor(CARD_INNER)
        .margin({ top: 8 })
        .onClick(() => {
          this.showConfigPanel = false;
          this.openOvpnDialog();
        })

        Button('取消')
          .width('100%')
          .height(46)
          .margin({ top: 14 })
          .backgroundColor(CARD_BTN)
          .fontColor(TEXT)
          .onClick(() => {
            this.showConfigPanel = false;
          })
      }
      .width('92%')
      .padding({ left: 16, right: 16, bottom: 16 })
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }

  // ---------------- OpenVPN (.ovpn) 下载导入 ----------------

  @Builder
  OvpnDialog() {
    Column() {
      Column({ space: 10 }) {
        Row() {
          Text('导入 OpenVPN（.ovpn）').fontSize(17).fontColor(TEXT)
          Blank()
          Text('关闭').fontSize(14).fontColor(TEXT_DIM).onClick(() => {
            if (!this.ovpnBusy) {
              this.showOvpnDialog = false;
            }
          })
        }
        .width('100%')

        Text('粘贴 .ovpn 文件的下载链接（VPN Gate 页面上的「OpenVPN 配置文件」链接也行）。下载后自动转换成 sing-box 配置。')
          .fontSize(12).fontColor(TEXT_DIM).width('100%')

        TextInput({ text: this.ovpnUrl, placeholder: 'https://…/config.ovpn' })
          .width('100%').height(48).fontSize(14).fontColor(TEXT).placeholderColor(TEXT_DIM)
          .backgroundColor(CARD_INNER).borderRadius(12)
          .onChange((v: string) => {
            this.ovpnUrl = v;
            this.ovpnError = '';
          })

        Row({ space: 8 }) {
          TextInput({ text: this.ovpnUser, placeholder: '用户名（可选）' })
            .layoutWeight(1).height(44).fontSize(13).fontColor(TEXT).placeholderColor(TEXT_DIM)
            .backgroundColor(CARD_INNER).borderRadius(12)
            .onChange((v: string) => {
              this.ovpnUser = v;
              this.ovpnError = '';
            })
          TextInput({ text: this.ovpnPass, placeholder: '密码（可选）' })
            .layoutWeight(1).height(44).fontSize(13).fontColor(TEXT).placeholderColor(TEXT_DIM)
            .type(InputType.Password)
            .backgroundColor(CARD_INNER).borderRadius(12)
            .onChange((v: string) => {
              this.ovpnPass = v;
              this.ovpnError = '';
            })
        }
        .width('100%')

        Text('VPN Gate 的配置会自动用公开账号 vpn / vpn；其它需要认证的服务请在上面填写。')
          .fontSize(11).fontColor(TEXT_DIM).width('100%')

        if (this.ovpnError !== '') {
          Text(this.ovpnError).fontSize(12).fontColor($r('app.color.danger')).width('100%')
        }

        Button('选择本地 .ovpn 文件')
          .width('100%')
          .height(42)
          .backgroundColor(CARD_BTN)
          .fontColor(TEXT)
          .enabled(!this.ovpnBusy)
          .onClick(() => {
            this.ovpnPickFile();
          })

        Row({ space: 10 }) {
          Button('取消')
            .layoutWeight(1)
            .height(44)
            .backgroundColor(CARD_BTN)
            .fontColor(TEXT)
            .enabled(!this.ovpnBusy)
            .onClick(() => {
              if (!this.ovpnBusy) {
                this.showOvpnDialog = false;
              }
            })
          Button(this.ovpnBusy ? '下载中…' : '下载并导入')
            .layoutWeight(1)
            .height(44)
            .backgroundColor(ACCENT)
            .enabled(!this.ovpnBusy)
            .onClick(() => {
              this.ovpnDownloadAndImport();
            })
        }
        .width('100%')
      }
      .width('88%')
      .padding(18)
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }

  // ---------------- 内存详情 ----------------
  private mbText(kb: number): string {
    if (kb <= 0) {
      return '—';
    }
    const mb: number = kb / 1024;
    return mb >= 100 ? mb.toFixed(0) + ' MB' : mb.toFixed(1) + ' MB';
  }

  private memShare(rssKb: number): number {
    if (this.memTotalKb <= 0) {
      return 0;
    }
    const pct: number = (rssKb / this.memTotalKb) * 100;
    return pct > 100 ? 100 : pct;
  }

  private loadMemTop(): void {
    if (this.memTopLoading) {
      return;
    }
    this.memTopLoading = true;
    // 先让「读取中…」渲染一帧，再做同步的 /proc 扫描：hidebug.getPss() 读 smaps_rollup、
    // sbMemTop() 遍历 /proc/*，直接同步执行会把这次 UI 刷新卡住。
    setTimeout(() => {
      if (this.disposed) {
        this.memTopLoading = false;
        return;
      }
      try {
        this.selfPssKb = Number(hidebug.getPss());
        const text: string = this.kb().sbMemTop();
        const lines: string[] = text.split('\n');
        const procs: MemProc[] = [];
        for (let i = 0; i < lines.length; i++) {
          const line: string = lines[i].trim();
          if (line.length === 0) {
            continue;
          }
          const parts: string[] = line.split('\t');
          if (parts.length < 2) {
            continue;
          }
          const key: string = parts[0];
          const val: number = Number(parts[1]);
          if (key === 'total') {
            this.memTotalKb = val;
          } else if (key === 'free') {
            this.memFreeKb = val;
          } else if (key === 'avail') {
            this.memAvailKb = val;
          } else if (key === 'cached') {
            this.memCachedKb = val;
          } else if (key === 'swapTotal') {
            this.memSwapTotalKb = val;
          } else if (key === 'swapFree') {
            this.memSwapFreeKb = val;
          } else if (key === 'scanned') {
            this.memScanned = val;
          } else if (key === 'readable') {
            this.memReadable = val;
          } else if (key === 'proc' && parts.length >= 4) {
            procs.push({ name: parts[3], pid: Number(parts[2]), rssKb: val });
          }
        }
        this.memTopProcs = procs;
      } catch (e) {
        toast('读取内存失败：' + (e as Error).message);
      } finally {
        this.memTopLoading = false;
      }
    }, 30);
  }

  @Builder
  MemTopPage() {
    Scroll() {
      Column({ space: 12 }) {
        Column() {
          // 注意：这里不能再用 SubValueRow(label, value) —— @Builder 按值传参不会随 @State 刷新
          // （真机实测：日志里 total=7797500 已读到了，界面仍全是「—」）。内联 Row 让 Text 直接绑 @State。
          Row({ space: 10 }) {
            Text('总内存').fontSize(15).fontColor(TEXT)
            Blank()
            Text(this.mbText(this.memTotalKb)).fontSize(14).fontColor(TEXT_DIM)
          }
          .width('100%')
          .height(54)
          .padding({ left: 14, right: 14 })
          this.Hairline()
          Row({ space: 10 }) {
            Text('可用').fontSize(15).fontColor(TEXT)
            Blank()
            Text(this.mbText(this.memAvailKb)).fontSize(14).fontColor(TEXT_DIM)
          }
          .width('100%')
          .height(54)
          .padding({ left: 14, right: 14 })
          this.Hairline()
          Row({ space: 10 }) {
            Text('空闲').fontSize(15).fontColor(TEXT)
            Blank()
            Text(this.mbText(this.memFreeKb)).fontSize(14).fontColor(TEXT_DIM)
          }
          .width('100%')
          .height(54)
          .padding({ left: 14, right: 14 })
          this.Hairline()
          Row({ space: 10 }) {
            Text('页缓存（可回收）').fontSize(15).fontColor(TEXT)
            Blank()
            Text(this.mbText(this.memCachedKb)).fontSize(14).fontColor(TEXT_DIM)
          }
          .width('100%')
          .height(54)
          .padding({ left: 14, right: 14 })
          this.Hairline()
          Row({ space: 10 }) {
            Text('Swap 已用').fontSize(15).fontColor(TEXT)
            Blank()
            Text(this.mbText(this.memSwapTotalKb - this.memSwapFreeKb)).fontSize(14).fontColor(TEXT_DIM)
          }
          .width('100%')
          .height(54)
          .padding({ left: 14, right: 14 })
          this.Hairline()
          Row({ space: 10 }) {
            Text('界面进程 PSS').fontSize(15).fontColor(TEXT)
            Blank()
            Text(this.mbText(this.selfPssKb)).fontSize(14).fontColor(TEXT_DIM)
          }
          .width('100%')
          .height(54)
          .padding({ left: 14, right: 14 })
          this.Hairline()
          Row({ space: 10 }) {
            Text('内核进程 PSS').fontSize(15).fontColor(TEXT)
            Blank()
            Text(!(this.running || this.vpnOn || this.starting) ? '未运行'
              : (this.kernelPssMB > 0 ? this.kernelPssMB + ' MB' : '—')).fontSize(14).fontColor(TEXT_DIM)
          }
          .width('100%')
          .height(54)
          .padding({ left: 14, right: 14 })
          this.Hairline()
          Row({ space: 10 }) {
            Text('内核进程 RSS').fontSize(15).fontColor(TEXT)
            Blank()
            // 旧实现这里读 appRssMB：VPN 模式下内核在扩展进程，会误把界面进程 RSS 当内核 RSS。
            // 内核 RSS 在本地模式/ VPN 模式都由 memMB 提供（本地与界面同进程，VPN 来自 traffic.json rssKb）。
            Text(!(this.running || this.vpnOn || this.starting) ? '未运行'
              : (this.memMB > 0 ? this.memMB + ' MB' : '—')).fontSize(14).fontColor(TEXT_DIM)
          }
          .width('100%')
          .height(54)
          .padding({ left: 14, right: 14 })
        }
        .width('92%')
        .padding({ left: 6, right: 6 })
        .backgroundColor(CARD)
        .borderRadius(22)

        Row({ space: 8 }) {
          // sbMemTop 扫描 /proc 返回系统进程 RSS 前 25 名（含本应用），不是「本应用的进程列表」
          Text('系统进程 RSS 排行（前 25）').fontSize(13).fontColor(TEXT_DIM).layoutWeight(1)
          Text(this.memTopLoading ? '读取中…' : '刷新')
            .fontSize(13)
            .fontColor(ACCENT)
            .onClick(() => {
              this.loadMemTop();
            })
        }
        .width('92%')
        .padding({ left: 4, right: 4 })


        if (this.memTopProcs.length === 0) {
          Text('暂无数据：系统限制了 /proc 访问')
            .fontSize(13)
            .fontColor(TEXT_DIM)
            .width('92%')
            .height(90)
            .textAlign(TextAlign.Center)
        }

        ForEach(this.memTopProcs, (item: MemProc, index: number) => {
          Column({ space: 5 }) {
            Row({ space: 8 }) {
              Text('' + (index + 1)).fontSize(12).fontColor(TEXT_DIM).width(22)
              Text(item.name)
                .fontSize(14)
                .fontColor(TEXT)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.mbText(item.rssKb)).fontSize(13).fontColor(TEXT_DIM)
            }
            .width('100%')

            Progress({ value: this.memShare(item.rssKb), total: 100, type: ProgressType.Linear })
              .width('100%')
              .height(4)
              .color(ACCENT)
          }
          .width('92%')
          .padding(12)
          .borderRadius(12)
          .backgroundColor(CARD_INNER)
        }, (item: MemProc) => item.pid + '-' + item.name)
      }
      .width('100%')
      .padding({ top: 8, bottom: 24 })
    }
    .width('100%')
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }
  @Builder
  SubscriptionsPage() {
    Scroll() {
      Column({ space: 12 }) {
        Column({ space: 8 }) {
          if (this.subs.length === 0) {
            Text('还没有订阅').fontSize(15).fontColor(TEXT).width('100%')
            Text('添加机场订阅链接后，节点由内核拉取、按间隔自动更新。支持 base64 节点列表、Clash YAML、sing-box JSON、SIP008。')
              .fontSize(12)
              .fontColor(TEXT_DIM)
              .width('100%')
          }
          ForEach(this.subs, (item: SubItem, index: number) => {
            Column({ space: 8 }) {
              Row({ space: 8 }) {
                Text(item.name).fontSize(16).fontColor(TEXT).layoutWeight(1).maxLines(1)
                Text(item.config === this.activeConfig ? '使用中' : '')
                  .fontSize(11)
                  .fontColor(ACCENT)
              }
              .width('100%')

              Select([{ value: '节点订阅' }, { value: '完整配置订阅' }])
                .selected(item.mode === 'full' ? 1 : 0).value(item.mode === 'full' ? '完整配置订阅' : '节点订阅')
                .enabled(!this.subBusy)
                .onSelect((index: number) => { this.updateSubscription(item, index === 1 ? 'full' : 'nodes'); })

              Text(item.url)
                .fontSize(11)
                .fontColor(TEXT_DIM)
                .width('100%')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })

              if (index < this.subUsage.length && this.subUsage[index].length > 0) {
                Text(this.subUsage[index]).fontSize(11).fontColor(TEXT_DIM).width('100%')
              }

              Row({ space: 8 }) {
                Button('启用')
                  .fontSize(12)
                  .height(32)
                  .layoutWeight(1)
                  .backgroundColor(CARD_BTN)
                  .fontColor(TEXT)
                  .onClick(() => {
                    this.applySubscription(item);
                  })
                Button('立即更新')
                  .fontSize(12)
                  .height(32)
                  .layoutWeight(1)
                  .backgroundColor(CARD_BTN)
                  .fontColor(TEXT)
                  .onClick(() => {
                    this.updateSubscription(item);
                  })
                Button('删除')
                  .fontSize(12)
                  .height(32)
                  .layoutWeight(1)
                  .backgroundColor(CARD_BTN)
                  .fontColor($r('app.color.danger'))
                  .onClick(() => {
                    this.removeSubscription(item);
                  })
              }
              .width('100%')
            }
            .width('100%')
            .padding(14)
            .borderRadius(14)
            .backgroundColor(CARD_INNER)
          }, (item: SubItem) => item.name)
        }
        .width('92%')
        .padding(16)
        .borderRadius(22)
        .backgroundColor(CARD)

        Button('＋ 添加订阅')
          .width('92%')
          .height(46)
          .backgroundColor(ACCENT)
          .onClick(() => {
            this.openSubDialog();
          })
      }
      .width('100%')
      .padding({ top: 8, bottom: 24 })
    }
    .width('100%')
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  @Builder
  SubDialog() {
    Column() {
      Column({ space: 12 }) {
        Text('添加订阅').fontSize(17).fontColor(TEXT).width('100%')

        TextInput({ text: this.subUrl, placeholder: '订阅链接 https://…' })
          .width('100%')
          .height(48)
          .fontSize(14)
          .fontColor(TEXT)
          .placeholderColor(TEXT_DIM)
          .backgroundColor(CARD_INNER)
          .borderRadius(12)
          .onChange((v: string) => {
            this.subUrl = v;
            this.subError = '';
          })

        TextInput({ text: this.subName, placeholder: '名称（留空自动命名）' })
          .width('100%')
          .height(48)
          .fontSize(14)
          .fontColor(TEXT)
          .placeholderColor(TEXT_DIM)
          .backgroundColor(CARD_INNER)
          .borderRadius(12)
          .onChange((v: string) => {
            this.subName = v;
            this.subError = '';
          })

        Select([{ value: '节点订阅' }, { value: '完整配置订阅' }])
          .selected(this.subMode === 'full' ? 1 : 0).value(this.subMode === 'full' ? '完整配置订阅' : '节点订阅')
          .onSelect((index: number) => { this.subMode = index === 1 ? 'full' : 'nodes'; })
        Text(this.subMode === 'full' ? '保留 sing-box JSON 中的端点、DNS 和路由，更新后重启生效。' : '只导入节点，继续使用应用现有分流模板。')
          .fontSize(12).fontColor(TEXT_DIM).width('100%')

        if (this.subError !== '') {
          Text(this.subError).fontSize(12).fontColor($r('app.color.danger')).width('100%')
        }

        Text(this.subMode === 'full' ? '完整配置由应用更新，不套用节点模板。' : '节点显示为「名称/节点名」；内核按 24h 自动更新，可在订阅页立即更新。')
          .fontSize(11)
          .fontColor(TEXT_DIM)
          .width('100%')

        Row({ space: 12 }) {
          Button('取消')
            .layoutWeight(1)
            .height(44)
            .backgroundColor(CARD_BTN)
            .fontColor(TEXT)
            .onClick(() => {
              this.showSubDialog = false;
            })
          Button('添加')
            .layoutWeight(1)
            .height(44)
            .backgroundColor(ACCENT)
            .onClick(() => {
              this.doAddSubscription();
            })
        }
        .width('100%')
      }
      .width('88%')
      .padding(18)
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }

  @Builder
  Picker() {
    Column() {
      Column({ space: 0 }) {
        Text('选择 ' + this.pickerGroup)
          .fontSize(16)
          .fontColor(TEXT)
          .padding(16)
        List({ space: 2 }) {
          ForEach(this.pickerItems, (name: string) => {
            ListItem() {
              Text(name)
                .fontSize(15)
                .fontColor(TEXT)
                .width('100%')
                .padding(14)
                .onClick(() => {
                  this.showPicker = false;
                  this.applySelection(this.pickerGroup, name);
                })
            }
          }, (name: string) => name)
        }
        .height(340)
        Button('取消')
          .width('100%')
          .height(44)
          .backgroundColor(CARD_INNER)
          .fontColor(TEXT)
          .onClick(() => {
            this.showPicker = false;
          })
      }
      .width('86%')
      .backgroundColor(CARD)
      .borderRadius(20)
      .padding({ bottom: 12 })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }

  @Builder
  Editor() {
    // sing-box 官方 Profile「Edit Content」风格：全屏编辑页 + 顶栏（返回 / 格式化 / 保存）
    // + 实时 JSON 校验状态 + 行数/字符数。
    Column() {
      Row({ space: 4 }) {
        Text('‹')
          .fontSize(28)
          .fontColor(TEXT)
          .width(34)
          .height(36)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.showEditor = false;
          })
        Text('编辑配置')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(TEXT)
        Blank()
        Text('格式化')
          .fontSize(13)
          .fontColor(ACCENT)
          .padding({ left: 8, right: 8, top: 8, bottom: 8 })
          .onClick(() => {
            this.formatEditorText();
          })
        Text('保存')
          .fontSize(13)
          .fontColor(Color.White)
          .padding({ left: 14, right: 14, top: 8, bottom: 8 })
          .borderRadius(10)
          .backgroundColor(ACCENT)
          .onClick(() => {
            this.saveConfig();
          })
      }
      .width('100%')
      .padding({ top: 10, bottom: 8 })

      Row({ space: 8 }) {
        Text(this.editingFile)
          .fontSize(12)
          .fontColor(TEXT_DIM)
          .maxLines(1)
          .layoutWeight(1)
        if (this.configIsRemote(this.editingFile)) {
          Text('远程')
            .fontSize(10)
            .fontColor(ACCENT)
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .backgroundColor($r('app.color.accent_soft'))
            .borderRadius(8)
        } else {
          Text('本地')
            .fontSize(10)
            .fontColor(TEXT_DIM)
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .backgroundColor(CARD_BTN)
            .borderRadius(8)
        }
        Text(this.editorLineCount() + ' 行')
          .fontSize(11)
          .fontColor(TEXT_DIM)
      }
      .width('100%')
      .padding({ left: 2, right: 2, bottom: 8 })

      TextArea({ text: this.editorText, placeholder: '在此编辑 sing-box JSON 配置…' })
        .width('100%')
        .layoutWeight(1)
        .fontSize(12)
        .fontFamily('monospace')
        .fontColor(TEXT)
        .placeholderColor(TEXT_DIM)
        .backgroundColor($r('app.color.input_bg'))
        .borderRadius(12)
        .padding(12)
        .copyOption(CopyOptions.LocalDevice)
        .onChange((v: string) => {
          this.editorText = v;
          this.refreshEditorError();
        })

      Row({ space: 8 }) {
        if (this.editorError.length === 0) {
          Text('● JSON 有效')
            .fontSize(11)
            .fontColor($r('app.color.delay_good'))
        } else {
          Text('● JSON 有误：' + this.editorError)
            .fontSize(11)
            .fontColor($r('app.color.danger'))
            .maxLines(1)
            .layoutWeight(1)
        }
        Blank()
        Text(this.editorText.length + ' 字符')
          .fontSize(11)
          .fontColor(TEXT_DIM)
      }
      .width('100%')
      .padding({ top: 8, bottom: 8 })

      Row({ space: 12 }) {
        Button('重置为默认内容')
          .layoutWeight(1)
          .height(44)
          .backgroundColor(CARD_BTN)
          .fontColor(TEXT)
          .onClick(() => {
            this.restoreDefaultConfig();
          })
        Button('保存')
          .layoutWeight(1)
          .height(44)
          .backgroundColor(ACCENT)
          .onClick(() => {
            this.saveConfig();
          })
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 8, bottom: 14 })
    .backgroundColor(BG)
  }

  @Builder
  Conns() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
        .onClick(() => {
          this.showConns = false;
        })
      Column({ space: 8 }) {
        Row() {
          Text('连接（' + this.connList.length + '）').fontSize(17).fontColor(TEXT)
          Blank()
          Text('刷新').fontSize(14).fontColor(ACCENT).margin({ right: 16 }).onClick(() => {
            this.openConns();
          })
          Text('关闭').fontSize(14).fontColor(TEXT_DIM).onClick(() => {
            this.showConns = false;
          })
        }
        .width('100%')

        Text((this.connUpdatedAt.length > 0 ? '更新 ' + this.connUpdatedAt : '') +
          ' · 内核累计 ↑' + this.formatSize(this.tunUpTotal) + ' ↓' + this.formatSize(this.tunDownTotal))
          .fontSize(10)
          .fontColor(TEXT_DIM)
          .width('100%')

        if (this.connList.length === 0) {
          Text('暂无连接\n（启动服务前已建立的长连接不会进入 TUN，仍走直连）')
            .fontSize(14)
            .fontColor(TEXT_DIM)
            .height(140)
            .width('100%')
            .textAlign(TextAlign.Center)
        } else {
          List({ space: 6 }) {
            ForEach(this.connList, (item: ConnDetail) => {
              ListItem() {
                Column({ space: 4 }) {
                  Text(item.host).fontSize(13).fontColor(TEXT).maxLines(1)
                  Row() {
                    Text(item.chain).fontSize(11).fontColor(TEXT_DIM).layoutWeight(1).maxLines(1)
                    Text(this.formatSize(item.upload) + ' ↑ / ' + this.formatSize(item.download) + ' ↓')
                      .fontSize(11)
                      .fontColor(TEXT_DIM)
                    Image($r('app.media.ic_chevron')).width(12).height(12).opacity(0.35).margin({ left: 4 })
                  }
                  .width('100%')
                }
                .width('100%')
                .padding(10)
                .backgroundColor(CARD_INNER)
                .borderRadius(10)
                .onClick(() => {
                  this.connDetail = item;
                  this.showConns = false;
                  this.showConnDetail = true;
                })
              }
            }, (item: ConnDetail) => item.id + '|' + item.host + item.chain)
          }
          .height(400)
          .scrollBar(BarState.Off)
        }
      }
      .width('92%')
      .padding(16)
      .backgroundColor(CARD)
      .borderRadius(20)
    }
    .width('100%')
    .height('100%')
    .alignContent(Alignment.Center)
  }

  @Builder
  ConnDetailPanel() {
    Column() {
      Column({ space: 12 }) {
        Row() {
          Text('连接详情').fontSize(17).fontColor(TEXT)
          Blank()
          Text('关闭').fontSize(14).fontColor(TEXT_DIM).onClick(() => {
            this.showConnDetail = false;
            this.showConns = true;
          })
        }
        .width('100%')

        Scroll() {
          Column({ space: 10 }) {
            this.DetailRow('主机', this.connDetail.host)
            this.DetailRow('目标', this.addrText(this.connDetail.destIP, this.connDetail.destPort))
            this.DetailRow('来源', this.addrText(this.connDetail.sourceIP, this.connDetail.sourcePort))
            this.DetailRow('协议', this.connProtoText())
            this.DetailRow('链路', this.connDetail.chain)
            this.DetailRow('规则', this.ruleText())
            this.DetailRow('上行', this.sizeText(this.connDetail.upload))
            this.DetailRow('下行', this.sizeText(this.connDetail.download))
            this.DetailRow('开始', this.startText())
            if (this.connDetail.processPath.length > 0) {
              this.DetailRow('进程', this.connDetail.processPath)
            }
            this.DetailRow('ID', this.connDetail.id)
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
        }
        .constraintSize({ maxHeight: 520 })
        .scrollBar(BarState.Off)

        Button('关闭')
          .width('100%')
          .height(44)
          .backgroundColor(CARD_BTN)
          .fontColor(TEXT)
          .onClick(() => {
            this.showConnDetail = false;
            this.showConns = true;
          })
      }
      .width('90%')
      .padding(16)
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }

  @Builder
  MemoryDetail() {
    Column() {
      Column({ space: 10 }) {
        Row() {
          Text('内存详情').fontSize(17).fontColor(TEXT)
          Blank()
          Text('关闭').fontSize(14).fontColor(TEXT_DIM).onClick(() => {
            this.showMemDetail = false;
          })
        }
        .width('100%')

        Text('实时刷新 · ' + (this.memUpdatedAt.length > 0 ? this.memUpdatedAt : '—'))
          .fontSize(11)
          .fontColor(TEXT_DIM)
          .width('100%')

        Text('系统').fontSize(12).fontColor(TEXT_DIM).width('100%')
        Column({ space: 8 }) {
          // 这些行数值每秒变化，必须用 LiveDetailRow 在 UI 表达式里直接绑 @State；
          // 旧实现把 gbText(this.sysTotalMB) 等结果按值传给 DetailRow，只有上方时间戳刷新，数值列冻结。
          this.LiveDetailRow('总内存', 'memTotal')
          this.LiveDetailRow('已用', 'memUsed')
          this.LiveDetailRow('可用', 'memAvail')
          this.LiveDetailRow('空闲', 'memFree')
          this.LiveDetailRow('可回收', 'memCached')
          if (this.swapTotalMB > 0) {
            this.LiveDetailRow('Swap', 'memSwap')
          }
        }
        .width('100%')

        Text('进程').fontSize(12).fontColor(TEXT_DIM).width('100%')
        Column({ space: 8 }) {
          this.LiveDetailRow('内核', 'procKernel')
          this.LiveDetailRow('应用', 'procApp')
          this.LiveDetailRow('合计', 'procTotal')
          this.LiveDetailRow('Go 堆', 'goHeap')
          this.LiveDetailRow('协程', 'goroutines')
        }
        .width('100%')

        Button('关闭')
          .width('100%')
          .height(44)
          .backgroundColor(CARD_BTN)
          .fontColor(TEXT)
          .onClick(() => {
            this.showMemDetail = false;
          })
      }
      .width('90%')
      .padding(16)
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }

  /**
   * 内存详情弹层的动态值行。@Builder 按值传参不会随 @State 刷新；
   * 这里按 kind 分支在 UI 表达式内直接读取状态，保证「实时刷新」名副其实。
   */
  @Builder
  LiveDetailRow(label: string, kind: string) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(12)
        .fontColor(TEXT_DIM)
        .width(52)
      if (kind === 'memTotal') {
        Text(this.gbText(this.sysTotalMB)).fontSize(13).fontColor(TEXT).layoutWeight(1).copyOption(CopyOptions.LocalDevice)
      } else if (kind === 'memUsed') {
        Text(this.gbText(this.sysUsedMB) + ' · ' +
          Math.round(this.sysUsedMB * 100 / Math.max(1, this.sysTotalMB)) + '%')
          .fontSize(13).fontColor(TEXT).layoutWeight(1).copyOption(CopyOptions.LocalDevice)
      } else if (kind === 'memAvail') {
        Text(this.gbText(this.sysAvailMB)).fontSize(13).fontColor(TEXT).layoutWeight(1).copyOption(CopyOptions.LocalDevice)
      } else if (kind === 'memFree') {
        Text(this.gbText(this.sysFreeMB)).fontSize(13).fontColor(TEXT).layoutWeight(1).copyOption(CopyOptions.LocalDevice)
      } else if (kind === 'memCached') {
        Text(this.gbText(this.sysCachedMB)).fontSize(13).fontColor(TEXT).layoutWeight(1).copyOption(CopyOptions.LocalDevice)
      } else if (kind === 'memSwap') {
        Text(this.swapTotalMB > 0 ? this.gbText(this.swapTotalMB - this.swapFreeMB) + ' / ' + this.gbText(this.swapTotalMB) : '—')
          .fontSize(13).fontColor(TEXT).layoutWeight(1).copyOption(CopyOptions.LocalDevice)
      } else if (kind === 'procKernel') {
        Text(this.memLine(this.memMB, this.kernelPssMB))
          .fontSize(13).fontColor(TEXT).layoutWeight(1).copyOption(CopyOptions.LocalDevice)
      } else if (kind === 'procApp') {
        Text(this.memLine(this.appRssMB, this.appPssMB))
          .fontSize(13).fontColor(TEXT).layoutWeight(1).copyOption(CopyOptions.LocalDevice)
      } else if (kind === 'procTotal') {
        Text(this.memLine(this.vpnOn ? this.memMB + this.appRssMB : this.memMB,
          this.vpnOn ? this.kernelPssMB + this.appPssMB : this.kernelPssMB))
          .fontSize(13).fontColor(TEXT).layoutWeight(1).copyOption(CopyOptions.LocalDevice)
      } else if (kind === 'goHeap') {
        Text(this.heapMB > 0 ? this.heapMB + ' MB' : '—')
          .fontSize(13).fontColor(TEXT).layoutWeight(1).copyOption(CopyOptions.LocalDevice)
      } else if (kind === 'goroutines') {
        Text(this.goroutineText())
          .fontSize(13).fontColor(TEXT).layoutWeight(1).copyOption(CopyOptions.LocalDevice)
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  DetailRow(label: string, value: string) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(12)
        .fontColor(TEXT_DIM)
        .width(52)
      Text(value === '' ? '—' : value)
        .fontSize(13)
        .fontColor(TEXT)
        .layoutWeight(1)
        .copyOption(CopyOptions.LocalDevice)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  private addrText(ip: string, port: string): string {
    if (ip.length === 0) {
      return '';
    }
    return port.length > 0 ? ip + ':' + port : ip;
  }

  private connProtoText(): string {
    const n: string = this.connDetail.network;
    const t: string = this.connDetail.type;
    if (n.length > 0 && t.length > 0) {
      return n + ' / ' + t;
    }
    return n.length > 0 ? n : t;
  }

  private ruleText(): string {
    const r: string = this.connDetail.rule;
    const p: string = this.connDetail.rulePayload;
    if (r.length === 0) {
      return '';
    }
    return p.length > 0 ? r + ' · ' + p : r;
  }

  private sizeText(bytes: number): string {
    if (bytes < 1024) {
      return bytes + ' B';
    }
    return this.formatSize(bytes) + ' · ' + bytes + ' B';
  }

  private startText(): string {
    const raw: string = this.connDetail.start;
    if (raw.length === 0) {
      return '';
    }
    const t: number = new Date(raw).getTime();
    if (t <= 0) {
      return raw;
    }
    const d: Date = new Date(t);
    const p = (n: number): string => (n < 10 ? '0' + n : '' + n);
    const dur: number = Math.max(0, Math.round((Date.now() - t) / 1000));
    return p(d.getHours()) + ':' + p(d.getMinutes()) + ':' + p(d.getSeconds()) + ' · 已持续 ' + dur + ' 秒';
  }

  // ---------------- 逻辑 ----------------
  private proxyOptions(timeoutMs: number): http.HttpRequestOptions {
    const opts: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      connectTimeout: 8000,
      readTimeout: timeoutMs,
      expectDataType: http.HttpDataType.ARRAY_BUFFER
    };
    if (!this.vpnOn) {
      // 本地内核模式：内核在本进程，走它的 mixed-in（127.0.0.1:7890）
      opts.usingProxy = { host: '127.0.0.1', port: this.localProxyPort, exclusionList: [] };
    }
    // VPN 模式：内核在扩展进程，主进程连不上 127.0.0.1:7890（与 9090 同源）。
    // 此时不设 usingProxy —— 系统 VPN 已接管全部流量，直接请求就会进 tun 再由内核出站，
    // 测到的就是真实 VPN 链路。旧实现固定 usingProxy 7890，VPN 模式下质量测试必然全部失败。
    return opts;
  }

  private http3Options(timeoutMs: number): http.HttpRequestOptions {
    const opts: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      connectTimeout: 8000,
      readTimeout: timeoutMs,
      usingProtocol: http.HttpProtocol.HTTP3,
      expectDataType: http.HttpDataType.ARRAY_BUFFER
    };
    return opts;
  }

  private async proxyFetch(url: string, timeoutMs: number, directHttp3: boolean = false): Promise<number> {    const client = http.createHttp();
    try {
      const opts: http.HttpRequestOptions = directHttp3 ? this.http3Options(timeoutMs) : this.proxyOptions(timeoutMs);
      const resp = await client.request(url, opts);
      if (resp.responseCode !== 200 && resp.responseCode !== 204) {
        return -1;
      }
      if (resp.responseCode === 204 || resp.result === undefined || resp.result === null) {
        return 0;
      }
      if (typeof resp.result === 'string') {
        return resp.result.length;
      }
      const buf: ArrayBuffer = resp.result as ArrayBuffer;
      return buf.byteLength;
    } catch (e) {
      return -1;
    } finally {
      client.destroy();
    }
  }

  private async runQuality(): Promise<void> {
    if (this.qualityRunning) {
      return;
    }
    this.qualityRunning = true;
    const lines: string[] = [];
    try {
      this.qualityText = '延迟测试中…';
      // 第一次请求要建连 + 握手，先空跑一次，避免把冷启动算进延迟
      await this.proxyFetch('https://www.gstatic.com/generate_204', 10000);
      const samples: number[] = [];
      for (let i = 0; i < 3; i++) {
        const t0: number = Date.now();
        const n: number = await this.proxyFetch('https://www.gstatic.com/generate_204', 8000);
        const dt: number = Date.now() - t0;
        if (n >= 0) {
          samples.push(dt);
          lines.push('第 ' + (i + 1) + ' 次：' + dt + ' ms');
        } else {
          lines.push('第 ' + (i + 1) + ' 次：失败');
        }
        this.qualityText = lines.join('\n');
      }
      if (samples.length > 0) {
        let min: number = samples[0];
        let max: number = samples[0];
        let sum: number = 0;
        for (let i = 0; i < samples.length; i++) {
          min = Math.min(min, samples[i]);
          max = Math.max(max, samples[i]);
          sum += samples[i];
        }
        lines.push('延迟 ' + min + ' / ' + Math.round(sum / samples.length) + ' / ' + max +
          ' ms（最小 / 平均 / 最大）');
        this.qualityText = lines.join('\n') + '\n\n下载测速中…';
        // 走 CONNECT 隧道下大文件在 HarmonyOS 的 http 代理实现里会拿不到响应体，
        // 这里做一次限时尝试，失败也只是给提示，不再卡住界面。
        const bytes: number = await this.measureDownload();
        if (bytes > 0) {
          lines.push('下载 ' + (bytes / 1048576).toFixed(2) + ' MB，' +
            this.lastDownloadRate.toFixed(2) + ' MB/s');
        } else {
          lines.push('下载测速暂不可用（代理大文件下载受限，延迟数据仍然有效）');
        }
      }
      this.qualityText = lines.join('\n');
    } catch (e) {
      // 兜底：任何意外异常也要给可读结果，不能把半截文本留在界面上
      this.qualityText = lines.length > 0 ? lines.join('\n') : ('测试失败：' + (e as Error).message);
    } finally {
      // 任何路径都必须复位：旧实现把 qualityRunning=false 写在函数末尾，
      // 中途抛错后按钮永久停在「测试中…」禁用态，只能杀 App 才能再测。
      this.qualityRunning = false;
    }
  }

  private async measureDownload(): Promise<number> {
    const sources: string[] = [
      'https://speed.cloudflare.com/__down?bytes=2000000'
    ];
    for (let i = 0; i < sources.length; i++) {
      const t0: number = Date.now();
      const bytes: number = await this.proxyFetch(sources[i], 12000);
      const dt: number = Date.now() - t0;
      // 小于 200 KB 多半是 404/登录页，不算有效测速
      if (bytes >= 200 * 1024 && dt > 0) {
        this.lastDownloadRate = bytes / 1024 / 1024 / (dt / 1000);
        return bytes;
      }
    }
    return -1;
  }

  private async loadGroups(): Promise<void> {
    // 上一次请求还没回来就不重复发：VPN 模式下每次都要等 5 秒超时，
    // 旧实现每 2 秒起一次，慢请求会相互堆叠。
    if (this.groupsInFlight) {
      return;
    }
    // VPN 模式下内核在扩展进程，主进程连不上 127.0.0.1:9090，直接读扩展写出的文件
    if (this.vpnOn) {
      this.readGroupsFromFile();
      return;
    }
    this.groupsInFlight = true;
    try {
      const snap = await this.api.snapshot();
      if (this.disposed) {
        return;
      }
      this.groups = this.mergeProxyHistory(snap.groups, this.groups);
      this.nodes = this.mergeProxyHistory(snap.nodes, this.nodes);
      return;
    } catch (e) {
      // 非 VPN 模式也可能暂时连不上内核，回退读文件
    } finally {
      this.groupsInFlight = false;
    }
    this.readGroupsFromFile();
  }

  private readGroupsFromFile(): void {
    try {
      const raw: string = fs.readTextSync(this.ctxDir() + '/proxies.json');
      const snap2 = parseProxies(raw);
      this.groups = this.mergeProxyHistory(snap2.groups, this.groups);
      this.nodes = this.mergeProxyHistory(snap2.nodes, this.nodes);
    } catch (e) {
      // 文件还没生成时保持旧数据
    }
  }

  private groupNow(name: string): string {
    for (let i = 0; i < this.groups.length; i++) {
      if (this.groups[i].name === name) {
        return this.groups[i].now;
      }
    }
    return '';
  }

  /** 策略组类型（Selector / URLTest / ...）；找不到返回空串 */
  private groupType(name: string): string {
    for (let i = 0; i < this.groups.length; i++) {
      if (this.groups[i].name === name) {
        return this.groups[i].type;
      }
    }
    return '';
  }

  private groupItems(name: string): string[] {
    for (let i = 0; i < this.groups.length; i++) {
      if (this.groups[i].name === name) {
        return this.groups[i].all;
      }
    }
    return [];
  }

  /** 在策略组与叶子节点里查找一个代理条目 */
  private proxyEntry(name: string): ProxyEntry | undefined {
    for (let i = 0; i < this.groups.length; i++) {
      if (this.groups[i].name === name) {
        return this.groups[i];
      }
    }
    for (let i = 0; i < this.nodes.length; i++) {
      if (this.nodes[i].name === name) {
        return this.nodes[i];
      }
    }
    return undefined;
  }

  private isPolicyGroup(name: string): boolean {
    for (let i = 0; i < this.groups.length; i++) {
      if (this.groups[i].name === name) {
        return true;
      }
    }
    return false;
  }

  private groupTypeShort(type: string): string {
    const t: string = type.toLowerCase();
    if (t === 'selector') { return '手动选择'; }
    if (t === 'urltest') { return '自动测速'; }
    if (t === 'fallback') { return '故障转移'; }
    if (t === 'loadbalance') { return '负载均衡'; }
    if (t === 'relay') { return '链式代理'; }
    return type.length > 0 ? type : '策略组';
  }

  private nodeTypeShort(name: string): string {
    const e: ProxyEntry | undefined = this.proxyEntry(name);
    if (e === undefined || e.type.length === 0) {
      return '未知类型';
    }
    if (e.all.length > 0) {
      return this.groupTypeShort(e.type) + '策略组';
    }
    const t: string = e.type.toLowerCase();
    if (t === 'direct') { return '直连出站'; }
    if (t === 'reject' || t === 'rejectdrop' || t === 'drop') { return '拦截出站'; }
    return e.type;
  }

  private detailTypeBadge(): string {
    const e: ProxyEntry | undefined = this.proxyEntry(this.detailNode);
    if (e === undefined || e.type.length === 0) {
      return '未知';
    }
    return e.type;
  }

  private detailProtocolHint(): string {
    return this.nodeTypeShort(this.detailNode);
  }

  private detailIsCurrent(): boolean {
    return this.pickedGroup.length > 0 && this.groupNow(this.pickedGroup) === this.detailNode;
  }

  private canSetDetailNode(): boolean {
    return this.pickedGroup.length > 0 && this.groupType(this.pickedGroup).toLowerCase() === 'selector';
  }

  private detailActionHint(): string {
    if (this.detailNode.length === 0) {
      return '';
    }
    if (this.isPolicyGroup(this.detailNode)) {
      return '这是一个策略组，可进入查看它的成员';
    }
    if (!this.canSetDetailNode()) {
      return '该组由内核自动选择，不能手动指定成员';
    }
    if (this.detailIsCurrent()) {
      return '当前已在「' + this.pickedGroup + '」中使用';
    }
    return '';
  }

  private detailStatusText(): string {
    if (this.detailIsCurrent()) {
      return '当前选中（' + this.pickedGroup + '）';
    }
    if (this.isPolicyGroup(this.detailNode)) {
      return '策略组';
    }
    return this.canSetDetailNode() ? '可选节点' : '自动策略组成员（不可手动指定）';
  }

  private detailDelayQuality(): string {
    const ms: number = this.nodeDelay(this.detailNode);
    if (ms <= 0) {
      return '暂无测速结果';
    }
    if (ms < 100) { return '很快 · ' + ms + ' ms'; }
    if (ms < 200) { return '良好 · ' + ms + ' ms'; }
    if (ms < 400) { return '一般 · ' + ms + ' ms'; }
    return '较慢 · ' + ms + ' ms';
  }

  private detailUdpText(): string {
    const e: ProxyEntry | undefined = this.proxyEntry(this.detailNode);
    if (e === undefined) {
      return '未知';
    }
    return e.udp ? '支持 UDP' : '不支持 UDP（仅 TCP）';
  }

  private detailGroupCountText(): string {
    const e: ProxyEntry | undefined = this.proxyEntry(this.detailNode);
    return e === undefined ? '—' : e.all.length + ' 个成员';
  }

  private detailGroupNowText(): string {
    const e: ProxyEntry | undefined = this.proxyEntry(this.detailNode);
    if (e === undefined || e.now.length === 0) {
      return '—';
    }
    return e.now;
  }

  private detailParentsText(): string {
    const names: string[] = [];
    for (let i = 0; i < this.groups.length; i++) {
      if (this.groups[i].all.indexOf(this.detailNode) >= 0) {
        names.push(this.groups[i].name);
      }
    }
    return names.length > 0 ? names.join('、') : '未被策略组直接引用';
  }

  private detailHistoryDelays(): number[] {
    const vals: number[] = [];
    const e: ProxyEntry | undefined = this.proxyEntry(this.detailNode);
    if (e === undefined) {
      return vals;
    }
    for (let i = 0; i < e.history.length; i++) {
      if (e.history[i].delay > 0) {
        vals.push(e.history[i].delay);
      }
    }
    return vals;
  }

  private detailHistoryCount(): number {
    return this.detailHistoryDelays().length;
  }

  private detailHistoryText(): string {
    const vals: number[] = this.detailHistoryDelays();
    if (vals.length === 0) {
      return '暂无记录，点击「测试延迟」后可查看';
    }
    const start: number = Math.max(0, vals.length - 6);
    const parts: string[] = [];
    for (let i = start; i < vals.length; i++) {
      parts.push(vals[i] + ' ms');
    }
    return parts.join('  →  ');
  }

  private detailHistoryStats(): string {
    const vals: number[] = this.detailHistoryDelays();
    if (vals.length === 0) {
      return '';
    }
    let min: number = vals[0];
    let max: number = vals[0];
    let sum: number = 0;
    for (let i = 0; i < vals.length; i++) {
      const v: number = vals[i];
      if (v < min) { min = v; }
      if (v > max) { max = v; }
      sum += v;
    }
    return '最低 ' + min + ' ms · 平均 ' + Math.round(sum / vals.length) + ' ms · 最高 ' + max + ' ms · 共 ' +
      vals.length + ' 次';
  }

  private openNodeDetail(name: string): void {
    this.detailNode = name;
    this.detailServer = '';
    this.detailTls = '';
    this.detailTransport = '';
    this.detailExtra = '';
    this.detailFields = [];
    this.loadNodeConfigDetail(name);
    this.showNodeDetail = true;
  }

  private useDetailNode(): void {
    if (!this.canSetDetailNode() || this.detailIsCurrent()) {
      return;
    }
    this.applySelection(this.pickedGroup, this.detailNode);
    this.showNodeDetail = false;
    this.showGroups = false;
  }

  private backToGroupParent(): void {
    this.exitNodeSelect();
    if (this.groupHistory.length > 0) {
      const history: string[] = this.groupHistory.slice();
      const parent: string = history.pop() ?? '';
      this.groupHistory = history;
      this.pickedGroup = parent;
      return;
    }
    this.pickedGroup = '';
  }

  /**
   * 从活动配置补充节点的服务器、TLS、传输等详情（不展示密码/UUID 等敏感字段）。
   *
   * VPN 模式优先读运行时实际使用的 vpn-active.json；本机代理模式读当前激活配置，
   * 不能固定读 vpn-active.json —— 本机代理不生成它，残留的旧文件会把上一个 VPN
   * 会话的节点详情错误展示出来。
   */
  private loadNodeConfigDetail(name: string): void {
    const dir: string = this.ctxDir();
    const candidates: string[] = this.vpnOn
      ? [dir + '/vpn-active.json', dir + '/' + this.activeConfig]
      : [dir + '/' + this.activeConfig, dir + '/vpn-active.json'];
    let found: Record<string, Object> | undefined = undefined;
    for (let c = 0; c < candidates.length && found === undefined; c++) {
      let root: Record<string, Object> | undefined = undefined;
      try {
        const parsed: Object = JSON.parse(fs.readTextSync(candidates[c])) as Object;
        if (parsed !== null && parsed !== undefined && typeof parsed === 'object' && !Array.isArray(parsed)) {
          root = parsed as Record<string, Object>;
        }
      } catch (e) {
        continue;
      }
      if (root === undefined) {
        continue;
      }
      const rawOutbounds: Object | undefined = root['outbounds'];
      if (rawOutbounds === undefined || rawOutbounds === null || !Array.isArray(rawOutbounds)) {
        continue;
      }
      const outbounds: Object[] = rawOutbounds as Object[];
      for (let i = 0; i < outbounds.length; i++) {
        const item: Object = outbounds[i];
        if (item === null || item === undefined || typeof item !== 'object' || Array.isArray(item)) {
          continue;
        }
        const rec: Record<string, Object> = item as Record<string, Object>;
        const tag: Object | undefined = rec['tag'];
        if (tag !== undefined && tag !== null && tag.toString() === name) {
          found = rec;
          break;
        }
      }
    }
    if (found === undefined) {
      return;
    }
    const srvRaw: Object | undefined = found['server'];
    if (srvRaw !== undefined && srvRaw !== null) {
      let server: string = srvRaw.toString();
      const portRaw: Object | undefined = found['server_port'];
      if (portRaw !== undefined && portRaw !== null) {
        const ps: string = portRaw.toString();
        if (ps.length > 0) {
          server += ':' + ps;
        }
      }
      this.detailServer = server;
    }
    const tlsRaw: Object | undefined = found['tls'];
    if (tlsRaw !== undefined && tlsRaw !== null && typeof tlsRaw === 'object' && !Array.isArray(tlsRaw)) {
      const tls: Record<string, Object> = tlsRaw as Record<string, Object>;
      const tlsParts: string[] = [];
      if (tls['enabled'] === true) {
        tlsParts.push('已启用');
      } else if (tls['enabled'] === false) {
        tlsParts.push('未启用');
      }
      const sniRaw: Object | undefined = tls['server_name'];
      if (sniRaw !== undefined && sniRaw !== null && sniRaw.toString().length > 0) {
        tlsParts.push('SNI ' + sniRaw.toString());
      }
      if (tls['insecure'] === true) {
        tlsParts.push('跳过证书校验');
      }
      const alpnRaw: Object | undefined = tls['alpn'];
      if (alpnRaw !== undefined && alpnRaw !== null && Array.isArray(alpnRaw)) {
        const alpnArr: Object[] = alpnRaw as Object[];
        const alpnNames: string[] = [];
        for (let i = 0; i < alpnArr.length; i++) {
          if (alpnArr[i] !== undefined && alpnArr[i] !== null) {
            alpnNames.push(alpnArr[i].toString());
          }
        }
        if (alpnNames.length > 0) {
          tlsParts.push('ALPN ' + alpnNames.join('/'));
        }
      }
      const utlsRaw: Object | undefined = tls['utls'];
      if (utlsRaw !== undefined && utlsRaw !== null && typeof utlsRaw === 'object' && !Array.isArray(utlsRaw)) {
        const utls: Record<string, Object> = utlsRaw as Record<string, Object>;
        const fpRaw: Object | undefined = utls['fingerprint'];
        if (fpRaw !== undefined && fpRaw !== null && fpRaw.toString().length > 0) {
          tlsParts.push('uTLS ' + fpRaw.toString());
        }
      }
      const realityRaw: Object | undefined = tls['reality'];
      if (realityRaw !== undefined && realityRaw !== null && typeof realityRaw === 'object' &&
        !Array.isArray(realityRaw)) {
        const reality: Record<string, Object> = realityRaw as Record<string, Object>;
        if (reality['enabled'] === true) {
          tlsParts.push('Reality');
        }
      }
      this.detailTls = tlsParts.join(' · ');
    }
    const trRaw: Object | undefined = found['transport'];
    if (trRaw !== undefined && trRaw !== null && typeof trRaw === 'object' && !Array.isArray(trRaw)) {
      const tr: Record<string, Object> = trRaw as Record<string, Object>;
      const trParts: string[] = [];
      const typeRaw: Object | undefined = tr['type'];
      if (typeRaw !== undefined && typeRaw !== null && typeRaw.toString().length > 0) {
        trParts.push(typeRaw.toString());
      }
      const pathRaw: Object | undefined = tr['path'];
      if (pathRaw !== undefined && pathRaw !== null && pathRaw.toString().length > 0) {
        trParts.push('path ' + pathRaw.toString());
      }
      const hostRaw: Object | undefined = tr['host'];
      if (hostRaw !== undefined && hostRaw !== null) {
        if (Array.isArray(hostRaw)) {
          const hosts: string[] = [];
          const hostArr: Object[] = hostRaw as Object[];
          for (let i = 0; i < hostArr.length; i++) {
            if (hostArr[i] !== undefined && hostArr[i] !== null) {
              hosts.push(hostArr[i].toString());
            }
          }
          if (hosts.length > 0) {
            trParts.push('host ' + hosts.join(','));
          }
        } else if (hostRaw.toString().length > 0) {
          trParts.push('host ' + hostRaw.toString());
        }
      }
      const serviceRaw: Object | undefined = tr['service_name'];
      if (serviceRaw !== undefined && serviceRaw !== null && serviceRaw.toString().length > 0) {
        trParts.push('service ' + serviceRaw.toString());
      }
      const headersRaw: Object | undefined = tr['headers'];
      if (headersRaw !== undefined && headersRaw !== null && typeof headersRaw === 'object' &&
        !Array.isArray(headersRaw)) {
        const headers: Record<string, Object> = headersRaw as Record<string, Object>;
        const headerNames: string[] = Object.keys(headers);
        for (let i = 0; i < headerNames.length; i++) {
          const lower: string = headerNames[i].toLowerCase();
          if (lower !== 'host' && lower !== 'user-agent') {
            continue;
          }
          const headerValue: Object | undefined = headers[headerNames[i]];
          if (headerValue === undefined || headerValue === null) {
            continue;
          }
          if (Array.isArray(headerValue)) {
            const values: string[] = [];
            const valueArr: Object[] = headerValue as Object[];
            for (let j = 0; j < valueArr.length; j++) {
              if (valueArr[j] !== undefined && valueArr[j] !== null) {
                values.push(valueArr[j].toString());
              }
            }
            if (values.length > 0) {
              trParts.push((lower === 'host' ? 'Host ' : 'User-Agent ') + values.join(','));
            }
          } else if (headerValue.toString().length > 0) {
            trParts.push((lower === 'host' ? 'Host ' : 'User-Agent ') + headerValue.toString());
          }
        }
      }
      this.detailTransport = trParts.join(' · ');
    }
    const extras: string[] = [];
    const flowRaw: Object | undefined = found['flow'];
    if (flowRaw !== undefined && flowRaw !== null && flowRaw.toString().length > 0) {
      extras.push('Flow ' + flowRaw.toString());
    }
    const packetRaw: Object | undefined = found['packet_encoding'];
    if (packetRaw !== undefined && packetRaw !== null && packetRaw.toString().length > 0) {
      extras.push('Packet ' + packetRaw.toString());
    }
    const pluginRaw: Object | undefined = found['plugin'];
    if (pluginRaw !== undefined && pluginRaw !== null && pluginRaw.toString().length > 0) {
      extras.push('Plugin ' + pluginRaw.toString());
    }
    const networkRaw: Object | undefined = found['network'];
    if (networkRaw !== undefined && networkRaw !== null && networkRaw.toString().length > 0) {
      extras.push('Network ' + networkRaw.toString());
    }
    this.detailExtra = extras.join(' · ');

    // 协议专属参数与策略组参数（只展示非敏感配置）
    const fields: NodeDetailField[] = [];
    const typeRawCfg: Object | undefined = found['type'];
    const cfgType: string = typeRawCfg === undefined || typeRawCfg === null ?
      '' : typeRawCfg.toString().toLowerCase();
    if (cfgType === 'urltest' || cfgType === 'fallback' || cfgType === 'loadbalance') {
      const urlRaw: Object | undefined = found['url'];
      if (urlRaw !== undefined && urlRaw !== null && urlRaw.toString().length > 0) {
        fields.push({ label: '测试地址', value: urlRaw.toString() });
      }
      const intervalRaw: Object | undefined = found['interval'];
      if (intervalRaw !== undefined && intervalRaw !== null && intervalRaw.toString().length > 0) {
        fields.push({ label: '测试间隔', value: intervalRaw.toString() });
      }
      const toleranceRaw: Object | undefined = found['tolerance'];
      if (toleranceRaw !== undefined && toleranceRaw !== null && toleranceRaw.toString().length > 0) {
        fields.push({ label: '容差', value: toleranceRaw.toString() + ' ms' });
      }
      const idleRaw: Object | undefined = found['idle_timeout'];
      if (idleRaw !== undefined && idleRaw !== null && idleRaw.toString().length > 0) {
        fields.push({ label: '空闲超时', value: idleRaw.toString() });
      }
    }
    if (cfgType === 'selector') {
      const defaultRaw: Object | undefined = found['default'];
      if (defaultRaw !== undefined && defaultRaw !== null && defaultRaw.toString().length > 0) {
        fields.push({ label: '默认选择', value: defaultRaw.toString() });
      }
    }
    if (cfgType === 'shadowsocks') {
      const methodRaw: Object | undefined = found['method'];
      if (methodRaw !== undefined && methodRaw !== null && methodRaw.toString().length > 0) {
        fields.push({ label: '加密方式', value: methodRaw.toString() });
      }
    }
    if (cfgType === 'shadowtls' || cfgType === 'snell') {
      const versionRaw: Object | undefined = found['version'];
      if (versionRaw !== undefined && versionRaw !== null && versionRaw.toString().length > 0) {
        fields.push({ label: '协议版本', value: (cfgType === 'snell' ? 'Snell v' : 'ShadowTLS v') + versionRaw.toString() });
      }
    }
    if (cfgType === 'hysteria') {
      const upText: Object | undefined = found['up'];
      const downText: Object | undefined = found['down'];
      const upMbps: Object | undefined = found['up_mbps'];
      const downMbps: Object | undefined = found['down_mbps'];
      const upValue: string = upText !== undefined && upText !== null ? upText.toString() :
        (upMbps !== undefined && upMbps !== null ? upMbps.toString() + ' Mbps' : '');
      const downValue: string = downText !== undefined && downText !== null ? downText.toString() :
        (downMbps !== undefined && downMbps !== null ? downMbps.toString() + ' Mbps' : '');
      if (upValue.length > 0 || downValue.length > 0) {
        fields.push({ label: '带宽', value: '↑ ' + (upValue.length > 0 ? upValue : '—') + ' · ↓ ' +
          (downValue.length > 0 ? downValue : '—') });
      }
    }
    if (cfgType === 'tuic') {
      const congestionRaw: Object | undefined = found['congestion_control'];
      if (congestionRaw !== undefined && congestionRaw !== null && congestionRaw.toString().length > 0) {
        fields.push({ label: '拥塞控制', value: congestionRaw.toString() });
      }
    }
    if (cfgType === 'vmess') {
      const securityRaw: Object | undefined = found['security'];
      if (securityRaw !== undefined && securityRaw !== null && securityRaw.toString().length > 0) {
        fields.push({ label: '加密安全', value: securityRaw.toString() });
      }
      const alterRaw: Object | undefined = found['alter_id'];
      if (alterRaw !== undefined && alterRaw !== null) {
        fields.push({ label: 'Alter ID', value: alterRaw.toString() });
      }
    }
    if (cfgType === 'vless') {
      const encryptionRaw: Object | undefined = found['encryption'];
      if (encryptionRaw !== undefined && encryptionRaw !== null && encryptionRaw.toString().length > 0) {
        fields.push({ label: '加密', value: encryptionRaw.toString() });
      }
    }
    const detourRaw: Object | undefined = found['detour'];
    if (detourRaw !== undefined && detourRaw !== null && detourRaw.toString().length > 0) {
      fields.push({ label: '前置出站', value: detourRaw.toString() });
    }
    const dialerProxyRaw: Object | undefined = found['dialer-proxy'];
    if (dialerProxyRaw !== undefined && dialerProxyRaw !== null && dialerProxyRaw.toString().length > 0) {
      fields.push({ label: '拨号代理', value: dialerProxyRaw.toString() });
    }
    this.detailFields = fields;
  }

  /** 顺着选择链跟到真正的叶子节点（不截断，用于查延迟） */
  private currentLeaf(): string {
    if (this.groups.length === 0) {
      return '';
    }
    let start: ProxyEntry = this.groups[0];
    for (let i = 0; i < this.groups.length; i++) {
      const n: string = this.groups[i].name;
      if (n === 'sing-box' || n.includes('选择') || n.includes('Proxy')) {
        start = this.groups[i];
        break;
      }
    }
    let label: string = start.now.length > 0 ? start.now : start.name;
    for (let depth = 0; depth < 5; depth++) {
      let next: string = '';
      for (let i = 0; i < this.groups.length; i++) {
        if (this.groups[i].name === label) {
          next = this.groups[i].now;
          break;
        }
      }
      if (next.length === 0 || next === label) {
        break;
      }
      label = next;
    }
    return label;
  }

  private groupLabel(): string {
    const label: string = this.currentLeaf();
    if (label.length === 0) {
      return '默认';
    }
    return label.length > 10 ? label.substring(0, 10) + '…' : label;
  }

  private nodeDelay(name: string): number {
    for (let i = 0; i < this.nodes.length; i++) {
      if (this.nodes[i].name === name) {
        return this.nodes[i].delay;
      }
    }
    // 嵌套策略组也有自己的最近测速结果（raw /proxies 的 history）
    for (let i = 0; i < this.groups.length; i++) {
      if (this.groups[i].name === name) {
        return this.groups[i].delay;
      }
    }
    return 0;
  }

  private currentNodeDelay(): number {
    const leaf: string = this.currentLeaf();
    if (leaf.length === 0) {
      return 0;
    }
    return this.nodeDelay(leaf);
  }

  private delayLabel(ms: number): string {
    return ms > 0 ? ms + ' ms' : '—';
  }

  private delayColor(ms: number): ResourceColor {
    if (ms <= 0) {
      return TEXT_DIM;
    }
    if (ms < 150) {
      return $r('app.color.delay_good');
    }
    if (ms < 350) {
      return $r('app.color.log_warn');
    }
    return $r('app.color.log_error');
  }

  /** 最近一批扩展测速是否被中断/过期（而非测完所有节点） */
  private delayBatchInterrupted: boolean = false;

  /** 并发测试当前策略组里的所有节点，结果写回 this.nodes */
  private async testGroupDelays(): Promise<void> {
    const targets: string[] = this.groupItems(this.pickedGroup);
    if (targets.length === 0) {
      return;
    }
    await this.testNodes(targets);
  }

  private enterNodeSelect(): void {
    this.nodeSelectMode = true;
    this.selectedNodes = [];
  }

  private exitNodeSelect(): void {
    this.nodeSelectMode = false;
    this.selectedNodes = [];
  }

  private toggleNodeSelect(name: string): void {
    const arr: string[] = this.selectedNodes.slice();
    const i: number = arr.indexOf(name);
    if (i >= 0) {
      arr.splice(i, 1);
    } else {
      arr.push(name);
    }
    this.selectedNodes = arr;
  }

  private selectAllNodes(): void {
    const items: string[] = this.groupItems(this.pickedGroup);
    this.selectedNodes = this.selectedNodes.length === items.length ? [] : items.slice();
  }

  private testSelected(): void {
    const targets: string[] = this.selectedNodes.slice();
    if (targets.length === 0) {
      toast('先选择节点');
      return;
    }
    this.testNodes(targets);
  }

  private async testOneNode(name: string): Promise<void> {
    if (this.testingDelay) {
      return;
    }
    if (!this.vpnOn && !this.running) {
      toast('请先启动服务再测速');
      return;
    }
    this.testingDelay = true;
    this.testingNode = name;
    try {
      if (this.vpnOn) {
        const got: number = await this.testViaExtension([name]);
        if (got > 0) {
          toast(name + '：' + this.nodeDelay(name) + ' ms');
        } else if (this.delayBatchInterrupted) {
          toast(name + '：测速被中断（扩展重启或请求过期），请重试');
        } else {
          toast(name + '：测试失败');
        }
      } else {
        // 本地内核模式：内核在本进程内，可直接请求 127.0.0.1:9090 的 /delay
        // （旧实现只认 vpnOn，本地回退启动后测速会误报「请先启动服务」）
        let d: number = 0;
        try {
          d = await this.api.testDelay(name);
        } catch (e) {
          d = 0;
        }
        if (d > 0) {
          this.updateNodeDelay(name, d);
          toast(name + '：' + d + ' ms');
        } else {
          toast(name + '：测试失败');
        }
      }
    } finally {
      this.testingNode = '';
      this.testingDelay = false;
    }
  }

  private async testNodes(targets: string[]): Promise<void> {
    if (this.testingDelay || targets.length === 0) {
      return;
    }
    if (!this.vpnOn && !this.running) {
      toast('请先启动服务再测速');
      return;
    }
    this.testingDelay = true;
    toast('正在测速 ' + targets.length + ' 个节点…');
    try {
      let got: number = 0;
      if (this.vpnOn) {
        got = await this.testViaExtension(targets);
      } else {
        // 本地内核模式：逐个直连 /delay（串行，避免把出口带宽打满）
        for (let i = 0; i < targets.length; i++) {
          if (this.disposed) {
            break;
          }
          try {
            const d: number = await this.api.testDelay(targets[i]);
            if (d > 0) {
              this.updateNodeDelay(targets[i], d);
              got++;
            }
          } catch (e) {
            // 单个失败继续下一个
          }
        }
      }
      if (this.vpnOn && this.delayBatchInterrupted) {
        // 扩展自愈/停止或请求过期会提前结束本批：区分于「全部测完」与「单节点失败」。
        toast(got > 0 ? ('测速被中断：已测 ' + got + '/' + targets.length + ' 个，其余请重试')
          : '测速被中断（扩展重启或请求过期），请稍后重试');
      } else {
        toast(got > 0 ? '测速完成（' + got + '/' + targets.length + ' 成功）' : '测速失败，请稍后重试');
      }
    } finally {
      this.testingDelay = false;
    }
  }

  /**
   * VPN 开着时内核跑在扩展进程里，主进程连不上 127.0.0.1:9090，
   * 直接发 /delay 必然失败（旧实现因此干脆禁用测速，功能等于废掉）。
   * 现在改成文件下单：写 delay-req.json，扩展逐个测完回写 delay-res.json，这里轮询认领。
   * 返回成功测到的节点数。
   */
  private async testViaExtension(targets: string[]): Promise<number> {
    const dir: string = this.ctxDir();
    const now: number = Date.now();
    this.delayBatchInterrupted = false;
    // 严格单调递增，避免同一毫秒内两批测速撞 id 被扩展当重复请求丢掉
    const id: number = this.nextActionId();
    // ts：扩展重建后可用它丢掉上一轮遗留的旧测速请求（避免重放 + 占住 delayInFlight）
    const body: string = '{"id":' + id + ',"ts":' + now + ',"names":' + JSON.stringify(targets) + '}';
    try {
      writeTextAtomic(dir + '/delay-req.json', body);
    } catch (e) {
      toast('测速请求写入失败：' + (e as Error).message);
      return 0;
    }
    // 每个节点最坏 8 秒超时，再留连接开销的余量
    const deadline: number = Date.now() + targets.length * 13000 + 10000;
    let applied: number = 0;
    let ok: number = 0;
    let done: boolean = false;
    while (Date.now() < deadline && !done) {
      await this.sleep(400);
      // 页面销毁后立即收手：不要在已销毁组件上继续写 nodes/状态
      if (this.disposed) {
        return ok;
      }
      let raw: string = '';
      try {
        raw = fs.readTextSync(dir + '/delay-res.json');
      } catch (e) {
        continue;
      }
      try {
        const obj: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
        const rid: number = Number((obj['id'] ?? 0).toString());
        if (rid !== id) {
          // 上一批的结果，等扩展处理本批
          continue;
        }
        // results 由扩展进程写盘，页面被杀时可能只写一半：非数组时按空处理
        const rawResults: Object | undefined = obj['results'];
        const arr: Object[] =
          (rawResults !== undefined && rawResults !== null && Array.isArray(rawResults))
            ? rawResults as Object[] : [];
        for (let i = applied; i < arr.length; i++) {
          const rawItem: Object = arr[i];
          if (rawItem === null || rawItem === undefined || Array.isArray(rawItem)) {
            continue;
          }
          const it: Record<string, Object> = rawItem as Record<string, Object>;
          const nm: string = (it['name'] ?? '').toString();
          const dl: number = Number((it['delay'] ?? 0).toString());
          // NaN > 0 为 false，本身安全；显式 isFinite 让意图明确
          if (nm.length > 0 && Number.isFinite(dl) && dl > 0) {
            this.updateNodeDelay(nm, dl);
            ok++;
          }
        }
        applied = Math.max(applied, arr.length);
        done = (obj['done'] ?? false).toString() === 'true';
        // 扩展在自愈/停止时中断了本批测速（或请求已过期）：也是终态，停止等待并明确区分于「全部成功」。
        if ((obj['cancelled'] ?? false).toString() === 'true' || (obj['expired'] ?? false).toString() === 'true') {
          this.delayBatchInterrupted = true;
          done = true;
        }
      } catch (e) {
        // 扩展正在写这个文件，下一轮再读
      }
    }
    return ok;
  }

  /**
   * 内核 /proxies 的 history 只保留最新一条；界面需要跨多轮快照累积测速样本。
   * 以 time+delay 去重，兼容内核一次返回完整历史与仅返回最新一条两种情况。
   */
  private mergeDelayHistory(previous: ProxyHistoryPoint[], incoming: ProxyHistoryPoint[]): ProxyHistoryPoint[] {
    const merged: ProxyHistoryPoint[] = previous.slice();
    for (let i = 0; i < incoming.length; i++) {
      const point: ProxyHistoryPoint = incoming[i];
      let exists: boolean = false;
      for (let j = 0; j < merged.length; j++) {
        if (merged[j].time === point.time && merged[j].delay === point.delay) {
          exists = true;
          break;
        }
      }
      if (!exists) {
        merged.push(point);
      }
    }
    if (merged.length > 20) {
      merged.splice(0, merged.length - 20);
    }
    return merged;
  }

  private mergeProxyHistory(incoming: ProxyEntry[], previous: ProxyEntry[]): ProxyEntry[] {
    const merged: ProxyEntry[] = [];
    for (let i = 0; i < incoming.length; i++) {
      const cur: ProxyEntry = incoming[i];
      let oldHistory: ProxyHistoryPoint[] = [];
      for (let j = 0; j < previous.length; j++) {
        if (previous[j].name === cur.name) {
          oldHistory = previous[j].history;
          break;
        }
      }
      merged.push({
        name: cur.name, type: cur.type, now: cur.now, all: cur.all, delay: cur.delay,
        udp: cur.udp, history: this.mergeDelayHistory(oldHistory, cur.history)
      });
    }
    return merged;
  }

  private updateNodeDelay(name: string, delay: number): void {
    const updated: ProxyEntry[] = [];
    for (let i = 0; i < this.nodes.length; i++) {
      const item: ProxyEntry = this.nodes[i];
      if (item.name === name) {
        updated.push({
          name: item.name, type: item.type, now: item.now, all: item.all, delay: delay,
          udp: item.udp, history: item.history.slice()
        });
      } else {
        updated.push(item);
      }
    }
    this.nodes = updated;
    // 嵌套策略组同样会出现在成员列表/详情中，测速结果必须同时写回 groups，
    // 否则详情页和列表会继续显示旧延迟，直到下一轮 /proxies 快照。
    const updatedGroups: ProxyEntry[] = [];
    for (let i = 0; i < this.groups.length; i++) {
      const item: ProxyEntry = this.groups[i];
      if (item.name === name) {
        updatedGroups.push({
          name: item.name, type: item.type, now: item.now, all: item.all, delay: delay,
          udp: item.udp, history: item.history.slice()
        });
      } else {
        updatedGroups.push(item);
      }
    }
    this.groups = updatedGroups;
  }

  private loadDash(): void {
    try {
      const raw: string = fs.readTextSync(this.ctxDir() + '/dashboard.json');
      const obj: Record<string, boolean> = JSON.parse(raw) as Record<string, boolean>;
      if (obj['upload'] !== undefined) {
        this.showUpload = obj['upload'];
      }
      if (obj['download'] !== undefined) {
        this.showDownload = obj['download'];
      }
      if (obj['debug'] !== undefined) {
        this.showDebug = obj['debug'];
      }
      if (obj['conn'] !== undefined) {
        this.showConn = obj['conn'];
      }
      if (obj['mode'] !== undefined) {
        this.showMode = obj['mode'];
      }
    } catch (e) {
      // 首次运行没有该文件
    }
  }

  private saveDash(): void {
    try {
      const obj: Record<string, boolean> = {
        'upload': this.showUpload,
        'download': this.showDownload,
        'debug': this.showDebug,
        'conn': this.showConn,
        'mode': this.showMode
      };
      const file = fs.openSync(this.ctxDir() + '/dashboard.json',
        fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        // 即使有原子写落盘，写满全部字节才算保存成功（TRUNC 后短写会留下半截 JSON）
        writeAllText(file.fd, JSON.stringify(obj));
      } finally {
        fs.closeSync(file);
      }
    } catch (e) {
      // ignore
    }
  }

  /** 首次进入时迁移旧目录并读取当前内核选择 */
  private ensureLayout(): void {
    if (this.layoutReady) {
      return;
    }
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      try {
        migrateLegacyLayout(ctx.filesDir);
      } catch (e) {
        this.logWatchdog('migrate layout failed: ' + (e as Error).message);
      }
      this.activeKernel = getActiveKernel(ctx.filesDir);
      try {
        fixLegacyPaths(kernelDir(ctx.filesDir, this.activeKernel));
      } catch (e) {
        this.logWatchdog('fix legacy paths failed: ' + (e as Error).message);
      }
      this.layoutReady = true;
    } catch (e) {
      this.logWatchdog('ensureLayout failed: ' + (e as Error).message);
      this.layoutReady = true;
    }
  }

  /** 官方内核没有 providers 能力，订阅要转成静态节点 */
  private isOfficialKernel(): boolean {
    return this.activeKernel === KERNEL_OFFICIAL;
  }

  /** 当前内核模块（两套 API 完全一致）：按需同步加载，只映射选中的那一套 .so */
  private kb(): KernelApi {
    return loadUiKernelApi(this.activeKernel);
  }

  private ctxDir(): string {
    this.ensureLayout();
    if (this.ctxDirCache.length > 0) {
      return this.ctxDirCache;
    }
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      this.filesRootCache = ctx.filesDir;
      try {
        this.ctxDirCache = kernelDir(ctx.filesDir, this.activeKernel);
      } catch (e) {
        this.ctxDirCache = ctx.filesDir + '/' + (this.activeKernel === KERNEL_OFFICIAL ? KERNEL_OFFICIAL : KERNEL_REF1ND);
      }
      return this.ctxDirCache;
    } catch (e) {
      this.logWatchdog('ctxDir failed: ' + (e as Error).message);
      return '';
    }
  }

  /** 本地控制 API 的鉴权头（secret 由内核目录里的 clash-secret.json 提供） */
  private clashHeaders(): Record<string, string> {
    const header: Record<string, string> = { 'Content-Type': 'application/json' };
    const secret: string = readClashSecret(this.ctxDir());
    if (secret.length > 0) {
      header['Authorization'] = 'Bearer ' + secret;
    }
    return header;
  }

  private showConfigMenu(): void {
    this.showConfigPanel = true;
  }

  /** 列出指定目录下的用户配置文件（不限于当前内核目录，供恢复出厂备份另一内核） */
  private listConfigsIn(dir: string): string[] {
    try {
      const names: string[] = fs.listFileSync(dir, {
        filter: { suffix: ['.json'] }
      });
      const out: string[] = [];
      for (let i = 0; i < names.length; i++) {
        const n: string = names[i];
        // 排除表统一在 ConfigFiles.INTERNAL_JSON（已并入 1.0.31 的 delay-req/res、action-*、
        // clash-config、providers、warp-masque-identity 等运行时文件）。
        if (!isKernelConfigFile(n)) {
          continue;
        }
        try {
          if (!fs.statSync(dir + '/' + n).isFile()) {
            continue;
          }
        } catch (e) {
          continue;
        }
        out.push(n);
      }
      out.sort();
      return out;
    } catch (e) {
      return [];
    }
  }

  private listConfigs(): string[] {
    try {
      const names: string[] = fs.listFileSync(this.ctxDir(), {
        filter: { suffix: ['.json'] }
      });
      const out: string[] = [];
      for (let i = 0; i < names.length; i++) {
        const n: string = names[i];
        if (!isKernelConfigFile(n)) {
          continue;
        }
        try {
          if (!fs.statSync(this.ctxDir() + '/' + n).isFile()) {
            continue;
          }
        } catch (e) {
          continue;
        }
        out.push(n);
      }
      out.sort();
      return out;
    } catch (e) {
      return [];
    }
  }

  private refreshConfigs(): void {
    this.configs = this.listConfigs();
    if (this.configs.length === 0) {
      this.writeDefaultTo('config.json');
      this.configs = this.listConfigs();
    }
    if (!this.configs.includes(this.activeConfig)) {
      this.activeConfig = this.configs.length > 0 ? this.configs[0] : 'config.json';
    }
    this.configName = this.activeConfig;
  }

  private nextConfigName(prefix: string): string {
    const files: string[] = this.listConfigs();
    let i: number = 1;
    while (files.includes(prefix + ' ' + i + '.json')) {
      i++;
    }
    return prefix + ' ' + i + '.json';
  }

  /**
   * 保留文件名：这些是运行期状态/缓存文件，被当成配置或订阅名会互相覆盖。
   * listConfigs 已把它们过滤掉，所以「同名配置已存在」的检查拦不住它们
   * （比如订阅名填 subscriptions → 生成 subscriptions.json 后被账本覆盖）。
   */
  private isReservedConfigName(name: string): boolean {
    // 与 ConfigFiles.RESERVED_CONFIG_BASES / Subscriptions.RESERVED_CONFIG_BASES 保持同一清单：
    // 大小写不敏感（Windows/跨平台同步目录可能忽略大小写），带不带 .json 都认。
    // 漏掉 tailscale-terminal 会让同名配置覆盖终端偏好文件。
    const lower: string = name.toLowerCase();
    const base: string = lower.endsWith('.json') ? lower.substring(0, lower.length - 5) : lower;
    const reserved: string[] = ['traffic', 'vpn-config', 'kernel-config', 'dashboard', 'subscriptions',
      'vpn-active', 'ui-settings', 'tailscale-terminal', 'proxies', 'vpn-state', 'delay-req', 'delay-res',
      'warp-masque-identity', 'log-level', 'providers', 'action-req', 'action-res',
      'recovery', 'vpn-desired', 'restart-budget-ui', 'restart-budget-ext', 'restart-budget-watchdog',
      'kernel', 'clash-config', 'clash-secret', 'vpn-restarts'];
    return reserved.indexOf(base) >= 0;
  }

  /** 配置/订阅名合法性：不含路径分隔符 / ..、不以 . 开头、不是保留名、长度合理 */
  private isValidConfigName(name: string): boolean {
    if (name.length === 0 || name.length > 80) {
      return false;
    }
    if (name.indexOf('/') >= 0 || name.indexOf('\\') >= 0 || name.indexOf('..') >= 0) {
      return false;
    }
    if (name.startsWith('.')) {
      return false;
    }
    return !this.isReservedConfigName(name);
  }

  private openConfigList(): void {
    this.refreshConfigs();
    // 配置卡片要区分「本地 / 远程（更新时间 / 刷新）」：始终从当前内核目录重新加载订阅账本，
    // 避免切换内核后 subs 非空被当成已加载，把上一个内核目录的订阅信息带进来。
    this.subs = loadSubscriptions(this.ctxDir());
    this.showConfigList = true;
  }

  /** 该配置是否由订阅（远程）生成：订阅账本里 config === name 即为远程 */
  private configIsRemote(name: string): boolean {
    for (let i = 0; i < this.subs.length; i++) {
      if (this.subs[i].config === name) {
        return true;
      }
    }
    return false;
  }

  private findSubForConfig(name: string): SubItem | null {
    for (let i = 0; i < this.subs.length; i++) {
      if (this.subs[i].config === name) {
        return this.subs[i];
      }
    }
    return null;
  }

  private pad2(n: number): string {
    return n < 10 ? '0' + n : '' + n;
  }

  /** 配置卡片副标题：本地配置 / 远程订阅的最近更新时间（官方 Profiles 的「类型 + 更新时间」） */
  private configMeta(name: string): string {
    const sub: SubItem | null = this.findSubForConfig(name);
    if (sub === null) {
      return '本地配置';
    }
    const t: number = sub.updatedAt ?? 0;
    if (t <= 0) {
      return '远程订阅 · 尚未更新';
    }
    const d: Date = new Date(t);
    return '远程订阅 · 更新于 ' + d.getFullYear() + '-' + this.pad2(d.getMonth() + 1) + '-' +
      this.pad2(d.getDate()) + ' ' + this.pad2(d.getHours()) + ':' + this.pad2(d.getMinutes());
  }

  /** 官方配置卡片右下角的「刷新」：远程配置重新下载订阅并重写配置 */
  private refreshConfigByName(name: string): void {
    const sub: SubItem | null = this.findSubForConfig(name);
    if (sub === null) {
      toast('本地配置没有可刷新的来源');
      return;
    }
    this.updateSubscription(sub);
  }

  /** 新建配置表单的「创建」：本地 → 默认模板 + 打开编辑器；远程 → 走订阅下载流程 */
  private doCreateProfile(): void {
    if (this.newConfigType === 'remote') {
      this.subUrl = this.newConfigUrl.trim();
      this.subName = this.newConfigName.trim();
      this.subError = '';
      this.createError = '';
      this.doAddSubscription();
      return;
    }
    this.doCreateConfig();
  }

  /** 新建配置表单里的自动更新间隔选项（与订阅 interval 的解析口径一致：N h） */
  private intervalOptions(): string[] {
    return ['1h', '6h', '24h', '72h'];
  }

  private selectConfig(name: string): void {
    this.activeConfig = name;
    this.configName = name;
    this.showConfigList = false;
    // 用户手动选了配置：之前记录的「订阅前配置」失效
    this.activeBeforeSub = '';
    this.saveUiSettings();
    toast('已切换到 ' + name.replace('.json', ''));
  }

  private editConfigFile(name: string): void {
    this.showConfigList = false;
    this.editingFile = name;
    this.openEditor();
  }

  private deleteConfigFile(name: string): void {
    this.showConfigList = false;
    this.pendingDelete = name;
  }

  private confirmDelete(): void {
    const name: string = this.pendingDelete;
    this.pendingDelete = '';
    const directory: string = this.ctxDir();
    const wasActive: boolean = this.activeConfig === name;
    const back: string = this.activeBeforeSub;
    // 订阅账本里若有 item.config === name，rebuildSubscriptionConfigs 会把文件重新生成，
    // 所以先提交新账本再清理文件；账本提交失败时保留原文件，避免账本指向已删除配置。
    const removed: SubItem[] = [];
    const kept: SubItem[] = [];
    for (let i = 0; i < this.subs.length; i++) {
      if (this.subs[i].config === name) {
        removed.push(this.subs[i]);
      } else {
        kept.push(this.subs[i]);
      }
    }
    if (removed.length > 0) {
      try {
        saveSubscriptions(directory, kept);
      } catch (e) {
        toast('删除失败：' + (e as Error).message);
        return;
      }
      this.subs = kept;
      const cleanupErr: string = cleanupSubscriptionFiles(directory, removed, kept);
      this.subUsage = [];
      this.refreshConfigs();
      // 与 removeSubscription 保持一致：删掉当前激活订阅时优先回到切订阅之前的配置，
      // 不能停在列表第一项（真机实测会退到 WARP MASQUE，内核状态与界面不一致）。
      if (wasActive && back.length > 0 && back !== name && this.configs.includes(back)) {
        this.activeConfig = back;
        this.configName = back;
      }
      if (wasActive) {
        this.activeBeforeSub = '';
      }
      // 删的是当前激活订阅配置时必须持久化新的 activeConfig。
      this.saveUiSettings();
      this.loadSubUsage();
      if (cleanupErr.length > 0) {
        try {
          this.writeTo('sub-error.log', 'delete-cleanup ' + name + ' err=' + cleanupErr);
        } catch (_) { /* 日志写失败不覆盖删除结果 */ }
        toast('已从订阅移除，但部分文件删除失败：' + cleanupErr);
      } else {
        toast('已删除 ' + name.replace('.json', ''));
      }
      return;
    }
    try {
      if (fs.accessSync(directory + '/' + name)) {
        fs.unlinkSync(directory + '/' + name);
      }
    } catch (e) {
      toast('删除失败：' + (e as Error).message);
      return;
    }
    this.refreshConfigs();
    this.saveUiSettings();
    toast('已删除 ' + name.replace('.json', ''));
  }

  private openOvpnDialog(): void {
    this.ovpnUrl = '';
    this.ovpnUser = '';
    this.ovpnPass = '';
    this.ovpnError = '';
    this.ovpnBusy = false;
    this.showOvpnDialog = true;
  }

  private looksVpnGateHint(url: string, text: string): boolean {
    const s: string = (url + '\n' + text).toLowerCase();
    return s.includes('vpngate') || s.includes('opengw.net') || s.includes('softether');
  }

  private async commitOvpn(ovpnText: string, url: string): Promise<void> {
    let user: string = this.ovpnUser.trim();
    let pass: string = this.ovpnPass;
    if (user === '' && pass === '' && this.looksVpnGateHint(url, ovpnText)) {
      // VPN Gate 的 .ovpn 里 auth-user-pass 是注释掉的，但服务器实际要 vpn / vpn（实测）
      user = 'vpn';
      pass = 'vpn';
    }
    const ipMap: Record<string, string> = await resolveOvpnHosts(ovpnText);
    const ctx2: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    const rawTpl: Uint8Array = ctx2.resourceManager.getRawFileContentSync('config.json');
    const tplText: string = util.TextDecoder.create('utf-8').decodeToString(rawTpl);
    const res = convertOvpnToSingBoxConfig(ovpnText, user, pass, ipMap, tplText);
    JSON.parse(res.config);
    const name: string = this.nextConfigName('OpenVPN');
    this.writeTo(name, res.config);
    this.activeConfig = name;
    this.editingFile = name;
    this.refreshConfigs();
    this.saveUiSettings();
    this.showOvpnDialog = false;
    this.ovpnUrl = '';
    this.ovpnUser = '';
    this.ovpnPass = '';
    let okMsg: string = '已导入 ' + name.replace('.json', '') + '：' + res.summary.server + ':' + res.summary.port + ' ' + res.summary.network;
    if (res.warnings.length > 0) {
      // 转换时被忽略的指令/算法（如不支持的 cipher、comp-lzo）此前只存进返回值没人展示，
      // 用户不知道配置被降级；在成功提示里带出前两条告警（其余以条数概括）。
      const shown: string = res.warnings.slice(0, 2).join('；');
      okMsg += '（提示：' + shown + (res.warnings.length > 2 ? ' 等共 ' + res.warnings.length.toString() + ' 条' : '') + '）';
    }
    toast(okMsg);
  }

  private async ovpnDownloadAndImport(): Promise<void> {
    if (this.ovpnBusy) {
      return;
    }
    const url: string = this.ovpnUrl.trim();
    if (url === '') {
      this.ovpnError = '请输入 .ovpn 链接';
      return;
    }
    this.ovpnBusy = true;
    this.ovpnError = '';
    try {
      const text: string = await downloadOvpnText(url);
      await this.commitOvpn(text, url);
    } catch (e) {
      this.ovpnError = '导入失败：' + (e as Error).message;
    }
    this.ovpnBusy = false;
  }

  private async ovpnPickFile(): Promise<void> {
    if (this.ovpnBusy) {
      return;
    }
    this.ovpnBusy = true;
    this.ovpnError = '';
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const dp: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
      const opts: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      opts.fileSuffixFilters = ['.ovpn'];
      const uris: string[] = await dp.select(opts);
      if (uris.length === 0) {
        return;
      }
      const maxBytes: number = 2 * 1024 * 1024;
      const content: string = this.readUriText(uris[0], maxBytes);
      // 与下载路径一致按 UTF-8 真实字节数限制：部分 provider 的 stat.size 可能为 0
      const contentBytes: number = new util.TextEncoder().encodeInto(content).byteLength;
      if (contentBytes > maxBytes) {
        this.ovpnError = '导入失败：.ovpn 文件过大（上限 2 MB）';
        return;
      }
      if (!isOvpnText(content)) {
        this.ovpnError = '选择的文件不是 .ovpn 配置';
        return;
      }
      await this.commitOvpn(content, uris[0]);
    } catch (e) {
      this.ovpnError = '读取失败：' + (e as Error).message;
    } finally {
      this.ovpnBusy = false;
    }
  }

  private async importConfig(): Promise<void> {
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const dp: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
      const opts: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      opts.fileSuffixFilters = ['.json'];
      const uris: string[] = await dp.select(opts);
      if (uris.length === 0) {
        return;
      }
      const maxBytes: number = 8 * 1024 * 1024;
      const content: string = this.readUriText(uris[0], maxBytes);
      // String.length 是 UTF-16 码元数；中文/emoji 在 UTF-8 中占 3~4 字节，必须按真实落盘字节判断。
      const contentBytes: number = new util.TextEncoder().encodeInto(content).byteLength;
      if (contentBytes > maxBytes) {
        toast('导入失败：配置文件过大（上限 8 MB）');
        return;
      }
      // 与编辑器保存同一套结构校验：语法合法但 inbounds/outbounds 结构损坏的配置
      // 不能直接设为激活配置，否则要到点启动时才失败。
      const structural: string = validateKernelConfig(content);
      if (structural.length > 0) {
        toast('导入失败：' + structural);
        return;
      }
      const parsed: Record<string, Object> = JSON.parse(content) as Record<string, Object>;
      if (parsed === null || Array.isArray(parsed)) {
        toast('导入失败：配置顶层必须是 JSON 对象');
        return;
      }
      if (!Array.isArray(parsed['outbounds']) && !Array.isArray(parsed['endpoints'])) {
        toast('导入失败：需要 outbounds 或 endpoints 数组');
        return;
      }
      const name: string = this.nextConfigName('导入');
      this.writeTo(name, content);
      this.activeConfig = name;
      this.editingFile = name;
      this.refreshConfigs();
      // 导入后会自动切到新配置：持久化 activeConfig，否则重启后仍用旧配置
      this.saveUiSettings();
      toast('已导入 ' + name.replace('.json', ''));
    } catch (e) {
      toast('导入失败：' + (e as Error).message);
    }
  }

  private createConfig(): void {
    this.newConfigName = this.nextConfigName('配置').replace('.json', '');
    // 对齐官方「新建配置」：每次打开都是 本地 + 24h 的干净表单
    this.newConfigType = 'local';
    this.newConfigUrl = '';
    this.newConfigInterval = '24h';
    // 远程新建表单不暴露订阅模式，不能继承上次「添加订阅」残留的 full 模式
    this.subMode = 'nodes';
    this.createError = '';
    this.subError = '';
    this.showCreateDialog = true;
  }

  private doCreateConfig(): void {
    let name: string = this.newConfigName.trim();
    if (name.length === 0) {
      this.createError = '请输入配置名称';
      return;
    }
    if (!name.endsWith('.json')) {
      name = name + '.json';
    }
    if (!this.isValidConfigName(name)) {
      this.createError = '名称不可用：不能含路径字符（/ \\ ..），也不能使用保留名';
      return;
    }
    if (this.listConfigs().includes(name)) {
      this.createError = '同名配置已存在';
      return;
    }
    try {
      // 新建配置写成一份可用的默认模板（而不是 0 字节空文件）：
      // 旧实现创建后立刻把 activeConfig 指向这个空文件并持久化，
      // 用户若直接关闭编辑器，下次启动就会拿空文件去解析，直接失败。
      this.writeDefaultTo(name);
    } catch (e) {
      this.createError = '创建失败：' + (e as Error).message;
      return;
    }
    this.showCreateDialog = false;
    this.editingFile = name;
    this.editorText = '';
    // 注意：这里不切 activeConfig —— 等用户在编辑器中「保存」成功后才切（saveConfig 会设置并持久化）。
    this.refreshConfigs();
    this.openEditor();
  }

  private shareConfig(): void {
    this.shareConfigFile(this.activeConfig);
  }

  // ---------------- 订阅 ----------------
  /** ensureProviderFiles 重入保护：连点「订阅管理」不应并发跑两轮下载 */
  private ensuringProviders: boolean = false;

  /**
   * 打开订阅页。旧实现先 await ensureProviderFiles()（逐条串行补下载，坏链接每条可能挂满 45s）
   * 再 openSubPage：期间界面没有任何变化。现在先展示已有状态与页面，再在后台补缺失的 provider。
   */
  private async openSubscriptions(): Promise<void> {
    this.subs = loadSubscriptions(this.ctxDir());
    this.rebuildSubscriptionConfigs();
    this.subUsage = [];
    this.subUsageLoaded = false;
    this.openSubPage('subscriptions');
    this.loadSubUsage();
    await this.ensureProviderFiles();
  }

  /** 订阅原文缺失时补下载（local provider 必须有文件，否则内核启动会失败） */
  private async ensureProviderFiles(): Promise<void> {
    if (this.ensuringProviders || this.subBusy) {
      return;
    }
    this.ensuringProviders = true;
    try {
      // 遍历快照：下载是 await，期间用户可能删除/新增订阅（this.subs 会被整体替换）。
      const snapshot: SubItem[] = this.subs.slice(0);
      for (let i = 0; i < snapshot.length; i++) {
        if (this.disposed) {
          return;
        }
        const item: SubItem = snapshot[i];
        let path: string = '';
        try {
          path = providerFilePath(this.ctxDir(), item);
          if (fs.accessSync(path)) {
            continue;
          }
        } catch (e) {
          // 没文件，往下补
        }
        try {
          const dl = await downloadSubscription(item.url);
          if (this.disposed) {
            return;
          }
          // 下载在途期间该订阅可能已被删除或替换（同名新 URL）：只按旧对象无条件写盘会把已删订阅的
          // provider 文件「复活」成孤儿。必须仍在当前账本且 url 一致才落盘。
          const still: SubItem | undefined = this.subs.find((entry: SubItem) =>
            entry.name === item.name && entry.config === item.config && entry.url === item.url);
          if (!still || providerFilePath(this.ctxDir(), still) !== path) {
            continue;
          }
          // 下载成功 ≠ 内容是订阅：HTTP 200 的纯文本错误页（如 "error: invalid token"）不是 HTML，
          // downloadSubscription 不会拦。旧实现直接写 provider 文件，reF1nd 内核 local provider
          // 解析失败会让整份配置启动/重载失败。与「添加/更新订阅」同口径，落盘前先校验内容形态。
          if (still.mode === 'full') {
            const fullText: string = completeSubscriptionConfig(dl.content, true);
            if (fullText === '') {
              throw new Error('完整配置订阅需要包含端点或出站的 sing-box JSON；内容已变为节点订阅，请明确切换订阅模式');
            }
          } else if (this.isOfficialKernel()) {
            if (parseNodeLinks(dl.content).length === 0) {
              throw new Error('官方内核只支持可解析的节点订阅；完整 sing-box JSON 请选择完整配置模式');
            }
          } else {
            const parsedNodes: Record<string, Object>[] = parseNodeLinks(dl.content);
            if (parsedNodes.length === 0 && !looksLikeProviderNodes(dl.content)) {
              throw new Error('订阅内容中没有可解析的节点（请检查链接或订阅格式）');
            }
          }
          const directory: string = this.ctxDir();
          writeProviderFile(this.ctxDir(), still, dl.content);
          this.markSubUpdated(still);
          this.applySubUsage(still, dl.usage);
          // 补下载 provider 成功后若派生配置也缺失，立即重建，避免出现
          // 「界面显示已下载/已更新，但配置不存在、应用按钮仍不可用」的悬挂状态。
          let hasConfig: boolean = false;
          try { hasConfig = fs.accessSync(directory + '/' + still.config); } catch (_e) { hasConfig = false; }
          if (!hasConfig) {
            try {
              const text: string = renderSubscriptionConfig(this.subConfigTemplate(), directory, still, dl.content, this.isOfficialKernel());
              this.writeTo(still.config, text);
            } catch (rebuildErr) {
              this.writeTo('sub-error.log', 'provider-rebuild ' + still.config + ' err=' + (rebuildErr as Error).message);
              toast(still.name + ' provider 已恢复，但生成配置失败：' + (rebuildErr as Error).message);
            }
          }
        } catch (e) {
          if (this.disposed) {
            return;
          }
          this.writeTo('sub-error.log', 'fail ' + item.name + ' err=' + (e as Error).message);
          toast(item.name + ' 订阅下载失败：' + (e as Error).message);
        }
      }
    } finally {
      this.ensuringProviders = false;
    }
  }

  /** 订阅配置是派生产物：每次进订阅页按当前模板重建，保证内核/模板升级后旧订阅也生效 */
  private rebuildSubscriptionConfigs(): void {
    const directory: string = this.ctxDir();
    for (const item of this.subs) {
      try {
        // Opening a list is not an update action and must not overwrite edits.
        if (fs.accessSync(directory + '/' + item.config)) { continue; }
        const content: string = fs.readTextSync(providerFilePath(directory, item));
        const text: string = renderSubscriptionConfig(this.subConfigTemplate(), directory, item, content, this.isOfficialKernel());
        this.writeTo(item.config, text);
      } catch (e) {
        // Keep unavailable subscriptions for explicit update/retry, but leave a trace for diagnosis.
        try {
          this.writeTo('sub-error.log', 'rebuild-skip ' + item.config + ' err=' + (e as Error).message);
        } catch (_) { /* sub-error.log write failure must not break opening subscriptions */ }
      }
    }
  }

  /** 修复旧版生成器留下的非法组默认出站；只重建命中校验的订阅派生配置，不覆盖正常或自编辑配置。 */
  private repairLegacySubscriptionConfigs(): void {
    try {
      const directory: string = this.ctxDir();
      let items: SubItem[] = this.subs;
      if (items.length === 0) {
        items = loadSubscriptions(directory);
      }
      for (let i = 0; i < items.length; i++) {
        const item: SubItem = items[i];
        const mode: string = item.mode ?? '';
        // 只迁移 reF1nd 模板派生订阅；full 是用户原始 JSON，官方内核走静态展开。
        if (mode === 'full' || this.isOfficialKernel()) {
          continue;
        }
        try {
          const cfgPath: string = directory + '/' + item.config;
          fs.accessSync(cfgPath);
          const problem: string = firstInvalidGroupDefault(fs.readTextSync(cfgPath));
          if (problem.length === 0) {
            continue;
          }
          const content: string = fs.readTextSync(providerFilePath(directory, item));
          const text: string = renderSubscriptionConfig(this.subConfigTemplate(), directory, item, content, this.isOfficialKernel());
          const stillBad: string = firstInvalidGroupDefault(text);
          if (stillBad.length > 0) {
            throw new Error(stillBad);
          }
          this.writeTo(item.config, text);
          this.writeTo('sub-error.log', 'repaired-default ' + item.config);
        } catch (e) {
          // 缺失 provider/手改非法 JSON 等无法确定能安全重建的情况跳过，交由更新订阅显式处理。
          try {
            this.writeTo('sub-error.log', 'repair-skip ' + item.config + ' err=' + (e as Error).message);
          } catch (_) { /* 单项日志失败不得阻断后续订阅修复 */ }
        }
      }
    } catch (e) {
      try {
        this.writeTo('sub-error.log', 'repair-scan fail err=' + (e as Error).message);
      } catch (_) { /* 日志失败不得阻断启动 */ }
    }
  }

  private subConfigTemplate(): string {
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    const raw: Uint8Array = ctx.resourceManager.getRawFileContentSync('config.json');
    const text: string = util.TextDecoder.create('utf-8').decodeToString(raw);
    return text.split('__RULES_DIR__').join(this.ctxDir() + '/abc')
      .split('__FILES_DIR__').join(this.ctxDir());
  }

  /** 记下订阅下载响应头里的用量快照并写回账本（local provider 不产生 subscriptionInfo） */
  private applySubUsage(item: SubItem, usage: SubUsage | null): void {
    let found: boolean = false;
    for (let i = 0; i < this.subs.length; i++) {
      if (this.subs[i].name === item.name && this.subs[i].config === item.config) {
        // 这次下载没带 subscription-userinfo 时清掉旧快照；否则写入新快照。
        applyUsageSnapshot(this.subs[i], usage, Date.now());
        found = true;
        break;
      }
    }
    if (!found) {
      return;
    }
    // 只改元素属性不会触发 @State 重绘（配置卡片的用量/更新时间会不刷新）：重新赋值数组
    this.subs = this.subs.slice(0);
    try {
      saveSubscriptions(this.ctxDir(), this.subs);
    } catch (e) {
      // 账本保存失败不影响订阅本身，但必须留下可追踪记录，不能再静默吞错
      this.writeTo('sub-error.log', 'ledger-save fail usage ' + item.name + ' err=' + (e as Error).message);
    }
  }

  /** 记录某订阅刚成功下载的时间（自动更新判断到期用） */
  private markSubUpdated(item: SubItem): void {
    for (let i = 0; i < this.subs.length; i++) {
      if (this.subs[i].name === item.name && this.subs[i].config === item.config) {
        this.subs[i].updatedAt = Date.now();
        break;
      }
    }
    // 让配置卡片的「更新时间」立即刷新
    this.subs = this.subs.slice(0);
    try {
      saveSubscriptions(this.ctxDir(), this.subs);
    } catch (e) {
      // 不能再静默吞错：更新时间写失败会让自动更新判断失效，写入诊断日志
      this.writeTo('sub-error.log', 'ledger-save fail updated ' + item.name + ' err=' + (e as Error).message);
    }
  }

  /**
   * 订阅到期自动更新（每 60 秒最多检查一次，只在界面活跃的 tick 里跑）。
   * 订阅配置用的是 type=local 的 provider（本地文件），内核不会按 interval 自己拉取；
   * 旧实现 interval 只存不用，界面写的「24h 自动更新」永远不会发生。
   */
  private autoUpdateDueSubs(): void {
    if (this.subBusy) {
      return;
    }
    const now: number = Date.now();
    if (now - this.subAutoCheckAt < 60000) {
      return;
    }
    this.subAutoCheckAt = now;
    // 重启后没进过订阅页时 this.subs 还是空的（只有 openSubscriptions 会 load）：
    // 惰性加载一次，否则自动更新永远因为 subs.length===0 直接 return。
    if (this.subs.length === 0) {
      try {
        this.subs = loadSubscriptions(this.ctxDir());
      } catch (e) {
        return;
      }
    }
    if (this.subs.length === 0) {
      return;
    }
    for (let i = 0; i < this.subs.length; i++) {
      const s: SubItem = this.subs[i];
      const last: number = s.updatedAt ?? 0;
      // 老订阅没有 updatedAt：先记成「现在」，避免升级后第一次启动就全员自动下载
      if (last <= 0) {
        s.updatedAt = now;
        try {
          saveSubscriptions(this.ctxDir(), this.subs);
        } catch (e) {
          // 回填时间戳写盘失败不能让自动更新判断静默漂移，写入诊断日志
          this.writeTo('sub-error.log', 'ledger-save fail backfill updatedAt err=' + (e as Error).message);
        }
        continue;
      }
      // 与订阅公共模块共用严格口径：脏值回退 24h、0 抬到 1h、超大钳到一年。
      const h: number = Number.parseInt(normalizeInterval(s.interval), 10);
      const intervalMs: number = h * 3600 * 1000;
      // 与 updateSubscription 的防重入 key 同口径（含 url）：同名 + 新 URL 的重建订阅不应被旧尝试记录挡住。
      const autoKey: string = s.name + '|' + s.url + '|' + s.config;
      if (now - last >= intervalMs && this.subAutoTried.indexOf(autoKey) < 0) {
        // 本会话只自动尝试一次，失败后不再每分钟重试（避免反复 toast / 耗流量）。
        // 但旧实现在调用前就记下额度：若此时用户正手动更新同一订阅，updateSubscription 被防重入挡掉，
        // 额度却被白白消耗，本会话再也不会自动更新。现在依据返回值：只有真正发起过才保留记录。
        this.subAutoTried.push(autoKey);
        this.updateSubscription(s, s.mode ?? 'nodes', true).then((result: string) => {
          if (result === 'busy' || result === 'stale') {
            const at: number = this.subAutoTried.indexOf(autoKey);
            if (at >= 0) {
              this.subAutoTried.splice(at, 1);
            }
          }
        }).catch((e: Object) => {
          this.writeTo('sub-error.log', 'auto-update failed: ' + JSON.stringify(e));
        });
      }
    }
  }

  /** 账本里的用量快照 → SubUsage；没有（旧订阅 / 机场没给头）时返回 null */
  private usageFromItem(sub: SubItem): SubUsage | null {
    if ((sub.usageAt ?? 0) <= 0) {
      return null;
    }
    return {
      upload: sub.usedUpload ?? 0,
      download: sub.usedDownload ?? 0,
      total: sub.usedTotal ?? 0,
      expire: sub.usedExpire ?? 0
    };
  }

  private async loadSubUsage(): Promise<void> {
    try {
    // 账本里的用量快照是本地数据：服务没启动也能显示。
    // 旧实现未启动直接 return → 打开订阅页只剩一排空。
    const canQuery: boolean = this.running || this.vpnOn;
    if (this.apiBase.length === 0) {
      return;
    }
    // 世代号 + 订阅快照：加载期间用户可能新增/删除订阅（this.subs 被替换）。
    // 旧实现直接按 this.subs 的索引生成 out，旧加载晚到会把结果按旧索引写回 → 用量错位。
    const gen: number = ++this.subUsageSeq;
    const items: SubItem[] = this.subs.slice(0);
    // 用量优先用「下载订阅时记下的 subscription-userinfo 快照」：
    // 当前订阅配置用的是 local provider，/providers/proxies 根本没有 subscriptionInfo。
    let needFallback: boolean = false;
    for (let i = 0; i < items.length; i++) {
      if (this.usageFromItem(items[i]) === null) {
        needFallback = true;
        break;
      }
    }
    // 旧订阅（没有快照）才走原来的 API / providers.json 兜底（remote provider 可能带 subscriptionInfo）
    let vpnProvidersRaw: string = '';
    if (needFallback && canQuery && this.vpnOn) {
      try {
        vpnProvidersRaw = fs.readTextSync(this.ctxDir() + '/providers.json');
      } catch (e) {
        vpnProvidersRaw = '';
      }
      let waited: number = 0;
      while (vpnProvidersRaw.length === 0 && waited < 4000 && !this.disposed &&
        gen === this.subUsageSeq) {
        await this.sleep(500);
        waited += 500;
        try {
          vpnProvidersRaw = fs.readTextSync(this.ctxDir() + '/providers.json');
        } catch (e) {
          vpnProvidersRaw = '';
        }
      }
    }
    const out: string[] = [];
    for (let i = 0; i < items.length; i++) {
      let u: SubUsage | null = this.usageFromItem(items[i]);
      if (u === null && canQuery) {
        if (this.vpnOn) {
          u = vpnProvidersRaw.length > 0 ? parseSubscriptionUsage(vpnProvidersRaw, items[i].tag) : null;
        } else {
          // 本机内核的 Clash API 带随机 secret（normalizeLocalConfig 注入），必须附带鉴权头，否则恒 401。
          u = await fetchSubscriptionUsage(this.apiBase, items[i].tag, this.clashHeaders());
          if (this.disposed) {
            return;
          }
        }
      }
      if (u === null) {
        out.push('');
        continue;
      }
      const used: number = u.upload + u.download;
      // formatBytes(0) 返回占位符 '—'（已有回归锁定其行为）；用量为 0 是有效数值，这里单独显示 0 B。
      const usedText: string = used === 0 ? '0 B' : formatBytes(used);
      let s: string = '已用 ' + usedText + ' / ' + formatBytes(u.total);
      if (u.expire > 0) {
        const d: Date = new Date(u.expire * 1000);
        s += ' · ' + d.getFullYear() + '-' + (d.getMonth() + 1) + '-' + d.getDate() + ' 到期';
      }
      out.push(s);
    }
    if (this.disposed || gen !== this.subUsageSeq) {
      return;
    }
    this.subUsage = out;
    this.subUsageLoaded = true;
    } catch (e) {
      // ignore
    }
  }

  private openSubDialog(): void {
    this.subUrl = '';
    this.subName = '';
    this.subMode = 'nodes';
    this.subError = '';
    // 订阅页里的「添加订阅」固定 24h；新建配置表单会自己选 interval
    this.newConfigInterval = '24h';
    this.showSubDialog = true;
  }

  private uniqueSubName(base: string): string {
    const names: string[] = [];
    for (let i = 0; i < this.subs.length; i++) {
      names.push(this.subs[i].name);
    }
    let name: string = base;
    let n: number = 2;
    while (names.indexOf(name) >= 0) {
      name = base + ' ' + n;
      n++;
    }
    return name;
  }

  private async doAddSubscription(): Promise<void> {
    if (this.subBusy) {
      return;
    }
    const url: string = this.subUrl.trim();
    if (!url.startsWith('https://')) {
      this.subError = '订阅地址必须是 https://（明文 http 会让订阅 token 在链路上裸奔）';
      return;
    }
    this.subBusy = true;
    let rollbackConfigPath: string = '';
    let rollbackProviderPath: string = '';
    let configBackupPath: string = '';
    let providerBackupPath: string = '';
    let configBackedUp: boolean = false;
    let providerBackedUp: boolean = false;
    let configWrote: boolean = false;
    let providerWrote: boolean = false;
    let committed: boolean = false;
    let cfgName: string = '';
    try {
      const filesDir: string = this.ctxDir();
      const template: string = this.subConfigTemplate();

      let name: string = this.subName.trim();
      if (name.length === 0) {
        name = this.uniqueSubName('订阅');
      }
      // 配置文件名与 provider 标签同源，都做安全化：订阅名含 / 或 .. 时
      // 直接拼路径会写到子目录甚至沙箱外
      const tag: string = sanitizeTag(name);
      cfgName = tag + '.json';
      // listConfigs 已过滤掉运行时文件，所以「同名已存在」拦不住保留名：
      // 订阅名填 subscriptions 会先生成 subscriptions.json、随后被账本覆盖。
      if (!this.isValidConfigName(cfgName)) {
        this.subError = '订阅名不可用：不能使用保留名或含路径字符';
        return;
      }
      if (this.listConfigs().includes(cfgName) ||
        loadSubscriptions(filesDir).some((entry: SubItem) => entry.config === cfgName || entry.tag === tag)) {
        this.subError = '同名配置或订阅已存在，换个名称';
        return;
      }

      const item: SubItem = {
        name: name,
        url: url,
        tag: tag,
        config: cfgName,
        interval: this.newConfigInterval.length > 0 ? this.newConfigInterval : '24h',
        mode: this.subMode
      };
      this.subError = '正在下载订阅…';
      const dl = await downloadSubscription(url);
      const content: string = dl.content;
      const now: number = Date.now();
      item.updatedAt = now;
      applyUsageSnapshot(item, dl.usage, now);
      if (filesDir !== this.ctxDir()) { throw new Error('内核已切换，请重新添加订阅'); }
      // await 之后重新检查（TOCTOU）：下载期间用户可能新建同名本地配置/订阅，
      // 或账本已有同名 tag 但配置文件缺失（listConfigs 看不到）。不复查会静默覆盖用户配置/产生重复账本项。
      if (this.listConfigs().includes(cfgName) ||
        loadSubscriptions(filesDir).some((entry: SubItem) => entry.config === cfgName || entry.tag === tag)) {
        throw new Error('同名配置或订阅已存在（可能在下载期间创建），已取消本次添加');
      }
      // PR: 按订阅模式（nodes / full）+ 内核类型统一渲染（官方内核为静态 outbounds）。
      const text: string = renderSubscriptionConfig(template, filesDir, item, content, this.isOfficialKernel());
      // reF1nd 内核走 local provider，渲染阶段不会解析订阅原文：写盘前做一次结构化校验，
      // 避免 HTML 错误页/乱码原文/空内容被当作成功订阅写入。
      // 内核本地 provider 支持 sing-box JSON、Clash YAML、SIP008 与原始链接（vless/vmess/trojan/ss/
      // hysteria2/tuic/anytls…），looksLikeProviderNodes 按同一口径判断；旧校验只看 parseNodeLinks
      // 能解析的 3 种，把 Clash YAML / SIP008 / 纯 vmess 链接订阅误判为无节点（r23 修复）。
      if (item.mode !== 'full' && !this.isOfficialKernel()) {
        const parsedNodes: Record<string, Object>[] = parseNodeLinks(content);
        if (parsedNodes.length === 0 && !looksLikeProviderNodes(content)) {
          throw new Error('订阅内容中没有可解析的节点（请检查链接或订阅格式）');
        }
      }
      JSON.parse(text); // 生成结果自检，避免写出坏配置
      const configPath: string = filesDir + '/' + cfgName;
      const providerPath: string = providerFilePath(filesDir, item);
      const backupStamp: string = Date.now().toString() + '.' + Math.floor(Math.random() * 1e9).toString();
      configBackupPath = configPath + '.bak.' + backupStamp;
      providerBackupPath = providerPath + '.bak.' + backupStamp;
      rollbackConfigPath = configPath;
      rollbackProviderPath = providerPath;
      // 新增前也做备份：同名 provider 可能是上次失败留下的孤儿，覆盖后若账本失败要能恢复。
      if (fs.accessSync(providerPath)) {
        fs.copyFileSync(providerPath, providerBackupPath);
        providerBackedUp = true;
      }
      if (fs.accessSync(configPath)) {
        fs.copyFileSync(configPath, configBackupPath);
        configBackedUp = true;
      }
      writeProviderFile(filesDir, item, content);
      providerWrote = true;
      this.writeTo(cfgName, text);
      configWrote = true;

      const items: SubItem[] = this.subs.slice(0);
      items.push(item);
      saveSubscriptions(filesDir, items);
      committed = true;
      this.subs = items;
      // 账本已提交，清理本轮备份（清理失败由启动时的过期临时文件清理兜底）
      try { if (configBackedUp && fs.accessSync(configBackupPath)) { fs.unlinkSync(configBackupPath); } } catch (_) { /* 备份清理失败不影响结果 */ }
      try { if (providerBackedUp && fs.accessSync(providerBackupPath)) { fs.unlinkSync(providerBackupPath); } } catch (_) { /* 备份清理失败不影响结果 */ }
      this.showSubDialog = false;
      // 新建配置表单（本地/远程 二合一）成功后也要关掉
      this.showCreateDialog = false;
      // 记下切到该订阅前的配置：删除「使用中」的订阅时用它回退（否则会退到列表第一项 WARP）
      if (this.activeConfig !== cfgName && this.listConfigs().includes(this.activeConfig)) {
        this.activeBeforeSub = this.activeConfig;
      }
      this.activeConfig = cfgName;
      this.configName = cfgName;
      this.refreshConfigs();
      this.activeConfig = cfgName;
      this.configName = cfgName;
      // 新增订阅会成为当前配置：持久化 activeConfig，否则重启后配置名对不上
      this.saveUiSettings();
      // 新订阅已有用量快照：立刻重算展示（旧实现新增后不刷新 → 用量空白）
      this.loadSubUsage();
      toast('已添加订阅，启动服务后由内核拉取节点');
    } catch (e) {
      const message: string = (e as Error).message;
      if (committed) {
        this.subError = '订阅已保存，但刷新界面失败：' + message;
        return;
      }
      const rollbackErrors: string[] = [];
      let keepConfigBackup: boolean = false;
      let keepProviderBackup: boolean = false;
      if (providerBackupPath.length > 0) {
        try {
          if (providerBackedUp) {
            fs.copyFileSync(providerBackupPath, rollbackProviderPath);
          } else if (providerWrote) {
            fs.unlinkSync(rollbackProviderPath);
          }
        } catch (re) {
          if (providerBackedUp) { keepProviderBackup = true; }
          rollbackErrors.push('provider: ' + (re as Error).message);
        }
      }
      if (configBackupPath.length > 0) {
        try {
          if (configBackedUp) {
            fs.copyFileSync(configBackupPath, rollbackConfigPath);
          } else if (configWrote) {
            fs.unlinkSync(rollbackConfigPath);
          }
        } catch (re) {
          if (configBackedUp) { keepConfigBackup = true; }
          rollbackErrors.push('config: ' + (re as Error).message);
        }
      }
      try { if (providerBackedUp && !keepProviderBackup && fs.accessSync(providerBackupPath)) { fs.unlinkSync(providerBackupPath); } } catch (_) { /* 备份清理失败不影响错误提示 */ }
      try { if (configBackedUp && !keepConfigBackup && fs.accessSync(configBackupPath)) { fs.unlinkSync(configBackupPath); } } catch (_) { /* 备份清理失败不影响错误提示 */ }
      if (rollbackErrors.length > 0) {
        const rollbackText: string = rollbackErrors.join('; ');
        try {
          this.writeTo('sub-error.log', 'add-rollback ' + cfgName + ' err=' + rollbackText);
        } catch (_) { /* 日志写失败不覆盖回滚错误 */ }
        this.subError = '生成配置失败：' + message + '；回滚异常：' + rollbackText;
      } else {
        this.subError = '生成配置失败：' + message;
      }
    } finally {
      this.subBusy = false;
    }
  }

  private applySubscription(item: SubItem): void {
    // 订阅配置可能从未生成（官方内核解析出 0 个节点时会被跳过）或被手工删掉；
    // 直接把不存在的文件名写进 activeConfig 会持久化坏值，之后启动必失败
    try {
      fs.accessSync(this.ctxDir() + '/' + item.config);
    } catch (e) {
      toast('该订阅没有可用配置，请先更新订阅');
      return;
    }
    if (this.activeConfig !== item.config && this.configs.includes(this.activeConfig)) {
      this.activeBeforeSub = this.activeConfig;
    }
    this.activeConfig = item.config;
    this.configName = item.config;
    this.refreshConfigs();
    this.activeConfig = item.config;
    this.configName = item.config;
    this.saveUiSettings();
    toast('已切换到「' + item.name + '」，重启服务后生效');
  }

  private removeSubscription(item: SubItem): void {
    const wasActive: boolean = this.activeConfig === item.config;
    const back: string = this.activeBeforeSub;
    const directory: string = this.ctxDir();
    // 同名订阅可能对应不同 config（旧账本脏数据）：只删除 name+config 都匹配的条目，
    // 不能只按 name 过滤，否则会误删同名但配置不同的订阅。
    const items: SubItem[] = this.subs.filter((s: SubItem) => !(s.name === item.name && s.config === item.config));
    try {
      saveSubscriptions(directory, items);
    } catch (e) {
      toast('删除订阅失败：' + (e as Error).message);
      return;
    }
    this.subs = items;
    const cleanupErr: string = cleanupSubscriptionFiles(directory, [item], items);
    this.subUsage = [];
    this.refreshConfigs();
    // 回退优先回到「切到订阅之前」的配置，而不是列表第一项（真机实测会退到 WARP MASQUE，
    // 且界面显示 WARP 而内核还在跑旧配置 → 状态不一致）
    if (wasActive && back.length > 0 && back !== item.config && this.configs.includes(back)) {
      this.activeConfig = back;
      this.configName = back;
    }
    if (wasActive) {
      this.activeBeforeSub = '';
    }
    // 删掉的是当前激活配置时 refreshConfigs 只会在内存里回退 activeConfig，
    // 不落盘的话重启又读回被删掉的配置名 → 启动失败。
    this.saveUiSettings();
    // 删除后重算剩余订阅的用量展示（旧实现清空 subUsage 后不重算 → 剩余项用量消失）
    this.loadSubUsage();
    if (cleanupErr.length > 0) {
      try {
        this.writeTo('sub-error.log', 'remove-cleanup ' + item.name + ' err=' + cleanupErr);
      } catch (_) { /* 日志写失败不覆盖删除结果 */ }
      toast('已删除订阅 ' + item.name + '，但部分文件清理失败');
    } else {
      toast('已删除订阅 ' + item.name);
    }
  }

  /**
   * 更新一条订阅（下载 → 校验 → 原子提交 config/provider/账本，失败逆序回滚）。
   * 返回 'done' 成功；'busy' 同一订阅已有更新在进行（本次被防重入挡掉，未发起任何操作）；
   * 'failed' 失败已回滚/回退；'stale' 下载期间订阅被删除或替换、或内核目录已切换，结果作废。
   * autoUpdateDueSubs 依赖该结果区分「真正尝试过」与「被挡掉」，后者不应消耗本会话的自动更新额度。
   */
  private async updateSubscription(item: SubItem, mode: string = item.mode ?? 'nodes',
    auto: boolean = false): Promise<string> {
    // 防重入：自动更新与手动「立即更新」可能撞在一起（同一订阅下载两次、写盘互相覆盖）
    // 同名订阅可对应不同 config（旧账本脏数据）：key 加入 config 维度避免互相阻塞。
    const key: string = item.name + '|' + item.url + '|' + item.config;
    if (this.subUpdating.indexOf(key) >= 0) {
      // 旧实现在此静默 return：自动更新已消耗「本会话只试一次」的额度却没有真的更新；
      // 用户切换订阅模式时也无任何提示。非自动调用给可见反馈。
      if (!auto) {
        toast('「' + item.name + '」正在更新，请稍后再试');
      }
      return 'busy';
    }
    this.subUpdating.push(key);
    if (!auto) {
      toast('正在更新 ' + item.name + '…');
    }
    const directory: string = this.ctxDir();
    const configPath: string = directory + '/' + item.config;
    const providerPath: string = providerFilePath(directory, item);
    const backupStamp: string = Date.now().toString() + '.' + Math.floor(Math.random() * 1e9).toString();
    const configBackupPath: string = configPath + '.bak.' + backupStamp;
    const providerBackupPath: string = providerPath + '.bak.' + backupStamp;
    let configBackedUp: boolean = false;
    let providerBackedUp: boolean = false;
    let configWrote: boolean = false;
    let providerWrote: boolean = false;
    let committed: boolean = false;
    const rollbackErrors: string[] = [];
    try {
      const dl = await downloadSubscription(item.url);
      const content: string = dl.content;
      // 下载期间用户可能已删除这条订阅、或删掉后又新建了同名但不同 URL 的订阅：
      // 只按 name 判会把旧内容写进新订阅的配置/provider。改成 name+config+url 都要对上。
      const current: SubItem | undefined = this.subs.find((entry: SubItem) => entry.name === item.name && entry.config === item.config);
      if (!current || current.url !== item.url || directory !== this.ctxDir()) { return 'stale'; }
      const next: SubItem = { name: current.name, url: current.url, tag: current.tag, config: current.config, interval: current.interval, mode: mode };
      next.updatedAt = Date.now();
      // 先继承旧账本的用量快照再应用响应头：applyUsageSnapshot 只更新本轮实际下发的字段，
      // 若不继承，部分响应头（常见仅 upload/download）会把缺失的 total/expire 落盘成 undefined→0。
      next.usedUpload = current.usedUpload;
      next.usedDownload = current.usedDownload;
      next.usedTotal = current.usedTotal;
      next.usedExpire = current.usedExpire;
      next.usageAt = current.usageAt;
      // 时间与用量和新 provider/config 一起只提交一次账本，避免三次写入互相覆盖/半成功。
      applyUsageSnapshot(next, dl.usage, next.updatedAt);
      // Existing reF1nd node subscriptions keep user edits and hot-reload only
      // their provider. Mode transitions, full profiles and official static
      // subscriptions must replace the generated config as well.
      // 先判定 providerOnly 再决定是否渲染：纯 provider 热更新不写 config，
      // 旧顺序先无条件 renderSubscriptionConfig，模板/渲染错误会白白阻断更新。
      let configExists: boolean = false;
      try {
        configExists = fs.accessSync(configPath);
      } catch (_) { /* 配置可能被手工删除，按需要重建处理 */ }
      const providerOnly: boolean = mode === 'nodes' && (current.mode ?? 'nodes') === 'nodes' &&
        !this.isOfficialKernel() && configExists;
      // 任何非 full 路径（不只 providerOnly）都要先校验下载内容确实是可解析的节点：
      // 否则 HTTP 200 的网页/乱码/空 base64 会覆盖原本可用的 provider，甚至整份重渲染出坏配置，
      // 界面却提示「已更新」。与新增订阅同一口径，不通过则抛错→回滚。
      if (mode !== 'full') {
        const parsedNodes: Record<string, Object>[] = parseNodeLinks(content);
        if (this.isOfficialKernel()) {
          if (parsedNodes.length === 0) {
            throw new Error('官方内核只支持可解析的节点订阅；完整 sing-box JSON 请选择完整配置模式；已保留旧节点');
          }
        } else if (parsedNodes.length === 0 && !looksLikeProviderNodes(content)) {
          throw new Error('订阅内容中没有可解析的节点（请检查链接或订阅格式）；已保留旧节点');
        }
      }
      // 失败回滚：写任何文件前先备份旧内容；任一步失败按逆序恢复，避免 provider 已换新、
      // 配置/账本仍是旧的半成功状态（内核重载时节点与规则不匹配）。
      if (!providerOnly) {
        if (configExists) {
          fs.copyFileSync(configPath, configBackupPath);
          configBackedUp = true;
        }
      }
      let providerExists: boolean = false;
      try {
        providerExists = fs.accessSync(providerPath);
      } catch (_) { /* provider 缺失时无需备份 */ }
      if (providerExists) {
        fs.copyFileSync(providerPath, providerBackupPath);
        providerBackedUp = true;
      }
      if (!providerOnly) {
        const text: string = renderSubscriptionConfig(this.subConfigTemplate(), directory, next, content, this.isOfficialKernel());
        this.writeTo(current.config, text);
        configWrote = true;
      }
      writeProviderFile(directory, next, content);
      providerWrote = true;
      const updatedSubs: SubItem[] = this.subs.map((entry: SubItem): SubItem => {
        if (entry.name === current.name && entry.config === current.config) {
          return next;
        }
        return entry;
      });
      saveSubscriptions(directory, updatedSubs);
      committed = true;
      this.subs = updatedSubs;
      // 成功后清理备份
      try { if (configBackedUp && fs.accessSync(configBackupPath)) { fs.unlinkSync(configBackupPath); } } catch (_) { /* 备份清理失败不影响结果 */ }
      try { if (providerBackedUp && fs.accessSync(providerBackupPath)) { fs.unlinkSync(providerBackupPath); } } catch (_) { /* 备份清理失败不影响结果 */ }
      toast('已更新 ' + current.name + (providerOnly ? '，内核会自动重载（不生效就重启服务）' : '，重启服务后生效'));
      this.loadSubUsage();
      return 'done';
    } catch (e) {
      const message: string = (e as Error).message;
      if (committed) {
        // 账本已提交，不能再用旧文件回滚导致磁盘与账本错配。
        toast('更新已保存，但刷新界面失败：' + message);
        return 'done';
      }
      // 逆序回滚：恢复 provider、配置旧内容；账本回退为更新前条目。
      let keepProviderBackup: boolean = false;
      let keepConfigBackup: boolean = false;
      try {
        if (providerBackedUp) {
          fs.copyFileSync(providerBackupPath, providerPath);
        } else if (providerWrote) {
          fs.unlinkSync(providerPath);
        }
      } catch (re) {
        if (providerBackedUp) { keepProviderBackup = true; }
        rollbackErrors.push('provider: ' + (re as Error).message);
      }
      try {
        if (configBackedUp) {
          fs.copyFileSync(configBackupPath, configPath);
        } else if (configWrote) {
          fs.unlinkSync(configPath);
        }
      } catch (re) {
        if (configBackedUp) { keepConfigBackup = true; }
        rollbackErrors.push('config: ' + (re as Error).message);
      }
      // 恢复失败的备份必须保留，不能为了清理临时文件把最后一份旧内容删掉。
      try { if (configBackedUp && !keepConfigBackup && fs.accessSync(configBackupPath)) { fs.unlinkSync(configBackupPath); } } catch (_) { /* 备份清理失败不影响错误提示 */ }
      try { if (providerBackedUp && !keepProviderBackup && fs.accessSync(providerBackupPath)) { fs.unlinkSync(providerBackupPath); } } catch (_) { /* 备份清理失败不影响错误提示 */ }
      if (rollbackErrors.length > 0) {
        const rollbackText: string = rollbackErrors.join('; ');
        try {
          this.writeTo('sub-error.log', 'update-rollback ' + item.config + ' err=' + rollbackText);
        } catch (_) { /* 日志写失败不覆盖回滚错误 */ }
        toast('更新失败：' + message + '；回滚异常：' + rollbackText);
      } else {
        toast('更新失败：' + message);
      }
      return 'failed';
    } finally {
      const idx: number = this.subUpdating.indexOf(key);
      if (idx >= 0) {
        this.subUpdating.splice(idx, 1);
      }
    }
  }

  private async shareConfigFile(name: string): Promise<void> {
    let targetUri: string = '';
    let targetTouched: boolean = false;
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      // 配置在内核目录 files/<kernel> 下；读 filesDir 根会恒失败（导出/分享 100% 不可用）
      const content: string = fs.readTextSync(this.ctxDir() + '/' + name);
      const dp: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
      const opts: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      opts.newFileNames = [name];
      const uris: string[] = await dp.save(opts);
      if (uris.length === 0) {
        return;
      }
      const bytes: Uint8Array = new util.TextEncoder().encodeInto(content);
      const expectedBytes: number = content.length === 0 ? 0 : bytes.byteLength;
      targetUri = uris[0];
      const out = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      targetTouched = true;
      // fs.writeSync(string) 返回的是「实际写入的字节数」，不是 JS 字符串长度：
      // 旧实现拿它和 content.length（UTF-16 码元数）比较，任何含中文/emoji 的配置
      // 都会在完整写出后被误判为「写入不完整」；而且单次写可能短写，必须循环写余量。
      let writtenChars: number = 0;
      try {
        while (writtenChars < expectedBytes) {
          const remaining: ArrayBuffer = bytes.buffer.slice(bytes.byteOffset + writtenChars,
            bytes.byteOffset + expectedBytes);
          const n: number = fs.writeSync(out.fd, remaining);
          if (n <= 0) {
            break;
          }
          writtenChars += n;
        }
      } finally {
        fs.closeSync(out);
      }
      if (writtenChars !== expectedBytes) {
        throw new Error('写入不完整：' + writtenChars.toString() + '/' + expectedBytes.toString() + ' 字节');
      }
      toast('已导出到所选位置');
    } catch (e) {
      // 目标已按 TRUNC 创建：写出失败/短写时删掉半截文件，避免留下看似有效的损坏配置。
      if (targetTouched && targetUri.length > 0) {
        try { fs.unlinkSync(targetUri); } catch (_clean) { /* picker URI 可能不允许删除 */ }
      }
      toast('导出失败：' + (e as Error).message);
    }
  }

  private readUriText(uri: string, maxBytes: number = 16 * 1024 * 1024): string {
    const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const stat = fs.statSync(file.fd);
      const size: number = Number.isFinite(stat.size) && stat.size > 0 ? stat.size : 0;
      // 分享/选择面板可能返回任意大小的文件：先看 stat，避免 new ArrayBuffer(size) 直接 OOM。
      if (size > maxBytes) {
        throw new Error('文件过大（上限 ' + Math.floor(maxBytes / 1024 / 1024).toString() + ' MB）');
      }
      // 单次 readSync 可能短读（文件系统/URI 只返回一部分）：循环读满或读到 EOF，
      // 只解码实际读到的字节，避免尾部 0 字节变成 \u0000 或内容被悄悄截断。
      const chunks: Uint8Array[] = [];
      let offset: number = 0;
      if (size > 0) {
        while (offset < size) {
          const want: number = Math.min(1024 * 1024, size - offset);
          const part: ArrayBuffer = new ArrayBuffer(want);
          const n: number = fs.readSync(file.fd, part);
          if (n <= 0) {
            break;
          }
          chunks.push(new Uint8Array(part, 0, n));
          offset += n;
        }
      } else {
        // 部分文件提供方 stat.size 返回 0（注释早已承认），旧实现 new ArrayBuffer(0)
        // 且循环不执行，任何选择导入都会被读成空串。这里按块读至 EOF 并限制上限。
        while (true) {
          const part: ArrayBuffer = new ArrayBuffer(1024 * 1024);
          const n: number = fs.readSync(file.fd, part);
          if (n <= 0) {
            break;
          }
          if (offset + n > maxBytes) {
            throw new Error('文件过大（上限 ' + Math.floor(maxBytes / 1024 / 1024).toString() + ' MB）');
          }
          chunks.push(new Uint8Array(part, 0, n));
          offset += n;
        }
      }
      const all: Uint8Array = new Uint8Array(offset);
      let copied: number = 0;
      for (let c = 0; c < chunks.length; c++) {
        all.set(chunks[c], copied);
        copied += chunks[c].length;
      }
      return util.TextDecoder.create('utf-8').decodeToString(all);
    } finally {
      fs.closeSync(file);
    }
  }

  private writeTo(name: string, content: string): void {
    // 统一走「临时文件 + rename」：编辑器保存、订阅配置、UI 设置被系统杀进程时
    // 不会留下半截 JSON（读侧会直接当损坏文件丢掉全部设置/订阅）
    writeTextAtomic(this.ctxDir() + '/' + name, content);
  }

  private writeDefaultTo(name: string): void {
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const raw: Uint8Array = ctx.resourceManager.getRawFileContentSync('config.json');
      const text: string = util.TextDecoder.create('utf-8').decodeToString(raw);
      // 配置实际存放在内核目录 files/<kernel>，规则集也在该目录下；
      // 用 filesDir 根会生成指向 files/abc 的坏路径（内核启动时报规则集打不开）
      const dir: string = this.ctxDir();
      const filled: string = text.split('__RULES_DIR__').join(dir + '/abc')
        .split('__FILES_DIR__').join(dir);
      this.writeTo(name, filled);
    } catch (e) {
      toast('写入默认配置失败：' + (e as Error).message);
    }
  }

  /** 编辑页 JSON 实时校验：'' 合法，否则是解析报错信息 */
  private refreshEditorError(): void {
    if (this.editorText.trim().length === 0) {
      this.editorError = '内容为空';
      return;
    }
    this.editorError = validateKernelConfig(this.editorText);
  }

  private editorLineCount(): number {
    if (this.editorText.length === 0) {
      return 0;
    }
    return this.editorText.split('\n').length;
  }

  /** 官方编辑器右上角的 Format：把 JSON 重新缩进成 2 空格 */
  private formatEditorText(): void {
    try {
      const obj: Object = JSON.parse(this.editorText) as Object;
      this.editorText = JSON.stringify(obj, null, 2);
      this.refreshEditorError();
      toast('已格式化 JSON');
    } catch (e) {
      this.editorError = (e as Error).message;
      toast('JSON 语法错误，无法格式化：' + (e as Error).message);
    }
  }

  private openEditor(): void {
    try {
      this.editorText = fs.readTextSync(this.ctxDir() + '/' + this.editingFile);
      this.refreshEditorError();
      this.showEditor = true;
    } catch (e) {
      toast('读取配置失败：' + (e as Error).message);
    }
  }

  private saveConfig(): void {
    // 保存前先校验 JSON：原子覆盖会把唯一可用的配置销毁，内核启动也会直接失败，
    // 用户只能恢复默认（而默认配置生成路径本身也可能有 bug）
    try {
      JSON.parse(this.editorText);
    } catch (e) {
      this.editorError = (e as Error).message;
      toast('JSON 语法错误，未保存：' + (e as Error).message);
      return;
    }
    // 语法合法 ≠ 结构可用：`[1,2,3]`、`null`、`{"inbounds":"x"}` 都能过 JSON.parse，
    // 但启动时会在 proxyOnlyConfig 里抛 TypeError，用户只看到「启动异常」。这里提前拦住。
    const structural: string = validateKernelConfig(this.editorText);
    if (structural.length > 0) {
      this.editorError = structural;
      toast('配置结构有误，未保存：' + structural);
      return;
    }
    try {
      this.writeTo(this.editingFile, this.editorText);
      this.activeConfig = this.editingFile;
      this.refreshConfigs();
      // 保存编辑后当前配置可能被切换：持久化 activeConfig
      this.saveUiSettings();
      this.editorError = '';
      this.showEditor = false;
      toast('已保存，重启内核后生效');
    } catch (e) {
      toast('保存失败：' + (e as Error).message);
    }
  }

  private restoreDefaultConfig(): void {
    this.writeDefaultTo(this.editingFile.length > 0 ? this.editingFile : this.activeConfig);
    this.openEditor();
    toast('已恢复默认内容');
  }

  /**
   * 把「节点名 → 服务器地址」记下来，用于在连接面板里显示"隧道"入口。
   * 静态节点直接从配置的 outbounds 里取；
   * 订阅节点在配置文件里是没有 server 字段的（内核从 provider 动态加载），
   * 所以还要读 provider 文件，并按内核的命名规则加上「订阅名/」前缀。
   */
  private loadNodeServers(): void {
    const list: NodeServer[] = [];
    let cfg: Record<string, Object> | undefined = undefined;
    try {
      const text: string = fs.readTextSync(this.ctxDir() + '/' + this.activeConfig);
      cfg = JSON.parse(text) as Record<string, Object>;
    } catch (e) {
      cfg = undefined;
    }
    if (cfg !== undefined) {
      // outbounds/providers 来自用户可编辑的配置：可能是非数组（对象/字符串），
      // 数组里也可能混进 null/标量（手写配置、导入外部配置）。旧实现直接 `as Object[]`
      // 再 `arr[i]['tag']`，遇到 null 元素会抛 TypeError，而本方法在 .onAppear 初始化链里
      // 没有 try 包裹 —— 一次抛错就会让后面的设置加载/轮询启动全部跳过，页面卡在初始态。
      const rawOutbounds: Object | undefined = cfg['outbounds'];
      const arr: Object[] = Array.isArray(rawOutbounds) ? rawOutbounds as Object[] : [];
      this.collectNodeServers(arr, '', list);

      const rawProvs: Object | undefined = cfg['providers'];
      const provs: Object[] = Array.isArray(rawProvs) ? rawProvs as Object[] : [];
      for (let i = 0; i < provs.length; i++) {
        const provRaw: Object | undefined = provs[i];
        if (provRaw === null || provRaw === undefined || typeof provRaw !== 'object' || Array.isArray(provRaw)) {
          continue;
        }
        const prov: Record<string, Object> = provRaw as Record<string, Object>;
        const ptag: string = prov['tag'] !== undefined ? prov['tag'].toString() : '';
        const path: string = prov['path'] !== undefined ? prov['path'].toString() : '';
        if (ptag.length === 0 || path.length === 0) {
          continue;
        }
        try {
          const ptext: string = fs.readTextSync(path);
          const pobj: Record<string, Object> = JSON.parse(ptext) as Record<string, Object>;
          const parr: Object[] = (pobj['outbounds'] as Object[]) ?? [];
          this.collectNodeServers(parr, ptag + '/', list);
        } catch (e) {
          // provider 内容还没落盘就跳过
        }
      }
    }
    this.nodeServers = list;
  }

  private collectNodeServers(arr: Object[], prefix: string, list: NodeServer[]): void {
    for (let i = 0; i < arr.length; i++) {
      // 数组元素未必是对象：null / 数字 / 字符串都会让 rec['tag'] 抛错或产生幽灵节点，直接跳过
      const item: Object | undefined = arr[i];
      if (item === null || item === undefined || typeof item !== 'object' || Array.isArray(item)) {
        continue;
      }
      const rec: Record<string, Object> = item as Record<string, Object>;
      const tag: string = rec['tag'] !== undefined ? rec['tag'].toString() : '';
      const server: string = rec['server'] !== undefined ? rec['server'].toString() : '';
      const port: string = rec['server_port'] !== undefined ? rec['server_port'].toString() : '';
      if (tag.length > 0 && server.length > 0 && port.length > 0) {
        list.push({ name: prefix + tag, addr: server + ':' + port });
      }
    }
  }

  // ---------------- 流量详情 ----------------
  private async openTraffic(isUp: boolean): Promise<void> {
    const request: number = ++this.trafficRequest;
    this.trafficMode = isUp ? 1 : 0;
    this.showTraffic = true;
    this.trafficRows = [];
    await this.openConns(true);
    if (!this.showTraffic || request !== this.trafficRequest || this.disposed) { return; }
    this.buildTrafficRows();
  }

  private async refreshTraffic(): Promise<void> {
    const request: number = ++this.trafficRequest;
    await this.openConns(true);
    if (!this.showTraffic || request !== this.trafficRequest || this.disposed) { return; }
    this.buildTrafficRows();
  }

  /** 按目标主机（没有 host 就用 IP:端口）聚合内核连接的上/下行 */
  private buildTrafficRows(): void {
    const map: Map<string, TrafficRow> = new Map();
    for (let i = 0; i < this.connList.length; i++) {
      const c: ConnDetail = this.connList[i];
      if (c.type === 'tunnel') {
        continue;
      }
      let key: string = c.host;
      if (key.length === 0) {
        key = c.destIP.length > 0 ? c.destIP + ':' + c.destPort : c.chain;
      }
      if (key.length === 0) {
        continue;
      }
      const cur: TrafficRow | undefined = map.get(key);
      if (cur === undefined) {
        map.set(key, { label: key, up: c.upload, down: c.download, count: 1 });
      } else {
        cur.up += c.upload;
        cur.down += c.download;
        cur.count += 1;
      }
    }
    const rows: TrafficRow[] = [];
    map.forEach((v: TrafficRow) => {
      rows.push(v);
    });
    const up: boolean = this.trafficMode === 1;
    rows.sort((a: TrafficRow, b: TrafficRow) => up ? (b.up - a.up) : (b.down - a.down));
    this.trafficRows = rows.slice(0, 12);
  }

  @Builder
  TrafficChip(label: string, mode: number) {
    Text(label)
      .fontSize(13)
      .fontColor(this.trafficMode === mode ? TEXT : TEXT_DIM)
      .backgroundColor(this.trafficMode === mode ? CARD_BTN : CARD_INNER)
      .height(32)
      .layoutWeight(1)
      .textAlign(TextAlign.Center)
      .borderRadius(10)
      .onClick(() => {
        this.trafficMode = mode;
        this.buildTrafficRows();
      })
  }

  @Builder
  TrafficPanel() {
    Column() {
      Column({ space: 10 }) {
        Row({ space: 10 }) {
          Text('流量详情').fontSize(17).fontColor(TEXT)
          Blank()
          Text('刷新').fontSize(13).fontColor(ACCENT).onClick(() => {
            this.refreshTraffic();
          })
          Text('关闭').fontSize(13).fontColor(TEXT_DIM).onClick(() => {
            this.trafficRequest++;
            this.showTraffic = false;
          })
        }
        .width('100%')

        Row({ space: 8 }) {
          this.TrafficChip('按下载', 0)
          this.TrafficChip('按上传', 1)
        }
        .width('100%')

        Text('本次已用 ' + formatBytes(this.upTotal + this.downTotal) +
          ' · 当前 ' + this.formatSpeed(this.upSpeed) + ' ↑ / ' + this.formatSpeed(this.downSpeed) + ' ↓')
          .fontSize(11)
          .fontColor(TEXT_DIM)
          .width('100%')


        Text('连接（按目标聚合）').fontSize(12).fontColor(TEXT_DIM).width('100%').margin({ top: 4 })

        if (this.trafficRows.length === 0) {
          Text('暂无连接').fontSize(13).fontColor(TEXT_DIM).width('100%').height(90)
            .textAlign(TextAlign.Center)
        }

        List({ space: 6 }) {
          ForEach(this.trafficRows, (r: TrafficRow) => {
            ListItem() {
              Row({ space: 8 }) {
                Text(r.label).fontSize(13).fontColor(TEXT).layoutWeight(1).maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(r.count + ' 条').fontSize(11).fontColor(TEXT_DIM)
                Text(this.trafficMode === 1 ? formatBytes(r.up) : formatBytes(r.down))
                  .fontSize(12)
                  .fontColor(TEXT_DIM)
                  .width(78)
                  .textAlign(TextAlign.End)
              }
              .width('100%')
              .height(40)
              .padding({ left: 10, right: 10 })
              .borderRadius(10)
              .backgroundColor(CARD_INNER)
            }
          }, (r: TrafficRow) => r.label)
        }
        .constraintSize({ maxHeight: 260 })
        .scrollBar(BarState.Off)

        Button('关闭')
          .width('100%')
          .height(44)
          .margin({ top: 4 })
          .backgroundColor(CARD_BTN)
          .fontColor(TEXT)
          .onClick(() => {
            this.trafficRequest++;
            this.showTraffic = false;
          })
      }
      .width('92%')
      .padding(16)
      .backgroundColor(CARD)
      .borderRadius(22)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.scrim'))
    .backgroundBlurStyle(BlurStyle.BACKGROUND_THIN)
  }
  private async openConns(silent: boolean = false): Promise<void> {
    if (this.disposed) {
      return;
    }
    this.loadNodeServers();
    if (!silent) {
      this.showConns = true;
    }
    if (this.vpnOn) {
      // VPN 模式下主进程连不上 9090，直接读扩展写的 traffic.json，别让面板先空 2.5 秒
      this.refreshConnsFromFile();
      return;
    }
    let raw: string = '';
    try {
      const client = http.createHttp();
      try {
        const resp = await client.request(this.apiBase + '/connections', {
          method: http.RequestMethod.GET,
          connectTimeout: 2500,
          readTimeout: 2500,
          header: this.clashHeaders(),
          expectDataType: http.HttpDataType.STRING
        });
        if (resp.responseCode === 200) {
          raw = resp.result.toString();
        }
      } finally {
        // 旧实现只在成功分支 destroy，请求抛错时会漏掉 http 客户端
        client.destroy();
      }
    } catch (e) {
      raw = '';
    }
    if (raw === '') {
      try {
        raw = fs.readTextSync(this.ctxDir() + '/traffic.json');
      } catch (e) {
        raw = '';
      }
    }
    if (this.disposed) {
      return;
    }
    this.buildConnList(raw);
  }

  private refreshConnsFromFile(): void {
    let raw: string = '';
    try {
      raw = fs.readTextSync(this.ctxDir() + '/traffic.json');
    } catch (e) {
      raw = '';
    }
    this.buildConnList(raw);
    // 流量详情面板打开时同步重算按目标聚合：tick 每 2 秒刷新 connList，旧实现只更新了连接列表，
    // 聚合行数值/排序保持打开瞬间的快照，必须手动点「刷新」才变。
    if (this.showTraffic) {
      this.buildTrafficRows();
    }
  }

  private buildConnList(raw: string): void {
    const list: ConnDetail[] = [];
    let parsedOk: boolean = false;
    if (raw !== '') {
      try {
        const parsedRoot: Object = JSON.parse(raw) as Object;
        if (parsedRoot !== null && parsedRoot !== undefined && typeof parsedRoot === 'object' &&
          !Array.isArray(parsedRoot)) {
          parsedOk = true;
          const obj: Record<string, Object> = parsedRoot as Record<string, Object>;
          const textOf = (rec: Record<string, Object>, key: string): string => {
            const v: Object | undefined = rec[key];
            return v === undefined || v === null ? '' : v.toString();
          };
          const numOf = (rec: Record<string, Object>, key: string): number => {
            const v: Object | undefined = rec[key];
            if (v === undefined || v === null) {
              return 0;
            }
            const n: number = Number(v.toString());
            return Number.isFinite(n) ? n : 0;
          };
          this.tunUpTotal = numOf(obj, 'uploadTotal');
          this.tunDownTotal = numOf(obj, 'downloadTotal');
          const rawConns: Object | undefined = obj['connections'];
          const arr: Object[] = Array.isArray(rawConns) ? rawConns as Object[] : [];
          for (let i = 0; i < arr.length && list.length < 200; i++) {
            const rawItem: Object | undefined = arr[i];
            // traffic.json 可能来自内核错误页/半写文件：数组元素可能是 null/标量，
            // metadata/chains 也可能是错误类型；逐项校验，单条坏数据不能让整张连接列表消失。
            if (rawItem === null || rawItem === undefined || typeof rawItem !== 'object' ||
              Array.isArray(rawItem)) {
              continue;
            }
            const item: Record<string, Object> = rawItem as Record<string, Object>;
            let meta: Record<string, Object> = {};
            const rawMeta: Object | undefined = item['metadata'];
            if (rawMeta !== undefined && rawMeta !== null && typeof rawMeta === 'object' &&
              !Array.isArray(rawMeta)) {
              meta = rawMeta as Record<string, Object>;
            }
            const destIP: string = textOf(meta, 'destinationIP');
            const destPort: string = textOf(meta, 'destinationPort');
            const metaHost: string = textOf(meta, 'host');
            const host: string = metaHost.length > 0 ? metaHost : (destIP + ':' + destPort);
            const chainNames: string[] = [];
            const rawChains: Object | undefined = item['chains'];
            if (Array.isArray(rawChains)) {
              const chainArr: Object[] = rawChains as Object[];
              for (let j = 0; j < chainArr.length; j++) {
                const rawName: Object | undefined = chainArr[j];
                if (typeof rawName === 'string' && (rawName as string).length > 0) {
                  chainNames.push(rawName as string);
                }
              }
            }
            list.push({
              id: textOf(item, 'id'),
              host: host,
              chain: chainNames.join(' → '),
              upload: numOf(item, 'upload'),
              download: numOf(item, 'download'),
              network: textOf(meta, 'network'),
              type: textOf(meta, 'type'),
              sourceIP: textOf(meta, 'sourceIP'),
              sourcePort: textOf(meta, 'sourcePort'),
              destIP: destIP,
              destPort: destPort,
              rule: textOf(item, 'rule'),
              rulePayload: textOf(item, 'rulePayload'),
              start: textOf(item, 'start'),
              processPath: textOf(meta, 'processPath')
            });
          }
          const tunnelRows: ConnDetail[] = [];
          const names: string[] = [];
          const leaf: string = this.currentLeaf();
          if (leaf.length > 0) {
            names.push(leaf);
          }
          for (let i = 0; i < list.length; i++) {
            const parts: string[] = list[i].chain.split(' → ');
            for (let j = 0; j < parts.length; j++) {
              if (parts[j].length > 0 && names.indexOf(parts[j]) < 0) {
                names.push(parts[j]);
              }
            }
          }
          const added: string[] = [];
          for (let i = 0; i < this.nodeServers.length; i++) {
            const ns: NodeServer = this.nodeServers[i];
            if (names.indexOf(ns.name) < 0 || added.indexOf(ns.addr) >= 0) {
              continue;
            }
            added.push(ns.addr);
            tunnelRows.push(this.makeTunnelRow(ns.addr, ns.name));
          }
          if (tunnelRows.length === 0) {
            tunnelRows.push(this.makeTunnelRow('—', ''));
          }
          this.connList = tunnelRows.concat(list);
        }
      } catch (e) {
        parsedOk = false;
      }
    }
    if (!parsedOk) {
      this.connList = [this.makeTunnelRow('—', '')];
    }
    this.connUpdatedAt = this.hms();
  }

  private makeTunnelRow(addr: string, node: string): ConnDetail {
    const c: number = addr.lastIndexOf(':');
    const ip: string = c > 0 ? addr.substring(0, c) : addr;
    const port: string = c > 0 ? addr.substring(c + 1) : '';
    const chain: string = node.length > 0
      ? '内核隧道 · ' + node + '（受保护，绕过 TUN）'
      : '内核隧道（受保护，绕过 TUN）';
    return {
      id: 'tunnel:' + addr + ':' + node,
      host: addr === '—' ? '隧道 → —' : '隧道 → ' + addr,
      chain: chain,
      upload: 0,
      download: 0,
      network: 'tcp',
      type: 'tunnel',
      sourceIP: '',
      sourcePort: '',
      destIP: ip,
      destPort: port,
      rule: 'protectProcessNet',
      rulePayload: '',
      start: '',
      processPath: ''
    };
  }

  /**
   * 启动系统代理（VPN 扩展里的内核）。
   * auto = true 时用于"启动服务"：失败会自动退回本机代理，不让服务起不来。
   */
  /** VPN 扩展在同一个 bundle 里，bundleName 从系统读取，避免换包名后启动失败 */
  private vpnWant(): Want {
    let name: string = 'com.singuedene.singbox';
    try {
      const info: bundleManager.BundleInfo = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      if (info.name !== undefined && info.name.length > 0) {
        name = info.name;
      }
    } catch (e) {
      // 兜底用当前 ability 上下文里的真实包名：硬编码包名在改包名/多包场景下会让 VPN 起不来
      try {
        const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
        if (ctx.abilityInfo.bundleName.length > 0) {
          name = ctx.abilityInfo.bundleName;
        }
      } catch (e2) {
        // 连上下文也取不到时才保留默认值
      }
    }
    return { bundleName: name, abilityName: 'VpnExtAbility' };
  }

  private startVpn(auto: boolean = false, fallback: boolean = true): void {
    if (this.disposed || this.factoryBusy || this.vpnOn || (this.starting && !auto)) {
      return;
    }
    const session: number = ++this.vpnSession;
    if (!auto) {
      // 用户手动启动：取消可能还在排队的「自动恢复」，并重置重连预算
      this.resumePending = false;
      this.clearVpnRestartBudget();
      // 手动启动清掉冷却退避与连试计数，避免刚点启动还要先等冷却
      this.vpnCooldownUntil = 0;
      this.vpnCooldownStep = 0;
      this.vpnRestartCount = 0;
    }
    this.vpnStartedAt = Date.now();
    this.vpnLostCount = 0;
    // 新会话基线：扩展进程重建后 selfHeals/session 会从头计数，
    // UI 侧旧基线必须一起清零，否则新会话的自愈永远「追不上」旧基线而被漏计。
    this.lastSelfHeals = 0;
    this.lastExtSession = 0;
    this.pendingHealDelta = 0;
    this.uiBudgetResetDone = false;
    this.starting = true;
    this.vpnStarting = true;
    this.resetIface();
    this.repairLegacySubscriptionConfigs();
    try {
      // 用「当前激活的配置 + tun 入站」派生 VPN 配置，切配置/订阅在 VPN 模式下同样生效
      const vctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      buildVpnConfigFromActive(this.ctxDir(), vctx.resourceManager, this.activeConfig);
      this.apiBase = vpnClashApiBase(this.ctxDir());
      this.api.setBase(this.apiBase);
    this.api.setSecret(readClashSecret(this.ctxDir()));
    } catch (e) {
      // 派生失败：必须删掉上一次成功派生留下的 vpn-active.json。
      // 扩展只要 accessSync 到它就优先读 → 会静默跑上一份旧配置（旧节点/旧路由/旧 WARP），
      // 而不是「回退默认配置」。删掉后扩展才会退回随包的 vpn-config.json。
      try {
        fs.unlinkSync(this.ctxDir() + '/vpn-active.json');
      } catch (e2) {
        // 本来就没有旧派生文件
      }
      toast('配置解析失败，已回退默认配置：' + (e as Error).message);
    }
    try {
      // 本地内核和 VPN 扩展共用 cache.db，先停本地内核，避免扩展进程初始化缓存时等锁超时
      if (this.running && this.localProxyOnly) {
        // 同时作废还在等待的本地启动循环
        this.kernelSession++;
        this.kb().sbStop();
        this.running = false;
        writeLocalProxyActive(this.filesRoot(), false);
      }
      this.vpnFailNotified = false;
      this.statusText = '启动中…';
      this.serviceMsg = '正在请求系统授权…';
      const want: Want = this.vpnWant();
      vpnExtension.startVpnExtensionAbility(want).then(() => {
        if (session !== this.vpnSession) {
          // 用户已经在这段时间里点了停止/重启：不要把 vpnOn 再改回 true。
          // 只有「当前确实处于停止态」才补一次 stop（停止时扩展可能还没起来，那次 stop 可能落空）；
          // 如果之后又发起了新一次启动（vpnStarting/starting/vpnOn 为真），这次迟到的 stop
          // 会打到新会话上把它误杀 —— 那种情况绝不能调。
          if (!this.vpnStarting && !this.starting && !this.vpnOn) {
            try {
              vpnExtension.stopVpnExtensionAbility(this.vpnWant()).catch((e: Object) => {
                // ignore
              });
            } catch (e) {
              // ignore
            }
          }
          return;
        }
        this.vpnStarting = false;
        this.vpnOn = true;
        this.running = true;
        // 启动请求已被系统接受，在本会话内闭环；后续 RUNNING/FAILED 由心跳推进
        this.starting = false;
        this.statusText = '启动中…';
        this.serviceMsg = '已启动，内核在 VPN 扩展进程内运行';
        this.logWatchdog('vpn extension start accepted (auto=' + auto + ')');
        // 记住「用户想要 VPN 开着」：进程被杀 / 手机重启后再打开 App 能自动恢复
        if (!writeVpnDesired(this.filesRoot(), true)) {
          this.logWatchdog('vpn desired true write failed');
          this.serviceMsg = '警告：期望状态写入失败，后台自动恢复可能不可用';
        }
        // 同步注册看门狗：即使界面进程随后被系统回收，隧道也有人看护
        this.syncWatchdog(true);
        // 跑起来了：给没有用量快照的旧订阅补一次查询
        this.loadSubUsage();
        if (!auto) {
          this.vpnRestartCount = 0;
          // 用户手动启动是明确的意图，清空历史预算，让自愈额度重新可用
          clearAllRestartBudget(this.filesRoot());
        }
      }).catch((e: Object) => {
        if (session !== this.vpnSession) {
          return;
        }
        this.vpnStarting = false;
        this.vpnOn = false;
        this.running = false;
        this.starting = false;
        this.logWatchdog('vpn extension start failed (auto=' + auto + '): ' + JSON.stringify(e));
        if (auto && fallback) {
          this.fallbackToLocalProxy('VPN 启动失败');
        } else {
          this.statusText = '启动失败';
          this.serviceMsg = '启动失败：' + JSON.stringify(e);
        }
      });
    } catch (e) {
      this.vpnStarting = false;
      this.vpnOn = false;
      this.running = false;
      this.starting = false;
      if (auto && fallback) {
        this.fallbackToLocalProxy('VPN 启动异常');
      } else {
        this.statusText = '启动失败';
        this.serviceMsg = '异常：' + (e as Error).message;
      }
    }
  }

  /** VPN 启动失败自动回退本机代理：必须同步持久化服务模式，否则实际跑本机内核但界面/WARP 仍按 VPN 判断 */
  private fallbackToLocalProxy(reason: string): void {
    this.localProxyOnly = true;
    this.saveUiSettings();
    toast(reason + '，已切换为本机代理');
    this.startLocalKernel();
  }

  private stopVpn(failed: boolean = false): void {
    // 作废可能还在飞的启动回调，避免停下来之后又被回调改回“已启动”
    const session: number = ++this.vpnSession;
    // 先落状态，避免看门狗把「用户主动停止」当成掉线又自负重连
    this.vpnOn = false;
    this.starting = false;
    this.vpnStarting = false;
    // running 也立刻清：旧实现只在 stop 的 then 回调里清，
    // 扩展已经死掉时 stopVpnExtensionAbility 会 reject，running 就一直残留 true，
    // 导致界面把服务当成在跑、startKernel 直接 return、tick 还每秒去请求本地 9090。
    this.running = false;
    this.vpnLostCount = 0;
    this.vpnRestarting = false;
    this.resumePending = false;
    if (!writeVpnDesired(this.filesRoot(), false)) {
      this.logWatchdog('vpn desired false write failed');
    }
    // 用户明确要关：注销看门狗并清空预算，避免后台又把它拉起来
    this.syncWatchdog(false);
    clearAllRestartBudget(this.filesRoot());
    try {
      const want: Want = this.vpnWant();
      vpnExtension.stopVpnExtensionAbility(want).then(() => {
        // 停止期间用户又点了启动/切到本机代理/WARP 自检重启：这次停止回调已过期，
        // 不能把新会话清成未启动（startLocalKernel 只递增 kernelSession，不会改 vpnSession）。
        if (session !== this.vpnSession || this.running || this.starting || this.vpnStarting || this.vpnOn) {
          return;
        }
        this.running = false;
        this.resetIface();
        this.statusText = failed ? '启动失败' : '未启动';
        if (!failed) {
          this.serviceMsg = '已停止';
        }
      }).catch((e: Object) => {
        if (session !== this.vpnSession || this.running || this.starting || this.vpnStarting || this.vpnOn) {
          return;
        }
        this.serviceMsg = '停止失败：' + JSON.stringify(e);
      });
    } catch (e) {
      this.serviceMsg = '异常：' + (e as Error).message;
    }
  }

  /** 旧实现靠解析 vpn-test.log 判断内核；现在统一用 vpn-state.json 心跳 */

  private filesRoot(): string {
    if (this.filesRootCache.length > 0) {
      return this.filesRootCache;
    }
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      this.filesRootCache = ctx.filesDir;
      return this.filesRootCache;
    } catch (e) {
      return '';
    }
  }

  /** App 重新打开时还原「VPN 其实还开着」，并处理上次异常退出后的自动恢复 */
  private restoreVpnState(): void {
    // onAppear 可能多次触发：已经在恢复（resumePending）/正在启动（vpnStarting/starting）
    // 或已知 VPN 在跑时直接返回，否则会重复扣 ui 预算、重复挂 vpnResumeTimer（旧句柄也会泄漏）。
    // 恢复出厂进行中也绝不能被 tick/onPageShow 自动拉起 VPN。
    if (this.factoryBusy || this.vpnOn || this.resumePending || this.vpnStarting || this.starting ||
      this.localProxyOnly) {
      return;
    }
    const now: number = Date.now();
    // 第 33 轮补充修复：探测重连标记取一次即消费（陈旧 true 不能让后续恢复绕过预算门禁）
    let probeRetry: boolean = this.vpnProbePending;
    this.vpnProbePending = false;
    // 用户已经点过停止（desired=false）但扩展还没处理完时，残留的新鲜心跳不能把 VPN 又采纳回来。
    // 旧实现先采纳新鲜 RUNNING/STARTING、之后才检查 desired，会出现「点过停止、重开页面又连上了」。
    const desired: boolean = isVpnDesired(this.filesRoot());
    const info: VpnStateInfo | null = readVpnState(this.ctxDir());
    if (info !== null && now - info.ts < 12000 &&
      (info.phase === VPN_PHASE_RUNNING || info.phase === VPN_PHASE_STARTING)) {
      this.apiBase = vpnClashApiBase(this.ctxDir());
      this.api.setBase(this.apiBase);
    this.api.setSecret(readClashSecret(this.ctxDir()));
    }
    if (info !== null && now - info.ts < 12000 && info.phase === VPN_PHASE_RUNNING) {
      if (!desired) {
        return;
      }
      this.vpnOn = true;
      this.running = true;
      this.starting = false;
      this.modeSeq++;
      this.statusText = '已启动';
      this.serviceMsg = 'VPN 通道已建立，内核运行中（扩展进程）';
      this.vpnStartedAt = info.since > 0 ? info.since : now;
      this.vpnLostCount = 0;
      // 以当前心跳为基线：这些自愈是「历史」，不是本轮新发生，不该再触发提示/清预算
      this.lastSelfHeals = info.selfHeals ?? 0;
      this.lastExtSession = info.session ?? 0;
      this.pendingHealDelta = 0;
      return;
    }
    if (info !== null && now - info.ts < 12000 && info.phase === VPN_PHASE_STARTING) {
      if (!desired) {
        return;
      }
      this.vpnOn = true;
      this.starting = true;
      this.statusText = '启动中…';
      this.serviceMsg = 'VPN 扩展正在启动…';
      this.vpnStartedAt = now;
      this.lastSelfHeals = info.selfHeals ?? 0;
      this.lastExtSession = info.session ?? 0;
      this.pendingHealDelta = 0;
      return;
    }
    if (!desired) {
      return;
    }
    // 上次退出时 VPN 是开着的，但状态文件缺失 / 已停止 / 已失败 / 心跳过期：
    // 说明扩展进程已经被系统回收，或者上一轮启动失败后扩展还停在那里 —— 都重新拉起。
    // 注意两点：
    //   1) info === null 也要恢复（旧实现直接 return，会出现「desired=true 但永远不恢复」）；
    //   2) 新鲜的 FAILED 也要恢复：failed 期间扩展每 2 秒还在写心跳（ts 永远是新的），
    //      若只按「12000ms 过期」判断，就永远不会进入恢复分支。
    if (info === null || info.phase === VPN_PHASE_STOPPED || info.phase === VPN_PHASE_FAILED ||
      now - info.ts >= 12000) {
      // 冷却期（恢复路径的退避）：期间不重复拉起；后台 tick 每 15 秒仍会进本函数，到期自动转探测重试
      if (this.vpnCooldownUntil > 0 && now < this.vpnCooldownUntil) {
        const leftSec: number = Math.ceil((this.vpnCooldownUntil - now) / 1000);
        this.starting = false;
        this.statusText = '连接中断，' + leftSec + ' 秒后自动重试…';
        return;
      }
      if (this.vpnCooldownUntil > 0) {
        // 冷却到期：放行一次探测重试，不再被 10 分钟预算拦住
        probeRetry = true;
        this.vpnCooldownUntil = 0;
        this.vpnRestartCount = 0;
      }
      if (!probeRetry && !this.vpnRestartAllowed()) {
        // 第 33 轮补充修复：旧实现预算满就永久拒绝（「已暂停自动恢复，请手动开启」），
        // 真机复现预算满后切回前台/后台看护都被预算挡住，VPN 一直关着。改为冷却退避后探测重试。
        this.vpnCooldownStep = this.vpnCooldownStep < 3 ? this.vpnCooldownStep + 1 : 3;
        // 第 34 轮缩短：15s→30s→60s（旧 60s→120s→300s，风暴下 UI 常在冷却期内先被回收）
        const cooldownMs: number = this.vpnCooldownStep === 1 ? 15000 : (this.vpnCooldownStep === 2 ? 30000 : 60000);
        this.vpnCooldownUntil = now + cooldownMs;
        this.starting = false;
        this.statusText = '连接中断，' + Math.round(cooldownMs / 1000) + ' 秒后自动重试…';
        this.serviceMsg = 'VPN 反复退出（多为后台内存压力），稍后自动重试';
        this.logWatchdog('restore cooldown ' + cooldownMs + 'ms (step=' + this.vpnCooldownStep + '), will retry');
        return;
      }
      this.starting = true;
      this.statusText = '启动中…';
      this.serviceMsg = '正在恢复上次的 VPN…';
      this.vpnStartedAt = now;
      this.resumePending = true;
      // 上一个会话的扩展可能还活着（典型：phase=failed 但进程没退）：先停掉，避免新 start 撞上旧实例
      try {
        vpnExtension.stopVpnExtensionAbility(this.vpnWant()).catch((e: Object) => {
          // ignore
        });
      } catch (e) {
        // ignore
      }
      if (this.vpnResumeTimer >= 0) {
        clearTimeout(this.vpnResumeTimer);
        this.vpnResumeTimer = -1;
      }
      this.vpnResumeTimer = setTimeout(() => {
        this.vpnResumeTimer = -1;
        if (!this.resumePending || this.vpnOn) {
          return;
        }
        this.resumePending = false;
        this.startVpn(true, false);
      }, 1000);
    }
  }

  private restoreLocalProxyState(): void {
    if (this.disposed || !this.localProxyOnly || this.running || this.starting || this.vpnOn ||
      this.vpnStarting || this.resumePending) {
      return;
    }
    if (isVpnDesired(this.filesRoot())) {
      return;
    }
    if (!wasLocalProxyActive(this.filesRoot())) {
      return;
    }
    this.logWatchdog('local proxy was active before ui restart, restoring');
    this.startLocalKernel();
  }

  /**
   * 扩展每 2 秒写一次 vpn-state.json。
   * 连续 2 秒读不到/时间戳超过 12s 就认为扩展已被回收（或内核崩了），触发自动重连。
   */
  /**
   * 监听系统网络变化（NetConnection）。
   *
   * 背景：扩展进程被系统 LowMemoryKill 后（实测：内存压力下 memmgrservice 会杀
   * com.example.demo:vpn，prio=500），系统会切换默认网络。仅靠心跳轮询要等
   * 12 秒才判死；这里在网络变化时立刻复核心跳，>3 秒没更新就当作掉线立即重启。
   */
  private watchNetChanges(): void {
    if (this.netConn !== null) {
      return;
    }
    try {
      const nc: connection.NetConnection = connection.createNetConnection();
      this.netConn = nc;
      nc.register((err: BusinessError) => {
        if (this.netConn !== nc) {
          return;
        }
        // 注册失败就退回纯心跳兜底
        if (err) {
          this.netConn = null;
          this.logWatchdog('netwatch register err=' + err.code);
        } else {
          this.logWatchdog('netwatch registered');
        }
      });
      nc.on('netCapabilitiesChange', (data: connection.NetCapabilityInfo) => {
        this.onNetChanged('cap');
      });
      nc.on('netAvailable', (data: connection.NetHandle) => {
        this.onNetChanged('avail');
      });
      nc.on('netLost', (data: connection.NetHandle) => {
        this.onNetChanged('lost');
      });
      nc.on('netUnavailable', () => {
        this.onNetChanged('unavail');
      });
    } catch (e) {
      this.netConn = null;
    }
  }

  private unwatchNetChanges(): void {
    if (this.netCheckTimer >= 0) {
      clearTimeout(this.netCheckTimer);
      this.netCheckTimer = -1;
    }
    if (this.netCheckTimer2 >= 0) {
      clearTimeout(this.netCheckTimer2);
      this.netCheckTimer2 = -1;
    }
    const nc: connection.NetConnection | null = this.netConn;
    this.netConn = null;
    if (nc === null) {
      return;
    }
    try {
      nc.unregister((err: BusinessError) => {
        // ignore
      });
    } catch (e) {
      // ignore
    }
  }

  /** 网络事件后复核：心跳 >3s 没更新就判死。afterMs 只用于日志区分是哪一拍触发 */
  private netQuickCheck(afterMs: number): void {
    if (this.disposed || !this.vpnOn || this.vpnRestarting || this.vpnStarting || this.starting) {
      return;
    }
    const info: VpnStateInfo | null = readVpnState(this.ctxDir());
    const now: number = Date.now();
    if (info === null || now - info.ts > 3000) {
      this.logWatchdog('net change: heartbeat stale (' +
        (info === null ? 'no state' : (now - info.ts) + 'ms') + ', after ' + afterMs + 'ms), restart vpn');
      this.vpnLostCount = 2;
      this.handleVpnLost();
    }
  }

  private onNetChanged(src: string): void {
    // 先记一条：真机掉线时靠它确认系统网络事件到底来没来
    try {
      this.logWatchdog('net event ' + src + ' vpnOn=' + this.vpnOn + ' restarting=' + this.vpnRestarting +
        ' starting=' + this.starting + ' vpnStarting=' + this.vpnStarting);
    } catch (e) {
      // ignore
    }
    if (this.disposed || !this.vpnOn || this.vpnRestarting || this.vpnStarting || this.starting) {
      return;
    }
    // 刚启动的 12 秒宽限期（与 syncVpnState 的 graceOver 一致）：扩展还没写第一拍心跳
    if (Date.now() - this.vpnStartedAt < 12000) {
      return;
    }
    if (this.netCheckTimer >= 0) {
      clearTimeout(this.netCheckTimer);
      this.netCheckTimer = -1;
    }
    if (this.netCheckTimer2 >= 0) {
      clearTimeout(this.netCheckTimer2);
      this.netCheckTimer2 = -1;
    }
    // 第一拍 700ms：给系统把状态文件/心跳收尾的时间；此时若心跳已 >3s 没更新就判死
    this.netCheckTimer = setTimeout(() => {
      this.netCheckTimer = -1;
      this.netQuickCheck(700);
    }, 700);
    // 第二拍 2600ms：真机掉线时事件来得早（距最后心跳可能才 1s），700ms 后还不算 stale；
    // 2.6s 后再看——若仍没新心跳（正常 2s 一拍会刷新）就判死，比等 6s 阈值快约 3-4s。
    this.netCheckTimer2 = setTimeout(() => {
      this.netCheckTimer2 = -1;
      this.netQuickCheck(2600);
    }, 2600);
  }

  private syncVpnState(): void {
    if (!this.vpnOn) {
      return;
    }
    const now: number = Date.now();
    const info: VpnStateInfo | null = readVpnState(this.ctxDir());
    // 只认「本次启动之后」写出的心跳：刚拉起扩展时旧会话的心跳文件还在，
    // 不能因为它已经过期就立刻判死（否则会在扩展初始化期间把它反复重启）。
    const fromThisSession: boolean = info !== null && info.ts >= this.vpnStartedAt - 2000;
    const graceOver: boolean = now - this.vpnStartedAt > 12000;
    // 心跳约 2 秒一拍：判死阈值 12s → 6s → 4s（容忍 2 拍）→ 掉线到重启的窗口继续缩短。
    // 真机实测系统 LowMemoryKill 杀扩展后：12s 阈值下载 ~12s 才判死；6s 阈值实测 7.0s 判死。
    // 4s 阈值（心跳稳定 2001~2008ms 一拍）→ 理论 ~5s 判死。
    if (info !== null && fromThisSession && info.phase !== VPN_PHASE_STOPPED && now - info.ts <= 4000) {
      this.vpnLostCount = 0;
      this.applyVpnPhase(info, now);
      return;
    }
    if (info !== null && fromThisSession && info.phase === VPN_PHASE_STOPPED) {
      // 扩展明确写了 stopped（被系统停掉 / 进程正在退出）
      this.vpnLostCount++;
      if (this.vpnLostCount >= 2) {
        this.handleVpnLost();
      }
      return;
    }
    if (!graceOver) {
      return;
    }
    this.vpnLostCount++;
    if (this.vpnLostCount >= 2) {
      this.handleVpnLost();
    }
  }

  private applyVpnPhase(info: VpnStateInfo, now: number): void {
    // 扩展会话号/自愈计数变化：说明扩展自己把内核拉回来了，界面只需跟上状态，
    // 不要因为「心跳里 phase 变过」就误判成掉线去重建整个会话。
    const session: number = info.session ?? 0;
    const heals: number = info.selfHeals ?? 0;
    if (session > 0 && session !== this.lastExtSession) {
      this.lastExtSession = session;
      this.vpnLostCount = 0;
    }
    if (heals < this.lastSelfHeals) {
      // 扩展进程被重启过（selfHeals 从 0 重新计数）：重新对齐基线，否则新会话的自愈永远追不上旧基线
      this.lastSelfHeals = heals;
      this.pendingHealDelta = 0;
    }
    // 注意：扩展在 selfHeal 开始时就 selfHeals++ 并立刻写 phase=starting，
    // 所以 UI 几乎必然先在 STARTING 阶段读到计数增加。这里只记账、不消费，
    // 等心跳真的回到 RUNNING 再确认「自愈成功」并复位 UI 预算（否则自愈没成也把配额清了）。
    if (heals > this.lastSelfHeals) {
      this.pendingHealDelta += (heals - this.lastSelfHeals);
      this.lastSelfHeals = heals;
    }
    if (info.phase === VPN_PHASE_RUNNING) {
      if (this.statusText !== '已启动') {
        this.statusText = '已启动';
        this.serviceMsg = 'VPN 通道已建立，内核运行中（扩展进程）';
      }
      this.starting = false;
      this.running = true;
      if (this.pendingHealDelta > 0) {
        this.selfHealSeen += this.pendingHealDelta;
        this.pendingHealDelta = 0;
        // 自愈成功：清掉界面侧的重连计数，避免历史抖动累积到上限
        this.vpnRestartCount = 0;
        resetRestartBudget(this.filesRoot(), 'ui');
        this.serviceMsg = '内核已自动恢复（本次运行累计 ' + this.selfHealSeen + ' 次）';
      }
      // 稳定运行 2 分钟后清空重连配额，避免偶发抖动累积到上限。
      // 注意不能只清内存计数：持久化预算（restart-budget-ui.json）也要清，
      // 否则 10 分钟窗口内花满 5 次后，即使已经稳定很久，下次故障仍会被预算拒绝。
      if (now - this.vpnStartedAt > 120000) {
        this.vpnRestartCount = 0;
        // 稳定运行 2 分钟：上一轮的冷却退避清零，下次真故障从最短冷却重新开始
        this.vpnCooldownStep = 0;
        this.vpnCooldownUntil = 0;
        if (!this.uiBudgetResetDone) {
          this.uiBudgetResetDone = true;
          resetRestartBudget(this.filesRoot(), 'ui');
        }
      }
    } else if (info.phase === VPN_PHASE_FAILED) {
      // 只处理「本次启动之后」写出的失败心跳：自动重启后旧的 FAILED 心跳还在文件里，
      // 不设这个门槛会把刚拉起的新会话又判死，形成重启循环。
      if (info.ts < this.vpnStartedAt) {
        return;
      }
      // 正在重连途中：不要重复进入本分支（否则每 500ms 进一次，重复计时、重复扣预算）
      if (this.vpnFailNotified || this.vpnRestarting) {
        return;
      }
      this.vpnFailNotified = true;
      this.starting = false;
      this.statusText = '启动失败';
      this.serviceMsg = '内核启动失败：' + info.msg;
      toast('VPN 内核启动失败：' + info.msg);
      // 扩展已经走完两级自愈（软自愈重建连接 → 硬自愈重建会话）仍然失败。
      // 这时不要立刻放弃：用户本来就想开着 VPN，给它有限次自动重试（受预算约束），
      // 避免「手机在兜里、内核偶发崩一次、VPN 就永久关掉」。
      // 但明显的配置错误重试也不会好，直接收掉（否则每次都要等一轮启动超时）。
      if (this.vpnOn && this.vpnRestartCount < 2 && !this.isFatalConfigError(info.msg) &&
        this.vpnRestartAllowed()) {
        this.vpnRestartCount++;
        this.vpnRestartAt = Date.now();
        this.vpnRestarting = true;
        this.vpnLostCount = 0;
        this.starting = true;
        this.statusText = '重连中…';
        this.serviceMsg = '内核异常，正在自动重启…';
        this.logWatchdog('ui auto-restart after failed: ' + info.msg);
        if (this.vpnRestartTimer >= 0) {
          clearTimeout(this.vpnRestartTimer);
          this.vpnRestartTimer = -1;
        }
        try {
          vpnExtension.stopVpnExtensionAbility(this.vpnWant()).catch((e: Object) => {
            // ignore
          });
        } catch (e) {
          // ignore
        }
        this.vpnRestartTimer = setTimeout(() => {
          this.vpnRestartTimer = -1;
          if (!this.vpnRestarting) {
            return;
          }
          this.vpnRestarting = false;
          this.vpnOn = false;
          this.starting = false;
          this.vpnStartedAt = Date.now();
          // 进入新会话：startVpn 会把 vpnFailNotified 复位，之后新的 FAILED 才会被再次处理
          this.startVpn(true, false);
        }, 1500);
      } else if (this.isFatalConfigError(info.msg)) {
        // 配置性永久错误重试无意义；保留一个空转的 VPN 会直接断网，收掉等用户修正
        this.stopVpn(true);
      } else {
        // 第 37 轮（存活优先）：非永久失败（内存压力/系统 VPN 瞬态/内核偶发异常）不再
        // stopVpn(true) 把 desired 置 false 后永久放弃。保持 desired=true 与看门狗，
        // 转入冷却；冷却到期由前台/后台 tick 的 restoreVpnState 重新拉起，探测重试会绕过
        // 已耗尽的预算，不会永久停摆。永久配置错误仍立即收掉，避免空转。
        this.enterVpnFailureCooldown(now, '内核启动失败，稍后自动重试');
      }
    } else if (info.phase === VPN_PHASE_STARTING) {
      this.starting = true;
      if (this.statusText !== '启动中…' && this.statusText !== '重连中…') {
        this.statusText = '启动中…';
      }
    }
  }

  /**
   * 非永久启动失败：转入冷却并保持 desired=true，由 restoreVpnState 自动重试。
   * 不清除预算文件、不注销看门狗、不写 desired=false；vpnOn 置 false 让 tick 进入
   * 「desired but off」恢复路径（前台每 2s / 后台每 15s 检查一次冷却）。
   */
  private enterVpnFailureCooldown(now: number, message: string): void {
    this.vpnCooldownStep = this.vpnCooldownStep < 3 ? this.vpnCooldownStep + 1 : 3;
    const cooldownMs: number = this.vpnCooldownStep === 1 ? 15000 : (this.vpnCooldownStep === 2 ? 30000 : 60000);
    this.vpnCooldownUntil = now + cooldownMs;
    this.vpnRestartCount = 0;
    this.vpnRestarting = false;
    this.vpnStarting = false;
    this.resumePending = false;
    this.vpnProbePending = false;
    this.vpnFailNotified = false;
    this.vpnOn = false;
    this.starting = false;
    this.vpnLostCount = 0;
    this.statusText = '连接中断，' + Math.round(cooldownMs / 1000) + ' 秒后自动重试…';
    this.serviceMsg = message;
    this.logWatchdog('failed -> cooldown ' + cooldownMs + 'ms (step=' + this.vpnCooldownStep +
      '), keep desired and watchdog, will retry');
    this.syncWatchdog(true);
  }

  /**
   * 判断失败原因是不是「重试也没用」的永久性错误（配置解析失败、内核创建失败等）。
   * 依据 sing-box 桥接层 SBStart 的错误前缀（parse config / create instance / start:）。
   */
  private isFatalConfigError(msg: string): boolean {
    if (msg.length === 0) {
      return false;
    }
    const text: string = msg.toLowerCase();
    const fatal: string[] = ['parse config', 'create instance', 'unknown field', 'unknown option',
      'default outbound not found', 'missing outbound and provider tags',
      'provider outbounds must be referenced', 'outbound not found', 'no available outbounds',
      '配置路径占位符未填充', '当前配置不是合法 json', '当前配置顶层必须是 json 对象',
      // 不能把扩展统一的「内核启动失败：」前缀当致命：端口暂占/内存压力等瞬态错误
      // 也带此前缀，会把第 37 轮的冷却重试绕过并永久写 desired=false。
      // 具体配置错误（parse config / create instance / unknown field…）仍由上面的精确项命中。
      '随包 vpn-config.json 解析失败', '随包 vpn-config.json 顶层必须是 json 对象'];
    for (let i = 0; i < fatal.length; i++) {
      if (text.indexOf(fatal[i]) >= 0) {
        return true;
      }
    }
    return false;
  }

  /** 扩展进程没了：stop + start 整个会话（比原地重启内核可靠，tun fd 也一起换新） */
  private handleVpnLost(): void {
    if (this.vpnRestarting || !this.vpnOn) {
      return;
    }
    const now: number = Date.now();
    // 冷却期（连续重连到上限后的退避）：保持 vpnOn=true，到期后由 syncVpnState 再次进入本函数重试
    if (now < this.vpnCooldownUntil) {
      return;
    }
    if (now - this.vpnRestartAt < 15000) {
      return;
    }
    // 界面侧连不上的时候，先看看是不是扩展正在自愈（内核原地重启中）：
    // 心跳里 phase=starting 且 selfHeals 在涨，说明扩展自己在处理，界面不要抢着重建会话。
    const snapshot: VpnStateInfo | null = readVpnState(this.ctxDir());
    if (snapshot !== null && snapshot.phase === VPN_PHASE_STARTING &&
      now - snapshot.ts <= 30000 && (snapshot.selfHeals ?? 0) > 0) {
      this.logWatchdog('ext self-healing, ui defers restart (heals=' + snapshot.selfHeals + ')');
      this.vpnLostCount = 0;
      return;
    }
    // 第 33 轮补充修复：冷却到期后的这一次重试是「探测性重连」。
    // 旧实现冷却到期后仍走 10 分钟 5 次预算门禁：预算满时（后台连开重应用很容易满 5 次）
    // 到点重试会被预算再次拒绝并把冷却升级，真机复现 VPN 静默关闭 8 分钟以上，
    // 切回前台清了冷却也会立刻被预算打回冷却。现在：冷却/回前台触发的探测重试放行一次，
    // 失败后再次掉线仍会按连试上限/预算重新进入更长的冷却（第 34 轮起为 15s→30s→60s），不会无节制重连。
    const cooldownExpired: boolean = this.vpnCooldownUntil > 0;
    if (cooldownExpired) {
      this.vpnCooldownUntil = 0;
      this.vpnRestartCount = 0;
    }
    const probeRetry: boolean = cooldownExpired || this.vpnProbePending;
    this.vpnProbePending = false;
    if (!probeRetry && (this.vpnRestartCount >= 3 || !this.vpnRestartAllowed())) {
      // 第 32 轮：不再「暂停自动重连」永久放弃（旧实现把 vpnOn 置 false → 后台 tick 不再判活，
      // VPN 一直关着，只有用户切回/重开 App 才恢复）。真机实测：后台连续启动多个应用时
      // :vpn 扩展 2 分钟被系统 LowMemoryKill 4 次，前 3 次都自动拉起，第 4 次撞上限后永久放弃。
      // 改为冷却退避：期间 vpnOn 保持 true，后台 tick 继续 syncVpnState 判活，
      // 冷却到期自动再试；是否放行仍受连试上限与持久化预算（10 分钟 5 次）约束。
      // 第 34 轮把 60s→120s→300s 缩短为 15s→30s→60s：风暴试验中 :vpn 往往重启十几秒后
      // 又被系统回收，旧步进两步就升到 300s；UI 进程若在 300s 冷却期间被系统一并回收，
      // 就再也没有人能探测重连（实测 14:48:22 进入 300s 冷却、14:51:15 UI 被杀，VPN 停摆）。
      this.vpnCooldownStep = this.vpnCooldownStep < 3 ? this.vpnCooldownStep + 1 : 3;
      const cooldownMs: number = this.vpnCooldownStep === 1 ? 15000 : (this.vpnCooldownStep === 2 ? 30000 : 60000);
      this.vpnCooldownUntil = now + cooldownMs;
      this.vpnLostCount = 0;
      this.starting = false;
      // 新一轮连试计数清零：冷却到期后允许再试（持久化预算仍照常扣减）
      this.vpnRestartCount = 0;
      this.statusText = '连接中断，' + Math.round(cooldownMs / 1000) + ' 秒后自动重试…';
      this.serviceMsg = 'VPN 扩展被系统反复回收（多为后台内存压力），稍后自动重试';
      // 尽量收掉可能残留的空壳 VPN（扩展已死时 stop 静默失败，可忽略）
      try {
        vpnExtension.stopVpnExtensionAbility(this.vpnWant()).catch((e: Object) => {
          // ignore
        });
      } catch (e) {
        // ignore
      }
      if (this.renderGate.active) {
        // 只在页面可见时提示；后台被系统回收属内存压力下的常态，不打扰用户
        toast('VPN 被系统回收，稍后自动重试');
      }
      this.logWatchdog('ui restart cooldown ' + cooldownMs + 'ms (step=' + this.vpnCooldownStep +
        '), keep background watching, will retry');
      this.syncWatchdog(true);
      return;
    }
    this.vpnRestartCount++;
    this.vpnRestartAt = now;
    this.logWatchdog('vpn lost: restart extension (count=' + this.vpnRestartCount + ', lostCount=' + this.vpnLostCount + ')');
    this.vpnRestarting = true;
    this.vpnLostCount = 0;
    this.starting = true;
    this.statusText = '重连中…';
    this.serviceMsg = 'VPN 扩展无响应，正在自动重连…';
    if (this.vpnRestartTimer >= 0) {
      clearTimeout(this.vpnRestartTimer);
      this.vpnRestartTimer = -1;
    }
    // 第 37 轮（存活优先）：心跳已明确 stopped / 过期 / 文件不存在，扩展大概率已死。
    // 旧实现即使如此也要等 400ms 定时器再 start —— 真机实测后台定时器会被系统节流，
    // 用 aa stop-service VpnExtAbility 杀掉扩展后，400ms 定时器被拖到约 15 秒，
    // VPN 白白断开约 17 秒才恢复。这里对“大概率已死”直接发起 startVpn，
    // 仅在心跳仍新鲜/FAILED 等可能残留实例时先 stop 等 Promise 回收（并保留兜底定时器）。
    const likelyDead: boolean = snapshot !== null &&
      (snapshot.phase === VPN_PHASE_STOPPED || now - snapshot.ts > 4000);
    if (likelyDead) {
      this.beginVpnRestartAfterLoss();
      return;
    }
    try {
      // 扩展可能仍存在：停止失败可以忽略（旧行为：400ms 后重建会话）
      vpnExtension.stopVpnExtensionAbility(this.vpnWant()).catch((e: Object) => {
        // ignore
      });
    } catch (e) {
      // ignore
    }
    this.vpnRestartTimer = setTimeout(() => {
      this.vpnRestartTimer = -1;
      this.beginVpnRestartAfterLoss();
    }, 400);
  }

  /** handleVpnLost 的重启收口：只允许当前这一轮（vpnRestarting）启动一次，已被用户停止/新会话则作废 */
  private beginVpnRestartAfterLoss(): void {
    if (this.disposed || !this.vpnRestarting) {
      return;
    }
    this.vpnRestarting = false;
    this.vpnOn = false;
    this.starting = false;
    this.vpnStartedAt = Date.now();
    this.startVpn(true, false);
  }

  /**
   * 让看门狗延迟任务与当前 VPN 期望状态保持一致。
   * on=true 时注册（幂等），on=false 时注销。注册失败只记日志，不影响 VPN 本身。
   *
   * 注意：页面侧的 watchdogOn 只是「本页面实例的本地缓存」，并不可靠 ——
   * EntryAbility.onCreate 在 desired=true 时也会注册看门狗（冷启动恢复场景），
   * 那时页面这边的 watchdogOn 还是 false。如果注销也按本地标志短路，
   * 用户点「停止」时就不会真的注销，留下一个每 2 小时空转的 workScheduler 任务。
   * 所以：注册可以按标志去重，注销必须无条件执行（unregisterWatchdog 是幂等的）。
   */
  private syncWatchdog(on: boolean): void {
    const dir: string = this.filesRoot();
    if (dir.length === 0) {
      return;
    }
    if (on && this.watchdogOn) {
      // 已经注册过：registerWatchdog 内部是 stopWork + startWork 两次系统调用，不重复做
      return;
    }
    const bundle: string = this.bundleNameSafe();
    if (bundle.length === 0) {
      return;
    }
    if (on) {
      this.watchdogOn = registerWatchdog(dir, bundle);
    } else {
      unregisterWatchdog(dir, bundle);
      this.watchdogOn = false;
    }
  }

  private bundleNameSafe(): string {
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      if (ctx.abilityInfo.bundleName.length > 0) {
        return ctx.abilityInfo.bundleName;
      }
    } catch (e) {
      // 忽略
    }
    try {
      const info: bundleManager.BundleInfo = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      if (info.name !== undefined && info.name.length > 0) {
        return info.name;
      }
    } catch (e) {
      // 忽略
    }
    return '';
  }

  /** 自愈链路日志：统一写 watchdog.log，排障时只看一个文件就能还原「谁在什么时候拉起了 VPN」 */
  private logWatchdog(text: string): void {
    try {
      // 必须和 registerWatchdog / EntryAbility / 看门狗扩展写同一个文件（filesDir 根目录）
      watchdogLog(this.filesRoot(), '[ui] ' + text);
    } catch (e) {
      // 日志失败不影响主流程
    }
  }

  /** 持久化的重连预算：10 分钟内最多 5 次，避免扩展崩溃时反复拉起形成死循环 */
  private vpnRestartAllowed(): boolean {
    // 与 clearAllRestartBudget(this.filesRoot()) 保持一致：预算文件在 filesDir 根目录
    const dir: string = this.filesRoot();
    if (dir.length === 0) {
      return true;
    }
    // 统一到 Resilience 的持久化预算：扩展自愈、界面重连、看门狗各用各的额度，
    // 互不抢占也不会因为各写一份文件而互相覆盖。
    // strict=true：预算写不进盘时返回 false —— 不允许在无法记账的情况下无限重连。
    return consumeRestartBudget(dir, 'ui', 10 * 60 * 1000, 5, true);
  }

  private clearVpnRestartBudget(): void {
    clearAllRestartBudget(this.filesRoot());
  }

  private refreshState(): void {
    // 第 37 轮（存活优先）：只有本机代理确实需要时，才同步加载当前那一套内核库。
    // VPN 模式下内核跑在 :vpn 扩展进程，UI 旧实现为了 sbIsRunning()/sbSetLogDir() 在每次启动就
    // dlopen 当前内核；再叠加顶部静态 import 的另一套 .so，UI 常驻映射两套内核，内存压力下最易被回收。
    if (this.localProxyOnly && this.running) {
      try {
        this.running = this.kb().sbIsRunning() === 1;
      } catch (e) {
        // loadNativeModule 失败不能抛进 UI 生命周期（否则可能闪退），只记录并保持可控状态
        this.statusText = '内核不可用';
        this.serviceMsg = '内核模块加载失败：' + (e as Error).message;
      }
      if (!this.running) {
        this.logText = '服务未启动';
      }
    } else if (this.localProxyOnly && this.starting) {
      // 本机代理启动中：statusText 由 startLocalKernel 维护，这里不抢先加载内核
    } else if (this.localProxyOnly && isLocalProxyActive(this.filesRoot())) {
      // 同一进程内页面重建但本地内核仍在跑：按需加载一次核对真实状态
      try {
        this.running = this.kb().sbIsRunning() === 1;
      } catch (e) {
        this.running = false;
      }
    } else if (!this.localProxyOnly) {
      // VPN 模式或尚未开始服务：本地内核状态不参与，VPN 状态由扩展心跳维护。
      // 注意 VPN 模式下 running 也被用作「服务运行」标志（startVpn/applyVpnPhase 会写），
      // 已有 VPN 状态时不能在刷新时清零。
      if (!this.vpnOn && !this.vpnStarting && !this.resumePending && !this.starting) {
        this.running = false;
        this.statusText = '未启动';
        this.logText = '服务未启动';
      }
    } else {
      // 本机代理模式下未运行且无活跃标记：直接显示未启动，不为一次状态查询加载内核
      this.running = false;
      this.statusText = '未启动';
      this.logText = '服务未启动';
    }
    if (this.localProxyOnly && this.running) {
      this.statusText = '已启动';
      try {
        this.kb().sbSetLogDir(this.ctxDir());
      } catch (e) {
        // 日志目录设置失败不影响本地内核
      }
    }
    this.api.setBase(this.apiBase);
    this.api.setSecret(readClashSecret(this.ctxDir()));
  }

  private tick(): void {
    this.ensureLayout();
    this.tickCount = (this.tickCount + 1) % 4;
    if (this.localProxyOnly && this.running && !this.starting && this.tickCount === 0) {
      const cached: KernelApi | null = cachedUiKernelApi(this.activeKernel);
      if (cached !== null) {
        let kernelAlive: boolean = false;
        try {
          kernelAlive = cached.sbState() === 2;
        } catch (e) {
          kernelAlive = false;
        }
        if (!kernelAlive) {
          this.logWatchdog('local kernel died while running, schedule restart');
          this.running = false;
          writeLocalProxyActive(this.filesRoot(), false);
          if (Date.now() - this.localHealAt >= 15000) {
            this.localHealAt = Date.now();
            this.startLocalKernel();
          }
        }
      }
    }
    if (this.showWarp && this.warpPolling) {
      this.pollWarpOnce();
    }
    // 应用在后台时只保留低频看门狗，别让长时任务把 500ms 的全量刷新也拖着跑。
    // 每次 tick 都从磁盘重新读 ui-bg 标记（原先是隔拍才读）：EntryAbility.onForeground
    // 会删除该标记，缓存值若不能及时刷新，界面回前台后会一直走后台分支不再刷新。
    this.uiBg = isUiBackground(this.filesRoot());
    if (!this.renderGate.active || this.disposed) {
      // 后台时 UI 刷新全部停掉，但隧道看护必须继续：
      // 旧实现把 syncVpnState 也一起停在了 tickCount==0（每 2 秒才看一次），
      // 而扩展心跳是 2 秒一次、判死窗口只有 12 秒，边界上很容易错过一次判死。
      // 现在后台仍然每次 tick 都判活（纯文件读，开销可忽略），只是不再刷新界面。
      if (this.vpnOn) {
        this.bgRecoverSeq = 0;
        this.syncVpnState();
        // 后台长期运行时每 30 秒把自愈链路状态落一次盘，方便事后排障
        this.bgWatchSeq = (this.bgWatchSeq + 1) % 60;
        if (this.bgWatchSeq === 0) {
          this.logWatchdog('bg watch alive, vpnOn=' + this.vpnOn + ' selfHeals=' + this.selfHealSeen);
        }
      } else if (!this.starting && !this.vpnStarting && !this.resumePending && isVpnDesired(this.filesRoot())) {
        // 第 32 轮：vpnOn=false 但用户仍期望 VPN 开着（后台重启被拒 / restore 落空 / 冷却残留态）：
        // 每 30 拍（约 15 秒）尝试一次 restoreVpnState（仍受 10 分钟 5 次的持久化预算约束），
        // 不再像旧实现那样只能等用户切回 App 才恢复。
        this.bgRecoverSeq = (this.bgRecoverSeq + 1) % 30;
        if (this.bgRecoverSeq === 0) {
          this.logWatchdog('bg watch: vpn desired but off, try restore');
          this.restoreVpnState();
        }
      }
      return;
    }
    if (this.uiBg) {
      if (this.vpnOn) {
        this.syncVpnState();
        this.bgWatchSeq = (this.bgWatchSeq + 1) % 60;
        if (this.bgWatchSeq === 0) {
          this.logWatchdog('bg watch alive, vpnOn=' + this.vpnOn + ' selfHeals=' + this.selfHealSeen);
        }
      } else if (!this.starting && !this.vpnStarting && !this.resumePending && isVpnDesired(this.filesRoot())) {
        this.bgRecoverSeq = (this.bgRecoverSeq + 1) % 30;
        if (this.bgRecoverSeq === 0) {
          this.logWatchdog('ui-bg stale: vpn desired but off, try restore');
          this.restoreVpnState();
        }
      }
      return;
    }
    // 测速进行中不要用旧 proxies.json 整个覆盖 nodes：会把刚测出来的延迟冲回旧值
    if (this.tickCount === 0 && this.tab === 0 && (this.running || this.vpnOn) && !this.testingDelay) {
      this.loadGroups();
    }
    // 每秒对一次扩展心跳：扩展被系统回收 / 内核崩了，这里才能发现并自动重连
    if (this.vpnOn && this.tickCount % 2 === 0) {
      this.syncVpnState();
    }
    // 第 33 轮补充修复：页面一直停留在前台时也要能自动恢复。
    // 旧实现只有 onAppear / onPageShow / 后台 tick 会走 restoreVpnState：前台恢复撞上预算冷却后
    // 没有任何一拍会再重试，冷却到期 VPN 仍关着（直到用户切走再切回）。每 2 秒调一次，
    // 冷却期/正在恢复/未期望都会在 restoreVpnState 内部直接返回，不会重复拉起。
    if (!this.vpnOn && !this.starting && !this.vpnStarting && !this.resumePending &&
      this.tickCount === 0 && isVpnDesired(this.filesRoot())) {
      this.restoreVpnState();
    }
    // Clash 模式的真实状态在内核里（cache.db / default_mode 都可能让它不是 rule）：
    // VPN 模式读扩展落盘的 clash-config.json，本地内核直接 GET /configs，以内核为准回填 UI。
    if (this.tickCount === 0) {
      if (this.vpnOn) {
        this.syncModeFromFile();
      } else if (this.running) {
        this.syncModeLocal();
      }
      // 订阅到期自动更新（60 秒节流；只在界面活跃时跑）
      this.autoUpdateDueSubs();
    }
    // 运行期不再裁日志：内核以 O_APPEND 持有 kernel.log 的 fd，
    // 此时「.tmp + rename」覆盖会把内核后续输出写到旧 inode，日志表现为「回退/消失」。
    // 裁剪改为「启动前一次（startupTrim / trimKernelLogs）+ 停止后一次（stopKernel）」。
    if (!this.running && !this.vpnOn) {
      // 停止后把进程内存一起清掉：旧实现只清 memMB/heapMB/goroutines，
      // kernelPssMB/appRssMB/appPssMB 会一直留着上一次运行的值，
      // 内存详情页在服务停止后仍显示「内核进程 PSS 135 MB / RSS 230 MB」。
      this.memMB = 0;
      this.heapMB = 0;
      this.goroutines = 0;
      if (this.kernelPssMB !== 0) { this.kernelPssMB = 0; }
      if (this.appPssMB !== 0) { this.appPssMB = 0; }
      if (this.appRssMB !== 0) { this.appRssMB = 0; }
      return;
    }
    if (this.tickCount === 0) {
      this.loadMemoryInfo();
    }
    if (this.tickCount === 0 && (this.showConns || this.showTraffic) && this.vpnOn) {
      this.refreshConnsFromFile();
    }
    // 系统网卡计数：和状态栏右上角的速率同源，不受"只统计代理流量"影响
    if (!this.ifaceInFlight && Date.now() - this.lastIfaceCallAt >= 900) {
      this.lastIfaceCallAt = Date.now();
      this.loadIfaceStats();
    }
    if (this.tab === 1 && !this.logPaused && this.tickCount % 2 === 0) {
      this.loadLog();
    }
    // 上一次请求还没回来、或者正处于退避窗口内，就不再堆积新请求
    if (this.statsInFlight || Date.now() < this.nextStatsAt) {
      return;
    }
    this.loadStats();
  }

  private async loadStats(): Promise<void> {
    this.statsInFlight = true;
    const now: number = Date.now();
    try {
      if (this.vpnOn) {
        // VPN 模式下内核跑在扩展进程，127.0.0.1:9090 从主进程不可达，
        // 直接读扩展每秒写出的 traffic.json，避免每 500ms 发一次注定超时的请求。
        this.applyConnFile();
        this.nextStatsAt = now + 900;
        return;
      }
      // 在途请求加会话守卫：停止/重启或本机↔VPN 切换期间迟到的响应不能写进新状态；
      // 本机模式失败时也不能读 VPN 扩展残留的 traffic.json 当成本机数据。
      const session: number = this.kernelSession;
      const wasVpn: boolean = this.vpnOn;
      let rawResp: string = '';
      const client = http.createHttp();
      try {
        const resp = await client.request(this.apiBase + '/connections', {
          method: http.RequestMethod.GET,
          connectTimeout: 1500,
          readTimeout: 1500,
          header: this.clashHeaders(),
          // 内核/中间层可能回二进制，不声明 STRING 时 result 会变成 ArrayBuffer
          expectDataType: http.HttpDataType.STRING
        });
        if (resp.responseCode === 200) {
          rawResp = resp.result.toString();
        }
      } catch (e) {
        rawResp = '';
      } finally {
        client.destroy();
      }
      if (this.disposed || session !== this.kernelSession || wasVpn !== this.vpnOn || this.vpnOn) {
        return;
      }
      // 200 不等于内容是合法 JSON（错误页/半截响应）：applyConnJson 返回是否真正解析并应用。
      const ok: boolean = rawResp.length > 0 ? this.applyConnJson(rawResp) : false;
      if (ok) {
        this.apiFailCount = 0;
        // 成功时也以「完成时刻」为基准：请求耗时接近 1.5s 时，用发起时刻 now+500 已过期，
        // 下一拍会立刻再发，退避/节流形同虚设。
        this.nextStatsAt = Date.now() + 500;
      } else {
        this.backoff();
      }
      try {
        const stats: string = this.kb().sbStats();
        const sobj: StatsJson = JSON.parse(stats) as StatsJson;
        this.heapMB = sobj.mem;
        this.goroutines = sobj.goroutines;
      } catch (e) {
        // ignore
      }
    } catch (e) {
      if (!this.disposed && !this.vpnOn) {
        this.backoff();
      }
    } finally {
      this.statsInFlight = false;
    }
  }

  /**
   * 内核 API 连不上时逐步退避（1s / 1.5s / 2s），避免持续堆积超时请求。
   * 以调用时刻（请求结束）为基准：旧实现用请求发起时刻计算，失败耗时 1.5s 时退避早已过期，
   * 真实间隔退化成「每拍都发 + 每次都打满超时」，递增退避对慢超时完全失效。
   */
  private backoff(): void {
    this.apiFailCount = Math.min(this.apiFailCount + 1, 3);
    this.nextStatsAt = Date.now() + 500 * (this.apiFailCount + 1);
  }

  private applyConnFile(): void {
    try {
      const raw: string = fs.readTextSync(this.ctxDir() + '/traffic.json');
      this.applyConnJson(raw);
    } catch (e) {
      // ignore
    }
  }

  /**
   * 应用一份 Clash /connections JSON（HTTP 响应或扩展落盘的 traffic.json）。
   * 返回 true 仅表示 raw 是合法 JSON 对象且已提交到状态；解析失败/非对象返回 false，调用方可据此回退与退避。
   */
  private applyConnJson(raw: string): boolean {
    // 页面销毁后不再接收异步/文件轮询结果，避免向已销毁组件写 @State
    if (this.disposed) {
      return false;
    }
    let parsed: Object;
    try {
      parsed = JSON.parse(raw) as Object;
    } catch (e) {
      return false;
    }
    if (parsed === null || parsed === undefined || typeof parsed !== 'object' || Array.isArray(parsed)) {
      return false;
    }
    const obj: Record<string, Object> = parsed as Record<string, Object>;
    const memory: number = Number(obj['memory']);
    const pssKb: number = Number(obj['pssKb']);
    const rssKb: number = Number(obj['rssKb']);
    const goroutines: number = Number(obj['goroutines']);
    if (this.vpnOn && Number.isFinite(memory) && memory > 0) {
      this.heapMB = Math.round(memory / 1048576);
    }
    if (this.vpnOn && Number.isFinite(pssKb) && pssKb > 0) {
      this.kernelPssMB = Math.round(pssKb / 1024);
    }
    if (this.vpnOn && Number.isFinite(rssKb) && rssKb > 0) {
      this.memMB = Math.round(rssKb / 1024);
    }
    if (this.vpnOn && Number.isFinite(goroutines) && goroutines > 0) {
      this.goroutines = goroutines;
    }
    // 内核/中间层字段类型不一定可靠：先清洗成有限数字与数组，
    // 否则 undefined/字符串会污染累计流量并让界面显示 NaN/undefined
    const upNum: number = Number(obj['uploadTotal']);
    const downNum: number = Number(obj['downloadTotal']);
    const up: number = Number.isFinite(upNum) ? upNum : 0;
    const down: number = Number.isFinite(downNum) ? downNum : 0;
    const rawConns: Object | undefined = obj['connections'];
    const conns: Object[] = Array.isArray(rawConns) ? rawConns as Object[] : [];
    // 代理流量：只统计经过内核的连接，和上面的系统流量区分开
    const pNow: number = Date.now();
    if (this.lastProxyUp >= 0) {
      const pDt: number = pNow - this.lastProxyMs;
      if (pDt > 0 && pDt <= 5000) {
        const pUp: number = Math.max(0, (up - this.lastProxyUp) * 1000 / pDt);
        const pDown: number = Math.max(0, (down - this.lastProxyDown) * 1000 / pDt);
        this.proxyUp = Math.round(this.proxyUp * 0.35 + pUp * 0.65);
        this.proxyDown = Math.round(this.proxyDown * 0.35 + pDown * 0.65);
      } else if (pDt > 5000) {
        // 间隔过大（后台回前台 / 息屏 / 主线程长时间阻塞）：累计量涨的是整段间隔的字节，
        // 不能把分母钳成 500ms 再去除 —— 那会把 60s 的增量放大 120 倍，仪表「内核 ↑」与曲线出现假尖峰。
        // 这一帧只重置基线，不更新速率。
        this.proxyUp = 0;
        this.proxyDown = 0;
      }
    }
    this.lastProxyUp = up;
    this.lastProxyDown = down;
    this.lastProxyMs = pNow;
    if (!this.ifaceStatsReady) {
      // 拿不到系统网卡计数时，退回用 Clash 的累计值估算速度
      const nowMs: number = Date.now();
      const fallbackDt: number = nowMs - this.lastSampleMs;
      if (this.lastSampleMs <= 0 || up < this.lastUp || down < this.lastDown || fallbackDt <= 0 || fallbackDt > 5000) {
        // 首帧（lastSampleMs=0）、计数回退、或多轮之后才重新走到这里（网卡读数曾经可用，基线早已陈旧）：
        // 只建立基线并把速率归零。旧实现只在首帧/计数回退时重置，陈旧基线配上被钳到 500 的 dt
        // 会算出几十 MB/s 的虚假尖刺并污染曲线。
        this.upSpeed = 0;
        this.downSpeed = 0;
        this.lastSampleMs = nowMs;
        this.lastUp = up;
        this.lastDown = down;
        this.upTotal = up;
        this.downTotal = down;
        this.pushHistory(0, 0);
      } else {
        const instUp: number = Math.max(0, (up - this.lastUp) * 1000 / fallbackDt);
        const instDown: number = Math.max(0, (down - this.lastDown) * 1000 / fallbackDt);
        this.upSpeed = Math.round(this.upSpeed * 0.35 + instUp * 0.65);
        this.downSpeed = Math.round(this.downSpeed * 0.35 + instDown * 0.65);
        this.lastSampleMs = nowMs;
        this.lastUp = up;
        this.lastDown = down;
        this.upTotal = up;
        this.downTotal = down;
        this.pushHistory(this.upSpeed, this.downSpeed);
      }
    }
    let outboundCount: number = 0;
    let inboundCount: number = 0;
    const seen: string[] = [];
    for (let i = 0; i < conns.length; i++) {
      const rawItem: Object | undefined = conns[i];
      if (rawItem === null || rawItem === undefined || typeof rawItem !== 'object' || Array.isArray(rawItem)) {
        continue;
      }
      inboundCount++;
      const item: Record<string, Object> = rawItem as Record<string, Object>;
      const rawChains: Object | undefined = item['chains'];
      // chains 必须是数组：字符串也有 length，旧实现会把 "bad" 拆成 b/a/d 当成三个出站。
      if (rawChains === undefined || rawChains === null || !Array.isArray(rawChains)) {
        continue;
      }
      const chain: Object[] = rawChains as Object[];
      if (chain.length > 0 && typeof chain[0] === 'string') {
        const name: string = chain[0] as string;
        if (name.length > 0 && !seen.includes(name)) {
          seen.push(name);
          outboundCount++;
        }
      }
    }
    this.inboundCount = inboundCount;
    this.outboundCount = outboundCount;
    return true;
  }

  /** 系统网卡流量清零，准备从 0 开始统计本次服务会话 */
  private resetIface(): void {
    this.ifaceSeq++;
    this.ifaceStatsReady = false;
    this.ifaceName = '';
    this.ifaceRefreshAt = 0;
    this.lastIfaceRx = -1;
    this.lastIfaceTx = -1;
    this.lastIfaceMs = 0;
    this.ifaceBaseRx = -1;
    this.ifaceBaseTx = -1;
    this.ifaceHistMs = [];
    this.ifaceHistRx = [];
    this.ifaceHistTx = [];
    this.upSpeed = 0;
    this.downSpeed = 0;
    this.upTotal = 0;
    this.downTotal = 0;
    this.proxyUp = 0;
    this.proxyDown = 0;
    this.lastProxyUp = -1;
    this.lastProxyDown = -1;
    this.lastProxyMs = 0;
    // fallback 采样基线/曲线也要清：否则停止再启动后旧基线残留，
    // 第一帧又会用旧累计值算一次错误增量，曲线里还留着上次的峰
    this.lastUp = 0;
    this.lastDown = 0;
    this.lastSampleMs = 0;
    this.upHistory = [];
    this.downHistory = [];
  }

  private async tryIface(net: connection.NetHandle): Promise<string> {
    try {
      const props: connection.ConnectionProperties = await connection.getConnectionProperties(net);
      const nic: string = props.interfaceName;
      if (nic !== undefined && nic.length > 0) {
        await statistics.getIfaceRxBytes(nic);
        return nic;
      }
    } catch (e) {
      // 该网卡不可查询，换下一个
    }
    return '';
  }

  /** 优先默认网卡；VPN 下默认网卡可能是 tun，枚举所有网卡找一个能读计数的 */
  private async resolveIface(): Promise<string> {
    try {
      const def: connection.NetHandle = connection.getDefaultNetSync();
      if (def !== undefined && def.netId !== 0) {
        const nic: string = await this.tryIface(def);
        if (nic.length > 0) {
          return nic;
        }
      }
    } catch (e) {
      // 忽略，继续枚举
    }
    try {
      const nets: connection.NetHandle[] = await connection.getAllNets();
      for (let i = 0; i < nets.length; i++) {
        const nic: string = await this.tryIface(nets[i]);
        if (nic.length > 0) {
          return nic;
        }
      }
    } catch (e) {
      // 忽略
    }
    return '';
  }

  /** 用系统网卡累计字节算实时速率，和状态栏右上角的口径一致 */
  private async loadIfaceStats(): Promise<void> {
    this.ifaceInFlight = true;
    const seq: number = this.ifaceSeq;
    try {
      const now: number = Date.now();
      if (this.ifaceName.length === 0 || now >= this.ifaceRefreshAt) {
        this.ifaceRefreshAt = now + 15000;
        const nic: string = await this.resolveIface();
        if (this.disposed || seq !== this.ifaceSeq) { return; }
        if (nic.length > 0 && nic !== this.ifaceName) {
          this.ifaceName = nic;
          this.lastIfaceRx = -1;
          this.lastIfaceTx = -1;
          this.ifaceHistMs = [];
          this.ifaceHistRx = [];
          this.ifaceHistTx = [];
        }
      }
      if (this.ifaceName.length === 0) {
        return;
      }
      const rx: number = await statistics.getIfaceRxBytes(this.ifaceName);
      if (this.disposed || seq !== this.ifaceSeq) { return; }
      const tx: number = await statistics.getIfaceTxBytes(this.ifaceName);
      if (this.disposed || seq !== this.ifaceSeq) { return; }
      const ms: number = Date.now();
      if (this.lastIfaceRx < 0 || rx < this.lastIfaceRx || tx < this.lastIfaceTx) {
        // 第一次采样，或网卡计数被清零：重新设基线
        this.ifaceBaseRx = rx;
        this.ifaceBaseTx = tx;
        this.lastIfaceRx = rx;
        this.lastIfaceTx = tx;
        this.lastIfaceMs = ms;
        this.ifaceHistMs = [];
        this.ifaceHistRx = [];
        this.ifaceHistTx = [];
        this.ifaceStatsReady = true;
        return;
      }
      this.lastIfaceRx = rx;
      this.lastIfaceTx = tx;
      this.lastIfaceMs = ms;
      this.downTotal = Math.max(0, rx - this.ifaceBaseRx);
      this.upTotal = Math.max(0, tx - this.ifaceBaseTx);
      this.ifaceStatsReady = true;
      // 保留最近 8 个采样（约 4 秒），用约 1.5 秒前的采样算平均速率，
      // 抵消网卡计数 1 秒一跳的粒度，数值更接近状态栏
      this.ifaceHistMs.push(ms);
      this.ifaceHistRx.push(rx);
      this.ifaceHistTx.push(tx);
      while (this.ifaceHistMs.length > 8) {
        this.ifaceHistMs.shift();
        this.ifaceHistRx.shift();
        this.ifaceHistTx.shift();
      }
      for (let i = 0; i < this.ifaceHistMs.length - 1; i++) {
        const ageMs: number = ms - this.ifaceHistMs[i];
        if (ageMs < 1200 || ageMs > 3000) {
          continue;
        }
        const instDown: number = Math.max(0, (rx - this.ifaceHistRx[i]) * 1000 / ageMs);
        const instUp: number = Math.max(0, (tx - this.ifaceHistTx[i]) * 1000 / ageMs);
        this.downSpeed = Math.round(this.downSpeed * 0.4 + instDown * 0.6);
        this.upSpeed = Math.round(this.upSpeed * 0.4 + instUp * 0.6);
        this.pushHistory(this.upSpeed, this.downSpeed);
        break;
      }
    } catch (e) {
      if (!this.disposed && seq === this.ifaceSeq) {
        this.ifaceStatsReady = false;
        this.lastIfaceRx = -1;
        this.lastIfaceTx = -1;
      }
    } finally {
      this.ifaceInFlight = false;
    }
  }

  private pushHistory(up: number, down: number): void {
    const u: number[] = this.upHistory.slice();
    const d: number[] = this.downHistory.slice();
    u.push(up);
    d.push(down);
    while (u.length > 40) {
      u.shift();
      d.shift();
    }
    this.upHistory = u;
    this.downHistory = d;
  }

  private barHeight(v: number): number {
    const max: number = 36;
    const peak: number = this.peak();
    if (peak <= 0) {
      return 2;
    }
    return Math.max(2, Math.round(v / peak * max));
  }

  private peak(): number {
    let p: number = 0;
    for (let i = 0; i < this.upHistory.length; i++) {
      p = Math.max(p, this.upHistory[i]);
    }
    for (let i = 0; i < this.downHistory.length; i++) {
      p = Math.max(p, this.downHistory[i]);
    }
    return p;
  }

  private formatSpeed(bytesPerSec: number): string {
    if (bytesPerSec < 1024) {
      return bytesPerSec + ' B/s';
    }
    if (bytesPerSec < 1024 * 1024) {
      return (bytesPerSec / 1024).toFixed(1) + ' KB/s';
    }
    return (bytesPerSec / 1024 / 1024).toFixed(2) + ' MB/s';
  }

  private formatSize(bytes: number): string {
    if (bytes < 1024) {
      return bytes + ' B';
    }
    if (bytes < 1024 * 1024) {
      return (bytes / 1024).toFixed(1) + ' KB';
    }
    return (bytes / 1024 / 1024).toFixed(1) + ' MB';
  }

  /** VPN 模式：读扩展落盘的 clash-config.json 同步内核当前 mode */
  private syncModeFromFile(): void {
    try {
      const raw: string = fs.readTextSync(this.ctxDir() + '/clash-config.json');
      const o: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
      // clash-config.json 带写入时间 ts：早于最近一次 setMode 的文件是旧值（扩展最长 15 秒才刷新），
      // 不能拿来回滚 UI。旧文件没 ts 视为 0 → 若刚切过 mode 会被跳过。
      const ts: number = Number((o['ts'] ?? 0).toString());
      // ts 解析失败会得到 NaN，而 `NaN < x` 恒为 false —— 旧写法会让损坏的
      // clash-config.json 被当成「最新值」采纳，把用户刚切的模式回滚掉。
      // 这里把非有限值一律当作 0（最旧），从而走下面的「过期就跳过」分支。
      const safeTs: number = Number.isFinite(ts) ? ts : 0;
      if (safeTs < this.modeChangedAt) {
        return;
      }
      const m: string = (o['mode'] ?? '').toString().toLowerCase();
      if ((m === 'rule' || m === 'global' || m === 'direct') && m !== this.mode) {
        this.mode = m;
      }
    } catch (e) {
      // 还没写出来
    }
  }

  /** 本地内核：直接 GET /configs 同步当前 mode */
  private async syncModeLocal(): Promise<void> {
    // 记下发请求时的 modeSeq + mode 快照：若这期间用户点了 setMode（PATCH 已 ++seq 但还没返回，
    // 这时发出的 GET 拿到的就是新 seq），回来时 this.mode 已变 → 该旧 GET 结果必须丢弃。
    const seq: number = this.modeSeq;
    const session: number = this.kernelSession;
    const modeBefore: string = this.mode;
    try {
      const client = http.createHttp();
      try {
        const resp = await client.request(this.apiBase + '/configs', {
          method: http.RequestMethod.GET,
          connectTimeout: 1500,
          readTimeout: 1500,
          header: this.clashHeaders(),
          expectDataType: http.HttpDataType.STRING
        });
        if (this.disposed || seq !== this.modeSeq || this.mode !== modeBefore ||
          session !== this.kernelSession || !this.running || this.vpnOn) {
          return;
        }
        if (resp.responseCode === 200) {
          const raw: Object = JSON.parse(resp.result.toString()) as Object;
          if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
            return;
          }
          const o: Record<string, Object> = raw as Record<string, Object>;
          const m: string = o['mode'] === undefined ? '' : o['mode'].toString().toLowerCase();
          if ((m === 'rule' || m === 'global' || m === 'direct') && m !== this.mode) {
            this.mode = m;
          }
        }
      } finally {
        client.destroy();
      }
    } catch (e) {
      // ignore
    }
  }

  private async setMode(value: string): Promise<void> {
    // 注意：sing-box 的 PATCH /configs 只认 JSON body（{"mode":"..."}），
    // 不读 query 参数；旧实现发 `PATCH /configs?mode=x` 且 body 为空 → 内核直接 400，
    // 本地/扩展两条路都切不了模式（UI 却先改了 this.mode 显示成已切换）。
    const seq: number = ++this.modeSeq;
    const session: number = this.kernelSession;
    const expected: string = this.vpnOn ? 'vpn' : (this.running ? 'local' : 'stopped');
    const base: string = this.apiBase;
    if (this.vpnOn) {
      // VPN 模式下主进程连不上 127.0.0.1:9090 → 文件下单让扩展代发 PATCH /configs
      const ok: boolean = await this.sendVpnAction('mode', '', '', value);
      // 期间用户又点了一次模式：旧的响应/超时不能覆盖新请求的结果
      if (this.disposed || seq !== this.modeSeq || session !== this.kernelSession ||
        !this.vpnOn || this.vpnStarting || this.starting || !this.running) {
        return;
      }
      if (ok) {
        // 等扩展把新 mode 写进 clash-config.json 前，先不要用旧文件回填
        this.mode = value;
        this.modeChangedAt = Date.now();
        toast('模式已切换：' + value);
      } else {
        toast('模式切换失败：' + (this.lastVpnActionError.length > 0 ?
          this.lastVpnActionError : 'VPN 扩展未响应'));
      }
      return;
    }
    try {
      if (expected !== 'local' || base !== this.apiBase) {
        return;
      }
      const client = http.createHttp();
      try {
        const resp = await client.request(this.apiBase + '/configs', {
          method: http.RequestMethod.PATCH,
          connectTimeout: 3000,
          readTimeout: 3000,
          header: this.clashHeaders(),
          extraData: '{"mode":' + JSON.stringify(value) + '}',
          expectDataType: http.HttpDataType.STRING
        });
        if (this.disposed || seq !== this.modeSeq || session !== this.kernelSession ||
          !this.running || this.vpnOn || this.starting || base !== this.apiBase) {
          return;
        }
        if (resp.responseCode === 200 || resp.responseCode === 204) {
          this.mode = value;
          this.modeChangedAt = Date.now();
          toast('模式已切换：' + value);
        } else {
          toast('模式切换失败：HTTP ' + resp.responseCode);
        }
      } finally {
        // 旧实现只在成功分支 destroy，切模式失败时会漏掉 http 客户端
        client.destroy();
      }
    } catch (e) {
      if (!this.disposed && seq === this.modeSeq && session === this.kernelSession) {
        toast('模式切换失败：' + (e as Error).message);
      }
    }
  }

  private loadLog(): void {
    let size: number = 0;
    try {
      size = fs.statSync(this.ctxDir() + '/kernel.log').size;
    } catch (e) {
      return;
    }
    // 文件没长大就不重复读尾部（原来每 500ms 读 512KB，白白耗 IO）
    if (size === this.lastLogSize) {
      return;
    }
    let raw: string = '';
    try {
      raw = this.readKernelLog();
    } catch (e) {
      raw = '';
    }
    // 读失败时不要前移水位：否则这一窗口的内容永远不会再被读到
    if (raw.length === 0 && size > 0) {
      return;
    }
    this.lastLogSize = size;
    if (raw === this.lastLogRaw) {
      return;
    }
    this.lastLogRaw = raw;
    const text: string = raw.replace(/\u001b\[[0-9;]*m/g, '');
    const pieces: string[] = text.split('\n');
    const lines: string[] = [];
    for (let i = 0; i < pieces.length; i++) {
      const l: string = pieces[i].trimEnd();
      if (l.length > 0) {
        lines.push(l);
      }
    }
    this.allLogLines = lines.length > 2000 ? lines.slice(lines.length - 2000) : lines;
    this.logUpdatedAt = this.hms();
    this.rebuildLogLines();
  }

  private hms(): string {
    const d: Date = new Date();
    const p = (n: number): string => (n < 10 ? '0' + n : '' + n);
    return p(d.getHours()) + ':' + p(d.getMinutes()) + ':' + p(d.getSeconds());
  }

  /** 只读 kernel.log 的尾部 512 KB（约 2000 行），避免把老日志整个读进内存 */
  private readKernelLog(): string {
    const path: string = this.ctxDir() + '/kernel.log';
    const stat = fs.statSync(path);
    const maxBytes: number = 512 * 1024;
    const start: number = stat.size > maxBytes ? stat.size - maxBytes : 0;
    const len: number = stat.size - start;
    if (len <= 0) {
      return '';
    }
    const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
    try {
      const buf: ArrayBuffer = new ArrayBuffer(len);
      // 单次 readSync 可能短读；旧实现只读一次，loadLog 却按 stat.size 记水位，
      // 文件不再增长时这段缺失的日志永远不会补读。这里循环读满尾部窗口。
      let read: number = 0;
      while (read < len) {
        const part: ArrayBuffer = new ArrayBuffer(Math.min(64 * 1024, len - read));
        const n: number = fs.readSync(file.fd, part, { offset: start + read, length: part.byteLength });
        if (n <= 0) {
          break;
        }
        new Uint8Array(buf, read, n).set(new Uint8Array(part, 0, n));
        read += n;
      }
      // 短读时缓冲区尾部是 0，整块解码会得到一长串 \u0000
      let text: string = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf, 0, read));
      if (start > 0) {
        const nl: number = text.indexOf('\n');
        if (nl >= 0) {
          text = text.substring(nl + 1);
        }
      }
      return text;
    } finally {
      fs.closeSync(file);
    }
  }

  /** 测速/健康检查产生的探测日志，默认不显示（urltest 每 3 分钟一轮，8 个节点 ≈ 每分钟十几条） */
  private isProbeLog(line: string): boolean {
    if (line.includes('generate_204')) {
      return true;
    }
    if (line.includes('outbound connection to www.gstatic.com')) {
      return true;
    }
    if (line.includes('outbound connection to www.google.com')) {
      return true;
    }
    // urltest 自身的每轮探测（DEBUG）
    if (line.includes('urltest[')) {
      return true;
    }
    // 网络质量/urltest 的 DNS 探测行（如 "dns: exchanged AAAA www.gstatic.com. ..."）：
    // 旧实现只认 outbound connection 整串，DNS 查询/缓存命中行全部漏过滤，
    // 真机上「隐藏测速」高亮后列表仍被 www.gstatic.com 的 DNS 行刷屏。
    if (line.includes('dns:') && (line.includes('www.gstatic.com') || line.includes('www.google.com'))) {
      return true;
    }
    // 网络质量探测经本地 mixed 入站访问 generate_204 时，内核会打印
    // "mixed[mixed-in]: → www.gstatic.com:443" 之类的入站连接行，同样属于测速噪声。
    if (line.includes('mixed[mixed-in]:') && (line.includes('www.gstatic.com') || line.includes('www.google.com'))) {
      return true;
    }
    return false;
  }

  /** 列表属性压缩：rule_set 保留最后一项，domain_suffix 等只留个数 */
  private compactList(s: string, key: string): string {
    let out: string = s;
    const mark: string = key + '=[';
    let idx: number = out.indexOf(mark);
    while (idx >= 0) {
      const start: number = idx + mark.length;
      const close: number = out.indexOf(']', start);
      if (close < 0) {
        break;
      }
      const body: string = out.substring(start, close);
      const raw: string[] = body.split(' ');
      const items: string[] = [];
      for (let i = 0; i < raw.length; i++) {
        if (raw[i].length > 0) {
          items.push(raw[i]);
        }
      }
      let repl: string = body;
      if (items.length > 1) {
        if (key === 'rule_set') {
          repl = items[items.length - 1] + ' +' + (items.length - 1);
        } else {
          repl = '+' + items.length;
        }
      }
      out = out.substring(0, start) + repl + out.substring(close);
      idx = out.indexOf(mark, start + repl.length);
    }
    return out;
  }

  /** 压缩日志前缀并重写连接事件；正文最多保留 140 字符，完整原文仍可在详情弹窗查看 */
  private compactLog(line: string): string {
    let s: string = line;
    s = s.replace(/^[+-]\d{4} \d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} /, '');
    s = s.replace(/\[\d+ [\d.]+(?:ms|s|µs)\] ?/g, '');
    s = s.replace(/\[\d+ms\]/g, '');

    // INFO 是默认级别，配色只看 ERROR/WARN/DEBUG，去掉能省 5 个字符
    s = s.replace(/^INFO /, '');

    // 连接事件重写成「协议 源 → 目标 via 出站」。
    // 原文：router: pre-match: forward tcp connection from 30.0.0.1:36186 to 172.217.119.4:443 via outbound/warp-masque[warp]
    // 目标地址是最有用的信息，但按 64 字符一刀切正好切在它前面，等于白留一行。
    s = s.replace(
      /router: (?:pre-match: )?forward (tcp|udp) connection from (\S+) to (\S+) via outbound\/[a-z0-9-]+\[([^\]]*)\]/g,
      '$1 $2 → $3 via $4');
    s = s.replace(/router: (?:pre-match: )?forward (tcp|udp) connection from (\S+) to (\S+)/g,
      '$1 $2 → $3');
    // endpoint/warp-masque[warp]: connected via HTTP/3 to 162.159.198.1:443 → warp: HTTP/3 → 162.159.198.1:443
    s = s.replace(/endpoint\/[a-z0-9-]+\[([^\]]*)\]: connected via (HTTP\/[23]) to (\S+)/g,
      '$1: $2 → $3');
    // 策略组切换 / 选中：outbound/selector[grp]: selected outbound/x[node] → grp: → node
    s = s.replace(/(?:inbound|outbound)\/[a-z0-9-]+\[([^\]]*)\]: selected (?:inbound|outbound)\/[a-z0-9-]+\[([^\]]*)\]/g,
      '$1: → $2');

    s = s.replace(/outbound\/urltest\[[^\]]*\]: /g, 'urltest: ');
    s = s.replace('urltest: outbound edgetunnel/', 'urltest: ');
    s = s.replace(/urltest: (.*?) available: /g, 'urltest: $1 ');
    s = s.replace(/urltest: (.*?) unavailable: .*/g, 'urltest: $1 timeout');

    s = s.replace(/(inbound|outbound)\/([a-z0-9-]+)\[([^\[\]]*)\]: /g, '$2[$3]: ');
    s = s.replace(/\btun\[tun-in\]: /g, 'tun: ');
    s = s.replace(/\[edgetunnel\//g, '[');

    s = s.replace(/router: (pre-)?match\[\d+\] /g, 'router: ');
    s = s.replace(/dns: (pre-)?match\[\d+\] /g, 'dns: ');
    s = s.replace('router: inbound=tun-in => ', 'router: tun-in => ');
    s = s.replace(/router: sniffed (?:packet )?protocol: (\w+), domain: ([^,\s]+)(?:, client: \S+)?/g,
      'router: $1 $2');
    s = s.replace('router: sniffed packet protocol: ', 'router: ');
    s = s.replace('router: attempt to sniff fragmented QUIC client hello', 'router: fragmented QUIC hello');
    s = s.replace('router: port=53 || protocol=dns => hijack-dns', 'router: dns => hijack-dns');
    s = s.replace(/router: => /g, 'router: ');
    s = s.replace(/=> route-options\(([^)]+)\)/g, '=> $1');
    s = s.replace(/=> route\(([^)]+)\)/g, '=> ($1)');
    s = s.replace('=> predefined(NOERROR)', '=> predefined');

    const keys: string[] = ['rule_set', 'domain_suffix', 'domain_keyword', 'domain', 'ip_cidr',
      'package_name', 'process_name', 'geosite', 'geoip', 'query_type'];
    for (let i = 0; i < keys.length; i++) {
      s = this.compactList(s, keys[i]);
    }

    s = s.replace('dns: exchange ', 'dns: ');
    s = s.replace(/dns: exchanged ([A-Z]+) (\S+) \d+ IN [A-Z]+ .*/g, 'dns: $2 IN $1');
    s = s.replace(/dns: cached ([A-Z]+) (\S+) \d+ IN [A-Z]+ .*/g, 'dns: $2 IN $1 ✓');
    s = s.replace(/dns: exchanged (\S+) NOERROR \d+/g, 'dns: $1 NOERROR');
    s = s.replace(/dns: cached (\S+) NOERROR \d+/g, 'dns: $1 NOERROR ✓');
    s = s.replace(/dns: lookup succeed for (\S+?): (\S+)/g, 'dns: $1 → $2');

    s = s.replace('outbound connection to ', '→ ');
    s = s.replace('inbound connection from ', '← ');
    s = s.replace('inbound connection to ', '→ ');
    s = s.replace('inbound DNS packet from ', 'DNS← ');
    s = s.replace('inbound packet connection from ', 'pkt← ');
    s = s.replace('inbound packet connection to ', 'pkt→ ');

    s = s.replace('is unreferenced, closing idle connections', 'unreferenced');
    s = s.replace('reference: ', 'ref: ');
    s = s.replace('ref: outbound/', 'ref: ');
    s = s.replace('restful api listening at ', 'api @ ');
    s = s.replace('tcp server started at ', 'tcp @ ');
    s = s.replace('enable offload: check IFF_VNET_HDR enabled: ', 'offload: ');
    s = s.replace('tun: started at tun', 'tun: started');
    // connection: connection download finished → download finished
    s = s.replace(/^connection: connection /, '');
    // 放宽到两行可读长度；超长时仍从中间截，保留行尾常见的目标地址/错误详情
    if (s.length > 140) {
      const head: number = 64;
      const tail: number = 140 - 1 - head;
      s = s.substring(0, head) + '…' + s.substring(s.length - tail);
    }
    return s;
  }
  /**
   * 系统内存压力（第 31 轮）：后台低内存时主动释放可重建的 UI 缓存，
   * 降低主进程被系统 LowMemoryKill 清理的概率。
   * 触发源是 EntryAbility.onMemoryLevel 写入的 AppStorage 事件；
   * 页面隐藏时 tick 已停，@Watch 仍会生效 —— 那恰是最危险的时刻。
   * 只丢弃可从磁盘重新加载的内容，绝不触碰配置/偏好/VPN 状态。
   */
  private handleMemPressure(): void {
    if (this.disposed) {
      return;
    }
    const raw: string = this.tailscaleMemPressure;
    if (raw.length === 0) {
      return;
    }
    let level: number = -1;
    try {
      const dot: number = raw.indexOf('.');
      level = Number(raw.substring(dot + 1));
    } catch (e) {
      return;
    }
    // 只响应「进程在后台」的压力级别（BACKGROUND_MODERATE=4 及以上）：前台收到压力时
    // 用户可能正在看日志/预览，突然裁剪会打断操作；前台内存压力由系统前台策略兜底。
    if (!Number.isFinite(level) || level < 4) {
      return;
    }
    try {
      // 1. 日志行缓存：只保留最近 200 行显示缓存，历史可从 kernel.log 重新加载
      if (this.allLogLines.length > 200) {
        this.allLogLines = this.allLogLines.slice(this.allLogLines.length - 200);
        this.rebuildLogLines();
      }
      // 2. 大文本缓存：日志详情弹层 / 文件预览
      if (this.logDetail.length > 64 * 1024) {
        this.logDetail = '';
      }
      if (this.fileView.length > 128 * 1024) {
        this.fileView = '';
        this.fileViewRel = '';
        this.showDir = false;
      }
      // 3. 已打开的弹层：后台时不可见，直接收掉减少渲染树
      if (this.showLogMenu) {
        this.showLogMenu = false;
      }
      if (this.showConfigList) {
        this.showConfigList = false;
      }
      if (this.showFactory) {
        this.showFactory = false;
      }
      if (this.showDashSettings) {
        this.showDashSettings = false;
      }
      this.logWatchdog('memory pressure trim done (level=' + level + ', logLines=' + this.allLogLines.length + ')');
    } catch (e) {
      // 裁剪失败不影响主流程
    }
  }

  private rebuildLogLines(): void {
    const out: string[] = [];
    const orig: string[] = [];
    const q: string = this.logQuery.trim().toLowerCase();
    let visibleAll: number = 0;
    let errors: number = 0;
    let warns: number = 0;
    for (let i = 0; i < this.allLogLines.length; i++) {
      const l: string = this.allLogLines[i];
      const lvl: number = this.lineLevel(l);
      if (this.logHideProbe && this.isProbeLog(l)) {
        continue;
      }
      // 概览统计按当前「隐藏测速」口径计算，不受级别/搜索筛选影响；
      // 切到「错误」后仍能看到其它级别数量。
      visibleAll++;
      if (lvl === 4) {
        errors++;
      }
      if (lvl >= 3) {
        warns++;
      }
      if (this.logLevel > 0 && lvl > 0 && lvl < this.logLevel) {
        continue;
      }
      if (q.length > 0 && !l.toLowerCase().includes(q)) {
        continue;
      }
      out.push(this.compactLog(l));
      orig.push(l);
    }
    this.logTotal = this.allLogLines.length;
    this.logAllLevelCount = visibleAll;
    this.logErrorCount = errors;
    this.logWarnCount = warns;
    this.logLines = out;
    this.logOriginals = orig;
    this.logSource.setItems(out);
    if (this.logFollow && !this.logPaused) {
      this.scrollLogToEnd();
    }
  }

  /** 从日志行里猜级别：0 未知 / 1 DEBUG / 2 INFO / 3 WARN / 4 ERROR */
  private lineLevel(line: string): number {
    if (line.includes('FATAL') || line.includes('ERROR')) {
      return 4;
    }
    if (line.includes('WARN')) {
      return 3;
    }
    if (line.includes('INFO')) {
      return 2;
    }
    if (line.includes('DEBUG') || line.includes('TRACE')) {
      return 1;
    }
    return 0;
  }

  private logLevelOptions(): string[] {
    return ['全部', '调试及以上', '信息及以上', '警告及以上', '错误'];
  }

  private logLevelLabel(): string {
    const opts: string[] = this.logLevelOptions();
    if (this.logLevel >= 0 && this.logLevel < opts.length) {
      return opts[this.logLevel];
    }
    return '全部';
  }

  private logSummaryCount(level: number): number {
    if (level === 0) {
      return this.logAllLevelCount;
    }
    if (level === 4) {
      return this.logErrorCount;
    }
    return this.logWarnCount;
  }

  private logSummaryColor(level: number): ResourceColor {
    if (this.logLevel === level) {
      return ACCENT;
    }
    const n: number = this.logSummaryCount(level);
    if (level === 4 && n > 0) {
      return $r('app.color.log_error');
    }
    if (level === 3 && n > 0) {
      return $r('app.color.log_warn');
    }
    return TEXT_DIM;
  }

  private toggleLogPause(): void {
    this.logPaused = !this.logPaused;
    if (this.logPaused) {
      toast('已暂停日志刷新');
      return;
    }
    this.logFollow = true;
    this.loadLog();
    this.scrollLogToEnd();
    toast('已继续刷新日志');
  }

  private logStamp(): string {
    const d: Date = new Date();
    const p = (n: number): string => (n < 10 ? '0' + n : '' + n);
    return d.getFullYear() + p(d.getMonth() + 1) + p(d.getDate()) + '-' +
      p(d.getHours()) + p(d.getMinutes()) + p(d.getSeconds());
  }

  private async saveLog(): Promise<void> {
    // 导出用 allLogLines（完整原文）：logOriginals 是「当前筛选视图」过滤后的结果，
    // 默认隐藏测速行 + 级别筛选 + 搜索词，会把排障最关键的 generate_204 / urltest 行全丢掉。
    if (this.allLogLines.length === 0) {
      toast('暂无日志');
      return;
    }
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const dp: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
      const opts: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      opts.newFileNames = ['sing-box-log-' + this.logStamp() + '.txt'];
      // 用户看到的那份日志在打开系统保存面板之前就定下来：await 期间 tick 仍会 loadLog 追加/裁剪行，
      // 或停止服务触发 clearLog。旧实现 await 回来再读 this.allLogLines，写出的可能是新日志甚至 0 字节，
      // 与 toast 行数也对不上。这里先做快照，写出与提示都只用快照。
      const snapshot: string[] = this.allLogLines.slice(0);
      const logText: string = snapshot.join('\n');
      const uris: string[] = await dp.save(opts);
      if (uris.length === 0) {
        return;
      }
      const out = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        // 导出原文而不是展示行：logLines 被截断到 64 字符并隐藏了测速行，报障时没有价值。
        // 短写保护：日志可能含中文节点名，必须写满全部 UTF-8 字节才提示「已保存」。
        writeAllText(out.fd, logText);
      } finally {
        fs.closeSync(out);
      }
      toast('已保存 ' + snapshot.length.toString() + ' 行到所选位置');
    } catch (e) {
      toast('保存失败：' + (e as Error).message);
    }
  }

  private cancelQualityTest(): void {
    // 只结束这一轮测试：qSerial 是用户的配置项，取消测试不该顺手把它改掉。
    // 递增世代号让仍在等待 warm-up/探针的旧一轮作废；立即重开时新一轮拿更新的序号。
    this.qRunSeq = (this.qRunSeq ?? 0) + 1;
    this.qRunning = false;
    this.qResult = '已取消测试';
  }

  private deleteLogs(): void {
    let truncated: boolean = false;
    let failure: string = '';
    try {
      // 文件存在才截断：原先用 CREATE|TRUNC，文件本来不存在时也把它创建出来并报「已删除」
      if (fs.accessSync(this.ctxDir() + '/kernel.log')) {
        const f = fs.openSync(this.ctxDir() + '/kernel.log',
          fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.closeSync(f);
      }
      truncated = true;
    } catch (e) {
      failure = (e as Error).message;
    }
    // 复用 clearLog：水位/原文/logSource/更新时间一起复位
    // （旧实现只清 4 个字段 → 删完还显示旧「更新时间」；水位没归 -1 时，
    //   新日志大小恰好等于旧水位还会被 loadLog 当「没变化」直接跳过）
    this.clearLog();
    this.logPaused = false;
    this.logFollow = true;
    // 只有真正截断/文件不存在时才提示成功；失败不能让用户以为磁盘日志已清空。
    toast(truncated ? '日志已删除' : ('部分清理：界面缓存已清空，但日志文件未能截断（' + failure + '）'));
  }

  private logColor(line: string): ResourceColor {
    if (line.includes('ERROR') || line.includes('FATAL')) {
      return $r('app.color.log_error');
    }
    if (line.includes('WARN')) {
      return $r('app.color.log_warn');
    }
    if (line.includes('DEBUG')) {
      return $r('app.color.log_debug');
    }
    return $r('app.color.log_info');
  }

  private scrollLogToEnd(): void {
    const scroll = (): void => {
      // 页面销毁后 Scroller 已解绑，滚动会抛异常/无效回调
      if (this.disposed) {
        return;
      }
      try {
        this.logScroller.scrollEdge(Edge.Bottom);
      } catch (e) {
        // scroll 未挂载时忽略
      }
    };
    // 页面刚切换时 Scroll 可能还没完成布局，隔两档时间各滚一次
    setTimeout(scroll, 120);
    setTimeout(scroll, 420);
  }

  private memText(): string {
    return this.memMB < 0 ? '—' : this.memMB + ' MB';
  }

  private totalRssMB(): number {
    if (this.vpnOn) {
      return this.memMB + this.appRssMB;
    }
    // 本地模式内核和 UI 在同一个进程里，不能重复相加
    return this.memMB;
  }

  private totalPssMB(): number {
    if (this.vpnOn) {
      return this.kernelPssMB + this.appPssMB;
    }
    return this.kernelPssMB;
  }

  private memLine(rss: number, pss: number): string {
    if (rss <= 0 && pss <= 0) {
      return '—';
    }
    let out: string = '';
    if (rss > 0) {
      out = 'RSS ' + rss + ' MB';
    }
    if (pss > 0) {
      out = out.length > 0 ? out + ' · PSS ' + pss + ' MB' : 'PSS ' + pss + ' MB';
    }
    return out;
  }

  /** 完整的内存实时数据：优先读 /proc/meminfo，读不到退回 hidebug.getSystemMemInfo */
  private loadMemoryInfo(): void {
    let ok: boolean = false;
    try {
      const text: string = fs.readTextSync('/proc/meminfo');
      if (text.length > 0) {
        const map: Record<string, number> = {};
        const lines: string[] = text.split('\n');
        for (let i = 0; i < lines.length; i++) {
          const line: string = lines[i];
          const idx: number = line.indexOf(':');
          if (idx <= 0) {
            continue;
          }
          const key: string = line.substring(0, idx).trim();
          const kb: number = Number(line.substring(idx + 1).replace('kB', '').trim());
          if (!isNaN(kb)) {
            map[key] = kb;
          }
        }
        const total: number = map['MemTotal'] ?? 0;
        if (total > 0) {
          this.sysTotalMB = Math.round(total / 1024);
          this.sysFreeMB = Math.round((map['MemFree'] ?? 0) / 1024);
          this.sysAvailMB = Math.round((map['MemAvailable'] ?? map['MemFree'] ?? 0) / 1024);
          this.sysCachedMB = Math.round(((map['Cached'] ?? 0) + (map['Buffers'] ?? 0)) / 1024);
          this.swapTotalMB = Math.round((map['SwapTotal'] ?? 0) / 1024);
          this.swapFreeMB = Math.round((map['SwapFree'] ?? 0) / 1024);
          this.sysUsedMB = Math.max(0, this.sysTotalMB - this.sysAvailMB);
          ok = true;
        }
      }
    } catch (e) {
      ok = false;
    }
    if (!ok) {
      try {
        const info = hidebug.getSystemMemInfo();
        this.sysTotalMB = Math.round(Number(info.totalMem) / 1024);
        this.sysFreeMB = Math.round(Number(info.freeMem) / 1024);
        this.sysAvailMB = Math.round(Number(info.availableMem) / 1024);
        this.sysUsedMB = Math.max(0, this.sysTotalMB - this.sysAvailMB);
        this.sysCachedMB = Math.max(0, this.sysAvailMB - this.sysFreeMB);
        this.swapTotalMB = 0;
        this.swapFreeMB = 0;
        // hidebug 兜底成功也算「读到系统内存」：旧实现没置 ok=true，
        // 后面 `if (!ok) return;` 会把异步应用内存采样与 memUpdatedAt 全跳过。
        ok = true;
      } catch (e) {
        // ignore
      }
    }
    // 成功读到 /proc/meminfo 时不再用 hidebug 覆盖：
    // 否则上面解析出的 SwapTotal/SwapFree 会被清零，交换分区永远显示 0
    if (!ok) {
      return;
    }
    if (!this.memAsyncInFlight && Date.now() >= this.nextMemAt) {
      this.nextMemAt = Date.now() + 5000;
      this.memAsyncInFlight = true;
      hidebug.getAppNativeMemInfoAsync().then((info) => {
        // 服务可能在 hidebug 异步返回前就停止：此时不能再把内存值写回状态，
        // 否则停止后 1 秒内又会被填上旧数据（刚清掉的内核内存看起来还「活着」）。
        if (this.disposed || (!this.running && !this.vpnOn)) {
          this.memAsyncInFlight = false;
          return;
        }
        this.appPssMB = Math.round(Number(info.pss) / 1024);
        this.appRssMB = Math.round(Number(info.rss) / 1024);
        if (!this.vpnOn && this.running) {
          // 仅本机代理模式内核与界面同进程，才把界面内存当作内核进程内存；
          // VPN 模式内核在扩展进程，内核 RSS/PSS 来自 traffic.json，不能覆盖。
          this.memMB = this.appRssMB;
          this.kernelPssMB = this.appPssMB;
        }
        this.memAsyncInFlight = false;
      }).catch(() => {
        this.memAsyncInFlight = false;
      });
    }
    this.memUpdatedAt = this.hms();
  }

  private gbText(mb: number): string {
    if (mb <= 0) {
      return '—';
    }
    return (mb / 1024).toFixed(1) + ' GB';
  }

  private memPercent(): number {
    if (this.sysTotalMB <= 0) {
      return 0;
    }
    return Math.round(this.sysUsedMB * 100 / this.sysTotalMB);
  }

  private sysSummary(): string {
    if (this.sysTotalMB <= 0) {
      return '';
    }
    return '系统 ' + this.memPercent() + '% · ' + this.gbText(this.sysUsedMB) + ' / ' + this.gbText(this.sysTotalMB);
  }

  private badgeText(n: number): string {
    return n > 99 ? '99+' : n + '';
  }

  private goroutineText(): string {
    return this.goroutines < 0 ? '—' : this.goroutines + '';
  }

  /** 启动服务 = 自动开启系统代理（VPN）；VPN 不可用时退回本机代理 */
  private startKernel(): void {
    if (this.starting || this.running || this.vpnOn) {
      return;
    }
    this.resetIface();
    if (this.localProxyOnly) { this.startLocalKernel(); return; }
    // 用户手动点「启动」是明确意图：清掉上一轮自动重连的计数 / 持久化预算。
    // 否则「ui gave up restart」之后手动再开，掉一次线就会被立刻再次放弃（无法自愈）。
    this.vpnRestartCount = 0;
    this.vpnRestartAt = 0;
    clearAllRestartBudget(this.filesRoot());
    // 必须走 auto=false 的「用户手动启动」路径：若传 true 会跳过手动分支的
    // 冷却/重连计数/resumePending 清理，冷却态下手动启动的新会话掉线会被旧冷却吞掉。
    // startVpn 自己会置 starting/statusText，这里不能再提前置 starting（会被手动守卫拦下）。
    this.startVpn(false);
  }

  private async startLocalKernel(): Promise<void> {
    if (this.disposed || this.starting) {
      return;
    }
    this.starting = true;
    // 先清掉可能残留的旧运行标记，只有内核真正进入 running 才重新置为活跃
    writeLocalProxyActive(this.filesRoot(), false);
    // 与 VPN 启动共用同一套启动前修复：旧订阅派生配置里的非法组默认出站
    // 不修的话本机代理会直接启动失败，而“立即更新”也不会重渲染已有配置。
    this.repairLegacySubscriptionConfigs();
    const session: number = ++this.kernelSession;
    this.statusText = '启动中…';
    this.serviceMsg = '正在启动本机代理…';
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const kernelPath: string = this.ctxDir();
      const cfg: string = proxyOnlyConfig(prepareKernelConfig(kernelPath, ctx.resourceManager, this.activeConfig));
      this.localProxyPort = localProxyPort(cfg);
      this.clearLog();
      trimKernelLogs(kernelPath);
      trimCacheFile(kernelPath + '/cache.db', 8 * 1024 * 1024);
      this.kb().sbSetLogDir(kernelPath);
      this.kb().sbCaptureNet();
      const ret: string = this.kb().sbStart(cfg);
      if (session !== this.kernelSession || this.disposed) {
        // sbStart 是异步启动；await 前的停止请求可能已落空。补收本次实际启动的实例。
        this.kb().sbStop();
        return;
      }
      if (ret !== '' && ret !== 'ok') {
        this.starting = false;
        this.statusText = '启动失败';
        writeLocalProxyActive(this.filesRoot(), false);
        toast('启动失败：' + ret);
        return;
      }
      for (let i = 0; i < 60; i++) {
        await this.sleep(500);
        // 等待期间用户点了停止、或页面已销毁：立即退出，不要把这个内核再标成“已启动”
        if (session !== this.kernelSession || this.disposed) {
          this.kb().sbStop();
          return;
        }
        const st: number = this.kb().sbState();
        if (st === 2) {
          this.modeSeq++;
          this.running = true;
          this.starting = false;
          this.statusText = '已启动';
          this.serviceMsg = '本机代理运行中，不接管系统流量';
          this.apiBase = 'http://' + vpnClashController(cfg);
          this.api.setBase(this.apiBase);
          this.api.setSecret(readClashSecret(this.ctxDir()));
          // 本机内核在 UI 进程内运行：写入带当前 pid 的活跃标记，EntryAbility 据此在后台申请
          // dataTransfer 长时任务，避免切到其它 App 后被冻结/回收导致本地代理断开。
          writeLocalProxyActive(this.filesRoot(), true);
          this.rememberKernelVersion();
          this.loadGroups();
          return;
        }
        if (st === 3) {
          this.starting = false;
          this.statusText = '启动失败';
          this.serviceMsg = this.kb().sbLastError();
          writeLocalProxyActive(this.filesRoot(), false);
          toast('启动失败：' + this.serviceMsg);
          return;
        }
      }
      this.starting = false;
      this.statusText = '启动超时';
      if (session !== this.kernelSession) {
        return;
      }
      // 30 秒还没进 running：收掉可能半启动的内核，避免它在后台跑但没有状态
      try {
        this.kb().sbStop();
      } catch (e2) {
        // ignore
      }
      this.running = false;
      writeLocalProxyActive(this.filesRoot(), false);
    } catch (e) {
      if (session === this.kernelSession) {
        writeLocalProxyActive(this.filesRoot(), false);
      }
      if (session === this.kernelSession && !this.disposed) {
        this.starting = false;
        this.statusText = '启动异常';
        toast('异常：' + (e as Error).message);
      }
    }
  }

  private async stopKernel(): Promise<void> {
    // 作废还在等待的本地启动循环
    this.kernelSession++;
    try {
      // 关键：不能只在 vpnOn 时调 stopVpn。
      // 自动恢复/自动重启的窗口里 starting=true 而 vpnOn 还要等 startVpnExtensionAbility resolve 后才变 true，
      // 用户这时点停止若被忽略，在途的启动仍会落地（「点了停止反而连上」）。
      // 注意用 vpnStarting 而不是通用 starting：本地内核模式（startLocalKernel）也会置 starting，
      // 本地模式不该走 stopVpn（那会调 stopVpnExtensionAbility、写 desired=false、改 serviceMsg）。
      // 另外 handleVpnLost 放弃后 vpnOn=false 但 desired 仍为 true，也必须走 stopVpn 把 desired 置 false。
      if (this.vpnOn || this.vpnStarting || isVpnDesired(this.filesRoot())) {
        this.stopVpn();
      }
      if (this.localProxyOnly || isLocalProxyActive(this.filesRoot())) {
        const localApi: KernelApi | null = cachedUiKernelApi(this.activeKernel);
        if (localApi !== null) {
          localApi.sbStop();
        }
      }
    } catch (e) {
      toast('停止失败：' + (e as Error).message);
    } finally {
      // 不管 sbStop 是否报错，本地状态都要复位，否则界面会停在“已启动”
      this.running = false;
      writeLocalProxyActive(this.filesRoot(), false);
      this.starting = false;
      this.statusText = '未启动';
      this.serviceMsg = '服务已停止';
      this.resetIface();
      // 停服务后保留最后一次日志，方便回看失败原因
      this.upSpeed = 0;
      this.downSpeed = 0;
      this.upHistory = [];
      this.downHistory = [];
      this.inboundCount = 0;
      this.outboundCount = 0;
      this.memMB = 0;
      this.kernelPssMB = 0;
      this.appPssMB = 0;
      this.appRssMB = 0;
      this.heapMB = 0;
      this.goroutines = 0;
      // 内核已停：这是「停止后裁剪一次」的时机（运行中不裁，见 trimRuntimeLog 注释）
      this.trimLogsAfterStop();
    }
  }

  /**
   * 停止内核后裁一次日志。
   * 把真实的运行状态传下去：sbStop 之后内核若还没退干净，裁剪会被跳过，
   * 不会再去 rename 一个 O_APPEND fd 正指向的文件，也就不会让日志断档。
   */
  private trimLogsAfterStop(): void {
    try {
      const cached: KernelApi | null = cachedUiKernelApi(this.activeKernel);
      const stillRunning: boolean = cached !== null && cached.sbIsRunning() === 1;
      const dirs: string[] = this.kernelDirs();
      for (let i = 0; i < dirs.length; i++) {
        if (dirs[i].length === 0) {
          continue;
        }
        trimRuntimeLog(dirs[i] + '/kernel.log', 4 * 1024 * 1024, 512 * 1024, stillRunning);
        trimRuntimeLog(dirs[i] + '/go-stderr.log', 1024 * 1024, 128 * 1024, stillRunning);
        trimRuntimeLog(dirs[i] + '/vpn-test.log', 1024 * 1024, 256 * 1024, stillRunning);
        trimRuntimeLog(dirs[i] + '/vpn-test.log.1', 1024 * 1024, 256 * 1024, stillRunning);
      }
    } catch (e) {
      // 裁剪失败不影响停止流程
    }
  }

  private clearLog(): void {
    this.allLogLines = [];
    this.logLines = [];
    this.logOriginals = [];
    this.logTotal = 0;
    this.logAllLevelCount = 0;
    this.logErrorCount = 0;
    this.logWarnCount = 0;
    this.lastLogRaw = '';
    // 文件已被截断/删除：水位复位，否则内核重新写回同样长度时会被判成「没变化」
    this.lastLogSize = -1;
    this.logText = '服务未启动';
    this.logUpdatedAt = '';
    this.logDetail = '';
    this.logPaused = false;
    this.logFollow = true;
    try {
      this.logSource.setItems([]);
    } catch (e) {
      // 日志控制器尚未挂载
    }
  }

  /**
   * VPN 模式下的「文件下单」：主进程写 action-req.json，等扩展执行后回写 action-res.json。
   * 内核在扩展进程里，主进程直连 127.0.0.1:9090 必然失败，选组/切节点/切模式都得走这里。
   * 返回是否成功（最多等 6 秒）。
   */
  private async sendVpnAction(kind: string, group: string, target: string, mode: string): Promise<boolean> {
    // 单槽 action-req.json 不能并发覆盖：用 Promise 门串行，后单在上一单 resolve/reject 后
    // 才写盘。门只表示轮到谁，不吞掉 Once 的返回值；finally 必定放行下一单。
    const previous: Promise<void> = this.vpnActionChain;
    let release: () => void = () => {};
    this.vpnActionChain = new Promise<void>((resolve: () => void) => { release = resolve; });
    await previous;
    try {
      return await this.sendVpnActionOnce(kind, group, target, mode);
    } finally {
      release();
    }
  }

  private async sendVpnActionOnce(kind: string, group: string, target: string, mode: string): Promise<boolean> {
    const dir: string = this.ctxDir();
    const now: number = Date.now();
    // 严格单调递增（见 nextActionId 注释）：扩展按 id <= actionLastId 去重，
    // 同一毫秒内的第二单会被静默丢弃。
    const id: number = this.nextActionId();
    // ts 用于让扩展识别「已经超时的旧请求」：UI 只等 6 秒，超时后用户看到的仍是旧状态；
    // 若扩展后来才进入 RUNNING 又把这个旧 req 执行了，内核改了而 UI 没改（还会跨会话重放）。
    const payload: string = '{"id":' + id + ',"ts":' + now + ',"kind":' + JSON.stringify(kind) +
      ',"group":' + JSON.stringify(group) + ',"target":' + JSON.stringify(target) +
      ',"mode":' + JSON.stringify(mode) + '}';
    this.lastVpnActionError = '';
    try {
      writeTextAtomic(dir + '/action-req.json', payload);
    } catch (e) {
      return false;
    }
    // 等 12 秒：扩展在 ts 窗口（5s）内拾取请求后，HTTP PUT/PATCH 自身还要最多 3s+3s；
    // 旧 deadline 6s 会在「已拾取、HTTP 还在路上」时先判超时回滚，随后内核却被改掉。
    const deadline: number = Date.now() + 12000;
    while (Date.now() < deadline) {
      await this.sleep(200);
      if (this.disposed) {
        return false;
      }
      let raw: string = '';
      try {
        raw = fs.readTextSync(dir + '/action-res.json');
      } catch (e) {
        continue;
      }
      try {
        const obj: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
        const rid: number = Number((obj['id'] ?? 0).toString());
        if (rid !== id) {
          continue;
        }
        this.lastVpnActionError = (obj['error'] ?? '').toString();
        return (obj['ok'] ?? false).toString() === 'true';
      } catch (e) {
        // 扩展正在写，下一轮再读
        continue;
      }
    }
    return false;
  }

  private async applySelection(group: string, target: string): Promise<void> {
    // 自动测速组（URLTest）不能手动选成员：sing-box 只允许对 Selector 组 PUT，
    // 其余返回 400 "Must be a Selector"；旧实现会走完流程然后报一个看不懂的失败。
    const tp: string = this.groupType(group);
    if (tp.length > 0 && tp.toLowerCase() !== 'selector') {
      toast('「' + group + '」是自动测速组，不能手动选节点');
      return;
    }
    if (this.vpnOn) {
      // VPN 模式：主进程直连 9090 不可达（旧实现等 5 秒后报「切换失败」，节点/策略组根本切不动）
      const ok: boolean = await this.sendVpnAction('select', group, target, '');
      if (ok) {
        toast('已切换 ' + group + ' → ' + target);
      } else {
        toast('切换失败：' + (this.lastVpnActionError.length > 0 ?
          this.lastVpnActionError : 'VPN 扩展未响应'));
      }
      return;
    }
    try {
      await this.api.select(group, target);
      toast('已切换 ' + group + ' → ' + target);
    } catch (e) {
      toast('切换失败：' + (e as Error).message);
    }
  }

  private sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, ms);
    });
  }
}
