import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { MarkdownView } from '../md/component/MarkdownView';
import { TocSheet } from '../md/component/TocSheet';
import { BlockKind, BlockNode, InlineKind, InlineNode, OutlineItem } from '../md/markdown/MarkdownTypes';
import { MarkdownParser } from '../md/markdown/MarkdownParser';
import { ReaderSettings, SettingsStore, themeColors, ThemeColors } from '../md/common/SettingsStore';
import { DocumentSource } from '../md/file/DocumentSource';
import { DocumentTypeResolver } from '../md/file/DocumentTypeResolver';
import { TextCodec } from '../md/file/TextCodec';
import { DocumentKind } from '../md/model/DocumentType';
import { FormatRegistry } from '../md/model/FormatRegistry';
import { ReaderContentKind } from '../md/model/ReaderContent';

/** 内置示例（位于 resources/resfile，运行时通过 resourceDir 读取） */
const SAMPLE_TEXT_MD: string = 'sample_text.md';
const SAMPLE_RICH_MD: string = 'sample_rich.md';

/**
 * 首页 + 阅读页合并后的唯一页面。
 * 顶部三个按钮：打开文件 / 文本MD / 图文MD；其余区域为原 ReaderPage 布局。
 */
@Entry
@Component
struct MdReaderPage {
  private scroller: Scroller = new Scroller();
  @State docDir: string = '';
  @State blocks: BlockNode[] = [];
  @State docVersion: number = 0;
  @State headings: OutlineItem[] = [];
  @State docName: string = '';
  @State hasDoc: boolean = false;
  @State fontSize: number = 16;
  @State lineHeight: number = 1.6;
  @State themeName: string = 'light';
  @State hitBlock: number = -1;
  @State showSheet: boolean = false;
  @State sheetMode: string = 'toc';
  @State query: string = '';
  @State results: OutlineItem[] = [];
  @State resultIndex: number = -1;
  @State errorText: string = '';
  @State loading: boolean = false;

  aboutToAppear(): void {
    this.init();
  }

  build() {
    Column() {
      // 顶部三按钮（布局参考 DocxApp Index.ets）
      Row() {
        Button('打开文件')
          .fontSize(18)
          .type(ButtonType.Normal)
          .enabled(!this.loading)
          .layoutWeight(1)
          .margin({ left: 4, right: 4, top: 8, bottom: 4 })
          .onClick(() => {
            this.openFile();
          })
        Button('文本MD')
          .fontSize(17)
          .type(ButtonType.Normal)
          .enabled(!this.loading)
          .layoutWeight(1)
          .margin({ left: 4, right: 4, top: 8, bottom: 4 })
          .onClick(() => {
            this.openSample(SAMPLE_TEXT_MD);
          })
        Button('图文MD')
          .fontSize(17)
          .type(ButtonType.Normal)
          .enabled(!this.loading)
          .layoutWeight(1)
          .margin({ left: 4, right: 4, top: 8, bottom: 4 })
          .onClick(() => {
            this.openSample(SAMPLE_RICH_MD);
          })
      }
      .width('100%')

      this.TopBar()

      if (this.loading) {
        Text('正在解析文档…')
          .layoutWeight(1)
          .width('100%')
          .fontSize(16)
          .fontColor(this.colors().muted)
          .textAlign(TextAlign.Center)
      } else if (this.errorText.length > 0) {
        Text(this.errorText)
          .layoutWeight(1)
          .width('100%')
          .fontSize(16)
          .fontColor(this.colors().muted)
          .padding(24)
      } else if (!this.hasDoc) {
        Text('请点击上方按钮打开 Markdown 文件')
          .layoutWeight(1)
          .width('100%')
          .fontSize(16)
          .fontColor(this.colors().muted)
          .textAlign(TextAlign.Center)
      } else {
        Column() {
          MarkdownView({
            blocks: this.blocks,
            docVersion: this.docVersion,
            scroller: this.scroller,
            fontSize: this.fontSize,
            lineHeight: this.lineHeight,
            themeName: this.themeName,
            highlightIndex: this.hitBlock,
            baseDir: this.docDir
          })
        }
        .layoutWeight(1)
        .width('100%')
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.colors().background)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .bindSheet($$this.showSheet, this.SheetContent(), {
      height: SheetSize.LARGE,
      dragBar: true,
      showClose: true,
      title: { title: this.sheetTitle() }
    })
  }

  @Builder
  TopBar() {
    Row() {
      Text(this.docName.length > 0 ? this.docName : '未打开文档')
        .layoutWeight(1)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors().text)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding({ left: 12, right: 4 })
      Button('目录')
        .fontSize(15)
        .height(32)
        .padding({ left: 8, right: 8 })
        .backgroundColor(Color.Transparent)
        .fontColor(this.colors().link)
        .enabled(this.hasDoc)
        .onClick(() => {
          this.openSheet('toc');
        })
      Button('搜索')
        .fontSize(15)
        .height(32)
        .padding({ left: 8, right: 8 })
        .backgroundColor(Color.Transparent)
        .fontColor(this.colors().link)
        .enabled(this.hasDoc)
        .onClick(() => {
          this.openSheet('search');
        })
      Button('设置')
        .fontSize(15)
        .height(32)
        .padding({ left: 8, right: 8 })
        .backgroundColor(Color.Transparent)
        .fontColor(this.colors().link)
        .onClick(() => {
          this.openSheet('settings');
        })
    }
    .width('100%')
    .height(44)
    .backgroundColor(this.colors().toolbar)
  }

