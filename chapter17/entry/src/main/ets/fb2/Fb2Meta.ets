/**
 * 书籍元数据模型 —— 移植自 Android EbookMeta.java。
 */
export class Fb2Meta {
  title: string = '';
  author: string = '';
  sequence: string = '';
  genre: string = '';
  annotation: string = '';
  lang: string = '';
  keywords: string = '';
  year: string = '';
  publisher: string = '';
  isbn: string = '';
  sIndex: number = 0;
  coverImage: Uint8Array | null = null;

  static empty(): Fb2Meta {
    return new Fb2Meta();
  }

  updateString(input: string | null | undefined): string {
    if (!input) {
      return '';
    }
    return input.replace(/\s+/g, ' ').trim();
  }
}

/** 章节标题条目 */
export class Fb2Title {
  section: number = 0;
  title: string = '';
  raw: string = ''; // section + "~@~" + title

  toString(): string {
    return this.raw;
  }
}
