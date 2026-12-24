import 'package:flutter/material.dart';

import '../data/provincias.dart';
import '../data/repository.dart';
import '../models.dart';
import '../tiempo.dart';
import 'provincias.dart';

String _fecha(DateTime d) {
  final m = enMadrid(d);
  return '${m.day}/${m.month}/${m.year}';
}

/// Texto de estado de un ámbito: hasta cuándo hay turnos y si solo una parte de sus zonas los tiene.
String estadoCobertura(Cobertura c, DateTime ahora) {
  if (!c.vigenteEn(ahora)) {
    return c.hasta == null
        ? 'Sin turnos publicados'
        : 'Sin turnos publicados para estas fechas (los últimos, del ${_fecha(c.hasta!)})';
  }
  final hasta = 'Turnos publicados hasta el ${_fecha(c.hasta!)}';
  if (c.parcial) {
    return '$hasta. Solo ${c.zonasConTurnos} de ${c.zonas} zonas tienen turnos publicados para estas fechas.';
  }
  return c.municipal ? '$hasta. Solo el término municipal.' : '$hasta.';
}

/// Lista de ámbitos con su estado (bienvenida y "¿Dónde funciona?").
class ListaCobertura extends StatelessWidget {
  final List<Cobertura> cobertura;
  final DateTime ahora;

  const ListaCobertura({super.key, required this.cobertura, required this.ahora});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Column(
      children: [
        for (final c in cobertura)
          ListTile(
            leading: Icon(
              !c.vigenteEn(ahora)
                  ? Icons.cloud_off_outlined
                  : c.parcial
                      ? Icons.incomplete_circle
                      : Icons.check_circle_outline,
              color: c.vigenteEn(ahora) && !c.parcial ? tema.colorScheme.primary : tema.colorScheme.outline,
            ),
            title: Text(c.ambito),
            subtitle: Text(estadoCobertura(c, ahora)),
          ),
      ],
    );
  }
}

/// Pantalla "¿Dónde funciona?".
class CoberturaPage extends StatefulWidget {
  final GuardiasRepository repositorio;
  final DateTime Function()? reloj;

  const CoberturaPage({super.key, required this.repositorio, this.reloj});

  @override
  State<CoberturaPage> createState() => _CoberturaPageState();
}

class _CoberturaPageState extends State<CoberturaPage> {
  late final DateTime _ahora = (widget.reloj ?? DateTime.now)();
  late final Future<(List<Cobertura>, Provincias)> _datos = () async {
    final cobertura = await widget.repositorio.cobertura(_ahora);
    return (cobertura, await Provincias.cargar());
  }();

  Widget _titulo(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Semantics(header: true, child: Text(t, style: Theme.of(context).textTheme.titleMedium)),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('¿Dónde funciona?')),
      body: FutureBuilder<(List<Cobertura>, Provincias)>(
        future: _datos,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return const Center(child: Text('No se han podido cargar los datos'));
          }
          final (cobertura, provincias) = snap.data!;
          return ListView(
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text(
                  'En toda España. En unas provincias verás los turnos dentro de la app; en las demás, el enlace '
                  'a la web de guardias de su colegio de farmacéuticos.',
                ),
              ),
              for (final grupo in gruposProvincias.entries) ...[
                _titulo(grupo.value),
                for (final p in provincias.todas)
                  if (p.modo == grupo.key)
                    ListTile(
                      title: Text(p.nombre),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => ProvinciaPage(provincia: p, provincias: provincias)),
                      ),
                    ),
              ],
              _titulo('Estado de los turnos cargados'),
              ListaCobertura(cobertura: cobertura, ahora: _ahora),
            ],
          );
        },
      ),
    );
  }
}
