import { XmlNode, XmlLite } from './XmlLite';

/**
 * ODF 长度单位换算：in / cm / mm / pt / pc / em / % → CSS 值。
 */
export class OdfLength {

  static toPx(value: string): string {
    const v = value.trim();
    if (v === '') {
      return '';
    }
    if (v.endsWith('%')) {
      return v;
    }
    const m = v.match(/^(-?[0-9.]+)(in|cm|mm|pt|pc|px|em)$/);
    if (m === null) {
      return '';
    }
    const num = parseFloat(m[1]);
    if (isNaN(num)) {
      return '';
    }
    const unit = m[2];
    let px = num;
    if (unit === 'in') {
      px = num * 96;
    } else if (unit === 'cm') {
      px = num * 37.7953;
    } else if (unit === 'mm') {
      px = num * 3.77953;
    } else if (unit === 'pt') {
      px = num * 1.33333;
    } else if (unit === 'pc') {
      px = num * 16;
    } else if (unit === 'em') {
      return v;
    }
    return (Math.round(px * 100) / 100) + 'px';
  }

  static toLineHeight(value: string): string {
    const v = value.trim();
    if (v === '') {
      return '';
    }
    if (v === 'normal' || v.endsWith('%')) {
      return v;
    }
    return OdfLength.toPx(v);
  }
}

/**
 * 解析后的样式定义（段落样式 / 文本样式）。
 *
 * 空字符串代表「未定义」，合并时由父样式补全，对应 ODF 规范的 style:parent-style-name 继承链。
 */
export class StyleDef {
  name: string = '';
  family: string = '';
  parentName: string = '';
  displayName: string = '';
  outlineLevel: number = 0;

  // style:paragraph-properties
  textAlign: string = '';
  marginTop: string = '';
  marginBottom: string = '';
  marginLeft: string = '';
  marginRight: string = '';
  textIndent: string = '';
  lineHeight: string = '';

  // style:table-column-properties
  columnWidth: string = '';

  // style:text-properties
  fontSize: string = '';
  fontFamily: string = '';
  fontWeight: string = '';
  fontStyle: string = '';
  textDecoration: string = '';
  color: string = '';
  backgroundColor: string = '';
  verticalAlign: string = '';

  constructor(name: string, family: string) {
    this.name = name;
    this.family = family;
  }

  clone(): StyleDef {
    const d = new StyleDef(this.name, this.family);
    d.parentName = this.parentName;
    d.displayName = this.displayName;
    d.outlineLevel = this.outlineLevel;
    d.textAlign = this.textAlign;
    d.marginTop = this.marginTop;
    d.marginBottom = this.marginBottom;
    d.marginLeft = this.marginLeft;
    d.marginRight = this.marginRight;
    d.textIndent = this.textIndent;
    d.lineHeight = this.lineHeight;
    d.columnWidth = this.columnWidth;
    d.fontSize = this.fontSize;
    d.fontFamily = this.fontFamily;
    d.fontWeight = this.fontWeight;
    d.fontStyle = this.fontStyle;
    d.textDecoration = this.textDecoration;
    d.color = this.color;
    d.backgroundColor = this.backgroundColor;
    d.verticalAlign = this.verticalAlign;
    return d;
  }

  /** 用 src 中的非空值覆盖当前对象（src 更具体）。 */
  applyOver(src: StyleDef): void {
    if (src.family !== '') {
      this.family = src.family;
    }
    if (src.displayName !== '') {
      this.displayName = src.displayName;
    }
    if (src.outlineLevel > 0) {
      this.outlineLevel = src.outlineLevel;
    }
    if (src.textAlign !== '') {
      this.textAlign = src.textAlign;
    }
    if (src.marginTop !== '') {
      this.marginTop = src.marginTop;
    }
    if (src.marginBottom !== '') {
      this.marginBottom = src.marginBottom;
    }
    if (src.marginLeft !== '') {
      this.marginLeft = src.marginLeft;
    }
    if (src.marginRight !== '') {
      this.marginRight = src.marginRight;
    }
    if (src.textIndent !== '') {
      this.textIndent = src.textIndent;
    }
    if (src.lineHeight !== '') {
      this.lineHeight = src.lineHeight;
    }
    if (src.columnWidth !== '') {
      this.columnWidth = src.columnWidth;
    }
    if (src.fontSize !== '') {
      this.fontSize = src.fontSize;
    }
    if (src.fontFamily !== '') {
      this.fontFamily = src.fontFamily;
    }
    if (src.fontWeight !== '') {
      this.fontWeight = src.fontWeight;
    }
    if (src.fontStyle !== '') {
      this.fontStyle = src.fontStyle;
    }
    if (src.textDecoration !== '') {
      this.textDecoration = src.textDecoration;
    }
    if (src.color !== '') {
      this.color = src.color;
    }
    if (src.backgroundColor !== '') {
      this.backgroundColor = src.backgroundColor;
    }
    if (src.verticalAlign !== '') {
      this.verticalAlign = src.verticalAlign;
    }
  }
}

