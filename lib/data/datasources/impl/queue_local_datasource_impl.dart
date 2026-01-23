import 'package:hive/hive.dart';

import '../../../domain/repositories/queue_repository.dart' as domain;
import '../../../infra/storage/adapters/adapters.dart';
import '../queue_datasource.dart';

/// Implementación de QueueLocalDataSource usando Hive.
class QueueLocalDataSourceImpl implements QueueLocalDataSource {
  QueueLocalDataSourceImpl({
    required Box<QueueItemModel> queueBox,
  }) : _queueBox = queueBox;

  final Box<QueueItemModel> _queueBox;

  @override
  Future<void> saveQueueItem(domain.QueueItem item) async {
    final model = QueueItemModel(
      id: item.id,
      type: QueueItemType.report,
      localId: item.reporteId,
      payload: item.payload ?? '', // Payload serializado del draft
      status: _mapDomainToHiveStatus(item.status),
      retryCount: item.attemptCount,
      lastAttemptAt: item.lastAttemptAt,
      errorMessage: item.errorMessage,
      createdAt: item.createdAt,
      updatedAt: DateTime.now(),
    );
    await _queueBox.put(item.id, model);
  }

  @override
  Future<domain.QueueItem?> getQueueItemById(String id) async {
    final model = _queueBox.get(id);
    return model != null ? _mapHiveToDomain(model) : null;
  }

  @override
  Future<domain.QueueItem?> getQueueItemByReporte(String reporteId) async {
    try {
      final model = _queueBox.values.firstWhere(
        (m) => m.localId == reporteId,
      );
      return _mapHiveToDomain(model);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<domain.QueueItem>> getAllItems() async {
    return _queueBox.values.map(_mapHiveToDomain).toList();
  }

  @override
  Future<List<domain.QueueItem>> getItemsByStatus(
      domain.QueueItemStatus status) async {
    final hiveStatus = _mapDomainToHiveStatus(status);
    return _queueBox.values
        .where((m) => m.status == hiveStatus)
        .map(_mapHiveToDomain)
        .toList();
  }

  @override
  Future<domain.QueueItem?> getNextPending() async {
    final pending = _queueBox.values
        .where((m) => m.status == QueueItemStatus.pending)
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    if (pending.isEmpty) return null;
    return _mapHiveToDomain(pending.first);
  }

  @override
  Future<void> updateStatus(
    String id,
    domain.QueueItemStatus status, {
    String? errorMessage,
  }) async {
    final model = _queueBox.get(id);
    if (model == null) return;

    final updated = model.copyWith(
      status: _mapDomainToHiveStatus(status),
      errorMessage: errorMessage ?? model.errorMessage,
      lastAttemptAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

    await _queueBox.put(id, updated);
  }

  @override
  Future<void> incrementAttemptCount(String id) async {
    final model = _queueBox.get(id);
    if (model == null) return;

    final updated = model.copyWith(
      retryCount: model.retryCount + 1,
      lastAttemptAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

    await _queueBox.put(id, updated);
  }

  @override
  Future<void> deleteQueueItem(String id) async {
    await _queueBox.delete(id);
  }

  @override
  Future<int> deleteCompleted() async {
    final completed = _queueBox.values
        .where((m) => m.status == QueueItemStatus.completed)
        .toList();

    for (final item in completed) {
      await _queueBox.delete(item.id);
    }

    return completed.length;
  }

  @override
  Future<Map<domain.QueueItemStatus, int>> countByStatus() async {
    final counts = <domain.QueueItemStatus, int>{};

    for (final status in domain.QueueItemStatus.values) {
      final hiveStatus = _mapDomainToHiveStatus(status);
      counts[status] =
          _queueBox.values.where((m) => m.status == hiveStatus).length;
    }

    return counts;
  }

  @override
  Future<void> clearAll() async {
    await _queueBox.clear();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // MAPPERS
  // ══════════════════════════════════════════════════════════════════════════

  QueueItemStatus _mapDomainToHiveStatus(domain.QueueItemStatus status) {
    return switch (status) {
      domain.QueueItemStatus.pending => QueueItemStatus.pending,
      domain.QueueItemStatus.uploading => QueueItemStatus.uploading,
      domain.QueueItemStatus.failed => QueueItemStatus.failed,
      domain.QueueItemStatus.completed => QueueItemStatus.completed,
    };
  }

  domain.QueueItemStatus _mapHiveToDomainStatus(QueueItemStatus status) {
    return switch (status) {
      QueueItemStatus.pending => domain.QueueItemStatus.pending,
      QueueItemStatus.uploading => domain.QueueItemStatus.uploading,
      QueueItemStatus.retrying => domain.QueueItemStatus.failed,
      QueueItemStatus.failed => domain.QueueItemStatus.failed,
      QueueItemStatus.completed => domain.QueueItemStatus.completed,
    };
  }

  domain.QueueItem _mapHiveToDomain(QueueItemModel model) {
    return domain.QueueItem(
      id: model.id,
      reporteId: model.localId,
      payload: model.payload.isNotEmpty ? model.payload : null,
      status: _mapHiveToDomainStatus(model.status),
      createdAt: model.createdAt,
      lastAttemptAt: model.lastAttemptAt,
      attemptCount: model.retryCount,
      errorMessage: model.errorMessage,
    );
  }
}
