import { IOpcPackage, OpcRel, OpcRelationship } from './OpcPackage';
import { XmlLite } from './XmlLite';
import { Theme, ThemeStyle } from './Theme';
import { PpDraw, DrawCtx } from './PpDraw';
import { LstStyle, PpText } from './PpText';
import {
  PpFill, PpFillKind, PpLine, PpRect, PpShape, PpShapeKind, PpSlide, PpTable, PpTableCell,
  PpTableRow, PpTextBody, PptxDoc, PpUtil
} from './PpTypes';

/** 一张幻灯片解析后附带的统计。 */
export interface SlideResult {
  slide: PpSlide;
  chartCount: number;
  diagramCount: number;
  mediaCount: number;
}

/**
 * 仿射变换栈：把「子坐标系」的点换算到「幻灯片坐标系」。
 *
 * 组合形状（p:grpSp）用 chOff/chExt 声明子坐标系，子形状的 a:off/a:ext 落在这个坐标系里。
 * 组自身的变换是「绕子中心缩放/翻转/旋转，再平移到父空间里的组中心」：
 *   q = (p − chCenter) · F · D · R + off + ext/2
 * 行向量约定，R(θ) 在 y 轴向下的屏幕上正好是顺时针，与 OOXML 和 CSS 的 rotate 一致。
 */
class PpXf {
  m00: number = 1;
  m01: number = 0;
  m10: number = 0;
  m11: number = 1;
  tx: number = 0;
  ty: number = 0;

  /** 叠加一层更内层的变换：this ∘ inner。 */
  then(inner: PpXf): PpXf {
    const o = new PpXf();
    o.m00 = inner.m00 * this.m00 + inner.m01 * this.m10;
    o.m01 = inner.m00 * this.m01 + inner.m01 * this.m11;
    o.m10 = inner.m10 * this.m00 + inner.m11 * this.m10;
    o.m11 = inner.m10 * this.m01 + inner.m11 * this.m11;
    o.tx = inner.tx * this.m00 + inner.ty * this.m10 + this.tx;
    o.ty = inner.tx * this.m01 + inner.ty * this.m11 + this.ty;
    return o;
  }

  static ofGroup(offX: number, offY: number, extX: number, extY: number,
    chOffX: number, chOffY: number, chExtX: number, chExtY: number,
    rotDeg: number, flipH: boolean, flipV: boolean): PpXf {
    const o = new PpXf();
    const sx = chExtX > 0 ? extX / chExtX : 1;
    const sy = chExtY > 0 ? extY / chExtY : 1;
    const fx = flipH ? -sx : sx;
    const fy = flipV ? -sy : sy;
    const rad = rotDeg * Math.PI / 180;
    const c = Math.cos(rad);
    const s = Math.sin(rad);
    o.m00 = fx * c;
    o.m01 = fx * -s;
    o.m10 = fy * s;
    o.m11 = fy * c;
    const ccx = chExtX > 0 ? chOffX + chExtX / 2 : chOffX;
    const ccy = chExtY > 0 ? chOffY + chExtY / 2 : chExtY;
    o.tx = offX + extX / 2 - (ccx * o.m00 + ccy * o.m10);
    o.ty = offY + extY / 2 - (ccx * o.m01 + ccy * o.m11);
    return o;
  }

  px(x: number, y: number): number {
    return x * this.m00 + y * this.m10 + this.tx;
  }

  py(x: number, y: number): number {
    return x * this.m01 + y * this.m11 + this.ty;
  }

  /** 行向量的水平缩放因子（带符号，负值表示左右翻转）。 */
  sx(): number {
    const len = Math.sqrt(this.m00 * this.m00 + this.m01 * this.m01);
    return this.m00 >= 0 ? len : -len;
  }

  /** 行向量的垂直缩放因子（带符号，负值表示上下翻转）。 */
  sy(): number {
    const det = this.m00 * this.m11 - this.m01 * this.m10;
    const len = Math.sqrt(this.m10 * this.m10 + this.m11 * this.m11);
    return det >= 0 ? len : -len;
  }

  /** 累计旋转角（度，顺时针）。 */
  deg(): number {
    return Math.atan2(-this.m01, this.m00) * 180 / Math.PI;
  }
}

/**
 * 一个尚未做继承合并的形状。
 *
 * slide / layout / master 三处共用这个结构，之后按「幻灯片 → 版式 → 母版」补缺，
 * 所以必须保留「本层是否显式指定」的标记（hasFrame，以及 fill/line 的 kind=UNSET）。
 */
class RawShape {
  kind: string = PpShapeKind.SHAPE;
  name: string = '';
  frame: PpRect = PpUtil.emptyRect();
  hasFrame: boolean = false;
  rot: number = 0;
  flipH: boolean = false;
  flipV: boolean = false;
  prst: string = '';
  adj: Map<string, number> = new Map<string, number>();
  fill: PpFill = PpUtil.emptyFill();
  line: PpLine = PpUtil.emptyLine();
  styleFill: PpFill = PpUtil.emptyFill();
  styleLine: PpLine = PpUtil.emptyLine();
  rawTx: string = '';
  lst: LstStyle = LstStyle.empty();
  phType: string = '';
  phIdx: number = -1;
  imagePart: string = '';
  crop: number[] = [0, 0, 0, 0];
  table: PpTable | null = null;
  objNote: string = '';
  hidden: boolean = false;
  altText: string = '';
  link: string = '';
  shadow: boolean = false;
}

/** 母版或版式的解析结果。 */
class Template {
  phs: RawShape[] = [];
  plain: RawShape[] = [];
  txTitle: LstStyle = LstStyle.empty();
  txBody: LstStyle = LstStyle.empty();
  txOther: LstStyle = LstStyle.empty();
  bg: PpFill = PpUtil.emptyFill();
  hasBg: boolean = false;
}

/**
 * 一个部件的解析上下文：共享的主题 + 该部件自己的关系表。
 * 主题必须跨 slide/layout/master 共享（clrMap 只在母版上），rels 却各部件独立。
 */
