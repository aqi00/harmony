import { CebxDocument, CebxPage } from './CebxDocument';

/**
 * CEBX 页面内容分析：把 PageRes 值池的 token 按内容归类为
 * 红头 / 文号 / 标题 / 主送机关 / 正文 / 落款 / 版记 / 页码 / 表格行。
 * 分类规则来自对 jiaotong.cebx / yibao.cebx 的逐 token 比对，
 * 输出与版式无关的 PageModel，由 CebxPdf 排成 A4 PDF。
 */

export class TypeSizes {
  body: number = 15.874;
  title: number = 22.11;
  banner: number = 45.266;
  table: number = 13.89;
}

export class PageModel {
  pageNo: number = 0;
  pageno: string = '';
  banner: string = '';
  /** 版头图片原始字节（JPEG/PNG 等），null 表示无图 */
  bannerImg: Uint8Array | null = null;
  wh: string = '';
  title: string = '';
  recipient: string = '';
  paras: string[] = [];
  sigOffice: string = '';
  sigDate: string = '';
  note: string = '';
  chaoSong: string = '';
  yinFaOffice: string = '';
  yinFaDate: string = '';
  isTable: boolean = false;
  attLine: string = '';
  attTitle: string = '';
  header: string[] = [];
  rows: string[][] = [];
}

export class CebxLayout {

  static analyzePage(doc: CebxDocument, page: CebxPage): PageModel {
    const m: PageModel = new PageModel();
    m.pageNo = page.number;

    // ---- token -> 字段（空格分隔；相邻 token 直接拼接，还原被切开的词）----
    const fields: string[] = [];
    const imageTokens: string[] = [];
    let cur: string = '';
    for (let i = 0; i < page.tokens.length; i++) {
      const t: string = page.tokens[i];
      if (CebxLayout.isImageToken(t)) {
        imageTokens.push(t);
        continue;
      }
      if (!CebxLayout.isContentToken(t)) {
        continue;
      }
      if (CebxLayout.isSpaceToken(t)) {
        if (cur !== '') {
          fields.push(cur);
          cur = '';
        }
      } else {
        cur += t;
      }
    }
    if (cur !== '') {
      fields.push(cur);
    }

    // ---- 页码：— N — ----
    for (let i = 0; i + 2 < fields.length; i++) {
      if (fields[i] === '—' && CebxLayout.isDigits(fields[i + 1]) && fields[i + 2] === '—') {
        m.pageno = '— ' + fields[i + 1] + ' —';
        fields.splice(i, 3);
        break;
      }
    }

    // ---- 标记元信息字段（红头/文号/抄送/印发/落款/注释）----
    const used: boolean[] = [];
    for (let i = 0; i < fields.length; i++) {
      used.push(false);
    }
    for (let i = 0; i < fields.length; i++) {
      if (used[i]) {
        continue;
      }
      const f: string = fields[i];
      // 文号：含〔…〕并以“号”结尾
      if (m.wh === '' && f.indexOf('〔') >= 0 && f.endsWith('号') && f.length <= 24) {
        m.wh = f;
        used[i] = true;
        continue;
      }
      // 红头文本：纯汉字、长度有限、含“文件”（版头）
      if (m.banner === '' && f.length >= 4 && f.length <= 20 &&
        f.indexOf('文件') >= 0 && CebxLayout.isAllCjk(f)) {
        let b: string = f;
        if (b.endsWith('件件')) {
          b = b.substring(0, b.length - 1); // 原文件末字重复绘制
        }
        m.banner = b;
        used[i] = true;
        continue;
      }
      // 抄送行
      if (m.chaoSong === '' && f.startsWith('抄送')) {
        m.chaoSong = f;
        used[i] = true;
        continue;
      }
      // 印发日期（版记）
      if (m.yinFaDate === '' && CebxLayout.isYinFaDate(f)) {
        m.yinFaDate = f;
        used[i] = true;
        if (i > 0 && !used[i - 1] && fields[i - 1].endsWith('办公室')) {
          m.yinFaOffice = fields[i - 1];
          used[i - 1] = true;
        } else if (i + 1 < fields.length && !used[i + 1] && fields[i + 1].endsWith('办公室')) {
          m.yinFaOffice = fields[i + 1];
          used[i + 1] = true;
        }
        continue;
      }
      // 落款日期：YYYY年M月D日
      if (m.sigDate === '' && CebxLayout.isSigDate(f)) {
        m.sigDate = f;
        used[i] = true;
        if (i > 0 && !used[i - 1]) {
          const cand: string = fields[i - 1];
          if (cand.length <= 24 && cand.indexOf('。') < 0 && cand.indexOf('日') < 0 &&
            !cand.endsWith('：') && !cand.endsWith('印发')) {
            m.sigOffice = cand;
            used[i - 1] = true;
          }
        }
        continue;
      }
      // 注释（此件公开发布 等）
      if (m.note === '' && f.indexOf('此件') >= 0 && f.length <= 16) {
        m.note = f;
        used[i] = true;
        continue;
      }
    }

    const keep: string[] = [];
    for (let i = 0; i < fields.length; i++) {
      if (!used[i]) {
        keep.push(fields[i]);
      }
    }

    // ---- 表格页判定：存在“序号”表头，或首个字段就是序号数字且字段够多 ----
    let seqHeader: number = -1;
    for (let i = 0; i < keep.length; i++) {
      if (keep[i] === '序号') {
        seqHeader = i;
        break;
      }
    }
    let startIdx: number = -1;
    if (seqHeader >= 0) {
      for (let i = seqHeader + 1; i < keep.length; i++) {
        if (CebxLayout.isDigits(keep[i]) && keep[i].length <= 4) {
          startIdx = i;
          break;
        }
      }
    } else if (keep.length >= 4 && CebxLayout.isDigits(keep[0]) && keep[0].length <= 4) {
      startIdx = 0;
    }

    if (startIdx >= 0) {
      CebxLayout.analyzeTable(m, keep, seqHeader, startIdx);
    } else {
      CebxLayout.analyzeProse(m, keep);
    }

    // ---- 版头图片（如 青田县交通运输局文件 红头）----
    for (let i = 0; i < imageTokens.length && m.bannerImg === null; i++) {
      const img: Uint8Array | null = doc.findFileBySuffix('/' + imageTokens[i]);
      if (img !== null) {
        m.bannerImg = img;
      }
    }
    return m;
  }

