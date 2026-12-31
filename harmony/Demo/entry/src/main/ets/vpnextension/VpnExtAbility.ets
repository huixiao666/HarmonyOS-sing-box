import { TailscaleNotifications } from '../common/TailscaleNotifications';
import { VpnExtensionAbility, VpnExtensionContext, vpnExtension } from '@kit.NetworkKit';
import { Want } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { hidebug } from '@kit.PerformanceAnalysisKit';
import { http } from '@kit.NetworkKit';
// 第 33 轮：不再静态 import 两个内核 .so（那样 :vpn 进程启动即同时映射 libentry.so + libkernel_official.so），
// 改为 onCreate 里按当前内核异步动态加载，见 common/KernelModules.ets。
import { loadKernelApi } from '../common/KernelModules';
import { prepareKernelConfig, buildVpnConfigFromActive, vpnActiveConfigUsable, trimKernelLogs, withKernelLog, VPN_ACTIVE_NAME, getActiveKernel, kernelDir, KERNEL_OFFICIAL, KERNEL_REF1ND, KernelApi, fixLegacyPaths, trimRuntimeLog, trimCacheFile, trimLogsByTable, vpnClashApiBase, clashAuthHeader } from '../common/KernelConfig';
import { writeVpnState, writeTextAtomic, isUiBackground, cleanupStaleTempFiles,
  VPN_PHASE_STARTING, VPN_PHASE_RUNNING, VPN_PHASE_FAILED, VPN_PHASE_STOPPED } from '../common/VpnState';
import { consumeRestartBudget, resetRestartBudget, selfHealLog } from '../common/Resilience';
import { finiteDelay, writeAllText } from '../common/AsyncControl';

const LOG_NAME: string = 'vpn-test.log';
const LOG_MAX_BYTES: number = 512 * 1024;

/**
 * 内核「挂死」判定阈值。
 * healthCheck 每 2 秒跑一次，通过 Clash API 的 /connections 是否还能返回 200 判断内核是否真的活着：
 * Go 侧 SBState() 只反映内部状态变量，goroutine 死锁/卡在 tun 读上时它仍然是 running。
 * 连续 3 次（约 6 秒）请求失败/超时才判定挂死 —— 单次失败可能只是内核正在重启路由或机器卡顿。
 */
const KERNEL_PROBE_TIMEOUT_MS: number = 2500;
const KERNEL_PROBE_MAX_FAIL: number = 3;
const KERNEL_PROBE_FORCE_HEAL: number = 10;
const KERNEL_PROBE_STUCK_MS: number = KERNEL_PROBE_TIMEOUT_MS * 4;
/** 自愈后给内核的稳定期：这段时间内不再自愈，避免抖动时连环重启 */
const SELF_HEAL_COOLDOWN_MS: number = 45 * 1000;
/** 原地自愈的上限（10 分钟内），超过就上报 failed 让界面重建整个 VPN 会话 */
const SELF_HEAL_MAX: number = 3;

interface PendingSleep {
  id: number;
  resolve: () => void;
}

export default class VpnExtAbility extends VpnExtensionAbility {
  private tailscaleNotifications: TailscaleNotifications = new TailscaleNotifications();
  private connection: vpnExtension.VpnConnection | null = null;
  private memPssKb: number = 0;
  private memRssKb: number = 0;

  /** 当前内核的数据目录（files/ref1nd 或 files/official） */
  private dirPath: string = '';
  private filesPath: string = '';
  private clashApiBase: string = 'http://127.0.0.1:9090';
  /** 本进程实际使用的内核模块（启动时定死，运行中不允许切内核）。第 33 轮起由 onCreate 异步加载后赋值 */
  private api: KernelApi | null = null;

  /** 内核模块加载完成后的非空访问器（调用点都在 onCreate/onKernelModuleReady 之后才可能执行） */
  private k(): KernelApi {
    return this.api as KernelApi;
  }

  private phase: string = VPN_PHASE_STARTING;
  private since: number = 0;
  private restarts: number = 0;
  private lastError: string = '';

  private destroying: boolean = false;
  private statsStarted: boolean = false;
  private statsInFlight: boolean = false;
  private proxiesInFlight: boolean = false;
  private statsSeq: number = 0;
  private proxySeq: number = 0;
  /** 运行期日志裁剪节拍：每 30 秒看一眼 warp-trace.log（见 trimLogsByTable） */
  private trimSeq: number = 0;
  private lastLogRotateAt: number = 0;
  /** 上一次写入的状态文件内容：没变化就不重复落盘，省 IO 与闪存写入 */
  private lastTrafficText: string = '';
  private lastProxiesText: string = '';
  /** 测速下单：主进程写 delay-req.json，这里按序测完逐个回写 delay-res.json */
  private delayInFlight: boolean = false;
  private delayLastId: number = 0;

  /** 所有周期任务都登记在这里，onDestroy 统一清掉（旧实现直接漏掉了） */
  private timers: number[] = [];
  /** 退避重连用的 setTimeout 句柄：销毁后必须取消，不能在无主进程里继续拉起连接 */
  private retryTimers: number[] = [];
  /** 正在 await 的 sleep 记录：销毁清定时器时必须同时 resolve，避免 Promise 永久 pending 泄漏闭包 */
  private sleeps: PendingSleep[] = [];

  // ---------------- 自愈（内核崩溃/挂死自动原地重启） ----------------
  /** 内核存活探针连续失败次数 */
  private probeFail: number = 0;
  /** 上一次成功探测到内核活着的时间 */
  private lastProbeOkAt: number = 0;
  /** 上一次自愈的时间（冷却用） */
  private lastSelfHealAt: number = 0;
  /** 本扩展进程内自愈次数（单调递增，写进心跳给界面/看门狗看） */
  private selfHeals: number = 0;
  /**
   * 「当前故障窗口内」的自愈次数，用于判断是否已经反复失败。
   * 与 selfHeals 分开：稳定运行 2 分钟后清零，这样早上的几次抖动不会让晚上的真实故障无法自愈；
   * 而 selfHeals 保持单调，界面按增量展示「本次运行累计自愈 N 次」。
   */
  private selfHealsInWindow: number = 0;
  /** 自愈进行中：此时不再接受新的自愈请求 */
  private selfHealing: boolean = false;
  /** 最近一次探测失败原因（写进日志与状态，便于定位） */
  private lastProbeError: string = '';
  /** 本进程的会话号：每次成功启动内核 +1，写进心跳让外部能区分会话 */
  private session: number = 0;
  /** 当前持有的 tun fd：自愈时复用它原地重启内核；-1 表示没有 */
  private tunFd: number = -1;
  /** 内核存活探针是否在途 */
  private probeInFlight: boolean = false;
  private probeSeq: number = 0;
  private probeStartedAt: number = 0;
  /** 上一次统计请求（/connections）成功的时间：它成功即等于内核活着，可复用为存活证据 */
  private lastStatsOkAt: number = 0;
  /** 本轮会话是否已经做过「稳定后清空预算」，避免每秒钟都去写文件 */
  private budgetResetDone: boolean = false;
  /** 自愈级别：0 未自愈 / 1 软自愈（重建连接） / 2 硬自愈（重建整个会话）。防止两级之间反复升级 */
  private healLevel: number = 0;
  /** 自愈代数：每次升级 +1，用来让旧的兜底定时器失效，避免迟到的回调再触发一次自愈 */
  private healSeq: number = 0;
  /**
   * 自愈「本轮 30 秒仍未 running」兜底定时器句柄。
   * 单独记一份是为了在自愈成功/失败时立刻清掉：旧实现只把它塞进 retryTimers 数组，
   * 只有 onDestroy 才统一清，正常跑起来后这个 30 秒定时器仍然挂在队列里，
   * 每自愈一次就多留一个。
   */
  private healGuardTimer: number = -1;
  /** 连接代号：每次 openConnection 递增，用来让旧轮次的异步回调失效 */
  private connGen: number = 0;

  // ---------------- 界面文件下单（VPN 模式下主进程连不上 127.0.0.1:9090） ----------------
  /** select/mode 动作队列：主进程写 action-req.json，扩展执行后回写 action-res.json */
  private actionLastId: number = 0;
  private actionInFlight: boolean = false;
  /** /providers/proxies 拉取（订阅流量/到期）：写入 providers.json 供界面解析 */
  private providersInFlight: boolean = false;
  private lastProvidersText: string = '';
  /** GET /configs：把内核当前 Clash 模式写入 clash-config.json 供界面同步 */
  private configInFlight: boolean = false;
  /** 启动总超时守护（conn.create / protectProcessNet 卡死时收口） */
  private startGuardTimer: number = -1;

