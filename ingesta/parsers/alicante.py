"""Parser de la provincia de Alicante (COF Alicante).

Fuente: https://www.cofalicante.com/ficheros/farmaciasguardia/guardias{año}.xlsx
Fichero Excel con todas las guardias del año completo. Hoja «Guardias» con
columnas: FECHA, ZONA, NOMBRE ZONA, TURNO, Nº FARMACIA, NOMBRE FARMACIA,
DIRECCIÓN, MUNICIPIO, HORARIO.

Los ficheros se descargan en data/raw/alicante/ y el parser los une.

Uso:
    from ingesta.parsers.alicante import parse_dir
    result = parse_dir("data/raw/alicante")
"""
from __future__ import annotations

import glob
import os
import re
from datetime import datetime, time, timedelta

from openpyxl import load_workbook

from ingesta.common import TZ, digits_only
from ingesta.model import DutyShift, ParseResult, Pharmacy, SourceInfo

REGION = "10"  # Comunitat Valenciana
SOURCE_ID = "COF-ALICANTE"
PUBLISHER = "Colegio Oficial de Farmacéuticos de Alicante"
URL = "https://www.cofalicante.com/"
LICENSE = (
    "Turnos publicados por el Colegio Oficial de Farmacéuticos de Alicante en su web. "
    "Autorización de reutilización solicitada"
)
DOWNLOAD_URL = "https://www.cofalicante.com/ficheros/farmaciasguardia/guardias{year}.xlsx"

_FILE_RE = re.compile(r"guardias(\d{4})\.xlsx$", re.I)
# Formato: "De 9:00 a 9:00", "De 9:30 a 21:30", etc.
_HOURS_RE = re.compile(
    r"[Dd]e\s+(\d{1,2}):(\d{2})\s+a\s+(\d{1,2}):(\d{2})",
)


def _times(
    day, horario: str,
) -> tuple[datetime, datetime, str, bool]:
    """Extrae inicio, fin, tipo de guardia y si las horas son exactas."""
    match = _HOURS_RE.search(horario or "")
    if not match:
        # Sin horario reconocible: día completo, marcado como no exacto.
        start = datetime.combine(day, time(0), TZ)
        return start, start + timedelta(days=1), "24h", False
    h1, m1 = int(match.group(1)), int(match.group(2))
    h2, m2 = int(match.group(3)), int(match.group(4))
    if h1 > 23 or h2 > 24 or m1 > 59 or m2 > 59:
        raise ValueError(f"Horario fuera de rango: {horario}")
    start = datetime.combine(day, time(h1, m1), TZ)
    # Si la hora de fin es igual o menor que la de inicio, cruza medianoche.
    next_day = h2 == 24 or (h2, m2) <= (h1, m1)
    end = datetime.combine(
        day + timedelta(days=1 if next_day else 0),
        time(h2 % 24, m2),
        TZ,
    )
    if next_day and (h1, m1) == (h2, m2):
        kind = "24h"
    elif next_day:
        kind = "nocturna"
    else:
        kind = "diurna"
    return start, end, kind, True


