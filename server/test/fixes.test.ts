// Bugs found in review on 2026-12-30, one test each. All names and numbers are made up.
import { beforeEach, describe, expect, it } from 'vitest';
import { buildApp } from '../src/app.js';
import { openDb, type Db } from '../src/db.js';
import { buildPreview, commitImport, undoImport, type ImportOptions } from '../src/import/pipeline.js';
import { today } from '../src/import/values.js';
import { parseChart, refreshPrices, type Quote } from '../src/prices.js';
import { Valuer } from '../src/valuation.js';

let db: Db, app: ReturnType<typeof buildApp>, headers: Record<string, string>, n = 0;
const T = today(), ago = (d: number) => new Date(Date.parse(T) - d * 864e5).toISOString().slice(0, 10);
const call = async (method: any, url: string, payload?: any) => (await app.inject({ method, url, payload, headers })).json();
const upload = (name: string, text: string) => Number(db.prepare("INSERT INTO imports (filename, sha256, format, status, raw) VALUES (?, ?, '', 'pending', ?)").run(name, String(n++), Buffer.from(text)).lastInsertRowid);
const preview = (name: string, text: string, o?: ImportOptions) => buildPreview(db, upload(name, text), o);
const run = async (name: string, text: string, o: ImportOptions = {}) => { const id = upload(name, text); await commitImport(db, id, o); return id; };
const net = (d = T) => new Valuer(db).totals(d).net / 100;
const csv = (rows: [number, string, number][]) => `Date,Description,Amount\n${rows.map(([d, p, a]) => `${ago(d)},${p},${a}`).join('\n')}\n`;
const txn = (d: number, amount: number, id: string, name: string) => `<STMTTRN><DTPOSTED>${ago(d).replace(/-/g, '')}<TRNAMT>${amount}<FITID>${id}<NAME>${name}</STMTTRN>`;
const ofx = (type: string, balance: number, txns: string, card = type === 'CARD') => `<OFX><${card ? 'CC' : ''}STMTRS><ACCTID>9991234${card ? '' : `<ACCTTYPE>${type}`}<BANKTRANLIST>${txns}</BANKTRANLIST><LEDGERBAL><BALAMT>${balance}<DTASOF>${T.replace(/-/g, '')}</LEDGERBAL></${card ? 'CC' : ''}STMTRS></OFX>`;
beforeEach(async () => {
  db = openDb(':memory:');
  app = buildApp({ db });
  headers = { authorization: `Bearer ${(await app.inject({ method: 'POST', url: '/api/setup', payload: { password: 'long enough' } })).json().token}` };
});

describe('debts', () => {
  it('reads a positive balance on a credit line as money owed', async () => {
    await run('a.ofx', ofx('CREDITLINE', 25000, txn(5, 300, '1', 'PAYMENT')));
    expect(net()).toBe(-25000);
  });
  it('does the same for a card paid down this month, unless told the card is in credit', async () => {
    const file = ofx('CARD', 1200, txn(5, 500, '1', 'PAYMENT') + txn(4, -80, '2', 'SHOP'));
    const p = await preview('a.ofx', file);
    expect(p.balances[0].cents).toBe(-120000);
    expect(p.warnings.join()).toContain('money you owe');
    const kept = await preview('a.ofx', file, { signs: { [p.accounts[0].hint]: 'normal' } });
    expect(kept.balances[0].cents).toBe(120000);
    expect(kept.accounts[0]).toMatchObject({ sign: 'normal', hasTransactions: true });
    await run('b.ofx', ofx('CARD', -1200, ''));
    expect(net()).toBe(-1200);
  });
  it('turns balances around when an account becomes a debt, and back', async () => {
    const { id } = await call('POST', '/api/accounts', { name: 'Car', kind: 'other_asset', cents: 1000000 });
    await call('PATCH', `/api/accounts/${id}`, { kind: 'loan' });
    expect(net()).toBe(-10000);
    await call('PATCH', `/api/accounts/${id}`, { kind: 'mortgage' });
    expect(net()).toBe(-10000);
    await call('PATCH', `/api/accounts/${id}`, { kind: 'other_asset' });
    expect(net()).toBe(10000);
  });
  it('leaves a debt that is already negative alone', async () => {
    const { id } = await call('POST', '/api/accounts', { name: 'Card', kind: 'checking', cents: -5000 });
    await call('PATCH', `/api/accounts/${id}`, { kind: 'credit_card' });
    expect(net()).toBe(-50);
  });
});

