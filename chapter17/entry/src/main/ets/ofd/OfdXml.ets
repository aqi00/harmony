import { xml } from '@kit.ArkTS';
import { FileUtil } from './FileUtil';

export class OfdXmlNode {
  name: string = '';
  attrs: Map<string, string> = new Map<string, string>();
  children: OfdXmlNode[] = [];
  text: string = '';

  attr(name: string, fallback: string = ''): string {
    const value = this.attrs.get(name);
    return value === undefined ? fallback : value;
  }

  numberAttr(name: string, fallback: number = 0): number {
    return OfdXmlNode.number(this.attr(name), fallback);
  }

  child(name: string): OfdXmlNode | null {
    for (const item of this.children) {
      if (OfdXmlNode.sameName(item.name, name)) {
        return item;
      }
    }
    return null;
  }

  childrenNamed(name: string): OfdXmlNode[] {
    const result: OfdXmlNode[] = [];
    for (const item of this.children) {
      if (OfdXmlNode.sameName(item.name, name)) {
        result.push(item);
      }
    }
    return result;
  }

  childText(name: string, fallback: string = ''): string {
    const node = this.child(name);
    return node === null ? fallback : node.text.trim();
  }

  static sameName(actual: string, expected: string): boolean {
    return actual === expected || actual.endsWith(':' + expected);
  }

  static number(value: string, fallback: number = 0): number {
    const trimmed = value.trim();
    if (trimmed === '') {
      return fallback;
    }
    const parsed = Number(trimmed);
    return Number.isFinite(parsed) ? parsed : fallback;
  }

  static numbers(value: string): number[] {
    const result: number[] = [];
    const parts = value.trim().split(/\s+/);
    for (const part of parts) {
      if (part !== '') {
        const parsed = Number(part);
        if (Number.isFinite(parsed)) {
          result.push(parsed);
        }
      }
    }
    return result;
  }
}

export class OfdXmlParser {
  static parseFile(path: string): OfdXmlNode {
    const bytes = FileUtil.readBytes(path);
    const buffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
    const document = new OfdXmlNode();
    document.name = '#document';
    const stack: OfdXmlNode[] = [document];
    let currentAttrs = document.attrs;

    const options: xml.ParseOptions = {
      supportDoctype: false,
      ignoreNameSpace: true,
      tokenValueCallbackFunction: (eventType: xml.EventType, value: xml.ParseInfo): boolean => {
        if (eventType === xml.EventType.START_TAG) {
          const node = new OfdXmlNode();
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

    new xml.XmlPullParser(buffer, 'utf-8').parseXml(options);
    if (document.children.length === 0) {
      throw new Error('XML 文档为空：' + path);
    }
    return document.children[0];
  }
}
