# GPG Mobile - Testing

Estrategias, convenciones y patrones de testing para GPG Mobile.

---

## 1. Estructura de Tests

Los tests espejean la estructura de `lib/`:

```
test/
├── domain/              # Unit tests
│   ├── entities/
│   ├── value_objects/
│   └── services/
├── application/         # Use case tests (repos mockeados)
│   └── usecases/
├── data/                # Repository impl tests (datasources mockeados)
│   ├── local/
│   └── remote/
├── presentation/        # ViewModel tests, widget tests
│   └── features/
├── integration/         # Tests de integración
└── fixtures/            # Datos de prueba compartidos
```

---

## 2. Tags para Filtrado

Usar tags entre corchetes `[TAG]` al inicio del nombre del test:

```dart
test('[VO] PHValue validates range 6.8-7.6', () { ... });
test('[VM] ReportListViewModel loads initial data', () { ... });
group('[QUEUE] Report upload queue', () { ... });
```

### Tags Reservados

| Tag | Dominio | Descripción |
|-----|---------|-------------|
| `[VO]` | Value Objects | Validación, inmutabilidad |
| `[ENTITY]` | Entities | Comportamiento de entidades |
| `[UC]` | Use Cases | Orquestación, flujos |
| `[REPO]` | Repositories | Implementaciones de repos |
| `[VM]` | ViewModels | Estado, lógica presentación |
| `[WIDGET]` | Widgets | UI tests |
| `[QUEUE]` | Queue/upload | Cola de reportes |
| `[IMAGE_UPLOADER]` | Image upload | Subida y clasificación de errores de imágenes |
| `[DELTA]` | Delta sync | Sincronización de catálogos |
| `[RT]` | Realtime | Tests de Realtime |
| `[FALLBACK]` | Fallback workers | Workers de recuperación |
| `[HIVE]` | Hive storage | Persistencia local |
| `[AUTH]` | Auth | AuthService, credenciales del worker, sesión sin red |
| `[INT]` | Integration | Tests de integración |
| `[METRIC]` | Metrics | Instrumentación |

> Aplicar el tag al inicio del `group(...)` o del `test(...)`. Cuando el
> `group` ya lleva tag, los `test` internos no necesitan repetirlo.

### Ejecutar por Tag

```bash
# Solo Value Objects
flutter test --plain-name '[VO]'

# Solo ViewModels
flutter test --plain-name '[VM]'

# Excluir tests problemáticos con coverage
flutter test --coverage --exclude-tags no_coverage
```

---

## 3. Mocking

### Patrón de Naming

- Mock de interface: `MockXRepository`
- Fake (implementación simple): `FakeXRepository`
- Stub (respuestas fijas): `StubXDataSource`

### Mock de Repositories

```dart
class MockReportRepository implements ReportRepository {
  List<Report> _reports = [];
  bool shouldFail = false;
  
  @override
  Future<Result<List<Report>, Failure>> getAll() async {
    if (shouldFail) {
      return Result.failure(NetworkFailure('Mock error'));
    }
    return Result.success(_reports);
  }
  
  void setReports(List<Report> reports) {
    _reports = reports;
  }
}
```

### Mock de Connectivity

```dart
class MockConnectivityChecker implements ConnectivityChecker {
  bool hasConnection = true;
  
  @override
  Future<bool> hasConnectivity() async => hasConnection;
  
  @override
  Stream<bool> get onConnectivityChanged => 
    Stream.value(hasConnection);
}
```

### Mock de Hive

```dart
setUpAll(() async {
  // Usar directorio temporal para tests
  final tempDir = await Directory.systemTemp.createTemp('hive_test_');
  Hive.init(tempDir.path);
  
  // Registrar adapters necesarios
  Hive.registerAdapter(ReportDraftModelAdapter());
});

tearDown(() async {
  // Limpiar entre tests
  await Hive.deleteFromDisk();
});
```

---

## 4. Ejemplos por Capa

### Value Objects

```dart
group('[VO] PHValue', () {
  test('[VO] validates range 0-14', () {
    expect(() => PHValue(-1), throwsA(isA<InvalidPHException>()));
    expect(() => PHValue(15), throwsA(isA<InvalidPHException>()));
    expect(PHValue(7.2).value, equals(7.2));
  });
  
  test('[VO] isOptimal returns true for 7.2-7.6', () {
    expect(PHValue(7.2).isOptimal, isTrue);
    expect(PHValue(7.6).isOptimal, isTrue);
    expect(PHValue(7.0).isOptimal, isFalse);
  });
  
  test('[VO] equality by value', () {
    expect(PHValue(7.2), equals(PHValue(7.2)));
    expect(PHValue(7.2), isNot(equals(PHValue(7.3))));
  });
});
```

