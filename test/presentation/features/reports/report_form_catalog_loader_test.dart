// Carga de catálogos del formulario de reporte (extraída de ReportFormViewModel).

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/catalog_repository.dart';
import 'package:gpg/presentation/features/reports/viewmodels/task_schedule_presenter.dart';
import 'package:gpg/presentation/features/reports/viewmodels/report_form_catalog_loader.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:mocktail/mocktail.dart';

class _MockCatalogRepository extends Mock implements CatalogRepository {}

final _ts = DateTime(2026, 12, 21);

Piscina _piscina() => Piscina(
  id: 7,
  cuentaId: 'c1',
  nombre: 'Piscina principal',
  activo: true,
  createdAt: _ts,
  updatedAt: _ts,
);

Cuenta _cuenta({required bool activo}) => Cuenta(
  id: 'c1',
  tipo: TipoCuenta.empresa,
  nombre: 'Hotel Sol',
  activo: activo,
  createdAt: _ts,
  updatedAt: _ts,
);

MedicionTipo _medicion(int id) => MedicionTipo(
  id: id,
  codigo: 'm$id',
  nombre: 'Medición $id',
  tipoValor: 'numerico',
  activo: true,
  createdAt: _ts,
  updatedAt: _ts,
);

Tarea _tarea(int id) => Tarea(
  id: id,
  nombre: 'Tarea $id',
  orden: 0,
  requiereFoto: false,
  activo: true,
  createdAt: _ts,
  updatedAt: _ts,
);

const _fallo = Result<Never, Failure>.failure(
  UnexpectedFailure(message: 'sin datos'),
);

void main() {
  late _MockCatalogRepository repo;
  late ReportFormCatalogLoader loader;

  /// Todo disponible: dos mediciones habilitadas, una obligatoria.
  void stubTodoOk() {
    when(
      () => repo.getPiscinaById('7'),
    ).thenAnswer((_) async => Result.success(_piscina()));
    when(
      () => repo.getCuentaById('c1'),
    ).thenAnswer((_) async => Result.success(_cuenta(activo: true)));
    when(
      () => repo.getMedicionesByPiscina('7'),
    ).thenAnswer((_) async => Result.success([_medicion(1), _medicion(2)]));
    when(() => repo.getPropiedadesByPiscina('7')).thenAnswer(
      (_) async =>
          Result.success([PropiedadPiscina(propiedadId: 10, piscinaId: 7)]),
    );
    when(() => repo.getPropiedadMediciones()).thenAnswer(
      (_) async => Result.success([
        PropiedadMedicion(
          propiedadId: 10,
          medicionTipoId: 1,
          obligatoria: true,
        ),
        // Obligatoria pero no habilitada para la piscina: no cuenta.
        PropiedadMedicion(
          propiedadId: 10,
          medicionTipoId: 99,
          obligatoria: true,
        ),
        // De una propiedad que la piscina no tiene: no cuenta.
        PropiedadMedicion(
          propiedadId: 11,
          medicionTipoId: 2,
          obligatoria: true,
        ),
      ]),
    );
    when(
      () => repo.getTareasByPiscina('7'),
    ).thenAnswer((_) async => const Result.success(<TareaPiscina>[]));
    when(
      () => repo.getTareas(),
    ).thenAnswer((_) async => Result.success([_tarea(3)]));
    when(
      () => repo.getItems(),
    ).thenAnswer((_) async => const Result.success(<Item>[]));
    when(
      () => repo.getMarcas(),
    ).thenAnswer((_) async => const Result.success(<Marca>[]));
    when(
      () => repo.getUnidades(),
    ).thenAnswer((_) async => const Result.success(<UnidadMedida>[]));
  }

  setUp(() {
    repo = _MockCatalogRepository();
    loader = ReportFormCatalogLoader(
      catalogRepository: repo,
      schedulePresenter: const TaskSchedulePresenter(),
    );
  });

  test('carga los catálogos y avisa cada fase en orden', () async {
    stubTodoOk();
    final fases = <String>[];

    final c = await loader.load(
      piscinaId: '7',
      cuentaId: 'c1',
      onPhase: fases.add,
    );

    expect(c.piscina.id, 7);
    expect(c.medicionTipos.map((m) => m.id), [1, 2]);
    expect(c.medicionesObligatorias, {1});
    expect(c.tareasLookup.keys, [3]);
    expect(fases, [
      'Cargando datos de piscina...',
      'Cargando tareas...',
      'Cargando productos...',
    ]);
  });

  test('sin piscina: el formulario no abre', () async {
    when(() => repo.getPiscinaById('7')).thenAnswer((_) async => _fallo);

    expect(
      () => loader.load(piscinaId: '7', cuentaId: 'c1'),
      throwsA(
        isA<ReportFormLoadException>().having(
          (e) => e.message,
          'message',
          'Error cargando piscina',
        ),
      ),
    );
  });

  test('si no se puede validar el hotel, el formulario no abre', () async {
    stubTodoOk();
    when(() => repo.getCuentaById('c1')).thenAnswer((_) async => _fallo);

    expect(
      () => loader.load(piscinaId: '7', cuentaId: 'c1'),
      throwsA(
        isA<ReportFormLoadException>().having(
          (e) => e.message,
          'message',
          'No se pudo validar el estado del hotel',
        ),
      ),
    );
  });

  test('hotel inactivo: no se pueden crear reportes', () async {
    stubTodoOk();
    when(
      () => repo.getCuentaById('c1'),
    ).thenAnswer((_) async => Result.success(_cuenta(activo: false)));

    expect(
      () => loader.load(piscinaId: '7', cuentaId: 'c1'),
      throwsA(
        isA<ReportFormLoadException>().having(
          (e) => e.message,
          'message',
          contains('inactivo'),
        ),
      ),
    );
  });

  test(
    'un catálogo opcional que falla no impide abrir el formulario',
    () async {
      stubTodoOk();
      when(
        () => repo.getMedicionesByPiscina('7'),
      ).thenAnswer((_) async => _fallo);
      when(() => repo.getTareasByPiscina('7')).thenAnswer((_) async => _fallo);
      when(() => repo.getItems()).thenAnswer((_) async => _fallo);
      when(() => repo.getUnidades()).thenAnswer((_) async => _fallo);

      final c = await loader.load(piscinaId: '7', cuentaId: 'c1');

      expect(c.medicionTipos, isEmpty);
      // Sin mediciones habilitadas no hay obligatorias que exigir.
      expect(c.medicionesObligatorias, isEmpty);
      expect(c.tareas, isEmpty);
      expect(c.tareasAgrupadas, isEmpty);
      expect(c.productos, isEmpty);
      expect(c.unidadesLookup, isEmpty);
    },
  );

  test('si no se leen las obligatorias, no se exige ninguna', () async {
    stubTodoOk();
    when(() => repo.getPropiedadMediciones()).thenAnswer((_) async => _fallo);

    final c = await loader.load(piscinaId: '7', cuentaId: 'c1');

    expect(c.medicionesObligatorias, isEmpty);
  });
}
