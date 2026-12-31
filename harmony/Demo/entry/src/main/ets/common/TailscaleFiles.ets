import { common, Want, wantConstant } from '@kit.AbilityKit';
import { fileIo as fs, picker, fileUri } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { TailscaleClient, TailscaleRequest } from './TailscaleClient';

export class TailscaleFiles {
  private static newJobID(): string {
    return util.generateRandomUUID(true);
  }

  private static cancelJob(client: TailscaleClient, tag: string, jobID: string): void {
    if (!jobID) { return; }
    const cancel: TailscaleRequest = new TailscaleRequest();
    cancel.Tag = tag; cancel.JobID = jobID;
    // A failure to cancel must not replace the original send/download error.
    client.call('job-cancel', cancel).catch((_error: Object) => {});
  }

  /**
   * 把对端给的文件名净化为可安全拼进路径的单段名字。
   *
   * 下载时 `file.Name` 来自对端 inbox，不是本地可信输入：
   *   - `".."` 会让 `folder + "/" + name` 指到上一级（cacheDir），逃出 taildrop 目录；
   *   - `"a/b"` 会多一层目录；
   *   - 反斜杠在 Linux 上不是分隔符，但会进到文件名里，分享/保存时行为不一致。
   * Go 侧只在上传（file-create）时用 filepath.Base 校验过，下载方向没有。
   */
  /** 文件名 UTF-8 字节数：Linux/鸿蒙单个文件名上限是 255 字节，不是 255 个字符 */
  private static utf8Bytes(text: string): number {
    let bytes: number = 0;
    for (let i = 0; i < text.length; i++) {
      const code: number = text.charCodeAt(i);
      if (code < 0x80) {
        bytes += 1;
      } else if (code < 0x800) {
        bytes += 2;
      } else if (code >= 0xd800 && code <= 0xdbff && i + 1 < text.length &&
        text.charCodeAt(i + 1) >= 0xdc00 && text.charCodeAt(i + 1) <= 0xdfff) {
        bytes += 4;
        i++;
      } else {
        bytes += 3;
      }
    }
    return bytes;
  }

  /** 稳定短哈希（36 进制 6 位）：截断/字符替换后区分不同原名，避免碰撞覆盖 */
  private static shortHash(text: string): string {
    let hash: number = 5381;
    for (let i = 0; i < text.length; i++) {
      hash = (hash * 131 + text.charCodeAt(i)) % 2147483647;
    }
    let out: string = hash.toString(36);
    while (out.length < 6) {
      out = '0' + out;
    }
    return out;
  }

  /** 原名稳定短哈希：用于给缓存目录分桶，彻底避免 safeName 变换后与字面名撞路径 */
  static nameKey(name: string): string {
    return TailscaleFiles.shortHash(name === undefined || name === null ? '' : name);
  }

