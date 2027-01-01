import { createHash } from 'node:crypto';
import type { Field, GridSection, Mapping, SectionKind, SectionOptions, SectionResult } from './types.js';
import { inferDateOrder, isoDate, normText, parseDate, parseNumber, toCents, today, usesDecimalComma } from './values.js';

/** Header names seen in real exports, most specific first. Matched after lower-casing and stripping punctuation. */
const SYNONYMS: Record<Field, string[]> = {
  date: ['transaction date', 'trans date', 'date', 'trade date', 'run date', 'activity date', 'posted date', 'posting date', 'post date', 'date posted', 'posted', 'booking date', 'effective date', 'value date', 'settlement date', 'timestamp', 'time', 'datetime', 'as of date', 'as of', 'month', 'period', 'buchungstag'],
  amount: ['amount', 'transaction amount', 'net amount', 'amount usd', 'usd amount', 'total amount', 'amt', 'principal amount', 'betrag', 'total'],
  debit: ['debit', 'debit amount', 'debits', 'withdrawal', 'withdrawals', 'withdrawal amount', 'amount debit', 'money out', 'paid out', 'charges', 'charge', 'spent'],
  credit: ['credit', 'credit amount', 'credits', 'deposit', 'deposits', 'deposit amount', 'amount credit', 'money in', 'paid in', 'payments', 'received'],
  direction: ['transaction type', 'credit debit indicator', 'debit credit', 'credit debit', 'credit or debit', 'debit or credit', 'cr dr', 'dr cr', 'type', 'details'],
  description: ['description', 'payee', 'merchant', 'merchant name', 'transaction description', 'original description', 'name', 'narrative', 'transaction', 'action', 'details', 'reference', 'memo', 'verwendungszweck'],
  memo: ['memo', 'notes', 'note', 'extended description', 'additional info', 'original description', 'statement description'],
  category: ['category', 'transaction category', 'categories'],
  balance: ['balance', 'running balance', 'running bal', 'account balance', 'current balance', 'ending balance', 'ending daily balance', 'balance after', 'balance usd', 'cash balance', 'saldo'],
  id: ['transaction id', 'fitid', 'reference number', 'reference no', 'confirmation number', 'id', 'transaction number'],
  status: ['status', 'transaction status', 'state'],
  account: ['account name', 'account', 'account nickname', 'account number', 'account no', 'account type'],
  symbol: ['symbol', 'ticker', 'ticker symbol', 'symbol cusip', 'asset', 'coin', 'security id', 'cusip'],
  name: ['name', 'description', 'security name', 'security description', 'investment name', 'investment', 'fund name', 'fund', 'holding', 'security', 'asset name'],
  quantity: ['quantity', 'qty', 'shares', 'units', 'share balance', 'total shares', 'shares owned', 'quantity transacted', 'holdings', 'amount held'],
  price: ['price', 'last price', 'share price', 'current price', 'market price', 'closing price', 'unit price', 'nav', 'price per share', 'price usd', 'last'],
  value: ['market value', 'current value', 'total value', 'value', 'mkt value', 'mkt val', 'balance', 'ending value', 'value usd', 'position value', 'market value usd'],
  costBasis: ['cost basis total', 'cost basis', 'total cost', 'total cost basis', 'cost', 'book value'],
};
const TXN: Field[] = ['date', 'amount', 'debit', 'credit', 'balance', 'direction', 'id', 'status', 'account', 'category', 'description', 'memo'];
const POS: Field[] = ['symbol', 'quantity', 'price', 'value', 'costBasis', 'account', 'name'];
const NUMERIC: Field[] = ['amount', 'debit', 'credit', 'balance', 'quantity', 'price', 'value', 'costBasis'];

/** "Qty (Quantity)" should match on either half. */
function headerForms(h: string): string[] {
  const inner = /\(([^)]*)\)/.exec(h)?.[1] ?? '';
  return [normText(h), normText(h.replace(/\([^)]*\)/g, ' ')), normText(inner)].filter(Boolean);
}

export function mapHeaders(headers: string[], fields: Field[]): Mapping {
  const forms = headers.map(headerForms), used = new Set<number>(), out: Mapping = {};
  for (const f of fields) {
    outer: for (const s of SYNONYMS[f]) {
      for (let i = 0; i < forms.length; i++) {
        if (!used.has(i) && forms[i].includes(s)) {
          out[f] = i;
          used.add(i);
          break outer;
        }
      }
    }
  }
  return out;
}

