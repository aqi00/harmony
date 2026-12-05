/**
 * CCITT Group 4 (T.6) 二值图像解码器 —— 纯 TS 实现。
 * 输出：out[row * width + col] = 0(白) / 1(黑)
 */

const MODE_PASS = 1;
const MODE_HORIZONTAL = 2;
const MODE_V0 = 3;
const MODE_VR1 = 4;
const MODE_VR2 = 5;
const MODE_VR3 = 6;
const MODE_VL1 = 7;
const MODE_VL2 = 8;
const MODE_VL3 = 9;
const MODE_EOL = 10;

class BitReader {
  data: Uint8Array;
  pos: number = 0;
  buf: number = 0;
  cnt: number = 0;

  constructor(data: Uint8Array) {
    this.data = data;
  }

  /** 保证缓冲区至少 n 位（不足补 0） */
  private fill(n: number): void {
    while (this.cnt < n) {
      const b = this.pos < this.data.length ? this.data[this.pos++] : 0;
      this.buf = ((this.buf << 8) | b) >>> 0;
      this.cnt += 8;
    }
  }

  peek(n: number): number {
    this.fill(n);
    return (this.buf >>> (this.cnt - n)) & ((1 << n) - 1);
  }

  skip(n: number): void {
    this.cnt -= n;
    if (this.cnt <= 0) {
      this.cnt = 0;
      this.buf = 0;
    } else {
      this.buf = this.buf & ((1 << this.cnt) - 1);
    }
  }

  /** 行末按字节对齐：丢弃当前字节内剩余的填充位 */
  align(): void {
    const pad = this.cnt % 8;
    if (pad > 0) {
      this.skip(pad);
    }
  }
}

/** 编码表项：[code, bitLength, runLength] */
class CodeEntry {
  code: number;
  len: number;
  run: number;

  constructor(code: number, len: number, run: number) {
    this.code = code;
    this.len = len;
    this.run = run;
  }
}

function entries(list: number[][]): CodeEntry[] {
  const out: CodeEntry[] = [];
  for (let i = 0; i < list.length; i++) {
    out.push(new CodeEntry(list[i][0], list[i][1], list[i][2]));
  }
  return out;
}

export class G4Decoder {
  private br: BitReader;
  private width: number;
  private height: number;
  private out: Uint8Array;
  private whiteTable: Uint16Array = new Uint16Array(8192);
  private blackTable: Uint16Array = new Uint16Array(8192);
  private modeTable: Uint8Array = new Uint8Array(8192);

  constructor(data: Uint8Array, width: number, height: number, out: Uint8Array) {
    this.br = new BitReader(data);
    this.width = width;
    this.height = height;
    this.out = out;
    G4Decoder.ensureTables();
    this.whiteTable = G4Decoder.whiteTable;
    this.blackTable = G4Decoder.blackTable;
    this.modeTable = G4Decoder.modeTable;
  }

  /** 解码一页（多 strip 时由 Tiff 分批调用，每次用新的 G4Decoder） */
  static decode(data: Uint8Array, width: number, height: number, bits: Uint8Array): void {
    const dec = new G4Decoder(data, width, height, bits);
    dec.run();
  }

