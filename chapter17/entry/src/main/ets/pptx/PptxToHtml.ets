import { XmlLite } from './XmlLite';
import { Theme } from './Theme';
import {
  PpBulletKind, PpFill, PpFillKind, PpLine, PpPara, PpRun, PpShape, PpShapeKind, PpSlide,
  PpTable, PpTableCell, PpTextBody, PpUtil, PptxDoc
} from './PpTypes';

/** Web 页面里的翻页、目录按钮通过名为 pptxBridge 的 jsProxy 回调 ArkTS。 */
const BRIDGE = 'pptxBridge';

/** 文本排版参数：页码给 slidenum 域，linkOf 把内部链接换算成页下标。 */
interface TextOpt {
  /** 页码，用于 slidenum 域 */
  pageNo: number;
  /** 内部链接目标部件名 → 页下标，查不到时降级成不可点 */
  linkOf: (part: string) => number;
  /** 表格里排版：文本块必须随单元格自然撑高，不能用绝对定位铺满形状 */
  inCell: boolean;
}

/**
 * 幻灯片 → HTML。
 *
 * 画布按 96dpi 把 EMU 换算成 CSS 像素（12192000×6858000 EMU = 1280×720 px），
 * 形状一律绝对定位，整块再用 transform: scale() 适配屏宽，这样字号、行距、
 * 边框粗细都可以直接用 pt/px 原样落地，不必跟着屏幕重算。
 * 适配屏宽后小字仍偏小，细节交给页面的双指缩放（viewport 不写 user-scalable=no，
 * 配合 Web 组件的 zoomAccess(true)）；缩放只动视觉视口，fit() 的布局不受影响。
 *
 * 两种模式：
 * - renderSlide：只出一页，翻页走 pptxBridge 回调 ArkTS 重新 loadData，避免一次塞进整套 deck；
 * - render：所有页内联，便于在浏览器里离线核对。
 */
export class PptxToHtml {

  /** 每页渲染时形状数量的软上限（超过就只保留有文字/图片的形状）。 */
  private static readonly MAX_SHAPES: number = 260;

  static canvasW(doc: PptxDoc): number {
    return PpUtil.emuToPx(doc.width);
  }

  static canvasH(doc: PptxDoc): number {
    return PpUtil.emuToPx(doc.height);
  }

  /** 分页模式：单页画布 + 顶部信息 + 底部翻页条 + 目录/备注面板。 */
  static renderSlide(doc: PptxDoc, imageResolver: (part: string) => string, index: number): string {
    const w = PptxToHtml.canvasW(doc);
    const h = PptxToHtml.canvasH(doc);
    const n = index >= 0 && index < doc.slides.length ? index : 0;
    const slide = doc.slides[n];
    const sb = new StringBuilder();
    sb.append(PptxToHtml.head(doc, w, true));
    sb.append(PptxToHtml.topBar(doc, n));
    sb.append('<div class="stage" id="stage"><div class="slide" id="slide" style="width:' +
      PptxToHtml.n(w) + 'px;height:' + PptxToHtml.n(h) + 'px;' +
      PptxToHtml.bgCss(slide.bg, imageResolver) + '">');
    sb.append(PptxToHtml.shapes(doc, slide, imageResolver, n));
    sb.append('</div></div>');
    sb.append(PptxToHtml.pager(doc, n));
    sb.append(PptxToHtml.tocPanel(doc, n));
    sb.append(PptxToHtml.notesPanel(slide));
    sb.append(PptxToHtml.tailScript(w, h, true));
    sb.append('</body></html>');
    return sb.finish('');
  }

  /** 离线审阅模式：所有页内联，页宽固定缩放。 */
  static render(doc: PptxDoc, imageResolver: (part: string) => string): string {
    const w = PptxToHtml.canvasW(doc);
    const h = PptxToHtml.canvasH(doc);
    const sb = new StringBuilder();
    sb.append(PptxToHtml.head(doc, w, false));
    sb.append(PptxToHtml.topBar(doc, -1));
    for (let i = 0; i < doc.slides.length; i++) {
      const s = doc.slides[i];
      sb.append('<div class="card"><div class="cap">' + (i + 1) + '. ' + PptxToHtml.esc(s.title) +
        '</div><div class="frame" style="width:' + PptxToHtml.n(w) + 'px;height:' + PptxToHtml.n(h) +
        'px;transform-origin:top left">' +
        '<div class="slide" style="width:' + PptxToHtml.n(w) + 'px;height:' + PptxToHtml.n(h) + 'px;' +
        PptxToHtml.bgCss(s.bg, imageResolver) + '">');
      sb.append(PptxToHtml.shapes(doc, s, imageResolver, i));
      sb.append('</div></div>');
      if (s.notes.length > 0) {
        sb.append('<div class="note"><b>备注</b>' + PptxToHtml.esc(s.notes).split('\n').join('<br>') + '</div>');
      }
      sb.append('</div>');
    }
    sb.append(PptxToHtml.tailScript(w, h, false));
    sb.append('</body></html>');
    return sb.finish('');
  }

  // ---------- 形状 ----------

  private static shapes(doc: PptxDoc, slide: PpSlide,
    imageResolver: (part: string) => string, pageNo: number): string {
    const opt: TextOpt = { pageNo: pageNo + 1, linkOf: PptxToHtml.linkIndex(doc), inCell: false };
    let list = slide.shapes;
    if (list.length > PptxToHtml.MAX_SHAPES) {
      const kept: PpShape[] = [];
      for (let i = 0; i < list.length; i++) {
        const s = list[i];
        if (s.text !== null || s.imagePart.length > 0 || s.table !== null) kept.push(s);
      }
      if (kept.length > 0) list = kept;
    }
    let html = '';
    for (let i = 0; i < list.length; i++) {
      html += PptxToHtml.shape(list[i], imageResolver, opt);
    }
    return html;
  }

