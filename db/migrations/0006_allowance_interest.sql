-- 0006 Allowance and savings interest.
--
-- Allowance: one schedule per kid, paid from the treasury by a job.
-- Interest: accrues daily on each Savings account's end-of-day balance (in
-- fractions of a cent), paid monthly in whole cents; the leftover fraction
-- carries into the next month. Dates are the family's local dates.

CREATE TYPE public.allowance_frequency AS ENUM ('weekly', 'biweekly', 'monthly');

CREATE TABLE public.allowances (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id    uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  kid_id       uuid NOT NULL UNIQUE REFERENCES public.memberships (id) ON DELETE CASCADE,
  amount_cents bigint NOT NULL CHECK (amount_cents > 0),
  frequency    public.allowance_frequency NOT NULL,
  weekday      smallint CHECK (weekday BETWEEN 0 AND 6),       -- weekly / biweekly
  day_of_month smallint CHECK (day_of_month BETWEEN 1 AND 31), -- monthly; clamped to month end
  next_run_on  date NOT NULL,
  last_paid_on date,
  created_by   uuid REFERENCES public.memberships (id) ON DELETE SET NULL,
  updated_at   timestamptz NOT NULL DEFAULT now(),
  CHECK ((frequency = 'monthly') = (day_of_month IS NOT NULL)),
  CHECK ((frequency <> 'monthly') = (weekday IS NOT NULL))
);

CREATE TABLE public.allowance_payments (
  allowance_id   uuid NOT NULL REFERENCES public.allowances (id) ON DELETE CASCADE,
  run_on         date NOT NULL,
  transaction_id uuid NOT NULL REFERENCES public.transactions (id),
  PRIMARY KEY (allowance_id, run_on)
);

CREATE TABLE public.interest_accruals (
  account_id    uuid NOT NULL REFERENCES public.accounts (id) ON DELETE RESTRICT,
  family_id     uuid NOT NULL REFERENCES public.families (id) ON DELETE RESTRICT,
  accrual_date  date NOT NULL,
  balance_cents bigint NOT NULL,
  rate_bps      integer NOT NULL,
  amount        numeric NOT NULL CHECK (amount >= 0),   -- fractional cents
  PRIMARY KEY (account_id, accrual_date)
);

CREATE TABLE public.interest_payouts (
  account_id     uuid NOT NULL REFERENCES public.accounts (id) ON DELETE RESTRICT,
  family_id      uuid NOT NULL REFERENCES public.families (id) ON DELETE RESTRICT,
  month          date NOT NULL CHECK (extract(day FROM month) = 1),
  accrued        numeric NOT NULL,
  carry_in       numeric NOT NULL,
  paid_cents     bigint NOT NULL CHECK (paid_cents >= 0),
  carry_out      numeric NOT NULL CHECK (carry_out >= 0 AND carry_out < 1),
  transaction_id uuid REFERENCES public.transactions (id),
  created_at     timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (account_id, month)
);

ALTER TABLE public.allowances ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.allowance_payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.interest_accruals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.interest_payouts ENABLE ROW LEVEL SECURITY;

CREATE POLICY allowances_visible ON public.allowances FOR SELECT TO kinomy_user
  USING (internal.is_parent(family_id) OR kid_id IN (SELECT internal.my_membership_ids()));
CREATE POLICY interest_accruals_visible ON public.interest_accruals FOR SELECT TO kinomy_user
  USING (internal.is_parent(family_id) OR account_id IN (SELECT internal.my_account_ids()));
CREATE POLICY interest_payouts_visible ON public.interest_payouts FOR SELECT TO kinomy_user
  USING (internal.is_parent(family_id) OR account_id IN (SELECT internal.my_account_ids()));
GRANT SELECT ON public.allowances, public.interest_accruals, public.interest_payouts TO kinomy_user;

-- Allowance dates ---------------------------------------------------------------------

-- The day_of_month-th day of the month containing p_month, clamped to its end.
CREATE FUNCTION internal.clamped_day(p_month date, p_day integer) RETURNS date
LANGUAGE sql IMMUTABLE AS $$
  SELECT date_trunc('month', p_month)::date
         + (least(p_day, extract(day FROM date_trunc('month', p_month) + interval '1 month - 1 day')::int) - 1)
$$;

-- First payday on or after p_from.
CREATE FUNCTION internal.allowance_first(
  p_frequency public.allowance_frequency, p_weekday integer, p_day_of_month integer, p_from date
) RETURNS date
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE
    WHEN p_frequency = 'monthly' THEN
      CASE WHEN internal.clamped_day(p_from, p_day_of_month) >= p_from
           THEN internal.clamped_day(p_from, p_day_of_month)
           ELSE internal.clamped_day((p_from + interval '1 month')::date, p_day_of_month) END
    ELSE p_from + ((p_weekday - extract(dow FROM p_from)::int + 7) % 7)
  END
$$;

