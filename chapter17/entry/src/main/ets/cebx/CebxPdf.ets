import { PdfCanvas, PdfJpeg, PdfWriter } from './PdfWriter';
import { CebxDocument, CebxPage } from './CebxDocument';
import { CebxFont } from './CebxFont';
import { CebxLayout, LayoutLine, LayoutState, PageMetrics, PageModel, TypeSizes } from './CebxLayout';

/**
 * CEBX -> PDF：每个 CEBX 页排成一页 PDF（页面尺寸逐页读取，支持横/竖混排），
 * 按公文版式输出红头/文号/标题/主送/正文/表格/落款/版记/页码。
 * 包内有 EFC 子集字库时嵌入对应字面（仿宋/小标宋/楷体等），缺字回退 STSong。
 * 坐标/字号换算成 pt。
 */

class PdfLayout {
  canvas: PdfCanvas;
  y: number = 0;
  readonly top: number;
  readonly bottom: number = 72;
  private pdf: PdfWriter;
  private pw: number;
  private ph: number;

  constructor(pdf: PdfWriter, pw: number, ph: number, top: number = -1) {
    this.pdf = pdf;
    this.pw = pw;
    this.ph = ph;
    this.top = top > 0 ? top : ph - 74;
    this.y = this.top;
    this.canvas = pdf.addPage(pw, ph);
  }

  newPage(): void {
    this.canvas = this.pdf.addPage(this.pw, this.ph);
    this.y = this.top;
  }

  ensure(h: number): void {
    if (this.y - h < this.bottom) {
      this.newPage();
    }
  }

  pageWidth(): number {
    return this.pw;
  }

  pageHeight(): number {
    return this.ph;
  }
}

export class CebxPdf {

  /** 1/10mm -> pt */
  private static unitToPt(u: number): number {
    return u / 10 * 72 / 25.4;
  }

  static convert(doc: CebxDocument): Uint8Array {
    const pw: number = CebxPdf.unitToPt(doc.pageWidth);
    const ph: number = CebxPdf.unitToPt(doc.pageHeight);
    const pdf: PdfWriter = new PdfWriter(pw, ph);
    CebxFont.attach(pdf, doc);
    const state: LayoutState = new LayoutState();
    // 预扫描：同一列数的表格列宽（有些续页没有边框矩形）
    for (let i = 0; i < doc.pages.length; i++) {
      const f: number[] | null = CebxLayout.detectPageColumns(doc.pages[i]);
      if (f !== null && !state.fracByCount.has(f.length)) {
        state.fracByCount.set(f.length, f);
      }
    }
    // 先逐页分析：识别法规类文档（含“第X章”体例），这类正文页允许收行距避免溢出续页
    const models: PageModel[] = [];
    const types: TypeSizes[] = [];
    let regulation: boolean = false;
    for (let i = 0; i < doc.pages.length; i++) {
      const page: CebxPage = doc.pages[i];
      const ts: TypeSizes = CebxLayout.computeTypes(page);
      const model: PageModel = CebxLayout.analyzePage(doc, page, ts, state);
      models.push(model);
      types.push(ts);
      if (model.chapters.length > 0) {
        regulation = true;
      }
    }
    // 跨页续段：上页末段未收尾时，下页首段首行不缩进
    CebxLayout.markContinuations(models);
    for (let i = 0; i < doc.pages.length; i++) {
      const page: CebxPage = doc.pages[i];
      const pwPage: number = CebxPdf.unitToPt(page.pageWidth > 0 ? page.pageWidth : doc.pageWidth);
      const phPage: number = CebxPdf.unitToPt(page.pageHeight > 0 ? page.pageHeight : doc.pageHeight);
      CebxPdf.renderPage(pdf, models[i], types[i], page, pwPage, phPage, regulation);
    }
    return pdf.build();
  }

