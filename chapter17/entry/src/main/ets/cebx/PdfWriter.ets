/**
 * 极简 PDF 生成器（纯 TS，无三方依赖）。
 *
 * 默认中文用 Type0 CID 字体 STSong-Light + UniGB-UCS2-H 预定义 CMap（不嵌字库）；
 * 若通过 addEmbeddedFont/字体路由提供了 CEBX 包内子集字面（EFC），则按字路由：
 * TrueType 原字节嵌入（FontFile2）+ Identity-H（CID=GID），/W 按排版模型字宽声明，
 * 保证行内定位与测量一致；缺字回退 STSong-Light。
 * 各字体附 ToUnicode，保证文字可复制。
 * 图片只支持 JPEG（DCTDecode 原字节内嵌，不重编码）。
 */

/** 内嵌图片的几何信息（JPEG 直嵌，BMP 解码为原始 RGB）。 */
export class PdfJpeg {
  width: number = 0;
  height: number = 0;
  components: number = 3;
  /** 'DCTDecode' = JPEG 原字节；'' = 原始 RGB 像素 */
  filter: string = 'DCTDecode';
  data: Uint8Array = new Uint8Array(0);

  static parseAny(data: Uint8Array): PdfJpeg | null {
    const jpg: PdfJpeg | null = PdfJpeg.parse(data);
    if (jpg !== null) {
      return jpg;
    }
    return PdfJpeg.parseBmp(data);
  }

  static parse(data: Uint8Array): PdfJpeg | null {
    if (data.length < 4 || data[0] !== 0xFF || data[1] !== 0xD8) {
      return null;
    }
    const img: PdfJpeg = new PdfJpeg();
    img.data = data;
    let i: number = 2;
    while (i + 9 < data.length) {
      if (data[i] !== 0xFF) {
        i++;
        continue;
      }
      const marker: number = data[i + 1];
      if (marker === 0xD8 || marker === 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
        i += 2;
        continue;
      }
      const len: number = ((data[i + 2] << 8) | data[i + 3]) & 0xFFFF;
      const isSof: boolean = (marker >= 0xC0 && marker <= 0xC3) ||
        (marker >= 0xC5 && marker <= 0xC7) ||
        (marker >= 0xC9 && marker <= 0xCB) ||
        (marker >= 0xCD && marker <= 0xCF);
      if (isSof) {
        img.height = ((data[i + 5] << 8) | data[i + 6]) & 0xFFFF;
        img.width = ((data[i + 7] << 8) | data[i + 8]) & 0xFFFF;
        img.components = data[i + 9];
        return img.width > 0 && img.height > 0 ? img : null;
      }
      i += 2 + len;
    }
    return null;
  }

  private static u16(d: Uint8Array, o: number): number {
    return d[o] | (d[o + 1] << 8);
  }

  private static u32(d: Uint8Array, o: number): number {
    return (d[o] | (d[o + 1] << 8) | (d[o + 2] << 16) | (d[o + 3] << 24)) >>> 0;
  }

  private static i32(d: Uint8Array, o: number): number {
    const v: number = PdfJpeg.u32(d, o);
    return v >= 0x80000000 ? v - 0x100000000 : v;
  }

