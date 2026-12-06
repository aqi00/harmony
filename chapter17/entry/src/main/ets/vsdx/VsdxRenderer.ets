/**
 * VSDX -> SVG 渲染器。
 * 将 Visio 页面（含母版继承、几何公式、渐变填充、文本块、连接线箭头、图片）渲染为 SVG 字符串，
 * 由 ArkWeb 负责显示。
 */
import { util } from '@kit.ArkTS';
import { FileUtil } from './FileUtil';
import {
  Cell, GeomSection, PageDef, ShapeData, VisioDoc, VisioModel
} from './VisioModel';
import { Env, PlanRow, SecPlan } from './VisioEngine';

class PathItem {
  d: string = '';
  noFill: boolean = false;
  noLine: boolean = false;
  /** 路径是否闭合（一维连接线通常不闭合，不应填充）。 */
  closed: boolean = false;
}

export class VsdxRenderer {
  private doc: VisioDoc;
  private pageW: number = 8.5;
  private pageH: number = 11.0;
  private defs: string[] = [];
  private gid: number = 0;
  private currentPage: PageDef | null = null;
  private imageCache: Map<string, string> = new Map<string, string>();

  constructor(doc: VisioDoc) {
    this.doc = doc;
  }

  // ---------------- 矩阵 ----------------
  private static mul(m: number[], n: number[]): number[] {
    return [
      m[0] * n[0] + m[2] * n[1], m[1] * n[0] + m[3] * n[1],
      m[0] * n[2] + m[2] * n[3], m[1] * n[2] + m[3] * n[3],
      m[0] * n[4] + m[2] * n[5] + m[4], m[1] * n[4] + m[3] * n[5] + m[5]
    ];
  }

  private static translate(x: number, y: number): number[] {
    return [1, 0, 0, 1, x, y];
  }

  /** Visio 的 Angle / TxtAngle 单元格存的是弧度，这里直接使用弧度。 */
  private static rotate(rad: number): number[] {
    const c = Math.cos(rad);
    const s = Math.sin(rad);
    return [c, s, -s, c, 0, 0];
  }

  private static matStr(m: number[]): string {
    return 'matrix(' + m[0].toFixed(5) + ',' + m[1].toFixed(5) + ',' + m[2].toFixed(5) + ',' +
      m[3].toFixed(5) + ',' + m[4].toFixed(5) + ',' + m[5].toFixed(5) + ')';
  }

  private pageMatrix(): number[] {
    // Visio 坐标 y 向上，SVG y 向下
    return [1, 0, 0, -1, 0, this.pageH];
  }

  private shapeMatrix(env: Env): number[] {
    let m = VsdxRenderer.translate(env.cell('PinX'), env.cell('PinY'));
    const ang = env.cell('Angle');
    if (Math.abs(ang) > 1e-9) {
      m = VsdxRenderer.mul(m, VsdxRenderer.rotate(ang));
    }
    const fx = Math.abs(env.cell('FlipX')) > 0.5;
    const fy = Math.abs(env.cell('FlipY')) > 0.5;
    if (fx || fy) {
      m = VsdxRenderer.mul(m, [fx ? -1 : 1, 0, 0, fy ? -1 : 1, 0, 0]);
    }
    m = VsdxRenderer.mul(m, VsdxRenderer.translate(-env.cell('LocPinX'), -env.cell('LocPinY')));
    return m;
  }

  private static fmt(v: number): string {
    return v.toFixed(4);
  }

  // ---------------- 几何规划 ----------------
  private planGeometry(shape: ShapeData, master: ShapeData | null, env: Env): Map<string, GeomSection> {
    const result: Map<string, GeomSection> = new Map<string, GeomSection>();
    const own: Map<string, GeomSection> = shape.geom;
    const mgeo: Map<string, GeomSection> = master !== null ? master.geom : new Map<string, GeomSection>();
    if (own.size === 0 && mgeo.size === 0) {
      return result;
    }
    const addPlan = (g: GeomSection, rows: PlanRow[]): void => {
      result.set(g.ix, g);
      const plan = new SecPlan(rows, env, g.ix);
      env.out.set(g.ix, plan);
    };

    if (own.size === 0) {
      mgeo.forEach((g: GeomSection) => {
        const rows: PlanRow[] = [];
        for (let i = 0; i < g.rows.length; i++) {
          if (!g.rows[i].deleted) {
            const pr = new PlanRow();
            pr.type = g.rows[i].type;
            pr.ix = g.rows[i].ix;
            pr.master = g.rows[i].cells;
            rows.push(pr);
          }
        }
        addPlan(g, rows);
      });
      return result;
    }

    // 部分继承：以母版行序列为骨架，用页面行覆盖对应 IX 的单元格
    const keys: string[] = [];
    own.forEach((g: GeomSection, ix: string) => {
      keys.push(ix);
    });
    mgeo.forEach((g: GeomSection, ix: string) => {
      if (!own.has(ix)) {
        keys.push(ix);
      }
    });
    for (let k = 0; k < keys.length; k++) {
      const ix = keys[k];
      const og = own.get(ix);
      const mg = mgeo.get(ix);
      if (og === undefined && mg !== undefined) {
        const rows: PlanRow[] = [];
        for (let i = 0; i < mg.rows.length; i++) {
          if (!mg.rows[i].deleted) {
            const pr = new PlanRow();
            pr.type = mg.rows[i].type;
            pr.ix = mg.rows[i].ix;
            pr.master = mg.rows[i].cells;
            rows.push(pr);
          }
        }
        addPlan(mg, rows);
        continue;
      }
      if (og !== undefined && mg === undefined) {
        const rows: PlanRow[] = [];
        for (let i = 0; i < og.rows.length; i++) {
          if (!og.rows[i].deleted) {
            const pr = new PlanRow();
            pr.type = og.rows[i].type;
            pr.ix = og.rows[i].ix;
            pr.own = og.rows[i].cells;
            rows.push(pr);
          }
        }
        addPlan(og, rows);
        continue;
      }
      if (og === undefined || mg === undefined) {
        continue;
      }
      const orows: PlanRow[] = [];
      for (let i = 0; i < og.rows.length; i++) {
        if (!og.rows[i].deleted) {
          const pr = new PlanRow();
          pr.type = og.rows[i].type;
          pr.ix = og.rows[i].ix;
          pr.own = og.rows[i].cells;
          orows.push(pr);
        }
      }
      const mrows: PlanRow[] = [];
      for (let i = 0; i < mg.rows.length; i++) {
        if (!mg.rows[i].deleted) {
          const pr = new PlanRow();
          pr.type = mg.rows[i].type;
          pr.ix = mg.rows[i].ix;
          pr.master = mg.rows[i].cells;
          mrows.push(pr);
        }
      }
      const rows: PlanRow[] = [];
      if (orows.length >= mrows.length) {
        for (let i = 0; i < orows.length; i++) {
          let merged = orows[i];
          for (let j = 0; j < mrows.length; j++) {
            if (mrows[j].ix === merged.ix) {
              merged.master = mrows[j].master;
              break;
            }
          }
          rows.push(merged);
        }
      } else {
        for (let i = 0; i < mrows.length; i++) {
          const merged = mrows[i];
          // 页面图形把某行标记为 Del 时，即使使用母版骨架也必须删掉该行，
          // 否则连接线会多出一段母版默认路径，箭头方向随之偏转。
          let deletedByOwn = false;
          for (let j = 0; j < og.rows.length; j++) {
            if (og.rows[j].ix === merged.ix && og.rows[j].deleted) {
              deletedByOwn = true;
              break;
            }
          }
          if (deletedByOwn) {
            continue;
          }
          for (let j = 0; j < orows.length; j++) {
            if (orows[j].ix === merged.ix) {
              merged.own = orows[j].own;
              merged.type = orows[j].type;
              break;
            }
          }
          rows.push(merged);
        }
      }
      // 页面几何段通常只写被修改的行，NoFill/NoLine/NoShow 属性会省略，
      // 此时应回母版几何段继承，否则会给“WEB服务器”这类 NoShow 的辅助轮廓
      // 画出多余的文字框。
      const mergedSec = new GeomSection();
      mergedSec.ix = og.ix;
      mergedSec.rows = og.rows;
      mergedSec.noFill = og.hasNoFill ? og.noFill : mg.noFill;
      mergedSec.noLine = og.hasNoLine ? og.noLine : mg.noLine;
      mergedSec.noShow = og.hasNoShow ? og.noShow : mg.noShow;
      mergedSec.hasNoFill = true;
      mergedSec.hasNoLine = true;
      mergedSec.hasNoShow = true;
      addPlan(mergedSec, rows);
    }
    return result;
  }

