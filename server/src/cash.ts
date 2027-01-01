import type { FastifyInstance } from 'fastify';
import { getSetting, securityKey, setSetting, type Db } from './db.js';
import { choices, followed, fundOf, loanOf, NO_FOLLOW, startsOn, type Follow } from './follow.js';
import { body, HttpError } from './http.js';
import { isoDate, today } from './import/values.js';
import { allProjects, itemsByProject, listProjects, relinkPlans, saveItems, type CashProject, type ProjectItem } from './projects.js';
import { Valuer } from './valuation.js';

/**
 * The year's cash plan: dated events with a running balance, one year carrying on from the last.
 *
 * amount: money in (+) or out (−). project: a cost from the projects list. vest: shares × what's kept after tax × price.
 * payment: a regular loan payment entered by hand, so interest comes out first. extra: a loan payment that is all principal.
 * move: from the fund to the year's second fund.
 */
export type CashKind = 'amount' | 'project' | 'vest' | 'payment' | 'extra' | 'move';
export interface CashEvent { id: number; date: string; kind: CashKind; name: string; cents: number | null; key: string | null; shares: number | null; keep: number | null; project_id: number | null }
/** `from` names the account it was read from. One that was typed into the plan has none. */
export interface CashCheck { id: number; date: string; of: 'fund' | 'loan'; cents: number; from?: string; accountId?: number }
/** `cents` was owed at the end of `date`. Payments follow by themselves every month from `next`, until it's paid off. */
export interface CashLoan { name: string; cents: number; date: string; rate: number; payment: number; paymentName: string; next: string; number: number; /** The day of the month, when it comes from the loan's account. */ day?: number }
/** `target` is what the year saves for. With `projectId`, its name and cost are the project's. */
export interface CashYearSetup { main: string; side: string | null; target: { name: string; cents: number; projectId?: number } | null }
export interface CashSettings { start: { date: string; cents: number } | null; cushion: number; loan: CashLoan | null; years: Record<string, CashYearSetup>; follow: Follow }
export interface CashInput { settings: Omit<CashSettings, 'follow'>; events: CashEvent[]; checks: CashCheck[]; projects: CashProject[]; now: string; price: (key: string, date: string) => number | null }

export interface CashRow {
  id: number | null; /** check: a real balance of the fund. loan: one of the loan, which leaves the fund alone. */ kind: CashKind | 'initial' | 'scheduled' | 'check' | 'loan'; date: string; name: string; cents: number;
  balance: number; saved: number; loan: number | null; side: number;
  interest?: number; paysOff?: boolean; notNeeded?: boolean; shares?: number; keep?: number; price?: number | null; planned?: number; from?: string;
}
interface Point { date: string; cents: number; name: string }
export interface CashYear extends CashYearSetup {
  year: number; start: number; end: number; saved: number; loanStart: number | null; loanEnd: number | null; sideEnd: number;
  low: Point; /** The lowest point from today on, in the year that today is in. */ ahead: Point | null; under: { count: number; first: string; /** Below it already, before anything else happens. */ today: boolean } | null; rows: CashRow[];
}
export interface CheckResult extends CashCheck { planned: number | null }

const DEFAULTS: CashSettings = { start: null, cushion: 500000, loan: null, years: {}, follow: NO_FOLLOW };
const MAIN = 'Balance';
const pad = (n: number) => String(n).padStart(2, '0');
/** The same day `n` months later, or the last day of a shorter month. */
export function addMonths(d: string, n: number): string {
  const y = +d.slice(0, 4), m = +d.slice(5, 7) - 1 + n, t = new Date(Date.UTC(y, m, 1)), last = new Date(Date.UTC(y, m + 1, 0)).getUTCDate();
  return `${t.getUTCFullYear()}-${pad(t.getUTCMonth() + 1)}-${pad(Math.min(last, +d.slice(8)))}`;
}

/** The loan's payment days, on its account's day of the month if it has one. */
export function* loanDays(l: CashLoan): Generator<string> {
  const on = (i: number) => (l.day ? addMonths(`${+l.next.slice(0, 4) - 1}-12-${pad(l.day)}`, +l.next.slice(5, 7) + i) : addMonths(l.next, i));
  for (let i = on(0) < l.date ? 1 : 0; ; i++) yield on(i);
}

type Item = { date: string; order: number; id: number; ev?: CashEvent; number?: number; check?: CashCheck; opens?: boolean };

