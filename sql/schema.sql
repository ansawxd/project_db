-- =====================================================================
-- schema.sql — физическая модель БД «Кредитный портфель LendingClub 2007–2018Q4»
-- СУБД: PostgreSQL 14+ (проверено на 16). Источник: dataset.csv (2 260 701 строк × 151 столбец)
-- Этап 1 (аналитик). Карта данных: docs/analysis/data_map.md
--
-- Принятые решения:
--   * 151 столбец → 18 таблиц (9 сущностей + 8 справочников + audit_log), 3НФ + вертикальное
--     разбиение «широкой» таблицы по тематике и по доле пропусков;
--   * не хранятся: member_id (100 % NULL), policy_code (константа), url (выводится из id),
--     grade (выводится из sub_grade), hardship_flag / debt_settlement_flag (выводятся из наличия
--     строки в hardship_plan / debt_settlement);
--   * 33 строки источника — «мусорные» (пусто во всех основных полях, id нечисловой) —
--     при загрузке отбрасываются.
-- =====================================================================

-- Запуск:  psql -d lending -v ON_ERROR_STOP=1 -f sql/schema.sql
-- Весь скрипт идёт одной транзакцией: при ошибке в любом месте не создаётся ничего.
-- Повторный запуск на той же БД упадёт на «already exists». Чтобы пересоздать схему,
-- раскомментируйте следующую строку (удалит все данные схемы lending!).
-- DROP SCHEMA IF EXISTS lending CASCADE;

BEGIN;
CREATE SCHEMA IF NOT EXISTS lending;
SET search_path = lending, public;


-- ---------------------------------------------------------------------
-- dict_state: Справочник: штаты США
-- ---------------------------------------------------------------------
CREATE TABLE dict_state (
    state_code                                 char(2) PRIMARY KEY,
    state_name                                 varchar(40) NOT NULL CONSTRAINT uq_dict_state_state_name UNIQUE
);

-- ---------------------------------------------------------------------
-- dict_home_ownership: Справочник: тип жилья
-- ---------------------------------------------------------------------
CREATE TABLE dict_home_ownership (
    home_ownership_id                          smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    home_ownership                             varchar(10) NOT NULL CONSTRAINT uq_dict_home_ownership_home_ownership UNIQUE
);

-- ---------------------------------------------------------------------
-- dict_verification_status: Справочник: статус верификации дохода
-- ---------------------------------------------------------------------
CREATE TABLE dict_verification_status (
    verification_status_id                     smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    verification_status                        varchar(20) NOT NULL CONSTRAINT uq_dict_verification_status_verification_status UNIQUE
);

-- ---------------------------------------------------------------------
-- dict_application_type: Справочник: тип заявки
-- ---------------------------------------------------------------------
CREATE TABLE dict_application_type (
    application_type_id                        smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    application_type                           varchar(12) NOT NULL CONSTRAINT uq_dict_application_type_application_type UNIQUE
);

-- ---------------------------------------------------------------------
-- dict_purpose: Справочник: цель займа
-- ---------------------------------------------------------------------
CREATE TABLE dict_purpose (
    purpose_id                                 smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    purpose                                    varchar(30) NOT NULL CONSTRAINT uq_dict_purpose_purpose UNIQUE
);

-- ---------------------------------------------------------------------
-- dict_loan_status: Справочник: статусы займа
-- ---------------------------------------------------------------------
CREATE TABLE dict_loan_status (
    loan_status_id                             smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    loan_status                                varchar(60) NOT NULL CONSTRAINT uq_dict_loan_status_loan_status UNIQUE,
    is_bad_outcome                             boolean NOT NULL
);

-- ---------------------------------------------------------------------
-- dict_grade: Справочник: грейды
-- ---------------------------------------------------------------------
CREATE TABLE dict_grade (
    grade                                      char(1) PRIMARY KEY CONSTRAINT chk_dict_grade_grade CHECK (grade ~ '^[A-G]$')
);

-- ---------------------------------------------------------------------
-- dict_sub_grade: Справочник: подгрейды
-- ---------------------------------------------------------------------
CREATE TABLE dict_sub_grade (
    sub_grade                                  char(2) PRIMARY KEY CONSTRAINT chk_dict_sub_grade_sub_grade CHECK (sub_grade ~ '^[A-G][1-5]$'),
    grade                                      char(1) NOT NULL CONSTRAINT fk_dict_sub_grade_grade REFERENCES dict_grade(grade) ON DELETE RESTRICT
);

-- ---------------------------------------------------------------------
-- borrower: Заёмщик (профиль на момент заявки)
-- ---------------------------------------------------------------------
CREATE TABLE borrower (
    borrower_id                                bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
    emp_title                                  text,
    emp_length                                 smallint CONSTRAINT chk_borrower_emp_length CHECK (emp_length BETWEEN 0 AND 10),
    home_ownership_id                          smallint NOT NULL CONSTRAINT fk_borrower_home_ownership_id REFERENCES dict_home_ownership(home_ownership_id) ON DELETE RESTRICT,
    annual_inc                                 numeric(14,2) CONSTRAINT chk_borrower_annual_inc CHECK (annual_inc >= 0),
    verification_status_id                     smallint NOT NULL CONSTRAINT fk_borrower_verification_status_id REFERENCES dict_verification_status(verification_status_id) ON DELETE RESTRICT,
    zip3                                       char(5) CONSTRAINT chk_borrower_zip3 CHECK (zip3 ~ '^[0-9]{3}xx$'),
    state_code                                 char(2) NOT NULL CONSTRAINT fk_borrower_state_code REFERENCES dict_state(state_code) ON DELETE RESTRICT
);

-- ---------------------------------------------------------------------
-- loan: Кредитный договор (заём)
-- ---------------------------------------------------------------------
CREATE TABLE loan (
    loan_id                                    bigint PRIMARY KEY,
    borrower_id                                bigint NOT NULL CONSTRAINT fk_loan_borrower_id REFERENCES borrower(borrower_id) ON DELETE RESTRICT,
    loan_amnt                                  numeric(10,2) NOT NULL CONSTRAINT chk_loan_loan_amnt CHECK (loan_amnt > 0),
    funded_amnt                                numeric(10,2) NOT NULL CONSTRAINT chk_loan_funded_amnt CHECK (funded_amnt > 0),
    funded_amnt_inv                            numeric(10,2) NOT NULL CONSTRAINT chk_loan_funded_amnt_inv CHECK (funded_amnt_inv >= 0),
    term_months                                smallint NOT NULL CONSTRAINT chk_loan_term_months CHECK (term_months IN (36, 60)),
    int_rate                                   numeric(5,2) NOT NULL CONSTRAINT chk_loan_int_rate CHECK (int_rate BETWEEN 0 AND 100),
    installment                                numeric(10,2) NOT NULL CONSTRAINT chk_loan_installment CHECK (installment > 0),
    sub_grade                                  char(2) NOT NULL CONSTRAINT fk_loan_sub_grade REFERENCES dict_sub_grade(sub_grade) ON DELETE RESTRICT,
    issue_d                                    date NOT NULL CONSTRAINT chk_loan_issue_d CHECK (EXTRACT(DAY FROM issue_d) = 1),
    loan_status_id                             smallint NOT NULL CONSTRAINT fk_loan_loan_status_id REFERENCES dict_loan_status(loan_status_id) ON DELETE RESTRICT,
    purpose_id                                 smallint NOT NULL CONSTRAINT fk_loan_purpose_id REFERENCES dict_purpose(purpose_id) ON DELETE RESTRICT,
    application_type_id                        smallint NOT NULL CONSTRAINT fk_loan_application_type_id REFERENCES dict_application_type(application_type_id) ON DELETE RESTRICT,
    initial_list_status                        char(1) NOT NULL CONSTRAINT chk_loan_initial_list_status CHECK (initial_list_status IN ('w','f')),
    pymnt_plan                                 boolean NOT NULL,
    disbursement_method                        varchar(12) NOT NULL CONSTRAINT chk_loan_disbursement_method CHECK (disbursement_method IN ('Cash','DirectPay')),
    CONSTRAINT chk_loan_funded_le_loan CHECK (funded_amnt <= loan_amnt),
    CONSTRAINT chk_loan_inv_le_funded CHECK (funded_amnt_inv <= funded_amnt)
);