  private activePlans: Map<string, SecPlan> = new Map<string, SecPlan>();

  // ---------------- 路径 ----------------
  private buildPaths(geo: Map<string, GeomSection>): PathItem[] {
    const out: PathItem[] = [];
    geo.forEach((g: GeomSection) => {
      if (g.noShow) {
        return;
      }
      const secPlan = this.activePlans.get(g.ix);
      if (secPlan === undefined) {
        return;
      }
      const d: string[] = [];
      let curX = 0;
      let curY = 0;
      // 一维图形（连接线）的几何行可能直接从 LineTo 开始，起点隐式为 (0,0)；
      // SVG 要求路径必须以 M 开头，否则整条路径被丢弃（表现为只剩箭头没线条）。
      let hasMove = false;
      let started = false;
      let startX = 0;
      let startY = 0;
      let hasClose = false;
      for (let i = 0; i < secPlan.rows.length; i++) {
        const r = secPlan.rows[i];
        let x = secPlan.value(r.ix, 'X');
        let y = secPlan.value(r.ix, 'Y');
        const t = r.type;
        if (!hasMove) {
          if (t !== 'MoveTo' && t !== 'RelMoveTo' && t !== 'Ellipse' &&
            t !== 'SplineStart' && t !== 'InfiniteLine') {
            d.push('M0 0');
          }
          hasMove = true;
        }
        if (t === 'MoveTo' || t === 'RelMoveTo') {
          if (t === 'RelMoveTo') {
            x += curX;
            y += curY;
          }
          d.push('M' + VsdxRenderer.fmt(x) + ' ' + VsdxRenderer.fmt(y));
          curX = x;
          curY = y;
        } else if (t === 'LineTo' || t === 'RelLineTo') {
          if (t === 'RelLineTo') {
            x += curX;
            y += curY;
          }
          d.push('L' + VsdxRenderer.fmt(x) + ' ' + VsdxRenderer.fmt(y));
          curX = x;
          curY = y;
        } else if (t === 'ArcTo' || t === 'RelArcTo') {
          const x1 = curX;
          const y1 = curY;
          const bow = secPlan.value(r.ix, 'A');
          if (t === 'RelArcTo') {
            x += curX;
            y += curY;
          }
          if (Math.abs(bow) < 1e-12) {
            d.push('L' + VsdxRenderer.fmt(x) + ' ' + VsdxRenderer.fmt(y));
          } else {
            const chord = Math.sqrt((y - y1) * (y - y1) + (x - x1) * (x - x1));
            const radius = (4 * bow * bow + chord * chord) / (8 * Math.abs(bow));
            const large = Math.abs(bow) > radius ? 1 : 0;
            // 路径坐标保持 Visio 的 y 轴向上，由外层矩阵统一翻转；此时圆弧方向
            // 不能用 libvisio 翻转后的取值，正的 bow 应取 sweep=1，否则圆角会朝内凹。
            const sweep = bow > 0 ? 1 : 0;
            d.push('A' + VsdxRenderer.fmt(radius) + ' ' + VsdxRenderer.fmt(radius) + ' 0 ' +
              large + ' ' + sweep + ' ' + VsdxRenderer.fmt(x) + ' ' + VsdxRenderer.fmt(y));
          }
          curX = x;
          curY = y;
        } else if (t === 'EllipticalArcTo' || t === 'RelEllipticalArcTo') {
          if (t === 'RelEllipticalArcTo') {
            x += curX;
            y += curY;
          }
          const a = secPlan.value(r.ix, 'A');
          const b = secPlan.value(r.ix, 'B');
          const c = secPlan.value(r.ix, 'C');
          let dd = secPlan.value(r.ix, 'D');
          if (Math.abs(dd) < 1e-9) {
            dd = 1.0;
          }
          // 按 libvisio 的算法把“起点-控制点-终点”还原成椭圆弧（A 命令）。
          // 之前用二次贝塞尔近似会把平缓弧画成尖角（平板机身出现长刺）。
          const arcD = VsdxRenderer.ellipticalArc(curX, curY, x, y, a, b, c, dd);
          if (arcD !== '') {
            d.push(arcD);
          }
          curX = x;
          curY = y;
        } else if (t === 'Ellipse') {
          // Visio Ellipse 行：(X,Y) 为圆心，(A,B)、(C,D) 是椭圆上的两个点。
          // 用 A 到其直径对称点画两段 180° 圆弧，否则会画成两个重叠的“花瓣”。
          const cx = x;
          const cy = y;
          const lx = secPlan.value(r.ix, 'A');
          const ly = secPlan.value(r.ix, 'B');
          const tx = secPlan.value(r.ix, 'C');
          const ty = secPlan.value(r.ix, 'D');
          const rx = Math.sqrt((lx - cx) * (lx - cx) + (ly - cy) * (ly - cy));
          const ry = Math.sqrt((tx - cx) * (tx - cx) + (ty - cy) * (ty - cy));
          const ang = Math.atan2(ly - cy, lx - cx) * 180 / Math.PI;
          const ox = 2 * cx - lx;
          const oy = 2 * cy - ly;
          d.push('M' + VsdxRenderer.fmt(lx) + ' ' + VsdxRenderer.fmt(ly));
          d.push('A' + VsdxRenderer.fmt(rx) + ' ' + VsdxRenderer.fmt(ry) + ' ' +
            VsdxRenderer.fmt(ang) + ' 1 1 ' + VsdxRenderer.fmt(ox) + ' ' + VsdxRenderer.fmt(oy));
          d.push('A' + VsdxRenderer.fmt(rx) + ' ' + VsdxRenderer.fmt(ry) + ' ' +
            VsdxRenderer.fmt(ang) + ' 1 1 ' + VsdxRenderer.fmt(lx) + ' ' + VsdxRenderer.fmt(ly));
          d.push('Z');
          curX = lx;
          curY = ly;
        } else if (t === 'SplineStart') {
          // 样条控制点只影响弯曲程度；draw.io 对这类连接线也按直线渲染，
          // 这里直接忽略，起点仍是上一行留下的当前点。
        } else if (t === 'SplineKnot') {
          d.push('L' + VsdxRenderer.fmt(x) + ' ' + VsdxRenderer.fmt(y));
          curX = x;
          curY = y;
        } else if (t === 'InfiniteLine') {
          d.push('M' + VsdxRenderer.fmt(x) + ' ' + VsdxRenderer.fmt(y));
          curX = x;
          curY = y;
        } else if (t === 'NURBSTo' || t === 'PolylineTo') {
          d.push('L' + VsdxRenderer.fmt(x) + ' ' + VsdxRenderer.fmt(y));
          curX = x;
          curY = y;
        } else if (t === 'RelCubBezTo' || t === 'CubBezTo') {
          let a = secPlan.value(r.ix, 'A');
          let b = secPlan.value(r.ix, 'B');
          let c = secPlan.value(r.ix, 'C');
          let dd = secPlan.value(r.ix, 'D');
          if (t === 'RelCubBezTo') {
            x += curX;
            y += curY;
            a += curX;
            b += curY;
            c += curX;
            dd += curY;
          }
          d.push('C' + VsdxRenderer.fmt(a) + ' ' + VsdxRenderer.fmt(b) + ' ' +
            VsdxRenderer.fmt(c) + ' ' + VsdxRenderer.fmt(dd) + ' ' +
            VsdxRenderer.fmt(x) + ' ' + VsdxRenderer.fmt(y));
          curX = x;
          curY = y;
        } else if (t === 'RelQuadBezTo' || t === 'QuadBezTo') {
          let a = secPlan.value(r.ix, 'A');
          let b = secPlan.value(r.ix, 'B');
          if (t === 'RelQuadBezTo') {
            x += curX;
            y += curY;
            a += curX;
            b += curY;
          }
          d.push('Q' + VsdxRenderer.fmt(a) + ' ' + VsdxRenderer.fmt(b) + ' ' +
            VsdxRenderer.fmt(x) + ' ' + VsdxRenderer.fmt(y));
          curX = x;
          curY = y;
        }
        if (!started) {
          started = true;
          startX = curX;
          startY = curY;
        }
      }
      if (d.length > 0) {
        const item = new PathItem();
        item.d = d.join(' ');
        item.noFill = g.noFill;
        item.noLine = g.noLine;
        const dx = curX - startX;
        const dy = curY - startY;
        item.closed = item.d.indexOf('Z') >= 0 ||
          (Math.sqrt(dx * dx + dy * dy) < 1e-6 && d.length > 1);
        out.push(item);
      }
    });
    return out;
  }