  /** 解析未压缩 BMP（8/24/32 位），展开成自上而下的 RGB 像素。 */
  private static parseBmp(data: Uint8Array): PdfJpeg | null {
    if (data.length < 54 || data[0] !== 0x42 || data[1] !== 0x4D) {
      return null;
    }
    const pixelOff: number = PdfJpeg.u32(data, 10);
    const dibSize: number = PdfJpeg.u32(data, 14);
    const w: number = PdfJpeg.i32(data, 18);
    const hh: number = PdfJpeg.i32(data, 22);
    const bpp: number = PdfJpeg.u16(data, 28);
    const compr: number = PdfJpeg.u32(data, 30);
    if (w <= 0 || hh === 0 || compr !== 0) {
      return null;
    }
    if (bpp !== 8 && bpp !== 24 && bpp !== 32) {
      return null;
    }
    const h: number = Math.abs(hh);
    if (w * h > 12000000) {
      return null;
    }
    const palOff: number = 14 + dibSize;
    const palCount: number = bpp === 8 ? (PdfJpeg.u32(data, 46) === 0 ? 256 : PdfJpeg.u32(data, 46)) : 0;
    if (bpp === 8 && palOff + palCount * 4 > data.length) {
      return null;
    }
    const rowBytes: number = Math.floor((w * bpp + 31) / 32) * 4;
    if (pixelOff + rowBytes * h > data.length) {
      return null;
    }
    const out: Uint8Array = new Uint8Array(w * h * 3);
    const topDown: boolean = hh < 0;
    for (let y = 0; y < h; y++) {
      const row: number = pixelOff + (topDown ? y : h - 1 - y) * rowBytes;
      for (let x = 0; x < w; x++) {
        let r: number = 0;
        let g: number = 0;
        let b: number = 0;
        if (bpp === 8) {
          const po: number = palOff + data[row + x] * 4;
          b = data[po];
          g = data[po + 1];
          r = data[po + 2];
        } else if (bpp === 24) {
          const po: number = row + x * 3;
          b = data[po];
          g = data[po + 1];
          r = data[po + 2];
        } else {
          const po: number = row + x * 4;
          b = data[po];
          g = data[po + 1];
          r = data[po + 2];
        }
        const o: number = (y * w + x) * 3;
        out[o] = r;
        out[o + 1] = g;
        out[o + 2] = b;
      }
    }
    const img: PdfJpeg = new PdfJpeg();
    img.width = w;
    img.height = h;
    img.components = 3;
    img.filter = '';
    img.data = out;
    return img;
  }
}

/** 嵌入的 CEBX 子集字面（TrueType 原字节，CID=GID）。 */
export class PdfEmbedFont {
  name: string;
  psName: string;
  data: Uint8Array;
  upem: number;
  ascent: number;
  descent: number;
  bbox: number[];
  cmap: Map<number, number>;
  outlines: Set<number>;
  /** gid -> Unicode 码位（绘制时登记，用于 ToUnicode） */
  usedGids: Map<number, number> = new Map<number, number>();
  /** gid 的登记顺序（/W 与 ToUnicode 按此输出） */
  gidOrder: number[] = [];

  constructor(name: string, psName: string, data: Uint8Array, upem: number, ascent: number,
    descent: number, bbox: number[], cmap: Map<number, number>, outlines: Set<number>) {
    this.name = name;
    this.psName = psName;
    this.data = data;
    this.upem = upem;
    this.ascent = ascent;
    this.descent = descent;
    this.bbox = bbox;
    this.cmap = cmap;
    this.outlines = outlines;
  }

  /** cmap 有映射且 glyf 有轮廓才可用于渲染。 */
  has(code: number): boolean {
    const g: number | undefined = this.cmap.get(code);
    if (g === undefined || g <= 0) {
      return false;
    }
    return this.outlines.has(g);
  }

  gidOf(code: number): number {
    const g: number | undefined = this.cmap.get(code);
    return g === undefined ? 0 : g;
  }

  use(gid: number, code: number): void {
    if (!this.usedGids.has(gid)) {
      this.usedGids.set(gid, code);
      this.gidOrder.push(gid);
    }
  }
}

/** 一页的内容流构建器（PDF 坐标：原点左下，y 向上）。 */
export class PdfCanvas {
  private ops: string = '';
  private writer: PdfWriter;

  constructor(writer: PdfWriter) {
    this.writer = writer;
  }

