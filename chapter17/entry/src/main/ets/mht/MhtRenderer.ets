/**
 * MHT → 本地 HTML 渲染器。
 *
 * 思路与 koodo-reader 里 mhtml2html 的效果一致：把主 HTML part 抽出来，把其余 part 落盘成同级资源文件，
 * 再将 HTML/CSS 中的 cid: 引用和 Content-Location 绝对地址重写成本地相对路径。
 * 最终由 Web 组件直接加载 index.html。
 */
import { FileUtil } from './FileUtil';
import { MhtDocument, MhtPart } from './MhtMime';

/** 待落盘的资源。 */
class AssetJob {
  part: MhtPart;
  fileName: string;

  constructor(part: MhtPart, fileName: string) {
    this.part = part;
    this.fileName = fileName;
  }
}

export class MhtRenderResult {
  success: boolean = false;
  error: string = '';
  htmlPath: string = '';
  title: string = '';
  partCount: number = 0;
  assetCount: number = 0;
}

export class MhtRenderer {

  /** 解析结果落盘，返回 index.html 的绝对路径。 */
  static render(doc: MhtDocument, outDir: string): MhtRenderResult {
    const result = new MhtRenderResult();
    result.partCount = doc.parts.length;

    const main = MhtRenderer.pickMainPart(doc);
    if (main === null) {
      result.error = '未在 MHT 中找到 text/html 主文档';
      return result;
    }
    if (main.text.trim() === '') {
      result.error = '主 HTML 内容为空（可能编码不受支持）';
      return result;
    }

    // 快照拍摄时的布局宽度：按原宽度布局再整体缩放，避免行内 px 与 rem/vw 尺寸错位
    const layoutWidth = MhtRenderer.detectLayoutWidth(main.text);
    console.info('MhtRenderer: layoutWidth=' + layoutWidth + ' main=' + (main?.contentId || main?.contentLocation || 'unknown'));

    // 1) 为除主文档外的所有 part 分配本地文件名，并建立 cid / URL 映射
    const cidMap = new Map<string, string>();
    const urlMap = new Map<string, string>();
    const jobs: Array<AssetJob> = [];
    let index = 1;

    for (let i = 0; i < doc.parts.length; i++) {
      const part = doc.parts[i];
      if (part === main || part.contentType === '') {
        continue;
      }
      const fileName = 'res_' + index + '.' + MhtRenderer.extensionFor(part.contentType);
      index++;
      jobs.push(new AssetJob(part, fileName));

      if (part.contentId !== '') {
        cidMap.set(MhtRenderer.normalizeCid(part.contentId), fileName);
      }
      const location = part.contentLocation.trim();
      if (location !== '') {
        if (location.toLowerCase().startsWith('cid:')) {
          // Chromium 保存的 inline style 用 "Content-Location: cid:css-xxx@mhtml.blink"
          cidMap.set(MhtRenderer.normalizeCid(location), fileName);
        } else {
          MhtRenderer.addUrlMapping(urlMap, location, fileName);
        }
      }
    }

    // 2) 写资源文件
    FileUtil.ensureDir(outDir);
    FileUtil.clearDir(outDir);

    for (let i = 0; i < jobs.length; i++) {
      const job = jobs[i];
      const path = outDir + '/' + job.fileName;
      if (job.part.isText) {
        let text = MhtRenderer.rewriteReferences(job.part.text, cidMap, urlMap);
        if (job.part.contentType === 'text/css') {
          text = MhtRenderer.prepareCss(text);
        } else if (job.part.contentType === 'text/html' ||
          job.part.contentType === 'application/xhtml+xml') {
          text = MhtRenderer.prepareHtml(text, layoutWidth);
        }
        FileUtil.writeText(path, text);
      } else {
        FileUtil.writeBytes(path, job.part.body);
      }
    }

    // 3) 写主 HTML
    let html = MhtRenderer.rewriteReferences(main.text, cidMap, urlMap);
    html = MhtRenderer.prepareHtml(html, layoutWidth);
    const htmlPath = outDir + '/index.html';
    FileUtil.writeText(htmlPath, html);

    result.success = true;
    result.htmlPath = htmlPath;
    result.title = MhtRenderer.extractTitle(main.text);
    result.assetCount = jobs.length;
    return result;
  }

