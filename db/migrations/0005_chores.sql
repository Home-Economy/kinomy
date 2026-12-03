-- 0005 Chores.
--
-- A chore is a template (title, price, schedule, assignee or open). Each day it
-- is due, it gets an occurrence that a kid claims (if open), submits, and a
-- parent approves (which pays from the treasury) or sends back.
-- Days are the family's local days (families.timezone).

CREATE TYPE public.chore_repeat AS ENUM ('once', 'daily', 'weekly');
CREATE TYPE public.chore_status AS ENUM ('open', 'claimed', 'submitted', 'sent_back', 'approved', 'expired', 'canceled');

CREATE TABLE public.chores (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id    uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  title        text NOT NULL CHECK (char_length(title) BETWEEN 1 AND 60),
  price_cents  bigint NOT NULL CHECK (price_cents > 0),
  repeat       public.chore_repeat NOT NULL,
  -- weekly: 0 = Sunday ... 6 = Saturday ("custom days" are a weekly set)
  days_of_week smallint[] CHECK (days_of_week <@ ARRAY[0, 1, 2, 3, 4, 5, 6]::smallint[]),
  assignee_id  uuid REFERENCES public.memberships (id) ON DELETE CASCADE,  -- NULL = open, first to claim
  due_on       date,      -- one-time chores only
  due_time     time,      -- local time it's due by; default end of day
  active       boolean NOT NULL DEFAULT true,
  created_by   uuid REFERENCES public.memberships (id) ON DELETE SET NULL,
  created_at   timestamptz NOT NULL DEFAULT now(),
  CHECK ((repeat = 'weekly') = (cardinality(days_of_week) > 0)),
  CHECK (repeat = 'once' OR due_on IS NULL)
);
CREATE INDEX chores_family_idx ON public.chores (family_id) WHERE active;

CREATE TABLE public.chore_occurrences (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  chore_id       uuid NOT NULL REFERENCES public.chores (id) ON DELETE CASCADE,
  family_id      uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  title          text NOT NULL,
  price_cents    bigint NOT NULL CHECK (price_cents > 0),
  for_date       date NOT NULL,
  due_at         timestamptz,            -- NULL = never expires
  assignee_id    uuid REFERENCES public.memberships (id) ON DELETE CASCADE,
  status         public.chore_status NOT NULL DEFAULT 'open',
  claimed_at     timestamptz,
  submitted_at   timestamptz,
  photo_path     text CHECK (char_length(photo_path) <= 300),
  submit_note    text CHECK (char_length(submit_note) <= 140),
  review_note    text CHECK (char_length(review_note) <= 140),
  reviewed_by    uuid REFERENCES public.memberships (id) ON DELETE SET NULL,
  reviewed_at    timestamptz,
  transaction_id uuid REFERENCES public.transactions (id),
  UNIQUE (chore_id, for_date)
);
CREATE INDEX chore_occurrences_family_idx ON public.chore_occurrences (family_id, status);
CREATE INDEX chore_occurrences_due_idx ON public.chore_occurrences (due_at) WHERE status IN ('open', 'claimed', 'sent_back');

ALTER TABLE public.chores ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.chore_occurrences ENABLE ROW LEVEL SECURITY;

-- Parents see every chore; kids see open chores and their own.
CREATE POLICY chores_visible ON public.chores FOR SELECT TO kinomy_user
  USING (internal.is_parent(family_id)
         OR (family_id IN (SELECT internal.my_family_ids())
             AND (assignee_id IS NULL OR assignee_id IN (SELECT internal.my_membership_ids()))));
CREATE POLICY chore_occurrences_visible ON public.chore_occurrences FOR SELECT TO kinomy_user
  USING (internal.is_parent(family_id)
         OR (family_id IN (SELECT internal.my_family_ids())
             AND (assignee_id IS NULL OR assignee_id IN (SELECT internal.my_membership_ids()))));
GRANT SELECT ON public.chores, public.chore_occurrences TO kinomy_user;

-- Scheduling -------------------------------------------------------------------------

-- Creates the occurrence for one chore on one local date, if it's due that
-- day. Returns 1 if created, 0 otherwise.
CREATE FUNCTION internal.make_occurrence(p_chore public.chores, p_date date) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_tz text := (SELECT timezone FROM families WHERE id = p_chore.family_id);
  v_due timestamptz;
BEGIN
  IF NOT p_chore.active THEN
    RETURN 0;
  END IF;
  IF p_chore.repeat = 'weekly' AND NOT (extract(dow FROM p_date)::smallint = ANY (p_chore.days_of_week)) THEN
    RETURN 0;
  END IF;
  IF p_chore.assignee_id IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM memberships WHERE id = p_chore.assignee_id AND status = 'active') THEN
    RETURN 0;
  END IF;

  IF p_chore.repeat = 'once' AND p_chore.due_on IS NULL THEN
    v_due := NULL;
  ELSIF p_chore.due_time IS NOT NULL THEN
    v_due := (p_date + p_chore.due_time) AT TIME ZONE v_tz;
  ELSE
    v_due := (p_date + 1)::timestamp AT TIME ZONE v_tz;   -- end of that local day
  END IF;

  INSERT INTO chore_occurrences (chore_id, family_id, title, price_cents, for_date, due_at, assignee_id)
  VALUES (p_chore.id, p_chore.family_id, p_chore.title, p_chore.price_cents, p_date, v_due, p_chore.assignee_id)
  ON CONFLICT (chore_id, for_date) DO NOTHING;
  RETURN CASE WHEN FOUND THEN 1 ELSE 0 END;
