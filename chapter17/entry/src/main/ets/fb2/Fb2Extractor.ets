import { xml } from '@kit.ArkTS';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Fb2Meta, Fb2Title } from './Fb2Meta';

const DIVIDER = '~@~';

/**
 * 轻量 XML 节点树。
 * 鸿蒙 @ohos.xml 的 XmlPullParser 只提供回调式解析（无游标式 next()），
 * 因此先把 XML 解析成节点树，再做元数据 / 目录 / 正文遍历。
 */
export class Fb2XmlNode {
  name: string = '';
  attrs: Map<string, string> = new Map<string, string>();
  children: Fb2XmlNode[] = [];
  text: string = '';

  /** 读取属性，忽略命名空间前缀（ignoreNameSpace=true 时 xlink:href -> href）。 */
  getAttr(key: string): string {
    const v: string | undefined = this.attrs.get(key);
    if (v === undefined) {
      return '';
    }
    return v;
  }

  /** 第一个同名直接子节点。 */
  child(name: string): Fb2XmlNode | null {
    for (const c of this.children) {
      if (c.name === name) {
        return c;
      }
    }
    return null;
  }

  /** 所有同名直接子节点。 */
  childrenNamed(name: string): Fb2XmlNode[] {
    const out: Fb2XmlNode[] = [];
    for (const c of this.children) {
      if (c.name === name) {
        out.push(c);
      }
    }
    return out;
  }

  /** 深度优先查找第一个同名后代节点（含自身子节点）。 */
  find(name: string): Fb2XmlNode | null {
    for (const c of this.children) {
      if (c.name === name) {
        return c;
      }
      const r: Fb2XmlNode | null = c.find(name);
      if (r !== null) {
        return r;
      }
    }
    return null;
  }

  /** 深度优先收集所有同名后代节点。 */
  findAll(name: string, out: Fb2XmlNode[]): void {
    for (const c of this.children) {
      if (c.name === name) {
        out.push(c);
      }
      c.findAll(name, out);
    }
  }

  /** 节点自身及其所有后代的文本。 */
  deepText(): string {
    let s: string = this.text;
    for (const c of this.children) {
      s += ' ' + c.deepText();
    }
    return s;
  }
}

/**
 * FB2 文件解析器 —— 移植自 Android Fb2Extractor.java。
 */
export class Fb2Extractor {

  /**
   * 把整个文件读成 ArrayBuffer（XmlPullParser 只接受 ArrayBuffer / DataView）。
   */
  static readArrayBuffer(filePath: string): ArrayBuffer | null {
    try {
      const size: number = fileIo.statSync(filePath).size;
      if (size <= 0) {
        return null;
      }
      const buffer = new ArrayBuffer(size);
      const file = fileIo.openSync(filePath, fileIo.OpenMode.READ_ONLY);
      try {
        fileIo.readSync(file.fd, buffer, { offset: 0, length: size });
      } finally {
        fileIo.closeSync(file);
      }
      return buffer;
    } catch (e) {
      const err = e as BusinessError;
      console.info('Fb2Extractor.readArrayBuffer failed: ' + err.message);
      return null;
    }
  }

  /**
   * 解析 XML 为节点树。失败返回 null。
   */
  static parseTree(filePath: string): Fb2XmlNode | null {
    const buffer: ArrayBuffer | null = Fb2Extractor.readArrayBuffer(filePath);
    if (buffer === null) {
      return null;
    }

    const root = new Fb2XmlNode();
    root.name = '#document';
    const stack: Fb2XmlNode[] = [root];
    // 当前正在接收属性回调的节点属性表
    let currentAttrs: Map<string, string> = root.attrs;

    const options: xml.ParseOptions = {
      supportDoctype: false,
      ignoreNameSpace: true,
      tokenValueCallbackFunction: (eventType: xml.EventType, value: xml.ParseInfo): boolean => {
        if (eventType === xml.EventType.START_TAG) {
          const node = new Fb2XmlNode();
          node.name = value.getName();
          stack[stack.length - 1].children.push(node);
          stack.push(node);
          currentAttrs = node.attrs;
        } else if (eventType === xml.EventType.END_TAG) {
          if (stack.length > 1) {
            stack.pop();
          }
          currentAttrs = stack[stack.length - 1].attrs;
        } else if (eventType === xml.EventType.TEXT || eventType === xml.EventType.CDSECT) {
          stack[stack.length - 1].text += value.getText();
        }
        return true;
      },
      attributeValueCallbackFunction: (name: string, value: string): boolean => {
        currentAttrs.set(name, value);
        return true;
      }
    };

    try {
      const parser = new xml.XmlPullParser(buffer, 'utf-8');
      parser.parseXml(options);
    } catch (e) {
      const err = e as BusinessError;
      console.info('Fb2Extractor.parseTree failed: ' + err.message);
    }
    return root;
  }

