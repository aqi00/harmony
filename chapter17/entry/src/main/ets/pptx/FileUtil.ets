import { fileIo } from '@kit.CoreFileKit';

/** 沙箱文件工具（pptx 解出的图片、样例文档需要落盘）。 */
export class FileUtil {
  static ensureDir(path: string): void {
    try {
      if (fileIo.accessSync(path)) return;
    } catch (e) {
      // 不存在，继续创建
    }
    const idx = path.lastIndexOf('/');
    const parent = idx > 0 ? path.substring(0, idx) : '';
    if (parent !== '' && parent !== path) {
      FileUtil.ensureDir(parent);
    }
    try {
      fileIo.mkdirSync(path);
    } catch (e) {
      console.info('FileUtil.mkdirSync failed', path, String(e));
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

  static writeBytes(path: string, data: Uint8Array): void {
    const file = fileIo.openSync(path,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      if (data.byteLength > 0) {
        fileIo.writeSync(file.fd, data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength));
      }
    } finally {
      fileIo.closeSync(file);
    }
  }

  static baseName(path: string): string {
    const idx = Math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'));
    return idx >= 0 ? path.substring(idx + 1) : path;
  }
}
