/**
 * CAJ 阅读器主页面。
 *
 * 结构参考同目录 DocxApp 的 Index.ets：顶部按钮行 + 状态栏 + ArkWeb 内容区。
 * CAJ 解析沿用 koodo-reader 的 caj2pdf-rust（WASM，已针对 tagged legacy-24
 * 文本记录打过补丁），转换在页面内经 WebAssembly 完成，PDF 由 pdf.js 渲染。
 */
import { BusinessError } from '@ohos.base';
import { fileIo, picker } from '@kit.CoreFileKit';
import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';

const TAG = 'CajIndex';
/** 自定义虚拟域：所有静态资源与待转换的 CAJ 字节都由 onInterceptRequest 提供 */
const CAJ_ORIGIN = 'https://caj.local';
const PAGE_URL = CAJ_ORIGIN + '/caj/index.html';
/** 内置样例（resfile 目录） */
const SAMPLE_CAJ1 = 'niguangnan.caj';
const SAMPLE_CAJ2 = 'xuesheng.caj';

const TEXT_SECONDARY = '#6B7280';
const BRAND = '#0F766E';
const ERROR_COLOR = '#B91C1C';

/**
 * 页面 → ArkTS 的回调桥。方法列表在 javaScriptProxy 中注册，
 * 页面通过 window.cajBridge.onStatus(...) 等调用。
 */
class CajBridge {
  onStatusCb: (text: string) => void = (text: string) => {};
  onProgressCb: (value: number) => void = (value: number) => {};
  onErrorCb: (text: string) => void = (text: string) => {};
  onPageChangedCb: (current: number, total: number) => void = (current: number, total: number) => {};
  onDoneCb: (pages: number) => void = (pages: number) => {};
  onReadyCb: () => void = () => {};

  onStatus(text: string): void {
    this.onStatusCb(text);
  }

  onProgress(value: number): void {
    this.onProgressCb(value);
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

@Entry
@Component
struct CajReaderPage {
  @State fileName: string = '';
  @State statusText: string = '等待打开 CAJ 文件';
  @State pageInfo: string = '';
  @State progress: number = 0;
  @State loading: boolean = false;
  @State errorText: string = '';

  private webController: webview.WebviewController = new webview.WebviewController();
  private bridge: CajBridge = new CajBridge();
  private ctx: common.UIAbilityContext | null = null;
  /** 当前待转换的 CAJ 字节，onInterceptRequest 里按请求返回 */
  private cajBytes: ArrayBuffer = new ArrayBuffer(0);
  /** 每次打开文件自增，页面拿它做请求参数并丢弃过期结果 */
  private token: number = 0;
  private pendingToken: number = 0;
  private pageReady: boolean = false;
  private autoOpened: boolean = false;

  aboutToAppear(): void {
    this.ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.bridge.onStatusCb = (text: string) => {
      this.statusText = text;
    };
    this.bridge.onProgressCb = (value: number) => {
      this.progress = value;
    };
    this.bridge.onErrorCb = (text: string) => {
      this.errorText = text;
      this.loading = false;
    };
    this.bridge.onPageChangedCb = (current: number, total: number) => {
      this.pageInfo = total > 0 ? `第 ${current} / ${total} 页` : '';
    };
    this.bridge.onDoneCb = (pages: number) => {
      this.loading = false;
      this.progress = 100;
    };
    this.bridge.onReadyCb = () => {
      this.pageReady = true;
      this.flushPending();
      //this.openInitialSample();
    };
    console.info(`${TAG} aboutToAppear, resourceDir=${this.ctx.resourceDir}`);
  }

  // /** 首次进入时自动打开内置样例，省去用户先点按钮。 */
  // private openInitialSample(): void {
  //   if (this.autoOpened || this.token > 0) {
  //     return;
  //   }
  //   this.autoOpened = true;
  //   this.openSample(SAMPLE_CAJ1);
  // }

  // ============================================================
  // 文件选择 / 打开
  // ============================================================
  private chooseDocument(): void {
    if (!this.ctx) {
      return;
    }
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['.caj', '.CAJ'];
    const documentPicker = new picker.DocumentViewPicker(this.ctx);
    documentPicker.select(options).then((uris: Array<string>) => {
      if (uris.length === 0) {
        console.info(`${TAG} documentPicker cancelled`);
        return;
      }
      const uri = uris[0];
      try {
        const bytes = CajFileUtil.readBytesByUri(uri);
        this.startOpen(CajFileUtil.displayName(uri), bytes);
      } catch (err) {
        this.failOpen(`读取文件失败：${(err as Error).message}`);
      }
    }).catch((err: BusinessError) => {
      console.info(`${TAG} documentPicker failed: ${err.message}`);
      this.failOpen(`选择文件失败：${err.message}`);
    });
  }

  private openSample(sample_name: string): void {
    if (!this.ctx) {
      return;
    }
    try {
      const path = `${this.ctx.resourceDir}/${sample_name}`;
      const bytes = CajFileUtil.readBytes(path);
      this.startOpen(sample_name, bytes);
    } catch (err) {
      this.failOpen(`读取样例失败：${(err as Error).message}`);
    }
  }

  private startOpen(name: string, bytes: Uint8Array): void {
    if (bytes.length === 0) {
      this.failOpen(`${name} 内容为空`);
      return;
    }
    this.fileName = name;
    this.errorText = '';
    this.pageInfo = '';
    this.progress = 0;
    this.loading = true;
    this.statusText = `正在读取 ${name}`;
    this.cajBytes = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
    this.token += 1;
    if (this.pageReady) {
      this.runOpen(this.token);
    } else {
      this.pendingToken = this.token;
    }
  }

  private failOpen(message: string): void {
    this.errorText = message;
    this.statusText = '打开失败';
    this.loading = false;
    console.info(`${TAG} ${message}`);
  }

  private flushPending(): void {
    if (this.pendingToken > 0) {
      const token = this.pendingToken;
      this.pendingToken = 0;
      this.runOpen(token);
    }
  }

  private runOpen(token: number): void {
    try {
      this.webController.runJavaScript(`window.cajOpen(${token});`)
        .catch((err: BusinessError) => {
          console.info(`${TAG} runJavaScript failed: ${err.message}`);
        });
    } catch (err) {
      console.info(`${TAG} runJavaScript threw: ${(err as Error).message}`);
    }
  }

  // ============================================================
  // HTTPS 虚拟域：把 rawfile 与 CAJ 字节喂给页面
  // ============================================================
  private interceptRequest(event: OnInterceptRequestEvent): WebResourceResponse | null {
    const url = event.request.getRequestUrl();
    if (!url.startsWith(CAJ_ORIGIN)) {
      return null;
    }
    try {
      const path = url.substring(CAJ_ORIGIN.length).split('?')[0].split('#')[0];
      if (path === '/api/input.caj') {
        const input = new WebResourceResponse();
        input.setResponseCode(200);
        input.setResponseMimeType('application/octet-stream');
        input.setResponseData(this.cajBytes.slice(0));
        return input;
      }
      const prefix = '/caj/';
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
        bytes = this.ctx.resourceManager.getRawFileContentSync(`caj/${name}`);
      } catch (err) {
        console.info(`${TAG} rawfile not found: caj/${name}`);
        return this.notFound();
      }
      const mime = CajFileUtil.mimeType(name);
      const response = new WebResourceResponse();
      response.setResponseCode(200);
      response.setResponseMimeType(mime);
      if (CajFileUtil.isText(mime)) {
        response.setResponseEncoding('utf-8');
      }
      response.setResponseData(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer);
      return response;
    } catch (err) {
      console.info(`${TAG} intercept failed: ${(err as Error).message}`);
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
  // UI 布局
  // ============================================================
  build() {
    Column() {
      Row({ space: 4 }) {
        Button('打开CAJ文件')
          .fontSize(17)
          .type(ButtonType.Normal)
          .onClick(() => this.chooseDocument())

        Button('科技CAJ')
          .fontSize(17)
          .type(ButtonType.Normal)
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_CAJ1))

        Button('教育CAJ')
          .fontSize(17)
          .type(ButtonType.Normal)
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_CAJ2))
      }
      .width('100%')
      .padding({ left: 4, right: 4, top: 4, bottom: 4 })

      Row() {
        Text(this.fileName === '' ? this.statusText : `${this.fileName} · ${this.statusText}`)
          .fontSize(14)
          .fontColor(this.errorText === '' ? TEXT_SECONDARY : ERROR_COLOR)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text(this.pageInfo)
          .fontSize(14)
          .fontColor(BRAND)
          .margin({ left: 8 })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 2, bottom: 4 })

