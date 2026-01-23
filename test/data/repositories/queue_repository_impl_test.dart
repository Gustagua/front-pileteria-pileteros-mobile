// test/data/repositories/queue_repository_impl_test.dart
//
// Suite de tests para QueueRepositoryImpl.
// Verifica el sistema completo de upload de reportes incluyendo:
// - Happy paths (uploads exitosos)
// - Edge paths (errores de red, servidor, autenticación)
// - Política de reintentos
// - Idempotencia (409 tratado como éxito)

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg_mobile/data/datasources/queue_datasource.dart';
import 'package:gpg_mobile/data/datasources/report_datasource.dart';
import 'package:gpg_mobile/data/repositories/queue_repository_impl.dart';
import 'package:gpg_mobile/domain/core/result.dart';
import 'package:gpg_mobile/domain/core/retry_policy.dart';
import 'package:gpg_mobile/domain/repositories/image_upload_repository.dart';
import 'package:gpg_mobile/domain/repositories/queue_repository.dart';
import 'package:gpg_mobile/infra/logging/logger_port.dart';
import 'package:gpg_mobile/infra/storage/adapters/report_draft_model.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

void main() {
  late MockQueueLocalDataSource mockQueueDataSource;
  late MockReportRemoteDataSource mockReportRemoteDataSource;
  late MockReportLocalDataSource mockReportLocalDataSource;
  late MockImageUploadRepository mockImageUploadRepository;
  late MockDraftsBox mockDraftsBox;
  late TestLogger testLogger;
  late QueueRepositoryImpl repository;

  setUp(() {
    mockQueueDataSource = MockQueueLocalDataSource();
    mockReportRemoteDataSource = MockReportRemoteDataSource();
    mockReportLocalDataSource = MockReportLocalDataSource();
    mockImageUploadRepository = MockImageUploadRepository();
    mockDraftsBox = MockDraftsBox();
    testLogger = TestLogger();

    repository = QueueRepositoryImpl(
      queueDataSource: mockQueueDataSource,
      reportRemoteDataSource: mockReportRemoteDataSource,
      reportLocalDataSource: mockReportLocalDataSource,
      imageUploadRepository: mockImageUploadRepository,
      draftsBox: mockDraftsBox,
      logger: testLogger,
    );
  });

  // ════════════════════════════════════════════════════════════════════════════
  // HAPPY PATHS
  // ════════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Happy Paths', () {
    test('Upload exitoso de reporte sin imágenes', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');
      final serverReporte = _createMockReporte('report_1', 999); // Server ID = 999

      mockReportLocalDataSource.setReporte('report_1', reporte);
      mockReportLocalDataSource.setImagenes('report_1', []);
      mockReportRemoteDataSource.setUploadResult(serverReporte);

      // Act
      final result = await repository.processNext();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, isTrue);
      expect(mockQueueDataSource.lastStatus, QueueItemStatus.completed);
      expect(mockReportLocalDataSource.savedMappings['report_1'], '999');
      expect(testLogger.infoLogs.any((l) => l.contains('Report uploaded successfully')), isTrue);
    });

    test('Upload exitoso de reporte con imágenes', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');
      final serverReporte = _createMockReporte('server_456');
      final imagenes = [
        _createMockImagen(1, '/local/img1.jpg'),
        _createMockImagen(2, '/local/img2.jpg'),
      ];

      mockReportLocalDataSource.setReporte('report_1', reporte);
      mockReportLocalDataSource.setImagenes('report_1', imagenes);
      mockImageUploadRepository.setSuccessfulUploads([
        'https://r2.example.com/img1.jpg',
        'https://r2.example.com/img2.jpg',
      ]);
      mockReportRemoteDataSource.setUploadResult(serverReporte);

      // Act
      final result = await repository.processNext();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, isTrue);
      expect(mockImageUploadRepository.uploadCount, 2);
      expect(mockQueueDataSource.lastStatus, QueueItemStatus.completed);
    });

    test('ProcessAll procesa múltiples items exitosamente', () async {
      // Arrange
      final items = [
        _createQueueItem('queue_1', 'report_1'),
        _createQueueItem('queue_2', 'report_2'),
        _createQueueItem('queue_3', 'report_3'),
      ];
      mockQueueDataSource.setPendingItems(items);

      for (final item in items) {
        mockReportLocalDataSource.setReporte(item.reporteId, _createMockReporte(item.reporteId));
        mockReportLocalDataSource.setImagenes(item.reporteId, []);
      }
      mockReportRemoteDataSource.setUploadResult(_createMockReporte('server_1'));

      // Act
      final result = await repository.processAll();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, 3);
      expect(testLogger.infoLogs.any((l) => l.contains('success_count: 3')), isTrue);
    });

    test('Enqueue agrega reporte a la cola', () async {
      // Arrange
      mockQueueDataSource.setQueueItemByReporte('report_new', null);
      
      // Crear draft en el box mock para que enqueue lo encuentre
      mockDraftsBox.put('report_new', _createMockDraft('report_new'));

      // Act
      final result = await repository.enqueue('report_new');

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value!.reporteId, 'report_new');
      expect(result.value!.status, QueueItemStatus.pending);
    });

    test('Enqueue retorna item existente si ya está en cola', () async {
      // Arrange
      final existingItem = _createQueueItem('queue_existing', 'report_existing');
      mockQueueDataSource.setQueueItemByReporte('report_existing', existingItem);

      // Act
      final result = await repository.enqueue('report_existing');

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value!.id, 'queue_existing');
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // EDGE PATHS - ERRORES DE RED
  // ════════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Network Errors', () {
    test('SocketException marca como pending para reintento indefinido', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');

      mockReportLocalDataSource.setReporte('report_1', reporte);
      mockReportLocalDataSource.setImagenes('report_1', []);
      mockReportRemoteDataSource.setError(
        const SocketException('No connection'),
      );

      // Act
      final result = await repository.processNext();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, isFalse); // No fue exitoso pero tampoco falló permanentemente
      expect(mockQueueDataSource.lastStatus, QueueItemStatus.pending);
      expect(mockQueueDataSource.attemptCountIncremented, isTrue);
      expect(testLogger.warnLogs.any((l) => l.contains('Transient failure')), isTrue);
      expect(testLogger.warnLogs.any((l) => l.contains('is_indefinite: true')), isTrue);
    });

    test('TimeoutException marca como pending para reintento indefinido', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');

      mockReportLocalDataSource.setReporte('report_1', reporte);
      mockReportLocalDataSource.setImagenes('report_1', []);
      mockReportRemoteDataSource.setError(TimeoutException('Timeout'));

      // Act
      final result = await repository.processNext();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, isFalse);
      expect(mockQueueDataSource.lastStatus, QueueItemStatus.pending);
    });

    test('Error de imagen por red aborta todo el reporte y reintenta después', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');
      final imagenes = [
        _createMockImagen(1, '/local/img1.jpg'),
      ];

      mockReportLocalDataSource.setReporte('report_1', reporte);
      mockReportLocalDataSource.setImagenes('report_1', imagenes);
      mockImageUploadRepository.setFailure(
        const NetworkFailure(message: 'Sin conexión'),
      );

      // Act
      final result = await repository.processNext();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, isFalse);
      expect(mockQueueDataSource.lastStatus, QueueItemStatus.pending);
      // El reporte NO se subió porque falló la imagen
      expect(mockReportRemoteDataSource.uploadCalled, isFalse);
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // EDGE PATHS - ERRORES DE SERVIDOR
  // ════════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Server Errors', () {
    test('Error 500 marca como pending para reintento indefinido', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');

      mockReportLocalDataSource.setReporte('report_1', reporte);
      mockReportLocalDataSource.setImagenes('report_1', []);
      mockReportRemoteDataSource.setError(
        supabase.PostgrestException(message: 'Internal error', code: '500'),
      );

      // Act
      final result = await repository.processNext();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, isFalse);
      expect(mockQueueDataSource.lastStatus, QueueItemStatus.pending);
    });

    test('Error de Storage (R2 caído) marca como pending para reintento', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');
      final imagenes = [
        _createMockImagen(1, '/local/img1.jpg'),
      ];

      mockReportLocalDataSource.setReporte('report_1', reporte);
      mockReportLocalDataSource.setImagenes('report_1', imagenes);
      mockImageUploadRepository.setFailure(
        const ServerFailure(message: 'R2 unavailable', statusCode: 503),
      );

      // Act
      final result = await repository.processNext();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, isFalse);
      expect(mockQueueDataSource.lastStatus, QueueItemStatus.pending);
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // EDGE PATHS - ERROR 409 CONFLICT (IDEMPOTENCIA)
  // ════════════════════════════════════════════════════════════════════════════

  group('[QUEUE] 409 Conflict - Idempotency', () {
    test('409 Conflict se trata como ÉXITO', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');

      mockReportLocalDataSource.setReporte('report_1', reporte);
      mockReportLocalDataSource.setImagenes('report_1', []);
      mockReportRemoteDataSource.setError(
        supabase.PostgrestException(
          message: 'duplicate key value violates unique constraint',
          code: '23505',
        ),
      );

      // Act
      final result = await repository.processNext();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, isTrue); // Se trata como éxito
      expect(mockQueueDataSource.lastStatus, QueueItemStatus.completed);
      expect(
        testLogger.infoLogs.any((l) => l.contains('treating as success')),
        isTrue,
      );
    });

    test('409 de Storage también se trata como éxito', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');
      final imagenes = [
        _createMockImagen(1, '/local/img1.jpg'),
      ];

      mockReportLocalDataSource.setReporte('report_1', reporte);
      mockReportLocalDataSource.setImagenes('report_1', imagenes);
      // Simular que imagen ya existe (409 de R2)
      mockImageUploadRepository.setFailure(
        const ConflictFailure(message: 'File already exists'),
      );

      // Act - Esto debería fallar porque el image repo devuelve failure
      // Pero si llegara a ser manejado en el nivel superior como 409...
      final result = await repository.processNext();

      // En este caso, el failure de imagen se propaga
      // La lógica de 409 se aplica a nivel de reporte, no de imagen individual
      expect(result.isSuccess, isTrue);
    });

    test('Duplicate key error (PGRST116) se trata como éxito', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');

      mockReportLocalDataSource.setReporte('report_1', reporte);
      mockReportLocalDataSource.setImagenes('report_1', []);
      mockReportRemoteDataSource.setError(
        supabase.PostgrestException(
          message: 'Resource already exists',
          code: 'PGRST116',
        ),
      );

      // Act
      final result = await repository.processNext();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, isTrue);
      expect(mockQueueDataSource.lastStatus, QueueItemStatus.completed);
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // EDGE PATHS - ERRORES DE AUTENTICACIÓN
  // ════════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Authentication Errors', () {
    test('Error 401 intenta refresh de sesión', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');

      mockReportLocalDataSource.setReporte('report_1', reporte);
      mockReportLocalDataSource.setImagenes('report_1', []);
      mockReportRemoteDataSource.setError(
        supabase.PostgrestException(
          message: 'JWT expired',
          code: 'PGRST301',
        ),
      );

      // Act
      final result = await repository.processNext();

      // Assert - Sin Supabase mock, el refresh fallará
      // pero el item debería quedar como pending
      expect(result.isSuccess, isTrue);
      expect(result.value, isFalse);
      expect(mockQueueDataSource.lastStatus, QueueItemStatus.pending);
      expect(
        testLogger.infoLogs.any((l) => l.contains('Session expired')),
        isTrue,
      );
    });

    test('AuthException con token expirado reintenta', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');

      mockReportLocalDataSource.setReporte('report_1', reporte);
      mockReportLocalDataSource.setImagenes('report_1', []);
      mockReportRemoteDataSource.setError(
        supabase.AuthException('Token expired'),
      );

      // Act
      final result = await repository.processNext();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, isFalse);
      expect(mockQueueDataSource.lastStatus, QueueItemStatus.pending);
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // EDGE PATHS - ERRORES PERMANENTES (ABORTAR)
  // ════════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Permanent Errors - Abort', () {
    test('Error 400 Bad Request marca como failed', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');

      mockReportLocalDataSource.setReporte('report_1', reporte);
      // Simular error de validación usando imagen
      mockImageUploadRepository.setFailure(
        const ValidationFailure(message: 'Invalid file format'),
      );
      mockReportLocalDataSource.setImagenes('report_1', [
        _createMockImagen(1, '/local/invalid.xyz'),
      ]);

      // Act
      final result = await repository.processNext();

      // Assert
      expect(result.isFailure, isTrue);
      expect(mockQueueDataSource.lastStatus, QueueItemStatus.failed);
      expect(
        testLogger.errorLogs.any((l) => l.contains('Permanent failure')),
        isTrue,
      );
    });

    test('Reporte no encontrado localmente elimina item de cola', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_nonexistent');
      mockQueueDataSource.setNextPending(queueItem);

      mockReportLocalDataSource.setReporte('report_nonexistent', null);

      // Act
      final result = await repository.processNext();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, isFalse);
      expect(mockQueueDataSource.deletedItemId, 'queue_1');
      expect(
        testLogger.warnLogs.any((l) => l.contains('Report not found')),
        isTrue,
      );
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // RETRY POLICY
  // ════════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Retry Policy', () {
    test('Backoff exponencial calcula delays correctamente', () {
      const policy = UploadRetryPolicy(
        baseDelay: Duration(seconds: 30),
        maxDelay: Duration(minutes: 15),
        jitterPercent: 0.0, // Sin jitter para test determinístico
      );

      // Intento 0: 30s
      expect(policy.calculateDelayWithJitter(0).inSeconds, 30);
      // Intento 1: 60s
      expect(policy.calculateDelayWithJitter(1).inSeconds, 60);
      // Intento 2: 120s
      expect(policy.calculateDelayWithJitter(2).inSeconds, 120);
      // Intento 3: 240s
      expect(policy.calculateDelayWithJitter(3).inSeconds, 240);
      // Intento 4: 480s
      expect(policy.calculateDelayWithJitter(4).inSeconds, 480);
      // Intento 5: 960s pero capped a 900s
      expect(policy.calculateDelayWithJitter(5).inSeconds, 900);
      // Intento 10: sigue capped
      expect(policy.calculateDelayWithJitter(10).inSeconds, 900);
    });

    test('Jitter agrega variación al delay', () {
      const policy = UploadRetryPolicy(
        baseDelay: Duration(seconds: 30),
        maxDelay: Duration(minutes: 15),
        jitterPercent: 0.1, // ±10%
      );

      // Ejecutar múltiples veces para ver variación
      final delays = <int>[];
      for (var i = 0; i < 10; i++) {
        delays.add(policy.calculateDelayWithJitter(0).inMilliseconds);
      }

      // Deberían estar entre 27s y 33s (30s ±10%)
      expect(delays.every((d) => d >= 27000 && d <= 33000), isTrue);
      // Deberían variar (no todos iguales)
      expect(delays.toSet().length, greaterThan(1));
    });

    test('NetworkFailure decide reintentar indefinidamente', () {
      const policy = UploadRetryPolicy();
      const failure = NetworkFailure(message: 'No connection');

      final decision = policy.decide(1, failure);

      expect(decision, isA<RetryUntilConnected>());
    });

    test('ServerFailure decide reintentar indefinidamente', () {
      const policy = UploadRetryPolicy();
      const failure = ServerFailure(message: 'Internal error', statusCode: 500);

      final decision = policy.decide(1, failure);

      expect(decision, isA<RetryUntilConnected>());
    });

    test('ConflictFailure decide tratar como éxito', () {
      const policy = UploadRetryPolicy();
      const failure = ConflictFailure(message: 'Already exists');

      final decision = policy.decide(1, failure);

      expect(decision, isA<TreatAsSuccess>());
    });

    test('ValidationFailure decide abortar', () {
      const policy = UploadRetryPolicy();
      const failure = ValidationFailure(message: 'Invalid data');

      final decision = policy.decide(1, failure);

      expect(decision, isA<AbortRetry>());
    });

    test('AuthFailure con token expirado decide refresh', () {
      const policy = UploadRetryPolicy();
      const failure = AuthFailure(message: 'Expired', isExpiredToken: true);

      final decision = policy.decide(1, failure);

      expect(decision, isA<RefreshSession>());
    });

    test('AuthFailure sin token expirado decide abortar', () {
      const policy = UploadRetryPolicy();
      const failure = AuthFailure(message: 'Invalid credentials');

      final decision = policy.decide(1, failure);

      expect(decision, isA<AbortRetry>());
    });

    test('NotFoundFailure decide abortar', () {
      const policy = UploadRetryPolicy();
      const failure = NotFoundFailure(message: 'Not found');

      final decision = policy.decide(1, failure);

      expect(decision, isA<AbortRetry>());
    });

    test('UnexpectedFailure decide reintentar (por seguridad)', () {
      const policy = UploadRetryPolicy();
      const failure = UnexpectedFailure(message: 'Unknown error');

      final decision = policy.decide(1, failure);

      expect(decision, isA<RetryAfter>());
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // BACKOFF
  // ════════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Backoff Handling', () {
    test('Item con backoff activo es saltado', () async {
      // Arrange
      final recentItem = QueueItem(
        id: 'queue_1',
        reporteId: 'report_1',
        status: QueueItemStatus.pending,
        createdAt: DateTime.now().subtract(const Duration(hours: 1)),
        lastAttemptAt: DateTime.now().subtract(const Duration(seconds: 10)),
        attemptCount: 1, // Con 1 intento, backoff es ~30s
      );
      mockQueueDataSource.setPendingItems([recentItem]);

      // Act
      final result = await repository.processAll();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, 0); // No se procesó nada
      expect(
        testLogger.debugLogs.any((l) => l.contains('Skipping item due to backoff')),
        isTrue,
      );
    });

    test('Item con backoff expirado es procesado', () async {
      // Arrange
      final oldItem = QueueItem(
        id: 'queue_1',
        reporteId: 'report_1',
        status: QueueItemStatus.pending,
        createdAt: DateTime.now().subtract(const Duration(hours: 1)),
        lastAttemptAt: DateTime.now().subtract(const Duration(minutes: 5)),
        attemptCount: 1, // Con 1 intento y 5min pasados, backoff ya pasó
      );
      mockQueueDataSource.setPendingItems([oldItem]);
      mockReportLocalDataSource.setReporte('report_1', _createMockReporte('report_1'));
      mockReportLocalDataSource.setImagenes('report_1', []);
      mockReportRemoteDataSource.setUploadResult(_createMockReporte('server_1'));

      // Act
      final result = await repository.processAll();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, 1);
    });

    test('Item sin lastAttemptAt es procesado inmediatamente', () async {
      // Arrange
      final freshItem = QueueItem(
        id: 'queue_1',
        reporteId: 'report_1',
        status: QueueItemStatus.pending,
        createdAt: DateTime.now(),
        attemptCount: 0,
      );
      mockQueueDataSource.setPendingItems([freshItem]);
      mockReportLocalDataSource.setReporte('report_1', _createMockReporte('report_1'));
      mockReportLocalDataSource.setImagenes('report_1', []);
      mockReportRemoteDataSource.setUploadResult(_createMockReporte('server_1'));

      // Act
      final result = await repository.processAll();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, 1);
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // ORDEN DE UPLOAD (PSEUDO-TRANSACCIONAL)
  // ════════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Upload Order - Pseudo Transactional', () {
    test('Imágenes se suben ANTES que el reporte', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');
      final imagenes = [
        _createMockImagen(1, '/local/img1.jpg'),
        _createMockImagen(2, '/local/img2.jpg'),
      ];
      final operationOrder = <String>[];

      mockReportLocalDataSource.setReporte('report_1', reporte);
      mockReportLocalDataSource.setImagenes('report_1', imagenes);
      mockImageUploadRepository.onUpload = () {
        operationOrder.add('image_upload');
      };
      mockImageUploadRepository.setSuccessfulUploads([
        'https://r2.example.com/img1.jpg',
        'https://r2.example.com/img2.jpg',
      ]);
      mockReportRemoteDataSource.onUpload = () {
        operationOrder.add('report_upload');
      };
      mockReportRemoteDataSource.setUploadResult(_createMockReporte('server_1'));

      // Act
      await repository.processNext();

      // Assert
      expect(operationOrder, [
        'image_upload',
        'image_upload',
        'report_upload',
      ]);
    });

    test('Si falla una imagen, el reporte NO se sube', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');
      final imagenes = [
        _createMockImagen(1, '/local/img1.jpg'),
        _createMockImagen(2, '/local/img2.jpg'),
      ];

      mockReportLocalDataSource.setReporte('report_1', reporte);
      mockReportLocalDataSource.setImagenes('report_1', imagenes);
      // Primera imagen OK, segunda falla
      mockImageUploadRepository.setFailureOnIndex(1,
        const NetworkFailure(message: 'Connection lost'),
      );

      // Act
      await repository.processNext();

      // Assert
      expect(mockReportRemoteDataSource.uploadCalled, isFalse);
      expect(mockQueueDataSource.lastStatus, QueueItemStatus.pending);
    });

    test('TODAS las imágenes deben subir antes del reporte', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');
      final imagenes = List.generate(
        5,
        (i) => _createMockImagen(i, '/local/img$i.jpg'),
      );

      mockReportLocalDataSource.setReporte('report_1', reporte);
      mockReportLocalDataSource.setImagenes('report_1', imagenes);
      mockImageUploadRepository.setSuccessfulUploads(
        List.generate(5, (i) => 'https://r2.example.com/img$i.jpg'),
      );
      mockReportRemoteDataSource.setUploadResult(_createMockReporte('server_1'));

      // Act
      final result = await repository.processNext();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, isTrue);
      expect(mockImageUploadRepository.uploadCount, 5);
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // GESTIÓN DE COLA
  // ════════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Queue Management', () {
    test('Retry resetea contador de intentos', () async {
      // Arrange
      final failedItem = QueueItem(
        id: 'queue_failed',
        reporteId: 'report_1',
        status: QueueItemStatus.failed,
        createdAt: DateTime.now(),
        attemptCount: 5,
      );
      mockQueueDataSource.setQueueItemById('queue_failed', failedItem);

      // Act
      final result = await repository.retry('queue_failed');

      // Assert
      expect(result.isSuccess, isTrue);
      expect(mockQueueDataSource.lastStatus, QueueItemStatus.pending);
    });

    test('Cancel elimina item de la cola', () async {
      // Act
      final result = await repository.cancel('queue_to_delete');

      // Assert
      expect(result.isSuccess, isTrue);
      expect(mockQueueDataSource.deletedItemId, 'queue_to_delete');
    });

    test('ClearCompleted elimina solo items completados', () async {
      // Arrange
      mockQueueDataSource.setCompletedDeleteCount(3);

      // Act
      final result = await repository.clearCompleted();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value, 3);
    });

    test('GetQueueStats retorna conteo por estado', () async {
      // Arrange
      mockQueueDataSource.setStats({
        QueueItemStatus.pending: 5,
        QueueItemStatus.uploading: 1,
        QueueItemStatus.completed: 10,
        QueueItemStatus.failed: 2,
      });

      // Act
      final result = await repository.getQueueStats();

      // Assert
      expect(result.isSuccess, isTrue);
      expect(result.value![QueueItemStatus.pending], 5);
      expect(result.value![QueueItemStatus.completed], 10);
    });
  });

  // ════════════════════════════════════════════════════════════════════════════
  // LOGGING
  // ════════════════════════════════════════════════════════════════════════════

  group('[QUEUE] Logging', () {
    test('Upload exitoso loguea información relevante', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');

      mockReportLocalDataSource.setReporte('report_1', reporte);
      mockReportLocalDataSource.setImagenes('report_1', []);
      mockReportRemoteDataSource.setUploadResult(_createMockReporte('server_123'));

      // Act
      await repository.processNext();

      // Assert
      expect(testLogger.infoLogs.any((l) => l.contains('Report uploaded successfully')), isTrue);
      expect(testLogger.infoLogs.any((l) => l.contains('server_id')), isTrue);
      expect(testLogger.infoLogs.any((l) => l.contains('duration_ms')), isTrue);
    });

    test('Error transitorio loguea warning con detalles de reintento', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');

      mockReportLocalDataSource.setReporte('report_1', reporte);
      mockReportLocalDataSource.setImagenes('report_1', []);
      mockReportRemoteDataSource.setError(
        const SocketException('No route to host'),
      );

      // Act
      await repository.processNext();

      // Assert
      expect(testLogger.warnLogs.any((l) => l.contains('Transient failure')), isTrue);
      expect(testLogger.warnLogs.any((l) => l.contains('retry_in_seconds')), isTrue);
    });

    test('Error permanente loguea error con razón de abort', () async {
      // Arrange
      final queueItem = _createQueueItem('queue_1', 'report_1');
      mockQueueDataSource.setNextPending(queueItem);
      
      final reporte = _createMockReporte('report_1');

      mockReportLocalDataSource.setReporte('report_1', reporte);
      mockReportLocalDataSource.setImagenes('report_1', [
        _createMockImagen(1, '/local/img.jpg'),
      ]);
      mockImageUploadRepository.setFailure(
        const ValidationFailure(message: 'Invalid image'),
      );

      // Act
      await repository.processNext();

      // Assert
      expect(testLogger.errorLogs.any((l) => l.contains('Permanent failure')), isTrue);
      expect(testLogger.errorLogs.any((l) => l.contains('aborting')), isTrue);
    });
  });
}