it('does not make up a balance from transactions alone', async () => {
  const file = csv([[3, 'Shop', -10], [2, 'Cafe', -5]]);
  expect((await preview('Checking.csv', file)).warnings.join()).toContain('no balance');
  await run('Checking.csv', file);
  expect((await call('GET', '/api/overview')).accounts[0]).toMatchObject({ cents: null, asOf: null });
  expect(net()).toBe(0);
  await call('POST', '/api/accounts/1/balances', { cents: 10000, date: ago(2) });
  expect([net(), net(ago(3))]).toEqual([100, 105]);
  expect((await preview('Checking.csv', csv([[1, 'Bar', -1]]))).warnings).toEqual([]);
});

describe('stock splits', () => {
  // 10 shares at $100, split 10 for 1 ten days ago. The service restates every close to $10.
  const quote = async (): Promise<Quote> => ({ currency: 'USD', closes: [40, 30, 20, 10, 5, 0].map((d) => ({ date: ago(d), price: 10 })), splits: [{ date: ago(10), ratio: 10 }] });
  const hold = (d: number, quantity: number, price: number) => call('PUT', '/api/accounts/1/positions', { date: ago(d), positions: [{ symbol: 'ACME', quantity, price }] });
  beforeEach(() => call('POST', '/api/accounts', { name: 'B', kind: 'brokerage' }));
  const all = () => [40, 30, 11, 10, 5, 0].map((d) => net(ago(d)));

  it('keeps the value level before and after the holdings are updated', async () => {
    await hold(40, 10, 100);
    expect((await refreshPrices(db, quote)).failed).toEqual([]);
    expect(all()).toEqual(Array(6).fill(1000));
    expect((await call('GET', '/api/holdings')).holdings[0]).toMatchObject({ quantity: 100, price: 10, cents: 100000 });
    await hold(5, 100, 10);
    await refreshPrices(db, quote);
    expect(all()).toEqual(Array(6).fill(1000));
  });
  it('reads splits from the price service', () => {
    const t = Date.parse('2026-01-05T14:30:00Z') / 1000;
    expect(parseChart({ chart: { result: [{ meta: { currency: 'USD', gmtoffset: -18000 }, timestamp: [t], events: { splits: { [t]: { date: t, numerator: 3, denominator: 2 } } }, indicators: { quote: [{ close: [11] }] } }] } }).splits)
      .toEqual([{ date: '2026-01-05', ratio: 1.5 }]);
  });
});

