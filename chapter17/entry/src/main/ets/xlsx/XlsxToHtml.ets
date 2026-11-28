import { XlCell, XlMerge, XlSheet, XlsxDoc, CellRef } from './XlsxModel';
import { StyleBook } from './Styles';
import { NumberFormat, FormatOutcome } from './NumberFormat';
import { XmlLite } from './XmlLite';

/** 合并区锚点格需要跨越的行/列数 */
interface MergeSpan {
  rows: number;
  cols: number;
}

/** 合并索引表 */
interface MergeLookup {
  skip: Map<number, boolean>;
  span: Map<number, MergeSpan>;
  /** 跨页合并时，锚点格在上一页，需要借用其内容的单元格 */
  foreign: Map<number, XlCell>;
}

/** 单个单元格的显示内容 */
interface CellView {
  text: string;
  color: string;
  isNumber: boolean;
  isBoolean: boolean;
  /** 正文被截断时，完整内容放这里（渲染成 title） */
  tip: string;
}

/** 一次内联渲染（离线审阅）的单元格总量上限 */
const MAX_RENDER_CELLS: number = 60000;
/** 单页渲染的单元格总量，决定每页行数 */
const PAGE_CELLS: number = 5000;
const MIN_PAGE_ROWS: number = 30;
const MAX_PAGE_ROWS: number = 400;
/** 一次渲染的列数上限 */
const MAX_RENDER_COLS: number = 80;
/** 单元格正文超过该长度只保留摘要，完整内容放 title */
const MAX_CELL_TEXT: number = 200;
/** Web 页面通过名为 xlsxBridge 的 jsProxy 回调 ArkTS */
const BRIDGE = 'xlsxBridge';

/**
 * 单元格网格 → HTML 表格。
 *
 * 输出一个自带样式的完整 HTML 文档，交给 Web 组件 loadData 直接显示：
 * 列宽/行高/合并单元格/字体填充边框都按 styles.xml 还原。
 *
 * 两种模式：
 * - renderPage：只渲染一个工作表的一页，翻页/切表通过 xlsxBridge 回调 ArkTS 重新 loadData，
 *   这样万行大表也不会一次性生成几 MB 文档；
 * - render：把所有工作表内联到一个文档，页内 JS 切换标签，便于在浏览器里离线核对。
 */
export class XlsxToHtml {

  /** 该工作表每页渲染多少行（列越多行越少）。 */
  static pageRows(sheet: XlSheet): number {
    const cols = XlsxToHtml.colCount(sheet);
    let rows = Math.floor(PAGE_CELLS / Math.max(1, cols));
    if (rows < MIN_PAGE_ROWS) rows = MIN_PAGE_ROWS;
    if (rows > MAX_PAGE_ROWS) rows = MAX_PAGE_ROWS;
    return rows;
  }

  static colCount(sheet: XlSheet): number {
    const cols = sheet.maxCol + 1;
    return cols > MAX_RENDER_COLS ? MAX_RENDER_COLS : Math.max(0, cols);
  }

  static pageCount(sheet: XlSheet): number {
    const rows = sheet.maxRow + 1;
    if (rows <= 0) return 1;
    return Math.floor((rows - 1) / XlsxToHtml.pageRows(sheet)) + 1;
  }

