import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/services/job_store_local_photos.dart';
import 'package:gpg/infra/sync/adapters/photo_job_payload.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

void main() {
  late Directory docs;
  late InMemoryJobStore store;
  late JobStoreLocalPhotos photos;

  setUp(() async {
    docs = await Directory.systemTemp.createTemp('fotos');
    store = InMemoryJobStore();
    photos = JobStoreLocalPhotos(
      jobStore: () => store,
      paths: PhotoPaths(documentsDirectory: () async => docs.path),
    );
  });

  tearDown(() => docs.delete(recursive: true));

  Future<void> enqueue(String id, {bool discard = false}) => store.enqueue(
    NewJob(
      id: id,
      type: JobType.photo,
      ownerId: 'u1',
      createdAt: DateTime.utc(2026, 12, 22),
      payload:
          (discard
                  ? PhotoJobPayload.discarded(
                      photoId: id,
                      reportLocalId: 'r1',
                      relativePath: 'fotos/$id.jpg',
                    )
                  : PhotoJobPayload.forCapturedFile(
                      photoId: id,
                      reportLocalId: 'r1',
                      relativePath: 'fotos/$id.jpg',
                      bytes: 1,
                    ))
              .toJson(),
    ),
  );

  Future<void> write(String id, List<int> bytes) async {
    final file = File('${docs.path}/fotos/$id.jpg');
    await file.create(recursive: true);
    await file.writeAsBytes(bytes);
  }

  test('el archivo del trabajo de esa foto', () async {
    await enqueue('f1');
    await write('f1', [1]);

    expect((await photos.find('f1'))!.path, '${docs.path}/fotos/f1.jpg');
  });

  test('sin trabajo, sin archivo, vacío o descartada: nada', () async {
    expect(await photos.find('otra'), isNull);
    await enqueue('sin-archivo');
    expect(await photos.find('sin-archivo'), isNull);
    await enqueue('vacia');
    await write('vacia', []);
    expect(await photos.find('vacia'), isNull);
    await enqueue('descartada', discard: true);
    await write('descartada', [1]);
    expect(await photos.find('descartada'), isNull);
  });

  test('motor sin arrancar: nada', () async {
    final sinMotor = JobStoreLocalPhotos(
      jobStore: () => null,
      paths: PhotoPaths(documentsDirectory: () async => docs.path),
    );
    expect(await sinMotor.find('f1'), isNull);
  });
}
