import { XmlLite } from './XmlLite';

/** xl/sharedStrings.xml —— 共享字符串表。 */
export class SharedStrings {
  /**
   * 返回下标即 SST 索引的字符串数组。
   *
   * 一个 <si> 可能是纯文本（<si><t>x</t></si>），也可能是富文本运行
   * （<si><r><rPr/><t>a</t></r><r><t>b</t></r></si>），这里统一按文档顺序拼接所有 <t>。
   * <rPh> 是日文/中文注音内容，不能混进正文，先整段剔除。
   */
  static read(xml: string): string[] {
    const out: string[] = [];
    if (xml.length === 0) return out;
    const items = XmlLite.findAll(xml, 'si');
    for (let i = 0; i < items.length; i++) {
      out.push(SharedStrings.readSi(items[i].body));
    }
    return out;
  }

  private static readSi(body: string): string {
    const cleaned = XmlLite.removeElements(body, 'rPh');
    let text = '';
    const runs = XmlLite.findAll(cleaned, 't');
    for (let i = 0; i < runs.length; i++) {
      text += XmlLite.decode(runs[i].body);
    }
    if (text.indexOf('\r') >= 0) text = text.split('\r\n').join('\n').split('\r').join('\n');
    return text;
  }
}
