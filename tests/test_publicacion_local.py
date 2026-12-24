from datetime import datetime
import json
from pathlib import Path
import sqlite3
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from scripts.export_snapshot import export
from scripts.vigencia import MADRID, status

KEY = "NA-DATOSABIERTOS"
class Publicacion(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.db = Path(tmp.name)/"test.db"
        self.out = self.db.with_suffix(".json")
        conn = sqlite3.connect(self.db)
        self.addCleanup(conn.close)
        conn.executescript("""
        CREATE TABLE sources(source_id,publisher,url,license,retrieved_at);
        CREATE TABLE pharmacies(id,source_id,holder,address,locality,phone,duty_phone,lat,lon,geo_precision);
        CREATE TABLE shifts(id,pharmacy_id,source_id,zone,start_utc,end_utc,kind,times_exact);
        """)
        for i,k in enumerate(("COF-ALICANTE",KEY,"SIN-REGISTRO")):
            conn.execute("INSERT INTO sources VALUES (?,?,?,?,?)",(k,k,"","",""))
            conn.execute("INSERT INTO pharmacies VALUES (?,?,'titular','calle','lugar',NULL,'privado',NULL,NULL,NULL)",(i,k))
            conn.execute("INSERT INTO shifts VALUES (?,?,?,?,'2026-12-31T22:00:00Z','2027-01-01T09:00:00Z','nocturna',1)",(i,i,k,k))
        conn.commit()
        self.conn = conn

    def snapshot(self):
        with patch("scripts.export_snapshot.municipal_polygons",return_value={}):
            export(str(self.db),str(self.out))
        return json.loads(self.out.read_text(encoding="utf-8"))

    def test_fuentes(self):
        data = self.snapshot()
        self.assertEqual([x[0] for x in data["sources"]],["COF-ALICANTE",KEY])
        self.assertEqual(data["zones"],["COF-ALICANTE",KEY])
        self.assertEqual(len(data["pharmacies"]),2)
        self.assertEqual(data["shifts"][0][:2],[0,0])
        self.assertEqual(data["pharmacies"][0][5], "privado")
        self.assertEqual(data["pharmacies"][0][1], "titular")
        self.assertEqual(self.conn.execute("SELECT COUNT(*) FROM shifts").fetchone()[0],3)

    def test_ninguna_publicable(self):
        self.conn.execute("DELETE FROM shifts WHERE source_id<>?",("SIN-REGISTRO",))
        self.conn.commit()
        self.out.write_text("anterior")
        with self.assertRaises(ValueError):
            self.snapshot()
        self.assertEqual(self.out.read_text(),"anterior")

    def test_fin_exclusivo(self):
        data = self.snapshot()
        for when, expired in [("2026-12-31T23:30",False),("2027-01-01T00:30",False),("2027-01-01T10:00",True)]:
            now = datetime.fromisoformat(when).replace(tzinfo=MADRID)
            _, text, alert = next(status(data, now,{KEY:{"publicar":True}}))
            self.assertEqual("caducada" in text,expired)
            self.assertTrue(alert)

    def test_umbral_y_ausencia(self):
        rows = list(status(self.snapshot(),datetime(2026,12,29,10,tzinfo=MADRID),
            {KEY:{"publicar":True},"otra":{"publicar":True},"no":{"publicar":False}}))
        self.assertEqual([r[2] for r in rows],[False,True])

    def test_sin_permiso_escrito_se_respeta_decision(self):
        from scripts.preparar_datos import ROOT, paths
        registry = json.loads((ROOT / "scripts/permisos.json").read_text(encoding="utf-8"))
        self.assertFalse(registry["COF-ALICANTE"]["autorizada"])
        self.assertTrue(registry["COF-ALICANTE"]["publicar"])
        self.assertFalse(registry["COF-CASTELLON"]["publicar"])
        self.assertTrue(registry["Ceuta"]["autorizada"])
        self.assertEqual(registry["Ceuta"]["documento"], "Decreto de 30/11/2026, expte. 2026/70707")
        self.assertFalse(registry["Ceuta"]["publicar"])
        selected = paths(ROOT, registry)
        for folder in ("navarra", "alicante"):
            self.assertIn(f"data/raw/{folder}", selected)
        self.assertIn("data/out/alicante_2027.json", selected)
        self.assertIn("app/test/fixtures/paridad_api.json", selected)
        self.assertFalse(any("castellon" in name for name in selected))

    def test_denegacion_simulada_en_copia(self):
        registry = {KEY: {"autorizada": True, "publicar": True},
                    "COF-ALICANTE": {"autorizada": False, "publicar": False}}
        export(str(self.db), str(self.out), registry=registry)
        data = json.loads(self.out.read_text(encoding="utf-8"))
        self.assertEqual(data["zones"], [KEY])
        self.assertEqual(data["shifts"][0][:2], [0, 0])
        self.assertEqual(self.conn.execute("SELECT COUNT(*) FROM shifts").fetchone()[0], 3)
