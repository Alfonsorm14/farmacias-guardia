import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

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

class BotonWebColegio extends StatelessWidget {
  final Provincia provincia;
  final String etiqueta;

  const BotonWebColegio({
    super.key,
    required this.provincia,
    this.etiqueta = 'Ver farmacias de guardia',
  });

  @override
  Widget build(BuildContext context) => FilledButton.icon(
        onPressed: () => _abrir(context, Uri.parse(provincia.web), 'No se pudo abrir ${provincia.web}'),
        icon: const Icon(Icons.open_in_new),
        label: Text(etiqueta),
      );
}

/// Colegio de una provincia: nombre, web de guardias y teléfono. Se ve también sin conexión.
class PanelColegio extends StatelessWidget {
  final Provincia provincia;

  const PanelColegio({super.key, required this.provincia});

  @override
  Widget build(BuildContext context) {
    final telefono = provincia.telefono;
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
              child: Text(provincia.colegio, style: Theme.of(context).textTheme.titleMedium),
            ),
            const SizedBox(height: 8),
            Text(
              provincia.modo == ModoProvincia.enlace
                  ? 'Los turnos de esta provincia los publica su colegio de farmacéuticos.'
                  : 'Consulta también la web oficial de guardias de esta provincia.',
            ),
            const SizedBox(height: 12),
            BotonWebColegio(provincia: provincia),
            if (telefono != null) ...[
              const SizedBox(height: 12),
              Text('Teléfono del colegio: $telefono'),
              const SizedBox(height: 4),
              OutlinedButton.icon(
                onPressed: () => _abrir(context, Uri(scheme: 'tel', path: telefono), 'No se pudo llamar al $telefono'),
                icon: const Icon(Icons.call),
                label: const Text('Llamar al colegio'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Una provincia elegida a mano: su colegio y, si hay turnos en la app, cómo llegar a ellos.
class FichaProvincia extends StatelessWidget {
  final Provincia provincia;
  final Provincias provincias;

  /// Si se indica, se ofrecen las poblaciones de la provincia con turnos en la app.
  final ValueChanged<Ubicacion>? alElegirLugar;

  const FichaProvincia({super.key, required this.provincia, required this.provincias, this.alElegirLugar});

  @override
  Widget build(BuildContext context) => ListView(
        children: [
          PanelColegio(provincia: provincia),
          if (provincia.modo != ModoProvincia.enlace) ...[
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text('Para ver los turnos en la app, usa el GPS o busca tu población en «Elegir lugar».'),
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
  final ValueChanged<Ubicacion>? alElegirLugar;

  const ProvinciaPage({super.key, required this.provincia, required this.provincias, this.alElegirLugar});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(provincia.nombre)),
        body: FichaProvincia(provincia: provincia, provincias: provincias, alElegirLugar: alElegirLugar),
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
            if (snap.hasError) return const Center(child: Text('No se han podido cargar las provincias'));
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final (provincias, ultima) = snap.data!;
            final encontradas = provincias.todas.where((p) => p.coincide(_texto)).toList();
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
                      if (_texto.trim().isEmpty && ultima != null) _fila(ultima, detalle: 'Última elegida'),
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
