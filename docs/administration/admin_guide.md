# Администрирование PostgreSQL: инструкция и демонстрация

## 1. Что реализовано

| Объект | Реализация | Назначение |
|---|---|---|
| `lending.calculate_borrower_risk(bigint)` | `sql/triggers_functions.sql` | Оценивает совокупный остаток основного долга относительно годового дохода: `LOW` до 30%, `MEDIUM` свыше 30% до 50%, `HIGH` свыше 50%. |
| `trg_loan_income_limit` | `sql/triggers_functions.sql` | До вставки/изменения договора запрещает сумму займа выше 50% годового дохода. |
| `trg_audit_*` | `sql/triggers_functions.sql` | После INSERT/UPDATE/DELETE записывает пользователя, время, таблицу, операцию, ключ строки и OLD/NEW в JSONB. |
| `lending.v_borrower_portfolio_anon` | `sql/roles.sql` | Агрегированная витрина без идентификаторов и свободного текста; группы меньше 20 строк исключаются. |
| Групповые роли | `sql/roles.sql` | Разделяют DBA, оператора, сопровождение, риск-аналитику, комитет, отчётность, ИБ и загрузку. |
| Статистика | `sql/admin_stats.sql` | Частота/время запросов, сканирование таблиц и индексов, размер объектов, состояние статистики. |

## 2. Важное допущение по данным

В LendingClub нет выручки организации. В `README.md` уже принято учебное соответствие: `borrower.annual_inc` используется как прокси годового дохода заёмщика. Поэтому функция и триггер работают с `annual_inc`, а не с отсутствующим полем выручки. Если преподаватель требует именно корпоративную выручку, модель данных нужно расширить отдельным источником дохода.

Пороговые значения `30%` и `50%` для классификации риска не заданы исходным планом; это явное проектное допущение для демонстрации. Правило триггера `50%` непосредственно следует плану.

## 3. Порядок установки

Запускать из корня репозитория. `schema.sql` и `triggers_functions.sql` выполняйте от владельца объектов; `roles.sql` — от суперпользователя либо пользователя с `CREATEROLE` и полномочиями владельца объектов. Сначала загрузить схему и данные, затем включать триггеры, чтобы импорт исторических строк не блокировался учебным правилом лимита.

```bash
createdb lending
psql -d lending -v ON_ERROR_STOP=1 -f sql/schema.sql
# Загрузить dataset.csv по инструкции README / выполнить seed.sql.
psql -d lending -v ON_ERROR_STOP=1 -f sql/triggers_functions.sql
psql -d lending -v ON_ERROR_STOP=1 -f sql/roles.sql
```

Для статистики `pg_stat_statements`:

1. В `postgresql.conf` добавить `pg_stat_statements` в `shared_preload_libraries` (если там уже есть значения — дописать через запятую).
2. Перезапустить PostgreSQL.
3. Выполнить `psql -d lending -v ON_ERROR_STOP=1 -f sql/admin_stats.sql` от пользователя с правом `CREATE` для расширения.

Проверка параметра после перезапуска:

```sql
SHOW shared_preload_libraries;
SELECT extname FROM pg_extension WHERE extname = 'pg_stat_statements';
```

## 4. Демонстрация функции и триггеров

Запрос функции риска выполняется под DBA: персональным аналитикам эта функция не выдана, чтобы нельзя было получать оценку отдельного клиента по перебираемому `borrower_id`.

```sql
-- Под DBA найти заёмщика с доходом и посмотреть риск (функция не выдана аналитикам):
SELECT borrower_id, annual_inc,
       lending.calculate_borrower_risk(borrower_id) AS risk_level
FROM lending.borrower
WHERE annual_inc > 0
ORDER BY borrower_id
LIMIT 10;

-- Посмотреть, что аудит фиксирует изменения:
BEGIN;
UPDATE lending.borrower
   SET annual_inc = annual_inc
 WHERE borrower_id = (
     SELECT borrower_id FROM lending.borrower
     WHERE annual_inc IS NOT NULL
     ORDER BY borrower_id LIMIT 1
 );
SELECT event_time, db_user, table_name, operation, row_pk, old_data, new_data
FROM lending.audit_log
WHERE table_name = 'lending.borrower'
ORDER BY audit_id DESC LIMIT 5;
ROLLBACK; -- демонстрационное изменение и его запись откатываются вместе

-- Проверка запрета лимита: выбрать договор с доходом и поднять loan_amnt
-- выше половины annual_inc. Команда должна завершиться SQLSTATE 23514.
SELECT l.loan_id, l.loan_amnt, b.annual_inc, b.annual_inc * 0.5 AS allowed_amount
FROM lending.loan l JOIN lending.borrower b USING (borrower_id)
WHERE b.annual_inc > 0 AND l.loan_amnt <= b.annual_inc * 0.5
LIMIT 1;
-- Для найденной строки:
-- UPDATE lending.loan SET loan_amnt = <annual_inc * 0.5 + 1> WHERE loan_id = <loan_id>;
```