  /** 分页模式：单个工作表 + 标签栏 + 翻页条。 */
  static renderPage(doc: XlsxDoc, imageResolver: (part: string) => string,
    sheetIndex: number, pageIndex: number): string {
    const sheet = sheetIndex < doc.sheets.length ? doc.sheets[sheetIndex] : null;
    const sb = new StringBuilder();
    sb.append(XlsxToHtml.head(doc, true));
    if (sheet === null) {
      sb.append('<div class="empty">没有可显示的工作表。</div>');
      return sb.finish();
    }
    const perPage = XlsxToHtml.pageRows(sheet);
    const total = Math.max(0, sheet.maxRow + 1);
    let pages = XlsxToHtml.pageCount(sheet);
    if (pageIndex < 0) pageIndex = 0;
    if (pageIndex >= pages) pageIndex = Math.max(0, pages - 1);
    const rowStart = pageIndex * perPage;
    const rowCount = Math.max(0, Math.min(perPage, total - rowStart));

    sb.append(XlsxToHtml.tabs(doc, sheetIndex, true));
    if (total === 0) {
      sb.append('<div class="empty">' + XlsxToHtml.esc(sheet.name) + ' 是空工作表。</div>');
    } else {
      sb.append(XlsxToHtml.tableFor(doc, sheet, imageResolver, rowStart, rowCount));
      sb.append(XlsxToHtml.pager(sheet, pageIndex, pages, rowStart, rowCount, total));
    }
    return sb.finish();
  }

  /** 离线审阅模式：所有工作表内联，页内 JS 切换。 */
  static render(doc: XlsxDoc, imageResolver: (part: string) => string): string {
    const sb = new StringBuilder();
    sb.append(XlsxToHtml.head(doc, false));
    if (doc.sheets.length === 0) {
      sb.append('<div class="empty">没有可显示的工作表。</div>');
      return sb.finish();
    }
    sb.append(XlsxToHtml.tabs(doc, 0, false));
    for (let i = 0; i < doc.sheets.length; i++) {
      const sheet = doc.sheets[i];
      const cols = XlsxToHtml.colCount(sheet);
      const budget = cols > 0 ? Math.max(1, Math.floor(MAX_RENDER_CELLS / cols)) : 0;
      sb.append('<div class="sheetwrap" id="xl' + i + '" style="display:' + (i === 0 ? 'block' : 'none') + '">');
      if (cols <= 0 || sheet.maxRow < 0) {
        sb.append('<div class="empty">' + XlsxToHtml.esc(sheet.name) + ' 是空工作表。</div>');
      } else {
        sb.append(XlsxToHtml.tableFor(doc, sheet, imageResolver, 0, budget));
      }
      sb.append('</div>');
    }
    sb.append('<script>function xlLocal(n){var i=0;for(;;i++){var e=document.getElementById("xl"+i);' +
      'if(!e)break;e.style.display=(i===n)?"block":"none";var b=document.getElementById("xlb"+i);' +
      'if(b)b.className=i===n?"tab on":"tab";}}</script>');
    return sb.finish();
  }

  private static head(doc: XlsxDoc, paged: boolean): string {
    const sb = new StringBuilder();
    sb.append('<!DOCTYPE html><html><head><meta charset="utf-8">');
    sb.append('<meta name="viewport" content="width=device-width,initial-scale=1">');
    sb.append('<title>xlsx</title><style>');
    sb.append(XlsxToHtml.baseCss());
    sb.append(XlsxToHtml.styleCss(doc));
    sb.append('</style></head><body>');
    sb.append('<div class="meta">');
    sb.append(XlsxToHtml.esc(doc.docTitle));
    if (doc.date1904) sb.append('<span class="tag">1904 日期系统</span>');
    for (let i = 0; i < doc.notes.length; i++) {
      sb.append('<span class="tag">' + XlsxToHtml.esc(doc.notes[i]) + '</span>');
    }
    sb.append('</div>');
    if (paged) {
      // 页内控件统一走 xlGo：优先回调 ArkTS 代理，代理不存在时静默忽略
      sb.append('<script>function xlGo(op,n){try{var b=window.' + BRIDGE + ';' +
        'if(b&&b[op])b[op](Math.floor(n));}catch(e){}}</script>');
    }
    return sb.toString();
  }

  private static tabs(doc: XlsxDoc, active: number, paged: boolean): string {
    let html = '<div class="tabs">';
    for (let i = 0; i < doc.sheets.length; i++) {
      const go = paged ? 'xlGo(\'sheet\',' + i + ')' : 'xlLocal(' + i + ')';
      html += '<button id="xlb' + i + '" class="tab' + (i === active ? ' on' : '') + '" onclick="' + go + '">' +
        XlsxToHtml.esc(doc.sheets[i].name) + '</button>';
    }
    return html + '</div>';
  }

