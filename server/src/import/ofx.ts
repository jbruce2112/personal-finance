import type { Position, StatementSection, Txn } from './types.js';
import { isoDate, parseNumber, toCents, usesDecimalComma } from './values.js';

interface Node { tag: string; value: string; kids: Node[] }

const unescape = (s: string) =>
  s.replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Math.min(+n, 0x10ffff)))
    .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&nbsp;/g, ' ')
    .replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&amp;/g, '&').trim();

/** Handles OFX 1.x (SGML, closing tags optional on values) and 2.x (XML). */
function tree(text: string): Node {
  const body = text.slice(Math.max(0, text.search(/<OFX>/i)));
  const closed = new Set([...body.matchAll(/<\/([A-Z0-9._]+)\s*>/gi)].map((m) => m[1].toUpperCase()));
  const root: Node = { tag: '', value: '', kids: [] };
  const stack = [root];
  const re = /<(\/?)([A-Z][A-Z0-9._]*)\s*>((?:(?!<\/?[A-Z][A-Z0-9._]*\s*>)[^\r\n])*)/gi;
  for (const m of body.matchAll(re)) {
    const tag = m[2].toUpperCase();
    if (m[1]) {
      let i = stack.length - 1;
      while (i > 0 && stack[i].tag !== tag) i--;
      if (i > 0) stack.length = i;
      continue;
    }
    const node: Node = { tag, value: unescape(m[3]), kids: [] };
    stack[stack.length - 1].kids.push(node);
    // A tag with no value and no closing tag anywhere is an empty value, not a container.
    if (!node.value && closed.has(tag)) stack.push(node);
  }
  return root;
}

function all(n: Node, tag: string, out: Node[] = []): Node[] {
  for (const k of n.kids) {
    if (k.tag === tag) out.push(k);
    all(k, tag, out);
  }
  return out;
}
const val = (n: Node | undefined, tag: string) => (n ? (all(n, tag)[0]?.value ?? '') : '');

function date(s: string): string | null {
  const m = /^(\d{4})(\d{2})(\d{2})/.exec(s.trim());
  return m ? isoDate(+m[1], +m[2], +m[3]) : null;
}

const KINDS: Record<string, string> = {
  CHECKING: 'checking', SAVINGS: 'savings', MONEYMRKT: 'savings', CD: 'savings', CREDITLINE: 'loan',
};

export function parseOfx(text: string): StatementSection[] {
  const root = tree(text);
  const org = val(root, 'ORG');
  const decimalComma = usesDecimalComma([...all(root, 'TRNAMT'), ...all(root, 'BALAMT')].map((n) => n.value));
  const num = (s: string) => {
    const n = parseNumber(s, decimalComma);
    return n === null || Number.isNaN(n) ? null : n;
  };
  const securities = new Map<string, { symbol: string; name: string }>();
  for (const s of all(root, 'SECINFO')) {
    securities.set(val(s, 'UNIQUEID'), { symbol: val(s, 'TICKER'), name: val(s, 'SECNAME') });
  }

  const sections: StatementSection[] = [];
  for (const type of ['STMTRS', 'CCSTMTRS', 'INVSTMTRS']) {
    for (const st of all(root, type)) {
      const acct = val(st, 'ACCTID');
      const last4 = acct.replace(/\W/g, '').slice(-4);
      const label = [org, last4 && `…${last4}`].filter(Boolean).join(' ') || 'Statement';
      const hint = `${label}`;
      const sec: StatementSection = {
        type: 'statement', name: label, hint,
        suggestedKind: type === 'CCSTMTRS' ? 'credit_card' : type === 'INVSTMTRS' ? 'brokerage' : (KINDS[val(st, 'ACCTTYPE').toUpperCase()] ?? 'checking'),
        transactions: [], positions: [], positionsDate: null, balances: [], warnings: [], issues: [],
      };
      let row = 0;
      const push = (n: Node, d: string, amt: string, payee: string, memo: string, fitid: string) => {
        row++;
        const iso = date(d), cents = num(amt);
        if (!iso || cents === null) {
          sec.issues.push({ row, level: 'error', reason: !iso ? 'Unreadable date' : 'Unreadable amount', text: [d, amt, payee].join(' | ') });
          return;
        }
        const t: Txn = { row, hint, date: iso, cents: toCents(cents), payee: payee || memo, memo: payee ? memo : '', category: '', fitid: fitid || null };
        sec.transactions.push(t);
      };
      for (const t of all(st, 'STMTTRN')) {
        push(t, val(t, 'DTPOSTED') || val(t, 'DTUSER'), val(t, 'TRNAMT'), val(t, 'NAME'), val(t, 'MEMO'), val(t, 'FITID'));
      }
      for (const t of all(st, 'INVTRAN')) {
        // INVTRAN sits beside the amounts, inside BUYSTOCK, SELLMF, INCOME and so on.
        const parent = findParent(st, t);
        const top = parent && /^INV(BUY|SELL)$/.test(parent.tag) ? findParent(st, parent) ?? parent : parent;
        const s = securities.get(val(top, 'UNIQUEID'));
        const total = val(top, 'TOTAL');
        if (!total) { row++; continue; }
        push(t, val(t, 'DTTRADE'), total, [top?.tag, s?.symbol || s?.name].filter(Boolean).join(' '), val(t, 'MEMO'), val(t, 'FITID'));
      }
      const led = all(st, 'LEDGERBAL')[0];
      if (led) {
        const d = date(val(led, 'DTASOF')), c = num(val(led, 'BALAMT'));
        if (d && c !== null) {
          sec.balances.push({ row: 0, hint, date: d, cents: toCents(c), statement: true });
        }
      }
      for (const p of all(st, 'INVPOS')) {
        row++;
        const id = val(p, 'UNIQUEID'), s = securities.get(id), q = num(val(p, 'UNITS')), v = num(val(p, 'MKTVAL'));
        if (q === null) {
          sec.issues.push({ row, level: 'error', reason: 'Position without a quantity', text: s?.name || id });
          continue;
        }
        const pos: Position = {
          row, hint, symbol: s?.symbol ?? '', name: s?.name || id, quantity: q,
          price: num(val(p, 'UNITPRICE')), valueCents: v === null ? null : toCents(v), costCents: null,
        };
        sec.positions.push(pos);
        sec.positionsDate ??= date(val(p, 'DTPRICEASOF'));
      }
      if (type === 'INVSTMTRS') {
        sec.positionsDate = date(val(st, 'DTASOF')) ?? sec.positionsDate;
        const cash = num(val(st, 'AVAILCASH'));
        if (cash) {
          sec.positions.push({ row: ++row, hint, symbol: '', name: 'Cash', quantity: cash, price: 1, valueCents: toCents(cash), costCents: null });
          sec.warnings.push('Uninvested cash was added as a holding. Leave that row out if the cash is also listed as a money market fund.');
        }
      }
      sections.push(sec);
    }
  }
  return sections;
}

function findParent(root: Node, target: Node): Node | undefined {
  for (const k of root.kids) {
    if (k === target) return root;
    const f = findParent(k, target);
    if (f) return f;
  }
  return undefined;
}
