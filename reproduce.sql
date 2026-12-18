-- РГЗ: единый сценарий PostgreSQL 18. Запуск администратором: psql -X -d postgres -f reproduce.sql
-- Создаёт новую базу rgz_skud_rebuild; существующие учебные базы не изменяет.
-- Все исходные строки сгенерированы искусственно. Паролей в сценарии нет.
\set ON_ERROR_STOP on
DO $roles$ BEGIN
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='app_owner') THEN CREATE ROLE app_owner NOLOGIN NOSUPERUSER NOBYPASSRLS; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='app_reader') THEN CREATE ROLE app_reader NOLOGIN NOSUPERUSER NOBYPASSRLS; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='app_writer') THEN CREATE ROLE app_writer NOLOGIN NOSUPERUSER NOBYPASSRLS; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='auditor') THEN CREATE ROLE auditor NOLOGIN NOSUPERUSER NOBYPASSRLS; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='app_operator') THEN CREATE ROLE app_operator NOLOGIN NOSUPERUSER NOBYPASSRLS; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='dml_admin') THEN CREATE ROLE dml_admin NOLOGIN NOSUPERUSER NOBYPASSRLS; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='security_admin') THEN CREATE ROLE security_admin NOLOGIN NOSUPERUSER NOBYPASSRLS; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='skud_lr4_view') THEN CREATE ROLE skud_lr4_view LOGIN NOINHERIT NOSUPERUSER NOBYPASSRLS; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='skud_branch_1') THEN CREATE ROLE skud_branch_1 LOGIN NOINHERIT NOSUPERUSER NOBYPASSRLS; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='skud_branch_2') THEN CREATE ROLE skud_branch_2 LOGIN NOINHERIT NOSUPERUSER NOBYPASSRLS; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='skud_operator_test') THEN CREATE ROLE skud_operator_test LOGIN NOINHERIT NOSUPERUSER NOBYPASSRLS; END IF;
END $roles$;

DO $security$ BEGIN
 IF EXISTS(SELECT FROM pg_roles WHERE rolname='app_owner' AND (rolsuper OR rolbypassrls))
 OR pg_has_role('app_writer','app_owner','MEMBER') THEN
 RAISE EXCEPTION 'Unsafe existing roles: app_owner must not bypass RLS or be granted to app_writer';
 END IF;
END $security$;
SELECT 'CREATE DATABASE rgz_skud_rebuild TEMPLATE template0' WHERE NOT EXISTS(SELECT FROM pg_database WHERE datname='rgz_skud_rebuild')
\gexec
REVOKE CONNECT ON DATABASE rgz_skud_rebuild FROM PUBLIC;
\connect rgz_skud_rebuild
DO $$ BEGIN IF to_regclass('app.person') IS NOT NULL THEN RAISE EXCEPTION 'Database already populated: use a new empty database'; END IF; END $$;
--
-- PostgreSQL database dump
--

\restrict X0FQApJE1dVCcjdZWOGjv9o9sqQxnd7h2jcyV6MgjPeq40zWcEGsI1XNAp8ZoAb

-- Dumped from database version 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
-- Dumped by pg_dump version 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: app; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA app;


--
-- Name: SCHEMA app; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA app IS 'Бизнес-данные СКУД';


--
-- Name: audit; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA audit;


--
-- Name: SCHEMA audit; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA audit IS 'Журналы аудита';


--
-- Name: lr4; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA lr4;


--
-- Name: ref; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA ref;


--
-- Name: SCHEMA ref; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA ref IS 'Справочники СКУД и pgcrypto';


--
-- Name: stg; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA stg;


--
-- Name: SCHEMA stg; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA stg IS 'Резерв для временных и обслуживающих объектов';


--
-- Name: active_segment(); Type: FUNCTION; Schema: app; Owner: -
--

CREATE FUNCTION app.active_segment() RETURNS integer
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $$
    SELECT m.segment_id
    FROM ref.segment_login AS m
    WHERE m.login_role = session_user
      AND (
          (coalesce(current_setting('app.segment_id', true), '') = ''
           AND coalesce(current_setting('app.actor_id', true), '') = '')
          OR
          (m.segment_id::text = current_setting('app.segment_id', true)
           AND m.actor_id::text = current_setting('app.actor_id', true))
      );
$$;


--
-- Name: ensure_access_event_time_index(); Type: FUNCTION; Schema: app; Owner: -
--

CREATE FUNCTION app.ensure_access_event_time_index() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'app', 'pg_temp'
    AS $$
BEGIN
    CREATE INDEX IF NOT EXISTS access_event_time_idx ON app.access_event(event_time DESC);
END;
$$;


--
-- Name: FUNCTION ensure_access_event_time_index(); Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON FUNCTION app.ensure_access_event_time_index() IS 'Разрешённая DDL-операция ddl_admin: создание индекса времени событий';


--
-- Name: grant_zone_access(integer, integer, timestamp with time zone, timestamp with time zone); Type: FUNCTION; Schema: app; Owner: -
--

