# IndexPostgreSQL — Financial Data Query Indexing Benchmark

A self-contained experiment comparing PostgreSQL indexing strategies (composite
B-Tree vs. BRIN) for time-series stock price queries, using a local Postgres
instance and 7.8M rows of synthetic OHLCV data.

**Full write-up with results, `EXPLAIN` plans, and recommendations: [REPORT.md](REPORT.md).**
This file only covers what the project is and how to run it.

## What's in here

```
sql/
  01_schema.sql          table definition (stock_prices)
  02_generate_data.sql   generates ~7.8M rows of synthetic daily OHLCV data
  03_queries.sql         the 4 benchmark queries, as plain EXPLAIN ANALYZE
  04_btree_index.sql     composite B-Tree index on (ticker, price_date)
  05_brin_index.sql      BRIN index on price_date
benchmarks/
  run_stage.sh           runs the 4 queries 3x each via EXPLAIN ANALYZE, logs results
  summary.csv            every run's execution/planning time (stage, query, run)
  *.txt                  raw EXPLAIN (ANALYZE, BUFFERS) output per run
REPORT.md                methodology, before/after results, findings, recommendation
```

## Prerequisites

- macOS with [Homebrew](https://brew.sh)
- `postgresql@16` installed via Homebrew (already installed if you're picking this
  project back up — see below to check)

## 1. Start PostgreSQL

The Homebrew formula is keg-only, so its binaries aren't on `PATH` by default:

```bash
export PATH="/opt/homebrew/opt/postgresql@16/bin:$PATH"
brew services start postgresql@16   # starts now + on login
pg_isready -h localhost             # should print "accepting connections"
```

To check whether it's already running: `brew services list | grep postgresql`.

Connection details (local dev only — see note below):

| | |
|---|---|
| Host | `localhost` / `127.0.0.1` |
| Port | `5432` |
| User | `quanliu` (your macOS user — Postgres superuser here) |
| Password | none (see **Auth** below) |
| Database | `stockdb` |

```bash
psql -d stockdb   # connect
```

**Auth note:** `pg_hba.conf` is set to `trust` for local/loopback connections, so
no password is needed. This is fine for a local experiment but is **not** safe to
expose beyond localhost or use in production.

## 2. Build the database (first time only)

If `stockdb` doesn't exist yet or you want to rebuild from scratch:

```bash
export PATH="/opt/homebrew/opt/postgresql@16/bin:$PATH"
createdb stockdb                        # skip if it already exists
psql -d stockdb -f sql/01_schema.sql    # (re)creates stock_prices, drops indexes
psql -d stockdb -f sql/02_generate_data.sql   # ~40s, loads 7.826M rows
```

Check it worked:

```bash
psql -d stockdb -c "SELECT count(*) FROM stock_prices;"   # expect 7826000
```

If `stockdb` already exists with data loaded (check with the `count(*)` above),
skip straight to step 3 — the indexes described in REPORT.md may or may not be
applied yet; see step 4 to check.

## 3. Apply the indexes

```bash
psql -d stockdb -f sql/04_btree_index.sql   # composite B-Tree (ticker, price_date)
psql -d stockdb -f sql/05_brin_index.sql    # BRIN (price_date)
```

This is the recommended final configuration (see REPORT.md's "Recommendation"
section for why).

## 4. Check current state

```bash
psql -d stockdb -c "\di+"
```

Expect to see `idx_stock_prices_ticker_date` (B-Tree, ~235MB) and
`idx_stock_prices_date_brin` (BRIN, ~100KB) alongside the primary key index.

## 5. Re-run the benchmark

```bash
cd benchmarks
bash run_stage.sh <stage_name>
```

`<stage_name>` is just a label used to tag the output files/CSV rows (e.g.
`combined_final`) — it doesn't change what indexes exist, so create/drop indexes
yourself between stages if you want to compare configurations (see REPORT.md's
"Reproducing this benchmark" section for the exact sequence used to produce the
numbers in the report). The script:

1. Restarts Postgres (clears `shared_buffers` for a fair comparison)
2. Runs each of the 4 queries in `run_stage.sh` 3x with `EXPLAIN (ANALYZE, BUFFERS, TIMING)`
3. Appends `stage,query,run,execution_time_ms,planning_time_ms` rows to `summary.csv`
4. Saves full `EXPLAIN` output to `benchmarks/<stage>_<query>_run<N>.txt`

## Resetting everything

```bash
export PATH="/opt/homebrew/opt/postgresql@16/bin:$PATH"
dropdb stockdb
brew services stop postgresql@16   # stop the local server entirely
```

To fully remove Postgres from the machine: `brew uninstall postgresql@16` (data
directory lives at `/opt/homebrew/var/postgresql@16`).
