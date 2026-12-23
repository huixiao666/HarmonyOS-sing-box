import { fileIo as fs } from '@kit.CoreFileKit';
import { writeAllText } from './AsyncControl';

export interface TerminalTheme { name: string; background: string; foreground: string; }
export const TERMINAL_THEMES: TerminalTheme[] = [
  { name: 'Tokyo Night', background: '#16161e', foreground: '#c0caf5' },
  { name: 'Dracula', background: '#282a36', foreground: '#f8f8f2' },
  { name: 'Nord', background: '#2e3440', foreground: '#d8dee9' },
  { name: 'Gruvbox Dark', background: '#282828', foreground: '#ebdbb2' },
  { name: 'Solarized Dark', background: '#002b36', foreground: '#839496' },
  { name: 'Solarized Light', background: '#fdf6e3', foreground: '#657b83' },
  { name: 'Paper', background: '#fafafa', foreground: '#242424' },
  { name: 'One Light', background: '#fafafa', foreground: '#383a42' }
];
export interface SSHRememberedOptions { id: string; username: string; terminalType: string; quick: boolean; }
export class TerminalPreferences {
  lightTheme: string = 'Paper';
  darkTheme: string = 'Tokyo Night';
  fontFamily: string = 'monospace';
  fontSize: number = 14;
  fontPath: string = '';
  followTheme: boolean = true;
  fonts: string[] = [];
  lightCustom: boolean = false;
  darkCustom: boolean = false;
  lightConfig: string = '';
  darkConfig: string = '';
  remembered: SSHRememberedOptions[] = [];
}
export interface TerminalColors {
  background: string; foreground: string; cursor: string; cursorAccent: string;
  selectionBackground: string; selectionForeground: string;
  black: string; red: string; green: string; yellow: string; blue: string; magenta: string; cyan: string; white: string;
  brightBlack: string; brightRed: string; brightGreen: string; brightYellow: string; brightBlue: string; brightMagenta: string; brightCyan: string; brightWhite: string;
  extendedAnsi: string[];
}
export interface TerminalRenderOptions { fontFamily: string; fontSize: number; fontPath: string; theme: TerminalColors; cursorBlink: boolean; cursorStyle: string; palette: string[]; }
export function copyTerminalPreferences(input: TerminalPreferences): TerminalPreferences {
  const result: TerminalPreferences = new TerminalPreferences();
  result.lightTheme = input.lightTheme ?? result.lightTheme;
  result.darkTheme = input.darkTheme ?? result.darkTheme;
  result.fontFamily = input.fontFamily ?? result.fontFamily;
  result.fontSize = input.fontSize ?? result.fontSize;
  result.fontPath = input.fontPath ?? result.fontPath;
  result.followTheme = input.followTheme ?? result.followTheme;
  // 数组也复制一层：浅拷贝会把 fonts/remembered 共享给调用方，后续 push/filter 会反向改写原对象。
  result.fonts = [];
  const fonts: string[] = input.fonts !== undefined ? input.fonts : [];
  for (let i = 0; i < fonts.length; i++) {
    result.fonts.push(fonts[i]);
  }
  result.lightCustom = input.lightCustom ?? result.lightCustom;
  result.darkCustom = input.darkCustom ?? result.darkCustom;
  result.lightConfig = input.lightConfig ?? result.lightConfig;
  result.darkConfig = input.darkConfig ?? result.darkConfig;
  result.remembered = [];
  const remembered: SSHRememberedOptions[] = input.remembered !== undefined ? input.remembered : [];
  for (let i = 0; i < remembered.length; i++) {
    const source: SSHRememberedOptions = remembered[i];
    const item: SSHRememberedOptions = {
      id: source.id,
      username: source.username,
      terminalType: source.terminalType,
      quick: source.quick
    };
    result.remembered.push(item);
  }
  return result;
}
/**
 * 把 JSON.parse 出来的任意值按字段类型逐项清洗成 TerminalPreferences。
 * 旧实现直接 as TerminalPreferences：手改坏的文件（fontSize 为字符串、fonts 不是数组、
 * remembered 为空值）会原样流入设置页与终端渲染层，导致渲染异常。
 */
