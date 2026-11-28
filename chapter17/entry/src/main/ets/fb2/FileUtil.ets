import { fileIo } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';

/**
 * 文件操作工具类。
 */
export class FileUtil {

  /** 确保目录存在，不存在则创建。 */
  static ensureDir(dirPath: string): void {
    if (dirPath.length === 0) {
      return;
    }
    try {
      fileIo.mkdirSync(dirPath);
    } catch (e) {
      // 已存在（EEXIST）时忽略
      const err = e as BusinessError;
      console.info('FileUtil.ensureDir: ' + dirPath + ' -> ' + err.message);
    }
  }

  /** 从路径提取文件名。 */
  static fileNameFromPath(p: string): string {
    if (p.length === 0) {
      return '';
    }
    const idx: number = Math.max(p.lastIndexOf('/'), p.lastIndexOf('\\'));
    return idx >= 0 ? p.substring(idx + 1) : p;
  }
}
