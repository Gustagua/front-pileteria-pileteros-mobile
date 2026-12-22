// lib/infra/storage/drafts_recovery_notice.dart
//
// Marca persistente del aviso «los borradores no se pudieron abrir» (D-20).
// Vive en el box de ajustes y se borra recién cuando el piletero toca
// «Entendido»: si la app se cierra antes de llegar a Home, el aviso vuelve en
// el arranque siguiente.

import 'package:hive_ce/hive.dart';

/// Clave de la marca en el box de ajustes.
const String kDraftsRecoveryNoticeKey = 'drafts_recovery_notice';

/// Datos del aviso pendiente.
class DraftsRecoveryNotice {
  const DraftsRecoveryNotice({required this.recoveredCount});

  /// Borradores que se rescataron del archivo dañado (0 si ninguno).
  final int recoveredCount;
}

/// Guarda, lee y borra la marca del aviso pendiente.
class DraftsRecoveryNoticeStore {
  DraftsRecoveryNoticeStore(this._box);

  final Box<dynamic> _box;

  /// Persiste la marca (con la cantidad rescatada) y la deja en disco.
  Future<void> save({required int recoveredCount}) async {
    await _box.put(kDraftsRecoveryNoticeKey, {
      'recovered': recoveredCount,
      'at': DateTime.now().toUtc().toIso8601String(),
    });
    await _box.flush();
  }

  /// El aviso pendiente, o null si no hay.
  DraftsRecoveryNotice? read() {
    final raw = _box.get(kDraftsRecoveryNoticeKey);
    if (raw == null) return null;
    final recovered = raw is Map ? raw['recovered'] : null;
    return DraftsRecoveryNotice(
      recoveredCount: recovered is int ? recovered : 0,
    );
  }

  /// Borra la marca: el piletero ya vio el aviso.
  Future<void> clear() async {
    await _box.delete(kDraftsRecoveryNoticeKey);
    await _box.flush();
  }
}