  /** 文本：x/y 为基线起点，size 为 pt，bold 用描边加粗模拟。 */
  text(x: number, y: number, size: number, text: string, bold: boolean, r: number, g: number, b: number): void {
    if (text === '') {
      return;
    }
    const color: string = PdfCanvas.fmt(r) + ' ' + PdfCanvas.fmt(g) + ' ' + PdfCanvas.fmt(b);
    this.ops += color + ' rg\n';
    if (bold) {
      // 描边加粗模拟：填充+描边，描边色必须同步设置，否则继承之前的描边色
      this.ops += color + ' RG\n2 Tr\n' + PdfCanvas.fmt(size * 0.028) + ' w\n';
    } else {
      this.ops += '0 Tr\n';
    }
    const router: ((code: number, bold: boolean) => PdfEmbedFont | null) | null = this.writer.fontRouter();
    if (router === null) {
      this.ops += this.runText('/F1', x, y, size, this.writer.hexUcs2(text));
    } else {
      // 按字面把文本切成 run：每个 run 用各自字体，run 起点按排版模型测宽定位
      let i: number = 0;
      let prefix: number = 0;
      while (i < text.length) {
        const font: PdfEmbedFont | null = router(text.charCodeAt(i), bold);
        let j: number = i + 1;
        while (j < text.length && router(text.charCodeAt(j), bold) === font) {
          j++;
        }
        const runX: number = x + prefix;
        if (font === null) {
          this.ops += this.runText('/F1', runX, y, size, this.writer.hexUcs2(text.substring(i, j)));
        } else {
          let hex: string = '';
          for (let k = i; k < j; k++) {
            const c: number = text.charCodeAt(k);
            const gid: number = font.gidOf(c);
            font.use(gid, c);
            hex += PdfWriter.hex4(gid);
          }
          this.ops += this.runText('/' + font.name, runX, y, size, hex);
        }
        for (let k = i; k < j; k++) {
          prefix += PdfWriter.charW(text.charAt(k)) * size;
        }
        i = j;
      }
    }
    this.ops += '0 Tr\n';
  }

  private runText(fontName: string, x: number, y: number, size: number, hex: string): string {
    return 'BT ' + fontName + ' ' + PdfCanvas.fmt(size) + ' Tf 1 0 0 1 ' +
      PdfCanvas.fmt(x) + ' ' + PdfCanvas.fmt(y) + ' Tm <' + hex + '> Tj ET\n';
  }

  /** 实心矩形。 */
  rect(x: number, y: number, w: number, h: number, r: number, g: number, b: number): void {
    this.ops += PdfCanvas.fmt(r) + ' ' + PdfCanvas.fmt(g) + ' ' + PdfCanvas.fmt(b) + ' rg ' +
      PdfCanvas.fmt(x) + ' ' + PdfCanvas.fmt(y) + ' ' + PdfCanvas.fmt(w) + ' ' +
      PdfCanvas.fmt(h) + ' re f\n';
  }

  /** 描边矩形（边框）。 */
  strokeRect(x: number, y: number, w: number, h: number, lw: number, r: number, g: number, b: number): void {
    this.ops += PdfCanvas.fmt(r) + ' ' + PdfCanvas.fmt(g) + ' ' + PdfCanvas.fmt(b) + ' RG ' +
      PdfCanvas.fmt(lw) + ' w ' + PdfCanvas.fmt(x) + ' ' + PdfCanvas.fmt(y) + ' ' +
      PdfCanvas.fmt(w) + ' ' + PdfCanvas.fmt(h) + ' re S\n';
  }

  line(x1: number, y1: number, x2: number, y2: number, lw: number, r: number, g: number, b: number): void {
    this.ops += PdfCanvas.fmt(r) + ' ' + PdfCanvas.fmt(g) + ' ' + PdfCanvas.fmt(b) + ' RG ' +
      PdfCanvas.fmt(lw) + ' w ' + PdfCanvas.fmt(x1) + ' ' + PdfCanvas.fmt(y1) + ' m ' +
      PdfCanvas.fmt(x2) + ' ' + PdfCanvas.fmt(y2) + ' l S\n';
  }

