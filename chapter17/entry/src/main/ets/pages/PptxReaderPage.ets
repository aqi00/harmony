import { BusinessError } from '@ohos.base';
import { fileIo, picker } from '@kit.CoreFileKit';
import { webview } from '@kit.ArkWeb';
import { common, Want } from '@kit.AbilityKit';
import { PptxJob } from '../pptx/PptxJob';
import { FileUtil } from '../pptx/FileUtil';

/** resfile 里的内置样例，覆盖占位符继承 / 图形 / 表格 / 图片裁剪 / 链接 / 图表占位等特性。 */
const SAMPLE_NAME1 = 'tangshi.pptx';
const SAMPLE_NAME2 = 'sample.pptx';

/** Web 页面里的翻页按钮、目录、内部超链接通过名为 pptxBridge 的代理回调 ArkTS。 */
class PptxBridge {
  goHandler: (index: number) => void = (index: number): void => {};
  openHandler: (url: string) => void = (url: string): void => {};

  go(index: number): void {
    this.goHandler(index);
  }

  /** 外部链接：页面里的 target 拦截不了，交给系统浏览器。 */
  open(url: string): void {
    this.openHandler(url);
  }
}

/**
 * 主页面：选文件 → 解析 pptx → 把当前页渲染成 HTML 交给 Web 组件。
 *
 * 解析只做一次，模型常驻；翻页只重出一页 HTML，避免整份 deck 一次性灌进 loadData。
 */
@Entry
@Component
struct PptxReaderPage {

  // ---------- UI 状态 ----------
  @State statusText: string = '点「打开 pptx」选择文件，或先看内置样例';
  @State statusIsError: boolean = false;
  @State isLoading: boolean = false;

  // ---------- Web ----------
  private webController: webview.WebviewController = new webview.WebviewController();
  private bridge: PptxBridge = new PptxBridge();

  // ---------- 解析会话 ----------
  private job: PptxJob | null = null;
  private baseUrl: string = '';

  // ---------- 目录 ----------
  private ctx: common.UIAbilityContext | null = null;
  /** resfile 样例目录（只读） */
  private sampleDir: string = '';
  /** 样例拷到的可写目录，解析用的是这份副本 */
  private workDir: string = '';
  /** 图片解压目录，HTML 里的 img 用 file:// 引用它 */
  private imagesDir: string = '';
  /** 样例名 → 已落盘路径，省掉每次点击都重新拷一遍 */
  private sampleCache: Map<string, string> = new Map<string, string>();

  aboutToAppear(): void {
    try {
      this.ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (this.ctx !== null) {
        this.sampleDir = this.ctx.resourceDir;
        this.workDir = this.ctx.filesDir + '/pptx';
        this.imagesDir = this.ctx.cacheDir + '/pptx_images';
        this.baseUrl = 'file://' + this.imagesDir;
        FileUtil.ensureDir(this.workDir);
        FileUtil.ensureDir(this.imagesDir);
        console.info('Index dirs:', this.sampleDir, this.workDir, this.imagesDir);
      }
      // 代理方法运行在 JS 调用栈里，渲染动作延后一拍，避免和 loadData 重入
      this.bridge.goHandler = (index: number): void => this.defer((): void => this.showSlide(index));
      this.bridge.openHandler = (url: string): void => this.openExternal(url);
    } catch (e) {
      console.info('Index.aboutToAppear failed', String(e));
    }
  }

  /** 把一次页内操作放到下一个宏任务，等当前 JS 调用返回后再刷新页面。 */
  private defer(action: () => void): void {
    setTimeout((): void => {
      try {
        action();
      } catch (e) {
        console.info('Index.defer failed', String(e));
        this.setStatus('操作失败: ' + String(e), true);
      }
    }, 0);
  }

  // ============================================================
  // 文件选择
  // ============================================================
  private chooseDocument(): void {
    const ctx = this.ctx;
    if (ctx === null) return;
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['.pptx'];
    const pv = new picker.DocumentViewPicker(ctx);
    pv.select(options).then((uris: Array<string>) => {
      if (uris.length === 0) {
        console.info('documentPicker.select 未选择文件');
        return;
      }
      this.openPath(uris[0]);
    }).catch((err: BusinessError) => {
      console.info('documentPicker.select failed', JSON.stringify(err));
      this.setStatus('打开文件失败: ' + err.message, true);
    });
  }

  // ============================================================
  // 解析与渲染
  // ============================================================
  /**
   * 取出内置样例，返回可解析的沙箱路径。resfile 只读，先拷进 filesDir 再解析。
   * 拷不动就直接抛错：以前把不存在的路径交给解析器，屏幕上只剩一句没头没尾的
   * 「Open failed, path is …」，看不出真正缺的是包里的哪一份。
   */
  private readSample(name: string): string {
    const cached = this.sampleCache.get(name);
    if (cached !== undefined && FileUtil.exists(cached)) return cached;

    const src = this.sampleDir + '/' + name;
    const dst = this.workDir + '/' + name;
    if (!FileUtil.exists(src)) {
      console.info('Index.readSample miss', src);
      throw new Error('内置样例未打包进应用: ' + src);
    }
    fileIo.copyFileSync(src, dst);
    console.info('Index.readSample hit', src, '->', dst);
    this.sampleCache.set(name, dst);
    return dst;
  }

  private openSample(name: string): void {
    try {
      this.openPath(this.readSample(name));
    } catch (e) {
      console.info('Index.openSample failed', name, String(e));
      this.isLoading = false;
      this.setStatus('读取内置样例 ' + name + ' 失败: ' + String(e), true);
    }
  }

