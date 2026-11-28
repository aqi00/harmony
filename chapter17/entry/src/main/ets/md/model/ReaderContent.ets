/** 阅读内容形态，对应 Android 端 ReaderContent。 */
export enum ReaderContentKind {
  MARKDOWN = 'markdown',
  SPANS = 'spans',
  TABLE = 'table'
}

/**
 * 阅读内容：Markdown 源码 / 纯文本 / 表格行。
 * 对应 Android: sealed interface ReaderContent { Markdown(source) / Spans(text) / Table(rows) }
 */
export class ReaderContent {
  readonly kind: ReaderContentKind;
  readonly source: string;
  readonly text: string;
  readonly rows: string[][];

  constructor(kind: ReaderContentKind, source?: string, text?: string, rows?: string[][]) {
    this.kind = kind;
    this.source = source ?? '';
    this.text = text ?? '';
    this.rows = rows ?? [];
  }

  static markdown(source: string): ReaderContent {
    return new ReaderContent(ReaderContentKind.MARKDOWN, source);
  }

  static spans(text: string): ReaderContent {
    return new ReaderContent(ReaderContentKind.SPANS, '', text);
  }

  static table(rows: string[][]): ReaderContent {
    return new ReaderContent(ReaderContentKind.TABLE, '', '', rows);
  }
}
