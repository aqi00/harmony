/** 数字格式渲染结果：显示文本 + 格式段指定的前景色（如 [Red]）。 */
export interface FormatOutcome {
  text: string;
  color: string;
}

const MONTH_LONG: string[] = ['January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December'];
const MONTH_SHORT: string[] = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const WEEK_LONG: string[] = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
const WEEK_SHORT: string[] = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

/** splitCore 的输出 */
class CoreSpec {
  prefix: string = '';
  suffix: string = '';
  thousands: boolean = false;
  scale: number = 0;
  minIntDigits: number = 1;
  fracAll: number = 0;
  /** 每个小数位是否必选（'0' 为 true，'#' / '?' 为 false） */
  fracFlags: boolean[] = [];
  percent: boolean = false;
  exponent: boolean = false;
  expDigits: number = 1;
  expAlwaysSign: boolean = true;
  mantFrac: number = 2;
  mantStrip: boolean = false;
}

/** 日期格式串里的一个游标 */
interface DateRun {
  /** y m d h s，空串表示字面量 */
  ch: string;
  count: number;
  text: string;
  bracket: boolean;
  fractionDigits: number;
}

/**
 * Excel 数字格式代码（ECMA-376 §18.8.31）解释器。
 *
 * 覆盖：分号分段（正;负;零;文本）、千分位、小数位数、百分号、千元缩放、科学计数、
 * 货币与文本字面量、[Red]/[Color n] 段色，以及日期时间记号
 * （yyyy yy mmmm mmm mm m dddd ddd dd d hh h ss s [h]:mm:ss AM/PM 与引号字面量）。
 */
export class NumberFormat {

  static formatEx(raw: string, code: string, isDate: boolean, date1904: boolean, type: string): FormatOutcome {
    if (type === 'b') {
      return { text: raw === '1' || raw.toLowerCase() === 'true' ? 'TRUE' : 'FALSE', color: '' };
    }
    if (type === 'e') {
      return { text: raw, color: '' };
    }
    const sections = NumberFormat.splitSections(code);

    // 文本值（共享字符串等）不参与数字格式化，只走 @ 段
    if (type === 's' || type === 'str' || type === 'inlineStr') {
      const textSec = NumberFormat.findTextSection(sections);
      if (textSec.length === 0) return { text: raw, color: '' };
      return NumberFormat.renderText(raw, textSec);
    }
    if (type === 'd') {
      // ISO 8601 日期串直接截取显示
      return { text: NumberFormat.renderIsoDate(raw), color: '' };
    }

    let value = Number(raw);
    if (Number.isNaN(value)) return { text: raw, color: '' };

    if (sections.length === 0 || code.length === 0 || code === 'General') {
      return { text: NumberFormat.general(value), color: '' };
    }

    let secIndex = 0;
    if (value === 0 && sections.length >= 3) secIndex = 2;
    else if (value < 0 && sections.length >= 2) secIndex = 1;
    const section = sections[secIndex];
    const color = NumberFormat.sectionColor(section);

    if (isDate || NumberFormat.isDateSection(section)) {
      return { text: NumberFormat.renderDate(value, section, date1904), color: color };
    }
    return {
      text: NumberFormat.renderNumber(value, section, secIndex === 1),
      color: color
    };
  }

  /** 按分号分段，引号内的分号不作文分隔符。 */
  static splitSections(code: string): string[] {
    const out: string[] = [];
    let cur = '';
    let inQuote = false;
    for (let i = 0; i < code.length; i++) {
      const c = code.charAt(i);
      if (c === '"') {
        inQuote = !inQuote;
        cur += c;
        continue;
      }
      if (c === '\\' && !inQuote) {
        cur += c;
        if (i + 1 < code.length) {
          cur += code.charAt(i + 1);
          i++;
        }
        continue;
      }
      if (c === ';' && !inQuote) {
        out.push(cur);
        cur = '';
        continue;
      }
      cur += c;
    }
    out.push(cur);
    return out;
  }

  private static findTextSection(sections: string[]): string {
    for (let i = 0; i < sections.length; i++) {
      if (NumberFormat.hasAt(sections[i])) return sections[i];
    }
    return '';
  }

