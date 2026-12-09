import { CebxDocument, CebxPage } from './CebxDocument';
import { CebxLayout, PageMetrics } from './CebxLayout';
import { CebxPdf } from './CebxPdf';
import { Bytes } from './Bytes';

/**
 * CEBX 引擎门面 —— 对应反编译源码 com.founder.cebxkit 的包装层。
 *
 * 原版 CEBXFileWrapper / CEBXDocWrapper / CEBXPageWrapper 是 JNI 壳：
 * 格式解析与页面渲染在 native（libxekepubdpktxt.so）中完成，Java 只负责
 * 驱动。本工程用纯 ArkTS 重新实现同一套调用序列与数据模型：
 *
 *   Java:  fileWrapper.Init(); fileWrapper.Open(path);
 *          doc = fileWrapper.OpenDoc(0);
 *          doc.GetPageCount() / doc.GetPageBox(...) / doc.RenderPage(...)
 *   ArkTS: file = CEBXFileWrapper.open(bytes);
 *          doc = file.openDoc(0);
 *          doc.getPageCount() / doc.getPageBox(...) / doc.renderToPdf()
 *
 * 容器与结构流解析见 XdaPackage / CebxDocument / SxcReader，
 * 版式分析与 PDF 输出见 CebxLayout / CebxPdf。
 */

/** 对应 com.founder.commondef.CommonRect（CEBX 页面坐标单位为 1/10 mm）。 */
export class CommonRect {
  left: number = 0;
  top: number = 0;
  right: number = 0;
  bottom: number = 0;

  set(l: number, t: number, r: number, b: number): void {
    this.left = l;
    this.top = t;
    this.right = r;
    this.bottom = b;
  }

  width(): number {
    return this.right - this.left;
  }

  height(): number {
    return this.bottom - this.top;
  }
}

/** 对应 com.founder.commondef.CommonDocInfo（字段名与 Java 侧一致）。 */
export class CommonDocInfo {
  docID: string = '';
  title: string = '';
  author: string = '';
  publisher: string = '';
  language: string = '';
  version: string = '';
  creationDate: string = '';
  modDate: string = '';
  description: string = '';
}

/** 对应 CEBXDocWrapper 的 XEK_PAGEBOX_* 常量。 */
export class XekPageBox {
  static readonly PHYSICAL: number = 0;
  static readonly APPLICATION: number = 1;
  static readonly CONTENT: number = 2;
  static readonly BLEED: number = 3;
}

/**
 * 对应 CEBXPageWrapper：单页句柄。
 * 原版的文本提取（GetTextContentEx）由 native 完成，这里从 PageRes 值池
 * 按阅读顺序拼接出同样的纯文本。
 */
export class CEBXPageWrapper {
  private doc: CebxDocument;
  private page: CebxPage;

  constructor(doc: CebxDocument, page: CebxPage) {
    this.doc = doc;
    this.page = page;
  }

  getPageNumber(): number {
    return this.page.number;
  }

  /** 页面物理尺寸，单位 1/10 mm。 */
  getPageWidth(): number {
    return this.page.pageWidth;
  }

  getPageHeight(): number {
    return this.page.pageHeight;
  }

  /** 对应 GetTextContentEx：本页按阅读顺序的文本（跳过颜色/路径/坐标算子）。 */
  getTextContent(): string {
    let s: string = '';
    let spaceRun: number = 0;
    const tokens: string[] = this.page.tokens;
    for (let i = 0; i < tokens.length; i++) {
      const t: string = tokens[i];
      if (t === '' || t.startsWith('[') || t.startsWith('/') || t.startsWith('S ') ||
        t === 'Res' || t === 'Even-Odd' || /^\d+\.\d+$/.test(t)) {
        continue;
      }
      if (/^ +$/.test(t)) {
        spaceRun++;
        continue;
      }
      if (spaceRun >= 3 && s !== '') {
        s += ' ';
      }
      spaceRun = 0;
      s += t;
    }
    return s;
  }
}

/** 对应 CEBXDocWrapper：文档句柄（页数、页框、文档单位、渲染出口）。 */
export class CEBXDocWrapper {
  private doc: CebxDocument;
  private fileVersion: string;

