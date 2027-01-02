import { useCallback, useEffect, useState } from 'react';

export class ApiError extends Error { constructor(public status: number, m: string) { super(m); } }
/** The last answer to some pages, so going back to one shows its figures while they're fetched again. In memory only. */
const answers = new Map<string, unknown>();
let round = 0;
/** Anything saved can change any of them, and a new account can take a deleted one's address. */
const forget = () => { round++; answers.clear(); };

export async function api<T = any>(path: string, method = 'GET', body?: unknown): Promise<T> {
  const form = body instanceof FormData;
  // These only work something out.
  const saves = method !== 'GET' && !/\/(try|preview)$/.test(path);
  if (saves) forget();
  let r: Response;
  try {
    r = await fetch(`/api${path}`, { method, body: form ? body : body === undefined ? undefined : JSON.stringify(body), headers: form || body === undefined ? {} : { 'content-type': 'application/json' } });
  } catch { throw new ApiError(0, 'Can’t reach the server.'); }
  finally { if (saves) forget(); }
  const data = await r.json().catch(() => ({}));
  if (r.status === 401 && path !== '/login') { forget(); window.dispatchEvent(new Event('signed-out')); }
  if (!r.ok) throw new ApiError(r.status, data.error ?? `The server answered ${r.status}.`);
  return data;
}
/**
 * `keep` shows the last answer to this path at once, then fetches it again.
 * `data` can still be the last path's while a new one is on its way, and `of` says which path it answers. `error` is only ever this path's.
 */
export function useApi<T = any>(path: string | null, keep = false) {
  const last = (p: string | null) => (keep && p && answers.has(p) ? { of: p, data: answers.get(p) as T } : null);
  const [got, setGot] = useState<{ of: string | null; data: T | null }>(() => last(path) ?? { of: null, data: null }), [failed, setFailed] = useState<{ of: string; text: string } | null>(null), [n, setN] = useState(0);
  // Coming back to a path later, what went wrong there before is old news.
  useEffect(() => () => setFailed(null), [path]);
  useEffect(() => {
    if (!path) return;
    let live = true;
    let again: ReturnType<typeof setTimeout> | undefined;
    const old = last(path), asked = round;
    if (old) setGot(old);
    api<T>(path).then((d) => {
      if (!live) return;
      if (keep && asked === round) answers.set(path, d);
      setGot({ of: path, data: d }); setFailed(null);
    }, (e) => {
      if (!live) return;
      // It's gone, so its figures go too.
      if (e.status === 404) { answers.delete(path); setGot({ of: path, data: null }); }
      setFailed({ of: path, text: e.message });
      // The server is out of reach, so keep trying: the page comes back by itself.
      if (e.status === 0) again = setTimeout(() => setN((x) => x + 1), 4000);
    });
    return () => { live = false; clearTimeout(again); };
  }, [path, n]);
  return {
    data: got.data, of: got.of, error: failed && failed.of === path ? failed.text : null,
    reload: useCallback(() => setN((x) => x + 1), []),
    /** For an answer the page fetched itself. */
    set: useCallback((data: T) => setGot({ of: path, data }), [path]),
  };
}

/** What was typed but not saved yet, by page. It lives as long as the tab, and is never written to the browser's storage. */
const kept = new Map<string, unknown>();
/** Like useState, but a value other than `blank` is still there after a visit to another page. */
export function useKept<T>(key: string, blank: T) {
  const [v, setV] = useState<T>(() => (kept.has(key) ? (kept.get(key) as T) : blank)), empty = JSON.stringify(blank);
  return [v, useCallback((x: T | ((now: T) => T)) => {
    // A function gets what's there now, which a save that took a while can't know otherwise.
    const next = typeof x === 'function' ? (x as (now: T) => T)(kept.has(key) ? (kept.get(key) as T) : (JSON.parse(empty) as T)) : x;
    if (JSON.stringify(next) === empty) kept.delete(key); else kept.set(key, next);
    setV(next);
  }, [key, empty])] as const;
}
/** Forgets it once it's saved, without changing what the page shows. */
export const dropKept = (key?: string) => (key ? kept.delete(key) : kept.clear());
// Closing the tab would lose it, so let the browser ask.
addEventListener('beforeunload', (e) => { if (kept.size) e.preventDefault(); });

