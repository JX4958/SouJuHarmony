// 纯 ArkTS 二维码（QR Code Model 2，Byte 模式，EC Level M）编码器：
// 不依赖 ScanKit 设备能力（ScanKit 在模拟器上会拒绝生成二维码），在模拟器与真机上均可离线实时生成。
import { image } from '@kit.ImageKit';

const EXP: number[] = new Array<number>(512).fill(0);
const LOG: number[] = new Array<number>(256).fill(0);
function initGf(): void {
  let x: number = 1;
  for (let i = 0; i < 255; i++) {
    EXP[i] = x;
    LOG[x] = i;
    x <<= 1;
    if (x & 0x100) {
      x ^= 0x11D;
    }
  }
  for (let i = 255; i < 512; i++) {
    EXP[i] = EXP[i - 255];
  }
}
initGf();

function gfMul(a: number, b: number): number {
  if (a === 0 || b === 0) {
    return 0;
  }
  return EXP[LOG[a] + LOG[b]];
}

// EC Level M 参数：[ecPerBlock, group1Blocks, group1Data, group2Blocks, group2Data]
const EC_TABLE: number[][] = [
  [10, 1, 16, 0, 0],
  [16, 1, 28, 0, 0],
  [26, 1, 44, 0, 0],
  [18, 2, 32, 0, 0],
  [24, 2, 43, 0, 0],
  [16, 4, 27, 0, 0],
  [18, 4, 31, 0, 0],
  [22, 2, 38, 2, 39],
  [22, 3, 36, 2, 37],
  [26, 4, 43, 1, 44]
];

const ALIGN_POS: number[][] = [
  [], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34],
  [6, 22, 38], [6, 24, 42], [6, 26, 46], [6, 28, 50]
];

function rsGenPoly(degree: number): number[] {
  let poly: number[] = [1];
  for (let i = 0; i < degree; i++) {
    const next: number[] = new Array<number>(poly.length + 1).fill(0);
    for (let j = 0; j < poly.length; j++) {
      next[j] ^= poly[j];
      next[j + 1] ^= gfMul(poly[j], EXP[i]);
    }
    poly = next;
  }
  return poly;
}

function rsRemainder(data: number[], ecLen: number): number[] {
  const gen: number[] = rsGenPoly(ecLen);
  const res: number[] = new Array<number>(ecLen).fill(0);
  for (let i = 0; i < data.length; i++) {
    const factor: number = data[i] ^ res[0];
    res.shift();
    res.push(0);
    if (factor !== 0) {
      for (let j = 0; j < ecLen; j++) {
        res[j] ^= gfMul(gen[j + 1], factor);
      }
    }
  }
  return res;
}

function bitLengthCharCount(version: number): number {
  return version <= 9 ? 8 : 16;
}

