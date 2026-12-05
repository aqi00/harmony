import { BusinessError } from '@kit.BasicServicesKit';
import { picker } from '@kit.CoreFileKit';
import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';
import { UmdParser } from '../umd/UmdParser';
import { UmdBook } from '../umd/UmdBook';
import { UmdHtml } from '../umd/UmdHtml';
import { FileUtil } from '../umd/FileUtil';

/** 内置样例（resfile 目录） */
const SAMPLE_UMD1: string = 'swing.umd';
const SAMPLE_UMD2: string = 'magic.umd';

/** 取路径或 URI 中的文件名 */
function fileNameOf(p: string): string {
  const idx = Math.max(p.lastIndexOf('/'), p.lastIndexOf('\\'));
  const name = idx >= 0 ? p.substring(idx + 1) : p;
  return name.length > 0 ? name : p;
}

/**
 * ArkUI 主页面 —— 替代 Android 侧 MainActivity + activity_main.xml，
 * 布局参考 DocxApp 的 pages/Index.ets（按钮行 + ArkWeb 渲染区）。
 */
@Entry
@Component
struct UmdReaderPage {
  // ---------- UI 状态 ----------
  @State filePath: string = '';
  @State bookTitle: string = 'UmdApp';
  @State author: string = '';
  @State chapterIndex: number = 0;
  @State chapterCount: number = 0;
  @State chapterTitle: string = '未打开文件';
  @State isLoading: boolean = false;
  @State tocOptions: SelectOption[] = [];

  // ---------- Web 控制器 ----------
  private webController: webview.WebviewController = new webview.WebviewController();

  // ---------- 运行时上下文与路径 ----------
  private ctx: common.UIAbilityContext | null = null;
  /** 解析产物输出目录（可写） */
  private workDir: string = '';
  /** 内置样例的绝对路径 */
  private samplePath1: string = '';
  private samplePath2: string = '';
  private umdBook: UmdBook | null = null;

  // ---------- ArkWeb 就绪状态 ----------
  private webReady: boolean = false;
  private pageShown: boolean = false;
  private pendingUrl: string = '';
  private currentUrl: string = '';

  aboutToAppear(): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      this.ctx = ctx;
      this.workDir = ctx.filesDir + '/umd';
      FileUtil.ensureDir(this.workDir);

      // UIAbilityContext.resourceDir 一般已指向 resources/resfile
      this.samplePath1 = this.resolveSample(SAMPLE_UMD1);
      this.samplePath2 = this.resolveSample(SAMPLE_UMD2);