describe('imports', () => {
  it('does not send another bank’s transactions.csv to the first bank’s account', async () => {
    await run('transactions.csv', csv([[20, 'Pay', 100]]), { accounts: { transactions: { create: { name: 'Bank A', kind: 'checking' } } } });
    const other = `Posted Date,Payee,Debit,Credit\n${ago(9)},Cafe,5.00,\n`;
    expect((await preview('transactions (1).csv', other)).accounts[0]).toMatchObject({ remembered: false, target: { create: {} } });
    await run('transactions.csv', other, { accounts: { transactions: { create: { name: 'Bank B', kind: 'checking' } } } });
    const a = await preview('transactions.csv', csv([[2, 'Pay', 100]])), b = await preview('transactions.csv', `Posted Date,Payee,Debit,Credit\n${ago(3)},Cafe,6.00,\n`);
    expect([a, b].map((p) => p.accounts[0].target)).toEqual([{ accountId: 1 }, { accountId: 2 }]);
    expect(a.warnings.join()).toContain('Bank A');
  });
  it('reads a card’s signs the way it was told to last time', async () => {
    const o: ImportOptions = { accounts: { Card: { create: { name: 'Card', kind: 'credit_card' } } } }, file = csv([[9, 'Shop', 200], [8, 'Payment', -100]]);
    await run('Card.csv', file, { ...o, signs: { Card: 'flipped' } });
    const p = await preview('Card.csv', csv([[9, 'Shop', 200], [8, 'Payment', -100], [2, 'Refund', -7]]));
    expect(p.accounts[0].sign).toBe('flipped');
    expect(p.transactions.map((t) => [t.cents, t.state])).toEqual([[-20000, 'duplicate'], [10000, 'duplicate'], [700, 'new']]);
    expect((await preview('Card.csv', file, { signs: { Card: 'auto' } })).accounts[0].sign).toBe('auto');
  });
  it('keeps a clear guess for the next, less clear file, and forgets it on undo', async () => {
    const id = await run('Card.csv', csv([[40, 'A', 20], [39, 'B', 20], [38, 'C', 20]]), { accounts: { Card: { create: { name: 'Card', kind: 'credit_card' } } } });
    expect((await preview('Card.csv', csv([[9, 'Shop', 200], [8, 'Payment', -100]]))).transactions.map((t) => t.cents)).toEqual([-20000, 10000]);
    undoImport(db, id);
    expect(db.prepare('SELECT count(*) n FROM import_signs').get()).toEqual({ n: 0 });
  });
  it('holds back transactions whose bank ID changed', async () => {
    const f = (x: string, more = '') => ofx('CHECKING', 500, txn(5, -40, `${x}1`, 'GROCER') + txn(4, -80, `${x}2`, 'POWER') + more);
    await run('a.ofx', f('A'));
    expect((await preview('b.ofx', f('B', txn(3, -1, 'B3', 'NEW')))).transactions.map((t) => [t.state, t.selected])).toEqual([['possible', false], ['possible', false], ['new', true]]);
    // A second identical purchase beside the first is still new.
    expect((await preview('c.ofx', f('A', txn(5, -40, 'A9', 'GROCER')))).transactions.map((t) => t.state)).toEqual(['duplicate', 'duplicate', 'new']);
  });
  it('keeps rows a later import also had when the first is undone', async () => {
    const rows: [number, string, number][] = [[20, 'A', -5], [19, 'B', -5], [18, 'C', -5]];
    const a = await run('Chk.csv', csv(rows)), b = await run('Chk.csv', csv([...rows.slice(1), [17, 'D', -5]]));
    const left = () => db.prepare('SELECT payee FROM transactions ORDER BY payee').all().map((r: any) => r.payee);
    undoImport(db, a);
    expect(left()).toEqual(['B', 'C', 'D']);
    expect((await preview('Chk.csv', csv(rows))).accounts[0]).toMatchObject({ remembered: true, target: { accountId: 1 } });
    undoImport(db, b);
    expect(left()).toEqual([]);
    expect(db.prepare('SELECT count(*) n FROM accounts').get()).toEqual({ n: 0 });
  });
});

it('does not pass a deleted account’s plan settings to the next new one', async () => {
  await call('POST', '/api/accounts', { name: 'A', kind: 'savings', cents: 100 });
  const { id } = await call('POST', '/api/accounts', { name: 'Old', kind: 'savings', cents: 100 }), { blank } = await call('GET', '/api/plan');
  await call('POST', '/api/plans', { name: 'P', plan: { ...blank, accounts: { 1: { growth: 0.05 }, [id]: { growth: 0.2, yearly: 1200 } } } });
  await call('DELETE', `/api/accounts/${id}`);
  await call('POST', '/api/accounts', { name: 'New', kind: 'cash', cents: 100 });
  expect((await call('GET', '/api/plan')).scenarios[0].plan).toEqual({ ...blank, accounts: { 1: { growth: 0.05 } } });
});

it('looks prices up a few at a time', async () => {
  await call('POST', '/api/accounts', { name: 'B', kind: 'brokerage' });
  await call('PUT', '/api/accounts/1/positions', { positions: Array.from({ length: 20 }, (_, i) => ({ symbol: `T${i}`, quantity: 1, price: 10 })) });
  let now = 0, most = 0;
  const r = await refreshPrices(db, async () => { most = Math.max(most, ++now); await new Promise((f) => setTimeout(f, 5)); now--; return { currency: 'USD', closes: [{ date: T, price: 11 }] }; });
  expect([r.updated, most, net()]).toEqual([20, 6, 220]);
});

