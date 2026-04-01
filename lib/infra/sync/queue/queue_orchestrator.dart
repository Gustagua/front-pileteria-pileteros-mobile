// lib/infra/sync/queue/queue_orchestrator.dart
//
// Orquestador de colas.
// Coordina múltiples processors y gestiona el scheduling con WorkManager.

import '../../logging/logger_port.dart';
import 'process_result.dart';
import 'queue_processor.dart';
import 'queue_status.dart';

/// Orquestador de colas.
///
/// Coordina múltiples [QueueProcessor]s:
/// - Los ordena por prioridad
/// - Los inicializa/cierra
/// - Procesa todas las colas en orden
/// - Proporciona estadísticas agregadas
///
/// ## Uso
///
/// ```dart
/// final orchestrator = QueueOrchestrator(logger: logger);
///
/// // Registrar processors
/// orchestrator.register(ReportProcessor(supabase: supabase));
/// orchestrator.register(VisitaProcessor(supabase: supabase));
/// orchestrator.register(StockUsageProcessor(supabase: supabase));
///
/// // Inicializar y procesar
/// await orchestrator.initialize();
/// final summaries = await orchestrator.processAll();
///
/// // Limpiar
/// await orchestrator.dispose();
/// ```
class QueueOrchestrator {
  QueueOrchestrator({
    required LoggerPort logger,
  }) : _logger = logger;

  final LoggerPort _logger;
  final List<QueueProcessor> _processors = [];
  bool _initialized = false;

  /// Lista de processors registrados (ordenados por prioridad).
  List<QueueProcessor> get processors => List.unmodifiable(_processors);

  /// True si el orchestrator ha sido inicializado.
  bool get isInitialized => _initialized;

  /// Registra un processor.
  ///
  /// Los processors se ordenan por prioridad automáticamente.
  /// No se puede registrar después de [initialize].
  void register(QueueProcessor processor) {
    if (_initialized) {
      _logger.warn('Cannot register processor after initialization', ctx: {
        'processor': processor.id,
      });
      return;
    }

    // Verificar duplicados
    if (_processors.any((p) => p.id == processor.id)) {
      _logger.warn('Processor already registered', ctx: {
        'processor': processor.id,
      });
      return;
    }

    _processors.add(processor);
    _processors.sort((a, b) => a.priority.compareTo(b.priority));

    _logger.info('Registered processor', ctx: {
      'id': processor.id,
      'priority': processor.priority,
      'total_processors': _processors.length,
    });
  }

  /// Registra múltiples processors.
  void registerAll(Iterable<QueueProcessor> processors) {
    for (final processor in processors) {
      register(processor);
    }
  }

  /// Inicializa todos los processors.
  ///
  /// Debe llamarse antes de [processAll].
  Future<void> initialize() async {
    if (_initialized) {
      _logger.debug('Orchestrator already initialized');
      return;
    }

    _logger.info('Initializing orchestrator', ctx: {
      'processor_count': _processors.length,
    });

    for (final processor in _processors) {
      try {
        await processor.initialize();
      } catch (e, st) {
        _logger.error(
          'Failed to initialize processor',
          exception: e,
          stackTrace: st,
          ctx: {'processor': processor.id},
        );
        // Continuar con otros processors
      }
    }

    _initialized = true;
    _logger.info('Orchestrator initialized');
  }

  /// Verifica si alguna cola tiene items pendientes.
  Future<bool> hasAnyPending() async {
    for (final processor in _processors) {
      try {
        if (await processor.hasPending()) return true;
      } catch (e) {
        _logger.warn('Error checking pending for processor', ctx: {
          'processor': processor.id,
          'error': e.toString(),
        });
      }
    }
    return false;
  }

