// POST /api/rpc/:fn  { ...args }  ->  api.<fn>(p_<arg> => ...)
//
// The apps call the database's api.* functions through this whitelist. All
// rules (membership, roles, PIN, balances, idempotency) are enforced inside
// those functions; this layer only authenticates and forwards.
import { Router } from 'express';
import { callApi, callApiBatch } from '../db.js';
import { HttpError, mapError, resultStatus, sendResult } from '../errors.js';

// Function -> the argument names it accepts (each maps to p_<name>).
export const FUNCTIONS = {
  // Identity and families
  me: [],
  home: ['family_id'],
  activity: ['family_id', 'before_seq', 'limit'],
  chores: ['family_id'],
  notifications: ['family_id', 'before_seq', 'limit'],
  kids: ['family_id'],
  create_family: ['name', 'display_name', 'handle', 'timezone'],
  update_family: ['family_id', 'name', 'timezone', 'savings_rate_bps'],
  create_invite: ['family_id', 'kind'],
  redeem_invite: ['token', 'display_name', 'handle'],
  create_kid_login_code: ['family_id', 'kid_id'],
  // PIN
  set_pin: ['family_id', 'pin'],
  change_pin: ['family_id', 'old_pin', 'new_pin'],
  reset_member_pin: ['family_id', 'membership_id'],
  // Parent controls
  set_frozen: ['family_id', 'membership_id', 'frozen'],
  set_send_limit: ['family_id', 'membership_id', 'limit_cents'],
  // Money
  pay: ['family_id', 'to_membership_id', 'amount_cents', 'memo', 'pin', 'idempotency_key'],
  charge: ['family_id', 'kid_membership_id', 'amount_cents', 'memo', 'pin', 'idempotency_key'],
  request_money: ['family_id', 'from_membership_id', 'amount_cents', 'memo', 'idempotency_key'],
  respond_request: ['family_id', 'request_id', 'accept', 'pin', 'idempotency_key'],
  cancel_request: ['family_id', 'request_id'],
  move_to_savings: ['family_id', 'amount_cents', 'idempotency_key'],
  move_from_savings: ['family_id', 'amount_cents', 'pin', 'idempotency_key'],
  // Chores
  create_chore: ['family_id', 'title', 'price_cents', 'repeat', 'days_of_week', 'assignee_id', 'due_on', 'due_time'],
  archive_chore: ['family_id', 'chore_id'],
  claim_chore: ['family_id', 'occurrence_id'],
  submit_chore: ['family_id', 'occurrence_id', 'photo_path', 'note'],
  send_back_chore: ['family_id', 'occurrence_id', 'note'],
  approve_chore: ['family_id', 'occurrence_id', 'pin', 'idempotency_key'],
  // Allowance
  set_allowance: ['family_id', 'kid_id', 'amount_cents', 'frequency', 'weekday', 'day_of_month'],
  stop_allowance: ['family_id', 'kid_id'],
  // Devices and notifications
  register_device: ['platform', 'push_token'],
  unregister_device: ['push_token'],
  mark_notifications_read: ['family_id', 'up_to'],
  // Store
  store: ['family_id'],
  store_sale: ['family_id', 'sale_id'],
  sales: ['family_id', 'kid_id', 'before_seq', 'limit'],
  save_store_item: ['family_id', 'item_id', 'name', 'emoji', 'icon', 'photo_path', 'price_cents', 'stock', 'kid_can_buy', 'expected_stock', 'clear_icon'],
  reorder_store_items: ['family_id', 'item_ids'],
  archive_store_item: ['family_id', 'item_id'],
  buy_item: ['family_id', 'item_id', 'quantity', 'expected_price_cents', 'pin', 'idempotency_key'],
  mark_handed_over: ['family_id', 'sale_id'],
  refund_sale: ['family_id', 'sale_id', 'pin', 'idempotency_key'],
  create_pay_code: ['family_id', 'pin'],
  pay_code: ['family_id', 'pay_code_id'],
  register_charge_code: ['family_id', 'code', 'item_ids', 'quantities', 'amount_cents', 'note', 'idempotency_key'],
  register_charge_card: ['family_id', 'card_uid', 'item_ids', 'quantities', 'amount_cents', 'note', 'idempotency_key'],
  register_request: ['family_id', 'kid_id', 'item_ids', 'quantities', 'amount_cents', 'note', 'idempotency_key'],
  respond_store_request: ['family_id', 'sale_id', 'accept', 'pin', 'idempotency_key'],
  cancel_store_request: ['family_id', 'sale_id'],
  add_store_card: ['family_id', 'kid_id', 'card_uid', 'per_tap_cap_cents'],
  update_store_card: ['family_id', 'card_id', 'per_tap_cap_cents', 'frozen'],
  remove_store_card: ['family_id', 'card_id'],
  verify_pin: ['family_id', 'pin'],
  // Trading (prices and quantities are decimal strings, money is cents)
  market_status: ['family_id'],
  market_search: ['family_id', 'query'],
  instrument: ['family_id', 'symbol'],
  place_order: ['family_id', 'symbol', 'side', 'type', 'amount_cents', 'quantity', 'limit_price', 'stop_price', 'pin', 'idempotency_key',
    'unlock_token', 'size_pct', 'take_profit_price', 'stop_loss_price'],
  modify_order: ['family_id', 'order_id', 'limit_price', 'stop_price', 'take_profit_price', 'stop_loss_price', 'unlock_token', 'pin'],
  set_position_exits: ['family_id', 'symbol', 'take_profit_price', 'stop_loss_price', 'unlock_token', 'pin'],
  cancel_order: ['family_id', 'order_id'],
  unlock_trading: ['family_id', 'pin'],
  lock_trading: ['family_id', 'unlock_token'],
  orders: ['family_id', 'kid_id', 'status', 'before_seq', 'limit'],
  portfolio: ['family_id'],
  kid_portfolio: ['family_id', 'kid_id'],
  portfolio_history: ['family_id', 'kid_id', 'range'],
  watchlist: ['family_id'],
  set_watchlist: ['family_id', 'symbols'],
  leaderboard: ['family_id', 'period'],
  set_trading_controls: ['family_id', 'kid_id', 'trading_enabled', 'shorting_enabled', 'investing_cap_pct'],
  drawings: ['symbol'],
  save_drawings: ['symbol', 'drawings'],
  desk_layout: [],
  save_desk_layout: ['layout'],
};