class PartCtx {
  theme: Theme = Theme.blank();
  /** r:id → 包内部件名 */
  byId: Map<string, string> = new Map<string, string>();
  /** r:id → 整条关系（含外部超链接） */
  all: Map<string, OpcRelationship> = new Map<string, OpcRelationship>();
  /** PpText 需要 rId → URL，内部关系给部件名、外部给目标 URL */
  links: Map<string, string> = new Map<string, string>();

  draw(): DrawCtx {
    return { theme: this.theme, rels: this.byId };
  }

  relOf(id: string): string {
    const hit = this.all.get(id);
    if (hit === undefined) return '';
    return hit.external ? hit.target : hit.part;
  }
}

/**
 * pptx 解析核心（ECMA-376 Part 1，PresentationML + DrawingML）。
 *
 * DocxApp 那种「正则抓 w:t」在这里不成立：<a:solidFill> 既是填充元素又出现在 <a:ln> 内部，
 * 必须按「直接子元素」语义解析，所以全程用 XmlLite + Theme.children 做层级遍历。
 *
 * 继承链（越靠前优先级越高）：
 * - 几何/填充/描边：slide 形状 spPr → slide p:style → layout 同名占位符 → master 同名占位符 → master p:style
 * - 文本：run a:rPr → 段落 a:pPr → slide 形状 lstStyle → layout/master 占位符 lstStyle
 *   → master txStyles(title/body/other) → presentation defaultTextStyle
 */
export class PptxParser {

  static async parse(pkg: IOpcPackage): Promise<PptxDoc> {
    const doc: PptxDoc = {
      width: 12192000, height: 6858000, title: '', creator: '',
      slides: [], imageParts: [], warnings: [], stats: []
    };
    const rootRels = await OpcRel.readAll(pkg, '_rels/.rels');
    const presPart = OpcRel.partOfType(rootRels, OpcRel.OFFICE_DOCUMENT, pkg, 'ppt/presentation.xml');
    if (presPart.length === 0 || !pkg.has(presPart)) {
      doc.warnings.push('缺少 ppt/presentation.xml，可能不是 pptx 文件');
      return doc;
    }
    const presXml = await pkg.getText(presPart);

    const sz = XmlLite.firstAttrs(presXml, 'sldSz');
    if (sz.length > 0) {
      const cx = PpUtil.int(XmlLite.attr(sz, 'cx'));
      const cy = PpUtil.int(XmlLite.attr(sz, 'cy'));
      if (cx > 0 && cy > 0) {
        doc.width = cx;
        doc.height = cy;
      }
    }

    if (pkg.has('docProps/core.xml')) {
      const core = await pkg.getText('docProps/core.xml');
      const t = XmlLite.findAll(core, 'title');
      if (t.length > 0) doc.title = XmlLite.decode(t[0].body);
      const c = XmlLite.findAll(core, 'creator');
      if (c.length > 0) doc.creator = XmlLite.decode(c[0].body);
    }

    const presRels = await OpcRel.readAll(pkg, OpcRel.relsPathFor(presPart));
    const presById = OpcRel.mapAll(presRels);
    const masters = OpcRel.partsOfType(presRels, OpcRel.SLIDE_MASTER);
    const defaultLst = PptxParser.defaultTextStyle(presXml);

    // 幻灯片顺序以 p:sldIdLst 为准，缺了就退回 rels 里的编号顺序
    const slideParts: string[] = [];
    const ids = XmlLite.findAll(presXml, 'sldId');
    for (let i = 0; i < ids.length; i++) {
      const rel = presById.get(XmlLite.attr(ids[i].attrs, 'r:id'));
      if (rel === undefined || rel.external || rel.part.length === 0) continue;
      if (pkg.has(rel.part)) slideParts.push(rel.part);
    }
    if (slideParts.length === 0) {
      const list = OpcRel.partsOfType(presRels, OpcRel.SLIDE);
      list.sort(PptxParser.byNumber);
      for (let i = 0; i < list.length; i++) if (pkg.has(list[i])) slideParts.push(list[i]);
    }
    if (slideParts.length === 0) {
      doc.warnings.push('演示文稿里没有幻灯片');
      return doc;
    }

    let charts = 0;
    let media = 0;
    let diagrams = 0;
    let withNotes = 0;
    for (let i = 0; i < slideParts.length; i++) {
      const r = await PptxParser.parseSlide(pkg, slideParts[i], i, defaultLst,
        masters.length > 0 ? masters[0] : '', doc);
      charts += r.chartCount;
      media += r.mediaCount;
      diagrams += r.diagramCount;
      if (r.slide.notes.length > 0) withNotes++;
      doc.slides.push(r.slide);
      if (doc.slides.length >= 500) {
        doc.warnings.push('幻灯片超过 500 页，只解析前 500 页');
        break;
      }
    }

    doc.stats.push(doc.slides.length + ' 页');
    doc.stats.push(PpUtil.round(doc.width / 914400, 2) + '×' + PpUtil.round(doc.height / 914400, 2) + ' 英寸');
    if (doc.imageParts.length > 0) doc.stats.push(doc.imageParts.length + ' 张配图');
    if (charts > 0) doc.stats.push(charts + ' 个图表（仅占位）');
    if (diagrams > 0) doc.stats.push(diagrams + ' 个 SmartArt（转文字）');
    if (media > 0) doc.stats.push(media + ' 个音视频（不播放）');
    if (withNotes > 0) doc.stats.push(withNotes + ' 页含备注');
    return doc;
  }

  private static byNumber(a: string, b: string): number {
    return PptxParser.trailingNum(a) - PptxParser.trailingNum(b);
  }

  /** slide12.xml → 12；rels 里的书写顺序不保证，按末尾数字重排。 */
  private static trailingNum(part: string): number {
    let i = part.length - 1;
    while (i >= 0) {
      const c = part.charCodeAt(i);
      if (c < 48 || c > 57) break;
      i--;
    }
    const n = parseInt(part.substring(i + 1), 10);
    return Number.isNaN(n) ? 0 : n;
  }

