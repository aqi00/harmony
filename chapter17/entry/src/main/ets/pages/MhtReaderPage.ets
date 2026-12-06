import { BusinessError } from '@ohos.base';
import { picker } from '@kit.CoreFileKit';
import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';
import { FileUtil } from '../mht/FileUtil';
import { MhtParser } from '../mht/MhtMime';
import { MhtRenderer, MhtRenderResult } from '../mht/MhtRenderer';

/** 内置样例 MHT（位于 resources/resfile 下） */
const SAMPLE_MHT1 = 'harmonyos6.mhtml';
const SAMPLE_MHT2 = 'weifuwu.mht';

/**
 * ArkUI 主页面：选择/加载 MHT 文件，解析后交给 Web 组件渲染。
 */
@Entry
@Component
struct MhtReaderPage {

  // ---------- UI 状态 ----------
  @State filePath: string = '';
  @State statusText: string = '';
  @State isLoading: boolean = false;

  // ---------- Web 控制器 ----------
  private webController: webview.WebviewController = new webview.WebviewController();

  // ---------- 上下文 ----------
  private ctx: common.UIAbilityContext | null = null;
  /** resfile 目录（只读） */
  private sampleDir: string = '';
  /** 解析产物根目录（可写） */
  private rootDir: string = '';
  /** Web 是否已挂载控制器 */
  private controllerReady: boolean = false;
  /** 控制器未就绪时暂存的待加载 URL */
  private pendingUrl: string = '';

  aboutToAppear(): void {
    try {
      this.ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (this.ctx) {
        this.sampleDir = this.ctx.resourceDir;
        this.rootDir = this.ctx.filesDir + '/mht';
        FileUtil.ensureDir(this.rootDir);
        console.info('Index.sampleDir = ' + this.sampleDir);
      }
    } catch (e) {
      console.info('Index.aboutToAppear failed: ' + String(e));
    }
  }

  // ============================================================
  // 文件选择（替代 Android ActivityResultLauncher）
  // ============================================================
  private chooseDocument(): void {
    const ctx = this.ctx;
    if (ctx === null) {
      return;
    }
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['.mht', '.mhtml'];
    const documentPicker = new picker.DocumentViewPicker(ctx);
    documentPicker.select(options).then((uris: Array<string>) => {
      if (uris.length === 0) {
        console.info('documentPicker.select: 用户取消');
        return;
      }
      console.info('documentPicker.select ok: ' + uris[0]);
      this.openFromUri(uris[0]);
    }).catch((err: BusinessError) => {
      console.info('documentPicker.select failed: ' + JSON.stringify(err));
      this.showError('选择文件失败：' + err.message);
    });
  }

  /** 读取 picker 返回的 URI 并解析。 */
  private openFromUri(uri: string): void {
    let name = FileUtil.baseName(uri);
    try {
      name = decodeURIComponent(name);
    } catch (e) {
      // URI 未转义时保留原值
    }
    this.filePath = name;
    this.isLoading = true;
    this.statusText = '正在读取文件…';

    setTimeout(() => {
      try {
        const bytes = FileUtil.readBytesByUri(uri);
        this.renderMht(bytes, name, 'doc_' + Date.now());
      } catch (e) {
        console.info('openFromUri failed: ' + String(e));
        this.isLoading = false;
        this.showError('读取文件失败：' + String(e));
      }
    }, 30);
  }

  /** 打开内置样例。 */
  private openSample(sample_name: string): void {
    this.filePath = sample_name;
    this.isLoading = true;
    this.statusText = '正在读取样例…';

    setTimeout(() => {
      try {
        const samplePath = this.sampleDir + '/' + sample_name;
        const bytes = FileUtil.readBytes(samplePath);
        this.renderMht(bytes, sample_name, 'sample');
      } catch (e) {
        console.info('openSample failed: ' + String(e));
        this.isLoading = false;
        this.showError('读取样例失败：' + String(e));
      }
    }, 30);
  }

  // ============================================================
  // 核心解析入口
  // ============================================================
  private renderMht(bytes: Uint8Array, name: string, dirKey: string): void {
    try {
      const startAt = Date.now();
      const document = MhtParser.parse(bytes);
      const outDir = this.rootDir + '/' + dirKey;
      const result: MhtRenderResult = MhtRenderer.render(document, outDir);
      const cost = Date.now() - startAt;
      console.info('renderMht: parts=' + document.parts.length +
        ' assets=' + result.assetCount + ' cost=' + cost + 'ms htmlPath=' + result.htmlPath);

      if (!result.success) {
        this.isLoading = false;
        this.showError('解析失败：' + result.error);
        return;
      }

      const titlePart = result.title !== '' ? '《' + result.title + '》' : name;
      this.statusText = titlePart + ' · ' + result.partCount + ' 个部件 · ' +
        result.assetCount + ' 个资源 · ' + cost + 'ms';
      this.loadPage(result.htmlPath);
    } catch (e) {
      console.info('renderMht failed: ' + String(e));
      this.showError('解析异常：' + String(e));
    } finally {
      this.isLoading = false;
    }
  }

