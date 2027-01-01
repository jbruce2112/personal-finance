// Layouts follow the public export formats of common banks and brokers. All names and numbers are made up.
import { createHash } from 'node:crypto';
import { beforeEach, describe, expect, it } from 'vitest';
import writeXlsx from 'write-excel-file/node';
import { openDb, type Db } from '../src/db.js';
import { buildPreview, commitImport, fileHint, undoImport, type ImportOptions } from '../src/import/pipeline.js';
import { inferDateOrder, parseDate, parseNumber, today } from '../src/import/values.js';
import { Valuer } from '../src/valuation.js';

let db: Db;
beforeEach(() => { db = openDb(':memory:'); });
const upload = (name: string, content: string | Buffer) => {
  const raw = Buffer.from(content as any);
  return Number(db.prepare("INSERT INTO imports (filename, sha256, format, status, raw) VALUES (?, ?, '', 'pending', ?)").run(name, createHash('sha256').update(raw).digest('hex'), raw).lastInsertRowid);
};
const preview = (name: string, content: string | Buffer, o?: ImportOptions) => buildPreview(db, upload(name, content), o);
const run = async (name: string, content: string | Buffer, o: ImportOptions = {}) => commitImport(db, upload(name, content), o);
const value = (name: string, d = today()) => { const v = new Valuer(db); return v.value(v.accounts.find((a) => a.account.name === name)!, d); };
const acct = (name: string, kind: string) => Number(db.prepare('INSERT INTO accounts (name, kind) VALUES (?, ?)').run(name, kind).lastInsertRowid);

describe('values', () => {
  it.each([
    ['$1,234.56', 1234.56], ['(45.00)', -45], ['($45.00)', -45], ['$(45.00)', -45], ['-$45.00', -45], ['$-45.00', -45], ['45.00-', -45], ['\u221245.00', -45],
    ['45.00 CR', 45], ['45.00 DR', -45], ['1,357.', 1357], ['.5', 0.5], ['1.5E-7', 1.5e-7], ['USD 12.00', 12], ['12.00 USD', 12], ["1'234.50", 1234.5],
    ['--', null], ['n/a', null], ['', null], ['+7', 7],
  ])('number %s', (s, n) => expect(parseNumber(s)).toBe(n));
  it('rejects text and percentages', () => { expect(parseNumber('abc')).toBeNaN(); expect(parseNumber('12%')).toBeNaN(); expect(parseNumber('12/30')).toBeNaN(); });
  it('reads decimal commas', () => expect(parseNumber('-1.234,56 €', true)).toBe(-1234.56));
  it.each([
    ['2026-03-04', '2026-03-04'], ['03/04/2026', '2026-03-04'], ['3/4/26', '2026-03-04'], ['20260304', '2026-03-04'], ['20260304120000', '2026-03-04'], ['Mar 4, 2026', '2026-03-04'], ['4 March 2026', '2026-03-04'],
    ['04-Mar-2026', '2026-03-04'], ['Wed, Mar 4, 2026', '2026-03-04'], ['2026-03-04T23:59:00Z', '2026-03-04'], ["3/4'26", '2026-03-04'], ['03/04/2026 as of 03/02/2026', '2026-03-04'],
    ['02/30/2026', null], ['hello', null], ['123456', null],
  ])('date %s', (s, d) => expect(parseDate(s)).toBe(d));
  it('settles date order from the whole column', () => {
    expect(inferDateOrder(['01/02/2025', '13/02/2025']).order).toBe('dmy');
    expect(inferDateOrder(['01/02/2025', '02/13/2025'])).toMatchObject({ order: 'mdy', ambiguous: false });
    expect(inferDateOrder(['01/02/2025', '03/04/2025']).ambiguous).toBe(true);
    expect(inferDateOrder(['01/12/2026', '05/06/2026'], '2026-07-01').order).toBe('mdy');
    expect(inferDateOrder(['05/12/2026', '05/06/2026'], '2026-07-01').order).toBe('mdy');
    expect(inferDateOrder(['12/01/2026', '05/06/2026'], '2026-07-01').order).toBe('dmy');
  });
  it('strips changing parts of a file name', () => {
    expect(fileHint('Chase1234_Activity20260304_20260401 (2).CSV')).toBe('Chase1234 Activity');
  });
});