-- The payday after p_last.
CREATE FUNCTION internal.allowance_after(
  p_frequency public.allowance_frequency, p_weekday integer, p_day_of_month integer, p_last date
) RETURNS date
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE p_frequency
    WHEN 'weekly' THEN p_last + 7
    WHEN 'biweekly' THEN p_last + 14
    ELSE internal.clamped_day((date_trunc('month', p_last) + interval '1 month')::date, p_day_of_month)
  END
$$;

CREATE FUNCTION internal.family_today(p_family_id uuid, p_now timestamptz DEFAULT now()) RETURNS date
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT (p_now AT TIME ZONE timezone)::date FROM families WHERE id = p_family_id
$$;

-- Allowance API --------------------------------------------------------------------------

-- Create or change a kid's allowance. Takes effect from the next payday that
-- hasn't already been paid.
CREATE FUNCTION api.set_allowance(
  p_family_id uuid, p_kid_id uuid, p_amount_cents bigint, p_frequency public.allowance_frequency,
  p_weekday integer, p_day_of_month integer
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  kid memberships := internal.require_kid(p_family_id, p_kid_id);
  v_last date;
  v_from date;
  v_next date;
BEGIN
  PERFORM internal.require_amount(p_amount_cents);
  IF p_frequency IS NULL
     OR (p_frequency = 'monthly' AND (p_day_of_month IS NULL OR p_day_of_month NOT BETWEEN 1 AND 31))
     OR (p_frequency <> 'monthly' AND (p_weekday IS NULL OR p_weekday NOT BETWEEN 0 AND 6)) THEN
    PERFORM internal.fail('invalid_schedule');
  END IF;

  SELECT last_paid_on INTO v_last FROM allowances WHERE kid_id = kid.id FOR UPDATE;
  v_from := greatest(internal.family_today(p_family_id), coalesce(v_last + 1, '-infinity'::date));
  v_next := internal.allowance_first(p_frequency,
    CASE WHEN p_frequency = 'monthly' THEN NULL ELSE p_weekday END,
    CASE WHEN p_frequency = 'monthly' THEN p_day_of_month END, v_from);

  INSERT INTO allowances (family_id, kid_id, amount_cents, frequency, weekday, day_of_month, next_run_on, created_by)
  VALUES (p_family_id, kid.id, p_amount_cents, p_frequency,
          CASE WHEN p_frequency = 'monthly' THEN NULL ELSE p_weekday END,
          CASE WHEN p_frequency = 'monthly' THEN p_day_of_month END, v_next, me.id)
  ON CONFLICT (kid_id) DO UPDATE SET
    amount_cents = excluded.amount_cents, frequency = excluded.frequency, weekday = excluded.weekday,
    day_of_month = excluded.day_of_month, next_run_on = excluded.next_run_on, updated_at = now();

  RETURN jsonb_build_object('ok', true, 'next_run_on', v_next);
END $$;

CREATE FUNCTION api.stop_allowance(p_family_id uuid, p_kid_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  kid memberships := internal.require_kid(p_family_id, p_kid_id);
BEGIN
  DELETE FROM allowances WHERE kid_id = kid.id;
  RETURN jsonb_build_object('ok', true);
END $$;

-- Job: pay every allowance that is due (catching up on missed paydays).
-- Each payday is recorded in allowance_payments, so it can never pay twice.
CREATE FUNCTION internal.run_allowances(p_now timestamptz DEFAULT now()) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  a allowances;
  v_count integer := 0;
  v_txn uuid;
BEGIN
  FOR a IN
    SELECT al.* FROM allowances al
    JOIN families f ON f.id = al.family_id
    JOIN memberships m ON m.id = al.kid_id AND m.status = 'active'
    WHERE al.next_run_on <= (p_now AT TIME ZONE f.timezone)::date
    ORDER BY al.id
    FOR UPDATE OF al SKIP LOCKED
  LOOP
    WHILE a.next_run_on <= internal.family_today(a.family_id, p_now) LOOP
      IF NOT EXISTS (SELECT 1 FROM allowance_payments WHERE allowance_id = a.id AND run_on = a.next_run_on) THEN
        v_txn := internal.post_transaction(a.family_id, 'allowance', NULL, 'Allowance',
          ARRAY[internal.treasury_id(a.family_id), internal.account_id(a.kid_id, 'cash')],
          ARRAY[-a.amount_cents, a.amount_cents], jsonb_build_object('allowance_id', a.id, 'run_on', a.next_run_on));
        INSERT INTO allowance_payments (allowance_id, run_on, transaction_id) VALUES (a.id, a.next_run_on, v_txn);
        PERFORM internal.notify(a.family_id, a.kid_id, 'allowance_paid', 'Payday',
          format('Allowance +%s', internal.fmt_cents(a.amount_cents)),
          jsonb_build_object('transaction_id', v_txn, 'amount_cents', a.amount_cents));
        v_count := v_count + 1;
      END IF;
      a.last_paid_on := a.next_run_on;
      a.next_run_on := internal.allowance_after(a.frequency, a.weekday, a.day_of_month, a.next_run_on);
    END LOOP;
    UPDATE allowances SET next_run_on = a.next_run_on, last_paid_on = a.last_paid_on WHERE id = a.id;
  END LOOP;
  RETURN v_count;
END $$;

-- Interest -----------------------------------------------------------------------------

-- Job: record each Savings account's interest for every local day that has
-- ended and isn't recorded yet. The day's interest is its end-of-day balance
-- x annual rate / 365. Returns the number of days recorded.
CREATE FUNCTION internal.accrue_interest(p_now timestamptz DEFAULT now()) RETURNS integer
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  WITH days AS (
    SELECT a.id AS account_id, a.family_id, f.timezone, f.savings_rate_bps, d::date AS day
    FROM accounts a
    JOIN families f ON f.id = a.family_id
    CROSS JOIN LATERAL generate_series(
      coalesce((SELECT max(accrual_date) + 1 FROM interest_accruals ia WHERE ia.account_id = a.id),
               (a.created_at AT TIME ZONE f.timezone)::date),
      (p_now AT TIME ZONE f.timezone)::date - 1,
      interval '1 day') d
    WHERE a.type = 'savings' AND a.closed_at IS NULL
  ), balances AS (
    SELECT days.*, coalesce((
      SELECT sum(e.amount_cents) FROM entries e
      WHERE e.account_id = days.account_id
        AND e.created_at < (days.day + 1)::timestamp AT TIME ZONE days.timezone), 0)::bigint AS balance
    FROM days
  ), ins AS (
    INSERT INTO interest_accruals (account_id, family_id, accrual_date, balance_cents, rate_bps, amount)
    SELECT account_id, family_id, day, balance, savings_rate_bps,
           greatest(balance, 0) * savings_rate_bps / 3650000.0
    FROM balances
    ON CONFLICT DO NOTHING
    RETURNING 1)
  SELECT count(*)::integer FROM ins
$$;

-- Job: pay each Savings account's interest for every local month that has
-- ended and isn't paid yet. Returns the number of months settled.
CREATE FUNCTION internal.pay_interest(p_now timestamptz DEFAULT now()) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  r record;
  v_carry numeric;
  v_total numeric;
  v_paid bigint;
  v_txn uuid;
  v_kid uuid;
  v_count integer := 0;
BEGIN
  FOR r IN
    SELECT ia.account_id, ia.family_id, date_trunc('month', ia.accrual_date)::date AS month, sum(ia.amount) AS accrued
    FROM interest_accruals ia
    JOIN accounts a ON a.id = ia.account_id AND a.closed_at IS NULL
    JOIN families f ON f.id = ia.family_id
    WHERE ia.accrual_date < date_trunc('month', p_now AT TIME ZONE f.timezone)::date
      AND NOT EXISTS (SELECT 1 FROM interest_payouts p
                      WHERE p.account_id = ia.account_id AND p.month = date_trunc('month', ia.accrual_date)::date)
    GROUP BY ia.account_id, ia.family_id, date_trunc('month', ia.accrual_date)
    ORDER BY ia.account_id, month
  LOOP
    PERFORM 1 FROM accounts WHERE id = r.account_id FOR UPDATE;
    SELECT carry_out INTO v_carry FROM interest_payouts
    WHERE account_id = r.account_id AND month < r.month ORDER BY month DESC LIMIT 1;
    v_carry := coalesce(v_carry, 0);
    v_total := r.accrued + v_carry;
    v_paid := floor(v_total)::bigint;
    v_txn := NULL;

    IF v_paid > 0 THEN
      SELECT membership_id INTO v_kid FROM accounts WHERE id = r.account_id;
      v_txn := internal.post_transaction(r.family_id, 'interest', NULL,
        'Interest for ' || to_char(r.month, 'FMMonth'),
        ARRAY[internal.treasury_id(r.family_id), r.account_id], ARRAY[-v_paid, v_paid],
        jsonb_build_object('month', r.month));
      PERFORM internal.notify(r.family_id, v_kid, 'interest_paid', 'Interest paid',
        format('Your savings earned %s in %s', internal.fmt_cents(v_paid), to_char(r.month, 'FMMonth')),
        jsonb_build_object('transaction_id', v_txn, 'amount_cents', v_paid));
    END IF;

    INSERT INTO interest_payouts (account_id, family_id, month, accrued, carry_in, paid_cents, carry_out, transaction_id)
    VALUES (r.account_id, r.family_id, r.month, r.accrued, v_carry, v_paid, v_total - v_paid, v_txn)
    ON CONFLICT DO NOTHING;
    v_count := v_count + 1;
  END LOOP;
  RETURN v_count;
END $$;

GRANT EXECUTE ON FUNCTION
  api.set_allowance(uuid, uuid, bigint, public.allowance_frequency, integer, integer),
  api.stop_allowance(uuid, uuid) TO kinomy_user;
