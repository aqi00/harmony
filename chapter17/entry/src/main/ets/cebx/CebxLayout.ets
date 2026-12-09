import { CebxDocument, CebxPage } from './CebxDocument';

/**
 * CEBX 页面内容分析：把 PageRes 值池的 token 按内容归类为
 * 红头 / 文号 / 标题 / 主送机关 / 正文 / 落款 / 版记 / 页码 / 表格行。
 *
 * 三种版面来源：
 *  1) 整页扫描图：页面被切成若干条铺满整页的图片，按矩形位置原样嵌入；
 *  2) 逐字坐标页（如江门）：双精度池 = 字号表 + 每个 token 的 x + 每行 y，
 *     可直接还原行位置/行首缩进/字号；
 *  3) 其余按阅读顺序重排。
 */

export class TypeSizes {
  body: number = 15.874;
  title: number = 22.11;
  banner: number = 45.266;
  table: number = 13.89;
}

/** 一行绝对定位文本（坐标为 1/10 mm，原点左上）。 */
export class LayoutLine {
  text: string = '';
  x: number = 0;
  /** 行末字起点 x（用于推算原版行容量） */
  x1: number = 0;
  /** 按行内字距推算的原版行容量（全角字数；0 表示不可测） */
  em: number = 0;
  y: number = 0;
  size: number = 15.874;
  bold: boolean = false;
}

/** 跨页复用的表格状态（续页没有表头行）。 */
export class LayoutState {
  header: string[] = [];
  colFrac: number[] = [];
  useGov: boolean = false;
  /** 各列数对应的列宽占比（用于没有边框矩形的续页） */
  fracByCount: Map<number, number[]> = new Map<number, number[]>();
  /** 上一页结尾未结束的段落（跨页续排） */
  carry: string = '';
}

export class PageModel {
  pageNo: number = 0;
  pageW: number = 2100.016;
  pageH: number = 2970.001;
  pageno: string = '';
  banner: string = '';
  /** 版头图片原始字节，null 表示无图 */
  bannerImg: Uint8Array | null = null;
  /** 版头在 CEBX 原版式中的上边缘（1/10 mm，原点左上；0 表示未取到） */
  bannerTop: number = 0;
  /** 版头需按正文比例缩小（联合公告等多机关版头） */
  bannerSmall: boolean = false;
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
  tableCont: boolean = false;
  attLine: string = '';
  attTitle: string = '';
  /** 标题上方的附件标记（如“附件”，顶格） */
  attTop: string = '';
  /** 表格前的标题行（逐行渲染） */
  tableHeads: string[] = [];
  /** 续页开头溢出上一行单元格的文字 */
  spillover: string = '';
  header: string[] = [];
  rows: string[][] = [];
  /** 表格各列宽度占比（由版面上的单元格矩形反推） */
  colFrac: number[] = [];

  /** 整页扫描图：图片字节与矩形 [x0,y0,x1,y1]（1/10 mm，左上原点） */
  isImagePage: boolean = false;
  imgData: Uint8Array[] = [];
  imgRects: number[][] = [];

  /** 逐字坐标页还原出的行 */
  lines: LayoutLine[] = [];
  /** 本页正文由逐字页重排而来（行距需按可用高度自适应） */
  reflow: boolean = false;
  /** 逐字页原版行容量（全角字数；0 表示未识别，按 156mm 版心） */
  capEm: number = 0;
  /** 首段是上一页未完段落的续排（首行不缩进） */
  contFromPrev: boolean = false;
  /** 章标题段落下标（法规体例：第X章 居中加粗） */
  chapters: number[] = [];
}

/**
 * 从 PageRes 值池还原的页面几何，对应 Apabi 引擎在 native 侧的版心参数：
 * GetPageBox(XEK_PAGEBOX_CONTENT) 的左右边距，以及 RenderPage 使用的行位置表。
 * 字段单位 1/10 mm，0 表示该页未识别出该项。
 */
export class PageMetrics {
  /** 左边距（正文行首 x 的众数）；右页边距与之对称 */
  leftMargin: number = 0;
  /** 行网格首行 y（距页顶） */
  lineTop: number = 0;
  /** 行网格行距 */
  linePitch: number = 0;
  /** 行网格最后一行 y */
  lineBottom: number = 0;

  hasLineGrid(): boolean {
    return this.lineTop > 0 && this.linePitch > 0;
  }
}

/** 联合公告版头：机关《标题》（…）文号 标题 正文。 */
class JointHeader {
  banner: string = '';
  wh: string = '';
  title: string = '';
  rest: string = '';
}

export class CebxLayout {

