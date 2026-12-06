import { BusinessError } from '@ohos.base';
import { fileIo, picker } from '@kit.CoreFileKit';
import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';
import { FileUtil } from '../vsdx/FileUtil';
import { ZipUtils } from '../vsdx/ZipUtils';
import { PageDef, VisioDoc, VisioModel } from '../vsdx/VisioModel';
import { VsdxRenderer } from '../vsdx/VsdxRenderer';

/** 内置样例文件（位于 resources/resfile）。 */
const SAMPLE_VSDX1 = 'xiaoxi.vsdx';
const SAMPLE_VSDX2 = 'flow.vsdx';
const SAMPLE_VSDX3 = 'advance.vsdx';

/**
 * VSDX 阅读器主页面。
 * 布局参考同目录 DocxApp 的 Index.ets：顶部按钮栏 + Web 渲染区。
 */
@Entry
@Component
struct VsdxReaderPage {
  @State fileName: string = '未打开文件';
  @State pageName: string = '';
  @State pageIndex: number = 0;
  @State pageCount: number = 0;
  @State zoom: number = 1.0;
  @State isLoading: boolean = false;
  @State statusText: string = '点击“打开文件”或“样例”加载 VSDX';

  private webController: webview.WebviewController = new webview.WebviewController();
  private ctx: common.UIAbilityContext | null = null;
  private docDir: string = '';
  private outDir: string = '';
  private doc: VisioDoc | null = null;
  private renderer: VsdxRenderer | null = null;
  private svgCache: Map<number, string> = new Map<number, string>();
  private seq: number = 0;
  private controllerReady: boolean = false;
  private pendingUrl: string = '';

  aboutToAppear(): void {
    try {
      this.ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (this.ctx) {
        this.docDir = this.ctx.filesDir + '/vsdx';
        this.outDir = this.ctx.cacheDir + '/vsdx_preview';
        FileUtil.ensureDir(this.docDir);
        FileUtil.ensureDir(this.outDir);
      }
    } catch (e) {
      console.info('Index.aboutToAppear failed', String(e));
    }
    this.showWelcome();
  }

  // ============================================================
  // 文件选择
  // ============================================================
  private chooseDocument(): void {
    if (!this.ctx) {
      return;
    }
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['.vsdx'];
    const pv = new picker.DocumentViewPicker(this.ctx);
    pv.select(options).then((uris: Array<string>) => {
      if (uris.length === 0) {
        return;
      }
      this.openDocument(uris[0], FileUtil.baseName(uris[0]));
    }).catch((err: BusinessError) => {
      this.setStatus('文件选择失败：' + JSON.stringify(err));
    });
  }

  private openSample(sample_name: string): void {
    if (this.ctx === null) {
      return;
    }
    const samplePath = this.ctx.resourceDir + '/' + sample_name;
    if (!FileUtil.exists(samplePath)) {
      this.setStatus('样例文件不存在：' + samplePath);
      return;
    }
    this.openDocument(samplePath, sample_name);
  }

