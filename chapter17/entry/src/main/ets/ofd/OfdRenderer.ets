import { OfdDocument, OfdPage, OfdPageResources } from './OfdParser';
import { OfdXmlNode } from './OfdXml';
import { FileUtil } from './FileUtil';

/** 将 OFD 毫米坐标直接映射为 SVG 用户坐标，避免栅格化造成文字失真。 */
export class OfdRenderer {
  static render(document: OfdDocument): string {
    const parts: string[] = [];
    parts.push('<!DOCTYPE html><html><head><meta charset="utf-8">');
    parts.push('<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=8">');
    parts.push('<title>' + OfdRenderer.escape(document.title === '' ? 'OFD 文档' : document.title) + '</title>');
    parts.push('<style>html,body{margin:0;padding:0;background:#d9dce1;}' +
      'body{box-sizing:border-box;padding:6px 0;}.ofd-page{display:block;width:calc(100% - 12px);' +
      'max-width:1000px;height:auto;margin:0 auto 14px;background:#fff;box-shadow:0 2px 12px rgba(0,0,0,.22);' +
      'shape-rendering:geometricPrecision;text-rendering:geometricPrecision;}</style></head><body>');

    for (const page of document.pages) {
      parts.push(OfdRenderer.renderPage(page));
    }
    parts.push('</body></html>');
    const htmlPath = document.outputDir + '/index.html';
    FileUtil.writeText(htmlPath, parts.join(''));
    return htmlPath;
  }

  private static renderPage(page: OfdPage): string {
    let body = OfdRenderer.renderNodes(page.contents, page);
    body += OfdRenderer.renderNodes(page.annotations, page);
    return '<svg class="ofd-page" xmlns="http://www.w3.org/2000/svg" ' +
      'viewBox="0 0 ' + page.width + ' ' + page.height + '" xml:space="preserve" ' +
      'data-page-id="' + OfdRenderer.escape(page.id) + '">' + body + '</svg>';
  }

  private static renderNodes(nodes: OfdXmlNode[], page: OfdPage): string {
    let output = '';
    for (const node of nodes) {
      output += OfdRenderer.renderNode(node, page);
    }
    return output;
  }

  private static renderNode(node: OfdXmlNode, page: OfdPage): string {
    if (OfdXmlNode.sameName(node.name, 'TextObject')) {
      return OfdRenderer.renderText(node, page);
    }
    if (OfdXmlNode.sameName(node.name, 'PathObject')) {
      return OfdRenderer.renderPath(node, page);
    }
    if (OfdXmlNode.sameName(node.name, 'ImageObject')) {
      return OfdRenderer.renderImage(node, page);
    }
    const content = OfdRenderer.renderNodes(node.children, page);
    if (content === '') {
      return '';
    }
    const transform = OfdRenderer.objectTransform(node);
    return transform === '' ? content : '<g' + transform + '>' + content + '</g>';
  }

  private static renderText(node: OfdXmlNode, page: OfdPage): string {
    const resources = page.resources;
    const size = OfdRenderer.inheritedNumber(node, resources, 'Size', 3.0);
    const fontId = OfdRenderer.inheritedAttr(node, resources, 'Font', '');
    const configuredFont = resources.fonts.get(fontId);
    const fontFamily = configuredFont === undefined || configuredFont === '' ? 'sans-serif' : configuredFont;
    const fillNode = OfdRenderer.inheritedChild(node, resources, 'FillColor');
    const strokeNode = OfdRenderer.inheritedChild(node, resources, 'StrokeColor');
    const fillEnabled = OfdRenderer.inheritedAttr(node, resources, 'Fill', 'true').toLowerCase() !== 'false';
    const strokeEnabled = OfdRenderer.inheritedAttr(node, resources, 'Stroke', 'false').toLowerCase() === 'true';
    const fill = fillEnabled ? OfdRenderer.color(fillNode, 'rgb(0,0,0)') : 'none';
    const stroke = strokeEnabled ? OfdRenderer.color(strokeNode, 'rgb(0,0,0)') : 'none';
    const alpha = OfdRenderer.inheritedNumber(node, resources, 'Alpha', 255);
    const weight = OfdRenderer.inheritedAttr(node, resources, 'Weight', '400');
    const italic = OfdRenderer.inheritedAttr(node, resources, 'Italic', 'false').toLowerCase() === 'true';
    const hScale = OfdRenderer.inheritedNumber(node, resources, 'HScale', 1);
    const charDirection = OfdRenderer.inheritedNumber(node, resources, 'CharDirection', 0);
    const readDirection = OfdRenderer.inheritedNumber(node, resources, 'ReadDirection', 0);

    let transform = OfdRenderer.objectTransform(node);
    if (hScale !== 1) {
      transform = transform === '' ? ' transform="scale(' + hScale + ' 1)"' :
        transform.replace('">', ' scale(' + hScale + ' 1)">');
    }

    let glyphs = '';
    for (const code of node.childrenNamed('TextCode')) {
      const text = code.text.split('\r').join('').split('\n').join('');
      const chars = Array.from(text);
      if (chars.length === 0) {
        continue;
      }
      const startX = code.numberAttr('X', 0);
      const startY = code.numberAttr('Y', size);
      const deltaX = OfdRenderer.deltas(code.attr('DeltaX'));
      const deltaY = OfdRenderer.deltas(code.attr('DeltaY'));
      let x = startX;
      let y = startY;

      for (let i = 0; i < chars.length; i++) {
        if (i > 0) {
          const previous = chars[i - 1];
          const fallback = OfdRenderer.defaultAdvance(previous, size);
          if (readDirection === 90 || readDirection === 270) {
            x += i - 1 < deltaX.length ? deltaX[i - 1] : 0;
            y += i - 1 < deltaY.length ? deltaY[i - 1] : (readDirection === 90 ? fallback : -fallback);
          } else {
            x += i - 1 < deltaX.length ? deltaX[i - 1] : fallback;
            y += i - 1 < deltaY.length ? deltaY[i - 1] : 0;
          }
        }
        const rotation = charDirection === 0 ? '' :
          ' transform="rotate(' + charDirection + ' ' + x + ' ' + y + ')"';
        glyphs += '<text x="' + x + '" y="' + y + '"' + rotation + '>' +
          OfdRenderer.escape(chars[i]) + '</text>';
      }
    }
    if (glyphs === '') {
      return '';
    }

    return '<g' + transform + ' font-family="' + OfdRenderer.escape(fontFamily) +
      ',sans-serif" font-size="' + size + '" font-weight="' + OfdRenderer.escape(weight) +
      '" font-style="' + (italic ? 'italic' : 'normal') + '" fill="' + fill +
      '" stroke="' + stroke + '" stroke-width="' +
      OfdRenderer.inheritedNumber(node, resources, 'LineWidth', 0.2) +
      '" opacity="' + Math.max(0, Math.min(1, alpha / 255)) + '">' + glyphs + '</g>';
  }

