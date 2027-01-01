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

/// Aviso corto en vista «Ahora» cuando la guardia vigente puede ser la iniciada el día anterior.
const avisoCambioTurno =
    'Mira la hora: hasta el cambio de turno sigue de guardia la farmacia del día anterior';

/// Aviso cuando el usuario elige un día en una web comprobada que siempre enseña hoy (Tarragona).
const avisoSinFechaEnlace =
    'Esta web no admite fecha en el enlace: enseña la guardia de hoy.';

/// Aviso cuando el usuario elige un día en una web que no admite fecha en el enlace (C3).
String avisoElegirDiaEnWeb(DateTime fecha) =>
    'Elige el día ${formatoFechaEnlace(fecha)} en la web del colegio';

/// Formatea una fecha como `d/M/yyyy`, en línea con el resto de la app.
String formatoFechaEnlace(DateTime fecha) =>
    '${fecha.day}/${fecha.month}/${fecha.year}';

/// Indica si [plantilla] incluye marcadores de fecha que cambian con el día consultado.
bool plantillaAdmiteFecha(String plantilla) =>
    plantilla.contains('{yyyy}') ||
    plantilla.contains('{MM}') ||
    plantilla.contains('{m}') ||
    plantilla.contains('{dd}') ||
    plantilla.contains('{d}');

/// Resultado de resolver qué enlace abrir y si hay que copiar la población al portapapeles.
class AccionEnlace {
  final Uri uri;
  final bool copiarPoblacion;
  final String? textoCopiar;
  final bool esDirecto;
  final bool admiteFecha;
  final DateTime? fecha;
  final String? etiqueta;
  final bool destacada;

  const AccionEnlace({
    required this.uri,
    this.copiarPoblacion = false,
    this.textoCopiar,
    this.esDirecto = false,
    this.admiteFecha = false,
    this.fecha,
    this.etiqueta,
    this.destacada = true,
  });
}

/// Conjunto ordenado de acciones y aviso para el panel de enlace al colegio.
class PlanEnlace {
  final List<AccionEnlace> acciones;
  final String? aviso;

  const PlanEnlace({required this.acciones, this.aviso});

  AccionEnlace get principal => acciones.first;
}

class _ConfigProvinciaEnlace {
  final String? plantilla;
  final bool sinCodigoPoblacion;
  final bool muestraVigenteAhora;
  final Map<String, String> codigos;
  final Map<String, String> plantillasEspeciales;
  final Map<String, String> pdfs;

  const _ConfigProvinciaEnlace({
    this.plantilla,
    this.sinCodigoPoblacion = false,
    this.muestraVigenteAhora = false,
    this.codigos = const {},
    this.plantillasEspeciales = const {},
    this.pdfs = const {},
  });

  factory _ConfigProvinciaEnlace.desdeJson(Map<String, dynamic> j) =>
      _ConfigProvinciaEnlace(
        plantilla: j['plantilla'] as String?,
        sinCodigoPoblacion: j['sin_codigo_poblacion'] as bool? ?? false,
        muestraVigenteAhora: j['muestra_vigente_ahora'] as bool? ?? false,
        codigos: (j['codigos'] as Map<String, dynamic>? ?? const {})
            .map((k, v) => MapEntry(k, v as String)),
        plantillasEspeciales:
            (j['plantillas_especiales'] as Map<String, dynamic>? ?? const {})
                .map((k, v) => MapEntry(k, v as String)),
        pdfs: (j['pdfs'] as Map<String, dynamic>? ?? const {})
            .map((k, v) => MapEntry(k, v as String)),
      );
}

class _PlantillaDirecta {
  final String plantilla;
  final String? codigo;
  final bool muestraVigenteAhora;

  const _PlantillaDirecta(
    this.plantilla, {
    this.codigo,
    this.muestraVigenteAhora = false,
  });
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

  /// Versión en caché si ya se ha cargado el asset.
  static EnlacesPoblacion? get enCache => _cargados;

  /// Lee `assets/enlaces_poblacion.json` una sola vez.
  static Future<EnlacesPoblacion> cargar() async => _cargados ??=
      EnlacesPoblacion.desdeJson(
        utf8.decode(
          Uint8List.sublistView(
            await rootBundle.load('assets/enlaces_poblacion.json'),
          ),
        ),
      );

