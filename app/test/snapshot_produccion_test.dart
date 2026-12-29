import 'dart:convert';
import 'dart:io';

import 'package:farmacias_guardia/data/guardias_engine.dart';
import 'package:flutter_test/flutter_test.dart';

/// Auditoría intencionadamente real, sin suponer qué meses siguen sin publicar.
void main() {
  test('la exportación de producción conserva el volumen y las zonas', () {
    final motor = GuardiasEngine.desdeJson(
      jsonDecode(File('assets/snapshot.json').readAsStringSync()) as Map<String, dynamic>,
    );
    expect(motor.farmacias.length, greaterThan(800));
    expect(motor.turnos.length, greaterThan(50000));
    expect(motor.zonas, contains('SANT ANTONI'));
  });
}
