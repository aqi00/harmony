/**
 * 纯 ArkTS 的 zlib(deflate) 解压实现。
 * UMD 的正文块使用 zlib 封装（带 2 字节头与 adler32 校验尾），
 * 鸿蒙 @ohos.zlib 只提供基于文件的解压接口，无法处理内存中的裸数据流，
 * 因此这里按 RFC 1950 / RFC 1951 自行实现（解码算法参考 puff.c 的规范做法）。
 */

class HuffmanTable {
  /** 各码长对应的码字数量，下标即码长 1..15 */
  count: Int32Array = new Int32Array(16);
  /** 按码字顺序排列的符号表 */
  symbol: Int32Array;
  /** 构建期使用的码长起始下标 */
  offs: Int32Array = new Int32Array(16);
  /** 空表标记（该表全部码长为 0） */
  empty: boolean = false;

  constructor(maxSymbols: number) {
    this.symbol = new Int32Array(maxSymbols);
  }
}

export class Inflater {
  /** 长度码基准值（257..285） */
  private static readonly LENGTH_BASE: number[] = [
    3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59,
    67, 83, 99, 115, 131, 163, 195, 227, 258
  ];
  /** 长度码附加位数 */
  private static readonly LENGTH_EXTRA: number[] = [
    0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0
  ];
  /** 距离码基准值 */
  private static readonly DIST_BASE: number[] = [
    1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769,
    1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577
  ];
  /** 距离码附加位数 */
  private static readonly DIST_EXTRA: number[] = [
    0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13
  ];
  /** 动态块中码长码表按此顺序存放 */
  private static readonly CODE_LENGTH_ORDER: number[] = [
    16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15
  ];

  private readonly input: Uint8Array;
  private inPos: number = 0;
  private bitBuf: number = 0;
  private bitCnt: number = 0;
  private output: Uint8Array;
  private outLen: number = 0;
  private readonly fixedLit: HuffmanTable;
  private readonly fixedDist: HuffmanTable;

  constructor(input: Uint8Array, startOffset: number, expectedSize: number) {
    this.input = input;
    this.inPos = startOffset;
    const cap = expectedSize > 0 ? expectedSize + 64 : 65536;
    this.output = new Uint8Array(cap);
    this.fixedLit = new HuffmanTable(288);
    this.fixedDist = new HuffmanTable(30);
    this.buildFixedTables();
  }

  /**
   * 解压 zlib 数据流（UMD 正文块）。
   * @param input 以 zlib 头开始的压缩数据
   * @param expectedSize 预估解压后大小，用于减少扩容次数，0 表示未知
   */
  static decompressZlib(input: Uint8Array, expectedSize: number): Uint8Array {
    if (input.length < 6) {
      throw new Error('压缩数据长度不足');
    }
    const cmf = input[0];
    const flg = input[1];
    if ((cmf & 0x0f) !== 8) {
      throw new Error('不支持的压缩方法');
    }
    if (((cmf << 8) + flg) % 31 !== 0) {
      throw new Error('压缩头校验失败');
    }
    if ((flg & 0x20) !== 0) {
      throw new Error('不支持带预设字典的压缩数据');
    }
    const inflater = new Inflater(input, 2, expectedSize);
    return inflater.run();
  }

  private run(): Uint8Array {
    let final = 0;
    while (final === 0) {
      final = this.readBits(1);
      const type = this.readBits(2);
      if (type === 0) {
        this.inflateStored();
      } else if (type === 1) {
        this.inflateCodes(this.fixedLit, this.fixedDist);
      } else if (type === 2) {
        this.inflateDynamic();
      } else {
        throw new Error('非法的 deflate 块类型');
      }
    }
    return this.output.subarray(0, this.outLen);
  }

  private buildFixedTables(): void {
    const litLens = new Int32Array(288);
    for (let i = 0; i < 144; i++) {
      litLens[i] = 8;
    }
    for (let i = 144; i < 256; i++) {
      litLens[i] = 9;
    }
    for (let i = 256; i < 280; i++) {
      litLens[i] = 7;
    }
    for (let i = 280; i < 288; i++) {
      litLens[i] = 8;
    }
    const distLens = new Int32Array(30);
    for (let i = 0; i < 30; i++) {
      distLens[i] = 5;
    }
    this.build(this.fixedLit, litLens, 288);
    this.build(this.fixedDist, distLens, 30);
  }

  private inflateStored(): void {
    // 存储块按字节对齐，先丢弃当前字节的剩余位
    this.bitBuf = 0;
    this.bitCnt = 0;
    const len = this.readByteDirect() | (this.readByteDirect() << 8);
    const nlen = this.readByteDirect() | (this.readByteDirect() << 8);
    if ((len ^ 0xffff) !== nlen) {
      throw new Error('存储块长度校验失败');
    }
    this.ensureCapacity(this.outLen + len);
    for (let i = 0; i < len; i++) {
      this.output[this.outLen] = this.readByteDirect();
      this.outLen++;
    }
  }

