import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker, fileUri } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { systemShare } from '@kit.ShareKit';
import { TailscaleClient, TailscaleRequest } from './TailscaleClient';

export class TailscaleFiles {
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
    const request: TailscaleRequest = new TailscaleRequest(); request.Tag = tag; request.Name = name;
    const opened = await client.call('file-open', request);
    const jobID: string = opened.Job!.ID;
    let target: fs.File | undefined = undefined;
    try {
      target = fs.openSync(destination, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      let offset: number = 0;
      const codec: util.Base64Helper = new util.Base64Helper();
      while (offset < opened.Job!.Size) {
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
        offset = response.Offset;
      }
    } finally {
      if (target) { fs.closeSync(target); }
      const close: TailscaleRequest = new TailscaleRequest(); close.Tag = tag; close.JobID = jobID;
      try { await client.call('file-close', close); } catch (_) {}
    }
  }
  static async save(context: common.UIAbilityContext, client: TailscaleClient, tag: string, name: string): Promise<void> {
    const view: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const uris: string[] = await view.save({ newFileNames: [name] });
    if (uris.length > 0) { await TailscaleFiles.download(client, tag, name, uris[0]); }
  }
  static async share(context: common.UIAbilityContext, path: string): Promise<void> {
    const data: systemShare.SharedData = new systemShare.SharedData({ utd: 'general.file', uri: fileUri.getUriFromPath(path) });
    const controller: systemShare.ShareController = new systemShare.ShareController(data);
    await controller.show(context, { previewMode: systemShare.SharePreviewMode.DETAIL });
  }
}
