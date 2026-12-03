-- 0014 Store transaction kinds. In their own file: a new enum value can't be
-- used in the transaction that adds it.
ALTER TYPE public.txn_kind ADD VALUE IF NOT EXISTS 'store_purchase';  -- kid Cash -> treasury
ALTER TYPE public.txn_kind ADD VALUE IF NOT EXISTS 'store_refund';    -- treasury -> kid Cash
