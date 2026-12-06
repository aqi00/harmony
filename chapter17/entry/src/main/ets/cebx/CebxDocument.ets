import { Bytes } from '../ceb/Bytes';
import { SxcReader, SxcStream } from './SxcReader';
import { XdaPackage } from './XdaPackage';

/** 一页 CEBX 的原始数据。 */
export class CebxPage {
  number: number = 0;
  /** 本页实际页面尺寸（1/10 mm）；CEBX 允许逐页不同（如横向表格页） */
  pageWidth: number = 2100.016;
  pageHeight: number = 2970.001;
  /** PageRes 值池 token（含空格、颜色、路径串等，原样保留） */
  tokens: string[] = [];
  /** 双精度池（字号在前，坐标在后） */
  sizes: number[] = [];
}

/**
 * CEBX 文档模型：解出 @XDA 虚拟文件表，定位 Document.xml 取页数/页面尺寸，
 * 再逐页解出 PageRes_1.xml 的值池 token 与双精度池。
 *
 * 注：CEBX 是按对象的绝对定位排版，对象->坐标的映射在未公开的 sec0 结构流里，
 * 这里不做版面还原，只提取“流式阅读”所需的文本序列与字号，由渲染器重排。
 */
export class CebxDocument {
  pageWidth: number = 2100.016;
  pageHeight: number = 2970.001;
  pages: CebxPage[] = [];
  files: Map<string, Uint8Array> = new Map<string, Uint8Array>();
  fileNames: string[] = [];

  static isCebx(data: Uint8Array): boolean {
    return XdaPackage.isXda(data);
  }

  static open(data: Uint8Array): CebxDocument {
    const pkg: XdaPackage = XdaPackage.parse(data);
    const doc: CebxDocument = new CebxDocument();
    doc.files = pkg.files;
    doc.fileNames = pkg.fileNames;

    const docXml: Uint8Array | null = pkg.find('/Document.xml');
    if (docXml === null) {
      throw new Error('CEBX 缺少 Document.xml');
    }

    // 页数 = Document.xml 中 'Page_N/Content.xml' 的最大 N；页面尺寸取 '0 0 W H'
    let pageCount: number = 0;
    let boxSeen: boolean = false;
    const streams: SxcStream[] = SxcReader.streams(docXml);
    for (let i = 0; i < streams.length; i++) {
      const text: string = Bytes.utf8Decode(streams[i].data);
      const parts: string[] = text.split('\u0000');
      for (let j = 0; j < parts.length; j++) {
        const part: string = parts[j];
        if (part.startsWith('Page_') && part.endsWith('/Content.xml')) {
          const n: number = parseInt(part.substring(5, part.length - 12));
          if (n > pageCount) {
            pageCount = n;
          }
        } else if (!boxSeen && part.startsWith('0 0 ')) {
          const seg: string[] = part.split(' ');
          if (seg.length === 4) {
            const w: number = parseFloat(seg[2]);
            const h: number = parseFloat(seg[3]);
            if (w > 100 && h > 100) {
              doc.pageWidth = w;
              doc.pageHeight = h;
              boxSeen = true;
            }
          }
        }
      }
    }

    for (let n = 1; n <= pageCount; n++) {
      const page: CebxPage = new CebxPage();
      page.number = n;
      page.pageWidth = doc.pageWidth;
      page.pageHeight = doc.pageHeight;
      const key: string | null = CebxDocument.findPageResKey(doc, n);
      if (key !== null) {
        const bytes: Uint8Array | undefined = doc.files.get(key);
        if (bytes !== undefined) {
          CebxDocument.parsePage(bytes, page);
        }
      }
      const box: number[] | null = CebxDocument.readPageBox(doc, n);
      if (box !== null) {
        page.pageWidth = box[0];
        page.pageHeight = box[1];
      }
      doc.pages.push(page);
    }
    return doc;
  }

