import { XmlNode } from './XmlNode';
import { XmlParseResult } from './XmlParser';

/**
 * 电子发票专用渲染器。
 *
 * fapiao.xml 是「增值税电子发票（普通发票）」的结构化 XML（SWEI 标签体系）：
 *   EInvoice/Header/InherentLabel              —— 票种（电子发票/普通发票）、蓝红字
 *   EInvoice/Header/UndefinedLabel/Label       —— 开票方式、免税等附加标签
 *   EInvoice/EInvoiceData/BuyerInformation     —— 购买方
 *   EInvoice/EInvoiceData/SellerInformation    —— 销售方
 *   EInvoice/EInvoiceData/BasicInformation     —— 合计金额、合计税额、价税合计、开票人
 *   EInvoice/EInvoiceData/IssuItemInformation  —— 明细行（可多条）
 *   EInvoice/TaxSupervisionInfo                —— 发票号码、开票日期、主管税务机关
 *
 * 通用树形视图只能看到标签名，这里按字段语义把同一份 DOM 映射成发票版式。
 */
export class InvoiceRenderer {
  /** 根节点或关键节点符合电子发票结构时返回 true。 */
  static isInvoice(root: XmlNode): boolean {
    if (XmlNode.sameName(root.name, 'EInvoice')) {
      return true;
    }
    return root.child('EInvoiceData') !== null || root.child('SellerInformation') !== null;
  }

