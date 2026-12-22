/// Contratos para modelos Hive que requieren conversión a/desde entidades.
///
/// Estos mixins garantizan que los modelos locales implementen
/// los métodos de conversión necesarios para interactuar con el dominio.
library;

/// Contrato para modelos que se pueden convertir a entidad de dominio.
///
/// [E] es el tipo de entidad del dominio (de gustagua_core).
abstract mixin class ToEntityMixin<E> {
  /// Convierte este modelo Hive a su entidad de dominio correspondiente.
  E toEntity();
}

/// Contrato para modelos que se pueden crear desde una entidad de dominio.
///
/// [E] es el tipo de entidad del dominio (de gustagua_core).
/// [M] es el tipo del modelo Hive (para el factory).
///
/// Nota: Dart no permite factories en mixins, así que este contrato
/// es documentacional. Usar el método estático `fromEntity` en cada modelo.
abstract mixin class FromEntityMixin<E, M> {
  // Los factories no pueden estar en mixins, pero documentamos el contrato:
  // static M fromEntity(E entity);
}

/// Contrato completo para modelos Hive bidireccionales.
///
/// Combina [ToEntityMixin] para la conversión a entidad.
/// El método `fromEntity` debe implementarse como factory en cada clase.
///
/// Ejemplo de uso:
/// ```dart
/// class MiModel extends HiveObject with HiveEntityModel<MiEntidad> {
///   // ... campos Hive ...
///
///   factory MiModel.fromEntity(MiEntidad entity) {
///     return MiModel(/* mapear campos */);
///   }
///
///   @override
///   MiEntidad toEntity() {
///     return MiEntidad(/* mapear campos */);
///   }
/// }
/// ```
abstract mixin class HiveEntityModel<E> implements ToEntityMixin<E> {
  // El factory fromEntity debe implementarse en cada clase concreta.
  // No puede declararse aquí porque Dart no soporta factories abstractos.
}

/// Contrato para modelos que solo se almacenan localmente (sin entidad remota).
///
/// Estos modelos no necesitan conversión a entidades del dominio porque
/// son exclusivos del almacenamiento local (ej: drafts, queue items, preferences).
abstract mixin class LocalOnlyModel {
  /// Versión del schema para migraciones futuras.
  int get schemaVersion;
}

/// Contrato para modelos que soportan copyWith.
///
/// Útil para modelos mutables que necesitan actualizaciones parciales.
abstract mixin class CopyWithModel<M> {
  // El método copyWith debe implementarse en cada clase concreta.
  // No puede declararse aquí porque la firma varía según los campos.
}

/// Contrato para modelos de estado de sincronización.
abstract mixin class SyncableModel {
  /// Última vez que se actualizó este registro.
  DateTime get updatedAt;
}
