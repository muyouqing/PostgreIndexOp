-- BRIN index on price_date. Effective here because rows were loaded in
-- date-major order (see 02_generate_data.sql), so price_date has ~1.0
-- physical correlation -- each 1MB block range covers a narrow date span.
CREATE INDEX idx_stock_prices_date_brin
    ON stock_prices USING BRIN (price_date)
    WITH (pages_per_range = 32);

ANALYZE stock_prices;

SELECT pg_size_pretty(pg_relation_size('idx_stock_prices_date_brin')) AS index_size;
