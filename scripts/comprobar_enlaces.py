"""Comprobación manual (fuera de la CI) de los enlaces de colegios y plantillas por población.

Uso desde la raíz del repositorio:
    python scripts/comprobar_enlaces.py
    python scripts/comprobar_enlaces.py --solo-ine 29,37,46 --incluir-muestras-a
    python scripts/comprobar_enlaces.py --pausa 2.5 --salida informe_enlaces.json

Respeta una pausa entre peticiones (2 s por defecto) y nunca intenta eludir
CAPTCHA, inicios de sesión ni controles antibots.
"""

from __future__ import annotations

import argparse
import json
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

ROOT = Path(__file__).resolve().parents[1]
PROVINCIAS_PATH = ROOT / "app" / "assets" / "provincias.json"
ENLACES_PATH = ROOT / "app" / "assets" / "enlaces_poblacion.json"

USER_AGENT = "FarmaciasGuardiaComprobadorEnlaces/1.0 (+https://github.com/Alfonsorm14/farmacias-guardia)"


def zona_provincia(ine: str) -> ZoneInfo:
    """Devuelve la zona horaria oficial de la provincia."""
    return ZoneInfo("Atlantic/Canary" if ine in {"35", "38"} else "Europe/Madrid")


def aplicar_plantilla(plantilla: str, fecha_local: datetime, codigo: str | None = None) -> str:
    """Sustituye los marcadores de fecha y código en una plantilla de URL."""
    url = (
        plantilla.replace("{dd}", f"{fecha_local.day:02d}")
        .replace("{d}", str(fecha_local.day))
        .replace("{MM}", f"{fecha_local.month:02d}")
        .replace("{m}", str(fecha_local.month))
        .replace("{yyyy}", str(fecha_local.year))
    )
    if codigo is not None:
        url = url.replace("{codigo}", urllib.parse.quote(codigo, safe=""))
    return url


