// 1-bit map tiles for the Instinct 2 app. A watch tile is TILE px on the Web Mercator pixel grid of its
// zoom: tile (x, y) at zoom z is a quarter of the 256 px source tile (x >> 1, y >> 1) at the same zoom. A
// miss goes to the tile origin first (../tile-origin, e.g. on a VPS behind a Cloudflare Tunnel: waiting for it
// costs no CPU); without one, or when it fails, the Worker converts only that quarter itself (the free
// plan allows 10 ms of CPU per request), the source PNG coming from Cloudflare's cache.

import { lines } from './convert';
import { FONT_VERSION, cutRows, tileJson } from './fontcode';
import { decodePng } from './png';
import { reduceRotation } from './rotation';

export const TILE = 128; // must match TILE in ../watch/source/Config.mc
export const ZOOM_MAX = 17; // OpenTopoMap
const SOURCE = (z: number, x: number, y: number) => `https://tile.opentopomap.org/${z}/${x}/${y}.png`;
const UA = 'instinct-map/0.1';
const CACHE_PREFIX = `https://i2-tiles.internal/otm-lines/128-f${FONT_VERSION}`;

const ORIGIN_TIMEOUT_MS = 2500;
// a rotated tile only the origin makes: worth waiting longer (a new one with slow sources takes several seconds)
const ORIGIN_ROT_TIMEOUT_MS = 10000;

export interface TileOrigin {
  /** e.g. https://tiles-origin.example.com */
  url: string;
  /** sent as X-Tile-Key */
  key: string;
}

/** r of n: a route-up tile (rotation.ts), x and y on that rotation's own grid */
const cacheKey = (z: number, x: number, y: number, r = 0, n = 1) =>
  new Request(`${CACHE_PREFIX}${r ? `-rot${n}.${r}` : ''}/${z}/${x}/${y}`);
const jsonResponse = (body: string, status = 200, source?: string) =>
  new Response(body, {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'public, max-age=2592000',
      ...(source ? { 'X-Tile-Source': source } : {}),
    },
  });

/** The tile from the origin, or why not: 'down' (none, unreachable: Cloudflare answers 5xx for a tunnel
 * without its connector), 'timeout', or 'failed' (the origin's own error, e.g. its source tile failed). */
async function fromOrigin(
  origin: TileOrigin | undefined,
  z: number,
  x: number,
  y: number,
  rot = 0,
  n = 1,
): Promise<string | 'down' | 'timeout' | 'failed'> {
  if (!origin?.url) return 'down';
  try {
    const q = `z=${z}&x=${x}&y=${y}${rot ? `&r=${rot}&rn=${n}` : ''}`;
    const r = await fetch(`${origin.url}/api/watch/i2/tile?${q}`, {
      headers: { 'X-Tile-Key': origin.key },
      signal: AbortSignal.timeout(rot ? ORIGIN_ROT_TIMEOUT_MS : ORIGIN_TIMEOUT_MS),
    });
    if (r.status >= 500) return 'down';
    if (!r.ok) return 'failed';
    const body = await r.text();
    return body.startsWith('{"t":') ? body : 'failed';
  } catch (e) {
    return e instanceof Error && (e.name === 'TimeoutError' || e.name === 'AbortError') ? 'timeout' : 'down';
  }
}

/** One watch tile (JSON) from its 256 px source tile; qx, qy: which quarter (0 or 1). */
export async function convertQuarter(png: Uint8Array, qx: number, qy: number): Promise<string> {
  const img = await decodePng(png);
  if (img.width !== 256 || img.height !== 256) throw new Error(`source tile is ${img.width}x${img.height}`);
  const bits = lines(img, qx * TILE, qy * TILE, TILE, TILE);
  return tileJson(bits, TILE, 0, 0, TILE);
}

export async function tileResponse(
  z: number,
  x: number,
  y: number,
  ctx: { waitUntil(p: Promise<unknown>): void },
  useCache = true,
  origin?: TileOrigin,
  rot = 0,
  rotN = 1,
): Promise<Response> {
  if (!Number.isInteger(z) || !Number.isInteger(x) || !Number.isInteger(y) || z < 1 || z > ZOOM_MAX) {
    return jsonResponse('{"error":"bad tile"}', 400);
  }
  if (!Number.isInteger(rot) || !Number.isInteger(rotN) || rotN < 1 || rotN > 64 || rot < 0 || rot >= rotN) {
    return jsonResponse('{"error":"bad rotation"}', 400);
  }
  [rot, rotN] = rot ? reduceRotation(rot, rotN) : [0, 1];
  const max = 2 ** (z + 1); // 128 px tiles across the world at zoom z
  // a rotated grid reaches up to sqrt(2) times as far, on both sides of 0
  if (rot ? Math.abs(x) > 2 * max || Math.abs(y) > 2 * max : x < 0 || y < 0 || x >= max || y >= max) {
    return jsonResponse('{"error":"bad tile"}', 400);
  }
  const key = cacheKey(z, x, y, rot, rotN);
  const cache = (caches as unknown as { default: Cache }).default;
  const hit = useCache ? await cache.match(key) : undefined;
  if (hit) return hit;

  const remote = await fromOrigin(origin, z, x, y, rot, rotN);
  if (remote.startsWith('{')) {
    if (useCache) ctx.waitUntil(cache.put(key, jsonResponse(remote)));
    return jsonResponse(remote, 200, 'origin');
  }
  // turning the source needs up to nine source tiles: too much CPU for the Worker, only the origin does it.
  // 503 only when the origin is down (the watch then goes north up for a while); a slow or failed tile is
  // just tried again
  if (rot) {
    if (remote === 'timeout') return jsonResponse('{"error":"tile origin too slow"}', 504);
    if (remote === 'failed') return jsonResponse('{"error":"tile origin failed"}', 502);
    return jsonResponse('{"error":"rotated tiles need the tile origin"}', 503);
  }
  const upstream = await fetch(SOURCE(z, x >> 1, y >> 1), {
    headers: { 'User-Agent': UA },
    cf: { cacheEverything: true, cacheTtl: 2592000 },
  } as RequestInit);
  if (upstream.status === 404) return jsonResponse('{"error":"no tile"}', 404);
  if (!upstream.ok) return jsonResponse(`{"error":"source ${upstream.status}"}`, 502);
  const body = await convertQuarter(new Uint8Array(await upstream.arrayBuffer()), x & 1, y & 1);
  if (useCache) ctx.waitUntil(cache.put(cacheKey(z, x, y), jsonResponse(body)));
  return jsonResponse(body, 200, 'worker');
}

/** A tile response in the cut format (f=c: {"t": [CUT_N strings]}, fontcode.ts cutRows); errors as they are. The
 * cache and the origin keep the old format: cutting a ~2 KB tile costs well under a millisecond. */
export async function cutResponse(res: Response): Promise<Response> {
  if (res.status !== 200) return res;
  const d = JSON.parse(await res.text()) as { t: string; n: number[] };
  return new Response(JSON.stringify({ t: cutRows(d.t, d.n) }), { status: 200, headers: new Headers(res.headers) });
}
