import { ReaderContent } from './ReaderContent';
import { FormatCapabilities } from './FormatCapabilities';

/**
 * 文档格式接口，对应 Android 端 DocumentFormat。
 */
export interface DocumentFormat {
  readonly id: string;
  readonly displayName: string;
  readonly mimeTypes: string[];
  readonly capabilities: FormatCapabilities;

  /** 把解码后的文本装载为阅读内容。 */
  load(text: string): ReaderContent;
}
