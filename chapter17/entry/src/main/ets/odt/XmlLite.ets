/**
 * 轻量 XML 解析器 —— 对应 LibreraReader 里 at.stefl.commons.lwxml 的作用。
 *
 * 鸿蒙 @ohos.xml 的 XmlPullParser 只有回调式 API，无法方便地做「递归渲染」，
 * 所以这里实现一个极简的 DOM 构建器：把 content.xml / styles.xml 解析成节点树，
 * 再由 OdtRenderer 递归输出 HTML。
 */
export class XmlNode {

  static TEXT: string = '#text';

  name: string = '';
  attrs: Map<string, string> = new Map();
  children: XmlNode[] = [];
  text: string = '';

  constructor(name: string) {
    this.name = name;
  }

  static textNode(value: string): XmlNode {
    const node = new XmlNode(XmlNode.TEXT);
    node.text = value;
    return node;
  }

  isText(): boolean {
    return this.name === XmlNode.TEXT;
  }

  getAttr(name: string): string {
    const v = this.attrs.get(name);
    return v === undefined ? '' : v;
  }

  hasAttr(name: string): boolean {
    return this.attrs.has(name);
  }

  child(name: string): XmlNode | null {
    for (const c of this.children) {
      if (c.name === name) {
        return c;
      }
    }
    return null;
  }

  childrenNamed(name: string): XmlNode[] {
    const list: XmlNode[] = [];
    for (const c of this.children) {
      if (c.name === name) {
        list.push(c);
      }
    }
    return list;
  }

  /** 深度优先查找第一个同名后代（不含自身）。 */
  findFirst(name: string): XmlNode | null {
    for (const c of this.children) {
      if (c.name === name) {
        return c;
      }
      if (c.isText()) {
        continue;
      }
      const found = c.findFirst(name);
      if (found !== null) {
        return found;
      }
    }
    return null;
  }

  /** 当前节点下所有文本内容（递归）。 */
  textContent(): string {
    if (this.isText()) {
      return this.text;
    }
    let s = '';
    for (const c of this.children) {
      s += c.textContent();
    }
    return s;
  }
}

export class XmlLite {

  /** 解析 XML 文本，返回 #document 根节点；无任何元素时返回 null。 */
  static parse(xml: string): XmlNode | null {
    if (xml === undefined || xml === null || xml.length === 0) {
      return null;
    }
    const doc = new XmlNode('#document');
    const stack: XmlNode[] = [doc];
    const n = xml.length;
    let i = 0;
    let hasElement = false;

    while (i < n) {
      const lt = xml.indexOf('<', i);
      if (lt < 0) {
        XmlLite.appendText(stack[stack.length - 1], xml.substring(i));
        break;
      }
      if (lt > i) {
        XmlLite.appendText(stack[stack.length - 1], xml.substring(i, lt));
      }

      if (xml.startsWith('<!--', lt)) {
        const end = xml.indexOf('-->', lt + 4);
        i = end < 0 ? n : end + 3;
        continue;
      }
      if (xml.startsWith('<![CDATA[', lt)) {
        const end = xml.indexOf(']]>', lt + 9);
        const txt = end < 0 ? xml.substring(lt + 9) : xml.substring(lt + 9, end);
        XmlLite.appendText(stack[stack.length - 1], txt);
        i = end < 0 ? n : end + 3;
        continue;
      }
      if (xml.startsWith('<?', lt)) {
        const end = xml.indexOf('?>', lt + 2);
        i = end < 0 ? n : end + 2;
        continue;
      }
      if (xml.startsWith('<!', lt)) {
        const end = xml.indexOf('>', lt + 2);
        i = end < 0 ? n : end + 1;
        continue;
      }
      if (xml.startsWith('</', lt)) {
        const gt = xml.indexOf('>', lt + 2);
        if (gt < 0) {
          break;
        }
        const endName = xml.substring(lt + 2, gt).trim();
        for (let k = stack.length - 1; k >= 1; k--) {
          if (stack[k].name === endName) {
            stack.length = k;
            break;
          }
        }
        i = gt + 1;
        continue;
      }

      const gt = XmlLite.findTagEnd(xml, lt + 1);
      if (gt < 0) {
        break;
      }
      let raw = xml.substring(lt + 1, gt);
      let selfClosing = false;
      if (raw.endsWith('/')) {
        selfClosing = true;
        raw = raw.substring(0, raw.length - 1);
      }
      raw = raw.trim();
      const sp = XmlLite.firstSpace(raw);
      const tagName = sp < 0 ? raw : raw.substring(0, sp);
      if (tagName.length > 0) {
        hasElement = true;
        const node = new XmlNode(tagName);
        if (sp >= 0) {
          XmlLite.parseAttributes(raw.substring(sp + 1), node);
        }
        stack[stack.length - 1].children.push(node);
        if (!selfClosing) {
          stack.push(node);
        }
      }
      i = gt + 1;
    }

    return hasElement ? doc : null;
  }

