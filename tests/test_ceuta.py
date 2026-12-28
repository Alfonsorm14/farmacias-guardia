"""Pruebas con calendarios sintéticos, sin copiar datos de los PDF oficiales."""
from datetime import date, datetime, time, timedelta

import pytest

from ingesta.common import TZ
from ingesta.parsers.ceuta import FIRST, MONTHLY_FIRST, MONTHLY_END, audit_text, build_result


def _calendar(replacement: str = "FARMACIA BETA") -> tuple[str, str]:
    annual = []
    for offset in range(365):
        day = FIRST + timedelta(days=offset)
        annual.append(
            f"CSV LATERAL 00701      lu, {day:%d/%m/%Y}   L   "
            "1   FARMACIA ALFA       2   FARMACIA BETA       2   FARMACIA BETA"
        )

    monthly = ["FECHA        DIURNA CENTRO CIUDAD         DIURNA BARRIADAS              NOCTURNA"]
    for offset in range((MONTHLY_END - MONTHLY_FIRST).days):
        day = MONTHLY_FIRST + timedelta(days=offset)
        name = replacement if offset == 1 else "FARMACIA BETA"
        monthly.append(f"lu, {day:%d/%m/%y}      FARMACIA ALFA         {name}         FARMACIA BETA")
    return "\n".join(annual), "\n".join(monthly)


def test_ceuta_year_boundary_and_same_pharmacy_for_two_shifts():
    annual, monthly = _calendar()
    audit = audit_text(annual, monthly)
    festive_days = {day for day in audit.annual if day.weekday() == 6} | {FIRST}
    result = build_result(audit, festive_days, datetime(2026, 12, 2, tzinfo=TZ))

    assert len(audit.annual) == 365
    assert audit.monthly_days == 310
    assert len(result.shifts) == 1095
    assert result.shifts[0].start.time() == time(10)
    assert result.shifts[3].start.time() == time(9)
    assert result.shifts[1].pharmacy_id == result.shifts[2].pharmacy_id
    assert set(shift.start.year for shift in result.shifts) == {2026}
    assert [shift.end for shift in result.shifts if shift.end.year == 2027] == [
        datetime(2027, 1, 1, 10, tzinfo=TZ)
    ]
    assert all(not pharmacy.address and pharmacy.phone is None for pharmacy in result.pharmacies.values())
    assert all(pharmacy.region == "18" for pharmacy in result.pharmacies.values())


def test_ceuta_rejects_an_incomplete_list_of_festive_days():
    audit = audit_text(*_calendar())

    with pytest.raises(ValueError, match="no incluye todos los domingos"):
        build_result(audit, {FIRST}, datetime(2026, 12, 2, tzinfo=TZ))


def test_ceuta_lists_discrepancies_and_blocks_export():
    annual, monthly = _calendar("FARMACIA ALFA")
    audit = audit_text(annual, monthly)

    assert audit.differences == (
        "2026-02-01 · Campo exterior · anual: FARMACIA BETA · mensual: FARMACIA ALFA (páginas 1)",
    )
    with pytest.raises(ValueError, match="resolver las discrepancias"):
        build_result(audit, {FIRST}, datetime(2026, 12, 2, tzinfo=TZ))


def test_ceuta_rejects_missing_days():
    annual, monthly = _calendar()
    with pytest.raises(ValueError, match="365 días"):
        audit_text(annual.split("\n", 1)[1], monthly)
    with pytest.raises(ValueError, match="cuadrante mensual"):
        audit_text(annual, monthly.rsplit("\n", 1)[0])


def test_ceuta_extracts_address_continuations_from_detail():
    annual, monthly = _calendar()
    monthly += (
        "\fFECHA              DIURNA CENTRO CIUDAD                    DIURNA BARRIADAS                       NOCTURNA\n"
        "sábado                FARMACIA ALFA                          FARMACIA BETA                      FARMACIA BETA\n"
        "                     c/. Alfa, 1                            Calle Beta,                        Calle Beta,\n"
        "31/01/26                                                         2                                 2\n"
    )
    audit = audit_text(annual, monthly)

    assert audit.pharmacies["1"].address == "Calle Alfa, 1"
    assert audit.pharmacies["2"].address == "Calle Beta, 2"
    assert not audit.address_warnings
