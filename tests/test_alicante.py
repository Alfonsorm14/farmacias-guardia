"""Tests del parser de Alicante (COF Alicante, ficheros Excel)."""
from __future__ import annotations

import os
import sys
import tempfile
import unittest
from datetime import datetime

from openpyxl import Workbook

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from ingesta.common import TZ
from ingesta.parsers.alicante import parse_dir


def _create_sample_xlsx(path: str) -> None:
    """Genera un fichero Excel mínimo con la estructura del COF Alicante."""
    wb = Workbook()
    ws = wb.active
    ws.title = "Guardias"
    # Cabecera
    ws.append([
        "FECHA", "ZONA", "NOMBRE ZONA", "TURNO",
        "Nº FARMACIA", "NOMBRE FARMACIA", "DIRECCIÓN",
        "MUNICIPIO", "HORARIO",
    ])
    # Guardia 24h (De 9:00 a 9:00)
    ws.append([
        datetime(2027, 1, 1), "27", "ZONA EJEMPLO", "75",
        "100010", "GARCIA LOPEZ, MARIA JOSE",
        "AV. JUAN CARLOS I, 18", "Elche/Elx", "De 9:00 a 9:00",
    ])
    # Guardia diurna (De 9:00 a 22:00)
    ws.append([
        datetime(2027, 1, 1), "01", "ZONA NORTE", "10",
        "200020", "PEREZ MARTINEZ, PEDRO",
        "C/ MAYOR, 5", "Alicante/Alacant", "De 9:00 a 22:00",
    ])
    # Guardia nocturna (De 22:00 a 9:00)
    ws.append([
        datetime(2027, 1, 1), "01", "ZONA NORTE", "10",
        "200021", "SANCHEZ RUIZ, ANA",
        "PLAZA MAYOR, 3", "Alicante/Alacant", "De 22:00 a 9:00",
    ])
    # Fila sin nombre (debe ignorarse)
    ws.append([
        datetime(2027, 1, 2), "01", "", "10",
        "999999", "", "", "", "",
    ])
    wb.save(path)


class AlicanteTests(unittest.TestCase):
    def test_parse_basic(self) -> None:
        """Comprueba la lectura de un Excel de ejemplo con distintos horarios."""
        with tempfile.TemporaryDirectory() as tmp:
            xlsx = os.path.join(tmp, "guardias2027.xlsx")
            _create_sample_xlsx(xlsx)
            result = parse_dir(tmp)

        # Tres farmacias válidas (la fila vacía se ignora).
        self.assertEqual(len(result.pharmacies), 3)
        self.assertEqual(len(result.shifts), 3)
        self.assertEqual(len(result.warnings), 0)

        # Farmacia 24h
        p = result.pharmacies["ALC:100010"]
        self.assertEqual(p.holder, "GARCIA LOPEZ, MARIA JOSE")
        self.assertEqual(p.locality, "Elche/Elx")
        self.assertEqual(p.region, "10")

        # Turno 24h: de 9:00 a 9:00 del día siguiente.
        s24 = [s for s in result.shifts if s.pharmacy_id == "ALC:100010"][0]
        self.assertEqual(s24.kind, "24h")
        self.assertEqual(s24.start, datetime(2027, 1, 1, 9, 0, tzinfo=TZ))
        self.assertEqual(s24.end, datetime(2027, 1, 2, 9, 0, tzinfo=TZ))
        self.assertTrue(s24.times_exact)
        self.assertIn("Z27", s24.zone)

        # Turno diurno: de 9:00 a 22:00 del mismo día.
        s_day = [s for s in result.shifts if s.pharmacy_id == "ALC:200020"][0]
        self.assertEqual(s_day.kind, "diurna")
        self.assertEqual(s_day.start, datetime(2027, 1, 1, 9, 0, tzinfo=TZ))
        self.assertEqual(s_day.end, datetime(2027, 1, 1, 22, 0, tzinfo=TZ))

        # Turno nocturno: de 22:00 a 9:00 del día siguiente.
        s_night = [s for s in result.shifts if s.pharmacy_id == "ALC:200021"][0]
        self.assertEqual(s_night.kind, "nocturna")
        self.assertEqual(s_night.start, datetime(2027, 1, 1, 22, 0, tzinfo=TZ))
        self.assertEqual(s_night.end, datetime(2027, 1, 2, 9, 0, tzinfo=TZ))

    def test_source_info(self) -> None:
        """Comprueba que la fuente se rellena correctamente."""
        with tempfile.TemporaryDirectory() as tmp:
            xlsx = os.path.join(tmp, "guardias2027.xlsx")
            _create_sample_xlsx(xlsx)
            result = parse_dir(tmp)

        self.assertEqual(result.source.source_id, "COF-ALICANTE")
        self.assertEqual(result.source.publisher, "Colegio Oficial de Farmacéuticos de Alicante")

    def test_empty_dir(self) -> None:
        """Directorio vacío produce resultado vacío sin errores."""
        with tempfile.TemporaryDirectory() as tmp:
            result = parse_dir(tmp)
        self.assertEqual(len(result.pharmacies), 0)
        self.assertEqual(len(result.shifts), 0)

    def test_horario_no_reconocible(self) -> None:
        """Un horario sin formato estándar se marca como 24h no exacto."""
        with tempfile.TemporaryDirectory() as tmp:
            wb = Workbook()
            ws = wb.active
            ws.title = "Guardias"
            ws.append([
                "FECHA", "ZONA", "NOMBRE ZONA", "TURNO",
                "Nº FARMACIA", "NOMBRE FARMACIA", "DIRECCIÓN",
                "MUNICIPIO", "HORARIO",
            ])
            ws.append([
                datetime(2027, 3, 15), "01", "", "10",
                "300030", "TEST FARMACIA", "C/ TEST, 1",
                "Benidorm", "Horario especial",
            ])
            wb.save(os.path.join(tmp, "guardias2027.xlsx"))
            result = parse_dir(tmp)

        self.assertEqual(len(result.shifts), 1)
        s = result.shifts[0]
        self.assertEqual(s.kind, "24h")
        self.assertFalse(s.times_exact)


if __name__ == "__main__":
    unittest.main()
