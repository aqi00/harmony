import { XmlLite } from './XmlLite';
import { CellRef, XlCell, XlMerge, XlSheet } from './XlsxModel';

export interface SheetReadResult {
  /** <drawing r:id="rId1"/> 的关系 Id，供上层解析图片锚点 */
  drawingRelId: string;
}

/**
 * xl/worksheets/sheetN.xml 解析（ECMA-376 §18.3）。
 *
 * 单元格的值不做格式化，只保留 type + 原始 <v> 文本 + 样式索引，
 * 数字/日期格式化留给渲染层按 styles.xml 的格式代码执行。
 */
export class WorksheetReader {

  static read(xml: string, shared: string[], sheet: XlSheet): SheetReadResult {
    WorksheetReader.readFormatPr(xml, sheet);
    WorksheetReader.readFreeze(xml, sheet);
    WorksheetReader.readCols(xml, sheet);
    WorksheetReader.readRows(xml, shared, sheet);
    WorksheetReader.readMerges(xml, sheet);
    return { drawingRelId: WorksheetReader.readDrawingRef(xml) };
  }

  private static readFormatPr(xml: string, sheet: XlSheet): void {
    const attrs = XmlLite.firstAttrs(xml, 'sheetFormatPr');
    const drh = XmlLite.attr(attrs, 'defaultRowHeight');
    if (drh.length > 0) {
      const v = Number(drh);
      if (!Number.isNaN(v) && v > 0) sheet.defaultRowHeight = v;
    }
    const dcw = XmlLite.attr(attrs, 'defaultColWidth');
    if (dcw.length === 0) {
      const bcw = XmlLite.attr(attrs, 'baseColWidth');
      if (bcw.length > 0) {
        const v = Number(bcw);
        if (!Number.isNaN(v) && v > 0) sheet.defaultColWidth = v;
      }
    } else {
      const v = Number(dcw);
      if (!Number.isNaN(v) && v > 0) sheet.defaultColWidth = v;
    }
  }

  /** 冻结窗格：state="frozen" 时 xSplit/ySplit 是固定的列数/行数。 */
  private static readFreeze(xml: string, sheet: XlSheet): void {
    const panes = XmlLite.findAll(xml, 'pane');
    if (panes.length === 0) return;
    const attrs = panes[0].attrs;
    const state = XmlLite.attr(attrs, 'state');
    if (state !== 'frozen' && state !== 'frozenSplit') return;
    const xs = Number(XmlLite.attr(attrs, 'xSplit'));
    const ys = Number(XmlLite.attr(attrs, 'ySplit'));
    if (!Number.isNaN(xs) && xs > 0) sheet.freezeCol = Math.round(xs);
    if (!Number.isNaN(ys) && ys > 0) sheet.freezeRow = Math.round(ys);
  }

  /** <col min max width customWidth hidden>：一个 col 元素可覆盖一段列。 */
  private static readCols(xml: string, sheet: XlSheet): void {
    const colsXml = XmlLite.firstBody(xml, 'cols');
    if (colsXml.length === 0) return;
    const list = XmlLite.findAll(colsXml, 'col');
    for (let i = 0; i < list.length; i++) {
      const attrs = list[i].attrs;
      let min = Number(XmlLite.attr(attrs, 'min'));
      let max = Number(XmlLite.attr(attrs, 'max'));
      if (Number.isNaN(min)) min = 1;
      if (Number.isNaN(max)) max = min;
      if (max < min) max = min;
      // 有些文件写 max="16384" 表示整表统一宽度，限制展开规模避免撑爆 Map
      const span = Math.min(max - min, 4096);
      const width = Number(XmlLite.attr(attrs, 'width'));
      const hidden = XmlLite.attr(attrs, 'hidden') === '1';
      for (let c = 0; c <= span; c++) {
        const idx = (min - 1) + c;
        if (hidden) sheet.hiddenCols.set(idx, true);
        if (!Number.isNaN(width) && width > 0) sheet.colWidths.set(idx, width);
      }
    }
  }