  // ============================================================
  // 单页排版
  // ============================================================
  private static renderPage(pdf: PdfWriter, m: PageModel, ts: TypeSizes, page: CebxPage,
    pw: number, ph: number, regulation: boolean): void {
    if (m.isImagePage) {
      CebxPdf.renderImagePage(pdf, m, pw, ph);
      return;
    }
    if (m.lines.length > 0) {
      CebxPdf.renderLinePage(pdf, m, ts, pw, ph);
      return;
    }
    // CEBX 原版式还原的版心参数（对应引擎 GetPageBox/行位置表）
    const metrics: PageMetrics = CebxLayout.pageMetrics(page);
    // 正文页：无版头/标题/主送/章标题等前置块，且命中行网格时，按原版式首行与行距起排
    const gridPage: boolean = metrics.hasLineGrid() && m.banner === '' && m.bannerImg === null &&
      m.wh === '' && m.title === '' && m.recipient === '' && m.attTop === '' && m.attLine === '' &&
      m.spillover === '' && m.tableHeads.length === 0 && m.chapters.length === 0 &&
      !m.isTable && !m.isImagePage;
    // 版头页：按 CEBX 原版式里版头框的位置起排（公文红头低于默认页边距）
    const topY: number = m.bannerTop > 0 ? ph - CebxPdf.unitToPt(m.bannerTop) :
      (gridPage ? ph - CebxPdf.unitToPt(metrics.lineTop) : -1);
    const st: PdfLayout = new PdfLayout(pdf, pw, ph, topY);
    // 左边距优先采用原版式左边距（如 28mm），未识别时退回默认 66pt
    const ml: number = metrics.leftMargin > 0 ? CebxPdf.unitToPt(metrics.leftMargin) : 66;
    const body: number = ts.body;
    // 正文页版心宽 156mm（公文标准），每行字数 = round(156/字宽)，右边界按此反推。
    // 旧版左右对称取 mr=ml 时每行只排 27 字，页尾会挤出“居民”这类 2 字残行。
    // 所有正文页（含带标题/版头的首页、含“第X章”的章页）都按 156mm 版心：
    // 这些页不满足 gridPage 门控，按对称边距只有 27.5 字/行，会把原版行尾的
    // “土地”“中进驻”这类跨页残句挤成单独一行。表格页维持对称边距（表格宽度不变）。
    // +0.5pt 余量：版心恰好等于 cap 个字宽时，wrap 的浮点累加会把第 cap 个字挤到下一行。
    let mr: number = ml;
    if (!m.isTable && body > 0) {
      const bodyMm: number = body * 0.352778;
      let cap: number = Math.max(10, Math.round(156.0 / bodyMm));
      // 逐字页实测的原版行容量（如联合公告 148mm 版心 = 35/40 字）优先
      if (m.capEm >= 20 && m.capEm < cap) {
        cap = m.capEm;
      }
      const maxCw: number = pw - ml - 36;
      mr = pw - ml - Math.min(cap * body + 0.5, maxCw);
    }
    const contentW: number = pw - ml - mr;

    // ---- 红头 ----
    if (m.bannerImg !== null) {
      const img: PdfJpeg | null = PdfJpeg.parse(m.bannerImg);
      if (img !== null) {
        const name: string = pdf.addImage(img);
        let w: number = Math.min(contentW, 640);
        let h: number = w * img.height / img.width;
        const maxH: number = ph * 0.16;
        if (h > maxH) {
          h = maxH;
          w = h * img.width / img.height;
        }
        st.y -= h;
        st.canvas.image(ml + (contentW - w) / 2, st.y, w, h, name);
        st.y -= 14;
      }
    }
    if (m.banner !== '') {
      let size: number = ts.banner;
      if (m.bannerSmall) {
        // 联合公告版头是机关名称整行排布，按内容宽度限高
        const fit: number = contentW / (m.banner.length + 1);
        size = Math.min(size, Math.min(ts.body * 2.2, fit));
      }
      const w: number = CebxPdf.measure(m.banner, size);
      st.y -= size * 0.95;
      st.canvas.text(ml + (contentW - w) / 2, st.y, size, m.banner, true, 0.83, 0, 0);
      st.y -= size * 0.38;
    }

    // ---- 红杠（有红头时）----
    if (m.banner !== '' || m.bannerImg !== null) {
      st.y -= 6;
      st.canvas.line(ml, st.y, pw - mr, st.y, 1.6, 0.83, 0, 0);
      st.y -= 16;
    }

    // ---- 文号 ----
    if (m.wh !== '') {
      const w: number = CebxPdf.measure(m.wh, body);
      st.y -= body * 0.9;
      st.canvas.text(ml + (contentW - w) / 2, st.y, body, m.wh, false, 0, 0, 0);
      st.y -= body * 0.7 + 16;
    }

    // ---- 附件标记（标题上方顶格，如“附件”）----
    if (m.attTop !== '') {
      st.ensure(body * 1.8);
      st.y -= body * 0.9;
      st.canvas.text(ml, st.y, body, m.attTop, false, 0, 0, 0);
      st.y -= body * 0.6;
    }

    // ---- 标题 ----
    if (m.title !== '') {
      let size: number = ts.title;
      let lines: string[] = CebxPdf.wrap(m.title, size, contentW, contentW);
      // 只差几个字时压缩字号保持一行，避免出现“知”这样的孤字
      // 阈值 1.25×正文：wuxi p1 标题压缩后 20.8pt 仍大字加粗，
      // 若按 1.35 则差 0.7pt 不触发，末行只剩“知”一个字
      if (lines.length > 1 && lines[lines.length - 1].length <= 3) {
        const fullW: number = CebxPdf.measure(m.title, size);
        const fit: number = size * contentW / fullW * 0.98;
        if (fit >= body * 1.25) {
          size = fit;
          lines = [m.title];
        }
      }
      st.ensure(lines.length * size * 1.55 + size);
      for (let i = 0; i < lines.length; i++) {
        st.ensure(size * 1.55);
        const w: number = CebxPdf.measure(lines[i], size);
        st.y -= size * 1.0;
        st.canvas.text(ml + (contentW - w) / 2, st.y, size, lines[i], true, 0, 0, 0);
        st.y -= size * 0.55;
      }
      st.y -= 14;
    }

    // ---- 附件标记行 ----
    if (m.attLine !== '') {
      st.ensure(body * 1.8);
      const w: number = CebxPdf.measure(m.attLine, body);
      st.y -= body * 0.9;
      st.canvas.text(ml + (contentW - w) / 2, st.y, body, m.attLine, false, 0, 0, 0);
      st.y -= body * 0.9;
    }

    // ---- 续页溢出文字（上一行单元格跨页残留）----
    if (m.spillover !== '') {
      CebxPdf.drawParagraph(st, m.spillover, body * 0.85, ml, contentW, 0, 1.5, false);
    }

    // ---- 附件标题（表格前逐行标题）----
    for (let i = 0; i < m.tableHeads.length; i++) {
      const txt: string = m.tableHeads[i];
      if (i === 0) {
        const size: number = body + 4;
        const lines: string[] = CebxPdf.wrap(txt, size, contentW, contentW);
        st.ensure(lines.length * size * 1.55 + size);
        for (let k = 0; k < lines.length; k++) {
          st.ensure(size * 1.55);
          const w: number = CebxPdf.measure(lines[k], size);
          st.y -= size * 1.0;
          st.canvas.text(ml + (contentW - w) / 2, st.y, size, lines[k], true, 0, 0, 0);
          st.y -= size * 0.55;
        }
      } else {
        const size: number = body + 1;
        CebxPdf.drawParagraph(st, txt, size, ml, contentW, 0, 1.6, true);
      }
    }
    if (m.tableHeads.length > 0) {
      st.y -= 8;
    }

    // ---- 主送机关（顶格）----
    if (m.recipient !== '') {
      CebxPdf.drawParagraph(st, m.recipient, body, ml, contentW, 0, 1.72, false);
    }

    // ---- 正文段落（首行缩进两字；续排段不缩进）----
    if (m.paras.length > 0) {
      // 段落较多时按可用高度收一点行距，避免只挤出几行形成几乎空白的续页
      let total: number = 0;
      for (let i = 0; i < m.paras.length; i++) {
        const ind: number = i === 0 && m.contFromPrev ? 0 : body * 2;
        total += CebxPdf.wrap(m.paras[i], body, contentW - ind, contentW).length;
      }
      let lf: number = 1.72;
      if (gridPage && metrics.linePitch > 0) {
        // 行距按原版式行网格（如 104 单位 = 29.4pt 对 15.874pt 正文 ≈ 1.86）
        const gp: number = CebxPdf.unitToPt(metrics.linePitch) / body;
        lf = gp < 1.45 ? 1.45 : (gp > 2.1 ? 2.1 : gp);
      }
      const avail: number = st.y - st.bottom;
      // 逐 CEBX 页输出一页 PDF：本页内容放不下时按可用高度收行距
      if (total > 0 && total * body * lf > avail) {
        const need: number = avail * 0.97 / (total * body);
        if (need >= 1.3) {
          lf = need;
        } else if (gridPage) {
          // 该页 token 比原版式行数多时，网格起点放不下重排结果，
          // 退回默认上边距（与 PdfLayout 默认 top 一致）保证逐页 1:1
          st.y = ph - 74;
          const need2: number = (st.y - st.bottom) * 0.97 / (total * body);
          lf = need2 >= 1.3 ? need2 : 1.3;
        } else {
          lf = 1.3;
        }
      }
      for (let i = 0; i < m.paras.length; i++) {
        const ind: number = i === 0 && m.contFromPrev ? 0 : body * 2;
        if (m.chapters.indexOf(i) >= 0) {
          CebxPdf.drawChapter(st, m.paras[i], body, ml, contentW);
        } else {
          CebxPdf.drawParagraph(st, m.paras[i], body, ml, contentW, ind, lf, false);
        }
      }
    }

    // ---- 表格 ----
    if (m.isTable) {
      CebxPdf.drawTable(st, m, ts, ml, contentW);
    }

    // ---- 落款 ----
    if (m.sigOffice !== '' || m.sigDate !== '') {
      st.ensure(body * 4.6);
      st.y -= body * 1.3;
      const rightX: number = pw - mr - 30;
      if (m.sigOffice !== '') {
        const w: number = CebxPdf.measure(m.sigOffice, body);
        st.y -= body * 0.9;
        st.canvas.text(rightX - w, st.y, body, m.sigOffice, false, 0, 0, 0);
        st.y -= body * 1.0;
      }
      if (m.sigDate !== '') {
        const w: number = CebxPdf.measure(m.sigDate, body);
        st.y -= body * 0.9;
        st.canvas.text(rightX - w, st.y, body, m.sigDate, false, 0, 0, 0);
        st.y -= body * 1.0;
      }
    }

    // ---- 附注（此件公开发布 等）----
    if (m.note !== '') {
      CebxPdf.drawParagraph(st, m.note, body * 0.94, ml, contentW, body * 2, 1.7, false);
    }

    // ---- 版记（抄送/印发机关/印发日期）----
    if (m.chaoSong !== '' || m.yinFaDate !== '' || m.yinFaOffice !== '') {
      CebxPdf.drawBanji(st, m, body, ml, contentW);
    }

    // ---- 页码 ----
    if (m.pageno !== '') {
      const size: number = body * 0.82;
      const w: number = CebxPdf.measure(m.pageno, size);
      st.canvas.text(ml + (contentW - w) / 2, 46, size, m.pageno, false, 0.27, 0.27, 0.27);
    }
  }