  /// Procesa todas las colas en orden de prioridad.
  ///
  /// Retorna lista de resúmenes, uno por cada processor.
  /// Si un processor falla, continúa con los siguientes.
  Future<List<ProcessSummary>> processAll() async {
    if (!_initialized) {
      await initialize();
    }

    final summaries = <ProcessSummary>[];

    _logger.info('Processing all queues', ctx: {
      'processor_count': _processors.length,
    });

    for (final processor in _processors) {
      try {
        final summary = await processor.processAll();
        summaries.add(summary);

        // Solo loguear si hubo items procesados
        if (summary.totalProcessed > 0) {
          _logger.info('Processed queue', ctx: {
            'processor': processor.id,
            'success': summary.successCount,
            'retry': summary.retryCount,
            'failed': summary.failureCount,
            'duration_ms': summary.duration.inMilliseconds,
          });
        }
      } catch (e, st) {
        _logger.error(
          'Error processing queue',
          exception: e,
          stackTrace: st,
          ctx: {'processor': processor.id},
        );

        // Agregar summary de error
        summaries.add(ProcessSummary(
          processorId: processor.id,
          totalProcessed: 0,
          successCount: 0,
          retryCount: 0,
          failureCount: 1,
          duration: Duration.zero,
          errors: [e.toString()],
        ));
      }
    }

    return summaries;
  }

  /// Procesa una cola específica por ID.
  Future<ProcessSummary?> processQueue(String processorId) async {
    if (!_initialized) {
      await initialize();
    }

    final processor = _processors.firstWhere(
      (p) => p.id == processorId,
      orElse: () => throw ArgumentError('Processor not found: $processorId'),
    );

    return await processor.processAll();
  }

  /// Obtiene estadísticas de todas las colas.
  ///
  /// Retorna un mapa: processorId -> {status -> count}
  Future<Map<String, Map<QueueStatus, int>>> getAllStats() async {
    final stats = <String, Map<QueueStatus, int>>{};

    for (final processor in _processors) {
      try {
        stats[processor.id] = await processor.countByStatus();
      } catch (e) {
        _logger.warn('Error getting stats for processor', ctx: {
          'processor': processor.id,
          'error': e.toString(),
        });
        stats[processor.id] = {};
      }
    }

    return stats;
  }

  /// Limpia items completados de todas las colas.
  ///
  /// Retorna el total de items eliminados.
  Future<int> cleanupAll() async {
    var totalCleaned = 0;

    for (final processor in _processors) {
      try {
        totalCleaned += await processor.cleanupCompleted();
      } catch (e) {
        _logger.warn('Error cleaning up processor', ctx: {
          'processor': processor.id,
          'error': e.toString(),
        });
      }
    }

    if (totalCleaned > 0) {
      _logger.info('Cleaned up completed items', ctx: {
        'total': totalCleaned,
      });
    }

    return totalCleaned;
  }

  /// Cierra todos los processors.
  Future<void> dispose() async {
    _logger.info('Disposing orchestrator');

    for (final processor in _processors) {
      try {
        await processor.dispose();
      } catch (e) {
        _logger.warn('Error disposing processor', ctx: {
          'processor': processor.id,
          'error': e.toString(),
        });
      }
    }

    _processors.clear();
    _initialized = false;
  }

  /// Retorna un resumen agregado de todas las colas.
  ProcessSummary aggregateSummaries(List<ProcessSummary> summaries) {
    var totalProcessed = 0;
    var successCount = 0;
    var retryCount = 0;
    var failureCount = 0;
    var totalDuration = Duration.zero;
    final allErrors = <String>[];

    for (final summary in summaries) {
      totalProcessed += summary.totalProcessed;
      successCount += summary.successCount;
      retryCount += summary.retryCount;
      failureCount += summary.failureCount;
      totalDuration += summary.duration;
      allErrors.addAll(summary.errors);
    }

    return ProcessSummary(
      processorId: 'aggregate',
      totalProcessed: totalProcessed,
      successCount: successCount,
      retryCount: retryCount,
      failureCount: failureCount,
      duration: totalDuration,
      errors: allErrors,
    );
  }
}
