import 'package:farmacias_guardia/data/guardias_engine.dart';
import 'package:farmacias_guardia/tiempo.dart';

/// Reproduce la ausencia de datos de 2027 aunque la instantánea ya haya recibido el calendario.
GuardiasEngine sinCuadranteBaleares2027(GuardiasEngine motor) {
  final inicio = inicioDiaMadrid(2027, 1, 1).millisecondsSinceEpoch ~/ 60000;
  return GuardiasEngine(
    farmacias: motor.farmacias,
    zonas: motor.zonas,
    turnos: motor.turnos.where((t) =>
        t.inicioMin < inicio ||
        motor.farmacias[t.farmacia].fuente?.id != 'IB-CAIB-2026').toList(),
    generado: motor.generado,
    fuentes: motor.fuentes,
  );
}