  static async parseSlide(pkg: IOpcPackage, slidePart: string, index: number,
    defaultLst: LstStyle, fallbackMaster: string, doc: PptxDoc): Promise<SlideResult> {
    const slide: PpSlide = {
      index: index, part: slidePart, layoutType: '', layoutName: '', title: '',
      hidden: false, bg: PpUtil.emptyFill(), shapes: [], notes: '', notes2: []
    };
    const xml = await pkg.getText(slidePart);
    const slideRels = await OpcRel.readAll(pkg, OpcRel.relsPathFor(slidePart));
    const layoutPart = OpcRel.partOfType(slideRels, OpcRel.SLIDE_LAYOUT, pkg, '');
    let masterPart = OpcRel.partOfType(slideRels, OpcRel.SLIDE_MASTER, pkg, '');

    let layoutXml = '';
    if (layoutPart.length > 0 && pkg.has(layoutPart)) {
      layoutXml = await pkg.getText(layoutPart);
      slide.layoutType = XmlLite.attr(XmlLite.firstAttrs(layoutXml, 'sldLayout'), 'type');
      const layoutMaster = await PptxParser.relPart(pkg, layoutPart, OpcRel.SLIDE_MASTER);
      if (layoutMaster.length > 0) masterPart = layoutMaster;
    }
    if (masterPart.length === 0) masterPart = fallbackMaster;
    const masterXml = masterPart.length > 0 && pkg.has(masterPart) ? await pkg.getText(masterPart) : '';

    // 主题只在母版上，颜色映射也来自母版 <p:clrMap>；版式/幻灯片可整表覆盖
    const theme = await PptxParser.loadTheme(pkg, masterPart, slidePart);
    const map = XmlLite.findAll(masterXml, 'clrMap');
    if (map.length > 0) theme.applyClrMap(map[0].attrs);
    const lOvr = XmlLite.findAll(layoutXml, 'overrideClrMapping');
    if (lOvr.length > 0) theme.applyClrMap(lOvr[0].attrs);
    const sOvr = XmlLite.findAll(xml, 'overrideClrMapping');
    if (sOvr.length > 0) theme.applyClrMap(sOvr[0].attrs);

    const slideCtx = await PptxParser.ctxFor(pkg, slidePart, theme);
    const layoutCtx = layoutPart.length > 0 ? await PptxParser.ctxFor(pkg, layoutPart, theme) : null;
    const masterCtx = masterPart.length > 0 ? await PptxParser.ctxFor(pkg, masterPart, theme) : null;

    slide.hidden = XmlLite.attr(XmlLite.firstAttrs(xml, 'sld'), 'show') === '0';
    const cSld = PptxParser.cSldOf(xml);

    // 背景：slide → layout → master → 主题 bg1
    let bg = cSld === null ? PpUtil.emptyFill() : PptxParser.bgFill(cSld.body, slideCtx.draw());
    if (bg.kind === PpFillKind.UNSET && layoutXml.length > 0) {
      const lc = PptxParser.cSldOf(layoutXml);
      if (lc !== null && layoutCtx !== null) bg = PptxParser.bgFill(lc.body, layoutCtx.draw());
    }
    if (bg.kind === PpFillKind.UNSET && masterXml.length > 0) {
      const mc = PptxParser.cSldOf(masterXml);
      if (mc !== null && masterCtx !== null) bg = PptxParser.bgFill(mc.body, masterCtx.draw());
    }
    if (bg.kind === PpFillKind.UNSET) {
      const c = theme.resolve('<a:schemeClr val="bg1"/>', '');
      bg = PpUtil.emptyFill();
      if (c.hex.length > 0) {
        bg.kind = PpFillKind.SOLID;
        bg.hex = c.hex;
        bg.alpha = c.alpha;
      }
    }
    slide.bg = bg;
    // 背景图也是一种配图，必须登记，否则 PptxJob 不会把它解压到沙箱
    if (bg.kind === PpFillKind.BLIP) PptxParser.addImage(doc, bg.imagePart);

    let layout: Template | null = null;
    let master: Template | null = null;
    if (masterCtx !== null) master = PptxParser.template(masterXml, masterCtx, doc);
    if (layoutCtx !== null) {
      layout = PptxParser.template(layoutXml, layoutCtx, doc);
      slide.layoutName = PptxParser.cSldName(layoutXml);
    }

    const spTree = cSld === null ? '' : XmlLite.firstBody(cSld.body, 'spTree');
    const own: RawShape[] = [];
    PptxParser.walk(slideCtx, spTree, new PpXf(), own, doc);

    const layoutPhs = layout === null ? [] : layout.phs;
    const masterPhs = master === null ? [] : master.phs;
    const txTitle = master === null ? LstStyle.empty() : master.txTitle;
    const txBodyStyle = master === null ? LstStyle.empty() : master.txBody;
    const txOther = master === null ? LstStyle.empty() : master.txOther;

    const out: PpShape[] = [];
    let charts = 0;
    let media = 0;
    let diagrams = 0;
    // 母版/版式的非占位符形状先画，幻灯片内容盖在上面
    if (master !== null && masterCtx !== null) {
      PptxParser.decorate(master.plain, masterCtx, txOther, defaultLst, out);
    }
    if (layout !== null && layoutCtx !== null) {
      PptxParser.decorate(layout.plain, layoutCtx, txOther, defaultLst, out);
    }
    for (let i = 0; i < own.length; i++) {
      const s = own[i];
      const shape = PptxParser.finish(s, PptxParser.matchPh(s, layoutPhs, masterPhs),
        slideCtx, txTitle, txBodyStyle, txOther, defaultLst);
      if (shape === null) continue;
      if (s.kind === PpShapeKind.OBJECT) {
        if (s.objNote === '图表') charts++;
        else if (s.objNote === 'SmartArt') diagrams++;
        else if (s.objNote.indexOf('媒体') >= 0) media++;
      }
      if (shape.phType === 'title' || shape.phType === 'ctrTitle') {
        if (slide.title.length === 0) slide.title = PptxParser.plainText(shape);
      }
      out.push(shape);
    }
    // 版式装饰形状可能重复出现在母版里，母版形状排在最前，靠后的覆盖靠前的，保留即可
    slide.shapes = out;
    if (slide.title.length === 0) slide.title = PptxParser.firstText(out);

    const notesPart = await PptxParser.relPart(pkg, slidePart, OpcRel.NOTES_SLIDE);
    if (notesPart.length > 0) slide.notes = await PptxParser.notesText(pkg, notesPart);

    if (charts > 0) slide.notes2.push(charts + ' 个图表仅占位');
    if (diagrams > 0) slide.notes2.push(diagrams + ' 个 SmartArt 转文字');
    if (media > 0) slide.notes2.push(media + ' 个媒体未播放');
    return { slide: slide, chartCount: charts, diagramCount: diagrams, mediaCount: media };
  }

