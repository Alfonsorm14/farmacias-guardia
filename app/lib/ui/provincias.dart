import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/catalogo_lugares.dart';
import '../data/enlaces_poblacion.dart';
import '../data/preferencias.dart';
import '../data/provincias.dart';
import '../location.dart';

const Map<ModoProvincia, String> gruposProvincias = {
  ModoProvincia.datos: 'Turnos en la app',
  ModoProvincia.parcial: 'Turnos en parte',
  ModoProvincia.enlace: 'Enlace al colegio',
};

Future<void> _abrir(BuildContext context, Uri uri, String error) async {
  var ok = false;
  try {
    ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    // Sin navegador o sin teléfono: se avisa abajo.
  }
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
  }
}

/// Texto accesible completo del botón de enlace al colegio.
String etiquetaBotonColegio({Localidad? poblacion, String? etiqueta}) {
  if (etiqueta != null) return etiqueta;
  if (poblacion != null) {
    return 'Ver la guardia de ${poblacion.nombre} en la web del colegio';
  }
  return 'Ver farmacias de guardia';
}

Future<void> _ejecutarAccionColegio(
  BuildContext context, {
  required Provincia provincia,
  required AccionEnlace accion,
  Future<bool> Function(Uri)? verificarConexion,
}) async {
  final conectado = await (verificarConexion ?? hayConexionPara)(accion.uri);
  if (!conectado) {
    if (context.mounted) {
      final avisoTel = provincia.telefono != null
          ? ' Puedes llamar al colegio (${provincia.telefono}).'
          : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Sin conexión a Internet.$avisoTel')),
      );
    }
    return;
  }

  if (accion.copiarPoblacion && accion.textoCopiar != null) {
    try {
      await Clipboard.setData(ClipboardData(text: accion.textoCopiar!));
    } catch (_) {
      // Si el portapapeles no está disponible, se continúa abriendo el enlace.
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Hemos copiado "${accion.textoCopiar}". Pégalo en el buscador',
          ),
        ),
      );
    }
  }

  if (!context.mounted) return;
  await _abrir(context, accion.uri, 'No se pudo abrir ${accion.uri}');
}

Future<void> _abrirWebColegio(
  BuildContext context, {
  required Provincia provincia,
  Localidad? poblacion,
  DateTime Function()? reloj,
  DateTime? diaElegido,
  EnlacesPoblacion? enlaces,
  AccionEnlace? accionFija,
  Future<bool> Function(Uri)? verificarConexion,
}) async {
  if (accionFija != null) {
    await _ejecutarAccionColegio(
      context,
      provincia: provincia,
      accion: accionFija,
      verificarConexion: verificarConexion,
    );
    return;
  }
  final catalogo = enlaces ?? await EnlacesPoblacion.cargar();
  final plan = catalogo.resolverPlan(
    provincia,
    poblacion: poblacion,
    ahora: (reloj ?? DateTime.now)(),
    diaElegido: diaElegido,
  );
  if (!context.mounted) return;
  // C4: si hay dos guardias (p. ej. botón corto «Ver colegio» en el mapa en vista «Ahora»),
  // abrir el panel completo con ambos botones y el aviso en lugar de elegir una sola fecha a ciegas.
  if (plan.acciones.length > 1) {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => SafeArea(
        child: SingleChildScrollView(
          child: PanelColegio(
            provincia: provincia,
            poblacion: poblacion,
            reloj: reloj,
            diaElegido: diaElegido,
            enlaces: catalogo,
            verificarConexion: verificarConexion,
          ),
        ),
      ),
    );
    return;
  }
  await _ejecutarAccionColegio(
    context,
    provincia: provincia,
    accion: plan.principal,
    verificarConexion: verificarConexion,
  );
}

class BotonWebColegio extends StatelessWidget {
  final Provincia provincia;
  final Localidad? poblacion;
  final String? etiqueta;
  final DateTime Function()? reloj;
  final DateTime? diaElegido;
  final EnlacesPoblacion? enlaces;
  final AccionEnlace? accion;
  final bool destacado;
  final Future<bool> Function(Uri)? verificarConexion;

  const BotonWebColegio({
    super.key,
    required this.provincia,
    this.poblacion,
    this.etiqueta,
    this.reloj,
    this.diaElegido,
    this.enlaces,
    this.accion,
    this.destacado = true,
    this.verificarConexion,
  });

  @override
  Widget build(BuildContext context) {
    final texto = etiquetaBotonColegio(
      poblacion: poblacion,
      etiqueta: etiqueta ?? accion?.etiqueta,
    );
    void alPulsar() => _abrirWebColegio(
      context,
      provincia: provincia,
      poblacion: poblacion,
      reloj: reloj,
      diaElegido: diaElegido,
      enlaces: enlaces,
      accionFija: accion,
      verificarConexion: verificarConexion,
    );
    final contenido = Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.open_in_new),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              texto,
              textAlign: TextAlign.center,
              softWrap: true,
            ),
          ),
        ],
      ),
    );
    return destacado
        ? FilledButton(onPressed: alPulsar, child: contenido)
        : OutlinedButton(onPressed: alPulsar, child: contenido);
  }
}

