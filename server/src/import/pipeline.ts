import { createHash } from 'node:crypto';
import { pruneFollow } from '../follow.js';
import { isDebt, isInvestment, KINDS, prunePlans, securityKey, type Db, type Kind } from '../db.js';
import { readGrid, splitTables } from './grid.js';
import { parseFile } from './parse.js';
import { ImportError, type ParsedFile, type Section, type SectionOptions, type SectionResult, type SignMode, type Txn } from './types.js';
import { normText } from './values.js';

export type Target = { accountId: number } | { create: { name: string; kind: Kind } } | { skip: true };
export interface ImportOptions {
  sections?: Record<string, SectionOptions>;
  accounts?: Record<string, Target>;
  signs?: Record<string, SignMode>;
  include?: string[];
  exclude?: string[];
}
type State = 'new' | 'duplicate' | 'possible';
export interface PreviewTxn extends Txn { key: string; state: State; selected: boolean; match?: string }

export interface Preview {
  id: number; filename: string; format: string;
  previously: string | null;
  sections: (Pick<SectionResult, 'name' | 'signature' | 'kind' | 'editable' | 'headers' | 'sample' | 'mapping' | 'dateOrder' | 'positionsDate' | 'issues' | 'warnings'> & { index: number; skipped: boolean; remembered: boolean })[];
  accounts: {
    hint: string; linkKey: string; target: Target; remembered: boolean; sign: SignMode; signReason: string | null; flipped: boolean; hasTransactions: boolean; counts: Record<string, number>;
    /** A debt whose bank gave its balance as a positive number, so only the person knows whether it's owed. */
    credit: boolean;
    /** Accounts this could be, when it would otherwise become a new one that counts the same money twice. */
    similar: { id: number; name: string }[];
    warnings: string[];
  }[];
  transactions: PreviewTxn[];
  /** Rows here that are already stored, so undoing the import that added them can keep them. */
  shared: { txns: number[]; balances: number[] };
  /** How signs were settled, to read the next file the same way. */
  signs: { hint: string; source: string; mode: 'normal' | 'flipped'; chosen: boolean; forget: boolean }[];
  positions: { key: string; hint: string; symbol: string; name: string; quantity: number; price: number | null; valueCents: number | null; costCents: number | null; date: string; factor: number; secKey: string; selected: boolean }[];
  balances: { key: string; hint: string; date: string; cents: number; state: State; selected: boolean; derived: boolean }[];
  warnings: string[];
  totals: { new: number; duplicate: number; possible: number; positions: number; balances: number; errors: number; skipped: number };
}

/** A workbook tab that holds plans, not records. Importing one would add made-up accounts to net worth. */
const PLAN_TAB = /\b(plans?|planning|planner|budgets?|forecasts?|projections?|projected|scenarios?|what if)\b/;

/** File names that don't say whose they are. Several banks can use the same one. */
const GENERIC = new Set('all my recent account accounts bank transaction transactions trans activity history export exported download downloads statement statements data report csv file positions holdings portfolio balance balances imported'.split(' '));
const isGeneric = (hint: string) => normText(hint).split(' ').every((w) => GENERIC.has(w) || /^\d{1,2}$/.test(w));

const compact = (s: string) => normText(s).replace(/ /g, '');

export function guessKind<T = Kind>(hint: string, fallback: T): Kind | T {
  // "Credit Union Checking" and "Discover Savings" aren't cards.
  const h = ` ${normText(hint).replace(/\b(credit union|debit card)\b/g, ' ')} `, bank = /saving|checking|chequing|money market/.test(h);
  const rules: [RegExp, Kind][] = [
    [/mortgage/, 'mortgage'], [/\b(heloc|loan|student|auto loan)\b/, 'loan'],
    [/\b(credit|visa|mastercard|amex|discover|card)\b/, 'credit_card'],
    [/401|403b|457|\bira\b|roth|retire|pension|\btsp\b/, 'retirement'], [/\bhsa\b|health savings/, 'hsa'],
    [/crypto|bitcoin|coinbase|wallet|kraken/, 'crypto'], [/brokerage|invest|individual|taxable|portfolio|stocks/, 'brokerage'],
    [/saving|money market|\bcd\b/, 'savings'], [/checking|chequing/, 'checking'],
    [/\b(home|house|condo|property|real estate)\b/, 'property'], [/\b(car|vehicle|truck)\b/, 'vehicle'],
  ];
  return rules.find(([r, k]) => r.test(h) && !(k === 'credit_card' && bank))?.[1] ?? fallback;
}

