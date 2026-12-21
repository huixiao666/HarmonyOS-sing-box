import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';

/**
 * 把文本编码成独立的 UTF-8 ArrayBuffer（精确到有效字节范围，不越过视图边界）。
 * util.TextEncoder().encodeInto(text) 返回 Uint8Array（@ohos.util.d.ts L496）；
 * 返回值可能是共享缓冲上的视图，必须按 byteOffset/byteLength 拷贝出属于本视图的字节。
 */
function utf8Bytes(text: string): ArrayBuffer {
  const raw: Uint8Array = new util.TextEncoder().encodeInto(text);
  const len: number = raw.byteLength;
  const copy: ArrayBuffer = new ArrayBuffer(len);
  if (len > 0) {
    // 新建视图时若不传 byteOffset 默认是 0；这里显式用 raw 自身的偏移读取（可能非 0）。
    const off: number = raw.byteOffset;
    const view: Uint8Array = new Uint8Array(raw.buffer, off, len);
    new Uint8Array(copy, 0, len).set(view);
  }
  return copy;
}

/**
 * 把一段 UTF-8 文本完整写进已打开的 fd，短写时继续写剩余字节。
 * 返回实际写入的总字节数（与 TextEncoder 的 byteLength 比较；不能用 string.length）。
 * fs.writeSync 明确可能短写且返回「已写字节数」：忽略返回值会把原子写/配置/账本写成半截文件。
 * 写入返回 0 时抛出，避免调用方陷入死循环；返回负数同样视为失败。
 */
export function writeAllText(fd: number, text: string): number {
  if (text.length === 0) {
    return 0;
  }
  // fs.writeSync(fd, ArrayBuffer) 返回「实际写入的字节数」，一次调用可能只写出一部分。
  // 旧代码直接 writeSync(fd, string) 且不看返回值：短写时 rename 上去的是截断文件，
  // 读侧只能得到半截 JSON（账本/预算/配置/心跳）。这里统一编码成 UTF-8 字节后循环写满。
  const bytes: ArrayBuffer = utf8Bytes(text);
  const total: number = bytes.byteLength;
  let written: number = 0;
  let stalled: number = 0;
  while (written < total) {
    const n: number = fs.writeSync(fd, bytes.slice(written, total));
    if (n < 0) {
      throw new Error('写入失败：返回 ' + n.toString());
    }
    if (n === 0) {
      // 连续 3 次 0 字节视为写不动（避免无限循环），交由调用方按失败处理。
      stalled++;
      if (stalled >= 3) {
        throw new Error('写入未完成：' + written.toString() + '/' + total.toString() + ' 字节');
      }
      continue;
    }
    stalled = 0;
    written += n;
  }
  return written;
}

/** 把 Uint8Array 视图的有效字节段（不越过 byteOffset/byteLength）完整写进 fd。 */
export function writeAllBytesView(fd: number, view: Uint8Array): number {
  const len: number = view.byteLength;
  const exact: ArrayBuffer = new ArrayBuffer(len);
  if (len > 0) {
    new Uint8Array(exact, 0, len).set(new Uint8Array(view.buffer, view.byteOffset, len));
  }
  return writeAllBytes(fd, exact);
}

/** 把一段二进制内容完整写进已打开的 fd，短写时按返回值推进剩余区间。 */
export function writeAllBytes(fd: number, content: ArrayBuffer): number {
  const total: number = content.byteLength;
  let written: number = 0;
  let stalled: number = 0;
  while (written < total) {
    const n: number = fs.writeSync(fd, content.slice(written, total));
    if (n < 0) {
      throw new Error('写入失败：返回 ' + n.toString());
    }
    if (n === 0) {
      stalled++;
      if (stalled >= 3) {
        throw new Error('写入未完成：' + written.toString() + '/' + total.toString() + ' 字节');
      }
      continue;
    }
    stalled = 0;
    written += n;
  }
  return written;
}

/**
 * 'pause' suspends new work and invalidates pending results; 'resume'
 * restores polling without replaying obsolete work. Compare business identity
 * (config/endpoint/session) as well before committing any result.
 */
export class PollGate {
  private paused: boolean = false;
  private generation: number = 0;

  get active(): boolean {
    return !this.paused;
  }

  current(): number {
    return this.generation;
  }

  stillCurrent(epoch: number): boolean {
    return !this.paused && epoch === this.generation;
  }

  pause(): void {
    this.paused = true;
    this.generation++;
  }

  resume(): void {
    if (this.paused) {
      this.paused = false;
      this.generation++;
    }
  }
}

/** Decode the absolute tail of a UTF-8 log without dropping a multibyte scalar. */
export function utf8LogTail(buffer: ArrayBuffer, bytes: number, droppedPrefix: boolean): string {
  const data: Uint8Array = new Uint8Array(buffer, 0, bytes);
  let start: number = 0;
  if (droppedPrefix) {
    // 调用方是按字节数截断的，首行必然是半行（还可能带半个多字节字符）。
    // 直接丢掉到第一个 LF 为止的整段，比按 0x80 判断更可靠：
    // 合法的中文行首也 >= 0x80，按字节值跳会连带吃掉后面的完整行。
    const nl: number = data.indexOf(0x0a);
    if (nl < 0) {
      return '';
    }
    start = nl + 1;
  }
  // 必须用 util.TextDecoder（ArkTS 没有 Web 的全局 TextDecoder），
  // fatal 让半个多字节字符直接抛错，交给调用方决定是放弃裁剪还是先对齐。
  return util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(data.subarray(start));
}

/**
 * 把控制 API 返回的 delay 字段洗成合法毫秒数：非有限（NaN/Infinity）、非正数、缺失一律归 0。
 * 语义与 ClashApi.parseDelayResponse 一致。
 *
 * VpnExtAbility.delayTick 会把结果直接拼进 delay-res.json 的 JSON 文本里
 * （'"delay":' + delay）；不洗的话 "delay":"abc" 会拼出 "delay":NaN，
 * 整份 delay-res.json 变成非法 JSON，界面一次解析失败就把整批测速结果全丢了。
 */
export function finiteDelay(raw: Object | undefined): number {
  if (raw === undefined || raw === null) {
    return 0;
  }
  const n: number = Number(raw.toString());
  return Number.isFinite(n) && n > 0 ? n : 0;
}