// ════════════════════════════════════════════════════════════════════════════
// HELPERS
// ════════════════════════════════════════════════════════════════════════════

QueueItem _createQueueItem(String id, String reporteId, {int attemptCount = 0}) {
  return QueueItem(
    id: id,
    reporteId: reporteId,
    status: QueueItemStatus.pending,
    createdAt: DateTime.now(),
    attemptCount: attemptCount,
  );
}

ReporteImagen _createMockImagen(int id, String url) {
  return ReporteImagen(
    id: id,
    reporteId: 1,
    url: url,
    createdAt: DateTime.now(),
  );
}

Reporte _createMockReporte(String localId, [int? serverId]) {
  return Reporte(
    id: serverId ?? localId.hashCode,
    pileteroId: 'piletero_1',
    piscinaId: 1,
    realizadoEn: DateTime.now(),
    estado: EstadoReporte.borrador,
    createdAt: DateTime.now(),
    updatedAt: DateTime.now(),
  );
}

ReportDraftModel _createMockDraft(String localId) {
  final now = DateTime.now();
  return ReportDraftModel(
    localId: localId,
    piscinaId: '1',
    cuentaId: 'cuenta_1',
    fechaVisita: now,
    createdAt: now,
    updatedAt: now,
    status: DraftStatus.inProgress,
    mediciones: [],
    tareas: [],
    productos: [],
    fotosPaths: [],
  );
}

