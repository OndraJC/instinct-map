import { Hono, type Context } from 'hono';
import { createRemoteJWKSet, jwtVerify, type JWTPayload, type JWTVerifyGetKey } from 'jose';
import { validateWatchPayload, type WatchPayload } from './route/watchFormat';
import { instinctRoute } from './instinct/route';
import { ROT_N } from './instinct/rotation';
import { cutResponse, tileResponse } from './instinct/tile';

export interface Env {
  DB: D1Database;
  ASSETS: Fetcher;
  /** Cloudflare Zero Trust team name: <team>.cloudflareaccess.com */
  ACCESS_TEAM_DOMAIN: string;
  /** Application Audience (AUD) tag of the Access application in front of this Worker */
  ACCESS_AUD: string;
  /** "1" only in local dev (.dev.vars) - skips the Access JWT check */
  DEV_NO_AUTH?: string;
  /** Instinct tile origin (../tile-origin), e.g. https://tiles-origin.example.com; empty = none */
  TILE_ORIGIN?: string;
  /** secret: X-Tile-Key for the tile origin */
  TILE_ORIGIN_KEY?: string;
}

interface Identity {
  /** a person logged in through Access (web manager) vs a service token (the watch) */
  human: boolean;
}

type AppContext = Context<{ Bindings: Env; Variables: { identity: Identity } }>;

const app = new Hono<{ Bindings: Env; Variables: { identity: Identity } }>();

// how long after the web manager was last used the watch is told to poll quickly
const UI_ACTIVE_WINDOW_MS = 15 * 60 * 1000;
const POLL_FAST_S = 60;
const POLL_SLOW_S = 20 * 60;
// write the watch check-in at most this often (D1 free tier: 100k writes/day)
const WATCH_SEEN_WRITE_MS = 5 * 60 * 1000;
const UI_SEEN_WRITE_MS = 60 * 1000;
// D1 max blob size is ~2MB
const MAX_GPX_BYTES = 1_900_000;

// ---- Auth -----------------------------------------------------------------

const jwksCache = new Map<string, JWTVerifyGetKey>();

function getJwks(teamDomain: string): JWTVerifyGetKey {
  const url = `https://${teamDomain}.cloudflareaccess.com/cdn-cgi/access/certs`;
  let jwks = jwksCache.get(url);
  if (!jwks) {
    jwks = createRemoteJWKSet(new URL(url));
    jwksCache.set(url, jwks);
  }
  return jwks;
}

/** Cloudflare Access sits in front of the whole hostname; this is defence in depth. */
async function identify(req: Request, env: Env): Promise<Identity | null> {
  if (env.DEV_NO_AUTH === '1') return { human: true };
  // not configured: nothing gets in
  if (!env.ACCESS_TEAM_DOMAIN || !env.ACCESS_AUD) return null;
  const jwt = req.headers.get('Cf-Access-Jwt-Assertion');
  if (!jwt) return null;
  try {
    const { payload } = await jwtVerify(jwt, getJwks(env.ACCESS_TEAM_DOMAIN), {
      issuer: `https://${env.ACCESS_TEAM_DOMAIN}.cloudflareaccess.com`,
      audience: env.ACCESS_AUD,
    });
    // service tokens carry common_name (the client id) and no (or an empty) email
    const claims = payload as JWTPayload & { email?: unknown; common_name?: unknown };
    return { human: typeof claims.email === 'string' && claims.email !== '' && !claims.common_name };
  } catch {
    return null;
  }
}

app.use('*', async (c, next) => {
  const identity = await identify(c.req.raw, c.env);
  if (!identity) return c.json({ error: 'unauthorized' }, 401);
  // a service token (the watch, the tile origin's warmer) may only use the watch endpoints
  if (!identity.human && !c.req.path.startsWith('/api/watch/')) {
    return c.json({ error: 'forbidden' }, 403);
  }
  c.set('identity', identity);
  await next();
});

// ---- State ----------------------------------------------------------------

async function getState(db: D1Database): Promise<Record<string, string>> {
  const { results } = await db.prepare('SELECT key, value FROM state').all<{ key: string; value: string }>();
  return Object.fromEntries(results.map((r) => [r.key, r.value]));
}

function setStateStmt(db: D1Database, key: string, value: string): D1PreparedStatement {
  return db
    .prepare('INSERT INTO state (key, value) VALUES (?1, ?2) ON CONFLICT(key) DO UPDATE SET value = ?2')
    .bind(key, value);
}

/** The watch compares this string with what it has; any change triggers a download. */
function bumpVersionStmts(db: D1Database, state: Record<string, string>): D1PreparedStatement[] {
  const next = (parseInt(state.active_version ?? '0', 10) || 0) + 1;
  return [setStateStmt(db, 'active_version', String(next))];
}

/** The route version the watch holds when it is up to date: "" = no route. */
function watchVersion(state: Record<string, string>): string {
  return state.active_route_id ? (state.active_version ?? '0') : '';
}

