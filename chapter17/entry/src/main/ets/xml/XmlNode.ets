/**
 * 极简 XML DOM 节点模型。
 *
 * 参考 koodo-reader（kookit）的解析思路：解析阶段只负责把整份 XML 建成 DOM 树
 * （对应浏览器里的 DOMParser 产物），目录提取、渲染等工作都基于这棵树进行，
 * 而不是边扫描边拼 HTML。这样树形视图、源码视图、路径取值可以共用同一份数据。
 */
export class XmlAttr {
  name: string;
  value: string;

  constructor(name: string, value: string) {
    this.name = name;
    this.value = value;
  }
}

export class XmlNode {
  /** 元素名，保留命名空间前缀（如 opf:item）；文本节点为 #text / #cdata */
  name: string = '';
  isText: boolean = false;
  isCdata: boolean = false;
  /** 是否为自闭合标签（<tani/>），用于树形视图保真显示 */
  selfClosing: boolean = false;
  text: string = '';
  attrs: XmlAttr[] = [];
  children: XmlNode[] = [];

  static element(name: string): XmlNode {
    const node = new XmlNode();
    node.name = name;
    return node;
  }

  static textNode(text: string, cdata: boolean): XmlNode {
    const node = new XmlNode();
    node.isText = true;
    node.isCdata = cdata;
    node.name = cdata ? '#cdata' : '#text';
    node.text = text;
    return node;
  }

  /** 按完整属性名取值，找不到返回空串。 */
  attr(name: string): string {
    for (const item of this.attrs) {
      if (item.name === name) {
        return item.value;
      }
    }
    return '';
  }

  /** 直接子元素（过滤文本节点）。 */
  elements(): XmlNode[] {
    const result: XmlNode[] = [];
    for (const item of this.children) {
      if (!item.isText) {
        result.push(item);
      }
    }
    return result;
  }

  /** 按标签名查找直接子元素，忽略命名空间前缀。 */
  child(name: string): XmlNode | null {
    for (const item of this.children) {
      if (!item.isText && XmlNode.sameName(item.name, name)) {
        return item;
      }
    }
    return null;
  }

  /** 按标签名查找所有直接子元素，忽略命名空间前缀。 */
  childrenNamed(name: string): XmlNode[] {
    const result: XmlNode[] = [];
    for (const item of this.children) {
      if (!item.isText && XmlNode.sameName(item.name, name)) {
        result.push(item);
      }
    }
    return result;
  }

  /** 直接子元素中第一个的文本内容（去首尾空白）。 */
  childText(name: string): string {
    const node = this.child(name);
    return node === null ? '' : node.textContent().trim();
  }

  /** 本节点自身及所有后代的文本拼接（对应 DOM 的 textContent）。 */
  textContent(): string {
    const parts: string[] = [];
    this.collectText(parts);
    return parts.join('');
  }

  /** 自身直接文本（不含后代元素），空白折叠后返回。 */
  ownText(): string {
    const parts: string[] = [];
    for (const item of this.children) {
      if (item.isText) {
        parts.push(item.text);
      }
    }
    return XmlNode.collapse(parts.join(''));
  }

  /** 是否含有子元素（有子元素的节点在树形视图里默认折叠展示）。 */
  hasElementChildren(): boolean {
    for (const item of this.children) {
      if (!item.isText) {
        return true;
      }
    }
    return false;
  }

  private collectText(parts: string[]): void {
    if (this.isText) {
      parts.push(this.text);
      return;
    }
    for (const item of this.children) {
      item.collectText(parts);
    }
  }

  /** 标签名比较，兼容带命名空间前缀的写法（opf:item 与 item 视为同名）。 */
  static sameName(actual: string, expected: string): boolean {
    if (actual === expected) {
      return true;
    }
    const idx = actual.lastIndexOf(':');
    return idx >= 0 && actual.substring(idx + 1) === expected;
  }

  /** 把连续空白折叠为单个空格并去掉首尾空白。 */
  static collapse(value: string): string {
    return value.replace(/\s+/g, ' ').trim();
  }
}