/**
 * 样式表 —— 对应 LibreraReader 中 at.stefl.opendocument.java.translator.style.DocumentStyle 的作用。
 *
 * 输入 styles.xml + content.xml：从 office:styles / office:automatic-styles 收集 style:style，
 * 并在解析时按 style:parent-style-name 逐级合并，得到可直接输出为 CSS 的段落/文本样式。
 */
export class OdtStyles {

  baseFontSize: string = '';
  baseFontFamily: string = '';

  private defs: Map<string, StyleDef> = new Map();
  private resolved: Map<string, StyleDef> = new Map();
  private fonts: Map<string, string> = new Map();
  private listTags: Map<string, string> = new Map();

  static parse(stylesXml: string, contentXml: string): OdtStyles {
    const styles = new OdtStyles();
    styles.readDocument(XmlLite.parse(stylesXml));
    styles.readDocument(XmlLite.parse(contentXml));
    return styles;
  }

  /** 取（并缓存）合并继承链后的样式。 */
  resolve(name: string): StyleDef {
    if (name === '') {
      return new StyleDef('', '');
    }
    const cached = this.resolved.get(name);
    if (cached !== undefined) {
      return cached;
    }
    const own = this.defs.get(name);
    if (own === undefined) {
      return new StyleDef('', '');
    }
    // 收集继承链：own → parent → … → root
    const chain: StyleDef[] = [];
    const visited: Set<string> = new Set();
    let cur: StyleDef | null = own;
    while (cur !== null) {
      if (visited.has(cur.name)) {
        break;
      }
      visited.add(cur.name);
      chain.push(cur);
      if (cur.parentName === '') {
        break;
      }
      const parent = this.defs.get(cur.parentName);
      cur = parent === undefined ? null : parent;
    }

    const merged = new StyleDef(own.name, own.family);
    for (let i = chain.length - 1; i >= 0; i--) {
      merged.applyOver(chain[i]);
    }
    // 缺省值兜底：文档默认段落样式
    if (merged.fontSize === '') {
      merged.fontSize = this.baseFontSize;
    }
    if (merged.fontFamily === '') {
      merged.fontFamily = this.baseFontFamily;
    }
    this.resolved.set(name, merged);
    return merged;
  }

  /** 文档默认字体（已换成真实字体族，可直接写进 CSS）。 */
  baseFontFamilyCss(): string {
    return this.baseFontFamily === '' ? '' : this.fontFamilyOf(this.baseFontFamily);
  }

  listTag(styleName: string): string {
    const tag = this.listTags.get(styleName);
    return tag === undefined ? 'ul' : tag;
  }

  /** 表格列宽（来自 style:table-column-properties），没有定义时返回空串。 */
  columnWidthCss(styleName: string): string {
    if (styleName === '') {
      return '';
    }
    return this.resolve(styleName).columnWidth;
  }

  /** 段落级 CSS（含段落样式里常见的文字属性）。 */
  toParagraphCss(def: StyleDef): string {
    const parts: string[] = [];
    if (def.textAlign !== '') {
      parts.push('text-align:' + def.textAlign);
    }
    if (def.marginTop !== '') {
      parts.push('margin-top:' + def.marginTop);
    }
    if (def.marginBottom !== '') {
      parts.push('margin-bottom:' + def.marginBottom);
    }
    if (def.marginLeft !== '') {
      parts.push('margin-left:' + def.marginLeft);
    }
    if (def.marginRight !== '') {
      parts.push('margin-right:' + def.marginRight);
    }
    if (def.textIndent !== '') {
      parts.push('text-indent:' + def.textIndent);
    }
    if (def.lineHeight !== '') {
      parts.push('line-height:' + def.lineHeight);
    }
    if (def.backgroundColor !== '') {
      parts.push('background-color:' + def.backgroundColor);
    }
    this.appendTextCss(parts, def);
    return parts.join(';');
  }

  /** 行内文本 CSS。 */
  toTextCss(def: StyleDef): string {
    const parts: string[] = [];
    this.appendTextCss(parts, def);
    return parts.join(';');
  }

