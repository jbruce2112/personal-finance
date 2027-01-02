import type { Db } from './db.js';
import { isoDate, today } from './import/values.js';
import { Valuer } from './valuation.js';

export interface Quote { currency: string; closes: { date: string; price: number }[]; /** `closes` are already adjusted for these. */ splits?: { date: string; ratio: number }[] }
export type QuoteSource = (symbol: string, from: string) => Promise<Quote>;

const HOST = 'https://query1.finance.yahoo.com';

/** Only the ticker symbol and a date range leave the machine. No quantities, balances or account details. */
export const yahoo: QuoteSource = async (symbol, from) => {
  const start = Math.floor(Date.parse(from) / 1000) - 7 * 86400;
  const url = `${HOST}/v8/finance/chart/${encodeURIComponent(symbol)}?interval=1d&period1=${start}&period2=${Math.floor(Date.now() / 1000) + 86400}&events=split`;
  const res = await fetch(url, { signal: AbortSignal.timeout(15_000), headers: { 'User-Agent': 'Mozilla/5.0' } });
  const body = (await res.json().catch(() => null)) as any;
  return parseChart(body, res.status);
};

export function parseChart(body: any, status = 200): Quote {
  const r = body?.chart?.result?.[0];
  if (!r) throw new Error(body?.chart?.error?.description ?? `Price service answered ${status}`);
  const off = r.meta?.gmtoffset ?? 0;
  const day = (t: number) => { const d = new Date((t + off) * 1000); return isoDate(d.getUTCFullYear(), d.getUTCMonth() + 1, d.getUTCDate())!; };
  const byDate = new Map<string, number>();
  (r.timestamp ?? []).forEach((t: number, i: number) => {
    const c = r.indicators?.quote?.[0]?.close?.[i];
    if (typeof c === 'number' && c > 0) byDate.set(day(t), c);
  });
  if (typeof r.meta?.regularMarketPrice === 'number' && r.meta.regularMarketTime) byDate.set(day(r.meta.regularMarketTime), r.meta.regularMarketPrice);
  if (!byDate.size) throw new Error('No prices available');
  const splits = Object.values(r.events?.splits ?? {}).filter((s: any) => s.numerator > 0 && s.denominator > 0).map((s: any) => ({ date: day(s.date), ratio: s.numerator / s.denominator }));
  return { currency: r.meta?.currency ?? 'USD', splits, closes: [...byDate].map(([date, price]) => ({ date, price })).sort((a, b) => (a.date < b.date ? -1 : 1)) };
}

export interface Security { key: string; quote_symbol: string | null; proxy_symbol: string | null; proxy_nav: number | null; proxy_date: string | null }

/** What to ask the price service for, or null when this holding is priced by hand. */
export function quoteSymbol(key: string, sec?: Security): string | null {
  if (sec?.quote_symbol !== null && sec?.quote_symbol !== undefined) return sec.quote_symbol || null;
  if (key.startsWith('C:')) return `${key.slice(2)}-USD`;
  if (key.startsWith('S:')) return key.slice(2).replace(/\.([A-Z])$/, '-$1');
  return null;
}

export interface RefreshResult { updated: number; failed: { key: string; reason: string }[]; at: string }