  /** 从 Page_N/Content.xml 的布局流里读取该页页面尺寸（'0 0 W H'，1/10 mm）。 */
  private static readPageBox(doc: CebxDocument, n: number): number[] | null {
    const want: string = '/Page_' + n + '/Content.xml';
    let bytes: Uint8Array | undefined = undefined;
    for (let i = 0; i < doc.fileNames.length; i++) {
      if (doc.fileNames[i].endsWith(want)) {
        bytes = doc.files.get(doc.fileNames[i]);
        break;
      }
    }
    if (bytes === undefined) {
      return null;
    }
    const streams: SxcStream[] = SxcReader.streams(bytes);
    for (let i = 0; i < streams.length; i++) {
      const parts: string[] = Bytes.utf8Decode(streams[i].data).split('\u0000');
      for (let j = 0; j < parts.length; j++) {
        const part: string = parts[j];
        if (part.startsWith('0 0 ')) {
          const seg: string[] = part.split(' ');
          if (seg.length === 4) {
            const w: number = parseFloat(seg[2]);
            const h: number = parseFloat(seg[3]);
            if (w > 100 && h > 100) {
              return [w, h];
            }
          }
        }
      }
    }
    return null;
  }

  /** 按文件名后缀查内容（如 'Image_33_ImageFile.jpg' 或 '/Doc_1/Page_1/Res/...'）。 */
  findFileBySuffix(suffix: string): Uint8Array | null {
    const abs: string = suffix.startsWith('/') ? suffix : '/' + suffix;
    for (let i = 0; i < this.fileNames.length; i++) {
      const name: string = this.fileNames[i];
      if (name === suffix || name.endsWith(abs)) {
        const v: Uint8Array | undefined = this.files.get(name);
        if (v !== undefined) {
          return v;
        }
      }
    }
    return null;
  }

  private static findPageResKey(doc: CebxDocument, n: number): string | null {
    const want: string = '/Page_' + n + '/PageRes_1.xml';
    for (let i = 0; i < doc.fileNames.length; i++) {
      if (doc.fileNames[i].endsWith(want)) {
        return doc.fileNames[i];
      }
    }
    return null;
  }

  private static parsePage(bytes: Uint8Array, page: CebxPage): void {
    const streams: SxcStream[] = SxcReader.streams(bytes);
    let pool: Uint8Array | null = null;
    let dbl: Uint8Array | null = null;
    for (let i = 0; i < streams.length; i++) {
      const d: Uint8Array = streams[i].data;
      if (pool === null && CebxDocument.isPool(d)) {
        pool = d;
        continue;
      }
      if (dbl === null && CebxDocument.isDoubles(d)) {
        dbl = d;
      }
    }
    if (pool !== null) {
      page.tokens = Bytes.utf8Decode(pool).split('\u0000');
    }
    if (dbl !== null) {
      const view: DataView = new DataView(dbl.buffer, dbl.byteOffset, dbl.byteLength);
      const count: number = Math.floor(dbl.length / 8);
      for (let i = 0; i < count; i++) {
        page.sizes.push(view.getFloat64(i * 8, true));
      }
    }
  }

  /** 文本池头部含 '[AR'（颜色算子）或 'Res\\0'。 */
  private static isPool(d: Uint8Array): boolean {
    const headLen: number = Math.min(400, d.length);
    for (let i = 0; i + 2 < headLen; i++) {
      if (d[i] === 0x5B && d[i + 1] === 0x41 && d[i + 2] === 0x52) {
        return true;
      }
    }
    for (let i = 0; i + 3 < headLen; i++) {
      if (d[i] === 0x52 && d[i + 1] === 0x65 && d[i + 2] === 0x73 && d[i + 3] === 0x00) {
        return true;
      }
    }
    return false;
  }

  /** 双精度池：8 字节对齐，采样值有限且不是 uint32 误读出的非正规数。 */
  private static isDoubles(d: Uint8Array): boolean {
    if (d.length < 8 || d.length % 8 !== 0) {
      return false;
    }
    const view: DataView = new DataView(d.buffer, d.byteOffset, d.byteLength);
    const count: number = d.length / 8;
    const sample: number = Math.min(count, 400);
    let nonzero: number = 0;
    for (let i = 0; i < sample; i++) {
      const v: number = view.getFloat64(i * 8, true);
      if (!Number.isFinite(v)) {
        return false;
      }
      if (v === 0) {
        continue;
      }
      const a: number = Math.abs(v);
      if (a < 1e-6 || a > 1e6) {
        return false;
      }
      nonzero++;
    }
    return nonzero > 0;
  }
}
