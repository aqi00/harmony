/**
 * Visio 公式求值引擎（VSDX 图形几何依赖母版公式，例如 Width*1、Geometry1.X2、MIN(...)）。
 * 只实现 Office Visio 常用的算术、MIN/MAX、IF 等函数与单位后缀（MM/PT/IN/CM）。
 */
import { Cell, MasterDef, ShapeData, StyleDef, VisioDoc, VisioModel } from './VisioModel';

class Token {
  kind: number = 0; // 0=number 1=identifier 2=operator
  num: number = 0;
  text: string = '';

  constructor(kind: number, num: number, text: string) {
    this.kind = kind;
    this.num = num;
    this.text = text;
  }
}

/** 单位换算到英寸（Visio 内部单位）。 */
function unitScale(unit: string): number {
  const u = unit.toUpperCase();
  if (u === 'IN') {
    return 1.0;
  }
  if (u === 'MM') {
    return 0.03937007874015748;
  }
  if (u === 'CM') {
    return 0.3937007874015748;
  }
  if (u === 'PT') {
    return 0.013888888888888888;
  }
  if (u === 'PICA') {
    return 0.16666666666666666;
  }
  if (u === 'FT') {
    return 12.0;
  }
  if (u === 'MI') {
    return 63360.0;
  }
  if (u === 'KM') {
    return 39370.07874015748;
  }
  if (u === 'DEG') {
    return 1.0;
  }
  if (u === 'RAD') {
    return 57.29577951308232;
  }
  if (u === 'PERCENT') {
    return 0.01;
  }
  return 0;
}

class Formula {
  private toks: Token[] = [];
  private i: number = 0;
  private env: (name: string) => number;

  constructor(text: string, env: (name: string) => number) {
    this.env = env;
    this.toks = Formula.tokenize(text);
  }

  private static tokenize(expr: string): Token[] {
    const out: Token[] = [];
    let i = 0;
    while (i < expr.length) {
      const c = expr.charAt(i);
      if (c === ' ' || c === '\t' || c === '\n' || c === '\r') {
        i++;
        continue;
      }
      const code = expr.charCodeAt(i);
      if ((code >= 48 && code <= 57) || c === '.') {
        const start = i;
        i++;
        while (i < expr.length) {
          const ch = expr.charAt(i);
          const cc = expr.charCodeAt(i);
          if ((cc >= 48 && cc <= 57) || ch === '.') {
            i++;
          } else {
            break;
          }
        }
        // 科学计数法（如 1.1984E-7）：VSDX 几何单元格大量使用，若不识别会把
        // 指数部分当成标识符，导致 Y 值被放大成 1.1984 之类的错误坐标。
        if (i < expr.length && (expr.charAt(i) === 'e' || expr.charAt(i) === 'E')) {
          let j = i + 1;
          if (j < expr.length && (expr.charAt(j) === '+' || expr.charAt(j) === '-')) {
            j++;
          }
          const expStart = j;
          while (j < expr.length) {
            const cc = expr.charCodeAt(j);
            if (cc >= 48 && cc <= 57) {
              j++;
            } else {
              break;
            }
          }
          if (j > expStart) {
            i = j;
          }
        }
        out.push(new Token(0, Number(expr.substring(start, i)), ''));
        continue;
      }
      if ((code >= 65 && code <= 90) || (code >= 97 && code <= 122) || c === '_') {
        const start = i;
        i++;
        while (i < expr.length) {
          const ch = expr.charAt(i);
          const cc = expr.charCodeAt(i);
          if ((cc >= 65 && cc <= 90) || (cc >= 97 && cc <= 122) || (cc >= 48 && cc <= 57) ||
            ch === '_' || ch === '.') {
            i++;
          } else {
            break;
          }
        }
        out.push(new Token(1, 0, expr.substring(start, i)));
        continue;
      }
      if ((c === '<' || c === '>') && i + 1 < expr.length && expr.charAt(i + 1) === '=') {
        out.push(new Token(2, 0, c + '='));
        i += 2;
        continue;
      }
      out.push(new Token(2, 0, c));
      i++;
    }
    return out;
  }