export function runCash({ settings: s, events, checks, projects, now, price }: CashInput): { years: CashYear[]; checks: CheckResult[]; payoff: string | null } {
  if (!s.start) return { years: [], checks: [], payoff: null };
  const start = s.start, loan = s.loan, cost = new Map(projects.map((p) => [p.id, p.cents]));
  const priced = new Map<CashEvent, number | null>();
  const amount = (e: CashEvent) => {
    if (e.kind === 'project') return -(cost.get(e.project_id!) ?? 0);
    if (e.kind === 'vest') { const p = price(e.key!, e.date); priced.set(e, p); return Math.round(e.shares! * e.keep! * (p ?? 0) * 100); }
    return e.kind === 'amount' ? e.cents! : -e.cents!;
  };
  const used = events.filter((e) => e.date >= start.date), firstYear = +start.date.slice(0, 4);
  const lastYear = Math.max(firstYear, ...used.map((e) => +e.date.slice(0, 4)), ...checks.map((c) => +c.date.slice(0, 4)), ...Object.keys(s.years).map(Number));

  // On one day: money in, then loan payments, then money out, then what the balance really was.
  const cents = new Map(used.map((e) => [e, amount(e)])), items: Item[] = [];
  for (const e of used) items.push({ date: e.date, id: e.id, ev: e, order: e.kind === 'payment' ? 2 : cents.get(e)! >= 0 && (e.kind === 'amount' || e.kind === 'vest') ? 1 : 3 });
  for (const c of checks) if (c.date >= start.date) items.push({ date: c.date, id: c.id, check: c, order: c.of === 'loan' ? 6 : 4 }); // a loan's own balance opens at 5
  if (loan) {
    items.push({ date: loan.date < start.date ? start.date : loan.date, id: 0, opens: true, order: loan.date < start.date ? 0 : 5 });
    let i = 0;
    for (const d of loanDays(loan)) {
      if (+d.slice(0, 4) > lastYear) break;
      if (d >= start.date) items.push({ date: d, id: i, number: loan.number + i, order: 2 });
      i++;
    }
  }
  items.sort((a, b) => a.date.localeCompare(b.date) || a.order - b.order || a.id - b.id);

  /** Once a project is done or has its own date by then, the balance already has its cost, so there is nothing left to save for. */
  const targetOf = (t: CashYearSetup['target'], year: number) => {
    const p = t?.projectId && projects.find((x) => x.id === t.projectId);
    if (!p) return t;
    return p.done || used.some((e) => e.project_id === p.id && +e.date.slice(0, 4) <= year) ? null : { name: p.name, cents: p.cents, projectId: p.id };
  };

  let bal = start.cents, side = 0, owed: number | null = loan && loan.date < start.date ? loan.cents : null, payoff: string | null = null, at = 0;
  const years: CashYear[] = [], results: CheckResult[] = [];
  for (let year = firstYear; year <= lastYear; year++) {
    const setup = s.years[year] ?? { main: MAIN, side: null, target: null }, first = year === firstYear;
    const y0 = bal;
    let loanStart = owed;
    let saved = 0;
    const rows: CashRow[] = [{ id: null, kind: 'initial', date: first ? start.date : `${year}-01-01`, name: 'Starting balance', cents: 0, balance: bal, saved: 0, loan: owed, side }];
    for (; at < items.length && +items[at].date.slice(0, 4) === year; at++) {
      const { date, ev, check, number, opens } = items[at];
      if (opens) { owed ??= loan!.cents; loanStart ??= owed; if (rows.length === 1 && date === rows[0].date) rows[0].loan = owed; continue; }
      if (check) {
        const planned = check.of === 'fund' ? bal : owed;
        results.push({ ...check, planned });
        // An account that agrees with the plan, to the dollar, needs no row.
        const agrees = check.from !== undefined && planned !== null && Math.abs(check.cents - planned) < 100, from = check.from !== undefined && { from: check.from };
        if (check.of === 'loan') {
          // Without a loan to follow yet, there is nothing to correct.
          if (owed === null) continue;
          if (!agrees) rows.push({ ...from, id: check.id, kind: 'loan', date, name: `Real balance, ${loan!.name}`, cents: 0, planned: owed, balance: bal, saved, loan: check.cents, side });
          owed = check.cents;
          continue;
        }
        const diff = check.cents - bal;
        bal = check.cents;
        if (!agrees) rows.push({ ...from, id: check.id, kind: 'check', date, name: 'Real balance', cents: diff, planned: planned!, balance: bal, saved, loan: owed, side });
        continue;
      }
      const row: CashRow = { id: ev?.id ?? null, kind: ev?.kind ?? 'scheduled', date, name: ev?.name || (number ? `${loan!.paymentName} #${number}` : ''), cents: 0, balance: 0, saved: 0, loan: null, side: 0 };
      if (!ev || ev.kind === 'payment' || ev.kind === 'extra') {
        if (!ev && !owed) continue;
        const interest = ev?.kind === 'extra' || !owed ? 0 : Math.round((owed * loan!.rate) / 12), want = ev ? ev.cents! : loan!.payment;
        // Without a loan to follow, it's still money out.
        const pay = owed === null ? want : Math.min(want, owed + interest);
        if (owed !== null) {
          if (!owed) row.notNeeded = true;
          else if (pay === owed + interest) { row.paysOff = true; payoff = date; }
          owed = owed + interest - pay;
        }
        if (interest) row.interest = interest;
        row.cents = 0 - pay;
      } else row.cents = cents.get(ev)!;
      if (ev?.kind === 'move') side += ev.cents!;
      if (ev?.kind === 'vest') Object.assign(row, { shares: ev.shares, keep: ev.keep, price: priced.get(ev) });
      bal += row.cents;
      if (row.cents > 0) saved += row.cents;
      rows.push(Object.assign(row, { balance: bal, saved, loan: owed, side }));
    }
    const lowest = (l: CashRow[]): Point => { const r = l.reduce((m, x) => (x.balance < m.balance ? x : m)); return { date: r.date, cents: r.balance, name: r.name }; };
    // A real balance is what that day ended on, so the plan's own figures for the day no longer count.
    const real = new Set(rows.filter((r) => r.kind === 'check').map((r) => r.date)), seen = rows.filter((r) => r.kind !== 'loan' && (r.kind === 'check' || !real.has(r.date)));
    const left = seen.filter((r) => r.date >= now), here = +now.slice(0, 4) === year, past = seen.filter((r) => r.date < now);
    // Today's balance is part of what's ahead, even if nothing happens today.
    const carried = here && past.length && !real.has(now) ? [{ ...past.at(-1)!, date: now, name: '' }] : [], open = [...carried, ...left], under = open.filter((r) => r.balance < s.cushion);
    years.push({ ...setup, target: targetOf(setup.target, year), year, start: y0, end: bal, saved, loanStart, loanEnd: owed, sideEnd: side, low: lowest(seen), ahead: here ? lowest(open) : null, under: under.length ? { count: under.length, first: under[0].date, today: under[0] === carried[0] } : null, rows });
  }
  return { years, checks: results, payoff };
}

