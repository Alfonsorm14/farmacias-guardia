import 'dart:convert';

import 'package:flutter/services.dart';

import '../location.dart';
import 'provincias.dart';

String placeKey(String name) =>
    sinTildes(name).replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

const _articulos = {'el', 'la', 'els', 'les', 'los', 'las', 'l', 'es', 'sa', 'ses'};
final _articuloPospuesto = RegExp(r"^(.+?)(?:,\s*([a-z]+)['’]?|\s*\(([a-z]+)['’]?\))$");

// Nombres de los cuadrantes cotejados con el IGN. Los núcleos conservan su propio nombre.
const _equivalencias = {
  ('03', 'facheca'): 'fageca',
  ('07', 'c an picafort'): 'can picafort',
  ('07', 'ca n picafort'): 'can picafort',
  ('07', 'ciutadella'): 'ciutadella de menorca',
  ('07', 'eulalia'): 'santa eularia des riu',
  ('07', 'eularia'): 'santa eularia des riu',
  ('07', 'lloret'): 'lloret de vistalegre',
  ('07', 'paguera'): 'peguera',
  ('07', 'port alcudia'): 'port d alcudia',
  ('07', 'san joan'): 'sant joan',
  ('07', 'sant antoni'): 'sant antoni de portmany',
  ('07', 'sant josep'): 'sant josep de sa talaia',
  ('07', 'vilafranca'): 'vilafranca de bonany',
  ('30', 'fuente alamo'): 'fuente alamo de murcia',
  ('30', 'villanueva'): 'villanueva del rio segura',
};

String _claveLocalidad(String nombre) {
  final normal = sinTildes(nombre.trim());
  final finalArticulo = _articuloPospuesto.firstMatch(normal);
  final articulo = finalArticulo?[2] ?? finalArticulo?[3];
  return placeKey(_articulos.contains(articulo) ? '$articulo ${finalArticulo![1]}' : normal);
}

List<String> placeKeys(String nombre, {String? ine}) => {
  for (final parte in nombre.split('/'))
    if (_claveLocalidad(parte) case final clave when clave.isNotEmpty && !_articulos.contains(clave))
      _equivalencias[(ine, clave)] ?? clave,
}.toList();

class Localidad {
  final String ine;
  final double lat;
  final double lon;
  final List<String> nombres;

  const Localidad(this.ine, this.lat, this.lon, this.nombres);

  String get nombre => nombres.join(' / ');
  Iterable<String> get keys => nombres.expand((nombre) => placeKeys(nombre, ine: ine));

  Ubicacion ubicacion(Provincias provincias) => Ubicacion(
    lat, lon, '$nombre, ${provincias.porIne(ine)!.nombre}',
    provinciaIne: ine, nombresLocalidad: nombres,
  );
}

class CatalogoLugares {
  final List<Localidad> conTurnos;
  final Map<String, Set<String>> _cubiertas;
  final List<(Localidad, List<String>)> _indice;

  CatalogoLugares(List<Localidad> municipios, this.conTurnos)
      : _cubiertas = _porProvincia(conTurnos),
        _indice = _indexar(municipios, conTurnos);

  static Future<List<Localidad>>? _municipios;

  static Future<List<Localidad>> cargarMunicipios() =>
      _municipios ??= rootBundle.load('assets/municipios_ign.json').then((datos) =>
          desdeJson(utf8.decode(datos.buffer.asUint8List(datos.offsetInBytes, datos.lengthInBytes))));

  static List<Localidad> desdeJson(String texto) => [
    for (final fila in (jsonDecode(texto) as Map<String, dynamic>)['municipios'] as List)
      Localidad(fila[0] as String, (fila[1] as num).toDouble(), (fila[2] as num).toDouble(),
          (fila[3] as List).cast<String>()),
  ];

  static Map<String, Set<String>> _porProvincia(List<Localidad> lista) {
    final result = <String, Set<String>>{};
    for (final lugar in lista) {
      (result[lugar.ine] ??= {}).addAll(lugar.keys);
    }
    return result;
  }

  static List<(Localidad, List<String>)> _indexar(List<Localidad> municipios, List<Localidad> turnos) {
    final oficiales = _porProvincia(municipios);
    List<String> clavesBusqueda(Localidad lugar) {
      final claves = lugar.keys.toSet();
      return [
        ...claves,
        for (final MapEntry(key: (ine, variante), value: oficial) in _equivalencias.entries)
          if (ine == lugar.ine && claves.contains(oficial)) variante,
      ];
    }
    return [
      for (final l in municipios) (l, clavesBusqueda(l)),
      for (final l in turnos)
        if (!l.keys.any((key) => oficiales[l.ine]?.contains(key) ?? false)) (l, clavesBusqueda(l)),
    ];
  }

  bool tieneTurnos(String ine, Iterable<String> nombres) => nombres
      .expand((nombre) => placeKeys(nombre, ine: ine))
      .any((key) => _cubiertas[ine]?.contains(key) ?? false);

  List<Localidad> buscar(String texto) {
    final q = placeKeys(texto).firstOrNull ?? placeKey(texto);
    if (q.length < 2) return const [];
    final exactos = <Localidad>[], prefijos = <Localidad>[], resto = <Localidad>[];
    for (final (lugar, claves) in _indice) {
      if (claves.contains(q)) {
        exactos.add(lugar);
      } else if (claves.any((key) => key.startsWith(q))) {
        prefijos.add(lugar);
      } else if (claves.any((key) => key.contains(' $q'))) {
        resto.add(lugar);
      }
    }
    return [...exactos, ...prefijos, ...resto].take(12).toList();
  }
}