  /**
   * 探测快照拍摄时的布局宽度。
   * 优先取原始 <meta viewport> 的 width；否则统计行内 style 里 width/height 的 px 值众数。
   */
  static detectLayoutWidth(html: string): number {
    const viewportWidth = MhtRenderer.detectViewportWidth(html);
    if (viewportWidth > 0) {
      return viewportWidth;
    }
    const counts = new Map<number, number>();
    const tagRegex = /<[^>]+style\s*=\s*("[^"]*"|'[^']*')[^>]*>/gi;
    let tagMatch: RegExpExecArray | null = tagRegex.exec(html);
    while (tagMatch !== null) {
      const style = tagMatch[1];
      const pxRegex = /(?:^|[;\s"'])(?:width|height)\s*:\s*([0-9]+(?:\.[0-9]+)?)px/gi;
      let pxMatch: RegExpExecArray | null = pxRegex.exec(style);
      while (pxMatch !== null) {
        const value = Math.round(parseFloat(pxMatch[1]));
        if (value >= 300 && value <= 2000) {
          const oldCount = counts.get(value);
          counts.set(value, oldCount === undefined ? 1 : oldCount + 1);
        }
        pxMatch = pxRegex.exec(style);
      }
      tagMatch = tagRegex.exec(html);
    }
    let bestWidth = 0;
    let bestCount = 0;
    counts.forEach((count: number, width: number) => {
      if (count > bestCount || (count === bestCount && width > bestWidth)) {
        bestWidth = width;
        bestCount = count;
      }
    });
    return bestCount >= 3 ? bestWidth : 0;
  }

  /** 解析 <meta name="viewport"> 中的数值型 width；width=device-width 等返回 0。 */
  static detectViewportWidth(html: string): number {
    const regex = /<meta\b[^>]*name\s*=\s*["']?viewport["']?[^>]*>/gi;
    const matched = regex.exec(html);
    if (matched === null) {
      return 0;
    }
    const content = MhtRenderer.attrValue(matched[0], 'content');
    if (content === '') {
      return 0;
    }
    const widthRegex = /(?:^|[,;])\s*width\s*=\s*([0-9]+(?:\.[0-9]+)?)/i;
    const widthMatch = widthRegex.exec(content);
    if (widthMatch === null) {
      return 0;
    }
    const value = Math.round(parseFloat(widthMatch[1]));
    return value >= 300 && value <= 4000 ? value : 0;
  }

  /** 取标签中某个属性的值（支持双引号/单引号/无引号）。 */
  static attrValue(tag: string, name: string): string {
    const regex = new RegExp(name + '\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\'|([^\\s>]+))', 'i');
    const matched = regex.exec(tag);
    if (matched === null) {
      return '';
    }
    if (matched[1] !== undefined) {
      return matched[1];
    }
    if (matched[2] !== undefined) {
      return matched[2];
    }
    return matched[3] === undefined ? '' : matched[3];
  }

  /** 优先用 Snapshot-Content-Location 匹配主文档，否则取第一个 text/html。 */
  static pickMainPart(doc: MhtDocument): MhtPart | null {
    const snapshot = doc.snapshotLocation.trim().toLowerCase();
    if (snapshot !== '') {
      for (let i = 0; i < doc.parts.length; i++) {
        const part = doc.parts[i];
        if (part.contentType === 'text/html' &&
          part.contentLocation.trim().toLowerCase() === snapshot) {
          return part;
        }
      }
    }
    for (let i = 0; i < doc.parts.length; i++) {
      if (doc.parts[i].contentType === 'text/html') {
        return doc.parts[i];
      }
    }
    return null;
  }

  /** 统一 cid 形式：去掉 "cid:"、尖括号、URL 转义，并转小写。 */
  static normalizeCid(value: string): string {
    let cid = value.trim();
    if (cid.toLowerCase().startsWith('cid:')) {
      cid = cid.substring(4);
    }
    if (cid.startsWith('<')) {
      cid = cid.substring(1);
    }
    if (cid.endsWith('>')) {
      cid = cid.substring(0, cid.length - 1);
    }
    try {
      cid = decodeURIComponent(cid);
    } catch (e) {
      // 保留原值
    }
    return cid.trim().toLowerCase();
  }

  /** Content-Location 同时登记绝对地址、协议相对地址、basename 和 &amp; 转义形式。 */
  static addUrlMapping(urlMap: Map<string, string>, url: string, fileName: string): void {
    if (url === '') {
      return;
    }
    urlMap.set(url, fileName);
    if (url.startsWith('https://')) {
      urlMap.set('//' + url.substring(8), fileName);
    } else if (url.startsWith('http://')) {
      urlMap.set('//' + url.substring(7), fileName);
    }
    if (url.indexOf('&') >= 0) {
      urlMap.set(url.split('&').join('&amp;'), fileName);
    }
    // basename fallback：取最后一段路径（去掉 query/fragment）
    const slashIdx = url.lastIndexOf('/');
    if (slashIdx >= 0 && slashIdx < url.length - 1) {
      const basename = url.substring(slashIdx + 1);
      const cleanBasename = basename.split('?')[0].split('#')[0];
      if (cleanBasename.length > 0 && !cleanBasename.toLowerCase().startsWith('css-')) {
        urlMap.set(cleanBasename, fileName);
      }
    }
  }

  /** 把 cid: 引用、CSS url() 与已收录的绝对 URL 替换成本地文件名。 */
  static rewriteReferences(text: string, cidMap: Map<string, string>, urlMap: Map<string, string>): string {
    if (text === '') {
      return text;
    }
    let out = text;

    // 1) cid:xxx（HTML 属性 + CSS content 里都可能出现）
    out = out.replace(/cid:\s*([^"'\s)<>]+)/gi, (match: string, cid: string): string => {
      const fileName = cidMap.get(MhtRenderer.normalizeCid(cid));
      return fileName === undefined ? match : fileName;
    });

    // 2) CSS url('...') / url("...") / url(...)
    out = out.replace(/url\(\s*["']?([^"')\s]+)["']?\s*\)/gi,
      (match: string, url: string): string => {
        const lowerUrl = url.toLowerCase();
        if (lowerUrl.startsWith('data:') || lowerUrl.startsWith('blob:') ||
          lowerUrl.startsWith('about:') || lowerUrl === '') {
          return match;
        }
        // cid:xxx 形式
        if (lowerUrl.startsWith('cid:')) {
          const fn = cidMap.get(MhtRenderer.normalizeCid(url));
          if (fn !== undefined) {
            return 'url("' + fn + '")';
          }
          return match;
        }
        // 精确 URL 命中
        if (urlMap.has(url)) {
          return 'url("' + urlMap.get(url) + '")';
        }
        // 协议相对 form → 补 https:// 再查
        if (url.startsWith('//')) {
          const httpsKey = 'https:' + url;
          if (urlMap.has(httpsKey)) {
            return 'url("' + urlMap.get(httpsKey) + '")';
          }
          const httpKey = 'http:' + url;
          if (urlMap.has(httpKey)) {
            return 'url("' + urlMap.get(httpKey) + '")';
          }
        }
        // basename fallback
        const slashIdx = url.lastIndexOf('/');
        if (slashIdx >= 0 && slashIdx < url.length - 1) {
          const base = url.substring(slashIdx + 1).split('?')[0].split('#')[0];
          if (urlMap.has(base)) {
            return 'url("' + urlMap.get(base) + '")';
          }
        }
        return match;  // 保留原 URL，Web 组件网络可访问则加载
      });

    // 3) HTML 属性值：绝对 URL / 协议相对 / 相对路径都按 basename 整值改写成本地文件名
    //    （Word 另存的 MHT 用 src="file0320.files/image001.png" 这类相对路径，
    //     若只替换 basename 会留下不存在的目录前缀，必须整个属性值替换）
    out = out.replace(/(src|href|poster|data-src|data-original|background)\s*=\s*["']([^"']*)["']/gi,
      (match: string, attr: string, url: string): string => {
        const lowerUrl = url.toLowerCase();
        if (url === '' || lowerUrl.startsWith('data:') || lowerUrl.startsWith('cid:') ||
          lowerUrl.startsWith('blob:') || lowerUrl.startsWith('about:') ||
          lowerUrl.startsWith('javascript:') || lowerUrl.startsWith('mailto:') ||
          url.startsWith('#')) {
          return match;
        }
        // 精确 URL 命中
        if (urlMap.has(url)) {
          return attr + '="' + urlMap.get(url) + '"';
        }
        // 协议相对 → 补协议再查
        if (url.startsWith('//')) {
          if (urlMap.has('https:' + url)) {
            return attr + '="' + urlMap.get('https:' + url) + '"';
          }
          if (urlMap.has('http:' + url)) {
            return attr + '="' + urlMap.get('http:' + url) + '"';
          }
        }
        // basename fallback：整值替换，不保留相对目录前缀
        const slashIdx = url.lastIndexOf('/');
        const base = slashIdx >= 0 ? url.substring(slashIdx + 1) : url;
        const cleanBase = base.split('?')[0].split('#')[0];
        if (cleanBase !== '' && urlMap.has(cleanBase)) {
          return attr + '="' + urlMap.get(cleanBase) + '"';
        }
        return match;
      });

    // 4) 精确 URL 长优先替换（用于 srcset/JS 等上面没覆盖的上下文）
    //    只处理含路径的完整 URL，裸 basename 键不能全局替换，否则会破坏相对路径
    const keys: Array<string> = [];
    urlMap.forEach((fileName: string, url: string) => {
      keys.push(url);
    });
    keys.sort((a: string, b: string): number => b.length - a.length);
    for (let i = 0; i < keys.length; i++) {
      const url = keys[i];
      const fileName = urlMap.get(url);
      if (fileName === undefined || url.indexOf('/') < 0) {
        continue;
      }
      if (out.indexOf(url) >= 0) {
        out = out.split(url).join(fileName);
      }
    }
    return out;
  }

  /**
   * HTML 预处理：重写 charset / CSP / viewport，注入移动端基础样式。
   * @param layoutWidth 快照布局宽度；大于 0 时按原宽度布局由浏览器整体缩放
   */
  static prepareHtml(html: string, layoutWidth: number): string {
    let out = html;
    // 避免 <base> 让相对资源指回原站点
    out = out.replace(/<base\b[^>]*>/gi, '');
    // 资源本地化后 crossorigin/integrity 会让 file:// 加载走 CORS 而失败（ArkWeb 下基础 CSS 会整体丢失）
    out = out.replace(/\s+crossorigin(\s*=\s*("[^"]*"|'[^']*'|[^\s>]+))?/gi, '');
    out = out.replace(/\s+integrity(\s*=\s*("[^"]*"|'[^']*'|[^\s>]+))?/gi, '');
    // 去掉会阻断本地资源的 CSP
    out = out.replace(/<meta\b[^>]*content-security-policy[^>]*>/gi, '');
    // 去掉旧 charset 声明，统一改为 UTF-8
    out = out.replace(/<meta\b[^>]*charset\s*=[^>]*>/gi, '');
    out = out.replace(/<meta\b[^>]*http-equiv\s*=\s*["']?content-type["']?[^>]*>/gi, '');
    // 去掉原 viewport，统一重写
    out = out.replace(/<meta\b[^>]*name\s*=\s*["']?viewport["']?[^>]*>/gi, '');
    // 禁用 JS 后 <noscript> 会显示出来，去掉这类提示块
    out = out.replace(/<noscript\b[^>]*>[\s\S]*?<\/noscript>/gi, '');

    // 快照类页面按固定宽度布局，由浏览器整体缩放适配屏幕；
    // 探测不到布局宽度的普通文档（如 Word 另存的 MHT）按设备宽度重排，图片需约束到屏宽避免横向溢出
    let viewport: string;
    let flowCss = '';
    if (layoutWidth > 0) {
      viewport = '<meta name="viewport" content="width=' + layoutWidth +
        ',user-scalable=no,viewport-fit=cover">';
    } else {
      viewport = '<meta name="viewport" content="width=device-width,initial-scale=1">';
      flowCss = 'img{max-width:100%;height:auto;}';
    }

    const injection = '<meta charset="utf-8">' +
      viewport +
      '<style>html,body{max-width:100%;}body{-webkit-text-size-adjust:100%;}' + flowCss + '</style>';

    const lower = out.toLowerCase();
    const headEnd = lower.indexOf('</head>');
    if (headEnd >= 0) {
      return out.substring(0, headEnd) + injection + out.substring(headEnd);
    }
    const bodyStart = lower.indexOf('<body');
    if (bodyStart >= 0) {
      return out.substring(0, bodyStart) + injection + out.substring(bodyStart);
    }
    return injection + out;
  }

  /** CSS 预处理：去掉旧 @charset 声明，统一改为 UTF-8。 */
  static prepareCss(css: string): string {
    const cssOut = css.replace(/@charset\s+[^;]+;/gi, '');
    return '@charset "utf-8";\n' + cssOut;
  }

  static extractTitle(html: string): string {
    const matched = html.match(/<title[^>]*>([\s\S]*?)<\/title>/i);
    if (matched === null || matched.length < 2) {
      return '';
    }
    let title = matched[1];
    title = title.split('&amp;').join('&');
    title = title.split('&lt;').join('<');
    title = title.split('&gt;').join('>');
    title = title.split('&quot;').join('"');
    title = title.split('&#39;').join('\'');
    title = title.replace(/\s+/g, ' ').trim();
    if (title.length > 60) {
      title = title.substring(0, 60) + '…';
    }
    return title;
  }

  static extensionFor(contentType: string): string {
    const type = contentType.toLowerCase();
    if (type === 'text/css') {
      return 'css';
    }
    if (type === 'text/html' || type === 'application/xhtml+xml') {
      return 'html';
    }
    if (type === 'text/javascript' || type === 'application/javascript') {
      return 'js';
    }
    if (type === 'text/plain') {
      return 'txt';
    }
    if (type === 'image/png') {
      return 'png';
    }
    if (type === 'image/jpeg' || type === 'image/jpg') {
      return 'jpg';
    }
    if (type === 'image/gif') {
      return 'gif';
    }
    if (type === 'image/webp') {
      return 'webp';
    }
    if (type === 'image/avif') {
      return 'avif';
    }
    if (type === 'image/svg+xml') {
      return 'svg';
    }
    if (type === 'image/bmp') {
      return 'bmp';
    }
    if (type === 'image/x-icon' || type === 'image/vnd.microsoft.icon') {
      return 'ico';
    }
    if (type === 'image/heic' || type === 'image/heif') {
      return 'heic';
    }
    if (type === 'font/woff') {
      return 'woff';
    }
    if (type === 'font/woff2') {
      return 'woff2';
    }
    if (type === 'font/ttf' || type === 'application/x-font-ttf') {
      return 'ttf';
    }
    if (type === 'font/otf' || type === 'application/x-font-opentype') {
      return 'otf';
    }
    return 'bin';
  }
}
