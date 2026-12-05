import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';

/**
 * 文件工具 —— 对应 Android 侧的 FileInputStream / FileOutputStream / getFilesDir 等。
 */
export class FileUtil {

  /** 递归创建目录（已存在则跳过）。 */
  static ensureDir(path: string): void {
    try {
      if (fileIo.accessSync(path)) {
        return;
      }
    } catch (e) {
      // 目录不存在，继续创建
    }
    const idx = path.lastIndexOf('/');
    const parent = idx > 0 ? path.substring(0, idx) : '';
    if (parent !== '' && parent !== path) {
      FileUtil.ensureDir(parent);
    }
    try {
      fileIo.mkdirSync(path);
    } catch (e) {
      // 并发创建时忽略
      console.info('mkdirSync error: ' + path);
    }
  }

  static exists(path: string): boolean {
    try {
      return fileIo.accessSync(path);
    } catch (e) {
      return false;
    }
  }

  /** 覆盖写入字节。 */
  static writeBytes(path: string, data: Uint8Array): void {
    const file = fileIo.openSync(path,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      if (data.length > 0) {
        fileIo.writeSync(file.fd, data.buffer.slice(0, data.byteLength));
      }
    } finally {
      fileIo.closeSync(file);
    }
  }

  /** 覆盖写入文本（UTF-8）。 */
  static writeText(path: string, text: string): void {
    const file = fileIo.openSync(path,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      fileIo.writeSync(file.fd, text);
    } finally {
      fileIo.closeSync(file);
    }
  }

  /** 读取整个文件为字节数组。 */
  static readBytes(path: string): Uint8Array {
    const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    try {
      const size: number = fileIo.statSync(file.fd).size;
      const data = new Uint8Array(size);
      if (size > 0) {
        fileIo.readSync(file.fd, data.buffer);
      }
      return data;
    } finally {
      fileIo.closeSync(file);
    }
  }

  /** 读取整个文件为 UTF-8 字符串。 */
  static readText(path: string): string {
    const bytes = FileUtil.readBytes(path);
    const decoder = util.TextDecoder.create('utf-8');
    try {
      return decoder.decodeToString(bytes);
    } catch (e) {
      return decoder.decode(bytes);
    }
  }

  /** 取路径中的文件名部分。 */
  static baseName(path: string): string {
    const idx = Math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'));
    return idx >= 0 ? path.substring(idx + 1) : path;
  }

  /** 把 picker 返回的 content:// URI 读成字节落到可写沙箱路径。 */
  static copyUriToLocal(uri: string, destPath: string): string {
    const bytes = FileUtil.readBytes(uri);
    FileUtil.writeBytes(destPath, bytes);
    return destPath;
  }
}
