/**
 * 纯 ArkTS 的 DES / 3DES（EDE）实现。
 *
 * CEB 的 PDF stream 使用 3DES 再次加密：模式由算法 ID 低位决定
 *   0 = 不加密，1 = 3DES-OFB，2 = 3DES-CFB（64 位段）。
 * IV 固定为密钥前 8 字节，且每 256 字节重新初始化。
 *
 * OFB 每一块都与明文无关，而每个 256 字节分块的 IV 又完全相同，
 * 因此整个文件的密钥流就是同一段 256 字节循环 —— 只需算一次，
 * 之后逐字节异或，速度足够在手机上处理 MB 级文档。
 */
export class Des {

  private static readonly IP: number[] = [
    58, 50, 42, 34, 26, 18, 10, 2, 60, 52, 44, 36, 28, 20, 12, 4,
    62, 54, 46, 38, 30, 22, 14, 6, 64, 56, 48, 40, 32, 24, 16, 8,
    57, 49, 41, 33, 25, 17, 9, 1, 59, 51, 43, 35, 27, 19, 11, 3,
    61, 53, 45, 37, 29, 21, 13, 5, 63, 55, 47, 39, 31, 23, 15, 7
  ];

  private static readonly FP: number[] = [
    40, 8, 48, 16, 56, 24, 64, 32, 39, 7, 47, 15, 55, 23, 63, 31,
    38, 6, 46, 14, 54, 22, 62, 30, 37, 5, 45, 13, 53, 21, 61, 29,
    36, 4, 44, 12, 52, 20, 60, 28, 35, 3, 43, 11, 51, 19, 59, 27,
    34, 2, 42, 10, 50, 18, 58, 26, 33, 1, 41, 9, 49, 17, 57, 25
  ];

  private static readonly P: number[] = [
    16, 7, 20, 21, 29, 12, 28, 17, 1, 15, 23, 26, 5, 18, 31, 10,
    2, 8, 24, 14, 32, 27, 3, 9, 19, 13, 30, 6, 22, 11, 4, 25
  ];

  private static readonly PC1: number[] = [
    57, 49, 41, 33, 25, 17, 9, 1, 58, 50, 42, 34, 26, 18, 10,
    2, 59, 51, 43, 35, 27, 19, 11, 3, 60, 52, 44, 36,
    63, 55, 47, 39, 31, 23, 15, 7, 62, 54, 46, 38, 30, 22, 14,
    6, 61, 53, 45, 37, 29, 21, 13, 5, 28, 20, 12, 4
  ];

  private static readonly PC2: number[] = [
    14, 17, 11, 24, 1, 5, 3, 28, 15, 6, 21, 10, 23, 19, 12, 4,
    26, 8, 16, 7, 27, 20, 13, 2, 41, 52, 31, 37, 47, 55, 30, 40,
    51, 45, 33, 48, 44, 49, 39, 56, 34, 53, 46, 42, 50, 36, 29, 32
  ];

  private static readonly SHIFTS: number[] = [1, 1, 2, 2, 2, 2, 2, 2, 1, 2, 2, 2, 2, 2, 2, 1];

