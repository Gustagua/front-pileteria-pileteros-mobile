// test/data/services/sync_job_exporter_test.dart
//
// «Exportar» de la pantalla «Sincronización» (SYNC-32, mobile#73).

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/services/failed_report_exporter.dart';
import 'package:gpg/data/services/sync_job_exporter.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

final _at = DateTime.utc(2026, 12, 21, 15);

void main() {
  late InMemoryJobStore store;
  late Directory dir;
  late List<String> exportedReports;
  late List<(String, String)> shared;
  ExportResult Function(String id) reportResult = (id) => ExportResult(
    zipPath: '/tmp/$id.zip',
    exportedCount: 1,
    failedCount: 0,
    results: const [],
  );

  SyncJobExporter build({JobStore? Function()? storeOverride}) =>
      SyncJobExporter(
        store: storeOverride ?? () => store,
        exportReport: (id) async {
          exportedReports.add(id);
          return reportResult(id);
        },
        exportDirectory: () async => dir.path,
        share: (path, subject) async => shared.add((path, subject)),
        now: () => DateTime(2026, 12, 21, 15, 30, 45),
      );

  setUp(() {
    store = InMemoryJobStore();
    dir = Directory.systemTemp.createTempSync('sync_job_exporter_');
    exportedReports = [];
    shared = [];
    reportResult = (id) => ExportResult(
      zipPath: '/tmp/$id.zip',
      exportedCount: 1,
      failedCount: 0,
      results: const [],
    );
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> enqueueReportWithProduct() => store.enqueueAll([
    NewJob(
      id: 'r1',
      type: JobType.report,
      ownerId: 'u1',
      createdAt: _at,
      group: 'r1',
    ),
    NewJob(
      id: 'r1-p',
      type: JobType.product,
      ownerId: 'u1',
      createdAt: _at,
      group: 'r1',
      dependsOn: const ['r1'],
    ),
  ]);

  test('lo de un reporte sale por el exportador de reportes', () async {
    await enqueueReportWithProduct();

    await build().export('r1-p');

    expect(exportedReports, ['r1']);
    expect(shared.single.$1, '/tmp/r1.zip');
    expect(shared.single.$2, 'Reporte con problemas GPG');
  });

  test('si no se pudo exportar el reporte, se avisa y no se comparte', () async {
    await enqueueReportWithProduct();
    reportResult = (id) => ExportResult(
      zipPath: '/tmp/$id.zip',
      exportedCount: 0,
      failedCount: 1,
      results: const [],
    );

    await expectLater(build().export('r1'), throwsStateError);
    expect(shared, isEmpty);
  });

  test('una visita sale en un ZIP con sus dos trabajos', () async {
    await store.enqueueAll([
      NewJob(
        id: 'v1-in',
        type: JobType.visitEntry,
        ownerId: 'u1',
        createdAt: _at,
        group: 'v1',
        payload: const {'p_visita_id': 'v1', 'p_cuenta_id': 'c1'},
      ),
      NewJob(
        id: 'v1-out',
        type: JobType.visitExit,
        ownerId: 'u1',
        createdAt: _at,
        group: 'v1',
        dependsOn: const ['v1-in'],
      ),
    ]);
    final claimed = await store.claimReady(ownerId: 'u1', now: _at);
    await store.markInvalid(
      claimed.single.id,
      error: const JobError(code: 'pileta_no_asignada', message: 'x'),
    );

    await build().export('v1-in');

    expect(exportedReports, isEmpty);
    final (path, subject) = shared.single;
    expect(subject, 'Envío con problemas GPG');
    expect(path, startsWith(dir.path));
    expect(path, endsWith('envio_pendiente_20261221153045.zip'));
    final archive = ZipDecoder().decodeBytes(File(path).readAsBytesSync());
    final json =
        jsonDecode(utf8.decode(archive.single.content as List<int>))
            as Map<String, Object?>;
    expect(json['grupo'], 'v1');
    final jobs = (json['trabajos']! as List).cast<Map<String, Object?>>();
    expect(jobs.map((j) => j['id']), ['v1-in', 'v1-out']);
    expect(jobs.first['estado'], 'invalid');
    expect((jobs.first['error']! as Map)['codigo'], 'pileta_no_asignada');
    expect((jobs.first['datos']! as Map)['p_cuenta_id'], 'c1');
  });

  test('un producto suelto (sin grupo) sale solo, sin tocar el exportador', () async {
    await store.enqueue(
      NewJob(id: 'p1', type: JobType.product, ownerId: 'u1', createdAt: _at),
    );

    await build().export('p1');

    expect(exportedReports, isEmpty);
    expect(shared, hasLength(1));
  });

  test('un trabajo que ya no está en la cola avisa', () async {
    await expectLater(build().export('nada'), throwsStateError);
    expect(shared, isEmpty);
  });

  test('sin el almacén del motor avisa', () async {
    await expectLater(
      build(storeOverride: () => null).export('x'),
      throwsStateError,
    );
  });

  test('si la hoja de compartir falla, el error llega a la pantalla', () async {
    await store.enqueue(
      NewJob(id: 'p1', type: JobType.product, ownerId: 'u1', createdAt: _at),
    );
    final exporter = SyncJobExporter(
      store: () => store,
      exportReport: (_) async => throw StateError('no'),
      exportDirectory: () async => dir.path,
      share: (_, _) async => throw StateError('sin hoja'),
    );

    await expectLater(exporter.export('p1'), throwsStateError);
  });
}
