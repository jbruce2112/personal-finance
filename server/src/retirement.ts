import type { FastifyInstance } from 'fastify';
import { getSetting, setSetting, type Db } from './db.js';
import { body, HttpError } from './http.js';
import { today } from './import/values.js';
import { num, obj, orNull, startOf } from './plans.js';
import { project, type Row } from './projection.js';
import { allProjects, withProjects } from './projects.js';
import { Valuer } from './valuation.js';

/** Rates are fractions and money is in cents, in today's money. Spending, health and housing are a month; the rest is a year or one time. */
export interface Retirement {
  loanPayment: number; housing: number; spend: number; setAside: number;
  tax: number; withdrawal: number; fixed: number; health: number; kids: number;
  /** Swap the loan payment for paying off what is owed. `owed` null means today's mortgage balance. */
  payoff: boolean; owed: number | null;
  saving: number; growth: number; inflation: number; partialAge: number;
  laterSaving: number; laterGrowth: number; fullAge: number;
  pay: { goal: number; salary: number; bonus: number; plan: number; planBonus: number; hsa: number; ira: number; other: number };
}
export interface Facts { date: string; birthYear: number; investments: number; /** Investments outside retirement accounts and HSAs. */ open: number; mortgage: number }

export const blankRetirement: Retirement = {
  loanPayment: 0, housing: 0, spend: 0, setAside: 0, tax: 0.15, withdrawal: 0.04, fixed: 0, health: 0, kids: 0, payoff: false, owed: null,
  saving: 0, growth: 0.07, inflation: 0.03, partialAge: 65, laterSaving: 0, laterGrowth: 0.07, fullAge: 65,
  pay: { goal: 0.15, salary: 0, bonus: 0, plan: 0, planBonus: 0, hsa: 0, ira: 0, other: 0 },
};
/** The newest yearly limits known, for people under 50. From IRS announcements; update them each autumn. */
export const LIMITS = { year: 2027, plan: 2550000, ira: 750000, hsaSelf: 450000, hsaFamily: 900000 };
const RATES = [0.07, 0.1, 0.15], LAST_AGE = 100, MEDICARE = 65, OPENS = 59.5;

/** How much of `year` is still ahead of `date`. On 31 December there is none, as in plans. */
const yearsUntil = (date: string, year: number) => {
  const y = +date.slice(0, 4), part = (Date.UTC(y, 11, 31) - Date.parse(date)) / (Date.UTC(y, 11, 31) - Date.UTC(y - 1, 11, 31));
  return year - y + part;
};

/** What you'll need, in today's money. */
export function needed(r: Retirement, f: Facts) {
  const annual = 12 * ((r.payoff ? 0 : r.loanPayment) + r.housing + r.spend + r.setAside), gross = annual / (1 - r.tax);
  const health = (r.health * 12 * Math.max(0, MEDICARE - r.fullAge)) / (1 - r.tax), owed = r.payoff ? r.owed ?? f.mortgage : 0;
  const pot = gross / r.withdrawal, basic = pot + r.fixed + health + owed;
  return { annual, gross, pot, health, owed, basic, full: basic + r.kids };
}

/**
 * Savings at each year-end, in today's money. Growth after inflation is (1 + growth) / (1 + inflation) − 1.
 * With years between partial and full retirement, the second set of savings and growth takes over after the first.
 */
export function savings(r: Retirement, f: Facts, growth = r.growth) {
  const y0 = +f.date.slice(0, 4), rows = [{ date: f.date, age: y0 - f.birthYear, cents: f.investments }];
  for (let y = y0; y - f.birthYear <= Math.max(LAST_AGE, y0 - f.birthYear + 1); y++) {
    const part = y > y0 ? 1 : yearsUntil(f.date, y0);
    if (part <= 0) continue;
    const age = y - f.birthYear, later = r.fullAge > r.partialAge && age > r.partialAge;
    const real = (1 + (later ? r.laterGrowth : growth)) / (1 + r.inflation);
    rows.push({ date: `${y}-12-31`, age, cents: rows.at(-1)!.cents * real ** part + (later ? r.laterSaving : r.saving) * part });
  }
  return rows;
}

type Points = { date: string; age: number; cents: number }[];
/** The balance at the end of the year you turn `age`, or today's once that has passed. */
const at = (p: Points, age: number) => (age <= p[0].age ? p[0] : p.find((x) => x.age === age && x.date.endsWith('-12-31')))?.cents ?? null;
const reach = (p: Points, goal: number) => p.find((x) => x.cents >= goal)?.age ?? null;
const whole = <T extends Record<string, number>>(o: T) => Object.fromEntries(Object.entries(o).map(([k, v]) => [k, Math.round(v)])) as T;