  /** 椭圆弧（Visio EllipticalArcTo -> SVG A 命令），移植自 libvisio。
   *  Visio 的 C 单元格（椭圆倾角）以弧度存储。 */
  private static ellipticalArc(x1: number, y1: number, x3: number, y3: number,
    x2: number, y2: number, angle: number, ecc: number): string {
    const ca = Math.cos(angle);
    const sa = Math.sin(angle);
    const x1n = x1 * ca + y1 * sa;
    const y1n = ecc * (y1 * ca - x1 * sa);
    const x2n = x2 * ca + y2 * sa;
    const y2n = ecc * (y2 * ca - x2 * sa);
    const x3n = x3 * ca + y3 * sa;
    const y3n = ecc * (y3 * ca - x3 * sa);
    const den = (x1n - x2n) * (y2n - y3n) - (x2n - x3n) * (y1n - y2n);
    if (Math.abs(den) < 1e-10) {
      return 'L' + VsdxRenderer.fmt(x3) + ' ' + VsdxRenderer.fmt(y3);
    }
    const x0 = ((x1n - x2n) * (x1n + x2n) * (y2n - y3n) -
      (x2n - x3n) * (x2n + x3n) * (y1n - y2n) +
      (y1n - y2n) * (y2n - y3n) * (y1n - y3n)) / (2 * den);
    const y0 = ((x1n - x2n) * (x2n - x3n) * (x1n - x3n) +
      (x2n - x3n) * (y1n - y2n) * (y1n + y2n) -
      (x1n - x2n) * (y2n - y3n) * (y2n + y3n)) / (-2 * den);
    const rx = Math.sqrt((x1n - x0) * (x1n - x0) + (y1n - y0) * (y1n - y0));
    const ry = ecc !== 0 ? rx / ecc : rx;
    const centreSide = (x3n - x1n) * (y0 - y1n) - (y3n - y1n) * (x0 - x1n);
    const midSide = (x3n - x1n) * (y2n - y1n) - (y3n - y1n) * (x2n - x1n);
    let large = (centreSide > 0 && midSide > 0) || (centreSide < 0 && midSide < 0) ? 1 : 0;
    if (!isFinite(rx) || !isFinite(ry)) {
      return 'L' + VsdxRenderer.fmt(x3) + ' ' + VsdxRenderer.fmt(y3);
    }
    // 起点与终点很接近时，三点几乎共线会解出极大半径；这类弧实际是很平缓的
    // 小弧（Visio 里常用于圆角/装饰），必须取小弧，否则会画成整圆。
    const chord = Math.sqrt((x3 - x1) * (x3 - x1) + (y3 - y1) * (y3 - y1));
    if (chord < 1e-9) {
      return '';
    }
    if (rx > 2.5 * chord) {
      large = 0;
    }
    const sweep = midSide > 0 ? 0 : 1;
    return 'A' + VsdxRenderer.fmt(rx) + ' ' + VsdxRenderer.fmt(ry) + ' ' +
      VsdxRenderer.fmt(angle * 180 / Math.PI) + ' ' + large + ' ' + sweep + ' ' +
      VsdxRenderer.fmt(x3) + ' ' + VsdxRenderer.fmt(y3);
  }

  // ---------------- 颜色 / 填充 / 线 ----------------
  private colorOf(v: string): string {
    if (v === null || v === undefined || v === '') {
      return '';
    }
    const s = v.trim();
    if (s.startsWith('#')) {
      return s;
    }
    const n = Number(s);
    if (isNaN(n)) {
      return '';
    }
    const c = this.doc.colors.get(n.toFixed(0));
    return c === undefined ? '' : c;
  }

