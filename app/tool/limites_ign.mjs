// Genera app/assets/limites_provincias.json a partir de los límites oficiales del IGN.
//
// 1. Descargar las provincias (unos 190 MB):
//    curl "https://api-features.ign.es/collections/administrativeunit/items?f=json&limit=100&nationallevelname=Provincia" -o provincias.json
// 2. Simplificar a 100 m conservando las fronteras compartidas (mapshaper; el código 54 son
//    territorios sin provincia, y se descartan los islotes de menos de una hectárea):
//    npx mapshaper provincias.json -each "ine=nationalcode.slice(4,6)" -filter "ine!='54'" -filter-fields ine \
//      -simplify dp interval=100 keep-shapes -clean -filter-islands min-area=10000m2 \
//      -o precision=0.0001 format=geojson simplificado.json
// 3. node app/tool/limites_ign.mjs simplificado.json AAAA-MM-DD app/assets/limites_provincias.json
// 4. node app/tool/fronteras_ign.mjs app/assets/limites_provincias.json
//
// Formato: por provincia, lista de anillos [lat, lon, Δlat, Δlon, ...] en diezmilésimas de grado.
import { readFileSync, writeFileSync } from 'node:fs';

const [entrada, fecha, salida] = process.argv.slice(2);
const provincias = {};
for (const { properties, geometry } of JSON.parse(readFileSync(entrada, 'utf8')).features) {
  const poligonos = geometry.type === 'Polygon' ? [geometry.coordinates] : geometry.coordinates;
  provincias[properties.ine] = poligonos.flat().map((anillo) => {
    const plano = [];
    let lat = 0;
    let lon = 0;
    for (const [x, y] of anillo.slice(0, -1)) { // el último punto repite el primero
      const nLat = Math.round(y * 1e4);
      const nLon = Math.round(x * 1e4);
      plano.push(nLat - lat, nLon - lon);
      lat = nLat;
      lon = nLon;
    }
    return plano;
  });
}
const orden = Object.keys(provincias).sort();
if (orden.length !== 52) throw new Error(`Se esperaban 52 provincias y hay ${orden.length}`);
writeFileSync(salida, `{"fuente":"Unidades administrativas, Instituto Geográfico Nacional","licencia":"CC BY 4.0 ign.es","descargado":"${fecha}","provincias":{\n${
  orden.map((ine) => `"${ine}":${JSON.stringify(provincias[ine])}`).join(',\n')}\n}}\n`);
