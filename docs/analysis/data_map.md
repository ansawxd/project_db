# Описание предметной области и карта данных

- Проект: БД кредитного портфеля LendingClub, потребительские займы 2007–2018Q4
- Этап 1 (роль «аналитик»), СУБД PostgreSQL 16, DDL в [`sql/schema.sql`](../../sql/schema.sql)
- Источник: `dataset.csv`, 2 260 701 строка × 151 столбец; 33 строки служебные (раздел 6)

---

## 1. Описание предметной области

Датасет относится к потребительскому необеспеченному кредитованию и управлению кредитным риском: в нём 2,26 млн займов платформы P2P-кредитования LendingClub (США), выданных с июня 2007 по декабрь 2018 года. Каждая строка описывает один заём: условия сделки, профиль заёмщика на дату заявки, его кредитную историю и то, как заём погашался. В системе автоматизированы андеррайтинг (подгрейд A1–G5 и ставка по FICO и DTI), выдача и финансирование займа инвесторами, приём платежей, взыскание просрочки, реструктуризация (hardship) и урегулирование долга (settlement). Пользователи: кредитные аналитики и андеррайтеры, операторы обслуживания и взыскания, кредитный комитет, риск-менеджеры, инвесторы, администратор БД, специалисты по ИБ и аудиту. По данным решают, одобрять ли заявку и на каких условиях (сумма, срок, ставка, рейтинг), сколько резервировать, как взыскивать просрочку, одобрять ли реструктуризацию и в какие займы вкладывать деньги инвесторов. Целевая переменная скоринга — исход займа: погашен, списан или в дефолте. Ограничение: `member_id` пуст на 100 %, поэтому «заёмщик» в модели — профиль на момент заявки, один заём равен одному профилю. Залога, поручителей и выручки в данных нет: займы необеспеченные, доход самозаявленный (`annual_inc`). Роль поручителя ближе всего у созаёмщика из совместной заявки (`joint_application`).

---

## 2. Сущности и атрибуты (нормализация)

Плоская таблица на 151 столбец приведена к 3НФ и разбита на 18 таблиц: 9 сущностей, 8 справочников и журнал аудита.

- Повторяющиеся значения вынесены в справочники `dict_*`. `grade` лежит в `dict_sub_grade`, потому что однозначно определяется по `sub_grade` (иначе возникла бы транзитивная зависимость).
- Блоки с 95–99 % пропусков (совместная заявка, hardship, settlement) вынесены в отдельные таблицы со связью 1:0..1. Строка есть только там, где есть данные, и не надо хранить ~40 пустых столбцов в каждой из 2,26 млн строк.
- Блок кредитного бюро разделён на `credit_bureau_core` (20 базовых показателей) и `credit_bureau_ext` (50 расширенных).
- Свободный текст вынесен в `loan_text`: к нему нужен отдельный режим доступа.
- Шесть столбцов источника не хранятся: `member_id` (100 % NULL), `policy_code` (константа), `url` (строится из `id`), `grade` (берётся из `sub_grade`), `hardship_flag` и `debt_settlement_flag` (есть строка в дочерней таблице — значит, флаг «Y»).

### 2.1. Основные сущности

#### `borrower` — Заёмщик (профиль на момент заявки)

- Назначение: Социально-экономический профиль заёмщика на дату подачи заявки. member_id в датасете пуст на 100 %, поэтому один заёмщик = один заём (borrower_id := loan_id при загрузке); структура допускает несколько займов на заёмщика.
- Первичный ключ: `borrower_id`
- Ключевые атрибуты: `borrower_id`, `annual_inc`, `emp_length`, `home_ownership_id`, `state_code`
- Обязательные (NOT NULL): `home_ownership_id`, `verification_status_id`, `state_code`
- Уникальные: `borrower_id`
- Ссылочные (FK): `home_ownership_id` → `dict_home_ownership(home_ownership_id)`; `verification_status_id` → `dict_verification_status(verification_status_id)`; `state_code` → `dict_state(state_code)`

#### `loan` — Кредитный договор (заём)

- Назначение: Центральная сущность: параметры выданного займа, присвоенный внутренний рейтинг, цель, статус. Одна строка датасета = один заём.
- Первичный ключ: `loan_id`
- Ключевые атрибуты: `loan_id`, `borrower_id`, `loan_amnt`, `term_months`, `int_rate`, `sub_grade`, `issue_d`, `loan_status_id`
- Обязательные (NOT NULL): `borrower_id`, `loan_amnt`, `funded_amnt`, `funded_amnt_inv`, `term_months`, `int_rate`, `installment`, `sub_grade`, `issue_d`, `loan_status_id`, `purpose_id`, `application_type_id`, `initial_list_status`, `pymnt_plan`, `disbursement_method`
- Уникальные: `loan_id`
- Ссылочные (FK): `borrower_id` → `borrower(borrower_id)`; `sub_grade` → `dict_sub_grade(sub_grade)`; `loan_status_id` → `dict_loan_status(loan_status_id)`; `purpose_id` → `dict_purpose(purpose_id)`; `application_type_id` → `dict_application_type(application_type_id)`

#### `loan_text` — Текстовые поля заявки

- Назначение: Свободный текст, введённый заёмщиком (название и описание займа). Выделен отдельно: большие, разреженные (94 % пропусков в desc) и потенциально содержат прямые идентификаторы (имена, телефоны) — для них нужен отдельный режим доступа.
- Первичный ключ: `loan_id` (одновременно FK на `loan`)
- Ключевые атрибуты: `loan_id`, `title`, `description`
- Обязательные (NOT NULL): только ключ
- Уникальные: `loan_id`
- Ссылочные (FK): `loan_id` → `loan(loan_id)`

#### `loan_repayment` — Обслуживание и погашение займа

- Назначение: Фактическое состояние обслуживания: остаток долга, платежи, пени, взыскания, даты, последний FICO. Источник данных для оценки убытков и резервов.
- Первичный ключ: `loan_id` (одновременно FK на `loan`)
- Ключевые атрибуты: `loan_id`, `out_prncp`, `total_pymnt`, `total_rec_prncp`, `recoveries`, `last_pymnt_d`
- Обязательные (NOT NULL): `out_prncp`, `out_prncp_inv`, `total_pymnt`, `total_pymnt_inv`, `total_rec_prncp`, `total_rec_int`, `total_rec_late_fee`, `recoveries`, `collection_recovery_fee`, `last_pymnt_amnt`, `last_fico_range_low`, `last_fico_range_high`
- Уникальные: `loan_id`
- Ссылочные (FK): `loan_id` → `loan(loan_id)`

#### `credit_bureau_core` — Кредитное досье (базовые показатели)