  private static readRows(xml: string, shared: string[], sheet: XlSheet): void {
    const dataXml = XmlLite.firstBody(xml, 'sheetData');
    if (dataXml.length === 0) return;
    const rows = XmlLite.findAll(dataXml, 'row');
    let autoRow = 0;
    for (let i = 0; i < rows.length; i++) {
      const attrs = rows[i].attrs;
      const rText = XmlLite.attr(attrs, 'r');
      let rowIdx = rText.length > 0 ? Number(rText) - 1 : autoRow;
      if (Number.isNaN(rowIdx) || rowIdx < 0) rowIdx = autoRow;
      autoRow = rowIdx + 1;

      const ht = Number(XmlLite.attr(attrs, 'ht'));
      if (!Number.isNaN(ht) && ht > 0) sheet.rowHeights.set(rowIdx, ht);
      if (XmlLite.attr(attrs, 'hidden') === '1') sheet.hiddenRows.set(rowIdx, true);
      if (rowIdx > sheet.maxRow) sheet.maxRow = rowIdx;

      const cells = XmlLite.findAll(rows[i].body, 'c');
      let autoCol = -1;
      for (let k = 0; k < cells.length; k++) {
        const cell = WorksheetReader.readCell(cells[k].attrs, cells[k].body, shared);
        let col = CellRef.colOf(XmlLite.attr(cells[k].attrs, 'r'));
        if (col < 0) col = autoCol + 1;
        autoCol = col;
        if (col < 0) continue;
        sheet.set(rowIdx, col, cell);
      }
    }
  }

  private static readCell(attrs: string, body: string, shared: string[]): XlCell {
    let type = XmlLite.attr(attrs, 't');
    if (type.length === 0) type = 'n';
    const sText = XmlLite.attr(attrs, 's');
    let styleId = sText.length > 0 ? Number(sText) : 0;
    if (Number.isNaN(styleId) || styleId < 0) styleId = 0;

    let value = '';
    if (type === 'inlineStr') {
      const isXml = XmlLite.firstBody(body, 'is');
      const ts = XmlLite.findAll(isXml, 't');
      for (let i = 0; i < ts.length; i++) value += XmlLite.decode(ts[i].body);
    } else {
      value = XmlLite.decode(XmlLite.firstBody(body, 'v'));
      if (type === 's') {
        // 共享字符串：把索引换成正文；越界时退化为空串而不是显示索引号
        const idx = Number(value);
        value = (!Number.isNaN(idx) && idx >= 0 && idx < shared.length) ? shared[idx] : '';
      }
    }
    const formula = XmlLite.decode(XmlLite.firstBody(body, 'f'));
    const cell: XlCell = { styleId: styleId, type: type, value: value, formula: formula };
    return cell;
  }

  /** <mergeCells><mergeCell ref="A1:B2"/></mergeCells>（部分写入器用 sqref）。 */
  private static readMerges(xml: string, sheet: XlSheet): void {
    const container = XmlLite.firstBody(xml, 'mergeCells');
    if (container.length === 0) return;
    const list = XmlLite.findAll(container, 'mergeCell');
    for (let i = 0; i < list.length; i++) {
      let ref = XmlLite.attr(list[i].attrs, 'ref');
      if (ref.length === 0) ref = XmlLite.attr(list[i].attrs, 'sqref');
      if (ref.length === 0) continue;
      const parts = ref.split(' ');
      for (let k = 0; k < parts.length; k++) {
        const merge = WorksheetReader.parseRange(parts[k]);
        if (merge !== null) sheet.merges.push(merge);
      }
    }
  }

  static parseRange(ref: string): XlMerge | null {
    const colon = ref.indexOf(':');
    if (colon < 0) return null;
    const a = ref.substring(0, colon).replace(/\$/g, '');
    const b = ref.substring(colon + 1).replace(/\$/g, '');
    const c1 = CellRef.colOf(a);
    const r1 = CellRef.rowOf(a);
    const c2 = CellRef.colOf(b);
    const r2 = CellRef.rowOf(b);
    if (c1 < 0 || r1 < 0 || c2 < 0 || r2 < 0) return null;
    const merge: XlMerge = {
      r1: Math.min(r1, r2),
      c1: Math.min(c1, c2),
      r2: Math.max(r1, r2),
      c2: Math.max(c1, c2)
    };
    return merge;
  }

  private static readDrawingRef(xml: string): string {
    const attrs = XmlLite.firstAttrs(xml, 'drawing');
    let id = XmlLite.attr(attrs, 'r:id');
    if (id.length === 0) id = XmlLite.attr(attrs, 'id');
    return id;
  }
}