  /** 占位：资源名由 writer 分配。 */
  image(x: number, y: number, w: number, h: number, name: string): void {
    this.ops += 'q ' + PdfCanvas.fmt(w) + ' 0 0 ' + PdfCanvas.fmt(h) + ' ' +
      PdfCanvas.fmt(x) + ' ' + PdfCanvas.fmt(y) + ' cm /' + name + ' Do Q\n';
  }

  content(): string {
    return this.ops;
  }

  static fmt(v: number): string {
    let s: string = (Math.round(v * 100) / 100).toString();
    return s;
  }
}

/** PDF 文档构建器。 */
export class PdfWriter {
  private pageW: number;
  private pageH: number;
  private pages: PdfCanvas[] = [];
  /** 每页实际 MediaBox（CEBX 允许逐页横/竖混排） */
  private pageDims: number[][] = [];
  private images: PdfJpeg[] = [];
  private imageNames: string[] = [];
  /** 用到的字符（码位 -> 自身），生成 STSong 的 ToUnicode */
  private used: Uint8Array = new Uint8Array(65536);
  /** 嵌入字面（资源名依次 F2、F3…） */
  private fonts: PdfEmbedFont[] = [];
  private router: ((code: number, bold: boolean) => PdfEmbedFont | null) | null = null;

  constructor(pageW: number, pageH: number) {
    this.pageW = pageW;
    this.pageH = pageH;
  }

  addPage(w?: number, h?: number): PdfCanvas {
    const c: PdfCanvas = new PdfCanvas(this);
    this.pages.push(c);
    const pw: number = w === undefined ? this.pageW : w;
    const ph: number = h === undefined ? this.pageH : h;
    this.pageDims.push([pw, ph]);
    return c;
  }

  /** 登记一张 JPEG，返回资源名（相同字节只登记一次）。 */
  addImage(img: PdfJpeg): string {
    for (let i = 0; i < this.images.length; i++) {
      if (this.images[i].data === img.data) {
        return this.imageNames[i];
      }
    }
    const name: string = 'Im' + (this.images.length + 1);
    this.images.push(img);
    this.imageNames.push(name);
    return name;
  }

  /** 登记一个嵌入字面，返回运行期句柄（资源名 F2 起）。 */
  addEmbeddedFont(psName: string, data: Uint8Array, upem: number, ascent: number,
    descent: number, bbox: number[], cmap: Map<number, number>,
    outlines: Set<number>): PdfEmbedFont {
    const name: string = 'F' + (this.fonts.length + 2);
    const f: PdfEmbedFont = new PdfEmbedFont(name, psName, data, upem, ascent, descent,
      bbox, cmap, outlines);
    this.fonts.push(f);
    return f;
  }

  setFontRouter(fn: (code: number, bold: boolean) => PdfEmbedFont | null): void {
    this.router = fn;
  }

  fontRouter(): ((code: number, bold: boolean) => PdfEmbedFont | null) | null {
    return this.router;
  }

  /** 排版模型字宽（em）：空格 0.3、CJK 1.0、其余 0.5。 */
  static charW(ch: string): number {
    const c: number = ch.charCodeAt(0);
    if (c === 32) {
      return 0.3;
    }
    if (c >= 0x2E80) {
      return 1.0;
    }
    return 0.5;
  }

  hexUcs2(text: string): string {
    let s: string = '';
    for (let i = 0; i < text.length; i++) {
      const c: number = text.charCodeAt(i);
      this.used[c] = 1;
      s += PdfWriter.hex4(c);
    }
    return s;
  }

  static hex4(v: number): string {
    const tab: string = '0123456789ABCDEF';
    return tab.charAt((v >> 12) & 15) + tab.charAt((v >> 8) & 15) +
      tab.charAt((v >> 4) & 15) + tab.charAt(v & 15);
  }

