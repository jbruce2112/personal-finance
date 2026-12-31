import Database from 'better-sqlite3';

export type Db = Database.Database;

/**
 * Drops plan settings of accounts that no longer exist. SQLite can give a deleted account's id to the next
 * new one, which would then take over its growth and contributions.
 */
function prunePlansSql() {
  return `UPDATE scenarios SET plan = json_set(plan, '$.accounts', json((
    SELECT json_group_object(j.key, json(j.value)) FROM json_each(scenarios.plan, '$.accounts') j WHERE CAST(j.key AS INTEGER) IN (SELECT id FROM accounts))))
  WHERE EXISTS (SELECT 1 FROM json_each(scenarios.plan, '$.accounts') j WHERE CAST(j.key AS INTEGER) NOT IN (SELECT id FROM accounts));`;
}
export const prunePlans = (db: Db) => { db.exec(prunePlansSql()); };

/** Append only. Each entry runs once, in order, tracked by PRAGMA user_version. */
const MIGRATIONS = [`
CREATE TABLE accounts (
  id INTEGER PRIMARY KEY, name TEXT NOT NULL, institution TEXT NOT NULL DEFAULT '', kind TEXT NOT NULL,
  closed INTEGER NOT NULL DEFAULT 0, import_id INTEGER, created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE TABLE imports (
  id INTEGER PRIMARY KEY, filename TEXT NOT NULL, sha256 TEXT NOT NULL, format TEXT NOT NULL,
  status TEXT NOT NULL, raw BLOB, summary TEXT NOT NULL DEFAULT '{}',
  created_at TEXT NOT NULL DEFAULT (datetime('now')), committed_at TEXT
);
-- Money is stored in cents and signed: debts are negative, so a plain sum is always net worth.
CREATE TABLE balances (
  id INTEGER PRIMARY KEY, account_id INTEGER NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  date TEXT NOT NULL, cents INTEGER NOT NULL, import_id INTEGER
);
CREATE INDEX balances_acct ON balances(account_id, date);
CREATE TABLE position_sets (
  id INTEGER PRIMARY KEY, account_id INTEGER NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  date TEXT NOT NULL, import_id INTEGER
);
CREATE INDEX sets_acct ON position_sets(account_id, date);
CREATE TABLE positions (
  id INTEGER PRIMARY KEY, set_id INTEGER NOT NULL REFERENCES position_sets(id) ON DELETE CASCADE,
  key TEXT NOT NULL, symbol TEXT NOT NULL, name TEXT NOT NULL, quantity REAL NOT NULL,
  price REAL, factor REAL NOT NULL DEFAULT 1, cost_cents INTEGER
);
CREATE INDEX positions_set ON positions(set_id);
CREATE TABLE prices (
  id INTEGER PRIMARY KEY, key TEXT NOT NULL, date TEXT NOT NULL, price REAL NOT NULL,
  source TEXT NOT NULL, import_id INTEGER
);
CREATE INDEX prices_key ON prices(key, date);
CREATE TABLE securities (
  key TEXT PRIMARY KEY, quote_symbol TEXT, proxy_symbol TEXT, proxy_nav REAL, proxy_date TEXT
);
CREATE TABLE transactions (
  id INTEGER PRIMARY KEY, account_id INTEGER NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  date TEXT NOT NULL, cents INTEGER NOT NULL, payee TEXT NOT NULL, memo TEXT NOT NULL DEFAULT '',
  category TEXT NOT NULL DEFAULT '', fitid TEXT, source TEXT NOT NULL, import_id INTEGER
);
CREATE INDEX txn_acct ON transactions(account_id, date);
CREATE TABLE account_links (hint TEXT PRIMARY KEY, account_id INTEGER NOT NULL REFERENCES accounts(id) ON DELETE CASCADE, import_id INTEGER);
CREATE TABLE layouts (signature TEXT PRIMARY KEY, options TEXT NOT NULL);
CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE sessions (token_hash TEXT PRIMARY KEY, expires INTEGER NOT NULL);
`, `
CREATE TABLE scenarios (id INTEGER PRIMARY KEY, name TEXT NOT NULL, plan TEXT NOT NULL, created_at TEXT NOT NULL DEFAULT (datetime('now')));
CREATE TABLE goals (
  id INTEGER PRIMARY KEY, name TEXT NOT NULL, cents INTEGER NOT NULL, basis TEXT NOT NULL,
  year INTEGER, inflate INTEGER NOT NULL DEFAULT 0, calc TEXT
);
-- The first version kept a single goal in settings.
INSERT INTO goals (name, cents, basis)
  SELECT 'My goal', json_extract(value, '$.cents'), json_extract(value, '$.basis') FROM settings WHERE key = 'goal' AND json_type(value) = 'object';
DELETE FROM settings WHERE key = 'goal';
`, `
-- Prices are kept as they were on the day, so a split says how holdings listed before it have multiplied since.
CREATE TABLE splits (key TEXT NOT NULL, date TEXT NOT NULL, ratio REAL NOT NULL, PRIMARY KEY (key, date));
-- Which way one account's amounts were read in one file layout. chosen = 1 when a person picked it.
CREATE TABLE import_signs (
  account_id INTEGER NOT NULL REFERENCES accounts(id) ON DELETE CASCADE, source TEXT NOT NULL,
  mode TEXT NOT NULL, chosen INTEGER NOT NULL, import_id INTEGER, PRIMARY KEY (account_id, source)
);
-- Rows a later file also contained, so undoing the first import can hand them over instead of deleting them.
CREATE TABLE import_shared (
  import_id INTEGER NOT NULL REFERENCES imports(id) ON DELETE CASCADE,
  txn_id INTEGER REFERENCES transactions(id) ON DELETE CASCADE, balance_id INTEGER REFERENCES balances(id) ON DELETE CASCADE
);
CREATE INDEX shared_txn ON import_shared(txn_id);
CREATE INDEX shared_balance ON import_shared(balance_id);
CREATE INDEX shared_import ON import_shared(import_id);
CREATE INDEX txn_import ON transactions(import_id);
${prunePlansSql()}`, `
-- What each kind of event means is in cash.ts. The starting balance, loan and yearly names are in settings.
CREATE TABLE cash_projects (id INTEGER PRIMARY KEY, name TEXT NOT NULL, cents INTEGER NOT NULL, done INTEGER NOT NULL DEFAULT 0);
CREATE TABLE cash_events (
  id INTEGER PRIMARY KEY, date TEXT NOT NULL, kind TEXT NOT NULL, name TEXT NOT NULL, cents INTEGER,
  key TEXT, shares REAL, keep REAL, project_id INTEGER REFERENCES cash_projects(id) ON DELETE CASCADE
);
CREATE INDEX cash_events_date ON cash_events(date);
CREATE INDEX cash_events_project ON cash_events(project_id);
CREATE TABLE cash_checks (id INTEGER PRIMARY KEY, date TEXT NOT NULL, of TEXT NOT NULL, cents INTEGER NOT NULL, UNIQUE (date, of));
`, `
-- What a project's cost is made of. While it has lines, cash_projects.cents is their sum.
CREATE TABLE cash_project_items (
  id INTEGER PRIMARY KEY, project_id INTEGER NOT NULL REFERENCES cash_projects(id) ON DELETE CASCADE,
  name TEXT NOT NULL, cents INTEGER NOT NULL, done INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX cash_project_items_project ON cash_project_items(project_id);
`, `
-- The day a vest's share count was right. A split after it multiplies the shares.
ALTER TABLE cash_events ADD COLUMN as_of TEXT;
UPDATE cash_events SET as_of = date('now', 'localtime');
`, `
-- The house price index of every metro area, and the area a home's value follows. See house.ts.
CREATE TABLE house_areas (code TEXT PRIMARY KEY, name TEXT NOT NULL, points TEXT NOT NULL);
ALTER TABLE accounts ADD COLUMN area TEXT;
`, `
-- What a loan's balance goes down by each month, as JSON. See loans.ts.
ALTER TABLE accounts ADD COLUMN loan TEXT;
`];

