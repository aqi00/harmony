import { OfdXmlNode, OfdXmlParser } from './OfdXml';
import { FileUtil } from './FileUtil';
import { ZipUtils } from './ZipUtils';

export class OfdMediaResource {
  path: string = '';
  format: string = '';
  mediaType: string = '';
}

export class OfdPageResources {
  fonts: Map<string, string> = new Map<string, string>();
  media: Map<string, OfdMediaResource> = new Map<string, OfdMediaResource>();
  drawParams: Map<string, OfdXmlNode> = new Map<string, OfdXmlNode>();
}

export class OfdPage {
  id: string = '';
  width: number = 210;
  height: number = 297;
  contents: OfdXmlNode[] = [];
  annotations: OfdXmlNode[] = [];
  resources: OfdPageResources = new OfdPageResources();
}

export class OfdDocument {
  title: string = '';
  pages: OfdPage[] = [];
  outputDir: string = '';
  entryCount: number = 0;
}

/** 按 GB/T 33190 的包、文档、页面和资源关系解析 OFD。 */
export class OfdParser {
  static async parse(ofdPath: string, outputDir: string): Promise<OfdDocument> {
    const entries = await ZipUtils.unzipToDir(ofdPath, outputDir);
    const packagePath = outputDir + '/OFD.xml';
    if (!FileUtil.exists(packagePath)) {
      throw new Error('OFD 包缺少 OFD.xml 入口文件');
    }

    const result = new OfdDocument();
    result.outputDir = outputDir;
    result.entryCount = entries.length;
    const packageRoot = OfdXmlParser.parseFile(packagePath);
    const bodies = packageRoot.childrenNamed('DocBody');
    if (bodies.length === 0) {
      throw new Error('OFD.xml 中没有 DocBody');
    }

    for (const body of bodies) {
      if (result.title === '') {
        const info = body.child('DocInfo');
        result.title = info === null ? '' : info.childText('Title');
      }
      const docRootLocation = body.childText('DocRoot');
      if (docRootLocation === '') {
        continue;
      }
      OfdParser.parseDocument(outputDir, docRootLocation, result);
    }
    if (result.pages.length === 0) {
      throw new Error('OFD 文档没有可显示的页面');
    }
    return result;
  }

  private static parseDocument(outputDir: string, documentLocation: string, result: OfdDocument): void {
    const documentPath = OfdParser.resolvePath('', documentLocation);
    const documentDir = OfdParser.parentDir(documentPath);
    const root = OfdXmlParser.parseFile(outputDir + '/' + documentPath);
    const common = root.child('CommonData');
    const defaultBox = OfdParser.defaultPhysicalBox(common);
    const resources = new OfdPageResources();

    if (common !== null) {
      for (const item of common.childrenNamed('PublicRes')) {
        OfdParser.parseResources(outputDir, documentDir, item.text.trim(), resources);
      }
      for (const item of common.childrenNamed('DocumentRes')) {
        OfdParser.parseResources(outputDir, documentDir, item.text.trim(), resources);
      }
    }

    const templates = new Map<string, OfdXmlNode>();
    for (const item of root.childrenNamed('TemplatePage')) {
      const id = item.attr('ID');
      const location = item.attr('BaseLoc');
      if (id === '' || location === '') {
        continue;
      }
      const templateRoot = OfdXmlParser.parseFile(outputDir + '/' +
        OfdParser.resolvePath(documentDir, location));
      const content = templateRoot.child('Content');
      templates.set(id, content === null ? templateRoot : content);
    }

    const pagesNode = root.child('Pages');
    if (pagesNode === null) {
      return;
    }
    const pagesById = new Map<string, OfdPage>();
    for (const item of pagesNode.childrenNamed('Page')) {
      const page = new OfdPage();
      page.id = item.attr('ID');
      page.resources = resources;
      const location = item.attr('BaseLoc');
      if (location === '') {
        continue;
      }
      const pageRoot = OfdXmlParser.parseFile(outputDir + '/' +
        OfdParser.resolvePath(documentDir, location));
      const area = pageRoot.child('Area');
      const pageBox = area === null ? null : area.child('PhysicalBox');
      const box = pageBox === null ? defaultBox : OfdXmlNode.numbers(pageBox.text);
      if (box.length >= 4) {
        page.width = box[2];
        page.height = box[3];
      } else if (box.length >= 2) {
        page.width = box[0];
        page.height = box[1];
      }

      for (const template of pageRoot.childrenNamed('Template')) {
        const templateId = template.attr('PageID', template.attr('TemplateID'));
        const templateContent = templates.get(templateId);
        if (templateContent !== undefined) {
          page.contents.push(templateContent);
        }
      }
      const content = pageRoot.child('Content');
      if (content !== null) {
        page.contents.push(content);
      }
      result.pages.push(page);
      pagesById.set(page.id, page);
    }

    const annotationsLocation = root.childText('Annotations');
    if (annotationsLocation !== '') {
      OfdParser.parseAnnotations(outputDir, documentDir, annotationsLocation, pagesById);
    }
  }