export function sanitizeTerminalPreferences(input: Object | null | undefined): TerminalPreferences {
  const result: TerminalPreferences = new TerminalPreferences();
  if (input === null || input === undefined || Array.isArray(input) || typeof input !== 'object') {
    return result;
  }
  const obj: Record<string, Object> = input as Record<string, Object>;
  const lightTheme: Object | undefined = obj['lightTheme'];
  if (typeof lightTheme === 'string' && (lightTheme as string).length > 0) {
    result.lightTheme = lightTheme as string;
  }
  const darkTheme: Object | undefined = obj['darkTheme'];
  if (typeof darkTheme === 'string' && (darkTheme as string).length > 0) {
    result.darkTheme = darkTheme as string;
  }
  const fontFamily: Object | undefined = obj['fontFamily'];
  if (typeof fontFamily === 'string' && (fontFamily as string).length > 0) {
    result.fontFamily = fontFamily as string;
  }
  const fontSize: Object | undefined = obj['fontSize'];
  if (typeof fontSize === 'number') {
    const n: number = fontSize as number;
    // 上限与 terminalRenderOptions 的字号校验（8–32，见文件末尾）保持一致：
    // 旧实现这里允许到 48，一旦偏好里存了 33–48，加载被接受、设置页显示该字号，
    // 但之后任何保存/应用主题都会在渲染校验处抛「字号范围为 8–32」，界面卡死在这一项上。
    if (Number.isFinite(n) && n >= 8 && n <= 32) {
      result.fontSize = n;
    }
  }
  const fontPath: Object | undefined = obj['fontPath'];
  if (typeof fontPath === 'string') {
    result.fontPath = fontPath as string;
  }
  const followTheme: Object | undefined = obj['followTheme'];
  if (typeof followTheme === 'boolean') {
    result.followTheme = followTheme as boolean;
  }
  const fonts: Object | undefined = obj['fonts'];
  if (fonts !== undefined && fonts !== null && Array.isArray(fonts)) {
    const entries: Object[] = fonts as Object[];
    for (let i = 0; i < entries.length && result.fonts.length < 64; i++) {
      if (typeof entries[i] === 'string' && (entries[i] as string).length > 0) {
        result.fonts.push(entries[i] as string);
      }
    }
  }
  const lightCustom: Object | undefined = obj['lightCustom'];
  if (typeof lightCustom === 'boolean') {
    result.lightCustom = lightCustom as boolean;
  }
  const darkCustom: Object | undefined = obj['darkCustom'];
  if (typeof darkCustom === 'boolean') {
    result.darkCustom = darkCustom as boolean;
  }
  const lightConfig: Object | undefined = obj['lightConfig'];
  if (typeof lightConfig === 'string') {
    result.lightConfig = lightConfig as string;
  }
  const darkConfig: Object | undefined = obj['darkConfig'];
  if (typeof darkConfig === 'string') {
    result.darkConfig = darkConfig as string;
  }
  const remembered: Object | undefined = obj['remembered'];
  if (remembered !== undefined && remembered !== null && Array.isArray(remembered)) {
    const entries: Object[] = remembered as Object[];
    for (let i = 0; i < entries.length && result.remembered.length < 50; i++) {
      const candidate: Object = entries[i];
      if (candidate === null || candidate === undefined || Array.isArray(candidate) || typeof candidate !== 'object') {
        continue;
      }
      const item: Record<string, Object> = candidate as Record<string, Object>;
      const id: Object | undefined = item['id'];
      const username: Object | undefined = item['username'];
      const terminalType: Object | undefined = item['terminalType'];
      if (typeof id !== 'string' || (id as string).length === 0 || typeof username !== 'string' || typeof terminalType !== 'string') {
        continue;
      }
      const quick: Object | undefined = item['quick'];
      const entry: SSHRememberedOptions = {
        id: id as string,
        username: username as string,
        terminalType: terminalType as string,
        quick: typeof quick === 'boolean' ? quick as boolean : false
      };
      result.remembered.push(entry);
    }
  }
  return result;
}

