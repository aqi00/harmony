import { FileUtil } from './FileUtil';
import { XpsDocument, XpsPage, XpsParser } from './XpsParser';
import { XpsXmlNode } from './XpsXml';

class XpsPaint {
  value: string = 'none';
  opacity: number = 1;
}

class XpsRenderContext {
  outputDir: string = '';
  pageDir: string = '';
  resources: Map<string, XpsXmlNode> = new Map<string, XpsXmlNode>();
  fontFamilies: Map<string, string> = new Map<string, string>();
  definitions: string[] = [];
  fonts: string[] = [];
  nextId: number = 1;
}

/** 将 FixedPage 的 Glyphs、Path、Canvas 与画刷转换为可缩放矢量 SVG。 */
export class XpsRenderer {
  static render(document: XpsDocument): string {
    const pages: string[] = [];
    const fontStyles: string[] = [];
    for (const page of document.pages) {
      const context = new XpsRenderContext();
      context.outputDir = document.outputDir;
      context.pageDir = XpsParser.parentDir(page.sourcePath);
      const root = page.root;
      if (root === null) {
        continue;
      }
      XpsRenderer.collectResources(root, context.resources);
      const body = XpsRenderer.renderChildren(root.children, context);
      for (const font of context.fonts) {
        if (fontStyles.indexOf(font) < 0) {
          fontStyles.push(font);
        }
      }
      pages.push('<svg class="xps-page" xmlns="http://www.w3.org/2000/svg" ' +
        'viewBox="0 0 ' + page.width + ' ' + page.height + '" xml:space="preserve">' +
        '<defs>' + context.definitions.join('') + '</defs>' + body + '</svg>');
    }

    const title = document.title === '' ? 'XPS 文档' : document.title;
    const parts: string[] = [];
    parts.push('<!DOCTYPE html><html><head><meta charset="utf-8">');
    parts.push('<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=8">');
    parts.push('<title>' + XpsRenderer.escape(title) + '</title><style>');
    parts.push(fontStyles.join(''));
    parts.push('html,body{margin:0;padding:0;background:#d9dce1}body{box-sizing:border-box;padding:6px 0}' +
      '.xps-page{display:block;width:calc(100% - 12px);max-width:1000px;height:auto;margin:0 auto 14px;' +
      'background:#fff;box-shadow:0 2px 12px rgba(0,0,0,.22);shape-rendering:geometricPrecision;' +
      'text-rendering:geometricPrecision}</style></head><body>');
    parts.push(pages.join(''));
    parts.push('</body></html>');
    const htmlPath = document.outputDir + '/index.html';
    FileUtil.writeText(htmlPath, parts.join(''));
    return htmlPath;
  }

  private static collectResources(node: XpsXmlNode, resources: Map<string, XpsXmlNode>): void {
    if (XpsXmlNode.sameName(node.name, 'ResourceDictionary')) {
      for (const child of node.children) {
        const key = child.attr('Key');
        if (key !== '') {
          resources.set(key, child);
        }
      }
    }
    for (const child of node.children) {
      XpsRenderer.collectResources(child, resources);
    }
  }

  private static renderChildren(nodes: XpsXmlNode[], context: XpsRenderContext): string {
    let output = '';
    for (const node of nodes) {
      output += XpsRenderer.renderNode(node, context);
    }
    return output;
  }

  private static renderNode(node: XpsXmlNode, context: XpsRenderContext): string {
    if (XpsXmlNode.sameName(node.name, 'Glyphs')) {
      return XpsRenderer.renderGlyphs(node, context);
    }
    if (XpsXmlNode.sameName(node.name, 'Path')) {
      return XpsRenderer.renderPath(node, context);
    }
    if (XpsXmlNode.sameName(node.name, 'ResourceDictionary') || node.name.endsWith('.Resources')) {
      return '';
    }
    const content = XpsRenderer.renderChildren(node.children, context);
    if (content === '') {
      return '';
    }
    return XpsRenderer.wrapCommon(node, content, context);
  }

