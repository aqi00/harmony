import { XmlNode } from './XmlNode';
import { XmlParseResult } from './XmlParser';

/**
 * 交通客票专用渲染器（铁路电子客票 / 航空运输客票电子行程单）。
 *
 * 两类票据与普通电子发票共用同一套 EInvoice 骨架：
 *   Header/InherentLabel/GeneralOrSpecialVAT  —— 05 = 铁路电子客票，06 = 航空运输客票电子行程单
 *   EInvoiceData/SpecificInformation          —— 行程本体
 *       RailwayE-Ticket                                 铁路：车站、车次、日期、车厢座位、票价
 *       ItineraryReceiptOfE-TicketForAirTransportation  航空：航段、航班、舱位、票号、各项费用
 *   EInvoiceData/BasicInformation             —— 合计金额、税额、价税合计、开票人
 *   EInvoiceData/IssuItemInformation          —— 费用明细（火车 1 条，飞机含票价/燃油/基金）
 *   TaxSupervisionInfo                        —— 发票号码、开票日期、税务机关
 */
export class TicketRenderer {
  static readonly KIND_TRAIN: string = 'train';
  static readonly KIND_FLIGHT: string = 'flight';

  /** 判断票据类型：train / flight / 空串（非交通客票）。 */
  static kindOf(root: XmlNode): string {
    if (TicketRenderer.findFirst(root, 'RailwayE-Ticket') !== null) {
      return TicketRenderer.KIND_TRAIN;
    }
    if (TicketRenderer.findFirst(root, 'ItineraryReceiptOfE-TicketForAirTransportation') !== null) {
      return TicketRenderer.KIND_FLIGHT;
    }
    return '';
  }

  /** 按票据类型渲染。 */
  static render(result: XmlParseResult, displayName: string, elapsedMs: number): string {
    const kind = TicketRenderer.kindOf(result.root);
    if (kind === TicketRenderer.KIND_FLIGHT) {
      return TicketRenderer.renderFlight(result, displayName, elapsedMs);
    }
    return TicketRenderer.renderTrain(result, displayName, elapsedMs);
  }

