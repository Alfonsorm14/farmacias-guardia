"""Audita los dos calendarios oficiales de Ceuta de 2026.

Uso: python -m ingesta.parsers.ceuta ANUAL.pdf MENSUAL.pdf
La comparación se ejecuta antes de exportar. Los PDF se leen desde las rutas
que facilite el operador y se conservan fuera del repositorio.
"""
from __future__ import annotations

import argparse
import json
import re
from collections import defaultdict
from dataclasses import dataclass
from datetime import date, datetime, timedelta, time
from pathlib import Path

from ingesta.common import TZ, normalize, pdf_to_text
from ingesta.export import to_json
from ingesta.model import DutyShift, ParseResult, Pharmacy, SourceInfo

FIRST = date(2026, 1, 1)
END = date(2027, 1, 1)
MONTHLY_FIRST = date(2026, 1, 31)
MONTHLY_END = date(2026, 12, 7)
PUBLISHER = "Ciudad Autónoma de Ceuta, Consejería de Sanidad y Servicios Sociales"
ZONES = ("Centro ciudad", "Campo exterior", "Ceuta")
SHORT_DAY = r"(?:lu|ma|mi|ju|vi|s[áa]|do),\s*"
LONG_DAY = r"(?:lunes|martes|mi[ée]rcoles|jueves|viernes|s[áa]bado|domingo)"
ANNUAL = re.compile(SHORT_DAY + r"(\d{2}/\d{2}/2026)\s+[LMXJVSD]\s+(.*)")
NUMBER_AND_NAME = re.compile(r"(?<!\S)(\d{1,2})\s+([^\d]+?)(?=\s+\d{1,2}\s|\s*$)")
MONTHLY = re.compile(SHORT_DAY + r"(\d{2}/\d{2}/26)\s+(.*)")
DETAIL = re.compile(r"(?<!\w)" + LONG_DAY + r"\s{2,}(.*)")
DETAIL_DATE = re.compile(r"^\s*\.?\s*(\d{2}/\d{2}/26)\b(.*)")
COLUMN = re.compile(r"\S+(?: \S+)*")


@dataclass(frozen=True)
class Audit:
    annual: dict[date, tuple[str, ...]]
    pharmacies: dict[str, Pharmacy]
    differences: tuple[str, ...]
    monthly_days: int
    address_warnings: tuple[str, ...]


def dates(start: date, end: date) -> set[date]:
    return {start + timedelta(days=offset) for offset in range((end - start).days)}


def _key(name: str) -> str:
    return " ".join(re.findall(r"[A-Z]+", normalize(name)))


def _monthly_code(name: str, ids: dict[str, str]) -> str:
    observed = _key(name)
    if observed in ids:
        return ids[observed]
    # El cuadrante puede añadir un sufijo o recortar la primera letra de una
    # denominación larga. Exigimos un único nombre completo del calendario.
    candidates = [code for key, code in ids.items()
                  if observed.startswith(key + " ")
                  or (len(key.split()) >= 2 and observed.startswith(key[1:] + " "))]
    if len(candidates) != 1:
        raise ValueError(f"Nombre del cuadrante sin correspondencia única: {name}")
    return candidates[0]


def _annual_rows(text: str) -> tuple[dict[date, tuple[str, ...]], dict[str, str]]:
    rows = {}
    holders = {}
    ids = {}
    for line in text.splitlines():
        match = ANNUAL.search(line)
        if not match:
            continue
        day = datetime.strptime(match[1], "%d/%m/%Y").date()
        assignments = NUMBER_AND_NAME.findall(match[2])
        if len(assignments) != 3 or day in rows:
            raise ValueError(f"{day}: fila anual incompleta o repetida")
        for code, name in assignments:
            if code in holders and _key(holders[code]) != _key(name):
                raise ValueError(f"{day}: el código {code} identifica varias farmacias")
            key = _key(name)
            if key in ids and ids[key] != code:
                raise ValueError(f"{day}: el nombre {name} identifica varios códigos")
            holders[code] = name
            ids[key] = code
        rows[day] = tuple(code for code, _ in assignments)
    if rows.keys() != dates(FIRST, END):
        raise ValueError("El calendario anual debe contener exactamente los 365 días de 2026")
    return rows, holders


