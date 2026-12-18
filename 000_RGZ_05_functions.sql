ROLLBACK;
BEGIN;
SET LOCAL SESSION AUTHORIZATION skud_operator_test;
SET LOCAL ROLE app_operator;
SELECT app.set_session_ctx(1,201);
SELECT * FROM app.issue_credential(1,'GUI-CARD-001');
SELECT * FROM app.grant_zone_access(1,1,
 clock_timestamp()+interval '10 years',
 clock_timestamp()+interval '10 years 1 day');
SELECT * FROM app.register_access_event(1,1,'entry','card',1);