  /** 渲染发票版式 HTML。 */
  static render(result: XmlParseResult, displayName: string, elapsedMs: number): string {
    const root = result.root;
    const fields = new Map<string, string>();
    InvoiceRenderer.collectFields(root, fields);

    // ---------- 票头 ----------
    const eType = InvoiceRenderer.labelOf(root, 'EInvoiceType', '电子发票');
    const vatType = InvoiceRenderer.labelOf(root, 'GeneralOrSpecialVAT', '普通发票');
    const blueRed = InvoiceRenderer.labelOf(root, 'InIssuType', '');
    const issuCode = InvoiceRenderer.labelCodeOf(root, 'InIssuType', '');
    const invoiceNo = InvoiceRenderer.pick(fields, ['InvoiceNumber', 'EInvoiceNumber', 'EIid'], '—');
    const issueDate = InvoiceRenderer.pick(fields, ['IssueTime', 'RequestTime'], '—');
    const bureau = InvoiceRenderer.pick(fields, ['TaxBureauName'], '');

    const flags: string[] = [];
    if (issuCode === 'N' || blueRed.indexOf('红') >= 0) {
      flags.push('红字发票');
    } else {
      flags.push('蓝字发票');
    }
    InvoiceRenderer.collectFlags(root, flags);

    // ---------- 购销方 ----------
    const buyerRows = InvoiceRenderer.rowsOf([
      ['名称', InvoiceRenderer.pick(fields, ['BuyerName'], '')],
      ['纳税人识别号', InvoiceRenderer.pick(fields, ['BuyerIdNum', 'BuyerTaxNum', 'BuyerId'], '')],
      ['地址', InvoiceRenderer.pick(fields, ['BuyerAddr', 'BuyerAddress'], '')],
      ['电话', InvoiceRenderer.pick(fields, ['BuyerTelNum', 'BuyerTel'], '')],
      ['开户行', InvoiceRenderer.pick(fields, ['BuyerBankName'], '')],
      ['银行账号', InvoiceRenderer.pick(fields, ['BuyerBankAccNum'], '')]
    ]);
    const sellerRows = InvoiceRenderer.rowsOf([
      ['名称', InvoiceRenderer.pick(fields, ['SellerName'], '')],
      ['纳税人识别号', InvoiceRenderer.pick(fields, ['SellerIdNum', 'SellerTaxNum', 'SellerId'], '')],
      ['地址', InvoiceRenderer.pick(fields, ['SellerAddr', 'SellerAddress'], '')],
      ['电话', InvoiceRenderer.pick(fields, ['SellerTelNum', 'SellerTel'], '')],
      ['开户行', InvoiceRenderer.pick(fields, ['SellerBankName'], '')],
      ['银行账号', InvoiceRenderer.pick(fields, ['SellerBankAccNum'], '')]
    ]);

    // ---------- 明细 ----------
    const items = InvoiceRenderer.collectAll(root, 'IssuItemInformation');

    // ---------- 合计 ----------
    const amount = InvoiceRenderer.pick(fields, ['TotalAmWithoutTax', 'TotalAmount'], '');
    const tax = InvoiceRenderer.pick(fields, ['TotalTaxAm', 'TotalTax'], '');
    const total = InvoiceRenderer.pick(fields,
      ['TotalTax-includedAmount', 'TotaltaxIncludedAmount', 'TotalTaxIncludedAmount'], '');
    const totalCn = InvoiceRenderer.pick(fields, ['TotalTax-includedAmountInChinese'], '');
    const drawer = InvoiceRenderer.pick(fields, ['Drawer', 'DrawerName'], '');
    const remark = InvoiceRenderer.pick(fields, ['Remark'], '');

    const parts: string[] = [];
    parts.push('<!DOCTYPE html><html><head><meta charset="utf-8">');
    parts.push('<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=8">');
    parts.push('<title>' + InvoiceRenderer.escape(displayName) + '</title>');
    parts.push(InvoiceRenderer.style());
    parts.push('</head><body>');
    parts.push('<div class="wrap"><div class="card">');

    // 票头
    parts.push('<div class="head">');
    parts.push('<div class="title">' + InvoiceRenderer.escape(eType) +
      '（' + InvoiceRenderer.escape(vatType) + '）</div>');
    parts.push('<div class="flags">');
    for (const flag of flags) {
      parts.push('<span class="flag">' + InvoiceRenderer.escape(flag) + '</span>');
    }
    parts.push('</div>');
    parts.push('<div class="headmeta">');
    parts.push('<div class="hm"><span>发票号码</span><b>' + InvoiceRenderer.escape(invoiceNo) + '</b></div>');
    parts.push('<div class="hm"><span>开票日期</span><b>' + InvoiceRenderer.escape(issueDate) + '</b></div>');
    parts.push('</div></div>');

    // 购销方
    parts.push(InvoiceRenderer.section('购买方信息', buyerRows));
    parts.push(InvoiceRenderer.section('销售方信息', sellerRows));

    // 明细
    parts.push('<div class="sec"><div class="sec-title">货物或应税劳务、服务明细</div>');
    if (items.length === 0) {
      parts.push('<div class="empty">未找到明细节点</div>');
    } else {
      for (const item of items) {
        parts.push(InvoiceRenderer.renderItem(item));
      }
    }
    parts.push('</div>');

    // 合计
    parts.push('<div class="sum">');
    if (amount !== '') {
      parts.push('<div class="sum-row"><span>合计金额</span><b>¥' +
        InvoiceRenderer.escape(InvoiceRenderer.money(amount)) + '</b></div>');
    }
    if (tax !== '') {
      parts.push('<div class="sum-row"><span>合计税额</span><b>¥' +
        InvoiceRenderer.escape(InvoiceRenderer.money(tax)) + '</b></div>');
    }
    if (totalCn !== '') {
      parts.push('<div class="sum-cn"><span>价税合计（大写）</span><b>' +
        InvoiceRenderer.escape(totalCn) + '</b></div>');
    }
    if (total !== '') {
      parts.push('<div class="sum-money"><span>价税合计（小写）</span><b>¥' +
        InvoiceRenderer.escape(InvoiceRenderer.money(total)) + '</b></div>');
    }
    parts.push('</div>');

    // 其他信息
    const otherRows = InvoiceRenderer.rowsOf([
      ['开票人', drawer],
      ['备注', remark],
      ['主管税务机关', bureau]
    ]);
    if (otherRows !== '') {
      parts.push(InvoiceRenderer.section('其他信息', otherRows));
    }

    parts.push('<div class="foot">' + InvoiceRenderer.escape(displayName) + ' · ' +
      result.elementCount + ' 元素 · ' + elapsedMs + ' ms · 字段映射自结构化 XML</div>');
    parts.push('</div></div></body></html>');
    return parts.join('');
  }

  // ============================================================
  // 明细与区块
  // ============================================================

  private static renderItem(item: XmlNode): string {
    const name = item.childText('ItemName');
    const spec = item.childText('SpecMod');
    const unit = item.childText('MeaUnits');
    const qty = item.childText('Quantity');
    const price = item.childText('UnPrice');
    const amount = item.childText('Amount');
    const rate = item.childText('TaxRate');
    const tax = item.childText('ComTaxAm');

    const sub: string[] = [];
    if (spec !== '') {
      sub.push(spec);
    }
    if (unit !== '') {
      sub.push(unit);
    }
    if (qty !== '') {
      sub.push(unit === '' ? qty : qty + unit);
    }
    if (price !== '') {
      sub.push('¥' + InvoiceRenderer.money(price));
    }

    const parts: string[] = ['<div class="item">'];
    parts.push('<div class="iname">' + InvoiceRenderer.escape(name === '' ? '（未命名项目）' : name) + '</div>');
    if (sub.length > 0) {
      parts.push('<div class="isub">' + InvoiceRenderer.escape(sub.join(' · ')) + '</div>');
    }
    parts.push('<div class="icalc">');
    if (amount !== '') {
      parts.push('<span>金额 <b>¥' + InvoiceRenderer.escape(InvoiceRenderer.money(amount)) + '</b></span>');
    }
    if (rate !== '') {
      parts.push('<span>税率 <b>' + InvoiceRenderer.escape(InvoiceRenderer.taxRate(rate)) + '</b></span>');
    }
    if (tax !== '') {
      parts.push('<span>税额 <b>' + InvoiceRenderer.escape(tax === '***' ? '***' : '¥' + InvoiceRenderer.money(tax)) + '</b></span>');
    }
    parts.push('</div></div>');
    return parts.join('');
  }