  private static hasAt(sec: string): boolean {
    let inQuote = false;
    for (let i = 0; i < sec.length; i++) {
      const c = sec.charAt(i);
      if (c === '"') inQuote = !inQuote;
      else if (!inQuote && c === '@') return true;
    }
    return false;
  }

  private static sectionColor(sec: string): string {
    const m = sec.match(/\[(Red|Black|Blue|Green|White|Magenta|Yellow|Cyan)\]/i);
    if (!m) return '';
    const name = m[1].toLowerCase();
    if (name === 'red') return '#FF0000';
    if (name === 'black') return '#000000';
    if (name === 'blue') return '#0000FF';
    if (name === 'green') return '#008000';
    if (name === 'white') return '#FFFFFF';
    if (name === 'magenta') return '#FF00FF';
    if (name === 'yellow') return '#FFFF00';
    if (name === 'cyan') return '#00FFFF';
    return '';
  }

  /** 该段是否是日期/时间格式（先剥掉引号与方括号内容再判定）。 */
  static isDateSection(sec: string): boolean {
    let inQuote = false;
    let i = 0;
    let hasYDH = false;
    let hasM = false;
    let hasDigit = false;
    while (i < sec.length) {
      const c = sec.charAt(i);
      const lower = c.toLowerCase();
      if (c === '"') { inQuote = !inQuote; i++; continue; }
      if (inQuote) { i++; continue; }
      if (c === '\\') { i += 2; continue; }
      if (c === '[') {
        const close = sec.indexOf(']', i);
        const inner = sec.substring(i + 1, close < 0 ? sec.length : close).toLowerCase();
        if (NumberFormat.isElapsedToken(inner)) hasYDH = true;
        i = close < 0 ? sec.length : close + 1;
        continue;
      }
      if (lower === 'y' || lower === 'd' || lower === 'h' || lower === 's') hasYDH = true;
      else if (lower === 'm') hasM = true;
      else if (lower === '#' || lower === '0' || lower === '?') hasDigit = true;
      i++;
    }
    if (hasYDH) return true;
    // 只有 m 且没有数字占位符时才当作月份（避免 "0.00m" 误判）
    return hasM && !hasDigit;
  }

  private static isElapsedToken(inner: string): boolean {
    return inner === 'h' || inner === 'hh' || inner === 'm' || inner === 'mm' ||
      inner === 's' || inner === 'ss';
  }

  /** General 格式：最多 11 位有效数字（ECMA-376 沿用 Excel 行为），放不下转科学计数。 */
  static general(v: number): string {
    if (v === 0) return '0';
    if (!Number.isFinite(v)) return v > 0 ? '9.99E+307' : '-9.99E+307';
    const abs = Math.abs(v);
    if (Number.isInteger(v) && abs < 1e11) return String(v);
    if (abs >= 1e11 || abs < 1e-9) return NumberFormat.exponential(v);
    // 用 11 位有效数字定点，既去掉二进制小数的尾差（0.1+0.2 的 ...0004），
    // 也保证 1234567.891 这类值不会因定点 10 位小数而漏出噪声
    let s = v.toPrecision(11);
    if (s.indexOf('e') >= 0) return NumberFormat.exponential(v);
    if (s.indexOf('.') >= 0) {
      while (s.endsWith('0')) s = s.substring(0, s.length - 1);
      if (s.endsWith('.')) s = s.substring(0, s.length - 1);
    }
    return s;
  }

  private static exponential(v: number): string {
    const exp = Math.floor(Math.log(Math.abs(v)) / Math.LN10);
    let mant = Number((v / Math.pow(10, exp)).toFixed(10));
    let e = exp;
    if (Math.abs(mant) >= 10) {
      mant = Number((mant / 10).toFixed(10));
      e += 1;
    }
    let m = String(mant);
    const dot = m.indexOf('.');
    if (dot >= 0) {
      while (m.endsWith('0')) m = m.substring(0, m.length - 1);
      if (m.endsWith('.')) m = m.substring(0, m.length - 1);
    }
    const aExp = Math.abs(e);
    return m + 'E' + (e < 0 ? '-' : '+') + (aExp < 10 ? '0' + aExp : String(aExp));
  }

