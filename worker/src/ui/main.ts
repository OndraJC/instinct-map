// Web manager for InstinctMap: upload GPX files, preview them, pick the route the watch fetches.
// GPX processing runs here in the browser (same code as the tests), the Worker only stores it.
import type * as Leaflet from 'leaflet';
import type { Point } from '../route/geo';
import { DEFAULT_OPTIONS, processGpx, type ProcessOptions, type ProcessedRoute } from '../route/process';

declare const L: typeof Leaflet;

interface RouteRow {
  id: string;
  name: string;
  createdAt: number;
  distanceM: number;
  ascentM: number;
  pointCount: number;
  turnCount: number;
  options: Partial<ProcessOptions>;
}

interface Status {
  activeId: string | null;
  /** the version the watch holds when it is up to date, "" = no route */
  version: string;
  watch: {
    seenAt: number | null;
    version: string | null;
  };
}

const $ = <T = HTMLElement>(id: string) => document.getElementById(id) as unknown as T;

let routes: RouteRow[] = [];
let activeId: string | null = null;
let selectedId: string | null = null;
const gpxCache = new Map<string, string>();

// ---- API ------------------------------------------------------------------

async function api<T>(path: string, init?: RequestInit): Promise<T> {
  const res = await fetch(path, { credentials: 'same-origin', ...init });
  const type = res.headers.get('Content-Type') ?? '';
  if (res.redirected || !type.includes('application/json')) {
    // the Access session expired: a full reload goes through the login page
    location.reload();
    throw new Error('session expired');
  }
  const body = await res.json();
  if (!res.ok) throw new Error((body as { error?: string }).error ?? `HTTP ${res.status}`);
  return body as T;
}

async function gzip(text: string): Promise<Blob> {
  const stream = new Blob([text]).stream().pipeThrough(new CompressionStream('gzip'));
  return new Response(stream).blob();
}

async function gunzip(data: ArrayBuffer): Promise<string> {
  const stream = new Blob([data]).stream().pipeThrough(new DecompressionStream('gzip'));
  return new Response(stream).text();
}

async function loadGpx(id: string): Promise<string> {
  const cached = gpxCache.get(id);
  if (cached) return cached;
  const res = await fetch(`/api/routes/${id}/gpx`, { credentials: 'same-origin' });
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  const xml = await gunzip(await res.arrayBuffer());
  gpxCache.set(id, xml);
  return xml;
}

function meta(r: ProcessedRoute, name: string, options: ProcessOptions) {
  return {
    name,
    distanceM: r.distanceM,
    ascentM: r.ascentM,
    options: { reversed: options.reversed, waypointsAsTurns: options.waypointsAsTurns },
    payload: r.payload,
  };
}

function optionsOf(row: RouteRow): ProcessOptions {
  return { ...DEFAULT_OPTIONS, ...row.options };
}

// ---- Formatting -------------------------------------------------------------

const km = (m: number) => `${(m / 1000).toFixed(m < 10_000 ? 2 : 1)} km`;
const meters = (m: number) => `${Math.round(m)} m`;

function ago(ms: number): string {
  const s = Math.max(0, Math.round((Date.now() - ms) / 1000));
  if (s < 60) return 'just now';
  const m = Math.round(s / 60);
  if (m < 60) return `${m} min ago`;
  const h = Math.round(m / 60);
  if (h < 48) return `${h} h ago`;
  return `${Math.round(h / 24)} days ago`;
}

function escapeHtml(s: string): string {
  return s.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
}

// ---- Map ------------------------------------------------------------------

const map = L.map('map', { zoomControl: true }).setView([49.8, 15.5], 7);
// OpenTopoMap, loaded by the browser directly (the same map the watch's tiles are converted from)
L.tileLayer('https://{s}.tile.opentopomap.org/{z}/{x}/{y}.png', {
  minZoom: 3,
  maxZoom: 17,
  attribution:
    'Map data: &copy; <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener">OpenStreetMap</a> contributors, ' +
    '<a href="http://viewfinderpanoramas.org" target="_blank" rel="noopener">SRTM</a> | Map style: &copy; ' +
    '<a href="https://opentopomap.org" target="_blank" rel="noopener">OpenTopoMap</a> ' +
    '(<a href="https://creativecommons.org/licenses/by-sa/3.0/" target="_blank" rel="noopener">CC-BY-SA</a>)',
}).addTo(map);

const layers = L.layerGroup().addTo(map);

function cssVar(name: string): string {
  return getComputedStyle(document.documentElement).getPropertyValue(name).trim();
}

const latLng = (p: Point): [number, number] => [p.lat, p.lon];

