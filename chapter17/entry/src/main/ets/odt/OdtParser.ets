import { XmlLite } from './XmlLite';
import { OdtStyles } from './OdtStyles';
import { OdtMeta } from './OdtMeta';
import { OdtRenderer } from './OdtRenderer';
import { ZipUtils } from './ZipUtils';
import { FileUtil } from './FileUtil';
import { TxtUtils } from './TxtUtils';

/** 解析结果。 */
export interface ParseResult {
  success: boolean;
  /** 完整 HTML 文本 */
  html: string;
  /** 落盘后的 HTML 路径（给 Web 组件 loadUrl 用） */
  htmlPath: string;
  htmlUrl: string;
  /** 已导出的图片文件名 */
  images: string[];
  meta: OdtMeta;
  error?: string;
}

/**
 * ODT 解析入口 —— 对应 LibreraReader 的 org.ebookdroid.droids.OdtContext#openDocumentInner。
 *
 * 流程：
 *   ODT(ZIP) → content.xml + styles.xml + meta.xml
 *            → OdtStyles 解析样式继承
 *            → OdtRenderer 把 office:text 递归渲染成 HTML
 *            → 写出 content.html（图片放 images/ 子目录）交给 Web 组件显示
 */
export class OdtParser {

  /**
   * ODT → HTML。
   *
   * @param odtPath 沙箱内 ODT 文件绝对路径
   * @param outDir 输出目录（HTML 与 images 子目录都在这里）
   */
  static async convertToHtml(odtPath: string, outDir: string): Promise<ParseResult> {
    console.info('OdtParser.convertToHtml', odtPath, outDir);
    const imagesDir = outDir + '/images';
    FileUtil.ensureDir(imagesDir);

    let zip: ZipUtils | null = null;
    try {
      zip = ZipUtils.open(odtPath);
      const mimetype = (await zip.readText('mimetype')).trim();
      console.info('OdtParser mimetype =', mimetype);
      if (mimetype !== '' && mimetype.indexOf('application/vnd.oasis.opendocument.text') < 0) {
        return OdtParser.fail('不支持的 ODF 类型：' + mimetype);
      }

      const contentXml = await zip.readText('content.xml');
      if (TxtUtils.isEmpty(contentXml)) {
        return OdtParser.fail('content.xml 缺失或为空，可能不是有效的 ODT 文件');
      }
      const stylesXml = await zip.readText('styles.xml');
      const metaXml = await zip.readText('meta.xml');

      const doc = XmlLite.parse(contentXml);
      if (doc === null) {
        return OdtParser.fail('content.xml 解析失败');
      }
      const officeBody = doc.findFirst('office:body');
      const textBody = officeBody === null ? null : officeBody.child('office:text');
      if (textBody === null) {
        return OdtParser.fail('未找到 office:body/office:text，该文件不是文本文档');
      }

      const styles = OdtStyles.parse(stylesXml, contentXml);
      const meta = OdtMeta.parse(metaXml, stylesXml);

      const renderer = new OdtRenderer(styles);
      const bodyHtml = renderer.render(textBody);
      const images = await renderer.exportImages(zip, imagesDir);
      const html = OdtParser.composeHtml(meta, styles, bodyHtml + renderer.notesHtml());

      const htmlPath = outDir + '/content.html';
      FileUtil.writeText(htmlPath, html);
      console.info('OdtParser done. htmlLen =', html.length, ' images =', images.length);

      const result: ParseResult = {
        success: true,
        html: html,
        htmlPath: htmlPath,
        htmlUrl: 'file://' + htmlPath,
        images: images,
        meta: meta
      };
      return result;
    } catch (e) {
      console.info('OdtParser.convertToHtml failed', String(e));
      return OdtParser.fail(String(e));
    } finally {
      if (zip !== null) {
        zip.close();
      }
    }
  }

  private static fail(message: string): ParseResult {
    const result: ParseResult = {
      success: false,
      html: '',
      htmlPath: '',
      htmlUrl: '',
      images: [],
      meta: new OdtMeta(),
      error: message
    };
    return result;
  }

  /** 套一层页面骨架与基础 CSS（对应 LibreraReader 里 odf2html 生成的 html/head/style）。 */
  private static composeHtml(meta: OdtMeta, styles: OdtStyles, bodyHtml: string): string {
    const pageCss: string[] = [
      'background:#fff',
      'padding:14px 14px 40px',
      'line-height:1.65',
      'color:#222',
      'word-wrap:break-word',
      'overflow-wrap:break-word'
    ];
    const family = styles.baseFontFamilyCss();
    if (family !== '') {
      pageCss.push('font-family:' + family + ',sans-serif');
    }
    if (styles.baseFontSize !== '') {
      pageCss.push('font-size:' + styles.baseFontSize);
    }

    const css: string[] = [
      'html,body{margin:0;padding:0;background:#fff}',
      '.odt-page{' + pageCss.join(';') + '}',
      '.odt-page p{margin:0 0 0.6em 0}',
      '.odt-page h1,.odt-page h2,.odt-page h3,.odt-page h4,.odt-page h5,.odt-page h6{margin:0.7em 0 0.4em 0;line-height:1.35}',
      '.odt-page img{max-width:100%;height:auto}',
      '.odt-page table{border-collapse:collapse;width:100%;margin:0.5em 0;table-layout:fixed}',
      '.odt-page td,.odt-page th{border:1px solid #b0b0b0;padding:4px 6px;vertical-align:top;overflow-wrap:break-word;word-break:break-word}',
      '.odt-page ul,.odt-page ol{padding-left:1.5em;margin:0.3em 0}',
      '.odt-tab{display:inline-block;width:2em}',
      '.odt-frame{margin:0.6em 0}',
      '.odt-note-ref a{color:#0b6cff;text-decoration:none;font-size:0.75em;vertical-align:super}',
      '.odt-notes-sep{border:0;border-top:1px solid #ccc;margin:28px 0 10px}',
      '.odt-notes{font-size:0.85em;color:#444;padding:0 2px}',
      '.odt-notes-title{font-weight:bold;margin-bottom:8px}',
      '.odt-note{margin:0 0 8px 0}',
      '.odt-note-label{font-weight:bold;margin-right:4px}'
    ];

    const html: string[] = [
      '<!DOCTYPE html>',
      '<html><head>',
      '<meta charset="utf-8">',
      '<meta name="viewport" content="width=device-width,initial-scale=1">',
      '<title>' + OdtRenderer.escapeHtml(meta.title === '' ? 'ODT' : meta.title) + '</title>',
      '<style>' + css.join('\n') + '</style>',
      '</head><body>',
      '<div class="odt-page">',
      bodyHtml,
      '</div>',
      '</body></html>'
    ];
    return html.join('');
  }
}