  private static parseResources(outputDir: string, documentDir: string,
    location: string, resources: OfdPageResources): void {
    if (location === '') {
      return;
    }
    const resourcePath = OfdParser.resolvePath(documentDir, location);
    const fullPath = outputDir + '/' + resourcePath;
    if (!FileUtil.exists(fullPath)) {
      return;
    }
    const root = OfdXmlParser.parseFile(fullPath);
    const resourceDir = OfdParser.resolvePath(OfdParser.parentDir(resourcePath), root.attr('BaseLoc'));

    const fonts = OfdParser.descendants(root, 'Font');
    for (const font of fonts) {
      const id = font.attr('ID');
      if (id !== '') {
        resources.fonts.set(id, font.attr('FontName', font.attr('FamilyName', 'sans-serif')));
      }
    }

    const mediaNodes = OfdParser.descendants(root, 'MultiMedia');
    for (const mediaNode of mediaNodes) {
      const id = mediaNode.attr('ID');
      const mediaFile = mediaNode.childText('MediaFile');
      if (id === '' || mediaFile === '') {
        continue;
      }
      const media = new OfdMediaResource();
      media.path = OfdParser.resolvePath(resourceDir, mediaFile);
      media.format = mediaNode.attr('Format');
      media.mediaType = mediaNode.attr('Type');
      resources.media.set(id, media);
    }

    const drawParams = OfdParser.descendants(root, 'DrawParam');
    for (const drawParam of drawParams) {
      const id = drawParam.attr('ID');
      if (id !== '') {
        resources.drawParams.set(id, drawParam);
      }
    }
  }

  private static parseAnnotations(outputDir: string, documentDir: string,
    location: string, pages: Map<string, OfdPage>): void {
    const annotationsPath = OfdParser.resolvePath(documentDir, location);
    const root = OfdXmlParser.parseFile(outputDir + '/' + annotationsPath);
    const annotationsDir = OfdParser.parentDir(annotationsPath);
    for (const pageNode of root.childrenNamed('Page')) {
      const page = pages.get(pageNode.attr('PageID'));
      const fileLocation = pageNode.childText('FileLoc');
      if (page === undefined || fileLocation === '') {
        continue;
      }
      const path = outputDir + '/' + OfdParser.resolvePath(annotationsDir, fileLocation);
      if (!FileUtil.exists(path)) {
        continue;
      }
      const annotationRoot = OfdXmlParser.parseFile(path);
      for (const annot of annotationRoot.childrenNamed('Annot')) {
        if (annot.attr('Visible', 'true').toLowerCase() !== 'false' && annot.child('Appearance') !== null) {
          page.annotations.push(annot);
        }
      }
    }
  }

  private static defaultPhysicalBox(common: OfdXmlNode | null): number[] {
    if (common === null) {
      return [0, 0, 210, 297];
    }
    const area = common.child('PageArea');
    const box = area === null ? null : area.child('PhysicalBox');
    if (box === null) {
      return [0, 0, 210, 297];
    }
    const values = OfdXmlNode.numbers(box.text);
    return values.length >= 4 ? values : [0, 0, 210, 297];
  }

  private static descendants(node: OfdXmlNode, name: string): OfdXmlNode[] {
    const result: OfdXmlNode[] = [];
    OfdParser.collectDescendants(node, name, result);
    return result;
  }

  private static collectDescendants(node: OfdXmlNode, name: string, result: OfdXmlNode[]): void {
    for (const child of node.children) {
      if (OfdXmlNode.sameName(child.name, name)) {
        result.push(child);
      }
      OfdParser.collectDescendants(child, name, result);
    }
  }

  private static parentDir(path: string): string {
    const index = path.lastIndexOf('/');
    return index >= 0 ? path.substring(0, index) : '';
  }

  static resolvePath(baseDir: string, location: string): string {
    const normalized = location.split('\\').join('/').trim();
    const combined = normalized.startsWith('/') ? normalized.substring(1) :
      (baseDir === '' ? normalized : baseDir + '/' + normalized);
    const segments: string[] = [];
    for (const part of combined.split('/')) {
      if (part === '' || part === '.') {
        continue;
      }
      if (part === '..') {
        if (segments.length === 0) {
          throw new Error('OFD 资源路径越界：' + location);
        }
        segments.pop();
      } else {
        segments.push(part);
      }
    }
    return segments.join('/');
  }
}
