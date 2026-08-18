-- Representative query workload for the stock_prices table.
-- Q1: single-ticker lookback (e.g. "show me AAPL's 2020 price history")
-- Q2: single-ticker full history
-- Q3: market-wide date-range scan (e.g. "all trades in June 2015")
-- Q4: market-wide date-range aggregate (e.g. quarterly avg close per ticker)

-- Q1: single ticker, one year
EXPLAIN (ANALYZE, BUFFERS, TIMING)
SELECT * FROM stock_prices
WHERE ticker = 'T1000' AND price_date BETWEEN '2020-01-01' AND '2020-12-31';

-- Q2: single ticker, full 15-year history
EXPLAIN (ANALYZE, BUFFERS, TIMING)
SELECT * FROM stock_prices
WHERE ticker = 'T1000';

-- Q3: all tickers, one month range scan
EXPLAIN (ANALYZE, BUFFERS, TIMING)
SELECT * FROM stock_prices
WHERE price_date BETWEEN '2015-06-01' AND '2015-06-30';

-- Q4: all tickers, one quarter, aggregated
EXPLAIN (ANALYZE, BUFFERS, TIMING)
SELECT ticker, AVG(close) AS avg_close, SUM(volume) AS total_volume
FROM stock_prices
WHERE price_date BETWEEN '2018-01-01' AND '2018-03-31'
GROUP BY ticker;
