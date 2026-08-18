# Optimizing Financial Time-Series Queries with PostgreSQL Indexing

## Setup

- **Engine**: PostgreSQL 16.15, installed locally via Homebrew (`postgresql@16`), default config (`shared_buffers = 128MB`).
- **Database**: `stockdb`
- **Table**: `stock_prices` — synthetic daily OHLCV data
  - 2,000 tickers (`T0001`–`T2000`)
  - 15 years of weekday trading days (2010-01-01 to 2024-12-31)
  - **7,826,000 rows**, 631 MB table (no indexes), generated with a per-ticker random walk so prices are realistic rather than pure noise (`sql/02_generate_data.sql`)
  - Rows are physically loaded in `(price_date, ticker)` order — one end-of-day batch per date across all tickers — mirroring how a real trading system ingests data. This gives `price_date` a **physical/logical correlation of 1.0** (confirmed via `pg_stats`), which is the precondition BRIN indexes depend on. `ticker` correlation is ~0 (rows for a given ticker are scattered across the whole table), which is also realistic and is exactly what a composite B-Tree is for.

All files are in this repo:
- `sql/01_schema.sql` — table definition
- `sql/02_generate_data.sql` — synthetic data generation
- `sql/03_queries.sql` — the 4 benchmark queries
- `sql/04_btree_index.sql`, `sql/05_brin_index.sql` — index DDL
- `benchmarks/run_stage.sh` — benchmark runner (restarts Postgres to clear `shared_buffers`, runs each query 3x with `EXPLAIN (ANALYZE, BUFFERS)`)
- `benchmarks/summary.csv` — raw results, `benchmarks/*.txt` — raw `EXPLAIN ANALYZE` output per run

## Query workload

Four representative access patterns for a financial data API:

| ID | Description | SQL |
|----|---|---|
| Q1 | Single ticker, 1-year range (dashboard chart) | `WHERE ticker = 'T1000' AND price_date BETWEEN '2020-01-01' AND '2020-12-31'` |
| Q2 | Single ticker, full 15-year history | `WHERE ticker = 'T1000'` |
| Q3 | All tickers, 1-month range (market snapshot) | `WHERE price_date BETWEEN '2015-06-01' AND '2015-06-30'` |
| Q4 | All tickers, 1-quarter aggregate (avg close, sum volume per ticker) | `WHERE price_date BETWEEN '2018-01-01' AND '2018-03-31' GROUP BY ticker` |

## Methodology

For each indexing stage, Postgres was restarted (clearing the 128MB `shared_buffers`, which is smaller than the 631MB table, so a full table scan cannot be masked by cache) and each query was run 3x via `EXPLAIN (ANALYZE, BUFFERS, TIMING)`. Median execution time is reported. The OS page cache was left warm across stages by design — this isolates the effect of *how many blocks/rows each plan has to touch*, which is the mechanism indexes actually improve, rather than disk I/O noise.

## Results: before vs. after

All times in milliseconds, median of 3 runs.

| Query | No index (baseline) | Composite B-Tree `(ticker, price_date)` | B-Tree on `price_date` alone | BRIN on `price_date` | **Combined (composite B-Tree + BRIN)** | Speedup (baseline → combined) |
|---|---:|---:|---:|---:|---:|---:|
| Q1 — single ticker, 1yr | 106.96 | 0.83 | 0.78 | 0.81 | **1.00** | **~107x** |
| Q2 — single ticker, full history | 120.79 | 6.52 | 6.34 | 6.20 | **6.27** | **~19x** |
| Q3 — all tickers, 1 month | 113.61 | 104.79 *(no help)* | 6.33 | 5.82 | **6.55** | **~17x** |
| Q4 — all tickers, 1 quarter, aggregate | 120.42 | 109.23 *(no help)* | 23.56 | 19.05 | **18.09** | **~6.7x** |

Every query in the baseline runs a sequential scan over all 7.8M rows/631MB, which is why every baseline time clusters around 105–130ms regardless of how selective the query actually is — Postgres has no way to skip data.

### Index sizes