  private static readonly SBOX: number[][] = [
    [
      14, 4, 13, 1, 2, 15, 11, 8, 3, 10, 6, 12, 5, 9, 0, 7,
      0, 15, 7, 4, 14, 2, 13, 1, 10, 6, 12, 11, 9, 5, 3, 8,
      4, 1, 14, 8, 13, 6, 2, 11, 15, 12, 9, 7, 3, 10, 5, 0,
      15, 12, 8, 2, 4, 9, 1, 7, 5, 11, 3, 14, 10, 0, 6, 13
    ],
    [
      15, 1, 8, 14, 6, 11, 3, 4, 9, 7, 2, 13, 12, 0, 5, 10,
      3, 13, 4, 7, 15, 2, 8, 14, 12, 0, 1, 10, 6, 9, 11, 5,
      0, 14, 7, 11, 10, 4, 13, 1, 5, 8, 12, 6, 9, 3, 2, 15,
      13, 8, 10, 1, 3, 15, 4, 2, 11, 6, 7, 12, 0, 5, 14, 9
    ],
    [
      10, 0, 9, 14, 6, 3, 15, 5, 1, 13, 12, 7, 11, 4, 2, 8,
      13, 7, 0, 9, 3, 4, 6, 10, 2, 8, 5, 14, 12, 11, 15, 1,
      13, 6, 4, 9, 8, 15, 3, 0, 11, 1, 2, 12, 5, 10, 14, 7,
      1, 10, 13, 0, 6, 9, 8, 7, 4, 15, 14, 3, 11, 5, 2, 12
    ],
    [
      7, 13, 14, 3, 0, 6, 9, 10, 1, 2, 8, 5, 11, 12, 4, 15,
      13, 8, 11, 5, 6, 15, 0, 3, 4, 7, 2, 12, 1, 10, 14, 9,
      10, 6, 9, 0, 12, 11, 7, 13, 15, 1, 3, 14, 5, 2, 8, 4,
      3, 15, 0, 6, 10, 1, 13, 8, 9, 4, 5, 11, 12, 7, 2, 14
    ],
    [
      2, 12, 4, 1, 7, 10, 11, 6, 8, 5, 3, 15, 13, 0, 14, 9,
      14, 11, 2, 12, 4, 7, 13, 1, 5, 0, 15, 10, 3, 9, 8, 6,
      4, 2, 1, 11, 10, 13, 7, 8, 15, 9, 12, 5, 6, 3, 0, 14,
      11, 8, 12, 7, 1, 14, 2, 13, 6, 15, 0, 9, 10, 4, 5, 3
    ],
    [
      12, 1, 10, 15, 9, 2, 6, 8, 0, 13, 3, 4, 14, 7, 5, 11,
      10, 15, 4, 2, 7, 12, 9, 5, 6, 1, 13, 14, 0, 11, 3, 8,
      9, 14, 15, 5, 2, 8, 12, 3, 7, 0, 4, 10, 1, 13, 11, 6,
      4, 3, 2, 12, 9, 5, 15, 10, 11, 14, 1, 7, 6, 0, 8, 13
    ],
    [
      4, 11, 2, 14, 15, 0, 8, 13, 3, 12, 9, 7, 5, 10, 6, 1,
      13, 0, 11, 7, 4, 9, 1, 10, 14, 3, 5, 12, 2, 15, 8, 6,
      1, 4, 11, 13, 12, 3, 7, 14, 10, 15, 6, 8, 0, 5, 9, 2,
      6, 11, 13, 8, 1, 4, 10, 7, 9, 5, 0, 15, 14, 2, 3, 12
    ],
    [
      13, 2, 8, 4, 6, 15, 11, 1, 10, 9, 3, 14, 5, 0, 12, 7,
      1, 15, 13, 8, 10, 3, 7, 4, 12, 5, 6, 11, 0, 14, 9, 2,
      7, 11, 4, 1, 9, 12, 14, 2, 0, 6, 10, 13, 15, 3, 5, 8,
      2, 1, 14, 7, 4, 10, 8, 13, 15, 12, 9, 0, 3, 5, 6, 11
    ]
  ];

  /** 8×64 SP 表：S 盒输出放到 32 位预输出位置后再过 P 置换。 */
  private sp: number[][] = [];
  /** 16 轮子密钥，每轮 8 个 6-bit 分组。 */
  private subKeys: number[][] = [];

  constructor(key: Uint8Array) {
    this.buildSp();
    this.buildSubKeys(key);
  }

  private static permute(input: number[], table: number[]): number[] {
    const out: number[] = new Array<number>(table.length).fill(0);
    for (let i = 0; i < table.length; i++) {
      out[i] = input[table[i] - 1];
    }
    return out;
  }

  private static rotateLeft28(bits: number[], n: number): number[] {
    const out: number[] = new Array<number>(28).fill(0);
    for (let i = 0; i < 28; i++) {
      out[i] = bits[(i + n) % 28];
    }
    return out;
  }

  private buildSp(): void {
    for (let i = 0; i < 8; i++) {
      const tableRow: number[] = new Array<number>(64).fill(0);
      for (let x = 0; x < 64; x++) {
        // 6-bit 分组 -> S 盒行列：首尾两位是行，中间四位是列
        const sRow: number = ((x & 0x20) >>> 4) | (x & 1);
        const sCol: number = (x >>> 1) & 0x0F;
        const sVal: number = Des.SBOX[i][sRow * 16 + sCol];
        const bits: number[] = new Array<number>(32).fill(0);
        for (let b = 0; b < 4; b++) {
          bits[i * 4 + b] = (sVal >>> (3 - b)) & 1;
        }
        const perm: number[] = Des.permute(bits, Des.P);
        let v: number = 0;
        for (let b = 0; b < 32; b++) {
          v = ((v << 1) | perm[b]) >>> 0;
        }
        tableRow[x] = v >>> 0;
      }
      this.sp.push(tableRow);
    }
  }