  private static wrapCommon(node: XpsXmlNode, content: string, context: XpsRenderContext): string {
    const common = XpsRenderer.transformAttribute(node) + XpsRenderer.opacityAttribute(node) +
      XpsRenderer.clipAttribute(node, context);
    return common === '' ? content : '<g' + common + '>' + content + '</g>';
  }

  private static renderGlyphs(node: XpsXmlNode, context: XpsRenderContext): string {
    const unicode = node.attr('UnicodeString');
    if (unicode === '') {
      return '';
    }
    const size = node.numberAttr('FontRenderingEmSize', 12);
    const originX = node.numberAttr('OriginX', 0);
    const originY = node.numberAttr('OriginY', 0);
    const font = XpsRenderer.registerFont(node.attr('FontUri'), context);
    const fill = XpsRenderer.paint(node, 'Fill', context, '#000000');
    const simulations = node.attr('StyleSimulations').toLowerCase();
    const bold = simulations.indexOf('bold') >= 0;
    const italic = simulations.indexOf('italic') >= 0;
    const common = XpsRenderer.transformAttribute(node) + XpsRenderer.clipAttribute(node, context);
    const opacity = XpsRenderer.nodeOpacity(node) * fill.opacity;
    const style = ' font-family="' + XpsRenderer.escape(font) + ',sans-serif" font-size="' + size +
      '" font-weight="' + (bold ? 'bold' : 'normal') + '" font-style="' + (italic ? 'italic' : 'normal') +
      '" fill="' + XpsRenderer.escape(fill.value) + '" opacity="' + opacity + '"';

    const chars = Array.from(unicode);
    const indices = node.attr('Indices');
    let glyphs = '';
    if (indices.trim() === '') {
      glyphs = '<text x="' + originX + '" y="' + originY + '">' + XpsRenderer.escape(unicode) + '</text>';
    } else {
      const records = indices.split(';');
      let x = originX;
      let y = originY;
      for (let i = 0; i < chars.length; i++) {
        const fields = i < records.length ? records[i].trim().split(',') : [];
        const advance = fields.length > 1 && fields[1].trim() !== '' ?
          XpsXmlNode.number(fields[1], 0) * size / 100 : XpsRenderer.defaultAdvance(chars[i], size);
        const offsetX = fields.length > 2 ? XpsXmlNode.number(fields[2], 0) * size / 100 : 0;
        const offsetY = fields.length > 3 ? XpsXmlNode.number(fields[3], 0) * size / 100 : 0;
        glyphs += '<text x="' + (x + offsetX) + '" y="' + (y + offsetY) + '">' +
          XpsRenderer.escape(chars[i]) + '</text>';
        x += advance;
      }
    }
    return '<g' + common + style + '>' + glyphs + '</g>';
  }