def _parse_workbook(path: str) -> tuple[
    dict[str, Pharmacy], list[DutyShift], list[str],
]:
    """Lee un fichero .xlsx y devuelve farmacias, turnos y avisos."""
    pharmacies: dict[str, Pharmacy] = {}
    shifts: list[DutyShift] = []
    warnings: list[str] = []
    fname = os.path.basename(path)

    wb = load_workbook(path, read_only=True, data_only=True)
    # Buscar la hoja de guardias (puede variar el nombre).
    sheet_name = None
    for name in wb.sheetnames:
        if name.lower().startswith("guardia"):
            sheet_name = name
            break
    if sheet_name is None:
        sheet_name = wb.sheetnames[0]
        warnings.append(f"{fname}: HOJA_GUARDIAS_NO_ENCONTRADA, usando «{sheet_name}»")
    ws = wb[sheet_name]

    # Detectar posición de las columnas por nombre de cabecera.
    header_map: dict[str, int] = {}
    first_row = next(ws.iter_rows(min_row=1, max_row=1, values_only=False), None)
    if first_row is None:
        warnings.append(f"{fname}: FICHERO_VACIO")
        wb.close()
        return pharmacies, shifts, warnings
    for cell in first_row:
        val = str(cell.value or "").strip().upper()
        header_map[val] = cell.column - 1  # índice 0

    # Mapeo flexible de columnas esperadas.
    col_fecha = header_map.get("FECHA")
    col_zona = header_map.get("ZONA")
    col_nombre_zona = header_map.get("NOMBRE ZONA")
    col_turno = header_map.get("TURNO")
    col_num_farmacia = header_map.get("Nº FARMACIA", header_map.get("N FARMACIA",
                        header_map.get("NUM FARMACIA", header_map.get("NUMERO FARMACIA"))))
    col_nombre = header_map.get("NOMBRE FARMACIA")
    col_dir = header_map.get("DIRECCIÓN", header_map.get("DIRECCION"))
    col_municipio = header_map.get("MUNICIPIO")
    col_horario = header_map.get("HORARIO")

    if col_fecha is None or col_nombre is None:
        warnings.append(f"{fname}: COLUMNAS_REQUERIDAS_NO_ENCONTRADAS (FECHA, NOMBRE FARMACIA)")
        wb.close()
        return pharmacies, shifts, warnings

    for row in ws.iter_rows(min_row=2, values_only=True):
        # Leer campos con protección contra índices fuera de rango.
        def cell(col_idx):
            if col_idx is None or col_idx >= len(row):
                return None
            return row[col_idx]

        fecha_val = cell(col_fecha)
        if fecha_val is None:
            continue
        # Puede llegar como datetime o como cadena.
        if isinstance(fecha_val, datetime):
            day = fecha_val.date()
        elif isinstance(fecha_val, str):
            try:
                day = datetime.strptime(fecha_val.strip(), "%Y-%m-%d").date()
            except ValueError:
                try:
                    day = datetime.strptime(fecha_val.strip(), "%d/%m/%Y").date()
                except ValueError:
                    warnings.append(f"{fname}: FECHA_INVALIDA: {fecha_val}")
                    continue
        else:
            # Puede ser un date directamente.
            try:
                day = fecha_val  # type: ignore[assignment]
            except Exception:
                warnings.append(f"{fname}: FECHA_INVALIDA: {fecha_val}")
                continue

        zona_code = str(cell(col_zona) or "").strip()
        zona_name = str(cell(col_nombre_zona) or "").strip()
        turno = str(cell(col_turno) or "").strip()
        num_farmacia = str(cell(col_num_farmacia) or "").strip()
        nombre = str(cell(col_nombre) or "").strip()
        direccion = str(cell(col_dir) or "").strip()
        municipio = str(cell(col_municipio) or "").strip()
        horario = str(cell(col_horario) or "").strip()

        if not nombre:
            continue

        # ID de farmacia: código numérico del COF si existe, si no, generado.
        num_clean = digits_only(num_farmacia)
        pid = f"ALC:{num_clean}" if num_clean else f"ALC:{zona_code}-{nombre[:20]}"

        pharmacies[pid] = Pharmacy(
            id=pid,
            region=REGION,
            holder=nombre,
            address=direccion,
            locality=municipio or None,
            postal_code=None,
            phone=None,
            duty_phone=None,
        )

        try:
            start, end, kind, exact = _times(day, horario)
        except ValueError:
            warnings.append(f"{fname}: HORARIO_INVALIDO {pid}: {horario}")
            continue

        zone_label = f"ALICANTE Z{zona_code}"
        if zona_name:
            zone_label += f" - {zona_name}"

        shifts.append(DutyShift(
            pharmacy_id=pid,
            zone=zone_label,
            start=start,
            end=end,
            kind=kind,
            raw_label=f"T{turno} {horario}".strip(),
            times_exact=exact,
        ))

    wb.close()
    return pharmacies, shifts, warnings


def parse_dir(
    path: str, retrieved_at: datetime | None = None,
) -> ParseResult:
    """Lee todos los .xlsx de un directorio y devuelve un ParseResult unificado."""
    pharmacies: dict[str, Pharmacy] = {}
    all_shifts: list[DutyShift] = []
    warnings: list[str] = []
    latest_year: str | None = None

    for file in sorted(glob.glob(os.path.join(path, "guardias*.xlsx"))):
        m = _FILE_RE.search(file)
        if not m:
            continue
        latest_year = m.group(1)
        try:
            ph, sh, warn = _parse_workbook(file)
        except Exception as exc:
            warnings.append(f"{os.path.basename(file)}: FICHERO_ILEGIBLE: {exc}")
            continue
        pharmacies.update(ph)
        all_shifts.extend(sh)
        warnings.extend(warn)

    # Deduplicar turnos por (farmacia, inicio).
    shifts_map = {(s.pharmacy_id, s.start): s for s in all_shifts}
    used = {s.pharmacy_id for s in shifts_map.values()}
    pharmacies = {pid: ph for pid, ph in pharmacies.items() if pid in used}

    if retrieved_at is None and latest_year:
        retrieved_at = datetime(int(latest_year), 1, 1, tzinfo=TZ)
    source = SourceInfo(
        SOURCE_ID, PUBLISHER, URL, LICENSE,
        retrieved_at or datetime.now(TZ),
    )
    return ParseResult(
        source, pharmacies,
        sorted(shifts_map.values(), key=lambda s: (s.start, s.pharmacy_id)),
        warnings,
    )
