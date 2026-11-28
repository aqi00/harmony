export class TxtUtils {
  static isEmpty(txt: string | undefined | null): boolean {
    return txt === undefined || txt === null || txt.trim().length === 0;
  }

  static isNotEmpty(txt: string | undefined | null): boolean {
    return !TxtUtils.isEmpty(txt);
  }

  static nullToEmpty(txt: string | undefined | null): string {
    if (txt === undefined || txt === null) return '';
    return txt;
  }

  /** 判断字符串是否为可解析的数值（xlsx 单元格的 <v> 大多是数字文本）。 */
  static isNumeric(txt: string): boolean {
    if (txt.length === 0) return false;
    const n = Number(txt);
    return !Number.isNaN(n);
  }
}
