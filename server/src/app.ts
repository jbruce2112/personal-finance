import { createHash, randomBytes, scryptSync, timingSafeEqual } from 'node:crypto';
import { createReadStream, existsSync } from 'node:fs';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { promisify } from 'node:util';
import { gzip } from 'node:zlib';
import multipart from '@fastify/multipart';
import fastifyStatic from '@fastify/static';
import Fastify, { type FastifyInstance, type FastifyReply, type FastifyRequest } from 'fastify';
import type { Backups } from './backups.js';
import { cashRoutes } from './cash.js';
import { changeRoutes, latestChange } from './changes.js';
import { checkinRoutes, isDue, isPaidOff } from './checkin.js';
import { pruneFollow, type Follow } from './follow.js';
import { getSetting, isDebt, isInvestment, KINDS, prunePlans, securityKey, setSetting, type Db, type Kind } from './db.js';
import { followed, houseRoutes, houseStatus, type HouseSource } from './house.js';
import { body, HttpError } from './http.js';
import { loanRoutes, outlook } from './loans.js';
import { pageRoutes } from './pages.js';
import { buildPreview, commitImport, forgetParsed, undoImport, type ImportOptions } from './import/pipeline.js';
import { ImportError } from './import/types.js';
import { isoDate, today } from './import/values.js';
import { planRoutes } from './plans.js';
import { retirementGoal, retirementRoutes } from './retirement.js';
import { refreshPrices, quoteSymbol, yahoo, type QuoteSource, type RefreshResult, type Security } from './prices.js';
import { Valuer, type PositionRow } from './valuation.js';
import { version } from './version.js';

const hash = (s: string) => createHash('sha256').update(s).digest('hex');
const SESSION_DAYS = 90;
const date = { type: 'string', pattern: '^\\d{4}-\\d{2}-\\d{2}$' } as const;
const kind = { type: 'string', enum: Object.keys(KINDS) } as const;

export interface AppOptions { db: Db; backups?: Backups; webDir?: string; quotes?: QuoteSource; houses?: HouseSource; logger?: boolean; password?: string }

