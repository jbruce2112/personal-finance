import Papa from 'papaparse';
import readXlsx from 'read-excel-file/node';
import { parseOfx } from './ofx.js';
import { parseQif } from './qif.js';
import { ImportError, type ParsedFile } from './types.js';
import { decodeText } from './values.js';

const MAX_ROWS = 200_000;

function cell(v: unknown): string {
  if (v === null || v === undefined) return '';
  if (v instanceof Date) return Number.isNaN(+v) ? '' : v.toISOString().slice(0, 10);
  if (typeof v === 'number') return Math.abs(v) < 1e21 && !/e/.test(String(v)) ? String(v) : v.toFixed(12).replace(/0+$/, '');
  return String(v).trim();
}

export function parseCsv(text: string): string[][] {
  text = text.replace(/^\ufeff/, '');
  const sep = /^"?sep=(.)"?\r?\n/i.exec(text);
  if (sep) text = text.slice(sep[0].length);
  const read = (delimiter: string) =>
    Papa.parse<string[]>(text, { delimiter, skipEmptyLines: false }).data.map((r) => r.map((c) => c.trim()));
  if (sep) return read(sep[1]);
  // Pick the delimiter that gives the most rows of one consistent width. Preambles make sniffing the first lines unreliable.
  let best: string[][] = [], bestScore = -1;
  for (const d of [',', ';', '\t', '|']) {
    const grid = read(d), widths = new Map<number, number>();
    for (const r of grid) if (r.length > 1) widths.set(r.length, (widths.get(r.length) ?? 0) + 1);
    let score = 0;
    for (const [w, n] of widths) score = Math.max(score, n * Math.min(w, 8));
    if (score > bestScore) { best = grid; bestScore = score; }
  }
  return best;
}

export async function parseFile(buf: Buffer, filename: string): Promise<ParsedFile> {
  if (!buf.length) throw new ImportError('The file is empty.');
  if (buf.subarray(0, 4).toString('latin1') === '%PDF') {
    throw new ImportError('PDF statements can’t be imported. Look for a CSV, OFX or QFX download on the same site.');
  }
  if (buf.length > 8 && buf.readUInt32BE(0) === 0xd0cf11e0) {
    throw new ImportError('This is an old .xls workbook. Open it and save it as .xlsx or CSV, then import that.');
  }
  if (buf[0] === 0x50 && buf[1] === 0x4b) {
    let sheets;
    try {
      sheets = await readXlsx(buf);
    } catch {
      throw new ImportError('This looks like a zip or Excel file but could not be read. Save it as .xlsx or CSV and try again.');
    }
    const sections = sheets
      .map((s) => ({ type: 'grid' as const, name: s.sheet, grid: s.data.slice(0, MAX_ROWS).map((r) => r.map(cell)) }))
      .filter((s) => s.grid.some((r) => r.some(Boolean)));
    if (!sections.length) throw new ImportError('The workbook has no data in it.');
    return { format: 'xlsx', sections };
  }
  const text = decodeText(buf);
  if (/<OFX>/i.test(text)) {
    const sections = parseOfx(text);
    if (!sections.length) throw new ImportError('This OFX file has no account statements in it. The bank may have returned an error instead of data.');
    return { format: 'ofx', sections };
  }
  if (/^\s*!(Type|Account|Option)/im.test(text.slice(0, 500))) {
    const sections = parseQif(text);
    if (!sections.length) throw new ImportError('This QIF file has no transactions in it.');
    return { format: 'qif', sections };
  }
  if (/^\s*\{/.test(text) && /"plans"\s*:/.test(text)) {
    throw new ImportError('This file is from the old Plan page, which is gone, so it can’t be loaded. To plan ahead, use the Cash plan page.');
  }
  if (/^\s*<(!doctype|html)/i.test(text)) {
    throw new ImportError('This is a web page, not a data file. The download may have failed because you were signed out.');
  }
  const grid = parseCsv(text);
  if (grid.length > MAX_ROWS) throw new ImportError(`The file has more than ${MAX_ROWS.toLocaleString()} rows. Split it by year and import each part.`);
  if (!grid.some((r) => r.filter(Boolean).length > 1)) {
    throw new ImportError('No columns were found in this file. Supported formats are CSV, TSV, XLSX, OFX, QFX and QIF.');
  }
  return { format: 'csv', sections: [{ type: 'grid', name: filename.replace(/\.[^.]+$/, ''), grid }] };
}