  private appendTextCss(parts: string[], def: StyleDef): void {
    if (def.fontSize !== '') {
      parts.push('font-size:' + def.fontSize);
    }
    if (def.fontFamily !== '') {
      const font = this.fontFamilyOf(def.fontFamily);
      if (font !== '') {
        parts.push('font-family:' + font);
      }
    }
    if (def.fontWeight !== '') {
      parts.push('font-weight:' + def.fontWeight);
    }
    if (def.fontStyle !== '') {
      parts.push('font-style:' + def.fontStyle);
    }
    if (def.color !== '') {
      parts.push('color:' + def.color);
    }
    if (def.backgroundColor !== '') {
      parts.push('background-color:' + def.backgroundColor);
    }
    if (def.textDecoration !== '') {
      parts.push('text-decoration:' + def.textDecoration);
    }
    if (def.verticalAlign !== '') {
      parts.push('vertical-align:' + def.verticalAlign);
    }
  }

  /** 把 style:font-name 换成真实字体族（styles.xml 的 style:font-face 声明）。 */
  private fontFamilyOf(fontName: string): string {
    let family = this.fonts.get(fontName);
    if (family === undefined || family === '') {
      family = fontName;
    }
    if (family.indexOf(' ') >= 0 && !family.startsWith('\'')) {
      return '\'' + family + '\'';
    }
    return family;
  }

  // ---------------- 解析 ----------------

  private readDocument(root: XmlNode | null): void {
    if (root === null) {
      return;
    }
    // 解析结果的根是 #document，office:* 容器在其子节点 office:document-styles/content 之下，
    // 所以必须用递归查找，不能只看直接子节点
    const fontDecls = root.findFirst('office:font-face-decls');
    if (fontDecls !== null) {
      this.readFontFaces(fontDecls);
    }
    const styles = root.findFirst('office:styles');
    if (styles !== null) {
      this.readStylesContainer(styles);
    }
    const autoStyles = root.findFirst('office:automatic-styles');
    if (autoStyles !== null) {
      this.readStylesContainer(autoStyles);
    }
  }

  private readStylesContainer(node: XmlNode): void {
    for (const s of node.children) {
      if (s.name === 'style:style') {
        this.readStyle(s);
      } else if (s.name === 'style:default-style') {
        this.readDefaultStyle(s);
      } else if (s.name === 'text:list-style') {
        this.readListStyle(s);
      }
    }
  }