  // ---------- 主题与部件上下文 ----------

  /** 主题优先取母版挂的那份，退化到幻灯片自己挂的。 */
  private static async loadTheme(pkg: IOpcPackage, masterPart: string,
    slidePart: string): Promise<Theme> {
    const candidates: string[] = [];
    if (masterPart.length > 0) candidates.push(await PptxParser.relPart(pkg, masterPart, OpcRel.THEME));
    candidates.push(await PptxParser.relPart(pkg, slidePart, OpcRel.THEME));
    for (let i = 0; i < candidates.length; i++) {
      const p = candidates[i];
      if (p.length === 0 || !pkg.has(p)) continue;
      const x = await pkg.getText(p);
      if (x.length === 0) continue;
      return Theme.parse(x);
    }
    return Theme.blank();
  }

  private static async ctxFor(pkg: IOpcPackage, part: string, theme: Theme): Promise<PartCtx> {
    const c = new PartCtx();
    c.theme = theme;
    const rels = await OpcRel.readAll(pkg, OpcRel.relsPathFor(part));
    c.byId = OpcRel.mapById(rels);
    c.all = OpcRel.mapAll(rels);
    for (let i = 0; i < rels.length; i++) {
      const r = rels[i];
      c.links.set(r.id, r.external ? r.target : r.part);
    }
    return c;
  }

  private static async relPart(pkg: IOpcPackage, part: string, kind: string): Promise<string> {
    const rels = await OpcRel.readAll(pkg, OpcRel.relsPathFor(part));
    return OpcRel.partOfType(rels, kind, pkg, '');
  }

  /** 解析母版/版式的形状树与 txStyles。 */
  private static template(xml: string, pc: PartCtx, doc: PptxDoc | null): Template {
    const t = new Template();
    const cSld = PptxParser.cSldOf(xml);
    if (cSld !== null) {
      const bg = PptxParser.bgFill(cSld.body, pc.draw());
      if (bg.kind !== PpFillKind.UNSET) {
        t.bg = bg;
        t.hasBg = true;
      }
      const all: RawShape[] = [];
      // 母版/版式里也会放图片（公司 logo、装饰边框），和幻灯片图片一样要登记
      PptxParser.walk(pc, XmlLite.firstBody(cSld.body, 'spTree'), new PpXf(), all, doc);
      for (let i = 0; i < all.length; i++) {
        const s = all[i];
        if (s.phIdx >= 0 || s.phType.length > 0) {
          // 日期/页脚/页码由 <p:hf> 控制，不参与内容继承
          if (s.phType === 'dt' || s.phType === 'ftr' || s.phType === 'sldNum') continue;
          t.phs.push(s);
        } else {
          t.plain.push(s);
        }
      }
    }
    const tx = XmlLite.firstBody(xml, 'txStyles');
    if (tx.length > 0) {
      t.txTitle = PptxParser.lvlStyle(tx, 'titleStyle');
      t.txBody = PptxParser.lvlStyle(tx, 'bodyStyle');
      t.txOther = PptxParser.lvlStyle(tx, 'otherStyle');
    }
    return t;
  }

  /** <p:txStyles> 里每个样式再包一层，lvlNpPr 在其内部。 */
  private static lvlStyle(txStylesBody: string, name: string): LstStyle {
    const el = PptxParser.kidOf(txStylesBody, name);
    return el === null ? LstStyle.empty() : PpText.parseLstStyle(el.body);
  }

  private static defaultTextStyle(presXml: string): LstStyle {
    return PpText.parseLstStyle(XmlLite.firstBody(presXml, 'defaultTextStyle'));
  }

  /** <p:bg> 里是 <p:bgPr>（直接填充）或 <p:bgRef>（主题背景样式表，idx 从 1000 起）。 */
  private static bgFill(cSldBody: string, ctx: DrawCtx): PpFill {
    const el = PptxParser.kidOf(cSldBody, 'bg');
    if (el === null) return PpUtil.emptyFill();
    if (PptxParser.kidOf(el.body, 'bgRef') !== null) return PpDraw.bgRefFill(el.body, ctx);
    const pr = PptxParser.kidOf(el.body, 'bgPr');
    if (pr !== null) {
      const f = PpDraw.fillOf(pr.body, ctx);
      if (f.kind !== PpFillKind.UNSET) return f;
    }
    return PpUtil.emptyFill();
  }

  // ---------- 形状树 ----------

  private static walk(pc: PartCtx, spTree: string, xf: PpXf, out: RawShape[],
    doc: PptxDoc | null): void {
    const kids = Theme.children(spTree);
    for (let i = 0; i < kids.length; i++) {
      const el = kids[i];
      const n = el.name;
      if (n === 'grpSp') {
        PptxParser.walk(pc, el.body, PptxParser.groupXf(el.body, xf), out, doc);
        continue;
      }
      if (n === 'AlternateContent') {
        // 新版特性常包在 mc:AlternateContent 里，取 Choice 分支
        const ch = PptxParser.kidOf(el.body, 'Choice');
        if (ch !== null) PptxParser.walk(pc, ch.body, xf, out, doc);
        continue;
      }
      if (n !== 'sp' && n !== 'pic' && n !== 'cxnSp' && n !== 'graphicFrame') continue;
      const rec = PptxParser.shape(n, el, pc, xf);
      if (rec === null) continue;
      if (doc !== null) PptxParser.addImage(doc, rec.imagePart);
      out.push(rec);
    }
  }

