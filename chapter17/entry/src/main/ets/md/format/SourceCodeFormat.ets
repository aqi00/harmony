import { DocumentFormat } from '../model/DocumentFormat';
import { FormatCapabilities } from '../model/FormatCapabilities';
import { ReaderContent } from '../model/ReaderContent';

/**
 * 源码格式，对应 Android 端 SourceCodeFormat。
 * 做法与 Android 相同：把源码包成带语言标识的围栏代码块交给渲染器。
 */
export class SourceCodeFormat implements DocumentFormat {
  readonly id: string = 'sourcecode';
  readonly displayName: string = '源码';
  readonly mimeTypes: string[] = ['text/plain'];
  readonly capabilities: FormatCapabilities = new FormatCapabilities(false, false, true, false, false);
  private readonly language: string;

  constructor(language: string) {
    this.language = language;
  }

  load(text: string): ReaderContent {
    const fence = '```' + this.language + '\n' + text + '\n```';
    return ReaderContent.markdown(fence);
  }
}