  private inflateCodes(lit: HuffmanTable, dist: HuffmanTable): void {
    while (true) {
      const symbol = this.decode(lit);
      if (symbol < 256) {
        if (this.outLen >= this.output.length) {
          this.ensureCapacity(this.outLen + 1);
        }
        this.output[this.outLen] = symbol;
        this.outLen++;
      } else if (symbol === 256) {
        return;
      } else {
        const li = symbol - 257;
        if (li < 0 || li >= 29) {
          throw new Error('非法的长度码');
        }
        const len = Inflater.LENGTH_BASE[li] + this.readBits(Inflater.LENGTH_EXTRA[li]);
        const dsym = this.decode(dist);
        if (dsym < 0 || dsym >= 30) {
          throw new Error('非法的距离码');
        }
        const distance = Inflater.DIST_BASE[dsym] + this.readBits(Inflater.DIST_EXTRA[dsym]);
        if (distance > this.outLen) {
          throw new Error('回溯距离超出已解压范围');
        }
        this.ensureCapacity(this.outLen + len);
        let from = this.outLen - distance;
        for (let i = 0; i < len; i++) {
          this.output[this.outLen] = this.output[from];
          this.outLen++;
          from++;
        }
      }
    }
  }

  private inflateDynamic(): void {
    const hlit = this.readBits(5) + 257;
    const hdist = this.readBits(5) + 1;
    const hclen = this.readBits(4) + 4;

    const clLens = new Int32Array(19);
    for (let i = 0; i < hclen; i++) {
      clLens[Inflater.CODE_LENGTH_ORDER[i]] = this.readBits(3);
    }
    const clTable = new HuffmanTable(19);
    this.build(clTable, clLens, 19);

    const total = hlit + hdist;
    const lengths = new Int32Array(total);
    let index = 0;
    while (index < total) {
      const sym = this.decode(clTable);
      if (sym < 16) {
        lengths[index] = sym;
        index++;
      } else if (sym === 16) {
        if (index === 0) {
          throw new Error('码长重复码缺少前值');
        }
        const prev = lengths[index - 1];
        const rep = 3 + this.readBits(2);
        for (let i = 0; i < rep && index < total; i++) {
          lengths[index] = prev;
          index++;
        }
      } else if (sym === 17) {
        const rep = 3 + this.readBits(3);
        for (let i = 0; i < rep && index < total; i++) {
          lengths[index] = 0;
          index++;
        }
      } else if (sym === 18) {
        const rep = 11 + this.readBits(7);
        for (let i = 0; i < rep && index < total; i++) {
          lengths[index] = 0;
          index++;
        }
      } else {
        throw new Error('非法的码长符号');
      }
    }

    const litTable = new HuffmanTable(hlit);
    const distTable = new HuffmanTable(hdist);
    this.build(litTable, lengths.subarray(0, hlit), hlit);
    this.build(distTable, lengths.subarray(hlit, total), hdist);
    this.inflateCodes(litTable, distTable);
  }

  private build(table: HuffmanTable, lengths: Int32Array, n: number): void {
    table.count.fill(0);
    for (let i = 0; i < n; i++) {
      const len = lengths[i];
      if (len < 0 || len > 15) {
        throw new Error('非法的码长');
      }
      table.count[len]++;
    }
    table.empty = table.count[0] === n;
    if (table.empty) {
      return;
    }
    let left = 1;
    for (let len = 1; len <= 15; len++) {
      left <<= 1;
      left -= table.count[len];
      if (left < 0) {
        throw new Error('霍夫曼表码长过度订阅');
      }
    }
    let offs = 0;
    for (let len = 1; len <= 15; len++) {
      table.offs[len] = offs;
      offs += table.count[len];
    }
    for (let i = 0; i < n; i++) {
      const len = lengths[i];
      if (len !== 0) {
        table.symbol[table.offs[len]] = i;
        table.offs[len]++;
      }
    }
  }

  private decode(table: HuffmanTable): number {
    if (table.empty) {
      throw new Error('霍夫曼表为空');
    }
    let code = 0;
    let first = 0;
    let index = 0;
    for (let len = 1; len <= 15; len++) {
      code |= this.readBit();
      const count = table.count[len];
      if (code - first < count) {
        return table.symbol[index + (code - first)];
      }
      index += count;
      first = (first + count) << 1;
      code <<= 1;
    }
    throw new Error('霍夫曼解码失败');
  }

  private readBit(): number {
    if (this.bitCnt === 0) {
      this.bitBuf = this.readByteDirect();
      this.bitCnt = 8;
    }
    const bit = this.bitBuf & 1;
    this.bitBuf >>= 1;
    this.bitCnt--;
    return bit;
  }

  private readBits(count: number): number {
    let value = 0;
    for (let i = 0; i < count; i++) {
      value |= this.readBit() << i;
    }
    return value;
  }

  private readByteDirect(): number {
    if (this.inPos >= this.input.length) {
      throw new Error('压缩数据意外结束');
    }
    const b = this.input[this.inPos];
    this.inPos++;
    return b;
  }

  private ensureCapacity(need: number): void {
    if (need <= this.output.length) {
      return;
    }
    let cap = this.output.length > 0 ? this.output.length : 65536;
    while (cap < need) {
      cap = cap * 2;
    }
    const next = new Uint8Array(cap);
    next.set(this.output.subarray(0, this.outLen));
    this.output = next;
  }
}