  /** 同一张图常被背景、母版和多页重复引用，只登记一次（PptxJob 也据此统计配图数）。 */
  private static addImage(doc: PptxDoc, part: string): void {
    if (part.indexOf('ppt/media/') !== 0) return;
    for (let i = 0; i < doc.imageParts.length; i++) {
      if (doc.imageParts[i] === part) return;
    }
    doc.imageParts.push(part);
  }

  private static groupXf(grpBody: string, parent: PpXf): PpXf {
    const pr = PptxParser.kidOf(grpBody, 'grpSpPr');
    if (pr === null) return parent;
    const x = PptxParser.kidOf(pr.body, 'xfrm');
    if (x === null) return parent;
    const v = PptxParser.boxOf(x.body);
    if (v === null) return parent;
    const rot = PpUtil.int(XmlLite.attr(x.attrs, 'rot')) / 60000;
    const g = PpXf.ofGroup(v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7], rot,
      XmlLite.attr(x.attrs, 'flipH') === '1', XmlLite.attr(x.attrs, 'flipV') === '1');
    return parent.then(g);
  }

  /** 返回 [offX, offY, extX, extY, chOffX, chOffY, chExtX, chExtY]。 */
  private static boxOf(xfrmBody: string): number[] | null {
    const o = PptxParser.kidOf(xfrmBody, 'off');
    const e = PptxParser.kidOf(xfrmBody, 'ext');
    if (o === null || e === null) return null;
    const ch = PptxParser.kidOf(xfrmBody, 'chOff');
    const ce = PptxParser.kidOf(xfrmBody, 'chExt');
    return [PpUtil.int(XmlLite.attr(o.attrs, 'x')), PpUtil.int(XmlLite.attr(o.attrs, 'y')),
      PpUtil.int(XmlLite.attr(e.attrs, 'cx')), PpUtil.int(XmlLite.attr(e.attrs, 'cy')),
      ch === null ? 0 : PpUtil.int(XmlLite.attr(ch.attrs, 'x')),
      ch === null ? 0 : PpUtil.int(XmlLite.attr(ch.attrs, 'y')),
      ce === null ? 0 : PpUtil.int(XmlLite.attr(ce.attrs, 'cx')),
      ce === null ? 0 : PpUtil.int(XmlLite.attr(ce.attrs, 'cy'))];
  }

  private static shape(tag: string, el: ThemeStyle, pc: PartCtx, xf: PpXf): RawShape | null {
    const ctx = pc.draw();
    const s = new RawShape();
    s.kind = tag === 'pic' ? PpShapeKind.PICTURE
      : (tag === 'cxnSp' ? PpShapeKind.CONNECTOR
        : (tag === 'graphicFrame' ? PpShapeKind.TABLE : PpShapeKind.SHAPE));
    const body = el.body;

    // 名称/备选文字/隐藏/形状级超链接/占位符都挂在 nvXxxPr 下面
    const nv = PptxParser.kidAny(body, ['nvSpPr', 'nvPicPr', 'nvCxnSpPr', 'nvGraphicFramePr']);
    if (nv !== null) {
      const cnv = PptxParser.kidOf(nv.body, 'cNvPr');
      if (cnv !== null) {
        s.name = XmlLite.decode(XmlLite.attr(cnv.attrs, 'name'));
        s.altText = XmlLite.decode(XmlLite.attr(cnv.attrs, 'descr'));
        s.hidden = XmlLite.attr(cnv.attrs, 'hidden') === '1';
        const hl = XmlLite.findAll(cnv.body, 'hlinkClick');
        if (hl.length > 0) s.link = pc.relOf(XmlLite.attr(hl[0].attrs, 'r:id'));
      }
      const nvPr = PptxParser.kidOf(nv.body, 'nvPr');
      if (nvPr !== null) {
        const ph = PptxParser.kidOf(nvPr.body, 'ph');
        if (ph !== null) {
          s.phType = XmlLite.attr(ph.attrs, 'type');
          if (XmlLite.hasAttr(ph.attrs, 'idx')) s.phIdx = PpUtil.int(XmlLite.attr(ph.attrs, 'idx'));
        }
      }
    }

    // 形状几何；graphicFrame 的坐标写在 <p:xfrm>（没有 spPr）
    const props = PptxParser.kidAny(body, ['spPr', 'xfrm']);
    let xfrmBody = '';
    let xfrmAttrs = '';
    if (props !== null) {
      if (props.name === 'xfrm') {
        xfrmBody = props.body;
        xfrmAttrs = props.attrs;
      } else {
        const x = PptxParser.kidOf(props.body, 'xfrm');
        if (x !== null) {
          xfrmBody = x.body;
          xfrmAttrs = x.attrs;
        }
        s.fill = PpDraw.fillOf(props.body, ctx);
        s.line = PpDraw.lineOf(props.body, ctx);
        s.prst = PpDraw.geometry(props.body);
        s.adj = PpDraw.adjValues(props.body);
        s.shadow = PpDraw.hasShadow(props.body);
        if (tag === 'pic') s.crop = PpDraw.srcRect(props.body);
      }
    }
    const box = xfrmBody.length === 0 ? null : PptxParser.boxOf(xfrmBody);
    if (box !== null) {
      s.hasFrame = true;
      const cx = box[0] + box[2] / 2;
      const cy = box[1] + box[3] / 2;
      const w = Math.abs(box[2] * xf.sx());
      const h = Math.abs(box[3] * xf.sy());
      s.frame = { x: xf.px(cx, cy) - w / 2, y: xf.py(cx, cy) - h / 2, w: w, h: h };
      s.rot = PpUtil.int(XmlLite.attr(xfrmAttrs, 'rot')) / 60000 + xf.deg();
      s.flipH = (XmlLite.attr(xfrmAttrs, 'flipH') === '1') !== (xf.sx() < 0);
      s.flipV = (XmlLite.attr(xfrmAttrs, 'flipV') === '1') !== (xf.sy() < 0);
      while (s.rot <= -180) s.rot += 360;
      while (s.rot > 180) s.rot -= 360;
    }

    // <p:style> 的 fillRef/lnRef 展开成主题样式表条目
    const st = PptxParser.kidOf(body, 'style');
    if (st !== null) {
      s.styleFill = PpDraw.styleFill(st.body, ctx);
      s.styleLine = PpDraw.styleLine(st.body, ctx);
    }

    if (tag === 'graphicFrame') {
      PptxParser.graphicFrame(body, pc, s);
      return s;
    }
    const tx = PptxParser.kidOf(body, 'txBody');
    if (tx !== null) s.rawTx = tx.body;
    if (tag === 'sp' || tag === 'cxnSp') {
      const lst = PptxParser.kidOf(body, 'lstStyle');
      if (lst !== null) s.lst = PpText.parseLstStyle(lst.body);
    }
    if (tag === 'pic') {
      const bf = PptxParser.kidOf(body, 'blipFill');
      if (bf !== null) {
        const f = PpDraw.fillOf(bf.body, ctx);
        if (f.kind === PpFillKind.BLIP) s.imagePart = f.imagePart;
      }
    }
    return s;
  }

  /** graphicFrame：表格完整解析，图表/SmartArt/媒体退化成占位提示。 */
  private static graphicFrame(body: string, pc: PartCtx, s: RawShape): void {
    // 结构是 p:graphicFrame > a:graphic > a:graphicData > a:tbl
    const graphic = PptxParser.kidOf(body, 'graphic');
    const gd = graphic === null ? null : PptxParser.kidOf(graphic.body, 'graphicData');
    if (gd === null) {
      s.kind = PpShapeKind.OBJECT;
      s.objNote = '外部对象';
      return;
    }
    const uri = XmlLite.attr(gd.attrs, 'uri');
    if (uri.indexOf('/table') >= 0) {
      const tbl = PptxParser.kidOf(gd.body, 'tbl');
      if (tbl !== null) {
        s.kind = PpShapeKind.TABLE;
        s.table = PptxParser.table(tbl.body, pc);
        return;
      }
    }
    s.kind = PpShapeKind.OBJECT;
    if (uri.indexOf('/chart') >= 0) s.objNote = '图表';
    else if (uri.indexOf('diagram') >= 0) s.objNote = 'SmartArt';
    else if (uri.indexOf('media') >= 0 || uri.indexOf('movie') >= 0) s.objNote = '媒体';
    else if (uri.indexOf('oleObject') >= 0) s.objNote = '嵌入对象';
    else s.objNote = '外部内容';
    if (s.objNote === 'SmartArt') {
      // SmartArt 的图元在 ppt/diagrams/dataN.xml 里，这里只吃 graphicData 内的少量文本
      const ts = XmlLite.findAll(gd.body, 't');
      let joined = '';
      for (let i = 0; i < ts.length && i < 60; i++) {
        const v = XmlLite.decode(ts[i].body);
        if (v.length === 0) continue;
        joined += (joined.length === 0 ? '' : '\n') + v;
      }
      if (joined.length > 0) {
        s.rawTx = '<a:p><a:r><a:t>' + XmlLite.escapeHtml(joined) + '</a:t></a:r></a:p>';
      }
    }
  }

  /** 表格（a:tbl）：合并起点写 gridSpan/rowSpan，被吞掉的格子写 hMerge/vMerge。 */
  private static table(tblBody: string, pc: PartCtx): PpTable {
    const t: PpTable = { colW: [], rows: [], firstRow: false, bandRow: false };
    const pr = PptxParser.kidOf(tblBody, 'tblPr');
    if (pr !== null) {
      t.firstRow = XmlLite.attr(pr.attrs, 'firstRow') === '1';
      t.bandRow = XmlLite.attr(pr.attrs, 'bandRow') === '1';
    }
    const grid = PptxParser.kidOf(tblBody, 'tblGrid');
    if (grid !== null) {
      const cols = Theme.children(grid.body);
      for (let i = 0; i < cols.length; i++) {
        if (cols[i].name !== 'gridCol') continue;
        t.colW.push(PpUtil.int(XmlLite.attr(cols[i].attrs, 'w')));
      }
    }
    const trs = Theme.children(tblBody);
    for (let r = 0; r < trs.length; r++) {
      if (trs[r].name !== 'tr') continue;
      const row: PpTableRow = { hEmu: PpUtil.int(XmlLite.attr(trs[r].attrs, 'h')), cells: [] };
      const tcs = Theme.children(trs[r].body);
      for (let c = 0; c < tcs.length; c++) {
        if (tcs[c].name !== 'tc') continue;
        // 被合并吞掉的格子在原文件里同样存在（带 hMerge/vMerge），渲染时跳过即可
        row.cells.push(PptxParser.cell(tcs[c].body, pc));
      }
      t.rows.push(row);
    }
    return t;
  }

  private static cell(tcBody: string, pc: PartCtx): PpTableCell {
    const ctx = pc.draw();
    const cell: PpTableCell = {
      text: null, fill: PpUtil.emptyFill(), line: PpUtil.emptyLine(),
      lnL: PpUtil.emptyLine(), lnR: PpUtil.emptyLine(), lnT: PpUtil.emptyLine(),
      lnB: PpUtil.emptyLine(), anchor: '', marL: -1, marR: -1, marT: -1, marB: -1,
      hSpan: 1, vSpan: 1, merged: false
    };
    const tx = PptxParser.kidOf(tcBody, 'txBody');
    if (tx !== null) {
      const lst = PptxParser.kidOf(tx.body, 'lstStyle');
      cell.text = PpText.build(tx.body, lst === null ? LstStyle.empty() : PpText.parseLstStyle(lst.body),
        pc.theme, pc.links, 1);
    }
    const pr = PptxParser.kidOf(tcBody, 'tcPr');
    if (pr === null) return cell;
    const a = pr.attrs;
    cell.hSpan = Math.max(1, PpUtil.int(XmlLite.attr(a, 'gridSpan')));
    cell.vSpan = Math.max(1, PpUtil.int(XmlLite.attr(a, 'rowSpan')));
    if (XmlLite.attr(a, 'hMerge') === '1' || XmlLite.attr(a, 'vMerge') === '1') cell.merged = true;
    cell.anchor = XmlLite.attr(a, 'anchor');
    cell.marL = PpText.attrNum(a, 'marL', -1);
    cell.marR = PpText.attrNum(a, 'marR', -1);
    cell.marT = PpText.attrNum(a, 'marT', -1);
    cell.marB = PpText.attrNum(a, 'marB', -1);
    cell.fill = PpDraw.fillOf(pr.body, ctx);
    cell.line = PpDraw.lineOf(pr.body, ctx);
    cell.lnL = PpDraw.lineNamed(pr.body, 'lnL', ctx);
    cell.lnR = PpDraw.lineNamed(pr.body, 'lnR', ctx);
    cell.lnT = PpDraw.lineNamed(pr.body, 'lnT', ctx);
    cell.lnB = PpDraw.lineNamed(pr.body, 'lnB', ctx);
    return cell;
  }

  // ---------- 继承合并 ----------

  /** 占位符匹配：同 idx 优先，其次同 type（type 缺省视为 body）；版式和母版各取一个组成继承链。 */
  private static matchPh(s: RawShape, layoutPhs: RawShape[], masterPhs: RawShape[]): RawShape[] {
    const chain: RawShape[] = [];
    if (s.phIdx < 0 && s.phType.length === 0) return chain;
    const l = PptxParser.findPh(layoutPhs, s);
    if (l !== null) chain.push(l);
    const m = PptxParser.findPh(masterPhs, s);
    if (m !== null && m !== l) chain.push(m);
    return chain;
  }

  private static findPh(list: RawShape[], s: RawShape): RawShape | null {
    const key = s.phType.length > 0 ? s.phType : 'body';
    if (s.phIdx >= 0) {
      for (let i = 0; i < list.length; i++) if (list[i].phIdx === s.phIdx) return list[i];
    }
    for (let i = 0; i < list.length; i++) {
      const t = list[i].phType.length > 0 ? list[i].phType : 'body';
      if (t === key) return list[i];
    }
    return null;
  }

  private static decorate(list: RawShape[], pc: PartCtx, txOther: LstStyle,
    defaultLst: LstStyle, out: PpShape[]): void {
    for (let i = 0; i < list.length; i++) {
      const shape = PptxParser.finish(list[i], [], pc, txOther, txOther, txOther, defaultLst);
      if (shape !== null) out.push(shape);
    }
  }

  /** 把 RawShape 连同继承链换算成渲染用的 PpShape；没有可见内容的返回 null。 */
  private static finish(s: RawShape, tmpls: RawShape[], pc: PartCtx,
    txTitle: LstStyle, txBodyStyle: LstStyle, txOther: LstStyle,
    defaultLst: LstStyle): PpShape | null {
    if (s.hidden) return null;
    let fill = PpUtil.copyFill(s.fill);
    if (fill.kind === PpFillKind.UNSET) fill = PpUtil.copyFill(s.styleFill);
    let line = PpUtil.copyLine(s.line);
    if (line.kind === PpFillKind.UNSET) line = PpUtil.copyLine(s.styleLine);

    // 版式在前、母版在后：逐层补几何、填充、描边、几何类型
    let frame = PptxParser.rect(s.frame);
    let hasFrame = s.hasFrame;
    let prst = s.prst;
    let adj = s.adj;
    let shadow = s.shadow;
    let phType = s.phType;
    let phIdx = s.phIdx;
    let imagePart = s.imagePart;
    const srcs: LstStyle[] = [s.lst];
    for (let k = 0; k < tmpls.length; k++) {
      const t = tmpls[k];
      if (!hasFrame && t.hasFrame) {
        frame = PptxParser.rect(t.frame);
        hasFrame = true;
      }
      if (fill.kind === PpFillKind.UNSET) fill = PpUtil.copyFill(t.fill);
      if (fill.kind === PpFillKind.UNSET) fill = PpUtil.copyFill(t.styleFill);
      if (line.kind === PpFillKind.UNSET) line = PpUtil.copyLine(t.line);
      if (line.kind === PpFillKind.UNSET) line = PpUtil.copyLine(t.styleLine);
      if (prst.length === 0) prst = t.prst;
      if (adj.size === 0) adj = t.adj;
      if (imagePart.length === 0) imagePart = t.imagePart;
      if (phType.length === 0) phType = t.phType;
      if (phIdx < 0) phIdx = t.phIdx;
      shadow = shadow || t.shadow;
      srcs.push(t.lst);
    }
    if (fill.kind === PpFillKind.GROUP) fill = PpUtil.emptyFill();
    if (s.kind !== PpShapeKind.TABLE && (frame.w <= 0 || frame.h <= 0)) return null;

    const styleLst = PptxParser.txStyle(phType, s.kind, txTitle, txBodyStyle, txOther);
    srcs.push(styleLst);
    srcs.push(defaultLst);
    let text: PpTextBody | null = null;
    if (s.rawTx.length > 0) {
      text = PpText.build(s.rawTx, PpText.collapse(srcs), pc.theme, pc.links, 1);
      if (!PptxParser.visible(text)) text = null;
    }

    const hasFill = fill.kind === PpFillKind.SOLID || fill.kind === PpFillKind.GRAD ||
      fill.kind === PpFillKind.BLIP || fill.kind === PpFillKind.PATTER;
    const visible = text !== null || s.table !== null || imagePart.length > 0 ||
      s.objNote.length > 0 || hasFill || line.kind !== PpFillKind.UNSET ||
      s.kind === PpShapeKind.CONNECTOR;
    if (!visible) return null;

    return {
      kind: s.kind, name: s.name, frame: frame, rot: s.rot, flipH: s.flipH, flipV: s.flipV,
      prst: prst, adj: adj, fill: fill, line: line, text: text, table: s.table,
      imagePart: imagePart, cropL: s.crop[0], cropT: s.crop[1], cropR: s.crop[2], cropB: s.crop[3],
      phType: phType, phIdx: phIdx, hidden: false, altText: s.altText, link: s.link,
      shadow: shadow, effectNote: s.objNote
    };
  }

  /** 标题类占位符用 titleStyle，其余占位符用 bodyStyle，非占位符用 otherStyle。 */
  private static txStyle(phType: string, kind: string, title: LstStyle,
    body: LstStyle, other: LstStyle): LstStyle {
    if (phType === 'title' || phType === 'ctrTitle') return title;
    if (phType.length > 0) return body;
    return kind === PpShapeKind.SHAPE ? other : body;
  }

  private static visible(text: PpTextBody): boolean {
    for (let i = 0; i < text.paras.length; i++) {
      const runs = text.paras[i].runs;
      for (let k = 0; k < runs.length; k++) {
        if (runs[k].br) return true;
        if (runs[k].text.length > 0) return true;
      }
    }
    return false;
  }

  private static plainText(shape: PpShape): string {
    if (shape.text === null) return '';
    let s = '';
    const paras = shape.text.paras;
    for (let i = 0; i < paras.length; i++) {
      const runs = paras[i].runs;
      for (let k = 0; k < runs.length; k++) s += runs[k].text;
      if (i < paras.length - 1) s += ' ';
    }
    return s.trim();
  }

  /** 没有标题占位符时，取字号最大的文本格作为页标题。 */
  private static firstText(list: PpShape[]): string {
    let best = '';
    let bestSz = 0;
    for (let i = 0; i < list.length; i++) {
      const sh = list[i];
      if (sh.kind !== PpShapeKind.SHAPE || sh.text === null) continue;
      const t = PptxParser.plainText(sh);
      if (t.length === 0) continue;
      let sz = 0;
      const paras = sh.text.paras;
      for (let p = 0; p < paras.length; p++) {
        const runs = paras[p].runs;
        for (let r = 0; r < runs.length; r++) {
          if (runs[r].text.length > 0 && runs[r].szPt > sz) sz = runs[r].szPt;
        }
      }
      if (sz > bestSz) {
        bestSz = sz;
        best = t;
      }
    }
    return best.length > 60 ? best.substring(0, 60) + '…' : best;
  }

  // ---------- 备注 ----------

  private static async notesText(pkg: IOpcPackage, part: string): Promise<string> {
    const xml = await pkg.getText(part);
    if (xml.length === 0) return '';
    const sps = XmlLite.findAll(xml, 'sp');
    const lines: string[] = [];
    for (let i = 0; i < sps.length; i++) {
      const nv = PptxParser.kidOf(sps[i].body, 'nvSpPr');
      if (nv !== null) {
        const nvPr = PptxParser.kidOf(nv.body, 'nvPr');
        const ph = nvPr === null ? null : PptxParser.kidOf(nvPr.body, 'ph');
        if (ph !== null) {
          const t = XmlLite.attr(ph.attrs, 'type');
          if (t === 'sldImg' || t === 'dt' || t === 'ftr' || t === 'sldNum') continue;
        }
      }
      const tx = PptxParser.kidOf(sps[i].body, 'txBody');
      if (tx === null) continue;
      const raws = PpText.rawParagraphs(tx.body);
      for (let k = 0; k < raws.length; k++) {
        const one = PptxParser.trim(PpText.paraText(raws[k]));
        if (one.length > 0) lines.push(one);
      }
    }
    return lines.join('\n');
  }

  private static trim(s: string): string {
    let a = 0;
    let b = s.length;
    while (a < b && PptxParser.isSpace(s.charAt(a))) a++;
    while (b > a && PptxParser.isSpace(s.charAt(b - 1))) b--;
    return s.substring(a, b);
  }

  private static isSpace(c: string): boolean {
    return c === ' ' || c === '\t' || c === '\n' || c === '\r' || c === '　';
  }

  // ---------- 小工具 ----------

  /** 取第一个同名直接子元素（忽略命名空间前缀）。 */
  private static kidOf(body: string, name: string): ThemeStyle | null {
    if (body.length === 0) return null;
    const kids = Theme.children(body);
    for (let i = 0; i < kids.length; i++) if (kids[i].name === name) return kids[i];
    return null;
  }

  /**
   * 根元素的内部 XML。
   * Theme.children 直接吃整份文档会返回根元素本身而不是它的子元素，所以要先剥这一层。
   */
  private static rootInner(xml: string): string {
    const kids = Theme.children(xml);
    return kids.length > 0 ? kids[0].body : '';
  }

  /** slide / layout / master 三个部件都有 <p:cSld>。 */
  private static cSldOf(xml: string): ThemeStyle | null {
    return PptxParser.kidOf(PptxParser.rootInner(xml), 'cSld');
  }

  /** 按候选名顺序取第一个存在的直接子元素。 */
  private static kidAny(body: string, names: string[]): ThemeStyle | null {
    if (body.length === 0) return null;
    const kids = Theme.children(body);
    for (let n = 0; n < names.length; n++) {
      for (let i = 0; i < kids.length; i++) {
        if (kids[i].name === names[n]) return kids[i];
      }
    }
    return null;
  }

  private static cSldName(xml: string): string {
    const c = PptxParser.cSldOf(xml);
    return c === null ? '' : XmlLite.attr(c.attrs, 'name');
  }

  private static rect(r: PpRect): PpRect {
    return { x: r.x, y: r.y, w: r.w, h: r.h };
  }
}
