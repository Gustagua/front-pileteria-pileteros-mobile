// QA #8 (G-20): `duracion` pasó de `!= null ? x! : null` a `?.`; mismo resultado.
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/notifications/active_visits_tracker.dart';

ActiveVisitState _visita({DateTime? salida}) => ActiveVisitState(
  visitaId: 'v1',
  cuentaId: 'c1',
  cuentaNombre: 'Cuenta',
  pileteroId: 'p1',
  pileteroNombre: 'Piletero',
  entradaTimestamp: DateTime(2026, 12, 21, 9, 0),
  salidaTimestamp: salida,
);

void main() {
  test('visita activa: sin duración ni duración formateada', () {
    final v = _visita();
    expect(v.isActiva, isTrue);
    expect(v.duracion, isNull);
    expect(v.duracionFormateada, isNull);
  });

  test('visita cerrada: duración = salida - entrada', () {
    final v = _visita(salida: DateTime(2026, 12, 21, 10, 30));
    expect(v.isActiva, isFalse);
    expect(v.duracion, const Duration(hours: 1, minutes: 30));
    expect(v.duracionFormateada, '1h 30m');
  });

  test('al cerrar una visita activa pasa a tener duración', () {
    final v = _visita();
    v.salidaTimestamp = DateTime(2026, 12, 21, 9, 45);
    expect(v.duracion, const Duration(minutes: 45));
    expect(v.duracionFormateada, '45m');
  });
}