// ---- What the app may send ----
const date = { type: 'string', pattern: '^\\d{4}-\\d{2}-\\d{2}$' }, text = { type: 'string', maxLength: 200 }, named = { ...text, minLength: 1, pattern: '\\S' };
const money = { type: 'integer', minimum: -1e13, maximum: 1e13 }, positive = { type: 'integer', minimum: 1, maximum: 1e13 }, owedCents = { ...positive, minimum: 0 };
const obj = (properties: Record<string, unknown>, required = Object.keys(properties)) => ({ type: 'object', additionalProperties: false, properties, required });
const orNull = (x: Record<string, unknown>) => ({ anyOf: [{ type: 'null' }, x] });
const eventFields = { date, kind: { type: 'string', enum: ['amount', 'project', 'vest', 'payment', 'extra', 'move'] }, name: text, cents: money, symbol: { type: 'string', maxLength: 12 }, shares: { type: 'number', exclusiveMinimum: 0, maximum: 1e9 }, keep: { type: 'number', exclusiveMinimum: 0, maximum: 1 }, projectId: { type: 'integer' } };
const loanSchema = obj({ name: named, cents: owedCents, date, rate: { type: 'number', minimum: 0, maximum: 1 }, payment: positive, paymentName: named, next: date, number: { type: 'integer', minimum: 1, maximum: 10000 } });
/** In the app a target points at a project by id, and in a file by its place in the list. */
const yearSchema = (link: string) => obj({ main: named, side: orNull(named), target: orNull(obj({ name: named, cents: owedCents, [link]: { type: 'integer', minimum: 0 } }, ['name', 'cents'])) });
const yearsSchema = (link: string) => ({ type: 'object', maxProperties: 100, propertyNames: { pattern: '^\\d{4}$' }, additionalProperties: yearSchema(link) });
const itemsSchema = { type: 'array', maxItems: 200, items: obj({ name: named, cents: money, done: { type: 'boolean' } }, ['name', 'cents']) };
const settingsFields = { start: orNull(obj({ date, cents: money })), cushion: { ...positive, minimum: 0 }, loan: orNull(loanSchema), years: yearsSchema('projectId') };
const checkFields = { date, of: { type: 'string', enum: ['fund', 'loan'] }, cents: money };
const priceFields = { symbol: { ...named, maxLength: 12 }, price: { type: 'number', exclusiveMinimum: 0, maximum: 1e9 } };
const { projectId: _, ...fileEvent } = eventFields;
const fileSchema = obj({
  ...settingsFields, years: yearsSchema('project'), prices: { type: 'array', maxItems: 50, items: obj({ ...priceFields, date }) },
  projects: { type: 'array', maxItems: 500, items: obj({ name: named, cents: owedCents, done: { type: 'boolean' }, items: itemsSchema }, ['name', 'cents', 'done']) },
  events: { type: 'array', maxItems: 5000, items: obj({ ...fileEvent, project: { type: 'integer', minimum: 0 } }, ['date', 'kind']) },
  checks: { type: 'array', maxItems: 5000, items: obj(checkFields) },
}, ['start', 'events']);

