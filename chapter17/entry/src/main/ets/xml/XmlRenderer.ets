import { XmlNode } from './XmlNode';
import { XmlParseResult } from './XmlParser';

/**
 * XML 渲染器：把解析出的 DOM 树转成可在 ArkWeb 中直接展示的 HTML。
 *
 * 对应 koodo-reader 里的做法——解析与渲染分离：kookit 先用 DOMParser 得到 DOM，
 * 再由 HtmlRender / GeneralParser 生成章节 HTML 交给 iframe。这里同样先有 XmlParseResult，
 * 再提供两种视图：
 *  - 树形视图：折叠式元素树，叶子节点直接显示文本值，适合人工阅读与核对字段
 *  - 源码视图：带行号的原始 XML 文本，便于对照规范或复制字段
 */
export class XmlRenderer {
  /** 树形视图下默认展开的层数，再深的节点折叠，避免大文件一次性铺开。 */
  private static readonly OPEN_DEPTH: number = 4;

  static render(result: XmlParseResult, displayName: string, elapsedMs: number,
    sourceMode: boolean): string {
    const parts: string[] = [];
    parts.push('<!DOCTYPE html><html><head><meta charset="utf-8">');
    parts.push('<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=8">');
    parts.push('<title>' + XmlRenderer.escape(displayName) + '</title>');
    parts.push(XmlRenderer.style());
    parts.push('</head><body>');
    parts.push('<div class="hdr"><div class="fname">' + XmlRenderer.escape(displayName) + '</div>');
    parts.push('<div class="meta">' + XmlRenderer.metaText(result, elapsedMs) + '</div></div>');
    parts.push('<div class="body">');
    parts.push(sourceMode ? XmlRenderer.renderSource(result.text) : XmlRenderer.renderTree(result));
    parts.push('</div></body></html>');
    return parts.join('');
  }

  // ============================================================
  // 树形视图
  // ============================================================

  private static renderTree(result: XmlParseResult): string {
    const parts: string[] = [];
    if (result.declaration !== '') {
      parts.push('<div class="decl">' + XmlRenderer.escape(result.declaration) + '</div>');
    }
    if (result.doctype !== '') {
      parts.push('<div class="decl">' + XmlRenderer.escape(XmlRenderer.truncate(result.doctype, 240)) + '</div>');
    }
    parts.push('<div class="tree">');
    parts.push(XmlRenderer.renderNode(result.root, 0));
    parts.push('</div>');
    return parts.join('');
  }

  private static renderNode(node: XmlNode, depth: number): string {
    const attrs = XmlRenderer.renderAttrs(node);

    if (!node.hasElementChildren()) {
      const closeMark = node.selfClosing ? '/&gt;' : '&gt;';
      let line = '<div class="leaf"><span class="tag">&lt;' + XmlRenderer.escape(node.name) + closeMark + '</span>' + attrs;
      const value = node.ownText();
      if (value !== '') {
        line += '<span class="val">' + XmlRenderer.escape(XmlRenderer.truncate(value, 4000)) + '</span>';
      }
      line += '</div>';
      return line;
    }

    const childElements = node.elements().length;
    let summary = '<summary><span class="tag">' + XmlRenderer.escape(node.name) + '</span>' + attrs +
      '<span class="badge">' + childElements + '</span>';
    const own = node.ownText();
    if (own !== '') {
      summary += '<span class="prev">' + XmlRenderer.escape(XmlRenderer.truncate(own, 60)) + '</span>';
    }
    summary += '</summary>';

    const children: string[] = [];
    for (const child of node.children) {
      if (child.isText) {
        const text = XmlNode.collapse(child.text);
        if (text !== '') {
          const cdataTag = child.isCdata ? '<span class="cd">CDATA</span>' : '';
          children.push('<div class="leaf">' + cdataTag +
            '<span class="val">' + XmlRenderer.escape(XmlRenderer.truncate(text, 4000)) + '</span></div>');
        }
      } else {
        children.push(XmlRenderer.renderNode(child, depth + 1));
      }
    }

    const open = depth < XmlRenderer.OPEN_DEPTH ? ' open' : '';
    return '<details' + open + '>' + summary + '<div class="ch">' + children.join('') + '</div></details>';
  }

  private static renderAttrs(node: XmlNode): string {
    if (node.attrs.length === 0) {
      return '';
    }
    const parts: string[] = [];
    for (const attr of node.attrs) {
      parts.push('<span class="an">' + XmlRenderer.escape(attr.name) + '</span>' +
        '<span class="eq">=</span>' +
        '<span class="av">"' + XmlRenderer.escape(attr.value) + '"</span>');
    }
    return '<span class="attrs">' + parts.join('') + '</span>';
  }

  // ============================================================
  // 源码视图
  // ============================================================

