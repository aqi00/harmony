import { ArchiveEntry, ArchiveReader } from './Archive';
import { ByteReader } from './ByteReader';
import { LzmaDecoder } from './Lzma';

const SIG: number[] = [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C];

class Coder {
  id: number[] = [];
  numIn: number = 1;
  numOut: number = 1;
  props: Uint8Array = new Uint8Array(0);
}

class BindPair {
  inIndex: number = 0;
  outIndex: number = 0;
}

class Folder {
  coders: Coder[] = [];
  bindPairs: BindPair[] = [];
  packStreams: number[] = [];
  /** 每个输出流的大小 */
  unpackSizes: number[] = [];
  numUnpackStreams: number = 1;
  /** 每个子流大小 */
  substreamSizes: number[] = [];

  totalIn(): number {
    let n = 0;
    for (let i = 0; i < this.coders.length; i++) {
      n += this.coders[i].numIn;
    }
    return n;
  }

  totalOut(): number {
    let n = 0;
    for (let i = 0; i < this.coders.length; i++) {
      n += this.coders[i].numOut;
    }
    return n;
  }

  /** 未被 bind 的输出流即最终输出 */
  finalOutIndex(): number {
    for (let out = 0; out < this.totalOut(); out++) {
      let bound = false;
      for (let i = 0; i < this.bindPairs.length; i++) {
        if (this.bindPairs[i].outIndex === out) {
          bound = true;
          break;
        }
      }
      if (!bound) {
        return out;
      }
    }
    return this.totalOut() - 1;
  }

  finalOutSize(): number {
    return this.unpackSizes[this.finalOutIndex()];
  }
}

class StreamsInfo {
  packPos: number = 0;
  packSizes: number[] = [];
  folders: Folder[] = [];
}

/**
 * 7z(CB7) 读取器：解析签名头/编码头/文件信息，固实块整体解码后按子流切分。
 * 支持 Copy / LZMA / LZMA2 / Delta 编码器（漫画包通常只用 LZMA2）。
 */
export class SevenZipReader implements ArchiveReader {
  private data: Uint8Array;
  private entries: ArchiveEntry[] = [];
  private main: StreamsInfo = new StreamsInfo();
  private cache: Map<number, Uint8Array> = new Map<number, Uint8Array>();

  constructor(data: Uint8Array) {
    this.data = data;
    this.parse();
  }

  getEntries(): ArchiveEntry[] {
    return this.entries;
  }

  read(entry: ArchiveEntry): Uint8Array {
    const folder = this.main.folders[entry.folderIndex];
    let buf = this.cache.get(entry.folderIndex);
    if (buf === undefined) {
      buf = this.decodeFolder(this.main, entry.folderIndex);
      this.cache.set(entry.folderIndex, buf);
    }
    const start = entry.offsetInFolder;
    const end = Math.min(start + entry.size, buf.length);
    return buf.slice(start, end);
  }

  // ---------------- 解析 ----------------

  private parse(): void {
    const d = this.data;
    if (d.length < 32) {
      throw new Error('7z: file too small');
    }
    for (let i = 0; i < 6; i++) {
      if (d[i] !== SIG[i]) {
        throw new Error('7z: bad signature');
      }
    }
    const nextOffset = this.readU64At(12);
    const nextSize = this.readU64At(20);
    if (nextSize === 0) {
      return;
    }
    const header = d.subarray(32 + nextOffset, 32 + nextOffset + nextSize);
    this.parseHeader(header);
  }

  private readU64At(p: number): number {
    const d = this.data;
    const lo = (d[p] | (d[p + 1] << 8) | (d[p + 2] << 16) | (d[p + 3] << 24)) >>> 0;
    const hi = (d[p + 4] | (d[p + 5] << 8) | (d[p + 6] << 16) | (d[p + 7] << 24)) >>> 0;
    return hi * 4294967296 + lo;
  }

  private parseHeader(header: Uint8Array): void {
    const r = new ByteReader(header, 0);
    const type = r.readByte();
    if (type === 0x17) {
      // 编码头：先解出真正的 header
      const si = new StreamsInfo();
      this.parseStreamsInfo(r, si);
      if (si.folders.length === 0) {
        throw new Error('7z: empty encoded header');
      }
      const decoded = this.decodeFolder(si, 0);
      this.parseHeader(decoded);
      return;
    }
    if (type !== 0x01) {
      throw new Error('7z: unexpected header type ' + type);
    }
    for (;;) {
      const pid = r.readByte();
      if (pid === 0x00) {
        break;
      }
      if (pid === 0x02) {
        this.skipArchiveProperties(r);
      } else if (pid === 0x03) {
        const extra = new StreamsInfo();
        this.parseStreamsInfo(r, extra);
      } else if (pid === 0x04) {
        this.parseStreamsInfo(r, this.main);
      } else if (pid === 0x05) {
        this.parseFilesInfo(r);
      } else {
        throw new Error('7z: unsupported header property ' + pid);
      }
    }
  }