  private static shape(sh: PpShape, imageResolver: (part: string) => string,
    opt: TextOpt): string {
    const x = PpUtil.emuToPx(sh.frame.x);
    const y = PpUtil.emuToPx(sh.frame.y);
    const w = PpUtil.emuToPx(sh.frame.w);
    const h = PpUtil.emuToPx(sh.frame.h);
    if (sh.kind === PpShapeKind.CONNECTOR) return PptxToHtml.connector(sh, x, y, w, h);

    let style = 'left:' + PptxToHtml.n(x) + 'px;top:' + PptxToHtml.n(y) + 'px;width:' +
      PptxToHtml.n(w) + 'px;height:' + PptxToHtml.n(h) + 'px;';
    style += PptxToHtml.fillCss(sh.fill, sh);
    style += PptxToHtml.lineCss(sh.line);
    const geo = PptxToHtml.geometryCss(sh, w, h);
    style += geo;
    if (sh.shadow) style += 'box-shadow:2px 3px 7px rgba(0,0,0,.32);';
    const sx = sh.flipH ? '-1' : '1';
    const sy = sh.flipV ? '-1' : '1';
    if (Math.abs(sh.rot) > 0.05 || sh.flipH || sh.flipV) {
      style += 'transform:rotate(' + PptxToHtml.n(sh.rot) + 'deg) scale(' + sx + ',' + sy + ');';
    }
    const cls = 'sh' + (sh.imagePart.length > 0 ? ' pic' : '');
    let inner = '';
    if (sh.imagePart.length > 0) {
      const url = imageResolver(sh.imagePart);
      if (url.length > 0) inner += PptxToHtml.image(url, sh);
    }
    if (sh.table !== null) inner += PptxToHtml.table(sh.table, opt);
    else if (sh.text !== null) inner += PptxToHtml.text(sh.text, opt);
    if (sh.kind === PpShapeKind.OBJECT) {
      inner = '<div class="obj"><span class="objtag">' + PptxToHtml.esc(sh.effectNote) + '</span>' + inner + '</div>';
    }
    const link = sh.link.length > 0 ? PptxToHtml.linkAttr(sh.link, opt) : '';
    return '<div class="' + cls + '" style="' + style + '"' + link +
      (sh.altText.length > 0 ? ' title="' + PptxToHtml.esc(sh.altText) + '"' : '') + '>' + inner + '</div>';
  }

  private static image(url: string, sh: PpShape): string {
    const cl = Math.max(0, Math.min(0.9, sh.cropL));
    const ct = Math.max(0, Math.min(0.9, sh.cropT));
    const cr = Math.max(0, Math.min(0.9, sh.cropR));
    const cb = Math.max(0, Math.min(0.9, sh.cropB));
    if (cl + cr + ct + cb <= 0.001) {
      return '<img src="' + url + '" alt="" style="width:100%;height:100%;object-fit:fill;display:block"/>';
    }
    // srcRect 是四边各裁掉的千分比：把图等比放大后再负偏移，等价于显示中间那块
    const vw = 1 - cl - cr;
    const vh = 1 - ct - cb;
    return '<img src="' + url + '" alt="" style="position:absolute;display:block;' +
      'left:' + PptxToHtml.n(-cl / vw * 100) + '%;top:' + PptxToHtml.n(-ct / vh * 100) + '%;' +
      'width:' + PptxToHtml.n(100 / vw) + '%;height:' + PptxToHtml.n(100 / vh) + '%;object-fit:fill"/>';
  }

  /** 连接线：直线按角度旋转，折线/曲线用边框近似。 */
  private static connector(sh: PpShape, x: number, y: number, w: number, h: number): string {
    const color = sh.line.kind === PpFillKind.SOLID || sh.line.kind === PpFillKind.GRAD
      ? Theme.css(sh.line.hex, sh.line.alpha) : '#595959';
    const lw = Math.max(1, Math.round(sh.line.wPt * 4 / 3));
    const dash = sh.line.dash.length > 0 && sh.line.dash !== 'solid' ? 'dashed' : 'solid';
    if (sh.prst.indexOf('bent') >= 0 || sh.prst.indexOf('curved') >= 0 ||
      sh.prst.indexOf('blockedArrow') >= 0) {
      return '<div class="sh" style="left:' + PptxToHtml.n(x) + 'px;top:' + PptxToHtml.n(y) +
        'px;width:' + PptxToHtml.n(w) + 'px;height:' + PptxToHtml.n(h) + 'px;border-left:' + lw +
        'px ' + dash + ' ' + color + ';border-bottom:' + lw + 'px ' + dash + ' ' + color +
        ';background:transparent"></div>';
    }
    const len = Math.sqrt(w * w + h * h);
    const up = sh.flipH !== sh.flipV;
    const ang = Math.atan2(up ? -h : h, w) * 180 / Math.PI;
    const ty = up ? y + h : y;
    return '<div class="sh" style="left:' + PptxToHtml.n(x) + 'px;top:' + PptxToHtml.n(ty) +
      'px;width:' + PptxToHtml.n(len) + 'px;height:0;border-top:' + lw + 'px ' + dash + ' ' + color +
      ';transform-origin:left top;transform:rotate(' + PptxToHtml.n(ang) + 'deg);background:transparent"></div>';
  }

