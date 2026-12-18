BEGIN;
INSERT INTO app.person
(person_id,employee_number,status,last_name,first_name,segment_id)
OVERRIDING SYSTEM VALUE VALUES
(920001,'GUI-1','active','Test','One',1),
(920002,'GUI-2','active','Test','Two',1),
(920003,'GUI-3','active','Test','Other',2);
SET LOCAL SESSION AUTHORIZATION rgz_writer_1;
SET LOCAL ROLE app_writer;
SELECT app.set_session_ctx(1,301);
SELECT app.request_temp_privilege('delete_person',1);
SELECT session_user AS caller,
 current_setting('app.temp_privilege_until') AS expires_at,
 app.delete_person(920001) AS own_deleted,
 app.delete_person(920003) AS foreign_deleted;
