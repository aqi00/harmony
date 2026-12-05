/** 归档内的一个条目（ZIP/TAR/7z/RAR 共用的最小描述） */
export class ArchiveEntry {
  name: string = '';
  /** 解压后大小 */
  size: number = 0;
  /** 压缩数据大小 */
  packedSize: number = 0;
  /** 压缩方法：各容器自己的取值 */
  method: number = 0;
  /** 数据在文件中的绝对偏移（ZIP/RAR/TAR 用） */
  offset: number = 0;
  /** 7z：所属 folder 序号与 folder 内偏移 */
  folderIndex: number = -1;
  offsetInFolder: number = 0;
  crc: number = 0;

  constructor(name: string, size: number, packedSize: number, method: number, offset: number) {
    this.name = name;
    this.size = size;
    this.packedSize = packedSize;
    this.method = method;
    this.offset = offset;
  }
}

/** 归档抽象，便于页面按需取图 */
export interface ArchiveReader {
  getEntries(): ArchiveEntry[];
  read(entry: ArchiveEntry): Uint8Array;
}

export class ArchiveUtil {
  static readonly IMAGE_EXTS: string[] = ['.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp', '.tif', '.tiff'];

  static isImage(name: string): boolean {
    const lower = name.toLowerCase();
    for (let i = 0; i < ArchiveUtil.IMAGE_EXTS.length; i++) {
      if (lower.endsWith(ArchiveUtil.IMAGE_EXTS[i])) {
        return true;
      }
    }
    return false;
  }

  static baseName(path: string): string {
    const idx = path.lastIndexOf('/');
    return idx >= 0 ? path.substring(idx + 1) : path;
  }

  /** 自然排序（数字段按数值比较），保证 2.tif < 10.tif */
  static naturalCompare(a: string, b: string): number {
    const sa = a.toLowerCase();
    const sb = b.toLowerCase();
    let i = 0;
    let j = 0;
    while (i < sa.length && j < sb.length) {
      const ca = sa.charAt(i);
      const cb = sb.charAt(j);
      const da = ca >= '0' && ca <= '9';
      const db = cb >= '0' && cb <= '9';
      if (da && db) {
        let ea = i;
        while (ea < sa.length && sa.charAt(ea) >= '0' && sa.charAt(ea) <= '9') {
          ea++;
        }
        let eb = j;
        while (eb < sb.length && sb.charAt(eb) >= '0' && sb.charAt(eb) <= '9') {
          eb++;
        }
        const na = Number(sa.substring(i, ea));
        const nb = Number(sb.substring(j, eb));
        if (na !== nb) {
          return na < nb ? -1 : 1;
        }
        i = ea;
        j = eb;
        continue;
      }
      if (ca !== cb) {
        return ca < cb ? -1 : 1;
      }
      i++;
      j++;
    }
    if (sa.length - i === sb.length - j) {
      return 0;
    }
    return sa.length - i < sb.length - j ? -1 : 1;
  }

  /** 过滤图片条目并自然排序 */
  static imageEntries(entries: ArchiveEntry[]): ArchiveEntry[] {
    const out: ArchiveEntry[] = [];
    for (let i = 0; i < entries.length; i++) {
      const e = entries[i];
      if (e.size > 0 && ArchiveUtil.isImage(e.name) && !e.name.endsWith('/')) {
        out.push(e);
      }
    }
    out.sort((x: ArchiveEntry, y: ArchiveEntry) => ArchiveUtil.naturalCompare(x.name, y.name));
    return out;
  }
}