  // ============================================================
  // 铁路电子客票
  // ============================================================
  private static renderTrain(result: XmlParseResult, displayName: string, elapsedMs: number): string {
    const root = result.root;
    const fields = new Map<string, string>();
    TicketRenderer.collectFields(root, fields);

    const ticketType = TicketRenderer.labelOf(root, 'GeneralOrSpecialVAT', '铁路电子客票');
    const invoiceNo = TicketRenderer.pick(fields, ['InvoiceNumber', 'EInvoiceNumber', 'EIid'], '—');
    const issueDate = TicketRenderer.pick(fields, ['IssueTime', 'RequestTime'], '—');
    const flags = TicketRenderer.ticketFlags(root, TicketRenderer.labelCodeOf(root, 'InIssuType', ''));

    const dep = TicketRenderer.pick(fields, ['DepartureStation'], '—');
    const dest = TicketRenderer.pick(fields, ['DestinationStation'], '—');
    const depPhonics = TicketRenderer.pick(fields, ['PhonicsOfDepartureStation'], '');
    const destPhonics = TicketRenderer.pick(fields, ['PhonicsOfDestinationStation'], '');
    const depTime = TicketRenderer.pick(fields, ['DepartureTime'], '');
    const trainNo = TicketRenderer.pick(fields, ['TrainNumber'], '');
    const travelDate = TicketRenderer.pick(fields, ['TravelDate'], '');
    const seatLevel = TicketRenderer.pick(fields, ['SeatLevel'], '');
    const carriage = TicketRenderer.pick(fields, ['Carriage'], '');
    const seat = TicketRenderer.pick(fields, ['Seat'], '');
    const passenger = TicketRenderer.pick(fields, ['NameOfPassenger'], '');
    const certType = TicketRenderer.pick(fields, ['TypeOfPassengerCertificate'], '');
    const certNo = TicketRenderer.pick(fields, ['PassengerIdNumber'], '');
    const eTicketNo = TicketRenderer.pick(fields, ['ETicketNumber'], '');
    const fare = TicketRenderer.pick(fields, ['Fare'], '');
    const originalFare = TicketRenderer.pick(fields, ['FareOfOriginalRailwayTicket'], '');
    const refunded = TicketRenderer.pick(fields, ['AmountRefunded'], '');
    const leftmark = TicketRenderer.pick(fields, ['LeftmarkArea'], '');
    const prompt = TicketRenderer.pick(fields, ['PromptInformationArea'], '');

    const amount = TicketRenderer.pick(fields, ['TotalAmWithoutTax'], '');
    const tax = TicketRenderer.pick(fields, ['TotalTaxAm'], '');
    const total = TicketRenderer.pick(fields, ['TotalTax-includedAmount', 'TotaltaxIncludedAmount'], '');
    const totalCn = TicketRenderer.pick(fields, ['TotalTax-includedAmountInChinese'], '');
    const drawer = TicketRenderer.pick(fields, ['Drawer'], '');
    const bureau = TicketRenderer.pick(fields, ['TaxBureauName'], '');
    const sellerName = TicketRenderer.pick(fields, ['SellerName'], '');
    const sellerId = TicketRenderer.pick(fields, ['SellerIdNum'], '');
    const buyerName = TicketRenderer.pick(fields, ['BuyerName'], '');
    const buyerId = TicketRenderer.pick(fields, ['BuyerIdNum'], '');

    const body: string[] = [];
    if (leftmark !== '') {
      body.push('<div class="notice">' + TicketRenderer.escape(leftmark) + '</div>');
    }

    // 行程卡
    body.push('<div class="journey">');
    body.push('<div class="st"><div class="st-name">' + TicketRenderer.escape(dep) + '</div>' +
      (depPhonics === '' ? '' : '<div class="st-sub">' + TicketRenderer.escape(depPhonics) + '</div>') +
      (depTime === '' ? '' : '<div class="st-time">' + TicketRenderer.escape(depTime) + '</div>') + '</div>');
    body.push('<div class="mid"><div class="train-no">' + TicketRenderer.escape(trainNo) + '</div>' +
      '<div class="line">→</div>' +
      '<div class="date">' + TicketRenderer.escape(travelDate) + '</div></div>');
    body.push('<div class="st right"><div class="st-name">' + TicketRenderer.escape(dest) + '</div>' +
      (destPhonics === '' ? '' : '<div class="st-sub">' + TicketRenderer.escape(destPhonics) + '</div>') + '</div>');
    body.push('</div>');

    // 席位信息
    const chips: string[] = [];
    if (seatLevel !== '') {
      chips.push(seatLevel);
    }
    if (carriage !== '') {
      chips.push(carriage);
    }
    if (seat !== '') {
      chips.push(seat);
    }
    if (chips.length > 0) {
      body.push('<div class="chips">');
      for (const chip of chips) {
        body.push('<span class="chip">' + TicketRenderer.escape(chip) + '</span>');
      }
      body.push('</div>');
    }

    if (fare !== '') {
      body.push('<div class="price"><span>票价</span><b>¥' +
        TicketRenderer.escape(TicketRenderer.money(fare)) + '</b></div>');
    }

    // 乘车人
    body.push(TicketRenderer.section('乘车人信息', TicketRenderer.rowsOf([
      ['姓名', passenger],
      ['证件类型', certType],
      ['证件号码', certNo],
      ['电子客票号', eTicketNo]
    ])));

    // 费用明细
    body.push(TicketRenderer.chargesSection(TicketRenderer.collectAll(root, 'IssuItemInformation')));

    // 合计
    body.push(TicketRenderer.totalBlock(amount, tax, total, totalCn));

    // 开票方 / 购买方
    body.push(TicketRenderer.section('开票方信息', TicketRenderer.rowsOf([
      ['名称', sellerName],
      ['纳税人识别号', sellerId]
    ])));
    body.push(TicketRenderer.section('购买方信息', TicketRenderer.rowsOf([
      ['名称', buyerName],
      ['纳税人识别号', buyerId]
    ])));

    // 其他
    const other: string[][] = [
      ['开票人', drawer],
      ['原票票价', originalFare],
      ['退票金额', refunded],
      ['税务机关', bureau]
    ];
    let otherHtml = TicketRenderer.section('其他信息', TicketRenderer.rowsOf(other));
    if (prompt !== '') {
      otherHtml += '<div class="sec"><div class="sec-title">乘车提示</div>' +
        '<div class="prompt">' + TicketRenderer.escape(prompt) + '</div></div>';
    }
    body.push(otherHtml);

    return TicketRenderer.page(ticketType, 'train', invoiceNo, issueDate, flags, body.join(''),
      displayName, result.elementCount, elapsedMs);
  }

