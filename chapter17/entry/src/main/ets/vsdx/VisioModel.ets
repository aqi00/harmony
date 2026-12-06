/**
 * VSDX（Visio 2013+ OPC 包）数据模型与加载器。
 * 参考 LibreOffice Draw / libvisio 的 VSDX 解析实现，
 * 以及 Microsoft 公开的 VSDX 文件格式规范。
 */
import { FileUtil } from './FileUtil';
import { XmlNode, XmlParser } from './Xml';

/** 单元格：V 为持久化的值，F 为公式。 */
export class Cell {
  v: string;
  f: string;

  constructor(v: string, f: string) {
    this.v = v;
    this.f = f;
  }
}

/** 几何行（MoveTo / LineTo / ArcTo / EllipticalArcTo / Ellipse ...）。 */
export class RowDef {
  type: string = '';
  ix: string = '';
  deleted: boolean = false;
  name: string = '';
  cells: Map<string, Cell> = new Map<string, Cell>();
}

/** 几何段（一个 Shape 可以有多个 Geometry 段）。 */
export class GeomSection {
  ix: string = '';
  rows: RowDef[] = [];
  noFill: boolean = false;
  noLine: boolean = false;
  noShow: boolean = false;
  /** 是否在 XML 中显式给出对应属性（页面几何段常省略，需回母版继承）。 */
  hasNoFill: boolean = false;
  hasNoLine: boolean = false;
  hasNoShow: boolean = false;
}

/** 外部图片数据（ForeignData）。 */
export class ForeignData {
  rel: string = '';
  width: number = 0;
  height: number = 0;
  offsetX: number = 0;
  offsetY: number = 0;
}

/** Shape 定义（页面上或母版中的图形）。 */
export class ShapeData {
  id: string = '';
  type: string = '';
  name: string = '';
  master: string = '';
  masterShape: string = '';
  lineStyle: string = '';
  fillStyle: string = '';
  textStyle: string = '';
  cells: Map<string, Cell> = new Map<string, Cell>();
  geom: Map<string, GeomSection> = new Map<string, GeomSection>();
  /** Section N -> Row IX -> Cell */
  sections: Map<string, Map<string, Map<string, Cell>>> = new Map<string, Map<string, Map<string, Cell>>>();
  /** Section N -> Row N 属性 -> Cell（User.DefaultWidth / Controls.Row_1 等） */
  rowNames: Map<string, Map<string, Map<string, Cell>>> = new Map<string, Map<string, Map<string, Cell>>>();
  text: string | null = null;
  children: ShapeData[] = [];
  foreign: ForeignData | null = null;
}

export class StyleDef {
  id: string = '';
  name: string = '';
  line: string = '';
  fill: string = '';
  text: string = '';
  cells: Map<string, Cell> = new Map<string, Cell>();
  /** 样式里的 Character 段（Row IX=0）：图形未写 Size 等单元格时从这里继承。 */
  charCells: Map<string, Cell> = new Map<string, Cell>();
}

export class MasterDef {
  id: string = '';
  name: string = '';
  firstId: string = '';
  byId: Map<string, ShapeData> = new Map<string, ShapeData>();
  pageSheet: Map<string, Cell> = new Map<string, Cell>();
}

export class PageDef {
  id: string = '';
  name: string = '';
  width: number = 8.5;
  height: number = 11.0;
  xmlPath: string = '';
  shapes: ShapeData[] = [];
  /** 关系 id -> 绝对文件路径（图片） */
  mediaRels: Map<string, string> = new Map<string, string>();
  /** 图层 IX -> 是否可见 */
  layerVisible: Map<string, boolean> = new Map<string, boolean>();
}

export class VisioDoc {
  styles: Map<string, StyleDef> = new Map<string, StyleDef>();
  colors: Map<string, string> = new Map<string, string>();
  docCells: Map<string, Cell> = new Map<string, Cell>();
  masters: Map<string, MasterDef> = new Map<string, MasterDef>();
  pages: PageDef[] = [];
  extractDir: string = '';
}

/** Visio 标准 24 色索引调色板。 */
const PALETTE: string[] = [
  '#000000', '#FFFFFF', '#FF0000', '#00FF00', '#0000FF', '#FFFF00', '#FF00FF', '#00FFFF',
  '#800000', '#008000', '#000080', '#808000', '#800080', '#008080', '#C0C0C0', '#808080',
  '#9999FF', '#993366', '#FFFFCC', '#CCFFFF', '#660066', '#FF8080', '#0066CC', '#CCCCFF'
];

