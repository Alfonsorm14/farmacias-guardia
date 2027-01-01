import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/catalogo_lugares.dart';
import '../data/enlaces_poblacion.dart';
import '../data/preferencias.dart';
import '../data/provincias.dart';
import '../data/repository.dart';
import '../location.dart';
import '../models.dart';
import '../tiempo.dart';
import 'acerca_de.dart';
import 'cobertura.dart';
import 'elegir_lugar.dart';
import 'guardia_card.dart';
import 'mapa.dart';
import 'provincias.dart';

enum Vista { ahora, hoy, manana, pasado, fecha }

class HomePage extends StatefulWidget {
  final GuardiasRepository repositorio;

  /// Ubicación inicial (tests); si es null se intenta el GPS.
  final Ubicacion? ubicacionInicial;

  /// Reloj inyectable para tests (por defecto, la hora actual).
  final DateTime Function()? reloj;

  /// Verificador de conexión inyectable para tests (por defecto, DNS local).
  final Future<bool> Function(Uri)? verificarConexion;

  const HomePage({
    super.key,
    required this.repositorio,
    this.ubicacionInicial,
    this.reloj,
    this.verificarConexion,
  });

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  Ubicacion? _ubicacion;

  /// Provincia elegida a mano, sin coordenadas (entonces no hay [_ubicacion]).
  (Provincia, Provincias)? _elegida;
  String? _errorUbicacion;
  bool _buscandoGps = false;
  Vista _vista = Vista.ahora;
  DateTime?
  _fechaElegida; // día de Madrid elegido en el calendario (Vista.fecha)
  bool _verMapa = false;
  Future<(ResultadoGuardias, Reparto, Provincias, EnlacesPoblacion, Localidad?)>?
      _consulta;
  Timer? _refreshTimer;
  int _queryGeneration = 0;
  int _gpsGeneration = 0;
  bool _foreground = true;

  DateTime _ahora() => (widget.reloj ?? DateTime.now)();

  /// Día elegido para el enlace al colegio en la hora oficial de [provincia], o `null` en «Ahora».
  DateTime? _diaParaProvincia(Provincia? provincia) {
    if (_vista == Vista.ahora) return null;
    final local = enZona(_ahora(), ine: provincia?.ine);
    final hoy = DateTime(local.year, local.month, local.day);
    return switch (_vista) {
      Vista.ahora => null,
      Vista.hoy => hoy,
      Vista.manana => DateTime(hoy.year, hoy.month, hoy.day + 1),
      Vista.pasado => DateTime(hoy.year, hoy.month, hoy.day + 2),
      Vista.fecha => _fechaElegida ?? hoy,
    };
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.ubicacionInicial != null) {
      _fijarUbicacion(widget.ubicacionInicial!);
    } else {
      _usarGps();
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _queryGeneration++;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _refreshTimer?.cancel();
    if (_foreground && (_ubicacion != null || _elegida != null)) {
      setState(_consultar);
    }
  }