  private static section(title: string, rows: string): string {
    return '<div class="sec"><div class="sec-title">' + InvoiceRenderer.escape(title) + '</div>' +
      '<div class="rows">' + rows + '</div></div>';
  }

  /** 把 [标签, 值] 列表拼成行，空值自动跳过。 */
  private static rowsOf(rows: string[][]): string {
    const parts: string[] = [];
    for (const row of rows) {
      if (row.length < 2 || row[1] === '') {
        continue;
      }
      parts.push('<div class="r"><span>' + InvoiceRenderer.escape(row[0]) + '</span><b>' +
        InvoiceRenderer.escape(row[1]) + '</b></div>');
    }
    return parts.join('');
  }

  // ============================================================
  // DOM 取值工具
  // ============================================================

  /** 深度优先收集「标签名(去前缀) → 首个非空文本」，用于按字段名取值。 */
  private static collectFields(node: XmlNode, fields: Map<string, string>): void {
    if (node.isText) {
      return;
    }
    const name = InvoiceRenderer.localName(node.name);
    const text = node.ownText();
    if (text !== '' && !fields.has(name)) {
      fields.set(name, text);
    }
    for (const child of node.children) {
      InvoiceRenderer.collectFields(child, fields);
    }
  }

  private static pick(fields: Map<string, string>, keys: string[], fallback: string): string {
    for (const key of keys) {
      const value = fields.get(key);
      if (value !== undefined && value !== '') {
        return value;
      }
    }
    return fallback;
  }

  private static findFirst(node: XmlNode, name: string): XmlNode | null {
    if (!node.isText && XmlNode.sameName(node.name, name)) {
      return node;
    }
    for (const child of node.children) {
      if (child.isText) {
        continue;
      }
      const found = InvoiceRenderer.findFirst(child, name);
      if (found !== null) {
        return found;
      }
    }
    return null;
  }

  private static collectAll(node: XmlNode, name: string): XmlNode[] {
    const result: XmlNode[] = [];
    InvoiceRenderer.collectAllInto(node, name, result);
    return result;
  }

  private static collectAllInto(node: XmlNode, name: string, out: XmlNode[]): void {
    for (const child of node.children) {
      if (child.isText) {
        continue;
      }
      if (XmlNode.sameName(child.name, name)) {
        out.push(child);
      }
      InvoiceRenderer.collectAllInto(child, name, out);
    }
  }

  private static labelOf(root: XmlNode, container: string, fallback: string): string {
    const box = InvoiceRenderer.findFirst(root, container);
    if (box === null) {
      return fallback;
    }
    const name = box.childText('LabelName');
    return name === '' ? fallback : name;
  }

  private static labelCodeOf(root: XmlNode, container: string, fallback: string): string {
    const box = InvoiceRenderer.findFirst(root, container);
    if (box === null) {
      return fallback;
    }
    const code = box.childText('LabelCode');
    return code === '' ? fallback : code;
  }

  /** 收集 UndefinedLabel 下的自定义标签名（如「离线开票」「免税」）。 */
  private static collectFlags(root: XmlNode, flags: string[]): void {
    const box = InvoiceRenderer.findFirst(root, 'UndefinedLabel');
    if (box === null) {
      return;
    }
    for (const label of box.childrenNamed('Label')) {
      const name = label.childText('LabelName').replace(/,+$/, '');
      if (name !== '' && !flags.includes(name)) {
        flags.push(name);
      }
    }
  }

  private static localName(name: string): string {
    const idx = name.lastIndexOf(':');
    return idx >= 0 ? name.substring(idx + 1) : name;
  }

  // ============================================================
  // 数字格式
  // ============================================================

  /** 去掉金额尾随的 0：0.8700000000000 → 0.87，5.8800 → 5.88。 */
  private static money(value: string): string {
    const trimmed = value.trim();
    if (!/^-?\d+(\.\d+)?$/.test(trimmed)) {
      return trimmed;
    }
    let result = trimmed;
    if (result.indexOf('.') >= 0) {
      result = result.replace(/0+$/, '');
      result = result.replace(/\.$/, '');
    }
    return result;
  }

