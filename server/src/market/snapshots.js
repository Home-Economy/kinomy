// Intraday portfolio snapshots every 5 minutes (the daily close snapshot is
// scheduled with pg_cron in 0026).
import { asService } from '../db.js';

export async function recordIntraday(log = console.log) {
  try {
    await asService((c) => c.query("SELECT service.record_snapshots('intraday', now())"));
  } catch (err) {
    log(`snapshots: ${err.message}`);
  }
}