  onCreate(want: Want): void {
    this.destroying = false;
    this.phase = VPN_PHASE_STARTING;
    this.since = Date.now();
    this.lastError = '';
    this.restarts = 0;
    this.probeFail = 0;
    this.selfHeals = 0;
    this.selfHealsInWindow = 0;
    this.selfHealing = false;
    this.healLevel = 0;
    this.healSeq = 0;
    this.lastSelfHealAt = 0;
    try {
      const ctx: VpnExtensionContext = this.context;
      this.filesPath = ctx.filesDir;
      this.dirPath = kernelDir(ctx.filesDir, getActiveKernel(ctx.filesDir));
      // 扩展进程也会因异常退出留下原子写临时/备份文件；启动时顺手回收根目录、providers 与当前内核目录
      cleanupStaleTempFiles(ctx.filesDir);
      cleanupStaleTempFiles(this.dirPath);
      this.clashApiBase = vpnClashApiBase(this.dirPath);
      this.log('VpnExtAbility onCreate');
    } catch (e) {
      this.log('init state failed: ' + (e as Error).message);
    }
    try {
      // VpnExtensionContext 没有 abilityInfo；ApplicationInfo.name 就是当前包名（与 Watchdog 一致）
      const info = this.context.applicationInfo;
      if (info !== undefined && info.name !== undefined && info.name.length > 0) {
        this.tailscaleNotifications.setBundleName(info.name);
      }
    } catch (e) {
      // 取不到时保留默认包名
    }
    try {
      this.tailscaleNotifications.start(this.dirPath, true);
    } catch (e) {
      this.log('tailscale notification start failed: ' + (e as Error).message);
    }
    this.writeStateNow();
    this.addTimer(setInterval(() => {
      this.writeStateNow();
    }, 2000));
    this.addTimer(setInterval(() => {
      this.healthCheck();
    }, 2000));
    // 第 33 轮：内核 NAPI 模块懒加载 —— 只 dlopen 当前选中的那一套内核库（不再静态 import 两个 .so）。
    // 加载完成前：writeStateNow 写 kernel=0、healthCheck 因 phase 不是 RUNNING 直接返回；
    // 加载完成（通常几十毫秒）后走 onKernelModuleReady 做原 onCreate 后半段的清旧内核 / 抓网卡 / 建连接。
    const official: boolean = this.isOfficial();
    // 启动总超时必须从 onCreate 就生效：loadKernelApi 的 Promise 若一直不 settle，
    // phase 会永久停在 starting 且心跳每 2 秒刷新，看门狗只看「心跳新鲜 + starting」会误判存活。
    this.armStartGuard('启动超时（内核模块加载无响应）');
    loadKernelApi(official ? KERNEL_OFFICIAL : KERNEL_REF1ND).then((api: KernelApi) => {
      if (this.destroying || this.phase === VPN_PHASE_FAILED) {
        return;
      }
      this.api = api;
      this.log('kernel module loaded lazily (official=' + official + ')');
      // 写版本缓存供 UI 设置摘要读取：UI 因此无需为了显示版本号而在 UI 进程 dlopen 内核库
      this.rememberKernelVersion();
      this.onKernelModuleReady();
    }).catch((e: Object) => {
      this.log('kernel module load failed: ' + JSON.stringify(e));
      this.fail('内核模块加载失败：' + JSON.stringify(e));
    });
  }

  /** 写当前内核版本缓存（仅用于 UI 展示，失败不影响 VPN） */
  private rememberKernelVersion(): void {
    try {
      const v: string = this.k().sbVersion();
      if (v.length > 0 && v !== 'unknown') {
        writeTextAtomic(this.dirPath + '/kernel-version.json', JSON.stringify({ version: v, ts: Date.now() }));
      }
    } catch (e) {
      // ignore
    }
  }

  /** 第 33 轮：当前内核模块加载完成后的启动流程（原 onCreate 后半段：清理旧内核 → 抓物理网卡 → 建 VPN 连接） */
  private onKernelModuleReady(): void {
    if (this.destroying) {
      return;
    }
    try {
      // 上一次扩展实例可能留了一个还在跑的 Go 内核（同一进程内 ability 重建），
      // 它持有的 tun fd 已经废了，不清掉会让新会话「显示已连接但没有流量」。
      if (this.k().sbIsRunning() === 1) {
        this.log('stale kernel in process, stopping');
        this.k().sbStop();
      }
    } catch (e) {
      this.log('stale kernel check failed: ' + (e as Error).message);
    }
    try {
      const rc: number = this.k().sbCaptureNet();
      this.log('capture default net rc=' + rc);
      // 优先抓「非 VPN 接口」的物理网络
      this.log('physical net: ' + this.k().sbRecaptureNet());
    } catch (e) {
      this.log('capture net failed: ' + (e as Error).message);
    }
    this.openConnectionAfterStaleStop(0);
  }

  /**
   * onCreate 发现旧内核时 sbStop 是异步的，不代表已经退出；
   * 立刻 sbStart 会和旧实例抢 9090 / tun fd（bind: address already in use）。
   * 这里按 100ms 轮询等它真正退出（上限 1s），再建新连接。
   */
  private openConnectionAfterStaleStop(attempt: number): void {
    let running: number = 0;
    try {
      running = this.k().sbIsRunning();
    } catch (e) {
      running = 0;
    }
    if (running === 1 && attempt < 10) {
      this.scheduleRetry(100, () => {
        if (this.destroying) {
          return;
        }
        this.openConnectionAfterStaleStop(attempt + 1);
      });
      return;
    }
    this.openConnection(0);
  }

  onDestroy(): void {
    try {
      this.tailscaleNotifications.stop(true);
    } catch (e) {
      this.log('tailscale notification stop failed: ' + (e as Error).message);
    }
    this.destroying = true;
    this.log('VpnExtAbility onDestroy');
    this.clearTimers();
    if (this.startGuardTimer >= 0) {
      clearTimeout(this.startGuardTimer);
      this.startGuardTimer = -1;
    }
    this.selfHealing = false;
    this.probeInFlight = false;
    this.phase = VPN_PHASE_STOPPED;
    // 第 33 轮：内核模块是懒加载的，onDestroy 可能发生在加载完成前（this.api 仍为 null）→ 跳过内核操作
    if (this.api !== null) {
      try {
        // 先停内核（它会关闭 tun 相关资源），再销毁 VPN 连接
        this.k().sbStop();
      } catch (e) {
        this.log('sbStop on destroy failed: ' + (e as Error).message);
      }
      // 停止后补一次裁剪：运行中不裁，退出时把这次会话攒下的日志压回 512 KB。
      // 用 sbIsRunning() 取真实状态，内核若还没退干净就跳过，不去动它正持有的 inode。
      try {
        this.trimRuntimeLogs(this.k().sbIsRunning() === 1);
      } catch (e2) {
        this.log('trim logs on destroy failed: ' + (e2 as Error).message);
      }
    }
    this.writeStateNow();
    const conn: vpnExtension.VpnConnection | null = this.connection;
    this.connection = null;
    this.tunFd = -1;
    if (conn !== null) {
      conn.destroy().then(() => {
        this.log('vpn destroyed');
      }).catch((e: Object) => {
        this.log('destroy failed: ' + JSON.stringify(e));
      });
    }
  }

  /** 启动总超时守护（模块加载阶段与建连阶段共用；新一轮启动会覆盖上一轮计时） */
  private armStartGuard(message: string): void {
    if (this.startGuardTimer >= 0) {
      clearTimeout(this.startGuardTimer);
      this.startGuardTimer = -1;
    }
    this.startGuardTimer = setTimeout(() => {
      this.startGuardTimer = -1;
      if (this.destroying || this.phase === VPN_PHASE_RUNNING || this.phase === VPN_PHASE_FAILED) {
        return;
      }
      this.log('start guard timeout: still ' + this.phase + ' after 40s');
      this.fail(message);
    }, 40000);
  }