  private run(): void {
    const width = this.width;
    let ref: number[] = [];
    for (let row = 0; row < this.height; row++) {
      if (this.br.pos >= this.br.data.length) {
        break;
      }
      // T.6 行与行之间不按字节对齐；若遇到按字节对齐的编码器，可在此调用 this.br.align()
      const cur: number[] = [];
      let a0 = -1;
      let color = 0;
      let guard = 0;
      while (a0 < width) {
        guard++;
        if (guard > width * 2 + 1000) {
          break;
        }
        // 找 b1：参考行上 a0 右侧、颜色与 a0 相反的变化点
        let b1 = width;
        let b1Index = -1;
        const needParity = color === 0 ? 0 : 1;
        for (let i = 0; i < ref.length; i++) {
          if (ref[i] > a0 && (i & 1) === needParity) {
            b1 = ref[i];
            b1Index = i;
            break;
          }
        }
        const mode = this.readMode();
        if (mode === MODE_EOL) {
          break;
        }
        if (mode === MODE_PASS) {
          let b2 = width;
          if (b1Index >= 0 && b1Index + 1 < ref.length) {
            b2 = ref[b1Index + 1];
          }
          if (b2 <= a0) {
            break;
          }
          a0 = b2;
          continue;
        }
        if (mode === MODE_HORIZONTAL) {
          const r1 = this.readRun(color);
          const r2 = this.readRun(1 - color);
          // 游程从 a0 起算；行首（a0=-1）从 0 起算
          const base = a0 < 0 ? 0 : a0;
          let a1 = base + r1;
          let a2 = a1 + r2;
          if (a1 > width) {
            a1 = width;
          }
          if (a2 > width) {
            a2 = width;
          }
          cur.push(a1);
          cur.push(a2);
          a0 = a2;
          continue;
        }
        let delta = 0;
        if (mode === MODE_V0) {
          delta = 0;
        } else if (mode === MODE_VR1) {
          delta = 1;
        } else if (mode === MODE_VR2) {
          delta = 2;
        } else if (mode === MODE_VR3) {
          delta = 3;
        } else if (mode === MODE_VL1) {
          delta = -1;
        } else if (mode === MODE_VL2) {
          delta = -2;
        } else if (mode === MODE_VL3) {
          delta = -3;
        }
        let a1 = b1 + delta;
        if (a1 < 0) {
          a1 = 0;
        }
        if (a1 > width) {
          a1 = width;
        }
        cur.push(a1);
        color ^= 1;
        a0 = a1;
      }
      this.fillRow(cur, row);
      ref = cur;
    }
  }

  private fillRow(transitions: number[], row: number): void {
    const width = this.width;
    const base = row * width;
    const out = this.out;
    let x = 0;
    let color = 0;
    for (let i = 0; i < transitions.length; i++) {
      let t = transitions[i];
      if (t > width) {
        t = width;
      }
      if (t < x) {
        continue;
      }
      if (color === 1) {
        for (let p = x; p < t; p++) {
          out[base + p] = 1;
        }
      }
      x = t;
      color ^= 1;
    }
    if (color === 1) {
      for (let p = x; p < width; p++) {
        out[base + p] = 1;
      }
    }
  }

  private readMode(): number {
    const peek = this.br.peek(13);
    const v = this.modeTable[peek];
    if (v === 0) {
      throw new Error('g4: invalid mode code');
    }
    // 低 4 位是码长，高 4 位是模式
    const mode = v >>> 4;
    const len = v & 0x0F;
    this.br.skip(len);
    return mode;
  }

  private readRun(color: number): number {
    let total = 0;
    const table = color === 0 ? this.whiteTable : this.blackTable;
    for (;;) {
      const peek = this.br.peek(13);
      const v = table[peek];
      if (v === 0xFFFF) {
        throw new Error('g4: invalid run code');
      }
      const len = v >>> 12;
      const run = v & 0x0FFF;
      this.br.skip(len);
      total += run;
      if (run < 64) {
        return total;
      }
      if (total > 100000) {
        throw new Error('g4: run overflow');
      }
    }
  }

  // ---------------- 静态编码表 ----------------

  private static whiteTable: Uint16Array = new Uint16Array(8192);
  private static blackTable: Uint16Array = new Uint16Array(8192);
  private static modeTable: Uint8Array = new Uint8Array(8192);
  private static tablesReady: boolean = false;

