// The US market clock (holidays, early closes) from Alpaca, every minute.
// Stored for the apps (api.market_status) and used to drop out-of-hours
// stock trades.
import { asService } from '../db.js';
import { hasAlpaca } from './config.js';
import { clock as fetchClock } from './alpaca.js';

export function createClock({ log = console.log }) {
  let isOpen = false;
  let nextOpen = null;

  async function refresh() {
    if (!hasAlpaca()) return;
    try {
      const c = await fetchClock();
      const wasOpen = isOpen;
      isOpen = Boolean(c.is_open);
      nextOpen = c.next_open;
      await asService((db) => db.query('SELECT service.set_market_clock($1, $2, $3)', [isOpen, c.next_open, c.next_close]));
      if (wasOpen !== isOpen) log(`clock: market ${isOpen ? 'open' : 'closed'}`);
    } catch (err) {
      log(`clock: ${err.message}`);
    }
  }

  return { refresh, isOpen: () => isOpen, nextOpen: () => nextOpen };
}