describe('the review of 2027-01-01', () => {
  it('says what is wrong with a file of a few bytes', async () => {
    await expect(preview('a.csv', 'ab')).rejects.toThrow('No columns were found');
  });
  it('reads a file with more rows than a function takes arguments', async () => {
    const p = await preview('Long.csv', `Date,Description,Amount\n${Array.from({ length: 130_000 }, (_, i) => `${ago(i % 900)},Shop ${i},-1`).join('\n')}\n`);
    expect(p.totals.new).toBe(130_000);
  }, 30_000);
  it('does not take the name off an account', async () => {
    const { id } = await call('POST', '/api/accounts', { name: ' Bank ', kind: 'checking', cents: 100 });
    expect(await call('PATCH', `/api/accounts/${id}`, { name: '   ' })).toEqual({ error: 'Give the account a name.' });
    expect(await call('POST', '/api/accounts', { name: '  ', kind: 'checking' })).toEqual({ error: 'Give the account a name.' });
    expect((await call('GET', '/api/overview')).accounts.map((a: any) => a.name)).toEqual(['Bank']);
  });
  it('is never up to date as of a day that is still to come', async () => {
    const { id } = await call('POST', '/api/accounts', { name: 'Bank', kind: 'checking', cents: 100, date: ago(40) });
    db.prepare("INSERT INTO transactions (account_id, date, cents, payee, source) VALUES (?, ?, 5, 'Bill', 'csv:x')").run(id, ago(-3));
    expect((await call('GET', `/api/accounts/${id}`)).asOf).toBe(T);
  });
  it('names a coin in the cash plan so that saving it again keeps it a coin', async () => {
    await call('PUT', '/api/cash/settings', { start: { date: `${T.slice(0, 4)}-01-01`, cents: 0 } });
    const event = { date: `${T.slice(0, 4)}-12-01`, kind: 'vest', symbol: 'ETH-USD', shares: 2, keep: 0.5 }, { ids } = await call('POST', '/api/cash/events', event);
    const { symbol } = (await call('GET', '/api/cash')).stocks[0];
    await call('PUT', `/api/cash/events/${ids[0]}`, { ...event, symbol });
    await call('PUT', '/api/cash/price', { symbol, price: 3000 });
    expect((await call('GET', '/api/cash')).stocks).toEqual([{ key: 'C:ETH', symbol: 'ETH-USD', price: 3000, date: T }]);
  });
});

describe('figures kept between requests', () => {
  it('are worked out again after any change', async () => {
    const { id } = await call('POST', '/api/accounts', { name: 'Bank', kind: 'checking', cents: 100 }), seen = async () => (await call('GET', '/api/overview')).net;
    expect([await seen(), Valuer.of(db) === Valuer.of(db)]).toEqual([100, true]);
    await call('POST', `/api/accounts/${id}/balances`, { cents: 250 });
    expect(await seen()).toBe(250);
    db.prepare('DELETE FROM balances WHERE cents = 250').run();
    expect(await seen()).toBe(100);
    await call('DELETE', `/api/accounts/${id}`);
    expect(await seen()).toBe(0);
  });
  it('never come from a change that was undone', () => {
    const before = Valuer.of(db).accounts.length;
    expect(() => db.transaction(() => { db.prepare("INSERT INTO accounts (name, kind) VALUES ('A', 'cash')").run(); expect(Valuer.of(db).accounts.length).toBe(before + 1); throw new Error('no'); })()).toThrow('no');
    expect(Valuer.of(db).accounts.length).toBe(before);
  });
});

it('refuses a balance on a day that has holdings, where it would never count', async () => {
  const { id } = await call('POST', '/api/accounts', { name: 'Broker', kind: 'brokerage', cents: 100, date: ago(9) });
  await call('PUT', `/api/accounts/${id}/positions`, { positions: [{ symbol: 'AAA', quantity: 1, price: 10 }] });
  const post = await app.inject({ method: 'POST', url: `/api/accounts/${id}/balances`, payload: { cents: 5000 }, headers });
  expect(post.statusCode).toBe(400);
  expect(post.json().error).toContain('Edit the holdings');
  const [old] = (await call('GET', `/api/accounts/${id}`)).balances;
  expect((await app.inject({ method: 'PUT', url: `/api/balances/${old.id}`, payload: { cents: 5000, date: T }, headers })).statusCode).toBe(400);
  expect((await call('PUT', `/api/balances/${old.id}`, { cents: 5000, date: ago(8) })).ok).toBe(true);
});

it('previews the same import again without piling things up, and never shows one file for another', async () => {
  const file = ofx('CARD', 1200, txn(5, 500, '1', 'PAYMENT'));
  const id = upload('a.ofx', file), first = await buildPreview(db, id);
  expect(await buildPreview(db, id)).toEqual(first);
  db.prepare('DELETE FROM imports WHERE id = ?').run(id);
  const next = upload('b.ofx', ofx('CARD', 700, ''));
  expect(next).toBe(id);
  expect((await buildPreview(db, next)).balances.map((b) => b.cents)).toEqual([-70000]);
});

