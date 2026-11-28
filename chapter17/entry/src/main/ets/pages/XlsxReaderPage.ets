import { BusinessError } from '@ohos.base';
import { fileIo, picker } from '@kit.CoreFileKit';
import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';
import { XlsxJob } from '../xlsx/XlsxJob';
import { FileUtil } from '../xlsx/FileUtil';

/** 内置样例：合并/冻结/换行/图片/各类数字格式 + 900 行长表；放在 resources/rawfile */
const SAMPLE_MAIN = 'sales.xlsx';
/** 内置样例：date1904="true" 的日期系统；放在 resources/resfile，和 DocxApp 读法一致 */
const SAMPLE_1904 = 'dates1904.xlsx';

/** Web 页面里的页签、翻页按钮通过名为 xlsxBridge 的代理回调 ArkTS。 */
class XlsxBridge {
  sheetHandler: (index: number) => void = (index: number): void => {};
  pageHandler: (index: number) => void = (index: number): void => {};

  sheet(index: number): void {
    this.sheetHandler(index);
  }

  page(index: number): void {
    this.pageHandler(index);
  }
}

/**
 * 主页面：选文件 → 解析 xlsx → 把当前「工作表 + 页」渲染成 HTML 交给 Web 组件。
 */
@Entry
@Component
struct XlsxReaderPage {

  // ---------- UI 状态 ----------
  @State statusText: string = '点「打开 xlsx」选择文件，或先看内置样例';
  @State statusIsError: boolean = false;
  @State isLoading: boolean = false;

  // ---------- Web ----------
  private webController: webview.WebviewController = new webview.WebviewController();
  private bridge: XlsxBridge = new XlsxBridge();

  // ---------- 解析会话 ----------
  private job: XlsxJob | null = null;
  private baseUrl: string = '';

  // ---------- 目录 ----------
  private ctx: common.UIAbilityContext | null = null;
  /** 内置样例落盘目录 */
  private workDir: string = '';
  /** resfile 兜底路径的根，不同版本落点不一致，只在 rawfile 读取失败时试探 */
  private resourceDir: string = '';
  /** 图片解压目录，HTML 里的 img 用 file:// 引用它 */
  private imagesDir: string = '';
  /** 样例名 → 已落盘路径，省掉每次点击都重新拷一遍 */
  private sampleCache: Map<string, string> = new Map<string, string>();

