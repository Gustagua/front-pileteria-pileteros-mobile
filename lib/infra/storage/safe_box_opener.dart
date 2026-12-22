// lib/infra/storage/safe_box_opener.dart
//
// Apertura de un box de Hive que NO borra datos ante un error (D-20).
//
// Si el box no abre, el archivo original se renombra al lado (nunca se
// elimina), se rescata lo legible desde una copia y la app arranca. El
// llamador recibe la ruta del archivo apartado para avisar al usuario.

import 'dart:async';
import 'dart:io';

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:hive_ce/hive.dart';
import 'package:path/path.dart' as p;

/// Resultado de [openBoxPreservingCorrupt].
class SafeBoxOpenResult<T> {
  const SafeBoxOpenResult({
    required this.box,
    this.quarantinedPath,
    this.recoveredCount = 0,
  });

  final Box<T> box;

  /// Ruta donde quedó el archivo original si no se pudo abrir; null si abrió
  /// normalmente.
  final String? quarantinedPath;

  /// Cuántas entradas se rescataron del archivo apartado (0 si no se rescató
  /// nada o si no hubo que apartar).
  final int recoveredCount;

  bool get wasQuarantined => quarantinedPath != null;
}

/// Abre el box [name] guardado en [directoryPath].
///
/// - Abre sin la recuperación automática de Hive, que ante un archivo dañado
///   trunca el original sin avisar.
/// - Si falla y existe el archivo, lo renombra a `<archivo>.corrupto-<fecha>`
///   (y su `.hivec`, si hay), prueba rescatar lo legible desde una copia y, si
///   tampoco se puede, abre un box vacío.
/// - Si falla y el archivo no existe, no hay nada que preservar: relanza el
///   error original.
Future<SafeBoxOpenResult<T>> openBoxPreservingCorrupt<T>(
  String name, {
  required String directoryPath,
  LoggerPort logger = const NullLogger(),
  DateTime? now,
  HiveCipher? encryptionCipher,
}) async {
  try {
    final box = await openBoxGuarded<T>(
      name,
      crashRecovery: false,
      encryptionCipher: encryptionCipher,
    );
    return SafeBoxOpenResult<T>(box: box);
  } catch (error) {
    final base = p.join(directoryPath, '${name.toLowerCase()}.hive');
    final original = File(base);
    if (!await original.exists()) rethrow;

    final stamp = (now ?? DateTime.now()).toUtc().toIso8601String().replaceAll(
      RegExp(r'[^0-9A-Za-z]'),
      '',
    );
    var aside = '$base.corrupto-$stamp';
    var n = 1;
    while (await File(aside).exists()) {
      aside = '$base.corrupto-$stamp-${n++}';
    }

    await original.rename(aside);
    final compaction = File('${base}c');
    if (await compaction.exists()) {
      await compaction.rename('$aside.hivec');
    }

    logger.warn(
      'Box could not be opened: original file moved aside',
      ctx: {
        'event': 'box_quarantined',
        'box': name,
        'moved_to': aside,
        'error': error.toString(),
      },
    );

    // Rescate: la recuperación de Hive trunca el archivo que abre, así que se
    // hace sobre una copia y el original apartado queda intacto.
    try {
      await File(aside).copy(base);
      final rescued = await openBoxGuarded<T>(
        name,
        encryptionCipher: encryptionCipher,
      );
      return SafeBoxOpenResult<T>(
        box: rescued,
        quarantinedPath: aside,
        recoveredCount: rescued.length,
      );
    } catch (rescueError) {
      logger.warn(
        'Box rescue failed: starting from a fresh box',
        ctx: {
          'event': 'box_rescue_failed',
          'box': name,
          'error': rescueError.toString(),
        },
      );
      final partial = File(base);
      if (await partial.exists()) await partial.delete();
    }

    final fresh = await openBoxGuarded<T>(
      name,
      encryptionCipher: encryptionCipher,
    );
    return SafeBoxOpenResult<T>(box: fresh, quarantinedPath: aside);
  }
}

/// Abre el box en una zona propia: ante un error, Hive completa con error un
/// `Completer` que nadie escucha y el error se reporta además como no
/// capturado. Acá ya se maneja por el `await`, así que se descarta el duplicado.
Future<Box<T>> openBoxGuarded<T>(
  String name, {
  bool crashRecovery = true,
  HiveCipher? encryptionCipher,
}) {
  final completer = Completer<Box<T>>();
  runZonedGuarded(
    () async {
      try {
        completer.complete(
          await Hive.openBox<T>(
            name,
            crashRecovery: crashRecovery,
            encryptionCipher: encryptionCipher,
          ),
        );
      } catch (error, stackTrace) {
        if (!completer.isCompleted) completer.completeError(error, stackTrace);
      }
    },
    (error, stackTrace) {
      if (!completer.isCompleted) completer.completeError(error, stackTrace);
    },
  );
  return completer.future;
}
