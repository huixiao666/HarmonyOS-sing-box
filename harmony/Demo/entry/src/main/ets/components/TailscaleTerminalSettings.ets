import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { font } from '@kit.ArkUI';
import { TerminalPreferences, TERMINAL_THEMES, TerminalTheme, loadTerminalPreferences, saveTerminalPreferences, terminalRenderOptions, copyTerminalPreferences } from '../common/TailscaleTerminal';
import { toast } from '../common/ClashApi';

@Component
export struct TailscaleTerminalSettings {
  @Prop directory: string = '';
  @State preferences: TerminalPreferences = new TerminalPreferences();
  @State search: string = '';
  @State editMode: string = '';
  @State draft: string = '';
  @State systemFonts: string[] = [];
  aboutToAppear(): void {
    this.preferences = loadTerminalPreferences(this.directory);
    this.systemFonts = ['monospace'].concat(font.getSystemFontList());
  }
  private save(): boolean {
    try {
      terminalRenderOptions(this.preferences, false);
      terminalRenderOptions(this.preferences, true);
      saveTerminalPreferences(this.directory, this.preferences);
      this.preferences = copyTerminalPreferences(this.preferences);
      return true;
    } catch (e) {
      // 先改内存再校验/写盘的调用点（主题点选、字号增减、字体导入）在失败时若不回滚，
      // 界面会显示未落盘的新值，甚至下次保存把别的字段一并带错；统一回到磁盘上的已保存状态。
      this.preferences = loadTerminalPreferences(this.directory);
      toast((e as Error).message);
      return false;
    }
  }
  private async importFont(): Promise<void> {
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const view: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
      const uris: string[] = await view.select({ maxSelectNumber: 1, fileSuffixFilters: ['字体|.ttf,.otf,.woff,.woff2'] });
      if (uris.length === 0) { return; }
      // 与加载端 sanitize 的 64 个上限一致：超限导入的文件不会出现在偏好里，只会永远占空间。
      if (this.preferences.fonts.length >= 64) { throw new Error('自定义字体数量已达上限（64 个），请先删除部分字体'); }
      const source: fs.File = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      try {
        if (fs.statSync(source.fd).size > 32 * 1024 * 1024) { throw new Error('字体上限为 32 MiB'); }
        const folder: string = this.directory + '/terminal-fonts';
        try { fs.mkdirSync(folder); } catch (_) {}
        const sourceName: string = source.name && source.name.length > 0 ? source.name : 'font.bin';
        const path: string = folder + '/' + Date.now().toString() + '-' + sourceName.replace(/[^a-zA-Z0-9._-]/g, '_');
        fs.copyFileSync(source.fd, path);
        this.preferences.fonts.push(path);
        this.preferences.fontPath = path;
        this.preferences.followTheme = false;
        if (!this.save()) {
          // 校验/写盘失败时 save 已回滚偏好；删除刚复制进来的孤儿字体文件，避免 32 MiB 级数据永久占目录。
          try { fs.unlinkSync(path); } catch (_) {}
        }
      } finally { fs.closeSync(source); }
    } catch (e) { toast((e as Error).message); }
  }
  private async importConfig(): Promise<void> {
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const view: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
      const uris: string[] = await view.select({ maxSelectNumber: 1 });
      if (uris.length === 0) { return; }
      const source: fs.File = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      try {
        const size: number = fs.statSync(source.fd).size;
        if (size > 256 * 1024) { throw new Error('配置上限为 256 KiB'); }
        // Picker URIs grant access through the opened descriptor. readTextSync
        // expects a sandbox path and cannot reopen a document-provider URI.
        const data: Uint8Array = new Uint8Array(size);
        let offset: number = 0;
        while (offset < size) {
          const chunk: ArrayBuffer = new ArrayBuffer(size - offset);
          const count: number = fs.readSync(source.fd, chunk);
          if (count === 0) { throw new Error('配置文件在读取期间被截断'); }
          data.set(new Uint8Array(chunk, 0, count), offset);
          offset += count;
        }
        this.draft = util.TextDecoder.create('utf-8').decodeToString(data).replace(/^\uFEFF/, '');
      } finally { fs.closeSync(source); }
    } catch (e) { toast((e as Error).message); }
  }
  private applyConfig(): void {
    const next: TerminalPreferences = copyTerminalPreferences(this.preferences);
    const draft: string = this.draft.replace(/^\uFEFF/, '');
    if (this.editMode === 'dark') { next.darkConfig = draft; next.darkCustom = true; }
    else { next.lightConfig = draft; next.lightCustom = true; }
    try {
      terminalRenderOptions(next, this.editMode === 'dark');
      saveTerminalPreferences(this.directory, next);
      this.preferences = next; this.editMode = '';
    } catch (e) { toast((e as Error).message); }
  }
  @Builder
  private mode(dark: boolean) {
    Text(dark ? '深色主题' : '浅色主题').fontSize(13).fontColor($r('app.color.text'))
    Column() {
    ForEach(TERMINAL_THEMES.filter((theme: TerminalTheme) => theme.name.toLowerCase().includes(this.search.toLowerCase())), (theme: TerminalTheme) => {
      Row() {
        Circle().width(16).height(16).fill(theme.background).border({ width: 1, color: '#888888' })
        Text(theme.name).fontSize(15).fontColor($r('app.color.text')).layoutWeight(1).padding(12)
        if ((dark ? this.preferences.darkTheme : this.preferences.lightTheme) === theme.name && !(dark ? this.preferences.darkCustom : this.preferences.lightCustom)) { Text('✓').fontColor($r('app.color.accent')) }
      }.width('100%').height(52).padding({ left: 14, right: 14 }).onClick(() => {
        if (dark) { this.preferences.darkTheme = theme.name; this.preferences.darkCustom = false; }
        else { this.preferences.lightTheme = theme.name; this.preferences.lightCustom = false; }
        this.save();
      })
    }, (theme: TerminalTheme) => theme.name)
    }.width('100%').backgroundColor($r('app.color.card')).borderRadius(16).clip(true)
    Button('编辑或导入自定义配置').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => {
      this.editMode = dark ? 'dark' : 'light'; this.draft = dark ? this.preferences.darkConfig : this.preferences.lightConfig;
    })
    if (dark ? this.preferences.darkCustom : this.preferences.lightCustom) { Text('正在使用自定义配置').fontColor($r('app.color.accent')) }
  }
  build() {
    Scroll() {
      Column({ space: 14 }) {
        if (this.editMode) {
          Text(this.editMode === 'dark' ? '深色配置' : '浅色配置').fontSize(20).fontColor($r('app.color.text'))
          Text('使用 Ghostty 的 key = value 语法。支持颜色、palette、字体、字号和光标设置。').fontColor($r('app.color.text_dim'))
          TextArea({ text: this.draft, placeholder: 'background = #16161e\nforeground = #c0caf5' }).fontSize(14).fontColor($r('app.color.text')).backgroundColor($r('app.color.card')).borderRadius(12).height(300).onChange((value: string) => { this.draft = value; })
          Row({ space: 12 }) {
            Button('导入').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => { this.importConfig(); })
            Button('取消').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => { this.editMode = ''; })
            Button('应用').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => { this.applyConfig(); })
          }
        } else {
          TextInput({ text: this.search, placeholder: '搜索主题' }).onChange((value: string) => { this.search = value; })
          this.mode(false)
          this.mode(true)
          Text('字体').fontSize(13).fontColor($r('app.color.text'))
          Row() {
            Text('跟随主题配置').fontSize(15).fontColor($r('app.color.text')).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.preferences.followTheme }).onChange((value: boolean) => { this.preferences.followTheme = value; this.save(); })
          }
          Select(this.systemFonts.map((value: string): SelectOption => { return { value: value }; })).value(this.preferences.fontFamily).onSelect((_: number, value: string) => {
            this.preferences.fontFamily = value; this.preferences.fontPath = ''; this.preferences.followTheme = false; this.save();
          })
          Row({ space: 12 }) {
            Button('−').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).enabled(this.preferences.fontSize > 8).onClick(() => { this.preferences.fontSize--; this.save(); })
            Text(this.preferences.fontSize.toString()).fontColor($r('app.color.text'))
            Button('+').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).enabled(this.preferences.fontSize < 32).onClick(() => { this.preferences.fontSize++; this.save(); })
            Button('导入字体').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => { this.importFont(); })
          }
          ForEach(this.preferences.fonts, (path: string) => {
            Row() {
              Text(path.substring(path.lastIndexOf('/') + 1) + (path === this.preferences.fontPath ? ' ✓' : '')).fontColor($r('app.color.text')).layoutWeight(1).onClick(() => {
                this.preferences.fontPath = path; this.preferences.followTheme = false; this.save();
              })
              Button('移除').fontSize(14).height(40).borderRadius(12).backgroundColor($r('app.color.card_btn')).fontColor($r('app.color.text')).onClick(() => {
                this.preferences.fonts = this.preferences.fonts.filter((fontPath: string) => fontPath !== path);
                if (this.preferences.fontPath === path) { this.preferences.fontPath = ''; }
                // 先保存偏好、成功后再删文件；save 失败回滚自磁盘旧偏好，此时文件必须仍在，
                // 否则会留下指向已删除字体的悬空 fontPath。删除失败最多留下一个孤儿文件。
                if (this.save()) {
                  try { fs.unlinkSync(path); } catch (_) {}
                }
              })
            }
          }, (path: string) => path)
        }
      }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
    }.align(Alignment.TopStart).width('100%').height('100%').backgroundColor($r('app.color.bg'))
  }
}