export function loadTerminalPreferences(directory: string): TerminalPreferences {
  const defaults: TerminalPreferences = new TerminalPreferences();
  try {
    const parsed: Object | null = JSON.parse(fs.readTextSync(directory + '/tailscale-terminal.json')) as Object | null;
    return sanitizeTerminalPreferences(parsed);
  } catch (_) { return defaults; }
}
let terminalWriteSeq: number = 0;
export function saveTerminalPreferences(directory: string, preferences: TerminalPreferences): void {
  const path: string = directory + '/tailscale-terminal.json';
  terminalWriteSeq++;
  const tmp: string = path + '.tmp.' + Date.now().toString() + '.' + terminalWriteSeq.toString();
  const file: fs.File = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.READ_WRITE);
  let writeErr: Error | null = null;
  try {
    // 短写保护：终端偏好被截断后 rename 成功会覆盖掉原设置，下次读回全部默认值。
    writeAllText(file.fd, JSON.stringify(preferences));
  } catch (e) {
    writeErr = e as Error;
  } finally {
    fs.closeSync(file);
  }
  if (writeErr !== null) {
    // 写失败（如磁盘满）：清掉半截临时文件，旧设置保持原样
    try { fs.unlinkSync(tmp); } catch (e2) { /* 临时文件可能尚未创建 */ }
    throw writeErr as Error;
  }
  // rename 覆盖在个别文件系统上会失败（与 VpnState.writeTextAtomic 同样处理）：
  // 旧实现先 unlink 旧文件再 rename，第二次 rename 失败时旧设置已经被删掉；
  // 现在先备份旧文件，失败时恢复，备份恢复不了也保留完整旧内容。
  try {
    fs.renameSync(tmp, path);
    return;
  } catch (e) {
    // 走备份/恢复路径
  }
  const backup: string = path + '.bak.' + Date.now().toString() + '.' + terminalWriteSeq.toString();
  let backedUp: boolean = false;
  try {
    fs.renameSync(path, backup);
    backedUp = true;
  } catch (e) {
    // 目标不存在
  }
  try {
    fs.renameSync(tmp, path);
  } catch (e) {
    if (backedUp) {
      try { fs.renameSync(backup, path); } catch (e2) { /* 旧内容仍完整保存在 backup */ }
    }
    try { fs.unlinkSync(tmp); } catch (e3) { /* 临时文件可能已被移动 */ }
    throw e as Error;
  }
  if (backedUp) {
    try { fs.unlinkSync(backup); } catch (e) { /* 新文件已就位，备份清理失败不影响结果 */ }
  }
}
export function terminalRenderOptions(preferences: TerminalPreferences, dark: boolean): TerminalRenderOptions {
  const selected: string = dark ? preferences.darkTheme : preferences.lightTheme;
  const theme: TerminalTheme = TERMINAL_THEMES.find((theme: TerminalTheme) => theme.name === selected) ?? TERMINAL_THEMES[0];
  const colors: TerminalColors = {
    background: theme.background, foreground: theme.foreground, cursor: theme.foreground, cursorAccent: theme.background,
    selectionBackground: '#64748b80', selectionForeground: theme.foreground,
    black: '#1d2021', red: '#e06c75', green: '#98c379', yellow: '#e5c07b', blue: '#61afef', magenta: '#c678dd', cyan: '#56b6c2', white: '#abb2bf',
    brightBlack: '#5c6370', brightRed: '#e06c75', brightGreen: '#98c379', brightYellow: '#e5c07b', brightBlue: '#61afef', brightMagenta: '#c678dd', brightCyan: '#56b6c2', brightWhite: '#ffffff', extendedAnsi: []
  };
  const result: TerminalRenderOptions = { fontFamily: preferences.fontFamily, fontSize: preferences.fontSize, fontPath: preferences.fontPath, theme: colors, cursorBlink: true, cursorStyle: 'block', palette: [] };
  const custom: boolean = dark ? preferences.darkCustom : preferences.lightCustom;
  if (!custom) { return result; }
  const config: string = dark ? preferences.darkConfig : preferences.lightConfig;
  for (const line of config.split('\n')) {
    const text: string = line.trim();
    if (!text || text.startsWith('#')) { continue; }
    const equal: number = text.indexOf('=');
    if (equal < 1) { throw new Error('配置行需要 key = value'); }
    const key: string = text.substring(0, equal).trim();
    const value: string = text.substring(equal + 1).trim().replace(/^"|"$/g, '');
    const color: string = value.startsWith('#') ? value : '#' + value;
    if (['background', 'foreground', 'cursor-color', 'cursor-text', 'selection-background', 'selection-foreground'].includes(key) && !/^#[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$/.test(color)) {
      throw new Error(key + ' 需要十六进制颜色');
    }
    switch (key) {
      case 'background': colors.background = color; break;
      case 'foreground': colors.foreground = color; break;
      case 'cursor-color': colors.cursor = color; break;
      case 'cursor-text': colors.cursorAccent = color; break;
      case 'selection-background': colors.selectionBackground = color; break;
      case 'selection-foreground': colors.selectionForeground = color; break;
      case 'font-family': if (preferences.followTheme) { result.fontFamily = value; result.fontPath = ''; } break;
      case 'font-size': if (preferences.followTheme) { result.fontSize = Number(value); } break;
      case 'cursor-style':
        if (!['block', 'bar', 'beam', 'underline'].includes(value)) { throw new Error('cursor-style 需要 block、bar、beam 或 underline'); }
        result.cursorStyle = value === 'bar' ? 'bar' : value === 'underline' ? 'underline' : value === 'beam' ? 'bar' : 'block'; break;
      case 'cursor-style-blink':
        if (value !== 'true' && value !== 'false') { throw new Error('cursor-style-blink 需要 true 或 false'); }
        result.cursorBlink = value === 'true'; break;
      case 'palette': {
        const separator: number = value.indexOf('=');
        const index: number = Number(value.substring(0, separator));
        const entry: string = value.substring(separator + 1).trim();
        if (separator < 1 || !Number.isInteger(index) || index < 0 || index > 255 || !/^#?[0-9a-fA-F]{6}$/.test(entry)) { throw new Error('palette 需要 0..255=#RRGGBB'); }
        const paletteColor: string = entry.startsWith('#') ? entry : '#' + entry;
        result.palette[index] = paletteColor;
        break;
      }
      default: throw new Error('当前终端尚不支持配置项 ' + key);
    }
  }
  if (!Number.isFinite(result.fontSize) || result.fontSize < 8 || result.fontSize > 32) { throw new Error('字号范围为 8–32'); }
  return result;
}
