-- =====================================================================
-- Административная статистика PostgreSQL для LendingClub.
-- Один раз DBA/суперпользователь: CREATE EXTENSION pg_stat_statements;
-- shared_preload_libraries='pg_stat_statements' задаётся в postgresql.conf,
-- после чего требуется перезапуск сервера.
-- =====================================================================

CREATE EXTENSION IF NOT EXISTS pg_stat_statements;

-- 1. Самые часто выполняемые запросы.
SELECT queryid, calls, ROUND(total_exec_time::numeric, 2) AS total_ms,
       ROUND(mean_exec_time::numeric, 2) AS mean_ms, rows, LEFT(query, 300) AS query
FROM pg_stat_statements
ORDER BY calls DESC
LIMIT 20;

-- 2. Самые дорогие запросы по суммарному времени выполнения.
SELECT queryid, calls, ROUND(total_exec_time::numeric, 2) AS total_ms,
       ROUND(mean_exec_time::numeric, 2) AS mean_ms,
       ROUND((100 * total_exec_time / NULLIF(SUM(total_exec_time) OVER (), 0))::numeric, 2) AS workload_pct,
       LEFT(query, 500) AS query
FROM pg_stat_statements
ORDER BY total_exec_time DESC
LIMIT 20;

-- 3. Запросы с наибольшим средним временем.
SELECT queryid, calls, ROUND(mean_exec_time::numeric, 2) AS mean_ms,
       ROUND(max_exec_time::numeric, 2) AS max_ms, LEFT(query, 400) AS query
FROM pg_stat_statements
WHERE calls >= 5
ORDER BY mean_exec_time DESC
LIMIT 20;

-- 4. Использование индексов и доля чтения через последовательное сканирование.
SELECT schemaname, relname AS table_name, seq_scan, seq_tup_read,
       idx_scan, idx_tup_fetch,
       ROUND(100.0 * idx_scan / NULLIF(seq_scan + idx_scan, 0), 2) AS index_scan_pct
FROM pg_stat_user_tables
WHERE schemaname = 'lending'
ORDER BY seq_tup_read DESC;

-- 5. Индексы, которые не использовались с момента сброса статистики.
SELECT s.schemaname, s.relname AS table_name, s.indexrelname AS index_name,
       s.idx_scan, pg_size_pretty(pg_relation_size(s.indexrelid)) AS index_size
FROM pg_stat_user_indexes AS s
WHERE s.schemaname = 'lending' AND s.idx_scan = 0
ORDER BY pg_relation_size(s.indexrelid) DESC;

-- 6. Размер таблиц, индексов и общий размер.
SELECT c.relname AS table_name,
       pg_size_pretty(pg_relation_size(c.oid)) AS table_size,
       pg_size_pretty(pg_indexes_size(c.oid)) AS indexes_size,
       pg_size_pretty(pg_total_relation_size(c.oid)) AS total_size
FROM pg_class AS c
JOIN pg_namespace AS n ON n.oid = c.relnamespace
WHERE n.nspname = 'lending' AND c.relkind IN ('r', 'm')
ORDER BY pg_total_relation_size(c.oid) DESC;

-- 7. Сводный размер всей схемы.
SELECT pg_size_pretty(SUM(pg_total_relation_size(c.oid))) AS lending_schema_total
FROM pg_class AS c
JOIN pg_namespace AS n ON n.oid = c.relnamespace
WHERE n.nspname = 'lending' AND c.relkind IN ('r', 'm');

-- 8. Состояние таблиц и актуальность статистики ANALYZE.
SELECT relname, n_live_tup, n_dead_tup, last_analyze, last_autoanalyze,
       vacuum_count, autovacuum_count
FROM pg_stat_user_tables
WHERE schemaname = 'lending'
ORDER BY n_dead_tup DESC;

-- 9. Обновить статистику после массовой загрузки.
-- ANALYZE lending.borrower;
-- ANALYZE lending.loan;
-- ANALYZE lending.loan_repayment;
