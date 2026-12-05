/**
 * RSA-512 解包 3DES 密钥。
 *
 * CEB 容器里 64 字节的段 5 是 RSA 加密后的 3DES 密钥：
 *   明文 = RSA_public_decrypt(段 5)，其中 明文[0..3] 是长度（24），其后是密钥。
 * 模数 N / 指数 E 是方正源码里硬编码的两个 512-bit 常量（按小端 BIGNUM limb 解读）。
 *
 * ArkTS 没有方便的大整数库，这里用 16 位 limb + Montgomery 模乘自行实现
 * 模幂（512 位，约 512 次平方 + 256 次乘法，几十毫秒级）。
 */
export class RsaUnwrap {
  /** 模数 N（小端字节序，与方正 BIGNUM 一致）。 */
  private static readonly KEY_N_HEX: string =
    '91437cd83d0722ce410bd96ca80cff34895a315e25128bc32529d5f614e45097' +
      'e12e450c68daf1ad8d8e740ab708564f4f317b8012c44856de567d58522497db';
  /** 公钥指数 E（小端字节序）。 */
  private static readonly KEY_E_HEX: string =
    'f384ff17a8165a0eceb0a526f54412a99a88ec6968b5e14faf7a08bee92ffde3' +
      '5b18c54697d86ecc639700e642bc91757e522dc5ef4c95ccd746d2d259db00c5';

  private static readonly LIMBS: number = 32;
  private static readonly BASE: number = 65536;

  /** 解出 3DES 密钥；失败返回空数组。 */
  static unwrap(wrapped: Uint8Array): Uint8Array {
    const k: number = RsaUnwrap.LIMBS;
    const n: number[] = RsaUnwrap.bytesToLimbs(RsaUnwrap.hexToBytes(RsaUnwrap.KEY_N_HEX));
    const e: number[] = RsaUnwrap.bytesToLimbs(RsaUnwrap.hexToBytes(RsaUnwrap.KEY_E_HEX));
    const c: number[] = RsaUnwrap.bytesToLimbs(wrapped);
    const n0inv: number = RsaUnwrap.computeN0Inv(n[0]);

    // R mod n = 2^(16k) mod n；R2 = 2^(32k) mod n
    let rmod: number[] = RsaUnwrap.one(k);
    for (let i = 0; i < 16 * k; i++) {
      rmod = RsaUnwrap.doubleMod(rmod, n);
    }
    let r2: number[] = rmod.slice();
    for (let i = 0; i < 16 * k; i++) {
      r2 = RsaUnwrap.doubleMod(r2, n);
    }

    let base: number[] = RsaUnwrap.montMul(c, r2, n, n0inv);
    let acc: number[] = rmod.slice();
    for (let bit = 16 * k - 1; bit >= 0; bit--) {
      acc = RsaUnwrap.montMul(acc, acc, n, n0inv);
      if (RsaUnwrap.getBit(e, bit) === 1) {
        acc = RsaUnwrap.montMul(acc, base, n, n0inv);
      }
    }
    acc = RsaUnwrap.montMul(acc, RsaUnwrap.one(k), n, n0inv);

    const plain: Uint8Array = RsaUnwrap.limbsToBytes(acc, 64);
    const len: number = RsaUnwrap.u32le(plain, 0);
    if (len <= 0 || len > 32 || 4 + len > plain.length) {
      return new Uint8Array(0);
    }
    return plain.slice(4, 4 + len);
  }

  // ---------------- 大整数基础运算（16 位 limb，小端） ----------------

  private static one(k: number): number[] {
    const a: number[] = new Array<number>(k).fill(0);
    a[0] = 1;
    return a;
  }

  private static bytesToLimbs(bytes: Uint8Array): number[] {
    const k: number = RsaUnwrap.LIMBS;
    const out: number[] = new Array<number>(k).fill(0);
    const m: number = Math.min(k, Math.floor(bytes.length / 2));
    for (let i = 0; i < m; i++) {
      out[i] = bytes[i * 2] | (bytes[i * 2 + 1] << 8);
    }
    return out;
  }

