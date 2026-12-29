import csv
from datetime import datetime
import io
import re
from urllib.parse import urlparse

from ingesta.madrid_csv import locality_column

def years(day):
    if day.month == 12:
        return day.year, day.year + 1
    if day.month == 1:
        return day.year, day.year - 1
    return (day.year,)

def validate_csv(data, columns, year):
    rows = csv.reader(io.StringIO(data.decode("utf-8-sig")), delimiter=";", strict=True)
    header = next(rows, [])
    if header != columns and not (locality_column(columns) and locality_column(header)):
        raise ValueError("Madrid: cabecera CSV no reconocida")
    count = 0
    for row in rows:
        if not row:
            continue
        if len(row) != len(columns):
            raise ValueError(f"Madrid: fila irregular {rows.line_num}")
        raw = row[columns.index("Fecha")].strip()
        try:
            found = datetime.strptime(raw, "%d/%m/%Y").year
        except ValueError as exc:
            raise ValueError(f"Madrid: fecha no reconocida en fila {rows.line_num}") from exc
        if found != year:
            raise ValueError(f"Madrid: año distinto al anunciado en fila {rows.line_num}")
        count += 1
    if not count:
        raise ValueError("Madrid: CSV vacío")

def resources(catalogue, kind, year):
    """Selecciona solo descargas oficiales que identifican el ejercicio."""
    found = {}
    for item in catalogue:
        if (item.get("format") or "").upper() != kind:
            continue
        label = " ".join(str(item.get(k) or "") for k in ("name", "description", "url"))
        if not re.search(rf"(?<![0-9]){year}(?![0-9])", label):
            continue
        parsed = urlparse(item["url"])
        if parsed.scheme != "https" or parsed.hostname != "datos.madrid.es":
            raise ValueError("Recurso de Madrid fuera del portal municipal")
        found[item["url"]] = item
    return list(found.values())
