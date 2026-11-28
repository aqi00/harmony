import { Fb2Extractor, Fb2XmlNode } from './Fb2Extractor';

/**
 * FB2 正文（第一个 body）转 HTML 渲染器。
 * 对应 Android 端 Fb2Extractor 中把 FB2 转成可展示 HTML 的逻辑。
 */
export class Fb2ToHtml {

  /**
   * 把 FB2 的正文 body 转成 HTML 片段。
   */
  static convertBodyToHtml(path: string): string {
    const root: Fb2XmlNode | null = Fb2Extractor.parseTree(path);
    if (root === null) {
      return '<p style="color:red">无法读取 FB2 文件</p>';
    }
    const bodies: Fb2XmlNode[] = [];
    root.findAll('body', bodies);
    if (bodies.length === 0) {
      return '<p style="color:red">未找到正文 body</p>';
    }
    // 只渲染正文，跳过第二个 body（注脚）
    const body: Fb2XmlNode = bodies[0];
    return '<div class="fb2-body">' + Fb2ToHtml.renderChildren(body, 1) + '</div>';
  }

  private static renderChildren(node: Fb2XmlNode, depth: number): string {
    let html = '';
    for (const child of node.children) {
      html += Fb2ToHtml.renderNode(child, depth);
    }
    return html;
  }

  /** 渲染节点自身的文本 + 子节点。 */
  private static renderInner(node: Fb2XmlNode, depth: number): string {
    let html: string = Fb2ToHtml.escapeHtml(node.text);
    for (const child of node.children) {
      html += Fb2ToHtml.renderNode(child, depth);
    }
    return html;
  }

  private static renderNode(node: Fb2XmlNode, depth: number): string {
    const name: string = node.name;

    if (name === 'section') {
      return '<div class="fb2-section">' + Fb2ToHtml.renderChildren(node, depth + 1) + '</div>';
    }

    if (name === 'title') {
      const level: number = Math.min(6, Math.max(1, depth));
      const text: string = Fb2ToHtml.normalize(node.deepText());
      const tag = 'h' + level;
      return '<' + tag + ' class="fb2-title">' + Fb2ToHtml.escapeHtml(text) + '</' + tag + '>';
    }

    if (name === 'p') {
      return '<p>' + Fb2ToHtml.renderInner(node, depth) + '</p>';
    }
    if (name === 'emphasis') {
      return '<em>' + Fb2ToHtml.renderInner(node, depth) + '</em>';
    }
    if (name === 'strong') {
      return '<strong>' + Fb2ToHtml.renderInner(node, depth) + '</strong>';
    }
    if (name === 'strikethrough') {
      return '<s>' + Fb2ToHtml.renderInner(node, depth) + '</s>';
    }
    if (name === 'underline') {
      return '<u>' + Fb2ToHtml.renderInner(node, depth) + '</u>';
    }
    if (name === 'code') {
      return '<code>' + Fb2ToHtml.renderInner(node, depth) + '</code>';
    }
    if (name === 'pre') {
      return '<pre>' + Fb2ToHtml.renderInner(node, depth) + '</pre>';
    }
    if (name === 'sub') {
      return '<sub>' + Fb2ToHtml.renderInner(node, depth) + '</sub>';
    }
    if (name === 'sup') {
      return '<sup>' + Fb2ToHtml.renderInner(node, depth) + '</sup>';
    }
    if (name === 'a') {
      const href: string = node.getAttr('href');
      const cls: string = node.getAttr('type') === 'note' ? ' class="fb2-note-link"' : '';
      return '<a href="' + Fb2ToHtml.escapeHtml(href) + '"' + cls + '>' +
        Fb2ToHtml.renderInner(node, depth) + '</a>';
    }
    if (name === 'image') {
      const alt: string = node.getAttr('alt');
      const label: string = alt.length > 0 ? alt : 'illustration';
      return '<div class="fb2-image-placeholder">[' + Fb2ToHtml.escapeHtml(label) + ']</div>';
    }
    if (name === 'empty-line') {
      return '<br/>';
    }
    if (name === 'poem') {
      return '<div class="fb2-poem">' + Fb2ToHtml.renderChildren(node, depth) + '</div>';
    }
    if (name === 'stanza') {
      return '<div class="fb2-stanza">' + Fb2ToHtml.renderChildren(node, depth) + '</div>';
    }
    if (name === 'v') {
      return '<span class="fb2-v">' + Fb2ToHtml.renderInner(node, depth) + '</span><br/>';
    }
    if (name === 'cite') {
      return '<blockquote class="fb2-cite">' + Fb2ToHtml.renderChildren(node, depth) + '</blockquote>';
    }
    if (name === 'epigraph') {
      return '<div class="fb2-epigraph">' + Fb2ToHtml.renderChildren(node, depth) + '</div>';
    }
    if (name === 'text-author') {
      return '<div class="fb2-text-author">' + Fb2ToHtml.renderInner(node, depth) + '</div>';
    }
    if (name === 'date' || name === 'stylesheet' || name === 'binary') {
      return '';
    }

    // 未知标签：只输出内容
    return Fb2ToHtml.renderInner(node, depth);
  }

