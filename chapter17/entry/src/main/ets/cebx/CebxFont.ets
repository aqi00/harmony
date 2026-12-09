import { CebxDocument } from './CebxDocument';
import { PdfEmbedFont, PdfWriter } from './PdfWriter';

/**
 * CEBX 包内 EFC 字库解析与嵌入选面。
 *
 * EFC = 14 字节 "!EFC" 头 + 连续多个 sfnt 字面（每个字面的表偏移相对各自 base，
 * 下一字面 base = 当前字面所有表的最大末尾）。字面为文档用字的轮廓子集，
 * upem 多为 256；部分字只有位图（cmap 有映射但 glyf 无轮廓），选面时必须两者同时满足。
 */

/** 一个 EFC 内的 sfnt 字面（已切出独立字节）。 */
export class EfcFace {
  data: Uint8Array = new Uint8Array(0);
  psName: string = '';
  fullName: string = '';
  upem: number = 1000;
  ascent: number = 880;
  descent: number = -120;
  bbox: number[] = [0, -200, 1000, 900];
  cmap: Map<number, number> = new Map<number, number>();
  outlines: Set<number> = new Set<number>();

  /** cmap 有映射且 glyf 有轮廓才算可用。 */
  has(code: number): boolean {
    const g: number | undefined = this.cmap.get(code);
    if (g === undefined || g <= 0) {
      return false;
    }
    return this.outlines.has(g);
  }
}

class FontNames {
  ps: string = '';
  full: string = '';
}

/** 选面结果（供调试/报告用）。 */
export class CebxFontPlan {
  body: string = '';
  title: string = '';
  latin: string = '';
  extra: string = '';
  faceCount: number = 0;
  /** 文档 token 字符总数 / 被选中字面（含 STSong 之外）覆盖的字符数 */
  chars: number = 0;
  covered: number = 0;
}

export class CebxFont {
  /** 收集文档中所有 EFC 文件的字节。 */
  static findEfcBytes(doc: CebxDocument): Uint8Array[] {
    const out: Uint8Array[] = [];
    for (let i = 0; i < doc.fileNames.length; i++) {
      const name: string = doc.fileNames[i].toLowerCase();
      if (!name.endsWith('.efc')) {
        continue;
      }
      const data: Uint8Array | undefined = doc.files.get(doc.fileNames[i]);
      if (data !== undefined) {
        out.push(data);
      }
    }
    return out;
  }

  /** 解析一个 EFC 中的全部字面。 */
  static parseFaces(d: Uint8Array): EfcFace[] {
    const out: EfcFace[] = [];
    if (d.length < 14 + 12) {
      return out;
    }
    let pos: number = 14;
    while (pos + 12 <= d.length) {
      const sig: number = CebxFont.u32(d, pos);
      if (sig !== 0x00010000 && sig !== 0x74727565) {
        break;
      }
      const num: number = CebxFont.u16(d, pos + 4);
      if (num < 5 || num > 64 || pos + 12 + num * 16 > d.length) {
        break;
      }
      const tables: Map<string, number[]> = new Map<string, number[]>();
      let end: number = pos + 12 + num * 16;
      let ok: boolean = true;
      for (let i = 0; i < num; i++) {
        const p: number = pos + 12 + i * 16;
        const tag: string = String.fromCharCode(d[p], d[p + 1], d[p + 2], d[p + 3]);
        const off: number = pos + CebxFont.u32(d, p + 8);
        const len: number = CebxFont.u32(d, p + 12);
        if (off + len > d.length) {
          ok = false;
          break;
        }
        tables.set(tag, [off, len]);
        if (off + len > end) {
          end = off + len;
        }
      }
      if (!ok) {
        break;
      }
      const face: EfcFace | null = CebxFont.buildFace(d, pos, end, tables);
      if (face !== null) {
        out.push(face);
      }
      pos = end;
    }
    return out;
  }

