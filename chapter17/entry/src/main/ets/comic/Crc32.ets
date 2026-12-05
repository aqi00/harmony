/** CRC32（IEEE 802.3，ZIP/RAR/7z 校验用） */
export class Crc32 {
  private static table: Uint32Array | null = null;

  private static getTable(): Uint32Array {
    if (Crc32.table != null) {
      return Crc32.table;
    }
    const t = new Uint32Array(256);
    for (let i = 0; i < 256; i++) {
      let c = i;
      for (let k = 0; k < 8; k++) {
        c = ((c & 1) !== 0) ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
      }
      t[i] = c >>> 0;
    }
    Crc32.table = t;
    return t;
  }

  static compute(data: Uint8Array, start: number, length: number): number {
    const t = Crc32.getTable();
    let crc = 0xFFFFFFFF;
    const end = start + length;
    for (let i = start; i < end; i++) {
      crc = t[(crc ^ data[i]) & 0xFF] ^ (crc >>> 8);
    }
    return (crc ^ 0xFFFFFFFF) >>> 0;
  }

  static computeAll(data: Uint8Array): number {
    return Crc32.compute(data, 0, data.length);
  }
}