export class VisioModel {
  static parseCells(node: XmlNode): Map<string, Cell> {
    const map = new Map<string, Cell>();
    const list = node.childrenNamed('Cell');
    for (let i = 0; i < list.length; i++) {
      const c = list[i];
      map.set(c.get('N'), new Cell(c.get('V'), c.get('F')));
    }
    return map;
  }

  static num(v: string, def: number): number {
    if (v === null || v === undefined || v === '') {
      return def;
    }
    const n = Number(v);
    return isNaN(n) ? def : n;
  }

  /** 解析 Shape 节点（递归解析子 Shape）。 */
  static parseShape(node: XmlNode, byId: Map<string, ShapeData> | null): ShapeData {
    const s = new ShapeData();
    s.id = node.get('ID');
    s.type = node.get('Type');
    s.name = node.get('NameU') !== '' ? node.get('NameU') : node.get('Name');
    s.master = node.get('Master');
    s.masterShape = node.get('MasterShape');
    s.lineStyle = node.get('LineStyle');
    s.fillStyle = node.get('FillStyle');
    s.textStyle = node.get('TextStyle');
    s.cells = VisioModel.parseCells(node);

    const sections = node.childrenNamed('Section');
    for (let i = 0; i < sections.length; i++) {
      const sec = sections[i];
      const secName = sec.get('N');
      if (secName === 'Geometry') {
        const g = new GeomSection();
        g.ix = sec.get('IX') !== '' ? sec.get('IX') : '0';
        const secCells = sec.childrenNamed('Cell');
        for (let j = 0; j < secCells.length; j++) {
          const cn = secCells[j].get('N');
          const cv = secCells[j].get('V');
          if (cn === 'NoFill') {
            g.noFill = cv === '1';
            g.hasNoFill = true;
          } else if (cn === 'NoLine') {
            g.noLine = cv === '1';
            g.hasNoLine = true;
          } else if (cn === 'NoShow') {
            g.noShow = cv === '1';
            g.hasNoShow = true;
          }
        }
        const rows = sec.childrenNamed('Row');
        for (let j = 0; j < rows.length; j++) {
          const rd = new RowDef();
          rd.type = rows[j].get('T');
          rd.ix = rows[j].get('IX');
          rd.name = rows[j].get('N');
          rd.deleted = rows[j].get('Del') === '1';
          rd.cells = VisioModel.parseCells(rows[j]);
          g.rows.push(rd);
        }
        s.geom.set(g.ix, g);
      } else {
        let secMap = s.sections.get(secName);
        if (secMap === undefined) {
          secMap = new Map<string, Map<string, Cell>>();
          s.sections.set(secName, secMap);
        }
        let nameMap = s.rowNames.get(secName);
        if (nameMap === undefined) {
          nameMap = new Map<string, Map<string, Cell>>();
          s.rowNames.set(secName, nameMap);
        }
        const rows = sec.childrenNamed('Row');
        for (let j = 0; j < rows.length; j++) {
          const rowIx = rows[j].get('IX');
          secMap.set(rowIx !== '' ? rowIx : '0', VisioModel.parseCells(rows[j]));
          const rowName = rows[j].get('N');
          if (rowName !== '') {
            nameMap.set(rowName, VisioModel.parseCells(rows[j]));
          }
        }
      }
    }

    const textNode = node.child('Text');
    if (textNode !== null) {
      s.text = textNode.fullText();
    }

    const fd = node.child('ForeignData');
    if (fd !== null) {
      const f = new ForeignData();
      // 图片关系既可能写在 ForeignData 的 r:id 属性上，也可能在子节点 <Rel r:id="..."/>
      f.rel = fd.get('id');
      if (f.rel === '') {
        const relNode = fd.child('Rel');
        if (relNode !== null) {
          f.rel = relNode.get('id');
        }
      }
      f.width = VisioModel.num(fd.get('Width'), 0);
      f.height = VisioModel.num(fd.get('Height'), 0);
      f.offsetX = VisioModel.num(fd.get('OffsetX'), 0);
      f.offsetY = VisioModel.num(fd.get('OffsetY'), 0);
      s.foreign = f;
    }

    const container = node.child('Shapes');
    if (container !== null) {
      const kids = container.childrenNamed('Shape');
      for (let i = 0; i < kids.length; i++) {
        s.children.push(VisioModel.parseShape(kids[i], byId));
      }
    }

    if (byId !== null && s.id !== '') {
      byId.set(s.id, s);
    }
    return s;
  }