  private static renderPath(node: XpsXmlNode, context: XpsRenderContext): string {
    const data = XpsRenderer.pathData(node, context);
    if (data === '') {
      return '';
    }
    const fill = XpsRenderer.paint(node, 'Fill', context, '#000000');
    const stroke = XpsRenderer.paint(node, 'Stroke', context, 'none');
    const rawData = XpsRenderer.rawPathData(node, context);
    let fillRule = rawData.indexOf('F1') >= 0 ? 'nonzero' : 'evenodd';
    const configuredRule = node.attr('FillRule').toLowerCase();
    if (configuredRule === 'nonzero') {
      fillRule = 'nonzero';
    } else if (configuredRule === 'evenodd') {
      fillRule = 'evenodd';
    }
    const thickness = node.numberAttr('StrokeThickness', 1);
    const lineCap = XpsRenderer.lineCap(node.attr('StrokeStartLineCap', node.attr('StrokeEndLineCap', 'Flat')));
    const lineJoin = XpsRenderer.lineJoin(node.attr('StrokeLineJoin', 'Miter'));
    const dash = XpsXmlNode.numbers(node.attr('StrokeDashArray'));
    const dashAttribute = dash.length === 0 ? '' : ' stroke-dasharray="' + dash.join(' ') + '"';
    const opacity = XpsRenderer.nodeOpacity(node);
    return '<path d="' + XpsRenderer.escape(data) + '" fill="' + XpsRenderer.escape(fill.value) +
      '" fill-opacity="' + fill.opacity + '" fill-rule="' + fillRule + '" stroke="' +
      XpsRenderer.escape(stroke.value) + '" stroke-opacity="' + stroke.opacity + '" stroke-width="' + thickness +
      '" stroke-linecap="' + lineCap + '" stroke-linejoin="' + lineJoin + '" stroke-miterlimit="' +
      node.numberAttr('StrokeMiterLimit', 10) + '" stroke-dashoffset="' + node.numberAttr('StrokeDashOffset', 0) +
      '" opacity="' + opacity + '"' + dashAttribute + XpsRenderer.transformAttribute(node) +
      XpsRenderer.clipAttribute(node, context) + '/>';
  }

  private static paint(node: XpsXmlNode, name: string, context: XpsRenderContext,
    fallback: string): XpsPaint {
    const raw = node.attr(name);
    if (raw !== '') {
      const resourceKey = XpsRenderer.resourceKey(raw);
      if (resourceKey !== '') {
        const resource = context.resources.get(resourceKey);
        if (resource !== undefined) {
          return XpsRenderer.brush(resource, context, fallback);
        }
      }
      const result = new XpsPaint();
      result.value = XpsRenderer.color(raw, fallback);
      return result;
    }
    const property = node.child(name);
    if (property !== null) {
      const brushNode = property.firstChild();
      if (brushNode !== null) {
        return XpsRenderer.brush(brushNode, context, fallback);
      }
    }
    const result = new XpsPaint();
    result.value = XpsRenderer.color(fallback, 'none');
    return result;
  }

  private static brush(node: XpsXmlNode, context: XpsRenderContext, fallback: string): XpsPaint {
    const result = new XpsPaint();
    result.opacity = XpsRenderer.nodeOpacity(node);
    if (XpsXmlNode.sameName(node.name, 'SolidColorBrush')) {
      result.value = XpsRenderer.color(node.attr('Color'), fallback);
      return result;
    }
    if (XpsXmlNode.sameName(node.name, 'LinearGradientBrush')) {
      result.value = XpsRenderer.linearGradient(node, context);
      return result;
    }
    if (XpsXmlNode.sameName(node.name, 'RadialGradientBrush')) {
      result.value = XpsRenderer.radialGradient(node, context);
      return result;
    }
    if (XpsXmlNode.sameName(node.name, 'ImageBrush')) {
      result.value = XpsRenderer.imageBrush(node, context);
      return result;
    }
    result.value = XpsRenderer.color(fallback, 'none');
    return result;
  }

  private static linearGradient(node: XpsXmlNode, context: XpsRenderContext): string {
    const id = XpsRenderer.nextId(context, 'lg');
    const start = XpsXmlNode.numbers(node.attr('StartPoint', '0,0'));
    const end = XpsXmlNode.numbers(node.attr('EndPoint', '1,1'));
    const units = node.attr('MappingMode').toLowerCase() === 'absolute' ? 'userSpaceOnUse' : 'objectBoundingBox';
    const definition = '<linearGradient id="' + id + '" gradientUnits="' + units + '" x1="' +
      (start.length > 0 ? start[0] : 0) + '" y1="' + (start.length > 1 ? start[1] : 0) + '" x2="' +
      (end.length > 0 ? end[0] : 1) + '" y2="' + (end.length > 1 ? end[1] : 1) + '" spreadMethod="' +
      XpsRenderer.spreadMethod(node.attr('SpreadMethod')) + '">' + XpsRenderer.gradientStops(node) +
      '</linearGradient>';
    context.definitions.push(definition);
    return 'url(#' + id + ')';
  }

