"""Muestra histórica fija compartida con Flutter; nunca se usa para publicar datos."""
import json
from datetime import datetime, timezone
from pathlib import Path

from backend.models import Pharmacy

FIXTURES = Path(__file__).resolve().parents[2] / "tests" / "fixtures"
SAMPLE = FIXTURES / "guardias_sample.json"
REGIONS = {"COF-ALICANTE": "03", "IB-CAIB-2026": "04", "MAD-AYTO-DATOSABIERTOS": "13",
           "MU-BORM-2026": "14", "NA-DATOSABIERTOS": "15", "ZGZ-AYTO": "02"}
KINDS = {"d": "diurna", "n": "nocturna", "c": "24h", "l": "localizada", "r": "refuerzo"}


def source_data(source_id, year=None):
    sample = json.loads(SAMPLE.read_text(encoding="utf-8"))
    source_index, source = next((i, s) for i, s in enumerate(sample["sources"]) if s[0] == source_id)
    def iso(minutes):
        return datetime.fromtimestamp(minutes * 60, timezone.utc).isoformat()
    shifts = [dict(pharmacy_id=sample["pharmacies"][p][0], zone=sample["zones"][z],
                   start=iso(start), end=iso(end), kind=KINDS[kind], raw_label="Muestra histórica fija",
                   times_exact=bool(exact))
              for p, z, start, end, kind, exact in sample["shifts"]
              if sample["pharmacies"][p][9] == source_index
              and (year is None or datetime.fromtimestamp(start * 60, timezone.utc).year == year)]
    ids = {s["pharmacy_id"] for s in shifts}
    pharmacies = [dict(id=p[0], region=REGIONS[source_id], holder=p[1], address=p[2], locality=p[3],
                       phone=p[4], duty_phone=p[5], postal_code=None,
                       zones=sorted({s["zone"] for s in shifts if s["pharmacy_id"] == p[0]}))
                  for p in sample["pharmacies"] if p[0] in ids]
    return {"source": dict(source_id=source_id, publisher=source[1], url=source[2], license=source[3],
                           retrieved_at=source[4].replace(" ", "T") + "+00:00"),
            "pharmacies": pharmacies, "shifts": shifts}


def write_sources(folder):
    folder.mkdir(parents=True, exist_ok=True)
    for source_id in REGIONS:
        (folder / f"{source_id}.json").write_text(json.dumps(source_data(source_id)), encoding="utf-8")
    return folder


def apply_coordinates(factory):
    """Coordenadas congeladas; no se consulta data/geo ni servicios externos."""
    sample = json.loads(SAMPLE.read_text(encoding="utf-8"))
    with factory.begin() as session:
        for p in sample["pharmacies"]:
            pharmacy = session.get(Pharmacy, p[0])
            if pharmacy is not None:
                pharmacy.lat, pharmacy.lon, pharmacy.geo_precision = p[6:9]
                pharmacy.geo_source = "test_fixture" if p[6] is not None else None
