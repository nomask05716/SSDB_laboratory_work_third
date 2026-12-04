BEGIN;
RESET ROLE;

GRANT USAGE ON SCHEMA app TO lab3_user1, lab3_user2, auditor;

-- Идентификаторы и сегменты.
GRANT SELECT (employee_id, segment_id) ON app.employee TO lab3_user1, lab3_user2;
GRANT SELECT (customer_id, segment_id) ON app.customer TO lab3_user1, lab3_user2;
GRANT SELECT (account_id, segment_id) ON app.account TO lab3_user1, lab3_user2;
GRANT SELECT (credential_id, segment_id) ON app.auth_credential TO lab3_user1, lab3_user2;
GRANT SELECT (alert_id, segment_id) ON app.fraund_alert TO lab3_user1, lab3_user2;

-- Карты: полный набор операций, без шифрованного токена в SELECT.
GRANT SELECT (card_id, account_id, holder_name, expiry_month, expiry_year, status, issued_at, segment_id),
      INSERT (account_id, pan_token, pan_token_enc, holder_name, expiry_month, expiry_year, status, segment_id),
      UPDATE (status, segment_id), DELETE ON app.card
    TO lab3_user1, lab3_user2;

-- Транзакции: чтение, создание и изменение статуса и суммы; удаления нет.
GRANT SELECT (transaction_id, transaction_type_id, source_account_id, target_account_id,currency_code, transaction_uuid, amount, description, status,
              created_at, completed_at, segment_id),
      INSERT (transaction_type_id, source_account_id, target_account_id, currency_code,amount, description, segment_id),
      UPDATE (amount, description, status, completed_at, segment_id) ON app.transaction
    TO lab3_user1, lab3_user2;

GRANT USAGE ON SEQUENCE app.card_card_id_seq, app.transaction_transaction_id_seq
    TO lab3_user1, lab3_user2;

-- Аудитор: все строки, но без шифрованных и секретных полей.
GRANT SELECT ON app.employee, app.account, app.transaction, app.fraund_alert TO auditor;
GRANT SELECT (customer_id, employee_id, branch_id, last_name, first_name, middle_name, birth_date, email, phone, kyc_status, created_at, updated_at, segment_id)
    ON app.customer TO auditor;
GRANT SELECT (card_id, account_id, pan_token, holder_name, expiry_month, expiry_year, status, issued_at, segment_id)
    ON app.card TO auditor;
GRANT SELECT (credential_id, customer_id, login, failed_attempts, locked_until, password_changed, last_login_at, segment_id)
    ON app.auth_credential TO auditor;

COMMIT;