  private readFontFaces(node: XmlNode): void {
    for (const c of node.children) {
      if (c.name !== 'style:font-face') {
        continue;
      }
      const name = c.getAttr('style:name');
      if (name === '') {
        continue;
      }
      let family = c.getAttr('svg:font-family').replace(/['"]/g, '').trim();
      if (family === '') {
        family = OdtStyles.genericFamily(c.getAttr('style:font-family-generic'));
      }
      if (family !== '') {
        this.fonts.set(name, family);
      }
    }
  }

  private readDefaultStyle(node: XmlNode): void {
    if (node.getAttr('style:family') !== 'paragraph') {
      return;
    }
    const def = new StyleDef('#default:paragraph', 'paragraph');
    for (const c of node.children) {
      if (c.name === 'style:paragraph-properties') {
        OdtStyles.readParagraphProps(c, def);
      } else if (c.name === 'style:text-properties') {
        OdtStyles.readTextProps(c, def);
      }
    }
    if (def.fontSize !== '') {
      this.baseFontSize = def.fontSize;
    }
    if (def.fontFamily !== '') {
      this.baseFontFamily = def.fontFamily;
    }
    this.defs.set(def.name, def);
  }

  private readStyle(node: XmlNode): void {
    const name = node.getAttr('style:name');
    if (name === '') {
      return;
    }
    const def = new StyleDef(name, node.getAttr('style:family'));
    def.parentName = node.getAttr('style:parent-style-name');
    def.displayName = node.getAttr('style:display-name');
    const level = node.getAttr('style:default-outline-level');
    if (level !== '') {
      const v = parseInt(level, 10);
      if (!isNaN(v)) {
        def.outlineLevel = v;
      }
    }
    for (const c of node.children) {
      if (c.name === 'style:paragraph-properties') {
        OdtStyles.readParagraphProps(c, def);
      } else if (c.name === 'style:text-properties') {
        OdtStyles.readTextProps(c, def);
      } else if (c.name === 'style:table-column-properties') {
        OdtStyles.readColumnProps(c, def);
      }
    }
    this.defs.set(name, def);
    this.resolved.clear();
  }

  private readListStyle(node: XmlNode): void {
    const name = node.getAttr('style:name');
    if (name === '') {
      return;
    }
    let ordered = false;
    for (const c of node.children) {
      if (c.name === 'text:list-level-style-number') {
        ordered = true;
        break;
      }
    }
    this.listTags.set(name, ordered ? 'ol' : 'ul');
  }

  private static readParagraphProps(node: XmlNode, def: StyleDef): void {
    const align = OdtStyles.mapAlign(node.getAttr('fo:text-align'));
    if (align !== '') {
      def.textAlign = align;
    }
    const mt = OdfLength.toPx(node.getAttr('fo:margin-top'));
    if (mt !== '') {
      def.marginTop = mt;
    }
    const mb = OdfLength.toPx(node.getAttr('fo:margin-bottom'));
    if (mb !== '') {
      def.marginBottom = mb;
    }
    const ml = OdfLength.toPx(node.getAttr('fo:margin-left'));
    if (ml !== '') {
      def.marginLeft = ml;
    }
    const mr = OdfLength.toPx(node.getAttr('fo:margin-right'));
    if (mr !== '') {
      def.marginRight = mr;
    }
    const indent = OdfLength.toPx(node.getAttr('fo:text-indent'));
    if (indent !== '') {
      def.textIndent = indent;
    }
    const lh = OdfLength.toLineHeight(node.getAttr('fo:line-height'));
    if (lh !== '') {
      def.lineHeight = lh;
    }
  }

  private static readColumnProps(node: XmlNode, def: StyleDef): void {
    const width = OdfLength.toPx(node.getAttr('style:column-width'));
    if (width !== '') {
      def.columnWidth = width;
      return;
    }
    // style:rel-column-width="43251*"：相对宽度，65536 为 100%
    const rel = node.getAttr('style:rel-column-width');
    if (rel !== '') {
      const star = rel.indexOf('*');
      const num = parseFloat(star > 0 ? rel.substring(0, star) : rel);
      if (!isNaN(num) && num > 0) {
        def.columnWidth = (Math.round(num / 65536 * 10000) / 100) + '%';
      }
    }
  }

  private static readTextProps(node: XmlNode, def: StyleDef): void {
    let size = node.getAttr('fo:font-size');
    if (size === '') {
      size = node.getAttr('style:font-size-asian');
    }
    if (size !== '') {
      def.fontSize = OdfLength.toPx(size);
    }
    const fontName = node.getAttr('style:font-name');
    if (fontName !== '') {
      def.fontFamily = fontName;
    }
    const fontFamily = node.getAttr('fo:font-family');
    if (fontFamily !== '') {
      def.fontFamily = fontFamily.replace(/['"]/g, '').split(',')[0].trim();
    }
    const weight = node.getAttr('fo:font-weight');
    if (weight !== '') {
      const num = parseInt(weight, 10);
      def.fontWeight = (weight === 'bold' || (!isNaN(num) && num >= 600)) ? 'bold' : 'normal';
    }
    const style = node.getAttr('fo:font-style');
    if (style !== '') {
      def.fontStyle = (style === 'italic' || style === 'oblique') ? 'italic' : 'normal';
    }
    const underline = node.getAttr('style:text-underline-style');
    if (underline !== '' && underline !== 'none') {
      def.textDecoration = 'underline';
    }
    const lineThrough = node.getAttr('style:text-line-through-style');
    if (lineThrough !== '' && lineThrough !== 'none') {
      def.textDecoration = def.textDecoration === '' ? 'line-through' : def.textDecoration + ' line-through';
    }
    const color = node.getAttr('fo:color');
    if (color !== '' && color !== 'transparent') {
      def.color = color;
    }
    const bg = node.getAttr('fo:background-color');
    if (bg !== '' && bg !== 'transparent') {
      def.backgroundColor = bg;
    }
    const position = node.getAttr('style:text-position');
    if (position !== '') {
      if (position.startsWith('super')) {
        def.verticalAlign = 'super';
      } else if (position.startsWith('sub')) {
        def.verticalAlign = 'sub';
      }
    }
  }

  private static mapAlign(value: string): string {
    const a = value.trim().toLowerCase();
    if (a === 'start' || a === 'left') {
      return 'left';
    }
    if (a === 'end' || a === 'right') {
      return 'right';
    }
    if (a === 'center') {
      return 'center';
    }
    if (a === 'justify') {
      return 'justify';
    }
    return '';
  }

  private static genericFamily(generic: string): string {
    if (generic === 'roman') {
      return 'serif';
    }
    if (generic === 'swiss') {
      return 'sans-serif';
    }
    if (generic === 'modern') {
      return 'monospace';
    }
    if (generic === 'decorative') {
      return 'fantasy';
    }
    return '';
  }
}