CREATE FUNCTION app.grant_zone_access(p_person_id integer, p_zone_id integer, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone) RETURNS TABLE(success boolean, message text, new_grant_id integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'app', 'public', 'pg_temp'
    AS $$
DECLARE
    v_caller name;
    v_status varchar(255);
    v_grant_id integer;
    v_success boolean := false;
    v_message text;
BEGIN
    v_caller := COALESCE(
        NULLIF(current_setting('role'), 'none'),
        session_user::text
    )::name;

    IF p_person_id IS NULL OR p_person_id <= 0 THEN
        v_message := 'Код сотрудника должен быть положительным числом';

    ELSIF p_zone_id IS NULL OR p_zone_id <= 0 THEN
        v_message := 'Код зоны должен быть положительным числом';

    ELSIF p_valid_from IS NULL OR p_valid_until IS NULL THEN
        v_message := 'Начало и окончание действия должны быть указаны';

    ELSIF NOT isfinite(p_valid_from)
       OR NOT isfinite(p_valid_until) THEN
        v_message := 'Срок действия должен содержать конечные даты';

    ELSIF p_valid_until <= p_valid_from THEN
        v_message := 'Окончание действия должно быть позже начала';

    ELSE
        -- Вызовы функции для одного сотрудника выполняются
        -- последовательно, чтобы не выдать пересекающиеся периоды.
        SELECT p.status
        INTO v_status
        FROM app.person AS p
        WHERE p.person_id = p_person_id
        FOR UPDATE;

        IF NOT FOUND THEN
            v_message := 'Сотрудник не найден';

        ELSIF v_status <> 'active' THEN
            v_message := 'Доступ можно назначить только активному сотруднику';

        ELSE
            PERFORM z.zone_id
            FROM ref.access_zone AS z
            WHERE z.zone_id = p_zone_id
            FOR KEY SHARE;

            IF NOT FOUND THEN
                v_message := 'Зона доступа не найдена';

            ELSIF EXISTS (
                SELECT 1
                FROM app.access_grant AS g
                WHERE g.person_id = p_person_id
                  AND g.zone_id = p_zone_id
                  AND g.valid_from < p_valid_until
                  AND p_valid_from < g.valid_until
            ) THEN
                v_message := 'Срок пересекается с существующим разрешением';

            ELSE
                INSERT INTO app.access_grant (
                    person_id,
                    zone_id,
                    valid_from,
                    valid_until
                )
                VALUES (
                    p_person_id,
                    p_zone_id,
                    p_valid_from,
                    p_valid_until
                )
                RETURNING grant_id INTO v_grant_id;

                v_success := true;
                v_message := 'Разрешение доступа успешно создано';
            END IF;
        END IF;
    END IF;

    INSERT INTO audit.function_calls (
        function_name,
        caller_role,
        input_params,
        success
    )
    VALUES (
        'app.grant_zone_access',
        v_caller,
        jsonb_build_object(
            'person_id', p_person_id,
            'zone_id', p_zone_id,
            'valid_from', p_valid_from,
            'valid_until', p_valid_until
        ),
        v_success
    );

    RETURN QUERY
    SELECT v_success, v_message, v_grant_id;
END;
$$;


--
-- Name: FUNCTION grant_zone_access(p_person_id integer, p_zone_id integer, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone); Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON FUNCTION app.grant_zone_access(p_person_id integer, p_zone_id integer, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone) IS 'Назначение доступа активному сотруднику с проверкой срока, пересечений и журналированием';


--
-- Name: issue_credential(integer, text); Type: FUNCTION; Schema: app; Owner: -
--

CREATE FUNCTION app.issue_credential(p_person_id integer, p_card_number text) RETURNS TABLE(success boolean, message text, new_credential_id integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'app', 'public', 'pg_temp'
    AS $$
DECLARE
    v_caller name;
    v_status varchar(255);
    v_card_number text;
    v_credential_id integer;
    v_success boolean := false;
    v_message text;
BEGIN
    -- current_user внутри SECURITY DEFINER является владельцем.
    -- Исходная активная роль определяется по настройке SET ROLE.
    v_caller := COALESCE(
        NULLIF(current_setting('role'), 'none'),
        session_user::text
    )::name;

    v_card_number := btrim(p_card_number);

    IF p_person_id IS NULL OR p_person_id <= 0 THEN
        v_message := 'Код сотрудника должен быть положительным числом';

    ELSIF v_card_number IS NULL OR v_card_number = '' THEN
        v_message := 'Номер пропуска не должен быть пустым';

    ELSIF char_length(v_card_number) > 255 THEN
        v_message := 'Номер пропуска не должен превышать 255 символов';

    ELSE
        -- Блокировка защищает состояние сотрудника
        -- от изменения другой транзакцией во время выдачи.
        SELECT p.status
        INTO v_status
        FROM app.person AS p
        WHERE p.person_id = p_person_id
        FOR UPDATE;

        IF NOT FOUND THEN
            v_message := 'Сотрудник с указанным кодом не найден';

        ELSIF v_status <> 'active' THEN
            v_message := 'Пропуск можно выдать только активному сотруднику';

        ELSE
            INSERT INTO app.credential (
                person_id,
                card_number,
                status
            )
            VALUES (
                p_person_id,
                v_card_number,
                'active'
            )
            ON CONFLICT (card_number) DO NOTHING
            RETURNING credential_id INTO v_credential_id;

            IF v_credential_id IS NULL THEN
                v_message := 'Пропуск с таким номером уже существует';
            ELSE
                v_success := true;
                v_message := 'Пропуск успешно выдан';
            END IF;
        END IF;
    END IF;

    INSERT INTO audit.function_calls (
        function_name,
        caller_role,
        input_params,
        success
    )
    VALUES (
        'app.issue_credential',
        v_caller,
        jsonb_build_object(
            'person_id', p_person_id,
            'card_number_supplied', p_card_number IS NOT NULL,
            'card_number_length', char_length(v_card_number)
        ),
        v_success
    );

    RETURN QUERY
    SELECT v_success, v_message, v_credential_id;
END;
$$;


--
-- Name: FUNCTION issue_credential(p_person_id integer, p_card_number text); Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON FUNCTION app.issue_credential(p_person_id integer, p_card_number text) IS 'Выдача пропуска активному сотруднику с проверкой параметров и журналированием результата';


--
-- Name: register_access_event(integer, integer, text, text, integer); Type: FUNCTION; Schema: app; Owner: -
--

CREATE FUNCTION app.register_access_event(p_person_id integer, p_point_id integer, p_direction text, p_method text, p_credential_id integer DEFAULT NULL::integer) RETURNS TABLE(success boolean, message text, new_event_id integer, access_result text)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'app', 'public', 'pg_temp'
    AS $$
DECLARE
    v_caller name;
    v_person_status text;
    v_card_status text;
    v_card_owner integer;
    v_zone_id integer;
    v_time timestamptz;
    v_event_id integer;
    v_result text;
    v_message text;
    v_success boolean := false;
BEGIN
    v_caller := COALESCE(
        NULLIF(current_setting('role'), 'none'),
        session_user::text
    )::name;

    IF p_person_id IS NULL OR p_person_id <= 0 THEN
        v_message := 'Некорректный код сотрудника';

    ELSIF p_point_id IS NULL OR p_point_id <= 0 THEN
        v_message := 'Некорректный код точки доступа';

    ELSIF p_direction IS NULL
       OR p_direction NOT IN ('entry', 'exit') THEN
        v_message := 'Направление должно быть entry или exit';

    ELSIF p_method IS NULL
       OR p_method NOT IN ('card', 'biometric') THEN
        v_message := 'Способ идентификации должен быть card или biometric';

    ELSIF p_method = 'card'
       AND (p_credential_id IS NULL OR p_credential_id <= 0) THEN
        v_message := 'Для карточного прохода необходимо указать пропуск';

    ELSIF p_method = 'biometric'
       AND p_credential_id IS NOT NULL THEN
        v_message := 'Для биометрического прохода пропуск не указывается';

    ELSE
        SELECT p.status
        INTO v_person_status
        FROM app.person AS p
        WHERE p.person_id = p_person_id
        FOR SHARE;

        IF NOT FOUND THEN
            v_message := 'Сотрудник не найден';
        ELSE
            SELECT a.zone_id
            INTO v_zone_id
            FROM ref.access_point AS a
            WHERE a.point_id = p_point_id
            FOR SHARE;

            IF NOT FOUND THEN
                v_message := 'Точка доступа не найдена';
            END IF;
        END IF;

        IF v_message IS NULL AND p_method = 'card' THEN
            SELECT c.person_id, c.status
            INTO v_card_owner, v_card_status
            FROM app.credential AS c
            WHERE c.credential_id = p_credential_id
            FOR SHARE;

            IF NOT FOUND THEN
                v_message := 'Пропуск не найден';
            ELSIF v_card_owner <> p_person_id THEN
                v_message := 'Пропуск принадлежит другому сотруднику';
            END IF;
        END IF;

        IF v_message IS NULL THEN
            v_time := clock_timestamp();

            IF v_person_status <> 'active' THEN
                v_result := 'denied';
                v_message := 'Проход запрещён: сотрудник неактивен';

            ELSIF p_method = 'card'
               AND v_card_status <> 'active' THEN
                v_result := 'denied';
                v_message := 'Проход запрещён: пропуск неактивен';

            ELSIF p_method = 'biometric'
               AND NOT EXISTS (
                   SELECT 1
                   FROM app.biometric_template AS b
                   WHERE b.person_id = p_person_id
               ) THEN
                v_result := 'denied';
                v_message := 'Проход запрещён: биометрический шаблон отсутствует';

            ELSE
                -- Проверяется разрешение на момент регистрации.
                PERFORM g.grant_id
                FROM app.access_grant AS g
                WHERE g.person_id = p_person_id
                  AND g.zone_id = v_zone_id
                  AND g.valid_from <= v_time
                  AND v_time < g.valid_until
                FOR SHARE;

                IF FOUND THEN
                    v_result := 'allowed';
                    v_message := 'Проход разрешён';
                ELSE
                    v_result := 'denied';
                    v_message := 'Проход запрещён: нет действующего разрешения';
                END IF;
            END IF;

            INSERT INTO app.access_event (
                person_id,
                credential_id,
                point_id,
                event_time,
                direction,
                result,
                identification_method
            )
            VALUES (
                p_person_id,
                p_credential_id,
                p_point_id,
                v_time,
                p_direction,
                v_result,
                p_method
            )
            RETURNING event_id INTO v_event_id;

            v_success := true;
        END IF;
    END IF;

    INSERT INTO audit.function_calls (
        function_name,
        caller_role,
        input_params,
        success
    )
    VALUES (
        'app.register_access_event',
        v_caller,
        jsonb_build_object(
            'person_id', p_person_id,
            'point_id', p_point_id,
            'direction', p_direction,
            'identification_method', p_method,
            'credential_id', p_credential_id
        ),
        v_success
    );

    RETURN QUERY
    SELECT v_success, v_message, v_event_id, v_result;
END;
$$;


--
-- Name: FUNCTION register_access_event(p_person_id integer, p_point_id integer, p_direction text, p_method text, p_credential_id integer); Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON FUNCTION app.register_access_event(p_person_id integer, p_point_id integer, p_direction text, p_method text, p_credential_id integer) IS 'Регистрация попытки прохода с вычислением результата доступа и журналированием вызова';


--
-- Name: set_session_ctx(integer, integer); Type: FUNCTION; Schema: app; Owner: -
--

CREATE FUNCTION app.set_session_ctx(p_segment_id integer, p_actor_id integer) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM ref.segment_login AS m
        WHERE m.login_role = session_user
          AND m.segment_id = p_segment_id
          AND m.actor_id = p_actor_id
    ) THEN
        RAISE EXCEPTION 'Контекст недоступен для логина %', session_user
            USING ERRCODE = '42501';
    END IF;

    PERFORM set_config('app.segment_id', p_segment_id::text, true);
    PERFORM set_config('app.actor_id', p_actor_id::text, true);
END;
$$;


--
-- Name: backup_audit_logs(integer); Type: FUNCTION; Schema: audit; Owner: -
--

CREATE FUNCTION audit.backup_audit_logs(days_interval integer) RETURNS bigint
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $$
DECLARE
    moved_count bigint;
BEGIN
    IF days_interval IS NULL OR days_interval < 1 THEN
        RAISE EXCEPTION
            'Период хранения должен быть положительным';
    END IF;

    WITH moved AS (
        DELETE FROM audit.row_change_log
        WHERE changed_at <
            statement_timestamp()
            - make_interval(days => days_interval)

        RETURNING
            log_id,
            changed_at,
            login_role,
            table_name,
            operation,
            old_data,
            new_data
    )
    INSERT INTO audit.row_change_log_archive (
        log_id,
        changed_at,
        login_role,
        table_name,
        operation,
        old_data,
        new_data
    )
    SELECT
        log_id,
        changed_at,
        login_role,
        table_name,
        operation,
        old_data,
        new_data
    FROM moved;

    GET DIAGNOSTICS moved_count = ROW_COUNT;

    RETURN moved_count;
END;
$$;


--
-- Name: lr4_log_row_change(); Type: FUNCTION; Schema: audit; Owner: -
--

CREATE FUNCTION audit.lr4_log_row_change() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $$
DECLARE
    key_name text := TG_ARGV[0];
    old_row jsonb := to_jsonb(OLD);
    new_row jsonb;
BEGIN
    IF TG_OP = 'UPDATE' THEN
        new_row := to_jsonb(NEW);
    END IF;

    INSERT INTO audit.row_change_log (
        login_role,
        table_name,
        operation,
        old_data,
        new_data
    )
    VALUES (
        session_user,
        TG_TABLE_SCHEMA || '.' || TG_TABLE_NAME,
        TG_OP,

        jsonb_strip_nulls(jsonb_build_object(
            key_name, old_row -> key_name,
            'segment_id', old_row -> 'segment_id',
            'status', old_row -> 'status',
            'card_number',
                CASE
                    WHEN old_row ? 'card_number' THEN '***'
                END,
            'employee_number',
                CASE
                    WHEN old_row ? 'employee_number' THEN '***'
                END
        )),

        CASE
            WHEN TG_OP = 'UPDATE' THEN
                jsonb_strip_nulls(jsonb_build_object(
                    key_name, new_row -> key_name,
                    'segment_id', new_row -> 'segment_id',
                    'status', new_row -> 'status',
                    'card_number',
                        CASE
                            WHEN new_row ? 'card_number' THEN '***'
                        END,
                    'employee_number',
                        CASE
                            WHEN new_row ? 'employee_number' THEN '***'
                        END
                ))
        END
    );

    RETURN NULL;
END;
$$;


--
-- Name: write_change_log(); Type: FUNCTION; Schema: audit; Owner: -
--

CREATE FUNCTION audit.write_change_log() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'app', 'public', 'pg_temp'
    AS $$
DECLARE changed_record_id integer;
BEGIN
    IF TG_OP = 'DELETE' THEN
        changed_record_id := (to_jsonb(OLD) ->> TG_ARGV[0])::integer;
    ELSE
        changed_record_id := (to_jsonb(NEW) ->> TG_ARGV[0])::integer;
    END IF;
    INSERT INTO audit.change_log (username, table_name, operation, record_id)
    VALUES (session_user, TG_TABLE_SCHEMA || '.' || TG_TABLE_NAME,
            TG_OP, changed_record_id);
    RETURN NULL;
END;
$$;


--
-- Name: FUNCTION write_change_log(); Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON FUNCTION audit.write_change_log() IS 'Регистрация изменений без копирования персональных и биометрических данных';


--
-- Name: write_login_log(); Type: FUNCTION; Schema: audit; Owner: -
--

CREATE FUNCTION audit.write_login_log() RETURNS event_trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'app', 'public', 'pg_temp'
    AS $$
BEGIN
    IF pg_is_in_recovery() THEN
        RETURN;
    END IF;
    INSERT INTO audit.login_log (login_time, username, client_ip)
    VALUES (clock_timestamp(), session_user, inet_client_addr());
END;
$$;


--
-- Name: FUNCTION write_login_log(); Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON FUNCTION audit.write_login_log() IS 'Запись реального подключения; session_user сохраняет исходную LOGIN-роль';


--
-- Name: lr2_validate_period(); Type: FUNCTION; Schema: stg; Owner: -
--

CREATE FUNCTION stg.lr2_validate_period() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $$
BEGIN
    IF NEW.valid_from IS NULL OR NEW.valid_until IS NULL THEN
        RAISE EXCEPTION 'Начало и окончание периода обязательны'
            USING ERRCODE = '23502';
    END IF;

    IF NEW.valid_until <= NEW.valid_from THEN
        RAISE EXCEPTION 'Окончание периода должно быть позже начала'
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$$;


--
-- Name: FUNCTION lr2_validate_period(); Type: COMMENT; Schema: stg; Owner: -
--

COMMENT ON FUNCTION stg.lr2_validate_period() IS 'ЛР2: проверка обязательности дат и корректности периода';


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: access_event; Type: TABLE; Schema: app; Owner: -
--

CREATE TABLE app.access_event (
    event_id integer NOT NULL,
    person_id integer NOT NULL,
    credential_id integer,
    point_id integer NOT NULL,
    event_time timestamp with time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    direction character varying(255) NOT NULL,
    result character varying(255) NOT NULL,
    identification_method character varying(255) NOT NULL,
    segment_id integer NOT NULL,
    CONSTRAINT access_event_direction_ck CHECK (((direction)::text = ANY ((ARRAY['entry'::character varying, 'exit'::character varying])::text[]))),
    CONSTRAINT access_event_identification_ck CHECK (((((identification_method)::text = 'card'::text) AND (credential_id IS NOT NULL)) OR (((identification_method)::text = 'biometric'::text) AND (credential_id IS NULL)))),
    CONSTRAINT access_event_method_ck CHECK (((identification_method)::text = ANY ((ARRAY['card'::character varying, 'biometric'::character varying])::text[]))),
    CONSTRAINT access_event_result_ck CHECK (((result)::text = ANY ((ARRAY['allowed'::character varying, 'denied'::character varying])::text[])))
);

ALTER TABLE ONLY app.access_event FORCE ROW LEVEL SECURITY;


--
-- Name: TABLE access_event; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON TABLE app.access_event IS 'События прохода';


--
-- Name: COLUMN access_event.event_id; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.access_event.event_id IS 'Internal: Используется для различения записей истории проходов';


--
-- Name: COLUMN access_event.person_id; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.access_event.person_id IS 'Confidential: Позволяет отнести попытку прохода к сотруднику';


--
-- Name: COLUMN access_event.credential_id; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.access_event.credential_id IS 'Confidential: Показывает, какая карта предъявлена при проходе';


--
-- Name: COLUMN access_event.point_id; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.access_event.point_id IS 'Confidential: Позволяет установить место попытки входа или выхода';


--
-- Name: COLUMN access_event.event_time; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.access_event.event_time IS 'Confidential: Позволяет восстановить хронологию перемещений';


--
-- Name: COLUMN access_event.direction; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.access_event.direction IS 'Confidential: Указывает направление перемещения';


--
-- Name: COLUMN access_event.result; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.access_event.result IS 'Confidential: Показывает случаи разрешения и отказа в проходе';


--
-- Name: COLUMN access_event.identification_method; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.access_event.identification_method IS 'Confidential: Раскрывает применённый способ проверки личности';


--
-- Name: access_event_event_id_seq; Type: SEQUENCE; Schema: app; Owner: -
--

ALTER TABLE app.access_event ALTER COLUMN event_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME app.access_event_event_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: access_grant; Type: TABLE; Schema: app; Owner: -
--

CREATE TABLE app.access_grant (
    grant_id integer NOT NULL,
    person_id integer NOT NULL,
    zone_id integer NOT NULL,
    valid_from timestamp with time zone NOT NULL,
    valid_until timestamp with time zone NOT NULL,
    segment_id integer NOT NULL,
    CONSTRAINT access_grant_period_ck CHECK ((valid_until > valid_from))
);

ALTER TABLE ONLY app.access_grant FORCE ROW LEVEL SECURITY;


--
-- Name: TABLE access_grant; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON TABLE app.access_grant IS 'Разрешения доступа к зонам';


--
-- Name: COLUMN access_grant.grant_id; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.access_grant.grant_id IS 'Internal: Обозначает разрешение без раскрытия его условий';


--
-- Name: COLUMN access_grant.person_id; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.access_grant.person_id IS 'Confidential: Показывает, кому предоставлено право прохода';


--
-- Name: COLUMN access_grant.zone_id; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.access_grant.zone_id IS 'Confidential: Раскрывает зону, доступную сотруднику';


--
-- Name: COLUMN access_grant.valid_from; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.access_grant.valid_from IS 'Confidential: Определяет момент начала действия права доступа';


--
-- Name: COLUMN access_grant.valid_until; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.access_grant.valid_until IS 'Confidential: Определяет момент прекращения права доступа';


--
-- Name: access_grant_grant_id_seq; Type: SEQUENCE; Schema: app; Owner: -
--

ALTER TABLE app.access_grant ALTER COLUMN grant_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME app.access_grant_grant_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: biometric_template; Type: TABLE; Schema: app; Owner: -
--

CREATE TABLE app.biometric_template (
    template_id integer NOT NULL,
    person_id integer NOT NULL,
    modality character varying(255) NOT NULL,
    template_data bytea NOT NULL,
    segment_id integer NOT NULL,
    CONSTRAINT biometric_modality_ck CHECK (((modality)::text = ANY ((ARRAY['fingerprint'::character varying, 'face'::character varying])::text[]))),
    CONSTRAINT biometric_template_nonempty_ck CHECK ((octet_length(template_data) > 0))
);

ALTER TABLE ONLY app.biometric_template FORCE ROW LEVEL SECURITY;


--
-- Name: TABLE biometric_template; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON TABLE app.biometric_template IS 'Биометрические шаблоны';


--
-- Name: COLUMN biometric_template.template_id; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.biometric_template.template_id IS 'Internal: Обозначает запись шаблона без раскрытия биометрических признаков';


--
-- Name: COLUMN biometric_template.person_id; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.biometric_template.person_id IS 'Restricted: Устанавливает принадлежность биометрических данных человеку';


--
-- Name: COLUMN biometric_template.modality; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.biometric_template.modality IS 'Restricted: В составе записи раскрывает используемый вид биометрии сотрудника';


--
-- Name: COLUMN biometric_template.template_data; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.biometric_template.template_data IS 'Restricted: Предназначено для хранения данных биометрической идентификации';


--
-- Name: biometric_template_template_id_seq; Type: SEQUENCE; Schema: app; Owner: -
--

ALTER TABLE app.biometric_template ALTER COLUMN template_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME app.biometric_template_template_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: credential; Type: TABLE; Schema: app; Owner: -
--

CREATE TABLE app.credential (
    credential_id integer NOT NULL,
    person_id integer NOT NULL,
    card_number character varying(255) NOT NULL,
    status character varying(255) DEFAULT 'active'::character varying NOT NULL,
    segment_id integer NOT NULL,
    CONSTRAINT credential_status_ck CHECK (((status)::text = ANY ((ARRAY['active'::character varying, 'blocked'::character varying, 'expired'::character varying])::text[])))
);

ALTER TABLE ONLY app.credential FORCE ROW LEVEL SECURITY;


--
-- Name: TABLE credential; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON TABLE app.credential IS 'Пропуска сотрудников';


--
-- Name: COLUMN credential.credential_id; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.credential.credential_id IS 'Internal: Обозначает запись пропуска, не являясь номером карты';


--
-- Name: COLUMN credential.person_id; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.credential.person_id IS 'Confidential: Позволяет определить владельца пропуска';


--
-- Name: COLUMN credential.card_number; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.credential.card_number IS 'Confidential: Используется системой для распознавания предъявленной карты';


--
-- Name: COLUMN credential.status; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.credential.status IS 'Confidential: Раскрывает возможность использования пропуска';


--
-- Name: credential_credential_id_seq; Type: SEQUENCE; Schema: app; Owner: -
--

ALTER TABLE app.credential ALTER COLUMN credential_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME app.credential_credential_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: person; Type: TABLE; Schema: app; Owner: -
--

CREATE TABLE app.person (
    person_id integer NOT NULL,
    employee_number character varying(255) NOT NULL,
    status character varying(255) DEFAULT 'active'::character varying NOT NULL,
    last_name character varying(255) NOT NULL,
    first_name character varying(255) NOT NULL,
    middle_name character varying(255),
    segment_id integer NOT NULL,
    CONSTRAINT person_status_ck CHECK (((status)::text = ANY ((ARRAY['active'::character varying, 'blocked'::character varying, 'dismissed'::character varying])::text[])))
);

ALTER TABLE ONLY app.person FORCE ROW LEVEL SECURITY;


--
-- Name: TABLE person; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON TABLE app.person IS 'Сотрудники';


--
-- Name: COLUMN person.person_id; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.person.person_id IS 'Internal: Самостоятельно не раскрывает личность сотрудника';


--
-- Name: COLUMN person.employee_number; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.person.employee_number IS 'Restricted: Позволяет установить сотрудника, по кадровым сведениям';


--
-- Name: COLUMN person.status; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.person.status IS 'Confidential: Показывает состояние записи сотрудника в системе';


--
-- Name: COLUMN person.last_name; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.person.last_name IS 'Restricted: Входит в состав сведений, идентифицирующих человека';


--
-- Name: COLUMN person.first_name; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.person.first_name IS 'Restricted: Совместно с фамилией используется для установления личности';


--
-- Name: COLUMN person.middle_name; Type: COMMENT; Schema: app; Owner: -
--

COMMENT ON COLUMN app.person.middle_name IS 'Restricted: Дополняет сведения о личности сотрудника';


--
-- Name: person_person_id_seq; Type: SEQUENCE; Schema: app; Owner: -
--

ALTER TABLE app.person ALTER COLUMN person_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME app.person_person_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: change_log; Type: TABLE; Schema: audit; Owner: -
--

CREATE TABLE audit.change_log (
    change_id integer NOT NULL,
    change_time timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    username name NOT NULL,
    table_name character varying(255) NOT NULL,
    operation character varying(255) NOT NULL,
    record_id integer NOT NULL,
    CONSTRAINT change_log_operation_ck CHECK (((operation)::text = ANY ((ARRAY['INSERT'::character varying, 'UPDATE'::character varying, 'DELETE'::character varying])::text[])))
);


--
-- Name: TABLE change_log; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON TABLE audit.change_log IS 'Журнал изменений бизнес-данных';


--
-- Name: COLUMN change_log.change_id; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON COLUMN audit.change_log.change_id IS 'Internal: Используется для различения записей истории изменений';


--
-- Name: COLUMN change_log.change_time; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON COLUMN audit.change_log.change_time IS 'Confidential: Позволяет восстановить последовательность изменений данных';


--
-- Name: COLUMN change_log.username; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON COLUMN audit.change_log.username IS 'Confidential: Связывает изменение с пользователем подключения';


--
-- Name: COLUMN change_log.table_name; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON COLUMN audit.change_log.table_name IS 'Confidential: Показывает, какие таблицы затрагивались при работе';


--
-- Name: COLUMN change_log.operation; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON COLUMN audit.change_log.operation IS 'Confidential: Раскрывает характер выполненного изменения';


--
-- Name: COLUMN change_log.record_id; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON COLUMN audit.change_log.record_id IS 'Confidential: Вместе с названием таблицы позволяет установить изменённую запись';


--
-- Name: change_log_change_id_seq; Type: SEQUENCE; Schema: audit; Owner: -
--

ALTER TABLE audit.change_log ALTER COLUMN change_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME audit.change_log_change_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: function_calls; Type: TABLE; Schema: audit; Owner: -
--

CREATE TABLE audit.function_calls (
    call_id integer NOT NULL,
    call_time timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    function_name character varying(255) NOT NULL,
    caller_role name NOT NULL,
    input_params jsonb NOT NULL,
    success boolean NOT NULL
);


--
-- Name: TABLE function_calls; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON TABLE audit.function_calls IS 'Журнал вызовов чувствительных SECURITY DEFINER-функций';


--
-- Name: COLUMN function_calls.call_id; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON COLUMN audit.function_calls.call_id IS 'Идентификатор записи журнала';


--
-- Name: COLUMN function_calls.call_time; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON COLUMN audit.function_calls.call_time IS 'Время регистрации результата вызова';


--
-- Name: COLUMN function_calls.function_name; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON COLUMN audit.function_calls.function_name IS 'Название вызванной функции';


--
-- Name: COLUMN function_calls.caller_role; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON COLUMN audit.function_calls.caller_role IS 'Роль, от имени которой была вызвана функция';


--
-- Name: COLUMN function_calls.input_params; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON COLUMN audit.function_calls.input_params IS 'Параметры вызова без чувствительных значений';


--
-- Name: COLUMN function_calls.success; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON COLUMN audit.function_calls.success IS 'Признак успешного выполнения операции';


--
-- Name: function_calls_call_id_seq; Type: SEQUENCE; Schema: audit; Owner: -
--

ALTER TABLE audit.function_calls ALTER COLUMN call_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME audit.function_calls_call_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: login_log; Type: TABLE; Schema: audit; Owner: -
--

CREATE TABLE audit.login_log (
    login_id integer NOT NULL,
    login_time timestamp with time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    username name NOT NULL,
    client_ip inet
);


--
-- Name: TABLE login_log; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON TABLE audit.login_log IS 'Журнал подключений к БД';


--
-- Name: COLUMN login_log.login_id; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON COLUMN audit.login_log.login_id IS 'Internal: Используется для различения записей о подключениях';


--
-- Name: COLUMN login_log.login_time; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON COLUMN audit.login_log.login_time IS 'Confidential: Позволяет определить периоды активности пользователей БД';


--
-- Name: COLUMN login_log.username; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON COLUMN audit.login_log.username IS 'Confidential: Раскрывает учётную запись, установившую соединение';


--
-- Name: COLUMN login_log.client_ip; Type: COMMENT; Schema: audit; Owner: -
--

COMMENT ON COLUMN audit.login_log.client_ip IS 'Confidential: Позволяет определить сетевой источник подключения';


--
-- Name: login_log_login_id_seq; Type: SEQUENCE; Schema: audit; Owner: -
--

ALTER TABLE audit.login_log ALTER COLUMN login_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME audit.login_log_login_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: row_change_log; Type: TABLE; Schema: audit; Owner: -
--

CREATE TABLE audit.row_change_log (
    log_id bigint NOT NULL,
    changed_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    login_role name NOT NULL,
    table_name text NOT NULL,
    operation text NOT NULL,
    old_data jsonb NOT NULL,
    new_data jsonb,
    CONSTRAINT row_change_log_operation_check CHECK ((operation = ANY (ARRAY['UPDATE'::text, 'DELETE'::text])))
);


--
-- Name: row_change_log_archive; Type: TABLE; Schema: audit; Owner: -
--

CREATE TABLE audit.row_change_log_archive (
    log_id bigint CONSTRAINT row_change_log_log_id_not_null NOT NULL,
    changed_at timestamp with time zone CONSTRAINT row_change_log_changed_at_not_null NOT NULL,
    login_role name CONSTRAINT row_change_log_login_role_not_null NOT NULL,
    table_name text CONSTRAINT row_change_log_table_name_not_null NOT NULL,
    operation text CONSTRAINT row_change_log_operation_not_null NOT NULL,
    old_data jsonb CONSTRAINT row_change_log_old_data_not_null NOT NULL,
    new_data jsonb,
    CONSTRAINT row_change_log_operation_check CHECK ((operation = ANY (ARRAY['UPDATE'::text, 'DELETE'::text])))
);


--
-- Name: row_change_log_log_id_seq; Type: SEQUENCE; Schema: audit; Owner: -
--

ALTER TABLE audit.row_change_log ALTER COLUMN log_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME audit.row_change_log_log_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: active_person; Type: VIEW; Schema: lr4; Owner: -
--

CREATE VIEW lr4.active_person AS
 SELECT person_id,
    segment_id,
    status
   FROM app.person
  WHERE ((status)::text = 'active'::text)
  WITH CASCADED CHECK OPTION;


--
-- Name: branch_report; Type: VIEW; Schema: lr4; Owner: -
--

CREATE VIEW lr4.branch_report WITH (security_barrier='true') AS
 SELECT segment_id,
    count(*) AS person_count
   FROM app.person
  GROUP BY segment_id
 HAVING (count(*) >= 3);


--
-- Name: access_point; Type: TABLE; Schema: ref; Owner: -
--

CREATE TABLE ref.access_point (
    point_id integer NOT NULL,
    zone_id integer NOT NULL,
    point_name character varying(255) NOT NULL
);


--
-- Name: TABLE access_point; Type: COMMENT; Schema: ref; Owner: -
--

COMMENT ON TABLE ref.access_point IS 'Точки доступа';


--
-- Name: COLUMN access_point.point_id; Type: COMMENT; Schema: ref; Owner: -
--

COMMENT ON COLUMN ref.access_point.point_id IS 'Internal: Обозначает точку доступа без раскрытия её расположения';


--
-- Name: COLUMN access_point.zone_id; Type: COMMENT; Schema: ref; Owner: -
--

COMMENT ON COLUMN ref.access_point.zone_id IS 'Internal: Обеспечивает отнесение точки доступа к определённой зоне';


--
-- Name: COLUMN access_point.point_name; Type: COMMENT; Schema: ref; Owner: -
--

COMMENT ON COLUMN ref.access_point.point_name IS 'Confidential: Позволяет установить расположение устройства прохода';


--
-- Name: access_point_point_id_seq; Type: SEQUENCE; Schema: ref; Owner: -
--

ALTER TABLE ref.access_point ALTER COLUMN point_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME ref.access_point_point_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: access_zone; Type: TABLE; Schema: ref; Owner: -
--

CREATE TABLE ref.access_zone (
    zone_id integer NOT NULL,
    zone_name character varying(255) NOT NULL,
    description text
);


--
-- Name: TABLE access_zone; Type: COMMENT; Schema: ref; Owner: -
--

COMMENT ON TABLE ref.access_zone IS 'Зоны доступа';


--
-- Name: COLUMN access_zone.zone_id; Type: COMMENT; Schema: ref; Owner: -
--

COMMENT ON COLUMN ref.access_zone.zone_id IS 'Internal: Используется для обращения к зоне в базе данных';


--
-- Name: COLUMN access_zone.zone_name; Type: COMMENT; Schema: ref; Owner: -
--

COMMENT ON COLUMN ref.access_zone.zone_name IS 'Confidential: Позволяет определить назначение защищаемого помещения';


--
-- Name: COLUMN access_zone.description; Type: COMMENT; Schema: ref; Owner: -
--

COMMENT ON COLUMN ref.access_zone.description IS 'Confidential: Описывает особенности территории с ограниченным доступом';


--
-- Name: access_zone_zone_id_seq; Type: SEQUENCE; Schema: ref; Owner: -
--

ALTER TABLE ref.access_zone ALTER COLUMN zone_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME ref.access_zone_zone_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: segment; Type: TABLE; Schema: ref; Owner: -
--

CREATE TABLE ref.segment (
    segment_id integer NOT NULL,
    segment_name text NOT NULL
);


--
-- Name: segment_login; Type: TABLE; Schema: ref; Owner: -
--

CREATE TABLE ref.segment_login (
    login_role name NOT NULL,
    segment_id integer NOT NULL,
    actor_id integer NOT NULL
);


--
-- Name: access_event_import; Type: TABLE; Schema: stg; Owner: -
--

CREATE TABLE stg.access_event_import (
    import_id integer NOT NULL,
    person_id integer,
    credential_id integer,
    point_id integer,
    event_time timestamp with time zone,
    direction character varying(255),
    result character varying(255),
    identification_method character varying(255),
    loaded_at timestamp with time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    processing_status character varying(255) DEFAULT 'pending'::character varying NOT NULL,
    error_message character varying(255),
    CONSTRAINT access_event_import_status_check CHECK (((processing_status)::text = ANY ((ARRAY['pending'::character varying, 'processed'::character varying, 'error'::character varying])::text[])))
);


--
-- Name: TABLE access_event_import; Type: COMMENT; Schema: stg; Owner: -
--

COMMENT ON TABLE stg.access_event_import IS 'Предварительная загрузка событий; проверка и перенос выполняются отдельно';


--
-- Name: COLUMN access_event_import.import_id; Type: COMMENT; Schema: stg; Owner: -
--

COMMENT ON COLUMN stg.access_event_import.import_id IS 'Идентификатор строки загрузки';


--
-- Name: COLUMN access_event_import.person_id; Type: COMMENT; Schema: stg; Owner: -
--

COMMENT ON COLUMN stg.access_event_import.person_id IS 'Исходный идентификатор сотрудника';


--
-- Name: COLUMN access_event_import.credential_id; Type: COMMENT; Schema: stg; Owner: -
--

COMMENT ON COLUMN stg.access_event_import.credential_id IS 'Исходный идентификатор пропуска';


--
-- Name: COLUMN access_event_import.point_id; Type: COMMENT; Schema: stg; Owner: -
--

COMMENT ON COLUMN stg.access_event_import.point_id IS 'Исходный идентификатор точки';


--
-- Name: COLUMN access_event_import.event_time; Type: COMMENT; Schema: stg; Owner: -
--

COMMENT ON COLUMN stg.access_event_import.event_time IS 'Время исходного события';


--
-- Name: COLUMN access_event_import.direction; Type: COMMENT; Schema: stg; Owner: -
--

COMMENT ON COLUMN stg.access_event_import.direction IS 'Исходное направление прохода';


--
-- Name: COLUMN access_event_import.result; Type: COMMENT; Schema: stg; Owner: -
--

COMMENT ON COLUMN stg.access_event_import.result IS 'Исходный результат прохода';


--
-- Name: COLUMN access_event_import.identification_method; Type: COMMENT; Schema: stg; Owner: -
--

COMMENT ON COLUMN stg.access_event_import.identification_method IS 'Исходный способ идентификации';


--
-- Name: COLUMN access_event_import.loaded_at; Type: COMMENT; Schema: stg; Owner: -
--

COMMENT ON COLUMN stg.access_event_import.loaded_at IS 'Время поступления строки';


--
-- Name: COLUMN access_event_import.processing_status; Type: COMMENT; Schema: stg; Owner: -
--

COMMENT ON COLUMN stg.access_event_import.processing_status IS 'Состояние обработки строки';


--
-- Name: COLUMN access_event_import.error_message; Type: COMMENT; Schema: stg; Owner: -
--

COMMENT ON COLUMN stg.access_event_import.error_message IS 'Описание ошибки обработки';


--
-- Name: access_event_import_import_id_seq; Type: SEQUENCE; Schema: stg; Owner: -
--

ALTER TABLE stg.access_event_import ALTER COLUMN import_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME stg.access_event_import_import_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: lr2_period_check; Type: TABLE; Schema: stg; Owner: -
--

CREATE TABLE stg.lr2_period_check (
    period_id integer NOT NULL,
    valid_from timestamp with time zone NOT NULL,
    valid_until timestamp with time zone NOT NULL,
    CONSTRAINT lr2_period_check_ck CHECK ((valid_until > valid_from))
);


--
-- Name: TABLE lr2_period_check; Type: COMMENT; Schema: stg; Owner: -
--

COMMENT ON TABLE stg.lr2_period_check IS 'ЛР2: проверка периода ограничением CHECK';


--
-- Name: lr2_period_trigger; Type: TABLE; Schema: stg; Owner: -
--

CREATE TABLE stg.lr2_period_trigger (
    period_id integer NOT NULL,
    valid_from timestamp with time zone NOT NULL,
    valid_until timestamp with time zone NOT NULL
);


--
-- Name: TABLE lr2_period_trigger; Type: COMMENT; Schema: stg; Owner: -
--

COMMENT ON TABLE stg.lr2_period_trigger IS 'ЛР2: проверка периода строковым триггером';


--
-- Name: access_event access_event_pkey; Type: CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.access_event
    ADD CONSTRAINT access_event_pkey PRIMARY KEY (event_id);


--
-- Name: access_grant access_grant_pkey; Type: CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.access_grant
    ADD CONSTRAINT access_grant_pkey PRIMARY KEY (grant_id);


--
-- Name: access_grant access_grant_start_uk; Type: CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.access_grant
    ADD CONSTRAINT access_grant_start_uk UNIQUE (person_id, zone_id, valid_from);


--
-- Name: biometric_template biometric_person_modality_uk; Type: CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.biometric_template
    ADD CONSTRAINT biometric_person_modality_uk UNIQUE (person_id, modality);


--
-- Name: biometric_template biometric_template_pkey; Type: CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.biometric_template
    ADD CONSTRAINT biometric_template_pkey PRIMARY KEY (template_id);


--
-- Name: credential credential_card_number_key; Type: CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.credential
    ADD CONSTRAINT credential_card_number_key UNIQUE (card_number);


--
-- Name: credential credential_person_pair_uk; Type: CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.credential
    ADD CONSTRAINT credential_person_pair_uk UNIQUE (credential_id, person_id);


--
-- Name: credential credential_pkey; Type: CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.credential
    ADD CONSTRAINT credential_pkey PRIMARY KEY (credential_id);


--
-- Name: person person_employee_number_key; Type: CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.person
    ADD CONSTRAINT person_employee_number_key UNIQUE (employee_number);


--
-- Name: person person_pkey; Type: CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.person
    ADD CONSTRAINT person_pkey PRIMARY KEY (person_id);


--
-- Name: person person_segment_person_key; Type: CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.person
    ADD CONSTRAINT person_segment_person_key UNIQUE (segment_id, person_id);


--
-- Name: change_log change_log_pkey; Type: CONSTRAINT; Schema: audit; Owner: -
--

ALTER TABLE ONLY audit.change_log
    ADD CONSTRAINT change_log_pkey PRIMARY KEY (change_id);


--
-- Name: function_calls function_calls_pkey; Type: CONSTRAINT; Schema: audit; Owner: -
--

ALTER TABLE ONLY audit.function_calls
    ADD CONSTRAINT function_calls_pkey PRIMARY KEY (call_id);


--
-- Name: login_log login_log_pkey; Type: CONSTRAINT; Schema: audit; Owner: -
--

ALTER TABLE ONLY audit.login_log
    ADD CONSTRAINT login_log_pkey PRIMARY KEY (login_id);


--
-- Name: row_change_log_archive row_change_log_archive_pkey; Type: CONSTRAINT; Schema: audit; Owner: -
--

ALTER TABLE ONLY audit.row_change_log_archive
    ADD CONSTRAINT row_change_log_archive_pkey PRIMARY KEY (log_id);


--
-- Name: row_change_log row_change_log_pkey; Type: CONSTRAINT; Schema: audit; Owner: -
--

ALTER TABLE ONLY audit.row_change_log
    ADD CONSTRAINT row_change_log_pkey PRIMARY KEY (log_id);


--
-- Name: access_point access_point_pkey; Type: CONSTRAINT; Schema: ref; Owner: -
--

ALTER TABLE ONLY ref.access_point
    ADD CONSTRAINT access_point_pkey PRIMARY KEY (point_id);


--
-- Name: access_point access_point_zone_name_uk; Type: CONSTRAINT; Schema: ref; Owner: -
--

ALTER TABLE ONLY ref.access_point
    ADD CONSTRAINT access_point_zone_name_uk UNIQUE (zone_id, point_name);


--
-- Name: access_zone access_zone_pkey; Type: CONSTRAINT; Schema: ref; Owner: -
--

ALTER TABLE ONLY ref.access_zone
    ADD CONSTRAINT access_zone_pkey PRIMARY KEY (zone_id);


--
-- Name: access_zone access_zone_zone_name_key; Type: CONSTRAINT; Schema: ref; Owner: -
--

ALTER TABLE ONLY ref.access_zone
    ADD CONSTRAINT access_zone_zone_name_key UNIQUE (zone_name);


--
-- Name: segment_login segment_login_actor_id_key; Type: CONSTRAINT; Schema: ref; Owner: -
--

ALTER TABLE ONLY ref.segment_login
    ADD CONSTRAINT segment_login_actor_id_key UNIQUE (actor_id);


--
-- Name: segment_login segment_login_pkey; Type: CONSTRAINT; Schema: ref; Owner: -
--

ALTER TABLE ONLY ref.segment_login
    ADD CONSTRAINT segment_login_pkey PRIMARY KEY (login_role);


--
-- Name: segment segment_pkey; Type: CONSTRAINT; Schema: ref; Owner: -
--

ALTER TABLE ONLY ref.segment
    ADD CONSTRAINT segment_pkey PRIMARY KEY (segment_id);


--
-- Name: segment segment_segment_name_key; Type: CONSTRAINT; Schema: ref; Owner: -
--

ALTER TABLE ONLY ref.segment
    ADD CONSTRAINT segment_segment_name_key UNIQUE (segment_name);


--
-- Name: access_event_import access_event_import_pkey; Type: CONSTRAINT; Schema: stg; Owner: -
--

ALTER TABLE ONLY stg.access_event_import
    ADD CONSTRAINT access_event_import_pkey PRIMARY KEY (import_id);


--
-- Name: lr2_period_check lr2_period_check_pkey; Type: CONSTRAINT; Schema: stg; Owner: -
--

ALTER TABLE ONLY stg.lr2_period_check
    ADD CONSTRAINT lr2_period_check_pkey PRIMARY KEY (period_id);


--
-- Name: lr2_period_trigger lr2_period_trigger_pkey; Type: CONSTRAINT; Schema: stg; Owner: -
--

ALTER TABLE ONLY stg.lr2_period_trigger
    ADD CONSTRAINT lr2_period_trigger_pkey PRIMARY KEY (period_id);


--
-- Name: access_event_credential_idx; Type: INDEX; Schema: app; Owner: -
--

CREATE INDEX access_event_credential_idx ON app.access_event USING btree (credential_id) WHERE (credential_id IS NOT NULL);


--
-- Name: access_event_person_time_idx; Type: INDEX; Schema: app; Owner: -
--

CREATE INDEX access_event_person_time_idx ON app.access_event USING btree (person_id, event_time DESC);


--
-- Name: access_event_point_time_idx; Type: INDEX; Schema: app; Owner: -
--

CREATE INDEX access_event_point_time_idx ON app.access_event USING btree (point_id, event_time DESC);


--
-- Name: access_event_segment_person_idx; Type: INDEX; Schema: app; Owner: -
--

CREATE INDEX access_event_segment_person_idx ON app.access_event USING btree (segment_id, person_id);


--
-- Name: access_grant_segment_person_idx; Type: INDEX; Schema: app; Owner: -
--

CREATE INDEX access_grant_segment_person_idx ON app.access_grant USING btree (segment_id, person_id);


--
-- Name: access_grant_zone_idx; Type: INDEX; Schema: app; Owner: -
--

CREATE INDEX access_grant_zone_idx ON app.access_grant USING btree (zone_id);


--
-- Name: biometric_template_segment_person_idx; Type: INDEX; Schema: app; Owner: -
--

CREATE INDEX biometric_template_segment_person_idx ON app.biometric_template USING btree (segment_id, person_id);


--
-- Name: credential_person_idx; Type: INDEX; Schema: app; Owner: -
--

CREATE INDEX credential_person_idx ON app.credential USING btree (person_id);


--
-- Name: credential_segment_person_idx; Type: INDEX; Schema: app; Owner: -
--

CREATE INDEX credential_segment_person_idx ON app.credential USING btree (segment_id, person_id);


--
-- Name: lr4_person_segment_status_idx; Type: INDEX; Schema: app; Owner: -
--

CREATE INDEX lr4_person_segment_status_idx ON app.person USING btree (segment_id, status);


--
-- Name: change_log_record_idx; Type: INDEX; Schema: audit; Owner: -
--

CREATE INDEX change_log_record_idx ON audit.change_log USING btree (table_name, record_id);


--
-- Name: change_log_time_idx; Type: INDEX; Schema: audit; Owner: -
--

CREATE INDEX change_log_time_idx ON audit.change_log USING btree (change_time);


--
-- Name: lr4_log_changed_at_idx; Type: INDEX; Schema: audit; Owner: -
--

CREATE INDEX lr4_log_changed_at_idx ON audit.row_change_log USING btree (changed_at);


--
-- Name: biometric_template biometric_change_audit; Type: TRIGGER; Schema: app; Owner: -
--

CREATE TRIGGER biometric_change_audit AFTER INSERT OR DELETE OR UPDATE ON app.biometric_template FOR EACH ROW EXECUTE FUNCTION audit.write_change_log('template_id');


--
-- Name: credential credential_change_audit; Type: TRIGGER; Schema: app; Owner: -
--

CREATE TRIGGER credential_change_audit AFTER INSERT OR DELETE OR UPDATE ON app.credential FOR EACH ROW EXECUTE FUNCTION audit.write_change_log('credential_id');


--
-- Name: access_event event_change_audit; Type: TRIGGER; Schema: app; Owner: -
--

CREATE TRIGGER event_change_audit AFTER INSERT OR DELETE OR UPDATE ON app.access_event FOR EACH ROW EXECUTE FUNCTION audit.write_change_log('event_id');


--
-- Name: access_grant grant_change_audit; Type: TRIGGER; Schema: app; Owner: -
--

CREATE TRIGGER grant_change_audit AFTER INSERT OR DELETE OR UPDATE ON app.access_grant FOR EACH ROW EXECUTE FUNCTION audit.write_change_log('grant_id');


--
-- Name: credential lr4_credential_audit; Type: TRIGGER; Schema: app; Owner: -
--

CREATE TRIGGER lr4_credential_audit AFTER DELETE OR UPDATE ON app.credential FOR EACH ROW EXECUTE FUNCTION audit.lr4_log_row_change('credential_id');


--
-- Name: person lr4_person_audit; Type: TRIGGER; Schema: app; Owner: -
--

CREATE TRIGGER lr4_person_audit AFTER DELETE OR UPDATE ON app.person FOR EACH ROW EXECUTE FUNCTION audit.lr4_log_row_change('person_id');


--
-- Name: person person_change_audit; Type: TRIGGER; Schema: app; Owner: -
--

CREATE TRIGGER person_change_audit AFTER INSERT OR DELETE OR UPDATE ON app.person FOR EACH ROW EXECUTE FUNCTION audit.write_change_log('person_id');


--
-- Name: access_point point_change_audit; Type: TRIGGER; Schema: ref; Owner: -
--

CREATE TRIGGER point_change_audit AFTER INSERT OR DELETE OR UPDATE ON ref.access_point FOR EACH ROW EXECUTE FUNCTION audit.write_change_log('point_id');


--
-- Name: access_zone zone_change_audit; Type: TRIGGER; Schema: ref; Owner: -
--

CREATE TRIGGER zone_change_audit AFTER INSERT OR DELETE OR UPDATE ON ref.access_zone FOR EACH ROW EXECUTE FUNCTION audit.write_change_log('zone_id');


--
-- Name: lr2_period_trigger lr2_period_validation; Type: TRIGGER; Schema: stg; Owner: -
--

CREATE TRIGGER lr2_period_validation BEFORE INSERT OR UPDATE ON stg.lr2_period_trigger FOR EACH ROW EXECUTE FUNCTION stg.lr2_validate_period();


--
-- Name: access_event access_event_credential_owner_fk; Type: FK CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.access_event
    ADD CONSTRAINT access_event_credential_owner_fk FOREIGN KEY (credential_id, person_id) REFERENCES app.credential(credential_id, person_id);


--
-- Name: access_event access_event_person_fk; Type: FK CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.access_event
    ADD CONSTRAINT access_event_person_fk FOREIGN KEY (person_id) REFERENCES app.person(person_id);


--
-- Name: access_event access_event_point_fk; Type: FK CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.access_event
    ADD CONSTRAINT access_event_point_fk FOREIGN KEY (point_id) REFERENCES ref.access_point(point_id);


--
-- Name: access_event access_event_segment_id_fkey; Type: FK CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.access_event
    ADD CONSTRAINT access_event_segment_id_fkey FOREIGN KEY (segment_id) REFERENCES ref.segment(segment_id);


--
-- Name: access_event access_event_segment_id_person_id_fkey; Type: FK CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.access_event
    ADD CONSTRAINT access_event_segment_id_person_id_fkey FOREIGN KEY (segment_id, person_id) REFERENCES app.person(segment_id, person_id);


--
-- Name: access_grant access_grant_person_fk; Type: FK CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.access_grant
    ADD CONSTRAINT access_grant_person_fk FOREIGN KEY (person_id) REFERENCES app.person(person_id);


--
-- Name: access_grant access_grant_segment_id_fkey; Type: FK CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.access_grant
    ADD CONSTRAINT access_grant_segment_id_fkey FOREIGN KEY (segment_id) REFERENCES ref.segment(segment_id);


--
-- Name: access_grant access_grant_segment_id_person_id_fkey; Type: FK CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.access_grant
    ADD CONSTRAINT access_grant_segment_id_person_id_fkey FOREIGN KEY (segment_id, person_id) REFERENCES app.person(segment_id, person_id);


--
-- Name: access_grant access_grant_zone_fk; Type: FK CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.access_grant
    ADD CONSTRAINT access_grant_zone_fk FOREIGN KEY (zone_id) REFERENCES ref.access_zone(zone_id);


--
-- Name: biometric_template biometric_person_fk; Type: FK CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.biometric_template
    ADD CONSTRAINT biometric_person_fk FOREIGN KEY (person_id) REFERENCES app.person(person_id);


--
-- Name: biometric_template biometric_template_segment_id_fkey; Type: FK CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.biometric_template
    ADD CONSTRAINT biometric_template_segment_id_fkey FOREIGN KEY (segment_id) REFERENCES ref.segment(segment_id);


--
-- Name: biometric_template biometric_template_segment_id_person_id_fkey; Type: FK CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.biometric_template
    ADD CONSTRAINT biometric_template_segment_id_person_id_fkey FOREIGN KEY (segment_id, person_id) REFERENCES app.person(segment_id, person_id);


--
-- Name: credential credential_person_fk; Type: FK CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.credential
    ADD CONSTRAINT credential_person_fk FOREIGN KEY (person_id) REFERENCES app.person(person_id);


--
-- Name: credential credential_segment_id_fkey; Type: FK CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.credential
    ADD CONSTRAINT credential_segment_id_fkey FOREIGN KEY (segment_id) REFERENCES ref.segment(segment_id);


--
-- Name: credential credential_segment_id_person_id_fkey; Type: FK CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.credential
    ADD CONSTRAINT credential_segment_id_person_id_fkey FOREIGN KEY (segment_id, person_id) REFERENCES app.person(segment_id, person_id);


--
-- Name: person person_segment_fk; Type: FK CONSTRAINT; Schema: app; Owner: -
--

ALTER TABLE ONLY app.person
    ADD CONSTRAINT person_segment_fk FOREIGN KEY (segment_id) REFERENCES ref.segment(segment_id);


--
-- Name: access_point access_point_zone_fk; Type: FK CONSTRAINT; Schema: ref; Owner: -
--

ALTER TABLE ONLY ref.access_point
    ADD CONSTRAINT access_point_zone_fk FOREIGN KEY (zone_id) REFERENCES ref.access_zone(zone_id);


--
-- Name: segment_login segment_login_segment_id_fkey; Type: FK CONSTRAINT; Schema: ref; Owner: -
--

ALTER TABLE ONLY ref.segment_login
    ADD CONSTRAINT segment_login_segment_id_fkey FOREIGN KEY (segment_id) REFERENCES ref.segment(segment_id);


--
-- Name: access_event; Type: ROW SECURITY; Schema: app; Owner: -
--

ALTER TABLE app.access_event ENABLE ROW LEVEL SECURITY;

--
-- Name: access_grant; Type: ROW SECURITY; Schema: app; Owner: -
--

ALTER TABLE app.access_grant ENABLE ROW LEVEL SECURITY;

--
-- Name: access_event auditor_select; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY auditor_select ON app.access_event FOR SELECT TO auditor USING ((CURRENT_USER = 'auditor'::name));


--
-- Name: access_grant auditor_select; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY auditor_select ON app.access_grant FOR SELECT TO auditor USING ((CURRENT_USER = 'auditor'::name));


--
-- Name: biometric_template auditor_select; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY auditor_select ON app.biometric_template FOR SELECT TO auditor USING ((CURRENT_USER = 'auditor'::name));


--
-- Name: credential auditor_select; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY auditor_select ON app.credential FOR SELECT TO auditor USING ((CURRENT_USER = 'auditor'::name));


--
-- Name: person auditor_select; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY auditor_select ON app.person FOR SELECT TO auditor USING ((CURRENT_USER = 'auditor'::name));


--
-- Name: biometric_template; Type: ROW SECURITY; Schema: app; Owner: -
--

ALTER TABLE app.biometric_template ENABLE ROW LEVEL SECURITY;

--
-- Name: credential; Type: ROW SECURITY; Schema: app; Owner: -
--

ALTER TABLE app.credential ENABLE ROW LEVEL SECURITY;

--
-- Name: person; Type: ROW SECURITY; Schema: app; Owner: -
--

ALTER TABLE app.person ENABLE ROW LEVEL SECURITY;

--
-- Name: access_event segment_delete; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_delete ON app.access_event FOR DELETE TO app_writer, app_owner, dml_admin, security_admin USING ((segment_id = app.active_segment()));


--
-- Name: access_grant segment_delete; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_delete ON app.access_grant FOR DELETE TO app_writer, app_owner, dml_admin, security_admin USING ((segment_id = app.active_segment()));


--
-- Name: biometric_template segment_delete; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_delete ON app.biometric_template FOR DELETE TO app_writer, app_owner, dml_admin, security_admin USING ((segment_id = app.active_segment()));


--
-- Name: credential segment_delete; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_delete ON app.credential FOR DELETE TO app_writer, app_owner, dml_admin, security_admin USING ((segment_id = app.active_segment()));


--
-- Name: person segment_delete; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_delete ON app.person FOR DELETE TO app_writer, app_owner, dml_admin, security_admin USING ((segment_id = app.active_segment()));


--
-- Name: access_event segment_insert; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_insert ON app.access_event FOR INSERT TO app_writer, app_owner, dml_admin, security_admin WITH CHECK ((segment_id = app.active_segment()));


--
-- Name: access_grant segment_insert; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_insert ON app.access_grant FOR INSERT TO app_writer, app_owner, dml_admin, security_admin WITH CHECK ((segment_id = app.active_segment()));


--
-- Name: biometric_template segment_insert; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_insert ON app.biometric_template FOR INSERT TO app_writer, app_owner, dml_admin, security_admin WITH CHECK ((segment_id = app.active_segment()));


--
-- Name: credential segment_insert; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_insert ON app.credential FOR INSERT TO app_writer, app_owner, dml_admin, security_admin WITH CHECK ((segment_id = app.active_segment()));


--
-- Name: person segment_insert; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_insert ON app.person FOR INSERT TO app_writer, app_owner, dml_admin, security_admin WITH CHECK ((segment_id = app.active_segment()));


--
-- Name: access_event segment_select; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_select ON app.access_event FOR SELECT TO app_reader, app_writer, app_owner, dml_admin, security_admin, app_operator USING ((segment_id = app.active_segment()));


--
-- Name: access_grant segment_select; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_select ON app.access_grant FOR SELECT TO app_reader, app_writer, app_owner, dml_admin, security_admin, app_operator USING ((segment_id = app.active_segment()));


--
-- Name: biometric_template segment_select; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_select ON app.biometric_template FOR SELECT TO app_reader, app_writer, app_owner, dml_admin, security_admin, app_operator USING ((segment_id = app.active_segment()));


--
-- Name: credential segment_select; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_select ON app.credential FOR SELECT TO app_reader, app_writer, app_owner, dml_admin, security_admin, app_operator USING ((segment_id = app.active_segment()));


--
-- Name: person segment_select; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_select ON app.person FOR SELECT TO app_reader, app_writer, app_owner, dml_admin, security_admin, app_operator USING ((segment_id = app.active_segment()));


--
-- Name: access_event segment_update; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_update ON app.access_event FOR UPDATE TO app_writer, app_owner, dml_admin, security_admin USING ((segment_id = app.active_segment())) WITH CHECK ((segment_id = app.active_segment()));


--
-- Name: access_grant segment_update; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_update ON app.access_grant FOR UPDATE TO app_writer, app_owner, dml_admin, security_admin USING ((segment_id = app.active_segment())) WITH CHECK ((segment_id = app.active_segment()));


--
-- Name: biometric_template segment_update; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_update ON app.biometric_template FOR UPDATE TO app_writer, app_owner, dml_admin, security_admin USING ((segment_id = app.active_segment())) WITH CHECK ((segment_id = app.active_segment()));


--
-- Name: credential segment_update; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_update ON app.credential FOR UPDATE TO app_writer, app_owner, dml_admin, security_admin USING ((segment_id = app.active_segment())) WITH CHECK ((segment_id = app.active_segment()));


--
-- Name: person segment_update; Type: POLICY; Schema: app; Owner: -
--

CREATE POLICY segment_update ON app.person FOR UPDATE TO app_writer, app_owner, dml_admin, security_admin USING ((segment_id = app.active_segment())) WITH CHECK ((segment_id = app.active_segment()));


--
-- PostgreSQL database dump complete
--

\unrestrict X0FQApJE1dVCcjdZWOGjv9o9sqQxnd7h2jcyV6MgjPeq40zWcEGsI1XNAp8ZoAb



INSERT INTO ref.segment VALUES(1,'Учебный филиал 1'),(2,'Учебный филиал 2');
INSERT INTO ref.segment_login VALUES('skud_branch_1',1,101),('skud_branch_2',2,102);
INSERT INTO ref.access_zone(zone_id,zone_name,description) OVERRIDING SYSTEM VALUE VALUES(1,'Учебная зона','Синтетические данные');
INSERT INTO ref.access_point(point_id,zone_id,point_name) OVERRIDING SYSTEM VALUE VALUES(1,1,'Учебный турникет');
INSERT INTO app.person(person_id,employee_number,status,last_name,first_name,segment_id) OVERRIDING SYSTEM VALUE
SELECT i,'DEMO-'||i,CASE WHEN i<=8 THEN 'active' ELSE 'blocked' END,'Тестовый-'||i,'Сотрудник',CASE WHEN i%2=1 THEN 1 ELSE 2 END FROM generate_series(1,10) i;
INSERT INTO app.credential(credential_id,person_id,card_number,status,segment_id) OVERRIDING SYSTEM VALUE
SELECT i,i,'DEMO-CARD-'||i,'active',CASE WHEN i%2=1 THEN 1 ELSE 2 END FROM generate_series(1,10) i;
INSERT INTO app.access_grant(grant_id,person_id,zone_id,valid_from,valid_until,segment_id) OVERRIDING SYSTEM VALUE
SELECT i,i,1,clock_timestamp()-interval '1 day',clock_timestamp()+interval '1 year',CASE WHEN i%2=1 THEN 1 ELSE 2 END FROM generate_series(1,10) i;
INSERT INTO app.biometric_template(template_id,person_id,modality,template_data,segment_id) OVERRIDING SYSTEM VALUE
SELECT i,i,'fingerprint',decode('01','hex'),CASE WHEN i%2=1 THEN 1 ELSE 2 END FROM generate_series(1,10) i;
SELECT setval('app.person_person_id_seq',10,true);
SELECT setval('app.credential_credential_id_seq',10,true);
SELECT setval('app.access_grant_grant_id_seq',10,true);
SELECT setval('app.biometric_template_template_id_seq',10,true);
SELECT setval('ref.access_zone_zone_id_seq',1,true);
SELECT setval('ref.access_point_point_id_seq',1,true);

\set ON_ERROR_STOP on
BEGIN;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='rgz_writer_1') THEN CREATE ROLE rgz_writer_1 LOGIN NOINHERIT; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='rgz_writer_2') THEN CREATE ROLE rgz_writer_2 LOGIN NOINHERIT; END IF;
END $$;
GRANT app_writer TO rgz_writer_1, rgz_writer_2;
GRANT USAGE,CREATE ON SCHEMA app,ref,audit,stg,lr4 TO app_owner;
DO $$ DECLARE x record; BEGIN
  FOR x IN SELECT n.nspname,c.relname,c.relkind FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('app','ref','audit','stg','lr4') AND c.relkind IN ('r','v') LOOP
    EXECUTE format('ALTER %s %I.%I OWNER TO app_owner',CASE WHEN x.relkind='v' THEN 'VIEW' ELSE 'TABLE' END,x.nspname,x.relname);
  END LOOP;
  FOR x IN SELECT p.oid::regprocedure AS signature FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('app','audit','stg') LOOP
    EXECUTE format('ALTER FUNCTION %s OWNER TO app_owner',x.signature);
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC',x.signature);
  END LOOP;
