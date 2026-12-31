import { getSetting, setSetting, type Db } from './db.js';
import type { Plan } from './projection.js';
import { allProjects, withProjects } from './projects.js';

// Figures that the Plan and Retirement pages share.

export interface Line { name: string; cents: number; /** The house loan payment, which paying off the house drops. */ loan?: boolean }
/** Rates are fractions and money is in cents, in today's money. `spend` is a month; the rest is a year or one time. */
export interface Retirement {
  age: number; spend: Line[]; costs: Line[];
  /** Swap the loan payment for paying off what is owed. `owed` null means today's mortgage balance. */
  payoff: boolean; owed: number | null;
  saving: number; growth: number; tax: number; withdrawal: number; inflation: number;
  pay: { goal: number; salary: number; bonus: number; plan: number; planBonus: number; hsa: number; ira: number; other: number };
}

const LINES = { loan: 'House loan payment', housing: 'Property tax, insurance and repairs', spend: 'Everyday spending', setAside: 'Monthly savings' };
export const blankRetirement: Retirement = {
  age: 65, spend: [{ name: LINES.loan, cents: 0, loan: true }, { name: LINES.housing, cents: 0 }, { name: LINES.spend, cents: 0 }], costs: [], payoff: false, owed: null,
  saving: 0, growth: 0.07, tax: 0.15, withdrawal: 0.04, inflation: 0.03,
  pay: { goal: 0.15, salary: 0, bonus: 0, plan: 0, planBonus: 0, hsa: 0, ira: 0, other: 0 },
};

/** Figures saved before there was a single goal had a basic and a full one, with a fixed field for each cost. This keeps the full goal, to the cent. */
export function upgradeRetirement(r: any): Retirement {
  if (!r || typeof r !== 'object' || !('fullAge' in r)) return r;
  const used = (l: Line[]) => l.filter((x) => x.cents || x.loan);
  return {
    age: r.fullAge, payoff: r.payoff, owed: r.owed, saving: r.saving, growth: r.growth, tax: r.tax, withdrawal: r.withdrawal, inflation: r.inflation, pay: r.pay,
    spend: used([{ name: LINES.loan, cents: r.loanPayment, loan: true }, { name: LINES.housing, cents: r.housing }, { name: LINES.spend, cents: r.spend }, { name: LINES.setAside, cents: r.setAside }]),
    costs: used([{ name: 'Fixed cost', cents: r.fixed }, { name: 'Health insurance until 65', cents: Math.round((r.health * 12 * Math.max(0, 65 - r.fullAge)) / (1 - r.tax)) }, { name: 'Kids', cents: r.kids }]),
  };
}

// ---- Inflation and withdrawal rate, one pair for everything ----
export interface Rates { inflation: number; withdrawal: number }
const pair = ({ inflation, withdrawal }: Rates): Rates => ({ inflation, withdrawal: Math.max(0.001, withdrawal) });
/** Until they're first saved here, they come from the retirement figures, or else the first plan. */
export function getRates(db: Db): Rates {
  const own = getSetting<Rates | null>(db, 'rates', null) ?? getSetting<Rates | null>(db, 'retirement', null);
  if (own) return pair(own);
  const first = db.prepare('SELECT plan FROM scenarios ORDER BY id LIMIT 1').get() as { plan: string } | undefined;
  return pair(first ? JSON.parse(first.plan) : blankRetirement);
}
export const setRates = (db: Db, r: Rates) => setSetting(db, 'rates', pair(r));

export function savedRetirement(db: Db): Retirement | null {
  const r = getSetting<unknown>(db, 'retirement', null);
  return r ? { ...upgradeRetirement(r), ...getRates(db) } : null;
}
export const yearlySpend = (r: Retirement) => 12 * r.spend.reduce((s, l) => s + (r.payoff && l.loan ? 0 : l.cents), 0);

/** Spending as the Retirement page has it, from the year after the one you retire at the end of. */
export function retirementSpending(db: Db): Plan['spending'] {
  const r = savedRetirement(db), born = getSetting<number | null>(db, 'birthYear', null);
  return r && born !== null ? { from: born + r.age + 1, yearly: yearlySpend(r), tax: r.tax, linked: true } : null;
}
/** Brings what a plan takes from projects and the Retirement page up to date. Where there's nothing left to follow, the last figures stay as typed-in ones. */
export function linkedPlan(db: Db): (p: Plan) => Plan {
  const projects = allProjects(db), spending = retirementSpending(db);
  return (p) => {
    const plan = withProjects(p, projects);
    if (!plan.spending?.linked) return plan;
    const { linked, ...last } = plan.spending;
    return { ...plan, spending: spending ?? last };
  };
}
/** Saved plans, ready to use. */
export function savedPlans(db: Db) {
  const link = linkedPlan(db), rates = getRates(db);
  return (db.prepare('SELECT id, name, plan FROM scenarios ORDER BY id').all() as { id: number; name: string; plan: string }[]).map((s) => ({ ...s, plan: link({ ...JSON.parse(s.plan), ...rates }) }));
}
