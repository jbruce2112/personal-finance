import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { buildApp } from './app.js';
import { Backups } from './backups.js';
import { openDb } from './db.js';

const dataDir = process.env.DATA_DIR ?? './data';
const backups = new Backups(join(dataDir, 'backups'));
const db = openDb(join(dataDir, 'finance.db'), (d, version) => backups.beforeUpgrade(d, version));
const app = buildApp({
  db, backups, logger: true, password: process.env.APP_PASSWORD || undefined,
  webDir: process.env.WEB_DIR ?? join(dirname(fileURLToPath(import.meta.url)), '../../web/dist'),
});

const jobs = () => {
  backups.daily(db).catch((e) => app.log.error(e, 'backup failed'));
  (app as any).refreshIfEnabled().catch((e: unknown) => app.log.error(e, 'price refresh failed'));
  (app as any).refreshHouseIfDue().catch((e: unknown) => app.log.error(e, 'house price refresh failed'));
};

await app.listen({ host: '0.0.0.0', port: Number(process.env.PORT ?? 8080) });
jobs();
const timer = setInterval(jobs, 6 * 3600_000);
for (const s of ['SIGTERM', 'SIGINT'] as const) process.once(s, async () => { clearInterval(timer); await app.close(); db.close(); process.exit(0); });
