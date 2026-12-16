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
  stop(): void { this.epoch++; clearInterval(this.timer); this.timer = -1; this.seen.clear(); }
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
    try {
      if (this.rootDirectory) {
        const directory: string = kernelDir(this.rootDirectory, getActiveKernel(this.rootDirectory));
        if (directory !== this.directory) { this.directory = directory; this.client = new TailscaleClient(directory); this.seen.clear(); }
      }
      const notificationsEnabled: boolean = await this.applyNotificationPreference();
      if (!this.client.available()) {
        AppStorage.setOrCreate(this.directory.endsWith('/remote-control') ? 'tailscaleRemoteBadge' : 'tailscaleLocalBadge', '');
        AppStorage.setOrCreate(this.directory.endsWith('/remote-control') ? 'tailscaleRemoteBusy' : 'tailscaleLocalBusy', false);
        this.onActivity(); return;
      }
      const vpn = readVpnState(this.directory);
      const epoch: number = this.epoch;
      const result = await this.client.call('status');
      if (epoch !== this.epoch) { return; }
      this.onActivity();
      const failed: boolean = (result.Jobs ?? []).some((job: TailscaleJob) => job.Kind === 'send' && !!job.Error && job.Error !== 'Cancelled');
      const count: number = (result.Endpoints ?? []).reduce((sum: number, endpoint: TailscaleEndpoint) => sum + (endpoint.UnreadFileCount ?? 0), 0);
      AppStorage.setOrCreate(this.directory.endsWith('/remote-control') ? 'tailscaleRemoteBadge' : 'tailscaleLocalBadge', failed ? '!' : count > 0 ? count.toString() : '');
      if (!notificationsEnabled || !await notificationManager.isNotificationEnabled()) { this.seen.clear(); return; }
      if (!this.vpnOwner && vpn?.phase === 'running' && Date.now() - vpn.ts < 6000) { return; }
      for (const endpoint of result.Endpoints ?? []) { await this.endpoint(endpoint); }
      for (const job of result.Jobs ?? []) { await this.job(job); }
    } catch (_) {
      AppStorage.setOrCreate(this.directory.endsWith('/remote-control') ? 'tailscaleRemoteBusy' : 'tailscaleLocalBusy', false);
      AppStorage.setOrCreate(this.directory.endsWith('/remote-control') ? 'tailscaleRemoteBadge' : 'tailscaleLocalBadge', '');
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
        await this.publish(job.ID, job.Tag, job.Done ? job.Error === 'Cancelled' ? 'Taildrop 已取消' : job.Error ? 'Taildrop 发送失败' : 'Taildrop 已发送' : 'Taildrop 正在发送',
          job.Name + ' → ' + job.PeerName + ' · ' + (job.Error || progress.toString() + '%'), 'inbox', job.ID, !job.Done);
      }
    }
    if (job.Kind === 'ssh' && job.NoticeSerial > 0 && this.changed(job.ID + '-notice', job.NoticeSerial.toString())) {
      const root: string = this.directory.split('/remote-control')[0].substring(0, this.directory.split('/remote-control')[0].lastIndexOf('/'));
      if (isUiBackground(root) || Date.now() - (job.LastViewedAt ?? 0) > 3000) { await this.publish(job.ID + '-notice', job.Tag, job.Name, job.Notice, 'terminals', job.ID); }
    }
    if (job.Kind === 'ssh' && job.Done && this.changed(job.ID + '-exit', 'done')) {
      const local: string = this.directory.split('/remote-control')[0];
      const root: string = local.substring(0, local.lastIndexOf('/'));
      if (isUiBackground(root)) { await this.publish(job.ID, job.Tag, 'SSH 会话已结束', job.Name + ' · ' + (job.Error || 'exit ' + job.ExitCode.toString()), 'terminals', job.ID); }
    }
  }
}

export const remoteTailscaleNotifications: TailscaleNotifications = new TailscaleNotifications();