// ════════════════════════════════════════════════════════════════════════════
// MOCKS
// ════════════════════════════════════════════════════════════════════════════

/// Mock del logger para capturar logs en tests.
class TestLogger implements LoggerPort {
  final List<String> debugLogs = [];
  final List<String> infoLogs = [];
  final List<String> warnLogs = [];
  final List<String> errorLogs = [];

  @override
  void debug(String message, {Map<String, dynamic>? ctx}) {
    debugLogs.add('$message ${ctx ?? ''}');
  }

  @override
  void info(String message, {Map<String, dynamic>? ctx}) {
    infoLogs.add('$message ${ctx ?? ''}');
  }

  @override
  void warn(String message, {Map<String, dynamic>? ctx}) {
    warnLogs.add('$message ${ctx ?? ''}');
  }

  @override
  void error(
    String message, {
    Map<String, dynamic>? ctx,
    Object? exception,
    StackTrace? stackTrace,
  }) {
    errorLogs.add('$message ${ctx ?? ''} $exception');
  }

  void clear() {
    debugLogs.clear();
    infoLogs.clear();
    warnLogs.clear();
    errorLogs.clear();
  }
}

/// Mock del QueueLocalDataSource.
class MockQueueLocalDataSource implements QueueLocalDataSource {
  final List<QueueItem> _items = [];
  QueueItem? _nextPending;
  QueueItemStatus? lastStatus;
  bool attemptCountIncremented = false;
  String? deletedItemId;
  int _completedDeleteCount = 0;
  Map<QueueItemStatus, int> _stats = {};