/** Remember when the web manager was last used, so the watch polls fast while routes are edited. */
async function touchUi(c: AppContext, state: Record<string, string>): Promise<void> {
  const now = Date.now();
  if (now - (parseInt(state.last_ui_at ?? '0', 10) || 0) > UI_SEEN_WRITE_MS) {
    await setStateStmt(c.env.DB, 'last_ui_at', String(now)).run();
  }
}

// ---- Watch (the Instinct 2 app, ../watch) -------------------------------------
// The active route in the app's compact format, and its 1-bit map tiles.

app.get('/api/watch/i2/route', async (c) => {
  const db = c.env.DB;
  const state = await getState(db);
  const have = c.req.query('have') ?? '';
  const rnHave = c.req.query('rn');
  const version = watchVersion(state);
  const now = Date.now();
  const lastUi = parseInt(state.last_ui_at ?? '0', 10) || 0;
  // c: seconds until the next check, short while the web manager is in use
  const next = now - lastUi < UI_ACTIVE_WINDOW_MS ? POLL_FAST_S : POLL_SLOW_S;

  // the watch's check-in, for the web manager's status. Only requests with rn count: the watch app always
  // sends it, the tile origin's warmer (which reads this endpoint too) does not
  const lastSeen = parseInt(state.watch_seen_at ?? '0', 10) || 0;
  if (rnHave !== undefined && (now - lastSeen > WATCH_SEEN_WRITE_MS || state.watch_version !== have)) {
    // what the watch had when it asked; it holds the current version after this response
    await db.batch([setStateStmt(db, 'watch_seen_at', String(now)), setStateStmt(db, 'watch_version', have)]);
  }

  const reply = (body: Record<string, unknown>) => c.json(body, 200, { 'Cache-Control': 'no-store' });
  if (version === '') return reply({ v: '', c: next });
  // rn: the rotation steps the watch asks for, 16 (ROT_N, also without rn) or 8; a watch holding a plan of other
  // steps gets the route again
  const rn = rnHave === '8' ? 8 : ROT_N;
  if (have === version && (rnHave === undefined || rnHave === String(rn))) return reply({ v: version, c: next });
  const row = await db
    .prepare('SELECT name, payload FROM routes WHERE id = ?1')
    .bind(state.active_route_id)
    .first<{ name: string; payload: string }>();
  if (!row) return reply({ v: '', c: next });
  // the route-up plan with its ramps (a point added at each step), at most MAX_POINTS points in all
  const { p, rr } = instinctRoute(JSON.parse(row.payload) as WatchPayload, undefined, undefined, rn);
  return reply({ v: version, n: row.name.slice(0, 40), p, rn, rr, c: next });
});

// f=c: the rows cut on the server (the watch app since the cut format); without f the old format
app.get('/api/watch/i2/tile', async (c) => {
  const res = await tileResponse(
    Number(c.req.query('z')),
    Number(c.req.query('x')),
    Number(c.req.query('y')),
    c.executionCtx,
    true,
    { url: (c.env.TILE_ORIGIN ?? '').replace(/\/+$/, ''), key: c.env.TILE_ORIGIN_KEY ?? '' },
    Number(c.req.query('r') ?? 0),
    Number(c.req.query('rn') ?? 1),
  );
  return c.req.query('f') === 'c' ? cutResponse(res) : res;
});

// ---- Routes (web manager) ---------------------------------------------------

interface RouteMeta {
  name: string;
  distanceM: number;
  ascentM: number;
  options: Record<string, unknown>;
  payload: WatchPayload;
}

function parseMeta(raw: unknown): RouteMeta {
  const m = raw as Partial<RouteMeta> | null;
  if (!m || typeof m.name !== 'string' || !m.name.trim()) throw new Error('name is required');
  if (typeof m.distanceM !== 'number' || typeof m.ascentM !== 'number') throw new Error('stats are required');
  return {
    name: m.name.trim().slice(0, 64),
    distanceM: m.distanceM,
    ascentM: m.ascentM,
    options: typeof m.options === 'object' && m.options ? m.options : {},
    payload: validateWatchPayload(m.payload),
  };
}

const ROUTE_COLUMNS =
  'id, name, created_at AS createdAt, distance_m AS distanceM, ascent_m AS ascentM, point_count AS pointCount, turn_count AS turnCount, options';

app.get('/api/routes', async (c) => {
  const state = await getState(c.env.DB);
  await touchUi(c, state);
  const { results } = await c.env.DB.prepare(`SELECT ${ROUTE_COLUMNS} FROM routes ORDER BY created_at DESC`).all<
    Record<string, unknown> & { options: string }
  >();
  return c.json({
    activeId: state.active_route_id ?? null,
    routes: results.map((r) => ({ ...r, options: JSON.parse(r.options) })),
  });
});

