// test/presentation/features/sync/queued_reports_test.dart
//
// Los reportes de la cola para las listas (SYNC-32, mobile#73).

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:sync_engine/sync_engine.dart';

SyncJob _job(
  String id,
  JobType type, {
  Map<String, Object?> payload = const {},
  String? group,
  int sequence = 1,
  JobState state = JobState.pending,
}) => SyncJob(
  id: id,
  type: type,
  lane: type.defaultLane,
  ownerId: 'u1',
  sequence: sequence,
  createdAt: DateTime.utc(2026, 12, 20, 17, 35),
  group: group,
  payload: payload,
  state: state,
);

void main() {
  group('reporteFromQueuedJob', () {
    test('arma el reporte desde el comando que viaja', () {
      final reporte = reporteFromQueuedJob(
        _job(
          'r1',
          JobType.report,
          payload: {
            'p_piscina_id': 7,
            'p_estado': 'malo',
            'p_observaciones': 'Agua verde',
            'p_realizado_en': '2026-12-20T17:00:00.000Z',
          },
        ),
      );

      expect(reporte.id, 0);
      expect(reporte.piscinaId, 7);
      expect(reporte.estado, EstadoReporte.malo);
      expect(reporte.observaciones, 'Agua verde');
      expect(reporte.clientLocalId, 'r1');
      expect(reporte.pileteroId, 'u1');
      expect(reporte.realizadoEn.toUtc(), DateTime.utc(2026, 12, 20, 17));
    });

    test('con datos que no se entienden no lanza: usa valores por defecto', () {
      final reporte = reporteFromQueuedJob(
        _job(
          'r2',
          JobType.report,
          payload: {
            'p_piscina_id': 'siete',
            'p_estado': 'raro',
            'p_realizado_en': 'ayer',
            'p_observaciones': 3,
          },
        ),
      );

      expect(reporte.piscinaId, 0);
      expect(reporte.estado, EstadoReporte.regular);
      expect(reporte.observaciones, isNull);
      expect(reporte.realizadoEn.toUtc(), DateTime.utc(2026, 12, 20, 17, 35));
    });
  });

  group('queuedReportGroups', () {
    test('solo los reportes, por su id', () {
      final overview = SyncOverview.build(
        jobs: [
          _job('r1', JobType.report, group: 'r1', sequence: 1),
          _job('r1-f1', JobType.photo, group: 'r1', sequence: 2),
          _job('v1-in', JobType.visitEntry, group: 'v1', sequence: 3),
          _job('p1', JobType.product, sequence: 4),
        ],
        progress: const SyncProgress(),
      );

      final groups = queuedReportGroups(overview);

      expect(groups.keys, ['r1']);
      expect(reportJobOf(groups['r1']!)!.id, 'r1');
    });

    test('sin lectura de la cola no hay reportes', () {
      expect(queuedReportGroups(null), isEmpty);
    });

    test('un grupo sin su reporte (foto suelta) no tiene trabajo de datos', () {
      final overview = SyncOverview.build(
        jobs: [_job('f1', JobType.photo, group: 'r9')],
        progress: const SyncProgress(),
      );

      expect(reportJobOf(overview.groups.single), isNull);
    });
  });

  group('syncGroupTitles', () {
    final titles = syncGroupTitles((id) => id == 7 ? 'Pileta Norte' : null);

    test('el reporte dice de qué pileta es', () {
      final report = _job('r1', JobType.report, payload: {'p_piscina_id': 7});

      expect(
        titles(SyncGroupKind.report, [report]),
        syncReportTitle('Pileta Norte', report.createdAt.toLocal()),
      );
      expect(
        titles(SyncGroupKind.report, [report]),
        startsWith('Reporte de Pileta Norte, '),
      );
    });

    test('una pileta que no se conoce usa el nombre por defecto', () {
      final report = _job('r1', JobType.report, payload: {'p_piscina_id': 99});

      expect(titles(SyncGroupKind.report, [report]), isNull);
    });

    test('lo que no es un reporte usa el nombre por defecto', () {
      expect(titles(SyncGroupKind.visit, [_job('v', JobType.visitEntry)]), isNull);
    });
  });
}
