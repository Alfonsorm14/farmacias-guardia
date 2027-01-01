/// Resolución de direcciones de las webs colegiales por población (clases A–E).
///
/// Todas las plantillas y códigos de municipio proceden de `assets/enlaces_poblacion.json`,
/// emparejados de forma estricta con los municipios del INE (`assets/municipios_ign.json`).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show Uint8List, rootBundle;

import '../location.dart';
import '../tiempo.dart';
import 'catalogo_lugares.dart';
import 'guardias_engine.dart';
import 'provincias.dart';

/// Resultado de resolver qué enlace abrir y si hay que copiar la población al portapapeles.
class AccionEnlace {
  final Uri uri;
  final bool copiarPoblacion;
  final String? textoCopiar;
  final bool esDirecto;

  const AccionEnlace({
    required this.uri,
    this.copiarPoblacion = false,
    this.textoCopiar,
    this.esDirecto = false,
  });
}

class _ConfigProvinciaEnlace {
  final String? plantilla;
  final bool sinCodigoPoblacion;
  final Map<String, String> codigos;
  final Map<String, String> plantillasEspeciales;
  final Map<String, String> pdfs;

  const _ConfigProvinciaEnlace({
    this.plantilla,
    this.sinCodigoPoblacion = false,
    this.codigos = const {},
    this.plantillasEspeciales = const {},
    this.pdfs = const {},
  });

  factory _ConfigProvinciaEnlace.desdeJson(Map<String, dynamic> j) =>
      _ConfigProvinciaEnlace(
        plantilla: j['plantilla'] as String?,
        sinCodigoPoblacion: j['sin_codigo_poblacion'] as bool? ?? false,
        codigos: (j['codigos'] as Map<String, dynamic>? ?? const {})
            .map((k, v) => MapEntry(k, v as String)),
        plantillasEspeciales:
            (j['plantillas_especiales'] as Map<String, dynamic>? ?? const {})
                .map((k, v) => MapEntry(k, v as String)),
        pdfs: (j['pdfs'] as Map<String, dynamic>? ?? const {})
            .map((k, v) => MapEntry(k, v as String)),
      );
}

class EnlacesPoblacion {
  final String fechaComprobacion;
  final Map<String, _ConfigProvinciaEnlace> _porProvincia;

  const EnlacesPoblacion._(this.fechaComprobacion, this._porProvincia);

  static const EnlacesPoblacion vacio = EnlacesPoblacion._('', {});

  factory EnlacesPoblacion.desdeJson(String texto) {
    final json = jsonDecode(texto) as Map<String, dynamic>;
    final raw = json['provincias'] as Map<String, dynamic>? ?? const {};
    return EnlacesPoblacion._(
      json['fecha_comprobacion'] as String? ?? '',
      {
        for (final e in raw.entries)
          e.key: _ConfigProvinciaEnlace.desdeJson(
            e.value as Map<String, dynamic>,
          ),
      },
    );
  }

  static EnlacesPoblacion? _cargados;

  /// Lee `assets/enlaces_poblacion.json` una sola vez.
  static Future<EnlacesPoblacion> cargar() async => _cargados ??=
      EnlacesPoblacion.desdeJson(
        utf8.decode(
          Uint8List.sublistView(
            await rootBundle.load('assets/enlaces_poblacion.json'),
          ),
        ),
      );

  /// Resuelve el enlace final para [provincia] y [poblacion] en la hora local de la provincia.
  AccionEnlace resolver(
    Provincia provincia, {
    Localidad? poblacion,
    required DateTime ahora,
  }) {
    final baseUri = Uri.parse(provincia.web);
    if (poblacion == null) {
      return AccionEnlace(uri: baseUri);
    }

    final textoCopiar = poblacion.nombres.first;
    final clase = provincia.claseEnlace;
    final cfg = _porProvincia[provincia.ine];
    final local = enZona(ahora, ine: provincia.ine);

    switch (clase) {
      case ClaseEnlace.a:
        if (cfg != null) {
          final claves = _clavesDe(poblacion);
          for (final clave in claves) {
            final especial = cfg.plantillasEspeciales[clave];
            if (especial != null) {
              return AccionEnlace(
                uri: Uri.parse(_aplicarPlantilla(especial, local)),
                esDirecto: true,
              );
            }
          }
          if (cfg.sinCodigoPoblacion && cfg.plantilla != null) {
            return AccionEnlace(
              uri: Uri.parse(_aplicarPlantilla(cfg.plantilla!, local)),
              esDirecto: true,
            );
          }
          if (cfg.plantilla != null) {
            for (final clave in claves) {
              final codigo = cfg.codigos[clave];
              if (codigo != null) {
                return AccionEnlace(
                  uri: Uri.parse(
                    _aplicarPlantilla(cfg.plantilla!, local, codigo: codigo),
                  ),
                  esDirecto: true,
                );
              }
            }
          }
        }
        // Si la población no tiene código verificado, se comporta como B: nunca abre otra población.
        return AccionEnlace(
          uri: baseUri,
          copiarPoblacion: true,
          textoCopiar: textoCopiar,
        );

      case ClaseEnlace.b:
        return AccionEnlace(
          uri: baseUri,
          copiarPoblacion: true,
          textoCopiar: textoCopiar,
        );

      case ClaseEnlace.c:
        if (cfg != null) {
          for (final clave in _clavesDe(poblacion)) {
            final pdf = cfg.pdfs[clave];
            if (pdf != null) {
              return AccionEnlace(
                uri: Uri.parse(_aplicarPlantilla(pdf, local)),
                esDirecto: true,
              );
            }
          }
        }
        return AccionEnlace(uri: baseUri);

      case ClaseEnlace.d:
      case ClaseEnlace.e:
        return AccionEnlace(
          uri: baseUri,
          copiarPoblacion: provincia.tieneBuscador,
          textoCopiar: provincia.tieneBuscador ? textoCopiar : null,
        );

      case null:
        return AccionEnlace(uri: baseUri);
    }
  }

