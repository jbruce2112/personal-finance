import { useCallback, useEffect, useState } from 'react';

export class ApiError extends Error { constructor(public status: number, m: string) { super(m); } }
export async function api<T = any>(path: string, method = 'GET', body?: unknown): Promise<T> {
  const form = body instanceof FormData;
  let r: Response;
  try {
    r = await fetch(`/api${path}`, { method, body: form ? body : body === undefined ? undefined : JSON.stringify(body), headers: form || body === undefined ? {} : { 'content-type': 'application/json' } });
  } catch { throw new ApiError(0, 'Can’t reach the server.'); }
  const data = await r.json().catch(() => ({}));
  if (r.status === 401 && path !== '/login') window.dispatchEvent(new Event('signed-out'));
  if (!r.ok) throw new ApiError(r.status, data.error ?? `The server answered ${r.status}.`);
  return data;
}
export function useApi<T = any>(path: string | null) {
  const [data, setData] = useState<T | null>(null), [error, setError] = useState<string | null>(null), [n, setN] = useState(0);
  useEffect(() => {
    if (!path) return;
    let live = true;
    let again: ReturnType<typeof setTimeout> | undefined;
    api<T>(path).then((d) => { if (live) { setData(d); setError(null); } }, (e) => {
      if (!live) return;
      setError(e.message);
      // The server is out of reach, so keep trying: the page comes back by itself.
      if (e.status === 0) again = setTimeout(() => setN((x) => x + 1), 4000);
    });
    return () => { live = false; clearTimeout(again); };
  }, [path, n]);
  return { data, error, reload: useCallback(() => setN((x) => x + 1), []) };
}

/** What was typed but not saved yet, by page. It lives as long as the tab, and is never written to the browser's storage. */
const kept = new Map<string, unknown>();
/** Like useState, but a value other than `blank` is still there after a visit to another page. */
export function useKept<T>(key: string, blank: T) {
  const [v, setV] = useState<T>(() => (kept.has(key) ? (kept.get(key) as T) : blank)), empty = JSON.stringify(blank);
  return [v, useCallback((x: T) => { if (JSON.stringify(x) === empty) kept.delete(key); else kept.set(key, x); setV(x); }, [key, empty])] as const;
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
export const savedColor = () => { try { return localStorage.getItem('color'); } catch { return null; } };
