/**
 * 字节工具 —— 替代 Java 侧 ByteBuffer / 手写大小端读写。
 * CEB 容器全部采用小端序：段表里 off/len 是 u32le，段数在 0x14 处是 u16le。
 */
export class Bytes {

  /** 按 ASCII 读取一段字节。 */
  static ascii(data: Uint8Array, off: number, len: number): string {
    let s: string = '';
    const end: number = Math.min(off + len, data.length);
    for (let i = off; i < end; i++) {
      s += String.fromCharCode(data[i]);
    }
    return s;
  }

  /** 读 NUL 结尾的可读字符串（最多 max 字节）。 */
  static cstring(data: Uint8Array, off: number, max: number): string {
    let s: string = '';
    const end: number = Math.min(off + max, data.length);
    for (let i = off; i < end; i++) {
      const b: number = data[i];
      if (b === 0) {
        break;
      }
      if (b >= 32 && b <= 126) {
        s += String.fromCharCode(b);
      }
    }
    return s;
  }

  static u16le(data: Uint8Array, off: number): number {
    return ((data[off] | (data[off + 1] << 8)) & 0xFFFF);
  }

  static u32le(data: Uint8Array, off: number): number {
    return ((data[off] | (data[off + 1] << 8) | (data[off + 2] << 16) | (data[off + 3] << 24)) >>> 0);
  }

  /** 在 data 中从 from 开始查找 pattern 的位置，找不到返回 -1。 */
  static indexOfBytes(data: Uint8Array, pattern: Uint8Array, from: number): number {
    const n: number = data.length;
    const m: number = pattern.length;
    if (m === 0) {
      return -1;
    }
    const first: number = pattern[0];
    const stop: number = n - m;
    for (let i = Math.max(0, from); i <= stop; i++) {
      if (data[i] !== first) {
        continue;
      }
      let ok: boolean = true;
      for (let j = 1; j < m; j++) {
        if (data[i + j] !== pattern[j]) {
          ok = false;
          break;
        }
      }
      if (ok) {
        return i;
      }
    }
    return -1;
  }

  /** 最后一次出现的位置。 */
  static lastIndexOfBytes(data: Uint8Array, pattern: Uint8Array): number {
    const n: number = data.length;
    const m: number = pattern.length;
    for (let i = n - m; i >= 0; i--) {
      let ok: boolean = true;
      for (let j = 0; j < m; j++) {
        if (data[i + j] !== pattern[j]) {
          ok = false;
          break;
        }
      }
      if (ok) {
        return i;
      }
    }
    return -1;
  }

  static sub(data: Uint8Array, off: number, len: number): Uint8Array {
    const end: number = Math.min(off + len, data.length);
    return data.slice(off, end);
  }

  static hexToBytes(hex: string): Uint8Array {
    const n: number = Math.floor(hex.length / 2);
    const out: Uint8Array = new Uint8Array(n);
    for (let i = 0; i < n; i++) {
      out[i] = parseInt(hex.substring(i * 2, i * 2 + 2), 16);
    }
    return out;
  }

  static toHex(data: Uint8Array, off: number, len: number): string {
    let s: string = '';
    const end: number = Math.min(off + len, data.length);
    for (let i = off; i < end; i++) {
      const v: number = data[i];
      s += (v < 16 ? '0' : '') + v.toString(16);
    }
    return s;
  }

  /** UTF-8 解码（非法序列用 U+FFFD 替换）。 */
  static utf8Decode(data: Uint8Array): string {
    let s: string = '';
    let i: number = 0;
    const n: number = data.length;
    while (i < n) {
      const b0: number = data[i];
      if (b0 < 0x80) {
        s += String.fromCharCode(b0);
        i++;
      } else if ((b0 & 0xE0) === 0xC0) {
        if (i + 1 < n && (data[i + 1] & 0xC0) === 0x80) {
          s += String.fromCharCode(((b0 & 0x1F) << 6) | (data[i + 1] & 0x3F));
          i += 2;
        } else {
          s += '\uFFFD';
          i++;
        }
      } else if ((b0 & 0xF0) === 0xE0) {
        if (i + 2 < n && (data[i + 1] & 0xC0) === 0x80 && (data[i + 2] & 0xC0) === 0x80) {
          s += String.fromCharCode(((b0 & 0x0F) << 12) | ((data[i + 1] & 0x3F) << 6) | (data[i + 2] & 0x3F));
          i += 3;
        } else {
          s += '\uFFFD';
          i++;
        }
      } else if ((b0 & 0xF8) === 0xF0) {
        if (i + 3 < n && (data[i + 1] & 0xC0) === 0x80 &&
          (data[i + 2] & 0xC0) === 0x80 && (data[i + 3] & 0xC0) === 0x80) {
          let cp: number = ((b0 & 0x07) << 18) | ((data[i + 1] & 0x3F) << 12) |
            ((data[i + 2] & 0x3F) << 6) | (data[i + 3] & 0x3F);
          cp -= 0x10000;
          s += String.fromCharCode(0xD800 + (cp >> 10), 0xDC00 + (cp & 0x3FF));
          i += 4;
        } else {
          s += '\uFFFD';
          i++;
        }
      } else {
        s += '\uFFFD';
        i++;
      }
    }
    return s;
  }

  /** 标准 Base64 编码（带 = 填充）。 */
  static base64Encode(data: Uint8Array): string {
    const tab: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    let s: string = '';
    let i: number = 0;
    const n: number = data.length;
    while (i + 3 <= n) {
      const v: number = (data[i] << 16) | (data[i + 1] << 8) | data[i + 2];
      s += tab.charAt((v >> 18) & 63) + tab.charAt((v >> 12) & 63) +
        tab.charAt((v >> 6) & 63) + tab.charAt(v & 63);
      i += 3;
    }
    const rem: number = n - i;
    if (rem === 1) {
      const v: number = data[i] << 16;
      s += tab.charAt((v >> 18) & 63) + tab.charAt((v >> 12) & 63) + '==';
    } else if (rem === 2) {
      const v: number = (data[i] << 16) | (data[i + 1] << 8);
      s += tab.charAt((v >> 18) & 63) + tab.charAt((v >> 12) & 63) +
        tab.charAt((v >> 6) & 63) + '=';
    }
    return s;
  }
}
