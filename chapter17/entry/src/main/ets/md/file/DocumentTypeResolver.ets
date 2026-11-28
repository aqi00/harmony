import { DocumentType } from '../model/DocumentType';
import { TextCodec } from './TextCodec';

/**
 * 文档类型识别，1:1 移植 Android 端 DocumentTypeResolver：
 * 先按文件名扩展名识别，再按 MIME；两者都无法识别回退纯文本。
 * resolve 额外做二进制判定。
 */
export class DocumentTypeResolver {
  private static markdownExtCache: string[] | undefined = undefined;
  private static plainExtCache: string[] | undefined = undefined;
  private static sourceExtCache: Map<string, string> | undefined = undefined;
  private static mimeCache: Map<string, DocumentType> | undefined = undefined;

  /** 仅根据文件名与 MIME 判定，未识别返回 undefined。 */
  static recognize(fileName?: string, mimeType?: string): DocumentType | undefined {
    const baseName = DocumentTypeResolver.baseName(fileName).toLowerCase();
    if (baseName.length > 0) {
      const byName = DocumentTypeResolver.recognizeByName(baseName);
      if (byName !== undefined) {
        return byName;
      }
    }
    const normalizedMime = DocumentTypeResolver.normalizeMime(mimeType);
    if (normalizedMime.length > 0) {
      return DocumentTypeResolver.getMimeMap().get(normalizedMime);
    }
    return undefined;
  }

  /** 识别失败回退纯文本。 */
  static resolveFromHints(fileName?: string, mimeType?: string): DocumentType {
    const recognized = DocumentTypeResolver.recognize(fileName, mimeType);
    return recognized ?? DocumentType.plainText();
  }

  /** 结合内容做二进制判定。 */
  static resolve(fileName: string | undefined, mimeType: string | undefined, content: Uint8Array): DocumentType {
    if (TextCodec.isProbablyBinary(content)) {
      return DocumentType.binary();
    }
    return DocumentTypeResolver.resolveFromHints(fileName, mimeType);
  }

  private static recognizeByName(baseName: string): DocumentType | undefined {
    const dot = baseName.lastIndexOf('.');
    if (dot < 0) {
      if (baseName === 'makefile') {
        return DocumentType.sourceCode('makefile');
      }
      if (baseName === 'dockerfile') {
        return DocumentType.sourceCode('bash');
      }
      if (baseName === 'license' || baseName === 'readme') {
        return DocumentType.plainText();
      }
      return undefined;
    }
    const ext = baseName.substring(dot + 1);
    if (ext.length === 0) {
      return undefined;
    }
    if (DocumentTypeResolver.getMarkdownExts().includes(ext)) {
      return DocumentType.markdown();
    }
    if (ext === 'csv') {
      return DocumentType.csv();
    }
    if (DocumentTypeResolver.getPlainExts().includes(ext)) {
      return DocumentType.plainText();
    }
    const language = DocumentTypeResolver.getSourceExtMap().get(ext);
    if (language !== undefined) {
      return DocumentType.sourceCode(language);
    }
    return undefined;
  }

  private static baseName(fileName?: string): string {
    if (fileName === undefined) {
      return '';
    }
    const normalized = fileName.replace(/\\/g, '/');
    const idx = normalized.lastIndexOf('/');
    return idx >= 0 ? normalized.substring(idx + 1) : normalized;
  }

  private static normalizeMime(mimeType?: string): string {
    if (mimeType === undefined) {
      return '';
    }
    const semi = mimeType.indexOf(';');
    const value = semi >= 0 ? mimeType.substring(0, semi) : mimeType;
    return value.trim().toLowerCase();
  }

  private static getMarkdownExts(): string[] {
    if (DocumentTypeResolver.markdownExtCache === undefined) {
      DocumentTypeResolver.markdownExtCache =
        ['md', 'markdown', 'mdown', 'mkd', 'mkdn', 'mdwn', 'mdtxt', 'mdtext', 'workbook'];
    }
    return DocumentTypeResolver.markdownExtCache;
  }

  private static getPlainExts(): string[] {
    if (DocumentTypeResolver.plainExtCache === undefined) {
      DocumentTypeResolver.plainExtCache = ['txt', 'text', 'log'];
    }
    return DocumentTypeResolver.plainExtCache;
  }

  private static getSourceExtMap(): Map<string, string> {
    if (DocumentTypeResolver.sourceExtCache === undefined) {
      const map = new Map<string, string>();
      map.set('java', 'java');
      map.set('kt', 'kotlin');
      map.set('kts', 'kotlin');
      map.set('py', 'python');
      map.set('js', 'javascript');
      map.set('mjs', 'javascript');
      map.set('cjs', 'javascript');
      map.set('jsx', 'javascript');
      map.set('ts', 'typescript');
      map.set('tsx', 'typescript');
      map.set('c', 'c');
      map.set('h', 'c');
      map.set('cpp', 'cpp');
      map.set('cc', 'cpp');
      map.set('cxx', 'cpp');
      map.set('hpp', 'cpp');
      map.set('cs', 'csharp');
      map.set('swift', 'swift');
      map.set('go', 'go');
      map.set('rs', 'rust');
      map.set('rb', 'ruby');
      map.set('scala', 'scala');
      map.set('groovy', 'groovy');
      map.set('gradle', 'groovy');
      map.set('dart', 'dart');
      map.set('json', 'json');
      map.set('yaml', 'yaml');
      map.set('yml', 'yaml');
      map.set('toml', 'toml');
      map.set('html', 'html');
      map.set('htm', 'html');
      map.set('xml', 'xml');
      map.set('svg', 'xml');
      map.set('css', 'css');
      map.set('sql', 'sql');
      map.set('sh', 'bash');
      map.set('bash', 'bash');
      map.set('zsh', 'bash');
      map.set('mk', 'makefile');
      map.set('tex', 'latex');
      map.set('latex', 'latex');
      DocumentTypeResolver.sourceExtCache = map;
    }
    return DocumentTypeResolver.sourceExtCache;
  }

  private static getMimeMap(): Map<string, DocumentType> {
    if (DocumentTypeResolver.mimeCache === undefined) {
      const map = new Map<string, DocumentType>();
      map.set('text/markdown', DocumentType.markdown());
      map.set('text/x-markdown', DocumentType.markdown());
      map.set('text/csv', DocumentType.csv());
      map.set('application/csv', DocumentType.csv());
      map.set('text/comma-separated-values', DocumentType.csv());
      map.set('text/html', DocumentType.sourceCode('html'));
      map.set('text/css', DocumentType.sourceCode('css'));
      map.set('text/javascript', DocumentType.sourceCode('javascript'));
      map.set('text/xml', DocumentType.sourceCode('xml'));
      map.set('text/x-java-source', DocumentType.sourceCode('java'));
      map.set('text/x-python', DocumentType.sourceCode('python'));
      map.set('text/x-yaml', DocumentType.sourceCode('yaml'));
      map.set('application/json', DocumentType.sourceCode('json'));
      map.set('application/xml', DocumentType.sourceCode('xml'));
      map.set('application/javascript', DocumentType.sourceCode('javascript'));
      map.set('application/x-yaml', DocumentType.sourceCode('yaml'));
      map.set('application/x-sh', DocumentType.sourceCode('bash'));
      DocumentTypeResolver.mimeCache = map;
    }
    return DocumentTypeResolver.mimeCache;
  }
}