  static analyzePage(doc: CebxDocument, page: CebxPage, ts: TypeSizes,
    state: LayoutState): PageModel {
    const m: PageModel = new PageModel();
    m.pageNo = page.number;
    m.pageW = page.pageWidth;
    m.pageH = page.pageHeight;

    const consumed: boolean[] = [];
    for (let i = 0; i < page.tokens.length; i++) {
      consumed.push(false);
    }

    // ---- 页码：— N —（在原始 token 上识别，避免与正文粘连）----
    m.pageno = CebxLayout.extractPageno(page.tokens, consumed);

    // ---- 整页扫描图 ----
    const images: string[] = [];
    const rects: number[][] = [];
    for (let i = 0; i < page.tokens.length; i++) {
      const t: string = page.tokens[i];
      if (CebxLayout.isImageToken(t)) {
        images.push(t);
      } else if (t.startsWith('S ')) {
        const r: number[] | null = CebxLayout.parseRect(t);
        if (r !== null) {
          rects.push(r);
        }
      }
    }
    CebxLayout.detectImagePage(doc, m, images, rects);

    // ---- 红头文本（逐字绘制时会被并进正文，需要按“连续单字且含文件”切出）----
    if (m.pageNo === 1 && m.banner === '') {
      const run: number[] = CebxLayout.findBannerRun(page.tokens);
      if (run[0] >= 0) {
        let b: string = '';
        for (let i = run[0]; i < run[0] + run[1]; i++) {
          b += page.tokens[i];
          consumed[i] = true;
        }
        if (b.endsWith('件件')) {
          b = b.substring(0, b.length - 1);
        }
        m.banner = b;
      }
    }

    // ---- token -> 字段（空格分隔；相邻 token 直接拼接，还原被切开的词）----
    const junk: boolean[] = CebxLayout.markJunkTokens(page.tokens);
    const fields: string[] = [];
    // 每个字段内各 token 的起始偏移（红头拆分必须落在 token 边界上）
    const fieldStarts: number[][] = [];
    let cur: string = '';
    let starts: number[] = [];
    for (let i = 0; i < page.tokens.length; i++) {
      if (consumed[i] || junk[i]) {
        continue;
      }
      const t: string = page.tokens[i];
      if (CebxLayout.isImageToken(t)) {
        continue;
      }
      if (!CebxLayout.isContentToken(t)) {
        continue;
      }
      if (CebxLayout.isSpaceToken(t)) {
        if (cur !== '') {
          fields.push(cur);
          fieldStarts.push(starts);
          cur = '';
          starts = [];
        }
      } else {
        starts.push(cur.length);
        cur += t;
      }
    }
    if (cur !== '') {
      fields.push(cur);
      fieldStarts.push(starts);
    }

    // ---- 页码兜底（字段形式）----
    if (m.pageno === '') {
      for (let i = 0; i + 2 < fields.length; i++) {
        if (fields[i] === '—' && CebxLayout.isDigits(fields[i + 1]) && fields[i + 2] === '—') {
          m.pageno = '— ' + fields[i + 1] + ' —';
          fields.splice(i, 3);
          fieldStarts.splice(i, 3);
          break;
        }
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
      // 政府令版头：无锡市人民政府令（红头文字，而非正文标题）
      if (m.banner === '' && m.pageNo === 1 && f.length >= 4 && f.length <= 20 &&
        f.endsWith('令') && f.indexOf('人民政府') >= 0 && CebxLayout.isAllCjk(f)) {
        m.banner = f;
        used[i] = true;
        continue;
      }
      // 令号：第167号（居中显示）
      if (m.wh === '' && m.pageNo === 1 && f.length <= 8 &&
        /^第[0-9一二三四五六七八九十百千]{1,6}号$/.test(f)) {
        m.wh = f;
        used[i] = true;
        continue;
      }
      // 红头文本：纯汉字、长度有限、含“文件”（版头）
      if (m.banner === '' && f.length >= 4 && f.length <= 20 &&
        f.indexOf('文件') >= 0 && CebxLayout.isAllCjk(f)) {
        let b: string = f;
        if (b.endsWith('件件')) {
          b = b.substring(0, b.length - 1);
        }
        m.banner = b;
        used[i] = true;
        continue;
      }
      // 红头被正文粘连成超长字段（如“有效管控土地无锡市人民政府办公室文件”）：
      // 红头是独立绘制运行，起点必在 token 边界上，取最短的合法红头后缀拆出
      if (m.banner === '' && m.pageNo === 1 && f.length > 20 && f.endsWith('文件')) {
        const offs: number[] = fieldStarts[i];
        for (let k = offs.length - 1; k >= 0; k--) {
          const o: number = offs[k];
          if (o <= 0 || o < f.length - 20) {
            continue;
          }
          const suf: string = f.substring(o);
          if (/^(?:中共)?[\u4e00-\u9fa5]{2,3}(?:省|市|县|区|州|盟|旗)(?:人民政府|政府)(?:办公室|办公厅)?文件$/.test(suf)) {
            m.banner = suf;
            fields[i] = f.substring(0, o);
            break;
          }
        }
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
            // “市长”等落款被拆成两个单字字段（市 / 长）时合并
            if (cand === '长' && i > 1 && !used[i - 2] && fields[i - 2].length === 1 &&
              '市州县区镇省'.indexOf(fields[i - 2]) >= 0) {
              m.sigOffice = fields[i - 2] + cand;
              used[i - 2] = true;
            }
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

    // ---- 整页扫描图：直接返回，文本层不再参与重排 ----
    if (m.isImagePage) {
      return m;
    }

    // ---- 表格页 ----
    const colFrac: number[] | null = CebxLayout.detectColumns(rects, m.pageW);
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
        if (CebxLayout.isSeq(keep[i])) {
          startIdx = i;
          break;
        }
      }
    } else if (state.header.length > 0 && keep.length >= 8) {
      // 续页：无表头，行序号可能落在前几个字段内；要求全页有多个序号，
      // 避免把“以数字开头”的正文页误判为表格续页
      let first: number = -1;
      let seqs: number = 0;
      for (let i = 0; i < keep.length; i++) {
        if (CebxLayout.isSeq(keep[i]) && keep[i].length <= 3) {
          seqs++;
          if (first < 0 && i < 4) {
            first = i;
          }
        }
      }
      if (first >= 0 && (state.useGov || seqs >= 3)) {
        startIdx = first;
      }
    }

    if (startIdx >= 0) {
      CebxLayout.analyzeTable(m, keep, seqHeader, startIdx, colFrac, state);
      return m;
    }

    // ---- 逐字坐标页：坐标池与 token 的对应关系不稳（行内会夹杂无效坐标），
    //      改为按阅读顺序取全文，用“序号标记 / 句号”重建段落，交渲染器排流。----
    if (CebxLayout.isPerCharPage(page)) {
      const lines: LayoutLine[] = CebxLayout.buildLines(page, ts, consumed);
      const text: string = CebxLayout.joinText(page, consumed);
      if (lines.length > 0) {
        m.capEm = CebxLayout.pageCapEm(page, lines);
      }
      // 版记页（印发/经办人）保留坐标逐行输出；含较多西文的技术文档也保持原行位置
      let latin: number = 0;
      for (let k = 0; k < text.length; k++) {
        const c: number = text.charCodeAt(k);
        if ((c >= 65 && c <= 90) || (c >= 97 && c <= 122)) {
          latin++;
        }
      }
      const banji: boolean = text.indexOf('印发') >= 0 || text.indexOf('经办人') >= 0 ||
        text.indexOf('。') < 0 || latin * 100 >= text.length * 10;
      if (text !== '' && !banji) {
        CebxLayout.reflowPerChar(m, lines, text, ts, state, page.number < doc.pages.length);
        return m;
      }
      if (lines.length > 0) {
        m.lines = lines;
        return m;
      }
    }

    CebxLayout.analyzeProse(m, keep);
    // 上一页残留的未完成段落（如上一页是逐字页、本页不是）
    if (state.carry !== '') {
      if (m.paras.length > 0) {
        m.paras[0] = state.carry + m.paras[0];
      } else {
        m.paras.push(state.carry);
      }
      state.carry = '';
    }

    // ---- 版头图片（如 青田县交通运输局文件 红头）----
    for (let i = 0; i < images.length && m.bannerImg === null; i++) {
      const img: Uint8Array | null = doc.findFileBySuffix(images[i]);
      if (img !== null) {
        m.bannerImg = img;
      }
    }

    // ---- 版头在原版式中的高度（Cebx 页面路径里的版头框，靠下才是正确版式）----
    if (m.pageNo === 1 && (m.banner !== '' || m.bannerImg !== null)) {
      m.bannerTop = CebxLayout.findBannerTop(rects, m.pageW);
    }
    return m;
  }

  /** 第 1 页版头上边缘：页面上部最靠上的宽矩形（红头文本框或图框），单位 1/10 mm。 */
  private static findBannerTop(rects: number[][], pageW: number): number {
    let top: number = 0;
    for (let i = 0; i < rects.length; i++) {
      const r: number[] = rects[i];
      const w: number = r[2] - r[0];
      const h: number = r[3] - r[1];
      if (w < pageW * 0.3 || h < 80 || h > 600) {
        continue;
      }
      const y0: number = r[1];
      if (y0 < 350 || y0 > 1600) {
        continue;
      }
      if (top === 0 || y0 < top) {
        top = y0;
      }
    }
    return top;
  }

  /** 跨页续段标记：上一页末段没有句末标点、下一页开头不是新段落特征时，
   *  下一页首段按续排处理（首行不缩进），避免分页处被误当成新段落。 */
  static markContinuations(models: PageModel[]): void {
    for (let i = 1; i < models.length; i++) {
      const prev: PageModel = models[i - 1];
      const cur: PageModel = models[i];
      if (!CebxLayout.isProsePage(prev) || !CebxLayout.isProsePage(cur)) {
        continue;
      }
      // 页面以落款/附注/版记结束：其后不会再有续段
      if (prev.sigDate !== '' || prev.sigOffice !== '' || prev.note !== '' ||
        prev.chaoSong !== '' || prev.yinFaDate !== '' || prev.yinFaOffice !== '') {
        continue;
      }
      // 下一页带标题/主送/版头等独立内容：首段必是新段落
      if (cur.title !== '' || cur.recipient !== '' || cur.attTop !== '' || cur.attLine !== '' ||
        cur.banner !== '' || cur.bannerImg !== null || cur.tableHeads.length > 0 || cur.spillover !== '') {
        continue;
      }
      const tail: string = prev.paras[prev.paras.length - 1];
      if (CebxLayout.isParaEnd(tail) || CebxLayout.isHeadingPara(tail)) {
        continue;
      }
      if (CebxLayout.isHeadingStart(cur.paras[0]) || CebxLayout.startsWithField(cur.paras[0])) {
        continue;
      }
      cur.contFromPrev = true;
    }
  }

  private static isProsePage(m: PageModel): boolean {
    return !m.isImagePage && !m.isTable && m.lines.length === 0 && m.paras.length > 0;
  }

  /** 段落是否已正常收尾（句末标点、分号、冒号、右引号/书名号/括号）。 */
  private static isParaEnd(s: string): boolean {
    if (s === '') {
      return true;
    }
    return '。！？；：…—）)》」』”"'.indexOf(s.charAt(s.length - 1)) >= 0;
  }

  /** 段首是章条/序号标题。 */
  private static isHeadingStart(s: string): boolean {
    return /^第[一二三四五六七八九十百零〇0-9]{1,4}[章条节]/.test(s) ||
      /^[一二三四五六七八九十]{1,3}、/.test(s) ||
      /^[（(][一二三四五六七八九十0-9]{1,3}[）)]/.test(s);
  }

  /** 整段就是一个标题（如“四、…建议”“第二章 规划与规范”），不是被分页截断的半句。
   *  注意“第九条”这类条文序号在原版式中与正文同一行，不算独立标题。 */
  private static isHeadingPara(s: string): boolean {
    if (/^第[一二三四五六七八九十百零〇0-9]{1,4}条$/.test(s)) {
      return false;
    }
    return s.length <= 30 && !/[。，；：]/.test(s) && CebxLayout.isHeadingStart(s);
  }

  /** 段首是附件/抄送等独立字段。 */
  private static startsWithField(s: string): boolean {
    return s.startsWith('附件') || s.startsWith('抄送') || s.startsWith('主题词') ||
      s.startsWith('印发');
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
      // 平票（jiangmen p2：15.02 与 15.87 各 3 次）：用逐字行内 x 间距裁决
      let key: string = bestKey;
      if (CebxLayout.isPerCharPage(page)) {
        const tied: string[] = [];
        for (const k of Array.from(freq.keys())) {
          if (freq.get(k) === bestCount) {
            tied.push(k);
          }
        }
        if (tied.length > 1) {
          const ps: number = CebxLayout.xPitchSize(page);
          let bestDiff: number = 1e9;
          for (let i = 0; i < tied.length; i++) {
            const d: number = Math.abs(parseFloat(tied[i]) - ps);
            if (d < bestDiff) {
              bestDiff = d;
              key = tied[i];
            }
          }
        }
      }
      t.body = parseFloat(key);
    }
    // 表格正文字号通常是页面里出现次数最多的小字号（如 9.921）
    let modeCount: number = 0;
    let modeKey: string = '';
    const all: Map<string, number> = new Map<string, number>();
    for (let i = 0; i < page.sizes.length; i++) {
      const v: number = page.sizes[i];
      if (v >= 6 && v <= 20) {
        const key: string = (Math.round(v * 100) / 100).toString();
        const c: number | undefined = all.get(key);
        const nc: number = c === undefined ? 1 : c + 1;
        all.set(key, nc);
        if (nc > modeCount) {
          modeCount = nc;
          modeKey = key;
        }
      }
    }
    t.table = modeCount > 0 ? parseFloat(modeKey) : t.body;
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
    return t;
  }

