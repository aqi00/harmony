import { Bytes } from './Bytes';
import { Inflate, InflateResult } from './Inflate';

/**
 * @XDA 容器解析（CEBX 的外壳）。
 *
 * 布局（全部小端）：
 *   '@XDA' + 版本(14/15) + 入口数 u32@16 + NameTableType@20 + BitParam@21
 *   + 首入口偏移 u32@22；入口为 'C.En' 链（Next u32@+12），
 *   内含 NameTable（NValue 16B -> 路径）与 ItemList（op + ItemOffset + NValue），
 *   BitStream 位于 bs_off+ItemOffset：chk u8 + DataLength u32 + ECS 列表(0xFF 止) + 负载，
 *   ECS 逆序应用，0x02 = zlib。
 */
class XdaChunk {
  off: number = 0;
  len: number = 0;
  ecs: number[] = [];
  /** 解压前负载在容器内的位置与长度（延迟解压，避免大图占满内存） */
  pos: number = 0;
  data: Uint8Array = new Uint8Array(0);
}

class XdaItem {
  op: number = 0;
  name: string = '';
  chunks: XdaChunk[] = [];
}

class XdaEntry {
  off: number = 0;
  length: number = 0;
  bsOff: number = 0;
  next: number = 0;
  comp: number = 0;
  names: Map<string, string> = new Map<string, string>();
  items: XdaItem[] = [];
}

export class XdaPackage {
  /** 最终虚拟文件表：'/Doc_1/Page_1/PageRes_1.xml' -> 字节 */
  files: Map<string, Uint8Array> = new Map<string, Uint8Array>();
  fileNames: string[] = [];

  static isXda(data: Uint8Array): boolean {
    return data.length >= 26 && Bytes.ascii(data, 0, 4) === '@XDA';
  }

  static parse(data: Uint8Array): XdaPackage {
    if (!XdaPackage.isXda(data)) {
      throw new Error('不是 @XDA 容器');
    }
    const pkg: XdaPackage = new XdaPackage();
    const entryCount: number = Bytes.u32le(data, 16);
    const bitp: number = data[21] === 0 ? 4 : data[21];
    let off: number = Bytes.u32le(data, 22);

    const entries: XdaEntry[] = [];
    for (let i = 0; i < entryCount; i++) {
      const e: XdaEntry = XdaPackage.readEntry(data, off, bitp);
      entries.push(e);
      off = e.next;
    }

    // 按版本顺序应用 NEW/APPEND/REPLACE/REMOVE，重建虚拟文件系统
    const acc: Map<string, XdaChunk[]> = new Map<string, XdaChunk[]>();
    for (let i = 0; i < entries.length; i++) {
      const e: XdaEntry = entries[i];
      for (let k = 0; k < e.items.length; k++) {
        const it: XdaItem = e.items[k];
        if (it.op === 1 || it.op === 3) {
          acc.set(it.name, it.chunks);
          XdaPackage.ensureName(pkg, it.name);
        } else if (it.op === 2) {
          const old: XdaChunk[] | undefined = acc.get(it.name);
          if (old === undefined) {
            acc.set(it.name, it.chunks);
            XdaPackage.ensureName(pkg, it.name);
          } else {
            for (let c = 0; c < it.chunks.length; c++) {
              old.push(it.chunks[c]);
            }
          }
        } else if (it.op === 4) {
          acc.delete(it.name);
        }
      }
    }

    // 只解压真正需要的文件：XML、JPEG，以及体积较小的 BMP。
    // 标准类 CEBX 里常见数 MB 的 BMP 扫描图，全部解压会瞬间申请数十 MB 内存，
    // 在真机上极易触发 OOM 闪退；而 BMP 也无法直接嵌入 PDF，跳过不影响内容。
    for (let i = 0; i < pkg.fileNames.length; i++) {
      const name: string = pkg.fileNames[i];
      const chunks: XdaChunk[] | undefined = acc.get(name);
      if (chunks === undefined) {
        continue;
      }
      let compLen: number = 0;
      for (let c = 0; c < chunks.length; c++) {
        compLen += chunks[c].len;
      }
      if (!XdaPackage.shouldDecode(name, compLen)) {
        continue;
      }
      const parts: Uint8Array[] = [];
      let ok: boolean = true;
      for (let c = 0; c < chunks.length; c++) {
        const part: Uint8Array | null = XdaPackage.decodeChunk(data, chunks[c],
          XdaPackage.isBmp(name) ? 1500000 : 0);
        if (part === null) {
          ok = false;
          break;
        }
        parts.push(part);
      }
      if (ok) {
        pkg.files.set(name, XdaPackage.concat(parts));
      }
    }
    return pkg;
  }

  /** 查找以 suffix 结尾的第一个文件（如 '/Document.xml'）。 */
  find(suffix: string): Uint8Array | null {
    for (let i = 0; i < this.fileNames.length; i++) {
      const name: string = this.fileNames[i];
      if (name.endsWith(suffix)) {
        const v: Uint8Array | undefined = this.files.get(name);
        if (v !== undefined) {
          return v;
        }
      }
    }
    return null;
  }

  private static ensureName(pkg: XdaPackage, name: string): void {
    for (let i = 0; i < pkg.fileNames.length; i++) {
      if (pkg.fileNames[i] === name) {
        return;
      }
    }
    pkg.fileNames.push(name);
  }

