import { webview } from '@kit.ArkWeb';
import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { TailscaleClient, TailscaleJob, TailscaleRequest } from '../common/TailscaleClient';
import { loadTerminalPreferences, terminalRenderOptions } from '../common/TailscaleTerminal';
import { toast } from '../common/ClashApi';

class TerminalBridge {
  onInput: (data: string) => void = () => {};
  onResize: (columns: number, rows: number) => void = () => {};
  onReady: () => void = () => {};
  onTitle: (title: string) => void = () => {};
  onURL: (url: string) => void = () => {};
  input(data: string): void { this.onInput(data); }
  resize(columns: string, rows: string): void { this.onResize(Number(columns), Number(rows)); }
  ready(): void { this.onReady(); }
  title(value: string): void { this.onTitle(value); }
  openURL(value: string): void { this.onURL(value); }
}

@Component
export struct TailscaleTerminalView {
  @Prop directory: string = '';
  @Prop job: TailscaleJob;
  @Prop @Watch('activeChanged') active: boolean = true;
  @Prop preferencesDirectory: string = '';
  @StorageLink('tailscaleColorMode') @Watch('appearanceChanged') colorMode: number = -1;
  @State banner: string = '';
  @State viewError: string = '';
  @State phase: string = 'connecting';
  @State terminalTitle: string = '';
  private controller: webview.WebviewController = new webview.WebviewController();
  private bridge: TerminalBridge = new TerminalBridge();
  private client: TailscaleClient = new TailscaleClient('');
  private timer: number = -1;
  private outputOffset: number = 0;
  private ready: boolean = false;
  private polling: boolean = false;
  private epoch: number = 0;
  private alive: boolean = false;
  private writes: Promise<void> = Promise.resolve();
  aboutToAppear(): void {
    this.alive = true; this.client = new TailscaleClient(this.directory);
    this.bridge.onReady = () => { this.ready = true; this.configure(); this.poll(); };
    this.bridge.onInput = (data: string) => { this.send(data); };
    this.bridge.onResize = (columns: number, rows: number) => { this.resize(columns, rows); };
    this.bridge.onTitle = (title: string) => { this.terminalTitle = title; };
    this.bridge.onURL = (url: string) => { this.openURL(url); };
    this.timer = setInterval(() => { this.poll(); }, 300);
  }
  aboutToDisappear(): void { this.alive = false; this.epoch++; clearInterval(this.timer); this.timer = -1; }
  private activeChanged(): void {
    this.epoch++;
    if (this.active) { this.resumePolling(); }
    else if (this.timer >= 0) { clearInterval(this.timer); this.timer = -1; }
  }
  private resumePolling(): void {
    if (!this.alive || !this.active || !this.ready || this.timer >= 0) { return; }
    this.timer = setInterval(() => { this.poll(); }, 300);
    this.poll();
  }
  private syncSize(): void {
    this.controller.runJavaScript('window.syncSize && window.syncSize()').catch(() => {});
  }
  private async pageLoaded(): Promise<void> {
    try { await this.controller.runJavaScript('window.bootstrap()'); }
    catch (_) { this.viewError = '终端页面初始化失败，请关闭后重新打开会话'; }
  }
  private appearanceChanged(): void { if (this.ready) { this.configure(); } }
  private async configure(): Promise<void> {
    try {
      const dark: boolean = (this.colorMode >= 0 ? this.colorMode : (getContext(this) as common.UIAbilityContext).config.colorMode) === 0;
      const options = terminalRenderOptions(loadTerminalPreferences(this.preferencesDirectory || this.directory), dark);
      await this.controller.runJavaScript('window.configure(' + JSON.stringify(options) + ')');
    } catch (e) { toast((e as Error).message); }
  }
  private async poll(): Promise<void> {
    if (!this.alive || !this.active || !this.ready || this.polling) { return; }
    const epoch: number = this.epoch;
    this.polling = true;
    try {
      const request: TailscaleRequest = new TailscaleRequest(); request.Tag = this.job.Tag; request.JobID = this.job.ID; request.Offset = this.outputOffset;
      const snapshot = await this.client.call('job', request);
      if (!this.alive || !this.active || epoch !== this.epoch || !snapshot.Job) { return; }
      const state: TailscaleJob = snapshot.Job;
      const becameRunning: boolean = this.phase !== 'running' && state.Phase === 'running';
      this.phase = state.Phase; this.banner = state.Banner;
      let pending: Promise<void> = Promise.resolve();
      if (becameRunning) { this.syncSize(); }
      if (state.OutputStart > this.outputOffset) {
        // runJavaScript 返回 Promise<string>，这里只要执行完，显式丢弃返回值，
        // 否则 Promise<string> 与 Promise<void> 的链式类型对不上（ArkTS 静态检查会报错）。
        pending = pending.then(async (): Promise<void> => {
          await this.controller.runJavaScript('window.feed(' + JSON.stringify(new util.Base64Helper().encodeToStringSync(new util.TextEncoder().encodeInto('\r\n[较早输出已超出缓存]\r\n'))) + ')');
        });
      }
      if (state.Output) {
        pending = pending.then(async (): Promise<void> => {
          if (this.alive && this.active && epoch === this.epoch) {
            await this.controller.runJavaScript('window.feed(' + JSON.stringify(state.Output) + ')');
          }
        });
      }
      await pending;
      if (!this.alive || !this.active || epoch !== this.epoch) { return; }
      if (state.OutputEnd < this.outputOffset || state.OutputEnd < state.OutputStart) { throw new Error('终端输出偏移无效'); }
      if (state.OutputStart > this.outputOffset) {
        // Gap: a later tail was already drawn; do not replay its overlapping bytes.
        if (state.OutputEnd > state.OutputStart) { this.outputOffset = state.OutputStart; }
      }
      if (state.OutputEnd > this.outputOffset) { this.outputOffset = state.OutputEnd; }
      if (state.Done && !state.Output) {
        this.phase = 'finished';
        const exitStatus: string = state.Error && state.ExitCode === 0 && !state.Signal ? '' : ' · exit ' + state.ExitCode.toString() + (state.Signal ? ' · ' + state.Signal : '');
        this.banner = state.Banner + '\n' + (state.Error || '会话已结束') + exitStatus;
      }
    } catch (e) { if (this.alive && this.active && epoch === this.epoch) { this.banner = (e as Error).message; } }
    finally { this.polling = false; }
  }
  private send(data: string): void {
    this.writes = this.writes.then(async () => {
      const request: TailscaleRequest = new TailscaleRequest(); request.Tag = this.job.Tag; request.JobID = this.job.ID; request.Data = data;
      await this.client.call('ssh-input', request);
    }).catch((e: Error) => { this.banner = e.message; });
  }
  private async resize(columns: number, rows: number): Promise<void> {
    if (this.phase !== 'running') { return; }
    const request: TailscaleRequest = new TailscaleRequest(); request.Tag = this.job.Tag; request.JobID = this.job.ID; request.Columns = columns; request.Rows = rows;
    try { await this.client.call('ssh-resize', request); } catch (e) { this.banner = (e as Error).message; }
  }
  private openURL(url: string): void {
    if (!/^https?:\/\//i.test(url)) { return; }
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    ctx.startAbility({ action: 'ohos.want.action.viewData', uri: url }).catch(() => { toast('无法打开链接'); });
  }
  private async copy(): Promise<void> {
    const result: string = await this.controller.runJavaScript('window.copySelection()');
    let text: string = result;
    try { text = JSON.parse(result) as string; } catch (_) {}
    await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
  }
  private async paste(): Promise<void> {
    try {
      const data = await pasteboard.getSystemPasteboard().getData();
      await this.controller.runJavaScript('window.pasteText(' + JSON.stringify(data.getPrimaryText()) + ')');
    } catch (e) { toast((e as Error).message); }
  }
  build() {
    Column() {
      if (this.viewError) { Text(this.viewError).fontSize(13).fontColor($r('app.color.text')).maxLines(4) }
      if (this.banner) {
        Text(this.banner).fontSize(13).fontColor($r('app.color.text')).maxLines(5).copyOption(CopyOptions.LocalDevice).onClick(() => {
          const match: RegExpMatchArray | null = this.banner.match(/https?:\/\/\S+/);
          if (match) { this.openURL(match[0]); }
        })
      }
      Text(this.terminalTitle || this.job.Name).fontSize(13).width('100%').fontColor($r('app.color.text')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Row({ space: 8 }) {
        Button('复制').fontSize(13).height(32).borderRadius(8).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).padding({ left: 10, right: 10 }).onClick(() => { this.copy(); })
        Button('粘贴').fontSize(13).height(32).borderRadius(8).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).padding({ left: 10, right: 10 }).onClick(() => { this.paste(); })
        Button('Ctrl-C').fontSize(13).height(32).borderRadius(8).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).padding({ left: 10, right: 10 }).onClick(() => { this.send('Aw=='); })
        Button('Tab').fontSize(13).height(32).borderRadius(8).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).padding({ left: 10, right: 10 }).onClick(() => { this.send('CQ=='); })
      }.width('100%')
      Web({ src: $rawfile('terminal/index.html'), controller: this.controller })
        .javaScriptAccess(true).domStorageAccess(false).fileAccess(true)
        .javaScriptProxy({ object: this.bridge, name: 'tsBridge', methodList: ['input','resize','ready','title','openURL'], controller: this.controller })
        .onOverrideUrlLoading((request: WebResourceRequest) => { return !/^(resource:|file:|about:blank)/.test(request.getRequestUrl()); })
        .onPageEnd(() => { this.pageLoaded(); })
        .onErrorReceive((event: OnErrorReceiveEvent) => { this.viewError = '终端资源加载失败：' + event.error.getErrorInfo(); })
        .onConsole((event: OnConsoleEvent) => {
          if (event.message.getMessageLevel() === MessageLevel.Error) { this.viewError = '终端脚本错误：' + event.message.getMessage().slice(0, 180); }
          return false;
        })
        .layoutWeight(1).width('100%')
    }.width('100%').layoutWeight(1)
  }
}
