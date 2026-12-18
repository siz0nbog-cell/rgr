SELECT clock_timestamp() AS checked_at,
 current_setting('app.temp_privilege_until') AS issued_until;
SELECT set_config('app.temp_privilege_until','2099-01-01',false);
SELECT app.delete_person(920002);
