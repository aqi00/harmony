/**
 * 轻量 XML DOM 解析器（Visio VSDX 包内的 XML 使用默认命名空间，结构简单）。
 * 鸿蒙 @ohos.xml 的 XmlPullParser 仅提供回调式 API，无法随机访问节点，
 * 因此这里实现一个字符扫描式解析器，生成可随机访问的简单 DOM 树。
 */
export class XmlNode {
  name: string = '';
  attrs: Map<string, string> = new Map<string, string>();
  children: XmlNode[] = [];
  text: string = '';

  get(name: string): string {
    const v = this.attrs.get(name);
    return v === undefined ? '' : v;
  }

  has(name: string): boolean {
    return this.attrs.has(name);
  }

  child(name: string): XmlNode | null {
    for (let i = 0; i < this.children.length; i++) {
      if (this.children[i].name === name) {
        return this.children[i];
      }
    }
    return null;
  }

  childrenNamed(name: string): XmlNode[] {
    const out: XmlNode[] = [];
    for (let i = 0; i < this.children.length; i++) {
      if (this.children[i].name === name) {
        out.push(this.children[i]);
      }
    }
    return out;
  }

  /** 递归查找第一个指定名字的子孙节点。 */
  find(name: string): XmlNode | null {
    if (this.name === name) {
      return this;
    }
    for (let i = 0; i < this.children.length; i++) {
      const r = this.children[i].find(name);
      if (r !== null) {
        return r;
      }
    }
    return null;
  }

  /** 拼接自身及全部子孙的文本内容。 */
  fullText(): string {
    let s = this.text;
    for (let i = 0; i < this.children.length; i++) {
      s += this.children[i].fullText();
    }
    return s;
  }
}

export class XmlParser {
  private src: string = '';
  private pos: number = 0;

  static parse(src: string): XmlNode | null {
    const p = new XmlParser();
    p.src = src;
    if (p.src.length === 0) {
      return null;
    }
    // 跳过 BOM
    if (p.pos < p.src.length && p.src.charCodeAt(p.pos) === 0xFEFF) {
      p.pos++;
    }
    const root = new XmlNode();
    root.name = '#document';
    p.parseChildren(root, 0);
    // 返回真正的根元素（XML 声明/注释之外的第一个标签）
    if (root.children.length > 0) {
      return root.children[0];
    }
    return null;
  }

  private parseChildren(parent: XmlNode, depth: number): void {
    if (depth > 256) {
      return;
    }
    while (this.pos < this.src.length) {
      const lt = this.src.indexOf('<', this.pos);
      if (lt < 0) {
        const t = this.decodeText(this.src.substring(this.pos));
        if (t.length > 0) {
          parent.text += t;
        }
        this.pos = this.src.length;
        return;
      }
      if (lt > this.pos) {
        const t = this.decodeText(this.src.substring(this.pos, lt));
        if (t.length > 0) {
          parent.text += t;
        }
        this.pos = lt;
      }
      if (this.src.startsWith('<!--', this.pos)) {
        const end = this.src.indexOf('-->', this.pos + 4);
        this.pos = end < 0 ? this.src.length : end + 3;
        continue;
      }
      if (this.src.startsWith('<![CDATA[', this.pos)) {
        const end = this.src.indexOf(']]>', this.pos + 9);
        const endIdx = end < 0 ? this.src.length : end;
        parent.text += this.src.substring(this.pos + 9, endIdx);
        this.pos = end < 0 ? this.src.length : end + 3;
        continue;
      }
      if (this.src.startsWith('<?', this.pos)) {
        const end = this.src.indexOf('?>', this.pos + 2);
        this.pos = end < 0 ? this.src.length : end + 2;
        continue;
      }
      if (this.src.startsWith('<!', this.pos)) {
        const end = this.src.indexOf('>', this.pos + 2);
        this.pos = end < 0 ? this.src.length : end + 1;
        continue;
      }
      if (this.src.startsWith('</', this.pos)) {
        const end = this.src.indexOf('>', this.pos + 2);
        this.pos = end < 0 ? this.src.length : end + 1;
        return;
      }
      // 开始标签
      const tagEnd = this.findTagEnd(this.pos + 1);
      if (tagEnd < 0) {
        this.pos = this.src.length;
        return;
      }
      const inner = this.src.substring(this.pos + 1, tagEnd);
      this.pos = tagEnd + 1;
      const selfClosing = inner.endsWith('/');
      const body = selfClosing ? inner.substring(0, inner.length - 1) : inner;
      const node = this.parseTag(body);
      parent.children.push(node);
      if (!selfClosing) {
        this.parseChildren(node, depth + 1);
      }
    }
  }

