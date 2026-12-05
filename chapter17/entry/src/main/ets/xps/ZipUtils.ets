import { zlib } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { FileUtil } from './FileUtil';

class ZipEntry {
  name: string = '';
  flags: number = 0;
  method: number = 0;
  compressedSize: number = 0;
  uncompressedSize: number = 0;
  localOffset: number = 0;
}

/** XPS 标准 ZIP 容器读取器，支持 Stored、Deflate 和数据描述符条目。 */
export class ZipUtils {
  static async unzipToDir(zipPath: string, targetDir: string): Promise<string[]> {
    FileUtil.ensureDir(targetDir);
    const bytes = FileUtil.readBytes(zipPath);
    const entries = ZipUtils.readCentralDirectory(bytes);
    const output: string[] = [];

    for (const entry of entries) {
      if (entry.name.endsWith('/')) {
        continue;
      }
      if ((entry.flags & 1) !== 0) {
        throw new Error('不支持加密的 ZIP 条目：' + entry.name);
      }
      const content = await ZipUtils.readEntry(bytes, entry);
      const outPath = targetDir + '/' + entry.name;
      const slash = outPath.lastIndexOf('/');
      if (slash > 0) {
        FileUtil.ensureDir(outPath.substring(0, slash));
      }
      FileUtil.writeBytes(outPath, content);
      output.push(entry.name);
    }
    return output;
  }

  private static readCentralDirectory(bytes: Uint8Array): ZipEntry[] {
    let eocd = -1;
    const lower = Math.max(0, bytes.length - 65557);
    for (let i = bytes.length - 22; i >= lower; i--) {
      if (i >= 0 && ZipUtils.u32(bytes, i) === 0x06054b50) {
        eocd = i;
        break;
      }
    }
    if (eocd < 0) {
      throw new Error('不是有效的 XPS/ZIP 文件');
    }

    const count = ZipUtils.u16(bytes, eocd + 10);
    const centralSize = ZipUtils.u32(bytes, eocd + 12);
    let offset = ZipUtils.u32(bytes, eocd + 16);
    if (count === 0xffff || centralSize === 0xffffffff || offset === 0xffffffff) {
      throw new Error('暂不支持 ZIP64 格式的 XPS 文件');
    }

    const entries: ZipEntry[] = [];
    for (let i = 0; i < count; i++) {
      if (offset + 46 > bytes.length || ZipUtils.u32(bytes, offset) !== 0x02014b50) {
        throw new Error('ZIP 中央目录损坏');
      }
      const entry = new ZipEntry();
      entry.flags = ZipUtils.u16(bytes, offset + 8);
      entry.method = ZipUtils.u16(bytes, offset + 10);
      entry.compressedSize = ZipUtils.u32(bytes, offset + 20);
      entry.uncompressedSize = ZipUtils.u32(bytes, offset + 24);
      const nameLength = ZipUtils.u16(bytes, offset + 28);
      const extraLength = ZipUtils.u16(bytes, offset + 30);
      const commentLength = ZipUtils.u16(bytes, offset + 32);
      entry.localOffset = ZipUtils.u32(bytes, offset + 42);
      entry.name = ZipUtils.decode(bytes.subarray(offset + 46, offset + 46 + nameLength));
      entry.name = ZipUtils.safeEntryName(entry.name);
      entries.push(entry);
      offset += 46 + nameLength + extraLength + commentLength;
    }
    return entries;
  }

  private static async readEntry(bytes: Uint8Array, entry: ZipEntry): Promise<Uint8Array> {
    const offset = entry.localOffset;
    if (offset + 30 > bytes.length || ZipUtils.u32(bytes, offset) !== 0x04034b50) {
      throw new Error('ZIP 本地文件头损坏：' + entry.name);
    }
    const nameLength = ZipUtils.u16(bytes, offset + 26);
    const extraLength = ZipUtils.u16(bytes, offset + 28);
    const start = offset + 30 + nameLength + extraLength;
    const end = start + entry.compressedSize;
    if (end > bytes.length) {
      throw new Error('ZIP 条目数据不完整：' + entry.name);
    }
    const raw = bytes.subarray(start, end);
    if (entry.method === 0) {
      return raw;
    }
    if (entry.method === 8) {
      return await ZipUtils.inflate(raw, entry.uncompressedSize);
    }
    throw new Error('不支持的 ZIP 压缩方式 ' + entry.method + '：' + entry.name);
  }

  private static async inflate(raw: Uint8Array, expectedSize: number): Promise<Uint8Array> {
    if (expectedSize === 0 && raw.byteLength === 0) {
      return new Uint8Array(0);
    }
    const source = raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength) as ArrayBuffer;
    const capacity = expectedSize > 0 ? expectedSize : raw.byteLength * 20 + 4096;
    const destination = new ArrayBuffer(capacity);
    const zip = zlib.createZipSync();
    const stream: zlib.ZStream = {
      nextIn: source,
      availableIn: raw.byteLength,
      totalIn: 0,
      nextOut: destination,
      availableOut: capacity,
      totalOut: 0,
      dataType: 0,
      adler: 0
    };

    const initResult = await zip.inflateInit2(stream, -15);
    if (initResult !== zlib.ReturnStatus.OK) {
      throw new Error('Deflate 初始化失败：' + initResult);
    }
    const result = await zip.inflate(stream, zlib.CompressFlushMode.FINISH);
    await zip.inflateEnd(stream);
    if (result !== zlib.ReturnStatus.STREAM_END && result !== zlib.ReturnStatus.OK) {
      throw new Error('Deflate 解压失败：' + result);
    }
    if (expectedSize > 0) {
      return new Uint8Array(destination, 0, expectedSize);
    }
    return new Uint8Array(destination, 0, stream.totalOut);
  }

  private static safeEntryName(name: string): string {
    const normalized = name.split('\\').join('/');
    if (normalized.startsWith('/') || normalized.indexOf('../') >= 0 ||
      normalized === '..' || normalized.indexOf('/../') >= 0) {
      throw new Error('ZIP 包含不安全路径：' + name);
    }
    return normalized;
  }

  private static decode(bytes: Uint8Array): string {
    const decoder = util.TextDecoder.create('utf-8');
    try {
      return decoder.decodeToString(bytes);
    } catch (e) {
      return decoder.decode(bytes);
    }
  }

  private static u16(bytes: Uint8Array, offset: number): number {
    return (bytes[offset] | (bytes[offset + 1] << 8)) & 0xffff;
  }

  private static u32(bytes: Uint8Array, offset: number): number {
    return (bytes[offset] | (bytes[offset + 1] << 8) |
      (bytes[offset + 2] << 16) | (bytes[offset + 3] << 24)) >>> 0;
  }
}
