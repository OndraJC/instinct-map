import { describe, expect, it } from 'vitest';
import app, { type Env } from '../src/index';
import { toRect } from '../src/route/geo';

// The Worker's routes against a fake D1: auth, the Instinct route endpoint (have / rn / polling hint) and the
// web manager's status.

function payload(): { c: number[]; d: number[] } {
  const c: number[] = [];
  for (let i = 0; i <= 40; i++) {
    const r = toRect({ lat: 50.08, lon: 14.42 + i * 0.0007, alt: 300 })!;
    c.push(r.x, r.y, r.alt);
  }
  return { c, d: [] };
}

function fakeDb(state: Record<string, string>): { db: D1Database; writes: string[] } {
  const writes: string[] = [];
  const stmt = (sql: string) => {
    const s = {
      bind: (...args: unknown[]) => {
        if (/^INSERT INTO state/.test(sql)) writes.push(`${args[0]}=${args[1]}`);
        return s;
      },
      run: async () => ({ meta: { changes: 1 } }),
      first: async () => (/SELECT name, payload/.test(sql) ? { name: 'Test route', payload: JSON.stringify(payload()) } : null),
      all: async () => ({ results: Object.entries(state).map(([key, value]) => ({ key, value })) }),
    };
    return s;
  };
  return { db: { prepare: stmt, batch: async () => [] } as unknown as D1Database, writes };
}

function env(state: Record<string, string>, extra: Partial<Env> = { DEV_NO_AUTH: '1' }): { env: Env; writes: string[] } {
  const { db, writes } = fakeDb(state);
  return { env: { DB: db, ACCESS_TEAM_DOMAIN: '', ACCESS_AUD: '', ...extra } as Env, writes };
}

const json = async (res: Response) => (await res.json()) as Record<string, unknown>;
const active = { active_route_id: 'r1', active_version: '7' };

describe('auth', () => {
  it('lets nothing in when Access is not configured (and DEV_NO_AUTH is not set)', async () => {
    const { env: e } = env(active, {});
    expect((await app.request('/api/routes', {}, e)).status).toBe(401);
    expect((await app.request('/api/watch/i2/route', {}, e)).status).toBe(401);
  });

  it('rejects a request without an Access JWT', async () => {
    const { env: e } = env(active, { ACCESS_TEAM_DOMAIN: 'team', ACCESS_AUD: 'aud' });
    expect((await app.request('/api/status', {}, e)).status).toBe(401);
  });
});

describe('Instinct route endpoint', () => {
  it('sends the route when the watch has another version', async () => {
    const body = await json(await app.request('/api/watch/i2/route?have=&rn=16', {}, env(active).env));
    expect(body).toMatchObject({ v: '7', n: 'Test route', rn: 16, c: 20 * 60 });
    expect((body.p as number[]).length % 2).toBe(0);
    expect((body.rr as number[]).slice(0, 2)).toEqual([0, 4]); // the route heads east
  });

  it('only the version when the watch is up to date; the route again when its plan has other steps', async () => {
    expect(await json(await app.request('/api/watch/i2/route?have=7&rn=16', {}, env(active).env))).toEqual({ v: '7', c: 1200 });
    expect(await json(await app.request('/api/watch/i2/route?have=7&rn=8', {}, env(active).env))).toEqual({ v: '7', c: 1200 });
    expect(await json(await app.request('/api/watch/i2/route?have=7', {}, env(active).env))).toEqual({ v: '7', c: 1200 });
    // steps other than 8 or 16: the route planned in 16
    expect(await json(await app.request('/api/watch/i2/route?have=7&rn=4', {}, env(active).env))).toMatchObject({ v: '7', rn: 16 });
    const r8 = await json(await app.request('/api/watch/i2/route?have=&rn=8', {}, env(active).env));
    expect(r8).toMatchObject({ v: '7', rn: 8 });
    expect((r8.rr as number[]).slice(0, 2)).toEqual([0, 2]);
  });

  it('no active route: v ""', async () => {
    expect(await json(await app.request('/api/watch/i2/route?have=7&rn=16', {}, env({}).env))).toEqual({ v: '', c: 1200 });
  });

  it('polls fast while the web manager is in use', async () => {
    const { env: e } = env({ ...active, last_ui_at: String(Date.now() - 60_000) });
    expect((await json(await app.request('/api/watch/i2/route?have=7&rn=16', {}, e))).c).toBe(60);
  });

  it('records the check-in of the watch (rn sent), not of the tile origin\'s warmer', async () => {
    const watch = env(active);
    await app.request('/api/watch/i2/route?have=6&rn=16', {}, watch.env);
    expect(watch.writes).toEqual([expect.stringMatching(/^watch_seen_at=\d+$/), 'watch_version=6']);
    const warmer = env(active);
    await app.request('/api/watch/i2/route?have=6', {}, warmer.env);
    expect(warmer.writes).toEqual([]);
  });
});

describe('status', () => {
  it('reports the active version and the watch\'s last check-in', async () => {
    const body = await json(
      await app.request('/api/status', {}, env({ ...active, watch_seen_at: '1000', watch_version: '7' }).env),
    );
    expect(body).toEqual({ activeId: 'r1', version: '7', watch: { seenAt: 1000, version: '7' } });
    expect((await json(await app.request('/api/status', {}, env({}).env))).version).toBe('');
  });
});

