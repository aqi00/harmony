import { G4Decoder } from './G4';

/** TIFF 解码结果（RGBA，供 PixelMap 使用） */
export class TiffImage {
  width: number = 0;
  height: number = 0;
  rgba: Uint8Array = new Uint8Array(0);

  constructor(width: number, height: number, rgba: Uint8Array) {
    this.width = width;
    this.height = height;
    this.rgba = rgba;
  }
}

class TiffTag {
  type: number = 0;
  count: number = 0;
  values: number[] = [];
}

/**
 * TIFF 读取器。支持：
 *  - Compression=1(无压缩) 1bit/8bit 灰度
 *  - Compression=4(CCITT G4) 1bit 二值（扫描件/漫画最常见）
 * 其余压缩方式会抛出明确错误。
 */
export class TiffDecoder {
  private data: Uint8Array;
  private little: boolean = true;
  private tags: Map<number, TiffTag> = new Map<number, TiffTag>();

  constructor(data: Uint8Array) {
    this.data = data;
  }

  static decode(data: Uint8Array): TiffImage {
    const d = new TiffDecoder(data);
    return d.parse();
  }

  private parse(): TiffImage {
    const d = this.data;
    if (d.length < 8) {
      throw new Error('tiff: file too small');
    }
    if (d[0] === 0x49 && d[1] === 0x49) {
      this.little = true;
    } else if (d[0] === 0x4D && d[1] === 0x4D) {
      this.little = false;
    } else {
      throw new Error('tiff: bad byte order mark');
    }
    const magic = this.u16(2);
    if (magic !== 42) {
      throw new Error('tiff: bad magic ' + magic);
    }
    const ifdOffset = this.u32(4);
    this.readIfd(ifdOffset);

    const width = this.firstValue(256, 0);
    const height = this.firstValue(257, 0);
    const compression = this.firstValue(259, 1);
    const photometric = this.firstValue(262, 1);
    const bitsPerSample = this.firstValue(258, 1);
    const fillOrder = this.firstValue(266, 1);
    const rowsPerStrip = this.firstValue(278, height);
    const stripOffsets = this.values(273);
    const stripCounts = this.values(279);

    if (width <= 0 || height <= 0) {
      throw new Error('tiff: invalid size');
    }
    if (stripOffsets.length === 0) {
      throw new Error('tiff: no strip data');
    }

    const bits = new Uint8Array(width * height);
    let rowStart = 0;
    for (let s = 0; s < stripOffsets.length; s++) {
      const rows = Math.min(rowsPerStrip > 0 ? rowsPerStrip : height, height - rowStart);
      if (rows <= 0) {
        break;
      }
      const offset = stripOffsets[s];
      const byteCount = s < stripCounts.length ? stripCounts[s] : d.length - offset;
      const stripData = d.subarray(offset, Math.min(offset + byteCount, d.length));
      const stripBits = new Uint8Array(width * rows);
      if (compression === 4) {
        G4Decoder.decode(stripData, width, rows, stripBits);
      } else if (compression === 1) {
        this.decodeRaw(stripBits, stripData, width, rows, bitsPerSample, fillOrder);
      } else {
        throw new Error('tiff: 暂不支持 Compression=' + compression);
      }
      bits.set(stripBits, rowStart * width);
      rowStart += rows;
    }

    return new TiffImage(width, height, this.toRgba(bits, width, height, photometric));
  }

  private decodeRaw(out: Uint8Array, src: Uint8Array, width: number, rows: number,
    bps: number, fillOrder: number): void {
    if (bps === 1) {
      const rowBytes = Math.ceil(width / 8);
      for (let y = 0; y < rows; y++) {
        const srcBase = y * rowBytes;
        const outBase = y * width;
        for (let x = 0; x < width; x++) {
          const byte = src[srcBase + (x >> 3)];
          const bit = fillOrder === 2 ? (byte >> (x & 7)) & 1 : (byte >> (7 - (x & 7))) & 1;
          out[outBase + x] = bit;
        }
      }
    } else if (bps === 8) {
      for (let y = 0; y < rows; y++) {
        for (let x = 0; x < width; x++) {
          out[y * width + x] = src[y * width + x] > 127 ? 1 : 0;
        }
      }
    } else {
      throw new Error('tiff: unsupported bitsPerSample ' + bps);
    }
  }

  private toRgba(bits: Uint8Array, width: number, height: number, photometric: number): Uint8Array {
    const rgba = new Uint8Array(width * height * 4);
    const whiteIsZero = photometric === 0;
    for (let i = 0; i < bits.length; i++) {
      // bit=1 表示"墨"（photometric=0 时 1 为黑）
      let isBlack = bits[i] === 1;
      if (!whiteIsZero) {
        isBlack = !isBlack;
      }
      const v = isBlack ? 0 : 255;
      const p = i * 4;
      rgba[p] = v;
      rgba[p + 1] = v;
      rgba[p + 2] = v;
      rgba[p + 3] = 255;
    }
    return rgba;
  }

  private readIfd(offset: number): void {
    const count = this.u16(offset);
    for (let i = 0; i < count; i++) {
      const p = offset + 2 + i * 12;
      if (p + 12 > this.data.length) {
        break;
      }
      const tagId = this.u16(p);
      const type = this.u16(p + 2);
      const n = this.u32(p + 4);
      const tag = new TiffTag();
      tag.type = type;
      tag.count = n;
      const size = this.typeSize(type) * n;
      let valueOffset = p + 8;
      if (size > 4) {
        valueOffset = this.u32(p + 8);
      }
      tag.values = this.readValues(valueOffset, type, n);
      this.tags.set(tagId, tag);
    }
  }

  private typeSize(type: number): number {
    if (type === 1 || type === 6) {
      return 1;
    }
    if (type === 3 || type === 8) {
      return 2;
    }
    if (type === 4 || type === 9) {
      return 4;
    }
    if (type === 5 || type === 10) {
      return 8;
    }
    return 1;
  }

  private readValues(offset: number, type: number, count: number): number[] {
    const out: number[] = [];
    const size = this.typeSize(type);
    for (let i = 0; i < count; i++) {
      const p = offset + i * size;
      if (type === 3) {
        out.push(this.u16(p));
      } else if (type === 4) {
        out.push(this.u32(p));
      } else {
        out.push(this.data[p]);
      }
    }
    return out;
  }

  private firstValue(tagId: number, def: number): number {
    const tag = this.tags.get(tagId);
    if (tag !== undefined && tag.values.length > 0) {
      return tag.values[0];
    }
    return def;
  }

  private values(tagId: number): number[] {
    const tag = this.tags.get(tagId);
    return tag !== undefined ? tag.values : [];
  }

  private u16(p: number): number {
    const d = this.data;
    if (this.little) {
      return d[p] | (d[p + 1] << 8);
    }
    return (d[p] << 8) | d[p + 1];
  }

  private u32(p: number): number {
    const d = this.data;
    if (this.little) {
      return (d[p] | (d[p + 1] << 8) | (d[p + 2] << 16) | (d[p + 3] << 24)) >>> 0;
    }
    return ((d[p] << 24) | (d[p + 1] << 16) | (d[p + 2] << 8) | d[p + 3]) >>> 0;
  }
}
