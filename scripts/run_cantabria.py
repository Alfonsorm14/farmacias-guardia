"""Genera data/out/cantabria_2026.json y data/out/cantabria_2027.json desde data/raw/cantabria/."""
from __future__ import annotations

import json
import os
import sys
from collections import Counter

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from ingesta.export import to_json  # noqa: E402
from ingesta.parsers.cantabria import latest_raw_file, parse_file  # noqa: E402

BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW_DIR = os.path.join(BASE_DIR, "data", "raw", "cantabria")
OUT_DIR = os.path.join(BASE_DIR, "data", "out")


def main() -> int:
    raw_file = latest_raw_file(RAW_DIR)
    if raw_file is None:
        print(f"Cantabria: no hay ficheros en {RAW_DIR}", file=sys.stderr)
        return 1
    os.makedirs(OUT_DIR, exist_ok=True)
    for year in (2026, 2027):
        result = parse_file(raw_file, year=year)
        if not result.shifts:
            continue
        out_path = os.path.join(OUT_DIR, f"cantabria_{year}.json")
        with open(out_path, "w", encoding="utf-8") as fh:
            json.dump(to_json(result), fh, ensure_ascii=False, indent=2)
        days = sorted({s.start.date() for s in result.shifts})
        print(f"--- Cantabria {year} ---")
        print(f"Farmacias: {len(result.pharmacies)}")
        print(f"Turnos:    {len(result.shifts)} {dict(Counter(s.kind for s in result.shifts))}")
        print(f"Días:      {days[0]} a {days[-1]}")
        print(f"Warnings:  {len(result.warnings)}")
        print(f"Salida:    {out_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
