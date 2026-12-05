/**
 * CEB（方正 Apabi / Founder CEB）解析与转 PDF。
 *
 * 公开资料与逆向结论一致：CEB 并不是独立版式格式，而是「两层弱加密包裹的标准 PDF」：
 *
 *   0x00  "Founder CEB"          魔数（只比对前 11 字节，第 12 字节可能是空格）
 *   0x0C  NUL 结尾的版本串        "" / "2.50w" / "2.99D" ...
 *   0x14  u16 段数
 *   0x1F  段表，每项 17 字节：off u32 | len u32 | type u8 | 8 字节保留
 *
 * 段类型字节不可靠，按「长度形状」识别：正文 = 最长段、RC4 密钥 = 16 字节、
 * 对称密钥 = 24（裸）或 64（RSA 包裹）字节、算法 ID = 4 字节。
 *
 * 解密流水线：
 *   1) Founder-RC4 解密整个 PDF 主体（每 64 KiB 重置状态）；
 *   2) 算法 ID 高位 = 1 时用 RSA-512 解包 3DES 密钥；
 *   3) 算法 ID 低位：0 不加密 / 1 = 3DES-OFB / 2 = 3DES-CFB64，逐 stream 解密；
 *   4) 等长空格抹掉 trailer 里的 /Encrypt，保持 xref 偏移有效。
 *
 * 输出的就是原始 PDF 字节，可直接交给系统 PDF Kit 渲染。
 */
import { Bytes } from './Bytes';
import { FounderRc4 } from './FounderRc4';
import { RsaUnwrap } from './RsaUnwrap';
import { Des3 } from './Des3';

class CebSection {
  off: number;
  len: number;
  type: number;

  constructor(off: number, len: number, type: number) {
    this.off = off;
    this.len = len;
    this.type = type;
  }
}

/** 解析/转换结果。 */
export class CebConvertResult {
  success: boolean = false;
  error: string = '';
  pdf: Uint8Array = new Uint8Array(0);
  /** 容器版本串，例如 "2.99D"、空串。 */
  version: string = '';
  /** 段表条目数。 */
  sectionCount: number = 0;
  /** 正文大小（字节）。 */
  bodySize: number = 0;
  /** stream 加密模式描述。 */
  cipherName: string = '';
  /** 生成 PDF 的字节数。 */
  pdfSize: number = 0;
}

export class CebParser {

  private static readonly MAGIC: string = 'Founder CEB';
  private static readonly CIPHER_NONE: number = 0;
  private static readonly CIPHER_3DES_OFB: number = 1;
  private static readonly CIPHER_3DES_CFB: number = 2;