export function buildApp({ db, backups, webDir, quotes = yahoo, houses, logger = false, password }: AppOptions): FastifyInstance {
  const app = Fastify({ logger, bodyLimit: 5 * 1024 * 1024 });
  app.register(multipart, { limits: { fileSize: 25 * 1024 * 1024, files: 1 } });

  // ---- Sign in ----
  const makeHash = (pw: string) => { const salt = randomBytes(16); return `${salt.toString('hex')}:${scryptSync(pw, salt, 32).toString('hex')}`; };
  const check = (pw: string, stored: string) => { const [s, h] = stored.split(':'); return timingSafeEqual(scryptSync(pw, Buffer.from(s, 'hex'), 32), Buffer.from(h, 'hex')); };
  if (password) {
    const cur = getSetting<string | null>(db, 'password', null);
    if (!cur || !check(password, cur)) { setSetting(db, 'password', makeHash(password)); db.prepare('DELETE FROM sessions').run(); }
  }
  const token = (req: FastifyRequest) => /^Bearer (.+)$/.exec(req.headers.authorization ?? '')?.[1] ?? /(?:^|;\s*)pf_session=([^;]+)/.exec(req.headers.cookie ?? '')?.[1];
  const authed = (req: FastifyRequest) => {
    const t = token(req);
    return !!t && !!db.prepare('SELECT 1 FROM sessions WHERE token_hash = ? AND expires > ?').get(hash(t), Date.now());
  };
  const signIn = (reply: FastifyReply) => {
    const t = randomBytes(32).toString('base64url');
    db.prepare('DELETE FROM sessions WHERE expires < ?').run(Date.now());
    db.prepare('INSERT INTO sessions VALUES (?, ?)').run(hash(t), Date.now() + SESSION_DAYS * 864e5);
    reply.header('set-cookie', `pf_session=${t}; Path=/; HttpOnly; SameSite=Strict; Max-Age=${SESSION_DAYS * 86400}`);
    return { token: t };
  };
  let failures = 0, lockedUntil = 0;

  const OPEN = new Set(['/api/session', '/api/setup', '/api/login', '/api/health']);
  app.addHook('onRequest', async (req, reply) => {
    reply.header('x-content-type-options', 'nosniff').header('x-frame-options', 'DENY').header('referrer-policy', 'no-referrer')
      .header('content-security-policy', "default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; frame-ancestors 'none'");
    // Decided by the route that will answer. '/*' is the web app's own files, and an unknown address has no route.
    const route = req.routeOptions.url;
    if (route === undefined || route === '/*') return;
    reply.header('cache-control', 'no-store');
    if (!OPEN.has(route) && !authed(req)) throw new HttpError(401, 'Please sign in.');
  });
  // Before the compression below.
  pageRoutes(app);
  // Files are compressed when the web app is built; this does the answers. Only a string is JSON or text.
  app.addHook('onSend', async (req, reply, payload) => {
    if (typeof payload !== 'string' || payload.length < 1024 || !/\bgzip\b/.test(String(req.headers['accept-encoding'] ?? ''))) return payload;
    reply.header('content-encoding', 'gzip').header('vary', 'accept-encoding').removeHeader('content-length');
    return promisify(gzip)(payload);
  });
  app.setErrorHandler((e: any, _req, reply) => {
    const code = e instanceof ImportError ? 422 : (e.statusCode ?? 500);
    if (code >= 500) app.log.error(e);
    reply.code(code).send({ error: e.code === 'FST_REQ_FILE_TOO_LARGE' ? 'The file is larger than 25 MB.' : code >= 500 ? 'Something went wrong on the server. The log has details.' : e.message });
  });

  // Docker asks every 30 seconds, which would fill the log.
  app.get('/api/health', { logLevel: 'warn' }, async () => { db.prepare('SELECT 1').get(); return { ok: true }; });
  app.get('/api/session', async (req) => ({ setup: !getSetting(db, 'password', null), authed: authed(req) }));
  app.post('/api/setup', body({ password: { type: 'string', minLength: 8, maxLength: 200 } }, ['password']), async (req, reply) => {
    if (getSetting(db, 'password', null)) throw new HttpError(409, 'A password is already set.');
    setSetting(db, 'password', makeHash((req.body as any).password));
    return signIn(reply);
  });
  app.post('/api/login', body({ password: { type: 'string', maxLength: 200 } }, ['password']), async (req, reply) => {
    if (Date.now() < lockedUntil) throw new HttpError(429, 'Too many tries. Wait a minute and try again.');
    const stored = getSetting<string | null>(db, 'password', null);
    if (!stored || !check((req.body as any).password, stored)) {
      if (++failures >= 8) { lockedUntil = Date.now() + 60_000; failures = 0; }
      throw new HttpError(401, 'That password isn’t right.');
    }
    failures = 0;
    return signIn(reply);
  });
  app.post('/api/logout', async (req, reply) => {
    const t = token(req);
    if (t) db.prepare('DELETE FROM sessions WHERE token_hash = ?').run(hash(t));
    reply.header('set-cookie', 'pf_session=; Path=/; HttpOnly; SameSite=Strict; Max-Age=0');
    return { ok: true };
  });

  // ---- Overview ----
  /** A home that follows the index is as fresh as the last look at the index, even if the value was entered long ago. A loan is as fresh as the last payment it counted. */
  const asOf = (v: Valuer, l: Valuer['accounts'][number]) => {
    const entered = v.asOf(l, today()), checked = !entered ? null : l.index ? houseStatus(db).checked : v.lastPaid(l, today());
    return checked && checked > entered! ? checked : entered;
  };
  const summarize = (v: Valuer, l: Valuer['accounts'][number], d: string) => {
    const a = { ...l.account, closed: !!l.account.closed, group: KINDS[l.account.kind], cents: v.value(l, d), asOf: asOf(v, l), hasPositions: !!v.positions(l, d) };
    return { ...a, due: isDue(a), paidOff: isPaidOff(a) };
  };
  const back = (d: string, months: number) => {
    const y = +d.slice(0, 4), m = +d.slice(5, 7) - 1 - months, t = new Date(Date.UTC(y, m, 1)), last = new Date(Date.UTC(y, m + 1, 0)).getUTCDate();
    return isoDate(t.getUTCFullYear(), t.getUTCMonth() + 1, Math.min(last, +d.slice(8)))!;
  };
  const ALL = '1900-01-01';
  const startOf = (range: string, now: string) => ({ '1m': back(now, 1), '6m': back(now, 6), ytd: `${+now.slice(0, 4) - 1}-12-31`, '1y': back(now, 12), '5y': back(now, 60) } as Record<string, string>)[range] ?? ALL;
  /** How a figure changed since `start`, the first day of the chart. `nearest` is the last day by then with a figure. `period` is null when that isn't around the start of the range, and `since` says what it compares with instead. */
  const changeSince = (range: string, now: string, start: string, nearest: string, then: number, current: number) => {
    const slack = { '1m': 10, '6m': 31, ytd: 31, '1y': 45, '5y': 90 }[range], near = start === startOf(range, now) && slack !== undefined && Date.parse(start) - Date.parse(nearest) <= slack * 864e5;
    return { period: near ? range : null, since: near ? start : nearest, cents: current - then, pct: then > 0 ? (current - then) / then : null };
  };
  app.get('/api/overview', async (req) => {
    const range = (req.query as any).range ?? 'all', now = today(), v = Valuer.of(db);
    const current = v.totals(now), goal = retirementGoal(db, v, now);
    const from = startOf(range, now);
    const series = v.changeDates(from, now).map((d) => v.totals(d)).filter((t) => t.known);
    // Before the first debt was added, what was owed is unknown, not zero. The same goes for assets.
    const since = (side: 'assets' | 'debts') => {
      const first = v.accounts.filter((l) => isDebt(l.account.kind) === (side === 'debts')).map((l) => v.firstDay(l)).filter((d) => d !== null).sort()[0];
      return series.find((p) => p[side] !== 0 || (first && p.date >= first))?.date ?? null;
    };
    // A closed account matters to a time range only if it had a balance in it. One that never had any is listed under all time, so it can still be found.
    const inRange = (l: Valuer['accounts'][number]) => !l.account.closed || from === ALL || v.heldAnything(l, from, now);
    const known = v.changeDates(ALL, now, Infinity);
    const change = (label: string, d: string, slack: number) => {
      // Without a figure from around that day, "1 month" would really be comparing with something much older.
      const nearest = known.filter((x) => x <= d).at(-1);
      if (!nearest || Date.parse(d) - Date.parse(nearest) > slack * 864e5) return null;
      const then = v.totals(d);
      // Adding an old account today isn't growth, so say how many accounts the earlier figure lacks.
      return then.known ? { label, since: d, cents: current.net - then.net, pct: then.net > 0 ? (current.net - then.net) / then.net : null, newAccounts: current.known - then.known } : null;
    };
    /** What the chosen range changed, from the day its chart starts. */
    const changeIn = (m: 'net' | 'assets' | 'debts') => {
      const start = m === 'net' ? series[0]?.date : since(m);
      if (!start || start >= now) return null;
      // What you owe is a plain number here, so owing more is a plus.
      const sign = m === 'debts' ? -1 : 1, nearest = known.filter((x) => x <= start).at(-1) ?? start;
      // An old account added today isn't growth, so name the ones the earlier figure lacks.
      const added = v.accounts.map((l) => ({ name: l.account.name, cents: v.value(l, start) === null ? (v.value(l, now) ?? 0) * sign : 0 })).filter((a) => (m === 'net' ? a.cents !== 0 : a.cents > 0));
      return { ...changeSince(range, now, start, nearest, v.totals(start)[m] * sign, current[m] * sign), added };
    };
    return {
      ...current, backupFailed: backups?.failed ?? false, accounts: v.accounts.map((l) => ({ ...summarize(v, l, now), inRange: inRange(l) })), series, since: { assets: since('assets'), debts: since('debts') },
      change: { net: changeIn('net'), assets: changeIn('assets'), debts: changeIn('debts') },
      // Older iPhone apps read this list.
      changes: [change('1 month', back(now, 1), 10), change('This year', `${+now.slice(0, 4) - 1}-12-31`, 31), change('1 year', back(now, 12), 45)].filter(Boolean),
      why: latestChange(v, now),
      // A list, because that's what older iPhone apps read.
      goals: goal === null ? [] : [{ id: 0, name: 'Retirement', cents: goal, basis: 'investments', year: null, current: current.investments }],
    };
  });

  // ---- Accounts ----
  const need = (id: unknown) => {
    const a = db.prepare('SELECT * FROM accounts WHERE id = ?').get(Number(id)) as { id: number; kind: Kind } | undefined;
    if (!a) throw new HttpError(404, 'That account no longer exists.');
    return a;
  };
  const nameOf = (s: string) => { const n = s.trim(); if (!n) throw new HttpError(400, 'Give the account a name.'); return n; };
  const cents = { type: 'integer', minimum: -1e14, maximum: 1e14 };
  const notFuture = (d: string) => { if (!isoDate(+d.slice(0, 4), +d.slice(5, 7), +d.slice(8)) || d > today()) throw new HttpError(400, 'Choose a date that isn’t in the future.'); return d; };
  app.post('/api/accounts', body({ name: { type: 'string', minLength: 1, maxLength: 100 }, institution: { type: 'string', maxLength: 100 }, kind, cents, date }, ['name', 'kind']), async (req) => {
    const b = req.body as any;
    if (b.date) notFuture(b.date);
    return db.transaction(() => {
      const id = Number(db.prepare('INSERT INTO accounts (name, institution, kind) VALUES (?, ?, ?)').run(nameOf(b.name), b.institution ?? '', b.kind).lastInsertRowid);
      if (b.cents !== undefined) db.prepare('INSERT INTO balances (account_id, date, cents) VALUES (?, ?, ?)').run(id, b.date ?? today(), b.cents);
      return { id };
    })();
  });
  /** An amount entered under the wrong type has the wrong sign: 10,000 on a loan means owed, and is stored negative. */
  const turnAround = (id: number, debt: boolean) => {
    const n = db.prepare('SELECT total(cents > 0) pos, total(cents < 0) neg FROM balances WHERE account_id = ?').get(id) as { pos: number; neg: number };
    if (debt ? n.pos > n.neg : n.neg > n.pos) db.prepare('UPDATE balances SET cents = -cents WHERE account_id = ?').run(id);
    // How a file's signs were read depended on the type, so work it out afresh next time.
    db.prepare('DELETE FROM import_signs WHERE account_id = ?').run(id);
  };
  /**
   * A ticker is a coin in a crypto account and a stock anywhere else, so holdings change name with the type.
   * What was typed or imported about them goes along, and stays under the old name too, for other accounts.
   */
  const rename = (account: number, kind: Kind) => {
    const mine = 'set_id IN (SELECT id FROM position_sets WHERE account_id = ?)';
    const held = db.prepare(`SELECT DISTINCT key, symbol, name FROM positions WHERE ${mine}`).all(account) as { key: string; symbol: string; name: string }[];
    const moved = new Map<string, string>();
    for (const p of held) {
      const key = securityKey(p.symbol, p.name, kind);
      if (key === p.key) continue;
      db.prepare(`UPDATE positions SET key = ? WHERE key = ? AND symbol = ? AND name = ? AND ${mine}`).run(key, p.key, p.symbol, p.name, account);
      moved.set(p.key, key);
    }
    for (const [from, to] of moved) {
      // Looked-up prices are left behind: they were for the other thing.
      db.prepare(`INSERT INTO prices (key, date, price, source, import_id) SELECT ?, date, price, source, import_id FROM prices p
        WHERE key = ? AND source IN ('manual', 'import') AND NOT EXISTS (SELECT 1 FROM prices n WHERE n.key = ? AND n.date = p.date) ORDER BY id`).run(to, from, to);
      db.prepare('INSERT OR IGNORE INTO securities SELECT ?, quote_symbol, proxy_symbol, proxy_nav, proxy_date FROM securities WHERE key = ?').run(to, from);
    }
    const cash = getSetting<{ follow?: Follow } | null>(db, 'cash', null), fund = cash?.follow?.fund;
    if (fund?.accountId === account && fund.key && moved.has(fund.key)) setSetting(db, 'cash', { ...cash, follow: { ...cash!.follow, fund: { ...fund, key: moved.get(fund.key) } } });
  };
  app.patch('/api/accounts/:id', body({ name: { type: 'string', minLength: 1, maxLength: 100 }, institution: { type: 'string', maxLength: 100 }, kind, closed: { type: 'boolean' } }), async (req) => {
    const a = need((req.params as any).id), b = req.body as any;
    if (b.name !== undefined) b.name = nameOf(b.name);
    db.transaction(() => {
      for (const k of ['name', 'institution', 'kind', 'closed']) if (b[k] !== undefined) db.prepare(`UPDATE accounts SET ${k} = ? WHERE id = ?`).run(typeof b[k] === 'boolean' ? +b[k] : b[k], a.id);
      if (b.kind && isDebt(b.kind) !== isDebt(a.kind)) turnAround(a.id, isDebt(b.kind));
      if (b.kind && (b.kind === 'crypto') !== (a.kind === 'crypto')) rename(a.id, b.kind);
    })();
    return { ok: true };
  });
  app.delete('/api/accounts/:id', async (req) => {
    const { id } = need((req.params as any).id);
    db.transaction(() => { db.prepare('DELETE FROM accounts WHERE id = ?').run(id); prunePlans(db); pruneFollow(db); })();
    return { ok: true };
  });
  /** One account's value over a time range. Null until it's known on two days, because one balance draws no line. Without a range it's the past year, or all of it when nothing changed in that year. */
  const history = (v: Valuer, l: Valuer['accounts'][number], now: string, asked?: string) => {
    const first = v.firstDay(l), known = v.changeDates(ALL, now, Infinity, [l]).filter((d) => first !== null && d >= first);
    // Today is always in the list, even if nothing happened.
    if (first === null || first >= now || (known.length === 2 && v.value(l, first) === v.value(l, now) && ![...l.anchors, ...l.txns].some((x) => x.date === now))) return null;
    const over = (range: string) => {
      const from = startOf(range, now);
      return v.changeDates(from > first ? from : first, now, 260, [l]).map((d) => ({ date: d, cents: v.value(l, d)! }));
    };
    const year = asked ? null : over('1y'), range = asked || (year!.some((p) => p.cents !== year![0].cents) ? '1y' : 'all');
    const points = range === '1y' && year ? year : over(range), start = points[0];
    // What you owe is a plain number in the change, so owing more is a plus. An index has a level for every day.
    const sign = isDebt(l.account.kind) ? -1 : 1, nearest = l.index ? start.date : known.filter((d) => d <= start.date).at(-1) ?? start.date;
    return { range, points, change: { ...changeSince(range, now, start.date, nearest, start.cents * sign, points.at(-1)!.cents * sign), added: [] } };
  };
  app.get('/api/accounts/:id', async (req) => {
    const a = need((req.params as any).id), now = today(), v = Valuer.of(db), l = v.accounts.find((x) => x.account.id === a.id)!;
    const offset = Math.max(0, Number((req.query as any).offset) || 0);
    const priced = (h: ReturnType<Valuer['positions']>) => h?.rows.map((p) => ({ ...p, cents: v.positionCents(p, now), current: p.key === 'CASH' ? 1 : (v.price(p.key, now)?.price ?? p.price) })) ?? null;
    const positions = priced(v.positions(l, now)), last = positions ? null : v.lastPositions(l, now);
    return {
      ...summarize(v, l, now),
      chart: history(v, l, now, (req.query as any).range),
      outlook: l.account.loan && outlook(l.account.loan, -(v.value(l, now) ?? 0), now),
      follows: l.account.kind === 'property' ? followed(db, l.account.area) : null,
      positions,
      // Still a good start for the next list, when a newer balance has replaced it.
      lastPositions: last && { date: last.date, rows: priced(last)! },
      balances: db.prepare('SELECT id, date, cents, import_id FROM balances WHERE account_id = ? ORDER BY date DESC, id DESC LIMIT 200').all(a.id),
      transactions: db.prepare('SELECT id, date, cents, payee, memo, category FROM transactions WHERE account_id = ? ORDER BY date DESC, id DESC LIMIT 100 OFFSET ?').all(a.id, offset),
      transactionCount: (db.prepare('SELECT count(*) n FROM transactions WHERE account_id = ?').get(a.id) as { n: number }).n,
    };
  });
  /** On a day with a list of holdings the list is what counts, so a balance would be saved and never used. */
  const noHoldings = (account: number, d: string) => {
    if (db.prepare('SELECT 1 FROM position_sets WHERE account_id = ? AND date = ?').get(account, d)) throw new HttpError(400, 'The holdings from that day already set this account’s value. Edit the holdings instead.');
    return d;
  };
  app.post('/api/accounts/:id/balances', body({ cents, date }, ['cents']), async (req) => {
    const a = need((req.params as any).id), b = req.body as any;
    db.prepare('INSERT INTO balances (account_id, date, cents) VALUES (?, ?, ?)').run(a.id, noHoldings(a.id, notFuture(b.date ?? today())), b.cents);
    return { ok: true };
  });
  /** A corrected balance is the person's own, so undoing the import it came from leaves it. It's entered anew, because the last one entered for a day is the one that counts. */
  app.put('/api/balances/:id', body({ cents, date }, ['cents', 'date']), async (req) => {
    const id = Number((req.params as any).id), b = req.body as any, old = db.prepare('SELECT account_id FROM balances WHERE id = ?').get(id) as { account_id: number } | undefined;
    if (!old) throw new HttpError(404, 'That balance no longer exists.');
    noHoldings(old.account_id, notFuture(b.date));
    db.transaction(() => {
      db.prepare('DELETE FROM balances WHERE id = ?').run(id);
      db.prepare('INSERT INTO balances (account_id, date, cents) VALUES (?, ?, ?)').run(old.account_id, b.date, b.cents);
    })();
    return { ok: true };
  });
  app.delete('/api/balances/:id', async (req) => { db.prepare('DELETE FROM balances WHERE id = ?').run(Number((req.params as any).id)); return { ok: true }; });
  /** Saves the whole list of holdings, as of today by default. Earlier lists stay as history. */
  app.put('/api/accounts/:id/positions', body({
    date,
    positions: { type: 'array', maxItems: 2000, items: { type: 'object', additionalProperties: false, required: ['symbol', 'quantity'], properties: { symbol: { type: 'string', maxLength: 60 }, name: { type: 'string', maxLength: 200 }, quantity: { type: 'number' }, price: { type: ['number', 'null'], minimum: 0 } } } },
  }, ['positions']), async (req) => {
    const a = need((req.params as any).id), b = req.body as any, d = notFuture(b.date ?? today());
    if (!isInvestment(a.kind)) throw new HttpError(400, 'Only investment accounts have holdings.');
    const v = Valuer.of(db), prev = v.lastPositions(v.accounts.find((x) => x.account.id === a.id)!, d)?.rows ?? [];
    db.transaction(() => {
      const set = db.prepare('INSERT INTO position_sets (account_id, date) VALUES (?, ?)').run(a.id, d).lastInsertRowid;
      for (const p of b.positions) {
        const name = (p.name ?? '').trim(), key = securityKey(p.symbol, name, a.kind), old = prev.find((x) => x.key === key);
        if (key === 'N:') throw new HttpError(400, 'Every holding needs a ticker or a name.');
        const price = p.price ?? v.price(key, d)?.price ?? old?.price ?? null;
        db.prepare('INSERT INTO positions (set_id, key, symbol, name, quantity, price, factor, cost_cents) VALUES (?,?,?,?,?,?,?,?)')
          .run(set, key, p.symbol.trim(), name, p.quantity, price, old?.factor ?? 1, old && old.quantity === p.quantity ? old.cost_cents : null);
        if (p.price != null && key !== 'CASH') db.prepare("INSERT INTO prices (key, date, price, source) VALUES (?, ?, ?, 'manual')").run(key, d, p.price);
      }
    })();
    return { ok: true };
  });

  changeRoutes(app, db);
  planRoutes(app, db);
  retirementRoutes(app, db);
  cashRoutes(app, db);
  houseRoutes(app, db, houses);
  loanRoutes(app, db);

  // ---- Holdings and prices ----
  app.get('/api/holdings', async () => {
    const now = today(), v = Valuer.of(db), out = new Map<string, any>();
    const secs = new Map((db.prepare('SELECT * FROM securities').all() as Security[]).map((s) => [s.key, s]));
    const accounts: { id: number; name: string; kind: Kind; closed: boolean; cents: number; asOf: string | null; count: number | null }[] = [], addTo: { id: number; name: string }[] = [];
    let other = 0;
    for (const l of v.accounts) {
      if (!isInvestment(l.account.kind)) continue;
      const cur = v.positions(l, now), cents = v.value(l, now);
      if (cents !== null) accounts.push({ id: l.account.id, name: l.account.name, kind: l.account.kind, closed: !!l.account.closed, cents, asOf: v.asOf(l, now), count: cur && new Set(cur.rows.map((p) => p.key)).size });
      if (!l.account.closed && (cur || !cents)) addTo.push({ id: l.account.id, name: l.account.name });
      if (!cur) { other += cents ?? 0; continue; }
      for (const p of cur.rows) {
        const c = v.positionCents(p, now), pr = v.price(p.key, now), s = secs.get(p.key);
        const h = out.get(p.key) ?? {
          key: p.key, symbol: p.symbol, name: p.name, quantity: 0, cents: 0, costCents: 0, costKnown: true, price: p.key === 'CASH' ? 1 : (pr?.price ?? p.price), priceDate: pr?.date ?? null,
          quoteSymbol: p.key === 'CASH' ? null : quoteSymbol(p.key, s), custom: s?.quote_symbol != null,
          proxy: s?.proxy_symbol ? { symbol: s.proxy_symbol, nav: s.proxy_nav, date: s.proxy_date } : null, accounts: [],
        };
        h.quantity += p.quantity;
        h.cents += c;
        h.name ||= p.name;
        if (p.cost_cents === null) h.costKnown = false; else h.costCents += p.cost_cents;
        h.accounts.push({ id: l.account.id, name: l.account.name, quantity: p.quantity, cents: c });
        out.set(p.key, h);
      }
    }
    return {
      holdings: [...out.values()].sort((a, b) => b.cents - a.cents), unlistedCents: other, accounts: accounts.sort((a, b) => b.cents - a.cents), addTo,
      quotes: { enabled: getSetting(db, 'quotes', false), last: getSetting<RefreshResult | null>(db, 'lastRefresh', null) },
    };
  });
  /** Saves a changed list as of today. The holdings nobody touched keep their cost. */
  const saveRows = (v: Valuer, account: number, rows: PositionRow[]) => {
    const d = today(), set = db.prepare('INSERT INTO position_sets (account_id, date) VALUES (?, ?)').run(account, d).lastInsertRowid;
    const add = db.prepare('INSERT INTO positions (set_id, key, symbol, name, quantity, price, factor, cost_cents) VALUES (?,?,?,?,?,?,?,?)');
    for (const p of rows) add.run(set, p.key, p.symbol, p.name, p.quantity, v.price(p.key, d)?.price ?? p.price, p.factor, p.cost_cents);
  };
  checkinRoutes(app, db, summarize, saveRows);
  const held = (v: Valuer, id: number) => v.positions(v.accounts.find((x) => x.account.id === id)!, today())?.rows ?? null;
  /** Changes how much of one holding each account has. 0 removes it there. */
  app.put('/api/holdings', body({
    key: { type: 'string', maxLength: 200 },
    accounts: { type: 'array', minItems: 1, maxItems: 500, items: { type: 'object', additionalProperties: false, required: ['id', 'quantity'], properties: { id: { type: 'integer' }, quantity: { type: 'number' } } } },
  }, ['key', 'accounts']), async (req) => {
    const b = req.body as { key: string; accounts: { id: number; quantity: number }[] };
    db.transaction(() => {
      const v = Valuer.of(db);
      for (const { id, quantity } of b.accounts) {
        need(id);
        const rows = held(v, id) ?? [], at = rows.findIndex((p) => p.key === b.key);
        if (at < 0) throw new HttpError(409, 'That account no longer has this holding. Reload the page and try again.');
        const same = rows.filter((p) => p.key === b.key).reduce((s, p) => s + p.quantity, 0) === quantity;
        // A file can list one holding in several lots. The new amount stands for all of them.
        if (!same) saveRows(v, id, rows.flatMap((p, i) => (p.key !== b.key ? [p] : i === at && quantity ? [{ ...p, quantity, cost_cents: null }] : [])));
      }
    })();
    return { ok: true };
  });
  app.post('/api/holdings', body({
    account: { type: 'integer' }, symbol: { type: 'string', maxLength: 60 }, name: { type: 'string', maxLength: 200 }, quantity: { type: 'number' }, price: { type: ['number', 'null'], minimum: 0 },
  }, ['account', 'symbol', 'quantity']), async (req) => {
    const b = req.body as { account: number; symbol: string; name?: string; quantity: number; price?: number | null }, a = need(b.account), d = today();
    if (!isInvestment(a.kind)) throw new HttpError(400, 'Only investment accounts have holdings.');
    const symbol = b.symbol.trim(), name = (b.name ?? '').trim(), key = securityKey(symbol, name, a.kind);
    if (key === 'N:') throw new HttpError(400, 'Enter a ticker or a name.');
    if (!b.quantity) throw new HttpError(400, 'Enter a quantity other than 0.');
    const v = Valuer.of(db), rows = held(v, a.id);
    // One holding would stand in for the whole balance.
    if (!rows && v.value(v.accounts.find((x) => x.account.id === a.id)!, d)) throw new HttpError(409, 'This account only has a total balance. Open it and list everything it holds.');
    if (rows?.some((p) => p.key === key)) throw new HttpError(409, 'That account already has this holding. Use Edit beside it to change the amount.');
    const sec = db.prepare('SELECT * FROM securities WHERE key = ?').get(key) as Security | undefined;
    if (key !== 'CASH' && b.price == null && !v.price(key, d) && !(getSetting(db, 'quotes', false) && (quoteSymbol(key, sec) || sec?.proxy_symbol))) throw new HttpError(400, 'Enter a price. There is no known one for this holding.');
    db.transaction(() => {
      if (b.price != null && key !== 'CASH') db.prepare("INSERT INTO prices (key, date, price, source) VALUES (?, ?, ?, 'manual')").run(key, d, b.price);
      saveRows(Valuer.of(db), a.id, [...(rows ?? []), { key, symbol, name, quantity: b.quantity, price: b.price ?? null, factor: 1, cost_cents: null }]);
    })();
    return { ok: true };
  });
  app.put('/api/securities', body({
    key: { type: 'string', maxLength: 200 }, quoteSymbol: { type: ['string', 'null'], maxLength: 20, pattern: '^[A-Za-z0-9.\\-^=]*$' },
    proxy: { type: ['object', 'null'], additionalProperties: false, required: ['symbol', 'nav', 'date'], properties: { symbol: { type: 'string', pattern: '^[A-Za-z0-9.\\-^=]{1,20}$' }, nav: { type: 'number', exclusiveMinimum: 0 }, date } },
    price: { type: 'number', exclusiveMinimum: 0 },
  }, ['key']), async (req) => {
    const b = req.body as any;
    db.transaction(() => {
      if (b.proxy) notFuture(b.proxy.date);
      db.prepare('INSERT OR REPLACE INTO securities VALUES (?, ?, ?, ?, ?)').run(b.key, b.quoteSymbol?.toUpperCase() ?? null, b.proxy?.symbol.toUpperCase() ?? null, b.proxy?.nav ?? null, b.proxy?.date ?? null);
      // Prices fetched under the old rule stay until the new one has some, so a failed lookup can't lower the value.
      if (b.price) db.prepare("DELETE FROM prices WHERE key = ? AND source IN ('quote', 'old-quote')").run(b.key);
      else db.prepare("UPDATE prices SET source = 'old-quote' WHERE key = ? AND source = 'quote'").run(b.key);
      if (b.price) db.prepare("INSERT INTO prices (key, date, price, source) VALUES (?, ?, ?, 'manual')").run(b.key, today(), b.price);
      if (b.proxy) db.prepare("INSERT INTO prices (key, date, price, source) VALUES (?, ?, ?, 'manual')").run(b.key, b.proxy.date, b.proxy.nav);
    })();
    again = !!running;
    return { ok: true };
  });
  /** `again`: a price source changed while prices were being fetched, so that round may have missed it. */
  let running: Promise<RefreshResult> | null = null, again = false;
  const fetchAll = async () => { let r; do { again = false; r = await refreshPrices(db, quotes); } while (again); return r; };
  const refresh = () => (running ??= fetchAll().then((r) => { setSetting(db, 'lastRefresh', r); return r; }).finally(() => { running = null; }));
  app.post('/api/prices/refresh', async () => {
    if (!getSetting(db, 'quotes', false)) throw new HttpError(409, 'Turn on automatic prices first.');
    return refresh();
  });
  app.decorate('refreshIfEnabled', async () => { if (getSetting(db, 'quotes', false)) await refresh(); });

  // ---- Settings ----
  app.get('/api/settings', async () => ({ version, quotes: getSetting(db, 'quotes', false), birthYear: getSetting(db, 'birthYear', null), color: getSetting(db, 'color', 'blue'), lastBackup: getSetting(db, 'lastBackup', null), plans: (db.prepare('SELECT count(*) n FROM scenarios').get() as { n: number }).n }));
  app.put('/api/settings', body({
    quotes: { type: 'boolean' },
    birthYear: { type: ['integer', 'null'], minimum: 1900, maximum: 2100 },
    // The web app's style.css and the iPhone app's Look.swift hold the shades.
    color: { type: 'string', enum: ['blue', 'teal', 'green', 'purple', 'pink'] },
  }), async (req) => {
    const b = req.body as any;
    for (const k of ['quotes', 'birthYear', 'color']) if (b[k] !== undefined) setSetting(db, k, b[k]);
    return { ok: true };
  });
  app.get('/api/backup', async (_req, reply) => {
    const dir = await mkdtemp(join(tmpdir(), 'pf-')), f = join(dir, 'b.db');
    try {
      await db.backup(f);
      return reply.header('content-type', 'application/octet-stream').header('content-disposition', `attachment; filename="personal-finance-${today()}.db"`).send(await readFile(f));
    } finally { await rm(dir, { recursive: true, force: true }); }
  });

  app.get('/api/backups', async () => ({ failed: backups?.failed ?? false, copies: backups?.list() ?? [] }));
  app.get('/api/backups/:name', async (req, reply) => {
    const { name } = req.params as { name: string }, f = backups?.path(name);
    if (!f) throw new HttpError(404, 'That backup no longer exists.');
    return reply.header('content-type', 'application/octet-stream').header('content-disposition', `attachment; filename="${name}"`).send(createReadStream(f));
  });

  // ---- Imports ----
  app.post('/api/imports', async (req) => {
    const f = await req.file();
    if (!f) throw new HttpError(400, 'Choose a file to import.');
    const buf = await f.toBuffer();
    db.prepare("DELETE FROM imports WHERE status = 'pending' AND created_at < datetime('now', '-1 day')").run();
    const id = Number(db.prepare("INSERT INTO imports (filename, sha256, format, status, raw) VALUES (?, ?, '', 'pending', ?)").run(f.filename.slice(0, 255), createHash('sha256').update(buf).digest('hex'), buf).lastInsertRowid);
    try {
      const p = await buildPreview(db, id);
      db.prepare('UPDATE imports SET format = ? WHERE id = ?').run(p.format, id);
      return p;
    } catch (e) {
      db.prepare('DELETE FROM imports WHERE id = ?').run(id);
      throw e;
    }
  });
  const importBody = { schema: { body: { type: 'object', additionalProperties: false, properties: {
    sections: { type: 'object', additionalProperties: { type: 'object', additionalProperties: false, properties: {
      skip: { type: 'boolean' }, kind: { type: 'string', enum: ['transactions', 'positions', 'balances'] }, dateOrder: { type: 'string', enum: ['mdy', 'dmy', 'ymd'] }, positionsDate: date,
      mapping: { type: 'object', additionalProperties: { type: 'integer', minimum: 0, maximum: 1000 } } } } },
    accounts: { type: 'object', additionalProperties: { type: 'object', additionalProperties: false, minProperties: 1, maxProperties: 1, properties: {
      accountId: { type: 'integer' }, skip: { type: 'boolean', const: true }, create: { type: 'object', additionalProperties: false, required: ['name', 'kind'], properties: { name: { type: 'string', minLength: 1, maxLength: 100 }, kind } } } } },
    signs: { type: 'object', additionalProperties: { type: 'string', enum: ['auto', 'normal', 'flipped'] } },
    include: { type: 'array', items: { type: 'string' } }, exclude: { type: 'array', items: { type: 'string' } },
  } } } };
  app.post('/api/imports/:id/preview', importBody, async (req) => buildPreview(db, Number((req.params as any).id), req.body as ImportOptions));
  app.post('/api/imports/:id/commit', importBody, async (req) => {
    const r = await commitImport(db, Number((req.params as any).id), req.body as ImportOptions);
    if (r.positions && getSetting(db, 'quotes', false)) refresh().catch((e) => app.log.error(e));
    return r;
  });
  app.post('/api/imports/:id/undo', async (req) => { undoImport(db, Number((req.params as any).id)); return { ok: true }; });
  app.delete('/api/imports/:id', async (req) => { db.prepare("DELETE FROM imports WHERE id = ? AND status = 'pending'").run(Number((req.params as any).id)); forgetParsed(db); return { ok: true }; });
  app.get('/api/imports', async () => (db.prepare("SELECT id, filename, format, status, summary, committed_at FROM imports WHERE status != 'pending' ORDER BY id DESC LIMIT 100").all() as any[]).map((r) => ({ ...r, summary: JSON.parse(r.summary) })));

  // ---- Web app ----
  if (webDir && existsSync(webDir)) {
    app.register(fastifyStatic, {
      root: webDir, preCompressed: true,
      // These have a code in their name that changes with what's in them, so a browser never has to ask again.
      setHeaders: (res, path) => { if (/[\\/]assets[\\/]/.test(path)) res.header('cache-control', 'public, max-age=31536000, immutable'); },
    });
    app.setNotFoundHandler((req, reply) => (req.url.startsWith('/api/') || req.method !== 'GET' ? reply.code(404).send({ error: 'Not found' }) : reply.sendFile('index.html')));
  }
  return app;
}
