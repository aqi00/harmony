/** UTF-8 / Latin1 字符串解码（避免依赖 Node/ArkTS 的 TextDecoder） */
export class Utf8 {
  static decode(data: Uint8Array, start: number, end: number): string {
    let out = '';
    let i = start;
    while (i < end) {
      const b0 = data[i++];
      if (b0 < 0x80) {
        out += String.fromCharCode(b0);
        continue;
      }
      if (b0 < 0xC0) {
        out += '\uFFFD';
        continue;
      }
      let need = 1;
      let cp = 0;
      if (b0 < 0xE0) {
        need = 1;
        cp = b0 & 0x1F;
      } else if (b0 < 0xF0) {
        need = 2;
        cp = b0 & 0x0F;
      } else {
        need = 3;
        cp = b0 & 0x07;
      }
      if (i + need > end) {
        out += '\uFFFD';
        break;
      }
      for (let k = 0; k < need; k++) {
        const bn = data[i++];
        if ((bn & 0xC0) !== 0x80) {
          out += '\uFFFD';
          cp = -1;
          break;
        }
        cp = (cp << 6) | (bn & 0x3F);
      }
      if (cp >= 0) {
        if (cp > 0xFFFF) {
          cp -= 0x10000;
          out += String.fromCharCode(0xD800 + (cp >> 10)) + String.fromCharCode(0xDC00 + (cp & 0x3FF));
        } else {
          out += String.fromCharCode(cp);
        }
      }
    }
    return out;
  }

  /** ZIP 无 UTF-8 标记时的兜底：按 Latin1 取字节 */
  static decodeLatin1(data: Uint8Array, start: number, end: number): string {
    let out = '';
    for (let i = start; i < end; i++) {
      out += String.fromCharCode(data[i]);
    }
    return out;
  }

  /** 判断 UTF-16 解码（7z 文件名） */
  static decodeUtf16LE(data: Uint8Array, start: number, end: number): string {
    let out = '';
    for (let i = start; i + 1 < end; i += 2) {
      out += String.fromCharCode(data[i] | (data[i + 1] << 8));
    }
    return out;
  }
}