  /// Resuelve el plan completo (uno o dos botones y aviso) para [provincia] y [poblacion].
  ///
  /// - Si [diaElegido] es `null`, corresponde a la vista «Ahora» (C1): en webs de clase A
  ///   que admiten fecha y ordenan por día de inicio ofrece hoy y ayer; entre las 00:00 y
  ///   las 10:00 (hora local de la provincia) destaca primero la de ayer.
  /// - Si [diaElegido] no es `null`, corresponde a un día elegido (C2: Hoy, Mañana, Pasado
  ///   o calendario): ofrece un único botón con esa fecha si la web la admite, o avisa de
  ///   que la web enseña la de hoy si no admite fecha.
  PlanEnlace resolverPlan(
    Provincia provincia, {
    Localidad? poblacion,
    required DateTime ahora,
    DateTime? diaElegido,
  }) {
    final local = enZona(ahora, ine: provincia.ine);
    final hoyLocal = DateTime(local.year, local.month, local.day);
    final ayerLocal = DateTime(local.year, local.month, local.day - 1);

    // Vista de un día concreto elegido por el usuario (C2).
    if (diaElegido != null) {
      final fecha = DateTime(diaElegido.year, diaElegido.month, diaElegido.day);
      final accion = resolver(
        provincia,
        poblacion: poblacion,
        ahora: ahora,
        diaElegido: fecha,
      );
      if (accion.admiteFecha) {
        final texto = poblacion != null
            ? 'Ver la guardia de ${poblacion.nombre} del ${formatoFechaEnlace(fecha)} en la web del colegio'
            : 'Ver la guardia del ${formatoFechaEnlace(fecha)} en la web del colegio';
        return PlanEnlace(
          acciones: [
            AccionEnlace(
              uri: accion.uri,
              copiarPoblacion: accion.copiarPoblacion,
              textoCopiar: accion.textoCopiar,
              esDirecto: accion.esDirecto,
              admiteFecha: true,
              fecha: fecha,
              etiqueta: texto,
              destacada: true,
            ),
          ],
        );
      }
      // C3: solo en webs directas de clase A sin fecha comprobadas como «enseña hoy»
      // (Tarragona) se afirma que enseña la guardia de hoy; en el resto se pide elegir el día.
      final muestraHoyComprobado =
          accion.esDirecto && provincia.claseEnlace == ClaseEnlace.a;
      return PlanEnlace(
        acciones: [
          AccionEnlace(
            uri: accion.uri,
            copiarPoblacion: accion.copiarPoblacion,
            textoCopiar: accion.textoCopiar,
            esDirecto: accion.esDirecto,
            admiteFecha: false,
            etiqueta: _etiquetaBase(poblacion),
            destacada: true,
          ),
        ],
        aviso: muestraHoyComprobado
            ? avisoSinFechaEnlace
            : avisoElegirDiaEnWeb(fecha),
      );
    }

    // Vista «Ahora» (C1).
    if (poblacion != null && provincia.claseEnlace == ClaseEnlace.a) {
      final directo = _buscarDirectoClaseA(provincia, poblacion);
      if (directo != null) {
        final admiteFecha = plantillaAdmiteFecha(directo.plantilla);
        if (admiteFecha && !directo.muestraVigenteAhora) {
          final ayerPrimero = local.hour < 10;
          final nombre = poblacion.nombre;
          final accionHoy = AccionEnlace(
            uri: Uri.parse(
              _aplicarPlantilla(
                directo.plantilla,
                hoyLocal,
                codigo: directo.codigo,
              ),
            ),
            esDirecto: true,
            admiteFecha: true,
            fecha: hoyLocal,
            etiqueta:
                'Ver la que empieza hoy, ${formatoFechaEnlace(hoyLocal)}, en $nombre',
            destacada: !ayerPrimero,
          );
          final accionAyer = AccionEnlace(
            uri: Uri.parse(
              _aplicarPlantilla(
                directo.plantilla,
                ayerLocal,
                codigo: directo.codigo,
              ),
            ),
            esDirecto: true,
            admiteFecha: true,
            fecha: ayerLocal,
            etiqueta:
                'Ver la que empezó ayer, ${formatoFechaEnlace(ayerLocal)}, en $nombre',
            destacada: ayerPrimero,
          );
          return PlanEnlace(
            acciones: ayerPrimero
                ? [accionAyer, accionHoy]
                : [accionHoy, accionAyer],
            aviso: avisoCambioTurno,
          );
        }
        // Web directa que ya enseña la guardia vigente o no admite fecha (p. ej. Tarragona).
        final accion = AccionEnlace(
          uri: Uri.parse(
            _aplicarPlantilla(
              directo.plantilla,
              hoyLocal,
              codigo: directo.codigo,
            ),
          ),
          esDirecto: true,
          admiteFecha: admiteFecha,
          fecha: admiteFecha ? hoyLocal : null,
          etiqueta: _etiquetaBase(poblacion),
          destacada: true,
        );
        return PlanEnlace(
          acciones: [accion],
          aviso: admiteFecha ? null : avisoCambioTurno,
        );
      }
    }

    final accion = resolver(
      provincia,
      poblacion: poblacion,
      ahora: ahora,
    );
    return PlanEnlace(
      acciones: [
        AccionEnlace(
          uri: accion.uri,
          copiarPoblacion: accion.copiarPoblacion,
          textoCopiar: accion.textoCopiar,
          esDirecto: accion.esDirecto,
          admiteFecha: accion.admiteFecha,
          fecha: accion.fecha,
          etiqueta: _etiquetaBase(poblacion),
          destacada: true,
        ),
      ],
    );
  }

