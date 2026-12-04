BEGIN;
SET LOCAL ROLE app_owner;

CREATE TABLE ref.segment (
    segment_id bigint NOT NULL,
    code character varying(30) NOT NULL,
    name character varying(255) NOT NULL,
    CONSTRAINT segment_pkey PRIMARY KEY (segment_id),
    CONSTRAINT segment_branch_fkey FOREIGN KEY (segment_id)
        REFERENCES ref.branch(branch_id) ON DELETE RESTRICT
);

INSERT INTO ref.segment (segment_id, code, name)
SELECT branch_id, branch_code, branch_name
FROM ref.branch;

CREATE TABLE ref.role_segment (
    role_name name NOT NULL,
    segment_id bigint NOT NULL,
    actor_id bigint NOT NULL,
    CONSTRAINT role_segment_actor_id_check CHECK ((actor_id > 0)),
    CONSTRAINT role_segment_actor_id_key UNIQUE (actor_id),
    CONSTRAINT role_segment_pkey PRIMARY KEY (role_name),
    CONSTRAINT role_segment_segment_id_fkey FOREIGN KEY (segment_id)
        REFERENCES ref.segment(segment_id)
);

-- Сопоставление недоступно прикладным ролям; читает его только владелец функций.
REVOKE ALL ON TABLE ref.role_segment FROM PUBLIC, app_reader, app_writer;
GRANT USAGE ON SCHEMA ref, app TO lab3_ctx_owner;
GRANT SELECT ON TABLE ref.role_segment TO lab3_ctx_owner;

-- Столбец segment_id в семи ключевых таблицах app.*
ALTER TABLE app.employee ADD COLUMN segment_id bigint;
ALTER TABLE app.customer ADD COLUMN segment_id bigint;
ALTER TABLE app.account ADD COLUMN segment_id bigint;
ALTER TABLE app.card ADD COLUMN segment_id bigint;
ALTER TABLE app.transaction ADD COLUMN segment_id bigint;
ALTER TABLE app.auth_credential ADD COLUMN segment_id bigint;
ALTER TABLE app.fraund_alert ADD COLUMN segment_id bigint;

-- Заполнение: сотрудник и клиент - по отделению, остальное - по родительской записи.
-- Обновление transaction попадает в audit.transaction_audit (триггер ЛР1).
UPDATE app.employee SET segment_id = branch_id;
UPDATE app.customer SET segment_id = branch_id;

UPDATE app.account AS a SET segment_id = c.segment_id
FROM app.customer AS c WHERE c.customer_id = a.customer_id;

UPDATE app.card AS k SET segment_id = a.segment_id
FROM app.account AS a WHERE a.account_id = k.account_id;

UPDATE app.transaction AS t SET segment_id = a.segment_id
FROM app.account AS a WHERE a.account_id = t.source_account_id;

UPDATE app.auth_credential AS ac SET segment_id = c.segment_id
FROM app.customer AS c WHERE c.customer_id = ac.customer_id;

UPDATE app.fraund_alert AS fa SET segment_id = t.segment_id
FROM app.transaction AS t WHERE t.transaction_id = fa.transaction_id;

ALTER TABLE app.employee ALTER COLUMN segment_id SET NOT NULL;
ALTER TABLE app.customer ALTER COLUMN segment_id SET NOT NULL;
ALTER TABLE app.account ALTER COLUMN segment_id SET NOT NULL;
ALTER TABLE app.card ALTER COLUMN segment_id SET NOT NULL;
ALTER TABLE app.transaction ALTER COLUMN segment_id SET NOT NULL;
ALTER TABLE app.auth_credential ALTER COLUMN segment_id SET NOT NULL;
ALTER TABLE app.fraund_alert ALTER COLUMN segment_id SET NOT NULL;

-- Индексы под условия политик: (segment_id, первичный ключ).
-- Уникальные индексы родительских таблиц служат целями составных внешних ключей.
CREATE UNIQUE INDEX idx_rls_employee    ON app.employee    USING btree (segment_id, employee_id);
CREATE UNIQUE INDEX idx_rls_customer    ON app.customer    USING btree (segment_id, customer_id);
CREATE UNIQUE INDEX idx_rls_account     ON app.account     USING btree (segment_id, account_id);
CREATE UNIQUE INDEX idx_rls_transaction ON app.transaction USING btree (segment_id, transaction_id);
CREATE INDEX idx_rls_card            ON app.card            USING btree (segment_id, card_id);
CREATE INDEX idx_rls_auth_credential ON app.auth_credential USING btree (segment_id, credential_id);
CREATE INDEX idx_rls_fraund_alert    ON app.fraund_alert    USING btree (segment_id, alert_id);