  private openConnection(attempt: number): void {
    if (this.destroying) {
      return;
    }
    // 连接代号：每次 openConnection 递增。自愈升级轮次/失败重试后，
    // 旧轮次还在飞的 then/catch/poll 回调凭它判断「自己已过期」直接退出，
    // 避免旧回调回头调 fail() 或 onKernelRunning() 干扰新轮次。
    this.connGen++;
    const gen: number = this.connGen;
    // 启动总超时：conn.create / protectProcessNet 若一直不 settle，旧实现会永久停在 STARTING
    // （healthCheck 在非 RUNNING 直接 return、看门狗又把 starting 当活着 → 没有任何人收口）。
    // 40 秒还没进入 RUNNING 就走 fail()，界面/看门狗按失败处理。
    this.armStartGuard('启动超时（系统 VPN 接口无响应）');
    // 防御：若还残留旧连接（正常路径都先 drop 过），先销毁再 create，
    // 否则系统会以 2203002（VPN exist already）拒绝新连接。
    if (this.connection !== null) {
      this.dropConnection(this.connection);
    }
    try {
      const ctx: VpnExtensionContext = this.context;
      const conn: vpnExtension.VpnConnection = vpnExtension.createVpnConnection(ctx);
      this.connection = conn;
      this.log('connection created, calling create() (attempt ' + attempt + ')');

      const config: vpnExtension.VpnConfig = {
        addresses: [{
          address: { address: '30.0.0.1', family: 1 },
          prefixLength: 24
        }],
        routes: [{
          interface: 'vpn-tun',
          destination: { address: { address: '0.0.0.0', family: 1 }, prefixLength: 0 },
          gateway: { address: '0.0.0.0', family: 1 },
          hasGateway: false,
          isDefaultRoute: true
        }],
        dnsAddresses: ['1.1.1.1', '8.8.8.8'],
        // MASQUE 隧道 MTU 是 1200，tun 高于它会分片丢包（表现为每请求 3 秒）
        mtu: 1200,
        isBlocking: false
      };

      conn.create(config).then(async (fd: number) => {
        if (this.destroying || gen !== this.connGen || conn !== this.connection) {
          // 会话已被新的连接替换或正在销毁：把这条多余的连接收掉，避免泄漏
          this.dropConnection(conn);
          return;
        }
        this.log('vpn created, fd=' + fd);
        // 记下 fd：内核自愈时要复用同一个 tun 通道原地重启
        this.tunFd = fd;
        // 关键：先让本进程（内核）的出站流量绕过 VPN，否则会回环导致全断网。
        // 必须等 protectProcessNet 完成再启动内核：内核一起来就会做出站连接（订阅下载/节点测速），
        // 抢在保护生效前建立的 socket 会再次进入 tun，形成「节点IP → direct → 又变 inbound」的自环。
        const protectedOk: boolean = await this.protectProcess(conn);
        if (this.destroying || gen !== this.connGen || conn !== this.connection) {
          return;
        }
        if (!protectedOk) {
          // 没保护住就启动内核 = 自环 + 协程暴涨，宁可不启动让界面重建会话
          this.fail('进程流量保护失败（protectProcessNet）');
          return;
        }
        // fresh 只在「本轮首次启动」为 true：失败重试不能再把刚写下的失败日志
        // 搬成 kernel.prev.log 并裁掉（否则排障时看不到第一次失败现场）；
        // 自愈重建也传 false —— 要看的就是崩溃前那份 kernel.log。
        this.startKernelWithTun(fd, attempt, attempt === 0 && !this.selfHealing);
      }).catch((e: Object) => {
        this.log('create failed: ' + JSON.stringify(e));
        // 失败的连接对象先销毁，再退避重建，否则每次重试都会漏一个 VpnConnection
        this.dropConnection(conn);
        if (this.destroying || gen !== this.connGen) {
          // 过期的失败回调：新轮次已经在跑，不要在这里再重试/上报
          return;
        }
        if (attempt < 2) {
          // 开机/切换网络瞬间系统 VPN 服务可能还没准备好，退避后重建
          this.scheduleRetry(1200 * (attempt + 1), () => {
            if (this.destroying || gen !== this.connGen) {
              // 期间已经升级到新轮次：这次重试作废，别去覆盖新连接
              return;
            }
            this.openConnection(attempt + 1);
          });
        } else {
          this.fail('系统 VPN 接口创建失败：' + JSON.stringify(e));
        }
      });
    } catch (e) {
      this.log('onCreate exception: ' + (e as Error).message);
      this.dropConnection(this.connection);
      if (attempt < 2) {
        this.scheduleRetry(1200 * (attempt + 1), () => {
          if (this.destroying || gen !== this.connGen) {
            return;
          }
          this.openConnection(attempt + 1);
        });
      } else {
        this.fail('系统 VPN 接口创建异常：' + (e as Error).message);
      }
    }
  }

  /** 销毁一条不再使用的 VPN 连接（幂等，异常只记日志） */
  private dropConnection(conn: vpnExtension.VpnConnection | null): void {
    if (conn === null) {
      return;
    }
    if (this.connection === conn) {
      this.connection = null;
      // 连接没了，fd 也随之失效：自愈不能再复用
      this.tunFd = -1;
    }
    try {
      conn.destroy().then(() => {
        this.log('stale vpn connection destroyed');
      }).catch((e: Object) => {
        this.log('destroy stale connection failed: ' + JSON.stringify(e));
      });
    } catch (e) {
      this.log('destroy stale connection exception: ' + (e as Error).message);
    }
  }

  /** 保护本进程出站流量，失败会形成 tun 自环，必须多重试几次 */
  private async protectProcess(conn: vpnExtension.VpnConnection): Promise<boolean> {
    for (let i = 0; i < 5; i++) {
      if (this.destroying) {
        return false;
      }
      try {
        await conn.protectProcessNet();
        this.log('protectProcessNet ok');
        return true;
      } catch (e) {
        this.log('protectProcessNet failed (' + (i + 1) + '/5): ' + JSON.stringify(e as Object));
        await this.sleep(300);
      }
    }
    return false;
  }

  private startKernelWithTun(fd: number, attempt: number = 0, fresh: boolean = true): void {
    if (this.destroying) {
      return;
    }
    this.log('enter startKernelWithTun, fd=' + fd + ', fresh=' + fresh);
    try {
      const ctx: VpnExtensionContext = this.context;
      this.filesPath = ctx.filesDir;
      this.tunFd = fd;
      fixLegacyPaths(this.dirPath);
      prepareKernelConfig(this.dirPath, ctx.resourceManager);
      // bbolt 的 cache.db 不会自己缩容：太大就在启动前删掉重建（fakeip 会重新解析，代价很小）
      trimCacheFile(this.dirPath + '/cache.db', 8 * 1024 * 1024);
      // 优先用界面按「当前配置」派生的 vpn-active.json（切配置/订阅都能生效）。
      // 没有时绝不能再裸用随包 vpn-config.json：那份文件没有 clash_api.secret、没有
      // local DNS→UDP 改写、没有 cache_file/规则路径规范化，会让控制 API 无鉴权地监听在
      // loopback，且 type=local DNS 在 VPN 下查询回环超时。
      // 这里调用与 UI 相同的 buildVpnConfigFromActive，用随包 config.json + vpn-config.json
      // 生成并落盘一份完整规范化的 vpn-active.json 再启动。
      const activePath: string = this.dirPath + '/' + VPN_ACTIVE_NAME;
      let configText: string = '';
      try {
        if (fs.accessSync(activePath)) {
          configText = fs.readTextSync(activePath);
        }
      } catch (e) {
        configText = '';
      }
      if (configText.length > 0 && !vpnActiveConfigUsable(configText, this.dirPath)) {
        // 旧版本/半截/未规范化的 vpn-active.json（缺 secret、local DNS、无 tun 等）
        // 绝不能直接交给内核：否则控制 API 可能无鉴权、DNS 回环、启动失败后还反复重试同一坏文件。
        this.log('vpn-active.json invalid or not normalized, rebuild normalized fallback');
        configText = '';
      }
      let path: string = activePath;
      if (configText.length === 0) {
        configText = buildVpnConfigFromActive(this.dirPath, ctx.resourceManager, '__vpn_fallback_no_active_config__');
        path = this.dirPath + '/' + VPN_ACTIVE_NAME;
        this.log('kernel config: generated normalized fallback vpn-active.json');
      }
      // active 配置可能刚从旧端口重建为 9090/ephemeral，onCreate 里的缓存已过期。
      // 在 sbStart 前按最终落盘的 active 配置刷新，所有探针/统计/动作请求才会打对端口。
      this.clashApiBase = vpnClashApiBase(this.dirPath);
      this.log('kernel config: ' + path);
      configText = configText.split('"file_descriptor": 0').join('"file_descriptor": ' + fd);
      configText = configText.split('"file_descriptor":0').join('"file_descriptor":' + fd);
      configText = withKernelLog(configText, this.dirPath);
      // 只有「本轮第一次启动」才备份并裁掉上一份日志；
      // 失败重试时若继续 trim，会把真正要看的那份失败日志搬成 kernel.prev.log 再裁成 256 KB
      if (fresh) {
        trimKernelLogs(this.dirPath);
      }
      this.log('starting kernel with tun fd ' + fd);
      this.k().sbSetLogDir(this.dirPath);
      this.log('probe tun: ' + this.k().sbProbeTun(fd));
      const result: string = this.k().sbStart(configText);
      this.log('sbStart => ' + (result === '' || result === 'ok' ? 'ok' : result));
      // 原生 SbStart 成功时返回 "ok"（napi_init.cpp: err.empty() ? "ok" : err），
      // 只有空串/"ok" 之外的返回值才是同步错误。只判空串会把成功当失败，
      // 与 Index.startKernel 的 ret !== '' && ret !== 'ok' 保持一致。
      if (result !== '' && result !== 'ok') {
        // sbStart 同步返回错误，说明内核根本没起来（配置非法/端口占用等）。
        // 旧实现只记日志就继续等 20 秒，真实原因会被「内核启动超时」盖掉。
        try {
          this.k().sbStop();
        } catch (e2) {
          this.log('sbStop after sbStart error failed: ' + (e2 as Error).message);
        }
        this.fail('内核启动失败：' + result);
        return;
      }
      this.phase = VPN_PHASE_STARTING;
      this.since = Date.now();
      this.writeStateNow();
      this.pollKernelState(fd, attempt);
    } catch (e) {
      this.fail('启动内核异常：' + (e as Error).message);
    }
  }

