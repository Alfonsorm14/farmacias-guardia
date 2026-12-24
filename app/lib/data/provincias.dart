/// Catálogo de provincias y paso de coordenadas a provincia, en el teléfono y sin conexión.
///
/// - `assets/provincias.json`: colegio, web de guardias, teléfono y modo de cada provincia. Cambiar
///   el modo de una provincia es editar ese campo.
/// - `assets/limites_provincias.json`: límites del IGN simplificados (ver tool/limites_ign.mjs).
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart' show Uint8List, rootBundle;

import '../models.dart';

/// datos: turnos en la app; parcial: solo una parte; enlace: web del colegio.
enum ModoProvincia { datos, parcial, enlace }

class Provincia {
  final String ine;
  final String nombre;

  /// Otros nombres por los que se puede buscar (Vizcaya, Gerona...).
  final List<String> alias;
  final String colegio;
  final String? telefono;
  final String web;
  final ModoProvincia modo;

  const Provincia({
    required this.ine,
    required this.nombre,
    required this.colegio,
    required this.web,
    required this.modo,
    this.telefono,
    this.alias = const [],
  });

  factory Provincia.desdeJson(Map<String, dynamic> j) => Provincia(
        ine: j['ine'] as String,
        nombre: j['nombre'] as String,
        alias: (j['alias'] as List? ?? const []).cast<String>(),
        colegio: j['colegio'] as String,
        telefono: j['telefono'] as String?,
        web: j['web'] as String,
        modo: ModoProvincia.values.byName(j['modo'] as String),
      );

  /// ¿Coincide con lo que escribe el usuario? No distingue tildes ni mayúsculas.
  bool coincide(String texto) {
    final q = sinTildes(texto);
    return [nombre, ...alias].any((n) => sinTildes(n).contains(q));
  }
}

String sinTildes(String s) {
  const con = 'áéíóúüàèòïçñ';
  const sin = 'aeiouuaeoicn';
  var r = s.toLowerCase().trim();
  for (var i = 0; i < con.length; i++) {
    r = r.replaceAll(con[i], sin[i]);
  }
  return r;
}

/// Territorio de una provincia: todos sus anillos (islas, enclaves y huecos) y la caja que los contiene.
class _Territorio {
  final List<List<double>> anillos; // [lat, lon, lat, lon, ...]
  double latMin = 90, latMax = -90, lonMin = 180, lonMax = -180;

  _Territorio(this.anillos) {
    for (final a in anillos) {
      for (var i = 0; i < a.length; i += 2) {
        latMin = math.min(latMin, a[i]);
        latMax = math.max(latMax, a[i]);
        lonMin = math.min(lonMin, a[i + 1]);
        lonMax = math.max(lonMax, a[i + 1]);
      }
    }
  }

  /// Par/impar sobre todos los anillos: un hueco (Treviño en Álava) resta y una isla suma.
  bool contiene(double lat, double lon) {
    if (lat < latMin || lat > latMax || lon < lonMin || lon > lonMax) return false;
    var dentro = false;
    for (final a in anillos) {
      for (var i = 0, j = a.length - 2; i < a.length; j = i, i += 2) {
        if ((a[i] > lat) != (a[j] > lat) &&
            lon < a[i + 1] + (lat - a[i]) * (a[j + 1] - a[i + 1]) / (a[j] - a[i])) {
          dentro = !dentro;
        }
      }
    }
    return dentro;
  }

  /// Distancia al límite en km, o infinito si pasa de [maximo].
  double distanciaKm(double lat, double lon, double maximo) {
    const kmPorGrado = 6371 * math.pi / 180;
    final kx = kmPorGrado * math.cos(lat * math.pi / 180);
    final mLat = maximo / kmPorGrado, mLon = maximo / kx;
    if (lat < latMin - mLat || lat > latMax + mLat || lon < lonMin - mLon || lon > lonMax + mLon) {
      return double.infinity;
    }
    var mejor = double.infinity; // al cuadrado
    for (final a in anillos) {
      var x1 = (a[a.length - 1] - lon) * kx, y1 = (a[a.length - 2] - lat) * kmPorGrado;
      for (var i = 0; i < a.length; i += 2) {
        final x2 = (a[i + 1] - lon) * kx, y2 = (a[i] - lat) * kmPorGrado;
        final dx = x2 - x1, dy = y2 - y1;
        final largo = dx * dx + dy * dy;
        final t = largo == 0 ? 0.0 : (-(x1 * dx + y1 * dy) / largo).clamp(0.0, 1.0);
        final x = x1 + t * dx, y = y1 + t * dy;
        mejor = math.min(mejor, x * x + y * y);
        x1 = x2;
        y1 = y2;
      }
    }
    final d = math.sqrt(mejor);
    return d <= maximo ? d : double.infinity;
  }
}

