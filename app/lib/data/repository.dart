/// Acceso a los datos: instantánea local (por defecto) o API del backend.
///
/// Si la app se compila con `--dart-define=API_BASE=https://...` usa la API;
/// si no, la instantánea `assets/snapshot.json` incluida en la app.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../location.dart';
import '../models.dart';
import '../tiempo.dart';
import 'catalogo_lugares.dart';
import 'guardias_engine.dart';
import 'provincias.dart';

const String apiBase = String.fromEnvironment('API_BASE');
const double radioPorDefectoKm = 25;

abstract class GuardiasRepository {
  /// Guardias activas en [instante].
  Future<ResultadoGuardias> ahora(double lat, double lon, DateTime instante);

  /// Guardias que se solapan con el día natural [dia] (hora local).
  Future<ResultadoGuardias> dia(double lat, double lon, DateTime dia);

  /// Texto sobre la vigencia de los datos.
  String get descripcionDatos;

  /// Fuentes oficiales de los datos (para la pantalla de atribución).
  Future<List<Fuente>> fuentes();

  /// Estado de los datos por ámbito ("¿Dónde funciona?").
  Future<List<Cobertura>> cobertura(DateTime ahora);

  static GuardiasRepository crear() =>
      apiBase.isEmpty ? SnapshotRepository() : ApiRepository(apiBase);
}


class SnapshotRepository implements GuardiasRepository {
  GuardiasEngine? _engine;
  Future<GuardiasEngine>? _cargando;
  final http.Client _cliente;
  final _provinceIndexes = Expando<Map<String, List<int>>>();

  /// URL opcional de una instantánea publicada (p. ej. GitHub Pages) que la app
  /// descarga al arrancar si es más reciente que la incluida o la guardada.
  final String snapshotUrl;

  SnapshotRepository([GuardiasEngine? engine, http.Client? cliente, String? url])
      : _engine = engine,
        _cliente = cliente ?? http.Client(),
        snapshotUrl = url ?? const String.fromEnvironment('SNAPSHOT_URL');

  Future<File?> _ficheroCache() async {
    try {
      final dir = await getApplicationSupportDirectory();
      return File('${dir.path}/snapshot.json');
    } catch (_) {
      return null; // web o tests sin path_provider
    }
  }

  static DateTime _fecha(String texto) {
    final m = RegExp(r'"generated_at":"([^"]+)"').firstMatch(texto);
    return m == null ? DateTime.fromMillisecondsSinceEpoch(0) : DateTime.parse(m.group(1)!);
  }

  Future<GuardiasEngine> _motor() {
    if (_engine != null) return Future.value(_engine!);
    return _cargando ??= () async {
      final incluido = await rootBundle.loadString('assets/snapshot.json');
      GuardiasEngine? motor;
      final cache = await _ficheroCache();
      if (cache != null && await cache.exists()) {
        // Una copia guardada corrupta o de otro formato no debe bloquear la app:
        // se descarta y se usa la instantánea incluida.
        try {
          final guardado = await cache.readAsString();
          if (_fecha(guardado).isAfter(_fecha(incluido))) {
            motor = await compute(_decodificar, guardado);
          }
        } catch (_) {
          try {
            await cache.delete();
          } catch (_) {}
        }
      }
      final GuardiasEngine elegido = motor ?? await compute(_decodificar, incluido);
      _engine = elegido;
      unawaited(_actualizar(elegido.generado));
      return elegido;
    }();
  }

