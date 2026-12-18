\set ON_ERROR_STOP on
\pset pager off
BEGIN;
\echo === BUSINESS FUNCTIONS ===
SET SESSION AUTHORIZATION skud_operator_test;
SET ROLE app_operator;
SELECT app.set_session_ctx(1,201);
SELECT * FROM app.issue_credential(1,'RGZ-TEST-CARD-001');
SELECT * FROM app.grant_zone_access(1,1,clock_timestamp()+interval '10 years',clock_timestamp()+interval '10 years 1 day');
SELECT * FROM app.register_access_event(1,1,'entry','card',1);
RESET ROLE;
RESET SESSION AUTHORIZATION;
SELECT function_name,caller_role,input_params,success FROM audit.function_calls ORDER BY call_id DESC LIMIT 3;
ROLLBACK;
\echo === CHECK VS TRIGGER: 10000 ROWS, 3 REPEATS ===
BEGIN;
TRUNCATE stg.lr2_period_check,stg.lr2_period_trigger;
EXPLAIN (ANALYZE,BUFFERS,TIMING OFF) INSERT INTO stg.lr2_period_check(period_id,valid_from,valid_until) SELECT g, '2026-01-01'::timestamptz,'2026-01-02'::timestamptz FROM generate_series(1,10000) AS g;
EXPLAIN (ANALYZE,BUFFERS,TIMING OFF) INSERT INTO stg.lr2_period_trigger(period_id,valid_from,valid_until) SELECT g, '2026-01-01'::timestamptz,'2026-01-02'::timestamptz FROM generate_series(1,10000) AS g;
TRUNCATE stg.lr2_period_check,stg.lr2_period_trigger;
EXPLAIN (ANALYZE,BUFFERS,TIMING OFF) INSERT INTO stg.lr2_period_trigger(period_id,valid_from,valid_until) SELECT g, '2026-01-01'::timestamptz,'2026-01-02'::timestamptz FROM generate_series(1,10000) AS g;
EXPLAIN (ANALYZE,BUFFERS,TIMING OFF) INSERT INTO stg.lr2_period_check(period_id,valid_from,valid_until) SELECT g, '2026-01-01'::timestamptz,'2026-01-02'::timestamptz FROM generate_series(1,10000) AS g;
TRUNCATE stg.lr2_period_check,stg.lr2_period_trigger;
EXPLAIN (ANALYZE,BUFFERS,TIMING OFF) INSERT INTO stg.lr2_period_check(period_id,valid_from,valid_until) SELECT g, '2026-01-01'::timestamptz,'2026-01-02'::timestamptz FROM generate_series(1,10000) AS g;
EXPLAIN (ANALYZE,BUFFERS,TIMING OFF) INSERT INTO stg.lr2_period_trigger(period_id,valid_from,valid_until) SELECT g, '2026-01-01'::timestamptz,'2026-01-02'::timestamptz FROM generate_series(1,10000) AS g;
ROLLBACK;
\echo === RLS EXPLAIN: WITHOUT RLS ===
BEGIN;
ANALYZE app.person;
DROP INDEX IF EXISTS app.lr4_person_segment_status_idx;
ALTER TABLE app.person DISABLE ROW LEVEL SECURITY;
SET SESSION AUTHORIZATION rgz_writer_1;
SET ROLE app_writer;
EXPLAIN (ANALYZE,BUFFERS) SELECT person_id FROM app.person WHERE segment_id=1 AND status='active';
EXPLAIN (ANALYZE,BUFFERS) SELECT status,count(*) FROM app.person WHERE segment_id=1 GROUP BY status;
RESET ROLE;
RESET SESSION AUTHORIZATION;
\echo === RLS EXPLAIN: WITH RLS ===
ALTER TABLE app.person ENABLE ROW LEVEL SECURITY;
SET SESSION AUTHORIZATION rgz_writer_1;
SET ROLE app_writer;
EXPLAIN (ANALYZE,BUFFERS) SELECT person_id FROM app.person WHERE segment_id=1 AND status='active';
EXPLAIN (ANALYZE,BUFFERS) SELECT status,count(*) FROM app.person WHERE segment_id=1 GROUP BY status;
RESET ROLE;
RESET SESSION AUTHORIZATION;
\echo === RLS EXPLAIN: WITH INDEX ===
CREATE INDEX lr4_person_segment_status_idx ON app.person(segment_id,status);
ANALYZE app.person;
SET SESSION AUTHORIZATION rgz_writer_1;
SET ROLE app_writer;
EXPLAIN (ANALYZE,BUFFERS) SELECT person_id FROM app.person WHERE segment_id=1 AND status='active';
EXPLAIN (ANALYZE,BUFFERS) SELECT status,count(*) FROM app.person WHERE segment_id=1 GROUP BY status;
RESET ROLE;
RESET SESSION AUTHORIZATION;
ROLLBACK;


