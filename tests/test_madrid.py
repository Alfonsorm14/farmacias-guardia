"""Tests del parser de la ciudad de Madrid (datos.madrid.es)."""
from __future__ import annotations

import os
import shutil
import sys
import tempfile
import unittest
from datetime import date, datetime
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from ingesta.common import TZ
from ingesta.parsers.madrid import _shift_times, parse_dir, parse_line

BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW_DIR = os.path.join(BASE_DIR, "data", "raw", "madrid")


class MadridTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        # No leer los ficheros que la actualización diaria acaba de descargar.
        with tempfile.TemporaryDirectory() as fixture:
            shutil.copy(os.path.join(RAW_DIR, "madrid_2026-10.pdf"), fixture)
            cls.result = parse_dir(fixture, today=date(2026, 10, 15))

    def test_linea(self) -> None:
        row = parse_line(
            "MADRID      CENTRO                    01/10/2026 46         PZ DEL ANGEL, 14"
            "                                     SERVICIO 24 HORAS (09:30-09:30 H DÍA SIGUIENTE)   913692318"
        )
        self.assertIsNotNone(row)
        self.assertEqual(row["numero"], "46")
        self.assertEqual(row["direccion"], "PZ DEL ANGEL, 14")
        self.assertEqual(row["telefono"], "913692318")

    def test_horarios(self) -> None:
        start, end, kind, _ = _shift_times(date(2026, 10, 1), "SERVICIO 24 HORAS (09:30-09:30 H DÍA SIGUIENTE)")
        self.assertEqual((start, end, kind), (
            datetime(2026, 10, 1, 9, 30, tzinfo=TZ), datetime(2026, 10, 2, 9, 30, tzinfo=TZ), "24h"))
        start, end, kind, _ = _shift_times(date(2026, 10, 1), "SERVICIO DIURNO (07:00-23:00 H)")
        self.assertEqual((start.hour, end.hour, end.day, kind), (7, 23, 1, "diurna"))

    def test_octubre_2026(self) -> None:
        self.assertEqual(self.result.warnings, [])
        days = {s.start.date() for s in self.result.shifts}
        self.assertEqual(len([d for d in days if d.month == 10 and d.year == 2026]), 31)
        self.assertGreater(len(self.result.pharmacies), 70)
        dia1 = [s for s in self.result.shifts if s.start.date() == date(2026, 10, 1) and s.pharmacy_id == "MAD:46"]
        self.assertEqual(len(dia1), 1)
        self.assertEqual(dia1[0].kind, "24h")
        self.assertEqual(self.result.pharmacies["MAD:46"].address, "PZ DEL ANGEL, 14")
        self.assertEqual(self.result.source.license, "CC BY 4.0")

    def test_recuento_del_pdf_de_octubre(self) -> None:
        self.assertEqual(len(self.result.shifts), 2199)


