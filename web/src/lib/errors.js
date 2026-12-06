// Human messages for the server's stable error codes (same as the iOS app).
const MESSAGES = {
  insufficient_funds: 'Not enough money for that.',
  wallet_frozen: 'Your wallet is frozen. Ask a parent.',
  pin_locked: 'Too many wrong PINs. Try again in 15 minutes.',
  pin_not_set: 'Set a PIN first.',
  handle_taken: 'That handle is taken in this family.',
  invalid_handle: 'Handles are 3–20 letters, numbers or underscores.',
  invite_expired: 'That code expired. Ask for a new one.',
  invite_used: 'That code was already used.',
  invite_invalid: "That code isn't valid.",
  already_member: "You're already in this family.",
  already_claimed: 'Someone already claimed that chore.',
  not_a_member: "You're not in this family.",
  parent_only: 'Only parents can do that.',
  kids_only: 'Only kids can do that.',
  request_not_pending: 'That request was already handled.',
  invalid_amount: 'Enter an amount.',
  memo_too_long: 'Notes can be up to 140 characters.',
  cannot_pay_self: "You can't pay yourself.",
  invalid_recipient: "Parents share the family bank, so they can't pay each other.",
  not_authenticated: 'Please sign in again.',
  rate_limited: 'Slow down a little and try again.',
  network: "Can't reach kinomy. Check your connection.",
  login_code_invalid: "That sign-in code isn't valid. Ask a parent for a new one.",
  login_code_used: 'That sign-in code was already used. Ask a parent for a new one.',
  login_code_expired: 'That sign-in code expired. Ask a parent for a new one.',
  login_create_failed: "Couldn't create your account. Try again in a moment.",
  parent_invite: "That code is for a parent. Create your account first, then you'll join.",
  invalid_name: 'Enter your name (up to 40 characters).',
  login_failed: "Couldn't sign in. Try again.",
  invalid_password: 'Passwords are 8 to 128 characters.',
  unsupported_image: 'Use a JPEG, PNG or WebP photo.',
  too_large: 'That file is too big.',
  invalid_input: "Something in that form isn't right.",
  // Store
  not_kid: 'Only kids can buy from the store.',
  item_not_found: "That item isn't in the store anymore.",
  price_changed: 'The price just changed. Take another look.',
  code_invalid: 'That pay code expired. Ask for a new one.',
  code_used: 'That pay code was already used.',
  card_not_found: "This card isn't set up.",
  card_frozen: 'This card is frozen.',
  card_in_use: 'That card is already set up.',
  request_closed: 'This request is closed.',
  request_expired: 'This request expired.',
  sale_not_found: "Couldn't find that sale.",
  sale_not_pending: 'That order was already handled.',
  sale_not_paid: "That sale wasn't paid.",
  already_refunded: 'Already refunded.',
  photo_required: 'Pick a photo.',
  idempotency_key_reused: 'That may have already gone through. Check before trying again.',
  // Trading
  trading_disabled: 'Trading is turned off for you.',
  stocks_disabled: "Stocks aren't available in this family yet.",
  shorting_disabled: 'Shorting is turned off for you.',
  over_investing_cap: "That's over your investing limit.",
  below_minimum: 'The minimum is $1.',
  whole_shares_only: 'Shorts are whole shares only.',
  insufficient_position: "You don't have that many shares.",
  has_long_position: 'Sell your shares before shorting.',
  has_short_position: 'Cover your short before buying.',
  crypto_long_only: "Crypto can't be shorted.",
  not_tradable: "This can't be traded right now.",
  not_fractionable: 'This one trades in whole shares.',
  order_not_open: 'That order is already closed.',
  order_not_found: "Couldn't find that order.",
  invalid_order: 'Check the order details.',
  instrument_not_found: "Couldn't find that stock or coin.",
  kid_only: 'Only kids can trade.',
  invalid_exit: 'Auto-sell has to be above the price and the loss limit below it (the other way round for a short).',
  order_not_modifiable: "That order can't be changed.",
  unlock_expired: 'Your trading unlock ran out. Enter your PIN again.',
  market_data_unavailable: "Charts aren't available right now.",
};

export class ApiError extends Error {
  constructor(status, body = {}) {
    super(body.error || 'server_error');
    this.status = status;
    this.code = body.error || 'server_error';
    this.detail = body.detail;
    this.attemptsLeft = body.attempts_left;
  }

  get isPinError() {
    return ['wrong_pin', 'pin_locked', 'pin_not_set'].includes(this.code);
  }
}

export function errorMessage(err) {
  if (!err) return null;
  if (typeof err === 'string') return err;
  const code = err.code;
  if (code === 'wrong_pin') {
    const n = err.attemptsLeft;
    return n == null ? 'Wrong PIN.' : `Wrong PIN. ${n} ${n === 1 ? 'try' : 'tries'} left.`;
  }
  if (code === 'daily_limit_exceeded') return `That's over the daily sending limit${err.detail ? ` (${err.detail})` : ''}.`;
  if (code === 'out_of_stock') return `Sold out${err.detail ? ` (${err.detail})` : ''}.`;
  if (code === 'over_card_limit') return err.detail || "That's over this card's limit.";
  if (code === 'password_rejected') return err.detail || 'Clerk rejected that password.';
  return MESSAGES[code] || err.detail || err.errors?.[0]?.longMessage || err.errors?.[0]?.message || 'Something went wrong.';
}