  // ============================================================
  // 航空运输客票电子行程单
  // ============================================================
  private static renderFlight(result: XmlParseResult, displayName: string, elapsedMs: number): string {
    const root = result.root;
    const fields = new Map<string, string>();
    TicketRenderer.collectFields(root, fields);

    const ticketType = TicketRenderer.labelOf(root, 'GeneralOrSpecialVAT', '航空运输客票电子行程单');
    const invoiceNo = TicketRenderer.pick(fields, ['InvoiceNumber', 'EInvoiceNumber', 'EIid'], '—');
    const issueDate = TicketRenderer.pick(fields, ['IssueTime', 'RequestTime'], '—');
    const flags = TicketRenderer.ticketFlags(root, TicketRenderer.labelCodeOf(root, 'InIssuType', ''));
    const domestic = TicketRenderer.pick(fields, ['MarkingOfDomesticOrInternational'], '');
    if (domestic !== '' && !flags.includes(domestic)) {
      flags.push(domestic);
    }

    const dep = TicketRenderer.pick(fields, ['DepartureStation'], '—');
    const dest = TicketRenderer.pick(fields, ['DestinationStation'], '—');
    const carrier = TicketRenderer.pick(fields, ['Carrier'], '');
    const flight = TicketRenderer.pick(fields, ['Flight'], '');
    const cabin = TicketRenderer.pick(fields, ['Class'], '');
    const depTime = TicketRenderer.pick(fields, ['DepartureTime'], '');
    const carrierDate = TicketRenderer.pick(fields, ['CarrierDate'], '');
    const baggage = TicketRenderer.pick(fields, ['FreeBaggageAllowance'], '');
    const fareBasis = TicketRenderer.pick(fields, ['FareBasis'], '');
    const passenger = TicketRenderer.pick(fields, ['NameOfPassenger'], '');
    const certType = TicketRenderer.pick(fields, ['TypeOfPassengerCertificate'], '');
    const certNo = TicketRenderer.pick(fields, ['PassengerIdentificationNumber', 'PassengerIdNumber'], '');
    const eTicketNo = TicketRenderer.pick(fields, ['ETicketNumber'], '');
    const endorsements = TicketRenderer.pick(fields, ['Endorsements'], '');
    const issueParty = TicketRenderer.pick(fields, ['IssueParty'], '');
    const issuingStatus = TicketRenderer.pick(fields, ['IssuingStatus'], '');
    const insurance = TicketRenderer.pick(fields, ['Insurance'], '');

    const amount = TicketRenderer.pick(fields, ['TotalAmWithoutTax'], '');
    const tax = TicketRenderer.pick(fields, ['TotalTaxAm'], '');
    const total = TicketRenderer.pick(fields, ['TotalTax-includedAmount', 'TotaltaxIncludedAmount'], '');
    const totalCn = TicketRenderer.pick(fields, ['TotalTax-includedAmountInChinese'], '');
    const drawer = TicketRenderer.pick(fields, ['Drawer'], '');
    const bureau = TicketRenderer.pick(fields, ['TaxBureauName'], '');
    const sellerName = TicketRenderer.pick(fields, ['SellerName'], '');
    const sellerId = TicketRenderer.pick(fields, ['SellerIdNum'], '');
    const buyerName = TicketRenderer.pick(fields, ['BuyerName'], '');
    const buyerId = TicketRenderer.pick(fields, ['BuyerIdNum'], '');

    const body: string[] = [];

    // 航段卡
    body.push('<div class="journey flight">');
    body.push('<div class="st"><div class="st-name">' + TicketRenderer.escape(dep) + '</div>' +
      (depTime === '' ? '' : '<div class="st-time">' + TicketRenderer.escape(depTime) + '</div>') + '</div>');
    body.push('<div class="mid"><div class="train-no">' + TicketRenderer.escape(flight) + '</div>' +
      '<div class="line">✈</div>' +
      '<div class="date">' + TicketRenderer.escape(carrierDate) + '</div></div>');
    body.push('<div class="st right"><div class="st-name">' + TicketRenderer.escape(dest) + '</div>' +
      (carrier === '' ? '' : '<div class="st-sub">' + TicketRenderer.escape(carrier) + '</div>') + '</div>');
    body.push('</div>');

    const chips: string[] = [];
    if (cabin !== '') {
      chips.push('舱位 ' + cabin);
    }
    if (fareBasis !== '') {
      chips.push('票价级别 ' + fareBasis);
    }
    if (baggage !== '') {
      chips.push('免费行李 ' + baggage);
    }
    if (chips.length > 0) {
      body.push('<div class="chips">');
      for (const chip of chips) {
        body.push('<span class="chip">' + TicketRenderer.escape(chip) + '</span>');
      }
      body.push('</div>');
    }

    if (total !== '') {
      body.push('<div class="price"><span>合计</span><b>¥' +
        TicketRenderer.escape(TicketRenderer.money(total)) + '</b></div>');
    }

    // 乘机人
    body.push(TicketRenderer.section('乘机人信息', TicketRenderer.rowsOf([
      ['姓名', passenger],
      ['证件类型', certType],
      ['证件号码', certNo],
      ['电子客票号', eTicketNo]
    ])));

    // 费用明细
    body.push(TicketRenderer.chargesSection(TicketRenderer.collectAll(root, 'IssuItemInformation')));

    // 合计
    body.push(TicketRenderer.totalBlock(amount, tax, total, totalCn));

    // 销售方 / 购买方
    body.push(TicketRenderer.section('销售方信息', TicketRenderer.rowsOf([
      ['名称', sellerName],
      ['纳税人识别号', sellerId]
    ])));
    body.push(TicketRenderer.section('购买方信息', TicketRenderer.rowsOf([
      ['名称', buyerName],
      ['纳税人识别号', buyerId]
    ])));

    // 其他
    body.push(TicketRenderer.section('其他信息', TicketRenderer.rowsOf([
      ['出票方', issueParty],
      ['开票人', drawer],
      ['票面状态', issuingStatus],
      ['保险费', insurance],
      ['签注', endorsements],
      ['税务机关', bureau]
    ])));

    return TicketRenderer.page(ticketType, 'flight', invoiceNo, issueDate, flags, body.join(''),
      displayName, result.elementCount, elapsedMs);
  }

