export type SectionKind = 'transactions' | 'positions' | 'balances';
export type SignMode = 'auto' | 'normal' | 'flipped';
export type DateOrder = 'mdy' | 'dmy' | 'ymd';

export const FIELDS = [
  'date', 'amount', 'debit', 'credit', 'direction', 'description', 'memo', 'category',
  'balance', 'id', 'status', 'account', 'symbol', 'name', 'quantity', 'price', 'value', 'costBasis',
] as const;
export type Field = (typeof FIELDS)[number];
/** Field -> column index in the grid. */
export type Mapping = Partial<Record<Field, number>>;

export interface Txn {
  row: number;
  hint: string;
  date: string;
  cents: number;
  payee: string;
  memo: string;
  category: string;
  fitid: string | null;
  /** Running balance printed next to the transaction, if the file has one. */
  balance?: number | null;
}
export interface Position {
  row: number;
  hint: string;
  symbol: string;
  name: string;
  quantity: number;
  price: number | null;
  valueCents: number | null;
  costCents: number | null;
}
export interface Balance {
  row: number;
  hint: string;
  date: string;
  cents: number;
  /** The bank stated this balance for the whole statement. */
  statement?: boolean;
}
export interface RowIssue {
  row: number;
  reason: string;
  /** 'error' = we could not read data that looks real. 'skipped' = deliberately ignored (totals, footers, pending). */
  level: 'error' | 'skipped';
  text: string;
}

export interface GridSection {
  type: 'grid';
  name: string;
  grid: string[][];
}
export interface StatementSection {
  type: 'statement';
  name: string;
  hint: string;
  suggestedKind: string;
  transactions: Txn[];
  positions: Position[];
  positionsDate: string | null;
  balances: Balance[];
  warnings: string[];
  issues: RowIssue[];
}
export type Section = GridSection | StatementSection;

export interface ParsedFile {
  format: 'csv' | 'xlsx' | 'ofx' | 'qif';
  sections: Section[];
}

/** What the person can override for one section of a file. */
export interface SectionOptions {
  skip?: boolean;
  kind?: SectionKind;
  mapping?: Mapping;
  dateOrder?: DateOrder;
  positionsDate?: string;
}

export interface SectionResult {
  name: string;
  signature: string;
  kind: SectionKind;
  editable: boolean;
  headers: string[];
  sample: string[][];
  mapping: Mapping;
  dateOrder: DateOrder | null;
  positionsDate: string | null;
  transactions: Txn[];
  positions: Position[];
  balances: Balance[];
  issues: RowIssue[];
  warnings: string[];
  /** account hint -> account kind guess */
  kinds: Record<string, string>;
  /** Amounts were debit/credit columns or came from a bank format, so the sign is known. */
  signKnown: boolean;
}

export class ImportError extends Error {}
