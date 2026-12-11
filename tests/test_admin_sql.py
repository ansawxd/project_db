"""Статические проверки наличия административной реализации (без PostgreSQL)."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TRIGGERS = (ROOT / "sql/triggers_functions.sql").read_text(encoding="utf-8")
ROLES = (ROOT / "sql/roles.sql").read_text(encoding="utf-8")
STATS = (ROOT / "sql/admin_stats.sql").read_text(encoding="utf-8")
GUIDE = (ROOT / "docs/administration/admin_guide.md").read_text(encoding="utf-8")


class AdminSqlTests(unittest.TestCase):
    def test_risk_function_and_thresholds_exist(self):
        self.assertIn("calculate_borrower_risk", TRIGGERS)
        for level in ("'HIGH'", "'MEDIUM'", "'LOW'"):
            self.assertIn(level, TRIGGERS)
        self.assertIn("v_ratio > 0.50", TRIGGERS)
        self.assertIn("v_ratio > 0.30", TRIGGERS)

    def test_credit_limit_trigger_is_before_insert_or_update(self):
        self.assertRegex(TRIGGERS, r"BEFORE INSERT OR UPDATE OF borrower_id, loan_amnt ON lending\.loan")
        self.assertIn("NEW.loan_amnt > v_income * 0.50", TRIGGERS)
        self.assertIn("RAISE EXCEPTION", TRIGGERS)

    def test_audit_covers_sensitive_tables(self):
        for table in (
            "borrower", "loan", "loan_text", "loan_repayment",
            "credit_bureau_core", "credit_bureau_ext", "joint_application",
            "hardship_plan", "debt_settlement",
        ):
            with self.subTest(table=table):
                self.assertIn(f"'{table}'", TRIGGERS)
        for field in ("session_user", "old_data", "new_data", "event_time", "table_name"):
            self.assertIn(field, TRIGGERS)

    def test_roles_and_anon_view(self):
        for role in (
            "lending_dba", "lending_operator", "lending_support",
            "lending_risk_analyst", "lending_committee",
            "lending_reporting_analyst", "lending_security", "lending_loader",
        ):
            self.assertIn(role, ROLES)
        self.assertIn("v_borrower_portfolio_anon", ROLES)
        self.assertRegex(ROLES, r"HAVING COUNT\(\*\) >= 20")
        self.assertIn("REVOKE ALL ON ALL TABLES IN SCHEMA lending FROM PUBLIC", ROLES)
        self.assertNotIn("TO lending_risk_analyst, lending_dba", ROLES)
        self.assertIn("TO lending_dba;", ROLES)

    def test_statistics_and_operator_guide(self):
        self.assertIn("pg_stat_statements", STATS)
        for token in ("pg_stat_user_tables", "pg_stat_user_indexes", "pg_total_relation_size"):
            self.assertIn(token, STATS)
        self.assertIn("Демонстрация функции и триггеров", GUIDE)
        self.assertIn("Проверка разграничения прав", GUIDE)


if __name__ == "__main__":
    unittest.main()