class Provincias {
  /// Las 52, por orden alfabético.
  final List<Provincia> todas;
  final Map<String, _Territorio> _territorios;

  /// Margen para puertos, playas y el redondeo de los límites (simplificados a 100 m).
  static const double margenKm = 0.3;

  /// A menos de esta distancia de un límite se ofrece también la provincia vecina.
  static const double cercaDelLimiteKm = 2;

  Provincias._(this.todas, this._territorios);

  factory Provincias.desdeJson(String catalogo, String limites) {
    final todas = [
      for (final p in jsonDecode(catalogo) as List) Provincia.desdeJson(p as Map<String, dynamic>),
    ]..sort((a, b) => sinTildes(a.nombre).compareTo(sinTildes(b.nombre)));
    final geo = (jsonDecode(limites) as Map<String, dynamic>)['provincias'] as Map<String, dynamic>;
    return Provincias._(todas, {
      for (final e in geo.entries) e.key: _Territorio([for (final a in e.value as List) _anillo(a as List)]),
    });
  }

  /// [lat, lon, Δlat, Δlon, ...] en diezmilésimas de grado.
  static List<double> _anillo(List<dynamic> deltas) {
    final out = List<double>.filled(deltas.length, 0);
    var lat = 0, lon = 0;
    for (var i = 0; i < deltas.length; i += 2) {
      lat += deltas[i] as int;
      lon += deltas[i + 1] as int;
      out[i] = lat / 10000;
      out[i + 1] = lon / 10000;
    }
    return out;
  }

  static Provincias? _cargadas;

  /// Lee los dos archivos una sola vez.
  static Future<Provincias> cargar() async => _cargadas ??= Provincias.desdeJson(
        await _leer('assets/provincias.json'),
        await _leer('assets/limites_provincias.json'),
      );

  // load + utf8.decode: loadString usa otro isolate con archivos grandes y no hace falta.
  static Future<String> _leer(String ruta) async =>
      utf8.decode(Uint8List.sublistView(await rootBundle.load(ruta)));

  Provincia? porIne(String? ine) => todas.where((p) => p.ine == ine).firstOrNull;

  /// Provincia de un punto; null si está fuera de España.
  Provincia? en(double lat, double lon) {
    for (final p in todas) {
      if (_territorios[p.ine]!.contiene(lat, lon)) return p;
    }
    Provincia? cercana;
    var mejor = double.infinity;
    for (final p in todas) {
      final d = _territorios[p.ine]!.distanciaKm(lat, lon, margenKm);
      if (d < mejor) (mejor, cercana) = (d, p);
    }
    return cercana;
  }

  /// Otras provincias a menos de 2 km, de la más cercana a la más lejana.
  List<Provincia> vecinas(double lat, double lon) {
    final propia = en(lat, lon);
    final cerca = <(double, Provincia)>[
      for (final p in todas)
        if (p != propia)
          if (_territorios[p.ine]!.distanciaKm(lat, lon, cercaDelLimiteKm) case final d when d.isFinite) (d, p),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final (_, p) in cerca) p];
  }

  /// Separa las guardias de la provincia del usuario de las de otras provincias.
  Reparto repartir(double lat, double lon, List<Guardia> guardias) {
    final provincia = en(lat, lon);
    final propias = <Guardia>[];
    final otras = <Provincia, List<Guardia>>{};
    for (final g in guardias) {
      final f = g.farmacia;
      final suya = f.tieneCoordenadas ? en(f.lat!, f.lon!) : null;
      if (suya == null || suya == provincia) {
        propias.add(g);
      } else {
        (otras[suya] ??= []).add(g);
      }
    }
    return Reparto(provincia: provincia, vecinas: vecinas(lat, lon), propias: propias, otras: otras);
  }
}

/// La provincia manda sobre el radio de búsqueda: primero lo suyo y aparte lo de otras provincias.
class Reparto {
  /// Provincia del usuario; null fuera de España.
  final Provincia? provincia;
  final List<Provincia> vecinas;
  final List<Guardia> propias;
  final Map<Provincia, List<Guardia>> otras;

  const Reparto({required this.provincia, required this.vecinas, required this.propias, required this.otras});

  bool get soloEnlace => provincia?.modo == ModoProvincia.enlace;

  /// Hay que enseñar el enlace del colegio: la provincia no tiene turnos en la app, no los hay
  /// para esta fecha, o los que se ven llevan un aviso (respaldo de otro año, zona sin publicar).
  bool mostrarColegio(ResultadoGuardias r) =>
      provincia != null && (soloEnlace || propias.isEmpty || r.aviso != null);
}
