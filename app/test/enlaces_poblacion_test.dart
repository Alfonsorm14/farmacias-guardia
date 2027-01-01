import 'dart:convert';
import 'dart:io';

import 'package:farmacias_guardia/data/catalogo_lugares.dart';
import 'package:farmacias_guardia/data/enlaces_poblacion.dart';
import 'package:farmacias_guardia/data/guardias_engine.dart';
import 'package:farmacias_guardia/data/provincias.dart';
import 'package:farmacias_guardia/data/repository.dart';
import 'package:farmacias_guardia/location.dart';
import 'package:farmacias_guardia/ui/home_page.dart';
import 'package:farmacias_guardia/ui/provincias.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _canalEnlaces = MethodChannel('plugins.flutter.io/url_launcher');
final _fechaPrueba = DateTime.utc(2027, 1, 1, 12);

SnapshotRepository _repoVacio() => SnapshotRepository(
      GuardiasEngine(
        farmacias: const [],
        zonas: const [],
        turnos: const [],
        generado: DateTime.utc(2027, 1, 1),
      ),
    );

void _canal(
  WidgetTester tester,
  MethodChannel canal,
  Future<Object?> Function(MethodCall) respuesta,
) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    canal,
    respuesta,
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      canal,
      null,
    ),
  );
}

