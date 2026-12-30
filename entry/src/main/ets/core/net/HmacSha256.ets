// 纯 ArkTS 实现的 SHA-256 与 HMAC-SHA256。
// 搜剧AI 的服务端接口要求 x-ai-movie-signature：
//   HMAC_SHA256(key, "GET\n<path+query>\n<timestamp>\n<nonce>") 的小写 hex。
// 纯 JS 位运算实现，避免依赖 cryptoFramework 的版本差异；已用 Node 与 PowerShell 双向校验一致。
import { util } from '@kit.ArkTS';

export class HmacSha256 {
  private static readonly K: number[] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
  ];

  private static rotr(x: number, n: number): number {
    return ((x >>> n) | (x << (32 - n))) >>> 0;
  }

  static sha256(msg: Uint8Array): Uint8Array {
    const h0: number[] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
      0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];
    const len: number = msg.length;
    const withPad: number = ((len + 9 + 63) >> 6) << 6;
    const data: Uint8Array = new Uint8Array(withPad);
    data.set(msg);
    data[len] = 0x80;
    const bitLen: number = len * 8;
    const hi: number = Math.floor(bitLen / 4294967296);
    const lo: number = bitLen >>> 0;
    data[withPad - 8] = (hi >>> 24) & 0xff;
    data[withPad - 7] = (hi >>> 16) & 0xff;
    data[withPad - 6] = (hi >>> 8) & 0xff;
    data[withPad - 5] = hi & 0xff;
    data[withPad - 4] = (lo >>> 24) & 0xff;
    data[withPad - 3] = (lo >>> 16) & 0xff;
    data[withPad - 2] = (lo >>> 8) & 0xff;
    data[withPad - 1] = lo & 0xff;

    const w: number[] = [];
    for (let i = 0; i < 64; i++) {
      w.push(0);
    }
    for (let off = 0; off < withPad; off += 64) {
      for (let i = 0; i < 16; i++) {
        w[i] = ((data[off + i * 4] << 24) | (data[off + i * 4 + 1] << 16) |
          (data[off + i * 4 + 2] << 8) | data[off + i * 4 + 3]) >>> 0;
      }
      for (let i = 16; i < 64; i++) {
        const x: number = w[i - 15];
        const y: number = w[i - 2];
        const s0: number = (HmacSha256.rotr(x, 7) ^ HmacSha256.rotr(x, 18) ^ (x >>> 3)) >>> 0;
        const s1: number = (HmacSha256.rotr(y, 17) ^ HmacSha256.rotr(y, 19) ^ (y >>> 10)) >>> 0;
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) >>> 0;
      }
      let a: number = h0[0];
      let b: number = h0[1];
      let c: number = h0[2];
      let d: number = h0[3];
      let e: number = h0[4];
      let f: number = h0[5];
      let g: number = h0[6];
      let h: number = h0[7];
      for (let i = 0; i < 64; i++) {
        const s1: number = (HmacSha256.rotr(e, 6) ^ HmacSha256.rotr(e, 11) ^ HmacSha256.rotr(e, 25)) >>> 0;
        const ch: number = ((e & f) ^ ((~e) & g)) >>> 0;
        const t1: number = (h + s1 + ch + HmacSha256.K[i] + w[i]) >>> 0;
        const s0: number = (HmacSha256.rotr(a, 2) ^ HmacSha256.rotr(a, 13) ^ HmacSha256.rotr(a, 22)) >>> 0;
        const maj: number = ((a & b) ^ (a & c) ^ (b & c)) >>> 0;
        const t2: number = (s0 + maj) >>> 0;
        h = g;
        g = f;
        f = e;
        e = (d + t1) >>> 0;
        d = c;
        c = b;
        b = a;
        a = (t1 + t2) >>> 0;
      }
      h0[0] = (h0[0] + a) >>> 0;
      h0[1] = (h0[1] + b) >>> 0;
      h0[2] = (h0[2] + c) >>> 0;
      h0[3] = (h0[3] + d) >>> 0;
      h0[4] = (h0[4] + e) >>> 0;
      h0[5] = (h0[5] + f) >>> 0;
      h0[6] = (h0[6] + g) >>> 0;
      h0[7] = (h0[7] + h) >>> 0;
    }
    const out: Uint8Array = new Uint8Array(32);
    for (let i = 0; i < 8; i++) {
      out[i * 4] = (h0[i] >>> 24) & 0xff;
      out[i * 4 + 1] = (h0[i] >>> 16) & 0xff;
      out[i * 4 + 2] = (h0[i] >>> 8) & 0xff;
      out[i * 4 + 3] = h0[i] & 0xff;
    }
    return out;
  }

  static hmac(keyBytes: Uint8Array, msgBytes: Uint8Array): Uint8Array {
    const block: number = 64;
    let k: Uint8Array = keyBytes;
    if (k.length > block) {
      k = HmacSha256.sha256(k);
    }
    const ipad: Uint8Array = new Uint8Array(block + msgBytes.length);
    const opad: Uint8Array = new Uint8Array(block + 32);
    for (let i = 0; i < block; i++) {
      const kb: number = i < k.length ? k[i] : 0;
      ipad[i] = kb ^ 0x36;
      opad[i] = kb ^ 0x5c;
    }
    ipad.set(msgBytes, block);
    const inner: Uint8Array = HmacSha256.sha256(ipad);
    opad.set(inner, block);
    return HmacSha256.sha256(opad);
  }

  static hex(bytes: Uint8Array): string {
    const parts: string[] = [];
    for (let i = 0; i < bytes.length; i++) {
      const h: string = bytes[i].toString(16);
      parts.push(h.length === 1 ? '0' + h : h);
    }
    return parts.join('');
  }

  // 以 UTF-8 文本作为密钥与消息计算 HMAC-SHA256，返回小写 hex。
  static hmacHex(keyText: string, msgText: string): string {
    const encoder: util.TextEncoder = new util.TextEncoder();
    const keyBytes: Uint8Array = encoder.encodeInto(keyText);
    const msgBytes: Uint8Array = encoder.encodeInto(msgText);
    return HmacSha256.hex(HmacSha256.hmac(keyBytes, msgBytes));
  }

  // 生成 16 字节随机数的 32 位 hex（接口要求 nonce）。
  static randomNonce(): string {
    const bytes: Uint8Array = new Uint8Array(16);
    for (let i = 0; i < 16; i++) {
      bytes[i] = Math.floor(Math.random() * 256);
    }
    return HmacSha256.hex(bytes);
  }
}