-- 0032 Trading exits, review fixes.
--
-- A split scales the exits waiting on an unfilled entry, like its price
-- (otherwise a loss limit could sit far above the new price and fire at
-- once). And when a position closes, open sells or covers of it are
-- canceled too, so a stale order can't later trade a new position.

-- Same as 0025, plus the entry exits.
CREATE OR REPLACE FUNCTION service.apply_split(p_symbol text, p_ex_date date, p_ratio numeric) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  i instruments;
  pos positions;
  q quotes;
  v_start timestamptz := p_ex_date::timestamp AT TIME ZONE 'America/New_York';
  v_ratio_text text;
  v_n integer := 0;
BEGIN
  SELECT * INTO i FROM instruments WHERE symbol = p_symbol;
  IF NOT FOUND THEN
    PERFORM internal.fail('instrument_not_found');
  END IF;
  IF p_ratio IS NULL OR p_ratio <= 0 OR p_ratio = 1 OR p_ex_date IS NULL THEN
    PERFORM internal.fail('invalid_input', 'ratio');
  END IF;
  INSERT INTO splits_applied (instrument_id, ex_date, ratio) VALUES (i.id, p_ex_date, p_ratio)
  ON CONFLICT DO NOTHING;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', true, 'applied', false);
  END IF;
  v_ratio_text := CASE WHEN p_ratio > 1 THEN trim_scale(p_ratio)::text || '-for-1'
                       ELSE '1-for-' || trim_scale(round(1 / p_ratio, 4))::text END;

  -- Orders before positions (the lock order fills use).
  UPDATE orders SET
    quantity = CASE WHEN quantity IS NOT NULL THEN greatest(trunc(quantity * p_ratio, 8), 0.00000001) END,
    limit_price = round(limit_price / p_ratio, 8),
    stop_price = round(stop_price / p_ratio, 8),
    entry_take_profit = round(entry_take_profit / p_ratio, 8),
    entry_stop_loss = round(entry_stop_loss / p_ratio, 8)
  WHERE id IN (SELECT id FROM orders WHERE instrument_id = i.id AND status = 'open' ORDER BY id FOR UPDATE);

  FOR pos IN SELECT * FROM positions WHERE instrument_id = i.id ORDER BY membership_id FOR UPDATE LOOP
    UPDATE positions
    SET quantity = sign(quantity) * greatest(trunc(abs(quantity) * p_ratio, 8), 0.00000001), updated_at = now()
    WHERE membership_id = pos.membership_id AND instrument_id = i.id
    RETURNING * INTO pos;
    PERFORM internal.notify(pos.family_id, pos.membership_id, 'split', 'Stock split',
      format('%s split %s. You now have %s %s.', i.symbol, v_ratio_text, internal.fmt_qty(abs(pos.quantity)),
             CASE WHEN abs(pos.quantity) = 1 THEN 'share' ELSE 'shares' END),
      jsonb_build_object('symbol', i.symbol, 'ratio', trim_scale(p_ratio)::text));
    v_n := v_n + 1;
  END LOOP;

  DELETE FROM ticks WHERE instrument_id = i.id AND trade_time < v_start;
  SELECT * INTO q FROM quotes WHERE instrument_id = i.id FOR UPDATE;
  IF FOUND THEN
    UPDATE quotes SET
      price = CASE WHEN q.price_time < v_start THEN round(q.price / p_ratio, 8) ELSE q.price END,
      prev_close = CASE WHEN internal.trading_day(i.kind, q.price_time) <= p_ex_date
                        THEN round(q.prev_close / p_ratio, 8) ELSE q.prev_close END,
      updated_at = now()
    WHERE instrument_id = i.id;
  END IF;
  RETURN jsonb_build_object('ok', true, 'applied', true, 'positions', v_n);
END $$;

-- Same as 0030, plus: no position left -> its open sells/covers go too.
CREATE OR REPLACE FUNCTION internal.sync_exits(p_member uuid, p_instrument uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  pos positions;
  o orders;
BEGIN
  SELECT * INTO pos FROM positions WHERE membership_id = p_member AND instrument_id = p_instrument;
  FOR o IN
    SELECT * FROM orders
    WHERE membership_id = p_member AND instrument_id = p_instrument AND status = 'open'
      AND (exit_role IS NOT NULL OR (pos.membership_id IS NULL AND side IN ('sell', 'cover')))
    ORDER BY id
  LOOP
    IF pos.membership_id IS NULL OR (o.side = 'sell') <> (pos.quantity > 0) THEN
      PERFORM internal.close_order(o.id, 'canceled', 'position_closed');
    ELSIF o.quantity <> abs(pos.quantity) THEN
      UPDATE orders SET quantity = abs(pos.quantity) WHERE id = o.id;
    END IF;
  END LOOP;
END $$;