  private fillStyle(shape: ShapeData, env: Env, master: ShapeData | null): string[] {
    // 返回 [fill, opacity]
    const pat = Math.floor(env.cell('FillPattern'));
    // 连接线通常由几何段的 NoFill=1 关闭填充；像“45 度双向箭头”这类
    // 一维闭合图形需要正常填充，因此这里不再按一维判定直接禁用填充。
    if (pat === 0) {
      return ['none', '1'];
    }
    let trans = env.cell('FillForegndTrans');
    const fg = this.colorOf(env.raw('FillForegnd'));
    const fill = fg !== '' ? fg : '#FFFFFF';
    let rows = shape.sections.get('FillGradient');
    let mrows: Map<string, Map<string, Cell>> | undefined = undefined;
    if (master !== null) {
      mrows = master.sections.get('FillGradient');
    }
    if (rows === undefined || rows.size === 0) {
      // 母版子图形的渐变段保存在母版里，页面子图形只有 MasterShape 引用。
      rows = mrows;
      mrows = undefined;
    }
    if (rows !== undefined && rows.size > 0 && Math.floor(env.cell('FillGradientEnabled')) !== 0) {
      const keys: string[] = [];
      rows.forEach((v: Map<string, Cell>, k: string) => {
        keys.push(k);
      });
      keys.sort((a: string, b: string) => Number(a) - Number(b));
      const stops: string[] = [];
      let count = 0;
      for (let i = 0; i < keys.length; i++) {
        const cells = rows.get(keys[i]);
        const mcell = mrows !== undefined ? mrows.get(keys[i]) : undefined;
        if (cells === undefined && mcell === undefined) {
          continue;
        }
        // 页面里常只覆盖 GradientStopColorTrans，颜色/位置仍要回母版取。
        const sc = cells !== undefined ? cells.get('GradientStopColor') : undefined;
        const msc = mcell !== undefined ? mcell.get('GradientStopColor') : undefined;
        const col = sc !== undefined && sc.v !== '' ? this.colorOf(sc.v) :
          (msc !== undefined ? this.colorOf(msc.v) : '');
        if (col === '') {
          continue;
        }
        const posCell = cells !== undefined ? cells.get('GradientStopPosition') : undefined;
        const mposCell = mcell !== undefined ? mcell.get('GradientStopPosition') : undefined;
        const posCellUse = posCell !== undefined ? posCell : mposCell;
        const pos = posCellUse !== undefined ? VisioModel.num(posCellUse.v, 0) : (count === 0 ? 0 : 1);
        const trCell = cells !== undefined ? cells.get('GradientStopColorTrans') : undefined;
        const mtrCell = mcell !== undefined ? mcell.get('GradientStopColorTrans') : undefined;
        const trCellUse = trCell !== undefined ? trCell : mtrCell;
        const alpha = 1.0 - (trCellUse !== undefined ? VisioModel.num(trCellUse.v, 0) : 0);
        stops.push('<stop offset="' + VsdxRenderer.fmt(pos) + '" stop-color="' + col +
          '" stop-opacity="' + alpha.toFixed(3) + '"/>');
        count++;
      }
      if (stops.length >= 2) {
        this.gid++;
        const id = 'grad' + this.gid;
        const ang = env.cell('FillGradientAngle');
        const dx = Math.cos(ang);
        const dy = Math.sin(ang);
        this.defs.push('<linearGradient id="' + id + '" x1="' + (0.5 - dx * 0.5).toFixed(3) +
          '" y1="' + (0.5 + dy * 0.5).toFixed(3) + '" x2="' + (0.5 + dx * 0.5).toFixed(3) +
          '" y2="' + (0.5 - dy * 0.5).toFixed(3) + '">' + stops.join('') + '</linearGradient>');
        return ['url(#' + id + ')', (1 - trans).toString()];
      }
    }
    if (trans < 0) {
      trans = 0;
    }
    return [fill, (1 - trans).toString()];
  }

  private lineStyle(env: Env): string {
    const pat = Math.floor(env.cell('LinePattern'));
    if (pat === 0) {
      return '';
    }
    let w = env.cell('LineWeight');
    if (w <= 0) {
      w = 0.01;
    }
    const col = this.colorOf(env.raw('LineColor'));
    const color = col !== '' ? col : '#000000';
    let dash = '';
    if (pat >= 2) {
      if (pat === 2 || pat === 6 || pat === 8 || pat === 10 || pat === 12 || pat === 14 || pat === 16) {
        dash = ' stroke-dasharray="' + VsdxRenderer.fmt(w * 4) + ' ' + VsdxRenderer.fmt(w * 3) + '"';
      } else if (pat === 3 || pat === 7 || pat === 9 || pat === 11 || pat === 13 || pat === 15 || pat === 17) {
        dash = ' stroke-dasharray="' + VsdxRenderer.fmt(w * 1.2) + ' ' + VsdxRenderer.fmt(w * 2.4) + '"';
      } else {
        dash = ' stroke-dasharray="' + VsdxRenderer.fmt(w * 4) + ' ' + VsdxRenderer.fmt(w * 2) + ' ' +
          VsdxRenderer.fmt(w) + ' ' + VsdxRenderer.fmt(w * 2) + '"';
      }
    }
    const op = 1 - env.cell('LineColorTrans');
    return ' stroke="' + color + '" stroke-width="' + VsdxRenderer.fmt(w) + '"' + dash +
      ' stroke-opacity="' + op.toFixed(3) + '" stroke-linejoin="round" stroke-linecap="round"';
  }

  // ---------------- 文本 ----------------
  private static charWidth(ch: string, size: number): number {
    const code = ch.charCodeAt(0);
    if (code >= 0x2E80) {
      return size;
    }
    if ('iljI.,:;!|\'`'.indexOf(ch) >= 0) {
      return size * 0.3;
    }
    if (ch === ' ') {
      return size * 0.3;
    }
    if (ch === ch.toUpperCase() && ch !== ch.toLowerCase()) {
      return size * 0.62;
    }
    if (ch >= '0' && ch <= '9') {
      return size * 0.62;
    }
    return size * 0.52;
  }

  private wrapText(text: string, size: number, maxw: number): string[] {
    const lines: string[] = [];
    const paras = text.replace(new RegExp('\\r\\n', 'g'), '\n').split('\n');
    for (let p = 0; p < paras.length; p++) {
      const para = paras[p];
      if (para === '') {
        lines.push('');
        continue;
      }
      let cur = '';
      let curw = 0;
      for (let i = 0; i < para.length; i++) {
        const ch = para.charAt(i);
        const cw = VsdxRenderer.charWidth(ch, size);
        if (maxw > 0 && curw + cw > maxw && cur !== '') {
          lines.push(cur);
          cur = '';
          curw = 0;
        }
        cur += ch;
        curw += cw;
      }
      lines.push(cur);
    }
    return lines;
  }

