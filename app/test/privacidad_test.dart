import 'dart:io';

import 'package:farmacias_guardia/data/repository.dart';
import 'package:farmacias_guardia/models.dart';
import 'package:farmacias_guardia/ui/acerca_de.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class PrivacyRepository extends SnapshotRepository {
  @override
  Future<List<Fuente>> fuentes() async => const [];
}

void main() {
  test('docs/PRIVACIDAD.md explica el enlace al colegio con población o código sin coordenadas', () {
    final doc = File('../docs/PRIVACIDAD.md').readAsStringSync();
    expect(doc, contains('nombre o el código de la población'));
    expect(doc, contains('nunca tus coordenadas GPS'));
    expect(doc, contains('portapapeles'));
  });

  test('la política web explica el cálculo de provincia y la web del colegio con población', () {
    final politica = File('../web/privacidad.html').readAsStringSync();
    expect(politica, contains('identificar tu provincia con los límites del IGN incluidos en la app'));
    expect(politica, contains('Ver la guardia de &lt;población&gt; en la web del colegio'));
    expect(politica, contains('nombre o el código de la población'));
    expect(politica, contains('La app no incluye tus coordenadas en el enlace'));
    expect(politica, contains('Autorización de reutilización solicitada'));
  });

  test('las instantáneas anteriores muestran el estado correcto de la autorización de Alicante', () {
    const fuente = Fuente(
      id: 'COF-ALICANTE',
      editor: 'COF de Alicante',
      url: 'https://cofalicante.com/farmacias-de-guardia/',
      licencia: 'Datos proporcionados por el COF de Alicante para uso informativo',
    );
    expect(fuente.licenciaVisible, endsWith('Autorización de reutilización solicitada'));
  });

  testWidgets(
    'privacidad explica cálculo local y comunicaciones con terceros',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: AcercaDePage(repositorio: PrivacyRepository())),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.textContaining('ningún servidor propio'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.textContaining('guardias se calculan en el teléfono'),
        findsOneWidget,
      );
      expect(
        find.textContaining('IGN recibe tu dirección IP y la zona mostrada'),
        findsOneWidget,
      );
      expect(
        find.textContaining('envía el texto a CartoCiudad'),
        findsOneWidget,
      );
      expect(
        find.textContaining('con el nombre o el código de la población'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Google Maps solo cuando pulsas «Cómo llegar»'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Sin registro, sin publicidad, sin analítica'),
        findsOneWidget,
      );
    },
  );
}
