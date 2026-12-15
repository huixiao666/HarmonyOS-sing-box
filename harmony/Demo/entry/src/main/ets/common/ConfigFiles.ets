import { fileIo as fs } from '@kit.CoreFileKit';

const INTERNAL_JSON: string[] = ['traffic.json', 'vpn-config.json', 'kernel-config.json', 'dashboard.json',
  'subscriptions.json', 'vpn-active.json', 'ui-settings.json', 'tailscale-terminal.json', 'kernel.json',
  'vpn-state.json', 'vpn-restarts.json', 'vpn-desired.json', 'log-level.json', 'proxies.json', 'recovery.json',
  // 1.0.31 起新增的运行时状态/缓存（同样不能出现在配置列表里）
  'delay-req.json', 'delay-res.json', 'warp-masque-identity.json', 'providers.json',
  'action-req.json', 'action-res.json', 'clash-config.json'];

export function isKernelConfigFile(name: string): boolean {
  return name.endsWith('.json') && !name.includes('/') && !name.includes('\\') && !INTERNAL_JSON.includes(name);
}

// Factory-reset recovery is configuration-only. Never recursively archive runtime
// directories: they contain Tailscale identities, received files and old backups.
export function stageConfigurationBackup(directory: string, destination: string, configs: string[], providers: string[]): void {
  fs.mkdirSync(destination);
  const names: string[] = configs.filter((name: string) => isKernelConfigFile(name)).concat(['ui-settings.json', 'subscriptions.json', 'log-level.json']);
  for (const name of names) {
    const source: string = directory + '/' + name;
    if (fs.accessSync(source) && fs.statSync(source).isFile()) { fs.copyFileSync(source, destination + '/' + name); }
  }
  if (providers.length > 0) { fs.mkdirSync(destination + '/providers'); }
  // 路径分隔符归一化：Windows 上 path.join 产出反斜杠，而目录前缀用的是 '/'。
  const normalizedDirectory: string = directory.replace(/\\/g, '/');
  for (const source of providers) {
    const normalizedSource: string = source.replace(/\\/g, '/');
    const prefix: string = normalizedDirectory + '/providers/';
    if (!normalizedSource.startsWith(prefix)) { continue; }
    const name: string = normalizedSource.substring(prefix.length);
    if (name.includes('/') || name.includes('\\') || name === '..') { continue; }
    if (fs.accessSync(source) && fs.statSync(source).isFile()) { fs.copyFileSync(source, destination + '/providers/' + name); }
  }
}

export function removeStagedBackup(directory: string): void {
  if (!fs.accessSync(directory)) { return; }
  for (const name of fs.listFileSync(directory)) {
    const path: string = directory + '/' + name;
    if (fs.statSync(path).isDirectory()) { removeStagedBackup(path); }
    else { fs.unlinkSync(path); }
  }
  fs.rmdirSync(directory);
}
