// test/infra/auth/fake_secure_storage.dart
//
// Almacenamiento seguro en memoria, con fallas a pedido.

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class FakeSecureStorage implements FlutterSecureStorage {
  final Map<String, String> values = {};

  /// Operaciones que fallan (`read`, `write`, `delete`).
  final Set<String> failing = {};

  /// La escritura «anda» pero no guarda: después no se puede leer.
  bool dropsWrites = false;

  @override
  Object? noSuchMethod(Invocation invocation) {
    final args = invocation.namedArguments;
    final key = args[#key] as String?;
    switch (invocation.memberName) {
      case #read:
        return Future<String?>(() {
          _check('read');
          return values[key];
        });
      case #write:
        final value = args[#value] as String?;
        return Future<void>(() {
          _check('write');
          if (!dropsWrites) values[key!] = value!;
        });
      case #delete:
        return Future<void>(() {
          _check('delete');
          values.remove(key);
        });
    }
    return super.noSuchMethod(invocation);
  }

  void _check(String operation) {
    if (failing.contains(operation)) {
      throw StateError('almacenamiento seguro: falla $operation');
    }
  }
}
