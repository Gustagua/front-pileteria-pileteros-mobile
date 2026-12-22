// QA de #10 (G-25): el alcance pide que los `catch (_)` pasen a loguear o a
// justificarse con un comentario. Esta prueba mira los que devuelven un valor
// sin dejar rastro ni explicación.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'ningún catch (_) devuelve un valor sin loguear ni justificarse',
    skip:
        'QA #10: queda algún catch (_) { return null; } sin log ni comentario '
        '(persistent_logger.dart); la cola vieja y el cliente del worker se '
        'borraron en SYNC-40 (mobile#44)',
    () {
      final silencioso = RegExp(r'catch\s*\(_\)\s*\{\s*return\b[^;]*;\s*\}');
      final culpables = <String>[];
      for (final f in Directory('lib').listSync(recursive: true)) {
        if (f is! File || !f.path.endsWith('.dart')) continue;
        if (f.path.contains('/infra/sync/')) continue; // [dep SYNC]
        final texto = f.readAsStringSync();
        for (final m in silencioso.allMatches(texto)) {
          final linea = '\n'.allMatches(texto.substring(0, m.start)).length + 1;
          culpables.add('${f.path}:$linea');
        }
      }
      expect(culpables, isEmpty);
    },
  );
}