- Назначение: Базовые показатели кредитной истории заёмщика на дату заявки (FICO, DTI, просрочки, запросы, открытые счета), заполнены практически у всех займов.
- Первичный ключ: `loan_id` (одновременно FK на `loan`)
- Ключевые атрибуты: `loan_id`, `fico_range_low`, `fico_range_high`, `dti`, `delinq_2yrs`, `revol_util`
- Обязательные (NOT NULL): `fico_range_low`, `fico_range_high`, `revol_bal`
- Уникальные: `loan_id`
- Ссылочные (FK): `loan_id` → `loan(loan_id)`

#### `credit_bureau_ext` — Кредитное досье (расширенные показатели)

- Назначение: Расширенные показатели бюро кредитных историй (≈50 атрибутов: счета, лимиты, балансы, просрочки по типам кредитов). Выделены вертикальным разбиением, т.к. появились позже базовых и нужны не во всех запросах — таблица core остаётся узкой и быстрой.
- Первичный ключ: `loan_id` (одновременно FK на `loan`)
- Ключевые атрибуты: `loan_id`, `tot_cur_bal`, `tot_hi_cred_lim`, `all_util`, `bc_util`, `num_tl_90g_dpd_24m`
- Обязательные (NOT NULL): только ключ
- Уникальные: `loan_id`
- Ссылочные (FK): `loan_id` → `loan(loan_id)`

#### `joint_application` — Совместная заявка (созаёмщик)

- Назначение: Данные второго заёмщика при application_type = 'Joint App' (≈5 % займов). Ближайший аналог «поручителя» из общего задания: третье лицо, чьи данные нельзя показывать аналитику в открытом виде.
- Первичный ключ: `loan_id` (одновременно FK на `loan`)
- Ключевые атрибуты: `loan_id`, `annual_inc_joint`, `dti_joint`, `sec_app_fico_range_low`
- Обязательные (NOT NULL): только ключ
- Уникальные: `loan_id`
- Ссылочные (FK): `loan_id` → `loan(loan_id)`; `verification_status_joint_id` → `dict_verification_status(verification_status_id)`

#### `hardship_plan` — Программа реструктуризации (hardship)

- Назначение: Программа отсрочки/реструктуризации для заёмщиков в трудной ситуации (≈0,5 % займов; существует ⇔ hardship_flag = 'Y'). Содержит причины (в т.ч. медицинские) и условия.
- Первичный ключ: `loan_id` (одновременно FK на `loan`)
- Ключевые атрибуты: `loan_id`, `hardship_reason`, `hardship_status`, `hardship_start_date`, `hardship_end_date`, `hardship_amount`
- Обязательные (NOT NULL): `hardship_type`, `hardship_reason`, `hardship_status`, `deferral_term`, `hardship_amount`, `hardship_start_date`, `hardship_end_date`, `payment_plan_start_date`, `hardship_length`, `hardship_dpd`, `hardship_loan_status`, `hardship_payoff_balance_amount`, `hardship_last_payment_amount`
- Уникальные: `loan_id`
- Ссылочные (FK): `loan_id` → `loan(loan_id)`

#### `debt_settlement` — Урегулирование долга (settlement)

- Назначение: Соглашение о частичном погашении долга (≈1,5 % займов; существует ⇔ debt_settlement_flag = 'Y').
- Первичный ключ: `loan_id` (одновременно FK на `loan`)
- Ключевые атрибуты: `loan_id`, `settlement_status`, `settlement_date`, `settlement_amount`, `settlement_percentage`
- Обязательные (NOT NULL): `debt_settlement_flag_date`, `settlement_status`, `settlement_date`, `settlement_amount`, `settlement_percentage`, `settlement_term`
- Уникальные: `loan_id`
- Ссылочные (FK): `loan_id` → `loan(loan_id)`

### 2.2. Справочники и служебные таблицы

| Таблица | Назначение | PK | Ключевые атрибуты | Обязательные | Уникальные | Ссылочные |
|---|---|---|---|---|---|---|
| `dict_state` | Штаты США. Нормализация addr_state (51 значение: 50 штатов + DC). | `state_code` | `state_name` | `state_code`, `state_name` | `state_code`, `state_name` | — |
| `dict_home_ownership` | Тип жилья. Нормализация home_ownership (6 значений). | `home_ownership_id` | `home_ownership` | `home_ownership_id`, `home_ownership` | `home_ownership_id`, `home_ownership` | — |
| `dict_verification_status` | Статус верификации дохода. Нормализация verification_status (3 значения). | `verification_status_id` | `verification_status` | `verification_status_id`, `verification_status` | `verification_status_id`, `verification_status` | — |
| `dict_application_type` | Тип заявки. Нормализация application_type (2 значения). | `application_type_id` | `application_type` | `application_type_id`, `application_type` | `application_type_id`, `application_type` | — |
| `dict_purpose` | Цель займа. Нормализация purpose (14 значений). | `purpose_id` | `purpose` | `purpose_id`, `purpose` | `purpose_id`, `purpose` | — |
| `dict_loan_status` | Статусы займа. Нормализация loan_status (9 значений) + признак «плохого» исхода для скоринга. | `loan_status_id` | `loan_status`, `is_bad_outcome` | `loan_status_id`, `loan_status`, `is_bad_outcome` | `loan_status_id`, `loan_status` | — |
| `dict_grade` | Грейды. Укрупнённый рейтинг A–G (3НФ: grade функционально зависит от sub_grade). | `grade` | — | `grade` | `grade` | — |
| `dict_sub_grade` | Подгрейды. Подгрейд A1–G5 (35 значений) и его грейд. | `sub_grade` | `grade` | `sub_grade`, `grade` | `sub_grade` | `grade` → `dict_grade(grade)` |
| `audit_log` | Журнал изменений таблиц с ПДн/КТ (INSERT/UPDATE/DELETE): кто, когда, где, что менялось (JSONB). Заполняется триггером из этапа 4; создаётся здесь, чтобы схема была целостной. | `audit_id` | `event_time`, `table_name`, `operation`, `old_data`, `new_data` | `audit_id`, `event_time`, `db_user`, `table_name`, `operation` | `audit_id` | — |

Что остаётся ненормализованным (осознанно):

- `zip3` и `state_code` лежат в одной таблице, хотя три цифры индекса почти всегда определяют штат. Связь в данных не проверена (гипотеза), поэтому хранится и то и другое. Проверка: `df.groupby('zip_code')['addr_state'].nunique().gt(1).sum()`.
- `installment` считается из суммы, ставки и срока. Храним как в источнике, чтобы не пересчитывать 2,26 млн строк.
- Строка в `joint_application` должна быть у каждого займа с `application_type = 'Joint App'`. Это правило между таблицами, одним ограничением оно не выражается; проверяем при загрузке.