const CHASE = `Details,Posting Date,Description,Amount,Type,Balance,Check or Slip #
DEBIT,03/05/2026,"COFFEE, CO 123",-5.00,DEBIT_CARD,985.00,,
DEBIT,03/05/2026,"COFFEE, CO 123",-5.00,DEBIT_CARD,990.00,,
CREDIT,03/04/2026,PAYROLL,500.00,ACH_CREDIT,995.00,,
CHECK,03/01/2026,CHECK 101,-105.00,CHECK_PAID,495.00,101,
`;

describe('bank CSV', () => {
  it('reads signed amounts, keeps true repeats and uses the running balance', async () => {
    const p = await preview('Chase1234_Activity.CSV', CHASE);
    expect(p.transactions.map((t) => t.cents)).toEqual([-500, -500, 50000, -10500]);
    expect(p.balances).toMatchObject([{ date: '2026-03-05', cents: 98500, derived: true }]);
    expect(p.totals).toMatchObject({ new: 4, errors: 0 });
  });
  it('imports only what is new from an overlapping file', async () => {
    await run('Chase1234_Activity.CSV', CHASE);
    const more = CHASE.replace('DEBIT,03/05/2026', 'DEBIT,03/06/2026,LUNCH,-10.00,DEBIT_CARD,975.00,,\nDEBIT,03/05/2026');
    const p = await preview('Chase1234_Activity (1).CSV', more);
    expect(p.accounts[0].remembered).toBe(true);
    expect(p.totals).toMatchObject({ new: 1, duplicate: 4 });
    await commitImport(db, p.id, {});
    expect(value('Chase1234 Activity')).toBe(97500);
    expect(value('Chase1234 Activity', '2026-03-04')).toBe(99500);
    expect(value('Chase1234 Activity', '2026-03-03')).toBe(49500);
    await expect(run('again.CSV', more, { accounts: { again: { accountId: 1 } } })).rejects.toThrow('nothing new');
  });
  it('imports a third identical purchase when the bank adds one', async () => {
    await run('a.csv', 'Date,Description,Amount\n2026-01-01,Bus,-2\n2026-01-01,Bus,-2\n');
    const p = await preview('a.csv', 'Date,Description,Amount\n2026-01-01,Bus,-2\n2026-01-01,Bus,-2\n2026-01-01,Bus,-2\n');
    expect(p.totals).toMatchObject({ new: 1, duplicate: 2 });
  });
  it('reads headerless files', async () => {
    const p = await preview('Checking1.csv', '"03/05/2026","-12.50","*","","GROCER"\n"03/14/2026","100.00","*","","DEPOSIT"\n');
    expect(p.transactions).toMatchObject([{ date: '2026-03-05', cents: -1250, payee: 'GROCER' }, { cents: 10000 }]);
  });
  it('reads debit and credit columns, preamble, footer and pending rows', async () => {
    const p = await preview('x.csv', `Account: Everyday\nPeriod: Q1\n\nStatus,Date,Description,Debit,Credit\nPending,03/15/2026,Hold,1.00,\nCleared,03/13/2026,Shop,20.00,\nCleared,03/14/2026,Refund,,7.50\n\nTotal,,,20.00,7.50\nGenerated by bank\n`);
    expect(p.transactions.map((t) => t.cents)).toEqual([-2000, 750]);
    expect(p.sections[0].warnings.join()).toContain('1 pending');
    expect(p.totals).toMatchObject({ errors: 0, skipped: 2 });
  });
  it('reports rows it cannot read instead of dropping them', async () => {
    const p = await preview('x.csv', 'Date,Description,Amount\n2026-01-01,A,-2\n2026-01-xx,B,-3\n2026-01-03,C,12abc\n');
    expect(p.sections[0].issues.map((i) => [i.row, i.level, i.reason])).toEqual([[3, 'error', 'Unreadable date'], [4, 'error', 'Unreadable amount']]);
  });
  it('reads European files: semicolons, day-first, decimal comma, Windows-1252', async () => {
    const p = await preview('konto.csv', Buffer.from('Date;Description;Amount\r\n13.02.2026;Caf\xe9;-1.234,50\r\n01.03.2026;Lohn;2.000,00\r\n', 'latin1'));
    expect(p.transactions).toMatchObject([{ date: '2026-02-13', payee: 'Café', cents: -123450 }, { date: '2026-03-01', cents: 200000 }]);
  });
  it('reads UTF-16 tab files', async () => {
    const p = await preview('x.txt', Buffer.from('\ufeffDate\tDescription\tAmount\n2026-02-13\tShop\t-5.00\n', 'utf16le'));
    expect(p.transactions[0].cents).toBe(-500);
  });
  it('splits a multi-account export and uses the debit/credit flag (Mint)', async () => {
    const p = await preview('transactions.csv', `"Date","Description","Original Description","Amount","Transaction Type","Category","Account Name","Labels","Notes"\n"3/14/2023","Shop","SHOP 1","20.00","debit","Shopping","Visa","",""\n"3/15/2023","Pay","PAY","100.00","credit","Income","My Checking","",""\n`);
    expect(p.transactions.map((t) => [t.hint, t.cents, t.category])).toEqual([['Visa', -2000, 'Shopping'], ['My Checking', 10000, 'Income']]);
    expect(p.accounts.map((a) => a.target)).toEqual([{ create: { name: 'Visa', kind: 'credit_card' } }, { create: { name: 'My Checking', kind: 'checking' } }]);
  });
});

