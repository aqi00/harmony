import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';
import { OdtParser, ParseResult } from '../odt/OdtParser';
import { OdtMeta } from '../odt/OdtMeta';
import { FileUtil } from '../odt/FileUtil';
import { TxtUtils } from '../odt/TxtUtils';

/** 内置样例 ODT（entry/src/main/resources/resfile/） */
const SAMPLE_ODT: string = 'sonic.odt';
/** 带表格的样例 */
const SAMPLE_TABLE_ODT: string = 'xinguan.odt';
/** 带图片的样例 */
const SAMPLE_IMAGE_ODT: string = 'jiaju.odt';

/**
 * ArkUI 主页面 —— 对应 Android 侧的 MainActivity + activity_main.xml。
 *
 * 布局与同目录 DocxApp 的 Index.ets 保持一致：顶部按钮行 + 下方 Web 渲染区。
 */
@Entry
@Component
struct OdtReaderPage {

  // ---------- UI 状态 ----------
  @State filePath: string = '';
  @State docTitle: string = '';
  @State docInfo: string = '';
  @State isLoading: boolean = false;
  /** 首页（欢迎页）是否已经加载完成；也是 Web 引擎可用的标志 */
  @State pageLoaded: boolean = false;
  /** Web 初始地址：用 src 而不是 loadUrl，引擎没就绪时 loadUrl 会被丢弃 */
  @State welcomeUrl: string = '';
  /** 引擎未就绪时暂存待加载的地址 */
  private pendingUrl: string = '';

  // ---------- Web 控制器 ----------
  private webController: webview.WebviewController = new webview.WebviewController();

  // ---------- 上下文（aboutToAppear 里拿到后设置） ----------
  private ctx: common.UIAbilityContext | null = null;
  /** resfile 目录（只读） */
  private sampleDir: string = '';
  /** 解析产物（HTML + images）输出目录 */
  private outDir: string = '';
  /** 欢迎页路径 */
  private welcomePath: string = '';

  aboutToAppear(): void {
    try {
      this.ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (this.ctx) {
        // resourceDir 已包含 resources/resfile，样例文件可直接读取
        this.sampleDir = this.ctx.resourceDir;
        this.outDir = this.ctx.filesDir + '/odt';
        FileUtil.ensureDir(this.outDir);
        FileUtil.ensureDir(this.outDir + '/images');
        this.welcomePath = this.outDir + '/welcome.html';
        FileUtil.writeText(this.welcomePath, OdtReaderPage.buildWelcomeHtml());
        this.welcomeUrl = 'file://' + this.welcomePath;
        // resfile 只读，先拷贝到沙箱（图片类文档需要可写的同目录）
        const samples: string[] = [SAMPLE_ODT, SAMPLE_TABLE_ODT, SAMPLE_IMAGE_ODT];
        for (const name of samples) {
          try {
            fileIo.copyFileSync(this.sampleDir + '/' + name, this.outDir + '/' + name);
          } catch (e) {
            console.info('copy sample failed', name, String(e));
          }
        }
        console.info('Index.sampleDir =', this.sampleDir, ' outDir =', this.outDir);
      }
    } catch (e) {
      console.info('Index.aboutToAppear failed', String(e));
    }
  }

  // ============================================================
  // 文件选择（替代 Android ActivityResultLauncher）
  // ============================================================
  private chooseDocument(): void {
    if (!this.ctx) {
      return;
    }
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['.odt'];
    const viewPicker = new picker.DocumentViewPicker(this.ctx);
    viewPicker.select(options).then((uris: Array<string>) => {
      if (uris.length === 0) {
        console.info('documentPicker.select 未选择文件');
        return;
      }
      console.info('documentPicker.select ok', uris);
      this.openOdt(uris[0]);
    }).catch((err: BusinessError) => {
      console.info('documentPicker.select failed', JSON.stringify(err));
    });
  }

  // ============================================================
  // 核心解析入口
  // ============================================================
  private openOdt(pathOrUri: string): void {
    if (!pathOrUri) {
      return;
    }
    this.filePath = FileUtil.baseName(pathOrUri);
    this.docTitle = '';
    this.docInfo = '';
    this.isLoading = true;

    setTimeout(async () => {
      try {
        // picker 返回的是 URI（file://docs/… 或 content://…），先读成字节落到可写沙箱；
        // 绝对路径（如 resfile 拷贝出来的样例）可以直接用
        let localPath = pathOrUri;
        if (!pathOrUri.startsWith('/')) {
          localPath = FileUtil.copyUriToLocal(pathOrUri, this.outDir + '/picked.odt');
        }

        const result: ParseResult = await OdtParser.convertToHtml(localPath, this.outDir);
        if (!result.success) {
          this.showMessage('ODT 解析失败', result.error === undefined ? '未知错误' : result.error);
        } else {
          this.docTitle = TxtUtils.isEmpty(result.meta.title) ? this.filePath : result.meta.title;
          this.docInfo = OdtReaderPage.buildInfo(result.meta);
          console.info('ODT html len =', result.html.length);
          // 必须用文件 URL 加载：loadData 会把 HTML 里 CSS 颜色/锚点的 '#' 当 URL 片段截断
          this.loadHtml(result.htmlUrl);
        }
      } catch (e) {
        console.info('openOdt failed', String(e));
        this.showMessage('打开失败', String(e));
      } finally {
        this.isLoading = false;
      }
    }, 50);
  }

