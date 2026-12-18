\set ON_ERROR_STOP on
\pset pager off
CREATE FUNCTION pg_temp.expect_error(stmt text,expected text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE code text; msg text; BEGIN
 BEGIN EXECUTE stmt; EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS code=RETURNED_SQLSTATE,msg=MESSAGE_TEXT;
  IF code<>expected THEN RAISE EXCEPTION 'Unexpected SQLSTATE %, expected %: %',code,expected,msg; END IF;
  RETURN 'PASS '||code||': '||msg;
 END;
 RAISE EXCEPTION 'Expected error %, but operation succeeded: %',expected,stmt;
END $$;
\echo === 01 ENVIRONMENT AND SECURITY ===
SELECT version();
SELECT current_database(),clock_timestamp();
SELECT rolname,rolsuper,rolbypassrls FROM pg_roles WHERE rolname IN ('app_owner','app_writer','auditor');
SELECT c.relname,c.relrowsecurity,c.relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='app' AND c.relkind='r';
SELECT n.nspname,p.proname,pg_get_userbyid(p.proowner) owner,p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('app','audit') ORDER BY 1,2;
BEGIN;
INSERT INTO app.person(person_id,employee_number,status,last_name,first_name,segment_id) OVERRIDING SYSTEM VALUE VALUES
 (910001,'RGZ-910001','active','Тестовый','Первый',1),
 (910002,'RGZ-910002','active','Тестовый','Второй',1),
 (910003,'RGZ-910003','active','Тестовый','Чужой',2);
SET SESSION AUTHORIZATION rgz_writer_1;
SET ROLE app_writer;
\echo === 02 LOGIN AND CONTEXT ===
SELECT audit.log_connection();
SELECT app.set_session_ctx(1,301);
SELECT session_user,current_user,current_setting('app.segment_id'),current_setting('app.actor_id');
SELECT segment_id,count(*) FROM app.person GROUP BY segment_id;
SELECT pg_temp.expect_error('SELECT app.set_session_ctx(2,302)','42501');
SELECT set_config('app.segment_id','2',true);
SELECT count(*) AS forged_context_visible_rows FROM app.person;
SELECT app.set_session_ctx(1,301);
\echo === 03 JIT DENIED CASES ===
SELECT pg_temp.expect_error('SELECT app.delete_person(910001)','42501');
SELECT pg_temp.expect_error('SELECT app.request_temp_privilege(''unknown_operation'',1)','42501');
SELECT pg_temp.expect_error('SELECT app.request_temp_privilege(''delete_person'',0)','22023');
SELECT pg_temp.expect_error('SELECT app.request_temp_privilege(''delete_person'',61)','22023');
SELECT pg_temp.expect_error('DELETE FROM app.person WHERE person_id=910001','42501');
SELECT pg_temp.expect_error('UPDATE audit.temp_access_state SET expires_at=clock_timestamp()+interval ''1 day''','42501');
\echo === 04 JIT REQUEST AND EXECUTION ===
SELECT app.request_temp_privilege('delete_person',1) AS expires_at;
SELECT app.delete_person(910001) AS own_deleted;
SELECT app.delete_person(910003) AS foreign_deleted;
RESET ROLE;
RESET SESSION AUTHORIZATION;
SELECT caller_role,operation,expires_at-request_time AS ttl,backend_pid FROM audit.temp_access_log ORDER BY request_id DESC LIMIT 1;
SELECT login_role,operation,old_data,new_data FROM audit.row_change_log WHERE old_data->>'person_id'='910001' ORDER BY log_id DESC LIMIT 1;
SET SESSION AUTHORIZATION rgz_writer_1;
SET ROLE app_writer;
\echo === 05 REAL TTL EXPIRY: WAIT 61 SECONDS ===
SELECT clock_timestamp() AS wait_started;
SELECT pg_sleep(61);
SELECT clock_timestamp() AS wait_finished;
SELECT set_config('app.temp_privilege_until','2099-01-01 00:00:00+00',false);
SELECT pg_temp.expect_error('SELECT app.delete_person(910002)','42501');
SELECT count(*) AS own_row_still_exists FROM app.person WHERE person_id=910002;
RESET ROLE;
RESET SESSION AUTHORIZATION;
\echo === 06 AUDITOR AND READONLY AUDIT ===
SET ROLE auditor;
SELECT segment_id,count(*) FROM app.person GROUP BY segment_id ORDER BY segment_id;
SELECT caller_role,operation,expires_at FROM audit.temp_access_log ORDER BY request_id DESC LIMIT 1;
SELECT pg_temp.expect_error('DELETE FROM audit.temp_access_log','42501');
RESET ROLE;
\echo === 07 VIEWS: CHECK OPTION AND DETAIL ATTEMPT ===
SET SESSION AUTHORIZATION skud_branch_1;
SET ROLE skud_lr4_view;
SELECT app.set_session_ctx(1,101);
SELECT * FROM lr4.active_person ORDER BY person_id;
SELECT pg_temp.expect_error('UPDATE lr4.active_person SET status=''blocked'' WHERE person_id=1','44000');
SELECT segment_id,max(person_count) FROM lr4.branch_report GROUP BY segment_id HAVING max(person_count)>=3;
SELECT pg_temp.expect_error('SELECT person_id FROM (SELECT * FROM lr4.branch_report) AS report','42703');
SELECT pg_temp.expect_error('SELECT segment_id FROM lr4.branch_report GROUP BY segment_id HAVING EXISTS(SELECT FROM app.person)','42501');
RESET ROLE;
RESET SESSION AUTHORIZATION;
\echo === 08 UPDATE AUDIT ===
SET SESSION AUTHORIZATION rgz_writer_1;
SET ROLE app_writer;
SELECT app.set_session_ctx(1,301);
UPDATE app.person SET status='blocked' WHERE person_id=910002;
SELECT pg_temp.expect_error('UPDATE app.person SET segment_id=2 WHERE person_id=910002','42501');
INSERT INTO app.person(person_id,employee_number,status,last_name,first_name,segment_id) OVERRIDING SYSTEM VALUE VALUES(910004,'RGZ-910004','active','Тестовый','Вставка',1);
SELECT pg_temp.expect_error('INSERT INTO app.person(person_id,employee_number,status,last_name,first_name,segment_id) OVERRIDING SYSTEM VALUE VALUES(910005,''RGZ-910005'',''active'',''Тестовый'',''Чужой'',2)','42501');
RESET ROLE;
RESET SESSION AUTHORIZATION;
SELECT login_role,operation,old_data,new_data FROM audit.row_change_log WHERE old_data->>'person_id'='910002' ORDER BY log_id DESC LIMIT 1;
SELECT username,client_ip FROM audit.login_log ORDER BY login_id DESC LIMIT 1;
\echo === 09 ARCHIVE ===
INSERT INTO audit.row_change_log(changed_at,login_role,table_name,operation,old_data) VALUES
 (clock_timestamp()-interval '40 days','rgz_writer_1','rgz_old','DELETE','{}'),
 (clock_timestamp(),'rgz_writer_1','rgz_new','DELETE','{}');
SELECT table_name,changed_at FROM audit.row_change_log WHERE table_name IN ('rgz_old','rgz_new');
SELECT audit.backup_audit_logs(30) AS moved_count;
SELECT 'journal' AS source,table_name FROM audit.row_change_log WHERE table_name IN ('rgz_old','rgz_new')
UNION ALL SELECT 'archive',table_name FROM audit.row_change_log_archive WHERE table_name IN ('rgz_old','rgz_new');
ROLLBACK;
\echo === ALL TEST FIXTURES ROLLED BACK ===

