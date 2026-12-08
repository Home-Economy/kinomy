-- Let editors switch to a custom emoji even when it matches the sticker fallback.
DROP FUNCTION api.save_store_item(uuid, uuid, text, text, text, bigint, integer, boolean, integer, text);
CREATE FUNCTION api.save_store_item(
  p_family_id uuid, p_item_id uuid, p_name text, p_emoji text, p_photo_path text,
  p_price_cents bigint, p_stock integer, p_kid_can_buy boolean, p_expected_stock integer DEFAULT NULL,
  p_icon text DEFAULT NULL, p_clear_icon boolean DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  v_name text := internal.clean_name(p_name, 40);
  v_emoji text := nullif(btrim(p_emoji), '');
  v_photo text := nullif(btrim(p_photo_path), '');
  v_icon text := nullif(btrim(p_icon), '');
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
  IF v_icon IS NOT NULL AND v_icon !~ '^[a-z0-9-]{1,32}$' THEN
    PERFORM internal.fail('invalid_input', 'icon');
  END IF;
  -- A photo wins over a sticker.
  IF v_photo IS NOT NULL THEN
    v_icon := NULL;
  END IF;
  IF v_photo IS NOT NULL AND v_photo !~ ('^store/' || p_family_id::text || '/[0-9a-f-]{36}\.jpg$') THEN
    PERFORM internal.fail('invalid_input', 'photo_path');
  END IF;

  IF p_item_id IS NULL THEN
    INSERT INTO store_items (family_id, name, emoji, icon, photo_path, price_cents, stock, kid_can_buy, sort_order, created_by)
    VALUES (p_family_id, v_name, v_emoji, v_icon, v_photo, p_price_cents, p_stock, coalesce(p_kid_can_buy, true),
      coalesce((SELECT max(sort_order) + 1 FROM store_items WHERE family_id = p_family_id), 0), me.id)
    RETURNING id INTO v_id;
  ELSE
    UPDATE store_items SET name = v_name, emoji = v_emoji,
      -- An older client sends no icon. If it kept the emoji and has no photo,
      -- it didn't touch the picture, so the sticker stays.
      icon = CASE WHEN p_clear_icon IS NOT TRUE AND v_icon IS NULL AND v_photo IS NULL AND v_emoji IS NOT DISTINCT FROM emoji
                  THEN icon ELSE v_icon END,
      photo_path = v_photo, price_cents = p_price_cents,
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

GRANT EXECUTE ON FUNCTION
  api.save_store_item(uuid, uuid, text, text, text, bigint, integer, boolean, integer, text, boolean) TO kinomy_user;
