-- 0019 Trading transaction kinds. In their own file: a new enum value can't be
-- used in the transaction that adds it.
ALTER TYPE public.txn_kind ADD VALUE IF NOT EXISTS 'trade_buy';          -- kid Cash -> Investing (cost)
ALTER TYPE public.txn_kind ADD VALUE IF NOT EXISTS 'trade_sell';         -- Investing (basis) + treasury (gain) -> Cash
ALTER TYPE public.txn_kind ADD VALUE IF NOT EXISTS 'short_open';         -- kid Cash -> Investing (margin)
ALTER TYPE public.txn_kind ADD VALUE IF NOT EXISTS 'short_cover';        -- Investing (margin) +/- treasury -> Cash
ALTER TYPE public.txn_kind ADD VALUE IF NOT EXISTS 'margin_call';        -- a short bought back automatically
ALTER TYPE public.txn_kind ADD VALUE IF NOT EXISTS 'position_closeout';  -- delisting or kid removal
