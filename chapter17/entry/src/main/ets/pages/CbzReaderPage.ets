import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { ComicArchive } from '../comic/ComicArchive';
import { ImageFactory } from '../comic/ImageFactory';
import { ComicFileUtil } from '../comic/ComicFileUtil';

/** 内置样例（resources/resfile 下） */
const SAMPLES: string[] = ['yiminshi.cbz', 'yiminshi.cbr', 'yiminshi.cb7', 'yiminshi.cbt'];

/**
 * 漫画阅读首页：
 * 顶部按钮区（打开文件 + 四个内置样例），中部页面渲染区，底部翻页条。
 */
@Entry
@Component
struct CbzReaderPage {
  @State info: string = '';
  @State status: string = '点击上方按钮打开样例，或从本地选择 .cbz/.cbr/.cb7/.cbt 文件';
  @State errorText: string = '';
  @State pageIndex: number = 0;
  @State pageCount: number = 0;
  @State loading: boolean = false;
  @State pageImage: image.PixelMap | undefined = undefined;

  private ctx: common.UIAbilityContext | null = null;
  private archive: ComicArchive | null = null;
  private lastPixelMap: image.PixelMap | null = null;

  aboutToAppear(): void {
    try {
      this.ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (this.ctx !== null) {
        console.info('CbzApp resourceDir = ' + this.ctx.resourceDir);
      }
    } catch (e) {
      console.info('aboutToAppear failed: ' + JSON.stringify(e));
    }
  }

  aboutToDisappear(): void {
    if (this.lastPixelMap !== null) {
      this.lastPixelMap.release();
      this.lastPixelMap = null;
    }
  }

  // ============================================================
  // 打开文件
  // ============================================================
  private chooseFile(): void {
    if (this.ctx === null) {
      return;
    }
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['.cbz', '.cbr', '.cb7', '.cbt'];
    const viewPicker = new picker.DocumentViewPicker(this.ctx);
    viewPicker.select(options).then((uris: Array<string>) => {
      if (uris.length === 0) {
        return;
      }
      this.openPath(uris[0], ComicFileUtil.fileName(uris[0]));
    }).catch((err: Error) => {
      this.errorText = '选择文件失败：' + err.message;
    });
  }

  private openSample(index: number): void {
    if (this.ctx === null) {
      this.errorText = '上下文未初始化';
      return;
    }
    const name = SAMPLES[index];
    this.openPath(this.ctx.resourceDir + '/' + name, name);
  }

  private openPath(path: string, label: string): void {
    this.loading = true;
    this.errorText = '';
    this.status = '正在解析 ' + label + ' ...';
    this.pageImage = undefined;
    this.pageCount = 0;
    this.pageIndex = 0;
    // 让 loading 状态先渲染出来
    setTimeout(() => {
      this.doOpen(path, label);
    }, 30);
  }

  private async doOpen(path: string, label: string): Promise<void> {
    const begin = Date.now();
    try {
      const data = ComicFileUtil.readAll(path);
      const ext = ComicFileUtil.extension(label.length > 0 ? label : path);
      const book = ComicArchive.open(data, ext);
      this.archive = book;
      this.pageCount = book.getPageCount();
      this.info = label + '  ·  ' + book.format + '  ·  ' + this.pageCount + ' 页  ·  '
        + Math.round(data.length / 1024) + ' KB';
      await this.renderPage(0, begin);
    } catch (e) {
      const err = e as Error;
      this.archive = null;
      this.errorText = '打开失败：' + err.message;
      this.status = '';
      this.loading = false;
    }
  }

  // ============================================================
  // 渲染单页
  // ============================================================
  private async renderPage(index: number, openBegin: number): Promise<void> {
    const book = this.archive;
    if (book === null) {
      return;
    }
    if (index < 0 || index >= book.getPageCount()) {
      return;
    }
    this.loading = true;
    const begin = Date.now();
    try {
      const bytes = book.readPage(index);
      const pixelMap = await ImageFactory.decode(bytes);
      const old = this.lastPixelMap;
      this.lastPixelMap = pixelMap;
      this.pageImage = pixelMap;
      this.pageIndex = index;
      this.errorText = '';
      const cost = Date.now() - begin;
      const total = openBegin > 0 ? Date.now() - openBegin : cost;
      this.status = book.getPageName(index) + '  ·  ' + Math.round(bytes.length / 1024)
        + ' KB  ·  解码 ' + cost + ' ms' + (openBegin > 0 ? '  ·  总计 ' + total + ' ms' : '');
      if (old !== null) {
        old.release();
      }
    } catch (e) {
      const err = e as Error;
      this.errorText = '第 ' + (index + 1) + ' 页解析失败：' + err.message;
    } finally {
      this.loading = false;
    }
  }