-- ---------------------------------------------------------------------
-- loan_text: Текстовые поля заявки
-- ---------------------------------------------------------------------
CREATE TABLE loan_text (
    loan_id                                    bigint PRIMARY KEY CONSTRAINT fk_loan_text_loan_id REFERENCES loan(loan_id) ON DELETE CASCADE,
    title                                      text,
    description                                text
);

-- ---------------------------------------------------------------------
-- loan_repayment: Обслуживание и погашение займа
-- ---------------------------------------------------------------------
CREATE TABLE loan_repayment (
    loan_id                                    bigint PRIMARY KEY CONSTRAINT fk_loan_repayment_loan_id REFERENCES loan(loan_id) ON DELETE CASCADE,
    out_prncp                                  numeric(12,2) NOT NULL CONSTRAINT chk_loan_repayment_out_prncp CHECK (out_prncp >= 0),
    out_prncp_inv                              numeric(12,2) NOT NULL CONSTRAINT chk_loan_repayment_out_prncp_inv CHECK (out_prncp_inv >= 0),
    total_pymnt                                numeric(12,2) NOT NULL CONSTRAINT chk_loan_repayment_total_pymnt CHECK (total_pymnt >= 0),
    total_pymnt_inv                            numeric(12,2) NOT NULL CONSTRAINT chk_loan_repayment_total_pymnt_inv CHECK (total_pymnt_inv >= 0),
    total_rec_prncp                            numeric(12,2) NOT NULL CONSTRAINT chk_loan_repayment_total_rec_prncp CHECK (total_rec_prncp >= 0),
    total_rec_int                              numeric(12,2) NOT NULL CONSTRAINT chk_loan_repayment_total_rec_int CHECK (total_rec_int >= 0),
    total_rec_late_fee                         numeric(12,2) NOT NULL CONSTRAINT chk_loan_repayment_total_rec_late_fee CHECK (total_rec_late_fee >= 0),
    recoveries                                 numeric(12,2) NOT NULL CONSTRAINT chk_loan_repayment_recoveries CHECK (recoveries >= 0),
    collection_recovery_fee                    numeric(12,2) NOT NULL CONSTRAINT chk_loan_repayment_collection_recovery_fee CHECK (collection_recovery_fee >= 0),
    last_pymnt_d                               date,
    last_pymnt_amnt                            numeric(12,2) NOT NULL CONSTRAINT chk_loan_repayment_last_pymnt_amnt CHECK (last_pymnt_amnt >= 0),
    next_pymnt_d                               date,
    last_credit_pull_d                         date,
    last_fico_range_low                        smallint NOT NULL CONSTRAINT chk_loan_repayment_last_fico_range_low CHECK (last_fico_range_low BETWEEN 0 AND 850),
    last_fico_range_high                       smallint NOT NULL CONSTRAINT chk_loan_repayment_last_fico_range_high CHECK (last_fico_range_high BETWEEN 0 AND 850),
    CONSTRAINT chk_loan_repayment_last_fico_order CHECK (last_fico_range_high >= last_fico_range_low)
);

-- ---------------------------------------------------------------------
-- credit_bureau_core: Кредитное досье (базовые показатели)
-- ---------------------------------------------------------------------
CREATE TABLE credit_bureau_core (
    loan_id                                    bigint PRIMARY KEY CONSTRAINT fk_credit_bureau_core_loan_id REFERENCES loan(loan_id) ON DELETE CASCADE,
    fico_range_low                             smallint NOT NULL CONSTRAINT chk_credit_bureau_core_fico_range_low CHECK (fico_range_low BETWEEN 300 AND 850),
    fico_range_high                            smallint NOT NULL CONSTRAINT chk_credit_bureau_core_fico_range_high CHECK (fico_range_high BETWEEN 300 AND 850),
    dti                                        numeric(7,2),
    delinq_2yrs                                smallint CONSTRAINT chk_credit_bureau_core_delinq_2yrs CHECK (delinq_2yrs >= 0),
    earliest_cr_line                           date,
    inq_last_6mths                             smallint CONSTRAINT chk_credit_bureau_core_inq_last_6mths CHECK (inq_last_6mths >= 0),
    mths_since_last_delinq                     smallint CONSTRAINT chk_credit_bureau_core_mths_since_last_delinq CHECK (mths_since_last_delinq >= 0),
    mths_since_last_record                     smallint CONSTRAINT chk_credit_bureau_core_mths_since_last_record CHECK (mths_since_last_record >= 0),
    open_acc                                   smallint CONSTRAINT chk_credit_bureau_core_open_acc CHECK (open_acc >= 0),
    pub_rec                                    smallint CONSTRAINT chk_credit_bureau_core_pub_rec CHECK (pub_rec >= 0),
    revol_bal                                  integer NOT NULL CONSTRAINT chk_credit_bureau_core_revol_bal CHECK (revol_bal >= 0),
    revol_util                                 numeric(7,2) CONSTRAINT chk_credit_bureau_core_revol_util CHECK (revol_util >= 0),
    total_acc                                  smallint CONSTRAINT chk_credit_bureau_core_total_acc CHECK (total_acc >= 0),
    collections_12_mths_ex_med                 smallint CONSTRAINT chk_credit_bureau_core_collections_12_mths_ex_med CHECK (collections_12_mths_ex_med >= 0),
    mths_since_last_major_derog                smallint CONSTRAINT chk_credit_bureau_core_mths_since_last_major_derog CHECK (mths_since_last_major_derog >= 0),
    acc_now_delinq                             smallint CONSTRAINT chk_credit_bureau_core_acc_now_delinq CHECK (acc_now_delinq >= 0),
    chargeoff_within_12_mths                   smallint CONSTRAINT chk_credit_bureau_core_chargeoff_within_12_mths CHECK (chargeoff_within_12_mths >= 0),
    delinq_amnt                                numeric(12,2) CONSTRAINT chk_credit_bureau_core_delinq_amnt CHECK (delinq_amnt >= 0),
    pub_rec_bankruptcies                       smallint CONSTRAINT chk_credit_bureau_core_pub_rec_bankruptcies CHECK (pub_rec_bankruptcies >= 0),
    tax_liens                                  smallint CONSTRAINT chk_credit_bureau_core_tax_liens CHECK (tax_liens >= 0),
    CONSTRAINT chk_credit_bureau_core_fico_order CHECK (fico_range_high >= fico_range_low)
);

