"""Tests del parser de Murcia (BORM 2025-6468, plan de urgencias 2026).

Incluye pruebas sobre el PDF real (sin mocks) y casos sintéticos de las
utilidades de reconstrucción del Anexo II.
"""
from __future__ import annotations

import os
import re
import sys
import unittest
from datetime import date

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from ingesta.parsers.murcia import (
    PUBLISHER_2027,
    SOURCE_ID,
    URL,
    URL_2027,
    _anexo2_page_range,
    _anexo2_vocabulary,
    _column_of,
    _complete_locality,
    _join_fragment,
    parse,
)
from ingesta.common import TZ, normalize, pdf_bbox_pages
from ingesta.export import to_json

BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PDF_PATH = os.path.join(
    BASE_DIR, "data", "raw", "murcia", "2026", "BORM_2025_6468.pdf"
)
PDF_PATH_2027 = os.path.join(
    BASE_DIR, "data", "raw", "murcia", "2027", "BORM_2026_6612.pdf"
)
OUT_2026 = os.path.join(BASE_DIR, "data", "out", "murcia_2026.json")
OUT_2027 = os.path.join(BASE_DIR, "data", "out", "murcia_2027.json")


def _zone(name: str, number: int) -> bool:
    return bool(re.fullmatch(rf"AGRUPACION {number} \([^)]*\)( - .*)?", name))


class MurciaAcceptanceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.result = parse(PDF_PATH)

    def test_source_info(self) -> None:
        self.assertEqual(self.result.source.source_id, SOURCE_ID)
        self.assertEqual(self.result.source.url, URL)
        self.assertIn("Murcia", self.result.source.publisher)

    def test_mu45_directorio(self) -> None:
        pharmacy = self.result.pharmacies["MU:45"]
        self.assertEqual(pharmacy.holder, "RUBIO FERNANDEZ, MARIA")
        self.assertEqual(pharmacy.phone, "968802950")
        self.assertEqual(pharmacy.address, "CL. MAYOR, 87")
        self.assertEqual(pharmacy.locality, "ALCANTARILLA")
        self.assertEqual(pharmacy.postal_code, "30820")

    def test_mu534_direccion(self) -> None:
        pharmacy = self.result.pharmacies["MU:534"]
        self.assertEqual(
            pharmacy.address,
            "CALLE MEDICO PEDRO NOGUEROLES, ESQUINA CALLE ANDORRA",
        )

    def test_agrupacion1_enero(self) -> None:
        por_dia = {}
        for shift in self.result.shifts:
            if _zone(shift.zone, 1):
                por_dia.setdefault(shift.start.date(), set()).add(
                    shift.pharmacy_id
                )
        self.assertIn("MU:431", por_dia[date(2026, 1, 1)])
        self.assertIn("MU:46", por_dia[date(2026, 1, 3)])

    def test_agrupacion6_ocho_farmacias_24h(self) -> None:
        esperadas = {
            "MU:12",
            "MU:94",
            "MU:178",
            "MU:180",
            "MU:257",
            "MU:312",
            "MU:376",
            "MU:393",
        }
        agr6 = [
            s
            for s in self.result.shifts
            if _zone(s.zone, 6) and s.kind == "24h"
        ]
        self.assertEqual({s.pharmacy_id for s in agr6}, esperadas)
        for pharmacy_id in esperadas:
            self.assertEqual(
                sum(1 for s in agr6 if s.pharmacy_id == pharmacy_id),
                365,
                msg=pharmacy_id,
            )

    def test_agrupacion2_mu56_y_refuerzo_no_soportado(self) -> None:
        shifts56 = [
            s
            for s in self.result.shifts
            if s.pharmacy_id == "MU:56" and s.kind == "24h"
        ]
        self.assertEqual(len(shifts56), 365)

        refuerzos = [
            s
            for s in self.result.shifts
            if _zone(s.zone, 2) and s.kind == "refuerzo"
        ]
        self.assertEqual(refuerzos, [])

        avisos = [
            w
            for w in self.result.warnings
            if "REFUERZO_REGLA_NO_SOPORTADA" in w and "AGRUPACION 2:" in w
        ]
        self.assertEqual(len(avisos), 1)
        self.assertIn("lunes a s", avisos[0])

    def test_todos_los_turnos_referencian_farmacia(self) -> None:
        faltan = [
            s
            for s in self.result.shifts
            if s.pharmacy_id not in self.result.pharmacies
        ]
        self.assertEqual(faltan, [])

    def test_times_exact_por_tipo(self) -> None:
        for shift in self.result.shifts:
            if shift.kind == "refuerzo":
                self.assertTrue(shift.times_exact)
            else:
                self.assertFalse(shift.times_exact)

    def test_localidades_reconstruidas(self) -> None:
        localities = {
            pharmacy.id: pharmacy.locality
            for pharmacy in self.result.pharmacies.values()
        }
        malformed = ("LOSALCAZARES", "TORREPACHECO", "DESEGURA", "DECOTILLAS", "ALMENDRIC OS")
        found = [
            f"{pharmacy_id}: {locality}"
            for pharmacy_id, locality in localities.items()
            if locality and any(token in locality for token in malformed)
        ]
        self.assertEqual(found, [])
        self.assertEqual(localities["MU:460"], "LOS NAREJOS (LOS ALCAZARES)")
        self.assertTrue(localities["MU:66"].startswith("DOLORES"))
        self.assertIn("TORRE PACHECO", localities["MU:66"])

    def test_tokens_localidad_pertenecen_al_vocabulario(self) -> None:
        pages = pdf_bbox_pages(PDF_PATH)
        assert pages is not None
        span = _anexo2_page_range(pages)
        assert span is not None
        vocabulary = _anexo2_vocabulary(pages, *span)
        short_words = {"DE", "LA", "LOS", "EL", "LAS", "DEL"}
        unknown = sorted(
            {
                token
                for pharmacy in self.result.pharmacies.values()
                for token in re.findall(r"[^\W\d_]+", pharmacy.locality or "")
                if normalize(token) not in vocabulary
                and normalize(token) not in short_words
            }
        )
        self.assertEqual(unknown, [])

    def test_articulo_pospuesto_no_se_completa(self) -> None:
        """El boletín escribe "UNION,LA"; "LA" no es un corte de "LAS"."""
        localities = {
            pharmacy.id: pharmacy.locality
            for pharmacy in self.result.pharmacies.values()
        }
        self.assertEqual(localities["MU:152"], "UNION,LA")
        self.assertEqual(localities["MU:553"], "ALBERCA,LA")
        self.assertEqual(localities["MU:13"], "ÑORA,LA")
        self.assertEqual(localities["MU:353"], "LA MANGA DEL MAR MENOR")
        # Los ",LAS" genuinos del boletín se conservan.
        self.assertIn("TORRES DE COTILLAS,LAS", localities.values())

    def test_truncada_ambigua_genera_aviso(self) -> None:
        self.assertTrue(
            any(
                "POBLACION_TRUNCADA_AMBIGUA MU:483" in warning
                for warning in self.result.warnings
            )
        )