END $$;

-- Job: create today's occurrences of repeating chores (each family's local
-- "today" at p_now). Safe to run as often as you like.
CREATE FUNCTION internal.generate_chore_occurrences(p_now timestamptz DEFAULT now()) RETURNS integer
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT coalesce(sum(internal.make_occurrence(c, (p_now AT TIME ZONE f.timezone)::date)), 0)::integer
  FROM chores c JOIN families f ON f.id = c.family_id
  WHERE c.active AND c.repeat <> 'once'
$$;

-- Job: missed chores expire. No penalty in v1.
CREATE FUNCTION internal.expire_chores(p_now timestamptz DEFAULT now()) RETURNS integer
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  WITH x AS (
    UPDATE chore_occurrences SET status = 'expired'
    WHERE status IN ('open', 'claimed', 'sent_back') AND due_at IS NOT NULL AND due_at <= p_now
    RETURNING 1)
  SELECT count(*)::integer FROM x
$$;

-- Locks an occurrence in the caller's family.
CREATE FUNCTION internal.lock_occurrence(p_family_id uuid, p_occurrence_id uuid) RETURNS public.chore_occurrences
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE o chore_occurrences;
BEGIN
  SELECT * INTO o FROM chore_occurrences WHERE id = p_occurrence_id AND family_id = p_family_id FOR UPDATE;
  IF NOT FOUND THEN
    PERFORM internal.fail('chore_not_found');
  END IF;
  RETURN o;
END $$;

-- API ---------------------------------------------------------------------------------

