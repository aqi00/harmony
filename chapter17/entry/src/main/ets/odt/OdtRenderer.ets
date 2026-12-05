import { XmlNode } from './XmlLite';
import { OdfLength, OdtStyles, StyleDef } from './OdtStyles';
import { FileUtil } from './FileUtil';
import { ZipUtils } from './ZipUtils';

/**
 * ODT content.xml → HTML 渲染器。
 *
 * 对应 LibreraReader 中 at.stefl.opendocument.java.translator.content 下的
 * TextContentTranslator / ParagraphTranslator / SpanTranslator / FrameTranslator 等，
 * 只是这里用「递归遍历 + 字符串拼接」这种更轻量的方式实现。
 */
export class OdtRenderer {

  private styles: OdtStyles;
  /** 尾注/脚注正文（渲染过程中收集，最后统一输出） */
  private notes: string[] = [];
  /** 需要从 zip 中导出的图片条目（原路径顺序） */
  private imageEntries: string[] = [];
  /** zip 条目路径 → 输出文件名 */
  private imageNames: Map<string, string> = new Map();

  constructor(styles: OdtStyles) {
    this.styles = styles;
  }

  /** 渲染 office:text 节点。 */
  render(body: XmlNode): string {
    const out: string[] = [];
    this.renderChildren(body, out, false);
    return out.join('');
  }

  /** 收集到的脚注/尾注 HTML。 */
  notesHtml(): string {
    if (this.notes.length === 0) {
      return '';
    }
    return '<hr class="odt-notes-sep"/>\n<div class="odt-notes">\n'
      + '<div class="odt-notes-title">Notes</div>\n'
      + this.notes.join('')
      + '</div>\n';
  }

  /** 把 content.xml 里引用到的图片导出到 imagesDir。 */
  async exportImages(zip: ZipUtils, imagesDir: string): Promise<string[]> {
    const copied: string[] = [];
    for (const rawEntry of this.imageEntries) {
      const name = this.imageNames.get(rawEntry);
      if (name === undefined) {
        continue;
      }
      let entry = rawEntry;
      if (!zip.has(entry)) {
        const decoded = OdtRenderer.urlDecode(rawEntry);
        if (zip.has(decoded)) {
          entry = decoded;
        }
      }
      const bytes = await zip.read(entry);
      if (bytes === null) {
        console.info('OdtRenderer image not found in zip', rawEntry);
        continue;
      }
      FileUtil.writeBytes(imagesDir + '/' + name, bytes);
      copied.push(name);
    }
    return copied;
  }

  // ---------------- 遍历 ----------------

  private renderChildren(node: XmlNode, out: string[], inline: boolean): void {
    for (const c of node.children) {
      if (c.isText()) {
        this.renderText(c.text, out, inline);
      } else {
        this.renderNode(c, out, inline);
      }
    }
  }

  private renderText(text: string, out: string[], inline: boolean): void {
    if (text === '') {
      return;
    }
    if (inline) {
      // ODF 用 <text:s> 表示显式空格，普通文本里的换行/缩进一律折叠成一个空格
      const collapsed = text.replace(/[\r\n\t]+/g, ' ').replace(/ {2,}/g, ' ');
      if (collapsed.length > 0) {
        out.push(OdtRenderer.escapeHtml(collapsed));
      }
    } else if (text.trim().length > 0) {
      out.push(OdtRenderer.escapeHtml(text.trim()));
    }
  }

