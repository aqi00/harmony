import { BusinessError } from '@kit.BasicServicesKit';
import { picker } from '@kit.CoreFileKit';
import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';
import { FileUtil } from '../xml/FileUtil';
import { XmlParseResult, XmlParser } from '../xml/XmlParser';
import { XmlRenderer } from '../xml/XmlRenderer';
import { InvoiceRenderer } from '../xml/InvoiceRenderer';
import { TicketRenderer } from '../xml/TicketRenderer';

/** 内置样例：电子发票 XML（位于工程 resfile 目录） */
const SAMPLE_XML1 = 'fapiao.xml';
const SAMPLE_XML2 = 'huochepiao.xml';
const SAMPLE_XML3 = 'feijipiao.xml';

/**
 * ArkUI 主页面 —— 对应 koodo-reader 的阅读器页：选文件 → 解析成 DOM → 渲染 HTML → 交给 Web 显示。
 * 布局沿用同目录 DocxApp / OfdApp 的首页结构：顶部按钮行 + 文件信息行 + 状态行 + Web 预览区。
 */
@Entry
@Component
struct XmlReaderPage {
  // ---------- UI 状态 ----------
  @State filePath: string = '';
  @State statusText: string = '选择 XML 文件，或打开内置样例';
  @State isLoading: boolean = false;
  @State isSourceView: boolean = false;
  /** 语义视图类型：''=无，invoice=发票，train=火车票，flight=飞机票 */
  @State semanticKind: string = '';
  /** true = 语义视图（发票/车票/机票），false = 通用树形视图 */
  @State showSemantic: boolean = true;

  // ---------- Web 控制器 ----------
  private webController: webview.WebviewController = new webview.WebviewController();

  // ---------- 上下文与目录 ----------
  private ctx: common.UIAbilityContext | null = null;
  /** 样例 XML 所在目录（resfile 只读，可直接 fileIo 读取） */
  private sampleDir: string = '';
  /** 渲染产物（HTML）输出目录 */
  private rootDir: string = '';

  private controllerReady: boolean = false;
  private pendingUrl: string = '';

  // ---------- 当前文档 ----------
  private parsed: XmlParseResult | null = null;
  private displayName: string = '';
  private elapsedMs: number = 0;
  private viewSeq: number = 0;
  /** 上一次生成的预览 HTML，用于切换文档后清理，避免大文件产物在沙箱中堆积 */
  private lastHtmlPath: string = '';

  aboutToAppear(): void {
    try {
      this.ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (this.ctx !== null) {
        this.sampleDir = this.ctx.resourceDir;
        this.rootDir = this.ctx.filesDir + '/xml';
        FileUtil.ensureDir(this.rootDir);
        console.info('XmlApp sampleDir = ' + this.sampleDir);
      }
    } catch (e) {
      console.error('XmlApp aboutToAppear failed: ' + String(e));
    }
  }

  // ============================================================
  // 文件选择（对应 Android ActivityResultLauncher）
  // ============================================================
  private chooseDocument(): void {
    const context = this.ctx;
    if (context === null) {
      return;
    }
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['.xml'];
    const documentPicker = new picker.DocumentViewPicker(context);
    documentPicker.select(options).then((uris: Array<string>) => {
      if (uris.length > 0) {
        this.openXml(uris[0], FileUtil.baseName(uris[0]));
      }
    }).catch((err: BusinessError) => {
      this.statusText = '选择文件失败：' + err.message;
    });
  }

  private openSample(sample_name: string): void {
    this.openXml(this.sampleDir + '/' + sample_name, sample_name);
  }