  /**
   * 等内核进入 running。
   * 启动失败（配置写错、端口占用等）时用同一个 tun fd 再试两次：
   * sing-box 在 Start() 失败路径上还没接管 fd，重试是安全的；
   * 两次都失败才上报 failed，由界面收掉 VPN，避免留下一个「连着但不通」的空壳。
   *
   * 自愈路径（selfHealing=true）下，这里的失败会走到 fail()，
   * 而 fail() 会先把第 1 级升级成第 2 级（重建整个会话），只有第 2 级也失败才真正上报。
   */
  private async pollKernelState(fd: number, attempt: number): Promise<void> {
    // 记下当前连接代号：期间若发生了新的 openConnection（自愈升级/重试），本轮循环就该作废
    const gen: number = this.connGen;
    for (let i = 0; i < 20; i++) {
      await this.sleep(1000);
      if (this.destroying || gen !== this.connGen) {
        return;
      }
      const st: number = this.k().sbState();
      if (st === 2) {
        this.onKernelRunning();
        return;
      }
      if (st === 3) {
        const err: string = this.k().sbLastError();
        this.log('kernel start failed (attempt ' + attempt + '): ' + err);
        if (attempt < 2) {
          this.k().sbStop();
          // 失败后 sing-box 可能已 close 掉 tun fd，fd 号会被日志/原子写复用；
          // 复用同一个 fd 再启动会读错对象。销毁连接、重建拿新 fd，并把 attempt 传下去。
          this.dropConnection(this.connection);
          this.scheduleRetry(1500 + attempt * 1500, () => {
            if (this.destroying || gen !== this.connGen) {
              // 期间已升级到新轮次（healRebuild 重建了连接）：旧重试作废
              return;
            }
            this.openConnection(attempt + 1);
          });
        } else {
          this.fail('内核启动失败：' + err);
        }
        return;
      }
    }
    // 20 秒都没进 running：可能只是卡在初始化，也可能马上就好；统一收掉，避免留下“偷偷在跑”的内核
    try {
      this.k().sbStop();
    } catch (e) {
      this.log('sbStop on timeout failed: ' + (e as Error).message);
    }
    this.fail('内核启动超时');
  }

  private onKernelRunning(): void {
    // 起来了：撤掉启动总超时守护
    if (this.startGuardTimer >= 0) {
      clearTimeout(this.startGuardTimer);
      this.startGuardTimer = -1;
    }
    // 自愈成功了：本轮 30 秒兜底定时器立刻作废，否则它会在 30 秒后白醒一次
    this.clearHealGuard();
    // 新会话第一轮必须重写状态文件（旧值可能是上个会话留下的）
    this.lastTrafficText = '';
    this.lastProxiesText = '';
    this.lastProvidersText = '';
    this.phase = VPN_PHASE_RUNNING;
    this.since = Date.now();
    this.restarts = 0;
    this.lastError = '';
    this.session++;
    // 自愈/重建后重置探针：新内核需要一点时间把 Clash API 拉起来
    this.probeSeq++;
    this.probeInFlight = false;
    this.probeFail = 0;
    this.lastProbeOkAt = Date.now();
    this.lastStatsOkAt = 0;
    this.lastProbeError = '';
    this.selfHealing = false;
    this.healLevel = 0;
    this.healSeq++;
    this.budgetResetDone = false;
    this.writeStateNow();
    this.log('kernel state: running (session=' + this.session + ')');
    this.startStatistics();
    // 内核刚起来就拉一次 /providers/proxies，别让订阅用量等满一个 20 秒周期
    this.providersTick();
    this.clashConfigTick();
  }

  /** 启动失败：写心跳让界面立刻感知并收掉 VPN，不要再空转 */
  private fail(msg: string): void {
    if (this.destroying) {
      return;
    }
    // 自愈途中第 1 轮失败 → 先升级到第 2 轮（重建整个 VPN 会话），不要直接放弃。
    // 第 2 轮也失败时 healLevel 已是 2，不会再次进入这里，因此不会形成升级循环。
    if (this.selfHealing && this.healLevel < 2) {
      this.escalateHeal(msg);
      return;
    }
    // 走到这里时 VPN 接口通常已经建好、系统默认路由已指向 tun。
    // 只写 failed 不销毁连接的话，界面进程一旦被系统回收，设备会把全部流量
    // 灌进没人读的死 tun（表现为整机断网），tun fd 也要泄漏到下次 onDestroy。
    // 第 33 轮：内核模块加载失败时 this.api 仍为 null，不能调 sbStop（跳过，只上报 failed）。
    if (this.api !== null) {
      try {
        this.k().sbStop();
      } catch (e) {
        this.log('sbStop in fail failed: ' + (e as Error).message);
      }
    }
    this.dropConnection(this.connection);
    this.tunFd = -1;
    this.probeSeq++;
    this.probeInFlight = false;
    this.probeFail = 0;
    this.selfHealing = false;
    this.healLevel = 0;
    this.clearHealGuard();
    this.healSeq++;
    // 让旧轮次还在飞的异步回调（create/protect/poll）失效：fail 之后它们不应再改状态
    this.connGen++;
    this.phase = VPN_PHASE_FAILED;
    this.lastError = msg;
    this.restarts++;
    // since 表示「当前 phase 的起始时刻」：进入 failed 时更新。
    // 否则 failed 期间心跳每 2 秒还在写（ts 永远是新的），
    // 看门狗/界面就没法用 ts 判断「这个 failed 已经持续了多久」。
    this.since = Date.now();
    this.writeStateNow();
    this.log('FAILED: ' + msg);
    this.appendSelfHealLog('failed: ' + msg);
  }

  /**
   * 运行期健康检查（每 2 秒一次）。
   *
   * 旧实现只看 sbState()：Go 侧 state 变量在内核 goroutine 死锁、卡在 tun 读、
   * 或路由表被系统清掉时仍然是 stateRunning，于是「界面显示已连接、实际全断网」永远不会自愈。
   *
   * 现在做两级判定：
   *   1. sbState() != running → 内核已经明确退出/失败，立刻处理；
   *   2. sbState() == running 但 Clash API 连续 3 次（约 6 秒）拿不到 200 → 判定挂死。
   * 两种都走 selfHeal()：先软自愈（重建连接拿新 tun fd 并重启内核），失败再硬自愈（重建会话），
   * 都失败才上报 failed，由界面/看门狗接手。
   */
  private healthCheck(): void {
    if (this.destroying || this.selfHealing) {
      return;
    }
    if (this.phase !== VPN_PHASE_RUNNING) {
      return;
    }
    try {
      const st: number = this.k().sbState();
      if (st !== 2) {
        this.log('kernel lost while running, state=' + st);
        // 复用 fail() 的语义，但先尝试自愈：fd 失效时 selfHeal 会退回 fail()
        this.selfHeal('内核意外停止 (state=' + st + ')', true);
        return;
      }
    } catch (e) {
      // 忽略
    }
    this.probeKernelAlive();
  }

  /**
   * 探针：直接打 Clash API 的 /connections。
   * 这是内核真正在工作的证据 —— 能返回 200 说明 Go 调度器、路由、API 服务都活着。
   *
   * 注意：statsTick() 每秒也在打同一个接口，它成功就等于内核活着。
   * 所以这里先看 lastStatsOkAt，最近 5 秒内统计成功过就跳过，避免重复发请求白耗电。
   */
  private probeKernelAlive(): void {
    if (Date.now() - this.lastStatsOkAt < 5000) {
      // 统计轮询刚刚证明内核活着，不需要额外探针
      this.probeFail = 0;
      return;
    }
    // 上一个探针还没回来就跳过这一轮，避免请求堆积
    if (this.probeInFlight) {
      if (Date.now() - this.probeStartedAt <= KERNEL_PROBE_STUCK_MS) {
        return;
      }
      this.log('kernel probe stuck, treat as failed');
      this.probeSeq++;
      this.probeInFlight = false;
      this.onProbeFail('probe stuck');
      return;
    }
    this.probeInFlight = true;
    this.probeSeq++;
    const seq: number = this.probeSeq;
    this.probeStartedAt = Date.now();
    let client: http.HttpRequest | null = null;
    try {
      client = http.createHttp();
      const req: http.HttpRequest = client;
      req.request(this.clashApiBase + '/connections', {
        method: http.RequestMethod.GET,
        connectTimeout: KERNEL_PROBE_TIMEOUT_MS,
        readTimeout: KERNEL_PROBE_TIMEOUT_MS,
        header: clashAuthHeader(this.dirPath),
        expectDataType: http.HttpDataType.STRING
      }).then((resp) => {
        req.destroy();
        if (seq !== this.probeSeq) {
          return;
        }
        this.probeInFlight = false;
        if (this.destroying || this.phase !== VPN_PHASE_RUNNING) {
          return;
        }
        if (resp.responseCode === 200) {
          this.probeFail = 0;
          this.lastProbeOkAt = Date.now();
          return;
        }
        this.onProbeFail('HTTP ' + resp.responseCode);
      }).catch((e: Object) => {
        req.destroy();
        if (seq !== this.probeSeq) {
          return;
        }
        this.probeInFlight = false;
        if (this.destroying || this.phase !== VPN_PHASE_RUNNING) {
          return;
        }
        this.onProbeFail(JSON.stringify(e));
      });
    } catch (e) {
      this.probeInFlight = false;
      try {
        if (client !== null) {
          client.destroy();
        }
      } catch (e2) {
        // ignore
      }
      this.onProbeFail((e as Error).message);
    }
  }

  private onProbeFail(reason: string): void {
    this.lastProbeError = reason;
    this.probeFail++;
    // 刚启动/刚自愈的前 20 秒不判死：内核可能还在初始化路由与 API
    const warmup: boolean = this.lastProbeOkAt === 0 || Date.now() - this.lastProbeOkAt < 20000;
    if (this.probeFail < KERNEL_PROBE_MAX_FAIL) {
      this.log('kernel probe failed (' + this.probeFail + '/' + KERNEL_PROBE_MAX_FAIL + '): ' + reason);
      return;
    }
    if (warmup && this.probeFail < KERNEL_PROBE_MAX_FAIL * 3) {
      // 冷启动阶段放宽到 9 次（约 18 秒）
      this.log('kernel probe failed during warmup (' + this.probeFail + '): ' + reason);
      return;
    }
    this.log('kernel unresponsive, probe failed ' + this.probeFail + ' times: ' + reason);
    this.selfHeal('内核无响应（Clash API 连续失败：' + reason + '）',
      this.probeFail >= KERNEL_PROBE_FORCE_HEAL);
  }

