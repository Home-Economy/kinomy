const rtf = new Intl.RelativeTimeFormat('en', { numeric: 'auto' });
const shortDateFmt = new Intl.DateTimeFormat('en-US', { month: 'short', day: 'numeric' });
const shortDateTimeFmt = new Intl.DateTimeFormat('en-US', { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
const plainDateFmt = new Intl.DateTimeFormat('en-US', { weekday: 'short', month: 'short', day: 'numeric' });

const UNITS = [
  ['year', 31_536_000], ['month', 2_592_000], ['week', 604_800], ['day', 86_400], ['hour', 3600], ['minute', 60],
];

/** "5 minutes ago", "yesterday", "in 9 minutes". */
export function relative(date, now = Date.now()) {
  const seconds = (new Date(date).getTime() - now) / 1000;
  for (const [unit, size] of UNITS) {
    if (Math.abs(seconds) >= size) return rtf.format(Math.round(seconds / size), unit);
  }
  return Math.abs(seconds) < 30 ? 'just now' : rtf.format(Math.round(seconds), 'second');
}

export const shortDate = (date) => shortDateFmt.format(new Date(date));

export const shortDateTime = (date) => shortDateTimeFmt.format(new Date(date));

/** "2026-12-03" (a Postgres date) shown as "Dec 3", without time-zone shifts. */
export function plainDate(iso) {
  const [y, m, d] = iso.split('-').map(Number);
  return plainDateFmt.format(new Date(y, m - 1, d));
}

export const WEEKDAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