class ReconstruccionColumnasTests(unittest.TestCase):
    def test_join_fragment(self) -> None:
        self.assertEqual(_join_fragment("", "MURCIA"), "MURCIA")
        self.assertEqual(_join_fragment("ALCANTARIL", "LA"), "ALCANTARILLA")
        self.assertEqual(
            _join_fragment("ALHAMA DE", "MURCIA"), "ALHAMA DE MURCIA"
        )
        self.assertEqual(
            _join_fragment("SANGONERA", "LA SECA"), "SANGONERA LA SECA"
        )
        self.assertEqual(
            _join_fragment("SAN JOSE DE", "LA VEGA"), "SAN JOSE DE LA VEGA"
        )
        self.assertEqual(
            _join_fragment("SANCHEZ-", "CARRASCOSA"), "SANCHEZ-CARRASCOSA"
        )
        self.assertEqual(
            _join_fragment("CALABARDIN", "A (AGUILAS)"),
            "CALABARDINA (AGUILAS)",
        )
        self.assertEqual(
            _join_fragment("MIRANDA(CA", "RTAGENA)"), "MIRANDA(CARTAGENA)"
        )
        self.assertEqual(_join_fragment("JAVALI", "NUEVO"), "JAVALI NUEVO")
        self.assertEqual(
            _join_fragment("LOS NAREJOS (LOS", "ALCAZARES)"),
            "LOS NAREJOS (LOS ALCAZARES)",
        )

    def test_complete_locality(self) -> None:
        vocabulary = frozenset({"TORRE", "PACHECO", "MENOR", "MENORES", "LA"})
        self.assertEqual(
            _complete_locality("DOLORES-TORRE PACHEC", vocabulary),
            ("DOLORES-TORRE PACHECO", False),
        )
        # Palabra completa conocida: no se toca aunque otra empiece igual.
        self.assertEqual(
            _complete_locality("LA MANGA DEL MAR MENOR", vocabulary),
            ("LA MANGA DEL MAR MENOR", False),
        )
        self.assertEqual(_complete_locality("UNION,LA", vocabulary), ("UNION,LA", False))
        # Varias opciones: no se completa y se marca como ambigua.
        self.assertEqual(
            _complete_locality("MAR MEN", vocabulary), ("MAR MEN", True)
        )
        # Sin opciones: se deja tal cual (palabra no truncada).
        self.assertEqual(_complete_locality("BENIAJAN", vocabulary), ("BENIAJAN", False))
        # Palabra que cierra celda en varias filas: se da por completa.
        self.assertEqual(
            _complete_locality("MAR MEN", vocabulary, frozenset({"MEN"})),
            ("MAR MEN", False),
        )

    def test_column_of(self) -> None:
        self.assertEqual(_column_of(86.6), 0)
        self.assertEqual(_column_of(122.9), 1)
        self.assertEqual(_column_of(231.2), 2)
        self.assertEqual(_column_of(260.2), 3)
        self.assertEqual(_column_of(318.0), 4)
        self.assertEqual(_column_of(419.2), 5)
        self.assertEqual(_column_of(484.2), 6)


