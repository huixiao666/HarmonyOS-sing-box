import { fileIo as fs } from '@kit.CoreFileKit';
// 第 33 轮：不再静态 import 'libentry.so'（会把整份 reF1nd 内核静态映射进任何引用本文件的进程，
// 包括只用官方内核的 :vpn 进程）；改为真正发起 Tailscale 请求时才动态加载。

export interface TailscalePeer {
  StableID: string; HostName: string; DNSName: string; OS: string;
  TailscaleIPs: string[]; SSHHostKeys: string[];
  Online: boolean; ExitNode: boolean; ExitNodeOption: boolean; ShareeNode: boolean;
  Expired: boolean; KeyExpiry: number; LastSeen: number; CanReceiveFiles: boolean;
}
export interface TailscaleUserGroup { UserID: number; DisplayName: string; LoginName: string; Peers: TailscalePeer[]; }
export interface TailscaleEndpoint {
  Tag: string; BackendState: string; AuthURL: string; KeyAuth: boolean; SupportsReauthenticate: boolean;
  NetworkName: string; MagicDNSSuffix: string; Self: TailscalePeer | null; ExitNode: TailscalePeer | null;
  UserGroups: TailscaleUserGroup[]; CanShareFiles: boolean; WaitingFileCount: number; ReceivingFileCount: number; UnreadFileCount: number;
}
export interface TailscalePing {
  LatencyMs: number; IsDirect: boolean; Endpoint: string; PeerRelay: string; DERPRegionCode: string; Error: string;
}
export interface TailscaleJob {
  ID: string; Tag: string; GroupID: string; Kind: string; Name: string; PeerName: string; PeerID: string;
  Username: string; TerminalType: string; Phase: string; Error: string; Banner: string; Done: boolean;
  Size: number; Progress: number; CreatedAt: number; ExitCode: number; Signal: string;
  Notice: string; NoticeSerial: number; LastViewedAt: number;
  Ping: TailscalePing | null; History: number[]; Output: string; OutputStart: number; OutputEnd: number;
}
export interface TaildropFile { Name: string; Size: number; SenderName: string; ModifiedAt: number; }
export interface TaildropReceiving { Name: string; Size: number; ReceivedBytes: number; SenderID: string; SenderName: string; }
export interface TaildropInbox { Files: TaildropFile[]; Receiving: TaildropReceiving[]; }
export interface TailscaleSnapshot {
  Generation: number; Ready: boolean; Busy?: boolean; Endpoints: TailscaleEndpoint[]; Error: string;
  Jobs: TailscaleJob[]; Job: TailscaleJob | null; Inbox: TaildropInbox | null; Data: string; Size: number; Offset: number;
}
export class TailscaleRequest {
  Action: string = '';
  Generation: number = 0;
  Tag: string = '';
  StableID: string = '';
  JobID: string = '';
  Name: string = '';
  SenderID: string = '';
  Data: string = '';
  Offset: number = 0;
  Size: number = 0;
  Username: string = '';
  TerminalType: string = '';
  Columns: number = 80;
  Rows: number = 24;
  GroupID: string = '';
}
export class TailscaleClient {
  directory: string;
  generation: number = 0;
  constructor(directory: string) { this.directory = directory; }
  available(): boolean { try { return fs.accessSync(this.directory + '/ts.sock'); } catch (_) { return false; } }
  async call(action: string, request: TailscaleRequest = new TailscaleRequest()): Promise<TailscaleSnapshot> {
    if (action !== 'status' && this.generation === 0) { await this.call('status'); }
    request.Action = action;
    request.Generation = this.generation;
    // 第 33 轮：懒加载（ArkTS 运行时会缓存模块命名空间，重复调用不会重复 dlopen）
    const ns: ESObject = await import('libentry.so');
    const probe: ESObject = ns.default;
    const result: TailscaleSnapshot = JSON.parse(await probe.tailscaleRequest(this.directory + '/ts.sock', JSON.stringify(request))) as TailscaleSnapshot;
    // 忙碌判断必须包含 download：TailscaleFiles.download 需要 UI 进程逐块 file-read，
    // 旧实现只统计 ssh/send，下载期间 AppStorage busy=false → EntryAbility 不申请/提前结束
    // 长时任务，下载中途切后台会被冻结，落盘半截文件且服务端 job 失去 file-close。
    // 以 jobs 快照自行计算（与原生端 Busy 字段做兜底），无需等待内核库重新编译即可生效。
    const jobs: TailscaleJob[] = (result.Jobs ?? []).concat(result.Job ? [result.Job] : []);
    const computedBusy: boolean = jobs.some((job: TailscaleJob) =>
      !job.Done && (job.Kind === 'ssh' || job.Kind === 'send' || job.Kind === 'download'));
    const busy: boolean = jobs.length > 0 ? computedBusy : result.Busy === true;
    const busyKey: string = this.directory.endsWith('/remote-control') ? 'tailscaleRemoteBusy' : 'tailscaleLocalBusy';
    if (action === 'status') {
      // 只有 status 带完整 Jobs 快照，可以准确置 true 或 false
      AppStorage.setOrCreate(busyKey, busy);
    } else if (busy) {
      // 非 status 响应（file-read/file-chunk/job-cancel 等）没有完整 Jobs，Go busy() 也只统计
      // ssh/send。旧实现拿它们的 Busy=false 直接把 AppStorage 清成 false，下载期间每块
      // file-read 都会覆盖 status 的 busy=true → 不申请长时任务、下载被冻结。
      AppStorage.setOrCreate(busyKey, true);
    }
    // Busy 已写入后再抛业务错误：服务端可能同时返回 Busy=true 与某个端点的 result.Error，
    // 旧顺序先 throw 会把正确的忙碌状态丢掉。
    if (result.Error) { throw new Error(result.Error); }
    if (action === 'status') { this.generation = result.Generation; }
    return result;
  }
}
export function tailscalePeerName(peer: TailscalePeer): string { return (peer.DNSName ?? '').split('.')[0] || peer.HostName; }

export class TailscaleRemoteTarget {
  directory: string = '';
  url: string = '';
  secret: string = '';
  active: boolean = false;
}
export const currentRemoteTarget: TailscaleRemoteTarget = new TailscaleRemoteTarget();
