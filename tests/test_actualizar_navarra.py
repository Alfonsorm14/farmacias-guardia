"""Pruebas de avisos de descarga fallida y validación de descarga de Navarra."""
from __future__ import annotations

import io
import json
import subprocess
import unittest
import urllib.error
from contextlib import redirect_stderr, redirect_stdout
from datetime import date
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from scripts import actualizar_todo as daily
from scripts import descargar_navarra


class AvisoDescargaFallidaTests(unittest.TestCase):
    def setUp(self) -> None:
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.navarra_dir = self.root / "data" / "raw" / "navarra"
        self.zaragoza_dir = self.root / "data" / "raw" / "zaragoza"
        self.navarra_dir.mkdir(parents=True)
        self.zaragoza_dir.mkdir(parents=True)

    def _run_actualizar(self, failing_scripts: set[str]) -> tuple[str, list[tuple[str, ...]]]:
        llamadas: list[tuple[str, ...]] = []

        def fake_run(*args: str) -> None:
            llamadas.append(args)
            if args and args[0] in failing_scripts:
                raise subprocess.CalledProcessError(1, ["python", *args])

        out = io.StringIO()
        with (
            patch.object(daily, "BASE_DIR", str(self.root)),
            patch.object(daily, "_run", side_effect=fake_run),
            patch.object(daily, "_descargar_madrid"),
            patch.object(daily, "_descargar_madrid_csv"),
            patch("sys.argv", ["actualizar_todo.py"]),
            redirect_stdout(out),
        ):
            self.assertEqual(daily.main(), 0)
        return out.getvalue(), llamadas

    def test_warning_navarra_con_ultimo_archivo_bueno_y_sin_frenar_otras_fuentes(self) -> None:
        (self.navarra_dir / "farmacias_guardia_20261223.json").write_text(
            json.dumps({"records": [[1, "23/12/2026"]]}),
            encoding="utf-8",
        )
        salida, llamadas = self._run_actualizar({"scripts/descargar_navarra.py"})
        warnings = [line for line in salida.splitlines() if line.startswith("::warning::")]
        self.assertEqual(len(warnings), 1, salida)
        self.assertIn("Navarra (NA-DATOSABIERTOS)", warnings[0])
        self.assertIn("2026-12-23", warnings[0])
        self.assertIn("farmacias_guardia_20261223.json", warnings[0])
        self.assertIn(("scripts/descargar_zaragoza.py",), llamadas)
        self.assertIn(("scripts/run_navarra.py",), llamadas)
        self.assertIn(("scripts/export_snapshot.py",), llamadas)

    def test_warning_ignora_archivos_corruptos_o_vacios_mas_recientes(self) -> None:
        (self.navarra_dir / "farmacias_guardia_20261223.json").write_text(
            json.dumps({"records": [[1, "23/12/2026"]]}),
            encoding="utf-8",
        )
        (self.navarra_dir / "farmacias_guardia_20261228.json").write_text(
            json.dumps({"records": []}),
            encoding="utf-8",
        )
        (self.navarra_dir / "farmacias_guardia_20261229.json").write_text(
            "<html>502 Bad Gateway</html>",
            encoding="utf-8",
        )
        salida, _ = self._run_actualizar({"scripts/descargar_navarra.py"})
        warnings = [line for line in salida.splitlines() if line.startswith("::warning::")]
        self.assertEqual(len(warnings), 1, salida)
        self.assertIn("2026-12-23", warnings[0])
        self.assertNotIn("2026-12-28", warnings[0])
        self.assertNotIn("2026-12-29", warnings[0])

    def test_warning_sin_archivo_previo_bueno(self) -> None:
        salida, _ = self._run_actualizar({"scripts/descargar_navarra.py"})
        warnings = [line for line in salida.splitlines() if line.startswith("::warning::")]
        self.assertEqual(len(warnings), 1, salida)
        self.assertIn("Navarra (NA-DATOSABIERTOS)", warnings[0])
        self.assertIn("no hay ningún archivo bueno guardado", warnings[0])

    def test_warning_zaragoza_con_ultimo_archivo_bueno(self) -> None:
        (self.zaragoza_dir / "farmacias_guardia_20261229.json").write_text(
            json.dumps({"result": [{"id": 1}]}),
            encoding="utf-8",
        )
        salida, _ = self._run_actualizar({"scripts/descargar_zaragoza.py"})
        warnings = [line for line in salida.splitlines() if line.startswith("::warning::")]
        self.assertEqual(len(warnings), 1, salida)
        self.assertIn("Zaragoza (ZGZ-AYTO)", warnings[0])
        self.assertIn("2026-12-29", warnings[0])


class DescargarNavarraTests(unittest.TestCase):
    def setUp(self) -> None:
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.raw_dir = Path(tmp.name)

    def test_rechaza_records_vacios_y_conserva_existente(self) -> None:
        destino = self.raw_dir / "farmacias_guardia_20261229.json"
        contenido_previo = b'{"records": [[1, "29/12/2026"]]}'
        destino.write_bytes(contenido_previo)
        err = io.StringIO()
        with (
            patch.object(descargar_navarra, "RAW_DIR", str(self.raw_dir)),
            patch.object(descargar_navarra, "date") as mock_date,
            patch.object(descargar_navarra, "_get", return_value=b'{"records": []}'),
            patch("sys.argv", ["descargar_navarra.py"]),
            redirect_stderr(err),
        ):
            mock_date.today.return_value = date(2026, 12, 29)
            rc = descargar_navarra.main()
        self.assertEqual(rc, 1)
        self.assertEqual(destino.read_bytes(), contenido_previo)
        self.assertFalse((self.raw_dir / "farmacias_guardia_20261229.json.tmp").exists())

    def test_timeout_devuelve_1_sin_crear_archivo(self) -> None:
        err = io.StringIO()
        with (
            patch.object(descargar_navarra, "RAW_DIR", str(self.raw_dir)),
            patch.object(descargar_navarra, "date") as mock_date,
            patch.object(descargar_navarra, "_get", side_effect=urllib.error.URLError("timed out")),
            patch("sys.argv", ["descargar_navarra.py"]),
            redirect_stderr(err),
        ):
            mock_date.today.return_value = date(2026, 12, 29)
            rc = descargar_navarra.main()
        self.assertEqual(rc, 1)
        self.assertIn("timed out", err.getvalue())
        self.assertEqual(list(self.raw_dir.iterdir()), [])

    def test_guarda_json_original_intacto(self) -> None:
        raw = b'{"fields": [], "records": [[1, "29/12/2026", "9", "9"]]}'
        out = io.StringIO()
        with (
            patch.object(descargar_navarra, "RAW_DIR", str(self.raw_dir)),
            patch.object(descargar_navarra, "date") as mock_date,
            patch.object(descargar_navarra, "_get", return_value=raw),
            patch("sys.argv", ["descargar_navarra.py"]),
            redirect_stdout(out),
        ):
            mock_date.today.return_value = date(2026, 12, 29)
            rc = descargar_navarra.main()
        self.assertEqual(rc, 0)
        destino = self.raw_dir / "farmacias_guardia_20261229.json"
        self.assertEqual(destino.read_bytes(), raw)
        self.assertIn("1 registros", out.getvalue())


if __name__ == "__main__":
    unittest.main()