export function encodeQrMatrix(text: string): number[][] {
  // UTF-8 字节编码
  const bytes: number[] = [];
  for (let i = 0; i < text.length; i++) {
    let c: number = text.charCodeAt(i);
    if (c < 0x80) {
      bytes.push(c);
    } else if (c < 0x800) {
      bytes.push(0xC0 | (c >> 6), 0x80 | (c & 0x3F));
    } else if (c >= 0xD800 && c <= 0xDBFF && i + 1 < text.length) {
      const c2: number = text.charCodeAt(++i);
      const cp: number = 0x10000 + ((c - 0xD800) << 10) + (c2 - 0xDC00);
      bytes.push(0xF0 | (cp >> 18), 0x80 | ((cp >> 12) & 0x3F), 0x80 | ((cp >> 6) & 0x3F), 0x80 | (cp & 0x3F));
    } else {
      bytes.push(0xE0 | (c >> 12), 0x80 | ((c >> 6) & 0x3F), 0x80 | (c & 0x3F));
    }
  }

  let version: number = 1;
  for (let v = 1; v <= 10; v++) {
    const e = EC_TABLE[v - 1];
    const dataCap: number = e[1] * e[2] + e[3] * e[4];
    const headerBits: number = 4 + bitLengthCharCount(v);
    if (bytes.length * 8 + headerBits <= dataCap * 8) {
      version = v;
      break;
    }
    version = 10;
  }

  const ec = EC_TABLE[version - 1];
  const dataCap: number = ec[1] * ec[2] + ec[3] * ec[4];
  const bits: number[] = [];
  const pushBits = (val: number, len: number): void => {
    for (let b = len - 1; b >= 0; b--) {
      bits.push((val >> b) & 1);
    }
  };
  pushBits(4, 4); // Byte mode
  pushBits(bytes.length, bitLengthCharCount(version));
  for (let i = 0; i < bytes.length; i++) {
    pushBits(bytes[i], 8);
  }
  const term: number = Math.min(4, dataCap * 8 - bits.length);
  pushBits(0, term);
  while (bits.length % 8 !== 0) {
    bits.push(0);
  }
  const dataBytes: number[] = [];
  for (let i = 0; i < bits.length; i += 8) {
    let v: number = 0;
    for (let j = 0; j < 8; j++) {
      v = (v << 1) | bits[i + j];
    }
    dataBytes.push(v);
  }
  const padBytes: number[] = [0xEC, 0x11];
  let padIdx: number = 0;
  while (dataBytes.length < dataCap) {
    dataBytes.push(padBytes[padIdx % 2]);
    padIdx++;
  }

  // 分块 + RS 纠错
  const dataBlocks: number[][] = [];
  const ecBlocks: number[][] = [];
  let off: number = 0;
  const totalBlocks: number = ec[1] + ec[3];
  const blockLens: number[] = [];
  for (let i = 0; i < ec[1]; i++) {
    dataBlocks.push(dataBytes.slice(off, off + ec[2]));
    blockLens.push(ec[2]);
    off += ec[2];
  }
  for (let i = 0; i < ec[3]; i++) {
    dataBlocks.push(dataBytes.slice(off, off + ec[4]));
    blockLens.push(ec[4]);
    off += ec[4];
  }
  for (let i = 0; i < totalBlocks; i++) {
    ecBlocks.push(rsRemainder(dataBlocks[i], ec[0]));
  }
  const finalBytes: number[] = [];
  const maxData: number = Math.max(ec[2], ec[4]);
  for (let col = 0; col < maxData; col++) {
    for (let b = 0; b < totalBlocks; b++) {
      if (col < blockLens[b]) {
        finalBytes.push(dataBlocks[b][col]);
      }
    }
  }
  for (let col = 0; col < ec[0]; col++) {
    for (let b = 0; b < totalBlocks; b++) {
      finalBytes.push(ecBlocks[b][col]);
    }
  }

  const size: number = 17 + version * 4;
  const mod: number[][] = [];
  const func: boolean[][] = [];
  for (let r = 0; r < size; r++) {
    mod.push(new Array<number>(size).fill(0));
    func.push(new Array<boolean>(size).fill(false));
  }
  const setFunc = (r: number, c: number, v: number): void => {
    if (r >= 0 && r < size && c >= 0 && c < size) {
      mod[r][c] = v;
      func[r][c] = true;
    }
  };

  const drawFinder = (r0: number, c0: number): void => {
    for (let dr = -4; dr <= 4; dr++) {
      for (let dc = -4; dc <= 4; dc++) {
        const rr: number = r0 + dr;
        const cc: number = c0 + dc;
        if (rr < 0 || rr >= size || cc < 0 || cc >= size) {
          continue;
        }
        const d: number = Math.max(Math.abs(dr), Math.abs(dc));
        setFunc(rr, cc, d !== 2 && d !== 4 ? 1 : 0);
      }
    }
  };
  drawFinder(3, 3);
  drawFinder(3, size - 4);
  drawFinder(size - 4, 3);

  for (let i = 8; i < size - 8; i++) {
    setFunc(6, i, i % 2 === 0 ? 1 : 0);
    setFunc(i, 6, i % 2 === 0 ? 1 : 0);
  }

  const ap: number[] = ALIGN_POS[version - 1];
  for (let i = 0; i < ap.length; i++) {
    for (let j = 0; j < ap.length; j++) {
      const r0: number = ap[i];
      const c0: number = ap[j];
      const inTL: boolean = r0 <= 8 && c0 <= 8;
      const inTR: boolean = r0 <= 8 && c0 >= size - 9;
      const inBL: boolean = r0 >= size - 9 && c0 <= 8;
      if (inTL || inTR || inBL) {
        continue;
      }
      for (let dr = -2; dr <= 2; dr++) {
        for (let dc = -2; dc <= 2; dc++) {
          const d: number = Math.max(Math.abs(dr), Math.abs(dc));
          setFunc(r0 + dr, c0 + dc, d !== 1 ? 1 : 0);
        }
      }
    }
  }

  // 暗模块与格式信息占位（Level M = 00）
  setFunc(size - 8, 8, 1);
  const reserveFormat = (): void => {
    for (let i = 0; i <= 8; i++) {
      if (i !== 6) {
        setFunc(8, i, 0);
        setFunc(i, 8, 0);
      }
    }
    for (let i = 0; i < 8; i++) {
      setFunc(size - 1 - i, 8, 0);
      setFunc(8, size - 1 - i, 0);
    }
    setFunc(size - 8, 8, 1);
  };
  reserveFormat();

  if (version >= 7) {
    // Version BCH(18,6) = G(x) 0x1F25
    let rem: number = version << 12;
    for (let b = 17; b >= 12; b--) {
      if ((rem >> b) & 1) {
        rem ^= 0x1F25 << (b - 12);
      }
    }
    const vbits: number = (version << 12) | rem;
    for (let i = 0; i < 18; i++) {
      const bit: number = (vbits >> i) & 1;
      const a: number = size - 11 + (i % 3);
      const b: number = Math.floor(i / 3);
      setFunc(a, b, bit);
      setFunc(b, a, bit);
    }
  }

  // 数据填充（右下向左双列蛇形）
  let bitIdx: number = 0;
  const totalBits: number = finalBytes.length * 8;
  let upward: boolean = true;
  for (let colRight = size - 1; colRight >= 1; colRight -= 2) {
    if (colRight === 6) {
      colRight = 5;
    }
    for (let step = 0; step < size; step++) {
      const r: number = upward ? (size - 1 - step) : step;
      for (let dc = 0; dc < 2; dc++) {
        const c: number = colRight - dc;
        if (!func[r][c]) {
          let v: number = 0;
          if (bitIdx < totalBits) {
            v = (finalBytes[bitIdx >> 3] >> (7 - (bitIdx & 7))) & 1;
            bitIdx++;
          }
          mod[r][c] = v;
        }
      }
    }
    upward = !upward;
  }

  // 固定使用掩码 0：(r + c) % 2 == 0（格式信息对应写明掩码 0，所有标准扫码器均可识别）
  for (let r = 0; r < size; r++) {
    for (let c = 0; c < size; c++) {
      if (!func[r][c] && ((r + c) % 2 === 0)) {
        mod[r][c] ^= 1;
      }
    }
  }

  // 格式信息：EC M(00) + mask0(000) = 00000 -> BCH(15,5) G=0x537, 掩码 0x5412
  let fRem: number = 0 << 10;
  for (let b = 14; b >= 10; b--) {
    if ((fRem >> b) & 1) {
      fRem ^= 0x537 << (b - 10);
    }
  }
  const fBits: number = (0 ^ fRem) ^ 0x5412;
  const fget = (i: number): number => (fBits >> i) & 1;
  // 按 QR 标准映射（Nayuki 坐标 x=col, y=row 转 mod[row][col]）
  for (let i = 0; i <= 5; i++) {
    mod[i][8] = fget(i);
  }
  mod[7][8] = fget(6);
  mod[8][8] = fget(7);
  mod[8][7] = fget(8);
  for (let i = 9; i < 15; i++) {
    mod[8][14 - i] = fget(i);
  }
  for (let i = 0; i < 8; i++) {
    mod[8][size - 1 - i] = fget(i);
  }
  for (let i = 8; i < 15; i++) {
    mod[size - 15 + i][8] = fget(i);
  }
  mod[size - 8][8] = 1;

  return mod;
}