В последнем примере намеренно показан шаблон: подставьте значения из результата SELECT. Триггер выдаст понятное сообщение с максимально допустимой суммой. Если SELECT не вернул строк, используйте тестовую запись после загрузки подходящего заёмщика.

Автоматическая проверка функции, триггера лимита и аудита (все тестовые изменения откатываются):

```bash
psql -d lending -v ON_ERROR_STOP=1 -f sql/admin_smoke_test.sql
```

## 5. Проверка разграничения прав

Роли в `roles.sql` — групповые `NOLOGIN`. Создайте отдельные персональные `LOGIN`-роли и назначьте им группы; пароли передавайте безопасно, не помещайте в Git:

```sql
CREATE ROLE test_risk LOGIN;
GRANT lending_risk_analyst TO test_risk;
CREATE ROLE test_security LOGIN;
GRANT lending_security TO test_security;
```

Проверить под соответствующими учётными записями:

```sql
-- Войти как test_risk:
SELECT * FROM lending.v_borrower_portfolio_anon LIMIT 10; -- разрешено
SELECT * FROM lending.borrower LIMIT 1;                  -- должно быть запрещено
SELECT * FROM lending.audit_log LIMIT 1;                 -- должно быть запрещено

-- Войти как test_security:
SELECT event_time, db_user, table_name, operation, row_pk
FROM lending.audit_log ORDER BY audit_id DESC LIMIT 10;  -- разрешено
SELECT * FROM lending.borrower LIMIT 1;                  -- должно быть запрещено
```

Оператор, сопровождение и кредитный комитет намеренно не получают прямой доступ к клиентским таблицам: текущая модель не содержит таблицы назначения заявок сотрудникам и не реализует RLS для «своих» клиентов. Это безопасное поведение по умолчанию, прямо оговорённое в `docs/analysis/access_matrix.md`. До внедрения механизма назначений выдавать этим группам прямые `SELECT`/`UPDATE` нельзя.

Проверить фактические права:

```sql
SELECT grantee, table_schema, table_name, privilege_type
FROM information_schema.role_table_grants
WHERE table_schema = 'lending'
ORDER BY grantee, table_name, privilege_type;
```

## 6. Статистика и эксплуатация

Выполнить запросы из `sql/admin_stats.sql` после нагрузки (например, после аналитических запросов из `sql/queries.sql`). Для сравнения снимков статистики можно использовать `pg_stat_statements_reset()` (требует соответствующих прав), выполнить нагрузку и повторить отчёт.

`idx_scan = 0` не означает автоматически, что индекс нужно удалить: статистика относится к периоду после последнего сброса/старта, а индекс может быть полезен для редкого запроса или ограничения целостности. Перед удалением проверяйте `EXPLAIN (ANALYZE, BUFFERS)` и ограничения PK/UNIQUE/FK.

## 7. Ограничения и безопасность

- Аудит транзакционный: при `ROLLBACK` запись аудита также откатывается. Для неоткатываемого security-аудита нужен внешний журнал/сборщик.
- `old_data`/`new_data` содержат копии защищённых строк и сами являются чувствительными данными. Доступ к `audit_log` выдан только ИБ и DBA; резервные копии журнала необходимо защищать как исходные данные.
- Триггер аудита пишет `session_user`, чтобы при `SET ROLE` сохранялась исходная учётная запись подключения.
- `SECURITY DEFINER` функции должны принадлежать доверенному владельцу схемы; не выдавайте прикладным ролям `CREATE` в `lending`.
- Роли — шаблоны групповых полномочий, а не готовые персональные логины. Создание персональных учётных записей и выдача секретов остаются задачей владельца инфраструктуры.