  private charCells(shape: ShapeData, master: ShapeData | null): Map<string, Map<string, Cell>> {
    const res: Map<string, Map<string, Cell>> = new Map<string, Map<string, Cell>>();
    if (master !== null) {
      const msec = master.sections.get('Character');
      if (msec !== undefined) {
        msec.forEach((cells: Map<string, Cell>, ix: string) => {
          res.set(ix, cells);
        });
      }
    }
    const osec = shape.sections.get('Character');
    if (osec !== undefined) {
      osec.forEach((cells: Map<string, Cell>, ix: string) => {
        res.set(ix, cells);
      });
    }
    return res;
  }

  private static cellVal(cells: Map<string, Cell> | undefined, name: string, def: number): number {
    if (cells === undefined) {
      return def;
    }
    const c = cells.get(name);
    if (c === undefined || c.v === '') {
      return def;
    }
    return VisioModel.num(c.v, def);
  }

  /** 图形与母版都没写 Character.Size 时，按 TextStyle 链从样式表继承字号。 */
  private styleCharSize(shape: ShapeData, master: ShapeData | null): number {
    let sid = '';
    const own = shape.cells.get('TextStyle');
    if (own !== undefined && own.v !== '') {
      sid = own.v;
    } else {
      sid = shape.textStyle;
    }
    if (sid === '' && master !== null) {
      const ms = master.cells.get('TextStyle');
      if (ms !== undefined && ms.v !== '') {
        sid = ms.v;
      } else {
        sid = master.textStyle;
      }
    }
    const seen: Set<string> = new Set<string>();
    while (sid !== '' && sid !== '-1' && !seen.has(sid)) {
      seen.add(sid);
      const st = this.doc.styles.get(sid);
      if (st === undefined) {
        break;
      }
      const c = st.charCells.get('Size');
      if (c !== undefined && c.v !== '') {
        return VisioModel.num(c.v, 0);
      }
      sid = st.text;
    }
    return 0;
  }

