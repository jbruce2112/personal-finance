import type { FastifyInstance, FastifyRequest } from 'fastify';
import { addMonths } from './cash.js';
import { getSetting, isInvestment, setSetting, type Db } from './db.js';
import { blankRetirement, getRates, savedRetirement, setRates, upgradeRetirement, yearlySpend, type Retirement } from './figures.js';
import { body, HttpError } from './http.js';
import { today } from './import/values.js';
import { between, num, obj, orNull } from './plans.js';
import { Valuer } from './valuation.js';

export interface Facts { date: string; birthYear: number; investments: number; /** Investments outside retirement accounts and HSAs. */ open: number; mortgage: number }

/** The newest yearly limits known, for people under 50. From IRS announcements; update them each autumn. */
export const LIMITS = { year: 2027, plan: 2550000, ira: 750000, hsaSelf: 450000, hsaFamily: 900000 };
const RATES = [0.07, 0.1, 0.15], LAST_AGE = 100, OPENS = 59.5;

/** How much of `year` is still ahead of `date`. On 31 December there is none. */
const yearsUntil = (date: string, year: number) => {
  const y = +date.slice(0, 4), part = (Date.UTC(y, 11, 31) - Date.parse(date)) / (Date.UTC(y, 11, 31) - Date.UTC(y - 1, 11, 31));
  return year - y + part;
};

/** What you'll need, in today's money. */
export function needed(r: Retirement, f: Facts) {
  const annual = yearlySpend(r), gross = annual / (1 - r.tax), pot = gross / r.withdrawal;
  const costs = r.costs.reduce((s, l) => s + l.cents, 0), owed = r.payoff ? r.owed ?? f.mortgage : 0;
  return { annual, gross, pot, costs, owed, goal: pot + costs + owed };
}

/** Savings at each year-end, in today's money. Growth after inflation is (1 + growth) / (1 + inflation) − 1. */
export function savings(r: Retirement, f: Facts, growth = r.growth) {
  const y0 = +f.date.slice(0, 4), real = (1 + growth) / (1 + r.inflation), rows = [{ date: f.date, age: y0 - f.birthYear, cents: f.investments }];
  for (let y = y0; y - f.birthYear <= Math.max(LAST_AGE, y0 - f.birthYear + 1); y++) {
    const part = y > y0 ? 1 : yearsUntil(f.date, y0);
    if (part > 0) rows.push({ date: `${y}-12-31`, age: y - f.birthYear, cents: rows.at(-1)!.cents * real ** part + r.saving * part });
  }
  return rows;
}

type Points = { date: string; age: number; cents: number }[];
/** The balance at the end of the year you turn `age`, or today's once that has passed. */
const at = (p: Points, age: number) => (age <= p[0].age ? p[0] : p.find((x) => x.age === age && x.date.endsWith('-12-31')))?.cents ?? null;
const reach = (p: Points, goal: number) => p.find((x) => x.cents >= goal)?.age ?? null;
const whole = <T extends Record<string, number>>(o: T) => Object.fromEntries(Object.entries(o).map(([k, v]) => [k, Math.round(v)])) as T;

