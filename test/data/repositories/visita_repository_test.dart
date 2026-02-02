// test/data/repositories/visita_repository_test.dart
//
// Tests para QueuedVisitaRepository.
//
// Nota: Estos tests verifican el comportamiento del decorator offline,
// que encola operaciones cuando el remoto falla y usa cache local.

import 'package:flutter_test/flutter_test.dart';
import 'package:gustagua_core/gustagua_core.dart' show Ingreso, IngresoTipo;
import 'package:hive/hive.dart';
import 'package:mocktail/mocktail.dart';

import 'package:gpg/data/repositories/queued_visita_repository.dart';
import 'package:gpg/domain/repositories/visita_repository.dart';
import 'package:gpg/infra/cache/visita_state_cache.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/sync/queue/models/visita_queue_item.dart';
import 'package:gpg/infra/sync/queue/queue_status.dart';

// Mocks
class MockVisitaRepository extends Mock implements VisitaRepository {}

class MockLoggerPort extends Mock implements LoggerPort {}

/// Box fake in-memory para tests.
class FakeBox<T> extends Fake implements Box<T> {
  final Map<dynamic, T> _store = {};
  int _autoKey = 0;

  @override
  Iterable<T> get values => _store.values;

  @override
  int get length => _store.length;

  @override
  bool get isEmpty => _store.isEmpty;

  @override
  bool containsKey(dynamic key) => _store.containsKey(key);

  @override
  T? get(dynamic key, {T? defaultValue}) => _store[key] ?? defaultValue;

  @override
  Future<int> add(T value) async {
    final key = _autoKey++;
    _store[key] = value;
    return key;
  }

  @override
  Future<void> put(dynamic key, T value) async {
    _store[key] = value;
  }

  @override
  Future<void> delete(dynamic key) async {
    _store.remove(key);
  }

  @override
  Future<int> clear() async {
    final count = _store.length;
    _store.clear();
    return count;
  }
}

