import { fileIo as fs } from '@kit.CoreFileKit';

export function tailscaleNotificationsEnabled(directory: string): boolean {
  const local: string = directory.endsWith('/remote-control') ? directory.substring(0, directory.length - '/remote-control'.length) : directory;
  try {
    const settings: Record<string, Object> = JSON.parse(fs.readTextSync(local + '/ui-settings.json')) as Record<string, Object>;
    return settings['notifications'] !== false;
  } catch (_) { return true; }
}
