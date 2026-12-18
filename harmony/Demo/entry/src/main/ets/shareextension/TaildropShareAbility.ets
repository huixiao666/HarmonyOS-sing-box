import { ShareExtensionAbility, Want, UIExtensionContentSession } from '@kit.AbilityKit';
import { systemShare } from '@kit.ShareKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { getActiveKernel, kernelDir } from '../common/KernelConfig';

/** 单条文本分享的落盘上限：分享面板可以塞进任意大的文本，不设上限会把 cacheDir 撑爆 */
const MAX_SHARED_TEXT_BYTES: number = 8 * 1024 * 1024;
/** 落盘临时文件的前缀：每次进入分享页前清理上一次的残留 */
const SHARED_TMP_PREFIX: string = 'shared-';

export default class TaildropShareAbility extends ShareExtensionAbility {
  /**
   * 清掉上一次分享留下的临时文件。
   *
   * 旧实现只写不删：用户每分享一次文本就在 cacheDir 留一个 shared-<ts>-<i>.txt，
   * 从不回收，长期使用会把缓存目录堆满（系统清理 cacheDir 的时机不可控）。
   */
  private cleanStaleSharedFiles(): void {
    try {
      const names: string[] = fs.listFileSync(this.context.cacheDir);
      for (let i = 0; i < names.length; i++) {
        const name: string = names[i];
        if (!name.startsWith(SHARED_TMP_PREFIX) || !name.endsWith('.txt')) {
          continue;
        }
        try { fs.unlinkSync(this.context.cacheDir + '/' + name); } catch (e) { /* 单个失败不影响其他 */ }
      }
    } catch (e) {
      // cacheDir 不可用时不影响分享主流程
    }
  }

  async onSessionCreate(want: Want, session: UIExtensionContentSession): Promise<void> {
    const storage: LocalStorage = new LocalStorage();
    storage.setOrCreate('taildropDirectory', kernelDir(this.context.filesDir, getActiveKernel(this.context.filesDir)));
    const uris: string[] = [];
    let error: string = '';
    this.cleanStaleSharedFiles();
    try {
      const data: systemShare.SharedData = await systemShare.getSharedData(want);
      const records: systemShare.SharedRecord[] = data.getRecords();
      for (let i = 0; i < records.length; i++) {
        const record: systemShare.SharedRecord = records[i];
        if (record.uri) { uris.push(record.uri); }
        else if (record.content) {
          // 大小上限：超出就跳过并提示，而不是把整段文本写进磁盘
          // 注意：String.length 是 UTF-16 码元数，不是落盘字节数。
          // 中文/emoji 在 UTF-8 里占 3~4 字节，用 length 判断会让上限实际放宽到 ~24 MB。
          // 这里按 UTF-8 实际编码长度判断。
          const content: string = record.content;
          const encoded: number = new util.TextEncoder().encodeInto(content).byteLength;
          if (encoded > MAX_SHARED_TEXT_BYTES) {
            error = '分享的文本超过 8 MB，已跳过';
            continue;
          }
          const path: string = this.context.cacheDir + '/' + SHARED_TMP_PREFIX +
            Date.now().toString() + '-' + i.toString() + '.txt';
          const file: fs.File = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
          try { fs.writeSync(file.fd, content); } finally { fs.closeSync(file); }
          uris.push(path);
        }
      }
    } catch (e) { error = (e as Error).message; }
    storage.setOrCreate('taildropSharedURIs', uris);
    storage.setOrCreate('taildropShareError', error);
    session.loadContent('pages/TaildropShare', storage);
  }
}