  // ============================================================
  // 整页扫描图 / 绝对定位行
  // ============================================================
  private static renderImagePage(pdf: PdfWriter, m: PageModel, pw: number, ph: number): void {
    const st: PdfLayout = new PdfLayout(pdf, pw, ph);
    const u: number = CebxPdf.unitToPt(1);
    for (let i = 0; i < m.imgData.length && i < m.imgRects.length; i++) {
      const img: PdfJpeg | null = PdfJpeg.parseAny(m.imgData[i]);
      if (img === null) {
        continue;
      }
      const r: number[] = m.imgRects[i];
      const name: string = pdf.addImage(img);
      const x: number = r[0] * u;
      const y: number = ph - r[3] * u;
      const w: number = (r[2] - r[0]) * u;
      const h: number = (r[3] - r[1]) * u;
      st.canvas.image(x, y, w, h, name);
    }
    CebxPdf.drawPageNo(st, m, pw);
  }

  private static renderLinePage(pdf: PdfWriter, m: PageModel, ts: TypeSizes, pw: number, ph: number): void {
    const st: PdfLayout = new PdfLayout(pdf, pw, ph);
    const u: number = CebxPdf.unitToPt(1);
    for (let i = 0; i < m.lines.length; i++) {
      const line: LayoutLine = m.lines[i];
      if (line.text === '') {
        continue;
      }
      const size: number = line.size > 0 ? line.size : ts.body;
      const x: number = line.x * u;
      const y: number = ph - line.y * u - size * 0.88;
      st.canvas.text(x, y, size, line.text, line.bold, 0, 0, 0);
    }
    CebxPdf.drawPageNo(st, m, pw);
  }

