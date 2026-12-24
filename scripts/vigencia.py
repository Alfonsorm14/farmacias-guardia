"""Resumen de cobertura de la instantánea. Los finales son exclusivos."""
from datetime import datetime, timedelta, timezone
from pathlib import Path
from zoneinfo import ZoneInfo
import json
import os

ROOT = Path(__file__).resolve().parents[1]
MADRID = ZoneInfo("Europe/Madrid")

def status(data, now, sources):
    if now.tzinfo is None:
        raise ValueError("Indique una hora con zona")
    now = now.astimezone(timezone.utc)
    last = {}
    for p, _, start, end, *_ in data["shifts"]:
        sid = data["sources"][data["pharmacies"][p][9]][0]
        if end <= start:
            raise ValueError("Intervalo no válido")
        last[sid] = max(last.get(sid, end), end)
    for sid, config in sources.items():
        if config.get("publicar") is not True:
            continue
        if sid not in last:
            yield sid, "Sin turnos", True
            continue
        finish = datetime.fromtimestamp(last[sid]*60, timezone.utc)
        delta = finish - now
        days = delta.total_seconds()/86400
        label = "caducada" if delta <= timedelta(0) else f"{days:.2f} días"
        yield sid, f"{finish.astimezone(MADRID):%d/%m/%Y %H:%M %Z} · {label}", delta < timedelta(days=3)

if __name__ == "__main__":
    snapshot = json.loads((ROOT/"app/assets/snapshot.json").read_text(encoding="utf-8"))
    permissions = json.loads((ROOT/"scripts/permisos.json").read_text(encoding="utf-8"))
    lines = ["## Último fin de turno por fuente"]
    for key, description, alert in status(snapshot, datetime.now(timezone.utc), permissions):
        lines.append(f"- {key} — {description}")
        if alert:
            print(f"::warning::{key} — {description}")
    print("\n".join(lines))
    if os.getenv("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"],"a",encoding="utf-8") as file:
            print("\n".join(lines),file=file)
