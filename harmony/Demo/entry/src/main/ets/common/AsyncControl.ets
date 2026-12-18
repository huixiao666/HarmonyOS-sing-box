import { util } from '@kit.ArkTS';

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
