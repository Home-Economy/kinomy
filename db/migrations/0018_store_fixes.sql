-- 0018 Store fixes from review.
--  - Item changes emit a 'store_item' realtime event, so open registers and
--    shops reload instead of failing every charge with price_changed.
--  - save_store_item keeps the current stock unless the parent changed it
--    (p_expected_stock = what the editor showed).
--  - store_sale expires an overdue request when read, so a waiting register
--    learns about it without waiting for the 15-minute job.
--  - A paid store request sends the kid a receipt, like QR and NFC.

CREATE FUNCTION internal.notify_store_changed(p_family_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  PERFORM pg_notify('kinomy_events', json_build_object(
    'type', 'store_item', 'id', p_family_id, 'family_id', p_family_id)::text);
END $$;

DROP FUNCTION api.save_store_item(uuid, uuid, text, text, text, bigint, integer, boolean);
CREATE FUNCTION api.save_store_item(
  p_family_id uuid, p_item_id uuid, p_name text, p_emoji text, p_photo_path text,
  p_price_cents bigint, p_stock integer, p_kid_can_buy boolean, p_expected_stock integer DEFAULT NULL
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
      -- Stock changes only if the parent changed it: a sale since the editor
      -- opened must not be undone by saving a new price.
      stock = CASE WHEN p_stock IS NOT DISTINCT FROM p_expected_stock THEN stock ELSE p_stock END,
      kid_can_buy = coalesce(p_kid_can_buy, kid_can_buy)
    WHERE id = p_item_id AND family_id = p_family_id AND archived_at IS NULL
    RETURNING id INTO v_id;
    IF v_id IS NULL THEN
      PERFORM internal.fail('item_not_found');
    END IF;
  END IF;
  PERFORM internal.notify_store_changed(p_family_id);
  RETURN jsonb_build_object('ok', true, 'item_id', v_id);
END $$;


CREATE OR REPLACE FUNCTION api.archive_store_item(p_family_id uuid, p_item_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE me memberships := internal.require_parent(p_family_id);
BEGIN
  UPDATE store_items SET archived_at = now()
  WHERE id = p_item_id AND family_id = p_family_id AND archived_at IS NULL;
  IF NOT FOUND THEN
    PERFORM internal.fail('item_not_found');
  END IF;
  PERFORM internal.notify_store_changed(p_family_id);
  RETURN jsonb_build_object('ok', true);
END $$;

CREATE OR REPLACE FUNCTION api.reorder_store_items(p_family_id uuid, p_item_ids uuid[]) RETURNS jsonb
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
  PERFORM internal.notify_store_changed(p_family_id);
  RETURN jsonb_build_object('ok', true);
END $$;

-- Now VOLATILE: an overdue request is marked expired when read.
CREATE OR REPLACE FUNCTION api.store_sale(p_family_id uuid, p_sale_id uuid) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  s store_sales := internal.get_sale(p_family_id, p_sale_id, me);
BEGIN
  IF s.status = 'awaiting_payment' AND s.expires_at <= now() THEN
    UPDATE store_sales SET status = 'expired', resolved_at = now()
    WHERE id = s.id AND status = 'awaiting_payment';
  END IF;
  RETURN jsonb_build_object('ok', true, 'sale', internal.sale_json(s.id));
END $$;

-- Same as 0017, plus a receipt for the kid.
CREATE OR REPLACE FUNCTION api.respond_store_request(
  p_family_id uuid, p_sale_id uuid, p_accept boolean, p_pin text, p_idempotency_key text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  s store_sales;
  v_err jsonb;
  v_prev jsonb;
BEGIN
  IF p_accept IS NULL THEN
    PERFORM internal.fail('invalid_input', 'accept');
  END IF;
  IF p_accept THEN
    v_err := internal.verify_pin(me.id, p_pin);
    IF v_err IS NOT NULL THEN
      RETURN v_err;
    END IF;
    v_prev := internal.idem_begin(me.id::text, p_idempotency_key,
      internal.fingerprint('respond_store_request', p_family_id::text, p_sale_id::text));
    IF v_prev IS NOT NULL THEN
      RETURN v_prev;
    END IF;
  END IF;

  s := internal.get_sale(p_family_id, p_sale_id, me, true);
  IF s.kid_id <> me.id OR s.channel <> 'register' THEN
    PERFORM internal.fail('sale_not_found');
  END IF;
  IF s.status <> 'awaiting_payment' THEN
    PERFORM internal.fail('request_closed');
  END IF;
  IF s.expires_at <= now() THEN
    -- Returned, not raised, so the expiry sticks.
    UPDATE store_sales SET status = 'expired', resolved_at = now() WHERE id = s.id;
    v_err := jsonb_build_object('ok', false, 'error', 'request_expired');
    RETURN CASE WHEN p_accept THEN internal.idem_finish(me.id::text, p_idempotency_key, v_err) ELSE v_err END;
  END IF;

  IF NOT p_accept THEN
    UPDATE store_sales SET status = 'declined', resolved_at = now() WHERE id = s.id;
    RETURN jsonb_build_object('ok', true, 'sale', internal.sale_json(s.id));
  END IF;

  PERFORM internal.complete_sale(s.id, 'request', 'handed_over');
  PERFORM internal.notify_register_receipt(s.id);
  RETURN internal.idem_finish(me.id::text, p_idempotency_key,
    jsonb_build_object('ok', true, 'sale', internal.sale_json(s.id)));
END $$;

GRANT EXECUTE ON FUNCTION
  api.save_store_item(uuid, uuid, text, text, text, bigint, integer, boolean, integer) TO kinomy_user;
