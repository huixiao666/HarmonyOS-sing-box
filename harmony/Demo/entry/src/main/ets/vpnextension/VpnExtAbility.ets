import { VpnExtensionAbility, VpnExtensionContext, vpnExtension } from '@kit.NetworkKit';
import { Want } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { hidebug } from '@kit.PerformanceAnalysisKit';
import { http } from '@kit.NetworkKit';
import nativeProbe from 'libentry.so';
import officialProbe from 'libkernel_official.so';
import { prepareKernelConfig, trimKernelLogs, withKernelLog, VPN_ACTIVE_NAME, getActiveKernel, kernelDir, KERNEL_OFFICIAL, KernelApi, fixLegacyPaths } from '../common/KernelConfig';

const LOG_NAME: string = 'vpn-test.log';

export default class VpnExtAbility extends VpnExtensionAbility {
  private connection: vpnExtension.VpnConnection | null = null;
  private memPssKb: number = 0;
  private memRssKb: number = 0;

  /** 当前内核的数据目录（files/ref1nd 或 files/official） */
  private dir(): string {
    const ctx: VpnExtensionContext = this.context;
    return kernelDir(ctx.filesDir, getActiveKernel(ctx.filesDir));
  }

  /** 当前选择的内核模块 */
  private isOfficial(): boolean {
    const ctx: VpnExtensionContext = this.context;
    return getActiveKernel(ctx.filesDir) === KERNEL_OFFICIAL;
  }

