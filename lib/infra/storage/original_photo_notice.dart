// lib/infra/storage/original_photo_notice.dart
//
// Marca persistente del aviso «La foto original ya había llegado, así que la
// nueva no se envió.» (mobile#147). La foto se resuelve sola, a veces con la
// app en otra pantalla o a punto de cerrarse: la marca vive en el box de
// ajustes y se borra recién cuando el piletero toca «Entendido».

import 'package:hive_ce/hive.dart';

/// Clave de la marca en el box de ajustes: los ids de los usuarios con un aviso
/// sin ver.
const String kOriginalPhotoNoticeKey = 'original_photo_notice';

/// Guarda, lee y borra el aviso pendiente de cada usuario.
class OriginalPhotoNoticeStore {
  OriginalPhotoNoticeStore(this._box);

  final Box<dynamic> _box;

  Set<String> get _owners {
    final value = _box.get(kOriginalPhotoNoticeKey);
    return value is List ? value.whereType<String>().toSet() : <String>{};
  }

  /// ¿[ownerId] tiene un aviso sin ver?
  bool hasPendingFor(String ownerId) => _owners.contains(ownerId);

  /// Persiste la marca y la deja en disco.
  Future<void> save(String ownerId) async {
    await _box.put(kOriginalPhotoNoticeKey, [..._owners..add(ownerId)]);
    await _box.flush();
  }

  /// Borra la marca de [ownerId]: ya vio el aviso.
  Future<void> clear(String ownerId) async {
    final rest = _owners..remove(ownerId);
    if (rest.isEmpty) {
      await _box.delete(kOriginalPhotoNoticeKey);
    } else {
      await _box.put(kOriginalPhotoNoticeKey, [...rest]);
    }
    await _box.flush();
  }
}
