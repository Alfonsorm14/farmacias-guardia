/// Preferencias guardadas solo en el teléfono.
library;

import 'package:shared_preferences/shared_preferences.dart';

import '../location.dart';

const _clave = 'ultimo_lugar';
const _claveProvincia = 'ultima_provincia';

/// Guarda el último lugar elegido a mano (nunca la posición GPS).
Future<void> guardarUltimoLugar(Ubicacion u) async {
  if (u.esGps) return;
  try {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_clave, [
      u.lat.toString(), u.lon.toString(), u.etiqueta,
      if (u.nombresLocalidad.isNotEmpty) ...[u.provinciaIne ?? '', ...u.nombresLocalidad],
    ]);
  } catch (_) {
    // Sin almacenamiento disponible: no es imprescindible.
  }
}

/// Guarda la última provincia elegida a mano (código INE). Sustituye al último lugar.
Future<void> guardarUltimaProvincia(String ine) async {
  try {
    final p = await SharedPreferences.getInstance();
    await p.setString(_claveProvincia, ine);
    await p.remove(_clave);
  } catch (_) {
    // Sin almacenamiento disponible: no es imprescindible.
  }
}

/// Código INE de la última provincia elegida a mano, si la hay.
Future<String?> leerUltimaProvincia() async {
  try {
    return (await SharedPreferences.getInstance()).getString(_claveProvincia);
  } catch (_) {
    return null;
  }
}

/// Último lugar elegido a mano, si lo hay.
Future<Ubicacion?> leerUltimoLugar() async {
  try {
    final p = await SharedPreferences.getInstance();
    final v = p.getStringList(_clave);
    if (v == null || v.length < 3) return null;
    final lat = double.tryParse(v[0]), lon = double.tryParse(v[1]);
    if (lat == null || lon == null) return null;
    return Ubicacion(lat, lon, v[2],
      provinciaIne: v.length > 3 && v[3].isNotEmpty ? v[3] : null,
      nombresLocalidad: v.length > 4 ? v.sublist(4) : const [],
    );
  } catch (_) {
    return null;
  }
}
