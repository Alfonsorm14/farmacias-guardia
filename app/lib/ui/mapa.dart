import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../location.dart';
import '../models.dart';
import 'guardia_card.dart';

const String urlTeselasIgn =
    'https://www.ign.es/wmts/ign-base?service=WMTS&request=GetTile&version=1.0.0'
    '&layer=IGNBaseTodo&style=default&tilematrixset=GoogleMapsCompatible'
    '&TileMatrix={z}&TileCol={x}&TileRow={y}&format=image/png';
const String atribucionMapa =
    'Mapa base © Instituto Geográfico Nacional (CC BY 4.0 scne.es)';

class MapaGuardias extends StatefulWidget {
  final Ubicacion? ubicacion;
  final (double, double)? centro;
  final List<Guardia> guardias;
  final Map<String, List<Guardia>> otras;

  /// Texto destacado sobre el mapa (aviso de zona o "sin datos para esta fecha").
  final String? aviso;

  const MapaGuardias({
    super.key,
    required this.ubicacion,
    required this.guardias,
    this.centro,
    this.otras = const {},
    this.aviso,
  }) : assert(ubicacion != null || centro != null);

  @override
  State<MapaGuardias> createState() => _MapaGuardiasState();
}

class _MapaGuardiasState extends State<MapaGuardias> {
  bool _fondoIncompleto = false;

  void _falloDeTesela() {
    if (_fondoIncompleto) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_fondoIncompleto) setState(() => _fondoIncompleto = true);
    });
  }

  void _showPharmacy(BuildContext context, Guardia guardia, String? provincia) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (provincia != null)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text('$provincia (otra provincia)'),
                ),
              GuardiaCard(guardia: guardia, ahora: DateTime.now()),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lugar = widget.ubicacion;
    final otras = widget.otras;
    final aviso = widget.aviso;
    final yo = lugar == null ? null : LatLng(lugar.lat, lugar.lon);
    final marcadores = <(Guardia, String?)>[
      for (final g in widget.guardias)
        if (g.farmacia.tieneCoordenadas) (g, null),
      for (final grupo in otras.entries)
        for (final g in grupo.value)
          if (g.farmacia.tieneCoordenadas) (g, grupo.key),
    ];
    final puntos = [
      for (final (g, _) in marcadores) LatLng(g.farmacia.lat!, g.farmacia.lon!),
    ];
    final encuadre = {?yo, ...puntos};
    final centroProvincia = widget.centro;
    final centroMapa =
        yo ??
        puntos.firstOrNull ??
        LatLng(centroProvincia!.$1, centroProvincia.$2);
    final colores = Theme.of(context).colorScheme;
    final mapa = FlutterMap(
      options: MapOptions(
        initialCameraFit: encuadre.length < 2
            ? null
            : CameraFit.bounds(
                bounds: LatLngBounds.fromPoints(encuadre.toList()),
                padding: const EdgeInsets.all(48),
                maxZoom: 16,
              ),
        initialCenter: centroMapa,
        initialZoom: 13,
      ),
      children: [
        // Mapa base de España del IGN (WMTS, CC BY 4.0 scne.es, sin tasas): oficial y apto para
        // una app publicada, a diferencia de tile.openstreetmap.org.
        TileLayer(
          urlTemplate: urlTeselasIgn,
          maxNativeZoom: 19,
          userAgentPackageName: 'es.alfonsorivero.farmacias_guardia',
          errorTileCallback: (_, _, _) => _falloDeTesela(),
        ),
        MarkerLayer(
          markers: [
            if (yo != null)
              Marker(
                point: yo,
                width: 28,
                height: 28,
                child: const Icon(Icons.my_location, color: Colors.blue),
              ),
            for (final (g, provincia) in marcadores)
              Marker(
                point: LatLng(g.farmacia.lat!, g.farmacia.lon!),
                width: 48,
                height: 48,
                child: Semantics(
                  container: true,
                  label:
                      '${g.farmacia.titular.trim().isEmpty ? 'Farmacia en ${g.farmacia.direccion}' : 'Farmacia ${g.farmacia.titular}'}'
                      '${provincia == null ? '' : ', $provincia (otra provincia)'}',
                  button: true,
                  onTap: () => _showPharmacy(context, g, provincia),
                  child: ExcludeSemantics(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _showPharmacy(context, g, provincia),
                      child: Icon(
                        provincia == null
                            ? Icons.local_pharmacy
                            : Icons.local_pharmacy_outlined,
                        color: provincia == null
                            ? colores.primary
                            : colores.tertiary,
                        size: 36,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const RichAttributionWidget(
          attributions: [TextSourceAttribution(atribucionMapa)],
        ),
      ],
    );
    if (aviso == null && otras.isEmpty && !_fondoIncompleto) return mapa;
    return Stack(
      children: [
        mapa,
        Positioned(
          left: 8,
          right: 8,
          top: 8,
          child: Card(
            color: colores.tertiaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_fondoIncompleto)
                    const Text('No se pudo cargar el fondo completo del mapa. Las farmacias siguen visibles.'),
                  if (aviso != null)
                    Row(
                      children: [
                        const Icon(Icons.info_outline),
                        const SizedBox(width: 8),
                        Expanded(child: Text(aviso)),
                      ],
                    ),
                  if (aviso != null && otras.isNotEmpty)
                    const SizedBox(height: 8),
                  if (otras.isNotEmpty)
                    Row(
                      children: [
                        Icon(
                          Icons.local_pharmacy_outlined,
                          color: colores.onTertiaryContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Otra provincia: ${otras.keys.join(', ')}',
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