/** Whether a name says debt or not, or null when it doesn't say. */
function saysDebt(hint: string): boolean | null {
  const k = guessKind<null>(hint, null);
  return k && isDebt(k);
}

/** The words that tell one account from another, and its number apart from them: "Chase1234 Activity" is "chase" and "1234". */
function nameParts(s: string) {
  const all = normText(s).replace(/\b(\p{L}{3,})(\d{3,})\b/gu, '$1 $2').split(' ').filter((w) => w && !GENERIC.has(w));
  return { words: new Set(all.filter((w) => !/^\d+$/.test(w))), numbers: new Set(all.filter((w) => /^\d{3,}$/.test(w))) };
}
/** One name has every word of the other, and their numbers don't disagree. */
function sameAccount(a: string, b: string): boolean {
  const x = nameParts(a), y = nameParts(b), [less, more] = x.words.size < y.words.size ? [x.words, y.words] : [y.words, x.words];
  if (!less.size || ![...less].every((w) => more.has(w))) return false;
  return !x.numbers.size || !y.numbers.size || [...x.numbers].some((n) => y.numbers.has(n));
}

/** "Chase1234_Activity20261230 (1).csv" -> "Chase1234 Activity", so next month's download is recognized. */
export function fileHint(filename: string): string {
  return filename.replace(/\.[^.]+$/, '')
    .replace(/\(\d+\)/g, ' ').replace(/(?<!\d)(19|20)\d{2}[-_.]?\d{2}[-_.]?\d{2}(?!\d)/g, ' ')
    .replace(/\d{1,2}[-_.]\d{1,2}[-_.]\d{2,4}/g, ' ').replace(/[_\s-]+/g, ' ').trim() || 'Imported account';
}

/**
 * Settle which way the signs go for one account. A running balance is proof; failing that,
 * card exports where most rows are positive are listing purchases as positive.
 */
function signs(txns: Txn[], kind: Kind, signKnown: boolean, mode: SignMode, before?: 'normal' | 'flipped'): { flip: boolean; reason: string | null; closing: { date: string; cents: number } | null; badBalance: boolean; sure: boolean } {
  const debt = isDebt(kind);
  const withBal = txns.filter((t) => t.balance !== null && t.balance !== undefined);
  let flip = false, reason: string | null = null, closing: { date: string; cents: number } | null = null, badBalance = false;
  if (withBal.length >= 3) {
    let best = { fit: 0, rel: 1, list: withBal };
    for (const list of [withBal, [...withBal].reverse()]) {
      for (const rel of [1, -1]) {
        let ok = 0;
        for (let i = 1; i < list.length; i++) if (list[i].balance! - list[i - 1].balance! === rel * list[i].cents) ok++;
        if (ok > best.fit) best = { fit: ok, rel, list };
      }
    }
    if (best.fit >= (withBal.length - 1) * 0.8) {
      const last = best.list.at(-1)!;
      const flipBal = debt && withBal.filter((t) => t.balance! > 0).length > withBal.length / 2;
      flip = (best.rel === -1) !== flipBal;
      const newest = txns.reduce((m, t) => (t.date > m ? t.date : m), '');
      if (last.date === newest) closing = { date: last.date, cents: flipBal ? -last.balance! : last.balance! };
      if (flip) reason = 'Money in and out were swapped to agree with the running balance.';
      if (mode !== 'auto') flip = mode === 'flipped';
      return { flip, reason: mode === 'auto' ? reason : null, closing, badBalance, sure: true };
    }
    badBalance = true;
  }
  const ups = txns.filter((t) => t.cents > 0).length, sure = !signKnown && debt && (ups > txns.length * 0.6 || ups < txns.length * 0.4);
  if (!signKnown && debt && before) {
    flip = before === 'flipped';
    if (flip) reason = 'Money in and out were swapped, as in the last file like this one.';
  } else if (!signKnown && debt && txns.length && ups > txns.length * 0.6) {
    flip = true;
    reason = 'Most rows are positive, which on a card means purchases, so they were read as money spent.';
  }
  if (mode !== 'auto') { flip = mode === 'flipped'; reason = null; }
  return { flip, reason, closing, badBalance, sure };
}

const days = (a: string, b: string) => Math.abs(Date.parse(a) - Date.parse(b)) / 864e5;
function similar(a: string, b: string): boolean {
  const x = compact(a), y = compact(b);
  if (!x || !y) return false;
  if (x.startsWith(y.slice(0, 8)) || y.startsWith(x.slice(0, 8))) return true;
  const ta = new Set(normText(a).split(' ').filter((w) => w.length > 2)), tb = normText(b).split(' ').filter((w) => w.length > 2);
  return tb.some((w) => ta.has(w));
}

