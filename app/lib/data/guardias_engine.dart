/// Cálculo de guardias sobre la instantánea local (sin servidor).
///
/// Reproduce las reglas de la API (/v1/guardias y /v1/guardias/dia):
/// - "Sin datos oficiales para esta zona" si no hay farmacias con turnos en el radio.
/// - "Sin datos oficiales para esta fecha" si las hay pero ninguna con turno.
/// - En enero y febrero de 2027, Baleares puede mostrar turnos de 2026 como respaldo señalizado.
library;

import 'dart:math' as math;

import '../models.dart';
import '../tiempo.dart';

const double radioTierraKm = 6371.0;

double distanciaKm(double lat1, double lon1, double lat2, double lon2) {
  final p1 = lat1 * math.pi / 180, p2 = lat2 * math.pi / 180;
  final dp = (lat2 - lat1) * math.pi / 180, dl = (lon2 - lon1) * math.pi / 180;
  final a = math.pow(math.sin(dp / 2), 2) + math.cos(p1) * math.cos(p2) * math.pow(math.sin(dl / 2), 2);
  return radioTierraKm * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

class TurnoIndexado {
  final int farmacia;
  final int zona;
  final int inicioMin;
  final int finMin;
  final TipoTurno tipo;
  final bool exacto;
  final int? respaldoAnio;

  const TurnoIndexado(this.farmacia, this.zona, this.inicioMin, this.finMin, this.tipo, this.exacto, {this.respaldoAnio});
}

class GuardiasEngine {
  final List<Fuente> fuentes;
  final List<Farmacia> farmacias;
  final List<String> zonas;
  final List<TurnoIndexado> turnos; // ordenados por inicio
  final DateTime generado;
  late final Map<int, List<int>> _turnosPorFarmacia;
  late final Map<int, Set<int>> _zonasPorFarmacia;

  /// Periodo publicado por cada fuente: (primer inicio, último fin) en minutos UTC.
  /// (primer inicio, último fin, último inicio) de cada fuente, en minutos UTC.
  late final Map<String, (int, int, int)> _periodoPorFuente;

  /// Periodo publicado por cada zona (cuadrante): (primer inicio, último inicio, último fin), minutos UTC.
  late final Map<(String, int), (int, int, int)> _periodoPorZona;

  /// Inicios de los turnos de cada zona, ordenados (minutos UTC).
  late final Map<(String, int), List<int>> _iniciosPorZona;
  final _fechasOficialesBaleares2027 = <int>{};

  bool tieneTurnos(int indice) => _turnosPorFarmacia.containsKey(indice);

  /// Caja (latMin, lonMin, latMax, lonMax) de las fuentes de un solo municipio: solo respaldo si la
  /// instantánea no trae el polígono del término municipal.
  late final Map<String, (double, double, double, double)> _ambitoMunicipal;

  static const double _margenMunicipalKm = 2.0;

  /// Una zona con turnos a menos de 7 días de la fecha se considera publicada (cuadrantes de fines
  /// de semana o semanales). Igual que ZONE_GAP en backend/api.py.
  static const int _huecoZonaMin = 7 * 24 * 60;
  static const _fuenteBaleares = 'IB-CAIB-2026';
  static const _diaMin = Duration.minutesPerDay;
  static const _desplazamientoRespaldoMin = 365 * _diaMin;
  static final _inicioRespaldoMin = _minutos(inicioDiaMadrid(2027, 1, 1));
  static final _finRespaldoMin = _minutos(inicioDiaMadrid(2027, 3, 1));

  static int _minutos(DateTime d) => d.millisecondsSinceEpoch ~/ 60000;

  // La ventana de enero-febrero tiene días de 24 horas en los dos años.
  static int _inicioDiaRespaldo(int minuto) =>
      minuto - (minuto - _inicioRespaldoMin) % _diaMin;

  GuardiasEngine({
    required this.farmacias,
    required this.zonas,
    required this.turnos,
    required this.generado,
    List<Fuente>? fuentes,
  }) : fuentes = fuentes ?? {for (final f in farmacias) if (f.fuente != null) f.fuente!.id: f.fuente!}.values.toList() {
    _turnosPorFarmacia = {};
    _zonasPorFarmacia = {};
    _periodoPorFuente = {};
    _periodoPorZona = {};
    _iniciosPorZona = {};
    for (var i = 0; i < turnos.length; i++) {
      final t = turnos[i];
      final fid = farmacias[t.farmacia].fuente?.id ?? '';
      final zona = (fid, t.zona);
      final pz = _periodoPorZona[zona];
      _periodoPorZona[zona] = pz == null
          ? (t.inicioMin, t.inicioMin, t.finMin)
          : (math.min(pz.$1, t.inicioMin), math.max(pz.$2, t.inicioMin), math.max(pz.$3, t.finMin));
      (_iniciosPorZona[zona] ??= []).add(t.inicioMin);
      (_turnosPorFarmacia[t.farmacia] ??= []).add(i);
      (_zonasPorFarmacia[t.farmacia] ??= {}).add(t.zona);
      if (fid == _fuenteBaleares && t.inicioMin >= _inicioRespaldoMin && t.inicioMin < _finRespaldoMin) {
        _fechasOficialesBaleares2027.add(_inicioDiaRespaldo(t.inicioMin));
      }
      final p = _periodoPorFuente[fid];
      _periodoPorFuente[fid] = p == null
          ? (t.inicioMin, t.finMin, t.inicioMin)
          : (math.min(p.$1, t.inicioMin), math.max(p.$2, t.finMin), math.max(p.$3, t.inicioMin));
    }
    _ambitoMunicipal = {};
    for (final f in farmacias) {
      final fu = f.fuente;
      if (fu == null || !fu.municipal || !f.tieneCoordenadas) continue;
      final a = _ambitoMunicipal[fu.id];
      _ambitoMunicipal[fu.id] = a == null
          ? (f.lat!, f.lon!, f.lat!, f.lon!)
          : (math.min(a.$1, f.lat!), math.min(a.$2, f.lon!), math.max(a.$3, f.lat!), math.max(a.$4, f.lon!));
    }
    for (final l in _iniciosPorZona.values) {
      l.sort();
    }
  }

  /// ¿Algún turno de la zona empieza en [desde, hasta)?
  bool _hayInicioEntre((String, int) zona, int desde, int hasta) {
    final l = _iniciosPorZona[zona];
    if (l == null || l.isEmpty) return false;
    var lo = 0, hi = l.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (l[mid] < desde) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo < l.length && l[lo] < hasta;
  }

  /// Punto en polígono (par/impar) sobre un anillo de [lat, lon].
  static bool _enAnillo(List<List<double>> anillo, double lat, double lon) {
    var dentro = false;
    for (var i = 0, j = anillo.length - 1; i < anillo.length; j = i++) {
      final yi = anillo[i][0], xi = anillo[i][1], yj = anillo[j][0], xj = anillo[j][1];
      if ((yi > lat) != (yj > lat) && lon < xi + (lat - yi) * (xj - xi) / (yj - yi)) dentro = !dentro;
    }
    return dentro;
  }

  /// ¿El punto está dentro del ámbito de la fuente? (siempre, si no es municipal)
  bool _dentroDeAmbito(Fuente? fuente, double lat, double lon) {
    if (fuente == null || !fuente.municipal) return true;
    final termino = fuente.termino;
    if (termino != null && termino.isNotEmpty) {
      // Término municipal (OpenStreetMap): fijo, no depende de las farmacias de guardia del día.
      return termino.any((pol) =>
          pol.isNotEmpty && _enAnillo(pol.first, lat, lon) && !pol.skip(1).any((h) => _enAnillo(h, lat, lon)));
    }
    final a = _ambitoMunicipal[fuente.id];
    if (a == null) return false;
    final dLat = _margenMunicipalKm / 111.0;
    final dLon = _margenMunicipalKm / (111.0 * math.cos(lat * math.pi / 180));
    return lat >= a.$1 - dLat && lat <= a.$3 + dLat && lon >= a.$2 - dLon && lon <= a.$4 + dLon;
  }

  /// Estado de los datos de cada ámbito en [ahora]: último día publicado y cuántas de sus zonas
  /// tienen turnos a menos de 7 días (en Murcia, la mayoría de agrupaciones solo publica enero).
  List<Cobertura> cobertura(DateTime ahora) {
    final min = ahora.toUtc().millisecondsSinceEpoch ~/ 60000;
    final zonasPorFuente = <String, Set<int>>{};
    for (final entry in _zonasPorFarmacia.entries) {
      final fid = farmacias[entry.key].fuente?.id;
      if (fid != null) (zonasPorFuente[fid] ??= {}).addAll(entry.value);
    }
    final out = <Cobertura>[];
    for (final f in fuentes) {
      final zs = zonasPorFuente[f.id] ?? const <int>{};
      final p = _periodoPorFuente[f.id];
      out.add(Cobertura(
        ambito: f.ambito ?? f.editor,
        hasta: p == null ? null : DateTime.fromMillisecondsSinceEpoch(p.$3 * 60000, isUtc: true),
        zonas: zs.length,
        zonasConTurnos: zs.where((z) => _hayInicioEntre((f.id, z), min - _huecoZonaMin, min + _huecoZonaMin)).length,
        municipal: f.municipal,
      ));
    }
    // Primero los ámbitos con turnos vigentes; dentro de cada grupo, por nombre.
    out.sort((a, b) {
      final va = a.vigenteEn(ahora), vb = b.vigenteEn(ahora);
      if (va != vb) return va ? -1 : 1;
      return a.ambito.compareTo(b.ambito);
    });
    return out;
  }

  /// Inicio del último turno publicado (el día hasta el que hay turnos).
  DateTime? get ultimoInicio => turnos.isEmpty
      ? null
      : DateTime.fromMillisecondsSinceEpoch(turnos.map((t) => t.inicioMin).reduce(math.max) * 60000, isUtc: true);

  /// Fecha del último turno publicado (para avisar de datos caducados).
  DateTime? get ultimoTurno => turnos.isEmpty
      ? null
      : DateTime.fromMillisecondsSinceEpoch(turnos.map((t) => t.finMin).reduce(math.max) * 60000, isUtc: true);

  bool tieneTurnosCerca(double lat, double lon, double radioKm) =>
      _cercanas(lat, lon, radioKm, incluirMunicipales: true).isNotEmpty;

  Map<int, double?> _cercanas(double lat, double lon, double radioKm, {
    bool incluirMunicipales = false,
  }) {
    final out = <int, double?>{};
    for (var i = 0; i < farmacias.length; i++) {
      final f = farmacias[i];
      if (!f.tieneCoordenadas || !_turnosPorFarmacia.containsKey(i)) continue;
      // Las fuentes de un solo municipio no valen fuera de él (Alcalá no es Madrid).
      if (!incluirMunicipales && !_dentroDeAmbito(f.fuente, lat, lon)) continue;
      // Prefiltro barato por caja antes de la distancia exacta.
      if ((f.lat! - lat).abs() > radioKm / 110.0) continue;
      final d = distanciaKm(lat, lon, f.lat!, f.lon!);
      if (d <= radioKm) out[i] = d;
    }
    return out;
  }

  /// Preferencia del cuadrante de un turno para su farmacia (menor es mejor): el de su localidad,
  /// luego el que la contiene y, a igualdad, el de nombre más corto. Igual que
  /// select_best_shift_for_pharmacy en backend/api.py.
  int _puntuacion(int farmacia, TurnoIndexado t) {
    final loc = (farmacias[farmacia].localidad ?? '').trim().toUpperCase();
    final zona = zonas[t.zona].trim().toUpperCase();
    final coincide = loc.isNotEmpty && zona == loc
        ? 0
        : loc.isNotEmpty && zona.contains(loc)
            ? 1
            : 3;
    return coincide * 100000 + zonas[t.zona].length;
  }

  Turno _turno(TurnoIndexado t) => Turno(
        tipo: t.tipo,
        inicio: DateTime.fromMillisecondsSinceEpoch(t.inicioMin * 60000, isUtc: true),
        fin: DateTime.fromMillisecondsSinceEpoch(t.finMin * 60000, isUtc: true),
        zona: zonas[t.zona],
        horarioConfirmado: t.exacto,
        respaldoAnio: t.respaldoAnio,
      );

  /// Guardias cuyo turno se solapa con [desde, hasta). Si desde == hasta, activas en ese instante.
  ResultadoGuardias consultar({
    required double lat,
    required double lon,
    required DateTime desde,
    DateTime? hasta,
    double radioKm = 25,
    List<int>? indicesLocalidad,
    String mensajeSinFecha = 'Sin datos oficiales para esta fecha',
    String mensajeSinPublicar = 'Aún no hay turnos oficiales publicados para esta fecha',
    String mensajeAnterior = 'No tenemos los turnos oficiales de esa fecha',
    String mensajeZonaSinPublicar = 'Sin turnos oficiales publicados para tu zona en esta fecha',
  }) => _consultar(
    {
      ..._cercanas(lat, lon, radioKm, incluirMunicipales: indicesLocalidad != null),
      for (final i in indicesLocalidad ?? const <int>[])
        if (!farmacias[i].tieneCoordenadas && tieneTurnos(i)) i: null,
    },
    desde,
    hasta,
    porProvincia: false,
    indicesLocalidad: indicesLocalidad,
    mensajeSinFecha: mensajeSinFecha,
    mensajeSinPublicar: mensajeSinPublicar,
    mensajeAnterior: mensajeAnterior,
    mensajeZonaSinPublicar: mensajeZonaSinPublicar,
  );

  static int _porDistancia(Guardia a, Guardia b) =>
      (a.distanciaKm ?? double.infinity).compareTo(b.distanciaKm ?? double.infinity);

  /// Turnos de las farmacias de la provincia, sin radio ni punto de partida.
  ResultadoGuardias consultarProvincia({
    required Iterable<int> indices,
    required DateTime desde,
    DateTime? hasta,
  }) => _consultar(
    {
      for (final idx in indices)
        if (_turnosPorFarmacia.containsKey(idx)) idx: null,
    },
    desde,
    hasta,
    porProvincia: true,
    mensajeSinFecha: 'Sin datos oficiales para esta fecha',
    mensajeSinPublicar: 'Aún no hay turnos oficiales publicados para esta fecha',
    mensajeAnterior: 'No tenemos los turnos oficiales de esa fecha',
    mensajeZonaSinPublicar: 'Sin turnos oficiales publicados para tu zona en esta fecha',
  );

  ResultadoGuardias _consultar(
    Map<int, double?> cercanas,
    DateTime desde,
    DateTime? hasta, {
    required bool porProvincia,
    List<int>? indicesLocalidad,
    required String mensajeSinFecha,
    required String mensajeSinPublicar,
    required String mensajeAnterior,
    required String mensajeZonaSinPublicar,
  }) {
    if (cercanas.isEmpty && (indicesLocalidad == null || indicesLocalidad.isEmpty)) {
      return ResultadoGuardias(
        cobertura: false,
        coberturaLocalidad: indicesLocalidad == null ? null : false,
        mensaje: 'Sin datos oficiales para esta zona',
        guardias: const [],
      );
    }
    final ini = _minutos(desde);
    final fin = _minutos(hasta ?? desde);
    final dia = _inicioDiaRespaldo(ini);
    final hayBaleares = cercanas.keys.any((i) => farmacias[i].fuente?.id == _fuenteBaleares);
    final admiteRespaldo = hayBaleares && dia >= _inicioRespaldoMin && dia < _finRespaldoMin &&
        fin <= dia + _diaMin && !_fechasOficialesBaleares2027.contains(dia);
    final primerDiaRespaldo = _fechasOficialesBaleares2027.contains(dia - _diaMin)
        ? dia
        : math.max(_inicioRespaldoMin, dia - _diaMin);
    TurnoIndexado proyectar(TurnoIndexado t) {
      if (!admiteRespaldo || farmacias[t.farmacia].fuente?.id != _fuenteBaleares ||
          t.inicioMin < primerDiaRespaldo - _desplazamientoRespaldoMin ||
          t.inicioMin >= dia + _diaMin - _desplazamientoRespaldoMin ||
          t.finMin <= dia - _desplazamientoRespaldoMin) {
        return t;
      }
      return TurnoIndexado(t.farmacia, t.zona, t.inicioMin + _desplazamientoRespaldoMin,
          t.finMin + _desplazamientoRespaldoMin, t.tipo, t.exacto, respaldoAnio: 2026);
    }

    bool solapa(TurnoIndexado t) => fin == ini ? (t.inicioMin <= ini && ini < t.finMin) : (t.inicioMin < fin && t.finMin > ini);

    final guardias = <Guardia>[];
    String fuenteDe(int i) => farmacias[i].fuente?.id ?? '';
    Iterable<(String, int)> zonasDe(int i) =>
        (_zonasPorFarmacia[i] ?? const <int>{}).map((z) => (fuenteDe(i), z));
    (String, int) zonaDe(TurnoIndexado t) => (fuenteDe(t.farmacia), t.zona);
    final zonasCercanas = <(String, int)>{};
    final instante = fin == ini;
    // Predicado compartido por guardias visibles, no situadas y cambios futuros.
    bool elegible(TurnoIndexado t) => !instante || t.tipo != TipoTurno.diurna || t.exacto;
    cercanas.forEach((idx, d) {
      zonasCercanas.addAll(zonasDe(idx));
      // Una farmacia citada en varios cuadrantes se muestra una vez (como la API): en "Ahora", un
      // turno por farmacia; en un día, uno por (tipo, inicio). Se elige el cuadrante de su localidad.
      final grupos = <String, TurnoIndexado>{};
      for (final ti in _turnosPorFarmacia[idx]!) {
        final t = proyectar(turnos[ti]);
        if (!solapa(t) || !elegible(t)) continue;
        final clave = instante ? '' : '${t.tipo.index}|${t.inicioMin}';
        final previo = grupos[clave];
        if (previo == null ||
            (t.respaldoAnio == null && previo.respaldoAnio != null) ||
            (t.respaldoAnio == previo.respaldoAnio && _puntuacion(idx, t) < _puntuacion(idx, previo))) {
          grupos[clave] = t;
        }
      }
      for (final t in grupos.values) {
        final farmacia = farmacias[idx];
        final hasta = _periodoPorFuente[farmacia.fuente?.id ?? '']?.$3;
        guardias.add(Guardia(
          farmacia: farmacia, turno: _turno(t), distanciaKm: d,
          datosHasta: hasta == null ? null : DateTime.fromMillisecondsSinceEpoch(hasta * 60000, isUtc: true),
        ));
      }
    });

    final sinCoordenadas = <Farmacia>[];
    var respaldoSinCoordenadas = false;
    for (var i = 0; !porProvincia && i < farmacias.length; i++) {
      if (farmacias[i].tieneCoordenadas || cercanas.containsKey(i)) continue;
      final ts = _turnosPorFarmacia[i];
      if (ts == null) continue;
      final activos = ts.map((ti) => proyectar(turnos[ti]))
          .where((t) => elegible(t) && solapa(t) && zonasCercanas.contains(zonaDe(t)));
      if (activos.isEmpty) continue;
      sinCoordenadas.add(farmacias[i]);
      respaldoSinCoordenadas = respaldoSinCoordenadas || activos.any((t) => t.respaldoAnio != null);
    }

    int? siguiente;
    if (instante) {
      final medianoche = dia + _diaMin;
      if (hayBaleares && medianoche >= _inicioRespaldoMin && medianoche <= _finRespaldoMin) {
        siguiente = medianoche;
      }
      for (final original in turnos) {
        final t = proyectar(original);
        if (!elegible(t)) continue;
        final local = cercanas.containsKey(t.farmacia) ||
            (!porProvincia &&
                !farmacias[t.farmacia].tieneCoordenadas && zonasCercanas.contains(zonaDe(t)));
        if (!local) continue;
        for (final boundary in [t.inicioMin, t.finMin]) {
          if (boundary > ini && (siguiente == null || boundary < siguiente)) siguiente = boundary;
        }
      }
    }

    // Periodo publicado por las fuentes de la zona: distingue "no hay guardia
    // asignada" de "aún no tenemos los turnos de esa fecha".
    final fuentesZona = (indicesLocalidad ?? cercanas.keys).map(fuenteDe).toSet();
    int? publicadoHasta;
    var fechaCubierta = false;
    var antesDeLosDatos = true; // la fecha es anterior al primer turno de todas las fuentes
    final sonda = math.max(ini, fin - 1);
    for (final fid in fuentesZona) {
      final p = _periodoPorFuente[fid];
      if (p == null) continue;
      // "Publicados hasta": inicio del último turno (una nocturna del 31/12 acaba el 1/1).
      publicadoHasta = publicadoHasta == null ? p.$3 : math.max(publicadoHasta, p.$3);
      if (p.$1 <= sonda && ini < p.$2) fechaCubierta = true;
      if (sonda >= p.$1) antesDeLosDatos = false;
    }
    final datosHasta =
        publicadoHasta == null ? null : DateTime.fromMillisecondsSinceEpoch(publicadoHasta * 60000, isUtc: true);

    // ¿La zona de la farmacia más cercana tiene turnos publicados para la fecha? Si no (p. ej.
    // agrupaciones de Murcia con solo enero publicado), lo que se muestra es de zonas vecinas.
    String? aviso;
    if (fechaCubierta && !porProvincia) {
      final ubicadas = cercanas.entries.where((e) => e.value != null);
      final masCercana = ubicadas.isEmpty
          ? null
          : ubicadas.reduce((a, b) => a.value! <= b.value! ? a : b).key;
      final propias = indicesLocalidad != null
          ? _cuadrantesLocalidad(indicesLocalidad)
          : masCercana == null ? const <(String, int)>{} : zonasDe(masCercana).toSet();
      // Yecla publica enero y agosto: marzo no queda cubierto por el intervalo entre ambos.
      final cubiertas = propias.any((z) {
        final p = _periodoPorZona[z];
        return p != null &&
            p.$1 <= sonda &&
            ini < p.$3 &&
            _hayInicioEntre(z, ini - _huecoZonaMin, fin + _huecoZonaMin);
      });
      if (propias.isNotEmpty && !cubiertas) {
        final nombres = (propias.map((z) => zonas[z.$2]).toList()..sort()).join(', ');
        final ultimoFin = propias.map((z) => _periodoPorZona[z]?.$3 ?? 0).reduce(math.max);
        final ultimoInicio = propias.map((z) => _periodoPorZona[z]?.$2 ?? 0).reduce(math.max);
        aviso = ini >= ultimoFin
            ? 'La fuente oficial solo ha publicado los turnos de tu zona ($nombres) hasta el ${_fecha(ultimoInicio)}.'
            : 'La fuente oficial no ha publicado los turnos de tu zona ($nombres) para esta fecha.';
        if (indicesLocalidad == null) {
          aviso += guardias.isEmpty ? ' No hay guardias de zonas cercanas.' : ' Se muestran guardias de zonas cercanas.';
        } else if (guardias.isNotEmpty) {
          aviso += ' Se muestran guardias de zonas cercanas.';
        }
      }
    }

    if (porProvincia) {
      guardias.sort((a, b) {
        final localidad = (a.farmacia.localidad ?? '').compareTo(b.farmacia.localidad ?? '');
        if (localidad != 0) return localidad;
        final inicio = a.turno.inicio.compareTo(b.turno.inicio);
        return inicio != 0 ? inicio : a.farmacia.titular.compareTo(b.farmacia.titular);
      });
    } else if (fin == ini) {
      guardias.sort(_porDistancia);
    } else {
      guardias.sort((a, b) {
        final c = a.turno.inicio.compareTo(b.turno.inicio);
        return c != 0 ? c : _porDistancia(a, b);
      });
    }
    final respaldo = respaldoSinCoordenadas || guardias.any((g) => g.turno.respaldoAnio != null);
    final sinFecha = antesDeLosDatos ? mensajeAnterior : mensajeSinPublicar;
    final mensaje = indicesLocalidad != null
        ? fuentesZona.isEmpty
            ? 'Sin datos oficiales para esta zona'
            : !fechaCubierta ? sinFecha : aviso != null ? mensajeZonaSinPublicar : null
        : guardias.isNotEmpty
            ? null
            : aviso != null ? mensajeZonaSinPublicar : fechaCubierta ? mensajeSinFecha : sinFecha;
    return ResultadoGuardias(
      cobertura: cercanas.isNotEmpty || fuentesZona.isNotEmpty,
      coberturaLocalidad: indicesLocalidad == null ? null : fuentesZona.isNotEmpty,
      mensaje: mensaje,
      guardias: guardias,
      sinCoordenadas: sinCoordenadas,
      proximoCambio: siguiente == null ? null : DateTime.fromMillisecondsSinceEpoch(siguiente * 60000, isUtc: true),
      datosHasta: datosHasta,
      aviso: respaldo
          ? [avisoRespaldoBaleares, if (indicesLocalidad != null && aviso != null) aviso].join(' ')
          : aviso,
    );
  }

  static final _separadorCuadrante = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  /// Un turno aislado puede citar una farmacia fuera de su cuadrante habitual.
  /// Si la fuente identifica la localidad en el cuadrante, se comprueba ese calendario.
  Set<(String, int)> _cuadrantesLocalidad(List<int> indices) {
    String normal(String texto) => texto.toUpperCase().replaceAll(_separadorCuadrante, ' ').trim();

    final nombresPorFuente = <String, Set<String>>{};
    final zonasPorFuente = <String, Set<int>>{};
    for (final i in indices) {
      final farmacia = farmacias[i];
      final fuente = farmacia.fuente?.id ?? '';
      (nombresPorFuente[fuente] ??= {}).addAll(
        (farmacia.localidad ?? '').split('/').map(normal).where((n) => n.length > 2),
      );
      (zonasPorFuente[fuente] ??= {}).addAll(_zonasPorFarmacia[i] ?? const <int>{});
    }

    final cuadrantes = <(String, int)>{};
    for (final MapEntry(key: fuente, value: indicesZona) in zonasPorFuente.entries) {
      final nombres = nombresPorFuente[fuente]!;
      final nombrados = indicesZona.where((i) {
        final etiqueta = ' ${normal(zonas[i])} ';
        return nombres.any((n) => etiqueta.contains(' $n '));
      }).toSet();
      cuadrantes.addAll((nombrados.isEmpty ? indicesZona : nombrados).map((i) => (fuente, i)));
    }
    return cuadrantes;
  }

  /// Día/mes/año (hora de Madrid) del instante [min] (minutos UTC).
  static String _fecha(int min) {
    final d = enMadrid(DateTime.fromMillisecondsSinceEpoch(min * 60000, isUtc: true));
    return '${d.day}/${d.month}/${d.year}';
  }

  /// Las fechas de la base de datos se guardan en UTC sin zona ("2026-10-19 17:23:35.190233").
  static DateTime? _fechaUtc(String texto) =>
      DateTime.tryParse(RegExp(r'(Z|[+-]\d\d:?\d\d)$').hasMatch(texto) ? texto : '${texto}Z')?.toUtc();

  /// Construye el motor desde el JSON de scripts/export_snapshot.py.
  factory GuardiasEngine.desdeJson(Map<String, dynamic> json) {
    for (final key in ['sources', 'pharmacies', 'zones', 'shifts']) {
      if (json[key] is! List || (json[key] as List).isEmpty) {
        throw FormatException('Instantánea sin datos válidos: $key');
      }
    }
    final fuentes = (json['sources'] as List)
        .map((s) => Fuente(
              id: s[0] as String,
              editor: s[1] as String,
              url: s[2] as String,
              licencia: s[3] as String,
              municipal: s.length > 5 && s[5] == true,
              termino: s.length > 6 && s[6] is List
                  ? [
                      for (final pol in s[6] as List)
                        [
                          for (final anillo in pol as List)
                            [for (final pt in anillo as List) [((pt as List)[0] as num).toDouble(), (pt[1] as num).toDouble()]]
                        ]
                    ]
                  : null,
              descargado: s.length > 4 && s[4] is String ? _fechaUtc(s[4] as String) : null,
              ambito: s.length > 7 ? s[7] as String? : null,
            ))
        .toList();
    double? n(Object? v) => v == null ? null : (v as num).toDouble();
    final farmacias = (json['pharmacies'] as List)
        .map((p) => Farmacia(
              id: p[0] as String,
              titular: p[1] as String,
              direccion: p[2] as String,
              localidad: p[3] as String?,
              telefono: p[4] as String?,
              telefonoGuardia: p[5] as String?,
              lat: n(p[6]),
              lon: n(p[7]),
              precision: p[8] as String?,
              fuente: fuentes[p[9] as int],
            ))
        .toList();
    final turnos = (json['shifts'] as List)
        .map((t) => TurnoIndexado(t[0] as int, t[1] as int, t[2] as int, t[3] as int,
            tipoTurnoDesdeCodigo(t[4] as String), (t[5] as int) == 1))
        .toList();
    final zonas = (json['zones'] as List).cast<String>();
    for (final t in turnos) {
      if (t.farmacia < 0 || t.farmacia >= farmacias.length ||
          t.zona < 0 || t.zona >= zonas.length || t.finMin <= t.inicioMin) {
        throw const FormatException('Instantánea con referencias u horarios inválidos');
      }
    }
    return GuardiasEngine(
      fuentes: fuentes,
      farmacias: farmacias,
      zonas: zonas,
      turnos: turnos,
      generado: DateTime.parse(json['generated_at'] as String),
    );
  }
}
