import { TailscaleNotifications } from '../common/TailscaleNotifications';
import { VpnExtensionAbility, VpnExtensionContext, vpnExtension } from '@kit.NetworkKit';
import { Want } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { hidebug } from '@kit.PerformanceAnalysisKit';
import { http } from '@kit.NetworkKit';
import nativeProbe from 'libentry.so';
import officialProbe from 'libkernel_official.so';
import { prepareKernelConfig, trimKernelLogs, withKernelLog, VPN_ACTIVE_NAME, getActiveKernel, kernelDir, KERNEL_OFFICIAL, KernelApi, fixLegacyPaths, trimRuntimeLog, trimCacheFile, vpnClashApiBase } from '../common/KernelConfig';
import { writeVpnState, writeTextAtomic, isUiBackground,
  VPN_PHASE_STARTING, VPN_PHASE_RUNNING, VPN_PHASE_FAILED, VPN_PHASE_STOPPED } from '../common/VpnState';

const LOG_NAME: string = 'vpn-test.log';
const LOG_MAX_BYTES: number = 512 * 1024;

export default class VpnExtAbility extends VpnExtensionAbility {
  private tailscaleNotifications: TailscaleNotifications = new TailscaleNotifications();
  private connection: vpnExtension.VpnConnection | null = null;
  private memPssKb: number = 0;
  private memRssKb: number = 0;

  /** 当前内核的数据目录（files/ref1nd 或 files/official） */
  private dirPath: string = '';
  private filesPath: string = '';
  private clashApiBase: string = 'http://127.0.0.1:9090';
  /** 本进程实际使用的内核模块（启动时定死，运行中不允许切内核） */
  private api: KernelApi = nativeProbe as KernelApi;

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
  private lastLogRotateAt: number = 0;
  /** 上一次写入的状态文件内容：没变化就不重复落盘，省 IO 与闪存写入 */
  private lastTrafficText: string = '';
  private lastProxiesText: string = '';

  /** 所有周期任务都登记在这里，onDestroy 统一清掉（旧实现直接漏掉了） */
  private timers: number[] = [];

  onCreate(want: Want): void {
    this.destroying = false;
    this.phase = VPN_PHASE_STARTING;
    this.since = Date.now();
    this.lastError = '';
    this.restarts = 0;
    try {
      const ctx: VpnExtensionContext = this.context;
      this.filesPath = ctx.filesDir;
      this.dirPath = kernelDir(ctx.filesDir, getActiveKernel(ctx.filesDir));
      this.clashApiBase = vpnClashApiBase(this.dirPath);
      this.api = this.isOfficial() ? (officialProbe as KernelApi) : (nativeProbe as KernelApi);
      this.log('VpnExtAbility onCreate');
      // 上一次扩展实例可能留了一个还在跑的 Go 内核（同一进程内 ability 重建），
      // 它持有的 tun fd 已经废了，不清掉会让新会话「显示已连接但没有流量」。
      if (this.api.sbIsRunning() === 1) {
        this.log('stale kernel in process, stopping');
        this.api.sbStop();
      }
    } catch (e) {
      this.log('init state failed: ' + (e as Error).message);
    }
    this.tailscaleNotifications.start(this.dirPath, true);
    this.writeStateNow();
    this.addTimer(setInterval(() => {
      this.writeStateNow();
    }, 2000));
    this.addTimer(setInterval(() => {
      this.healthCheck();
    }, 2000));
    try {
      const rc: number = this.api.sbCaptureNet();
      this.log('capture default net rc=' + rc);
      // 优先抓「非 VPN 接口」的物理网络
      this.log('physical net: ' + this.api.sbRecaptureNet());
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
      running = this.api.sbIsRunning();
    } catch (e) {
      running = 0;
    }
    if (running === 1 && attempt < 10) {
      setTimeout(() => {
        if (this.destroying) {
          return;
        }
        this.openConnectionAfterStaleStop(attempt + 1);
      }, 100);
      return;
    }
    this.openConnection(0);
  }

