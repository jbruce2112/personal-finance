import type { DateOrder } from './types.js';

const pad = (n: number) => String(n).padStart(2, '0');
const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];

export function isoDate(y: number, m: number, d: number): string | null {
  if (y < 100) y += y < 70 ? 2000 : 1900;
  if (y < 1900 || y > 2200) return null;
  const t = new Date(Date.UTC(y, m - 1, d));
  if (t.getUTCMonth() !== m - 1 || t.getUTCDate() !== d) return null;
  return `${y}-${pad(m)}-${pad(d)}`;
}

/** Local calendar date, so "today" matches the TZ the container runs in. */
export function today(): string {
  const n = new Date();
  return `${n.getFullYear()}-${pad(n.getMonth() + 1)}-${pad(n.getDate())}`;
}

const NUMERIC_DATE = /^(\d{1,2})[\/\-. ](\d{1,2})[\/\-.' ]+(\d{4}|\d{2})(?!\d)/;

export function parseDate(raw: string, order: DateOrder = 'mdy'): string | null {
  const s = raw.trim().replace(/^[a-z]{3,9},\s+(?=[a-z]|\d)/i, (w) => (/^(mon|tue|wed|thu|fri|sat|sun)/i.test(w) ? '' : w));
  let m;
  if ((m = /^(\d{4})[-\/.](\d{1,2})[-\/.](\d{1,2})(?!\d)/.exec(s))) return isoDate(+m[1], +m[2], +m[3]);
  if ((m = /^(\d{4})(\d{2})(\d{2})(?!\d{1,5}$)/.exec(s))) return isoDate(+m[1], +m[2], +m[3]);
  if ((m = NUMERIC_DATE.exec(s))) {
    return order === 'dmy' ? isoDate(+m[3], +m[2], +m[1]) : isoDate(+m[3], +m[1], +m[2]);
  }
  if ((m = /^([a-z]{3,9})\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{4})/i.exec(s))) {
    const i = MONTHS.indexOf(m[1].slice(0, 3).toLowerCase());
    return i < 0 ? null : isoDate(+m[3], i + 1, +m[2]);
  }
  if ((m = /^(\d{1,2})(?:st|nd|rd|th)?[\s-]+([a-z]{3,9})\.?,?[\s-]+(\d{4}|\d{2})(?!\d)/i.exec(s))) {
    const i = MONTHS.indexOf(m[2].slice(0, 3).toLowerCase());
    return i < 0 ? null : isoDate(+m[3], i + 1, +m[1]);
  }
  return null;
}

/**
 * Work out whether a column is month-first or day-first by looking at all of it.
 * One "13/02" settles it. When every value is ambiguous, prefer the reading that
 * does not put dates in the future, and otherwise say so.
 */
export function inferDateOrder(values: string[], now = today()): { order: DateOrder; ambiguous: boolean; mixed: boolean } {
  let firstBig = false, secondBig = false, numeric = 0, same = true;
  for (const v of values) {
    const m = NUMERIC_DATE.exec(v.trim());
    if (!m) continue;
    numeric++;
    if (+m[1] > 12) firstBig = true;
    if (+m[2] > 12) secondBig = true;
    if (m[1] !== m[2]) same = false;
  }
  if (!numeric) return { order: 'ymd', ambiguous: false, mixed: false };
  if (firstBig && secondBig) return { order: 'mdy', ambiguous: true, mixed: true };
  if (firstBig) return { order: 'dmy', ambiguous: false, mixed: false };
  if (secondBig || same) return { order: 'mdy', ambiguous: false, mixed: false };
  const future = (o: DateOrder) => values.filter((v) => (parseDate(v, o) ?? '') > now).length;
  const fm = future('mdy'), fd = future('dmy');
  if (fm > 0 && fd === 0) return { order: 'dmy', ambiguous: false, mixed: false };
  return { order: 'mdy', ambiguous: !(fd > 0 && fm === 0), mixed: false };
}

/** "1.234,56" style columns. Judged over the whole column, never one cell. */
export function usesDecimalComma(values: string[]): boolean {
  let comma = 0, dot = 0;
  for (const raw of values) {
    const v = raw.replace(/[^\d.,]/g, '');
    if (/,\d{1,2}$/.test(v) || /\.\d{3},\d/.test(v)) comma++;
    else if (/\.\d{1,2}$/.test(v) || /,\d{3}\./.test(v)) dot++;
  }
  return comma > dot;
}

/** Returns null for blanks and placeholders, NaN for text that is not a number. */
export function parseNumber(raw: string, decimalComma = false): number | null {
  let s = raw.normalize('NFKC').replace(/[\s\u00a0\u202f]/g, '').replace(/[\u2212\u2012-\u2014]/g, '-');
  if (!s || /^(-{1,3}|n\/?a|null|none|#n\/a)$/i.test(s)) return null;
  let neg = false;
  const paren = /^([^(\d]*)\((.*)\)$/.exec(s);
  if (paren) { neg = true; s = paren[1] + paren[2]; }
  if (/\d(dr|debit)$/i.test(s)) { neg = !neg; s = s.replace(/(dr|debit)$/i, ''); }
  s = s.replace(/(cr|credit)$/i, '');
  s = s.replace(/^([+-]?)(?:[a-z]{0,3}[$€£¥₹]|usd|eur|gbp|cad|aud)([+-]?)/i, '$1$2').replace(/(usd|eur|gbp|cad|aud|[$€£¥₹])$/i, '');
  if (s.endsWith('-')) { neg = !neg; s = s.slice(0, -1); }
  if (s.startsWith('-')) { neg = !neg; s = s.slice(1); } else if (s.startsWith('+')) s = s.slice(1);
  s = s.replace(/'/g, '');
  s = decimalComma ? s.replace(/\./g, '').replace(',', '.') : s.replace(/,/g, '');
  if (!/^(\d+\.?\d*|\.\d+)(e[+-]?\d+)?$/i.test(s)) return NaN;
  const n = Number(s);
  return neg && n !== 0 ? -n : n;
}

export const toCents = (n: number) => {
  const c = Math.round(Math.abs(n) * 100 + 1e-7);
  return n < 0 && c ? -c : c;
};

export function decodeText(buf: Buffer): string {
  if (buf[0] === 0xff && buf[1] === 0xfe) return new TextDecoder('utf-16le').decode(buf);
  if (buf[0] === 0xfe && buf[1] === 0xff) return new TextDecoder('utf-16be').decode(buf);
  // UTF-16 without a byte-order mark: every other byte of ASCII text is zero.
  const head = buf.subarray(0, 200);
  let odd = 0, even = 0;
  head.forEach((b, i) => { if (b === 0) { if (i % 2) odd++; else even++; } });
  if (odd > head.length / 4) return new TextDecoder('utf-16le').decode(buf);
  if (even > head.length / 4) return new TextDecoder('utf-16be').decode(buf);
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(buf);
  } catch {
    return new TextDecoder('windows-1252').decode(buf);
  }
}

export const normText = (s: string) =>
  s.normalize('NFKC').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