  private static limbsToBytes(limbs: number[], size: number): Uint8Array {
    const out: Uint8Array = new Uint8Array(size);
    const m: number = Math.min(limbs.length, Math.floor(size / 2));
    for (let i = 0; i < m; i++) {
      out[i * 2] = limbs[i] & 0xFF;
      out[i * 2 + 1] = (limbs[i] >>> 8) & 0xFF;
    }
    return out;
  }

  private static u32le(b: Uint8Array, off: number): number {
    return ((b[off] | (b[off + 1] << 8) | (b[off + 2] << 16) | (b[off + 3] << 24)) >>> 0);
  }

  private static hexToBytes(hex: string): Uint8Array {
    const n: number = Math.floor(hex.length / 2);
    const out: Uint8Array = new Uint8Array(n);
    for (let i = 0; i < n; i++) {
      out[i] = parseInt(hex.substring(i * 2, i * 2 + 2), 16);
    }
    return out;
  }

  private static getBit(limbs: number[], idx: number): number {
    const li: number = Math.floor(idx / 16);
    const bi: number = idx % 16;
    return (limbs[li] >>> bi) & 1;
  }

  private static cmp(a: number[], b: number[]): number {
    for (let i = a.length - 1; i >= 0; i--) {
      if (a[i] !== b[i]) {
        return a[i] > b[i] ? 1 : -1;
      }
    }
    return 0;
  }

  private static subInPlace(a: number[], b: number[]): void {
    let borrow: number = 0;
    for (let i = 0; i < a.length; i++) {
      let v: number = a[i] - b[i] - borrow;
      if (v < 0) {
        v += RsaUnwrap.BASE;
        borrow = 1;
      } else {
        borrow = 0;
      }
      a[i] = v;
    }
  }

  /** x = 2x mod n。 */
  private static doubleMod(x: number[], n: number[]): number[] {
    const k: number = x.length;
    const out: number[] = new Array<number>(k).fill(0);
    let carry: number = 0;
    for (let i = 0; i < k; i++) {
      const v: number = (x[i] << 1) + carry;
      out[i] = v & 0xFFFF;
      carry = v >>> 16;
    }
    if (carry !== 0 || RsaUnwrap.cmp(out, n) >= 0) {
      RsaUnwrap.subInPlace(out, n);
    }
    return out;
  }

  /** -n0^{-1} mod 2^16（Newton 迭代）。 */
  private static computeN0Inv(n0: number): number {
    let inv: number = 1;
    for (let i = 0; i < 5; i++) {
      inv = (inv * (2 - ((n0 * inv) & 0xFFFF))) & 0xFFFF;
    }
    return (RsaUnwrap.BASE - inv) & 0xFFFF;
  }

  /** Montgomery 模乘（CIOS），输入输出均为普通 16 位 limb。 */
  private static montMul(a: number[], b: number[], n: number[], n0inv: number): number[] {
    const k: number = a.length;
    const t: number[] = new Array<number>(k + 2).fill(0);
    for (let i = 0; i < k; i++) {
      const bi: number = b[i];
      let carry: number = 0;
      for (let j = 0; j < k; j++) {
        const s: number = t[j] + a[j] * bi + carry;
        t[j] = s & 0xFFFF;
        carry = Math.floor(s / RsaUnwrap.BASE);
      }
      t[k] += carry;
      t[k + 1] = Math.floor(t[k] / RsaUnwrap.BASE);
      t[k] = t[k] & 0xFFFF;

      const m: number = ((t[0] * n0inv) & 0xFFFF);
      let c2: number = Math.floor((t[0] + m * n[0]) / RsaUnwrap.BASE);
      for (let j = 1; j < k; j++) {
        const s: number = t[j] + m * n[j] + c2;
        t[j - 1] = s & 0xFFFF;
        c2 = Math.floor(s / RsaUnwrap.BASE);
      }
      const s2: number = t[k] + c2;
      t[k - 1] = s2 & 0xFFFF;
      t[k] = t[k + 1] + Math.floor(s2 / RsaUnwrap.BASE);
    }
    const out: number[] = t.slice(0, k);
    if (t[k] !== 0 || RsaUnwrap.cmp(out, n) >= 0) {
      RsaUnwrap.subInPlace(out, n);
    }
    return out;
  }
}