  private renderText(shape: ShapeData, master: ShapeData | null, env: Env,
    mat: number[], out: string[]): void {
    let text = shape.text;
    const charRows = this.charCells(shape, master);
    if (text === null && master !== null) {
      text = master.text;
    }
    if (text === null) {
      return;
    }
    // 段落分隔统一成 '\n'：VSDX 里的换行可能带 '\r'，若不归一化，
    // 去掉尾部换行后仍会残留单个 '\r'，被当成空行，导致文字整体偏移。
    text = text.replace(new RegExp('\\r\\n', 'g'), '\n').replace(new RegExp('\\r', 'g'), '\n');
    while (text.endsWith('\n')) {
      text = text.substring(0, text.length - 1);
    }
    if (text.trim() === '') {
      return;
    }
    const char = charRows.get('0');
    let para = new Map<string, Cell>();
    if (master !== null) {
      const mp = master.sections.get('Paragraph');
      if (mp !== undefined && mp.has('0')) {
        const c = mp.get('0');
        if (c !== undefined) {
          para = c;
        }
      }
    }
    const op = shape.sections.get('Paragraph');
    if (op !== undefined && op.has('0')) {
      const c = op.get('0');
      if (c !== undefined) {
        const merged = new Map<string, Cell>();
        para.forEach((v: Cell, k: string) => {
          merged.set(k, v);
        });
        c.forEach((v: Cell, k: string) => {
          merged.set(k, v);
        });
        para = merged;
      }
    }
    let tb = new Map<string, Cell>();
    if (master !== null) {
      const mtb = master.sections.get('TextBlock');
      if (mtb !== undefined && mtb.has('0')) {
        const c = mtb.get('0');
        if (c !== undefined) {
          tb = c;
        }
      }
    }
    const otb = shape.sections.get('TextBlock');
    if (otb !== undefined && otb.has('0')) {
      const c = otb.get('0');
      if (c !== undefined) {
        const merged = new Map<string, Cell>();
        tb.forEach((v: Cell, k: string) => {
          merged.set(k, v);
        });
        c.forEach((v: Cell, k: string) => {
          merged.set(k, v);
        });
        tb = merged;
      }
    }
    let size = VsdxRenderer.cellVal(char, 'Size', 0);
    if (size <= 0) {
      size = this.styleCharSize(shape, master);
    }
    if (size <= 0) {
      size = 0.1667;
    }
    let col = '#000000';
    if (char !== undefined) {
      const cc = char.get('Color');
      if (cc !== undefined) {
        const resolved = this.colorOf(cc.v);
        if (resolved !== '') {
          col = resolved;
        }
      }
    }
    let font = 'sans-serif';
    if (char !== undefined) {
      const fc = char.get('Font');
      if (fc !== undefined && fc.v !== '') {
        font = fc.v;
      }
      const af = char.get('AsianFont');
      if (af !== undefined && af.v !== '') {
        let hasCjk = false;
        for (let i = 0; i < text.length; i++) {
          if (text.charCodeAt(i) >= 0x2E80) {
            hasCjk = true;
            break;
          }
        }
        if (hasCjk) {
          font = af.v;
        }
      }
    }
    const style = Math.floor(VsdxRenderer.cellVal(char, 'Style', 0));
    const weight = (style & 1) !== 0 ? 'bold' : 'normal';
    const italic = (style & 2) !== 0 ? 'italic' : 'normal';
    const ml = VsdxRenderer.cellVal(tb, 'LeftMargin', 0.0556);
    const mr = VsdxRenderer.cellVal(tb, 'RightMargin', 0.0556);
    const mt = VsdxRenderer.cellVal(tb, 'TopMargin', 0.0556);
    const mb = VsdxRenderer.cellVal(tb, 'BottomMargin', 0.0556);
    // 文本对齐方式：VerticalAlign 可能直接写在 Shape 单元格里（容器类图形），
    // 也可能在 TextBlock 段里，优先取合并后的单元格值。
    let valign = Math.floor(VsdxRenderer.cellVal(tb, 'VerticalAlign', 1));
    const vaRaw = env.raw('VerticalAlign');
    if (vaRaw !== '') {
      valign = Math.floor(VisioModel.num(vaRaw, 1));
    }

    // 文本块严格按 Visio 的 TxtPin/TxtLocPin/TxtWidth/TxtHeight 摆放，
    // 而不是取图形包围盒（draw.io 会把“用户”等标签居中，与 Visio 不符）。
    // 换行宽度取“文本框宽度”和“图形宽度”的较大值：汉字宽度是估算值，
    // 若严格用较窄的 TxtWidth 会把“保存到磁盘”等标签过早折行。
    let tw = Math.abs(env.cell('TxtWidth'));
    if (tw < Math.abs(env.cell('Width'))) {
      tw = Math.abs(env.cell('Width'));
    }
    let th = Math.abs(env.cell('TxtHeight'));
    if (Math.abs(th) < 1e-9) {
      th = Math.abs(env.cell('Height'));
    }
    let tpx = env.cell('TxtPinX');
    let tpy = env.cell('TxtPinY');
    if (!shape.cells.has('TxtPinX') && (master === null || !master.cells.has('TxtPinX'))) {
      tpx = env.cell('Width') * 0.5;
    }
    if (!shape.cells.has('TxtPinY') && (master === null || !master.cells.has('TxtPinY'))) {
      tpy = env.cell('Height') * 0.5;
    }
    let tlpx = env.cell('TxtLocPinX');
    let tlpy = env.cell('TxtLocPinY');
    // 只有单元格完全缺失时才用“居中”默认值；显式的 0 是 Visio 的真实取值
    // （如数据库圆柱的文字块，TxtLocPinY=0 表示文字块底边在 TxtPinY 处）。
    const hasTlpx = shape.cells.has('TxtLocPinX') || (master !== null && master.cells.has('TxtLocPinX'));
    const hasTlpy = shape.cells.has('TxtLocPinY') || (master !== null && master.cells.has('TxtLocPinY'));
    if (!hasTlpx && Math.abs(tw) > 1e-9) {
      tlpx = tw * 0.5;
    }
    if (!hasTlpy && Math.abs(th) > 1e-9) {
      tlpy = th * 0.5;
    }
    const tx = tpx - tlpx;
    const ty = tpy - tlpy;
    const tang = env.cell('TxtAngle');
    // 汉字/拉丁字宽为估算值，给出少量溢出余量，避免本应单行的标签被过早折行；
    // 但对“竖向窄条”文字块（如数据库圆柱，TxtHeight 远大于 TxtWidth）按实际宽度折行，
    // 否则会把“数据库服务器”折成 4+2 而不是与 Visio/draw.io 一致的 3+3。
    let wrapFactor = 1.3;
    if (Math.abs(th) > Math.abs(tw) * 1.2) {
      wrapFactor = 1.0;
    }
    // 一维图形（连接线）的文字按 Visio 习惯放在连接线中点附近，且保持水平；
    // 这类标签的“文本框”往往很窄，自动折行会把“行驶模块（腹足）”拆成多行，
    // 因此只保留文本里显式写出的换行。
    const is1d = shape.cells.has('BeginX') || shape.cells.has('EndX');
    const maxw = is1d ? 1e6 : Math.max(0.01, (Math.abs(tw) - ml - mr) * wrapFactor);
    const lines = this.wrapText(text, size, maxw);
    const lh = size * 1.25;
    const total = lines.length * lh;
    const ha = Math.floor(VsdxRenderer.cellVal(para, 'HorzAlign', 1));
    if (is1d) {
      const mid = this.pathMidpoint();
      if (mid !== null) {
        const X = mat[0] * mid[0] + mat[2] * mid[1] + mat[4];
        const Y = mat[1] * mid[0] + mat[3] * mid[1] + mat[5];
        const lineH = size * 1.25;
        const startY = -(lines.length - 1) * lineH / 2;
        out.push('<g transform="translate(' + VsdxRenderer.fmt(X) + ',' +
          VsdxRenderer.fmt(Y - 0.02) + ')" font-family="' + VsdxRenderer.escapeAttr(font) +
          '" font-size="' + VsdxRenderer.fmt(size) + '" fill="' + col + '" font-weight="' + weight +
          '" font-style="' + italic + '">');
        for (let i = 0; i < lines.length; i++) {
          const v = startY + i * lineH + size * 0.35;
          out.push('<text x="0" y="' + VsdxRenderer.fmt(v) + '" text-anchor="middle">' +
            VsdxRenderer.escapeText(lines[i]) + '</text>');
        }
        out.push('</g>');
        return;
      }
    }
    let baseV = 0;
    if (valign === 0) {
      baseV = mt;
    } else if (valign === 2) {
      baseV = Math.abs(th) - mb - total;
    } else {
      baseV = (Math.abs(th) - total) / 2;
    }
    if (baseV < mt) {
      baseV = mt;
    }
    let m = VsdxRenderer.mul(mat, VsdxRenderer.translate(tx, ty));
    if (Math.abs(tang) > 1e-9) {
      m = VsdxRenderer.mul(m, VsdxRenderer.rotate(tang));
    }
    m = VsdxRenderer.mul(m, VsdxRenderer.translate(0, Math.abs(th)));
    m = VsdxRenderer.mul(m, [1, 0, 0, -1, 0, 0]);

    out.push('<g transform="' + VsdxRenderer.matStr(m) + '" font-family="' + VsdxRenderer.escapeAttr(font) +
      '" font-size="' + VsdxRenderer.fmt(size) + '" fill="' + col + '" font-weight="' + weight +
      '" font-style="' + italic + '">');
    for (let i = 0; i < lines.length; i++) {
      const v = baseV + i * lh + size * 0.82;
      let x = 0;
      let anchor = 'middle';
      if (ha === 0) {
        x = ml;
        anchor = 'start';
      } else if (ha === 2) {
        x = Math.abs(tw) - mr;
        anchor = 'end';
      } else {
        x = (ml + Math.abs(tw) - mr) / 2;
      }
      out.push('<text x="' + VsdxRenderer.fmt(x) + '" y="' + VsdxRenderer.fmt(v) +
        '" text-anchor="' + anchor + '">' + VsdxRenderer.escapeText(lines[i]) + '</text>');
    }
    out.push('</g>');
  }

  /** 计算当前图形几何路径的中点（按弧长），用于连接线文字定位。 */
  private pathMidpoint(): number[] | null {
    const xs: number[] = [];
    const ys: number[] = [];
    let firstIsMove = false;
    let firstRow = true;
    this.activePlans.forEach((plan: SecPlan) => {
      for (let i = 0; i < plan.rows.length; i++) {
        const t = plan.rows[i].type;
        if (t === 'MoveTo' || t === 'RelMoveTo' || t === 'LineTo' || t === 'RelLineTo') {
          if (firstRow) {
            firstIsMove = t === 'MoveTo' || t === 'RelMoveTo';
            firstRow = false;
          }
          xs.push(plan.value(plan.rows[i].ix, 'X'));
          ys.push(plan.value(plan.rows[i].ix, 'Y'));
        }
      }
    });
    if (xs.length === 0) {
      return null;
    }
    if (!firstIsMove) {
      xs.unshift(0);
      ys.unshift(0);
    }
    // 闭合轮廓（如“45 度双向箭头”）的文字应位于图形中心而不是轮廓中点上，
    // 返回 null 让调用方按包围盒居中摆放。
    const dcx = xs[xs.length - 1] - xs[0];
    const dcy = ys[ys.length - 1] - ys[0];
    if (Math.sqrt(dcx * dcx + dcy * dcy) < 1e-6) {
      return null;
    }
    let total = 0;
    for (let i = 1; i < xs.length; i++) {
      total += Math.sqrt((xs[i] - xs[i - 1]) * (xs[i] - xs[i - 1]) +
        (ys[i] - ys[i - 1]) * (ys[i] - ys[i - 1]));
    }
    if (total < 1e-9) {
      return [xs[0], ys[0]];
    }
    let acc = 0;
    for (let i = 1; i < xs.length; i++) {
      const seg = Math.sqrt((xs[i] - xs[i - 1]) * (xs[i] - xs[i - 1]) +
        (ys[i] - ys[i - 1]) * (ys[i] - ys[i - 1]));
      if (acc + seg >= total / 2) {
        const r = seg > 1e-12 ? (total / 2 - acc) / seg : 0;
        return [xs[i - 1] + (xs[i] - xs[i - 1]) * r, ys[i - 1] + (ys[i] - ys[i - 1]) * r];
      }
      acc += seg;
    }
    return [xs[xs.length - 1], ys[ys.length - 1]];
  }

