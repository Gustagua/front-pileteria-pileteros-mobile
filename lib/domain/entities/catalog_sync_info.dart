import 'package:equatable/equatable.dart';

/// Información de sincronización de un catálogo.
class CatalogSyncInfo extends Equatable {
  final String catalogName;
  final DateTime? lastSyncAt;
  final DateTime? lastUpdatedAt;
  final bool isSyncing;
  final String? errorMessage;
  final int itemCount;

  const CatalogSyncInfo({
    required this.catalogName,
    this.lastSyncAt,
    this.lastUpdatedAt,
    this.isSyncing = false,
    this.errorMessage,
    this.itemCount = 0,
  });

  /// Verifica si necesita sincronización (más de 6 horas).
  bool get needsSync {
    if (lastSyncAt == null) return true;
    return DateTime.now().difference(lastSyncAt!).inHours >= 6;
  }

  /// Verifica si hay error.
  bool get hasError => errorMessage != null;

  @override
  List<Object?> get props => [
    catalogName,
    lastSyncAt,
    lastUpdatedAt,
    isSyncing,
    errorMessage,
    itemCount,
  ];
}
