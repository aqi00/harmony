import { DocumentFormat } from './DocumentFormat';
import { DocumentType, DocumentKind } from './DocumentType';
import { MarkdownFormat } from '../format/MarkdownFormat';
import { PlainTextFormat } from '../format/PlainTextFormat';
import { SourceCodeFormat } from '../format/SourceCodeFormat';

/**
 * 格式注册表，对应 Android 端 FormatRegistry。
 * 按文档类型返回对应格式；源码与 CSV 走各自分支。
 */
export class FormatRegistry {
  private static markdownFormat: DocumentFormat = new MarkdownFormat();
  private static plainTextFormat: DocumentFormat = new PlainTextFormat();

  /** 按类型取格式；未知类型回退纯文本。 */
  static forType(type: DocumentType): DocumentFormat {
    switch (type.kind) {
      case DocumentKind.MARKDOWN:
        return FormatRegistry.markdownFormat;
      case DocumentKind.SOURCE_CODE:
        return new SourceCodeFormat(type.language);
      default:
        return FormatRegistry.plainTextFormat;
    }
  }
}
