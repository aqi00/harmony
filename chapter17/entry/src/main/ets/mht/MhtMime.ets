/**
 * MHTML(MHT) 的 MIME 解析实现。
 *
 * MHTML 本质上是 RFC 822/MIME 格式：顶层是 multipart/related，各 part 用 boundary 分隔，
 * 每个 part 带 Content-Type / Content-Transfer-Encoding / Content-Location / Content-ID 头，
 * 正文可能是 quoted-printable、base64 或 7bit/8bit。
 *
 * 参考 koodo-reader 的做法（kookit 的 HtmlRender.parse 调用 mhtml2html 把 MHT 还原成单个 HTML），
 * 这里用字节级解析替代浏览器 DOM 方案，便于在 ArkTS 环境运行。
 */
import { util } from '@kit.ArkTS';

/** 一个 MIME part。 */
export class MhtPart {
  headers: Map<string, string> = new Map<string, string>();
  /** 小写、去参数，如 text/html、image/png、multipart/related */
  contentType: string = '';
  charset: string = '';
  /** base64 / quoted-printable / 7bit / 8bit / binary */
  transferEncoding: string = '';
  /** 去掉尖括号后的 Content-ID */
  contentId: string = '';
  contentLocation: string = '';
  /** 解码传输编码后的正文 */
  body: Uint8Array = new Uint8Array(0);
  /** 文本类 part 按 charset 解码后的字符串 */
  text: string = '';
  isText: boolean = false;
  isMultipart: boolean = false;
  /** multipart part 的子 boundary */
  boundary: string = '';

  header(name: string): string {
    const value = this.headers.get(name.toLowerCase());
    return value === undefined ? '' : value;
  }
}

/** 解析结果。 */
export class MhtDocument {
  rootHeaders: Map<string, string> = new Map<string, string>();
  /** 递归展开后的所有叶子 part */
  parts: Array<MhtPart> = [];
  /** 顶层 Snapshot-Content-Location，用于定位主 HTML part */
  snapshotLocation: string = '';
}

/** 字节/编码工具。 */
export class ByteUtil {
  static readonly CR: number = 0x0D;
  static readonly LF: number = 0x0A;

  /** ASCII 字符串转字节（仅用于 boundary 等 ASCII 常量）。 */
  static asciiBytes(text: string): Uint8Array {
    const out = new Uint8Array(text.length);
    for (let i = 0; i < text.length; i++) {
      out[i] = text.charCodeAt(i) & 0xFF;
    }
    return out;
  }

  /** 在字节数组中查找 ASCII 子串，返回下标，找不到返回 -1。 */
  static indexOfAscii(data: Uint8Array, needle: string, from: number): number {
    const len = data.length;
    const nLen = needle.length;
    if (nLen === 0 || len === 0) {
      return -1;
    }
    const first = needle.charCodeAt(0) & 0xFF;
    let i = from < 0 ? 0 : from;
    const max = len - nLen;
    while (i <= max) {
      if (data[i] === first) {
        let j = 1;
        while (j < nLen) {
          if (data[i + j] !== (needle.charCodeAt(j) & 0xFF)) {
            break;
          }
          j++;
        }
        if (j === nLen) {
          return i;
        }
      }
      i++;
    }
    return -1;
  }

  /**
   * 找到头部结束位置（空行之后正文的第一个字节下标），找不到返回 -1。
   * 同时兼容 CRLF 与 LF。
   */
  static findBodyStart(data: Uint8Array, from: number): number {
    let i = from;
    while (i < data.length - 1) {
      if (data[i] === ByteUtil.CR && i + 3 < data.length &&
        data[i + 1] === ByteUtil.LF && data[i + 2] === ByteUtil.CR && data[i + 3] === ByteUtil.LF) {
        return i + 4;
      }
      if (data[i] === ByteUtil.LF && data[i + 1] === ByteUtil.LF) {
        return i + 2;
      }
      i++;
    }
    return -1;
  }

  /** 去掉开头连续的 CR/LF。 */
  static trimLeadingNewlines(data: Uint8Array): Uint8Array {
    let start = 0;
    while (start < data.length && (data[start] === ByteUtil.CR || data[start] === ByteUtil.LF)) {
      start++;
    }
    return data.slice(start);
  }

  /** 按指定 charset 解码文本；charset 不支持时退回 UTF-8。 */
  static decodeText(bytes: Uint8Array, charset: string): string {
    if (bytes.length === 0) {
      return '';
    }
    const normalized = ByteUtil.normalizeCharset(charset);
    const candidates: Array<string> = [];
    if (normalized !== '') {
      candidates.push(normalized);
    }
    if (normalized !== 'utf-8') {
      candidates.push('utf-8');
    }
    for (let i = 0; i < candidates.length; i++) {
      try {
        const decoder = util.TextDecoder.create(candidates[i]);
        return decoder.decodeToString(bytes);
      } catch (e) {
        // 尝试下一个编码
      }
    }
    return '';
  }

