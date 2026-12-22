// test/infra/sync/photo_cleanup/photo_file_sweeper_test.dart
//
// SYNC-23 (mobile#68): el barrido de fotos del teléfono.
//  - T-26: el archivo de una foto se borra solo cuando el servidor la informó
//    vinculada, pasadas 72 h y no antes.
//  - T-25: no borra nada que todavía nombre un borrador, un trabajo o una cola
//    vieja, ni corre si algo no se pudo leer o la migración no terminó.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/adapters/photo_job_payload.dart';
import 'package:gpg/infra/sync/photo_cleanup/photo_file_sweeper.dart';
import 'package:gpg/infra/sync/photo_cleanup/photo_reference_source.dart';
import 'package:gpg/infra/sync/store/hive_job_store.dart';
import 'package:gustagua_core/gustagua_core.dart' show NullLogger;
import 'package:hive_ce/hive.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

class _FakeSource implements PhotoReferenceSource {
  _FakeSource(this.texts, {this.error});

  final List<String> texts;
  final Object? error;

  @override
  String get name => 'fuente de prueba';

  @override
  Future<Iterable<String>> namedTexts() async {
    if (error != null) throw error!;
    return texts;
  }
}

class _RecordingLogger extends NullLogger {
  _RecordingLogger();

  final List<String> events = [];

  @override
  void info(String message, {Map<String, dynamic>? ctx}) =>
      events.add('${ctx?['event']}');

  @override
  void warn(String message, {Map<String, dynamic>? ctx}) =>
      events.add('${ctx?['event']}');
}

/// Un almacén cuya lectura falla.
class _BrokenStore implements JobStore {
  @override
  Future<List<SyncJob>> list({
    JobState? state,
    String? ownerId,
    String? group,
    JobLane? lane,
  }) => throw StateError('box cerrado');

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('box cerrado');
}

