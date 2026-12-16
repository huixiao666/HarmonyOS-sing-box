import { common, Want, wantConstant } from '@kit.AbilityKit';
import { fileIo as fs, picker, fileUri } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { TailscaleClient, TailscaleRequest } from './TailscaleClient';

export class TailscaleFiles {
  /**
   * 把对端给的文件名净化为可安全拼进路径的单段名字。
   *
   * 下载时 `file.Name` 来自对端 inbox，不是本地可信输入：
   *   - `".."` 会让 `folder + "/" + name` 指到上一级（cacheDir），逃出 taildrop 目录；
   *   - `"a/b"` 会多一层目录；
   *   - 反斜杠在 Linux 上不是分隔符，但会进到文件名里，分享/保存时行为不一致。
   * Go 侧只在上传（file-create）时用 filepath.Base 校验过，下载方向没有。
   */
  static safeName(name: string): string {
    let n: string = name === undefined || name === null ? '' : name;
    // 分隔符与反斜杠统一替换
    n = n.split('/').join('_').split('\\').join('_');
    // 控制字符（含 NUL）会让 openSync 直接失败或截断文件名
    n = n.replace(/[\u0000-\u001f\u007f]/g, '_');
    // ".." / "." / 空：拼进路径会逃出目录
    if (n === '' || n === '.' || n === '..') {
      n = 'taildrop-' + Date.now().toString();
    }
    // 过长名字在部分文件系统上会 ENAMETOOLONG
    if (n.length > 200) {
      const dot: number = n.lastIndexOf('.');
      const ext: string = dot > 0 && n.length - dot <= 16 ? n.substring(dot) : '';
      n = n.substring(0, 200 - ext.length) + ext;
    }
    return n;
  }
  static async send(client: TailscaleClient, tag: string, peerID: string, uri: string, groupID: string): Promise<string> {
    const file: fs.File = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    let jobID: string = '';
    try {
      const request: TailscaleRequest = new TailscaleRequest();
      request.Tag = tag; request.StableID = peerID; request.GroupID = groupID;
      request.Name = file.name || decodeURIComponent(uri.substring(uri.lastIndexOf('/') + 1));
      request.Size = fs.statSync(file.fd).size;
      const created = await client.call('file-create', request);
      jobID = created.Job!.ID;
      let offset: number = 0;
      const codec: util.Base64Helper = new util.Base64Helper();
      while (offset < request.Size) {
        const buffer: ArrayBuffer = new ArrayBuffer(Math.min(65536, request.Size - offset));
        const count: number = fs.readSync(file.fd, buffer);
        if (count === 0) { throw new Error('文件在读取期间被截断'); }
        const chunk: TailscaleRequest = new TailscaleRequest();
        chunk.Tag = tag; chunk.JobID = jobID; chunk.Offset = offset;
        chunk.Data = codec.encodeToStringSync(new Uint8Array(buffer.slice(0, count)));
        await client.call('file-chunk', chunk);
        offset += count;
      }
      const commit: TailscaleRequest = new TailscaleRequest(); commit.Tag = tag; commit.JobID = jobID;
      await client.call('file-commit', commit);
      return jobID;
    } catch (error) {
      if (jobID) {
        const cancel: TailscaleRequest = new TailscaleRequest(); cancel.Tag = tag; cancel.JobID = jobID;
        try { await client.call('job-cancel', cancel); } catch (_) {}
      }
      throw new Error((error as Error).message);
    } finally { fs.closeSync(file); }
  }
  static async download(client: TailscaleClient, tag: string, name: string, destination: string): Promise<void> {
    // 请求名保持对端原名（内核按它找文件），落盘路径由调用方用 safeName 拼
    const request: TailscaleRequest = new TailscaleRequest(); request.Tag = tag; request.Name = name;
    const opened = await client.call('file-open', request);
    const jobID: string = opened.Job!.ID;
    let target: fs.File | undefined = undefined;
    try {
      target = fs.openSync(destination, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      let offset: number = 0;
      const total: number = opened.Job!.Size;
      // 对端声明的 Size 来自 Tailscale 内核，但它仍然决定了循环上界：
      // 若 Offset 因任何原因不再前进，while 会变成死循环并把界面卡住。
      // 这里显式要求每次前进，且累计写入不得超过声明大小。
      if (total < 0) { throw new Error('对端声明了非法文件大小'); }
      let written_total: number = 0;
      const codec: util.Base64Helper = new util.Base64Helper();
      while (offset < total) {
        const chunk: TailscaleRequest = new TailscaleRequest(); chunk.Tag = tag; chunk.JobID = jobID; chunk.Offset = offset;
        const response = await client.call('file-read', chunk);
        const data: Uint8Array = codec.decodeSync(response.Data);
        if (data.length === 0) { throw new Error('文件读取提前结束'); }
        let written: number = 0;
        while (written < data.length) {
          const n: number = fs.writeSync(target.fd, data.buffer.slice(data.byteOffset + written, data.byteOffset + data.length));
          if (n === 0) { throw new Error('无法写入目标文件'); }
          written += n;
        }
        written_total += data.length;
        if (written_total > total) { throw new Error('收到超出声明大小的数据'); }
        const next: number = response.Offset;
        if (!(next > offset)) { throw new Error('读取偏移未前进，已中止以免死循环'); }
        offset = next;
      }
    } finally {
      if (target) { fs.closeSync(target); }
      const close: TailscaleRequest = new TailscaleRequest(); close.Tag = tag; close.JobID = jobID;
      try { await client.call('file-close', close); } catch (_) {}
    }
  }
  static async save(context: common.UIAbilityContext, client: TailscaleClient, tag: string, name: string): Promise<void> {
    const view: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const uris: string[] = await view.save({ newFileNames: [TailscaleFiles.safeName(name)] });
    if (uris.length > 0) { await TailscaleFiles.download(client, tag, name, uris[0]); }
  }
  /**
   * 调起系统分享面板。
   *
   * 【为什么不再用 @kit.ShareKit】HarmonyOS 7.0（API 26）的 SDK 里已经**没有**
   * ShareKit 这个 kit，`systemShare` 命名空间也一并移除。旧代码
   * `import { systemShare } from '@kit.ShareKit'` 在 API 26 下直接编译失败
   * （Cannot find module '@kit.ShareKit'）。
   *
   * 替代方案：用隐式 Want 发 `ohos.want.action.sendData`，由系统弹出分享面板。
   * 这与本应用 module.json5 里 TaildropShareAbility 声明的接收技能是同一套
   * action（`ohos.want.action.sendData` + `file` scheme），收发对称。
   *
   * 用 startAbility 而非 startAbilityForResult：分享面板关闭后不需要回传结果。
   */
  static async share(context: common.UIAbilityContext, path: string): Promise<void> {
    const uri: string = fileUri.getUriFromPath(path);
    const want: Want = {
      action: 'ohos.want.action.sendData',
      type: 'general.file',
      uri: uri,
      flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION,
    };
    try {
      await context.startAbility(want);
    } catch (e) {
      // 没有可接收的应用时系统会返回 16000001（ability 不存在），
      // 这属于正常情况（例如设备上没装任何支持接收文件的 app），不应上抛。
      const err = e as BusinessError;
      if (err.code !== 16000001) {
        throw e as Error;
      }
    }
  }
}
