// Lo que ve el piletero sobre cuándo toca cada tarea (#91, #129, #75).
//
// El vencimiento y el atraso los calcula `TaskSchedule` (`gustagua_core`, con
// sus propios casos de tabla); acá se prueba que la app muestre eso mismo, con
// los casos del servidor (`supabase/tests/9g_tareas_atrasadas_frecuencias.sql`
// de backend-supabase, #82).

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/reports/viewmodels/task_schedule_presenter.dart';
import 'package:gustagua_core/gustagua_core.dart'
    show TareaPiscina, TipoFrecuencia;

// El instante de una hora de Argentina (UTC−3): los días se cuentan en esa zona,
// no en la de la máquina que corre el test (mobile#147).
DateTime _ar(int year, int month, int day, int hora, [int minuto = 0]) =>
    DateTime.utc(year, month, day, hora + 3, minuto);

// «Hoy» de los tests: martes 22/12/2026, a media mañana.
final _now = _ar(2026, 12, 22, 9, 30);

DateTime _hace(int dias, {int hora = 15, int minuto = 0}) =>
    _ar(2026, 12, 22 - dias, hora, minuto);

TareaPiscina _tarea(
  TipoFrecuencia? tipo, {
  int id = 1,
  DateTime? ultima,
  int intervalo = 1,
  List<int>? dias,
  int? diaDelMes,
  int? prioridad,
  bool activo = true,
}) => TareaPiscina(
  tareaId: id,
  piscinaId: 7,
  obligatorio: false,
  tipoFrecuencia: tipo,
  intervalo: intervalo,
  diasSemana: dias,
  diaDelMes: diaDelMes,
  prioridad: prioridad,
  ultimaEjecucion: ultima,
  activo: activo,
);

