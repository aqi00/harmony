import {
  BlockKind,
  BlockNode,
  InlineKind,
  InlineNode,
  InlineSegment,
  MarkdownListItem,
  OutlineItem
} from './MarkdownTypes';

/** 围栏代码起始信息。 */
class FenceInfo {
  marker: string = '';
  language: string = '';
}

/** ATX 标题匹配结果。 */
class HeadingInfo {
  level: number = 0;
  text: string = '';
}

/** 列表项匹配结果。 */
class ListItemMatch {
  indent: number = 0;
  ordered: boolean = false;
  number: number = 1;
  content: string = '';
}

/** 列表项内容（去掉任务框后）。 */
class ListItemContent {
  text: string = '';
  checked: number = -1;
}

/** 列表解析结果。 */
class ParsedList {
  node: BlockNode;
  next: number;

  constructor(node: BlockNode, next: number) {
    this.node = node;
    this.next = next;
  }
}

/** 表格解析结果。 */
class ParsedTable {
  node: BlockNode;
  next: number;

  constructor(node: BlockNode, next: number) {
    this.node = node;
    this.next = next;
  }
}

/** 链接解析结果。 */
class ParsedLink {
  label: string = '';
  href: string = '';
  end: number = 0;
}

/**
 * 轻量 Markdown 解析器（原生 ArkTS 实现，替代 Android 端 WebView + markdown-it）。
 * 支持：front-matter 跳过、ATX/Setext 标题、围栏代码、引用、列表（含任务框）、
 * 表格（含对齐）、分隔线、段落；行内支持转义/代码/图片/链接/自动链接/加粗/斜体/删除线。
 * HTML 块与内联标签出于安全考虑不渲染。
 */
export class MarkdownParser {
  static parse(source: string): BlockNode[] {
    const normalized = source.replace(/\r\n?/g, '\n');
    const lines = normalized.split('\n');
    let start = 0;
    // 跳过 front-matter
    if (lines.length > 0 && lines[0].trim() === '---') {
      let end = -1;
      for (let k = 1; k < lines.length; k++) {
        const trimmed = lines[k].trim();
        if (trimmed === '---' || trimmed === '...') {
          end = k;
          break;
        }
      }
      if (end > 0) {
        start = end + 1;
      }
    }
    return MarkdownParser.parseBlocks(lines.slice(start));
  }

  /** 提取标题大纲。 */
  static extractOutline(blocks: BlockNode[]): OutlineItem[] {
    const outline: OutlineItem[] = [];
    for (let i = 0; i < blocks.length; i++) {
      const block = blocks[i];
      if (block.kind === BlockKind.HEADING) {
        let text = block.plainText.trim();
        if (text.length === 0) {
          text = MarkdownParser.inlinePlainText(block.inlines).trim();
        }
        outline.push(new OutlineItem(block.level, text, i));
      }
    }
    return outline;
  }

  /** 搜索命中块（返回块索引）。 */
  static search(blocks: BlockNode[], query: string): number[] {
    const keyword = query.trim().toLowerCase();
    const hits: number[] = [];
    if (keyword.length === 0) {
      return hits;
    }
    for (let i = 0; i < blocks.length; i++) {
      const plain = MarkdownParser.blockPlainText(blocks[i]).toLowerCase();
      if (plain.indexOf(keyword) >= 0) {
        hits.push(i);
      }
    }
    return hits;
  }

  /** 搜索命中块（带上下文片段，供结果面板展示）。 */
  static searchBlocks(blocks: BlockNode[], query: string): OutlineItem[] {
    const keyword = query.trim().toLowerCase();
    const results: OutlineItem[] = [];
    if (keyword.length === 0) {
      return results;
    }
    for (let i = 0; i < blocks.length; i++) {
      const plain = MarkdownParser.blockPlainText(blocks[i]);
      const lower = plain.toLowerCase();
      const at = lower.indexOf(keyword);
      if (at >= 0) {
        const start = Math.max(0, at - 20);
        const end = Math.min(plain.length, at + keyword.length + 30);
        let snippet = plain.substring(start, end).replace(/\n/g, ' ');
        if (start > 0) {
          snippet = '…' + snippet;
        }
        if (end < plain.length) {
          snippet = snippet + '…';
        }
        results.push(new OutlineItem(0, snippet, i));
      }
    }
    return results;
  }

