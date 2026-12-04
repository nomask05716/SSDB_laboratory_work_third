BEGIN;
RESET ROLE;

CREATE FUNCTION app.current_segment_id() RETURNS bigint
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'pg_temp'
    AS $$
    SELECT rs.segment_id
    FROM ref.role_segment AS rs
    WHERE rs.role_name = COALESCE(
        NULLIF(current_setting('role', true), 'none'),
        session_user::text
    )::name
    AND (
        (
            NULLIF(current_setting('app.segment_id', true), '') IS NULL
            AND
            NULLIF(current_setting('app.actor_id', true), '') IS NULL
        )
        OR
        (
            current_setting('app.segment_id', true) = rs.segment_id::text
            AND
            current_setting('app.actor_id', true) = rs.actor_id::text
        )
    );
$$;

ALTER FUNCTION app.current_segment_id() OWNER TO lab3_ctx_owner;
REVOKE ALL ON FUNCTION app.current_segment_id() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION app.current_segment_id() TO lab3_user1, lab3_user2;

CREATE FUNCTION app.set_session_ctx(p_segment_id bigint, p_actor_id bigint)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $ctx$
DECLARE
    v_role name := COALESCE(NULLIF(current_setting('role', true), 'none'),session_user::text)::name;
BEGIN
    IF p_segment_id IS NULL OR p_segment_id <= 0
       OR p_actor_id IS NULL OR p_actor_id <= 0 THEN
        RAISE EXCEPTION 'Идентификаторы сегмента и субъекта должны быть положительными'
            USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (
        SELECT FROM ref.role_segment AS rs
        WHERE rs.role_name = v_role AND rs.segment_id = p_segment_id
          AND rs.actor_id = p_actor_id
    ) THEN
        RAISE EXCEPTION 'Роль % не может установить контекст (сегмент %, субъект %)',
            v_role, p_segment_id, p_actor_id USING ERRCODE = '42501';
    END IF;
    PERFORM set_config('app.segment_id', p_segment_id::text, true);
    PERFORM set_config('app.actor_id', p_actor_id::text, true);
END
$ctx$;

ALTER FUNCTION app.set_session_ctx(bigint,bigint) OWNER TO lab3_ctx_owner;
REVOKE ALL ON FUNCTION app.set_session_ctx(bigint,bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION app.set_session_ctx(bigint,bigint) TO lab3_user1, lab3_user2;

COMMIT;
