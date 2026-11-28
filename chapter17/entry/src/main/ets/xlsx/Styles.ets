import { XmlLite } from './XmlLite';

interface FontRec {
  name: string;
  sizePt: number;
  bold: boolean;
  italic: boolean;
  underline: boolean;
  strike: boolean;
  color: string;
  vertAlign: string;
}

interface FillRec {
  patternType: string;
  fg: string;
  bg: string;
}

interface BorderEdge {
  style: string;
  color: string;
}

interface BorderRec {
  left: BorderEdge;
  right: BorderEdge;
  top: BorderEdge;
  bottom: BorderEdge;
}

/** xf 记录。数值字段用 -1 表示「未写属性」，需要从 cellStyleXfs[xfId] 继承。 */
class XfRec {
  fontId: number = -1;
  fillId: number = -1;
  borderId: number = -1;
  numFmtId: number = -1;
  xfId: number = 0;
  horizontal: string = '';
  vertical: string = '';
  wrapText: boolean = false;
  indent: number = 0;
  rotation: number = 0;
}

/** 主题色槽位：theme="N" 的顺序与 clrScheme 元素顺序不同（0/1、2/3 互换）。 */
const THEME_SLOTS: string[] = [
  'lt1', 'dk1', 'lt2', 'dk2',
  'accent1', 'accent2', 'accent3', 'accent4', 'accent5', 'accent6',
  'hlink', 'folHlink'
];

/**
 * xl/styles.xml + xl/theme/theme1.xml 解析。
 *
 * 每个 cellXfs 序号（单元格的 s 属性）编译成一段 CSS 声明，渲染层输出 .x{N} 类，
 * 比逐格 inline style 小一个数量级。
 */
export class StyleBook {
  private fonts: FontRec[] = [];
  private fills: FillRec[] = [];
  private borders: BorderRec[] = [];
  private cellXfs: XfRec[] = [];
  private styleXfs: XfRec[] = [];
  private customNumFmts: Map<number, string> = new Map<number, string>();
  private themeColors: Map<string, string> = new Map<string, string>();
  private cssCache: Map<number, string> = new Map<number, string>();
  defaultFontName: string = 'Calibri';
  defaultFontPt: number = 11;

  /** styles.xml 为空时保持「全部默认样式」，解析仍可继续。 */
  parse(stylesXml: string, themeXml: string): void {
    this.parseTheme(themeXml);
    if (stylesXml.length === 0) return;

    this.readFonts(XmlLite.firstBody(stylesXml, 'fonts'));
    this.readFills(XmlLite.firstBody(stylesXml, 'fills'));
    this.readBorders(XmlLite.firstBody(stylesXml, 'borders'));
    this.readNumFmts(XmlLite.firstBody(stylesXml, 'numFmts'));
    this.cellXfs = StyleBook.readXfs(XmlLite.firstBody(stylesXml, 'cellXfs'));
    this.styleXfs = StyleBook.readXfs(XmlLite.firstBody(stylesXml, 'cellStyleXfs'));

    if (this.fonts.length > 0) {
      if (this.fonts[0].name.length > 0) this.defaultFontName = this.fonts[0].name;
      if (this.fonts[0].sizePt > 0) this.defaultFontPt = this.fonts[0].sizePt;
    }
    console.info('StyleBook fonts=', this.fonts.length, ' fills=', this.fills.length,
      ' borders=', this.borders.length, ' xfs=', this.cellXfs.length,
      ' numFmts=', this.customNumFmts.size, ' theme=', this.themeColors.size);
  }

