import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

/** 最近文件记录。 */
export interface RecentFile {
  path: string;
  name: string;
  time: number;
}

/** 阅读主题配色。 */
export interface ThemeColors {
  background: string;
  text: string;
  muted: string;
  codeBg: string;
  codeText: string;
  codeInlineText: string;
  border: string;
  link: string;
  quoteBar: string;
  highlight: string;
  toolbar: string;
}

/** 按主题名取配色。 */
export function themeColors(name: string): ThemeColors {
  if (name === 'dark') {
    return {
      background: '#0D1117',
      text: '#E6EDF3',
      muted: '#8B949E',
      codeBg: '#161B22',
      codeText: '#E6EDF3',
      codeInlineText: '#FFA198',
      border: '#30363D',
      link: '#58A6FF',
      quoteBar: '#3D444D',
      highlight: '#3B2E00',
      toolbar: '#161B22'
    };
  }
  if (name === 'sepia') {
    return {
      background: '#F4ECD8',
      text: '#5B4636',
      muted: '#8A7358',
      codeBg: '#EADFC8',
      codeText: '#4C3A2B',
      codeInlineText: '#9C3B1F',
      border: '#D8C9AC',
      link: '#8A5A2B',
      quoteBar: '#C9B48F',
      highlight: '#EFDCA8',
      toolbar: '#EFE4CC'
    };
  }
  return {
    background: '#FFFFFF',
    text: '#1F2328',
    muted: '#6E7781',
    codeBg: '#F6F8FA',
    codeText: '#24292F',
    codeInlineText: '#CF222E',
    border: '#D0D7DE',
    link: '#0969DA',
    quoteBar: '#D0D7DE',
    highlight: '#FFF8C5',
    toolbar: '#FFFFFF'
  };
}

/** 阅读设置。 */
export class ReaderSettings {
  fontSize: number;
  lineHeight: number;
  theme: string;

  constructor(fontSize: number = 16, lineHeight: number = 1.6, theme: string = 'light') {
    this.fontSize = fontSize;
    this.lineHeight = lineHeight;
    this.theme = theme;
  }
}

/**
 * 设置与最近文件的持久化（Preferences）。
 * 对应 Android 端 SettingsRepository / RecentFiles 的职责。
 */
export class SettingsStore {
  private static readonly STORE_NAME: string = 'md_reader_settings';
  private static readonly MAX_RECENTS: number = 10;
  private static store: preferences.Preferences | undefined = undefined;
  private static settings: ReaderSettings = new ReaderSettings();
  private static recents: RecentFile[] = [];

  static async init(context: common.UIAbilityContext): Promise<void> {
    if (SettingsStore.store !== undefined) {
      return;
    }
    const store = await preferences.getPreferences(context, SettingsStore.STORE_NAME);
    SettingsStore.store = store;

    const fontSize = await store.get('fontSize', 16) as number;
    const lineHeight = await store.get('lineHeight', 1.6) as number;
    const theme = await store.get('theme', 'light') as string;
    SettingsStore.settings = new ReaderSettings(fontSize, lineHeight, theme);

    const raw = await store.get('recents', '[]') as string;
    try {
      const parsed = JSON.parse(raw) as RecentFile[];
      if (Array.isArray(parsed)) {
        SettingsStore.recents = parsed;
      }
    } catch (err) {
      SettingsStore.recents = [];
    }
  }

  static getSettings(): ReaderSettings {
    return new ReaderSettings(SettingsStore.settings.fontSize, SettingsStore.settings.lineHeight,
      SettingsStore.settings.theme);
  }

  static async updateSettings(settings: ReaderSettings): Promise<void> {
    SettingsStore.settings = settings;
    const store = SettingsStore.store;
    if (store === undefined) {
      return;
    }
    await store.put('fontSize', settings.fontSize);
    await store.put('lineHeight', settings.lineHeight);
    await store.put('theme', settings.theme);
    await store.flush();
  }

  static getRecents(): RecentFile[] {
    return SettingsStore.recents;
  }

  static async addRecent(name: string, path: string): Promise<void> {
    const next: RecentFile[] = [];
    next.push({ path: path, name: name, time: Date.now() });
    for (let i = 0; i < SettingsStore.recents.length; i++) {
      const item = SettingsStore.recents[i];
      if (item.path !== path && next.length < SettingsStore.MAX_RECENTS) {
        next.push(item);
      }
    }
    SettingsStore.recents = next;
    await SettingsStore.persistRecents();
  }

  static async clearRecents(): Promise<void> {
    SettingsStore.recents = [];
    await SettingsStore.persistRecents();
  }

  private static async persistRecents(): Promise<void> {
    const store = SettingsStore.store;
    if (store === undefined) {
      return;
    }
    await store.put('recents', JSON.stringify(SettingsStore.recents));
    await store.flush();
  }
}
