// Límites de estructura del código (G-25): se vigilan en el check para que no
// vuelvan los archivos «dios» ni los `catch` que tragan errores sin dejar rastro.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Archivos Dart de [dir] (sin los generados).
Iterable<File> _dartFiles(String dir) => Directory(dir)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart') && !f.path.endsWith('.g.dart'));

void main() {
  test('ningún archivo de presentación pasa de 600 líneas', () {
    final excedidos = <String>[];
    for (final f in _dartFiles('lib/presentation')) {
      final lineas = f.readAsLinesSync().length;
      if (lineas > 600) excedidos.add('${f.path}: $lineas líneas');
    }

    expect(
      excedidos,
      isEmpty,
      reason: 'Partir en widgets o colaboradores más chicos.',
    );
  });

  test('ningún catch vacío sin comentario en lib/', () {
    // `catch (x) { }` o `catch (x) { // ... }` solo con comentario cuenta como
    // justificado; el bloque totalmente vacío no.
    final vacio = RegExp(r'catch\s*\([^)]*\)\s*\{\s*\}');
    final culpables = <String>[];
    for (final f in _dartFiles('lib')) {
      final texto = f.readAsStringSync();
      for (final m in vacio.allMatches(texto)) {
        final linea = '\n'.allMatches(texto.substring(0, m.start)).length + 1;
        culpables.add('${f.path}:$linea');
      }
    }

    expect(
      culpables,
      isEmpty,
      reason: 'Loguear con el logger o justificar el catch con un comentario.',
    );
  });
}