  private static renderText(text: string, sec: string): FormatOutcome {
    let out = '';
    let i = 0;
    while (i < sec.length) {
      const c = sec.charAt(i);
      if (c === '"') {
        const close = NumberFormat.findQuote(sec, i + 1, '"');
        out += sec.substring(i + 1, close);
        i = close + 1;
        continue;
      }
      if (c === '\\') {
        if (i + 1 < sec.length) out += sec.charAt(i + 1);
        i += 2;
        continue;
      }
      if (c === '_') {
        out += ' ';
        i += 2;
        continue;
      }
      if (c === '*') {
        i += 2;
        continue;
      }
      if (c === '[') {
        const close = sec.indexOf(']', i);
        i = close < 0 ? sec.length : close + 1;
        continue;
      }
      if (c === '@') {
        out += text;
        i++;
        continue;
      }
      out += c;
      i++;
    }
    return { text: out, color: NumberFormat.sectionColor(sec) };
  }

  private static renderNumber(v: number, sec: string, isNegativeSection: boolean): string {
    if (sec.length === 0) return NumberFormat.general(v);
    const core = NumberFormat.splitCore(sec);
    let value = Math.abs(v);
    if (core.percent) value = value * 100;
    if (core.scale > 0) value = value / Math.pow(1000, core.scale);

    const body = core.exponent ? NumberFormat.renderScientific(value, core)
      : NumberFormat.renderFixed(value, core);
    const out = core.prefix + body + core.suffix;
    if (v < 0 && !isNegativeSection) return '-' + out;
    return out;
  }

  private static renderFixed(value: number, core: CoreSpec): string {
    const fixed = value.toFixed(core.fracAll);
    const pieces = fixed.split('.');
    let intStr = pieces[0];
    let fracStr = pieces.length > 1 ? pieces[1] : '';

    while (intStr.length < core.minIntDigits) intStr = '0' + intStr;
    if (core.thousands) intStr = NumberFormat.groupThousands(intStr);

    // '#' / '?' 位是可选位，末尾的 0 要去掉；'0' 位必须保留
    let cut = fracStr.length;
    for (let i = core.fracFlags.length - 1; i >= 0; i--) {
      if (core.fracFlags[i]) break;
      if (fracStr.charAt(i) === '0') cut = i; else break;
    }
    fracStr = fracStr.substring(0, cut);

    // 整数位全是 '#' 时，0 不显示（Excel 的 # 段行为）
    if (core.minIntDigits === 0 && intStr === '0') {
      return fracStr.length > 0 ? (core.thousands ? intStr + '.' + fracStr : '.' + fracStr) : '';
    }
    return fracStr.length > 0 ? intStr + '.' + fracStr : intStr;
  }

  private static renderScientific(value: number, core: CoreSpec): string {
    let exp = 0;
    let mant = value;
    if (value !== 0) {
      exp = Math.floor(Math.log(value) / Math.LN10);
      mant = value / Math.pow(10, exp);
      if (Math.abs(mant) >= 10) {
        mant = mant / 10;
        exp += 1;
      }
    }
    let mantissa = mant.toFixed(core.mantFrac);
    if (core.mantStrip && mantissa.indexOf('.') >= 0) {
      while (mantissa.endsWith('0')) mantissa = mantissa.substring(0, mantissa.length - 1);
      if (mantissa.endsWith('.')) mantissa = mantissa.substring(0, mantissa.length - 1);
    }
    let expStr = String(Math.abs(exp));
    while (expStr.length < core.expDigits) expStr = '0' + expStr;
    const sign = exp < 0 ? '-' : (core.expAlwaysSign ? '+' : '');
    return mantissa + 'E' + sign + expStr;
  }

  private static groupThousands(intStr: string): string {
    let out = '';
    let count = 0;
    for (let i = intStr.length - 1; i >= 0; i--) {
      out = intStr.charAt(i) + out;
      count++;
      if (count % 3 === 0 && i > 0) out = ',' + out;
    }
    return out;
  }

