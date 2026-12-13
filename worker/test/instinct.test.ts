import { deflateSync } from 'node:zlib';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { lines } from '../src/instinct/convert';
import { CUT_N, cutRows, encodeRow } from '../src/instinct/fontcode';
import { decodePng } from '../src/instinct/png';
import { instinctPoints, instinctRoute, toWorld } from '../src/instinct/route';
import { ROT_N, reduceRotation, rotationPlan, withRamps } from '../src/instinct/rotation';
import { convertQuarter, cutResponse, tileResponse } from '../src/instinct/tile';

/** The font's run lengths, U+0200 + i / U+0300 + i (watch/tools/mapfont.py), and literals 1..254. */
const RUNS = [8, 9, 10, 11, 12, 13, 14, 15, 16, 24, 32, 40, 48, 56, 64, 72, 80, 88, 96, 104, 112, 120, 128];

/** What drawText() with the map font paints for one row: 1 = black. Throws on a code point the font lacks. */
function draw(s: string, width: number): number[] {
  const out = new Array<number>(width).fill(0);
  let x = 0;
  for (const ch of s) {
    const c = ch.charCodeAt(0);
    if (c >= 0x300 && c < 0x300 + RUNS.length) {
      const n = RUNS[c - 0x300];
      for (let i = 0; i < n; i++) if (x + i < width) out[x + i] = 1;
      x += n;
    } else if (c >= 0x200 && c < 0x200 + RUNS.length) x += RUNS[c - 0x200];
    else if (c > 0x100 && c < 0x1ff) {
      for (let i = 0; i < 8; i++) if ((c - 0x100) & (0x80 >> i) && x + i < width) out[x + i] = 1;
      x += 8;
    } else throw new Error(`not a map-font glyph: ${c.toString(16)}`);
  }
  return out;
}

function crc32(buf: Uint8Array): number {
  let c = ~0;
  for (const b of buf) {
    c ^= b;
    for (let k = 0; k < 8; k++) c = (c >>> 1) ^ (0xedb88320 & -(c & 1));
  }
  return ~c >>> 0;
}

function chunk(kind: string, body: Uint8Array): Uint8Array {
  const out = new Uint8Array(12 + body.length);
  const v = new DataView(out.buffer);
  v.setUint32(0, body.length);
  for (let i = 0; i < 4; i++) out[4 + i] = kind.charCodeAt(i);
  out.set(body, 8);
  v.setUint32(8 + body.length, crc32(out.subarray(4, 8 + body.length)));
  return out;
}

/** A PNG with each row using filter (row % 5); px: channels per pixel, row by row. */
function png(w: number, h: number, type: number, px: Uint8Array, extra: Uint8Array[] = []): Uint8Array {
  const ch = { 0: 1, 2: 3, 3: 1, 4: 2, 6: 4 }[type]!;
  const stride = w * ch;
  const raw = new Uint8Array(h * (stride + 1));
  for (let y = 0; y < h; y++) {
    const f = y % 5;
    raw[y * (stride + 1)] = f;
    for (let i = 0; i < stride; i++) {
      const cur = px[y * stride + i];
      const a = i >= ch ? px[y * stride + i - ch] : 0;
      const b = y > 0 ? px[(y - 1) * stride + i] : 0;
      const c = i >= ch && y > 0 ? px[(y - 1) * stride + i - ch] : 0;
      let pred = 0;
      if (f === 1) pred = a;
      else if (f === 2) pred = b;
      else if (f === 3) pred = (a + b) >> 1;
      else if (f === 4) {
        const p = a + b - c;
        const pa = Math.abs(p - a), pb = Math.abs(p - b), pc = Math.abs(p - c);
        pred = pa <= pb && pa <= pc ? a : pb <= pc ? b : c;
      }
      raw[y * (stride + 1) + 1 + i] = (cur - pred) & 0xff;
    }
  }
  const ihdr = new Uint8Array(13);
  const v = new DataView(ihdr.buffer);
  v.setUint32(0, w);
  v.setUint32(4, h);
  ihdr.set([8, type, 0, 0, 0], 8);
  const parts = [new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', ihdr), ...extra,
    chunk('IDAT', new Uint8Array(deflateSync(raw))), chunk('IEND', new Uint8Array())];
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let o = 0;
  for (const p of parts) { out.set(p, o); o += p.length; }
  return out;
}