  /// Resuelve el enlace final para [provincia] y [poblacion] en la fecha indicada
  /// (o en la fecha local de la provincia para [ahora] si [diaElegido] es `null`).
  AccionEnlace resolver(
    Provincia provincia, {
    Localidad? poblacion,
    required DateTime ahora,
    DateTime? diaElegido,
  }) {
    final baseUri = Uri.parse(provincia.web);
    if (poblacion == null) {
      return AccionEnlace(uri: baseUri);
    }

    final textoCopiar = poblacion.nombres.first;
    final clase = provincia.claseEnlace;
    final cfg = _porProvincia[provincia.ine];
    final local = enZona(ahora, ine: provincia.ine);
    final fechaObjetivo = diaElegido != null
        ? DateTime(diaElegido.year, diaElegido.month, diaElegido.day)
        : DateTime(local.year, local.month, local.day);

    switch (clase) {
      case ClaseEnlace.a:
        final directo = _buscarDirectoClaseA(provincia, poblacion);
        if (directo != null) {
          final admiteFecha = plantillaAdmiteFecha(directo.plantilla);
          return AccionEnlace(
            uri: Uri.parse(
              _aplicarPlantilla(
                directo.plantilla,
                fechaObjetivo,
                codigo: directo.codigo,
              ),
            ),
            esDirecto: true,
            admiteFecha: admiteFecha,
            fecha: admiteFecha ? fechaObjetivo : null,
          );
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
              final admiteFecha = plantillaAdmiteFecha(pdf);
              return AccionEnlace(
                uri: Uri.parse(_aplicarPlantilla(pdf, fechaObjetivo)),
                esDirecto: true,
                admiteFecha: admiteFecha,
                fecha: admiteFecha ? fechaObjetivo : null,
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

  _PlantillaDirecta? _buscarDirectoClaseA(
    Provincia provincia,
    Localidad poblacion,
  ) {
    final cfg = _porProvincia[provincia.ine];
    if (cfg == null) return null;
    final claves = _clavesDe(poblacion);
    for (final clave in claves) {
      final especial = cfg.plantillasEspeciales[clave];
      if (especial != null) {
        return _PlantillaDirecta(
          especial,
          muestraVigenteAhora: cfg.muestraVigenteAhora,
        );
      }
    }
    if (cfg.sinCodigoPoblacion && cfg.plantilla != null) {
      return _PlantillaDirecta(
        cfg.plantilla!,
        muestraVigenteAhora: cfg.muestraVigenteAhora,
      );
    }
    if (cfg.plantilla != null) {
      for (final clave in claves) {
        final codigo = cfg.codigos[clave];
        if (codigo != null) {
          return _PlantillaDirecta(
            cfg.plantilla!,
            codigo: codigo,
            muestraVigenteAhora: cfg.muestraVigenteAhora,
          );
        }
      }
    }
    return null;
  }

  static String _etiquetaBase(Localidad? poblacion) => poblacion != null
      ? 'Ver la guardia de ${poblacion.nombre} en la web del colegio'
      : 'Ver farmacias de guardia';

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