  private readFonts(fontsXml: string): void {
    const els = XmlLite.findAll(fontsXml, 'font');
    for (let i = 0; i < els.length; i++) {
      const body = els[i].body;
      const bAttrs = XmlLite.firstAttrs(body, 'b');
      const iAttrs = XmlLite.firstAttrs(body, 'i');
      const uAttrs = XmlLite.firstAttrs(body, 'u');
      const sz = XmlLite.attr(XmlLite.firstAttrs(body, 'sz'), 'val');
      const rec: FontRec = {
        name: XmlLite.attr(XmlLite.firstAttrs(body, 'name'), 'val'),
        sizePt: sz.length > 0 ? Number(sz) : 0,
        bold: bAttrs.length > 0 && !StyleBook.isOff(bAttrs),
        italic: iAttrs.length > 0 && !StyleBook.isOff(iAttrs),
        underline: uAttrs.length > 0 && XmlLite.attr(uAttrs, 'val') !== 'none',
        strike: XmlLite.findAll(body, 'strike').length > 0,
        color: this.parseColor(XmlLite.firstAttrs(body, 'color')),
        vertAlign: XmlLite.attr(XmlLite.firstAttrs(body, 'vertAlign'), 'val')
      };
      this.fonts.push(rec);
    }
  }

  private readFills(fillsXml: string): void {
    const els = XmlLite.findAll(fillsXml, 'fill');
    for (let i = 0; i < els.length; i++) {
      const pfBody = XmlLite.firstBody(els[i].body, 'patternFill');
      const pfAttrs = XmlLite.firstAttrs(els[i].body, 'patternFill');
      const rec: FillRec = {
        patternType: XmlLite.attr(pfAttrs, 'patternType'),
        fg: this.parseColor(XmlLite.firstAttrs(pfBody, 'fgColor')),
        bg: this.parseColor(XmlLite.firstAttrs(pfBody, 'bgColor'))
      };
      this.fills.push(rec);
    }
  }

  private readBorders(bordersXml: string): void {
    const els = XmlLite.findAll(bordersXml, 'border');
    for (let i = 0; i < els.length; i++) {
      const rec: BorderRec = {
        left: this.edge(els[i].body, 'left'),
        right: this.edge(els[i].body, 'right'),
        top: this.edge(els[i].body, 'top'),
        bottom: this.edge(els[i].body, 'bottom')
      };
      this.borders.push(rec);
    }
  }

  private edge(body: string, side: string): BorderEdge {
    const attrs = XmlLite.firstAttrs(body, side);
    const e: BorderEdge = { style: XmlLite.attr(attrs, 'style'), color: this.parseColor(XmlLite.firstAttrs(body, side)) };
    return e;
  }

  private readNumFmts(numFmtsXml: string): void {
    const els = XmlLite.findAll(numFmtsXml, 'numFmt');
    for (let i = 0; i < els.length; i++) {
      const id = Number(XmlLite.attr(els[i].attrs, 'numFmtId'));
      // formatCode 里的 &quot; 等实体必须先解码，否则 "￥"#,##0 会带转义
      const code = XmlLite.decode(XmlLite.attr(els[i].attrs, 'formatCode'));
      if (!Number.isNaN(id) && code.length > 0) this.customNumFmts.set(id, code);
    }
  }

  private static isOff(attrs: string): boolean {
    const v = XmlLite.attr(attrs, 'val');
    return v === '0' || v === 'false';
  }

  /** color 元素（color / fgColor / bgColor 通用）→ 6 位十六进制，空串表示「自动」。 */
  private parseColor(attrs: string): string {
    if (attrs.length === 0) return '';
    const rgb = XmlLite.attr(attrs, 'rgb');
    const themeAttr = XmlLite.attr(attrs, 'theme');
    const indexed = XmlLite.attr(attrs, 'indexed');
    const auto = XmlLite.attr(attrs, 'auto');
    const tintText = XmlLite.attr(attrs, 'tint');
    const tint = tintText.length > 0 ? Number(tintText) : 0;

    let hex = '';
    if (auto === '1' || auto === 'true') {
      return '';
    } else if (rgb.length >= 6) {
      hex = rgb.substring(rgb.length - 6).toUpperCase();
    } else if (themeAttr.length > 0) {
      const idx = Number(themeAttr);
      const found = idx >= 0 && idx < THEME_SLOTS.length ? this.themeColors.get(THEME_SLOTS[idx]) : undefined;
      hex = found !== undefined ? found : '';
      if (hex.length === 0) return '';
    } else if (indexed.length > 0) {
      hex = StyleBook.indexedColor(Number(indexed));
    } else {
      return '';
    }
    if (hex.length !== 6) return '';
    return StyleBook.applyTint(hex, Number.isNaN(tint) ? 0 : tint);
  }

