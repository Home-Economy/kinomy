// Maps the database's stable error codes to HTTP responses.
// Money functions raise P0001 with a snake_case code as the message, or
// return { ok: false, error } for PIN failures (so the attempt is counted).

const STATUS = {
  not_authenticated: 401,
  wrong_pin: 403,
  not_a_member: 403,
  parent_only: 403,
  kids_only: 403,
  not_payer: 403,
  not_requester: 403,
  not_your_chore: 403,
  not_allowed: 403,
  member_not_found: 404,
  request_not_found: 404,
  chore_not_found: 404,
  account_not_found: 404,
  invite_invalid: 404,
  invalid_name: 400,
  invalid_handle: 400,
  login_code_invalid: 404,
  pin_not_set: 409,
  pin_already_set: 409,
  already_member: 409,
  parent_invite: 409,
  handle_taken: 409,
  invite_used: 410,
  invite_expired: 410,
  login_code_used: 410,
  login_code_expired: 410,
  pin_locked: 423,
  insufficient_funds: 422,
  daily_limit_exceeded: 422,
  wallet_frozen: 422,
  idempotency_key_reused: 422,
  // Store
  not_kid: 403,
  item_not_found: 404,
  sale_not_found: 404,
  card_not_found: 404,
  code_invalid: 404,
  code_used: 410,
  request_expired: 410,
  request_closed: 409,
  sale_not_pending: 409,
  sale_not_paid: 409,
  already_refunded: 409,
  card_in_use: 409,
  out_of_stock: 409,
  price_changed: 409,
  card_frozen: 422,
  over_card_limit: 422,
  // Trading
  kid_only: 403,
  kid_required: 400,
  instrument_not_found: 404,
  order_not_found: 404,
  order_not_open: 409,
  stocks_disabled: 403,
  trading_disabled: 403,
  shorting_disabled: 403,
  not_tradable: 409,
  not_fractionable: 400,
  crypto_long_only: 400,
  invalid_order: 400,
  below_minimum: 400,
  whole_shares_only: 400,
  insufficient_position: 422,
  has_long_position: 409,
  has_short_position: 409,
  over_investing_cap: 422,
};

export class HttpError extends Error {
  constructor(status, code, detail) {
    super(code);
    this.status = status;
    this.code = code;
    this.detail = detail;
  }
}

export function resultStatus(result) {
  if (result && result.ok === false) return STATUS[result.error] || 422;
  return 200;
}

// Sends an api.* result: ok -> 200, { ok: false } -> mapped status.
export function sendResult(res, result) {
  const status = resultStatus(result);
  if (status !== 200) return res.status(status).json(result);
  return res.json(result);
}

export function mapError(err) {
  if (err instanceof HttpError) {
    return { status: err.status, body: { ok: false, error: err.code, detail: err.detail || undefined } };
  }
  if (err?.code === 'P0001') {
    return { status: STATUS[err.message] || 422, body: { ok: false, error: err.message, detail: err.detail || undefined } };
  }
  // Bad input the database rejected (invalid uuid, wrong type, constraint).
  if (/^(22|23)/.test(err?.code || '')) {
    return { status: 400, body: { ok: false, error: 'invalid_input' } };
  }
  if (err?.type === 'entity.too.large') {
    return { status: 413, body: { ok: false, error: 'too_large' } };
  }
  return null;
}

export function errorHandler(err, req, res, _next) {
  const mapped = mapError(err);
  if (mapped) return res.status(mapped.status).json(mapped.body);
  console.error(err);
  return res.status(500).json({ ok: false, error: 'server_error' });
}
