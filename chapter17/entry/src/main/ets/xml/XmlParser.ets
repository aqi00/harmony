import { util } from '@kit.ArkTS';
import { FileUtil } from './FileUtil';
import { XmlAttr, XmlNode } from './XmlNode';

/** XML 解析结果（对应 koodo-reader 中 DOMParser 产出的 document 及其统计信息）。 */
export interface XmlParseResult {
  /** 文档根元素（不含 #document 包装层） */
  root: XmlNode;
  /** 解码后的原始 XML 文本，供「源码视图」直接展示 */
  text: string;
  /** 实际使用的编码，小写，如 utf-8 / gb18030 */
  encoding: string;
  /** XML 声明，如 <?xml version="1.0" encoding="UTF-8"?>；无声明时为空串 */
  declaration: string;
  /** DOCTYPE 声明；无则空串 */
  doctype: string;
  elementCount: number;
  attributeCount: number;
  textCount: number;
  maxDepth: number;
  byteSize: number;
}

/** 统计累加器（ArkTS 不允许无类型对象字面量，用类承载）。 */
class XmlStats {
  elements: number = 0;
  attributes: number = 0;
  texts: number = 0;
  maxDepth: number = 0;
}

/**
 * 轻量 XML 解析器（DOM 风格）。
 *
 * 参考 koodo-reader 的解析路径：
 *  - 单文件 XML/XHTML：kookit 的 `HtmlRender.parse()` → `makeHtmlBook()` → `DOMParser.parseFromString(...)`
 *  - 容器内部 XML：kookit 的 `EPUB.#parseXML()` → `DOMParser.parseFromString(str, "application/xml")`
 * 两者都是「先把整份文档建成 DOM 树，再交给统一渲染层」，并保留 XML 声明、CDATA、
 * 实体与命名空间前缀。鸿蒙没有 DOMParser，这里按 XML 1.0 语法做字符级扫描建树，
 * 行为对齐 `DOMParser.parseFromString(text, "application/xml")`：
 *  - 严格匹配开始/结束标签，不匹配直接报错（带行列号），不做容错猜测
 *  - 支持 `<?xml ... ?>`、`<!-- -->`、`<![CDATA[]]>`、`<!DOCTYPE>`、自闭合标签
 *  - 支持五个预定义实体与数字实体（&#nn; / &#xnn;），属性值统一做实体解码
 */
export class XmlParser {

  /** 解析 XML 文件（沙箱路径或 picker 返回的 URI 均可）。 */
  static parseFile(pathOrUri: string): XmlParseResult {
    const bytes = FileUtil.readBytes(pathOrUri);
    const encoding = XmlParser.detectEncoding(bytes);
    const text = XmlParser.decode(bytes, encoding);
    return XmlParser.parseText(text, encoding, bytes.length);
  }

  /** 解析 XML 文本（已解码）。 */
  static parseText(text: string, encoding: string = 'utf-8', byteSize: number = 0): XmlParseResult {
    const document = XmlNode.element('#document');
    const stack: XmlNode[] = [document];
    const length = text.length;

    let declaration = '';
    let doctype = '';
    let index = 0;

    while (index < length) {
      const lt = text.indexOf('<', index);
      if (lt < 0) {
        XmlParser.appendText(stack, text.substring(index), false);
        index = length;
        break;
      }
      if (lt > index) {
        XmlParser.appendText(stack, text.substring(index, lt), false);
      }
      if (lt + 1 >= length) {
        throw XmlParser.buildError(text, lt, '文档在 "<" 处意外结束');
      }

      const next = text.charAt(lt + 1);

      // 处理指令 / XML 声明
      if (next === '?') {
        const end = text.indexOf('?>', lt + 2);
        if (end < 0) {
          throw XmlParser.buildError(text, lt, '处理指令缺少 "?>"');
        }
        const raw = text.substring(lt + 2, end).trim();
        if (declaration === '' && raw.indexOf('xml') === 0 &&
          (raw.length === 3 || XmlParser.isSpace(raw.charAt(3)))) {
          declaration = '<?' + raw + '?>';
        }
        index = end + 2;
        continue;
      }

      // 注释 / CDATA / DOCTYPE
      if (next === '!') {
        if (text.indexOf('<!--', lt) === lt) {
          const end = text.indexOf('-->', lt + 4);
          if (end < 0) {
            throw XmlParser.buildError(text, lt, '注释缺少 "-->"');
          }
          index = end + 3;
          continue;
        }
        if (text.indexOf('<![CDATA[', lt) === lt) {
          const end = text.indexOf(']]>', lt + 9);
          if (end < 0) {
            throw XmlParser.buildError(text, lt, 'CDATA 段缺少 "]]>"');
          }
          XmlParser.appendText(stack, text.substring(lt + 9, end), true);
          index = end + 3;
          continue;
        }
        // DOCTYPE 或其它 <!...> 声明，跳过（内部子集可能含 []）
        let p = lt + 2;
        let bracket = 0;
        while (p < length) {
          const ch = text.charAt(p);
          if (ch === '[') {
            bracket++;
          } else if (ch === ']') {
            bracket--;
          } else if (ch === '>' && bracket <= 0) {
            break;
          }
          p++;
        }
        if (p >= length) {
          throw XmlParser.buildError(text, lt, '声明缺少 ">"');
        }
        const raw = text.substring(lt, p + 1);
        if (doctype === '' && raw.indexOf('<!DOCTYPE') === 0) {
          doctype = raw;
        }
        index = p + 1;
        continue;
      }

      // 结束标签
      if (next === '/') {
        const end = text.indexOf('>', lt + 2);
        if (end < 0) {
          throw XmlParser.buildError(text, lt, '结束标签缺少 ">"');
        }
        const endName = text.substring(lt + 2, end).trim();
        if (stack.length <= 1) {
          throw XmlParser.buildError(text, lt, '出现多余的结束标签 </' + endName + '>');
        }
        const current = stack[stack.length - 1];
        if (!XmlNode.sameName(current.name, endName)) {
          throw XmlParser.buildError(text, lt,
            '结束标签 </' + endName + '> 与开始标签 <' + current.name + '> 不匹配');
        }
        stack.pop();
        index = end + 1;
        continue;
      }

      // 开始标签
      index = XmlParser.parseStartTag(text, lt, stack);
    }

    if (stack.length > 1) {
      const unclosed = stack[stack.length - 1];
      throw new Error('XML 解析失败：元素 <' + unclosed.name + '> 未闭合');
    }

    const roots = document.elements();
    if (roots.length === 0) {
      throw new Error('XML 解析失败：文档中没有根元素');
    }

    const stats = new XmlStats();
    XmlParser.collectStats(document, 0, stats);

    return {
      root: roots[0],
      text: text,
      encoding: encoding,
      declaration: declaration,
      doctype: doctype,
      elementCount: stats.elements,
      attributeCount: stats.attributes,
      textCount: stats.texts,
      maxDepth: stats.maxDepth,
      byteSize: byteSize
    };
  }

