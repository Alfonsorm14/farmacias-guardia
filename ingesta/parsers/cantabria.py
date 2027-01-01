"""Parser de Cantabria (Colegio Oficial de Farmacéuticos de Cantabria).

Permiso: Resolución PI-SAN-DGFH/2026/0004 (Consejería de Salud del Gobierno de
Cantabria, 30/11/2026), reutilización autorizada al amparo del art. 8 de la
Ley 37/2007 para los calendarios de 2026 y 2027 (puede haber permutas).

Privacidad y rigor de datos:
- No se publican nombres de titulares (`holder=""`): cada farmacia se identifica
  por su dirección y localidad.
- Solo se conservan teléfonos fijos de 9 dígitos (`8xx`/`9xx`); los móviles
  (`6xx`/`7xx`) se omiten para no publicar teléfonos personales o de guardia
  localizada sin verificar.
- Corrige la longitud errónea de la zona `polanco-suances-altamira` (`-3.4` ->
  `-4.034`) y elimina subintervalos redundantes cuando una misma farmacia figura
  simultáneamente en varias zonas comarcales (p. ej. 24h en su zona y nocturna
  en una zona vecina).
"""
from __future__ import annotations

import glob
import json
import os
import re
import unicodedata
from collections import defaultdict
from datetime import date, datetime, time, timedelta
from typing import Any

from ingesta.common import TZ, digits_only
from ingesta.model import DutyShift, ParseResult, Pharmacy, SourceInfo

REGION = "06"
SOURCE_ID = "COF-CANTABRIA"
PUBLISHER = "Colegio Oficial de Farmacéuticos de Cantabria"
URL = "https://cofcantabria.org/cofguardiasclient/"
LICENSE = (
    "Autorización de reutilización (Gobierno de Cantabria, "
    "PI-SAN-DGFH/2026/0004, 30/11/2026; art. 8 Ley 37/2007). Puede haber permutas"
)
DOWNLOAD_URL = "https://cofcantabria.org/datos/guardias.json"
PHONES_URL = "https://cofcantabria.org/datos/telefonos.json"

_FILE_RE = re.compile(r"farmacias_guardia_(\d{8})\.json$")
_HOURS_RE = re.compile(r"(\d{1,2}):(\d{2})\s*[—–-]\s*(\d{1,2}):(\d{2})")
_PAREN_LOC_RE = re.compile(r"^\(([^)]+)\)\s*(.+)$")
_INVERTED_ARTICLE_RE = re.compile(r"^(.+?),\s*(EL|LA|LOS|LAS)$", re.IGNORECASE)


def _norm_key(text: str | None) -> str:
    """Clave normalizada sin acentos ni espacios repetidos para emparejar textos."""
    if not text:
        return ""
    decomposed = unicodedata.normalize("NFD", text)
    plain = "".join(c for c in decomposed if unicodedata.category(c) != "Mn")
    return re.sub(r"\s+", " ", plain.lower()).strip()


def fix_zone_center(zone_id: str, center: dict[str, Any] | None) -> dict[str, float] | None:
    """Corrige la errata de longitud en `polanco-suances-altamira` (-3.4 junto a Laredo)."""
    if not isinstance(center, dict):
        return None
    lat = center.get("lat")
    lng = center.get("lng")
    if not isinstance(lat, (int, float)) or not isinstance(lng, (int, float)):
        return None
    if zone_id == "polanco-suances-altamira" and float(lng) > -3.7:
        return {"lat": 43.40, "lng": -4.034}
    return {"lat": float(lat), "lng": float(lng)}


def fixed_pharmacy_phone(raw: str | None) -> str | None:
    """Acepta solo teléfonos fijos españoles de 9 dígitos (8xx/9xx); excluye móviles 6xx/7xx."""
    digits = digits_only(raw or "")
    if len(digits) == 9 and digits[0] in {"8", "9"}:
        return digits
    return None