  /** 把行内节点树压平成带最终样式的片段。 */
  static flatten(nodes: InlineNode[]): InlineSegment[] {
    const segments: InlineSegment[] = [];
    MarkdownParser.flattenInto(nodes, segments, false, false, false, '');
    return segments;
  }

  static blockPlainText(block: BlockNode): string {
    switch (block.kind) {
      case BlockKind.HEADING:
      case BlockKind.PARAGRAPH:
        return block.plainText;
      case BlockKind.CODE:
        return block.code;
      case BlockKind.DIVIDER:
        return '';
      case BlockKind.TABLE: {
        let text = '';
        for (let r = 0; r < block.rows.length; r++) {
          const row = block.rows[r];
          for (let c = 0; c < row.length; c++) {
            text += MarkdownParser.inlinePlainText(row[c]) + ' ';
          }
          text += '\n';
        }
        return text;
      }
      case BlockKind.QUOTE: {
        let text = '';
        for (let i = 0; i < block.children.length; i++) {
          text += MarkdownParser.blockPlainText(block.children[i]) + '\n';
        }
        return text;
      }
      case BlockKind.LIST: {
        let text = '';
        for (let i = 0; i < block.items.length; i++) {
          text += MarkdownParser.listItemPlainText(block.items[i]) + '\n';
        }
        return text;
      }
      default:
        return block.plainText;
    }
  }

  // ---------------- 块级解析 ----------------

  private static parseBlocks(lines: string[]): BlockNode[] {
    const blocks: BlockNode[] = [];
    let i = 0;
    while (i < lines.length) {
      const line = lines[i];
      if (MarkdownParser.isBlank(line)) {
        i++;
        continue;
      }

      // 围栏代码
      const fence = MarkdownParser.matchFence(line);
      if (fence !== undefined) {
        const codeLines: string[] = [];
        i++;
        while (i < lines.length && !MarkdownParser.isClosingFence(lines[i], fence.marker)) {
          codeLines.push(lines[i]);
          i++;
        }
        if (i < lines.length) {
          i++;
        }
        const node = new BlockNode(BlockKind.CODE);
        node.language = fence.language;
        node.code = codeLines.join('\n');
        node.plainText = node.code;
        blocks.push(node);
        continue;
      }

      // ATX 标题
      const heading = MarkdownParser.matchAtxHeading(line);
      if (heading !== undefined) {
        const node = new BlockNode(BlockKind.HEADING);
        node.level = heading.level;
        node.plainText = heading.text;
        node.inlines = MarkdownParser.parseInline(heading.text);
        blocks.push(node);
        i++;
        continue;
      }

      // 分隔线
      if (MarkdownParser.isThematicBreak(line)) {
        blocks.push(new BlockNode(BlockKind.DIVIDER));
        i++;
        continue;
      }

      // 引用
      if (/^\s{0,3}>/.test(line)) {
        const quoted: string[] = [];
        while (i < lines.length && /^\s{0,3}>/.test(lines[i])) {
          quoted.push(lines[i].replace(/^\s{0,3}>\s?/, ''));
          i++;
        }
        const node = new BlockNode(BlockKind.QUOTE);
        node.children = MarkdownParser.parseBlocks(quoted);
        blocks.push(node);
        continue;
      }

      // 表格
      if (i + 1 < lines.length && MarkdownParser.looksLikeTableRow(line) &&
        MarkdownParser.isTableSeparator(lines[i + 1])) {
        const table = MarkdownParser.parseTable(lines, i);
        blocks.push(table.node);
        i = table.next;
        continue;
      }

      // 列表
      if (MarkdownParser.matchListItem(line) !== undefined) {
        const list = MarkdownParser.parseList(lines, i);
        blocks.push(list.node);
        i = list.next;
        continue;
      }

      // HTML 块：整块跳过
      if (MarkdownParser.isHtmlBlockStart(line)) {
        i = MarkdownParser.skipHtmlBlock(lines, i);
        continue;
      }

      // 段落（同时判定 Setext 标题）
      const paragraphLines: string[] = [];
      let setextLevel = 0;
      while (i < lines.length && !MarkdownParser.isBlank(lines[i])) {
        const current = lines[i];
        if (paragraphLines.length === 1) {
          const level = MarkdownParser.matchSetext(current);
          if (level > 0) {
            setextLevel = level;
            i++;
            break;
          }
        }
        if (paragraphLines.length > 0 && MarkdownParser.startsNewBlock(current)) {
          break;
        }
        paragraphLines.push(current.trim());
        i++;
      }
      if (paragraphLines.length === 0) {
        // 兜底，避免死循环
        i++;
        continue;
      }
      if (setextLevel > 0) {
        const node = new BlockNode(BlockKind.HEADING);
        node.level = setextLevel;
        node.plainText = paragraphLines.join(' ');
        node.inlines = MarkdownParser.parseInline(node.plainText);
        blocks.push(node);
      } else {
        const node = new BlockNode(BlockKind.PARAGRAPH);
        node.plainText = paragraphLines.join('\n');
        node.inlines = MarkdownParser.parseInline(node.plainText);
        blocks.push(node);
      }
    }
    return blocks;
  }