class MadridCsvTests(unittest.TestCase):
    CAB = "\ufeffMunicipio;Barrio;Fecha;Farmacia;Dirección;Duración;Teléfono\r\n"

    def _dir(self, csv_text: str, con_pdf: bool) -> str:
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        with open(os.path.join(d, "madrid_2026.csv"), "w", encoding="utf-8", newline="") as fh:
            fh.write(csv_text)
        if con_pdf:
            shutil.copy(os.path.join(RAW_DIR, "madrid_2026-10.pdf"), d)
        return d

    def test_csv_ventana_de_31_dias_y_duplicados(self) -> None:
        filas = (
            "MADRID;CENTRO;15/08/2026;46;PZ DEL ANGEL,  14;SERVICIO 24 HORAS (09:30-09:30 H DÍA SIGUIENTE);913690000\r\n"
            "MADRID;CENTRO;15/09/2026;46;PZ DEL ANGEL,  14;SERVICIO 24 HORAS (09:30-09:30 H DÍA SIGUIENTE);913690000\r\n"
            "MADRID;CENTRO;15/11/2026;46;PZ DEL ANGEL,  14;SERVICIO DIURNO (09:30-23:00 H);913690000\r\n"
            "MADRID;CENTRO;15/11/2026;46;PZ DEL ANGEL,  14;SERVICIO DIURNO (09:30-23:00 H);913690000\r\n"
        )
        r = parse_dir(self._dir(self.CAB + filas, con_pdf=False), today=date(2026, 10, 1))
        self.assertEqual(r.warnings, [])
        dias = sorted(s.start.date() for s in r.shifts)
        self.assertEqual(dias, [date(2026, 9, 15), date(2026, 11, 15)])  # agosto (>31 días) fuera, duplicado una vez
        self.assertEqual(r.pharmacies["MAD:46"].address, "PZ DEL ANGEL, 14")

    def test_pdf_y_csv_coinciden_y_no_duplican_turnos(self) -> None:
        fila = (
            "MADRID;CENTRO;01/10/2026;46;PZ DEL ANGEL, 14;"
            "SERVICIO 24 HORAS (09:30-09:30 H DÍA SIGUIENTE);913692318\r\n"
        )
        linea_pdf = (
            "MADRID      CENTRO                    01/10/2026 46         PZ DEL ANGEL, 14"
            "                                     SERVICIO 24 HORAS (09:30-09:30 H DÍA SIGUIENTE)   913692318"
        )
        with patch("ingesta.parsers.madrid.pdf_to_text", return_value=linea_pdf) as extraer:
            r = parse_dir(self._dir(self.CAB + fila * 2, con_pdf=True), today=date(2026, 10, 15))
        extraer.assert_called_once()
        self.assertEqual(r.warnings, [])
        self.assertEqual(len(r.shifts), 1)
        self.assertEqual((r.shifts[0].pharmacy_id, r.shifts[0].kind), ("MAD:46", "24h"))

    def test_pdf_con_fecha_excel_coincide_con_csv(self) -> None:
        filas = (
            "MADRID;CENTRO;31/12/2026;46;PZ DEL ANGEL, 14;"
            "SERVICIO 24 HORAS (09:30-09:30 H DÍA SIGUIENTE);913692318\r\n"
        )
        linea = (
            "MADRID      CENTRO                    46387 46         PZ DEL ANGEL, 14"
            "                                     SERVICIO 24 HORAS (09:30-09:30 H DÍA SIGUIENTE)   913692318"
        )
        d = self._dir(self.CAB + filas, con_pdf=False)
        (Path(d) / "madrid_2026-12.pdf").touch()
        with patch("ingesta.parsers.madrid.pdf_to_text", return_value=linea):
            r = parse_dir(d, today=date(2026, 12, 2))
        self.assertEqual(r.warnings, [])
        self.assertEqual(len(r.shifts), 1)
        self.assertEqual(r.shifts[0].start.date(), date(2026, 12, 31))
        self.assertEqual(r.shifts[0].end.date(), date(2027, 1, 1))
        with patch("ingesta.parsers.madrid.pdf_to_text", return_value=linea.replace("46387", "46388")):
            r = parse_dir(d, today=date(2026, 12, 2))
        self.assertEqual(len(r.shifts), 1)  # Se conserva el CSV, no se añade una fecha fuera del PDF.
        self.assertTrue(any("FECHA_EXCEL_FUERA_DE_MES: 01/01/2027" in w for w in r.warnings), r.warnings)

    def test_aviso_si_pdf_y_csv_no_coinciden(self) -> None:
        filas = "MADRID;CENTRO;01/10/2026;99999;CL FALSA, 1;SERVICIO DIURNO (09:30-23:00 H);910000000\r\n"
        r = parse_dir(self._dir(self.CAB + filas, con_pdf=True), today=date(2026, 10, 15))
        self.assertTrue(any(w.startswith("PDF_CSV_DIFIEREN 01/10/2026") for w in r.warnings), r.warnings)
        # Ese día manda el PDF: la farmacia que solo está en el CSV no entra.
        self.assertFalse(any(s.pharmacy_id == "MAD:99999" for s in r.shifts))

    def test_columnas_inesperadas(self) -> None:
        r = parse_dir(self._dir("Fecha;Farmacia\r\n01/10/2026;1\r\n", con_pdf=False), today=date(2026, 10, 15))
        self.assertTrue(r.warnings and "COLUMNAS_INESPERADAS" in r.warnings[0])


if __name__ == "__main__":
    unittest.main()
