// Añade al catálogo geométrico las fronteras terrestres oficiales del IGN.
// Ejecutar después de limites_ign.mjs:
//   node app/tool/fronteras_ign.mjs app/assets/limites_provincias.json
import { readFileSync, writeFileSync } from 'node:fs';

const [output] = process.argv.slice(2);
const filters = [
  { nationallevelname: 'País', type_boundary: 'Límite nacional terrestre' },
  { nationallevelname: 'Provincia', name_boundary: 'Cádiz#Gibraltar' },
];
const kmPerDegree = 6371 * Math.PI / 180;
const toleranceSquared = 0.05 ** 2; // 50 m, suficientemente por debajo del margen costero.

async function download(filter) {
  const url = new URL('https://api-features.ign.es/collections/administrativeboundary/items');
  url.search = new URLSearchParams({ f: 'json', limit: '100', ...filter });
  const response = await fetch(url);
  if (!response.ok) throw new Error(`IGN HTTP ${response.status}: ${url}`);
  const { features, numberMatched } = await response.json();
  if (!features.length || features.length !== numberMatched) {
    throw new Error(`Colección incompleta: ${url}`);
  }
  return features.map(({ geometry }) => {
    if (geometry.type !== 'LineString') throw new Error(`Geometría inesperada: ${geometry.type}`);
    return geometry.coordinates;
  });
}

function simplify(points) {
  // Douglas-Peucker sobre una línea abierta. Se conservan sus dos extremos.
  const last = points.length - 1;
  const kmPerLongitude = kmPerDegree * Math.cos(points[Math.floor(last / 2)][1] * Math.PI / 180);
  const coordinates = points.map(([lon, lat]) => [lon * kmPerLongitude, lat * kmPerDegree]);
  const keep = new Set([0, last]);
  const ranges = [[0, last]];
  while (ranges.length > 0) {
    const [start, end] = ranges.pop();
    const [x, y] = coordinates[start];
    const [endX, endY] = coordinates[end];
    const dx = endX - x;
    const dy = endY - y;
    const lengthSquared = dx * dx + dy * dy;
    let maxDistance = toleranceSquared;
    let split = null;
    for (let i = start + 1; i < end; i++) {
      const [px, py] = coordinates[i];
      const t = lengthSquared === 0 ? 0 : Math.min(1, Math.max(0,
        ((px - x) * dx + (py - y) * dy) / lengthSquared));
      const distance = (px - x - t * dx) ** 2 + (py - y - t * dy) ** 2;
      if (distance > maxDistance) {
        maxDistance = distance;
        split = i;
      }
    }
    if (split != null) {
      keep.add(split);
      ranges.push([start, split], [split, end]);
    }
  }
  return points.filter((_, i) => keep.has(i));
}

function encode(points) {
  const result = [];
  let lat = 0;
  let lon = 0;
  for (const [x, y] of points) {
    const nextLat = Math.round(y * 1e4);
    const nextLon = Math.round(x * 1e4);
    result.push(nextLat - lat, nextLon - lon);
    lat = nextLat;
    lon = nextLon;
  }
  return result;
}

const { provincias, ...metadata } = JSON.parse(readFileSync(output, 'utf8'));
const boundaries = (await Promise.all(filters.map(download))).flat();
const lines = boundaries.map((line) => encode(simplify(line)));
const header = JSON.stringify({ ...metadata, fronteras_terrestres: lines }).slice(0, -1);
const regions = Object.keys(provincias).sort().map((code) => `"${code}":${JSON.stringify(provincias[code])}`);
writeFileSync(output, `${header},"provincias":{\n${regions.join(',\n')}\n}}\n`);
