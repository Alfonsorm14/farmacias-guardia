import 'dart:convert';
import 'dart:io';

import 'package:farmacias_guardia/compartir.dart';
import 'package:farmacias_guardia/data/guardias_engine.dart';
import 'package:farmacias_guardia/data/repository.dart';
import 'package:farmacias_guardia/data/preferencias.dart';
import 'package:farmacias_guardia/location.dart';
import 'package:farmacias_guardia/models.dart';
import 'package:farmacias_guardia/ui/acerca_de.dart';
import 'package:farmacias_guardia/ui/bienvenida.dart';
import 'package:farmacias_guardia/ui/cobertura.dart';
import 'package:farmacias_guardia/ui/home_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures/baleares.dart';

Widget _app(GuardiasRepository repo, Ubicacion u, DateTime ahora) => MaterialApp(
      locale: const Locale('es', 'ES'),
      supportedLocales: const [Locale('es', 'ES')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: HomePage(repositorio: repo, ubicacionInicial: u, reloj: () => ahora),
    );

void main() {
  late SnapshotRepository repo;
  late SnapshotRepository repoConRespaldo;

  setUpAll(() async {
    await initializeDateFormatting('es_ES');
    final texto = File('../tests/fixtures/guardias_sample.json').readAsStringSync();
    final motor = GuardiasEngine.desdeJson(jsonDecode(texto) as Map<String, dynamic>);
    repo = SnapshotRepository(motor);
    repoConRespaldo = SnapshotRepository(sinCuadranteBaleares2027(motor));
  });

  testWidgets('Palma de noche muestra las farmacias de guardia', (tester) async {
    await tester.pumpWidget(_app(repo, lugaresConDatos.first, DateTime.utc(2026, 1, 1, 22).toLocal()));
    await tester.pumpAndSettle();
    expect(find.textContaining('REAL VICENS'), findsWidgets);
    expect(find.text('Cómo llegar'), findsWidgets);
  });

  testWidgets('Baleares muestra el aviso y la etiqueta del turno de respaldo', (tester) async {
    await tester.pumpWidget(_app(repoConRespaldo, lugaresConDatos.first, DateTime.utc(2027, 1, 15, 22)));
    await tester.pumpAndSettle();
    expect(find.text(avisoRespaldoBaleares), findsOneWidget);
    expect(find.text('Respaldo 2026'), findsWidgets);
  });

  test('el repositorio en línea conserva la marca de respaldo de la API', () async {
    final cliente = MockClient((request) async => http.Response.bytes(
          utf8.encode(jsonEncode({
            'aviso': avisoRespaldoBaleares,
            'cobertura': true,
            'guardias': [
              {
                'farmacia': {'id': 'IB:prueba', 'titular': 'Prueba', 'direccion': 'Calle de prueba'},
                'turno': {
                  'tipo': 'diurna',
                  'inicio': '2027-01-15T09:00:00+01:00',
                  'fin': '2027-01-15T22:00:00+01:00',
                  'zona': 'PALMA',
                  'respaldo_anio': 2026,
                },
                'distancia_km': 1.0,
              },
            ],
          })),
          200,
        ));
    final actual = await ApiRepository('https://api.example', cliente)
        .dia(39.5696, 2.6502, DateTime(2027, 1, 15));
    expect(actual.guardias.single.turno.respaldoAnio, 2026);
    expect(actual.aviso, avisoRespaldoBaleares);
  });

  testWidgets('compartir: usa el selector del sistema si está disponible', (tester) async {
    String? compartido;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(canalCompartir, (call) async {
      compartido = (call.arguments as Map)['texto'] as String?;
      return true;
    });
    await tester.pumpWidget(_app(repo, lugaresConDatos.first, DateTime.utc(2026, 1, 1, 22).toLocal()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Compartir').first);
    await tester.pumpAndSettle();
    expect(compartido, startsWith('Farmacia de guardia: '));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(canalCompartir, null);
  });

  testWidgets('compartir sin selector del sistema copia los datos', (tester) async {
    String? copiado;
    // Sin selector del sistema (el canal responde que no ha podido compartir).
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(canalCompartir, (call) async => false);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(canalCompartir, null));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copiado = (call.arguments as Map)['text'] as String?;
      return null;
    });
    await tester.pumpWidget(_app(repo, lugaresConDatos.first, DateTime.utc(2026, 1, 1, 22).toLocal()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Compartir').first);
    await tester.pumpAndSettle();
    expect(copiado, startsWith('Farmacia de guardia: '));
    expect(copiado, contains('google.com/maps'));
    expect(find.text('Datos de la farmacia copiados'), findsOneWidget);
  });

  testWidgets('Burgos muestra el enlace de su colegio', (tester) async {
    await tester.pumpWidget(_app(repo, const Ubicacion(42.3439, -3.6969, 'Burgos'), DateTime.utc(2026, 10, 19, 20)));
    await tester.pumpAndSettle();
    expect(find.text('Colegio de Farmacéuticos de Burgos'), findsOneWidget);
    expect(find.text('Ver la que empieza hoy, 19/10/2026, en Burgos'), findsOneWidget);
    expect(find.text('Ver la que empezó ayer, 18/10/2026, en Burgos'), findsOneWidget);
  });

  testWidgets('las pestañas Hoy, Mañana y Pasado cambian la consulta', (tester) async {
    await tester.pumpWidget(_app(repo, lugaresConDatos.first, DateTime(2026, 3, 10, 12)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mañana'));
    await tester.pumpAndSettle();
    expect(find.textContaining('mié 11'), findsWidgets);
  });

  testWidgets('Mula en octubre muestra el aviso de zona sin turnos publicados', (tester) async {
    await tester.pumpWidget(_app(repo, const Ubicacion(38.0413, -1.4904, 'Mula'), DateTime(2026, 10, 20, 12)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hoy'));
    await tester.pumpAndSettle();
    expect(find.textContaining('solo ha publicado los turnos de tu zona'), findsOneWidget);
  });

  testWidgets('el mapa también muestra el aviso de zona', (tester) async {
    await tester.pumpWidget(_app(repo, const Ubicacion(38.0413, -1.4904, 'Mula'), DateTime(2026, 10, 20, 12)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hoy'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ver mapa'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('solo ha publicado los turnos de tu zona'), findsOneWidget);
  });

  testWidgets('la pantalla de fuentes cita las fuentes oficiales, el IGN y OpenStreetMap', (tester) async {
    await tester.pumpWidget(MaterialApp(home: AcercaDePage(repositorio: repo)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Govern de les Illes Balears'), findsOneWidget);
    expect(find.textContaining('Solo su término municipal'), findsWidgets);
    await tester.scrollUntilVisible(find.textContaining('Servicio de datos de farmacias de guardia'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('Solo su término municipal'), findsNWidgets(2));
    await tester.scrollUntilVisible(find.text('© colaboradores de OpenStreetMap'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('Instituto Geográfico Nacional'), findsWidgets);
    expect(find.textContaining('colaboradores de OpenStreetMap'), findsWidgets);
  });

  testWidgets('elegir una fecha en el calendario consulta ese día', (tester) async {
    await tester.pumpWidget(_app(repo, lugaresConDatos.first, DateTime(2026, 3, 10, 12)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Elegir fecha'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('20'));
    final ok = MaterialLocalizations.of(tester.element(find.byType(DatePickerDialog))).okButtonLabel;
    await tester.tap(find.text(ok));
    await tester.pumpAndSettle();
    expect(find.textContaining('20 de marzo de 2026'), findsOneWidget);
    expect(find.textContaining('vie 20'), findsWidgets);
    // Quitar la fecha vuelve a "Ahora".
    await tester.tap(find.byTooltip('Quitar fecha'));
    await tester.pumpAndSettle();
    expect(find.textContaining('20 de marzo de 2026'), findsNothing);
  });

  test('el último lugar elegido a mano se recuerda; la posición GPS no', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await leerUltimoLugar(), isNull);
    await guardarUltimoLugar(const Ubicacion(40.0, -3.0, 'Tu ubicación', esGps: true));
    expect(await leerUltimoLugar(), isNull);
    await guardarUltimoLugar(const Ubicacion(42.0617, -1.6046, 'Tudela'));
    final u = await leerUltimoLugar();
    expect(u?.etiqueta, 'Tudela');
    expect(u?.lat, 42.0617);
  });

  testWidgets('la primera vez se ve la bienvenida con la cobertura; después, directamente la app', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final ahora = DateTime(2026, 10, 20, 12);
    Widget inicio() => MaterialApp(
          locale: const Locale('es', 'ES'),
          supportedLocales: const [Locale('es', 'ES')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: Inicio(repositorio: repo, ubicacionInicial: lugaresConDatos.first, reloj: () => ahora),
        );
    await tester.pumpWidget(inicio());
    await tester.pumpAndSettle();
    expect(find.byType(BienvenidaPage), findsOneWidget);
    expect(find.text('Illes Balears'), findsOneWidget);
    expect(find.text('Región de Murcia'), findsOneWidget);
    // Puede haber más de una fuente con zonas parciales (Murcia, Navarra...), según los datos del día.
    expect(find.textContaining('zonas tienen turnos publicados'), findsWidgets);
    await tester.scrollUntilVisible(find.text('Empezar'), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Empezar'));
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getBool('bienvenida_vista_v1'), isTrue);

    // Segunda vez: sin bienvenida.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(inicio());
    await tester.pumpAndSettle();
    expect(find.byType(BienvenidaPage), findsNothing);
    expect(find.byType(HomePage), findsOneWidget);
  });

  testWidgets('"¿Dónde funciona?" desde el menú y desde el aviso sin cobertura', (tester) async {
    await tester.pumpWidget(_app(repo, const Ubicacion(42.3439, -3.6969, 'Burgos'), DateTime(2026, 10, 19, 22)));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '¿Dónde funciona?'));
    await tester.pumpAndSettle();
    expect(find.byType(CoberturaPage), findsOneWidget);
    expect(find.text('Navarra'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Más opciones'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('¿Dónde funciona?').last);
    await tester.pumpAndSettle();
    expect(find.byType(CoberturaPage), findsOneWidget);
  });
}