  /** 在母版图形树中按 ID 查找子图形（用于 MasterShape 继承）。 */
  private static findShapeById(root: ShapeData, id: string): ShapeData | null {
    if (root.id === id) {
      return root;
    }
    for (let i = 0; i < root.children.length; i++) {
      const found = VsdxRenderer.findShapeById(root.children[i], id);
      if (found !== null) {
        return found;
      }
    }
    return null;
  }

  private static escapeText(s: string): string {
    return s.replace(new RegExp('&', 'g'), '&amp;')
      .replace(new RegExp('<', 'g'), '&lt;')
      .replace(new RegExp('>', 'g'), '&gt;');
  }

  private static escapeAttr(s: string): string {
    return VsdxRenderer.escapeText(s).replace(new RegExp('"', 'g'), '&quot;');
  }

  // ---------------- 图形 ----------------
  private renderShape(shape: ShapeData, master: ShapeData | null, parentMat: number[],
    out: string[], depth: number): void {
    if (depth > 12) {
      return;
    }
    const env = new Env(shape, master, this.doc);
    const geo = this.planGeometry(shape, master, env);
    this.activePlans = env.out;
    const m = VsdxRenderer.mul(parentMat, this.shapeMatrix(env));
    const children: ShapeData[] = shape.children.length > 0 ? shape.children :
      (master !== null ? master.children : []);
    const paths = this.buildPaths(geo);
    const mstr = VsdxRenderer.matStr(m);

    if (paths.length > 0) {
      const fillInfo = this.fillStyle(shape, env, master);
      const line = this.lineStyle(env);
      out.push('<g transform="' + mstr + '">');
      // 阴影
      const shadowOn = Math.floor(env.cell('ShdwPattern')) !== 0;
      if (shadowOn && fillInfo[0] !== 'none') {
        const shadowColor = this.colorOf(env.raw('ShdwForegnd'));
        const sc = shadowColor !== '' ? shadowColor : '#C0C0C0';
        const ox = env.cell('ShapeShdwOffsetX');
        const oy = env.cell('ShapeShdwOffsetY');
        out.push('<g transform="translate(' + VsdxRenderer.fmt(ox) + ',' + VsdxRenderer.fmt(oy) +
          ')" fill="' + sc + '" fill-opacity="0.5">');
        const shadow1d = shape.cells.has('BeginX') || shape.cells.has('EndX');
        for (let i = 0; i < paths.length; i++) {
          if (!paths[i].noFill && (!shadow1d || paths[i].closed)) {
            out.push('<path d="' + paths[i].d + '"/>');
          }
        }
        out.push('</g>');
      }
      const is1dShape = shape.cells.has('BeginX') || shape.cells.has('EndX');
      for (let i = 0; i < paths.length; i++) {
        const p = paths[i];
        // 未闭合的一维图形（连接线）不填充，否则会画出大片色块。
        const sfill = (p.noFill || (is1dShape && !p.closed)) ? 'none' : fillInfo[0];
        const sline = p.noLine ? '' : line;
        if (sfill !== 'none' || sline !== '') {
          let opStr = '';
          if (sfill !== 'none' && Number(fillInfo[1]) < 1) {
            opStr = ' fill-opacity="' + Number(fillInfo[1]).toFixed(3) + '"';
          }
          out.push('<path d="' + p.d + '" fill="' + sfill + '"' + opStr + sline + '/>');
        }
      }
      if (line !== '') {
        if (Math.floor(env.cell('EndArrow')) > 0) {
          this.drawArrow(shape, env, geo, out, false);
        }
        if (Math.floor(env.cell('BeginArrow')) > 0) {
          this.drawArrow(shape, env, geo, out, true);
        }
      }
      out.push('</g>');
    }

    // 外部图片
    if (shape.foreign !== null && this.currentPage !== null) {
      const path = this.currentPage.mediaRels.get(shape.foreign.rel);
      if (path !== undefined) {
        const href = this.imageDataUri(path);
        if (href !== '') {
          const f = shape.foreign;
          let iw = f.width;
          let ih = f.height;
          if (iw <= 0) {
            iw = Math.abs(env.cell('Width'));
          }
          if (ih <= 0) {
            ih = Math.abs(env.cell('Height'));
          }
          out.push('<g transform="' + mstr + '">');
          out.push('<g transform="translate(' + VsdxRenderer.fmt(f.offsetX) + ',' +
            VsdxRenderer.fmt(f.offsetY + ih) + ') scale(1,-1)">');
          out.push('<image x="0" y="0" width="' + VsdxRenderer.fmt(iw) + '" height="' +
            VsdxRenderer.fmt(ih) + '" preserveAspectRatio="none" href="' + href + '"/>');
          out.push('</g></g>');
        }
      }
    }

    if (children.length > 0) {
      // 组合图形的子图形 Pin 位于组合的局部坐标系中，父矩阵直接用实例矩阵 m；
      // 只带 MasterShape 引用（无自有 Pin）的子图形，其 Pin/几何都在母版坐标系里，
      // 还要乘以实例相对母版的缩放，才能落在放大的组合内部正确位置。
      for (let i = 0; i < children.length; i++) {
        const c = children[i];
        let cm: ShapeData | null = null;
        if (master !== null && c.masterShape !== '') {
          cm = VsdxRenderer.findShapeById(master, c.masterShape);
        }
        let pm = m;
        if (cm !== null && master !== null && !c.cells.has('PinX')) {
          // 只有“完全继承母版”的子图形（无自有 Width/几何/文本位置）才需要按
          // 实例相对母版的缩放映射；页面里已给出 Width/TxtPin 的子图形，其坐标
          // 本来就是实例局部坐标，直接使用实例矩阵即可（否则“WEB服务器”标签会被放大）。
          const ownPlacement = c.cells.has('Width') || c.cells.has('Height') ||
            c.cells.has('TxtPinX') || c.cells.has('TxtPinY') || c.geom.size > 0;
          if (!ownPlacement) {
            const me = new Env(master, null, this.doc);
            const mw = me.cell('Width');
            const mh = me.cell('Height');
            const sx = Math.abs(mw) > 1e-9 ? env.cell('Width') / mw : 1;
            const sy = Math.abs(mh) > 1e-9 ? env.cell('Height') / mh : 1;
            pm = VsdxRenderer.mul(m, [sx, 0, 0, sy, 0, 0]);
          }
        }
        this.renderShape(c, cm, pm, out, depth + 1);
      }
      // 组合图形自身也可能带文字（如“NAT”“TURN服务器”“STUN服务器”），
      // 子图形只是组成组合的图形，文本要单独渲染，否则会整块丢失。
      this.renderText(shape, master, env, m, out);
      return;
    }
    this.renderText(shape, master, env, m, out);
  }