-- ---------------------------------------------------------------------
-- credit_bureau_ext: Кредитное досье (расширенные показатели)
-- ---------------------------------------------------------------------
CREATE TABLE credit_bureau_ext (
    loan_id                                    bigint PRIMARY KEY CONSTRAINT fk_credit_bureau_ext_loan_id REFERENCES loan(loan_id) ON DELETE CASCADE,
    tot_coll_amt                               integer CONSTRAINT chk_credit_bureau_ext_tot_coll_amt CHECK (tot_coll_amt >= 0),
    tot_cur_bal                                integer CONSTRAINT chk_credit_bureau_ext_tot_cur_bal CHECK (tot_cur_bal >= 0),
    open_acc_6m                                smallint CONSTRAINT chk_credit_bureau_ext_open_acc_6m CHECK (open_acc_6m >= 0),
    open_act_il                                smallint CONSTRAINT chk_credit_bureau_ext_open_act_il CHECK (open_act_il >= 0),
    open_il_12m                                smallint CONSTRAINT chk_credit_bureau_ext_open_il_12m CHECK (open_il_12m >= 0),
    open_il_24m                                smallint CONSTRAINT chk_credit_bureau_ext_open_il_24m CHECK (open_il_24m >= 0),
    mths_since_rcnt_il                         smallint CONSTRAINT chk_credit_bureau_ext_mths_since_rcnt_il CHECK (mths_since_rcnt_il >= 0),
    total_bal_il                               integer CONSTRAINT chk_credit_bureau_ext_total_bal_il CHECK (total_bal_il >= 0),
    il_util                                    numeric(7,2) CONSTRAINT chk_credit_bureau_ext_il_util CHECK (il_util >= 0),
    open_rv_12m                                smallint CONSTRAINT chk_credit_bureau_ext_open_rv_12m CHECK (open_rv_12m >= 0),
    open_rv_24m                                smallint CONSTRAINT chk_credit_bureau_ext_open_rv_24m CHECK (open_rv_24m >= 0),
    max_bal_bc                                 integer CONSTRAINT chk_credit_bureau_ext_max_bal_bc CHECK (max_bal_bc >= 0),
    all_util                                   numeric(7,2) CONSTRAINT chk_credit_bureau_ext_all_util CHECK (all_util >= 0),
    total_rev_hi_lim                           integer CONSTRAINT chk_credit_bureau_ext_total_rev_hi_lim CHECK (total_rev_hi_lim >= 0),
    inq_fi                                     smallint CONSTRAINT chk_credit_bureau_ext_inq_fi CHECK (inq_fi >= 0),
    total_cu_tl                                smallint CONSTRAINT chk_credit_bureau_ext_total_cu_tl CHECK (total_cu_tl >= 0),
    inq_last_12m                               smallint CONSTRAINT chk_credit_bureau_ext_inq_last_12m CHECK (inq_last_12m >= 0),
    acc_open_past_24mths                       smallint CONSTRAINT chk_credit_bureau_ext_acc_open_past_24mths CHECK (acc_open_past_24mths >= 0),
    avg_cur_bal                                integer CONSTRAINT chk_credit_bureau_ext_avg_cur_bal CHECK (avg_cur_bal >= 0),
    bc_open_to_buy                             integer,
    bc_util                                    numeric(7,2) CONSTRAINT chk_credit_bureau_ext_bc_util CHECK (bc_util >= 0),
    mo_sin_old_il_acct                         smallint CONSTRAINT chk_credit_bureau_ext_mo_sin_old_il_acct CHECK (mo_sin_old_il_acct >= 0),
    mo_sin_old_rev_tl_op                       smallint CONSTRAINT chk_credit_bureau_ext_mo_sin_old_rev_tl_op CHECK (mo_sin_old_rev_tl_op >= 0),
    mo_sin_rcnt_rev_tl_op                      smallint CONSTRAINT chk_credit_bureau_ext_mo_sin_rcnt_rev_tl_op CHECK (mo_sin_rcnt_rev_tl_op >= 0),
    mo_sin_rcnt_tl                             smallint CONSTRAINT chk_credit_bureau_ext_mo_sin_rcnt_tl CHECK (mo_sin_rcnt_tl >= 0),
    mort_acc                                   smallint CONSTRAINT chk_credit_bureau_ext_mort_acc CHECK (mort_acc >= 0),
    mths_since_recent_bc                       smallint CONSTRAINT chk_credit_bureau_ext_mths_since_recent_bc CHECK (mths_since_recent_bc >= 0),
    mths_since_recent_bc_dlq                   smallint CONSTRAINT chk_credit_bureau_ext_mths_since_recent_bc_dlq CHECK (mths_since_recent_bc_dlq >= 0),
    mths_since_recent_inq                      smallint CONSTRAINT chk_credit_bureau_ext_mths_since_recent_inq CHECK (mths_since_recent_inq >= 0),
    mths_since_recent_revol_delinq             smallint CONSTRAINT chk_credit_bureau_ext_mths_since_recent_revol_delinq CHECK (mths_since_recent_revol_delinq >= 0),
    num_accts_ever_120_pd                      smallint CONSTRAINT chk_credit_bureau_ext_num_accts_ever_120_pd CHECK (num_accts_ever_120_pd >= 0),
    num_actv_bc_tl                             smallint CONSTRAINT chk_credit_bureau_ext_num_actv_bc_tl CHECK (num_actv_bc_tl >= 0),
    num_actv_rev_tl                            smallint CONSTRAINT chk_credit_bureau_ext_num_actv_rev_tl CHECK (num_actv_rev_tl >= 0),
    num_bc_sats                                smallint CONSTRAINT chk_credit_bureau_ext_num_bc_sats CHECK (num_bc_sats >= 0),
    num_bc_tl                                  smallint CONSTRAINT chk_credit_bureau_ext_num_bc_tl CHECK (num_bc_tl >= 0),
    num_il_tl                                  smallint CONSTRAINT chk_credit_bureau_ext_num_il_tl CHECK (num_il_tl >= 0),
    num_op_rev_tl                              smallint CONSTRAINT chk_credit_bureau_ext_num_op_rev_tl CHECK (num_op_rev_tl >= 0),
    num_rev_accts                              smallint CONSTRAINT chk_credit_bureau_ext_num_rev_accts CHECK (num_rev_accts >= 0),
    num_rev_tl_bal_gt_0                        smallint CONSTRAINT chk_credit_bureau_ext_num_rev_tl_bal_gt_0 CHECK (num_rev_tl_bal_gt_0 >= 0),
    num_sats                                   smallint CONSTRAINT chk_credit_bureau_ext_num_sats CHECK (num_sats >= 0),
    num_tl_120dpd_2m                           smallint CONSTRAINT chk_credit_bureau_ext_num_tl_120dpd_2m CHECK (num_tl_120dpd_2m >= 0),
    num_tl_30dpd                               smallint CONSTRAINT chk_credit_bureau_ext_num_tl_30dpd CHECK (num_tl_30dpd >= 0),
    num_tl_90g_dpd_24m                         smallint CONSTRAINT chk_credit_bureau_ext_num_tl_90g_dpd_24m CHECK (num_tl_90g_dpd_24m >= 0),
    num_tl_op_past_12m                         smallint CONSTRAINT chk_credit_bureau_ext_num_tl_op_past_12m CHECK (num_tl_op_past_12m >= 0),
    pct_tl_nvr_dlq                             numeric(5,2) CONSTRAINT chk_credit_bureau_ext_pct_tl_nvr_dlq CHECK (pct_tl_nvr_dlq BETWEEN 0 AND 100),
    percent_bc_gt_75                           numeric(5,2) CONSTRAINT chk_credit_bureau_ext_percent_bc_gt_75 CHECK (percent_bc_gt_75 BETWEEN 0 AND 100),
    tot_hi_cred_lim                            integer CONSTRAINT chk_credit_bureau_ext_tot_hi_cred_lim CHECK (tot_hi_cred_lim >= 0),
    total_bal_ex_mort                          integer CONSTRAINT chk_credit_bureau_ext_total_bal_ex_mort CHECK (total_bal_ex_mort >= 0),
    total_bc_limit                             integer CONSTRAINT chk_credit_bureau_ext_total_bc_limit CHECK (total_bc_limit >= 0),
    total_il_high_credit_limit                 integer CONSTRAINT chk_credit_bureau_ext_total_il_high_credit_limit CHECK (total_il_high_credit_limit >= 0)
);

