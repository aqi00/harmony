import { IOpcPackage, OpcRel } from './OpcPackage';
import { XlSheet, XlsxDoc } from './XlsxModel';
import { StyleBook } from './Styles';
import { SharedStrings } from './SharedStrings';
import { WorksheetReader } from './WorksheetReader';
import { DrawingReader } from './DrawingReader';
import { XmlLite } from './XmlLite';

/**
 * xlsx 工作簿装配（ECMA-376 Part 1 §12.2 + Part 2 OPC）。
 *
 * 部件导航严格按 OPC 关系走，不硬编码文件名：
 * _rels/.rels --officeDocument--> xl/workbook.xml --worksheet--> xl/worksheets/sheetN.xml
 */
export class XlsxParser {
  static readonly OFFICE_DOCUMENT: string = 'officeDocument';
  static readonly WORKSHEET: string = 'worksheet';
  static readonly SHARED_STRINGS: string = 'sharedStrings';
  static readonly STYLES: string = 'styles';
  static readonly THEME: string = 'theme';
  static readonly DRAWING: string = 'drawing';

  static async parse(pkg: IOpcPackage): Promise<XlsxDoc> {
    const doc = new XlsxDoc();

    const rootRels = await OpcRel.readAll(pkg, '_rels/.rels');
    const workbookPart = OpcRel.partOfType(rootRels, XlsxParser.OFFICE_DOCUMENT, pkg, 'xl/workbook.xml');
    if (workbookPart.length === 0) {
      doc.notes.push('未找到 workbook 部件：文件可能不是 xlsx，或 ZIP 解压失败');
      return doc;
    }
    const wbXml = await pkg.getText(workbookPart);
    if (wbXml.length === 0) {
      doc.notes.push('workbook 部件读取失败（可能是加密工作簿或损坏的 zip）');
      return doc;
    }

    doc.date1904 = XlsxParser.readDate1904(wbXml);
    const wbRels = await OpcRel.readAll(pkg, OpcRel.relsPathFor(workbookPart));
    const sheetParts = OpcRel.mapById(wbRels);

    doc.styles = new StyleBook();
    const stylesPart = OpcRel.partOfType(wbRels, XlsxParser.STYLES, pkg, 'xl/styles.xml');
    const themePart = OpcRel.partOfType(wbRels, XlsxParser.THEME, pkg, 'xl/theme/theme1.xml');
    const stylesXml = stylesPart.length > 0 ? await pkg.getText(stylesPart) : '';
    const themeXml = themePart.length > 0 ? await pkg.getText(themePart) : '';
    doc.styles.parse(stylesXml, themeXml);

    const sstPart = OpcRel.partOfType(wbRels, XlsxParser.SHARED_STRINGS, pkg, 'xl/sharedStrings.xml');
    doc.shared = sstPart.length > 0 ? SharedStrings.read(await pkg.getText(sstPart)) : [];

    const sheetDefs = XmlLite.findAll(wbXml, 'sheet');
    for (let i = 0; i < sheetDefs.length; i++) {
      const attrs = sheetDefs[i].attrs;
      const sheet = new XlSheet();
      sheet.name = XmlLite.decode(XmlLite.attr(attrs, 'name'));
      if (sheet.name.length === 0) sheet.name = 'Sheet' + (i + 1);

      let part = '';
      const relId = XlsxParser.sheetRelId(attrs);
      if (relId.length > 0) {
        const mapped = sheetParts.get(relId);
        if (mapped !== undefined) part = mapped;
      }
      if (part.length === 0) {
        // 少数写入器省略 r:id，按顺序退回约定名
        const byType: string[] = [];
        for (let k = 0; k < wbRels.length; k++) {
          if (!wbRels[k].external && OpcRel.typeEndsWith(wbRels[k].type, XlsxParser.WORKSHEET)) {
            byType.push(wbRels[k].part);
          }
        }
        part = byType.length > i ? byType[i] : 'xl/worksheets/sheet' + (i + 1) + '.xml';
      }

      if (!pkg.has(part)) {
        doc.notes.push(sheet.name + '：缺少部件 ' + part);
        continue;
      }
      const sheetXml = await pkg.getText(part);
      if (sheetXml.length === 0) {
        doc.notes.push(sheet.name + '：部件读取失败');
        continue;
      }
      const read = WorksheetReader.read(sheetXml, doc.shared, sheet);
      if (read.drawingRelId.length > 0) {
        const sheetRels = await OpcRel.readAll(pkg, OpcRel.relsPathFor(part));
        const byId = OpcRel.mapById(sheetRels);
        const drawingPart = byId.get(read.drawingRelId);
        if (drawingPart !== undefined && pkg.has(drawingPart)) {
          sheet.images = await DrawingReader.read(pkg, drawingPart);
        }
      }
      doc.sheets.push(sheet);
    }

    doc.docTitle = await XlsxParser.readCoreTitle(pkg);
    doc.notes.push('工作表 ' + doc.sheets.length + ' 个 / 共享字符串 ' + doc.shared.length + ' 条');
    return doc;
  }

  /** workbookPr date1904="1" —— 旧版 Mac 的 1904 日期系统。 */
  private static readDate1904(wbXml: string): boolean {
    const v = XmlLite.attr(XmlLite.firstAttrs(wbXml, 'workbookPr'), 'date1904');
    return v === '1' || v === 'true';
  }

  /** <sheet> 用 r:id 引用关系；个别写入器写成无前缀的 id。 */
  private static sheetRelId(attrs: string): string {
    let id = XmlLite.attr(attrs, 'r:id');
    if (id.length === 0) id = XmlLite.attr(attrs, 'id');
    return id;
  }

  private static async readCoreTitle(pkg: IOpcPackage): Promise<string> {
    if (!pkg.has('docProps/core.xml')) return '';
    const xml = await pkg.getText('docProps/core.xml');
    return XmlLite.decode(XmlLite.firstBody(xml, 'title'));
  }
}
