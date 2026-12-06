import { router } from '@kit.ArkUI';

@Entry
@Component
struct Index {
  router = this.getUIContext().getRouter()

  build() {
    Column() {
      Row() {
        Button('PDF阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/PdfReaderPage' })
          })
        Button('PDF管理器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/PdfManagerPage' })
          })
      }.padding({top: 3, bottom: 3})

      Row() {
        Button('EPUB阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/EpubReaderPage' })
          })
      }.padding({top: 3, bottom: 3})

      Row() {
        Button('MOBI阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/MobiReaderPage' })
          })
      }.padding({top: 3, bottom: 3})

      Row() {
        Button('AZW3阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/Azw3ReaderPage' })
          })
      }.padding({top: 3, bottom: 3})

      Row() {
        Button('DJVU阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/DjvuReaderPage' })
          })
      }.padding({top: 3, bottom: 3})

      Row() {
        Button('MD阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/MdReaderPage' })
          })
      }.padding({top: 3, bottom: 3})

      Row() {
        Button('FB2阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/Fb2ReaderPage' })
          })
        Button('UMD阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/UmdReaderPage' })
          })
      }.padding({top: 3, bottom: 3})

      Row() {
        Button('DOCX阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/DocxReaderPage' })
          })
        Button('XLSX阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/XlsxReaderPage' })
          })
      }.padding({top: 3, bottom: 3})

      Row() {
        Button('PPTX阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/PptxReaderPage' })
          })
        Button('VSDX阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/VsdxReaderPage' })
          })
      }.padding({top: 3, bottom: 3})

      Row() {
        Button('RTF阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/RtfReaderPage' })
          })
        Button('ODT阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/OdtReaderPage' })
          })
      }.padding({top: 3, bottom: 3})

      Row() {
        Button('CHM阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/ChmReaderPage' })
          })
        Button('MHT阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/MhtReaderPage' })
          })
      }.padding({top: 3, bottom: 3})

      Row() {
        Button('CAJ阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/CajReaderPage' })
          })
      }.padding({top: 3, bottom: 3})

      Row() {
        Button('OFD阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/OfdReaderPage' })
          })
      }.padding({top: 3, bottom: 3})

      Row() {
        Button('CBZ/CBR/CB7/CBT阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/CbzReaderPage' })
          })
      }.padding({top: 3, bottom: 3})

      Row() {
        Button('XML阅读器（发票/火车票/飞机票）').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/XmlReaderPage' })
          })
      }.padding({top: 3, bottom: 3})

      Row() {
        Button('XPS/OXPS阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/XpsReaderPage' })
          })
      }.padding({top: 3, bottom: 3})

      Row() {
        Button('CEB/CEBX阅读器').fontSize(16).layoutWeight(1)
          .onClick(() => {
            this.router.pushUrl({ url: 'pages/CebReaderPage' })
          })
      }.padding({top: 3, bottom: 3})

    }
    .width('100%').height('100%')
  }
}