  private static parseList(lines: string[], start: number): ParsedList {
    const node = new BlockNode(BlockKind.LIST);
    let ordered = false;
    let baseIndent = 0;
    const first = MarkdownParser.matchListItem(lines[start]);
    if (first !== undefined) {
      ordered = first.ordered;
      baseIndent = first.indent;
      node.start = first.number;
    }
    node.ordered = ordered;

    let i = start;
    let current: MarkdownListItem | undefined = undefined;
    while (i < lines.length) {
      const line = lines[i];
      if (MarkdownParser.isBlank(line)) {
        let j = i + 1;
        while (j < lines.length && MarkdownParser.isBlank(lines[j])) {
          j++;
        }
        if (j < lines.length) {
          const nextMatch = MarkdownParser.matchListItem(lines[j]);
          if (nextMatch !== undefined && nextMatch.ordered === ordered &&
            Math.abs(nextMatch.indent - baseIndent) <= 1) {
            i = j;
            continue;
          }
        }
        break;
      }

      const match = MarkdownParser.matchListItem(line);
      if (match !== undefined && match.ordered === ordered) {
        if (match.indent > baseIndent + 1) {
          // 子列表：收集缩进更深的行并递归
          const nestedLines: string[] = [];
          while (i < lines.length) {
            const nestedLine = lines[i];
            if (MarkdownParser.isBlank(nestedLine)) {
              break;
            }
            if (MarkdownParser.leadingSpaces(nestedLine) > baseIndent + 1) {
              nestedLines.push(MarkdownParser.dedent(nestedLine, baseIndent + 2));
              i++;
            } else {
              break;
            }
          }
          if (nestedLines.length > 0) {
            const nested = MarkdownParser.parseList(nestedLines, 0);
            if (current !== undefined) {
              for (let k = 0; k < nested.node.items.length; k++) {
                current.children.push(nested.node.items[k]);
              }
            }
          }
          continue;
        }
        if (match.indent < baseIndent - 1) {
          break;
        }
        const item = new MarkdownListItem();
        const content = MarkdownParser.parseListContent(match.content);
        item.checked = content.checked;
        item.inlines = MarkdownParser.parseInline(content.text);
        node.items.push(item);
        current = item;
        i++;
        continue;
      }

      // 列表项续行
      if (MarkdownParser.leadingSpaces(line) >= baseIndent + 2 && current !== undefined) {
        const extra = line.trim();
        if (extra.length > 0) {
          current.inlines.push(new InlineNode(InlineKind.TEXT, ' '));
          const more = MarkdownParser.parseInline(extra);
          for (let k = 0; k < more.length; k++) {
            current.inlines.push(more[k]);
          }
        }
        i++;
        continue;
      }
      break;
    }

    let plain = '';
    for (let i2 = 0; i2 < node.items.length; i2++) {
      plain += MarkdownParser.listItemPlainText(node.items[i2]) + '\n';
    }
    node.plainText = plain;
    return new ParsedList(node, i);
  }