  // ============================================================
  // 公共区块
  // ============================================================

  private static page(ticketType: string, headClass: string, invoiceNo: string, issueDate: string,
    flags: string[], body: string, displayName: string, elementCount: number, elapsedMs: number): string {
    const parts: string[] = [];
    parts.push('<!DOCTYPE html><html><head><meta charset="utf-8">');
    parts.push('<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=8">');
    parts.push('<title>' + TicketRenderer.escape(displayName) + '</title>');
    parts.push(TicketRenderer.style());
    parts.push('</head><body><div class="wrap"><div class="card">');
    parts.push('<div class="head ' + headClass + '">');
    parts.push('<div class="title">电子发票（' + TicketRenderer.escape(ticketType) + '）</div>');
    parts.push('<div class="flags">');
    for (const flag of flags) {
      parts.push('<span class="flag">' + TicketRenderer.escape(flag) + '</span>');
    }
    parts.push('</div>');
    parts.push('<div class="headmeta">');
    parts.push('<div class="hm"><span>发票号码</span><b>' + TicketRenderer.escape(invoiceNo) + '</b></div>');
    parts.push('<div class="hm"><span>开票日期</span><b>' + TicketRenderer.escape(issueDate) + '</b></div>');
    parts.push('</div></div>');
    parts.push(body);
    parts.push('<div class="foot">' + TicketRenderer.escape(displayName) + ' · ' +
      elementCount + ' 元素 · ' + elapsedMs + ' ms · 字段映射自结构化 XML</div>');
    parts.push('</div></div></body></html>');
    return parts.join('');
  }