  private static pager(sheet: XlSheet, pageIndex: number, pages: number,
    rowStart: number, rowCount: number, total: number): string {
    const last = rowStart + rowCount;
    const cols = XlsxToHtml.colCount(sheet);
    const btn = (label: string, target: number, enabled: boolean): string => {
      if (!enabled) return '<button class="pg off">' + label + '</button>';
      return '<button class="pg" onclick="xlGo(\'page\',' + target + ')">' + label + '</button>';
    };
    let html = '<div class="pager">';
    html += btn('首页', 0, pageIndex > 0);
    html += btn('上一页', pageIndex - 1, pageIndex > 0);
    html += '<span class="pginfo">第 ' + (rowStart + 1) + '-' + last + ' 行 / 共 ' + total + ' 行' +
      '（' + (pageIndex + 1) + '/' + pages + ' 页' + (cols < sheet.maxCol + 1
        ? '，只显示前 ' + cols + ' 列' : '') + '）</span>';
    html += btn('下一页', pageIndex + 1, pageIndex + 1 < pages);
    html += btn('末页', pages - 1, pageIndex + 1 < pages);
    html += '<input class="pgin" id="xlpg" type="number" min="1" max="' + pages + '" value="' +
      (pageIndex + 1) + '"><button class="pg" onclick="xlGo(\'page\',(document.getElementById(\'xlpg\')' +
      '.value-1))">跳转</button>';
    return html + '</div>';
  }

  private static styleCss(doc: XlsxDoc): string {
    let css = '';
    // 收集出现过的样式索引，跳过没有单元格的 xf，HTML 更小
    const used: Map<number, boolean> = new Map<number, boolean>();
    for (let s = 0; s < doc.sheets.length; s++) {
      doc.sheets[s].cells.forEach((cell: XlCell) => {
        used.set(cell.styleId, true);
      });
    }
    const ids: number[] = [];
    used.forEach((v: boolean, k: number) => {
      ids.push(k);
    });
    ids.sort((a: number, b: number) => a - b);
    for (let i = 0; i < ids.length; i++) {
      const cssText = doc.styles.cssFor(ids[i]);
      if (cssText.length === 0) continue;
      css += 'td.x' + ids[i] + '{' + cssText + '}';
    }
    return css;
  }

