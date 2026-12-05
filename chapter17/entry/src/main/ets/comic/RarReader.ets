import { ArchiveEntry, ArchiveReader } from './Archive';
import { ByteReader } from './ByteReader';
import { Utf8 } from './Utf8';

/**
 * RAR5(CBR) 读取器。
 * 纯 TS 无法实现 RAR 专有压缩算法，因此这里支持：
 *   - RAR5 容器结构解析（文件列表、偏移、大小、CRC）
 *   - method=0（存储/不压缩）条目直接读取
 *   - 压缩条目（m1~m5）抛出明确错误，由界面提示
 */
export class RarReader implements ArchiveReader {
  private data: Uint8Array;
  private entries: ArchiveEntry[] = [];

  constructor(data: Uint8Array) {
    this.data = data;
    this.parse();
  }

  getEntries(): ArchiveEntry[] {
    return this.entries;
  }

  read(entry: ArchiveEntry): Uint8Array {
    if (entry.method !== 0) {
      throw new Error('该 CBR 使用了 RAR 压缩算法(m' + entry.method + ')，当前版本仅支持存储模式的 RAR');
    }
    return this.data.slice(entry.offset, entry.offset + entry.size);
  }

  private parse(): void {
    const d = this.data;
    if (d.length < 8) {
      throw new Error('rar: file too small');
    }
    const isRar5 = d[0] === 0x52 && d[1] === 0x61 && d[2] === 0x72 && d[3] === 0x21
      && d[4] === 0x1A && d[5] === 0x07 && d[6] === 0x01 && d[7] === 0x00;
    if (!isRar5) {
      throw new Error('暂不支持 RAR4 及更早版本的 CBR，请使用 RAR5 格式');
    }

    const r = new ByteReader(d, 8);
    while (!r.eof()) {
      if (r.pos + 5 > d.length) {
        break;
      }
      r.skip(4); // header CRC
      const headerSize = r.readVint();
      const headerStart = r.pos;
      const headerType = r.readVint();
      const headerFlags = r.readVint();
      let extraSize = 0;
      let dataSize = 0;
      if ((headerFlags & 0x0001) !== 0) {
        extraSize = r.readVint();
      }
      if ((headerFlags & 0x0002) !== 0) {
        dataSize = r.readVint();
      }
      const dataStart = headerStart + headerSize;

      if (headerType === 2) { // 文件头
        const fileFlags = r.readVint();
        let unpackedSize = r.readVint();
        r.readVint(); // attributes
        if ((fileFlags & 0x0002) !== 0) {
          r.skip(4); // mtime
        }
        let crc = 0;
        if ((fileFlags & 0x0004) !== 0) {
          crc = r.readU32();
        }
        const compInfo = r.readVint();
        r.readVint(); // host OS
        const nameLen = r.readVint();
        const name = Utf8.decode(d, r.pos, r.pos + nameLen);
        r.pos += nameLen;

        const method = Math.floor(compInfo / 128) % 8;
        const isDir = (fileFlags & 0x0001) !== 0;
        if (!isDir) {
          if ((fileFlags & 0x0008) !== 0) {
            unpackedSize = dataSize;
          }
          const e = new ArchiveEntry(name, unpackedSize, dataSize, method, dataStart);
          e.crc = crc;
          this.entries.push(e);
        }
      } else if (headerType === 4) { // 加密头
        throw new Error('该 CBR 已加密，暂不支持');
      } else if (headerType === 5) { // 结束
        break;
      }
      // 跳过头部剩余 + 数据区
      const next = dataStart + dataSize;
      if (next <= r.pos || next > d.length) {
        break;
      }
      r.pos = next;
    }
  }
}
