import { common } from '@kit.AbilityKit';
import { picker, fileIo as fs } from '@kit.CoreFileKit';

/**
 * 文件读取入口：
 * - pick：调用系统文件选择器（DocumentViewPicker）
 * - importToApp：把选中文件复制到应用私有目录，保证“最近文件”长期可读
 * - readLocal：读取本地字节
 */
export class DocumentSource {
  /** 单文件上限 10MB，避免一次性占用过多内存。 */
  static readonly MAX_BYTES: number = 10 * 1024 * 1024;

  static async pick(context: common.UIAbilityContext): Promise<string[]> {
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['.md', '.markdown', '.mdown', '.mkd', '.txt', '.text', '.log', '.csv',
      '.json', '.yaml', '.yml', '.html', '.xml', '.css', '.js', '.ts', '.java', '.kt', '.py', '.go', '.rs'];
    const documentPicker = new picker.DocumentViewPicker(context);
    const uris = await documentPicker.select(options);
    return uris ?? [];
  }

  /** 从 uri 提取展示用文件名。 */
  static displayNameFromUri(uri: string): string {
    const question = uri.indexOf('?');
    const clean = question >= 0 ? uri.substring(0, question) : uri;
    const slash = clean.lastIndexOf('/');
    const raw = slash >= 0 ? clean.substring(slash + 1) : clean;
    try {
      return decodeURIComponent(raw);
    } catch (err) {
      return raw;
    }
  }

  /** 复制选择器返回的文件到应用私有目录，返回本地路径。 */
  static importToApp(context: common.UIAbilityContext, uri: string, name: string): string {
    const dir = DocumentSource.ensureDocumentDir(context);
    const target = dir + '/' + Date.now().toString() + '_' + DocumentSource.sanitizeName(name);
    const src = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    const dest = fs.openSync(target, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    try {
      fs.copyFileSync(src.fd, dest.fd);
    } finally {
      fs.closeSync(src);
      fs.closeSync(dest);
    }
    return target;
  }

  static readLocal(path: string): Uint8Array {
    const stat = fs.statSync(path);
    if (stat.size > DocumentSource.MAX_BYTES) {
      throw new Error('文件超过 10MB，暂不支持');
    }
    const buffer = new ArrayBuffer(stat.size);
    const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
    let read = 0;
    try {
      read = fs.readSync(file.fd, buffer);
    } finally {
      fs.closeSync(file);
    }
    return new Uint8Array(buffer, 0, read);
  }

  /** 写入文本文件（示例文档等）。 */
  static writeTextFile(path: string, text: string): void {
    const slash = path.lastIndexOf('/');
    if (slash > 0) {
      DocumentSource.ensureDir(path.substring(0, slash));
    }
    const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(file.fd, text);
    } finally {
      fs.closeSync(file);
    }
  }

  static exists(path: string): boolean {
    return fs.accessSync(path);
  }

  private static ensureDocumentDir(context: common.UIAbilityContext): string {
    const dir = context.filesDir + '/documents';
    DocumentSource.ensureDir(dir);
    return dir;
  }

  private static ensureDir(dir: string): void {
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir);
    }
  }

  private static sanitizeName(name: string): string {
    if (name.length === 0) {
      return 'document.md';
    }
    return name.replace(/[\\/:*?"<>|]/g, '_');
  }
}
