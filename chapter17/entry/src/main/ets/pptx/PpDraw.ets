import { XmlLite, XmlFragment } from './XmlLite';
import { Theme, ThemeStyle } from './Theme';
import { PpFill, PpFillKind, PpGradStop, PpLine, PpUtil } from './PpTypes';

/** 解析填充/描边需要的上下文：主题 + 当前部件的 rId→图片部件映射。 */
export interface DrawCtx {
  theme: Theme;
  rels: Map<string, string>;
}

/**
 * DrawingML 填充与描边（ECMA-376 Part 1 的 EG_FillProperties 与 a:ln）。
 *
 * 只认属性容器的「直接子元素」：<p:spPr> 里的 <a:ln> 内部也有 <a:solidFill>，
 * 用全局查找会把描边色误当成填充色。
 */
export class PpDraw {

  /** 从 spPr / tcPr 这类容器的内部 XML 里取填充。 */
  static fillOf(propsBody: string, ctx: DrawCtx): PpFill {
    const kids = Theme.children(propsBody);
    for (let i = 0; i < kids.length; i++) {
      const f = PpDraw.fillFrom(kids[i], '', ctx);
      if (f !== null) return f;
    }
    return PpUtil.emptyFill();
  }
  /** 从属性容器里取描边。 */
  static lineOf(propsBody: string, ctx: DrawCtx): PpLine {
    const kids = Theme.children(propsBody);
    for (let i = 0; i < kids.length; i++) {
      if (kids[i].name !== 'ln') continue;
      return PpDraw.lineFrom(kids[i], '', ctx);
    }
    return PpUtil.emptyLine();
  }

  /**
   * 取容器里指定名字的线元素（表格单元格用 a:lnL / a:lnR / a:lnT / a:lnB）。
   * 元素不存在时返回 kind=UNSET，调用方据此决定是否覆盖上一层的边框。
   */
  static lineNamed(propsBody: string, name: string, ctx: DrawCtx): PpLine {
    const kids = Theme.children(propsBody);
    for (let i = 0; i < kids.length; i++) {
      if (kids[i].name !== name) continue;
      return PpDraw.lineFrom(kids[i], '', ctx);
    }
    return PpUtil.emptyLine();
  }

  /**
   * 形状样式引用：
   * <p:style><a:fillRef idx="2"><a:schemeClr val="accent2"/></a:fillRef>…</p:style>
   * idx 从 1 起对应主题 fmtScheme 的 fillStyleLst，样式里的 phClr 换成引用处的方案色。
   */
  static styleFill(styleBody: string, ctx: DrawCtx): PpFill {
    const ref = XmlLite.findAll(styleBody, 'fillRef');
    if (ref.length === 0) return PpUtil.emptyFill();
    const idx = PpUtil.int(XmlLite.attr(ref[0].attrs, 'idx')) - 1;
    const list = ctx.theme.fillStyles;
    if (idx < 0 || idx >= list.length) return PpDraw.refFallback(ref[0], ctx);
    const hit = PpDraw.fillFrom(list[idx], PpDraw.schemeNameOf(ref[0].body), ctx);
    return hit === null ? PpDraw.refFallback(ref[0], ctx) : hit;
  }

  static styleLine(styleBody: string, ctx: DrawCtx): PpLine {
    const ref = XmlLite.findAll(styleBody, 'lnRef');
    if (ref.length === 0) return PpUtil.emptyLine();
    const idx = PpUtil.int(XmlLite.attr(ref[0].attrs, 'idx')) - 1;
    const list = ctx.theme.lineStyles;
    if (idx < 0 || idx >= list.length) return PpUtil.emptyLine();
    return PpDraw.lineFrom(list[idx], PpDraw.schemeNameOf(ref[0].body), ctx);
  }

  /** <p:bgRef idx="1001"> —— 1001/1002/1003 对应 bgFillStyleLst 的第 1/2/3 条。 */
  static bgRefFill(bgBody: string, ctx: DrawCtx): PpFill {
    const ref = XmlLite.findAll(bgBody, 'bgRef');
    if (ref.length === 0) return PpUtil.emptyFill();
    const idx = PpUtil.int(XmlLite.attr(ref[0].attrs, 'idx'));
    const list = ctx.theme.bgStyles;
    const pos = idx >= 1000 ? (idx % 1000) - 1 : idx - 1;
    if (pos < 0 || pos >= list.length) return PpDraw.refFallback(ref[0], ctx);
    const hit = PpDraw.fillFrom(list[pos], PpDraw.schemeNameOf(ref[0].body), ctx);
    return hit === null ? PpDraw.refFallback(ref[0], ctx) : hit;
  }