-- ---------------------------------------------------------------------
-- joint_application: Совместная заявка (созаёмщик)
-- ---------------------------------------------------------------------
CREATE TABLE joint_application (
    loan_id                                    bigint PRIMARY KEY CONSTRAINT fk_joint_application_loan_id REFERENCES loan(loan_id) ON DELETE CASCADE,
    annual_inc_joint                           numeric(14,2) CONSTRAINT chk_joint_application_annual_inc_joint CHECK (annual_inc_joint >= 0),
    dti_joint                                  numeric(7,2),
    verification_status_joint_id               smallint CONSTRAINT fk_joint_application_verification_status_joint_id REFERENCES dict_verification_status(verification_status_id) ON DELETE RESTRICT,
    revol_bal_joint                            integer CONSTRAINT chk_joint_application_revol_bal_joint CHECK (revol_bal_joint >= 0),
    sec_app_fico_range_low                     smallint CONSTRAINT chk_joint_application_sec_app_fico_range_low CHECK (sec_app_fico_range_low BETWEEN 300 AND 850),
    sec_app_fico_range_high                    smallint CONSTRAINT chk_joint_application_sec_app_fico_range_high CHECK (sec_app_fico_range_high BETWEEN 300 AND 850),
    sec_app_earliest_cr_line                   date,
    sec_app_inq_last_6mths                     smallint CONSTRAINT chk_joint_application_sec_app_inq_last_6mths CHECK (sec_app_inq_last_6mths >= 0),
    sec_app_mort_acc                           smallint CONSTRAINT chk_joint_application_sec_app_mort_acc CHECK (sec_app_mort_acc >= 0),
    sec_app_open_acc                           smallint CONSTRAINT chk_joint_application_sec_app_open_acc CHECK (sec_app_open_acc >= 0),
    sec_app_revol_util                         numeric(7,2) CONSTRAINT chk_joint_application_sec_app_revol_util CHECK (sec_app_revol_util >= 0),
    sec_app_open_act_il                        smallint CONSTRAINT chk_joint_application_sec_app_open_act_il CHECK (sec_app_open_act_il >= 0),
    sec_app_num_rev_accts                      smallint CONSTRAINT chk_joint_application_sec_app_num_rev_accts CHECK (sec_app_num_rev_accts >= 0),
    sec_app_chargeoff_within_12_mths           smallint CONSTRAINT chk_joint_application_sec_app_chargeoff_within_12_mths CHECK (sec_app_chargeoff_within_12_mths >= 0),
    sec_app_collections_12_mths_ex_med         smallint CONSTRAINT chk_joint_application_sec_app_collections_12_mths_ex_med CHECK (sec_app_collections_12_mths_ex_med >= 0),
    sec_app_mths_since_last_major_derog        smallint CONSTRAINT chk_joint_application_sec_app_mths_since_last_major_derog CHECK (sec_app_mths_since_last_major_derog >= 0),
    CONSTRAINT chk_joint_application_sec_fico_order CHECK (sec_app_fico_range_high >= sec_app_fico_range_low)
);

-- ---------------------------------------------------------------------
-- hardship_plan: Программа реструктуризации (hardship)
-- ---------------------------------------------------------------------
CREATE TABLE hardship_plan (
    loan_id                                    bigint PRIMARY KEY CONSTRAINT fk_hardship_plan_loan_id REFERENCES loan(loan_id) ON DELETE CASCADE,
    hardship_type                              varchar(40) NOT NULL,
    hardship_reason                            varchar(40) NOT NULL,
    hardship_status                            varchar(20) NOT NULL,
    deferral_term                              smallint NOT NULL CONSTRAINT chk_hardship_plan_deferral_term CHECK (deferral_term > 0),
    hardship_amount                            numeric(12,2) NOT NULL CONSTRAINT chk_hardship_plan_hardship_amount CHECK (hardship_amount >= 0),
    hardship_start_date                        date NOT NULL,
    hardship_end_date                          date NOT NULL,
    payment_plan_start_date                    date NOT NULL,
    hardship_length                            smallint NOT NULL CONSTRAINT chk_hardship_plan_hardship_length CHECK (hardship_length > 0),
    hardship_dpd                               smallint NOT NULL CONSTRAINT chk_hardship_plan_hardship_dpd CHECK (hardship_dpd >= 0),
    hardship_loan_status                       varchar(30) NOT NULL,
    orig_projected_additional_accrued_interest numeric(12,2) CONSTRAINT chk_hardship_plan_orig_projected_additional_accrued_interest CHECK (orig_projected_additional_accrued_interest >= 0),
    hardship_payoff_balance_amount             numeric(12,2) NOT NULL CONSTRAINT chk_hardship_plan_hardship_payoff_balance_amount CHECK (hardship_payoff_balance_amount >= 0),
    hardship_last_payment_amount               numeric(12,2) NOT NULL CONSTRAINT chk_hardship_plan_hardship_last_payment_amount CHECK (hardship_last_payment_amount >= 0),
    CONSTRAINT chk_hardship_plan_period_order CHECK (hardship_end_date >= hardship_start_date)
);