  private skipArchiveProperties(r: ByteReader): void {
    for (;;) {
      const pid = r.readByte();
      if (pid === 0x00) {
        return;
      }
      const size = r.read7zNumber();
      r.skip(size);
    }
  }

  private parseStreamsInfo(r: ByteReader, si: StreamsInfo): void {
    for (;;) {
      const pid = r.readByte();
      if (pid === 0x00) {
        return;
      }
      if (pid === 0x06) {
        // PackInfo
        si.packPos = r.read7zNumber();
        const numPack = r.read7zNumber();
        let id = r.readByte();
        if (id !== 0x09) {
          throw new Error('7z: pack info without sizes');
        }
        for (let i = 0; i < numPack; i++) {
          si.packSizes.push(r.read7zNumber());
        }
        id = r.readByte();
        if (id === 0x0A) {
          this.skipDigests(r, numPack);
          id = r.readByte();
        }
        if (id !== 0x00) {
          throw new Error('7z: bad pack info');
        }
      } else if (pid === 0x07) {
        this.parseUnpackInfo(r, si);
      } else if (pid === 0x08) {
        this.parseSubStreamsInfo(r, si);
      } else {
        throw new Error('7z: unsupported streams property ' + pid);
      }
    }
  }

  private parseUnpackInfo(r: ByteReader, si: StreamsInfo): void {
    const folderStart = r.readByte();
    if (folderStart !== 0x0B) {
      throw new Error('7z: expected folder info');
    }
    const numFolders = r.read7zNumber();
    const external = r.readByte();
    if (external !== 0) {
      throw new Error('7z: external folders unsupported');
    }
    for (let i = 0; i < numFolders; i++) {
      si.folders.push(this.parseFolder(r));
    }
    const sizeStart = r.readByte();
    if (sizeStart !== 0x0C) {
      throw new Error('7z: expected coder unpack sizes');
    }
    for (let i = 0; i < si.folders.length; i++) {
      const f = si.folders[i];
      const outs = f.totalOut();
      for (let j = 0; j < outs; j++) {
        f.unpackSizes.push(r.read7zNumber());
      }
    }
    let id = r.readByte();
    if (id === 0x0A) {
      this.skipDigests(r, si.folders.length);
      id = r.readByte();
    }
    if (id !== 0x00) {
      throw new Error('7z: bad unpack info');
    }
  }

  private parseFolder(r: ByteReader): Folder {
    const f = new Folder();
    const numCoders = r.read7zNumber();
    for (let i = 0; i < numCoders; i++) {
      const c = new Coder();
      const flags = r.readByte();
      const idSize = flags & 0x0F;
      const isComplex = (flags & 0x10) !== 0;
      const hasAttrs = (flags & 0x20) !== 0;
      const idBytes = r.readBytes(idSize);
      for (let k = 0; k < idSize; k++) {
        c.id.push(idBytes[k]);
      }
      if (isComplex) {
        c.numIn = r.read7zNumber();
        c.numOut = r.read7zNumber();
      }
      if (hasAttrs) {
        const propsSize = r.read7zNumber();
        c.props = r.readBytes(propsSize).slice();
      }
      f.coders.push(c);
    }
    const totalOut = f.totalOut();
    const numBindPairs = totalOut - 1;
    for (let i = 0; i < numBindPairs; i++) {
      const bp = new BindPair();
      bp.inIndex = r.read7zNumber();
      bp.outIndex = r.read7zNumber();
      f.bindPairs.push(bp);
    }
    const numPacked = f.totalIn() - numBindPairs;
    if (numPacked === 1) {
      let outBound = 0;
      for (let i = 0; i < numBindPairs; i++) {
        outBound += 1;
      }
      // 只有一个 pack stream 时，它是唯一未被 bind 的输入流
      const boundIns: number[] = [];
      for (let i = 0; i < f.bindPairs.length; i++) {
        boundIns.push(f.bindPairs[i].inIndex);
      }
      let found = -1;
      for (let i = 0; i < f.totalIn(); i++) {
        let isBound = false;
        for (let k = 0; k < boundIns.length; k++) {
          if (boundIns[k] === i) {
            isBound = true;
            break;
          }
        }
        if (!isBound) {
          found = i;
          break;
        }
      }
      if (found < 0) {
        throw new Error('7z: cannot locate pack stream');
      }
      f.packStreams.push(found);
    } else {
      for (let i = 0; i < numPacked; i++) {
        f.packStreams.push(r.read7zNumber());
      }
    }
    return f;
  }