const lum = (r: number, g: number, b: number) => Math.round(r * 0.299 + g * 0.587 + b * 0.114);

describe('map-font rows', () => {
  it('draw back to the same pixels', () => {
    let seed = 1;
    const rnd = () => ((seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff);
    for (let n = 0; n < 2000; n++) {
      const row = new Uint8Array(128);
      let c = rnd() < 0.3 ? 1 : 0;
      for (let x = 0; x < 128; ) {
        const r = 1 + Math.floor(rnd() * 40);
        row.fill(c, x, Math.min(128, x + r));
        x += r;
        if (rnd() < 0.7) c = 1 - c;
      }
      const s = encodeRow(row, 0, 128);
      expect(s.length).toBeGreaterThan(0);
      expect(draw(s, 128)).toEqual(Array.from(row));
    }
  });
});

describe('cut format', () => {
  const rows = Array.from({ length: 128 }, (_, y) => String.fromCharCode(0x200 + 1 + (y % 100), 0x300 + 1 + (y % 7)));
  it('puts every row back in its place when string c is drawn at c - 1 with lines CUT_N apart', () => {
    const cut = cutRows(rows.join(''), rows.map((r) => r.length));
    expect(cut).toHaveLength(CUT_N);
    const placed: string[] = [];
    cut.forEach((s, c) => s.split('\n').forEach((line, k) => (placed[c + k * CUT_N] = line)));
    expect(placed).toEqual(rows);
  });
  it('turns a tile response into the cut format and leaves errors alone', async () => {
    const body = JSON.stringify({ t: rows.join(''), n: rows.map((r) => r.length) });
    const ok = await cutResponse(new Response(body, { headers: { 'X-Tile-Source': 'origin' } }));
    expect(ok.headers.get('X-Tile-Source')).toBe('origin');
    expect(((await ok.json()) as { t: string[] }).t).toEqual(cutRows(rows.join(''), rows.map((r) => r.length)));
    const err = new Response('{"error":"x"}', { status: 503 });
    expect(await cutResponse(err)).toBe(err);
  });
});

describe('PNG decoder', () => {
  const w = 7, h = 6;
  it('reads RGB and RGBA with every filter', async () => {
    const rgb = new Uint8Array(w * h * 3).map((_, i) => (i * 37) & 0xff);
    const a = await decodePng(png(w, h, 2, rgb));
    for (let i = 0; i < w * h; i++) expect(a.lum[i]).toBe(lum(rgb[i * 3], rgb[i * 3 + 1], rgb[i * 3 + 2]));
    const rgba = new Uint8Array(w * h * 4).map((_, i) => (i % 4 === 3 ? 255 : (i * 53) & 0xff));
    const b = await decodePng(png(w, h, 6, rgba));
    for (let i = 0; i < w * h; i++) expect(b.lum[i]).toBe(lum(rgba[i * 4], rgba[i * 4 + 1], rgba[i * 4 + 2]));
  });
  it('reads a palette, transparent entries become white', async () => {
    const pal = new Uint8Array([0, 0, 0, 255, 0, 0, 10, 200, 30]);
    const idx = new Uint8Array(w * h).map((_, i) => i % 3);
    const t = await decodePng(png(w, h, 3, idx, [chunk('PLTE', pal), chunk('tRNS', new Uint8Array([255, 0]))]));
    expect(t.lum[0]).toBe(0);
    expect(t.lum[1]).toBe(255); // red, fully transparent
    expect(t.lum[2]).toBe(lum(10, 200, 30));
  });
});

describe('Instinct route', () => {
  it('maps EPSG:3857 metres to zoom 20 pixels and sends deltas', () => {
    expect(toWorld(0, 0)).toEqual([2 ** 27, 2 ** 27]);
    const c: number[] = [];
    for (let i = 0; i < 1000; i++) c.push(1_600_000 + i * 7, 6_450_000 + Math.sin(i / 20) * 300, 250);
    const flat = instinctPoints({ c, d: [] });
    expect(flat.length / 2).toBeLessThanOrEqual(300);
    expect(flat.slice(0, 2)).toEqual(toWorld(c[0], c[1]));
    let x = 0, y = 0;
    for (let i = 0; i < flat.length; i += 2) { x += flat[i]; y += flat[i + 1]; }
    expect([x, y]).toEqual(toWorld(c[c.length - 3], c[c.length - 2]));
  });
  // 2 km legs turning 60-150 degrees left and right (EPSG:3857 metres at 50 N: 1.556 per metre)
  function zigzag(legs: number): number[] {
    const c: number[] = [];
    let x = 1_600_000, y = 6_450_000, h = 0;
    for (let leg = 0; leg < legs; leg++) {
      h += (leg % 2 ? 1 : -1) * (60 + ((leg * 37) % 91));
      for (let k = 0; k < 40; k++) {
        x += 78 * Math.sin((h * Math.PI) / 180);
        y += 78 * Math.cos((h * Math.PI) / 180);
        c.push(Math.round(x), Math.round(y), 250);
      }
    }
    return c;
  }

  it('the ramp points count in the limit: the route is simplified more to fit them', () => {
    const c = zigzag(60); // 120 km, 61 points, 59 turns: 291 points with the ramps
    expect(instinctRoute({ c, d: [] }).p.length / 2).toBe(291); // fits 300
    const r = instinctRoute({ c, d: [] }, 200, 30); // a limit of 200: fewer points, so fewer turns
    expect(r.p.length / 2).toBeLessThanOrEqual(200);
    const turns = rotationPlan(instinctPoints({ c, d: [] }, 30)).length / 2 - 1;
    expect(r.rr.length / 2 - 1).toBeGreaterThan(turns); // still turning in steps
  });

  it('plans in 8 steps when asked: rotations of 45 degrees, fewer turns', () => {
    const c = zigzag(20);
    const r16 = instinctRoute({ c, d: [] });
    const r8 = instinctRoute({ c, d: [] }, undefined, undefined, 8);
    for (let i = 1; i < r8.rr.length; i += 2) expect(r8.rr[i]).toBeLessThan(8);
    expect(r8.rr.length).toBeLessThan(r16.rr.length);
  });

  it('too many turns for the ramps: 300 points, the turns without ramps', () => {
    const c = zigzag(80); // 160 km, 80 sharp turns: ~390 points with the ramps, the corners cannot go
    const r = instinctRoute({ c, d: [] });
    expect(r.p).toEqual(instinctPoints({ c, d: [] }));
    expect(r.rr).toEqual(rotationPlan(r.p));
  });
});

// a route from legs of [heading degrees, metres] at ~50 N, as the route endpoint sends it (x0, y0, deltas)
function legs(...l: [number, number][]): number[] {
  const pxPerM = 1 / ((40075016.686 * Math.cos((50 * Math.PI) / 180)) / 2 ** 28);
  const flat = [146_000_000, 89_000_000];
  for (const [h, m] of l) {
    for (let k = 0; k < m / 50; k++) {
      flat.push(Math.round(Math.sin((h * Math.PI) / 180) * 50 * pxPerM), Math.round(-Math.cos((h * Math.PI) / 180) * 50 * pxPerM));
    }
  }
  return flat;
}

describe('Instinct route-up rotation plan', () => {
  it('a turn becomes a ramp of one-step points: 90 degrees = 4 steps, 30 and 10 m either side', () => {
    const flat = legs([0, 1500], [90, 1500]); // 61 points, 50 m apart, the corner at point 30
    const { p, rr } = withRamps(flat, rotationPlan(flat));
    // east is 4 of 16: one step 30 and 10 m before the corner (added points 30, 31), the corner is point 32,
    // then 10 and 30 m after it (33, 34)
    expect(rr).toEqual([0, 0, 30, 1, 31, 2, 33, 3, 34, 4]);
    expect(p.length / 2).toBe(65); // four points added
    // the corner itself is still a point: 32 after the two added before it
    let x = 0, y = 0;
    const pts: [number, number][] = [];
    for (let i = 0; i < p.length; i += 2) pts.push([(x += p[i]), (y += p[i + 1])]);
    let cx = 0, cy = 0;
    for (let i = 0; i <= 60; i++) if (i <= 30) [cx, cy] = [cx + flat[2 * i], cy + flat[2 * i + 1]];
    expect(pts[32]).toEqual([cx, cy]);
  });

  it('ramps without a turn: the route and plan unchanged', () => {
    const flat = legs([0, 2000]);
    expect(withRamps(flat, rotationPlan(flat))).toEqual({ p: flat, rr: [0, 0] });
  });

  it('a straight route north stays north up; east is rotation 2 of 8', () => {
    expect(rotationPlan(legs([0, 2000]), 8)).toEqual([0, 0]);
    expect(rotationPlan(legs([90, 2000]), 8)).toEqual([0, 2]);
    expect(rotationPlan(legs([200, 2000]), 8)).toEqual([0, 4]); // nearest step: 180
  });

  it('turns once, at a corner', () => {
    expect(rotationPlan(legs([0, 1500], [90, 1500]), 8)).toEqual([0, 0, 30, 2]); // 30 segments of 50 m, then east
  });

  it('a short detour does not turn the map', () => {
    expect(rotationPlan(legs([0, 1500], [90, 300], [0, 1500]), 8)).toEqual([0, 0]);
  });

  it('out and back: north up, then south up', () => {
    expect(rotationPlan(legs([0, 2000], [180, 2000]), 8)).toEqual([0, 0, 40, 4]);
  });

  it('a zigzag within the hysteresis does not turn the map', () => {
    const zig: [number, number][] = [];
    for (let k = 0; k < 10; k++) zig.push([k % 2 ? 25 : -25, 200]);
    expect(rotationPlan(legs(...zig), 8)).toEqual([0, 0]);
  });

  it('16 steps', () => {
    expect(rotationPlan(legs([22.5, 2000]), 16)).toEqual([0, 1]);
    expect(ROT_N).toBe(16);
    expect(rotationPlan(legs([0, 1500], [90, 1500]))).toEqual([0, 0, 30, 4]); // the default: 16 steps
    expect(reduceRotation(2, 16)).toEqual([1, 8]);
    expect(reduceRotation(3, 16)).toEqual([3, 16]);
  });
});

describe('Instinct tiles', () => {
  it('a quarter of a source tile draws back to the whole tile\'s conversion', async () => {
    const rgb = new Uint8Array(256 * 256 * 3).fill(240);
    for (let y = 0; y < 256; y++) for (let x = 0; x < 256; x++) {
      if ((x + 2 * y) % 41 < 2 || (x - y + 300) % 67 < 3) rgb.fill(40, (y * 256 + x) * 3, (y * 256 + x) * 3 + 3);
    }
    const buf = png(256, 256, 2, rgb);
    const bits = lines(await decodePng(buf));
    const t = JSON.parse(await convertQuarter(buf, 1, 1)) as { t: string; n: number[] };
    expect(t.n.length).toBe(128);
    let pos = 0;
    for (let y = 0; y < 128; y++) {
      const row = draw(t.t.slice(pos, pos + t.n[y]), 128);
      pos += t.n[y];
      expect(row).toEqual(Array.from(bits.subarray((128 + y) * 256 + 128, (128 + y) * 256 + 256)));
    }
  });
});

describe('tile origin', () => {
  const ctx = { waitUntil: () => {} };
  const origin = { url: 'https://origin.test', key: 'k3y' };
  const sourcePng = () => png(256, 256, 2, new Uint8Array(256 * 256 * 3).fill(200)) as Uint8Array<ArrayBuffer>;
  beforeEach(() => {
    vi.stubGlobal('caches', { default: { match: async () => undefined, put: async () => {} } });
  });
  afterEach(() => vi.unstubAllGlobals());

  it('serves the origin\'s tile, sending the key', async () => {
    const seen: { url: string; key: string | null }[] = [];
    vi.stubGlobal('fetch', async (url: string, init?: RequestInit) => {
      seen.push({ url, key: new Headers(init?.headers).get('X-Tile-Key') });
      return new Response('{"t":"\u0201","n":[1]}');
    });
    const r = await tileResponse(15, 10, 20, ctx, true, origin);
    expect(r.headers.get('X-Tile-Source')).toBe('origin');
    expect(await r.text()).toBe('{"t":"\u0201","n":[1]}');
    expect(seen).toEqual([{ url: 'https://origin.test/api/watch/i2/tile?z=15&x=10&y=20', key: 'k3y' }]);
  });

  it('converts the tile itself when the origin fails', async () => {
    vi.stubGlobal('fetch', async (url: string) =>
      url.startsWith('https://origin.test') ? new Response('down', { status: 502 }) : new Response(sourcePng()),
    );
    const r = await tileResponse(15, 10, 20, ctx, true, origin);
    expect(r.headers.get('X-Tile-Source')).toBe('worker');
    expect((JSON.parse(await r.text()) as { n: number[] }).n.length).toBe(128);
  });

  it('forwards a rotated tile to the origin, rotation reduced, negative grid allowed', async () => {
    const urls: string[] = [];
    vi.stubGlobal('fetch', async (url: string) => {
      urls.push(url);
      return new Response('{"t":"\u0201","n":[1]}');
    });
    const r = await tileResponse(15, -10, 20, ctx, true, origin, 2, 16);
    expect(r.status).toBe(200);
    expect(urls).toEqual(['https://origin.test/api/watch/i2/tile?z=15&x=-10&y=20&r=1&rn=8']);
  });

  it('a rotated tile the origin fails or is too slow for: 502 / 504, not 503 (the watch goes north up on 503)', async () => {
    vi.stubGlobal('fetch', async (url: string) => {
      if (url.includes('x=1&')) return new Response('{"error":"source"}', { status: 400 });
      if (url.includes('x=2&')) throw Object.assign(new Error('timed out'), { name: 'TimeoutError' });
      return new Response('bad gateway', { status: 530 });
    });
    expect((await tileResponse(15, 1, 20, ctx, false, origin, 1, 8)).status).toBe(502);
    expect((await tileResponse(15, 2, 20, ctx, false, origin, 1, 8)).status).toBe(504);
    expect((await tileResponse(15, 3, 20, ctx, false, origin, 1, 8)).status).toBe(503);
  });

  it('a rotated tile without the origin: 503, the Worker does not turn tiles', async () => {
    vi.stubGlobal('fetch', async () => new Response('down', { status: 502 }));
    expect((await tileResponse(15, 10, 20, ctx, true, origin, 1, 8)).status).toBe(503);
    expect((await tileResponse(15, 10, 20, ctx, true, origin, 8, 8)).status).toBe(400);
    expect((await tileResponse(15, -10, 20, ctx, true, origin)).status).toBe(400);
  });

  it('converts the tile itself without an origin', async () => {
    const urls: string[] = [];
    vi.stubGlobal('fetch', async (url: string) => {
      urls.push(url);
      return new Response(sourcePng());
    });
    const r = await tileResponse(15, 10, 20, ctx, true, { url: '', key: '' });
    expect(r.headers.get('X-Tile-Source')).toBe('worker');
    expect(urls).toEqual(['https://tile.opentopomap.org/15/5/10.png']);
  });
});