  private parseTheme(xml: string): void {
    if (xml.length === 0) return;
    const scheme = XmlLite.firstBody(xml, 'clrScheme');
    if (scheme.length === 0) return;
    const names: string[] = ['dk1', 'lt1', 'dk2', 'lt2', 'accent1', 'accent2', 'accent3',
      'accent4', 'accent5', 'accent6', 'hlink', 'folHlink'];
    for (let i = 0; i < names.length; i++) {
      const body = XmlLite.firstBody(scheme, names[i]);
      if (body.length === 0) continue;
      let hex = XmlLite.attr(XmlLite.firstAttrs(body, 'srgbClr'), 'val');
      if (hex.length === 0) hex = XmlLite.attr(XmlLite.firstAttrs(body, 'sysClr'), 'lastClr');
      if (hex.length >= 6) {
        this.themeColors.set(names[i], hex.substring(hex.length - 6).toUpperCase());
      }
    }
  }

  private static readXfs(containerXml: string): XfRec[] {
    const out: XfRec[] = [];
    const els = XmlLite.findAll(containerXml, 'xf');
    for (let i = 0; i < els.length; i++) {
      const attrs = els[i].attrs;
      const rec = new XfRec();
      const fid = XmlLite.attr(attrs, 'fontId');
      const fill = XmlLite.attr(attrs, 'fillId');
      const bid = XmlLite.attr(attrs, 'borderId');
      const nid = XmlLite.attr(attrs, 'numFmtId');
      const xid = XmlLite.attr(attrs, 'xfId');
      if (fid.length > 0) rec.fontId = Number(fid);
      if (fill.length > 0) rec.fillId = Number(fill);
      if (bid.length > 0) rec.borderId = Number(bid);
      if (nid.length > 0) rec.numFmtId = Number(nid);
      rec.xfId = xid.length > 0 ? Number(xid) : 0;
      const align = XmlLite.firstAttrs(els[i].body, 'alignment');
      rec.horizontal = XmlLite.attr(align, 'horizontal');
      rec.vertical = XmlLite.attr(align, 'vertical');
      const wrap = XmlLite.attr(align, 'wrapText');
      rec.wrapText = wrap === '1' || wrap === 'true';
      const ind = XmlLite.attr(align, 'indent');
      rec.indent = ind.length > 0 ? Number(ind) : 0;
      const rot = XmlLite.attr(align, 'textRotation');
      rec.rotation = rot.length > 0 ? Number(rot) : 0;
      out.push(rec);
    }
    return out;
  }

  /** cellXfs 未写的属性继承 cellStyleXfs[xfId]（ECMA-376 §18.8.45）。结果按 styleId 缓存。 */
  private xfCache: Map<number, XfRec> = new Map<number, XfRec>();

  private effective(styleId: number): XfRec {
    const hit = this.xfCache.get(styleId);
    if (hit !== undefined) return hit;
    const base = new XfRec();
    base.fontId = 0;
    base.fillId = 0;
    base.borderId = 0;
    base.numFmtId = 0;
    if (this.cellXfs.length === 0) {
      this.xfCache.set(styleId, base);
      return base;
    }

    const raw = styleId >= 0 && styleId < this.cellXfs.length ? this.cellXfs[styleId] : this.cellXfs[0];
    let parent: XfRec | null = null;
    if (raw.xfId >= 0 && raw.xfId < this.styleXfs.length) parent = this.styleXfs[raw.xfId];

    if (raw.fontId < 0 && parent && parent.fontId >= 0) base.fontId = parent.fontId;
    else if (raw.fontId >= 0) base.fontId = raw.fontId;
    if (raw.fillId < 0 && parent && parent.fillId >= 0) base.fillId = parent.fillId;
    else if (raw.fillId >= 0) base.fillId = raw.fillId;
    if (raw.borderId < 0 && parent && parent.borderId >= 0) base.borderId = parent.borderId;
    else if (raw.borderId >= 0) base.borderId = raw.borderId;
    if (raw.numFmtId < 0 && parent && parent.numFmtId >= 0) base.numFmtId = parent.numFmtId;
    else if (raw.numFmtId >= 0) base.numFmtId = raw.numFmtId;

    base.horizontal = raw.horizontal.length > 0 ? raw.horizontal : (parent ? parent.horizontal : '');
    base.vertical = raw.vertical.length > 0 ? raw.vertical : (parent ? parent.vertical : '');
    base.wrapText = raw.wrapText || (parent !== null && parent.wrapText);
    base.indent = raw.indent > 0 ? raw.indent : (parent ? parent.indent : 0);
    base.rotation = raw.rotation !== 0 ? raw.rotation : (parent ? parent.rotation : 0);
    this.xfCache.set(styleId, base);
    return base;
  }