-- Индексы под составные внешние ключи и типовые фильтры.
CREATE INDEX ix_seg_customer_employee   ON app.customer        (segment_id, employee_id);
CREATE INDEX ix_seg_account_customer    ON app.account         (segment_id, customer_id);
CREATE INDEX ix_seg_card_account        ON app.card            (segment_id, account_id);
CREATE INDEX ix_seg_transaction_source  ON app.transaction     (segment_id, source_account_id);
CREATE INDEX ix_seg_transaction_created ON app.transaction     (segment_id, created_at);
CREATE INDEX ix_seg_credential_customer ON app.auth_credential (segment_id, customer_id);
CREATE INDEX ix_seg_alert_transaction   ON app.fraund_alert    (segment_id, transaction_id);

-- Внешние ключи на ref.segment.
ALTER TABLE ONLY app.employee ADD CONSTRAINT employee_segment_id_fkey
    FOREIGN KEY (segment_id) REFERENCES ref.segment(segment_id);
ALTER TABLE ONLY app.customer ADD CONSTRAINT customer_segment_id_fkey
    FOREIGN KEY (segment_id) REFERENCES ref.segment(segment_id);
ALTER TABLE ONLY app.account ADD CONSTRAINT account_segment_id_fkey
    FOREIGN KEY (segment_id) REFERENCES ref.segment(segment_id);
ALTER TABLE ONLY app.card ADD CONSTRAINT card_segment_id_fkey
    FOREIGN KEY (segment_id) REFERENCES ref.segment(segment_id);
ALTER TABLE ONLY app.transaction ADD CONSTRAINT transaction_segment_id_fkey
    FOREIGN KEY (segment_id) REFERENCES ref.segment(segment_id);
ALTER TABLE ONLY app.auth_credential ADD CONSTRAINT auth_credential_segment_id_fkey
    FOREIGN KEY (segment_id) REFERENCES ref.segment(segment_id);
ALTER TABLE ONLY app.fraund_alert ADD CONSTRAINT fraund_alert_segment_id_fkey
    FOREIGN KEY (segment_id) REFERENCES ref.segment(segment_id);

-- Составные внешние ключи: связанные записи только внутри одного сегмента.
ALTER TABLE ONLY app.customer ADD CONSTRAINT fk_seg_customer_employee
    FOREIGN KEY (segment_id, employee_id) REFERENCES app.employee(segment_id, employee_id);
ALTER TABLE ONLY app.account ADD CONSTRAINT fk_seg_account_customer
    FOREIGN KEY (segment_id, customer_id) REFERENCES app.customer(segment_id, customer_id);
ALTER TABLE ONLY app.card ADD CONSTRAINT fk_seg_card_account
    FOREIGN KEY (segment_id, account_id) REFERENCES app.account(segment_id, account_id);
-- Сегмент транзакции задаёт счёт-источник; счёт получателя может быть из другого отделения.
ALTER TABLE ONLY app.transaction ADD CONSTRAINT fk_seg_transaction_account
    FOREIGN KEY (segment_id, source_account_id) REFERENCES app.account(segment_id, account_id);
ALTER TABLE ONLY app.auth_credential ADD CONSTRAINT fk_seg_credential_customer
    FOREIGN KEY (segment_id, customer_id) REFERENCES app.customer(segment_id, customer_id);
-- Проверяющий сотрудник (reviewed_by) может быть из другого отделения.
ALTER TABLE ONLY app.fraund_alert ADD CONSTRAINT fk_seg_alert_transaction
    FOREIGN KEY (segment_id, transaction_id) REFERENCES app.transaction(segment_id, transaction_id);
-- Субъект роли должен работать в сегменте роли.
ALTER TABLE ONLY ref.role_segment ADD CONSTRAINT fk_seg_role_actor
    FOREIGN KEY (segment_id, actor_id) REFERENCES app.employee(segment_id, employee_id);

-- Сегмент сотрудника и клиента совпадает с его отделением.
ALTER TABLE ONLY app.employee ADD CONSTRAINT ck_seg_employee CHECK ((segment_id = branch_id));
ALTER TABLE ONLY app.customer ADD CONSTRAINT ck_seg_customer CHECK ((segment_id = branch_id));

-- Сопоставление тестовых ролей: lab3_user1 -> отделение 1 (employee01),
-- lab3_user2 -> отделение 2 (employee02).
INSERT INTO ref.role_segment (role_name, segment_id, actor_id)
VALUES ('lab3_user1', 1, 1),
       ('lab3_user2', 2, 2);

COMMIT;
