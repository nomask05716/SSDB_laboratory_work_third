SELECT c.currency_code, c.minor_units, count(t.transaction_id) AS transactions,
       count(t.transaction_id) FILTER (
           WHERE t.amount <> round(t.amount, c.minor_units)) AS invalid
FROM ref.currency c LEFT JOIN app.transaction t USING (currency_code)
GROUP BY c.currency_code, c.minor_units ORDER BY c.currency_code;

BEGIN;
SET LOCAL ROLE lab3_user1;
DO $test$
DECLARE
    v_id bigint;
    v_amount numeric;
BEGIN
    INSERT INTO app.transaction (transaction_type_id, source_account_id, target_account_id, currency_code, amount, segment_id)
    VALUES (1, 1, 2, 'RUB', 10.005, 1) RETURNING transaction_id, amount INTO STRICT v_id, v_amount;
    RAISE NOTICE '%: RUB INSERT accepted amount=% (минимальная единица 0.01)', current_user, v_amount;
    INSERT INTO app.transaction (transaction_type_id, source_account_id, target_account_id, currency_code, amount, segment_id)
    VALUES (1, 1, 2, 'JPY', 100.5, 1) RETURNING amount INTO STRICT v_amount;
    RAISE NOTICE '%: JPY INSERT accepted amount=% (иена без дробной части)', current_user, v_amount;
END
$test$;
ROLLBACK;
