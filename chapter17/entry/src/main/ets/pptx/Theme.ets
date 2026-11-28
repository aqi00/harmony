import { XmlLite } from './XmlLite';

/** 颜色解析结果：hex 为 RRGGBB（查不到时空串），alpha 为 0~100 不透明度。 */
export interface ThemeColor {
  hex: string;
  alpha: number;
}

/** 主题样式表里的一个条目（fillStyleLst / lnStyleLst / bgFillStyleLst 的直接子元素）。 */
export interface ThemeStyle {
  name: string;
  attrs: string;
  body: string;
}

interface Hsl {
  h: number;
  s: number;
  l: number;
}

/**
 * 主题（ECMA-376 Part 1，p:theme / a:theme）。
 *
 * themeN.xml 提供三样东西：
 * 1. clrScheme —— dk1/lt1/dk2/lt2/accent1~6/hlink/folHlink 基础色；
 * 2. fontScheme —— 标题字体 majorFont 与正文字体 minorFont，各分 latin/ea/cs；
 * 3. fmtScheme —— fillStyleLst/lnStyleLst/effectStyleLst/bgFillStyleLst，
 *    形状里的 <a:fillRef idx="2"> 按下标取这里的样式，再把样式里的 phClr 换成引用处给定的方案色。
 *
 * 幻灯片写的是 bg1/tx1 这类「语义色」，母版 <p:clrMap> 把它映射到 dk1/lt1 这类「主题色」，
 * 所以取色要先过 clrMap，语义名不能直接当主题名用。
 */
export class Theme {
  /** 主题色名（dk1/lt1/accent1…）→ RRGGBB */
  private base: Map<string, string> = new Map<string, string>();
  /** 语义名（bg1/tx1…）→ 主题色名，来自母版 <p:clrMap> */
  private clrMap: Map<string, string> = new Map<string, string>();
  majorLatin: string = '';
  majorEa: string = '';
  minorLatin: string = '';
  minorEa: string = '';
  fillStyles: ThemeStyle[] = [];
  lineStyles: ThemeStyle[] = [];
  bgStyles: ThemeStyle[] = [];

  /** 没有 theme 部件时的兜底（少数精简生成器会漏掉）。 */
  static blank(): Theme {
    const t = new Theme();
    t.base.set('dk1', '000000');
    t.base.set('lt1', 'FFFFFF');
    t.base.set('dk2', '44546A');
    t.base.set('lt2', 'E7E6E6');
    const accents: string[] = ['4472C4', 'ED7D31', 'A5A5A5', 'FFC000', '5B9BD5', '70AD47'];
    for (let i = 0; i < accents.length; i++) t.base.set('accent' + (i + 1), accents[i]);
    t.base.set('hlink', '0563C1');
    t.base.set('folHlink', '954F72');
    t.majorLatin = 'Calibri Light';
    t.minorLatin = 'Calibri';
    return t;
  }

  static parse(xml: string): Theme {
    const t = Theme.blank();
    const scheme = XmlLite.firstBody(xml, 'clrScheme');
    // clrScheme 子元素按固定顺序出现，但元素名在不同生成器里可能是 dk1/lt1 或 tx1/bg1，
    // 所以既按下标补标准名，也按实际元素名登记。
    const positional: string[] = ['dk1', 'lt1', 'dk2', 'lt2', 'accent1', 'accent2', 'accent3',
      'accent4', 'accent5', 'accent6', 'hlink', 'folHlink'];
    const kids = Theme.children(scheme);
    for (let i = 0; i < kids.length; i++) {
      const c = t.resolve(kids[i].body, '');
      if (c.hex.length === 0) continue;
      if (i < positional.length) t.base.set(positional[i], c.hex);
      t.base.set(kids[i].name, c.hex);
    }

    const fonts = XmlLite.firstBody(xml, 'fontScheme');
    const major = XmlLite.firstBody(fonts, 'majorFont');
    const minor = XmlLite.firstBody(fonts, 'minorFont');
    t.majorLatin = XmlLite.attr(XmlLite.firstAttrs(major, 'latin'), 'typeface');
    t.majorEa = XmlLite.attr(XmlLite.firstAttrs(major, 'ea'), 'typeface');
    t.minorLatin = XmlLite.attr(XmlLite.firstAttrs(minor, 'latin'), 'typeface');
    t.minorEa = XmlLite.attr(XmlLite.firstAttrs(minor, 'ea'), 'typeface');

    const fmt = XmlLite.firstBody(xml, 'fmtScheme');
    t.fillStyles = Theme.children(XmlLite.firstBody(fmt, 'fillStyleLst'));
    t.lineStyles = Theme.children(XmlLite.firstBody(fmt, 'lnStyleLst'));
    t.bgStyles = Theme.children(XmlLite.firstBody(fmt, 'bgFillStyleLst'));
    return t;
  }