  /**
   * 自愈：内核崩溃/挂死后把它拉回来。
   *
   * 【关键约束】sing-tun 在 `NativeTun.Close()` 里会 `common.Close(t.tunFile)`，
   * 而 `Box.Close()`（即 sbStop）一定会走到这里 —— 也就是说 **sbStop() 之后 tun fd 已被关闭**，
   * fd 号会被后续的 open/日志/原子写复用，绝不可能拿它重新 sbStart。
   * （早期实现曾尝试「复用同一个 fd 原地重启」，实测必然失败：sbProbeTun 的
   *   `F_GETFL=-1 errno=9` 恰好证明 fd 已失效，而它输出的 `fd=N` 前缀会让粗糙判断误判为可用。）
   *
   * 又因为 `VpnConnection.create()` 在旧连接未 destroy 时会返回 2203002（exist already），
   * 所以唯一的重建方式就是「销毁旧连接 → 重新 create 拿新 fd → 重启内核」。
   * 这里给两轮机会：
   *   第 1 轮 healRebuild(seq, 1)：销毁旧连接 → 700ms → 重新建连接并启动内核。
   *   第 2 轮 healRebuild(seq, 2)：第 1 轮失败后升级一次（fail() 里 escalateHeal）。
   * 两轮都失败才真正 fail() 上报，交给界面/看门狗决定是否重建。
   *
   * 三层防死循环：冷却（45s）→ 窗口内次数上限（3 次）→ 持久化预算（10 分钟 5 次，严格模式）。
   */
  private selfHeal(reason: string, force: boolean = false): void {
    if (this.destroying || this.selfHealing) {
      return;
    }
    const now: number = Date.now();
    if (!force && now - this.lastSelfHealAt < SELF_HEAL_COOLDOWN_MS) {
      this.log('self-heal skipped (cooldown): ' + reason);
      return;
    }
    if (this.selfHealsInWindow >= SELF_HEAL_MAX) {
      this.log('self-heal exhausted (' + this.selfHealsInWindow + '/' + SELF_HEAL_MAX + '), escalating: ' + reason);
      this.fail('内核反复异常（已自愈 ' + this.selfHealsInWindow + ' 次）：' + reason);
      return;
    }
    // 严格模式：预算写不进盘就不放行，否则计数丢失会让限制彻底失效（无限重启）
    // 预算/日志统一落在 filesDir 根目录（与界面、看门狗同一份），不能写进内核子目录。
    if (!consumeRestartBudget(this.filesPath, 'ext', 10 * 60 * 1000, SELF_HEAL_MAX + 2, true)) {
      this.log('self-heal budget exhausted or unwritable, escalating: ' + reason);
      this.fail('内核反复异常（重连预算耗尽）：' + reason);
      return;
    }
    this.selfHealing = true;
    this.healLevel = 1;
    this.healSeq++;
    this.selfHeals++;
    this.selfHealsInWindow++;
    this.lastSelfHealAt = now;
    this.probeFail = 0;
    this.appendSelfHealLog('self-heal #' + this.selfHeals + ' (window ' + this.selfHealsInWindow +
      '/' + SELF_HEAL_MAX + ') start: ' + reason);
    this.phase = VPN_PHASE_STARTING;
    // phase 的起始时刻必须同步刷新；否则已运行很久的会话在自愈时仍把旧 since 写给
    // 看门狗，会被误判为 starting 卡死而重复拉起扩展。
    this.since = Date.now();
    this.writeStateNow();
    this.healRebuild(this.healSeq, 1);
  }

  /**
   * 重建一轮：sbStop → 销毁旧连接（tun fd 随之失效）→ 等待系统回收 → openConnection 拿新 fd。
   * round=1 是首轮（失败后由 fail() 升级）；round=2 是最后一轮（再失败就上报 failed）。
   */
  private healRebuild(seq: number, round: number): void {
    if (this.destroying || seq !== this.healSeq) {
      return;
    }
    this.appendSelfHealLog('heal round ' + round + ': rebuild vpn connection');
    // 作废上一轮所有 poll/create/retry 回调：此轮先停内核并销毁连接，在下一轮
    // openConnection 真正执行前存在空窗，旧 poll 若只校验 connGen 可能把空壳写回 RUNNING。
    this.connGen++;
    // 先停掉僵死内核（会关掉旧 tun fd，之后旧 fd 一律作废）
    try {
      this.k().sbStop();
    } catch (e) {
      this.log('sbStop in heal failed: ' + (e as Error).message);
    }
    this.tunFd = -1;
    // 销毁旧连接：它的 tun fd 已经废了，继续持有只会让系统侧残留一条死通道；
    // 而且不 destroy 的话下一个 create 会报 2203002（VPN exist already）。
    this.dropConnection(this.connection);
    // 给系统 VPN 服务一点时间回收旧通道，再重建
    const delay: number = round === 1 ? 700 : 1200;
    this.scheduleRetry(delay, () => {
      if (this.destroying || seq !== this.healSeq) {
        return;
      }
      // openConnection 成功后走 startKernelWithTun → pollKernelState → onKernelRunning，
      // onKernelRunning 里会把 selfHealing/healLevel 复位。
      // 失败时 openConnection 自己的重试会再试，最终走到 fail() → 由 fail() 决定升级还是上报。
      this.openConnection(0);
      // 兜底：这一轮 30 秒仍未 running（例如 create 的 promise 一直不回）也要有结论
      // 注意：这个定时器句柄要单独记住并在自愈成功/失败时清掉。
      // 旧实现只 addRetryTimer 不清理，每轮自愈都会留一个 30 秒的 setTimeout 在队列里，
      // 一直自愈就一路堆积（每个都会在 30 秒后醒来读一遍状态）。
      if (this.healGuardTimer >= 0) {
        clearTimeout(this.healGuardTimer);
        this.healGuardTimer = -1;
      }
      this.healGuardTimer = setTimeout(() => {
        this.healGuardTimer = -1;
        if (this.destroying || seq !== this.healSeq || !this.selfHealing ||
          this.phase === VPN_PHASE_RUNNING) {
          return;
        }
        if (this.healLevel < 2) {
          this.escalateHeal('round1 timeout');
        } else {
          this.selfHealing = false;
          this.healLevel = 0;
          this.healSeq++;
          this.fail('自愈失败：重建 VPN 会话后内核仍未运行');
        }
      }, 30000);
    });
  }

  /**
   * 第 1 轮失败 → 升级到第 2 轮。
   * 幂等：healLevel 已经是 2 时直接返回，避免多处同时升级。
   */
  private escalateHeal(why: string): void {
    if (this.destroying || this.healLevel >= 2) {
      return;
    }
    // 本轮兜底已触发：先作废旧句柄，healRebuild 会给第 2 轮重新装一个
    this.clearHealGuard();
    this.healLevel = 2;
    this.healSeq++;
    const seq: number = this.healSeq;
    this.appendSelfHealLog('round1 failed (' + why + '), escalate to round2');
    this.healRebuild(seq, 2);
  }

  private appendSelfHealLog(text: string): void {
    try {
      // filesDir 根目录：界面「自愈记录」页读的就是这里
      selfHealLog(this.filesPath, text);
    } catch (e) {
      // 日志失败不影响自愈
    }
  }

  /** 切网（Wi-Fi / 蜂窝）后重新抓物理网络，否则绑到旧 NetHandle 的出站会静默超时 */
  private startStatistics(): void {
    if (this.statsStarted) {
      return;
    }
    this.statsStarted = true;

    this.addTimer(setInterval(() => {
      try {
        const now: string = this.k().sbRecaptureNet();
        if (now !== this.lastNet) {
          this.lastNet = now;
          this.log('physical net update: ' + now);
        }
      } catch (e) {
        // 忽略
      }
    }, 5000));

    this.addTimer(setInterval(() => {
      if (this.phase !== VPN_PHASE_RUNNING) {
        return;
      }
      // 界面在后台时把内存采样降到 15s 一次，少唤醒 CPU
      if (isUiBackground(this.filesPath) && this.statsSeq % 15 !== 0) {
        return;
      }
      hidebug.getAppNativeMemInfoAsync().then((info) => {
        this.memPssKb = Number(info.pss);
        this.memRssKb = Number(info.rss);
      }).catch(() => {
        // 拿不到就保持旧值
      });
    }, 5000));

    this.addTimer(setInterval(() => {
      this.statsTick();
    }, 1000));

    this.addTimer(setInterval(() => {
      this.proxiesTick();
    }, 3000));

    this.addTimer(setInterval(() => {
      this.delayTick();
    }, 1000));

    // 界面文件下单：选组/切节点/切模式（500ms 轮询一次，纯读一个小文件）
    this.addTimer(setInterval(() => {
      this.actionTick();
    }, 500));

    // 订阅用量：拉 /providers/proxies 写 providers.json（主进程读它算用量/到期）
    this.addTimer(setInterval(() => {
      this.providersTick();
    }, 20000));

    // 同步内核当前 Clash 模式（GET /configs → clash-config.json）
    this.addTimer(setInterval(() => {
      this.clashConfigTick();
    }, 15000));

    // 这里不再挂「运行期每 30s 裁日志」的定时器：内核以 O_APPEND 持有 kernel.log 的 fd，
    // 运行中做「.tmp + rename」覆盖会让内核继续写旧 inode，日志表现为「回退/消失」。
    // 裁剪改到 onDestroy 里「停止内核后一次」，启动前那一次由 trimKernelLogs 负责。
  }

