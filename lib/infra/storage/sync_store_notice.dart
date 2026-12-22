// lib/infra/storage/sync_store_notice.dart
//
// Marca persistente del aviso «no pudimos leer lo pendiente de envío»
// (SYNC-26, mobile#42; decisión del orquestador del 21/12/2026, P1). El
// almacén de trabajos del motor se apartó (el archivo no abrió) o tiene
// entradas ilegibles. Misma forma que el aviso de borradores de #23: vive en el
// box de ajustes y se borra recién cuando el piletero toca «Entendido»; si la
// app se cierra antes de llegar a Home, el aviso vuelve en el arranque
// siguiente.

import 'package:hive_ce/hive.dart';

/// Clave de la marca en el box de ajustes.
const String kSyncStoreNoticeKey = 'sync_store_notice';

/// Cuántas entradas ilegibles había la última vez que se abrió el almacén. Sirve
/// para no repetir el aviso en cada arranque por las mismas entradas.
const String kSyncStoreUnreadableSeenKey = 'sync_store_unreadable_seen';

/// Guarda, lee y borra la marca del aviso pendiente.
class SyncStoreNoticeStore {
  SyncStoreNoticeStore(this._box);

  final Box<dynamic> _box;

  /// Persiste la marca y la deja en disco. [quarantined] dice si se apartó el
  /// archivo entero; [unreadable] cuántas entradas no se pudieron leer.
  Future<void> save({required bool quarantined, int unreadable = 0}) async {
    await _box.put(kSyncStoreNoticeKey, {
      'quarantined': quarantined,
      'unreadable': unreadable,
      'at': DateTime.now().toUtc().toIso8601String(),
    });
    await _box.flush();
  }

  /// Anota cómo abrió el almacén y deja la marca si hay algo nuevo que avisar:
  /// un archivo apartado (pasa una sola vez: el archivo ya no está en su lugar)
  /// o una cantidad de entradas ilegibles distinta de la última vez. Las mismas
  /// entradas ilegibles, que siguen en el box sin tocar, no vuelven a avisar en
  /// cada arranque.
  Future<void> registerOpening({
    required bool quarantined,
    required int unreadable,
  }) async {
    final seen = _box.get(kSyncStoreUnreadableSeenKey);
    final changed = unreadable > 0 && unreadable != seen;
    if (quarantined || changed) {
      await save(quarantined: quarantined, unreadable: unreadable);
    }
    if (seen != unreadable) {
      await _box.put(kSyncStoreUnreadableSeenKey, unreadable);
    }
  }

  /// ¿Hay un aviso pendiente?
  bool get hasPending => _box.get(kSyncStoreNoticeKey) != null;

  /// Borra la marca: el piletero ya vio el aviso.
  Future<void> clear() async {
    await _box.delete(kSyncStoreNoticeKey);
    await _box.flush();
  }
}