def _address_columns(line: str, offset: int, centers: tuple[float, ...]) -> list[str]:
    parts = [[] for _ in centers]
    for match in COLUMN.finditer(line.rstrip()):
        if match[0] == ".":
            continue
        center = offset + (match.start() + match.end()) / 2
        column = min(range(len(centers)), key=lambda index: abs(centers[index] - center))
        parts[column].append(match[0])
    return [" ".join(part) for part in parts]


def _monthly_rows(text: str, ids: dict[str, str]):
    rows = defaultdict(list)
    addresses = defaultdict(set)
    for page, content in enumerate(text.split("\f"), 1):
        header = next((line for line in content.splitlines()
                       if "DIURNA CENTRO" in line and "DIURNA BARRIADAS" in line), None)
        if header is None:
            continue
        headings = ("DIURNA CENTRO CIUDAD", "DIURNA BARRIADAS", "NOCTURNA")
        centers = tuple(header.index(title) + len(title) / 2 for title in headings)
        left = max(0, header.index("FECHA") - 10)
        right = header.index("NOCTURNA") + 36
        pending = None
        address_lines = []
        for line in content.splitlines():
            line = line[left:right]
            match = MONTHLY.search(line)
            if match:
                day = datetime.strptime(match[1], "%d/%m/%y").date()
                codes = tuple(_monthly_code(name, ids) for name in re.split(r" {2,}", match[2].strip()))
                rows[day].append((page, codes))
                continue

            detail = DETAIL.search(line)
            if detail and detail[1].strip(" ."):
                pending = tuple(_monthly_code(name, ids) for name in re.split(r" {2,}", detail[1].strip()))
                address_lines = []
                continue

            if pending is None:
                continue
            match = DETAIL_DATE.match(line)
            if not match:
                if line.strip(" ."):
                    address_lines.append(_address_columns(line, left, centers))
                continue

            day = datetime.strptime(match[1], "%d/%m/%y").date()
            rows[day].append((page, pending))
            if len(pending) != len(centers):
                raise ValueError(f"{day}: cuadrante con un número inesperado de columnas")
            continuation = _address_columns(match[2], left + match.start(2), centers)
            for code, fragments in zip(pending, zip(*address_lines, continuation, strict=True)):
                address = " ".join(fragment for fragment in fragments if fragment)
                address = re.sub(r"\s+", " ", address).strip()
                address = re.sub(r"(?<=\d)-\s+(?=[A-Z]\b)", "-", address)
                address = re.sub(r"^c/\.\s*", "Calle ", address, flags=re.IGNORECASE)
                if address:
                    addresses[code].add(address)
            pending = None
    if rows.keys() != dates(MONTHLY_FIRST, MONTHLY_END):
        raise ValueError("El cuadrante mensual debe cubrir cada día del 31/01 al 06/12 de 2026")
    return rows, addresses


def audit_text(annual_text: str, monthly_text: str) -> Audit:
    annual, holders = _annual_rows(annual_text)
    ids = {_key(name): code for code, name in holders.items()}
    monthly, addresses = _monthly_rows(monthly_text, ids)
    differences = []
    for day, entries in sorted(monthly.items()):
        for slot, expected in enumerate(annual[day]):
            variants = defaultdict(set)
            for page, codes in entries:
                if len(codes) != 3:
                    raise ValueError(f"{day}: cuadrante con un número inesperado de columnas")
                if codes[slot] != expected:
                    variants[codes[slot]].add(page)
            for code, pages in sorted(variants.items()):
                pages_display = ", ".join(map(str, sorted(pages)))
                differences.append(
                    f"{day} · {ZONES[slot]} · anual: {holders[expected]} · "
                    f"mensual: {holders[code]} (páginas {pages_display})"
                )

    pharmacies = {}
    warnings = []
    for code, name in sorted(holders.items()):
        observed = addresses.get(code, set())
        # Una línea cortada se puede descartar si el mismo cuadrante contiene
        # la dirección completa. Las variantes incompatibles siguen pendientes.
        known = {value for value in observed
                 if not any(other.startswith(value + ' ') for other in observed)}
        if len(known) != 1:
            warnings.append(f"Farmacia {code}: {len(known)} direcciones distintas en los cuadrantes")
        address = next(iter(known)) if len(known) == 1 else ""
        pharmacy_id = f"ceuta-{code}"
        pharmacies[code] = Pharmacy(pharmacy_id, "18", name, address, "Ceuta", None, None, None)
    return Audit(annual, pharmacies, tuple(differences), len(monthly), tuple(warnings))