void main() {
  final catalogoJson = File('assets/provincias.json').readAsStringSync();
  final provincias = Provincias.desdeJson(
    catalogoJson,
    File('assets/limites_provincias.json').readAsStringSync(),
  );
  final enlaces = EnlacesPoblacion.desdeJson(
    File('assets/enlaces_poblacion.json').readAsStringSync(),
  );
  final municipios = CatalogoLugares.desdeJson(
    File('assets/municipios_ign.json').readAsStringSync(),
  );
  Provincia ine(String codigo) => provincias.porIne(codigo)!;
  Localidad mun(String codigo, String nombre) => municipios.firstWhere(
        (m) => m.ine == codigo && m.nombres.any((n) => n == nombre),
      );

  setUpAll(() => initializeDateFormatting('es_ES'));
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('catálogo de enlaces por población', () {
    test('las 46 provincias con enlace tienen clase A-E y Murcia tiene alcance fiel', () {
      final conEnlace = provincias.todas.where((p) => p.modo == ModoProvincia.enlace).toList();
      expect(conEnlace, hasLength(46));
      for (final p in conEnlace) {
        expect(p.claseEnlace, isNotNull, reason: p.nombre);
        if (p.claseEnlace == ClaseEnlace.d) {
          final uri = Uri.parse(p.web);
          expect(uri.path, anyOf('', '/'), reason: 'Portada obligatoria en ${p.nombre}');
          expect(p.tieneBuscador, isFalse, reason: p.nombre);
        }
      }
      final murcia = ine('30');
      expect(murcia.alcance, isNot(contains('algunas zonas')));
      expect(murcia.alcance, contains('Puerto Lumbreras'));
      expect(murcia.alcance, contains('Caravaca'));
    });

    test('clase A resuelve URL directa con fecha local y sin coordenadas', () {
      final bejar = enlaces.resolver(ine('37'), poblacion: mun('37', 'Béjar'), ahora: _fechaPrueba);
      expect(bejar.esDirecto, isTrue);
      expect(bejar.copiarPoblacion, isFalse);
      expect(
        bejar.uri.toString(),
        'https://farmaciasguardia.farmaceuticos.com/web_guardias/Guardias.asp?date=1/1/2027&provincia=37&vmenu=1&vpoblacion=37000460',
      );

      final malaga = enlaces.resolver(ine('29'), poblacion: mun('29', 'Málaga'), ahora: _fechaPrueba);
      expect(malaga.esDirecto, isTrue);
      expect(
        malaga.uri.toString(),
        'https://farmaciasguardia.farmaceuticos.com/web_guardias/Guardias.asp?date=1/1/2027&provincia=29&vmenu=1&vzona=29000001',
      );

      final valencia = enlaces.resolver(ine('46'), poblacion: mun('46', 'València'), ahora: _fechaPrueba);
      expect(valencia.esDirecto, isTrue);
      expect(
        valencia.uri.toString(),
        'https://www.micof.es/ver/124/?buscarLocalidadCp=Valencia&buscarGuardia=1&buscarFecha=01/01/2027',
      );

      final sagunt = enlaces.resolver(ine('46'), poblacion: mun('46', 'Sagunt'), ahora: _fechaPrueba);
      expect(sagunt.uri.toString(), contains('buscarLocalidadCp=Sagunto'));

      final teruel = enlaces.resolver(ine('44'), poblacion: mun('44', 'Alcañiz'), ahora: _fechaPrueba);
      expect(
        teruel.uri.toString(),
        'https://www.cofteruel.org/ciudadanos/listado-de-farmacias/?gl=0&localidad=Alca%C3%B1iz&guardia=1&fecha=01/01/2027',
      );

      final lleida = enlaces.resolver(ine('25'), poblacion: mun('25', 'Lleida'), ahora: _fechaPrueba);
      expect(
        lleida.uri.toString(),
        'https://www.coflleida.cat/cat/farmacies/farmacies.asp?Detall=Calendari&IdZona=14&Any=2027&Mes=1&Dia=1',
      );

      final soria = enlaces.resolver(ine('42'), poblacion: mun('42', 'Almazán'), ahora: _fechaPrueba);
      expect(
        soria.uri.toString(),
        'https://www.cofsoria.es/ciudadanos/farmacias-de-guardia/?dia=1&mes=1&anio=2027',
      );

      final tarragona = enlaces.resolver(ine('43'), poblacion: mun('43', 'Tarragona'), ahora: _fechaPrueba);
      expect(tarragona.uri.toString(), 'https://www.coft.cat/font/gpobles.php?CODI=130');

      final melilla = enlaces.resolver(ine('52'), poblacion: mun('52', 'Melilla'), ahora: _fechaPrueba);
      expect(melilla.uri.toString(), contains('vpoblacion=52000019'));
    });

    test('la fecha se calcula en la hora local de la provincia (Canarias frente a península)', () {
      // 23:30 UTC del 1 de enero: ya es 2 de enero en península (00:30), sigue siendo 1 en Canarias (23:30).
      final medianochePeninsula = DateTime.utc(2027, 1, 1, 23, 30);
      final salamanca = enlaces.resolver(
        ine('37'),
        poblacion: mun('37', 'Béjar'),
        ahora: medianochePeninsula,
      );
      expect(salamanca.uri.toString(), contains('date=2/1/2027'));

      final enlacesCanariasPrueba = EnlacesPoblacion.desdeJson(
        jsonEncode({
          'fecha_comprobacion': '2027-01-01',
          'provincias': {
            '35': {
              'clase': 'A',
              'plantilla': 'https://ejemplo.invalid/?fecha={dd}/{MM}/{yyyy}&cod={codigo}',
              'codigos': {'telde': '35026'},
            },
          },
        }),
      );
      const provCanariasA = Provincia(
        ine: '35',
        nombre: 'Las Palmas',
        colegio: 'COF Las Palmas',
        web: 'https://www.coflaspalmas.es/',
        modo: ModoProvincia.enlace,
        claseEnlace: ClaseEnlace.a,
      );
      final telde = enlacesCanariasPrueba.resolver(
        provCanariasA,
        poblacion: mun('35', 'Telde'),
        ahora: medianochePeninsula,
      );
      expect(telde.uri.toString(), contains('fecha=01/01/2027'));
    });

    test('población sin código en clase A se comporta como B y nunca abre otra población', () {
      // Villamayor (37) quedó excluido por código duplicado en CGCOF.
      final villamayor = enlaces.resolver(
        ine('37'),
        poblacion: mun('37', 'Villamayor'),
        ahora: _fechaPrueba,
      );
      expect(villamayor.esDirecto, isFalse);
      expect(villamayor.uri.toString(), ine('37').web);
      expect(villamayor.copiarPoblacion, isTrue);
      expect(villamayor.textoCopiar, 'Villamayor');
    });

    test('clases B, C, D y E siguen exactamente las reglas de copia y respaldo', () {
      // B: abre web del colegio y copia la población.
      final albacete = enlaces.resolver(ine('02'), poblacion: mun('02', 'Albacete'), ahora: _fechaPrueba);
      expect(albacete.uri.toString(), ine('02').web);
      expect(albacete.copiarPoblacion, isTrue);
      expect(albacete.textoCopiar, 'Albacete');

      // C sin PDF verificado (Palencia): abre la página del colegio sin copiar.
      final palencia = enlaces.resolver(ine('34'), poblacion: mun('34', 'Palencia'), ahora: _fechaPrueba);
      expect(palencia.uri.toString(), ine('34').web);
      expect(palencia.copiarPoblacion, isFalse);

      // C con PDF verificado: abre el PDF directo.
      final enlacesConPdf = EnlacesPoblacion.desdeJson(
        jsonEncode({
          'fecha_comprobacion': '2027-01-01',
          'provincias': {
            '34': {
              'clase': 'C',
              'pdfs': {'palencia': 'https://www.cofpalencia.org/pdf/palencia.pdf'},
            },
          },
        }),
      );
      final palenciaPdf = enlacesConPdf.resolver(
        ine('34'),
        poblacion: mun('34', 'Palencia'),
        ahora: _fechaPrueba,
      );
      expect(palenciaPdf.esDirecto, isTrue);
      expect(palenciaPdf.uri.toString(), 'https://www.cofpalencia.org/pdf/palencia.pdf');

      // D sin buscador en portada (Almería): abre portada y no copia.
      final almeria = enlaces.resolver(ine('04'), poblacion: mun('04', 'Almería'), ahora: _fechaPrueba);
      expect(almeria.uri.toString(), 'https://www.cofalmeria.com/');
      expect(almeria.copiarPoblacion, isFalse);

      // E sin buscador usable (Girona): abre página del colegio y no copia.
      final girona = enlaces.resolver(ine('17'), poblacion: mun('17', 'Girona'), ahora: _fechaPrueba);
      expect(girona.uri.toString(), ine('17').web);
      expect(girona.copiarPoblacion, isFalse);

      // D/E con buscador activado sí copia.
      const provDConBuscador = Provincia(
        ine: '04',
        nombre: 'Almería',
        colegio: 'COF Almería',
        web: 'https://www.cofalmeria.com/',
        modo: ModoProvincia.enlace,
        claseEnlace: ClaseEnlace.d,
        tieneBuscador: true,
      );
      final dBuscador = enlaces.resolver(
        provDConBuscador,
        poblacion: mun('04', 'Almería'),
        ahora: _fechaPrueba,
      );
      expect(dBuscador.copiarPoblacion, isTrue);
      expect(dBuscador.textoCopiar, 'Almería');
    });

    test('GPS resuelve la población local sin conexión desde municipios_ign.json', () {
      const gpsBejar = Ubicacion(40.3865, -5.7634, 'Tu ubicación', esGps: true);
      final p = resolverPoblacion(gpsBejar, ine('37'), municipios);
      expect(p?.nombre, 'Béjar');

      const gpsMalaga = Ubicacion(36.7213, -4.4214, 'Tu ubicación', esGps: true);
      expect(resolverPoblacion(gpsMalaga, ine('29'), municipios)?.nombre, 'Málaga');
    });
  });

  group('interfaz y accesibilidad', () {
    testWidgets('GPS en Béjar muestra botón directo sin pasos extra y abre la URL de Béjar', (tester) async {
      final abiertos = <String>[];
      _canal(tester, _canalEnlaces, (c) async {
        if (c.method == 'launch') abiertos.add((c.arguments as Map)['url'] as String);
        return true;
      });
      await tester.pumpWidget(
        MaterialApp(
          home: HomePage(
            repositorio: _repoVacio(),
            ubicacionInicial: const Ubicacion(40.3865, -5.7634, 'Tu ubicación', esGps: true),
            reloj: () => _fechaPrueba,
          ),
        ),
      );
      await tester.pumpAndSettle();

      const boton = 'Ver la guardia de Béjar en la web del colegio';
      expect(find.text(boton), findsOneWidget);
      expect(find.text('Teléfono del colegio: 923121298'), findsOneWidget);
      await tester.tap(find.text(boton));
      await tester.pumpAndSettle();
      expect(
        abiertos,
        ['https://farmaciasguardia.farmaceuticos.com/web_guardias/Guardias.asp?date=1/1/2027&provincia=37&vmenu=1&vpoblacion=37000460'],
      );
    });

    testWidgets('clase B copia la población al portapapeles y muestra el aviso exacto', (tester) async {
      final abiertos = <String>[];
      String? copiado;
      _canal(tester, _canalEnlaces, (c) async {
        if (c.method == 'launch') abiertos.add((c.arguments as Map)['url'] as String);
        return true;
      });
      _canal(tester, SystemChannels.platform, (c) async {
        if (c.method == 'Clipboard.setData') {
          copiado = (c.arguments as Map)['text'] as String?;
        }
        return null;
      });

      await tester.pumpWidget(
        MaterialApp(
          home: HomePage(
            repositorio: _repoVacio(),
            ubicacionInicial: mun('49', 'Zamora').ubicacion(provincias),
            reloj: () => _fechaPrueba,
          ),
        ),
      );
      await tester.pumpAndSettle();

      const boton = 'Ver la guardia de Zamora en la web del colegio';
      expect(find.text(boton), findsOneWidget);
      await tester.tap(find.text(boton));
      await tester.pumpAndSettle();

      expect(copiado, 'Zamora');
      expect(find.text('Hemos copiado "Zamora". Pégalo en el buscador'), findsOneWidget);
      expect(abiertos, ['https://cofzamora.es/']);
    });

    testWidgets('sin conexión avisa y mantiene visible el teléfono del colegio', (tester) async {
      final abiertos = <String>[];
      _canal(tester, _canalEnlaces, (c) async {
        if (c.method == 'launch') abiertos.add((c.arguments as Map)['url'] as String);
        return true;
      });

      await tester.pumpWidget(
        MaterialApp(
          home: HomePage(
            repositorio: _repoVacio(),
            ubicacionInicial: mun('37', 'Béjar').ubicacion(provincias),
            reloj: () => _fechaPrueba,
            verificarConexion: (_) async => false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ver la guardia de Béjar en la web del colegio'));
      await tester.pumpAndSettle();

      expect(abiertos, isEmpty);
      expect(find.textContaining('Sin conexión a Internet'), findsOneWidget);
      expect(find.text('Teléfono del colegio: 923121298'), findsOneWidget);
      expect(find.text('Llamar al colegio'), findsOneWidget);
    });

    testWidgets('sin población conocida ofrece elegir población dentro de la provincia', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: ProvinciaPage(
            provincia: ine('37'),
            provincias: provincias,
            reloj: () => _fechaPrueba,
            alElegirLugar: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Ver farmacias de guardia'), findsOneWidget);
      expect(find.text('Elegir población'), findsOneWidget);
    });

    testWidgets('TalkBack lee el texto completo del botón y cabe al 200 % sin cortes a 320 px', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final semantica = tester.ensureSemantics();

      final puebloLargo = mun('42', 'Burgo de Osma-Ciudad de Osma');
      final textoBoton = 'Ver la guardia de ${puebloLargo.nombre} en la web del colegio';

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(320, 640), textScaler: TextScaler.linear(2)),
            child: ProvinciaPage(
              provincia: ine('42'),
              provincias: provincias,
              poblacion: puebloLargo,
              enlaces: enlaces,
              reloj: () => _fechaPrueba,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        tester.getSemantics(find.text(textoBoton)),
        isSemantics(label: textoBoton, isButton: true, hasTapAction: true),
      );
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      semantica.dispose();
    });
  });
}