  /**
   * 读取文件头部声明的编码（保留原 Android 逻辑）。
   */
  static findHeaderEncoding(path: string): string {
    const defaultEncoding = 'utf-8';
    try {
      const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      let header = '';
      try {
        const head = new ArrayBuffer(200);
        const readLen: number = fileIo.readSync(file.fd, head, { offset: 0, length: 200 });
        const bytes = new Uint8Array(head, 0, readLen);
        for (let i = 0; i < bytes.length; i++) {
          header += String.fromCharCode(bytes[i]);
        }
      } finally {
        fileIo.closeSync(file);
      }
      const lower: string = header.toLowerCase();
      if (lower.indexOf('windows-1251') >= 0) {
        return 'cp1251';
      } else if (lower.indexOf('windows-1252') >= 0) {
        return 'cp1252';
      }
    } catch (e) {
      const err = e as BusinessError;
      console.info('Fb2Extractor.findHeaderEncoding failed: ' + err.message);
    }
    return defaultEncoding;
  }

  /**
   * 解析书籍元信息：书名、作者、流派、系列、语言、出版信息等。
   */
  static getBookMetaInformation(path: string): Fb2Meta {
    const meta = new Fb2Meta();
    const root: Fb2XmlNode | null = Fb2Extractor.parseTree(path);
    if (root === null) {
      return meta;
    }

    const titleInfo: Fb2XmlNode | null = root.find('title-info');
    if (titleInfo === null) {
      return meta;
    }

    const bookTitleNode = titleInfo.child('book-title');
    if (bookTitleNode !== null) {
      meta.title = meta.updateString(bookTitleNode.deepText());
    }

    // 作者：first-name / middle-name / last-name
    const authorNames: string[] = [];
    for (const author of titleInfo.childrenNamed('author')) {
      let name = '';
      const firstNameNode = author.child('first-name');
      if (firstNameNode !== null) {
        name += firstNameNode.deepText().trim();
      }
      const middleNameNode = author.child('middle-name');
      if (middleNameNode !== null) {
        const middle = middleNameNode.deepText().trim();
        if (middle.length > 0) {
          name += (name.length > 0 ? ' ' : '') + middle;
        }
      }
      const lastNameNode = author.child('last-name');
      if (lastNameNode !== null) {
        const last = lastNameNode.deepText().trim();
        if (last.length > 0) {
          name += (name.length > 0 ? ' ' : '') + last;
        }
      }
      if (name.length > 0) {
        authorNames.push(name);
      }
    }
    meta.author = meta.updateString(authorNames.join(', '));

    // 流派（可多个）
    const genres: string[] = [];
    for (const genreNode of titleInfo.childrenNamed('genre')) {
      const g = genreNode.deepText().trim();
      if (g.length > 0) {
        genres.push(g);
      }
    }
    meta.genre = meta.updateString(genres.join(','));

    const langNode = titleInfo.child('lang');
    if (langNode !== null) {
      meta.lang = meta.updateString(langNode.deepText());
    }
    const keywordsNode = titleInfo.child('keywords');
    if (keywordsNode !== null) {
      meta.keywords = meta.updateString(keywordsNode.deepText());
    }

    // 系列：<sequence name="xxx" number="n"/>
    const sequenceNode = titleInfo.child('sequence');
    if (sequenceNode !== null) {
      meta.sequence = meta.updateString(sequenceNode.getAttr('name'));
      const numberStr: string = sequenceNode.getAttr('number');
      if (numberStr.length > 0 && numberStr !== '0' && numberStr !== '00') {
        const n: number = parseInt(numberStr);
        if (!isNaN(n)) {
          meta.sIndex = n;
        }
      }
    }

    // 出版信息
    const publishInfo: Fb2XmlNode | null = root.find('publish-info');
    if (publishInfo !== null) {
      const yearNode = publishInfo.child('year');
      if (yearNode !== null) {
        meta.year = meta.updateString(yearNode.deepText());
      }
      const publisherNode = publishInfo.child('publisher');
      if (publisherNode !== null) {
        meta.publisher = meta.updateString(publisherNode.deepText());
      }
      const isbnNode = publishInfo.child('isbn');
      if (isbnNode !== null) {
        meta.isbn = meta.updateString(isbnNode.deepText());
      }
    }

    const annotationNode: Fb2XmlNode | null = root.find('annotation');
    if (annotationNode !== null) {
      meta.annotation = meta.updateString(annotationNode.deepText());
    }

    return meta;
  }

