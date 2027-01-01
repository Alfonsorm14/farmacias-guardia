import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../compartir.dart';
import '../models.dart';
import '../tiempo.dart';

String formatoDistancia(double km) => km < 1
    ? '${(km * 1000).round()} m'
    : '${km.toStringAsFixed(km < 10 ? 1 : 0)} km';

String formatoHorario(Turno t) {
  final ini = enMadrid(t.inicio), fin = enMadrid(t.fin);
  final hora = DateFormat('HH:mm', 'es_ES');
  final dia = DateFormat('EEE d', 'es_ES');
  // Urgencia diurna cuyo horario no publica la fuente: solo el día.
  if (t.tipo == TipoTurno.diurna && !t.horarioConfirmado) {
    return '${dia.format(ini)}, horario no publicado';
  }
  final mismoDia =
      ini.year == fin.year && ini.month == fin.month && ini.day == fin.day;
  if (t.tipo == TipoTurno.veinticuatroHoras ||
      fin.difference(ini).inHours >= 24) {
    return '${dia.format(ini)} ${hora.format(ini)} – ${dia.format(fin)} ${hora.format(fin)}';
  }
  return mismoDia
      ? '${dia.format(ini)}, ${hora.format(ini)} – ${hora.format(fin)}'
      : '${dia.format(ini)} ${hora.format(ini)} – ${dia.format(fin)} ${hora.format(fin)}';
}

Uri uriComoLlegar(Farmacia f) {
  if (f.tieneCoordenadas) {
    return Uri.parse(
      'https://www.google.com/maps/dir/?api=1&destination=${f.lat},${f.lon}',
    );
  }
  final q = Uri.encodeComponent('${f.direccion} ${f.localidad ?? ''}');
  return Uri.parse('https://www.google.com/maps/search/?api=1&query=$q');
}

/// Texto para copiar y pegar (WhatsApp, SMS...) con los datos de la guardia.
String textoGuardia(Guardia g) {
  final f = g.farmacia;
  final t = g.turno;
  final cabecera = f.titular.trim().isEmpty
      ? 'Farmacia de guardia'
      : t.respaldoAnio == null
          ? 'Farmacia de guardia: ${f.titular}'
          : 'Farmacia: ${f.titular}';
  return [
    if (t.respaldoAnio != null) avisoRespaldoBaleares,
    cabecera,
    [f.direccion, if (f.localidad != null) f.localidad!].join(', '),
    if (f.telefonoParaLlamar != null) 'Tel. ${f.telefonoParaLlamar}',
    '${etiquetaTipo(t.tipo)}: ${formatoHorario(t)}${t.horarioConfirmado ? '' : ' (horario orientativo)'}',
    uriComoLlegar(f).toString(),
  ].join('\n');
}

class GuardiaCard extends StatelessWidget {
  final Guardia guardia;
  final DateTime ahora;

  const GuardiaCard({super.key, required this.guardia, required this.ahora});

  @override
  Widget build(BuildContext context) {
    final f = guardia.farmacia;
    final t = guardia.turno;
    final activa = t.activoEn(ahora.toUtc());
    final tema = Theme.of(context);
    final tel = f.telefonoParaLlamar;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    f.nombreVisible,
                    style: tema.textTheme.titleMedium,
                  ),
                ),
                if (guardia.distanciaKm case final distancia?)
                  Text(
                    formatoDistancia(distancia),
                    style: tema.textTheme.labelLarge,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            if (f.titular.trim().isEmpty) ...[
              if (f.localidad case final loc?) Text(loc),
            ] else
              Text(
                [f.direccion, if (f.localidad != null) f.localidad!].join(' · '),
              ),
            if (f.fuente case final fuente?)
              Text(
                'Fuente: ${fuente.editor}'
                '${guardia.datosHasta == null ? '' : ' · Turnos de la fuente publicados hasta el ${DateFormat('d/M/y', 'es_ES').format(enMadrid(guardia.datosHasta!))}'}',
                style: tema.textTheme.bodySmall,
              ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                Chip(
                  visualDensity: VisualDensity.compact,
                  avatar: Icon(
                    activa && t.respaldoAnio == null ? Icons.check_circle : Icons.schedule,
                    size: 18,
                  ),
                  label: Text('${etiquetaTipo(t.tipo)} · ${formatoHorario(t)}'),
                ),
                if (t.respaldoAnio != null)
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text('Respaldo ${t.respaldoAnio}'),
                  ),
                if (!t.horarioConfirmado && t.tipo != TipoTurno.diurna)
                  const Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text('Horario orientativo'),
                  ),
                if (f.ubicacionAproximada)
                  const Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text('Ubicación aproximada'),
                  ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (tel != null)
                  TextButton.icon(
                    onPressed: () => launchUrl(Uri(scheme: 'tel', path: tel)),
                    icon: const Icon(Icons.call),
                    label: Text(tel),
                  ),
                IconButton(
                  tooltip: 'Compartir',
                  icon: const Icon(Icons.share_outlined),
                  onPressed: () async {
                    final texto = textoGuardia(guardia);
                    if (await compartirTexto(texto)) return;
                    // Sin selector del sistema: se copia al portapapeles.
                    await Clipboard.setData(ClipboardData(text: texto));
                    if (context.mounted) {
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        const SnackBar(
                          content: Text('Datos de la farmacia copiados'),
                        ),
                      );
                    }
                  },
                ),
                TextButton.icon(
                  onPressed: () => launchUrl(
                    uriComoLlegar(f),
                    mode: LaunchMode.externalApplication,
                  ),
                  icon: const Icon(Icons.directions),
                  label: const Text('Cómo llegar'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