  /** 加载本地生成的 index.html。 */
  private loadPage(htmlPath: string): void {
    const url = encodeURI('file://' + htmlPath);
    if (this.controllerReady) {
      try {
        this.webController.loadUrl(url);
        console.info('loadUrl: ' + url);
      } catch (e) {
        console.info('loadUrl failed: ' + String(e));
        this.showError('加载页面失败：' + String(e));
      }
    } else {
      this.pendingUrl = url;
    }
  }

  private showError(message: string): void {
    const html = '<!DOCTYPE html><html><head><meta charset="utf-8">' +
      '<meta name="viewport" content="width=device-width,initial-scale=1">' +
      '<style>body{font-family:sans-serif;padding:24px;color:rgb(180,40,40);font-size:20px;' +
      'background:rgb(255,255,255);line-height:1.6}</style></head><body>' +
      '<h3>解析失败</h3><p>' + this.escapeHtml(message) + '</p></body></html>';
    try {
      this.webController.loadData(html, 'text/html', 'utf-8');
    } catch (_e) {
      console.info('showError loadData failed: ' + String(_e));
    }
  }

  private loadWelcome(): void {
    const html = '<!DOCTYPE html><html><head><meta charset="utf-8">' +
      '<meta name="viewport" content="width=device-width,initial-scale=1">' +
      '<style>body{font-family:sans-serif;padding:24px;color:rgb(51,51,51);font-size:16px;' +
      'background:rgb(255,255,255);line-height:1.7}' +
      'h2{color:rgb(32,90,180);margin:0 0 12px 0}' +
      'li{margin:6px 0}small{color:rgb(136,136,136)}</style></head><body>' +
      '<h2>MhtApp</h2>' +
      '<p>点击上方按钮打开 MHT / MHTML 文件。</p>' +
      '<ul>' +
      '<li><b>打开文件</b>：从存储中选择任意 .mht / .mhtml</li>' +
      '<li><b>内置样例</b>：harmonyos6.mhtml（京东商品页快照，含内联 CSS 与图片）</li>' +
      '</ul>' +
      '<p><small>MIME multipart 解析 · quoted-printable/base64 解码 · cid 与绝对地址重写 · 本地资源离线渲染</small></p>' +
      '</body></html>';
    try {
      this.webController.loadData(html, 'text/html', 'utf-8');
    } catch (e) {
      console.info('loadWelcome failed: ' + String(e));
    }
  }

  private escapeHtml(text: string): string {
    let out = text.split('&').join('&amp;');
    out = out.split('<').join('&lt;');
    out = out.split('>').join('&gt;');
    return out;
  }

  // ============================================================
  // UI 布局（参考 DocxApp 的 Index.ets）
  // ============================================================
  build() {
    Column() {
      // 按钮行
      Row({space: 4}) {
        Button('打开MHT文件')
          .fontSize(17)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .onClick(() => this.chooseDocument())

        Button('商品MHT')
          .fontSize(17)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_MHT1))

        Button('技术MHT')
          .fontSize(17)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_MHT2))
      }
      .width('100%')
      .padding({ left: 4, right: 4, top: 4, bottom: 4 })

      // 信息栏
      Row() {
        Text(this.filePath === '' ? '尚未加载文件' : this.filePath)
          .fontSize(15)
          .fontColor('#555555')
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        if (this.isLoading) {
          LoadingProgress()
            .width(16)
            .height(16)
            .color('#2060B4')
        }
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 2, bottom: 2 })

      if (this.statusText !== '') {
        Text(this.statusText)
          .width('100%')
          .fontSize(15)
          .fontColor('#888888')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ left: 12, right: 12, bottom: 2 })
      }

      // Web 渲染区
      Web({ src: '', controller: this.webController })
        .width('100%')
        .layoutWeight(1)
        .margin({ bottom: 10 })
        .javaScriptAccess(false)
        .domStorageAccess(false)
        .fileAccess(true)
        .imageAccess(true)
        .onlineImageAccess(true)
        .zoomAccess(true)
        .metaViewport(true)
        .textAutosizing(false)
        .cacheMode(CacheMode.None)
        .onControllerAttached(() => {
          // 延迟加载，确保首帧就绪后 loadData/loadUrl 不会被丢弃
          setTimeout(() => {
            this.controllerReady = true;
            if (this.pendingUrl !== '') {
              const url = this.pendingUrl;
              this.pendingUrl = '';
              try {
                this.webController.loadUrl(url);
              } catch (e) {
                console.info('pending loadUrl failed: ' + String(e));
              }
            } else {
              this.loadWelcome();
            }
          }, 200);
        })
    }
    .width('100%')
    .height('100%')
  }
}