  /**
   * 拆出「前缀字面量 + 数字占位符核心 + 后缀字面量」，
   * 再从核心里提取千分位、小数位、缩放逗号、科学计数与百分号。
   */
  private static splitCore(sec: string): CoreSpec {
    const core = new CoreSpec();
    let firstDigit = -1;
    let lastDigit = -1;
    let inQuote = false;
    let i = 0;
    while (i < sec.length) {
      const c = sec.charAt(i);
      if (c === '"') { inQuote = !inQuote; i++; continue; }
      if (inQuote) { i++; continue; }
      if (c === '\\') { i += 2; continue; }
      if (c === '[') {
        const close = sec.indexOf(']', i);
        i = close < 0 ? sec.length : close + 1;
        continue;
      }
      if (c === '#' || c === '0' || c === '?') {
        if (firstDigit < 0) firstDigit = i;
        lastDigit = i;
      }
      i++;
    }
    if (firstDigit < 0) {
      core.prefix = NumberFormat.literal(sec, 0, sec.length);
      core.minIntDigits = 0;
      return core;
    }
    // 紧跟数字占位符的逗号是「千元缩放」，属于数字核心的一部分
    let tail = lastDigit + 1;
    while (tail < sec.length && sec.charAt(tail) === ',') {
      lastDigit = tail;
      tail++;
    }
    core.prefix = NumberFormat.literal(sec, 0, firstDigit);
    core.suffix = NumberFormat.literal(sec, lastDigit + 1, sec.length);
    const numeric = sec.substring(firstDigit, lastDigit + 1);

    let expIdx = -1;
    for (let k = 0; k < numeric.length; k++) {
      if (numeric.charAt(k) === 'E') { expIdx = k; break; }
    }
    let intFrac = numeric;
    if (expIdx >= 0) {
      intFrac = numeric.substring(0, expIdx);
      const expPart = numeric.substring(expIdx + 1);
      core.exponent = true;
      let digits = 0;
      for (let k = 0; k < expPart.length; k++) {
        const c = expPart.charAt(k);
        if (c === '0' || c === '#') digits++;
      }
      core.expDigits = digits > 0 ? digits : 1;
      core.expAlwaysSign = expPart.indexOf('+') >= 0 || expPart.indexOf('-') < 0;
    }

    const dot = intFrac.indexOf('.');
    let intSpec = dot < 0 ? intFrac : intFrac.substring(0, dot);
    const fracSpec = dot < 0 ? '' : intFrac.substring(dot + 1);

    let scale = 0;
    while (intSpec.endsWith(',')) {
      scale++;
      intSpec = intSpec.substring(0, intSpec.length - 1);
    }
    core.scale = scale;
    core.thousands = intSpec.indexOf(',') >= 0;
    let minInt = 0;
    for (let k = 0; k < intSpec.length; k++) {
      if (intSpec.charAt(k) === '0') minInt++;
    }
    core.minIntDigits = minInt;

    for (let k = 0; k < fracSpec.length; k++) {
      const c = fracSpec.charAt(k);
      if (c === '0' || c === '#' || c === '?') {
        core.fracAll++;
        core.fracFlags.push(c === '0');
      }
    }
    core.mantFrac = core.fracAll;
    core.mantStrip = !NumberFormat.hasRequiredZero(fracSpec);
    core.percent = NumberFormat.hasPercent(sec);
    return core;
  }

  private static hasRequiredZero(fracSpec: string): boolean {
    for (let i = 0; i < fracSpec.length; i++) {
      if (fracSpec.charAt(i) === '0') return true;
    }
    return false;
  }

  private static hasPercent(sec: string): boolean {
    let inQuote = false;
    for (let i = 0; i < sec.length; i++) {
      const c = sec.charAt(i);
      if (c === '"') inQuote = !inQuote;
      else if (!inQuote && c === '%') return true;
    }
    return false;
  }

  /** 格式串里的一段转成要原样显示的文本。 */
  private static literal(sec: string, from: number, to: number): string {
    let out = '';
    let inQuote = false;
    let i = from;
    while (i < to) {
      const c = sec.charAt(i);
      if (c === '"') { inQuote = !inQuote; i++; continue; }
      if (inQuote) { out += c; i++; continue; }
      if (c === '\\') {
        if (i + 1 < to) out += sec.charAt(i + 1);
        i += 2;
        continue;
      }
      if (c === '_') {
        out += ' ';
        i += 2;
        continue;
      }
      if (c === '*') {
        i += 2;
        continue;
      }
      if (c === '[') {
        const close = sec.indexOf(']', i);
        i = close < 0 || close >= to ? to : close + 1;
        continue;
      }
      out += c;
      i++;
    }
    return out;
  }

