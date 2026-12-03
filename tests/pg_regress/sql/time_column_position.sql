LOAD 'spiral';
CREATE EXTENSION IF NOT EXISTS spiral CASCADE;
SET client_min_messages = error;

-- The time column is not the first column of the table. The rewritten query must keep the
-- base table's column order, otherwise grouping by date_trunc('day', t) read another column.
CREATE TABLE tpos (
    event_id integer NOT NULL,
    user_id bigint NOT NULL,
    kind text NOT NULL,
    t timestamptz NOT NULL,
    amount integer DEFAULT 0 -- Spiral: sum
) WITH (spiral.frames = '1h,1d', spiral.tenant = 'user_id,kind');

INSERT INTO tpos
SELECT g, (g % 3) + 1, CASE WHEN g % 2 = 0 THEN 'a' ELSE 'b' END,
       '2024-01-01 00:00:00+00'::timestamptz + interval '37 min' * g, 10 + (g % 7)
FROM generate_series(0, 3000) g;
SELECT spiral_refresh('tpos');

SET TIME ZONE 'UTC';

-- Group by the time column, filtered on a tenant column.
CREATE TEMP TABLE on_rows AS
SELECT date_trunc('day', t) AS d, sum(amount) AS s FROM tpos WHERE kind = 'a' GROUP BY 1;
SET spiral.enable_planner_hook = off;
CREATE TEMP TABLE off_rows AS
SELECT date_trunc('day', t) AS d, sum(amount) AS s FROM tpos WHERE kind = 'a' GROUP BY 1;
RESET spiral.enable_planner_hook;

SELECT count(*) > 1 AS many_days FROM on_rows;
SELECT count(*) AS only_in_rollup FROM (SELECT * FROM on_rows EXCEPT SELECT * FROM off_rows) x;
SELECT count(*) AS only_in_raw FROM (SELECT * FROM off_rows EXCEPT SELECT * FROM on_rows) x;

-- Group by a tenant column that sits before the time column.
CREATE TEMP TABLE on_users AS
SELECT user_id, date_trunc('day', t) AS d, sum(amount) AS s FROM tpos GROUP BY 1, 2;
SET spiral.enable_planner_hook = off;
CREATE TEMP TABLE off_users AS
SELECT user_id, date_trunc('day', t) AS d, sum(amount) AS s FROM tpos GROUP BY 1, 2;
RESET spiral.enable_planner_hook;

SELECT count(*) > 3 AS many_groups FROM on_users;
SELECT count(*) AS only_in_rollup FROM (SELECT * FROM on_users EXCEPT SELECT * FROM off_users) x;
SELECT count(*) AS only_in_raw FROM (SELECT * FROM off_users EXCEPT SELECT * FROM on_users) x;
