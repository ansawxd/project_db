-- =====================================================================
-- Администрирование LendingClub: функции, контроль лимита и аудит.
-- Требуется предварительно выполнить sql/schema.sql.
-- PostgreSQL 14+.
-- =====================================================================

BEGIN;
SET search_path = lending, pg_catalog, public;

-- Риск считается как остаток основного долга / годовой доход заёмщика.
-- В исходном LendingClub нет выручки компании; annual_inc — согласованный
-- в README прокси-показатель годового дохода физического лица.
-- Пороговая шкала учебного проекта: LOW <= 30%, MEDIUM <= 50%, HIGH > 50%.
CREATE OR REPLACE FUNCTION lending.calculate_borrower_risk(p_borrower_id bigint)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = lending, pg_catalog
AS $$
DECLARE
    v_income numeric(14,2);
    v_debt   numeric(18,2);
    v_ratio  numeric;
BEGIN
    SELECT b.annual_inc
      INTO v_income
      FROM lending.borrower AS b
     WHERE b.borrower_id = p_borrower_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Заёмщик с borrower_id=% не найден', p_borrower_id
            USING ERRCODE = 'P0002';
    END IF;

    IF v_income IS NULL OR v_income <= 0 THEN
        RETURN 'HIGH'; -- нет подтверждённого положительного дохода: консервативная оценка
    END IF;

    SELECT COALESCE(SUM(COALESCE(r.out_prncp, l.loan_amnt)), 0)
      INTO v_debt
      FROM lending.loan AS l
      LEFT JOIN lending.loan_repayment AS r USING (loan_id)
     WHERE l.borrower_id = p_borrower_id;

    v_ratio := v_debt / v_income;
    IF v_ratio > 0.50 THEN
        RETURN 'HIGH';
    ELSIF v_ratio > 0.30 THEN
        RETURN 'MEDIUM';
    ELSE
        RETURN 'LOW';
    END IF;
END;
$$;

COMMENT ON FUNCTION lending.calculate_borrower_risk(bigint) IS
'Возвращает HIGH/MEDIUM/LOW по отношению совокупного остатка основного долга к borrower.annual_inc. Пороговая шкала учебная.';

-- Контроль нового/изменяемого договора. Для LendingClub annual_inc является
-- прокси годового дохода, а не выручкой; ограничение применяет правило задания.
CREATE OR REPLACE FUNCTION lending.check_loan_income_limit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = lending, pg_catalog
AS $$
DECLARE
    v_income numeric(14,2);
BEGIN
    SELECT b.annual_inc
      INTO v_income
      FROM lending.borrower AS b
     WHERE b.borrower_id = NEW.borrower_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Невозможно проверить лимит: заёмщик % не найден', NEW.borrower_id
            USING ERRCODE = '23503';
    END IF;

    IF v_income IS NULL OR v_income <= 0 THEN
        RAISE EXCEPTION 'Нельзя создать/изменить договор: для заёмщика % не указан положительный годовой доход', NEW.borrower_id
            USING ERRCODE = '23514';
    END IF;

    IF NEW.loan_amnt > v_income * 0.50 THEN
        RAISE EXCEPTION 'Кредит % превышает лимит 50%% годового дохода (%). Максимальная сумма: %',
            NEW.loan_amnt, v_income, ROUND(v_income * 0.50, 2)
            USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_loan_income_limit ON lending.loan;
CREATE TRIGGER trg_loan_income_limit
BEFORE INSERT OR UPDATE OF borrower_id, loan_amnt ON lending.loan
FOR EACH ROW EXECUTE FUNCTION lending.check_loan_income_limit();

COMMENT ON TRIGGER trg_loan_income_limit ON lending.loan IS
'Не допускает договор свыше 50% годового дохода заёмщика; annual_inc используется как прокси, так как выручки в датасете нет.';

-- Универсальный аудит защищённых таблиц. JSONB фиксирует старое и новое
-- состояние строки. SECURITY DEFINER позволяет писать в audit_log без выдачи
-- прикладным ролям прямого INSERT/UPDATE/DELETE на журнал.
CREATE OR REPLACE FUNCTION lending.write_row_audit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = lending, pg_catalog
AS $$
DECLARE
    v_old jsonb;
    v_new jsonb;
    v_pk  text;
BEGIN
    IF TG_OP = 'INSERT' THEN
        v_new := to_jsonb(NEW);
        v_pk := COALESCE(v_new ->> 'loan_id', v_new ->> 'borrower_id', v_new ->> 'id');
    ELSIF TG_OP = 'UPDATE' THEN
        v_old := to_jsonb(OLD);
        v_new := to_jsonb(NEW);
        v_pk := COALESCE(v_new ->> 'loan_id', v_new ->> 'borrower_id', v_new ->> 'id');
    ELSE
        v_old := to_jsonb(OLD);
        v_pk := COALESCE(v_old ->> 'loan_id', v_old ->> 'borrower_id', v_old ->> 'id');
    END IF;

    INSERT INTO lending.audit_log
        (event_time, db_user, table_name, operation, row_pk, old_data, new_data)
    VALUES
        (clock_timestamp(), session_user, TG_TABLE_SCHEMA || '.' || TG_TABLE_NAME,
         substr(TG_OP, 1, 1), v_pk, v_old, v_new);

    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;
    RETURN NEW;
END;
$$;

-- Аудируем данные клиента, условия договора, кредитное досье, платежи,
-- созаёмщика, реструктуризацию и урегулирование долга.
DO $$
DECLARE
    t text;
    protected_tables text[] := ARRAY[
        'borrower', 'loan', 'loan_text', 'loan_repayment',
        'credit_bureau_core', 'credit_bureau_ext', 'joint_application',
        'hardship_plan', 'debt_settlement'
    ];
BEGIN
    FOREACH t IN ARRAY protected_tables LOOP
        EXECUTE format('DROP TRIGGER IF EXISTS %I ON lending.%I', 'trg_audit_' || t, t);
        EXECUTE format(
            'CREATE TRIGGER %I AFTER INSERT OR UPDATE OR DELETE ON lending.%I FOR EACH ROW EXECUTE FUNCTION lending.write_row_audit()',
            'trg_audit_' || t, t
        );
    END LOOP;
END;
$$;

COMMENT ON FUNCTION lending.write_row_audit() IS
'Транзакционный аудит INSERT/UPDATE/DELETE: пользователь сессии, время, таблица, операция, PK, OLD/NEW JSONB.';

-- Ограничиваем вызов функций. Триггеры продолжат вызывать trigger function.
REVOKE ALL ON FUNCTION lending.calculate_borrower_risk(bigint) FROM PUBLIC;
REVOKE ALL ON FUNCTION lending.check_loan_income_limit() FROM PUBLIC;
REVOKE ALL ON FUNCTION lending.write_row_audit() FROM PUBLIC;

COMMIT;
