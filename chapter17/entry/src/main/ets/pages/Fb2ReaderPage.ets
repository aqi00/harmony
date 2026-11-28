import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';
import { Fb2Extractor } from '../fb2/Fb2Extractor';
import { Fb2ToHtml } from '../fb2/Fb2ToHtml';
import { Fb2Title } from '../fb2/Fb2Meta';
import { FileUtil } from '../fb2/FileUtil';

/** 内置样例 FB2（位于 entry/src/main/resources/resfile 下） */
const SAMPLE_FB2 = 'example.fb2';
//const SAMPLE_FB2 = 'help_template_en.fb2';

/**
 * ArkUI 主页面 —— FB2 阅读器。
 * 布局参考 DocxApp 的 Index.ets：按钮行 + 信息栏 + Web 渲染区。
 */
@Entry
@Component
struct Fb2ReaderPage {

  // ---------- UI 状态 ----------
  @State filePath: string = '';
  @State metaTitle: string = '';
  @State metaAuthor: string = '';
  @State metaGenre: string = '';
  @State isLoading: boolean = false;
  @State showToc: boolean = false;
  @State tocItems: Fb2Title[] = [];
  @State htmlContent: string = Fb2App.buildWelcomeHtml();

  // ---------- Web 控制器 ----------
  private webController: webview.WebviewController = new webview.WebviewController();

  // ---------- 上下文 ----------
  private ctx: common.UIAbilityContext | null = null;
  /** resfile 目录在 resourceDir 下（只读） */
  private sampleDir: string = '';
  /** 解析产物输出目录（可写） */
  private outDir: string = '';

  aboutToAppear(): void {
    try {
      this.ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (this.ctx) {
        this.sampleDir = this.ctx.resourceDir;
        this.outDir = this.ctx.filesDir + '/fb2';
        FileUtil.ensureDir(this.outDir);
        console.info('Fb2ReaderPage.sampleDir = ' + this.sampleDir);
        // 样例文件只读，复制一份到沙箱目录后再解析
        fileIo.copyFileSync(`${this.sampleDir}/${SAMPLE_FB2}`, `${this.outDir}/${SAMPLE_FB2}`);
      }
    } catch (e) {
      const err = e as BusinessError;
      console.info('Fb2ReaderPage.aboutToAppear failed: ' + err.message);
    }
  }

  /** 文件选择（替代 Android ActivityResultLauncher）。 */
  private chooseDocument(): void {
    const ctx = this.ctx;
    if (ctx === null) {
      return;
    }
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['.fb2'];
    const documentPicker = new picker.DocumentViewPicker(ctx);
    documentPicker.select(options).then((uris: Array<string>) => {
      if (uris.length === 0) {
        console.info('documentPicker.select: no file selected');
        return;
      }
      this.openFb2(uris[0]);
    }).catch((err: BusinessError) => {
      console.info('documentPicker.select failed: ' + err.message);
    });
  }