  /** 逐字页：用行内相邻字的 x 间距中位数推算正文字号（x 段按 token 对齐）。 */
  private static xPitchSize(page: CebxPage): number {
    const se: number = CebxLayout.stylesEnd(page.sizes);
    const n: number = page.tokens.length;
    if (se <= 0 || page.sizes.length < se + n) {
      return 0;
    }
    const v: number[] = page.sizes;
    const diffs: number[] = [];
    for (let i = se + 1; i < se + n; i++) {
      const d: number = v[i] - v[i - 1];
      if (d > 25 && d < 90) {
        diffs.push(d);
      }
    }
    if (diffs.length < 10) {
      return 0;
    }
    return CebxLayout.median(diffs) / 3.528;
  }

  // ============================================================
  // 整页扫描图
  // ============================================================
  private static detectImagePage(doc: CebxDocument, m: PageModel,
    images: string[], rects: number[][]): void {
    if (images.length < 2) {
      return;
    }
    let totalH: number = 0;
    const boxes: number[][] = [];
    for (let i = 0; i < rects.length; i++) {
      const r: number[] = rects[i];
      const w: number = r[2] - r[0];
      const h: number = r[3] - r[1];
      if (w >= m.pageW * 0.65 && h >= m.pageH * 0.04) {
        totalH += h;
        boxes.push(r);
      }
    }
    if (boxes.length !== images.length || totalH < m.pageH * 0.5) {
      return;
    }
    for (let i = 0; i < images.length; i++) {
      const data: Uint8Array | null = doc.findFileBySuffix(images[i]);
      if (data === null) {
        return;
      }
      m.imgData.push(data);
    }
    m.imgRects = boxes;
    m.isImagePage = true;
  }

  // ============================================================
  // 逐字坐标页
  // ============================================================
  private static isPerCharPage(page: CebxPage): boolean {
    let textToks: number = 0;
    let multi: number = 0;
    for (let i = 0; i < page.tokens.length; i++) {
      const t: string = page.tokens[i];
      if (!CebxLayout.isContentToken(t) || CebxLayout.isSpaceToken(t)) {
        continue;
      }
      if (CebxLayout.isDigits(t)) {
        continue;
      }
      textToks++;
      if (t.length > 1) {
        multi++;
      }
    }
    if (textToks < 12 || multi > 0) {
      return false;
    }
    const se: number = CebxLayout.stylesEnd(page.sizes);
    return page.sizes.length - se >= page.tokens.length;
  }

  /**
   * 从值池还原页面几何。对应 Java 层 GetPageBox/GetDocUnit 之后原本藏在
   * native 渲染器里的版心计算：
   *  - 左边距：逐 token x 值落在页宽 6%~20% 区间的众数（正文行首起点）；
   *  - 行网格：值池按池序检出最长近等差 y 阶梯（见 detectLineGrid）。
   */
  static pageMetrics(page: CebxPage): PageMetrics {
    const pm: PageMetrics = new PageMetrics();
    const v: number[] = page.sizes;
    const se: number = CebxLayout.stylesEnd(v);
    const n: number = page.tokens.length;
    if (se <= 0) {
      return pm;
    }
    // 左边距按 token 数截取 x 段；个别页 x 段不完整（池长 < 样式+token），
    // 但行 y 阶梯在池尾，不依赖 x 段，仍可检出
    if (v.length >= se + n) {
      const xs: number[] = v.slice(se, se + n);
      const lo: number = page.pageWidth * 0.06;
      const hi: number = page.pageWidth * 0.2;
      const hist: Map<number, number> = new Map<number, number>();
      for (let i = 0; i < xs.length; i++) {
        const x: number = xs[i];
        if (x > lo && x < hi) {
          const k: number = Math.round(x);
          const old: number | undefined = hist.get(k);
          hist.set(k, old === undefined ? 1 : old + 1);
        }
      }
      // 左边距取最靠左的高频 x（≥4 次）。段首行缩进只会让起点更靠右，
      // 取众数会在短段落多的页面上误选缩进后的起点（wuxi3 p5/p7-p9、jiangmen p14 实测）。
      let best: number = 0;
      let bestCnt: number = 0;
      for (const k of Array.from(hist.keys()).sort((a: number, b: number) => a - b)) {
        const c: number = hist.get(k) as number;
        if (c >= 4) {
          best = k;
          bestCnt = c;
          break;
        }
      }
      if (bestCnt >= 4) {
        pm.leftMargin = best;
      }
    }
    const grid: number[] = CebxLayout.detectLineGrid(v, se, page.pageHeight);
    if (grid.length === 3) {
      pm.lineTop = grid[0];
      pm.linePitch = grid[1];
      pm.lineBottom = grid[2];
    }
    return pm;
  }

  /**
   * 在样式块之后的值池里检出“行 y 阶梯”：按池序去重后最长的近等差递增段。
   * 值池并非 [x 数组][y 数组]，而是逐字 x、逐行 y、表格行线、页脚等多组数值
   * 按池序交错（各页 x 个数也不等于 token 数），所以不能按 token 数切片，
   * 只能在整池上找阶梯。同一行的 y 会按 CGTransform 段数连续重复（去重合并），
   * 换行间距偶有接近一行的偏差（如 qingtian 的 186 单位段距）。
   * 返回 [首行 y, 行距, 末行 y]；未识别返回空数组。
   */
  private static detectLineGrid(v: number[], se: number, pageH: number): number[] {
    const ys: number[] = [];
    for (let i = se; i < v.length; i++) {
      const y: number = v[i];
      if (y <= 20 || y >= pageH - 20) {
        continue;
      }
      if (ys.length > 0 && Math.abs(ys[ys.length - 1] - y) < 2) {
        continue;
      }
      ys.push(y);
    }
    if (ys.length < 6) {
      return [];
    }
    let bestS: number = -1;
    let bestE: number = -1;
    let bestScore: number = 0;
    let bestPitch: number = 0;
    let s: number = 0;
    for (let i = 1; i <= ys.length; i++) {
      const diff: number = i < ys.length ? ys[i] - ys[i - 1] : -1;
      if (i < ys.length && diff >= 40 && diff <= 220) {
        continue;
      }
      if (i - s >= 6) {
        const diffs: number[] = [];
        for (let k = s + 1; k < i; k++) {
          diffs.push(ys[k] - ys[k - 1]);
        }
        diffs.sort((a: number, b: number) => a - b);
        const pitch: number = diffs[Math.floor(diffs.length / 2)];
        if (pitch >= 60 && pitch <= 180) {
          let good: number = 0;
          for (let k = 0; k < diffs.length; k++) {
            if (Math.abs(diffs[k] - pitch) <= pitch * 0.25) {
              good++;
            }
          }
          const ratio: number = good / diffs.length;
          const score: number = (i - s) * ratio;
          if (ratio >= 0.6 && score > bestScore) {
            bestScore = score;
            bestS = s;
            bestE = i - 1;
            bestPitch = pitch;
          }
        }
      }
      s = i;
    }
    if (bestS < 0 || bestScore < 6) {
      return [];
    }
    // 正文首行应落在页面上部，末行需越过页面中部；
    // 否则多半是表格行线或图形刻度，不是正文行网格
    if (ys[bestS] > pageH * 0.35 || ys[bestE] < pageH * 0.4) {
      return [];
    }
    return [ys[bestS], bestPitch, ys[bestE]];
  }

