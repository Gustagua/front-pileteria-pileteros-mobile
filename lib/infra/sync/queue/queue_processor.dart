// lib/infra/sync/queue/queue_processor.dart
//
// Interface para procesadores de cola.
// Cada tipo de dato (reportes, visitas, notificaciones, stock)
// implementa su propio processor.

import 'process_result.dart';
import 'queue_status.dart';

/// Procesador de una cola específica.
///
/// Cada tipo de dato (reportes, visitas, etc.) implementa su propio processor.
/// El [QueueOrchestrator] los coordina según su prioridad.
///
/// ## Contrato
///
/// - [initialize] debe llamarse antes de usar el processor
/// - [processNext] procesa UN item y retorna inmediatamente
/// - [processAll] procesa todos los pendientes secuencialmente
/// - [dispose] libera recursos (Hive boxes, etc.)
///
/// ## Prioridades Sugeridas
///
/// - 1: Reportes (datos críticos de trabajo)
/// - 2: Visitas (check-in/check-out)
/// - 3: Stock usage (productos usados)
/// - 10: Notificaciones (retry de fallos)
abstract interface class QueueProcessor {
  /// Identificador único del processor.
  ///
  /// Ejemplo: 'report', 'visita', 'notification', 'stock_usage'
  String get id;

  /// Prioridad de procesamiento (menor = más prioritario).
  ///
  /// Los processors se ordenan por prioridad y se procesan en orden.
  int get priority;

  /// Nombre del Hive box donde se almacenan los items.
  String get boxName;

  /// TypeId del adapter Hive para los items de esta cola.
  int get hiveTypeId;

  /// Inicializa el processor.
  ///
  /// - Registra adapters Hive si no están registrados
  /// - Abre la box correspondiente
  /// - Carga estado inicial si es necesario
  Future<void> initialize();

  /// Retorna true si hay items pendientes de procesar.
  ///
  /// Considera tanto items `pending` como items `retrying` cuyo
  /// `nextRetryAt` ya pasó.
  Future<bool> hasPending();

  /// Cuenta items por estado.
  ///
  /// Útil para estadísticas y UI de monitoreo.
  Future<Map<QueueStatus, int>> countByStatus();

  /// Procesa el siguiente item pendiente.
  ///
  /// Retorna:
  /// - [ProcessSuccess] si se procesó correctamente
  /// - [ProcessRetry] si falló pero se reintentará
  /// - [ProcessFailure] si falló permanentemente
  /// - [ProcessEmpty] si no había items pendientes
  Future<ProcessResult> processNext();

  /// Procesa todos los items pendientes.
  ///
  /// Ejecuta [processNext] en loop hasta que retorne [ProcessEmpty].
  /// Retorna un resumen con estadísticas del procesamiento.
  Future<ProcessSummary> processAll();

  /// Limpia items completados de la cola.
  ///
  /// Retorna el número de items eliminados.
  /// Llamar periódicamente para evitar crecimiento indefinido de la box.
  Future<int> cleanupCompleted();

  /// Cierra recursos (box, subscriptions, etc).
  ///
  /// Llamar al finalizar el uso del processor.
  Future<void> dispose();
}