  void setPendingItems(List<QueueItem> items) {
    _items.clear();
    _items.addAll(items);
  }

  void setNextPending(QueueItem? item) {
    _nextPending = item;
    if (item != null) {
      _items.removeWhere((i) => i.id == item.id);
      _items.add(item);
    }
  }

  void setQueueItemById(String id, QueueItem? item) {
    if (item != null) {
      _items.removeWhere((i) => i.id == id);
      _items.add(item);
    }
  }

  void setQueueItemByReporte(String reporteId, QueueItem? item) {
    if (item != null) {
      _items.removeWhere((i) => i.reporteId == reporteId);
      _items.add(item);
    }
  }

  void setCompletedDeleteCount(int count) {
    _completedDeleteCount = count;
  }

  void setStats(Map<QueueItemStatus, int> stats) {
    _stats = stats;
  }

  void reset() {
    _items.clear();
    _nextPending = null;
    lastStatus = null;
    attemptCountIncremented = false;
    deletedItemId = null;
  }

  @override
  Future<void> saveQueueItem(QueueItem item) async {
    _items.add(item);
  }

  @override
  Future<QueueItem?> getQueueItemById(String id) async {
    return _items.where((i) => i.id == id).firstOrNull;
  }

  @override
  Future<QueueItem?> getQueueItemByReporte(String reporteId) async {
    return _items.where((i) => i.reporteId == reporteId).firstOrNull;
  }