const COLS = ['date', 'kind', 'name', 'cents', 'key', 'shares', 'keep', 'project_id'] as const;
type NewEvent = Omit<CashEvent, 'id'>;

export function cashRoutes(app: FastifyInstance, db: Db) {
  const settings = () => ({ ...DEFAULTS, ...getSetting<Partial<CashSettings>>(db, 'cash', {}) });
  /** Shares are as they stand now, or stood on the day of a past vest, with any splits since they were entered. */
  const events = () => {
    const splits = db.prepare('SELECT key, date, ratio FROM splits').all() as { key: string; date: string; ratio: number }[], now = today();
    return (db.prepare('SELECT * FROM cash_events ORDER BY date, id').all() as (CashEvent & { as_of: string })[]).map(({ as_of, ...e }): CashEvent => {
      if (e.shares === null) return e;
      const to = e.date < now ? e.date : now;
      return { ...e, shares: splits.reduce((n, s) => (s.key === e.key && s.date > as_of && s.date <= to ? +(n * s.ratio).toFixed(8) : n), e.shares) };
    });
  };
  const typed = () => db.prepare('SELECT * FROM cash_checks ORDER BY date, id').all() as CashCheck[];
  /** The typed real balances, and the ones read from accounts. On one day, the account's own figure wins. They have no row in the database, so their ids count down from -1. */
  const checks = (v: Valuer, f: Follow) => {
    const read = followed(v, f, today()).map((c, i): CashCheck => ({ ...c, id: -1 - i })), has = new Set(read.map((c) => c.of + c.date));
    return [...typed().filter((c) => !has.has(c.of + c.date)), ...read].sort((a, b) => a.date.localeCompare(b.date));
  };
  /** The loan with its account's rate, payment and day, when it follows one that has them. */
  const ownTerms = <T extends Pick<CashSettings, 'loan'>>(s: T, v: Valuer, f: Follow): T => { const t = s.loan && loanOf(v, f)?.account.loan; return t ? { ...s, loan: { ...s.loan!, ...t } } : s; };
  const projects = () => allProjects(db);
  const need = <T>(table: 'cash_events' | 'cash_checks' | 'cash_projects', id: unknown) => {
    const r = db.prepare(`SELECT * FROM ${table} WHERE id = ?`).get(Number(id)) as T | undefined;
    if (!r) throw new HttpError(404, 'That is no longer in the cash plan.');
    return r;
  };
  const realDay = (d: string) => {
    const y = +today().slice(0, 4);
    if (!isoDate(+d.slice(0, 4), +d.slice(5, 7), +d.slice(8)) || +d.slice(0, 4) < 2000 || +d.slice(0, 4) > y + 50) throw new HttpError(400, `Choose a real date between 2000 and ${y + 50}.`);
    return d;
  };
  const started = () => { const s = settings(); if (!s.start) throw new HttpError(409, 'Start the cash plan with a balance first.'); return s.start; };
  const stockKey = (symbol: string) => {
    const k = securityKey(symbol, '', 'brokerage');
    if (!k.startsWith('S:') && !k.startsWith('C:')) throw new HttpError(400, 'Enter the stock’s ticker, such as ACME.');
    return k;
  };
  /** The ticker as someone types it. A coin keeps its ending, so that it isn't taken for a stock. */
  const tickerOf = (key: string) => (key.startsWith('C:') ? `${key.slice(2)}-USD` : key.slice(2));
  /** Turns what was sent into a row, and says what is missing. */
  const row = (b: any, from: string): NewEvent => {
    const e: NewEvent = { date: realDay(b.date), kind: b.kind, name: (b.name ?? '').trim(), cents: null, key: null, shares: null, keep: null, project_id: null };
    if (e.date < from) throw new HttpError(400, `The plan starts on ${from}. Choose that day or later.`);
    if (b.kind === 'project') {
      const p = need<CashProject>('cash_projects', b.projectId);
      return { ...e, project_id: p.id, name: e.name || p.name };
    }
    if (b.kind === 'vest') {
      if (!b.symbol?.trim() || !b.shares || !b.keep) throw new HttpError(400, 'Enter the ticker, the number of shares and how much you keep after tax.');
      return { ...e, key: stockKey(b.symbol), shares: b.shares, keep: b.keep, name: e.name || 'RSU' };
    }
    if (!b.cents || (b.kind !== 'amount' && b.cents < 0)) throw new HttpError(400, 'Enter an amount.');
    if (!e.name && b.kind === 'amount') throw new HttpError(400, 'Say what it’s for.');
    return { ...e, cents: b.cents, name: e.name || { payment: 'Loan payment', extra: 'Extra loan payment', move: 'Move to second fund' }[b.kind as 'payment']! };
  };
  const insert = (e: NewEvent, asOf = today()) => Number(db.prepare(`INSERT INTO cash_events (${COLS.join(', ')}, as_of) VALUES (${COLS.map(() => '?').join(', ')}, ?)`).run(...COLS.map((c) => e[c]), asOf).lastInsertRowid);
  const once = (e: NewEvent, id = 0) => {
    if (e.project_id && db.prepare('SELECT 1 FROM cash_events WHERE project_id = ? AND id != ?').get(e.project_id, id)) throw new HttpError(409, 'That project already has a date in the plan. Change that event instead.');
    return e;
  };
  const checkLoan = (l: CashLoan | null) => {
    if (!l) return l;
    realDay(l.date); realDay(l.next);
    if (l.next < l.date) throw new HttpError(400, 'The next payment can’t be before the date of the loan balance.');
    return l;
  };

  /** `drop` lowers the price of shares that haven't vested yet. */
  const run = (drop = 0, change: Partial<CashInput> = {}) => {
    const now = today(), v = Valuer.of(db);
    const price = (key: string, d: string) => { if (d < now) return v.priceThen(key, d); const p = v.price(key, now)?.price; return p === undefined ? null : d > now ? p * (1 - drop) : p; };
    const { follow } = settings(), s = ownTerms(change.settings ?? settings(), v, follow);
    return runCash({ events: events(), checks: checks(v, follow), projects: projects(), now, price, ...change, settings: s });
  };
  app.get('/api/cash', { schema: { querystring: { type: 'object', properties: { drop: { type: 'number', minimum: 0, maximum: 0.95 } } } } }, async (req) => {
    const now = today(), v = Valuer.of(db), evs = events();
    return {
      today: now, settings: settings(), follow: choices(v, settings().follow, now), events: evs, ...run((req.query as any).drop),
      stocks: [...new Set(evs.flatMap((e) => (e.kind === 'vest' ? [e.key!] : [])))].map((key) => ({ key, symbol: tickerOf(key), price: v.price(key, now)?.price ?? null, date: v.price(key, now)?.date ?? null })),
      projects: listProjects(db),
    };
  });
  /** What one change would do, without saving it. */
  app.post('/api/cash/try', body({ id: { type: 'integer' }, event: obj(eventFields, ['date', 'kind']), loan: loanSchema }), async (req) => {
    const b = req.body as any, from = started().date, before = run(), id = b.id ?? Number.MAX_SAFE_INTEGER;
    const change: Partial<CashInput> = {};
    if (b.event) change.events = [...events().filter((e) => e.id !== b.id), { ...row(b.event, from), id }];
    if (b.loan) change.settings = { ...settings(), loan: checkLoan(b.loan) };
    const after = run(0, change), mine = after.years.flatMap((y) => y.rows).find((r) => r.id === id && r.kind !== 'check' && r.kind !== 'loan');
    return { payoff: after.payoff, event: mine ?? null, years: after.years.map((y) => ({ year: y.year, before: before.years.find((x) => x.year === y.year)?.low ?? null, after: y.low })) };
  });

  // ---- Events ----
  app.post('/api/cash/events', body({ ...eventFields, months: { type: 'integer', minimum: 1, maximum: 120 } }, ['date', 'kind']), async (req) => {
    const b = req.body as any, e = once(row(b, started().date)), n = e.kind === 'project' ? 1 : (b.months ?? 1);
    realDay(addMonths(e.date, n - 1));
    return { ids: db.transaction(() => Array.from({ length: n }, (_, i) => insert({ ...e, date: addMonths(e.date, i) })))() };
  });
  app.put('/api/cash/events/:id', body(eventFields, ['date', 'kind']), async (req) => {
    const { id } = need<CashEvent>('cash_events', (req.params as any).id), e = once(row(req.body, started().date), id);
    db.prepare(`UPDATE cash_events SET ${COLS.map((c) => `${c} = ?`).join(', ')}, as_of = ? WHERE id = ?`).run(...COLS.map((c) => e[c]), today(), id);
    return { ok: true };
  });
  /** Moves an event to another day and leaves the rest of it alone. */
  app.put('/api/cash/events/:id/date', body({ date }), async (req) => {
    const { id } = need<CashEvent>('cash_events', (req.params as any).id), d = realDay((req.body as any).date), from = started().date;
    if (d < from) throw new HttpError(400, `The plan starts on ${from}. Choose that day or later.`);
    db.prepare('UPDATE cash_events SET date = ? WHERE id = ?').run(d, id);
    return { ok: true };
  });
  for (const [path, table] of [['events', 'cash_events'], ['checks', 'cash_checks']] as const)
    app.delete(`/api/cash/${path}/:id`, async (req) => { db.prepare(`DELETE FROM ${table} WHERE id = ?`).run(need<{ id: number }>(table, (req.params as any).id).id); return { ok: true }; });
  /** Adds the year after the last one, with the same events except one-offs: projects and extra loan payments. */
  app.post('/api/cash/years', async (req) => {
    started();
    const years = run().years, last = years.at(-1)!.year, s = settings(), next = String(last + 1), want = (req.body as { year?: number } | undefined)?.year;
    // Asked for twice, by a double click or an old page: it's there already.
    if (want !== undefined && want <= last) return { year: want };
    realDay(`${next}-01-01`);
    db.transaction(() => {
      for (const { id: _id, ...e } of events()) if (+e.date.slice(0, 4) === last && !['project', 'extra', 'payment'].includes(e.kind)) insert({ ...e, date: addMonths(e.date, 12) }, e.date < today() ? e.date : today());
      const cur = s.years[last];
      setSetting(db, 'cash', { ...s, years: { ...s.years, [next]: cur ? { ...cur, target: null } : { main: MAIN, side: null, target: null } } });
    })();
    return { year: last + 1 };
  });
  /** Takes the last year off again, with its events. Only a year still to come, so nothing that happened is lost. */
  app.delete('/api/cash/years/:year', async (req) => {
    started();
    const years = run().years, year = Number((req.params as any).year), s = settings(), { [year]: _gone, ...rest } = s.years;
    if (years.length < 2 || years.at(-1)!.year !== year) throw new HttpError(409, 'Only the last year of the plan can be removed.');
    if (year <= +today().slice(0, 4)) throw new HttpError(400, 'Only a year that hasn’t started can be removed.');
    db.transaction(() => {
      db.prepare('DELETE FROM cash_events WHERE date >= ? AND date <= ?').run(`${year}-01-01`, `${year}-12-31`);
      setSetting(db, 'cash', { ...s, years: rest });
    })();
    return { ok: true };
  });

  // ---- Real balances ----
  app.post('/api/cash/checks', body(checkFields, ['date', 'of', 'cents']), async (req) => {
    const b = req.body as any, from = started().date;
    realDay(b.date);
    if (b.date < from || b.date > today()) throw new HttpError(400, 'Choose a day from the start of the plan up to today.');
    const loan = settings().loan;
    if (b.of === 'loan' && (!loan || b.cents < 0 || b.date < loan.date)) throw new HttpError(400, loan ? 'Enter what you owe, on a day after the loan began.' : 'Add the loan first.');
    const f = settings().follow, v = Valuer.of(db), link = b.of === 'loan' ? loanOf(v, f) : fundOf(v, f);
    if (link && b.date >= (b.of === 'loan' ? f.loan! : f.fund!).since) throw new HttpError(409, `The plan reads this from ${link.account.name}. Update that account instead.`);
    // One figure a day: a second one corrects the first.
    db.transaction(() => {
      db.prepare('DELETE FROM cash_checks WHERE date = ? AND of = ?').run(b.date, b.of);
      db.prepare('INSERT INTO cash_checks (date, of, cents) VALUES (?, ?, ?)').run(b.date, b.of, b.cents);
    })();
    return { ok: true };
  });

  // ---- Projects ----
  const projectFields = { name: named, cents: owedCents, done: { type: 'boolean' }, items: itemsSchema };
  /** What a project costs: the sum of its lines, or the figure given when it has none. */
  const costOf = (items: ProjectItem[] | undefined, cents: number) => {
    if (!items?.length) return cents;
    const sum = items.reduce((s, i) => s + i.cents, 0);
    if (sum < 0) throw new HttpError(400, 'The lines add up to less than zero.');
    return sum;
  };
  const addProject = (b: { name: string; cents: number; done?: boolean; items?: ProjectItem[] }) => {
    const id = Number(db.prepare('INSERT INTO cash_projects (name, cents, done) VALUES (?, ?, ?)').run(b.name.trim(), costOf(b.items, b.cents), +!!b.done).lastInsertRowid);
    saveItems(db, id, b.items ?? []);
    return id;
  };
  app.get('/api/projects', async () => ({ projects: listProjects(db) }));
  app.post('/api/cash/projects', body(projectFields, ['name', 'cents']), async (req) => ({ id: db.transaction(() => addProject(req.body as any))() }));
  app.put('/api/cash/projects/:id', body(projectFields, ['name', 'cents', 'done']), async (req) => {
    const p = need<CashProject>('cash_projects', (req.params as any).id), b = req.body as any, items: ProjectItem[] | undefined = b.items ?? itemsByProject(db).get(p.id);
    db.transaction(() => {
      if (b.items) saveItems(db, p.id, b.items);
      db.prepare('UPDATE cash_projects SET name = ?, cents = ?, done = ? WHERE id = ?').run(b.name.trim(), costOf(items, b.cents), +b.done, p.id);
      db.prepare('UPDATE cash_events SET name = ? WHERE project_id = ? AND name = ?').run(b.name.trim(), p.id, p.name);
    })();
    return { ok: true };
  });

  app.delete('/api/cash/projects/:id', async (req) => {
    const p = need<CashProject>('cash_projects', (req.params as any).id), s = settings();
    db.transaction(() => {
      // Whatever counted on the project keeps its last name and cost.
      relinkPlans(db, [p], () => undefined);
      if (Object.values(s.years).some((y) => y.target?.projectId === p.id))
        setSetting(db, 'cash', { ...s, years: Object.fromEntries(Object.entries(s.years).map(([k, y]) => [k, y.target?.projectId === p.id ? { ...y, target: { name: p.name, cents: p.cents } } : y])) });
      db.prepare('DELETE FROM cash_projects WHERE id = ?').run(p.id);
    })();
    return { ok: true };
  });

  // ---- Settings and prices ----
  /** Starts, keeps or ends following accounts. What was read from an account that's no longer followed stays in the plan, as if it was typed. */
  const link = (want: { fund: { accountId: number; key: string | null } | null; loan: { accountId: number } | null }, was: Follow, s: CashSettings): Follow => {
    const v = Valuer.of(db), now = today(), from = s.start?.date ?? now, later = (d: string) => (d > from ? d : from);
    const fund = want.fund && (want.fund.accountId === was.fund?.accountId && want.fund.key === was.fund.key ? was.fund : { ...want.fund, since: '' });
    const loan = want.loan && (want.loan.accountId === was.loan?.accountId ? was.loan : { ...want.loan, since: '' });
    const next: Follow = { fund, loan: s.loan ? loan : null }, f = fundOf(v, next), l = loanOf(v, next);
    if ((next.fund && !f) || (next.loan && !l)) throw new HttpError(400, 'Choose an account from the list.');
    if (next.fund?.key && !f!.anchors.some((a) => a.set?.some((p) => p.key === next.fund!.key))) throw new HttpError(400, 'That account doesn’t have that holding.');
    const keep = db.prepare('INSERT OR REPLACE INTO cash_checks (date, of, cents) VALUES (?, ?, ?)');
    for (const c of followed(v, { fund: next.fund === was.fund ? null : was.fund, loan: next.loan === was.loan ? null : was.loan }, now)) if (c.date >= from) keep.run(c.date, c.of, c.cents);
    if (next.fund && !next.fund.since) next.fund = { ...next.fund, since: later(startsOn(v, f!, next.fund.key, now)) };
    if (next.loan && !next.loan.since) next.loan = { ...next.loan, since: later(startsOn(v, l!, null, now)) };
    return next;
  };
  app.put('/api/cash/settings', body({ ...settingsFields, follow: obj({ fund: orNull(obj({ accountId: { type: 'integer' }, key: orNull({ type: 'string', maxLength: 200 }) })), loan: orNull(obj({ accountId: { type: 'integer' } })) }) }), async (req) => {
    const b = req.body as Partial<CashSettings>, s = settings();
    if (b.start === null) throw new HttpError(400, 'The plan needs a starting balance.');
    if (b.start) {
      realDay(b.start.date);
      const early = events().find((e) => e.date < b.start!.date);
      if (early) throw new HttpError(400, `There is an event on ${early.date}, before that start. Delete it first, or start earlier.`);
    }
    if (b.loan) checkLoan(b.loan);
    const known = new Set(projects().map((p) => p.id));
    for (const y of Object.values(b.years ?? {})) if (y.target?.projectId && !known.has(y.target.projectId)) y.target = { name: y.target.name, cents: y.target.cents };
    const { follow: want, ...rest } = b as Omit<typeof b, 'follow'> & { follow?: { fund: { accountId: number; key: string | null } | null; loan: { accountId: number } | null } };
    const next = { ...s, ...rest };
    db.transaction(() => {
      if (want) next.follow = link(want, s.follow, next);
      setSetting(db, 'cash', next);
    })();
    return { ok: true };
  });
  const setPrice = (symbol: string, d: string, p: number) => db.prepare("INSERT INTO prices (key, date, price, source) VALUES (?, ?, ?, 'manual')").run(stockKey(symbol), d, p);
  app.put('/api/cash/price', body(priceFields, ['symbol', 'price']), async (req) => { const b = req.body as any; setPrice(b.symbol, today(), b.price); return { ok: true }; });

  // ---- Files ----
  app.get('/api/cash/export', async (_req, reply) => {
    // An account's figures go in as plain ones, so the file is complete without it.
    const s = ownTerms(settings(), Valuer.of(db), settings().follow), ps = projects(), items = itemsByProject(db), v = Valuer.of(db), evs = events(), keys = [...new Set(evs.flatMap((e) => (e.key ? [e.key] : [])))];
    const cashPlan = {
      start: s.start, cushion: s.cushion, loan: s.loan && (({ day: _, ...l }) => ({ ...l, next: loanDays(s.loan!).next().value as string }))(s.loan),
      years: Object.fromEntries(Object.entries(s.years).map(([k, { target: t, ...y }]) => { const i = t?.projectId ? ps.findIndex((p) => p.id === t.projectId) : -1; return [k, { ...y, target: t && (i < 0 ? { name: t.name, cents: t.cents } : { name: ps[i].name, cents: ps[i].cents, project: i }) }]; })),
      prices: keys.flatMap((k) => { const p = v.price(k, today()); return p ? [{ symbol: tickerOf(k), date: p.date, price: p.price }] : []; }),
      projects: ps.map((p) => ({ name: p.name, cents: p.cents, done: !!p.done, ...(items.has(p.id) && { items: items.get(p.id) }) })),
      events: evs.map((e) => ({ date: e.date, kind: e.kind, name: e.name, ...(e.cents !== null && { cents: e.cents }), ...(e.key && { symbol: tickerOf(e.key), shares: e.shares, keep: e.keep }), ...(e.project_id && { project: ps.findIndex((p) => p.id === e.project_id) }) })),
      checks: checks(v, s.follow).map(({ date, of, cents }) => ({ date, of, cents })),
    };
    return reply.header('content-disposition', `attachment; filename="cash-plan-${today()}.json"`).send({ cashPlan });
  });
  /** Replaces the whole cash plan, all or nothing. */
  app.post('/api/cash/import', body({ cashPlan: fileSchema, replace: { type: 'boolean' } }, ['cashPlan']), async (req) => {
    const { cashPlan: f, replace } = req.body as any;
    if (!f.start) throw new HttpError(400, 'That file has no starting balance.');
    if (settings().start && !replace) throw new HttpError(409, 'You already have a cash plan.');
    db.transaction(() => {
      const before = projects(), { follow } = settings();
      db.exec('DELETE FROM cash_events; DELETE FROM cash_checks; DELETE FROM cash_projects;');
      realDay(f.start.date);
      const ids: number[] = (f.projects ?? []).map(addProject), now = projects();
      // Plans on the Plan page follow a project of the same name into the new list.
      relinkPlans(db, before, (p) => now.find((x) => x.name === p.name)?.id);
      const years = Object.fromEntries(Object.entries((f.years ?? {}) as Record<string, any>).map(([k, { target: t, ...y }]) => [k, { ...y, target: t && { name: t.name, cents: t.cents, ...(ids[t.project] && { projectId: ids[t.project] }) } }]));
      setSetting(db, 'cash', { start: f.start, cushion: f.cushion ?? DEFAULTS.cushion, loan: checkLoan(f.loan ?? null), years, follow: { ...follow, loan: f.loan ? follow.loan : null } });
      for (const e of f.events) insert(once(row({ ...e, projectId: ids[e.project] ?? -1 }, f.start.date)));
      for (const c of f.checks ?? []) db.prepare('INSERT OR REPLACE INTO cash_checks (date, of, cents) VALUES (?, ?, ?)').run(realDay(c.date), c.of, c.cents);
      // A price the app already has is newer, or came from a better source.
      const v = Valuer.of(db);
      for (const p of f.prices ?? []) if (!v.price(stockKey(p.symbol), today())) setPrice(p.symbol, realDay(p.date), p.price);
    })();
    return { events: f.events.length };
  });
}
