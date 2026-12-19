"""Genera data/out/baleares_<año>.json y muestra un resumen por consola."""
from __future__ import annotations

import argparse
import json
import os
import sys
from datetime import date
from pathlib import Path
from tempfile import NamedTemporaryFile

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from ingesta.export import to_json
from ingesta.parsers.baleares import parse_dir

BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW_DIR = Path(BASE_DIR, "data", "raw", "baleares")
OUT_DIR = Path(BASE_DIR, "data", "out")


def run_calendar(year: int, *, if_present: bool = False) -> int:
    raw_dir = RAW_DIR / str(year)
    if if_present and (
        not raw_dir.is_dir() or not any(p.is_file() and p.suffix.lower() == ".pdf" for p in raw_dir.iterdir())
    ):
        return 0
    result = parse_dir(str(raw_dir), year=year)
    if not result.shifts or any(s.start.year != year for s in result.shifts):
        raise ValueError(f"No hay un calendario válido de Baleares para {year} en {raw_dir}")
    payload = to_json(result)

    out_path = OUT_DIR / f"baleares_{year}.json"
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    temporary = None
    try:
        with NamedTemporaryFile(mode="w", encoding="utf-8", dir=OUT_DIR, delete=False) as handle:
            temporary = Path(handle.name)
            json.dump(payload, handle, ensure_ascii=False, indent=2)
        temporary.replace(out_path)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)

    print(f"Farmacias: {len(result.pharmacies)}")
    print(f"Turnos:    {len(result.shifts)}")
    print(f"Warnings:  {len(result.warnings)}")
    print(f"Salida:    {out_path}")
    print()
    palma_day = date(year, 10, 18) if year == 2026 else min(s.start.date() for s in result.shifts)
    print(f"Turnos de Palma del {palma_day.isoformat()}:")
    palma = [
        shift
        for shift in result.shifts
        if shift.zone == "PALMA" and shift.start.date() == palma_day
    ]
    for shift in sorted(palma, key=lambda s: (s.start, s.kind)):
        pharmacy = result.pharmacies[shift.pharmacy_id]
        print(
            f"  [{shift.kind:8}] {shift.start.strftime('%H:%M')}-"
            f"{shift.end.strftime('%H:%M')}  {pharmacy.holder}  "
            f"({pharmacy.phone})"
        )
    print(f"  total: {len(palma)} turnos")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--year", type=int, default=2026)
    parser.add_argument("--if-present", action="store_true", help="Saltar si todavía no hay PDF para el año")
    args = parser.parse_args()
    return run_calendar(args.year, if_present=args.if_present)


if __name__ == "__main__":
    raise SystemExit(main())