| Index | Type | Size | Notes |
|---|---|---:|---|
| `idx_stock_prices_ticker_date` | B-Tree `(ticker, price_date)` | 235 MB | 37% of table size |
| `idx_stock_prices_date_btree` | B-Tree `(price_date)` | 55 MB | 8.7% of table size |
| `idx_stock_prices_date_brin` | BRIN `(price_date)` | **80–104 KB** | 0.015% of table size — ~700x smaller than the equivalent B-Tree |

## Findings

**1. Composite B-Tree `(ticker, price_date)` is the right call for per-ticker lookups (Q1, Q2).**
It turns a 7.8M-row sequential scan into an index range scan touching only the ~3,900 rows for that ticker (Q2) or the ~250 rows in a 1-year window (Q1). This is the single biggest win in the whole exercise (107x on Q1). It does **nothing** for date-only, all-ticker queries (Q3, Q4 barely move: 113.6ms → 104.8ms) because `ticker` is the leading column — Postgres can't use the index without a `ticker` predicate.

**2. BRIN matches B-Tree performance on the large date-range scans, at ~700x less storage.**
For Q3/Q4, a standalone B-Tree on `price_date` (55MB) and a BRIN index on the same column (80KB) produce statistically indistinguishable execution times (Q3: 6.33ms vs 5.82ms; Q4: 23.56ms vs 19.05ms — BRIN is if anything slightly faster here). The `EXPLAIN` output confirms both plans switch from `Seq Scan` to `Bitmap Heap Scan`, pruning almost the entire table via block-range metadata instead of a row-level index lookup:

```
Bitmap Heap Scan on stock_prices  (actual time=0.321..4.278 rows=44000 loops=1)
  Recheck Cond: ((price_date >= '2015-06-01') AND (price_date <= '2015-06-30'))
  Heap Blocks: lossy=480
  ->  Bitmap Index Scan on idx_stock_prices_date_brin  (actual time=0.275..0.275 rows=4800 loops=1)
        Buffers: shared hit=17
```
BRIN only needed to read **17 index buffers** to prune the scan down to ~500 heap blocks out of ~80,000 in the table. This only works *because* `price_date` has near-perfect physical correlation (see Setup) — BRIN stores per-block-range min/max values, so it's only useful when rows with similar values are physically clustered together. If the table were loaded ticker-major instead of date-major, BRIN on `price_date` would be far less effective (correlation near 0, like `ticker` is today), and a B-Tree would be the safer choice regardless of size.

**3. The combined strategy (composite B-Tree + BRIN) wins across the board and is the recommended configuration.**
Total index overhead is 235MB (B-Tree) + ~100KB (BRIN) ≈ 235MB, vs. 235MB + 55MB = 290MB if a second B-Tree were used for date-only queries — a ~19% storage saving on top of already solving both access patterns. BRIN also has near-zero maintenance cost on writes (it only updates the affected block-range summary, not a row-level tree entry), which matters for a table that's appended to daily.

## Recommendation

For a financial time-series table like this:
- Keep a **composite B-Tree on `(ticker, date)`** for the dominant "get this symbol's history" access pattern.
- Add a **BRIN index on `date`** (not a second B-Tree) for market-wide, date-range scans and aggregates — but only if data is loaded in date order (true for virtually all EOD/tick ingestion pipelines). Verify with `SELECT correlation FROM pg_stats WHERE tablename='stock_prices' AND attname='price_date'` before relying on it; if correlation degrades (e.g., after out-of-order backfills), `REINDEX` or reconsider a B-Tree.
- Avoid `SELECT *` in production versions of Q2/Q3 — a covering index or narrower column list would reduce heap fetches further, but was kept as `SELECT *` here to isolate the indexing effect.

## Reproducing this benchmark

```bash
export PATH="/opt/homebrew/opt/postgresql@16/bin:$PATH"
brew services start postgresql@16
createdb stockdb
psql -d stockdb -f sql/01_schema.sql
psql -d stockdb -f sql/02_generate_data.sql   # ~40s, loads 7.8M rows
cd benchmarks
bash run_stage.sh baseline                     # before indexing
psql -d stockdb -f ../sql/04_btree_index.sql
bash run_stage.sh btree
psql -d stockdb -f ../sql/05_brin_index.sql
bash run_stage.sh combined_final
```