  /** 查找标签结束的 '>'，跳过引号内的内容。 */
  private findTagEnd(from: number): number {
    let quote = '';
    for (let i = from; i < this.src.length; i++) {
      const c = this.src.charAt(i);
      if (quote.length > 0) {
        if (c === quote) {
          quote = '';
        }
      } else if (c === '"' || c === '\'') {
        quote = c;
      } else if (c === '>') {
        return i;
      }
    }
    return -1;
  }

  private parseTag(body: string): XmlNode {
    const node = new XmlNode();
    let i = 0;
    while (i < body.length && !this.isSpace(body.charAt(i))) {
      i++;
    }
    let rawName = body.substring(0, i);
    const colon = rawName.indexOf(':');
    if (colon >= 0) {
      rawName = rawName.substring(colon + 1);
    }
    node.name = rawName;
    while (i < body.length) {
      while (i < body.length && this.isSpace(body.charAt(i))) {
        i++;
      }
      if (i >= body.length) {
        break;
      }
      const nameStart = i;
      while (i < body.length && body.charAt(i) !== '=' && !this.isSpace(body.charAt(i))) {
        i++;
      }
      const attrName = body.substring(nameStart, i);
      while (i < body.length && this.isSpace(body.charAt(i))) {
        i++;
      }
      if (i < body.length && body.charAt(i) === '=') {
        i++;
        while (i < body.length && this.isSpace(body.charAt(i))) {
          i++;
        }
        let value = '';
        if (i < body.length && (body.charAt(i) === '"' || body.charAt(i) === '\'')) {
          const quote = body.charAt(i);
          i++;
          const valStart = i;
          while (i < body.length && body.charAt(i) !== quote) {
            i++;
          }
          value = body.substring(valStart, i);
          i++;
        } else {
          const valStart = i;
          while (i < body.length && !this.isSpace(body.charAt(i))) {
            i++;
          }
          value = body.substring(valStart, i);
        }
        const decoded = this.decodeText(value);
        node.attrs.set(attrName, decoded);
        const c = attrName.indexOf(':');
        if (c >= 0) {
          node.attrs.set(attrName.substring(c + 1), decoded);
        }
      } else if (attrName.length > 0) {
        node.attrs.set(attrName, '');
      }
    }
    return node;
  }

  private decodeText(s: string): string {
    if (s.indexOf('&') < 0) {
      return s;
    }
    let out = '';
    let i = 0;
    while (i < s.length) {
      const c = s.charAt(i);
      if (c !== '&') {
        out += c;
        i++;
        continue;
      }
      const semi = s.indexOf(';', i + 1);
      if (semi < 0) {
        out += c;
        i++;
        continue;
      }
      const ent = s.substring(i + 1, semi);
      let rep = '';
      if (ent === 'amp') {
        rep = '&';
      } else if (ent === 'lt') {
        rep = '<';
      } else if (ent === 'gt') {
        rep = '>';
      } else if (ent === 'quot') {
        rep = '"';
      } else if (ent === 'apos') {
        rep = '\'';
      } else if (ent.startsWith('#x') || ent.startsWith('#X')) {
        const code = parseInt(ent.substring(2), 16);
        rep = isNaN(code) ? '' : String.fromCharCode(code);
      } else if (ent.startsWith('#')) {
        const code = parseInt(ent.substring(1), 10);
        rep = isNaN(code) ? '' : String.fromCharCode(code);
      } else {
        out += '&' + ent + ';';
        i = semi + 1;
        continue;
      }
      out += rep;
      i = semi + 1;
    }
    return out;
  }

  private isSpace(c: string): boolean {
    return c === ' ' || c === '\t' || c === '\n' || c === '\r';
  }
}