const filled = (r: string[]) => r.filter(Boolean).length;
const isNum = (s: string) => { const n = parseNumber(s); return n !== null && !Number.isNaN(n); };

function headerScore(row: string[]): number {
  if (filled(row) < 2) return 0;
  const texty = row.filter((c) => c && !isNum(c) && !parseDate(c)).length;
  if (texty < filled(row) * 0.8) return 0;
  return Math.max(Object.keys(mapHeaders(row, TXN)).length, Object.keys(mapHeaders(row, POS)).length);
}

/** A bare year, a month or a full date, as the last day it covers. */
export function parsePeriod(s: string, order: 'mdy' | 'dmy' | 'ymd' = 'mdy'): string | null {
  const t = s.trim();
  let m;
  if ((m = /^(?:fy|ye|eoy)?\s*((?:19|20)\d{2})$/i.exec(t))) return `${m[1]}-12-31`;
  if ((m = /^((?:19|20)\d{2})[-\/](\d{1,2})$/.exec(t))) return monthEnd(+m[1], +m[2]);
  if ((m = /^(\d{1,2})[-\/]((?:19|20)\d{2})$/.exec(t))) return monthEnd(+m[2], +m[1]);
  if ((m = /^([a-z]{3,9})\.?[\s-]+'?((?:19|20)\d{2}|\d{2})$/i.exec(t))) {
    const d = parseDate(`${m[1]} 1, ${m[2].length === 2 ? '20' + m[2] : m[2]}`);
    return d && monthEnd(+d.slice(0, 4), +d.slice(5, 7));
  }
  return parseDate(t, order);
}
function monthEnd(y: number, m: number): string | null {
  return m < 1 || m > 12 ? null : isoDate(y, m, new Date(Date.UTC(y, m, 0)).getUTCDate());
}

const DATEISH = /(?:[a-z]{3,9}[-\s.]+\d{1,2},?[-\s]+\d{4}|\d{4}[-\/_]\d{2}[-\/_]\d{2}|\d{1,2}[\/-]\d{1,2}[\/-]\d{4}|(?<!\d)20\d{6}(?!\d))/gi;
export function findDate(text: string, now = today()): string | null {
  for (const m of text.matchAll(DATEISH)) {
    const raw = m[0].replace(/_/g, '-');
    const d = parseDate(raw) ?? parseDate(raw.replace(/-/g, ' '));
    if (d && d <= now && d > '1990') return d;
  }
  return null;
}

/** Some exports stack several tables in one file (Vanguard puts holdings above transactions). */
export function splitTables(s: GridSection): GridSection[] {
  const starts: number[] = [];
  let header = '';
  s.grid.forEach((r, i) => {
    if (headerScore(r) < 3) return;
    const key = r.join('\u0001');
    if (header && key === header) return;
    header = key;
    starts.push(i);
  });
  if (starts.length < 2) return [s];
  return starts.map((start, n) => ({
    type: 'grid', name: n ? `${s.name} (table ${n + 1})` : s.name,
    grid: s.grid.slice(n ? start : 0, starts[n + 1] ?? s.grid.length),
  }));
}

function guessHeaderless(grid: string[][]): Mapping {
  const rows = grid.filter((r) => filled(r) >= 2).slice(0, 200);
  const width = Math.max(0, ...rows.map((r) => r.length)), m: Mapping = {};
  let bestText = 0;
  for (let c = 0; c < width; c++) {
    const v = rows.map((r) => r[c] ?? '').filter(Boolean);
    if (v.length < rows.length * 0.5) continue;
    if (v.filter((x) => parseDate(x)).length > v.length * 0.8) { m.date ??= c; continue; }
    if (v.filter(isNum).length > v.length * 0.8) {
      if (m.amount === undefined) m.amount = c;
      else m.balance ??= c;
      continue;
    }
    const len = v.reduce((a, x) => a + x.length, 0) / v.length;
    if (len > bestText) { bestText = len; m.description = c; }
  }
  return m;
}

const TOTAL = /^(grand |account |sub ?|portfolio )?totals?\b/i;

export function readGrid(section: GridSection, defaultHint: string, filename: string, opt: SectionOptions = {}): SectionResult {
  const { grid, name } = section, now = today();
  const res: SectionResult = {
    name, signature: '', kind: opt.kind ?? 'transactions', editable: true, headers: [], sample: [], mapping: {}, dateOrder: null,
    positionsDate: null, transactions: [], positions: [], balances: [], issues: [], warnings: [], kinds: {}, signKnown: false,
  };
  const issue = (row: number, level: 'error' | 'skipped', reason: string) =>
    res.issues.push({ row: row + 1, level, reason, text: grid[row].filter(Boolean).join(' | ').slice(0, 200) });

  // Dates running across the top: one row per account.
  if (!opt.kind || opt.kind === 'balances') {
    const t = grid.slice(0, 40).findIndex((r) => {
      const rest = r.slice(1).filter(Boolean), d = rest.filter((c) => parsePeriod(c)).length;
      return !parseDate(r[0] ?? '') && (d >= 3 && d >= rest.length * 0.6 || d === 2 && rest.length === 2 && !isNum(r[0] ?? ''));
    });
    if (t >= 0) return readAcross(res, grid, t, issue);
  }

  let head = -1, best = 1;
  grid.slice(0, 60).forEach((r, i) => { const s = headerScore(r); if (s > best) { best = s; head = i; } });
  if (head < 0) {
    // "Date, Checking, House": only the date is a known word, but dates follow under it.
    head = grid.slice(0, 60).findIndex((r, i) => {
      const c = headerScore(r) ? mapHeaders(r, ['date']).date : undefined;
      return c !== undefined && !!parsePeriod(grid.slice(i + 1).find(filled)?.[c] ?? '');
    });
  }
  const width = grid.reduce((w, r) => Math.max(w, r.length), 0);
  res.headers = head >= 0 ? grid[head] : [];
  res.signature = createHash('sha1').update(head >= 0 ? res.headers.map(normText).join('|') : `none:${width}`).digest('hex').slice(0, 16);
  res.headers = Array.from({ length: width }, (_, i) => res.headers[i] || `Column ${i + 1}`);

  const asTxn = head >= 0 ? mapHeaders(grid[head], TXN) : guessHeaderless(grid);
  const asPos = head >= 0 ? mapHeaders(grid[head], POS) : {};
  const hasAmount = asTxn.amount !== undefined || asTxn.debit !== undefined || asTxn.credit !== undefined;
  const isPos = asPos.quantity !== undefined && (asPos.symbol !== undefined || asPos.name !== undefined) && !(hasAmount && asTxn.date !== undefined);
  let kind: SectionKind | null = opt.kind ?? (isPos ? 'positions' : asTxn.date !== undefined && hasAmount ? 'transactions' : null);
  if (!kind && asTxn.date !== undefined && head >= 0) {
    const others = res.headers.map((_, i) => i).filter((i) => i !== asTxn.date && i !== asTxn.account);
    if (asTxn.balance !== undefined || others.some((i) => grid.slice(head + 1).filter((r) => isNum(r[i] ?? '')).length > 1)) kind = 'balances';
  }
  if (!kind) {
    res.warnings.push('No transactions, holdings or balances were recognized here. Choose what it contains and match the columns, or skip it.');
    kind = asPos.quantity !== undefined ? 'positions' : 'transactions';
    if (!opt.mapping) {
      res.kind = kind;
      res.mapping = kind === 'positions' ? asPos : asTxn;
      res.sample = grid.slice(head + 1).filter(filled).slice(0, 5);
      return res;
    }
  }
  res.kind = kind;
  const map: Mapping = opt.mapping ?? (kind === 'positions' ? asPos : asTxn);
  res.mapping = map;
  const at = (r: string[], f: Field) => (map[f] === undefined ? '' : (r[map[f]!] ?? ''));
  const rows = grid.map((r, i) => ({ r, i })).slice(head + 1).filter((x) => filled(x.r));
  res.sample = rows.slice(0, 5).map((x) => x.r);

  const comma = usesDecimalComma(NUMERIC.flatMap((f) => (map[f] === undefined ? [] : rows.map((x) => at(x.r, f)))));
  const num = (s: string) => parseNumber(s, comma);
  const acctNo = res.headers.findIndex((h, i) => i !== map.account && ['account number', 'account no'].includes(normText(h)));
  let tableHint = defaultHint;
  const hintOf = (r: string[]) => {
    const a = at(r, 'account'), no = acctNo >= 0 && a ? (r[acctNo] ?? '').replace(/\W/g, '').slice(-4) : '';
    return a ? (no ? `${a} …${no}` : a) : tableHint;
  };
  const headKey = head >= 0 ? grid[head].join('\u0001') : null;
  /** The same header again starts another account; the line above it is its name. */
  const repeated = (r: string[], i: number) => {
    if (r.join('\u0001') !== headKey) return false;
    let j = i - 1;
    while (j > head && !filled(grid[j])) j--;
    if (j > head && filled(grid[j]) === 1) tableHint = grid[j].find(Boolean)!;
    return true;
  };

  if (kind === 'positions') {
    const outside = [...grid.slice(0, Math.max(head, 0)), ...grid.slice(head + 1).filter((r) => filled(r) === 1)];
    res.positionsDate = opt.positionsDate ?? outside.map((r) => findDate(r.join(' '), now)).find(Boolean) ?? findDate(filename, now) ?? now;
    for (const { r, i } of rows) {
      if (repeated(r, i)) continue;
      // "Total Stock Market Index" is a real fund, so a total row must also lack a quantity.
      if (!at(r, 'quantity') && r.some((c) => TOTAL.test(c))) { issue(i, 'skipped', 'Total row'); continue; }
      if (filled(r) === 1) { issue(i, 'skipped', 'Note or footer'); continue; }
      const symbol = at(r, 'symbol').replace(/\*+$/, '').trim(), pname = at(r, 'name');
      let q = num(at(r, 'quantity'));
      const p = num(at(r, 'price')), v = num(at(r, 'value')), c = num(at(r, 'costBasis'));
      if (!symbol && !pname) { issue(i, 'skipped', 'No symbol or name'); continue; }
      if (Number.isNaN(q)) { issue(i, 'error', 'Unreadable quantity'); continue; }
      const value = v === null || Number.isNaN(v) ? null : v;
      if (q === null) {
        if (value === null) { issue(i, 'skipped', 'No quantity or value'); continue; }
        q = value; // Cash and sweep rows often show only a dollar value.
      }
      if (q === 0 && !value) continue;
      if (Number.isNaN(p)) res.warnings.push(`Row ${i + 1}: the price "${at(r, 'price')}" could not be read, so the market value is used.`);
      res.positions.push({
        row: i + 1, hint: hintOf(r), symbol, name: pname, quantity: q,
        price: p !== null && !Number.isNaN(p) ? p : value !== null ? value / q : /^cash\b/i.test(pname || symbol) ? 1 : null,
        valueCents: value === null ? null : toCents(value),
        costCents: c === null || Number.isNaN(c) ? null : toCents(c),
      });
    }
    return res;
  }

  const inferred = inferDateOrder(rows.map((x) => at(x.r, 'date')), now);
  const order = opt.dateOrder ?? inferred.order;
  res.dateOrder = order;
  if (!opt.dateOrder && inferred.mixed) res.warnings.push('Some dates are month-first and some are day-first. Rows that don’t fit month-first are listed as problems.');
  else if (!opt.dateOrder && inferred.ambiguous) res.warnings.push('Every date could be read month-first or day-first. They were read month-first; change the date order if that’s wrong.');

  if (kind === 'balances') {
    const long = map.balance;
    const series = long !== undefined ? [long] : res.headers.map((_, i) => i).filter((i) => i !== map.date && i !== map.account && rows.some((x) => isNum(x.r[i] ?? '')));
    let future = 0;
    for (const { r, i } of rows) {
      const d = parsePeriod(at(r, 'date'), order);
      if (!d) { issue(i, filled(r) > 2 ? 'error' : 'skipped', 'Unreadable date'); continue; }
      if (d > now) { future++; continue; }
      for (const c of series) {
        const n = num(r[c] ?? '');
        if (n === null) continue;
        if (Number.isNaN(n)) { issue(i, 'error', `Unreadable balance in "${res.headers[c]}"`); continue; }
        res.balances.push({ row: i + 1, hint: long !== undefined ? hintOf(r) : res.headers[c], date: d, cents: toCents(n) });
      }
    }
    if (future) res.warnings.push(`${future} row${future > 1 ? 's' : ''} dated in the future left out.`);
    return res;
  }

  // Transactions
  const amounts = map.amount === undefined ? [] : rows.map((x) => num(at(x.r, 'amount'))).filter((n): n is number => !!n);
  const DIR = /^(debit|dr|d|credit|cr|c)$/i;
  const dirs = rows.map((x) => at(x.r, 'direction')).filter(Boolean);
  // A debit/credit flag only sets the sign when the amounts themselves are unsigned.
  const useDir = dirs.length > 0 && dirs.filter((d) => DIR.test(d)).length >= dirs.length * 0.8 && !amounts.some((a) => a < 0);
  const split = map.amount === undefined;
  const debits = split ? rows.map((x) => num(at(x.r, 'debit'))).filter((n): n is number => !!n) : [];
  const debitsNegative = debits.filter((d) => d < 0).length > debits.length / 2;
  res.signKnown = split || useDir;
  let pending = 0, future = 0;
  // Banks can date a row a few days ahead. Anything later is a plan, not something that happened.
  const latest = new Date(Date.parse(now) + 5 * 864e5).toISOString().slice(0, 10);
  // Notes or another small table under the data: after a blank row, with no dates from there on.
  const lastDated = rows.findLast((x) => parseDate(at(x.r, 'date'), order))?.i ?? -1;
  const gap = lastDated < 0 ? -1 : grid.findIndex((r, i) => i > lastDated && !filled(r));
  for (const { r, i } of rows) {
    if (repeated(r, i)) continue;
    if (/^pending\b/i.test(at(r, 'status')) || /^pending$/i.test(at(r, 'date'))) { pending++; continue; }
    const d = parseDate(at(r, 'date'), order);
    let a: number | null;
    if (split) {
      const db = num(at(r, 'debit')), cr = num(at(r, 'credit'));
      a = db === null && cr === null ? null : (cr ?? 0) + (debitsNegative ? (db ?? 0) : -(db ?? 0));
    } else {
      a = num(at(r, 'amount'));
      if (a !== null && useDir && /^d/i.test(at(r, 'direction'))) a = -a;
    }
    if (!d && gap >= 0 && i > gap) { issue(i, 'skipped', 'Below the end of the table'); continue; }
    if (d && d > latest) { future++; continue; }
    if (!d) {
      const real = a !== null && !Number.isNaN(a) && filled(r) > 2 && !TOTAL.test(r.find(Boolean)!);
      issue(i, real ? 'error' : 'skipped', real ? 'Unreadable date' : 'Note, total or footer');
      continue;
    }
    if (a === null) { issue(i, 'skipped', 'No amount'); continue; }
    if (Number.isNaN(a)) { issue(i, 'error', 'Unreadable amount'); continue; }
    const b = num(at(r, 'balance'));
    res.transactions.push({
      row: i + 1, hint: hintOf(r), date: d, cents: toCents(a), payee: at(r, 'description') || at(r, 'memo'),
      memo: at(r, 'description') ? at(r, 'memo') : '', category: at(r, 'category'), fitid: at(r, 'id') || null,
      balance: b === null || Number.isNaN(b) ? null : toCents(b),
    });
  }
  if (future) res.warnings.push(`${future} row${future > 1 ? 's' : ''} dated in the future left out.`);
  if (pending) res.warnings.push(`${pending} pending transaction${pending > 1 ? 's' : ''} left out. They will import once they post.`);
  // An "ID" that repeats is a reference to something else, not a unique id.
  const ids = res.transactions.map((t) => t.fitid).filter(Boolean);
  if (new Set(ids).size < ids.length) for (const t of res.transactions) t.fitid = null;
  return res;
}

function readAcross(res: SectionResult, grid: string[][], head: number, issue: (row: number, l: 'error' | 'skipped', r: string) => void): SectionResult {
  const now = today(), header = grid[head];
  res.kind = 'balances';
  res.editable = false;
  res.headers = header;
  res.signature = 'across';
  const { order } = inferDateOrder(header.slice(1), now);
  const cols = header.map((c, i) => ({ i, d: i ? parsePeriod(c, order) : null })).filter((c): c is { i: number; d: string } => !!c.d);
  const future = cols.filter((c) => c.d > now).length;
  if (future) res.warnings.push(`${future} column${future > 1 ? 's' : ''} dated in the future left out.`);
  const seen = new Set<string>();
  const comma = usesDecimalComma(grid.slice(head + 1).flat());
  for (let r = head + 1; r < grid.length; r++) {
    const label = grid[r][0];
    if (!label || !filled(grid[r].slice(1)) || seen.has(label) || cols.every((c) => parsePeriod(grid[r][c.i] ?? '') !== null)) continue;
    const vals = cols.filter((c) => c.d <= now).map((c) => ({ d: c.d, n: parseNumber(grid[r][c.i] ?? '', comma) }));
    if (vals.some((v) => Number.isNaN(v.n))) { issue(r, 'skipped', 'Not a row of balances'); continue; }
    seen.add(label);
    for (const v of vals) if (v.n !== null) res.balances.push({ row: r + 1, hint: label, date: v.d, cents: toCents(v.n) });
  }
  res.sample = grid.slice(head + 1).filter(filled).slice(0, 5);
  return res;
}