  private parseSubStreamsInfo(r: ByteReader, si: StreamsInfo): void {
    let id = r.readByte();
    if (id === 0x0D) {
      for (let i = 0; i < si.folders.length; i++) {
        si.folders[i].numUnpackStreams = r.read7zNumber();
      }
      id = r.readByte();
    } else {
      for (let i = 0; i < si.folders.length; i++) {
        si.folders[i].numUnpackStreams = 1;
      }
    }

    if (id === 0x09) {
      for (let i = 0; i < si.folders.length; i++) {
        const f = si.folders[i];
        let sum = 0;
        for (let k = 0; k < f.numUnpackStreams - 1; k++) {
          const s = r.read7zNumber();
          f.substreamSizes.push(s);
          sum += s;
        }
        f.substreamSizes.push(f.finalOutSize() - sum);
      }
      id = r.readByte();
    } else {
      for (let i = 0; i < si.folders.length; i++) {
        const f = si.folders[i];
        if (f.numUnpackStreams === 1) {
          f.substreamSizes.push(f.finalOutSize());
        }
      }
    }

    let totalSub = 0;
    for (let i = 0; i < si.folders.length; i++) {
      totalSub += si.folders[i].numUnpackStreams;
    }
    if (id === 0x0A) {
      this.skipDigests(r, totalSub);
      id = r.readByte();
    }
    if (id !== 0x00) {
      throw new Error('7z: bad substreams info');
    }
  }

  private skipDigests(r: ByteReader, count: number): void {
    const allDefined = r.readByte() !== 0;
    if (allDefined) {
      r.skip(count * 4);
      return;
    }
    const bits = r.readBitVector(count);
    let n = 0;
    for (let i = 0; i < bits.length; i++) {
      if (bits[i]) {
        n++;
      }
    }
    r.skip(n * 4);
  }

  private parseFilesInfo(r: ByteReader): void {
    const numFiles = r.read7zNumber();
    let emptyStream: boolean[] = [];
    for (let i = 0; i < numFiles; i++) {
      emptyStream.push(false);
    }
    let emptyFiles: boolean[] = [];
    const names: string[] = [];
    for (let i = 0; i < numFiles; i++) {
      names.push('');
    }

    for (;;) {
      const pid = r.readByte();
      if (pid === 0x00) {
        break;
      }
      const size = r.read7zNumber();
      const propStart = r.pos;
      if (pid === 0x0E) {
        emptyStream = r.readBitVector(numFiles);
      } else if (pid === 0x0F) {
        let emptyCount = 0;
        for (let i = 0; i < emptyStream.length; i++) {
          if (emptyStream[i]) {
            emptyCount++;
          }
        }
        emptyFiles = r.readBitVector(emptyCount);
      } else if (pid === 0x11) {
        const external = r.readByte();
        if (external !== 0) {
          throw new Error('7z: external names unsupported');
        }
        for (let i = 0; i < numFiles; i++) {
          names[i] = this.readUtf16Name(r);
        }
      }
      r.pos = propStart + size;
    }

    // 将非空文件映射到 folder 的子流
    let folderIdx = 0;
    let subIdx = 0;
    let emptyFileIdx = 0;
    for (let i = 0; i < numFiles; i++) {
      if (emptyStream[i]) {
        const isDir = emptyFileIdx < emptyFiles.length ? emptyFiles[emptyFileIdx] : false;
        emptyFileIdx++;
        // 空文件（非目录）也可以加入，但尺寸为 0，后续会被过滤
        if (!isDir && names[i].length > 0) {
          const e = new ArchiveEntry(names[i], 0, 0, 0, 0);
          this.entries.push(e);
        }
        continue;
      }
      while (folderIdx < this.main.folders.length
        && subIdx >= this.main.folders[folderIdx].numUnpackStreams) {
        folderIdx++;
        subIdx = 0;
      }
      if (folderIdx >= this.main.folders.length) {
        throw new Error('7z: file/folder mismatch');
      }
      const f = this.main.folders[folderIdx];
      const size = f.substreamSizes[subIdx] !== undefined ? f.substreamSizes[subIdx] : f.finalOutSize();
      let offset = 0;
      for (let k = 0; k < subIdx; k++) {
        offset += f.substreamSizes[k];
      }
      const e = new ArchiveEntry(names[i], size, size, 0, 0);
      e.folderIndex = folderIdx;
      e.offsetInFolder = offset;
      this.entries.push(e);
      subIdx++;
    }
  }

  private readUtf16Name(r: ByteReader): string {
    let out = '';
    for (;;) {
      const lo = r.readByte();
      if (lo === 0) {
        const hi = r.readByte();
        if (hi === 0) {
          return out;
        }
        out += String.fromCharCode(lo | (hi << 8));
        continue;
      }
      const hi = r.readByte();
      out += String.fromCharCode(lo | (hi << 8));
    }
  }

  // ---------------- 解码 ----------------