### 2.3. Связи (ER, упрощённо)

```mermaid
erDiagram
    borrower ||--o{ loan : "borrower_id"
    loan ||--o| loan_text : "loan_id"
    loan ||--|| loan_repayment : "loan_id"
    loan ||--|| credit_bureau_core : "loan_id"
    loan ||--o| credit_bureau_ext : "loan_id"
    loan ||--o| joint_application : "loan_id"
    loan ||--o| hardship_plan : "loan_id"
    loan ||--o| debt_settlement : "loan_id"
    dict_state ||--o{ borrower : "state_code"
    dict_home_ownership ||--o{ borrower : ""
    dict_verification_status ||--o{ borrower : ""
    dict_verification_status ||--o{ joint_application : ""
    dict_purpose ||--o{ loan : ""
    dict_loan_status ||--o{ loan : ""
    dict_application_type ||--o{ loan : ""
    dict_sub_grade ||--o{ loan : "sub_grade"
    dict_grade ||--o{ dict_sub_grade : "grade"
```

### 2.4. Обоснование типов данных

| Тип | Где | Почему |
|---|---|---|
| `bigint` | `loan_id`, `borrower_id`, `audit_id` | идентификаторы источника — до сотен миллионов, запас на рост; единый тип для всех FK |
| `numeric(p,2)` | суммы, платежи, доход | денежные величины без ошибок округления `float` (в источнике `float64`); `total_pymnt` приходит с 6 знаками — округляется до копеек при загрузке |
| `integer` | балансы и лимиты бюро (`tot_cur_bal`, `tot_hi_cred_lim` …) | целые доллары до ~10 млн |
| `smallint` | счётчики, «месяцев с…», FICO, сроки, суррогатные ключи справочников | 2 байта вместо 4: при ~100 таких столбцов × 2,26 млн строк экономия ≈ 450 МБ (2 байта × 100 × 2,26 млн) и меньше индексы по FK |
| `numeric(5,2)` / `(7,2)` | ставки, проценты, DTI, utilization | utilization и DTI могут превышать 100, поэтому запас по разрядам |
| `date` | `issue_d`, `earliest_cr_line`, `*_d` | вместо строк `'Dec-2015'`: диапазонные запросы, арифметика дат, BRIN/B-tree; CHECK на 1-е число месяца |
| `char(2)` / `char(5)` / `char(1)` | штат, `zip3` (`190xx`), `initial_list_status` | фиксированная ширина, CHECK по маске |
| `boolean` | `pymnt_plan`, `is_bad_outcome` | вместо `'n'/'y'` |
| `text` | `emp_title`, `title`, `description` | свободный текст без искусственных лимитов (в PostgreSQL не медленнее `varchar`) |
| `timestamptz`, `jsonb` | `audit_log` | время с зоной; JSONB для старых/новых значений строки, индексируется GIN |

### 2.5. Ограничения целостности

- PRIMARY KEY есть у всех 18 таблиц. В дочерних таблицах `loan_id` одновременно PK и FK, поэтому у займа не больше одной строки в каждой из них.
- FOREIGN KEY — 17 штук. От `loan` к дочерним таблицам `ON DELETE CASCADE`, к справочникам `ON DELETE RESTRICT`: используемое значение справочника удалить нельзя.
- NOT NULL стоит на атрибутах, заполненных у всех валидных строк. В источнике у таких столбцов ровно 33 пропуска, и это служебные строки.
- UNIQUE — названия в справочниках.
- CHECK — 123 ограничения. Доменные: `term_months IN (36,60)`, FICO 300–850, `emp_length` 0–10, маска `zip3`. Неотрицательность сумм и счётчиков. Межстолбцовые: `funded_amnt <= loan_amnt`, `funded_amnt_inv <= funded_amnt`, `fico_range_high >= fico_range_low`, `hardship_end_date >= hardship_start_date`.

### 2.6. Индексы и обоснование

| Индекс | Тип | Для чего |
|---|---|---|
| `idx_loan_issue_d` | B-tree | отбор за «последний год», динамика по месяцам выдачи |
| `idx_loan_status_subgrade` | B-tree (составной) | доля дефолтов по рейтингам, фильтр по статусу |
| `idx_loan_borrower`, `idx_loan_purpose`, `idx_loan_sub_grade` | B-tree | JOIN заём → заёмщик, срез по целям и рейтингу (все три — внешние ключи) |
| `idx_borrower_annual_inc` | B-tree DESC | ТОП-N по доходу |
| `idx_borrower_state` | B-tree | агрегаты по штатам |
| `idx_repayment_open_balance` | B-tree, частичный + INCLUDE | суммы непогашенных займов: индексируются только строки `out_prncp > 0`, значение берётся из индекса (index-only scan) |
| `idx_repayment_last_pymnt`, `idx_bureau_core_fico_dti`, `idx_hardship_status_start`, `idx_settlement_date` | B-tree | срезы по датам, скорингу, программам |
| `idx_loan_text_fts` | GIN (tsvector) | полнотекстовый поиск по названию/описанию займа |
| `idx_audit_event_time_brin` | BRIN | журнал только дописывается, время растёт вместе с физическим порядком строк; индекс намного меньше B-tree (размер сравнить на реальных данных) |
| `idx_audit_new_data_gin` | GIN (jsonb_path_ops) | поиск в старых/новых значениях строки |
| `idx_audit_table_time` | B-tree | фильтр аудита «таблица + период» |

---

## 3. Карта данных

Столбцы: источник · сущность · атрибут (с пометкой PK и FK) · тип · пример · обязательность · уникальность · примечание (категория данных).

`—` — примера нет (в выборке столбец пуст или значение не показывает смысл). `*` — значение иллюстративное: в выгруженной выборке (первые 10 строк) столбец пуст. Реальный пример: `df['<поле>'].dropna().iloc[0]`.