      if (this.loading) {
        Progress({ value: this.progress, total: 100, type: ProgressType.Linear })
          .width('100%')
          .height(2)
          .color(BRAND)
      }

      Web({ src: PAGE_URL, controller: this.webController })
        .width('100%')
        .layoutWeight(1)
        .margin({ bottom: 0 })
        .javaScriptAccess(true)
        .domStorageAccess(true)
        .zoomAccess(true)
        .fileAccess(false)
        .cacheMode(CacheMode.None)
        .javaScriptProxy({
          object: this.bridge,
          name: 'cajBridge',
          methodList: ['onStatus', 'onProgress', 'onError', 'onPageChanged', 'onDone', 'onReady'],
          controller: this.webController
        })
        .onInterceptRequest((event: OnInterceptRequestEvent) => {
          return this.interceptRequest(event) as WebResourceResponse;
        })
        .onLoadIntercept((event: OnLoadInterceptEvent) => {
          const url = event.data.getRequestUrl();
          return !url.startsWith(CAJ_ORIGIN);
        })
        .onPageEnd((event: OnPageEndEvent) => {
          this.pageReady = true;
          this.flushPending();
        })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F7F7F7')
  }
}

/** 文件与 MIME 辅助。 */
class CajFileUtil {
  static readBytes(path: string): Uint8Array {
    return CajFileUtil.read(path);
  }

  static readBytesByUri(uri: string): Uint8Array {
    return CajFileUtil.read(uri);
  }

  private static read(path: string): Uint8Array {
    const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    try {
      const size: number = fileIo.statSync(file.fd).size;
      const data = new Uint8Array(size);
      if (size > 0) {
        fileIo.readSync(file.fd, data.buffer as ArrayBuffer);
      }
      return data;
    } finally {
      fileIo.closeSync(file);
    }
  }

  static displayName(uri: string): string {
    let name = uri.substring(uri.lastIndexOf('/') + 1);
    const query = name.indexOf('?');
    if (query >= 0) {
      name = name.substring(0, query);
    }
    try {
      return decodeURIComponent(name);
    } catch (err) {
      return name;
    }
  }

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
    if (lower.endsWith('.wasm')) {
      return 'application/wasm';
    }
    if (lower.endsWith('.ttf')) {
      return 'font/ttf';
    }
    if (lower.endsWith('.otf')) {
      return 'font/otf';
    }
    return 'application/octet-stream';
  }

  static isText(mime: string): boolean {
    return mime.startsWith('text/') || mime === 'application/json';
  }
}