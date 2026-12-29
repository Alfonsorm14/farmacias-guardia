"""Descarga la ventana diaria de guardias de Navarra (y, si se pide, la capa IDENA).

El conjunto de datos abiertos solo contiene unas dos semanas; conviene ejecutarlo
a diario (tarea programada) para acumular el histórico en data/raw/navarra/.

Uso:
    python scripts/descargar_navarra.py            # guardias de hoy
    python scripts/descargar_navarra.py --idena    # además, capa oficial de farmacias
"""
from __future__ import annotations

import argparse
import io
import json
import os
import sys
import urllib.error
import urllib.request
import zipfile
from datetime import date, datetime, timezone

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from ingesta.parsers.navarra import DOWNLOAD_URL, IDENA_URL  # noqa: E402

BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW_DIR = os.path.join(BASE_DIR, "data", "raw", "navarra")
USER_AGENT = "farmacias-guardia/0.1 (alfonsorivero.es@gmail.com)"


def _get(url: str) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=60) as resp:
        return resp.read()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--idena", action="store_true")
    args = parser.parse_args()
    os.makedirs(RAW_DIR, exist_ok=True)
    out = os.path.join(RAW_DIR, f"farmacias_guardia_{date.today():%Y%m%d}.json")
    try:
        data = _get(DOWNLOAD_URL)
    except (urllib.error.URLError, OSError) as exc:
        print(f"Navarra: error al descargar {DOWNLOAD_URL}: {exc}", file=sys.stderr)
        return 1
    try:
        parsed = json.loads(data.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        parsed = None
    if not isinstance(parsed, dict) or not isinstance(parsed.get("records"), list) or not parsed["records"]:
        print("La respuesta no es el JSON esperado o no contiene registros; no se guarda.", file=sys.stderr)
        return 1
    tmp = out + ".tmp"
    with open(tmp, "wb") as fh:
        fh.write(data)
    os.replace(tmp, out)
    descargado = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    print(f"Guardias: {out} ({len(data)} bytes, {len(parsed['records'])} registros, {descargado}, {DOWNLOAD_URL})")
    if args.idena:
        target = os.path.join(RAW_DIR, "idena")
        os.makedirs(target, exist_ok=True)
        try:
            idena_data = _get(IDENA_URL)
        except (urllib.error.URLError, OSError) as exc:
            print(f"IDENA: error al descargar {IDENA_URL}: {exc}", file=sys.stderr)
            return 1
        with zipfile.ZipFile(io.BytesIO(idena_data)) as zf:
            for name in zf.namelist():
                if name.startswith("DOTACI_Sym_Farmacias.") and not name.endswith(".zip"):
                    zf.extract(name, target)
        print(f"IDENA: {target}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
