import { fileIo } from '@kit.CoreFileKit';

/** 文件读写小工具 */
export class ComicFileUtil {
  static ensureDir(path: string): void {
    try {
      if (!fileIo.accessSync(path)) {
        fileIo.mkdirSync(path, true);
      }
    } catch (e) {
      console.info('ensureDir failed: ' + JSON.stringify(e));
    }
  }

  /** 读取整个文件（支持沙箱路径与 picker 返回的 URI） */
  static readAll(pathOrUri: string): Uint8Array {
    const file = fileIo.openSync(pathOrUri, fileIo.OpenMode.READ_ONLY);
    try {
      const stat = fileIo.statSync(file.fd);
      const size = stat.size;
      if (size <= 0) {
        throw new Error('文件为空');
      }
      const buffer = new ArrayBuffer(size);
      let read = 0;
      while (read < size) {
        const chunk = new ArrayBuffer(size - read);
        const n = fileIo.readSync(file.fd, chunk);
        if (n <= 0) {
          break;
        }
        new Uint8Array(buffer, read, n).set(new Uint8Array(chunk, 0, n));
        read += n;
      }
      if (read < size) {
        return new Uint8Array(buffer.slice(0, read));
      }
      return new Uint8Array(buffer);
    } finally {
      fileIo.closeSync(file);
    }
  }

  static fileName(path: string): string {
    let cut = path.lastIndexOf('/');
    const back = path.lastIndexOf('\\');
    if (back > cut) {
      cut = back;
    }
    const name = cut >= 0 ? path.substring(cut + 1) : path;
    const query = name.indexOf('?');
    return query >= 0 ? name.substring(0, query) : name;
  }

  static extension(path: string): string {
    const name = ComicFileUtil.fileName(path);
    const dot = name.lastIndexOf('.');
    return dot >= 0 ? name.substring(dot + 1).toLowerCase() : '';
  }
}