  private static parseTable(lines: string[], start: number): ParsedTable {
    const node = new BlockNode(BlockKind.TABLE);
    const headerCells = MarkdownParser.splitTableRow(lines[start]);
    const separatorCells = MarkdownParser.splitTableRow(lines[start + 1]);
    const aligns: string[] = [];
    for (let c = 0; c < headerCells.length; c++) {
      const sep = c < separatorCells.length ? separatorCells[c].trim() : '---';
      if (/^:.*:$/.test(sep)) {
        aligns.push('center');
      } else if (/^:/.test(sep)) {
        aligns.push('left');
      } else if (/:$/.test(sep)) {
        aligns.push('right');
      } else {
        aligns.push('left');
      }
    }
    node.aligns = aligns;

    const headerRow: InlineNode[][] = [];
    for (let c = 0; c < headerCells.length; c++) {
      headerRow.push(MarkdownParser.parseInline(headerCells[c].trim()));
    }
    node.rows.push(headerRow);

    let i = start + 2;
    while (i < lines.length && !MarkdownParser.isBlank(lines[i]) && MarkdownParser.looksLikeTableRow(lines[i])) {
      const cells = MarkdownParser.splitTableRow(lines[i]);
      const row: InlineNode[][] = [];
      for (let c = 0; c < headerCells.length; c++) {
        const value = c < cells.length ? cells[c].trim() : '';
        row.push(MarkdownParser.parseInline(value));
      }
      node.rows.push(row);
      i++;
    }

    let plain = '';
    for (let r = 0; r < node.rows.length; r++) {
      const row = node.rows[r];
      for (let c = 0; c < row.length; c++) {
        plain += MarkdownParser.inlinePlainText(row[c]) + ' ';
      }
      plain += '\n';
    }
    node.plainText = plain;
    return new ParsedTable(node, i);
  }

  // ---------------- 行内解析 ----------------

