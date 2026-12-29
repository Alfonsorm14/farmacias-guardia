"""Auditorías intencionadamente reales: verifican lo que se procesa antes de exportar."""
import unittest
from pathlib import Path

from ingesta.parsers.navarra import parse_dir


class ProductionAuditTests(unittest.TestCase):
    def test_datos_reales(self):
        result = parse_dir(Path(__file__).resolve().parents[1] / "data/raw/navarra")
        self.assertGreater(len(result.pharmacies), 80)
        self.assertEqual(result.warnings, [])
        for shift in result.shifts:
            self.assertGreater(shift.end, shift.start)
            self.assertTrue(shift.pharmacy_id.startswith("NA:F"))