  private peek(): Token | null {
    return this.i < this.toks.length ? this.toks[this.i] : null;
  }

  private take(): Token | null {
    const t = this.peek();
    this.i++;
    return t;
  }

  evaluate(): number {
    return this.expr();
  }

  private expr(): number {
    let v = this.term();
    while (true) {
      const t = this.peek();
      if (t !== null && t.kind === 2 && (t.text === '+' || t.text === '-')) {
        this.take();
        const r = this.term();
        v = t.text === '+' ? v + r : v - r;
      } else {
        return v;
      }
    }
  }

  private term(): number {
    let v = this.factor();
    while (true) {
      const t = this.peek();
      if (t !== null && t.kind === 2 && (t.text === '*' || t.text === '/')) {
        this.take();
        const r = this.factor();
        if (t.text === '*') {
          v = v * r;
        } else {
          v = Math.abs(r) > 1e-12 ? v / r : 0;
        }
      } else {
        return v;
      }
    }
  }

  private factor(): number {
    const t = this.take();
    if (t === null) {
      return 0;
    }
    if (t.kind === 0) {
      const next = this.peek();
      if (next !== null && next.kind === 1) {
        const scale = unitScale(next.text);
        if (scale !== 0) {
          this.take();
          return t.num * scale;
        }
      }
      return t.num;
    }
    if (t.kind === 1) {
      const next = this.peek();
      if (next !== null && next.kind === 2 && next.text === '(') {
        this.take();
        const args: number[] = [];
        const close = this.peek();
        if (!(close !== null && close.kind === 2 && close.text === ')')) {
          while (true) {
            args.push(this.expr());
            const sep = this.peek();
            if (sep !== null && sep.kind === 2 && sep.text === ',') {
              this.take();
              continue;
            }
            break;
          }
        }
        const end = this.peek();
        if (end !== null && end.kind === 2 && end.text === ')') {
          this.take();
        }
        return Formula.call(t.text, args);
      }
      return this.env(t.text);
    }
    if (t.kind === 2) {
      if (t.text === '(') {
        const v = this.expr();
        const end = this.peek();
        if (end !== null && end.kind === 2 && end.text === ')') {
          this.take();
        }
        return v;
      }
      if (t.text === '-') {
        return -this.factor();
      }
      if (t.text === '+') {
        return this.factor();
      }
    }
    return 0;
  }

  private static call(name: string, a: number[]): number {
    const n = name.toUpperCase();
    const g = (i: number): number => i < a.length ? a[i] : 0;
    if (n === 'MIN') {
      if (a.length === 0) {
        return 0;
      }
      let m = a[0];
      for (let i = 1; i < a.length; i++) {
        if (a[i] < m) {
          m = a[i];
        }
      }
      return m;
    }
    if (n === 'MAX') {
      if (a.length === 0) {
        return 0;
      }
      let m = a[0];
      for (let i = 1; i < a.length; i++) {
        if (a[i] > m) {
          m = a[i];
        }
      }
      return m;
    }
    if (n === 'ABS') {
      return Math.abs(g(0));
    }
    if (n === 'SQRT') {
      return Math.sqrt(Math.abs(g(0)));
    }
    if (n === 'INT') {
      return Math.floor(g(0));
    }
    if (n === 'ROUND') {
      const d = a.length > 1 ? Math.floor(g(1)) : 0;
      const p = Math.pow(10, d);
      return Math.round(g(0) * p) / p;
    }
    if (n === 'SIN') {
      return Math.sin(g(0) * Math.PI / 180);
    }
    if (n === 'COS') {
      return Math.cos(g(0) * Math.PI / 180);
    }
    if (n === 'TAN') {
      return Math.tan(g(0) * Math.PI / 180);
    }
    if (n === 'ASIN') {
      return Math.asin(Math.max(-1, Math.min(1, g(0)))) * 180 / Math.PI;
    }
    if (n === 'ACOS') {
      return Math.acos(Math.max(-1, Math.min(1, g(0)))) * 180 / Math.PI;
    }
    if (n === 'ATAN2') {
      return Math.atan2(g(0), g(1)) * 180 / Math.PI;
    }
    if (n === 'PI') {
      return Math.PI;
    }
    if (n === 'IF') {
      return Math.abs(g(0)) > 1e-12 ? g(1) : g(2);
    }
    if (n === 'AND') {
      for (let i = 0; i < a.length; i++) {
        if (Math.abs(a[i]) < 1e-12) {
          return 0;
        }
      }
      return 1;
    }
    if (n === 'OR') {
      for (let i = 0; i < a.length; i++) {
        if (Math.abs(a[i]) > 1e-12) {
          return 1;
        }
      }
      return 0;
    }
    if (n === 'NOT') {
      return Math.abs(g(0)) > 1e-12 ? 0 : 1;
    }
    if (n === 'MOD') {
      return Math.abs(g(1)) > 1e-12 ? g(0) - Math.floor(g(0) / g(1)) * g(1) : 0;
    }
    if (n === 'POW') {
      return Math.pow(g(0), g(1));
    }
    if (n === 'GUARD') {
      return g(0);
    }
    // 未实现的内部函数返回 NaN，让调用方回退到单元格缓存值 V。
    return NaN;
  }
}