  /**
   * 获取书籍简介（annotation）。
   */
  static getBookOverview(path: string): string {
    const root: Fb2XmlNode | null = Fb2Extractor.parseTree(path);
    if (root === null) {
      return '';
    }
    const annotationNode: Fb2XmlNode | null = root.find('annotation');
    if (annotationNode === null) {
      return '';
    }
    return annotationNode.deepText().replace(/\s+/g, ' ').trim();
  }

  /**
   * 获取章节目录。section 表示标题所在层级（1 表示第一级 section）。
   */
  static getFb2Titles(path: string): Fb2Title[] {
    const result: Fb2Title[] = [];
    const root: Fb2XmlNode | null = Fb2Extractor.parseTree(path);
    if (root === null) {
      return result;
    }
    const bodies: Fb2XmlNode[] = [];
    root.findAll('body', bodies);
    if (bodies.length === 0) {
      return result;
    }
    // 只处理正文（第一个 body），第二个 body 一般是注脚
    Fb2Extractor.collectTitles(bodies[0], 0, result);
    return result;
  }

  private static collectTitles(node: Fb2XmlNode, depth: number, out: Fb2Title[]): void {
    for (const child of node.children) {
      if (child.name === 'section') {
        const sectionDepth: number = depth + 1;
        const titleNode: Fb2XmlNode | null = child.child('title');
        if (titleNode !== null) {
          const text: string = titleNode.deepText().replace(/\s+/g, ' ').trim();
          if (text.length > 0) {
            const entry = new Fb2Title();
            entry.section = sectionDepth;
            entry.title = text;
            entry.raw = sectionDepth + DIVIDER + '[' + text + ']';
            out.push(entry);
          }
        }
        Fb2Extractor.collectTitles(child, sectionDepth, out);
      } else if (child.name === 'title') {
        const text: string = child.deepText().replace(/\s+/g, ' ').trim();
        if (text.length > 0 && depth === 0) {
          const entry = new Fb2Title();
          entry.section = 0;
          entry.title = text;
          entry.raw = '0' + DIVIDER + '[' + text + ']';
          out.push(entry);
        }
      }
    }
  }

  /**
   * 获取封面图片二进制数据（coverpage -> image href -> binary base64）。
   */
  static getBookCover(path: string): Uint8Array | null {
    const root: Fb2XmlNode | null = Fb2Extractor.parseTree(path);
    if (root === null) {
      return null;
    }

    const coverpage: Fb2XmlNode | null = root.find('coverpage');
    if (coverpage === null) {
      return null;
    }
    const images: Fb2XmlNode[] = [];
    coverpage.findAll('image', images);
    if (images.length === 0) {
      return null;
    }
    const imageId: string = images[0].getAttr('href').replace('#', '');
    if (imageId.length === 0) {
      return null;
    }

    const binaries: Fb2XmlNode[] = [];
    root.findAll('binary', binaries);
    for (const binary of binaries) {
      if (binary.getAttr('id') === imageId) {
        const base64Text: string = binary.deepText().replace(/\s/g, '');
        return Fb2Extractor.base64ToBytes(base64Text);
      }
    }
    return null;
  }

  /**
   * Base64 字符串转 Uint8Array。
   */
  static base64ToBytes(base64: string): Uint8Array {
    if (base64.length === 0) {
      return new Uint8Array(0);
    }
    try {
      const helper = new util.Base64Helper();
      return helper.decodeSync(base64);
    } catch (e) {
      const err = e as BusinessError;
      console.info('Base64Helper.decodeSync failed: ' + err.message);
      return Fb2Extractor.manualBase64Decode(base64);
    }
  }

  /** 手动 Base64 解码（备用方案）。 */
  static manualBase64Decode(base64: string): Uint8Array {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    const cleaned: string = base64.replace(/[^A-Za-z0-9+/=]/g, '');
    const result: number[] = [];
    let val = 0;
    let valb = -8;
    for (let i = 0; i < cleaned.length; i++) {
      const c: string = cleaned.charAt(i);
      if (c === '=') {
        break;
      }
      const idx: number = chars.indexOf(c);
      if (idx < 0) {
        continue;
      }
      val = (val << 6) + idx;
      valb += 6;
      if (valb >= 0) {
        result.push((val >> valb) & 0xFF);
        valb -= 8;
      }
    }
    return new Uint8Array(result);
  }
}
