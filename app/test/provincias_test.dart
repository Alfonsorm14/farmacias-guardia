import 'dart:convert';
import 'dart:io';

import 'package:farmacias_guardia/data/guardias_engine.dart';
import 'package:farmacias_guardia/data/preferencias.dart';
import 'package:farmacias_guardia/data/provincias.dart';
import 'package:farmacias_guardia/data/repository.dart';
import 'package:farmacias_guardia/location.dart';
import 'package:farmacias_guardia/models.dart';
import 'package:farmacias_guardia/ui/cobertura.dart';
import 'package:farmacias_guardia/ui/elegir_lugar.dart';
import 'package:farmacias_guardia/ui/guardia_card.dart';
import 'package:farmacias_guardia/ui/home_page.dart';
import 'package:farmacias_guardia/ui/provincias.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _canalGps = MethodChannel('flutter.baseflow.com/geolocator');
const _canalEnlaces = MethodChannel('plugins.flutter.io/url_launcher');
final _ahora = DateTime.utc(2026, 12, 24, 12);

/// Repositorio con farmacias inventadas para la prueba, todas de guardia el 24/12/2026.
SnapshotRepository _repo(List<Farmacia> farmacias) {
  int min(DateTime d) => d.millisecondsSinceEpoch ~/ 60000;
  return SnapshotRepository(GuardiasEngine(
    farmacias: farmacias,
    zonas: const ['ZONA'],
    turnos: [
      for (var i = 0; i < farmacias.length; i++)
        TurnoIndexado(i, 0, min(DateTime.utc(2026, 12, 24, 8)), min(DateTime.utc(2026, 12, 25, 8)),
            TipoTurno.veinticuatroHoras, true),
    ],
    generado: DateTime.utc(2026, 12, 24),
  ));
}

Farmacia _farmacia(String titular, double lat, double lon) =>
    Farmacia(id: titular, titular: titular, direccion: 'Calle de prueba', lat: lat, lon: lon);

final _viana = _farmacia('PRUEBA VIANA', 42.5150, -2.3710);
final _pamplona = _farmacia('PRUEBA PAMPLONA', 42.8169, -1.6432);
final _sol = _farmacia('PRUEBA SOL', 40.4168, -3.7038);

Widget _home(GuardiasRepository repo, {Ubicacion? en, DateTime? ahora, double escala = 1}) => MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(escala)),
        child: child!,
      ),
      home: HomePage(repositorio: repo, ubicacionInicial: en, reloj: () => ahora ?? _ahora),
    );

void _canal(WidgetTester tester, MethodChannel canal, Future<Object?> Function(MethodCall) respuesta) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(canal, respuesta);
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(canal, null));
}