  private decodeFolder(si: StreamsInfo, index: number): Uint8Array {
    const f = si.folders[index];
    // 计算该 folder 的打包数据起点
    let packOffset = 32 + si.packPos;
    let streamCursor = 0;
    for (let i = 0; i < index; i++) {
      const prev = si.folders[i];
      for (let k = 0; k < prev.packStreams.length; k++) {
        packOffset += si.packSizes[streamCursor];
        streamCursor++;
      }
    }

    // 组装该 folder 的输入数据
    let inSize = 0;
    for (let k = 0; k < f.packStreams.length; k++) {
      inSize += si.packSizes[streamCursor + k];
    }
    const input = new Uint8Array(inSize);
    let inPos = 0;
    let dataPos = packOffset;
    for (let k = 0; k < f.packStreams.length; k++) {
      const sz = si.packSizes[streamCursor + k];
      input.set(this.data.subarray(dataPos, dataPos + sz), inPos);
      inPos += sz;
      dataPos += sz;
    }

    // 计算 coder 链（从输入流到最终输出）
    // bindPair：某个 coder 的输入流(inIndex) 接在另一个 coder 的输出流(outIndex) 上
    const seq: number[] = [];
    let curOut = f.finalOutIndex();
    for (;;) {
      const coderIdx = this.coderOwningOut(f, curOut);
      seq.push(coderIdx);
      const inIdx = this.coderFirstIn(f, coderIdx);
      let nextOut = -1;
      for (let i = 0; i < f.bindPairs.length; i++) {
        if (f.bindPairs[i].inIndex === inIdx) {
          nextOut = f.bindPairs[i].outIndex;
          break;
        }
      }
      if (nextOut < 0) {
        break;
      }
      curOut = nextOut;
    }
    seq.reverse();

    let current = input;
    for (let i = 0; i < seq.length; i++) {
      const coder = f.coders[seq[i]];
      const outIdx = this.coderFirstOut(f, seq[i]);
      const outSize = f.unpackSizes[outIdx];
      current = this.runCoder(coder, current, outSize);
    }
    return current;
  }

  private coderOwningIn(f: Folder, globalIn: number): number {
    let acc = 0;
    for (let i = 0; i < f.coders.length; i++) {
      const n = f.coders[i].numIn;
      if (globalIn < acc + n) {
        return i;
      }
      acc += n;
    }
    throw new Error('7z: bad bind pair');
  }

  private coderOwningOut(f: Folder, globalOut: number): number {
    let acc = 0;
    for (let i = 0; i < f.coders.length; i++) {
      const n = f.coders[i].numOut;
      if (globalOut < acc + n) {
        return i;
      }
      acc += n;
    }
    throw new Error('7z: bad output index');
  }

  private coderFirstIn(f: Folder, coderIdx: number): number {
    let acc = 0;
    for (let i = 0; i < coderIdx; i++) {
      acc += f.coders[i].numIn;
    }
    return acc;
  }

  private coderFirstOut(f: Folder, coderIdx: number): number {
    let acc = 0;
    for (let i = 0; i < coderIdx; i++) {
      acc += f.coders[i].numOut;
    }
    return acc;
  }

  private runCoder(coder: Coder, input: Uint8Array, outSize: number): Uint8Array {
    const id = coder.id;
    if (id.length === 1 && id[0] === 0x00) {
      const out = new Uint8Array(outSize);
      out.set(input.subarray(0, Math.min(input.length, outSize)), 0);
      return out;
    }
    if (id.length === 1 && id[0] === 0x21) {
      const out = new Uint8Array(outSize);
      const dec = new LzmaDecoder();
      dec.decodeLzma2(input, out, 0);
      return out;
    }
    if (id.length === 3 && id[0] === 0x03 && id[1] === 0x01 && id[2] === 0x01) {
      const out = new Uint8Array(outSize);
      const dec = new LzmaDecoder();
      if (coder.props.length >= 5) {
        dec.setPropsByte(coder.props[0]);
      }
      dec.decodeLzma(input, out);
      return out;
    }
    if (id.length === 1 && id[0] === 0x03) {
      const dist = (coder.props.length > 0 ? coder.props[0] : 0) + 1;
      return SevenZipReader.deltaDecode(input, outSize, dist);
    }
    throw new Error('7z: unsupported coder id ' + this.hex(id));
  }

  private static deltaDecode(input: Uint8Array, outSize: number, dist: number): Uint8Array {
    const out = new Uint8Array(outSize);
    for (let i = 0; i < outSize; i++) {
      const prev = i >= dist ? out[i - dist] : 0;
      out[i] = (input[i] + prev) & 0xFF;
    }
    return out;
  }

  private hex(id: number[]): string {
    let s = '';
    for (let i = 0; i < id.length; i++) {
      s += id[i].toString(16) + ' ';
    }
    return s;
  }
}