  /**
   * 渲染 HTML。
   * 不用 loadData：其内部拼 data: URL 时不编码 '#'，HTML 中的 CSS 颜色(#222)或锚点 href="#x"
   * 会被当成 URL fragment 截断，导致白屏。改为写沙箱文件后 file:// 加载。
   */
  private renderHtml(html: string): void {
    const filePath: string = this.outDir + '/preview.html';
    const file = fileIo.openSync(filePath,
      fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    try {
      fileIo.writeSync(file.fd, html);
    } finally {
      fileIo.closeSync(file);
    }
    this.webController.loadUrl('file://' + filePath);
  }

  /** 核心入口：解析 FB2 并渲染。 */
  private openFb2(pathOrUri: string): void {
    if (pathOrUri.length === 0) {
      return;
    }

    this.filePath = FileUtil.fileNameFromPath(pathOrUri);
    this.isLoading = true;
    this.showToc = false;
    this.htmlContent = '<html><body style="padding:24px">正在解析 FB2 文件，请稍候...</body></html>';

    setTimeout(() => {
      try {
        // 1. 元数据
        const meta = Fb2Extractor.getBookMetaInformation(pathOrUri);
        this.metaTitle = meta.title.length > 0 ? meta.title : '未知标题';
        this.metaAuthor = meta.author;
        this.metaGenre = meta.genre;

        // 2. 目录
        this.tocItems = Fb2Extractor.getFb2Titles(pathOrUri);

        // 3. 正文转 HTML
        const bodyHtml = Fb2ToHtml.convertBodyToHtml(pathOrUri);
        this.htmlContent = Fb2ToHtml.wrapFullHtml(bodyHtml, this.metaTitle);
      } catch (e) {
        const err = e as BusinessError;
        console.info('openFb2 failed: ' + err.message);
        this.htmlContent = '<html><body style="padding:24px;color:red">解析失败: ' +
          Fb2ToHtml.escapeHtml(err.message) + '</body></html>';
      } finally {
        try {
          this.renderHtml(this.htmlContent);
        } catch (e) {
          const err = e as BusinessError;
          console.info('renderHtml failed: ' + err.message);
        }
        this.isLoading = false;
      }
    }, 50);
  }

  build() {
    Column() {
      // 按钮行
      Row() {
        Button('打开文件')
          .fontSize(16)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .margin({ left: 4, right: 4, top: 8, bottom: 4 })
          .onClick(() => this.chooseDocument())

        Button('样例小说')
          .fontSize(16)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .margin({ left: 4, right: 4, top: 8, bottom: 4 })
          .onClick(() => {
            this.openFb2(this.outDir + '/' + SAMPLE_FB2);
          })

        Button('目录')
          .fontSize(16)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading && this.tocItems.length > 0)
          .layoutWeight(1)
          .margin({ left: 4, right: 4, top: 8, bottom: 4 })
          .onClick(() => {
            this.showToc = !this.showToc;
          })
      }

      // 元信息栏
      if (this.metaTitle.length > 0) {
        Column() {
          Text(this.metaTitle)
            .width('100%')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor('#222222')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ left: 12, right: 12, top: 4 })

          if (this.metaAuthor.length > 0) {
            Text(this.metaAuthor)
              .width('100%')
              .fontSize(16)
              .fontColor('#666666')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .margin({ left: 12, right: 12, top: 2 })
          }

          if (this.metaGenre.length > 0) {
            Text('类型: ' + this.metaGenre)
              .width('100%')
              .fontSize(16)
              .fontColor('#888888')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .margin({ left: 12, right: 12, top: 2, bottom: 4 })
          }
        }
        .padding({left:5, right:5})
      }

      // 目录面板
      if (this.showToc && this.tocItems.length > 0) {
        Column() {
          Text('目录（共 ' + this.tocItems.length + ' 节）')
            .width('100%')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor('#333333')
            .margin({ left: 12, right: 12, top: 8, bottom: 4 })

          List() {
            ForEach(this.tocItems, (item: Fb2Title, index: number) => {
              ListItem() {
                Text('　'.repeat(Math.max(0, item.section - 1)) + item.title)
                  .width('100%')
                  .fontSize(14)
                  .fontColor('#333333')
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .padding({ left: 12, right: 12, top: 5, bottom: 5 })
              }
            }, (item: Fb2Title) => item.raw)
          }
          .width('100%')
          .height(200)
          .divider({ strokeWidth: 0.5, color: '#e0e0e0', startMargin: 12, endMargin: 12 })
        }
        .width('100%')
        .backgroundColor('#fafafa')
        .border({ width: { bottom: 1 }, color: '#e0e0e0' })
      }

      // Web 渲染区
      Web({ src: '', controller: this.webController })
        .width('100%')
        .layoutWeight(1)
        .margin({ bottom: 10 })
        .javaScriptAccess(true)
        .domStorageAccess(true)
        .zoomAccess(true)
        .fileAccess(true)
        .cacheMode(CacheMode.None)
        .onControllerAttached(() => {
          // Web 首帧 attach 时立即 loadUrl 会被丢弃，延迟到首帧之后再加载
          setTimeout(() => {
            this.renderHtml(this.htmlContent);
          }, 200);
        })
    }
    .width('100%')
    .height('100%')
  }
}

/** 工具辅助类。 */
class Fb2App {
  static buildWelcomeHtml(): string {
    return '<html><body style="padding:24px;font-family:sans-serif;color:#888;font-size:40px;">' +
      '<h2 style="color:#333">Fb2App</h2>' +
      '<p>点击上方按钮加载 .fb2 文件。</p>' +
      '<ul>' +
      '<li><b>打开文件</b> - 从存储选择任意 .fb2</li>' +
      '<li><b>样例小说</b> - 内置样例: example.fb2</li>' +
      '<li><b>目录</b> - 查看书籍章节结构</li>' +
      '</ul>' +
      '</body></html>';
  }
}
