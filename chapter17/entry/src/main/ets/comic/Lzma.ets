/**
 * LZMA / LZMA2 解码器（纯 TS，移植自 LZMA SDK 官方参考实现）。
 * 仅需 Uint8Array，可直接用于 ArkTS。
 *
 * 使用方式：
 *   const dec = new LzmaDecoder();
 *   dec.setProps(lc, lp, pb, dictSize);
 *   dec.decodeLzma(stream, out);          // 完整 LZMA 流（自带 5 字节 range 初始化）
 *   或 Lzma2Decoder.decode(stream, out, dictSize);
 */

const NUM_STATES = 12;
const NUM_POS_BITS_MAX = 4;
const NUM_LEN_TO_POS_STATES = 4;
const NUM_ALIGN_BITS = 4;
const MATCH_MIN_LEN = 2;
const PROB_INIT = 1024;

export class LzmaDecoder {
  lc: number = 3;
  lp: number = 0;
  pb: number = 2;

  private isMatch: Uint16Array = new Uint16Array(NUM_STATES << NUM_POS_BITS_MAX);
  private isRep: Uint16Array = new Uint16Array(NUM_STATES);
  private isRepG0: Uint16Array = new Uint16Array(NUM_STATES);
  private isRepG1: Uint16Array = new Uint16Array(NUM_STATES);
  private isRepG2: Uint16Array = new Uint16Array(NUM_STATES);
  private isRep0Long: Uint16Array = new Uint16Array(NUM_STATES << NUM_POS_BITS_MAX);
  private posSlot: Uint16Array = new Uint16Array(NUM_LEN_TO_POS_STATES * 64);
  private specPos: Uint16Array = new Uint16Array(115);
  private align: Uint16Array = new Uint16Array(1 << NUM_ALIGN_BITS);
  private lenChoice: Uint16Array = new Uint16Array(2);
  private lenLow: Uint16Array = new Uint16Array(16 * 8);
  private lenMid: Uint16Array = new Uint16Array(16 * 8);
  private lenHigh: Uint16Array = new Uint16Array(256);
  private repLenChoice: Uint16Array = new Uint16Array(2);
  private repLenLow: Uint16Array = new Uint16Array(16 * 8);
  private repLenMid: Uint16Array = new Uint16Array(16 * 8);
  private repLenHigh: Uint16Array = new Uint16Array(256);
  private literals: Uint16Array = new Uint16Array(0x300 << 4);

  // range decoder 状态
  private range: number = 0;
  private code: number = 0;
  private inBuf: Uint8Array = new Uint8Array(0);
  private inPos: number = 0;
  private inEnd: number = 0;

  private state: number = 0;
  private rep0: number = 0;
  private rep1: number = 0;
  private rep2: number = 0;
  private rep3: number = 0;

  setProps(lc: number, lp: number, pb: number, dictSize: number): void {
    this.lc = lc;
    this.lp = lp;
    this.pb = pb;
    const litSize = 0x300 << (lc + lp);
    if (this.literals.length < litSize) {
      this.literals = new Uint16Array(litSize);
    }
  }

  /** 用 LZMA 属性字节（1 字节：lc/lp/pb 打包）设置 */
  setPropsByte(props: number): void {
    const d = props;
    const lc = d % 9;
    const rem = Math.floor(d / 9);
    const lp = rem % 5;
    const pb = Math.floor(rem / 5);
    this.setProps(lc, lp, pb, 0);
  }

  resetState(): void {
    this.state = 0;
    this.rep0 = 0;
    this.rep1 = 0;
    this.rep2 = 0;
    this.rep3 = 0;
    this.fill(this.isMatch);
    this.fill(this.isRep);
    this.fill(this.isRepG0);
    this.fill(this.isRepG1);
    this.fill(this.isRepG2);
    this.fill(this.isRep0Long);
    this.fill(this.posSlot);
    this.fill(this.specPos);
    this.fill(this.align);
    this.fill(this.lenChoice);
    this.fill(this.lenLow);
    this.fill(this.lenMid);
    this.fill(this.lenHigh);
    this.fill(this.repLenChoice);
    this.fill(this.repLenLow);
    this.fill(this.repLenMid);
    this.fill(this.repLenHigh);
    const litSize = 0x300 << (this.lc + this.lp);
    for (let i = 0; i < litSize; i++) {
      this.literals[i] = PROB_INIT;
    }
  }

  private fill(a: Uint16Array): void {
    for (let i = 0; i < a.length; i++) {
      a[i] = PROB_INIT;
    }
  }

  /** 解码完整 LZMA 流（含 range 初始化）到 out */
  decodeLzma(input: Uint8Array, out: Uint8Array): number {
    this.inBuf = input;
    this.inPos = 0;
    this.inEnd = input.length;
    this.resetState();
    this.rangeInit();
    const written = this.decodeLoop(out, 0, out.length);
    return written;
  }

