/**
 * 文档类型判别值，对应 Android 端 DocumentType 密封接口。
 * 使用字符串枚举便于跨模块比较与持久化。
 */
export enum DocumentKind {
  MARKDOWN = 'markdown',
  SOURCE_CODE = 'sourceCode',
  CSV = 'csv',
  PLAIN_TEXT = 'plainText',
  BINARY = 'binary'
}

/**
 * 文档类型。sourceCode 额外携带语言标识。
 * 对应 Android: sealed interface DocumentType { Markdown / SourceCode(language) / Csv / PlainText / Binary }
 */
export class DocumentType {
  readonly kind: DocumentKind;
  readonly language: string;

  constructor(kind: DocumentKind, language?: string) {
    this.kind = kind;
    this.language = language ?? '';
  }

  static markdown(): DocumentType {
    return new DocumentType(DocumentKind.MARKDOWN);
  }

  static sourceCode(language: string): DocumentType {
    return new DocumentType(DocumentKind.SOURCE_CODE, language);
  }

  static csv(): DocumentType {
    return new DocumentType(DocumentKind.CSV);
  }

  static plainText(): DocumentType {
    return new DocumentType(DocumentKind.PLAIN_TEXT);
  }

  static binary(): DocumentType {
    return new DocumentType(DocumentKind.BINARY);
  }

  isBinary(): boolean {
    return this.kind === DocumentKind.BINARY;
  }

  displayName(): string {
    switch (this.kind) {
      case DocumentKind.MARKDOWN:
        return 'Markdown';
      case DocumentKind.SOURCE_CODE:
        return this.language.length > 0 ? '源码（' + this.language + '）' : '源码';
      case DocumentKind.CSV:
        return 'CSV';
      case DocumentKind.BINARY:
        return '二进制文件';
      default:
        return '纯文本';
    }
  }
}
