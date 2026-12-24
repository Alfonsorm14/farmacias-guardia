"""Selecciona únicamente los datos habilitados para el commit diario."""
import json
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]


def paths(root, registry):
    result = ["app/assets/snapshot.json", "app/test/fixtures/paridad_api.json"]
    # La caché conjunta puede contener farmacias de otras fuentes. Solo se
    # incorpora si todos los identificadores pertenecen a la instantánea.
    coords = root / "data/geo/coordenadas.json"
    if coords.is_file():
        snapshot = json.loads((root / result[0]).read_text(encoding="utf-8"))
        ids = {row[0] for row in snapshot["pharmacies"]}
        if set(json.loads(coords.read_text(encoding="utf-8"))) <= ids:
            result.append("data/geo/coordenadas.json")
        else:
            print("::warning::Caché mixta de coordenadas. Se conserva la versión anterior.")
    for sid, entry in registry.items():
        if entry.get("publicar") is not True:
            continue
        name = entry["carpeta"]
        if not re.fullmatch(r"[a-z0-9_]+", name):
            raise ValueError(f"Carpeta de datos inválida: {name!r}")
        raw = root / "data/raw" / name
        if raw.is_dir():
            result.append(raw.relative_to(root).as_posix())
        for file in sorted((root / "data/out").glob(f"{name}_[0-9][0-9][0-9][0-9].json")):
            if json.loads(file.read_text(encoding="utf-8"))["source"]["source_id"] != sid:
                raise ValueError(f"Origen incompatible con el registro en {file.name}")
            result.append(file.relative_to(root).as_posix())
    return result


if __name__ == "__main__":
    config = json.loads((ROOT / "scripts/permisos.json").read_text(encoding="utf-8"))
    subprocess.run(["git", "add", "--", *paths(ROOT, config)], cwd=ROOT, check=True)