  private static parseInline(text: string): InlineNode[] {
    const nodes: InlineNode[] = [];
    let buffer = '';
    let i = 0;
    while (i < text.length) {
      const ch = text.charAt(i);

      if (ch === '\\' && i + 1 < text.length && MarkdownParser.isEscapable(text.charAt(i + 1))) {
        buffer += text.charAt(i + 1);
        i += 2;
        continue;
      }

      if (ch === '\n') {
        MarkdownParser.flushBuffer(nodes, buffer);
        buffer = '';
        nodes.push(new InlineNode(InlineKind.BREAK));
        i++;
        continue;
      }

      if (ch === '`') {
        const run = MarkdownParser.countRun(text, i, '`');
        const delimiter = text.substring(i, i + run);
        const close = MarkdownParser.findClosingDelimiter(text, i + run, delimiter);
        if (close >= 0) {
          MarkdownParser.flushBuffer(nodes, buffer);
          buffer = '';
          nodes.push(new InlineNode(InlineKind.CODE, text.substring(i + run, close).trim()));
          i = close + run;
          continue;
        }
        buffer += delimiter;
        i += run;
        continue;
      }

      if (ch === '!' && i + 1 < text.length && text.charAt(i + 1) === '[') {
        const parsed = MarkdownParser.tryParseLink(text, i + 1);
        if (parsed !== undefined) {
          MarkdownParser.flushBuffer(nodes, buffer);
          buffer = '';
          nodes.push(new InlineNode(InlineKind.IMAGE, parsed.label, [], parsed.href));
          i = parsed.end;
          continue;
        }
      }

      if (ch === '[') {
        const parsed = MarkdownParser.tryParseLink(text, i);
        if (parsed !== undefined) {
          MarkdownParser.flushBuffer(nodes, buffer);
          buffer = '';
          nodes.push(new InlineNode(InlineKind.LINK, '', MarkdownParser.parseInline(parsed.label), parsed.href));
          i = parsed.end;
          continue;
        }
      }

      if (ch === '<') {
        const close = text.indexOf('>', i + 1);
        if (close > i) {
          const inner = text.substring(i + 1, close);
          if (/^(https?:\/\/|mailto:)/i.test(inner)) {
            MarkdownParser.flushBuffer(nodes, buffer);
            buffer = '';
            const label: InlineNode[] = [new InlineNode(InlineKind.TEXT, inner)];
            nodes.push(new InlineNode(InlineKind.LINK, '', label, inner));
          }
          // HTML 标签不渲染
          i = close + 1;
          continue;
        }
      }

      if (ch === '*' || ch === '_') {
        const run = MarkdownParser.countRun(text, i, ch);
        const useStrong = run >= 2;
        const length = useStrong ? 2 : 1;
        const delimiter = text.substring(i, i + length);
        const close = MarkdownParser.findClosingDelimiter(text, i + length, delimiter);
        if (close >= 0) {
          const innerText = text.substring(i + length, close);
          if (innerText.length > 0) {
            MarkdownParser.flushBuffer(nodes, buffer);
            buffer = '';
            const children = MarkdownParser.parseInline(innerText);
            nodes.push(new InlineNode(useStrong ? InlineKind.STRONG : InlineKind.EM, '', children));
            i = close + length;
            continue;
          }
        }
        buffer += delimiter;
        i += length;
        continue;
      }

      if (ch === '~' && text.substring(i, i + 2) === '~~') {
        const close = MarkdownParser.findClosingDelimiter(text, i + 2, '~~');
        if (close >= 0) {
          const innerText = text.substring(i + 2, close);
          if (innerText.length > 0) {
            MarkdownParser.flushBuffer(nodes, buffer);
            buffer = '';
            nodes.push(new InlineNode(InlineKind.DEL, '', MarkdownParser.parseInline(innerText)));
            i = close + 2;
            continue;
          }
        }
        buffer += '~~';
        i += 2;
        continue;
      }

      buffer += ch;
      i++;
    }
    MarkdownParser.flushBuffer(nodes, buffer);
    return nodes;
  }

  private static flattenInto(nodes: InlineNode[], out: InlineSegment[], bold: boolean, italic: boolean,
    strike: boolean, href: string): void {
    for (let i = 0; i < nodes.length; i++) {
      const node = nodes[i];
      switch (node.kind) {
        case InlineKind.TEXT:
          out.push(new InlineSegment(node.text, bold, italic, strike, false, href));
          break;
        case InlineKind.CODE:
          out.push(new InlineSegment(node.text, bold, italic, strike, true, href));
          break;
        case InlineKind.STRONG:
          MarkdownParser.flattenInto(node.children, out, true, italic, strike, href);
          break;
        case InlineKind.EM:
          MarkdownParser.flattenInto(node.children, out, bold, true, strike, href);
          break;
        case InlineKind.DEL:
          MarkdownParser.flattenInto(node.children, out, bold, italic, true, href);
          break;
        case InlineKind.LINK:
          MarkdownParser.flattenInto(node.children, out, bold, italic, strike, node.href);
          break;
        case InlineKind.IMAGE: {
          // 参数顺序与 InlineSegment(text, bold, italic, strike, code, href, imageSrc, alt) 一致
          const imageSegment: InlineSegment =
            new InlineSegment('', bold, italic, strike, false, '', node.href, node.text);
          out.push(imageSegment);
          break;
        }
        case InlineKind.BREAK:
          out.push(new InlineSegment('\n', bold, italic, strike, false, href));
          break;
        default:
          break;
      }
    }
  }

  private static inlinePlainText(nodes: InlineNode[]): string {
    let text = '';
    for (let i = 0; i < nodes.length; i++) {
      const node = nodes[i];
      switch (node.kind) {
        case InlineKind.TEXT:
        case InlineKind.CODE:
          text += node.text;
          break;
        case InlineKind.IMAGE:
          text += node.text;
          break;
        case InlineKind.BREAK:
          text += ' ';
          break;
        default:
          text += MarkdownParser.inlinePlainText(node.children);
          break;
      }
    }
    return text;
  }