  /** 扫描一个开始标签（含属性与自闭合判定），返回下一个待处理位置。 */
  private static parseStartTag(text: string, start: number, stack: XmlNode[]): number {
    const length = text.length;
    let p = start + 1;
    const nameStart = p;
    while (p < length && !XmlParser.isNameStop(text.charAt(p))) {
      p++;
    }
    const name = text.substring(nameStart, p);
    if (name === '') {
      throw XmlParser.buildError(text, start, '标签名为空');
    }

    const node = XmlNode.element(name);
    let selfClosing = false;
    let closed = false;

    while (p < length) {
      const iterStart = p;
      while (p < length && XmlParser.isSpace(text.charAt(p))) {
        p++;
      }
      if (p >= length) {
        break;
      }
      const ch = text.charAt(p);
      if (ch === '>') {
        p++;
        closed = true;
        break;
      }
      if (ch === '/') {
        if (text.charAt(p + 1) === '>') {
          selfClosing = true;
          p += 2;
          closed = true;
          break;
        }
        p++;
        continue;
      }

      // 属性名
      const attrStart = p;
      while (p < length) {
        const c = text.charAt(p);
        if (XmlParser.isSpace(c) || c === '=' || c === '>' || c === '/' || c === '<') {
          break;
        }
        p++;
      }
      const attrName = text.substring(attrStart, p);
      if (attrName === '') {
        throw XmlParser.buildError(text, iterStart, '无法识别的标签内容');
      }
      while (p < length && XmlParser.isSpace(text.charAt(p))) {
        p++;
      }
      if (p >= length) {
        break;
      }
      if (text.charAt(p) !== '=') {
        // XML 规范要求属性必须有值；这里按空值记录，保证不中断解析
        node.attrs.push(new XmlAttr(attrName, ''));
        continue;
      }
      p++; // 跳过 '='
      while (p < length && XmlParser.isSpace(text.charAt(p))) {
        p++;
      }
      if (p >= length) {
        break;
      }
      const quote = text.charAt(p);
      if (quote !== '"' && quote !== '\'') {
        throw XmlParser.buildError(text, p, '属性 ' + attrName + ' 的值缺少引号');
      }
      p++;
      const valueEnd = text.indexOf(quote, p);
      if (valueEnd < 0) {
        throw XmlParser.buildError(text, p, '属性 ' + attrName + ' 的值缺少结束引号');
      }
      const rawValue = text.substring(p, valueEnd);
      p = valueEnd + 1;
      node.attrs.push(new XmlAttr(attrName, XmlParser.decodeEntities(rawValue)));
    }

    if (!closed) {
      throw XmlParser.buildError(text, start, '开始标签 <' + name + '> 未正确结束');
    }

    stack[stack.length - 1].children.push(node);
    node.selfClosing = selfClosing;
    if (!selfClosing) {
      stack.push(node);
    }
    return p;
  }