  /**
   * 日期序列号 → 文本。整数部分是「天」，小数部分是当天时间。
   * 1900 日期系统里 Excel 保留了并不存在的 1900-02-29，serial<60 时基准差一天。
   */
  private static renderDate(serial: number, code: string, date1904: boolean): string {
    if (serial < 0) return NumberFormat.general(serial);
    const days = Math.floor(serial);
    const epochOffset = date1904 ? 24107 : 25569;
    const msPerDay = 86400000;
    const baseDays = (!date1904 && days < 60) ? days - (epochOffset - 1) : days - epochOffset;
    const d = new Date(baseDays * msPerDay);
    if (Number.isNaN(d.getTime())) return NumberFormat.general(serial);

    const totalSec = (serial - days) * 86400;
    const wholeSec = Math.floor(totalSec + 0.000001);
    const hour24 = Math.floor(wholeSec / 3600);
    const minute = Math.floor((wholeSec % 3600) / 60);
    const second = wholeSec % 60;
    const subSec = totalSec - wholeSec;

    const runs = NumberFormat.tokenizeDate(code);
    // 逐个 m 段判定是「月份」还是「分钟」：前面是 h 或后面是 s 即为分钟
    const kinds: string[] = [];
    for (let i = 0; i < runs.length; i++) {
      const ch = runs[i].ch;
      if (ch !== 'm') {
        kinds.push(ch);
        continue;
      }
      let isMinute = false;
      for (let k = i - 1; k >= 0; k--) {
        if (kinds[k] === 'h') { isMinute = true; break; }
        if (kinds[k] !== '') break;
      }
      if (!isMinute) {
        // 向后看只能用原始记号（kinds 还没算完）：紧跟 s 就是分钟，遇到 h/d/y 就不是
        for (let k = i + 1; k < runs.length; k++) {
          const rc = runs[k].ch;
          if (rc === 's') { isMinute = true; break; }
          if (rc !== '' && rc !== 'm') break;
        }
      }
      kinds.push(isMinute ? 'min' : 'mon');
    }

    const hasAmPm = NumberFormat.hasAmPm(code);
    let amPmHour = hour24 % 12;
    if (amPmHour === 0) amPmHour = 12;

    let out = '';
    for (let i = 0; i < runs.length; i++) {
      const run = runs[i];
      const kind = kinds[i];
      const n = run.count;
      if (kind === 'y') {
        const y = d.getUTCFullYear();
        if (n >= 4) out += String(y);
        else {
          const yy = y % 100;
          out += yy < 10 ? '0' + yy : String(yy);
        }
      } else if (kind === 'mon') {
        const m = d.getUTCMonth() + 1;
        if (n >= 4) out += MONTH_LONG[m - 1];
        else if (n === 3) out += MONTH_SHORT[m - 1];
        else out += n === 2 ? NumberFormat.pad2(m) : String(m);
      } else if (kind === 'min') {
        out += n === 2 ? NumberFormat.pad2(minute) : String(minute);
      } else if (kind === 'd') {
        const day = d.getUTCDate();
        const wd = d.getUTCDay();
        if (n >= 4) out += WEEK_LONG[wd];
        else if (n === 3) out += WEEK_SHORT[wd];
        else out += n === 2 ? NumberFormat.pad2(day) : String(day);
      } else if (kind === 'h') {
        let h = hour24;
        if (run.bracket) h = Math.floor(serial * 24);
        if (hasAmPm && !run.bracket) h = amPmHour;
        out += n === 2 ? NumberFormat.pad2(h) : String(h);
      } else if (kind === 's') {
        const s = run.bracket ? Math.floor(serial * 86400) : second;
        out += n === 2 ? NumberFormat.pad2(s) : String(s);
        if (run.fractionDigits > 0) {
          const pow = Math.pow(10, run.fractionDigits);
          let frac = String(Math.floor(subSec * pow));
          while (frac.length < run.fractionDigits) frac = '0' + frac;
          out += '.' + frac;
        }
      } else if (kind === 'p') {
        const isPm = hour24 >= 12;
        const token = run.text.toUpperCase();
        let label = '';
        if (token === 'A/P') label = isPm ? 'P' : 'A';
        else label = isPm ? 'PM' : 'AM';
        // 保留格式串里的大小写风格
        out += run.text === token ? label : label.toLowerCase();
      } else {
        out += run.text;
      }
    }
    return out;
  }