  // ============================================================
  // 解析入口
  // ============================================================
  private openDocument(pathOrUri: string, displayName: string): void {
    if (pathOrUri === '') {
      return;
    }
    this.fileName = displayName;
    this.isLoading = true;
    this.setStatus('正在解析 ' + displayName + ' ...');
    setTimeout(() => {
      try {
        const stamp = new Date().getTime();
        const vsdxPath = this.docDir + '/doc_' + stamp + '.vsdx';
        // picker 返回 file://docs/... 形式的 URI，fileIo.openSync 可直接识别；
        // 样例则是普通沙箱路径，同样由 openSync 处理。
        const bytes = FileUtil.readBytesByUri(pathOrUri);
        const f = fileIo.openSync(vsdxPath,
          fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
        fileIo.writeSync(f.fd, bytes.buffer as ArrayBuffer);
        fileIo.closeSync(f);
        const extractDir = this.docDir + '/x_' + stamp;
        FileUtil.ensureDir(extractDir);
        ZipUtils.unzipToDir(vsdxPath, extractDir).then(() => {
          try {
            const doc = VisioModel.load(extractDir);
            this.doc = doc;
            this.renderer = new VsdxRenderer(doc);
            this.svgCache.clear();
            this.pageCount = doc.pages.length;
            this.pageIndex = 0;
            this.zoom = 1.0;
            this.renderCurrentPage();
          } catch (e) {
            this.showError('解析 VSDX 失败：' + String(e));
          } finally {
            this.isLoading = false;
          }
        }).catch((err: BusinessError) => {
          this.isLoading = false;
          this.showError('解压 VSDX 失败：' + JSON.stringify(err));
        });
      } catch (e) {
        this.isLoading = false;
        this.showError('读取文件失败：' + String(e));
      }
    }, 50);
  }

  // ============================================================
  // 页面渲染
  // ============================================================
  private renderCurrentPage(): void {
    if (this.renderer === null || this.doc === null) {
      return;
    }
    const page = this.doc.pages[this.pageIndex];
    this.pageName = page.name;
    let svg = this.svgCache.get(this.pageIndex);
    if (svg === undefined) {
      try {
        svg = this.renderer.renderPage(this.pageIndex);
      } catch (e) {
        this.showError('渲染页面失败：' + String(e));
        return;
      }
      this.svgCache.set(this.pageIndex, svg);
    }
    this.writeAndLoad(this.buildPageHtml(svg, page));
    this.setStatus(this.fileName + '  ·  第 ' + (this.pageIndex + 1) + '/' + this.pageCount +
      ' 页  ·  ' + Math.round(this.zoom * 100) + '%');
  }

  private buildPageHtml(svg: string, page: PageDef): string {
    const widthPx = Math.max(200, Math.round(page.width * 96 * this.zoom));
    const heightPx = Math.max(200, Math.round(page.height * 96 * this.zoom));
    return '<!DOCTYPE html><html><head><meta charset="utf-8">' +
      '<meta name="viewport" content="width=device-width,initial-scale=1">' +
      '<style>html,body{margin:0;padding:0;background:#e9e9ec;}' +
      '.wrap{padding:8px;display:flex;justify-content:center;}' +
      '.page{width:' + widthPx + 'px;height:' + heightPx + 'px;background:#fff;' +
      'box-shadow:0 2px 10px rgba(0,0,0,0.25);overflow:hidden;}' +
      'svg{display:block;width:100%;height:100%;}</style></head><body>' +
      '<div class="wrap"><div class="page">' + svg + '</div></div>' +
      '</body></html>';
  }

  private showWelcome(): void {
    const html = '<!DOCTYPE html><html><head><meta charset="utf-8">' +
      '<meta name="viewport" content="width=device-width,initial-scale=1">' +
      '<style>body{margin:0;padding:28px 22px;font-family:sans-serif;background:#fff;color:#666}' +
      'h2{color:#2b6cb0;margin:0 0 12px}li{margin:8px 0;line-height:1.5}' +
      '.tip{margin-top:22px;font-size:16px;color:#999}</style></head><body>' +
      '<h2>VSDX 流程图阅读器</h2>' +
      '<ul>' +
      '<li><b>打开文件</b>：选择任意 .vsdx（Visio 2013 及以上）</li>' +
      '<li><b>样例</b>：打开内置样例 flow.vsdx</li>' +
      '<li><b>上一页 / 下一页</b>：切换多页文档</li>' +
      '<li><b>＋ / －</b>：缩放页面</li>' +
      '</ul>' +
      '<p class="tip">纯 ArkTS 解析：ZIP 解包 + VSDX XML + 母版继承 + 几何公式求值，' +
      '渲染为 SVG 并由 ArkWeb 展示。</p>' +
      '</body></html>';
    this.writeAndLoad(html);
  }

  private showError(msg: string): void {
    this.setStatus(msg);
    const html = '<!DOCTYPE html><html><head><meta charset="utf-8">' +
      '<style>body{margin:0;padding:24px;font-family:sans-serif;color:#b00020;background:#fff}' +
      'pre{white-space:pre-wrap;color:#333;font-size:16px}</style></head><body>' +
      '<h3>加载失败</h3><pre>' + this.escapeHtml(msg) + '</pre></body></html>';
    this.writeAndLoad(html);
  }

  private escapeHtml(s: string): string {
    return s.replace(new RegExp('&', 'g'), '&amp;')
      .replace(new RegExp('<', 'g'), '&lt;')
      .replace(new RegExp('>', 'g'), '&gt;');
  }

  private writeAndLoad(html: string): void {
    try {
      this.seq++;
      const path = this.outDir + '/preview_' + this.seq + '.html';
      FileUtil.writeText(path, html);
      const url = 'file://' + path;
      if (this.controllerReady) {
        this.webController.loadUrl(url);
      } else {
        this.pendingUrl = url;
      }
    } catch (e) {
      this.setStatus('预览写入失败：' + String(e));
    }
  }

  private setStatus(text: string): void {
    this.statusText = text;
  }

  private changePage(delta: number): void {
    const next = this.pageIndex + delta;
    if (next < 0 || next >= this.pageCount) {
      return;
    }
    this.pageIndex = next;
    this.renderCurrentPage();
  }

  private changeZoom(delta: number): void {
    let z = this.zoom + delta;
    if (z < 0.4) {
      z = 0.4;
    }
    if (z > 4.0) {
      z = 4.0;
    }
    this.zoom = z;
    this.renderCurrentPage();
  }

  // ============================================================
  // UI
  // ============================================================
  build() {
    Column() {
      Row({space:3}) {
        Button('打开VSDX文件')
          .fontSize(16)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .onClick(() => this.chooseDocument())

        Button('上一页')
          .fontSize(16)
          .type(ButtonType.Normal)
          .enabled(this.pageCount > 1 && this.pageIndex > 0 && !this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.changePage(-1))

        Button('下一页')
          .fontSize(16)
          .type(ButtonType.Normal)
          .enabled(this.pageCount > 1 && this.pageIndex < this.pageCount - 1 && !this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.changePage(1))
      }
      .padding({ left: 3, right: 3, top: 4, bottom: 4 })

      Row({space:3}) {
        Button('消息VSDX')
          .fontSize(16)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_VSDX1))

        Button('流程图VSDX')
          .fontSize(16)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .onClick(() => this.openSample(SAMPLE_VSDX2))

        Button('进阶VSDX')
          .fontSize(16)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_VSDX3))

      }
      .padding({ left: 3, right: 3, top: 0, bottom: 4 })

      Row() {
        Text(this.statusText)
          .fontSize(14)
          .fontColor('#555555')
          .layoutWeight(1)
          .maxLines(2)
          .margin({ left: 12, right: 8 })

        Button('－')
          .fontSize(16)
          .type(ButtonType.Normal)
          .width(46)
          .margin({ right: 4 })
          .onClick(() => this.changeZoom(-0.25))

        Button('＋')
          .fontSize(16)
          .type(ButtonType.Normal)
          .width(46)
          .margin({ right: 8 })
          .onClick(() => this.changeZoom(0.25))
      }
      .width('100%')
      .margin({ bottom: 4 })

      Web({ src: '', controller: this.webController })
        .width('100%')
        .layoutWeight(1)
        .margin({ bottom: 10 })
        .javaScriptAccess(false)
        .zoomAccess(true)
        .fileAccess(true)
        .cacheMode(CacheMode.None)
        .onControllerAttached(() => {
          setTimeout(() => {
            this.controllerReady = true;
            if (this.pendingUrl !== '') {
              const url = this.pendingUrl;
              this.pendingUrl = '';
              this.webController.loadUrl(url);
            }
          }, 300);
        })
        .onPageEnd(() => {
          this.controllerReady = true;
          if (this.pendingUrl !== '') {
            const url = this.pendingUrl;
            this.pendingUrl = '';
            this.webController.loadUrl(url);
          }
        })
        .onErrorReceive((event) => {
          console.info('Web onErrorReceive: ' + event.request.getRequestUrl());
        })
    }
    .width('100%')
    .height('100%')
  }
}