function drawRoute(r: ProcessedRoute, fit: boolean): void {
  layers.clearLayers();
  const original = L.polyline(r.original.map(latLng), { color: cssVar('--track'), weight: 2, opacity: 0.8 });
  const watch = L.polyline(r.points.map(latLng), { color: cssVar('--watch'), weight: 5, opacity: 0.6 });
  layers.addLayer(original).addLayer(watch);

  for (const t of r.turns) {
    const p = r.points[t.index];
    const side = t.angleDeg < 0 ? 'left' : 'right';
    layers.addLayer(
      L.circleMarker(latLng(p), { radius: 5, color: cssVar('--turn'), fillOpacity: 0.9, weight: 2 }).bindTooltip(
        `${side} ${Math.abs(Math.round(t.angleDeg))}°`,
      ),
    );
  }
  const start = r.points[0];
  const end = r.points[r.points.length - 1];
  layers.addLayer(
    L.circleMarker(latLng(end), { radius: 8, color: '#c92a2a', fillColor: '#ffffff', fillOpacity: 1, weight: 3 }).bindTooltip('Finish'),
  );
  layers.addLayer(
    L.circleMarker(latLng(start), { radius: 8, color: '#2b8a3e', fillColor: '#2b8a3e', fillOpacity: 1, weight: 3 }).bindTooltip('Start'),
  );
  if (fit) map.fitBounds(original.getBounds(), { padding: [24, 24] });
}

// ---- Rendering --------------------------------------------------------------

function renderList(): void {
  const list = $('routes');
  list.innerHTML = '';
  $('empty').hidden = routes.length > 0;

  // explicit "nothing on the watch" choice
  const noneItem = document.createElement('li');
  const none = document.createElement('button');
  none.className = 'route none';
  none.innerHTML =
    '<span class="route-name">No route on watch</span>' +
    (activeId === null ? '<span class="badge">On watch</span>' : '<span></span>') +
    '<span class="route-meta">Only your track and the map are shown</span>';
  none.addEventListener('click', guard(() => setActive(null)));
  noneItem.appendChild(none);
  list.appendChild(noneItem);

  for (const r of routes) {
    const li = document.createElement('li');
    const button = document.createElement('button');
    button.className = 'route';
    button.setAttribute('aria-current', String(r.id === selectedId));
    button.innerHTML =
      `<span class="route-name">${escapeHtml(r.name)}</span>` +
      (r.id === activeId ? '<span class="badge">On watch</span>' : '<span></span>') +
      `<span class="route-meta">${km(r.distanceM)} · ↑ ${meters(r.ascentM)} · ${new Date(r.createdAt).toLocaleDateString()}</span>`;
    button.addEventListener('click', () => void select(r.id));
    li.appendChild(button);
    list.appendChild(li);
  }
}

function renderDetails(processed?: ProcessedRoute): void {
  const row = routes.find((r) => r.id === selectedId);
  $('details').hidden = !row;
  if (!row) return;
  $<HTMLInputElement>('name').value = row.name;
  $<HTMLInputElement>('reversed').checked = !!row.options.reversed;
  $<HTMLInputElement>('waypointsAsTurns').checked = !!row.options.waypointsAsTurns;
  const stats: Array<[string, string]> = [
    ['Distance', km(row.distanceM)],
    ['Ascent', meters(row.ascentM)],
    ['Points', String(processed?.points.length ?? row.pointCount)],
    ['Turns', String(processed?.turns.length ?? row.turnCount)],
  ];
  $('stats').innerHTML = stats.map(([k, v]) => `<div><dt>${k}</dt><dd>${v}</dd></div>`).join('');
  const activate = $<HTMLButtonElement>('activate');
  activate.textContent = row.id === activeId ? 'Remove from watch' : 'Send to watch';
  activate.classList.toggle('primary', row.id !== activeId);
}

function renderStatus(s: Status): void {
  const el = $('sync');
  el.classList.remove('ok', 'pending');
  if (!s.watch.seenAt) {
    el.textContent = 'Watch has not checked in yet';
    return;
  }
  const seen = ago(s.watch.seenAt);
  if (s.watch.version === s.version) {
    el.classList.add('ok');
    el.textContent = s.activeId ? `Watch up to date · ${seen}` : `Watch has no route · ${seen}`;
  } else {
    el.classList.add('pending');
    el.textContent = `Waiting for watch · last check ${seen}`;
  }
}

function notice(message: string | null): void {
  const el = $('uploadStatus');
  el.hidden = !message;
  el.textContent = message ?? '';
}

// ---- Actions ----------------------------------------------------------------

async function refresh(): Promise<void> {
  const data = await api<{ activeId: string | null; routes: RouteRow[] }>('/api/routes');
  routes = data.routes;
  activeId = data.activeId;
  if (selectedId && !routes.some((r) => r.id === selectedId)) selectedId = null;
  renderList();
  renderDetails();
}

async function refreshStatus(): Promise<void> {
  try {
    renderStatus(await api<Status>('/api/status'));
  } catch {
    // shown again on the next tick
  }
}

async function select(id: string, fit = true): Promise<void> {
  selectedId = id;
  renderList();
  renderDetails();
  const row = routes.find((r) => r.id === id);
  if (!row) return;
  try {
    const processed = processGpx(await loadGpx(id), row.name, optionsOf(row));
    if (selectedId !== id) return;
    drawRoute(processed, fit);
    renderDetails(processed);
  } catch (e) {
    notice(`Could not load ${row.name}: ${(e as Error).message}`);
  }
}