  /** 渲染 [rowStart, rowStart+rowCount) 这段行。 */
  private static tableFor(doc: XlsxDoc, sheet: XlSheet,
    imageResolver: (part: string) => string, rowStart: number, rowCount: number): string {
    const sb = new StringBuilder();
    const cols = XlsxToHtml.colCount(sheet);
    const rows = Math.min(rowCount, sheet.maxRow + 1 - rowStart);
    if (cols <= 0 || rows <= 0) return '';

    const spans = XlsxToHtml.mergeLookup(sheet, rowStart, rows, cols);
    const imageByCell = XlsxToHtml.imageMap(sheet, imageResolver, rowStart, rows, cols);
    const rowEnd = rowStart + rows;

    sb.append('<div class="scroll"><table class="grid">');
    sb.append('<colgroup><col class="rowhdr">');
    const defaultColChars = sheet.defaultColWidth;
    for (let c = 0; c < cols; c++) {
      let chars = defaultColChars;
      const w = sheet.colWidths.get(c);
      if (w !== undefined) chars = w;
      if (sheet.hiddenCols.get(c) === true) chars = 0.6;
      sb.append('<col style="width:' + doc.styles.colWidthPx(chars) + 'px">');
    }
    sb.append('</colgroup><thead><tr><th class="corner"></th>');
    for (let c = 0; c < cols; c++) {
      // 隐藏列压窄但保留，用暗色表头提示「原表里这列是隐藏的」
      const hid = sheet.hiddenCols.get(c) === true;
      sb.append('<th class="colhdr' + (hid ? ' hid' : '') + '">' + CellRef.colName(c) + '</th>');
    }
    sb.append('</tr></thead><tbody>');

    // 冻结窗格需要的累计偏移：从第 0 行/第 0 列起算，翻页后仍然对齐
    const headerPx = 24;
    const rowHdrPx = 46;
    let stickyTop = headerPx;
    const rowTop: number[] = [];
    for (let r = 0; r < rowEnd; r++) {
      rowTop.push(stickyTop);
      if (r < sheet.freezeRow) {
        let h = sheet.defaultRowHeight;
        const ht = sheet.rowHeights.get(r);
        if (ht !== undefined) h = ht;
        stickyTop += StyleBook.rowHeightPx(h);
      }
    }
    let stickyLeft = rowHdrPx;
    const colLeft: number[] = [];
    for (let c = 0; c < cols; c++) {
      colLeft.push(stickyLeft);
      if (c < sheet.freezeCol) {
        const w = sheet.colWidths.get(c);
        stickyLeft += doc.styles.colWidthPx(w === undefined ? defaultColChars : w);
      }
    }

    for (let r = rowStart; r < rowEnd; r++) {
      const hiddenRow = sheet.hiddenRows.get(r) === true;
      let h = sheet.defaultRowHeight;
      const ht = sheet.rowHeights.get(r);
      if (ht !== undefined) h = ht;
      sb.append('<tr style="height:' + StyleBook.rowHeightPx(h) + 'px' + (hiddenRow ? ';display:none' : '') + '">');
      sb.append('<th class="rownum">' + (r + 1) + '</th>');

      for (let c = 0; c < cols; c++) {
        const key = CellRef.key(r, c);
        if (spans.skip.get(key) === true) continue;

        const own = sheet.get(r, c);
        const borrow = spans.foreign.get(key);
        const cell = borrow === undefined ? own : borrow;
        const view = XlsxToHtml.cellView(doc, cell);
        const span = spans.span.get(key);
        const cls: string[] = [];
        if (cell !== null && cell.styleId > 0) cls.push('x' + cell.styleId);
        const explicit = cell !== null && !doc.styles.isGeneralHorizontal(cell.styleId);
        if (!explicit) {
          if (view.isNumber) cls.push('ar');
          else if (view.isBoolean) cls.push('ac');
        }
        let style = '';
        if (view.color.length > 0) style += 'color:' + view.color + ';';
        if (r < sheet.freezeRow) {
          cls.push('frz');
          style += 'position:sticky;top:' + rowTop[r] + 'px;';
        }
        if (c < sheet.freezeCol) {
          cls.push('frzc');
          style += 'position:sticky;left:' + colLeft[c] + 'px;';
        }
        let titleText = '';
        if (cell !== null && cell.formula.length > 0) titleText = '=' + cell.formula;
        if (view.tip.length > 0) titleText = titleText.length > 0 ? titleText + '\n' + view.tip : view.tip;
        const title = titleText.length > 0 ? ' title="' + XlsxToHtml.esc(titleText) + '"' : '';
        let attrs = '';
        if (cls.length > 0) attrs += ' class="' + cls.join(' ') + '"';
        if (style.length > 0) attrs += ' style="' + style + '"';
        if (span !== undefined) {
          if (span.rows > 1) attrs += ' rowspan="' + span.rows + '"';
          if (span.cols > 1) attrs += ' colspan="' + span.cols + '"';
        }
        sb.append('<td' + attrs + title + '>' + view.text + (imageByCell.get(key) ?? '') + '</td>');
      }
      sb.append('</tr>');
    }
    sb.append('</tbody></table></div>');
    return sb.toString();
  }

