-- 0020 Trading: instruments and prices, orders, positions, watchlists,
-- portfolio snapshots, chart drawings and desk layouts.
--
-- Quantities are numeric(28,8), prices numeric(20,8) dollars per unit, money
-- stays bigint cents. A kid's Investing account holds the cost basis of their
-- long positions plus the margin of their shorts; quantities live in
-- positions. Money moves only in the api.* / service.* functions of 0022-0025.

CREATE TYPE public.instrument_kind AS ENUM ('stock', 'etf', 'crypto');
CREATE TYPE public.order_side AS ENUM ('buy', 'sell', 'short', 'cover');
CREATE TYPE public.order_type AS ENUM ('market', 'limit', 'stop');
CREATE TYPE public.order_status AS ENUM ('open', 'filled', 'canceled', 'expired');

-- Stocks are switched on per family by the operator, with SQL only.
ALTER TABLE public.families ADD COLUMN stocks_enabled boolean NOT NULL DEFAULT false;

-- Per-kid trading controls (parents set them with api.set_trading_controls).
ALTER TABLE public.memberships
  ADD COLUMN trading_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN shorting_enabled boolean NOT NULL DEFAULT false,
  ADD COLUMN investing_cap_pct smallint NOT NULL DEFAULT 50 CHECK (investing_cap_pct BETWEEN 0 AND 100);

-- Market data ----------------------------------------------------------------------------

-- Crypto symbols are Coinbase product ids (BTC-USD), so they never collide
-- with stock tickers.
CREATE TABLE public.instruments (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  symbol        text NOT NULL UNIQUE CHECK (symbol ~ '^[A-Z0-9.\-]{1,20}$'),
  name          text NOT NULL,
  kind          public.instrument_kind NOT NULL,
  exchange      text,
  fractionable  boolean NOT NULL DEFAULT true,
  shortable     boolean NOT NULL DEFAULT false,
  tradable      boolean NOT NULL DEFAULT true,
  feed          text NOT NULL CHECK (feed IN ('alpaca', 'coinbase')),
  vendor_symbol text NOT NULL,
  popular_rank  integer,
  updated_at    timestamptz NOT NULL DEFAULT now(),
  CHECK ((kind = 'crypto') = (feed = 'coinbase'))
);
CREATE INDEX instruments_name_idx ON public.instruments (lower(name) text_pattern_ops);

-- Latest trade per instrument. prev_close is the last price of the previous
-- trading day (set by service.ingest_trades when a new day starts).
CREATE TABLE public.quotes (
  instrument_id uuid PRIMARY KEY REFERENCES public.instruments (id) ON DELETE CASCADE,
  price         numeric(20,8) NOT NULL CHECK (price > 0),
  price_time    timestamptz NOT NULL,
  prev_close    numeric(20,8),
  updated_at    timestamptz NOT NULL DEFAULT now()
);

