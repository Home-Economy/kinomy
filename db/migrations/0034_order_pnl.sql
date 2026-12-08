-- 0034 Trading: realized profit on closing orders.
--
-- A filled sell or cover now records what the deal made: pnl_cents (proceeds
-- minus the cost basis that left, or entry value minus the cost to buy back)
-- and pnl_basis_cents (that basis or entry value), so the app can show
-- "you made $X (+Y%)" when a deal closes. Buys and shorts leave them null.

ALTER TABLE public.orders
  ADD COLUMN pnl_cents bigint,
  ADD COLUMN pnl_basis_cents bigint;

CREATE OR REPLACE FUNCTION internal.post_sell(
  pos public.positions, q numeric, p numeric, p_kind public.txn_kind, p_order_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_symbol text := (SELECT symbol FROM instruments WHERE id = pos.instrument_id);
  v_proceeds bigint := internal.proceeds_cents(q, p);
  v_basis bigint := CASE WHEN q = pos.quantity THEN pos.cost_basis_cents
                         ELSE floor(pos.cost_basis_cents * q / pos.quantity)::bigint END;
  v_accounts uuid[] := '{}';
  v_amounts bigint[] := '{}';
  v_txn uuid;
BEGIN
  IF v_basis <> 0 THEN
    v_accounts := v_accounts || internal.account_id(pos.membership_id, 'investing');
    v_amounts := v_amounts || -v_basis;
  END IF;
  IF v_proceeds <> 0 THEN
    v_accounts := v_accounts || internal.account_id(pos.membership_id, 'cash');
    v_amounts := v_amounts || v_proceeds;
  END IF;
  IF v_proceeds <> v_basis THEN
    v_accounts := v_accounts || internal.treasury_id(pos.family_id);
    v_amounts := v_amounts || (v_basis - v_proceeds);
  END IF;
  IF coalesce(array_length(v_accounts, 1), 0) >= 2 THEN
    v_txn := internal.post_transaction(pos.family_id, p_kind, pos.membership_id, v_symbol, v_accounts, v_amounts,
      jsonb_build_object('order_id', p_order_id, 'symbol', v_symbol, 'side', 'sell',
                         'quantity', internal.dec(q), 'price', internal.dec(p)));
  END IF;

  IF q = pos.quantity THEN
    DELETE FROM positions WHERE membership_id = pos.membership_id AND instrument_id = pos.instrument_id;
  ELSE
    UPDATE positions SET quantity = quantity - q, cost_basis_cents = cost_basis_cents - v_basis, updated_at = now()
    WHERE membership_id = pos.membership_id AND instrument_id = pos.instrument_id;
  END IF;
  RETURN jsonb_build_object('transaction_id', v_txn, 'quantity', q, 'cents', v_proceeds,
    'pnl_cents', v_proceeds - v_basis, 'basis_cents', v_basis,
    'text', format('sold %s %s for %s', internal.fmt_qty(q), v_symbol, internal.fmt_cents(v_proceeds)));
END $$;

-- close_short already returns pnl_cents; add the entry value it is measured against.
CREATE OR REPLACE FUNCTION internal.fill_cover(o public.orders, i public.instruments, p numeric) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  pos positions;
  v_entry bigint;
BEGIN
  SELECT * INTO pos FROM positions WHERE membership_id = o.membership_id AND instrument_id = o.instrument_id FOR UPDATE;
  IF NOT FOUND OR pos.quantity >= 0 OR o.quantity > abs(pos.quantity) THEN
    RETURN jsonb_build_object('cancel', 'insufficient_position');
  END IF;
  v_entry := CASE WHEN o.quantity = abs(pos.quantity) THEN pos.entry_value_cents
                  ELSE floor(pos.entry_value_cents * o.quantity / abs(pos.quantity))::bigint END;
  RETURN internal.close_short(pos, o.quantity, p, 'short_cover', o.id) || jsonb_build_object('basis_cents', v_entry);
END $$;

-- Same as 0030, plus the deal's profit.
CREATE OR REPLACE FUNCTION internal.try_fill(p_order_id uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  o orders;
  i instruments;
  kid memberships;
  fp record;
  r jsonb;
  v_text text;
  v_id uuid;
BEGIN
  SELECT * INTO o FROM orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN 'not_found';
  END IF;
  IF o.status <> 'open' THEN
    RETURN o.status::text;
  END IF;
  SELECT * INTO fp FROM internal.fill_price(o);
  IF NOT FOUND THEN
    RETURN 'waiting';
  END IF;
  -- Lock order: this order, then the member's exits on it, then the position.
  PERFORM 1 FROM orders
  WHERE membership_id = o.membership_id AND instrument_id = o.instrument_id
    AND exit_role IS NOT NULL AND status = 'open'
  ORDER BY id FOR UPDATE;
  SELECT * INTO i FROM instruments WHERE id = o.instrument_id;
  SELECT * INTO kid FROM memberships WHERE id = o.membership_id;

  r := CASE o.side
    WHEN 'buy' THEN internal.fill_buy(o, i, fp.price)
    WHEN 'sell' THEN internal.fill_sell(o, i, fp.price)
    WHEN 'short' THEN internal.fill_short(o, i, fp.price)
    ELSE internal.fill_cover(o, i, fp.price) END;

  IF r ? 'cancel' THEN
    PERFORM internal.close_order(o.id, 'canceled', r ->> 'cancel');
    PERFORM internal.notify(o.family_id, o.membership_id, 'order_canceled', 'Order canceled',
      format('Your order for %s was canceled because %s.', i.symbol, internal.cancel_reason_text(r ->> 'cancel')),
      jsonb_build_object('order_id', o.id));
    RETURN 'canceled';
  END IF;

  UPDATE orders SET status = 'filled', filled_at = now(), closed_at = now(), reserve_cents = 0,
    fill_price = fp.price, fill_quantity = (r ->> 'quantity')::numeric, fill_cents = (r ->> 'cents')::bigint,
    transaction_id = (r ->> 'transaction_id')::uuid,
    pnl_cents = (r ->> 'pnl_cents')::bigint, pnl_basis_cents = (r ->> 'basis_cents')::bigint
  WHERE id = o.id
  RETURNING * INTO o;
  PERFORM internal.orders_signal(o, 'filled');

  IF o.exit_role IS NOT NULL THEN
    FOR v_id IN
      SELECT id FROM orders WHERE oco_group = o.oco_group AND id <> o.id AND status = 'open' ORDER BY id
    LOOP
      PERFORM internal.close_order(v_id, 'canceled', 'oco');
    END LOOP;
  END IF;
  IF o.entry_take_profit IS NOT NULL OR o.entry_stop_loss IS NOT NULL THEN
    PERFORM internal.set_exits(o.membership_id, o.instrument_id, o.entry_take_profit, o.entry_stop_loss);
  END IF;
  PERFORM internal.sync_exits(o.membership_id, o.instrument_id);

  v_text := r ->> 'text';
  PERFORM internal.notify(o.family_id, o.membership_id, 'order_filled',
    CASE o.exit_role WHEN 'take_profit' THEN 'Auto-sell hit' WHEN 'stop_loss' THEN 'Loss limit hit' ELSE 'Order filled' END,
    upper(left(v_text, 1)) || substr(v_text, 2),
    jsonb_build_object('order_id', o.id, 'transaction_id', o.transaction_id));
  PERFORM internal.notify_parents(o.family_id, 'kid_order_filled', 'Trade',
    format('%s %s', kid.display_name, v_text),
    jsonb_build_object('order_id', o.id, 'membership_id', o.membership_id));
  RETURN 'filled';
END $$;

-- Same as 0031, plus the deal's profit.
CREATE OR REPLACE FUNCTION internal.order_json(o public.orders) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT jsonb_build_object(
    'id', o.id, 'seq', o.seq, 'membership_id', o.membership_id,
    'symbol', i.symbol, 'name', i.name, 'kind', i.kind,
    'side', o.side, 'type', o.type,
    'amount_cents', o.amount_cents, 'quantity', internal.dec(o.quantity),
    'limit_price', internal.dec(o.limit_price), 'stop_price', internal.dec(o.stop_price),
    'status', o.status, 'reserve_cents', o.reserve_cents,
    'placed_at', o.placed_at, 'expires_at', o.expires_at, 'filled_at', o.filled_at,
    'fill_price', internal.dec(o.fill_price), 'fill_quantity', internal.dec(o.fill_quantity),
    'fill_cents', o.fill_cents, 'transaction_id', o.transaction_id, 'cancel_reason', o.cancel_reason,
    'exit_role', o.exit_role, 'oco_group', o.oco_group,
    'take_profit_price', internal.dec(o.entry_take_profit), 'stop_loss_price', internal.dec(o.entry_stop_loss),
    'pnl_cents', o.pnl_cents, 'pnl_basis_cents', o.pnl_basis_cents)
  FROM instruments i WHERE i.id = o.instrument_id
$$;