const usd0 = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD', maximumFractionDigits: 0 });
const usd2 = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD' });
const short = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD', notation: 'compact', maximumFractionDigits: 1 });
/** While on, dollar amounts and share counts show as dots, so a screenshot can be shared. App sets it before the pages draw. */
let hide = false;
export const maskAmounts = (on: boolean) => { hide = on; };
export const masked = () => hide;
export const savedHidden = () => { try { return !!localStorage.getItem('hidden'); } catch { return false; } };
export const saveHidden = (on: boolean) => { try { if (on) localStorage.setItem('hidden', '1'); else localStorage.removeItem('hidden'); } catch { /* Storage can be turned off. */ } };
export const money = (c: number | null | undefined, exact = false) => {
  if (c == null) return '–';
  const s = (exact ? usd2 : usd0).format(c / 100 || 0).replace(/^-(?=\$0$)/, '').replace('-', '−');
  return hide ? `${s.startsWith('−') ? '−' : ''}$•••` : s;
};
/** For a chart's scale, which is left blank when amounts are hidden. */
export const compactMoney = (c: number) => (hide ? '' : short.format(c / 100 || 0).replace('-', '−'));
export const signed = (c: number) => (c >= 50 ? '+' : '') + money(c);
export const pct = (x: number, d = 1) => `${(x * 100).toFixed(d).replace('-', '−')}%`;
export const qty = (n: number) => (hide ? '•••' : n.toLocaleString('en-US', { maximumFractionDigits: 8 }));
export const price = (n: number | null) => (n == null ? '–' : hide ? '$•••' : n.toLocaleString('en-US', { style: 'currency', currency: 'USD', maximumFractionDigits: n < 1 ? 6 : 2 }));
export const day = (iso: string | null) => (iso ? new Date(iso.slice(0, 10) + 'T12:00').toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' }) : '–');
/** The day, here, of a time the server stored in UTC as "2026-12-31 01:00:00". */
export const dayOf = (utc: string) => new Date(`${utc.replace(' ', 'T')}Z`).toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' });
export const todayIso = () => { const d = new Date(); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
export const toCents = (s: string) => { const n = Number(s.replace(/[$,\s]/g, '')); return s.trim() && Number.isFinite(n) ? Math.round(n * 100) : null; };

export const KINDS: Record<string, string> = {
  checking: 'Checking', savings: 'Savings', cash: 'Cash', brokerage: 'Brokerage', retirement: 'Retirement', hsa: 'HSA', crypto: 'Crypto',
  property: 'Home or property', vehicle: 'Vehicle', other_asset: 'Other asset', credit_card: 'Credit card', loan: 'Loan', mortgage: 'Mortgage',
};
export const isDebt = (k: string) => ['credit_card', 'loan', 'mortgage'].includes(k);
export const isInvestment = (k: string) => ['brokerage', 'retirement', 'hsa', 'crypto'].includes(k);
export const GROUPS = [
  { id: 'investments', label: 'Investments', color: 'var(--c1)' }, { id: 'property', label: 'Property', color: 'var(--c2)' },
  { id: 'cash', label: 'Cash', color: 'var(--c3)' }, { id: 'debt', label: 'Debts', color: 'var(--muted)' },
];

/** The colors to choose from in Settings. style.css holds the shades. */
export const COLORS = { blue: 'Blue', teal: 'Teal', green: 'Green', purple: 'Purple', pink: 'Pink' };
export type Color = keyof typeof COLORS;
/** Colors the whole app. The server keeps the choice, and the copy here lets the next visit start in the right color. */
export function showColor(c?: string | null) {
  if (!c || !Object.hasOwn(COLORS, c)) return;
  document.documentElement.dataset.color = c;
  try { localStorage.setItem('color', c); } catch { /* Storage can be turned off. */ }
}
/** The icons to choose from in Settings: pictures in public/icons, and the names AppIcon.swift has. The first is the standard one. */
export const ICONS = { 'cairn-squirrel': 'Squirrel on the cairn', 'full-cheeks': 'Full cheeks', 'sound-asleep': 'Sound asleep', headfirst: 'Headfirst', lookout: 'Lookout', 'on-the-move': 'On the move', rower: 'Rower', dock: 'Dock', 'cairn-bird': 'Bird on the cairn' };
export type AppIcon = keyof typeof ICONS;
export function savedIcon(): AppIcon {
  let i: string | null = null;
  try { i = localStorage.getItem('icon'); } catch { /* Storage can be turned off. */ }
  return i && Object.hasOwn(ICONS, i) ? i as AppIcon : 'cairn-squirrel';
}
/** Sets the browser tab's icon. The standard one has a closer view there, icon.svg, because the whole scene is too small to read. */
export function showIcon(i: AppIcon) {
  document.querySelector<HTMLLinkElement>('link[rel=icon]')!.href = i === 'cairn-squirrel' ? '/icon.svg' : `/icons/${i}.svg`;
  try { localStorage.setItem('icon', i); } catch { /* Storage can be turned off. */ }
}
export const savedColor = () => { try { return localStorage.getItem('color'); } catch { return null; } };
