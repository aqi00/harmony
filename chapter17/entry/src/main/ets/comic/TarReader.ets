import { ArchiveEntry, ArchiveReader } from './Archive';
import { Utf8 } from './Utf8';

/**
 * TAR(CBT) 读取器：解析 ustar/GNU/pax 头，条目数据原样（不压缩）。
 */
export class TarReader implements ArchiveReader {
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
    return this.data.slice(entry.offset, entry.offset + entry.size);
  }

  private parse(): void {
    const d = this.data;
    let pos = 0;
    let longName: string | null = null;
    let paxPath: string | null = null;
    let paxSize = -1;

    while (pos + 512 <= d.length) {
      if (TarReader.isZeroBlock(d, pos)) {
        // 正常结束（可能还有后续空块，直接结束）
        pos += 512;
        if (pos + 512 > d.length || TarReader.isZeroBlock(d, pos)) {
          break;
        }
        continue;
      }
      const name = TarReader.readString(d, pos, pos + 100);
      const sizeField = TarReader.parseNumber(d, pos + 124, 12);
      const typeFlag = d[pos + 156];
      const magic = TarReader.readString(d, pos + 257, pos + 263);
      let prefix = '';
      if (magic.startsWith('ustar')) {
        prefix = TarReader.readString(d, pos + 345, pos + 500);
      }
      let fullName = prefix.length > 0 ? prefix + '/' + name : name;
      const dataStart = pos + 512;
      const size = sizeField;
      const next = dataStart + TarReader.round512(size);

      if (typeFlag === 0x4C) { // 'L' GNU long name
        longName = Utf8.decode(d, dataStart, dataStart + size).replace(/\u0000+$/, '');
      } else if (typeFlag === 0x78 || typeFlag === 0x67) { // 'x' / 'g' pax
        const text = Utf8.decode(d, dataStart, dataStart + size);
        const parsed = TarReader.parsePax(text);
        if (parsed.path !== null) {
          paxPath = parsed.path;
        }
        if (parsed.size >= 0) {
          paxSize = parsed.size;
        }
      } else if (typeFlag === 0x30 || typeFlag === 0 || typeFlag === 0x37) { // '0' / '\0' / '7'
        let finalName = fullName;
        if (longName !== null) {
          finalName = longName;
        }
        if (paxPath !== null) {
          finalName = paxPath;
        }
        let finalSize = size;
        if (paxSize >= 0) {
          finalSize = paxSize;
        }
        const entry = new ArchiveEntry(finalName, finalSize, finalSize, 0, dataStart);
        this.entries.push(entry);
        longName = null;
        paxPath = null;
        paxSize = -1;
      } else {
        // 目录/链接/设备等，跳过
        if (typeFlag !== 0x35) {
          longName = null;
          paxPath = null;
          paxSize = -1;
        }
      }
      pos = next;
    }
  }

  private static isZeroBlock(d: Uint8Array, pos: number): boolean {
    for (let i = 0; i < 512; i++) {
      if (d[pos + i] !== 0) {
        return false;
      }
    }
    return true;
  }

  private static readString(d: Uint8Array, start: number, end: number): string {
    let e = start;
    while (e < end && d[e] !== 0) {
      e++;
    }
    return Utf8.decode(d, start, e);
  }

  private static parseNumber(d: Uint8Array, start: number, len: number): number {
    // GNU base-256
    if ((d[start] & 0x80) !== 0) {
      let v = d[start] & 0x7F;
      for (let i = 1; i < len; i++) {
        v = v * 256 + d[start + i];
      }
      return v;
    }
    let value = 0;
    let i = start;
    while (i < start + len && (d[i] === 0x20 || d[i] === 0)) {
      i++;
    }
    for (; i < start + len; i++) {
      const c = d[i];
      if (c < 0x30 || c > 0x37) {
        break;
      }
      value = value * 8 + (c - 0x30);
    }
    return value;
  }

  private static parsePax(text: string): PaxInfo {
    const info = new PaxInfo();
    let i = 0;
    while (i < text.length) {
      const space = text.indexOf(' ', i);
      if (space < 0) {
        break;
      }
      const len = Number(text.substring(i, space));
      if (!(len > 0) || i + len > text.length) {
        break;
      }
      const record = text.substring(space + 1, i + len - 1);
      const eq = record.indexOf('=');
      if (eq > 0) {
        const key = record.substring(0, eq);
        const value = record.substring(eq + 1);
        if (key === 'path') {
          info.path = value;
        } else if (key === 'size') {
          info.size = Number(value);
        }
      }
      i += len;
    }
    return info;
  }

  private static round512(n: number): number {
    return Math.floor((n + 511) / 512) * 512;
  }
}

class PaxInfo {
  path: string | null = null;
  size: number = -1;
}
