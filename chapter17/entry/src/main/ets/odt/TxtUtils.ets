/**
 * ArkTS 版 TxtUtils —— 替代 Android com.foobnix.android.utils.TxtUtils。
 */
export class TxtUtils {
  static NON_BREAKE_SPACE: string = '\u00A0';

  static isEmpty(txt: string | undefined | null): boolean {
    return txt === undefined || txt === null || txt.trim().length === 0;
  }

  static isNotEmpty(txt: string | undefined | null): boolean {
    return !TxtUtils.isEmpty(txt);
  }

  static trim(s: string | undefined | null): string {
    if (s === undefined || s === null) return '';
    return s.replace(/\s+/g, ' ').trim();
  }
}