it('writes only the prices that changed', async () => {
  const { id } = await call('POST', '/api/accounts', { name: 'Broker', kind: 'brokerage' });
  await call('PUT', `/api/accounts/${id}/positions`, { date: ago(3), positions: [{ symbol: 'AAA', quantity: 1, price: 10 }] });
  let last = 12;
  const source = async (): Promise<Quote> => ({ currency: 'USD', splits: [{ date: ago(30), ratio: 1 }], closes: [{ date: ago(3), price: 10 }, { date: ago(1), price: last }] });
  const changes = () => (db.prepare('SELECT total_changes() n').get() as { n: number }).n;
  const ids = () => db.prepare("SELECT id FROM prices WHERE source = 'quote' ORDER BY date").pluck().all() as number[];
  await refreshPrices(db, source);
  const before = changes(), rows = ids();
  await refreshPrices(db, source);
  expect(changes()).toBe(before);
  last = 13;
  await refreshPrices(db, source);
  expect(ids()[0]).toBe(rows[0]);
  expect(changes()).toBe(before + 2);
  // A price saved for a quoted day later on doesn't outlast the next look, as before.
  db.prepare("INSERT INTO prices (key, date, price, source) VALUES ('S:AAA', ?, 14, 'manual')").run(ago(1));
  await refreshPrices(db, source);
  expect(new Valuer(db).price('S:AAA', T)!.price).toBe(13);
});

describe('a change of type to or from crypto', () => {
  const keys = () => db.prepare('SELECT DISTINCT key FROM positions ORDER BY key').pluck().all();
  it('takes holdings, typed prices, the price source and the cash plan along, and back', async () => {
    const { id } = await call('POST', '/api/accounts', { name: 'Coins', kind: 'brokerage' });
    const other = (await call('POST', '/api/accounts', { name: 'Broker', kind: 'brokerage' })).id;
    await call('PUT', `/api/accounts/${id}/positions`, { date: ago(5), positions: [{ symbol: 'BTC', quantity: 2, price: 100 }, { symbol: '', name: 'Cash', quantity: 7 }] });
    await call('PUT', `/api/accounts/${other}/positions`, { date: ago(5), positions: [{ symbol: 'BTC', quantity: 1 }] });
    db.prepare("INSERT INTO prices (key, date, price, source) VALUES ('S:BTC', ?, 40, 'quote')").run(ago(1));
    await call('PUT', '/api/cash/settings', { start: { date: ago(5), cents: 0 }, follow: { fund: { accountId: id, key: 'S:BTC' }, loan: null } });
    await call('PATCH', `/api/accounts/${id}`, { kind: 'crypto' });
    expect(keys()).toEqual(['C:BTC', 'CASH', 'S:BTC']);
    // 2 coins at the typed price and 7 in cash, and the other account still at the stock's.
    expect((await call('GET', `/api/accounts/${id}`)).cents).toBe(20700);
    expect((await call('GET', `/api/accounts/${other}`)).cents).toBe(4000);
    expect((await call('GET', '/api/cash')).follow.fund.key).toBe('C:BTC');
    await call('PATCH', `/api/accounts/${id}`, { kind: 'brokerage' });
    expect((await call('GET', '/api/cash')).follow.fund.key).toBe('S:BTC');
    expect(keys()).toEqual(['CASH', 'S:BTC']);
  });
});

it('keeps an imported account that payments or house prices were set up on, when the import is undone', async () => {
  const file = (name: string) => upload(`${name}.csv`, `Date,Balance\n${ago(40)},-500\n`);
  const kept = file('Car loan'), gone = file('Boat loan');
  await commitImport(db, kept, {});
  await commitImport(db, gone, {});
  const find = (name: string) => db.prepare('SELECT id FROM accounts WHERE name = ?').pluck().get(name) as number | undefined;
  expect(await call('PUT', `/api/accounts/${find('Car loan')}/loan`, { loan: { rate: 0.05, payment: 10000, day: 1 } })).toEqual({ ok: true });
  undoImport(db, kept);
  undoImport(db, gone);
  expect(find('Car loan')).toBeDefined();
  expect(find('Boat loan')).toBeUndefined();
});
