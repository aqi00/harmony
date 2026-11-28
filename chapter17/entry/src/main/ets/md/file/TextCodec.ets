import { util } from '@kit.ArkTS';

/** 文本编码，对应 Android 端 TextEncoding。 */
export enum TextEncoding {
  UTF8 = 'utf8',
  UTF8_WITH_BOM = 'utf8WithBom',
  UTF16_LITTLE_ENDIAN = 'utf16le',
  UTF16_BIG_ENDIAN = 'utf16be'
}

/**
 * 解码结果。encoding 为空表示有损解码（内容可能已出现替换字符）。
 * 对应 Android: DecodedText(text, encoding?)
 */
export class DecodedText {
  readonly text: string;
  readonly encoding: TextEncoding | undefined;

  constructor(text: string, encoding?: TextEncoding) {
    this.text = text;
    this.encoding = encoding;
  }

  isLossy(): boolean {
    return this.encoding === undefined;
  }
}

/**
 * 编码/解码工具，规则与 Android 端 TextCodec 一致：
 * - 先拒绝 UTF-32 BOM（按有损处理）
 * - 有 BOM 依 BOM 判定；无 BOM 按 UTF-8
 * - UTF-8 文本中出现 NUL 视为有损
 * - 严格解码失败则按 UTF-8 有损解码
 */
export class TextCodec {
  private static readonly BOM_UTF8: number[] = [0xEF, 0xBB, 0xBF];
  private static readonly BOM_UTF16_LE: number[] = [0xFF, 0xFE];
  private static readonly BOM_UTF16_BE: number[] = [0xFE, 0xFF];

  static decode(bytes: Uint8Array): DecodedText {
    // UTF-32 BOM：Android 端直接判为有损，这里同样按 UTF-8 有损解码
    if (TextCodec.startsWith(bytes, [0x00, 0x00, 0xFE, 0xFF]) ||
      TextCodec.startsWith(bytes, [0xFF, 0xFE, 0x00, 0x00])) {
      return new DecodedText(TextCodec.decodeUtf8Lossy(bytes));
    }

    if (TextCodec.startsWith(bytes, TextCodec.BOM_UTF8)) {
      const body = bytes.subarray(TextCodec.BOM_UTF8.length);
      const strict = TextCodec.tryDecode(body, 'utf-8');
      if (strict !== undefined && !TextCodec.hasNul(body)) {
        return new DecodedText(strict, TextEncoding.UTF8_WITH_BOM);
      }
      return new DecodedText(TextCodec.decodeUtf8Lossy(body));
    }

    if (TextCodec.startsWith(bytes, TextCodec.BOM_UTF16_LE)) {
      const body = bytes.subarray(TextCodec.BOM_UTF16_LE.length);
      const strict = TextCodec.tryDecode(body, 'utf-16le');
      if (strict !== undefined) {
        return new DecodedText(strict, TextEncoding.UTF16_LITTLE_ENDIAN);
      }
      return new DecodedText(TextCodec.decodeUtf8Lossy(body));
    }

    if (TextCodec.startsWith(bytes, TextCodec.BOM_UTF16_BE)) {
      const body = bytes.subarray(TextCodec.BOM_UTF16_BE.length);
      const strict = TextCodec.tryDecode(body, 'utf-16be');
      if (strict !== undefined) {
        return new DecodedText(strict, TextEncoding.UTF16_BIG_ENDIAN);
      }
      return new DecodedText(TextCodec.decodeUtf8Lossy(body));
    }

    // 无 BOM：按 UTF-8
    if (TextCodec.hasNul(bytes)) {
      return new DecodedText(TextCodec.decodeUtf8Lossy(bytes));
    }
    const strict = TextCodec.tryDecode(bytes, 'utf-8');
    if (strict !== undefined) {
      return new DecodedText(strict, TextEncoding.UTF8);
    }
    return new DecodedText(TextCodec.decodeUtf8Lossy(bytes));
  }

  /** 按指定编码编码文本，并附加 BOM。 */
  static encode(text: string, encoding: TextEncoding): Uint8Array {
    switch (encoding) {
      case TextEncoding.UTF8: {
        return new util.TextEncoder().encodeInto(text);
      }
      case TextEncoding.UTF8_WITH_BOM: {
        const body = new util.TextEncoder().encodeInto(text);
        return TextCodec.concat(TextCodec.BOM_UTF8, body);
      }
      case TextEncoding.UTF16_LITTLE_ENDIAN: {
        const body = TextCodec.encodeUtf16(text, true);
        return TextCodec.concat(TextCodec.BOM_UTF16_LE, body);
      }
      default: {
        const body = TextCodec.encodeUtf16(text, false);
        return TextCodec.concat(TextCodec.BOM_UTF16_BE, body);
      }
    }
  }

  /**
   * 二进制粗略判定（与 Android isProbablyBinary 等价）：
   * 出现 NUL 即二进制；否则前 2000 字节中不可打印字符占比 > 1/20 判为二进制。
   */
  static isProbablyBinary(bytes: Uint8Array): boolean {
    if (bytes.length === 0) {
      return false;
    }
    const limit = Math.min(bytes.length, 2000);
    let suspicious = 0;
    for (let i = 0; i < limit; i++) {
      const b = bytes[i];
      if (b === 0x00) {
        return true;
      }
      if (b < 0x20 && b !== 0x0A && b !== 0x0D && b !== 0x09) {
        suspicious++;
      }
    }
    return suspicious > limit / 20;
  }

  private static tryDecode(bytes: Uint8Array, encoding: string): string | undefined {
    try {
      const decoder = util.TextDecoder.create(encoding, { fatal: true });
      return decoder.decodeToString(bytes);
    } catch (err) {
      return undefined;
    }
  }

  private static decodeUtf8Lossy(bytes: Uint8Array): string {
    const decoder = util.TextDecoder.create('utf-8');
    return decoder.decodeToString(bytes);
  }

  private static hasNul(bytes: Uint8Array): boolean {
    for (let i = 0; i < bytes.length; i++) {
      if (bytes[i] === 0x00) {
        return true;
      }
    }
    return false;
  }

  private static startsWith(bytes: Uint8Array, prefix: number[]): boolean {
    if (bytes.length < prefix.length) {
      return false;
    }
    for (let i = 0; i < prefix.length; i++) {
      if (bytes[i] !== prefix[i]) {
        return false;
      }
    }
    return true;
  }

  private static encodeUtf16(text: string, littleEndian: boolean): Uint8Array {
    const out = new Uint8Array(text.length * 2);
    for (let i = 0; i < text.length; i++) {
      const code = text.charCodeAt(i);
      if (littleEndian) {
        out[i * 2] = code & 0xFF;
        out[i * 2 + 1] = (code >> 8) & 0xFF;
      } else {
        out[i * 2] = (code >> 8) & 0xFF;
        out[i * 2 + 1] = code & 0xFF;
      }
    }
    return out;
  }

  private static concat(prefix: number[], body: Uint8Array): Uint8Array {
    const out = new Uint8Array(prefix.length + body.length);
    for (let i = 0; i < prefix.length; i++) {
      out[i] = prefix[i];
    }
    for (let i = 0; i < body.length; i++) {
      out[prefix.length + i] = body[i];
    }
    return out;
  }
}