@unittest.skipUnless(os.path.exists(PDF_PATH_2027), "falta el BORM 2027")
class Murcia2027AcceptanceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.result = parse(PDF_PATH_2027, year=2027)

    def test_source_info_2027(self) -> None:
        self.assertEqual(self.result.source.source_id, SOURCE_ID)
        self.assertEqual(self.result.source.url, URL_2027)
        self.assertEqual(self.result.source.publisher, PUBLISHER_2027)
        self.assertIn("299", self.result.source.publisher)
        self.assertIn("301", self.result.source.publisher)

    def test_anexo2_completo_incluyendo_ultima_pagina_compartida(self) -> None:
        self.assertEqual(len(self.result.pharmacies), 581)
        # Las últimas 5 farmacias (zona 50, Abarán) comparten página con el inicio del Anexo III.
        for pid in ("MU:53", "MU:55", "MU:311", "MU:54", "MU:432"):
            self.assertIn(pid, self.result.pharmacies)
        self.assertEqual(self.result.pharmacies["MU:179"].address, "AVENIDA DEL MEDITERRANEO, Nº 2")
        self.assertEqual(self.result.pharmacies["MU:196"].address, "RONDA DE GARAY, Nº15")

    def test_todos_los_turnos_referencian_farmacia_y_sin_explicitos_2026(self) -> None:
        self.assertEqual(
            [s for s in self.result.shifts if s.pharmacy_id not in self.result.pharmacies],
            [],
        )
        self.assertFalse(
            any("asignación en texto" in s.raw_label for s in self.result.shifts)
        )

    def test_diez_turnos_contrastados_con_pdf(self) -> None:
        por_clave = {
            (s.pharmacy_id, s.start.date(), s.kind): s for s in self.result.shifts
        }
        # 1. Águilas 01/01/2027 (p. 235 PDF / pág. 236 BORM)
        self.assertIn(("MU:517", date(2027, 1, 1), "24h"), por_clave)
        # 2. Alcantarilla 01/01/2027 (p. 71 PDF / pág. 72 BORM)
        self.assertIn(("MU:45", date(2027, 1, 1), "24h"), por_clave)
        # 3. Murcia capital 24h 01/01/2027 (p. 106 PDF / pág. 107 BORM)
        self.assertIn(("MU:12", date(2027, 1, 1), "24h"), por_clave)
        # 4. Cartagena 24h 01/01/2027 (p. 143 PDF / pág. 144 BORM) y MU-213F refuerzo
        self.assertIn(("MU:317", date(2027, 1, 1), "24h"), por_clave)
        self.assertIn(("MU:213", date(2027, 1, 1), "refuerzo"), por_clave)
        # 5. Archena 05/02/2027 fila multilínea MU:60 (p. 365 PDF / pág. 366 BORM)
        self.assertIn(("MU:60", date(2027, 2, 5), "localizada"), por_clave)
        # 6. San Pedro del Pinatar 19/03/2027 festivo San José (p. 183 PDF / pág. 184 BORM)
        sp_noche = por_clave[("MU:475", date(2027, 3, 19), "localizada")]
        self.assertEqual(sp_noche.start.hour, 22)
        self.assertEqual(sp_noche.end.date(), date(2027, 3, 20))
        self.assertEqual(sp_noche.end.hour, 9)
        self.assertTrue(sp_noche.times_exact)
        sp_ref = por_clave[("MU:475", date(2027, 3, 19), "refuerzo")]
        self.assertEqual((sp_ref.start.hour, sp_ref.end.hour), (9, 22))
        self.assertTrue(sp_ref.times_exact)
        # 7. Lorca 09/06/2027 festivo Región de Murcia (p. 249 PDF / pág. 250 BORM)
        lorca_ref = por_clave[("MU:111", date(2027, 6, 9), "refuerzo")]
        self.assertEqual(lorca_ref.zone, "AGRUPACION 23 (LORCA)")
        self.assertEqual((lorca_ref.start.hour, lorca_ref.end.hour), (9, 22))
        # 8. La Manga 15/08/2027 festivo Asunción, turno doble (p. 178 PDF / pág. 179 BORM)
        self.assertIn(("MU:406", date(2027, 8, 15), "24h"), por_clave)
        self.assertIn(("MU:574", date(2027, 8, 15), "24h"), por_clave)
        # 9. Puerto de Mazarrón 12/10/2027 festivo (p. 205 PDF / pág. 206 BORM)
        pmaz = por_clave[("MU:513", date(2027, 10, 12), "localizada")]
        self.assertEqual(pmaz.zone, "AGRUPACION 18 (MAZARRON) - Puerto de Mazarrón")
        # 10. Abarán 25/12/2027 festivo Navidad (p. 457 PDF / pág. 458 BORM)
        self.assertIn(("MU:311", date(2027, 12, 25), "localizada"), por_clave)

    def test_zonas_especiales_y_sin_deduccion_de_rotaciones(self) -> None:
        from collections import defaultdict

        dias_por_zona: dict[str, set[date]] = defaultdict(set)
        turnos_por_zona: dict[str, int] = defaultdict(int)
        for s in self.result.shifts:
            dias_por_zona[s.zone].add(s.start.date())
            turnos_por_zona[s.zone] += 1

        # 47 zonas: 45 con año completo (365 días) y 2 con 6 meses (ene-jun, 181 días).
        self.assertEqual(len(dias_por_zona), 47)
        incompletas = {z: len(d) for z, d in dias_por_zona.items() if len(d) < 365}
        self.assertEqual(
            incompletas,
            {
                "AGRUPACION 25 (PUERTO LUMBRERAS)": 181,
                "AGRUPACION 29 (CARAVACA DE LA CRUZ)": 181,
            },
        )
        # La Manga: 365 días y 421 turnos (56 días con turno doble en verano).
        self.assertEqual(turnos_por_zona["AGRUPACION 16 (LA MANGA)"], 421)
        # Agrupación 24 separada de Agrupación 23 (Lorca).
        self.assertIn("AGRUPACION 24 (LORCA/ LA PACA)", dias_por_zona)
        # Archena recupera las 77 filas multilínea de MU:60.
        self.assertEqual(len(dias_por_zona["AGRUPACION 37 (ARCHENA)"]), 365)
        # Turno del 31/12/2027 en San Pedro del Pinatar no se corta a medianoche.
        fin_sp = [
            s
            for s in self.result.shifts
            if s.zone == "AGRUPACION 17 (SAN PEDRO DEL PINATAR)"
            and s.kind == "localizada"
            and s.start.date() == date(2027, 12, 31)
        ]
        self.assertEqual(len(fin_sp), 1)
        self.assertEqual(fin_sp[0].end.date(), date(2028, 1, 1))
        self.assertEqual(fin_sp[0].end.hour, 9)

    def test_murcia_2026_identico_y_transicion_nochevieja(self) -> None:
        import json
        from collections import Counter
        from datetime import datetime
        from pathlib import Path
        from tempfile import TemporaryDirectory

        from sqlalchemy.orm import sessionmaker

        from backend.db import create_db_engine, init_db
        from backend.importer import import_all
        from backend.models import Pharmacy, Shift, Source

        # 1. murcia_2026.json idéntico al generado por el parser.
        main_26 = json.loads(Path(OUT_2026).read_text(encoding="utf-8"))
        ret_26 = datetime.fromisoformat(main_26["source"]["retrieved_at"])
        gen_26 = to_json(parse(PDF_PATH, retrieved_at=ret_26))
        self.assertEqual(gen_26, main_26)

        # 2. Importación conjunta 2026 + 2027 sin duplicar farmacias y sin hueco en Nochevieja.
        with TemporaryDirectory() as tmp:
            out_dir = Path(tmp) / "out"
            out_dir.mkdir()
            (out_dir / "murcia_2026.json").write_text(
                Path(OUT_2026).read_text(encoding="utf-8"), encoding="utf-8"
            )
            (out_dir / "murcia_2027.json").write_text(
                Path(OUT_2027).read_text(encoding="utf-8"), encoding="utf-8"
            )
            engine = create_db_engine(f"sqlite:///{Path(tmp) / 'mu.db'}")
            init_db(engine)
            factory = sessionmaker(bind=engine)
            try:
                import_all(out_dir, session_factory=factory, reuse_coordinates=False)
                with factory() as session:
                    self.assertEqual(session.query(Pharmacy).count(), 581)
                    src = session.get(Source, SOURCE_ID)
                    self.assertIsNotNone(src)
                    self.assertEqual(src.publisher, PUBLISHER_2027)
                    self.assertEqual(src.url, URL_2027)
                    # Farmacia cambiada en 2027 conserva el dato de 2027 sin duplicarse.
                    self.assertEqual(
                        session.get(Pharmacy, "MU:179").address,
                        "AVENIDA DEL MEDITERRANEO, Nº 2",
                    )
                    # Zonas de 2026 se conservan junto a las de 2027.
                    mu383_zones = json.loads(session.get(Pharmacy, "MU:383").zones)
                    self.assertIn("AGRUPACION 5 (MULA) - Albudeite", mu383_zones)

                    # Transición 31-12-2026 23:59 -> 01-01-2027 00:01 / 03:00 / 12:00.
                    expected_min = {
                        "2026-12-31T23:59:00+01:00": 28,
                        "2027-01-01T00:01:00+01:00": 50,
                        "2027-01-01T03:00:00+01:00": 50,
                        "2027-01-01T12:00:00+01:00": 70,
                    }
                    for iso, min_count in expected_min.items():
                        at_utc = datetime.fromisoformat(iso).astimezone(TZ).astimezone(
                            datetime.fromisoformat("2027-01-01T00:00:00+00:00").tzinfo
                        )
                        rows = (
                            session.query(Shift)
                            .filter(Shift.start_utc <= at_utc, Shift.end_utc > at_utc)
                            .all()
                        )
                        pids = [r.pharmacy_id for r in rows]
                        self.assertGreaterEqual(len(rows), min_count, iso)
                        self.assertEqual(
                            [pid for pid, cnt in Counter(pids).items() if cnt > 1],
                            [],
                            f"duplicados en {iso}",
                        )
            finally:
                engine.dispose()


if __name__ == "__main__":
    unittest.main()
