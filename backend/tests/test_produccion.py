"""Auditorías de la BD real tras la ingesta: se ejecutan sin sustituir sus datos por fixtures."""
import json
import re
import sqlite3
from collections import defaultdict
from pathlib import Path

import pytest

from backend.geocode import clean_address

DB_PATH = Path("data/guardias.db")
ALLOWED_SOURCES = {
    "cartociudad", "nominatim", "nucleus_centroid", "casco_centroid", "idena", "ayto_zaragoza", "osm_farmacia",
}


def _rows():
    if not DB_PATH.exists():
        pytest.skip("data/guardias.db no existe aún")
    conn = sqlite3.connect(DB_PATH)
    conn.row_factory = sqlite3.Row
    rows = conn.execute("SELECT * FROM pharmacies").fetchall()
    conn.close()
    return rows


def test_fuentes_y_precisiones_validas():
    for r in _rows():
        if r["lat"] is None:
            assert r["geo_precision"] is None and r["geo_source"] is None, r["id"]
            continue
        assert r["geo_source"] in ALLOWED_SOURCES, (r["id"], r["geo_source"])
        if r["geo_source"] in ("nucleus_centroid", "casco_centroid"):
            assert r["geo_precision"] == "localidad", r["id"]
        else:
            assert r["geo_precision"] in ("portal", "calle"), r["id"]


def test_ninguna_pedania_en_centroide_del_casco():
    """El centroide del casco urbano solo se usa si la fuente da localidad = municipio."""
    for r in _rows():
        if r["geo_source"] != "casco_centroid":
            continue
        loc = (r["locality"] or "").strip()
        assert loc, f"{r['id']} sin localidad en la fuente y situada en el casco urbano"
        # El artículo pospuesto de la Comunitat Valenciana ("Campello (el)") no es pedanía.
        loc = re.sub(r"\s*\((?:el|la|los|las|els|les|l')\)$", "", loc, flags=re.IGNORECASE)
        assert "(" not in loc and "-" not in loc, f"{r['id']} ({loc}) es una pedanía"


def test_sin_puntos_compartidos_por_mas_de_dos():
    groups = defaultdict(list)
    for r in _rows():
        if r["lat"] is not None:
            groups[(round(r["lat"], 5), round(r["lon"], 5))].append(r)
    bad = {
        k: [x["id"] for x in v]
        for k, v in groups.items()
        if len(v) > 2 and len({clean_address(x["address"]) for x in v}) > 1
    }
    assert not bad, bad


def test_cala_millor_no_en_centroide_municipal():
    """Las farmacias de Cala Millor no pueden compartir punto con el centro de Son Servera."""
    rows = {r["id"]: r for r in _rows()}
    a, b = rows["IB:5b84a70432fe"], rows["IB:874b27557b01"]
    assert a["lat"] is not None and b["lat"] is not None
    assert (round(a["lat"], 4), round(a["lon"], 4)) != (round(b["lat"], 4), round(b["lon"], 4))
    assert a["geo_precision"] in ("portal", "calle") and b["geo_precision"] in ("portal", "calle")


def test_zonas_guardadas_en_baleares():
    for r in _rows():
        if r["region"] == "04":
            assert json.loads(r["zones"] or "[]"), r["id"]




def test_no_farmacias_con_coordenadas_de_test_conftest():
    """Verifica que ninguna farmacia de la base de datos real data/guardias.db

    tenga coordenadas idénticas a cualquier coordenada inyectada o usada en conftest.py.
    """
    import sqlite3
    from pathlib import Path

    test_coords = [
        (39.5696, 2.6502),  # Coordenada fija de Palma de la Tarea 03
        (37.969, -1.217),   # Alcantarilla test inyectada
        (37.598, -1.314),   # Mazarrón test inyectada
        (39.5740, 2.6626),  # Alcover Casasnovas
        (39.5701, 2.6512),  # Real Vicens
        (39.5685, 2.6491),  # Gomez Garcia
    ]

    db_path = Path("data/guardias.db")
    if not db_path.exists():
        pytest.skip("data/guardias.db no existe aún")

    conn = sqlite3.connect(db_path)
    cur = conn.cursor()
    violaciones = []
    for lat, lon in test_coords:
        cur.execute(
            "SELECT id, holder, address, lat, lon FROM pharmacies WHERE abs(lat - ?) < 0.00001 AND abs(lon - ?) < 0.00001",
            (lat, lon),
        )
        rows = cur.fetchall()
        for r in rows:
            violaciones.append(r)
    conn.close()

    assert not violaciones, f"Farmacias con coordenadas de test de conftest.py detectadas: {violaciones}"


def test_los_belones_mu302_cerca_de_su_nucleo():
    """MU:302 (Los Belones) debe estar a menos de 5 km del núcleo de Los Belones

    y no en el centro de Cartagena (> 15 km).
    """
    import sqlite3
    from pathlib import Path
    from backend.geocode import haversine_km

    db_path = Path("data/guardias.db")
    if not db_path.exists():
        pytest.skip("data/guardias.db no existe aún")

    conn = sqlite3.connect(db_path)
    cur = conn.cursor()
    cur.execute("SELECT id, lat, lon, geo_precision FROM pharmacies WHERE id = 'MU:302'")
    row = cur.fetchone()
    conn.close()

    assert row is not None, "Farmacia MU:302 no encontrada"
    pid, lat, lon, prec = row
    assert lat is not None and lon is not None, "MU:302 no tiene coordenadas asignadas"

    # Coordenadas reales del núcleo de Los Belones (lat ~37.6247, lon ~-0.7762)
    belones_lat, belones_lon = 37.62474, -0.77618
    dist_nucleo = haversine_km(lat, lon, belones_lat, belones_lon)
    assert dist_nucleo < 5.0, f"MU:302 dista {dist_nucleo:.2f} km de Los Belones (> 5 km)"

    # Verificar que NO está en el centroide de Cartagena (37.6056, -0.9863)
    dist_cartagena = haversine_km(lat, lon, 37.6056, -0.9863)
    assert dist_cartagena > 10.0, f"MU:302 erróneamente en el centro de Cartagena ({dist_cartagena:.2f} km)"