  build(): Uint8Array {
    const sink: ByteSink = new ByteSink();
    sink.ascii('%PDF-1.4\n');
    sink.bytes(new Uint8Array([0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]));

    const offsets: number[] = [0];
    const fontObjs: number = this.fonts.length * 5;
    const objCount: number = 6 + fontObjs + this.images.length + this.pages.length * 2;
    const kids: string = this.pageKids();
    const toUni: string = this.buildToUnicode();
    const fontDict: string = this.fontDict();

    this.beginObj(sink, offsets, 1);
    sink.ascii('<< /Type /Catalog /Pages 2 0 R >>\nendobj\n');

    this.beginObj(sink, offsets, 2);
    sink.ascii('<< /Type /Pages /Kids [' + kids + '] /Count ' + this.pages.length + ' >>\nendobj\n');

    this.beginObj(sink, offsets, 3);
    sink.ascii('<< /Type /Font /Subtype /Type0 /BaseFont /STSong-Light ' +
      '/Encoding /UniGB-UCS2-H /DescendantFonts [4 0 R] /ToUnicode 6 0 R >>\nendobj\n');

    this.beginObj(sink, offsets, 4);
    sink.ascii('<< /Type /Font /Subtype /CIDFontType0 /BaseFont /STSong-Light ' +
      '/CIDSystemInfo << /Registry (Adobe) /Ordering (GB1) /Supplement 2 >> ' +
      '/FontDescriptor 5 0 R /DW 1000 /W [1 95 500] >>\nendobj\n');

    this.beginObj(sink, offsets, 5);
    sink.ascii('<< /Type /FontDescriptor /FontName /STSong-Light /Flags 6 ' +
      '/FontBBox [-25 -254 1000 880] /ItalicAngle 0 /Ascent 880 /Descent -120 ' +
      '/CapHeight 880 /StemV 80 >>\nendobj\n');

    this.beginObj(sink, offsets, 6);
    const tb: Uint8Array = asciiBytes(toUni);
    sink.ascii('<< /Length ' + tb.length + ' >>\nstream\n');
    sink.bytes(tb);
    sink.ascii('endstream\nendobj\n');

    for (let i = 0; i < this.fonts.length; i++) {
      const f: PdfEmbedFont = this.fonts[i];
      const num: number = 7 + i * 5;
      this.beginObj(sink, offsets, num);
      sink.ascii('<< /Type /Font /Subtype /Type0 /BaseFont /' + f.psName +
        ' /Encoding /Identity-H /DescendantFonts [' + (num + 1) + ' 0 R] ' +
        '/ToUnicode ' + (num + 4) + ' 0 R >>\nendobj\n');

      this.beginObj(sink, offsets, num + 1);
      sink.ascii('<< /Type /Font /Subtype /CIDFontType2 /BaseFont /' + f.psName +
        ' /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> ' +
        '/FontDescriptor ' + (num + 2) + ' 0 R /CIDToGIDMap /Identity /DW 1000' +
        this.widthArray(f) + ' >>\nendobj\n');

      this.beginObj(sink, offsets, num + 2);
      const k: number = 1000 / f.upem;
      sink.ascii('<< /Type /FontDescriptor /FontName /' + f.psName + ' /Flags 4 ' +
        '/FontBBox [' + PdfWriter.scaled(f.bbox[0], k) + ' ' + PdfWriter.scaled(f.bbox[1], k) + ' ' +
        PdfWriter.scaled(f.bbox[2], k) + ' ' + PdfWriter.scaled(f.bbox[3], k) + '] ' +
        '/ItalicAngle 0 /Ascent ' + PdfWriter.scaled(f.ascent, k) +
        ' /Descent ' + PdfWriter.scaled(f.descent, k) +
        ' /CapHeight ' + PdfWriter.scaled(f.ascent, k) + ' /StemV 80 ' +
        '/FontFile2 ' + (num + 3) + ' 0 R >>\nendobj\n');

      this.beginObj(sink, offsets, num + 3);
      sink.ascii('<< /Length ' + f.data.length + ' /Length1 ' + f.data.length + ' >>\nstream\n');
      sink.bytes(f.data);
      sink.ascii('\nendstream\nendobj\n');

      this.beginObj(sink, offsets, num + 4);
      const ftu: Uint8Array = asciiBytes(this.buildFontToUnicode(f));
      sink.ascii('<< /Length ' + ftu.length + ' >>\nstream\n');
      sink.bytes(ftu);
      sink.ascii('endstream\nendobj\n');
    }

    const imgBase: number = 7 + fontObjs;
    for (let i = 0; i < this.images.length; i++) {
      const img: PdfJpeg = this.images[i];
      const num: number = imgBase + i;
      this.beginObj(sink, offsets, num);
      const cs: string = img.components === 1 ? '/DeviceGray' : '/DeviceRGB';
      const filter: string = img.filter === '' ? '' : ' /Filter /' + img.filter;
      sink.ascii('<< /Type /XObject /Subtype /Image /Width ' + img.width + ' /Height ' + img.height +
        ' /ColorSpace ' + cs + ' /BitsPerComponent 8' + filter + ' /Length ' +
        img.data.length + ' >>\nstream\n');
      sink.bytes(img.data);
      sink.ascii('\nendstream\nendobj\n');
    }

    const base: number = imgBase + this.images.length;
    for (let i = 0; i < this.pages.length; i++) {
      const pageNum: number = base + i * 2;
      const contentNum: number = pageNum + 1;
      const cb: Uint8Array = asciiBytes(this.pages[i].content());
      const dim: number[] = this.pageDims[i];
      this.beginObj(sink, offsets, pageNum);
      sink.ascii('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ' +
        PdfCanvas.fmt(dim[0]) + ' ' + PdfCanvas.fmt(dim[1]) + '] ' +
        '/Resources << /Font << ' + fontDict + ' >> /XObject << ' + this.xobjectDict() + ' >> >> ' +
        '/Contents ' + contentNum + ' 0 R >>\nendobj\n');
      this.beginObj(sink, offsets, contentNum);
      sink.ascii('<< /Length ' + cb.length + ' >>\nstream\n');
      sink.bytes(cb);
      sink.ascii('endstream\nendobj\n');
    }

    const xrefPos: number = sink.length;
    sink.ascii('xref\n0 ' + (objCount + 1) + '\n');
    sink.ascii('0000000000 65535 f \n');
    for (let i = 1; i <= objCount; i++) {
      let off: string = offsets[i].toString();
      while (off.length < 10) {
        off = '0' + off;
      }
      sink.ascii(off + ' 00000 n \n');
    }
    sink.ascii('trailer\n<< /Size ' + (objCount + 1) + ' /Root 1 0 R >>\nstartxref\n' +
      xrefPos + '\n%%EOF\n');
    return sink.concat();
  }

