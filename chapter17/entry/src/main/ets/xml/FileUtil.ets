/**
 * 文件工具（对应 Android 侧的 FileOutputStream / FileInputStream / getFilesDir 等）。
 */
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';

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

  /** 删除单个文件（不存在或删除失败时忽略，仅用于清理预览产物）。 */
  static deleteFile(path: string): void {
    if (path === '') {
      return;
    }
    try {
      fileIo.unlinkSync(path);
    } catch (e) {
      console.info('deleteFile error: ' + path);
    }
  }

  /** 覆盖写入文本（UTF-8，对应 Android PrintWriter 写 HTML）。 */
  static writeText(path: string, text: string): void {
    const file = fileIo.openSync(path,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      fileIo.writeSync(file.fd, text);
    } finally {
      fileIo.closeSync(file);
    }
  }

  /** 读取整个文件为字节数组（普通沙箱路径与 picker 返回的 URI 都适用）。 */
  static readBytes(pathOrUri: string): Uint8Array {
    const file = fileIo.openSync(pathOrUri, fileIo.OpenMode.READ_ONLY);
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

  /** 读取整个文件为 UTF-8 文本（用于不需要编码探测的场景）。 */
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
  static baseName(pathOrUri: string): string {
    const idx = Math.max(pathOrUri.lastIndexOf('/'), pathOrUri.lastIndexOf('\\'));
    const name = idx >= 0 ? pathOrUri.substring(idx + 1) : pathOrUri;
    try {
      return decodeURIComponent(name);
    } catch (e) {
      return name;
    }
  }
}