/** 几何段的按需求值计划。 */
export class PlanRow {
  type: string = '';
  ix: string = '';
  own: Map<string, Cell> = new Map<string, Cell>();
  master: Map<string, Cell> = new Map<string, Cell>();
}

export class SecPlan {
  rows: PlanRow[] = [];
  private byIx: Map<string, PlanRow> = new Map<string, PlanRow>();
  private env: Env;
  private secIx: string;
  private cache: Map<string, number> = new Map<string, number>();
  private busy: Set<string> = new Set<string>();

  constructor(rows: PlanRow[], env: Env, secIx: string) {
    this.rows = rows;
    this.env = env;
    this.secIx = secIx;
    for (let i = 0; i < rows.length; i++) {
      this.byIx.set(rows[i].ix, rows[i]);
    }
  }

  private findRow(rowIx: string): PlanRow | null {
    const direct = this.byIx.get(rowIx);
    if (direct !== undefined) {
      return direct;
    }
    const n = Number(rowIx);
    if (isNaN(n)) {
      return null;
    }
    const a = this.byIx.get((n - 1).toString());
    if (a !== undefined) {
      return a;
    }
    const b = this.byIx.get((n + 1).toString());
    if (b !== undefined) {
      return b;
    }
    return null;
  }

  value(rowIx: string, cellName: string): number {
    const key = rowIx + '|' + cellName;
    const cached = this.cache.get(key);
    if (cached !== undefined) {
      return cached;
    }
    if (this.busy.has(key)) {
      return 0;
    }
    this.busy.add(key);
    let val = 0;
    const r = this.findRow(rowIx);
    if (r !== null) {
      const own = r.own.get(cellName);
      if (own !== undefined && own.v !== '') {
        val = VisioModel.num(own.v, 0);
      } else {
        const mc = r.master.get(cellName);
        if (mc !== undefined) {
          let scale = 1.0;
          if (cellName === 'X' || cellName === 'A') {
            scale = this.env.scaleX();
          } else if (cellName === 'Y' || cellName === 'B') {
            scale = this.env.scaleY();
          }
          if (mc.f !== '' && mc.f !== 'Inh' && mc.f !== 'No Formula') {
            this.env.setCurrentSection(this.secIx);
            val = this.env.eval(mc.f);
            // 公式里含未实现的内部函数（如 _ELLIPSE_THETA）时回退到缓存值
            if (isNaN(val) && mc.v !== '') {
              val = VisioModel.num(mc.v, 0) * scale;
            }
          } else if (mc.v !== '') {
            val = VisioModel.num(mc.v, 0) * scale;
          }
        } else if (own !== undefined && own.f !== '' && own.f !== 'Inh' && own.f !== 'No Formula') {
          this.env.setCurrentSection(this.secIx);
          val = this.env.eval(own.f);
        }
      }
    }
    this.busy.delete(key);
    this.cache.set(key, val);
    return val;
  }
}