  // ---------- 填充与描边 ----------

  /** 幻灯片背景：<p:bg><p:bgPr><a:blipFill> 是整页背景图，stretch 铺满、tile 平铺。 */
  private static bgCss(f: PpFill, imageResolver: (part: string) => string): string {
    if (f.kind !== PpFillKind.BLIP) return PptxToHtml.fillCss(f, null);
    const url = f.imagePart.length > 0 ? imageResolver(f.imagePart) : '';
    if (url.length === 0) return 'background:#fff;';
    const safe = url.split("'").join('%27');
    return "background-image:url('" + safe + "');" +
      (f.tileFill ? 'background-size:auto;background-repeat:repeat;'
        : 'background-size:100% 100%;background-repeat:no-repeat;');
  }

  private static fillCss(f: PpFill, sh: PpShape | null): string {
    if (f.kind === PpFillKind.SOLID) {
      return f.hex.length === 0 ? '' : 'background:' + Theme.css(f.hex, f.alpha) + ';';
    }
    if (f.kind === PpFillKind.GRAD) {
      const stops = PptxToHtml.stops(f);
      if (stops.length === 0) return '';
      return f.gradPath === 'circle' || f.gradPath === 'shape'
        ? 'background:radial-gradient(' + stops + ');'
        : 'background:linear-gradient(' + PptxToHtml.n(f.gradAngle) + 'deg,' + stops + ');';
    }
    if (f.kind === PpFillKind.BLIP && sh !== null) {
      return 'background-size:100% 100%;background-repeat:' + (f.tileFill ? 'repeat' : 'no-repeat') + ';';
    }
    if (f.kind === PpFillKind.PATTER) {
      return f.hex.length === 0 ? '' : 'background:' + Theme.css(f.hex, 100) + ';';
    }
    return '';
  }

  private static stops(f: PpFill): string {
    let s = '';
    for (let i = 0; i < f.stops.length; i++) {
      const st = f.stops[i];
      if (i > 0) s += ',';
      s += Theme.css(st.hex, st.alpha) + ' ' + PptxToHtml.n(st.pos / 1000) + '%';
    }
    return s;
  }

  private static lineCss(l: PpLine): string {
    if (l.kind === PpFillKind.NONE || l.kind === PpFillKind.UNSET) return '';
    const width = l.wPt > 0 ? l.wPt * 4 / 3 : 1;
    let color = '';
    if (l.kind === PpFillKind.GRAD && l.grad !== null && l.grad.stops.length > 0) {
      color = Theme.css(l.grad.stops[0].hex, l.grad.stops[0].alpha);
    } else {
      color = Theme.css(l.hex, l.alpha);
    }
    if (color.length === 0) return '';
    const dash = l.dash.length > 0 && l.dash !== 'solid' && l.dash !== 'sysDash'? 'dashed' : 'solid';
    return 'border:' + PptxToHtml.n(Math.max(0.5, width)) + 'px ' + dash + ' ' + color + ';';
  }

  /** 预设几何只还原常见几种，其余按矩形处理。 */
  private static geometryCss(sh: PpShape, w: number, h: number): string {
    const p = sh.prst;
    if (p.length === 0 || p === 'rect' || p === 'custom') return '';
    if (p === 'ellipse' || p === 'oval' || p === 'circle') return 'border-radius:50%;';
    if (p === 'roundRect' || p === 'round1Rect' || p === 'round2DiagRect' || p === 'round2SameRect') {
      let adj = 0.16667;
      const hit = sh.adj.get('adj');
      if (hit !== undefined) adj = hit;
      const r = Math.min(w, h) * adj;
      return 'border-radius:' + PptxToHtml.n(r) + 'px;';
    }
    const clip = PptxToHtml.clipPath(p, sh);
    return clip.length === 0 ? '' : 'clip-path:' + clip + ';';
  }

  private static clipPath(p: string, sh: PpShape): string {
    if (p === 'diamond') return 'polygon(50% 0,100% 50%,50% 100%,0 50%)';
    if (p === 'isocelesTriangle' || p === 'triangle') return 'polygon(50% 0,100% 100%,0 100%)';
    if (p === 'rtTriangle') return 'polygon(0 0,100% 100%,0 100%)';
    if (p === 'parallelogram') return 'polygon(25% 0,100% 0,75% 100%,0 100%)';
    if (p === 'trapezoid') return 'polygon(20% 0,80% 0,100% 100%,0 100%)';
    if (p === 'hexagon') return 'polygon(25% 0,75% 0,100% 50%,75% 100%,25% 100%,0 50%)';
    if (p === 'octagon') return 'polygon(30% 0,70% 0,100% 30%,100% 70%,70% 100%,30% 100%,0 70%,0 30%)';
    if (p === 'rightArrow') return 'polygon(0 25%,65% 25%,65% 0,100% 50%,65% 100%,65% 75%,0 75%)';
    if (p === 'leftArrow') return 'polygon(100% 25%,35% 25%,35% 0,0 50%,35% 100%,35% 75%,100% 75%)';
    if (p === 'upArrow') return 'polygon(25% 100%,25% 35%,0 35%,50% 0,100% 35%,75% 35%,75% 100%)';
    if (p === 'downArrow') return 'polygon(25% 0,25% 65%,0 65%,50% 100%,100% 65%,75% 65%,75% 0)';
    if (p === 'plus') return 'polygon(35% 0,65% 0,65% 35%,100% 35%,100% 65%,65% 65%,65% 100%,35% 100%,35% 65%,0 65%,0 35%,35% 35%)';
    if (p === 'star5' || p === 'star4') {
      const pts: string[] = [];
      const spikes = p === 'star4' ? 4 : 5;
      for (let i = 0; i < spikes * 2; i++) {
        const ang = Math.PI * i / spikes - Math.PI / 2;
        const rad = i % 2 === 0 ? 50 : 22;
        pts.push(PptxToHtml.n(50 + rad * Math.cos(ang)) + '% ' + PptxToHtml.n(50 + rad * Math.sin(ang)) + '%');
      }
      return 'polygon(' + pts.join(',') + ')';
    }
    if (p === 'plaque') return 'border-radius:0 0 24px 24px;';
    return '';
  }