describe('credit cards', () => {
  const AMEX = 'Date,Description,Amount\n03/13/2026,SHOP,20.00\n03/14/2026,GAS,30.00\n03/15/2026,FOOD,5.00\n03/16/2026,PAYMENT,-55.00\n';
  it('flips files that list purchases as positive, and can be overridden', async () => {
    const id = acct('Amex', 'credit_card');
    const o: ImportOptions = { accounts: { activity: { accountId: id } } };
    const p = await preview('activity.csv', AMEX, o);
    expect(p.transactions.map((t) => t.cents)).toEqual([-2000, -3000, -500, 5500]);
    expect(p.accounts[0].signReason).toBeTruthy();
    expect((await preview('activity.csv', AMEX, { ...o, signs: { activity: 'normal' } })).transactions[0].cents).toBe(2000);
  });
  it('reads a positive running balance as money owed', async () => {
    const id = acct('Card', 'credit_card');
    await run('activity.csv', 'Date,Description,Amount,Balance\n03/13/2026,A,20.00,120.00\n03/14/2026,B,30.00,150.00\n03/15/2026,PAY,-50.00,100.00\n', { accounts: { activity: { accountId: id } } });
    expect(value('Card')).toBe(-10000);
    expect(value('Card', '2026-03-14')).toBe(-15000);
  });
});

const OFX = `OFXHEADER:100
DATA:OFXSGML
CHARSET:1252

<OFX><SIGNONMSGSRSV1><SONRS><FI><ORG>B1<FID>10</FI></SONRS></SIGNONMSGSRSV1>
<BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD
<BANKACCTFROM><BANKID>1<ACCTID>000111222<ACCTTYPE>SAVINGS</BANKACCTFROM>
<BANKTRANLIST><DTSTART>20260301<DTEND>20260331
<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20260305120000[-5:EST]<TRNAMT>-5.00<FITID>A1<NAME>COFFEE &amp; CO<MEMO>
<CHECKNUM>7
</STMTTRN>
<STMTTRN><TRNTYPE>CREDIT<DTPOSTED>20260306<TRNAMT>+100.00<FITID>A2<NAME>PAY</STMTTRN>
</BANKTRANLIST><LEDGERBAL><BALAMT>595.00<DTASOF>20260331</LEDGERBAL></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>`;