  private renderNode(node: XmlNode, out: string[], inline: boolean): void {
    switch (node.name) {
      case 'text:h':
        this.renderHeading(node, out);
        return;
      case 'text:p':
        this.renderBlock(node, out, 'p');
        return;
      case 'text:span':
        this.renderSpan(node, out);
        return;
      case 'text:s':
        this.renderSpaces(node, out);
        return;
      case 'text:tab':
        out.push('<span class="odt-tab"></span>');
        return;
      case 'text:line-break':
        out.push('<br/>');
        return;
      case 'text:soft-page-break':
        return;
      case 'text:note':
        this.renderNote(node, out);
        return;
      case 'text:a':
        this.renderLink(node, out);
        return;
      case 'text:list':
        this.renderList(node, out);
        return;
      case 'text:list-item':
        this.renderChildren(node, out, false);
        return;
      case 'text:section':
        this.renderChildren(node, out, false);
        return;
      case 'text:bookmark':
      case 'text:bookmark-start': {
        const name = node.getAttr('text:name');
        if (name !== '') {
          out.push('<a id="' + OdtRenderer.escapeAttr(name) + '"></a>');
        }
        return;
      }
      case 'draw:frame':
      case 'draw:custom-shape':
        this.renderFrame(node, out);
        return;
      case 'draw:image':
        this.renderImage(node, out, null);
        return;
      case 'draw:text-box':
        this.renderChildren(node, out, false);
        return;
      case 'table:table':
        this.renderTable(node, out);
        return;
      default:
        this.renderChildren(node, out, inline);
        return;
    }
  }

  // ---------------- 块级元素 ----------------

  private renderBlock(node: XmlNode, out: string[], tag: string): void {
    const def = this.styles.resolve(node.getAttr('text:style-name'));
    const css = this.styles.toParagraphCss(def);
    const inner: string[] = [];
    this.renderChildren(node, inner, true);
    let content = inner.join('');
    if (content.length === 0 && tag === 'p') {
      content = '<br/>';
    }
    out.push('<' + tag + OdtRenderer.styleAttr(css) + '>' + content + '</' + tag + '>\n');
  }

  private renderHeading(node: XmlNode, out: string[]): void {
    const def = this.styles.resolve(node.getAttr('text:style-name'));
    const level = OdtRenderer.headingLevel(node, def);
    this.renderBlock(node, out, 'h' + level);
  }

  private static headingLevel(node: XmlNode, def: StyleDef): number {
    let level = 0;
    const attr = node.getAttr('text:outline-level');
    if (attr !== '') {
      const v = parseInt(attr, 10);
      if (!isNaN(v)) {
        level = v;
      }
    }
    if (level === 0) {
      level = def.outlineLevel;
    }
    if (level === 0) {
      // 兜底：从样式名/显示名里猜（Heading_20_2 → Heading 2 → 2）
      const candidates: string[] = [def.displayName, def.name.replace(/_20_/g, ' ')];
      for (const s of candidates) {
        if (s === '') {
          continue;
        }
        const m = s.match(/([1-9])/);
        if (m !== null) {
          level = parseInt(m[1], 10);
          break;
        }
      }
    }
    if (level < 1) {
      level = 1;
    }
    if (level > 6) {
      level = 6;
    }
    return level;
  }

  private renderSpan(node: XmlNode, out: string[]): void {
    const styleName = node.getAttr('text:style-name');
    if (styleName === '') {
      this.renderChildren(node, out, true);
      return;
    }
    const def = this.styles.resolve(styleName);
    const css = this.styles.toTextCss(def);
    out.push('<span' + OdtRenderer.styleAttr(css) + '>');
    this.renderChildren(node, out, true);
    out.push('</span>');
  }

  private renderSpaces(node: XmlNode, out: string[]): void {
    const attr = node.getAttr('text:c');
    let count = attr === '' ? 1 : parseInt(attr, 10);
    if (isNaN(count) || count < 1) {
      count = 1;
    }
    if (count > 200) {
      count = 200;
    }
    let spaces = '';
    for (let i = 0; i < count; i++) {
      spaces += '\u00A0';
    }
    out.push(spaces);
  }

