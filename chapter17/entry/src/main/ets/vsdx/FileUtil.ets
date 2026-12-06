/**
 * 文件工具（对应 Android 侧的 FileInputStream / FileOutputStream / getFilesDir 等）。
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
      // 用 statSync 判断存在性：文件不存在时它会抛出 ENOENT。
      // 不能用 accessSync 只 try/catch 不看返回值——它在路径不存在时返回 false
      // 而不抛异常，会把“不存在”误判为存在（如 paint.vsdx 第 1 页没有
      // _rels/page1.xml.rels，却仍被打开而报 No such file or directory）。
      fileIo.statSync(path);
      return true;
    } catch (e) {
      return false;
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

  /** 读取整个文件为 UTF-8 文本。 */
  static readText(path: string): string {
    const data = FileUtil.readBytes(path);
    const decoder = util.TextDecoder.create('utf-8');
    try {
      return decoder.decodeToString(data);
    } catch (e) {
      return decoder.decode(data);
    }
  }

  /** 按 URI（picker 返回值）读取字节。 */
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

  static baseName(path: string): string {
    let p = path;
    const q = p.indexOf('?');
    if (q >= 0) {
      p = p.substring(0, q);
    }
    const idx = p.lastIndexOf('/');
    return idx >= 0 ? p.substring(idx + 1) : p;
  }
}
