// test/infra/sync/store/hive_job_store_test.dart
//
// SYNC-21 (mobile#30), lo propio del almacén sobre Hive (lo común lo cubre el
// contrato en `hive_job_store_contract_test.dart`):
//  - T-22 / D-20: un box dañado se aparta y se avisa; nunca se borra.
//  - una entrada ilegible no se borra ni se pisa;
//  - claves que Hive no admite;
//  - operaciones seguidas sin esperar; una escritura que falla no cambia nada.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/storage/hive_boxes.dart';
import 'package:gpg/infra/sync/store/hive_job_store.dart';
import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:hive_ce/hive.dart';
import 'package:sync_engine/sync_engine.dart';

class _RecordingLogger extends NullLogger {
  _RecordingLogger();

  final List<String> warnings = [];

  @override
  void warn(String message, {Map<String, dynamic>? ctx}) =>
      warnings.add('${ctx?['event']}');
}

NewJob _job(String id, {String owner = 'u1', List<String> dependsOn = const []}) =>
    NewJob(
      id: id,
      type: JobType.report,
      ownerId: owner,
      createdAt: DateTime.utc(2026, 12, 21, 12),
      dependsOn: dependsOn,
      payload: {'id': id},
    );

void main() {
  late Directory dir;
  late File boxFile;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hive_job_store_x_');
    Hive.init(dir.path);
    boxFile = File('${dir.path}/${HiveBoxes.syncJobs}.hive');
  });

  tearDown(() async {
    await Hive.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  List<File> aside() => dir
      .listSync()
      .whereType<File>()
      .where((f) => f.path.contains('.hive.corrupto-'))
      .toList();

  Future<HiveJobStoreOpening> open({
    HiveCipher? cipher,
    LoggerPort logger = const NullLogger(),
  }) => HiveJobStore.open(
    directoryPath: dir.path,
    encryptionCipher: cipher,
    logger: logger,
  );

  group('box dañado (T-22, D-20)', () {
    test('un box sano abre normal: nada se aparta y no hay aviso', () async {
      final first = (await open()).store;
      await first.enqueue(_job('a'));
      await first.close();

      final opening = await open();

      expect(opening.quarantinedPath, isNull);
      expect(opening.needsNotice, isFalse);
      expect(opening.unreadableKeys, isEmpty);
      expect(await opening.store.get('a'), isNotNull);
      expect(aside(), isEmpty);
    });

    test('con bytes inválidos el original queda al lado, intacto, y el '
        'almacén arranca vacío y usable', () async {
      final garbage = List<int>.generate(512, (i) => (i * 37 + 11) % 256);
      await boxFile.writeAsBytes(garbage);
      final logger = _RecordingLogger();

      final opening = await open(logger: logger);

      expect(opening.needsNotice, isTrue);
      expect(opening.quarantinedPath, isNotNull);
      expect(aside().single.path, opening.quarantinedPath);
      expect(await aside().single.readAsBytes(), garbage);
      expect(logger.warnings, contains('box_quarantined'));
      expect(await opening.store.list(), isEmpty);

      final queued = await opening.store.enqueue(_job('nuevo'));
      expect(queued.sequence, 1);
      expect((await opening.store.get('nuevo'))!.id, 'nuevo');
    });

    test('con bytes inválidos y box cifrado, tampoco se borra', () async {
      final cipher = HiveAesCipher(Hive.generateSecureKey());
      final garbage = List<int>.filled(300, 9);
      await boxFile.writeAsBytes(garbage);

      final opening = await open(cipher: cipher);

      expect(opening.quarantinedPath, isNotNull);
      expect(await File(opening.quarantinedPath!).readAsBytes(), garbage);
      await opening.store.enqueue(_job('a'));
      await opening.store.close();
      final again = await open(cipher: cipher);
      expect(await again.store.get('a'), isNotNull);
      expect(again.quarantinedPath, isNull);
    });

    test('un archivo cortado a mitad rescata los trabajos legibles y deja el '
        'original sin truncar', () async {
      final first = (await open()).store;
      await first.enqueue(_job('a'));
      await first.enqueue(_job('b'));
      await first.close();
      final bytes = await boxFile.readAsBytes();
      await boxFile.writeAsBytes(bytes.sublist(0, bytes.length - 10));

      final opening = await open();

      expect(opening.needsNotice, isTrue);
      expect(await File(opening.quarantinedPath!).length(), bytes.length - 10);
      expect(opening.recoveredCount, greaterThan(0));
      expect(await opening.store.get('a'), isNotNull);
    });

    test('dos recuperaciones seguidas no pisan el archivo apartado', () async {
      final when = DateTime.utc(2026, 12, 21, 12);
      for (var i = 0; i < 2; i++) {
        await boxFile.writeAsBytes(List<int>.filled(300, 7 + i));
        final opening = await HiveJobStore.open(
          directoryPath: dir.path,
          now: when,
        );
        expect(opening.quarantinedPath, isNotNull);
        await opening.store.close();
      }
      expect(aside(), hasLength(2));
    });
  });

  group('entradas que no se pueden leer', () {
    late Box<String> raw;

    Future<HiveJobStore> storeWithBad(Map<String, String> bad) async {
      final first = (await open()).store;
      await first.enqueue(_job('a'));
      await first.close();
      raw = await Hive.openBox<String>(HiveBoxes.syncJobs);
      await raw.putAll(bad);
      await raw.close();
      return (await open()).store;
    }

    test('se saltean, se informan y siguen en el box', () async {
      final logger = _RecordingLogger();
      final first = (await open()).store;
      await first.enqueue(_job('a'));
      await first.close();
      final box = await Hive.openBox<String>(HiveBoxes.syncJobs);
      await box.putAll({
        'roto': 'esto no es json',
        'futuro': '{"id":"futuro","type":"tipo_nuevo"}',
        'noObjeto': '[1,2]',
      });
      await box.close();

      final opening = await open(logger: logger);

      expect(opening.needsNotice, isTrue);
      expect(opening.quarantinedPath, isNull);
      expect(
        opening.unreadableKeys,
        unorderedEquals(['roto', 'futuro', 'noObjeto']),
      );
      expect(logger.warnings, contains('job_store_unreadable'));
      expect((await opening.store.list()).map((j) => j.id), ['a']);

      await opening.store.close();
      final after = await Hive.openBox<String>(HiveBoxes.syncJobs);
      expect(after.get('roto'), 'esto no es json');
      expect(after.get('futuro'), contains('tipo_nuevo'));
    });

    test('un id que ocupa una entrada ilegible no se pisa', () async {
      final store = await storeWithBad({'roto': 'basura'});

      await expectLater(
        store.enqueue(_job('roto')),
        throwsA(
          isA<SyncStoreError>().having(
            (e) => e.kind,
            'kind',
            SyncStoreErrorKind.invalidJob,
          ),
        ),
      );
      await store.close();
      final box = await Hive.openBox<String>(HiveBoxes.syncJobs);
      expect(box.get('roto'), 'basura');
    });

    test('purgar y descartar no tocan lo ilegible', () async {
      final store = await storeWithBad({'roto': 'basura'});
      await store.discard('a');
      await store.purgeDone(before: DateTime.utc(2100));
      await store.close();

      final box = await Hive.openBox<String>(HiveBoxes.syncJobs);

      expect(box.get('roto'), 'basura');
      expect(box.containsKey('a'), isFalse);
    });

    test('con los metadatos ilegibles, la secuencia sigue desde lo más alto '
        'que se ve', () async {
      final first = (await open()).store;
      await first.enqueue(_job('a'));
      final b = await first.enqueue(_job('b'));
      await first.close();
      final box = await Hive.openBox<String>(HiveBoxes.syncJobs);
      await box.put(kJobStoreMetaKey, '???');
      await box.close();

      final opening = await open();
      final c = await opening.store.enqueue(_job('c'));

      expect(opening.unreadableKeys, [kJobStoreMetaKey]);
      expect(c.sequence, greaterThan(b.sequence));
    });

    test('sin los metadatos, la secuencia tampoco retrocede', () async {
      final first = (await open()).store;
      await first.enqueue(_job('a'));
      final b = await first.enqueue(_job('b'));
      await first.close();
      final box = await Hive.openBox<String>(HiveBoxes.syncJobs);
      await box.delete(kJobStoreMetaKey);
      await box.close();

      final opening = await open();
      final c = await opening.store.enqueue(_job('c'));

      expect(opening.needsNotice, isFalse);
      expect(c.sequence, greaterThan(b.sequence));
    });
  });

  group('claves de Hive', () {
    Matcher invalid() => throwsA(
      isA<SyncStoreError>().having(
        (e) => e.kind,
        'kind',
        SyncStoreErrorKind.invalidJob,
      ),
    );

    test('rechaza un id que Hive no admite como clave', () async {
      final store = (await open()).store;

      await expectLater(store.enqueue(_job('ñandú')), invalid());
      await expectLater(store.enqueue(_job('x' * 256)), invalid());
      await expectLater(store.enqueue(_job(kJobStoreMetaKey)), invalid());
      expect(await store.list(), isEmpty);
    });

    test('acepta un id de 255 caracteres y un UUID', () async {
      final store = (await open()).store;

      await store.enqueue(_job('x' * 255));
      await store.enqueue(_job('0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b'));

      expect(await store.list(), hasLength(2));
    });
  });

  group('operaciones a la vez', () {
    test('dos tomas seguidas sin esperar no toman el mismo trabajo', () async {
      final store = (await open()).store;
      await store.enqueue(_job('a'));
      final now = DateTime.utc(2026, 12, 21, 12);

      final results = await Future.wait([
        store.claimReady(ownerId: 'u1', now: now),
        store.claimReady(ownerId: 'u1', now: now),
        store.claimReady(ownerId: 'u1', now: now),
      ]);

      expect(results.expand((r) => r).map((j) => j.id), ['a']);
    });

    test('mucho encolado a la vez da secuencias distintas y ordenadas', () async {
      final store = (await open()).store;

      final jobs = await Future.wait([
        for (var i = 0; i < 40; i++) store.enqueue(_job('j$i')),
      ]);

      final sequences = jobs.map((j) => j.sequence).toList();
      expect(sequences.toSet(), hasLength(40));
      expect(sequences, [...sequences]..sort());
      await store.close();
      expect((await (await open()).store.list()), hasLength(40));
    });

    test('mezclar encolar, tomar y resolver sin esperar deja todo coherente',
        () async {
      final store = (await open()).store;
      final now = DateTime.utc(2026, 12, 21, 12);
      await store.enqueue(_job('a'));

      final claimed = store.claimReady(ownerId: 'u1', now: now);
      final enqueued = store.enqueue(_job('b'));
      final listed = store.list();
      await claimed;
      final done = store.markDone('a', at: now);
      await Future.wait([enqueued, listed, done]);

      expect((await store.get('a'))!.state, JobState.done);
      expect((await store.get('b'))!.state, JobState.pending);
    });

    test('un error de una operación no frena las siguientes', () async {
      final store = (await open()).store;

      final bad = store.markDone('no-existe', at: DateTime.utc(2026));
      final good = store.enqueue(_job('a'));

      await expectLater(bad, throwsA(isA<SyncStoreError>()));
      expect((await good).id, 'a');
    });
  });

  group('una escritura que falla', () {
    test('no cambia nada: ni lo guardado ni lo que el almacén cree', () async {
      final store = (await open()).store;
      await store.enqueue(_job('a'));
      await store.close();

      await expectLater(store.enqueue(_job('b')), throwsA(isA<HiveError>()));
      await expectLater(
        store.claimReady(
          ownerId: 'u1',
          now: DateTime.utc(2026, 12, 21, 12),
        ),
        throwsA(isA<HiveError>()),
      );

      expect(await store.get('b'), isNull);
      expect((await store.get('a'))!.state, JobState.pending);
      final again = (await open()).store;
      expect(await again.get('b'), isNull);
      expect((await again.get('a'))!.state, JobState.pending);
      expect((await again.enqueue(_job('c'))).sequence, 2);
    });
  });

  test('el box guarda texto, no objetos de Hive: el JSON es el del paquete',
      () async {
    final store = (await open()).store;
    final job = await store.enqueue(_job('a'));
    await store.close();

    final box = await Hive.openBox<String>(HiveBoxes.syncJobs);

    expect(SyncJob.fromJson(_decode(box.get('a')!)), equals(job));
    expect(box.get(kJobStoreMetaKey), contains('"lastSequence":1'));
  });
}

Map<String, Object?> _decode(String json) =>
    (jsonDecode(json) as Map).cast<String, Object?>();
