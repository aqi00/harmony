/** 一次 XML 扫描得到的元素：属性文本 + 内部文本。 */
export interface XmlFragment {
  /** 开始标签内的属性文本（不含标签名与 '>'） */
  attrs: string;
  /** 元素内部内容；自闭合时为空串 */
  body: string;
}

/**
 * 极简 XML 遍历工具。
 *
 * 鸿蒙没有对外暴露可用的流式 XmlPullParser，OOXML 的部件又都是「标签扁平、无同名嵌套」
 * 的结构，因此用手工扫描替代正则：按 local-name 匹配（忽略 xdr:/r: 这类命名空间前缀），
 * 一次拿到属性文本和内部文本。
 */
export class XmlLite {

  /** 取属性值；不存在返回空串。name 可带前缀（如 "r:id"），大小写敏感。 */
  static attr(attrs: string, name: string): string {
    if (attrs.length === 0) return '';
    const escaped = name.replace(/\./g, '\\.');
    let m = attrs.match(new RegExp('(?:^|\\s)' + escaped + '\\s*=\\s*"([^"]*)"'));
    if (!m) m = attrs.match(new RegExp('(?:^|\\s)' + escaped + "\\s*=\\s*'([^']*)'"));
    return m ? m[1] : '';
  }

  /** 属性是否存在（用于区分 val="0" 和未写属性）。 */
  static hasAttr(attrs: string, name: string): boolean {
    const escaped = name.replace(/\./g, '\\.');
    return new RegExp('(?:^|\\s)' + escaped + '\\s*=').test(attrs);
  }

  static localName(tag: string): string {
    const idx = tag.indexOf(':');
    return idx >= 0 ? tag.substring(idx + 1) : tag;
  }

  /** 收集所有 local-name 匹配的元素（含嵌套在同名之外的子元素）。 */
  static findAll(xml: string, localName: string): XmlFragment[] {
    const out: XmlFragment[] = [];
    let i = 0;
    const n = xml.length;
    while (i < n) {
      const lt = xml.indexOf('<', i);
      if (lt < 0) break;
      const next = xml.charAt(lt + 1);
      if (next === '!' || next === '?' || next === '/') {
        i = lt + 1;
        continue;
      }
      let j = lt + 1;
      let name = '';
      while (j < n) {
        const ch = xml.charAt(j);
        if (ch === ' ' || ch === '\t' || ch === '\n' || ch === '\r' || ch === '>' || ch === '/') break;
        name += ch;
        j++;
      }
      const gt = XmlLite.findTagEnd(xml, j);
      if (gt < 0) break;
      const attrText = xml.substring(j, xml.charAt(gt - 1) === '/' ? gt - 1 : gt).trim();
      const selfClosing = xml.charAt(gt - 1) === '/';

      if (XmlLite.localName(name) === localName) {
        if (selfClosing) {
          out.push({ attrs: attrText, body: '' });
          i = gt + 1;
        } else {
          const close = XmlLite.findClose(xml, name, gt + 1);
          if (close < 0) {
            out.push({ attrs: attrText, body: '' });
            i = gt + 1;
          } else {
            out.push({ attrs: attrText, body: xml.substring(gt + 1, close) });
            i = close;
          }
        }
      } else {
        i = gt + 1;
      }
    }
    return out;
  }

  /** 第一个匹配元素的内部文本。 */
  static firstBody(xml: string, localName: string): string {
    const list = XmlLite.findAll(xml, localName);
    return list.length > 0 ? list[0].body : '';
  }

  /**
   * 剔除某元素的所有出现（含内容）。
   * 用于忽略 <rPh>（中日韩注音）这类不能当正文读取的子元素。
   */
  static removeElements(xml: string, localName: string): string {
    let out = '';
    let i = 0;
    const n = xml.length;
    while (i < n) {
      const lt = xml.indexOf('<', i);
      if (lt < 0) {
        out += xml.substring(i);
        break;
      }
      out += xml.substring(i, lt);
      const next = xml.charAt(lt + 1);
      if (next === '!' || next === '?' || next === '/') {
        const gt = xml.indexOf('>', lt + 2);
        const end = gt < 0 ? n : gt + 1;
        out += xml.substring(lt, end);
        i = end;
        continue;
      }
      let j = lt + 1;
      let name = '';
      while (j < n) {
        const ch = xml.charAt(j);
        if (ch === ' ' || ch === '\t' || ch === '\n' || ch === '\r' || ch === '>' || ch === '/') break;
        name += ch;
        j++;
      }
      const gt = XmlLite.findTagEnd(xml, j);
      if (gt < 0) {
        out += xml.substring(lt);
        break;
      }
      if (XmlLite.localName(name) !== localName) {
        out += xml.substring(lt, gt + 1);
        i = gt + 1;
        continue;
      }
      // 命中：整段跳过
      if (xml.charAt(gt - 1) === '/') {
        i = gt + 1;
      } else {
        const close = XmlLite.findClose(xml, name, gt + 1);
        const closeEnd = close < 0 ? gt : xml.indexOf('>', close);
        i = closeEnd < 0 ? gt + 1 : closeEnd + 1;
      }
    }
    return out;
  }