  private static radialGradient(node: XpsXmlNode, context: XpsRenderContext): string {
    const id = XpsRenderer.nextId(context, 'rg');
    const center = XpsXmlNode.numbers(node.attr('Center', '0.5,0.5'));
    const origin = XpsXmlNode.numbers(node.attr('GradientOrigin', node.attr('Center', '0.5,0.5')));
    const units = node.attr('MappingMode').toLowerCase() === 'absolute' ? 'userSpaceOnUse' : 'objectBoundingBox';
    const definition = '<radialGradient id="' + id + '" gradientUnits="' + units + '" cx="' +
      (center.length > 0 ? center[0] : 0.5) + '" cy="' + (center.length > 1 ? center[1] : 0.5) + '" r="' +
      node.numberAttr('RadiusX', 0.5) + '" fx="' + (origin.length > 0 ? origin[0] : 0.5) + '" fy="' +
      (origin.length > 1 ? origin[1] : 0.5) + '" spreadMethod="' + XpsRenderer.spreadMethod(node.attr('SpreadMethod')) +
      '">' + XpsRenderer.gradientStops(node) + '</radialGradient>';
    context.definitions.push(definition);
    return 'url(#' + id + ')';
  }

  private static gradientStops(node: XpsXmlNode): string {
    const stops: XpsXmlNode[] = [];
    XpsRenderer.collectDescendants(node, 'GradientStop', stops);
    let output = '';
    for (const stop of stops) {
      output += '<stop offset="' + stop.numberAttr('Offset', 0) + '" stop-color="' +
        XpsRenderer.escape(XpsRenderer.color(stop.attr('Color'), '#000000')) + '"/>';
    }
    return output;
  }

  private static imageBrush(node: XpsXmlNode, context: XpsRenderContext): string {
    const source = node.attr('ImageSource');
    if (source === '') {
      return 'none';
    }
    const imagePath = XpsParser.resolvePath(context.pageDir, source);
    if (!FileUtil.exists(context.outputDir + '/' + imagePath)) {
      return 'none';
    }
    const viewport = XpsXmlNode.numbers(node.attr('Viewport', '0,0,1,1'));
    const x = viewport.length > 0 ? viewport[0] : 0;
    const y = viewport.length > 1 ? viewport[1] : 0;
    const width = viewport.length > 2 ? Math.abs(viewport[2]) : 1;
    const height = viewport.length > 3 ? Math.abs(viewport[3]) : 1;
    const id = XpsRenderer.nextId(context, 'pattern');
    context.definitions.push('<pattern id="' + id + '" patternUnits="userSpaceOnUse" x="' + x + '" y="' + y +
      '" width="' + width + '" height="' + height + '"><image x="0" y="0" width="' + width + '" height="' +
      height + '" preserveAspectRatio="none" href="' + XpsRenderer.encodePath(imagePath) + '"/></pattern>');
    return 'url(#' + id + ')';
  }

  private static registerFont(uri: string, context: XpsRenderContext): string {
    if (uri === '') {
      return 'sans-serif';
    }
    const fontPath = XpsParser.resolvePath(context.pageDir, uri);
    const existing = context.fontFamilies.get(fontPath);
    if (existing !== undefined) {
      return existing;
    }
    const sourcePath = context.outputDir + '/' + fontPath;
    if (!FileUtil.exists(sourcePath)) {
      return 'sans-serif';
    }
    let targetPath = fontPath;
    if (fontPath.toLowerCase().endsWith('.odttf')) {
      targetPath = fontPath + '.ttf';
      if (!FileUtil.exists(context.outputDir + '/' + targetPath)) {
        const bytes = FileUtil.readBytes(sourcePath);
        XpsRenderer.deobfuscateFont(bytes, XpsRenderer.fileName(fontPath));
        FileUtil.writeBytes(context.outputDir + '/' + targetPath, bytes);
      }
    }
    const family = 'Xps' + XpsRenderer.fontTag(XpsRenderer.fileName(targetPath));
    context.fontFamilies.set(fontPath, family);
    context.fonts.push('@font-face{font-family:"' + family + '";src:url("' +
      XpsRenderer.encodePath(targetPath) + '");font-display:block}');
    return family;
  }