  // ---------- 文本 ----------

  private static text(body: PpTextBody, opt: TextOpt): string {
    if (body.paras.length === 0) return '';
    const ins = (v: number, def: number): number => PpUtil.emuToPx(v >= 0 ? v : def);
    let style = 'padding:' + PptxToHtml.n(ins(body.tIns, 45720)) + 'px ' +
      PptxToHtml.n(ins(body.rIns, 91440)) + 'px ' +
      PptxToHtml.n(ins(body.bIns, 45720)) + 'px ' +
      PptxToHtml.n(ins(body.lIns, 91440)) + 'px;';
    style += 'justify-content:' + (body.anchor === 'ctr' ? 'center'
      : (body.anchor === 'b' ? 'flex-end' : 'flex-start')) + ';';
    if (body.vert === 'vert' || body.vert === 'vert270' || body.vert === 'eaVert') {
      style += 'writing-mode:vertical-rl;';
    }
    const wrap = body.wrap === 'none' ? 'nowrap;overflow:visible' : 'normal';
    let inner = '';
    const counters = new Map<number, number>();
    for (let i = 0; i < body.paras.length; i++) {
      inner += PptxToHtml.para(body.paras[i], body, opt, wrap, counters);
    }
    return '<div class="' + (opt.inCell ? 'tx tc' : 'tx') + '" style="' + style +
      'flex-wrap:nowrap">' + inner + '</div>';
  }

  private static para(p: PpPara, body: PpTextBody, opt: TextOpt, wrap: string,
    counters: Map<number, number>): string {
    const base = PptxToHtml.baseRun(p);
    let st = '';
    const sz = base.szPt > 0 ? base.szPt * (body.fontScale > 0 ? body.fontScale : 1) : 18;
    st += 'font-size:' + PptxToHtml.n(sz) + 'pt;';
    if (p.lnSpcPts > 0) st += 'line-height:' + PptxToHtml.n(p.lnSpcPts * (body.fontScale > 0 ? body.fontScale : 1)) + 'pt;';
    else if (p.lnSpcPct > 0) st += 'line-height:' + PptxToHtml.n(p.lnSpcPct * (1 - body.lnSpcReduction / 100)) + '%;';
    if (p.spcBefPts > 0) st += 'margin-top:' + PptxToHtml.n(p.spcBefPts) + 'pt;';
    else if (p.spcBefPct > 0) st += 'margin-top:' + PptxToHtml.n(p.spcBefPct / 100) + 'em;';
    if (p.spcAftPts > 0) st += 'margin-bottom:' + PptxToHtml.n(p.spcAftPts) + 'pt;';
    else if (p.spcAftPct > 0) st += 'margin-bottom:' + PptxToHtml.n(p.spcAftPct / 100) + 'em;';
    const marL = PpUtil.emuToPx(p.marL < 0 ? 0 : p.marL);
    const indent = PpUtil.emuToPx(p.indent === 0 ? 0 : p.indent);
    if (marL > 0) st += 'padding-left:' + PptxToHtml.n(marL) + 'px;';
    if (indent !== 0) st += 'text-indent:' + PptxToHtml.n(indent) + 'px;';
    if (p.algn === 'ctr') st += 'text-align:center;';
    else if (p.algn === 'r' || p.algn === 'just') st += p.algn === 'just' ? 'text-align:justify;' : 'text-align:right;';
    else if (p.algn === 'dist') st += 'text-align:justify;';

    let html = '<div class="p" style="' + st + 'white-space:' + wrap + '">' +
      PptxToHtml.bullet(p, sz, marL, indent, counters) + '<span class="pb">';
    for (let i = 0; i < p.runs.length; i++) html += PptxToHtml.run(p.runs[i], opt);
    html += '</span></div>';
    return html;
  }

  /**
   * 项目符号。
   * marL 是正文缩进、indent 是负值悬挂量，把符号做成宽度 |indent| 的行内块，
   * 正文就正好落在 marL 处，和 PowerPoint 的制表位效果一致。
   */
  private static bullet(p: PpPara, sz: number, marL: number, indent: number,
    counters: Map<number, number>): string {
    if (p.buKind === PpBulletKind.NONE && p.buChar.length === 0) return '';
    let glyph = '';
    if (p.buKind === PpBulletKind.CHAR) glyph = PptxToHtml.wingdings(p.buChar);
    else if (p.buKind === PpBulletKind.AUTO_NUM) {
      const seen = (counters.get(p.lvl) ?? 0) + 1;
      counters.set(p.lvl, seen);
      glyph = PptxToHtml.autoNum(p.buAutoNum, seen);
    } else if (p.buChar.length > 0) glyph = PptxToHtml.wingdings(p.buChar);
    if (glyph.length === 0) return '';
    const fs = p.buSzPct > 0 ? sz * p.buSzPct / 100 : sz;
    let st = 'display:inline-block;width:' + PptxToHtml.n(Math.abs(indent)) + 'px;';
    st += 'font-size:' + PptxToHtml.n(fs) + 'pt;';
    if (p.buFont.length > 0) st += "font-family:'" + PptxToHtml.font(p.buFont) + "';";
    if (p.buHex.length > 0) st += 'color:#' + p.buHex + ';';
    return '<span class="bu" style="' + st + '">' + PptxToHtml.esc(glyph) + '</span>';
  }