export function retire(r: Retirement, f: Facts, rates: number[] = [], plan: { name: string; rows: Row[] } | null = null) {
  const n = needed(r, f), me = savings(r, f), now = me[0].age, target = Math.max(now, r.fullAge);
  const atPartial = at(me, r.partialAge)!, atFull = at(me, r.fullAge)!;
  const line = plan && plan.rows.map((x) => ({ date: x.date, age: x.year - f.birthYear, cents: x.investments / (1 + r.inflation) ** (x.date === f.date ? 0 : yearsUntil(f.date, x.year)) }));
  const row = (p: Points) => { const cents = at(p, r.fullAge); return { cents: cents === null ? null : Math.round(cents), basic: reach(p, n.basic), full: reach(p, n.full) }; };
  const full = reach(me, n.full), last = Math.min(LAST_AGE, Math.max(now + 10, target + 3, (full ?? target) + 3, line?.at(-1)!.age ?? 0));
  const bridgeYears = Math.max(0, OPENS - target);
  const p = r.pay, planPay = p.salary * p.plan, planBonus = p.salary * p.bonus * p.planBonus, income = p.salary * (1 + p.bonus), saved = planPay + planBonus + p.hsa + p.ira + p.other;
  return {
    age: now, target, need: whole(n), atPartial: Math.round(atPartial), atFull: Math.round(atFull),
    surplusBasic: Math.round(atPartial - n.basic), surplusFull: Math.round(atFull - n.full),
    basicAge: reach(me, n.basic), fullAge: full, progress: n.full > 0 ? f.investments / n.full : null,
    points: me.filter((x) => x.age <= last).map((x) => ({ ...x, cents: Math.round(x.cents) })),
    rates: [...new Set([...RATES, ...rates, r.growth])].sort((a, b) => b - a).map((growth) => ({ growth, ...row(savings(r, f, growth)) })),
    plan: line && { name: plan.name, lastAge: line.at(-1)!.age, ...row(line), points: line.map((x) => ({ ...x, cents: Math.round(x.cents) })) },
    bridge: { years: bridgeYears, need: Math.round(bridgeYears * (n.gross + (r.health * 12) / (1 - r.tax)) + r.fixed + n.owed), have: Math.round(f.investments > 0 ? (atFull * f.open) / f.investments : 0) },
    pay: { ...whole({ income, goal: income * p.goal, planPay, planBonus, plan: planPay + planBonus, saved }), share: income > 0 ? saved / income : null },
  };
}

const cents = num(0, 1e13), monthly = num(0, 1e11), share = num(0, 0.95), growth = num(-0.5, 5), age = { type: 'integer', minimum: 18, maximum: LAST_AGE };
const schema = obj({
  loanPayment: monthly, housing: monthly, spend: monthly, setAside: monthly, tax: share, withdrawal: num(0.001, 0.5), fixed: cents, health: monthly, kids: cents,
  payoff: { type: 'boolean' }, owed: orNull(cents), saving: cents, growth, inflation: num(-0.05, 0.5), partialAge: age, laterSaving: cents, laterGrowth: growth, fullAge: age,
  pay: obj({ goal: num(0, 1), salary: cents, bonus: num(0, 10), plan: num(0, 1), planBonus: num(0, 1), hsa: cents, ira: cents, other: cents }),
});

export function retirementRoutes(app: FastifyInstance, db: Db) {
  const saved = () => getSetting<Retirement | null>(db, 'retirement', null);
  const check = (r: Retirement) => { if (r.fullAge < r.partialAge) throw new HttpError(400, 'Full retirement can’t come before partial retirement.'); return r; };
  /** `planId` picks the plan to compare with. Without one it is the plan being tracked, or else the first. */
  const look = (r: Retirement, planId?: number) => {
    const date = today(), v = new Valuer(db), start = startOf(v, date), birthYear = getSetting<number | null>(db, 'birthYear', null);
    const sum = (...kinds: string[]) => start.accounts.filter((a) => kinds.includes(a.kind)).reduce((s, a) => s + a.cents, 0);
    const plans = db.prepare('SELECT id, name, plan FROM scenarios ORDER BY id').all() as { id: number; name: string; plan: string }[];
    const tracked = getSetting<{ scenarioId: number } | null>(db, 'track', null)?.scenarioId, pick = planId === 0 ? undefined : plans.find((p) => p.id === planId) ?? plans.find((p) => p.id === tracked) ?? plans[0];
    const facts = { date, investments: v.totals(date).investments, open: sum('brokerage', 'crypto'), mortgage: Math.max(0, -sum('mortgage')) };
    const own = saved();
    return {
      ...facts, birthYear, limits: LIMITS, plans: plans.map(({ id, name }) => ({ id, name })), planId: pick?.id ?? 0,
      result: birthYear === null ? null : retire(r, { ...facts, birthYear }, own ? [own.growth] : [], pick ? { name: pick.name, rows: project(start, withProjects(JSON.parse(pick.plan), allProjects(db))) } : null),
    };
  };
  const planId = { type: 'integer', minimum: 0 };

  app.get('/api/retirement', { schema: { querystring: { type: 'object', properties: { planId } } } }, async (req) => {
    const own = saved(), input = own ?? blankRetirement;
    return { input, started: !!own, ...look(input, (req.query as { planId?: number }).planId) };
  });
  /** Works out changed figures without saving them. */
  app.post('/api/retirement/try', body({ input: schema, planId }, ['input']), async (req) => { const b = req.body as any; return look(check(b.input), b.planId); });
  app.put('/api/retirement', body({ input: schema }, ['input']), async (req) => { setSetting(db, 'retirement', check((req.body as any).input)); return { ok: true }; });
  app.get('/api/retirement/export', async (_req, reply) => reply.header('content-disposition', `attachment; filename="retirement-${today()}.json"`).send({ retirement: saved() ?? blankRetirement }));
}
