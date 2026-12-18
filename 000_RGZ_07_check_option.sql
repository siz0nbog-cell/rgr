ROLLBACK;
BEGIN;
SET LOCAL SESSION AUTHORIZATION skud_branch_1;
SET LOCAL ROLE skud_lr4_view;
SELECT app.set_session_ctx(1,101);
UPDATE lr4.active_person SET status='blocked' WHERE person_id=1;