  onDestroy(): void {
    this.tailscaleNotifications.stop();
    this.destroying = true;
    this.log('VpnExtAbility onDestroy');
    this.clearTimers();
    this.phase = VPN_PHASE_STOPPED;
    try {
      // 先停内核（它会关闭 tun 相关资源），再销毁 VPN 连接
      this.api.sbStop();
    } catch (e) {
      this.log('sbStop on destroy failed: ' + (e as Error).message);
    }
    // 停止后补一次裁剪：运行中不裁，退出时把这次会话攒下的日志压回 512 KB。
    // 用 sbIsRunning() 取真实状态，内核若还没退干净就跳过，不去动它正持有的 inode。
    try {
      this.trimRuntimeLogs(this.api.sbIsRunning() === 1);
    } catch (e2) {
      this.log('trim logs on destroy failed: ' + (e2 as Error).message);
    }
    this.writeStateNow();
    const conn: vpnExtension.VpnConnection | null = this.connection;
    this.connection = null;
    if (conn !== null) {
      conn.destroy().then(() => {
        this.log('vpn destroyed');
      }).catch((e: Object) => {
        this.log('destroy failed: ' + JSON.stringify(e));
      });
    }
  }

  private openConnection(attempt: number): void {
    if (this.destroying) {
      return;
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
        if (this.destroying || conn !== this.connection) {
          // 会话已被新的连接替换或正在销毁：把这条多余的连接收掉，避免泄漏
          this.dropConnection(conn);
          return;
        }
        this.log('vpn created, fd=' + fd);
        // 关键：先让本进程（内核）的出站流量绕过 VPN，否则会回环导致全断网。
        // 必须等 protectProcessNet 完成再启动内核：内核一起来就会做出站连接（订阅下载/节点测速），
        // 抢在保护生效前建立的 socket 会再次进入 tun，形成「节点IP → direct → 又变 inbound」的自环。
        const protectedOk: boolean = await this.protectProcess(conn);
        if (this.destroying || conn !== this.connection) {
          return;
        }
        if (!protectedOk) {
          // 没保护住就启动内核 = 自环 + 协程暴涨，宁可不启动让界面重建会话
          this.fail('进程流量保护失败（protectProcessNet）');
          return;
        }
        this.startKernelWithTun(fd, attempt);
      }).catch((e: Object) => {
        this.log('create failed: ' + JSON.stringify(e));
        // 失败的连接对象先销毁，再退避重建，否则每次重试都会漏一个 VpnConnection
        this.dropConnection(conn);
        if (this.destroying) {
          return;
        }
        if (attempt < 2) {
          // 开机/切换网络瞬间系统 VPN 服务可能还没准备好，退避后重建
          setTimeout(() => {
            this.openConnection(attempt + 1);
          }, 1200 * (attempt + 1));
        } else {
          this.fail('系统 VPN 接口创建失败：' + JSON.stringify(e));
        }
      });
    } catch (e) {
      this.log('onCreate exception: ' + (e as Error).message);
      this.dropConnection(this.connection);
      if (attempt < 2) {
        setTimeout(() => {
          this.openConnection(attempt + 1);
        }, 1200 * (attempt + 1));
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
    this.log('enter startKernelWithTun, fd=' + fd);
    try {
      const ctx: VpnExtensionContext = this.context;
      fixLegacyPaths(this.dirPath);
      prepareKernelConfig(this.dirPath, ctx.resourceManager);
      // bbolt 的 cache.db 不会自己缩容：太大就在启动前删掉重建（fakeip 会重新解析，代价很小）
      trimCacheFile(this.dirPath + '/cache.db', 8 * 1024 * 1024);
      // 优先用界面按「当前配置」派生的 vpn-active.json（切配置/订阅都能生效），
      // 没有时退回随包的 vpn-config.json。
      const activePath: string = this.dirPath + '/' + VPN_ACTIVE_NAME;
      const fallbackPath: string = this.dirPath + '/vpn-config.json';
      let path: string = fallbackPath;
      try {
        if (fs.accessSync(activePath)) {
          path = activePath;
        }
      } catch (e) {
        path = fallbackPath;
      }
      this.log('kernel config: ' + path);
      let configText: string = fs.readTextSync(path);
      configText = configText.split('"file_descriptor": 0').join('"file_descriptor": ' + fd);
      configText = configText.split('"file_descriptor":0').join('"file_descriptor":' + fd);
      configText = withKernelLog(configText, this.dirPath);
      // 只有「本轮第一次启动」才备份并裁掉上一份日志；
      // 失败重试时若继续 trim，会把真正要看的那份失败日志搬成 kernel.prev.log 再裁成 256 KB
      if (fresh) {
        trimKernelLogs(this.dirPath);
      }
      this.log('starting kernel with tun fd ' + fd);
      this.api.sbSetLogDir(this.dirPath);
      this.log('probe tun: ' + this.api.sbProbeTun(fd));
      const result: string = this.api.sbStart(configText);
      this.log('sbStart => ' + (result === '' || result === 'ok' ? 'ok' : result));
      // 原生 SbStart 成功时返回 "ok"（napi_init.cpp: err.empty() ? "ok" : err），
      // 只有空串/"ok" 之外的返回值才是同步错误。只判空串会把成功当失败，
      // 与 Index.startKernel 的 ret !== '' && ret !== 'ok' 保持一致。
      if (result !== '' && result !== 'ok') {
        // sbStart 同步返回错误，说明内核根本没起来（配置非法/端口占用等）。
        // 旧实现只记日志就继续等 20 秒，真实原因会被「内核启动超时」盖掉。
        try {
          this.api.sbStop();
        } catch (e2) {
          this.log('sbStop after sbStart error failed: ' + (e2 as Error).message);
        }
        this.fail('内核启动失败：' + result);
        return;
      }
      this.phase = VPN_PHASE_STARTING;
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
   */
  private async pollKernelState(fd: number, attempt: number): Promise<void> {
    for (let i = 0; i < 20; i++) {
      await this.sleep(1000);
      if (this.destroying) {
        return;
      }
      const st: number = this.api.sbState();
      if (st === 2) {
        this.onKernelRunning();
        return;
      }
      if (st === 3) {
        const err: string = this.api.sbLastError();
        this.log('kernel start failed (attempt ' + attempt + '): ' + err);
        if (attempt < 2) {
          this.api.sbStop();
          // 失败后 sing-box 可能已 close 掉 tun fd，fd 号会被日志/原子写复用；
          // 复用同一个 fd 再启动会读错对象。销毁连接、重建拿新 fd，并把 attempt 传下去。
          this.dropConnection(this.connection);
          setTimeout(() => {
            this.openConnection(attempt + 1);
          }, 1500 + attempt * 1500);
        } else {
          this.fail('内核启动失败：' + err);
        }
        return;
      }
    }
    // 20 秒都没进 running：可能只是卡在初始化，也可能马上就好；统一收掉，避免留下“偷偷在跑”的内核
    try {
      this.api.sbStop();
    } catch (e) {
      this.log('sbStop on timeout failed: ' + (e as Error).message);
    }
    this.fail('内核启动超时');
  }

  private onKernelRunning(): void {
    // 新会话第一轮必须重写状态文件（旧值可能是上个会话留下的）
    this.lastTrafficText = '';
    this.lastProxiesText = '';
    this.phase = VPN_PHASE_RUNNING;
    this.since = Date.now();
    this.restarts = 0;
    this.lastError = '';
    this.writeStateNow();
    this.log('kernel state: running');
    this.startStatistics();
  }

  /** 启动失败：写心跳让界面立刻感知并收掉 VPN，不要再空转 */
  private fail(msg: string): void {
    if (this.destroying) {
      return;
    }
    // 走到这里时 VPN 接口通常已经建好、系统默认路由已指向 tun。
    // 只写 failed 不销毁连接的话，界面进程一旦被系统回收，设备会把全部流量
    // 灌进没人读的死 tun（表现为整机断网），tun fd 也要泄漏到下次 onDestroy。
    try {
      this.api.sbStop();
    } catch (e) {
      this.log('sbStop in fail failed: ' + (e as Error).message);
    }
    this.dropConnection(this.connection);
    this.phase = VPN_PHASE_FAILED;
    this.lastError = msg;
    this.restarts++;
    this.writeStateNow();
    this.log('FAILED: ' + msg);
  }

  /** 运行后内核意外停止：只能上报，让界面重建整个 VPN 会话（fd 可能已失效，不能原地重启） */
  private healthCheck(): void {
    if (this.destroying || this.phase !== VPN_PHASE_RUNNING) {
      return;
    }
    try {
      const st: number = this.api.sbState();
      if (st !== 2) {
        this.log('kernel lost while running, state=' + st);
        // 复用 fail()：它会 sbStop + 销毁 VpnConnection。
        // 只置 phase 不销毁连接时，界面进程被回收后整机流量会灌进死 tun。
        this.fail('内核意外停止 (state=' + st + ')');
      }
    } catch (e) {
      // 忽略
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
        const now: string = this.api.sbRecaptureNet();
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

    // 这里不再挂「运行期每 30s 裁日志」的定时器：内核以 O_APPEND 持有 kernel.log 的 fd，
    // 运行中做「.tmp + rename」覆盖会让内核继续写旧 inode，日志表现为「回退/消失」。
    // 裁剪改到 onDestroy 里「停止内核后一次」，启动前那一次由 trimKernelLogs 负责。
  }

  /**
   * 裁剪内核日志。只在内核未运行时生效：running 由调用方传真实状态，
   * 运行中一律直接返回、不写盘（原因见 trimRuntimeLog 的注释）。
   */
  private trimRuntimeLogs(running: boolean): void {
    trimRuntimeLog(this.dirPath + '/kernel.log', 4 * 1024 * 1024, 512 * 1024, running);
    trimRuntimeLog(this.dirPath + '/go-stderr.log', 1024 * 1024, 128 * 1024, running);
  }

  private statsTick(): void {
    if (this.phase !== VPN_PHASE_RUNNING && this.phase !== VPN_PHASE_STARTING) {
      return;
    }
    this.statsSeq = (this.statsSeq + 1) % 300;
    // 后台时 1s -> 5s，避免「每秒一次 HTTP + 落盘」被系统当成高耗电应用
    if (isUiBackground(this.filesPath) && this.statsSeq % 5 !== 0) {
      return;
    }
    // 内核卡顿导致上一次请求超过 1 秒时，不要把新请求继续堆上去
    if (this.statsInFlight) {
      return;
    }
    this.statsInFlight = true;
    let client: http.HttpRequest | null = null;
    try {
      client = http.createHttp();
      const req: http.HttpRequest = client;
      req.request(this.clashApiBase + '/connections', {
        method: http.RequestMethod.GET,
        connectTimeout: 2000,
        readTimeout: 2000,
        // 不声明 STRING 时二进制响应会 toString() 成 "[object ArrayBuffer]" 并写进 traffic.json
        expectDataType: http.HttpDataType.STRING
      }).then((resp) => {
        if (resp.responseCode === 200) {
          let text: string = resp.result.toString();
          // 顺手把扩展进程里的 goroutine 数、真实 RSS 并进 traffic.json
          try {
            if (text.indexOf('"goroutines"') < 0 && text.trimStart().startsWith('{')) {
              const st: string = this.api.sbStats();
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
            this.lastTrafficText = text;
            writeTextAtomic(this.dirPath + '/traffic.json', text);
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
    let client: http.HttpRequest | null = null;
    try {
      client = http.createHttp();
      const req: http.HttpRequest = client;
      req.request(this.clashApiBase + '/proxies', {
        method: http.RequestMethod.GET,
        connectTimeout: 2000,
        readTimeout: 2000,
        // 同上：proxies.json 被写成垃圾会让界面的延迟/分组全部失效
        expectDataType: http.HttpDataType.STRING
      }).then((resp) => {
        if (resp.responseCode === 200) {
          const body: string = resp.result.toString();
          let missing: boolean = false;
          try {
            missing = !fs.accessSync(this.dirPath + '/proxies.json');
          } catch (e) {
            missing = true;
          }
          if (body !== this.lastProxiesText || missing) {
            this.lastProxiesText = body;
            writeTextAtomic(this.dirPath + '/proxies.json', body);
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

  private lastNet: string = '';

  private addTimer(id: number): void {
    this.timers.push(id);
  }

  private clearTimers(): void {
    for (let i = 0; i < this.timers.length; i++) {
      try {
        clearInterval(this.timers[i]);
      } catch (e) {
        // 忽略
      }
    }
    this.timers = [];
  }

  private writeStateNow(): void {
    if (this.dirPath.length === 0) {
      return;
    }
    try {
      writeVpnState(this.dirPath, this.phase, this.api.sbState(), this.restarts, this.since, this.lastError);
    } catch (e) {
      // 心跳失败不影响 VPN
    }
  }

  private sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, ms);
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
        fs.writeSync(file.fd, line);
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
