import 'dart:convert';
import 'dart:io';

import 'package:farmacias_guardia/data/catalogo_lugares.dart';
import 'package:farmacias_guardia/data/enlaces_poblacion.dart';
import 'package:farmacias_guardia/data/guardias_engine.dart';
import 'package:farmacias_guardia/data/provincias.dart';
import 'package:farmacias_guardia/data/repository.dart';
import 'package:farmacias_guardia/location.dart';
import 'package:farmacias_guardia/models.dart';
import 'package:farmacias_guardia/tiempo.dart';
import 'package:farmacias_guardia/ui/home_page.dart';
import 'package:farmacias_guardia/ui/provincias.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

const _canalEnlaces = MethodChannel('plugins.flutter.io/url_launcher');
final _fechaPrueba = DateTime.utc(2027, 1, 1, 12);

/// Crea un instante en hora oficial de España peninsular (Europe/Madrid).
DateTime _horaMadrid(int anio, int mes, int dia, int hora, [int minuto = 0]) =>
    tz.TZDateTime(zonaMadrid, anio, mes, dia, hora, minuto).toUtc();

SnapshotRepository _repoVacio() => SnapshotRepository(
      GuardiasEngine(
        farmacias: const [],
        zonas: const [],
        turnos: const [],
        generado: DateTime.utc(2027, 1, 1),
      ),
    );