  private rangeInit(): void {
    const buf = this.inBuf;
    if (this.inPos >= this.inEnd) {
      throw new Error('lzma: empty stream');
    }
    if (buf[this.inPos++] !== 0) {
      throw new Error('lzma: first byte must be 0');
    }
    this.range = 0xFFFFFFFF;
    this.code = 0;
    for (let i = 0; i < 4; i++) {
      this.code = ((this.code << 8) | buf[this.inPos++]) >>> 0;
    }
    if (this.code === this.range) {
      throw new Error('lzma: bad range init');
    }
  }

  private normalize(): void {
    if (this.range < 0x01000000) {
      const buf = this.inBuf;
      this.range = (this.range << 8) >>> 0;
      if (this.inPos < this.inEnd) {
        this.code = ((this.code << 8) | buf[this.inPos++]) >>> 0;
      } else {
        this.code = (this.code << 8) >>> 0;
      }
    }
  }

  private bit(probs: Uint16Array, index: number): number {
    const p = probs[index];
    const bound = (this.range >>> 11) * p;
    let bitValue: number;
    if ((this.code >>> 0) < (bound >>> 0)) {
      this.range = bound >>> 0;
      probs[index] = p + ((2048 - p) >> 5);
      bitValue = 0;
    } else {
      this.range = (this.range - bound) >>> 0;
      this.code = (this.code - bound) >>> 0;
      probs[index] = p - (p >> 5);
      bitValue = 1;
    }
    this.normalize();
    return bitValue;
  }

  private directBits(count: number): number {
    let res = 0;
    for (let i = 0; i < count; i++) {
      this.range = this.range >>> 1;
      let b = 0;
      if ((this.code >>> 0) >= (this.range >>> 0)) {
        this.code = (this.code - this.range) >>> 0;
        b = 1;
      }
      res = (res << 1) | b;
      this.normalize();
    }
    return res;
  }

  private bitTree(probs: Uint16Array, offset: number, numBits: number): number {
    let m = 1;
    for (let i = 0; i < numBits; i++) {
      m = (m << 1) | this.bit(probs, offset + m);
    }
    return m - (1 << numBits);
  }

  private bitTreeReverse(probs: Uint16Array, offset: number, numBits: number): number {
    let m = 1;
    let sym = 0;
    for (let i = 0; i < numBits; i++) {
      const b = this.bit(probs, offset + m);
      m = (m << 1) | b;
      sym |= b << i;
    }
    return sym;
  }

  private lenDecode(choice: Uint16Array, low: Uint16Array, mid: Uint16Array,
    high: Uint16Array, posState: number): number {
    if (this.bit(choice, 0) === 0) {
      return this.bitTree(low, posState * 8, 3);
    }
    if (this.bit(choice, 1) === 0) {
      return 8 + this.bitTree(mid, posState * 8, 3);
    }
    return 16 + this.bitTree(high, 0, 8);
  }