  private static stylesEnd(v: number[]): number {
    let se: number = 0;
    while (se < v.length && v[se] < 100) {
      se++;
    }
    return se;
  }

  private static buildLines(page: CebxPage, ts: TypeSizes, consumed: boolean[]): LayoutLine[] {
    const v: number[] = page.sizes;
    const se: number = CebxLayout.stylesEnd(v);
    const n: number = page.tokens.length;
    if (v.length < se + n || se <= 0) {
      return [];
    }
    const xs: number[] = v.slice(se, se + n);
    const ysRaw: number[] = v.slice(se + n);

    const styles: number[] = [];
    for (let i = 0; i < se; i++) {
      if (v[i] >= 4 && v[i] <= 80) {
        styles.push(v[i]);
      }
    }

    const lines: LayoutLine[] = [];
    const lineXs: number[][] = [];
    let cur: LayoutLine | null = null;
    let curXs: number[] = [];
    let prevX: number = -1;
    for (let i = 0; i < n; i++) {
      const t: string = page.tokens[i];
      if (consumed[i] || !CebxLayout.isContentToken(t) || CebxLayout.isSpaceToken(t)) {
        continue;
      }
      let x: number = xs[i];
      if (!(x > 0 && x < page.pageWidth * 0.98)) {
        x = -1;
      }
      if (cur === null || (x >= 0 && prevX >= 0 && x < prevX - 6)) {
        if (cur !== null) {
          lines.push(cur);
          lineXs.push(curXs);
        }
        cur = new LayoutLine();
        curXs = [];
      }
      if (cur.text === '' && x >= 0) {
        cur.x = x;
      }
      cur.text += t;
      if (x >= 0) {
        curXs.push(x);
        prevX = x;
      }
    }
    if (cur !== null) {
      lines.push(cur);
      lineXs.push(curXs);
    }
    if (lines.length === 0) {
      return [];
    }

    const body: number = ts.body;
    for (let i = 0; i < lines.length; i++) {
      const l: LayoutLine = lines[i];
      if (l.x <= 0) {
        l.x = page.pageWidth * 0.133;
      }
      let size: number = CebxLayout.lineSize(lineXs[i], styles, body);
      l.size = size;
      l.bold = size > body * 1.12;
      // 行容量：行内多数相邻字距为正文全角字距时，跨度/字距即原版每行全角字数
      const lx: number[] = lineXs[i];
      if (lx.length >= 6) {
        l.x1 = lx[lx.length - 1];
        const ds: number[] = [];
        for (let k = 1; k < lx.length; k++) {
          const d: number = lx[k] - lx[k - 1];
          if (d > 25 && d < 70) {
            ds.push(d);
          }
        }
        if (ds.length * 2 >= lx.length - 1) {
          const p: number = CebxLayout.median(ds);
          if (p >= 30) {
            l.em = (l.x1 - l.x) / p + 1;
          }
        }
      }
    }

    // 标题换行后的残余（如“查报告”）常与正文首行同处一行，按“年”起点切回标题
    for (let i = 1; i < lines.length; i++) {
      const prev: LayoutLine = lines[i - 1];
      const cur: LayoutLine = lines[i];
      if (prev.size <= body * 1.12 || cur.text.length <= 6) {
        continue;
      }
      const yi: number = cur.text.indexOf('年');
      if (yi < 4 || yi > 10) {
        continue;
      }
      const ys: number = yi - 4;
      let isYear: boolean = true;
      for (let k = ys; k < yi; k++) {
        const c: number = cur.text.charCodeAt(k);
        if (c < 48 || c > 57) {
          isYear = false;
          break;
        }
      }
      if (!isYear || ys === 0 || ys > 6) {
        continue;
      }
      prev.text += cur.text.substring(0, ys);
      cur.text = cur.text.substring(ys);
    }

    // 行 y：优先用池尾的行坐标；数量不足则按固定行距顺排
    const ys: number[] = [];
    for (let i = 0; i < ysRaw.length; i++) {
      const y: number = ysRaw[i];
      if (y > 40 && y < page.pageHeight - 20) {
        ys.push(y);
      }
    }
    let y0: number = page.pageHeight * 0.26;
    let pitch: number = 0;
    if (ys.length >= 2) {
      y0 = ys[0];
      const diffs: number[] = [];
      for (let i = 1; i < ys.length; i++) {
        const d: number = ys[i] - ys[i - 1];
        if (d > 10) {
          diffs.push(d);
        }
      }
      if (diffs.length > 0) {
        pitch = CebxLayout.median(diffs);
      }
    } else if (ys.length === 1) {
      y0 = ys[0];
    }
    if (pitch <= 0) {
      pitch = body * 3.528 * 1.77;
    }
    const maxY: number = page.pageHeight - 70;
    if (y0 + (lines.length - 1) * pitch > maxY && lines.length > 1) {
      pitch = (maxY - y0) / (lines.length - 1);
    }
    for (let i = 0; i < lines.length; i++) {
      lines[i].y = y0 + i * pitch;
    }
    return lines;
  }

  /** 原版行容量：取行首在最左高频 x 上的行，按行内字距折算每行全角字数。 */
  private static pageCapEm(page: CebxPage, lines: LayoutLine[]): number {
    let ml: number = CebxLayout.pageMetrics(page).leftMargin;
    if (ml <= 0) {
      const hist: Map<number, number> = new Map<number, number>();
      for (let i = 0; i < lines.length; i++) {
        if (lines[i].em <= 0) {
          continue;
        }
        const k: number = Math.round(lines[i].x);
        const old: number | undefined = hist.get(k);
        hist.set(k, old === undefined ? 1 : old + 1);
      }
      let bestCnt: number = 0;
      for (const k of Array.from(hist.keys())) {
        const c: number = hist.get(k) as number;
        if (c > bestCnt) {
          bestCnt = c;
          ml = k;
        }
      }
    }
    let maxEm: number = 0;
    let cnt: number = 0;
    for (let i = 0; i < lines.length; i++) {
      const l: LayoutLine = lines[i];
      if (l.em < 20 || Math.abs(l.x - ml) > 10) {
        continue;
      }
      cnt++;
      if (l.em > maxEm) {
        maxEm = l.em;
      }
    }
    if (cnt < 4) {
      return 0;
    }
    const cap: number = Math.round(maxEm);
    return cap >= 20 && cap <= 60 ? cap : 0;
  }

