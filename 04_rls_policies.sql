BEGIN;
SET LOCAL ROLE app_owner;

DO $migration$
DECLARE
    t text;
BEGIN
    FOREACH t IN ARRAY ARRAY[
        'employee','customer','account','card',
        'transaction','auth_credential','fraund_alert'
    ] LOOP
        EXECUTE format('CREATE POLICY rls_select ON app.%I
            FOR SELECT TO lab3_user1, lab3_user2
            USING (segment_id = app.current_segment_id())', t);
        EXECUTE format('CREATE POLICY rls_insert ON app.%I
            FOR INSERT TO lab3_user1, lab3_user2
            WITH CHECK (segment_id = app.current_segment_id())', t);
        EXECUTE format('CREATE POLICY rls_update ON app.%I
            FOR UPDATE TO lab3_user1, lab3_user2
            USING (segment_id = app.current_segment_id()) WITH CHECK (segment_id = app.current_segment_id())', t);
        EXECUTE format('CREATE POLICY rls_delete ON app.%I
            FOR DELETE TO lab3_user1, lab3_user2
            USING (segment_id = app.current_segment_id())', t);
        EXECUTE format('CREATE POLICY rls_auditor ON app.%I
            FOR SELECT TO auditor USING (true)', t);
    END LOOP;
END
$migration$;

DO $migration$
DECLARE
    t text;
BEGIN
    FOREACH t IN ARRAY ARRAY[
        'employee','customer','account','card',
        'transaction','auth_credential','fraund_alert'
    ] LOOP
        EXECUTE format('ALTER TABLE app.%I ENABLE ROW LEVEL SECURITY', t);
        EXECUTE format('ALTER TABLE app.%I FORCE ROW LEVEL SECURITY', t);
    END LOOP;
END
$migration$;

COMMIT;
 