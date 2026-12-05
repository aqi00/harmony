/** 顺序读取字节流的小工具（7z 的 vint、RAR 的 vint 都用它） */
export class ByteReader {
  data: Uint8Array;
  pos: number;

  constructor(data: Uint8Array, pos: number) {
    this.data = data;
    this.pos = pos;
  }

  eof(): boolean {
    return this.pos >= this.data.length;
  }

  readByte(): number {
    if (this.pos >= this.data.length) {
      throw new Error('read past end');
    }
    return this.data[this.pos++];
  }

  readU32(): number {
    const d = this.data;
    const p = this.pos;
    if (p + 4 > d.length) {
      throw new Error('read past end');
    }
    this.pos = p + 4;
    return (d[p] | (d[p + 1] << 8) | (d[p + 2] << 16) | (d[p + 3] << 24)) >>> 0;
  }

  readU64(): number {
    const lo = this.readU32();
    const hi = this.readU32();
    return hi * 4294967296 + lo;
  }

  /**
   * 7-Zip 头部专用的数字编码（CInArchive::ReadNumber）：
   * 首字节高位的连续 1 的个数表示后续字节数，剩余位是高位部分。
   */
  read7zNumber(): number {
    const first = this.readByte();
    let mask = 0x80;
    let value = 0;
    for (let i = 0; i < 8; i++) {
      if ((first & mask) === 0) {
        const high = first & (mask - 1);
        value += high * Math.pow(2, i * 8);
        return value;
      }
      value += this.readByte() * Math.pow(2, i * 8);
      mask >>= 1;
    }
    return value;
  }

  /** LEB128 可变长整数（每字节 7 位，低位在前，RAR5 使用） */
  readVint(): number {
    let value = 0;
    let shift = 0;
    for (let i = 0; i < 9; i++) {
      const b = this.readByte();
      value += (b & 0x7F) * Math.pow(2, shift);
      if ((b & 0x80) === 0) {
        return value;
      }
      shift += 7;
    }
    throw new Error('bad vint');
  }

  readBytes(n: number): Uint8Array {
    if (this.pos + n > this.data.length) {
      throw new Error('read past end');
    }
    const out = this.data.subarray(this.pos, this.pos + n);
    this.pos += n;
    return out;
  }

  skip(n: number): void {
    this.pos += n;
    if (this.pos > this.data.length) {
      throw new Error('skip past end');
    }
  }

  /** 读取 count 个 bit（高位在前），返回布尔数组 */
  readBitVector(count: number): boolean[] {
    const out: boolean[] = [];
    let mask = 0;
    let byte = 0;
    for (let i = 0; i < count; i++) {
      if (mask === 0) {
        byte = this.readByte();
        mask = 0x80;
      }
      out.push((byte & mask) !== 0);
      mask >>= 1;
    }
    return out;
  }
}
