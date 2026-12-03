-- 0009 api.home: one call for the home screen.

CREATE FUNCTION api.home(p_family_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  f families;
  v_week_start timestamptz;
  v_balances jsonb;
BEGIN
  SELECT * INTO f FROM families WHERE id = p_family_id;
  v_week_start := date_trunc('week', now() AT TIME ZONE f.timezone) AT TIME ZONE f.timezone;

  IF me.role = 'kid' THEN
    v_balances := jsonb_build_object(
      'cash_cents', (SELECT balance_cents FROM accounts WHERE membership_id = me.id AND type = 'cash'),
      'savings_cents', (SELECT balance_cents FROM accounts WHERE membership_id = me.id AND type = 'savings'),
      -- Net money in/out since the start of the local week (Monday);
      -- moves between Cash and Savings don't count.
      'week_change_cents', (
        SELECT coalesce(sum(e.amount_cents), 0)
        FROM entries e JOIN accounts a ON a.id = e.account_id JOIN transactions t ON t.id = e.transaction_id
        WHERE a.membership_id = me.id AND e.created_at >= v_week_start
          AND t.kind NOT IN ('savings_deposit', 'savings_withdrawal')),
      'interest_accrued_this_month', (
        SELECT coalesce(sum(ia.amount), 0) FROM interest_accruals ia
        WHERE ia.account_id = internal.account_id(me.id, 'savings')
          AND ia.accrual_date >= date_trunc('month', now() AT TIME ZONE f.timezone)::date),
      'treasury_cents', NULL);
  ELSE
    v_balances := jsonb_build_object(
      'cash_cents', NULL, 'savings_cents', NULL, 'week_change_cents', NULL,
      'treasury_cents', (SELECT balance_cents FROM accounts WHERE family_id = p_family_id AND type = 'treasury'));
  END IF;

  RETURN jsonb_build_object(
    'ok', true,
    'family', jsonb_build_object('id', f.id, 'name', f.name, 'timezone', f.timezone, 'savings_rate_bps', f.savings_rate_bps),
    'me', jsonb_build_object(
      'membership_id', me.id, 'role', me.role, 'handle', me.handle, 'display_name', me.display_name,
      'frozen', me.frozen, 'daily_send_limit_cents', me.daily_send_limit_cents,
      'sent_today_cents', CASE WHEN me.role = 'kid' THEN internal.sent_today_cents(me) END,
      'has_pin', EXISTS (SELECT 1 FROM member_pins WHERE membership_id = me.id)),
    'balances', v_balances,
    'members', coalesce((
      SELECT jsonb_agg(internal.member_card(m.id) ORDER BY m.role, m.display_name)
      FROM memberships m WHERE m.family_id = p_family_id AND m.status = 'active'), '[]'::jsonb),
    'requests_incoming', coalesce((
      SELECT jsonb_agg(jsonb_build_object('request_id', r.id, 'from', internal.member_card(r.requester_id),
               'amount_cents', r.amount_cents, 'memo', r.memo, 'created_at', r.created_at) ORDER BY r.created_at DESC)
      FROM money_requests r WHERE r.payer_id = me.id AND r.status = 'pending'), '[]'::jsonb),
    'requests_outgoing', coalesce((
      SELECT jsonb_agg(jsonb_build_object('request_id', r.id, 'to', internal.member_card(r.payer_id),
               'amount_cents', r.amount_cents, 'memo', r.memo, 'created_at', r.created_at) ORDER BY r.created_at DESC)
      FROM money_requests r WHERE r.requester_id = me.id AND r.status = 'pending'), '[]'::jsonb),
    'unread_notifications', (SELECT count(*) FROM notifications WHERE recipient_id = me.id AND read_at IS NULL));
END $$;

GRANT EXECUTE ON FUNCTION api.home(uuid) TO kinomy_user;