END $$;
REVOKE ALL ON SCHEMA public,app,ref,audit,stg,lr4 FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA app,ref,audit,stg,lr4 FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA app,ref,audit,stg FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE app_owner IN SCHEMA app,ref,audit,stg REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE app_owner IN SCHEMA app,ref,audit,stg REVOKE ALL ON TABLES FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE app_owner IN SCHEMA app,ref,audit,stg REVOKE ALL ON SEQUENCES FROM PUBLIC;
GRANT USAGE ON SCHEMA app,ref,audit TO app_reader,app_writer,app_operator;
GRANT SELECT ON ALL TABLES IN SCHEMA ref TO app_reader,app_writer,app_operator;
REVOKE ALL ON ref.segment_login FROM app_reader,app_writer,app_operator;
GRANT SELECT(person_id,segment_id,status) ON app.person TO app_reader;
GRANT SELECT,INSERT,UPDATE ON app.person,app.credential,app.access_grant TO app_writer;
GRANT SELECT,INSERT ON app.access_event TO app_writer;
GRANT USAGE,SELECT ON ALL SEQUENCES IN SCHEMA app TO app_writer;
GRANT USAGE ON SCHEMA app,ref,audit TO auditor;
GRANT SELECT ON ALL TABLES IN SCHEMA app,ref,audit TO auditor;
GRANT USAGE ON SCHEMA app,lr4 TO skud_lr4_view;
GRANT SELECT,UPDATE(status) ON lr4.active_person TO skud_lr4_view;
GRANT SELECT ON lr4.branch_report TO skud_lr4_view;
INSERT INTO ref.segment_login(login_role,segment_id,actor_id) VALUES
 ('rgz_writer_1',1,301),('rgz_writer_2',2,302)
 ON CONFLICT(login_role) DO UPDATE SET segment_id=excluded.segment_id,actor_id=excluded.actor_id;