  private static drawPageNo(st: PdfLayout, m: PageModel, pw: number): void {
    if (m.pageno === '') {
      return;
    }
    const size: number = 12;
    const w: number = CebxPdf.measure(m.pageno, size);
    st.canvas.text((pw - w) / 2, 46, size, m.pageno, false, 0.27, 0.27, 0.27);
  }

  // ============================================================
  // 段落 / 表格 / 版记
  // ============================================================
  private static drawParagraph(st: PdfLayout, text: string, size: number, ml: number,
    contentW: number, firstIndent: number, lineFactor: number, bold: boolean): void {
    const lines: string[] = CebxPdf.wrap(text, size, contentW - firstIndent, contentW);
    for (let i = 0; i < lines.length; i++) {
      st.ensure(size * lineFactor);
      const x: number = ml + (i === 0 ? firstIndent : 0);
      st.y -= size * 0.88;
      st.canvas.text(x, st.y, size, lines[i], bold, 0, 0, 0);
      st.y -= size * (lineFactor - 0.88);
    }
  }

  /** 章标题（法规体例“第X章 名称”）：居中加粗，上下留白。 */
  private static drawChapter(st: PdfLayout, text: string, size: number, ml: number,
    contentW: number): void {
    const lines: string[] = CebxPdf.wrap(text, size, contentW, contentW);
    st.ensure(lines.length * size * 1.55 + size);
    st.y -= size * 0.55;
    for (let i = 0; i < lines.length; i++) {
      const w: number = CebxPdf.measure(lines[i], size);
      st.y -= size * 0.95;
      st.canvas.text(ml + (contentW - w) / 2, st.y, size, lines[i], true, 0, 0, 0);
      st.y -= size * 0.6;
    }
  }

