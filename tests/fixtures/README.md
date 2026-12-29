# Muestras fijas compartidas por Python y Flutter

`guardias_sample.json` es un subconjunto de `app/assets/snapshot.json` del commit público
`9d29d238dd3e2d48d64a48fb0ac3ab10879a4021`: 120 farmacias, 594 turnos y 26 zonas,
aproximadamente 50 KB, frente a los 119.848 turnos de la instantánea completa.
Las coordenadas, fechas, horas e identificadores proceden de esa versión; no se extiende
ningún turno. Incluye los metadatos de atribución y los polígonos municipales originales.
Es una muestra discontinua para pruebas, no un calendario que se pueda publicar o usar en la app.

Contiene los días que consultan las regresiones: Palma en enero, febrero, marzo y octubre;
Sant Antoni en enero y octubre; agrupaciones seleccionadas de Murcia con sus extremos de
enero/agosto y algunos días de octubre/diciembre; Madrid en octubre y límites de diciembre;
una guardia de Pamplona y una de Zaragoza en octubre; dos zonas de Alicante en diciembre.
Se conservan los extremos por fuente y los registros de Yecla necesarios para reproducir
el hueco entre enero y agosto. No se lee ni modifica esta muestra desde la ingesta diaria.

`navarra_record.json` contiene una sola fila histórica de la descarga de octubre ya publicada
con la base. El directorio y la fecha de descarga de la prueba se fijan en el test.

`paridad_sample.json` contiene los 210 resúmenes producidos por `scripts/generar_paridad.py`
sobre una BD temporal cargada exclusivamente con `guardias_sample.json`, utilizando
`backend/tests/fixture_data.py`. No es la paridad de producción. Tanto el backend actual
(`test_paridad.py`) como Flutter (`paridad_test.dart`) deben reproducir estos resultados.

Las auditorías de producción siguen leyendo la BD, los assets y la paridad reales y se
encuentran en archivos llamados `test_produccion.py` o `*_produccion_test.dart`.
La evidencia oficial y los cambios de cabecera están en [el informe](../../docs/guardias-20261229.md).
