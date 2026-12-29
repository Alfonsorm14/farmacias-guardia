"""La API actual debe reproducir los mismos 210 casos fijos que comprueba Flutter."""
import json

from fastapi.testclient import TestClient
from sqlalchemy.orm import sessionmaker

from backend.api import app
from backend.db import create_db_engine, get_db, init_db
from backend.importer import import_all
from backend.tests.fixture_data import FIXTURES, apply_coordinates
from scripts.generar_paridad import _resumen


def test_api_reproduce_paridad_fija(tmp_path, fixture_out):
    engine = create_db_engine(f"sqlite:///{tmp_path / 'paridad.db'}")
    init_db(engine)
    factory = sessionmaker(bind=engine)
    import_all(fixture_out, session_factory=factory, reuse_coordinates=False)
    apply_coordinates(factory)

    def override():
        with factory() as session:
            yield session

    previous = app.dependency_overrides.copy()
    app.dependency_overrides[get_db] = override
    try:
        cases = json.loads((FIXTURES / "paridad_sample.json").read_text(encoding="utf-8"))
        assert len(cases) == 210
        with TestClient(app) as client:
            for case in cases:
                params = {"lat": case["lat"], "lon": case["lon"], "limit": 10000}
                if "fecha" in case:
                    response = client.get("/v1/guardias/dia", params={**params, "fecha": case["fecha"]})
                else:
                    response = client.get("/v1/guardias", params={**params, "at": case["instante"]})
                assert response.status_code == 200
                actual = _resumen(response.json())
                assert actual == {k: case[k] for k in actual}, case
    finally:
        app.dependency_overrides.clear()
        app.dependency_overrides.update(previous)
        engine.dispose()
