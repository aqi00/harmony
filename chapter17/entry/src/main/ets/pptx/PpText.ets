import { XmlLite } from './XmlLite';
import { Theme } from './Theme';
import { PpPara, PpRun, PpTextBody, PpUtil, PpBulletKind } from './PpTypes';

/**
 * 一层文本属性。
 *
 * lvlNpPr / a:pPr / a:defRPr / a:rPr 结构高度相似，全部归一化成这个结构，
 * 之后只需按「具体 → 通用」顺序做缺口填充式合并，不必为每种来源写分支。
 * 哨兵值：marL=-1、indent=UNSET_INDENT、三态布尔=-1、字符串=''、数值=0，都表示本层未指定。
 */
export interface TextLayer {
  marL: number;
  indent: number;
  algn: string;
  defTabSz: number;
  lnSpcPct: number;
  lnSpcPts: number;
  spcBefPct: number;
  spcBefPts: number;
  spcAftPct: number;
  spcAftPts: number;
  buKind: string;
  buChar: string;
  buFont: string;
  buSzPct: number;
  buColorXml: string;
  buAutoNum: string;
  szPt: number;
  b: number;
  i: number;
  u: string;
  strike: string;
  baseline: number;
  caps: boolean;
  spcPt: number;
  colorXml: string;
  latin: string;
  ea: string;
  cs: string;
  highlight: string;
  linkId: string;
}

/** 一套按层级排列的样式（lvl1~lvl9）。缺档时由其上方最近的已定义档位顶上。 */
export class LstStyle {
  levels: (TextLayer | null)[] = [];

  static empty(): LstStyle {
    const s = new LstStyle();
    for (let i = 0; i < 9; i++) s.levels.push(null);
    return s;
  }

  at(lvl: number): TextLayer | null {
    let n = lvl;
    if (n < 0) n = 0;
    if (n > 8) n = 8;
    for (let i = n; i >= 0; i--) {
      const hit = this.levels[i];
      if (hit !== null) return hit;
    }
    return null;
  }
}

/** 段落原文（样式尚未解析）。 */
export interface RawPara {
  pPrAttrs: string;
  pPrBody: string;
  items: RawItem[];
  endAttrs: string;
  endBody: string;
  hasEnd: boolean;
}

export interface RawItem {
  text: string;
  rPrAttrs: string;
  rPrBody: string;
  br: boolean;
  field: string;
}

/**
 * 文本解析与样式继承（ECMA-376 Part 1 的 txBody / lstStyle 部分）。
 *
 * 一条文本属性的最终取值来自这条链，越靠前优先级越高：
 * run 的 a:rPr → 段落 a:pPr → 幻灯片占位符 lstStyle → 版式占位符 lstStyle
 * → 母版占位符 lstStyle → 母版 txStyles(title/body/other) → presentation 的 defaultTextStyle。
 */
export class PpText {

  /** indent 可为负（悬挂缩进），单独用一个越界哨兵表示未指定。 */
  static readonly UNSET_INDENT: number = -2147483000;

  static blankLayer(): TextLayer {
    return {
      marL: -1, indent: PpText.UNSET_INDENT, algn: '', defTabSz: 0,
      lnSpcPct: 0, lnSpcPts: 0, spcBefPct: 0, spcBefPts: 0, spcAftPct: 0, spcAftPts: 0,
      buKind: PpBulletKind.UNSET, buChar: '', buFont: '', buSzPct: 0, buColorXml: '', buAutoNum: '',
      szPt: 0, b: -1, i: -1, u: '', strike: '', baseline: 0, caps: false, spcPt: 0,
      colorXml: '', latin: '', ea: '', cs: '', highlight: '', linkId: ''
    };
  }

