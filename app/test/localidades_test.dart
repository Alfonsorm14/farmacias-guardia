import 'dart:io';

import 'package:farmacias_guardia/data/buscador.dart';
import 'package:farmacias_guardia/data/catalogo_lugares.dart';
import 'package:farmacias_guardia/data/guardias_engine.dart';
import 'package:farmacias_guardia/data/repository.dart';
import 'package:farmacias_guardia/location.dart';
import 'package:farmacias_guardia/ui/elegir_lugar.dart';
import 'package:farmacias_guardia/ui/home_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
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
      repositorio: repo, ubicacionInicial: const Ubicacion(42.8, -1.6, 'Inicio'),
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
}
