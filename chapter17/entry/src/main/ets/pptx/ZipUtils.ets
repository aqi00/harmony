import { fileIo } from '@kit.CoreFileKit';
import { zlib } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';

/** ZIP 目录项（来自中央目录，字段比本地头可靠）。 */
interface ZipEntry {
  name: string;
  method: number;
  compressedSize: number;
  uncompressedSize: number;
  localOffset: number;
  encrypted: boolean;
}

/**
 * 鸿蒙原生 ZIP 读取器 —— pptx/docx/xlsx 都是 OPC（ZIP）包。
 *
 * 与 DocxApp 的顺序扫描本地头不同，这里从 EOCD → 中央目录读取条目，
 * 因为 WPS / Apache POI 生成的包里本地头的 size 字段常为 0 或带 data descriptor。
 * 解压仍用 zlib.inflateInit2(-15)（ZIP 内是 raw deflate，无 zlib 头）。
 */
export class ZipUtils {
  private data: Uint8Array = new Uint8Array(0);
  private entries: Map<string, ZipEntry> = new Map<string, ZipEntry>();

  static readAllBytes(path: string): Uint8Array {
    const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    try {
      const size: number = fileIo.statSync(file.fd).size;
      const buf = new ArrayBuffer(size);
      fileIo.readSync(file.fd, buf);
      return new Uint8Array(buf);
    } finally {
      fileIo.closeSync(file);
    }
  }

  /** 打开 zip 包，解析中央目录。 */
  static async open(zipPath: string): Promise<ZipUtils> {
    const zip = new ZipUtils();
    zip.data = ZipUtils.readAllBytes(zipPath);
    zip.parseCentralDirectory();
    return zip;
  }

  has(name: string): boolean {
    return this.entries.has(name);
  }

  names(): string[] {
    const list: string[] = [];
    this.entries.forEach((value: ZipEntry, key: string) => {
      list.push(key);
    });
    return list;
  }

  async getText(name: string): Promise<string> {
    const bytes = await this.getBytes(name);
    if (!bytes) return '';
    return ZipUtils.bytesToString(bytes);
  }

  async getBytes(name: string): Promise<Uint8Array | null> {
    const entry = this.entries.get(name);
    if (!entry) return null;
    if (entry.encrypted) {
      console.info('ZipUtils entry encrypted, skip:', name);
      return null;
    }
    // 数据起点在本地头之后，本地头的 name/extra 长度与中央目录可能不同，需重新读
    const local = entry.localOffset;
    if (local + 30 > this.data.length) return null;
    if (ZipUtils.readUint32(this.data, local) !== 0x04034b50) return null;
    const nameLen = ZipUtils.readUint16(this.data, local + 26);
    const extraLen = ZipUtils.readUint16(this.data, local + 28);
    const start = local + 30 + nameLen + extraLen;
    const end = start + entry.compressedSize;
    if (start > this.data.length || end > this.data.length) return null;

    const raw = this.data.subarray(start, end);
    if (entry.method === 0) return raw;
    if (entry.method === 8) return await ZipUtils.doInflate(raw, entry.uncompressedSize);
    console.info('ZipUtils unsupported method', entry.method, name);
    return null;
  }

  /** 从文件尾往前找 EOCD（0x06054b50），再遍历中央目录。 */
  private parseCentralDirectory(): void {
    const buf = this.data;
    if (buf.length < 22) return;
    let eocd = -1;
    const minOffset = Math.max(0, buf.length - 65557);
    for (let i = buf.length - 22; i >= minOffset; i--) {
      if (ZipUtils.readUint32(buf, i) === 0x06054b50) {
        eocd = i;
        break;
      }
    }
    if (eocd < 0) {
      console.info('ZipUtils EOCD not found, not a zip');
      return;
    }
    const total = ZipUtils.readUint16(buf, eocd + 10);
    let off = ZipUtils.readUint32(buf, eocd + 16);
    if (off > buf.length) {
      console.info('ZipUtils bad central directory offset', off);
      return;
    }

    for (let i = 0; i < total; i++) {
      if (off + 46 > buf.length) break;
      if (ZipUtils.readUint32(buf, off) !== 0x02014b50) break;
      const flags = ZipUtils.readUint16(buf, off + 8);
      const method = ZipUtils.readUint16(buf, off + 10);
      const compressedSize = ZipUtils.readUint32(buf, off + 20);
      const uncompressedSize = ZipUtils.readUint32(buf, off + 24);
      const nameLen = ZipUtils.readUint16(buf, off + 28);
      const extraLen = ZipUtils.readUint16(buf, off + 30);
      const commentLen = ZipUtils.readUint16(buf, off + 32);
      const localOffset = ZipUtils.readUint32(buf, off + 42);
      const name = ZipUtils.bytesToString(buf.subarray(off + 46, off + 46 + nameLen));

      if (compressedSize === 0xFFFFFFFF || uncompressedSize === 0xFFFFFFFF) {
        console.info('ZipUtils zip64 entry not supported:', name);
      } else if (!name.endsWith('/')) {
        const entry: ZipEntry = {
          name: name,
          method: method,
          compressedSize: compressedSize,
          uncompressedSize: uncompressedSize,
          localOffset: localOffset,
          encrypted: (flags & 0x01) !== 0
        };
        this.entries.set(name, entry);
      }
      off += 46 + nameLen + extraLen + commentLen;
    }
    console.info('ZipUtils entries =', this.entries.size);
  }

  private static async doInflate(raw: Uint8Array, expectedSize: number): Promise<Uint8Array | null> {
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
        adler: 0,
      };

      const initResult = await zip.inflateInit2(strm, -15);
      if (initResult !== zlib.ReturnStatus.OK) {
        console.info('ZipUtils.inflateInit2 failed:', initResult);
        return null;
      }
      const inflateResult = await zip.inflate(strm, zlib.CompressFlushMode.FINISH);
      await zip.inflateEnd(strm);

      if (inflateResult !== zlib.ReturnStatus.STREAM_END && inflateResult !== zlib.ReturnStatus.OK) {
        console.info('ZipUtils.inflate failed:', inflateResult, ' expectedSize=', expectedSize);
        return null;
      }
      // native 绑定不回写 strm.totalOut，用中央目录里的原始长度
      const outLen = expectedSize > 0 ? Math.min(expectedSize, destSize) : destSize;
      return new Uint8Array(destBuf).subarray(0, outLen);
    } catch (e) {
      console.info('ZipUtils.doInflate failed', String(e));
      return null;
    }
  }

  private static readUint32(buf: Uint8Array, offset: number): number {
    return (buf[offset] | (buf[offset + 1] << 8) |
      (buf[offset + 2] << 16) | (buf[offset + 3] << 24)) >>> 0;
  }

  private static readUint16(buf: Uint8Array, offset: number): number {
    return (buf[offset] | (buf[offset + 1] << 8)) & 0xffff;
  }

  static bytesToString(bytes: Uint8Array): string {
    const decoder = util.TextDecoder.create('utf-8');
    try {
      return decoder.decodeToString(bytes);
    } catch (e) {
      return decoder.decode(bytes);
    }
  }
}
