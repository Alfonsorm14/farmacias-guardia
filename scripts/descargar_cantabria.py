"""Descarga diaria de los calendarios de guardia de Cantabria (COF Cantabria).

Descarga `guardias.json` (y `telefonos.json` para teléfonos fijos de farmacia),
elimina nombres de titulares y teléfonos móviles sin verificar, corrige la
longitud de `polanco-suances-altamira`, y guarda la descarga saneada de forma
atómica en `data/raw/cantabria/farmacias_guardia_YYYYMMDD.json`.

Si la descarga o la validación fallan, devuelve código 1 sin sobrescribir el
último fichero bueno (el llamador `actualizar_todo.py` emite `::warning::`).
"""
from __future__ import annotations

import glob
import json
import os
import sys
import urllib.error
import urllib.request
from datetime import date, datetime, timezone

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from ingesta.parsers.cantabria import (  # noqa: E402
    DOWNLOAD_URL,
    PHONES_URL,
    sanitize_raw_payload,
)

BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW_DIR = os.path.join(BASE_DIR, "data", "raw", "cantabria")
USER_AGENT = "farmacias-guardia/0.1 (alfonsorivero.es@gmail.com)"


def _get_json(url: str, timeout: int = 60):
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def main() -> int:
    os.makedirs(RAW_DIR, exist_ok=True)
    out = os.path.join(RAW_DIR, f"farmacias_guardia_{date.today():%Y%m%d}.json")
    try:
        guardias_raw = _get_json(DOWNLOAD_URL)
    except (urllib.error.URLError, OSError, UnicodeDecodeError, json.JSONDecodeError) as exc:
        print(f"Cantabria: error al descargar {DOWNLOAD_URL}: {exc}", file=sys.stderr)
        return 1

    telefonos_raw = None
    try:
        telefonos_raw = _get_json(PHONES_URL, timeout=30)
    except (urllib.error.URLError, OSError, UnicodeDecodeError, json.JSONDecodeError) as exc:
        print(f"Cantabria: aviso al descargar {PHONES_URL}: {exc}", file=sys.stderr)

    try:
        sanitized = sanitize_raw_payload(guardias_raw, telefonos_raw)
    except ValueError as exc:
        print(f"Cantabria: respuesta inválida ({exc}); no se guarda.", file=sys.stderr)
        return 1

    payload = json.dumps(sanitized, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    tmp = out + ".tmp"
    with open(tmp, "wb") as fh:
        fh.write(payload)
    os.replace(tmp, out)

    # Al ser un fichero completo de 2 años (~2,5 MB), se sustituye el anterior una vez
    # confirmada la escritura atómica del nuevo para no inflar el historial del repositorio.
    for old in glob.glob(os.path.join(RAW_DIR, "farmacias_guardia_*.json")):
        if os.path.abspath(old) != os.path.abspath(out):
            try:
                os.remove(old)
            except OSError:
                pass

    descargado = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    print(
        f"Cantabria: {out} ({len(payload)} bytes, {len(sanitized['zones'])} zonas, "
        f"{descargado}, {DOWNLOAD_URL})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