async function upload(files: FileList | File[]): Promise<void> {
  const errors: string[] = [];
  let lastId: string | null = null;
  for (const file of Array.from(files)) {
    notice(`Uploading ${file.name}…`);
    try {
      const xml = await file.text();
      const fallbackName = file.name.replace(/\.gpx$/i, '');
      const processed = processGpx(xml, fallbackName, DEFAULT_OPTIONS);
      const form = new FormData();
      form.append('meta', JSON.stringify(meta(processed, processed.name, DEFAULT_OPTIONS)));
      form.append('gpx', await gzip(xml), `${fallbackName}.gpx.gz`);
      const { id } = await api<{ id: string }>('/api/routes', { method: 'POST', body: form });
      gpxCache.set(id, xml);
      lastId = id;
    } catch (e) {
      errors.push(`${file.name}: ${(e as Error).message}`);
    }
  }
  notice(errors.length ? errors.join('\n') : null);
  await refresh();
  if (lastId) await select(lastId);
}

/** Re-process the selected route with changed options and store the result. */
async function updateSelected(change: Partial<ProcessOptions> & { name?: string }): Promise<void> {
  const row = routes.find((r) => r.id === selectedId);
  if (!row) return;
  const { name = row.name, ...optionChange } = change;
  const options = { ...optionsOf(row), ...optionChange };
  const processed = processGpx(await loadGpx(row.id), name, options);
  await api(`/api/routes/${row.id}`, {
    method: 'PUT',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(meta(processed, name, options)),
  });
  await refresh();
  await select(row.id, false);
  void refreshStatus();
}

async function toggleActive(): Promise<void> {
  if (!selectedId) return;
  await setActive(selectedId === activeId ? null : selectedId);
}

async function setActive(id: string | null): Promise<void> {
  if (id === activeId) return;
  await api('/api/active', {
    method: 'PUT',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ id }),
  });
  await refresh();
  void refreshStatus();
}

async function remove(): Promise<void> {
  const row = routes.find((r) => r.id === selectedId);
  if (!row || !confirm(`Delete "${row.name}"?`)) return;
  await api(`/api/routes/${row.id}`, { method: 'DELETE' });
  gpxCache.delete(row.id);
  selectedId = null;
  layers.clearLayers();
  await refresh();
  void refreshStatus();
}

async function download(): Promise<void> {
  const row = routes.find((r) => r.id === selectedId);
  if (!row) return;
  const url = URL.createObjectURL(new Blob([await loadGpx(row.id)], { type: 'application/gpx+xml' }));
  const a = document.createElement('a');
  a.href = url;
  a.download = `${row.name.replace(/[\\/:*?"<>|]/g, '_')}.gpx`;
  a.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

function guard(fn: () => Promise<void>): () => void {
  return () => {
    fn().catch((e: Error) => notice(e.message));
  };
}

// ---- Wiring -----------------------------------------------------------------

const fileInput = $<HTMLInputElement>('file');
fileInput.addEventListener('change', () => {
  if (fileInput.files?.length) void upload(fileInput.files).finally(() => (fileInput.value = ''));
});

const dropzone = $('dropzone');
for (const type of ['dragenter', 'dragover']) {
  window.addEventListener(type, (e) => {
    e.preventDefault();
    dropzone.classList.add('drag');
  });
}
window.addEventListener('dragleave', (e) => {
  if (!e.relatedTarget) dropzone.classList.remove('drag');
});
window.addEventListener('drop', (e) => {
  e.preventDefault();
  dropzone.classList.remove('drag');
  if (e.dataTransfer?.files.length) void upload(e.dataTransfer.files);
});

const nameInput = $<HTMLInputElement>('name');
nameInput.addEventListener('change', guard(() => updateSelected({ name: nameInput.value.trim() || 'Route' })));
nameInput.addEventListener('keydown', (e) => {
  if (e.key === 'Enter') nameInput.blur();
});
$<HTMLInputElement>('reversed').addEventListener(
  'change',
  guard(() => updateSelected({ reversed: $<HTMLInputElement>('reversed').checked })),
);
$<HTMLInputElement>('waypointsAsTurns').addEventListener(
  'change',
  guard(() => updateSelected({ waypointsAsTurns: $<HTMLInputElement>('waypointsAsTurns').checked })),
);
$('activate').addEventListener('click', guard(toggleActive));
$('delete').addEventListener('click', guard(remove));
$('download').addEventListener('click', guard(download));

void (async () => {
  try {
    await refresh();
    const initial = activeId ?? routes[0]?.id;
    if (initial) await select(initial);
  } catch (e) {
    notice((e as Error).message);
  }
  await refreshStatus();
  // the status pill shows when the watch picks up a change
  setInterval(() => {
    if (document.visibilityState === 'visible') void refreshStatus();
  }, 20_000);
})();