  /** 套上母版的 <p:clrMap bg1="lt1" tx1="dk1" …/>。 */
  applyClrMap(attrs: string): void {
    const names: string[] = ['bg1', 'tx1', 'bg2', 'tx2', 'accent1', 'accent2', 'accent3',
      'accent4', 'accent5', 'accent6', 'hlink', 'folHlink'];
    for (let i = 0; i < names.length; i++) {
      const v = XmlLite.attr(attrs, names[i]);
      if (v.length > 0) this.clrMap.set(names[i], v);
    }
  }

  /** 语义名/主题名 → RRGGBB；查不到返回空串。 */
  baseColor(name: string): string {
    if (name.length === 0) return '';
    const mapped = this.clrMap.get(name);
    const key = (mapped !== undefined && mapped.length > 0) ? mapped : name;
    const hit = this.base.get(key);
    if (hit !== undefined) return hit;
    const raw = this.base.get(name);
    return raw === undefined ? '' : raw;
  }

  /**
   * 解析一段「颜色容器」——内部直接放着 srgbClr / sysClr / schemeClr 之一。
   * phClrName 用于 fmtScheme 样式里的 phClr 替换（普通场合传空串）。
   */
  resolve(container: string, phClrName: string): ThemeColor {
    if (container.length === 0) return { hex: '', alpha: 100 };
    const srgb = XmlLite.findAll(container, 'srgbClr');
    if (srgb.length > 0) {
      return { hex: Theme.transform(XmlLite.attr(srgb[0].attrs, 'val').toUpperCase(), srgb[0].body),
        alpha: Theme.alphaOf(srgb[0].body, 100) };
    }
    const sys = XmlLite.findAll(container, 'sysClr');
    if (sys.length > 0) {
      let hex = XmlLite.attr(sys[0].attrs, 'lastClr').toUpperCase();
      if (hex.length !== 6) hex = XmlLite.attr(sys[0].attrs, 'val') === 'window' ? 'FFFFFF' : '000000';
      return { hex: Theme.transform(hex, sys[0].body), alpha: Theme.alphaOf(sys[0].body, 100) };
    }
    const sch = XmlLite.findAll(container, 'schemeClr');
    if (sch.length > 0) {
      let name = XmlLite.attr(sch[0].attrs, 'val');
      if (name === 'phClr' && phClrName.length > 0) name = phClrName;
      const hex = this.baseColor(name);
      return { hex: hex.length === 0 ? '' : Theme.transform(hex, sch[0].body),
        alpha: Theme.alphaOf(sch[0].body, 100) };
    }
    return { hex: '', alpha: 100 };
  }

  /** 字体名解析：+mj-lt / +mn-ea 这类引用换成主题字体。 */
  fontName(ref: string): string {
    if (ref.length === 0) return '';
    if (ref === '+mj-lt') return this.majorLatin;
    if (ref === '+mn-lt') return this.minorLatin;
    if (ref === '+mj-ea') return this.majorEa.length > 0 ? this.majorEa : this.majorLatin;
    if (ref === '+mn-ea') return this.minorEa.length > 0 ? this.minorEa : this.minorLatin;
    if (ref === '+mj-cs') return this.majorLatin;
    if (ref === '+mn-cs') return this.minorLatin;
    return ref;
  }

  // ---------- 颜色变换（ECMA-376 Part 1 §21.2.3 各 *Clr 变换元素） ----------