  Future<void> _usarGps() async {
    final generation = ++_gpsGeneration;
    bool vigente() => mounted && generation == _gpsGeneration;
    setState(() {
      _buscandoGps = true;
      _errorUbicacion = null;
    });
    try {
      final u = await ubicacionGps();
      if (!vigente()) return;
      _fijarUbicacion(u);
    } catch (e) {
      if (!vigente()) return;
      final error = e is ErrorUbicacion
          ? e.mensaje
          : 'No se pudo obtener la ubicación.';
      // Sin GPS, se vuelve al último lugar o provincia elegidos a mano (si los hay).
      final sinNada = _ubicacion == null && _elegida == null;
      final ultimo = sinNada ? await leerUltimoLugar() : null;
      final provincias = await Provincias.cargar();
      final ultimaProvincia = sinNada && ultimo == null
          ? provincias.porIne(await leerUltimaProvincia())
          : null;
      if (!mounted || generation != _gpsGeneration) return;
      if (ultimo != null || ultimaProvincia != null) {
        if (ultimo != null) {
          _fijarUbicacion(ultimo);
        } else {
          _fijarProvincia(ultimaProvincia!, provincias);
        }
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              '$error Se muestra ${ultimo?.etiqueta ?? ultimaProvincia!.nombre}.',
            ),
          ),
        );
      } else {
        setState(() => _errorUbicacion = error);
      }
    } finally {
      if (vigente()) setState(() => _buscandoGps = false);
    }
  }

  void _fijarUbicacion(Ubicacion u) {
    _gpsGeneration++;
    guardarUltimoLugar(u);
    setState(() {
      _ubicacion = u;
      _elegida = null;
      _buscandoGps = false;
      _errorUbicacion = null;
      _consultar();
    });
  }

  void _fijarProvincia(Provincia p, Provincias provincias) {
    _gpsGeneration++;
    guardarUltimaProvincia(p.ine);
    setState(() {
      _elegida = (p, provincias);
      _ubicacion = null;
      _buscandoGps = false;
      _errorUbicacion = null;
      _consultar();
    });
  }

  void _consultar() {
    _refreshTimer?.cancel();
    final generation = ++_queryGeneration;
    final u = _ubicacion;
    final elegida = _elegida;
    final repositorio = widget.repositorio;
    // La API solo admite consultas desde unas coordenadas. Conserva la ficha
    // del colegio y los atajos a poblaciones cuando se elige una provincia.
    if (u == null && (elegida == null ||
        elegida.$1.modo == ModoProvincia.enlace ||
        repositorio is! SnapshotRepository)) {
      _consulta = null;
      return;
    }
    final ahora = _ahora();
    // "Hoy" es el día natural de España peninsular, aunque el teléfono esté en otra zona.
    final m = enMadrid(ahora);
    final hoy = DateTime(m.year, m.month, m.day);
    final dia = switch (_vista) {
      Vista.ahora => null,
      Vista.hoy => hoy,
      Vista.manana => DateTime(hoy.year, hoy.month, hoy.day + 1),
      Vista.pasado => DateTime(hoy.year, hoy.month, hoy.day + 2),
      Vista.fecha => _fechaElegida ?? hoy,
    };
    _consulta = () async {
      DateTime? proximoCambio;
      try {
        final enlaces = await EnlacesPoblacion.cargar();
        if (elegida != null && repositorio is SnapshotRepository) {
          final (provincia, provincias) = elegida;
          final r = await repositorio.consultarProvincia(
            provincia, provincias, ahora: ahora, dia: dia,
          );
          proximoCambio = r.proximoCambio;
          return (
            r,
            Reparto(provincia: provincia, vecinas: const [], propias: r.guardias, otras: const {}),
            provincias,
            enlaces,
            null,
          );
        }
        final ubicacion = u!;
        final provincias = await Provincias.cargar();
        final municipios = await CatalogoLugares.cargarMunicipios();
        final provinciaPunto =
            provincias.porIne(ubicacion.provinciaIne) ?? provincias.en(ubicacion.lat, ubicacion.lon);
        final poblacion = resolverPoblacion(ubicacion, provinciaPunto, municipios);
        final localidadElegida = ubicacion.nombresLocalidad.isNotEmpty;
        final r = localidadElegida && repositorio is SnapshotRepository
            ? await repositorio.consultarLocalidad(ubicacion, provincias, ahora: ahora, dia: dia)
            : await (dia == null
                ? repositorio.ahora(ubicacion.lat, ubicacion.lon, ahora)
                : repositorio.dia(ubicacion.lat, ubicacion.lon, dia));
        proximoCambio = r.proximoCambio;
        return (
          r,
          provincias.repartir(ubicacion.lat, ubicacion.lon, r.guardias),
          provincias,
          enlaces,
          poblacion,
        );
      } finally {
        if (mounted && generation == _queryGeneration && dia == null && _foreground) {
          _scheduleRefresh(proximoCambio);
        }
      }
    }();
  }

  void _scheduleRefresh(DateTime? next) {
    // Respaldo para datos agotados o una API anterior que no publique el próximo cambio.
    var delay = next?.difference(_ahora()) ?? const Duration(minutes: 1);
    if (delay <= Duration.zero) delay = const Duration(seconds: 1);
    _refreshTimer = Timer(delay, () {
      if (mounted && _foreground && _vista == Vista.ahora) setState(_consultar);
    });
  }

  Future<void> _elegirFecha() async {
    final m = enMadrid(_ahora());
    final hoy = DateTime(m.year, m.month, m.day);
    final f = await showDatePicker(
      context: context,
      // Si la app lleva días abierta, la fecha elegida puede haber quedado antes del primer día.
      initialDate:
          (_fechaElegida == null ||
              _fechaElegida!.isBefore(
                DateTime(hoy.year, hoy.month, hoy.day - 31),
              ))
          ? hoy
          : _fechaElegida!,
      firstDate: DateTime(hoy.year, hoy.month, hoy.day - 31),
      lastDate: DateTime(hoy.year + 1, 12, 31),
      helpText: 'Elegir fecha',
    );
    if (f == null || !mounted) return;
    setState(() {
      _fechaElegida = DateTime(f.year, f.month, f.day);
      _vista = Vista.fecha;
      _consultar();
    });
  }

  void _abrirCobertura() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CoberturaPage(repositorio: widget.repositorio),
      ),
    );
  }

  void _abrirAcercaDe() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AcercaDePage(repositorio: widget.repositorio),
      ),
    );
  }

  Future<void> _elegirLugar() async {
    final elegido = await Navigator.push<Object>(
      context,
      MaterialPageRoute(builder: (_) => ElegirLugarPage(repositorio: widget.repositorio)),
    );
    await _aplicarEleccion(elegido);
  }

  Future<void> _elegirProvincia() async {
    final elegida = await Navigator.push<Object>(
      context,
      MaterialPageRoute(builder: (_) => const ElegirProvinciaPage()),
    );
    await _aplicarEleccion(elegida);
  }

  /// [elegido]: una [Ubicacion], [usarGps] o una [Provincia]; null si no se eligió nada.
  Future<void> _aplicarEleccion(Object? elegido) async {
    if (elegido is Provincia) {
      final provincias = await Provincias.cargar();
      if (mounted) _fijarProvincia(elegido, provincias);
      return;
    }
    if (elegido is! Ubicacion || !mounted) return;
    if (identical(elegido, usarGps) || elegido.etiqueta == usarGps.etiqueta) {
      _usarGps();
    } else {
      _fijarUbicacion(elegido);
    }
  }

  void _abrirProvincia(Provincia p, Provincias provincias) {
    if (p.modo != ModoProvincia.enlace && widget.repositorio is SnapshotRepository) {
      _fijarProvincia(p, provincias);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (pagina) => ProvinciaPage(
          provincia: p,
          provincias: provincias,
          alElegirLugar: (l) {
            Navigator.pop(pagina);
            _fijarUbicacion(l);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final u = _ubicacion;
    final elegida = _elegida;
    final consultaProvincia = elegida != null && elegida.$1.modo != ModoProvincia.enlace &&
        widget.repositorio is SnapshotRepository;
    final permiteFechas = elegida == null || consultaProvincia;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Farmacias de guardia'),
        actions: [
          IconButton(
            tooltip: _verMapa ? 'Ver lista' : 'Ver mapa',
            icon: Icon(_verMapa ? Icons.list : Icons.map_outlined),
            onPressed: u != null || consultaProvincia
                ? () => setState(() => _verMapa = !_verMapa)
                : null,
          ),
          IconButton(
            tooltip: 'Elegir fecha',
            icon: const Icon(Icons.calendar_month_outlined),
            onPressed: permiteFechas ? _elegirFecha : null,
          ),
          PopupMenuButton<String>(
            tooltip: 'Más opciones',
            onSelected: (v) => switch (v) {
              'lugar' => _elegirLugar(),
              'cobertura' => _abrirCobertura(),
              _ => _abrirAcercaDe(),
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'lugar', child: Text('Elegir lugar')),
              PopupMenuItem(
                value: 'cobertura',
                child: Text('¿Dónde funciona?'),
              ),
              PopupMenuItem(
                value: 'acerca',
                child: Text('Fuentes y privacidad'),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          _barraUbicacion(u),
          if (permiteFechas)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final (view, label) in [
                  (Vista.ahora, 'Ahora'),
                  (Vista.hoy, 'Hoy'),
                  (Vista.manana, 'Mañana'),
                  (Vista.pasado, 'Pasado'),
                ])
                  ChoiceChip(
                    showCheckmark: false,
                    label: Text(label),
                    selected: _vista == view,
                    onSelected: (_) => setState(() {
                      _vista = view;
                      _consultar();
                    }),
                  ),
              ],
            ),
          ),
          if (permiteFechas &&
              _vista == Vista.fecha &&
              _fechaElegida != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: InputChip(
                avatar: const Icon(Icons.event, size: 18),
                label: Text(
                  DateFormat(
                    "EEEE d 'de' MMMM 'de' y",
                    'es_ES',
                  ).format(_fechaElegida!),
                ),
                onPressed: _elegirFecha,
                deleteButtonTooltipMessage: 'Quitar fecha',
                onDeleted: () => setState(() {
                  _vista = Vista.ahora;
                  _fechaElegida = null;
                  _consultar();
                }),
              ),
            ),
          Expanded(
            child: elegida != null && !permiteFechas
                ? FichaProvincia(
                    provincia: elegida.$1,
                    provincias: elegida.$2,
                    reloj: _ahora,
                    verificarConexion: widget.verificarConexion,
                    alElegirLugar: _fijarUbicacion,
                  )
                : u == null && elegida == null
                ? _sinUbicacion()
                : _resultados(u, elegida?.$1),
          ),
        ],
      ),
    );
  }

  Widget _barraUbicacion(Ubicacion? u) {
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: ListTile(
        dense: true,
        leading: _buscandoGps
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(u?.esGps == true ? Icons.my_location : Icons.place),
        title: Text(
          _buscandoGps
              ? 'Buscando tu ubicación…'
              : (u?.etiqueta ?? _elegida?.$1.nombre ?? 'Sin ubicación'),
        ),
        trailing: TextButton(
          onPressed: _elegirLugar,
          child: const Text('Cambiar'),
        ),
      ),
    );
  }

  Widget _sinUbicacion() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.location_off_outlined, size: 48),
            const SizedBox(height: 12),
            Text(
              _errorUbicacion ?? 'Necesito tu ubicación para buscar la farmacia de guardia más cercana.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _elegirProvincia,
              icon: const Icon(Icons.map_outlined),
              label: const Text('Elegir provincia'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _usarGps,
              icon: const Icon(Icons.my_location),
              label: const Text('Usar GPS'),
            ),
            TextButton(
              onPressed: _elegirLugar,
              child: const Text('Elegir un lugar'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _resultados(Ubicacion? u, Provincia? elegida) {
    return FutureBuilder<(ResultadoGuardias, Reparto, Provincias, EnlacesPoblacion, Localidad?)>(
      future: _consulta,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return ListView(
            children: [
              _aviso(
                Icons.cloud_off,
                'No se han podido cargar los datos',
                elegida == null ? '${snap.error}' : 'Consulta la web del colegio.',
              ),
              if (elegida != null)
                PanelColegio(
                  provincia: elegida,
                  reloj: _ahora,
                  diaElegido: _diaParaProvincia(elegida),
                  verificarConexion: widget.verificarConexion,
                ),
            ],
          );
        }
        final (r, reparto, provincias, enlaces, poblacion) = snap.data!;
        if (u != null && u.nombresLocalidad.isNotEmpty) {
          return _resultadosLocalidad(u, r, provincias, enlaces, poblacion);
        }
        final provincia = reparto.provincia;
        final poblacionColegio = provincia == null ? null : poblacion;
        final soloOtras = reparto.propias.isEmpty && reparto.otras.isNotEmpty;
        // El aviso habla de «tu zona»: no vale si solo hay farmacias de otra provincia.
        final textoAviso = reparto.soloEnlace || soloOtras ? null : r.aviso;
        final coberturaParcial = elegida?.modo == ModoProvincia.parcial;
        final frontera = provincia == null && u != null
            ? provincias.fronteraCercana(u.lat, u.lon)
            : null;
        final colegio = reparto.mostrarColegio(r) || coberturaParcial ? provincia : frontera;
        final fuera = provincia == null ? _avisoFuera(frontera) : null;
        final detalleParcial = coberturaParcial
            ? _tituloProvincia('Turnos en la app: ${elegida!.alcance ?? 'parte de ${elegida.nombre}'}')
            : null;
        if (_verMapa && (u != null || provincia != null)) {
          final mapa = MapaGuardias(
            ubicacion: u,
            centro: u == null ? provincias.centro(provincia!) : null,
            guardias: reparto.propias,
            otras: {for (final e in reparto.otras.entries) e.key.nombre: e.value},
            aviso: soloOtras
                ? 'Todas las guardias del mapa son de otras provincias.'
                : reparto.soloEnlace
                ? 'Los turnos de ${provincia!.nombre} los publica su colegio.'
                : textoAviso ??
                      (r.guardias.isEmpty && fuera == null
                          ? (r.mensaje ?? 'Sin datos oficiales para esta fecha')
                          : null),
          );
          if (colegio == null && fuera == null && detalleParcial == null && reparto.vecinas.isEmpty) {
            return mapa;
          }
          return Column(
            children: [
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    if (colegio != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                        child: BotonWebColegio(
                          provincia: colegio,
                          poblacion: poblacionColegio,
                          etiqueta: 'Ver colegio',
                          reloj: _ahora,
                          diaElegido: _diaParaProvincia(colegio),
                          enlaces: enlaces,
                          verificarConexion: widget.verificarConexion,
                        ),
                      ),
                    ?fuera,
                    ?detalleParcial,
                    for (final v in reparto.vecinas) _avisoVecina(v, provincias),
                  ],
                ),
              ),
              Expanded(flex: 2, child: mapa),
            ],
          );
        }
        return ListView(
          children: [
            ?fuera,
            if (reparto.soloEnlace || frontera != null)
              PanelColegio(
                provincia: colegio!,
                poblacion: poblacionColegio,
                reloj: _ahora,
                diaElegido: _diaParaProvincia(colegio),
                enlaces: enlaces,
                verificarConexion: widget.verificarConexion,
              ),
            for (final v in reparto.vecinas) _avisoVecina(v, provincias),
            if (textoAviso != null && r.guardias.isNotEmpty)
              Card(
                margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                color: Theme.of(context).colorScheme.tertiaryContainer,
                child: ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: Text(textoAviso),
                  subtitle: const Text(
                    'Antes de desplazarte, llama a las farmacias de tu localidad.',
                  ),
                ),
              ),
            if (provincia != null &&
                !reparto.soloEnlace &&
                reparto.propias.isEmpty)
              _sinTurnosPropios(r, provincia, provincial: elegida != null),
            ?detalleParcial,
            if (colegio != null && !reparto.soloEnlace && frontera == null)
              PanelColegio(
                provincia: colegio,
                poblacion: poblacionColegio,
                reloj: _ahora,
                diaElegido: _diaParaProvincia(colegio),
                enlaces: enlaces,
                verificarConexion: widget.verificarConexion,
              ),
            if (reparto.soloEnlace && reparto.propias.isNotEmpty)
              _tituloProvincia('Farmacias de ${provincia!.nombre}'),
            if (elegida != null)
              ..._porLocalidad(reparto.propias)
            else
              for (final g in reparto.propias)
                GuardiaCard(guardia: g, ahora: _ahora()),
            for (final MapEntry(key: otra, value: guardias)
                in reparto.otras.entries) ...[
              _tituloProvincia('Farmacias de ${otra.nombre} (otra provincia)'),
              for (final g in guardias)
                GuardiaCard(guardia: g, ahora: _ahora()),
            ],
            if (r.numeroSinCoordenadas > 0)
              _unlocatedNotice(
                r,
                reparto.soloEnlace || soloOtras ? 'cerca' : 'en tu zona',
              ),
            if (r.cobertura)
              _pie(
                r,
                provincial: elegida != null,
                conFecha:
                    !reparto.soloEnlace &&
                    r.aviso == null &&
                    reparto.otras.isEmpty,
              )
            else
              Center(
                child: TextButton.icon(
                  icon: const Icon(Icons.public),
                  label: const Text('¿Dónde funciona?'),
                  onPressed: _abrirCobertura,
                ),
              ),
            if (elegida != null) _atajosProvincia(elegida, provincias),
          ],
        );
      },
    );
  }

  Widget _resultadosLocalidad(
    Ubicacion lugar,
    ResultadoGuardias r,
    Provincias provincias,
    EnlacesPoblacion enlaces,
    Localidad? poblacion,
  ) {
    final provincia = provincias.porIne(lugar.provinciaIne) ?? provincias.en(lugar.lat, lugar.lon);
    final ine = provincia?.ine;
    final nombres = lugar.nombresLocalidad.expand((n) => placeKeys(n, ine: ine)).toSet();
    final nombre = lugar.nombresLocalidad.join(' / ');
    final propias = <Guardia>[], cercanas = <Guardia>[];
    for (final guardia in r.guardias) {
      final farmacia = guardia.farmacia;
      if (placeKeys(farmacia.localidad ?? '', ine: ine).any(nombres.contains) &&
          provincias.deFarmacia(farmacia) == provincia) {
        propias.add(guardia);
      } else {
        cercanas.add(guardia);
      }
    }
    cercanas.sort((a, b) => (a.distanciaKm ?? double.infinity)
        .compareTo(b.distanciaKm ?? double.infinity));
    final sinDatos = provincia?.modo == ModoProvincia.enlace || r.coberturaLocalidad != true;
    final mensaje = sinDatos
        ? 'La app no tiene los turnos de $nombre. Consulta la web del colegio'
        : propias.isNotEmpty
            ? null
            : r.mensaje == null
                ? 'No consta guardia en $nombre en los datos oficiales para este momento'
                : '$nombre · ${r.mensaje}';
    final colegio = provincia == null
        ? null
        : PanelColegio(
            provincia: provincia,
            poblacion: poblacion,
            reloj: _ahora,
            diaElegido: _diaParaProvincia(provincia),
            enlaces: enlaces,
            verificarConexion: widget.verificarConexion,
          );
    final avisos = <Widget>[
      if (mensaje != null) _tituloProvincia(mensaje),
      if (sinDatos && colegio != null) colegio,
      if (r.aviso case final aviso?) _tituloProvincia(aviso),
    ];
    final sinSituar = r.numeroSinCoordenadas == 0
        ? null
        : _unlocatedNotice(r, 'en los cuadrantes consultados');
    if (_verMapa) {
      final propiasSinSituar = propias.where((g) => !g.farmacia.tieneCoordenadas);
      final panel = <Widget>[
        ...avisos,
        if (!sinDatos && provincia != null)
          BotonWebColegio(
            provincia: provincia,
            poblacion: poblacion,
            etiqueta: 'Ver colegio',
            reloj: _ahora,
            diaElegido: _diaParaProvincia(provincia),
            enlaces: enlaces,
            verificarConexion: widget.verificarConexion,
          ),
        if (propiasSinSituar.isNotEmpty)
          ExpansionTile(
            title: Text('Guardias en $nombre sin situar en el mapa'),
            children: [
              for (final g in propiasSinSituar) GuardiaCard(guardia: g, ahora: _ahora()),
            ],
          ),
        ?sinSituar,
      ];
      return Column(
        children: [
          if (panel.isNotEmpty)
            Flexible(child: ListView(shrinkWrap: true, children: panel)),
          Expanded(
            flex: 2,
            child: MapaGuardias(
              ubicacion: lugar,
              guardias: propias,
              otras: {if (cercanas.isNotEmpty) 'Cerca de $nombre': cercanas},
            ),
          ),
        ],
      );
    }
    return ListView(
      children: [
        ...avisos,
        if (propias.isNotEmpty) ...[
          _tituloProvincia('Guardias en $nombre'),
          for (final g in propias) GuardiaCard(guardia: g, ahora: _ahora()),
        ],
        if (cercanas.isNotEmpty) ...[
          _tituloProvincia('Cerca de $nombre'),
          for (final g in cercanas) GuardiaCard(guardia: g, ahora: _ahora()),
        ],
        ?sinSituar,
        if (!sinDatos && colegio != null) colegio,
        if (r.cobertura)
          _pie(r, provincial: false, conFecha: false)
        else
          Center(
            child: TextButton.icon(
              icon: const Icon(Icons.public),
              label: const Text('¿Dónde funciona?'),
              onPressed: _abrirCobertura,
            ),
          ),
      ],
    );
  }

  Widget _avisoFuera(Provincia? frontera) => _aviso(
    Icons.public_off,
    frontera == null ? 'Parece que estás fuera de España' : 'Estás junto a la frontera',
    frontera == null
        ? 'La app solo tiene farmacias de guardia de España. Puedes elegir una provincia a mano.'
        : 'La app solo tiene farmacias de España. Provincia española cercana: ${frontera.nombre}.',
    accion: TextButton.icon(
      icon: const Icon(Icons.map_outlined),
      label: const Text('Elegir provincia'),
      onPressed: _elegirProvincia,
    ),
  );

  Iterable<Widget> _porLocalidad(List<Guardia> guardias) sync* {
    final localidades = <String, List<Guardia>>{};
    for (final guardia in guardias) {
      final nombre = guardia.farmacia.localidad ?? 'Localidad no indicada';
      (localidades[nombre] ??= []).add(guardia);
    }
    final nombres = localidades.keys.toList()
      ..sort((a, b) => sinTildes(a).compareTo(sinTildes(b)));
    for (final nombre in nombres) {
      yield _tituloProvincia(nombre);
      for (final guardia in localidades[nombre]!) {
        yield GuardiaCard(guardia: guardia, ahora: _ahora());
      }
    }
  }

  Widget _atajosProvincia(Provincia provincia, Provincias provincias) {
    final lugares = lugaresConDatos.where((l) => provincias.en(l.lat, l.lon) == provincia);
    if (lugares.isEmpty) return const SizedBox.shrink();
    return ExpansionTile(
      title: const Text('Buscar cerca de una población'),
      children: [
        for (final lugar in lugares)
          ListTile(
            leading: const Icon(Icons.place_outlined),
            title: Text(lugar.etiqueta),
            onTap: () => _fijarUbicacion(lugar),
          ),
      ],
    );
  }

  Widget _avisoVecina(Provincia vecina, Provincias provincias) => Card(
    margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
    child: ListTile(
      leading: const Icon(Icons.signpost_outlined),
      title: Text('Estás cerca del límite con ${vecina.nombre}'),
      subtitle: Text('Ver las guardias de ${vecina.nombre}'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _abrirProvincia(vecina, provincias),
    ),
  );

  Widget _tituloProvincia(String texto) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Semantics(
      header: true,
      child: Text(texto, style: Theme.of(context).textTheme.titleMedium),
    ),
  );

  /// Provincia con turnos en la app, pero ninguno para este lugar y esta fecha.
  Widget _sinTurnosPropios(ResultadoGuardias r, Provincia p, {required bool provincial}) {
    if (!r.cobertura || r.guardias.isNotEmpty) {
      return _aviso(
        Icons.travel_explore,
        'Sin turnos de ${p.nombre} en la app para ${provincial ? 'esta fecha' : 'este lugar y esta fecha'}',
        'Consulta la web de guardias de la provincia.',
      );
    }
    final mensaje = r.mensaje ?? 'Sin datos oficiales para esta fecha';
    final String detalle;
    if (r.aviso != null) {
      detalle =
          '${r.aviso!} Antes de desplazarte, llama a las farmacias de tu localidad.';
    } else if (mensaje.startsWith('Aún no')) {
      detalle = 'La fuente oficial todavía no ha publicado los turnos de esa fecha.';
    } else if (mensaje.startsWith('No tenemos')) {
      detalle = 'Los datos de la app no incluyen esa fecha (es anterior a los turnos que tenemos).';
    } else {
      detalle = provincial
          ? 'No hay farmacias de guardia en la app para este momento en ${p.nombre}.'
          : 'La fuente oficial no asigna farmacia de guardia en tu zona para este momento.';
    }
    return _aviso(Icons.event_busy, mensaje, detalle);
  }

  Widget _pie(ResultadoGuardias r, {required bool provincial, required bool conFecha}) {
    final fuentes = {
      for (final g in r.guardias)
        if (g.farmacia.fuente != null)
          '${g.farmacia.fuente!.editor} (${g.farmacia.fuente!.licenciaVisible})',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Text(
        '${widget.repositorio.descripcionDatos}.'
        '${r.datosHasta == null || !conFecha ? '' : ' Turnos oficiales${provincial ? '' : ' de tu zona'} publicados hasta el ${_fechaCorta(r.datosHasta!)}.'}'
        '${fuentes.isEmpty ? '' : ' Fuente: ${fuentes.join('; ')}.'}'
        ' Antes de desplazarte, confirma la guardia por teléfono.',
        style: Theme.of(context).textTheme.bodySmall,
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget _unlocatedNotice(ResultadoGuardias r, String donde) => Card(
    margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    child: r.sinCoordenadas.isEmpty
        ? ListTile(
            leading: const Icon(Icons.not_listed_location_outlined),
            title: Text(
              '${r.numeroSinCoordenadas} de guardia $donde sin situar en el mapa',
            ),
          )
        : ExpansionTile(
            leading: const Icon(Icons.not_listed_location_outlined),
            title: Text(
              '${r.numeroSinCoordenadas} de guardia $donde sin situar en el mapa',
            ),
            children: [
              for (final f in r.sinCoordenadas)
                ListTile(
                  title: Text(f.titular),
                  subtitle: Text([f.direccion, ?f.localidad].join(' · ')),
                  trailing: f.telefonoParaLlamar == null
                      ? null
                      : Text(f.telefonoParaLlamar!),
                ),
            ],
          ),
  );

  String _fechaCorta(DateTime d) {
    final m = enMadrid(d);
    return '${m.day}/${m.month}/${m.year}';
  }

  Widget _aviso(
    IconData icono,
    String titulo,
    String detalle, {
    Widget? accion,
  }) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icono, size: 48),
          const SizedBox(height: 12),
          Text(
            titulo,
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(detalle, textAlign: TextAlign.center),
          if (accion != null) ...[const SizedBox(height: 8), accion],
        ],
      ),
    );
  }
}
