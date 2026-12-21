// test/infra/sync/pending_uploads/storage_pending_uploads_reader_test.dart
//
// SYNC-27: cuenta los reportes y fotos sin enviar de las dos colas.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/services/pending_uploads.dart';
import 'package:gpg/infra/sync/pending_uploads/storage_pending_uploads_reader.dart';
import 'package:gpg/infra/sync/queue/models/report_queue_item.dart';
import 'package:gpg/infra/sync/queue/queue_status.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

const _a = 'usuario-a';
const _b = 'usuario-b';

ReportQueueItem _report({
  QueueStatus status = QueueStatus.pending,
  List<String> images = const [],
  List<String> uploaded = const [],
  List<String> missing = const [],
}) => ReportQueueItem(
  clientLocalId: 'q-${images.length}-${status.name}',
  reporteLocalId: 'r',
  piscinaId: 'p',
  cuentaId: 'c',
  fechaVisita: DateTime(2026, 12, 20),
  payload: '{}',
  imagePaths: images,
  imageUrls: uploaded,
  missingPhotoPaths: missing,
  status: status,
);

void main() {
  final createdAt = DateTime.utc(2026, 12, 20);
  late InMemoryJobStore store;

  setUp(() => store = InMemoryJobStore());

  StoragePendingUploadsReader reader({
    Iterable<ReportQueueItem> legacy = const [],
    JobStore? Function()? jobStore,
    String? user = _a,
    Future<Iterable<ReportQueueItem>> Function()? legacyLoader,
  }) {
    return StoragePendingUploadsReader(
      legacyReports: legacyLoader ?? () async => legacy,
      jobStore: jobStore ?? () => store,
      currentUserId: () => user,
    );
  }

  Future<void> enqueue(
    String id,
    JobType type, {
    String owner = _a,
    List<String> dependsOn = const [],
    String? group,
  }) async {
    await store.enqueue(
      NewJob(
        id: id,
        type: type,
        ownerId: owner,
        createdAt: createdAt,
        dependsOn: dependsOn,
        group: group,
      ),
    );
  }

  group('cola vieja de reportes', () {
    test('sin nada: vacío', () async {
      expect(await reader().read(), const PendingUploads());
      expect((await reader().read()).isEmpty, isTrue);
    });

    test('cuenta reportes pendientes, reintentando y en proceso', () async {
      final r = reader(
        legacy: [
          _report(),
          _report(status: QueueStatus.retrying),
          _report(status: QueueStatus.processing),
        ],
      );

      final pending = await r.read();

      expect(pending.reports, 3);
      expect(pending.photos, 0);
      expect(pending.needAttention, 0);
    });

    test('un reporte ya enviado no cuenta', () async {
      final r = reader(legacy: [_report(status: QueueStatus.completed)]);

      expect((await r.read()).isEmpty, isTrue);
    });

    test('un reporte fallido cuenta y pide atención', () async {
      final r = reader(legacy: [_report(status: QueueStatus.failed)]);

      final pending = await r.read();

      expect(pending.reports, 1);
      expect(pending.needAttention, 1);
    });

    test('las fotos son las que faltan subir: sin las ya subidas ni las '
        'que no tienen archivo', () async {
      final r = reader(
        legacy: [
          _report(
            images: ['a.jpg', 'b.jpg', 'c.jpg', 'd.jpg'],
            uploaded: ['https://x/a'],
            missing: ['d.jpg'],
          ),
        ],
      );

      expect((await r.read()).photos, 2);
    });

    test('nunca cuenta fotos negativas', () async {
      final r = reader(
        legacy: [
          _report(images: ['a.jpg'], uploaded: ['u1', 'u2']),
        ],
      );

      expect((await r.read()).photos, 0);
    });

    test('si la cola no se puede leer, lanza (no la toma por vacía)', () {
      final r = reader(legacyLoader: () async => throw StateError('cerrada'));

      expect(r.read(), throwsStateError);
    });
  });

  group('motor nuevo', () {
    test('cuenta los reportes y fotos pendientes del usuario actual',
        () async {
      await enqueue('rep-1', JobType.report);
      await enqueue('foto-1', JobType.photo, dependsOn: ['rep-1']);
      await enqueue('foto-2', JobType.photo, dependsOn: ['rep-1']);

      final pending = await reader().read();

      expect(pending.reports, 1);
      expect(pending.photos, 2);
    });

    test('un trabajo en vuelo también cuenta', () async {
      await enqueue('rep-1', JobType.report);
      await store.claimReady(ownerId: _a, now: createdAt);

      expect((await reader().read()).reports, 1);
    });

    test('lo ya hecho no cuenta', () async {
      await enqueue('rep-1', JobType.report);
      await store.claimReady(ownerId: _a, now: createdAt);
      await store.markDone('rep-1', at: createdAt);

      expect((await reader().read()).isEmpty, isTrue);
    });

    test('un trabajo inválido cuenta y pide atención', () async {
      await enqueue('rep-1', JobType.report);
      await store.claimReady(ownerId: _a, now: createdAt);
      await store.markInvalid(
        'rep-1',
        error: const JobError(code: 'rechazado'),
      );

      final pending = await reader().read();

      expect(pending.reports, 1);
      expect(pending.needAttention, 1);
    });

    test('lo de otro usuario no bloquea al usuario actual', () async {
      await enqueue('rep-a', JobType.report, owner: _a);
      await enqueue('rep-b', JobType.report, owner: _b);
      await enqueue('foto-b', JobType.photo, owner: _b);

      final delA = await reader(user: _a).read();
      final delB = await reader(user: _b).read();

      expect(delA.reports, 1);
      expect(delA.photos, 0);
      expect(delB.reports, 1);
      expect(delB.photos, 1);
    });

    test('sin usuario conocido cuenta todo lo que no terminó', () async {
      await enqueue('rep-a', JobType.report, owner: _a);
      await enqueue('rep-b', JobType.report, owner: _b);

      expect((await reader(user: null).read()).reports, 2);
    });

    test('una visita con su entrada y su salida cuenta una sola vez', () async {
      await enqueue('entrada', JobType.visitEntry, group: 'v1');
      await enqueue(
        'salida',
        JobType.visitExit,
        dependsOn: ['entrada'],
        group: 'v1',
      );

      final pending = await reader().read();

      expect(pending.visits, 1);
      expect(pending.total, 1);
      expect(pending.isNotEmpty, isTrue);
    });

    test('dos visitas distintas cuentan dos veces', () async {
      await enqueue('entrada-1', JobType.visitEntry, group: 'v1');
      await enqueue('entrada-2', JobType.visitEntry, group: 'v2');

      expect((await reader().read()).visits, 2);
    });

    test('una visita rechazada cuenta una vez y pide atención una vez', () async {
      await enqueue('entrada', JobType.visitEntry, group: 'v1');
      await enqueue(
        'salida',
        JobType.visitExit,
        dependsOn: ['entrada'],
        group: 'v1',
      );
      await store.claimReady(ownerId: _a, now: createdAt);
      await store.markInvalid(
        'entrada',
        error: const JobError(code: 'hotel_no_asignado'),
      );

      final pending = await reader().read();

      expect(pending.visits, 1);
      expect(pending.needAttention, 1);
    });

    test('una visita ya enviada no cuenta', () async {
      await enqueue('entrada', JobType.visitEntry, group: 'v1');
      await store.claimReady(ownerId: _a, now: createdAt);
      await store.markDone('entrada', at: createdAt);

      expect((await reader().read()).isEmpty, isTrue);
    });

    test('la visita de otro usuario no bloquea a este', () async {
      await enqueue('entrada-b', JobType.visitEntry, owner: _b, group: 'v1');

      expect((await reader().read()).isEmpty, isTrue);
    });

    test('los productos agregados cuentan: bloquean el cierre de sesión', () async {
      await enqueue('producto-1', JobType.product);
      await enqueue('producto-2', JobType.product);

      final pending = await reader().read();

      expect(pending.products, 2);
      expect(pending.reports, 0);
      expect(pending.photos, 0);
      expect(pending.total, 2);
      expect(pending.isNotEmpty, isTrue);
    });

    test('un producto rechazado cuenta y pide atención', () async {
      await enqueue('producto-1', JobType.product);
      await store.claimReady(ownerId: _a, now: createdAt);
      await store.markInvalid(
        'producto-1',
        error: const JobError(code: 'EXPIRED'),
      );

      final pending = await reader().read();

      expect(pending.products, 1);
      expect(pending.needAttention, 1);
    });

    test('un producto ya enviado no cuenta', () async {
      await enqueue('producto-1', JobType.product);
      await store.claimReady(ownerId: _a, now: createdAt);
      await store.markDone('producto-1', at: createdAt);

      expect((await reader().read()).isEmpty, isTrue);
    });

    test('el producto de otro usuario no bloquea a este', () async {
      await enqueue('producto-b', JobType.product, owner: _b);

      expect((await reader().read()).isEmpty, isTrue);
    });

    test('sin motor arrancado cuenta solo la cola vieja', () async {
      final r = reader(legacy: [_report()], jobStore: () => null);

      expect((await r.read()).reports, 1);
    });
  });

  test('suma las dos colas', () async {
    await enqueue('rep-1', JobType.report);
    await enqueue('foto-1', JobType.photo, dependsOn: ['rep-1']);
    final r = reader(
      legacy: [
        _report(images: ['a.jpg', 'b.jpg']),
      ],
    );

    final pending = await r.read();

    expect(pending.reports, 2);
    expect(pending.photos, 3);
  });
}