  /** dst 缺什么就从 src 补什么；src 传更通用的一层。 */
  static merge(dst: TextLayer, src: TextLayer | null): void {
    if (src === null) return;
    if (dst.marL < 0) dst.marL = src.marL;
    if (dst.indent === PpText.UNSET_INDENT) dst.indent = src.indent;
    if (dst.algn.length === 0) dst.algn = src.algn;
    if (dst.defTabSz === 0) dst.defTabSz = src.defTabSz;
    if (dst.lnSpcPct === 0) dst.lnSpcPct = src.lnSpcPct;
    if (dst.lnSpcPts === 0) dst.lnSpcPts = src.lnSpcPts;
    if (dst.spcBefPct === 0) dst.spcBefPct = src.spcBefPct;
    if (dst.spcBefPts === 0) dst.spcBefPts = src.spcBefPts;
    if (dst.spcAftPct === 0) dst.spcAftPct = src.spcAftPct;
    if (dst.spcAftPts === 0) dst.spcAftPts = src.spcAftPts;
    if (dst.buKind === PpBulletKind.UNSET) dst.buKind = src.buKind;
    if (dst.buChar.length === 0) dst.buChar = src.buChar;
    if (dst.buFont.length === 0) dst.buFont = src.buFont;
    if (dst.buSzPct === 0) dst.buSzPct = src.buSzPct;
    if (dst.buColorXml.length === 0) dst.buColorXml = src.buColorXml;
    if (dst.buAutoNum.length === 0) dst.buAutoNum = src.buAutoNum;
    if (dst.szPt === 0) dst.szPt = src.szPt;
    if (dst.b < 0) dst.b = src.b;
    if (dst.i < 0) dst.i = src.i;
    if (dst.u.length === 0) dst.u = src.u;
    if (dst.strike.length === 0) dst.strike = src.strike;
    if (dst.baseline === 0) dst.baseline = src.baseline;
    if (dst.caps === false && src.caps) dst.caps = true;
    if (dst.spcPt === 0) dst.spcPt = src.spcPt;
    if (dst.colorXml.length === 0) dst.colorXml = src.colorXml;
    if (dst.latin.length === 0) dst.latin = src.latin;
    if (dst.ea.length === 0) dst.ea = src.ea;
    if (dst.cs.length === 0) dst.cs = src.cs;
    if (dst.highlight.length === 0) dst.highlight = src.highlight;
    if (dst.linkId.length === 0) dst.linkId = src.linkId;
  }

  /** 把多层样式按「具体 → 通用」合并成一套 9 级样式。 */
  static collapse(sources: LstStyle[]): LstStyle {
    const out = LstStyle.empty();
    for (let lvl = 0; lvl < 9; lvl++) {
      const acc = PpText.blankLayer();
      let touched = false;
      for (let s = 0; s < sources.length; s++) {
        if (sources[s].levels.length <= lvl) continue;
        // 精确取第 lvl 档，不能用 at() 的向下兜底，否则通用层的 lvl1 会抢在具体层的 lvl2 之前生效
        const one = sources[s].levels[lvl];
        if (one === null) continue;
        PpText.merge(acc, one);
        touched = true;
      }
      out.levels[lvl] = touched ? acc : null;
    }
    for (let lvl = 1; lvl < 9; lvl++) {
      if (out.levels[lvl] === null) out.levels[lvl] = out.levels[lvl - 1];
    }
    return out;
  }

  /** 读取 <a:lstStyle> / <p:titleStyle> / <p:defaultTextStyle> 里的 lvl1pPr~lvl9pPr。 */
  static parseLstStyle(containerBody: string): LstStyle {
    const s = LstStyle.empty();
    if (containerBody.length === 0) return s;
    const kids = Theme.children(containerBody);
    for (let i = 0; i < kids.length; i++) {
      const name = kids[i].name;
      if (name.length !== 7 || name.substring(0, 3) !== 'lvl' || name.substring(4) !== 'pPr') continue;
      const n = parseInt(name.charAt(3), 10);
      if (Number.isNaN(n) || n < 1 || n > 9) continue;
      s.levels[n - 1] = PpText.parseProps(kids[i].attrs, kids[i].body);
    }
    return s;
  }