  private buildSubKeys(key: Uint8Array): void {
    const keyBits: number[] = new Array<number>(64).fill(0);
    for (let i = 0; i < 64; i++) {
      keyBits[i] = (key[i >> 3] >>> (7 - (i & 7))) & 1;
    }
    const k56: number[] = Des.permute(keyBits, Des.PC1);
    let c: number[] = k56.slice(0, 28);
    let d: number[] = k56.slice(28, 56);
    for (let round = 0; round < 16; round++) {
      const sh: number = Des.SHIFTS[round];
      c = Des.rotateLeft28(c, sh);
      d = Des.rotateLeft28(d, sh);
      const cd: number[] = c.concat(d);
      const sk48: number[] = Des.permute(cd, Des.PC2);
      const groups: number[] = new Array<number>(8).fill(0);
      for (let g = 0; g < 8; g++) {
        let v: number = 0;
        for (let b = 0; b < 6; b++) {
          v = (v << 1) | sk48[g * 6 + b];
        }
        groups[g] = v & 0x3F;
      }
      this.subKeys.push(groups);
    }
  }

  private feistel(r: number, groups: number[]): number {
    // E 扩展后与 48 位子密钥按 6 位分组异或，再分别过 S 盒（已合并进 SP 表）
    const rotR: number = ((r >>> 1) | (r << 31)) >>> 0;
    const e0: number = ((rotR >>> 26) & 0x3F) ^ groups[0];
    const e1: number = ((r >>> 23) & 0x3F) ^ groups[1];
    const e2: number = ((r >>> 19) & 0x3F) ^ groups[2];
    const e3: number = ((r >>> 15) & 0x3F) ^ groups[3];
    const e4: number = ((r >>> 11) & 0x3F) ^ groups[4];
    const e5: number = ((r >>> 7) & 0x3F) ^ groups[5];
    const e6: number = ((r >>> 3) & 0x3F) ^ groups[6];
    const e7: number = ((((r & 0x1F) << 1) | (r >>> 31)) & 0x3F) ^ groups[7];
    const sp: number[][] = this.sp;
    let f: number = sp[0][e0];
    f = (f ^ sp[1][e1]) >>> 0;
    f = (f ^ sp[2][e2]) >>> 0;
    f = (f ^ sp[3][e3]) >>> 0;
    f = (f ^ sp[4][e4]) >>> 0;
    f = (f ^ sp[5][e5]) >>> 0;
    f = (f ^ sp[6][e6]) >>> 0;
    f = (f ^ sp[7][e7]) >>> 0;
    return f;
  }

  /** 单块 DES 加密：inBuf[inOff..+8] -> outBuf[outOff..+8]。 */
  encryptBlock(inBuf: Uint8Array, inOff: number, outBuf: Uint8Array, outOff: number): void {
    this.cryptBlock(inBuf, inOff, outBuf, outOff, false);
  }

  /** 单块 DES 解密。 */
  decryptBlock(inBuf: Uint8Array, inOff: number, outBuf: Uint8Array, outOff: number): void {
    this.cryptBlock(inBuf, inOff, outBuf, outOff, true);
  }

  private cryptBlock(inBuf: Uint8Array, inOff: number, outBuf: Uint8Array, outOff: number,
    reverse: boolean): void {
    // 初始置换 IP，得到 L0 / R0（MSB 为 1 号位）
    let l: number = 0;
    let r: number = 0;
    for (let i = 0; i < 64; i++) {
      const p: number = Des.IP[i];
      const bit: number = (inBuf[inOff + ((p - 1) >> 3)] >>> (7 - ((p - 1) & 7))) & 1;
      if (i < 32) {
        l = ((l << 1) | bit) >>> 0;
      } else {
        r = ((r << 1) | bit) >>> 0;
      }
    }
    for (let i = 0; i < 16; i++) {
      const ki: number = reverse ? 15 - i : i;
      const t: number = (l ^ this.feistel(r, this.subKeys[ki])) >>> 0;
      l = r;
      r = t;
    }
    // 预输出 = R16 || L16
    const preL: number = r;
    const preR: number = l;
    for (let i = 0; i < 64; i++) {
      const p: number = Des.FP[i];
      let bit: number = 0;
      if (p <= 32) {
        bit = (preL >>> (32 - p)) & 1;
      } else {
        bit = (preR >>> (64 - p)) & 1;
      }
      if (bit !== 0) {
        outBuf[outOff + (i >> 3)] |= (0x80 >>> (i & 7));
      } else {
        outBuf[outOff + (i >> 3)] &= (0xFF ^ (0x80 >>> (i & 7)));
      }
    }
  }
}

