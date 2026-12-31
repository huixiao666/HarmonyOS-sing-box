import { ShareExtensionAbility, Want, UIExtensionContentSession } from '@kit.AbilityKit';
import { systemShare } from '@kit.ShareKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { buffer } from '@kit.ArkTS';
import { getActiveKernel, kernelDir } from '../common/KernelConfig';

/** 单条文本分享的落盘上限：分享面板可以塞进任意大的文本，不设上限会把 cacheDir 撑爆 */
const MAX_SHARED_TEXT_BYTES: number = 8 * 1024 * 1024;
/** 一次分享会话所有文本的总落盘预算：单条 8MB × 100 条不能变成 800MB 缓存炸弹 */
const MAX_SHARED_TOTAL_BYTES: number = 16 * 1024 * 1024;
/** 落盘临时文件的前缀：每次进入分享页前清理上一次的残留 */
const SHARED_TMP_PREFIX: string = 'shared-';
/** 临时文本至少保留这么久才允许被下一次分享会话回收：活动会话可能还在逐条发送刚生成的文件 */
const SHARED_TMP_MIN_AGE_MS: number = 60 * 60 * 1000;
/** 单次分享最多保留的记录数：与 module.json5 里 maxFileSupported 的量级一致，避免一次塞入过多文件 */
const SHARED_MAX_RECORDS: number = 100;

export default class TaildropShareAbility extends ShareExtensionAbility {
  /**
   * 清掉上一次分享遗留的临时文件。
   *
   * 旧实现只写不删：用户每分享一次文本就在 cacheDir 留一个 shared-<ts>-<i>.txt，
   * 从不回收，长期使用会把缓存目录堆满（系统清理 cacheDir 的时机不可控）。
   * 但若进入新会话时无条件删除所有 shared-*.txt，会把仍在发送中的上一会话文件一起删掉：
   * 页面在发送每一条时才 openSync，删掉了就 ENOENT。因此只回收超过 1 小时的历史文件。
   */
  private cleanStaleSharedFiles(): void {
    try {
      const names: string[] = fs.listFileSync(this.context.cacheDir);
      const now: number = Date.now();
      for (let i = 0; i < names.length; i++) {
        const name: string = names[i];
        if (!name.startsWith(SHARED_TMP_PREFIX) || !name.endsWith('.txt')) {
          continue;
        }
        // 文件名形态：shared-<毫秒时间戳>-<记录序号>.txt
        const rest: string = name.substring(SHARED_TMP_PREFIX.length);
        const dash: number = rest.indexOf('-');
        if (dash <= 0) {
          continue;
        }
        const created: number = Number(rest.substring(0, dash));
        if (!Number.isFinite(created) || created <= 0 || now - created < SHARED_TMP_MIN_AGE_MS) {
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
    // error：整次分享不可用（页面只显示错误）；warning：部分记录被跳过，但其余记录仍可正常发送。
    let error: string = '';
    let warning: string = '';
    this.cleanStaleSharedFiles();
    try {
      const data: systemShare.SharedData = await systemShare.getSharedData(want);
      const records: systemShare.SharedRecord[] = data.getRecords();
      const baseStamp: number = Date.now();
      let textIndex: number = 0;
      let totalTextBytes: number = 0;
      for (let i = 0; i < records.length; i++) {
        if (uris.length >= SHARED_MAX_RECORDS) {
          warning = '分享内容超过 ' + SHARED_MAX_RECORDS + ' 项，超出部分已忽略';
          break;
        }
        const record: systemShare.SharedRecord = records[i];
        if (record.uri) { uris.push(record.uri); }
        else if (record.content) {
          // 大小上限：超出就跳过并提示，而不是把整段文本写进磁盘
          // 注意：String.length 是 UTF-16 码元数，不是落盘字节数。
          // 中文/emoji 在 UTF-8 里占 3~4 字节，用 length 判断会让上限实际放宽到 ~24 MB。
          // 这里按 UTF-8 实际编码长度判断。
          const content: string = record.content;
          // UTF-8 字节数 >= UTF-16 码元数：先在字符串层面挡掉明显超限内容，避免先分配巨大 Buffer。
          if (content.length > MAX_SHARED_TEXT_BYTES) {
            warning = '部分文本超过 8 MB，已跳过';
            continue;
          }
          // 用与写入同一个编码器得到 UTF-8 字节：长度上限与实际落盘字节严格一致，
          // 旧实现只测长度、写字符串，既可能短写截断也无法控制精确字节数。
          const enc: buffer.Buffer = buffer.from(content, 'utf-8');
          if (enc.length > MAX_SHARED_TEXT_BYTES) {
            warning = '部分文本超过 8 MB，已跳过';
            continue;
          }
          if (totalTextBytes + enc.length > MAX_SHARED_TOTAL_BYTES) {
            warning = '分享文本总量超过 16 MB，超出部分已忽略';
            break;
          }
          totalTextBytes += enc.length;
          const exact: ArrayBuffer = new ArrayBuffer(enc.length);
          if (enc.length > 0) {
            new Uint8Array(exact, 0, enc.length).set(new Uint8Array(enc.buffer, enc.byteOffset, enc.length));
          }
          const path: string = this.context.cacheDir + '/' + SHARED_TMP_PREFIX +
            baseStamp.toString() + '-' + textIndex.toString() + '.txt';
          textIndex++;
          let complete: boolean = false;
          try {
            const file: fs.File = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
            try {
              // 循环写满：fs.writeSync 可能短写并返回实际字节数；写不动（<=0）按失败处理。
              let written: number = 0;
              while (written < exact.byteLength) {
                const n: number = fs.writeSync(file.fd, exact.slice(written));
                if (n <= 0) {
                  break;
                }
                written += n;
              }
              complete = written === exact.byteLength;
            } finally {
              fs.closeSync(file);
            }
          } catch (e) {
            complete = false;
          }
          if (!complete) {
            // 半截临时文本不能出现在分享面板里：删除它并记下告警，其余记录照常分享。
            try { fs.unlinkSync(path); } catch (e2) { /* 清理失败不影响其它记录 */ }
            warning = '部分文本写入失败（存储空间不足？），已跳过';
            continue;
          }
          uris.push(path);
        }
      }
    } catch (e) {
      const msg: string = (e as Error).message;
      if (uris.length === 0) {
        error = msg;
      } else {
        warning = '部分内容读取失败：' + msg;
      }
    }
    storage.setOrCreate('taildropSharedURIs', uris);
    storage.setOrCreate('taildropShareError', error);
    storage.setOrCreate('taildropShareWarning', warning);
    session.loadContent('pages/TaildropShare', storage);
  }
}
