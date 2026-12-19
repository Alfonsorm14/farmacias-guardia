"""Genera data/out/castellon_YYYY.json a partir de los PDF de cada mes."""
from __future__ import annotations

import json
import sys
from dataclasses import replace
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(BASE_DIR))

from ingesta.export import to_json
from ingesta.model import ParseResult
from ingesta.parsers.castellon import parse_dir

RAW_DIR = BASE_DIR / "data" / "raw" / "castellon"
OUT_DIR = BASE_DIR / "data" / "out"


def main() -> int:
    months = [parse_dir(path) for path in sorted(RAW_DIR.glob("????-??")) if path.is_dir()]
    if not months:
        print("Castellón: no hay directorios mensuales en data/raw/castellon/")
        return 0

    pharmacies = {pid: pharmacy for month in months for pid, pharmacy in month.pharmacies.items()}
    shifts = {
        (shift.pharmacy_id, shift.start, shift.zone): shift
        for month in months
        for shift in month.shifts
    }
    warnings = [warning for month in months for warning in month.warnings]
    for warning in warnings:
        print(f"Aviso: {warning}")
    if not shifts:
        print("Castellón: no se encontraron turnos")
        return 1

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    for year in sorted({shift.start.year for shift in shifts.values()}):
        # El importador admite «24h» para las guardias rurales de un día completo.
        year_shifts = [
            replace(shift, kind="24h") if shift.kind == "guardia" else shift
            for shift in shifts.values()
            if shift.start.year == year
        ]
        year_pharmacies = {shift.pharmacy_id: pharmacies[shift.pharmacy_id] for shift in year_shifts}
        result = ParseResult(months[0].source, year_pharmacies, year_shifts, warnings)
        out_path = OUT_DIR / f"castellon_{year}.json"
        with out_path.open("w", encoding="utf-8") as handle:
            json.dump(to_json(result), handle, ensure_ascii=False, indent=2)

        print(f"--- Castellón {year} ---")
        print(f"Farmacias: {len(year_pharmacies)}")
        print(f"Turnos:    {len(year_shifts)}")
        print(f"Warnings:  {len(warnings)}")
        print(f"Salida:    {out_path}")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