  /** 由字体文件名生成稳定的 family 名，避免多页文档中同名覆盖。 */
  private static fontTag(fileName: string): string {
    let tag = '';
    for (const ch of Array.from(fileName)) {
      const code = ch.charCodeAt(0);
      if ((code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122)) {
        tag += ch;
      }
    }
    return tag === '' ? 'Fallback' : tag;
  }

  private static deobfuscateFont(bytes: Uint8Array, fileName: string): void {
    let guid = fileName;
    const dot = guid.lastIndexOf('.');
    if (dot >= 0) {
      guid = guid.substring(0, dot);
    }
    guid = guid.split('{').join('').split('}').join('');
    if (guid.length !== 36 || bytes.length < 32) {
      return;
    }
    const indexes: number[] = [6, 4, 2, 0, 11, 9, 16, 14, 19, 21, 24, 26, 28, 30, 32, 34];
    const mapping: number[] = [15, 14, 13, 12, 11, 10, 9, 8, 6, 7, 4, 5, 0, 1, 2, 3];
    const key: number[] = [];
    for (const index of indexes) {
      if (index + 2 <= guid.length) {
        key.push(Number.parseInt(guid.substring(index, index + 2), 16));
      }
    }
    if (key.length !== 16) {
      return;
    }
    for (let i = 0; i < 32; i++) {
      bytes[i] = bytes[i] ^ key[mapping[i % 16]];
    }
  }

  private static pathData(node: XpsXmlNode, context: XpsRenderContext): string {
    return XpsRenderer.convertPath(XpsRenderer.rawPathData(node, context));
  }

  private static rawPathData(node: XpsXmlNode, context: XpsRenderContext): string {
    let data = node.attr('Data');
    const key = XpsRenderer.resourceKey(data);
    if (key !== '') {
      const resource = context.resources.get(key);
      data = resource === undefined ? '' : resource.attr('Figures');
    }
    if (data !== '') {
      return data;
    }
    const property = node.child('Data');
    if (property === null) {
      return '';
    }
    const geometry = property.firstChild();
    return geometry === null ? '' : XpsRenderer.geometryData(geometry);
  }

  private static geometryData(geometry: XpsXmlNode): string {
    const figures = geometry.attr('Figures');
    if (figures !== '') {
      return figures;
    }
    let output = '';
    for (const figure of geometry.childrenNamed('PathFigure')) {
      const start = XpsXmlNode.numbers(figure.attr('StartPoint'));
      if (start.length >= 2) {
        output += ' M ' + start[0] + ' ' + start[1];
      }
      for (const segment of figure.children) {
        output += XpsRenderer.segmentData(segment);
      }
      if (figure.attr('IsClosed').toLowerCase() === 'true') {
        output += ' Z';
      }
    }
    return output;
  }

