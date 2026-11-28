import { XmlLite } from './XmlLite';

/**
 * pptx 数据模型（ECMA-376 Part 1，PresentationML + DrawingML）。
 *
 * 坐标一律用 EMU（English Metric Unit）：1 in = 914400 EMU，1 px@96dpi = 9525 EMU，
 * 1 pt = 12700 EMU。渲染层再统一换算成 px，避免中途丢精度。
 * 尺寸/字号里出现 0 或负数表示「本层未指定」，由继承链的上一层补上。
 */

export const EMU_PER_PX: number = 9525;
export const EMU_PER_PT: number = 12700;
export const EMU_PER_IN: number = 914400;

/** 幻灯片坐标框（EMU，已完成到幻灯片坐标系的换算）。 */
export interface PpRect {
  x: number;
  y: number;
  w: number;
  h: number;
}

/** 颜色/填充取值来源的分类。 */
export class PpFillKind {
  /** 未指定，继续向继承链上层找 */
  static readonly UNSET: string = 'unset';
  /** 显式无填充 */
  static readonly NONE: string = 'none';
  static readonly SOLID: string = 'solid';
  static readonly GRAD: string = 'grad';
  static readonly BLIP: string = 'blip';
  static readonly PATTER: string = 'patt';
  /** 母版形状（非占位符）随组合继承的填充 */
  static readonly GROUP: string = 'group';
  /** <p:bgRef>/<a:gradFill> 这类按样式表索引引用的填充 */
  static readonly REF: string = 'ref';
}

/** 渐变停止点。pos 取 0~100000。 */
export interface PpGradStop {
  pos: number;
  hex: string;
  alpha: number;
}

/**
 * 填充。solidFill / gradFill / blipFill / pattFill / noFill 归一化成同一个结构，
 * 渲染层只需按 kind 分支。alpha 是 0~100 的不透明度。
 */
export interface PpFill {
  kind: string;
  hex: string;
  alpha: number;
  gradAngle: number;
  gradPath: string;
  stops: PpGradStop[];
  imagePart: string;
  /** 图片拉伸填充（<a:stretch><a:fillRect/>）还是平铺 */
  tileFill: boolean;
  patt: string;
  pattHex: string;
  /** fillRef / bgRef 的样式索引与基准色 */
  refIdx: number;
  refScheme: string;
}

/** 边框（<a:ln>）。wPt<=0 表示未指定。 */
export interface PpLine {
  kind: string;
  hex: string;
  alpha: number;
  wPt: number;
  cap: string;
  dash: string;
  grad: PpFill | null;
}

/** 单个文本 run（<a:r> 或 <a:br> 之外的原子片段）。 */
export interface PpRun {
  text: string;
  /** 换行：由 <a:br> 产生，渲染成 <br> */
  br: boolean;
  szPt: number;
  b: number;
  i: number;
  u: string;
  strike: string;
  baseline: number;
  caps: boolean;
  /** 字间距（pt） */
  spacing: number;
  hex: string;
  alpha: number;
  highlight: string;
  latin: string;
  ea: string;
  cs: string;
  link: string;
  /** 域代码类型：slidenum / datetime / dt …；普通文本为空串 */
  field: string;
}

/** 项目符号形态。 */
export class PpBulletKind {
  static readonly UNSET: string = 'unset';
  static readonly NONE: string = 'none';
  static readonly CHAR: string = 'char';
  static readonly AUTO_NUM: string = 'autoNum';
}

/** 一个段落（<a:p>）。 */
export interface PpPara {
  lvl: number;
  algn: string;
  /** 左缩进与首行缩进（EMU，indent 通常为负 = 悬挂缩进） */
  marL: number;
  indent: number;
  defTabSz: number;
  lnSpcPct: number;
  lnSpcPts: number;
  spcBefPct: number;
  spcBefPts: number;
  spcAftPct: number;
  spcAftPts: number;
  buKind: string;
  buChar: string;
  buFont: string;
  buSzPct: number;
  buHex: string;
  buAutoNum: string;
  runs: PpRun[];
  /** 段落末尾的空 run 属性（<a:endParaRPr>），空段落也要按它排版 */
  endRun: PpRun | null;
}

/** 文本框（<p:txBody> / <a:txBody>）。 */
export interface PpTextBody {
  anchor: string;
  vert: string;
  /** 内边距（EMU）；-1 = 用默认（lIns/rIns 91440，tIns/bIns 45720） */
  lIns: number;
  tIns: number;
  rIns: number;
  bIns: number;
  wrap: string;
  /** <a:normAutofit fontScale="90000"> —— PowerPoint 已折算好的缩放比例 */
  fontScale: number;
  lnSpcReduction: number;
  paras: PpPara[];
}

/** 表格单元格。 */
export interface PpTableCell {
  text: PpTextBody | null;
  fill: PpFill;
  line: PpLine;
  lnL: PpLine;
  lnR: PpLine;
  lnT: PpLine;
  lnB: PpLine;
  anchor: string;
  marL: number;
  marR: number;
  marT: number;
  marB: number;
  /** 横向/纵向合并：主格给出跨度，从格 hMerge/vMerge=true */
  hSpan: number;
  vSpan: number;
  merged: boolean;
}

/** 表格行。 */
export interface PpTableRow {
  hEmu: number;
  cells: PpTableCell[];
}

/** 表格（<a:tbl>）。 */
export interface PpTable {
  colW: number[];
  rows: PpTableRow[];
  firstRow: boolean;
  bandRow: boolean;
}