  private renderNote(node: XmlNode, out: string[]): void {
    const id = node.getAttr('text:id') !== '' ? node.getAttr('text:id') : ('odt-note-' + (this.notes.length + 1));
    const citation = node.child('text:note-citation');
    let label = citation === null ? '' : citation.textContent().trim();
    if (label === '') {
      label = String(this.notes.length + 1);
    }
    const body = node.child('text:note-body');
    const inner: string[] = [];
    if (body !== null) {
      this.renderChildren(body, inner, false);
    }
    this.notes.push('<div class="odt-note" id="' + OdtRenderer.escapeAttr(id) + '">'
      + '<span class="odt-note-label">' + OdtRenderer.escapeHtml(label) + '</span>'
      + inner.join('') + '</div>\n');
    out.push('<sup class="odt-note-ref"><a href="#' + OdtRenderer.escapeAttr(id) + '">'
      + OdtRenderer.escapeHtml(label) + '</a></sup>');
  }

  private renderLink(node: XmlNode, out: string[]): void {
    const href = node.getAttr('xlink:href');
    if (href === '') {
      this.renderChildren(node, out, true);
      return;
    }
    out.push('<a href="' + OdtRenderer.escapeAttr(href) + '" target="_blank" rel="noopener">');
    this.renderChildren(node, out, true);
    out.push('</a>');
  }

  private renderList(node: XmlNode, out: string[]): void {
    const tag = this.styles.listTag(node.getAttr('text:style-name'));
    out.push('<' + tag + '>\n');
    for (const c of node.children) {
      if (c.isText()) {
        continue;
      }
      if (c.name === 'text:list-item') {
        out.push('<li>');
        this.renderChildren(c, out, false);
        out.push('</li>\n');
      } else if (c.name === 'text:list') {
        this.renderList(c, out);
      } else {
        this.renderNode(c, out, false);
      }
    }
    out.push('</' + tag + '>\n');
  }

  // ---------------- 表格 ----------------

  private renderTable(node: XmlNode, out: string[]): void {
    out.push('<table class="odt-table">\n');
    this.renderColGroup(node, out);
    for (const c of node.children) {
      if (c.isText()) {
        continue;
      }
      if (c.name === 'table:table-row') {
        this.renderTableRow(c, out);
      } else if (c.name === 'table:table-header-rows' || c.name === 'table:table-rows') {
        for (const r of c.children) {
          if (r.name === 'table:table-row') {
            this.renderTableRow(r, out);
          }
        }
      }
    }
    out.push('</table>\n');
  }

  /** 输出 <colgroup>，保留 ODF 里定义的列宽比例（px 与百分比统一换算为相对百分比）。 */
  private renderColGroup(node: XmlNode, out: string[]): void {
    const raw: string[] = [];
    for (const c of node.children) {
      if (c.name !== 'table:table-column') {
        continue;
      }
      const repeat = Math.min(OdtRenderer.numberAttr(c, 'table:number-columns-repeated', 1), 50);
      const width = this.styles.columnWidthCss(c.getAttr('table:style-name'));
      for (let i = 0; i < repeat; i++) {
        raw.push(width);
      }
    }
    if (raw.length === 0) {
      return;
    }

    const nums: number[] = [];
    let known = 0;
    let knownCount = 0;
    for (const w of raw) {
      const v = w === '' ? 0 : parseFloat(w);
      if (isNaN(v) || v <= 0) {
        nums.push(0);
        continue;
      }
      nums.push(v);
      known += v;
      knownCount++;
    }
    if (knownCount === 0) {
      return;
    }

    const avg = known / knownCount;
    let total = 0;
    for (let i = 0; i < nums.length; i++) {
      if (nums[i] === 0) {
        nums[i] = avg;
      }
      total += nums[i];
    }
    if (total <= 0) {
      return;
    }

    out.push('<colgroup>');
    for (const n of nums) {
      const pct = Math.round(n / total * 10000) / 100;
      out.push('<col style="width:' + pct + '%"/>');
    }
    out.push('</colgroup>\n');
  }

  private renderTableRow(row: XmlNode, out: string[]): void {
    out.push('<tr>');
    for (const cell of row.children) {
      if (cell.name === 'table:table-cell') {
        this.renderTableCell(cell, out, false);
      } else if (cell.name === 'table:covered-table-cell') {
        this.renderTableCell(cell, out, true);
      }
    }
    out.push('</tr>\n');
  }

