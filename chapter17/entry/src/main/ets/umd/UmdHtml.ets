/**
 * UMD 正文转 HTML —— 用于交给 ArkWeb 渲染。
 */
import { util } from '@kit.ArkTS';
import { UmdBook } from './UmdBook';

export class UmdHtml {
  static escape(text: string): string {
    let out = '';
    for (let i = 0; i < text.length; i++) {
      const ch = text.charAt(i);
      if (ch === '&') {
        out += '&amp;';
      } else if (ch === '<') {
        out += '&lt;';
      } else if (ch === '>') {
        out += '&gt;';
      } else if (ch === '"') {
        out += '&quot;';
      } else {
        out += ch;
      }
    }
    return out;
  }

  private static head(title: string, extraStyle: string): string {
    return '<!DOCTYPE html><html><head><meta charset="utf-8">' +
      '<meta name="viewport" content="width=device-width,initial-scale=1">' +
      '<title>' + UmdHtml.escape(title) + '</title>' +
      '<style>' +
      'body{margin:0;padding:18px 16px 48px;background:#fff;color:#222;' +
      'font-family:"HarmonyOS Sans SC","Noto Sans CJK SC",sans-serif;font-size:18px;line-height:1.9}' +
      'h1{font-size:21px;margin:0 0 8px;color:#1a1a1a}' +
      'h2{font-size:17px;margin:26px 0 14px;color:#3a3a3a;font-weight:600}' +
      '.meta{font-size:13px;color:#8a8a8a;margin:0 0 20px}' +
      '.cover{text-align:center;margin:4px 0 22px}' +
      '.cover img{max-width:64%;border-radius:6px;box-shadow:0 2px 12px rgba(0,0,0,.2)}' +
      'p{margin:0 0 .85em;text-indent:2em;text-align:justify}' +
      '.tip{color:#666;font-size:15px;line-height:1.9}' +
      '.err{color:#c0392b;font-size:16px}' +
      extraStyle +
      '</style></head><body>';
  }

  /** 单章页面 */
  static buildChapter(book: UmdBook, index: number): string {
    const title = book.chapterTitle(index);
    const total = book.chapterCount();
    let body = '';

    if (index === 0) {
      const cover = UmdHtml.coverDataUri(book);
      if (cover.length > 0) {
        body += '<div class="cover"><img src="' + cover + '"></div>';
      }
      body += '<h1>' + UmdHtml.escape(book.header.title.length > 0 ? book.header.title : '未知书名') + '</h1>';
      let meta = UmdHtml.escape(book.header.author.length > 0 ? book.header.author : '佚名');
      if (book.header.bookType.length > 0) {
        meta += ' · ' + UmdHtml.escape(book.header.bookType);
      }
      meta += ' · 共 ' + total + ' 章';
      body += '<div class="meta">' + meta + '</div>';
    }

    body += '<h2>' + UmdHtml.escape(title) + '</h2>';

    const text = book.chapterContent(index);
    if (text.length === 0) {
      body += '<p class="tip">本章没有可显示的正文内容。</p>';
    } else {
      const lines = text.split('\n');
      for (let i = 0; i < lines.length; i++) {
        const line = lines[i].trim();
        if (line.length === 0) {
          continue;
        }
        body += '<p>' + UmdHtml.escape(line) + '</p>';
      }
    }
    body += '<div class="meta" style="margin-top:28px">第 ' + (index + 1) + ' / ' + total + ' 章</div>';
    return UmdHtml.head(book.header.title.length > 0 ? book.header.title : title, '') + body + '</body></html>';
  }

  /** 把封面直接内联为 base64 data URI，避免 ArkWeb 加载 file:// 子资源失败 */
  private static coverDataUri(book: UmdBook): string {
    if (book.cover.length === 0 || book.coverMime.length === 0) {
      return '';
    }
    const base64 = new util.Base64Helper().encodeToStringSync(book.cover);
    return 'data:' + book.coverMime + ';base64,' + base64;
  }

  /** 首页欢迎页 */
  static buildWelcome(): string {
    const body =
      '<h1>UmdApp</h1>' +
      '<p class="tip">鸿蒙版 UMD 电子书阅读器，解析逻辑移植自 legado 的 umdlib。</p>' +
      '<p class="tip">1. 点击「打开文件」从存储中选择任意 .umd 文件；<br>' +
      '2. 或点击顶部的样例按钮直接打开 resfile 中的内置 UMD；<br>' +
      '3. 通过「目录」下拉框或「上一章 / 下一章」切换章节。</p>';
    return UmdHtml.head('UmdApp', '') + body + '</body></html>';
  }

  static buildError(title: string, message: string): string {
    const body =
      '<h1>打开失败</h1>' +
      '<p class="err">' + UmdHtml.escape(title) + '</p>' +
      '<p class="tip">' + UmdHtml.escape(message) + '</p>';
    return UmdHtml.head('UmdApp', '') + body + '</body></html>';
  }
}
