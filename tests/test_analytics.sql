-- Только для демонстрационной базы после seed.sql и roles.sql.
BEGIN;
DO $$
DECLARE
    analyst text;
BEGIN
    FOREACH analyst IN ARRAY ARRAY['lending_reporting_analyst', 'lending_risk_analyst'] LOOP
        IF NOT has_table_privilege(analyst, 'lending.v_borrower_portfolio_anon', 'SELECT')
           OR EXISTS (
               SELECT FROM pg_class
               WHERE relnamespace = 'lending'::regnamespace AND relkind = 'r' AND left(relname, 5) <> 'dict_'
                 AND has_any_column_privilege(analyst, oid, 'SELECT')
           ) THEN
            RAISE EXCEPTION 'Проверьте права роли %', analyst;
        END IF;
    END LOOP;
END $$;

SET LOCAL ROLE lending_reporting_analyst;
DO $$
BEGIN
    IF (SELECT COUNT(*) = 3 AND MIN(loan_count) = 20 AND SUM(loan_count) = 65
               AND SUM(funded_total) = 890000 AND SUM(outstanding_total) = 145000
               AND SUM(bad_count) = 5
        FROM lending.v_borrower_portfolio_anon) IS NOT TRUE THEN
        RAISE EXCEPTION 'Неверные итоги или порог группы';
    END IF;
    IF NOT EXISTS (SELECT FROM lending.v_borrower_portfolio_anon
                   WHERE purpose_group = 'other' AND loan_count = 20 AND grade = 'B'
                     AND income_band = '60k_100k' AND principal_paid = 120000)
       OR EXISTS (SELECT FROM lending.v_borrower_portfolio_anon
                  WHERE purpose_group = 'medical' OR state_code = 'TX') THEN
        RAISE EXCEPTION 'Ошибка объединения целей или подавления малых групп';
    END IF;
    IF NOT EXISTS (SELECT FROM lending.v_borrower_portfolio_anon
                   WHERE issue_year = 2018 AND repayment_count = 0 AND observed_funded IS NULL
                     AND outstanding_total IS NULL AND avg_outstanding_principal IS NULL) THEN
        RAISE EXCEPTION 'Неверный учёт отсутствующих погашений';
    END IF;
END $$;
SET LOCAL ROLE lending_risk_analyst;
SELECT COUNT(*) AS visible_groups FROM lending.v_borrower_portfolio_anon;
ROLLBACK;