  numFmtCode(styleId: number): string {
    const id = this.effective(styleId).numFmtId;
    const custom = this.customNumFmts.get(id);
    if (custom !== undefined) return custom;
    return StyleBook.builtinNumFmt(id);
  }

  isDateFormat(styleId: number): boolean {
    const id = this.effective(styleId).numFmtId;
    if (id >= 14 && id <= 22) return true;
    if (id >= 27 && id <= 36) return true;
    if (id >= 45 && id <= 47) return true;
    if (id >= 50 && id <= 58) return true;
    if (id >= 0 && id <= 49) return false;
    return StyleBook.looksLikeDate(this.numFmtCode(styleId));
  }

  /**
   * 日期/时间格式判定：忽略引号文本与 [Red] 之类方括号段（[h] [mm] [ss] 除外），
   * 出现 y/d/h/s 即为日期；只出现 m 时要求格式里没有数字占位符，避免把
   * "0.00m" 这类自定义数字格式误判。
   */
  static looksLikeDate(code: string): boolean {
    let hasDate = false;
    let hasMonth = false;
    let hasNumber = false;
    let inQuote = false;
    let i = 0;
    while (i < code.length) {
      const c = code.charAt(i);
      if (c === '"') { inQuote = !inQuote; i++; continue; }
      if (inQuote) { i++; continue; }
      if (c === "'") { i = StyleBook.skipSingleQuoted(code, i); continue; }
      if (c === '\\') { i += 2; continue; }
      if (c === '[') {
        const close = code.indexOf(']', i);
        const inner = code.substring(i + 1, close < 0 ? code.length : close).toLowerCase();
        if (inner === 'h' || inner === 'hh' || inner === 'm' || inner === 'mm' ||
          inner === 's' || inner === 'ss') hasDate = true;
        i = close < 0 ? code.length : close + 1;
        continue;
      }
      const lower = c.toLowerCase();
      if (lower === 'y' || lower === 'd' || lower === 'h' || lower === 's') hasDate = true;
      else if (lower === 'm') hasMonth = true;
      else if (lower === '#' || lower === '0' || lower === '?' || lower === '@') hasNumber = true;
      i++;
    }
    if (hasDate) return true;
    return hasMonth && !hasNumber;
  }

  private static skipSingleQuoted(code: string, from: number): number {
    let i = from + 1;
    while (i < code.length && code.charAt(i) !== "'") i++;
    return i + 1;
  }