  private static ensureTables(): void {
    if (G4Decoder.tablesReady) {
      return;
    }
    G4Decoder.tablesReady = true;
    const modeTable = G4Decoder.modeTable;
    G4Decoder.buildMode(modeTable, MODE_PASS, 0x1, 4);      // 0001
    G4Decoder.buildMode(modeTable, MODE_HORIZONTAL, 0x1, 3); // 001
    G4Decoder.buildMode(modeTable, MODE_V0, 0x1, 1);         // 1
    G4Decoder.buildMode(modeTable, MODE_VR1, 0x3, 3);        // 011
    G4Decoder.buildMode(modeTable, MODE_VR2, 0x3, 6);        // 000011
    G4Decoder.buildMode(modeTable, MODE_VR3, 0x3, 7);        // 0000011
    G4Decoder.buildMode(modeTable, MODE_VL1, 0x2, 3);        // 010
    G4Decoder.buildMode(modeTable, MODE_VL2, 0x2, 6);        // 000010
    G4Decoder.buildMode(modeTable, MODE_VL3, 0x2, 7);        // 0000010
    G4Decoder.buildMode(modeTable, MODE_EOL, 0x1, 12);       // 000000000001

    const white = G4Decoder.whiteTable;
    const black = G4Decoder.blackTable;
    white.fill(0xFFFF);
    black.fill(0xFFFF);
    G4Decoder.fillRuns(white, G4Decoder.WHITE_CODES);
    G4Decoder.fillRuns(black, G4Decoder.BLACK_CODES);
  }

  private static buildMode(table: Uint8Array, mode: number, code: number, len: number): void {
    const shift = 13 - len;
    const base = code << shift;
    const count = 1 << shift;
    for (let i = 0; i < count; i++) {
      table[base + i] = (mode << 4) | len;
    }
  }

  private static fillRuns(table: Uint16Array, list: number[][]): void {
    for (let i = 0; i < list.length; i++) {
      const code = list[i][0];
      const len = list[i][1];
      const run = list[i][2];
      const shift = 13 - len;
      const base = code << shift;
      const count = 1 << shift;
      const value = (len << 12) | run;
      for (let k = 0; k < count; k++) {
        table[base + k] = value;
      }
    }
  }

  /** 白游程编码表：[code, len, run] */
  private static WHITE_CODES: number[][] = [
    [0x35, 8, 0], [0x07, 6, 1], [0x07, 4, 2], [0x08, 4, 3], [0x0B, 4, 4],
    [0x0C, 4, 5], [0x0E, 4, 6], [0x0F, 4, 7], [0x13, 5, 8], [0x14, 5, 9],
    [0x07, 5, 10], [0x08, 5, 11], [0x08, 6, 12], [0x03, 6, 13], [0x34, 6, 14],
    [0x35, 6, 15], [0x2A, 6, 16], [0x2B, 6, 17], [0x27, 7, 18], [0x0C, 7, 19],
    [0x08, 7, 20], [0x17, 7, 21], [0x03, 7, 22], [0x04, 7, 23], [0x28, 7, 24],
    [0x2B, 7, 25], [0x13, 7, 26], [0x24, 7, 27], [0x18, 7, 28], [0x02, 8, 29],
    [0x03, 8, 30], [0x1A, 8, 31], [0x1B, 8, 32], [0x12, 8, 33], [0x13, 8, 34],
    [0x14, 8, 35], [0x15, 8, 36], [0x16, 8, 37], [0x17, 8, 38], [0x28, 8, 39],
    [0x29, 8, 40], [0x2A, 8, 41], [0x2B, 8, 42], [0x2C, 8, 43], [0x2D, 8, 44],
    [0x04, 8, 45], [0x05, 8, 46], [0x0A, 8, 47], [0x0B, 8, 48], [0x52, 8, 49],
    [0x53, 8, 50], [0x54, 8, 51], [0x55, 8, 52], [0x24, 8, 53], [0x25, 8, 54],
    [0x58, 8, 55], [0x59, 8, 56], [0x5A, 8, 57], [0x5B, 8, 58], [0x4A, 8, 59],
    [0x4B, 8, 60], [0x32, 8, 61], [0x33, 8, 62], [0x34, 8, 63],
    // 附加游程（makeup）
    [0x1B, 5, 64], [0x12, 5, 128], [0x17, 6, 192], [0x37, 7, 256],
    [0x36, 8, 320], [0x37, 8, 384], [0x64, 8, 448], [0x65, 8, 512],
    [0x68, 8, 576], [0x67, 8, 640], [0xCC, 9, 704], [0xCD, 9, 768],
    [0xD2, 9, 832], [0xD3, 9, 896], [0xD4, 9, 960], [0xD5, 9, 1024],
    [0xD6, 9, 1088], [0xD7, 9, 1152], [0xD8, 9, 1216], [0xD9, 9, 1280],
    [0xDA, 9, 1344], [0xDB, 9, 1408], [0x98, 9, 1472], [0x99, 9, 1536],
    [0x9A, 9, 1600], [0x18, 6, 1664], [0x9B, 9, 1728]
  ];

