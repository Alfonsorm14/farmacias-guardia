"""Parser de los PDF de guardias remitidos por el COF de Castellón."""
from __future__ import annotations

import re
from datetime import date, datetime, time, timedelta
from hashlib import sha1
from pathlib import Path

from ingesta.common import TZ, normalize, pdf_to_text
from ingesta.model import DutyShift, ParseResult, Pharmacy, SourceInfo

REGION = "10"
SOURCE_ID = "COF-CASTELLON"
PUBLISHER = "Ilustre Colegio Oficial de Farmacéuticos de Castellón"
URL = "https://www.cofcastellon.org"
LICENSE = "Remitido por el COF Castellón por correo electrónico"

_MONTHS = {
    name: month
    for month, name in enumerate(
        "ENERO FEBRERO MARZO ABRIL MAYO JUNIO JULIO AGOSTO SEPTIEMBRE "
        "OCTUBRE NOVIEMBRE DICIEMBRE".split(),
        start=1,
    )
}
# En el PDF de la capital, la cabecera extraída termina en «DICIEMB».
_MONTHS["DICIEMB"] = 12
_URBAN_PERIOD = re.compile(r"DURANTE EL MES DE ([A-Z]+) DE (\d{4})\b")
_RURAL_PERIOD = re.compile(r"DESDE EL \d{2}/\d{2}/(\d{2}|\d{4})\b")
_RURAL_ZONE = re.compile(r"FARMACIA DE (.+?) QUE PRESTARAN\b")
_RURAL_ROW = re.compile(r"^\s*(?:(\d{2})/(\d{2})\s+|(?=De\s))(.+)", re.I)
_RURAL_CONTINUATION = re.compile(r"^\s*((?:día )?siguiente)\b(.*)", re.I)
_RURAL_HOURS = {
    "DE 9 A 9 DEL DIA SIGUIENTE": time(9),
    "DE 9:30 A 9:30 DEL DIA SIGUIENTE": time(9, 30),
    "DE 10 A 10 DEL DIA SIGUIENTE": time(10),
}
_PHONE_AT_END = re.compile(r"(?:^|\s)(\d{9})$")
_CAPITAL_GROUP = re.compile(
    r"^\s*(\d{1,2})\s+\d+\s*[AB]\s+(\d+[AB] CASTELL[OÓ]N\s*-\s*(.+?))\s*$",
    re.I,
)
_CAPITAL_HOURS = {
    "24H": (time(9), "24h", False),
    "9 - 22:00 H.": (time(22), "diurna", True),
}
_CAPITAL_ROW = re.compile(r"^\s+(\S.*?) {2,}(\S.*)$")
_GRAO_HOURS = re.compile(r"\bde 9 a 23['’]30h\.", re.I)
_GRAO_ROW = re.compile(r"^\s*(\d{1,2}) {2,}(.+?) {2,}(\S.*)$")
_PAGE_FOOTER = re.compile(r"PAGINA \d+ DE \d+")


def _add_shift(
    result: ParseResult,
    holder: str,
    address: str,
    locality: str,
    phone: str | None,
    zone: str,
    start: datetime,
    end: datetime,
    kind: str,
    label: str,
    exact: bool,
) -> None:
    holder = " ".join(holder.split())
    address = " ".join(address.split())
    key = normalize(f"{holder}|{address}")
    pharmacy_id = f"CST:{sha1(key.encode('utf-8')).hexdigest()[:10]}"
    previous = result.pharmacies.get(pharmacy_id)
    if previous is None or (previous.phone is None and phone is not None):
        result.pharmacies[pharmacy_id] = Pharmacy(
            pharmacy_id, REGION, holder, address, locality, None, phone, phone,
        )
    result.shifts.append(DutyShift(pharmacy_id, zone, start, end, kind, label, exact))


def _parse_rural(text: str, heading: str, filename: str, result: ParseResult) -> None:
    period = _RURAL_PERIOD.search(heading)
    zone = _RURAL_ZONE.search(heading)
    if period is None or zone is None:
        result.warnings.append(f"{filename}: cabecera rural incompleta")
        return

    year = int(period[1]) + (2000 if len(period[1]) == 2 else 0)
    current_day = None
    for page_number, page in enumerate(text.split("\f"), start=1):
        lines = page.splitlines()
        for index, line in enumerate(lines):
            row = _RURAL_ROW.match(line)
            if row is None:
                continue
            location = f"{filename}, página {page_number}, línea {index + 1}"
            if row[1] is not None:
                try:
                    current_day = date(year, int(row[2]), int(row[1]))
                except ValueError:
                    current_day = None
            if current_day is None:
                result.warnings.append(f"{location}: fecha de guardia inválida")
                continue

            # Los espacios de separación sobreviven a la maquetación centrada.
            columns = re.split(r" {2,}", row[3].strip())
            if len(columns) != 3:
                result.warnings.append(f"{location}: columnas rurales no reconocidas")
                continue
            label, address_with_locality, holder = columns
            if index + 1 < len(lines):
                continuation = _RURAL_CONTINUATION.match(lines[index + 1])
                if continuation is not None:
                    label = f"{label} {continuation[1]}"
                    address_with_locality = f"{address_with_locality} {continuation[2].strip()}"

            starts_at = _RURAL_HOURS.get(normalize(label))
            if starts_at is None:
                result.warnings.append(f"{location}: horario rural no reconocido: {label}")
                continue

            address_with_locality = address_with_locality.strip()
            phone_match = _PHONE_AT_END.search(address_with_locality)
            phone = phone_match[1] if phone_match is not None else None
            if phone_match is not None:
                address_with_locality = address_with_locality[:phone_match.start()]
            address, separator, locality = address_with_locality.rpartition(" - ")
            if not separator or not address.strip() or not locality.strip():
                result.warnings.append(f"{location}: localidad no reconocida")
                continue

            start = datetime.combine(current_day, starts_at, TZ)
            _add_shift(
                result, holder, address, " ".join(locality.split()), phone, zone[1],
                start, start + timedelta(days=1), "guardia", label, True,
            )