void main() {
  const owner = 'u1';
  late Directory docs;
  late InMemoryJobStore store;
  late FakeClock clock;
  late PhotoPaths paths;
  late _RecordingLogger logger;

  setUp(() async {
    docs = await Directory.systemTemp.createTemp('photo_sweeper_');
    store = InMemoryJobStore();
    clock = FakeClock(DateTime.utc(2026, 12, 21, 12));
    paths = PhotoPaths(documentsDirectory: () async => docs.path);
    logger = _RecordingLogger();
  });

  tearDown(() async {
    if (await docs.exists()) await docs.delete(recursive: true);
  });

  PhotoFileSweeper sweeper({
    List<PhotoReferenceSource> references = const [],
    List<PhotoSweepGate> gates = const [],
    PhotoPaths? customPaths,
    JobStore? customStore,
  }) => PhotoFileSweeper(
    store: customStore ?? store,
    paths: customPaths ?? paths,
    clock: clock,
    references: references,
    gates: gates,
    logger: logger,
  );

  /// Crea el archivo de la foto en la carpeta de documentos.
  File photoFile(String relative) {
    final file = File('${docs.path}/$relative')..createSync(recursive: true);
    file.writeAsBytesSync([1, 2, 3]);
    return file;
  }

  /// Una foto cuyo trabajo ya quedó hecho hace [age] con el estado [estado].
  Future<SyncJob> donePhoto(
    String id, {
    required String relative,
    Duration age = const Duration(hours: 100),
    String? estado = 'vinculada',
    String ownerId = owner,
  }) async {
    await store.enqueue(
      NewJob(
        id: id,
        type: JobType.photo,
        ownerId: ownerId,
        createdAt: clock.now().subtract(age),
        group: 'rep-1',
        payload: PhotoJobPayload.forCapturedFile(
          photoId: id,
          reportLocalId: 'rep-1',
          relativePath: relative,
          bytes: 3,
        ).toJson(),
      ),
    );
    await store.claimReady(
      ownerId: ownerId,
      now: clock.now().subtract(age),
      lane: JobLane.photos,
      limit: 50,
    );
    return store.markDone(
      id,
      at: clock.now().subtract(age),
      result: estado == null ? null : {'estado': estado},
    );
  }

  group('T-26: solo vinculada y pasadas 72 h', () {
    test('una foto vinculada hace más de 72 h se borra', () async {
      final file = photoFile('report_photos/a.jpg');
      await donePhoto('a', relative: 'report_photos/a.jpg');

      final report = await sweeper().sweep(ownerId: owner);

      expect(report.deleted, 1);
      expect(file.existsSync(), isFalse);
      expect(logger.events, contains('photo_sweep_done'));
    });

    test('a las 71 h 59 min no se borra; a las 72 h justas tampoco; pasadas '
        'las 72 h, sí', () async {
      final file = photoFile('report_photos/a.jpg');
      await donePhoto('a', relative: 'report_photos/a.jpg', age: Duration.zero);

      clock.advance(const Duration(hours: 71, minutes: 59));
      var report = await sweeper().sweep(ownerId: owner);
      expect(report.deleted, 0);
      expect(report.waitingGrace, 1);
      expect(file.existsSync(), isTrue);

      clock.advance(const Duration(minutes: 1));
      report = await sweeper().sweep(ownerId: owner);
      expect(report.deleted, 0, reason: '72 h justas todavía no son «más de»');
      expect(file.existsSync(), isTrue);

      clock.advance(const Duration(seconds: 1));
      report = await sweeper().sweep(ownerId: owner);
      expect(report.deleted, 1);
      expect(file.existsSync(), isFalse);
    });

    test('«subida» o «ya_subida» (no vinculada) nunca se borra, por viejo que '
        'sea', () async {
      final subida = photoFile('report_photos/s.jpg');
      final yaSubida = photoFile('report_photos/y.jpg');
      final sinEstado = photoFile('report_photos/n.jpg');
      await donePhoto('s', relative: 'report_photos/s.jpg', estado: 'subida');
      await donePhoto(
        'y',
        relative: 'report_photos/y.jpg',
        estado: 'ya_subida',
      );
      await donePhoto('n', relative: 'report_photos/n.jpg', estado: null);
      clock.advance(const Duration(days: 60));

      final report = await sweeper().sweep(ownerId: owner);

      expect(report.deleted, 0);
      expect(
        [subida, yaSubida, sinEstado].every((f) => f.existsSync()),
        isTrue,
      );
    });

    test('una foto pendiente, en vuelo o inválida nunca se borra', () async {
      final pending = photoFile('report_photos/p.jpg');
      await store.enqueue(
        NewJob(
          id: 'p',
          type: JobType.photo,
          ownerId: owner,
          createdAt: clock.now(),
          payload: PhotoJobPayload.forCapturedFile(
            photoId: 'p',
            reportLocalId: 'rep-1',
            relativePath: 'report_photos/p.jpg',
            bytes: 3,
          ).toJson(),
        ),
      );
      clock.advance(const Duration(days: 30));

      final report = await sweeper().sweep(ownerId: owner);

      expect(report.deleted, 0);
      expect(pending.existsSync(), isTrue);
    });

    test('un reloj atrasado (hoy antes de la hora en que quedó hecha) no '
        'borra', () async {
      final file = photoFile('report_photos/a.jpg');
      await donePhoto('a', relative: 'report_photos/a.jpg');
      clock.rewind(const Duration(days: 30));

      final report = await sweeper().sweep(ownerId: owner);

      expect(report.deleted, 0);
      expect(file.existsSync(), isTrue);
    });

    test('no toca la foto de otro usuario', () async {
      final file = photoFile('report_photos/o.jpg');
      await donePhoto('o', relative: 'report_photos/o.jpg', ownerId: 'u2');

      final report = await sweeper().sweep(ownerId: owner);

      expect(report.deleted, 0);
      expect(file.existsSync(), isTrue);
    });

    test('un archivo que ya no está cuenta como «ya no estaba», no como '
        'error; repetir el barrido no cambia nada', () async {
      await donePhoto('a', relative: 'report_photos/a.jpg');

      final first = await sweeper().sweep(ownerId: owner);
      final second = await sweeper().sweep(ownerId: owner);

      expect(first.alreadyGone, 1);
      expect(first.failed, 0);
      expect(second.alreadyGone, 1);
    });

    test('solo borra el archivo de la foto: los vecinos quedan', () async {
      final a = photoFile('report_photos/a.jpg');
      final b = photoFile('report_photos/b.jpg');
      final stray = photoFile('report_photos/sin_dueno.jpg');
      await donePhoto('a', relative: 'report_photos/a.jpg');
      await donePhoto('b', relative: 'report_photos/b.jpg', age: Duration.zero);

      await sweeper().sweep(ownerId: owner);

      expect(a.existsSync(), isFalse);
      expect(b.existsSync(), isTrue);
      expect(stray.existsSync(), isTrue);
    });

    test('un trabajo con datos dañados no rompe el barrido ni borra nada '
        'por él', () async {
      final file = photoFile('report_photos/a.jpg');
      await store.enqueue(
        NewJob(
          id: 'roto',
          type: JobType.photo,
          ownerId: owner,
          createdAt: clock.now(),
          payload: const {'ruta': '../../etc/passwd'},
        ),
      );
      await store.claimReady(ownerId: owner, now: clock.now(), limit: 5);
      await store.markDone(
        'roto',
        at: clock.now().subtract(const Duration(days: 9)),
        result: const {'estado': 'vinculada'},
      );
      await donePhoto('a', relative: 'report_photos/a.jpg');

      final report = await sweeper().sweep(ownerId: owner);

      expect(report.deleted, 1);
      expect(file.existsSync(), isFalse);
    });
  });

  group('T-25: no borra lo que algo todavía nombra', () {
    test('un trabajo de foto pendiente del mismo archivo lo protege', () async {
      final file = photoFile('report_photos/a.jpg');
      await donePhoto('a', relative: 'report_photos/a.jpg');
      await store.enqueue(
        NewJob(
          id: 'a-otra-vez',
          type: JobType.photo,
          ownerId: owner,
          createdAt: clock.now(),
          payload: PhotoJobPayload.forCapturedFile(
            photoId: 'a2',
            reportLocalId: 'rep-1',
            relativePath: 'report_photos/a.jpg',
            bytes: 3,
          ).toJson(),
        ),
      );

      final report = await sweeper().sweep(ownerId: owner);

      expect(report.deleted, 0);
      expect(report.keptByReference, 1);
      expect(file.existsSync(), isTrue);
    });

    test('un trabajo de otro tipo o de otro usuario cuyo payload nombra el '
        'archivo lo protege', () async {
      final file = photoFile('report_photos/a.jpg');
      await donePhoto('a', relative: 'report_photos/a.jpg');
      await store.enqueue(
        NewJob(
          id: 'rep',
          type: JobType.report,
          ownerId: 'u2',
          createdAt: clock.now(),
          payload: const {
            'p_fotos_locales': ['/var/mobile/Docs/report_photos/a.jpg'],
          },
        ),
      );

      final report = await sweeper().sweep(ownerId: owner);

      expect(report.deleted, 0);
      expect(file.existsSync(), isTrue);
    });

    test('una foto vinculada dentro del plazo con el mismo archivo lo '
        'protege', () async {
      final file = photoFile('report_photos/a.jpg');
      await donePhoto('a', relative: 'report_photos/a.jpg');
      await donePhoto(
        'a2',
        relative: 'report_photos/a.jpg',
        age: const Duration(hours: 1),
      );

      final report = await sweeper().sweep(ownerId: owner);

      expect(report.deleted, 0);
      expect(file.existsSync(), isTrue);
    });

    test('un borrador con la ruta absoluta de OTRO contenedor lo protege '
        '(solo coincide el final)', () async {
      final file = photoFile('report_photos/a.jpg');
      await donePhoto('a', relative: 'report_photos/a.jpg');
      final draft = _FakeSource([
        '/var/mobile/Containers/Data/Application/VIEJO/Documents/'
            'report_photos/a.jpg',
      ]);

      final report = await sweeper(references: [draft]).sweep(ownerId: owner);

      expect(report.deleted, 0);
      expect(report.keptByReference, 1);
      expect(file.existsSync(), isTrue);
    });

    test('una fuente que no nombra el archivo no lo protege', () async {
      final file = photoFile('report_photos/a.jpg');
      await donePhoto('a', relative: 'report_photos/a.jpg');
      final others = _FakeSource(['report_photos/b.jpg', '{}', '']);

      final report = await sweeper(references: [others]).sweep(ownerId: owner);

      expect(report.deleted, 1);
      expect(file.existsSync(), isFalse);
    });

    test('con varias fotos, borra solo las que nadie nombra', () async {
      final libre = photoFile('report_photos/libre.jpg');
      final nombrada = photoFile('report_photos/nombrada.jpg');
      await donePhoto('libre', relative: 'report_photos/libre.jpg');
      await donePhoto('nombrada', relative: 'report_photos/nombrada.jpg');
      final cola = _FakeSource([
        '{"imagePaths":["x/report_photos/nombrada.jpg"]}',
      ]);

      final report = await sweeper(references: [cola]).sweep(ownerId: owner);

      expect(report.deleted, 1);
      expect(report.keptByReference, 1);
      expect(libre.existsSync(), isFalse);
      expect(nombrada.existsSync(), isTrue);
    });

    test('si una fuente no se puede leer, no borra NADA', () async {
      final file = photoFile('report_photos/a.jpg');
      await donePhoto('a', relative: 'report_photos/a.jpg');
      final broken = _FakeSource(
        const [],
        error: const PhotoReferenceUnavailable('borradores: no está abierto'),
      );
      final ok = _FakeSource(const []);

      final report = await sweeper(
        references: [ok, broken],
      ).sweep(ownerId: owner);

      expect(report.wasBlocked, isTrue);
      expect(report.blockedReason, contains('borradores'));
      expect(report.deleted, 0);
      expect(file.existsSync(), isTrue);
      expect(logger.events, contains('photo_sweep_blocked'));
    });

    test('si una fuente falla con cualquier error, tampoco borra', () async {
      final file = photoFile('report_photos/a.jpg');
      await donePhoto('a', relative: 'report_photos/a.jpg');

      final report = await sweeper(
        references: [_FakeSource(const [], error: StateError('boom'))],
      ).sweep(ownerId: owner);

      expect(report.wasBlocked, isTrue);
      expect(file.existsSync(), isTrue);
    });

    test('si el almacén de trabajos no se puede leer, no borra', () async {
      final file = photoFile('report_photos/a.jpg');

      final report = await sweeper(
        customStore: _BrokenStore(),
      ).sweep(ownerId: owner);

      expect(report.wasBlocked, isTrue);
      expect(file.existsSync(), isTrue);
    });

    test('la migración sin terminar (una compuerta cerrada) frena el '
        'barrido', () async {
      final file = photoFile('report_photos/a.jpg');
      await donePhoto('a', relative: 'report_photos/a.jpg');

      final report = await sweeper(
        gates: [() async => 'la migración de las colas viejas no terminó'],
      ).sweep(ownerId: owner);

      expect(report.blockedReason, contains('migración'));
      expect(file.existsSync(), isTrue);

      final open = await sweeper(
        gates: [() async => null],
      ).sweep(ownerId: owner);
      expect(open.deleted, 1);
    });

    test('una compuerta que falla frena el barrido', () async {
      final file = photoFile('report_photos/a.jpg');
      await donePhoto('a', relative: 'report_photos/a.jpg');

      final report = await sweeper(
        gates: [() => throw StateError('sin respuesta')],
      ).sweep(ownerId: owner);

      expect(report.wasBlocked, isTrue);
      expect(file.existsSync(), isTrue);
    });
  });

  group('casos límite', () {
    test('un archivo que no se puede borrar no frena a los demás y se '
        'cuenta como falla', () async {
      final a = photoFile('report_photos/a.jpg');
      final b = photoFile('report_photos/b.jpg');
      await donePhoto('a', relative: 'report_photos/a.jpg');
      await donePhoto('b', relative: 'report_photos/b.jpg');
      var calls = 0;
      final flaky = PhotoPaths(
        documentsDirectory: () async {
          // La primera resolución falla; las siguientes funcionan.
          if (calls++ == 0) throw const FileSystemException('sin permiso');
          return docs.path;
        },
      );

      final report = await sweeper(customPaths: flaky).sweep(ownerId: owner);

      expect(report.failed, 1);
      expect(report.deleted, 1);
      expect([a, b].where((f) => f.existsSync()), hasLength(1));
      expect(logger.events, contains('photo_sweep_delete_failed'));

      // Al barrer de nuevo se reintenta el que quedó.
      final again = await sweeper().sweep(ownerId: owner);
      expect(again.deleted, 1);
      expect([a, b].every((f) => !f.existsSync()), isTrue);
    });

    test(
      'dos barridos a la vez no se pisan: el segundo no hace nada',
      () async {
        final file = photoFile('report_photos/a.jpg');
        await donePhoto('a', relative: 'report_photos/a.jpg');
        final release = Completer<void>();
        final s = sweeper(
          gates: [
            () async {
              await release.future;
              return null;
            },
          ],
        );

        final first = s.sweep(ownerId: owner);
        final second = await s.sweep(ownerId: owner);
        expect(second.blockedReason, contains('en curso'));

        release.complete();
        final done = await first;
        expect(done.deleted, 1);
        expect(file.existsSync(), isFalse);

        // Y después del primero se puede volver a barrer.
        expect((await s.sweep(ownerId: owner)).wasBlocked, isFalse);
      },
    );

    test('sin trabajos, no hay nada que hacer', () async {
      final report = await sweeper().sweep(ownerId: owner);

      expect(report.deleted, 0);
      expect(report.wasBlocked, isFalse);
    });

    test('muchas fotos (lista larga) se barren todas', () async {
      final files = <File>[];
      for (var i = 0; i < 150; i++) {
        files.add(photoFile('report_photos/f$i.jpg'));
        await donePhoto('f$i', relative: 'report_photos/f$i.jpg');
      }

      final report = await sweeper().sweep(ownerId: owner);

      expect(report.deleted, 150);
      expect(files.every((f) => !f.existsSync()), isTrue);
    });

    test('el plazo se puede bajar a cero (P-07): se borran en el primer '
        'barrido', () async {
      final file = photoFile('report_photos/a.jpg');
      await donePhoto(
        'a',
        relative: 'report_photos/a.jpg',
        age: const Duration(seconds: 1),
      );

      final report = await PhotoFileSweeper(
        store: store,
        paths: paths,
        clock: clock,
        gracePeriod: Duration.zero,
      ).sweep(ownerId: owner);

      expect(report.deleted, 1);
      expect(file.existsSync(), isFalse);
    });
  });

  group('hiveJobStoreSweepGate', () {
    late Directory hiveDir;

    setUp(() async {
      hiveDir = await Directory.systemTemp.createTemp('photo_sweeper_hive_');
      Hive.init(hiveDir.path);
    });

    tearDown(() async {
      await Hive.close();
      if (await hiveDir.exists()) await hiveDir.delete(recursive: true);
    });

    test('un almacén sano deja barrer', () async {
      final opening = await HiveJobStore.open(directoryPath: hiveDir.path);

      expect(await hiveJobStoreSweepGate(opening)(), isNull);
    });

    test('un almacén que se abrió dañado frena el barrido', () async {
      await File(
        '${hiveDir.path}/sync_jobs_box.hive',
      ).writeAsBytes(List<int>.generate(512, (i) => (i * 37 + 11) % 256));
      final opening = await HiveJobStore.open(directoryPath: hiveDir.path);

      expect(await hiveJobStoreSweepGate(opening)(), isNotNull);
    });
  });
}
