import type { FastifyInstance } from 'fastify';
import { getSetting, setSetting, type Db } from './db.js';
import { getRates, linkedPlan, retirementSpending, savedPlans, setRates } from './figures.js';
import { body, HttpError } from './http.js';
import { today } from './import/values.js';
import { DEFAULT_GROWTH, defaultPlan, runPlan, type Goal, type Plan, type Start } from './projection.js';
import { allProjects } from './projects.js';
import { Valuer } from './valuation.js';

// The web app no longer has a Plan page. Saved plans and goals are kept, older iPhone apps still read them here, and Settings can export the plans.

interface Tracked { scenarioId: number; name: string; date: string; accounts: number; points: { date: string; net: number; investments: number }[] }

// ---- What a plan may contain ----
export const obj = (properties: Record<string, unknown>, required = Object.keys(properties)) => ({ type: 'object', additionalProperties: false, properties, required });
export const orNull = (s: Record<string, unknown>) => ({ anyOf: [{ type: 'null' }, s] });
export const num = (minimum: number, maximum: number) => ({ type: 'number', minimum, maximum });
const year = { type: 'integer', minimum: 1900, maximum: 2200 }, rate = num(-0.95, 5), share = num(0, 0.95), cents = num(0, 1e13), name = { type: 'string', minLength: 1, maxLength: 100, pattern: '\\S' };
const accountRule = { growth: rate, yearly: num(-1e13, 1e13) };
/** In the app a cost points at a project by id, and in a file by name. */
const planFields = (accounts: Record<string, unknown>, project: Record<string, unknown>) => obj({
  endYear: year, inflation: num(-0.05, 0.5), withdrawal: num(0.001, 0.5), accounts, raise: num(-0.5, 0.5), saveUntil: orNull(year), transferGrowth: rate,
  holdings: { type: 'array', maxItems: 50, items: obj({
    key: { type: 'string', maxLength: 200 }, growth: rate, tax: share,
    changes: { type: 'array', maxItems: 50, items: obj({ year, growth: rate, price: orNull(num(0, 1e9)) }) },
    sales: { type: 'array', maxItems: 50, items: obj({ from: year, to: orNull(year), unit: { type: 'string', enum: ['shares', 'dollars'] }, amount: num(0, 1e13), increase: num(-1e13, 1e13) }) },
  }) },
  spending: orNull(obj({ from: year, yearly: cents, tax: share, linked: { type: 'boolean' } }, ['from', 'yearly', 'tax'])),
  events: { type: 'array', maxItems: 200, items: obj({ year, label: { type: 'string', maxLength: 200 }, cents: num(-1e13, 1e13), ...project }, ['year', 'label', 'cents']) },
  drop: orNull(obj({ year, pct: share })),
});
const planSchema = planFields({ type: 'object', maxProperties: 500, additionalProperties: obj(accountRule, []) }, { projectId: { type: 'integer' } });
const planFile = { type: 'array', minItems: 1, maxItems: 50, items: obj({ name, plan: planFields({ type: 'array', maxItems: 500, items: obj({ name: { type: 'string', maxLength: 100 }, kind: { type: 'string' }, ...accountRule }, ['name']) }, { project: { type: 'string', maxLength: 200 } }) }) };

/** Today's balances and holdings, in the shape projections start from. */
export const startOf = (v: Valuer, d: string): Start => ({
  date: d,
  accounts: v.accounts.flatMap((l) => {
    const c = v.value(l, d);
    return c === null ? [] : [{ id: l.account.id, kind: l.account.kind, cents: c, holdings: (v.positions(l, d)?.rows ?? []).filter((p) => p.key !== 'CASH').map((p) => ({ key: p.key, quantity: p.quantity, cents: v.positionCents(p, d) })) }];
  }),
});