  /** 追加文本节点，相邻同类文本自动合并。 */
  private static appendText(stack: XmlNode[], raw: string, cdata: boolean): void {
    if (raw === '') {
      return;
    }
    const parent = stack[stack.length - 1];
    const value = cdata ? raw : XmlParser.decodeEntities(raw);
    if (parent.children.length > 0) {
      const last = parent.children[parent.children.length - 1];
      if (last.isText && last.isCdata === cdata) {
        last.text += value;
        return;
      }
    }
    parent.children.push(XmlNode.textNode(value, cdata));
  }

  /** 递归统计元素/属性/文本数量与最大深度（#document 记为第 0 层）。 */
  private static collectStats(node: XmlNode, depth: number, stats: XmlStats): void {
    for (const item of node.children) {
      if (item.isText) {
        if (XmlNode.collapse(item.text) !== '') {
          stats.texts++;
        }
        continue;
      }
      stats.elements++;
      stats.attributes += item.attrs.length;
      if (depth + 1 > stats.maxDepth) {
        stats.maxDepth = depth + 1;
      }
      XmlParser.collectStats(item, depth + 1, stats);
    }
  }

  /** 探测编码：BOM → UTF-16 特征字节 → XML 声明里的 encoding。 */
  private static detectEncoding(bytes: Uint8Array): string {
    if (bytes.length >= 3 && bytes[0] === 0xEF && bytes[1] === 0xBB && bytes[2] === 0xBF) {
      return 'utf-8';
    }
    if (bytes.length >= 2) {
      if (bytes[0] === 0xFF && bytes[1] === 0xFE) {
        return 'utf-16le';
      }
      if (bytes[0] === 0xFE && bytes[1] === 0xFF) {
        return 'utf-16be';
      }
      if (bytes[0] === 0x3C && bytes[1] === 0x00) {
        return 'utf-16le';
      }
      if (bytes[0] === 0x00 && bytes[1] === 0x3C) {
        return 'utf-16be';
      }
    }

    const headLength = Math.min(bytes.length, 256);
    const head = new Uint8Array(headLength);
    for (let i = 0; i < headLength; i++) {
      head[i] = bytes[i];
    }
    let headText = '';
    try {
      headText = util.TextDecoder.create('utf-8').decodeToString(head);
    } catch (e) {
      return 'utf-8';
    }
    const match = headText.match(/<\?xml[^>]*encoding\s*=\s*["']([A-Za-z0-9._-]+)["']/);
    if (match === null) {
      return 'utf-8';
    }
    const name = match[1].toLowerCase();
    if (name === 'utf8' || name === 'utf-8' || name === 'us-ascii' || name === 'ascii') {
      return 'utf-8';
    }
    if (name === 'gb2312' || name === 'gbk') {
      return 'gb18030';
    }
    return name;
  }

  /** 按探测到的编码解码，失败时回落 UTF-8；去掉 BOM。 */
  private static decode(bytes: Uint8Array, encoding: string): string {
    let text = '';
    try {
      text = util.TextDecoder.create(encoding).decodeToString(bytes);
    } catch (e) {
      console.info('XmlParser.decode fallback utf-8: ' + String(e));
      text = util.TextDecoder.create('utf-8').decodeToString(bytes);
    }
    if (text.length > 0 && text.charCodeAt(0) === 0xFEFF) {
      text = text.substring(1);
    }
    return text;
  }

  /** 实体解码：五个预定义实体 + 十进制/十六进制数字实体。 */
  static decodeEntities(value: string): string {
    if (value.indexOf('&') < 0) {
      return value;
    }
    return value.replace(/&(#[xX][0-9A-Fa-f]+|#[0-9]+|[A-Za-z][A-Za-z0-9]*);/g,
      (match: string, body: string): string => {
        if (body.charAt(0) === '#') {
          const hex = body.charAt(1) === 'x' || body.charAt(1) === 'X';
          const digits = hex ? body.substring(2) : body.substring(1);
          const code = parseInt(digits, hex ? 16 : 10);
          if (!Number.isFinite(code) || code <= 0 || code > 0x10FFFF) {
            return match;
          }
          try {
            return String.fromCodePoint(code);
          } catch (e) {
            return match;
          }
        }
        if (body === 'amp') {
          return '&';
        }
        if (body === 'lt') {
          return '<';
        }
        if (body === 'gt') {
          return '>';
        }
        if (body === 'quot') {
          return '"';
        }
        if (body === 'apos') {
          return '\'';
        }
        return match;
      });
  }

  private static isSpace(ch: string): boolean {
    return ch === ' ' || ch === '\t' || ch === '\n' || ch === '\r';
  }

  private static isNameStop(ch: string): boolean {
    return XmlParser.isSpace(ch) || ch === '/' || ch === '>' || ch === '<';
  }

  /** 构造带行列号的错误信息（与 DOMParser 的 parsererror 定位习惯一致）。 */
  private static buildError(text: string, index: number, message: string): Error {
    let line = 1;
    let column = 1;
    const limit = Math.min(index, text.length);
    for (let i = 0; i < limit; i++) {
      if (text.charCodeAt(i) === 10) {
        line++;
        column = 1;
      } else {
        column++;
      }
    }
    return new Error('XML 解析失败（第 ' + line + ' 行第 ' + column + ' 列）：' + message);
  }
}