/** `beforeUpgrade` runs when an existing database is about to be changed. If it throws, nothing is changed. */
export function openDb(path: string, beforeUpgrade?: (db: Db, version: number) => void): Db {
  const db = new Database(path);
  db.pragma('journal_mode = WAL');
  db.pragma('foreign_keys = ON');
  db.pragma('busy_timeout = 5000');
  const v = db.pragma('user_version', { simple: true }) as number;
  if (v > MIGRATIONS.length) throw new Error('This database was written by a newer version of the app.');
  if (v > 0 && v < MIGRATIONS.length) beforeUpgrade?.(db, v);
  for (let i = v; i < MIGRATIONS.length; i++) {
    db.transaction(() => {
      db.exec(MIGRATIONS[i]);
      db.pragma(`user_version = ${i + 1}`);
    })();
  }
  return db;
}

export function getSetting<T>(db: Db, key: string, fallback: T): T {
  const r = db.prepare('SELECT value FROM settings WHERE key = ?').get(key) as { value: string } | undefined;
  return r ? (JSON.parse(r.value) as T) : fallback;
}
export function setSetting(db: Db, key: string, value: unknown) {
  db.prepare('INSERT INTO settings VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value').run(key, JSON.stringify(value));
}

export const KINDS = {
  checking: 'cash', savings: 'cash', cash: 'cash',
  brokerage: 'investments', retirement: 'investments', hsa: 'investments', crypto: 'investments',
  property: 'property', vehicle: 'property', other_asset: 'property',
  credit_card: 'debt', loan: 'debt', mortgage: 'debt',
} as const;
export type Kind = keyof typeof KINDS;
export const isDebt = (k: string) => KINDS[k as Kind] === 'debt';
export const isInvestment = (k: string) => KINDS[k as Kind] === 'investments';

/**
 * Identity of a holding. The coin BTC and a fund whose ticker is BTC must never share a price,
 * so crypto and listed securities live in separate namespaces.
 */
export function securityKey(symbol: string, name: string, accountKind: string): string {
  const s = symbol.trim().toUpperCase();
  if (/^cash\b/i.test(s || name) || (!s && /\bcash\b/i.test(name))) return 'CASH';
  if (/^[A-Z0-9]{2,10}-USD$/.test(s)) return `C:${s.slice(0, -4)}`;
  if (accountKind === 'crypto' && /^[A-Z0-9]{1,10}$/.test(s)) return `C:${s}`;
  if (/^[A-Z0-9][A-Z0-9.\-]{0,11}$/.test(s)) return `S:${s}`;
  return `N:${(s || name).trim().toUpperCase()}`;
}
