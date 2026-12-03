// POST /api/rpc/:fn  { ...args }  ->  api.<fn>(p_<arg> => ...)
//
// The apps call the database's api.* functions through this whitelist. All
// rules (membership, roles, PIN, balances, idempotency) are enforced inside
// those functions; this layer only authenticates and forwards.
import { Router } from 'express';
import { callApi } from '../db.js';
import { HttpError, sendResult } from '../errors.js';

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
};

const SCALAR = new Set(['string', 'number', 'boolean']);

export const rpcRouter = Router();

rpcRouter.post('/rpc/:fn', async (req, res, next) => {
  try {
    const allowed = Object.hasOwn(FUNCTIONS, req.params.fn) ? FUNCTIONS[req.params.fn] : null;
    if (!allowed) throw new HttpError(404, 'unknown_function');
    const body = req.body && typeof req.body === 'object' && !Array.isArray(req.body) ? req.body : {};

    // Every accepted argument is passed; omitted ones are null.
    const args = Object.fromEntries(allowed.map((k) => [k, null]));
    for (const [key, value] of Object.entries(body)) {
      if (!allowed.includes(key)) throw new HttpError(400, 'unknown_argument', key);
      const ok = value === null || SCALAR.has(typeof value)
        || (Array.isArray(value) && value.every((v) => typeof v === 'number'));
      if (!ok) throw new HttpError(400, 'invalid_input', key);
      args[key] = value;
    }

    sendResult(res, await callApi(req.userId, req.params.fn, args));
  } catch (err) {
    next(err);
  }
});
