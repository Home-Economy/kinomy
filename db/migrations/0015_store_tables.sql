-- 0015 Store: items, sales, NFC cards, QR pay codes.
--
-- A sale is one purchase by one kid: from the kid's phone (channel 'shop') or
-- at a parent's register (channel 'register'). Its lines snapshot each item's
-- name and price, so later edits never change history. Money moves only in
-- the api.* functions of 0016 and 0017.

CREATE TYPE public.store_channel AS ENUM ('shop', 'register');
CREATE TYPE public.store_method AS ENUM ('phone', 'nfc', 'qr', 'request');
CREATE TYPE public.store_sale_status AS ENUM (
  'awaiting_payment',  -- a register request waiting for the kid
  'to_hand_over',      -- paid from the kid's phone, a parent still has to hand it over
  'handed_over',
  'refunded',
  'declined',
  'canceled',
  'expired'
);

CREATE TABLE public.store_items (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id    uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  name         text NOT NULL CHECK (char_length(name) BETWEEN 1 AND 40),
  emoji        text CHECK (char_length(emoji) <= 16),
  photo_path   text,
  price_cents  bigint NOT NULL CHECK (price_cents BETWEEN 1 AND 100000),
  stock        integer CHECK (stock >= 0),           -- NULL = unlimited
  kid_can_buy  boolean NOT NULL DEFAULT true,          -- shown in the kid's phone shop
  sort_order   integer NOT NULL DEFAULT 0,
  archived_at  timestamptz,
  created_by   uuid REFERENCES public.memberships (id) ON DELETE SET NULL,
  created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX store_items_family_idx ON public.store_items (family_id, sort_order) WHERE archived_at IS NULL;

CREATE TABLE public.store_cards (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id         uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  kid_id            uuid NOT NULL REFERENCES public.memberships (id) ON DELETE CASCADE,
  uid_hash          text NOT NULL,   -- sha256(family_id || ':' || UID)
  uid_last4         text NOT NULL,
  per_tap_cap_cents bigint NOT NULL DEFAULT 500 CHECK (per_tap_cap_cents BETWEEN 1 AND 100000),
  frozen            boolean NOT NULL DEFAULT false,
  removed_at        timestamptz,
  created_by        uuid REFERENCES public.memberships (id) ON DELETE SET NULL,
  created_at        timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX store_cards_uid_idx ON public.store_cards (family_id, uid_hash) WHERE removed_at IS NULL;

CREATE TABLE public.store_sales (
  id                    uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  seq                   bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  family_id             uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  kid_id                uuid NOT NULL REFERENCES public.memberships (id) ON DELETE RESTRICT,
  channel               public.store_channel NOT NULL,
  method                public.store_method,
  status                public.store_sale_status NOT NULL,
  total_cents           bigint NOT NULL CHECK (total_cents > 0),
  note                  text CHECK (char_length(note) <= 140),
  transaction_id        uuid REFERENCES public.transactions (id),
  refund_transaction_id uuid REFERENCES public.transactions (id),
  card_id               uuid REFERENCES public.store_cards (id),
  created_by            uuid REFERENCES public.memberships (id) ON DELETE SET NULL,
  created_at            timestamptz NOT NULL DEFAULT now(),
  paid_at               timestamptz,
  handed_over_at        timestamptz,
  refunded_at           timestamptz,
  resolved_at           timestamptz,
  expires_at            timestamptz
);
CREATE INDEX store_sales_family_idx ON public.store_sales (family_id, seq DESC);
CREATE INDEX store_sales_status_idx ON public.store_sales (family_id, status);
CREATE INDEX store_sales_kid_idx ON public.store_sales (kid_id, status);

CREATE TABLE public.store_sale_lines (
  id               bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  sale_id          uuid NOT NULL REFERENCES public.store_sales (id) ON DELETE CASCADE,
  item_id          uuid REFERENCES public.store_items (id) ON DELETE SET NULL,  -- NULL: keypad amount
  name             text NOT NULL,
  emoji            text,
  unit_price_cents bigint NOT NULL CHECK (unit_price_cents > 0),
  quantity         integer NOT NULL CHECK (quantity BETWEEN 1 AND 99)
);
CREATE INDEX store_sale_lines_sale_idx ON public.store_sale_lines (sale_id);

CREATE TABLE public.pay_codes (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id  uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  kid_id     uuid NOT NULL REFERENCES public.memberships (id) ON DELETE CASCADE,
  code_hash  text NOT NULL UNIQUE,  -- sha256 of the code; the code itself is never stored
  expires_at timestamptz NOT NULL,
  used_at    timestamptz,
  voided_at  timestamptz,
  sale_id    uuid REFERENCES public.store_sales (id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX pay_codes_kid_idx ON public.pay_codes (kid_id) WHERE used_at IS NULL AND voided_at IS NULL;

-- Row-level security: read-only for app users; writes only through api.*.
ALTER TABLE public.store_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.store_cards ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.store_sales ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.store_sale_lines ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pay_codes ENABLE ROW LEVEL SECURITY;  -- no policy: never readable directly

CREATE POLICY store_items_family ON public.store_items FOR SELECT TO kinomy_user
  USING (family_id IN (SELECT internal.my_family_ids()));
CREATE POLICY store_cards_parents ON public.store_cards FOR SELECT TO kinomy_user
  USING (internal.is_parent(family_id));
CREATE POLICY store_sales_visible ON public.store_sales FOR SELECT TO kinomy_user
  USING (internal.is_parent(family_id) OR kid_id IN (SELECT internal.my_membership_ids()));
CREATE POLICY store_sale_lines_visible ON public.store_sale_lines FOR SELECT TO kinomy_user
  USING (sale_id IN (SELECT id FROM public.store_sales));  -- store_sales RLS applies

GRANT SELECT ON public.store_items, public.store_cards, public.store_sales, public.store_sale_lines TO kinomy_user;

-- Realtime: the kid and the family's parents hear about every sale change
-- (the register's waiting screen, the kid's pay-code screen, to-hand-over).
CREATE FUNCTION internal.store_sales_notify() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  PERFORM pg_notify('kinomy_events', json_build_object(
    'type', 'store_sale', 'id', NEW.id, 'family_id', NEW.family_id,
    'membership_ids', json_build_array(NEW.kid_id))::text);
  RETURN NULL;
END $$;
CREATE TRIGGER store_sales_notify AFTER INSERT OR UPDATE OF status ON public.store_sales
  FOR EACH ROW EXECUTE FUNCTION internal.store_sales_notify();