  /** 合并单元格索引：被覆盖的格跳过，锚点格带 rowspan/colspan。 */
  private static mergeLookup(sheet: XlSheet, rowStart: number, rowCount: number,
    cols: number): MergeLookup {
    const skip: Map<number, boolean> = new Map<number, boolean>();
    const span: Map<number, MergeSpan> = new Map<number, MergeSpan>();
    const foreign: Map<number, XlCell> = new Map<number, XlCell>();
    const rowEnd = rowStart + rowCount - 1;
    for (let i = 0; i < sheet.merges.length; i++) {
      const m: XlMerge = sheet.merges[i];
      const r2 = Math.min(m.r2, rowEnd);
      const c2 = Math.min(m.c2, cols - 1);
      if (m.r1 > rowEnd || m.c1 >= cols) continue;
      // 合并区从上一页延伸过来时，锚点不在本页，把内容挪到本页第一行显示
      const top = m.r1 < rowStart ? rowStart : m.r1;
      const rowSpan = r2 - top + 1;
      const colSpan = c2 - m.c1 + 1;
      const s: MergeSpan = { rows: rowSpan > 1 ? rowSpan : 1, cols: colSpan > 1 ? colSpan : 1 };
      if (rowSpan > 1 || colSpan > 1) {
        const shownKey = CellRef.key(top, m.c1);
        span.set(shownKey, s);
        if (top !== m.r1) {
          const anchor = sheet.get(m.r1, m.c1);
          if (anchor !== null) foreign.set(shownKey, anchor);
        }
        for (let r = top; r <= r2; r++) {
          for (let c = m.c1; c <= c2; c++) {
            if (r === top && c === m.c1) continue;
            skip.set(CellRef.key(r, c), true);
          }
        }
      }
    }
    return { skip: skip, span: span, foreign: foreign };
  }

  /** 预先把图片按锚点单元格归组，避免逐格遍历整个图片列表。 */
  private static imageMap(sheet: XlSheet, imageResolver: (part: string) => string,
    rowStart: number, rowCount: number, cols: number): Map<number, string> {
    const map: Map<number, string> = new Map<number, string>();
    const rowEnd = rowStart + rowCount;
    for (let i = 0; i < sheet.images.length; i++) {
      const img = sheet.images[i];
      if (img.row < rowStart || img.row >= rowEnd || img.col >= cols) continue;
      const url = imageResolver(img.part);
      if (url.length === 0) continue;
      const tag = '<img class="cellimg" src="' + url + '" alt=""/>';
      const key = CellRef.key(img.row, img.col);
      const prev = map.get(key);
      map.set(key, prev === undefined ? tag : prev + tag);
    }
    return map;
  }

  /** 按数字格式把原始值转成显示文本；文本内容做 HTML 转义并保留换行。 */
  static cellView(doc: XlsxDoc, cell: XlCell | null): CellView {
    const empty: CellView = { text: '', color: '', isNumber: false, isBoolean: false, tip: '' };
    if (cell === null) return empty;
    const type = cell.type;
    const numeric = type === 'n' || type.length === 0;
    const code = doc.styles.numFmtCode(cell.styleId);
    const isDate = doc.styles.isDateFormat(cell.styleId);
    if (cell.value.length === 0 && type !== 'b' && type !== 'e') {
      // 写入器没缓存计算结果时，退化成显示公式本身，至少能看出这一格是什么
      if (cell.formula.length > 0) {
        return {
          text: XlsxToHtml.esc('=' + cell.formula),
          color: '', isNumber: false, isBoolean: false, tip: ''
        };
      }
      empty.isNumber = numeric;
      return empty;
    }
    const out: FormatOutcome = NumberFormat.formatEx(cell.value, code, isDate, doc.date1904, type);
    let tip = '';
    let value = out.text;
    if (value.length > MAX_CELL_TEXT) {
      tip = value;
      value = value.substring(0, MAX_CELL_TEXT);
    }
    return {
      text: XlsxToHtml.esc(value).split('\n').join('<br>'),
      color: out.color,
      isNumber: numeric || type === 'd',
      isBoolean: type === 'b',
      tip: tip
    };
  }

