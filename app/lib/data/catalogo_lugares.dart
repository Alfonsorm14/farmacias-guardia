import 'dart:convert';

import 'package:flutter/services.dart';

import '../location.dart';
import 'provincias.dart';

String placeKey(String name) =>
    sinTildes(name).replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

List<String> placeKeys(String name) => {
  for (final part in [name, ...name.split(RegExp(r'[/()]'))])
    if (placeKey(part).isNotEmpty) placeKey(part),
}.toList();

class Localidad {
  final String ine;
  final double lat;
  final double lon;
  final List<String> nombres;

  const Localidad(this.ine, this.lat, this.lon, this.nombres);

  String get nombre => nombres.join(' / ');
  Iterable<String> get keys => nombres.expand(placeKeys);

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
    return [
      for (final l in municipios) (l, l.keys.toList()),
      for (final l in turnos)
        if (!l.keys.any((key) => oficiales[l.ine]?.contains(key) ?? false)) (l, l.keys.toList()),
    ];
  }

  bool tieneTurnos(String inne, Iterable<String> nombres) =>
      nombres.expand(placeKeys).any((key) => _cubiertas[inne]?.contains(key) ?? false);

  List<Localidad> buscar(String texto) {
    final q = placeKey(texto);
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
