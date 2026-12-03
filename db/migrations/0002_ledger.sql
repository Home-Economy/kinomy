-- 0002 Ledger: accounts, transactions, entries.
--
-- Every money movement is one transaction whose entries sum to zero.
-- accounts.balance_cents is a cache maintained by a trigger on entries, in the
-- same database transaction, and can't be edited any other way.
-- Kid accounts can't go below zero (CHECK). The family treasury can: it is the
-- "central bank" that every parent payout comes from.

-- Later projects add values (e.g. 'collateral', store kinds) with ALTER TYPE.
CREATE TYPE public.account_type AS ENUM ('treasury', 'cash', 'savings', 'investing');

CREATE TYPE public.txn_kind AS ENUM (
  'payment',             -- member pays member
  'request_payment',     -- payer accepted a money request
  'parent_send',         -- parent sends to a kid (from the treasury)
  'parent_charge',       -- parent charges a kid (to the treasury)
  'savings_deposit',     -- cash -> savings
  'savings_withdrawal',  -- savings -> cash
  'chore_payout',
  'allowance',
  'interest',
  'member_removal'       -- balances swept back to the treasury on removal
);

CREATE TABLE public.accounts (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id      uuid NOT NULL REFERENCES public.families (id) ON DELETE RESTRICT,
  membership_id  uuid REFERENCES public.memberships (id) ON DELETE RESTRICT,
  type           public.account_type NOT NULL,
  allow_negative boolean NOT NULL DEFAULT false,
  balance_cents  bigint NOT NULL DEFAULT 0,
  created_at     timestamptz NOT NULL DEFAULT now(),
  closed_at      timestamptz,
  CHECK (allow_negative OR balance_cents >= 0),
  CHECK ((type = 'treasury') = (membership_id IS NULL)),
  CHECK (allow_negative = (type = 'treasury')),
  UNIQUE (membership_id, type)
);
CREATE UNIQUE INDEX accounts_one_treasury ON public.accounts (family_id) WHERE type = 'treasury';
CREATE INDEX accounts_family_idx ON public.accounts (family_id);

