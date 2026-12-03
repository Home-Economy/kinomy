-- 0016 Store: items, the store screen, phone purchases, hand-over, refunds,
-- sales history. Same pattern as 0004: who -> validate -> PIN -> idempotency
-- -> lock, check, post, notify -> result.

-- Helpers -----------------------------------------------------------------------

-- "Candy bar ×2, Screen time", at most 140 characters.
CREATE FUNCTION internal.sale_memo(p_sale_id uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT CASE WHEN char_length(v) > 140 THEN left(v, 139) || '…' ELSE v END
  FROM (SELECT string_agg(l.name || CASE WHEN l.quantity > 1 THEN ' ×' || l.quantity ELSE '' END, ', ' ORDER BY l.id) AS v
        FROM store_sale_lines l WHERE l.sale_id = p_sale_id) x
$$;

-- One sale as the apps see it.
CREATE FUNCTION internal.sale_json(p_sale_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT jsonb_build_object(
    'sale_id', s.id, 'seq', s.seq, 'kid', internal.member_card(s.kid_id),
    'channel', s.channel, 'method', s.method, 'status', s.status,
    'total_cents', s.total_cents, 'note', s.note, 'memo', internal.sale_memo(s.id),
    'lines', coalesce((
      SELECT jsonb_agg(jsonb_build_object('item_id', l.item_id, 'name', l.name, 'emoji', l.emoji,
               'unit_price_cents', l.unit_price_cents, 'quantity', l.quantity) ORDER BY l.id)
      FROM store_sale_lines l WHERE l.sale_id = s.id), '[]'::jsonb),
    'created_at', s.created_at, 'paid_at', s.paid_at, 'handed_over_at', s.handed_over_at,
    'refunded_at', s.refunded_at, 'expires_at', s.expires_at,
    'card_last4', (SELECT c.uid_last4 FROM store_cards c WHERE c.id = s.card_id))
  FROM store_sales s WHERE s.id = p_sale_id
$$;

-- A parent-visible or own sale, or sale_not_found.
CREATE FUNCTION internal.get_sale(p_family_id uuid, p_sale_id uuid, p_me public.memberships, p_lock boolean DEFAULT false)
RETURNS public.store_sales
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE s store_sales;
BEGIN
  IF p_lock THEN
    SELECT * INTO s FROM store_sales WHERE id = p_sale_id AND family_id = p_family_id FOR UPDATE;
  ELSE
    SELECT * INTO s FROM store_sales WHERE id = p_sale_id AND family_id = p_family_id;
  END IF;
  IF NOT FOUND OR (p_me.role <> 'parent' AND s.kid_id <> p_me.id) THEN
    PERFORM internal.fail('sale_not_found');
  END IF;
  RETURN s;
END $$;

-- Takes the sale's items out of stock. Locks the item rows in id order, so
-- two sales racing for the last one queue up and the second gets out_of_stock.
CREATE FUNCTION internal.take_stock(p_sale_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE r record;
BEGIN
  FOR r IN
    SELECT i.id, i.name, i.stock, i.archived_at, l.qty
    FROM (SELECT item_id, sum(quantity)::integer AS qty FROM store_sale_lines
          WHERE sale_id = p_sale_id AND item_id IS NOT NULL GROUP BY item_id) l
    JOIN store_items i ON i.id = l.item_id
    ORDER BY i.id
    FOR UPDATE OF i
  LOOP
    IF r.archived_at IS NOT NULL THEN
      PERFORM internal.fail('item_not_found', r.name);
    END IF;
    IF r.stock IS NOT NULL THEN
      IF r.stock < r.qty THEN
        PERFORM internal.fail('out_of_stock', format('%s: %s left', r.name, r.stock));
      END IF;
      UPDATE store_items SET stock = stock - r.qty WHERE id = r.id;
    END IF;
  END LOOP;
END $$;

-- Charges a sale: kid Cash -> treasury, stock taken, sale marked paid.
-- Returns the transaction id. insufficient_funds comes from post_transaction.
CREATE FUNCTION internal.complete_sale(p_sale_id uuid, p_method public.store_method, p_status public.store_sale_status)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE s store_sales; kid memberships; v_txn uuid;
BEGIN
  SELECT * INTO s FROM store_sales WHERE id = p_sale_id;
  SELECT * INTO kid FROM memberships WHERE id = s.kid_id;
  IF kid.status <> 'active' THEN
    PERFORM internal.fail('member_not_found');
  END IF;
  IF kid.frozen THEN
    PERFORM internal.fail('wallet_frozen');
  END IF;
  PERFORM internal.take_stock(s.id);
  v_txn := internal.post_transaction(s.family_id, 'store_purchase', coalesce(s.created_by, s.kid_id),
    coalesce(internal.sale_memo(s.id), 'Store'),
    ARRAY[internal.account_id(kid.id, 'cash'), internal.treasury_id(s.family_id)],
    ARRAY[-s.total_cents, s.total_cents],
    jsonb_build_object('sale_id', s.id));
  UPDATE store_sales SET
    transaction_id = v_txn, method = p_method, status = p_status, paid_at = now(), resolved_at = now(),
    handed_over_at = CASE WHEN p_status = 'handed_over' THEN now() END
  WHERE id = s.id;
  RETURN v_txn;
END $$;

-- Items ---------------------------------------------------------------------------

-- Creates (p_item_id NULL) or replaces an item. p_stock NULL = unlimited.
CREATE FUNCTION api.save_store_item(
  p_family_id uuid, p_item_id uuid, p_name text, p_emoji text, p_photo_path text,
  p_price_cents bigint, p_stock integer, p_kid_can_buy boolean
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  v_name text := internal.clean_name(p_name, 40);
  v_emoji text := nullif(btrim(p_emoji), '');
  v_photo text := nullif(btrim(p_photo_path), '');
  v_id uuid;
BEGIN
  IF p_price_cents IS NULL OR p_price_cents NOT BETWEEN 1 AND 100000 THEN
    PERFORM internal.fail('invalid_amount', 'Prices are $0.01 to $1,000.');
  END IF;
  IF p_stock IS NOT NULL AND p_stock NOT BETWEEN 0 AND 100000 THEN
    PERFORM internal.fail('invalid_input', 'stock');
  END IF;
  IF char_length(v_emoji) > 16 THEN
    PERFORM internal.fail('invalid_input', 'emoji');
  END IF;
  IF v_photo IS NOT NULL AND v_photo !~ ('^store/' || p_family_id::text || '/[0-9a-f-]{36}\.jpg$') THEN
    PERFORM internal.fail('invalid_input', 'photo_path');
  END IF;

  IF p_item_id IS NULL THEN
    INSERT INTO store_items (family_id, name, emoji, photo_path, price_cents, stock, kid_can_buy, sort_order, created_by)
    VALUES (p_family_id, v_name, v_emoji, v_photo, p_price_cents, p_stock, coalesce(p_kid_can_buy, true),
      coalesce((SELECT max(sort_order) + 1 FROM store_items WHERE family_id = p_family_id), 0), me.id)
    RETURNING id INTO v_id;
  ELSE
    UPDATE store_items SET name = v_name, emoji = v_emoji, photo_path = v_photo, price_cents = p_price_cents,
      stock = p_stock, kid_can_buy = coalesce(p_kid_can_buy, kid_can_buy)
    WHERE id = p_item_id AND family_id = p_family_id AND archived_at IS NULL
    RETURNING id INTO v_id;
    IF v_id IS NULL THEN
      PERFORM internal.fail('item_not_found');
    END IF;
  END IF;
  RETURN jsonb_build_object('ok', true, 'item_id', v_id);
END $$;

-- Sets the display order to the given order of item ids.
CREATE FUNCTION api.reorder_store_items(p_family_id uuid, p_item_ids uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE me memberships := internal.require_parent(p_family_id);
BEGIN
  IF p_item_ids IS NULL OR EXISTS (
    SELECT 1 FROM unnest(p_item_ids) x
    WHERE NOT EXISTS (SELECT 1 FROM store_items WHERE id = x AND family_id = p_family_id)) THEN
    PERFORM internal.fail('item_not_found');
  END IF;
  UPDATE store_items i SET sort_order = o.pos
  FROM unnest(p_item_ids) WITH ORDINALITY AS o(id, pos)
  WHERE i.id = o.id AND i.family_id = p_family_id;
  RETURN jsonb_build_object('ok', true);
END $$;

CREATE FUNCTION api.archive_store_item(p_family_id uuid, p_item_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE me memberships := internal.require_parent(p_family_id);
BEGIN
  UPDATE store_items SET archived_at = now()
  WHERE id = p_item_id AND family_id = p_family_id AND archived_at IS NULL;
  IF NOT FOUND THEN
    PERFORM internal.fail('item_not_found');
  END IF;
  RETURN jsonb_build_object('ok', true);
END $$;

-- Reads -----------------------------------------------------------------------------

-- The store screen. Kids: phone-buyable items and their recent orders.
-- Parents: all items, the to-hand-over list and the family's cards.
CREATE FUNCTION api.store(p_family_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  v_parent boolean := me.role = 'parent';
BEGIN
  RETURN jsonb_build_object(
    'ok', true,
    'items', coalesce((
      SELECT jsonb_agg(jsonb_build_object('item_id', i.id, 'name', i.name, 'emoji', i.emoji,
               'photo_path', i.photo_path, 'price_cents', i.price_cents, 'stock', i.stock,
               'kid_can_buy', i.kid_can_buy, 'sort_order', i.sort_order) ORDER BY i.sort_order, i.created_at)
      FROM store_items i
      WHERE i.family_id = p_family_id AND i.archived_at IS NULL AND (v_parent OR i.kid_can_buy)), '[]'::jsonb),
    'has_cards', EXISTS (
      SELECT 1 FROM store_cards c JOIN memberships m ON m.id = c.kid_id
      WHERE c.family_id = p_family_id AND c.removed_at IS NULL AND m.status = 'active'),
    'to_hand_over', CASE WHEN v_parent THEN coalesce((
      SELECT jsonb_agg(internal.sale_json(s.id) ORDER BY s.seq)
      FROM store_sales s WHERE s.family_id = p_family_id AND s.status = 'to_hand_over'), '[]'::jsonb)
      ELSE '[]'::jsonb END,
    'my_orders', CASE WHEN v_parent THEN '[]'::jsonb ELSE coalesce((
      SELECT jsonb_agg(internal.sale_json(x.id) ORDER BY x.seq DESC)
      FROM (SELECT s.id, s.seq FROM store_sales s
            WHERE s.kid_id = me.id AND s.status IN ('to_hand_over', 'handed_over', 'refunded')
            ORDER BY s.seq DESC LIMIT 20) x), '[]'::jsonb) END,
    'cards', CASE WHEN v_parent THEN coalesce((
      SELECT jsonb_agg(jsonb_build_object('card_id', c.id, 'kid', internal.member_card(c.kid_id),
               'uid_last4', c.uid_last4, 'per_tap_cap_cents', c.per_tap_cap_cents, 'frozen', c.frozen)
             ORDER BY m.display_name, c.created_at)
      FROM store_cards c JOIN memberships m ON m.id = c.kid_id
      WHERE c.family_id = p_family_id AND c.removed_at IS NULL AND m.status = 'active'), '[]'::jsonb)
      ELSE '[]'::jsonb END);
END $$;

CREATE FUNCTION api.store_sale(p_family_id uuid, p_sale_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  s store_sales := internal.get_sale(p_family_id, p_sale_id, me);
BEGIN
  RETURN jsonb_build_object('ok', true, 'sale', internal.sale_json(s.id));
END $$;

-- Paid sales, newest first, for parents. Page with p_before_seq.
CREATE FUNCTION api.sales(p_family_id uuid, p_kid_id uuid, p_before_seq bigint, p_limit integer) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  v_limit integer := least(greatest(coalesce(p_limit, 30), 1), 100);
BEGIN
  RETURN jsonb_build_object(
    'ok', true,
    'items', coalesce((
      SELECT jsonb_agg(internal.sale_json(x.id) ORDER BY x.seq DESC)
      FROM (SELECT s.id, s.seq FROM store_sales s
            WHERE s.family_id = p_family_id
              AND s.status IN ('to_hand_over', 'handed_over', 'refunded')
              AND (p_kid_id IS NULL OR s.kid_id = p_kid_id)
              AND (p_before_seq IS NULL OR s.seq < p_before_seq)
            ORDER BY s.seq DESC LIMIT v_limit) x), '[]'::jsonb),
    'today_cents', (
      SELECT coalesce(sum(s.total_cents), 0) FROM store_sales s
      WHERE s.family_id = p_family_id AND s.status IN ('to_hand_over', 'handed_over')
        AND (p_kid_id IS NULL OR s.kid_id = p_kid_id)
        AND s.paid_at >= internal.family_day_start(p_family_id)));
END $$;

-- Money -------------------------------------------------------------------------------

-- A kid buys an item from their phone: charged now, a parent hands it over.
CREATE FUNCTION api.buy_item(
  p_family_id uuid, p_item_id uuid, p_quantity integer, p_expected_price_cents bigint,
  p_pin text, p_idempotency_key text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  i store_items;
  v_err jsonb;
  v_prev jsonb;
  v_sale uuid;
  v_memo text;
BEGIN
  IF me.role <> 'kid' THEN
    PERFORM internal.fail('not_kid');
  END IF;
  IF p_quantity IS NULL OR p_quantity NOT BETWEEN 1 AND 10 THEN
    PERFORM internal.fail('invalid_input', 'quantity');
  END IF;
  v_err := internal.verify_pin(me.id, p_pin);
  IF v_err IS NOT NULL THEN
    RETURN v_err;
  END IF;
  v_prev := internal.idem_begin(me.id::text, p_idempotency_key,
    internal.fingerprint('buy_item', p_family_id::text, p_item_id::text, p_quantity::text, p_expected_price_cents::text));
  IF v_prev IS NOT NULL THEN
    RETURN v_prev;
  END IF;

  SELECT * INTO i FROM store_items
  WHERE id = p_item_id AND family_id = p_family_id AND archived_at IS NULL AND kid_can_buy
  FOR UPDATE;
  IF NOT FOUND THEN
    PERFORM internal.fail('item_not_found');
  END IF;
  IF i.price_cents IS DISTINCT FROM p_expected_price_cents THEN
    PERFORM internal.fail('price_changed');
  END IF;

  INSERT INTO store_sales (family_id, kid_id, channel, status, total_cents, created_by)
  VALUES (p_family_id, me.id, 'shop', 'to_hand_over', i.price_cents * p_quantity, me.id)
  RETURNING id INTO v_sale;
  INSERT INTO store_sale_lines (sale_id, item_id, name, emoji, unit_price_cents, quantity)
  VALUES (v_sale, i.id, i.name, i.emoji, i.price_cents, p_quantity);
  PERFORM internal.complete_sale(v_sale, 'phone', 'to_hand_over');

  v_memo := internal.sale_memo(v_sale);
  PERFORM internal.notify_parents(p_family_id, 'store_order', 'New store order',
    format('%s bought %s. Hand it over.', me.display_name, v_memo), jsonb_build_object('sale_id', v_sale));
  PERFORM internal.notify(p_family_id, me.id, 'store_receipt', 'You bought something',
    format('%s for %s. A parent will hand it over.', v_memo, internal.fmt_cents(i.price_cents * p_quantity)),
    jsonb_build_object('sale_id', v_sale));

  RETURN internal.idem_finish(me.id::text, p_idempotency_key,
    jsonb_build_object('ok', true, 'sale', internal.sale_json(v_sale)));
END $$;

CREATE FUNCTION api.mark_handed_over(p_family_id uuid, p_sale_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  s store_sales := internal.get_sale(p_family_id, p_sale_id, me, true);
BEGIN
  IF s.status <> 'to_hand_over' THEN
    PERFORM internal.fail('sale_not_pending');
  END IF;
  UPDATE store_sales SET status = 'handed_over', handed_over_at = now() WHERE id = s.id;
  RETURN jsonb_build_object('ok', true, 'sale', internal.sale_json(s.id));
END $$;

-- Full refund by a parent: money back to the kid, stock back on the shelf.
CREATE FUNCTION api.refund_sale(p_family_id uuid, p_sale_id uuid, p_pin text, p_idempotency_key text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  s store_sales;
  v_err jsonb;
  v_prev jsonb;
  v_txn uuid;
  r record;
BEGIN
  v_err := internal.verify_pin(me.id, p_pin);
  IF v_err IS NOT NULL THEN
    RETURN v_err;
  END IF;
  v_prev := internal.idem_begin(me.id::text, p_idempotency_key,
    internal.fingerprint('refund_sale', p_family_id::text, p_sale_id::text));
  IF v_prev IS NOT NULL THEN
    RETURN v_prev;
  END IF;

  s := internal.get_sale(p_family_id, p_sale_id, me, true);
  IF s.status = 'refunded' THEN
    PERFORM internal.fail('already_refunded');
  ELSIF s.status NOT IN ('to_hand_over', 'handed_over') THEN
    PERFORM internal.fail('sale_not_paid');
  END IF;

  v_txn := internal.post_transaction(p_family_id, 'store_refund', me.id,
    'Refund: ' || coalesce(internal.sale_memo(s.id), 'Store'),
    ARRAY[internal.treasury_id(p_family_id), internal.account_id(s.kid_id, 'cash')],
    ARRAY[-s.total_cents, s.total_cents],
    jsonb_build_object('sale_id', s.id, 'to_membership_id', s.kid_id));

  FOR r IN
    SELECT i.id, l.qty
    FROM (SELECT item_id, sum(quantity)::integer AS qty FROM store_sale_lines
          WHERE sale_id = s.id AND item_id IS NOT NULL GROUP BY item_id) l
    JOIN store_items i ON i.id = l.item_id
    WHERE i.stock IS NOT NULL
    ORDER BY i.id
    FOR UPDATE OF i
  LOOP
    UPDATE store_items SET stock = stock + r.qty WHERE id = r.id;
  END LOOP;

  UPDATE store_sales SET status = 'refunded', refunded_at = now(), refund_transaction_id = v_txn WHERE id = s.id;

  PERFORM internal.notify(p_family_id, s.kid_id, 'store_refund', 'Refund',
    format('%s refunded %s for %s', me.display_name, internal.fmt_cents(s.total_cents), internal.sale_memo(s.id)),
    jsonb_build_object('sale_id', s.id, 'transaction_id', v_txn));

  RETURN internal.idem_finish(me.id::text, p_idempotency_key,
    jsonb_build_object('ok', true, 'sale', internal.sale_json(s.id)));
END $$;

GRANT EXECUTE ON FUNCTION
  api.save_store_item(uuid, uuid, text, text, text, bigint, integer, boolean),
  api.reorder_store_items(uuid, uuid[]),
  api.archive_store_item(uuid, uuid),
  api.store(uuid),
  api.store_sale(uuid, uuid),
  api.sales(uuid, uuid, bigint, integer),
  api.buy_item(uuid, uuid, integer, bigint, text, text),
  api.mark_handed_over(uuid, uuid),
  api.refund_sale(uuid, uuid, text, text) TO kinomy_user;