  /**
   * 依次应用 hue/hueMod/sat/satMod/lumMod/lumOff/tint/shade/inv/grayFrac。
   * 变换元素在 XML 里的书写顺序就是生效顺序，这里按对结果影响最大的几种固定次序处理，
   * 同一类只取第一个（PowerPoint 也只认第一个）。
   */
  static transform(hex: string, transformXml: string): string {
    if (hex.length !== 6 || transformXml.length === 0) return hex;
    const hsl = Theme.toHsl(hex);
    let h = hsl.h;
    let s = hsl.s;
    let l = hsl.l;
    const hue = XmlLite.findAll(transformXml, 'hue');
    if (hue.length > 0) h = Theme.pct(XmlLite.attr(hue[0].attrs, 'val'));
    const hueMod = XmlLite.findAll(transformXml, 'hueMod');
    if (hueMod.length > 0) h = h * Theme.pct(XmlLite.attr(hueMod[0].attrs, 'val')) / 100;
    const sat = XmlLite.findAll(transformXml, 'sat');
    if (sat.length > 0) s = Theme.pct(XmlLite.attr(sat[0].attrs, 'val'));
    const satMod = XmlLite.findAll(transformXml, 'satMod');
    if (satMod.length > 0) s = s * Theme.pct(XmlLite.attr(satMod[0].attrs, 'val')) / 100;
    const lumMod = XmlLite.findAll(transformXml, 'lumMod');
    if (lumMod.length > 0) l = l * Theme.pct(XmlLite.attr(lumMod[0].attrs, 'val')) / 100;
    const lumOff = XmlLite.findAll(transformXml, 'lumOff');
    if (lumOff.length > 0) l = l + Theme.pct(XmlLite.attr(lumOff[0].attrs, 'val'));
    const tint = XmlLite.findAll(transformXml, 'tint');
    if (tint.length > 0) {
      const p = Theme.pct(XmlLite.attr(tint[0].attrs, 'val')) / 100;
      l = l * (1 - p) + 100 * p;
    }
    const shade = XmlLite.findAll(transformXml, 'shade');
    if (shade.length > 0) {
      // 和 tint 相反：val 就是保留的亮度比例，95000 = 「Darker 5%」（白 → F2F2F2）
      l = l * Theme.pct(XmlLite.attr(shade[0].attrs, 'val')) / 100;
    }
    if (transformXml.indexOf('<a:inv') >= 0 || transformXml.indexOf('<inv') >= 0) {
      s = 100 - s;
      l = 100 - l;
    }
    const gray = XmlLite.findAll(transformXml, 'grayFrac');
    if (gray.length > 0) {
      const g = Theme.pct(XmlLite.attr(gray[0].attrs, 'val')) / 100;
      l = l * (1 - g) + 50 * g;
      s = 0;
    }
    return Theme.fromHsl({ h: h, s: s, l: l });
  }

  /** 变换链算出的最终不透明度（0~100）。 */
  static alphaOf(transformXml: string, def: number): number {
    if (transformXml.length === 0) return def;
    let a = def;
    const alpha = XmlLite.findAll(transformXml, 'alpha');
    if (alpha.length > 0) a = Theme.pct(XmlLite.attr(alpha[0].attrs, 'val'));
    const mod = XmlLite.findAll(transformXml, 'alphaMod');
    if (mod.length > 0) a = a * Theme.pct(XmlLite.attr(mod[0].attrs, 'val')) / 100;
    const off = XmlLite.findAll(transformXml, 'alphaOff');
    if (off.length > 0) a = a * (1 - Theme.pct(XmlLite.attr(off[0].attrs, 'val')) / 100);
    return a < 0 ? 0 : (a > 100 ? 100 : a);
  }

  /** OOXML 的百分比用 0~100000 表示，这里换成 0~100。 */
  static pct(val: string): number {
    const n = parseInt(val, 10);
    if (Number.isNaN(n)) return 0;
    return n / 1000;
  }

  static toHsl(hex: string): Hsl {
    const r = parseInt(hex.substring(0, 2), 16) / 255;
    const g = parseInt(hex.substring(2, 4), 16) / 255;
    const b = parseInt(hex.substring(4, 6), 16) / 255;
    const max = Math.max(r, Math.max(g, b));
    const min = Math.min(r, Math.min(g, b));
    const l = (max + min) / 2;
    let h = 0;
    let s = 0;
    if (max !== min) {
      const d = max - min;
      s = l > 0.5 ? d / (2 - max - min) : d / (max + min);
      if (max === r) h = (g - b) / d + (g < b ? 6 : 0);
      else if (max === g) h = (b - r) / d + 2;
      else h = (r - g) / d + 4;
      h /= 6;
    }
    return { h: h * 360, s: s * 100, l: l * 100 };
  }

  static fromHsl(hsl: Hsl): string {
    const h = Theme.wrapDeg(hsl.h) / 360;
    const s = Theme.clamp(hsl.s, 0, 100) / 100;
    const l = Theme.clamp(hsl.l, 0, 100) / 100;
    let r = l;
    let g = l;
    let b = l;
    if (s > 0) {
      const q = l < 0.5 ? l * (1 + s) : l + s - l * s;
      const p = 2 * l - q;
      r = Theme.hue2rgb(p, q, h + 1 / 3);
      g = Theme.hue2rgb(p, q, h);
      b = Theme.hue2rgb(p, q, h - 1 / 3);
    }
    return Theme.byte(r) + Theme.byte(g) + Theme.byte(b);
  }