CREATE TABLE public.transactions (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  seq          bigint GENERATED ALWAYS AS IDENTITY UNIQUE,  -- stable feed order and paging cursor
  family_id    uuid NOT NULL REFERENCES public.families (id) ON DELETE RESTRICT,
  kind         public.txn_kind NOT NULL,
  initiated_by uuid REFERENCES public.memberships (id) ON DELETE RESTRICT,
  memo         text CHECK (char_length(memo) <= 280),
  metadata     jsonb NOT NULL DEFAULT '{}',
  created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX transactions_family_idx ON public.transactions (family_id, seq DESC);

CREATE TABLE public.entries (
  id             bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  transaction_id uuid NOT NULL REFERENCES public.transactions (id) ON DELETE RESTRICT,
  family_id      uuid NOT NULL REFERENCES public.families (id) ON DELETE RESTRICT,
  account_id     uuid NOT NULL REFERENCES public.accounts (id) ON DELETE RESTRICT,
  amount_cents   bigint NOT NULL CHECK (amount_cents <> 0),
  created_at     timestamptz NOT NULL DEFAULT now(),
  UNIQUE (transaction_id, account_id)
);
CREATE INDEX entries_account_idx ON public.entries (account_id, created_at);

-- Invariant triggers -----------------------------------------------------------
-- All SECURITY DEFINER: deferred checks run at COMMIT, when the session is
-- back to kinomy_user, and must see the whole ledger, not the RLS-filtered
-- slice of it.

CREATE FUNCTION internal.reject_ledger_change() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  PERFORM internal.fail('ledger_immutable');
  RETURN NULL;
END $$;

CREATE TRIGGER entries_immutable BEFORE UPDATE OR DELETE ON public.entries
  FOR EACH ROW EXECUTE FUNCTION internal.reject_ledger_change();
CREATE TRIGGER entries_no_truncate BEFORE TRUNCATE ON public.entries
  FOR EACH STATEMENT EXECUTE FUNCTION internal.reject_ledger_change();
CREATE TRIGGER transactions_immutable BEFORE UPDATE OR DELETE ON public.transactions
  FOR EACH ROW EXECUTE FUNCTION internal.reject_ledger_change();
CREATE TRIGGER transactions_no_truncate BEFORE TRUNCATE ON public.transactions
  FOR EACH STATEMENT EXECUTE FUNCTION internal.reject_ledger_change();

-- Before an entry lands: same family as its transaction, account open.
-- Fills entries.family_id from the transaction.
CREATE FUNCTION internal.entries_before_insert() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_txn_family uuid; a public.accounts;
BEGIN
  SELECT family_id INTO v_txn_family FROM public.transactions WHERE id = NEW.transaction_id;
  SELECT * INTO a FROM public.accounts WHERE id = NEW.account_id;
  IF a.family_id IS DISTINCT FROM v_txn_family THEN
    PERFORM internal.fail('account_family_mismatch');
  END IF;
  IF a.closed_at IS NOT NULL THEN
    PERFORM internal.fail('account_closed');
  END IF;
  NEW.family_id := v_txn_family;
  RETURN NEW;
END $$;
CREATE TRIGGER entries_before_insert BEFORE INSERT ON public.entries
  FOR EACH ROW EXECUTE FUNCTION internal.entries_before_insert();

-- After an entry lands: apply it to the cached balance. The accounts CHECK
-- constraint rejects any kid balance that would go below zero.
CREATE FUNCTION internal.entries_apply_balance() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  PERFORM set_config('kinomy.posting', 'on', true);
  UPDATE public.accounts SET balance_cents = balance_cents + NEW.amount_cents WHERE id = NEW.account_id;
  PERFORM set_config('kinomy.posting', 'off', true);
  RETURN NULL;
END $$;
CREATE TRIGGER entries_apply_balance AFTER INSERT ON public.entries
  FOR EACH ROW EXECUTE FUNCTION internal.entries_apply_balance();

-- Balances only change through entries.
CREATE FUNCTION internal.accounts_guard_balance() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  IF NEW.balance_cents IS DISTINCT FROM OLD.balance_cents
     AND current_setting('kinomy.posting', true) IS DISTINCT FROM 'on' THEN
    PERFORM internal.fail('balance_is_derived');
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER accounts_guard_balance BEFORE UPDATE ON public.accounts
  FOR EACH ROW EXECUTE FUNCTION internal.accounts_guard_balance();

-- At commit: every transaction has at least two entries that sum to zero.
CREATE FUNCTION internal.check_transaction_balanced() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_txn uuid; v_count integer; v_sum numeric;
BEGIN
  IF TG_TABLE_NAME = 'transactions' THEN
    v_txn := NEW.id;
  ELSE
    v_txn := NEW.transaction_id;
  END IF;
  SELECT count(*), coalesce(sum(amount_cents), 0) INTO v_count, v_sum
  FROM public.entries WHERE transaction_id = v_txn;
  IF v_count < 2 OR v_sum <> 0 THEN
    PERFORM internal.fail('unbalanced', format('transaction %s: %s entries summing to %s', v_txn, v_count, v_sum));
  END IF;
  RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER transactions_balanced AFTER INSERT ON public.transactions
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION internal.check_transaction_balanced();
CREATE CONSTRAINT TRIGGER entries_balanced AFTER INSERT ON public.entries
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION internal.check_transaction_balanced();

-- Account helpers ------------------------------------------------------------------

CREATE FUNCTION internal.create_treasury(p_family_id uuid) RETURNS uuid
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  INSERT INTO accounts (family_id, type, allow_negative) VALUES (p_family_id, 'treasury', true)
  RETURNING id
$$;

-- Kids hold Cash and Savings (Investing arrives with Project 3).
-- Parents have no personal accounts: they pay from and receive into the treasury.
CREATE FUNCTION internal.create_member_accounts(p_member public.memberships) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  IF p_member.role = 'kid' THEN
    INSERT INTO accounts (family_id, membership_id, type)
    VALUES (p_member.family_id, p_member.id, 'cash'), (p_member.family_id, p_member.id, 'savings');
  END IF;
END $$;

CREATE FUNCTION internal.treasury_id(p_family_id uuid) RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT id FROM accounts WHERE family_id = p_family_id AND type = 'treasury'
$$;

CREATE FUNCTION internal.account_id(p_membership_id uuid, p_type public.account_type) RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT id FROM accounts WHERE membership_id = p_membership_id AND type = p_type
$$;

-- Where a member's money lives when they pay or get paid: a kid's Cash, or
-- the treasury for a parent.
CREATE FUNCTION internal.wallet_id(p_member public.memberships) RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT CASE WHEN p_member.role = 'parent'
    THEN internal.treasury_id(p_member.family_id)
    ELSE internal.account_id(p_member.id, 'cash') END
$$;

CREATE FUNCTION internal.my_account_ids() RETURNS SETOF uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT a.id FROM accounts a
  JOIN memberships m ON m.id = a.membership_id
  WHERE m.user_id = internal.current_sub() AND m.status = 'active'
$$;
GRANT EXECUTE ON FUNCTION internal.my_account_ids() TO kinomy_user;

-- Locks accounts in id order (so concurrent movers can't deadlock) and
-- returns them. Call before any balance-dependent check.
CREATE FUNCTION internal.lock_accounts(p_account_ids uuid[]) RETURNS SETOF public.accounts
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT * FROM accounts WHERE id = ANY (p_account_ids) ORDER BY id FOR UPDATE
$$;

-- The one way money moves. Not callable by clients; api functions call it
-- after checking permissions, PIN and idempotency.
CREATE FUNCTION internal.post_transaction(
  p_family_id    uuid,
  p_kind         public.txn_kind,
  p_initiated_by uuid,
  p_memo         text,
  p_accounts     uuid[],
  p_amounts      bigint[],
  p_metadata     jsonb DEFAULT '{}'
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE
  v_txn     uuid;
  v_n       integer := coalesce(array_length(p_accounts, 1), 0);
  a         accounts;
  v_delta   bigint;
  v_members uuid[];
BEGIN
  IF v_n < 2 OR v_n <> coalesce(array_length(p_amounts, 1), 0)
     OR 0 = ANY (p_amounts) OR EXISTS (SELECT 1 FROM unnest(p_amounts) x WHERE x IS NULL)
     OR (SELECT count(DISTINCT x) FROM unnest(p_accounts) x) <> v_n THEN
    PERFORM internal.fail('invalid_entries');
  END IF;
  IF (SELECT sum(x) FROM unnest(p_amounts) x) <> 0 THEN
    PERFORM internal.fail('unbalanced');
  END IF;

  FOR a IN SELECT * FROM internal.lock_accounts(p_accounts) LOOP
    IF a.family_id <> p_family_id THEN
      PERFORM internal.fail('account_family_mismatch');
    END IF;
    IF a.closed_at IS NOT NULL THEN
      PERFORM internal.fail('account_closed');
    END IF;
    SELECT p_amounts[i] INTO v_delta FROM generate_subscripts(p_accounts, 1) i WHERE p_accounts[i] = a.id;
    IF NOT a.allow_negative AND a.balance_cents + v_delta < 0 THEN
      PERFORM internal.fail('insufficient_funds');
    END IF;
  END LOOP;
  IF NOT FOUND OR (SELECT count(*) FROM accounts WHERE id = ANY (p_accounts)) <> v_n THEN
    PERFORM internal.fail('account_not_found');
  END IF;

  INSERT INTO transactions (family_id, kind, initiated_by, memo, metadata)
  VALUES (p_family_id, p_kind, p_initiated_by, nullif(btrim(p_memo), ''), coalesce(p_metadata, '{}'))
  RETURNING id INTO v_txn;

  INSERT INTO entries (transaction_id, account_id, amount_cents)
  SELECT v_txn, p_accounts[i], p_amounts[i] FROM generate_subscripts(p_accounts, 1) i;

  SELECT array_agg(DISTINCT membership_id) FILTER (WHERE membership_id IS NOT NULL) INTO v_members
  FROM accounts WHERE id = ANY (p_accounts);
  PERFORM pg_notify('kinomy_events', json_build_object(
    'type', 'transaction', 'id', v_txn, 'family_id', p_family_id,
    'membership_ids', coalesce(v_members, '{}'))::text);

  RETURN v_txn;
END $$;

-- Audit: accounts whose cached balance differs from the sum of entries.
-- Should always return nothing.
CREATE FUNCTION internal.ledger_discrepancies()
RETURNS TABLE (account_id uuid, cached_cents bigint, ledger_cents numeric)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT a.id, a.balance_cents, coalesce(sum(e.amount_cents), 0)
  FROM accounts a LEFT JOIN entries e ON e.account_id = a.id
  GROUP BY a.id
  HAVING a.balance_cents <> coalesce(sum(e.amount_cents), 0)
$$;

-- Row-level security -------------------------------------------------------------
ALTER TABLE public.accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.transactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.entries ENABLE ROW LEVEL SECURITY;

-- Parents see everything in their family; kids see their own.
CREATE POLICY accounts_visible ON public.accounts FOR SELECT TO kinomy_user
  USING (internal.is_parent(family_id) OR membership_id IN (SELECT internal.my_membership_ids()));

CREATE POLICY entries_visible ON public.entries FOR SELECT TO kinomy_user
  USING (internal.is_parent(family_id) OR account_id IN (SELECT internal.my_account_ids()));

CREATE POLICY transactions_visible ON public.transactions FOR SELECT TO kinomy_user
  USING (
    internal.is_parent(family_id)
    OR initiated_by IN (SELECT internal.my_membership_ids())
    OR id IN (SELECT e.transaction_id FROM public.entries e
              WHERE e.account_id IN (SELECT internal.my_account_ids())));

GRANT SELECT ON public.accounts, public.transactions, public.entries TO kinomy_user;