/** 某个 Shape 实例（图形 + 母版）的单元格解析上下文。 */
export class Env {
  shape: ShapeData;
  master: ShapeData | null;
  doc: VisioDoc;
  out: Map<string, SecPlan> = new Map<string, SecPlan>();
  private cache: Map<string, number> = new Map<string, number>();
  private busy: Set<string> = new Set<string>();
  private styles: Map<string, Cell> = new Map<string, Cell>();
  private curSec: string = '0';

  constructor(shape: ShapeData, master: ShapeData | null, doc: VisioDoc) {
    this.shape = shape;
    this.master = master;
    this.doc = doc;
    if (master !== null) {
      Env.mergeStyle(doc, this.styleId(master, 'LineStyle', 'line'), 'Line', this.styles);
      Env.mergeStyle(doc, this.styleId(master, 'FillStyle', 'fill'), 'Fill', this.styles);
      Env.mergeStyle(doc, this.styleId(master, 'TextStyle', 'text'), 'Text', this.styles);
    }
    Env.mergeStyle(doc, this.styleId(shape, 'LineStyle', 'line'), 'Line', this.styles);
    Env.mergeStyle(doc, this.styleId(shape, 'FillStyle', 'fill'), 'Fill', this.styles);
    Env.mergeStyle(doc, this.styleId(shape, 'TextStyle', 'text'), 'Text', this.styles);
  }

  private styleId(shape: ShapeData, cellName: string, attr: string): string {
    const c = shape.cells.get(cellName);
    if (c !== undefined && c.v !== '') {
      return c.v;
    }
    if (attr === 'line') {
      return shape.lineStyle;
    }
    if (attr === 'fill') {
      return shape.fillStyle;
    }
    return shape.textStyle;
  }

  private static mergeStyle(doc: VisioDoc, styleId: string, kind: string,
    target: Map<string, Cell>): void {
    let cur = styleId;
    const seen: Set<string> = new Set<string>();
    while (cur !== '' && cur !== '-1' && !seen.has(cur)) {
      seen.add(cur);
      const st = doc.styles.get(cur);
      if (st === undefined) {
        break;
      }
      st.cells.forEach((cell: Cell, name: string) => {
        if (!target.has(name)) {
          target.set(name, cell);
        }
      });
      if (kind === 'Line') {
        cur = st.line;
      } else if (kind === 'Fill') {
        cur = st.fill;
      } else {
        cur = st.text;
      }
    }
  }

  setCurrentSection(ix: string): void {
    this.curSec = ix;
  }

  /** 取单元格原始字符串值（颜色等非数值单元格使用）。 */
  raw(name: string): string {
    const own = this.shape.cells.get(name);
    if (own !== undefined && own.v !== '') {
      return own.v;
    }
    if (this.master !== null) {
      const m = this.master.cells.get(name);
      if (m !== undefined && m.v !== '') {
        return m.v;
      }
    }
    const s = this.styles.get(name);
    if (s !== undefined) {
      return s.v;
    }
    return '';
  }

  /** 取数值单元格（按 自身值 -> 母版公式 -> 样式表 的优先级）。 */
  cell(name: string): number {
    const cached = this.cache.get(name);
    if (cached !== undefined) {
      return cached;
    }
    if (this.busy.has(name)) {
      return 0;
    }
    this.busy.add(name);
    let val: number = NaN;
    const own = this.shape.cells.get(name);
    if (own !== undefined && own.v !== '') {
      val = VisioModel.num(own.v, 0);
    } else {
      if (this.master !== null) {
        const m = this.master.cells.get(name);
        if (m !== undefined) {
          if (m.f !== '' && m.f !== 'Inh' && m.f !== 'No Formula') {
            val = this.eval(m.f);
            if (isNaN(val) && m.v !== '') {
              val = VisioModel.num(m.v, 0);
            }
            if (Math.abs(val) < 1e-12 && m.v !== '' && Math.abs(VisioModel.num(m.v, 0)) > 1e-12 &&
              (name === 'Width' || name === 'Height' || name === 'PinX' || name === 'PinY' ||
                name === 'LocPinX' || name === 'LocPinY' || name === 'TxtPinX' || name === 'TxtPinY')) {
              val = VisioModel.num(m.v, 0);
            }
          } else if (m.v !== '') {
            val = VisioModel.num(m.v, 0);
          }
        }
      }
      if (isNaN(val) && own !== undefined && own.f !== '' && own.f !== 'Inh' && own.f !== 'No Formula') {
        val = this.eval(own.f);
      }
    }
    if (isNaN(val)) {
      const s = this.styles.get(name);
      if (s !== undefined && s.v !== '') {
        val = VisioModel.num(s.v, 0);
      }
    }
    this.busy.delete(name);
    if (isNaN(val)) {
      val = 0;
    }
    this.cache.set(name, val);
    return val;
  }

