/**
 * 字节读取器 —— 对应 legado 中 me.ag2s.umdlib.tool.StreamReader。
 * UMD 格式所有多字节整数均为小端序。
 */
export class ByteReader {
  private readonly data: Uint8Array;
  private pos: number = 0;

  constructor(data: Uint8Array) {
    this.data = data;
  }

  get position(): number {
    return this.pos;
  }

  get size(): number {
    return this.data.length;
  }

  get remaining(): number {
    return this.data.length - this.pos;
  }

  isEnd(): boolean {
    return this.pos >= this.data.length;
  }

  readByte(): number {
    if (this.pos >= this.data.length) {
      throw new Error('UMD 数据意外结束');
    }
    const b = this.data[this.pos];
    this.pos++;
    return b;
  }

  /** 读到文件末尾时返回 -1，用于段落循环的判定 */
  tryReadByte(): number {
    if (this.pos >= this.data.length) {
      return -1;
    }
    const b = this.data[this.pos];
    this.pos++;
    return b;
  }

  readShortLe(): number {
    const lo = this.readByte();
    const hi = this.readByte();
    return lo | (hi << 8);
  }

  /** 读 32 位无符号小端整数（UMD 的文件长度、偏移量均按无符号处理） */
  readIntLe(): number {
    const b0 = this.readByte();
    const b1 = this.readByte();
    const b2 = this.readByte();
    const b3 = this.readByte();
    return (b0 | (b1 << 8) | (b2 << 16)) + b3 * 0x1000000;
  }

  readBytes(count: number): Uint8Array {
    if (count <= 0) {
      return new Uint8Array(0);
    }
    const end = Math.min(this.pos + count, this.data.length);
    const view = this.data.subarray(this.pos, end);
    this.pos = end;
    return view;
  }

  readRemaining(): Uint8Array {
    return this.readBytes(this.data.length - this.pos);
  }

  skip(count: number): void {
    if (count <= 0) {
      return;
    }
    this.pos = Math.min(this.pos + count, this.data.length);
  }
}
