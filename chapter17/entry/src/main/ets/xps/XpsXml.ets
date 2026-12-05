import { xml } from '@kit.ArkTS';
import { FileUtil } from './FileUtil';

export class XpsXmlNode {
  name: string = '';
  attrs: Map<string, string> = new Map<string, string>();
  children: XpsXmlNode[] = [];
  text: string = '';

  attr(name: string, fallback: string = ''): string {
    const value = this.attrs.get(name);
    if (value !== undefined) {
      return value;
    }
    for (const key of this.attrs.keys()) {
      if (XpsXmlNode.sameName(key, name)) {
        const localValue = this.attrs.get(key);
        return localValue === undefined ? fallback : localValue;
      }
    }
    return fallback;
  }

  numberAttr(name: string, fallback: number = 0): number {
    return XpsXmlNode.number(this.attr(name), fallback);
  }

  child(name: string): XpsXmlNode | null {
    for (const item of this.children) {
      if (XpsXmlNode.sameName(item.name, name)) {
        return item;
      }
    }
    return null;
  }

  childrenNamed(name: string): XpsXmlNode[] {
    const result: XpsXmlNode[] = [];
    for (const item of this.children) {
      if (XpsXmlNode.sameName(item.name, name)) {
        result.push(item);
      }
    }
    return result;
  }

  firstChild(): XpsXmlNode | null {
    return this.children.length === 0 ? null : this.children[0];
  }

  childText(name: string, fallback: string = ''): string {
    const node = this.child(name);
    return node === null ? fallback : node.text.trim();
  }

  static sameName(actual: string, expected: string): boolean {
    return actual === expected || actual.endsWith(':' + expected) || actual.endsWith('.' + expected);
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
    const parts = value.split(',').join(' ').trim().split(/\s+/);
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

export class XpsXmlParser {
  static parseFile(path: string): XpsXmlNode {
    const bytes = FileUtil.readBytes(path);
    const buffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
    const document = new XpsXmlNode();
    document.name = '#document';
    const stack: XpsXmlNode[] = [document];
    let currentAttrs = document.attrs;

    const options: xml.ParseOptions = {
      supportDoctype: false,
      ignoreNameSpace: true,
      tokenValueCallbackFunction: (eventType: xml.EventType, value: xml.ParseInfo): boolean => {
        if (eventType === xml.EventType.START_TAG) {
          const node = new XpsXmlNode();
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