SET ROLE app_owner;
CREATE TABLE ref.temp_operation (
 operation_name text PRIMARY KEY,allowed_role name NOT NULL,
 max_duration_min integer NOT NULL CHECK(max_duration_min BETWEEN 1 AND 60));
INSERT INTO ref.temp_operation VALUES('delete_person','app_writer',60);
CREATE TABLE audit.temp_access_log (
 request_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 request_time timestamptz NOT NULL DEFAULT clock_timestamp(),
 caller_role name NOT NULL,operation text NOT NULL,
 expires_at timestamptz NOT NULL,backend_pid integer NOT NULL,
 CHECK(expires_at>request_time));
CREATE TABLE audit.temp_access_state (
 caller_role name NOT NULL,backend_pid integer NOT NULL,
 session_token uuid NOT NULL,operation text NOT NULL,
 expires_at timestamptz NOT NULL,
 PRIMARY KEY(caller_role,backend_pid,operation));
CREATE INDEX temp_access_expiry_idx ON audit.temp_access_state(expires_at);

CREATE FUNCTION app.request_temp_privilege(operation_name text,duration_min integer)
RETURNS timestamptz LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,pg_temp AS $$
DECLARE cfg ref.temp_operation%ROWTYPE; until_at timestamptz;
        token uuid:=gen_random_uuid(); at_time timestamptz:=clock_timestamp();
