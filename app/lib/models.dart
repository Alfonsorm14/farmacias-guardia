/// Modelos de datos de la app de farmacias de guardia.
library;

enum TipoTurno { diurna, nocturna, veinticuatroHoras, localizada, refuerzo }

const avisoRespaldoBaleares =
    'Todavía no se ha publicado el calendario de 2027 para esta fecha. '
    'Se muestra el turno equivalente de 2026. Confírmalo con la farmacia.';

TipoTurno tipoTurnoDesdeCodigo(String codigo) {
  switch (codigo) {
    case 'd':
    case 'diurna':
      return TipoTurno.diurna;
    case 'n':
    case 'nocturna':
      return TipoTurno.nocturna;
    case 'c':
    case '24h':
      return TipoTurno.veinticuatroHoras;
    case 'l':
    case 'localizada':
      return TipoTurno.localizada;
    default:
      return TipoTurno.refuerzo;
  }
}

String etiquetaTipo(TipoTurno tipo) {
  switch (tipo) {
    case TipoTurno.diurna:
      return 'Diurna';
    case TipoTurno.nocturna:
      return 'Nocturna';
    case TipoTurno.veinticuatroHoras:
      return '24 horas';
    case TipoTurno.localizada:
      return 'Localizada';
    case TipoTurno.refuerzo:
      return 'Refuerzo';
  }
}

class Fuente {
  final String id;
  final String editor;
  final String url;
  final String licencia;

  /// La fuente solo cubre un término municipal (Madrid, Zaragoza).
  final bool municipal;

  /// Fecha de la última descarga de la fuente (UTC), si se conoce.
  final DateTime? descargado;

  /// Término municipal de una fuente municipal: polígonos [anillo exterior, huecos...] de [lat, lon].
  final List<List<List<List<double>>>>? termino;

  /// Ámbito para el usuario ("Illes Balears", "Madrid (ciudad)"...).
  final String? ambito;

  const Fuente({
    required this.id,
    required this.editor,
    required this.url,
    required this.licencia,
    this.municipal = false,
    this.descargado,
    this.termino,
    this.ambito,
  });

  /// La nota anterior de Alicante también puede llegar en instantáneas guardadas.
  String get licenciaVisible => licencia == 'Datos proporcionados por el COF de Alicante para uso informativo'
      ? 'Turnos publicados por el Colegio Oficial de Farmacéuticos de Alicante en su web. '
          'Autorización de reutilización solicitada'
      : licencia;
}

/// Estado de los datos de un ámbito (pantalla "¿Dónde funciona?" y bienvenida).
class Cobertura {
  final String ambito;

  /// Último día con turnos publicados (inicio del último turno, UTC).
  final DateTime? hasta;

  /// Zonas (cuadrantes) del ámbito y cuántas tienen turnos publicados cerca de hoy.
  final int zonas;
  final int zonasConTurnos;
  final bool municipal;

  const Cobertura({
    required this.ambito,
    required this.hasta,
    required this.zonas,
    required this.zonasConTurnos,
    this.municipal = false,
  });

  /// Hay turnos publicados para hoy o más adelante.
  bool vigenteEn(DateTime ahora) =>
      hasta != null &&
      !hasta!.isBefore(ahora.subtract(const Duration(days: 1)));

  /// Solo una parte de las zonas tiene turnos publicados para estas fechas (Murcia).
  bool get parcial => zonasConTurnos < zonas;
}

class Farmacia {
  final String id;
  final String titular;
  final String direccion;
  final String? localidad;
  final String? telefono;
  final String? telefonoGuardia;
  final double? lat;
  final double? lon;
  final String? precision;
  final Fuente? fuente;

  const Farmacia({
    required this.id,
    required this.titular,
    required this.direccion,
    this.localidad,
    this.telefono,
    this.telefonoGuardia,
    this.lat,
    this.lon,
    this.precision,
    this.fuente,
  });

  bool get tieneCoordenadas => lat != null && lon != null;

  /// La ubicación es el centro del núcleo de población, no el portal.
  bool get ubicacionAproximada => precision == 'localidad';

  /// Teléfono al que llamar durante la guardia (el específico si existe).
  String? get telefonoParaLlamar => telefonoGuardia ?? telefono;

  /// Título visible de la farmacia: titular si consta, o dirección si la fuente no publica titulares.
  String get nombreVisible =>
      titular.trim().isEmpty ? direccion : 'Farmacia $titular';
}

class Turno {
  final TipoTurno tipo;
  final DateTime inicio; // UTC
  final DateTime fin; // UTC
  final String zona;
  final bool horarioConfirmado;
  final int? respaldoAnio;

  const Turno({
    required this.tipo,
    required this.inicio,
    required this.fin,
    required this.zona,
    required this.horarioConfirmado,
    this.respaldoAnio,
  });

  bool activoEn(DateTime instante) =>
      !instante.isBefore(inicio) && instante.isBefore(fin);
}

class Guardia {
  final Farmacia farmacia;
  final Turno turno;
  /// Nula en una consulta provincial sin un punto de partida.
  final double? distanciaKm;
  final DateTime? datosHasta;

  const Guardia({
    required this.farmacia,
    required this.turno,
    required this.distanciaKm,
    this.datosHasta,
  });
}

/// Resultado de una consulta: cobertura, mensaje y guardias ordenadas.
class ResultadoGuardias {
  /// false = la zona no tiene datos oficiales (comunidad no cubierta aún).
  final bool cobertura;

  /// Disponibilidad de cuadrantes de la localidad elegida, independiente del radio.
  final bool? coberturaLocalidad;

  /// Mensaje para el usuario cuando no hay guardias que mostrar.
  final String? mensaje;
  final List<Guardia> guardias;

  /// Farmacias de guardia en la zona que no se han podido situar en el mapa.
  final List<Farmacia> sinCoordenadas;
  final int? totalSinCoordenadas;

  /// La API puede comunicar solo el total, sin fichas individuales.
  int get numeroSinCoordenadas => totalSinCoordenadas ?? sinCoordenadas.length;

  /// Próximo inicio o fin de turno que puede cambiar el resultado de «Ahora».
  final DateTime? proximoCambio;

  /// Inicio del último turno publicado por las fuentes de la zona (el día hasta el que hay turnos).
  final DateTime? datosHasta;

  /// Aviso cuando la zona de las farmacias más cercanas no tiene turnos publicados para la
  /// fecha y lo que se muestra son guardias de zonas vecinas.
  final String? aviso;

  const ResultadoGuardias({
    required this.cobertura,
    this.coberturaLocalidad,
    required this.guardias,
    this.mensaje,
    this.sinCoordenadas = const [],
    this.totalSinCoordenadas,
    this.proximoCambio,
    this.datosHasta,
    this.aviso,
  });
}
