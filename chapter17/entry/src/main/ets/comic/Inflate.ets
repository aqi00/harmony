/**
 * 纯 TS 实现的 DEFLATE(RFC1951) 解压器。
 * 仅依赖 Uint8Array，可直接移植到 ArkTS。
 */
export class Inflate {
  private data: Uint8Array;
  private pos: number = 0;
  private bitBuf: number = 0;
  private bitCnt: number = 0;

  private out: Uint8Array;
  private outPos: number = 0;


  constructor(data: Uint8Array, expectedSize: number) {
    this.data = data;
    const guess = expectedSize > 0 ? expectedSize : Math.max(1024, data.length * 4);
    this.out = new Uint8Array(guess);
  }

  static decompress(data: Uint8Array, expectedSize: number): Uint8Array {
    const inf = new Inflate(data, expectedSize);
    inf.run();
    return inf.result();
  }

  result(): Uint8Array {
    return this.outPos === this.out.length ? this.out : this.out.subarray(0, this.outPos);
  }

  /** 解压 deflate 裸流（不含 zlib 2 字节头） */
  run(): void {
    let last = 0;
    while (last === 0) {
      last = this.bits(1);
      const type = this.bits(2);
      if (type === 0) {
        this.stored();
      } else if (type === 1) {
        this.fixedBlock();
      } else if (type === 2) {
        this.dynamicBlock();
      } else {
        throw new Error('invalid deflate block type');
      }
    }
  }

  private ensure(extra: number): void {
    if (this.outPos + extra > this.out.length) {
      let cap = this.out.length * 2;
      while (cap < this.outPos + extra) {
        cap *= 2;
      }
      const nb = new Uint8Array(cap);
      nb.set(this.out.subarray(0, this.outPos), 0);
      this.out = nb;
    }
  }

  private bits(need: number): number {
    while (this.bitCnt < need) {
      if (this.pos >= this.data.length) {
        throw new Error('deflate: unexpected end of data');
      }
      this.bitBuf |= this.data[this.pos++] << this.bitCnt;
      this.bitCnt += 8;
    }
    const v = this.bitBuf & ((1 << need) - 1);
    this.bitBuf >>>= need;
    this.bitCnt -= need;
    return v;
  }

  private alignToByte(): void {
    this.bitBuf = 0;
    this.bitCnt = 0;
  }

  private stored(): void {
    this.alignToByte();
    if (this.pos + 4 > this.data.length) {
      throw new Error('deflate: stored block truncated');
    }
    const len = this.data[this.pos] | (this.data[this.pos + 1] << 8);
    this.pos += 4;
    this.ensure(len);
    this.out.set(this.data.subarray(this.pos, this.pos + len), this.outPos);
    this.outPos += len;
    this.pos += len;
  }

  private fixedBlock(): void {
    const lit = new HuffTable();
    lit.buildFixedLiteral();
    const dist = new HuffTable();
    dist.buildFixedDistance();
    this.codes(lit, dist);
  }

  private dynamicBlock(): void {
    const hlit = this.bits(5) + 257;
    const hdist = this.bits(5) + 1;
    const hclen = this.bits(4) + 4;
    const order: number[] = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];
    const clCounts = new Uint16Array(19);
    for (let i = 0; i < hclen; i++) {
      clCounts[order[i]] = this.bits(3);
    }
    const clTable = new HuffTable();
    clTable.build(clCounts);