  private drawArrow(shape: ShapeData, env: Env, geo: Map<string, GeomSection>,
    out: string[], begin: boolean): void {
    const seg = this.lastSegment(geo, begin);
    if (seg === null) {
      return;
    }
    const dx = seg[2] - seg[0];
    const dy = seg[3] - seg[1];
    const len = Math.sqrt(dx * dx + dy * dy);
    if (len < 1e-9) {
      return;
    }
    const ux = dx / len;
    const uy = dy / len;
    let lw = env.cell('LineWeight');
    if (lw <= 0) {
      lw = 0.01;
    }
    const size = Math.max(0.06, lw * 10);
    const wid = size * 0.55;
    const px = -uy;
    const py = ux;
    const bx = seg[2] - ux * size;
    const by = seg[3] - uy * size;
    const col = this.colorOf(env.raw('LineColor'));
    const color = col !== '' ? col : '#000000';
    out.push('<path d="M' + VsdxRenderer.fmt(seg[2]) + ' ' + VsdxRenderer.fmt(seg[3]) +
      ' L' + VsdxRenderer.fmt(bx + px * wid) + ' ' + VsdxRenderer.fmt(by + py * wid) +
      ' L' + VsdxRenderer.fmt(bx - px * wid) + ' ' + VsdxRenderer.fmt(by - py * wid) +
      ' Z" fill="' + color + '"/>');
  }

  private lastSegment(geo: Map<string, GeomSection>, begin: boolean): number[] | null {
    const pts: number[] = [];
    geo.forEach((g: GeomSection) => {
      const plan = this.activePlans.get(g.ix);
      if (plan === undefined) {
        return;
      }
      for (let i = 0; i < plan.rows.length; i++) {
        const t = plan.rows[i].type;
        const x = plan.value(plan.rows[i].ix, 'X');
        const y = plan.value(plan.rows[i].ix, 'Y');
        if (t === 'MoveTo' || t === 'RelMoveTo' || t === 'LineTo' || t === 'RelLineTo' ||
          t === 'SplineKnot') {
          pts.push(x);
          pts.push(y);
        }
      }
    });
    if (pts.length < 4) {
      return null;
    }
    if (begin) {
      // 起点箭头应朝路径起始方向（向外），因此把线段方向反过来。
      return [pts[2], pts[3], pts[0], pts[1]];
    }
    const n = pts.length;
    return [pts[n - 4], pts[n - 3], pts[n - 2], pts[n - 1]];
  }

  private imageDataUri(path: string): string {
    const cached = this.imageCache.get(path);
    if (cached !== undefined) {
      return cached;
    }
    if (!FileUtil.exists(path)) {
      return '';
    }
    try {
      const bytes = FileUtil.readBytes(path);
      const helper = new util.Base64Helper();
      const b64 = helper.encodeToStringSync(bytes);
      let mime = 'image/png';
      const lower = path.toLowerCase();
      if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
        mime = 'image/jpeg';
      } else if (lower.endsWith('.gif')) {
        mime = 'image/gif';
      } else if (lower.endsWith('.bmp')) {
        mime = 'image/bmp';
      } else if (lower.endsWith('.svg')) {
        mime = 'image/svg+xml';
      }
      const uri = 'data:' + mime + ';base64,' + b64;
      this.imageCache.set(path, uri);
      return uri;
    } catch (e) {
      return '';
    }
  }

  // ---------------- 页面 ----------------
  private isShapeVisible(shape: ShapeData): boolean {
    if (this.currentPage === null || this.currentPage.layerVisible.size === 0) {
      return true;
    }
    const c = shape.cells.get('LayerMember');
    if (c === undefined || c.v === '') {
      return true;
    }
    const members = c.v.split(',');
    let anyVisible = false;
    for (let i = 0; i < members.length; i++) {
      const raw = members[i].trim();
      if (raw === '') {
        continue;
      }
      const n = Number(raw);
      if (isNaN(n)) {
        continue;
      }
      const vis = this.currentPage.layerVisible.get(n.toFixed(0));
      if (vis === undefined || vis) {
        anyVisible = true;
        break;
      }
    }
    return anyVisible || members.length === 0;
  }

  /** 渲染指定页面为 SVG 字符串。 */
  renderPage(pageIndex: number): string {
    if (pageIndex < 0 || pageIndex >= this.doc.pages.length) {
      throw new Error('页面索引超出范围');
    }
    const page = this.doc.pages[pageIndex];
    this.currentPage = page;
    this.pageW = page.width > 0 ? page.width : 8.5;
    this.pageH = page.height > 0 ? page.height : 11.0;
    this.defs = [];
    this.activePlans = new Map<string, SecPlan>();
    const body: string[] = [];
    for (let i = 0; i < page.shapes.length; i++) {
      const s = page.shapes[i];
      if (!this.isShapeVisible(s)) {
        continue;
      }
      let master: ShapeData | null = null;
      if (s.master !== '') {
        const md = this.doc.masters.get(s.master);
        if (md !== undefined) {
          const msid = s.masterShape !== '' ? s.masterShape : md.firstId;
          const found = md.byId.get(msid);
          if (found !== undefined) {
            master = found;
          } else {
            const first = md.byId.get(md.firstId);
            if (first !== undefined) {
              master = first;
            }
          }
        }
      }
      this.renderShape(s, master, this.pageMatrix(), body, 0);
    }
    const svg: string[] = [];
    svg.push('<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" ' +
      'viewBox="0 0 ' + VsdxRenderer.fmt(this.pageW) + ' ' + VsdxRenderer.fmt(this.pageH) +
      '" width="100%" height="100%">');
    svg.push('<rect x="0" y="0" width="' + VsdxRenderer.fmt(this.pageW) + '" height="' +
      VsdxRenderer.fmt(this.pageH) + '" fill="#FFFFFF"/>');
    if (this.defs.length > 0) {
      svg.push('<defs>' + this.defs.join('') + '</defs>');
    }
    for (let i = 0; i < body.length; i++) {
      svg.push(body[i]);
    }
    svg.push('</svg>');
    return svg.join('\n');
  }
}