  // ============================================================
  // 核心解析入口
  // ============================================================
  private openXml(pathOrUri: string, name: string): void {
    if (this.isLoading || pathOrUri === '') {
      return;
    }
    this.displayName = name;
    this.filePath = name;
    this.statusText = '正在解析 XML…';
    this.isLoading = true;

    setTimeout(async () => {
      const startAt = Date.now();
      try {
        const result: XmlParseResult = XmlParser.parseFile(pathOrUri);
        this.parsed = result;
        this.elapsedMs = Date.now() - startAt;
        // 结构性识别：火车票/机票/普通发票各有专用版式，其余仍用通用树形视图
        const ticketKind = TicketRenderer.kindOf(result.root);
        this.semanticKind = ticketKind !== '' ? ticketKind
          : (InvoiceRenderer.isInvoice(result.root) ? 'invoice' : '');
        this.showSemantic = this.semanticKind !== '';
        this.statusText = result.root.name + ' · ' + result.elementCount + ' 元素 · ' +
          result.attributeCount + ' 属性 · 深度 ' + result.maxDepth + ' · ' +
          result.encoding.toUpperCase() + ' · ' + this.elapsedMs + 'ms';
        console.info('XmlApp parsed ' + name + ': root=' + result.root.name +
          ', elements=' + result.elementCount + ', attrs=' + result.attributeCount +
          ', depth=' + result.maxDepth + ', encoding=' + result.encoding +
          ', bytes=' + result.byteSize + ', kind=' + this.semanticKind +
          ', cost=' + this.elapsedMs + 'ms');
        this.renderCurrent();
      } catch (e) {
        console.error('XmlApp parse failed: ' + String(e));
        this.parsed = null;
        this.statusText = 'XML 打开失败：' + String(e);
        this.showError(this.statusText);
      } finally {
        this.isLoading = false;
      }
    }, 30);
  }

  // /** 树形视图 / 源码视图切换（无需重新解析，直接用缓存结果重渲染）。 */
  // private toggleView(): void {
  //   this.isSourceView = !this.isSourceView;
  //   if (this.parsed !== null) {
  //     this.renderCurrent();
  //   }
  // }

  private renderCurrent(): void {
    const result = this.parsed;
    if (result === null) {
      this.loadWelcome();
      return;
    }
    const useSemantic = this.semanticKind !== '' && this.showSemantic;
    let html: string;
    if (!useSemantic) {
      html = XmlRenderer.render(result, this.displayName, this.elapsedMs, this.isSourceView);
    } else if (this.semanticKind === TicketRenderer.KIND_TRAIN ||
      this.semanticKind === TicketRenderer.KIND_FLIGHT) {
      html = TicketRenderer.render(result, this.displayName, this.elapsedMs);
    } else {
      html = InvoiceRenderer.render(result, this.displayName, this.elapsedMs);
    }
    this.viewSeq++;
    this.writeAndLoad(html, (useSemantic ? this.semanticKind + '_' : 'view_') + this.viewSeq);
  }

  /** 语义视图（发票/火车票/机票）与树形视图切换。 */
  private toggleSemanticView(): void {
    this.showSemantic = !this.showSemantic;
    if (this.parsed !== null) {
      this.renderCurrent();
    }
  }

  /** 切换按钮上显示的视图名称。 */
  private semanticLabel(): string {
    if (this.semanticKind === TicketRenderer.KIND_TRAIN) {
      return '火车票';
    }
    if (this.semanticKind === TicketRenderer.KIND_FLIGHT) {
      return '机票';
    }
    return '发票';
  }

  private writeAndLoad(html: string, prefix: string): void {
    try {
      const path = this.rootDir + '/' + prefix + '_' + Date.now() + '.html';
      FileUtil.writeText(path, html);
      this.loadPage(path);
      // 新页面已交给 Web 加载，旧的预览文件可以删除（贸易样例这类大文件尤其占空间）
      if (this.lastHtmlPath !== '' && this.lastHtmlPath !== path) {
        FileUtil.deleteFile(this.lastHtmlPath);
      }
      this.lastHtmlPath = path;
      console.info('XmlApp preview written: ' + path + ', htmlLen=' + html.length);
    } catch (e) {
      console.error('XmlApp write html failed: ' + String(e));
    }
  }

  /**
   * 用 file:// 加载 HTML。
   * 注意：不用 Web.loadData —— ArkWeb 会把内容拼成 data: URL，遇到 CSS 颜色里的 # 会截断；
   * 写沙箱文件再 loadUrl 更稳（VDOM 首次挂载时控制器可能还没就绪，先缓存 URL 再补加载）。
   */
  private loadPage(htmlPath: string): void {
    const url = encodeURI('file://' + htmlPath);
    if (!this.controllerReady) {
      this.pendingUrl = url;
      return;
    }
    try {
      this.webController.loadUrl(url);
    } catch (e) {
      this.statusText = '加载预览失败：' + String(e);
    }
  }

  private showError(message: string): void {
    this.writeAndLoad(XmlApp.errorHtml(message), 'error');
  }