void main() {
  group('[REPO] QueuedVisitaRepository', () {
    late MockVisitaRepository mockInner;
    late FakeBox<VisitaQueueItem> fakeQueueBox;
    late FakeBox<VisitaActiva> fakeCacheBox;
    late VisitaStateCache cache;
    late MockLoggerPort mockLogger;
    late QueuedVisitaRepository repository;

    const pileteroId = 'piletero-123';
    const cuentaId = 'cuenta-456';
    const cuentaNombre = 'Hotel Test';

    setUp(() {
      mockInner = MockVisitaRepository();
      fakeQueueBox = FakeBox<VisitaQueueItem>();
      fakeCacheBox = FakeBox<VisitaActiva>();
      cache = VisitaStateCache(box: fakeCacheBox);
      mockLogger = MockLoggerPort();

      // Configurar logger para ignorar llamadas
      when(() => mockLogger.debug(any(), ctx: any(named: 'ctx'))).thenReturn(null);
      when(() => mockLogger.info(any(), ctx: any(named: 'ctx'))).thenReturn(null);
      when(() => mockLogger.warn(any(), ctx: any(named: 'ctx'))).thenReturn(null);
      when(() => mockLogger.error(any(), ctx: any(named: 'ctx'), exception: any(named: 'exception')))
          .thenReturn(null);

      repository = QueuedVisitaRepository(
        inner: mockInner,
        queueBox: fakeQueueBox,
        localCache: cache,
        logger: mockLogger,
        getPileteroId: () => pileteroId,
      );
    });

    group('getVisitaActiva', () {
      test('retorna visita desde cache si existe y es del mismo piletero', () async {
        // Arrange: Registrar una entrada en cache
        await cache.registrarEntrada(
          visitaId: 'visita-local',
          cuentaId: cuentaId,
          cuentaNombre: cuentaNombre,
          pileteroId: pileteroId,
        );

        // Act
        final result = await repository.getVisitaActiva(pileteroId);

        // Assert
        expect(result, isNotNull);
        expect(result!.id, equals('visita-local'));
        expect(result.entrada.registradoOffline, isTrue);
        
        // No debería consultar remoto si hay cache válido
        verifyNever(() => mockInner.getVisitaActiva(any()));
      });

      test('consulta remoto si cache está vacío', () async {
        // Arrange
        when(() => mockInner.getVisitaActiva(pileteroId))
            .thenAnswer((_) async => null);

        // Act
        final result = await repository.getVisitaActiva(pileteroId);

        // Assert
        expect(result, isNull);
        verify(() => mockInner.getVisitaActiva(pileteroId)).called(1);
      });

      test('retorna null si remoto falla y no hay cache', () async {
        // Arrange
        when(() => mockInner.getVisitaActiva(pileteroId))
            .thenThrow(Exception('Network error'));

        // Act
        final result = await repository.getVisitaActiva(pileteroId);

        // Assert
        expect(result, isNull);
      });
    });

    group('registrarEntrada', () {
      test('registra en remoto si está disponible y actualiza cache', () async {
        // Arrange
        final remoteIngreso = Ingreso(
          id: 'ingreso-new',
          visitaId: 'visita-new',
          pileteroId: pileteroId,
          cuentaId: cuentaId,
          tipo: IngresoTipo.entrada,
          timestamp: DateTime(2025, 1, 20, 9, 0),
        );
        
        when(() => mockInner.registrarEntrada(
          visitaId: any(named: 'visitaId'),
          pileteroId: any(named: 'pileteroId'),
          cuentaId: any(named: 'cuentaId'),
          timestamp: any(named: 'timestamp'),
          latitud: any(named: 'latitud'),
          longitud: any(named: 'longitud'),
          observacion: any(named: 'observacion'),
        )).thenAnswer((_) async => remoteIngreso);

        // Act
        final result = await repository.registrarEntrada(
          visitaId: 'visita-new',
          pileteroId: pileteroId,
          cuentaId: cuentaId,
          timestamp: DateTime(2025, 1, 20, 9, 0),
          observacion: 'Llegada',
        );

        // Assert
        expect(result.id, equals('ingreso-new'));
        expect(result.registradoOffline, isFalse);
        
        // Cache debería tener la visita
        expect(cache.hasVisitaActiva, isTrue);
        
        // No debería haber encolado nada
        expect(fakeQueueBox.isEmpty, isTrue);
      });

      test('encola para sync si remoto falla y retorna ingreso offline', () async {
        // Arrange
        when(() => mockInner.registrarEntrada(
          visitaId: any(named: 'visitaId'),
          pileteroId: any(named: 'pileteroId'),
          cuentaId: any(named: 'cuentaId'),
          timestamp: any(named: 'timestamp'),
          latitud: any(named: 'latitud'),
          longitud: any(named: 'longitud'),
          observacion: any(named: 'observacion'),
        )).thenThrow(Exception('Network error'));

        // Act
        final result = await repository.registrarEntrada(
          visitaId: 'visita-offline',
          pileteroId: pileteroId,
          cuentaId: cuentaId,
          timestamp: DateTime(2025, 1, 20, 9, 0),
          observacion: 'Entrada offline',
        );

        // Assert
        expect(result.registradoOffline, isTrue);
        expect(result.tipo, equals(IngresoTipo.entrada));
        
        // Cache debería tener la visita
        expect(cache.hasVisitaActiva, isTrue);
        expect(cache.visitaActivaId, equals('visita-offline'));
        
        // Debería estar en la cola
        expect(fakeQueueBox.length, equals(1));
        final queueItem = fakeQueueBox.values.first;
        expect(queueItem.tipo, equals('entrada'));
        expect(queueItem.status, equals(QueueStatus.pending));
      });

      test('falla si ya hay visita activa', () async {
        // Arrange: Ya hay entrada activa
        await cache.registrarEntrada(
          visitaId: 'visita-existente',
          cuentaId: cuentaId,
          cuentaNombre: cuentaNombre,
          pileteroId: pileteroId,
        );

        // Act & Assert
        expect(
          () => repository.registrarEntrada(
            visitaId: 'visita-nueva',
            pileteroId: pileteroId,
            cuentaId: 'otra-cuenta',
            timestamp: DateTime.now(),
          ),
          throwsA(isA<StateError>()),
        );
      });
    });

    group('registrarSalida', () {
      test('registra en remoto si está disponible y limpia cache', () async {
        // Arrange: Hay una visita activa
        await cache.registrarEntrada(
          visitaId: 'visita-activa',
          cuentaId: cuentaId,
          cuentaNombre: cuentaNombre,
          pileteroId: pileteroId,
        );
        
        final remoteSalidaIngreso = Ingreso(
          id: 'ingreso-salida',
          visitaId: 'visita-activa',
          pileteroId: pileteroId,
          cuentaId: cuentaId,
          tipo: IngresoTipo.salida,
          timestamp: DateTime(2025, 1, 20, 17, 0),
        );
        
        when(() => mockInner.registrarSalida(
          visitaId: any(named: 'visitaId'),
          pileteroId: any(named: 'pileteroId'),
          timestamp: any(named: 'timestamp'),
          latitud: any(named: 'latitud'),
          longitud: any(named: 'longitud'),
          observacion: any(named: 'observacion'),
        )).thenAnswer((_) async => remoteSalidaIngreso);

        // Act
        final result = await repository.registrarSalida(
          visitaId: 'visita-activa',
          pileteroId: pileteroId,
          timestamp: DateTime(2025, 1, 20, 17, 0),
          observacion: 'Fin turno',
        );

        // Assert
        expect(result.id, equals('ingreso-salida'));
        expect(result.tipo, equals(IngresoTipo.salida));
        expect(result.registradoOffline, isFalse);
        
        // Cache debería estar vacío
        expect(cache.hasVisitaActiva, isFalse);
        
        // No debería haber encolado
        expect(fakeQueueBox.isEmpty, isTrue);
      });

      test('encola para sync si remoto falla', () async {
        // Arrange
        await cache.registrarEntrada(
          visitaId: 'visita-activa',
          cuentaId: cuentaId,
          cuentaNombre: cuentaNombre,
          pileteroId: pileteroId,
        );
        
        when(() => mockInner.registrarSalida(
          visitaId: any(named: 'visitaId'),
          pileteroId: any(named: 'pileteroId'),
          timestamp: any(named: 'timestamp'),
          latitud: any(named: 'latitud'),
          longitud: any(named: 'longitud'),
          observacion: any(named: 'observacion'),
        )).thenThrow(Exception('Network error'));

        // Act
        final result = await repository.registrarSalida(
          visitaId: 'visita-activa',
          pileteroId: pileteroId,
          timestamp: DateTime(2025, 1, 20, 17, 0),
          observacion: 'Fin turno offline',
        );

        // Assert
        expect(result.registradoOffline, isTrue);
        expect(result.tipo, equals(IngresoTipo.salida));
        
        // Cache debería estar vacío (optimista)
        expect(cache.hasVisitaActiva, isFalse);
        
        // Debería estar en la cola
        expect(fakeQueueBox.length, equals(1));
        final queueItem = fakeQueueBox.values.first;
        expect(queueItem.tipo, equals('salida'));
      });

      test('falla si no hay visita activa', () async {
        // Act & Assert
        expect(
          () => repository.registrarSalida(
            visitaId: 'visita-inexistente',
            pileteroId: pileteroId,
            timestamp: DateTime.now(),
          ),
          throwsA(isA<StateError>()),
        );
      });

      test('falla si visita activa no coincide', () async {
        // Arrange
        await cache.registrarEntrada(
          visitaId: 'visita-A',
          cuentaId: cuentaId,
          cuentaNombre: cuentaNombre,
          pileteroId: pileteroId,
        );

        // Act & Assert
        expect(
          () => repository.registrarSalida(
            visitaId: 'visita-B', // Diferente
            pileteroId: pileteroId,
            timestamp: DateTime.now(),
          ),
          throwsA(isA<StateError>()),
        );
      });
    });

    group('utilidades', () {
      test('pendingCount cuenta items pending y retrying', () async {
        // Arrange
        final item1 = VisitaQueueItem.entrada(
          pileteroId: pileteroId,
          cuentaId: cuentaId,
        );
        final item2 = VisitaQueueItem.entrada(
          pileteroId: pileteroId,
          cuentaId: 'otra-cuenta',
        );
        await fakeQueueBox.put(item1.clientLocalId, item1);
        await fakeQueueBox.put(item2.clientLocalId, item2);

        // Act & Assert
        expect(repository.pendingCount, equals(2));
        expect(repository.hasPending, isTrue);
      });

      test('visitaActivaLocal retorna visita del cache', () async {
        // Arrange
        await cache.registrarEntrada(
          visitaId: 'visita-local',
          cuentaId: cuentaId,
          cuentaNombre: cuentaNombre,
          pileteroId: pileteroId,
        );

        // Act & Assert
        expect(repository.hasVisitaActivaLocal, isTrue);
        expect(repository.visitaActivaLocal?.visitaId, equals('visita-local'));
      });
    });
  });
}
