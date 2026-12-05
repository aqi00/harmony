import { ArchiveEntry, ArchiveReader } from './Archive';
import { Inflate } from './Inflate';
import { Utf8 } from './Utf8';
import { Crc32 } from './Crc32';

/**
 * ZIP(CBZ) 读取器：仅解析中央目录 + 按需解压单个条目。
 * 支持 store(0) / deflate(8)，含 ZIP64 基础字段。
 */
export class ZipReader implements ArchiveReader {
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
    // 从本地文件头重新定位数据区（中央目录偏移在自解压包中可能不可靠）
    const p = entry.offset;
    if (ZipReader.u32(this.data, p) !== 0x04034B50) {
      throw new Error('zip: bad local header for ' + entry.name);
    }
    const nameLen = ZipReader.u16(this.data, p + 26);
    const extraLen = ZipReader.u16(this.data, p + 28);
    const dataStart = p + 30 + nameLen + extraLen;
    const packed = this.data.subarray(dataStart, dataStart + entry.packedSize);
    if (entry.method === 0) {
      const out = packed.slice();
      return out;
    }
    if (entry.method === 8) {
      return Inflate.decompress(packed, entry.size);
    }
    throw new Error('zip: unsupported method ' + entry.method + ' for ' + entry.name);
  }

  private parse(): void {
    const d = this.data;
    const eocd = this.findEocd();
    if (eocd < 0) {
      throw new Error('zip: end of central directory not found');
    }
    let total = ZipReader.u16(d, eocd + 10);
    let cdOffset = ZipReader.u32(d, eocd + 16);
    if (total === 0xFFFF || cdOffset === 0xFFFFFFFF) {
      // ZIP64 EOCD locator
      const loc = eocd - 20;
      if (loc >= 0 && ZipReader.u32(d, loc) === 0x07064B50) {
        const z64 = Number(ZipReader.u64(d, loc + 8));
        if (z64 > 0 && ZipReader.u32(d, z64) === 0x06064B50) {
          total = Number(ZipReader.u64(d, z64 + 32));
          cdOffset = Number(ZipReader.u64(d, z64 + 48));
        }
      }
    }
    let p = cdOffset;
    for (let i = 0; i < total; i++) {
      if (ZipReader.u32(d, p) !== 0x02014B50) {
        throw new Error('zip: bad central directory entry at ' + p);
      }
      const flags = ZipReader.u16(d, p + 8);
      const method = ZipReader.u16(d, p + 10);
      const crc = ZipReader.u32(d, p + 16);
      let compSize = ZipReader.u32(d, p + 20);
      let uncompSize = ZipReader.u32(d, p + 24);
      const nameLen = ZipReader.u16(d, p + 28);
      const extraLen = ZipReader.u16(d, p + 30);
      const commentLen = ZipReader.u16(d, p + 32);
      let localOffset = ZipReader.u32(d, p + 42);
      const nameStart = p + 46;

      if (compSize === 0xFFFFFFFF || uncompSize === 0xFFFFFFFF || localOffset === 0xFFFFFFFF) {
        const extraStart = nameStart + nameLen;
        const extraEnd = extraStart + extraLen;
        let q = extraStart;
        while (q + 4 <= extraEnd) {
          const hid = ZipReader.u16(d, q);
          const hlen = ZipReader.u16(d, q + 2);
          if (hid === 0x0001) {
            let r = q + 4;
            if (uncompSize === 0xFFFFFFFF && r + 8 <= extraEnd) {
              uncompSize = Number(ZipReader.u64(d, r));
              r += 8;
            }
            if (compSize === 0xFFFFFFFF && r + 8 <= extraEnd) {
              compSize = Number(ZipReader.u64(d, r));
              r += 8;
            }
            if (localOffset === 0xFFFFFFFF && r + 8 <= extraEnd) {
              localOffset = Number(ZipReader.u64(d, r));
              r += 8;
            }
            break;
          }
          q += 4 + hlen;
        }
      }

      const isUtf8 = (flags & 0x800) !== 0;
      const name = isUtf8
        ? Utf8.decode(d, nameStart, nameStart + nameLen)
        : Utf8.decodeLatin1(d, nameStart, nameStart + nameLen);

      const entry = new ArchiveEntry(name, uncompSize, compSize, method, localOffset);
      entry.crc = crc;
      // 目录条目不需要
      if (!name.endsWith('/')) {
        this.entries.push(entry);
      }
      p = nameStart + nameLen + extraLen + commentLen;
    }
  }

  private findEocd(): number {
    const d = this.data;
    const minPos = Math.max(0, d.length - 66000);
    for (let i = d.length - 22; i >= minPos; i--) {
      if (d[i] === 0x50 && d[i + 1] === 0x4B && d[i + 2] === 0x05 && d[i + 3] === 0x06) {
        return i;
      }
    }
    return -1;
  }

  private static u16(d: Uint8Array, p: number): number {
    return d[p] | (d[p + 1] << 8);
  }

  private static u32(d: Uint8Array, p: number): number {
    return (d[p] | (d[p + 1] << 8) | (d[p + 2] << 16) | (d[p + 3] << 24)) >>> 0;
  }

  private static u64(d: Uint8Array, p: number): number {
    const lo = ZipReader.u32(d, p);
    const hi = ZipReader.u32(d, p + 4);
    return hi * 4294967296 + lo;
  }
}