def _urban_address(lines: list[str], index: int, column: int) -> str:
    parts = [lines[index][column:]]
    for next_index in range(index + 1, len(lines)):
        line = lines[next_index]
        if not line.strip() or line[:column].strip() or _PAGE_FOOTER.fullmatch(normalize(line)):
            break
        parts.append(line[column:].strip())
    return " ".join(parts)


def _parse_capital(
    text: str, year: int, month: int, filename: str, result: ParseResult,
) -> None:
    for page_number, page in enumerate(text.split("\f"), start=1):
        lines = page.splitlines()
        start = None
        for index, line in enumerate(lines):
            group = _CAPITAL_GROUP.match(line)
            if group is not None:
                start = None
                label = group[2]
                hours = _CAPITAL_HOURS.get(normalize(group[3]))
                location = f"{filename}, página {page_number}, línea {index + 1}"
                if hours is None:
                    result.warnings.append(f"{location}: horario de la capital no reconocido: {label}")
                    continue
                try:
                    current_day = date(year, month, int(group[1]))
                except ValueError:
                    result.warnings.append(f"{location}: fecha de guardia inválida")
                    continue
                ends_at, kind, exact = hours
                start = datetime.combine(current_day, time(9), TZ)
                end = datetime.combine(current_day, ends_at, TZ)
                if end <= start:
                    end += timedelta(days=1)
                continue

            row = _CAPITAL_ROW.match(line)
            if start is not None and row is not None:
                _add_shift(
                    result, row[1], _urban_address(lines, index, row.start(2)),
                    "CASTELLÓN DE LA PLANA", None, "CASTELLON CAPITAL",
                    start, end, kind, label, exact,
                )


def _parse_grao(text: str, year: int, month: int, filename: str, result: ParseResult) -> None:
    hours = _GRAO_HOURS.search(text)
    if hours is None:
        result.warnings.append(f"{filename}: horario del Grao no reconocido")
        return

    for page_number, page in enumerate(text.split("\f"), start=1):
        lines = page.splitlines()
        for index, line in enumerate(lines):
            row = _GRAO_ROW.match(line)
            if row is None:
                continue
            try:
                current_day = date(year, month, int(row[1]))
            except ValueError:
                result.warnings.append(
                    f"{filename}, página {page_number}, línea {index + 1}: fecha de guardia inválida"
                )
                continue

            _add_shift(
                result, row[2], _urban_address(lines, index, row.start(3)),
                "GRAO DE CASTELLÓN", None, "GRAO DE CASTELLON",
                datetime.combine(current_day, time(9), TZ),
                datetime.combine(current_day, time(23, 30), TZ), "diurna", hours[0], True,
            )


def parse_dir(path: Path) -> ParseResult:
    """Lee los PDF de un directorio y deduplica los turnos por farmacia, inicio y zona."""
    source = SourceInfo(SOURCE_ID, PUBLISHER, URL, LICENSE, datetime.now(TZ))
    result = ParseResult(source, {}, [], [])
    for pdf in sorted(path.glob("*.pdf")):
        text = pdf_to_text(str(pdf)) or ""
        heading = normalize(text.split("\f", 1)[0])
        if "CASTELLON CAPITAL" in heading or "GRAO DE CASTELL" in heading:
            period = _URBAN_PERIOD.search(heading)
            if period is None or period[1] not in _MONTHS:
                result.warnings.append(f"{pdf.name}: mes o año de guardia no reconocido")
                continue
            parse = _parse_capital if "CASTELLON CAPITAL" in heading else _parse_grao
            parse(text, int(period[2]), _MONTHS[period[1]], pdf.name, result)
        elif "DIA/MES" in heading and "HORARIO" in heading:
            _parse_rural(text, heading, pdf.name, result)
        else:
            result.warnings.append(f"{pdf.name}: formato de PDF no reconocido")

    unique_shifts = {(s.pharmacy_id, s.start, s.zone): s for s in result.shifts}
    result.shifts = sorted(unique_shifts.values(), key=lambda s: (s.start, s.zone, s.pharmacy_id))
    return result
