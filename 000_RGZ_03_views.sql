ROLLBACK;
BEGIN;
SET LOCAL SESSION AUTHORIZATION skud_branch_1;
SET LOCAL ROLE skud_lr4_view;
SELECT app.set_session_ctx(1,101);
SELECT person_id FROM (SELECT * FROM lr4.branch_report) AS report;