      const welcome = this.workDir + '/welcome.html';
      FileUtil.writeText(welcome, UmdHtml.buildWelcome());
      this.pendingUrl = 'file://' + welcome;
      console.info('UmdApp samplePath1 = ' + this.samplePath1 + ' , ' + this.samplePath2);
    } catch (e) {
      console.info('Index.aboutToAppear failed ' + String(e));
    }
  }

  /** 在 resourceDir 下定位内置样例（兼容 resfile 直接挂载与 resfile 子目录两种布局） */
  private resolveSample(fileName: string): string {
    const ctx = this.ctx;
    if (ctx === null) {
      return '';
    }
    const direct = ctx.resourceDir + '/' + fileName;
    if (FileUtil.exists(direct)) {
      return direct;
    }
    const nested = ctx.resourceDir + '/resfile/' + fileName;
    if (FileUtil.exists(nested)) {
      return nested;
    }
    return '';
  }

  // ============================================================
  // 文件选择（对应 Android 的 ActivityResultLauncher）
  // ============================================================
  private chooseDocument(): void {
    const ctx = this.ctx;
    if (ctx === null || this.isLoading) {
      return;
    }
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['.umd'];
    const documentPicker = new picker.DocumentViewPicker(ctx);
    documentPicker.select(options).then((uris: Array<string>) => {
      if (uris.length === 0) {
        console.info('documentPicker.select canceled');
        return;
      }
      this.openUmdFile(uris[0]);
    }).catch((err: BusinessError) => {
      console.info('documentPicker.select failed ' + JSON.stringify(err));
      this.showError('打开文件失败', '文档选择器返回错误：' + JSON.stringify(err));
    });
  }

  // ============================================================
  // 解析入口
  // ============================================================
  private openUmdFile(pathOrUri: string): void {
    this.isLoading = true;
    this.filePath = fileNameOf(pathOrUri);
    this.chapterTitle = '正在解析…';

    // 让加载状态先渲染出来，再执行较重的解压
    setTimeout(() => {
      try {
        const bytes = FileUtil.readBytes(pathOrUri);
        const book = UmdParser.parse(bytes);
        this.applyBook(book, this.filePath);
      } catch (e) {
        console.info('openUmdFile failed ' + String(e));
        this.chapterTitle = '解析失败';
        this.showError('UMD 解析失败', String(e));
      } finally {
        this.isLoading = false;
      }
    }, 30);
  }

  private openSample(path: string): void {
    if (this.isLoading) {
      return;
    }
    if (path.length === 0) {
      this.showError('未找到内置样例', 'resfile 目录下没有对应的 .umd 样例文件');
      return;
    }
    this.openUmdFile(path);
  }

  /** 书籍解析成功后初始化界面状态 */
  private applyBook(book: UmdBook, fileName: string): void {
    this.umdBook = book;
    this.bookTitle = book.header.title.length > 0 ? book.header.title : fileName;
    this.author = book.header.author;
    this.chapterCount = book.chapterCount();

    const options: SelectOption[] = [];
    for (let i = 0; i < this.chapterCount; i++) {
      options.push({ value: book.chapterTitle(i) });
    }
    this.tocOptions = options;
    this.renderChapter(0);
  }

  /** 渲染指定章节：生成 HTML 落到沙箱，再交给 ArkWeb 加载 */
  private renderChapter(index: number): void {
    const book = this.umdBook;
    if (book === null) {
      return;
    }
    let idx = index;
    if (idx < 0) {
      idx = 0;
    }
    if (idx >= this.chapterCount) {
      idx = this.chapterCount - 1;
    }
    this.chapterIndex = idx;
    this.chapterTitle = book.chapterTitle(idx);

    const pagePath = this.workDir + '/chapter_' + idx + '.html';
    FileUtil.writeText(pagePath, UmdHtml.buildChapter(book, idx));
    this.loadUrl('file://' + pagePath);
  }

  private showError(title: string, message: string): void {
    const path = this.workDir + '/error.html';
    FileUtil.writeText(path, UmdHtml.buildError(title, message));
    this.loadUrl('file://' + path);
  }

  // ============================================================
  // ArkWeb 加载（冷启动期间 loadUrl 可能被丢弃，先入队，就绪后补加载）
  // ============================================================
  private loadUrl(url: string): void {
    this.currentUrl = url;
    if (!this.webReady) {
      this.pendingUrl = url;
      return;
    }
    try {
      this.webController.loadUrl(url);
      this.pendingUrl = '';
    } catch (e) {
      console.info('loadUrl failed ' + String(e));
      this.pendingUrl = url;
    }
  }

  private flushPending(): void {
    if (!this.webReady || this.pendingUrl.length === 0) {
      return;
    }
    const url = this.pendingUrl;
    this.pendingUrl = '';
    try {
      this.webController.loadUrl(url);
    } catch (e) {
      console.info('flushPending loadUrl failed ' + String(e));
      this.pendingUrl = url;
    }
  }

  // ============================================================
  // UI
  // ============================================================
  build() {
    Column() {
      // 第一行：打开文件 / 两个内置样例
      Row( {space: 4} ) {
        Button('打开UMD文件')
          .fontSize(16)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .onClick(() => this.chooseDocument())

        Button('飘来荡去')
          .fontSize(16)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.openSample(this.samplePath1))

        Button('魔法变')
          .fontSize(16)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.openSample(this.samplePath2))
      }
      .width('100%')
      .padding({ left: 4, right: 4, top: 8, bottom: 4 })

      // 第二行：上一章 / 目录（章节跳转）/ 下一章
      Row() {
        Button('上一章')
          .fontSize(15)
          .type(ButtonType.Normal)
          .enabled(this.chapterCount > 0 && !this.isLoading && this.chapterIndex > 0)
          .width(84)
          .margin({ left: 8 })
          .onClick(() => this.renderChapter(this.chapterIndex - 1))

        Select(this.tocOptions)
          .selected(this.chapterIndex)
          .value(this.chapterCount > 0 ?
            (this.chapterTitle + '  (' + (this.chapterIndex + 1) + '/' + this.chapterCount + ')') :
            (this.isLoading ? '正在解析…' : '目录'))
          .font({ size: 13 })
          .enabled(this.chapterCount > 0 && !this.isLoading)
          .layoutWeight(1)
          .margin({ left: 6, right: 6 })
          .onSelect((index: number) => this.renderChapter(index))

        Button('下一章')
          .fontSize(15)
          .type(ButtonType.Normal)
          .enabled(this.chapterCount > 0 && !this.isLoading && this.chapterIndex < this.chapterCount - 1)
          .width(84)
          .margin({ right: 8 })
          .onClick(() => this.renderChapter(this.chapterIndex + 1))
      }
      .width('100%')
      .margin({ top: 2, bottom: 4 })

      // 正文渲染区
      Web({ src: '', controller: this.webController })
        .width('100%')
        .layoutWeight(1)
        .margin({ bottom: 10 })
        .javaScriptAccess(true)
        .zoomAccess(true)
        .fileAccess(true)
        .onControllerAttached(() => {
          // ArkWeb 引擎冷启动较慢，稍作延迟后再加载
          setTimeout(() => {
            this.webReady = true;
            this.flushPending();
          }, 300);
          // 若首次加载被引擎丢弃（收不到 onPageEnd），再做一次补偿加载
          setTimeout(() => {
            if (!this.pageShown && this.currentUrl.length > 0) {
              try {
                this.webController.loadUrl(this.currentUrl);
              } catch (e) {
                console.info('retry loadUrl failed ' + String(e));
              }
            }
          }, 3000);
        })
        .onPageEnd(() => {
          this.pageShown = true;
          this.webReady = true;
          this.flushPending();
        })
    }
    .width('100%')
    .height('100%')
  }
}