  private static scaled(v: number, k: number): number {
    return Math.round(v * k);
  }

  /** /W：按排版模型字宽声明（1/1000 em），与 measure() 完全一致。 */
  private widthArray(f: PdfEmbedFont): string {
    if (f.gidOrder.length === 0) {
      return '';
    }
    let s: string = ' /W [';
    for (let i = 0; i < f.gidOrder.length; i++) {
      const gid: number = f.gidOrder[i];
      const code: number | undefined = f.usedGids.get(gid);
      let w: number = 1000;
      if (code !== undefined) {
        w = Math.round(PdfWriter.charW(String.fromCharCode(code)) * 1000);
      }
      s += ' ' + gid + ' [' + w + ']';
    }
    return s + ' ]';
  }

  private fontDict(): string {
    let s: string = '/F1 3 0 R';
    for (let i = 0; i < this.fonts.length; i++) {
      s += ' /' + this.fonts[i].name + ' ' + (7 + i * 5) + ' 0 R';
    }
    return s;
  }

  private pageKids(): string {
    const base: number = 7 + this.fonts.length * 5 + this.images.length;
    let s: string = '';
    for (let i = 0; i < this.pages.length; i++) {
      if (i > 0) {
        s += ' ';
      }
      s += (base + i * 2) + ' 0 R';
    }
    return s;
  }