  /** 引用处只给了一个方案色、样式表里查不到对应条目时的兜底。 */
  private static refFallback(ref: XmlFragment, ctx: DrawCtx): PpFill {
    const c = ctx.theme.resolve(ref.body, '');
    const f = PpUtil.emptyFill();
    if (c.hex.length === 0) return f;
    f.kind = PpFillKind.SOLID;
    f.hex = c.hex;
    f.alpha = c.alpha;
    return f;
  }

  /** 一个元素是否是填充元素；不是返回 null，让调用方继续找下一个。 */
  private static fillFrom(el: ThemeStyle, phClr: string, ctx: DrawCtx): PpFill | null {
    if (el.name === 'noFill') {
      const f = PpUtil.emptyFill();
      f.kind = PpFillKind.NONE;
      return f;
    }
    if (el.name === 'solidFill') {
      const c = ctx.theme.resolve(el.body, phClr);
      const f = PpUtil.emptyFill();
      if (c.hex.length === 0) {
        // 色值解析不出来（未替换的 phClr 等）按无填充处理，否则会画出突兀的黑块
        f.kind = PpFillKind.NONE;
        return f;
      }
      f.kind = PpFillKind.SOLID;
      f.hex = c.hex;
      f.alpha = c.alpha;
      return f;
    }
    if (el.name === 'gradFill') return PpDraw.grad(el.body, phClr, ctx);
    if (el.name === 'blipFill') return PpDraw.blip(el.body, phClr, ctx);
    // p:pic 的 <p:blipFill> 直接子里就是 <a:blip>，按元素本身取图
    if (el.name === 'blip') return PpDraw.blipOf(el.attrs, ctx);
    if (el.name === 'pattFill') return PpDraw.patt(el.body, phClr, ctx);
    if (el.name === 'grpFill') {
      const f = PpUtil.emptyFill();
      f.kind = PpFillKind.GROUP;
      return f;
    }
    return null;
  }

  private static grad(body: string, phClr: string, ctx: DrawCtx): PpFill {
    const f = PpUtil.emptyFill();
    const gs = XmlLite.findAll(body, 'gs');
    const stops: PpGradStop[] = [];
    for (let i = 0; i < gs.length; i++) {
      const c = ctx.theme.resolve(gs[i].body, phClr);
      if (c.hex.length === 0) continue;
      stops.push({ pos: PpUtil.int(XmlLite.attr(gs[i].attrs, 'pos')), hex: c.hex, alpha: c.alpha });
    }
    if (stops.length === 0) {
      f.kind = PpFillKind.NONE;
      return f;
    }
    f.kind = PpFillKind.GRAD;
    f.stops = stops;
    const lin = XmlLite.findAll(body, 'lin');
    // OOXML 角度是 60000 分之一度、0° 指向右且顺时针；CSS 的 0deg 指向正上方
    f.gradAngle = lin.length > 0 ? PpUtil.int(XmlLite.attr(lin[0].attrs, 'ang')) / 60000 + 90 : 90;
    const path = XmlLite.findAll(body, 'path');
    if (path.length > 0) f.gradPath = XmlLite.attr(path[0].attrs, 'path');
    return f;
  }

  private static blip(body: string, phClr: string, ctx: DrawCtx): PpFill {
    const blip = XmlLite.findAll(body, 'blip');
    if (blip.length === 0) return PpDraw.noImage();
    const f = PpDraw.blipOf(blip[0].attrs, ctx);
    f.tileFill = body.indexOf('<a:tile') >= 0;
    return f;
  }

  /** 从 <a:blip> 自己的属性里取图片部件。 */
  private static blipOf(attrs: string, ctx: DrawCtx): PpFill {
    const f = PpUtil.emptyFill();
    const embed = XmlLite.attr(attrs, 'r:embed');
    const link = XmlLite.attr(attrs, 'r:link');
    const id = embed.length > 0 ? embed : link;
    const hit = ctx.rels.get(id);
    const part = hit === undefined ? '' : hit;
    if (part.length === 0) {
      f.kind = PpFillKind.NONE;
      return f;
    }
    f.kind = PpFillKind.BLIP;
    f.imagePart = part;
    return f;
  }

  private static noImage(): PpFill {
    const f = PpUtil.emptyFill();
    f.kind = PpFillKind.NONE;
    return f;
  }

