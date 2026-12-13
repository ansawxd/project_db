-- Этап 3. Запуск после roles.sql под любой из двух аналитических ролей.
-- Все итоги относятся только к опубликованным группам (от 20 займов).
-- Суммы в USD. Проценты считаем до округления, по исходным суммам.

-- 1. Объём выдач и известный остаток долга. Отдельно показываем пропуски.
SELECT SUM(loan_count) AS loans,
       SUM(funded_total) AS funded_usd,
       SUM(outstanding_total) AS known_outstanding_usd,
       SUM(loan_count - repayment_count) AS missing_repayments
FROM lending.v_borrower_portfolio_anon;

-- 2. Динамика выдач. Не сравниваем несмежные годы.
WITH yearly AS (
    SELECT issue_year, SUM(funded_total) AS funded
    FROM lending.v_borrower_portfolio_anon
    GROUP BY issue_year
)
SELECT y.issue_year, y.funded,
       ROUND(100 * (y.funded - prev.funded) / NULLIF(prev.funded, 0), 2) AS growth_pct
FROM yearly y
LEFT JOIN yearly prev ON prev.issue_year = y.issue_year - 1
ORDER BY y.issue_year;

-- 3. Средняя ставка по грейду и году выдачи, вес — сумма выдачи.
SELECT issue_year, grade, SUM(loan_count) AS loans,
       ROUND(SUM(rate_times_funded) / NULLIF(SUM(funded_total), 0), 2) AS weighted_rate_pct
FROM lending.v_borrower_portfolio_anon
GROUP BY issue_year, grade
ORDER BY issue_year, grade;

-- 4. Доля неблагоприятных исходов среди всех видимых займов штата за год.
SELECT issue_year, state_code, SUM(loan_count) AS loans,
       SUM(bad_count) AS bad_loans,
       ROUND(100 * SUM(bad_count) / SUM(loan_count), 2) AS bad_pct
FROM lending.v_borrower_portfolio_anon
GROUP BY issue_year, state_code
ORDER BY issue_year, bad_pct DESC, state_code;

-- 5. Три крупнейшие цели по объёму выдач в каждом году, включая равные места.
WITH totals AS (
    SELECT issue_year, purpose_group, SUM(funded_total) AS funded
    FROM lending.v_borrower_portfolio_anon
    GROUP BY issue_year, purpose_group
), ranked AS (
    SELECT totals.*, DENSE_RANK() OVER (PARTITION BY issue_year ORDER BY funded DESC) AS place
    FROM totals
)
SELECT * FROM ranked WHERE place <= 3
ORDER BY issue_year, place, purpose_group;

-- 6. Средняя выдача и остаток по диапазонам годового дохода основного заёмщика.
SELECT income_band, SUM(loan_count) AS loans,
       ROUND(SUM(funded_total) / SUM(loan_count), 2) AS avg_funded,
       ROUND(SUM(outstanding_total) / NULLIF(SUM(repayment_count), 0), 2) AS avg_outstanding
FROM lending.v_borrower_portfolio_anon
GROUP BY income_band
ORDER BY avg_funded DESC, income_band;

-- 7. Сравнение индивидуальных и совместных заявок по типу договора.
SELECT application_type, grade, SUM(loan_count) AS loans,
       ROUND(100 * SUM(bad_count) / SUM(loan_count), 2) AS bad_pct
FROM lending.v_borrower_portfolio_anon
GROUP BY application_type, grade
ORDER BY grade, application_type;

-- 8. В каких группах возвращено менее 80% выданной основной суммы?
-- Берём только договоры с данными о погашении. Это не оценка залога или просрочки.
SELECT issue_year, grade, SUM(repayment_count) AS observed_loans,
       ROUND(100 * SUM(principal_paid) / NULLIF(SUM(observed_funded), 0), 2) AS paid_pct
FROM lending.v_borrower_portfolio_anon
GROUP BY issue_year, grade
HAVING SUM(principal_paid) < 0.80 * SUM(observed_funded)
ORDER BY issue_year, grade;

-- 9. Подгрейды с долей плохих исходов выше средней за тот же год.
WITH risk AS (
    SELECT issue_year, sub_grade, SUM(bad_count) AS bad, SUM(loan_count) AS loans
    FROM lending.v_borrower_portfolio_anon
    GROUP BY issue_year, sub_grade
), compared AS (
    SELECT *, bad / loans AS share,
           SUM(bad) OVER w / SUM(loans) OVER w AS yearly_share
    FROM risk WINDOW w AS (PARTITION BY issue_year)
)
SELECT issue_year, sub_grade, loans, ROUND(100 * share, 2) AS bad_pct,
       ROUND(100 * yearly_share, 2) AS year_bad_pct
FROM compared
WHERE share > yearly_share
ORDER BY issue_year, share DESC, sub_grade;

-- 10. Концентрация выдач по штатам и накопленная доля портфеля.
WITH states AS (
    SELECT state_code, SUM(funded_total) AS funded
    FROM lending.v_borrower_portfolio_anon
    GROUP BY state_code
)
SELECT state_code, funded,
       ROUND(100 * funded / SUM(funded) OVER (), 2) AS share_pct,
       ROUND(100 * SUM(funded) OVER (ORDER BY funded DESC, state_code)
             / SUM(funded) OVER (), 2) AS cumulative_pct
FROM states
ORDER BY funded DESC, state_code;
