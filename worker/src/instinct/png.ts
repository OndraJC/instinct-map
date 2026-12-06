// Minimal PNG decoder for map tiles: 8-bit greyscale, RGB, palette, grey+alpha or RGBA, not interlaced.
// Inflating uses the runtime's DecompressionStream (native code), the rest is a few loops.
// Returns the luminance of every pixel, 0..255 (alpha is composited over white).

export interface Grey {
  width: number;
  height: number;
  /** luminance 0..255, row by row */
  lum: Uint8Array;
}

const SIGNATURE = [137, 80, 78, 71, 13, 10, 26, 10];

async function inflate(data: Uint8Array<ArrayBuffer>): Promise<Uint8Array> {
  const stream = new Blob([data]).stream().pipeThrough(new DecompressionStream('deflate'));
  return new Uint8Array(await new Response(stream).arrayBuffer());
}

export async function decodePng(buf: Uint8Array): Promise<Grey> {
  for (let i = 0; i < 8; i++) if (buf[i] !== SIGNATURE[i]) throw new Error('not a PNG');
  const view = new DataView(buf.buffer, buf.byteOffset, buf.byteLength);
  let width = 0, height = 0, depth = 0, type = 0, interlace = 0;
  let palette: Uint8Array | null = null;
  let alpha: Uint8Array | null = null;
  const idat: Uint8Array[] = [];
  let pos = 8;
  while (pos + 8 <= buf.length) {
    const len = view.getUint32(pos);
    const kind = String.fromCharCode(buf[pos + 4], buf[pos + 5], buf[pos + 6], buf[pos + 7]);
    const body = buf.subarray(pos + 8, pos + 8 + len);
    if (kind === 'IHDR') {
      width = view.getUint32(pos + 8);
      height = view.getUint32(pos + 12);
      depth = body[8];
      type = body[9];
      interlace = body[12];
    } else if (kind === 'PLTE') palette = body;
    else if (kind === 'tRNS') alpha = body;
    else if (kind === 'IDAT') idat.push(body);
    else if (kind === 'IEND') break;
    pos += 12 + len;
  }
  if (depth !== 8 || interlace !== 0) throw new Error(`unsupported PNG: depth ${depth}, interlace ${interlace}`);
  const channels = { 0: 1, 2: 3, 3: 1, 4: 2, 6: 4 }[type];
  if (!channels) throw new Error(`unsupported PNG colour type ${type}`);
  let total = 0;
  for (const c of idat) total += c.length;
  const joined = new Uint8Array(total);
  let o = 0;
  for (const c of idat) { joined.set(c, o); o += c.length; }
  const raw = await inflate(joined);

  // undo the per-row filters, one loop per filter type (the inner loops stay simple for the JIT)
  const ch = channels;
  const stride = width * ch;
  const px = new Uint8Array(height * stride);
  for (let y = 0; y < height; y++) {
    const f = raw[y * (stride + 1)];
    const src = y * (stride + 1) + 1;
    const dst = y * stride;
    const up = dst - stride;
    if (f === 0) {
      px.set(raw.subarray(src, src + stride), dst);
    } else if (f === 1) {
      for (let i = 0; i < ch; i++) px[dst + i] = raw[src + i];
      for (let i = ch; i < stride; i++) px[dst + i] = raw[src + i] + px[dst + i - ch];
    } else if (f === 2) {
      if (y === 0) px.set(raw.subarray(src, src + stride), dst);
      else for (let i = 0; i < stride; i++) px[dst + i] = raw[src + i] + px[up + i];
    } else if (f === 3) {
      for (let i = 0; i < stride; i++) {
        const a = i >= ch ? px[dst + i - ch] : 0;
        const b = y > 0 ? px[up + i] : 0;
        px[dst + i] = raw[src + i] + ((a + b) >> 1);
      }
    } else if (f === 4) {
      for (let i = 0; i < stride; i++) {
        const a = i >= ch ? px[dst + i - ch] : 0;
        const b = y > 0 ? px[up + i] : 0;
        const c = i >= ch && y > 0 ? px[up + i - ch] : 0;
        const p = a + b - c;
        const pa = p > a ? p - a : a - p;
        const pb = p > b ? p - b : b - p;
        const pc = p > c ? p - c : c - p;
        px[dst + i] = raw[src + i] + (pa <= pb && pa <= pc ? a : pb <= pc ? b : c);
      }
    } else {
      throw new Error(`bad PNG filter ${f}`);
    }
  }

  // luminance (ITU-R 601, as PIL's convert("L") weights), composited over white, rounded to 0..255
  const n = width * height;
  const lum = new Uint8Array(n);
  const L = (r: number, g: number, b: number) => r * 0.299 + g * 0.587 + b * 0.114;
  const over = (l: number, a: number) => (l * a + 255 * (255 - a)) / 255;
  if (type === 3) {
    if (!palette) throw new Error('palette PNG without PLTE');
    const pl = new Uint8Array(256).fill(255);
    for (let i = 0; i * 3 + 2 < palette.length; i++) {
      const l = L(palette[i * 3], palette[i * 3 + 1], palette[i * 3 + 2]);
      pl[i] = Math.round(alpha && i < alpha.length ? over(l, alpha[i]) : l);
    }
    for (let i = 0; i < n; i++) lum[i] = pl[px[i]];
  } else {
    for (let i = 0; i < n; i++) {
      const p = i * ch;
      let l: number;
      if (type === 0) l = px[p];
      else if (type === 2) l = L(px[p], px[p + 1], px[p + 2]);
      else if (type === 4) l = over(px[p], px[p + 1]);
      else l = over(L(px[p], px[p + 1], px[p + 2]), px[p + 3]);
      lum[i] = Math.round(l);
    }
  }
  return { width, height, lum };
}