export function retire(r: Retirement, f: Facts, rates: number[] = []) {
  const n = needed(r, f), me = savings(r, f), now = me[0].age, target = Math.max(now, r.age), atTarget = at(me, r.age)!;
  const row = (p: Points) => { const cents = at(p, r.age); return { cents: cents === null ? null : Math.round(cents), reached: reach(p, n.goal) }; };
  const goalAge = reach(me, n.goal), last = Math.min(LAST_AGE, Math.max(now + 10, target + 3, (goalAge ?? target) + 3));
  const bridgeYears = Math.max(0, OPENS - target);
  const p = r.pay, planPay = p.salary * p.plan, planBonus = p.salary * p.bonus * p.planBonus, income = p.salary * (1 + p.bonus), saved = planPay + planBonus + p.hsa + p.ira + p.other;
  return {
    age: now, target, need: whole(n), atTarget: Math.round(atTarget), surplus: Math.round(atTarget - n.goal),
    goalAge, progress: n.goal > 0 ? f.investments / n.goal : null,
    points: me.filter((x) => x.age <= last).map((x) => ({ ...x, cents: Math.round(x.cents) })),
    rates: [...new Set([...RATES, ...rates, r.growth])].sort((a, b) => b - a).map((growth) => ({ growth, ...row(savings(r, f, growth)) })),
    bridge: { years: bridgeYears, need: Math.round(bridgeYears * n.gross + n.costs + n.owed), have: Math.round(f.investments > 0 ? (atTarget * f.open) / f.investments : 0) },
    pay: { ...whole({ income, goal: income * p.goal, planPay, planBonus, plan: planPay + planBonus, saved }), share: income > 0 ? saved / income : null },
  };
}

/** A projection as it was on `date`, up to the target age. `points` are in the money of their own dates, so real balances can be held against them. */
interface Tracked { date: string; age: number; growth: number; saving: number; inflation: number; accounts: number; points: { date: string; cents: number }[] }
export function trackable(r: Retirement, f: Facts): Tracked['points'] {
  return savings(r, f).filter((x) => x.date === f.date || x.age <= r.age)
    .map((x) => ({ date: x.date, cents: Math.round(x.cents * (1 + r.inflation) ** (x.date === f.date ? 0 : yearsUntil(f.date, +x.date.slice(0, 4)))) }));
}
const investmentAccounts = (v: Valuer, d: string) => v.accounts.filter((l) => isInvestment(l.account.kind) && v.value(l, d) !== null).length;
/** How the real balances compare with a tracked projection. The first month only shows ordinary market moves, so `earlyUntil` is when to start judging. */
export function pace({ points, accounts, ...t }: Tracked, v: Valuer, now: string) {
  const ahead = points.findIndex((p) => p.date >= `${+now.slice(0, 4) + 1}${now.slice(4)}`);
  const mine = v.accounts.filter((l) => isInvestment(l.account.kind)), dates = (from: string, to: string) => v.changeDates(from, to, 260, mine), early = addMonths(t.date, 1);
  return {
    ...t, earlyUntil: now < early ? early : null, expected: between(points, now, 'cents'), newAccounts: Math.max(0, investmentAccounts(v, now) - accounts),
    /** Up to two years of real balances from before the projection began. */
    before: dates(addMonths(t.date, -24), t.date).filter((d) => d < t.date && investmentAccounts(v, d) > 0).map((d) => ({ date: d, cents: v.totals(d).investments })),
    history: dates(t.date, now).map((d) => ({ date: d, cents: v.totals(d).investments, expected: between(points, d, 'cents') })),
    /** The next year or so, for the chart. */
    ahead: (ahead < 0 ? points : points.slice(0, ahead + 1)).filter((p) => p.date > now),
  };
}

/** The same answer under the names an iPhone app from before the single goal reads, so it keeps working until it's updated. */
const forOldApps = (r: ReturnType<typeof retire>) => {
  const twice = <T extends { reached: number | null }>(x: T) => ({ ...x, basic: x.reached, full: x.reached });
  return { ...r, need: { ...r.need, basic: r.need.goal, full: r.need.goal }, atFull: r.atTarget, surplusBasic: r.surplus, surplusFull: r.surplus, basicAge: r.goalAge, fullAge: r.goalAge, rates: r.rates.map(twice) };
};