  constructor(doc: CebxDocument, fileVersion: string) {
    this.doc = doc;
    this.fileVersion = fileVersion;
  }

  /** 对应 GetPageCount。 */
  getPageCount(): number {
    return this.doc.pages.length;
  }

  /**
   * 对应 GetDocUnit：每个文档单位的毫米数。
   * CEBX 页面坐标以 1/10 mm 存储，即 1 单位 = 0.1 mm。
   */
  getDocUnit(): number {
    return 0.1;
  }

  /** 对应 GetPage(int pagenum)：页号从 1 开始。 */
  getPage(pagenum: number): CEBXPageWrapper | null {
    if (pagenum < 1 || pagenum > this.doc.pages.length) {
      return null;
    }
    return new CEBXPageWrapper(this.doc, this.doc.pages[pagenum - 1]);
  }

  /**
   * 对应 GetPageBox(long pagenum, int boxType, CommonRect out)。
   * CONTENT（版心）由 PageRes 值池还原：左右为正文行首边距，上下为行网格
   * 首末行外扩一个行距；未命中行网格的页面（版头页等）退回物理页框。
   */
  getPageBox(pagenum: number, boxType: number, out: CommonRect): boolean {
    if (pagenum < 1 || pagenum > this.doc.pages.length) {
      return false;
    }
    const page: CebxPage = this.doc.pages[pagenum - 1];
    if (boxType === XekPageBox.CONTENT) {
      const pm: PageMetrics = CebxLayout.pageMetrics(page);
      if (pm.leftMargin > 0 && pm.hasLineGrid()) {
        out.set(pm.leftMargin, pm.lineTop - pm.linePitch,
          page.pageWidth - pm.leftMargin, pm.lineBottom + pm.linePitch);
        return true;
      }
    }
    out.set(0, 0, page.pageWidth, page.pageHeight);
    return true;
  }

  /** 对应 GetDocInfo：元数据。原版由 native 回填，这里给出可推导的字段。 */
  getDocInfo(out: CommonDocInfo): void {
    out.version = this.fileVersion;
  }

  /**
   * 对应 RenderPage 系列：把整篇文档渲染成 PDF 字节，
   * 由 pdf.js 查看页逐页显示（与原版逐页 Bitmap 输出等价的交付物）。
   */
  renderToPdf(): Uint8Array {
    return CebxPdf.convert(this.doc);
  }
}

/** 对应 CEBXFileWrapper：文件级入口（Init + Open + OpenDoc）。 */
export class CEBXFileWrapper {
  private doc: CebxDocument;
  private version: number = 0;
  private fileNameCount: number = 0;

  private constructor(doc: CebxDocument, version: number) {
    this.doc = doc;
    this.version = version;
    this.fileNameCount = doc.fileNames.length;
  }

  /** 对应 CEBXFileWrapper.Init + Open：打开 @XDA 容器并解出虚拟文件表。 */
  static open(data: Uint8Array): CEBXFileWrapper {
    if (!CebxDocument.isCebx(data)) {
      throw new Error('不是 CEBX(@XDA) 文件');
    }
    const version: number = Bytes.u32le(data, 4);
    const doc: CebxDocument = CebxDocument.open(data);
    return new CEBXFileWrapper(doc, version);
  }

  /** 对应 GetDocumentCount：一个 CEBX 文件只含一个文档。 */
  getDocumentCount(): number {
    return 1;
  }

  /**
   * 对应 GetFileVersion：返回 '@XDA' 头 4 字节版本字段的原始值。
   * 现有样例该字段均为 0（真实版本号在引擎内部文档结构中，未随容器头暴露）。
   */
  getFileVersion(): string {
    return this.version.toString();
  }

  /** 容器内解出的虚拟文件数（Document.xml、Page_N/*、资源图等）。 */
  getInternalFileCount(): number {
    return this.fileNameCount;
  }

  /** 对应 OpenDoc(int index)：index 恒为 0。 */
  openDoc(index: number): CEBXDocWrapper | null {
    if (index !== 0) {
      return null;
    }
    return new CEBXDocWrapper(this.doc, this.getFileVersion());
  }

  /** 对应 Close：释放解析结果。 */
  close(): void {
    this.doc.files.clear();
  }
}
