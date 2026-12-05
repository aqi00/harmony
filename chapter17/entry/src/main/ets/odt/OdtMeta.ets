import { XmlNode, XmlLite } from './XmlLite';

/**
 * 文档元数据 —— 对应 LibreraReader 的 OdtExtractor（读取 ODF 包内的 meta.xml）。
 */
export class OdtMeta {
  title: string = '';
  author: string = '';
  date: string = '';
  language: string = '';
  wordCount: number = 0;

  static parse(metaXml: string, stylesXml: string): OdtMeta {
    const meta = new OdtMeta();

    const root = XmlLite.parse(metaXml);
    if (root !== null) {
      const officeMeta = root.findFirst('office:meta');
      if (officeMeta !== null) {
        meta.title = OdtMeta.childText(officeMeta, 'dc:title');
        meta.author = OdtMeta.childText(officeMeta, 'meta:initial-creator');
        if (meta.author === '') {
          meta.author = OdtMeta.childText(officeMeta, 'dc:creator');
        }
        meta.date = OdtMeta.childText(officeMeta, 'dc:date');
        const stat = officeMeta.findFirst('meta:document-statistic');
        if (stat !== null) {
          const wc = stat.getAttr('meta:word-count');
          if (wc !== '') {
            const v = parseInt(wc, 10);
            if (!isNaN(v)) {
              meta.wordCount = v;
            }
          }
        }
      }
    }

    // ODF 没有文档级语言声明，取默认段落样式的 fo:language / fo:country
    const stylesRoot = XmlLite.parse(stylesXml);
    if (stylesRoot !== null) {
      const def = OdtMeta.findDefaultParagraph(stylesRoot);
      if (def !== null) {
        const props = def.child('style:text-properties');
        if (props !== null) {
          const lang = props.getAttr('fo:language');
          const country = props.getAttr('fo:country');
          meta.language = lang + (country === '' ? '' : '-' + country);
        }
      }
    }
    return meta;
  }

  private static childText(node: XmlNode, name: string): string {
    const c = node.child(name);
    return c === null ? '' : c.textContent().trim();
  }

  private static findDefaultParagraph(node: XmlNode): XmlNode | null {
    for (const c of node.children) {
      if (c.isText()) {
        continue;
      }
      if (c.name === 'style:default-style' && c.getAttr('style:family') === 'paragraph') {
        return c;
      }
      const found = OdtMeta.findDefaultParagraph(c);
      if (found !== null) {
        return found;
      }
    }
    return null;
  }
}