const cents = num(0, 1e13), share = num(0, 0.95), name = { type: 'string', maxLength: 100 };
const schema = obj({
  age: { type: 'integer', minimum: 18, maximum: LAST_AGE }, spend: { type: 'array', maxItems: 100, items: obj({ name, cents: num(0, 1e11), loan: { type: 'boolean' } }, ['name', 'cents']) }, costs: { type: 'array', maxItems: 100, items: obj({ name, cents }) },
  payoff: { type: 'boolean' }, owed: orNull(cents), saving: cents, growth: num(-0.5, 5), tax: share, withdrawal: num(0.001, 0.5), inflation: num(-0.05, 0.5),
  pay: obj({ goal: num(0, 1), salary: cents, bonus: num(0, 10), plan: num(0, 1), planBonus: num(0, 1), hsa: cents, ira: cents, other: cents }),
});
/** Takes files saved before the single goal, too. */
const upgraded = { preValidation: async (req: FastifyRequest) => { const b = req.body as { input?: unknown } | null; if (b?.input) b.input = upgradeRetirement(b.input); } };

/** Today's balances, as far as retirement needs them. */
function factsOf(v: Valuer, date: string) {
  const sum = (...kinds: string[]) => v.accounts.filter((l) => kinds.includes(l.account.kind)).reduce((s, l) => s + (v.value(l, date) ?? 0), 0);
  return { date, investments: v.totals(date).investments, open: sum('brokerage', 'crypto'), mortgage: Math.max(0, -sum('mortgage')) };
}
/** What the Retirement page says you need, for the overview. Null until something is entered there. */
export function retirementGoal(db: Db, v: Valuer, date: string) {
  const r = savedRetirement(db);
  return r && yearlySpend(r) > 0 ? Math.round(needed(r, { ...factsOf(v, date), birthYear: 0 }).goal) : null;
}

export function retirementRoutes(app: FastifyInstance, db: Db) {
  const saved = () => savedRetirement(db);
  const look = (r: Retirement) => {
    const date = today(), v = new Valuer(db), birthYear = getSetting<number | null>(db, 'birthYear', null), facts = factsOf(v, date), own = saved();
    const track = getSetting<Tracked | null>(db, 'retirementTrack', null);
    return { ...facts, birthYear, limits: LIMITS, track: track && pace(track, v, date), result: birthYear === null ? null : forOldApps(retire(r, { ...facts, birthYear }, own ? [own.growth] : [])) };
  };

  app.get('/api/retirement', async () => {
    const own = saved(), input = own ?? { ...blankRetirement, ...getRates(db) };
    // `partialAge` is only for older iPhone apps.
    return { input: { ...input, partialAge: input.age }, started: !!own, ...look(input) };
  });
  /** Works out changed figures without saving them. */
  app.post('/api/retirement/try', { ...body({ input: schema }, ['input']), ...upgraded }, async (req) => look((req.body as { input: Retirement }).input));
  app.put('/api/retirement', { ...body({ input: schema }, ['input']), ...upgraded }, async (req) => { const { input } = req.body as { input: Retirement }; setSetting(db, 'retirement', input); setRates(db, input); return { ok: true }; });
  /** Keeps a copy of the projection as it is now, so later edits and balances can't move it. */
  app.put('/api/retirement/track', body({ on: { type: 'boolean' } }, ['on']), async (req) => {
    if (!(req.body as { on: boolean }).on) { setSetting(db, 'retirementTrack', null); return { ok: true }; }
    const r = saved(), date = today(), v = new Valuer(db), birthYear = getSetting<number | null>(db, 'birthYear', null);
    if (!r || birthYear === null) throw new HttpError(409, 'Save your retirement figures first.');
    const points = trackable(r, { ...factsOf(v, date), birthYear });
    if (points.length < 2) throw new HttpError(409, 'Your target age has arrived, so there is nothing ahead to track.');
    setSetting(db, 'retirementTrack', { date, age: r.age, growth: r.growth, saving: r.saving, inflation: r.inflation, accounts: investmentAccounts(v, date), points } satisfies Tracked);
    return { ok: true };
  });
  app.get('/api/retirement/export', async (_req, reply) => reply.header('content-disposition', `attachment; filename="retirement-${today()}.json"`).send({ retirement: saved() ?? blankRetirement }));
}
