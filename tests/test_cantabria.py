"""Pruebas de Cantabria (COF-CANTABRIA): parser, privacidad, 23:59/00:01/03:00/12:00 y descarga diaria."""
from __future__ import annotations

import io
import json
import subprocess
import unittest
import urllib.error
from contextlib import redirect_stderr, redirect_stdout
from datetime import date, datetime, time
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from ingesta.common import TZ
from ingesta.parsers import cantabria
from scripts import actualizar_todo as daily
from scripts import descargar_cantabria

ROOT = Path(__file__).resolve().parents[1]


class CantabriaSanitizeAndFixTests(unittest.TestCase):
    def test_corrige_longitud_polanco_suances_altamira(self) -> None:
        corregido = cantabria.fix_zone_center(
            "polanco-suances-altamira", {"lat": 43.4, "lng": -3.4}
        )
        self.assertEqual(corregido, {"lat": 43.40, "lng": -4.034})
        # Otras zonas no se alteran
        santander = cantabria.fix_zone_center("santander", {"lat": 43.462, "lng": -3.81})
        self.assertEqual(santander, {"lat": 43.462, "lng": -3.81})

    def test_sanitize_elimina_titulares_y_excluye_moviles(self) -> None:
        bruto = {
            "zones": [
                {
                    "id": "polanco-suances-altamira",
                    "name": "Polanco · Suances · Altamira",
                    "center": {"lat": 43.4, "lng": -3.4},
                    "schedule": {
                        "2027-01-01": [
                            {
                                "n": 91,
                                "name": "TITULAR SECRETO UNO",
                                "address": "(SUANCES) AV. DE LOS DERECHOS DE LA INFANCIA, 2",
                                "hours": "09:00 — 22:00",
                                "overnight": False,
                                "phone": None,
                            },
                            {
                                "n": 257,
                                "name": "TITULAR SECRETO DOS",
                                "address": "(TUDANCA) CL. TUDANCA, 2",
                                "hours": "09:00 — 22:00",
                                "overnight": False,
                                "phone": "722653441",
                            },
                        ]
                    },
                }
            ]
        }
        telefonos = [
            {
                "name": "TITULAR SECRETO UNO",
                "address": "(SUANCES) AV. DE LOS DERECHOS DE LA INFANCIA, 2",
                "phone": "942810001",
            },
            {
                "name": "TITULAR SECRETO DOS",
                "address": "(TUDANCA) CL. TUDANCA, 2",
                "phone": "722653441",
            },
        ]
        saneado = cantabria.sanitize_raw_payload(bruto, telefonos)
        texto = json.dumps(saneado, ensure_ascii=False)
        self.assertNotIn("TITULAR SECRETO", texto)
        self.assertNotIn("722653441", texto)
        self.assertEqual(saneado["zones"][0]["center"], {"lat": 43.40, "lng": -4.034})
        items = saneado["zones"][0]["schedule"]["2027-01-01"]
        self.assertEqual(items[0]["phone"], "942810001")
        self.assertIsNone(items[1]["phone"])

    def test_turnos_2359_0001_0300_1200_sin_huecos_ni_duplicados(self) -> None:
        muestra = {
            "zones": [
                {
                    "id": "altopas",
                    "name": "Alto Pas",
                    "center": {"lat": 43.183, "lng": -3.761},
                    "schedule": {
                        "2026-12-31": [
                            {"n": 97, "address": "(ONTANEDA) AV. GENERALISIMO, 48", "hours": "09:00 — 00:00", "overnight": True, "phone": "942594000"},
                            {"n": 177, "address": "(TORRELAVEGA) CL. LOS MARTIRES, 17", "hours": "00:00 — 09:00", "overnight": True, "phone": "942892021"},
                        ],
                        "2027-01-01": [
                            {"n": 97, "address": "(ONTANEDA) AV. GENERALISIMO, 48", "hours": "09:00 — 00:00", "overnight": True, "phone": "942594000"},
                            {"n": 177, "address": "(TORRELAVEGA) CL. LOS MARTIRES, 17", "hours": "00:00 — 09:00", "overnight": True, "phone": "942892021"},
                        ],
                    },
                },
                {
                    "id": "torrelavega",
                    "name": "Torrelavega",
                    "center": {"lat": 43.35, "lng": -4.048},
                    "schedule": {
                        "2026-12-31": [
                            {"n": 177, "address": "(TORRELAVEGA) CL. LOS MARTIRES, 17", "hours": "09:00 — 09:00", "overnight": True, "phone": "942892021"},
                        ],
                        "2027-01-01": [
                            {"n": 177, "address": "(TORRELAVEGA) CL. LOS MARTIRES, 17", "hours": "09:00 — 09:00", "overnight": True, "phone": "942892021"},
                        ],
                    },
                },
            ]
        }
        res = cantabria.parse_data(muestra)
        self.assertEqual(len(res.pharmacies), 2)
        for ph in res.pharmacies.values():
            self.assertEqual(ph.holder, "")
        for dt, esperadas in (
            (datetime(2026, 12, 31, 23, 59, tzinfo=TZ), {"CB:97", "CB:177"}),
            (datetime(2027, 1, 1, 0, 1, tzinfo=TZ), {"CB:177"}),
            (datetime(2027, 1, 1, 3, 0, tzinfo=TZ), {"CB:177"}),
            (datetime(2027, 1, 1, 12, 0, tzinfo=TZ), {"CB:97", "CB:177"}),
            (datetime(2027, 1, 1, 23, 59, tzinfo=TZ), {"CB:97", "CB:177"}),
        ):
            activos = [s for s in res.shifts if s.start <= dt < s.end]
            ids = [s.pharmacy_id for s in activos]
            self.assertEqual(len(ids), len(set(ids)), f"Duplicado en {dt}: {activos}")
            self.assertEqual(set(ids), esperadas, f"En {dt}: {activos}")