  private static segmentData(segment: XpsXmlNode): string {
    if (XpsXmlNode.sameName(segment.name, 'PolyLineSegment')) {
      return ' L ' + segment.attr('Points').split(',').join(' ');
    }
    if (XpsXmlNode.sameName(segment.name, 'PolyBezierSegment')) {
      return ' C ' + segment.attr('Points').split(',').join(' ');
    }
    if (XpsXmlNode.sameName(segment.name, 'PolyQuadraticBezierSegment')) {
      return ' Q ' + segment.attr('Points').split(',').join(' ');
    }
    const point = XpsXmlNode.numbers(segment.attr('Point'));
    if (XpsXmlNode.sameName(segment.name, 'LineSegment') && point.length >= 2) {
      return ' L ' + point[0] + ' ' + point[1];
    }
    if (XpsXmlNode.sameName(segment.name, 'BezierSegment')) {
      const p2 = XpsXmlNode.numbers(segment.attr('Point2'));
      const p3 = XpsXmlNode.numbers(segment.attr('Point3'));
      if (point.length >= 2 && p2.length >= 2 && p3.length >= 2) {
        return ' C ' + point[0] + ' ' + point[1] + ' ' + p2[0] + ' ' + p2[1] + ' ' + p3[0] + ' ' + p3[1];
      }
    }
    if (XpsXmlNode.sameName(segment.name, 'ArcSegment') && point.length >= 2) {
      const size = XpsXmlNode.numbers(segment.attr('Size'));
      return ' A ' + (size.length > 0 ? size[0] : 0) + ' ' + (size.length > 1 ? size[1] : 0) + ' ' +
        segment.numberAttr('RotationAngle', 0) + ' ' + (segment.attr('IsLargeArc').toLowerCase() === 'true' ? 1 : 0) +
        ' ' + (segment.attr('SweepDirection').toLowerCase() === 'clockwise' ? 1 : 0) + ' ' + point[0] + ' ' + point[1];
    }
    return '';
  }

  private static convertPath(data: string): string {
    const tokens = data.split(',').join(' ').trim().split(/\s+/);
    const output: string[] = [];
    for (const token of tokens) {
      if (token !== '' && token !== 'F0' && token !== 'F1') {
        output.push(token);
      }
    }
    return output.join(' ');
  }

  private static transformAttribute(node: XpsXmlNode): string {
    const direct = XpsXmlNode.numbers(node.attr('RenderTransform'));
    if (direct.length >= 6) {
      return ' transform="matrix(' + direct.slice(0, 6).join(' ') + ')"';
    }
    const property = node.child('RenderTransform');
    const transform = property === null ? null : property.firstChild();
    if (transform === null) {
      return '';
    }
    const value = XpsRenderer.transformValue(transform);
    return value === '' ? '' : ' transform="' + XpsRenderer.escape(value) + '"';
  }

  private static transformValue(node: XpsXmlNode): string {
    if (XpsXmlNode.sameName(node.name, 'MatrixTransform')) {
      const matrix = XpsXmlNode.numbers(node.attr('Matrix'));
      return matrix.length >= 6 ? 'matrix(' + matrix.slice(0, 6).join(' ') + ')' : '';
    }
    if (XpsXmlNode.sameName(node.name, 'TranslateTransform')) {
      return 'translate(' + node.numberAttr('X', 0) + ' ' + node.numberAttr('Y', 0) + ')';
    }
    if (XpsXmlNode.sameName(node.name, 'ScaleTransform')) {
      return 'translate(' + node.numberAttr('CenterX', 0) + ' ' + node.numberAttr('CenterY', 0) + ') scale(' +
        node.numberAttr('ScaleX', 1) + ' ' + node.numberAttr('ScaleY', 1) + ') translate(' +
        -node.numberAttr('CenterX', 0) + ' ' + -node.numberAttr('CenterY', 0) + ')';
    }
    if (XpsXmlNode.sameName(node.name, 'RotateTransform')) {
      return 'rotate(' + node.numberAttr('Angle', 0) + ' ' + node.numberAttr('CenterX', 0) + ' ' +
        node.numberAttr('CenterY', 0) + ')';
    }
    if (XpsXmlNode.sameName(node.name, 'SkewTransform')) {
      return 'skewX(' + node.numberAttr('AngleX', 0) + ') skewY(' + node.numberAttr('AngleY', 0) + ')';
    }
    if (XpsXmlNode.sameName(node.name, 'TransformGroup')) {
      let value = '';
      for (const child of node.children) {
        const item = XpsRenderer.transformValue(child);
        value += item === '' ? '' : (value === '' ? item : ' ' + item);
      }
      return value;
    }
    return '';
  }