  /**
   * 裁剪内核日志。只在内核未运行时生效：running 由调用方传真实状态，
   * 运行中一律直接返回、不写盘（原因见 trimRuntimeLog 的注释）。
   */
  private trimRuntimeLogs(running: boolean): void {
    // 运行中只会裁 warp-trace.log（Go 侧每次 OpenFile/Close，没有长期 fd），
    // kernel.log / go-stderr.log 内核还持有 fd，running=true 时自动跳过。
    trimLogsByTable(this.dirPath, running);
  }

  private statsTick(): void {
    if (this.phase !== VPN_PHASE_RUNNING && this.phase !== VPN_PHASE_STARTING) {
      return;
    }
    this.statsSeq = (this.statsSeq + 1) % 300;
    // warp-trace.log 由 Go 侧每步追加且没人裁，一次 MASQUE 排查就能写十几万行；
    // 每 30 秒压一次，只留尾部 128 KB，且只碰这一个文件（安全原因见 trimLogsByTable）。
    this.trimSeq = (this.trimSeq + 1) % 30;
    if (this.trimSeq === 0) {
      trimLogsByTable(this.dirPath, true);
    }
    // 后台时 1s -> 5s，避免「每秒一次 HTTP + 落盘」被系统当成高耗电应用
    if (isUiBackground(this.filesPath) && this.statsSeq % 5 !== 0) {
      return;
    }
    // 内核卡顿导致上一次请求超过 1 秒时，不要把新请求继续堆上去
    if (this.statsInFlight) {
      return;
    }
    this.statsInFlight = true;
    const gen: number = this.connGen;
    let client: http.HttpRequest | null = null;
    try {
      client = http.createHttp();
      const req: http.HttpRequest = client;
      req.request(this.clashApiBase + '/connections', {
        method: http.RequestMethod.GET,
        connectTimeout: 2000,
        readTimeout: 2000,
        header: clashAuthHeader(this.dirPath),
        // 不声明 STRING 时二进制响应会 toString() 成 "[object ArrayBuffer]" 并写进 traffic.json
        expectDataType: http.HttpDataType.STRING
      }).then((resp) => {
        if (this.destroying || gen !== this.connGen) {
          this.statsInFlight = false;
          req.destroy();
          return;
        }
        if (resp.responseCode === 200) {
          // 统计请求本身就是内核活着的证据：探针失败计数直接清零，
          // 避免「健康检查恰好赶上内核忙」被误判成挂死
          this.probeFail = 0;
          this.lastProbeOkAt = Date.now();
          this.lastStatsOkAt = Date.now();
          // 稳定运行 2 分钟后清空自愈额度：偶发抖动不应该长期累积到上限，
          // 否则一次持续一整天的会话里，早上的几次抖动会让晚上的真实故障无法自愈。
          // selfHeals（累计展示值）保持单调，只清窗口计数与持久化预算。
          if (!this.budgetResetDone && this.phase === VPN_PHASE_RUNNING &&
            Date.now() - this.since > 120000 && this.selfHealsInWindow > 0) {
            this.budgetResetDone = true;
            this.selfHealsInWindow = 0;
            resetRestartBudget(this.filesPath, 'ext');
            this.log('stable 2min, self-heal budget reset');
          }
          let text: string = resp.result.toString();
          // 顺手把扩展进程里的 goroutine 数、真实 RSS 并进 traffic.json
          try {
            if (text.indexOf('"goroutines"') < 0 && text.trimStart().startsWith('{')) {
              const st: string = this.k().sbStats();
              const sobj: Record<string, number> = JSON.parse(st) as Record<string, number>;
              const g: number = sobj['goroutines'] ?? 0;
              if (g > 0) {
                text = text.replace('{', '{"goroutines":' + g + ',');
              }
            }
            if (text.indexOf('"pssKb"') < 0 && text.trimStart().startsWith('{')) {
              if (this.memPssKb > 0 && this.memRssKb > 0) {
                text = text.replace('{',
                  '{"pssKb":' + this.memPssKb + ',"rssKb":' + this.memRssKb + ',');
              }
            }
          } catch (e) {
            // 拿不到就保持原样
          }
          if (text !== this.lastTrafficText) {
            // 先落盘成功再记 lastTrafficText：写盘失败时不更新「上次已写内容」，
            // 否则内容不变就不再重试，traffic.json 永远停在写失败前的那一刻（旧实现顺序相反）。
            writeTextAtomic(this.dirPath + '/traffic.json', text);
            this.lastTrafficText = text;
          }
        }
        this.statsInFlight = false;
        req.destroy();
      }).catch(() => {
        this.statsInFlight = false;
        req.destroy();
      });
    } catch (e) {
      this.statsInFlight = false;
      // 同步抛错时上面的 req 还没创建（或 createHttp 本身失败），这里兜底释放
      try {
        if (client !== null) {
          client.destroy();
        }
      } catch (e2) {
        // ignore
      }
    }
  }

  /** 主进程读不到 127.0.0.1:9090（跨进程），由扩展把 /proxies 结果写到文件供界面显示延迟 */
  private proxiesTick(): void {
    if (this.phase !== VPN_PHASE_RUNNING) {
      return;
    }
    this.proxySeq = (this.proxySeq + 1) % 300;
    if (isUiBackground(this.filesPath) && this.proxySeq % 3 !== 0) {
      return;
    }
    // 同理：上一轮 /proxies 未返回时跳过这一轮
    if (this.proxiesInFlight) {
      return;
    }
    this.proxiesInFlight = true;
    const gen: number = this.connGen;
    let client: http.HttpRequest | null = null;
    try {
      client = http.createHttp();
      const req: http.HttpRequest = client;
      req.request(this.clashApiBase + '/proxies', {
        method: http.RequestMethod.GET,
        connectTimeout: 2000,
        readTimeout: 2000,
        header: clashAuthHeader(this.dirPath),
        // 同上：proxies.json 被写成垃圾会让界面的延迟/分组全部失效
        expectDataType: http.HttpDataType.STRING
      }).then((resp) => {
        if (this.destroying || gen !== this.connGen || this.phase !== VPN_PHASE_RUNNING) {
          this.proxiesInFlight = false;
          req.destroy();
          return;
        }
        if (resp.responseCode === 200) {
          const body: string = resp.result.toString();
          let missing: boolean = false;
          try {
            missing = !fs.accessSync(this.dirPath + '/proxies.json');
          } catch (e) {
            missing = true;
          }
          if (body !== this.lastProxiesText || missing) {
            // 写盘成功后才更新去重缓存：失败时下一轮仍会重试，不会永久停在旧快照。
            writeTextAtomic(this.dirPath + '/proxies.json', body);
            this.lastProxiesText = body;
          }
        }
        this.proxiesInFlight = false;
        req.destroy();
      }).catch(() => {
        this.proxiesInFlight = false;
        req.destroy();
      });
    } catch (e) {
      this.proxiesInFlight = false;
      try {
        if (client !== null) {
          client.destroy();
        }
      } catch (e2) {
        // ignore
      }
    }
  }

