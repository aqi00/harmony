/** 块级节点类型。 */
export enum BlockKind {
  HEADING = 'heading',
  PARAGRAPH = 'paragraph',
  CODE = 'code',
  QUOTE = 'quote',
  LIST = 'list',
  TABLE = 'table',
  DIVIDER = 'divider'
}

/** 行内节点类型。 */
export enum InlineKind {
  TEXT = 'text',
  CODE = 'code',
  STRONG = 'strong',
  EM = 'em',
  DEL = 'del',
  LINK = 'link',
  IMAGE = 'image',
  BREAK = 'break'
}

/** 行内节点。strong/em/del/link 通过 children 表达嵌套。 */
export class InlineNode {
  readonly kind: InlineKind;
  text: string;
  children: InlineNode[];
  href: string;

  constructor(kind: InlineKind, text?: string, children?: InlineNode[], href?: string) {
    this.kind = kind;
    this.text = text ?? '';
    this.children = children ?? [];
    this.href = href ?? '';
  }
}

/**
 * 已合并样式的行内片段，供 ArkUI Span 直接渲染，
 * 避免多层 Span 嵌套限制。
 */
export class InlineSegment {
  readonly text: string;
  readonly bold: boolean;
  readonly italic: boolean;
  readonly strike: boolean;
  readonly code: boolean;
  readonly href: string;
  /** 图片相对/绝对路径，非空时按图片渲染。 */
  readonly imageSrc: string;
  readonly alt: string;

  constructor(text: string, bold: boolean = false, italic: boolean = false, strike: boolean = false,
    code: boolean = false, href: string = '', imageSrc: string = '', alt: string = '') {
    this.text = text;
    this.bold = bold;
    this.italic = italic;
    this.strike = strike;
    this.code = code;
    this.href = href;
    this.imageSrc = imageSrc;
    this.alt = alt;
  }
}

/** 列表项。checked: -1 普通项 / 0 未勾选 / 1 已勾选。 */
export class MarkdownListItem {
  inlines: InlineNode[] = [];
  checked: number = -1;
  children: MarkdownListItem[] = [];
}

/** 块级节点。 */
export class BlockNode {
  readonly kind: BlockKind;
  level: number = 0;
  inlines: InlineNode[] = [];
  children: BlockNode[] = [];
  items: MarkdownListItem[] = [];
  ordered: boolean = false;
  start: number = 1;
  code: string = '';
  language: string = '';
  /** 表格：rows[0] 为表头，单元格为行内节点数组。 */
  rows: InlineNode[][][] = [];
  aligns: string[] = [];
  plainText: string = '';

  constructor(kind: BlockKind) {
    this.kind = kind;
  }
}

/** 大纲条目（也用于搜索结果展示）。 */
export class OutlineItem {
  readonly level: number;
  readonly text: string;
  readonly blockIndex: number;

  constructor(level: number, text: string, blockIndex: number) {
    this.level = level;
    this.text = text;
    this.blockIndex = blockIndex;
  }
}