/// Colegio de una provincia: nombre, web de guardias y teléfono. Se ve también sin conexión.
class PanelColegio extends StatelessWidget {
  final Provincia provincia;
  final Localidad? poblacion;
  final DateTime Function()? reloj;
  final DateTime? diaElegido;
  final EnlacesPoblacion? enlaces;
  final Future<bool> Function(Uri)? verificarConexion;
  final VoidCallback? alElegirPoblacion;

  const PanelColegio({
    super.key,
    required this.provincia,
    this.poblacion,
    this.reloj,
    this.diaElegido,
    this.enlaces,
    this.verificarConexion,
    this.alElegirPoblacion,
  });

  Widget _construirTarjeta(BuildContext context, EnlacesPoblacion catalogo) {
    final telefono = provincia.telefono;
    final ahora = (reloj ?? DateTime.now)();
    final plan = catalogo.resolverPlan(
      provincia,
      poblacion: poblacion,
      ahora: ahora,
      diaElegido: diaElegido,
    );
    return Card(
      semanticContainer: false, // TalkBack: título, texto y botones por separado
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              container: true,
              header: true,
              child: Text(
                provincia.colegio,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              provincia.modo == ModoProvincia.enlace
                  ? 'Los turnos de esta provincia los publica su colegio de farmacéuticos.'
                  : 'Consulta también la web oficial de guardias de esta provincia.',
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < plan.acciones.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              BotonWebColegio(
                provincia: provincia,
                poblacion: poblacion,
                reloj: reloj,
                diaElegido: diaElegido,
                enlaces: catalogo,
                accion: plan.acciones[i],
                destacado: plan.acciones[i].destacada,
                verificarConexion: verificarConexion,
              ),
            ],
            if (plan.aviso case final aviso?) ...[
              const SizedBox(height: 8),
              Semantics(
                container: true,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(
                        Icons.schedule,
                        size: 18,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        aviso,
                        style: Theme.of(context).textTheme.bodySmall,
                        softWrap: true,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (poblacion == null &&
                provincia.modo == ModoProvincia.enlace &&
                alElegirPoblacion != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: alElegirPoblacion,
                icon: const Icon(Icons.location_city_outlined),
                label: const Text('Elegir población'),
              ),
            ],
            if (telefono != null) ...[
              const SizedBox(height: 12),
              Text('Teléfono del colegio: $telefono'),
              const SizedBox(height: 4),
              OutlinedButton(
                onPressed: () => _abrir(
                  context,
                  Uri(scheme: 'tel', path: telefono),
                  'No se pudo llamar al $telefono',
                ),
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.call),
                      SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'Llamar al colegio',
                          textAlign: TextAlign.center,
                          softWrap: true,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final catalogo = enlaces ?? EnlacesPoblacion.enCache;
    if (catalogo != null) {
      return _construirTarjeta(context, catalogo);
    }
    if (poblacion == null || provincia.claseEnlace != ClaseEnlace.a) {
      return _construirTarjeta(context, EnlacesPoblacion.vacio);
    }
    return FutureBuilder<EnlacesPoblacion>(
      future: EnlacesPoblacion.cargar(),
      builder: (context, snap) =>
          _construirTarjeta(context, snap.data ?? EnlacesPoblacion.vacio),
    );
  }
}

/// Una provincia elegida a mano: su colegio y, si hay turnos en la app, cómo llegar a ellos.
class FichaProvincia extends StatelessWidget {
  final Provincia provincia;
  final Provincias provincias;
  final Localidad? poblacion;
  final DateTime Function()? reloj;
  final DateTime? diaElegido;
  final EnlacesPoblacion? enlaces;
  final Future<bool> Function(Uri)? verificarConexion;

  /// Si se indica, se ofrecen las poblaciones de la provincia con turnos en la app
  /// o el selector de población cuando aún no se conoce ninguna.
  final ValueChanged<Ubicacion>? alElegirLugar;

  const FichaProvincia({
    super.key,
    required this.provincia,
    required this.provincias,
    this.poblacion,
    this.reloj,
    this.diaElegido,
    this.enlaces,
    this.verificarConexion,
    this.alElegirLugar,
  });

  Future<void> _elegirPoblacion(BuildContext context) async {
    final elegida = await Navigator.push<Localidad>(
      context,
      MaterialPageRoute(
        builder: (_) => ElegirPoblacionProvinciaPage(provincia: provincia),
      ),
    );
    if (elegida != null && alElegirLugar != null) {
      alElegirLugar!(elegida.ubicacion(provincias));
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
        children: [
          PanelColegio(
            provincia: provincia,
            poblacion: poblacion,
            reloj: reloj,
            diaElegido: diaElegido,
            enlaces: enlaces,
            verificarConexion: verificarConexion,
            alElegirPoblacion:
                alElegirLugar == null ? null : () => _elegirPoblacion(context),
          ),
          if (provincia.modo != ModoProvincia.enlace) ...[
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(
                'Para ver los turnos en la app, usa el GPS o busca tu población en «Elegir lugar».',
              ),
            ),
            if (alElegirLugar != null)
              for (final l in lugaresConDatos)
                if (provincias.en(l.lat, l.lon) == provincia)
                  ListTile(
                    leading: const Icon(Icons.place_outlined),
                    title: Text(l.etiqueta),
                    onTap: () => alElegirLugar!(l),
                  ),
          ],
        ],
      );
}

class ProvinciaPage extends StatelessWidget {
  final Provincia provincia;
  final Provincias provincias;
  final Localidad? poblacion;
  final DateTime Function()? reloj;
  final DateTime? diaElegido;
  final EnlacesPoblacion? enlaces;
  final Future<bool> Function(Uri)? verificarConexion;
  final ValueChanged<Ubicacion>? alElegirLugar;

  const ProvinciaPage({
    super.key,
    required this.provincia,
    required this.provincias,
    this.poblacion,
    this.reloj,
    this.diaElegido,
    this.enlaces,
    this.verificarConexion,
    this.alElegirLugar,
  });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(provincia.nombre)),
        body: FichaProvincia(
          provincia: provincia,
          provincias: provincias,
          poblacion: poblacion,
          reloj: reloj,
          diaElegido: diaElegido,
          enlaces: enlaces,
          verificarConexion: verificarConexion,
          alElegirLugar: alElegirLugar,
        ),
      );
}

/// Selector sin conexión de municipios de una provincia concreta (solo si no se conoce población).
class ElegirPoblacionProvinciaPage extends StatefulWidget {
  final Provincia provincia;

  const ElegirPoblacionProvinciaPage({super.key, required this.provincia});

  @override
  State<ElegirPoblacionProvinciaPage> createState() =>
      _ElegirPoblacionProvinciaPageState();
}

class _ElegirPoblacionProvinciaPageState
    extends State<ElegirPoblacionProvinciaPage> {
  late final Future<List<Localidad>> _municipios =
      CatalogoLugares.cargarMunicipios().then(
        (todos) => [
          for (final m in todos)
            if (m.ine == widget.provincia.ine) m,
        ],
      );
  String _texto = '';

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('Población en ${widget.provincia.nombre}')),
        body: FutureBuilder<List<Localidad>>(
          future: _municipios,
          builder: (context, snap) {
            if (snap.hasError) {
              return const Center(
                child: Text('No se han podido cargar las poblaciones'),
              );
            }
            if (!snap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final q = placeKey(_texto);
            final encontrados = q.isEmpty
                ? snap.data!
                : [
                    for (final m in snap.data!)
                      if (m.keys.any((k) => k.contains(q)) ||
                          placeKey(m.nombre).contains(q))
                        m,
                  ];
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: TextField(
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      labelText: 'Buscar población',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) => setState(() => _texto = v),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: encontrados.isEmpty ? 1 : encontrados.length,
                    itemBuilder: (_, i) {
                      if (encontrados.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('No hay ninguna población con ese nombre.'),
                        );
                      }
                      final m = encontrados[i];
                      return ListTile(
                        leading: const Icon(Icons.place_outlined),
                        title: Text(m.nombre),
                        onTap: () => Navigator.pop(context, m),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      );
}

/// "Elegir provincia": lista con buscador. Devuelve la [Provincia] elegida.
class ElegirProvinciaPage extends StatefulWidget {
  const ElegirProvinciaPage({super.key});

  @override
  State<ElegirProvinciaPage> createState() => _ElegirProvinciaPageState();
}

class _ElegirProvinciaPageState extends State<ElegirProvinciaPage> {
  late final Future<(Provincias, Provincia?)> _datos = () async {
    final p = await Provincias.cargar();
    return (p, p.porIne(await leerUltimaProvincia()));
  }();
  String _texto = '';

  Widget _fila(Provincia p, {String? detalle}) => ListTile(
        leading: const Icon(Icons.map_outlined),
        title: Text(p.nombre),
        subtitle: detalle == null ? null : Text(detalle),
        onTap: () => Navigator.pop(context, p),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Elegir provincia')),
        body: FutureBuilder<(Provincias, Provincia?)>(
          future: _datos,
          builder: (context, snap) {
            if (snap.hasError) {
              return const Center(
                child: Text('No se han podido cargar las provincias'),
              );
            }
            if (!snap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final (provincias, ultima) = snap.data!;
            final encontradas =
                provincias.todas.where((p) => p.coincide(_texto)).toList();
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: TextField(
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      labelText: 'Buscar provincia',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) => setState(() => _texto = v),
                  ),
                ),
                Expanded(
                  child: ListView(
                    children: [
                      if (_texto.trim().isEmpty && ultima != null)
                        _fila(ultima, detalle: 'Última elegida'),
                      for (final p in encontradas) _fila(p),
                      if (encontradas.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('No hay ninguna provincia con ese nombre.'),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      );
}