| Источник данных | Сущность | Атрибут | Тип данных | Пример значения | Обязательность | Уникальность | Примечание |
|---|---|---|---|---|---|---|---|
| —(генерируется) | `borrower` | `borrower_id` (PK) | `bigint (identity)` | 68407277 | Да | Да | ПДн (косвенные) |
| dataset.csv · `emp_title` | `borrower` | `emp_title` | `text` | leadman | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `emp_length` | `borrower` | `emp_length` | `smallint` | 10 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `home_ownership` | `borrower` | `home_ownership_id` (FK → dict_home_ownership) | `smallint` | 1 (MORTGAGE) | Да | Нет | ПДн (косвенные) |
| dataset.csv · `annual_inc` | `borrower` | `annual_inc` | `numeric(14,2)` | 55000.00 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `verification_status` | `borrower` | `verification_status_id` (FK → dict_verification_status) | `smallint` | 3 (Not Verified) | Да | Нет | Коммерческая тайна |
| dataset.csv · `zip_code` | `borrower` | `zip3` | `char(5)` | 190xx | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `addr_state` | `borrower` | `state_code` (FK → dict_state) | `char(2)` | PA | Да | Нет | ПДн (косвенные) |
| dataset.csv · `id` | `loan` | `loan_id` (PK) | `bigint` | 68407277 | Да | Да | ПДн (косвенные) |
| —(из borrower) | `loan` | `borrower_id` (FK → borrower) | `bigint` | 68407277 | Да | Нет | ПДн (косвенные) |
| dataset.csv · `loan_amnt` | `loan` | `loan_amnt` | `numeric(10,2)` | 3600.00 | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `funded_amnt` | `loan` | `funded_amnt` | `numeric(10,2)` | 3600.00 | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `funded_amnt_inv` | `loan` | `funded_amnt_inv` | `numeric(10,2)` | 3600.00 | Да | Нет | Коммерческая тайна |
| dataset.csv · `term` | `loan` | `term_months` | `smallint` | 36 | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `int_rate` | `loan` | `int_rate` | `numeric(5,2)` | 13.99 | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `installment` | `loan` | `installment` | `numeric(10,2)` | 123.03 | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `sub_grade` | `loan` | `sub_grade` (FK → dict_sub_grade) | `char(2)` | C4 | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `issue_d` | `loan` | `issue_d` | `date` | 2015-12-01 | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `loan_status` | `loan` | `loan_status_id` (FK → dict_loan_status) | `smallint` | 1 (Fully Paid) | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `purpose` | `loan` | `purpose_id` (FK → dict_purpose) | `smallint` | 1 (debt_consolidation) | Да | Нет | ПДн (косвенные) |
| dataset.csv · `application_type` | `loan` | `application_type_id` (FK → dict_application_type) | `smallint` | 1 (Individual) | Да | Нет | Коммерческая тайна |
| dataset.csv · `initial_list_status` | `loan` | `initial_list_status` | `char(1)` | w | Да | Нет | Коммерческая тайна |
| dataset.csv · `pymnt_plan` | `loan` | `pymnt_plan` | `boolean` | false | Да | Нет | Коммерческая тайна |
| dataset.csv · `disbursement_method` | `loan` | `disbursement_method` | `varchar(12)` | Cash | Да | Нет | Коммерческая тайна |
| dataset.csv · `id` | `loan_text` | `loan_id` (PK, FK → loan) | `bigint` | 68407277 | Да | Да | ПДн (косвенные) |
| dataset.csv · `title` | `loan_text` | `title` | `text` | Debt consolidation | Нет | Нет | ПДн (свободный текст) |
| dataset.csv · `desc` | `loan_text` | `description` | `text` | Pay off credit cards* | Нет | Нет | ПДн (свободный текст) |
| dataset.csv · `id` | `loan_repayment` | `loan_id` (PK, FK → loan) | `bigint` | 68407277 | Да | Да | ПДн (косвенные) |
| dataset.csv · `out_prncp` | `loan_repayment` | `out_prncp` | `numeric(12,2)` | 0.00 | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `out_prncp_inv` | `loan_repayment` | `out_prncp_inv` | `numeric(12,2)` | 0.00 | Да | Нет | Коммерческая тайна |
| dataset.csv · `total_pymnt` | `loan_repayment` | `total_pymnt` | `numeric(12,2)` | 4421.72 | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `total_pymnt_inv` | `loan_repayment` | `total_pymnt_inv` | `numeric(12,2)` | 4421.72 | Да | Нет | Коммерческая тайна |
| dataset.csv · `total_rec_prncp` | `loan_repayment` | `total_rec_prncp` | `numeric(12,2)` | 3600.00 | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `total_rec_int` | `loan_repayment` | `total_rec_int` | `numeric(12,2)` | 821.72 | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `total_rec_late_fee` | `loan_repayment` | `total_rec_late_fee` | `numeric(12,2)` | 0.00 | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `recoveries` | `loan_repayment` | `recoveries` | `numeric(12,2)` | 0.00 | Да | Нет | Коммерческая тайна |
| dataset.csv · `collection_recovery_fee` | `loan_repayment` | `collection_recovery_fee` | `numeric(12,2)` | 0.00 | Да | Нет | Коммерческая тайна |
| dataset.csv · `last_pymnt_d` | `loan_repayment` | `last_pymnt_d` | `date` | 2019-01-01 | Нет | Нет | ПДн + коммерческая тайна |
| dataset.csv · `last_pymnt_amnt` | `loan_repayment` | `last_pymnt_amnt` | `numeric(12,2)` | 122.67 | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `next_pymnt_d` | `loan_repayment` | `next_pymnt_d` | `date` | 2019-04-01 | Нет | Нет | ПДн + коммерческая тайна |
| dataset.csv · `last_credit_pull_d` | `loan_repayment` | `last_credit_pull_d` | `date` | 2019-03-01 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `last_fico_range_low` | `loan_repayment` | `last_fico_range_low` | `smallint` | 560 | Да | Нет | ПДн (косвенные) |
| dataset.csv · `last_fico_range_high` | `loan_repayment` | `last_fico_range_high` | `smallint` | 564 | Да | Нет | ПДн (косвенные) |
| dataset.csv · `id` | `credit_bureau_core` | `loan_id` (PK, FK → loan) | `bigint` | 68407277 | Да | Да | ПДн (косвенные) |
| dataset.csv · `fico_range_low` | `credit_bureau_core` | `fico_range_low` | `smallint` | 675 | Да | Нет | ПДн (косвенные) |
| dataset.csv · `fico_range_high` | `credit_bureau_core` | `fico_range_high` | `smallint` | 679 | Да | Нет | ПДн (косвенные) |
| dataset.csv · `dti` | `credit_bureau_core` | `dti` | `numeric(7,2)` | 5.91 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `delinq_2yrs` | `credit_bureau_core` | `delinq_2yrs` | `smallint` | 0 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `earliest_cr_line` | `credit_bureau_core` | `earliest_cr_line` | `date` | 2003-08-01 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `inq_last_6mths` | `credit_bureau_core` | `inq_last_6mths` | `smallint` | 1 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `mths_since_last_delinq` | `credit_bureau_core` | `mths_since_last_delinq` | `smallint` | 30 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `mths_since_last_record` | `credit_bureau_core` | `mths_since_last_record` | `smallint` | 106 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `open_acc` | `credit_bureau_core` | `open_acc` | `smallint` | 7 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `pub_rec` | `credit_bureau_core` | `pub_rec` | `smallint` | 0 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `revol_bal` | `credit_bureau_core` | `revol_bal` | `integer` | 2765 | Да | Нет | ПДн (косвенные) |
| dataset.csv · `revol_util` | `credit_bureau_core` | `revol_util` | `numeric(7,2)` | 29.70 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `total_acc` | `credit_bureau_core` | `total_acc` | `smallint` | 13 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `collections_12_mths_ex_med` | `credit_bureau_core` | `collections_12_mths_ex_med` | `smallint` | 0 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `mths_since_last_major_derog` | `credit_bureau_core` | `mths_since_last_major_derog` | `smallint` | 30 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `acc_now_delinq` | `credit_bureau_core` | `acc_now_delinq` | `smallint` | 0 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `chargeoff_within_12_mths` | `credit_bureau_core` | `chargeoff_within_12_mths` | `smallint` | 0 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `delinq_amnt` | `credit_bureau_core` | `delinq_amnt` | `numeric(12,2)` | 0.00 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `pub_rec_bankruptcies` | `credit_bureau_core` | `pub_rec_bankruptcies` | `smallint` | 0 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `tax_liens` | `credit_bureau_core` | `tax_liens` | `smallint` | 0 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `id` | `credit_bureau_ext` | `loan_id` (PK, FK → loan) | `bigint` | 68407277 | Да | Да | ПДн (косвенные) |
| dataset.csv · `tot_coll_amt` | `credit_bureau_ext` | `tot_coll_amt` | `integer` | 722 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `tot_cur_bal` | `credit_bureau_ext` | `tot_cur_bal` | `integer` | 144904 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `open_acc_6m` | `credit_bureau_ext` | `open_acc_6m` | `smallint` | 2 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `open_act_il` | `credit_bureau_ext` | `open_act_il` | `smallint` | 2 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `open_il_12m` | `credit_bureau_ext` | `open_il_12m` | `smallint` | 0 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `open_il_24m` | `credit_bureau_ext` | `open_il_24m` | `smallint` | 1 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `mths_since_rcnt_il` | `credit_bureau_ext` | `mths_since_rcnt_il` | `smallint` | 21 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `total_bal_il` | `credit_bureau_ext` | `total_bal_il` | `integer` | 4981 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `il_util` | `credit_bureau_ext` | `il_util` | `numeric(7,2)` | 36.00 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `open_rv_12m` | `credit_bureau_ext` | `open_rv_12m` | `smallint` | 3 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `open_rv_24m` | `credit_bureau_ext` | `open_rv_24m` | `smallint` | 3 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `max_bal_bc` | `credit_bureau_ext` | `max_bal_bc` | `integer` | 722 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `all_util` | `credit_bureau_ext` | `all_util` | `numeric(7,2)` | 34.00 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `total_rev_hi_lim` | `credit_bureau_ext` | `total_rev_hi_lim` | `integer` | 9300 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `inq_fi` | `credit_bureau_ext` | `inq_fi` | `smallint` | 3 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `total_cu_tl` | `credit_bureau_ext` | `total_cu_tl` | `smallint` | 1 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `inq_last_12m` | `credit_bureau_ext` | `inq_last_12m` | `smallint` | 4 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `acc_open_past_24mths` | `credit_bureau_ext` | `acc_open_past_24mths` | `smallint` | 4 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `avg_cur_bal` | `credit_bureau_ext` | `avg_cur_bal` | `integer` | 20701 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `bc_open_to_buy` | `credit_bureau_ext` | `bc_open_to_buy` | `integer` | 1506 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `bc_util` | `credit_bureau_ext` | `bc_util` | `numeric(7,2)` | 37.20 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `mo_sin_old_il_acct` | `credit_bureau_ext` | `mo_sin_old_il_acct` | `smallint` | 148 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `mo_sin_old_rev_tl_op` | `credit_bureau_ext` | `mo_sin_old_rev_tl_op` | `smallint` | 128 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `mo_sin_rcnt_rev_tl_op` | `credit_bureau_ext` | `mo_sin_rcnt_rev_tl_op` | `smallint` | 3 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `mo_sin_rcnt_tl` | `credit_bureau_ext` | `mo_sin_rcnt_tl` | `smallint` | 3 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `mort_acc` | `credit_bureau_ext` | `mort_acc` | `smallint` | 1 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `mths_since_recent_bc` | `credit_bureau_ext` | `mths_since_recent_bc` | `smallint` | 4 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `mths_since_recent_bc_dlq` | `credit_bureau_ext` | `mths_since_recent_bc_dlq` | `smallint` | 69 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `mths_since_recent_inq` | `credit_bureau_ext` | `mths_since_recent_inq` | `smallint` | 4 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `mths_since_recent_revol_delinq` | `credit_bureau_ext` | `mths_since_recent_revol_delinq` | `smallint` | 69 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `num_accts_ever_120_pd` | `credit_bureau_ext` | `num_accts_ever_120_pd` | `smallint` | 2 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `num_actv_bc_tl` | `credit_bureau_ext` | `num_actv_bc_tl` | `smallint` | 2 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `num_actv_rev_tl` | `credit_bureau_ext` | `num_actv_rev_tl` | `smallint` | 4 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `num_bc_sats` | `credit_bureau_ext` | `num_bc_sats` | `smallint` | 2 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `num_bc_tl` | `credit_bureau_ext` | `num_bc_tl` | `smallint` | 5 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `num_il_tl` | `credit_bureau_ext` | `num_il_tl` | `smallint` | 3 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `num_op_rev_tl` | `credit_bureau_ext` | `num_op_rev_tl` | `smallint` | 4 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `num_rev_accts` | `credit_bureau_ext` | `num_rev_accts` | `smallint` | 9 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `num_rev_tl_bal_gt_0` | `credit_bureau_ext` | `num_rev_tl_bal_gt_0` | `smallint` | 4 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `num_sats` | `credit_bureau_ext` | `num_sats` | `smallint` | 7 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `num_tl_120dpd_2m` | `credit_bureau_ext` | `num_tl_120dpd_2m` | `smallint` | 0 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `num_tl_30dpd` | `credit_bureau_ext` | `num_tl_30dpd` | `smallint` | 0 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `num_tl_90g_dpd_24m` | `credit_bureau_ext` | `num_tl_90g_dpd_24m` | `smallint` | 0 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `num_tl_op_past_12m` | `credit_bureau_ext` | `num_tl_op_past_12m` | `smallint` | 3 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `pct_tl_nvr_dlq` | `credit_bureau_ext` | `pct_tl_nvr_dlq` | `numeric(5,2)` | 76.90 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `percent_bc_gt_75` | `credit_bureau_ext` | `percent_bc_gt_75` | `numeric(5,2)` | 0.00 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `tot_hi_cred_lim` | `credit_bureau_ext` | `tot_hi_cred_lim` | `integer` | 178050 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `total_bal_ex_mort` | `credit_bureau_ext` | `total_bal_ex_mort` | `integer` | 7746 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `total_bc_limit` | `credit_bureau_ext` | `total_bc_limit` | `integer` | 2400 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `total_il_high_credit_limit` | `credit_bureau_ext` | `total_il_high_credit_limit` | `integer` | 13734 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `id` | `joint_application` | `loan_id` (PK, FK → loan) | `bigint` | 68341763 | Да | Да | ПДн (косвенные) |
| dataset.csv · `annual_inc_joint` | `joint_application` | `annual_inc_joint` | `numeric(14,2)` | 71000.00 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `dti_joint` | `joint_application` | `dti_joint` | `numeric(7,2)` | 13.85 | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `verification_status_joint` | `joint_application` | `verification_status_joint_id` (FK → dict_verification_status) | `smallint` | 3 (Not Verified) | Нет | Нет | Коммерческая тайна |
| dataset.csv · `revol_bal_joint` | `joint_application` | `revol_bal_joint` | `integer` | 5000* | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `sec_app_fico_range_low` | `joint_application` | `sec_app_fico_range_low` | `smallint` | 700* | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `sec_app_fico_range_high` | `joint_application` | `sec_app_fico_range_high` | `smallint` | 704* | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `sec_app_earliest_cr_line` | `joint_application` | `sec_app_earliest_cr_line` | `date` | 2001-05-01* | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `sec_app_inq_last_6mths` | `joint_application` | `sec_app_inq_last_6mths` | `smallint` | 0* | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `sec_app_mort_acc` | `joint_application` | `sec_app_mort_acc` | `smallint` | 1* | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `sec_app_open_acc` | `joint_application` | `sec_app_open_acc` | `smallint` | 8* | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `sec_app_revol_util` | `joint_application` | `sec_app_revol_util` | `numeric(7,2)` | 40.50* | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `sec_app_open_act_il` | `joint_application` | `sec_app_open_act_il` | `smallint` | 1* | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `sec_app_num_rev_accts` | `joint_application` | `sec_app_num_rev_accts` | `smallint` | 9* | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `sec_app_chargeoff_within_12_mths` | `joint_application` | `sec_app_chargeoff_within_12_mths` | `smallint` | 0* | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `sec_app_collections_12_mths_ex_med` | `joint_application` | `sec_app_collections_12_mths_ex_med` | `smallint` | 0* | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `sec_app_mths_since_last_major_derog` | `joint_application` | `sec_app_mths_since_last_major_derog` | `smallint` | 12* | Нет | Нет | ПДн (косвенные) |
| dataset.csv · `id` | `hardship_plan` | `loan_id` (PK, FK → loan) | `bigint` | — | Да | Да | ПДн (косвенные) |
| dataset.csv · `hardship_type` | `hardship_plan` | `hardship_type` | `varchar(40)` | INTEREST ONLY-3 MONTHS DEFERRAL* | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `hardship_reason` | `hardship_plan` | `hardship_reason` | `varchar(40)` | MEDICAL* | Да | Нет | ПДн (специальная категория, ст. 10) |
| dataset.csv · `hardship_status` | `hardship_plan` | `hardship_status` | `varchar(20)` | ACTIVE* | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `deferral_term` | `hardship_plan` | `deferral_term` | `smallint` | 3* | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `hardship_amount` | `hardship_plan` | `hardship_amount` | `numeric(12,2)` | 150.00* | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `hardship_start_date` | `hardship_plan` | `hardship_start_date` | `date` | 2017-03-01* | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `hardship_end_date` | `hardship_plan` | `hardship_end_date` | `date` | 2017-06-01* | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `payment_plan_start_date` | `hardship_plan` | `payment_plan_start_date` | `date` | 2017-03-01* | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `hardship_length` | `hardship_plan` | `hardship_length` | `smallint` | 3* | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `hardship_dpd` | `hardship_plan` | `hardship_dpd` | `smallint` | 12* | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `hardship_loan_status` | `hardship_plan` | `hardship_loan_status` | `varchar(30)` | Late (16-30 days)* | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `orig_projected_additional_accrued_interest` | `hardship_plan` | `orig_projected_additional_accrued_interest` | `numeric(12,2)` | 400.00* | Нет | Нет | ПДн + коммерческая тайна |
| dataset.csv · `hardship_payoff_balance_amount` | `hardship_plan` | `hardship_payoff_balance_amount` | `numeric(12,2)` | 8000.00* | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `hardship_last_payment_amount` | `hardship_plan` | `hardship_last_payment_amount` | `numeric(12,2)` | 200.00* | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `id` | `debt_settlement` | `loan_id` (PK, FK → loan) | `bigint` | — | Да | Да | ПДн (косвенные) |
| dataset.csv · `debt_settlement_flag_date` | `debt_settlement` | `debt_settlement_flag_date` | `date` | 2018-06-01* | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `settlement_status` | `debt_settlement` | `settlement_status` | `varchar(20)` | COMPLETE* | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `settlement_date` | `debt_settlement` | `settlement_date` | `date` | 2018-07-01* | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `settlement_amount` | `debt_settlement` | `settlement_amount` | `numeric(12,2)` | 5200.00* | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `settlement_percentage` | `debt_settlement` | `settlement_percentage` | `numeric(7,2)` | 55.00* | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `settlement_term` | `debt_settlement` | `settlement_term` | `smallint` | 4* | Да | Нет | ПДн + коммерческая тайна |
| dataset.csv · `addr_state` | `dict_state` | `state_code` (PK) | `char(2)` | PA | Да | Да | Открытые |
| —(справочник) | `dict_state` | `state_name` | `varchar(40)` | Pennsylvania | Да | Да | Открытые |
| —(генерируется) | `dict_home_ownership` | `home_ownership_id` (PK) | `smallint (identity)` | 1 | Да | Да | Открытые |
| dataset.csv · `home_ownership` | `dict_home_ownership` | `home_ownership` | `varchar(10)` | MORTGAGE | Да | Да | Открытые |
| —(генерируется) | `dict_verification_status` | `verification_status_id` (PK) | `smallint (identity)` | 1 | Да | Да | Открытые |
| dataset.csv · `verification_status` | `dict_verification_status` | `verification_status` | `varchar(20)` | Not Verified | Да | Да | Открытые |
| —(генерируется) | `dict_application_type` | `application_type_id` (PK) | `smallint (identity)` | 1 | Да | Да | Открытые |
| dataset.csv · `application_type` | `dict_application_type` | `application_type` | `varchar(12)` | Individual | Да | Да | Открытые |
| —(генерируется) | `dict_purpose` | `purpose_id` (PK) | `smallint (identity)` | 1 | Да | Да | Открытые |
| dataset.csv · `purpose` | `dict_purpose` | `purpose` | `varchar(30)` | debt_consolidation | Да | Да | Открытые |
| —(генерируется) | `dict_loan_status` | `loan_status_id` (PK) | `smallint (identity)` | 1 | Да | Да | Открытые |
| dataset.csv · `loan_status` | `dict_loan_status` | `loan_status` | `varchar(60)` | Fully Paid | Да | Да | Открытые |
| —(производный) | `dict_loan_status` | `is_bad_outcome` | `boolean` | false | Да | Нет | Открытые |
| dataset.csv · `grade` | `dict_grade` | `grade` (PK) | `char(1)` | C | Да | Да | Открытые |
| dataset.csv · `sub_grade` | `dict_sub_grade` | `sub_grade` (PK) | `char(2)` | C4 | Да | Да | Открытые |
| dataset.csv · `grade` | `dict_sub_grade` | `grade` (FK → dict_grade) | `char(1)` | C | Да | Нет | Открытые |
| —(генерируется) | `audit_log` | `audit_id` (PK) | `bigint (identity)` | 1 | Да | Да | Коммерческая тайна |
| —(системное) | `audit_log` | `event_time` | `timestamptz` | 2026-12-05 10:15:00+01 | Да | Нет | Коммерческая тайна |
| —(системное) | `audit_log` | `db_user` | `text` | credit_operator | Да | Нет | Коммерческая тайна |
| —(системное) | `audit_log` | `table_name` | `text` | loan | Да | Нет | Коммерческая тайна |
| —(системное) | `audit_log` | `operation` | `char(1)` | U | Да | Нет | Коммерческая тайна |
| —(системное) | `audit_log` | `row_pk` | `text` | 68407277 | Нет | Нет | ПДн (косвенные) |
| —(системное) | `audit_log` | `old_data` | `jsonb` | {"loan_status_id": 3} | Нет | Нет | ПДн + коммерческая тайна |
| —(системное) | `audit_log` | `new_data` | `jsonb` | {"loan_status_id": 5} | Нет | Нет | ПДн + коммерческая тайна |