  scaleX(): number {
    const w = this.cell('Width');
    let mw = 0;
    if (this.master !== null) {
      const c = this.master.cells.get('Width');
      if (c !== undefined) {
        mw = VisioModel.num(c.v, 0);
      }
    }
    return Math.abs(mw) > 1e-9 ? w / mw : 1.0;
  }

  scaleY(): number {
    const h = this.cell('Height');
    let mh = 0;
    if (this.master !== null) {
      const c = this.master.cells.get('Height');
      if (c !== undefined) {
        mh = VisioModel.num(c.v, 0);
      }
    }
    return Math.abs(mh) > 1e-9 ? h / mh : 1.0;
  }

  eval(text: string): number {
    try {
      return new Formula(text, (name: string) => this.ident(name)).evaluate();
    } catch (e) {
      return 0;
    }
  }

  ident(name: string): number {
    if (name === 'TRUE') {
      return 1;
    }
    if (name === 'FALSE') {
      return 0;
    }
    if (name === 'PI') {
      return Math.PI;
    }
    const dot = name.indexOf('.');
    if (dot >= 0) {
      const pre = name.substring(0, dot);
      const rest = name.substring(dot + 1);
      if (pre.startsWith('Geometry')) {
        const ix = Number(pre.substring(8)) - 1;
        if (isNaN(ix)) {
          return 0;
        }
        return this.geomRef(ix, rest);
      }
      if (pre === 'Scratch' || pre === 'Controls' || pre === 'User' || pre === 'Prop') {
        return this.sectionRef(pre, rest);
      }
      return 0;
    }
    // 形如 X1 / Y1 / A1 / B1 / C1 / D1 的几何行引用（大写）
    if (name.length >= 2) {
      const first = name.charAt(0);
      if (first === 'X' || first === 'Y' || first === 'A' || first === 'B' ||
        first === 'C' || first === 'D') {
        const rest = name.substring(1);
        let allDigits = true;
        for (let i = 0; i < rest.length; i++) {
          const cc = rest.charCodeAt(i);
          if (cc < 48 || cc > 57) {
            allDigits = false;
            break;
          }
        }
        if (allDigits) {
          return this.geomRef(Number(this.curSec), name);
        }
      }
    }
    if (this.doc.docCells.has(name)) {
      const c = this.doc.docCells.get(name);
      if (c !== undefined && c.v !== '') {
        return VisioModel.num(c.v, 0);
      }
    }
    if (this.master !== null) {
      const md = this.doc.masters.get(this.shape.master);
      if (md !== undefined && md.pageSheet.has(name)) {
        const c = md.pageSheet.get(name);
        if (c !== undefined) {
          return VisioModel.num(c.v, 0);
        }
      }
    }
    return this.cell(name);
  }

