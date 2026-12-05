import { PdfCanvas, PdfJpeg, PdfWriter } from '../pdf/PdfWriter';
import { CebxDocument, CebxPage } from './CebxDocument';
import { CebxLayout, PageModel, TypeSizes } from './CebxLayout';

/**
 * CEBX -> PDF：每个 CEBX 页排成一页 A4 PDF（页面尺寸取 Document.xml），
 * 按公文版式输出红头/文号/标题/主送/正文/表格/落款/版记/页码。
 * 文本用 CID 字体（不嵌字库），坐标/字号换算成 pt。
 */

class PdfLayout {
  canvas: PdfCanvas;
  y: number = 0;
  readonly top: number;
  readonly bottom: number = 72;
  private pdf: PdfWriter;
  private pw: number;
  private ph: number;

  constructor(pdf: PdfWriter, pw: number, ph: number) {
    this.pdf = pdf;
    this.pw = pw;
    this.ph = ph;
    this.top = ph - 74;
    this.y = this.top;
    this.canvas = pdf.addPage();
  }

  newPage(): void {
    this.canvas = this.pdf.addPage();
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
    for (let i = 0; i < doc.pages.length; i++) {
      const page: CebxPage = doc.pages[i];
      const model: PageModel = CebxLayout.analyzePage(doc, page);
      const ts: TypeSizes = CebxLayout.computeTypes(page);
      CebxPdf.renderPage(pdf, model, ts, pw, ph);
    }
    return pdf.build();
  }

  // ============================================================
  // 单页排版
  // ============================================================
  private static renderPage(pdf: PdfWriter, m: PageModel, ts: TypeSizes, pw: number, ph: number): void {
    const st: PdfLayout = new PdfLayout(pdf, pw, ph);
    const ml: number = 66;
    const mr: number = 66;
    const contentW: number = pw - ml - mr;
    const body: number = ts.body;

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
    } else if (m.banner !== '') {
      const size: number = ts.banner;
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

    // ---- 标题 ----
    if (m.title !== '') {
      const size: number = ts.title;
      const lines: string[] = CebxPdf.wrap(m.title, size, contentW, contentW);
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

    // ---- 附件标题 ----
    if (m.attTitle !== '') {
      const size: number = body + 4;
      const lines: string[] = CebxPdf.wrap(m.attTitle, size, contentW, contentW);
      st.ensure(lines.length * size * 1.55 + size);
      for (let i = 0; i < lines.length; i++) {
        st.ensure(size * 1.55);
        const w: number = CebxPdf.measure(lines[i], size);
        st.y -= size * 1.0;
        st.canvas.text(ml + (contentW - w) / 2, st.y, size, lines[i], true, 0, 0, 0);
        st.y -= size * 0.55;
      }
      st.y -= 12;
    }

    // ---- 主送机关（顶格）----
    if (m.recipient !== '') {
      CebxPdf.drawParagraph(st, m.recipient, body, ml, contentW, 0, 1.72, false);
    }

    // ---- 正文段落（首行缩进两字）----
    for (let i = 0; i < m.paras.length; i++) {
      CebxPdf.drawParagraph(st, m.paras[i], body, ml, contentW, body * 2, 1.72, false);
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

  private static drawTable(st: PdfLayout, m: PageModel, ts: TypeSizes, ml: number, contentW: number): void {
    const size: number = ts.table;
    const frac: number[] = [0.07, 0.16, 0.31, 0.28, 0.18];
    const cols: number = frac.length;
    const widths: number[] = [];
    for (let i = 0; i < cols; i++) {
      widths.push(contentW * frac[i]);
    }
    let header: string[] = m.header;
    if (header.length !== cols) {
      header = ['序号', '姓名', '工作单位', '从事专业', '专家类别'];
    }
    const lineH: number = size * 1.32;
    const pad: number = 4;

    CebxPdf.drawTableHeader(st, header, widths, size, lineH, pad, ml);

    for (let r = 0; r < m.rows.length; r++) {
      const row: string[] = m.rows[r];
      // 计算行高
      let maxLines: number = 1;
      for (let c = 0; c < cols; c++) {
        const cellText: string = c < row.length ? row[c] : '';
        const lines: number = CebxPdf.wrap(cellText, size, widths[c] - pad * 2, widths[c] - pad * 2).length;
        if (lines > maxLines) {
          maxLines = lines;
        }
      }
      const rowH: number = maxLines * lineH + pad * 2;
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
            const w: number = CebxPdf.measure(lines[k], size);
            ty -= size * 0.88;
            st.canvas.text(x + (widths[c] - w) / 2, ty, size, lines[k], false, 0, 0, 0);
            ty -= size * (lineH / size - 0.88);
          }
        }
        x += widths[c];
      }
    }
    st.y -= 8;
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
      const w: number = CebxPdf.measure(header[c], size);
      st.canvas.text(x + (widths[c] - w) / 2, yRow - pad - size * 0.88,
        size, header[c], true, 0, 0, 0);
      x += widths[c];
    }
  }

  private static drawBanji(st: PdfLayout, m: PageModel, body: number, ml: number, contentW: number): void {
    const size: number = Math.max(10, body * 0.8);
    const rowH: number = size * 1.65;
    let rows: number = 0;
    if (m.chaoSong !== '') {
      rows++;
    }
    if (m.yinFaOffice !== '' || m.yinFaDate !== '') {
      rows++;
    }
    const boxH: number = rows * rowH + 8;
    st.ensure(boxH + 12);
    st.y -= 10;
    const right: number = ml + contentW;
    st.canvas.line(ml, st.y, right, st.y, 1.2, 0.15, 0.15, 0.15);
    st.y -= 4;
    if (m.chaoSong !== '') {
      st.canvas.text(ml + 2, st.y - rowH + size * 0.7, size, m.chaoSong, false, 0, 0, 0);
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
    const c: number = ch.charCodeAt(0);
    if (c === 32) {
      return 0.3;
    }
    if (c >= 0x2E80) {
      return 1.0;
    }
    return 0.5;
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
