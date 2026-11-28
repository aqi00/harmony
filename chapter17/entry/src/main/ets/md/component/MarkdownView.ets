import { BlockKind, BlockNode, InlineNode, InlineSegment, MarkdownListItem } from '../markdown/MarkdownTypes';
import { MarkdownParser } from '../markdown/MarkdownParser';
import { themeColors, ThemeColors } from '../common/SettingsStore';

/**
 * Markdown 渲染组件：把解析后的块级 AST 渲染为 ArkUI 原生组件。
 * 对应 Android 端 WebView 渲染器（markdown-it）的展示职责。
 */
@Component
export struct MarkdownView {
  @Prop blocks: BlockNode[] = [];
  scroller: Scroller = new Scroller();
  @Prop fontSize: number = 16;
  @Prop lineHeight: number = 1.6;
  @Prop themeName: string = 'light';
  @Prop highlightIndex: number = -1;
  @Prop docVersion: number = 0;
  /** 图片相对路径的基准目录（当前文档所在目录）。 */
  @Prop baseDir: string = '';

  build() {
    List({ scroller: this.scroller }) {
      ForEach(this.blocks, (block: BlockNode, index: number) => {
        ListItem() {
          Column() {
            this.BlockView(block, index)
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 2, bottom: 2 })
          .backgroundColor(index === this.highlightIndex ? this.colors().highlight : Color.Transparent)
        }
      }, (block: BlockNode, index: number) =>
      `${this.docVersion}-${index}-${this.fontSize}-${this.themeName}-${index === this.highlightIndex ? 1 : 0}`)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Auto)
    .edgeEffect(EdgeEffect.Spring)
    .backgroundColor(this.colors().background)
  }

  @Builder
  BlockView(block: BlockNode, index: number) {
    if (block.kind === BlockKind.HEADING) {
      Text() {
        this.InlineSpans(MarkdownParser.flatten(block.inlines), true)
      }
      .width('100%')
      .fontSize(this.headingSize(block.level))
      .fontWeight(FontWeight.Bold)
      .fontColor(this.colors().text)
      .lineHeight(this.headingSize(block.level) * 1.35)
      .padding({ top: 18, bottom: 8 })
    } else if (block.kind === BlockKind.PARAGRAPH) {
      Text() {
        this.InlineSpans(MarkdownParser.flatten(block.inlines), false)
      }
      .width('100%')
      .fontSize(this.fontSize)
      .fontColor(this.colors().text)
      .lineHeight(this.fontSize * this.lineHeight)
      .padding({ top: 4, bottom: 4 })
    } else if (block.kind === BlockKind.CODE) {
      Scroll() {
        Text(block.code.length > 0 ? block.code : ' ')
          .fontSize(this.fontSize - 1)
          .fontColor(this.colors().codeText)
          .fontFamily('monospace')
          .lineHeight((this.fontSize - 1) * 1.55)
          .textAlign(TextAlign.Start)
      }
      .width('100%')
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .align(Alignment.TopStart)
      .padding(12)
      .margin({ top: 8, bottom: 8 })
      .backgroundColor(this.colors().codeBg)
      .borderRadius(8)
    } else if (block.kind === BlockKind.QUOTE) {
      Column() {
        ForEach(block.children, (child: BlockNode) => {
          this.BlockView(child, -1)
        })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 12, top: 4, bottom: 4 })
      .border({ width: { left: 3 }, color: this.colors().quoteBar })
      .margin({ top: 6, bottom: 6 })
    } else if (block.kind === BlockKind.LIST) {
      Column() {
        ForEach(block.items, (item: MarkdownListItem, itemIndex: number) => {
          this.ListItemView(block, item, itemIndex, block.ordered, block.start, 0)
        })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .margin({ top: 4, bottom: 4 })
    } else if (block.kind === BlockKind.TABLE) {
      Scroll() {
        Column() {
          ForEach(block.rows, (row: InlineNode[][], rowIndex: number) => {
            Row() {
              ForEach(row, (cell: InlineNode[], cellIndex: number) => {
                Text() {
                  this.InlineSpans(MarkdownParser.flatten(cell), rowIndex === 0)
                }
                .fontSize(this.fontSize - 1)
                .fontColor(this.colors().text)
                .fontWeight(rowIndex === 0 ? FontWeight.Bold : FontWeight.Normal)
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .border({ width: { right: 1, bottom: 1 }, color: this.colors().border })
                .constraintSize({ minWidth: 76 })
                .textAlign(this.cellAlign(block.aligns, cellIndex))
              })
            }
          })
        }
        .border({ width: 1, color: this.colors().border })
        .borderRadius(6)
      }
      .width('100%')
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Auto)
      .align(Alignment.TopStart)
      .margin({ top: 8, bottom: 8 })
    } else if (block.kind === BlockKind.DIVIDER) {
      Divider()
        .color(this.colors().border)
        .margin({ top: 12, bottom: 12 })
    }
  }

  @Builder
  ListItemView(list: BlockNode, item: MarkdownListItem, itemIndex: number, ordered: boolean, startNumber: number,
    depth: number) {
    Row() {
      Text(this.bulletText(item, itemIndex, ordered, startNumber))
        .fontSize(this.fontSize)
        .fontColor(this.colors().muted)
        .width(28)
        .textAlign(TextAlign.End)
        .padding({ right: 6 })
      Column() {
        Text() {
          this.InlineSpans(MarkdownParser.flatten(item.inlines), false)
        }
        .width('100%')
        .fontSize(this.fontSize)
        .fontColor(this.colors().text)
        .lineHeight(this.fontSize * this.lineHeight)
        if (item.children.length > 0) {
          Column() {
            ForEach(item.children, (child: MarkdownListItem, childIndex: number) => {
              this.ListItemView(list, child, childIndex, false, 1, depth + 1)
            })
          }
          .width('100%')
          .padding({ left: 8 })
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ top: 2, bottom: 2 })
  }

  @Builder
  InlineSpans(segments: InlineSegment[], heading: boolean) {
    ForEach(segments, (segment: InlineSegment) => {
      // ImageSpan 为 ArkUI 内置组件（image_span.d.ts，since API 10），可直接放在 Text 内
      if (segment.imageSrc.length > 0 && this.resolveImage(segment.imageSrc).length > 0) {
        ImageSpan(this.resolveImage(segment.imageSrc))
          .width(140)
          .height(100)
          .verticalAlign(ImageSpanAlignment.BOTTOM)
      } else if (segment.imageSrc.length > 0) {
        Span('[图片] ' + segment.alt)
          .fontColor(this.colors().muted)
      } else {
        Span(segment.text)
          .fontWeight(segment.bold || heading ? FontWeight.Bold : FontWeight.Normal)
          .fontStyle(segment.italic ? FontStyle.Italic : FontStyle.Normal)
          .decoration({
            type: segment.strike ? TextDecorationType.LineThrough :
              (segment.href.length > 0 ? TextDecorationType.Underline : TextDecorationType.None),
            color: this.colors().link
          })
          .fontColor(segment.code ? this.colors().codeInlineText :
            (segment.href.length > 0 ? this.colors().link : this.colors().text))
          .textBackgroundStyle({
            color: segment.code ? this.colors().codeBg : Color.Transparent,
            radius: 3
          })
      }
    })
  }

  private colors(): ThemeColors {
    return themeColors(this.themeName);
  }

  /** 把 Markdown 图片路径解析为可渲染的本地路径；网络图片不加载。 */
  private resolveImage(src: string): string {
    if (src.startsWith('http://') || src.startsWith('https://') || src.startsWith('data:')) {
      return '';
    }
    if (src.startsWith('file://')) {
      return src;
    }
    if (src.startsWith('/')) {
      return 'file://' + src;
    }
    if (this.baseDir.length === 0) {
      return '';
    }
    return 'file://' + this.baseDir + '/' + src;
  }

  private headingSize(level: number): number {
    switch (level) {
      case 1:
        return this.fontSize + 10;
      case 2:
        return this.fontSize + 7;
      case 3:
        return this.fontSize + 4;
      case 4:
        return this.fontSize + 2;
      case 5:
        return this.fontSize + 1;
      default:
        return this.fontSize;
    }
  }

  private bulletText(item: MarkdownListItem, index: number, ordered: boolean, startNumber: number): string {
    if (item.checked === 1) {
      return '☑';
    }
    if (item.checked === 0) {
      return '☐';
    }
    if (ordered) {
      return (startNumber + index).toString() + '.';
    }
    return '•';
  }

  private cellAlign(aligns: string[], index: number): TextAlign {
    const align = index < aligns.length ? aligns[index] : 'left';
    if (align === 'center') {
      return TextAlign.Center;
    }
    if (align === 'right') {
      return TextAlign.End;
    }
    return TextAlign.Start;
  }
}
