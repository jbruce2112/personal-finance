import type { FastifyInstance, FastifyRequest } from 'fastify';
import { getSetting, setSetting, type Db } from './db.js';
import { blankRetirement, getRates, savedPlans, savedRetirement, setRates, upgradeRetirement, yearlySpend, type Retirement } from './figures.js';
import { body } from './http.js';
import { today } from './import/values.js';
import { num, obj, orNull, startOf } from './plans.js';
import { project, type Row } from './projection.js';
import { Valuer } from './valuation.js';

export interface Facts { date: string; birthYear: number; investments: number; /** Investments outside retirement accounts and HSAs. */ open: number; mortgage: number }

/** The newest yearly limits known, for people under 50. From IRS announcements; update them each autumn. */
export const LIMITS = { year: 2027, plan: 2550000, ira: 750000, hsaSelf: 450000, hsaFamily: 900000 };
const RATES = [0.07, 0.1, 0.15], LAST_AGE = 100, OPENS = 59.5;

/** How much of `year` is still ahead of `date`. On 31 December there is none, as in plans. */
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

export function retire(r: Retirement, f: Facts, rates: number[] = [], plan: { name: string; rows: Row[] } | null = null) {
  const n = needed(r, f), me = savings(r, f), now = me[0].age, target = Math.max(now, r.age), atTarget = at(me, r.age)!;
  const line = plan && plan.rows.map((x) => ({ date: x.date, age: x.year - f.birthYear, cents: x.investments / (1 + r.inflation) ** (x.date === f.date ? 0 : yearsUntil(f.date, x.year)) }));
  const row = (p: Points) => { const cents = at(p, r.age); return { cents: cents === null ? null : Math.round(cents), reached: reach(p, n.goal) }; };
  const goalAge = reach(me, n.goal), last = Math.min(LAST_AGE, Math.max(now + 10, target + 3, (goalAge ?? target) + 3, line?.at(-1)!.age ?? 0));
  const bridgeYears = Math.max(0, OPENS - target);
  const p = r.pay, planPay = p.salary * p.plan, planBonus = p.salary * p.bonus * p.planBonus, income = p.salary * (1 + p.bonus), saved = planPay + planBonus + p.hsa + p.ira + p.other;
  return {
    age: now, target, need: whole(n), atTarget: Math.round(atTarget), surplus: Math.round(atTarget - n.goal),
    goalAge, progress: n.goal > 0 ? f.investments / n.goal : null,
    points: me.filter((x) => x.age <= last).map((x) => ({ ...x, cents: Math.round(x.cents) })),
    rates: [...new Set([...RATES, ...rates, r.growth])].sort((a, b) => b - a).map((growth) => ({ growth, ...row(savings(r, f, growth)) })),
    plan: line && { name: plan.name, lastAge: line.at(-1)!.age, ...row(line), points: line.map((x) => ({ ...x, cents: Math.round(x.cents) })) },
    bridge: { years: bridgeYears, need: Math.round(bridgeYears * n.gross + n.costs + n.owed), have: Math.round(f.investments > 0 ? (atTarget * f.open) / f.investments : 0) },
    pay: { ...whole({ income, goal: income * p.goal, planPay, planBonus, plan: planPay + planBonus, saved }), share: income > 0 ? saved / income : null },
  };
}

/** The same answer under the names an iPhone app from before the single goal reads, so it keeps working until it's updated. */
const forOldApps = (r: ReturnType<typeof retire>) => {
  const twice = <T extends { reached: number | null }>(x: T) => ({ ...x, basic: x.reached, full: x.reached });
  return { ...r, need: { ...r.need, basic: r.need.goal, full: r.need.goal }, atFull: r.atTarget, surplusBasic: r.surplus, surplusFull: r.surplus, basicAge: r.goalAge, fullAge: r.goalAge, rates: r.rates.map(twice), plan: r.plan && twice(r.plan) };
};

const cents = num(0, 1e13), share = num(0, 0.95), name = { type: 'string', maxLength: 100 };
const schema = obj({
  age: { type: 'integer', minimum: 18, maximum: LAST_AGE }, spend: { type: 'array', maxItems: 100, items: obj({ name, cents: num(0, 1e11), loan: { type: 'boolean' } }, ['name', 'cents']) }, costs: { type: 'array', maxItems: 100, items: obj({ name, cents }) },
  payoff: { type: 'boolean' }, owed: orNull(cents), saving: cents, growth: num(-0.5, 5), tax: share, withdrawal: num(0.001, 0.5), inflation: num(-0.05, 0.5),
  pay: obj({ goal: num(0, 1), salary: cents, bonus: num(0, 10), plan: num(0, 1), planBonus: num(0, 1), hsa: cents, ira: cents, other: cents }),
});
/** Takes files saved before the single goal, too. */
const upgraded = { preValidation: async (req: FastifyRequest) => { const b = req.body as { input?: unknown } | null; if (b?.input) b.input = upgradeRetirement(b.input); } };

export function retirementRoutes(app: FastifyInstance, db: Db) {
  const saved = () => savedRetirement(db);
  /** `planId` picks the plan to compare with. Without one it is the plan being tracked, or else the first. */
  const look = (r: Retirement, planId?: number) => {
    const date = today(), v = new Valuer(db), start = startOf(v, date), birthYear = getSetting<number | null>(db, 'birthYear', null);
    const sum = (...kinds: string[]) => start.accounts.filter((a) => kinds.includes(a.kind)).reduce((s, a) => s + a.cents, 0);
    const plans = savedPlans(db);
    const tracked = getSetting<{ scenarioId: number } | null>(db, 'track', null)?.scenarioId, pick = planId === 0 ? undefined : plans.find((p) => p.id === planId) ?? plans.find((p) => p.id === tracked) ?? plans[0];
    const facts = { date, investments: v.totals(date).investments, open: sum('brokerage', 'crypto'), mortgage: Math.max(0, -sum('mortgage')) };
    const own = saved();
    return {
      ...facts, birthYear, limits: LIMITS, plans: plans.map(({ id, name }) => ({ id, name })), planId: pick?.id ?? 0,
      result: birthYear === null ? null : forOldApps(retire(r, { ...facts, birthYear }, own ? [own.growth] : [], pick ? { name: pick.name, rows: project(start, pick.plan) } : null)),
    };
  };
  const planId = { type: 'integer', minimum: 0 };

  app.get('/api/retirement', { schema: { querystring: { type: 'object', properties: { planId } } } }, async (req) => {
    const own = saved(), input = own ?? { ...blankRetirement, ...getRates(db) };
    // `partialAge` is only for older iPhone apps.
    return { input: { ...input, partialAge: input.age }, started: !!own, ...look(input, (req.query as { planId?: number }).planId) };
  });
  /** Works out changed figures without saving them. */
  app.post('/api/retirement/try', { ...body({ input: schema, planId }, ['input']), ...upgraded }, async (req) => { const b = req.body as any; return look(b.input, b.planId); });
  app.put('/api/retirement', { ...body({ input: schema }, ['input']), ...upgraded }, async (req) => { const { input } = req.body as { input: Retirement }; setSetting(db, 'retirement', input); setRates(db, input); return { ok: true }; });
  app.get('/api/retirement/export', async (_req, reply) => reply.header('content-disposition', `attachment; filename="retirement-${today()}.json"`).send({ retirement: saved() ?? blankRetirement }));
}
