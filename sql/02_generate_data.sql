-- Generates synthetic daily OHLCV data for a large universe of tickers.
--
-- Design choices that matter for the benchmark:
--   * ~2,000 tickers x ~15 years of weekday trading days -> ~7.8M rows.
--     Large enough that a sequential scan is genuinely expensive.
--   * Final INSERT is ordered by (price_date, ticker), mirroring how a
--     real trading system actually loads data: one end-of-day batch per
--     date, covering all tickers. This gives the table's physical (heap)
--     row order a strong natural correlation with price_date, which is
--     exactly the precondition BRIN indexes rely on to be effective.
--   * Prices follow a simple per-ticker random walk so close/open/high/low
--     are realistic and non-degenerate rather than pure random noise.

\timing on

BEGIN;

CREATE TEMP TABLE tickers AS
SELECT
    'T' || LPAD(i::text, 4, '0') AS ticker,
    (10 + random() * 490)::numeric(12,4) AS base_price
FROM generate_series(1, 2000) AS i;

CREATE TEMP TABLE trading_days AS
SELECT d::date AS price_date
FROM generate_series('2010-01-01'::date, '2024-12-31'::date, interval '1 day') AS d
WHERE EXTRACT(ISODOW FROM d) < 6;  -- Mon-Fri only

-- Per-ticker random walk of daily returns, cumulated into a close price.
CREATE TEMP TABLE price_walk AS
SELECT
    t.ticker,
    td.price_date,
    GREATEST(
        1.0,
        t.base_price + SUM((random() - 0.5) * 2.0) OVER (
            PARTITION BY t.ticker ORDER BY td.price_date
            ROWS UNBOUNDED PRECEDING
        )
    )::numeric(12,4) AS close
FROM tickers t
CROSS JOIN trading_days td;

INSERT INTO stock_prices (ticker, price_date, open, high, low, close, volume)
SELECT
    ticker,
    price_date,
    (close * (1 - random() * 0.01))::numeric(12,4)                    AS open,
    (close * (1 + random() * 0.015))::numeric(12,4)                   AS high,
    (close * (1 - random() * 0.015))::numeric(12,4)                   AS low,
    close,
    (500000 + random() * 4500000)::bigint                             AS volume
FROM price_walk
ORDER BY price_date, ticker;

COMMIT;

ANALYZE stock_prices;

SELECT count(*) AS row_count FROM stock_prices;