  cssFor(styleId: number): string {
    const cached = this.cssCache.get(styleId);
    if (cached !== undefined) return cached;
    const xf = this.effective(styleId);
    const parts: string[] = [];

    if (xf.fontId >= 0 && xf.fontId < this.fonts.length) {
      const font = this.fonts[xf.fontId];
      if (font.bold) parts.push('font-weight:700');
      if (font.italic) parts.push('font-style:italic');
      if (font.name.length > 0) parts.push("font-family:'" + StyleBook.cssSafeFont(font.name) + "',sans-serif");
      if (font.sizePt > 0) parts.push('font-size:' + StyleBook.round2(font.sizePt) + 'pt');
      if (font.color.length > 0) parts.push('color:#' + font.color);
      const deco: string[] = [];
      if (font.underline) deco.push('underline');
      if (font.strike) deco.push('line-through');
      if (deco.length > 0) parts.push('text-decoration:' + deco.join(' '));
      if (font.vertAlign === 'superscript') parts.push('vertical-align:super');
      if (font.vertAlign === 'subscript') parts.push('vertical-align:sub');
    }

    if (xf.fillId >= 0 && xf.fillId < this.fills.length) {
      const fill = this.fills[xf.fillId];
      // none / gray125 / gray062 是 Excel 的「无填充」占位，不能画成灰底
      if (fill.patternType !== 'none' && fill.patternType !== 'gray125' && fill.patternType !== 'gray062') {
        const c = fill.fg.length > 0 ? fill.fg : fill.bg;
        if (c.length > 0) parts.push('background-color:#' + c);
      }
    }

    if (xf.borderId >= 0 && xf.borderId < this.borders.length) {
      const b = this.borders[xf.borderId];
      StyleBook.pushBorder(parts, 'border-left', b.left);
      StyleBook.pushBorder(parts, 'border-right', b.right);
      StyleBook.pushBorder(parts, 'border-top', b.top);
      StyleBook.pushBorder(parts, 'border-bottom', b.bottom);
    }

    const h = xf.horizontal;
    if (h === 'center' || h === 'centerContinuous') parts.push('text-align:center');
    else if (h === 'right') parts.push('text-align:right');
    else if (h === 'left') parts.push('text-align:left');
    else if (h === 'justify' || h === 'distributed') parts.push('text-align:justify');

    const v = xf.vertical;
    if (v === 'top') parts.push('vertical-align:top');
    else if (v === 'center' || v === 'distributed') parts.push('vertical-align:middle');
    else if (v === 'bottom' || v === 'justify') parts.push('vertical-align:bottom');

    if (xf.wrapText) parts.push('white-space:normal;word-break:break-word');
    if (xf.indent > 0) parts.push('padding-left:' + (xf.indent * 9) + 'px');
    if (xf.rotation === 255) parts.push('writing-mode:vertical-rl');

    const css = parts.join(';');
    this.cssCache.set(styleId, css);
    return css;
  }

  /** horizontal=general 时由值类型决定左右对齐，渲染层需要知道样式是否显式指定过。 */
  isGeneralHorizontal(styleId: number): boolean {
    const h = this.effective(styleId).horizontal;
    return h !== 'center' && h !== 'centerContinuous' && h !== 'right' &&
      h !== 'left' && h !== 'justify' && h !== 'distributed';
  }

  /** 单元格默认水平对齐（general 情形）：数字右、布尔居中、文本左。 */
  generalAlign(isNumber: boolean, isBoolean: boolean): string {
    if (isBoolean) return 'center';
    return isNumber ? 'right' : 'left';
  }

  colWidthPx(chars: number): number {
    const charPx = Math.max(5, Math.round(this.defaultFontPt * 0.62));
    return Math.round(chars * charPx + 5);
  }

  static rowHeightPx(pt: number): number {
    return Math.round(pt * 4 / 3);
  }

  private static pushBorder(parts: string[], prop: string, edge: BorderEdge): void {
    if (edge.style.length === 0 || edge.style === 'none') return;
    const css = StyleBook.borderCss(edge.style);
    if (css.length === 0) return;
    parts.push(prop + ':' + css + (edge.color.length > 0 ? ' #' + edge.color : ' #a0a0a0'));
  }

  private static borderCss(style: string): string {
    if (style === 'thin') return '1px solid';
    if (style === 'hair') return '1px dotted';
    if (style === 'medium') return '2px solid';
    if (style === 'dashed') return '1px dashed';
    if (style === 'dotted') return '1px dotted';
    if (style === 'mediumDashed') return '2px dashed';
    if (style === 'dashDot') return '1px dashed';
    if (style === 'slantDashDot') return '2px dashed';
    if (style === 'mediumDashDot') return '2px dotted';
    if (style === 'mediumDashDotDot') return '2px dotted';
    if (style === 'thick') return '3px solid';
    if (style === 'double') return '3px double';
    return '';
  }

