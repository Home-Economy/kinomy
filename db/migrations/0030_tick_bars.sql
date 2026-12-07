-- 0030 Charts: second-level candles from recorded trades.
--
-- The vendors' candle APIs start at one minute, so 5 s and 15 s charts are
-- built from public.ticks (kept two days, only for streamed symbols).
-- Returns [{t, o, h, l, c, v}] oldest first, t in unix seconds, prices as
-- decimal strings, like /api/market/bars.

CREATE FUNCTION service.tick_bars(p_symbol text, p_seconds integer, p_since timestamptz) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      't', extract(epoch FROM b.bucket)::bigint,
      'o', internal.dec(b.o), 'h', internal.dec(b.h), 'l', internal.dec(b.l), 'c', internal.dec(b.c),
      'v', internal.dec(b.v)) ORDER BY b.bucket), '[]'::jsonb)
  FROM (
    SELECT date_bin(make_interval(secs => p_seconds), tk.trade_time, timestamptz '2000-01-01') AS bucket,
           (array_agg(tk.price ORDER BY tk.trade_time, tk.id))[1] AS o,
           max(tk.price) AS h,
           min(tk.price) AS l,
           (array_agg(tk.price ORDER BY tk.trade_time DESC, tk.id DESC))[1] AS c,
           coalesce(sum(tk.size), 0) AS v
    FROM ticks tk JOIN instruments i ON i.id = tk.instrument_id
    WHERE i.symbol = p_symbol AND tk.trade_time >= p_since
      AND p_seconds BETWEEN 1 AND 3600
    GROUP BY 1
  ) b
$$;

REVOKE ALL ON FUNCTION service.tick_bars(text, integer, timestamptz) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION service.tick_bars(text, integer, timestamptz) TO kinomy_service;
