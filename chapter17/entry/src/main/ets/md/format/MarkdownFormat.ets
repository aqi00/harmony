import { DocumentFormat } from '../model/DocumentFormat';
import { FormatCapabilities } from '../model/FormatCapabilities';
import { ReaderContent } from '../model/ReaderContent';

/**
 * Markdown 格式，对应 Android 端 MarkdownFormat。
 * 能力位与 Android 保持一致。
 */
export class MarkdownFormat implements DocumentFormat {
  readonly id: string = 'markdown';
  readonly displayName: string = 'Markdown';
  readonly mimeTypes: string[] = ['text/markdown', 'text/x-markdown'];
  readonly capabilities: FormatCapabilities = new FormatCapabilities(true, true, false, true, true);

  load(text: string): ReaderContent {
    return ReaderContent.markdown(text);
  }
}