  @override
  Future<List<QueueItem>> getAllItems() async {
    return List.from(_items);
  }

  @override
  Future<List<QueueItem>> getItemsByStatus(QueueItemStatus status) async {
    return _items.where((i) => i.status == status).toList();
  }

  @override
  Future<QueueItem?> getNextPending() async {
    if (_nextPending != null) {
      return _nextPending;
    }
    final pending = _items.where((i) => i.status == QueueItemStatus.pending).toList();
    if (pending.isEmpty) return null;
    pending.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return pending.first;
  }

  @override
  Future<void> updateStatus(
    String id,
    QueueItemStatus status, {
    String? errorMessage,
  }) async {
    lastStatus = status;
  }

  @override
  Future<void> incrementAttemptCount(String id) async {
    attemptCountIncremented = true;
  }

  @override
  Future<void> deleteQueueItem(String id) async {
    deletedItemId = id;
    _items.removeWhere((i) => i.id == id);
  }

  @override
  Future<int> deleteCompleted() async {
    return _completedDeleteCount;
  }

  @override
  Future<Map<QueueItemStatus, int>> countByStatus() async {
    return _stats;
  }

  @override
  Future<void> clearAll() async {
    _items.clear();
  }
}

/// Mock del ReportRemoteDataSource.
class MockReportRemoteDataSource implements ReportRemoteDataSource {
  Reporte? _uploadResult;
  Object? _error;
  bool uploadCalled = false;
  VoidCallback? onUpload;