BEGIN
 SELECT * INTO cfg FROM ref.temp_operation o WHERE o.operation_name=$1;
 IF NOT FOUND OR NOT pg_has_role(session_user,cfg.allowed_role,'MEMBER') THEN
   RAISE EXCEPTION 'Operation is not allowed for this login' USING ERRCODE='42501';
 END IF;
 IF duration_min IS NULL OR duration_min<1 OR duration_min>cfg.max_duration_min THEN
   RAISE EXCEPTION 'Duration must be between 1 and % minutes',cfg.max_duration_min USING ERRCODE='22023';
 END IF;
 IF app.active_segment() IS NULL THEN
   RAISE EXCEPTION 'Valid segment context is required' USING ERRCODE='42501';
 END IF;
 until_at:=at_time+make_interval(mins=>duration_min);
 INSERT INTO audit.temp_access_log(request_time,caller_role,operation,expires_at,backend_pid)
 VALUES(at_time,session_user,operation_name,until_at,pg_backend_pid());
 INSERT INTO audit.temp_access_state(caller_role,backend_pid,session_token,operation,expires_at) VALUES(session_user,pg_backend_pid(),token,operation_name,until_at)
 ON CONFLICT(caller_role,backend_pid,operation)
 DO UPDATE SET expires_at=excluded.expires_at,session_token=excluded.session_token;
 PERFORM set_config('app.temp_privilege_until',until_at::text,false);
 PERFORM set_config('app.temp_privilege_token',token::text,false);
 INSERT INTO audit.function_calls(function_name,caller_role,input_params,success)
 VALUES('request_temp_privilege',session_user,jsonb_build_object('operation',operation_name,'duration_min',duration_min),true);
 RETURN until_at;