def construir_urls_muestra_a(
    provincias: list[dict],
    enlaces: dict,
    ahora_utc: datetime,
    solo_ine: set[str] | None = None,
) -> list[dict]:
    """Construye hasta 3 URLs de muestra por provincia de clase A para hoy."""
    por_prov = enlaces.get("provincias", {})
    salida = []
    for p in provincias:
        ine = p["ine"]
        if solo_ine and ine not in solo_ine:
            continue
        if p.get("clase_enlace") != "A":
            continue
        cfg = por_prov.get(ine)
        if not cfg:
            continue
        local = ahora_utc.astimezone(zona_provincia(ine))
        muestras = []
        for clave, plantilla_esp in cfg.get("plantillas_especiales", {}).items():
            muestras.append((clave, aplicar_plantilla(plantilla_esp, local)))
        if cfg.get("sin_codigo_poblacion") and cfg.get("plantilla"):
            muestras.append(("provincia", aplicar_plantilla(cfg["plantilla"], local)))
        elif cfg.get("plantilla"):
            codigos = cfg.get("codigos", {})
            claves = sorted(codigos.keys())
            if claves:
                indices = sorted({0, len(claves) // 2, len(claves) - 1})
                for idx in indices:
                    if len(muestras) >= 3:
                        break
                    clave = claves[idx]
                    muestras.append((clave, aplicar_plantilla(cfg["plantilla"], local, codigos[clave])))
        for clave, url in muestras[:3]:
            salida.append({"ine": ine, "nombre": p["nombre"], "tipo": f"A:{clave}", "url": url})
    return salida


def comprobar_url(url: str, timeout: float = 20.0) -> dict:
    """Realiza una petición GET secuencial y devuelve estado, URL final y posibles incidencias."""
    inicio = time.monotonic()
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept-Language": "es-ES,es;q=0.9"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            cuerpo = resp.read(32768).decode("utf-8", errors="ignore").lower()
            elapsed = round(time.monotonic() - inicio, 2)
            aviso = None
            if "datos no disponibles" in cuerpo:
                aviso = "datos_no_disponibles"
            elif any(tok in cuerpo for tok in ("g-recaptcha", "cf-turnstile", "h-captcha")):
                aviso = "posible_captcha"
            return {
                "ok": 200 <= resp.status < 400,
                "status": resp.status,
                "url_final": resp.geturl(),
                "segundos": elapsed,
                "aviso": aviso,
                "error": None,
            }
    except urllib.error.HTTPError as e:
        return {
            "ok": False,
            "status": e.code,
            "url_final": e.geturl(),
            "segundos": round(time.monotonic() - inicio, 2),
            "aviso": None,
            "error": f"HTTPError {e.code}",
        }
    except Exception as e:
        return {
            "ok": False,
            "status": None,
            "url_final": None,
            "segundos": round(time.monotonic() - inicio, 2),
            "aviso": None,
            "error": f"{type(e).__name__}: {e}",
        }


def ejecutar(
    *,
    solo_ine: set[str] | None = None,
    incluir_muestras_a: bool = False,
    pausa: float = 2.0,
    timeout: float = 20.0,
    comprobador=comprobar_url,
    dormir=time.sleep,
    ahora_utc: datetime | None = None,
) -> list[dict]:
    """Ejecuta la comprobación secuencial sobre el catálogo de provincias."""
    provincias = json.loads(PROVINCIAS_PATH.read_text(encoding="utf-8"))
    enlaces = json.loads(ENLACES_PATH.read_text(encoding="utf-8"))
    ahora = ahora_utc or datetime.now(tz=ZoneInfo("UTC"))

    objetivos = []
    for p in provincias:
        if solo_ine and p["ine"] not in solo_ine:
            continue
        objetivos.append({
            "ine": p["ine"],
            "nombre": p["nombre"],
            "modo": p["modo"],
            "clase": p.get("clase_enlace") or "-",
            "tipo": "base",
            "url": p["web"],
        })
    if incluir_muestras_a:
        for m in construir_urls_muestra_a(provincias, enlaces, ahora, solo_ine=solo_ine):
            objetivos.append({"modo": "enlace", "clase": "A", **m})

    resultados = []
    for idx, obj in enumerate(objetivos):
        res = comprobador(obj["url"], timeout=timeout)
        fila = {**obj, **res}
        resultados.append(fila)
        if idx + 1 < len(objetivos) and pausa > 0:
            dormir(pausa)
    return resultados


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Comprueba manualmente los enlaces de los colegios de farmacéuticos.")
    parser.add_argument("--solo-ine", help="Códigos INE separados por comas (p. ej. 29,37,46).")
    parser.add_argument("--incluir-muestras-a", action="store_true", help="Comprueba también hasta 3 URLs directas por provincia de clase A.")
    parser.add_argument("--pausa", type=float, default=2.0, help="Segundos entre peticiones (por defecto: 2.0).")
    parser.add_argument("--timeout", type=float, default=20.0, help="Tiempo máximo por petición en segundos.")
    parser.add_argument("--salida", help="Ruta opcional para guardar el informe JSON.")
    args = parser.parse_args(argv)

    solo_ine = {c.strip().zfill(2) for c in args.solo_ine.split(",") if c.strip()} if args.solo_ine else None
    resultados = ejecutar(
        solo_ine=solo_ine,
        incluir_muestras_a=args.incluir_muestras_a,
        pausa=max(0.0, args.pausa),
        timeout=args.timeout,
    )

    fallos = 0
    for r in resultados:
        marca = "OK" if r["ok"] else "FALLO"
        if not r["ok"]:
            fallos += 1
        extra = f" [{r['aviso']}]" if r["aviso"] else ""
        err = f" ({r['error']})" if r["error"] else ""
        print(f"[{marca}] {r['ine']} {r['nombre']} ({r['clase']} {r['tipo']}): HTTP {r['status']} -> {r['url_final'] or r['url']}{extra}{err}")

    if args.salida:
        Path(args.salida).write_text(json.dumps(resultados, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    print(f"\nComprobados: {len(resultados)} · Correctos: {len(resultados) - fallos} · Fallos: {fallos}")
    return 1 if fallos else 0


if __name__ == "__main__":
    sys.exit(main())