  /** 0.130000 → 13%，0.09 → 9%；「免税」等文本原样返回。 */
  private static taxRate(value: string): string {
    const trimmed = value.trim();
    if (!/^\d+(\.\d+)?$/.test(trimmed)) {
      return trimmed;
    }
    const rate = Number(trimmed);
    if (!Number.isFinite(rate)) {
      return trimmed;
    }
    const percent = rate * 100;
    const rounded = Math.round(percent * 100) / 100;
    return (Math.round(rounded * 100) / 100).toString() + '%';
  }

  static escape(value: string): string {
    return value.split('&').join('&amp;').split('<').join('&lt;')
      .split('>').join('&gt;').split('"').join('&quot;');
  }

  // ============================================================
  // 样式
  // ============================================================

  private static style(): string {
    return '<style>' +
      'html,body{margin:0;padding:0;background:#eef1f5;}' +
      'body{font-family:-apple-system,BlinkMacSystemFont,"HarmonyOS Sans","Helvetica Neue",sans-serif;' +
      'color:#1f2329;-webkit-text-size-adjust:100%;}' +
      '.wrap{padding:5px 5px 20px;}' +
      '.card{background:#ffffff;border-radius:12px;overflow:hidden;' +
      'box-shadow:0 2px 10px rgba(15,23,42,.08);}' +
      '.head{background:linear-gradient(135deg,#c0392b,#a5301f);color:#fff;padding:14px 16px 12px;}' +
      '.title{font-size:18px;font-weight:700;letter-spacing:.5px;}' +
      '.flags{margin-top:8px;}' +
      '.flag{display:inline-block;margin:0 6px 4px 0;padding:1px 8px;border-radius:10px;' +
      'background:rgba(255,255,255,.18);font-size:11px;line-height:18px;}' +
      '.headmeta{display:flex;flex-wrap:wrap;margin-top:10px;font-size:12px;opacity:.96;}' +
      '.hm{margin-right:18px;}' +
      '.hm span{opacity:.82;margin-right:4px;}' +
      '.hm b{font-weight:600;}' +
      '.sec{padding:12px 16px;border-bottom:1px solid #eff1f4;}' +
      '.sec:last-of-type{border-bottom:none;}' +
      '.sec-title{font-size:13px;font-weight:600;color:#a5301f;margin-bottom:8px;' +
      'padding-left:8px;border-left:3px solid #c0392b;line-height:1.2;}' +
      '.rows{font-size:13px;}' +
      '.r{display:flex;justify-content:space-between;align-items:flex-start;padding:3px 0;line-height:1.5;}' +
      '.r span{color:#6b7280;flex:0 0 auto;margin-right:12px;}' +
      '.r b{font-weight:500;text-align:right;word-break:break-all;}' +
      '.item{padding:9px 0;border-bottom:1px dashed #e7eaee;}' +
      '.item:last-child{border-bottom:none;padding-bottom:2px;}' +
      '.iname{font-size:13.5px;font-weight:600;line-height:1.5;word-break:break-all;}' +
      '.isub{margin-top:3px;font-size:12px;color:#6b7280;word-break:break-all;}' +
      '.icalc{display:flex;flex-wrap:wrap;margin-top:5px;font-size:12px;color:#4b5563;}' +
      '.icalc span{margin-right:14px;}' +
      '.icalc b{color:#111827;font-weight:600;}' +
      '.empty{font-size:12px;color:#9aa3ad;}' +
      '.sum{padding:12px 16px;background:#fdf6f4;border-top:1px solid #f3d9d3;' +
      'border-bottom:1px solid #f3d9d3;}' +
      '.sum-row{display:flex;justify-content:space-between;font-size:13px;padding:2px 0;}' +
      '.sum-row span{color:#6b7280;}' +
      '.sum-cn{display:flex;justify-content:space-between;font-size:13px;margin-top:6px;' +
      'padding-top:6px;border-top:1px dashed #eccdc6;}' +
      '.sum-cn span{color:#6b7280;flex:0 0 auto;margin-right:10px;}' +
      '.sum-cn b{text-align:right;word-break:break-all;}' +
      '.sum-money{display:flex;justify-content:space-between;align-items:baseline;margin-top:8px;}' +
      '.sum-money span{font-size:12px;color:#6b7280;}' +
      '.sum-money b{font-size:21px;color:#c0392b;font-weight:700;}' +
      '.foot{padding:10px 16px 14px;font-size:11px;color:#9aa3ad;word-break:break-all;}' +
      '</style>';
  }
}
