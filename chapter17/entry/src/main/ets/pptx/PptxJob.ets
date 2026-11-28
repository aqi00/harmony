import { ZipPackage } from './ZipPackage';
import { PptxParser } from './PptxParser';
import { PptxToHtml } from './PptxToHtml';
import { PptxDoc } from './PpTypes';
import { FileUtil } from './FileUtil';

/** 这些容器格式 Web 组件解不了，直接跳过，让形状退化成纯色块而不是碎图标。 */
const UNDRAWABLE: string[] = ['.emf', '.wmf', '.xmf', '.3mf', '.wdp'];

/**
 * 一次「pptx → HTML」会话（平台相关部分集中在这里）。
 *
 * ZIP 解压与解析只做一次，模型常驻内存；翻页只重新生成一页 HTML，
 * 所以几十页、上百张配图的 deck 也不会一次性把几 MB 文档塞进 Web 组件。
 */
export class PptxJob {
  private doc: PptxDoc;
  private imageUrls: Map<string, string>;
  private slideIndex: number = 0;

  constructor(doc: PptxDoc, imageUrls: Map<string, string>) {
    this.doc = doc;
    this.imageUrls = imageUrls;
  }

  /** 解析失败会抛异常，由调用方提示用户。 */
  static async open(pptxPath: string, imagesDir: string): Promise<PptxJob> {
    const pkg = await ZipPackage.open(pptxPath);
    const doc = await PptxParser.parse(pkg);
    const urls = await PptxJob.extractImages(pkg, doc, imagesDir);
    return new PptxJob(doc, urls);
  }

  slideCount(): number {
    return this.doc.slides.length;
  }

  currentSlide(): number {
    return this.slideIndex;
  }

  docTitle(): string {
    return this.doc.title;
  }

  /** 每页标题，供目录与状态栏使用。 */
  slideTitles(): string[] {
    const out: string[] = [];
    for (let i = 0; i < this.doc.slides.length; i++) out.push(this.doc.slides[i].title);
    return out;
  }

  /** 当前页的 HTML；下标越界时由渲染层夹到有效范围。 */
  html(): string {
    const urls = this.imageUrls;
    return PptxToHtml.renderSlide(this.doc, (part: string): string => {
      const url = urls.get(part);
      return url === undefined ? '' : url;
    }, this.slideIndex);
  }

  showSlide(index: number): string {
    this.slideIndex = PptxJob.clamp(index, this.slideCount());
    return this.html();
  }

  private static clamp(v: number, size: number): number {
    let n = Math.floor(v);
    if (Number.isNaN(n) || n < 0) n = 0;
    if (size > 0 && n >= size) n = size - 1;
    return n;
  }

  /** 把 ppt/media 下的图片写到沙箱目录，返回 部件名 → file:// URL。 */
  private static async extractImages(pkg: ZipPackage, doc: PptxDoc,
    imagesDir: string): Promise<Map<string, string>> {
    const urls: Map<string, string> = new Map<string, string>();
    if (imagesDir.length === 0) return urls;
    FileUtil.ensureDir(imagesDir);
    const used: Map<string, boolean> = new Map<string, boolean>();

    for (let i = 0; i < doc.imageParts.length; i++) {
      const part = doc.imageParts[i];
      if (part.length === 0 || urls.has(part)) continue;
      if (PptxJob.undrawable(part)) continue;
      if (!pkg.has(part)) continue;
      const bytes = await pkg.getBinary(part);
      if (bytes === null) continue;

      const fileName = PptxJob.fileName(part, used);
      try {
        FileUtil.writeBytes(imagesDir + '/' + fileName, bytes);
      } catch (e) {
        console.info('PptxJob write image failed', fileName, String(e));
        continue;
      }
      used.set(fileName, true);
      urls.set(part, 'file://' + imagesDir + '/' + fileName);
    }
    console.info('PptxJob images extracted =', urls.size);
    return urls;
  }

  /**
   * 落盘文件名。
   * 浏览器只认扩展名，而 pptx 里常见 .jfif（甚至无扩展名）的 JPEG，
   * 直接沿用会显示不出来，所以统一归一化成常规扩展名。
   */
  private static fileName(part: string, used: Map<string, boolean>): string {
    const base = FileUtil.baseName(part);
    const dot = base.lastIndexOf('.');
    const stem = dot > 0 ? base.substring(0, dot) : base;
    const ext = dot > 0 ? base.substring(dot + 1).toLowerCase() : '';
    let name = base;
    if (ext === 'jfif' || ext === 'jpe' || ext === 'jif' || ext === 'jpeg') name = stem + '.jpg';
    else if (ext === 'tif' || ext === 'tiff') name = stem + '.tif';
    else if (ext.length === 0) name = stem + '.png';

    if (used.get(name) === true) {
      const at = name.lastIndexOf('.');
      name = name.substring(0, at) + '_' + used.size + name.substring(at);
    }
    return name;
  }

  private static undrawable(part: string): boolean {
    const lower = part.toLowerCase();
    for (let i = 0; i < UNDRAWABLE.length; i++) {
      if (lower.endsWith(UNDRAWABLE[i])) return true;
    }
    return false;
  }
}