  /** CEB 字节流 -> PDF 字节流。 */
  static convert(data: Uint8Array): CebConvertResult {
    const res: CebConvertResult = new CebConvertResult();
    try {
      if (data.length < 64) {
        throw new Error('文件过小，不是 CEB');
      }
      if (Bytes.ascii(data, 0, 11) !== CebParser.MAGIC) {
        throw new Error('文件头不是 "Founder CEB"');
      }
      res.version = Bytes.cstring(data, 12, 32);

      const count: number = Bytes.u16le(data, 0x14);
      if (count <= 0 || count >= 64) {
        throw new Error('段数异常: ' + count);
      }
      const secs: CebSection[] = [];
      for (let i = 0; i < count; i++) {
        const p: number = 0x1F + i * 17;
        if (p + 17 > data.length) {
          break;
        }
        const off: number = Bytes.u32le(data, p);
        const len: number = Bytes.u32le(data, p + 4);
        const type: number = data[p + 8];
        if (len > 0 && off + len <= data.length) {
          secs.push(new CebSection(off, len, type));
        }
      }
      if (secs.length === 0) {
        throw new Error('没有可用的段表条目');
      }
      res.sectionCount = secs.length;

      // 正文 = 最长段（type 可能是 2 或 3，不可信）
      let body: CebSection = secs[0];
      for (let i = 1; i < secs.length; i++) {
        if (secs[i].len > body.len) {
          body = secs[i];
        }
      }
      res.bodySize = body.len;

      const rc4Sec: CebSection | null = CebParser.findByLen(secs, 16);
      const symSec: CebSection | null = CebParser.findSymKey(secs);
      const algoSec: CebSection | null = CebParser.findByLen(secs, 4);
      if (rc4Sec === null || symSec === null || algoSec === null) {
        throw new Error('缺少密钥段或算法段（可能是授权绑定的 CEB）');
      }

      // 1) Founder-RC4
      const pdf: Uint8Array = data.slice(body.off, body.off + body.len);
      const rc4Key: Uint8Array = data.slice(rc4Sec.off, rc4Sec.off + 16);
      FounderRc4.decryptBody(pdf, rc4Key);
      if (Bytes.ascii(pdf, 0, 5) !== '%PDF-') {
        throw new Error('RC4 层解密失败');
      }

      // 2) + 3) 3DES
      const algo: number = Bytes.u32le(data, algoSec.off);
      const cipher: number = algo & 0x7FFFFFFF;
      if (cipher === CebParser.CIPHER_NONE) {
        res.cipherName = '无 stream 加密';
      } else {
        let key: Uint8Array = data.slice(symSec.off, symSec.off + symSec.len);
        if ((algo & 0x80000000) !== 0) {
          key = RsaUnwrap.unwrap(key);
          if (key.length !== 24) {
            throw new Error('RSA 解包 3DES 密钥失败');
          }
        }
        if (key.length !== 24) {
          throw new Error('3DES 密钥长度异常: ' + key.length);
        }
        if (cipher === CebParser.CIPHER_3DES_OFB) {
          res.cipherName = '3DES-OFB';
        } else if (cipher === CebParser.CIPHER_3DES_CFB) {
          res.cipherName = '3DES-CFB64';
        } else {
          throw new Error('不支持的加密算法 ID: 0x' + algo.toString(16));
        }
        const des3: Des3 = new Des3(key);
        CebParser.decryptStreams(pdf, des3, cipher);
      }

      // 4) 抹掉 /Encrypt（等长替换，xref 偏移不变）
      CebParser.stripEncrypt(pdf);

      res.pdf = pdf;
      res.pdfSize = pdf.length;
      res.success = true;
    } catch (e) {
      res.success = false;
      res.error = String(e);
      console.info('CebParser.convert failed: ' + res.error);
    }
    return res;
  }

  private static findByLen(secs: CebSection[], len: number): CebSection | null {
    for (let i = 0; i < secs.length; i++) {
      if (secs[i].len === len) {
        return secs[i];
      }
    }
    return null;
  }

  private static findSymKey(secs: CebSection[]): CebSection | null {
    for (let i = 0; i < secs.length; i++) {
      const l: number = secs[i].len;
      if (l === 24 || l === 64) {
        return secs[i];
      }
    }
    return null;
  }

  /** 与参考实现一致的关键字扫描：定位所有 stream...endstream 的数据区并原地解密。 */
  private static decryptStreams(pdf: Uint8Array, des3: Des3, cipher: number): void {
    const kwStream: Uint8Array = new Uint8Array([0x73, 0x74, 0x72, 0x65, 0x61, 0x6D]);      // "stream"
    const kwEnd: Uint8Array = new Uint8Array(
      [0x65, 0x6E, 0x64, 0x73, 0x74, 0x72, 0x65, 0x61, 0x6D]);                            // "endstream"
    let pos: number = 0;
    while (true) {
      const i: number = Bytes.indexOfBytes(pdf, kwStream, pos);
      if (i < 0) {
        break;
      }
      if (i > 0 && pdf[i - 1] === 0x64) {   // 属于 "endstream"
        pos = i + 6;
        continue;
      }
      const end: number = Bytes.indexOfBytes(pdf, kwEnd, i);
      if (end < 0) {
        break;
      }
      let s: number = i + 6;
      while (s < pdf.length && (pdf[s] === 0x0D || pdf[s] === 0x0A)) {
        s++;
      }
      const len: number = end - s;
      if (len > 0) {
        if (cipher === CebParser.CIPHER_3DES_OFB) {
          des3.ofbDecrypt(pdf, s, len);
        } else {
          des3.cfb64Decrypt(pdf, s, len);
        }
      }
      pos = end + 9;
    }
  }

  private static stripEncrypt(pdf: Uint8Array): void {
    const kw: Uint8Array = new Uint8Array(
      [0x2F, 0x45, 0x6E, 0x63, 0x72, 0x79, 0x70, 0x74]);  // "/Encrypt"
    const r: Uint8Array = new Uint8Array([0x52]);        // "R"
    const i: number = Bytes.lastIndexOfBytes(pdf, kw);
    if (i <= 0) {
      return;
    }
    const j: number = Bytes.indexOfBytes(pdf, r, i);
    if (j <= i) {
      return;
    }
    for (let k = i; k <= j; k++) {
      pdf[k] = 0x20;
    }
  }
}
