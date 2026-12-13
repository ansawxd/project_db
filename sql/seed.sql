-- Демонстрационные данные этапа 3. Только для пустой учебной базы.
BEGIN;
SET LOCAL search_path = lending, pg_catalog;
DO $$
BEGIN
    IF EXISTS (SELECT FROM borrower) OR EXISTS (SELECT FROM loan) THEN
        RAISE EXCEPTION 'Для seed.sql нужна пустая учебная база';
    END IF;
END $$;

-- Последний штат образует группу из 19 займов и должен быть скрыт.
CREATE TEMP TABLE demo ON COMMIT DROP AS
SELECT n, state, yr, sub, income, kind, amount, paid, rate,
       CASE WHEN n <= 10 THEN 'medical' WHEN n <= 20 THEN 'other'
            WHEN n <= 45 THEN 'car' ELSE 'credit_card' END AS purpose,
       CASE WHEN n <= 4 THEN 'Charged Off' WHEN n = 21 THEN 'Default'
            ELSE 'Current' END AS status
FROM (VALUES
    (1,  20, 'CA', 2017, 'B2', 60000, 'Individual', 12000, 6000, 12),
    (21, 45, 'NY', 2017, 'A1', 30000, 'Joint App',  10000, 9000,  8),
    (46, 65, 'CA', 2018, 'A1', 100000,'Individual', 20000, 4000,  9),
    (66, 84, 'TX', 2018, 'A1', 100000,'Individual', 20000, 4000,  9)
) AS g(lo, hi, state, yr, sub, income, kind, amount, paid, rate)
CROSS JOIN LATERAL generate_series(lo, hi) AS series(n);

-- Отрицательные тестовые ключи не используют значения последовательности.
INSERT INTO borrower (borrower_id, home_ownership_id, annual_inc, verification_status_id, state_code)
SELECT -n, home_ownership_id, income, verification_status_id, state
FROM demo
CROSS JOIN dict_home_ownership
CROSS JOIN dict_verification_status
WHERE home_ownership = 'RENT' AND verification_status = 'Verified';

INSERT INTO loan (loan_id, borrower_id, loan_amnt, funded_amnt, funded_amnt_inv,
    term_months, int_rate, installment, sub_grade, issue_d, loan_status_id,
    purpose_id, application_type_id, initial_list_status, pymnt_plan, disbursement_method)
SELECT -n, -n, amount, amount, amount, 36, rate, amount / 30.0, sub,
       make_date(yr, 1, 1), loan_status_id, purpose_id, application_type_id, 'w', false, 'Cash'
FROM demo d
JOIN dict_application_type a ON a.application_type = d.kind
JOIN dict_loan_status s ON s.loan_status = d.status
JOIN dict_purpose p USING (purpose);

-- В 2018 году намеренно нет сведений о погашении.
INSERT INTO loan_repayment (loan_id, out_prncp, out_prncp_inv, total_pymnt, total_pymnt_inv,
    total_rec_prncp, total_rec_int, total_rec_late_fee, recoveries, collection_recovery_fee,
    last_pymnt_amnt, last_fico_range_low, last_fico_range_high)
SELECT -n, amount-paid, amount-paid, paid, paid, paid, 0, 0, 0, 0, 300, 700, 704
FROM demo WHERE yr = 2017;
COMMIT;
