"""Cabeceras oficiales verificadas de Madrid: 2026 (Municipio) y 2027 (Localidad)."""

CSV_COLUMNS = ["Municipio", "Barrio", "Fecha", "Farmacia", "Dirección", "Duración", "Teléfono"]
CSV_COLUMNS_2027 = ["Localidad", *CSV_COLUMNS[1:]]


def locality_column(columns: list[str] | None) -> str | None:
    """Reconoce solo las dos cabeceras completas, con su orden original."""
    if columns == CSV_COLUMNS or columns == CSV_COLUMNS_2027:
        return columns[0]
    return None
