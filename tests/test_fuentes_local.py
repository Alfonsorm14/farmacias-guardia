from datetime import date
from io import StringIO
import unittest
from scripts.madrid_periodos import years, validate_csv
from ingesta.parsers.las_palmas import cross

class Fuentes(unittest.TestCase):
    def test_year(self):
        self.assertEqual(years(date(2026,12,24)),(2026,2027))
        self.assertEqual(years(date(2027,1,1)),(2027,2026))
        self.assertEqual(years(date(2027,3,1)),(2027,))
    def test_csv(self):
        validate_csv(b"Fecha;Zona\n01/01/2027;A",["Fecha","Zona"],2027)
        for data in [b"Fecha",b"Fecha\n01/01/2026",b"Fecha\n31/02/2027",b"otro"]:
            with self.assertRaises(ValueError):
                validate_csv(data,["Fecha"],2027)
    def parse(self,line):
        groups = StringIO("Municipio;Turno;Codigo;N Farmacia;Tipo de Guardia\nZona;1;A;7;localizada\nZona;1;B;8;refuerzo")
        schedule = StringIO("Dia;Mes;Año;Municipio;Turnos_24h;Código;Farmacia Refuerzo;Intercambio de Turnos\n"+line)
        return cross(groups,schedule,2027)
    def test_cruce(self):
        self.assertEqual(self.parse("1;1;2027;Zona;1;A;8;")[0][2:],((("7","localizada"),),"8"))
    def test_rechazo(self):
        for row in ["1;1;2026;Zona;1;A;;","1;1;2027;Zona;1;A;;7-8","1;1;2027;Zona;1;C;;","1;1;2027;Zona;1;A;9;"]:
            with self.assertRaises(ValueError):
                self.parse(row)

    def test_catalogo_madrid(self):
        from scripts.madrid_periodos import resources
        rows = [{"format": kind, "name": f"Guardias {year}",
                 "url": f"https://datos.madrid.es/{year}.{kind.lower()}"}
                for year in (2026, 2027) for kind in ("CSV", "PDF")]
        for kind in ("CSV", "PDF"):
            self.assertEqual(resources(rows, kind, 2027), [rows[2 if kind == "CSV" else 3]])
            self.assertEqual(resources(rows[:2], kind, 2027), [])
        with self.assertRaises(ValueError):
            resources([dict(rows[-1],url="https://example.org/2027.pdf")], "PDF", 2027)
