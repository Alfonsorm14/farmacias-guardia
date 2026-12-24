"""Cruce de diagnóstico, sin conexión al publicador ni cálculo de turnos."""
import csv
from datetime import date

def read_rows(stream, required, separator):
    reader = csv.DictReader(stream, delimiter=separator, strict=True)
    fields = reader.fieldnames or []
    if len(set(fields)) != len(fields) or not required.issubset(fields):
        raise ValueError("Las Palmas: columnas no reconocidas")
    for row in reader:
        if None in row or None in row.values():
            raise ValueError(f"Las Palmas: fila incompleta {reader.line_num}")
        yield {key: value.strip() for key,value in row.items() if key in required}

def cross(groups, schedule, year, separator=";"):
    index = {}
    known = set()
    for row in read_rows(groups, {"Municipio","Turno","Codigo","N Farmacia","Tipo de Guardia"},separator):
        key = (row["Municipio"],row["Turno"],row["Codigo"])
        number = row["N Farmacia"]
        if not key[0] or not key[1] or not number.isdigit() or not row["Tipo de Guardia"]:
            raise ValueError("Agrupamiento incompleto")
        if (key[0],number) in known:
            raise ValueError("Farmacia ambigua en el municipio")
        known.add((key[0],number))
        index.setdefault(key,[]).append((number,row["Tipo de Guardia"]))
    rows = []
    seen = set()
    for row in read_rows(schedule, {"Dia","Mes","Año","Municipio","Turnos_24h","Código",
                                    "Farmacia Refuerzo","Intercambio de Turnos"},separator):
        if row["Intercambio de Turnos"]:
            raise ValueError("Intercambio pendiente de validación. No aplicar el turno base.")
        day = date(int(row["Año"]),int(row["Mes"]),int(row["Dia"]))
        key = (row["Municipio"],row["Turnos_24h"],row["Código"])
        if day.year != year or key not in index or (day,key[0]) in seen:
            raise ValueError("Fecha o cruce sin correspondencia unívoca")
        seen.add((day,key[0]))
        extra = row["Farmacia Refuerzo"]
        if extra and (key[0],extra) not in known:
            raise ValueError("Refuerzo sin verificar")
        rows.append((day,key[0],tuple(index[key]),extra or None))
    if not rows:
        raise ValueError("Cuadrante vacío")
    return rows