/** 形状类别。 */
export class PpShapeKind {
  /** autoshape / 文本框 */
  static readonly SHAPE: string = 'sp';
  static readonly PICTURE: string = 'pic';
  static readonly TABLE: string = 'tbl';
  static readonly CONNECTOR: string = 'conn';
  static readonly GROUP: string = 'grp';
  /** 图表 / SmartArt 等外部对象，退化成文字占位 */
  static readonly OBJECT: string = 'obj';
}

/** 一个已解析、已继承、已换算到幻灯片坐标系的形状。 */
export interface PpShape {
  kind: string;
  name: string;
  frame: PpRect;
  rot: number;
  flipH: boolean;
  flipV: boolean;
  prst: string;
  adj: Map<string, number>;
  fill: PpFill;
  line: PpLine;
  text: PpTextBody | null;
  table: PpTable | null;
  imagePart: string;
  /** 图片裁剪（左/上/右/下，千分比） */
  cropL: number;
  cropT: number;
  cropR: number;
  cropB: number;
  phType: string;
  phIdx: number;
  hidden: boolean;
  altText: string;
  link: string;
  shadow: boolean;
  /** 阴影/发光等效果的第一条描述，用于状态栏提示 */
  effectNote: string;
}

/** 一张幻灯片。 */
export interface PpSlide {
  index: number;
  part: string;
  layoutType: string;
  layoutName: string;
  title: string;
  hidden: boolean;
  bg: PpFill;
  shapes: PpShape[];
  notes: string;
  /** 解析期间记录的降级提示，如「含 1 个图表，仅显示标题」 */
  notes2: string[];
}

/** 整个演示文稿。 */
export interface PptxDoc {
  /** 幻灯片尺寸（EMU），来自 <p:sldSz> */
  width: number;
  height: number;
  title: string;
  creator: string;
  slides: PpSlide[];
  /** 出现过的所有图片部件名，供 Job 一次性落盘 */
  imageParts: string[];
  warnings: string[];
  /** 特性统计，渲染到页面顶部说明条 */
  stats: string[];
}

/** 模型层公共工具。 */
export class PpUtil {
  static emuToPx(emu: number): number {
    return emu / EMU_PER_PX;
  }

  /** 保留 2 位小数，避免 HTML 里出现 13 位浮点串。 */
  static round(v: number, digits: number): number {
    const p = Math.pow(10, digits);
    return Math.round(v * p) / p;
  }

  static px(emu: number): string {
    return String(PpUtil.round(emu / EMU_PER_PX, 2));
  }

  static pt(hundredthsPt: number): string {
    return String(PpUtil.round(hundredthsPt / 100 * 4 / 3, 2));
  }

  static int(v: string): number {
    if (v.length === 0) return 0;
    const n = parseInt(v, 10);
    return Number.isNaN(n) ? 0 : n;
  }

  static num(v: string, def: number): number {
    if (v.length === 0) return def;
    const n = parseFloat(v);
    return Number.isNaN(n) ? def : n;
  }

  /** OOXML 布尔：缺省为 true，"0"/"false" 才是假。 */
  static bool(attrs: string, name: string, def: boolean): boolean {
    if (!XmlLite.hasAttr(attrs, name)) return def;
    const v = XmlLite.attr(attrs, name);
    return !(v === '0' || v === 'false');
  }

  /** OOXML 三态布尔：未写=unset(-1)，写 0=false(0)，写 1=true(1)。 */
  static tri(attrs: string, name: string): number {
    if (!XmlLite.hasAttr(attrs, name)) return -1;
    const v = XmlLite.attr(attrs, name);
    return (v === '0' || v === 'false') ? 0 : 1;
  }

  static emptyFill(): PpFill {
    return {
      kind: PpFillKind.UNSET, hex: '', alpha: 100, gradAngle: 0, gradPath: 'rect',
      stops: [], imagePart: '', tileFill: false, patt: '', pattHex: '', refIdx: 0, refScheme: ''
    };
  }

  static noneFill(): PpFill {
    const f = PpUtil.emptyFill();
    f.kind = PpFillKind.NONE;
    return f;
  }

  static emptyLine(): PpLine {
    return { kind: PpFillKind.UNSET, hex: '', alpha: 100, wPt: 0, cap: '', dash: '', grad: null };
  }

  static emptyRun(): PpRun {
    return {
      text: '', br: false, szPt: 0, b: -1, i: -1, u: '', strike: '', baseline: 0,
      caps: false, spacing: 0, hex: '', alpha: 100, highlight: '',
      latin: '', ea: '', cs: '', link: '', field: ''
    };
  }

  static emptyPara(): PpPara {
    return {
      lvl: 0, algn: '', marL: -1, indent: -999999, defTabSz: 0,
      lnSpcPct: 0, lnSpcPts: 0, spcBefPct: 0, spcBefPts: 0, spcAftPct: 0, spcAftPts: 0,
      buKind: PpBulletKind.UNSET, buChar: '', buFont: '', buSzPct: 0, buHex: '', buAutoNum: '',
      runs: [], endRun: null
    };
  }

  static emptyRect(): PpRect {
    return { x: 0, y: 0, w: 0, h: 0 };
  }

  /** 深拷贝填充：继承链上要把副本交给子形状，不能共享同一个对象。 */
  static copyFill(f: PpFill): PpFill {
    return {
      kind: f.kind, hex: f.hex, alpha: f.alpha, gradAngle: f.gradAngle, gradPath: f.gradPath,
      stops: f.stops, imagePart: f.imagePart, tileFill: f.tileFill, patt: f.patt,
      pattHex: f.pattHex, refIdx: f.refIdx, refScheme: f.refScheme
    };
  }

  static copyLine(l: PpLine): PpLine {
    return { kind: l.kind, hex: l.hex, alpha: l.alpha, wPt: l.wPt, cap: l.cap, dash: l.dash, grad: l.grad };
  }
}
