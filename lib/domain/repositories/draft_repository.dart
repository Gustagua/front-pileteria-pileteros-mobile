import '../entities/entities.dart';

/// Error de borradores.
sealed class DraftError {
  const DraftError();
}

class DraftNotFoundError extends DraftError {
  final String draftId;
  const DraftNotFoundError(this.draftId);
}

class DraftStorageError extends DraftError {
  final String? message;
  const DraftStorageError([this.message]);
}

/// Repositorio de borradores de reportes.
abstract interface class DraftRepository {
  /// Obtiene todos los borradores.
  Future<List<Report>> getAllDrafts();

  /// Obtiene borradores de una piscina específica.
  Future<List<Report>> getDraftsByPiscina(String piscinaId);

  /// Obtiene un borrador por ID.
  Future<Report?> getDraftById(String draftId);

  /// Crea o actualiza un borrador.
  Future<({String draftId, DraftError? error})> saveDraft(Report draft);

  /// Elimina un borrador.
  Future<({bool success, DraftError? error})> deleteDraft(String draftId);

  /// Marca un borrador como enviado (mueve a cola).
  Future<({bool success, DraftError? error})> submitDraft(String draftId);

  /// Obtiene el borrador activo de una piscina (si existe).
  Future<Report?> getActiveDraft(String piscinaId);

  /// Limpia borradores antiguos (más de 7 días).
  Future<int> cleanOldDrafts();

  /// Stream de cambios en borradores.
  Stream<List<Report>> get draftsChanges;
}
