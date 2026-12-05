/**
 * UMD 书籍模型 —— 对应 legado 的 me.ag2s.umdlib.domain.UmdHeader / UmdChapters。
 */

/** 把 UMD 的 Unicode(UTF-16LE) 字节解码为字符串 */
export function decodeUtf16Le(bytes: Uint8Array): string {
  const count = bytes.length >> 1;
  const parts: string[] = [];
  let chunk = '';
  for (let i = 0; i < count; i++) {
    const code = bytes[i * 2] | (bytes[i * 2 + 1] << 8);
    chunk += String.fromCharCode(code);
    if (chunk.length >= 8192) {
      parts.push(chunk);
      chunk = '';
    }
  }
  if (chunk.length > 0) {
    parts.push(chunk);
  }
  return parts.join('');
}

/** UMD 文件头（段 1~12） */
export class UmdHeader {
  /** 1 = 文本型 UMD，2 = 漫画型 */
  umdType: number = 0;
  title: string = '';
  author: string = '';
  year: string = '';
  month: string = '';
  day: string = '';
  bookType: string = '';
  bookMan: string = '';
  shopKeeper: string = '';
}

export class UmdBook {
  header: UmdHeader = new UmdHeader();
  /** 章节标题（段 132 的标题块） */
  titles: string[] = [];
  /** 每章正文在 contents 中的起始偏移（段 131 的偏移表） */
  contentOffsets: number[] = [];
  /** 全部正文，UTF-16LE 原始字节，各块解压后顺序拼接 */
  contents: Uint8Array = new Uint8Array(0);
  /** 段 11 记录的正文字节总长 */
  totalContentLen: number = 0;
  /** 封面图片原始数据 */
  cover: Uint8Array = new Uint8Array(0);
  /** 封面 MIME，空串表示无可用封面 */
  coverMime: string = '';

  chapterCount(): number {
    return this.titles.length;
  }

  chapterTitle(index: number): string {
    if (index < 0 || index >= this.titles.length) {
      return '无标题章节';
    }
    const raw = this.titles[index].replace(/[\u0000-\u001f\u2029]/g, ' ').trim();
    return raw.length > 0 ? raw : '第' + (index + 1) + '章';
  }

  /** 按偏移表切出单章正文并解码 */
  chapterContent(index: number): string {
    if (index < 0 || index >= this.titles.length) {
      return '';
    }
    const start = index < this.contentOffsets.length ? this.contentOffsets[index] : 0;
    const limit = this.totalContentLen > 0 ? this.totalContentLen : this.contents.length;
    let end = index + 1 < this.contentOffsets.length ? this.contentOffsets[index + 1] : limit;
    if (end > this.contents.length) {
      end = this.contents.length;
    }
    if (start >= end) {
      return '';
    }
    // 0x2029（段分隔符）在 UMD 中表示换行
    return decodeUtf16Le(this.contents.subarray(start, end)).replace(/\u2029/g, '\n');
  }
}