  private static renderPath(node: OfdXmlNode, page: OfdPage): string {
    const dataNode = node.child('AbbreviatedData');
    if (dataNode === null) {
      return '';
    }
    const data = OfdRenderer.pathData(dataNode.text);
    if (data === '') {
      return '';
    }
    const resources = page.resources;
    const strokeEnabled = OfdRenderer.inheritedAttr(node, resources, 'Stroke', 'true').toLowerCase() !== 'false';
    const fillEnabled = OfdRenderer.inheritedAttr(node, resources, 'Fill', 'false').toLowerCase() === 'true';
    const strokeNode = OfdRenderer.inheritedChild(node, resources, 'StrokeColor');
    const fillNode = OfdRenderer.inheritedChild(node, resources, 'FillColor');
    const stroke = strokeEnabled ? OfdRenderer.color(strokeNode, 'rgb(0,0,0)') : 'none';
    const fill = fillEnabled ? OfdRenderer.color(fillNode, 'rgb(0,0,0)') : 'none';
    const alpha = OfdRenderer.inheritedNumber(node, resources, 'Alpha', 255);
    const lineWidth = OfdRenderer.inheritedNumber(node, resources, 'LineWidth', 0.353);
    const cap = OfdRenderer.inheritedAttr(node, resources, 'Cap', 'Butt').toLowerCase();
    const join = OfdRenderer.inheritedAttr(node, resources, 'Join', 'Miter').toLowerCase();
    const dash = OfdRenderer.inheritedChild(node, resources, 'DashPattern');
    const dashAttribute = dash === null ? '' :
      ' stroke-dasharray="' + OfdXmlNode.numbers(dash.text).join(' ') + '"';
    const dashOffset = OfdRenderer.inheritedNumber(node, resources, 'DashOffset', 0);
    const fillRule = OfdRenderer.inheritedAttr(node, resources, 'FillRule', 'NonZero');

    return '<path d="' + OfdRenderer.escape(data) + '"' + OfdRenderer.objectTransform(node) +
      ' fill="' + fill + '" stroke="' + stroke + '" stroke-width="' + lineWidth +
      '" stroke-linecap="' + OfdRenderer.escape(cap) + '" stroke-linejoin="' + OfdRenderer.escape(join) +
      '" fill-rule="' + (fillRule.toLowerCase() === 'evenodd' ? 'evenodd' : 'nonzero') +
      '" opacity="' + Math.max(0, Math.min(1, alpha / 255)) + '"' + dashAttribute +
      ' stroke-dashoffset="' + dashOffset + '"/>';
  }

