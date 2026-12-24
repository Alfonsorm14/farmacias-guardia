# Publicación y cambio de año

Revisión de 24/12/2026 sobre main 1424dc7. El campo autorizada registra la existencia de autorización documentada. El campo publicar controla la exportación, los archivos del flujo diario y las alertas. Se admite únicamente el booleano true. Una clave ausente no habilita una fuente. La fecha es la revisión de la entrada, no la fecha de otorgamiento. Los identificadores deben coincidir con source_id al habilitar un conector.

Alicante se mantiene por decisión expresa, con permiso pendiente. La aprobación técnica de este cambio no modifica el estado del permiso. Para detener la exportación de una fuente, cambiar publicar a false. Los archivos ya versionados y los datos de la base no se borran. Revisar la paridad de la API si cambia el conjunto habilitado, dado que la API consulta la base completa.

## Verificación con la instantánea del 24/12

La exportación se comparó con main omitiendo únicamente la fecha de generación. Coincidieron las listas completas de fuentes, farmacias, zonas y turnos. No se incluyen datos actualizados en este cambio.

| Fuente | Antes | Después |
|---|---:|---:|
| Alicante | 50561 | 50561 |
| Baleares | 40877 | 40877 |
| Madrid capital | 6521 | 6521 |
| Murcia | 19182 | 19182 |
| Navarra | 2012 | 2012 |
| Zaragoza capital | 590 | 590 |

Se añaden tres instantes a las consultas de paridad, con hora de Madrid. Estos recuentos corresponden al radio de consulta de la aplicación y variarán cuando lleguen nuevos calendarios.

| Lugar | 31/12 23:30 | 01/01 00:30 | 01/01 10:00 |
|---|---:|---:|---:|
| Madrid Sol | 28 | 28 | 0 |
| Palma | 5 | 5 | 27 con aviso de respaldo |
| Pamplona | 0 | 0 | 0 |
| Murcia | 13 | 2 | 1 |

Los identificadores e intervalos en Madrid y Palma son iguales a ambos lados de medianoche. En Murcia los resultados posteriores al cambio proceden de Alicante por proximidad. La fuente murciana termina a las 00:00. El respaldo balear del PR 8 permanece en el motor y en la API.

## Orígenes y límites

- Madrid. El portal https://datos.madrid.es/dataset/214440-0-farmacias-guardia devolvió el PDF de diciembre y el CSV de 2026. Si no aparece recurso de 2027, se mantiene el histórico. El PDF se valida por su cabecera y el CSV por columnas y año.
- Murcia. No se localizó el plan de 2027 en la consulta del BORM y MurciaSalud. No se activa ningún calendario nuevo ni se aplican rotaciones.
- Las Palmas. Cruce de diagnóstico aislado del flujo diario. La ficha https://www.coflp.org/descargas/ contiene una descripción de 2025 bajo 2027. Se exige el año de las filas. Los intercambios sin interpretar detienen el cruce. Las claves compuestas y los refuerzos requieren dos tablas, por lo que un mapeo único del importador genérico no basta. Faltan la validación con ficheros reales, sus excepciones, las horas de cada zona y la autorización antes de cualquier activación. No se incluyen CSV reales ni credenciales.
- Historial revisado por rutas. Alicante figura en data/raw/alicante, data/out/alicante_2026.json, data/out/alicante_2027.json y en la instantánea. Castellón tiene 16 archivos en data/raw/castellon, incorporados con el PR 7. Siguen en main, fuera de la exportación. Las ramas revisadas también incluyen la propuesta separada del PR 2 basada en main. No es una certificación exhaustiva de todas las revisiones históricas.

## Formato requerido para conectores pendientes

Exigir siempre fuente, documento de reutilización, fecha de actualización y correspondencia con el directorio de farmacias. Cada asignación necesita día, inicio y fin con fecha y zona horaria, ámbito, modalidad e identificador estable. Los formatos siguientes son propuestas de entrada, sin presuponer la estructura de los archivos locales.

| Ámbito | Entrada propuesta |
|---|---|
| Aragón | CSV por colegio con provincia y zona sanitaria, separando refuerzo de guardia |
| Bizkaia | CSV o XLSX con municipio y códigos de farmacia, franja y atención localizada |
| Gipuzkoa | Tabla con municipio, zona, oficina e intervalos que indiquen si cruzan medianoche |
| La Rioja | Calendario tabular por localidad. En PDF, página y texto verificables para cada asignación |

Las fuentes sin asignaciones explícitas se mantienen desactivadas. Las advertencias de vigencia se calculan contra el fin exclusivo en UTC y se muestran en hora de Madrid, incluidas las fuentes activas sin turnos.