  /** 费用明细：项目名 + 金额/税率/税额。 */
  private static chargesSection(items: XmlNode[]): string {
    if (items.length === 0) {
      return '';
    }
    const parts: string[] = ['<div class="sec"><div class="sec-title">费用明细</div>'];
    for (const item of items) {
      const name = item.childText('ItemName');
      const amount = item.childText('Amount');
      const rate = item.childText('TaxRate');
      const tax = item.childText('ComTaxAm');
      const included = item.childText('TotaltaxIncludedAmount');
      parts.push('<div class="item">');
      parts.push('<div class="iname">' + TicketRenderer.escape(name === '' ? '—' : name) + '</div>');
      parts.push('<div class="icalc">');
      if (amount !== '') {
        parts.push('<span>金额 <b>¥' + TicketRenderer.escape(TicketRenderer.money(amount)) + '</b></span>');
      }
      if (rate !== '') {
        parts.push('<span>税率 <b>' + TicketRenderer.escape(TicketRenderer.taxRate(rate)) + '</b></span>');
      }
      if (tax !== '') {
        parts.push('<span>税额 <b>¥' + TicketRenderer.escape(TicketRenderer.money(tax)) + '</b></span>');
      }
      if (included !== '') {
        parts.push('<span>含税 <b>¥' + TicketRenderer.escape(TicketRenderer.money(included)) + '</b></span>');
      }
      parts.push('</div></div>');
    }
    parts.push('</div>');
    return parts.join('');
  }

  /** 合计金额 / 合计税额 / 价税合计（大写 + 小写）。 */
  private static totalBlock(amount: string, tax: string, total: string, totalCn: string): string {
    if (amount === '' && tax === '' && total === '' && totalCn === '') {
      return '';
    }
    const parts: string[] = ['<div class="sum">'];
    if (amount !== '') {
      parts.push('<div class="sum-row"><span>合计金额</span><b>¥' +
        TicketRenderer.escape(TicketRenderer.money(amount)) + '</b></div>');
    }
    if (tax !== '') {
      parts.push('<div class="sum-row"><span>合计税额</span><b>¥' +
        TicketRenderer.escape(TicketRenderer.money(tax)) + '</b></div>');
    }
    if (totalCn !== '') {
      parts.push('<div class="sum-cn"><span>价税合计（大写）</span><b>' +
        TicketRenderer.escape(totalCn) + '</b></div>');
    }
    if (total !== '') {
      parts.push('<div class="sum-money"><span>价税合计（小写）</span><b>¥' +
        TicketRenderer.escape(TicketRenderer.money(total)) + '</b></div>');
    }
    parts.push('</div>');
    return parts.join('');
  }

  private static section(title: string, rows: string): string {
    if (rows === '') {
      return '';
    }
    return '<div class="sec"><div class="sec-title">' + TicketRenderer.escape(title) + '</div>' +
      '<div class="rows">' + rows + '</div></div>';
  }

  private static rowsOf(rows: string[][]): string {
    const parts: string[] = [];
    for (const row of rows) {
      if (row.length < 2 || row[1] === '') {
        continue;
      }
      parts.push('<div class="r"><span>' + TicketRenderer.escape(row[0]) + '</span><b>' +
        TicketRenderer.escape(row[1]) + '</b></div>');
    }
    return parts.join('');
  }