export function planRoutes(app: FastifyInstance, db: Db) {
  const goals = () => db.prepare('SELECT id, name, cents, basis, year, inflate, calc FROM goals ORDER BY id').all().map((g: any) => ({ ...g, calc: g.calc && JSON.parse(g.calc) })) as Goal[];
  const scenarios = () => savedPlans(db);
  const checkYears = (p: Plan) => {
    const y = +today().slice(0, 4);
    if (p.endYear < y || p.endYear > y + 80) throw new HttpError(400, `Choose a last year between ${y} and ${y + 80}.`);
    if (new Set(p.holdings.map((h) => h.key)).size < p.holdings.length) throw new HttpError(400, 'A holding is listed twice in this plan.');
    return linkedPlan(db)(p);
  };
  const need = (table: 'scenarios' | 'goals', id: unknown) => {
    const r = db.prepare(`SELECT id, name FROM ${table} WHERE id = ?`).get(Number(id)) as { id: number; name: string } | undefined;
    if (!r) throw new HttpError(404, table === 'goals' ? 'That goal no longer exists.' : 'That plan no longer exists.');
    return r;
  };

  app.get('/api/plan', async () => {
    const now = today(), v = new Valuer(db), start = startOf(v, now), gs = goals(), totals = v.totals(now), track = getSetting<Tracked | null>(db, 'track', null);
    const holdings = new Map<string, { key: string; label: string; quantity: number; cents: number }>();
    for (const l of v.accounts) for (const p of v.positions(l, now)?.rows ?? []) {
      if (p.key === 'CASH') continue;
      const h = holdings.get(p.key) ?? { key: p.key, label: p.symbol || p.name, quantity: 0, cents: 0 };
      h.quantity += p.quantity;
      h.cents += v.positionCents(p, now);
      holdings.set(p.key, h);
    }
    return {
      now: { date: now, net: totals.net, investments: totals.investments },
      history: v.changeDates('1900-01-01', now).map((d) => v.totals(d)).filter((t) => t.known).map((t) => ({ date: t.date, net: t.net, investments: t.investments })),
      accounts: v.accounts.filter((l) => !l.account.closed).map((l) => ({ id: l.account.id, name: l.account.name, kind: l.account.kind, cents: v.value(l, now), growth: DEFAULT_GROWTH[l.account.kind] })),
      holdings: [...holdings.values()].filter((h) => h.quantity > 0 && h.cents > 0).sort((a, b) => b.cents - a.cents),
      birthYear: getSetting<number | null>(db, 'birthYear', null), goals: gs, blank: { ...defaultPlan(+now.slice(0, 4)), ...getRates(db) }, retirement: retirementSpending(db), projects: allProjects(db).map((p) => ({ ...p, done: !!p.done })),
      scenarios: scenarios().map((s) => ({ ...s, result: runPlan(start, s.plan, gs) })),
      track: track && { scenarioId: track.scenarioId, name: track.name, date: track.date, points: track.points, planned: plannedOn(track.points, now), newAccounts: Math.max(0, totals.known - track.accounts) },
    };
  });
  /** Tries a plan without saving it. */
  app.post('/api/plan/try', body({ plan: planSchema }, ['plan']), async (req) => runPlan(startOf(new Valuer(db), today()), checkYears((req.body as any).plan), goals()));

  // ---- Saved plans ----
  const insert = db.prepare('INSERT INTO scenarios (name, plan) VALUES (?, ?)');
  app.post('/api/plans', body({ name, plan: planSchema }, ['name', 'plan']), async (req) => {
    const b = req.body as any, plan = checkYears(b.plan);
    setRates(db, plan);
    return { id: Number(insert.run(b.name.trim(), JSON.stringify(plan)).lastInsertRowid) };
  });
  app.patch('/api/plans/:id', body({ name, plan: planSchema }), async (req) => {
    const s = need('scenarios', (req.params as any).id), b = req.body as any;
    if (b.name) db.prepare('UPDATE scenarios SET name = ? WHERE id = ?').run(b.name.trim(), s.id);
    if (b.plan) { const plan = checkYears(b.plan); db.prepare('UPDATE scenarios SET plan = ? WHERE id = ?').run(JSON.stringify(plan), s.id); setRates(db, plan); }
    return { ok: true };
  });
  app.delete('/api/plans/:id', async (req) => { db.prepare('DELETE FROM scenarios WHERE id = ?').run(need('scenarios', (req.params as any).id).id); return { ok: true }; });

  /** Plan files name accounts instead of using ids, so they work in another copy of the app. */
  app.get('/api/plans/export', async (_req, reply) => {
    const accounts = db.prepare('SELECT id, name, kind FROM accounts').all() as { id: number; name: string; kind: string }[];
    const plans = scenarios().map((s) => ({ name: s.name, plan: { ...s.plan, events: s.plan.events.map(({ projectId, ...e }) => (projectId ? { ...e, project: e.label } : e)), accounts: accounts.filter((a) => s.plan.accounts[a.id]).map((a) => ({ name: a.name, kind: a.kind, ...s.plan.accounts[a.id] })) } }));
    return reply.header('content-disposition', `attachment; filename="plans-${today()}.json"`).send({ plans });
  });
  app.post('/api/plans/import', body({ plans: planFile }, ['plans']), async (req) => {
    const accounts = db.prepare('SELECT id, name, kind FROM accounts ORDER BY closed, id').all() as { id: number; name: string; kind: string }[], projects = allProjects(db);
    const plain = (s: string) => s.toLowerCase().replace(/[^\p{L}\p{N}]/gu, ''), missing = new Set<string>(), ids: number[] = [];
    db.transaction(() => {
      for (const s of (req.body as any).plans) {
        const byId: Plan['accounts'] = {};
        for (const { name: n, kind, ...rule } of s.plan.accounts) {
          const same = accounts.filter((a) => plain(a.name) === plain(n) && !byId[a.id]), hit = same.find((a) => a.kind === kind) ?? same[0];
          if (hit) byId[hit.id] = rule; else missing.add(n);
        }
        const events: Plan['events'] = s.plan.events.map(({ project, ...e }: any) => { const p = project && projects.find((x) => plain(x.name) === plain(project)); return p ? { ...e, projectId: p.id } : e; });
        ids.push(Number(insert.run(s.name.trim(), JSON.stringify(checkYears({ ...s.plan, accounts: byId, events }))).lastInsertRowid));
      }
    })();
    return { ids, missing: [...missing] };
  });

  // ---- Progress against a plan ----
  app.put('/api/plan/track', body({ scenarioId: { type: ['integer', 'null'] } }, ['scenarioId']), async (req) => {
    const id = (req.body as any).scenarioId;
    if (id === null) { setSetting(db, 'track', null); return { ok: true }; }
    const s = scenarios().find((x) => x.id === need('scenarios', id).id)!, now = today(), v = new Valuer(db);
    // The figures are kept as they are now, so later edits to the plan can't move the target.
    const points = runPlan(startOf(v, now), s.plan, []).rows.map((r) => ({ date: r.date, net: r.net, investments: r.investments }));
    setSetting(db, 'track', { scenarioId: s.id, name: s.name, date: now, accounts: v.totals(now).known, points } satisfies Tracked);
    return { ok: true };
  });

  // ---- Goals ----
  const goalBody = {
    name, cents: { type: 'integer', minimum: 100, maximum: 1e14 }, basis: { type: 'string', enum: ['net', 'investments'] }, year: { type: ['integer', 'null'], minimum: 1900, maximum: 2200 }, inflate: { type: 'boolean' },
    calc: orNull(obj({ spend: cents, tax: share, withdrawal: num(0.001, 0.5), extra: cents })),
  };
  const goalRow = (b: any) => {
    const y = +today().slice(0, 4);
    if (b.year != null && (b.year < y || b.year > y + 80)) throw new HttpError(400, `Choose a goal year between ${y} and ${y + 80}.`);
    return [b.name.trim(), b.cents, b.basis, b.year ?? null, +!!b.inflate, b.calc ? JSON.stringify(b.calc) : null];
  };
  app.post('/api/goals', body(goalBody, ['name', 'cents', 'basis']), async (req) => ({ id: Number(db.prepare('INSERT INTO goals (name, cents, basis, year, inflate, calc) VALUES (?, ?, ?, ?, ?, ?)').run(...goalRow(req.body)).lastInsertRowid) }));
  app.put('/api/goals/:id', body(goalBody, ['name', 'cents', 'basis']), async (req) => {
    db.prepare('UPDATE goals SET name = ?, cents = ?, basis = ?, year = ?, inflate = ?, calc = ? WHERE id = ?').run(...goalRow(req.body), need('goals', (req.params as any).id).id);
    return { ok: true };
  });
  app.delete('/api/goals/:id', async (req) => { db.prepare('DELETE FROM goals WHERE id = ?').run(need('goals', (req.params as any).id).id); return { ok: true }; });
}

/** What a figure was meant to be on a date, read off the line between the two nearest points. */
export function between<K extends string>(points: ({ date: string } & Record<K, number>)[], d: string, key: K): number | null {
  const i = points.findIndex((p) => p.date >= d);
  if (i < 0) return null;
  const b = points[i], a = points[i - 1];
  if (!a || b.date === d) return b[key];
  return Math.round(a[key] + ((b[key] - a[key]) * (Date.parse(d) - Date.parse(a.date))) / (Date.parse(b.date) - Date.parse(a.date)));
}
/** Where a tracked plan said things would be on a date. */
export function plannedOn(points: Tracked['points'], d: string) {
  const net = between(points, d, 'net');
  return net === null ? null : { net, investments: between(points, d, 'investments')! };
}