  /**
   * 界面侧的「测速」在这里代跑。
   * 原因：VPN 起来后内核跑在扩展进程里，主进程访问不到它的 127.0.0.1:9090，
   * 主进程发起的 /delay 请求必然连接失败，表现为「所有节点测试失败」。
   * 所以改成文件下单：主进程写 delay-req.json（{id,names}），
   * 这里逐个测完就立刻回写 delay-res.json，界面按 id 认领并实时更新。
   */
  private async delayTick(): Promise<void> {
    if (this.phase !== VPN_PHASE_RUNNING || this.delayInFlight) {
      return;
    }
    let raw: string = '';
    try {
      raw = fs.readTextSync(this.dirPath + '/delay-req.json');
    } catch (e) {
      return;
    }
    let id: number = 0;
    let ts: number = 0;
    const names: string[] = [];
    try {
      const parsed: Object = JSON.parse(raw) as Object;
      // delay-req.json 是界面进程写的：页面被杀时可能只写了一半，
      // 顶层不是对象时下面取 ['id'] 会抛（虽被 catch 兜住，但会静默丢弃整批测速请求）。
      if (parsed === null || parsed === undefined || Array.isArray(parsed)) {
        return;
      }
      const obj: Record<string, Object> = parsed as Record<string, Object>;
      id = Number((obj['id'] ?? 0).toString());
      ts = Number((obj['ts'] ?? 0).toString());
      const rawNames: Object | undefined = obj['names'];
      // names 必须是数组：字符串有 length，会按字符逐个 push 出单字母节点名
      const arr: Object[] = (rawNames !== undefined && rawNames !== null && Array.isArray(rawNames))
        ? rawNames as Object[] : [];
      for (let i = 0; i < arr.length; i++) {
        const one: Object = arr[i];
        if (one === null || one === undefined) {
          continue;
        }
        names.push(one.toString());
      }
    } catch (e) {
      return;
    }
    if (names.length === 0 || id <= this.delayLastId) {
      return;
    }
    this.delayLastId = id;
    // 同一 id 的结果已经 done（典型：扩展重建后 delayLastId 归零，而上一轮 delay-req 还在盘上）：
    // 不能重放整批 —— 界面已按 done 收尾，重放会打乱 applied 计数并占住 delayInFlight。
    try {
      const prevRaw: string = fs.readTextSync(this.dirPath + '/delay-res.json');
      const prevObj: Record<string, Object> = JSON.parse(prevRaw) as Record<string, Object>;
      const prevId: number = Number((prevObj['id'] ?? 0).toString());
      // 上一轮已给出终态（完成/被取消/已过期）就不要再重放同一批。
      const prevDone: boolean = (prevObj['done'] ?? false).toString() === 'true' ||
        (prevObj['cancelled'] ?? false).toString() === 'true' || (prevObj['expired'] ?? false).toString() === 'true';
      if (prevId === id && prevDone) {
        this.log('delay req already finished, skipped');
        return;
      }
    } catch (e) {
      // 没有旧结果文件
    }
    // 扩展重建后 delayLastId 归零会重放上一次的 delay-req；时间戳太旧的直接丢掉。
    // 必须补一条终态：否则界面会一直轮询到自己的 deadline（N×13s+10s，可能几分钟）。
    // expired=true 与 done=false 并存：界面据此区分「已过期」与「全部测完」，不再把过期当成功。
    if (ts > 0 && Date.now() - ts > 120000) {
      this.log('delay req expired, skipped');
      try {
        writeTextAtomic(this.dirPath + '/delay-res.json',
          '{"id":' + id + ',"done":false,"results":[],"expired":true}');
      } catch (e) {
        // ignore
      }
      return;
    }
    this.delayInFlight = true;
    const resPath: string = this.dirPath + '/delay-res.json';
    const parts: string[] = [];
    try {
      // 串行测速：并发会把出口带宽打满，延迟反而虚高
      let cancelled: boolean = false;
      for (let i = 0; i < names.length; i++) {
        // 自愈/停止会让 phase 离开 RUNNING：旧实现继续逐个傻等（每个最多 12 秒），
        // delayInFlight 被长期占住，自愈后的新测速只能排队 → 界面超时报「测速失败」。
        if (this.phase !== VPN_PHASE_RUNNING || this.destroying) {
          cancelled = true;
          break;
        }
        const delay: number = await this.delayOne(names[i]);
        if (this.destroying || this.phase !== VPN_PHASE_RUNNING) {
          cancelled = true;
          break;
        }
        parts.push('{"name":' + JSON.stringify(names[i]) + ',"delay":' + delay + '}');
        // 每测完一个就落盘，界面能一个接一个地刷新，不用等整批
        writeTextAtomic(resPath, '{"id":' + id + ',"done":' + (i === names.length - 1) +
          ',"results":[' + parts.join(',') + ']}');
      }
      if (cancelled) {
        // 不伪装成完整结果：done=false + cancelled=true，界面停止等待并明确提示「测速被中断」。
        // 已销毁时不再写任何文件，避免旧扩展实例覆盖新实例的结果。
        if (!this.destroying) {
          writeTextAtomic(resPath, '{"id":' + id + ',"done":false,"cancelled":true,"results":[' + parts.join(',') + ']}');
        }
        this.log('delay test cancelled (phase left RUNNING)');
      } else {
        this.log('delay test done: ' + names.length + ' node(s)');
      }
    } catch (e) {
      this.log('delay test failed: ' + (e as Error).message);
    } finally {
      this.delayInFlight = false;
    }
  }

  /** 发往本地控制 API 的写请求头：JSON body + secret 鉴权 */
  private actionHeaders(): Record<string, string> {
    const header: Record<string, string> = clashAuthHeader(this.dirPath);
    header['Content-Type'] = 'application/json';
    return header;
  }

  /** 单个节点的延迟测试，失败返回 0（界面按「—」显示） */
  private delayOne(name: string): Promise<number> {
    return new Promise<number>((resolve: (v: number) => void) => {
      let client: http.HttpRequest | null = null;
      try {
        client = http.createHttp();
        const req: http.HttpRequest = client;
        const url: string = this.clashApiBase + '/proxies/' + encodeURIComponent(name) +
          '/delay?timeout=8000&url=' + encodeURIComponent('https://www.gstatic.com/generate_204');
        req.request(url, {
          method: http.RequestMethod.GET,
          connectTimeout: 2000,
          // 内核最多等 8 秒，客户端必须比它更久，否则慢节点会被自己先掐断
          readTimeout: 12000,
          header: clashAuthHeader(this.dirPath),
          expectDataType: http.HttpDataType.STRING
        }).then((resp) => {
          let d: number = 0;
          try {
            if (resp.responseCode === 200) {
              const o: Record<string, Object> = JSON.parse(resp.result.toString()) as Record<string, Object>;
              // 旧写法 Number(...) 不设防：非数字/负数/Infinity 会变成 NaN 写进 delay-res.json
              // （'"delay":' + NaN → 非法 JSON），界面解析整份结果失败 → 整批测速丢失
              d = finiteDelay(o['delay']);
            }
          } catch (e) {
            d = 0;
          }
          req.destroy();
          resolve(d);
        }).catch(() => {
          req.destroy();
          resolve(0);
        });
      } catch (e) {
        try {
          if (client !== null) {
            client.destroy();
          }
        } catch (e2) {
          // ignore
        }
        resolve(0);
      }
    });
  }

  /**
   * 界面「文件下单」动作处理：选组/切节点（PUT /proxies/<group>）与切 Clash 模式（PATCH /configs?mode=）。
   *
   * 背景：VPN 模式下内核在扩展进程，主进程连不上 127.0.0.1:9090。
   * 旧实现 UI 直接调 this.k().select / setMode → 等 5 秒超时 →「切换失败」；
   * 这块功能在 VPN 模式（主模式）下等于完全不能用。仿 delay-req 改成：
   *   主进程写 action-req.json {id, kind:'select'|'mode', group, target, mode}
   *   扩展执行后回写 action-res.json {id, ok, error}
   */
  private actionTick(): void {
    if (this.phase !== VPN_PHASE_RUNNING || this.actionInFlight) {
      return;
    }
    let raw: string = '';
    try {
      raw = fs.readTextSync(this.dirPath + '/action-req.json');
    } catch (e) {
      return;
    }
    let id: number = 0;
    let ts: number = 0;
    let kind: string = '';
    let group: string = '';
    let target: string = '';
    let mode: string = '';
    try {
      const obj: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
      id = Number((obj['id'] ?? 0).toString());
      ts = Number((obj['ts'] ?? 0).toString());
      kind = (obj['kind'] ?? '').toString();
      group = (obj['group'] ?? '').toString();
      target = (obj['target'] ?? '').toString();
      mode = (obj['mode'] ?? '').toString();
    } catch (e) {
      return;
    }
    if (id <= this.actionLastId || kind.length === 0) {
      return;
    }
    this.actionLastId = id;
    // 过期请求（UI 只等 6 秒）或扩展重建后遗留的旧 req 一律不执行：
    // 否则「界面已回滚超时，内核却在之后被改掉」，甚至每次重开 VPN 都重放上一次的 select/mode。
    if (ts <= 0 || Date.now() - ts > 5000) {
      this.writeActionResult(id, false, 'expired');
      return;
    }
    let url: string = '';
    let method: http.RequestMethod = http.RequestMethod.GET;
    let body: string = '';
    if (kind === 'select') {
      url = this.clashApiBase + '/proxies/' + encodeURIComponent(group);
      method = http.RequestMethod.PUT;
      body = '{"name":' + JSON.stringify(target) + '}';
    } else if (kind === 'mode') {
      // sing-box 的 PATCH /configs 只解析 JSON body（{mode:"..."}），不读 query 参数；
      // 空 body 会返回 400。旧写法 `?mode=` 根本切不了模式。
      url = this.clashApiBase + '/configs';
      method = http.RequestMethod.PATCH;
      body = '{"mode":' + JSON.stringify(mode) + '}';
    } else {
      return;
    }
    this.actionInFlight = true;
    const actionGen: number = this.connGen;
    let client: http.HttpRequest | null = null;
    try {
      client = http.createHttp();
      const req: http.HttpRequest = client;
      const opts: http.HttpRequestOptions = {
        method: method,
        connectTimeout: 3000,
        readTimeout: 3000,
        header: this.actionHeaders(),
        extraData: body,
        expectDataType: http.HttpDataType.STRING
      };
      req.request(url, opts).then((resp) => {
        this.actionInFlight = false;
        req.destroy();
        // 自愈/重启/销毁后迟到的回调不能再写 action-res.json：否则会覆盖新会话的结果，
        // 界面误以为切换成功/失败。代次、phase、destroying 三者必须同时满足。
        if (this.destroying || actionGen !== this.connGen || this.phase !== VPN_PHASE_RUNNING) {
          return;
        }
        const ok: boolean = resp.responseCode === 200 || resp.responseCode === 204;
        this.writeActionResult(id, ok, ok ? '' : ('HTTP ' + resp.responseCode));
      }).catch((e: Object) => {
        this.actionInFlight = false;
        req.destroy();
        if (this.destroying || actionGen !== this.connGen || this.phase !== VPN_PHASE_RUNNING) {
          return;
        }
        this.writeActionResult(id, false, JSON.stringify(e));
      });
    } catch (e) {
      this.actionInFlight = false;
      try {
        if (client !== null) {
          client.destroy();
        }
      } catch (e2) {
        // ignore
      }
      if (!this.destroying && actionGen === this.connGen && this.phase === VPN_PHASE_RUNNING) {
        this.writeActionResult(id, false, (e as Error).message);
      }
    }
  }

