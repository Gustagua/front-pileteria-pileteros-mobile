// test/qa/hive_ce_arranque_qa_test.dart
//
// QA de SYNC-43 (mobile#45): lo que `migracion_hive_ce_test.dart` no recorre.
// Ese test inicia Hive con `Hive.init(carpeta)`; la app arranca con
// `Hive.initFlutter()` (carpeta de documentos del teléfono) y después
// `registerHiveAdapters()`. Acá se ejercita ese camino con los boxes que
// escribió Hive 2.2.3 (`test/fixtures/hive2/`) puestos donde la app los busca,
// y se vigilan los registros de adaptadores y las importaciones de Hive 2.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/core/di/hive_adapters.dart';
import 'package:gpg/infra/storage/adapters/adapters.dart';
import 'package:gpg/infra/storage/hive_boxes.dart';
import 'package:gpg/infra/sync/store/hive_job_store.dart';
import 'package:hive_ce_flutter/hive_ce_flutter.dart';

// `registerHiveAdapters` no se puede llamar dos veces en el mismo proceso: el
// adaptador de `MedicionTipoModel` (typeId 54) se guarda con la pregunta
// `isAdapterRegistered(23)` y la segunda vez lanza «There is already a
// TypeAdapter for typeId 54». Ya era así antes de hive_ce (el cambio solo tocó
// el import), y la app lo llama una vez (`ServiceLocator.init`).
var _adaptadoresRegistrados = false;
void _registrarUnaVez() {
  if (_adaptadoresRegistrados) return;
  _adaptadoresRegistrados = true;
  registerHiveAdapters();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('arranque real: Hive.initFlutter() + registerHiveAdapters()', () {
    late Directory documentos;
    const canal = MethodChannel('plugins.flutter.io/path_provider');

    setUp(() async {
      documentos = await Directory.systemTemp.createTemp('qa_hive_ce_docs_');
      for (final f
          in Directory('test/fixtures/hive2').listSync().whereType<File>()) {
        await f.copy('${documentos.path}/${f.uri.pathSegments.last}');
      }
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(canal, (call) async {
        if (call.method == 'getApplicationDocumentsDirectory') {
          return documentos.path;
        }
        return null;
      });
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(canal, null);
      await Hive.close();
      if (await documentos.exists()) await documentos.delete(recursive: true);
    });

    test(
      'los boxes de Hive 2 abren por el camino de arranque de la app',
      () async {
        await Hive.initFlutter();
        _registrarUnaVez();

        final borradores = await Hive.openBox<ReportDraftModel>(
          HiveBoxes.drafts,
        );
        expect(
          borradores.keys,
          unorderedEquals(['borrador-completo', 'borrador-vacio']),
        );
        expect(borradores.get('borrador-completo')!.mediciones, hasLength(2));

        final opening = await HiveJobStore.open(directoryPath: documentos.path);
        expect(opening.needsNotice, isFalse);
        expect(opening.quarantinedPath, isNull);
        expect(
          (await opening.store.list()).map((j) => j.id),
          ['borrador-completo', 'foto-a', 'producto-1'],
        );

        final marcas = await Hive.openBox<dynamic>(HiveBoxes.mappings);
        final ajustes = await Hive.openBox<dynamic>(HiveBoxes.settings);
        expect(marcas.isNotEmpty, isTrue);
        expect(ajustes.isNotEmpty, isTrue);
      },
    );

    test(
      'initFlutter registra sus adaptadores de Color y hora sin chocar con los de la app',
      () async {
        await Hive.initFlutter();
        _registrarUnaVez();

        // Los de hive_ce_flutter (200/201) y los de la app (0-70) conviven.
        expect(Hive.isAdapterRegistered(200), isTrue);
        expect(Hive.isAdapterRegistered(201), isTrue);
        expect(Hive.isAdapterRegistered(10), isTrue);
      },
    );
  });

  group('guardas de código (texto fuente)', () {
    List<File> dartDe(List<String> carpetas) => [
          for (final c in carpetas)
            if (Directory(c).existsSync())
              ...Directory(c)
                  .listSync(recursive: true)
                  .whereType<File>()
                  .where((f) => f.path.endsWith('.dart')),
        ];

    test('ningún archivo de la app, sus tests ni el paquete importa Hive 2', () {
      final prohibidos = RegExp(
        r'''import\s+['"]package:(hive|hive_flutter)/''',
      );
      final infractores = [
        for (final f in dartDe(['lib', 'test', 'packages']))
          if (prohibidos.hasMatch(f.readAsStringSync())) f.path,
      ];
      expect(infractores, isEmpty);
    });

    test(
      'todo @HiveType de lib/ tiene su adaptador registrado al arrancar',
      () {
        final ids = <int>{};
        final anotacion = RegExp(r'@HiveType\(\s*typeId:\s*(\d+)');
        for (final f in dartDe(['lib'])) {
          if (f.path.endsWith('.g.dart')) continue;
          for (final m in anotacion.allMatches(f.readAsStringSync())) {
            ids.add(int.parse(m.group(1)!));
          }
        }
        expect(ids, isNotEmpty);

        _registrarUnaVez();

        // 66-68 (`notification_local_cache.dart`) son modelos que nadie usa ni
        // abre en un box: ya estaban sin registrar antes de hive_ce.
        const sinUso = {66, 67, 68};
        final sinRegistrar = ids
            .where((id) => !sinUso.contains(id))
            .where((id) => !Hive.isAdapterRegistered(id));
        expect(sinRegistrar, isEmpty);
      },
    );

    test('ningún @HiveType usa un typeId retirado con las colas viejas', () {
      const retirados = {15, 17, 18, 60, 64, 69, 70};
      final anotacion = RegExp(r'@HiveType\(\s*typeId:\s*(\d+)');
      final usados = <int>[];
      for (final f in dartDe(['lib'])) {
        if (f.path.endsWith('.g.dart')) continue;
        for (final m in anotacion.allMatches(f.readAsStringSync())) {
          usados.add(int.parse(m.group(1)!));
        }
      }
      expect(usados.toSet().length, usados.length, reason: 'typeId repetido');
      expect(usados.where(retirados.contains), isEmpty);
    });
  });
}