/** The file of the import being reviewed, so ticking a row doesn't read it all again. One per database, for ten minutes. */
const parsed = new WeakMap<Db, { of: string; file: ParsedFile; timer: NodeJS.Timeout }>();
export function forgetParsed(db: Db) {
  clearTimeout(parsed.get(db)?.timer);
  parsed.delete(db);
}
async function readFile(db: Db, id: number, imp: { filename: string; sha256: string; raw: Buffer }): Promise<ParsedFile> {
  // A deleted import's number can be given out again, so the file is part of the name.
  const of = JSON.stringify([id, imp.sha256, imp.filename]), had = parsed.get(db);
  if (had?.of === of) return had.file;
  const file = await parseFile(imp.raw, imp.filename);
  forgetParsed(db);
  parsed.set(db, { of, file, timer: setTimeout(() => parsed.delete(db), 600_000).unref() });
  return file;
}

export async function buildPreview(db: Db, id: number, opts: ImportOptions = {}): Promise<Preview> {
  const imp = db.prepare("SELECT filename, sha256, raw FROM imports WHERE id = ? AND status = 'pending'").get(id) as { filename: string; sha256: string; raw: Buffer } | undefined;
  if (!imp) throw new ImportError('This import has already finished or was discarded. Upload the file again.');
  const file = await readFile(db, id, imp);
  const previously = (db.prepare("SELECT committed_at c FROM imports WHERE sha256 = ? AND status = 'done' ORDER BY id DESC").get(imp.sha256) as { c: string } | undefined)?.c ?? null;
  const warnings: string[] = [];

  const results: (SectionResult & { skipped: boolean; remembered: boolean })[] = [];
  const plans: string[] = [];
  const raw = file.sections.flatMap<Section>((s) => (s.type === 'grid' ? splitTables(s) : [s]));
  raw.forEach((s, i) => {
    const o = opts.sections?.[i] ?? {};
    if (s.type === 'statement') {
      results.push({
        name: s.name, signature: '', kind: s.positions.length ? 'positions' : 'transactions', editable: false, headers: [], sample: [], mapping: {},
        dateOrder: null, positionsDate: o.positionsDate ?? s.positionsDate, transactions: s.transactions, positions: s.positions,
        // Added to further down, and the file is used again.
        balances: [...s.balances], issues: s.issues, warnings: [...s.warnings], kinds: { [s.hint]: s.suggestedKind }, signKnown: true, skipped: !!o.skip, remembered: false,
      });
      return;
    }
    const hint = file.format === 'xlsx' ? s.name : fileHint(imp.filename);
    let r = readGrid(s, hint, imp.filename, o), remembered = false;
    if (!o.mapping && !o.kind && r.signature && r.signature !== 'across') {
      const saved = db.prepare('SELECT options FROM layouts WHERE signature = ?').get(r.signature) as { options: string } | undefined;
      if (saved) { r = readGrid(s, hint, imp.filename, { ...JSON.parse(saved.options), ...o }); remembered = true; }
    }
    const empty = !r.transactions.length && !r.positions.length && !r.balances.length;
    // Workbooks usually hold sheets that aren't data. Leave those out unless asked for.
    const plan = file.format === 'xlsx' && raw.length > 1 && PLAN_TAB.test(normText(s.name));
    if (plan && o.skip === undefined) plans.push(s.name);
    const skipped = o.skip ?? ((empty || plan) && raw.length > 1);
    results.push({ ...r, skipped, remembered });
  });

  if (plans.length) warnings.push(`${plans.length === 1 ? 'One tab looks' : `${plans.length} tabs look`} like plans, not account records, so ${plans.length === 1 ? 'it was' : 'they were'} left out: ${plans.join(', ')}. To plan ahead, use the Cash plan page. To import one anyway, tick it under “How the file was read”.`);

  const live = results.filter((r) => !r.skipped);
  const hints = new Map<string, { kind: Kind; series: boolean; source: string; generic: boolean }>();
  for (const r of live) {
    const wide = r.kind === 'balances' && r.mapping.balance === undefined && !r.transactions.length;
    for (const x of [...r.transactions, ...r.positions, ...r.balances]) {
      if (hints.has(x.hint)) continue;
      const fallback: Kind = r.kinds[x.hint] ? (r.kinds[x.hint] as Kind) : r.positions.length ? 'brokerage' : r.transactions.length ? 'checking' : 'other_asset';
      hints.set(x.hint, { kind: r.kinds[x.hint] ? fallback : guessKind(x.hint, fallback), series: wide && !r.kinds[x.hint], source: `${file.format}:${r.signature}`, generic: file.format === 'csv' && x.hint === fileHint(imp.filename) && isGeneric(x.hint) });
    }
  }

  const existing = db.prepare('SELECT id, name, kind, closed FROM accounts').all() as { id: number; name: string; kind: Kind; closed: number }[];
  const target = new Map<string, Target>(), kindOf = new Map<string, Kind>(), remembered = new Set<string>(), fresh = new Set<string>();
  const linkOf = db.prepare('SELECT account_id FROM account_links WHERE hint = ?');
  /** Whether an account's files so far had this layout. Unknown counts as yes. */
  const sameLayout = (id: number, source: string) => {
    const seen = db.prepare("SELECT DISTINCT source FROM transactions WHERE account_id = ? AND source LIKE 'csv:%'").all(id) as { source: string }[];
    return !seen.length || seen.some((s) => s.source === source);
  };
  for (const [hint, { kind, series, source, generic }] of hints) {
    let t = opts.accounts?.[hint];
    if (t && 'accountId' in t && !existing.some((a) => a.id === (t as { accountId: number }).accountId)) throw new ImportError('One of the chosen accounts no longer exists.');
    if (!t) {
      // "transactions.csv" could be any bank's, so there the columns have to match too.
      const old = linkOf.get(hint) as { account_id: number } | undefined;
      const link = generic ? ((linkOf.get(`${hint}|${source}`) as typeof old) ?? (old && sameLayout(old.account_id, source) ? old : undefined)) : old;
      const named = existing.filter((a) => compact(a.name) === compact(hint) && (!generic || sameLayout(a.id, source)));
      if (link) { t = { accountId: link.account_id }; remembered.add(hint); }
      else if (named.length === 1) t = { accountId: named[0].id };
      else if (series && (/^(total|%|sum|net|age)\b/i.test(hint) || guessKind(hint, 'other_asset') === 'other_asset')) t = { skip: true };
      else { t = { create: { name: hint, kind } }; fresh.add(hint); }
    }
    if (generic && remembered.has(hint)) warnings.push(`The file name doesn’t say which account this is. Check that it belongs in ${existing.find((a) => a.id === (t as { accountId: number }).accountId)!.name}.`);
    target.set(hint, t);
    kindOf.set(hint, 'accountId' in t ? existing.find((a) => a.id === t.accountId)!.kind : 'create' in t ? t.create.kind : kind);
  }
  /** Two names in the file can point at one account, so duplicates are counted per account. */
  const acctKey = (hint: string) => { const t = target.get(hint)!; return 'accountId' in t ? `#${t.accountId}` : 'create' in t ? `+${compact(t.create.name)}` : ''; };
  const taken = new Set([...target.keys()].map(acctKey));
  const similarTo = (hint: string) => {
    if (!fresh.has(hint)) return [];
    const said = live.find((r) => r.kinds[hint])?.kinds[hint], held = live.some((r) => r.positions.some((x) => x.hint === hint)), g = said ?? guessKind<null>(hint, null) ?? (held ? 'brokerage' : null);
    return existing.filter((a) => !a.closed && !taken.has(`#${a.id}`) && (!g || KINDS[g as Kind] === KINDS[a.kind]) && sameAccount(a.name, hint)).map(({ id, name }) => ({ id, name })).slice(0, 4);
  };
  const include = new Set(opts.include), exclude = new Set(opts.exclude);
  const pick = (key: string, dflt: boolean) => (exclude.has(key) ? false : include.has(key) ? true : dflt);

  const out: Preview = {
    id, filename: imp.filename, format: file.format, previously, warnings,
    sections: results.map((r, index) => ({
      index, name: r.name, signature: r.signature, kind: r.kind, editable: r.editable, headers: r.headers, sample: r.sample, mapping: r.mapping, dateOrder: r.dateOrder,
      positionsDate: r.positionsDate, issues: r.issues, warnings: r.warnings, skipped: r.skipped, remembered: r.remembered,
    })),
    accounts: [], transactions: [], shared: { txns: [], balances: [] }, signs: [], positions: [], balances: [],
    totals: { new: 0, duplicate: 0, possible: 0, positions: 0, balances: 0, errors: 0, skipped: 0 },
  };

  type Old = { id: number; date: string; cents: number; payee: string; fitid: string | null; source: string; used?: boolean };
  const oldTxns = new Map<string, Old[]>();
  const signChoice = new Set<string>();
  const signInfo = new Map<string, { mode: SignMode; reason: string | null; flip: boolean }>();

  results.forEach((r, si) => {
    if (r.skipped) return;
    out.totals.errors += r.issues.filter((i) => i.level === 'error').length;
    out.totals.skipped += r.issues.filter((i) => i.level === 'skipped').length;
    const source = `${file.format}:${r.signature}`;

    for (const hint of new Set(r.transactions.map((t) => t.hint))) {
      const ak = acctKey(hint);
      if (!ak) continue;
      const list = r.transactions.filter((t) => t.hint === hint), id = ak[0] === '#' ? +ak.slice(1) : null;
      const saved = id === null ? undefined : db.prepare('SELECT mode, chosen FROM import_signs WHERE account_id = ? AND source = ?').get(id, source) as { mode: 'normal' | 'flipped'; chosen: number } | undefined;
      const mode = opts.signs?.[hint] ?? (saved?.chosen ? saved.mode : 'auto');
      const s = signs(list, kindOf.get(hint)!, r.signKnown, mode, opts.signs?.[hint] === 'auto' && saved?.chosen ? undefined : saved?.mode);
      if (mode !== 'auto' || s.sure) out.signs.push({ hint, source, mode: s.flip ? 'flipped' : 'normal', chosen: mode !== 'auto', forget: false });
      else if (opts.signs?.[hint] === 'auto' && saved?.chosen) out.signs.push({ hint, source, mode: 'normal', chosen: false, forget: true });
      signInfo.set(hint, { mode, reason: s.reason, flip: s.flip });
      if (s.badBalance) warnings.push(`${hint}: the running balance column doesn’t add up with the amounts, so it wasn’t used. Check that no rows are missing.`);
      if (s.closing && !isInvestment(kindOf.get(hint)!)) r.balances.push({ row: 0, hint, ...s.closing });
      if (!oldTxns.has(ak)) oldTxns.set(ak, ak[0] === '#' ? (db.prepare('SELECT id, date, cents, payee, fitid, source FROM transactions WHERE account_id = ? ORDER BY id').all(+ak.slice(1)) as Old[]) : []);
      const olds = oldTxns.get(ak)!;
      const byCents = new Map<number, Old[]>();
      for (const o of olds) { const l = byCents.get(o.cents); if (l) l.push(o); else byCents.set(o.cents, [o]); }
      const rows = list.map((t) => ({ ...t, cents: s.flip && t.cents ? -t.cents : t.cents, key: `${si}:t:${t.row}`, state: 'new' as State, selected: true, match: undefined as string | undefined }));
      const partner = new Map<string, number>();
      const claim = (t: (typeof rows)[number], state: State, test: (o: Old) => boolean) => {
        const o = byCents.get(t.cents)?.find((x) => !x.used && test(x));
        if (!o) return;
        o.used = true;
        partner.set(t.key, o.id);
        t.state = state;
        t.match = `${o.date} ${o.payee}`;
      };
      // Certain matches claim their partner first, so a loose match can't take it.
      const seen = new Set<string>();
      for (const t of rows) {
        if (!t.fitid) continue;
        const k = `${t.fitid}|${t.date}|${t.cents}`;
        if (seen.has(k)) { t.state = 'duplicate'; t.match = 'Listed twice in this file'; continue; }
        seen.add(k);
        claim(t, 'duplicate', (o) => o.fitid === t.fitid && o.date === t.date);
      }
      for (const t of rows) if (t.state === 'new') claim(t, 'duplicate', (o) => o.date === t.date && normText(o.payee) === normText(t.payee) && !(o.fitid && t.fitid));
      // The same purchase from a different export can differ by a few days and in wording.
      for (const t of rows) if (t.state === 'new') claim(t, 'possible', (o) => o.source !== source && days(o.date, t.date) <= 3 && (o.date === t.date || similar(o.payee, t.payee)));
      // Some banks give the same transaction a new ID in every download. Its old ID is then missing from this file.
      for (const t of rows) if (t.state === 'new' && t.fitid) claim(t, 'possible', (o) => !!o.fitid && o.date === t.date && normText(o.payee) === normText(t.payee));
      for (const t of rows) {
        t.selected = pick(t.key, t.state === 'new');
        if (!t.selected && partner.has(t.key)) out.shared.txns.push(partner.get(t.key)!);
        out.totals[t.state]++;
        out.transactions.push(t);
      }
    }

    for (const p of r.positions) {
      if (!acctKey(p.hint)) continue;
      const secKey = securityKey(p.symbol, p.name, kindOf.get(p.hint)!);
      const plain = p.price === null ? null : p.quantity * p.price * 100;
      // Bonds quote per $100 and options per 100 shares; trust the stated value when it disagrees with quantity × price.
      let factor = 1;
      if (secKey !== 'CASH' && plain && p.valueCents && Math.abs(plain - p.valueCents) > Math.max(200, Math.abs(p.valueCents) * 0.01)) {
        factor = p.valueCents / plain;
        r.warnings.push(`${p.symbol || p.name}: quantity × price doesn’t match the stated value, so the stated value is used.`);
      }
      if (p.price === null && secKey !== 'CASH') r.warnings.push(`${p.symbol || p.name}: no price or value in the file. It counts as $0 until a price is known.`);
      const key = `${si}:p:${p.row}`, selected = pick(key, true);
      if (selected) out.totals.positions++;
      out.positions.push({ ...p, key, secKey, factor, date: r.positionsDate!, selected });
    }

    for (const hint of new Set(r.balances.map((b) => b.hint))) {
      const ak = acctKey(hint);
      if (!ak) continue;
      const kind = kindOf.get(hint)!, list = r.balances.filter((b) => b.hint === hint);
      const stated = list.filter((b) => b.row > 0);
      // Some banks report what you owe as a positive number. Reading it as money you have would add the debt to net worth.
      const positive = isDebt(kind) && (signInfo.get(hint)?.mode ?? opts.signs?.[hint]) !== 'normal' && list.some((b) => b.statement && b.cents > 0);
      if (isDebt(kind) && list.some((b) => b.statement && b.cents > 0)) signChoice.add(hint);
      if (positive) warnings.push(`${hint}: the balance was reported as a positive number, so it was read as money you owe. If you’re in credit, tick “I’m in credit” under the account.`);
      const owed = isDebt(kind) && (r.editable || r.signature === 'across' || kind !== 'credit_card') && stated.filter((b) => b.cents > 0).length > stated.length / 2;
      for (const b of list) {
        const cents = (owed && b.row > 0) || (positive && b.statement && b.cents > 0) ? -b.cents : b.cents;
        const last = ak[0] === '#' ? db.prepare('SELECT id, cents FROM balances WHERE account_id = ? AND date = ? ORDER BY id DESC').get(+ak.slice(1), b.date) as { id: number; cents: number } | undefined : undefined;
        const dup = last?.cents === cents;
        const key = `${si}:b:${b.row}:${hint}:${b.date}`, selected = pick(key, !dup);
        if (selected) out.totals.balances++; else if (dup) out.shared.balances.push(last!.id);
        out.balances.push({ key, hint, date: b.date, cents, state: dup ? 'duplicate' : 'new', selected, derived: b.row === 0 && !b.statement });
      }
    }
  });

  const known = db.prepare('SELECT 1 FROM balances WHERE account_id = ? UNION ALL SELECT 1 FROM position_sets WHERE account_id = ?');
  const valued = new Set([...out.balances, ...out.positions].filter((x) => x.selected).map((x) => acctKey(x.hint)));
  for (const [hint, t] of target) {
    if (!('skip' in t) && !valued.has(acctKey(hint)) && !('accountId' in t && known.get(t.accountId, t.accountId))) {
      warnings.push(`${hint}: this file has no balance in it, so the account won’t count towards net worth until you add one on its page.`);
    }
    if ('accountId' in t) {
      const set = db.prepare('SELECT id FROM position_sets WHERE account_id = ? ORDER BY date DESC, id DESC').get(t.accountId) as { id: number } | undefined;
      const incoming = new Set(out.positions.filter((p) => acctKey(p.hint) === `#${t.accountId}`).map((p) => p.secKey));
      if (set && incoming.size) {
        const gone = (db.prepare('SELECT DISTINCT key, symbol, name FROM positions WHERE set_id = ?').all(set.id) as { key: string; symbol: string; name: string }[]).filter((p) => !incoming.has(p.key));
        if (gone.length) warnings.push(`${hint}: ${gone.map((g) => g.symbol || g.name).join(', ')} ${gone.length > 1 ? 'are' : 'is'} held today but not in this file, so ${gone.length > 1 ? 'they' : 'it'} will be removed from the account.`);
      }
    }
    const h = hints.get(hint)!, notes: string[] = [];
    if (!('skip' in t)) {
      const said = live.find((r) => r.kinds[hint])?.kinds[hint], debt = said ? isDebt(said) : saysDebt(hint), name = 'create' in t ? 'a new account' : existing.find((a) => a.id === t.accountId)!.name;
      if (debt !== null && debt !== isDebt(kindOf.get(hint)!)) {
        notes.push(debt ? `This looks like a debt, but ${'create' in t ? 'the type you chose' : name} isn’t one. Its balance would count as money you have.` : `This doesn’t look like a debt, but ${'create' in t ? 'the type you chose' : name} is one. Its balance would count as money you owe.`);
      }
      const others = [...target.keys()].filter((x) => x !== hint && acctKey(x) === acctKey(hint));
      if (others.length) {
        const mine = new Set(out.balances.filter((b) => b.hint === hint).map((b) => b.date)), clash = out.balances.some((b) => others.includes(b.hint) && mine.has(b.date));
        notes.push(`${others.map((x) => `“${x}”`).join(' and ')} ${others.length > 1 ? 'go' : 'goes'} into ${'create' in t ? 'this new account' : name} too.${clash ? ' An account has one balance a day, so only one of them would be kept.' : ''}`);
      }
    }
    out.accounts.push({
      hint, linkKey: h.generic ? `${hint}|${h.source}` : hint, target: t, remembered: remembered.has(hint), sign: signInfo.get(hint)?.mode ?? opts.signs?.[hint] ?? 'auto', signReason: signInfo.get(hint)?.reason ?? null, flipped: signInfo.get(hint)?.flip ?? false,
      credit: signChoice.has(hint), similar: similarTo(hint), warnings: notes,
      hasTransactions: signInfo.has(hint) || live.some((r) => r.transactions.some((x) => x.hint === hint)),
      counts: {
        transactions: live.reduce((n, r) => n + r.transactions.filter((x) => x.hint === hint).length, 0),
        positions: live.reduce((n, r) => n + r.positions.filter((x) => x.hint === hint).length, 0),
        balances: live.reduce((n, r) => n + r.balances.filter((x) => x.hint === hint).length, 0),
      },
    });
  }
  return out;
}

