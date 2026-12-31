import { isDebt, isInvestment, KINDS, type Kind } from './db.js';

/** Rates are fractions (0.07 is 7%), money is in cents, and every amount is in the money of its own year unless noted. */
export interface HoldingRule {
  key: string;
  growth: number;
  /** From `year` on: a new growth rate, and optionally the price at the end of that year. */
  changes: { year: number; growth: number; price: number | null }[];
  /** `amount` is shares or cents a year, going up by `increase` each year after `from`. */
  sales: { from: number; to: number | null; unit: 'shares' | 'dollars'; amount: number; increase: number }[];
  /** Share of the whole sale that goes to tax. */
  tax: number;
}
export interface Plan {
  endYear: number;
  inflation: number;
  withdrawal: number;
  /** By account id. `yearly` is what you add, or for a debt what you pay. */
  accounts: Record<string, { growth?: number; yearly?: number }>;
  raise: number;
  saveUntil: number | null;
  transferGrowth: number;
  holdings: HoldingRule[];
  /** `yearly` is in today's money and after tax. When `linked`, all three follow the Retirement page. */
  spending: { from: number; yearly: number; tax: number; linked?: boolean } | null;
  /** With `projectId`, the name and cost are the project's. */
  events: { year: number; label: string; cents: number; projectId?: number }[];
  drop: { year: number; pct: number } | null;
}
export interface Goal { id: number; name: string; cents: number; basis: 'net' | 'investments'; year: number | null; inflate: number }

export interface Start {
  date: string;
  accounts: { id: number; kind: Kind; cents: number; holdings: { key: string; quantity: number; cents: number }[] }[];
}
export interface HoldingRow { key: string; price: number; sold: number; gross: number; tax: number; shares: number; cents: number }
export interface Row {
  date: string; year: number; net: number; assets: number; debts: number; investments: number; transfer: number;
  /** Divide by this to get today's money. */
  inflation: number;
  spent: number; short: number; income: number; holdings: HoldingRow[];
}

export const DEFAULT_GROWTH: Record<Kind, number> = {
  checking: 0, savings: 0.03, cash: 0, brokerage: 0.07, retirement: 0.07, hsa: 0.07, crypto: 0,
  property: 0.03, vehicle: -0.1, other_asset: 0, credit_card: 0, loan: 0, mortgage: 0,
};
export const defaultPlan = (year: number): Plan => ({
  endYear: year + 20, inflation: 0.03, withdrawal: 0.04, accounts: {}, raise: 0, saveUntil: null, transferGrowth: 0.07,
  holdings: [], spending: null, events: [], drop: null,
});

/**
 * Steps from the start date to each year-end. Within a year: growth, a market drop, contributions,
 * planned sales, one-time amounts, then spending. The current year counts only for the part that is left.
 */