describe('OFX, QFX and QIF', () => {
  it('reads SGML with unclosed and empty tags', async () => {
    const p = await preview('stmt.qfx', OFX);
    expect(p.transactions).toMatchObject([{ date: '2026-03-05', cents: -500, payee: 'COFFEE & CO', fitid: 'A1' }, { cents: 10000 }]);
    expect(p.balances).toMatchObject([{ date: '2026-03-31', cents: 59500 }]);
    expect(p.accounts[0].target).toEqual({ create: { name: 'B1 …1222', kind: 'savings' } });
  });
  it('flags the same purchase arriving from CSV after OFX', async () => {
    await run('stmt.ofx', OFX);
    const p = await preview('x.csv', 'Date,Description,Amount\n03/04/2026,Coffee Co 123,-5.00\n03/20/2026,Rent,-50\n', { accounts: { x: { accountId: 1 } } });
    expect(p.transactions.map((t) => [t.state, t.selected])).toEqual([['possible', false], ['new', true]]);
    const kept = await buildPreview(db, p.id, { accounts: { x: { accountId: 1 } }, include: [p.transactions[0].key] });
    expect(kept.transactions[0].selected).toBe(true);
  });
  it('reads XML investment statements', async () => {
    const p = await preview('inv.ofx', `<?xml version="1.0"?><?OFX OFXHEADER="200"?><OFX><INVSTMTMSGSRSV1><INVSTMTTRNRS><INVSTMTRS><DTASOF>20260331</DTASOF><INVACCTFROM><BROKERID>x.com</BROKERID><ACCTID>Z99</ACCTID></INVACCTFROM>
<INVTRANLIST><BUYSTOCK><INVBUY><INVTRAN><FITID>T1</FITID><DTTRADE>20260310</DTTRADE></INVTRAN><SECID><UNIQUEID>111</UNIQUEID></SECID><UNITS>2</UNITS><UNITPRICE>10</UNITPRICE><TOTAL>-20.00</TOTAL></INVBUY></BUYSTOCK></INVTRANLIST>
<INVPOSLIST><POSSTOCK><INVPOS><SECID><UNIQUEID>111</UNIQUEID></SECID><UNITS>12</UNITS><UNITPRICE>11</UNITPRICE><MKTVAL>132.00</MKTVAL><DTPRICEASOF>20260331</DTPRICEASOF></INVPOS></POSSTOCK></INVPOSLIST>
<INVBAL><AVAILCASH>50.00</AVAILCASH></INVBAL></INVSTMTRS></INVSTMTTRNRS></INVSTMTMSGSRSV1>
<SECLISTMSGSRSV1><SECLIST><STOCKINFO><SECINFO><SECID><UNIQUEID>111</UNIQUEID></SECID><SECNAME>Acme</SECNAME><TICKER>ACME</TICKER></SECINFO></STOCKINFO></SECLIST></SECLISTMSGSRSV1></OFX>`);
    expect(p.positions).toMatchObject([{ secKey: 'S:ACME', quantity: 12, valueCents: 13200, date: '2026-03-31' }, { secKey: 'CASH', quantity: 50 }]);
    expect(p.transactions).toMatchObject([{ cents: -2000, payee: 'BUYSTOCK ACME' }]);
  });
  it('reads QIF', async () => {
    const p = await preview('x.qif', "!Account\nNMy Bank\nTBank\n^\n!Type:Bank\nD3/14'26\nT-1,005.00\nPShop\nLFood\n^\nD3/15'26\nT20\nPPay\n^\n");
    expect(p.transactions).toMatchObject([{ hint: 'My Bank', date: '2026-03-14', cents: -100500, category: 'Food' }, { cents: 2000 }]);
  });
});