// Arguments that carry a JSON document (chart drawings, desk layout), passed
// to Postgres as jsonb and size-checked there too.
const OBJECT_ARGS = new Set(['drawings', 'layout']);
const MAX_OBJECT_BYTES = 64 * 1024;

function isJsonDocument(value) {
  return value !== null && typeof value === 'object' && JSON.stringify(value).length <= MAX_OBJECT_BYTES;
}

const SCALAR = new Set(['string', 'number', 'boolean']);

// Arrays: at most 50 elements, all numbers or all strings (e.g. item ids).
function isFlatArray(value) {
  if (!Array.isArray(value) || value.length > 50) return false;
  return value.every((v) => typeof v === 'number') || value.every((v) => typeof v === 'string' && v.length <= 64);
}

// Read-only functions that may run inside BEGIN READ ONLY and POST /api/rpc/batch.
// (store_sale is intentionally omitted because it expires pending sales via UPDATE.)
export const READ_ONLY_FUNCTIONS = new Set([
  'me', 'home', 'activity', 'chores', 'notifications', 'kids',
  'store', 'sales', 'pay_code',
  'market_status', 'market_search', 'instrument', 'orders',
  'portfolio', 'kid_portfolio', 'portfolio_history', 'watchlist',
  'leaderboard', 'drawings', 'desk_layout',
]);

// `me` is batchable (the batch path retries without READ ONLY), but it creates the
// caller's users row on first sight, so a single call must not run READ ONLY.
const WRITES_USER_ROW = new Set(['me']);

const MAX_BATCH_CALLS = 12;

function validateRpcArgs(fn, rawBody) {
  const allowed = Object.hasOwn(FUNCTIONS, fn) ? FUNCTIONS[fn] : null;
  if (!allowed) throw new HttpError(404, 'unknown_function', fn);
  const body = rawBody && typeof rawBody === 'object' && !Array.isArray(rawBody) ? rawBody : {};

  // Every accepted argument is passed; omitted ones are null.
  const args = Object.fromEntries(allowed.map((k) => [k, null]));
  for (const [key, value] of Object.entries(body)) {
    if (!allowed.includes(key)) throw new HttpError(400, 'unknown_argument', key);
    if (OBJECT_ARGS.has(key)) {
      if (value !== null && !isJsonDocument(value)) throw new HttpError(400, 'invalid_input', key);
      args[key] = value === null ? null : JSON.stringify(value);
      continue;
    }
    const ok = value === null || SCALAR.has(typeof value) || isFlatArray(value);
    if (!ok) throw new HttpError(400, 'invalid_input', key);
    args[key] = value;
  }
  return args;
}

export const rpcRouter = Router();

// POST /api/rpc/batch  { calls: [{ fn, args }, ...] }
// Runs multiple read-only RPCs in one HTTP request and one READ ONLY DB
// transaction, cutting startup and tab-switch round trips dramatically.
rpcRouter.post('/rpc/batch', async (req, res, next) => {
  try {
    const rawCalls = req.body?.calls;
    if (!Array.isArray(rawCalls) || rawCalls.length === 0 || rawCalls.length > MAX_BATCH_CALLS) {
      throw new HttpError(400, 'invalid_input', 'calls');
    }
    const calls = rawCalls.map((item) => {
      if (!item || typeof item !== 'object' || typeof item.fn !== 'string') {
        throw new HttpError(400, 'invalid_input', 'call');
      }
      if (!READ_ONLY_FUNCTIONS.has(item.fn)) {
        throw new HttpError(400, 'batch_read_only', item.fn);
      }
      return { fn: item.fn, args: validateRpcArgs(item.fn, item.args) };
    });

    const settled = await callApiBatch(req.userId, calls);
    const results = settled.map((entry) => {
      if (entry.ok) {
        const status = resultStatus(entry.result);
        if (status !== 200) {
          return { ok: false, status, data: entry.result };
        }
        return { ok: true, status: 200, data: entry.result };
      }
      const mapped = mapError(entry.error);
      if (mapped) return { ok: false, status: mapped.status, data: mapped.body };
      console.error(entry.error);
      return { ok: false, status: 500, data: { ok: false, error: 'server_error' } };
    });

    res.json({ ok: true, results });
  } catch (err) {
    next(err);
  }
});

rpcRouter.post('/rpc/:fn', async (req, res, next) => {
  try {
    const fn = req.params.fn;
    const args = validateRpcArgs(fn, req.body);
    const result = await callApi(req.userId, fn, args, {
      readOnly: READ_ONLY_FUNCTIONS.has(fn) && !WRITES_USER_ROW.has(fn),
    });
    sendResult(res, result);
  } catch (err) {
    next(err);
  }
});
