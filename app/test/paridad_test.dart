import 'fixtures/paridad.dart';

/// Paridad funcional fija, independiente de las descargas diarias.
void main() {
  verificarParidad(
    '../tests/fixtures/guardias_sample.json',
    '../tests/fixtures/paridad_sample.json',
    'app y API coinciden en todos los casos fijos',
  );
}