  private static normalize(text: string): string {
    return text.replace(/\s+/g, ' ').trim();
  }

  /** HTML 转义。 */
  static escapeHtml(text: string): string {
    if (text.length === 0) {
      return '';
    }
    return text
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  /** 包装成完整 HTML 文档（含样式）。 */
  static wrapFullHtml(bodyHtml: string, metaTitle: string): string {
    return '<!DOCTYPE html><html><head>' +
      '<meta charset="utf-8">' +
      '<meta name="viewport" content="width=device-width,initial-scale=1">' +
      '<title>' + Fb2ToHtml.escapeHtml(metaTitle) + '</title>' +
      Fb2ToHtml.getFb2Css() +
      '</head><body>' +
      bodyHtml +
      '</body></html>';
  }

  /** FB2 专用 CSS 样式。 */
  static getFb2Css(): string {
    return '<style>' +
      'body{font-family:Georgia,serif;line-height:1.8;padding:16px 20px;color:#222;background:#fff;max-width:760px;margin:0 auto}' +
      'h1.fb2-title{font-size:1.7em;margin:1em 0 0.5em;color:#1a1a1a;border-bottom:2px solid #333;padding-bottom:0.3em}' +
      'h2.fb2-title{font-size:1.4em;margin:1em 0 0.5em;color:#2a2a2a}' +
      'h3.fb2-title{font-size:1.2em;margin:0.8em 0 0.4em;color:#333}' +
      'h4.fb2-title{font-size:1.05em;margin:0.6em 0 0.3em;color:#444}' +
      'h5.fb2-title,h6.fb2-title{font-size:1em;margin:0.5em 0;color:#555}' +
      'p{margin:0.4em 0;text-align:justify;text-indent:1.5em}' +
      'br{display:block;margin:0.2em 0}' +
      'blockquote.fb2-cite{border-left:3px solid #999;margin:0.8em 1em;padding:0.4em 1em;color:#555;background:#f8f8f8}' +
      '.fb2-epigraph{margin:1em 2em;font-style:italic;color:#666}' +
      '.fb2-text-author{text-align:right;font-style:italic;margin:0.5em 2em;color:#666}' +
      '.fb2-poem{margin:1em 2em;text-align:center}' +
      '.fb2-stanza{margin:0.5em 0}' +
      '.fb2-v{display:inline}' +
      '.fb2-note-link{color:#0066cc;text-decoration:none;border-bottom:1px dotted #0066cc}' +
      '.fb2-image-placeholder{text-align:center;color:#999;font-style:italic;margin:1em}' +
      'em{font-style:italic}' +
      'strong{font-weight:bold}' +
      'code{background:#f0f0f0;padding:0 4px;border-radius:3px;font-family:monospace}' +
      'pre{background:#f0f0f0;padding:8px;border-radius:4px;overflow-x:auto;font-family:monospace}' +
      'sub{font-size:0.7em;vertical-align:sub}' +
      'sup{font-size:0.7em;vertical-align:super}' +
      '</style>';
  }
}