  /** 逐字坐标页重排：识别标题，其余文本按“序号 / 句号”切段，跨页段落用 state.carry 续接。 */
  private static reflowPerChar(m: PageModel, lines: LayoutLine[], raw: string,
    ts: TypeSizes, state: LayoutState, hasNext: boolean): void {
    let body: string = state.carry + raw;
    state.carry = '';
    // 未被识别的页码残留（如“— 4 —”）
    body = body.replace(/^—\s*\d{1,3}\s*—/, '');
    // 联合公告版头：机关《标题》（…）文号 标题 正文
    if (m.pageNo === 1 && m.banner === '' && m.title === '') {
      const jh: JointHeader | null = CebxLayout.parseJointHeader(body);
      if (jh !== null) {
        m.banner = jh.banner;
        m.bannerSmall = true;
        m.wh = jh.wh;
        m.title = jh.title;
        body = jh.rest;
      }
    }
    // 标题：首行字号明显大于正文（如“江门市新会区“6·3”较大火灾事故调查报告”）
    if (m.title === '' && lines.length > 0 && lines[0].size > ts.body * 1.12 && body.length >= 6) {
      let cut: number = -1;
      const ym: RegExpExecArray | null = /\d{4}年/.exec(body);
      if (ym !== null && ym.index > 0 && ym.index <= 40) {
        cut = ym.index;
      }
      if (cut < 0) {
        const starts: string[] = ['根据', '依据', '按照', '现将'];
        for (let i = 0; i < starts.length; i++) {
          const p: number = body.indexOf(starts[i]);
          if (p >= 6 && p <= 40 && (cut < 0 || p < cut)) {
            cut = p;
          }
        }
      }
      if (cut < 0 && lines[0].text.length >= 6 && body.startsWith(lines[0].text)) {
        cut = lines[0].text.length;
      }
      if (cut > 0) {
        let title: string = body.substring(0, cut);
        if (title.startsWith('附件')) {
          m.attTop = '附件';
          title = title.substring(2);
        }
        m.title = title;
        body = body.substring(cut);
      }
    }
    if (body === '') {
      return;
    }
    const paras: string[] = CebxLayout.splitParagraphs(body);
    // 版记落款：末段“附件说明 / 机关 + 日期”，日期可为中文数字（二〇一一年五月二十三日）
    if (paras.length > 0) {
      const last: string = paras[paras.length - 1];
      const dm: RegExpExecArray | null =
        /(\d{4}年\d{1,2}月\d{1,2}日|[〇零一二三四五六七八九]{4}年[一二三四五六七八九十]{1,2}月[一二三四五六七八九十〇零]{1,3}日)\s*$/.exec(last);
      if (dm !== null) {
        const before: string = last.substring(0, dm.index).replace(/\s+$/, '');
        if (before === '') {
          // 日期单独成段（无机关名称落款）
          m.sigDate = dm[1];
          paras.pop();
        } else {
          const sp: number = before.lastIndexOf(' ');
          const org: string = sp >= 0 ? before.substring(sp + 1) : before;
          const head: string = sp >= 0 ? before.substring(0, sp).replace(/\s+$/, '') : '';
          if (org.length >= 3 && org.length <= 40 && (head === '' || head.startsWith('附件'))) {
            m.sigOffice = org;
            m.sigDate = dm[1];
            paras.pop();
            if (head !== '') {
              paras.push(head);
            }
          }
        }
      }
    }
    // 跨页续段：末段未以句末标点结束，带到下一页续排
    if (paras.length > 0 && hasNext) {
      const last: string = paras[paras.length - 1];
      if (!CebxLayout.isSentenceEnd(last)) {
        state.carry = last;
        paras.pop();
      }
    }
    m.paras = paras;
    m.reflow = true;
  }

  /** 按阅读顺序拼接本页文本（跳过页码、颜色/路径等非内容 token）。
   *  只把成段（≥3 个）的空格当作真空格，避免把逐字排版的字间距当成单词分隔。 */
  private static joinText(page: CebxPage, consumed: boolean[]): string {
    let s: string = '';
    let run: number = 0;
    for (let i = 0; i < page.tokens.length; i++) {
      if (consumed[i]) {
        continue;
      }
      const t: string = page.tokens[i];
      if (t === '' || !CebxLayout.isContentToken(t)) {
        continue;
      }
      if (CebxLayout.isSpaceToken(t)) {
        run++;
        continue;
      }
      if (run >= 3) {
        s += ' ';
      }
      run = 0;
      s += t;
    }
    return s;
  }

  /** 切段：序号（一、/（一）/1、/（1））前断开，句号后断开。 */
  private static splitParagraphs(text: string): string[] {
    const out: string[] = [];
    let rest: string = text;
    while (rest.length > 0) {
      const pos: number = CebxLayout.findMarker(rest);
      if (pos > 0) {
        out.push(rest.substring(0, pos));
        rest = rest.substring(pos);
        continue;
      }
      const dot: number = rest.indexOf('。');
      if (dot < 0) {
        out.push(rest);
        break;
      }
      if (dot + 1 >= rest.length) {
        out.push(rest);
        break;
      }
      out.push(rest.substring(0, dot + 1));
      rest = rest.substring(dot + 1);
    }
    const res: string[] = [];
    for (let i = 0; i < out.length; i++) {
      if (out[i] !== '') {
        CebxLayout.pushWithHeading(res, out[i]);
      }
    }
    return res;
  }

  /** 序号段的小标题单独成段：原版标题后常无标点（如“（二）直接原因情人服装店…”），
   *  按标题特征切出；剩余正文保持原段落，不再细分。 */
  private static pushWithHeading(res: string[], p: string): void {
    const he: number = CebxLayout.headingEnd(p);
    if (he > 0 && he < p.length) {
      res.push(p.substring(0, he));
      res.push(p.substring(he));
    } else {
      res.push(p);
    }
  }

  /** 段首序号段的标题结尾位置；-1 表示不是序号段或标题无法识别。 */
  private static headingEnd(p: string): number {
    if (p.length < 4 || !CebxLayout.isMarkerAt(p, 0)) {
      return -1;
    }
    // 人员类标题以“（N人）”结尾：“（一）不予追究责任人员（2人）李荣波…”
    const rp: RegExpExecArray | null = /（[0-9]{1,3}人）/.exec(p);
    if (rp !== null && rp.index >= 2 && rp.index <= 30) {
      const e: number = rp.index + rp[0].length;
      if (e < p.length) {
        return e;
      }
    }
    // 原因/性质类标题后直接接正文：“（一）起火原因分析根据…”“（四）事故性质经…”
    const kw: string[] = ['原因分析', '直接原因', '间接原因', '主要原因', '事故性质'];
    for (let i = 0; i < kw.length; i++) {
      const k: number = p.indexOf(kw[i]);
      if (k >= 2 && k <= 12) {
        let e: number = k + kw[i].length;
        if (e < p.length && p.charAt(e) === '。') {
          e++;
        }
        if (e < p.length) {
          return e;
        }
        break;
      }
    }
    // “二、事故发生经过……情况2015年6月3日…”：标题后直接接日期
    const dm: RegExpExecArray | null = /(19|20)[0-9]{2}年[0-9]{1,2}月[0-9]{1,2}日/.exec(p);
    if (dm !== null && dm.index >= 6 && dm.index <= 30) {
      return dm.index;
    }
    // 短标题句：“2、贤洲居委会……不到位。贤洲居委会未能…”
    const dot: number = p.indexOf('。');
    if (dot >= 4 && dot <= 34 && dot + 1 < p.length) {
      return dot + 1;
    }
    return -1;
  }

  private static findMarker(s: string): number {
    for (let i = 1; i < s.length; i++) {
      if (CebxLayout.isMarkerAt(s, i)) {
        return i;
      }
    }
    return -1;
  }

  /** i 处是否为段首序号：一、/（一）/1、/（1）。 */
  private static isMarkerAt(s: string, i: number): boolean {
    const c: string = s.charAt(i);
    let j: number = i;
    if (c === '（') {
      j = i + 1;
      let digits: number = 0;
      while (j < s.length && digits < 2) {
        const d: number = s.charCodeAt(j);
        if (d < 48 || d > 57) {
          break;
        }
        digits++;
        j++;
      }
      if (digits > 0) {
        return j < s.length && s.charAt(j) === '）';
      }
      let cn: number = 0;
      while (j < s.length && cn < 3 && CebxLayout.isCnNum(s.charCodeAt(j))) {
        cn++;
        j++;
      }
      return cn > 0 && j < s.length && s.charAt(j) === '）';
    }
    // 阿拉伯数字：1、~
    let digits: number = 0;
    while (j < s.length && digits < 2) {
      const d: number = s.charCodeAt(j);
      if (d < 48 || d > 57) {
        break;
      }
      digits++;
      j++;
    }
    if (digits > 0) {
      return j < s.length && s.charAt(j) === '、';
    }
    // 中文数字：一、~
    let cn: number = 0;
    while (j < s.length && cn < 3 && CebxLayout.isCnNum(s.charCodeAt(j))) {
      cn++;
      j++;
    }
    return cn > 0 && j < s.length && s.charAt(j) === '、';
  }

