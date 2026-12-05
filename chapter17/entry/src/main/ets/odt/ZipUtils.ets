import { fileIo } from '@kit.CoreFileKit';
import { zlib } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';

/** ZIP 中央目录条目信息。 */
export class ZipEntryInfo {
  name: string;
  method: number;
  dataStart: number;
  dataLen: number;
  size: number;

  constructor(name: string, method: number, dataStart: number, dataLen: number, size: number) {
    this.name = name;
    this.method = method;
    this.dataStart = dataStart;
    this.dataLen = dataLen;
    this.size = size;
  }
}

/**
 * 鸿蒙原生 ZIP 读取器 —— 不依赖任何第三方库。
 *
 * ODT 是 ZIP 容器（mimetype / content.xml / styles.xml / meta.xml / Pictures/…），
 * 这里通过「EOCD + 中央目录」建立条目索引，再用 raw deflate（windowBits=-15）按需解压，
 * 从而避免把整个包解压到磁盘。
 */
export class ZipUtils {

  private data: Uint8Array;
  private entries: Map<string, ZipEntryInfo> = new Map();

  constructor(data: Uint8Array) {
    this.data = data;
    this.buildIndex();
  }

  /** 打开一个 zip/odt 文件（一次性读入内存）。 */
  static open(path: string): ZipUtils {
    const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    try {
      const size: number = fileIo.statSync(file.fd).size;
      const buf = new ArrayBuffer(size);
      if (size > 0) {
        fileIo.readSync(file.fd, buf);
      }
      return new ZipUtils(new Uint8Array(buf));
    } finally {
      fileIo.closeSync(file);
    }
  }

  names(): string[] {
    const list: string[] = [];
    this.entries.forEach((info: ZipEntryInfo, name: string) => {
      list.push(name);
    });
    return list;
  }

  has(name: string): boolean {
    return this.entries.has(name);
  }

  /** 读取条目原始字节（已解压）。 */
  async read(name: string): Promise<Uint8Array | null> {
    const info = this.entries.get(name);
    if (info === undefined) {
      return null;
    }
    const end = info.dataStart + info.dataLen;
    if (info.dataStart < 0 || end > this.data.length) {
      console.info('ZipUtils bad range', name, info.dataStart, info.dataLen);
      return null;
    }
    const raw = this.data.subarray(info.dataStart, end);
    if (info.method === 0) {
      return raw;
    }
    if (info.method === 8) {
      return await ZipUtils.inflateRaw(raw, info.size);
    }
    console.info('ZipUtils unsupported method', info.method, name);
    return null;
  }

  /** 读取条目为 UTF-8 文本（不存在时返回空串）。 */
  async readText(name: string): Promise<string> {
    const bytes = await this.read(name);
    if (bytes === null) {
      return '';
    }
    const decoder = util.TextDecoder.create('utf-8');
    try {
      return decoder.decodeToString(bytes);
    } catch (e) {
      return decoder.decode(bytes);
    }
  }

  close(): void {
    this.entries.clear();
    this.data = new Uint8Array(0);
  }

  // ---------------- 索引构建 ----------------

  private buildIndex(): void {
    const eocd = this.findEocd();
    if (eocd >= 0 && this.readCentralDirectory(eocd)) {
      console.info('ZipUtils entries from central directory =', this.entries.size);
      return;
    }
    this.scanLocalHeaders();
    console.info('ZipUtils entries from local headers =', this.entries.size);
  }

  private findEocd(): number {
    const len = this.data.length;
    const minPos = len - 65557;
    for (let i = len - 22; i >= 0 && i >= minPos; i--) {
      if (this.data[i] === 0x50 && this.data[i + 1] === 0x4b
        && this.data[i + 2] === 0x05 && this.data[i + 3] === 0x06) {
        return i;
      }
    }
    return -1;
  }

  private readCentralDirectory(eocd: number): boolean {
    const count = this.u16(eocd + 10);
    const cdOffset = this.u32(eocd + 16);
    let p = cdOffset;
    for (let i = 0; i < count; i++) {
      if (p + 46 > this.data.length || this.u32(p) !== 0x02014b50) {
        break;
      }
      const method = this.u16(p + 10);
      const compSize = this.u32(p + 20);
      const uncompSize = this.u32(p + 24);
      const nameLen = this.u16(p + 28);
      const extraLen = this.u16(p + 30);
      const commentLen = this.u16(p + 32);
      const localOffset = this.u32(p + 42);
      const name = ZipUtils.bytesToString(this.data.subarray(p + 46, p + 46 + nameLen));

      const localNameLen = this.u16(localOffset + 26);
      const localExtraLen = this.u16(localOffset + 28);
      const dataStart = localOffset + 30 + localNameLen + localExtraLen;

      // zip64 暂不支持（ODT 文档体积远达不到 4GB 边界）
      if (compSize !== 0xffffffff && uncompSize !== 0xffffffff) {
        this.entries.set(name, new ZipEntryInfo(name, method, dataStart, compSize, uncompSize));
      }
      p += 46 + nameLen + extraLen + commentLen;
    }
    return this.entries.size > 0;
  }