  private static listItemPlainText(item: MarkdownListItem): string {
    let text = MarkdownParser.inlinePlainText(item.inlines);
    for (let i = 0; i < item.children.length; i++) {
      text += '\n' + MarkdownParser.listItemPlainText(item.children[i]);
    }
    return text;
  }

  private static flushBuffer(nodes: InlineNode[], buffer: string): void {
    if (buffer.length > 0) {
      nodes.push(new InlineNode(InlineKind.TEXT, buffer));
    }
  }

  private static tryParseLink(text: string, bracketIndex: number): ParsedLink | undefined {
    if (text.charAt(bracketIndex) !== '[') {
      return undefined;
    }
    const closeBracket = text.indexOf(']', bracketIndex + 1);
    if (closeBracket < 0) {
      return undefined;
    }
    if (closeBracket + 1 >= text.length || text.charAt(closeBracket + 1) !== '(') {
      return undefined;
    }
    const openParen = closeBracket + 1;
    const closeParen = text.indexOf(')', openParen + 1);
    if (closeParen < 0) {
      return undefined;
    }
    const target = text.substring(openParen + 1, closeParen).trim();
    let href = target;
    const space = target.indexOf(' ');
    if (space > 0) {
      href = target.substring(0, space);
    }
    if (href.length > 1 && href.charAt(0) === '<' && href.charAt(href.length - 1) === '>') {
      href = href.substring(1, href.length - 1);
    }
    const parsed = new ParsedLink();
    parsed.label = text.substring(bracketIndex + 1, closeBracket);
    parsed.href = href;
    parsed.end = closeParen + 1;
    return parsed;
  }

  // ---------------- 行级判定工具 ----------------

  private static isBlank(line: string): boolean {
    return line.trim().length === 0;
  }

  private static isEscapable(ch: string): boolean {
    return /^[!-/:-@\[-`{-~]$/.test(ch);
  }

  private static countRun(text: string, start: number, ch: string): number {
    let i = start;
    while (i < text.length && text.charAt(i) === ch) {
      i++;
    }
    return i - start;
  }

  private static findClosingDelimiter(text: string, from: number, delimiter: string): number {
    let idx = text.indexOf(delimiter, from);
    while (idx >= 0) {
      if (idx > 0 && text.charAt(idx - 1) === '\\') {
        idx = text.indexOf(delimiter, idx + delimiter.length);
        continue;
      }
      return idx;
    }
    return -1;
  }

  private static matchFence(line: string): FenceInfo | undefined {
    const matched = line.match(/^\s{0,3}(`{3,}|~{3,})(.*)$/);
    if (matched === null) {
      return undefined;
    }
    const info = new FenceInfo();
    info.marker = matched[1];
    const rest = matched[2].trim();
    const space = rest.indexOf(' ');
    info.language = space > 0 ? rest.substring(0, space) : rest;
    return info;
  }

  private static isClosingFence(line: string, marker: string): boolean {
    const trimmed = line.trim();
    if (trimmed.length < marker.length) {
      return false;
    }
    if (trimmed.substring(0, marker.length) !== marker) {
      return false;
    }
    const rest = trimmed.substring(marker.length).trim();
    return rest.length === 0;
  }