-- ---------------------------------------------------------------------
-- debt_settlement: Урегулирование долга (settlement)
-- ---------------------------------------------------------------------
CREATE TABLE debt_settlement (
    loan_id                                    bigint PRIMARY KEY CONSTRAINT fk_debt_settlement_loan_id REFERENCES loan(loan_id) ON DELETE CASCADE,
    debt_settlement_flag_date                  date NOT NULL,
    settlement_status                          varchar(20) NOT NULL,
    settlement_date                            date NOT NULL,
    settlement_amount                          numeric(12,2) NOT NULL CONSTRAINT chk_debt_settlement_settlement_amount CHECK (settlement_amount >= 0),
    settlement_percentage                      numeric(7,2) NOT NULL CONSTRAINT chk_debt_settlement_settlement_percentage CHECK (settlement_percentage >= 0),
    settlement_term                            smallint NOT NULL CONSTRAINT chk_debt_settlement_settlement_term CHECK (settlement_term >= 0)
);

-- ---------------------------------------------------------------------
-- audit_log: Журнал аудита
-- ---------------------------------------------------------------------
CREATE TABLE audit_log (
    audit_id                                   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    event_time                                 timestamptz DEFAULT now() NOT NULL,
    db_user                                    text DEFAULT current_user NOT NULL,
    table_name                                 text NOT NULL,
    operation                                  char(1) NOT NULL CONSTRAINT chk_audit_log_operation CHECK (operation IN ('I','U','D')),
    row_pk                                     text,
    old_data                                   jsonb,
    new_data                                   jsonb
);

-- ---------------------------------------------------------------------
-- Начальное наполнение справочников
-- (после загрузки данных проверить: SELECT DISTINCT <поле> FROM staging — расхождения добавить)
-- ---------------------------------------------------------------------
INSERT INTO dict_state (state_code, state_name) VALUES
    ('AL', 'Alabama'),
    ('AK', 'Alaska'),
    ('AZ', 'Arizona'),
    ('AR', 'Arkansas'),
    ('CA', 'California'),
    ('CO', 'Colorado'),
    ('CT', 'Connecticut'),
    ('DE', 'Delaware'),
    ('DC', 'District of Columbia'),
    ('FL', 'Florida'),
    ('GA', 'Georgia'),
    ('HI', 'Hawaii'),
    ('ID', 'Idaho'),
    ('IL', 'Illinois'),
    ('IN', 'Indiana'),
    ('IA', 'Iowa'),
    ('KS', 'Kansas'),
    ('KY', 'Kentucky'),
    ('LA', 'Louisiana'),
    ('ME', 'Maine'),
    ('MD', 'Maryland'),
    ('MA', 'Massachusetts'),
    ('MI', 'Michigan'),
    ('MN', 'Minnesota'),
    ('MS', 'Mississippi'),
    ('MO', 'Missouri'),
    ('MT', 'Montana'),
    ('NE', 'Nebraska'),
    ('NV', 'Nevada'),
    ('NH', 'New Hampshire'),
    ('NJ', 'New Jersey'),
    ('NM', 'New Mexico'),
    ('NY', 'New York'),
    ('NC', 'North Carolina'),
    ('ND', 'North Dakota'),
    ('OH', 'Ohio'),
    ('OK', 'Oklahoma'),
    ('OR', 'Oregon'),
    ('PA', 'Pennsylvania'),
    ('RI', 'Rhode Island'),
    ('SC', 'South Carolina'),
    ('SD', 'South Dakota'),
    ('TN', 'Tennessee'),
    ('TX', 'Texas'),
    ('UT', 'Utah'),
    ('VT', 'Vermont'),
    ('VA', 'Virginia'),
    ('WA', 'Washington'),
    ('WV', 'West Virginia'),
    ('WI', 'Wisconsin'),
    ('WY', 'Wyoming');

INSERT INTO dict_home_ownership (home_ownership) VALUES ('MORTGAGE'), ('RENT'), ('OWN'), ('ANY'), ('OTHER'), ('NONE');
INSERT INTO dict_verification_status (verification_status) VALUES ('Verified'), ('Source Verified'), ('Not Verified');
INSERT INTO dict_application_type (application_type) VALUES ('Individual'), ('Joint App');
INSERT INTO dict_purpose (purpose) VALUES
    ('debt_consolidation'), ('credit_card'), ('home_improvement'), ('other'), ('major_purchase'),
    ('medical'), ('small_business'), ('car'), ('vacation'), ('moving'), ('house'), ('wedding'),
    ('renewable_energy'), ('educational');
INSERT INTO dict_loan_status (loan_status, is_bad_outcome) VALUES
    ('Fully Paid', false), ('Current', false), ('In Grace Period', false),
    ('Late (16-30 days)', false), ('Late (31-120 days)', false),
    ('Charged Off', true), ('Default', true),
    ('Does not meet the credit policy. Status:Fully Paid', false),
    ('Does not meet the credit policy. Status:Charged Off', true);
INSERT INTO dict_grade (grade) VALUES ('A'), ('B'), ('C'), ('D'), ('E'), ('F'), ('G');
INSERT INTO dict_sub_grade (sub_grade, grade)
SELECT g.grade || n, g.grade FROM dict_grade g CROSS JOIN generate_series(1, 5) AS n;


-- ---------------------------------------------------------------------
-- ИНДЕКСЫ
-- ---------------------------------------------------------------------
-- B-tree: выборки по периоду выдачи, фильтр/группировка по статусу и рейтингу
CREATE INDEX idx_loan_issue_d            ON loan (issue_d);
CREATE INDEX idx_loan_status_subgrade    ON loan (loan_status_id, sub_grade);
CREATE INDEX idx_loan_purpose            ON loan (purpose_id);
CREATE INDEX idx_loan_sub_grade          ON loan (sub_grade);      -- FK + группировка по рейтингу
-- Остальные FK на справочники (home_ownership_id, verification_status_id, application_type_id)
-- без индексов: 2–6 значений, индекс не ускорит выборку, а справочники не удаляются.
-- B-tree по внешнему ключу (JOIN заём → заёмщик, каскадные проверки)
CREATE INDEX idx_loan_borrower           ON loan (borrower_id);
-- B-tree: ТОП-N по доходу, агрегаты по штатам
CREATE INDEX idx_borrower_annual_inc     ON borrower (annual_inc DESC NULLS LAST);
CREATE INDEX idx_borrower_state          ON borrower (state_code);
-- Частичный покрывающий B-tree: только займы с непогашенным остатком (закрытые исключены) —
-- для запросов «общая сумма непогашенных кредитов»
CREATE INDEX idx_repayment_open_balance  ON loan_repayment (loan_id) INCLUDE (out_prncp) WHERE out_prncp > 0;
CREATE INDEX idx_repayment_last_pymnt    ON loan_repayment (last_pymnt_d);
-- B-tree: сегментация по скорингу и долговой нагрузке
CREATE INDEX idx_bureau_core_fico_dti    ON credit_bureau_core (fico_range_low, dti);
CREATE INDEX idx_hardship_status_start   ON hardship_plan (hardship_status, hardship_start_date);
CREATE INDEX idx_settlement_date         ON debt_settlement (settlement_date);

-- GIN: полнотекстовый поиск по названию/описанию займа (только непустые описания)
CREATE INDEX idx_loan_text_fts ON loan_text
    USING gin (to_tsvector('english', coalesce(title, '') || ' ' || coalesce(description, '')));

