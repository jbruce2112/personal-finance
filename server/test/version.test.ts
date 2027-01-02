import { readFileSync } from 'node:fs';
import { expect, it } from 'vitest';
import { buildApp } from '../src/app.js';
import { openDb } from '../src/db.js';
import { version, versionText } from '../src/version.js';

it('leaves out a last zero, and adds the commit when there is one', () => {
  expect(versionText('1.0.0')).toBe('1.0');
  expect(versionText('1.10.2', '')).toBe('1.10.2');
  expect(versionText('1.2.0', 'abcdef0123456789')).toBe('1.2 (abcdef0)');
});
it('tells only a signed-in device', async () => {
  const app = buildApp({ db: openDb(':memory:') });
  const { token } = (await app.inject({ method: 'POST', url: '/api/setup', payload: { password: 'long enough' } })).json();
  expect((await app.inject({ url: '/api/settings' })).statusCode).toBe(401);
  expect((await app.inject({ url: '/api/settings', headers: { authorization: `Bearer ${token}` } })).json().version).toBe(version);
});
it('is the same for the iPhone app', () => {
  const read = (path: string) => readFileSync(new URL(`../../${path}`, import.meta.url), 'utf8');
  // The Mac app counts its own versions until it does everything the web app does.
  const configs = read('ios/Finance.xcodeproj/project.pbxproj').split('isa = XCBuildConfiguration;').filter((c) => !c.includes('SDKROOT = macosx;'));
  const phone = configs.flatMap((c) => [...c.matchAll(/MARKETING_VERSION = ([^;]+);/g)].map((m) => m[1]));
  expect(new Set(phone)).toEqual(new Set([versionText(JSON.parse(read('package.json')).version)]));
});