def _build_phone_index(
    telefonos_data: list[dict[str, Any]] | None,
) -> tuple[dict[tuple[str, str], str], dict[str, set[str]], dict[str, set[str]]]:
    by_name_addr: dict[tuple[str, str], str] = {}
    by_addr: dict[str, set[str]] = defaultdict(set)
    by_name: dict[str, set[str]] = defaultdict(set)
    if not isinstance(telefonos_data, list):
        return by_name_addr, by_addr, by_name
    for item in telefonos_data:
        if not isinstance(item, dict):
            continue
        phone = fixed_pharmacy_phone(item.get("phone"))
        if phone is None:
            continue
        name_k = _norm_key(item.get("name"))
        addr_k = _norm_key(item.get("address"))
        if name_k and addr_k:
            by_name_addr[(name_k, addr_k)] = phone
        if addr_k:
            by_addr[addr_k].add(phone)
        if name_k:
            by_name[name_k].add(phone)
    return by_name_addr, by_addr, by_name


def _match_phone(
    item: dict[str, Any],
    by_name_addr: dict[tuple[str, str], str],
    by_addr: dict[str, set[str]],
    by_name: dict[str, set[str]],
) -> str | None:
    inline = fixed_pharmacy_phone(item.get("phone"))
    if inline:
        return inline
    name_k = _norm_key(item.get("name"))
    addr_k = _norm_key(item.get("address"))
    if (name_k, addr_k) in by_name_addr:
        return by_name_addr[(name_k, addr_k)]
    if len(by_addr.get(addr_k, ())) == 1:
        return next(iter(by_addr[addr_k]))
    if len(by_name.get(name_k, ())) == 1:
        return next(iter(by_name[name_k]))
    return None


