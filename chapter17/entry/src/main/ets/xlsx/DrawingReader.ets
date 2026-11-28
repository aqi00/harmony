import { XmlLite } from './XmlLite';
import { IOpcPackage, OpcRel } from './OpcPackage';
import { XlImage } from './XlsxModel';

/**
 * xl/drawings/drawingN.xml —— 悬浮图片锚定到哪个单元格。
 *
 * OOXML 的锚点用的是 EMU 偏移（xdr:col + xdr:colOff），表格里没法逐像素还原，
 * 这里取 xdr:from 的行列，把图片放进起始单元格，浏览时能看到图就够用了。
 */
export class DrawingReader {

  static async read(pkg: IOpcPackage, drawingPart: string): Promise<XlImage[]> {
    const out: XlImage[] = [];
    if (drawingPart.length === 0 || !pkg.has(drawingPart)) return out;
    const xml = await pkg.getText(drawingPart);
    if (xml.length === 0) return out;

    const rels = OpcRel.mapById(await OpcRel.readAll(pkg, OpcRel.relsPathFor(drawingPart)));
    const anchors = XmlLite.findAll(xml, 'twoCellAnchor')
      .concat(XmlLite.findAll(xml, 'oneCellAnchor'));
    if (anchors.length === 0) {
      // absoluteAnchor 没有单元格锚点，退化成按出现顺序放到 A1
      const blips = XmlLite.findAll(xml, 'blip');
      for (let i = 0; i < blips.length; i++) {
        const part = DrawingReader.blipPart(blips[i].attrs, rels);
        if (part.length > 0) out.push({ row: 0, col: 0, part: part });
      }
      return out;
    }

    for (let i = 0; i < anchors.length; i++) {
      const body = anchors[i].body;
      const pics = XmlLite.findAll(body, 'blip');
      if (pics.length === 0) continue;
      const pos = DrawingReader.readFrom(body);
      for (let k = 0; k < pics.length; k++) {
        const part = DrawingReader.blipPart(pics[k].attrs, rels);
        if (part.length === 0) continue;
        out.push({ row: pos.row, col: pos.col, part: part });
      }
    }
    return out;
  }

  private static readFrom(anchorBody: string): XlColRow {
    const from = XmlLite.firstBody(anchorBody, 'from');
    const pos: XlColRow = {
      col: Number(XmlLite.firstBody(from, 'col')),
      row: Number(XmlLite.firstBody(from, 'row'))
    };
    if (Number.isNaN(pos.col) || pos.col < 0) pos.col = 0;
    if (Number.isNaN(pos.row) || pos.row < 0) pos.row = 0;
    return pos;
  }

  private static blipPart(attrs: string, rels: Map<string, string>): string {
    let id = XmlLite.attr(attrs, 'r:embed');
    if (id.length === 0) id = XmlLite.attr(attrs, 'embed');
    if (id.length === 0) id = XmlLite.attr(attrs, 'r:link');
    if (id.length === 0) return '';
    const part = rels.get(id);
    return part === undefined ? '' : part;
  }
}

interface XlColRow {
  col: number;
  row: number;
}