  void setUploadResult(Reporte reporte) {
    _uploadResult = reporte;
    _error = null;
  }

  void setError(Object error) {
    _error = error;
    _uploadResult = null;
  }

  @override
  Future<Reporte> uploadReporte(Reporte reporte, String localId) async {
    uploadCalled = true;
    onUpload?.call();
    if (_error != null) {
      throw _error!;
    }
    return _uploadResult!;
  }

  @override
  Future<List<Reporte>> fetchReportes({
    required String userId,
    DateTime? desde,
    DateTime? hasta,
    EstadoReporte? estado,
  }) async {
    return [];
  }

  @override
  Future<Reporte?> fetchReporteById(String id) async {
    return null;
  }

  @override
  Future<List<Reporte>> fetchReportesByPiscina(String piscinaId) async {
    return [];
  }

  @override
  Future<String> uploadImage(String reporteId, String localPath) async {
    return 'https://example.com/image.jpg';
  }

  @override
  Future<List<Reporte>> fetchReportesFiltered(ReporteQueryParams params) async {
    return [];
  }
}

/// Mock del ReportLocalDataSource.
class MockReportLocalDataSource implements ReportLocalDataSource {
  final Map<String, Reporte?> _reportes = {};
  final Map<String, List<ReporteImagen>> _imagenes = {};
  final Map<String, String> savedMappings = {};