  private static hasAmPm(code: string): boolean {
    const upper = code.toUpperCase();
    return upper.indexOf('AM/PM') >= 0 || upper.indexOf('A/P') >= 0;
  }

  /** 日期格式串 → 记号游标 + 字面量游标。 */
  private static tokenizeDate(code: string): DateRun[] {
    const runs: DateRun[] = [];
    let literal = '';
    let i = 0;
    const flush = (): void => {
      if (literal.length > 0) {
        runs.push({ ch: '', count: 0, text: literal, bracket: false, fractionDigits: 0 });
        literal = '';
      }
    };
    while (i < code.length) {
      const c = code.charAt(i);
      const lower = c.toLowerCase();
      if (c === '"' || c === "'") {
        const close = NumberFormat.findQuote(code, i + 1, c);
        literal += code.substring(i + 1, close);
        i = close + 1;
        continue;
      }
      if (c === '\\') {
        if (i + 1 < code.length) literal += code.charAt(i + 1);
        i += 2;
        continue;
      }
      if (c === '[') {
        const close = code.indexOf(']', i);
        const inner = code.substring(i + 1, close < 0 ? code.length : close).toLowerCase();
        if (NumberFormat.isElapsedToken(inner)) {
          flush();
          runs.push({
            ch: inner.charAt(0),
            count: inner.length,
            text: '',
            bracket: true,
            fractionDigits: 0
          });
          i = close + 1;
          i = NumberFormat.readFractionDigits(code, i, runs);
          continue;
        }
        i = close < 0 ? code.length : close + 1;
        continue;
      }
      if (lower === 'a') {
        const five = code.substring(i, i + 5).toUpperCase();
        if (five === 'AM/PM') {
          flush();
          runs.push({ ch: 'p', count: 0, text: code.substring(i, i + 5), bracket: false, fractionDigits: 0 });
          i += 5;
          continue;
        }
        const three = code.substring(i, i + 3).toUpperCase();
        if (three === 'A/P') {
          flush();
          runs.push({ ch: 'p', count: 0, text: code.substring(i, i + 3), bracket: false, fractionDigits: 0 });
          i += 3;
          continue;
        }
      }
      if (lower === 'y' || lower === 'm' || lower === 'd' || lower === 'h' || lower === 's') {
        flush();
        let k = i;
        while (k < code.length && code.charAt(k).toLowerCase() === lower) k++;
        runs.push({ ch: lower, count: k - i, text: '', bracket: false, fractionDigits: 0 });
        if (lower === 's') k = NumberFormat.readFractionDigits(code, k, runs);
        i = k;
        continue;
      }
      literal += c;
      i++;
    }
    flush();
    return runs;
  }

  /** 紧跟在秒/毫秒记号后面的 ".0"/".00" */
  private static readFractionDigits(code: string, from: number, runs: DateRun[]): number {
    if (code.charAt(from) !== '.') return from;
    let k = from + 1;
    let cnt = 0;
    while (k < code.length && code.charAt(k) === '0') {
      cnt++;
      k++;
    }
    if (cnt > 0 && runs.length > 0) {
      const last = runs[runs.length - 1];
      if (last.ch === 's') {
        last.fractionDigits = cnt;
        return k;
      }
    }
    return from;
  }

  private static findQuote(s: string, from: number, q: string): number {
    let i = from;
    while (i < s.length) {
      if (s.charAt(i) === q) {
        if (i + 1 < s.length && s.charAt(i + 1) === q) {
          i += 2;
          continue;
        }
        return i;
      }
      i++;
    }
    return s.length;
  }

  /** type="d" 的 ISO 日期串（ECMA-376 用 xsd:dateTime）：整天不显示时间。 */
  private static renderIsoDate(raw: string): string {
    const m = raw.match(/^(\d{4}-\d{2}-\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2}))?)?/);
    if (!m) return raw;
    let out = m[1];
    if (m[2] !== undefined && m[2] !== '' && !(m[2] === '00' && m[3] === '00')) {
      out += ' ' + m[2] + ':' + m[3];
    }
    return out;
  }

  private static pad2(v: number): string {
    return v < 10 ? '0' + v : String(v);
  }
}
