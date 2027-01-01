"""Pruebas del comprobador manual de enlaces y del catálogo de enlaces por población."""

from __future__ import annotations

import json
import unittest
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlparse

from scripts import comprobar_enlaces as ce

ROOT = Path(__file__).resolve().parents[1]
PROVINCIAS_PATH = ROOT / "app" / "assets" / "provincias.json"
ENLACES_PATH = ROOT / "app" / "assets" / "enlaces_poblacion.json"


class TestComprobarEnlaces(unittest.TestCase):
    def test_aplicar_plantilla_fecha_y_codigo(self):
        fecha = datetime(2027, 1, 5, 10, 0, tzinfo=ce.zona_provincia("44"))
        url = ce.aplicar_plantilla(
            "https://www.cofteruel.org/ciudadanos/listado-de-farmacias/?gl=0&localidad={codigo}&guardia=1&fecha={dd}/{MM}/{yyyy}",
            fecha,
            "Alcañiz",
        )
        self.assertEqual(
            url,
            "https://www.cofteruel.org/ciudadanos/listado-de-farmacias/?gl=0&localidad=Alca%C3%B1iz&guardia=1&fecha=05/01/2027",
        )

    def test_zona_provincia_canarias_vs_peninsula(self):
        # 23:30 UTC del 1 de enero = 00:30 del 2 de enero en península, 23:30 del 1 de enero en Canarias.
        instante = datetime(2027, 1, 1, 23, 30, tzinfo=timezone.utc)
        self.assertEqual(instante.astimezone(ce.zona_provincia("37")).day, 2)
        self.assertEqual(instante.astimezone(ce.zona_provincia("35")).day, 1)
        self.assertEqual(instante.astimezone(ce.zona_provincia("38")).day, 1)

    def test_construir_urls_muestra_a_para_todas_las_a(self):
        provincias = json.loads(PROVINCIAS_PATH.read_text(encoding="utf-8"))
        enlaces = json.loads(ENLACES_PATH.read_text(encoding="utf-8"))
        ahora = datetime(2027, 1, 1, 12, 0, tzinfo=timezone.utc)

        muestras = ce.construir_urls_muestra_a(provincias, enlaces, ahora)
        ines_a = {p["ine"] for p in provincias if p.get("clase_enlace") == "A"}
        ines_muestra = {m["ine"] for m in muestras}
        self.assertEqual(ines_muestra, ines_a)
        for m in muestras:
            self.assertNotIn("{", m["url"], f"Marcador sin sustituir: {m}")
            self.assertTrue(m["url"].startswith("https://"), m["url"])

    def test_ejecutar_respeta_pausa_y_filtro(self):
        llamadas = []
        pausas = []

        def fake_check(url, timeout=20.0):
            llamadas.append(url)
            return {"ok": True, "status": 200, "url_final": url, "segundos": 0.1, "aviso": None, "error": None}

        resultados = ce.ejecutar(
            solo_ine={"37", "46"},
            incluir_muestras_a=True,
            pausa=2.0,
            comprobador=fake_check,
            dormir=pausas.append,
            ahora_utc=datetime(2027, 1, 1, 12, 0, tzinfo=timezone.utc),
        )
        # 2 URLs base + 3 muestras de Salamanca + 3 muestras de Valencia = 8
        self.assertEqual(len(resultados), 8)
        self.assertEqual(len(llamadas), 8)
        self.assertEqual(pausas, [2.0] * 7)
        self.assertTrue(all(r["ok"] for r in resultados))

    def test_integridad_catalogo_provincias_y_enlaces(self):
        provincias = json.loads(PROVINCIAS_PATH.read_text(encoding="utf-8"))
        enlaces = json.loads(ENLACES_PATH.read_text(encoding="utf-8"))["provincias"]

        self.assertEqual(len(provincias), 52)
        con_enlace = [p for p in provincias if p["modo"] == "enlace"]
        self.assertEqual(len(con_enlace), 45)
        cantabria = next(p for p in provincias if p["ine"] == "39")
        self.assertEqual(cantabria["modo"], "datos")

        for p in con_enlace:
            clase = p.get("clase_enlace")
            self.assertIn(clase, {"A", "B", "C", "D", "E"}, p["nombre"])
            if clase == "A":
                self.assertIn(p["ine"], enlaces, f"Falta config A para {p['nombre']}")
            if clase == "D":
                parsed = urlparse(p["web"])
                self.assertIn(parsed.path, {"", "/"}, f"Clase D debe apuntar a portada: {p['nombre']} -> {p['web']}")

        murcia = next(p for p in provincias if p["ine"] == "30")
        self.assertNotIn("algunas zonas", murcia["alcance"].lower())
        self.assertIn("Puerto Lumbreras", murcia["alcance"])
        self.assertIn("Caravaca", murcia["alcance"])


if __name__ == "__main__":
    unittest.main()