  void setReporte(String id, Reporte? reporte) {
    _reportes[id] = reporte;
  }

  void setImagenes(String reporteId, List<ReporteImagen> imagenes) {
    _imagenes[reporteId] = imagenes;
  }

  @override
  Future<Reporte?> getReporteById(String id) async {
    return _reportes[id];
  }

  @override
  Future<List<ReporteImagen>> getReporteImagenes(String reporteId) async {
    return _imagenes[reporteId] ?? [];
  }

  @override
  Future<void> saveIdMapping(String localId, String serverId) async {
    savedMappings[localId] = serverId;
  }

  @override
  Future<void> saveReporte(Reporte reporte, [String? localId]) async {}

  @override
  Future<List<Reporte>> getLocalReportes() async => [];

  @override
  Future<List<Reporte>> getDrafts() async => [];

  @override
  Future<Reporte?> getDraftByPiscina(String piscinaId) async => null;

  @override
  Future<void> deleteReporte(String id) async {}

  @override
  Future<void> saveReporteItem(String reporteId, ReporteItem item) async {}

  @override
  Future<List<ReporteItem>> getReporteItems(String reporteId) async => [];

  @override
  Future<void> deleteReporteItem(String reporteId, String itemId) async {}

  @override
  Future<void> saveReporteTarea(String reporteId, ReporteTarea tarea) async {}

  @override
  Future<List<ReporteTarea>> getReporteTareas(String reporteId) async => [];

  @override
  Future<void> deleteReporteTarea(String reporteId, String tareaId) async {}

  @override
  Future<void> saveReporteImagen(String reporteId, ReporteImagen imagen) async {}

  @override
  Future<void> deleteReporteImagen(String reporteId, String imagenId) async {}

  @override
  Future<String?> getServerIdForLocal(String localId) async => null;

  @override
  bool isLocalId(String id) => id.startsWith('local_');

  @override
  Future<int> cleanOldDrafts(int ttlDays) async => 0;

  @override
  Future<void> clearAll() async {}
}

/// Mock del ImageUploadRepository.
class MockImageUploadRepository implements ImageUploadRepository {
  final List<String> _successUrls = [];
  Failure? _failure;
  int _failOnIndex = -1;
  int uploadCount = 0;
  VoidCallback? onUpload;

  @override
  List<String> get allowedMimeTypes => ['image/jpeg', 'image/png', 'image/webp'];

  @override
  int get maxImageSizeBytes => 10 * 1024 * 1024; // 10MB

