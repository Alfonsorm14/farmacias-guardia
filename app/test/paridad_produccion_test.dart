import 'fixtures/paridad.dart';

/// Auditoría intencionadamente real: misma BD y misma exportación, sin fechas supuestas.
void main() {
  verificarParidad(
    'assets/snapshot.json',
    'test/fixtures/paridad_api.json',
    'auditoría de producción: app y API coinciden tras la exportación',
  );
}
