-- 0021 Trading helpers: rounding, prices, buying power, portfolio value and
-- the investing cap.
--
-- Rounding: a buy's cost rounds up to the cent, a sale's proceeds round down,
-- and dollar orders truncate their quantity to 8 decimal places, so no one
-- can farm rounding.

CREATE FUNCTION internal.cost_cents(p_qty numeric, p_price numeric) RETURNS bigint
LANGUAGE sql IMMUTABLE AS $$ SELECT ceil(p_qty * p_price * 100)::bigint $$;

CREATE FUNCTION internal.proceeds_cents(p_qty numeric, p_price numeric) RETURNS bigint
LANGUAGE sql IMMUTABLE AS $$ SELECT floor(p_qty * p_price * 100)::bigint $$;

CREATE FUNCTION internal.qty_for_cents(p_cents bigint, p_price numeric) RETURNS numeric
LANGUAGE sql IMMUTABLE AS $$ SELECT trunc(p_cents / 100.0 / p_price, 8) $$;

-- Rounds a quantity up to 8 decimal places (dollar sells).
CREATE FUNCTION internal.ceil8(p_qty numeric) RETURNS numeric
LANGUAGE sql IMMUTABLE AS $$ SELECT ceil(p_qty * 100000000) / 100000000 $$;

-- Decimal text for the API: no float, no trailing zeros.
CREATE FUNCTION internal.dec(p numeric) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT trim_scale(p)::text $$;

-- "$231.40", or more places for coins under a dollar.
CREATE FUNCTION internal.fmt_price(p numeric) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT '$' || CASE WHEN p >= 1 THEN to_char(round(p, 2), 'FM999,999,999,990.00')
                     ELSE trim_scale(round(p, 6))::text END
$$;

CREATE FUNCTION internal.fmt_qty(p numeric) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT trim_scale(p)::text $$;

CREATE FUNCTION internal.last_price(p_instrument_id uuid) RETURNS numeric
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT price FROM quotes WHERE instrument_id = p_instrument_id
$$;

-- What an order holds back from buying power while it is open (bookkeeping,
-- not a ledger move). Market and stop buys assume the price may rise 5%.
CREATE FUNCTION internal.reserve_for(
  p_side public.order_side, p_type public.order_type, p_amount_cents bigint, p_qty numeric,
  p_limit numeric, p_ref_price numeric
) RETURNS bigint
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE
    WHEN p_side = 'buy' AND p_amount_cents IS NOT NULL THEN p_amount_cents
    WHEN p_side = 'buy' THEN internal.cost_cents(p_qty, coalesce(p_limit, p_ref_price * 1.05))
    WHEN p_side = 'short' THEN ceil(internal.cost_cents(p_qty, coalesce(p_limit, p_ref_price * 1.05)) / 2.0)::bigint
    ELSE 0::bigint END
$$;

CREATE FUNCTION internal.buying_power_cents(p_member uuid) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT coalesce((SELECT balance_cents FROM accounts WHERE membership_id = p_member AND type = 'cash'), 0)
       - coalesce((SELECT sum(reserve_cents) FROM orders WHERE membership_id = p_member AND status = 'open'), 0)::bigint
$$;

-- A position's price for valuing it: the last trade, or (with no quote yet)
-- its own average price, so it is worth what was paid.
CREATE FUNCTION internal.mark_price(p public.positions) RETURNS numeric
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT coalesce(internal.last_price(p.instrument_id),
                  CASE WHEN p.quantity > 0 THEN p.cost_basis_cents / 100.0 / p.quantity
                       ELSE p.entry_value_cents / 100.0 / abs(p.quantity) END)
$$;

CREATE FUNCTION internal.long_value_cents(p_member uuid) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT coalesce(sum(internal.proceeds_cents(p.quantity, internal.mark_price(p))), 0)::bigint
  FROM positions p WHERE p.membership_id = p_member AND p.quantity > 0
$$;

CREATE FUNCTION internal.short_margin_cents(p_member uuid) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT coalesce(sum(margin_cents), 0)::bigint FROM positions WHERE membership_id = p_member AND quantity < 0
$$;

-- Unrealized gain (+) or loss (-) of a member's shorts.
CREATE FUNCTION internal.short_pnl_cents(p_member uuid) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT coalesce(sum(p.entry_value_cents - internal.cost_cents(abs(p.quantity), internal.mark_price(p))), 0)::bigint
  FROM positions p WHERE p.membership_id = p_member AND p.quantity < 0
$$;

-- What the positions are worth to the kid now. A short is worth its margin
-- plus its P&L, never less than zero (the treasury absorbs the rest).
CREATE FUNCTION internal.portfolio_value_cents(p_member uuid) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT internal.long_value_cents(p_member) + coalesce((
    SELECT sum(greatest(p.margin_cents + p.entry_value_cents
                        - internal.cost_cents(abs(p.quantity), internal.mark_price(p)), 0))
    FROM positions p WHERE p.membership_id = p_member AND p.quantity < 0), 0)::bigint
$$;

-- What counts against the investing cap.
CREATE FUNCTION internal.invested_cents(p_member uuid) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT internal.long_value_cents(p_member) + internal.short_margin_cents(p_member)
       + coalesce((SELECT sum(reserve_cents) FROM orders WHERE membership_id = p_member AND status = 'open'), 0)::bigint
$$;

-- The cap is a % of the kid's total money: Cash + Savings + Investing at
-- market value (long value + short margin).
CREATE FUNCTION internal.cap_cents(p_member public.memberships) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT floor((
    coalesce((SELECT sum(balance_cents) FROM accounts WHERE membership_id = p_member.id AND type IN ('cash', 'savings')), 0)
    + internal.long_value_cents(p_member.id) + internal.short_margin_cents(p_member.id)
  ) * p_member.investing_cap_pct / 100.0)::bigint
$$;

CREATE FUNCTION internal.check_investing_cap(p_member public.memberships, p_extra_cents bigint) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  IF internal.invested_cents(p_member.id) + p_extra_cents > internal.cap_cents(p_member) THEN
    PERFORM internal.fail('over_investing_cap');
  END IF;
END $$;
