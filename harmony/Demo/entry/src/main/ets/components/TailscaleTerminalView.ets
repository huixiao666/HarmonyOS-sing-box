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
    this.bridge.onReady = () => { this.ready = true; this.configure(); this.resumePolling(); };
    this.bridge.onInput = (data: string) => { this.send(data); };
    this.bridge.onResize = (columns: number, rows: number) => { this.resize(columns, rows); };
    this.bridge.onTitle = (title: string) => { this.terminalTitle = title; };
    this.bridge.onURL = (url: string) => { this.openURL(url); };
    // 定时器只在 active && ready 后由 resumePolling 启动：页面就绪前用户切走再切回时，
    // activeChanged 曾因 ready=false 拒绝启动，而旧 onReady 只 poll 一次不拉定时器，输出从此停更。
    this.resumePolling();
  }
  aboutToDisappear(): void { this.alive = false; this.epoch++; clearInterval(this.timer); this.timer = -1; }
  private activeChanged(): void {
    this.epoch++;
    if (this.active) { this.resumePolling(); }
    else if (this.timer >= 0) { clearInterval(this.timer); this.timer = -1; }
  }
  private resumePolling(): void {
    if (!this.alive || !this.active || !this.ready || this.timer >= 0 || this.phase === 'finished') { return; }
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
          // 写入目标始终是本会话自己的 WebView：隐藏（active=false）只是被 switched away，Web 仍存活。
          // 旧实现要求 this.active，若 runJavaScript 执行期间用户切到别的会话（activeChanged 使 epoch 变化），
          // 数据已成功喂进 xterm 却提前返回、outputOffset 未推进；切回后同一段 Offset 再次 feed → 终端输出重复。
          // 这里只在销毁（alive=false）时放弃，隐藏不阻断本会话的偏移推进。
          if (this.alive) {
            await this.controller.runJavaScript('window.feed(' + JSON.stringify(state.Output) + ')');
          }
        });
      }
      await pending;
      // 数据已经喂进本实例自己的 xterm（隐藏 ≠ 销毁），必须把 outputOffset 推进到 OutputEnd；
      // 若因 !active/epoch 变化在此返回，切回时 resumePolling 会以同一 Offset 重新拉取并再次 feed → 重复输出。
      // 并发安全：polling 标志保证隐藏期间不会另起一轮；恢复后的新轮次会等本轮 polling=false 才发出，
      // 读到的是这里已推进的偏移。只有实例销毁（alive=false）才放弃提交。
      if (!this.alive) { return; }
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
        // 会话已结束且尾输出已取完：停掉 300ms 轮询，旧实现保持终端页打开就永久发 job IPC 耗电。
        if (this.timer >= 0) {
          clearInterval(this.timer);
          this.timer = -1;
        }
      }
    } catch (e) { if (this.alive && this.active && epoch === this.epoch) { this.banner = (e as Error).message; } }
    finally { this.polling = false; }
  }
  private send(data: string): void {
    if (data.length === 0) { return; }
    // data 是浏览器端对 UTF-8 输入做 base64 后的整段文本：粘贴大段内容时一次
    // ssh-input 可能超过 Go 端 tailscaleChunkSize=64KiB 上限，整次输入被拒且丢失。
    // base64 每 4 个字符代表 3 字节，按 4 的倍数切块（<=65535 字节）并沿 writes 链保序发送。
    const maxChars: number = Math.floor(64 * 1024 / 3) * 4;
    const chunks: string[] = [];
    for (let i = 0; i < data.length; i += maxChars) {
      chunks.push(data.substring(i, Math.min(data.length, i + maxChars)));
    }
    this.writes = this.writes.then(async () => {
      for (let c = 0; c < chunks.length; c++) {
        let sent: boolean = false;
        let busyRetries: number = 0;
        while (!sent) {
          if (this.alive === false || this.phase === 'finished') { return; }
          const request: TailscaleRequest = new TailscaleRequest();
          request.Tag = this.job.Tag; request.JobID = this.job.ID; request.Data = chunks[c];
          try {
            await this.client.call('ssh-input', request);
            sent = true;
          } catch (e) {
            const message: string = (e as Error).message ?? '';
            // Go 侧 job.input 是容量 32 的队列；慢链路/大段粘贴时返回可重试的 busy。
            // 旧实现直接放弃整条 writes 链，当前块与后续块全部丢失。只在明确 busy 时
            // 有界退避重试，其它协议/会话错误立即上报；销毁或会话结束则停止重试。
            if (message.indexOf('Terminal input is busy') < 0 || busyRetries >= 120) { throw e as Error; }
            busyRetries++;
            await new Promise<void>((resolve: () => void) => {
              setTimeout(resolve, Math.min(300, 50 + busyRetries * 25));
            });
          }
        }
      }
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
    // 复制是 onClick 直接调用的 async：runJavaScript/pasteboard 都可能 reject，
    // 不捕获会变成未处理的 Promise 拒绝（页面无提示、日志里一条 unhandled rejection）。
    try {
      const result: string = await this.controller.runJavaScript('window.copySelection()');
      let text: string = result;
      try { text = JSON.parse(result) as string; } catch (_) {}
      if (typeof text !== 'string' || text.length === 0) { toast('没有选中内容'); return; }
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
      toast('已复制');
    } catch (e) { toast('复制失败：' + (e as Error).message); }
  }
  private async paste(): Promise<void> {
    try {
      const data = await pasteboard.getSystemPasteboard().getData();
      const text: string = data.getPrimaryText();
      if (typeof text !== 'string' || text.length === 0) { toast('剪贴板没有文本'); return; }
      await this.controller.runJavaScript('window.pasteText(' + JSON.stringify(text) + ')');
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