export async function makeQrPixelMap(text: string): Promise<image.PixelMap | undefined> {
  const clean: string = text.trim();
  if (clean.length === 0) {
    return undefined;
  }
  try {
    const matrix: number[][] = encodeQrMatrix(clean);
    const n: number = matrix.length;
    const quiet: number = 3;
    const scale: number = 8;
    const dim: number = (n + quiet * 2) * scale;
    const buf: ArrayBuffer = new ArrayBuffer(dim * dim * 4);
    const u8: Uint8Array = new Uint8Array(buf);
    u8.fill(255); // 白色底（RGBA 均为 255）
    for (let r = 0; r < n; r++) {
      for (let c = 0; c < n; c++) {
        if (matrix[r][c] === 0) {
          continue;
        }
        const y0: number = (r + quiet) * scale;
        const x0: number = (c + quiet) * scale;
        for (let dy = 0; dy < scale; dy++) {
          let p: number = ((y0 + dy) * dim + x0) * 4;
          for (let dx = 0; dx < scale; dx++) {
            u8[p] = 15;
            u8[p + 1] = 23;
            u8[p + 2] = 42;
            u8[p + 3] = 255;
            p += 4;
          }
        }
      }
    }
    const opts: image.InitializationOptions = {
      size: { width: dim, height: dim },
      pixelFormat: image.PixelMapFormat.RGBA_8888,
      editable: true
    };
    return await image.createPixelMap(buf, opts);
  } catch (e) {
    return undefined;
  }
}
