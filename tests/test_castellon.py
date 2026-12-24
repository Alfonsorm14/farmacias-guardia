"""Pruebas del parser con los PDF del COF de Castellón de diciembre de 2026."""
from __future__ import annotations

import json
import shutil
import sys
import unittest
from datetime import date, datetime, time
from hashlib import sha1
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

BASE_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(BASE_DIR))

from ingesta.common import TZ, normalize
from ingesta.model import DutyShift
from ingesta.parsers import castellon
from scripts import run_castellon

RAW_DIR = BASE_DIR / "data" / "raw" / "castellon" / "2026-12"
CAPITAL = "CASTELLON CAPITAL"
GRAO = "GRAO DE CASTELLON"
MONTANEJOS = (
    "ARANUEL - CIRAT - MONTAN - MONTANEJOS - PUEBLA DE ARENOSO - LUCENA - VILLAHERMOSA DEL RIO"
)
EXPECTED_COUNTS = {"MONTANEJOS.pdf": 40, "CASTELLON_informe_DIC.pdf": 48}


class CastellonAcceptanceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.result = castellon.parse_dir(RAW_DIR)

    def shifts_on(self, zone: str, day: int) -> list[DutyShift]:
        return [
            shift for shift in self.result.shifts
            if shift.zone == zone and shift.start.date() == date(2026, 12, day)
        ]

    def test_recuento_por_pdf(self) -> None:
        pdfs = sorted(RAW_DIR.glob("*.pdf"))
        self.assertEqual(len(pdfs), 16)
        for pdf in pdfs:
            with self.subTest(pdf=pdf.name), TemporaryDirectory() as directory:
                temp_dir = Path(directory)
                shutil.copyfile(pdf, temp_dir / pdf.name)
                parsed = castellon.parse_dir(temp_dir)
                self.assertEqual(len(parsed.shifts), EXPECTED_COUNTS.get(pdf.name, 31))
                self.assertEqual(parsed.warnings, [])

    def test_recuento_total(self) -> None:
        self.assertEqual(len(self.result.shifts), 522)
        self.assertEqual(self.result.warnings, [])
        capital_diurnas = [s for s in self.result.shifts if s.zone == CAPITAL and s.times_exact]
        self.assertEqual(len(capital_diurnas), 5)

    def test_montanejos_dos_turnos_la_misma_fecha(self) -> None:
        shifts = self.shifts_on(MONTANEJOS, 7)
        holders = {self.result.pharmacies[s.pharmacy_id].holder for s in shifts}
        self.assertEqual(holders, {"Dª C. TEBA", "Dª M.I. RODRIGUEZ"})
        self.assertEqual(len(shifts), 2)
        for shift in shifts:
            self.assertEqual(shift.start, datetime(2026, 12, 7, 10, tzinfo=TZ))
            self.assertEqual(shift.end, datetime(2026, 12, 8, 10, tzinfo=TZ))
            self.assertEqual(shift.kind, "guardia")
            self.assertTrue(shift.times_exact)

    def test_vall_duixo_guardias_a_las_nueve_y_media(self) -> None:
        shifts = [s for s in self.result.shifts if s.zone == "VALL D' UIXO"]
        self.assertEqual(len(shifts), 31)
        self.assertEqual({s.start.time() for s in shifts}, {time(9, 30)})

    def test_adzaneta_telefono_en_continuacion(self) -> None:
        shift, = self.shifts_on("ADZANETA - BENAFIGOS - VISTABELLA - XODOS", 31)
        pharmacy = self.result.pharmacies[shift.pharmacy_id]
        self.assertEqual((pharmacy.phone, pharmacy.duty_phone), ("626048404", "626048404"))
        self.assertEqual(pharmacy.locality, "CHODOS/XODOS (XODOS)")
        self.assertEqual(shift.end, datetime(2027, 1, 1, 9, tzinfo=TZ))

    def test_onda_conserva_guion_interno(self) -> None:
        shift, = self.shifts_on("ONDA - RIBESALBES", 9)
        pharmacy = self.result.pharmacies[shift.pharmacy_id]
        self.assertEqual(pharmacy.locality, "ONDA")
        self.assertEqual(pharmacy.address, "AV PAIS VALENCIA, Nº 53 - PLANTA BJ")

    def test_alcora_localidad_en_continuacion(self) -> None:
        shift, = self.shifts_on("ALCORA, COSTUR, FIGUEROLES, SAN JUAN DE MORO", 1)
        pharmacy = self.result.pharmacies[shift.pharmacy_id]
        self.assertEqual(pharmacy.address, "C/ PINTOR FERRER Nº 1 - ESQUINA C/ SAN ROC Nº13")
        self.assertEqual(pharmacy.locality, "ALCORA (L')")
        self.assertEqual(pharmacy.phone, "964360205")

    def test_capital_turnos_diurnos_y_de_24_horas(self) -> None:
        shifts = self.shifts_on(CAPITAL, 6)
        self.assertEqual(len(shifts), 3)
        self.assertEqual(sum(s.times_exact for s in shifts), 1)
        for shift in shifts:
            pharmacy = self.result.pharmacies[shift.pharmacy_id]
            self.assertEqual(pharmacy.locality, "CASTELLÓN DE LA PLANA")
            self.assertIsNone(pharmacy.phone)
            self.assertIsNone(pharmacy.duty_phone)
            self.assertEqual(shift.start, datetime(2026, 12, 6, 9, tzinfo=TZ))
            if pharmacy.holder == "F. CALDERON":
                self.assertEqual(shift.end, datetime(2026, 12, 6, 22, tzinfo=TZ))
                self.assertTrue(shift.times_exact)
                self.assertEqual(shift.raw_label, "10A CASTELLON - 9 - 22:00 H.")
            else:
                self.assertEqual(shift.end, datetime(2026, 12, 7, 9, tzinfo=TZ))
                self.assertFalse(shift.times_exact)
                self.assertEqual(shift.raw_label, "10B CASTELLON - 24H")

    def test_grao_une_la_direccion_partida(self) -> None:
        shift, = self.shifts_on(GRAO, 4)
        pharmacy = self.result.pharmacies[shift.pharmacy_id]
        self.assertEqual(pharmacy.address, "AV FERRANDIS SALVADOR, Nº 58 (FRENTE PINAR)")
        self.assertEqual(pharmacy.locality, "GRAO DE CASTELLÓN")
        self.assertIsNone(pharmacy.phone)
        self.assertEqual(shift.start, datetime(2026, 12, 4, 9, tzinfo=TZ))
        self.assertEqual(shift.end, datetime(2026, 12, 4, 23, 30, tzinfo=TZ))
        self.assertTrue(shift.times_exact)

    def test_modelo_comun_y_claves_estables(self) -> None:
        for shift in self.result.shifts:
            self.assertEqual((shift.start.year, shift.start.month), (2026, 12))
            self.assertEqual((shift.start.tzinfo, shift.end.tzinfo), (TZ, TZ))
            self.assertLess(shift.start, shift.end)
        self.assertEqual(
            len(self.result.shifts),
            len({(s.pharmacy_id, s.start, s.zone) for s in self.result.shifts}),
        )
        self.assertEqual(set(self.result.pharmacies), {s.pharmacy_id for s in self.result.shifts})
        for pharmacy in self.result.pharmacies.values():
            self.assertEqual(pharmacy.region, "10")
            self.assertTrue(pharmacy.holder)
            self.assertTrue(pharmacy.address)
            key = normalize(f"{pharmacy.holder}|{pharmacy.address}")
            self.assertEqual(pharmacy.id, f"CST:{sha1(key.encode('utf-8')).hexdigest()[:10]}")
            if pharmacy.phone:
                self.assertRegex(pharmacy.phone, r"^\d{9}$")
                self.assertNotIn(pharmacy.phone, pharmacy.address)

    def test_deduplica_pdf_repetido(self) -> None:
        with TemporaryDirectory() as directory:
            temp_dir = Path(directory)
            pdf = RAW_DIR / "GRAO_CASTELLON.pdf"
            shutil.copyfile(pdf, temp_dir / pdf.name)
            shutil.copyfile(pdf, temp_dir / "COPIA_GRAO.pdf")
            parsed = castellon.parse_dir(temp_dir)

        self.assertEqual(len(parsed.pharmacies), 6)
        self.assertEqual(len(parsed.shifts), 31)
        self.assertEqual(parsed.warnings, [])

    def test_exporta_guardia_rural_con_tipo_admitido_por_importador(self) -> None:
        with TemporaryDirectory() as directory, patch.object(run_castellon, "OUT_DIR", Path(directory)):
            self.assertEqual(run_castellon.main(), 0)
            output = Path(directory) / "castellon_2026.json"
            payload = json.loads(output.read_text(encoding="utf-8"))

        self.assertEqual(len(payload["shifts"]), 522)
        rural_shifts = [s for s in payload["shifts"] if s["zone"] == MONTANEJOS]
        self.assertEqual(len(rural_shifts), 40)
        self.assertEqual({s["kind"] for s in rural_shifts}, {"24h"})

    def test_formato_desconocido_avisa_y_no_rompe_el_resto(self) -> None:
        original = castellon.pdf_to_text

        def pdf_to_text(path: str) -> str | None:
            return "Índice" if Path(path).name == "desconocido.pdf" else original(path)

        with TemporaryDirectory() as directory, patch.object(castellon, "pdf_to_text", pdf_to_text):
            temp_dir = Path(directory)
            (temp_dir / "desconocido.pdf").touch()
            shutil.copyfile(RAW_DIR / "GRAO_CASTELLON.pdf", temp_dir / "GRAO_CASTELLON.pdf")
            parsed = castellon.parse_dir(temp_dir)

        self.assertEqual(parsed.warnings, ["desconocido.pdf: formato de PDF no reconocido"])
        self.assertEqual(len(parsed.shifts), 31)

    def test_horario_rural_desconocido_se_descarta(self) -> None:
        content = """
Relación de las Oficinas de Farmacia de ONDA que prestarán Servicio de Urgencia desde el 01/12/26
Día/Mes     Horario          Dirección              Farmacia
01/12     De 12 a 12 del día     C/ MAYOR, 1 - ONDA    F. MAYOR
            siguiente
02/12     De 9 a 9 del día siguiente     C/ MAYOR, 1 - ONDA    F. MAYOR
"""
        with TemporaryDirectory() as directory, patch.object(castellon, "pdf_to_text", return_value=content):
            temp_dir = Path(directory)
            (temp_dir / "CALENDARIO.pdf").touch()
            parsed = castellon.parse_dir(temp_dir)

        self.assertEqual(len(parsed.warnings), 1)
        self.assertIn("horario rural no reconocido", parsed.warnings[0])
        self.assertEqual([s.start.date() for s in parsed.shifts], [date(2026, 12, 2)])


if __name__ == "__main__":
    unittest.main()
