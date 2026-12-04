-- 1. Роли и сопоставление с сегментами.
WITH roles AS (
    SELECT * FROM pg_roles
    WHERE rolname IN ('lab3_user1','lab3_user2','lab3_ctx_owner','lab3_rule_owner','auditor')
)
SELECT r.rolname, rolcanlogin AS login, rolinherit AS inherit, rolsuper AS super,
       rolbypassrls AS bypass, rolcreaterole AS createrole, rolcreatedb AS createdb,
       rolreplication AS repl, has_database_privilege(r.oid,current_database(),'CONNECT') AS connect,
       has_database_privilege(r.oid,current_database(),'TEMP') AS temp,
       ARRAY(SELECT pg_get_userbyid(m.roleid) FROM pg_auth_members m
             WHERE m.member=r.oid ORDER BY 1) AS member_of,
       ARRAY(SELECT pg_get_userbyid(m.member) FROM pg_auth_members m
             WHERE m.roleid=r.oid ORDER BY 1) AS members,
       rs.segment_id,rs.actor_id
FROM roles r LEFT JOIN ref.role_segment rs ON rs.role_name=r.rolname
ORDER BY r.rolname;

-- 2. Членство в auditor и отсутствие представлений.
SELECT pg_get_userbyid(m.member) AS member, m.inherit_option,m.set_option,m.admin_option,
       (SELECT count(*) FROM ref.role_segment) AS mapping_rows,
       (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
        WHERE n.nspname IN ('app','ref','audit','stg') AND c.relkind IN ('v','m','f')) AS views_or_foreign
FROM pg_auth_members m WHERE m.roleid='auditor'::regrole;

-- 3. Схемы, последовательности и запись в сопоставление.
WITH r AS (
 SELECT oid,rolname FROM pg_roles WHERE rolname IN
 ('lab3_user1','lab3_user2','lab3_ctx_owner','lab3_rule_owner','auditor')
)
SELECT rolname,
 ARRAY(SELECT nspname FROM pg_namespace WHERE nspname IN ('app','ref','audit','stg','public')
       AND has_schema_privilege(r.oid,oid,'USAGE') ORDER BY nspname) AS schemas,
 ARRAY(SELECT nspname FROM pg_namespace WHERE nspname IN ('app','ref','audit','stg','public')
       AND has_schema_privilege(r.oid,oid,'CREATE') ORDER BY nspname) AS schema_create,
 (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname IN ('app','ref','audit','stg') AND c.relkind='S'
    AND CASE WHEN c.relkind='S' THEN has_sequence_privilege(r.oid,c.oid,'USAGE,SELECT,UPDATE') ELSE false END) AS sequences,
 (SELECT count(*) FROM pg_class c WHERE c.relnamespace='app'::regnamespace
    AND c.relkind='r' AND has_table_privilege(r.oid,c.oid,'TRUNCATE')) AS truncatable_app,
 has_table_privilege(r.oid,'ref.role_segment'::regclass,'UPDATE,INSERT,DELETE,TRUNCATE') AS map_write,
 (SELECT count(*) FROM pg_class c WHERE c.relnamespace='app'::regnamespace
    AND c.relkind='r' AND c.relowner=r.oid) AS own_app,
 (SELECT count(*) FROM pg_class c WHERE c.relnamespace='stg'::regnamespace AND c.relkind='r'
    AND has_any_column_privilege(r.oid,c.oid,'SELECT')) AS stg_read
FROM r ORDER BY rolname;

-- 4. Устойчивость определения сегмента к пустым, частичным и мусорным значениям GUC.
BEGIN READ ONLY;
SET LOCAL SESSION AUTHORIZATION lab3_user1;
DO $review$
BEGIN
    RAISE NOTICE 'login=% role=% configured_role=%',session_user,current_user,current_setting('role');
    RAISE NOTICE 'without context: segment=% visible=%',app.current_segment_id(),(SELECT count(*) FROM app.customer);
    PERFORM set_config('app.segment_id','',true);
    PERFORM set_config('app.actor_id','',true);
    RAISE NOTICE 'both empty: segment=% visible=%',app.current_segment_id(),(SELECT count(*) FROM app.customer);
    PERFORM set_config('app.segment_id','1',true);
    RAISE NOTICE 'partial: segment=% visible=%',app.current_segment_id(),(SELECT count(*) FROM app.customer);
    PERFORM set_config('app.actor_id','invalid',true);
    RAISE NOTICE 'garbage actor: segment=% visible=%',app.current_segment_id(),(SELECT count(*) FROM app.customer);
    PERFORM set_config('app.segment_id','invalid',true);
    PERFORM set_config('app.actor_id','1',true);
    RAISE NOTICE 'garbage segment: segment=% visible=%',app.current_segment_id(),(SELECT count(*) FROM app.customer);
    BEGIN
        PERFORM app.set_session_ctx(0,1);
        RAISE NOTICE 'invalid input unexpectedly accepted';
    EXCEPTION WHEN invalid_parameter_value THEN
        RAISE NOTICE 'invalid input: SQLSTATE=% message=%',SQLSTATE,SQLERRM;
    END;
    PERFORM app.set_session_ctx(1,1);
    RAISE NOTICE 'valid pair: segment=% visible=%',app.current_segment_id(),(SELECT count(*) FROM app.customer);