  private static isCnNum(c: number): boolean {
    return c === 0x4E00 || c === 0x4E8C || c === 0x4E09 || c === 0x56DB || c === 0x4E94 ||
      c === 0x516D || c === 0x4E03 || c === 0x516B || c === 0x4E5D || c === 0x5341;
  }

  private static isSentenceEnd(s: string): boolean {
    if (s === '') {
      return true;
    }
    const c: string = s.charAt(s.length - 1);
    return c === '。' || c === '！' || c === '？' || c === '…' || c === '”' || c === '》';
  }

  private static lineSize(xs: number[], styles: number[], body: number): number {
    const diffs: number[] = [];
    for (let i = 1; i < xs.length; i++) {
      const d: number = xs[i] - xs[i - 1];
      if (d > 5 && d < 250) {
        diffs.push(d);
      }
    }
    if (diffs.length === 0) {
      return body;
    }
    let size: number = CebxLayout.median(diffs) / 3.528;
    if (size < body * 0.9) {
      size = body;
    }
    let best: number = size;
    let bestDiff: number = 1e9;
    for (let i = 0; i < styles.length; i++) {
      const d: number = Math.abs(styles[i] - size);
      if (d < bestDiff && styles[i] >= body * 0.9) {
        bestDiff = d;
        best = styles[i];
      }
    }
    return best;
  }

  private static median(a: number[]): number {
    const b: number[] = a.slice();
    b.sort((x: number, y: number) => x - y);
    return b[Math.floor(b.length / 2)];
  }