  aboutToAppear(): void {
    try {
      this.ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (this.ctx !== null) {
        this.workDir = this.ctx.filesDir + '/xlsx';
        this.resourceDir = this.ctx.resourceDir;
        this.imagesDir = this.ctx.cacheDir + '/xlsx_images';
        this.baseUrl = 'file://' + this.imagesDir;
        FileUtil.ensureDir(this.workDir);
        FileUtil.ensureDir(this.imagesDir);
        console.info('Index dirs:', this.workDir, this.resourceDir, this.imagesDir);
      }
      // 代理方法运行在 JS 调用栈里，渲染动作延后一拍，避免和 loadData 重入
      this.bridge.sheetHandler = (index: number): void => this.defer((): void => this.showSheet(index));
      this.bridge.pageHandler = (index: number): void => this.defer((): void => this.showPage(index));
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
    options.fileSuffixFilters = ['.xlsx'];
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
   * 取出内置样例，返回可解析的沙箱路径。
   * preferResfile=true 走 Context.resourceDir（DocxApp 的做法），否则走 resourceManager 的 rawfile；
   * 两条路互为兜底，日志会记下真正命中的那一条。
   */
  private readSample(name: string, preferResfile: boolean): string {
    const cached = this.sampleCache.get(name);
    if (cached !== undefined && FileUtil.exists(cached)) return cached;

    const ctx = this.ctx;
    if (ctx === null) throw new Error('上下文未就绪');
    const dst = this.workDir + '/' + name;
    const first = preferResfile ? this.fromResfile(name, dst) : this.fromRawfile(ctx, name, dst);
    const hit = first.length > 0 ? first
      : (preferResfile ? this.fromRawfile(ctx, name, dst) : this.fromResfile(name, dst));
    if (hit.length === 0) {
      throw new Error('内置样例未打包进应用: ' + name + '，resourceDir=' + this.resourceDir);
    }
    this.sampleCache.set(name, hit);
    return hit;
  }

  /** rawfile：resourceManager 直接给字节，不依赖任何沙箱路径。读不到返回空串。 */
  private fromRawfile(ctx: common.UIAbilityContext, name: string, dst: string): string {
    try {
      const bytes = ctx.resourceManager.getRawFileContentSync(name);
      FileUtil.writeBytes(dst, bytes);
      console.info('Index.fromRawfile hit', name, bytes.byteLength, '->', dst);
      return dst;
    } catch (e) {
      console.info('Index.fromRawfile miss', name, String(e));
      return '';
    }
  }

  /** resfile：真机上 Context.resourceDir 就是 …/entry/resources/resfile，文件名直接拼。 */
  private fromResfile(name: string, dst: string): string {
    const src = this.resourceDir + '/' + name;
    if (!FileUtil.exists(src)) {
      console.info('Index.fromResfile miss', name, src);
      return '';
    }
    console.info('Index.fromResfile hit', src);
    fileIo.copyFileSync(src, dst);
    return dst;
  }

  private openPath(pathOrUri: string): void {
    if (pathOrUri.length === 0) return;
    this.isLoading = true;
    this.setStatus('正在解析 ' + PageText.fileNameOf(pathOrUri) + ' …', false);

    setTimeout((): void => {
      XlsxJob.open(pathOrUri, this.imagesDir).then((opened: XlsxJob): void => {
        this.job = opened;
        this.loadHtml(opened.html());
        this.setStatus(PageText.describe(opened, opened.currentSheet(), opened.currentPage()), false);
        this.isLoading = false;
      }, (reason: Object): void => {
        console.info('Index.openPath failed', String(reason));
        this.job = null;
        this.loadHtml(PageText.errorHtml(String(reason)));
        this.setStatus('解析失败: ' + String(reason) + '（' + pathOrUri + '）', true);
        this.isLoading = false;
      });
    }, 30);
  }

  private openSample(name: string, fromResfile: boolean): void {
    try {
      this.openPath(this.readSample(name, fromResfile));
    } catch (e) {
      console.info('Index.openSample failed', name, String(e));
      this.isLoading = false;
      this.setStatus('读取内置样例 ' + name + ' 失败: ' + String(e), true);
    }
  }

  private showSheet(index: number): void {
    const job = this.job;
    if (job === null) return;
    this.loadHtml(job.showSheet(index));
    this.setStatus(PageText.describe(job, job.currentSheet(), job.currentPage()), false);
  }

  private showPage(index: number): void {
    const job = this.job;
    if (job === null) return;
    this.loadHtml(job.showPage(index));
    this.setStatus(PageText.describe(job, job.currentSheet(), job.currentPage()), false);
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

  private setStatus(text: string, isError: boolean): void {
    this.statusText = text;
    this.statusIsError = isError;
  }

  // ============================================================
  // UI
  // ============================================================
  build() {
    Column() {
      Row() {
        Button('打开 xlsx')
          .fontSize(16)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.chooseDocument())

        Button('内置样例')
          .fontSize(16)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .margin({ left: 6 })
          .onClick(() => this.openSample(SAMPLE_MAIN, true))

        Button('1904 日期')
          .fontSize(16)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .margin({ left: 6 })
          .onClick(() => this.openSample(SAMPLE_1904, true))
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 8, bottom: 6 })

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
          name: 'xlsxBridge',
          methodList: ['sheet', 'page'],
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

  /** 状态栏：第几个表 / 第几页。 */
  static describe(job: XlsxJob, sheetIndex: number, pageIndex: number): string {
    const names = job.sheetNames();
    const name = sheetIndex < names.length ? names[sheetIndex] : '无工作表';
    return name + '　工作表 ' + (sheetIndex + 1) + '/' + names.length + '　第 ' + (pageIndex + 1) + ' 页';
  }

  static welcomeHtml(): string {
    return '<html><body style="padding:24px;font-family:sans-serif;color:#666;font-size:24px">' +
      '<h3 style="color:#222">XlsxApp</h3>' +
      '<p>点「打开 xlsx」选择文件，或先看内置样例：</p>' +
      '<ul><li>内置样例：合并单元格、冻结窗格、自动换行、货币/日期/百分比格式、内嵌图片、900 行长表分页</li>' +
      '<li>1904 日期：date1904 工作簿，同一序列号显示的日期比 1900 系统晚 4 年</li></ul>' +
      '<p style="color:#bbb;font-size:20px">表格由 xlsx(OOXML) 直接解析生成，' +
      '页签与翻页按钮通过 jsProxy 回调 ArkTS 重新渲染当前页。</p>' +
      '</body></html>';
  }

  static errorHtml(detail: string): string {
    return '<html><body style="padding:24px;font-family:sans-serif;color:#C0392B;font-size:24px">' +
      '<h3>解析失败</h3><pre style="white-space:pre-wrap;font-size:20px">' +
      detail.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;') +
      '</pre></body></html>';
  }
}
