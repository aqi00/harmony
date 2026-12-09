import { BusinessError } from '@ohos.base';
import { picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { CEBXFileWrapper, CEBXDocWrapper } from '../cebx/CebxKit';
import { CebxDocument } from '../cebx/CebxDocument';
import { CebParser, CebConvertResult } from '../ceb/CebParser';
import { FileUtil } from '../ceb/FileUtil';

/** 内置样例：CEB（Founder CEB 容器 + 3DES-OFB） */
const SAMPLE_CEB_NY: string = 'nongye.ceb';
const SAMPLE_CEB_HN: string = 'hunan.ceb';
const SAMPLE_CEBX_NC: string = 'nongcun.cebx';
const SAMPLE_CEBX_NC2: string = 'nongcun2.cebx';
/** 内置样例：CEBX（@XDA 容器）—— 交通公文 */
const SAMPLE_CEBX_QT: string = 'qingtian.cebx';
/** 内置样例：CEBX（@XDA 容器）—— 医保公文（多页表格） */
const SAMPLE_CEBX_LS: string = 'lishui.cebx';
const SAMPLE_CEBX_JM: string = 'jiangmen.cebx';
const SAMPLE_CEBX_WX: string = 'wuxi.cebx';
const SAMPLE_CEBX_WX2: string = 'wuxi2.cebx';
const SAMPLE_CEBX_WX3: string = 'wuxi3.cebx';

/** 视图模式 */
const VIEW_WELCOME: number = 0;
const VIEW_PDF: number = 1;

/** 自定义虚拟域：pdf.js 查看页与 PDF 字节都由 onInterceptRequest 提供 */
const CEB_ORIGIN: string = 'https://ceb.local';
const PDF_PAGE_URL: string = CEB_ORIGIN + '/ceb/index.html';

/**
 * 页面（pdf.js 查看器）→ ArkTS 的回调桥。方法列表在 javaScriptProxy 中注册，
 * 页面通过 window.cebBridge.onStatus(...) 等调用。
 */
class CebBridge {
  onStatusCb: (text: string) => void = (text: string) => {};
  onErrorCb: (text: string) => void = (text: string) => {};
  onPageChangedCb: (current: number, total: number) => void = (current: number, total: number) => {};
  onDoneCb: (pages: number) => void = (pages: number) => {};
  onReadyCb: () => void = () => {};

  onStatus(text: string): void {
    this.onStatusCb(text);
  }

  onError(text: string): void {
    this.onErrorCb(text);
  }

  onPageChanged(current: number, total: number): void {
    this.onPageChangedCb(current, total);
  }

  onDone(pages: number): void {
    this.onDoneCb(pages);
  }

  onReady(): void {
    this.onReadyCb();
  }
}

/**
 * ArkUI 主页面 —— 对应 Android 侧的 MainActivity + activity_main.xml。
 *
 * CEB 分支：读取 .ceb -> CebParser 解出标准 PDF -> 字节交给内嵌 pdf.js
 *           页面渲染（模拟器没有 PDF Kit，不走原生 PdfView）。
 * CEBX 分支：读取 .cebx -> CebxDocument 解 @XDA 容器 -> CebxPdf 按公文版式
 *            生成 A4 PDF -> 走与 CEB 相同的 pdf.js 渲染管线。
 *            打开流程与反编译的 CEBX 引擎（com.founder.cebxkit）一致：
 *            CEBXFileWrapper.Init/Open → OpenDoc(0) → GetPageCount/GetPageBox →
 *            RenderPage；本工程用 ArkTS 重新实现这条链路（见 cebx/CebxKit.ets），
 *            RenderPage 以整篇 PDF 交付，由内嵌 pdf.js 查看页逐页渲染。
 */
@Entry
@Component
struct CebReaderPage {

  // ---------- UI 状态 ----------
  @State filePath: string = '';
  @State status: string = '就绪';
  @State pageInfo: string = '';
  @State isBusy: boolean = false;
  @State errorMsg: string = '';
  @State viewMode: number = VIEW_WELCOME;

  // ---------- Web 控制器 ----------
  private pdfController: webview.WebviewController = new webview.WebviewController();

  // ---------- PDF 数据与页面状态 ----------
  private pdfBytes: ArrayBuffer = new ArrayBuffer(0);
  private pdfToken: number = 0;
  private pdfPendingToken: number = 0;
  private pdfPageReady: boolean = false;
  private hasPdf: boolean = false;
  private bridge: CebBridge = new CebBridge();

  // ---------- 上下文 ----------
  private ctx: common.UIAbilityContext | null = null;
  /** resfile 样例目录（只读，可直接 fileIo 读取） */
  private sampleDir: string = '';

  aboutToAppear(): void {
    webview.WebviewController.setWebDebuggingAccess(true);
    try {
      this.ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (this.ctx !== null) {
        this.sampleDir = this.ctx.resourceDir;
        console.info('Index.sampleDir=' + this.sampleDir);
      }
    } catch (e) {
      console.info('Index.aboutToAppear failed: ' + String(e));
    }
    this.bridge.onStatusCb = (text: string) => {
      this.status = text;
    };
    this.bridge.onErrorCb = (text: string) => {
      this.errorMsg = text;
      this.status = '失败';
    };
    this.bridge.onPageChangedCb = (current: number, total: number) => {
      this.pageInfo = total > 0 ? '第 ' + current + ' / ' + total + ' 页' : '';
    };
    this.bridge.onDoneCb = (pages: number) => {
      this.pageInfo = '第 1 / ' + pages + ' 页';
    };
    this.bridge.onReadyCb = () => {
      console.info('pdf.js viewer ready');
    };
  }

  // ============================================================
  // 文件选择
  // ============================================================
  private chooseFile(): void {
    if (this.ctx === null) {
      return;
    }
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['.ceb', '.cebx'];
    const pv = new picker.DocumentViewPicker(this.ctx);
    pv.select(options).then((uris: Array<string>) => {
      if (uris.length === 0) {
        console.info('documentPicker.select 未选择文件');
        return;
      }
      console.info('documentPicker.select ok: ' + uris[0]);
      this.openAny(uris[0], true);
    }).catch((err: BusinessError) => {
      console.info('documentPicker.select failed: ' + JSON.stringify(err));
    });
  }

  // ============================================================
  // 核心入口：按魔数分流 CEB / CEBX
  // ============================================================
  private openAny(source: string, fromUri: boolean): void {
    if (source === '' || this.isBusy) {
      return;
    }
    this.isBusy = true;
    this.errorMsg = '';
    this.pageInfo = '';
    this.filePath = FileUtil.baseName(source);
    this.status = '正在读取文件…';
    // 先让 UI 刷新出“正在读取”，再进入同步解析
    setTimeout(() => {
      try {
        const data: Uint8Array = fromUri ? FileUtil.readBytesByUri(source) : FileUtil.readBytes(source);
        if (CebxDocument.isCebx(data)) {
          this.doOpenCebx(data);
        } else {
          this.doOpenCeb(data);
        }
      } catch (e) {
        this.errorMsg = '解析异常：' + String(e);
        this.status = '失败';
        this.isBusy = false;
      }
    }, 30);
  }

  // ============================================================
  // CEB 分支：解密成 PDF，交给内嵌 pdf.js 页面
  // ============================================================
  private doOpenCeb(data: Uint8Array): void {
    const result: CebConvertResult = CebParser.convert(data);
    if (!result.success) {
      this.errorMsg = 'CEB 解析失败：' + result.error;
      this.status = '失败';
      this.isBusy = false;
      return;
    }
    const ver: string = result.version === '' ? '(空)' : result.version;
    this.showPdf(result.pdf, 'CEB v' + ver + ' · ' + result.sectionCount + ' 段 · ' +
      result.cipherName + ' · PDF ' + result.pdfSize + ' 字节');
  }

  // ============================================================
  // CEBX 分支：@XDA 容器 -> 公文版式 PDF -> 内嵌 pdf.js
  // ============================================================
  private doOpenCebx(data: Uint8Array): void {
    const file: CEBXFileWrapper = CEBXFileWrapper.open(data);
    const doc: CEBXDocWrapper | null = file.openDoc(0);
    if (doc === null) {
      file.close();
      this.errorMsg = 'CEBX 文档打开失败（OpenDoc 返回空）';
      this.status = '失败';
      this.isBusy = false;
      return;
    }
    const pdf: Uint8Array = doc.renderToPdf();
    this.showPdf(pdf, 'CEBX · ' + doc.getPageCount() + ' 页 · ' +
      file.getInternalFileCount() + ' 个内部文件 · PDF ' + Math.round(pdf.length / 1024) + ' KB');
    file.close();
  }

  /** 统一的 PDF 展示：切到 pdf.js 视图并按需打开。 */
  private showPdf(pdf: Uint8Array, status: string): void {
    this.pdfBytes = pdf.buffer.slice(
      pdf.byteOffset, pdf.byteOffset + pdf.byteLength) as ArrayBuffer;
    this.hasPdf = true;
    this.status = status;

    const wasPdf: boolean = this.viewMode === VIEW_PDF;
    this.viewMode = VIEW_PDF;
    this.pdfToken += 1;
    if (wasPdf && this.pdfPageReady) {
      this.runPdfOpen(this.pdfToken);
    } else {
      // 查看页还没加载完，等 onPageEnd 里统一打开
      this.pdfPendingToken = this.pdfToken;
    }
    this.isBusy = false;
  }

  private runPdfOpen(token: number): void {
    try {
      this.pdfController.runJavaScript('window.pdfOpen(' + token + ');')
        .catch((err: BusinessError) => {
          console.info('runJavaScript failed: ' + err.message);
        });
    } catch (e) {
      console.info('runJavaScript threw: ' + String(e));
    }
  }

  private openSample(sampleName: string): void {
    this.openAny(this.sampleDir + '/' + sampleName, false);
  }

  // ============================================================
  // HTTPS 虚拟域：把 rawfile 里的 pdf.js 查看页与 PDF 字节喂给页面
  // ============================================================
  private interceptRequest(event: OnInterceptRequestEvent): WebResourceResponse | null {
    const url = event.request.getRequestUrl();
    if (!url.startsWith(CEB_ORIGIN)) {
      return null;
    }
    try {
      const path = url.substring(CEB_ORIGIN.length).split('?')[0].split('#')[0];
      if (path === '/api/input.pdf') {
        const input = new WebResourceResponse();
        input.setResponseCode(200);
        input.setResponseMimeType('application/pdf');
        input.setResponseData(this.pdfBytes.slice(0));
        return input;
      }
      const prefix = '/ceb/';
      if (!path.startsWith(prefix)) {
        return this.notFound();
      }
      const name = decodeURIComponent(path.substring(prefix.length));
      if (name === '' || name.indexOf('..') >= 0 || name.startsWith('/')) {
        return this.notFound();
      }
      if (!this.ctx) {
        return this.notFound();
      }
      let bytes: Uint8Array;
      try {
        bytes = this.ctx.resourceManager.getRawFileContentSync('ceb/' + name);
      } catch (err) {
        console.info('rawfile not found: ceb/' + name);
        return this.notFound();
      }
      const mime: string = WebFileUtil.mimeType(name);
      const response = new WebResourceResponse();
      response.setResponseCode(200);
      response.setResponseMimeType(mime);
      if (WebFileUtil.isText(mime)) {
        response.setResponseEncoding('utf-8');
      }
      response.setResponseData(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer);
      return response;
    } catch (err) {
      console.info('intercept failed: ' + String(err));
      return this.notFound();
    }
  }

  private notFound(): WebResourceResponse {
    const response = new WebResourceResponse();
    response.setResponseCode(404);
    response.setResponseMimeType('text/plain');
    response.setResponseEncoding('utf-8');
    response.setResponseData(new ArrayBuffer(0));
    return response;
  }

  // ============================================================
  // UI
  // ============================================================
  build() {
    Column() {
      Row({ space: 0 }) {
        Button('打开CEB文件')
          .fontSize(15).padding(4)
          .enabled(!this.isBusy)
          .onClick(() => this.chooseFile())

        Button('农业CEB')
          .fontSize(15).padding(4)
          .enabled(!this.isBusy && this.sampleDir !== '')
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_CEB_NY))

        Button('湖南CEB')
          .fontSize(15).padding(4)
          .enabled(!this.isBusy && this.sampleDir !== '')
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_CEB_HN))

        Button('农村CEBX')
          .fontSize(15).padding(4)
          .enabled(!this.isBusy && this.sampleDir !== '')
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_CEBX_NC))

      }
      .padding({ left: 0, right: 0, top: 4, bottom: 4 })

      Row({ space: 0 }) {
        Button('青田CEBX')
          .fontSize(15).padding(4)
          .enabled(!this.isBusy && this.sampleDir !== '')
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_CEBX_QT))

        Button('丽水CEBX')
          .fontSize(15).padding(4)
          .enabled(!this.isBusy && this.sampleDir !== '')
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_CEBX_LS))

        Button('江门CEBX')
          .fontSize(15).padding(4)
          .enabled(!this.isBusy && this.sampleDir !== '')
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_CEBX_JM))

        Button('无锡CEBX')
          .fontSize(15).padding(4)
          .enabled(!this.isBusy && this.sampleDir !== '')
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_CEBX_WX))
      }
      .padding({ left: 0, right: 0, top: 0, bottom: 4 })

      Row({ space: 0 }) {
        Button('农村二CEBX')
          .fontSize(15).padding(4)
          .enabled(!this.isBusy && this.sampleDir !== '')
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_CEBX_NC2))

        Button('无锡二CEBX')
          .fontSize(15).padding(4)
          .enabled(!this.isBusy && this.sampleDir !== '')
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_CEBX_WX2))

        Button('无锡三CEBX')
          .fontSize(15).padding(4)
          .enabled(!this.isBusy && this.sampleDir !== '')
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_CEBX_WX3))
      }
      .padding({ left: 0, right: 0, top: 0, bottom: 4 })

      Text(this.filePath === '' ? '尚未打开文件' : this.filePath)
        .width('100%')
        .fontSize(14)
        .fontColor('#555555')
        .padding({ left: 4, right: 4, top: 0 })

      Text(this.pageInfo === '' ? this.status : this.status + ' · ' + this.pageInfo)
        .width('100%')
        .fontSize(14)
        .fontColor('#888888')
        .padding({ left: 4, right: 4, top: 2 })

      if (this.errorMsg !== '') {
        Text(this.errorMsg)
          .width('100%')
          .fontSize(14)
          .fontColor('#CC0000')
          .padding({ left: 4, right: 4, top: 4 })
      }

      if (this.viewMode === VIEW_WELCOME) {
        Column() {
          Text('CebxApp')
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor('#333333')
            .margin({ top: 20, bottom: 10 })
          Text('点击上方按钮打开 .ceb / .cebx 文件，或加载内置样例')
            .fontSize(14)
            .fontColor('#888888')
            .margin({ bottom: 16 })
          Text('支持两种格式')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor('#444444')
            .margin({ bottom: 10 })
          Text('CEB（方正复合二进制，nongye.ceb / hunan.ceb）\n' +
            '1. 解析 @Founder CEB 容器段表，取最长段作为 PDF 主体\n' +
            '2. Founder-RC4 解密主体（每 64 KiB 重置，保留原版 PRGA 缺陷）\n' +
            '3. 算法 ID 高位为 1 时，用内置 RSA-512 常量解包 3DES 密钥\n' +
            '4. 按低位选择 3DES-OFB / 3DES-CFB64，逐 stream 解密\n' +
            '5. 抹掉 /Encrypt 标记，得到原始 PDF，交给内嵌 pdf.js 渲染\n' +
            '\nCEBX（@XDA 虚拟容器，解析流程改写自 com.founder.cebxkit 引擎）\n' +
            '1. CEBXFileWrapper.open：解析入口链（C.En）与 NameTable，' +
            '还原内部文件表（XdaPackage）\n' +
            '2. 每个内部文件是 BitStream + ECS 段，逆序应用 zlib 解压' +
            '（Inflate / SxcReader）\n' +
            '3. CEBXDocWrapper.getPageCount：Document.xml 给出页数与' +
            '页面尺寸（1/10mm）（CebxDocument）\n' +
            '4. PageRes 值池按 token 还原文本、字号、表格行（CebxLayout）\n' +
            '5. renderToPdf：按公文版式生成 PDF（CebxPdf，对应 RenderPage），' +
            '交给内嵌 pdf.js 渲染\n' +
            '\n注：CEBX 原版为绝对定位排版，对象坐标保存在未公开的结构流中，' +
            '这里按阅读顺序重排呈现，不保证与原版逐字位置一致。')
            .fontSize(14)
            .fontColor('#666666')
            .lineHeight(16)
            .margin({ left: 8, right: 8 })
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 4, right: 4 })
        .alignItems(HorizontalAlign.Start)
      } else if (this.viewMode === VIEW_PDF) {
        Web({ src: PDF_PAGE_URL, controller: this.pdfController })
          .width('100%')
          .layoutWeight(1)
          .margin({ bottom: 10 })
          .javaScriptAccess(true)
          .domStorageAccess(true)
          .zoomAccess(true)
          .fileAccess(false)
          .cacheMode(CacheMode.None)
          .javaScriptProxy({
            object: this.bridge,
            name: 'cebBridge',
            methodList: ['onStatus', 'onError', 'onPageChanged', 'onDone', 'onReady'],
            controller: this.pdfController
          })
          .onInterceptRequest((event: OnInterceptRequestEvent) => {
            return this.interceptRequest(event) as WebResourceResponse;
          })
          .onLoadIntercept((event: OnLoadInterceptEvent) => {
            const url = event.data.getRequestUrl();
            return !url.startsWith(CEB_ORIGIN);
          })
          .onPageEnd((event: OnPageEndEvent) => {
            this.pdfPageReady = true;
            if (this.pdfPendingToken > 0) {
              const token = this.pdfPendingToken;
              this.pdfPendingToken = 0;
              this.runPdfOpen(token);
            } else if (this.hasPdf) {
              // 视图切回时 Web 重建，恢复最后一次 PDF
              this.runPdfOpen(this.pdfToken);
            }
          })
      }
    }
    .width('100%')
    .height('100%')
  }
}

/** rawfile 的 MIME 辅助。 */
class WebFileUtil {
  static mimeType(name: string): string {
    const lower = name.toLowerCase();
    if (lower.endsWith('.html')) {
      return 'text/html';
    }
    if (lower.endsWith('.mjs') || lower.endsWith('.js')) {
      return 'text/javascript';
    }
    if (lower.endsWith('.css')) {
      return 'text/css';
    }
    if (lower.endsWith('.json')) {
      return 'application/json';
    }
    return 'application/octet-stream';
  }

  static isText(mime: string): boolean {
    return mime.startsWith('text/') || mime === 'application/json';
  }
}
