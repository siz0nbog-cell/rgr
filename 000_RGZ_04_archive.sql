ROLLBACK;
BEGIN;
INSERT INTO audit.row_change_log
(changed_at,login_role,table_name,operation,old_data) VALUES
(clock_timestamp()-interval '40 days','rgz_writer_1','gui_old','DELETE','{}'),
(clock_timestamp(),'rgz_writer_1','gui_new','DELETE','{}');
SELECT audit.backup_audit_logs(30);
SELECT 'journal' AS source,table_name FROM audit.row_change_log
 WHERE table_name IN ('gui_old','gui_new')
UNION ALL
SELECT 'archive',table_name FROM audit.row_change_log_archive
 WHERE table_name IN ('gui_old','gui_new');