class CantabriaDatosRealesTests(unittest.TestCase):
    def test_datos_reales_20_zonas_sin_titulares_sin_moviles_y_sin_huecos(self) -> None:
        raw_dir = ROOT / "data" / "raw" / "cantabria"
        raw_file = cantabria.latest_raw_file(str(raw_dir))
        self.assertIsNotNone(raw_file, "Debe existir descarga saneada en data/raw/cantabria/")

        res_2026 = cantabria.parse_file(raw_file, year=2026)
        res_2027 = cantabria.parse_file(raw_file, year=2027)
        self.assertEqual(len(res_2027.warnings), 0)
        self.assertGreaterEqual(len(res_2027.pharmacies), 200)

        # Ningún titular ni teléfono móvil en los datos publicados
        for ph in res_2027.pharmacies.values():
            self.assertEqual(ph.holder, "")
            if ph.phone is not None:
                self.assertRegex(ph.phone, r"^[89]\d{8}$")
            self.assertIsNone(ph.duty_phone)

        # Las 20 zonas tienen las 365 fechas de 2027
        por_zona: dict[str, set[date]] = {}
        for sh in res_2027.shifts:
            por_zona.setdefault(sh.zone, set()).add(sh.start.date())
        self.assertEqual(len(por_zona), 20)
        for zona, dias in por_zona.items():
            self.assertEqual(len(dias), 365, f"{zona} tiene {len(dias)} días en 2027")

        # Turnos activos a las 23:59, 00:01, 03:00 y 12:00 sin huecos ni duplicados
        todos = res_2026.shifts + res_2027.shifts
        for dia_str in ("2027-01-01", "2027-01-15", "2027-03-28", "2027-08-15", "2027-10-31", "2027-12-31"):
            dia = date.fromisoformat(dia_str)
            for hh, mm in ((0, 1), (3, 0), (12, 0), (23, 59)):
                instante = datetime.combine(dia, time(hh, mm), tzinfo=TZ)
                activos = [s for s in todos if s.start <= instante < s.end]
                ids = [s.pharmacy_id for s in activos]
                self.assertGreaterEqual(len(ids), 12, f"Hueco en {instante}")
                self.assertEqual(len(ids), len(set(ids)), f"Duplicado en {instante}")

    def test_permisos_y_preparar_datos_incluyen_cantabria(self) -> None:
        from scripts.preparar_datos import paths

        registry = json.loads((ROOT / "scripts" / "permisos.json").read_text(encoding="utf-8"))
        cb = registry["COF-CANTABRIA"]
        self.assertTrue(cb["autorizada"])
        self.assertTrue(cb["publicar"])
        self.assertIn("PI-SAN-DGFH/2026/0004", cb["documento"])
        self.assertEqual(cb["carpeta"], "cantabria")
        rutas = paths(ROOT, registry)
        self.assertIn("data/raw/cantabria", rutas)
        self.assertIn("data/out/cantabria_2027.json", rutas)


class DescargarCantabriaYWarningTests(unittest.TestCase):
    def test_fallo_descarga_conserva_ultimo_bueno_y_emite_warning(self) -> None:
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            cb_dir = root / "data" / "raw" / "cantabria"
            cb_dir.mkdir(parents=True)
            previo = cb_dir / "farmacias_guardia_20270101.json"
            previo.write_text(json.dumps({"zones": [{"id": "santander"}]}), encoding="utf-8")

            llamadas: list[tuple[str, ...]] = []

            def fake_run(*args: str) -> None:
                llamadas.append(args)
                if args and args[0] == "scripts/descargar_cantabria.py":
                    raise subprocess.CalledProcessError(1, ["python", *args])

            out = io.StringIO()
            with (
                patch.object(daily, "BASE_DIR", str(root)),
                patch.object(daily, "_run", side_effect=fake_run),
                patch.object(daily, "_descargar_madrid"),
                patch.object(daily, "_descargar_madrid_csv"),
                patch("sys.argv", ["actualizar_todo.py"]),
                redirect_stdout(out),
            ):
                self.assertEqual(daily.main(), 0)

            warnings = [ln for ln in out.getvalue().splitlines() if ln.startswith("::warning::")]
            self.assertEqual(len(warnings), 1)
            self.assertIn("Cantabria (COF-CANTABRIA)", warnings[0])
            self.assertIn("2027-01-01", warnings[0])
            self.assertIn(("scripts/run_cantabria.py",), llamadas)

    def test_descargar_cantabria_error_red_no_pisa_fichero(self) -> None:
        with TemporaryDirectory() as tmp:
            raw_dir = Path(tmp)
            previo = raw_dir / "farmacias_guardia_20270101.json"
            previo.write_text('{"zones":[{"id":"santander"}]}', encoding="utf-8")
            err = io.StringIO()
            with (
                patch.object(descargar_cantabria, "RAW_DIR", str(raw_dir)),
                patch.object(descargar_cantabria, "_get_json", side_effect=urllib.error.URLError("down")),
                redirect_stderr(err),
            ):
                rc = descargar_cantabria.main()
            self.assertEqual(rc, 1)
            self.assertTrue(previo.exists())


if __name__ == "__main__":
    unittest.main()
