type Row = { date: string; kind: string };
const DAY = 864e5, at = (iso: string) => Date.parse(iso), iso = (t: number) => new Date(t).toISOString().slice(0, 10);

/**
 * The date for row `i` of a year when it's dropped above row `gap`, or null when that's where it is.
 * It keeps its day of the month in the nearest month that fits between the rows around it. When none does, it takes the closest day between them.
 */
export function dropDate(rows: Row[], i: number, gap: number, today: string): string | null {
  if (gap < 1 || gap === i || gap === i + 1) return null;
  const above = rows[gap - 1], below = rows[gap], from = rows[i].date, want = +from.slice(8);
  const last = at(below?.date ?? `${from.slice(0, 4)}-12-31`);
  // A real balance already has its whole day in it. And what hasn't happened yet doesn't go in the past, if there's a choice.
  const open = at(above.date) + (above.kind === 'check' || above.kind === 'loan' ? DAY : 0), now = at(today);
  const first = Math.min(last, now > open && now <= last ? now : open);
  const days: { t: number; off: number }[] = [];
  for (let t = first; t <= last; t += DAY) {
    const d = new Date(t), end = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 0)).getUTCDate();
    days.push({ t, off: Math.abs(d.getUTCDate() - Math.min(want, end)) });
  }
  // On a neighbor's own day it could end up on the other side of it, so that's only for a day that matches.
  const clear = days.filter(({ t, off }) => !off || (t !== at(above.date) && t !== at(below?.date ?? ''))), away = (t: number) => Math.abs(t - at(from));
  return iso((clear.length ? clear : days).reduce((a, b) => (b.off < a.off || (b.off === a.off && away(b.t) < away(a.t)) ? b : a)).t);
}