  /**
   * 解析一处属性。
   * lvlNpPr / a:pPr 的字符属性藏在 <a:defRPr> 子元素里；a:rPr / a:endParaRPr 自己就是字符属性。
   * 两种形态在这里归一，段落级和字符级都要扫，不能因为 body 为空就跳过字符属性
   * （<a:rPr sz="2400" b="1"/> 这种自闭合写法很常见）。
   */
  static parseProps(attrs: string, body: string): TextLayer {
    const t = PpText.blankLayer();
    t.marL = PpText.attrNum(attrs, 'marL', -1);
    t.indent = PpText.attrNum(attrs, 'indent', PpText.UNSET_INDENT);
    t.algn = XmlLite.attr(attrs, 'algn');
    t.defTabSz = PpUtil.int(XmlLite.attr(attrs, 'defTabSz'));

    if (body.length > 0) {
      const lnSpc = XmlLite.findAll(body, 'lnSpc');
      if (lnSpc.length > 0) {
        t.lnSpcPct = PpText.innerNum(lnSpc[0].body, 'spcPct', true);
        t.lnSpcPts = PpText.innerNum(lnSpc[0].body, 'spcPts', false);
      }
      const spcBef = XmlLite.findAll(body, 'spcBef');
      if (spcBef.length > 0) {
        t.spcBefPct = PpText.innerNum(spcBef[0].body, 'spcPct', true);
        t.spcBefPts = PpText.innerNum(spcBef[0].body, 'spcPts', false);
      }
      const spcAft = XmlLite.findAll(body, 'spcAft');
      if (spcAft.length > 0) {
        t.spcAftPct = PpText.innerNum(spcAft[0].body, 'spcPct', true);
        t.spcAftPts = PpText.innerNum(spcAft[0].body, 'spcPts', false);
      }
      if (body.indexOf('<a:buNone') >= 0 || body.indexOf('<buNone') >= 0) t.buKind = PpBulletKind.NONE;
      const buChar = XmlLite.findAll(body, 'buChar');
      if (buChar.length > 0) {
        t.buKind = PpBulletKind.CHAR;
        t.buChar = XmlLite.decode(XmlLite.attr(buChar[0].attrs, 'char'));
      }
      const buAuto = XmlLite.findAll(body, 'buAutoNum');
      if (buAuto.length > 0) {
        t.buKind = PpBulletKind.AUTO_NUM;
        t.buAutoNum = XmlLite.attr(buAuto[0].attrs, 'type');
      }
      const buClr = XmlLite.findAll(body, 'buClr');
      if (buClr.length > 0) t.buColorXml = buClr[0].body;
      const buFont = XmlLite.findAll(body, 'buFont');
      if (buFont.length > 0) t.buFont = XmlLite.attr(buFont[0].attrs, 'typeface');
      const buSz = XmlLite.findAll(body, 'buSzPct');
      if (buSz.length > 0) t.buSzPct = Theme.pct(XmlLite.attr(buSz[0].attrs, 'val'));
      const buSzPts = XmlLite.findAll(body, 'buSzPts');
      if (t.buSzPct === 0 && buSzPts.length > 0) t.buSzPct = PpUtil.int(XmlLite.attr(buSzPts[0].attrs, 'val')) / 1000;
    }

    const def = body.length > 0 ? XmlLite.findAll(body, 'defRPr') : [];
    if (def.length > 0) {
      PpText.merge(t, PpText.charProps(def[0].attrs, def[0].body));
    } else {
      PpText.merge(t, PpText.charProps(attrs, body));
    }
    return t;
  }

  /** rPr / defRPr / endParaRPr 共用的字符级属性。 */
  static charProps(attrs: string, body: string): TextLayer {
    const t = PpText.blankLayer();
    const sz = PpUtil.int(XmlLite.attr(attrs, 'sz'));
    if (sz > 0) t.szPt = sz / 100;
    t.b = PpUtil.tri(attrs, 'b');
    t.i = PpUtil.tri(attrs, 'i');
    if (XmlLite.hasAttr(attrs, 'u')) t.u = XmlLite.attr(attrs, 'u');
    if (XmlLite.hasAttr(attrs, 'strike')) t.strike = XmlLite.attr(attrs, 'strike');
    t.baseline = PpUtil.int(XmlLite.attr(attrs, 'baseline')) / 1000;
    t.caps = PpUtil.bool(attrs, 'caps', false);
    t.spcPt = PpUtil.int(XmlLite.attr(attrs, 'spc')) / 100;
    if (body.length === 0) return t;

    const latin = XmlLite.findAll(body, 'latin');
    if (latin.length > 0) t.latin = XmlLite.attr(latin[0].attrs, 'typeface');
    const ea = XmlLite.findAll(body, 'ea');
    if (ea.length > 0) t.ea = XmlLite.attr(ea[0].attrs, 'typeface');
    const cs = XmlLite.findAll(body, 'cs');
    if (cs.length > 0) t.cs = XmlLite.attr(cs[0].attrs, 'typeface');
    const hl = XmlLite.findAll(body, 'highlight');
    if (hl.length > 0) t.highlight = XmlLite.attr(hl[0].attrs, 'val').toUpperCase();
    const link = XmlLite.findAll(body, 'hlinkClick');
    if (link.length > 0) t.linkId = XmlLite.attr(link[0].attrs, 'r:id');

    // 颜色只认直接子元素：<a:ln>（描边）里也有 solidFill，全局查找会把它误当字色
    const kids = Theme.children(body);
    for (let i = 0; i < kids.length; i++) {
      const n = kids[i].name;
      if (n === 'solidFill') {
        t.colorXml = kids[i].body;
        break;
      }
      if (n === 'noFill') {
        t.colorXml = 'NOFILL';
        break;
      }
      if (n === 'schemeClr' || n === 'srgbClr' || n === 'sysClr') {
        // 少数生成器把颜色直接写在 rPr 下
        t.colorXml = kids[i].body;
        break;
      }
    }
    return t;
  }

