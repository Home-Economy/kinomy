-- 0038 Store stickers: items and sale lines get an icon, a sticker id from
-- assets/stickers/catalog.json. Only the format is checked here, so adding a
-- sticker never needs a migration; clients fall back to the emoji for ids they
-- don't know. Saving a sticker also saves its emoji, for older clients.

ALTER TABLE store_items ADD COLUMN icon text CHECK (icon ~ '^[a-z0-9-]{1,32}$');
ALTER TABLE store_sale_lines ADD COLUMN icon text CHECK (icon ~ '^[a-z0-9-]{1,32}$');

-- A sale line snapshots its item's sticker, like its name and emoji. Every
-- insert path (shop, register) goes through this, so none of them change.
CREATE FUNCTION internal.sale_line_icon() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  IF NEW.icon IS NULL AND NEW.item_id IS NOT NULL THEN
    SELECT i.icon INTO NEW.icon FROM store_items i WHERE i.id = NEW.item_id;
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER store_sale_lines_icon BEFORE INSERT ON store_sale_lines
  FOR EACH ROW EXECUTE FUNCTION internal.sale_line_icon();

DROP FUNCTION api.save_store_item(uuid, uuid, text, text, text, bigint, integer, boolean, integer);
CREATE FUNCTION api.save_store_item(
  p_family_id uuid, p_item_id uuid, p_name text, p_emoji text, p_photo_path text,
  p_price_cents bigint, p_stock integer, p_kid_can_buy boolean, p_expected_stock integer DEFAULT NULL,
  -- Last and defaulted: an API still running the old code during a deploy, and
  -- positional callers like scripts/seed-demo.js, keep working.
  p_icon text DEFAULT NULL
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
      icon = CASE WHEN v_icon IS NULL AND v_photo IS NULL AND v_emoji IS NOT DISTINCT FROM emoji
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
  api.save_store_item(uuid, uuid, text, text, text, bigint, integer, boolean, integer, text) TO kinomy_user;

CREATE OR REPLACE FUNCTION internal.sale_json(p_sale_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT jsonb_build_object(
    'sale_id', s.id, 'seq', s.seq, 'kid', internal.member_card(s.kid_id),
    'channel', s.channel, 'method', s.method, 'status', s.status,
    'total_cents', s.total_cents, 'note', s.note, 'memo', internal.sale_memo(s.id),
    'lines', coalesce((
      SELECT jsonb_agg(jsonb_build_object('item_id', l.item_id, 'name', l.name, 'emoji', l.emoji, 'icon', l.icon,
               'unit_price_cents', l.unit_price_cents, 'quantity', l.quantity) ORDER BY l.id)
      FROM store_sale_lines l WHERE l.sale_id = s.id), '[]'::jsonb),
    'created_at', s.created_at, 'paid_at', s.paid_at, 'handed_over_at', s.handed_over_at,
    'refunded_at', s.refunded_at, 'expires_at', s.expires_at,
    'card_last4', (SELECT c.uid_last4 FROM store_cards c WHERE c.id = s.card_id))
  FROM store_sales s WHERE s.id = p_sale_id
$$;

CREATE OR REPLACE FUNCTION api.store(p_family_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  v_parent boolean := me.role = 'parent';
BEGIN
  RETURN jsonb_build_object(
    'ok', true,
    'items', coalesce((
      SELECT jsonb_agg(jsonb_build_object('item_id', i.id, 'name', i.name, 'emoji', i.emoji, 'icon', i.icon,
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

-- Items on the old preset emoji get their sticker.
UPDATE store_items SET icon = m.icon
FROM (VALUES ('🍫', 'chocolate'), ('🍬', 'candy'), ('🍦', 'ice-cream'), ('🍕', 'pizza'), ('📺', 'tv'),
             ('🎮', 'video-game'), ('📱', 'phone'), ('🛌', 'sleep-in'), ('🍽️', 'pick-dinner'),
             ('🚗', 'trip'), ('🎬', 'movie'), ('⭐', 'star')) AS m(emoji, icon)
WHERE store_items.emoji = m.emoji AND store_items.photo_path IS NULL AND store_items.archived_at IS NULL;