### Use Cases

```dart
group('[UC] CreateReportUseCase', () {
  late CreateReportUseCase useCase;
  late MockReportDraftRepository mockDraftRepo;
  late MockReportQueuePort mockQueue;
  
  setUp(() {
    mockDraftRepo = MockReportDraftRepository();
    mockQueue = MockReportQueuePort();
    useCase = CreateReportUseCase(
      draftRepository: mockDraftRepo,
      queuePort: mockQueue,
    );
  });
  
  test('[UC] creates draft with valid data', () async {
    final result = await useCase.execute(CreateReportParams(
      piletaId: 1,
      pileteroId: 2,
    ));
    
    expect(result.isSuccess, isTrue);
    expect(mockDraftRepo.savedDraft, isNotNull);
    expect(mockDraftRepo.savedDraft!.piletaId, equals(1));
  });
  
  test('[UC] returns failure on invalid pileta', () async {
    mockDraftRepo.shouldFail = true;
    
    final result = await useCase.execute(CreateReportParams(
      piletaId: -1,
      pileteroId: 2,
    ));
    
    expect(result.isFailure, isTrue);
    expect(result.failure, isA<ValidationFailure>());
  });
});
```

### ViewModels

```dart
group('[VM] ReportListViewModel', () {
  late ReportListViewModel viewModel;
  late MockFetchReportSummariesUseCase mockUseCase;
  
  setUp(() {
    mockUseCase = MockFetchReportSummariesUseCase();
    viewModel = ReportListViewModel(fetchSummariesUseCase: mockUseCase);
  });
  
  test('[VM] initial state is loading', () {
    expect(viewModel.state, isA<ReportListLoading>());
  });
  
  test('[VM] loads reports on init', () async {
    mockUseCase.setResult([
      ReportSummary(id: 1, piletaId: 1, fecha: DateTime.now()),
    ]);
    
    await viewModel.loadReports();
    
    expect(viewModel.state, isA<ReportListLoaded>());
    expect((viewModel.state as ReportListLoaded).reports.length, equals(1));
  });
  
  test('[VM] shows error state on failure', () async {
    mockUseCase.shouldFail = true;
    
    await viewModel.loadReports();
    
    expect(viewModel.state, isA<ReportListError>());
  });
});
```

### Repositories

```dart
group('[REPO] HiveReportDraftRepository', () {
  late HiveReportDraftRepository repository;
  late Box<ReportDraftModel> box;
  
  setUp(() async {
    box = await Hive.openBox<ReportDraftModel>('test_drafts');
    repository = HiveReportDraftRepository(box);
  });
  
  tearDown(() async {
    await box.clear();
  });
  
  test('[REPO] saves and retrieves draft', () async {
    final draft = ReportDraft(
      localId: 'test-123',
      status: DraftStatus.inProgress,
      piletaId: 1,
    );
    
    await repository.save(draft);
    final retrieved = await repository.get('test-123');
    
    expect(retrieved, isNotNull);
    expect(retrieved!.localId, equals('test-123'));
    expect(retrieved.piletaId, equals(1));
  });
  
  test('[REPO] returns null for non-existent draft', () async {
    final retrieved = await repository.get('non-existent');
    expect(retrieved, isNull);
  });
});
```

---

## 5. Tests de Integración

```dart
@Tags(['integration'])
group('[INT] Report submission flow', () {
  late TestContainer container;
  
  setUpAll(() async {
    container = await TestContainer.create();
  });
  
  tearDownAll(() async {
    await container.dispose();
  });
  
  test('[INT] draft → queue → upload → submit', () async {
    // Crear draft
    final createUC = container.get<CreateReportUseCase>();
    final draftResult = await createUC.execute(CreateReportParams(
      piletaId: 1,
      pileteroId: 2,
    ));
    expect(draftResult.isSuccess, isTrue);
    
    // Finalizar y encolar
    final finalizeUC = container.get<FinalizeDraftUseCase>();
    final finalizeResult = await finalizeUC.execute(draftResult.value!.localId);
    expect(finalizeResult.isSuccess, isTrue);
    
    // Verificar en cola
    final queue = container.get<ReportUploadQueuePort>();
    final queued = await queue.next();
    expect(queued, isNotNull);
    expect(queued!.localId, equals(draftResult.value!.localId));
  });
});
```