Widget _appHome(Widget home) => MaterialApp(
      locale: const Locale('es', 'ES'),
      supportedLocales: const [Locale('es', 'ES')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: home,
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
    test('las 45 provincias con enlace tienen clase A-E y Murcia tiene alcance fiel', () {
      final conEnlace = provincias.todas.where((p) => p.modo == ModoProvincia.enlace).toList();
      expect(conEnlace, hasLength(45));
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
      expect(bejar.admiteFecha, isTrue);
      expect(bejar.copiarPoblacion, isFalse);
      expect(
        bejar.uri.toString(),
        'https://farmaciasguardia.farmaceuticos.com/web_guardias/Guardias.asp?date=1/1/2027&provincia=37&vmenu=1&vpoblacion=37000460',
      );

      final malaga = enlaces.resolver(ine('29'), poblacion: mun('29', 'Málaga'), ahora: _fechaPrueba);
      expect(malaga.esDirecto, isTrue);
      expect(malaga.admiteFecha, isTrue);
      expect(
        malaga.uri.toString(),
        'https://farmaciasguardia.farmaceuticos.com/web_guardias/Guardias.asp?date=1/1/2027&provincia=29&vmenu=1&vzona=29000001',
      );

      final valencia = enlaces.resolver(ine('46'), poblacion: mun('46', 'València'), ahora: _fechaPrueba);
      expect(valencia.esDirecto, isTrue);
      expect(valencia.admiteFecha, isTrue);
      expect(
        valencia.uri.toString(),
        'https://www.micof.es/ver/124/?buscarLocalidadCp=Valencia&buscarGuardia=1&buscarFecha=01/01/2027',
      );

      final sagunt = enlaces.resolver(ine('46'), poblacion: mun('46', 'Sagunt'), ahora: _fechaPrueba);
      expect(sagunt.uri.toString(), contains('buscarLocalidadCp=Sagunto'));

      final teruel = enlaces.resolver(ine('44'), poblacion: mun('44', 'Alcañiz'), ahora: _fechaPrueba);
      expect(teruel.admiteFecha, isTrue);
      expect(
        teruel.uri.toString(),
        'https://www.cofteruel.org/ciudadanos/listado-de-farmacias/?gl=0&localidad=Alca%C3%B1iz&guardia=1&fecha=01/01/2027',
      );

      final lleida = enlaces.resolver(ine('25'), poblacion: mun('25', 'Lleida'), ahora: _fechaPrueba);
      expect(lleida.admiteFecha, isTrue);
      expect(
        lleida.uri.toString(),
        'https://www.coflleida.cat/cat/farmacies/farmacies.asp?Detall=Calendari&IdZona=14&Any=2027&Mes=1&Dia=1',
      );

      final soria = enlaces.resolver(ine('42'), poblacion: mun('42', 'Almazán'), ahora: _fechaPrueba);
      expect(soria.admiteFecha, isTrue);
      expect(
        soria.uri.toString(),
        'https://www.cofsoria.es/ciudadanos/farmacias-de-guardia/?dia=1&mes=1&anio=2027',
      );

      final tarragona = enlaces.resolver(ine('43'), poblacion: mun('43', 'Tarragona'), ahora: _fechaPrueba);
      expect(tarragona.esDirecto, isTrue);
      expect(tarragona.admiteFecha, isFalse);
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

      // 09:30 UTC = 10:30 en península (hoy primero) y 09:30 en Canarias (ayer primero).
      final franjaCanarias = DateTime.utc(2027, 1, 15, 9, 30);
      final planPen = enlaces.resolverPlan(ine('37'), poblacion: mun('37', 'Béjar'), ahora: franjaCanarias);
      final planCan = enlacesCanariasPrueba.resolverPlan(provCanariasA, poblacion: mun('35', 'Telde'), ahora: franjaCanarias);
      expect(planPen.acciones.first.etiqueta, startsWith('Ver la que empieza hoy, 15/1/2027'));
      expect(planCan.acciones.first.etiqueta, startsWith('Ver la que empezó ayer, 14/1/2027'));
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

  group('C1 y C2 · orden por hora local, cambios de mes/año y día elegido', () {
    for (final (hora, minuto, ayerPrimero) in [
      (3, 0, true),
      (9, 59, true),
      (10, 0, false),
      (16, 5, false),
      (23, 59, false),
    ]) {
      final hhmm = '${hora.toString().padLeft(2, '0')}:${minuto.toString().padLeft(2, '0')}';
      test('a las $hhmm (hora local) en vista Ahora destaca ${ayerPrimero ? "ayer" : "hoy"}', () {
        final instante = _horaMadrid(2027, 1, 15, hora, minuto);
        final plan = enlaces.resolverPlan(
          ine('37'),
          poblacion: mun('37', 'Béjar'),
          ahora: instante,
        );
        expect(plan.acciones, hasLength(2));
        expect(plan.aviso, avisoCambioTurno);
        expect(plan.acciones[0].destacada, isTrue);
        expect(plan.acciones[1].destacada, isFalse);

        if (ayerPrimero) {
          expect(plan.acciones[0].etiqueta, 'Ver la que empezó ayer, 14/1/2027, en Béjar');
          expect(plan.acciones[0].uri.toString(), contains('date=14/1/2027'));
          expect(plan.acciones[1].etiqueta, 'Ver la que empieza hoy, 15/1/2027, en Béjar');
          expect(plan.acciones[1].uri.toString(), contains('date=15/1/2027'));
        } else {
          expect(plan.acciones[0].etiqueta, 'Ver la que empieza hoy, 15/1/2027, en Béjar');
          expect(plan.acciones[0].uri.toString(), contains('date=15/1/2027'));
          expect(plan.acciones[1].etiqueta, 'Ver la que empezó ayer, 14/1/2027, en Béjar');
          expect(plan.acciones[1].uri.toString(), contains('date=14/1/2027'));
        }
      });
    }

    test('cambio de año (1 de enero → 31 de diciembre del año anterior) en las 5 plataformas con fecha', () {
      final anoNuevo = _horaMadrid(2027, 1, 1, 3, 0);

      // CGCOF (Béjar y Miranda de Ebro)
      final bejar = enlaces.resolverPlan(ine('37'), poblacion: mun('37', 'Béjar'), ahora: anoNuevo);
      expect(bejar.acciones[0].etiqueta, 'Ver la que empezó ayer, 31/12/2026, en Béjar');
      expect(bejar.acciones[0].uri.toString(), contains('date=31/12/2026'));
      expect(bejar.acciones[1].etiqueta, 'Ver la que empieza hoy, 1/1/2027, en Béjar');
      expect(bejar.acciones[1].uri.toString(), contains('date=1/1/2027'));

      final miranda = enlaces.resolverPlan(ine('09'), poblacion: mun('09', 'Miranda de Ebro'), ahora: anoNuevo);
      expect(miranda.acciones[0].uri.toString(), contains('date=31/12/2026'));
      expect(miranda.acciones[0].uri.toString(), contains('vpoblacion=09002194'));

      // Lleida
      final lleida = enlaces.resolverPlan(ine('25'), poblacion: mun('25', 'Lleida'), ahora: anoNuevo);
      expect(lleida.acciones[0].uri.toString(), contains('Any=2026&Mes=12&Dia=31'));
      expect(lleida.acciones[1].uri.toString(), contains('Any=2027&Mes=1&Dia=1'));

      // Soria
      final soria = enlaces.resolverPlan(ine('42'), poblacion: mun('42', 'Almazán'), ahora: anoNuevo);
      expect(soria.acciones[0].uri.toString(), contains('dia=31&mes=12&anio=2026'));
      expect(soria.acciones[1].uri.toString(), contains('dia=1&mes=1&anio=2027'));

      // Teruel
      final teruel = enlaces.resolverPlan(ine('44'), poblacion: mun('44', 'Teruel'), ahora: anoNuevo);
      expect(teruel.acciones[0].uri.toString(), contains('fecha=31/12/2026'));
      expect(teruel.acciones[1].uri.toString(), contains('fecha=01/01/2027'));

      // Valencia
      final valencia = enlaces.resolverPlan(ine('46'), poblacion: mun('46', 'València'), ahora: anoNuevo);
      expect(valencia.acciones[0].uri.toString(), contains('buscarFecha=31/12/2026'));
      expect(valencia.acciones[1].uri.toString(), contains('buscarFecha=01/01/2027'));
    });

    test('cambio de mes (1 de marzo normal y bisiesto, 1 de mayo)', () {
      // Año no bisiesto: 1/3/2027 → 28/2/2027
      final marzo2027 = enlaces.resolverPlan(
        ine('37'),
        poblacion: mun('37', 'Béjar'),
        ahora: _horaMadrid(2027, 3, 1, 9, 59),
      );
      expect(marzo2027.acciones[0].etiqueta, 'Ver la que empezó ayer, 28/2/2027, en Béjar');
      expect(marzo2027.acciones[0].uri.toString(), contains('date=28/2/2027'));
      expect(marzo2027.acciones[1].uri.toString(), contains('date=1/3/2027'));

      // Año bisiesto: 1/3/2028 → 29/2/2028
      final marzo2028 = enlaces.resolverPlan(
        ine('44'),
        poblacion: mun('44', 'Teruel'),
        ahora: _horaMadrid(2028, 3, 1, 3, 0),
      );
      expect(marzo2028.acciones[0].uri.toString(), contains('fecha=29/02/2028'));
      expect(marzo2028.acciones[1].uri.toString(), contains('fecha=01/03/2028'));

      // 1 de mayo a las 16:05 → hoy (1/5) primero, ayer (30/4) segundo
      final mayo2027 = enlaces.resolverPlan(
        ine('46'),
        poblacion: mun('46', 'València'),
        ahora: _horaMadrid(2027, 5, 1, 16, 5),
      );
      expect(mayo2027.acciones[0].uri.toString(), contains('buscarFecha=01/05/2027'));
      expect(mayo2027.acciones[1].uri.toString(), contains('buscarFecha=30/04/2027'));
    });

    test('Tarragona (sin fecha en la dirección): un solo botón y aviso en Ahora y en día elegido', () {
      final tarragona = mun('43', 'Tarragona');
      final ahora = _horaMadrid(2027, 1, 1, 3, 0);

      final planAhora = enlaces.resolverPlan(ine('43'), poblacion: tarragona, ahora: ahora);
      expect(planAhora.acciones, hasLength(1));
      expect(planAhora.acciones.single.etiqueta, 'Ver la guardia de Tarragona en la web del colegio');
      expect(planAhora.acciones.single.uri.toString(), 'https://www.coft.cat/font/gpobles.php?CODI=130');
      expect(planAhora.aviso, avisoCambioTurno);

      final planManana = enlaces.resolverPlan(
        ine('43'),
        poblacion: tarragona,
        ahora: ahora,
        diaElegido: DateTime(2027, 1, 2),
      );
      expect(planManana.acciones, hasLength(1));
      expect(planManana.acciones.single.etiqueta, 'Ver la guardia de Tarragona en la web del colegio');
      expect(planManana.acciones.single.uri.toString(), 'https://www.coft.cat/font/gpobles.php?CODI=130');
      expect(planManana.aviso, avisoSinFechaEnlace);
    });

    test('web marcada con muestra_vigente_ahora deja un solo botón sin aviso en Ahora', () {
      final enlacesVigente = EnlacesPoblacion.desdeJson(
        jsonEncode({
          'fecha_comprobacion': '2027-01-01',
          'provincias': {
            '37': {
              'clase': 'A',
              'muestra_vigente_ahora': true,
              'plantilla': 'https://ejemplo.invalid/?fecha={d}/{m}/{yyyy}&pob={codigo}',
              'codigos': {'bejar': '37000460'},
            },
          },
        }),
      );
      final plan = enlacesVigente.resolverPlan(
        ine('37'),
        poblacion: mun('37', 'Béjar'),
        ahora: _horaMadrid(2027, 1, 1, 3, 0),
      );
      expect(plan.acciones, hasLength(1));
      expect(plan.acciones.single.etiqueta, 'Ver la guardia de Béjar en la web del colegio');
      expect(plan.aviso, isNull);
    });

    test('C2: día elegido (Mañana y fecha del calendario) genera un único botón con esa fecha', () {
      final ahora = _horaMadrid(2027, 1, 1, 16, 5);
      final bejar = mun('37', 'Béjar');

      final manana = enlaces.resolverPlan(
        ine('37'),
        poblacion: bejar,
        ahora: ahora,
        diaElegido: DateTime(2027, 1, 2),
      );
      expect(manana.acciones, hasLength(1));
      expect(manana.aviso, isNull);
      expect(manana.acciones.single.etiqueta, 'Ver la guardia de Béjar del 2/1/2027 en la web del colegio');
      expect(
        manana.acciones.single.uri.toString(),
        'https://farmaciasguardia.farmaceuticos.com/web_guardias/Guardias.asp?date=2/1/2027&provincia=37&vmenu=1&vpoblacion=37000460',
      );

      final calendario = enlaces.resolverPlan(
        ine('37'),
        poblacion: bejar,
        ahora: ahora,
        diaElegido: DateTime(2027, 3, 20),
      );
      expect(calendario.acciones, hasLength(1));
      expect(calendario.aviso, isNull);
      expect(calendario.acciones.single.etiqueta, 'Ver la guardia de Béjar del 20/3/2027 en la web del colegio');
      expect(calendario.acciones.single.uri.toString(), contains('date=20/3/2027'));
    });

    test('C3: solo Tarragona avisa de que enseña la de hoy; el resto pide elegir el día en la web', () {
      final ahora = _horaMadrid(2027, 1, 1, 16, 5);
      final manana = DateTime(2027, 1, 2);

      // Tarragona (clase A sin fecha, comprobado que enseña hoy).
      final tgn = enlaces.resolverPlan(
        ine('43'),
        poblacion: mun('43', 'Tarragona'),
        ahora: ahora,
        diaElegido: manana,
      );
      expect(tgn.aviso, avisoSinFechaEnlace);

      // Resto: buscador (B), PDF (C), portada (D), avería/CAPTCHA (E), A sin código, datos y parcial.
      for (final (cod, nombre) in [
        ('49', 'Zamora'), // B
        ('34', 'Palencia'), // C
        ('04', 'Almería'), // D
        ('17', 'Girona'), // E
        ('37', 'Villamayor'), // A sin código (respaldo B)
        ('39', 'Santander'), // datos
        ('28', 'Alcalá de Henares'), // parcial
      ]) {
        final plan = enlaces.resolverPlan(
          ine(cod),
          poblacion: mun(cod, nombre),
          ahora: ahora,
          diaElegido: manana,
        );
        expect(
          plan.aviso,
          'Elige el día 2/1/2027 en la web del colegio',
          reason: '$cod $nombre',
        );
      }
    });
  });

  group('interfaz y accesibilidad', () {
    testWidgets('GPS en Béjar a las 16:05 muestra hoy destacado y ayer secundario, y abre cada URL', (tester) async {
      final abiertos = <String>[];
      _canal(tester, _canalEnlaces, (c) async {
        if (c.method == 'launch') abiertos.add((c.arguments as Map)['url'] as String);
        return true;
      });
      await tester.pumpWidget(
        _appHome(
          HomePage(
            repositorio: _repoVacio(),
            ubicacionInicial: const Ubicacion(40.3865, -5.7634, 'Tu ubicación', esGps: true),
            reloj: () => _horaMadrid(2027, 1, 1, 16, 5),
          ),
        ),
      );
      await tester.pumpAndSettle();

      const botonHoy = 'Ver la que empieza hoy, 1/1/2027, en Béjar';
      const botonAyer = 'Ver la que empezó ayer, 31/12/2026, en Béjar';
      expect(find.widgetWithText(FilledButton, botonHoy), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, botonAyer), findsOneWidget);
      expect(find.text(avisoCambioTurno), findsOneWidget);
      expect(find.text('Teléfono del colegio: 923121298'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text(botonHoy)).dy,
        lessThan(tester.getTopLeft(find.text(botonAyer)).dy),
      );

      await tester.tap(find.text(botonHoy));
      await tester.pumpAndSettle();
      await tester.tap(find.text(botonAyer));
      await tester.pumpAndSettle();
      expect(abiertos, [
        'https://farmaciasguardia.farmaceuticos.com/web_guardias/Guardias.asp?date=1/1/2027&provincia=37&vmenu=1&vpoblacion=37000460',
        'https://farmaciasguardia.farmaceuticos.com/web_guardias/Guardias.asp?date=31/12/2026&provincia=37&vmenu=1&vpoblacion=37000460',
      ]);
    });

    testWidgets('Béjar a las 03:00 muestra ayer primero y destacado (FilledButton)', (tester) async {
      await tester.pumpWidget(
        _appHome(
          HomePage(
            repositorio: _repoVacio(),
            ubicacionInicial: mun('37', 'Béjar').ubicacion(provincias),
            reloj: () => _horaMadrid(2027, 1, 1, 3, 0),
          ),
        ),
      );
      await tester.pumpAndSettle();

      const botonAyer = 'Ver la que empezó ayer, 31/12/2026, en Béjar';
      const botonHoy = 'Ver la que empieza hoy, 1/1/2027, en Béjar';
      expect(find.widgetWithText(FilledButton, botonAyer), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, botonHoy), findsOneWidget);
      expect(
        tester.getTopLeft(find.text(botonAyer)).dy,
        lessThan(tester.getTopLeft(find.text(botonHoy)).dy),
      );
    });

    testWidgets('C2 en HomePage: Mañana y fecha del calendario abren ese día en un único botón', (tester) async {
      final abiertos = <String>[];
      _canal(tester, _canalEnlaces, (c) async {
        if (c.method == 'launch') abiertos.add((c.arguments as Map)['url'] as String);
        return true;
      });
      await tester.pumpWidget(
        _appHome(
          HomePage(
            repositorio: _repoVacio(),
            ubicacionInicial: mun('37', 'Béjar').ubicacion(provincias),
            reloj: () => _horaMadrid(2027, 1, 1, 16, 5),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Mañana
      await tester.tap(find.text('Mañana'));
      await tester.pumpAndSettle();
      const botonManana = 'Ver la guardia de Béjar del 2/1/2027 en la web del colegio';
      expect(find.widgetWithText(FilledButton, botonManana), findsOneWidget);
      expect(find.textContaining('empezó ayer'), findsNothing);
      expect(find.text(avisoCambioTurno), findsNothing);
      await tester.tap(find.text(botonManana));
      await tester.pumpAndSettle();

      // Calendario (20 de enero de 2027)
      await tester.tap(find.byTooltip('Elegir fecha'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('20'));
      final ok = MaterialLocalizations.of(tester.element(find.byType(DatePickerDialog))).okButtonLabel;
      await tester.tap(find.text(ok));
      await tester.pumpAndSettle();

      const botonCal = 'Ver la guardia de Béjar del 20/1/2027 en la web del colegio';
      expect(find.widgetWithText(FilledButton, botonCal), findsOneWidget);
      await tester.tap(find.text(botonCal));
      await tester.pumpAndSettle();

      expect(abiertos, [
        'https://farmaciasguardia.farmaceuticos.com/web_guardias/Guardias.asp?date=2/1/2027&provincia=37&vmenu=1&vpoblacion=37000460',
        'https://farmaciasguardia.farmaceuticos.com/web_guardias/Guardias.asp?date=20/1/2027&provincia=37&vmenu=1&vpoblacion=37000460',
      ]);

      // Al quitar la fecha vuelve a «Ahora» con los dos botones.
      await tester.tap(find.byTooltip('Quitar fecha'));
      await tester.pumpAndSettle();
      expect(find.text('Ver la que empieza hoy, 1/1/2027, en Béjar'), findsOneWidget);
      expect(find.text('Ver la que empezó ayer, 31/12/2026, en Béjar'), findsOneWidget);
    });

    testWidgets('provincia sin fecha en la dirección (Tarragona) muestra solo aviso en Ahora y aviso de hoy en Mañana', (tester) async {
      final abiertos = <String>[];
      _canal(tester, _canalEnlaces, (c) async {
        if (c.method == 'launch') abiertos.add((c.arguments as Map)['url'] as String);
        return true;
      });
      await tester.pumpWidget(
        _appHome(
          HomePage(
            repositorio: _repoVacio(),
            ubicacionInicial: mun('43', 'Tarragona').ubicacion(provincias),
            reloj: () => _horaMadrid(2027, 1, 1, 3, 0),
          ),
        ),
      );
      await tester.pumpAndSettle();

      const boton = 'Ver la guardia de Tarragona en la web del colegio';
      expect(find.widgetWithText(FilledButton, boton), findsOneWidget);
      expect(find.textContaining('empezó ayer'), findsNothing);
      expect(find.text(avisoCambioTurno), findsOneWidget);

      await tester.tap(find.text('Mañana'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, boton), findsOneWidget);
      expect(find.text(avisoSinFechaEnlace), findsOneWidget);

      await tester.tap(find.text(boton));
      await tester.pumpAndSettle();
      expect(abiertos, ['https://www.coft.cat/font/gpobles.php?CODI=130']);
    });

    testWidgets('C3 en HomePage: Zamora en Mañana muestra «Elige el día 2/1/2027 en la web del colegio»', (tester) async {
      await tester.pumpWidget(
        _appHome(
          HomePage(
            repositorio: _repoVacio(),
            ubicacionInicial: mun('49', 'Zamora').ubicacion(provincias),
            reloj: () => _horaMadrid(2027, 1, 1, 16, 5),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Mañana'));
      await tester.pumpAndSettle();
      expect(find.text('Elige el día 2/1/2027 en la web del colegio'), findsOneWidget);
      expect(find.text(avisoSinFechaEnlace), findsNothing);
    });

    testWidgets('C4 en mapa: el botón «Ver colegio» en Ahora abre el panel con las dos guardias', (tester) async {
      final abiertos = <String>[];
      _canal(tester, _canalEnlaces, (c) async {
        if (c.method == 'launch') abiertos.add((c.arguments as Map)['url'] as String);
        return true;
      });
      await tester.pumpWidget(
        _appHome(
          HomePage(
            repositorio: _repoVacio(),
            ubicacionInicial: const Ubicacion(40.3865, -5.7634, 'Tu ubicación', esGps: true),
            reloj: () => _horaMadrid(2027, 1, 1, 3, 0),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Ver mapa'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Ver colegio'), findsOneWidget);

      await tester.tap(find.text('Ver colegio'));
      await tester.pumpAndSettle();

      // No abre una fecha a ciegas: muestra el panel con ambas guardias (ayer primero a las 03:00).
      expect(abiertos, isEmpty);
      const botonAyer = 'Ver la que empezó ayer, 31/12/2026, en Béjar';
      const botonHoy = 'Ver la que empieza hoy, 1/1/2027, en Béjar';
      expect(find.widgetWithText(FilledButton, botonAyer), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, botonHoy), findsOneWidget);
      expect(find.text(avisoCambioTurno), findsOneWidget);

      await tester.tap(find.text(botonAyer));
      await tester.pumpAndSettle();
      expect(abiertos, [
        'https://farmaciasguardia.farmaceuticos.com/web_guardias/Guardias.asp?date=31/12/2026&provincia=37&vmenu=1&vpoblacion=37000460',
      ]);
    });

    testWidgets('farmacia sin titular (Cantabria) muestra su dirección como título sin repetirla', (tester) async {
      final ahora = _horaMadrid(2027, 1, 1, 12, 0);
      final inicioMin = _horaMadrid(2027, 1, 1, 9, 0).millisecondsSinceEpoch ~/ 60000;
      final finMin = _horaMadrid(2027, 1, 1, 22, 0).millisecondsSinceEpoch ~/ 60000;
      final motor = GuardiasEngine(
        farmacias: const [
          Farmacia(
            id: 'CB:121',
            titular: '',
            direccion: 'CL. CALVO SOTELO, 2',
            localidad: 'Santander',
            telefono: '942211111',
            lat: 43.4623,
            lon: -3.8099,
            precision: 'portal',
            fuente: Fuente(
              id: 'COF-CANTABRIA',
              editor: 'Colegio Oficial de Farmacéuticos de Cantabria',
              url: 'https://cofcantabria.org/cofguardiasclient/',
              licencia: 'Autorización de reutilización (PI-SAN-DGFH/2026/0004)',
            ),
          ),
        ],
        zonas: const ['Santander'],
        turnos: [
          TurnoIndexado(0, 0, inicioMin, finMin, TipoTurno.diurna, true),
        ],
        generado: ahora,
      );
      await tester.pumpWidget(
        _appHome(
          HomePage(
            repositorio: SnapshotRepository(motor),
            ubicacionInicial: const Ubicacion(43.4623, -3.8099, 'Santander'),
            reloj: () => ahora,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('CL. CALVO SOTELO, 2'), findsOneWidget);
      expect(find.text('Santander'), findsWidgets);
      expect(find.textContaining('Farmacia '), findsNothing);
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
        _appHome(
          HomePage(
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
        _appHome(
          HomePage(
            repositorio: _repoVacio(),
            ubicacionInicial: mun('37', 'Béjar').ubicacion(provincias),
            reloj: () => _horaMadrid(2027, 1, 1, 16, 5),
            verificarConexion: (_) async => false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ver la que empieza hoy, 1/1/2027, en Béjar'));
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

    testWidgets('TalkBack lee los dos botones completos y caben al 200 % sin cortes a 320 px', (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final semantica = tester.ensureSemantics();

      final puebloLargo = mun('42', 'Burgo de Osma-Ciudad de Osma');
      final botonHoy = 'Ver la que empieza hoy, 1/1/2027, en ${puebloLargo.nombre}';
      final botonAyer = 'Ver la que empezó ayer, 31/12/2026, en ${puebloLargo.nombre}';

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(320, 800), textScaler: TextScaler.linear(2)),
            child: ProvinciaPage(
              provincia: ine('42'),
              provincias: provincias,
              poblacion: puebloLargo,
              enlaces: enlaces,
              reloj: () => _horaMadrid(2027, 1, 1, 16, 5),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      for (final texto in [botonHoy, botonAyer]) {
        await tester.scrollUntilVisible(
          find.text(texto),
          100,
          scrollable: find.byType(Scrollable).last,
        );
        expect(
          tester.getSemantics(find.text(texto)),
          isSemantics(label: texto, isButton: true, hasTapAction: true),
        );
      }
      await tester.scrollUntilVisible(
        find.text(avisoCambioTurno),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text(avisoCambioTurno), findsOneWidget);
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      semantica.dispose();
    });
  });
}
