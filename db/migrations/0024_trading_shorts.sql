-- 0024 Trading: shorts, covers and automatic margin calls (real-broker style).
--
-- Opening a short of q at p holds the sale proceeds on the position (entry
-- value, never credited to Cash) and moves 50% of them from the kid's Cash
-- to Investing as margin: covered 150%. When (entry + margin) / cost to buy
-- back falls below 120%, the short is bought back automatically. The kid
-- never loses more than the margin; past it the treasury absorbs the rest.

CREATE FUNCTION internal.coverage_ratio(p public.positions, p_price numeric) RETURNS numeric
LANGUAGE sql IMMUTABLE AS $$
  SELECT (p.entry_value_cents + p.margin_cents)::numeric
         / nullif(internal.cost_cents(abs(p.quantity), p_price), 0)
$$;

-- Buys back q of a short at p and updates the position. The margin share
-- returns to Cash with the P&L: a gain comes from the treasury, a loss goes
-- to it out of the margin. If the loss is larger than the margin the kid
-- gets nothing back and the treasury absorbs the excess.
CREATE FUNCTION internal.close_short(
  pos public.positions, q numeric, p numeric, p_kind public.txn_kind, p_order_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_symbol text := (SELECT symbol FROM instruments WHERE id = pos.instrument_id);
  v_full boolean := q = abs(pos.quantity);
  v_entry bigint := CASE WHEN v_full THEN pos.entry_value_cents
                         ELSE floor(pos.entry_value_cents * q / abs(pos.quantity))::bigint END;
  v_margin bigint := CASE WHEN v_full THEN pos.margin_cents
                          ELSE floor(pos.margin_cents * q / abs(pos.quantity))::bigint END;
  v_cost bigint := internal.cost_cents(q, p);
  v_pnl bigint := v_entry - v_cost;
  v_back bigint := v_margin + v_pnl;
  v_accounts uuid[] := '{}';
  v_amounts bigint[] := '{}';
  v_txn uuid;
BEGIN
  IF v_margin <> 0 THEN
    v_accounts := v_accounts || internal.account_id(pos.membership_id, 'investing');
    v_amounts := v_amounts || -v_margin;
  END IF;
  IF v_back >= 0 THEN
    IF v_back <> 0 THEN
      v_accounts := v_accounts || internal.account_id(pos.membership_id, 'cash');
      v_amounts := v_amounts || v_back;
    END IF;
    IF v_pnl <> 0 THEN
      v_accounts := v_accounts || internal.treasury_id(pos.family_id);
      v_amounts := v_amounts || -v_pnl;
    END IF;
  ELSIF v_margin <> 0 THEN
    v_accounts := v_accounts || internal.treasury_id(pos.family_id);
    v_amounts := v_amounts || v_margin;
  END IF;
  IF coalesce(array_length(v_accounts, 1), 0) >= 2 THEN
    v_txn := internal.post_transaction(pos.family_id, p_kind, pos.membership_id, v_symbol, v_accounts, v_amounts,
      jsonb_build_object('order_id', p_order_id, 'symbol', v_symbol, 'side', 'cover',
                         'quantity', internal.dec(q), 'price', internal.dec(p), 'pnl_cents', v_pnl));
  END IF;

  IF v_full THEN
    DELETE FROM positions WHERE membership_id = pos.membership_id AND instrument_id = pos.instrument_id;
  ELSE
    UPDATE positions SET quantity = quantity + q, entry_value_cents = entry_value_cents - v_entry,
      margin_cents = margin_cents - v_margin, updated_at = now()
    WHERE membership_id = pos.membership_id AND instrument_id = pos.instrument_id;
  END IF;
  RETURN jsonb_build_object('transaction_id', v_txn, 'quantity', q, 'cents', v_cost,
    'back_cents', greatest(v_back, 0), 'lost_cents', v_margin - greatest(v_back, 0), 'pnl_cents', v_pnl,
    'text', format('covered %s %s at %s', internal.fmt_qty(q), v_symbol, internal.fmt_price(p)));
END $$;

CREATE OR REPLACE FUNCTION internal.fill_short(o public.orders, i public.instruments, p numeric) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  pos positions;
  q numeric := o.quantity;
  v_entry bigint := internal.proceeds_cents(o.quantity, p);
  v_margin bigint := ceil(internal.proceeds_cents(o.quantity, p) / 2.0)::bigint;
  v_txn uuid;
BEGIN
  SELECT * INTO pos FROM positions WHERE membership_id = o.membership_id AND instrument_id = o.instrument_id FOR UPDATE;
  IF pos.quantity > 0 THEN
    RETURN jsonb_build_object('cancel', 'has_long_position');
  END IF;
  IF v_margin > 0 THEN
    BEGIN
      v_txn := internal.post_transaction(o.family_id, 'short_open', o.membership_id, i.symbol,
        ARRAY[internal.account_id(o.membership_id, 'cash'), internal.account_id(o.membership_id, 'investing')],
        ARRAY[-v_margin, v_margin],
        jsonb_build_object('order_id', o.id, 'symbol', i.symbol, 'side', 'short',
                           'quantity', internal.dec(q), 'price', internal.dec(p), 'entry_cents', v_entry));
    EXCEPTION WHEN raise_exception THEN
      IF SQLERRM = 'insufficient_funds' THEN
        RETURN jsonb_build_object('cancel', 'insufficient_funds');
      END IF;
      RAISE;
    END;
  END IF;

  INSERT INTO positions (membership_id, instrument_id, family_id, quantity, entry_value_cents, margin_cents)
  VALUES (o.membership_id, o.instrument_id, o.family_id, -q, v_entry, v_margin)
  ON CONFLICT (membership_id, instrument_id) DO UPDATE
    SET quantity = positions.quantity + excluded.quantity,
        entry_value_cents = positions.entry_value_cents + excluded.entry_value_cents,
        margin_cents = positions.margin_cents + excluded.margin_cents,
        updated_at = now();

  RETURN jsonb_build_object('transaction_id', v_txn, 'quantity', q, 'cents', v_entry,
    'text', format('shorted %s %s at %s (%s margin)', internal.fmt_qty(q), i.symbol, internal.fmt_price(p),
                   internal.fmt_cents(v_margin)));
END $$;

CREATE OR REPLACE FUNCTION internal.fill_cover(o public.orders, i public.instruments, p numeric) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE pos positions;
BEGIN
  SELECT * INTO pos FROM positions WHERE membership_id = o.membership_id AND instrument_id = o.instrument_id FOR UPDATE;
  IF NOT FOUND OR pos.quantity >= 0 OR o.quantity > abs(pos.quantity) THEN
    RETURN jsonb_build_object('cancel', 'insufficient_position');
  END IF;
  RETURN internal.close_short(pos, o.quantity, p, 'short_cover', o.id);
END $$;

-- Buys back every short on the instrument whose coverage fell below 120% at
-- the latest price. Locks the kid's open cover orders first, then the
-- position (the order -> position order fills use), and cancels those
-- orders. Returns how many shorts were bought back.
CREATE OR REPLACE FUNCTION internal.margin_check(p_instrument_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_price numeric := internal.last_price(p_instrument_id);
  v_symbol text := (SELECT symbol FROM instruments WHERE id = p_instrument_id);
  v_member uuid;
  v_order uuid;
  pos positions;
  kid memberships;
  r jsonb;
  v_n integer := 0;
BEGIN
  IF v_price IS NULL THEN
    RETURN 0;
  END IF;
  FOR v_member IN
    SELECT p.membership_id FROM positions p
    WHERE p.instrument_id = p_instrument_id AND p.quantity < 0 AND internal.coverage_ratio(p, v_price) < 1.2
  LOOP
    BEGIN
      PERFORM 1 FROM orders
      WHERE membership_id = v_member AND instrument_id = p_instrument_id AND side = 'cover' AND status = 'open'
      ORDER BY id FOR UPDATE;
      SELECT * INTO pos FROM positions WHERE membership_id = v_member AND instrument_id = p_instrument_id FOR UPDATE;
      -- Re-check under the lock: a cover may have closed it meanwhile.
      CONTINUE WHEN NOT FOUND OR pos.quantity >= 0 OR internal.coverage_ratio(pos, v_price) >= 1.2;

      r := internal.close_short(pos, abs(pos.quantity), v_price, 'margin_call', NULL);
      FOR v_order IN
        SELECT id FROM orders
        WHERE membership_id = v_member AND instrument_id = p_instrument_id AND side = 'cover' AND status = 'open'
      LOOP
        PERFORM internal.close_order(v_order, 'canceled', 'margin_call');
      END LOOP;

      SELECT * INTO kid FROM memberships WHERE id = v_member;
      PERFORM internal.notify(pos.family_id, v_member, 'margin_call', 'Short bought back',
        format('%s rose past your short''s limit, so it was bought back. You lost %s.',
               v_symbol, internal.fmt_cents((r ->> 'lost_cents')::bigint)),
        jsonb_build_object('transaction_id', r ->> 'transaction_id', 'symbol', v_symbol));
      PERFORM internal.notify_parents(pos.family_id, 'kid_margin_call', 'Short bought back',
        format('%s''s %s short was bought back at %s. They lost %s.', kid.display_name, v_symbol,
               internal.fmt_price(v_price), internal.fmt_cents((r ->> 'lost_cents')::bigint)),
        jsonb_build_object('membership_id', v_member, 'symbol', v_symbol));
      v_n := v_n + 1;
    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING 'margin call % on % failed: %', v_member, v_symbol, SQLERRM;
    END;
  END LOOP;
  RETURN v_n;
END $$;
