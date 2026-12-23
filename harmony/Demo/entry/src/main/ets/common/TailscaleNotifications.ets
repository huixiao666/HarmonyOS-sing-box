import { tailscaleNotificationsEnabled } from './TailscaleNotificationPreferences';
import { notificationManager } from '@kit.NotificationKit';
import { common, wantAgent } from '@kit.AbilityKit';
import { TailscaleClient, TailscaleEndpoint, TailscaleJob } from './TailscaleClient';
import { getActiveKernel, kernelDir } from './KernelConfig';
import { isUiBackground, readVpnState } from './VpnState';

function notificationID(key: string): number {
  let value: number = 0;
  for (let i = 0; i < key.length; i++) { value = (value * 31 + key.charCodeAt(i)) & 0x7fffffff; }
  return value || 1;
}
export class TailscaleNotifications {
  onActivity: () => void = () => {};
  private rootDirectory: string = '';
  private epoch: number = 0;
  private vpnOwner: boolean = false;
  private directory: string = '';
  private client: TailscaleClient = new TailscaleClient('');
  private timer: number = -1;
  private inFlight: boolean = false;
  private disabledNotificationsCleared: boolean = false;
  private seen: Map<string, string> = new Map();
  startAuto(root: string): void { this.start(kernelDir(root, getActiveKernel(root))); this.rootDirectory = root; }
  start(directory: string, vpnOwner: boolean = false): void {
    this.vpnOwner = vpnOwner;
    this.stop(); this.rootDirectory = ''; this.directory = directory; this.client = new TailscaleClient(directory);
    this.timer = setInterval(() => { this.tick(); }, 2000);
  }
  private async cancelSeen(): Promise<void> {
    const keys: string[] = Array.from(this.seen.keys());
    this.seen.clear();
    for (const key of keys) {
      try { await notificationManager.cancel(this.id(key)); } catch (_) {}
    }
  }
  stop(clearNotifications: boolean = false): void {
    this.epoch++; clearInterval(this.timer); this.timer = -1;
    const keys: string[] = Array.from(this.seen.keys());
    this.seen.clear();
    if (clearNotifications) {
      for (const key of keys) {
        try { notificationManager.cancel(this.id(key)).catch(() => {}); } catch (_) {}
      }
    }
  }
  private id(key: string): number { return notificationID(this.directory + '|' + key); }
  private changed(key: string, value: string): boolean {
    if (this.seen.get(key) === value) { return false; }
    this.seen.set(key, value); return true;
  }
  private async publish(key: string, tag: string, title: string, text: string, page: string, jobID: string = '', ongoing: boolean = false): Promise<void> {
    const epoch: number = this.epoch;
    if (!tailscaleNotificationsEnabled(this.directory) || !await notificationManager.isNotificationEnabled() || this.timer < 0) { return; }
    const agent = await wantAgent.getWantAgent({
      wants: [{ bundleName: 'com.singuedene.singbox', abilityName: 'EntryAbility', parameters: { tailscaleTag: tag, tailscalePage: page, tailscaleJobID: jobID, tailscaleRemote: this.directory.endsWith('/remote-control') ? 'true' : 'false' } }],
      actionType: wantAgent.OperationType.START_ABILITY, requestCode: this.id(key), actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    });
    const request: notificationManager.NotificationRequest = {
      id: this.id(key), groupName: 'tailscale', isOngoing: ongoing, isAlertOnce: ongoing,
      // 【鸿蒙 7.0 / API 26 变更】旧字段已废弃，必须用新字段：
      //   slotType     → notificationSlotType    (deprecated since 11)
      //   contentType  → notificationContentType (deprecated since 11)
      // 新字段的类型都来自 @ohos.notificationManager（@kit.NotificationKit 已聚合），
      // 所以不再需要 import 整包废弃的 @ohos.notification。
      notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: { title: title, text: text }
      },
      wantAgent: agent
    };
    if (ongoing && jobID) {
      const stop = await wantAgent.getWantAgent({
        wants: [{ bundleName: 'com.singuedene.singbox', abilityName: 'EntryAbility', parameters: { tailscaleTag: tag, tailscalePage: 'cancel', tailscaleJobID: jobID, tailscaleRemote: this.directory.endsWith('/remote-control') ? 'true' : 'false' } }],
        actionType: wantAgent.OperationType.START_ABILITY, requestCode: this.id(key + '-cancel'), actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      request.actionButtons = [{ title: '停止', wantAgent: stop }];
    }
    if (epoch === this.epoch && this.timer >= 0 && tailscaleNotificationsEnabled(this.directory)) { await notificationManager.publish(request); }
  }
  private async applyNotificationPreference(): Promise<boolean> {
    const enabled: boolean = tailscaleNotificationsEnabled(this.directory);
    if (enabled) { this.disabledNotificationsCleared = false; return true; }
    this.seen.clear();
    if (!this.disabledNotificationsCleared) {
      try {
        const active: notificationManager.NotificationRequest[] = await notificationManager.getActiveNotifications();
        for (const request of active) {
          if (request.groupName === 'tailscale' && request.id !== undefined) { try { await notificationManager.cancel(request.id); } catch (_) {} }
        }
        this.disabledNotificationsCleared = true;
      } catch (_) { /* Notification permission failures must not stop local badges/status. */ }
    }
    return false;
  }
  async tick(): Promise<void> {
    if (this.inFlight || !this.directory) { return; }
    this.inFlight = true;
    // status 是否已成功取得并提交到 AppStorage（Busy/Badge）。之后的「通知发布」失败（撤回通知权限、
    // WantAgent 请求拒绝等）属于次要故障，不能把已成功的任务忙碌状态/角标清空：旧实现统一 catch 复位为
    // Busy=false、角标 ''，入口据此可能提前结束长时任务，界面角标也一直为空。
    let statusLoaded: boolean = false;
    try {
      if (this.rootDirectory) {
        const directory: string = kernelDir(this.rootDirectory, getActiveKernel(this.rootDirectory));
        if (directory !== this.directory) { this.directory = directory; this.client = new TailscaleClient(directory); this.seen.clear(); }
      }
      const notificationsEnabled: boolean = await this.applyNotificationPreference();
      if (!this.client.available()) {
        // 服务已停止时把本实例发布过的 Tailscale 通知一并撤回，避免「正在发送」等常驻通知留在通知栏。
        await this.cancelSeen();
        AppStorage.setOrCreate(this.directory.endsWith('/remote-control') ? 'tailscaleRemoteBadge' : 'tailscaleLocalBadge', '');
        AppStorage.setOrCreate(this.directory.endsWith('/remote-control') ? 'tailscaleRemoteBusy' : 'tailscaleLocalBusy', false);
        this.onActivity(); return;
      }
      const vpn = readVpnState(this.directory);
      const epoch: number = this.epoch;
      const result = await this.client.call('status');
      if (epoch !== this.epoch) { return; }
      statusLoaded = true;
      this.onActivity();
      const failed: boolean = (result.Jobs ?? []).some((job: TailscaleJob) => job.Kind === 'send' && !!job.Error && job.Error !== 'Cancelled');
      const count: number = (result.Endpoints ?? []).reduce((sum: number, endpoint: TailscaleEndpoint) => sum + (endpoint.UnreadFileCount ?? 0), 0);
      AppStorage.setOrCreate(this.directory.endsWith('/remote-control') ? 'tailscaleRemoteBadge' : 'tailscaleLocalBadge', failed ? '!' : count > 0 ? count.toString() : '');
      if (!notificationsEnabled || !await notificationManager.isNotificationEnabled()) { this.seen.clear(); return; }
      if (!this.vpnOwner && vpn?.phase === 'running' && Date.now() - vpn.ts < 6000) { return; }
      for (const endpoint of result.Endpoints ?? []) { await this.endpoint(endpoint); }
      for (const job of result.Jobs ?? []) { await this.job(job); }
    } catch (_) {
      if (!statusLoaded) {
        AppStorage.setOrCreate(this.directory.endsWith('/remote-control') ? 'tailscaleRemoteBusy' : 'tailscaleLocalBusy', false);
        AppStorage.setOrCreate(this.directory.endsWith('/remote-control') ? 'tailscaleRemoteBadge' : 'tailscaleLocalBadge', '');
      }
      this.onActivity();
    } finally { this.inFlight = false; }
  }
  private async endpoint(endpoint: TailscaleEndpoint): Promise<void> {
    if (endpoint.AuthURL && this.changed(endpoint.Tag + '-auth', this.id(endpoint.AuthURL).toString())) {
      await this.publish(endpoint.Tag + '-auth', endpoint.Tag, 'Tailscale 需要登录', '打开应用完成 ' + endpoint.Tag + ' 的认证', 'auth');
    }
    if (!endpoint.AuthURL) {
      this.seen.delete(endpoint.Tag + '-auth');
      try { await notificationManager.cancel(this.id(endpoint.Tag + '-auth')); } catch (_) {}
    }
    if (endpoint.BackendState === 'NeedsMachineAuth' && this.changed(endpoint.Tag + '-approval', 'pending')) { await this.publish(endpoint.Tag + '-approval', endpoint.Tag, 'Tailscale 等待批准', '请在控制台批准此设备', 'auth'); }
    if (endpoint.BackendState !== 'NeedsMachineAuth') { this.seen.delete(endpoint.Tag + '-approval'); try { await notificationManager.cancel(this.id(endpoint.Tag + '-approval')); } catch (_) {} }
    const count: number = endpoint.UnreadFileCount ?? 0;
    if (count > 0 && this.changed(endpoint.Tag + '-inbox', count.toString())) {
      await this.publish(endpoint.Tag + '-inbox', endpoint.Tag, 'Taildrop 收到文件', count.toString() + ' 个未读文件', 'inbox');
    }
    if (count === 0) {
      this.seen.delete(endpoint.Tag + '-inbox');
      try { await notificationManager.cancel(this.id(endpoint.Tag + '-inbox')); } catch (_) {}
    }
    if (endpoint.ReceivingFileCount > 0 && this.changed(endpoint.Tag + '-receiving', endpoint.ReceivingFileCount.toString())) {
      await this.publish(endpoint.Tag + '-receiving', endpoint.Tag, 'Taildrop 正在接收', endpoint.ReceivingFileCount.toString() + ' 个文件', 'inbox');
    }
    if (!endpoint.ReceivingFileCount) { this.seen.delete(endpoint.Tag + '-receiving'); try { await notificationManager.cancel(this.id(endpoint.Tag + '-receiving')); } catch (_) {} }
  }
  private async job(job: TailscaleJob): Promise<void> {
    if (job.Kind === 'send') {
      const progress: number = job.Size > 0 ? Math.floor(job.Progress / job.Size * 100) : 0;
      const state: string = job.Phase + '-' + job.Done.toString() + '-' + Math.floor(progress / 10).toString();
      if (this.changed(job.ID, state)) {
        const fault: string = job.Error === 'Cancelled' ? '已取消' : job.Error;
        await this.publish(job.ID, job.Tag, job.Done ? job.Error === 'Cancelled' ? 'Taildrop 已取消' : job.Error ? 'Taildrop 发送失败' : 'Taildrop 已发送' : 'Taildrop 正在发送',
          job.Name + ' → ' + job.PeerName + ' · ' + (fault || progress.toString() + '%'), 'inbox', job.ID, !job.Done);
      }
    }
    if (job.Kind === 'ssh' && job.NoticeSerial > 0) {
      // 只有「确实要发布」时才把 serial 记进 seen。旧顺序先 changed() 记账再判断是否前台可见：
      // 用户正在前台看着终端时条件为假、不发通知，但 serial 已记为已见；随后切到后台，changed() 永远为 false，
      // 这条 SSH 通知永远不会再提醒。语义是「用户没看到的才提醒」，不是「首次出现时若没看就永久丢弃」。
      const root: string = this.directory.split('/remote-control')[0].substring(0, this.directory.split('/remote-control')[0].lastIndexOf('/'));
      if ((isUiBackground(root) || Date.now() - (job.LastViewedAt ?? 0) > 3000) &&
        this.changed(job.ID + '-notice', job.NoticeSerial.toString())) {
        await this.publish(job.ID + '-notice', job.Tag, job.Name, job.Notice, 'terminals', job.ID);
      }
    }
    if (job.Kind === 'ssh' && job.Done) {
      const local: string = this.directory.split('/remote-control')[0];
      const root: string = local.substring(0, local.lastIndexOf('/'));
      // 与 NoticeSerial 同理：先判断前台可见性再记 changed，避免前台结束时把“已提醒”记账，
      // 用户切到后台后退出通知永远不再发布。
      if (isUiBackground(root) && this.changed(job.ID + '-exit', 'done')) {
        await this.publish(job.ID, job.Tag, 'SSH 会话已结束', job.Name + ' · ' + (job.Error || 'exit ' + job.ExitCode.toString()), 'terminals', job.ID);
      }
    }
  }
}

export const remoteTailscaleNotifications: TailscaleNotifications = new TailscaleNotifications();