  /** 读取 rels 文件，返回 Id -> Target 映射。 */
  static parseRels(path: string): Map<string, string> {
    const map = new Map<string, string>();
    if (!FileUtil.exists(path)) {
      return map;
    }
    const root = XmlParser.parse(FileUtil.readText(path));
    if (root === null) {
      return map;
    }
    const rels = root.childrenNamed('Relationship');
    for (let i = 0; i < rels.length; i++) {
      map.set(rels[i].get('Id'), rels[i].get('Target'));
    }
    return map;
  }

  /** 解析相对路径（处理 ../）。 */
  static resolvePath(baseDir: string, target: string): string {
    let t = target;
    if (t.startsWith('/')) {
      return t;
    }
    const parts: string[] = baseDir.split('/');
    const segs: string[] = t.split('/');
    for (let i = 0; i < segs.length; i++) {
      const seg = segs[i];
      if (seg === '..') {
        if (parts.length > 0) {
          parts.pop();
        }
      } else if (seg !== '.' && seg !== '') {
        parts.push(seg);
      }
    }
    return parts.join('/');
  }

  /**
   * 从解压目录加载整个 VSDX 文档。
   * @param root 解压后的 VSDX 根目录（含 visio/document.xml）
   */
  static load(root: string): VisioDoc {
    const doc = new VisioDoc();
    doc.extractDir = root;
    for (let i = 0; i < PALETTE.length; i++) {
      doc.colors.set(i.toString(), PALETTE[i]);
    }
    const visioDir = root + '/visio';
    const docXmlPath = visioDir + '/document.xml';
    if (!FileUtil.exists(docXmlPath)) {
      throw new Error('不是有效的 VSDX 文件（缺少 visio/document.xml）。VSD 二进制格式暂不支持。');
    }

    // ---------- document.xml：样式表 / 颜色 / 文档设置 ----------
    const docRoot = XmlParser.parse(FileUtil.readText(docXmlPath));
    if (docRoot !== null) {
      const sheetsNode = docRoot.child('StyleSheets');
      const sheets = sheetsNode !== null ? sheetsNode.childrenNamed('StyleSheet') : [];
      for (let i = 0; i < sheets.length; i++) {
        const st = sheets[i];
        const def = new StyleDef();
        def.id = st.get('ID');
        def.name = st.get('NameU');
        def.line = st.get('LineStyle');
        def.fill = st.get('FillStyle');
        def.text = st.get('TextStyle');
        def.cells = VisioModel.parseCells(st);
        const stSecs = st.childrenNamed('Section');
        for (let k = 0; k < stSecs.length; k++) {
          if (stSecs[k].get('N') === 'Character') {
            const chRow = stSecs[k].child('Row');
            if (chRow !== null) {
              def.charCells = VisioModel.parseCells(chRow);
            }
          }
        }
        doc.styles.set(def.id, def);
      }
      // ColorEntry：IX 从 24 开始的用户颜色
      const colors = VisioModel.collectByTag(docRoot, 'ColorEntry');
      for (let i = 0; i < colors.length; i++) {
        const ix = colors[i].get('IX');
        const rgb = colors[i].get('RGB');
        if (ix !== '' && rgb !== '') {
          doc.colors.set(ix, rgb);
        }
      }
      const settings = docRoot.child('DocumentSettings');
      if (settings !== null) {
        doc.docCells = VisioModel.parseCells(settings);
      }
    }

    // ---------- 母版 ----------
    const mastersPath = visioDir + '/masters/masters.xml';
    if (FileUtil.exists(mastersPath)) {
      const mastersRoot = XmlParser.parse(FileUtil.readText(mastersPath));
      const rels = VisioModel.parseRels(visioDir + '/masters/_rels/masters.xml.rels');
      if (mastersRoot !== null) {
        const masterNodes = mastersRoot.childrenNamed('Master');
        for (let i = 0; i < masterNodes.length; i++) {
          const mn = masterNodes[i];
          const def = new MasterDef();
          def.id = mn.get('ID');
          def.name = mn.get('NameU');
          const ps = mn.child('PageSheet');
          if (ps !== null) {
            def.pageSheet = VisioModel.parseCells(ps);
          }
          let rid = '';
          const relNode = mn.child('Rel');
          if (relNode !== null) {
            rid = relNode.get('id');
          }
          const target = rels.get(rid);
          if (target !== undefined) {
            const part = VisioModel.resolvePath(visioDir + '/masters', target);
            if (FileUtil.exists(part)) {
              const mroot = XmlParser.parse(FileUtil.readText(part));
              if (mroot !== null) {
                const shapesNode = mroot.child('Shapes');
                if (shapesNode !== null) {
                  const shapeNodes = shapesNode.childrenNamed('Shape');
                  for (let j = 0; j < shapeNodes.length; j++) {
                    const sh = VisioModel.parseShape(shapeNodes[j], def.byId);
                    if (j === 0) {
                      def.firstId = sh.id;
                    }
                  }
                }
              }
            }
          }
          doc.masters.set(def.id, def);
        }
      }
    }

    // ---------- 页面 ----------
    const pagesPath = visioDir + '/pages/pages.xml';
    const pagesRoot = XmlParser.parse(FileUtil.readText(pagesPath));
    const pageRels = VisioModel.parseRels(visioDir + '/pages/_rels/pages.xml.rels');
    if (pagesRoot !== null) {
      const pageNodes = pagesRoot.childrenNamed('Page');
      for (let i = 0; i < pageNodes.length; i++) {
        const pn = pageNodes[i];
        const page = new PageDef();
        page.id = pn.get('ID');
        page.name = pn.get('Name') !== '' ? pn.get('Name') : pn.get('NameU');
        if (page.name === '') {
          page.name = 'Page ' + page.id;
        }
        let rid = '';
        const relNode = pn.child('Rel');
        if (relNode !== null) {
          rid = relNode.get('id');
        }
        const target = pageRels.get(rid);
        if (target === undefined) {
          continue;
        }
        page.xmlPath = VisioModel.resolvePath(visioDir + '/pages', target);

        const ps = pn.child('PageSheet');
        if (ps !== null) {
          const psCells = VisioModel.parseCells(ps);
          const wc = psCells.get('PageWidth');
          const hc = psCells.get('PageHeight');
          if (wc !== undefined) {
            page.width = VisioModel.num(wc.v, 8.5);
          }
          if (hc !== undefined) {
            page.height = VisioModel.num(hc.v, 11.0);
          }
          // 图层可见性
          const layerRows = ps.childrenNamed('Section');
          for (let s = 0; s < layerRows.length; s++) {
            if (layerRows[s].get('N') !== 'Layer') {
              continue;
            }
            const rows = layerRows[s].childrenNamed('Row');
            for (let r = 0; r < rows.length; r++) {
              const cells = VisioModel.parseCells(rows[r]);
              const vis = cells.get('Visible');
              page.layerVisible.set(rows[r].get('IX'),
                vis === undefined ? true : vis.v !== '0');
            }
          }
        }

        // 页面图片关系
        const pageFile = FileUtil.baseName(page.xmlPath);
        const pageRelPath = visioDir + '/pages/_rels/' + pageFile + '.rels';
        const mediaRels = VisioModel.parseRels(pageRelPath);
        mediaRels.forEach((targetPath: string, relId: string) => {
          page.mediaRels.set(relId, VisioModel.resolvePath(visioDir + '/pages', targetPath));
        });

        if (FileUtil.exists(page.xmlPath)) {
          const proot = XmlParser.parse(FileUtil.readText(page.xmlPath));
          if (proot !== null) {
            const shapesNode = proot.child('Shapes');
            if (shapesNode !== null) {
              const shapeNodes = shapesNode.childrenNamed('Shape');
              for (let j = 0; j < shapeNodes.length; j++) {
                page.shapes.push(VisioModel.parseShape(shapeNodes[j], null));
              }
            }
          }
        }
        doc.pages.push(page);
      }
    }
    if (doc.pages.length === 0) {
      throw new Error('VSDX 文件中没有可显示的页面。');
    }
    return doc;
  }

  /** 收集所有指定标签名的子孙节点（不含命名空间前缀）。 */
  static collectByTag(root: XmlNode, tag: string): XmlNode[] {
    const out: XmlNode[] = [];
    const stack: XmlNode[] = [root];
    while (stack.length > 0) {
      const node = stack.pop();
      if (node === undefined) {
        break;
      }
      if (node.name === tag) {
        out.push(node);
      }
      for (let i = node.children.length - 1; i >= 0; i--) {
        stack.push(node.children[i]);
      }
    }
    return out;
  }
}
