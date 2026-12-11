-- Самопроверка административных объектов на уже загруженной БД.
-- Запускать после schema.sql, загрузки данных и triggers_functions.sql.
-- Все тестовые UPDATE откатываются; данные не изменяются постоянно.

BEGIN;

DO $$
DECLARE
    v_borrower_id bigint;
    v_income numeric(14,2);
    v_loan_id bigint;
    v_blocked boolean := false;
    v_audit_count bigint;
    v_risk text;
BEGIN
    SELECT borrower_id, annual_inc
      INTO v_borrower_id, v_income
      FROM lending.borrower
     WHERE annual_inc > 0
     ORDER BY borrower_id
     LIMIT 1;

    IF NOT FOUND THEN
        RAISE NOTICE 'SKIP: нет заёмщика с положительным annual_inc для проверки функции/аудита';
    ELSE
        v_risk := lending.calculate_borrower_risk(v_borrower_id);
        IF v_risk NOT IN ('HIGH', 'MEDIUM', 'LOW') THEN
            RAISE EXCEPTION 'Функция риска вернула недопустимое значение: %', v_risk;
        END IF;

        UPDATE lending.borrower
           SET annual_inc = annual_inc
         WHERE borrower_id = v_borrower_id;

        SELECT COUNT(*) INTO v_audit_count
          FROM lending.audit_log
         WHERE table_name = 'lending.borrower'
           AND row_pk = v_borrower_id::text
           AND operation = 'U'
           AND event_time >= transaction_timestamp();
        IF v_audit_count = 0 THEN
            RAISE EXCEPTION 'Триггер аудита не создал запись для borrower_id=%', v_borrower_id;
        END IF;
        RAISE NOTICE 'OK: функция риска вернула %, аудит записал borrower_id=%', v_risk, v_borrower_id;
    END IF;

    SELECT l.loan_id, b.annual_inc
      INTO v_loan_id, v_income
      FROM lending.loan AS l
      JOIN lending.borrower AS b USING (borrower_id)
     WHERE b.annual_inc > 0
       AND b.annual_inc <= 199999997.98
       AND l.loan_amnt <= b.annual_inc * 0.50
     ORDER BY l.loan_id
     LIMIT 1;

    IF NOT FOUND THEN
        RAISE NOTICE 'SKIP: нет подходящего договора для проверки 50%%-го лимита';
    ELSE
        BEGIN
            UPDATE lending.loan
               SET loan_amnt = ROUND(v_income * 0.50, 2) + 1
             WHERE loan_id = v_loan_id;
        EXCEPTION WHEN check_violation THEN
            v_blocked := true;
        END;

        IF NOT v_blocked THEN
            RAISE EXCEPTION 'Триггер лимита не заблокировал договор loan_id=%', v_loan_id;
        END IF;
        RAISE NOTICE 'OK: триггер лимита заблокировал превышение для loan_id=%', v_loan_id;
    END IF;
END;
$$;

ROLLBACK;
