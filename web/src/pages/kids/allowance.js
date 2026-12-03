import { formatMoney } from '../../lib/money.js';
import { WEEKDAYS } from '../../lib/dates.js';

const ordinal = (n) => n + (['th', 'st', 'nd', 'rd'][(n % 100 >> 3) ^ 1 && n % 10] || 'th');

export function allowanceText(a) {
  const amount = formatMoney(a.amount_cents);
  if (a.frequency === 'monthly') return `${amount} on the ${ordinal(a.day_of_month)}`;
  const day = WEEKDAYS[a.weekday];
  return a.frequency === 'biweekly' ? `${amount} every other ${day}` : `${amount} every ${day}`;
}
