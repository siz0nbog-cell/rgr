RESET ROLE;
RESET SESSION AUTHORIZATION;
SELECT function_name,caller_role,input_params,success
FROM audit.function_calls ORDER BY call_id DESC LIMIT 3;