  private static drawTable(st: PdfLayout, m: PageModel, ts: TypeSizes, ml: number, contentW: number): void {
    let header: string[] = m.header;
    if (header.length === 0) {
      header = ['序号', '项目名称', '审批部门', '设定依据', '事项类型', '备注'];
    }
    const cols: number = header.length;
    const frac: number[] = CebxPdf.tableFractions(m.colFrac, cols);
    const widths: number[] = [];
    for (let i = 0; i < cols; i++) {
      widths.push(contentW * frac[i]);
    }
    // 表格总高超过本页可用高度时收行距/字号，保持一个 CEBX 页仍是一个 PDF 页；
    // 放得下时参数不变，输出与原来一致。
    let size: number = ts.table;
    let lineH: number = size * 1.42;
    let pad: number = 3;
    let rowLines: number[] = CebxPdf.tableRowLines(m, cols, widths, size, pad);
    const avail: number = st.y - st.bottom;
    if (CebxPdf.tableHeight(rowLines, lineH, pad) > avail) {
      for (let s: number = 0.96; s >= 0.78; s -= 0.02) {
        const sz: number = ts.table * s;
        const lh: number = sz * 1.42;
        const rl: number[] = CebxPdf.tableRowLines(m, cols, widths, sz, 2);
        if (CebxPdf.tableHeight(rl, lh, 2) <= avail) {
          size = sz;
          lineH = lh;
          pad = 2;
          rowLines = rl;
          break;
        }
      }
    }

    CebxPdf.drawTableHeader(st, header, widths, size, lineH, pad, ml);

    for (let r = 0; r < m.rows.length; r++) {
      const row: string[] = m.rows[r];
      const rowH: number = rowLines[r] * lineH + pad * 2;
      // 跨页：重画表头
      if (st.y - rowH < st.bottom) {
        st.newPage();
        CebxPdf.drawTableHeader(st, header, widths, size, lineH, pad, ml);
      }
      const yRow: number = st.y;
      st.y -= rowH;
      // 单元格边框与文字
      let x: number = ml;
      for (let c = 0; c < cols; c++) {
        st.canvas.strokeRect(x, st.y, widths[c], rowH, 0.6, 0.2, 0.2, 0.2);
        const cellText: string = c < row.length ? row[c] : '';
        if (cellText !== '') {
          const lines: string[] = CebxPdf.wrap(cellText, size, widths[c] - pad * 2, widths[c] - pad * 2);
          let ty: number = yRow - pad;
          for (let k = 0; k < lines.length; k++) {
            const tw: number = CebxPdf.measure(lines[k], size);
            ty -= size * 0.88;
            st.canvas.text(x + (widths[c] - tw) / 2, ty, size, lines[k], false, 0, 0, 0);
            ty -= size * (lineH / size - 0.88);
          }
        }
        x += widths[c];
      }
    }
    st.y -= 8;
  }

