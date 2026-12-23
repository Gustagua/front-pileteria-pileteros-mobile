// Los días de atraso se cuentan en hora de Argentina (mobile#147, decisión de
// Cristian del 22/12/2026), esté el teléfono en la zona que esté.
//
// Los instantes van en UTC (Argentina es UTC−3), así el resultado no depende de
// la zona de la máquina que corre el test.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/reports/viewmodels/task_schedule_presenter.dart';
import 'package:gustagua_core/gustagua_core.dart'
    show TareaPiscina, TipoFrecuencia;

/// El instante de una hora de Argentina.
DateTime _ar(int month, int day, int hour, [int minute = 0, int year = 2026]) =>
    DateTime.utc(year, month, day, hour + 3, minute);

TareaPiscina _diaria(DateTime ultima) => TareaPiscina(
  tareaId: 1,
  piscinaId: 7,
  obligatorio: false,
  tipoFrecuencia: TipoFrecuencia.diaria,
  ultimaEjecucion: ultima,
);

void main() {
  const presenter = TaskSchedulePresenter();

  String? texto(DateTime ultima, DateTime ahora) =>
      presenter.describeDueDate(_diaria(ultima), ahora);

  group('una tarea hecha después de las 21:00', () {
    for (final (hour, minute) in [(21, 0), (21, 30), (23, 59)]) {
      test('a las $hour:$minute cuenta en ese día, no en el siguiente', () {
        final hecha = _ar(12, 20, hour, minute);

        expect(texto(hecha, _ar(12, 20, 23, 59)), '✓ Realizada hoy');
        expect(texto(hecha, _ar(12, 21, 10)), 'Hoy');
        expect(texto(hecha, _ar(12, 22, 10)), 'Atrasada 1 día');
        expect(texto(hecha, _ar(12, 23, 10)), 'Atrasada 2 días');
      });
    }

    test('a las 20:59, igual que a las 21:00', () {
      expect(texto(_ar(12, 20, 20, 59), _ar(12, 22, 10)), 'Atrasada 1 día');
    });
  });

  test('«hoy» no cambia a las 21:00 de Argentina', () {
    final hecha = _ar(12, 20, 10);

    expect(texto(hecha, _ar(12, 21, 20, 59)), 'Hoy');
    expect(texto(hecha, _ar(12, 21, 21)), 'Hoy');
    expect(texto(hecha, _ar(12, 21, 23, 59)), 'Hoy');
    expect(texto(hecha, _ar(12, 22, 0)), 'Atrasada 1 día');
  });

  test('cambio de año', () {
    final hecha = _ar(12, 31, 22);

    expect(texto(hecha, _ar(1, 1, 8, 0, 2027)), 'Hoy');
    expect(texto(hecha, _ar(1, 2, 8, 0, 2027)), 'Atrasada 1 día');
  });

  test('el grupo y el orden de las atrasadas usan el mismo día', () {
    final grupos = presenter.groupByClassification([
      _diaria(_ar(12, 20, 22)),
    ], _ar(12, 21, 22));

    expect(grupos[TaskClassification.today], hasLength(1));
    expect(grupos[TaskClassification.overdue], isEmpty);
  });

  test('da lo mismo pasar la hora local del teléfono que en UTC', () {
    final hecha = _ar(12, 20, 21, 30);
    final ahora = _ar(12, 22, 10);

    expect(texto(hecha.toLocal(), ahora.toLocal()), texto(hecha, ahora));
  });
}