  onCreate(want: Want): void {
    this.log('VpnExtAbility onCreate');
    try {
      const rc: number = this.kb().sbCaptureNet();
      this.log('capture default net rc=' + rc);
      // 优先抓「非 VPN 接口」的物理网络
      this.log('physical net: ' + this.kb().sbRecaptureNet());
    } catch (e) {
      this.log('capture net failed: ' + (e as Error).message);
    }
    try {
      const ctx: VpnExtensionContext = this.context;
      this.connection = vpnExtension.createVpnConnection(ctx);
      this.log('connection created, calling create()');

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
        mtu: 1400,
        isBlocking: false
      };

      this.connection.create(config).then(async (fd: number) => {
        this.log('vpn created, fd=' + fd);
        // 关键：先让本进程（内核）的出站流量绕过 VPN，否则会回环导致全断网。
        // 必须等 protectProcessNet 完成再启动内核：内核一起来就会做出站连接（订阅下载/节点测速），
        // 抢在保护生效前建立的 socket 会再次进入 tun，形成「节点IP → direct → 又变 inbound」的自环。
        const conn = this.connection;
        if (conn !== null) {
          try {
            await conn.protectProcessNet();
            this.log('protectProcessNet ok');
          } catch (e) {
            this.log('protectProcessNet failed: ' + JSON.stringify(e as Object));
          }
        }
        this.startKernelWithTun(fd);
      }).catch((e: Object) => {
        this.log('create failed: ' + JSON.stringify(e));
      });
    } catch (e) {
      this.log('onCreate exception: ' + (e as Error).message);
    }
  }

  onDestroy(): void {
    this.log('VpnExtAbility onDestroy');
    if (this.connection !== null) {
      this.connection.destroy().then(() => {
        this.log('vpn destroyed');
      }).catch((e: Object) => {
        this.log('destroy failed: ' + JSON.stringify(e));
      });
    }
  }

  private startKernelWithTun(fd: number): void {
    this.log('enter startKernelWithTun, fd=' + fd);
    try {
      const ctx: VpnExtensionContext = this.context;
      fixLegacyPaths(this.dir());
      prepareKernelConfig(this.dir(), ctx.resourceManager);
      // 优先用界面按「当前配置」派生的 vpn-active.json（切配置/订阅都能生效），
      // 没有时退回随包的 vpn-config.json。
      const activePath: string = this.dir() + '/' + VPN_ACTIVE_NAME;
      const fallbackPath: string = this.dir() + '/vpn-config.json';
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
      configText = withKernelLog(configText, this.dir());
      trimKernelLogs(this.dir());
      this.log('starting kernel with tun fd ' + fd);
      this.kb().sbSetLogDir(this.dir());
      this.log('probe tun: ' + this.kb().sbProbeTun(fd));
      const result: string = this.kb().sbStart(configText);
      this.log('sbStart => ' + (result === '' ? 'ok(async)' : result));
      this.startNetRefresh();
      this.startStatsWriter();
      this.startProxySnapshot();
      this.pollKernelState();
    } catch (e) {
      this.log('startKernelWithTun failed: ' + (e as Error).message);
    }
  }

  /** 切网（Wi-Fi / 蜂窝）后重新抓物理网络，否则绑到旧 NetHandle 的出站会静默超时 */
  private startNetRefresh(): void {
    let last: string = '';
    setInterval(() => {
      try {
        const now: string = this.kb().sbRecaptureNet();
        if (now !== last) {
          last = now;
          this.log('physical net update: ' + now);
        }
      } catch (e) {
        // 忽略
      }
    }, 5000);
  }

  private startStatsWriter(): void {
    // 内存采样单独走异步接口，别在每秒的 HTTP 回调里做 smaps 读取（很慢，会拖垮连接/日志刷新）
    setInterval(() => {
      hidebug.getAppNativeMemInfoAsync().then((info) => {
        this.memPssKb = Number(info.pss);
        this.memRssKb = Number(info.rss);
      }).catch(() => {
        // 拿不到就保持旧值
      });
    }, 5000);
    setInterval(() => {
      try {
        const client = http.createHttp();
        client.request('http://127.0.0.1:9090/connections', {
          method: http.RequestMethod.GET,
          connectTimeout: 2000,
          readTimeout: 2000
        }).then((resp) => {
          if (resp.responseCode === 200) {
            let text: string = resp.result.toString();
            // 顺手把扩展进程里的 goroutine 数、真实 RSS 并进 traffic.json
            try {
              if (text.indexOf('"goroutines"') < 0 && text.trimStart().startsWith('{')) {
                const st: string = this.kb().sbStats();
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
            const file = fs.openSync(this.dir() + '/traffic.json',
              fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
            try {
              fs.writeSync(file.fd, text);
            } finally {
              fs.closeSync(file);
            }
          }
          client.destroy();
        }).catch(() => {
          client.destroy();
        });
      } catch (e) {
        // ignore
      }
    }, 1000);
  }

  /** 主进程读不到 127.0.0.1:9090（跨进程），由扩展把 /proxies 结果写到文件供界面显示延迟 */
  private startProxySnapshot(): void {
    setInterval(() => {
      const client = http.createHttp();
      client.request('http://127.0.0.1:9090/proxies', {
        method: http.RequestMethod.GET,
        connectTimeout: 2000,
        readTimeout: 2000
      }).then((resp) => {
        if (resp.responseCode === 200) {
          const f = fs.openSync(this.dir() + '/proxies.json',
            fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
          try {
            fs.writeSync(f.fd, resp.result.toString());
          } finally {
            fs.closeSync(f);
          }
        }
        client.destroy();
      }).catch(() => {
        client.destroy();
      });
    }, 3000);
  }
  private async pollKernelState(): Promise<void> {
    for (let i = 0; i < 25; i++) {
      await this.sleep(1000);
      const st: number = this.kb().sbState();
      if (st === 2) {
        this.log('kernel state: running');
        return;
      }
      if (st === 3) {
        this.log('kernel state: failed, ' + this.kb().sbLastError());
        return;
      }
    }
    this.log('kernel state still starting (state=' + this.kb().sbState() + '), last log: ' + this.kb().sbLastLog());
  }

  private sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, ms);
    });
  }

  /** 按当前选择取内核模块（两者 API 完全一致） */
  private kb(): KernelApi {
    const api: KernelApi = this.isOfficial() ?
      (officialProbe as KernelApi) : (nativeProbe as KernelApi);
    return api;
  }

  private log(text: string): void {
    hilog.info(0x0001, 'VpnExt', '%{public}s', text);
    try {
      const ctx: VpnExtensionContext = this.context;
      const path: string = this.dir() + '/' + LOG_NAME;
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
}