END
$review$;
ROLLBACK;

-- 5. Ограничения и индексы сегментации по таблицам.
SELECT c.relname, a.attnotnull,
       count(*) FILTER (WHERE k.confrelid='ref.segment'::regclass) AS segment_fks,
       count(*) FILTER (WHERE k.conname LIKE 'ck_seg_%') AS segment_checks,
       count(*) FILTER (WHERE k.conname LIKE 'fk_seg_%') AS composite_fks,
       bool_and(k.convalidated) AS validated,
       EXISTS (SELECT FROM pg_indexes i WHERE i.schemaname='app' AND i.tablename=c.relname
               AND i.indexname='idx_rls_'||c.relname) AS has_index
FROM pg_class c JOIN pg_attribute a ON a.attrelid=c.oid AND a.attname='segment_id'
JOIN pg_constraint k ON k.conrelid=c.oid
WHERE c.relnamespace='app'::regnamespace AND c.relkind='r'
GROUP BY c.relname,a.attnotnull ORDER BY c.relname;

-- 6. ENABLE RLS / FORCE RLS и число политик.
SELECT c.relname, c.relrowsecurity, c.relforcerowsecurity,
       count(p.policyname) AS policies
FROM pg_class AS c JOIN pg_policies AS p ON p.tablename=c.relname
WHERE c.relnamespace='app'::regnamespace AND p.schemaname='app'
GROUP BY c.oid ORDER BY c.relname;

-- 7. Состав политик: одинаковые на всех таблицах.
SELECT policyname,cmd,roles,qual,with_check,count(*) AS tables
FROM pg_policies WHERE schemaname='app'
GROUP BY policyname,cmd,roles,qual,with_check ORDER BY policyname;

-- 8. Политики таблицы транзакций (без политики аудитора).
SELECT policyname, cmd, roles, qual AS using_expr, with_check
FROM pg_policies
WHERE schemaname='app' AND tablename='transaction' AND policyname <> 'rls_auditor'
ORDER BY cmd;

-- 9. Права на столбцы и функции.
SELECT r AS role,
       has_schema_privilege(r,'app','USAGE') AS app_usage,
       has_column_privilege(r,'app.transaction','segment_id','SELECT') AS seg_read,
       has_column_privilege(r,'app.transaction','segment_id','INSERT') AS seg_insert,
       has_column_privilege(r,'app.transaction','segment_id','UPDATE') AS seg_update,
       has_table_privilege(r,'app.transaction','DELETE') AS tx_delete,
       has_table_privilege(r,'app.card','DELETE') AS card_delete,
       has_function_privilege(r,'app.set_session_ctx(bigint,bigint)','EXECUTE') AS set_ctx
FROM unnest(ARRAY['lab3_user1','lab3_user2','auditor']) AS r;

-- 10. Политики аудитора.
SELECT tablename, policyname, roles, cmd, qual, with_check
FROM pg_policies
WHERE schemaname='app' AND policyname='rls_auditor'
ORDER BY tablename;

-- 11. Аудитор без повышенных прав и без доступа к секретным полям.
SELECT current_user, session_user,
       (SELECT count(*) FROM app.customer) AS customers,
       (SELECT count(*) FROM app.transaction) AS transactions,
       (SELECT rolsuper OR rolbypassrls FROM pg_roles WHERE rolname='auditor') AS auditor_elevated,
       has_column_privilege('auditor','app.customer','passport_enc','SELECT') AS passport_access,
       has_column_privilege('auditor','app.customer','tax_id_enc','SELECT') AS tax_id_access,
       has_column_privilege('auditor','app.auth_credential','password_hash','SELECT') AS password_hash_access,
       has_column_privilege('auditor','app.card','pan_token_enc','SELECT') AS pan_enc_access;

-- 12. Определение функций: SECURITY DEFINER, search_path, владелец.
SELECT proname, pg_get_userbyid(proowner) AS owner, prosecdef, proconfig
FROM pg_proc
WHERE pronamespace='app'::regnamespace
  AND proname IN ('current_segment_id','set_session_ctx','validate_transaction_amount')
ORDER BY proname;

SELECT line, trim(sql) AS set_session_ctx_source
FROM pg_proc p
CROSS JOIN LATERAL regexp_split_to_table(
    pg_get_functiondef(p.oid), E'\n') WITH ORDINALITY AS src(sql,line)
WHERE p.oid = 'app.set_session_ctx(bigint,bigint)'::regprocedure
  AND (sql ~ 'set_session_ctx|SECURITY DEFINER|search_path|role_segment|rs\.|set_config')
ORDER BY line;
