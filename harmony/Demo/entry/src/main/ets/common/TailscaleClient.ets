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
    if (result.Error) { throw new Error(result.Error); }
    const busy: boolean = result.Busy ?? (result.Jobs ?? []).concat(result.Job ? [result.Job] : []).some((job: TailscaleJob) => !job.Done && (job.Kind === 'ssh' || job.Kind === 'send'));
    if (typeof result.Busy === 'boolean' || action === 'status' || busy) {
      AppStorage.setOrCreate(this.directory.endsWith('/remote-control') ? 'tailscaleRemoteBusy' : 'tailscaleLocalBusy', busy);
    }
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
