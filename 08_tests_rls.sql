
-- Тест 1. Видимость строк: lab3_user1, lab3_user2, auditor.
BEGIN READ ONLY;
SET LOCAL ROLE lab3_user1;
SELECT current_user AS role,
    (SELECT array_agg(DISTINCT segment_id) FROM app.customer) AS segments,
    (SELECT count(*) FROM app.customer) AS customers,
    (SELECT count(*) FROM app.transaction) AS transactions,
    (SELECT count(*) FROM app.customer WHERE segment_id = 2) AS customers_seg2;
ROLLBACK;

BEGIN READ ONLY;
SET LOCAL ROLE lab3_user2;
SELECT current_user AS role,
    (SELECT array_agg(DISTINCT segment_id) FROM app.customer) AS segments,
    (SELECT count(*) FROM app.customer) AS customers,
    (SELECT count(*) FROM app.transaction) AS transactions,
    (SELECT count(*) FROM app.customer WHERE segment_id = 2) AS customers_seg2;
ROLLBACK;

BEGIN READ ONLY;
SET LOCAL ROLE auditor;
SELECT current_user AS role,
    (SELECT array_agg(DISTINCT segment_id) FROM app.customer) AS segments,
    (SELECT count(*) FROM app.customer) AS customers,
    (SELECT count(*) FROM app.transaction) AS transactions,
    (SELECT count(*) FROM app.customer WHERE segment_id = 2) AS customers_seg2;
ROLLBACK;

-- Тест 2. Аудитор не может изменять данные (42501, permission denied).
BEGIN;
SET LOCAL ROLE auditor;
UPDATE app.transaction SET description = 'тест' WHERE transaction_id = 1;
ROLLBACK;

-- Тест 3. Корректные операции в своём сегменте и нулевой эффект на чужом.
BEGIN;
SET LOCAL ROLE lab3_user1;
DO $test$
DECLARE
    v_card bigint;
    n int;
BEGIN
    INSERT INTO app.card (account_id, pan_token, pan_token_enc, holder_name,
        expiry_month, expiry_year, segment_id)
    VALUES (1, 'tok_lab3_tmp', '\x00', 'TEST HOLDER', 12, 2030, 1)
    RETURNING card_id INTO v_card;
    GET DIAGNOSTICS n = ROW_COUNT;
    RAISE NOTICE 'INSERT own: % row(s), temporary card %', n, v_card;
    UPDATE app.card SET status = 'BLOCKED' WHERE card_id = v_card;
    GET DIAGNOSTICS n = ROW_COUNT;
    RAISE NOTICE 'UPDATE own: % row(s)', n;
    UPDATE app.card SET status = 'BLOCKED' WHERE card_id = 2;
    GET DIAGNOSTICS n = ROW_COUNT;
    RAISE NOTICE 'UPDATE foreign: % row(s)', n;
    DELETE FROM app.card WHERE card_id = 2;
    GET DIAGNOSTICS n = ROW_COUNT;
    RAISE NOTICE 'DELETE foreign: % row(s)', n;
    DELETE FROM app.card WHERE card_id = v_card;
    GET DIAGNOSTICS n = ROW_COUNT;
    RAISE NOTICE 'DELETE own temporary card: % row(s)', n;
END
$test$;
ROLLBACK;

-- Тест 4. INSERT в чужой сегмент (42501, нарушение политики RLS).
BEGIN;
SET LOCAL ROLE lab3_user1;
INSERT INTO app.card (account_id, pan_token, pan_token_enc, holder_name,
                      expiry_month, expiry_year, segment_id)
VALUES (2, 'tok_lab3_bad', '\x00', 'TEST HOLDER', 12, 2030, 2);
ROLLBACK;

-- Тест 5. Перенос своей карты в чужой сегмент (42501, WITH CHECK).
BEGIN;
SET LOCAL ROLE lab3_user1;
UPDATE app.card SET segment_id = 2 WHERE card_id = 1;
ROLLBACK;

-- Тест 6. Подмена сопоставления роли (42501, нет прав на схему ref).
BEGIN;
SET LOCAL ROLE lab3_user1;
UPDATE ref.role_segment SET segment_id = 2 WHERE role_name = current_user;
ROLLBACK;

