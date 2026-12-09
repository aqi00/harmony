/**
 * 文件工具（对应 Android 的 FileInputStream / getFilesDir）。
 * CEBX 样例位于 resfile 目录，文件选择器返回 file:// URI，两者都按字节读入。
 */
import { fileIo } from '@kit.CoreFileKit';

export class FileUtil {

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

  /** 读取整个文件（用于文件选择器返回的 file:// URI）。 */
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