  private static renderSource(text: string): string {
    const lines = text.split('\n');
    const parts: string[] = ['<pre class="src">'];
    for (let i = 0; i < lines.length; i++) {
      parts.push('<span class="ln"><i>' + (i + 1) + '</i>' + XmlRenderer.escape(lines[i]) + '</span>');
    }
    parts.push('</pre>');
    return parts.join('');
  }

  // ============================================================
  // 工具
  // ============================================================

  private static metaText(result: XmlParseResult, elapsedMs: number): string {
    const items: string[] = [];
    items.push('根节点 ' + XmlRenderer.escape(result.root.name));
    items.push(result.elementCount + ' 个元素');
    items.push(result.attributeCount + ' 个属性');
    items.push('深度 ' + result.maxDepth);
    items.push(result.encoding.toUpperCase());
    items.push(XmlRenderer.formatSize(result.byteSize));
    items.push(elapsedMs + ' ms');
    return items.join(' · ');
  }

  private static formatSize(bytes: number): string {
    if (bytes <= 0) {
      return '—';
    }
    if (bytes < 1024) {
      return bytes + ' B';
    }
    const kb = bytes / 1024;
    if (kb < 1024) {
      return (Math.round(kb * 10) / 10) + ' KB';
    }
    return (Math.round(kb / 1024 * 10) / 10) + ' MB';
  }

  private static truncate(value: string, limit: number): string {
    return value.length <= limit ? value : value.substring(0, limit) + '…';
  }

  static escape(value: string): string {
    return value.split('&').join('&amp;').split('<').join('&lt;')
      .split('>').join('&gt;').split('"').join('&quot;');
  }

  private static style(): string {
    return '<style>' +
      'html,body{margin:0;padding:0;background:#f4f5f7;}' +
      'body{font-family:-apple-system,BlinkMacSystemFont,"HarmonyOS Sans","Helvetica Neue",sans-serif;' +
      'color:#1f2329;-webkit-text-size-adjust:100%;}' +
      '.hdr{position:sticky;top:0;z-index:9;background:#ffffff;border-bottom:1px solid #e5e7eb;' +
      'padding:10px 14px 8px;box-shadow:0 1px 3px rgba(15,23,42,.04);}' +
      '.fname{font-size:15px;font-weight:600;word-break:break-all;}' +
      '.meta{margin-top:4px;font-size:12px;color:#6b7280;line-height:1.6;word-break:break-all;}' +
      '.body{padding:5px 6px 24px;}' +
      '.decl{font-family:ui-monospace,Menlo,Consolas,monospace;font-size:12px;color:#8a94a6;' +
      'background:#eceff3;border-radius:6px;padding:5px 8px;margin:0 0 8px;word-break:break-all;}' +
      '.tree{background:#ffffff;border:1px solid #e5e7eb;border-radius:10px;padding:8px 10px;' +
      'font-size:13px;line-height:1.7;}' +
      'details{margin:1px 0;}' +
      'summary{list-style:none;cursor:pointer;outline:none;padding:1px 0;}' +
      'summary::-webkit-details-marker{display:none;}' +
      'summary::before{content:"\\25B8";display:inline-block;width:14px;color:#9aa3ad;font-size:11px;}' +
      'details[open]>summary::before{content:"\\25BE";}' +
      '.ch{margin-left:9px;padding-left:9px;border-left:1px dashed #e2e6ea;}' +
      '.tag{font-family:ui-monospace,Menlo,Consolas,monospace;color:#1a56db;font-weight:600;}' +
      '.attrs{margin-left:4px;font-family:ui-monospace,Menlo,Consolas,monospace;font-size:12px;}' +
      '.an{color:#9a3412;}' +
      '.eq{color:#9aa3ad;}' +
      '.av{color:#0f766e;}' +
      '.badge{display:inline-block;margin-left:6px;padding:0 5px;border-radius:8px;background:#eef2ff;' +
      'color:#4f46e5;font-size:11px;line-height:16px;}' +
      '.prev{margin-left:6px;color:#9aa3ad;font-size:12px;}' +
      '.leaf{padding:1px 0;font-family:ui-monospace,Menlo,Consolas,monospace;font-size:12.5px;' +
      'word-break:break-all;}' +
      '.val{color:#0f7b3f;margin-left:6px;}' +
      '.cd{margin-right:4px;padding:0 4px;border-radius:4px;background:#fff7e6;color:#b45309;' +
      'font-size:10px;font-family:ui-monospace,Menlo,Consolas,monospace;}' +
      '.src{margin:0;padding:8px 0;background:#ffffff;border:1px solid #e5e7eb;border-radius:10px;' +
      'overflow:auto;font-family:ui-monospace,Menlo,Consolas,monospace;font-size:12px;line-height:1.6;}' +
      '.ln{display:block;white-space:pre-wrap;word-break:break-all;padding:0 10px;}' +
      '.ln i{display:inline-block;width:32px;margin-right:10px;color:#b6bcc7;text-align:right;' +
      'font-style:normal;-webkit-user-select:none;user-select:none;}' +
      '</style>';
  }
}
