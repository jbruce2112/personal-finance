import type { FastifyInstance } from 'fastify';
import Papa from 'papaparse';
import { getSetting, setSetting, type Db } from './db.js';
import { body, HttpError } from './http.js';
import { today } from './import/values.js';

/** One area's index: each quarter counted as year × 4 + (quarter − 1), with its level, oldest first. */
export type HousePoints = [quarter: number, level: number][];
export interface HouseArea { code: string; name: string; points: HousePoints }
export type HouseSource = () => Promise<HouseArea[]>;

const URL = 'https://www.fhfa.gov/hpi/download/quarterly_datasets/hpi_at_metro.csv';

/** The whole file, every metro area in the country, so the request doesn't say which one is wanted. */
export const fhfa: HouseSource = async () => {
  const res = await fetch(URL, { signal: AbortSignal.timeout(60_000) });
  if (!res.ok) throw new Error(`fhfa.gov answered ${res.status}`);
  return parseHouse(await res.text());
};

/** Rows are name, area code, year, quarter, level, error, without a header. A quarter without a level has "-". */
export function parseHouse(text: string): HouseArea[] {
  const areas = new Map<string, HouseArea>();
  for (const [name, code, year, quarter, level] of Papa.parse<string[]>(text, { skipEmptyLines: true }).data) {
    if (!/^\d{5}$/.test(code ?? '') || !/^\d{4}$/.test(year ?? '') || !/^[1-4]$/.test(quarter ?? '') || !(Number(level) > 0)) continue;
    let a = areas.get(code);
    if (!a) areas.set(code, a = { code, name: name.trim(), points: [] });
    a.points.push([+year * 4 + +quarter - 1, Number(level)]);
  }
  for (const a of areas.values()) a.points.sort((x, y) => x[0] - y[0]);
  return [...areas.values()];
}

/** A quarter's level stands for its middle. */
export const midQuarter = (q: number) => `${Math.floor(q / 4)}-${['02', '05', '08', '11'][q % 4]}-15`;
export const quarterName = (q: number) => `Q${(q % 4) + 1} ${Math.floor(q / 4)}`;

/**
 * The level on a day, on a straight line between quarters. After the newest quarter it stays put, so a value
 * entered since then starts to move once a newer quarter is out.
 */
export function levelOn(points: HousePoints, d: string): number {
  const t = Date.parse(d);
  let lo = 0, hi = points.length;
  while (lo < hi) { const m = (lo + hi) >> 1; if (Date.parse(midQuarter(points[m][0])) <= t) lo = m + 1; else hi = m; }
  if (!lo) return points[0][1];
  if (lo === points.length) return points[lo - 1][1];
  const [a, b] = [points[lo - 1], points[lo]], from = Date.parse(midQuarter(a[0])), to = Date.parse(midQuarter(b[0]));
  return a[1] + ((b[1] - a[1]) * (t - from)) / (to - from);
}

/** `checked`: the day the file last came through. `error`: why the latest try didn't. */
interface Status { checked: string | null; error: string | null }
export const houseStatus = (db: Db) => getSetting<Status>(db, 'housePrices', { checked: null, error: null });

export async function refreshHouse(db: Db, source: HouseSource = fhfa): Promise<void> {
  try {
    const areas = await source();
    if (!areas.length) throw new Error('The file from fhfa.gov couldn’t be read');
    db.transaction(() => {
      // A cut-off file can't take quarters away again. An area someone follows stays when a new file leaves it out, so the value can't jump back.
      db.prepare("DELETE FROM house_areas WHERE code NOT IN (SELECT area FROM accounts WHERE area IS NOT NULL)").run();
      const put = db.prepare("INSERT INTO house_areas VALUES (?, ?, ?) ON CONFLICT(code) DO UPDATE SET name = excluded.name, points = excluded.points WHERE json_extract(excluded.points, '$[#-1][0]') >= json_extract(points, '$[#-1][0]')");
      for (const a of areas) put.run(a.code, a.name, JSON.stringify(a.points));
      setSetting(db, 'housePrices', { checked: today(), error: null });
    })();
  } catch (e) {
    const error = (e as Error).name === 'TimeoutError' ? 'fhfa.gov took too long to answer' : (e as Error).message === 'fetch failed' ? 'fhfa.gov can’t be reached' : (e as Error).message;
    setSetting(db, 'housePrices', { ...houseStatus(db), error });
    throw new HttpError(424, `Couldn’t get the house price index: ${error}.`);
  }
}

/** What an account page shows about the index its value follows. */
export function followed(db: Db, area: string | null) {
  const a = area ? db.prepare('SELECT code, name, points FROM house_areas WHERE code = ?').get(area) as { code: string; name: string; points: string } | undefined : undefined;
  return a ? { code: a.code, name: a.name, through: quarterName((JSON.parse(a.points) as HousePoints).at(-1)![0]), error: houseStatus(db).error } : null;
}

const WEEK = 7 * 864e5;

export function houseRoutes(app: FastifyInstance, db: Db, source?: HouseSource) {
  let running: Promise<void> | null = null;
  const refresh = () => (running ??= refreshHouse(db, source).finally(() => { running = null; }));
  const list = () => ({ areas: db.prepare('SELECT code, name FROM house_areas ORDER BY name').all() });

  app.get('/api/house-areas', async () => list());
  app.post('/api/house-areas/refresh', async () => { await refresh(); return list(); });
  app.put('/api/accounts/:id/area', body({ area: { type: ['string', 'null'], maxLength: 10 } }, ['area']), async (req) => {
    const id = Number((req.params as any).id), { area } = req.body as { area: string | null };
    const a = db.prepare('SELECT kind FROM accounts WHERE id = ?').get(id) as { kind: string } | undefined;
    if (!a) throw new HttpError(404, 'That account no longer exists.');
    if (area !== null && a.kind !== 'property') throw new HttpError(400, 'Only a home or property can follow house prices.');
    if (area !== null && !db.prepare('SELECT 1 FROM house_areas WHERE code = ?').get(area)) throw new HttpError(400, 'Choose an area from the list.');
    db.prepare('UPDATE accounts SET area = ? WHERE id = ?').run(area, id);
    return { ok: true };
  });

  /** Nothing is fetched unless an open account follows an area. New figures come out four times a year. */
  app.decorate('refreshHouseIfDue', async () => {
    if (!db.prepare("SELECT 1 FROM accounts WHERE area IS NOT NULL AND kind = 'property' AND closed = 0").get()) return;
    const { checked, error } = houseStatus(db);
    if (error || !checked || Date.now() - Date.parse(checked) > WEEK) await refresh();
  });
}