describe('holdings', () => {
  const FID = `Account Number,Account Name,Symbol,Description,Quantity,Last Price,Last Price Change,Current Value,Percent Of Account,Cost Basis Total,Type
X1234,Individual,SPAXX**,HELD IN MONEY MARKET,,,,$250.00,1%,,Cash,
X1234,Individual,ACME,ACME INC,10,$20.00,+$1.00,$200.00,2%,$150.00,Margin,
X5678,ROTH IRA,BRK.B,BERKSHIRE,2,$400.00,+$1.00,$800.00,2%,$700.00,Cash,

"Brokerage services are provided by a broker."

"Date downloaded Mar-13-2026 9:39 a.m ET"
`;
  it('reads a multi-account positions file with cash and footers', async () => {
    const p = await preview('Portfolio_Positions.csv', FID);
    expect(p.sections[0].positionsDate).toBe('2026-03-13');
    expect(p.positions.map((x) => [x.hint, x.secKey, x.quantity, x.valueCents])).toEqual([['Individual …1234', 'S:SPAXX', 250, 25000], ['Individual …1234', 'S:ACME', 10, 20000], ['ROTH IRA …5678', 'S:BRK.B', 2, 80000]]);
    expect(p.accounts.map((a) => (a.target as any).create.kind)).toEqual(['brokerage', 'retirement']);
    await commitImport(db, p.id, {});
    expect(value('Individual …1234')).toBe(45000);
  });
  it('warns when a holding disappears', async () => {
    await run('p.csv', FID);
    const p = await preview('p.csv', FID.split('\n').filter((l) => !l.includes('ACME')).join('\n'));
    expect(p.warnings.join()).toContain('ACME is held today');
  });
  it('reads holdings stacked above transactions (Vanguard)', async () => {
    const p = await preview('OfxDownload.csv', `Account Number,Investment Name,Symbol,Shares,Share Price,Total Value,\n111,Total Mkt,VTSAX,10.5,100.00,1050.00,\n\n\nAccount Number,Trade Date,Settlement Date,Transaction Type,Transaction Description,Investment Name,Symbol,Shares,Share Price,Principal Amount,Net Amount,\n111,03/13/2026,03/14/2026,Buy,Buy,Total Mkt,VTSAX,1,100.00,-100.00,-100.00,\n`);
    expect(p.sections.map((s) => s.kind)).toEqual(['positions', 'transactions']);
    expect(p.positions[0]).toMatchObject({ secKey: 'S:VTSAX', quantity: 10.5 });
    expect(p.transactions[0]).toMatchObject({ cents: -10000, date: '2026-03-13' });
  });
  it('trusts the stated value for bonds and options', async () => {
    await run('b.csv', 'Symbol,Description,Quantity,Price,Market Value\n912828,US Treasury,1000,99.5,995.00\n');
    expect(db.prepare('SELECT factor FROM positions').get()).toEqual({ factor: 0.01 });
    expect(value('b')).toBe(99500);
  });
  it('reads a workbook with a tab per account, and keeps the coin and the fund called BTC apart', async () => {
    const tab = (sheet: string, rows: any[][]) => ({ sheet, data: [[sheet], ['Positions', rows.length, 'Market value', 1], ['Ticker', 'Name', 'Quantity', 'Manual price', 'Price', 'Market value', 'Notes'], ...rows, [], [], ['Total', null, null, null, null, 1]].map((r: any[]) => r.map((v) => (v === null ? null : { value: v }))) });
    const buf = await (writeXlsx as any)([
      { sheet: 'Summary', data: [[{ value: 'Tracker' }], [{ value: 'Account' }, { value: 'Positions' }, { value: 'Allocation' }], [{ value: '401k' }, { value: 1 }, { value: 0.5 }]] },
      tab('401k', [['BTC', null, 100, null, 20, 2000], ['US Fund', null, 10, null, 101.23456789, 1012.3456789]]),
      tab('Crypto', [['BTC-USD', null, 2, null, 50000, 100000]]),
    ]).toBuffer();
    const p = await preview('tracker.xlsx', buf);
    expect(p.sections.map((s) => [s.name, s.skipped])).toEqual([['Summary', true], ['401k', false], ['Crypto', false]]);
    expect(p.positions.map((x) => [x.hint, x.secKey])).toEqual([['401k', 'S:BTC'], ['401k', 'N:US FUND'], ['Crypto', 'C:BTC']]);
    await commitImport(db, p.id, {});
    expect(value('401k')).toBe(200000 + 101235);
    expect(value('Crypto')).toBe(10000000);
  });
});

describe('balance history', () => {
  it('reads years across the top, skipping totals and the future', async () => {
    acct('Roth IRA', 'retirement');
    const p = await preview('h.csv', 'End of...,2019,2020,2099\nRoth IRA,"$12,000.00","$18,000.00",$1\nMortgage,"$300,000.00","$290,000.00",$1\nTotal Savings,1,2,3\nYoY %,,51%,2%\n');
    expect(p.balances.map((b) => [b.hint, b.date, b.cents])).toEqual([['Roth IRA', '2019-12-31', 1200000], ['Roth IRA', '2020-12-31', 1800000], ['Mortgage', '2019-12-31', -30000000], ['Mortgage', '2020-12-31', -29000000]]);
  });
  it('reads one column per account, and one row per balance', async () => {
    const wide = await preview('w.csv', 'Date,Checking,Mortgage\n2025-01-31,100,200\n2025-02-28,150,190\n');
    expect(wide.balances.map((b) => b.cents)).toEqual([10000, 15000, -20000, -19000]);
    const long = await preview('l.csv', 'Date,Account,Balance\n2025-01-31,Home,100\n2025-01-31,Car loan,50\n');
    expect(long.balances.map((b) => [b.hint, b.cents])).toEqual([['Home', 10000], ['Car loan', -5000]]);
  });
});