-- Recent trades, used to price fills at a moment in time. Pruned by run_jobs.
CREATE TABLE public.ticks (
  id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  instrument_id uuid NOT NULL REFERENCES public.instruments (id) ON DELETE CASCADE,
  price         numeric(20,8) NOT NULL CHECK (price > 0),
  size          numeric(28,8),
  trade_time    timestamptz NOT NULL,
  source        text NOT NULL DEFAULT 'stream',
  created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ticks_instrument_time_idx ON public.ticks (instrument_id, trade_time);

-- How far each feed has delivered, in feed time. A market order fills only
-- once its feed has passed the moment it was placed.
CREATE TABLE public.feed_watermarks (
  feed    text PRIMARY KEY CHECK (feed IN ('alpaca', 'coinbase')),
  through timestamptz NOT NULL
);

-- Orders and positions --------------------------------------------------------------------

CREATE TABLE public.orders (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  seq            bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  family_id      uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  membership_id  uuid NOT NULL REFERENCES public.memberships (id) ON DELETE RESTRICT,
  instrument_id  uuid NOT NULL REFERENCES public.instruments (id) ON DELETE RESTRICT,
  side           public.order_side NOT NULL,
  type           public.order_type NOT NULL,
  amount_cents   bigint CHECK (amount_cents > 0),
  quantity       numeric(28,8) CHECK (quantity > 0),
  limit_price    numeric(20,8) CHECK (limit_price > 0),
  stop_price     numeric(20,8) CHECK (stop_price > 0),
  status         public.order_status NOT NULL DEFAULT 'open',
  reserve_cents  bigint NOT NULL CHECK (reserve_cents >= 0),
  placed_at      timestamptz NOT NULL DEFAULT now(),
  expires_at     timestamptz,
  filled_at      timestamptz,
  fill_price     numeric(20,8),
  fill_quantity  numeric(28,8),
  fill_cents     bigint,
  transaction_id uuid REFERENCES public.transactions (id),
  cancel_reason  text,
  closed_at      timestamptz,
  CHECK ((amount_cents IS NULL) <> (quantity IS NULL)),
  CHECK ((type = 'limit') = (limit_price IS NOT NULL)),
  CHECK ((type = 'stop') = (stop_price IS NOT NULL))
);
CREATE INDEX orders_open_idx ON public.orders (instrument_id) WHERE status = 'open';
CREATE INDEX orders_member_idx ON public.orders (membership_id, seq DESC);
CREATE INDEX orders_family_idx ON public.orders (family_id, seq DESC);

-- Negative quantity = short. A row is deleted when the position closes.
-- Long: cost_basis_cents is what the kid paid. Short: entry_value_cents is
-- the sale proceeds held (never credited), margin_cents the kid's own Cash.
CREATE TABLE public.positions (
  membership_id     uuid NOT NULL REFERENCES public.memberships (id) ON DELETE RESTRICT,
  instrument_id     uuid NOT NULL REFERENCES public.instruments (id) ON DELETE RESTRICT,
  family_id         uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  quantity          numeric(28,8) NOT NULL CHECK (quantity <> 0),
  cost_basis_cents  bigint NOT NULL DEFAULT 0 CHECK (cost_basis_cents >= 0),
  entry_value_cents bigint NOT NULL DEFAULT 0 CHECK (entry_value_cents >= 0),
  margin_cents      bigint NOT NULL DEFAULT 0 CHECK (margin_cents >= 0),
  opened_at         timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (membership_id, instrument_id)
);
CREATE INDEX positions_instrument_idx ON public.positions (instrument_id);

CREATE TABLE public.watchlists (
  membership_id uuid NOT NULL REFERENCES public.memberships (id) ON DELETE CASCADE,
  instrument_id uuid NOT NULL REFERENCES public.instruments (id) ON DELETE CASCADE,
  sort_order    integer NOT NULL DEFAULT 0,
  PRIMARY KEY (membership_id, instrument_id)
);

CREATE TABLE public.portfolio_snapshots (
  membership_id  uuid NOT NULL REFERENCES public.memberships (id) ON DELETE CASCADE,
  at             timestamptz NOT NULL,
  kind           text NOT NULL CHECK (kind IN ('intraday', 'daily')),
  value_cents    bigint NOT NULL,
  net_flow_cents bigint NOT NULL DEFAULT 0,
  PRIMARY KEY (membership_id, kind, at)
);

-- Per signed-in user (a Clerk id), not per membership.
CREATE TABLE public.chart_drawings (
  user_id       text NOT NULL,
  instrument_id uuid NOT NULL REFERENCES public.instruments (id) ON DELETE CASCADE,
  drawings      jsonb NOT NULL DEFAULT '[]',
  updated_at    timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, instrument_id)
);

