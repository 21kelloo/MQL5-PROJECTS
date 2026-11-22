// Date-range handling shared by the public pages, the account pages and CSV export.
// Ranges are driven by the URL (?range=week, ?range=custom&from=2026-01-01&to=2026-03-31)
// so any view can be bookmarked or shared.
export type RangeKey = 'today' | 'week' | 'month' | 'quarter' | 'year' | 'all' | 'custom';

export interface Range {
  key: RangeKey;
  from: number;          // ms, inclusive
  to: number;            // ms, exclusive
  label: string;
  fromISO: string;
  toISO: string;
  days: number;          // span in days, for curve bucketing
}

const DAY = 86400000;
export const RANGE_KEYS: RangeKey[] = ['today', 'week', 'month', 'quarter', 'year', 'all', 'custom'];
export const RANGE_LABELS: Record<RangeKey, string> = {
  today: 'Today', week: 'This week', month: 'This month',
  quarter: 'This quarter', year: 'This year', all: 'All time', custom: 'Custom',
};

// A plain yyyy-mm-dd is read as UTC midnight so the same link shows the same data everywhere.
function dayStartUTC(d: Date) { return Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate()); }
const parseDay = (s: string | null): number | null => {
  if (!s || !/^\d{4}-\d{2}-\d{2}$/.test(s)) return null;
  const t = Date.parse(s + 'T00:00:00.000Z');
  return Number.isFinite(t) ? t : null;
};

export function resolveRange(keyRaw?: string | null, fromRaw?: string | null, toRaw?: string | null, now = Date.now()): Range {
  const n = new Date(now);
  const today = dayStartUTC(n);
  let key = (RANGE_KEYS as string[]).includes(String(keyRaw)) ? (keyRaw as RangeKey) : 'month';
  let from: number, to = now + 1000;           // include the trade that just closed

  if (key === 'custom') {
    const f = parseDay(fromRaw ?? null), t = parseDay(toRaw ?? null);
    if (f === null || t === null || t < f) { key = 'month'; from = Date.UTC(n.getUTCFullYear(), n.getUTCMonth(), 1); }
    else { from = f; to = t + DAY; }           // "to" day is inclusive for the user
  } else if (key === 'today')   { from = today; }
  else if (key === 'week')      { from = today - ((n.getUTCDay() + 6) % 7) * DAY; }
  else if (key === 'month')     { from = Date.UTC(n.getUTCFullYear(), n.getUTCMonth(), 1); }
  else if (key === 'quarter')   { from = Date.UTC(n.getUTCFullYear(), Math.floor(n.getUTCMonth() / 3) * 3, 1); }
  else if (key === 'year')      { from = Date.UTC(n.getUTCFullYear(), 0, 1); }
  else                          { from = 0; }  // all time

  const label = key === 'custom'
    ? `${new Date(from).toISOString().slice(0, 10)} → ${new Date(to - DAY).toISOString().slice(0, 10)}`
    : RANGE_LABELS[key];

  return { key, from, to, label, fromISO: new Date(from).toISOString(), toISO: new Date(to).toISOString(),
           days: Math.max(1, Math.ceil((to - from) / DAY)) };
}

export function rangeFromSearch(sp: URLSearchParams, now = Date.now()): Range {
  return resolveRange(sp.get('range'), sp.get('from'), sp.get('to'), now);
}

// Query string to put back on a link so the range survives navigation.
export function rangeQuery(r: Range): string {
  if (r.key !== 'custom') return `range=${r.key}`;
  return `range=custom&from=${r.fromISO.slice(0, 10)}&to=${new Date(r.to - DAY).toISOString().slice(0, 10)}`;
}

// How far back the loaders must read. Open positions and R-multiples need a little
// context before the window, and "all" needs everything.
export function loadSince(r: Range): string {
  if (r.key === 'all' || r.from === 0) return '1970-01-01T00:00:00.000Z';
  return new Date(Math.max(0, r.from - 30 * DAY)).toISOString();
}