  /** 找结束标签，要求标签名后紧跟 > 或空白，避免 </c> 命中 </col>。 */
  private static findClose(xml: string, name: string, from: number): number {
    const needle = '</' + name;
    let i = from;
    while (i < xml.length) {
      const hit = xml.indexOf(needle, i);
      if (hit < 0) return -1;
      const after = xml.charAt(hit + needle.length);
      if (after === '>' || after === ' ' || after === '\t' || after === '\n' || after === '\r') {
        return hit;
      }
      i = hit + 1;
    }
    return -1;
  }

  /** 第一个匹配元素的属性文本。 */
  static firstAttrs(xml: string, localName: string): string {
    const list = XmlLite.findAll(xml, localName);
    return list.length > 0 ? list[0].attrs : '';
  }

  /** 跳过属性值中的 '>'，返回开始标签结束位置。 */
  private static findTagEnd(xml: string, from: number): number {
    let quote = '';
    let i = from;
    const n = xml.length;
    while (i < n) {
      const c = xml.charAt(i);
      if (quote.length > 0) {
        if (c === quote) quote = '';
      } else if (c === '"' || c === "'") {
        quote = c;
      } else if (c === '>') {
        return i;
      }
      i++;
    }
    return -1;
  }

  /** 解码 XML 实体，以及 Excel 写文本时用的 _xHHHH_ 转义。 */
  static decode(s: string): string {
    if (s.indexOf('&') < 0 && s.indexOf('_x') < 0 && s.indexOf('_X') < 0) return s;
    let out = '';
    let i = 0;
    const n = s.length;
    while (i < n) {
      const c = s.charAt(i);
      if (c === '&') {
        const semi = s.indexOf(';', i);
        if (semi > i && semi - i <= 10) {
          const code = XmlLite.entityCode(s.substring(i + 1, semi));
          if (code >= 0) {
            out += String.fromCharCode(code);
            i = semi + 1;
            continue;
          }
        }
        out += c;
        i++;
        continue;
      }
      if (c === '_' && i + 7 <= n && (s.charAt(i + 1) === 'x' || s.charAt(i + 1) === 'X')) {
        const hex = s.substring(i + 2, i + 6);
        if (s.charAt(i + 6) === '_' && XmlLite.isHex(hex)) {
          out += String.fromCharCode(parseInt(hex, 16));
          i += 7;
          continue;
        }
      }
      out += c;
      i++;
    }
    return out;
  }

  private static isHex(hex: string): boolean {
    if (hex.length !== 4) return false;
    return /^[0-9A-Fa-f]{4}$/.test(hex);
  }

  private static entityCode(ent: string): number {
    if (ent.length === 0) return -1;
    if (ent === 'amp') return 38;
    if (ent === 'lt') return 60;
    if (ent === 'gt') return 62;
    if (ent === 'quot') return 34;
    if (ent === 'apos') return 39;
    if (ent === 'nbsp') return 160;
    if (ent.charAt(0) === '#') {
      if (ent.charAt(1) === 'x' || ent.charAt(1) === 'X') {
        const v = parseInt(ent.substring(2), 16);
        return Number.isNaN(v) ? -1 : v;
      }
      const v = parseInt(ent.substring(1), 10);
      return Number.isNaN(v) ? -1 : v;
    }
    return -1;
  }

  /** 生成 HTML 用的文本转义。 */
  static escapeHtml(s: string): string {
    let out = '';
    for (let i = 0; i < s.length; i++) {
      const c = s.charAt(i);
      if (c === '&') out += '&amp;';
      else if (c === '<') out += '&lt;';
      else if (c === '>') out += '&gt;';
      else if (c === '"') out += '&quot;';
      else out += c;
    }
    return out;
  }
}
