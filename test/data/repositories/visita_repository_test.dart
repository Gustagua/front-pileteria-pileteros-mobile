// test/data/repositories/visita_repository_test.dart
//
// Tests para QueuedVisitaRepository.
//
// Nota: Estos tests verifican el comportamiento del decorator offline,
// que encola operaciones cuando el remoto falla y usa cache local.

import 'package:flutter_test/flutter_test.dart';
import 'package:gustagua_core/gustagua_core.dart' show Ingreso, IngresoTipo, Visita;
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
      test('trust-but-verify: cache coincide con remoto → retorna remoto', () async {
        // Arrange: cache local + remoto con mismo visitaId
        await cache.registrarEntrada(
          visitaId: 'visita-local',
          cuentaId: cuentaId,
          cuentaNombre: cuentaNombre,
          pileteroId: pileteroId,
        );
        final remoteIngreso = Ingreso(
          id: 'ingreso-1',
          visitaId: 'visita-local',
          pileteroId: pileteroId,
          cuentaId: cuentaId,
          tipo: IngresoTipo.entrada,
          timestamp: DateTime(2025, 1, 20, 9, 0),
        );
        when(() => mockInner.getVisitaActiva(pileteroId)).thenAnswer(
          (_) async => Visita(id: 'visita-local', entrada: remoteIngreso),
        );

        // Act
        final result = await repository.getVisitaActiva(pileteroId);

        // Assert: usa el remoto y mantiene cache
        expect(result, isNotNull);
        expect(result!.id, equals('visita-local'));
        expect(cache.hasVisitaActiva, isTrue);
      });

      test('trust-but-verify: remoto no coincide → limpia cache fantasma', () async {
        // Arrange: cache local pero remoto dice que ya no hay visita activa
        await cache.registrarEntrada(
          visitaId: 'visita-fantasma',
          cuentaId: cuentaId,
          cuentaNombre: cuentaNombre,
          pileteroId: pileteroId,
        );
        when(() => mockInner.getVisitaActiva(pileteroId))
            .thenAnswer((_) async => null);

        // Act
        final result = await repository.getVisitaActiva(pileteroId);

        // Assert
        expect(result, isNull);
        expect(cache.hasVisitaActiva, isFalse, reason: 'Cache debe limpiarse');
      });

      test('cache fallback: remoto falla → usa cache (modo offline)', () async {
        // Arrange
        await cache.registrarEntrada(
          visitaId: 'visita-offline',
          cuentaId: cuentaId,
          cuentaNombre: cuentaNombre,
          pileteroId: pileteroId,
        );
        when(() => mockInner.getVisitaActiva(pileteroId))
            .thenThrow(Exception('Network error'));

        // Act
        final result = await repository.getVisitaActiva(pileteroId);

        // Assert: en offline, confiar en cache
        expect(result, isNotNull);
        expect(result!.id, equals('visita-offline'));
        expect(result.entrada.registradoOffline, isTrue);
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
        )).thenAnswer((_) async => remoteIngreso);

        // Act
        final result = await repository.registrarEntrada(
          visitaId: 'visita-new',
          pileteroId: pileteroId,
          cuentaId: cuentaId,
          timestamp: DateTime(2025, 1, 20, 9, 0),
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
        )).thenThrow(Exception('Network error'));

        // Act
        final result = await repository.registrarEntrada(
          visitaId: 'visita-offline',
          pileteroId: pileteroId,
          cuentaId: cuentaId,
          timestamp: DateTime(2025, 1, 20, 9, 0),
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
        // T-16: mismo identificador y misma hora que registró la pantalla
        expect(queueItem.visitaId, equals('visita-offline'));
        expect(queueItem.timestamp, equals(DateTime(2025, 1, 20, 9, 0)));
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
        )).thenAnswer((_) async => remoteSalidaIngreso);

        // Act
        final result = await repository.registrarSalida(
          visitaId: 'visita-activa',
          pileteroId: pileteroId,
          timestamp: DateTime(2025, 1, 20, 17, 0),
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
        )).thenThrow(Exception('Network error'));

        // Act
        final result = await repository.registrarSalida(
          visitaId: 'visita-activa',
          pileteroId: pileteroId,
          timestamp: DateTime(2025, 1, 20, 17, 0),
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
        expect(queueItem.visitaId, equals('visita-activa'));
        expect(queueItem.timestamp, equals(DateTime(2025, 1, 20, 17, 0)));
      });

      test(
          'T-16: entrada y salida hechas sin señal llegan con el mismo '
          'visitaId y la hora de la pantalla', () async {
        when(() => mockInner.registrarEntrada(
              visitaId: any(named: 'visitaId'),
              pileteroId: any(named: 'pileteroId'),
              cuentaId: any(named: 'cuentaId'),
              timestamp: any(named: 'timestamp'),
              latitud: any(named: 'latitud'),
              longitud: any(named: 'longitud'),
            )).thenThrow(Exception('Network error'));
        when(() => mockInner.registrarSalida(
              visitaId: any(named: 'visitaId'),
              pileteroId: any(named: 'pileteroId'),
              timestamp: any(named: 'timestamp'),
              latitud: any(named: 'latitud'),
              longitud: any(named: 'longitud'),
            )).thenThrow(Exception('Network error'));
        final horaEntrada = DateTime(2025, 1, 20, 9, 0);
        final horaSalida = DateTime(2025, 1, 20, 9, 45);

        await repository.registrarEntrada(
          visitaId: 'visita-pantalla',
          pileteroId: pileteroId,
          cuentaId: cuentaId,
          timestamp: horaEntrada,
        );
        await repository.registrarSalida(
          visitaId: 'visita-pantalla',
          pileteroId: pileteroId,
          timestamp: horaSalida,
        );

        final items = fakeQueueBox.values.toList();
        expect(items, hasLength(2));
        final entrada = items.firstWhere((i) => i.isEntrada);
        final salida = items.firstWhere((i) => i.isSalida);
        expect(entrada.visitaId, equals('visita-pantalla'));
        expect(salida.visitaId, equals('visita-pantalla'));
        expect(entrada.timestamp, equals(horaEntrada));
        expect(salida.timestamp, equals(horaSalida));
        expect(entrada.toSupabaseMap()['visita_id'], equals('visita-pantalla'));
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
          visitaId: 'visita-1',
          timestamp: DateTime(2026, 1, 20, 9, 0),
          pileteroId: pileteroId,
          cuentaId: cuentaId,
        );
        final item2 = VisitaQueueItem.entrada(
          visitaId: 'visita-2',
          timestamp: DateTime(2026, 1, 20, 9, 0),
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
