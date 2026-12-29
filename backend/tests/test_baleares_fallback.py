"""Comprobaciones del respaldo de Baleares por las rutas públicas de la API."""
import datetime
import json

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import delete
from sqlalchemy.orm import sessionmaker

from backend.api import BALEARES_FALLBACK_NOTICE, MADRID_TZ, app
from backend.db import create_db_engine, get_db, init_db
from backend.importer import import_source_data
from backend.models import Shift
from backend.tests.fixture_data import source_data, apply_coordinates
from ingesta.parsers import baleares
from scripts import run_baleares

PALMA = {"lat": 39.5696, "lon": 2.6502}


@pytest.fixture(scope="module")
def session_factory(tmp_path_factory):
    database = tmp_path_factory.mktemp("baleares") / "guardias.db"
    engine = create_db_engine(f"sqlite:///{database.as_posix()}")
    init_db(engine)
    factory = sessionmaker(bind=engine, autoflush=False)
    path = database.with_suffix(".json")
    path.write_text(json.dumps(source_data("IB-CAIB-2026")), encoding="utf-8")
    import_source_data(path, session_factory=factory, reuse_coordinates=False)
    apply_coordinates(factory)
    yield factory
    engine.dispose()


@pytest.fixture
def client(session_factory):
    def override_get_db():
        with session_factory() as session:
            yield session

    app.dependency_overrides[get_db] = override_get_db
    try:
        with TestClient(app) as test_client:
            yield test_client
    finally:
        del app.dependency_overrides[get_db]


def query_day(client, date):
    response = client.get("/v1/guardias/dia", params={**PALMA, "fecha": date})
    assert response.status_code == 200
    return response.json()


def test_uses_same_day_of_2026_and_marks_every_shift(client):
    original = query_day(client, "2026-01-15")
    fallback = query_day(client, "2027-01-15")

    assert original["guardias"]
    assert fallback["mensaje"] is None
    assert fallback["aviso"] == BALEARES_FALLBACK_NOTICE
    assert fallback["datos_hasta"] == original["datos_hasta"]
    assert fallback["farmacias_sin_coordenadas"] == original["farmacias_sin_coordenadas"]
    assert len(fallback["guardias"]) == len(original["guardias"])
    for previous, projected in zip(original["guardias"], fallback["guardias"], strict=True):
        assert projected["farmacia"] == previous["farmacia"]
        assert projected["turno"] == {
            **previous["turno"],
            "inicio": previous["turno"]["inicio"].replace("2026-", "2027-", 1),
            "fin": previous["turno"]["fin"].replace("2026-", "2027-", 1),
            "respaldo_anio": 2026,
        }


def test_real_2027_turn_shuts_off_fallback_for_the_whole_day(client, session_factory):
    with session_factory.begin() as session:
        shift = Shift(
            pharmacy_id="IB:0efd04c9a719",
            source_id=baleares.SOURCE_ID,
            zone="PALMA",
            kind="diurna",
            raw_label="Cuadrante 2027",
            start_utc=datetime.datetime(2027, 1, 15, 9, tzinfo=MADRID_TZ),
            end_utc=datetime.datetime(2027, 1, 15, 22, tzinfo=MADRID_TZ),
            times_exact=True,
        )
        session.add(shift)
        session.flush()
        shift_id = shift.id

    try:
        result = query_day(client, "2027-01-15")
        assert [g["farmacia"]["id"] for g in result["guardias"]] == ["IB:0efd04c9a719"]
        assert "respaldo_anio" not in result["guardias"][0]["turno"]
        assert result["aviso"] is None
        assert query_day(client, "2027-01-16")["aviso"] == BALEARES_FALLBACK_NOTICE
    finally:
        with session_factory.begin() as session:
            session.execute(delete(Shift).where(Shift.id == shift_id))


def test_february_overnight_shift_is_not_offered_on_march_first(client):
    february = query_day(client, "2027-02-28")
    assert any(g["turno"]["fin"].startswith("2027-03-01") for g in february["guardias"])
    march = query_day(client, "2027-03-01")
    assert march["guardias"] == []
    assert march["aviso"] is None


def test_active_fallback_uses_overnight_shift_and_next_change(client):
    recorded = client.get("/v1/guardias", params={**PALMA, "at": "2026-01-15T02:00:00+01:00"})
    projected = client.get("/v1/guardias", params={**PALMA, "at": "2027-01-15T02:00:00+01:00"})
    assert recorded.status_code == projected.status_code == 200
    result = projected.json()
    assert result["guardias"]
    assert all(g["turno"]["inicio"].startswith("2027-01-14") for g in result["guardias"])
    assert all(g["turno"]["respaldo_anio"] == 2026 for g in result["guardias"])
    assert result["proximo_cambio"] == recorded.json()["proximo_cambio"].replace("2026-", "2027-", 1)


def test_yearly_runner_exports_only_official_2027_pdf_dates(tmp_path, monkeypatch):
    raw_dir = tmp_path / "raw"
    out_dir = tmp_path / "out"
    monkeypatch.setattr(run_baleares, "RAW_DIR", raw_dir)
    monkeypatch.setattr(run_baleares, "OUT_DIR", out_dir)

    assert run_baleares.run_calendar(2027, if_present=True) == 0
    assert not out_dir.exists()

    year_dir = raw_dir / "2027"
    year_dir.mkdir(parents=True)
    (year_dir / "Palma.pdf").touch()
    monkeypatch.setattr(baleares, "pdf_to_text", lambda _: (
        "Servei Farmacèutic d'urgència:\nPALMA\nviernes, 15 de enero de 2027\n"
        "SERVEI D'URGÈNCIA DIURN de 09:00 a 22:00\n"
        "TITULAR FICTICIO    C/ DE PRUEBA, 1 - PALMA    971000000\n"
    ))

    assert run_baleares.run_calendar(2027, if_present=True) == 0
    assert [f.name for f in out_dir.iterdir()] == ["baleares_2027.json"]
    data = json.loads((out_dir / "baleares_2027.json").read_text(encoding="utf-8"))
    assert data["source"]["source_id"] == baleares.SOURCE_ID
    assert [(s["start"], s["end"]) for s in data["shifts"]] == [
        ("2027-01-15T09:00:00+01:00", "2027-01-15T22:00:00+01:00"),
    ]