  @Builder
  SheetContent() {
    if (this.sheetMode === 'toc') {
      TocSheet({
        items: this.headings,
        themeName: this.themeName,
        currentBlock: this.hitBlock,
        onSelect: (blockIndex: number) => {
          this.showSheet = false;
          this.jumpTo(blockIndex);
        }
      })
    } else if (this.sheetMode === 'search') {
      Column() {
        Row() {
          TextInput({ placeholder: '输入关键字搜索正文', text: this.query })
            .layoutWeight(1)
            .height(40)
            .fontSize(14)
            .onChange((value: string) => {
              this.query = value;
              this.runSearch();
            })
          Button('上一处')
            .fontSize(14)
            .height(36)
            .margin({ left: 8 })
            .onClick(() => {
              this.stepResult(-1);
            })
          Button('下一处')
            .fontSize(14)
            .height(36)
            .margin({ left: 6 })
            .onClick(() => {
              this.stepResult(1);
            })
        }
        .width('100%')
        Text(this.searchStatus())
          .fontSize(16)
          .fontColor(this.colors().muted)
          .width('100%')
          .margin({ top: 8, bottom: 8 })
        Column() {
          TocSheet({
            items: this.results,
            themeName: this.themeName,
            currentBlock: this.hitBlock,
            onSelect: (blockIndex: number) => {
              this.jumpTo(blockIndex);
            }
          })
        }
        .layoutWeight(1)
        .width('100%')
      }
      .width('100%')
      .height('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 8 })
      .alignItems(HorizontalAlign.Start)
    } else {
      Column() {
        Text('字号 ' + Math.round(this.fontSize).toString())
          .fontSize(16)
          .fontColor(this.colors().text)
          .width('100%')
        Slider({ value: this.fontSize, min: 12, max: 24, step: 1, style: SliderStyle.OutSet })
          .width('100%')
          .onChange((value: number) => {
            this.fontSize = Math.round(value);
            this.applySettings();
          })
        Text('行距 ' + this.lineHeight.toFixed(1))
          .fontSize(16)
          .fontColor(this.colors().text)
          .width('100%')
          .margin({ top: 12 })
        Slider({ value: this.lineHeight, min: 1.2, max: 2.0, step: 0.1, style: SliderStyle.OutSet })
          .width('100%')
          .onChange((value: number) => {
            this.lineHeight = Math.round(value * 10) / 10;
            this.applySettings();
          })
        Text('主题')
          .fontSize(16)
          .fontColor(this.colors().text)
          .width('100%')
          .margin({ top: 16, bottom: 8 })
        Row() {
          this.ThemeButton('light', '浅色')
          this.ThemeButton('sepia', '护眼')
          this.ThemeButton('dark', '深色')
        }
        .width('100%')
      }
      .width('100%')
      .height('100%')
      .padding({ left: 16, right: 16, top: 8 })
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  ThemeButton(name: string, label: string) {
    Button(label)
      .fontSize(13)
      .height(36)
      .margin({ right: 10 })
      .backgroundColor(this.themeName === name ? this.colors().link : this.colors().codeBg)
      .fontColor(this.themeName === name ? '#FFFFFF' : this.colors().text)
      .onClick(() => {
        this.themeName = name;
        this.applySettings();
      })
  }

  private async init(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    await SettingsStore.init(context);
    const settings = SettingsStore.getSettings();
    this.fontSize = settings.fontSize;
    this.lineHeight = settings.lineHeight;
    this.themeName = settings.theme;
  }

  private async openFile(): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const uris = await DocumentSource.pick(context);
      if (uris.length > 0) {
        const name = DocumentSource.displayNameFromUri(uris[0]);
        const path = DocumentSource.importToApp(context, uris[0], name);
        await this.loadDocument(path, name);
      }
    } catch (err) {
      promptAction.showToast({ message: '打开文件失败' });
    } finally {
      this.loading = false;
    }
  }

  private async openSample(fileName: string): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const path = context.resourceDir + '/' + fileName;
      await this.loadDocument(path, fileName);
      if (!this.hasDoc && this.errorText.length === 0) {
        promptAction.showToast({ message: '示例文件不存在：' + fileName });
      }
    } finally {
      this.loading = false;
    }
  }

  private async loadDocument(path: string, name: string): Promise<void> {
    console.info(`loadDocument path=${path}`)
    this.errorText = '';
    this.docName = name;
    const slash = path.lastIndexOf('/');
    this.docDir = slash > 0 ? path.substring(0, slash) : '';
    try {
      const bytes = DocumentSource.readLocal(path);
      const docType = DocumentTypeResolver.resolve(name, '', bytes);
      if (docType.kind === DocumentKind.BINARY) {
        this.errorText = '该文件被判定为二进制文件，无法按文本阅读';
        this.resetDocument();
        return;
      }
      const decoded = TextCodec.decode(bytes);
      const content = FormatRegistry.forType(docType).load(decoded.text);
      if (content.kind === ReaderContentKind.MARKDOWN) {
        this.blocks = MarkdownParser.parse(content.source);
      } else {
        this.blocks = MdReaderPage.plainBlocks(content.text);
      }
      this.headings = MarkdownParser.extractOutline(this.blocks);
      this.docVersion++;
      this.hitBlock = -1;
      this.query = '';
      this.results = [];
      this.resultIndex = -1;
      this.hasDoc = true;
      try {
        this.scroller.scrollToIndex(0);
      } catch (err) {
        // 列表尚未布局时忽略
      }
    } catch (err) {
      this.errorText = '读取失败：' + JSON.stringify(err);
      this.resetDocument();
    }
  }

  private resetDocument(): void {
    this.blocks = [];
    this.headings = [];
    this.hasDoc = false;
  }

  private static plainBlocks(text: string): BlockNode[] {
    const blocks: BlockNode[] = [];
    const lines = text.replace(/\r\n?/g, '\n').split('\n');
    let buffer: string[] = [];
    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];
      if (line.trim().length === 0) {
        MdReaderPage.flushParagraph(blocks, buffer);
        buffer = [];
      } else {
        buffer.push(line);
      }
    }
    MdReaderPage.flushParagraph(blocks, buffer);
    return blocks;
  }

  private static flushParagraph(blocks: BlockNode[], buffer: string[]): void {
    if (buffer.length === 0) {
      return;
    }
    const node = new BlockNode(BlockKind.PARAGRAPH);
    node.plainText = buffer.join('\n');
    node.inlines = [new InlineNode(InlineKind.TEXT, node.plainText)];
    blocks.push(node);
  }

  private openSheet(mode: string): void {
    this.sheetMode = mode;
    if (mode === 'search' && this.query.trim().length > 0 && this.results.length === 0) {
      this.runSearch();
    }
    this.showSheet = true;
  }

  private sheetTitle(): string {
    if (this.sheetMode === 'search') {
      return '搜索';
    }
    if (this.sheetMode === 'settings') {
      return '阅读设置';
    }
    return '目录';
  }

  private runSearch(): void {
    this.results = MarkdownParser.searchBlocks(this.blocks, this.query);
    this.resultIndex = this.results.length > 0 ? 0 : -1;
    if (this.results.length > 0) {
      this.jumpTo(this.results[0].blockIndex);
    }
  }

  private stepResult(delta: number): void {
    if (this.results.length === 0) {
      return;
    }
    let next = this.resultIndex + delta;
    if (next < 0) {
      next = this.results.length - 1;
    }
    if (next >= this.results.length) {
      next = 0;
    }
    this.resultIndex = next;
    this.jumpTo(this.results[next].blockIndex);
  }

  private jumpTo(blockIndex: number): void {
    this.hitBlock = blockIndex;
    this.scroller.scrollToIndex(blockIndex, true, ScrollAlign.START);
  }

  private searchStatus(): string {
    if (this.query.trim().length === 0) {
      return '输入关键字后自动搜索';
    }
    if (this.results.length === 0) {
      return '未找到匹配内容';
    }
    return '命中 ' + this.results.length.toString() + ' 处，当前第 ' +
      (this.resultIndex + 1).toString() + ' 处';
  }

  private applySettings(): void {
    const settings = new ReaderSettings(this.fontSize, this.lineHeight, this.themeName);
    SettingsStore.updateSettings(settings);
  }

  private colors(): ThemeColors {
    return themeColors(this.themeName);
  }
}