/** 3DES-EDE：先把 key 切成 K1/K2/K3；加密 = E_K3(D_K2(E_K1(x)))。 */
export class Des3 {
  private d1: Des;
  private d2: Des;
  private d3: Des;
  private iv: Uint8Array;

  constructor(key: Uint8Array) {
    const k1: Uint8Array = key.slice(0, 8);
    const k2: Uint8Array = key.slice(8, 16);
    const k3: Uint8Array = key.slice(16, 24);
    this.d1 = new Des(k1);
    this.d2 = new Des(k2);
    this.d3 = new Des(k3);
    this.iv = k1;
  }

  private encryptBlock(inBuf: Uint8Array, inOff: number, outBuf: Uint8Array, outOff: number): void {
    const tmp1: Uint8Array = new Uint8Array(8);
    const tmp2: Uint8Array = new Uint8Array(8);
    this.d1.encryptBlock(inBuf, inOff, tmp1, 0);
    this.d2.decryptBlock(tmp1, 0, tmp2, 0);
    this.d3.encryptBlock(tmp2, 0, outBuf, outOff);
  }

  private decryptBlock(inBuf: Uint8Array, inOff: number, outBuf: Uint8Array, outOff: number): void {
    const tmp1: Uint8Array = new Uint8Array(8);
    const tmp2: Uint8Array = new Uint8Array(8);
    this.d3.decryptBlock(inBuf, inOff, tmp1, 0);
    this.d2.encryptBlock(tmp1, 0, tmp2, 0);
    this.d1.decryptBlock(tmp2, 0, outBuf, outOff);
  }

  /**
   * OFB：每个 256 字节分块的 IV 相同，密钥流完全一样，
   * 因此只计算一次 256 字节密钥流，再循环异或即可。
   */
  ofbDecrypt(data: Uint8Array, start: number, length: number): void {
    const ks: Uint8Array = new Uint8Array(256);
    const reg: Uint8Array = new Uint8Array(8);
    for (let i = 0; i < 8; i++) {
      reg[i] = this.iv[i];
    }
    const block: Uint8Array = new Uint8Array(8);
    for (let b = 0; b < 32; b++) {
      this.encryptBlock(reg, 0, block, 0);
      for (let i = 0; i < 8; i++) {
        reg[i] = block[i];
        ks[b * 8 + i] = block[i];
      }
    }
    for (let i = 0; i < length; i++) {
      data[start + i] = data[start + i] ^ ks[i & 0xFF];
    }
  }

  /** CFB-64：每个 256 字节分块用 IV 重置，块内以密文反馈。 */
  cfb64Decrypt(data: Uint8Array, start: number, length: number): void {
    const ks: Uint8Array = new Uint8Array(8);
    let chunkOff: number = 0;
    while (chunkOff < length) {
      const chunkLen: number = Math.min(256, length - chunkOff);
      const reg: Uint8Array = new Uint8Array(8);
      for (let i = 0; i < 8; i++) {
        reg[i] = this.iv[i];
      }
      let p: number = 0;
      while (p < chunkLen) {
        this.encryptBlock(reg, 0, ks, 0);
        const n: number = Math.min(8, chunkLen - p);
        const cipher: Uint8Array = new Uint8Array(8);
        for (let i = 0; i < n; i++) {
          const c: number = data[start + chunkOff + p + i];
          cipher[i] = c;
          data[start + chunkOff + p + i] = c ^ ks[i];
        }
        for (let i = 0; i < 8; i++) {
          reg[i] = i < n ? cipher[i] : 0;
        }
        p += n;
      }
      chunkOff += chunkLen;
    }
  }
}
