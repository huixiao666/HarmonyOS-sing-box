import { fileIo as fs } from '@kit.CoreFileKit';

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
  result.fonts = input.fonts ?? result.fonts;
  result.lightCustom = input.lightCustom ?? result.lightCustom;
  result.darkCustom = input.darkCustom ?? result.darkCustom;
  result.lightConfig = input.lightConfig ?? result.lightConfig;
  result.darkConfig = input.darkConfig ?? result.darkConfig;
  result.remembered = input.remembered ?? result.remembered;
  return result;
}
export function loadTerminalPreferences(directory: string): TerminalPreferences {
  const defaults: TerminalPreferences = new TerminalPreferences();
  try {
    const data: TerminalPreferences = JSON.parse(fs.readTextSync(directory + '/tailscale-terminal.json')) as TerminalPreferences;
    return copyTerminalPreferences(data);
  } catch (_) { return defaults; }
}
export function saveTerminalPreferences(directory: string, preferences: TerminalPreferences): void {
  const path: string = directory + '/tailscale-terminal.json';
  const file: fs.File = fs.openSync(path + '.tmp', fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.READ_WRITE);
  try { fs.writeSync(file.fd, JSON.stringify(preferences)); } finally { fs.closeSync(file); }
  fs.renameSync(path + '.tmp', path);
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