  private showMessage(title: string, message: string): void {
    const path = this.outDir + '/message.html';
    const html = '<!DOCTYPE html><html><head><meta charset="utf-8">'
      + '<style>body{font-family:sans-serif;padding:24px;color:#333}'
      + 'h3{color:#c0392b}pre{white-space:pre-wrap;color:#666;font-size:13px}</style></head><body>'
      + '<h3>' + OdtReaderPage.escapeHtml(title) + '</h3>'
      + '<pre>' + OdtReaderPage.escapeHtml(message) + '</pre>'
      + '</body></html>';
    FileUtil.writeText(path, html);
    this.loadHtml('file://' + path);
  }

  /** 加载 HTML：Web 引擎未就绪时先暂存，等首页加载完再执行。 */
  private loadHtml(url: string): void {
    if (!this.pageLoaded) {
      console.info('web not ready, pending url =', url);
      this.pendingUrl = url;
      return;
    }
    try {
      this.webController.loadUrl(url);
      console.info('loadUrl ok', url);
    } catch (e) {
      console.info('loadUrl failed', String(e));
    }
  }

  // ============================================================
  // UI 布局
  // ============================================================
  build() {
    Column() {
      // 按钮行
      Row({space: 0}) {
        Button('选择ODT')
          .fontSize(15)
          .enabled(!this.isLoading)
          .onClick(() => this.chooseDocument())

        Button('英文ODT')
          .fontSize(15)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.openOdt(this.outDir + '/' + SAMPLE_ODT))

        Button('表格ODT')
          .fontSize(15)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.openOdt(this.outDir + '/' + SAMPLE_TABLE_ODT))

        Button('图文ODT')
          .fontSize(15)
          .enabled(!this.isLoading)
          .layoutWeight(1)
          .onClick(() => this.openOdt(this.outDir + '/' + SAMPLE_IMAGE_ODT))
      }
      .padding({ left: 0, right: 0, top: 8, bottom: 4 })

      // 文档信息栏
      if (this.isLoading || this.docTitle !== '') {
        Column() {
          Text(this.isLoading ? '正在解析…' : this.docTitle)
            .width('100%')
            .fontSize(14)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontColor('#333333')
            .margin({ left: 12, right: 12, top: 2 })

          if (this.docInfo !== '') {
            Text(this.docInfo)
              .width('100%')
              .fontSize(14)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .fontColor('#888888')
              .margin({ left: 12, right: 12, top: 2 })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }

      // Web 渲染区
      Stack() {
        // 用 src 指定初始页面：引擎尚未就绪时调用 loadUrl 会被丢弃
        Web({ src: this.welcomeUrl, controller: this.webController })
          .width('100%')
          .height('100%')
          .javaScriptAccess(false)
          .zoomAccess(true)
          .fileAccess(true)
          .cacheMode(CacheMode.None)
          .onPageEnd(() => {
            console.info('web onPageEnd, pending =', this.pendingUrl);
            this.pageLoaded = true;
            if (this.pendingUrl !== '') {
              const url = this.pendingUrl;
              this.pendingUrl = '';
              // 不要在 onPageEnd 回调里同步 loadUrl，否则新页面可能不渲染（黑屏）
              setTimeout(() => this.loadHtml(url), 60);
            }
          })

        // 引擎初始化期间显示原生进度，避免长时间白屏
        if (!this.pageLoaded) {
          Column() {
            LoadingProgress()
              .width(40)
              .height(40)
              .color('#4a90e2')
            Text('Web 引擎初始化中…')
              .fontSize(14)
              .fontColor('#888888')
              .margin({ top: 8 })
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        }
      }
      .width('100%')
      .layoutWeight(1)
      .margin({ bottom: 10 })
    }
    .width('100%')
    .height('100%')
  }

  // ============================================================
  // 工具
  // ============================================================
  private static buildInfo(meta: OdtMeta): string {
    const parts: string[] = [];
    if (!TxtUtils.isEmpty(meta.author)) {
      parts.push('作者: ' + meta.author);
    }
    if (!TxtUtils.isEmpty(meta.date)) {
      parts.push(meta.date.substring(0, Math.min(10, meta.date.length)));
    }
    if (!TxtUtils.isEmpty(meta.language)) {
      parts.push('语言: ' + meta.language);
    }
    if (meta.wordCount > 0) {
      parts.push(meta.wordCount + ' 词');
    }
    return parts.join('  ·  ');
  }

  private static buildWelcomeHtml(): string {
    return '<!DOCTYPE html><html><head><meta charset="utf-8">'
      + '<meta name="viewport" content="width=device-width,initial-scale=1">'
      + '<style>body{font-family:sans-serif;padding:24px;color:#666;background:#fff}'
      + 'h2{color:#333;margin-bottom:8px}li{margin:6px 0}'
      + 'p.tip{margin-top:24px;font-size:12px;color:#999}</style></head><body>'
      + '<h2>OdtApp</h2>'
      + '<p>点击上方按钮打开 .odt 文档。</p>'
      + '<ul>'
      + '<li><b>选择ODT</b> —— 从存储中选择任意 .odt</li>'
      + '<li><b>英文ODT</b> —— sonic.odt（纯文本 + 尾注）</li>'
      + '<li><b>表格ODT</b> —— xinguan.odt（表格）</li>'
      + '<li><b>图文ODT</b> —— jiaju.odt（内嵌图片）</li>'
      + '</ul>'
      + '<p class="tip">ArkTS 原生 ODT 解析（content.xml + styles.xml → HTML）</p>'
      + '</body></html>';
  }

  private static escapeHtml(s: string): string {
    return s
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;');
  }
}