  /** Wingdings/Webdings 用私用区码位表达，映射不到就退化成圆点。 */
  private static wingdings(s: string): string {
    if (s.length === 0) return '';
    const c = s.charCodeAt(0);
    if (c >= 0xF000 && c <= 0xF0FF) {
      const map = new Map<number, string>();
      map.set(0xF0B7, '•');
      map.set(0xF0A7, '▪');
      map.set(0xF0FC, '○');
      map.set(0xF0D8, '➢');
      map.set(0xF0E8, '➔');
      map.set(0xF0EA, '⇒');
      map.set(0xF06F, 'Ø');
      map.set(0xF071, 'Q');
      map.set(0xF09F, '✓');
      const hit = map.get(c);
      return hit === undefined ? '•' : hit;
    }
    return s;
  }

  private static autoNum(kind: string, n: number): string {
    if (kind.length === 0 || kind === 'contextualMargin') return n + '.';
    let core = String(n);
    if (kind.indexOf('alpha') >= 0) {
      core = String.fromCharCode(96 + ((n - 1) % 26) + 1);
      if (kind.indexOf('Upper') >= 0) core = core.toUpperCase();
    } else if (kind.indexOf('roman') >= 0) {
      core = PptxToHtml.roman(n);
      if (kind.indexOf('lower') >= 0) core = core.toLowerCase();
    }
    if (kind.indexOf('ParenR') >= 0) return core + ')';
    if (kind.indexOf('ParenBoth') >= 0) return '(' + core + ')';
    if (kind.indexOf('NoChar') >= 0 || kind.indexOf('None') >= 0) return core;
    return core + '.';
  }

  private static roman(n: number): string {
    const v: number[] = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
    const s: string[] = ['M', 'CM', 'D', 'CD', 'C', 'XC', 'L', 'XL', 'X', 'IX', 'V', 'IV', 'I'];
    let out = '';
    let left = Math.max(1, n);
    for (let i = 0; i < v.length; i++) {
      while (left >= v[i]) {
        out += s[i];
        left -= v[i];
      }
    }
    return out;
  }

  /** 空段落也要按 endParaRPr 撑出行高。 */
  private static baseRun(p: PpPara): PpRun {
    for (let i = 0; i < p.runs.length; i++) {
      if (p.runs[i].text.length > 0 || p.runs[i].szPt > 0) return p.runs[i];
    }
    if (p.endRun !== null) return p.endRun;
    return PpUtil.emptyRun();
  }

  private static run(r: PpRun, opt: TextOpt): string {
    if (r.br) return '<br/>';
    let text = r.text;
    if (r.field === 'slidenum' || r.field === 'slideNum') text = String(opt.pageNo);
    else if (r.field === 'dt' || r.field === 'datetime') text = '';
    if (text.length === 0 && r.field.length === 0) return '';
    if (r.caps) text = text.toUpperCase();
    let st = '';
    if (r.szPt > 0) st += 'font-size:' + PptxToHtml.n(r.szPt) + 'pt;';
    if (r.b === 1) st += 'font-weight:700;';
    if (r.i === 1) st += 'font-style:italic;';
    if (r.spacing !== 0) st += 'letter-spacing:' + PptxToHtml.n(r.spacing) + 'pt;';
    const fam = PptxToHtml.fonts(r);
    if (fam.length > 0) st += 'font-family:' + fam + ';';
    if (r.hex.length > 0) st += 'color:' + Theme.css(r.hex, r.alpha) + ';';
    if (r.highlight.length === 6) st += 'background:#' + r.highlight + ';';
    const deco: string[] = [];
    if (r.u.length > 0 && r.u !== 'none') deco.push('underline');
    if (r.strike === 'sngStrike' || r.strike === 'dblStrike') deco.push('line-through');
    if (deco.length > 0) st += 'text-decoration:' + deco.join(' ') + ';';
    if (r.baseline > 0) st += 'vertical-align:super;font-size:' + PptxToHtml.n(r.szPt * 0.66) + 'pt;';
    else if (r.baseline < 0) st += 'vertical-align:sub;font-size:' + PptxToHtml.n(r.szPt * 0.66) + 'pt;';
    const esc = PptxToHtml.esc(text).split('\n').join('<br/>');
    let html = st.length > 0 ? '<span style="' + st + '">' + esc + '</span>' : esc;
    if (r.link.length > 0) html = '<a ' + PptxToHtml.linkAttr(r.link, opt) + '>' + html + '</a>';
    return html;
  }

  /** 字体名里的引号必须用单引号：整串要塞进 style="…"，双引号会提前截断属性。 */
  private static fonts(r: PpRun): string {
    let s = '';
    if (r.latin.length > 0) s += "'" + PptxToHtml.font(r.latin) + "',";
    if (r.ea.length > 0) s += "'" + PptxToHtml.font(r.ea) + "',";
    if (r.cs.length > 0) s += "'" + PptxToHtml.font(r.cs) + "',";
    return s.length > 0 ? s + 'sans-serif' : '';
  }

