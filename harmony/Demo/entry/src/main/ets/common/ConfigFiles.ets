import { fileIo as fs } from '@kit.CoreFileKit';

const INTERNAL_JSON: string[] = ['traffic.json', 'vpn-config.json', 'kernel-config.json', 'dashboard.json',
  'subscriptions.json', 'vpn-active.json', 'ui-settings.json', 'tailscale-terminal.json', 'kernel.json',
  'vpn-state.json', 'vpn-restarts.json', 'vpn-desired.json', 'log-level.json', 'proxies.json', 'recovery.json',
  // 1.0.31 起新增的运行时状态/缓存（同样不能出现在配置列表里）
  'delay-req.json', 'delay-res.json', 'warp-masque-identity.json', 'providers.json',
  'action-req.json', 'action-res.json', 'clash-config.json',
  // Resilience.ets 写的重连预算（按来源拆成三个文件）：它们也在 filesDir 根目录，
  // 漏在排除表外时会被 listConfigs 当成「用户配置」列出来，用户点一下就会拿预算文件
  // 去当内核配置启动（内容是一个时间戳数组，必然解析失败）。
  'restart-budget-ui.json', 'restart-budget-ext.json', 'restart-budget-watchdog.json',
  // KernelConfig.ensureClashSecret 写在「内核目录」里的本地 Clash API 鉴权密钥（{"secret":"…"}）。
  // 漏在排除表外时它会出现在配置列表里：用户点一下就拿密钥文件当内核配置启动（必然解析失败），
  // 而且用户再新建同名配置会把密钥覆盖掉 → 界面与内核的鉴权头失配、控制 API 全部 401。
  'clash-secret.json'];

/**
 * 保留文件名（去掉 .json 后缀的基名）：运行期状态/缓存/密钥文件，不能被新建配置、订阅或
 * WARP 配置当成名字，否则会互相覆盖（订阅账本、激活配置、内核指针等）。
 * 与 Subscriptions.RESERVED_CONFIG_BASES、Index.isReservedConfigName 保持同一份清单。
 */
export const RESERVED_CONFIG_BASES: string[] = ['traffic', 'vpn-config', 'kernel-config', 'dashboard',
  'subscriptions', 'vpn-active', 'ui-settings', 'tailscale-terminal', 'kernel', 'vpn-state', 'vpn-restarts',
  'vpn-desired', 'log-level', 'proxies', 'recovery', 'delay-req', 'delay-res', 'warp-masque-identity',
  'providers', 'action-req', 'action-res', 'clash-config', 'clash-secret',
  'restart-budget-ui', 'restart-budget-ext', 'restart-budget-watchdog'];

export function isKernelConfigFile(name: string): boolean {
  return name.endsWith('.json') && !name.includes('/') && !name.includes('\\') && !INTERNAL_JSON.includes(name);
}

/** 是否是保留名（大小写不敏感；带不带 .json 都认） */
export function isReservedConfigFileName(name: string): boolean {
  const lower: string = name.toLowerCase();
  const base: string = lower.endsWith('.json') ? lower.substring(0, lower.length - 5) : lower;
  return RESERVED_CONFIG_BASES.indexOf(base) >= 0;
}

/** 用户可用的配置文件名：扁平、不以 . 开头、不含 ..、不是保留名、长度合理 */
export function isValidConfigFileName(name: string): boolean {
  if (name.length === 0 || name.length > 80) {
    return false;
  }
  if (name.indexOf('/') >= 0 || name.indexOf('\\') >= 0 || name.indexOf('..') >= 0) {
    return false;
  }
  if (name.startsWith('.')) {
    return false;
  }
  return !isReservedConfigFileName(name);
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
