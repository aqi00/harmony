/**
 * UMD 解析器 —— 移植自 legado 的 me.ag2s.umdlib.umd.UmdReader。
 *
 * UMD 文件结构（小端序）：
 *   0xD8 9B 9A DE                     文件魔数
 *   若干 “段”： 0x23 (#) + 段类型(2B) + 段标志(1B) + 段长(1B，含 5 字节头)
 *   段后可能跟随若干 “数据块”： 0x24 ($) + 随机校验号(4B) + 块长(4B，含 9 字节头) + 数据
 *
 * 其中：
 *   段 2/3/7/8... 为书名、作者、分类等元信息；
 *   段 11 记录正文字节总长；
 *   段 130 的附加块为封面图片；
 *   段 131 的附加块为章节偏移表；
 *   段 132 的附加块：校验号与段头一致的块是章节标题，不一致的块是 zlib 压缩的正文；
 *   段 241/10 只是分块写入时的结束标记，其后的数据块应沿用上一段的类型解析。
 */
import { ByteReader } from './ByteReader';
import { Inflater } from './Inflater';
import { UmdBook, decodeUtf16Le } from './UmdBook';

const UMD_MAGIC: number = 0xde9a9b89;
const CMD_TITLE: number = 2;
const CMD_AUTHOR: number = 3;
const CMD_YEAR: number = 4;
const CMD_MONTH: number = 5;
const CMD_DAY: number = 6;
const CMD_BOOK_TYPE: number = 7;
const CMD_BOOK_MAN: number = 8;
const CMD_SHOP_KEEPER: number = 9;
const CMD_CONTENT_LEN: number = 11;
const CMD_COVER: number = 130;
const CMD_CHAPTER_OFFSET: number = 131;
const CMD_CHAPTER_DATA: number = 132;
const CMD_LICENSE_KEY: number = 241;
const CMD_CONTENT_ID: number = 10;

export class UmdParser {
  static parse(data: Uint8Array): UmdBook {
    if (data.length < 32) {
      throw new Error('文件过小，不是有效的 UMD 文件');
    }
    const reader = new ByteReader(data);
    if (reader.readIntLe() !== UMD_MAGIC) {
      throw new Error('文件头不匹配，不是 UMD 文件');
    }

    const book = new UmdBook();
    const chunks: Uint8Array[] = [];
    /** 当前段头里的随机校验号，用于区分标题块与正文块 */
    let addCheck = 0;
    /** 上一段的实际类型，供 241/10 结束标记沿用 */
    let prevType = -1;
    let chapterCount = 0;
    let guard = 0;

    let ch = reader.tryReadByte();
    while (ch === 0x23) {
      guard++;
      if (guard > 100000) {
        throw new Error('UMD 段落数量异常，文件可能已损坏');
      }
      const segType = reader.readShortLe();
      reader.readByte(); // 段标志，实际未使用
      const payloadLen = reader.readByte() - 5;
      if (payloadLen < 0) {
        throw new Error('UMD 段落长度非法');
      }
      const section = new ByteReader(reader.readBytes(payloadLen));

      switch (segType) {
        case 1:
          book.header.umdType = section.readByte();
          section.skip(2);
          break;
        case CMD_TITLE:
          book.header.title = decodeUtf16Le(section.readRemaining());
          break;
        case CMD_AUTHOR:
          book.header.author = decodeUtf16Le(section.readRemaining());
          break;
        case CMD_YEAR:
          book.header.year = decodeUtf16Le(section.readRemaining());
          break;
        case CMD_MONTH:
          book.header.month = decodeUtf16Le(section.readRemaining());
          break;
        case CMD_DAY:
          book.header.day = decodeUtf16Le(section.readRemaining());
          break;
        case CMD_BOOK_TYPE:
          book.header.bookType = decodeUtf16Le(section.readRemaining());
          break;
        case CMD_BOOK_MAN:
          book.header.bookMan = decodeUtf16Le(section.readRemaining());
          break;
        case CMD_SHOP_KEEPER:
          book.header.shopKeeper = decodeUtf16Le(section.readRemaining());
          break;
        case CMD_CONTENT_LEN:
          book.totalContentLen = section.readIntLe();
          break;
        case CMD_COVER:
          section.readByte();
          addCheck = section.readIntLe();
          break;
        case CMD_CHAPTER_OFFSET:
        case CMD_CHAPTER_DATA:
        case 129:
          addCheck = section.readIntLe();
          break;
        default:
          break;
      }

      // 241/10 是分块结束标记，其后的数据块按上一段的类型处理
      const effectiveType = (segType === CMD_LICENSE_KEY || segType === CMD_CONTENT_ID) ? prevType : segType;

      ch = reader.tryReadByte();
      while (ch === 0x24) {
        const check = reader.readIntLe();
        const blockLen = reader.readIntLe() - 9;
        if (blockLen < 0) {
          throw new Error('UMD 数据块长度非法');
        }
        const block = new ByteReader(reader.readBytes(blockLen));

        if (effectiveType === CMD_CHAPTER_OFFSET) {
          chapterCount = Math.floor(blockLen / 4);
          for (let i = 0; i < chapterCount; i++) {
            book.contentOffsets.push(block.readIntLe());
          }
        } else if (effectiveType === CMD_CHAPTER_DATA) {
          if (check !== addCheck) {
            // 正文块：zlib 压缩
            chunks.push(Inflater.decompressZlib(block.readRemaining(), 0));
          } else {
            // 标题块：每项为 1 字节长度 + UTF-16LE 标题
            for (let i = 0; i < chapterCount; i++) {
              const titleLen = block.readByte();
              book.titles.push(decodeUtf16Le(block.readBytes(titleLen)));
            }
          }
        } else if (effectiveType === CMD_COVER) {
          book.cover = block.readRemaining();
        }
        // 其它类型的数据块直接忽略

        ch = reader.tryReadByte();
      }
      prevType = effectiveType;
    }

    book.contents = UmdParser.concat(chunks);
    book.coverMime = UmdParser.detectImageMime(book.cover);
    if (book.titles.length === 0) {
      throw new Error('未解析到任何章节，可能是不受支持的 UMD 版本');
    }
    return book;
  }

  private static concat(chunks: Uint8Array[]): Uint8Array {
    let total = 0;
    for (let i = 0; i < chunks.length; i++) {
      total += chunks[i].length;
    }
    const out = new Uint8Array(total);
    let offset = 0;
    for (let i = 0; i < chunks.length; i++) {
      out.set(chunks[i], offset);
      offset += chunks[i].length;
    }
    return out;
  }

  private static detectImageMime(data: Uint8Array): string {
    if (data.length > 3 && data[0] === 0xFF && data[1] === 0xD8) {
      return 'image/jpeg';
    }
    if (data.length > 8 && data[0] === 0x89 && data[1] === 0x50) {
      return 'image/png';
    }
    if (data.length > 6 && data[0] === 0x47 && data[1] === 0x49) {
      return 'image/gif';
    }
    return '';
  }
}
