import { DocumentFormat } from '../model/DocumentFormat';
import { FormatCapabilities } from '../model/FormatCapabilities';
import { ReaderContent } from '../model/ReaderContent';

/**
 * 纯文本格式，对应 Android 端 PlainTextFormat。能力位全为 false。
 */
export class PlainTextFormat implements DocumentFormat {
  readonly id: string = 'plaintext';
  readonly displayName: string = '纯文本';
  readonly mimeTypes: string[] = ['text/plain'];
  readonly capabilities: FormatCapabilities = new FormatCapabilities();

  load(text: string): ReaderContent {
    return ReaderContent.spans(text);
  }
}
