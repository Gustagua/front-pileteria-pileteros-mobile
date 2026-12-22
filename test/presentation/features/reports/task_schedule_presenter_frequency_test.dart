// Texto de la frecuencia programada de una tarea (`describeFrequency`).

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/reports/viewmodels/task_schedule_presenter.dart';
import 'package:gustagua_core/gustagua_core.dart';

TareaPiscina _tarea({
  TipoFrecuencia? tipo,
  List<int>? dias,
  int intervalo = 1,
  int? diaDelMes,
}) => TareaPiscina(
  tareaId: 1,
  piscinaId: 7,
  obligatorio: false,
  tipoFrecuencia: tipo,
  diasSemana: dias,
  intervalo: intervalo,
  diaDelMes: diaDelMes,
);

void main() {
  const presenter = TaskSchedulePresenter();

  test('sin frecuencia programada no hay texto', () {
    expect(presenter.describeFrequency(_tarea()), isNull);
  });

  test('diaria, semanal y mensual', () {
    expect(
      presenter.describeFrequency(_tarea(tipo: TipoFrecuencia.diaria)),
      'Diaria',
    );
    expect(
      presenter.describeFrequency(
        _tarea(tipo: TipoFrecuencia.semanal, dias: [5, 1, 3]),
      ),
      'Semanal (Lun-Mié-Vie)',
    );
    expect(
      presenter.describeFrequency(_tarea(tipo: TipoFrecuencia.semanal)),
      'Semanal',
    );
    expect(
      presenter.describeFrequency(
        _tarea(tipo: TipoFrecuencia.mensual, diaDelMes: 15),
      ),
      'Mensual (día 15)',
    );
    expect(
      presenter.describeFrequency(_tarea(tipo: TipoFrecuencia.mensual)),
      'Mensual',
    );
  });

  test('los días van de lunes a domingo, con el domingo (0) al final', () {
    expect(
      presenter.describeFrequency(
        _tarea(tipo: TipoFrecuencia.semanal, dias: [6, 0]),
      ),
      'Semanal (Sáb-Dom)',
    );
  });

  test(
    'la semana completa se lee de lunes a domingo sin importar el orden',
    () {
      expect(
        presenter.describeFrequency(
          _tarea(tipo: TipoFrecuencia.semanal, dias: [0, 6, 3, 1, 5, 2, 4]),
        ),
        'Semanal (Lun-Mar-Mié-Jue-Vie-Sáb-Dom)',
      );
    },
  );

  test('cada N días, semanas y meses, en plural', () {
    expect(
      presenter.describeFrequency(
        _tarea(tipo: TipoFrecuencia.cadaXDias, intervalo: 3),
      ),
      'Cada 3 días',
    );
    expect(
      presenter.describeFrequency(
        _tarea(tipo: TipoFrecuencia.cadaXSemanas, intervalo: 2, dias: [1, 4]),
      ),
      'Cada 2 semanas (Lun-Jue)',
    );
    expect(
      presenter.describeFrequency(
        _tarea(tipo: TipoFrecuencia.cadaXMeses, intervalo: 6, diaDelMes: 31),
      ),
      'Cada 6 meses (día 31)',
    );
  });

  test('intervalo 1 (o inválido) va en singular, nunca «Cada 1 días»', () {
    expect(
      presenter.describeFrequency(_tarea(tipo: TipoFrecuencia.cadaXDias)),
      'Cada día',
    );
    expect(
      presenter.describeFrequency(
        _tarea(tipo: TipoFrecuencia.cadaXSemanas, dias: [2]),
      ),
      'Cada semana (Mar)',
    );
    expect(
      presenter.describeFrequency(
        _tarea(tipo: TipoFrecuencia.cadaXMeses, intervalo: 0),
      ),
      'Cada mes',
    );
  });

  test(
    'bisemanal (deprecada, puede quedar en el teléfono) se sigue mostrando',
    () {
      expect(
        presenter.describeFrequency(
          _tarea(tipo: TipoFrecuencia.bisemanal, dias: [1]),
        ),
        'Bisemanal (Lun)',
      );
    },
  );

  test('cada tipo de frecuencia del enum tiene texto', () {
    for (final tipo in TipoFrecuencia.values) {
      expect(
        presenter.describeFrequency(_tarea(tipo: tipo)),
        isNotNull,
        reason: tipo.name,
      );
    }
  });
}