### Столбцы источника, не вошедшие в схему

| Источник данных | Пример значения | Причина |
|---|---|---|
| dataset.csv · `member_id` | — | Не хранится: 100 % пропусков (идентификатор участника в открытой версии удалён). |
| dataset.csv · `policy_code` | 1.0 | Не хранится: константа (1 уникальное значение) — не несёт информации. |
| dataset.csv · `url` | https://lendingclub.com/browse/loanDetail.action?loan_id=68407277 | Не хранится: производное от id (https://lendingclub.com/browse/loanDetail.action?loan_id=<id>), 2 260 668 уникальных = число валидных id. |
| dataset.csv · `grade` | C | Не хранится: функционально зависит от sub_grade (3НФ), хранится в dict_sub_grade.grade. |
| dataset.csv · `hardship_flag` | N | Не хранится: выводится из наличия строки в hardship_plan (Y ⇔ строка есть). |
| dataset.csv · `debt_settlement_flag` | N | Не хранится: выводится из наличия строки в debt_settlement. |

---

## 4. Классификация данных

Как мы классифицируем. В источнике нет ФИО, паспорта, телефона и адреса, `member_id` пуст, индекс усечён до трёх цифр: формально данные обезличены. Но мы проектируем внутреннюю систему кредитора, где запись привязана к клиенту. Сочетание «должность, штат, 3 цифры индекса, доход, дата первой кредитной линии, сумма и месяц займа» позволяет найти конкретного человека. Поэтому всё, что описывает заёмщика или его заём, мы считаем ПДн (рабочее допущение; ст. 3 152-ФЗ: информация, относящаяся к прямо или косвенно определяемому физлицу). Кредитную историю дополнительно регулирует 218-ФЗ, банковские операции — банковская тайна (ст. 26 395-1).

