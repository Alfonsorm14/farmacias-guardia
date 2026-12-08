"""Genera data/out/alicante_YYYY.json y muestra un resumen por consola.

Alicante publica el año completo en un .xlsx: la descarga la hace el COF
cada año, no se requiere descarga diaria.
"""
from __future__ import annotations

import json
import os
import re
import sys
from datetime import date

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from ingesta.export import to_json
from ingesta.parsers.alicante import parse_dir

BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW_DIR = os.path.join(BASE_DIR, "data", "raw", "alicante")

_FILE_RE = re.compile(r"guardias(\d{4})\.xlsx$", re.I)


def main() -> int:
    # Detectar los años disponibles en data/raw/alicante/.
    years: set[int] = set()
    for f in os.listdir(RAW_DIR):
        m = _FILE_RE.search(f)
        if m:
            years.add(int(m.group(1)))
    if not years:
        print("Alicante: no hay ficheros .xlsx en data/raw/alicante/")
        return 0

    for year in sorted(years):
        result = parse_dir(RAW_DIR)
        # Filtrar solo los turnos del año en cuestión.
        shifts_year = [s for s in result.shifts if s.start.year == year]
        pids_year = {s.pharmacy_id for s in shifts_year}
        from ingesta.model import ParseResult
        result_year = ParseResult(
            source=result.source,
            pharmacies={pid: ph for pid, ph in result.pharmacies.items() if pid in pids_year},
            shifts=shifts_year,
            warnings=result.warnings,
        )

        payload = to_json(result_year)
        out_path = os.path.join(BASE_DIR, "data", "out", f"alicante_{year}.json")
        os.makedirs(os.path.dirname(out_path), exist_ok=True)
        with open(out_path, "w", encoding="utf-8") as handle:
            json.dump(payload, handle, ensure_ascii=False, indent=2)

        print(f"--- Alicante {year} ---")
        print(f"Farmacias: {len(result_year.pharmacies)}")
        print(f"Turnos:    {len(result_year.shifts)}")
        print(f"Warnings:  {len(result_year.warnings)}")
        print(f"Salida:    {out_path}")
        print()

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