  private sectionRef(sec: string, rest: string): number {
    // 引用形式可能是：Scratch.Y1（单元格 Y、行 1）、Controls.TextPosition.Y（命名行 Y 列）、
    // User.msvThemeColors（命名行的 Value）等。
    let rowKey = rest;
    let cellKey = '';
    const dot = rest.lastIndexOf('.');
    if (dot > 0) {
      rowKey = rest.substring(0, dot);
      cellKey = rest.substring(dot + 1);
    } else {
      const first = rowKey.charAt(0);
      if (first === 'X' || first === 'Y' || first === 'A' || first === 'B' ||
        first === 'C' || first === 'D') {
        if (Env.isDigits(rowKey.substring(1))) {
          cellKey = first;
          rowKey = rowKey.substring(1);
        }
      }
    }

    const ownNames = this.shape.rowNames.get(sec);
    if (ownNames !== undefined && ownNames.has(rowKey)) {
      const cells = ownNames.get(rowKey);
      if (cells !== undefined) {
        // 页面图形可能只覆盖该行的一部分单元格（如 Scratch 只写 X，Y 仍在母版里），
        // 单元格缺失时必须回母版同名行取，否则会返回 0（第21页箭头的 Y 值）。
        const v = Env.valueOfRowOr(cells, cellKey);
        if (!isNaN(v)) {
          return v;
        }
      }
    }
    if (this.master !== null) {
      const mNames = this.master.rowNames.get(sec);
      if (mNames !== undefined && mNames.has(rowKey)) {
        const cells = mNames.get(rowKey);
        if (cells !== undefined) {
          const v = Env.valueOfRowOr(cells, cellKey);
          if (!isNaN(v)) {
            return v;
          }
        }
      }
    }
    // Scratch.X1 / Controls.Row_1 之类的数字行（行名从 1 开始，IX 从 0 开始）
    const num = this.parseRowIndex(rowKey);
    if (num < 0) {
      return 0;
    }
    const key = (num - 1).toString();
    const ownSec = this.shape.sections.get(sec);
    if (ownSec !== undefined) {
      const row = ownSec.get(key);
      if (row !== undefined) {
        const v = Env.valueOfRowOr(row, cellKey);
        if (!isNaN(v)) {
          return v;
        }
      }
    }
    if (this.master !== null) {
      const mSec = this.master.sections.get(sec);
      if (mSec !== undefined) {
        const row = mSec.get(key);
        if (row !== undefined) {
          const v = Env.valueOfRowOr(row, cellKey);
          if (!isNaN(v)) {
            return v;
          }
        }
      }
    }
    return 0;
  }

  /** 与 valueOfRow 相同，但单元格缺失时返回 NaN，便于调用方回退到母版。 */
  private static valueOfRowOr(cells: Map<string, Cell>, cellKey: string): number {
    if (cellKey !== '') {
      const c = cells.get(cellKey);
      if (c !== undefined && c.v !== '') {
        return VisioModel.num(c.v, 0);
      }
      return NaN;
    }
    let c = cells.get('Value');
    if (c === undefined) {
      c = cells.get('X');
    }
    if (c === undefined) {
      c = cells.get('Y');
    }
    if (c === undefined || c.v === '') {
      return NaN;
    }
    return VisioModel.num(c.v, 0);
  }

  private static isDigits(s: string): boolean {
    if (s.length === 0) {
      return false;
    }
    for (let i = 0; i < s.length; i++) {
      const cc = s.charCodeAt(i);
      if (cc < 48 || cc > 57) {
        return false;
      }
    }
    return true;
  }

  private parseRowIndex(rest: string): number {
    let idx = -1;
    let i = rest.length - 1;
    while (i >= 0) {
      const cc = rest.charCodeAt(i);
      if (cc >= 48 && cc <= 57) {
        i--;
      } else {
        break;
      }
    }
    if (i === rest.length - 1) {
      return -1;
    }
    idx = Number(rest.substring(i + 1));
    return isNaN(idx) ? -1 : idx;
  }

  geomRef(ix: number, rest: string): number {
    if (rest.length < 2) {
      return 0;
    }
    const cellName = rest.charAt(0);
    const rowIx = rest.substring(1);
    let plan = this.out.get(ix.toString());
    if (plan === undefined) {
      plan = this.out.get(ix.toString() + '.0');
    }
    if (plan === undefined) {
      return 0;
    }
    return plan.value(rowIx, cellName);
  }
}