  private static concat(chunks: Uint8Array[]): Uint8Array {
    if (chunks.length === 0) {
      return new Uint8Array(0);
    }
    if (chunks.length === 1) {
      return chunks[0];
    }
    let total: number = 0;
    for (let i = 0; i < chunks.length; i++) {
      total += chunks[i].length;
    }
    const out: Uint8Array = new Uint8Array(total);
    let p: number = 0;
    for (let i = 0; i < chunks.length; i++) {
      out.set(chunks[i], p);
      p += chunks[i].length;
    }
    return out;
  }

  private static readEntry(data: Uint8Array, off: number, bitp: number): XdaEntry {
    if (off + 40 > data.length || Bytes.ascii(data, off, 4) !== 'C.En') {
      throw new Error('C.En 入口缺失 @' + off);
    }
    const e: XdaEntry = new XdaEntry();
    e.off = off;
    e.length = Bytes.u32le(data, off + 4);
    e.bsOff = Bytes.u32le(data, off + 8);
    e.next = Bytes.u32le(data, off + 12);
    e.comp = data[off + 16];
    const tail: number = Math.min(off + e.length, data.length);

    const ntLen: number = Bytes.u32le(data, off + 33);
    const ntPos: number = off + 37;
    const ilPos: number = Math.min(ntPos + ntLen, tail);

    // ---- NameTable：NValue(16B) -> NUL 结尾路径 ----
    let ntData: Uint8Array = data.slice(ntPos, ilPos);
    if ((e.comp & 1) !== 0) {
      ntData = XdaPackage.inflateOr(ntData);
    }
    if (ntData.length >= 4) {
      const count: number = Bytes.u32le(ntData, 0);
      let p: number = 4;
      for (let i = 0; i < count && p + 16 <= ntData.length; i++) {
        const key: string = Bytes.toHex(ntData, p, 16);
        p += 16;
        let end: number = p;
        while (end < ntData.length && ntData[end] !== 0) {
          end++;
        }
        e.names.set(key, Bytes.utf8Decode(ntData.slice(p, end)));
        p = end + 1;
      }
    }

    // ---- ItemList ----
    let ilData: Uint8Array = data.slice(ilPos, tail);
    if ((e.comp & 2) !== 0) {
      ilData = XdaPackage.inflateOr(ilData);
    }
    let p: number = 0;
    while (p + 1 + bitp + 16 <= ilData.length) {
      const op: number = ilData[p] & 0x0F;
      p++;
      if (op === 0x0F) {
        break;
      }
      const itemOff: number = Bytes.u32le(ilData, p);
      p += bitp;
      const key: string = Bytes.toHex(ilData, p, 16);
      p += 16;
      const it: XdaItem = new XdaItem();
      it.op = op;
      const nm: string | undefined = e.names.get(key);
      it.name = nm === undefined ? '' : nm;
      if (op === 1 || op === 2 || op === 3) {
        it.chunks.push(XdaPackage.readChunk(data, e.bsOff + itemOff));
      }
      e.items.push(it);
    }
    return e;
  }

  private static readChunk(data: Uint8Array, pos: number): XdaChunk {
    const c: XdaChunk = new XdaChunk();
    c.off = pos;
    if (pos + 5 > data.length) {
      return c;
    }
    const dlen: number = Bytes.u32le(data, pos + 1);
    c.len = dlen;
    let q: number = pos + 5;
    while (q < data.length && data[q] !== 0xFF) {
      c.ecs.push(data[q]);
      q++;
    }
    q++; // 跳过 0xFF
    c.pos = q;
    return c;
  }

  private static decodeChunk(data: Uint8Array, c: XdaChunk, maxOut: number): Uint8Array | null {
    let dec: Uint8Array = data.slice(c.pos, Math.min(c.pos + c.len, data.length));
    // ECS 逆序应用：0x02 = zlib
    for (let i = c.ecs.length - 1; i >= 0; i--) {
      if (c.ecs[i] === 0x02) {
        const r: InflateResult = Inflate.zlibDecodeLimited(dec, 0, maxOut);
        if (r.ok) {
          dec = r.data;
        } else if (maxOut > 0) {
          return null; // 超出上限的大图，直接跳过
        }
      }
    }
    return dec;
  }

  private static isBmp(name: string): boolean {
    return name.toLowerCase().endsWith('.bmp');
  }

  /** 只解压渲染真正会用到的文件。 */
  private static shouldDecode(name: string, compLen: number): boolean {
    const low: string = name.toLowerCase();
    if (low.endsWith('.xml')) {
      return true;
    }
    // EFC 是文档子集字库（一至数 MB），嵌入 PDF 需要原始字节
    if (low.endsWith('.efc')) {
      return true;
    }
    if (low.endsWith('.jpg') || low.endsWith('.jpeg')) {
      return true;
    }
    // BMP 仅保留小图（例如整页扫描被切成的小条），大图直接跳过
    if (low.endsWith('.bmp')) {
      return compLen <= 204800;
    }
    return false;
  }

  private static inflateOr(src: Uint8Array): Uint8Array {
    const r: InflateResult = Inflate.zlibDecode(src, 0);
    return r.ok ? r.data : src;
  }
}