CREATE FUNCTION api.create_chore(
  p_family_id uuid, p_title text, p_price_cents bigint, p_repeat public.chore_repeat,
  p_days_of_week smallint[], p_assignee_id uuid, p_due_on date, p_due_time time
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  v_today date := (now() AT TIME ZONE (SELECT timezone FROM families WHERE id = p_family_id))::date;
  c chores;
BEGIN
  PERFORM internal.require_amount(p_price_cents);
  IF p_assignee_id IS NOT NULL THEN
    PERFORM internal.require_kid(p_family_id, p_assignee_id);
  END IF;
  IF p_repeat IS NULL
     OR (p_repeat = 'weekly' AND (cardinality(p_days_of_week) IS NULL OR cardinality(p_days_of_week) = 0
                                  OR NOT p_days_of_week <@ ARRAY[0, 1, 2, 3, 4, 5, 6]::smallint[]))
     OR (p_repeat <> 'once' AND p_due_on IS NOT NULL)
     OR (p_due_on < v_today) THEN
    PERFORM internal.fail('invalid_schedule');
  END IF;

  INSERT INTO chores (family_id, title, price_cents, repeat, days_of_week, assignee_id, due_on, due_time, created_by)
  VALUES (p_family_id, internal.clean_name(p_title, 60), p_price_cents, p_repeat,
          CASE WHEN p_repeat = 'weekly' THEN (SELECT array_agg(DISTINCT d ORDER BY d) FROM unnest(p_days_of_week) d) END,
          p_assignee_id, p_due_on, p_due_time, me.id)
  RETURNING * INTO c;

  PERFORM internal.make_occurrence(c, CASE WHEN p_repeat = 'once' THEN coalesce(p_due_on, v_today) ELSE v_today END);

  IF p_assignee_id IS NOT NULL THEN
    PERFORM internal.notify(p_family_id, p_assignee_id, 'chore_assigned', 'New chore',
      format('%s (%s)', c.title, internal.fmt_cents(c.price_cents)), jsonb_build_object('chore_id', c.id));
  END IF;
  RETURN jsonb_build_object('ok', true, 'chore_id', c.id);
END $$;

-- Stop a chore: no new occurrences; pending ones are canceled. Submitted ones
-- can still be approved.
CREATE FUNCTION api.archive_chore(p_family_id uuid, p_chore_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE me memberships := internal.require_parent(p_family_id);
BEGIN
  UPDATE chores SET active = false WHERE id = p_chore_id AND family_id = p_family_id;
  IF NOT FOUND THEN
    PERFORM internal.fail('chore_not_found');
  END IF;
  UPDATE chore_occurrences SET status = 'canceled'
  WHERE chore_id = p_chore_id AND status IN ('open', 'claimed', 'sent_back');
  RETURN jsonb_build_object('ok', true);
END $$;

-- First kid to claim an open chore gets it.
CREATE FUNCTION api.claim_chore(p_family_id uuid, p_occurrence_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  o chore_occurrences := internal.lock_occurrence(p_family_id, p_occurrence_id);
BEGIN
  IF me.role <> 'kid' THEN
    PERFORM internal.fail('kids_only');
  END IF;
  IF o.assignee_id IS NOT NULL THEN
    PERFORM internal.fail('already_claimed');
  END IF;
  IF o.status <> 'open' THEN
    PERFORM internal.fail('chore_not_open');
  END IF;
  UPDATE chore_occurrences SET assignee_id = me.id, status = 'claimed', claimed_at = now() WHERE id = o.id;
  RETURN jsonb_build_object('ok', true);
END $$;

-- Mark done, with an optional photo (already uploaded by the API to
-- chores/<family_id>/<occurrence_id>/...) and note.
CREATE FUNCTION api.submit_chore(p_family_id uuid, p_occurrence_id uuid, p_photo_path text, p_note text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_member(p_family_id);
  o chore_occurrences := internal.lock_occurrence(p_family_id, p_occurrence_id);
  v_note text := internal.clean_memo(p_note);
BEGIN
  IF o.assignee_id IS DISTINCT FROM me.id THEN
    PERFORM internal.fail('not_your_chore');
  END IF;
  IF o.status NOT IN ('open', 'claimed', 'sent_back') THEN
    PERFORM internal.fail('chore_not_open');
  END IF;
  IF p_photo_path IS NOT NULL
     AND p_photo_path !~ ('^chores/' || p_family_id || '/' || o.id || '/[A-Za-z0-9._-]{1,100}$') THEN
    PERFORM internal.fail('invalid_photo_path');
  END IF;
  UPDATE chore_occurrences
  SET status = 'submitted', submitted_at = now(), photo_path = p_photo_path, submit_note = v_note
  WHERE id = o.id;
  PERFORM internal.notify_parents(p_family_id, 'chore_submitted', 'Chore to review',
    format('%s finished %s', me.display_name, o.title), jsonb_build_object('occurrence_id', o.id));
  RETURN jsonb_build_object('ok', true);
END $$;

CREATE FUNCTION api.send_back_chore(p_family_id uuid, p_occurrence_id uuid, p_note text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  o chore_occurrences := internal.lock_occurrence(p_family_id, p_occurrence_id);
  v_note text := internal.clean_memo(p_note);
BEGIN
  IF o.status <> 'submitted' THEN
    PERFORM internal.fail('chore_not_submitted');
  END IF;
  UPDATE chore_occurrences
  SET status = 'sent_back', review_note = v_note, reviewed_by = me.id, reviewed_at = now()
  WHERE id = o.id;
  PERFORM internal.notify(p_family_id, o.assignee_id, 'chore_sent_back', 'Chore sent back',
    internal.with_memo(o.title, v_note), jsonb_build_object('occurrence_id', o.id));
  RETURN jsonb_build_object('ok', true);
END $$;

-- Approve and pay from the treasury. PIN required (it pays out).
CREATE FUNCTION api.approve_chore(p_family_id uuid, p_occurrence_id uuid, p_pin text, p_idempotency_key text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  me memberships := internal.require_parent(p_family_id);
  o chore_occurrences;
  kid memberships;
  v_err jsonb;
  v_prev jsonb;
  v_txn uuid;
BEGIN
  v_err := internal.verify_pin(me.id, p_pin);
  IF v_err IS NOT NULL THEN
    RETURN v_err;
  END IF;
  v_prev := internal.idem_begin(me.id::text, p_idempotency_key,
    internal.fingerprint('approve_chore', p_family_id::text, p_occurrence_id::text));
  IF v_prev IS NOT NULL THEN
    RETURN v_prev;
  END IF;

  o := internal.lock_occurrence(p_family_id, p_occurrence_id);
  IF o.status <> 'submitted' THEN
    PERFORM internal.fail('chore_not_submitted');
  END IF;
  kid := internal.require_kid(p_family_id, o.assignee_id);

  v_txn := internal.post_transaction(p_family_id, 'chore_payout', me.id, o.title,
    ARRAY[internal.treasury_id(p_family_id), internal.account_id(kid.id, 'cash')], ARRAY[-o.price_cents, o.price_cents],
    jsonb_build_object('occurrence_id', o.id));
  UPDATE chore_occurrences
  SET status = 'approved', reviewed_by = me.id, reviewed_at = now(), transaction_id = v_txn
  WHERE id = o.id;

  PERFORM internal.notify(p_family_id, kid.id, 'chore_approved', 'Chore approved',
    format('%s +%s', o.title, internal.fmt_cents(o.price_cents)),
    jsonb_build_object('occurrence_id', o.id, 'transaction_id', v_txn, 'amount_cents', o.price_cents));

  RETURN internal.idem_finish(me.id::text, p_idempotency_key,
    jsonb_build_object('ok', true, 'transaction_id', v_txn, 'amount_cents', o.price_cents));
END $$;

GRANT EXECUTE ON FUNCTION
  api.create_chore(uuid, text, bigint, public.chore_repeat, smallint[], uuid, date, time),
  api.archive_chore(uuid, uuid),
  api.claim_chore(uuid, uuid),
  api.submit_chore(uuid, uuid, text, text),
  api.send_back_chore(uuid, uuid, text),
  api.approve_chore(uuid, uuid, text, text) TO kinomy_user;