Режимы пересекаются: условия займа конкретного человека одновременно и ПДн, и сведения кредитора. Чтобы не терять это, в карте данных пять меток:

| Метка в колонке «Примечание» | Что в ней | Атрибутов |
|---|---|---|
| ПДн (косвенные) | профиль заёмщика, кредитная история, идентификаторы `loan_id` и `borrower_id` | 106 |
| ПДн (свободный текст) | текст, который заёмщик вписал сам | 2 |
| ПДн (специальная категория, ст. 10) | возможные сведения о здоровье | 1 |
| ПДн + коммерческая тайна | условия и результаты займа конкретного человека | 37 |
| Коммерческая тайна | данные кредитора и инвесторов, которые человека не описывают | 16 |
| Открытые | справочники | 16 |

Итого по 178 атрибутам схемы: ПДн в любом виде — 146, из них с режимом коммерческой тайны одновременно — 37; только коммерческая тайна — 16; открытые — 16.

### 4.1. Персональные данные (152-ФЗ)

- Косвенные (106). Идентификаторы `loan_id` (во всех таблицах) и `borrower_id`: по ним внутри системы находят клиента. Профиль заёмщика и его кредитная история:
  - `borrower`: `borrower_id`, `emp_title`, `emp_length`, `home_ownership_id`, `annual_inc`, `zip3`, `state_code`
  - `loan`: `loan_id`, `borrower_id`, `purpose_id`
  - `loan_text`: `loan_id`
  - `loan_repayment`: `loan_id`, `last_credit_pull_d`, `last_fico_range_low`, `last_fico_range_high`
  - `credit_bureau_core`: все 21 атрибут
  - `credit_bureau_ext`: все 51 атрибут
  - `joint_application`: `loan_id`, `annual_inc_joint`, `dti_joint`, `revol_bal_joint`, `sec_app_fico_range_low`, `sec_app_fico_range_high`, `sec_app_earliest_cr_line`, `sec_app_inq_last_6mths`, `sec_app_mort_acc`, `sec_app_open_acc`, `sec_app_revol_util`, `sec_app_open_act_il`, `sec_app_num_rev_accts`, `sec_app_chargeoff_within_12_mths`, `sec_app_collections_12_mths_ex_med`, `sec_app_mths_since_last_major_derog`
  - `hardship_plan`: `loan_id`
  - `debt_settlement`: `loan_id`
  - `audit_log`: `row_pk`