  private static findTagEnd(xml: string, from: number): number {
    let quote = '';
    for (let i = from; i < xml.length; i++) {
      const ch = xml.charAt(i);
      if (quote !== '') {
        if (ch === quote) {
          quote = '';
        }
        continue;
      }
      if (ch === '"' || ch === '\'') {
        quote = ch;
        continue;
      }
      if (ch === '>') {
        return i;
      }
    }
    return -1;
  }

  private static firstSpace(raw: string): number {
    for (let i = 0; i < raw.length; i++) {
      const ch = raw.charAt(i);
      if (ch === ' ' || ch === '\n' || ch === '\r' || ch === '\t') {
        return i;
      }
    }
    return -1;
  }

  private static parseAttributes(raw: string, node: XmlNode): void {
    const re = /([A-Za-z_][-A-Za-z0-9_.:]*)\s*=\s*("([^"]*)"|'([^']*)')/g;
    let m: RegExpExecArray | null = re.exec(raw);
    while (m !== null) {
      let value = m[3];
      if (value === undefined) {
        value = m[4];
      }
      if (value === undefined) {
        value = '';
      }
      node.attrs.set(m[1], XmlLite.decode(value));
      m = re.exec(raw);
    }
  }

  private static appendText(parent: XmlNode, raw: string): void {
    if (raw === undefined || raw === null || raw.length === 0) {
      return;
    }
    parent.children.push(XmlNode.textNode(XmlLite.decode(raw)));
  }

  /** XML 实体解码（&amp; / &lt; / &#65; / &#x4e2d; …）。 */
  static decode(s: string): string {
    if (s.indexOf('&') < 0) {
      return s;
    }
    let out = '';
    let i = 0;
    while (i < s.length) {
      const amp = s.indexOf('&', i);
      if (amp < 0) {
        out += s.substring(i);
        break;
      }
      out += s.substring(i, amp);
      const semi = s.indexOf(';', amp + 1);
      if (semi < 0 || semi - amp > 10) {
        out += '&';
        i = amp + 1;
        continue;
      }
      out += XmlLite.decodeEntity(s.substring(amp + 1, semi));
      i = semi + 1;
    }
    return out;
  }

  private static decodeEntity(ent: string): string {
    if (ent === 'amp') {
      return '&';
    }
    if (ent === 'lt') {
      return '<';
    }
    if (ent === 'gt') {
      return '>';
    }
    if (ent === 'quot') {
      return '"';
    }
    if (ent === 'apos') {
      return '\'';
    }
    if (ent === 'nbsp') {
      return '\u00A0';
    }
    if (ent.startsWith('#x') || ent.startsWith('#X')) {
      const code = parseInt(ent.substring(2), 16);
      if (!isNaN(code)) {
        return String.fromCharCode(code);
      }
    } else if (ent.startsWith('#')) {
      const code = parseInt(ent.substring(1), 10);
      if (!isNaN(code)) {
        return String.fromCharCode(code);
      }
    }
    return '&' + ent + ';';
  }
}
