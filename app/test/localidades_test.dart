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
import 'package:farmacias_guardia/ui/mapa.dart';
import 'package:farmacias_guardia/ui/provincias.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _fechaFija = DateTime.utc(2026, 12, 26, 2); // 03:00 en la España peninsular.

void main() {
  late GuardiasEngine motor;
  late Provincias provincias;
  late List<Localidad> municipios;
  setUpAll(() async {
    await initializeDateFormatting('es_ES');
    motor = GuardiasEngine.desdeJson(
      jsonDecode(File('../tests/fixtures/guardias_sample.json').readAsStringSync()) as Map<String, dynamic>,
    );
    provincias = Provincias.desdeJson(
      File('assets/provincias.json').readAsStringSync(),
      File('assets/limites_provincias.json').readAsStringSync(),
    );
    municipios = CatalogoLugares.desdeJson(File('assets/municipios_ign.json').readAsStringSync());
  });

  Future<void> mostrar(WidgetTester tester, String nombre, {DateTime? fecha}) async {
    SharedPreferences.setMockInitialValues({});
    final lugar = CatalogoLugares(municipios, const []).buscar(nombre).first.ubicacion(provincias);
    await tester.pumpWidget(MaterialApp(home: HomePage(
      repositorio: SnapshotRepository(motor), ubicacionInicial: lugar,
      reloj: () => fecha ?? _fechaFija,
    )));
    await tester.pumpAndSettle();
  }

  Future<void> verMapa(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Ver mapa'));
    await tester.pumpAndSettle();
    expect(find.byType(MapaGuardias), findsOneWidget);
  }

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
    final repo = SnapshotRepository(motor);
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
    final mensaje = find.text('La app no tiene los turnos de Miranda de Ebro. Consulta la web del colegio');
    final colegio = find.text('Colegio de Farmacéuticos de Burgos');
    expect(mensaje, findsOneWidget);
    expect(colegio, findsOneWidget);
    expect(find.textContaining('No hay farmacias de guardia'), findsNothing);
    await verMapa(tester);
    expect(mensaje, findsOneWidget);
    expect(colegio, findsOneWidget);
    expect(tester.getTopLeft(colegio).dy, lessThan(tester.getTopLeft(find.byType(MapaGuardias)).dy));
    expect(find.textContaining('No hay farmacias de guardia'), findsNothing);
  });

  test('los nombres se comparan por localidad y provincia, sin artículos sueltos', () {
    for (final (ine, oficial, fuente) in [
      ('03', 'el Campello', 'Campello (el)'),
      ('30', 'La Unión', 'UNION,LA'),
      ('07', 'Ciutadella de Menorca', 'CIUTADELLA'),
      ('03', "l’Alfàs del Pi", "Alfàs del Pi (l')"),
      ('30', 'Fuente Álamo de Murcia', 'FUENTE ALAMO'),
      ('07', 'Sant Antoni de Portmany', 'SANT ANTONI'),
      ('07', 'Santa Eulària des Riu', 'EULÀRIA'),
      ('07', 'Santa Eulària des Riu', 'EULÀLIA'),
      ('07', 'Vilafranca de Bonany', 'VILAFRANCA'),
      ('07', 'Lloret de Vistalegre', 'LLORET'),
      ('07', 'Sant Joan', 'SAN JOAN'),
    ]) {
      expect(placeKeys(fuente, ine: ine), placeKeys(oficial, ine: ine));
    }
    expect(placeKeys('CIUTADELLA', ine: '03'), ['ciutadella']);
    expect(placeKeys('FUENTE ALAMO', ine: '02'), ['fuente alamo']);
    expect(placeKeys("PORT D'ALCUDIA", ine: '07'), isNot(placeKeys('Alcúdia', ine: '07')));
    expect(placeKeys('SAN JOAN', ine: '07'), isNot(placeKeys('Sant Joan de Labritja', ine: '07')));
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
    expect(catalogo.buscar('Eulàlia').first.nombre, 'Santa Eulària des Riu');
  });

  test('todas las guardias dentro del radio se conservan en 525 municipios', () async {
    final motor = GuardiasEngine.desdeJson(
      jsonDecode(File('../tests/fixtures/guardias_sample.json').readAsStringSync()) as Map<String, dynamic>,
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
    expect(find.text('La app no tiene los turnos de Pilar de la Horadada. Consulta la web del colegio'), findsOneWidget);
    expect(tester.getTopLeft(find.byType(PanelColegio)).dy,
        lessThan(tester.getTopLeft(find.text('Cerca de Pilar de la Horadada')).dy));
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
    expect(r.sinCoordenadas.map((f) => f.id), ['otra']);
  });


  testWidgets('Madrid muestra que el 2 de enero aún no está publicado', (tester) async {
    await mostrar(tester, 'Madrid', fecha: DateTime.utc(2027, 1, 2, 2));
    final mensaje = find.text('Madrid · Aún no hay turnos oficiales publicados para esta fecha');
    expect(mensaje, findsOneWidget);
    expect(find.textContaining('No consta guardia'), findsNothing);
    await verMapa(tester);
    expect(mensaje, findsOneWidget);
  });

  testWidgets('Alcalá no hereda la cobertura de Madrid capital', (tester) async {
    await mostrar(tester, 'Alcalá de Henares', fecha: DateTime.utc(2026, 12, 26, 10));
    final mensaje = find.text('La app no tiene los turnos de Alcalá de Henares. Consulta la web del colegio');
    expect(mensaje, findsOneWidget);
    expect(find.byType(PanelColegio), findsOneWidget);
    expect(find.textContaining('No consta guardia'), findsNothing);
    await verMapa(tester);
    expect(mensaje, findsOneWidget);
  });

  testWidgets('Yecla conserva el aviso del cuadrante sin publicar', (tester) async {
    await mostrar(tester, 'Yecla', fecha: DateTime.utc(2026, 3, 15, 12));
    final aviso = find.textContaining('no ha publicado los turnos de tu zona');
    expect(find.textContaining('Yecla · Sin turnos oficiales publicados'), findsOneWidget,
        reason: tester.widgetList<Text>(find.byType(Text)).map((w) => w.data).join(' | '));
    expect(aviso, findsOneWidget);
    await verMapa(tester);
    expect(aviso, findsOneWidget);
  });

  testWidgets('Alcoleja tiene datos y muestra las cercanas cuando no consta guardia propia', (tester) async {
    await mostrar(tester, 'Alcoleja');
    final mensaje = find.text('No consta guardia en Alcoleja en los datos oficiales para este momento');
    expect(mensaje, findsOneWidget,
        reason: tester.widgetList<Text>(find.byType(Text)).map((w) => w.data).join(' | '));
    expect(find.text('Cerca de Alcoleja'), findsOneWidget);
    expect(find.byType(GuardiaCard), findsWidgets);
    await verMapa(tester);
    expect(mensaje, findsOneWidget);
  });

  testWidgets('Teulada muestra aparte farmacias sin situar de otros núcleos del cuadrante', (tester) async {
    await mostrar(tester, 'Teulada');
    final farmacia = motor.farmacias.singleWhere((f) => f.id == 'ALC:100557');
    final aviso = find.textContaining('en los cuadrantes consultados sin situar en el mapa');
    await tester.scrollUntilVisible(aviso, 340);
    await tester.tap(aviso);
    await tester.pumpAndSettle();
    expect(find.text(farmacia.titular), findsOneWidget);
    expect(find.textContaining('· Moraira'), findsOneWidget);
    await verMapa(tester);
    expect(aviso, findsOneWidget);
  });

  test('el periodo de otra fuente no publica los turnos de la localidad', () async {
    const sitio = Ubicacion(37.87, -0.79, 'Pilar de la Horadada',
        provinciaIne: '03', nombresLocalidad: ['Pilar de la Horadada']);
    const alicante = Fuente(id: 'COF-ALICANTE', editor: 'COF Alicante', url: '', licencia: '');
    const murcia = Fuente(id: 'MU-BORM-2026', editor: 'BORM', url: '', licencia: '');
    final minuto = _fechaFija.millisecondsSinceEpoch ~/ 60000;
    final repo = SnapshotRepository(GuardiasEngine(
      farmacias: const [
        Farmacia(id: 'propia', titular: 'Propia', direccion: 'Prueba', localidad: 'Pilar de la Horadada',
            lat: 37.87, lon: -0.79, fuente: alicante),
        Farmacia(id: 'vecina', titular: 'Vecina', direccion: 'Prueba', localidad: 'San Pedro del Pinatar',
            lat: 37.835, lon: -0.79, fuente: murcia),
      ],
      zonas: const ['Cuadrante de prueba'],
      turnos: [
        TurnoIndexado(0, 0, minuto - 20000, minuto - 19000, TipoTurno.veinticuatroHoras, true),
        TurnoIndexado(1, 0, minuto - 60, minuto + 60, TipoTurno.veinticuatroHoras, true),
      ],
      generado: _fechaFija,
    ));
    final futuro = await repo.consultarLocalidad(sitio, provincias, ahora: _fechaFija);
    expect(futuro.coberturaLocalidad, isTrue);
    expect(futuro.mensaje, 'Aún no hay turnos oficiales publicados para esta fecha');
    expect(futuro.guardias.single.farmacia.id, 'vecina');
    final anterior = await repo.consultarLocalidad(
      sitio, provincias, ahora: _fechaFija.subtract(const Duration(days: 20)),
    );
    expect(anterior.mensaje, 'No tenemos los turnos oficiales de esa fecha');
  });

}