export async function commitImport(db: Db, id: number, opts: ImportOptions): Promise<{ transactions: number; positions: number; balances: number }> {
  const p = await buildPreview(db, id, opts);
  const txns = p.transactions.filter((t) => t.selected), pos = p.positions.filter((x) => x.selected), bals = p.balances.filter((b) => b.selected);
  if (!txns.length && !pos.length && !bals.length) throw new ImportError('There is nothing new to import from this file.');
  return db.transaction(() => {
    // Checked again inside the transaction so a double click can't import twice.
    if (!db.prepare("UPDATE imports SET status = 'done' WHERE id = ? AND status = 'pending'").run(id).changes) throw new ImportError('This import has already finished.');
    const ids = new Map<string, number>(), created = new Map<string, number>();
    const used = new Set([...txns, ...pos, ...bals].map((x) => x.hint));
    for (const a of p.accounts) {
      const t = a.target;
      if ('skip' in t || !used.has(a.hint)) continue;
      let acct: number;
      if ('accountId' in t) acct = t.accountId;
      else {
        if (!(t.create.kind in KINDS)) throw new ImportError('Unknown account type.');
        const ck = compact(t.create.name);
        acct = created.get(ck) ?? Number(db.prepare('INSERT INTO accounts (name, kind, import_id) VALUES (?, ?, ?)').run(t.create.name.trim() || a.hint, t.create.kind, id).lastInsertRowid);
        created.set(ck, acct);
      }
      ids.set(a.hint, acct);
      db.prepare('INSERT INTO account_links VALUES (?, ?, ?) ON CONFLICT(hint) DO UPDATE SET account_id = excluded.account_id').run(a.linkKey, acct, id);
    }
    const insT = db.prepare('INSERT INTO transactions (account_id, date, cents, payee, memo, category, fitid, source, import_id) VALUES (?,?,?,?,?,?,?,?,?)');
    for (const t of txns) {
      const { signature } = p.sections[+t.key.split(':')[0]];
      insT.run(ids.get(t.hint), t.date, t.cents, t.payee, t.memo, t.category, t.fitid, `${p.format}:${signature}`, id);
    }
    const insB = db.prepare('INSERT INTO balances (account_id, date, cents, import_id) VALUES (?,?,?,?)');
    for (const b of bals) insB.run(ids.get(b.hint), b.date, b.cents, id);
    const sets = new Map<string, number | bigint>();
    const insP = db.prepare('INSERT INTO positions (set_id, key, symbol, name, quantity, price, factor, cost_cents) VALUES (?,?,?,?,?,?,?,?)');
    const insPrice = db.prepare("INSERT INTO prices (key, date, price, source, import_id) VALUES (?,?,?,'import',?)");
    const priced = new Set<string>();
    for (const x of pos) {
      const acct = ids.get(x.hint)!, k = `${acct}|${x.date}`;
      if (!sets.has(k)) sets.set(k, db.prepare('INSERT INTO position_sets (account_id, date, import_id) VALUES (?,?,?)').run(acct, x.date, id).lastInsertRowid);
      insP.run(sets.get(k), x.secKey, x.symbol, x.name, x.quantity, x.price, x.factor, x.costCents);
      if (x.price !== null && x.secKey !== 'CASH' && !priced.has(x.secKey + x.date)) {
        insPrice.run(x.secKey, x.date, x.price, id);
        priced.add(x.secKey + x.date);
      }
    }
    for (const s of p.sections) {
      const o = opts.sections?.[s.index];
      if (!s.skipped && s.editable && o && (o.mapping || o.dateOrder || o.kind)) {
        db.prepare('INSERT INTO layouts VALUES (?, ?) ON CONFLICT(signature) DO UPDATE SET options = excluded.options')
          .run(s.signature, JSON.stringify({ kind: s.kind, mapping: s.mapping, ...(o.dateOrder ? { dateOrder: o.dateOrder } : {}) }));
      }
    }
    for (const s of p.signs) {
      const acct = ids.get(s.hint);
      if (acct === undefined) continue;
      if (s.forget) db.prepare('DELETE FROM import_signs WHERE account_id = ? AND source = ?').run(acct, s.source);
      // A guess never replaces what a person picked, unless they went back to automatic.
      else db.prepare('INSERT INTO import_signs VALUES (?, ?, ?, ?, ?) ON CONFLICT DO UPDATE SET mode = excluded.mode, chosen = excluded.chosen').run(acct, s.source, s.mode, +s.chosen, id);
    }
    const share = db.prepare('INSERT INTO import_shared (import_id, txn_id, balance_id) VALUES (?, ?, ?)');
    for (const t of p.shared.txns) share.run(id, t, null);
    for (const b of p.shared.balances) share.run(id, null, b);
    const summary = { transactions: txns.length, positions: pos.length, balances: bals.length };
    // The raw file is only needed until the import is done.
    db.prepare("UPDATE imports SET raw = NULL, summary = ?, committed_at = datetime('now') WHERE id = ?").run(JSON.stringify(summary), id);
    forgetParsed(db);
    return summary;
  })();
}