  private static matchAtxHeading(line: string): HeadingInfo | undefined {
    const matched = line.match(/^\s{0,3}(#{1,6})(\s+(.*))?$/);
    if (matched === null) {
      return undefined;
    }
    const info = new HeadingInfo();
    info.level = matched[1].length;
    let content = matched[3] !== undefined ? matched[3] : '';
    content = content.replace(/\s+#+\s*$/, '').trim();
    info.text = content;
    return info;
  }

  private static matchSetext(line: string): number {
    const matched = line.match(/^\s{0,3}(=+|-+)\s*$/);
    if (matched === null) {
      return 0;
    }
    return matched[1].charAt(0) === '=' ? 1 : 2;
  }

  private static isThematicBreak(line: string): boolean {
    return /^\s{0,3}((\*[ \t]*){3,}|(-[ \t]*){3,}|(_[ \t]*){3,})$/.test(line);
  }

  private static matchListItem(line: string): ListItemMatch | undefined {
    const matched = line.match(/^(\s*)([-*+]|(\d{1,9})[.)])\s+(.*)$/);
    if (matched === null) {
      return undefined;
    }
    const info = new ListItemMatch();
    info.indent = MarkdownParser.leadingSpaces(matched[1]);
    const marker = matched[2];
    info.ordered = marker.charAt(0) >= '0' && marker.charAt(0) <= '9';
    if (info.ordered) {
      const numberText = matched[3] !== undefined ? matched[3] : '';
      info.number = numberText.length > 0 ? parseInt(numberText, 10) : 1;
    }
    info.content = matched[4];
    return info;
  }

  private static parseListContent(content: string): ListItemContent {
    const result = new ListItemContent();
    const matched = content.match(/^\s*\[([ xX])\]\s+(.*)$/);
    if (matched !== null) {
      result.checked = matched[1].toLowerCase() === 'x' ? 1 : 0;
      result.text = matched[2];
    } else {
      result.text = content;
    }
    return result;
  }

  private static looksLikeTableRow(line: string): boolean {
    return line.indexOf('|') >= 0 && line.trim().length > 0;
  }

  private static isTableSeparator(line: string): boolean {
    if (line.indexOf('-') < 0 || line.indexOf('|') < 0) {
      return false;
    }
    const cells = MarkdownParser.splitTableRow(line);
    if (cells.length === 0) {
      return false;
    }
    for (let i = 0; i < cells.length; i++) {
      const cell = cells[i].trim();
      if (cell.length === 0) {
        continue;
      }
      if (!/^:?-+:?$/.test(cell)) {
        return false;
      }
    }
    return true;
  }

  private static splitTableRow(line: string): string[] {
    let body = line.trim();
    if (body.charAt(0) === '|') {
      body = body.substring(1);
    }
    if (body.length > 0 && body.charAt(body.length - 1) === '|') {
      body = body.substring(0, body.length - 1);
    }
    return body.split('|');
  }

  private static isHtmlBlockStart(line: string): boolean {
    return /^\s{0,3}(<!--|<\/?[a-zA-Z][a-zA-Z0-9-]*)/.test(line);
  }

  private static skipHtmlBlock(lines: string[], start: number): number {
    const first = lines[start];
    let i = start + 1;
    if (first.indexOf('<!--') >= 0 && first.indexOf('-->') < 0) {
      while (i < lines.length) {
        if (lines[i].indexOf('-->') >= 0) {
          return i + 1;
        }
        i++;
      }
      return i;
    }
    while (i < lines.length && !MarkdownParser.isBlank(lines[i])) {
      i++;
    }
    return i;
  }

  private static startsNewBlock(line: string): boolean {
    if (MarkdownParser.matchFence(line) !== undefined) {
      return true;
    }
    if (MarkdownParser.matchAtxHeading(line) !== undefined) {
      return true;
    }
    if (MarkdownParser.isThematicBreak(line)) {
      return true;
    }
    if (/^\s{0,3}>/.test(line)) {
      return true;
    }
    if (MarkdownParser.matchListItem(line) !== undefined) {
      return true;
    }
    return MarkdownParser.isHtmlBlockStart(line);
  }

  private static leadingSpaces(text: string): number {
    let count = 0;
    for (let i = 0; i < text.length; i++) {
      const ch = text.charAt(i);
      if (ch === ' ') {
        count += 1;
      } else if (ch === '\t') {
        count += 4;
      } else {
        break;
      }
    }
    return count;
  }

  private static dedent(line: string, count: number): string {
    let index = 0;
    let consumed = 0;
    while (index < line.length && consumed < count) {
      const ch = line.charAt(index);
      if (ch === ' ') {
        consumed += 1;
        index += 1;
      } else if (ch === '\t') {
        consumed += 4;
        index += 1;
      } else {
        break;
      }
    }
    return line.substring(index);
  }
}
