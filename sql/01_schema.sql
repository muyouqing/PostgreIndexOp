-- Schema for synthetic stock price time-series data.
-- Deliberately created WITHOUT secondary indexes so we can measure
-- an honest "before" baseline. Only the surrogate primary key exists.

DROP TABLE IF EXISTS stock_prices;

CREATE TABLE stock_prices (
    id          BIGSERIAL PRIMARY KEY,
    ticker      VARCHAR(8)      NOT NULL,
    price_date  DATE            NOT NULL,
    open        NUMERIC(12, 4)  NOT NULL,
    high        NUMERIC(12, 4)  NOT NULL,
    low         NUMERIC(12, 4)  NOT NULL,
    close       NUMERIC(12, 4)  NOT NULL,
    volume      BIGINT          NOT NULL
);

-- Note: the PRIMARY KEY above creates a unique B-Tree index on `id`,
-- which nothing in our query workload uses, so it does not bias the
-- baseline "no useful index" measurements.
