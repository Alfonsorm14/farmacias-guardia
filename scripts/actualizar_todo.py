"""Actualiza todas las fuentes y la app de una vez (pensado para una tarea programada diaria).

Pasos:
1. Descarga lo que cambia a menudo: Navarra (ventana diaria), Zaragoza (solo el día en curso)
   y Madrid (PDF del mes vigente y CSV del año, que se contrastan entre sí).
2. Regenera data/out/*.json con los parsers.
3. Importa en data/guardias.db (las coordenadas se conservan si la dirección no cambia).
4. Geocodifica solo las farmacias nuevas o con dirección cambiada (--nuevas); las que ya fallaron
   no se repiten cada día (para reintentarlas: python -m backend.geocode --recheck).
5. Exporta la instantánea de la app (app/assets/snapshot.json) y regenera los casos del test de
   paridad app/API (app/test/fixtures/paridad_api.json).

Alicante, Baleares y Murcia son anuales: sus ficheros se descargan a mano cuando sale el año nuevo.

Uso (Windows, desde la carpeta del proyecto):
    .venv\\Scripts\\python scripts\\actualizar_todo.py
    .venv\\Scripts\\python scripts\\actualizar_todo.py --sin-descargas   # solo reprocesar
"""
from __future__ import annotations

import argparse
import csv
import glob
import json
import os
import re
import subprocess
import sys
import urllib.request
from datetime import date

BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, BASE_DIR)

from ingesta.parsers.madrid import DOWNLOAD_URL as MADRID_URL  # noqa: E402

PY = sys.executable
USER_AGENT = "farmacias-guardia/0.1 (alfonsorivero.es@gmail.com)"


def _run(*args: str) -> None:
    print(f"\n$ {' '.join(args)}", flush=True)
    subprocess.run([PY, *args], cwd=BASE_DIR, check=True)


def _descargar_madrid(url: str = MADRID_URL, expected_year: int | None = None) -> None:
    """Guarda el PDF vigente como madrid_AAAA-MM.pdf según el mes que declara su cabecera."""
    from ingesta.common import pdf_to_text

    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=60) as resp:
        data = resp.read()
    tmp = os.path.join(BASE_DIR, "data", "raw", "madrid", "_descarga.pdf")
    os.makedirs(os.path.dirname(tmp), exist_ok=True)
    with open(tmp, "wb") as fh:
        fh.write(data)
    text = pdf_to_text(tmp) or ""
    meses = ["ENERO", "FEBRERO", "MARZO", "ABRIL", "MAYO", "JUNIO", "JULIO", "AGOSTO",
             "SEPTIEMBRE", "OCTUBRE", "NOVIEMBRE", "DICIEMBRE"]
    import re

    match = re.search(r"PERIODO\s+([A-Z]+)\s+(\d{4})", text)
    if not match or match.group(1) not in meses:
        os.remove(tmp)
        raise ValueError("Madrid: no se reconoce el periodo del PDF. No se guarda.")
    if expected_year is not None and int(match.group(2)) != expected_year:
        os.remove(tmp)
        raise ValueError(f"Madrid PDF: el contenido no corresponde a {expected_year}")
    if int(match.group(2)) < date.today().year or (
        date.today().month == 12 and int(match.group(2)) == date.today().year
    ):
        print(f"Madrid PDF: el recurso vigente sigue en {match.group(2)}. Se conserva el histórico.")
    destino = os.path.join(
        BASE_DIR, "data", "raw", "madrid", f"madrid_{match.group(2)}-{meses.index(match.group(1)) + 1:02d}.pdf"
    )
    os.replace(tmp, destino)
    print(f"Madrid: {destino}")


CKAN_MADRID = "https://datos.madrid.es/api/3/action/package_show?id=214440-0-farmacias-guardia"


def _descargar_madrid_csv() -> None:
    """CSV anual "Farmacias de guardia AAAA" del portal (se localiza por la API CKAN)."""
    import json

    from ingesta.parsers.madrid import CSV_COLUMNS

    req = urllib.request.Request(CKAN_MADRID, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=60) as resp:
        catalog = json.load(resp)
    if not isinstance(catalog, dict) or not isinstance(catalog.get("result"), dict):
        raise ValueError("Madrid: respuesta del catálogo no reconocida")
    recursos = catalog["result"]["resources"]
    hoy = date.today()
    from scripts.madrid_periodos import years, validate_csv, resources
    if not isinstance(recursos, list) or not all(
        isinstance(item, dict) and isinstance(item.get("format") or "", str)
        and isinstance(item.get("url", ""), str) for item in recursos
    ):
        raise ValueError("Madrid: catálogo no reconocido")
    for anio in years(hoy):
        if anio >= hoy.year:
            seen = set()
            for item in recursos:
                try:
                    for pdf in resources([item], "PDF", anio):
                        url = pdf["url"]
                        if url != MADRID_URL and url not in seen:
                            seen.add(url)
                            _descargar_madrid(url, anio)
                except (OSError, ValueError, KeyError) as exc:
                    _warn_madrid(f"PDF {anio}", exc)
        # Comprobar juntos todos los candidatos del año antes de sustituir el CSV.
        try:
            candidatos = resources(recursos, "CSV", anio)
            if not candidatos:
                print(f"Madrid CSV {anio}: sin recurso anunciado, se conserva lo existente.")
                continue
            if len(candidatos) != 1:
                raise ValueError(f"Madrid {anio}: varios CSV candidatos")
            req = urllib.request.Request(candidatos[0]["url"], headers={"User-Agent": USER_AGENT})
            with urllib.request.urlopen(req, timeout=120) as resp:
                data = resp.read()
            validate_csv(data, CSV_COLUMNS, anio)
            destino = os.path.join(BASE_DIR, "data", "raw", "madrid", f"madrid_{anio}.csv")
            tmp = destino + ".tmp"
            with open(tmp, "wb") as fh:
                fh.write(data)
            os.replace(tmp, destino)
            print(f"Madrid CSV: {destino}")
        except (OSError, ValueError, KeyError, csv.Error) as exc:
            _warn_madrid(f"CSV {anio}", exc)