- Свободный текст (2): заёмщик может вписать имя, телефон, место работы, подробности жизненной ситуации.
  - `loan_text`: `title`, `description`
- Возможная специальная категория, ст. 10 (1): `hardship_plan.hardship_reason`. Часть значений (медицинские причины, инвалидность) раскрывает состояние здоровья, остальные (безработица, развод) — обычные ПДн. Список значений сверить по `SELECT DISTINCT`. Похожий случай: `loan.purpose_id` со значением `medical` косвенно говорит о здоровье, поэтому в выгрузках такие строки обрабатываем как специальную категорию.
- ПДн с режимом коммерческой тайны (37): условия и ход конкретного займа.
  - `loan`: `loan_amnt`, `funded_amnt`, `term_months`, `int_rate`, `installment`, `sub_grade`, `issue_d`, `loan_status_id`
  - `loan_repayment`: `out_prncp`, `total_pymnt`, `total_rec_prncp`, `total_rec_int`, `total_rec_late_fee`, `last_pymnt_d`, `last_pymnt_amnt`, `next_pymnt_d`
  - `hardship_plan`: `hardship_type`, `hardship_status`, `deferral_term`, `hardship_amount`, `hardship_start_date`, `hardship_end_date`, `payment_plan_start_date`, `hardship_length`, `hardship_dpd`, `hardship_loan_status`, `orig_projected_additional_accrued_interest`, `hardship_payoff_balance_amount`, `hardship_last_payment_amount`
  - `debt_settlement`: `debt_settlement_flag_date`, `settlement_status`, `settlement_date`, `settlement_amount`, `settlement_percentage`, `settlement_term`
  - `audit_log`: `old_data`, `new_data`