  /**
   * 内置数字格式（ECMA-376 §18.8.30）。14/22 在不同 locale 下表现不同，
   * 这里取中文版 Excel 的 yyyy/m/d 显示习惯。
   */
  static builtinNumFmt(id: number): string {
    if (id === 1) return '0';
    if (id === 2) return '0.00';
    if (id === 3) return '#,##0';
    if (id === 4) return '#,##0.00';
    if (id === 5) return '"$"#,##0_);("$"#,##0)';
    if (id === 6) return '"$"#,##0_);[Red]("$"#,##0)';
    if (id === 7) return '"$"#,##0.00_);("$"#,##0.00)';
    if (id === 8) return '"$"#,##0.00_);[Red]("$"#,##0.00)';
    if (id === 9) return '0%';
    if (id === 10) return '0.00%';
    if (id === 11) return '0.00E+00';
    if (id === 12) return '# ?/?';
    if (id === 13) return '# ??/??';
    if (id === 14) return 'yyyy/m/d';
    if (id === 15) return 'd-mmm-yy';
    if (id === 16) return 'd-mmm';
    if (id === 17) return 'mmm-yy';
    if (id === 18) return 'h:mm AM/PM';
    if (id === 19) return 'h:mm:ss AM/PM';
    if (id === 20) return 'h:mm';
    if (id === 21) return 'h:mm:ss';
    if (id === 22) return 'yyyy/m/d h:mm';
    if (id === 37) return '#,##0_);(#,##0)';
    if (id === 38) return '#,##0_);[Red](#,##0)';
    if (id === 39) return '#,##0.00_);(#,##0.00)';
    if (id === 40) return '#,##0.00_);[Red](#,##0.00)';
    if (id === 44) return '"$"#,##0.00_);("$"#,##0.00)';
    if (id === 45) return 'mm:ss';
    if (id === 46) return '[h]:mm:ss';
    if (id === 47) return 'mm:ss.0';
    if (id === 48) return '##0.0E+0';
    if (id === 49) return '@';
    if (id >= 27 && id <= 36) return 'yyyy/m/d';
    if (id >= 50 && id <= 58) return 'yyyy"年"m"月"d"日"';
    return 'General';
  }

  /**
   * 旧版索引色。规范只明确 0-23 与 64/65（64=自动色，交给默认前景色）；
   * 24-63 属于 BIFF 遗留调色板，现代 xlsx 极少写入，这里退化为灰阶近似。
   */
  static indexedColor(idx: number): string {
    if (idx === 64 || idx === 65) return '';
    const table: string[] = [
      '000000', 'FFFFFF', 'FF0000', '00FF00', '0000FF', 'FFFF00', 'FF00FF', '00FFFF',
      '000000', 'FFFFFF', 'FF0000', '00FF00', '0000FF', 'FFFF00', 'FF00FF', '00FFFF',
      '800000', '008000', '000080', '808000', '800080', '008080', 'C0C0C0', '808080'
    ];
    if (idx >= 0 && idx < table.length) return table[idx];
    if (idx >= 24 && idx <= 63) {
      const g = Math.min(255, 0x40 + (idx - 24) * 7);
      const hex = g.toString(16).toUpperCase();
      return (hex.length === 1 ? '0' + hex : hex) + (hex.length === 1 ? '0' + hex : hex) +
        (hex.length === 1 ? '0' + hex : hex);
    }
    return '';
  }

  /** tint：负值压暗、正值提亮。 */
  static applyTint(hex: string, tint: number): string {
    if (tint === 0 || hex.length !== 6) return hex.toUpperCase();
    const r = parseInt(hex.substring(0, 2), 16);
    const g = parseInt(hex.substring(2, 4), 16);
    const b = parseInt(hex.substring(4, 6), 16);
    return StyleBook.hex2(StyleBook.tint1(r, tint)) +
      StyleBook.hex2(StyleBook.tint1(g, tint)) +
      StyleBook.hex2(StyleBook.tint1(b, tint));
  }

  private static tint1(channel: number, tint: number): number {
    const v = tint < 0 ? channel * (1 + tint) : channel * (1 - tint) + 255 * tint;
    return Math.max(0, Math.min(255, Math.round(v)));
  }

  private static hex2(v: number): string {
    const s = v.toString(16).toUpperCase();
    return s.length === 1 ? '0' + s : s;
  }

  private static round2(v: number): number {
    return Math.round(v * 100) / 100;
  }

  private static cssSafeFont(name: string): string {
    return name.replace(/"/g, '').replace(/'/g, '').trim();
  }
}