  /// Descarga una instantánea más reciente y la usa a partir de la siguiente consulta.
  Future<void> _actualizar(DateTime actual) async {
    if (snapshotUrl.isEmpty) return;
    try {
      final r = await _cliente.get(Uri.parse(snapshotUrl)).timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) return;
      final texto = utf8.decode(r.bodyBytes);
      if (!_fecha(texto).isAfter(actual)) return;
      final motor = await compute(_decodificar, texto); // valida antes de usarla
      _engine = motor;
      final cache = await _ficheroCache();
      if (cache != null) {
        // Escritura atómica: primero a un temporal y después se renombra.
        final tmp = File('${cache.path}.tmp');
        await tmp.writeAsString(texto, flush: true);
        await tmp.rename(cache.path);
      }
    } catch (_) {
      // Sin conexión: se sigue con los datos que hay.
    }
  }

  static GuardiasEngine _decodificar(String texto) {
    final json = jsonDecode(texto) as Map<String, dynamic>;
    if (json['version'] != 1) throw FormatException('Versión de instantánea no soportada: ${json['version']}');
    return GuardiasEngine.desdeJson(json);
  }

  @override
  Future<ResultadoGuardias> ahora(double lat, double lon, DateTime instante) async =>
      (await _motor()).consultar(lat: lat, lon: lon, desde: instante, radioKm: radioPorDefectoKm);

  @override
  Future<ResultadoGuardias> dia(double lat, double lon, DateTime dia) async {
    final inicio = inicioDiaMadrid(dia.year, dia.month, dia.day);
    final fin = inicioDiaMadrid(dia.year, dia.month, dia.day + 1);
    return (await _motor()).consultar(lat: lat, lon: lon, desde: inicio, hasta: fin, radioKm: radioPorDefectoKm);
  }

  /// Consulta provincial sin enviar coordenadas ni fingir la posición del usuario.
  Future<ResultadoGuardias> consultarProvincia(
    Provincia provincia,
    Provincias provincias, {
    required DateTime ahora,
    DateTime? dia,
  }) async {
    final motor = await _motor();
    final indices = _provinceIndexes[motor] ??= _indexByProvince(motor, provincias);
    final fuente = indices[provincia.ine] ?? const <int>[];
    return motor.consultarProvincia(
      indices: fuente,
      desde: dia == null ? ahora : inicioDiaMadrid(dia.year, dia.month, dia.day),
      hasta: dia == null ? null : inicioDiaMadrid(dia.year, dia.month, dia.day + 1),
    );
  }

  /// Consulta por radio y añade las guardias sin coordenadas de la localidad elegida.
  Future<ResultadoGuardias> consultarLocalidad(
    Ubicacion lugar,
    Provincias provincias, {
    required DateTime ahora,
    DateTime? dia,
  }) async {
    final motor = await _motor();
    final ine = lugar.provinciaIne ?? provincias.en(lugar.lat, lugar.lon)?.ine;
    final nombres = lugar.nombresLocalidad.expand((n) => placeKeys(n, ine: ine)).toSet();
    final indices = _provinceIndexes[motor] ??= _indexByProvince(motor, provincias);
    return motor.consultar(
      lat: lugar.lat,
      lon: lugar.lon,
      desde: dia == null ? ahora : inicioDiaMadrid(dia.year, dia.month, dia.day),
      hasta: dia == null ? null : inicioDiaMadrid(dia.year, dia.month, dia.day + 1),
      radioKm: radioPorDefectoKm,
      localidadElegida: true,
      propiasSinCoordenadas: (indices[ine] ?? const <int>[]).where((i) {
        final farmacia = motor.farmacias[i];
        return !farmacia.tieneCoordenadas &&
            placeKeys(farmacia.localidad ?? '', ine: ine).any(nombres.contains);
      }),
    );
  }

  /// Disponibilidad del catálogo ya cargado para etiquetar los resultados de búsqueda.
  bool tieneTurnosCerca(Ubicacion lugar) =>
      _engine?.tieneTurnosCerca(lugar.lat, lugar.lon, radioPorDefectoKm) ?? false;

  Future<List<Localidad>> localidadesConTurnos(Provincias provincias, List<Localidad> municipios) async {
    final motor = await _motor();
    final indices = _provinceIndexes[motor] ??= _indexByProvince(motor, provincias);
    final oficiales = {
      for (final m in municipios)
        for (final clave in m.keys) (m.ine, clave): m,
    };
    final lugares = <(String, String), Localidad>{};
    for (final (codigo, farmacias) in indices.entries.map((e) => (e.key, e.value))) {
      for (final i in farmacias) {
        final f = motor.farmacias[i];
        final nombre = f.localidad?.trim();
        if (nombre == null || !motor.tieneTurnos(i)) continue;
        final claves = placeKeys(nombre, ine: codigo);
        if (claves.isEmpty) continue;
        final oficial = claves.map((clave) => oficiales[(codigo, clave)]).nonNulls.firstOrNull;
        if (oficial != null) {
          lugares.putIfAbsent((codigo, oficial.keys.first), () => oficial);
        } else if (f.tieneCoordenadas) {
          lugares.putIfAbsent((codigo, claves.first), () => Localidad(codigo, f.lat!, f.lon!, [nombre]));
        }
      }
    }
    return lugares.values.toList()
      ..sort((a, b) => placeKey(a.nombre).compareTo(placeKey(b.nombre)));
  }

  Map<String, List<int>> _indexByProvince(GuardiasEngine motor, Provincias provincias) {
    final indices = <String, List<int>>{};
    for (final (i, farmacia) in motor.farmacias.indexed) {
      final provincia = provincias.deFarmacia(farmacia);
      if (provincia != null) (indices[provincia.ine] ??= []).add(i);
    }
    return indices;
  }

  @override
  Future<List<Fuente>> fuentes() async => (await _motor()).fuentes;

  @override
  Future<List<Cobertura>> cobertura(DateTime ahora) async => (await _motor()).cobertura(ahora);

  @override
  String get descripcionDatos {
    final e = _engine;
    if (e == null) return 'Datos oficiales incluidos en la app';
    // Último día en que empieza un turno (una guardia nocturna del 31/12 acaba el 1/1).
    final ultimo = e.ultimoInicio;
    final hasta = ultimo == null ? null : enMadrid(ultimo);
    final fmt = hasta == null ? '' : ' (turnos publicados hasta ${hasta.day}/${hasta.month}/${hasta.year})';
    return 'Datos oficiales de ${e.generado.day}/${e.generado.month}/${e.generado.year}$fmt';
  }
}