  private loadWelcome(): void {
    this.writeAndLoad(XmlApp.welcomeHtml(), 'welcome');
  }

  // ============================================================
  // UI 布局
  // ============================================================
  build() {
    Column() {
      // 按钮行
      Row({ space:6 }) {
        Button('打开XML文件')
          .fontSize(15)
          .height(36)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .onClick(() => this.chooseDocument())

        Button('发票')
          .fontSize(15)
          .height(36)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .onClick(() => this.openSample(SAMPLE_XML1))

        Button('火车票')
          .fontSize(15)
          .height(36)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_XML2))

        Button('飞机票')
          .fontSize(15)
          .height(36)
          .type(ButtonType.Normal)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.openSample(SAMPLE_XML3))
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 8, bottom: 2 })

      // 文件信息行
      Row() {
        Text(this.filePath === '' ? '尚未加载文件' : this.filePath)
          .fontSize(15)
          .fontColor('#555555')
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        if (this.semanticKind !== '' && this.parsed !== null && !this.isLoading) {
          Button(this.showSemantic ? '树形视图' : this.semanticLabel() + '视图')
            .fontSize(12)
            .height(28)
            .padding({ left: 10, right: 10 })
            .type(ButtonType.Normal)
            .backgroundColor('#eef2ff')
            .fontColor('#1a56db')
            .onClick(() => this.toggleSemanticView())
        }

        if (this.isLoading) {
          LoadingProgress()
            .width(18)
            .height(18)
            .color('#1a56db')
        }
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 3, bottom: 2 })

      // 解析结果状态行
      Text(this.statusText)
        .width('100%')
        .fontSize(14)
        .fontColor('#777777')
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding({ left: 12, right: 12, bottom: 3 })

      // Web 渲染区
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
              try {
                this.webController.loadUrl(url);
              } catch (e) {
                console.error('XmlApp pending loadUrl failed: ' + String(e));
              }
            } else if (this.parsed === null) {
              this.loadWelcome();
            }
          }, 200);
        })
    }
    .width('100%')
    .height('100%')
  }
}

/** 页面静态文案工具类。 */
class XmlApp {
  static welcomeHtml(): string {
    return '<!DOCTYPE html><html><head><meta charset="utf-8">' +
      '<meta name="viewport" content="width=device-width,initial-scale=1">' +
      '<style>body{font-family:-apple-system,"HarmonyOS Sans",sans-serif;padding:26px;' +
      'color:#333;background:#fff;line-height:1.75}h2{color:#1a56db;margin-bottom:8px}' +
      'li{margin:8px 0}small{color:#777}code{background:#eef2ff;color:#4f46e5;' +
      'padding:1px 5px;border-radius:4px}</style></head><body>' +
      '<h2>XML 阅读器</h2><p>原生解析 XML 文档：发票、火车票、机票按票面版式显示，其它按树形结构显示。</p><ul>' +
      '<li><b>打开XML文件</b>：选择存储中的 .xml 文档</li>' +
      '<li><b>发票</b>：增值税电子发票（fapiao.xml）</li>' +
      '<li><b>火车票</b>：铁路电子客票（huochepiao.xml）</li>' +
      '<li><b>飞机票</b>：航空运输客票电子行程单（feijipiao.xml）</li></ul>' +
      '<p><small>票种识别依据根节点 <code>EInvoice</code> 下的行程节点：' +
      '<code>RailwayE-Ticket</code> 按火车票渲染，' +
      '<code>ItineraryReceiptOfE-TicketForAirTransportation</code> 按机票渲染，' +
      '其余 <code>EInvoiceData</code> 文档按发票渲染；' +
      '识别成功后可用右上角按钮切回树形视图。</small></p></body></html>';
  }

  static errorHtml(message: string): string {
    const escaped = message.split('&').join('&amp;').split('<').join('&lt;').split('>').join('&gt;');
    return '<!DOCTYPE html><html><head><meta charset="utf-8">' +
      '<meta name="viewport" content="width=device-width,initial-scale=1">' +
      '<style>body{font-family:-apple-system,"HarmonyOS Sans",sans-serif;padding:24px;' +
      'color:#a33;background:#fff;line-height:1.6}h2{color:#333}</style></head><body>' +
      '<h2>无法显示文档</h2><p>' + escaped + '</p></body></html>';
  }
}