def audit_pdfs(annual_path: Path, monthly_path: Path) -> Audit:
    annual_text = pdf_to_text(str(annual_path))
    monthly_text = pdf_to_text(str(monthly_path))
    if not annual_text or not monthly_text:
        raise ValueError("No se pudo extraer texto de los dos PDF oficiales")
    return audit_text(annual_text, monthly_text)


def build_result(audit: Audit, festive_days: set[date], updated_at: datetime) -> ParseResult:
    if audit.differences:
        raise ValueError("La exportación requiere resolver las discrepancias del calendario")
    if not festive_days <= audit.annual.keys() or updated_at.tzinfo is None:
        raise ValueError("Fechas festivas ajenas a 2026 o fecha de actualización sin zona horaria")
    if any(day.weekday() == 6 and day not in festive_days for day in audit.annual):
        raise ValueError("La lista de festivos verificados no incluye todos los domingos de 2026")
    source = SourceInfo(
        "Ceuta", PUBLISHER, "https://www.ceuta.es/",
        "Uso autorizado por Decreto de 30/11/2026, expediente 70707/2026", updated_at,
    )
    shifts = []
    for day, codes in sorted(audit.annual.items()):
        opening = datetime.combine(day, time(10 if day in festive_days else 9), TZ)
        evening = datetime.combine(day, time(23), TZ)
        morning = datetime.combine(day + timedelta(days=1), time(10), TZ)
        for code, zone in zip(codes[:2], ZONES[:2], strict=True):
            shifts.append(DutyShift(audit.pharmacies[code].id, zone, opening, evening,
                                    "diurna", "Guardia diurna"))
        shifts.append(DutyShift(audit.pharmacies[codes[2]].id, ZONES[2], evening, morning,
                                "nocturna", "Guardia nocturna"))
    return ParseResult(source, {p.id: p for p in audit.pharmacies.values()},
                       shifts, list(audit.address_warnings))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("annual", type=Path)
    parser.add_argument("monthly", type=Path)
    parser.add_argument("--salida", type=Path, help="Escribe el JSON local fuera de los datos activos")
    parser.add_argument("--festivos", type=Path, help="Lista JSON completa de días con horario festivo (ISO)")
    parser.add_argument("--actualizado", type=datetime.fromisoformat, help="Fecha ISO con zona horaria")
    args = parser.parse_args()
    if args.salida and (not args.festivos or not args.actualizado):
        parser.error("--salida requiere --festivos y --actualizado")
    try:
        audit = audit_pdfs(args.annual, args.monthly)
        assignments = sum(map(len, audit.annual.values()))
        print(f"Anual: {len(audit.annual)} días, {assignments} asignaciones.")
        print(f"Mensual: {audit.monthly_days} días. Discrepancias: {len(audit.differences)}.")
        for note in (*audit.differences, *audit.address_warnings):
            print(note)
        if args.salida:
            days = {date.fromisoformat(value) for value in json.loads(args.festivos.read_text("utf-8"))}
            result = build_result(audit, days, args.actualizado)
            with args.salida.open("x", encoding="utf-8") as output:
                json.dump(to_json(result), output, ensure_ascii=False, indent=2)
                output.write("\n")
    except (OSError, ValueError, KeyError) as error:
        parser.exit(1, f"Ceuta: {error}\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
