import { getSetting, isInvestment, KINDS, setSetting, type Db } from './db.js';
import { amortizes } from './loans.js';
import { lastOn, type Loaded, type Valuer } from './valuation.js';

/**
 * What the cash plan reads from the accounts instead of asking for it again. `since` is the day it starts: what was
 * typed into the plan before then stays as it was.
 */
export interface FundLink { accountId: number; /** One holding in the account, or null for all of it. */ key: string | null; since: string }
export interface LoanLink { accountId: number; since: string }
export interface Follow { fund: FundLink | null; loan: LoanLink | null }
export const NO_FOLLOW: Follow = { fund: null, loan: null };
/** A real balance that came from an account. */
export interface Followed { date: string; of: 'fund' | 'loan'; cents: number; from: string; accountId: number }

const canFund = (l: Loaded) => ['cash', 'investments'].includes(KINDS[l.account.kind]);
const byId = (v: Valuer, id: number | undefined) => v.accounts.find((l) => l.account.id === id);
/** The followed accounts, without one that is gone or has become another kind. */
export const fundOf = (v: Valuer, f: Follow) => { const l = byId(v, f.fund?.accountId); return l && canFund(l) ? l : null; };
export const loanOf = (v: Valuer, f: Follow) => { const l = byId(v, f.loan?.accountId); return l && amortizes(l.account.kind) ? l : null; };

/** The days an account says what it holds: each balance or list, and the last transaction of each month. */
function days(l: Loaded, to: string): string[] {
  const months = new Map(l.txns.filter((t) => t.date <= to).map((t) => [t.date.slice(0, 7), t.date]));
  return [...new Set([...l.anchors.map((a) => a.date), ...months.values()])].filter((d) => d <= to).sort();
}
/** What the account, or one holding in it, is worth on `d`. Null when a plain balance doesn't say what the holding is. */
function worth(v: Valuer, l: Loaded, key: string | null, d: string): number | null {
  if (key === null) return v.value(l, d);
  return v.positions(l, d)?.rows.reduce((s, p) => (p.key === key ? s + v.positionCents(p, d) : s), 0) ?? null;
}
const holdingName = (l: Loaded, key: string) => { const p = l.anchors.flatMap((a) => a.set ?? []).findLast((x) => x.key === key); return p ? p.symbol || p.name : key.slice(2); };
const label = (l: Loaded, key: string | null) => (key === null ? l.account.name : `${holdingName(l, key)} in ${l.account.name}`);

/** Every real balance the accounts give, up to `now`. */
export function followed(v: Valuer, f: Follow, now: string): Followed[] {
  const out: Followed[] = [], fund = fundOf(v, f), loan = loanOf(v, f);
  const add = (of: 'fund' | 'loan', l: Loaded, since: string, key: string | null) => {
    for (const date of days(l, now)) {
      const cents = date < since ? null : worth(v, l, key, date);
      if (cents !== null) out.push({ date, of, cents: of === 'loan' ? Math.max(0, 0 - cents) : cents, from: label(l, key), accountId: l.account.id });
    }
  };
  if (fund) add('fund', fund, f.fund!.since, f.fund!.key);
  if (loan) add('loan', loan, f.loan!.since, null);
  return out;
}

/** The day a new link starts: the last day the account said what it holds, or today. */
export function startsOn(v: Valuer, l: Loaded, key: string | null, now: string): string {
  return days(l, now).findLast((d) => worth(v, l, key, d) !== null) ?? now;
}

/** What can be followed, and what is. */
export function choices(v: Valuer, f: Follow, now: string) {
  const fund = fundOf(v, f), loan = loanOf(v, f), seen = (l: Loaded, is: Loaded | null) => !l.account.closed || l === is;
  const about = (l: Loaded, key: string | null, since: string) => ({ accountId: l.account.id, key, label: label(l, key), since, asOf: startsOn(v, l, key, now) });
  return {
    fund: fund && about(fund, f.fund!.key, f.fund!.since),
    loan: loan && { ...about(loan, null, f.loan!.since), terms: loan.account.loan },
    funds: v.accounts.filter((l) => canFund(l) && seen(l, fund)).flatMap((l) => {
      const held = isInvestment(l.account.kind) ? new Map((l.anchors[lastOn(l.anchors, now)]?.set ?? []).map((p) => [p.key, p.key as string | null])) : new Map<string, string | null>();
      if (l === fund && f.fund!.key) held.set(f.fund!.key, f.fund!.key);
      return [null, ...held.values()].map((key) => ({ accountId: l.account.id, key, label: label(l, key), cents: worth(v, l, key, now) }));
    }),
    loans: v.accounts.filter((l) => amortizes(l.account.kind) && seen(l, loan)).map((l) => ({ accountId: l.account.id, label: l.account.name })),
  };
}

/** Forgets links to accounts that no longer exist. SQLite can give a deleted account's id to the next new one. */
export function pruneFollow(db: Db) {
  const s = getSetting<{ follow?: Follow } | null>(db, 'cash', null), f = s?.follow;
  if (!f) return;
  const gone = (l: { accountId: number } | null) => l && !db.prepare('SELECT 1 FROM accounts WHERE id = ?').get(l.accountId);
  if (gone(f.fund) || gone(f.loan)) setSetting(db, 'cash', { ...s, follow: { fund: gone(f.fund) ? null : f.fund, loan: gone(f.loan) ? null : f.loan } });
}
