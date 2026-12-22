// Días de atraso de una tarea = días pasados desde que venció (#91).
//
// Mismos casos que el servidor (`supabase/tests/9g_tareas_atrasadas_frecuencias.sql`
// y `docs/edge-functions.md` de backend-supabase, #82): la app tiene que
// mostrar el mismo número que usa el servidor para avisar.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/services/task_scheduling_service.dart';
import 'package:gustagua_core/gustagua_core.dart';

// «Hoy» de los tests: martes 22/12/2026, a media mañana.
final _now = DateTime(2026, 12, 22, 9, 30);

DateTime _hace(int dias, {int hora = 15, int minuto = 0}) =>
    DateTime(2026, 12, 22 - dias, hora, minuto);

TareaPiscina _tarea(
  TipoFrecuencia? tipo, {
  DateTime? ultima,
  int intervalo = 1,
  List<int>? dias,
  int? diaDelMes,
  bool activo = true,
}) => TareaPiscina(
  tareaId: 1,
  piscinaId: 7,
  obligatorio: false,
  tipoFrecuencia: tipo,
  intervalo: intervalo,
  diasSemana: dias,
  diaDelMes: diaDelMes,
  ultimaEjecucion: ultima,
  activo: activo,
);

void main() {
  final service = TaskSchedulingService();

  int atraso(TareaPiscina t, [DateTime? now]) =>
      service.getDaysOverdue(t, now ?? _now);

  group('mismos casos que el servidor', () {
    test('semanal hecha hace 8 días: 1 día de atraso', () {
      expect(atraso(_tarea(TipoFrecuencia.semanal, ultima: _hace(8))), 1);
    });

    test('semanal hecha hace 7 días: vence hoy, 0 días', () {
      expect(atraso(_tarea(TipoFrecuencia.semanal, ultima: _hace(7))), 0);
    });

    test('diaria hecha ayer: 0; anteayer: 1', () {
      expect(atraso(_tarea(TipoFrecuencia.diaria, ultima: _hace(1))), 0);
      expect(atraso(_tarea(TipoFrecuencia.diaria, ultima: _hace(2))), 1);
    });

    test('diaria hecha hoy: 0', () {
      expect(atraso(_tarea(TipoFrecuencia.diaria, ultima: _hace(0))), 0);
    });

    test('cada 3 días, hecha hace 4: 1', () {
      expect(
        atraso(
          _tarea(TipoFrecuencia.cadaXDias, intervalo: 3, ultima: _hace(4)),
        ),
        1,
      );
    });

    test('cada 2 semanas, hecha hace 15: 1', () {
      expect(
        atraso(
          _tarea(TipoFrecuencia.cadaXSemanas, intervalo: 2, ultima: _hace(15)),
        ),
        1,
      );
    });

    test('bisemanal (deprecada), hecha hace 15: 1', () {
      expect(
        atraso(
          _tarea(TipoFrecuencia.bisemanal, intervalo: 1, ultima: _hace(15)),
        ),
        1,
      );
    });

    test('mensual hecha el 1° del mes pasado: días del mes en curso - 1', () {
      // Hecha el 1/11 vence el 1/12; hoy es 22/12: 21 días.
      expect(
        atraso(
          _tarea(TipoFrecuencia.mensual, ultima: DateTime(2026, 11, 1, 8)),
        ),
        21,
      );
    });

    test('cada 2 meses, hecha hace 2 meses y 3 días: 3', () {
      expect(
        atraso(
          _tarea(
            TipoFrecuencia.cadaXMeses,
            intervalo: 2,
            ultima: DateTime(2026, 10, 19, 8),
          ),
        ),
        3,
      );
    });

    test('mensual hecha el 31 de enero vence el último día de febrero', () {
      final tarea = _tarea(
        TipoFrecuencia.mensual,
        ultima: DateTime(2027, 1, 31, 10),
      );
      expect(service.getDueDate(tarea), DateTime(2027, 2, 28));
      expect(atraso(tarea, DateTime(2027, 3, 2, 9)), 2);
      // Año bisiesto: vence el 29.
      expect(
        service.getDueDate(
          _tarea(TipoFrecuencia.mensual, ultima: DateTime(2028, 1, 31)),
        ),
        DateTime(2028, 2, 29),
      );
    });

    test('mensual a fin de año pasa de diciembre a enero', () {
      expect(
        service.getDueDate(
          _tarea(TipoFrecuencia.mensual, ultima: DateTime(2026, 12, 15)),
        ),
        DateTime(2027, 1, 15),
      );
    });
  });

  group('reglas de escalamiento (1-2, 3-6, 7+)', () {
    test(
      'los días de retraso son reales: la semanal escala 7 días después',
      () {
        // Hecha hace 8 días: 1 (primera regla). Hace 10: 3. Hace 14: 7.
        expect(atraso(_tarea(TipoFrecuencia.semanal, ultima: _hace(8))), 1);
        expect(atraso(_tarea(TipoFrecuencia.semanal, ultima: _hace(10))), 3);
        expect(atraso(_tarea(TipoFrecuencia.semanal, ultima: _hace(14))), 7);
      },
    );

    test('la diaria hecha hace 3 días lleva 2 de atraso, no 3', () {
      expect(atraso(_tarea(TipoFrecuencia.diaria, ultima: _hace(3))), 2);
    });
  });

  group('lo que no cambia el vencimiento', () {
    test('la hora de la última ejecución no cuenta', () {
      for (final hora in [0, 12, 23]) {
        expect(
          atraso(
            _tarea(
              TipoFrecuencia.semanal,
              ultima: _hace(8, hora: hora, minuto: 59),
            ),
          ),
          1,
          reason: 'hora $hora',
        );
      }
    });

    test('la hora actual no cuenta', () {
      final tarea = _tarea(TipoFrecuencia.semanal, ultima: _hace(8));
      expect(atraso(tarea, DateTime(2026, 12, 22, 0, 1)), 1);
      expect(atraso(tarea, DateTime(2026, 12, 22, 23, 59)), 1);
    });

    test('los días de la semana de la tarea no mueven el vencimiento', () {
      // Vence ayer (lunes) y la tarea solo lista viernes: el servidor no los
      // mira, así que ya lleva 1 día de atraso.
      final tarea = _tarea(
        TipoFrecuencia.semanal,
        ultima: _hace(8),
        dias: const [5], // solo viernes
      );
      expect(atraso(tarea), 1);
      expect(service.classify(tarea, _now), TaskClassification.overdue);
    });

    test('el día del mes de la tarea no mueve el vencimiento', () {
      final tarea = _tarea(
        TipoFrecuencia.mensual,
        ultima: DateTime(2026, 11, 1, 8),
        diaDelMes: 28,
      );
      expect(atraso(tarea), 21);
    });

    test('un cambio de hora no acorta ni alarga el atraso', () {
      // Cruza el último domingo de octubre (cambio de hora en el hemisferio
      // norte): el cálculo es por día de calendario.
      final tarea = _tarea(
        TipoFrecuencia.cadaXDias,
        intervalo: 3,
        ultima: DateTime(2026, 10, 20, 23, 30),
      );
      expect(atraso(tarea, DateTime(2026, 10, 25, 0, 10)), 2);
      expect(atraso(tarea, DateTime(2026, 10, 24, 23, 50)), 1);
    });
  });

  group('0 cuando no hay atraso que contar', () {
    test('sin frecuencia', () {
      expect(atraso(_tarea(null, ultima: _hace(30))), 0);
    });

    test('nunca hecha', () {
      final tarea = _tarea(TipoFrecuencia.semanal);
      expect(atraso(tarea), 0);
      expect(service.getDueDate(tarea), isNull);
    });

    test('tarea inactiva', () {
      expect(
        atraso(
          _tarea(TipoFrecuencia.semanal, ultima: _hace(30), activo: false),
        ),
        0,
      );
    });

    test('última ejecución en el futuro (reloj corrido)', () {
      expect(
        atraso(_tarea(TipoFrecuencia.diaria, ultima: DateTime(2026, 12, 25))),
        0,
      );
    });
  });

  group('clasificación y texto', () {
    test('atrasada si y solo si lleva 1 día o más', () {
      final venceHoy = _tarea(TipoFrecuencia.semanal, ultima: _hace(7));
      final ayer = _tarea(TipoFrecuencia.semanal, ultima: _hace(8));
      expect(service.classify(venceHoy, _now), TaskClassification.today);
      expect(service.isOverdue(venceHoy, _now), isFalse);
      expect(service.classify(ayer, _now), TaskClassification.overdue);
      expect(service.isOverdue(ayer, _now), isTrue);
    });

    test('diaria hecha ayer toca hoy; hecha hoy figura como realizada', () {
      expect(
        service.classify(_tarea(TipoFrecuencia.diaria, ultima: _hace(1)), _now),
        TaskClassification.today,
      );
      expect(
        service.classify(
          _tarea(TipoFrecuencia.diaria, ultima: _hace(0, hora: 7)),
          _now,
        ),
        TaskClassification.completedToday,
      );
    });

    test('nunca hecha figura como atrasada, sin número de días (#129)', () {
      for (final tipo in TipoFrecuencia.values) {
        final tarea = _tarea(tipo);
        expect(service.classify(tarea, _now), TaskClassification.overdue);
        expect(service.isOverdue(tarea, _now), isTrue);
        expect(service.isDueToday(tarea, _now), isFalse);
        expect(service.isNeverDone(tarea), isTrue);
        expect(atraso(tarea), 0);
        final texto = service.getProximaFechaDisplay(tarea, _now);
        expect(texto, 'Nunca realizada');
        expect(texto, isNot(contains('0')));
        expect(texto, isNot(contains('999')));
        expect(texto, isNot(contains('día')));
      }
    });

    test('nunca hecha pero inactiva o sin frecuencia no es atrasada (#129)', () {
      final inactiva = _tarea(TipoFrecuencia.semanal, activo: false);
      final sinFrecuencia = _tarea(null);
      for (final tarea in [inactiva, sinFrecuencia]) {
        expect(service.isNeverDone(tarea), isFalse);
        expect(service.classify(tarea, _now), TaskClassification.optional);
        expect(service.getProximaFechaDisplay(tarea, _now), isNull);
      }
    });

    test('una tarea hecha alguna vez nunca dice «Nunca realizada» (#129)', () {
      final tarea = _tarea(TipoFrecuencia.semanal, ultima: _hace(30));
      expect(service.isNeverDone(tarea), isFalse);
      expect(
        service.getProximaFechaDisplay(tarea, _now),
        'Atrasada 23 días',
      );
    });

    test('al agrupar, las nunca realizadas van primero entre las atrasadas', () {
      final vieja = _tarea(TipoFrecuencia.semanal, ultima: _hace(60));
      final nunca = TareaPiscina(
        tareaId: 2,
        piscinaId: 7,
        obligatorio: false,
        tipoFrecuencia: TipoFrecuencia.diaria,
      );
      final grupos = service.groupByClassification([vieja, nunca], _now);
      expect(grupos[TaskClassification.overdue], [nunca, vieja]);
      expect(grupos[TaskClassification.today], isEmpty);
    });

    test('próxima ejecución sigue viéndose en los próximos días', () {
      final tarea = _tarea(TipoFrecuencia.semanal, ultima: _hace(5));
      expect(service.classify(tarea, _now), TaskClassification.upcoming);
      expect(service.getProximaFechaDisplay(tarea, _now), 'En 2 días');
    });

    test('el texto dice los días de atraso reales, en singular y plural', () {
      expect(
        service.getProximaFechaDisplay(
          _tarea(TipoFrecuencia.semanal, ultima: _hace(8)),
          _now,
        ),
        'Atrasada 1 día',
      );
      expect(
        service.getProximaFechaDisplay(
          _tarea(TipoFrecuencia.semanal, ultima: _hace(10)),
          _now,
        ),
        'Atrasada 3 días',
      );
    });

    test('las atrasadas se ordenan por días de atraso reales', () {
      TareaPiscina t(int id, TipoFrecuencia tipo, int hace) => TareaPiscina(
        tareaId: id,
        piscinaId: 7,
        obligatorio: false,
        tipoFrecuencia: tipo,
        ultimaEjecucion: _hace(hace),
      );
      // La diaria hecha hace 6 días lleva 5; la semanal hecha hace 9, 2.
      final grupos = service.groupByClassification([
        t(1, TipoFrecuencia.semanal, 9),
        t(2, TipoFrecuencia.diaria, 6),
      ], _now);
      expect(grupos[TaskClassification.overdue]!.map((e) => e.tareaId), [2, 1]);
    });
  });
}
