import { XmlLite } from './XmlLite';

/**
 * OPC（Open Packaging Conventions，ECMA-376 Part 2）部件包读取抽象。
 *
 * 解析层只依赖这个接口：ZIP 解压是平台相关能力，被隔离在 ZipPackage 里，
 * 这样 pptx 解析逻辑可以脱离鸿蒙运行时单独验证。
 */
export interface IOpcPackage {
  has(part: string): boolean;
  getText(part: string): Promise<string>;
  getBinary(part: string): Promise<Uint8Array | null>;
}

/** 一条 OPC 关系。 */
export interface OpcRelationship {
  id: string;
  /** 完整 Type URI，如 .../relationships/worksheet */
  type: string;
  /** TargetMode="External" 时为 true（超链接指向的 URL） */
  external: boolean;
  /** Target 原文（外部关系就是 URL） */
  target: string;
  /** 解析后的包内部件名；外部关系为空串 */
  part: string;
}

/** OPC 关系（*_rels/*.rels）解析与部件路径换算。 */
export class OpcRel {
  /** Relationship Type 的末尾片段 */
  static readonly OFFICE_DOCUMENT: string = 'officeDocument';
  static readonly SLIDE: string = 'slide';
  static readonly SLIDE_LAYOUT: string = 'slideLayout';
  static readonly SLIDE_MASTER: string = 'slideMaster';
  static readonly NOTES_SLIDE: string = 'notesSlide';
  static readonly NOTES_MASTER: string = 'notesMaster';
  static readonly THEME: string = 'theme';
  static readonly IMAGE: string = 'image';
  static readonly CHART: string = 'chart';
  static readonly TABLE_STYLES: string = 'tableStyles';
  static readonly MEDIA: string = 'media';
  static readonly HYPERLINK: string = 'hyperlink';

  /** 关系文件路径：xl/workbook.xml → xl/_rels/workbook.xml.rels */
  static relsPathFor(part: string): string {
    const idx = part.lastIndexOf('/');
    const dir = idx < 0 ? '' : part.substring(0, idx);
    const file = idx < 0 ? part : part.substring(idx + 1);
    return (dir.length > 0 ? dir + '/' : '') + '_rels/' + file + '.rels';
  }

  /**
   * 把 Target 解析成包内绝对部件名。
   * Target 可能是 "/xl/worksheets/sheet1.xml"、"worksheets/sheet1.xml" 或 "../printers.bin"。
   */
  static resolvePart(baseDir: string, target: string): string {
    let t = target.replace(/\\/g, '/');
    const hash = t.indexOf('#');
    if (hash >= 0) t = t.substring(0, hash);
    if (t.startsWith('/')) return OpcRel.normalize(t.substring(1));
    return OpcRel.normalize(baseDir.length > 0 ? baseDir + '/' + t : t);
  }

  static normalize(path: string): string {
    const segs = path.split('/');
    const stack: string[] = [];
    for (let i = 0; i < segs.length; i++) {
      const s = segs[i];
      if (s === '.' || s.length === 0) continue;
      if (s === '..') {
        if (stack.length > 0) stack.pop();
        continue;
      }
      stack.push(s);
    }
    return stack.join('/');
  }

  /** 部件所属目录：xl/workbook.xml → xl */
  static dirOf(part: string): string {
    const idx = part.lastIndexOf('/');
    return idx < 0 ? '' : part.substring(0, idx);
  }

  /** 读取一个 .rels 部件里的全部关系。 */
  static async readAll(pkg: IOpcPackage, relsPart: string): Promise<OpcRelationship[]> {
    const out: OpcRelationship[] = [];
    if (!pkg.has(relsPart)) return out;
    const xml = await pkg.getText(relsPart);
    if (xml.length === 0) return out;

    // rels 文件自身在 "xl/_rels"，Target 的相对基准是它的上一级 "xl"
    const relsDir = OpcRel.dirOf(relsPart);
    const ownerDir = OpcRel.dirOf(relsDir);
    const list = XmlLite.findAll(xml, 'Relationship');
    for (let i = 0; i < list.length; i++) {
      const attrs = list[i].attrs;
      const id = XmlLite.attr(attrs, 'Id');
      const target = XmlLite.attr(attrs, 'Target');
      if (id.length === 0 || target.length === 0) continue;
      const external = XmlLite.attr(attrs, 'TargetMode') === 'External';
      const rel: OpcRelationship = {
        id: id,
        type: XmlLite.attr(attrs, 'Type'),
        external: external,
        target: target,
        part: external ? '' : OpcRel.resolvePart(ownerDir, target)
      };
      out.push(rel);
    }
    return out;
  }

  /** 按 Type 末段取第一个内部关系的部件名；找不到时退回约定路径。 */
  static partOfType(rels: OpcRelationship[], kind: string, pkg: IOpcPackage, fallback: string): string {
    for (let i = 0; i < rels.length; i++) {
      if (rels[i].external || rels[i].part.length === 0) continue;
      if (!OpcRel.typeEndsWith(rels[i].type, kind)) continue;
      if (pkg.has(rels[i].part)) return rels[i].part;
    }
    return pkg.has(fallback) ? fallback : '';
  }

  /** Id → 部件名（只含内部关系），供 <sheet r:id>、<drawing r:id> 查表。 */
  static mapById(rels: OpcRelationship[]): Map<string, string> {
    const map = new Map<string, string>();
    for (let i = 0; i < rels.length; i++) {
      if (rels[i].external || rels[i].part.length === 0) continue;
      map.set(rels[i].id, rels[i].part);
    }
    return map;
  }

  /**
   * Id → 整条关系（含外部关系）。
   * pptx 的超链接、媒体文件都是 TargetMode="External"，只查内部关系会丢掉它们。
   */
  static mapAll(rels: OpcRelationship[]): Map<string, OpcRelationship> {
    const map = new Map<string, OpcRelationship>();
    for (let i = 0; i < rels.length; i++) map.set(rels[i].id, rels[i]);
    return map;
  }

  /** 按 Type 末段收集全部内部关系部件名，顺序保持 rels 文件里的原始顺序。 */
  static partsOfType(rels: OpcRelationship[], kind: string): string[] {
    const out: string[] = [];
    for (let i = 0; i < rels.length; i++) {
      if (rels[i].external || rels[i].part.length === 0) continue;
      if (!OpcRel.typeEndsWith(rels[i].type, kind)) continue;
      out.push(rels[i].part);
    }
    return out;
  }

  static typeEndsWith(type: string, kind: string): boolean {
    if (type === kind) return true;
    const idx = type.lastIndexOf('/');
    return idx >= 0 ? type.substring(idx + 1) === kind : false;
  }
}