---

## 6. Tests de Delta Sync

```dart
group('[DELTA] CatalogDeltaService', () {
  late CatalogDeltaService service;
  late MockCatalogRepository mockRepo;
  
  setUp(() {
    mockRepo = MockCatalogRepository();
    service = CatalogDeltaService(repository: mockRepo);
  });
  
  test('[DELTA] applies INSERT correctly', () async {
    final event = CatalogEvent(
      type: 'piscinas',
      operation: 'I',
      id: 1,
      version: 100,
      data: {'id': 1, 'nombre': 'Piscina Principal'},
    );
    
    await service.applyEvent(event);
    
    expect(mockRepo.upsertedEntities.length, equals(1));
    expect(mockRepo.upsertedEntities.first.id, equals(1));
  });
  
  test('[DELTA] applies DELETE correctly', () async {
    final event = CatalogEvent(
      type: 'piscinas',
      operation: 'D',
      id: 1,
      version: 101,
      data: null,
    );
    
    await service.applyEvent(event);
    
    expect(mockRepo.deletedIds, contains(1));
  });
  
  test('[DELTA] respects stale-guard (updated_at >=)', () async {
    // Existing entity with newer timestamp should NOT be overwritten
    mockRepo.setExisting(Piscina(
      id: 1,
      nombre: 'Existing',
      updatedAt: DateTime(2026, 1, 19, 12, 0),
    ));
    
    final event = CatalogEvent(
      type: 'piscinas',
      operation: 'U',
      id: 1,
      version: 102,
      data: {
        'id': 1,
        'nombre': 'Older Update',
        'updated_at': '2026-01-19T11:00:00Z', // Older
      },
    );
    
    await service.applyEvent(event);
    
    // Should NOT update because incoming is older
    expect(mockRepo.upsertedEntities, isEmpty);
  });
});
```

---

## 7. Tests de Cola

```dart
group('[QUEUE] Report upload queue', () {
  late HiveReportUploadQueueAdapter queue;
  late Box<ReportQueueItem> box;
  
  setUp(() async {
    box = await Hive.openBox<ReportQueueItem>('test_report_queue_modular');
    queue = HiveReportUploadQueueAdapter(box);
  });
  
  tearDown(() async {
    await box.clear();
  });
  
  test('[QUEUE] enqueue persists item', () async {
    final payload = ReportUploadPayload(
      clientLocalId: 'test-123',
      reportData: {},
      imageUrls: [],
      timestamp: DateTime.now(),
    );
    
    await queue.enqueue(payload);
    
    expect(box.length, equals(1));
  });
  
  test('[QUEUE] next returns oldest item', () async {
    await queue.enqueue(_createPayload('a'));
    await Future.delayed(Duration(milliseconds: 10));
    await queue.enqueue(_createPayload('b'));
    
    final next = await queue.next();
    
    expect(next!.clientLocalId, equals('a'));
  });
  
  test('[QUEUE] markDone removes item', () async {
    await queue.enqueue(_createPayload('a'));
    
    await queue.markDone('a');
    
    expect(box.length, equals(0));
  });
  
  test('[QUEUE] markRetry increments counter', () async {
    await queue.enqueue(_createPayload('a'));
    
    await queue.markRetry('a', 1);
    
    final item = box.values.first;
    expect(item.retryCount, equals(1));
  });
});
```

---

## 8. Fixtures

```dart
// test/fixtures/report_fixtures.dart
class ReportFixtures {
  static ReportDraft validDraft({
    String? localId,
    int? piletaId,
  }) => ReportDraft(
    localId: localId ?? 'fixture-${DateTime.now().millisecondsSinceEpoch}',
    status: DraftStatus.inProgress,
    piletaId: piletaId ?? 1,
    pileteroId: 1,
    createdAt: DateTime.now(),
    updatedAt: DateTime.now(),
  );
  
  static ReportSummary validSummary({int? id}) => ReportSummary(
    id: id ?? 1,
    piletaId: 1,
    pileteroId: 1,
    fecha: DateTime.now(),
    ph: 7.2,
    cloro: 1.5,
  );
}
```

---

## 9. CI Integration

```yaml
# .github/workflows/test.yml
test:
  runs-on: ubuntu-latest
  steps:
    - uses: actions/checkout@v4
    - uses: subosito/flutter-action@v2
    - run: flutter pub get
    - run: flutter test --coverage --exclude-tags no_coverage
    - run: dart run tools/coverage_gate.dart --threshold=40
```