-- Тест 7. set_session_ctx с чужой парой (42501), дважды.
BEGIN;
SET LOCAL ROLE lab3_user1;
SELECT app.set_session_ctx(2, 1);
ROLLBACK;

BEGIN;
SET LOCAL ROLE lab3_user1;
SELECT app.set_session_ctx(1, 2);
ROLLBACK;

-- Тест 8. Допустимый контекст; транзакция фиксируется, чтобы проверить сброс.
BEGIN;
SET LOCAL SESSION AUTHORIZATION lab3_user1;
SELECT app.set_session_ctx(1, 1);
SELECT current_user AS role, session_user AS login,
       current_setting('app.segment_id', true) AS guc_seg,
       current_setting('app.actor_id', true) AS guc_actor,
       app.current_segment_id() AS validated;
COMMIT;

-- Тест 9. После завершения транзакции работает резервное сопоставление роли.
BEGIN;
SET LOCAL ROLE lab3_user1;
SELECT current_user AS role,
       nullif(current_setting('app.segment_id', true), '') IS NULL AS segment_reset,
       nullif(current_setting('app.actor_id', true), '') IS NULL AS actor_reset,
       app.current_segment_id() AS fallback;
ROLLBACK;

-- Тест 10. Ручная подмена GUC на сегмент 2: сегмент не определяется, строк нет.
BEGIN;
SET LOCAL SESSION AUTHORIZATION lab3_user1;
SET LOCAL app.segment_id = '2';
SET LOCAL app.actor_id = '2';
SELECT session_user AS login, app.current_segment_id() AS validated,
       count(*) AS visible_customers,
       count(*) FILTER (WHERE segment_id = 2) AS foreign_customers
FROM app.customer;
ROLLBACK;

-- Тест 11. Сводка по ролям в одном блоке.
BEGIN READ ONLY;
DO $proof$
DECLARE
    r text;
BEGIN
    FOREACH r IN ARRAY ARRAY['lab3_user1','lab3_user2','auditor'] LOOP
        EXECUTE format('SET LOCAL ROLE %I', r);
        RAISE NOTICE 'role=% customers=% transactions=% segments=%', current_user,
            (SELECT count(*) FROM app.customer),
            (SELECT count(*) FROM app.transaction),
            (SELECT count(DISTINCT segment_id) FROM app.customer);
    END LOOP;
END
$proof$;
ROLLBACK;

-- Тест 12. Аудитор видит все отделения во всех семи таблицах.
BEGIN READ ONLY;
SET LOCAL ROLE auditor;
SELECT 'employee' AS relation, count(*) AS rows, count(DISTINCT segment_id) AS segments FROM app.employee
UNION ALL
SELECT 'customer', count(*), count(DISTINCT segment_id) FROM app.customer
UNION ALL
SELECT 'account', count(*), count(DISTINCT segment_id) FROM app.account
UNION ALL
SELECT 'card', count(*), count(DISTINCT segment_id) FROM app.card
UNION ALL
SELECT 'transaction', count(*), count(DISTINCT segment_id) FROM app.transaction
UNION ALL
SELECT 'auth_credential', count(*), count(DISTINCT segment_id) FROM app.auth_credential
UNION ALL
SELECT 'fraund_alert', count(*), count(DISTINCT segment_id) FROM app.fraund_alert;
ROLLBACK;

-- Тест 15. Аудитор не читает секретные поля (42501) и не использует SELECT *.
BEGIN READ ONLY;
SET LOCAL ROLE auditor;
SELECT passport_enc FROM app.customer;
ROLLBACK;

-- Тест 16. Роли без политик и без сопоставления: строк нет.
BEGIN READ ONLY;
DO $proof$
BEGIN
    SET LOCAL ROLE app_reader;
    RAISE NOTICE 'app_reader: customers=%', (SELECT count(*) FROM app.customer);
    SET LOCAL ROLE lab_reader;
    RAISE NOTICE 'lab_reader: accounts=%', (SELECT count(*) FROM app.account);
END
$proof$;
ROLLBACK;