CREATE TABLE public.desk_layouts (
  user_id    text PRIMARY KEY,
  layout     jsonb NOT NULL DEFAULT '{}',
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.splits_applied (
  instrument_id uuid NOT NULL REFERENCES public.instruments (id) ON DELETE CASCADE,
  ex_date       date NOT NULL,
  ratio         numeric NOT NULL CHECK (ratio > 0),
  applied_at    timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (instrument_id, ex_date)
);

-- Row-level security ----------------------------------------------------------------------
ALTER TABLE public.instruments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quotes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ticks ENABLE ROW LEVEL SECURITY;            -- no policy: service only
ALTER TABLE public.feed_watermarks ENABLE ROW LEVEL SECURITY;  -- no policy: service only
ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.positions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.watchlists ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.portfolio_snapshots ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.chart_drawings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.desk_layouts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.splits_applied ENABLE ROW LEVEL SECURITY;   -- no policy: service only

-- Market tables are readable by any signed-in user; whether a family may see
-- stock prices is enforced by the api.* reads and the realtime relay.
CREATE POLICY instruments_read ON public.instruments FOR SELECT TO kinomy_user USING (true);
CREATE POLICY quotes_read ON public.quotes FOR SELECT TO kinomy_user USING (true);

CREATE POLICY orders_visible ON public.orders FOR SELECT TO kinomy_user
  USING (internal.is_parent(family_id) OR membership_id IN (SELECT internal.my_membership_ids()));
CREATE POLICY positions_visible ON public.positions FOR SELECT TO kinomy_user
  USING (internal.is_parent(family_id) OR membership_id IN (SELECT internal.my_membership_ids()));
CREATE POLICY watchlists_visible ON public.watchlists FOR SELECT TO kinomy_user
  USING (membership_id IN (SELECT internal.my_membership_ids())
         OR EXISTS (SELECT 1 FROM public.memberships m
                    WHERE m.id = watchlists.membership_id AND internal.is_parent(m.family_id)));
CREATE POLICY portfolio_snapshots_visible ON public.portfolio_snapshots FOR SELECT TO kinomy_user
  USING (membership_id IN (SELECT internal.my_membership_ids())
         OR EXISTS (SELECT 1 FROM public.memberships m
                    WHERE m.id = portfolio_snapshots.membership_id AND internal.is_parent(m.family_id)));
CREATE POLICY chart_drawings_self ON public.chart_drawings FOR SELECT TO kinomy_user
  USING (user_id = internal.current_sub());
CREATE POLICY desk_layouts_self ON public.desk_layouts FOR SELECT TO kinomy_user
  USING (user_id = internal.current_sub());

GRANT SELECT ON public.instruments, public.quotes, public.orders, public.positions, public.watchlists,
  public.portfolio_snapshots, public.chart_drawings, public.desk_layouts TO kinomy_user;

-- Realtime: the kid and the family's parents hear about every order change.
CREATE FUNCTION internal.orders_notify() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  PERFORM pg_notify('kinomy_events', json_build_object(
    'type', 'order', 'id', NEW.id, 'family_id', NEW.family_id,
    'membership_ids', json_build_array(NEW.membership_id))::text);
  RETURN NULL;
END $$;
CREATE TRIGGER orders_notify AFTER INSERT OR UPDATE OF status ON public.orders
  FOR EACH ROW EXECUTE FUNCTION internal.orders_notify();

-- Investing accounts ---------------------------------------------------------------------

-- Same as 0002, plus Investing for kids.
CREATE OR REPLACE FUNCTION internal.create_member_accounts(p_member public.memberships) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  IF p_member.role = 'kid' THEN
    INSERT INTO accounts (family_id, membership_id, type)
    VALUES (p_member.family_id, p_member.id, 'cash'), (p_member.family_id, p_member.id, 'savings'),
           (p_member.family_id, p_member.id, 'investing');
  END IF;
END $$;

-- Existing kids get one too.
INSERT INTO public.accounts (family_id, membership_id, type)
SELECT m.family_id, m.id, 'investing'
FROM public.memberships m
WHERE m.role = 'kid' AND m.status = 'active'
  AND NOT EXISTS (SELECT 1 FROM public.accounts a WHERE a.membership_id = m.id AND a.type = 'investing');