  /** 字号推断（双精度池里字号在前、坐标在后）。 */
  static computeTypes(page: CebxPage): TypeSizes {
    const t: TypeSizes = new TypeSizes();
    const freq: Map<string, number> = new Map<string, number>();
    let bestCount: number = 0;
    let bestKey: string = '';
    for (let i = 0; i < page.sizes.length; i++) {
      const v: number = page.sizes[i];
      if (v >= 10 && v <= 20) {
        const key: string = (Math.round(v * 100) / 100).toString();
        const c: number | undefined = freq.get(key);
        const nc: number = c === undefined ? 1 : c + 1;
        freq.set(key, nc);
        if (nc > bestCount) {
          bestCount = nc;
          bestKey = key;
        }
      }
    }
    if (bestCount > 0) {
      t.body = parseFloat(bestKey);
    }
    let titleMax: number = 0;
    let bannerMax: number = 0;
    for (let i = 0; i < page.sizes.length; i++) {
      const v: number = page.sizes[i];
      if (v >= 18 && v <= 30 && v > titleMax) {
        titleMax = v;
      }
      if (v > 30 && v <= 60 && v > bannerMax) {
        bannerMax = v;
      }
    }
    if (titleMax > 0) {
      t.title = titleMax;
    }
    if (bannerMax > 0) {
      t.banner = bannerMax;
    }
    t.table = t.body;
    return t;
  }

