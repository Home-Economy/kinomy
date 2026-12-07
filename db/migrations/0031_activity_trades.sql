-- 0031 Activity: trades read as moves between the kid's own accounts.
--
-- A trade posts Cash <-> Investing, and on a sell or cover the treasury takes
-- or pays the difference (the profit or loss). 0007 derived direction from the
-- viewer's net change, which for a trade is only that profit or loss, so a
-- sale showed "+$5.00" or "-$5.00" depending on a few cents of gain while the
-- amount was the gross. Now, for trade kinds:
--   amount_cents  what moved into or out of the kid's Cash
--   direction     'internal' for the kid (like Cash <-> Savings), 'other' for parents
--   pnl_cents     profit (+) or loss (-) the treasury settled; 0 when there was none
-- Other kinds are unchanged, and pnl_cents is null for them.

CREATE OR REPLACE FUNCTION api.activity(p_family_id uuid, p_before_seq bigint DEFAULT NULL, p_limit integer DEFAULT 30) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  v_mine uuid[];
  v_treasury uuid := internal.treasury_id(p_family_id);
BEGIN
  v_mine := CASE WHEN me.role = 'parent' THEN ARRAY[v_treasury]
                 ELSE ARRAY(SELECT id FROM accounts WHERE membership_id = me.id) END;

  RETURN jsonb_build_object('ok', true, 'items', coalesce((
    SELECT jsonb_agg(item ORDER BY seq DESC) FROM (
      SELECT t.seq, jsonb_build_object(
        'transaction_id', t.id,
        'seq', t.seq,
        'kind', t.kind,
        'created_at', t.created_at,
        'memo', t.memo,
        'amount_cents', CASE WHEN tr.is_trade THEN abs(coalesce(amt.cash, 0)) ELSE amt.gross END,
        'pnl_cents', CASE WHEN tr.is_trade THEN -coalesce(amt.treasury, 0) END,
        'direction', CASE WHEN tr.is_trade THEN (CASE WHEN me.role = 'parent' THEN 'other' ELSE 'internal' END)
                          WHEN amt.mine > 0 THEN 'in' WHEN amt.mine < 0 THEN 'out'
                          WHEN amt.touches_mine THEN 'internal' ELSE 'other' END,
        'from', internal.member_card(coalesce(
           (SELECT a.membership_id FROM entries e JOIN accounts a ON a.id = e.account_id
            WHERE e.transaction_id = t.id AND e.amount_cents < 0 AND a.membership_id IS NOT NULL LIMIT 1),
           CASE WHEN amt.treasury < 0 THEN
             (SELECT id FROM memberships WHERE id = t.initiated_by AND role = 'parent') END)),
        'to', internal.member_card(coalesce(
           (SELECT a.membership_id FROM entries e JOIN accounts a ON a.id = e.account_id
            WHERE e.transaction_id = t.id AND e.amount_cents > 0 AND a.membership_id IS NOT NULL LIMIT 1),
           CASE WHEN amt.treasury > 0 THEN coalesce(
             (t.metadata ->> 'to_membership_id')::uuid,
             (SELECT id FROM memberships WHERE id = t.initiated_by AND role = 'parent')) END))
      ) AS item
      FROM transactions t
      CROSS JOIN LATERAL (
        SELECT t.kind::text IN ('trade_buy', 'trade_sell', 'short_open', 'short_cover', 'margin_call', 'position_closeout') AS is_trade
      ) tr
      CROSS JOIN LATERAL (
        SELECT sum(e.amount_cents) FILTER (WHERE e.account_id = ANY (v_mine)) AS mine,
               bool_or(e.account_id = ANY (v_mine)) AS touches_mine,
               sum(e.amount_cents) FILTER (WHERE e.amount_cents > 0) AS gross,
               sum(e.amount_cents) FILTER (WHERE e.account_id = v_treasury) AS treasury,
               sum(e.amount_cents) FILTER (WHERE a.type = 'cash') AS cash
        FROM entries e JOIN accounts a ON a.id = e.account_id
        WHERE e.transaction_id = t.id) amt
      WHERE t.family_id = p_family_id
        AND (p_before_seq IS NULL OR t.seq < p_before_seq)
        AND (me.role = 'parent' OR amt.touches_mine)
      ORDER BY t.seq DESC
      LIMIT least(greatest(coalesce(p_limit, 30), 1), 100)
    ) x), '[]'::jsonb));
END $$;
