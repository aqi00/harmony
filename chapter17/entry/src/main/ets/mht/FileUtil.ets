/**
 * 文件工具（对应 Android 侧的 FileInputStream / FileOutputStream / getFilesDir 等）。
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
    const idx = path.lastIndexOf('/');
    const parent = idx > 0 ? path.substring(0, idx) : '';
    if (parent !== '' && parent !== path) {
      FileUtil.ensureDir(parent);
    }
    try {
      fileIo.mkdirSync(path);
    } catch (e) {
      console.info('FileUtil.mkdirSync error: ' + path);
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
        fileIo.readSync(file.fd, data.buffer as ArrayBuffer);
      }
      return data;
    } finally {
      fileIo.closeSync(file);
    }
  }

  /** 读取整个文件（按 picker 返回的 URI）。 */
  static readBytesByUri(uri: string): Uint8Array {
    const file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
    try {
      const size: number = fileIo.statSync(file.fd).size;
      const data = new Uint8Array(size);
      if (size > 0) {
        fileIo.readSync(file.fd, data.buffer as ArrayBuffer);
      }
      return data;
    } finally {
      fileIo.closeSync(file);
    }
  }

  /** 取路径中的文件名部分。 */
  static baseName(path: string): string {
    const idx = Math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'));
    return idx >= 0 ? path.substring(idx + 1) : path;
  }

  /** 递归删除目录（rmdirSync 只能删空目录）。 */
  static deleteDirRecursive(dir: string): void {
    try {
      if (!fileIo.accessSync(dir)) {
        return;
      }
      const items: Array<string> = fileIo.listFileSync(dir);
      for (let i = 0; i < items.length; i++) {
        const full = dir + '/' + items[i];
        try {
          const stat = fileIo.statSync(full);
          if (stat.isDirectory()) {
            FileUtil.deleteDirRecursive(full);
          } else {
            fileIo.unlinkSync(full);
          }
        } catch (_e) {
          // 忽略单个文件删除失败
        }
      }
      fileIo.rmdirSync(dir);
    } catch (_e) {
      // 忽略目录删除失败
    }
  }

  /** 清空目录内容但保留目录本身。 */
  static clearDir(dir: string): void {
    try {
      if (!fileIo.accessSync(dir)) {
        FileUtil.ensureDir(dir);
        return;
      }
      const items: Array<string> = fileIo.listFileSync(dir);
      for (let i = 0; i < items.length; i++) {
        const full = dir + '/' + items[i];
        try {
          const stat = fileIo.statSync(full);
          if (stat.isDirectory()) {
            FileUtil.deleteDirRecursive(full);
          } else {
            fileIo.unlinkSync(full);
          }
        } catch (_e) {
          // 忽略
        }
      }
    } catch (_e) {
      // 忽略
    }
  }
}