  private static analyzeTable(m: PageModel, keep: string[], seqHeader: number, startIdx: number): void {
    m.isTable = true;
    if (seqHeader >= 0) {
      for (let i = seqHeader; i < startIdx; i++) {
        m.header.push(keep[i]);
      }
    } else {
      m.header = ['序号', '姓名', '工作单位', '从事专业', '专家类别'];
    }
    const preEnd: number = seqHeader >= 0 ? seqHeader : startIdx;
    const titleParts: string[] = [];
    for (let i = 0; i < preEnd; i++) {
      if (keep[i].startsWith('附件')) {
        m.attLine = keep[i];
      } else {
        titleParts.push(keep[i]);
      }
    }
    m.attTitle = titleParts.join('');

    // 行：以纯数字字段（序号）为界
    const rows: string[][] = [];
    let row: string[] = [];
    for (let i = startIdx; i < keep.length; i++) {
      const f: string = keep[i];
      if (CebxLayout.isDigits(f) && f.length <= 4) {
        if (row.length > 0) {
          rows.push(row);
        }
        row = [f];
      } else if (row.length > 0) {
        row.push(f);
      }
    }
    if (row.length > 0) {
      rows.push(row);
    }

    for (let i = 0; i < rows.length; i++) {
      const r: string[] = rows[i];
      if (r.length < 3) {
        continue;
      }
      const seq: string = r[0];
      let name: string = r[1];
      let unit: string = r[2];
      let dept: string = '';
      let cat: string = '';
      if (r.length === 4) {
        dept = r[3];
      } else if (r.length >= 5) {
        const last: string = r[r.length - 1];
        const catLike: boolean = last.endsWith('类') && last.length <= 4;
        const parts: string[] = [];
        if (catLike) {
          cat = last;
          for (let k = 3; k < r.length - 1; k++) {
            parts.push(r[k]);
          }
        } else {
          // 科室名被空格拆开（如 财务 / 管理科），合并，类别留空
          for (let k = 3; k < r.length; k++) {
            parts.push(r[k]);
          }
        }
        dept = parts.join('');
      }
      // 姓名被空格拆成两段（如 张 / 恒）时并入姓名，单位顺延
      if (cat !== '' && name.length <= 2 && unit.length <= 2 && dept.length > 2) {
        name = name + unit;
        unit = dept;
        dept = '';
      }
      m.rows.push([seq, name, unit, dept, cat]);
    }
  }

  private static analyzeProse(m: PageModel, keep: string[]): void {
    if (m.pageNo === 1 && keep.length > 0) {
      // 标题 = 首个以“：”结尾字段之前的所有字段拼接
      let ri: number = -1;
      for (let i = 0; i < keep.length && i < 8; i++) {
        if (keep[i].endsWith('：')) {
          ri = i;
          break;
        }
      }
      if (ri > 0) {
        const tp: string[] = [];
        for (let i = 0; i < ri; i++) {
          tp.push(keep[i]);
        }
        m.title = tp.join('');
        m.recipient = keep[ri];
        for (let i = ri + 1; i < keep.length; i++) {
          m.paras.push(keep[i]);
        }
      } else {
        m.title = keep[0];
        for (let i = 1; i < keep.length; i++) {
          m.paras.push(keep[i]);
        }
      }
    } else {
      for (let i = 0; i < keep.length; i++) {
        m.paras.push(keep[i]);
      }
    }
  }

  // ============================================================
  // token 判定
  // ============================================================
  private static isSpaceToken(t: string): boolean {
    if (t.length === 0) {
      return false;
    }
    for (let i = 0; i < t.length; i++) {
      if (t.charAt(i) !== ' ') {
        return false;
      }
    }
    return true;
  }

  private static isImageToken(t: string): boolean {
    const low: string = t.toLowerCase();
    return low.endsWith('.jpg') || low.endsWith('.jpeg') || low.endsWith('.png') ||
      low.endsWith('.bmp') || low.endsWith('.gif') || low.endsWith('.tif') || low.endsWith('.tiff');
  }

  private static isContentToken(t: string): boolean {
    if (t.length === 0) {
      return false;
    }
    if (t.startsWith('[AR')) {
      return false; // 颜色算子
    }
    if (t === 'Res' || t === 'Even-Odd') {
      return false;
    }
    if (t.startsWith('S ')) {
      return false; // 路径串（'S x y L x y …'）
    }
    if (/^\d+\.\d+$/.test(t)) {
      return false; // 线宽等纯小数
    }
    return true;
  }

  private static isDigits(s: string): boolean {
    if (s.length === 0 || s.length > 6) {
      return false;
    }
    for (let i = 0; i < s.length; i++) {
      const c: number = s.charCodeAt(i);
      if (c < 48 || c > 57) {
        return false;
      }
    }
    return true;
  }

  private static isAllCjk(s: string): boolean {
    for (let i = 0; i < s.length; i++) {
      const c: number = s.charCodeAt(i);
      if (c < 0x4E00 || c > 0x9FA5) {
        return false;
      }
    }
    return s.length > 0;
  }

  private static isYinFaDate(s: string): boolean {
    return /^\d{4}年\d{1,2}月\d{1,2}日印发$/.test(s);
  }

  private static isSigDate(s: string): boolean {
    return /^\d{4}年\d{1,2}月\d{1,2}日$/.test(s);
  }
}