  /** 取 <a:p> 列表的原文。 */
  static rawParagraphs(txBodyInner: string): RawPara[] {
    const out: RawPara[] = [];
    const frags = XmlLite.findAll(txBodyInner, 'p');
    for (let i = 0; i < frags.length; i++) {
      const body = frags[i].body;
      const pPr = XmlLite.findAll(body, 'pPr');
      const raw: RawPara = {
        pPrAttrs: pPr.length > 0 ? pPr[0].attrs : '',
        pPrBody: pPr.length > 0 ? pPr[0].body : '',
        items: [], endAttrs: '', endBody: '', hasEnd: false
      };
      const kids = Theme.children(body);
      for (let k = 0; k < kids.length; k++) {
        const kid = kids[k];
        if (kid.name !== 'r' && kid.name !== 'br' && kid.name !== 'fld') continue;
        const rPr = XmlLite.findAll(kid.body, 'rPr');
        raw.items.push({
          text: kid.name === 'br' ? '' : PpText.textOf(kid.body),
          rPrAttrs: rPr.length > 0 ? rPr[0].attrs : '',
          rPrBody: rPr.length > 0 ? rPr[0].body : '',
          br: kid.name === 'br',
          field: kid.name === 'fld' ? XmlLite.attr(kid.attrs, 'type') : ''
        });
        if (kid.name === 'fld' || kid.name === 'r') {
          const end = XmlLite.findAll(kid.body, 'endParaRPr');
          if (end.length > 0) {
            raw.hasEnd = true;
            raw.endAttrs = end[0].attrs;
            raw.endBody = end[0].body;
          }
        }
      }
      const endPr = XmlLite.findAll(body, 'endParaRPr');
      if (endPr.length > 0) {
        raw.hasEnd = true;
        raw.endAttrs = endPr[0].attrs;
        raw.endBody = endPr[0].body;
      }
      out.push(raw);
    }
    return out;
  }

  /** 一段内容里所有 <a:t> 串起来的纯文本。 */
  static textOf(body: string): string {
    const ts = XmlLite.findAll(body, 't');
    let s = '';
    for (let i = 0; i < ts.length; i++) s += XmlLite.decode(ts[i].body);
    return s;
  }

  /** 段落纯文本。 */
  static paraText(raw: RawPara): string {
    let s = '';
    for (let i = 0; i < raw.items.length; i++) s += raw.items[i].text;
    return s;
  }