export function undoImport(db: Db, id: number) {
  db.transaction(() => {
    if (!db.prepare("UPDATE imports SET status = 'undone' WHERE id = ? AND status = 'done'").run(id).changes) throw new ImportError('This import can’t be undone.');
    // Rows that a later import also contained now belong to that one, and so do the account and the memory of where its file goes.
    for (const [table, col] of [['transactions', 'txn_id'], ['balances', 'balance_id']]) {
      const heir = `(SELECT min(s.import_id) FROM import_shared s JOIN imports i ON i.id = s.import_id WHERE s.${col} = ${table}.id AND i.status = 'done' AND s.import_id != @id)`;
      const moved = db.prepare(`UPDATE ${table} SET import_id = ${heir} WHERE import_id = @id AND ${heir} IS NOT NULL RETURNING account_id, import_id`).all({ id }) as { account_id: number; import_id: number }[];
      for (const [account, to] of new Map(moved.map((m) => [m.account_id, m.import_id]))) for (const [t, key] of [['accounts', 'id'], ['account_links', 'account_id'], ['import_signs', 'account_id']]) db.prepare(`UPDATE ${t} SET import_id = ? WHERE ${key} = ? AND import_id = ?`).run(to, account, id);
    }
    db.prepare('DELETE FROM import_shared WHERE import_id = ?').run(id);
    for (const t of ['transactions', 'balances', 'position_sets', 'prices', 'account_links', 'import_signs']) db.prepare(`DELETE FROM ${t} WHERE import_id = ?`).run(id);
    // Remove accounts this import created, unless something else has been added to them or set up on them since.
    db.prepare(`DELETE FROM accounts WHERE import_id = ? AND loan IS NULL AND area IS NULL
      AND NOT EXISTS (SELECT 1 FROM transactions t WHERE t.account_id = accounts.id)
      AND NOT EXISTS (SELECT 1 FROM balances b WHERE b.account_id = accounts.id)
      AND NOT EXISTS (SELECT 1 FROM position_sets s WHERE s.account_id = accounts.id)`).run(id);
    prunePlans(db);
    pruneFollow(db);
  })();
}