  private renderTableCell(cell: XmlNode, out: string[], covered: boolean): void {
    const span = OdtRenderer.numberAttr(cell, 'table:number-columns-spanned', 1);
    const rowSpan = OdtRenderer.numberAttr(cell, 'table:number-rows-spanned', 1);
    const repeat = OdtRenderer.numberAttr(cell, 'table:number-columns-repeated', 1);

    let attrs = '';
    if (span > 1) {
      attrs += ' colspan="' + span + '"';
    }
    if (rowSpan > 1) {
      attrs += ' rowspan="' + rowSpan + '"';
    }

    const count = (covered || span > 1) ? 1 : Math.min(repeat, 50);
    if (covered) {
      out.push('<td' + attrs + '></td>');
      return;
    }
    for (let i = 0; i < count; i++) {
      if (i > 0) {
        // 重复的空单元格
        out.push('<td' + attrs + '></td>');
        continue;
      }
      out.push('<td' + attrs + '>');
      this.renderChildren(cell, out, false);
      out.push('</td>');
    }
  }

  // ---------------- 图片 / 文本框 ----------------

  private renderFrame(node: XmlNode, out: string[]): void {
    const image = node.findFirst('draw:image');
    if (image !== null) {
      this.renderImage(image, out, node);
      return;
    }
    const textBox = node.findFirst('draw:text-box');
    if (textBox !== null) {
      out.push('<div class="odt-frame">');
      this.renderChildren(textBox, out, false);
      out.push('</div>\n');
      return;
    }
    if (node.findFirst('draw:object') !== null) {
      out.push('<div class="odt-frame">[embedded object]</div>');
      return;
    }
    this.renderChildren(node, out, false);
  }

  private renderImage(node: XmlNode, out: string[], frame: XmlNode | null): void {
    const href = node.getAttr('xlink:href');
    if (href === '') {
      return;
    }
    if (href.startsWith('http://') || href.startsWith('https://')) {
      out.push('<img src="' + OdtRenderer.escapeAttr(href) + '" style="max-width:100%;height:auto"/>');
      return;
    }

    let entry = href;
    if (entry.startsWith('./')) {
      entry = entry.substring(2);
    }
    while (entry.startsWith('/')) {
      entry = entry.substring(1);
    }
    const name = this.registerImage(entry);

    let sizeCss = 'max-width:100%;height:auto';
    if (frame !== null) {
      const width = OdfLength.toPx(frame.getAttr('svg:width'));
      if (width !== '') {
        sizeCss = 'width:' + width + ';max-width:100%;height:auto';
      }
    }
    out.push('<img src="images/' + OdtRenderer.escapeAttr(name) + '" style="' + sizeCss + '"/>');
  }

  private registerImage(entry: string): string {
    const cached = this.imageNames.get(entry);
    if (cached !== undefined) {
      return cached;
    }
    let base = entry;
    const slash = base.lastIndexOf('/');
    if (slash >= 0) {
      base = base.substring(slash + 1);
    }
    base = base.replace(/[^A-Za-z0-9._-]/g, '_');
    if (base === '') {
      base = 'image';
    }
    const outName = this.imageEntries.length + '_' + base;
    this.imageNames.set(entry, outName);
    this.imageEntries.push(entry);
    return outName;
  }

  // ---------------- 工具 ----------------

  private static styleAttr(css: string): string {
    return css === '' ? '' : ' style="' + css.replace(/"/g, '\'') + '"';
  }

  private static numberAttr(node: XmlNode, name: string, def: number): number {
    const attr = node.getAttr(name);
    if (attr === '') {
      return def;
    }
    const v = parseInt(attr, 10);
    return isNaN(v) || v < 1 ? def : v;
  }

  private static urlDecode(s: string): string {
    return s.replace(/%20/g, ' ');
  }

  static escapeHtml(s: string): string {
    return s
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  static escapeAttr(s: string): string {
    return OdtRenderer.escapeHtml(s);
  }
}
