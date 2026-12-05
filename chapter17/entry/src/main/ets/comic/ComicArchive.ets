import { ArchiveEntry, ArchiveReader, ArchiveUtil } from './Archive';
import { ZipReader } from './ZipReader';
import { TarReader } from './TarReader';
import { SevenZipReader } from './SevenZipReader';
import { RarReader } from './RarReader';

/**
 * 漫画归档统一入口：按文件头自动识别 CBZ/CBR/CB7/CBT，
 * 并暴露"页列表 + 按页取图"的最小接口。
 */
export class ComicArchive {
  format: string = '';
  private reader: ArchiveReader | null = null;
  private pages: ArchiveEntry[] = [];

  static open(data: Uint8Array, ext: string): ComicArchive {
    const book = new ComicArchive();
    const format = ComicArchive.detectFormat(data, ext);
    book.format = format;
    if (format === 'CBZ') {
      book.reader = new ZipReader(data);
    } else if (format === 'CBR') {
      book.reader = new RarReader(data);
    } else if (format === 'CB7') {
      book.reader = new SevenZipReader(data);
    } else if (format === 'CBT') {
      book.reader = new TarReader(data);
    } else {
      throw new Error('无法识别的归档格式');
    }
    book.pages = ArchiveUtil.imageEntries(book.reader.getEntries());
    if (book.pages.length === 0) {
      throw new Error('归档内没有找到图片');
    }
    return book;
  }

  /** 优先用文件头判断，其次用扩展名 */
  static detectFormat(data: Uint8Array, ext: string): string {
    if (data.length >= 8) {
      if (data[0] === 0x50 && data[1] === 0x4B) {
        return 'CBZ';
      }
      if (data[0] === 0x52 && data[1] === 0x61 && data[2] === 0x72 && data[3] === 0x21) {
        return 'CBR';
      }
      if (data[0] === 0x37 && data[1] === 0x7A && data[2] === 0xBC && data[3] === 0xAF) {
        return 'CB7';
      }
      if (data.length >= 265) {
        const u = data[257];
        const s = data[258];
        const t = data[259];
        const a = data[260];
        const r = data[261];
        if (u === 0x75 && s === 0x73 && t === 0x74 && a === 0x61 && r === 0x72) {
          return 'CBT';
        }
      }
    }
    const upper = ext.toUpperCase();
    if (upper === 'CBZ' || upper === 'CBR' || upper === 'CB7' || upper === 'CBT') {
      return upper;
    }
    // 兜底：按扩展名猜测常见压缩格式
    if (upper === 'ZIP') {
      return 'CBZ';
    }
    if (upper === 'RAR') {
      return 'CBR';
    }
    if (upper === '7Z') {
      return 'CB7';
    }
    if (upper === 'TAR') {
      return 'CBT';
    }
    return 'CBZ';
  }

  getPageCount(): number {
    return this.pages.length;
  }

  getPageName(index: number): string {
    if (index < 0 || index >= this.pages.length) {
      return '';
    }
    return this.pages[index].name;
  }

  getPageSize(index: number): number {
    if (index < 0 || index >= this.pages.length) {
      return 0;
    }
    return this.pages[index].size;
  }

  readPage(index: number): Uint8Array {
    if (this.reader === null) {
      throw new Error('归档未打开');
    }
    if (index < 0 || index >= this.pages.length) {
      throw new Error('页码超出范围');
    }
    return this.reader.read(this.pages[index]);
  }
}
