import { ZipPackage } from './ZipPackage';
import { XlsxParser } from './XlsxParser';
import { XlsxToHtml } from './XlsxToHtml';
import { XlsxDoc } from './XlsxModel';
import { FileUtil } from './FileUtil';

/**
 * 一次「xlsx → HTML」会话（平台相关部分集中在这里）。
 *
 * ZIP 解压与解析只做一次，模型常驻内存；切工作表、翻页都只重新生成一小段 HTML，
 * 所以万行大表也不会像一次性渲染那样把几 MB 文档塞进 Web 组件。
 */
export class XlsxJob {
  private doc: XlsxDoc;
  private imageUrls: Map<string, string>;
  private sheetIndex: number = 0;
  private pageIndex: number = 0;

  constructor(doc: XlsxDoc, imageUrls: Map<string, string>) {
    this.doc = doc;
    this.imageUrls = imageUrls;
  }

  /** 解析失败会抛异常，由调用方提示用户。 */
  static async open(xlsxPath: string, imagesDir: string): Promise<XlsxJob> {
    const pkg = await ZipPackage.open(xlsxPath);
    const doc = await XlsxParser.parse(pkg);
    const urls = await XlsxJob.extractImages(pkg, doc, imagesDir);
    return new XlsxJob(doc, urls);
  }

  sheetNames(): string[] {
    const names: string[] = [];
    for (let i = 0; i < this.doc.sheets.length; i++) names.push(this.doc.sheets[i].name);
    return names;
  }

  sheetCount(): number {
    return this.doc.sheets.length;
  }

  currentSheet(): number {
    return this.sheetIndex;
  }

  currentPage(): number {
    return this.pageIndex;
  }

  /** 当前状态的 HTML；下标越界时由渲染层夹到有效范围。 */
  html(): string {
    const urls = this.imageUrls;
    return XlsxToHtml.renderPage(this.doc, (part: string): string => {
      const url = urls.get(part);
      return url === undefined ? '' : url;
    }, this.sheetIndex, this.pageIndex);
  }

  /** 换工作表：回到该表第一页。 */
  showSheet(index: number): string {
    this.sheetIndex = XlsxJob.clamp(index, this.sheetCount());
    this.pageIndex = 0;
    return this.html();
  }

  showPage(index: number): string {
    const sheet = this.sheetIndex < this.sheetCount() ? this.doc.sheets[this.sheetIndex] : null;
    const pages = sheet === null ? 1 : XlsxToHtml.pageCount(sheet);
    this.pageIndex = XlsxJob.clamp(index, pages);
    return this.html();
  }

  private static clamp(v: number, size: number): number {
    let n = Math.floor(v);
    if (Number.isNaN(n) || n < 0) n = 0;
    if (size > 0 && n >= size) n = size - 1;
    return n;
  }

  /** 把 xl/media 下的图片写到沙箱目录，返回 部件名 → file:// URL。 */
  private static async extractImages(pkg: ZipPackage, doc: XlsxDoc,
    imagesDir: string): Promise<Map<string, string>> {
    const urls: Map<string, string> = new Map<string, string>();
    if (imagesDir.length === 0) return urls;
    FileUtil.ensureDir(imagesDir);
    const used: Map<string, boolean> = new Map<string, boolean>();

    for (let s = 0; s < doc.sheets.length; s++) {
      const images = doc.sheets[s].images;
      for (let i = 0; i < images.length; i++) {
        const part = images[i].part;
        if (part.length === 0 || urls.has(part)) continue;
        if (!pkg.has(part)) continue;
        const bytes = await pkg.getBinary(part);
        if (bytes === null) continue;

        let fileName = FileUtil.baseName(part);
        if (used.get(fileName) === true) {
          // 不同目录下的同名图片，加序号区分
          fileName = s + '_' + fileName;
        }
        used.set(fileName, true);
        try {
          FileUtil.writeBytes(imagesDir + '/' + fileName, bytes);
        } catch (e) {
          console.info('XlsxJob write image failed', fileName, String(e));
          continue;
        }
        urls.set(part, 'file://' + imagesDir + '/' + fileName);
      }
    }
    console.info('XlsxJob images extracted =', urls.size);
    return urls;
  }
}