  /** 每行在给定字号/边距下的最大折行数 */
  private static tableRowLines(m: PageModel, cols: number, widths: number[], size: number, pad: number): number[] {
    const out: number[] = [];
    for (let r = 0; r < m.rows.length; r++) {
      const row: string[] = m.rows[r];
      let maxLines: number = 1;
      for (let c = 0; c < cols; c++) {
        const cellText: string = c < row.length ? row[c] : '';
        const lines: number = CebxPdf.wrap(cellText, size, widths[c] - pad * 2, widths[c] - pad * 2).length;
        if (lines > maxLines) {
          maxLines = lines;
        }
      }
      out.push(maxLines);
    }
    return out;
  }

  private static tableHeight(rowLines: number[], lineH: number, pad: number): number {
    let total: number = lineH + pad * 2;
    for (let i = 0; i < rowLines.length; i++) {
      total += rowLines[i] * lineH + pad * 2;
    }
    return total;
  }

  private static tableFractions(colFrac: number[], cols: number): number[] {
    const out: number[] = [];
    if (colFrac.length === cols) {
      let sum: number = 0;
      for (let i = 0; i < cols; i++) {
        sum += colFrac[i];
      }
      if (sum > 0) {
        for (let i = 0; i < cols; i++) {
          out.push(colFrac[i] / sum);
        }
        return out;
      }
    }
    if (cols === 5) {
      return [0.07, 0.16, 0.31, 0.28, 0.18];
    }
    if (cols === 6) {
      return [0.05, 0.22, 0.13, 0.40, 0.07, 0.13];
    }
    for (let i = 0; i < cols; i++) {
      out.push(1 / cols);
    }
    return out;
  }

  private static drawTableHeader(st: PdfLayout, header: string[], widths: number[],
    size: number, lineH: number, pad: number, ml: number): void {
    const rowH: number = lineH + pad * 2;
    st.ensure(rowH + 4);
    const yRow: number = st.y;
    st.y -= rowH;
    let x: number = ml;
    for (let c = 0; c < widths.length; c++) {
      st.canvas.rect(x, st.y, widths[c], rowH, 0.94, 0.94, 0.94);
      st.canvas.strokeRect(x, st.y, widths[c], rowH, 0.6, 0.2, 0.2, 0.2);
      const txt: string = c < header.length ? header[c] : '';
      if (txt !== '') {
        let hs: number = size;
        let w: number = CebxPdf.measure(txt, hs);
        if (w > widths[c] - 4) {
          hs = Math.max(6.5, hs * (widths[c] - 4) / w);
          w = CebxPdf.measure(txt, hs);
        }
        st.canvas.text(x + (widths[c] - w) / 2, yRow - pad - size * 0.88,
          hs, txt, true, 0, 0, 0);
      }
      x += widths[c];
    }
  }