class ApiRepository implements GuardiasRepository {
  final String base;
  final http.Client _cliente;

  ApiRepository(this.base, [http.Client? cliente]) : _cliente = cliente ?? http.Client();

  Future<Map<String, dynamic>> _get(String ruta, Map<String, String> q) async {
    final uri = Uri.parse(base).replace(path: ruta, queryParameters: q);
    final r = await _cliente.get(uri).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw Exception('Error ${r.statusCode} del servidor');
    return jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
  }

  ResultadoGuardias _convertir(Map<String, dynamic> j) {
    final hasta = j['datos_hasta'] as String?;
    final publicado = hasta == null ? null : DateTime.tryParse(hasta)?.toUtc();
    final guardias = (j['guardias'] as List? ?? []).map((g) {
      final f = g['farmacia'] as Map<String, dynamic>;
      final t = g['turno'] as Map<String, dynamic>;
      final fu = g['fuente'] as Map<String, dynamic>?;
      return Guardia(
        farmacia: Farmacia(
          id: f['id'] as String,
          titular: f['titular'] as String,
          direccion: f['direccion'] as String,
          localidad: f['localidad'] as String?,
          telefono: f['telefono'] as String?,
          telefonoGuardia: f['telefono_guardia'] as String?,
          lat: (f['lat'] as num?)?.toDouble(),
          lon: (f['lon'] as num?)?.toDouble(),
          precision: f['geo_precision'] as String?,
          fuente: fu == null
              ? null
              : Fuente(id: '', editor: fu['publisher'] as String, url: fu['url'] as String, licencia: fu['license'] as String),
        ),
        turno: Turno(
          tipo: tipoTurnoDesdeCodigo(t['tipo'] as String),
          inicio: DateTime.parse(t['inicio'] as String).toUtc(),
          fin: DateTime.parse(t['fin'] as String).toUtc(),
          zona: t['zona'] as String,
          horarioConfirmado: t['horario_confirmado'] as bool? ?? true,
          respaldoAnio: t['respaldo_anio'] as int?,
        ),
        distanciaKm: (g['distancia_km'] as num).toDouble(),
        datosHasta: publicado,
      );
    }).toList();
    return ResultadoGuardias(
      cobertura: j['cobertura'] as bool? ?? false,
      mensaje: j['mensaje'] as String?,
      guardias: guardias,
      datosHasta: publicado,
      aviso: j['aviso'] as String?,
      totalSinCoordenadas: j['farmacias_sin_coordenadas'] as int?,
      proximoCambio: DateTime.tryParse(j['proximo_cambio'] as String? ?? '')?.toUtc(),
    );
  }

  @override
  Future<ResultadoGuardias> ahora(double lat, double lon, DateTime instante) async => _convertir(await _get(
      '/v1/guardias', {'lat': '$lat', 'lon': '$lon', 'at': instante.toUtc().toIso8601String(), 'radius_km': '$radioPorDefectoKm'}));

  @override
  Future<ResultadoGuardias> dia(double lat, double lon, DateTime dia) async {
    final f = '${dia.year.toString().padLeft(4, '0')}-${dia.month.toString().padLeft(2, '0')}-${dia.day.toString().padLeft(2, '0')}';
    return _convertir(await _get('/v1/guardias/dia', {'lat': '$lat', 'lon': '$lon', 'fecha': f, 'radius_km': '$radioPorDefectoKm'}));
  }

  @override
  Future<List<Fuente>> fuentes() async {
    final uri = Uri.parse(base).replace(path: '/v1/fuentes');
    final r = await _cliente.get(uri).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw Exception('Error ${r.statusCode} del servidor');
    return [
      for (final f in jsonDecode(utf8.decode(r.bodyBytes)) as List)
        Fuente(
          id: f['source_id'] as String,
          editor: f['publisher'] as String,
          url: f['url'] as String,
          licencia: f['license'] as String,
          municipal: f['municipal'] as bool? ?? false,
          descargado: DateTime.tryParse(f['retrieved_at'] as String? ?? '')?.toUtc(),
        ),
    ];
  }

  @override
  Future<List<Cobertura>> cobertura(DateTime ahora) async {
    final uri = Uri.parse(base).replace(path: '/v1/fuentes');
    final r = await _cliente.get(uri).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw Exception('Error ${r.statusCode} del servidor');
    return [
      for (final f in jsonDecode(utf8.decode(r.bodyBytes)) as List)
        Cobertura(
          ambito: (f['ambito'] ?? f['publisher']) as String,
          hasta: DateTime.tryParse(f['datos_hasta'] as String? ?? '')?.toUtc(),
          zonas: (f['zonas'] as int?) ?? 0,
          zonasConTurnos: (f['zonas_con_turnos'] as int?) ?? 0,
          municipal: f['municipal'] as bool? ?? false,
        ),
    ]..sort((a, b) => a.ambito.compareTo(b.ambito));
  }

  @override
  String get descripcionDatos => 'Datos oficiales en línea';
}
