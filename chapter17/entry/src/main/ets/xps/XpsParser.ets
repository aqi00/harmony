import { FileUtil } from './FileUtil';
import { ZipUtils } from './ZipUtils';
import { XpsXmlNode, XpsXmlParser } from './XpsXml';

export class XpsPage {
  width: number = 793.7;
  height: number = 1122.5;
  sourcePath: string = '';
  root: XpsXmlNode | null = null;
}

export class XpsDocument {
  title: string = '';
  pages: XpsPage[] = [];
  outputDir: string = '';
  entryCount: number = 0;
}

/** 按 OPC 关系、FixedDocumentSequence、FixedDocument 到 FixedPage 解析 XPS/OXPS。 */
export class XpsParser {
  static async parse(xpsPath: string, outputDir: string): Promise<XpsDocument> {
    const entries = await ZipUtils.unzipToDir(xpsPath, outputDir);
    const result = new XpsDocument();
    result.outputDir = outputDir;
    result.entryCount = entries.length;
    const sequencePath = XpsParser.findSequence(outputDir, entries);
    const sequence = XpsXmlParser.parseFile(outputDir + '/' + sequencePath);
    const sequenceDir = XpsParser.parentDir(sequencePath);
    for (const reference of sequence.childrenNamed('DocumentReference')) {
      const source = reference.attr('Source');
      if (source !== '') {
        XpsParser.parseFixedDocument(outputDir,
          XpsParser.resolvePath(sequenceDir, source), result);
      }
    }
    if (result.pages.length === 0) {
      throw new Error('XPS 文档没有可显示的 FixedPage');
    }
    result.title = XpsParser.readTitle(outputDir);
    return result;
  }

  private static findSequence(outputDir: string, entries: string[]): string {
    const relsPath = outputDir + '/_rels/.rels';
    if (FileUtil.exists(relsPath)) {
      const rels = XpsXmlParser.parseFile(relsPath);
      for (const relationship of rels.childrenNamed('Relationship')) {
        const type = relationship.attr('Type').toLowerCase();
        const target = relationship.attr('Target');
        if (target !== '' && type.endsWith('/fixedrepresentation') &&
          relationship.attr('TargetMode').toLowerCase() !== 'external') {
          return XpsParser.resolvePath('', target);
        }
      }
    }
    for (const entry of entries) {
      if (entry.toLowerCase().endsWith('.fdseq')) {
        return entry;
      }
    }
    throw new Error('XPS 包缺少 FixedDocumentSequence 入口');
  }

  private static parseFixedDocument(outputDir: string, documentPath: string,
    result: XpsDocument): void {
    const root = XpsXmlParser.parseFile(outputDir + '/' + documentPath);
    const documentDir = XpsParser.parentDir(documentPath);
    for (const content of root.childrenNamed('PageContent')) {
      const source = content.attr('Source');
      if (source === '') {
        continue;
      }
      const pagePath = XpsParser.resolvePath(documentDir, source);
      const pageRoot = XpsXmlParser.parseFile(outputDir + '/' + pagePath);
      if (!XpsXmlNode.sameName(pageRoot.name, 'FixedPage')) {
        continue;
      }
      const page = new XpsPage();
      page.width = pageRoot.numberAttr('Width', 793.7);
      page.height = pageRoot.numberAttr('Height', 1122.5);
      page.sourcePath = pagePath;
      page.root = pageRoot;
      result.pages.push(page);
    }
  }

  private static readTitle(outputDir: string): string {
    const path = outputDir + '/docProps/core.xml';
    if (!FileUtil.exists(path)) {
      return '';
    }
    try {
      const root = XpsXmlParser.parseFile(path);
      return root.childText('Title');
    } catch (e) {
      return '';
    }
  }

  static parentDir(path: string): string {
    const index = path.lastIndexOf('/');
    return index >= 0 ? path.substring(0, index) : '';
  }

  static resolvePath(baseDir: string, location: string): string {
    let normalized = location.split('\\').join('/').trim();
    const query = normalized.search(/[?#]/);
    if (query >= 0) {
      normalized = normalized.substring(0, query);
    }
    const combined = normalized.startsWith('/') ? normalized.substring(1) :
      (baseDir === '' ? normalized : baseDir + '/' + normalized);
    const segments: string[] = [];
    for (const part of combined.split('/')) {
      if (part === '' || part === '.') {
        continue;
      }
      if (part === '..') {
        if (segments.length === 0) {
          throw new Error('XPS 资源路径越界：' + location);
        }
        segments.pop();
      } else {
        try {
          segments.push(decodeURIComponent(part));
        } catch (e) {
          segments.push(part);
        }
      }
    }
    return segments.join('/');
  }
}
