import 'dart:async';

import 'package:flutter/material.dart';

import '../data/buscador.dart';
import '../data/catalogo_lugares.dart';
import '../data/provincias.dart';
import '../data/repository.dart';
import '../location.dart';
import 'provincias.dart';

const Ubicacion usarGps = Ubicacion(0, 0, '__gps__');

/// Devuelve un lugar, el selector de GPS o la provincia elegida.
class ElegirLugarPage extends StatefulWidget {
  final BuscadorLugares? buscador;
  final GuardiasRepository? repositorio;

  const ElegirLugarPage({super.key, this.buscador, this.repositorio});

  @override
  State<ElegirLugarPage> createState() => _ElegirLugarPageState();
}

class _ElegirLugarPageState extends State<ElegirLugarPage> {
  late final BuscadorLugares _buscador = widget.buscador ?? BuscadorLugares();
  final _texto = TextEditingController();
  Timer? _espera;
  (CatalogoLugares, Provincias)? _datos;
  List<(Ubicacion, bool)> _resultados = const [];
  int _revision = 0;
  bool _buscando = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final provincias = await Provincias.cargar();
      final municipios = await CatalogoLugares.cargarMunicipios();
      final repositorio = widget.repositorio;
      final locales = repositorio is SnapshotRepository
          ? await repositorio.localidadesConTurnos(provincias, municipios)
          : const <Localidad>[];
      if (!mounted) return;
      setState(() => _datos = (CatalogoLugares(municipios, locales), provincias));
      _alEscribir(_texto.text);
    } catch (_) {
      if (mounted) setState(() => _error = 'No se pudo cargar el catálogo de localidades.');
    }
  }

  @override
  void dispose() {
    _espera?.cancel();
    _texto.dispose();
    super.dispose();
  }

  void _alEscribir(String valor) {
    _espera?.cancel();
    final revision = ++_revision;
    final datos = _datos;
    if (datos == null) return;
    final (catalogo, provincias) = datos;
    final locales = catalogo.buscar(valor);
    final ampliar = locales.isEmpty && placeKey(valor).length >= 3;
    setState(() {
      _error = null;
      _buscando = ampliar;
      _resultados = [
        for (final l in locales) _conTurnos(l.ubicacion(provincias), l.ine, catalogo),
      ];
    });
    if (ampliar) {
      _espera = Timer(const Duration(milliseconds: 350), () => _buscarEnLinea(valor, revision, datos));
    }
  }

  Future<void> _buscarEnLinea(String valor, int revision, (CatalogoLugares, Provincias) datos) async {
    final (catalogo, provincias) = datos;
    try {
      final lugares = await _buscador.buscar(valor);
      if (!mounted || _revision != revision) return;
      final vistos = <(String?, String)>{};
      final resultados = <(Ubicacion, bool)>[];
      for (final lugar in lugares) {
        final ine = provincias.en(lugar.lat, lugar.lon)?.ine;
        final nombre = lugar.nombresLocalidad.firstOrNull ?? lugar.etiqueta;
        final clave = placeKeys(nombre, ine: ine).firstOrNull ?? lugar.etiqueta;
        if (vistos.add((ine, clave))) resultados.add(_conTurnos(lugar, ine, catalogo));
      }
      setState(() {
        _resultados = resultados;
        if (resultados.isEmpty) _error = 'No se encontraron localidades.';
      });
    } catch (_) {
      if (mounted && _revision == revision) {
        setState(() => _error = 'Sin resultados locales. No se pudo ampliar la búsqueda por Internet.');
      }
    } finally {
      if (mounted && _revision == revision) setState(() => _buscando = false);
    }
  }

  (Ubicacion, bool) _conTurnos(Ubicacion lugar, String? ine, CatalogoLugares catalogo) {
    final repo = widget.repositorio;
    final propios = ine != null && catalogo.tieneTurnos(ine, lugar.nombresLocalidad);
    return (lugar, propios || (repo is SnapshotRepository && repo.tieneTurnosCerca(lugar)));
  }

  Future<void> _elegirProvincia() async {
    final provincia = await Navigator.push<Object>(context, MaterialPageRoute(builder: (_) => const ElegirProvinciaPage()));
    if (provincia != null && mounted) Navigator.pop(context, provincia);
  }

  Widget _fila(Ubicacion lugar, bool conTurnos) => ListTile(
    leading: const Icon(Icons.place_outlined),
    title: Text(lugar.etiqueta),
    subtitle: Text(conTurnos ? 'Turnos en la app' : 'Enlace al colegio'),
    onTap: () => Navigator.pop(context, lugar),
  );

  @override
  Widget build(BuildContext context) {
    final datos = _datos;
    final porProvincia = <String, List<Localidad>>{};
    if (datos != null && _texto.text.trim().isEmpty) {
      for (final localidad in datos.$1.conTurnos) {
        (porProvincia[localidad.ine] ??= []).add(localidad);
      }
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Elegir lugar')),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.map_outlined),
            title: const Text('Elegir provincia'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _elegirProvincia,
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: _texto,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Busca una población (p. ej. Tudela)',
                border: OutlineInputBorder(),
              ),
              onChanged: _alEscribir,
              onSubmitted: _alEscribir,
            ),
          ),
          if ((datos == null || _buscando) && _error == null)
            const Center(child: CircularProgressIndicator()),
          if (_error case final error?)
            Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(error)),
          for (final (lugar, conTurnos) in _resultados) _fila(lugar, conTurnos),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.my_location),
            title: const Text('Usar mi ubicación (GPS)'),
            onTap: () => Navigator.pop(context, usarGps),
          ),
          if (datos != null)
            for (final p in datos.$2.todas)
              if (porProvincia[p.ine] case final localidades?)
                ExpansionTile(
                  title: Text(p.nombre),
                  subtitle: const Text('Turnos en la app'),
                  children: [
                    for (final l in localidades) _fila(l.ubicacion(datos.$2), true),
                  ],
                ),
        ],
      ),
    );
  }
}