void main() {
  final catalogo = File('assets/provincias.json').readAsStringSync();
  final provincias = Provincias.desdeJson(catalogo, File('assets/limites_provincias.json').readAsStringSync());
  Provincia ine(String codigo) => provincias.porIne(codigo)!;

  setUpAll(() => initializeDateFormatting('es_ES'));
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('catálogo', () {
    test('tiene las 52, con web https, teléfono y fecha de comprobación', () {
      final filas = (jsonDecode(catalogo) as List).cast<Map<String, dynamic>>();
      expect(filas.map((p) => p['ine']), [for (var i = 1; i <= 52; i++) '$i'.padLeft(2, '0')]);
      for (final p in filas) {
        expect(Uri.parse(p['web'] as String).scheme, 'https', reason: '${p['nombre']}');
        expect(p['telefono'], matches(RegExp(r'^[89]\d{8}$')), reason: '${p['nombre']}');
        expect(p['fecha_comprobacion'], matches(RegExp(r'^\d{4}-\d\d-\d\d$')));
        expect(p['web'], isNot(contains(RegExp(r'20\d\d'))), reason: 'una web con año caduca: ${p['nombre']}');
      }
    });

    test('modos del encargo', () {
      Set<String> con(ModoProvincia m) => {for (final p in provincias.todas) if (p.modo == m) p.ine};
      expect(con(ModoProvincia.datos), {'03', '07', '31'});
      expect(con(ModoProvincia.parcial), {'28', '30', '50'});
      expect(con(ModoProvincia.enlace), hasLength(46));
    });

    test('el aviso legal de Gipuzkoa pide enlazar a la portada', () {
      expect(ine('20').web, 'https://www.cofgipuzkoa.eus/');
    });

    test('la búsqueda ignora tildes y acepta los dos nombres', () {
      List<String> buscar(String t) => [for (final p in provincias.todas) if (p.coincide(t)) p.ine];
      expect(buscar('alava'), ['01']);
      expect(buscar('ARABA'), ['01']);
      expect(buscar('Alacant'), ['03']);
      expect(buscar('alicante'), ['03']);
      expect(buscar('vizcaya'), ['48']);
      expect(buscar('la coruna'), ['15']);
      expect(buscar(' ávila '), ['05']);
      expect(buscar('portugal'), isEmpty);
    });
  });

  group('de coordenadas a provincia', () {
    for (final (lugar, lat, lon, codigo) in [
      ('Miranda de Ebro', 42.6865, -2.9470, '09'),
      ('Condado de Treviño', 42.7346, -2.7480, '09'),
      ('Vitoria-Gasteiz', 42.8467, -2.6716, '01'),
      ('Logroño', 42.4650, -2.4456, '26'),
      ('Pamplona', 42.8169, -1.6432, '31'),
      ('Madrid, Puerta del Sol', 40.4168, -3.7038, '28'),
      ('Alcalá de Henares', 40.4819, -3.3635, '28'),
      ('Palma', 39.5696, 2.6502, '07'),
      ('Ibiza', 38.9067, 1.4206, '07'),
      ('Maó', 39.8885, 4.2658, '07'),
      ('Ceuta', 35.8894, -5.3213, '51'),
      ('Melilla', 35.2923, -2.9381, '52'),
      ('Las Palmas', 28.1235, -15.4363, '35'),
      ('Santa Cruz de Tenerife', 28.4636, -16.2518, '38'),
      // Enclaves.
      ('Petilla de Aragón', 42.4590, -1.0936, '31'),
      ('Ademuz', 40.0610, -1.2860, '46'),
      ('Valle de Villaverde', 43.2528, -3.2886, '39'),
      ('Orduña', 42.9957, -3.0089, '48'),
      ('Llívia', 42.4647, 1.9806, '17'),
      // Islas pequeñas.
      ('Formentera', 38.7067, 1.4320, '07'),
      ('La Graciosa', 29.2306, -13.5030, '35'),
      ('El Hierro', 27.8096, -17.9150, '38'),
      ('Tabarca', 38.1655, -0.4805, '03'),
      ('Islas Cíes', 42.2230, -8.9040, '36'),
    ]) {
      test('$lugar → ${ine(codigo).nombre}', () => expect(provincias.en(lat, lon)?.nombre, ine(codigo).nombre));
    }

    for (final (lugar, lat, lon) in [
      ('Bayona (Francia)', 43.4929, -1.4748),
      ('Hendaya (Francia)', 43.3590, -1.7640),
      ('Perpiñán (Francia)', 42.6887, 2.8948),
      ('Lisboa (Portugal)', 38.7223, -9.1393),
      ('Valença (Portugal)', 42.0230, -8.6430),
      ('Elvas (Portugal)', 38.8815, -7.1628),
      ('Andorra la Vella', 42.5063, 1.5218),
      ('Gibraltar', 36.1300, -5.3480),
    ]) {
      test('$lugar está fuera de España', () => expect(provincias.en(lat, lon), isNull));
    }

    test('a menos de 2 km del límite ofrece la vecina; lejos, no', () {
      expect(provincias.vecinas(42.5764, -2.8469), [ine('01')]); // Haro (La Rioja), a 600 m de Álava
      expect(provincias.vecinas(40.4168, -3.7038), isEmpty); // Puerta del Sol
    });
  });

  group('pantalla principal', () {
    testWidgets('Logroño: primero su colegio y aparte las farmacias de Navarra', (tester) async {
      await tester.pumpWidget(_home(_repo([_viana]), en: const Ubicacion(42.4650, -2.4456, 'Logroño')));
      await tester.pumpAndSettle();
      expect(find.text(ine('26').colegio), findsOneWidget);
      expect(find.text('Farmacias de Navarra (otra provincia)'), findsOneWidget);
      expect(find.byType(GuardiaCard), findsOneWidget);
      double y(Finder f) => tester.getTopLeft(f).dy;
      expect(y(find.byType(PanelColegio)), lessThan(y(find.text('Farmacias de Navarra (otra provincia)'))));
      expect(y(find.text('Farmacias de Navarra (otra provincia)')), lessThan(y(find.byType(GuardiaCard))));
    });

    for (final (lugar, farmacia) in [('Pamplona', _pamplona), ('Madrid', _sol)]) {
      testWidgets('$lugar: turnos en la app, sin enlace', (tester) async {
        await tester.pumpWidget(_home(_repo([farmacia]), en: Ubicacion(farmacia.lat!, farmacia.lon!, lugar)));
        await tester.pumpAndSettle();
        expect(find.byType(GuardiaCard), findsOneWidget);
        expect(find.byType(PanelColegio), findsNothing);
        expect(find.textContaining('otra provincia'), findsNothing);
      });
    }

    testWidgets('Navarra sin turnos vigentes para la fecha muestra también el enlace', (tester) async {
      await tester.pumpWidget(_home(_repo([_pamplona]),
          en: const Ubicacion(42.8169, -1.6432, 'Pamplona'), ahora: DateTime.utc(2027, 1, 10, 12)));
      await tester.pumpAndSettle();
      expect(find.textContaining('Aún no hay turnos oficiales'), findsOneWidget);
      expect(find.text(ine('31').colegio), findsOneWidget);
    });

    testWidgets('Alcalá de Henares: enlace al colegio de Madrid', (tester) async {
      await tester.pumpWidget(_home(_repo([_pamplona]), en: const Ubicacion(40.4819, -3.3635, 'Alcalá')));
      await tester.pumpAndSettle();
      expect(find.text(ine('28').colegio), findsOneWidget);
      expect(find.textContaining('Sin turnos de Madrid en la app'), findsOneWidget);
    });

    testWidgets('Miranda de Ebro, junto al límite: enlace de Burgos y acceso a Álava', (tester) async {
      await tester.pumpWidget(_home(_repo([_pamplona]), en: const Ubicacion(42.6920, -2.9470, 'Miranda')));
      await tester.pumpAndSettle();
      expect(find.text(ine('09').colegio), findsOneWidget);
      await tester.tap(find.text('Estás cerca del límite con Araba/Álava'));
      await tester.pumpAndSettle();
      expect(find.text(ine('01').colegio), findsOneWidget);
    });

    testWidgets('en Portugal avisa de que está fuera de España', (tester) async {
      await tester.pumpWidget(_home(_repo([_pamplona]), en: const Ubicacion(38.7223, -9.1393, 'Lisboa')));
      await tester.pumpAndSettle();
      expect(find.text('Parece que estás fuera de España'), findsOneWidget);
      expect(find.byType(PanelColegio), findsNothing);
    });
  });

  group('sin GPS', () {
    for (final (caso, activado, mensaje) in [
      ('permiso denegado', true, 'Sin permiso de ubicación. Puedes elegir tu provincia a mano.'),
      ('GPS apagado', false, 'La ubicación del teléfono está desactivada.'),
    ]) {
      testWidgets('$caso: la primera opción es elegir provincia, y se recuerda', (tester) async {
        _canal(tester, _canalGps, (c) async => c.method == 'isLocationServiceEnabled' ? activado : 0);
        await tester.pumpWidget(_home(_repo([_pamplona])));
        await tester.pumpAndSettle();
        expect(find.text(mensaje), findsOneWidget);
        expect(tester.getTopLeft(find.text('Elegir provincia')).dy, lessThan(tester.getTopLeft(find.text('Usar GPS')).dy));

        await tester.tap(find.text('Elegir provincia'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'alava');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Araba/Álava'));
        await tester.pumpAndSettle();
        expect(find.text(ine('01').colegio), findsOneWidget);
        expect(await leerUltimaProvincia(), '01');

        // Al volver a abrir la app sin GPS se muestra la misma provincia.
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(_home(_repo([_pamplona])));
        await tester.pumpAndSettle();
        expect(find.text(ine('01').colegio), findsOneWidget);
      });
    }

    testWidgets('elegir un lugar después de una provincia vuelve a los turnos', (tester) async {
      _canal(tester, _canalGps, (c) async => c.method == 'isLocationServiceEnabled');
      await guardarUltimaProvincia('31');
      await tester.pumpWidget(_home(_repo([_pamplona])));
      await tester.pumpAndSettle();
      expect(find.text(ine('31').colegio), findsOneWidget);
      await tester.tap(find.text('Pamplona / Iruña'));
      await tester.pumpAndSettle();
      expect(find.byType(GuardiaCard), findsOneWidget);
      expect(find.byType(PanelColegio), findsNothing);
    });
  });

  testWidgets('«Elegir lugar» ofrece «Elegir provincia» y recuerda la última', (tester) async {
    await guardarUltimaProvincia('09');
    Object? elegida;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => elegida =
              await Navigator.push<Object>(context, MaterialPageRoute(builder: (_) => const ElegirLugarPage())),
          child: const Text('abrir'),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Elegir provincia'));
    await tester.pumpAndSettle();
    expect(find.text('Última elegida'), findsOneWidget);
    await tester.tap(find.text('Última elegida'));
    await tester.pumpAndSettle();
    expect((elegida as Provincia).ine, '09');
  });

  testWidgets('«¿Dónde funciona?» agrupa las 52', (tester) async {
    tester.view.physicalSize = const Size(1080, 12000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: CoberturaPage(repositorio: _repo([_pamplona]), reloj: () => _ahora)));
    await tester.pumpAndSettle();
    for (final t in gruposProvincias.values) {
      expect(find.text(t), findsOneWidget);
    }
    for (final p in provincias.todas) {
      expect(find.text(p.nombre), findsOneWidget);
    }
  });

  group('pantalla de enlace', () {
    testWidgets('abre la web y llama; sin navegador avisa y el teléfono sigue visible', (tester) async {
      final abiertos = <String>[];
      var funciona = true;
      _canal(tester, _canalEnlaces, (c) async {
        if (c.method == 'launch') abiertos.add((c.arguments as Map)['url'] as String);
        return funciona;
      });
      await tester.pumpWidget(MaterialApp(home: ProvinciaPage(provincia: ine('09'), provincias: provincias)));
      expect(find.text('Los turnos de esta provincia los publica su colegio de farmacéuticos.'), findsOneWidget);
      await tester.tap(find.text('Ver farmacias de guardia'));
      await tester.tap(find.text('Llamar al colegio'));
      await tester.pumpAndSettle();
      expect(abiertos, [ine('09').web, 'tel:947205242']);
      funciona = false;
      await tester.tap(find.text('Ver farmacias de guardia'));
      await tester.pumpAndSettle();
      expect(find.textContaining('No se pudo abrir'), findsOneWidget);
      expect(find.text('Teléfono del colegio: 947205242'), findsOneWidget);
    });

    testWidgets('cabe a 320 px con el texto al 200 % y TalkBack lee título y botones', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final semantica = tester.ensureSemantics();
      // El nombre más largo y dos avisos de límite: el caso con más texto.
      await tester.pumpWidget(_home(_repo([_viana]), en: const Ubicacion(42.4650, -2.4456, 'Logroño'), escala: 2));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(find.text('Llamar al colegio'), 100, scrollable: find.byType(Scrollable).last);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(320, 640), textScaler: TextScaler.linear(2)),
          child: ProvinciaPage(provincia: ine('38'), provincias: provincias),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getSemantics(find.text(ine('38').colegio)), isSemantics(label: ine('38').colegio, isHeader: true));
      await tester.scrollUntilVisible(find.text('Llamar al colegio'), 100, scrollable: find.byType(Scrollable).last);
      for (final boton in ['Ver farmacias de guardia', 'Llamar al colegio']) {
        expect(tester.getSemantics(find.text(boton, skipOffstage: false)),
            isSemantics(label: boton, isButton: true, hasTapAction: true));
      }
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      semantica.dispose();
    });
  });
}