  private static font(name: string): string {
    return name.replace(/["']/g, '');
  }

  /** 内部链接交给 op() 回调 ArkTS 换页；外部链接由 Web 组件的新窗口回调处理。 */
  private static linkAttr(target: string, opt: TextOpt): string {
    const external = target.indexOf('://') >= 0 || target.indexOf('mailto:') === 0;
    if (external) {
      // App 里没有多窗口，外部链接由 tailScript 拦下后回调 pptxBridge.open；
      // 离线预览没有代理，链接保持原生行为。
      return 'class="lnk" href="' + PptxToHtml.esc(target) + '" target="_blank" rel="noopener" data-ext="' +
        PptxToHtml.esc(target) + '"';
    }
    const idx = opt.linkOf(target);
    if (idx < 0) return '';
    return 'class="lnk" onclick="op(\'go\',' + idx + ');return false"';
  }

  private static linkIndex(doc: PptxDoc): (part: string) => number {
    return (part: string): number => {
      for (let i = 0; i < doc.slides.length; i++) {
        if (doc.slides[i].part === part) return i;
      }
      return -1;
    };
  }

  // ---------- 表格 ----------

  private static table(t: PpTable, opt: TextOpt): string {
    const sb = new StringBuilder();
    let cols = t.colW.length;
    for (let i = 0; i < t.rows.length; i++) {
      if (t.rows[i].cells.length > cols) cols = t.rows[i].cells.length;
    }
    if (cols <= 0) return '';
    sb.append('<table class="tbl"><colgroup>');
    for (let c = 0; c < cols; c++) {
      const w = c < t.colW.length ? PpUtil.emuToPx(t.colW[c]) : PpUtil.emuToPx(1000000);
      sb.append('<col style="width:' + PptxToHtml.n(w) + 'px">');
    }
    sb.append('</colgroup><tbody>');
    for (let r = 0; r < t.rows.length; r++) {
      const row = t.rows[r];
      sb.append('<tr' + (row.hEmu > 0 ? ' style="height:' + PptxToHtml.n(PpUtil.emuToPx(row.hEmu)) + 'px"' : '') + '>');
      for (let c = 0; c < row.cells.length; c++) {
        const cell = row.cells[c];
        if (cell.merged) continue;
        let st = '';
        st += PptxToHtml.fillCss(cell.fill, null);
        st += PptxToHtml.borderCss(cell);
        if (cell.anchor === 'ctr') st += 'vertical-align:middle;';
        else if (cell.anchor === 'b') st += 'vertical-align:bottom;';
        st += PptxToHtml.cellPad(cell);
        sb.append('<td style="' + st + '"' +
          (cell.hSpan > 1 ? ' colspan="' + cell.hSpan + '"' : '') +
          (cell.vSpan > 1 ? ' rowspan="' + cell.vSpan + '"' : '') + '>');
        if (cell.text !== null) sb.append(PptxToHtml.text(cell.text, PptxToHtml.cellOpt(opt)));
        sb.append('</td>');
      }
      sb.append('</tr>');
    }
    sb.append('</tbody></table>');
    return sb.finish('');
  }

  private static cellOpt(opt: TextOpt): TextOpt {
    return { pageNo: opt.pageNo, linkOf: opt.linkOf, inCell: true };
  }

  /** 单元格边距：写过的按 EMU 换算，缺省用 PowerPoint 的 0.1in/0.05in。 */
  private static cellPad(cell: PpTableCell): string {
    const v = (x: number, def: number): number => PpUtil.emuToPx(x >= 0 ? x : def);
    return 'padding:' + PptxToHtml.n(v(cell.marT, 45720)) + 'px ' +
      PptxToHtml.n(v(cell.marR, 91440)) + 'px ' + PptxToHtml.n(v(cell.marB, 45720)) + 'px ' +
      PptxToHtml.n(v(cell.marL, 91440)) + 'px;';
  }

  /** 单元格四边分别取 lnL/lnR/lnT/lnB，缺省退回整体 ln。 */
  private static borderCss(cell: PpTableCell): string {
    const l = PptxToHtml.side(cell.lnL, cell.line);
    const r = PptxToHtml.side(cell.lnR, cell.line);
    const t = PptxToHtml.side(cell.lnT, cell.line);
    const b = PptxToHtml.side(cell.lnB, cell.line);
    let s = '';
    if (l.length > 0) s += 'border-left:' + l + ';';
    if (r.length > 0) s += 'border-right:' + r + ';';
    if (t.length > 0) s += 'border-top:' + t + ';';
    if (b.length > 0) s += 'border-bottom:' + b + ';';
    return s;
  }

  private static side(one: PpLine, fallback: PpLine): string {
    const use = one.kind !== PpFillKind.UNSET ? one : fallback;
    if (use.kind === PpFillKind.NONE || use.kind === PpFillKind.UNSET) return '';
    const width = use.wPt > 0 ? use.wPt * 4 / 3 : 1;
    const color = Theme.css(use.hex, use.alpha);
    if (color.length === 0) return '';
    const dash = use.dash.length > 0 && use.dash !== 'solid' ? 'dashed' : 'solid';
    return PptxToHtml.n(Math.max(0.5, width)) + 'px ' + dash + ' ' + color;
  }

  // ---------- 页面骨架 ----------

  private static topBar(doc: PptxDoc, active: number): string {
    const sb = new StringBuilder();
    sb.append('<div class="top"><div class="ttl">' + PptxToHtml.esc(doc.title.length > 0 ? doc.title : '演示文稿') +
      '</div><div class="meta">');
    if (doc.creator.length > 0) sb.append('<span class="tag">' + PptxToHtml.esc(doc.creator) + '</span>');
    for (let i = 0; i < doc.stats.length; i++) {
      sb.append('<span class="tag">' + PptxToHtml.esc(doc.stats[i]) + '</span>');
    }
    for (let i = 0; i < doc.warnings.length; i++) {
      sb.append('<span class="tag warn">' + PptxToHtml.esc(doc.warnings[i]) + '</span>');
    }
    if (active >= 0) sb.append('<span class="tag cur">' + (active + 1) + '/' + doc.slides.length + '</span>');
    sb.append('</div></div>');
    return sb.finish('');
  }

  private static pager(doc: PptxDoc, n: number): string {
    const pages = doc.slides.length;
    const btn = (label: string, target: number, enabled: boolean): string => {
      if (!enabled) return '<button class="pg off">' + label + '</button>';
      return '<button class="pg" onclick="op(\'go\',' + target + ')">' + label + '</button>';
    };
    const slide = doc.slides[n];
    let html = '<div class="bar">' + btn('首页', 0, n > 0) + btn('上一页', n - 1, n > 0) +
      '<span class="info">' + (n + 1) + '/' + pages + ' 页 · ' +
      PptxToHtml.esc(slide.title.length > 0 ? slide.title : '（无标题）') + '（双指可放大）</span>' +
      btn('下一页', n + 1, n + 1 < pages) + btn('末页', pages - 1, n + 1 < pages) +
      '<input class="gin" id="gp" type="number" min="1" max="' + pages + '" value="' + (n + 1) +
      '"><button class="pg" onclick="op(\'go\',(document.getElementById(\'gp\').value-1))">跳转</button>';
    html += '<button class="pg" onclick="tp(\'toc\')">目录</button>';
    if (slide.notes.length > 0) html += '<button class="pg" onclick="tp(\'nts\')">备注</button>';
    return html + '</div>';
  }

  private static tocPanel(doc: PptxDoc, active: number): string {
    let html = '<div class="panel" id="toc" style="display:none"><div class="ph2">目录</div><div class="plist">';
    for (let i = 0; i < doc.slides.length; i++) {
      html += '<button class="pl' + (i === active ? ' on' : '') + '" onclick="op(\'go\',' + i + ')">' +
        '<span>' + (i + 1) + '</span>' + PptxToHtml.esc(doc.slides[i].title.length > 0
          ? doc.slides[i].title : '（无标题）') + '</button>';
    }
    return html + '</div></div>';
  }

  private static notesPanel(slide: PpSlide): string {
    if (slide.notes.length === 0) return '';
    return '<div class="panel" id="nts" style="display:none"><div class="ph2">备注</div><div class="ptxt">' +
      PptxToHtml.esc(slide.notes).split('\n').join('<br>') + '</div></div>';
  }

  private static head(doc: PptxDoc, w: number, paged: boolean): string {
    const sb = new StringBuilder();
    sb.append('<!DOCTYPE html><html><head><meta charset="utf-8">');
    // 不能写 user-scalable=no：那会把 ArkWeb 的双指缩放整个关掉，
    // 而 fit() 按屏宽缩放后（1280px 画布 ≈ 0.28 倍）小字本来就偏小，必须留着放大这条路。
    sb.append('<meta name="viewport" content="width=device-width,initial-scale=1">');
    sb.append('<title>' + PptxToHtml.esc(doc.title) + '</title><style>');
    sb.append(PptxToHtml.baseCss(w, paged));
    sb.append('</style></head><body>');
    return sb.finish('');
  }

  private static tailScript(w: number, h: number, paged: boolean): string {
    const sb = new StringBuilder();
    if (paged) {
      sb.append('<script>function op(o,n){try{var b=window.' + BRIDGE +
        ';if(b&&b[o])b[o](Math.floor(n));}catch(e){}}');
      sb.append('function tp(id){var e=document.getElementById(id);if(!e)return;' +
        'e.style.display=e.style.display==="none"?"block":"none";}');
      sb.append('document.addEventListener("click",function(ev){var b=window.' + BRIDGE +
        ';if(!b||!b.open)return;var a=ev.target;while(a&&a.tagName!=="A")a=a.parentNode;' +
        'var u=a?a.getAttribute("data-ext"):null;if(u){try{b.open(u);}catch(e){}ev.preventDefault();}},true);');
      sb.append('</script>');
    } else {
      sb.append('<script>function op(o,n){}</script>');
    }
    // 画布按屏宽等比缩放，并把缩放后的高度回写给容器，避免出现空白或裁切。
    // fit() 的括号由下面统一闭合：分页分支以前少一个 }，整段脚本报语法错误，
    // 缩放从来没执行过，1280px 画布就被 .stage 的 overflow:hidden 裁掉了。
    const body = paged
      ? 'var st=document.getElementById("stage"),sl=document.getElementById("slide");' +
        'if(!st||!sl)return;var k=Math.min(2,(st.clientWidth-4)/CW);' +
        'sl.style.transform="scale("+k+")";st.style.height=Math.round(CH*k)+"px";'
      : 'var fs=document.getElementsByClassName("frame");for(var i=0;i<fs.length;i++){' +
        'var k=Math.min(2,(document.body.clientWidth-24)/CW);fs[i].style.transform="scale("+k+")";' +
        'fs[i].parentNode.style.height=Math.round(CH*k)+"px";fs[i].parentNode.style.width=' +
        'Math.round(CW*k)+"px";}';
    sb.append('<script>var CW=' + PptxToHtml.n(w) + ',CH=' + PptxToHtml.n(h) +
      ';function fit(){' + body + '}window.addEventListener("resize",fit);fit();</script>');
    return sb.finish('');
  }

  private static baseCss(w: number, paged: boolean): string {
    return 'html,body{margin:0;padding:0;background:#2b2f36;color:#222;' +
      'font-family:-apple-system,"PingFang SC","Microsoft YaHei",sans-serif;font-size:13px}' +
      '.top{padding:8px 12px 6px;color:#e9ecef}' +
      '.ttl{font-size:14px;font-weight:600;margin-bottom:4px}' +
      '.meta{font-size:11px;color:#aeb4bd}' +
      '.tag{display:inline-block;margin:0 6px 4px 0;padding:1px 6px;border-radius:8px;background:#3c424b;color:#cfd4da}' +
      '.tag.warn{background:#5a3a3a;color:#f0c9c9}.tag.cur{background:#1a73e8;color:#fff}' +
      (paged ? '.stage{width:100%;box-sizing:border-box;overflow:hidden;background:#20242a;padding:2px}' : '') +
      '.slide{position:relative;overflow:hidden;background:#fff;transform-origin:top left;' +
      'font-family:"Microsoft YaHei","PingFang SC","Noto Sans CJK SC",sans-serif;color:#262626}' +
      (paged ? '.card{margin:0}' : '.card{margin:14px auto;background:#fff;padding:0 0 10px;width:' +
        Math.round(w) + 'px;max-width:100%}' +
        '.frame{position:relative;transform-origin:top left}' +
        '.cap{padding:6px 10px;font-size:13px;font-weight:600;color:#333;background:#f1f3f4}' +
        '.note{margin:8px 10px;padding:8px;background:#fbf8e8;border:1px solid #e6dfb8;font-size:12px;' +
        'color:#5b5324;line-height:1.6}.note b{display:block;margin-bottom:4px}') +
      '.sh{position:absolute;box-sizing:border-box;background-clip:padding-box;overflow:hidden}' +
      '.sh.pic{overflow:hidden}' +
      '.tx{position:absolute;left:0;top:0;right:0;bottom:0;display:flex;flex-direction:column;' +
      'box-sizing:border-box;overflow:hidden;justify-content:flex-start}' +
      '.tx.tc{position:static;left:auto;top:auto;right:auto;bottom:auto;height:auto;overflow:visible}' +
      '.p{position:relative;min-height:1em;line-height:1.2;word-break:break-word}' +
      '.pb{display:inline}.bu{display:inline-block}' +
      '.lnk{color:#1a73e8;text-decoration:underline;cursor:pointer}' +
      '.tbl{border-collapse:collapse;table-layout:fixed;width:100%;font-size:11px;background:transparent}' +
      '.tbl td{border:0;padding:2px 4px;box-sizing:border-box;vertical-align:top;overflow:hidden}' +
      '.obj{position:absolute;left:0;top:0;right:0;bottom:0;overflow:hidden}' +
      '.objtag{display:inline-block;margin:4px;padding:2px 6px;border-radius:3px;background:#eceff1;' +
      'color:#607d8b;font-size:11px;border:1px dashed #b0bec5}' +
      '.bar{display:flex;flex-wrap:wrap;align-items:center;gap:6px;padding:9px 10px;background:#20242a;' +
      'color:#cfd4da;font-size:12px}' +
      '.info{flex:1 1 100%;color:#aeb4bd;font-size:12px}' +
      '.pg{border:1px solid #4a515b;background:#2f353d;color:#dfe3e8;border-radius:4px;padding:5px 10px;font-size:12px}' +
      '.pg.off{color:#6b7078;background:#282d34;border-color:#343a42}' +
      '.gin{width:52px;padding:4px 6px;border:1px solid #4a515b;border-radius:4px;background:#2f353d;color:#e9ecef}' +
      '.panel{margin:0 10px 10px;background:#20242a;border:1px solid #3a4048;border-radius:6px;padding:8px}' +
      '.ph2{color:#9aa4b0;font-size:11px;margin-bottom:6px}' +
      '.plist{display:flex;flex-wrap:wrap;gap:4px;max-height:280px;overflow:auto}' +
      '.pl{display:flex;gap:6px;align-items:center;border:1px solid #454c56;background:#2b3138;color:#c8ced6;' +
      'border-radius:4px;padding:4px 8px;font-size:12px;max-width:320px;text-align:left}' +
      '.pl.on{background:#1a73e8;border-color:#1a73e8;color:#fff}' +
      '.pl span{color:#8ab4f8;font-variant-numeric:tabular-nums}' +
      '.pl.on span{color:#dbe9ff}' +
      '.ptxt{color:#c8ced6;font-size:12px;line-height:1.7}';
  }

  private static n(v: number): string {
    return String(Math.round(v * 100) / 100);
  }

  private static esc(s: string): string {
    return XmlLite.escapeHtml(s);
  }
}

/** 拼接缓冲，避免整页形状逐个字符串相加。 */
class StringBuilder {
  private parts: string[] = [];

  append(s: string): void {
    this.parts.push(s);
  }

  toString(): string {
    return this.parts.join('');
  }

  /** 结束文档；body 闭合由外层脚本补上。 */
  finish(extra: string): string {
    return this.parts.join('') + extra;
  }
}
