import 'dart:convert';
import 'dart:io';

import 'package:farmacias_guardia/data/guardias_engine.dart';
import 'package:farmacias_guardia/models.dart';
import 'package:farmacias_guardia/tiempo.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/baleares.dart';

/// Pruebas del motor sobre la instantánea real (assets/snapshot.json).
void main() {
  late GuardiasEngine motor;
  late GuardiasEngine motorConRespaldo;

  ResultadoGuardias dia(GuardiasEngine engine, int year, int month, int day) =>
      engine.consultar(
        lat: 39.5696,
        lon: 2.6502,
        desde: inicioDiaMadrid(year, month, day),
        hasta: inicioDiaMadrid(year, month, day + 1),
      );

  setUpAll(() {
    final texto = File('assets/snapshot.json').readAsStringSync();
    motor = GuardiasEngine.desdeJson(jsonDecode(texto) as Map<String, dynamic>);
    motorConRespaldo = sinCuadranteBaleares2027(motor);
  });

  test('carga la instantánea completa', () {
    expect(motor.farmacias.length, greaterThan(800));
    expect(motor.turnos.length, greaterThan(50000));
    expect(motor.zonas, contains('SANT ANTONI'));
  });

  test('Mula en octubre: avisa de que su agrupación solo tiene publicado enero', () {
    final r = motor.consultar(
        lat: 38.0413, lon: -1.4904, desde: DateTime.utc(2026, 10, 20, 8), hasta: DateTime.utc(2026, 10, 21, 8));
    expect(r.cobertura, isTrue);
    expect(r.aviso, isNotNull);
    expect(r.aviso, contains('AGRUPACION 5 (MULA)'));
    expect(r.aviso, contains('31/1/2026'));
    // En enero sí hay turno propio: sin aviso.
    final enero = motor.consultar(
        lat: 38.0413, lon: -1.4904, desde: DateTime.utc(2026, 1, 15, 8), hasta: DateTime.utc(2026, 1, 16, 8));
    expect(enero.aviso, isNull);
    expect(enero.guardias.any((g) => g.turno.zona == 'AGRUPACION 5 (MULA)'), isTrue);
  });

  test('Zaragoza: el ámbito es el término municipal, no la caja de las farmacias del día', () {
    final instante = DateTime.utc(2026, 10, 19, 12);
    for (final (lat, lon) in [(41.6700, -0.9050), (41.6175, -0.9240), (41.6300, -0.9600)]) {
      final r = motor.consultar(lat: lat, lon: lon, desde: instante);
      expect(r.guardias.any((g) => g.farmacia.fuente?.id == 'ZGZ-AYTO'), isTrue, reason: '$lat,$lon');
    }
    // Utebo y Cuarte de Huerva no son Zaragoza.
    for (final (lat, lon) in [(41.7090, -0.9950), (41.5950, -0.9330)]) {
      final r = motor.consultar(lat: lat, lon: lon, desde: instante);
      expect(r.guardias.any((g) => g.farmacia.fuente?.id == 'ZGZ-AYTO'), isFalse, reason: '$lat,$lon');
    }
  });

  test('Pozuelo y Coslada no reciben las guardias de Madrid capital', () {
    for (final (lat, lon) in [(40.4357, -3.8130), (40.4238, -3.5610)]) {
      final r = motor.consultar(lat: lat, lon: lon, desde: DateTime.utc(2026, 10, 10, 12));
      expect(r.guardias.any((g) => g.farmacia.fuente?.id == 'MAD-AYTO-DATOSABIERTOS'), isFalse);
    }
  });

  test('fecha anterior a los datos: no es "aún no publicado"', () {
    final r = motor.consultar(
        lat: 42.8169, lon: -1.6432, desde: DateTime.utc(2026, 3, 14, 23), hasta: DateTime.utc(2026, 3, 15, 23));
    expect(r.guardias, isEmpty);
    expect(r.mensaje, 'No tenemos los turnos oficiales de esa fecha');
  });

  test('Yecla en marzo: su zona no está publicada aunque haya datos antes y después', () {
    final r = motor.consultar(
        lat: 38.6136, lon: -1.1146, desde: DateTime.utc(2026, 3, 14, 23), hasta: DateTime.utc(2026, 3, 15, 23));
    expect(r.aviso, contains('no ha publicado los turnos de tu zona'));
    expect(r.aviso, isNot(contains('hasta el')));
  });

  test('Albudeite: urgencia diurna sin horario publicado, en Hoy pero no en Ahora', () {
    final hoy = motor.consultar(
        lat: 38.0289, lon: -1.3851, desde: DateTime.utc(2026, 10, 19, 22), hasta: DateTime.utc(2026, 10, 20, 22), radioKm: 3);
    final albudeite = hoy.guardias.where((g) => g.farmacia.id == 'MU:383').toList();
    expect(albudeite, hasLength(1));
    expect(albudeite.first.turno.horarioConfirmado, isFalse);
    final ahora = motor.consultar(lat: 38.0289, lon: -1.3851, desde: DateTime.utc(2026, 10, 20, 1), radioKm: 3);
    expect(ahora.guardias.any((g) => g.farmacia.id == 'MU:383'), isFalse);
  });

  test('Palma: zona con cuadrante anual, sin aviso', () {
    final r = motor.consultar(lat: 39.5696, lon: 2.6502, desde: DateTime.utc(2026, 10, 20, 22));
    expect(r.aviso, isNull);
  });

  test('Palma, 15 de enero de 2027: muestra los turnos del mismo día de 2026 con aviso', () {
    final actual = dia(motorConRespaldo, 2027, 1, 15);
    final anterior = dia(motorConRespaldo, 2026, 1, 15);
    expect(anterior.guardias, isNotEmpty);
    expect(actual.aviso, avisoRespaldoBaleares);
    expect(actual.datosHasta, anterior.datosHasta);
    expect(actual.guardias.map((g) => g.farmacia.id), anterior.guardias.map((g) => g.farmacia.id));
    for (final (i, guardia) in actual.guardias.indexed) {
      expect(guardia.turno.respaldoAnio, 2026);
      expect(guardia.turno.inicio, anterior.guardias[i].turno.inicio.add(const Duration(days: 365)));
      expect(guardia.turno.fin, anterior.guardias[i].turno.fin.add(const Duration(days: 365)));
    }
  });

  test('Palma, 15 de enero de 2027: un turno oficial retira el respaldo de todo el día', () {
    final farmacia = motor.farmacias.indexWhere((f) => f.id == 'IB:0efd04c9a719');
    final zona = motor.zonas.indexOf('PALMA');
    final minuto = DateTime.utc(2027, 1, 15, 8).millisecondsSinceEpoch ~/ 60000;
    final oficial = TurnoIndexado(farmacia, zona, minuto, minuto + 13 * 60, TipoTurno.diurna, true);
    final actualizado = GuardiasEngine(
      farmacias: motor.farmacias,
      zonas: motor.zonas,
      turnos: [...motorConRespaldo.turnos, oficial],
      generado: motor.generado,
    );
    final actual = dia(actualizado, 2027, 1, 15);
    expect(actual.guardias.single.farmacia.id, 'IB:0efd04c9a719');
    expect(actual.guardias.single.turno.respaldoAnio, isNull);
    expect(actual.aviso, isNull);
    expect(dia(actualizado, 2027, 1, 16).aviso, avisoRespaldoBaleares);
  });

  test('Palma, 1 de marzo de 2027: sin respaldo, ni de la noche anterior', () {
    final febrero = dia(motorConRespaldo, 2027, 2, 28);
    expect(febrero.guardias.any((g) => enMadrid(g.turno.fin).month == 3), isTrue);
    final marzo = dia(motorConRespaldo, 2027, 3, 1);
    expect(marzo.guardias, isEmpty);
    expect(marzo.aviso, isNull);
  });

  test('fuentes: atribución, ámbito municipal y fecha de descarga', () {
    final ids = {for (final f in motor.fuentes) f.id: f};
    expect(ids.keys, containsAll(['IB-CAIB-2026', 'MU-BORM-2026', 'NA-DATOSABIERTOS', 'MAD-AYTO-DATOSABIERTOS', 'ZGZ-AYTO']));
    expect(ids['MAD-AYTO-DATOSABIERTOS']!.municipal, isTrue);
    expect(ids['ZGZ-AYTO']!.municipal, isTrue);
    expect(ids['IB-CAIB-2026']!.municipal, isFalse);
    for (final f in motor.fuentes) {
      expect(f.descargado, isNotNull, reason: f.id);
      expect(f.descargado!.isUtc, isTrue);
      expect(f.descargado!.year, greaterThanOrEqualTo(2026));
    }
  });

  test('Palma, 1 de enero de 2026 a las 23:00: las tres nocturnas', () {
    final r = motor.consultar(lat: 39.5696, lon: 2.6502, desde: DateTime.utc(2026, 1, 1, 22), radioKm: 15);
    expect(r.cobertura, isTrue);
    final titulares = r.guardias.map((g) => g.farmacia.titular).toSet();
    expect(titulares, containsAll(['ALCOVER CASASNOVAS, R', 'REAL VICENS', 'GOMEZ GARCIA']));
    expect(r.guardias.every((g) => g.turno.activoEn(DateTime.utc(2026, 1, 1, 22))), isTrue);
    // Ordenadas por distancia
    for (var i = 1; i < r.guardias.length; i++) {
      expect(r.guardias[i].distanciaKm, greaterThanOrEqualTo(r.guardias[i - 1].distanciaKm!));
    }
  });

  test('Sant Antoni, 1 de enero de 2026: Bru Bonilla de día y de noche', () {
    final r = motor.consultar(
        lat: 38.9806, lon: 1.3036, desde: DateTime.utc(2025, 12, 31, 23), hasta: DateTime.utc(2026, 1, 1, 23), radioKm: 6);
    final bru = r.guardias.where((g) => g.farmacia.titular == 'BRU BONILLA').map((g) => g.turno.tipo).toSet();
    expect(bru, containsAll([TipoTurno.diurna, TipoTurno.nocturna]));
  });

  test('Pamplona tiene guardias de Navarra con coordenadas oficiales', () {
    final r = motor.consultar(
        lat: 42.8169, lon: -1.6432, desde: DateTime.utc(2026, 10, 18, 22), hasta: DateTime.utc(2026, 10, 19, 22), radioKm: 10);
    expect(r.cobertura, isTrue);
    expect(r.guardias, isNotEmpty);
    expect(r.guardias.every((g) => g.farmacia.id.startsWith('NA:') && !g.farmacia.ubicacionAproximada), isTrue);
  });

  test('Madrid ciudad sí; Alcalá de Henares no hereda las guardias de la capital', () {
    final madrid = motor.consultar(lat: 40.4168, lon: -3.7038, desde: DateTime.utc(2026, 10, 20, 10));
    expect(madrid.cobertura, isTrue);
    expect(madrid.guardias, isNotEmpty);
    expect(madrid.datosHasta!.isAfter(DateTime.utc(2026, 10, 31)), isTrue);
    final alcala = motor.consultar(lat: 40.4818, lon: -3.3643, desde: DateTime.utc(2026, 10, 20, 10));
    expect(alcala.cobertura, isFalse);
  });

  test('Madrid después de lo publicado: aún no publicado, no "sin guardia"', () {
    // La fecha se calcula a partir de los datos: Madrid publica mes a mes y una fecha fija
    // deja de ser "no publicada" en cuanto sale el mes siguiente.
    final hoy = motor.consultar(lat: 40.4168, lon: -3.7038, desde: DateTime.utc(2026, 10, 20, 10));
    final despues = hoy.datosHasta!.add(const Duration(days: 3));
    final r = motor.consultar(lat: 40.4168, lon: -3.7038, desde: despues);
    expect(r.cobertura, isTrue);
    expect(r.guardias, isEmpty);
    expect(r.mensaje, 'Aún no hay turnos oficiales publicados para esta fecha');
  });

  test('Burgos no tiene cobertura', () {
    final r = motor.consultar(lat: 42.3439, lon: -3.6969, desde: DateTime.utc(2026, 10, 19, 20));
    expect(r.cobertura, isFalse);
    expect(r.mensaje, 'Sin datos oficiales para esta zona');
    expect(r.guardias, isEmpty);
  });

  test('fuera del año publicado: cobertura sí, guardias no', () {
    final r = motor.consultar(lat: 39.5696, lon: 2.6502, desde: DateTime.utc(2030, 6, 1, 12));
    expect(r.cobertura, isTrue);
    expect(r.guardias, isEmpty);
    expect(r.mensaje, 'Aún no hay turnos oficiales publicados para esta fecha');
  });

  test('una farmacia en varios cuadrantes a la misma hora sale una vez', () {
    final r = motor.consultar(lat: 39.5696, lon: 2.6502, desde: DateTime.utc(2026, 1, 1, 22), radioKm: 40);
    final claves = r.guardias.map((g) => '${g.farmacia.id}|${g.turno.inicio}|${g.turno.fin}').toList();
    expect(claves.toSet().length, claves.length);
  });

  test('distanciaKm', () {
    expect(distanciaKm(39.5696, 2.6502, 39.5696, 2.6502), 0);
    expect(distanciaKm(37.9922, -1.1307, 37.6257, -0.9966), closeTo(42.7, 1.5));
  });

  test('cobertura: ámbitos, hasta cuándo hay turnos y zonas parciales', () {
    final ahora = DateTime.utc(2026, 10, 20, 10);
    final c = {for (final x in motorConRespaldo.cobertura(ahora)) x.ambito: x};
    expect(c.keys, containsAll(['Illes Balears', 'Región de Murcia', 'Navarra', 'Madrid (ciudad)']));
    final baleares = c['Illes Balears']!;
    expect(baleares.vigenteEn(ahora), isTrue);
    expect(baleares.parcial, isFalse);
    expect(baleares.hasta!.year, 2026);
    expect(baleares.hasta!.month, 12);
    // Murcia: en octubre solo las agrupaciones con cuadrante anual (y las asignaciones en texto).
    final murcia = c['Región de Murcia']!;
    expect(murcia.vigenteEn(ahora), isTrue);
    expect(murcia.parcial, isTrue);
    expect(murcia.zonasConTurnos, greaterThan(5));
    expect(murcia.zonasConTurnos, lessThan(murcia.zonas));
    expect(c['Madrid (ciudad)']!.municipal, isTrue);
    // Los vigentes van primero.
    final lista = motor.cobertura(ahora);
    final primeraNoVigente = lista.indexWhere((x) => !x.vigenteEn(ahora));
    if (primeraNoVigente >= 0) {
      expect(lista.skip(primeraNoVigente).every((x) => !x.vigenteEn(ahora)), isTrue);
    }
    // En 2027 ya no hay nada de Baleares publicado.
    final despues = {for (final x in motorConRespaldo.cobertura(DateTime.utc(2027, 3, 1))) x.ambito: x};
    expect(despues['Illes Balears']!.vigenteEn(DateTime.utc(2027, 3, 1)), isFalse);
  });
}
