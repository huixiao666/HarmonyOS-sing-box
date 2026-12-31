import { fileIo as fs } from '@kit.CoreFileKit';
import { process } from '@kit.ArkTS';
import { writeTextAtomic } from './VpnState';

/**
 * 本机代理（UI 进程内内核）运行标记（第 37 轮）。
 * 记录启动进程的 pid：只有同一 UI 进程里仍在运行的本地内核才算活跃。
 * 进程被杀后 pid 不匹配，EntryAbility 不会为一个已死的本地内核继续申请长时任务；
 * 同一进程内 UIAbility 重建（pid 不变）则仍能保持后台保活。
 */
const LOCAL_PROXY_ACTIVE_FILE: string = 'local-proxy-active.json';

export function writeLocalProxyActive(filesDir: string, active: boolean): void {
  if (filesDir.length === 0) {
    return;
  }
  try {
    writeTextAtomic(filesDir + '/' + LOCAL_PROXY_ACTIVE_FILE,
      active ? '{"on":true,"pid":' + process.pid + ',"ts":' + Date.now() + '}' : '{"on":false}');
  } catch (e) {
    // 保活标记写失败不影响本地内核本身
  }
}

export function wasLocalProxyActive(filesDir: string): boolean {
  try {
    const raw: string = fs.readTextSync(filesDir + '/' + LOCAL_PROXY_ACTIVE_FILE);
    if (raw.length === 0) {
      return false;
    }
    const obj: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
    const on: Object | undefined = obj['on'];
    return on !== undefined && on !== null && on.toString() === 'true';
  } catch (e) {
    return false;
  }
}

export function isLocalProxyActive(filesDir: string): boolean {
  try {
    const raw: string = fs.readTextSync(filesDir + '/' + LOCAL_PROXY_ACTIVE_FILE);
    if (raw.length === 0) {
      return false;
    }
    const obj: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
    const on: Object | undefined = obj['on'];
    if (on === undefined || on === null || on.toString() !== 'true') {
      return false;
    }
    const pidRaw: Object | undefined = obj['pid'];
    const pid: number = pidRaw === undefined || pidRaw === null ? -1 : Number(pidRaw);
    return Number.isFinite(pid) && pid === process.pid;
  } catch (e) {
    // 文件不存在/半截 JSON：按未运行处理
    return false;
  }
}