END $$;

CREATE FUNCTION app.delete_person(p_person_id integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE affected integer;
BEGIN
 IF NOT pg_has_role(session_user,'app_writer','MEMBER') OR NOT EXISTS (
   SELECT FROM audit.temp_access_state s
   WHERE s.caller_role=session_user AND s.backend_pid=pg_backend_pid()
     AND s.operation='delete_person' AND s.expires_at>clock_timestamp()
     AND s.session_token::text=current_setting('app.temp_privilege_token',true)) THEN
   RAISE EXCEPTION 'Temporary privilege absent or expired' USING ERRCODE='42501';
 END IF;
 DELETE FROM app.person WHERE person_id=p_person_id;
 GET DIAGNOSTICS affected=ROW_COUNT;
 INSERT INTO audit.function_calls(function_name,caller_role,input_params,success)
 VALUES('delete_person',session_user,jsonb_build_object('person_id',p_person_id,'affected',affected),true);
 RETURN affected;
END $$;

CREATE FUNCTION audit.log_connection() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 INSERT INTO audit.login_log(username,client_ip) VALUES(session_user,inet_client_addr());
END $$;

CREATE FUNCTION audit.mask_function_params() RETURNS trigger LANGUAGE plpgsql
SET search_path=pg_catalog,pg_temp AS $$ BEGIN
 NEW.input_params:=(NEW.input_params-ARRAY['card_number','last_name','first_name','middle_name','employee_number','template_data'])
 || CASE WHEN NEW.input_params ? 'card_number' THEN jsonb_build_object('card_number','***') ELSE '{}'::jsonb END;
 RETURN NEW;
END $$;
CREATE TRIGGER rgz_mask_function_params BEFORE INSERT OR UPDATE ON audit.function_calls
FOR EACH ROW EXECUTE FUNCTION audit.mask_function_params();
UPDATE audit.function_calls SET input_params=input_params;

REVOKE ALL ON ALL TABLES IN SCHEMA audit FROM app_writer,app_reader,app_operator,skud_lr4_view;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA app,audit,stg FROM PUBLIC;
REVOKE ALL ON ref.temp_operation FROM app_writer,app_reader,app_operator;
GRANT EXECUTE ON FUNCTION app.active_segment(),app.set_session_ctx(integer,integer) TO app_reader,app_writer,app_operator,skud_lr4_view;
GRANT EXECUTE ON FUNCTION app.request_temp_privilege(text,integer),app.delete_person(integer) TO app_writer;
GRANT EXECUTE ON FUNCTION audit.log_connection() TO app_reader,app_writer,app_operator;
GRANT EXECUTE ON FUNCTION app.issue_credential(integer,text),app.grant_zone_access(integer,integer,timestamptz,timestamptz),app.register_access_event(integer,integer,text,text,integer) TO app_operator;
GRANT SELECT ON audit.temp_access_log TO auditor;
REVOKE ALL ON audit.temp_access_state FROM auditor;
RESET ROLE;

INSERT INTO ref.segment_login VALUES('skud_operator_test',1,201) ON CONFLICT(login_role) DO NOTHING;
CREATE OR REPLACE FUNCTION app.issue_credential(p_person_id integer, p_card_number text) RETURNS TABLE(success boolean, message text, new_credential_id integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $$
DECLARE
    v_caller name;
    v_status varchar(255);
    v_card_number text;
    v_credential_id integer;
    v_success boolean := false;
    v_message text;
BEGIN
    -- current_user внутри SECURITY DEFINER является владельцем.
    -- Исходная активная роль определяется по настройке SET ROLE.
    v_caller := COALESCE(
        NULLIF(current_setting('role'), 'none'),
        session_user::text
    )::name;

    v_card_number := btrim(p_card_number);

    IF p_person_id IS NULL OR p_person_id <= 0 THEN
        v_message := 'Код сотрудника должен быть положительным числом';

    ELSIF v_card_number IS NULL OR v_card_number = '' THEN
        v_message := 'Номер пропуска не должен быть пустым';

    ELSIF char_length(v_card_number) > 255 THEN
        v_message := 'Номер пропуска не должен превышать 255 символов';

    ELSE
        -- Блокировка защищает состояние сотрудника
        -- от изменения другой транзакцией во время выдачи.
        SELECT p.status
        INTO v_status
        FROM app.person AS p
        WHERE p.person_id = p_person_id
        FOR UPDATE;

        IF NOT FOUND THEN
            v_message := 'Сотрудник с указанным кодом не найден';

        ELSIF v_status <> 'active' THEN
            v_message := 'Пропуск можно выдать только активному сотруднику';

        ELSE
            INSERT INTO app.credential (
                person_id,
                card_number,
                status,
                segment_id
            )
            VALUES (
                p_person_id,
                v_card_number,
                'active',
                app.active_segment()
            )
            ON CONFLICT (card_number) DO NOTHING
            RETURNING credential_id INTO v_credential_id;

            IF v_credential_id IS NULL THEN
                v_message := 'Пропуск с таким номером уже существует';
            ELSE
                v_success := true;
                v_message := 'Пропуск успешно выдан';
            END IF;
        END IF;
    END IF;

    INSERT INTO audit.function_calls (
        function_name,
        caller_role,
        input_params,
        success
    )
    VALUES (
        'app.issue_credential',
        v_caller,
        jsonb_build_object(
            'person_id', p_person_id,
            'card_number_supplied', p_card_number IS NOT NULL,
            'card_number_length', char_length(v_card_number)
        ),
        v_success
    );

    RETURN QUERY
    SELECT v_success, v_message, v_credential_id;
END;
$$;
CREATE OR REPLACE FUNCTION app.grant_zone_access(p_person_id integer, p_zone_id integer, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone) RETURNS TABLE(success boolean, message text, new_grant_id integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $$
DECLARE
    v_caller name;
    v_status varchar(255);
    v_grant_id integer;
    v_success boolean := false;
    v_message text;
BEGIN
    v_caller := COALESCE(
        NULLIF(current_setting('role'), 'none'),
        session_user::text
    )::name;

    IF p_person_id IS NULL OR p_person_id <= 0 THEN
        v_message := 'Код сотрудника должен быть положительным числом';

    ELSIF p_zone_id IS NULL OR p_zone_id <= 0 THEN
        v_message := 'Код зоны должен быть положительным числом';

    ELSIF p_valid_from IS NULL OR p_valid_until IS NULL THEN
        v_message := 'Начало и окончание действия должны быть указаны';

    ELSIF NOT isfinite(p_valid_from)
       OR NOT isfinite(p_valid_until) THEN
        v_message := 'Срок действия должен содержать конечные даты';

    ELSIF p_valid_until <= p_valid_from THEN
        v_message := 'Окончание действия должно быть позже начала';

    ELSE
        -- Вызовы функции для одного сотрудника выполняются
        -- последовательно, чтобы не выдать пересекающиеся периоды.
        SELECT p.status
        INTO v_status
        FROM app.person AS p
        WHERE p.person_id = p_person_id
        FOR UPDATE;

        IF NOT FOUND THEN
            v_message := 'Сотрудник не найден';

        ELSIF v_status <> 'active' THEN
            v_message := 'Доступ можно назначить только активному сотруднику';

        ELSE
            PERFORM z.zone_id
            FROM ref.access_zone AS z
            WHERE z.zone_id = p_zone_id
            FOR KEY SHARE;

            IF NOT FOUND THEN
                v_message := 'Зона доступа не найдена';

            ELSIF EXISTS (
                SELECT 1
                FROM app.access_grant AS g
                WHERE g.person_id = p_person_id
                  AND g.zone_id = p_zone_id
                  AND g.valid_from < p_valid_until
                  AND p_valid_from < g.valid_until
            ) THEN
                v_message := 'Срок пересекается с существующим разрешением';

            ELSE
                INSERT INTO app.access_grant (
                    person_id,
                    zone_id,
                    valid_from,
                    valid_until,
                    segment_id
                )
                VALUES (
                    p_person_id,
                    p_zone_id,
                    p_valid_from,
                    p_valid_until,
                    app.active_segment()
                )
                RETURNING grant_id INTO v_grant_id;

                v_success := true;
                v_message := 'Разрешение доступа успешно создано';
            END IF;
        END IF;
    END IF;

    INSERT INTO audit.function_calls (
        function_name,
        caller_role,
        input_params,
        success
    )
    VALUES (
        'app.grant_zone_access',
        v_caller,
        jsonb_build_object(
            'person_id', p_person_id,
            'zone_id', p_zone_id,
            'valid_from', p_valid_from,
            'valid_until', p_valid_until
        ),
        v_success
    );

    RETURN QUERY
    SELECT v_success, v_message, v_grant_id;
END;
$$;
CREATE OR REPLACE FUNCTION app.register_access_event(p_person_id integer, p_point_id integer, p_direction text, p_method text, p_credential_id integer DEFAULT NULL::integer) RETURNS TABLE(success boolean, message text, new_event_id integer, access_result text)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $$
DECLARE
    v_caller name;
    v_person_status text;
    v_card_status text;
    v_card_owner integer;
    v_zone_id integer;
    v_time timestamptz;
    v_event_id integer;
    v_result text;
    v_message text;
    v_success boolean := false;
BEGIN
    v_caller := COALESCE(
        NULLIF(current_setting('role'), 'none'),
        session_user::text
    )::name;

    IF p_person_id IS NULL OR p_person_id <= 0 THEN
        v_message := 'Некорректный код сотрудника';

    ELSIF p_point_id IS NULL OR p_point_id <= 0 THEN
        v_message := 'Некорректный код точки доступа';

    ELSIF p_direction IS NULL
       OR p_direction NOT IN ('entry', 'exit') THEN
        v_message := 'Направление должно быть entry или exit';

    ELSIF p_method IS NULL
       OR p_method NOT IN ('card', 'biometric') THEN
        v_message := 'Способ идентификации должен быть card или biometric';

    ELSIF p_method = 'card'
       AND (p_credential_id IS NULL OR p_credential_id <= 0) THEN
        v_message := 'Для карточного прохода необходимо указать пропуск';

    ELSIF p_method = 'biometric'
       AND p_credential_id IS NOT NULL THEN
        v_message := 'Для биометрического прохода пропуск не указывается';

    ELSE
        SELECT p.status
        INTO v_person_status
        FROM app.person AS p
        WHERE p.person_id = p_person_id
        FOR SHARE;

        IF NOT FOUND THEN
            v_message := 'Сотрудник не найден';
        ELSE
            SELECT a.zone_id
            INTO v_zone_id
            FROM ref.access_point AS a
            WHERE a.point_id = p_point_id
            FOR SHARE;

            IF NOT FOUND THEN
                v_message := 'Точка доступа не найдена';
            END IF;
        END IF;

        IF v_message IS NULL AND p_method = 'card' THEN
            SELECT c.person_id, c.status
            INTO v_card_owner, v_card_status
            FROM app.credential AS c
            WHERE c.credential_id = p_credential_id
            FOR SHARE;

            IF NOT FOUND THEN
                v_message := 'Пропуск не найден';
            ELSIF v_card_owner <> p_person_id THEN
                v_message := 'Пропуск принадлежит другому сотруднику';
            END IF;
        END IF;

        IF v_message IS NULL THEN
            v_time := clock_timestamp();

            IF v_person_status <> 'active' THEN
                v_result := 'denied';
                v_message := 'Проход запрещён: сотрудник неактивен';

            ELSIF p_method = 'card'
               AND v_card_status <> 'active' THEN
                v_result := 'denied';
                v_message := 'Проход запрещён: пропуск неактивен';

            ELSIF p_method = 'biometric'
               AND NOT EXISTS (
                   SELECT 1
                   FROM app.biometric_template AS b
                   WHERE b.person_id = p_person_id
               ) THEN
                v_result := 'denied';
                v_message := 'Проход запрещён: биометрический шаблон отсутствует';

            ELSE
                -- Проверяется разрешение на момент регистрации.
                PERFORM g.grant_id
                FROM app.access_grant AS g
                WHERE g.person_id = p_person_id
                  AND g.zone_id = v_zone_id
                  AND g.valid_from <= v_time
                  AND v_time < g.valid_until
                FOR SHARE;

                IF FOUND THEN
                    v_result := 'allowed';
                    v_message := 'Проход разрешён';
                ELSE
                    v_result := 'denied';
                    v_message := 'Проход запрещён: нет действующего разрешения';
                END IF;
            END IF;

            INSERT INTO app.access_event (
                person_id,
                credential_id,
                point_id,
                event_time,
                direction,
                result,
                identification_method,
                segment_id
            )
            VALUES (
                p_person_id,
                p_credential_id,
                p_point_id,
                v_time,
                p_direction,
                v_result,
                p_method,
                app.active_segment()
            )
            RETURNING event_id INTO v_event_id;

            v_success := true;
        END IF;
    END IF;

    INSERT INTO audit.function_calls (
        function_name,
        caller_role,
        input_params,
        success
    )
    VALUES (
        'app.register_access_event',
        v_caller,
        jsonb_build_object(
            'person_id', p_person_id,
            'point_id', p_point_id,
            'direction', p_direction,
            'identification_method', p_method,
            'credential_id', p_credential_id
        ),
        v_success
    );

    RETURN QUERY
    SELECT v_success, v_message, v_event_id, v_result;
END;
$$;
DO $$ DECLARE x record; BEGIN FOR x IN SELECT p.oid::regprocedure sig FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('app','audit') LOOP EXECUTE format('ALTER FUNCTION %s SET search_path = pg_catalog,pg_temp',x.sig); END LOOP; END $$;

COMMIT;

GRANT CONNECT ON DATABASE rgz_skud_rebuild TO app_reader,app_writer,auditor,app_operator,skud_lr4_view,rgz_writer_1,rgz_writer_2;
