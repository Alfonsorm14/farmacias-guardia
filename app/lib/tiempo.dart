/// Fechas y horas en la zona oficial española correspondiente (Europe/Madrid o
/// Atlantic/Canary para las provincias 35 y 38), sea cual sea la zona del teléfono.
library;

import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

bool _iniciado = false;

void _asegurarInicio() {
  if (!_iniciado) {
    tzdata.initializeTimeZones();
    _iniciado = true;
  }
}

tz.Location get zonaMadrid {
  _asegurarInicio();
  return tz.getLocation('Europe/Madrid');
}

tz.Location get zonaCanarias {
  _asegurarInicio();
  return tz.getLocation('Atlantic/Canary');
}

bool esCanarias(String? ine) => ine == '35' || ine == '38';

tz.Location zonaParaProvincia(String? ine) =>
    esCanarias(ine) ? zonaCanarias : zonaMadrid;

/// El instante [d] expresado en hora de Madrid.
tz.TZDateTime enMadrid(DateTime d) => tz.TZDateTime.from(d, zonaMadrid);

/// El instante [d] en la hora oficial de la provincia [ine] (Canarias o península).
tz.TZDateTime enZona(DateTime d, {String? ine}) =>
    tz.TZDateTime.from(d, zonaParaProvincia(ine));

/// Medianoche (hora de Madrid) del día natural de Madrid [anio]-[mes]-[dia].
tz.TZDateTime inicioDiaMadrid(int anio, int mes, int dia) =>
    tz.TZDateTime(zonaMadrid, anio, mes, dia);
