import { expect, it } from 'vitest';
import { dropDate } from '../../web/src/drop.js';

const rows = (...list: string[]) => list.map((x) => { const [d, kind = 'amount'] = x.split(' '); return { date: `2030-${d}`, kind }; });
const drop = (list: string[], i: number, gap: number, today = '2029-06-01') => dropDate(rows(...list), i, gap, today)?.slice(5) ?? null;

it('keeps the day of the month in the nearest month that fits', () => {
  const year = ['01-01 initial', '01-15', '03-01', '07-01', '08-01', '10-15'];
  expect(drop(year, 1, 4)).toBe('07-15');
  expect(drop(year, 1, 6)).toBe('10-15');
  expect(drop(year, 5, 3)).toBe('06-15');
  expect(drop(year, 2, 5)).toBe('08-01');
  // Below the last row, and on the last day of a shorter month.
  expect(drop(['01-01 initial', '01-15', '11-20'], 1, 3)).toBe('12-15');
  expect(drop(['01-01 initial', '01-31', '06-10', '07-01'], 1, 3)).toBe('06-30');
});
it('stays between its neighbors when that day doesn’t fit', () => {
  expect(drop(['01-01 initial', '01-15', '07-01', '07-10'], 1, 3)).toBe('07-09');
  expect(drop(['01-01 initial', '01-15', '06-30', '07-01'], 1, 3)).toBe('07-01');
  expect(drop(['01-01 initial', '01-15', '07-03', '07-03'], 1, 3)).toBe('07-03');
});
it('goes nowhere above the start or where it already is', () => {
  const year = ['01-01 initial', '01-15', '03-01'];
  expect([0, 1, 2].map((gap) => drop(year, 1, gap))).toEqual([null, null, null]);
});
it('lands after a real balance, and not in the past when it can wait', () => {
  expect(drop(['01-01 initial', '01-01', '07-01 check', '08-10'], 1, 3)).toBe('08-01');
  expect(drop(['01-01 initial', '07-01', '08-20', '10-05'], 3, 2, '2030-07-10')).toBe('08-05');
  expect(drop(['01-01 initial', '03-01', '10-05'], 2, 1, '2030-07-10')).toBe('02-05');
});
