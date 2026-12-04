#!/bin/sh
# A write that is still in flight while a refresh runs must not be lost.
#
# Needs two sessions at the same time, so it can not be a pg_regress file.
# Usage: PSQL="psql -h localhost -p 5432 -U postgres" tests/manual/changelog_lost_update.sh <database>
# The database needs shared_preload_libraries = 'spiral'. The script creates and drops the table `lost_update_demo`.
#
# Steps:
#   1. Row A is committed. The changelog has one row for its hour.
#   2. A second session inserts row B in the same changelog range (same scope, same 5 minutes) and keeps its transaction open.
#   3. A refresh runs. It reads the table (without B) and removes the changelog rows it has seen.
#   4. The second session commits.
#   5. The next refresh must bring the rollup to the raw sum. If B is missing, the changelog entry was lost.
set -eu
DB="${1:?usage: $0 <database>}"
PSQL="${PSQL:-psql}"
q() { $PSQL -d "$DB" -At -v ON_ERROR_STOP=1 -c "SET client_min_messages = error; SET TIME ZONE 'UTC'; $1"; }

q "DROP TABLE IF EXISTS lost_update_demo CASCADE" >/dev/null
q "CREATE EXTENSION IF NOT EXISTS spiral" >/dev/null
q "CREATE TABLE lost_update_demo (t timestamptz NOT NULL, user_id bigint NOT NULL, amount integer DEFAULT 0 -- Spiral: sum
) WITH (spiral.frames = '1h,1d', spiral.tenant = 'user_id')" >/dev/null
q "INSERT INTO lost_update_demo VALUES ('2026-01-01 10:05+00', 1, 100)" >/dev/null

q "BEGIN; INSERT INTO lost_update_demo VALUES ('2026-01-01 10:06+00', 1, 1000); SELECT pg_sleep(4); COMMIT" >/dev/null &
sleep 1.5
q "SELECT spiral_refresh('lost_update_demo')" >/dev/null
wait
q "SELECT spiral_refresh('lost_update_demo')" >/dev/null

raw=$(q "SET spiral.enable_planner_hook = off; SELECT sum(amount) FROM lost_update_demo" | tail -1)
roll=$(q "SET spiral.enable_planner_hook = off; SELECT sum(amount) FROM lost_update_demo_1h" | tail -1)
q "DROP TABLE lost_update_demo CASCADE" >/dev/null
echo "raw sum $raw, rollup sum $roll"
if [ "$raw" = "$roll" ]; then echo "OK"; else echo "FAILED: the rollup lost a write"; exit 1; fi
