/**
 * 纯 TS 同步 zlib/deflate 解压器。
 *
 * DevEco SDK 的 @ohos.zlib 只提供基于文件/流的异步接口，而 SXC 内部是
 * 多个 zlib 子流首尾相接，需要从内存里同步逐段截取，因此自带一份 inflate。
 * 仅实现 RFC 1950/1951 的解码部分，不校验 Adler-32。
 */
export class InflateResult {
  ok: boolean;
  data: Uint8Array;
  /** 从调用起点算起消费的字节数（zlib 含 2 字节头 + 4 字节校验和） */
  consumed: number;

  constructor(ok: boolean, data: Uint8Array, consumed: number) {
    this.ok = ok;
    this.data = data;
    this.consumed = consumed;
  }
}

/** LSB-first 位读取器。 */
class BitReader {
  data: Uint8Array;
  pos: number = 0;
  bitBuf: number = 0;
  bitCnt: number = 0;

  constructor(data: Uint8Array, start: number) {
    this.data = data;
    this.pos = start;
  }

  bit(): number {
    if (this.bitCnt === 0) {
      if (this.pos >= this.data.length) {
        throw new Error('inflate eof');
      }
      this.bitBuf = this.data[this.pos];
      this.pos++;
      this.bitCnt = 8;
    }
    const v: number = this.bitBuf & 1;
    this.bitBuf >>>= 1;
    this.bitCnt--;
    return v;
  }

  bits(n: number): number {
    let v: number = 0;
    for (let i = 0; i < n; i++) {
      v |= this.bit() << i;
    }
    return v;
  }

  /** 丢弃当前字节剩余位（stored block 前对齐用）。 */
  align(): void {
    this.bitBuf = 0;
    this.bitCnt = 0;
  }

  byte(): number {
    if (this.pos >= this.data.length) {
      throw new Error('inflate eof');
    }
    const v: number = this.data[this.pos];
    this.pos++;
    return v;
  }
}

/** 规范 Huffman 树（puff.c 风格）。 */
class Huffman {
  counts: number[] = [];
  symbols: number[] = [];

  static build(lens: number[]): Huffman {
    const h: Huffman = new Huffman();
    for (let i = 0; i < 16; i++) {
      h.counts.push(0);
    }
    for (let i = 0; i < lens.length; i++) {
      h.counts[lens[i]]++;
    }
    h.counts[0] = 0;
    const offs: number[] = [];
    for (let i = 0; i < 16; i++) {
      offs.push(0);
    }
    for (let i = 1; i < 15; i++) {
      offs[i + 1] = offs[i] + h.counts[i];
    }
    for (let i = 0; i < lens.length; i++) {
      h.symbols.push(0);
    }
    for (let s = 0; s < lens.length; s++) {
      if (lens[s] !== 0) {
        h.symbols[offs[lens[s]]] = s;
        offs[lens[s]]++;
      }
    }
    return h;
  }

  decode(br: BitReader): number {
    let code: number = 0;
    let first: number = 0;
    let index: number = 0;
    for (let len = 1; len <= 15; len++) {
      code |= br.bit();
      const count: number = this.counts[len];
      if (code - first < count) {
        return this.symbols[index + (code - first)];
      }
      index += count;
      first += count;
      first <<= 1;
      code <<= 1;
    }
    throw new Error('inflate bad code');
  }
}

/** 可增长输出缓冲。 */
class GrowBuf {
  buf: Uint8Array = new Uint8Array(65536);
  len: number = 0;
  /** >0 时限制最大输出，超出即抛错（用于跳过超大图片） */
  max: number = 0;

  constructor(max: number) {
    this.max = max;
  }

  private grow(extra: number): void {
    if (this.max > 0 && this.len + extra > this.max) {
      throw new Error('inflate output too large');
    }
    while (this.len + extra > this.buf.length) {
      const nb: Uint8Array = new Uint8Array(this.buf.length * 2);
      nb.set(this.buf, 0);
      this.buf = nb;
    }
  }

  push(b: number): void {
    if (this.len + 1 > this.buf.length) {
      this.grow(1);
    }
    this.buf[this.len] = b;
    this.len++;
  }

  copy(dist: number, count: number): void {
    if (dist <= 0 || dist > this.len) {
      throw new Error('inflate bad dist');
    }
    this.grow(count);
    for (let i = 0; i < count; i++) {
      this.buf[this.len] = this.buf[this.len - dist];
      this.len++;
    }
  }

  result(): Uint8Array {
    return this.buf.slice(0, this.len);
  }
}

export class Inflate {

  private static fixedLit: Huffman | null = null;
  private static fixedDist: Huffman | null = null;

