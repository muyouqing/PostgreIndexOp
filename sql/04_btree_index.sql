-- Composite B-Tree index matching the most common access pattern:
-- "give me this ticker's prices in this date range."
CREATE INDEX idx_stock_prices_ticker_date
    ON stock_prices (ticker, price_date);

ANALYZE stock_prices;

SELECT pg_size_pretty(pg_relation_size('idx_stock_prices_ticker_date')) AS index_size;
