import { StyleBook } from './Styles';

/** 单元格引用（A1 ↔ 行列下标）与 xlsx 数据模型。 */
export class CellRef {
  /** "AB12" → 列下标（0 基）；非法返回 -1。 */
  static colOf(ref: string): number {
    let col = 0;
    let i = 0;
    while (i < ref.length) {
      const c = ref.charAt(i).toUpperCase();
      if (c < 'A' || c > 'Z') break;
      col = col * 26 + (c.charCodeAt(0) - 64);
      i++;
    }
    if (i === 0) return -1;
    return col - 1;
  }

  /** "AB12" → 行下标（0 基）；非法返回 -1。 */
  static rowOf(ref: string): number {
    let i = 0;
    while (i < ref.length) {
      const c = ref.charAt(i);
      if (c < 'A' || c > 'Z') break;
      i++;
    }
    const digits = ref.substring(i).replace(/\$/g, '');
    if (digits.length === 0) return -1;
    const n = parseInt(digits, 10);
    return Number.isNaN(n) || n <= 0 ? -1 : n - 1;
  }

  /** 列下标 → 字母名（0 → A）。 */
  static colName(col: number): string {
    let n = col + 1;
    let out = '';
    while (n > 0) {
      const rem = (n - 1) % 26;
      out = String.fromCharCode(65 + rem) + out;
      n = Math.floor((n - 1) / 26);
    }
    return out;
  }

  /** 稀疏网格的 Map 键：行 * 2^20 + 列（行列上限都在 2^20 内）。 */
  static key(row: number, col: number): number {
    return row * 1048576 + col;
  }
}

/** 一个单元格：样式索引 + 类型 + 原始值 + 公式。 */
export interface XlCell {
  styleId: number;
  /** n / s / str / inlineStr / b / e / d，缺省为 n */
  type: string;
  /** <v> 的文本；inlineStr 时为拼好的字符串；共享字符串时是下标的文本 */
  value: string;
  formula: string;
}

export interface XlMerge {
  r1: number;
  c1: number;
  r2: number;
  c2: number;
}

/** 绘图层锚定到某个单元格的图片。 */
export interface XlImage {
  row: number;
  col: number;
  part: string;
}

export class XlSheet {
  name: string = '';
  cells: Map<number, XlCell> = new Map<number, XlCell>();
  /** 已出现的最大下标（0 基），用于决定渲染范围 */
  maxRow: number = -1;
  maxCol: number = -1;
  merges: XlMerge[] = [];
  colWidths: Map<number, number> = new Map<number, number>();
  hiddenCols: Map<number, boolean> = new Map<number, boolean>();
  rowHeights: Map<number, number> = new Map<number, number>();
  hiddenRows: Map<number, boolean> = new Map<number, boolean>();
  /** sheetFormatPr 默认值：行高（磅）、列宽（字符数） */
  defaultRowHeight: number = 14;
  defaultColWidth: number = 8.43;
  /** 冻结窗格：从顶部/左侧起算的行数/列数 */
  freezeRow: number = 0;
  freezeCol: number = 0;
  images: XlImage[] = [];

  set(row: number, col: number, cell: XlCell): void {
    this.cells.set(CellRef.key(row, col), cell);
    if (row > this.maxRow) this.maxRow = row;
    if (col > this.maxCol) this.maxCol = col;
  }

  get(row: number, col: number): XlCell | null {
    const c = this.cells.get(CellRef.key(row, col));
    return c === undefined ? null : c;
  }
}

/** 解析完成的工作簿。 */
export class XlsxDoc {
  sheets: XlSheet[] = [];
  shared: string[] = [];
  styles: StyleBook = new StyleBook();
  /** workbookPr date1904="1"：Mac 旧版 1904 日期系统 */
  date1904: boolean = false;
  docTitle: string = '';
  /** 共享字符串/工作表数量等诊断信息，渲染到页脚便于排查解析问题 */
  notes: string[] = [];
}
