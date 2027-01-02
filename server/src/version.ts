import { readFileSync } from 'node:fs';

/** The root package.json has the version, and CI adds the commit it built: "1.0 (abc1234)". The web app's vite.config.ts uses this too. */
export const versionText = (version: string, commit = '') => version.replace(/\.0$/, '') + (commit && ` (${commit.slice(0, 7)})`);
export const version = versionText(JSON.parse(readFileSync(new URL('../../package.json', import.meta.url), 'utf8')).version, process.env.COMMIT);