describe('picking the right account', () => {
  const notes = (p: Awaited<ReturnType<typeof preview>>, hint: string) => p.accounts.find((a) => a.hint === hint)!.warnings;
  const HISTORY = 'End of,2023,2024,2025\nHome,200000,210000,220000\nMortgage,150000,140000,130000\n';

  it('warns when a debt goes into something you own, and when two lines share an account', async () => {
    const home = acct('Home', 'property'), loan = acct('Loan', 'mortgage');
    const wrong = await preview('h.csv', HISTORY, { accounts: { Mortgage: { accountId: home } } });
    expect(notes(wrong, 'Mortgage')).toEqual(['This looks like a debt, but Home isn’t one. Its balance would count as money you have.', '“Home” goes into Home too. An account has one balance a day, so only one of them would be kept.']);
    expect(notes(wrong, 'Home')).toHaveLength(1);
    const turned = await preview('h.csv', HISTORY, { accounts: { Home: { accountId: loan }, Mortgage: { skip: true } } });
    expect(notes(turned, 'Home')).toEqual(['This doesn’t look like a debt, but Loan is one. Its balance would count as money you owe.']);
    const right = await preview('h.csv', HISTORY, { accounts: { Mortgage: { accountId: loan } } });
    expect(right.accounts.flatMap((a) => a.warnings)).toEqual([]);
  });
  it('keeps warning when it remembers a wrong choice', async () => {
    const home = acct('Home', 'property');
    await run('h.csv', HISTORY, { accounts: { Mortgage: { accountId: home }, Home: { skip: true } } });
    const p = await preview('h2.csv', HISTORY.replace('130000', '129000'));
    expect(p.accounts.find((a) => a.hint === 'Mortgage')!.remembered).toBe(true);
    expect(notes(p, 'Mortgage')).toHaveLength(2);
  });
  it.each([
    ['Credit Union Checking.csv', 'checking'], ['Discover Savings.csv', 'savings'], ['Discover.csv', 'credit_card'],
  ])('reads the type from the name: %s', async (f, kind) => {
    const p = await preview(f, 'Date,Description,Amount\n2026-01-01,A,1\n');
    expect(p.accounts[0]).toMatchObject({ target: { create: { kind } }, warnings: [] });
  });

  const POSITIONS = 'Symbol,Quantity,Price\nVTI,10,200\n';
  it('asks about an account with a similar name, and stops once answered', async () => {
    const id = acct('Brokerage', 'brokerage');
    acct('Brokerage loan', 'loan');
    const p = await preview('Brokerage positions.csv', POSITIONS);
    expect(p.accounts[0]).toMatchObject({ similar: [{ id, name: 'Brokerage' }], target: { create: { name: 'Brokerage positions' } } });
    for (const t of [{ accountId: id }, { create: { name: 'Other', kind: 'brokerage' as const } }]) expect((await buildPreview(db, p.id, { accounts: { 'Brokerage positions': t } })).accounts[0].similar).toEqual([]);
    await commitImport(db, p.id, { accounts: { 'Brokerage positions': { accountId: id } } });
    expect((await preview('Brokerage positions.csv', POSITIONS)).accounts[0]).toMatchObject({ remembered: true, similar: [] });
  });
  it.each([
    ['Chase1234_Activity.csv', 'Chase Checking', true], ['Chase1234_Activity.csv', 'Chase 1234', true], ['Chase1234_Activity.csv', 'Chase 5678', false], ['transactions.csv', 'Checking', false], ['Acme Savings.csv', 'Other Savings', false],
  ])('%s against %s', async (f, name, asks) => {
    acct(name, 'checking');
    expect((await preview(f, 'Date,Description,Amount\n2026-01-01,A,1\n')).accounts[0].similar).toHaveLength(+asks);
  });
  it('doesn’t offer an account that another line already uses', async () => {
    acct('Roth IRA', 'retirement');
    const p = await preview('h.csv', 'End of,2023,2024,2025\nRoth IRA,1000,1100,1200\nSpouse Roth IRA,2000,2100,2200\n');
    expect(p.accounts.map((a) => a.similar)).toEqual([[], []]);
  });
});