  /** 主循环：从 outStart 写到 outEnd（out 可含已解码前缀，供多 chunk 连续写） */
  private decodeLoop(out: Uint8Array, outStart: number, outEnd: number): number {
    const posMask = (1 << this.pb) - 1;
    const lpMask = (1 << this.lp) - 1;
    const lc = this.lc;
    let pos = outStart;

    while (pos < outEnd) {
      const posState = pos & posMask;
      if (this.bit(this.isMatch, (this.state << NUM_POS_BITS_MAX) + posState) === 0) {
        // 字面量
        const prevByte = pos > 0 ? out[pos - 1] : 0;
        const litState = (((pos & lpMask) << lc) + (prevByte >>> (8 - lc))) * 0x300;
        let symbol = 1;
        if (this.state >= 7) {
          let matchByte = out[pos - this.rep0 - 1];
          while (symbol < 0x100) {
            const matchBit = (matchByte >>> 7) & 1;
            matchByte = (matchByte << 1) & 0xFF;
            const b = this.bit(this.literals, litState + ((1 + matchBit) << 8) + symbol);
            symbol = (symbol << 1) | b;
            if (matchBit !== b) {
              break;
            }
          }
        }
        while (symbol < 0x100) {
          symbol = (symbol << 1) | this.bit(this.literals, litState + symbol);
        }
        out[pos++] = symbol & 0xFF;
        this.state = this.state < 4 ? 0 : (this.state < 10 ? this.state - 3 : this.state - 6);
        continue;
      }

      let len: number;
      if (this.bit(this.isRep, this.state) !== 0) {
        if (pos === 0) {
          throw new Error('lzma: rep match at start');
        }
        if (this.bit(this.isRepG0, this.state) === 0) {
          if (this.bit(this.isRep0Long, (this.state << NUM_POS_BITS_MAX) + posState) === 0) {
            this.state = this.state < 7 ? 9 : 11;
            out[pos] = out[pos - this.rep0 - 1];
            pos++;
            continue;
          }
        } else {
          let dist: number;
          if (this.bit(this.isRepG1, this.state) === 0) {
            dist = this.rep1;
          } else {
            if (this.bit(this.isRepG2, this.state) === 0) {
              dist = this.rep2;
            } else {
              dist = this.rep3;
              this.rep3 = this.rep2;
            }
            this.rep2 = this.rep1;
          }
          this.rep1 = this.rep0;
          this.rep0 = dist;
        }
        len = this.lenDecode(this.repLenChoice, this.repLenLow, this.repLenMid,
          this.repLenHigh, posState) + MATCH_MIN_LEN;
        this.state = this.state < 7 ? 8 : 11;
      } else {
        this.rep3 = this.rep2;
        this.rep2 = this.rep1;
        this.rep1 = this.rep0;
        len = this.lenDecode(this.lenChoice, this.lenLow, this.lenMid, this.lenHigh,
          posState) + MATCH_MIN_LEN;
        this.state = this.state < 7 ? 7 : 10;

        const lenState = len - MATCH_MIN_LEN < NUM_LEN_TO_POS_STATES
          ? len - MATCH_MIN_LEN : NUM_LEN_TO_POS_STATES - 1;
        const posSlot = this.bitTree(this.posSlot, lenState * 64, 6);
        if (posSlot < 4) {
          this.rep0 = posSlot;
        } else {
          const numDirectBits = (posSlot >>> 1) - 1;
          this.rep0 = (2 | (posSlot & 1)) << numDirectBits;
          if (posSlot < 14) {
            this.rep0 += this.bitTreeReverse(this.specPos, this.rep0 - posSlot - 1, numDirectBits);
          } else {
            this.rep0 += this.directBits(numDirectBits - NUM_ALIGN_BITS) << NUM_ALIGN_BITS;
            this.rep0 += this.bitTreeReverse(this.align, 0, NUM_ALIGN_BITS);
            if (this.rep0 === 0xFFFFFFFF) {
              // end marker
              break;
            }
          }
        }
      }

      if (this.rep0 >= pos) {
        throw new Error('lzma: distance out of range');
      }
      const n = Math.min(len, outEnd - pos);
      let from = pos - this.rep0 - 1;
      for (let i = 0; i < n; i++) {
        out[pos++] = out[from++];
      }
    }
    return pos - outStart;
  }

  /** LZMA2 chunk 解码：把 input 中的 LZMA2 流解到 out（从 outPos 起连续写） */
  decodeLzma2(input: Uint8Array, out: Uint8Array, outStart: number): number {
    this.inBuf = input;
    let p = 0;
    let pos = outStart;
    const outEnd = out.length;

    while (p < input.length && pos < outEnd) {
      const control = input[p++];
      if (control === 0) {
        break;
      }
      if (control === 1 || control === 2) {
        const size = ((input[p] << 8) | input[p + 1]) + 1;
        p += 2;
        if (control === 1) {
          this.rep0 = 0;
          this.rep1 = 0;
          this.rep2 = 0;
          this.rep3 = 0;
        }
        const n = Math.min(size, outEnd - pos);
        out.set(input.subarray(p, p + n), pos);
        pos += n;
        p += size;
        continue;
      }

      const unpackSize = ((control & 0x1F) << 16) + (((input[p] << 8) | input[p + 1]) + 1);
      p += 2;
      const packSize = ((input[p] << 8) | input[p + 1]) + 1;
      p += 2;
      const reset = (control >>> 5) & 0x03;
      if (reset >= 2) {
        const propsByte = input[p++];
        this.setPropsByte(propsByte);
      }
      if (reset >= 1) {
        this.resetState();
      }
      if (reset === 3) {
        this.rep0 = 0;
        this.rep1 = 0;
        this.rep2 = 0;
        this.rep3 = 0;
      }

      // 单个 LZMA chunk：range coder 重新初始化
      this.inPos = p;
      this.inEnd = p + packSize;
      this.rangeInit();
      const chunkEnd = Math.min(pos + unpackSize, outEnd);
      this.decodeLoop(out, pos, chunkEnd);
      pos = chunkEnd;
      p += packSize;
    }
    return pos - outStart;
  }
}

/** 7z 中 LZMA 的属性（5 字节）解析 */
export class LzmaPropsInfo {
  lc: number = 3;
  lp: number = 0;
  pb: number = 2;
  dictSize: number = 0;

  static parse(props: Uint8Array): LzmaPropsInfo {
    const info = new LzmaPropsInfo();
    if (props.length >= 1) {
      const d = props[0];
      info.lc = d % 9;
      info.lp = Math.floor(d / 9) % 5;
      info.pb = Math.floor(d / 45);
    }
    if (props.length >= 5) {
      info.dictSize = (props[1] | (props[2] << 8) | (props[3] << 16) | (props[4] << 24)) >>> 0;
    }
    return info;
  }
}