  private static renderImage(node: OfdXmlNode, page: OfdPage): string {
    const media = page.resources.media.get(node.attr('ResourceID'));
    if (media === undefined) {
      return '';
    }
    const href = OfdRenderer.encodePath(media.path);
    const boundary = OfdXmlNode.numbers(node.attr('Boundary'));
    const ctm = OfdXmlNode.numbers(node.attr('CTM'));
    const alpha = OfdRenderer.inheritedNumber(node, page.resources, 'Alpha', 255);
    const opacity = ' opacity="' + Math.max(0, Math.min(1, alpha / 255)) + '"';
    const interpolation = ' preserveAspectRatio="none"';

    if (ctm.length >= 6 && boundary.length >= 2) {
      return '<g transform="translate(' + boundary[0] + ' ' + boundary[1] + ') matrix(' +
        ctm.slice(0, 6).join(' ') + ')"><image x="0" y="0" width="1" height="1" href="' +
        href + '"' + interpolation + opacity + '/></g>';
    }
    if (boundary.length >= 4) {
      return '<image x="' + boundary[0] + '" y="' + boundary[1] + '" width="' + boundary[2] +
        '" height="' + boundary[3] + '" href="' + href + '"' + interpolation + opacity + '/>';
    }
    return '';
  }

  private static objectTransform(node: OfdXmlNode): string {
    const boundary = OfdXmlNode.numbers(node.attr('Boundary'));
    const ctm = OfdXmlNode.numbers(node.attr('CTM'));
    let value = '';
    if (boundary.length >= 2) {
      value += 'translate(' + boundary[0] + ' ' + boundary[1] + ')';
    }
    if (ctm.length >= 6) {
      value += (value === '' ? '' : ' ') + 'matrix(' + ctm.slice(0, 6).join(' ') + ')';
    }
    return value === '' ? '' : ' transform="' + value + '"';
  }

  private static inheritedAttr(node: OfdXmlNode, resources: OfdPageResources,
    name: string, fallback: string): string {
    const own = node.attrs.get(name);
    if (own !== undefined) {
      return own;
    }
    const drawParam = resources.drawParams.get(node.attr('DrawParam'));
    if (drawParam !== undefined) {
      const inherited = drawParam.attrs.get(name);
      if (inherited !== undefined) {
        return inherited;
      }
    }
    return fallback;
  }

  private static inheritedNumber(node: OfdXmlNode, resources: OfdPageResources,
    name: string, fallback: number): number {
    return OfdXmlNode.number(OfdRenderer.inheritedAttr(node, resources, name, ''), fallback);
  }

  private static inheritedChild(node: OfdXmlNode, resources: OfdPageResources,
    name: string): OfdXmlNode | null {
    const own = node.child(name);
    if (own !== null) {
      return own;
    }
    const drawParam = resources.drawParams.get(node.attr('DrawParam'));
    return drawParam === undefined ? null : drawParam.child(name);
  }

  private static color(node: OfdXmlNode | null, fallback: string): string {
    if (node === null) {
      return fallback;
    }
    const values = OfdXmlNode.numbers(node.attr('Value'));
    if (values.length >= 4) {
      const c = values[0] / 255;
      const m = values[1] / 255;
      const y = values[2] / 255;
      const k = values[3] / 255;
      return 'rgb(' + Math.round(255 * (1 - c) * (1 - k)) + ',' +
        Math.round(255 * (1 - m) * (1 - k)) + ',' + Math.round(255 * (1 - y) * (1 - k)) + ')';
    }
    if (values.length === 3) {
      return 'rgb(' + Math.round(values[0]) + ',' + Math.round(values[1]) + ',' + Math.round(values[2]) + ')';
    }
    if (values.length === 1) {
      const gray = Math.round(values[0]);
      return 'rgb(' + gray + ',' + gray + ',' + gray + ')';
    }
    return fallback;
  }

  private static deltas(value: string): number[] {
    const result: number[] = [];
    const tokens = value.split(',').join(' ').trim().split(/\s+/);
    let index = 0;
    while (index < tokens.length) {
      if (tokens[index].toLowerCase() === 'g' && index + 2 < tokens.length) {
        const count = Math.max(0, Math.floor(OfdXmlNode.number(tokens[index + 1], 0)));
        const delta = OfdXmlNode.number(tokens[index + 2], 0);
        for (let i = 0; i < count; i++) {
          result.push(delta);
        }
        index += 3;
      } else {
        const delta = Number(tokens[index]);
        if (Number.isFinite(delta)) {
          result.push(delta);
        }
        index++;
      }
    }
    return result;
  }

  private static defaultAdvance(char: string, size: number): number {
    if (char === ' ' || char === '\t') {
      return size * 0.35;
    }
    const point = char.codePointAt(0);
    return point !== undefined && point > 255 ? size : size * 0.6;
  }

  private static pathData(value: string): string {
    const tokens = value.split(',').join(' ').trim().split(/\s+/);
    const output: string[] = [];
    for (const token of tokens) {
      if (token === '') {
        continue;
      }
      if (token === 'B') {
        output.push('C');
      } else if (token === 'b') {
        output.push('c');
      } else {
        output.push(token);
      }
    }
    return output.join(' ');
  }

  private static encodePath(path: string): string {
    const segments = path.split('/');
    const encoded: string[] = [];
    for (const segment of segments) {
      encoded.push(encodeURIComponent(segment));
    }
    return encoded.join('/');
  }

  private static escape(value: string): string {
    return value.split('&').join('&amp;').split('<').join('&lt;')
      .split('>').join('&gt;').split('"').join('&quot;').split("'").join('&apos;');
  }
}
