import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('el contrato del logger viene de gustagua_core, sin copias locales', () {
    final copia = RegExp(
      r'\bclass\s+(LoggerPort|NullLogger|ConsoleLogger)\b',
    );
    final conCopia = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .where((f) => copia.hasMatch(f.readAsStringSync()))
        .map((f) => f.path)
        .toList();

    expect(conCopia, isEmpty);
  });
}