  private static patt(body: string, phClr: string, ctx: DrawCtx): PpFill {
    const f = PpUtil.emptyFill();
    const frag = XmlLite.findAll(body, 'patt');
    f.kind = PpFillKind.PATTER;
    f.patt = frag.length > 0 ? XmlLite.attr(frag[0].attrs, 'val') : '';
    const fg = XmlLite.findAll(body, 'fgClr');
    const bg = XmlLite.findAll(body, 'bgClr');
    if (fg.length > 0) f.hex = ctx.theme.resolve(fg[0].body, phClr).hex;
    if (bg.length > 0) f.pattHex = ctx.theme.resolve(bg[0].body, phClr).hex;
    return f;
  }

  /** a:ln 元素 → 描边。fillFrom 的 line 版本。 */
  private static lineFrom(el: ThemeStyle, phClr: string, ctx: DrawCtx): PpLine {
    const l = PpUtil.emptyLine();
    l.wPt = PpUtil.int(XmlLite.attr(el.attrs, 'w')) / 12700;
    l.cap = XmlLite.attr(el.attrs, 'cap');
    const kids = Theme.children(el.body);
    let sawFill = false;
    for (let i = 0; i < kids.length; i++) {
      const k = kids[i];
      if (k.name === 'noFill') {
        sawFill = true;
        l.kind = PpFillKind.NONE;
        l.wPt = 0;
      } else if (k.name === 'solidFill') {
        sawFill = true;
        const c = ctx.theme.resolve(k.body, phClr);
        if (c.hex.length === 0) {
          l.kind = PpFillKind.NONE;
          l.wPt = 0;
        } else {
          l.kind = PpFillKind.SOLID;
          l.hex = c.hex;
          l.alpha = c.alpha;
        }
      } else if (k.name === 'gradFill') {
        sawFill = true;
        l.kind = PpFillKind.GRAD;
        l.grad = PpDraw.grad(k.body, phClr, ctx);
      } else if (k.name === 'prstDash') {
        l.dash = XmlLite.attr(k.attrs, 'val');
      }
    }
    if (!sawFill) {
      // <a:ln w="12700"/> 省略颜色时 PowerPoint 取主题第一文本色
      const t = ctx.theme.baseColor('tx1');
      if (t.length === 0) {
        l.kind = PpFillKind.NONE;
        l.wPt = 0;
      } else {
        l.kind = PpFillKind.SOLID;
        l.hex = t;
      }
    }
    if (l.wPt <= 0 && l.kind !== PpFillKind.NONE) {
      // 样式表里少数条目不带 w，用 PowerPoint 的默认 0.75pt
      l.wPt = 0.75;
    }
    return l;
  }

  /** 取容器里第一个 schemeClr 的 val（fillRef/lnRef 的基准色名）。 */
  private static schemeNameOf(body: string): string {
    const sch = XmlLite.findAll(body, 'schemeClr');
    return sch.length > 0 ? XmlLite.attr(sch[0].attrs, 'val') : '';
  }

  /** 形状几何 <a:prstGeom prst="roundRect"><a:avLst/></a:prstGeom>。 */
  static geometry(propsBody: string): string {
    const kids = Theme.children(propsBody);
    for (let i = 0; i < kids.length; i++) {
      if (kids[i].name === 'prstGeom') return XmlLite.attr(kids[i].attrs, 'prst');
      if (kids[i].name === 'custGeom') return 'custom';
    }
    return '';
  }

  /** 预设几何的调整参数（roundRect 的 adj、arrow 的 headEnd 等）。 */
  static adjValues(propsBody: string): Map<string, number> {
    const out = new Map<string, number>();
    const gdws = XmlLite.findAll(propsBody, 'gd');
    for (let i = 0; i < gdws.length; i++) {
      const name = XmlLite.attr(gdws[i].attrs, 'name');
      const val = PpUtil.int(XmlLite.attr(gdws[i].attrs, 'fmla').replace('val ', ''));
      if (name.length > 0) out.set(name, val / 100000);
    }
    return out;
  }

  /** 图片裁剪 <a:srcRect l="10000" t="0" r="0" b="0"/>，千分比。 */
  static srcRect(propsBody: string): number[] {
    const frags = XmlLite.findAll(propsBody, 'srcRect');
    if (frags.length === 0) return [0, 0, 0, 0];
    const a = frags[0].attrs;
    return [PpUtil.int(XmlLite.attr(a, 'l')) / 1000, PpUtil.int(XmlLite.attr(a, 't')) / 1000,
      PpUtil.int(XmlLite.attr(a, 'r')) / 1000, PpUtil.int(XmlLite.attr(a, 'b')) / 1000];
  }

  /** 是否存在阴影类效果（决定要不要给元素加投影）。 */
  static hasShadow(propsBody: string): boolean {
    return propsBody.indexOf('<a:outerShdw') >= 0 || propsBody.indexOf('<a:innerShdw') >= 0;
  }
}