def sanitize_raw_payload(
    guardias_data: dict[str, Any],
    telefonos_data: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    """Limpia el JSON descargado antes de guardarlo en `data/raw/cantabria/`.

    - Elimina nombres de titulares (`name`) para no almacenar datos personales.
    - Conserva únicamente teléfonos fijos verificables (8xx/9xx) y descarta móviles.
    - Aplica la corrección de longitud en `polanco-suances-altamira`.
    """
    if not isinstance(guardias_data, dict) or not isinstance(guardias_data.get("zones"), list):
        raise ValueError("Cantabria: el JSON no contiene la lista 'zones'")

    by_na, by_a, by_n = _build_phone_index(telefonos_data)

    def _clean_item(raw: dict[str, Any]) -> dict[str, Any]:
        return {
            "n": raw.get("n"),
            "address": (raw.get("address") or "").strip(),
            "hours": (raw.get("hours") or "").strip(),
            "overnight": bool(raw.get("overnight")),
            "phone": _match_phone(raw, by_na, by_a, by_n),
        }

    zones_out: list[dict[str, Any]] = []
    for raw_zone in guardias_data["zones"]:
        if not isinstance(raw_zone, dict):
            continue
        zid = (raw_zone.get("id") or "").strip()
        zname = (raw_zone.get("name") or "").strip()
        sched = raw_zone.get("schedule")
        if not zid or not zname or not isinstance(sched, dict):
            continue
        clean_sched: dict[str, list[dict[str, Any]]] = {}
        for day_str, items in sorted(sched.items()):
            if not isinstance(items, list):
                continue
            cleaned = [_clean_item(it) for it in items if isinstance(it, dict)]
            if cleaned:
                clean_sched[day_str] = cleaned
        zones_out.append({
            "id": zid,
            "name": zname,
            "center": fix_zone_center(zid, raw_zone.get("center")),
            "schedule": clean_sched,
        })

    if not zones_out:
        raise ValueError("Cantabria: no se encontraron zonas válidas en guardias.json")
    return {"zones": zones_out}


def _normalize_locality(raw_loc: str) -> str:
    """Corrige artículos invertidos («ASTILLERO, EL» -> «El Astillero») y capitaliza."""
    text = re.sub(r"\s+", " ", raw_loc).strip()
    m = _INVERTED_ARTICLE_RE.fullmatch(text)
    if m:
        text = f"{m.group(2)} {m.group(1)}"
    lower_words = {"de", "del", "la", "las", "el", "los", "y"}
    words = text.lower().split()
    formatted = [
        w if (i > 0 and w in lower_words) else w.capitalize()
        for i, w in enumerate(words)
    ]
    return " ".join(formatted)


def split_address(raw_address: str, fallback_zone: str) -> tuple[str, str]:
    """Separa `(LOCALIDAD) DIRECCIÓN` en `(direccion, localidad)`."""
    cleaned = re.sub(r"\s+", " ", (raw_address or "")).strip()
    m = _PAREN_LOC_RE.match(cleaned)
    if m:
        loc = _normalize_locality(m.group(1))
        addr = m.group(2).strip()
        return addr, loc
    return cleaned, fallback_zone


def _parse_interval(day: date, hours: str) -> tuple[datetime, datetime, str] | None:
    """Convierte una franja `HH:MM — HH:MM` en `(inicio, fin, kind)` en hora de Madrid."""
    m = _HOURS_RE.search(hours or "")
    if not m:
        return None
    h1, m1, h2, m2 = map(int, m.groups())
    if h1 > 23 or m1 > 59 or h2 > 23 or m2 > 59:
        return None
    start_day = day
    end_day = day + timedelta(days=1) if (h2 * 60 + m2) <= (h1 * 60 + m1) else day
    start = datetime.combine(start_day, time(h1, m1), tzinfo=TZ)
    end = datetime.combine(end_day, time(h2, m2), tzinfo=TZ)
    if end <= start:
        return None
    dur_hours = (end - start).total_seconds() / 3600.0
    if dur_hours >= 22.0:
        kind = "24h"
    elif end_day != start_day or h1 >= 20 or h1 < 6:
        kind = "nocturna"
    else:
        kind = "diurna"
    return start, end, kind


def _zone_priority(zone_name: str, locality: str | None) -> tuple[int, int]:
    """Prioriza la zona que mejor coincide con la localidad de la farmacia."""
    loc_k = _norm_key(locality)
    zone_k = _norm_key(zone_name)
    if loc_k and zone_k == loc_k:
        return (0, len(zone_name))
    if loc_k and loc_k in zone_k:
        return (1, len(zone_name))
    return (2, len(zone_name))


def _deduplicate_shifts(
    shifts: list[DutyShift],
    pharmacies: dict[str, Pharmacy],
) -> list[DutyShift]:
    """Elimina subintervalos estrictamente contenidos para la misma farmacia.

    En Cantabria, una farmacia de guardia 24h en su zona (p. ej. Torrelavega,
    Camargo o Santoña) aparece también citada como guardia nocturna (22:00-09:00
    o 00:00-09:00) en zonas vecinas. Conservar solo el turno que la cubre evita
    duplicados en las consultas de día completo sin crear ningún hueco.
    """
    by_pharmacy: dict[str, list[DutyShift]] = defaultdict(list)
    for sh in shifts:
        by_pharmacy[sh.pharmacy_id].append(sh)

    kept: list[DutyShift] = []
    for pid, items in by_pharmacy.items():
        loc = pharmacies[pid].locality
        items.sort(
            key=lambda s: (
                -(s.end - s.start).total_seconds(),
                _zone_priority(s.zone, loc),
                s.start,
            )
        )
        accepted: list[DutyShift] = []
        for sh in items:
            if any(a.start <= sh.start and sh.end <= a.end for a in accepted):
                continue
            accepted.append(sh)
        kept.extend(accepted)
    kept.sort(key=lambda s: (s.start, s.pharmacy_id))
    return kept


def parse_data(
    data: dict[str, Any],
    *,
    year: int | None = None,
    retrieved_at: datetime | None = None,
    filename: str = "guardias.json",
) -> ParseResult:
    """Parsea un diccionario JSON de Cantabria (bruto o saneado) en `ParseResult`."""
    if not isinstance(data, dict) or not isinstance(data.get("zones"), list):
        raise ValueError(f"{filename}: formato JSON no reconocido (falta 'zones')")

    pharmacies: dict[str, Pharmacy] = {}
    raw_shifts: list[DutyShift] = []
    warnings: list[str] = []

    for zone in data["zones"]:
        if not isinstance(zone, dict):
            continue
        zid = (zone.get("id") or "").strip()
        zname = (zone.get("name") or "").strip()
        sched = zone.get("schedule")
        if not zid or not zname or not isinstance(sched, dict):
            continue
        # Verifica la corrección del centro aunque se lea un JSON sin sanear.
        fix_zone_center(zid, zone.get("center"))

        for day_str in sorted(sched.keys()):
            try:
                day = date.fromisoformat(day_str)
            except ValueError:
                warnings.append(f"{filename}: FECHA_INVALIDA en {zid}: {day_str}")
                continue
            items = sched[day_str]
            if not isinstance(items, list):
                continue
            for item in items:
                if not isinstance(item, dict):
                    continue
                num = item.get("n")
                raw_addr = (item.get("address") or "").strip()
                hours = (item.get("hours") or "").strip()
                if num is None or not raw_addr or not hours:
                    warnings.append(f"{filename}: FILA_INCOMPLETA en {zid} {day_str}")
                    continue
                interval = _parse_interval(day, hours)
                if interval is None:
                    warnings.append(f"{filename}: HORARIO_INVALIDO en {zid} {day_str}: {hours}")
                    continue
                start, end, kind = interval
                pid = f"CB:{num}"
                address, locality = split_address(raw_addr, zname)
                phone = fixed_pharmacy_phone(item.get("phone"))
                prev = pharmacies.get(pid)
                pharmacies[pid] = Pharmacy(
                    id=pid,
                    region=REGION,
                    # Sin nombre de titular en fuentes nuevas: identificada por dirección.
                    holder="",
                    address=address,
                    locality=locality,
                    postal_code=None,
                    phone=phone or (prev.phone if prev else None),
                    duty_phone=None,
                )
                raw_shifts.append(
                    DutyShift(
                        pharmacy_id=pid,
                        zone=zname,
                        start=start,
                        end=end,
                        kind=kind,
                        raw_label=f"{zname} ({hours})",
                        times_exact=True,
                    )
                )

    # Deduplicar antes de filtrar por año para que un turno 24h del 31/12 cubra
    # el tramo 00:00-09:00 del 01/01 sin duplicar en el cambio de año.
    shifts = _deduplicate_shifts(raw_shifts, pharmacies)
    if year is not None:
        shifts = [s for s in shifts if s.start.year == year]
    used_ids = {s.pharmacy_id for s in shifts}
    pharmacies = {pid: ph for pid, ph in pharmacies.items() if pid in used_ids}

    source = SourceInfo(
        source_id=SOURCE_ID,
        publisher=PUBLISHER,
        url=URL,
        license=LICENSE,
        retrieved_at=retrieved_at or datetime.now(TZ),
    )
    return ParseResult(source, pharmacies, shifts, warnings)


def parse_file(
    path: str,
    *,
    year: int | None = None,
    retrieved_at: datetime | None = None,
) -> ParseResult:
    """Lee un fichero JSON de Cantabria y devuelve su `ParseResult`."""
    with open(path, encoding="utf-8") as fh:
        data = json.load(fh)
    filename = os.path.basename(path)
    if retrieved_at is None:
        m = _FILE_RE.search(filename)
        if m:
            retrieved_at = datetime.strptime(m.group(1), "%Y%m%d").replace(tzinfo=TZ)
    return parse_data(data, year=year, retrieved_at=retrieved_at, filename=filename)


def latest_raw_file(path: str) -> str | None:
    """Devuelve el JSON de descarga más reciente dentro de `data/raw/cantabria/`."""
    files = sorted(
        (f for f in glob.glob(os.path.join(path, "farmacias_guardia_*.json")) if _FILE_RE.search(f)),
        key=lambda f: _FILE_RE.search(f).group(1),
    )
    if files:
        return files[-1]
    fallback = os.path.join(path, "guardias.json")
    return fallback if os.path.isfile(fallback) else None


def parse_dir(
    path: str,
    *,
    year: int | None = None,
    retrieved_at: datetime | None = None,
) -> ParseResult:
    """Parsea la descarga más reciente guardada en `path`."""
    latest = latest_raw_file(path)
    if latest is None:
        raise FileNotFoundError(f"No hay ningún fichero de Cantabria en {path}")
    return parse_file(latest, year=year, retrieved_at=retrieved_at)
