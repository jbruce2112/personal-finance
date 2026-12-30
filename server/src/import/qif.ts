import type { StatementSection } from './types.js';
import { inferDateOrder, parseDate, parseNumber, toCents } from './values.js';

const KINDS: Record<string, string> = { bank: 'checking', cash: 'cash', ccard: 'credit_card', 'oth a': 'other_asset', 'oth l': 'loan' };

export function parseQif(text: string): StatementSection[] {
  const lines = text.split(/\r\n|\r|\n/);
  const { order, ambiguous } = inferDateOrder(lines.filter((l) => l[0] === 'D').map((l) => l.slice(1).replace(/\s/g, '')));
  const out: StatementSection[] = [];
  let sec: StatementSection | null = null, name = '', rec: Record<string, string> = {}, inAccount = false, row = 0, skipping = false;
  for (const line of lines) {
    if (line.startsWith('!')) {
      const t = /^!Type:(.+)/i.exec(line)?.[1].trim().toLowerCase();
      inAccount = /^!Account/i.test(line);
      if (t) {
        skipping = !(t in KINDS);
        const hint = name || 'QIF account';
        sec = { type: 'statement', name: hint, hint, suggestedKind: KINDS[t] ?? 'brokerage', transactions: [], positions: [], positionsDate: null, balances: [], warnings: [], issues: [] };
        if (skipping && !/^(cat|class|memorized)/.test(t)) sec.warnings.push(`QIF "${t}" records are not supported. Export this account as OFX or CSV instead.`);
        if (ambiguous) sec.warnings.push('Every date could be read month-first or day-first. They were read month-first.');
        if (!skipping || sec.warnings.length) out.push(sec);
      }
      rec = {};
    } else if (line.startsWith('^')) {
      row++;
      if (inAccount) { name = rec.N ?? name; inAccount = false; }
      else if (sec && !skipping && Object.keys(rec).length) {
        const d = parseDate((rec.D ?? '').replace(/\s/g, ''), order), a = parseNumber(rec.T ?? rec.U ?? '');
        if (!d || a === null || Number.isNaN(a)) {
          sec.issues.push({ row, level: 'error', reason: !d ? 'Unreadable date' : 'Unreadable amount', text: Object.values(rec).join(' | ') });
        } else {
          sec.transactions.push({ row, hint: sec.hint, date: d, cents: toCents(a), payee: rec.P || rec.M || '', memo: rec.P ? (rec.M ?? '') : '', category: rec.L ?? '', fitid: null });
        }
      }
      rec = {};
    } else if (line) rec[line[0]] ??= line.slice(1).trim();
  }
  return out;
}
