-- =====================================================================
-- Ролевой доступ LendingClub. Выполнять суперпользователем либо владельцем объектов
-- с атрибутом CREATEROLE и правом выдавать привилегии на объекты схемы.
-- Роли — NOLOGIN-группы; создайте отдельные LOGIN-учётные записи и включите
-- их в нужную группу через GRANT <group_role> TO <login_user>.
-- =====================================================================

BEGIN;
CREATE SCHEMA IF NOT EXISTS lending;
REVOKE ALL ON SCHEMA lending FROM PUBLIC;

DO $$
DECLARE r text;
BEGIN
    FOREACH r IN ARRAY ARRAY[
        'lending_dba', 'lending_operator', 'lending_support',
        'lending_risk_analyst', 'lending_committee',
        'lending_reporting_analyst', 'lending_security', 'lending_loader'
    ] LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
            EXECUTE format('CREATE ROLE %I NOLOGIN', r);
        END IF;
    END LOOP;
END;
$$;

-- Базовая защита: убрать права PUBLIC на все текущие объекты.
REVOKE ALL ON ALL TABLES IN SCHEMA lending FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA lending FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA lending FROM PUBLIC;

-- DBA: полный доступ к объектам схемы (суперпользовательские полномочия не выдаются).
GRANT USAGE, CREATE ON SCHEMA lending TO lending_dba;
GRANT SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON ALL TABLES IN SCHEMA lending TO lending_dba;
GRANT USAGE, SELECT, UPDATE ON ALL SEQUENCES IN SCHEMA lending TO lending_dba;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA lending TO lending_dba;

-- Справочники доступны на чтение всем прикладным группам.
GRANT USAGE ON SCHEMA lending TO
    lending_operator, lending_support, lending_risk_analyst,
    lending_committee, lending_reporting_analyst, lending_security, lending_loader;
GRANT SELECT ON
    lending.dict_state, lending.dict_home_ownership, lending.dict_verification_status,
    lending.dict_application_type, lending.dict_purpose, lending.dict_loan_status,
    lending.dict_grade, lending.dict_sub_grade
TO lending_operator, lending_support, lending_risk_analyst,
   lending_committee, lending_reporting_analyst, lending_security, lending_loader;

-- Оператор/сопровождение/комитет не получают прямого доступа к клиентским
-- таблицам: в модели нет таблицы назначений и безопасной проверки «свой клиент».
-- Fail-closed соответствует access_matrix.md; после внедрения assignment/RLS
-- выдайте им права через защищённые представления или политики.

-- Аналитика: только агрегированное представление с минимальной группой 20.
-- Не выводим borrower_id/loan_id, zip3, emp_title, свободный текст,
-- медицинские причины и детальные сведения созаёмщика.
CREATE OR REPLACE VIEW lending.v_borrower_portfolio_anon
WITH (security_barrier = true)
AS
SELECT
    EXTRACT(YEAR FROM l.issue_d)::integer AS issue_year,
    CASE WHEN p.purpose = 'medical' THEN 'other' ELSE p.purpose END AS purpose_group,
    l.sub_grade,
    CASE
        WHEN b.annual_inc IS NULL THEN 'unknown'
        WHEN b.annual_inc < 30000 THEN 'under_30k'
        WHEN b.annual_inc < 60000 THEN '30k_60k'
        WHEN b.annual_inc < 100000 THEN '60k_100k'
        ELSE '100k_plus'
    END AS income_band,
    COUNT(*)::bigint AS loan_count,
    ROUND(AVG(l.loan_amnt), 2) AS avg_loan_amount,
    ROUND(AVG(r.out_prncp), 2) AS avg_outstanding_principal,
    ROUND(AVG(l.int_rate), 2) AS avg_interest_rate,
    b.state_code,
    sg.grade,
    a.application_type,
    SUM(l.funded_amnt) AS funded_total,
    SUM(l.int_rate * l.funded_amnt) AS rate_times_funded,
    COUNT(*) FILTER (WHERE st.is_bad_outcome) AS bad_count,
    COUNT(r.loan_id) AS repayment_count,
    SUM(r.out_prncp) AS outstanding_total,
    SUM(r.total_rec_prncp) AS principal_paid,
    SUM(l.funded_amnt) FILTER (WHERE r.loan_id IS NOT NULL) AS observed_funded
FROM lending.loan AS l
JOIN lending.borrower AS b ON b.borrower_id = l.borrower_id
JOIN lending.dict_purpose AS p ON p.purpose_id = l.purpose_id
JOIN lending.dict_sub_grade AS sg ON sg.sub_grade = l.sub_grade
JOIN lending.dict_application_type AS a ON a.application_type_id = l.application_type_id
JOIN lending.dict_loan_status AS st ON st.loan_status_id = l.loan_status_id
LEFT JOIN lending.loan_repayment AS r ON r.loan_id = l.loan_id
GROUP BY 1, 2, 3, 4, b.state_code, sg.grade, a.application_type
HAVING COUNT(*) >= 20;

GRANT SELECT ON lending.v_borrower_portfolio_anon
    TO lending_risk_analyst, lending_reporting_analyst;
GRANT EXECUTE ON FUNCTION lending.calculate_borrower_risk(bigint)
    TO lending_dba;

-- Сотрудник ИБ читает только журнал; запись выполняет SECURITY DEFINER-триггер.
GRANT SELECT ON lending.audit_log TO lending_security;
GRANT USAGE, SELECT ON SEQUENCE lending.audit_log_audit_id_seq TO lending_dba;

-- Загрузчик получает DML только на импортируемые таблицы и sequence borrower.
GRANT SELECT, INSERT, UPDATE ON
    lending.borrower, lending.loan, lending.loan_text, lending.loan_repayment,
    lending.credit_bureau_core, lending.credit_bureau_ext, lending.joint_application,
    lending.hardship_plan, lending.debt_settlement
TO lending_loader;
GRANT USAGE, SELECT, UPDATE ON SEQUENCE lending.borrower_borrower_id_seq TO lending_loader;

-- Аналитическим группам запрещены прямые обращения к базовым таблицам,
-- даже если ранее права были выданы вручную.
REVOKE ALL ON ALL TABLES IN SCHEMA lending FROM
    lending_risk_analyst, lending_reporting_analyst, lending_committee;
GRANT SELECT ON
    lending.dict_state, lending.dict_home_ownership, lending.dict_verification_status,
    lending.dict_application_type, lending.dict_purpose, lending.dict_loan_status,
    lending.dict_grade, lending.dict_sub_grade
TO lending_risk_analyst, lending_reporting_analyst, lending_committee;
GRANT SELECT ON lending.v_borrower_portfolio_anon
    TO lending_risk_analyst, lending_reporting_analyst;
-- Индивидуальный риск по borrower_id доступен только DBA: аналитикам
-- не выдаём функцию, чтобы не раскрывать персональную оценку по ID.

-- Защита будущих объектов, создаваемых текущим владельцем схемы.
ALTER DEFAULT PRIVILEGES IN SCHEMA lending REVOKE ALL ON TABLES FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA lending REVOKE ALL ON SEQUENCES FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA lending REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;

COMMIT;

-- Пример назначения групповых прав персональным LOGIN-пользователям:
-- CREATE ROLE operator_ivan LOGIN PASSWORD 'задайте_секрет_через_защищённый_канал';
-- GRANT lending_operator TO operator_ivan;
-- Не храните реальные пароли в репозитории.