  private openPath(pathOrUri: string): void {
    if (pathOrUri.length === 0) return;
    this.isLoading = true;
    this.setStatus('正在解析 ' + PageText.fileNameOf(pathOrUri) + ' …', false);

    setTimeout((): void => {
      PptxJob.open(pathOrUri, this.imagesDir).then((opened: PptxJob): void => {
        this.job = opened;
        this.loadHtml(opened.html());
        this.setStatus(PageText.describe(opened, opened.currentSlide()), false);
        this.isLoading = false;
      }, (reason: Object): void => {
        console.info('Index.openPath failed', String(reason));
        this.job = null;
        this.loadHtml(PageText.errorHtml(String(reason)));
        this.setStatus('解析失败: ' + String(reason), true);
        this.isLoading = false;
      });
    }, 30);
  }

  private showSlide(index: number): void {
    const job = this.job;
    if (job === null) return;
    this.loadHtml(job.showSlide(index));
    this.setStatus(PageText.describe(job, job.currentSlide()), false);
  }

  private loadHtml(html: string): void {
    try {
      // 第 4 个参数是 baseUrl，img 的 file:// 路径需要它
      this.webController.loadData(html, 'text/html', 'utf-8', this.baseUrl);
      console.info('loadData ok, htmlLen =', html.length);
    } catch (e) {
      console.info('loadData failed', String(e));
    }
  }

  /** 外链走 target="_blank"，这里拦下来交给系统浏览器。 */
  private openExternal(url: string): void {
    const ctx = this.ctx;
    if (ctx === null || url.length === 0) return;
    if (url.indexOf('http://') !== 0 && url.indexOf('https://') !== 0) return;
    const want: Want = {
      action: 'ohos.want.action.viewData',
      entities: ['entity.system.browsable'],
      uri: url
    };
    ctx.startAbility(want).catch((err: BusinessError) => {
      console.info('Index.startAbility failed', JSON.stringify(err));
      this.setStatus('无法打开外部链接: ' + url, true);
    });
  }

  private setStatus(text: string, isError: boolean): void {
    this.statusText = text;
    this.statusIsError = isError;
  }

  // ============================================================
  // UI
  // ============================================================
  build() {
    Column() {
      Row({space: 6}) {
        Button('打开PPTX')
          .fontSize(17)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.chooseDocument())

        Button('简单PPTX')
          .fontSize(17)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_NAME1))

        Button('复杂PPTX')
          .fontSize(17)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_NAME2))
      }
      .width('100%')
      .padding({ left: 6, right: 6, top: 8, bottom: 6 })

      Text(this.statusText)
        .width('100%')
        .fontSize(16)
        .fontColor(this.statusIsError ? '#C0392B' : '#5F6368')
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding({ left: 12, right: 12, bottom: 6 })

      Web({ src: '', controller: this.webController })
        .width('100%')
        .layoutWeight(1)
        .javaScriptProxy({
          object: this.bridge,
          name: 'pptxBridge',
          methodList: ['go', 'open'],
          controller: this.webController
        })
        .javaScriptAccess(true)
        .domStorageAccess(true)
        .fileAccess(true)
        .zoomAccess(true)
        .cacheMode(CacheMode.None)
        .onControllerAttached(() => {
          const job = this.job;
          this.loadHtml(job === null ? PageText.welcomeHtml() : job.html());
        })
    }
    .width('100%')
    .height('100%')
  }
}

/** 页面辅助文案。 */
class PageText {
  static fileNameOf(p: string): string {
    const idx = Math.max(p.lastIndexOf('/'), p.lastIndexOf('\\'));
    return idx >= 0 ? p.substring(idx + 1) : p;
  }

  /** 状态栏：文档标题 + 当前页。 */
  static describe(job: PptxJob, slideIndex: number): string {
    const titles = job.slideTitles();
    const title = job.docTitle().length > 0 ? job.docTitle() : '演示文稿';
    const name = slideIndex < titles.length && titles[slideIndex].length > 0
      ? titles[slideIndex] : '（无标题）';
    return title + '　第 ' + (slideIndex + 1) + '/' + job.slideCount() + ' 页　' + name;
  }

  static welcomeHtml(): string {
    return '<html><body style="padding:24px;font-family:sans-serif;color:#666;font-size:16px">' +
      '<h3 style="color:#222">PptxApp</h3>' +
      '<p>点「打开 pptx」选择文件，或先看内置样例：</p>' +
      '<ul>' +
      '<li>占位符继承：标题/正文的字号、颜色取自版式、母版与主题</li>' +
      '<li>主题配色：clrScheme + lumMod/lumOff/tint/shade 变换，渐变与背景样式</li>' +
      '<li>自选图形：预设几何、旋转翻转、阴影、组合形状、直线与肘形连接符</li>' +
      '<li>图片：srcRect 裁剪、外部超链接、内部跳页链接</li>' +
      '<li>表格：横向纵向合并、单元格填充与边框、内部排版</li>' +
      '<li>文本：多级项目符号、自动编号、字距、高亮、竖排、自动缩放</li>' +
      '<li>其他：图表占位、页码域、备注页</li>' +
      '</ul>' +
      '<p style="color:#bbb;font-size:14px">幻灯片由 pptx(OOXML) 直接解析生成 HTML，' +
      '按 EMU→px 绝对定位后用 transform 等比缩放；' +
      '翻页按钮、目录与内部链接通过 jsProxy 回调 ArkTS 重新渲染当前页。</p>' +
      '</body></html>';
  }

  static errorHtml(detail: string): string {
    return '<html><body style="padding:24px;font-family:sans-serif;color:#C0392B;font-size:16px">' +
      '<h3>解析失败</h3><pre style="white-space:pre-wrap;font-size:14px">' +
      detail.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;') +
      '</pre></body></html>';
  }
}