  static List<String> _clavesDe(Localidad poblacion) {
    final out = <String>[];
    for (final nombre in poblacion.nombres) {
      final ks = placeKeys(nombre, ine: poblacion.ine);
      final lista = ks.isNotEmpty ? ks : [placeKey(nombre)];
      for (final k in lista) {
        if (k.isNotEmpty && !out.contains(k)) out.add(k);
      }
    }
    return out;
  }

  static String _aplicarPlantilla(
    String plantilla,
    DateTime local, {
    String? codigo,
  }) {
    final d = '${local.day}';
    final dd = d.padLeft(2, '0');
    final m = '${local.month}';
    final mm = m.padLeft(2, '0');
    final yyyy = '${local.year}';
    var url = plantilla
        .replaceAll('{dd}', dd)
        .replaceAll('{d}', d)
        .replaceAll('{MM}', mm)
        .replaceAll('{m}', m)
        .replaceAll('{yyyy}', yyyy);
    if (codigo != null) {
      url = url.replaceAll('{codigo}', Uri.encodeComponent(codigo));
    }
    return url;
  }
}

/// Resuelve sin conexión el municipio correspondiente a [ubicacion] dentro de [provincia].
///
/// - Si el usuario eligió una población, intenta empatarla con el catálogo oficial del INE
///   para conservar todas sus claves; si no está (p. ej. una pedanía de CartoCiudad),
///   conserva su nombre para mostrarlo en el botón y hacer respaldo tipo B si falta código.
/// - Si solo hay coordenadas (GPS o punto fijo), selecciona el municipio más cercano del IGN
///   dentro de esa misma provincia.
Localidad? resolverPoblacion(
  Ubicacion? ubicacion,
  Provincia? provincia,
  List<Localidad> municipios,
) {
  if (ubicacion == null || provincia == null) return null;
  final ine = provincia.ine;
  final deProvincia = [for (final m in municipios) if (m.ine == ine) m];

  if (ubicacion.nombresLocalidad.isNotEmpty) {
    final buscadas = ubicacion.nombresLocalidad
        .expand((n) => placeKeys(n, ine: ine))
        .toSet();
    if (buscadas.isNotEmpty) {
      final exactos = [
        for (final m in deProvincia)
          if (m.keys.any(buscadas.contains)) m,
      ];
      if (exactos.length == 1) return exactos.single;
    }
    return Localidad(ine, ubicacion.lat, ubicacion.lon, ubicacion.nombresLocalidad);
  }

  if (!ubicacion.esGps && ubicacion.etiqueta.trim().isNotEmpty) {
    final primeraParte = ubicacion.etiqueta.split(',').first.trim();
    final buscadas = placeKeys(primeraParte, ine: ine).toSet();
    if (buscadas.isNotEmpty) {
      final exactos = [
        for (final m in deProvincia)
          if (m.keys.any(buscadas.contains)) m,
      ];
      if (exactos.length == 1) return exactos.single;
    }
  }

  if (deProvincia.isEmpty) return null;
  Localidad? cercano;
  var mejor = double.infinity;
  for (final m in deProvincia) {
    final d = distanciaKm(ubicacion.lat, ubicacion.lon, m.lat, m.lon);
    if (d < mejor) {
      mejor = d;
      cercano = m;
    }
  }
  return cercano;
}

/// Comprueba de forma rápida si hay resolución de red para abrir [uri].
///
/// En `flutter test` devuelve `true` para no depender de DNS en pruebas unitarias,
/// salvo que el test inyecte un verificador propio.
Future<bool> hayConexionPara(Uri uri) async {
  if (Platform.environment.containsKey('FLUTTER_TEST')) return true;
  if (uri.host.isEmpty) return true;
  try {
    final direcciones = await InternetAddress.lookup(
      uri.host,
    ).timeout(const Duration(seconds: 3));
    return direcciones.isNotEmpty;
  } catch (_) {
    return false;
  }
}