  private static buildFace(d: Uint8Array, base: number, end: number,
    tables: Map<string, number[]>): EfcFace | null {
    const head: number[] | undefined = tables.get('head');
    const hhea: number[] | undefined = tables.get('hhea');
    const maxp: number[] | undefined = tables.get('maxp');
    const loca: number[] | undefined = tables.get('loca');
    const glyf: number[] | undefined = tables.get('glyf');
    const cmap: number[] | undefined = tables.get('cmap');
    if (head === undefined || hhea === undefined || maxp === undefined ||
      loca === undefined || glyf === undefined || cmap === undefined) {
      return null;
    }
    if (head[1] < 54 || hhea[1] < 36 || maxp[1] < 6 || cmap[1] < 4) {
      return null;
    }
    const f: EfcFace = new EfcFace();
    f.data = d.slice(base, end);
    f.upem = CebxFont.u16(d, head[0] + 18);
    if (f.upem < 16 || f.upem > 16384) {
      f.upem = 1000;
    }
    f.ascent = CebxFont.i16(d, hhea[0] + 4);
    f.descent = CebxFont.i16(d, hhea[0] + 6);
    f.bbox = [CebxFont.i16(d, head[0] + 36), CebxFont.i16(d, head[0] + 38),
      CebxFont.i16(d, head[0] + 40), CebxFont.i16(d, head[0] + 42)];
    const nameTab: number[] | undefined = tables.get('name');
    if (nameTab !== undefined) {
      const names: FontNames = CebxFont.parseName(d, nameTab[0], nameTab[1]);
      f.psName = names.ps;
      f.fullName = names.full;
    }
    if (f.psName === '') {
      f.psName = 'CebxFace';
    }
    f.cmap = CebxFont.parseCmap(d, cmap[0], cmap[1]);
    f.outlines = CebxFont.parseOutlines(d, head[0], maxp[0], loca[0], glyf[0], glyf[1]);
    return f;
  }

  /** 从 name 表取 PostScript 名（id 6），退回全名（4）/家族名（1）。 */
  private static parseName(d: Uint8Array, off: number, len: number): FontNames {
    const out: FontNames = new FontNames();
    if (len < 6) {
      return out;
    }
    const count: number = CebxFont.u16(d, off + 2);
    const strOff: number = off + CebxFont.u16(d, off + 4);
    let ps: string = '';
    let full: string = '';
    let family: string = '';
    for (let i = 0; i < count; i++) {
      const q: number = off + 6 + i * 12;
      if (q + 12 > off + len) {
        break;
      }
      const pid: number = CebxFont.u16(d, q);
      const nid: number = CebxFont.u16(d, q + 6);
      const slen: number = CebxFont.u16(d, q + 8);
      const so: number = CebxFont.u16(d, q + 10);
      if (nid !== 1 && nid !== 4 && nid !== 6) {
        continue;
      }
      const raw: string = CebxFont.decodeName(d, strOff + so, slen, pid);
      if (raw === '') {
        continue;
      }
      if (nid === 6 && ps === '') {
        ps = raw;
      } else if (nid === 4 && full === '') {
        full = raw;
      } else if (nid === 1 && family === '') {
        family = raw;
      }
    }
    out.ps = CebxFont.sanitize(ps);
    if (out.ps === '') {
      out.ps = CebxFont.sanitize(full);
    }
    if (out.ps === '') {
      out.ps = CebxFont.sanitize(family);
    }
    out.full = CebxFont.sanitize(full !== '' ? full : family);
    return out;
  }

  private static decodeName(d: Uint8Array, off: number, len: number, pid: number): string {
    let s: string = '';
    const twoByte: boolean = pid === 0 || pid === 3;
    for (let b: number = 0; b + (twoByte ? 1 : 0) < len; b += twoByte ? 2 : 1) {
      if (off + b + 1 > d.length) {
        break;
      }
      const c: number = twoByte ? CebxFont.u16(d, off + b) : d[off + b];
      if (c >= 33 && c < 127) {
        s += String.fromCharCode(c);
      }
    }
    return s;
  }