  // ============================================================
  // DOM 取值工具
  // ============================================================

  private static collectFields(node: XmlNode, fields: Map<string, string>): void {
    if (node.isText) {
      return;
    }
    const name = TicketRenderer.localName(node.name);
    const text = node.ownText();
    if (text !== '' && !fields.has(name)) {
      fields.set(name, text);
    }
    for (const child of node.children) {
      TicketRenderer.collectFields(child, fields);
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
      const found = TicketRenderer.findFirst(child, name);
      if (found !== null) {
        return found;
      }
    }
    return null;
  }

  private static collectAll(node: XmlNode, name: string): XmlNode[] {
    const result: XmlNode[] = [];
    TicketRenderer.collectAllInto(node, name, result);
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
      TicketRenderer.collectAllInto(child, name, out);
    }
  }

  private static labelOf(root: XmlNode, container: string, fallback: string): string {
    const box = TicketRenderer.findFirst(root, container);
    if (box === null) {
      return fallback;
    }
    const name = box.childText('LabelName');
    return name === '' ? fallback : name;
  }

  private static labelCodeOf(root: XmlNode, container: string, fallback: string): string {
    const box = TicketRenderer.findFirst(root, container);
    if (box === null) {
      return fallback;
    }
    const code = box.childText('LabelCode');
    return code === '' ? fallback : code;
  }

  /** 蓝红字 + 开票方式/征税方式标签（过滤纳税信用、行业等与票面无关的标签）。 */
  private static ticketFlags(root: XmlNode, issuCode: string): string[] {
    const flags: string[] = [issuCode === 'N' ? '红字发票' : '蓝字发票'];
    const box = TicketRenderer.findFirst(root, 'UndefinedLabel');
    if (box === null) {
      return flags;
    }
    for (const label of box.childrenNamed('Label')) {
      const type = label.childText('LabelType');
      if (type !== '发票开具方式标签' && type !== '特定征税方式标签') {
        continue;
      }
      const name = label.childText('LabelName').replace(/,+$/, '');
      if (name !== '' && !flags.includes(name)) {
        flags.push(name);
      }
    }
    return flags;
  }

  private static localName(name: string): string {
    const idx = name.lastIndexOf(':');
    return idx >= 0 ? name.substring(idx + 1) : name;
  }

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

  private static taxRate(value: string): string {
    const trimmed = value.trim();
    if (!/^\d+(\.\d+)?$/.test(trimmed)) {
      return trimmed;
    }
    const rate = Number(trimmed);
    if (!Number.isFinite(rate)) {
      return trimmed;
    }
    const percent = Math.round(rate * 100 * 100) / 100;
    return percent.toString() + '%';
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
      '.head{color:#fff;padding:14px 16px 12px;}' +
      '.head.train{background:linear-gradient(135deg,#1565c0,#0d47a1);}' +
      '.head.flight{background:linear-gradient(135deg,#0b7fc7,#085e95);}' +
      '.title{font-size:18px;font-weight:700;letter-spacing:.5px;}' +
      '.flags{margin-top:8px;}' +
      '.flag{display:inline-block;margin:0 6px 4px 0;padding:1px 8px;border-radius:10px;' +
      'background:rgba(255,255,255,.18);font-size:11px;line-height:18px;}' +
      '.headmeta{display:flex;flex-wrap:wrap;margin-top:10px;font-size:12px;opacity:.96;}' +
      '.hm{margin-right:18px;}' +
      '.hm span{opacity:.82;margin-right:4px;}' +
      '.hm b{font-weight:600;}' +
      '.notice{margin:10px 16px 0;padding:4px 10px;border-radius:6px;background:#fff4e5;' +
      'color:#b45309;font-size:12px;display:inline-block;}' +
      '.journey{display:flex;align-items:flex-start;justify-content:space-between;' +
      'padding:14px 16px 6px;}' +
      '.st{flex:1 1 0;min-width:0;}' +
      '.st.right{text-align:right;}' +
      '.st-name{font-size:19px;font-weight:700;line-height:1.3;word-break:break-all;}' +
      '.st-sub{margin-top:2px;font-size:11px;color:#8a94a6;word-break:break-all;}' +
      '.st-time{margin-top:4px;font-size:15px;font-weight:600;}' +
      '.mid{flex:0 0 auto;width:96px;text-align:center;padding-top:2px;}' +
      '.train-no{font-size:15px;font-weight:700;color:#0d47a1;}' +
      '.head.flight~.journey .train-no{color:#085e95;}' +
      '.line{margin:1px 0;font-size:15px;color:#99a3b0;}' +
      '.date{margin-top:2px;font-size:11px;color:#6b7280;}' +
      '.chips{padding:0 16px 4px;}' +
      '.chip{display:inline-block;margin:0 6px 6px 0;padding:2px 9px;border-radius:10px;' +
      'background:#eef3fb;color:#1d4ed8;font-size:12px;line-height:18px;}' +
      '.price{display:flex;justify-content:space-between;align-items:baseline;' +
      'margin:4px 16px 10px;padding-top:8px;border-top:1px dashed #e2e6ea;}' +
      '.price span{font-size:12px;color:#6b7280;}' +
      '.price b{font-size:22px;font-weight:700;color:#c0392b;}' +
      '.sec{padding:12px 16px;border-bottom:1px solid #eff1f4;}' +
      '.sec:last-of-type{border-bottom:none;}' +
      '.sec-title{font-size:13px;font-weight:600;color:#1d4ed8;margin-bottom:8px;' +
      'padding-left:8px;border-left:3px solid #2563eb;line-height:1.2;}' +
      '.rows{font-size:13px;}' +
      '.r{display:flex;justify-content:space-between;align-items:flex-start;padding:3px 0;line-height:1.5;}' +
      '.r span{color:#6b7280;flex:0 0 auto;margin-right:12px;}' +
      '.r b{font-weight:500;text-align:right;word-break:break-all;}' +
      '.item{padding:9px 0;border-bottom:1px dashed #e7eaee;}' +
      '.item:last-child{border-bottom:none;padding-bottom:2px;}' +
      '.iname{font-size:13px;font-weight:600;line-height:1.5;word-break:break-all;}' +
      '.icalc{display:flex;flex-wrap:wrap;margin-top:5px;font-size:12px;color:#4b5563;}' +
      '.icalc span{margin-right:14px;}' +
      '.icalc b{color:#111827;font-weight:600;}' +
      '.sum{padding:12px 16px;background:#f2f6fd;border-top:1px solid #dbe6f7;' +
      'border-bottom:1px solid #dbe6f7;}' +
      '.sum-row{display:flex;justify-content:space-between;font-size:13px;padding:2px 0;}' +
      '.sum-row span{color:#6b7280;}' +
      '.sum-cn{display:flex;justify-content:space-between;font-size:13px;margin-top:6px;' +
      'padding-top:6px;border-top:1px dashed #cfdcef;}' +
      '.sum-cn span{color:#6b7280;flex:0 0 auto;margin-right:10px;}' +
      '.sum-cn b{text-align:right;word-break:break-all;}' +
      '.sum-money{display:flex;justify-content:space-between;align-items:baseline;margin-top:8px;}' +
      '.sum-money span{font-size:12px;color:#6b7280;}' +
      '.sum-money b{font-size:21px;color:#c0392b;font-weight:700;}' +
      '.prompt{padding:8px 10px;background:#f7f9fc;border-radius:8px;font-size:12px;' +
      'color:#4b5563;line-height:1.7;white-space:pre-line;word-break:break-all;}' +
      '.foot{padding:10px 16px 14px;font-size:11px;color:#9aa3ad;word-break:break-all;}' +
      '</style>';
  }
}
