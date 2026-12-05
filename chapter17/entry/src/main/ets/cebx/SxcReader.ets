import { Bytes } from '../ceb/Bytes';
import { Inflate, InflateResult } from './Inflate';

/**
 * SXC 文件（CEBX 的逻辑 XML）读取器。
 *
 * 头部：'??SXC' + 版本 u32 + 16B 散列 + flags u8@25 + 段数 u8@26
 *       + 段数 ×（绝对偏移 u32, 长度 u32）。
 * 每个段内是首尾相接的 zlib 子流，段与子流的角色因页而异，
 * 因此只做“扫描 + 解压”，由上层按内容分类（文本池 / 双精度池 …）。
 */
export class SxcStream {
  section: number = 0;
  offset: number = 0;
  data: Uint8Array = new Uint8Array(0);

  constructor(section: number, offset: number, data: Uint8Array) {
    this.section = section;
    this.offset = offset;
    this.data = data;
  }
}

export class SxcReader {

  static isSxc(data: Uint8Array): boolean {
    return data.length > 27 &&
      data[0] === 0x3F && data[1] === 0x3F && data[2] === 0x53 &&
      data[3] === 0x58 && data[4] === 0x43;
  }

  /** 扫描全部分段，返回所有成功解压的 zlib 子流。 */
  static streams(data: Uint8Array): SxcStream[] {
    const out: SxcStream[] = [];
    if (!SxcReader.isSxc(data)) {
      return out;
    }
    const secCount: number = data[26];
    const offs: number[] = [];
    const sizes: number[] = [];
    let p: number = 27;
    for (let i = 0; i < secCount && p + 8 <= data.length; i++) {
      offs.push(Bytes.u32le(data, p));
      sizes.push(Bytes.u32le(data, p + 4));
      p += 8;
    }
    for (let i = 0; i < offs.length; i++) {
      const start: number = offs[i];
      if (start >= data.length) {
        continue;
      }
      const sec: Uint8Array = data.slice(start, Math.min(start + sizes[i], data.length));
      let j: number = 0;
      while (j < sec.length) {
        while (j < sec.length && sec[j] !== 0x78) {
          j++;
        }
        if (j >= sec.length) {
          break;
        }
        const r: InflateResult = Inflate.zlibDecode(sec, j);
        if (r.ok && r.data.length > 0 && r.consumed > 0) {
          out.push(new SxcStream(i, j, r.data));
          j += r.consumed;
        } else {
          j++;
        }
      }
    }
    return out;
  }
}
