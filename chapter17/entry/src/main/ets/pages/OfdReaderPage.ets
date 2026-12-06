import { BusinessError } from '@kit.BasicServicesKit';
import { picker } from '@kit.CoreFileKit';
import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';
import { FileUtil } from '../ofd/FileUtil';
import { OfdDocument, OfdParser } from '../ofd/OfdParser';
import { OfdRenderer } from '../ofd/OfdRenderer';

const SAMPLE_OFD1 = 'fapiao.ofd';
const SAMPLE_OFD2 = 'xinguan.ofd';

@Entry
@Component
struct OfdReaderPage {
  @State filePath: string = '';
  @State statusText: string = '选择 OFD 文件，或打开内置OFD样例';
  @State isLoading: boolean = false;

  private webController: webview.WebviewController = new webview.WebviewController();
  private ctx: common.UIAbilityContext | null = null;
  private sampleDir: string = '';
  private rootDir: string = '';
  private controllerReady: boolean = false;
  private pendingUrl: string = '';

  aboutToAppear(): void {
    try {
      this.ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (this.ctx !== null) {
        this.sampleDir = this.ctx.resourceDir;
        this.rootDir = this.ctx.filesDir + '/ofd';
        FileUtil.ensureDir(this.rootDir);
      }
    } catch (e) {
      console.error('OfdApp aboutToAppear failed: ' + String(e));
    }
  }

  private chooseDocument(): void {
    const context = this.ctx;
    if (context === null) {
      return;
    }
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['.ofd'];
    const documentPicker = new picker.DocumentViewPicker(context);
    documentPicker.select(options).then((uris: Array<string>) => {
      if (uris.length > 0) {
        this.openOfd(uris[0], FileUtil.baseName(uris[0]));
      }
    }).catch((err: BusinessError) => {
      this.statusText = '选择文件失败：' + err.message;
    });
  }

  private openSample(sample_file: string): void {
    this.openOfd(this.sampleDir + '/' + sample_file, sample_file);
  }

  private openOfd(pathOrUri: string, displayName: string): void {
    if (this.isLoading || pathOrUri === '') {
      return;
    }
    this.filePath = displayName;
    this.statusText = '正在解包并解析 OFD…';
    this.isLoading = true;

    setTimeout(async () => {
      const startAt = Date.now();
      try {
        const outputDir = this.rootDir + '/doc_' + Date.now();
        const document: OfdDocument = await OfdParser.parse(pathOrUri, outputDir);
        const htmlPath = OfdRenderer.render(document);
        const title = document.title === '' ? displayName : document.title;
        this.statusText = title + ' · ' + document.pages.length + ' 页 · ' +
          document.entryCount + ' 个包条目 · ' + (Date.now() - startAt) + 'ms';
        this.loadPage(htmlPath);
      } catch (e) {
        console.error('OfdApp parse failed: ' + String(e));
        this.showError('OFD 打开失败：' + String(e));
      } finally {
        this.isLoading = false;
      }
    }, 30);
  }

  private loadPage(htmlPath: string): void {
    const url = encodeURI('file://' + htmlPath);
    if (!this.controllerReady) {
      this.pendingUrl = url;
      return;
    }
    try {
      this.webController.loadUrl(url);
      console.info('OfdApp loadUrl: ' + url);
    } catch (e) {
      this.showError('加载预览失败：' + String(e));
    }
  }

  private showError(message: string): void {
    this.statusText = message;
    const html = '<!DOCTYPE html><html><head><meta charset="utf-8">' +
      '<meta name="viewport" content="width=device-width,initial-scale=1">' +
      '<style>body{font-family:sans-serif;padding:24px;color:#a33;background:#fff;line-height:1.6}' +
      'h2{color:#333}</style></head><body><h2>无法显示文档</h2><p>' +
      OfdApp.escape(message) + '</p></body></html>';
    try {
      const path = this.rootDir + '/error_' + Date.now() + '.html';
      FileUtil.writeText(path, html);
      this.loadPage(path);
    } catch (e) {
      console.error('OfdApp showError failed: ' + String(e));
    }
  }

  private loadWelcome(): void {
    const html = '<!DOCTYPE html><html><head><meta charset="utf-8">' +
      '<meta name="viewport" content="width=device-width,initial-scale=1">' +
      '<style>body{font-family:sans-serif;padding:26px;color:#333;background:#fff;line-height:1.75}' +
      'h2{color:#8b2020;margin-bottom:8px}li{margin:8px 0}small{color:#777}</style></head><body>' +
      '<h2>OFD 阅读器</h2><p>原生解析版式文档，以清晰矢量页面显示。</p><ul>' +
      '<li><b>打开OFD文件</b>：选择存储中的 .ofd 文档</li>' +
      '<li><b>OFD样例</b>：打开工程内置的OFD文件</li></ul>' +
      '<p><small>支持多页、文字间距、CTM 变换、矢量路径、图片、模板页与签章注释。' +
      '预览支持双指缩放。</small></p></body></html>';
    try {
      const path = this.rootDir + '/welcome.html';
      FileUtil.writeText(path, html);
      this.loadPage(path);
    } catch (e) {
      console.error('OfdApp welcome failed: ' + String(e));
    }
  }

  build() {
    Column() {
      Row({ space: 4 }) {
        Button('打开OFD文件')
          .fontSize(17)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .onClick(() => this.chooseDocument())

        Button('发票OFD')
          .fontSize(17)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_OFD1))

        Button('文档OFD')
          .fontSize(17)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_OFD2))
      }
      .width('100%')
      .padding({ left: 4, right: 4, top: 4, bottom: 4 })

      Row() {
        Text(this.filePath === '' ? '尚未加载文件' : this.filePath)
          .fontSize(15)
          .fontColor('#555555')
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        if (this.isLoading) {
          LoadingProgress()
            .width(18)
            .height(18)
            .color('#8b2020')
        }
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 3, bottom: 2 })

      Text(this.statusText)
        .width('100%')
        .fontSize(13)
        .fontColor('#777777')
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding({ left: 12, right: 12, bottom: 3 })

      Web({ src: '', controller: this.webController })
        .width('100%')
        .layoutWeight(1)
        .margin({ bottom: 8 })
        .javaScriptAccess(false)
        .domStorageAccess(false)
        .fileAccess(true)
        .imageAccess(true)
        .zoomAccess(true)
        .metaViewport(true)
        .textAutosizing(false)
        .cacheMode(CacheMode.None)
        .onControllerAttached(() => {
          setTimeout(() => {
            this.controllerReady = true;
            if (this.pendingUrl !== '') {
              const url = this.pendingUrl;
              this.pendingUrl = '';
              this.webController.loadUrl(url);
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

class OfdApp {
  static escape(value: string): string {
    return value.split('&').join('&amp;').split('<').join('&lt;')
      .split('>').join('&gt;');
  }
}
