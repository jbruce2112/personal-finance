import Database from 'better-sqlite3';
import { existsSync, mkdirSync, readdirSync, renameSync, rmSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { setSetting, type Db } from './db.js';
import { today } from './import/values.js';

const DAILY = /^finance-(\d{4}-\d{2}-\d{2})\.db$/, UPGRADE = /^before-upgrade-(\d{4}-\d{2}-\d{2})-v(\d+)\.db$/;
const KEEP_DAILY = 14, KEEP_UPGRADE = 5;

export interface Copy { name: string; date: string; kind: 'daily' | 'upgrade'; bytes: number }

/** Puts a finished copy in place, but only once it has been opened and read through. */
function accept(tmp: string, target: string) {
  const copy = new Database(tmp, { fileMustExist: true });
  try {
    const r = copy.pragma('quick_check', { simple: true });
    if (r !== 'ok') throw new Error(`The copy is damaged: ${r}`);
    copy.pragma('journal_mode = DELETE'); // one self-contained file, with no -wal beside it
  } finally { copy.close(); }
  renameSync(tmp, target);
}

export class Backups {
  /** Whether the most recent try failed. In memory, because a full disk can't store it either. */
  failed = false;
  private running?: Promise<void>;
  constructor(private dir: string) { mkdirSync(dir, { recursive: true }); }

  /** Newest first. On one day, the copy from before an upgrade is listed after the daily one. */
  list(): Copy[] {
    return readdirSync(this.dir).flatMap((name): Copy[] => {
      const d = DAILY.exec(name), u = UPGRADE.exec(name);
      return d || u ? [{ name, date: (d ?? u)![1], kind: d ? 'daily' : 'upgrade', bytes: statSync(join(this.dir, name)).size }] : [];
    }).sort((a, b) => b.date.localeCompare(a.date) || a.kind.localeCompare(b.kind) || b.name.localeCompare(a.name, 'en', { numeric: true }));
  }
  /** Only names that are in the list, so a request can't reach any other file. */
  path(name: string) { return this.list().some((c) => c.name === name) ? join(this.dir, name) : null; }

  /** One copy a day. Safe to call as often as you like. */
  daily(db: Db): Promise<void> {
    return this.running ??= this.copyToday(db).then(() => { this.failed = false; }, (e) => { this.failed = true; throw e; }).finally(() => { this.running = undefined; });
  }
  private async copyToday(db: Db) {
    const date = today(), target = join(this.dir, `finance-${date}.db`), tmp = `${target}.tmp`;
    if (existsSync(target)) return;
    rmSync(tmp, { force: true });
    try { await db.backup(tmp); accept(tmp, target); } catch (e) { rmSync(tmp, { force: true }); throw e; }
    setSetting(db, 'lastBackup', date);
    this.prune('daily', KEEP_DAILY);
  }

  /** Runs before the database is changed. If it throws, the upgrade must not go ahead. */
  beforeUpgrade(db: Db, version: number) {
    // Named after the version, so a start that fails and is retried rewrites its copy instead of piling up more.
    const target = join(this.dir, `before-upgrade-${today()}-v${version}.db`), tmp = `${target}.tmp`;
    rmSync(tmp, { force: true });
    try { db.prepare('VACUUM INTO ?').run(tmp); accept(tmp, target); } catch (e) {
      rmSync(tmp, { force: true });
      throw new Error(`The database was not upgraded, because a backup could not be saved first: ${(e as Error).message}`, { cause: e });
    }
    this.prune('upgrade', KEEP_UPGRADE);
  }
  private prune(kind: Copy['kind'], keep: number) {
    for (const c of this.list().filter((c) => c.kind === kind).slice(keep)) rmSync(join(this.dir, c.name), { force: true });
  }
}
