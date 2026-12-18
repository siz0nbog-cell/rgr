ROLLBACK;
SELECT current_database(),count(*) AS persons FROM app.person;