  private prevPage(): void {
    if (this.loading || this.pageIndex <= 0) {
      return;
    }
    this.renderPage(this.pageIndex - 1, 0);
  }

  private nextPage(): void {
    if (this.loading || this.pageIndex >= this.pageCount - 1) {
      return;
    }
    this.renderPage(this.pageIndex + 1, 0);
  }

  // ============================================================
  // UI
  // ============================================================
  build() {
    Column() {
      // 顶部按钮行
      Row({space: 2}) {
        Button('打开文件')
          .fontSize(16)
          .type(ButtonType.Normal)
          .borderRadius(8)
          .enabled(!this.loading)
          .onClick(() => this.chooseFile())

        Button('CBZ')
          .fontSize(16)
          .type(ButtonType.Normal)
          .borderRadius(8)
          .enabled(!this.loading)
          .layoutWeight(1)
          .onClick(() => this.openSample(0))

        Button('CBR')
          .fontSize(16)
          .type(ButtonType.Normal)
          .borderRadius(8)
          .enabled(!this.loading)
          .layoutWeight(1)
          .onClick(() => this.openSample(1))

        Button('CB7')
          .fontSize(16)
          .type(ButtonType.Normal)
          .borderRadius(8)
          .enabled(!this.loading)
          .layoutWeight(1)
          .onClick(() => this.openSample(2))

        Button('CBT')
          .fontSize(16)
          .type(ButtonType.Normal)
          .borderRadius(8)
          .enabled(!this.loading)
          .layoutWeight(1)
          .onClick(() => this.openSample(3))
      }
      .width('100%')
      .padding({ left: 2, right: 2, top: 4, bottom: 4 })

      // 文件信息
      Text(this.info.length > 0 ? this.info : 'CbzApp ·  Comic Reader')
        .width('100%')
        .fontSize(14)
        .fontColor('#666666')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding({ left: 12, right: 12, top: 2, bottom: 2 })

      // 页面渲染区
      Stack({ alignContent: Alignment.Center }) {
        Column() {
          if (this.pageImage !== undefined) {
            Image(this.pageImage)
              .objectFit(ImageFit.Contain)
              .width('100%')
              .height('100%')
          } else if (this.loading) {
            LoadingProgress()
              .width(56)
              .height(56)
              .color('#118CD9')
          } else {
            Text('尚未打开漫画文件')
              .fontSize(18)
              .fontColor('#999999')
          }

          if (this.errorText.length > 0) {
            Text(this.errorText)
              .fontSize(14)
              .fontColor('#D32F2F')
              .padding(8)
              .textAlign(TextAlign.Center)
          }
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)

        if (this.loading && this.pageImage !== undefined) {
          LoadingProgress()
            .width(40)
            .height(40)
            .color('#118CD9')
        }
      }
      .width('100%')
      .layoutWeight(1)
      .backgroundColor('#EFEFEF')
      .borderRadius(10)
      .margin({ left: 8, right: 8, top: 4 })
      .gesture(
        SwipeGesture({ direction: SwipeDirection.Horizontal })
          .onAction((event: GestureEvent) => {
            if (event.angle > 90 && event.angle < 270) {
              this.nextPage();
            } else {
              this.prevPage();
            }
          })
      )

      // 状态行
      Text(this.status)
        .width('100%')
        .fontSize(13)
        .fontColor('#888888')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding({ left: 6, right: 6, top: 4, bottom: 4 })

      // 底部翻页条
      Row() {
        Button('上一页')
          .fontSize(16)
          .type(ButtonType.Normal)
          .borderRadius(8)
          .enabled(!this.loading && this.pageIndex > 0)
          .layoutWeight(1)
          .margin({ left: 8, right: 6, bottom: 10 })
          .onClick(() => this.prevPage())

        Text(this.pageCount > 0 ? (this.pageIndex + 1) + ' / ' + this.pageCount : '- / -')
          .fontSize(16)
          .fontColor('#333333')
          .width(96)
          .textAlign(TextAlign.Center)
          .margin({ bottom: 10 })

        Button('下一页')
          .fontSize(16)
          .type(ButtonType.Normal)
          .borderRadius(8)
          .enabled(!this.loading && this.pageIndex < this.pageCount - 1)
          .layoutWeight(1)
          .margin({ left: 6, right: 8, bottom: 10 })
          .onClick(() => this.nextPage())
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F7F7F7')
  }
}