  /**
   * 组装文本框。
   * lst 是继承链合并后的样式；fontScale 来自 bodyPr 的 normAutofit 或上层已知的缩放。
   */
  static build(txBodyInner: string, lst: LstStyle, theme: Theme,
    rels: Map<string, string>, fontScale: number): PpTextBody {
    const body: PpTextBody = {
      anchor: 't', vert: '', lIns: -1, tIns: -1, rIns: -1, bIns: -1, wrap: 'square',
      fontScale: fontScale, lnSpcReduction: 0, paras: []
    };
    const bp = XmlLite.findAll(txBodyInner, 'bodyPr');
    if (bp.length > 0) {
      const a = bp[0].attrs;
      const anchor = XmlLite.attr(a, 'anchor');
      if (anchor.length > 0) body.anchor = anchor;
      body.vert = XmlLite.attr(a, 'vert');
      body.lIns = PpText.attrNum(a, 'lIns', -1);
      body.tIns = PpText.attrNum(a, 'tIns', -1);
      body.rIns = PpText.attrNum(a, 'rIns', -1);
      body.bIns = PpText.attrNum(a, 'bIns', -1);
      const wrap = XmlLite.attr(a, 'wrap');
      if (wrap.length > 0) body.wrap = wrap;
      const autofit = XmlLite.findAll(bp[0].body, 'normAutofit');
      if (autofit.length > 0) {
        const fs = PpUtil.int(XmlLite.attr(autofit[0].attrs, 'fontScale'));
        if (fs > 0) body.fontScale = fs / 100000;
        body.lnSpcReduction = PpUtil.int(XmlLite.attr(autofit[0].attrs, 'lnSpcReduction')) / 1000;
      }
    }

    const raws = PpText.rawParagraphs(txBodyInner);
    for (let i = 0; i < raws.length; i++) {
      const raw = raws[i];
      const lvlRaw = PpUtil.int(XmlLite.attr(raw.pPrAttrs, 'lvl'));
      const lvl = lvlRaw < 0 ? 0 : (lvlRaw > 8 ? 8 : lvlRaw);
      const eff = PpText.parseProps(raw.pPrAttrs, raw.pPrBody);
      PpText.merge(eff, lst.at(lvl));

      const para: PpPara = PpUtil.emptyPara();
      para.lvl = lvl;
      para.algn = eff.algn;
      para.marL = eff.marL < 0 ? 0 : eff.marL;
      para.indent = eff.indent === PpText.UNSET_INDENT ? 0 : eff.indent;
      para.defTabSz = eff.defTabSz;
      para.lnSpcPct = eff.lnSpcPct;
      para.lnSpcPts = eff.lnSpcPts;
      para.spcBefPct = eff.spcBefPct;
      para.spcBefPts = eff.spcBefPts;
      para.spcAftPct = eff.spcAftPct;
      para.spcAftPts = eff.spcAftPts;
      para.buKind = eff.buKind === PpBulletKind.UNSET ? PpBulletKind.NONE : eff.buKind;
      para.buChar = eff.buChar;
      para.buFont = eff.buFont;
      para.buSzPct = eff.buSzPct;
      para.buAutoNum = eff.buAutoNum;
      para.buHex = theme.resolve(eff.buColorXml, '').hex;

      for (let k = 0; k < raw.items.length; k++) {
        const it = raw.items[k];
        const runLayer = PpText.parseProps(it.rPrAttrs, it.rPrBody);
        PpText.merge(runLayer, eff);
        para.runs.push(PpText.makeRun(it.text, it.br, it.field, runLayer, theme, rels));
      }
      const endLayer = PpText.parseProps(raw.hasEnd ? raw.endAttrs : '', raw.hasEnd ? raw.endBody : '');
      PpText.merge(endLayer, eff);
      para.endRun = PpText.makeRun('', false, '', endLayer, theme, rels);
      body.paras.push(para);
    }
    return body;
  }

  private static makeRun(text: string, br: boolean, field: string, layer: TextLayer,
    theme: Theme, rels: Map<string, string>): PpRun {
    const r = PpUtil.emptyRun();
    r.text = text;
    r.br = br;
    r.field = field;
    r.szPt = layer.szPt;
    r.b = layer.b;
    r.i = layer.i;
    r.u = layer.u;
    r.strike = layer.strike;
    r.baseline = layer.baseline;
    r.caps = layer.caps;
    r.spacing = layer.spcPt;
    r.latin = theme.fontName(layer.latin);
    r.ea = theme.fontName(layer.ea);
    r.cs = theme.fontName(layer.cs);
    r.highlight = layer.highlight;
    if (layer.colorXml !== 'NOFILL') {
      const c = theme.resolve(layer.colorXml, '');
      r.hex = c.hex;
      r.alpha = c.alpha;
    }
    if (layer.linkId.length > 0) {
      const hit = rels.get(layer.linkId);
      if (hit !== undefined) r.link = hit;
    }
    return r;
  }

  /** lnSpc/spcBef/spcAft 里的 spcPct（0~100）或 spcPts（pt）。 */
  static innerNum(body: string, name: string, percent: boolean): number {
    const frags = XmlLite.findAll(body, name);
    if (frags.length === 0) return 0;
    const raw = XmlLite.attr(frags[0].attrs, 'val');
    return percent ? Theme.pct(raw) : PpUtil.int(raw) / 100;
  }

  static attrNum(attrs: string, name: string, def: number): number {
    if (!XmlLite.hasAttr(attrs, name)) return def;
    const n = parseInt(XmlLite.attr(attrs, name), 10);
    return Number.isNaN(n) ? def : n;
  }
}