  private static byte(v: number): string {
    const n = Math.round(Theme.clamp(v, 0, 1) * 255);
    const s = n.toString(16).toUpperCase();
    return s.length < 2 ? '0' + s : s;
  }

  private static hue2rgb(p: number, q: number, t: number): number {
    let x = t;
    if (x < 0) x += 1;
    if (x > 1) x -= 1;
    if (x < 1 / 6) return p + (q - p) * 6 * x;
    if (x < 1 / 2) return q;
    if (x < 2 / 3) return p + (q - p) * (2 / 3 - x) * 6;
    return p;
  }

  private static wrapDeg(h: number): number {
    let x = h % 360;
    if (x < 0) x += 360;
    return x;
  }

  private static clamp(v: number, lo: number, hi: number): number {
    return v < lo ? lo : (v > hi ? hi : v);
  }

  /** 列出容器元素的直接子元素（忽略命名空间前缀），供 clrScheme / *StyleLst 使用。 */
  static children(body: string): ThemeStyle[] {
    const out: ThemeStyle[] = [];
    let i = 0;
    const n = body.length;
    while (i < n) {
      const lt = body.indexOf('<', i);
      if (lt < 0) break;
      const ch = body.charAt(lt + 1);
      if (ch === '/' || ch === '!' || ch === '?') {
        i = lt + 1;
        continue;
      }
      let j = lt + 1;
      let name = '';
      while (j < n) {
        const c = body.charAt(j);
        if (c === ' ' || c === '\t' || c === '\n' || c === '\r' || c === '>' || c === '/') break;
        name += c;
        j++;
      }
      const gt = Theme.tagEnd(body, j);
      if (gt < 0) break;
      const selfClose = body.charAt(gt - 1) === '/';
      const attrs = body.substring(j, selfClose ? gt - 1 : gt).trim();
      let inner = '';
      let next = gt + 1;
      if (!selfClose) {
        const closeEnd = Theme.findCloseEnd(body, name, gt + 1);
        if (closeEnd !== null) {
          inner = body.substring(gt + 1, closeEnd[0]);
          next = closeEnd[1];
        }
      }
      out.push({ name: XmlLite.localName(name), attrs: attrs, body: inner });
      i = next;
    }
    return out;
  }

  private static tagEnd(xml: string, from: number): number {
    let quote = '';
    let i = from;
    const n = xml.length;
    while (i < n) {
      const c = xml.charAt(i);
      if (quote.length > 0) {
        if (c === quote) quote = '';
      } else if (c === '"' || c === "'") {
        quote = c;
      } else if (c === '>') {
        return i;
      }
      i++;
    }
    return -1;
  }

  /** 返回 [结束标签起始位置, 结束标签之后位置]；找不到返回 null。 */
  private static findCloseEnd(xml: string, name: string, from: number): number[] | null {
    const needle = '</' + name;
    let depth = 1;
    let i = from;
    while (i < xml.length) {
      const open = xml.indexOf('<' + name, i);
      const close = xml.indexOf(needle, i);
      if (close < 0) return null;
      const afterClose = xml.charAt(close + needle.length);
      const isClose = afterClose === '>' || afterClose === ' ' || afterClose === '\t' ||
        afterClose === '\n' || afterClose === '\r';
      let openIsReal = false;
      if (open >= 0 && open < close) {
        const afterOpen = xml.charAt(open + name.length + 1);
        openIsReal = afterOpen === ' ' || afterOpen === '>' || afterOpen === '/';
      }
      if (openIsReal && open < close) {
        depth++;
        i = open + 1;
        continue;
      }
      if (!isClose) {
        i = close + 1;
        continue;
      }
      depth--;
      if (depth === 0) {
        const gt = xml.indexOf('>', close);
        return [close, gt < 0 ? xml.length : gt + 1];
      }
      i = close + 1;
    }
    return null;
  }

  /** hex → CSS 颜色；alpha<100 时转成 rgba()。 */
  static css(hex: string, alpha: number): string {
    if (hex.length !== 6) return '';
    if (alpha >= 99.5) return '#' + hex;
    const r = parseInt(hex.substring(0, 2), 16);
    const g = parseInt(hex.substring(2, 4), 16);
    const b = parseInt(hex.substring(4, 6), 16);
    return 'rgba(' + r + ',' + g + ',' + b + ',' + String(Math.round(alpha * 100) / 10000) + ')';
  }
}
