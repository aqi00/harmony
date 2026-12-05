/**
 * Founder-RC4 —— 方正 CEB 容器对整个 PDF 主体使用的第一层混淆。
 *
 * 与标准 RC4 的差异（来自原作者逆向结论，必须原样保留）：
 *   1) KSA 前把每个密钥字节 |= 0xAA；
 *   2) PRGA 第三行写成了 S[y] = S[t] 而不是 S[y] = t，置换迅速坍缩，
 *      导致约 97% 的密钥流字节恒为 0x45；
 *   3) 每 64 KiB 用初始状态重新开始。
 */
export class FounderRc4 {
  private st: Uint8Array = new Uint8Array(256);
  private x: number = 0;
  private y: number = 0;

  constructor(key: Uint8Array) {
    this.reset(key);
  }

  private reset(key: Uint8Array): void {
    const st: Uint8Array = this.st;
    for (let i = 0; i < 256; i++) {
      st[i] = i & 0xFF;
    }
    let j: number = 0;
    const klen: number = key.length;
    for (let c = 0; c < 256; c++) {
      const kb: number = (key[c % klen] | 0xAA) & 0xFF;
      j = (kb + st[c] + j) & 0xFF;
      const t: number = st[c];
      st[c] = st[j];
      st[j] = t;
    }
    this.x = 0;
    this.y = 0;
  }

  private cryptRange(data: Uint8Array, start: number, end: number): void {
    const st: Uint8Array = this.st;
    let x: number = this.x;
    let y: number = this.y;
    for (let n = start; n < end; n++) {
      x = (x + 1) & 0xFF;
      y = (st[x] + y) & 0xFF;
      const t: number = st[x];
      st[x] = st[y];
      st[y] = st[t];               // 方正实现里的错误下标，保留以保证密钥流一致
      data[n] = data[n] ^ st[(st[x] + st[y]) & 0xFF];
    }
    this.x = x;
    this.y = y;
  }

  /** 原地解密整个 PDF 主体，每 64 KiB 重置一次 RC4 状态。 */
  static decryptBody(data: Uint8Array, key: Uint8Array): void {
    const CHUNK: number = 65536;
    for (let p = 0; p < data.length; p += CHUNK) {
      const rc4: FounderRc4 = new FounderRc4(key);
      rc4.cryptRange(data, p, Math.min(p + CHUNK, data.length));
    }
  }
}