  private static sanitize(s: string): string {
    let out: string = '';
    for (let i = 0; i < s.length; i++) {
      const c: number = s.charCodeAt(i);
      const ok: boolean = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) ||
        c === 45 || c === 46 || c === 95;
      if (ok) {
        out += s.charAt(i);
      }
    }
    return out;
  }

  /** cmap 解析（格式 0/4/6/12）。 */
  private static parseCmap(d: Uint8Array, off: number, len: number): Map<number, number> {
    const m: Map<number, number> = new Map<number, number>();
    const nsub: number = CebxFont.u16(d, off + 2);
    for (let i = 0; i < nsub; i++) {
      const p: number = off + 4 + i * 8;
      if (p + 8 > off + len) {
        break;
      }
      const sub: number = off + CebxFont.u32(d, p + 4);
      if (sub + 2 > d.length) {
        continue;
      }
      const fmt: number = CebxFont.u16(d, sub);
      if (fmt === 4) {
        const segX2: number = CebxFont.u16(d, sub + 6);
        const seg: number = segX2 / 2;
        const endP: number = sub + 14;
        const startP: number = endP + segX2 + 2;
        const deltaP: number = startP + segX2;
        const rangeP: number = deltaP + segX2;
        if (rangeP + segX2 > d.length) {
          continue;
        }
        for (let s = 0; s < seg; s++) {
          const endC: number = CebxFont.u16(d, endP + s * 2);
          const startC: number = CebxFont.u16(d, startP + s * 2);
          const delta: number = CebxFont.i16(d, deltaP + s * 2);
          const range: number = CebxFont.u16(d, rangeP + s * 2);
          for (let c = startC; c <= endC && c !== 0xFFFF; c++) {
            let g: number = 0;
            if (range === 0) {
              g = (c + delta) & 0xFFFF;
            } else {
              const gp: number = rangeP + s * 2 + range + (c - startC) * 2;
              if (gp + 2 <= d.length) {
                g = CebxFont.u16(d, gp);
                if (g !== 0) {
                  g = (g + delta) & 0xFFFF;
                }
              }
            }
            if (g !== 0 && !m.has(c)) {
              m.set(c, g);
            }
          }
        }
      } else if (fmt === 12) {
        const ng: number = CebxFont.u32(d, sub + 12);
        for (let g = 0; g < ng; g++) {
          const q: number = sub + 16 + g * 12;
          if (q + 12 > d.length) {
            break;
          }
          const sc: number = CebxFont.u32(d, q);
          const ec: number = CebxFont.u32(d, q + 4);
          const sg: number = CebxFont.u32(d, q + 8);
          for (let c = sc; c <= ec && c < 65536; c++) {
            if (!m.has(c)) {
              m.set(c, sg + (c - sc));
            }
          }
        }
      } else if (fmt === 6) {
        const first: number = CebxFont.u16(d, sub + 6);
        const cnt: number = CebxFont.u16(d, sub + 8);
        for (let k = 0; k < cnt; k++) {
          const g: number = CebxFont.u16(d, sub + 10 + k * 2);
          if (g !== 0 && !m.has(first + k)) {
            m.set(first + k, g);
          }
        }
      } else if (fmt === 0) {
        for (let c = 0; c < 256; c++) {
          const g: number = d[sub + 6 + c];
          if (g !== 0 && !m.has(c)) {
            m.set(c, g);
          }
        }
      }
    }
    return m;
  }

  /** glyf 中有轮廓（非空）的 GID 集合。 */
  private static parseOutlines(d: Uint8Array, headOff: number, maxpOff: number,
    locaOff: number, glyfOff: number, glyfLen: number): Set<number> {
    const s: Set<number> = new Set<number>();
    const locFmt: number = CebxFont.i16(d, headOff + 50);
    const n: number = CebxFont.u16(d, maxpOff + 4);
    if (n <= 0 || n > 65535) {
      return s;
    }
    const entry: number = locFmt === 0 ? 2 : 4;
    if (locaOff + (n + 1) * entry > d.length) {
      return s;
    }
    const offs: number[] = [];
    for (let g = 0; g <= n; g++) {
      offs.push(locFmt === 0 ? CebxFont.u16(d, locaOff + g * 2) * 2 :
        CebxFont.u32(d, locaOff + g * 4));
    }
    for (let g = 1; g < n; g++) {
      const glen: number = offs[g + 1] - offs[g];
      if (glen < 10 || offs[g] + glen > glyfLen) {
        continue;
      }
      const nc: number = CebxFont.i16(d, glyfOff + offs[g]);
      if (nc !== 0) {
        s.add(g);
      }
    }
    return s;
  }

  /** 预扫描：文档 token 中实际出现的字符（码位）。 */
  static scanChars(doc: CebxDocument): number[] {
    const seen: Uint8Array = new Uint8Array(65536);
    const out: number[] = [];
    for (let p = 0; p < doc.pages.length; p++) {
      const tokens: string[] = doc.pages[p].tokens;
      for (let t = 0; t < tokens.length; t++) {
        const str: string = tokens[t];
        for (let i = 0; i < str.length; i++) {
          const c: number = str.charCodeAt(i);
          if (c > 32 && seen[c] === 0) {
            seen[c] = 1;
            out.push(c);
          }
        }
      }
    }
    return out;
  }

  private static coverage(f: EfcFace, chars: number[]): number {
    let n: number = 0;
    for (let i = 0; i < chars.length; i++) {
      if (f.has(chars[i])) {
        n++;
      }
    }
    return n;
  }

  /**
   * 解析 EFC 并给 PdfWriter 注册嵌入字面、安装按字路由：
   * body = 覆盖最多的中文字面；title = 小标宋（加粗文本走它）；
   * latin = Times（ASCII）；extra = 边际增益 ≥8 的至多一个补充字面。
   */
  static attach(pdf: PdfWriter, doc: CebxDocument): CebxFontPlan | null {
    const bytesList: Uint8Array[] = CebxFont.findEfcBytes(doc);
    if (bytesList.length === 0) {
      return null;
    }
    const faces: EfcFace[] = [];
    for (let i = 0; i < bytesList.length; i++) {
      const fs: EfcFace[] = CebxFont.parseFaces(bytesList[i]);
      for (let k = 0; k < fs.length; k++) {
        faces.push(fs[k]);
      }
    }
    if (faces.length === 0) {
      return null;
    }
    const chars: number[] = CebxFont.scanChars(doc);
    if (chars.length === 0) {
      return null;
    }
    // Times（拉丁）字面
    let latin: EfcFace | null = null;
    let latinCov: number = 0;
    const cjk: EfcFace[] = [];
    for (let i = 0; i < faces.length; i++) {
      const f: EfcFace = faces[i];
      const names: string = (f.psName + ' ' + f.fullName).toLowerCase();
      if (names.indexOf('times') >= 0) {
        const cov: number = CebxFont.coverage(f, chars);
        if (cov > latinCov) {
          latin = f;
          latinCov = cov;
        }
      } else {
        cjk.push(f);
      }
    }
    if (latin !== null && latinCov === 0) {
      latin = null;
    }
    // 正文面：轮廓覆盖最多
    let body: EfcFace | null = null;
    let bodyCov: number = 0;
    for (let i = 0; i < cjk.length; i++) {
      const cov: number = CebxFont.coverage(cjk[i], chars);
      if (cov > bodyCov) {
        body = cjk[i];
        bodyCov = cov;
      }
    }
    if (body === null && latin === null) {
      return null;
    }
    // 标题面：小标宋
    let title: EfcFace | null = null;
    let titleCov: number = 0;
    for (let i = 0; i < cjk.length; i++) {
      const f: EfcFace = cjk[i];
      if (f === body) {
        continue;
      }
      const names: string = (f.psName + ' ' + f.fullName).toLowerCase();
      if (names.indexOf('biaosong') < 0) {
        continue;
      }
      const cov: number = CebxFont.coverage(f, chars);
      if (cov > titleCov) {
        title = f;
        titleCov = cov;
      }
    }
    if (title !== null && titleCov === 0) {
      title = null;
    }
    // 补充面：相对已选面的边际增益 ≥8
    let extra: EfcFace | null = null;
    let extraGain: number = 7;
    for (let i = 0; i < cjk.length; i++) {
      const f: EfcFace = cjk[i];
      if (f === body || f === title) {
        continue;
      }
      let gain: number = 0;
      for (let k = 0; k < chars.length; k++) {
        const c: number = chars[k];
        if (body !== null && body.has(c)) {
          continue;
        }
        if (title !== null && title.has(c)) {
          continue;
        }
        if (latin !== null && c < 0x2E80 && latin.has(c)) {
          continue;
        }
        if (f.has(c)) {
          gain++;
        }
      }
      if (gain > extraGain) {
        extraGain = gain;
        extra = f;
      }
    }
    // 注册（资源名 F2、F3、F4、F5）
    const plan: CebxFontPlan = new CebxFontPlan();
    plan.faceCount = faces.length;
    const bodyR: PdfEmbedFont | null = body === null ? null : CebxFont.addFace(pdf, body);
    const titleR: PdfEmbedFont | null = title === null ? null : CebxFont.addFace(pdf, title);
    const latinR: PdfEmbedFont | null = latin === null ? null : CebxFont.addFace(pdf, latin);
    const extraR: PdfEmbedFont | null = extra === null ? null : CebxFont.addFace(pdf, extra);
    plan.body = body === null ? '' : body.psName;
    plan.title = title === null ? '' : title.psName;
    plan.latin = latin === null ? '' : latin.psName;
    plan.extra = extra === null ? '' : extra.psName;
    plan.chars = chars.length;
    let covered: number = 0;
    for (let i = 0; i < chars.length; i++) {
      const c: number = chars[i];
      if (body !== null && body.has(c)) {
        covered++;
      } else if (title !== null && title.has(c)) {
        covered++;
      } else if (latin !== null && c < 0x2E80 && latin.has(c)) {
        covered++;
      } else if (extra !== null && extra.has(c)) {
        covered++;
      }
    }
    plan.covered = covered;
    pdf.setFontRouter((code: number, bold: boolean): PdfEmbedFont | null => {
      const ascii: boolean = code >= 0x20 && code < 0x2E80;
      if (bold) {
        if (titleR !== null && titleR.has(code)) {
          return titleR;
        }
        if (bodyR !== null && bodyR.has(code)) {
          return bodyR;
        }
      } else {
        if (ascii && latinR !== null && latinR.has(code)) {
          return latinR;
        }
        if (bodyR !== null && bodyR.has(code)) {
          return bodyR;
        }
      }
      if (ascii && latinR !== null && latinR.has(code)) {
        return latinR;
      }
      if (extraR !== null && extraR.has(code)) {
        return extraR;
      }
      if (bodyR !== null && bodyR.has(code)) {
        return bodyR;
      }
      if (titleR !== null && titleR.has(code)) {
        return titleR;
      }
      return null;
    });
    return plan;
  }

  private static addFace(pdf: PdfWriter, f: EfcFace): PdfEmbedFont {
    return pdf.addEmbeddedFont(f.psName, f.data, f.upem, f.ascent, f.descent,
      f.bbox, f.cmap, f.outlines);
  }

  private static u16(d: Uint8Array, o: number): number {
    return (d[o] << 8) | d[o + 1];
  }

  private static i16(d: Uint8Array, o: number): number {
    const v: number = (d[o] << 8) | d[o + 1];
    return v >= 0x8000 ? v - 0x10000 : v;
  }

  private static u32(d: Uint8Array, o: number): number {
    return ((d[o] << 24) | (d[o + 1] << 16) | (d[o + 2] << 8) | d[o + 3]) >>> 0;
  }
}