describe('safety', () => {
  it('keeps a corrected balance when its import is undone', async () => {
    const id = upload('b.csv', 'Date,Account,Balance\n2026-01-31,Checking,100\n2026-02-28,Checking,200\n');
    await commitImport(db, id, {});
    db.prepare('UPDATE balances SET cents = 1, import_id = NULL WHERE date = ?').run('2026-01-31');
    undoImport(db, id);
    expect(value('Checking')).toBe(1);
  });
  it('undo restores exactly what was there', async () => {
    await run('Chase1234_Activity.CSV', CHASE);
    const before = value('Chase1234 Activity');
    const id = upload('Chase1234_Activity.CSV', 'Date,Description,Amount\n03/20/2026,Oops,-400\n');
    await commitImport(db, id, {});
    expect(value('Chase1234 Activity')).toBe(before! - 40000);
    undoImport(db, id);
    expect(value('Chase1234 Activity')).toBe(before);
    undoImport(db, 1);
    expect(db.prepare('SELECT count(*) n FROM accounts').get()).toEqual({ n: 0 });
    expect(() => undoImport(db, 1)).toThrow();
  });
  it('commits once even when asked twice', async () => {
    const id = upload('x.csv', CHASE);
    const r = await Promise.allSettled([commitImport(db, id, {}), commitImport(db, id, {})]);
    expect(r.map((x) => x.status).sort()).toEqual(['fulfilled', 'rejected']);
    expect(db.prepare('SELECT count(*) n FROM transactions').get()).toEqual({ n: 4 });
  });
  it('says when the same file was imported before', async () => {
    await run('x.csv', CHASE);
    expect((await preview('renamed.csv', CHASE)).previously).toBeTruthy();
  });
  it('remembers a corrected column layout', async () => {
    const f = 'When,Foo,Bar\n2026-01-01,Shop,-5\n2026-01-02,Gas,-6\n';
    expect((await preview('odd.csv', f)).transactions).toHaveLength(0);
    await run('odd.csv', f, { sections: { 0: { kind: 'transactions', mapping: { date: 0, description: 1, amount: 2 } } } });
    const p = await preview('odd.csv', f + '2026-01-03,New,-7\n');
    expect(p.sections[0].remembered).toBe(true);
    expect(p.totals).toMatchObject({ new: 1, duplicate: 2 });
  });
  it.each([
    ['empty', ''], ['PDF', '%PDF-1.7 xxxx'], ['web page', '<!DOCTYPE html><html></html>'], ['No columns', 'just some words\nmore words'], ['zip', 'PK\u0003\u0004garbage'],
  ])('explains unusable files: %s', async (m, c) => { await expect(preview('f.csv', c)).rejects.toThrow(new RegExp(m, 'i')); });
});

describe('planning spreadsheets', () => {
  const year = +today().slice(0, 4), cell = (v: any) => (v === null ? null : { value: v, type: typeof v === 'number' ? Number : String });
  const tab = (y: number) => [
    ['Date', 'Event', 'Amount', 'Total'], [`${y}-01-02`, 'Start', 100, 100], [`${y}-02-01`, 'Paint', -40, 60],
    [null], [null], ['Milestones:'], [50, 'First', 50], [120, 'Second', 70],
  ];
  const book = (tabs: Record<string, any[][]>) => writeXlsx(Object.entries(tabs).map(([sheet, d]) => ({ sheet, data: d.map((r) => r.map(cell)) })) as any).toBuffer();

  it('leaves plan tabs out and says so, unless they are ticked', async () => {
    const buf = await book({ [`${year + 2} Plan`]: tab(year + 2), [`${year - 1} plan`]: tab(year - 1), Checking: tab(year - 1) });
    const p = await preview('plans.xlsx', buf);
    expect(p.sections.map((s) => s.skipped)).toEqual([true, true, false]);
    expect(p.accounts.map((a) => a.hint)).toEqual(['Checking']);
    expect(p.totals).toMatchObject({ new: 2, errors: 0, skipped: 3 });
    expect(p.warnings.join()).toContain('2 tabs look like plans');
    expect(p.warnings.join()).toContain('use the Cash plan page');
    const ticked = await buildPreview(db, p.id, { sections: { 0: { skip: false }, 1: { skip: false } } });
    expect(ticked.totals).toMatchObject({ new: 4, errors: 0 });
    expect(ticked.sections[0].warnings).toContain('2 rows dated in the future left out.');
  });
  it('still reports a bad date inside the table', async () => {
    const p = await preview('a.csv', 'Date,Description,Amount\n2026-01-01,A,1\n\n5/24/3026,B,2\n2026-01-03,C,3\n\n50,First,50\n');
    expect(p.sections[0].issues.map((i) => [i.row, i.level])).toEqual([[4, 'error'], [7, 'skipped']]);
  });
  it('points plan files to the right page', async () => {
    await expect(preview('plans.json', '{"plans": []}')).rejects.toThrow('use the Cash plan page');
  });
});
