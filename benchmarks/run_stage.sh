#!/usr/bin/env bash
# Runs the 4 benchmark queries against stockdb and records EXPLAIN ANALYZE
# output + a summary CSV row per query. Usage: ./run_stage.sh <stage_name>
#
# Restarts postgres before the stage so shared_buffers (128MB, smaller than
# our 630MB table) starts cold for a fair comparison between stages. OS page
# cache is left warm across stages by design -- see REPORT.md for rationale.

set -euo pipefail

export PATH="/opt/homebrew/opt/postgresql@16/bin:$PATH"
STAGE="${1:?usage: run_stage.sh <stage_name>}"
OUTDIR="$(cd "$(dirname "$0")" && pwd)"
SUMMARY="$OUTDIR/summary.csv"

if [[ ! -f "$SUMMARY" ]]; then
    echo "stage,query,run,execution_time_ms,planning_time_ms" > "$SUMMARY"
fi

brew services restart postgresql@16 >/dev/null
sleep 2
until pg_isready -h localhost >/dev/null 2>&1; do sleep 1; done

QNAMES=(q1_single_ticker_year q2_single_ticker_full q3_month_all_tickers q4_quarter_aggregate)
QSQL=(
    "SELECT * FROM stock_prices WHERE ticker = 'T1000' AND price_date BETWEEN '2020-01-01' AND '2020-12-31';"
    "SELECT * FROM stock_prices WHERE ticker = 'T1000';"
    "SELECT * FROM stock_prices WHERE price_date BETWEEN '2015-06-01' AND '2015-06-30';"
    "SELECT ticker, AVG(close) AS avg_close, SUM(volume) AS total_volume FROM stock_prices WHERE price_date BETWEEN '2018-01-01' AND '2018-03-31' GROUP BY ticker;"
)

for i in "${!QNAMES[@]}"; do
    qname="${QNAMES[$i]}"
    query="${QSQL[$i]}"
    for run in 1 2 3; do
        outfile="$OUTDIR/${STAGE}_${qname}_run${run}.txt"
        psql -d stockdb -c "EXPLAIN (ANALYZE, BUFFERS, TIMING) $query" > "$outfile" 2>&1
        exec_ms=$(grep -oE "Execution Time: [0-9.]+" "$outfile" | grep -oE "[0-9.]+" || echo "NA")
        plan_ms=$(grep -oE "Planning Time: [0-9.]+" "$outfile" | grep -oE "[0-9.]+" || echo "NA")
        echo "$STAGE,$qname,$run,$exec_ms,$plan_ms" >> "$SUMMARY"
        echo "[$STAGE] $qname run $run: exec=${exec_ms}ms plan=${plan_ms}ms"
    done
done