  static decodeUtf8(bytes: Uint8Array): string {
    return ByteUtil.decodeText(bytes, 'utf-8');
  }

  static normalizeCharset(charset: string): string {
    let value = charset.trim().toLowerCase();
    if (value.startsWith('"') && value.endsWith('"') && value.length > 1) {
      value = value.substring(1, value.length - 1);
    }
    if (value === '' || value === 'utf8' || value === 'utf-8') {
      return 'utf-8';
    }
    if (value === 'gb2312' || value === 'gbk' || value === 'x-gbk') {
      return 'gbk';
    }
    if (value === 'gb18030') {
      return 'gb18030';
    }
    if (value === 'big5' || value === 'big5-hkscs') {
      return 'big5';
    }
    if (value === 'utf16' || value === 'utf-16') {
      return 'utf-16le';
    }
    return value;
  }

  /**
   * 从 HTML 头部嗅探 charset（MHT 里的 text/html part 常常没有 charset 参数）。
   */
  static sniffCharset(bytes: Uint8Array, fallback: string): string {
    const limit = Math.min(bytes.length, 4096);
    const head = ByteUtil.decodeUtf8(bytes.slice(0, limit));
    const metaCharset = head.match(/<meta[^>]+charset\s*=\s*["']?\s*([A-Za-z0-9_\-]+)/i);
    if (metaCharset !== null && metaCharset.length > 1) {
      return ByteUtil.normalizeCharset(metaCharset[1]);
    }
    const xmlEncoding = head.match(/<\?xml[^>]+encoding\s*=\s*["']([A-Za-z0-9_\-]+)["']/i);
    if (xmlEncoding !== null && xmlEncoding.length > 1) {
      return ByteUtil.normalizeCharset(xmlEncoding[1]);
    }
    return fallback;
  }

  static hexValue(byte: number): number {
    if (byte >= 0x30 && byte <= 0x39) {
      return byte - 0x30;
    }
    if (byte >= 0x41 && byte <= 0x46) {
      return byte - 0x41 + 10;
    }
    if (byte >= 0x61 && byte <= 0x66) {
      return byte - 0x61 + 10;
    }
    return -1;
  }

  /**
   * quoted-printable 解码：
   * "=XX" 转字节，"=\r\n" / "=\n" 是软换行（直接丢弃）。
   */
  static decodeQuotedPrintable(input: Uint8Array): Uint8Array {
    const out = new Uint8Array(input.length);
    let o = 0;
    let i = 0;
    while (i < input.length) {
      const b = input[i];
      if (b === 0x3D) {
        if (i + 1 < input.length) {
          const next = input[i + 1];
          if (next === ByteUtil.CR && i + 2 < input.length && input[i + 2] === ByteUtil.LF) {
            i += 3;
            continue;
          }
          if (next === ByteUtil.LF) {
            i += 2;
            continue;
          }
          if (i + 2 < input.length) {
            const high = ByteUtil.hexValue(next);
            const low = ByteUtil.hexValue(input[i + 2]);
            if (high >= 0 && low >= 0) {
              out[o] = high * 16 + low;
              o++;
              i += 3;
              continue;
            }
          }
        }
        out[o] = b;
        o++;
        i++;
      } else {
        out[o] = b;
        o++;
        i++;
      }
    }
    return out.slice(0, o);
  }

  /** base64 解码（自动跳过换行/空格）。 */
  static decodeBase64(input: Uint8Array): Uint8Array {
    let count = 0;
    for (let i = 0; i < input.length; i++) {
      const b = input[i];
      if (b !== 0x20 && b !== 0x09 && b !== 0x0A && b !== 0x0D) {
        count++;
      }
    }
    if (count === 0) {
      return new Uint8Array(0);
    }
    const clean = new Uint8Array(count);
    let o = 0;
    for (let i = 0; i < input.length; i++) {
      const b = input[i];
      if (b !== 0x20 && b !== 0x09 && b !== 0x0A && b !== 0x0D) {
        clean[o] = b;
        o++;
      }
    }
    let base64 = ByteUtil.decodeUtf8(clean);
    const mod = base64.length % 4;
    if (mod === 2) {
      base64 = base64 + '==';
    } else if (mod === 3) {
      base64 = base64 + '=';
    }
    try {
      const helper = new util.Base64Helper();
      return helper.decodeSync(base64);
    } catch (e) {
      console.info('ByteUtil.decodeBase64 failed: ' + String(e));
      return new Uint8Array(0);
    }
  }
}

/** MIME 头与 multipart 解析。 */
export class MhtParser {

  /** 解析整个 MHT 文件。 */
  static parse(bytes: Uint8Array): MhtDocument {
    const doc = new MhtDocument();

    // 1) 顶层头
    const bodyStart = ByteUtil.findBodyStart(bytes, 0);
    let headerText = '';
    let body: Uint8Array;
    if (bodyStart < 0) {
      // 没有头部分隔行：当成纯 HTML 兜底
      body = bytes;
    } else {
      headerText = ByteUtil.decodeUtf8(bytes.slice(0, bodyStart));
      body = bytes.slice(bodyStart);
    }
    doc.rootHeaders = MhtParser.parseHeaders(headerText);

    const contentTypeHeader = doc.rootHeaders.get('content-type');
    const contentHeader = contentTypeHeader === undefined ? '' : contentTypeHeader;
    const contentType = MhtParser.baseContentType(contentHeader);
    const boundary = MhtParser.headerParam(contentHeader, 'boundary');
    const snapshot = doc.rootHeaders.get('snapshot-content-location');
    doc.snapshotLocation = snapshot === undefined ? '' : snapshot.trim();

    // 2) 递归拆分 multipart
    if (contentType.startsWith('multipart/') && boundary !== '') {
      MhtParser.parseMultipart(body, boundary, doc.parts);
    }

    // 3) 非 multipart（或没写 boundary）时，整体当作一个 part；multipart 解析失败则直接返回空
    if (doc.parts.length === 0 && !contentType.startsWith('multipart/')) {
      const part = new MhtPart();
      part.headers = doc.rootHeaders;
      part.contentType = contentType === '' ? 'text/html' : contentType;
      part.charset = MhtParser.headerParam(contentHeader, 'charset');
      part.transferEncoding = MhtParser.header(
        doc.rootHeaders, 'content-transfer-encoding').toLowerCase();
      part.contentLocation = doc.snapshotLocation;
      const decoded = MhtParser.decodeBody(body, part.transferEncoding);
      part.body = decoded;
      if (MhtParser.isTextContentType(part.contentType)) {
        const charset = part.charset !== ''
          ? part.charset
          : ByteUtil.sniffCharset(decoded, 'utf-8');
        part.charset = charset;
        part.text = ByteUtil.decodeText(decoded, charset);
        part.isText = true;
      }
      doc.parts.push(part);
    }
    return doc;
  }

  /** 拆分 multipart 正文（叶子 part 会继续递归展开）。 */
  static parseMultipart(body: Uint8Array, boundary: string, out: Array<MhtPart>): void {
    const chunks = MhtParser.splitByBoundary(body, boundary);
    for (let i = 0; i < chunks.length; i++) {
      const part = MhtParser.parsePart(chunks[i]);
      if (part.isMultipart && part.boundary !== '') {
        MhtParser.parseMultipart(part.body, part.boundary, out);
      } else if (part.contentType !== '') {
        out.push(part);
      }
    }
  }

  /**
   * 按 "--boundary" 切分正文。
   * 只接受出现在行首的分隔符，并识别结尾的 "--"。
   */
  static splitByBoundary(body: Uint8Array, boundary: string): Array<Uint8Array> {
    const out: Array<Uint8Array> = [];
    const delimiter = '--' + boundary;
    const delimiterLength = delimiter.length;
    let searchFrom = 0;
    let partStart = -1;

    while (true) {
      const pos = ByteUtil.indexOfAscii(body, delimiter, searchFrom);
      if (pos < 0) {
        break;
      }
      // 必须位于行首
      if (pos !== 0 && body[pos - 1] !== ByteUtil.LF && body[pos - 1] !== ByteUtil.CR) {
        searchFrom = pos + delimiterLength;
        continue;
      }
      // 找到分隔符所在行的行尾
      let lineEnd = pos;
      while (lineEnd < body.length && body[lineEnd] !== ByteUtil.LF) {
        lineEnd++;
      }
      const isClose = pos + delimiterLength + 1 < body.length &&
        body[pos + delimiterLength] === 0x2D && body[pos + delimiterLength + 1] === 0x2D;

      if (partStart >= 0) {
        out.push(body.slice(partStart, pos));
      }
      if (isClose || lineEnd >= body.length) {
        break;
      }
      partStart = lineEnd + 1;
      searchFrom = lineEnd + 1;
    }
    return out;
  }

  /** 解析单个 part（头 + 正文）。 */
  static parsePart(rawInput: Uint8Array): MhtPart {
    const part = new MhtPart();
    const raw = ByteUtil.trimLeadingNewlines(rawInput);
    const bodyStart = ByteUtil.findBodyStart(raw, 0);

    let headerText = '';
    let bodyBytes: Uint8Array;
    if (bodyStart < 0) {
      // 没有正文分隔行：整个 part 都是头（或纯数据）
      headerText = ByteUtil.decodeUtf8(raw);
      bodyBytes = new Uint8Array(0);
    } else {
      headerText = ByteUtil.decodeUtf8(raw.slice(0, bodyStart));
      // 不裁剪结尾的 CR/LF：binary/8bit part 需要保留原始字节；base64 解码会自动忽略空白
      bodyBytes = raw.slice(bodyStart);
    }

    part.headers = MhtParser.parseHeaders(headerText);
    const contentTypeHeader = MhtParser.header(part.headers, 'content-type');
    part.contentType = MhtParser.baseContentType(contentTypeHeader);
    part.charset = MhtParser.headerParam(contentTypeHeader, 'charset');
    part.transferEncoding = MhtParser.header(part.headers, 'content-transfer-encoding').toLowerCase();
    part.contentId = MhtParser.stripAngles(MhtParser.header(part.headers, 'content-id'));
    part.contentLocation = MhtParser.header(part.headers, 'content-location').trim();

    if (part.contentType.startsWith('multipart/')) {
      part.isMultipart = true;
      part.boundary = MhtParser.headerParam(contentTypeHeader, 'boundary');
      part.body = bodyBytes;
      return part;
    }

    const decoded = MhtParser.decodeBody(bodyBytes, part.transferEncoding);
    part.body = decoded;
    if (MhtParser.isTextContentType(part.contentType)) {
      const charset = part.charset !== ''
        ? part.charset
        : ByteUtil.sniffCharset(decoded, 'utf-8');
      part.charset = charset;
      part.text = ByteUtil.decodeText(decoded, charset);
      part.isText = true;
    }
    return part;
  }

  static decodeBody(body: Uint8Array, transferEncoding: string): Uint8Array {
    const encoding = transferEncoding.trim().toLowerCase();
    if (encoding === 'base64') {
      return ByteUtil.decodeBase64(body);
    }
    if (encoding === 'quoted-printable') {
      return ByteUtil.decodeQuotedPrintable(body);
    }
    return body;
  }

  /** 解析头文本为 Map（key 小写，支持折行续行）。 */
  static parseHeaders(headerText: string): Map<string, string> {
    const map = new Map<string, string>();
    if (headerText === '') {
      return map;
    }
    const lines = headerText.split(/\r?\n/);
    let currentKey = '';
    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];
      if (line.length === 0) {
        continue;
      }
      const first = line.charAt(0);
      if ((first === ' ' || first === '\t') && currentKey !== '') {
        const prev = map.get(currentKey);
        map.set(currentKey, (prev === undefined ? '' : prev) + ' ' + line.trim());
        continue;
      }
      const colon = line.indexOf(':');
      if (colon <= 0) {
        continue;
      }
      currentKey = line.substring(0, colon).trim().toLowerCase();
      map.set(currentKey, line.substring(colon + 1).trim());
    }
    return map;
  }

  static header(headers: Map<string, string>, name: string): string {
    const value = headers.get(name.toLowerCase());
    return value === undefined ? '' : value;
  }

  /** 取 Content-Type 的基础类型，如 "text/html"。 */
  static baseContentType(value: string): string {
    const idx = value.indexOf(';');
    const base = idx >= 0 ? value.substring(0, idx) : value;
    return base.trim().toLowerCase();
  }

  /** 取 Content-Type 里的参数，如 charset、boundary。 */
  static headerParam(value: string, paramName: string): string {
    if (value === '') {
      return '';
    }
    const pattern = new RegExp(paramName + '\\s*=\\s*(?:"([^"]*)"|([^;\\s]+))', 'i');
    const matched = value.match(pattern);
    if (matched === null) {
      return '';
    }
    if (matched.length > 1 && matched[1] !== undefined) {
      return matched[1].trim();
    }
    if (matched.length > 2 && matched[2] !== undefined) {
      return matched[2].trim();
    }
    return '';
  }

  static stripAngles(value: string): string {
    let text = value.trim();
    if (text.startsWith('<')) {
      text = text.substring(1);
    }
    if (text.endsWith('>')) {
      text = text.substring(0, text.length - 1);
    }
    return text.trim();
  }

  static isTextContentType(contentType: string): boolean {
    if (contentType.startsWith('text/')) {
      return true;
    }
    return contentType === 'application/xhtml+xml' ||
      contentType === 'application/xml' ||
      contentType === 'application/json' ||
      contentType === 'image/svg+xml';
  }
}