    const lengths = new Uint16Array(hlit + hdist);
    let n = 0;
    while (n < hlit + hdist) {
      const sym = this.decode(clTable);
      if (sym < 16) {
        lengths[n++] = sym;
      } else if (sym === 16) {
        if (n === 0) {
          throw new Error('deflate: repeat with no previous length');
        }
        const prev = lengths[n - 1];
        const rep = 3 + this.bits(2);
        for (let i = 0; i < rep && n < hlit + hdist; i++) {
          lengths[n++] = prev;
        }
      } else if (sym === 17) {
        const rep = 3 + this.bits(3);
        for (let i = 0; i < rep && n < hlit + hdist; i++) {
          lengths[n++] = 0;
        }
      } else {
        const rep = 11 + this.bits(7);
        for (let i = 0; i < rep && n < hlit + hdist; i++) {
          lengths[n++] = 0;
        }
      }
    }
    const litCounts = new Uint16Array(288);
    for (let i = 0; i < hlit; i++) {
      litCounts[i] = lengths[i];
    }
    const distCounts = new Uint16Array(30);
    for (let i = 0; i < hdist; i++) {
      distCounts[i] = lengths[hlit + i];
    }
    const lit = new HuffTable();
    lit.build(litCounts);
    const dist = new HuffTable();
    dist.build(distCounts);
    this.codes(lit, dist);
  }

  private decode(t: HuffTable): number {
    let code = 0;
    let first = 0;
    let index = 0;
    for (let len = 1; len <= 15; len++) {
      code |= this.bits(1);
      const count = t.counts[len];
      if (code - first < count) {
        return t.symbols[index + (code - first)];
      }
      index += count;
      first = (first + count) << 1;
      code <<= 1;
    }
    throw new Error('deflate: invalid huffman code');
  }

  private codes(lit: HuffTable, dist: HuffTable): void {
    for (;;) {
      const sym = this.decode(lit);
      if (sym === 256) {
        return;
      }
      if (sym < 256) {
        this.ensure(1);
        this.out[this.outPos++] = sym;
        continue;
      }
      const li = sym - 257;
      if (li >= Inflate.lenBase.length) {
        throw new Error('deflate: bad length symbol');
      }
      const len = Inflate.lenBase[li] + this.bits(Inflate.lenExtra[li]);
      const dsym = this.decode(dist);
      if (dsym >= Inflate.distBase.length) {
        throw new Error('deflate: bad distance symbol');
      }
      const d = Inflate.distBase[dsym] + this.bits(Inflate.distExtra[dsym]);
      if (d > this.outPos) {
        throw new Error('deflate: distance too far back');
      }
      this.ensure(len);
      let from = this.outPos - d;
      for (let i = 0; i < len; i++) {
        this.out[this.outPos++] = this.out[from++];
      }
    }
  }

  private static lenBase: number[] = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
    35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258];
  private static lenExtra: number[] = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
    3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0];
  private static distBase: number[] = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129,
    193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577];
  private static distExtra: number[] = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
    7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13];
}

/** 规范 Huffman 表（puff 风格：counts + symbols） */
class HuffTable {
  counts: Uint16Array = new Uint16Array(16);
  symbols: Uint16Array = new Uint16Array(288);

  build(counts: Uint16Array): void {
    this.counts = new Uint16Array(16);
    this.symbols = new Uint16Array(288);
    for (let i = 0; i < counts.length; i++) {
      this.counts[counts[i]]++;
    }
    this.counts[0] = 0;
    const offs = new Uint16Array(16);
    for (let i = 1; i < 15; i++) {
      offs[i + 1] = offs[i] + this.counts[i];
    }
    for (let sym = 0; sym < counts.length; sym++) {
      const len = counts[sym];
      if (len !== 0) {
        this.symbols[offs[len]++] = sym;
      }
    }
  }

  buildFixedLiteral(): void {
    const counts = new Uint16Array(288);
    for (let s = 0; s < 144; s++) {
      counts[s] = 8;
    }
    for (let s = 144; s < 256; s++) {
      counts[s] = 9;
    }
    for (let s = 256; s < 280; s++) {
      counts[s] = 7;
    }
    for (let s = 280; s < 288; s++) {
      counts[s] = 8;
    }
    this.build(counts);
  }

  buildFixedDistance(): void {
    const counts = new Uint16Array(30);
    for (let s = 0; s < 30; s++) {
      counts[s] = 5;
    }
    this.build(counts);
  }
}

