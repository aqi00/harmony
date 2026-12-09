/**
 * 字节工具。
 *
 * CEBX 的 @XDA 容器与 SXC 结构流全部为小端序：偏移/长度是 u32le，
 * NValue 以 16 字节十六进制键保存。对应 Java 侧的 ByteBuffer/手写读写。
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

  static u16le(data: Uint8Array, off: number): number {
    return ((data[off] | (data[off + 1] << 8)) & 0xFFFF);
  }

  static u32le(data: Uint8Array, off: number): number {
    return ((data[off] | (data[off + 1] << 8) | (data[off + 2] << 16) | (data[off + 3] << 24)) >>> 0);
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
}