  private static clipAttribute(node: XpsXmlNode, context: XpsRenderContext): string {
    const property = node.child('Clip');
    const geometry = property === null ? null : property.firstChild();
    if (geometry === null) {
      return '';
    }
    const data = XpsRenderer.convertPath(XpsRenderer.geometryData(geometry));
    if (data === '') {
      return '';
    }
    const id = XpsRenderer.nextId(context, 'clip');
    context.definitions.push('<clipPath id="' + id + '"><path d="' + XpsRenderer.escape(data) + '"/></clipPath>');
    return ' clip-path="url(#' + id + ')"';
  }

  private static opacityAttribute(node: XpsXmlNode): string {
    const value = node.attr('Opacity');
    return value === '' ? '' : ' opacity="' + XpsRenderer.nodeOpacity(node) + '"';
  }

  private static nodeOpacity(node: XpsXmlNode): number {
    return Math.max(0, Math.min(1, node.numberAttr('Opacity', 1)));
  }

  private static color(value: string, fallback: string): string {
    const text = value.trim();
    if (text === '') {
      return fallback;
    }
    if (text.toLowerCase() === 'transparent') {
      return 'none';
    }
    if (text.startsWith('#')) {
      const hex = text.substring(1);
      if (hex.length === 8) {
        const alpha = Number.parseInt(hex.substring(0, 2), 16) / 255;
        const red = Number.parseInt(hex.substring(2, 4), 16);
        const green = Number.parseInt(hex.substring(4, 6), 16);
        const blue = Number.parseInt(hex.substring(6, 8), 16);
        return 'rgba(' + red + ',' + green + ',' + blue + ',' + alpha + ')';
      }
      return text;
    }
    if (text.toLowerCase().startsWith('sc#')) {
      const values = XpsXmlNode.numbers(text.substring(3));
      if (values.length >= 4) {
        return 'rgba(' + Math.round(values[1] * 255) + ',' + Math.round(values[2] * 255) + ',' +
          Math.round(values[3] * 255) + ',' + values[0] + ')';
      }
      if (values.length === 3) {
        return 'rgb(' + Math.round(values[0] * 255) + ',' + Math.round(values[1] * 255) + ',' +
          Math.round(values[2] * 255) + ')';
      }
    }
    return text;
  }

  private static resourceKey(value: string): string {
    const text = value.trim();
    if (text.startsWith('{StaticResource ') && text.endsWith('}')) {
      return text.substring(text.indexOf(' ') + 1, text.length - 1).trim();
    }
    return '';
  }

  private static spreadMethod(value: string): string {
    const method = value.toLowerCase();
    return method === 'reflect' || method === 'repeat' ? method : 'pad';
  }

  private static lineCap(value: string): string {
    const cap = value.toLowerCase();
    if (cap === 'round') {
      return 'round';
    }
    if (cap === 'square') {
      return 'square';
    }
    return 'butt';
  }

  private static lineJoin(value: string): string {
    const join = value.toLowerCase();
    if (join === 'round') {
      return 'round';
    }
    if (join === 'bevel') {
      return 'bevel';
    }
    return 'miter';
  }

  private static defaultAdvance(char: string, size: number): number {
    if (char === ' ' || char === '\t') {
      return size * 0.35;
    }
    const point = char.codePointAt(0);
    return point !== undefined && point > 255 ? size : size * 0.6;
  }

  private static nextId(context: XpsRenderContext, prefix: string): string {
    return prefix + context.nextId++;
  }

  private static fileName(path: string): string {
    const index = path.lastIndexOf('/');
    return index >= 0 ? path.substring(index + 1) : path;
  }

  private static collectDescendants(node: XpsXmlNode, name: string, result: XpsXmlNode[]): void {
    for (const child of node.children) {
      if (XpsXmlNode.sameName(child.name, name)) {
        result.push(child);
      }
      XpsRenderer.collectDescendants(child, name, result);
    }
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
