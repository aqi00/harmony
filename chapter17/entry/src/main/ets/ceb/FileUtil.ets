/**
 * 文件工具（对应 Android 的 FileInputStream / FileOutputStream / getFilesDir）。
 */
import { fileIo } from '@kit.CoreFileKit';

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
    const idx: number = path.lastIndexOf('/');
    const parent: string = idx > 0 ? path.substring(0, idx) : '';
    if (parent !== '' && parent !== path) {
      FileUtil.ensureDir(parent);
    }
    try {
      fileIo.mkdirSync(path);
    } catch (e) {
      console.info('mkdirSync error: ' + path);
    }
  }

  static exists(path: string): boolean {
    try {
      fileIo.accessSync(path);
      return true;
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
        fileIo.writeSync(file.fd, data.buffer as ArrayBuffer);
      }
    } finally {
      fileIo.closeSync(file);
    }
  }

  /** 读取整个文件为字节数组（普通沙箱路径或 resfile 路径）。 */
  static readBytes(path: string): Uint8Array {
    const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    try {
      const size: number = fileIo.statSync(file.fd).size;
      const data: Uint8Array = new Uint8Array(size);
      if (size > 0) {
        fileIo.readSync(file.fd, data.buffer as ArrayBuffer);
      }
      return data;
    } finally {
      fileIo.closeSync(file);
    }
  }

  /** 读取整个文件（用于文件选择器返回的 file:// / content:// URI）。 */
  static readBytesByUri(uri: string): Uint8Array {
    const file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
    try {
      const size: number = fileIo.statSync(file.fd).size;
      const data: Uint8Array = new Uint8Array(size);
      if (size > 0) {
        fileIo.readSync(file.fd, data.buffer as ArrayBuffer);
      }
      return data;
    } finally {
      fileIo.closeSync(file);
    }
  }

  static deleteIfExists(path: string): void {
    try {
      if (fileIo.accessSync(path)) {
        fileIo.unlinkSync(path);
      }
    } catch (e) {
      console.info('unlinkSync error: ' + path);
    }
  }

  /** 取路径中的文件名部分。 */
  static baseName(path: string): string {
    let p: string = path;
    const q: number = p.indexOf('?');
    if (q >= 0) {
      p = p.substring(0, q);
    }
    const idx: number = Math.max(p.lastIndexOf('/'), p.lastIndexOf('\\'));
    return idx >= 0 ? p.substring(idx + 1) : p;
  }
}