export function project(start: Start, plan: Plan, until = plan.endYear): Row[] {
  const y0 = +start.date.slice(0, 4);
  const rules = new Map(plan.holdings.map((r) => [r.key, r]));
  const held = new Map<string, { rule: HoldingRule; shares: number; price: number }>();
  const pots = start.accounts.map((a) => {
    let cents = a.cents;
    for (const h of a.holdings) {
      const rule = rules.get(h.key);
      if (!rule || h.quantity <= 0 || h.cents <= 0) continue;
      const cur = held.get(h.key) ?? { rule, shares: 0, price: 0 };
      cur.price = (cur.price * cur.shares + h.cents) / (cur.shares + h.quantity);
      cur.shares += h.quantity;
      held.set(h.key, cur);
      cents -= h.cents;
    }
    const own = plan.accounts[a.id] ?? {};
    return { kind: a.kind, cents, growth: own.growth ?? DEFAULT_GROWTH[a.kind], yearly: own.yearly ?? 0 };
  });
  let transfer = 0;

  const spendable = (k: Kind) => KINDS[k] === 'cash' || isInvestment(k);
  /** Takes money evenly from cash, investments and the transfer account. Returns what could not be covered. */
  const take = (need: number): number => {
    const from = pots.filter((p) => spendable(p.kind) && p.cents > 0);
    const total = from.reduce((s, p) => s + p.cents, transfer) + [...held.values()].reduce((s, h) => s + h.shares * h.price, 0);
    const share = total > 0 ? Math.min(1, need / total) : 0;
    for (const p of from) p.cents *= 1 - share;
    for (const h of held.values()) h.shares *= 1 - share;
    transfer *= 1 - share;
    return Math.max(0, need - total);
  };

  const row = (date: string, inflation: number, extra: Partial<Row> = {}, moves = new Map<string, Partial<HoldingRow>>()): Row => {
    let assets = 0, debts = 0, investments = transfer;
    for (const p of pots) {
      if (p.cents >= 0) assets += p.cents; else debts += p.cents;
      if (isInvestment(p.kind)) investments += p.cents;
    }
    const holdings = [...held].map(([key, h]) => ({ key, price: h.price / 100, sold: 0, gross: 0, tax: 0, ...moves.get(key), shares: h.shares, cents: Math.round(h.shares * h.price) }));
    const heldCents = holdings.reduce((s, h) => s + h.cents, 0);
    assets += transfer + heldCents;
    investments += heldCents;
    const r = Math.round;
    return { date, year: +date.slice(0, 4), net: r(assets + debts), assets: r(assets), debts: r(debts), investments: r(investments), transfer: r(transfer), inflation, spent: 0, short: 0, income: r(investments * plan.withdrawal), ...extra, holdings };
  };

  const rows = [row(start.date, 1)];
  let elapsed = 0;
  for (let y = y0; y <= until; y++) {
    // The part of this year still ahead. On 31 December there is none, so the start already is the year-end.
    const part = y > y0 ? 1 : (Date.UTC(y, 11, 31) - Date.parse(start.date)) / (Date.UTC(y, 11, 31) - Date.UTC(y - 1, 11, 31));
    if (part <= 0) continue;
    elapsed += part;
    const inflation = (1 + plan.inflation) ** elapsed, drop = plan.drop?.year === y ? 1 - plan.drop.pct : 1;
    const saving = plan.saveUntil === null || y <= plan.saveUntil, raise = (1 + plan.raise) ** Math.max(0, y - y0 - 1);

    transfer *= (1 + plan.transferGrowth) ** part * drop;
    for (const p of pots) {
      if (isDebt(p.kind)) {
        // Loans charge interest monthly on what is left, and stop when they are paid off.
        for (let m = Math.round(12 * part); m > 0 && p.cents < 0; m--) p.cents = Math.min(0, p.cents * (1 + p.growth / 12) + p.yearly / 12);
        continue;
      }
      if (p.cents > 0) p.cents *= (1 + p.growth) ** part * (isInvestment(p.kind) ? drop : 1);
      if (saving) p.cents += p.yearly * raise * part;
    }

    const moves = new Map<string, Partial<HoldingRow>>();
    for (const [key, h] of held) {
      const change = h.rule.changes.filter((c) => c.year <= y).sort((a, b) => a.year - b.year).at(-1);
      h.price = change?.price != null && change.year === y ? change.price * 100 : h.price * (1 + (change?.growth ?? h.rule.growth)) ** part;
      h.price *= drop;
      let sold = 0;
      for (const s of h.rule.sales) {
        if (y < s.from || (s.to !== null && y > s.to) || h.price <= 0) continue;
        const amount = Math.max(0, s.amount + s.increase * (y - s.from));
        sold += s.unit === 'shares' ? amount : amount / h.price;
      }
      sold = Math.min(sold, h.shares);
      h.shares -= sold;
      const gross = sold * h.price, tax = gross * h.rule.tax;
      transfer += gross - tax;
      moves.set(key, { price: h.price / 100, sold, gross: Math.round(gross), tax: Math.round(tax) });
    }

    let short = 0;
    for (const e of plan.events) if (e.year === y) { if (e.cents > 0) transfer += e.cents; else short += take(-e.cents); }
    let spent = 0;
    if (plan.spending && y >= plan.spending.from) {
      spent = (plan.spending.yearly * inflation * part) / (1 - plan.spending.tax);
      short += take(spent);
    }
    rows.push(row(`${y}-12-31`, inflation, { spent: Math.round(spent), short: Math.round(short) }, moves));
  }
  return rows;
}

export const goalTarget = (g: Pick<Goal, 'cents' | 'inflate'>, r: Row) => (g.inflate ? g.cents * r.inflation : g.cents);

export function checkGoal(g: Goal, rows: Row[]) {
  const reached = rows.find((r) => r[g.basis] >= goalTarget(g, r)), due = g.year === null ? undefined : rows.find((r) => r.date === `${g.year}-12-31`) ?? (g.year === rows[0].year ? rows[0] : undefined);
  return {
    id: g.id, reached: reached?.date ?? null, done: reached === rows[0],
    /** How far over or under the goal is in its target year. */
    margin: due ? Math.round(due[g.basis] - goalTarget(g, due)) : null,
  };
}

/** The whole answer for one plan: rows up to its last year, with goals looked at as far out as they need. */
export function runPlan(start: Start, plan: Plan, goals: Goal[]) {
  const y0 = +start.date.slice(0, 4), all = project(start, plan, Math.max(plan.endYear, ...goals.map((g) => g.year ?? 0)));
  const rows = all.filter((r) => r.year <= Math.max(plan.endYear, y0));
  return { rows, goals: goals.map((g) => checkGoal(g, all)), runsOut: rows.find((r) => r.short > 0)?.year ?? null };
}