  static safeName(name: string): string {
    const original: string = name === undefined || name === null ? '' : name;
    let n: string = original;
    // 分隔符与反斜杠统一替换
    n = n.split('/').join('_').split('\\').join('_');
    // 控制字符（含 NUL）会让 openSync 直接失败或截断文件名
    n = n.replace(/[\u0000-\u001f\u007f]/g, '_');
    const replaced: boolean = n !== original;
    // ".." / "." / 空：拼进路径会逃出目录
    if (n === '' || n === '.' || n === '..') {
      return 'taildrop-' + Date.now().toString();
    }
    // 旧实现按 UTF-16 长度 200 截断：100 个汉字只有 100 个字符，却是 300 字节，超过
    // 文件系统 NAME_MAX(255) 直接 ENAMETOOLONG；且截断/替换后不同原名会得到同一个文件名。
    // 现在按 UTF-8 字节截到 ≤200，截断或替换过的名字都追加原名短哈希，扩展名尽量保留。
    // 旧分支在「替换后恰好接近 200 字节」时发现 suffixed 超限就退回不带哈希的 n，
    // 与字面同名的合法文件撞名；统一按预算截断正文后加哈希，任何分支都不会丢哈希。
    if (TailscaleFiles.utf8Bytes(n) > 200 || replaced) {
      const dot: number = n.lastIndexOf('.');
      let ext: string = '';
      if (dot > 0 && n.length - dot <= 16 && TailscaleFiles.utf8Bytes(n.substring(dot)) <= 16) {
        ext = n.substring(dot);
      }
      const suffix: string = '~' + TailscaleFiles.shortHash(original);
      const budget: number = 200 - TailscaleFiles.utf8Bytes(ext) - TailscaleFiles.utf8Bytes(suffix);
      const body: string = ext.length > 0 ? n.substring(0, n.length - ext.length) : n;
      let kept: string = '';
      let used: number = 0;
      for (let i = 0; i < body.length; i++) {
        const code: number = body.charCodeAt(i);
        let width: number = 3;
        let step: number = 1;
        if (code < 0x80) {
          width = 1;
        } else if (code < 0x800) {
          width = 2;
        } else if (code >= 0xd800 && code <= 0xdbff && i + 1 < body.length &&
          body.charCodeAt(i + 1) >= 0xdc00 && body.charCodeAt(i + 1) <= 0xdfff) {
          width = 4;
          step = 2;
        }
        if (used + width > budget) {
          break;
        }
        kept += body.substring(i, i + step);
        used += width;
        i += step - 1;
      }
      n = kept + suffix + ext;
    }
    return n;
  }
  /**
   * 发送一个文件。onCreated 在 file-create 返回后立即以服务端 jobID 回调：
   * 调用方（TailscaleTools）据此登记「正在发送的 job」，即使用户的 job 列表快照还没刷新到它，
   * 点「停止此批发送」时也能把它取消，而不是让它在上传提交后仍被送达。
   */
  static async send(client: TailscaleClient, tag: string, peerID: string, uri: string, groupID: string,
    onCreated?: (jobID: string) => void): Promise<string> {
    const file: fs.File = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    let jobID: string = '';
    let failed: boolean = false;
    try {
      const request: TailscaleRequest = new TailscaleRequest();
      request.Tag = tag; request.StableID = peerID; request.GroupID = groupID || TailscaleFiles.newJobID();
      request.Name = file.name || decodeURIComponent(uri.substring(uri.lastIndexOf('/') + 1));
      request.Size = fs.statSync(file.fd).size;
      const created = await client.call('file-create', request);
      jobID = created.Job!.ID;
      if (onCreated !== undefined) {
        onCreated(jobID);
      }
      let offset: number = 0;
      const codec: util.Base64Helper = new util.Base64Helper();
      while (offset < request.Size) {
        const chunkSize: number = Math.min(65536, request.Size - offset);
        const buffer: ArrayBuffer = new ArrayBuffer(chunkSize);
        const count: number = fs.readSync(file.fd, buffer, { offset: offset, length: chunkSize });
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
      failed = true;
      TailscaleFiles.cancelJob(client, tag, jobID);
      throw new Error((error as Error).message);
    } finally {
      // 关闭源文件失败不能掩盖真正的发送错误：finally 里抛出的异常会覆盖 catch 尚未传播的原始错误。
      // 只有发送本身成功、唯独 close 失败时，才把关闭错误上抛。
      let closeError: Error | null = null;
      try { fs.closeSync(file); } catch (e) { closeError = e as Error; }
      if (closeError !== null && !failed) { throw closeError; }
    }
  }
  static async download(client: TailscaleClient, tag: string, name: string, destination: string,
    stagingDir: string = ''): Promise<void> {
    // 请求名保持对端原名（内核按它找文件），落盘路径由调用方用 safeName 拼。
    const request: TailscaleRequest = new TailscaleRequest(); request.Tag = tag; request.Name = name;
    const opened = await client.call('file-open', request);
    const jobID: string = opened.Job!.ID;
    let tempFile: fs.File | undefined = undefined;
    let tempPath: string = '';
    let failed: boolean = false;
    try {
      const total: number = opened.Job!.Size;
      // 先校验大小，再触碰目标：旧实现先以 TRUNC 打开 destination，Size 非法或
      // 后面任意一块失败都会永久毁掉用户已有的同名文件。
      if (!Number.isFinite(total) || total < 0 || Math.floor(total) !== total) {
        throw new Error('对端声明了非法文件大小');
      }
      let parent: string = stagingDir;
      if (parent.length === 0) {
        const slash: number = destination.lastIndexOf('/');
        parent = slash > 0 ? destination.substring(0, slash) : '';
      }
      if (parent.length > 0) {
        try { fs.mkdirSync(parent, true); } catch (_e) { /* 已存在 */ }
      }
      // 唯一临时文件；只有完整读完、关闭成功后才替换最终目标。
      tempPath = (parent.length > 0 ? parent + '/' : '') + '.taildrop-part-' +
        util.generateRandomUUID(true) + '.tmp';
      tempFile = fs.openSync(tempPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      let offset: number = 0;
      let writtenTotal: number = 0;
      const codec: util.Base64Helper = new util.Base64Helper();
      while (offset < total) {
        const chunk: TailscaleRequest = new TailscaleRequest(); chunk.Tag = tag; chunk.JobID = jobID; chunk.Offset = offset;
        const response = await client.call('file-read', chunk);
        const data: Uint8Array = codec.decodeSync(response.Data);
        if (data.length === 0) { throw new Error('文件读取提前结束'); }
        let chunkOffset: number = 0;
        while (chunkOffset < data.length) {
          const part: ArrayBuffer = new ArrayBuffer(data.length - chunkOffset);
          new Uint8Array(part).set(data.subarray(chunkOffset));
          const n: number = fs.writeSync(tempFile.fd, part);
          // 返回 0 或负数都说明没有进展：继续循环会死循环，直接按写入失败处理并清理临时文件。
          if (n <= 0) { throw new Error('无法写入目标文件'); }
          chunkOffset += n;
        }
        writtenTotal += data.length;
        if (writtenTotal > total) { throw new Error('收到超出声明大小的数据'); }
        const next: number = response.Offset;
        if (next !== offset + data.length) { throw new Error('响应偏移与已收数据不符'); }
        offset = next;
      }
      // 临时文件关闭成功后才允许提交；关闭失败保留原始目标。
      fs.closeSync(tempFile);
      tempFile = undefined;
      // 同文件系统（cache/本地路径）直接原子 rename；picker URI 不支持跨目录 rename 时
      // 才退回复制到目标，此时临时文件仍是完整的，失败只删临时文件。
      try {
        fs.renameSync(tempPath, destination);
      } catch (_renameErr) {
        fs.copyFileSync(tempPath, destination);
      }
    } catch (error) {
      failed = true;
      throw new Error((error as Error).message);
    } finally {
      // 顺序与异常安全：无论关闭/清理是否抛错，都继续 file-close；只删临时文件，绝不删用户目标。
      let closeError: Error | null = null;
      if (tempFile) {
        try { fs.closeSync(tempFile); } catch (closeErr) { closeError = closeErr as Error; }
      }
      if (tempPath.length > 0) {
        try { fs.unlinkSync(tempPath); } catch (_e) { /* rename 成功或已清理 */ }
      }
      const close: TailscaleRequest = new TailscaleRequest(); close.Tag = tag; close.JobID = jobID;
      client.call('file-close', close).catch((_error: Object) => {});
      if (closeError !== null && !failed) {
        throw closeError as Error;
      }
    }
  }
  static async save(context: common.UIAbilityContext, client: TailscaleClient, tag: string, name: string): Promise<void> {
    const view: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const uris: string[] = await view.save({ newFileNames: [TailscaleFiles.safeName(name)] });
    if (uris.length > 0) {
      await TailscaleFiles.download(client, tag, name, uris[0], context.cacheDir + '/taildrop');
    }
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