export async function refreshPrices(db: Db, source: QuoteSource = yahoo): Promise<RefreshResult> {
  const now = today(), v = Valuer.of(db);
  const held = new Map<string, { since: string; price: number | null }>();
  for (const l of v.accounts) {
    if (l.account.closed) continue;
    const cur = v.positions(l, now);
    for (const p of cur?.rows ?? []) {
      if (p.key === 'CASH') continue;
      const since = l.anchors.find((a) => a.set?.some((x) => x.key === p.key))!.date;
      const old = held.get(p.key);
      if (!old || since < old.since) held.set(p.key, { since, price: p.price });
    }
  }
  // Shares in the cash plan that haven't vested yet are worth a price too, even if none are held now.
  for (const c of db.prepare("SELECT key, min(date) first FROM cash_events WHERE kind = 'vest' GROUP BY key").all() as { key: string; first: string }[]) {
    // A past vest keeps the price of its day, so go back that far even if the holding was listed later.
    const old = held.get(c.key), since = c.first < now ? c.first : now;
    if (!old || since < old.since) held.set(c.key, { since, price: old?.price ?? null });
  }
  const secs = new Map((db.prepare('SELECT * FROM securities').all() as Security[]).map((s) => [s.key, s]));
  const failed: RefreshResult['failed'] = [], cache = new Map<string, Promise<Quote>>();
  let updated = 0;
  const get = (sym: string, from: string) => {
    if (!cache.has(sym + from)) cache.set(sym + from, source(sym, from));
    return cache.get(sym + from)!;
  };
  const one = async ([key, h]: [string, { since: string; price: number | null }]) => {
    const s = secs.get(key), proxy = s?.proxy_symbol && s.proxy_nav && s.proxy_date ? s : null;
    const sym = proxy ? proxy.proxy_symbol! : quoteSymbol(key, s);
    if (!sym) return;
    try {
      const from = proxy ? (proxy.proxy_date! < h.since ? proxy.proxy_date! : h.since) : h.since;
      const q = await get(sym, from);
      if (q.currency !== 'USD') throw new Error(`${sym} is quoted in ${q.currency}, not US dollars`);
      let closes = q.closes;
      if (proxy) {
        const base = closes.filter((c) => c.date <= proxy.proxy_date!).at(-1);
        if (!base) throw new Error(`No ${sym} price on ${proxy.proxy_date}`);
        closes = closes.filter((c) => c.date >= proxy.proxy_date!).map((c) => ({ date: c.date, price: (proxy.proxy_nav! * c.price) / base.price }));
      } else {
        // The service restates old prices after a split. Go back to the price on the day, which is what files say.
        closes = closes.map((c) => ({ date: c.date, price: (q.splits ?? []).reduce((p, s) => (s.date > c.date ? p * s.ratio : p), c.price) }));
        // A ticker can mean something else at the price service. Don't let that silently rewrite net worth.
        const known = db.prepare("SELECT date, price FROM prices WHERE key = ? AND source NOT IN ('quote', 'old-quote') ORDER BY date DESC, id DESC").get(key) as { date: string; price: number } | undefined;
        const near = known && closes.filter((c) => c.date <= known.date).at(-1);
        if (near && !s?.quote_symbol && Math.abs(near.price / known.price - 1) > 0.4) {
          throw new Error(`${sym} was ${near.price.toFixed(2)} on ${near.date} but your file says ${known.price.toFixed(2)}. Set the quote symbol by hand to confirm it.`);
        }
      }
      // The first day can be a weekend, so keep the close before it too.
      const start = closes.filter((c) => c.date <= h.since).at(-1) ?? closes.at(-1)!;
      closes = closes.filter((c) => c.date >= h.since || c === start);
      db.transaction(() => {
        // Someone changed where this price comes from in the meantime, so these are the wrong ones.
        if (JSON.stringify(db.prepare('SELECT * FROM securities WHERE key = ?').get(key)) !== JSON.stringify(s)) return;
        // The new source has answered, so what the one before it said can go.
        if (db.prepare("DELETE FROM prices WHERE key = ? AND source = 'old-quote'").run(key).changes) db.prepare('DELETE FROM splits WHERE key = ?').run(key);
        // Only what's new or different is written. Of two prices for one day the later row counts,
        // so a quote is also written again when something else was saved for its day after it.
        const had = new Map<string, number | null>();
        for (const r of db.prepare(`SELECT date, price, EXISTS (SELECT 1 FROM prices n WHERE n.key = p.key AND n.date = p.date AND n.id > p.id) passed
          FROM prices p WHERE key = ? AND source = 'quote'`).all(key) as { date: string; price: number; passed: number }[]) had.set(r.date, r.passed || had.has(r.date) ? null : r.price);
        const del = db.prepare("DELETE FROM prices WHERE key = ? AND date = ? AND source = 'quote'");
        const ins = db.prepare("INSERT INTO prices (key, date, price, source) VALUES (?, ?, ?, 'quote')");
        if (!proxy) for (const s of q.splits ?? []) db.prepare('INSERT INTO splits VALUES (?, ?, ?) ON CONFLICT DO UPDATE SET ratio = excluded.ratio WHERE ratio != excluded.ratio').run(key, s.date, s.ratio);
        for (const c of closes) if (had.get(c.date) !== c.price) { del.run(key, c.date); ins.run(key, c.date, c.price); }
      })();
      updated++;
    } catch (e) {
      failed.push({ key, reason: (e as Error).name === 'TimeoutError' ? 'The price service timed out' : (e as Error).message });
    }
  };
  // A few at a time: quick enough for a phone to wait for, without flooding the service.
  const queue = [...held];
  await Promise.all(Array.from({ length: 6 }, async () => { for (let next; (next = queue.shift());) await one(next); }));
  return { updated, failed, at: new Date().toISOString() };
}
