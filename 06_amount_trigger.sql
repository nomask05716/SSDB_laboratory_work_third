BEGIN;
RESET ROLE;

GRANT USAGE ON SCHEMA ref TO lab3_rule_owner;
GRANT SELECT ON TABLE ref.currency TO lab3_rule_owner;

CREATE FUNCTION app.validate_transaction_amount()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $amount_rule$
DECLARE
    v_minor  smallint;
    v_active boolean;
BEGIN
    SELECT c.minor_units, c.is_active INTO v_minor, v_active
    FROM ref.currency AS c
    WHERE c.currency_code = NEW.currency_code;

    IF NOT FOUND THEN
        -- Несуществующий код валюты отклоняет внешний ключ.
        RETURN NEW;
    END IF;

    IF NOT v_active THEN
        RAISE EXCEPTION 'Валюта % не активна', NEW.currency_code
            USING ERRCODE = '23514';
    END IF;

    IF NEW.amount IS DISTINCT FROM round(NEW.amount, v_minor) THEN
        RAISE EXCEPTION 'Сумма не соответствует точности валюты % (знаков после запятой: %)',
            NEW.currency_code, v_minor
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$amount_rule$;

ALTER FUNCTION app.validate_transaction_amount() OWNER TO lab3_rule_owner;
REVOKE ALL ON FUNCTION app.validate_transaction_amount() FROM PUBLIC;

-- Смена статуса и описания проверку не запускает: срабатывает только при изменении
-- суммы или валюты, поэтому завершить старую транзакцию в закрытой валюте можно.
CREATE TRIGGER trg_transaction_validate_amount
BEFORE INSERT OR UPDATE OF amount, currency_code ON app.transaction
FOR EACH ROW EXECUTE FUNCTION app.validate_transaction_amount();

COMMIT;