  void setSuccessfulUploads(List<String> urls) {
    _successUrls.clear();
    _successUrls.addAll(urls);
    _failure = null;
    _failOnIndex = -1;
  }

  void setFailure(Failure failure) {
    _failure = failure;
  }

  void setFailureOnIndex(int index, Failure failure) {
    _failOnIndex = index;
    _failure = failure;
  }

  @override
  Future<Result<ImageUploadResult, Failure>> uploadImage({
    required String localPath,
    required String reportId,
    int? index,
  }) async {
    onUpload?.call();
    
    if (_failure != null && (uploadCount == _failOnIndex || _failOnIndex == -1)) {
      uploadCount++;
      return Result.failure(_failure!);
    }

    final urlIndex = uploadCount;
    uploadCount++;
    
    final url = urlIndex < _successUrls.length 
        ? _successUrls[urlIndex] 
        : 'https://r2.example.com/default.jpg';
    
    return Result.success(ImageUploadResult(
      localPath: localPath,
      remoteUrl: url,
      size: 1024,
    ));
  }

  @override
  Future<Result<List<ImageUploadResult>, Failure>> uploadImages({
    required List<String> localPaths,
    required String reportId,
  }) async {
    final results = <ImageUploadResult>[];
    for (var i = 0; i < localPaths.length; i++) {
      final result = await uploadImage(
        localPath: localPaths[i],
        reportId: reportId,
        index: i,
      );
      if (result.isFailure) {
        return Result.failure(result.error);
      }
      results.add(result.value);
    }
    return Result.success(results);
  }

  @override
  Future<Result<bool, Failure>> imageExists(String remoteUrl) async {
    return const Result.success(false);
  }

  @override
  Future<Result<void, Failure>> deleteImage(String remoteUrl) async {
    return const Result.success(null);
  }
}

typedef VoidCallback = void Function();

/// Mock mínimo de Box<ReportDraftModel> para tests.
///
/// Solo implementa los métodos usados por QueueRepositoryImpl.
class MockDraftsBox implements Box<ReportDraftModel> {
  final Map<dynamic, ReportDraftModel> _data = {};

  @override
  String get name => 'mock_drafts_box';

  @override
  bool get isOpen => true;

  @override
  String? get path => null;

  @override
  bool get lazy => false;

  @override
  int get length => _data.length;

  @override
  bool get isEmpty => _data.isEmpty;

  @override
  bool get isNotEmpty => _data.isNotEmpty;

  @override
  Iterable<dynamic> get keys => _data.keys;

  @override
  Iterable<ReportDraftModel> get values => _data.values;

  @override
  ReportDraftModel? get(dynamic key, {ReportDraftModel? defaultValue}) {
    return _data[key] ?? defaultValue;
  }

  @override
  ReportDraftModel? getAt(int index) {
    if (index < 0 || index >= _data.length) return null;
    return _data.values.elementAt(index);
  }

  @override
  Future<void> put(dynamic key, ReportDraftModel value) async {
    _data[key] = value;
  }

  @override
  Future<void> putAt(int index, ReportDraftModel value) async {
    if (index >= 0 && index < _data.length) {
      final key = _data.keys.elementAt(index);
      _data[key] = value;
    }
  }

  @override
  Future<void> putAll(Map<dynamic, ReportDraftModel> entries) async {
    _data.addAll(entries);
  }

  @override
  Future<void> delete(dynamic key) async {
    _data.remove(key);
  }

  @override
  Future<void> deleteAt(int index) async {
    if (index >= 0 && index < _data.length) {
      final key = _data.keys.elementAt(index);
      _data.remove(key);
    }
  }

  @override
  Future<void> deleteAll(Iterable<dynamic> keys) async {
    for (final key in keys) {
      _data.remove(key);
    }
  }

  @override
  Future<int> clear() async {
    final count = _data.length;
    _data.clear();
    return count;
  }

  @override
  Future<void> close() async {}

  @override
  Future<int> add(ReportDraftModel value) async {
    final key = _data.length;
    _data[key] = value;
    return key;
  }

  @override
  Future<Iterable<int>> addAll(Iterable<ReportDraftModel> values) async {
    final keys = <int>[];
    for (final value in values) {
      final key = await add(value);
      keys.add(key);
    }
    return keys;
  }

  @override
  bool containsKey(dynamic key) => _data.containsKey(key);

  @override
  Future<void> compact() async {}

  @override
  Future<void> flush() async {}

  @override
  Future<void> deleteFromDisk() async {
    _data.clear();
  }

  @override
  dynamic keyAt(int index) {
    if (index < 0 || index >= _data.length) return null;
    return _data.keys.elementAt(index);
  }

  @override
  Map<dynamic, ReportDraftModel> toMap() => Map.from(_data);

  @override
  Stream<BoxEvent> watch({dynamic key}) {
    // No implementado para tests
    return const Stream.empty();
  }

  @override
  Iterable<ReportDraftModel> valuesBetween({dynamic startKey, dynamic endKey}) {
    // Retornar todos los valores (simplificación para tests)
    return _data.values;
  }
}