import { ZipUtils } from './ZipUtils';
import { IOpcPackage } from './OpcPackage';

/** IOpcPackage 的 ZIP 实现：pptx/docx/xlsx 文件本体就是一个 ZIP 容器。 */
export class ZipPackage implements IOpcPackage {
  private zip: ZipUtils;
  private textCache: Map<string, string> = new Map<string, string>();

  constructor(zip: ZipUtils) {
    this.zip = zip;
  }

  static async open(xlsxPath: string): Promise<ZipPackage> {
    const zip = await ZipUtils.open(xlsxPath);
    return new ZipPackage(zip);
  }

  has(part: string): boolean {
    return this.zip.has(part);
  }

  async getText(part: string): Promise<string> {
    const cached = this.textCache.get(part);
    if (cached !== undefined) return cached;
    const text = await this.zip.getText(part);
    this.textCache.set(part, text);
    return text;
  }

  async getBinary(part: string): Promise<Uint8Array | null> {
    return await this.zip.getBytes(part);
  }
}