  // ============================================================
  // 表格
  // ============================================================
  private static analyzeTable(m: PageModel, keep: string[], seqHeader: number, startIdx: number,
    colFrac: number[] | null, state: LayoutState): void {
    m.isTable = true;
    const rawHeader: string[] = [];
    if (seqHeader >= 0) {
      for (let i = seqHeader; i < startIdx; i++) {
        rawHeader.push(keep[i]);
      }
    }
    let head: string[] = CebxLayout.normalizeHeader(rawHeader);
    let gov: boolean = CebxLayout.isGovHeader(head);
    if (head.length === 0) {
      head = state.header.slice();
      gov = state.useGov;
      if (!gov) {
        gov = CebxLayout.isGovHeader(head);
      }
    }
    if (head.length === 0) {
      head = ['序号', '项目名称', '审批部门', '设定依据', '事项类型', '备注'];
      gov = true;
    }

    let frac: number[] | null = colFrac;
    if (frac === null && state.colFrac.length === head.length) {
      frac = state.colFrac;
    }
    if (frac === null && state.fracByCount.has(head.length)) {
      const hint: number[] | undefined = state.fracByCount.get(head.length);
      if (hint !== undefined) {
        frac = hint;
      }
    }
    let cols: number = head.length;
    if (frac !== null && gov && frac.length >= 3) {
      cols = frac.length;
    } else {
      frac = null;
    }
    head = CebxLayout.mergeHeader(head, cols);
    m.header = head;
    m.colFrac = frac === null ? [] : frac;
    if (seqHeader < 0) {
      m.tableCont = true;
    }
    state.header = head.slice();
    state.colFrac = m.colFrac.slice();
    state.useGov = gov;

    const preEnd: number = seqHeader >= 0 ? seqHeader : startIdx;
    const titleParts: string[] = [];
    const spill: string[] = [];
    for (let i = 0; i < preEnd; i++) {
      if (keep[i].startsWith('附件')) {
        m.attLine = keep[i];
      } else if (CebxLayout.hasCjk(keep[i])) {
        if (seqHeader >= 0) {
          titleParts.push(keep[i]);
        } else {
          spill.push(keep[i]);
        }
      }
    }
    m.tableHeads = titleParts;
    m.spillover = spill.join('');

    // 行：以递增的序号字段为界（避免把正文中的年份/编号误判为新行）
    const rows: string[][] = [];
    let row: string[] = [];
    let lastSeq: number = -1;
    for (let i = startIdx; i < keep.length; i++) {
      const f: string = keep[i];
      if (CebxLayout.isSeq(f) && f.length <= 3) {
        const num: number = parseInt(f);
        if (row.length === 0 || num === lastSeq + 1) {
          if (row.length > 0) {
            rows.push(row);
          }
          row = [f];
          lastSeq = num;
          continue;
        }
      }
      if (row.length > 0) {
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
      if (gov) {
        m.rows.push(CebxLayout.packGovRow(r, cols));
      } else {
        m.rows.push(CebxLayout.packExpertRow(r));
      }
    }
  }

  private static packGovRow(r: string[], cols: number): string[] {
    const cells: string[] = [];
    for (let i = 0; i < cols; i++) {
      cells.push('');
    }
    cells[0] = r[0];
    if (cols >= 2) {
      cells[1] = r[1];
    }
    let i: number = 2;
    if (cols >= 3) {
      let dept: string = '';
      while (i < r.length) {
        dept += r[i];
        i++;
        if (CebxLayout.isDeptEnd(dept)) {
          break;
        }
      }
      // “子项说明 + 部门”被并进同一字段时，按最后一个右括号拆开
      if (dept.length > 30) {
        const pos: number = dept.lastIndexOf('）');
        if (pos > 0 && pos < dept.length - 2) {
          cells[1] += dept.substring(0, pos + 1);
          dept = dept.substring(pos + 1);
        }
      }
      cells[2] = dept;
    }
    if (cols >= 5) {
      let basis: string = '';
      while (i < r.length && !CebxLayout.isTypeField(r[i])) {
        basis += r[i];
        i++;
      }
      cells[3] = basis;
      if (i < r.length) {
        cells[4] = r[i];
        i++;
      }
      // 余下各列按顺序填充，超出列数的部分并入最后一列
      let c: number = 5;
      while (i < r.length && c < cols - 1) {
        cells[c] = r[i];
        i++;
        c++;
      }
      if (i < r.length && cols > 5) {
        let extra: string = '';
        for (; i < r.length; i++) {
          if (extra !== '') {
            extra += ' ';
          }
          extra += r[i];
        }
        cells[cols - 1] = extra;
      }
    } else {
      for (let c = 3; c < cols && i < r.length; c++) {
        cells[c] = r[i];
        i++;
      }
    }
    return cells;
  }

  /** 专家表：序号 / 姓名 / 工作单位 / 从事专业 / 专家类别 */
  private static packExpertRow(r: string[]): string[] {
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
        for (let k = 3; k < r.length; k++) {
          parts.push(r[k]);
        }
      }
      dept = parts.join('');
    }
    if (cat !== '' && name.length <= 2 && unit.length <= 2 && dept.length > 2) {
      name = name + unit;
      unit = dept;
      dept = '';
    }
    return [seq, name, unit, dept, cat];
  }

  private static isGovHeader(head: string[]): boolean {
    const s: string = head.join('');
    return s.indexOf('审批部门') >= 0 || s.indexOf('设定依据') >= 0 ||
      s.indexOf('项目名称') >= 0 || s.indexOf('事项类型') >= 0;
  }

  /** 合并被拆开的表头词：审批 + 部门 -> 审批部门。 */
  private static normalizeHeader(head: string[]): string[] {
    const out: string[] = head.slice();
    const words: string[] = ['审批部门', '事项类型', '项目名称', '设定依据', '下放方式',
      '下放地区', '工作单位', '从事专业', '专家类别', '联系电话', '办公地址', '法定代表人'];
    let changed: boolean = true;
    while (changed) {
      changed = false;
      for (let i = 0; i + 1 < out.length; i++) {
        const joined: string = out[i] + out[i + 1];
        if (words.indexOf(joined) >= 0) {
          out[i] = joined;
          out.splice(i + 1, 1);
          changed = true;
          break;
        }
      }
    }
    return out;
  }

  private static mergeHeader(head: string[], cols: number): string[] {
    const out: string[] = head.slice();
    while (out.length > cols && out.length > 1) {
      let best: number = 0;
      let bestScore: number = 1e9;
      for (let i = 0; i + 1 < out.length; i++) {
        const a: string = out[i];
        const b: string = out[i + 1];
        const score: number = (a.length <= 2 ? 0 : 10) + a.length + b.length;
        if (score < bestScore) {
          bestScore = score;
          best = i;
        }
      }
      out[best] = out[best] + out[best + 1];
      out.splice(best + 1, 1);
    }
    while (out.length < cols) {
      out.push('');
    }
    return out;
  }

  /** 由版面上同一行的单元格矩形反推列宽。 */
  private static detectColumns(rects: number[][], pageW: number): number[] | null {
    const cells: number[][] = [];
    for (let i = 0; i < rects.length; i++) {
      const r: number[] = rects[i];
      if (r[2] - r[0] > 20 && r[3] - r[1] > 3) {
        cells.push(r);
      }
    }
    if (cells.length < 3) {
      return null;
    }
    const groups: number[][][] = [];
    for (let i = 0; i < cells.length; i++) {
      const r: number[] = cells[i];
      let placed: boolean = false;
      for (let g = 0; g < groups.length; g++) {
        const g0: number[] = groups[g][0];
        if (Math.abs(g0[1] - r[1]) < 3 && Math.abs(g0[3] - r[3]) < 3) {
          groups[g].push(r);
          placed = true;
          break;
        }
      }
      if (!placed) {
        groups.push([r]);
      }
    }
    let best: number[][] | null = null;
    for (let g = 0; g < groups.length; g++) {
      if (best === null || groups[g].length > best.length) {
        best = groups[g];
      }
    }
    if (best === null || best.length < 3) {
      return null;
    }
    best.sort((a: number[], b: number[]) => a[0] - b[0]);
    const bounds: number[] = [];
    for (let i = 0; i < best.length; i++) {
      const r: number[] = best[i];
      if (bounds.length === 0) {
        bounds.push(r[0]);
      } else if (r[0] > bounds[bounds.length - 1] + 8) {
        bounds.push(r[0]);
      }
      if (r[2] > bounds[bounds.length - 1] + 8) {
        bounds.push(r[2]);
      }
    }
    if (bounds.length < 3) {
      return null;
    }
    const span: number = bounds[bounds.length - 1] - bounds[0];
    if (span < pageW * 0.5) {
      return null;
    }
    const frac: number[] = [];
    for (let i = 1; i < bounds.length; i++) {
      frac.push((bounds[i] - bounds[i - 1]) / span);
    }
    if (frac.length < 3 || frac.length > 10) {
      return null;
    }
    return frac;
  }

  /** 预扫描用：仅由本页边框矩形推断列宽占比。 */
  static detectPageColumns(page: CebxPage): number[] | null {
    const rects: number[][] = [];
    for (let i = 0; i < page.tokens.length; i++) {
      const t: string = page.tokens[i];
      if (t.startsWith('S ')) {
        const r: number[] | null = CebxLayout.parseRect(t);
        if (r !== null) {
          rects.push(r);
        }
      }
    }
    return CebxLayout.detectColumns(rects, page.pageWidth);
  }

  private static analyzeProse(m: PageModel, keep: string[]): void {
    // 政府令页（版头已是 …人民政府令）没有独立标题，全部按正文处理
    if (m.pageNo === 1 && keep.length > 0 && !m.banner.endsWith('令')) {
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
    } else if (m.pageNo === 2 && keep.length > 0 && CebxLayout.isDocTitle(keep[0])) {
      // 政府令的法规标题另起一页（居中加粗）
      m.title = keep[0];
      for (let i = 1; i < keep.length; i++) {
        m.paras.push(keep[i]);
      }
    } else {
      for (let i = 0; i < keep.length; i++) {
        m.paras.push(keep[i]);
      }
    }
    // 文字运行边界（如引号前后换字库）会在池中拆出字段，拼回同一段
    m.paras = CebxLayout.joinRunSplits(m.paras);
    CebxLayout.refineParas(m);
  }

  /** 段内续接：上一字段没有收尾标点、下一字段也不是新段落特征时，拼回一段。 */
  private static joinRunSplits(paras: string[]): string[] {
    const out: string[] = [];
    for (let i = 0; i < paras.length; i++) {
      const t: string = paras[i];
      if (out.length > 0) {
        const prev: string = out[out.length - 1];
        if (!CebxLayout.isParaEnd(prev) && !CebxLayout.isHeadingPara(prev) &&
          !CebxLayout.isHeadingStart(t) && !CebxLayout.startsWithField(t)) {
          // 条文序号与内容在原版池中是“第X条”+两个半角空格值（仿宋 0.5em×2=1em），
          // 排版还原为一个全角空格，与章标题的“第一章　总则”体例一致。
          if (/^第[一二三四五六七八九十百零〇0-9]{1,4}条$/.test(prev)) {
            out[out.length - 1] = prev + '\u3000' + t;
          } else {
            out[out.length - 1] = prev + t;
          }
          continue;
        }
      }
      out.push(t);
    }
    return out;
  }

  /** 法规标题：无标点、以“办法/规定”等结尾的短句（与 p2 首行严格匹配）。 */
  private static isDocTitle(s: string): boolean {
    if (s.length < 6 || s.length > 40) {
      return false;
    }
    if (!/(办法|规定|条例|细则|规则|意见)$/.test(s)) {
      return false;
    }
    return !/[。，；：、！？（）《》“”]/.test(s);
  }

  /** 段落修补：行尾断开的数字+日期、被拆开的章标题。 */
  private static refineParas(m: PageModel): void {
    const out: string[] = [];
    for (let i = 0; i < m.paras.length; i++) {
      const t: string = m.paras[i];
      // “现予发布，自2019 / 年7月1日起施行。”——行尾空格造成的断段，接回上段
      if (out.length > 0 && /\d$/.test(out[out.length - 1]) && /^[年月日]/.test(t)) {
        out[out.length - 1] += t;
        continue;
      }
      // “第一章 / 总则”——章标题与标题文字分属两段，合并居中
      if (/^第[一二三四五六七八九十]{1,3}章$/.test(t) && i + 1 < m.paras.length &&
        /^[\u4e00-\u9fa5]{2,12}$/.test(m.paras[i + 1])) {
        out.push(t + '\u3000' + m.paras[i + 1]);
        m.chapters.push(out.length - 1);
        i++;
        continue;
      }
      // “第二章规划与规范”——章标题与标题文字粘连，补空格
      if (/^第[一二三四五六七八九十]{1,3}章[\u4e00-\u9fa5]{2,12}$/.test(t)) {
        const ci: number = t.indexOf('章');
        out.push(t.substring(0, ci + 1) + '\u3000' + t.substring(ci + 1));
        m.chapters.push(out.length - 1);
        continue;
      }
      out.push(t);
    }
    m.paras = out;
  }

  // ============================================================
  // token 判定
  // ============================================================
  private static extractPageno(tokens: string[], consumed: boolean[]): string {
    for (let i = 0; i < tokens.length; i++) {
      if (tokens[i] !== '—') {
        continue;
      }
      let j: number = i + 1;
      let digits: string = '';
      let ok: boolean = true;
      while (j < tokens.length) {
        const t: string = tokens[j];
        if (CebxLayout.isSpaceToken(t) || CebxLayout.isDecToken(t)) {
          j++;
          continue;
        }
        if (CebxLayout.isDigits(t) && t.length <= 3 && digits.length < 3) {
          digits += t;
          j++;
          continue;
        }
        if (t === '—' && digits !== '') {
          // 找到闭合破折号
          for (let p = i; p <= j; p++) {
            consumed[p] = true;
          }
          return '— ' + digits + ' —';
        }
        ok = false;
        break;
      }
      if (!ok) {
        continue;
      }
    }
    return '';
  }

  private static findBannerRun(tokens: string[]): number[] {
    let runStart: number = -1;
    let runLen: number = 0;
    for (let i = 0; i < tokens.length; i++) {
      const t: string = tokens[i];
      const single: boolean = t.length === 1 && CebxLayout.isCjk(t.charCodeAt(0));
      if (single) {
        if (runStart < 0) {
          runStart = i;
        }
        runLen++;
        continue;
      }
      if (runLen >= 4) {
        const s: string = CebxLayout.joinRange(tokens, runStart, runLen);
        if (s.indexOf('文件') >= 0 && s.endsWith('件')) {
          return [runStart, runLen];
        }
      }
      runStart = -1;
      runLen = 0;
    }
    if (runLen >= 4) {
      const s: string = CebxLayout.joinRange(tokens, runStart, runLen);
      if (s.indexOf('文件') >= 0 && s.endsWith('件')) {
        return [runStart, runLen];
      }
    }
    return [-1, 0];
  }

  private static joinRange(tokens: string[], start: number, len: number): string {
    let s: string = '';
    for (let i = start; i < start + len && i < tokens.length; i++) {
      s += tokens[i];
    }
    return s;
  }

  private static parseRect(t: string): number[] | null {
    const nums: number[] = [];
    let i: number = 2;
    while (i < t.length) {
      const c: number = t.charCodeAt(i);
      if ((c >= 48 && c <= 57) || c === 45 || c === 46) {
        let j: number = i;
        while (j < t.length) {
          const d: number = t.charCodeAt(j);
          if ((d >= 48 && d <= 57) || d === 45 || d === 46) {
            j++;
          } else {
            break;
          }
        }
        const v: number = parseFloat(t.substring(i, j));
        if (Number.isFinite(v)) {
          nums.push(v);
        }
        i = j;
      } else {
        i++;
      }
    }
    if (nums.length < 8) {
      return null;
    }
    let x0: number = 1e9;
    let x1: number = -1e9;
    let y0: number = 1e9;
    let y1: number = -1e9;
    for (let k = 0; k + 1 < nums.length; k += 2) {
      const x: number = nums[k];
      const y: number = nums[k + 1];
      if (x < x0) {
        x0 = x;
      }
      if (x > x1) {
        x1 = x;
      }
      if (y < y0) {
        y0 = y;
      }
      if (y > y1) {
        y1 = y;
      }
    }
    return [x0, y0, x1, y1];
  }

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

  private static isDecToken(t: string): boolean {
    return /^\d+\.\d+$/.test(t);
  }

  private static isImageToken(t: string): boolean {
    const low: string = t.toLowerCase();
    return low.endsWith('.jpg') || low.endsWith('.jpeg') || low.endsWith('.png') ||
      low.endsWith('.bmp') || low.endsWith('.gif') || low.endsWith('.tif') || low.endsWith('.tiff');
  }

  /** 标记编码残留：连续重复的短大写串（LMD/LMD…、XYZ…）与纯坐标数字串。 */
  private static markJunkTokens(tokens: string[]): boolean[] {
    const junk: boolean[] = [];
    for (let i = 0; i < tokens.length; i++) {
      junk.push(false);
    }
    for (let i = 0; i < tokens.length; i++) {
      const t: string = tokens[i];
      // 纯坐标数字串（形如 "-1071.091 -326.73"）跳过；纯空格值不是坐标残留，
      // 它可能是“第X条”与正文之间的分隔（本应拆字段），不能在这里吞掉。
      if (t.length > 1 && t.indexOf(' ') >= 0 && !CebxLayout.isSpaceToken(t) &&
        /^[-0-9.\s]+$/.test(t)) {
        junk[i] = true;
        continue;
      }
      if (/^[A-Z]{2,5}$/.test(t)) {
        let n: number = 1;
        while (i + n < tokens.length && tokens[i + n] === t) {
          n++;
        }
        if (n >= 3) {
          for (let k = 0; k < n; k++) {
            junk[i + k] = true;
          }
          i += n - 1;
        }
      }
    }
    return junk;
  }

  private static isContentToken(t: string): boolean {
    if (t.length === 0) {
      return false;
    }
    if (t.startsWith('[AR') || t.startsWith('[R')) {
      return false; // 颜色算子
    }
    if (t.startsWith('[') && t.indexOf(']') > 0 && /^\[[0-9.\-\s]+\]$/.test(t)) {
      return false; // 变换矩阵，如 [1 0 0 1 -1071.091 -326.73]
    }
    if (t.startsWith('/') || t.indexOf('/Res/') >= 0) {
      return false; // 资源路径
    }
    if (t.length >= 8 && /^[A-Z]+$/.test(t)) {
      return false; // 字形/编码残留（LMDLMD…）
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

  private static isSeq(s: string): boolean {
    return CebxLayout.isDigits(s) && s.length >= 1 && s.length <= 4;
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

  private static isCjk(c: number): boolean {
    return c >= 0x4E00 && c <= 0x9FA5;
  }

  private static hasCjk(s: string): boolean {
    for (let i = 0; i < s.length; i++) {
      if (CebxLayout.isCjk(s.charCodeAt(i))) {
        return true;
      }
    }
    return false;
  }

  private static isAllCjk(s: string): boolean {
    for (let i = 0; i < s.length; i++) {
      if (!CebxLayout.isCjk(s.charCodeAt(i))) {
        return false;
      }
    }
    return s.length > 0;
  }

  private static isDeptEnd(s: string): boolean {
    const suffix: string[] = ['局', '委', '办', '厅', '部', '署', '处', '院', '站', '所', '队',
      '政府', '中心', '公司', '学校', '医院', '管委会', '办公室', '管理局', '管理处'];
    for (let i = 0; i < suffix.length; i++) {
      if (s.endsWith(suffix[i])) {
        return true;
      }
    }
    return false;
  }

  private static isTypeField(s: string): boolean {
    if (s.length > 8) {
      return false;
    }
    const words: string[] = ['许可', '审批', '处罚', '强制', '确认', '征收', '给付', '裁决',
      '备案', '核准', '登记', '检查', '奖励', '服务', '其他', '内部管理'];
    for (let i = 0; i < words.length; i++) {
      if (s === words[i] || (s.startsWith(words[i]) && s.length <= 6)) {
        return true;
      }
    }
    return s.endsWith('类') && s.length <= 4;
  }

  private static isYinFaDate(s: string): boolean {
    return /^\d{4}年\d{1,2}月\d{1,2}日印发$/.test(s);
  }

  private static isSigDate(s: string): boolean {
    return /^\d{4}年\d{1,2}月\d{1,2}日$/.test(s) ||
      /^[〇零一二三四五六七八九]{4}年[一二三四五六七八九十]{1,2}月[一二三四五六七八九十〇零]{1,3}日$/.test(s);
  }

  /** 联合公告版头：国家…局、农业部《关于…的公告》（联合公告2011年第72号）2011年第72号 关于…的公告 正文。
   *  仅在正文开头严格匹配（机关名以 局/部/委/办/厅/署/院/会 结尾，标题需二次出现），避免误吞普通标题。 */
  private static parseJointHeader(text: string): JointHeader | null {
    const s: string = text.replace(/^\s+/, '');
    const hm: RegExpExecArray | null = /^([\u4e00-\u9fa5、]{3,40})《([^》]{6,80})》/.exec(s);
    if (hm === null) {
      return null;
    }
    const org: string = hm[1];
    const title: string = hm[2];
    if (!CebxLayout.isOrgName(org)) {
      return null;
    }
    let rest: string = s.substring(hm[0].length);
    let wh: string = '';
    const pm: RegExpExecArray | null = /^[（(][^）)]{1,40}[）)]/.exec(rest);
    if (pm !== null) {
      rest = rest.substring(pm[0].length);
    }
    const wm: RegExpExecArray | null = /^(\d{4}年第\d{1,4}号)/.exec(rest);
    if (wm !== null) {
      wh = wm[1];
      rest = rest.substring(wm[1].length);
    } else if (pm !== null) {
      const im: RegExpExecArray | null = /(\d{4}年第\d{1,4}号)/.exec(pm[0]);
      if (im !== null) {
        wh = im[1];
      }
    }
    rest = rest.replace(/^\s+/, '');
    // 标题需在文号后二次出现，否则不是版头格式
    if (!rest.startsWith(title)) {
      return null;
    }
    rest = rest.substring(title.length).replace(/^[\s）】」』”]*/, '');
    const jh: JointHeader = new JointHeader();
    jh.banner = org;
    jh.wh = wh;
    jh.title = title;
    jh.rest = rest;
    return jh;
  }

  private static isOrgName(s: string): boolean {
    const parts: string[] = s.split('、');
    for (let i = 0; i < parts.length; i++) {
      const p: string = parts[i];
      if (p.length < 2) {
        return false;
      }
      if ('局部委办厅署院会'.indexOf(p.charAt(p.length - 1)) < 0) {
        return false;
      }
    }
    return true;
  }
}
