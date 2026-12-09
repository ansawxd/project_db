"""Сверяет матрицу доступа с таблицами и ограничениями проекта."""

import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
MATRIX = (ROOT / "docs/analysis/access_matrix.md").read_text(encoding="utf-8-sig")
SCHEMA = (ROOT / "sql/schema.sql").read_text(encoding="utf-8-sig")


def matrix_rows():
    """Возвращает строки таблицы прав из аналитической записки."""
    section = MATRIX.split("## Матрица по таблицам", 1)[1].split("## Ограничения", 1)[0]
    return [line for line in section.splitlines() if line.startswith("|") and "`" in line]


class AccessMatrixTests(unittest.TestCase):
    def test_every_schema_table_is_covered(self):
        """Каждая таблица схемы должна попасть в матрицу."""
        tables = set(re.findall(r"^CREATE TABLE (\w+) \(", SCHEMA, re.MULTILINE))
        rows = matrix_rows()
        for table in tables:
            with self.subTest(table=table):
                self.assertTrue(any(
                    f"`{table}`" in row or
                    (table.startswith("dict_") and "`dict_*`" in row)
                    for row in rows
                ), f"Таблица {table} отсутствует в матрице доступа")

    def test_sensitive_tables_have_no_analyst_direct_access(self):
        """Аналитики не должны читать текст заявок и журнал напрямую."""
        for table in ("loan_text", "joint_application", "audit_log"):
            row = next(row for row in matrix_rows() if f"`{table}`" in row)
            cells = [cell.strip() for cell in row.strip("|").split("|")]
            with self.subTest(table=table):
                self.assertEqual(cells[3], "—", f"Риск-аналитику открыт доступ к {table}")
                self.assertEqual(cells[5], "—", f"Аналитику отчётности открыт доступ к {table}")

    def test_required_controls_are_documented(self):
        """В матрице должны быть правила для чувствительных данных."""
        for phrase in ("RLS", "PUBLIC", "20 займов", "hardship_reason", "loan_text", "audit_log"):
            with self.subTest(control=phrase):
                self.assertIn(phrase, MATRIX, f"В матрице нет правила для {phrase}")


if __name__ == "__main__":
    unittest.main()