  private writeActionResult(id: number, ok: boolean, error: string): void {
    try {
      writeTextAtomic(this.dirPath + '/action-res.json',
        '{"id":' + id + ',"ok":' + (ok ? 'true' : 'false') + ',"error":' + JSON.stringify(error) + '}');
    } catch (e) {
      // ignore
    }
    this.log('action ' + id + ' => ' + (ok ? 'ok' : 'fail: ' + error));
  }

  /**
   * 拉 /providers/proxies（订阅用量/到期所在），落盘 providers.json 供主进程解析。
   * VPN 模式下主进程连不上 9090，不落盘的话订阅用量永远为空。
   */
  private providersTick(): void {
    if (this.phase !== VPN_PHASE_RUNNING || this.providersInFlight) {
      return;
    }
    this.providersInFlight = true;
    const gen: number = this.connGen;
    let client: http.HttpRequest | null = null;
    try {
      client = http.createHttp();
      const req: http.HttpRequest = client;
      req.request(this.clashApiBase + '/providers/proxies', {
        method: http.RequestMethod.GET,
        connectTimeout: 2000,
        readTimeout: 2000,
        header: clashAuthHeader(this.dirPath),
        expectDataType: http.HttpDataType.STRING
      }).then((resp) => {
        this.providersInFlight = false;
        req.destroy();
        if (this.destroying || gen !== this.connGen || this.phase !== VPN_PHASE_RUNNING) {
          return;
        }
        if (resp.responseCode === 200) {
          const body: string = resp.result.toString();
          if (body !== this.lastProvidersText) {
            // 写盘成功后才更新去重缓存：失败时下一轮仍会重试，不会永久停在旧快照。
            writeTextAtomic(this.dirPath + '/providers.json', body);
            this.lastProvidersText = body;
          }
        }
      }).catch(() => {
        this.providersInFlight = false;
        req.destroy();
      });
    } catch (e) {
      this.providersInFlight = false;
      try {
        if (client !== null) {
          client.destroy();
        }
      } catch (e2) {
        // ignore
      }
    }
  }

  /**
   * GET /configs → clash-config.json：把内核当前 Clash 模式落盘给界面。
   * 界面 this.mode 默认 'rule' 且从不同步内核；切到 global/direct 后 App 重启（或内核从
   * cache.db 恢复模式）时 UI 会一直显示 rule 而内核其实是别的模式。
   */
  private clashConfigTick(): void {
    if (this.phase !== VPN_PHASE_RUNNING || this.configInFlight) {
      return;
    }
    this.configInFlight = true;
    const gen: number = this.connGen;
    let client: http.HttpRequest | null = null;
    try {
      client = http.createHttp();
      const req: http.HttpRequest = client;
      // ts 用「发请求时」的时间：若这次 GET 在 PATCH 之前发出、却在 PATCH 之后才返回，
      // 它读到的还是旧 mode；带请求时间戳才能让 UI 的 ts<modeChangedAt 判据把它丢掉。
      const startedAt: number = Date.now();
      req.request(this.clashApiBase + '/configs', {
        method: http.RequestMethod.GET,
        connectTimeout: 2000,
        readTimeout: 2000,
        header: clashAuthHeader(this.dirPath),
        expectDataType: http.HttpDataType.STRING
      }).then((resp) => {
        this.configInFlight = false;
        req.destroy();
        if (this.destroying || gen !== this.connGen || this.phase !== VPN_PHASE_RUNNING) {
          return;
        }
        if (resp.responseCode === 200) {
          try {
            const o: Record<string, Object> = JSON.parse(resp.result.toString()) as Record<string, Object>;
            const m: string = (o['mode'] ?? '').toString();
            if (m.length > 0) {
              // ts 给界面判断新旧：刚切完 mode 时不能被旧文件回滚
              writeTextAtomic(this.dirPath + '/clash-config.json',
                '{"mode":' + JSON.stringify(m) + ',"ts":' + startedAt + '}');
            }
          } catch (e) {
            // 响应不是 JSON：下次再试
          }
        }
      }).catch(() => {
        this.configInFlight = false;
        req.destroy();
      });
    } catch (e) {
      this.configInFlight = false;
      try {
        if (client !== null) {
          client.destroy();
        }
      } catch (e2) {
        // ignore
      }
    }
  }

  private lastNet: string = '';

  private addTimer(id: number): void {
    this.timers.push(id);
  }

  private addRetryTimer(id: number): void {
    this.retryTimers.push(id);
  }

  /** 一次性重试定时器：触发时先从 retryTimers 自注销，长期运行不积累失效句柄 */
  private scheduleRetry(delayMs: number, fn: () => void): void {
    let id: number = -1;
    id = setTimeout(() => {
      const at: number = this.retryTimers.indexOf(id);
      if (at >= 0) {
        this.retryTimers.splice(at, 1);
      }
      fn();
    }, delayMs);
    this.addRetryTimer(id);
  }

  /** 清掉自愈兜底定时器（自愈成功、失败升级、销毁时都要调，避免残留一个 30 秒空转） */
  private clearHealGuard(): void {
    if (this.healGuardTimer >= 0) {
      try {
        clearTimeout(this.healGuardTimer);
      } catch (e) {
        // 忽略
      }
      this.healGuardTimer = -1;
    }
  }

  private clearTimers(): void {
    this.clearHealGuard();
    for (let i = 0; i < this.timers.length; i++) {
      try {
        clearInterval(this.timers[i]);
      } catch (e) {
        // 忽略
      }
    }
    this.timers = [];
    for (let i = 0; i < this.retryTimers.length; i++) {
      try {
        clearTimeout(this.retryTimers[i]);
      } catch (e) {
        // 忽略
      }
    }
    this.retryTimers = [];
    // 清掉 sleep 定时器后必须主动 resolve 对应 Promise；否则 await sleep 的异步闭包
    // 会永远 pending（进程不退出时持续持有 this/回调上下文，同进程重建 ability 会累积旧实例）。
    const pending: PendingSleep[] = this.sleeps;
    this.sleeps = [];
    for (let i = 0; i < pending.length; i++) {
      try {
        pending[i].resolve();
      } catch (e) {
        // 已 resolve 或回调异常不影响清理
      }
    }
  }

  private writeStateNow(): void {
    if (this.dirPath.length === 0) {
      return;
    }
    // 第 33 轮：内核模块懒加载完成前 this.api 为 null → kernel 状态写 0，心跳照常写
    let kernelState: number = 0;
    if (this.api !== null) {
      try {
        kernelState = this.k().sbState();
      } catch (e) {
        kernelState = 0;
      }
    }
    try {
      writeVpnState(this.dirPath, this.phase, kernelState, this.restarts, this.since, this.lastError,
        this.session, this.selfHeals);
    } catch (e) {
      // 心跳失败不影响 VPN
    }
  }

  private sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      // 必须登记句柄：onDestroy 里 clearTimers 会把它清掉，并主动 resolve 挂起的 Promise。
      const entry: PendingSleep = { id: -1, resolve: resolve };
      const id: number = setTimeout(() => {
        const at: number = this.retryTimers.indexOf(id);
        if (at >= 0) {
          this.retryTimers.splice(at, 1);
        }
        const si: number = this.sleeps.indexOf(entry);
        if (si >= 0) {
          this.sleeps.splice(si, 1);
        }
        resolve();
      }, ms);
      entry.id = id;
      this.sleeps.push(entry);
      this.addRetryTimer(id);
    });
  }

  /** 当前选择的内核模块 */
  private isOfficial(): boolean {
    const ctx: VpnExtensionContext = this.context;
    return getActiveKernel(ctx.filesDir) === KERNEL_OFFICIAL;
  }

  private log(text: string): void {
    hilog.info(0x0001, 'VpnExt', '%{public}s', text);
    try {
      const path: string = this.dirPath + '/' + LOG_NAME;
      this.rotateLogIfNeeded(path);
      const line: string = '[' + new Date().toISOString() + '] ' + text + '\n';
      const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.APPEND);
      try {
        // 短写保护：vpn-test.log 是扩展侧唯一的持久化取证日志，短写会让关键错误行缺半截。
        writeAllText(file.fd, line);
      } finally {
        fs.closeSync(file);
      }
    } catch (e) {
      // 忽略日志失败
    }
  }

  private rotateLogIfNeeded(path: string): void {
    const now: number = Date.now();
    if (now - this.lastLogRotateAt < 60000) {
      return;
    }
    this.lastLogRotateAt = now;
    try {
      if (fs.statSync(path).size > LOG_MAX_BYTES) {
        try {
          fs.unlinkSync(path + '.1');
        } catch (e) {
          // 旧备份不存在
        }
        fs.renameSync(path, path + '.1');
      }
    } catch (e) {
      // 文件不存在
    }
  }
}
