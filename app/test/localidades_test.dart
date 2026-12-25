import 'dart:convert';
import 'dart:io';

import 'package:farmacias_guardia/data/buscador.dart';
import 'package:farmacias_guardia/data/catalogo_lugares.dart';
import 'package:farmacias_guardia/data/guardias_engine.dart';
import 'package:farmacias_guardia/data/repository.dart';
import 'package:farmacias_guardia/data/provincias.dart';
import 'package:farmacias_guardia/location.dart';
import 'package:farmacias_guardia/models.dart';
import 'package:farmacias_guardia/ui/guardia_card.dart';
import 'package:farmacias_guardia/ui/elegir_lugar.dart';
import 'package:farmacias_guardia/ui/home_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _fechaFija = DateTime.utc(2026, 12, 26, 2); // 03:00 en la España peninsular.

void main() {
  setUpAll(() => initializeDateFormatting('es_ES'));

  test('el catálogo oficial resuelve los nombres de prueba desde dos letras', () {
    final municipios = CatalogoLugares.desdeJson(File('assets/municipios_ign.json').readAsStringSync());
    final lugares = CatalogoLugares(municipios, const []);
    expect(municipios, hasLength(8132));
    for (final (nombre, ine) in [
      ('ALICANTE', '03'), ('alacant', '03'), ('elche', '03'),
      ('Miranda de Ebro', '09'), ('Tudela', '31'),
    ]) {
      expect(lugares.buscar(nombre).first.ine, ine);
    }
    expect(lugares.buscar('al'), isNotEmpty);
    expect(lugares.buscar('a'), isEmpty);
  });

  testWidgets('los resultados locales no dependen de CartoCiudad', (tester) async {
    final buscador = BuscadorLugares(MockClient((_) async => fail('No se debe consultar CartoCiudad')));
    await tester.pumpWidget(MaterialApp(home: ElegirLugarPage(buscador: buscador)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'alacant');
    await tester.pumpAndSettle();
    expect(find.textContaining('Alacant / Alicante'), findsWidgets);
    expect(find.textContaining('No se pudo ampliar'), findsNothing);
  });

  testWidgets('Miranda de Ebro sin turnos ofrece el colegio de Burgos', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = SnapshotRepository(GuardiasEngine(
      farmacias: const [], zonas: const [], turnos: const [], generado: DateTime.utc(2026, 12, 25),
    ));
    await tester.pumpWidget(MaterialApp(home: HomePage(
      repositorio: repo, reloj: () => _fechaFija, ubicacionInicial: const Ubicacion(42.8, -1.6, 'Inicio'),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cambiar'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'miranda de ebro');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Miranda de Ebro, Burgos'));
    await tester.pumpAndSettle();
    expect(find.text('Colegio de Farmacéuticos de Burgos'), findsOneWidget);
  });

  test('los nombres se comparan por localidad y provincia, sin artículos sueltos', () {
    for (final (ine, oficial, fuente) in [
      ('03', 'el Campello', 'Campello (el)'),
      ('30', 'La Unión', 'UNION,LA'),
      ('07', 'Ciutadella de Menorca', 'CIUTADELLA'),
    ]) {
      expect(placeKeys(fuente, ine: ine), placeKeys(oficial, ine: ine));
    }
    expect(placeKeys('CIUTADELLA', ine: '03'), ['ciutadella']);
    expect(placeKeys('la/el'), isEmpty);
    expect(placeKeys('Nucia (la)', ine: '03'), ['la nucia']);
    expect(placeKeys('Vall de Laguar (la)', ine: '03'), ['la vall de laguar']);
    expect(placeKeys('PORTMAN (LA UNION)', ine: '30'), isNot(contains('la union')));

    final municipios = CatalogoLugares.desdeJson(File('assets/municipios_ign.json').readAsStringSync());
    final catalogo = CatalogoLugares(municipios, const [
      Localidad('03', 38.4, -0.4, ['Campello (el)']),
      Localidad('03', 38.7, -0.1, ['Vall de Laguar (la)']),
      Localidad('07', 40.0, 3.8, ['CIUTADELLA']),
      Localidad('30', 37.6, -0.9, ['UNION,LA']),
    ]);
    for (final (texto, ine) in [
      ('Campello (el)', '03'), ('UNION,LA', '30'), ('Ciutadella de Menorca', '07'),
    ]) {
      expect(catalogo.buscar(texto).where((lugar) => lugar.ine == ine), hasLength(1), reason: texto);
    }
    expect(catalogo.buscar('Nucia (la)').map((l) => l.nombre), ['la Nucia']);
    expect(catalogo.tieneTurnos('03', ['Nucia (la)']), isFalse);
  });

  test('todas las guardias dentro del radio se conservan en 525 municipios', () async {
    final motor = GuardiasEngine.desdeJson(
      jsonDecode(File('assets/snapshot.json').readAsStringSync()) as Map<String, dynamic>,
    );
    final repo = SnapshotRepository(motor);
    final provincias = Provincias.desdeJson(
      File('assets/provincias.json').readAsStringSync(),
      File('assets/limites_provincias.json').readAsStringSync(),
    );
    final municipios = CatalogoLugares.desdeJson(File('assets/municipios_ign.json').readAsStringSync())
        .where((m) => {'03', '07', '30', '31'}.contains(m.ine));
    final minuto = _fechaFija.millisecondsSinceEpoch ~/ 60000;
    final activas = {
      for (final t in motor.turnos)
        if (t.inicioMin <= minuto && minuto < t.finMin && (t.exacto || t.tipo != TipoTurno.diurna))
          motor.farmacias[t.farmacia],
    };
    expect(municipios, hasLength(525));
    var conCercanas = 0;
    for (final m in municipios) {
      final esperadas = {
        for (final f in activas)
          if (f.tieneCoordenadas && distanciaKm(m.lat, m.lon, f.lat!, f.lon!) <= radioPorDefectoKm)
            f.id,
      };
      if (esperadas.isNotEmpty) conCercanas++;
      final resultado = await repo.consultarLocalidad(m.ubicacion(provincias), provincias, ahora: _fechaFija);
      expect(
        {for (final g in resultado.guardias.where((g) => g.distanciaKm != null)) g.farmacia.id},
        esperadas,
        reason: m.nombre,
      );
    }
    expect(conCercanas, greaterThan(0));
    debugPrint('${municipios.length} municipios comprobados, $conCercanas con guardias dentro del radio.');
  });

  testWidgets('una guardia de otra provincia se ofrece con distancia y colegio', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final minuto = _fechaFija.millisecondsSinceEpoch ~/ 60000;
    final repo = SnapshotRepository(GuardiasEngine(
      farmacias: const [
        Farmacia(id: 'vecina', titular: 'VECINA', direccion: 'Calle de prueba',
            localidad: 'San Pedro del Pinatar', lat: 37.835, lon: -0.79),
      ],
      zonas: const ['San Pedro del Pinatar'],
      turnos: [TurnoIndexado(0, 0, minuto - 60, minuto + 60, TipoTurno.veinticuatroHoras, true)],
      generado: _fechaFija,
    ));
    await tester.pumpWidget(MaterialApp(home: HomePage(
      repositorio: repo, reloj: () => _fechaFija,
      ubicacionInicial: const Ubicacion(37.87, -0.79, 'Pilar de la Horadada',
          provinciaIne: '03', nombresLocalidad: ['Pilar de la Horadada']),
    )));
    await tester.pumpAndSettle();
    expect(find.text('No hay farmacias de guardia en Pilar de la Horadada para esta fecha.'), findsOneWidget);
    expect(find.text('Cerca de Pilar de la Horadada'), findsOneWidget);
    expect(find.text('Farmacia VECINA'), findsOneWidget);
    expect(find.descendant(of: find.byType(GuardiaCard), matching: find.textContaining('km')), findsOneWidget);
    await tester.tap(find.text('Cambiar'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Pilar de la Horadada');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Turnos en la app'), findsOneWidget);
  });

  test('una guardia propia sin coordenadas entra por su nombre y no por su artículo', () async {
    const fuente = Fuente(id: 'COF-ALICANTE', editor: 'COF', url: '', licencia: '');
    final minuto = _fechaFija.millisecondsSinceEpoch ~/ 60000;
    final repo = SnapshotRepository(GuardiasEngine(
      farmacias: const [
        Farmacia(id: 'propia', titular: 'PROPIA', direccion: 'Calle de prueba', localidad: 'Nucia (la)', fuente: fuente),
        Farmacia(id: 'otra', titular: 'OTRA', direccion: 'Calle de prueba', localidad: 'Vall de Laguar (la)', fuente: fuente),
      ],
      zonas: const ['Zona'],
      turnos: [
        TurnoIndexado(0, 0, minuto - 60, minuto + 60, TipoTurno.veinticuatroHoras, true),
        TurnoIndexado(1, 0, minuto - 60, minuto + 60, TipoTurno.veinticuatroHoras, true),
      ],
      generado: _fechaFija,
    ));
    final provincias = Provincias.desdeJson(
      File('assets/provincias.json').readAsStringSync(),
      File('assets/limites_provincias.json').readAsStringSync(),
    );
    final r = await repo.consultarLocalidad(
      const Ubicacion(38.61, -0.12, 'La Nucia', provinciaIne: '03', nombresLocalidad: ['la Nucia']),
      provincias, ahora: _fechaFija,
    );
    expect(r.guardias.single.farmacia.id, 'propia');
    expect(r.guardias.single.distanciaKm, isNull);
    expect(r.sinCoordenadas, isEmpty);
  });

}
