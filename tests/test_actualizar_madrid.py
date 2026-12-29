"""Regresiones de la actualización diaria durante el cambio de año."""
import io
import json
import unittest
from contextlib import redirect_stdout
from datetime import date
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from ingesta.parsers.madrid import CSV_COLUMNS
from scripts import actualizar_todo as daily


def resource(name):
    return {"format": name.split(".")[-1].upper(), "url": "https://datos.madrid.es/" + name}


def valid_csv(year):
    return (";".join(CSV_COLUMNS) + f"\nMadrid;Centro;02/01/{year};A;B;24;0\n").encode()


class MadridUpdate(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.folder = self.root / "data/raw/madrid"
        self.folder.mkdir(parents=True)
        self.csv = self.folder / "madrid_2027.csv"
        self.pdf = self.folder / "madrid_2027-01.pdf"
        self.csv.write_bytes(b"CSV anterior")
        self.pdf.write_bytes(b"PDF anterior")
        self.files = {daily.MADRID_URL: b"vigente"}
        self.periods = {b"vigente": "PERIODO FEBRERO 2027"}

    def check_update(self, names, warning=None, *, missing_key=False):
        items = [resource(name) if name else None for name in names]
        catalog = {"result": {} if missing_key else {"resources": items}}
        self.files[daily.CKAN_MADRID] = json.dumps(catalog).encode()

        def download(request, timeout):
            self.assertIn(request.full_url, self.files)
            return io.BytesIO(self.files[request.full_url])

        output = io.StringIO()
        with (
            patch.object(daily, "BASE_DIR", str(self.root)),
            patch.object(daily, "date") as clock,
            patch.object(daily, "_run") as run,
            patch("sys.argv", ["actualizar_todo.py"]),
            patch("urllib.request.urlopen", side_effect=download),
            patch("ingesta.common.pdf_to_text", side_effect=lambda p: self.periods[Path(p).read_bytes()]),
            redirect_stdout(output),
        ):
            clock.today.return_value = date(2027, 1, 2)
            self.assertEqual(daily.main(), 0)
        run.assert_any_call("scripts/run_navarra.py")
        run.assert_any_call("scripts/export_snapshot.py")
        warnings = [line for line in output.getvalue().splitlines() if line.startswith("::warning::")]
        if warning is None:
            self.assertEqual(warnings, [])
        else:
            self.assertTrue(any(warning in line for line in warnings), output.getvalue())
        self.assertEqual(self.pdf.read_bytes(), b"PDF anterior")
        self.assertFalse((self.folder / "_descarga.pdf").exists())

    def check_bad_csv(self, names, warning):
        self.files[resource("2026.csv")["url"]] = valid_csv(2026)
        self.check_update(names + ["2026.csv"], warning)
        self.assertEqual(self.csv.read_bytes(), b"CSV anterior")
        self.assertEqual((self.folder / "madrid_2026.csv").read_bytes(), valid_csv(2026))

    def test_2027_localidad_se_guarda_y_2026_municipio_se_conserva(self):
        current = valid_csv(2027).replace(b"Municipio", b"Localidad")
        self.files[resource("2027.csv")["url"]] = current
        self.files[resource("2026.csv")["url"]] = valid_csv(2026)
        self.check_update(["2027.csv", "2026.csv"])
        self.assertEqual(self.csv.read_bytes(), current)
        self.assertEqual((self.folder / "madrid_2026.csv").read_bytes(), valid_csv(2026))

    def test_changed_header(self):
        self.files[resource("2027.csv")["url"]] = b"otra;cabecera"
        self.check_bad_csv(["2027.csv"], "cabecera")

    def test_two_candidates(self):
        self.check_bad_csv(["2027.csv", "otro-2027.csv"], "varios CSV")

    def test_unknown_period(self):
        self.periods[b"vigente"] = "sin periodo"
        self.check_update([], "periodo")
        self.assertEqual(self.csv.read_bytes(), b"CSV anterior")

    def test_missing_catalog_key(self):
        self.check_update([], "resources", missing_key=True)
        self.assertEqual(self.csv.read_bytes(), b"CSV anterior")

    def test_bad_catalog_pdf_allows_next_pdf_and_csv(self):
        self.files[resource("2027.pdf")["url"]] = b"dudoso"
        self.periods[b"dudoso"] = ""
        self.files[resource("marzo-2027.pdf")["url"]] = b"marzo"
        self.periods[b"marzo"] = "PERIODO MARZO 2027"
        self.files[resource("2027.csv")["url"]] = valid_csv(2027)
        self.check_update(["2027.pdf", "marzo-2027.pdf", "2027.csv"], "periodo")
        self.assertEqual((self.folder / "madrid_2027-03.pdf").read_bytes(), b"marzo")
        self.assertEqual(self.csv.read_bytes(), valid_csv(2027))

    def test_invalid_catalog_structure(self):
        self.check_update([None], "catálogo no reconocido")
        self.assertEqual(self.csv.read_bytes(), b"CSV anterior")

    def test_malformed_csv(self):
        self.files[resource("2027.csv")["url"]] = valid_csv(2027) + b'"'
        self.check_bad_csv(["2027.csv"], "2027")