void main() {
  const presenter = TaskSchedulePresenter();

  String? texto(TareaPiscina t, [DateTime? now]) =>
      presenter.describeDueDate(t, now ?? _now);

  TaskClassification grupo(TareaPiscina t, [DateTime? now]) =>
      presenter.classify(t, now ?? _now);

  group('mismos casos que el servidor', () {
    final casos = <(String, TareaPiscina, String)>[
      (
        'semanal hecha hace 8 días',
        _tarea(TipoFrecuencia.semanal, ultima: _hace(8)),
        'Atrasada 1 día',
      ),
      (
        'semanal hecha hace 7 días vence hoy',
        _tarea(TipoFrecuencia.semanal, ultima: _hace(7)),
        'Hoy',
      ),
      (
        'diaria hecha ayer',
        _tarea(TipoFrecuencia.diaria, ultima: _hace(1)),
        'Hoy',
      ),
      (
        'diaria hecha anteayer',
        _tarea(TipoFrecuencia.diaria, ultima: _hace(2)),
        'Atrasada 1 día',
      ),
      (
        'diaria hecha hace 3 días lleva 2, no 3',
        _tarea(TipoFrecuencia.diaria, ultima: _hace(3)),
        'Atrasada 2 días',
      ),
      (
        'cada 3 días, hecha hace 4',
        _tarea(TipoFrecuencia.cadaXDias, intervalo: 3, ultima: _hace(4)),
        'Atrasada 1 día',
      ),
      (
        'cada 2 semanas, hecha hace 15',
        _tarea(TipoFrecuencia.cadaXSemanas, intervalo: 2, ultima: _hace(15)),
        'Atrasada 1 día',
      ),
      (
        'bisemanal (deprecada), hecha hace 15',
        _tarea(TipoFrecuencia.bisemanal, ultima: _hace(15)),
        'Atrasada 1 día',
      ),
      (
        'mensual hecha el 1/11 vence el 1/12',
        _tarea(TipoFrecuencia.mensual, ultima: _ar(2026, 11, 1, 8)),
        'Atrasada 21 días',
      ),
      (
        'cada 2 meses, hecha hace 2 meses y 3 días',
        _tarea(
          TipoFrecuencia.cadaXMeses,
          intervalo: 2,
          ultima: _ar(2026, 10, 19, 8),
        ),
        'Atrasada 3 días',
      ),
    ];

    for (final (nombre, tarea, esperado) in casos) {
      test('$nombre: $esperado', () {
        expect(texto(tarea), esperado);
        expect(
          grupo(tarea),
          esperado == 'Hoy'
              ? TaskClassification.today
              : TaskClassification.overdue,
        );
      });
    }

    test('mensual hecha el 31 de enero vence el último día de febrero', () {
      final tarea = _tarea(
        TipoFrecuencia.mensual,
        ultima: _ar(2027, 1, 31, 10),
      );
      expect(texto(tarea, _ar(2027, 2, 28, 9)), 'Hoy');
      expect(texto(tarea, _ar(2027, 3, 2, 9)), 'Atrasada 2 días');
    });
  });

  group('lo que no cambia el vencimiento', () {
    test('la hora de la última ejecución no cuenta', () {
      for (final hora in [0, 12, 23]) {
        final tarea = _tarea(
          TipoFrecuencia.semanal,
          ultima: _hace(8, hora: hora, minuto: 59),
        );
        expect(texto(tarea), 'Atrasada 1 día', reason: 'hora $hora');
      }
    });

    test('la hora actual no cuenta', () {
      final tarea = _tarea(TipoFrecuencia.semanal, ultima: _hace(8));
      expect(texto(tarea, _ar(2026, 12, 22, 0, 1)), 'Atrasada 1 día');
      expect(texto(tarea, _ar(2026, 12, 22, 23, 59)), 'Atrasada 1 día');
    });

    test('los días de la semana de la tarea no mueven el vencimiento', () {
      // Vence ayer (lunes) y la tarea solo lista viernes: ya está atrasada.
      final atrasada = _tarea(
        TipoFrecuencia.semanal,
        ultima: _hace(8),
        dias: const [5], // solo viernes
      );
      expect(grupo(atrasada), TaskClassification.overdue);
      expect(texto(atrasada), 'Atrasada 1 día');
    });

    test('lo que vence hoy dice «Hoy» aunque hoy no sea un día elegido '
        '(#75)', () {
      // Hoy es martes (2) y la tarea solo lista viernes (5).
      final tarea = _tarea(
        TipoFrecuencia.semanal,
        ultima: _hace(7),
        dias: const [5],
      );
      expect(grupo(tarea), TaskClassification.today);
      expect(texto(tarea), 'Hoy');
    });

    test('lo que falta se cuenta hasta el vencimiento, no hasta el próximo día '
        'elegido (#75)', () {
      // Vence el jueves 24/12; la tarea solo lista lunes (1).
      final tarea = _tarea(
        TipoFrecuencia.semanal,
        ultima: _hace(5),
        dias: const [1],
      );
      expect(grupo(tarea), TaskClassification.upcoming);
      expect(texto(tarea), 'En 2 días');
    });

    test('el día del mes de la tarea no mueve el vencimiento', () {
      final tarea = _tarea(
        TipoFrecuencia.mensual,
        ultima: _ar(2026, 11, 1, 8),
        diaDelMes: 28,
      );
      expect(texto(tarea), 'Atrasada 21 días');
    });
  });

  group('próximos días', () {
    test('mañana, en N días y, pasados 7, sin texto', () {
      final manana = _tarea(TipoFrecuencia.semanal, ultima: _hace(6));
      expect(grupo(manana), TaskClassification.upcoming);
      expect(texto(manana), 'Mañana');

      final en7 = _tarea(
        TipoFrecuencia.cadaXDias,
        intervalo: 8,
        ultima: _hace(1),
      );
      expect(grupo(en7), TaskClassification.upcoming);
      expect(texto(en7), 'En 7 días');

      final lejos = _tarea(
        TipoFrecuencia.cadaXDias,
        intervalo: 9,
        ultima: _hace(1),
      );
      expect(grupo(lejos), TaskClassification.optional);
      expect(texto(lejos), isNull);
    });

    test('hecha hoy figura como realizada', () {
      final tarea = _tarea(TipoFrecuencia.diaria, ultima: _hace(0, hora: 7));
      expect(grupo(tarea), TaskClassification.completedToday);
      expect(texto(tarea), '✓ Realizada hoy');
    });
  });

  group('nunca hecha, inactiva y sin frecuencia', () {
    test('nunca hecha figura como atrasada, sin número de días (#129)', () {
      for (final tipo in TipoFrecuencia.values) {
        final tarea = _tarea(tipo);
        expect(grupo(tarea), TaskClassification.overdue);
        expect(texto(tarea), 'Nunca realizada');
      }
    });

    test('inactiva o sin frecuencia: opcional y sin texto', () {
      for (final tarea in [
        _tarea(TipoFrecuencia.semanal, activo: false),
        _tarea(TipoFrecuencia.semanal, ultima: _hace(30), activo: false),
        _tarea(TipoFrecuencia.semanal, ultima: _hace(0), activo: false),
        _tarea(null),
        _tarea(null, ultima: _hace(30)),
      ]) {
        expect(grupo(tarea), TaskClassification.optional);
        expect(texto(tarea), isNull);
      }
    });
  });

  group('orden al agrupar', () {
    test('entre las atrasadas, primero las nunca realizadas y después las de '
        'más días', () {
      // La diaria hecha hace 6 días lleva 5; la semanal hecha hace 9, 2.
      final grupos = presenter.groupByClassification([
        _tarea(TipoFrecuencia.semanal, id: 1, ultima: _hace(9)),
        _tarea(TipoFrecuencia.diaria, id: 2, ultima: _hace(6)),
        _tarea(TipoFrecuencia.diaria, id: 3),
      ], _now);
      expect(grupos[TaskClassification.overdue]!.map((e) => e.tareaId), [
        3,
        2,
        1,
      ]);
      expect(grupos[TaskClassification.today], isEmpty);
    });

    test('la prioridad manda sobre los días de atraso', () {
      final grupos = presenter.groupByClassification([
        _tarea(TipoFrecuencia.diaria, id: 1),
        _tarea(TipoFrecuencia.diaria, id: 2, ultima: _hace(3), prioridad: 1),
      ], _now);
      expect(grupos[TaskClassification.overdue]!.map((e) => e.tareaId), [2, 1]);
    });

    test('sin tareas, todos los grupos quedan vacíos', () {
      final grupos = presenter.groupByClassification(const [], _now);
      expect(grupos.keys, TaskClassification.values);
      expect(grupos.values.every((g) => g.isEmpty), isTrue);
    });
  });
}