  /** 兜底：顺序扫描 Local File Header。 */
  private scanLocalHeaders(): void {
    let offset = 0;
    while (offset + 30 <= this.data.length) {
      if (this.u32(offset) !== 0x04034b50) {
        break;
      }
      const flags = this.u16(offset + 6);
      const method = this.u16(offset + 8);
      const compSize = this.u32(offset + 18);
      const uncompSize = this.u32(offset + 22);
      const nameLen = this.u16(offset + 26);
      const extraLen = this.u16(offset + 28);

      const dataStart = offset + 30 + nameLen + extraLen;
      let dataLen = compSize;
      if (compSize === 0 && (flags & 0x08) !== 0) {
        let no = dataStart;
        while (no + 4 <= this.data.length) {
          const s = this.u32(no);
          if (s === 0x04034b50 || s === 0x02014b50 || s === 0x06054b50) {
            break;
          }
          no++;
        }
        dataLen = no - dataStart;
      }
      const name = ZipUtils.bytesToString(this.data.subarray(offset + 30, offset + 30 + nameLen));
      if (name.length > 0) {
        this.entries.set(name, new ZipEntryInfo(name, method, dataStart, dataLen, uncompSize));
      }
      offset = dataStart + dataLen;
    }
  }

  // ---------------- deflate ----------------

  /**
   * 解压 raw deflate 数据（windowBits=-15）。
   *
   * ZIP 里存的是没有 zlib header 的 raw deflate，鸿蒙 zlib.uncompress2 默认按 zlib 格式解会失败，
   * 因此用 inflateInit2(strm, -15) + inflate + inflateEnd 手动解压。
   */
  private static async inflateRaw(raw: Uint8Array, expectedSize: number): Promise<Uint8Array | null> {
    try {
      const sourceBuf: ArrayBuffer = raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength);
      const destSize = expectedSize > 0 ? expectedSize : raw.length * 10 + 4096;
      const destBuf = new ArrayBuffer(destSize);

      const zip = zlib.createZipSync();
      const strm: zlib.ZStream = {
        nextIn: sourceBuf,
        availableIn: raw.byteLength,
        totalIn: 0,
        nextOut: destBuf,
        availableOut: destSize,
        totalOut: 0,
        dataType: 0,
        adler: 0
      };

      const initResult = await zip.inflateInit2(strm, -15);
      if (initResult !== zlib.ReturnStatus.OK) {
        console.info('ZipUtils.inflateInit2 failed:', initResult);
        return null;
      }

      const inflateResult = await zip.inflate(strm, zlib.CompressFlushMode.FINISH);
      await zip.inflateEnd(strm);

      if (inflateResult !== zlib.ReturnStatus.STREAM_END && inflateResult !== zlib.ReturnStatus.OK) {
        console.info('ZipUtils.inflate failed:', inflateResult);
        return null;
      }

      // ArkTS native 绑定不回写 strm.totalOut，优先使用 ZIP 头里的准确值
      let outLen = expectedSize > 0 ? expectedSize : (strm.totalOut ?? 0);
      if (outLen === 0) {
        const u8 = new Uint8Array(destBuf);
        for (let i = destBuf.byteLength - 1; i >= 0; i--) {
          if (u8[i] !== 0) {
            outLen = i + 1;
            break;
          }
        }
      }
      if (outLen === 0) {
        console.info('ZipUtils.inflate produced 0 bytes');
        return null;
      }
      return new Uint8Array(destBuf).subarray(0, outLen);
    } catch (e) {
      console.info('ZipUtils.inflateRaw failed', String(e));
      return null;
    }
  }

  // ---------------- 字节工具 ----------------

  private u32(offset: number): number {
    if (offset + 4 > this.data.length) {
      return 0;
    }
    return (this.data[offset] | (this.data[offset + 1] << 8)
      | (this.data[offset + 2] << 16) | (this.data[offset + 3] << 24)) >>> 0;
  }

  private u16(offset: number): number {
    if (offset + 2 > this.data.length) {
      return 0;
    }
    return (this.data[offset] | (this.data[offset + 1] << 8)) & 0xffff;
  }

  private static bytesToString(bytes: Uint8Array): string {
    const decoder = util.TextDecoder.create('utf-8');
    try {
      return decoder.decodeToString(bytes);
    } catch (e) {
      return decoder.decode(bytes);
    }
  }
}