  private static drawBanji(st: PdfLayout, m: PageModel, body: number, ml: number, contentW: number): void {
    const size: number = Math.max(10, body * 0.8);
    const rowH: number = size * 1.65;
    let csLines: string[] = [];
    if (m.chaoSong !== '') {
      csLines = CebxPdf.wrap(m.chaoSong, size, contentW - 10, contentW - 10);
    }
    let rows: number = csLines.length;
    if (m.yinFaOffice !== '' || m.yinFaDate !== '') {
      rows++;
    }
    const boxH: number = rows * rowH + 8;
    st.ensure(boxH + 12);
    st.y -= 10;
    const right: number = ml + contentW;
    st.canvas.line(ml, st.y, right, st.y, 1.2, 0.15, 0.15, 0.15);
    st.y -= 4;
    for (let i = 0; i < csLines.length; i++) {
      st.canvas.text(ml + 2, st.y - rowH + size * 0.7, size, csLines[i], false, 0, 0, 0);
      st.y -= rowH;
    }
    if (m.yinFaOffice !== '' || m.yinFaDate !== '') {
      st.canvas.line(ml, st.y, right, st.y, 0.6, 0.15, 0.15, 0.15);
      const baseline: number = st.y - rowH + size * 0.7;
      if (m.yinFaOffice !== '') {
        st.canvas.text(ml + 2, baseline, size, m.yinFaOffice, false, 0, 0, 0);
      }
      if (m.yinFaDate !== '') {
        const w: number = CebxPdf.measure(m.yinFaDate, size);
        st.canvas.text(right - 2 - w, baseline, size, m.yinFaDate, false, 0, 0, 0);
      }
      st.y -= rowH;
    }
    st.canvas.line(ml, st.y - 4, right, st.y - 4, 1.2, 0.15, 0.15, 0.15);
    st.y -= 10;
  }

  // ============================================================
  // 断行与测宽
  // ============================================================
  private static charW(ch: string): number {
    return PdfWriter.charW(ch);
  }

  private static measure(text: string, size: number): number {
    let w: number = 0;
    for (let i = 0; i < text.length; i++) {
      w += CebxPdf.charW(text.charAt(i)) * size;
    }
    return w;
  }

  private static isClosing(ch: string): boolean {
    return '，。、；：！？）》」』】”’%‰℃…—·,.;:!?)'.indexOf(ch) >= 0;
  }

  private static isOpening(ch: string): boolean {
    return '（《「『【“‘('.indexOf(ch) >= 0;
  }

  private static wrap(text: string, size: number, firstMax: number, restMax: number): string[] {
    const lines: string[] = [];
    let line: string = '';
    let w: number = 0;
    let maxW: number = firstMax;
    for (let i = 0; i < text.length; i++) {
      const ch: string = text.charAt(i);
      const cw: number = CebxPdf.charW(ch) * size;
      if (line !== '' && w + cw > maxW) {
        if (CebxPdf.isClosing(ch)) {
          line += ch; // 标点悬挂，允许轻微超宽
          w += cw;
          continue;
        }
        const last: string = line.charAt(line.length - 1);
        if (CebxPdf.isOpening(last) && line.length > 1) {
          line = line.substring(0, line.length - 1);
          lines.push(line);
          line = last + ch;
          w = (CebxPdf.charW(last) + CebxPdf.charW(ch)) * size;
          maxW = restMax;
          continue;
        }
        lines.push(line);
        line = ch;
        w = cw;
        maxW = restMax;
      } else {
        line += ch;
        w += cw;
      }
    }
    if (line !== '') {
      lines.push(line);
    }
    return lines.length > 0 ? lines : [''];
  }
}