  private xobjectDict(): string {
    const base: number = 7 + this.fonts.length * 5;
    let s: string = '';
    for (let i = 0; i < this.imageNames.length; i++) {
      if (i > 0) {
        s += ' ';
      }
      s += '/' + this.imageNames[i] + ' ' + (base + i) + ' 0 R';
    }
    return s;
  }

  private beginObj(sink: ByteSink, offsets: number[], num: number): void {
    offsets[num] = sink.length;
    sink.ascii(num + ' 0 obj\n');
  }

  /** ToUnicode：码位（即 UCS-2 字符码）-> 自身，每块最多 100 条。 */
  private buildToUnicode(): string {
    const codes: number[] = [];
    for (let c = 0; c < 65536; c++) {
      if (this.used[c] === 1) {
        codes.push(c);
      }
    }
    let s: string = '/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n' +
      '/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n' +
      '/CMapName /Adobe-Identity-UCS def\n/CMapType 2 def\n' +
      '1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n';
    s += PdfWriter.bfChars(codes);
    s += 'endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n';
    return s;
  }

  /** 嵌入字体的 ToUnicode：GID -> Unicode。 */
  private buildFontToUnicode(f: PdfEmbedFont): string {
    const gids: number[] = [];
    const codes: number[] = [];
    for (let i = 0; i < f.gidOrder.length; i++) {
      const gid: number = f.gidOrder[i];
      const code: number | undefined = f.usedGids.get(gid);
      if (code !== undefined && code >= 0 && code < 65536) {
        gids.push(gid);
        codes.push(code);
      }
    }
    let s: string = '/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n' +
      '/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n' +
      '/CMapName /Adobe-Identity-UCS def\n/CMapType 2 def\n' +
      '1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n';
    let i: number = 0;
    while (i < gids.length) {
      const n: number = Math.min(100, gids.length - i);
      s += n + ' beginbfchar\n';
      for (let k = 0; k < n; k++) {
        s += '<' + PdfWriter.hex4(gids[i + k]) + '> <' + PdfWriter.hex4(codes[i + k]) + '>\n';
      }
      s += 'endbfchar\n';
      i += n;
    }
    s += 'endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n';
    return s;
  }

  private static bfChars(codes: number[]): string {
    let s: string = '';
    let i: number = 0;
    while (i < codes.length) {
      const n: number = Math.min(100, codes.length - i);
      s += n + ' beginbfchar\n';
      for (let k = 0; k < n; k++) {
        const h: string = PdfWriter.hex4(codes[i + k]);
        s += '<' + h + '> <' + h + '>\n';
      }
      s += 'endbfchar\n';
      i += n;
    }
    return s;
  }
}

/** 字节拼接器。 */
class ByteSink {
  private chunks: Uint8Array[] = [];
  length: number = 0;

  ascii(s: string): void {
    const b: Uint8Array = asciiBytes(s);
    this.bytes(b);
  }

  bytes(b: Uint8Array): void {
    this.chunks.push(b);
    this.length += b.length;
  }

  concat(): Uint8Array {
    const out: Uint8Array = new Uint8Array(this.length);
    let off: number = 0;
    for (let i = 0; i < this.chunks.length; i++) {
      out.set(this.chunks[i], off);
      off += this.chunks[i].length;
    }
    return out;
  }
}

function asciiBytes(s: string): Uint8Array {
  const b: Uint8Array = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) {
    b[i] = s.charCodeAt(i) & 0xFF;
  }
  return b;
}