### 4.2. Коммерческая тайна

Только коммерческая тайна (16): данные о процессах кредитора и инвесторах, человека они не описывают.

- `borrower`: `verification_status_id`
- `loan`: `funded_amnt_inv`, `application_type_id`, `initial_list_status`, `pymnt_plan`, `disbursement_method`
- `loan_repayment`: `out_prncp_inv`, `total_pymnt_inv`, `recoveries`, `collection_recovery_fee`
- `joint_application`: `verification_status_joint_id`
- `audit_log`: `audit_id`, `event_time`, `db_user`, `table_name`, `operation`

Это доли инвесторов (`funded_amnt_inv`, `out_prncp_inv`, `total_pymnt_inv`), результаты взыскания (`recoveries`, `collection_recovery_fee`), способ выдачи и тип размещения, статус верификации дохода. Ещё 37 атрибутов — внутренний рейтинг (`sub_grade`), ставка, платежи, условия реструктуризации и урегулирования — одновременно ПДн, список в 4.1. В `audit_log` лежат JSONB-копии строк с ПДн и КТ, поэтому журнал защищаем по самой строгой категории из тех, что в нём хранятся.

Оговорка по закону. Режим коммерческой тайны вводит сам обладатель информации (ст. 10 98-ФЗ: перечень, порядок доступа, учёт лиц, грифы). Пока кредитор этого не сделал, формально информация КТ не считается. В проекте мы считаем, что режим введён, и эту часть берёт этап 2 (матрица доступа).

### 4.3. Открытые данные

Справочники, не связанные с конкретным человеком или сделкой (16 атрибутов):

- `dict_state`: `state_code`, `state_name`
- `dict_home_ownership`: `home_ownership_id`, `home_ownership`
- `dict_verification_status`: `verification_status_id`, `verification_status`
- `dict_application_type`: `application_type_id`, `application_type`
- `dict_purpose`: `purpose_id`, `purpose`
- `dict_loan_status`: `loan_status_id`, `loan_status`, `is_bad_outcome`
- `dict_grade`: `grade`
- `dict_sub_grade`: `sub_grade`, `grade`

Открытыми становятся и агрегаты без единичных записей: средняя ставка по грейду, доля дефолтов по штату и году выдачи (при достаточном размере групп; порог группы задаём в этапе 2). Сам датасет LendingClub опубликовал открыто, а классификация выше написана для сценария внутренней системы кредитора.

### 4.4. Следствия для матрицы доступа (этап 2)

Для роли «аналитик» при выгрузке:

- исключить `emp_title`, `loan_text`, `joint_application`, `hardship_reason`;
- убрать `zip3`, оставить `state_code`;
- заменить `annual_inc` диапазоном, `earliest_cr_line` годом, `borrower_id` и `loan_id` хэшем (методы обезличивания — Приказ Роскомнадзора № 996);
- строки с `purpose = 'medical'` отдавать только в агрегатах;
- коммерческую тайну отдавать только ролям, которым она нужна по работе (кредитный комитет, риск, администратор), `audit_log` — только ИБ и DBA.



---

## 5. Размеры и разреженность (по `dataset_summary`)

| Блок | Строк в таблице | Доля от 2 260 668 |
|---|---|---|
| `borrower`, `loan`, `loan_repayment`, `credit_bureau_core` | ≈ 2 260 668 | 100 % |
| `credit_bureau_ext` | ≈ 2 190 000 | ≈ 97 % (отсутствует у части ранних займов) |
| `joint_application` | ≈ 120 700 | ≈ 5,3 % |
| `loan_text` | ≈ 2 237 000 (title), ≈ 126 000 (description) | 99 % и 5,6 % |
| `debt_settlement` | ≈ 34 200 | ≈ 1,5 % |
| `hardship_plan` | ≈ 10 900 | ≈ 0,5 % |

## 6. Замечания по качеству данных и загрузке

1. 33 служебные строки (`loan_amnt`, `term`, `grade` и другие поля NaN, `id` нечисловой; похоже на итоговые строки файла LendingClub — гипотеза, проверить по `df[df['loan_amnt'].isna()]['id']`): отбросить фильтром `pd.to_numeric(df['id'], errors='coerce').notna()`.
2. Смешанные типы в 15 столбцах (`DtypeWarning`, в т.ч. `id`): читать с `dtype=str` или `low_memory=False`, затем приводить типы.
3. Объём в памяти ≈ 6 ГБ: грузить чанками (`chunksize=200_000`) и `COPY` в таблицы, а не целиком.
4. Преобразования при загрузке: `term` → 36/60, `emp_length` → 0–10, даты `Mon-YYYY` → `date` (1-е число), `y/n` → boolean, значения справочников — по названию; суммы бюро — в целые доллары; `total_pymnt*` — округление до копеек.
5. Проверить до загрузки (если CHECK/FK не пройдут — скорректировать): `funded_amnt <= loan_amnt`, `funded_amnt_inv <= funded_amnt`, отсутствие значений вне справочников (`SELECT DISTINCT ...`), `dti` на отрицательные значения.
6. После загрузки выполнить `setval` для `borrower_id` (ключ задаётся явно, счётчик остаётся на 1) и `ANALYZE`; команды лежат в конце `schema.sql`.
7. Строки в `credit_bureau_ext`, `joint_application`, `hardship_plan`, `debt_settlement` создаются только если непусто хотя бы одно из полей блока (для hardship и settlement — по `hardship_type` / `settlement_status`).