-- Журнал аудита: BRIN по времени (append-only, физически упорядочен) + GIN по JSONB
CREATE INDEX idx_audit_event_time_brin   ON audit_log USING brin (event_time);
CREATE INDEX idx_audit_table_time        ON audit_log (table_name, event_time);
CREATE INDEX idx_audit_new_data_gin      ON audit_log USING gin (new_data jsonb_path_ops);


-- ---------------------------------------------------------------------
-- КОММЕНТАРИИ (категория данных по 152-ФЗ / 98-ФЗ; используются в матрице доступа)
-- ---------------------------------------------------------------------
COMMENT ON TABLE dict_state IS 'Справочник: штаты США. Нормализация addr_state (51 значение: 50 штатов + DC).';
COMMENT ON TABLE dict_home_ownership IS 'Справочник: тип жилья. Нормализация home_ownership (6 значений).';
COMMENT ON TABLE dict_verification_status IS 'Справочник: статус верификации дохода. Нормализация verification_status (3 значения).';
COMMENT ON TABLE dict_application_type IS 'Справочник: тип заявки. Нормализация application_type (2 значения).';
COMMENT ON TABLE dict_purpose IS 'Справочник: цель займа. Нормализация purpose (14 значений).';
COMMENT ON TABLE dict_loan_status IS 'Справочник: статусы займа. Нормализация loan_status (9 значений) + признак «плохого» исхода для скоринга.';
COMMENT ON TABLE dict_grade IS 'Справочник: грейды. Укрупнённый рейтинг A–G (3НФ: grade функционально зависит от sub_grade).';
COMMENT ON TABLE dict_sub_grade IS 'Справочник: подгрейды. Подгрейд A1–G5 (35 значений) и его грейд.';
COMMENT ON TABLE borrower IS 'Заёмщик (профиль на момент заявки). Социально-экономический профиль заёмщика на дату подачи заявки.';
COMMENT ON TABLE loan IS 'Кредитный договор (заём). Центральная сущность: параметры выданного займа, присвоенный внутренний рейтинг, цель, статус.';
COMMENT ON TABLE loan_text IS 'Текстовые поля заявки. Свободный текст, введённый заёмщиком (название и описание займа).';
COMMENT ON TABLE loan_repayment IS 'Обслуживание и погашение займа. Фактическое состояние обслуживания: остаток долга, платежи, пени, взыскания, даты, последний FICO.';
COMMENT ON TABLE credit_bureau_core IS 'Кредитное досье (базовые показатели). Базовые показатели кредитной истории заёмщика на дату заявки (FICO, DTI, просрочки, запросы, открытые счета), заполнены практически у всех займов.';
COMMENT ON TABLE credit_bureau_ext IS 'Кредитное досье (расширенные показатели). Расширенные показатели бюро кредитных историй (≈50 атрибутов: счета, лимиты, балансы, просрочки по типам кредитов).';
COMMENT ON TABLE joint_application IS 'Совместная заявка (созаёмщик). Данные второго заёмщика при application_type = ''Joint App'' (≈5 % займов).';
COMMENT ON TABLE hardship_plan IS 'Программа реструктуризации (hardship). Программа отсрочки/реструктуризации для заёмщиков в трудной ситуации (≈0,5 % займов; существует ⇔ hardship_flag = ''Y'').';
COMMENT ON TABLE debt_settlement IS 'Урегулирование долга (settlement). Соглашение о частичном погашении долга (≈1,5 % займов; существует ⇔ debt_settlement_flag = ''Y'').';
COMMENT ON TABLE audit_log IS 'Журнал аудита. Журнал изменений таблиц с ПДн/КТ (INSERT/UPDATE/DELETE): кто, когда, где, что менялось (JSONB).';
COMMENT ON COLUMN dict_state.state_code IS '[Открытые] Код штата';
COMMENT ON COLUMN dict_state.state_name IS '[Открытые] Название штата';
COMMENT ON COLUMN dict_home_ownership.home_ownership_id IS '[Открытые] Суррогатный ключ';
COMMENT ON COLUMN dict_home_ownership.home_ownership IS '[Открытые] Значение справочника';
COMMENT ON COLUMN dict_verification_status.verification_status_id IS '[Открытые] Суррогатный ключ';
COMMENT ON COLUMN dict_verification_status.verification_status IS '[Открытые] Значение справочника';
COMMENT ON COLUMN dict_application_type.application_type_id IS '[Открытые] Суррогатный ключ';
COMMENT ON COLUMN dict_application_type.application_type IS '[Открытые] Значение справочника';
COMMENT ON COLUMN dict_purpose.purpose_id IS '[Открытые] Суррогатный ключ';
COMMENT ON COLUMN dict_purpose.purpose IS '[Открытые] Значение справочника';
COMMENT ON COLUMN dict_loan_status.loan_status_id IS '[Открытые] Суррогатный ключ';
COMMENT ON COLUMN dict_loan_status.loan_status IS '[Открытые] Название статуса';
COMMENT ON COLUMN dict_loan_status.is_bad_outcome IS '[Открытые] TRUE для Charged Off / Default (целевая переменная скоринга)';
COMMENT ON COLUMN dict_grade.grade IS '[Открытые] Грейд';
COMMENT ON COLUMN dict_sub_grade.sub_grade IS '[Открытые] Подгрейд';
COMMENT ON COLUMN dict_sub_grade.grade IS '[Открытые] Грейд, к которому относится подгрейд';
COMMENT ON COLUMN borrower.borrower_id IS '[ПДн] Псевдоним заёмщика; при загрузке = id займа';
COMMENT ON COLUMN borrower.emp_title IS '[ПДн] Должность (свободный текст, 7,4 % пропусков)';
COMMENT ON COLUMN borrower.emp_length IS '[ПДн] ''<1 year''→0, ''10+ years''→10';
COMMENT ON COLUMN borrower.home_ownership_id IS '[ПДн] Тип жилья';
COMMENT ON COLUMN borrower.annual_inc IS '[ПДн] Годовой доход (самозаявленный); аналог «выручки» в задании';
COMMENT ON COLUMN borrower.verification_status_id IS '[КТ] Статус верификации дохода';
COMMENT ON COLUMN borrower.zip3 IS '[ПДн] Первые 3 цифры почтового индекса (уже усечён в источнике)';
COMMENT ON COLUMN borrower.state_code IS '[ПДн] Штат проживания';
COMMENT ON COLUMN loan.loan_id IS '[ПДн] Идентификатор займа в источнике';
COMMENT ON COLUMN loan.borrower_id IS '[ПДн] Ссылка на заёмщика';
COMMENT ON COLUMN loan.loan_amnt IS '[ПДн+КТ] Запрошенная сумма';
COMMENT ON COLUMN loan.funded_amnt IS '[ПДн+КТ] Сумма, фактически профинансированная';
COMMENT ON COLUMN loan.funded_amnt_inv IS '[КТ] Сумма, профинансированная инвесторами';
COMMENT ON COLUMN loan.term_months IS '[ПДн+КТ] ''36 months''→36';
COMMENT ON COLUMN loan.int_rate IS '[ПДн+КТ] Процентная ставка, % годовых';
COMMENT ON COLUMN loan.installment IS '[ПДн+КТ] Ежемесячный платёж';
COMMENT ON COLUMN loan.sub_grade IS '[ПДн+КТ] Внутренний кредитный рейтинг A1–G5; grade = первая буква, хранится в dict_sub_grade';
COMMENT ON COLUMN loan.issue_d IS '[ПДн+КТ] ''Dec-2015''→1-е число месяца';
COMMENT ON COLUMN loan.loan_status_id IS '[ПДн+КТ] Текущий статус займа';
COMMENT ON COLUMN loan.purpose_id IS '[ПДн] Заявленная цель займа';
COMMENT ON COLUMN loan.application_type_id IS '[КТ] Индивидуальная / совместная заявка';
COMMENT ON COLUMN loan.initial_list_status IS '[КТ] Начальный тип размещения (whole/fractional)';
COMMENT ON COLUMN loan.pymnt_plan IS '[КТ] pymnt_plan';
COMMENT ON COLUMN loan.disbursement_method IS '[КТ] Способ выдачи';
COMMENT ON COLUMN loan_text.loan_id IS '[ПДн] PK и FK одновременно (связь 1:0..1)';
COMMENT ON COLUMN loan_text.title IS '[ПДн] Название займа (1 % пропусков)';
COMMENT ON COLUMN loan_text.description IS '[ПДн] Описание (94,4 % пропусков)';
COMMENT ON COLUMN loan_repayment.loan_id IS '[ПДн] PK и FK (1:1)';
COMMENT ON COLUMN loan_repayment.out_prncp IS '[ПДн+КТ] Непогашенный основной долг';
COMMENT ON COLUMN loan_repayment.out_prncp_inv IS '[КТ] Непогашенный долг, доля инвесторов';
COMMENT ON COLUMN loan_repayment.total_pymnt IS '[ПДн+КТ] Всего выплачено (округляется до копеек)';
COMMENT ON COLUMN loan_repayment.total_pymnt_inv IS '[КТ] Выплачено инвесторам';
COMMENT ON COLUMN loan_repayment.total_rec_prncp IS '[ПДн+КТ] Погашено основного долга';
COMMENT ON COLUMN loan_repayment.total_rec_int IS '[ПДн+КТ] Получено процентов';
COMMENT ON COLUMN loan_repayment.total_rec_late_fee IS '[ПДн+КТ] Получено штрафов за просрочку';
COMMENT ON COLUMN loan_repayment.recoveries IS '[КТ] Возвраты после списания (charge-off)';
COMMENT ON COLUMN loan_repayment.collection_recovery_fee IS '[КТ] Комиссия за взыскание';
COMMENT ON COLUMN loan_repayment.last_pymnt_d IS '[ПДн+КТ] Месяц последнего платежа (платежей может не быть)';
COMMENT ON COLUMN loan_repayment.last_pymnt_amnt IS '[ПДн+КТ] Сумма последнего платежа';
COMMENT ON COLUMN loan_repayment.next_pymnt_d IS '[ПДн+КТ] Месяц следующего платежа (NULL у закрытых)';
COMMENT ON COLUMN loan_repayment.last_credit_pull_d IS '[ПДн] Дата последнего запроса кредитной истории';
COMMENT ON COLUMN loan_repayment.last_fico_range_low IS '[ПДн] FICO на последнюю проверку (0 — нет данных)';
COMMENT ON COLUMN loan_repayment.last_fico_range_high IS '[ПДн] FICO на последнюю проверку';
COMMENT ON COLUMN credit_bureau_core.loan_id IS '[ПДн] PK и FK (1:1)';
COMMENT ON COLUMN credit_bureau_core.fico_range_low IS '[ПДн] FICO при подаче заявки, нижняя граница';
COMMENT ON COLUMN credit_bureau_core.fico_range_high IS '[ПДн] FICO, верхняя граница';
COMMENT ON COLUMN credit_bureau_core.dti IS '[ПДн] Долговая нагрузка (debt-to-income), %';
COMMENT ON COLUMN credit_bureau_core.delinq_2yrs IS '[ПДн] Просрочки 30+ дней за 2 года';
COMMENT ON COLUMN credit_bureau_core.earliest_cr_line IS '[ПДн] Дата открытия первой кредитной линии';
COMMENT ON COLUMN credit_bureau_core.inq_last_6mths IS '[ПДн] Запросы кредитной истории за 6 мес.';
COMMENT ON COLUMN credit_bureau_core.mths_since_last_delinq IS '[ПДн] Месяцев с последней просрочки (51 % пропусков)';
COMMENT ON COLUMN credit_bureau_core.mths_since_last_record IS '[ПДн] Месяцев с последней публичной записи (84 % пропусков)';
COMMENT ON COLUMN credit_bureau_core.open_acc IS '[ПДн] Открытых кредитных линий';
COMMENT ON COLUMN credit_bureau_core.pub_rec IS '[ПДн] Негативных публичных записей';
COMMENT ON COLUMN credit_bureau_core.revol_bal IS '[ПДн] Остаток по револьверным счетам, $';
COMMENT ON COLUMN credit_bureau_core.revol_util IS '[ПДн] Использование револьверного лимита, % (может быть >100)';
COMMENT ON COLUMN credit_bureau_core.total_acc IS '[ПДн] Всего кредитных линий';
COMMENT ON COLUMN credit_bureau_core.collections_12_mths_ex_med IS '[ПДн] Обращений в коллекторы за 12 мес. (без медицинских)';
COMMENT ON COLUMN credit_bureau_core.mths_since_last_major_derog IS '[ПДн] Месяцев с последней серьёзной просрочки (74 % пропусков)';
COMMENT ON COLUMN credit_bureau_core.acc_now_delinq IS '[ПДн] Счетов в просрочке сейчас';
COMMENT ON COLUMN credit_bureau_core.chargeoff_within_12_mths IS '[ПДн] Списаний за 12 мес.';
COMMENT ON COLUMN credit_bureau_core.delinq_amnt IS '[ПДн] Сумма просроченной задолженности';
COMMENT ON COLUMN credit_bureau_core.pub_rec_bankruptcies IS '[ПДн] Банкротства';
COMMENT ON COLUMN credit_bureau_core.tax_liens IS '[ПДн] Налоговые залоги';
COMMENT ON COLUMN credit_bureau_ext.loan_id IS '[ПДн] PK и FK (0..1; строка есть, если хоть один показатель непуст)';
COMMENT ON COLUMN credit_bureau_ext.tot_coll_amt IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.tot_cur_bal IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.open_acc_6m IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.open_act_il IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.open_il_12m IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.open_il_24m IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.mths_since_rcnt_il IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.total_bal_il IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.il_util IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.open_rv_12m IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.open_rv_24m IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.max_bal_bc IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.all_util IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.total_rev_hi_lim IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.inq_fi IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.total_cu_tl IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.inq_last_12m IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.acc_open_past_24mths IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.avg_cur_bal IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.bc_open_to_buy IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.bc_util IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.mo_sin_old_il_acct IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.mo_sin_old_rev_tl_op IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.mo_sin_rcnt_rev_tl_op IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.mo_sin_rcnt_tl IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.mort_acc IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.mths_since_recent_bc IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.mths_since_recent_bc_dlq IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.mths_since_recent_inq IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.mths_since_recent_revol_delinq IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.num_accts_ever_120_pd IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.num_actv_bc_tl IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.num_actv_rev_tl IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.num_bc_sats IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.num_bc_tl IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.num_il_tl IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.num_op_rev_tl IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.num_rev_accts IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.num_rev_tl_bal_gt_0 IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.num_sats IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.num_tl_120dpd_2m IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.num_tl_30dpd IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.num_tl_90g_dpd_24m IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.num_tl_op_past_12m IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.pct_tl_nvr_dlq IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.percent_bc_gt_75 IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.tot_hi_cred_lim IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.total_bal_ex_mort IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.total_bc_limit IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN credit_bureau_ext.total_il_high_credit_limit IS '[ПДн] Расширенный показатель кредитного бюро (у 3,1 % займов пусто)';
COMMENT ON COLUMN joint_application.loan_id IS '[ПДн] PK и FK (0..1)';
COMMENT ON COLUMN joint_application.annual_inc_joint IS '[ПДн] Совокупный доход заёмщиков';
COMMENT ON COLUMN joint_application.dti_joint IS '[ПДн] Совокупный DTI';
COMMENT ON COLUMN joint_application.verification_status_joint_id IS '[КТ] Верификация совокупного дохода';
COMMENT ON COLUMN joint_application.revol_bal_joint IS '[ПДн] Совокупный револьверный баланс';
COMMENT ON COLUMN joint_application.sec_app_fico_range_low IS '[ПДн] FICO созаёмщика';
COMMENT ON COLUMN joint_application.sec_app_fico_range_high IS '[ПДн] FICO созаёмщика';
COMMENT ON COLUMN joint_application.sec_app_earliest_cr_line IS '[ПДн] Первая кредитная линия созаёмщика';
COMMENT ON COLUMN joint_application.sec_app_inq_last_6mths IS '[ПДн] Запросы за 6 мес.';
COMMENT ON COLUMN joint_application.sec_app_mort_acc IS '[ПДн] Ипотечные счета';
COMMENT ON COLUMN joint_application.sec_app_open_acc IS '[ПДн] Открытые счета';
COMMENT ON COLUMN joint_application.sec_app_revol_util IS '[ПДн] Использование револьверного лимита';
COMMENT ON COLUMN joint_application.sec_app_open_act_il IS '[ПДн] Активные рассрочные счета';
COMMENT ON COLUMN joint_application.sec_app_num_rev_accts IS '[ПДн] Револьверные счета';
COMMENT ON COLUMN joint_application.sec_app_chargeoff_within_12_mths IS '[ПДн] Списания за 12 мес.';
COMMENT ON COLUMN joint_application.sec_app_collections_12_mths_ex_med IS '[ПДн] Обращения в коллекторы';
COMMENT ON COLUMN joint_application.sec_app_mths_since_last_major_derog IS '[ПДн] Мес. с последней серьёзной просрочки';
COMMENT ON COLUMN hardship_plan.loan_id IS '[ПДн] PK и FK (0..1); флаг hardship_flag не хранится — он выводится из наличия строки';
COMMENT ON COLUMN hardship_plan.hardship_type IS '[ПДн+КТ] Тип программы (в данных 1 значение)';
COMMENT ON COLUMN hardship_plan.hardship_reason IS '[ПДн] Причина (9 значений в источнике)';
COMMENT ON COLUMN hardship_plan.hardship_status IS '[ПДн+КТ] Статус программы (3 значения)';
COMMENT ON COLUMN hardship_plan.deferral_term IS '[ПДн+КТ] Срок отсрочки, мес.';
COMMENT ON COLUMN hardship_plan.hardship_amount IS '[ПДн+КТ] Сумма, отнесённая на программу';
COMMENT ON COLUMN hardship_plan.hardship_start_date IS '[ПДн+КТ] Начало программы';
COMMENT ON COLUMN hardship_plan.hardship_end_date IS '[ПДн+КТ] Окончание программы';
COMMENT ON COLUMN hardship_plan.payment_plan_start_date IS '[ПДн+КТ] Начало плана платежей';
COMMENT ON COLUMN hardship_plan.hardship_length IS '[ПДн+КТ] Длительность, мес.';
COMMENT ON COLUMN hardship_plan.hardship_dpd IS '[ПДн+КТ] Дней просрочки на дату начала';
COMMENT ON COLUMN hardship_plan.hardship_loan_status IS '[ПДн+КТ] Статус займа на момент программы (5 значений)';
COMMENT ON COLUMN hardship_plan.orig_projected_additional_accrued_interest IS '[ПДн+КТ] Прогноз доначисленных процентов';
COMMENT ON COLUMN hardship_plan.hardship_payoff_balance_amount IS '[ПДн+КТ] Остаток к погашению';
COMMENT ON COLUMN hardship_plan.hardship_last_payment_amount IS '[ПДн+КТ] Последний платёж по программе';
COMMENT ON COLUMN debt_settlement.loan_id IS '[ПДн] PK и FK (0..1); флаг debt_settlement_flag не хранится — выводится из наличия строки';
COMMENT ON COLUMN debt_settlement.debt_settlement_flag_date IS '[ПДн+КТ] Дата установки флага';
COMMENT ON COLUMN debt_settlement.settlement_status IS '[ПДн+КТ] Статус соглашения (3 значения)';
COMMENT ON COLUMN debt_settlement.settlement_date IS '[ПДн+КТ] Дата соглашения';
COMMENT ON COLUMN debt_settlement.settlement_amount IS '[ПДн+КТ] Согласованная сумма';
COMMENT ON COLUMN debt_settlement.settlement_percentage IS '[ПДн+КТ] Доля от долга, %';
COMMENT ON COLUMN debt_settlement.settlement_term IS '[ПДн+КТ] Срок, мес.';
COMMENT ON COLUMN audit_log.audit_id IS '[КТ] Ключ записи журнала';
COMMENT ON COLUMN audit_log.event_time IS '[КТ] Время события';
COMMENT ON COLUMN audit_log.db_user IS '[КТ] Пользователь БД';
COMMENT ON COLUMN audit_log.table_name IS '[КТ] Таблица-источник';
COMMENT ON COLUMN audit_log.operation IS '[КТ] I / U / D';
COMMENT ON COLUMN audit_log.row_pk IS '[ПДн] Первичный ключ изменённой строки';
COMMENT ON COLUMN audit_log.old_data IS '[ПДн+КТ] Старое состояние строки (содержит копию ПДн/КТ)';
COMMENT ON COLUMN audit_log.new_data IS '[ПДн+КТ] Новое состояние строки';

COMMIT;

-- ---------------------------------------------------------------------
-- ПОСЛЕ ЗАГРУЗКИ ДАННЫХ (выполнить вручную после COPY)
-- ---------------------------------------------------------------------
-- borrower_id при загрузке задаётся явно (= id займа), поэтому счётчик identity
-- остаётся на 1, и следующая вставка без ключа упадёт с «duplicate key».
-- SELECT setval(pg_get_serial_sequence('lending.borrower', 'borrower_id'),
--               (SELECT max(borrower_id) FROM lending.borrower));
-- ANALYZE;   -- статистика для планировщика (2,26 млн строк)