def _warn_madrid(resource: str, exc: Exception) -> None:
    print(f"::warning::Madrid {resource} ({exc}). Se conserva lo ya guardado.")


_GUARDIA_FILE_RE = re.compile(r"farmacias_guardia_(\d{8})\.json$")
_FUENTES_DESCARGA = (
    ("scripts/descargar_navarra.py", "Navarra (NA-DATOSABIERTOS)", "navarra", "records"),
    ("scripts/descargar_zaragoza.py", "Zaragoza (ZGZ-AYTO)", "zaragoza", "result"),
    ("scripts/descargar_cantabria.py", "Cantabria (COF-CANTABRIA)", "cantabria", "zones"),
)


def _ultimo_archivo_bueno(
    carpeta: str,
    clave_requerida: str,
    base_dir: str | None = None,
) -> tuple[date, str] | None:
    """Devuelve (fecha, nombre) del JSON más reciente y válido en data/raw/<carpeta>/."""
    raiz = base_dir if base_dir is not None else BASE_DIR
    patron = os.path.join(raiz, "data", "raw", carpeta, "farmacias_guardia_*.json")
    candidatos = []
    for ruta in glob.glob(patron):
        nombre = os.path.basename(ruta)
        match = _GUARDIA_FILE_RE.fullmatch(nombre)
        if not match:
            continue
        try:
            fecha = date(
                int(match.group(1)[0:4]),
                int(match.group(1)[4:6]),
                int(match.group(1)[6:8]),
            )
        except ValueError:
            continue
        candidatos.append((fecha, nombre, ruta))
    candidatos.sort(key=lambda item: item[0], reverse=True)
    for fecha, nombre, ruta in candidatos:
        try:
            with open(ruta, encoding="utf-8") as fh:
                parsed = json.load(fh)
        except (OSError, UnicodeDecodeError, json.JSONDecodeError):
            continue
        if isinstance(parsed, dict) and isinstance(parsed.get(clave_requerida), list) and parsed[clave_requerida]:
            return fecha, nombre
    return None


def _warn_descarga(fuente: str, carpeta: str, clave_requerida: str) -> None:
    ultimo = _ultimo_archivo_bueno(carpeta, clave_requerida)
    if ultimo is None:
        print(f"::warning::{fuente}: descarga fallida; no hay ningún archivo bueno guardado.")
    else:
        fecha, nombre = ultimo
        print(
            f"::warning::{fuente}: descarga fallida; último archivo bueno del "
            f"{fecha:%Y-%m-%d} ({nombre}). Se conserva lo ya guardado."
        )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--sin-descargas", action="store_true")
    args = parser.parse_args()
    if not args.sin_descargas:
        # Una fuente caída o que no responde desde GitHub Actions no debe impedir actualizar
        # las demás: se deja un ::warning:: con la fuente y la fecha del último archivo bueno.
        for script, fuente, carpeta, clave in _FUENTES_DESCARGA:
            try:
                _run(script)
            except subprocess.CalledProcessError:
                _warn_descarga(fuente, carpeta, clave)
        try:
            _descargar_madrid()
        except (OSError, ValueError, KeyError) as exc:
            _warn_madrid("PDF vigente", exc)
        try:
            _descargar_madrid_csv()
        except (OSError, ValueError, KeyError) as exc:
            _warn_madrid("catálogo", exc)
    _run("scripts/run_alicante.py")
    _run("scripts/run_baleares.py", "--year", "2027", "--if-present")
    _run("scripts/run_cantabria.py")
    _run("scripts/run_navarra.py")
    _run("scripts/run_madrid.py")
    _run("scripts/run_zaragoza.py")
    _run("-m", "backend.importer", "data/out")
    _run("-m", "backend.geocode", "--nuevas")
    _run("scripts/export_snapshot.py")
    _run("scripts/generar_paridad.py")  # casos del test de paridad app/API (misma base de datos)
    print(f"\nActualización completada ({date.today():%d/%m/%Y}).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
