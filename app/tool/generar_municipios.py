"""Exporta el catálogo local a partir del servicio de nombres del IGN.

Desde el repositorio: python app/tool/generar_municipios.py
"""

import itertools
import json
import math
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import urlopen


ROOT = Path(__file__).resolve().parents[1]
SOURCE = "https://api-features.ign.es/collections/namedplace/items"


def fetch(name_type):
    query = urlencode(dict(f="json", limit=10000, tipo="Municipio", tiponombre=name_type))
    with urlopen(f"{SOURCE}?{query}", timeout=90) as response:
        collection = json.load(response)
    if collection["numberMatched"] != len(collection["features"]):
        raise ValueError(f"El IGN ha devuelto un catálogo incompleto: {name_type}")
    return collection["features"]


def decode(encoded):
    return list(zip(itertools.accumulate(encoded[::2]), itertools.accumulate(encoded[1::2])))


def contains(ring, lat, lon):
    return sum(
        (a[0] > lat) != (b[0] > lat) and
        lon < a[1] + (lat - a[0]) * (b[1] - a[1]) / (b[0] - a[0])
        for a, b in zip(ring, ring[1:] + ring[:1])
    ) % 2


def distance(ring, lat, lon):
    xscale = math.cos(math.radians(lat / 10000))
    points = [((x - lon) * xscale, y - lat) for y, x in ring]
    best = math.inf
    for (x1, y1), (x2, y2) in zip(points, points[1:] + points[:1]):
        dx, dy = x2 - x1, y2 - y1
        norm = dx * dx + dy * dy
        t = min(1, max(0, -(x1 * dx + y1 * dy) / norm)) if norm else 0
        best = min(best, (x1 + t * dx) ** 2 + (y1 + t * dy) ** 2)
    return math.sqrt(best) * 0.01112


def territories(path):
    geometry = json.loads(path.read_text(encoding="utf-8"))["provincias"]
    result = {}
    for code, encoded_rings in geometry.items():
        result[code] = []
        for encoded in encoded_rings:
            ring = decode(encoded)
            ys, xs = zip(*ring)
            result[code].append((min(ys), min(xs), max(ys), max(xs), ring))
    return result


def province(regions, lat, lon, name):
    y, x = lat * 10000, lon * 10000
    for code, rings in regions.items():
        if sum(contains(r, y, x) for a, b, c, d, r in rings if a <= y <= c and b <= x <= d) % 2:
            return code
    # El punto de referencia puede quedar justo fuera de un recinto simplificado.
    nearest = min(
        (distance(r, y, x), code) for code, rings in regions.items()
        for a, b, c, d, r in rings if a - 40 <= y <= c + 40 and b - 45 <= x <= d + 45
    )
    if nearest[0] > 0.3:
        raise ValueError(f"Municipio fuera del recinto simplificado: {name} ({nearest[0]:.3f} km)")
    return nearest[1]


def build(primary, alternative, regions):
    names = {feature["id"]: set() for feature in primary}
    for feature in alternative:
        names[feature["id"]].add(feature["properties"]["etiqueta"])
    rows = []
    for feature in primary:
        lon, lat = feature["geometry"]["coordinates"]
        name = feature["properties"]["etiqueta"]
        other = sorted(names[feature["id"]] - {name})
        rows.append([province(regions, lat, lon, name), round(lat, 6), round(lon, 6), [name, *other]])
    return sorted(rows, key=lambda row: (row[0], row[3], row[1], row[2]))


if __name__ == "__main__":
    root = ROOT / "assets"
    rows = build(fetch("identificador_geografico"), fetch("nombre_alternativo_2"),
                 territories(root / "limites_provincias.json"))
    assert len({row[0] for row in rows}) == 52
    output = {"fuente": SOURCE, "licencia": "Obra derivada de NGMEP CC BY 4.0 ign.es", "municipios": rows}
    (root / "municipios_ign.json").write_text(
        json.dumps(output, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8",
    )
    print(f"{len(rows)} municipios y {sum(len(row[3]) - 1 for row in rows)} nombres alternativos")
