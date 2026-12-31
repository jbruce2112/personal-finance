import Database from 'better-sqlite3';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { buildApp } from '../src/app.js';
import { Backups } from '../src/backups.js';
import { openDb } from '../src/db.js';
import { today } from '../src/import/values.js';

let dir: string, folder: string, file: string;
beforeEach(() => { dir = mkdtempSync(join(tmpdir(), 'pf-test-')); folder = join(dir, 'backups'); file = join(dir, 'finance.db'); });
afterEach(() => rmSync(dir, { recursive: true, force: true }));

/** A database as version 2 of the app left it: the tables that version 3 adds are missing. */
const older = () => {
  const db = openDb(file);
  db.exec("INSERT INTO accounts (name, kind) VALUES ('Old savings', 'savings'); DROP TABLE house_areas; ALTER TABLE accounts DROP COLUMN area; ALTER TABLE accounts DROP COLUMN loan; DROP TABLE cash_events; DROP TABLE cash_checks; DROP TABLE cash_project_items; DROP TABLE cash_projects; DROP TABLE splits; DROP TABLE import_signs; DROP TABLE import_shared; DROP INDEX txn_import; PRAGMA user_version = 2;");
  db.close();
};
const version = (f: string) => { const d = new Database(f, { readonly: true }); try { return d.pragma('user_version', { simple: true }); } finally { d.close(); } };

describe('daily copies', () => {
  it('saves one complete copy a day and keeps the newest 14', async () => {
    const b = new Backups(folder), db = openDb(file);
    for (let i = 10; i < 30; i++) writeFileSync(join(folder, `finance-2020-01-${i}.db`), 'x');
    writeFileSync(join(folder, 'mine.db'), 'x');
    db.exec("INSERT INTO accounts (name, kind) VALUES ('Savings', 'savings')");
    await Promise.all([b.daily(db), b.daily(db)]);
    await b.daily(db);
    const l = b.list();
    expect(l).toHaveLength(14);
    expect(l[0]).toMatchObject({ name: `finance-${today()}.db`, date: today(), kind: 'daily' });
    expect(l.at(-1)!.date).toBe('2020-01-17');
    expect(readdirSync(folder)).toHaveLength(15); // the 14 and a file that isn't ours, with nothing left over
    const copy = new Database(join(folder, l[0].name), { readonly: true });
    expect(copy.prepare('SELECT name FROM accounts').all()).toEqual([{ name: 'Savings' }]);
    copy.close(); db.close();
  });
  it('says when a copy failed, and recovers', async () => {
    const b = new Backups(folder), db = openDb(file);
    rmSync(folder, { recursive: true });
    await expect(b.daily(db)).rejects.toThrow();
    expect(b.failed).toBe(true);
    mkdirSync(folder);
    await b.daily(db);
    expect(b.failed).toBe(false);
    db.close();
  });
});

describe('copy before an upgrade', () => {
  const open = (b: Backups) => openDb(file, (d, v) => b.beforeUpgrade(d, v));
  it('keeps the database as it was, and only when there is something to upgrade', () => {
    older();
    const b = new Backups(folder);
    open(b).close();
    const [c] = b.list();
    expect(c).toMatchObject({ kind: 'upgrade', name: `before-upgrade-${today()}-v2.db` });
    expect([version(join(folder, c.name)), version(file)]).toEqual([2, 8]);
    open(b).close();
    openDb(join(dir, 'new.db'), () => { throw new Error('a new database has nothing to save'); }).close();
    expect(b.list()).toHaveLength(1);
    const copy = openDb(join(folder, c.name));
    expect(copy.prepare('SELECT name FROM accounts').get()).toEqual({ name: 'Old savings' });
    copy.close();
  });
  it('leaves the database alone when the copy can’t be saved', () => {
    older();
    const b = new Backups(folder);
    rmSync(folder, { recursive: true });
    expect(() => open(b)).toThrow(/not upgraded/);
    expect(version(file)).toBe(2);
    expect(existsSync(folder)).toBe(false);
  });
});

it('lists and downloads copies only when signed in, and serves no other file', async () => {
  const b = new Backups(folder), db = openDb(file), app = buildApp({ db, backups: b });
  await b.daily(db);
  const name = b.list()[0].name;
  for (const url of ['/api/backups', `/api/backups/${name}`]) expect((await app.inject({ url })).statusCode).toBe(401);
  const headers = { authorization: `Bearer ${(await app.inject({ method: 'POST', url: '/api/setup', payload: { password: 'long enough' } })).json().token}` };
  expect((await app.inject({ url: '/api/backups', headers })).json()).toMatchObject({ failed: false, copies: [{ name }] });
  const r = await app.inject({ url: `/api/backups/${name}`, headers });
  expect(r.rawPayload.subarray(0, 15).toString()).toBe('SQLite format 3');
  for (const n of ['..%2ffinance.db', '%2e%2e%2ffinance.db', 'finance.db', 'finance-2020-01-01.db']) expect((await app.inject({ url: `/api/backups/${n}`, headers })).statusCode, n).toBe(404);
  await app.close(); db.close();
});