  private static LEN_BASE: number[] = [
    3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
    35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258
  ];
  private static LEN_EXTRA: number[] = [
    0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
    3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0
  ];
  private static DIST_BASE: number[] = [
    1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
    257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577
  ];
  private static DIST_EXTRA: number[] = [
    0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
    7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13
  ];
  private static CLEN_ORDER: number[] = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];

  private static fixedLitTree(): Huffman {
    if (Inflate.fixedLit === null) {
      const lens: number[] = [];
      for (let i = 0; i < 288; i++) {
        if (i < 144) {
          lens.push(8);
        } else if (i < 256) {
          lens.push(9);
        } else if (i < 280) {
          lens.push(7);
        } else {
          lens.push(8);
        }
      }
      Inflate.fixedLit = Huffman.build(lens);
    }
    return Inflate.fixedLit;
  }

  private static fixedDistTree(): Huffman {
    if (Inflate.fixedDist === null) {
      const lens: number[] = [];
      for (let i = 0; i < 32; i++) {
        lens.push(5);
      }
      Inflate.fixedDist = Huffman.build(lens);
    }
    return Inflate.fixedDist;
  }

  /** 尝试把一个 zlib 流（含 2 字节头）从 src[start] 解压出来。 */
  static zlibDecode(src: Uint8Array, start: number): InflateResult {
    return Inflate.zlibDecodeLimited(src, start, 0);
  }

  /** 带输出上限的 zlib 解压；maxOut>0 且超出时返回失败。 */
  static zlibDecodeLimited(src: Uint8Array, start: number, maxOut: number): InflateResult {
    if (start + 2 > src.length) {
      return new InflateResult(false, new Uint8Array(0), 0);
    }
    const cmf: number = src[start];
    const flg: number = src[start + 1];
    if ((cmf & 0x0F) !== 8 || ((cmf << 8) + flg) % 31 !== 0) {
      return new InflateResult(false, new Uint8Array(0), 0);
    }
    const r: InflateResult = Inflate.rawDecode(src, start + 2, maxOut);
    if (!r.ok) {
      return r;
    }
    let consumed: number = r.consumed + 2;
    if (start + consumed + 4 <= src.length) {
      consumed += 4; // Adler-32 直接跳过
    }
    return new InflateResult(true, r.data, consumed);
  }

  /** 裸 deflate 流解码（无 zlib 头）。 */
  static rawDecode(src: Uint8Array, start: number, maxOut: number = 0): InflateResult {
    const br: BitReader = new BitReader(src, start);
    const out: GrowBuf = new GrowBuf(maxOut);
    try {
      let final: boolean = false;
      while (!final) {
        final = br.bits(1) === 1;
        const type: number = br.bits(2);
        if (type === 0) {
          br.align();
          const len: number = br.byte() | (br.byte() << 8);
          br.byte(); // NLEN 高字节
          br.byte();
          for (let i = 0; i < len; i++) {
            out.push(br.byte());
          }
        } else if (type === 1) {
          Inflate.inflateBlock(br, out, Inflate.fixedLitTree(), Inflate.fixedDistTree());
        } else if (type === 2) {
          Inflate.dynamicBlock(br, out);
        } else {
          throw new Error('inflate bad block type');
        }
      }
      return new InflateResult(true, out.result(), br.pos - start);
    } catch (e) {
      return new InflateResult(false, new Uint8Array(0), br.pos - start);
    }
  }

  private static dynamicBlock(br: BitReader, out: GrowBuf): void {
    const hlit: number = br.bits(5) + 257;
    const hdist: number = br.bits(5) + 1;
    const hclen: number = br.bits(4) + 4;
    const clens: number[] = [];
    for (let i = 0; i < 19; i++) {
      clens.push(0);
    }
    for (let i = 0; i < hclen; i++) {
      clens[Inflate.CLEN_ORDER[i]] = br.bits(3);
    }
    const clTree: Huffman = Huffman.build(clens);
    const lens: number[] = [];
    const total: number = hlit + hdist;
    while (lens.length < total) {
      const sym: number = clTree.decode(br);
      if (sym < 16) {
        lens.push(sym);
      } else if (sym === 16) {
        if (lens.length === 0) {
          throw new Error('inflate bad repeat');
        }
        const prev: number = lens[lens.length - 1];
        const rep: number = br.bits(2) + 3;
        for (let i = 0; i < rep; i++) {
          lens.push(prev);
        }
      } else if (sym === 17) {
        const rep: number = br.bits(3) + 3;
        for (let i = 0; i < rep; i++) {
          lens.push(0);
        }
      } else {
        const rep: number = br.bits(7) + 11;
        for (let i = 0; i < rep; i++) {
          lens.push(0);
        }
      }
    }
    const litLens: number[] = lens.slice(0, hlit);
    const distLens: number[] = lens.slice(hlit, total);
    Inflate.inflateBlock(br, out, Huffman.build(litLens), Huffman.build(distLens));
  }

  private static inflateBlock(br: BitReader, out: GrowBuf, lit: Huffman, dist: Huffman): void {
    while (true) {
      const sym: number = lit.decode(br);
      if (sym < 256) {
        out.push(sym);
      } else if (sym === 256) {
        return;
      } else {
        const li: number = sym - 257;
        if (li >= 29) {
          throw new Error('inflate bad len sym');
        }
        const len: number = Inflate.LEN_BASE[li] + br.bits(Inflate.LEN_EXTRA[li]);
        const ds: number = dist.decode(br);
        if (ds >= 30) {
          throw new Error('inflate bad dist sym');
        }
        const d: number = Inflate.DIST_BASE[ds] + br.bits(Inflate.DIST_EXTRA[ds]);
        out.copy(d, len);
      }
    }
  }
}