app.post('/api/routes', async (c) => {
  const form = await c.req.formData();
  const gpx = form.get('gpx');
  let meta: RouteMeta;
  try {
    meta = parseMeta(JSON.parse(String(form.get('meta'))));
  } catch (e) {
    return c.json({ error: (e as Error).message }, 400);
  }
  if (!(gpx instanceof File) || gpx.size === 0) return c.json({ error: 'gpx file is required' }, 400);
  if (gpx.size > MAX_GPX_BYTES) return c.json({ error: 'compressed GPX is too large' }, 413);

  const id = crypto.randomUUID();
  await c.env.DB.prepare(
    'INSERT INTO routes (id, name, created_at, distance_m, ascent_m, point_count, turn_count, options, gpx, payload) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)',
  )
    .bind(
      id,
      meta.name,
      Date.now(),
      meta.distanceM,
      meta.ascentM,
      meta.payload.c.length / 3,
      meta.payload.d.length,
      JSON.stringify(meta.options),
      new Uint8Array(await gpx.arrayBuffer()),
      JSON.stringify(meta.payload),
    )
    .run();
  return c.json({ id }, 201);
});

app.get('/api/routes/:id', async (c) => {
  const row = await c.env.DB.prepare(`SELECT ${ROUTE_COLUMNS}, payload FROM routes WHERE id = ?1`)
    .bind(c.req.param('id'))
    .first<Record<string, unknown> & { options: string; payload: string }>();
  if (!row) return c.json({ error: 'not found' }, 404);
  return c.json({ ...row, options: JSON.parse(row.options), payload: JSON.parse(row.payload) });
});

/** Original GPX, gzip compressed (the browser decompresses with DecompressionStream). */
app.get('/api/routes/:id/gpx', async (c) => {
  const row = await c.env.DB.prepare('SELECT gpx FROM routes WHERE id = ?1')
    .bind(c.req.param('id'))
    .first<{ gpx: ArrayBuffer | number[] }>();
  if (!row) return c.json({ error: 'not found' }, 404);
  const bytes = row.gpx instanceof ArrayBuffer ? new Uint8Array(row.gpx) : Uint8Array.from(row.gpx);
  return new Response(bytes, {
    headers: { 'Content-Type': 'application/octet-stream', 'Cache-Control': 'private, max-age=3600' },
  });
});

/** Rename and/or replace the processed data (reverse, waypoint turns - reprocessed in the browser). */
app.put('/api/routes/:id', async (c) => {
  const id = c.req.param('id');
  let meta: RouteMeta;
  try {
    meta = parseMeta(await c.req.json());
  } catch (e) {
    return c.json({ error: (e as Error).message }, 400);
  }
  const db = c.env.DB;
  const state = await getState(db);
  const stmts = [
    db
      .prepare(
        'UPDATE routes SET name = ?2, distance_m = ?3, ascent_m = ?4, point_count = ?5, turn_count = ?6, options = ?7, payload = ?8 WHERE id = ?1',
      )
      .bind(
        id,
        meta.name,
        meta.distanceM,
        meta.ascentM,
        meta.payload.c.length / 3,
        meta.payload.d.length,
        JSON.stringify(meta.options),
        JSON.stringify(meta.payload),
      ),
  ];
  if (state.active_route_id === id) stmts.push(...bumpVersionStmts(db, state));
  const [result] = await db.batch(stmts);
  if (!result.meta.changes) return c.json({ error: 'not found' }, 404);
  return c.json({ ok: true });
});

app.delete('/api/routes/:id', async (c) => {
  const id = c.req.param('id');
  const db = c.env.DB;
  const state = await getState(db);
  const stmts = [db.prepare('DELETE FROM routes WHERE id = ?1').bind(id)];
  if (state.active_route_id === id) {
    stmts.push(db.prepare("DELETE FROM state WHERE key = 'active_route_id'"), ...bumpVersionStmts(db, state));
  }
  await db.batch(stmts);
  return c.json({ ok: true });
});

app.put('/api/active', async (c) => {
  const body = (await c.req.json().catch(() => null)) as { id?: string | null } | null;
  const id = body?.id ?? null;
  const db = c.env.DB;
  const state = await getState(db);
  if (id !== null) {
    const exists = await db.prepare('SELECT 1 FROM routes WHERE id = ?1').bind(id).first();
    if (!exists) return c.json({ error: 'not found' }, 404);
  }
  if ((state.active_route_id ?? null) === id) return c.json({ ok: true });
  await db.batch([
    id === null
      ? db.prepare("DELETE FROM state WHERE key = 'active_route_id'")
      : setStateStmt(db, 'active_route_id', id),
    ...bumpVersionStmts(db, state),
    setStateStmt(db, 'last_ui_at', String(Date.now())),
  ]);
  return c.json({ ok: true });
});

/** The active route's version and the one the watch had at its last check-in ("" = no route). */
app.get('/api/status', async (c) => {
  const state = await getState(c.env.DB);
  await touchUi(c, state);
  return c.json({
    activeId: state.active_route_id ?? null,
    version: watchVersion(state),
    watch: {
      seenAt: state.watch_seen_at ? parseInt(state.watch_seen_at, 10) : null,
      version: state.watch_version ?? null,
    },
  });
});

app.notFound((c) => c.json({ error: 'not found' }, 404));

export default app;