  /** 黑游程编码表：[code, len, run] */
  private static BLACK_CODES: number[][] = [
    [0x37, 10, 0], [0x02, 3, 1], [0x03, 2, 2], [0x02, 2, 3], [0x03, 3, 4],
    [0x03, 4, 5], [0x02, 4, 6], [0x03, 5, 7], [0x05, 6, 8], [0x04, 6, 9],
    [0x04, 7, 10], [0x05, 7, 11], [0x07, 7, 12], [0x04, 8, 13], [0x07, 8, 14],
    [0x18, 9, 15], [0x17, 10, 16], [0x18, 10, 17], [0x08, 10, 18], [0x67, 11, 19],
    [0x68, 11, 20], [0x6C, 11, 21], [0x37, 11, 22], [0x28, 11, 23], [0x17, 11, 24],
    [0x18, 11, 25], [0xCA, 12, 26], [0xCB, 12, 27], [0xCC, 12, 28], [0xCD, 12, 29],
    [0x68, 12, 30], [0x69, 12, 31], [0x6A, 12, 32], [0x6B, 12, 33], [0xD2, 12, 34],
    [0xD3, 12, 35], [0xD4, 12, 36], [0xD5, 12, 37], [0xD6, 12, 38], [0xD7, 12, 39],
    [0x6C, 12, 40], [0x6D, 12, 41], [0xDA, 12, 42], [0xDB, 12, 43], [0x54, 12, 44],
    [0x55, 12, 45], [0x56, 12, 46], [0x57, 12, 47], [0x64, 12, 48], [0x65, 12, 49],
    [0x52, 12, 50], [0x53, 12, 51], [0x24, 12, 52], [0x37, 12, 53], [0x38, 12, 54],
    [0x27, 12, 55], [0x28, 12, 56], [0x58, 12, 57], [0x59, 12, 58], [0x2B, 12, 59],
    [0x2C, 12, 60], [0x5A, 12, 61], [0x66, 12, 62], [0x67, 12, 63],
    // 附加游程（makeup）
    [0x0F, 10, 64], [0xC8, 12, 128], [0xC9, 12, 192], [0x5B, 12, 256],
    [0x33, 12, 320], [0x34, 12, 384], [0x35, 12, 448], [0x6C, 13, 512],
    [0x6D, 13, 576], [0x4A, 13, 640], [0x4B, 13, 704], [0x4C, 13, 768],
    [0x4D, 13, 832], [0x72, 13, 896], [0x73, 13, 960], [0x74, 13, 1024],
    [0x75, 13, 1088], [0x76, 13, 1152], [0x77, 13, 1216], [0x52, 13, 1280],
    [0x53, 13, 1344], [0x54, 13, 1408], [0x55, 13, 1472], [0x5A, 13, 1536],
    [0x5B, 13, 1600], [0x64, 13, 1664], [0x65, 13, 1728]
  ];
}