  private static esc(s: string): string {
    return XmlLite.escapeHtml(s);
  }

  /**
   * 基础样式。
   * 注意选择器权重：.grid td 与 td.xN 同为「1 类 + 1 元素」，后出现的 td.xN 生效，
   * 这样 styles.xml 的自动换行、对齐才能覆盖这里的 nowrap。
   */
  private static baseCss(): string {
    return 'html,body{margin:0;padding:0;background:#f5f6f7;color:#222;' +
      'font-family:-apple-system,"PingFang SC","Microsoft YaHei",sans-serif;font-size:13px}' +
      '.meta{padding:8px 12px 4px;color:#666;font-size:12px}' +
      '.tag{display:inline-block;margin:0 6px 4px 0;padding:1px 6px;border-radius:8px;' +
      'background:#e8eaed;color:#555;font-size:11px}' +
      '.tabs{display:flex;flex-wrap:wrap;gap:4px;padding:4px 10px 8px}' +
      '.tab{border:1px solid #d0d3d7;background:#fff;color:#444;border-radius:4px 4px 0 0;' +
      'padding:6px 12px;font-size:13px}' +
      '.tab.on{background:#1a73e8;border-color:#1a73e8;color:#fff;font-weight:600}' +
      '.scroll{overflow:auto;max-height:calc(100vh - 190px);background:#fff;' +
      'border:1px solid #d0d3d7;-webkit-overflow-scrolling:touch}' +
      '.grid{border-collapse:separate;border-spacing:0;table-layout:fixed}' +
      '.grid td,.grid th{border:0.5px solid #dcdfe3;padding:2px 5px;white-space:nowrap;' +
      'overflow:hidden;text-overflow:clip;vertical-align:middle;box-sizing:border-box;' +
      'background-clip:padding-box;max-width:360px}' +
      '.grid th{background:#f1f3f4;color:#5f6368;font-weight:600;text-align:center;' +
      'position:sticky;z-index:3;font-size:12px}' +
      'th.colhdr{top:0;height:24px}' +
      'th.hid{background:#dfe3e8;color:#9aa0a6;font-style:italic}' +
      'th.rownum{left:0;width:46px;min-width:46px;z-index:4}' +
      'th.corner{top:0;left:0;width:46px;min-width:46px;z-index:5}' +
      'col.rowhdr{width:46px}' +
      'td.ar{text-align:right}' +
      'td.ac{text-align:center}' +
      'td.frz{z-index:2;background:#fff}' +
      'td.frzc{z-index:2;background:#fff}' +
      'img.cellimg{display:block;max-width:240px;max-height:180px;margin-top:3px}' +
      '.pager{display:flex;flex-wrap:wrap;align-items:center;gap:6px;padding:10px 12px;' +
      'background:#fff;border:1px solid #d0d3d7;border-top:none;font-size:12px}' +
      '.pg{border:1px solid #c7cbd1;background:#f8f9fa;color:#2a6;padding:5px 10px;border-radius:4px;' +
      'font-size:12px}' +
      '.pg.off{color:#bbb;background:#f1f3f4;border-color:#e3e6e8}' +
      '.pginfo{color:#555;margin:0 4px}' +
      '.pgin{width:56px;padding:4px 6px;border:1px solid #c7cbd1;border-radius:4px;font-size:12px}' +
      '.empty{padding:12px;color:#777;font-size:12px;background:#fff;border:1px solid #d0d3d7}';
  }
}

/** 字符串拼接缓冲，避免超长表格上的 O(n^2) 字符串相加 */
class StringBuilder {
  private parts: string[] = [];
  append(s: string): void {
    this.parts.push(s);
  }
  toString(): string {
    return this.parts.join('');
  }
  finish(): string {
    return this.parts.join('') + '</body></html>';
  }
}
