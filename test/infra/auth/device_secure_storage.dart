// test/infra/auth/device_secure_storage.dart
//
// Lo que hace `flutter_secure_storage` 9.2.4 en cada teléfono según las opciones
// de cada llamada. El plugin real elige las opciones por `Platform`, así que en
// el host de los tests no se puede observar por el canal.

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// El almacenamiento seguro de un teléfono. Se «abre» con la configuración de
/// cada instancia de [FlutterSecureStorage], como en la app.
class DeviceSecureStorage {
  DeviceSecureStorage.android() : isAndroid = true;
  DeviceSecureStorage.ios() : isAndroid = false;

  final bool isAndroid;

  /// Android: lo escrito sin `encryptedSharedPreferences`.
  final Map<String, String> plain = {};

  /// Android: lo escrito o movido con `encryptedSharedPreferences`.
  final Map<String, String> encrypted = {};

  /// iOS: cada entrada con la accesibilidad con la que se guardó.
  final Map<String, ({String value, String? accessibility})> keychain = {};

  /// Claves cuya escritura falla.
  final Set<String> failingWrites = {};

  Iterable<String> get keys =>
      isAndroid ? {...plain.keys, ...encrypted.keys} : keychain.keys;

  FlutterSecureStorage open(FlutterSecureStorage configured) =>
      _DeviceStorage(this, configured);
}

class _DeviceStorage implements FlutterSecureStorage {
  _DeviceStorage(this.device, this.configured);

  final DeviceSecureStorage device;
  final FlutterSecureStorage configured;

  @override
  Object? noSuchMethod(Invocation invocation) {
    final args = invocation.namedArguments;
    final key = args[#key] as String?;
    switch (invocation.memberName) {
      case #read:
        return Future<String?>(() {
          if (!device.isAndroid) return device.keychain[key]?.value;
          return _androidFile(args)[key];
        });
      case #write:
        final value = args[#value] as String;
        return Future<void>(() {
          if (device.failingWrites.contains(key)) {
            throw StateError('almacenamiento seguro: falla write');
          }
          if (device.isAndroid) {
            _androidFile(args)[key!] = value;
          } else {
            device.keychain[key!] = (
              value: value,
              accessibility: _accessibility(args),
            );
          }
        });
      case #delete:
        return Future<void>(() {
          if (device.isAndroid) {
            _androidFile(args).remove(key);
            return;
          }
          // iOS borra solo lo que coincide con la accesibilidad pedida y no
          // avisa si no encontró nada.
          final wanted = _accessibility(args);
          if (wanted == null || device.keychain[key]?.accessibility == wanted) {
            device.keychain.remove(key);
          }
        });
    }
    return super.noSuchMethod(invocation);
  }

  /// Toda llamada con la opción cifrada mueve primero lo que estaba sin cifrar.
  /// Sin la opción, lo movido no se ve.
  Map<String, String> _androidFile(Map<Symbol, dynamic> args) {
    final options = (args[#aOptions] as AndroidOptions?) ?? configured.aOptions;
    if (options.params['encryptedSharedPreferences'] != 'true') {
      return device.plain;
    }
    device.encrypted.addAll(device.plain);
    device.plain.clear();
    return device.encrypted;
  }

  String? _accessibility(Map<Symbol, dynamic> args) =>
      ((args[#iOptions] as IOSOptions?) ?? configured.iOptions)
          .params['accessibility'];
}
